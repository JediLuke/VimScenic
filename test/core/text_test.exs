defmodule VimScenic.Core.TextTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.{Edit, Text}

  describe "from_string/1 and back" do
    for {name, input} <- [
          {"empty", ""},
          {"a single newline", "\n"},
          {"one line with a newline", "one\n"},
          {"no final newline", "one\ntwo"},
          {"blank lines", "\n\none\n\n"},
          {"CRLF", "one\r\ntwo\r\n"},
          {"CRLF without a final newline", "one\r\ntwo"},
          {"mixed endings", "one\r\ntwo\nthree\n"},
          {"unicode", "héllo wörld\n日本語\n😀 emoji\n"}
        ] do
      test "#{name} round-trips byte for byte" do
        {text, format} = Text.from_string(unquote(input))
        assert IO.iodata_to_binary(Text.to_iodata(text, format)) == unquote(input)
      end
    end

    test "CRLF is detected only when every line has it" do
      assert {_, %{eol: "\r\n"}} = Text.from_string("a\r\nb\r\n")
      assert {text, %{eol: "\n"}} = Text.from_string("a\r\nb\n")
      assert Text.line(text, 0) == "a\r"
    end

    test "a text always has a line" do
      assert Text.line_count(Text.new([])) == 1
      assert Text.lines(Text.replace_lines(Text.new(["a"]), 0, 1, [])) == [""]
    end
  end

  describe "lines" do
    setup do
      {:ok, text: Text.new(Enum.map(1..2000, &"line #{&1}"))}
    end

    test "line/2 and slice/3 across chunks", %{text: text} do
      assert Text.line(text, 0) == "line 1"
      assert Text.line(text, 1999) == "line 2000"
      assert Text.line(text, 2000) == nil
      assert Text.line(text, -1) == nil
      assert Text.slice(text, 254, 4) == ["line 255", "line 256", "line 257", "line 258"]
      assert Text.slice(text, 1998, 10) == ["line 1999", "line 2000"]
    end

    test "replace_lines/4 in the middle, at the ends and across chunks", %{text: text} do
      text = Text.replace_lines(text, 0, 0, ["first"])
      assert Text.line(text, 0) == "first" and Text.line_count(text) == 2001
      text = Text.replace_lines(text, 2001, 0, ["last"])
      assert Text.line(text, 2001) == "last"
      text = Text.replace_lines(text, 250, 600, ["gap"])
      assert Text.line_count(text) == 2002 - 600 + 1
      assert Text.slice(text, 249, 3) == ["line 249", "gap", "line 850"]
    end

    test "chunks stay a reasonable size under many small inserts", %{text: text} do
      text = Enum.reduce(1..3000, text, fn n, t -> Text.replace_lines(t, 100, 0, ["new #{n}"]) end)
      assert Text.line_count(text) == 5000
      sizes = Enum.map(text.chunks, &elem(&1, 0))
      assert Enum.max(sizes) <= 512
      assert length(sizes) < 60
    end

    test "chunks merge again after many deletes", %{text: text} do
      text = Enum.reduce(1..1900, text, fn _, t -> Text.replace_lines(t, 50, 1, []) end)
      assert Text.line_count(text) == 100
      assert length(text.chunks) <= 3
    end
  end

  describe "range/3" do
    test "within a line, across lines, and empty" do
      text = Text.new(["hello world", "second", "third line"])
      assert Text.range(text, {0, 6}, {0, 11}) == "world"
      assert Text.range(text, {0, 6}, {2, 5}) == "world\nsecond\nthird"
      assert Text.range(text, {1, 2}, {1, 2}) == ""
    end
  end

  # ── properties: the chunked text behaves like a plain list of lines ─────

  defp line_gen, do: StreamData.string([?a..?e, ?\s, ?é], max_length: 8)

  defp op_gen do
    StreamData.one_of([
      StreamData.tuple(
        {StreamData.constant(:replace), StreamData.integer(0..40), StreamData.integer(0..6),
         StreamData.list_of(line_gen(), max_length: 5)}
      ),
      StreamData.tuple(
        {StreamData.constant(:edit), StreamData.integer(0..40), StreamData.integer(0..10),
         StreamData.integer(0..3), StreamData.integer(0..10),
         StreamData.string([?a..?c, ?\n], max_length: 12)}
      )
    ])
  end

  # A reference model: the document as one string.
  defp model_edit(lines, {l1, c1}, {l2, c2}, ins) do
    string = Enum.join(lines, "\n")

    offset = fn {l, c} ->
      lines |> Enum.take(l) |> Enum.map(&(String.length(&1) + 1)) |> Enum.sum() |> Kernel.+(c)
    end

    from = offset.({l1, c1})
    to = offset.({l2, c2})
    result = String.slice(string, 0, from) <> ins <> String.slice(string, to..-1//1)
    String.split(result, "\n")
  end

  property "replace_lines and edits agree with a list of lines" do
    check all(
            initial <- StreamData.list_of(line_gen(), min_length: 1, max_length: 30),
            ops <- StreamData.list_of(op_gen(), max_length: 25)
          ) do
      {text, lines} =
        Enum.reduce(ops, {Text.new(initial), initial}, fn
          {:replace, first, del, new}, {text, lines} ->
            count = length(lines)
            first = min(first, count)
            del = min(del, count - first)
            expected = Enum.take(lines, first) ++ new ++ Enum.drop(lines, first + del)
            expected = if expected == [], do: [""], else: expected
            {Text.replace_lines(text, first, del, new), expected}

          {:edit, l1, c1, span, c2, ins}, {text, lines} ->
            from = Text.clamp(text, {l1, c1})
            to = Text.clamp(text, {elem(from, 0) + span, c2})
            {from, to} = if from <= to, do: {from, to}, else: {to, from}
            {new_text, inverse, _stop} = Edit.apply(text, Edit.new(from, to, ins))

            # the inverse edit undoes it exactly
            {undone, _, _} = Edit.apply(new_text, inverse)
            assert Text.lines(undone) == Text.lines(text)

            {new_text, model_edit(lines, from, to, ins)}
        end)

      assert Text.lines(text) == lines
      assert Text.line_count(text) == length(lines)
      assert Enum.sum(Enum.map(text.chunks, &elem(&1, 0))) == length(lines)

      for {line, index} <- Enum.with_index(lines) do
        assert Text.line(text, index) == line
      end
    end
  end

  property "a position after an edit is carried to the same text" do
    check all(
            lines <-
              StreamData.list_of(StreamData.string(?a..?z, min_length: 1, max_length: 8),
                min_length: 2,
                max_length: 8
              ),
            ins <- StreamData.string([?A..?C, ?\n], max_length: 6),
            at_line <- StreamData.integer(0..7),
            at_col <- StreamData.integer(0..8),
            span <- StreamData.integer(0..3)
          ) do
      text = Text.new(lines)
      from = Text.clamp(text, {at_line, at_col})
      to = Text.clamp(text, {elem(from, 0), elem(from, 1) + span})
      edit = Edit.new(from, to, ins)
      {new_text, _, _} = Edit.apply(text, edit)

      # every position after the edit still has the same character under it
      for l <- 0..(length(lines) - 1),
          c <- 0..(String.length(Enum.at(lines, l)) - 1),
          {l, c} >= to do
        {ml, mc} = Edit.map({l, c}, edit, :right)
        assert String.at(Text.line!(new_text, ml), mc) == String.at(Enum.at(lines, l), c)
      end

      # a position exactly where text was inserted stays in front of it when asked to
      if from == to, do: assert(Edit.map(from, edit, :left) == from)

      # and positions before it do not move
      for l <- 0..elem(from, 0), c <- 0..String.length(Enum.at(lines, l)), {l, c} < from do
        assert Edit.map({l, c}, edit) == {l, c}
      end
    end
  end
end
