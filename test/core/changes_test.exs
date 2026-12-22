defmodule VimScenic.Core.ChangesTest do
  @moduledoc """
  `changedtick` and the record a buffer keeps of each change to its text,
  for listeners that follow a buffer without reading all of it again
  (change listeners, syntax trees, the language client).
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.{Buffer, Text}
  alias VimScenic.Oracle.Generator
  alias VimScenic.Sim

  doctest VimScenic.Core.Text, only: [byte_offset: 2]

  # The changes a marked text goes through as keys are typed.
  defp changes(marked, keys) do
    sim = Sim.start(marked)
    sim = Sim.keys(%{sim | buf: Buffer.listen(sim.buf)}, keys)
    {changes, _} = Buffer.take_changes(sim.buf)
    changes
  end

  # Apply change records to a text, as a listener keeping a copy would.
  defp replay(text, changes) do
    Enum.reduce(changes, text, fn c, text ->
      binary_part(text, 0, c.offset) <>
        c.text <>
        binary_part(text, c.offset + c.old_bytes, byte_size(text) - c.offset - c.old_bytes)
    end)
  end

  describe "changedtick" do
    test "is 2 for a buffer nothing has happened to, and goes up with every change" do
      buf = "one\ntwo" |> Buffer.from_string() |> Buffer.attach(:v)
      assert Buffer.changedtick(buf) == 2

      {buf, _} = Buffer.apply(buf, :v, {:operate, :delete, {:motion, :right}, nil})
      assert Buffer.changedtick(buf) == 3
      # undo and redo are changes too
      {buf, _} = Buffer.apply(buf, :v, {:undo, nil})
      assert Buffer.changedtick(buf) == 4
      {buf, _} = Buffer.apply(buf, :v, {:redo, nil})
      assert Buffer.changedtick(buf) == 5
    end

    test "stays where it is when nothing changed" do
      buf = "one" |> Buffer.from_string() |> Buffer.attach(:v)

      for cmd <- [
            {:move, :line_end, nil},
            {:operate, :yank, :line, nil},
            {:visual_begin, :char},
            {:undo, nil},
            {:scroll, :half, 1}
          ] do
        {after_, _} = Buffer.apply(buf, :v, cmd)
        assert Buffer.changedtick(after_) == 2, inspect(cmd)
      end

      # deleting the one empty line of an empty buffer deletes nothing
      empty = "" |> Buffer.from_string() |> Buffer.attach(:v)
      {after_, _} = Buffer.apply(empty, :v, {:operate, :delete, :line, nil})
      assert Buffer.changedtick(after_) == 2
    end

    test "a text replaced whole, as on a reload, is one change" do
      buf = "one" |> Buffer.from_string() |> Buffer.listen()
      buf = Buffer.reset(buf, Text.new(["two", "three"]))
      assert Buffer.changedtick(buf) == 3

      assert {[%{start: {0, 0}, offset: 0, old_bytes: 3, new_bytes: 9, text: "two\nthree"} = c], _} =
               Buffer.take_changes(buf)

      assert {c.first, c.last, c.new_last} == {0, 1, 2}
    end
  end

  describe "a change record" do
    test "is kept only while someone listens" do
      buf = "one" |> Buffer.from_string() |> Buffer.attach(:v)
      {buf, _} = Buffer.apply(buf, :v, {:operate, :delete, {:motion, :right}, nil})
      assert Buffer.take_changes(buf) == {[], buf}

      buf = Buffer.listen(buf)
      {buf, _} = Buffer.apply(buf, :v, {:operate, :delete, {:motion, :right}, nil})
      assert {[%{tick: 4}], taken} = Buffer.take_changes(buf)
      # taken once, they are not given again
      assert Buffer.take_changes(taken) == {[], taken}
      # and listening no more drops what was waiting
      assert Buffer.take_changes(Buffer.listen(buf, false)) |> elem(0) == []
    end

    test "says which bytes went and what came, with the numbers Neovim gives a listener" do
      # (the same edits in Neovim 0.13, read from on_bytes and on_lines)
      assert [c] = changes("|one two\nthree\nfour", "x")

      assert {c.start, c.offset, c.old_end, c.old_bytes, c.new_end, c.new_bytes} ==
               {{0, 0}, 0, {0, 1}, 1, {0, 0}, 0}

      assert {c.first, c.last, c.new_last, c.text} == {0, 1, 1, ""}

      assert [c] = changes("|xyne two\nthree\nfour", "dd")

      assert {c.start, c.offset, c.old_end, c.old_bytes, c.new_end, c.new_bytes} ==
               {{0, 0}, 0, {1, 0}, 9, {0, 0}, 0}

      assert {c.first, c.last, c.new_last} == {0, 2, 1}

      assert [c] = changes("three\na\n|b\nabthree four", "~")

      assert {c.start, c.offset, c.old_end, c.old_bytes, c.new_end, c.new_bytes, c.text} ==
               {{2, 0}, 8, {0, 1}, 1, {0, 1}, 1, "B"}

      assert [c] = changes("three\na\n|z\nabthree four", ":s/z/zz/<CR>")

      assert {c.start, c.offset, c.old_end, c.old_bytes, c.new_end, c.new_bytes} ==
               {{2, 0}, 8, {0, 1}, 1, {0, 2}, 2}
    end

    test "counts bytes, not characters" do
      assert [c] = changes("né |x\nü", "x")
      assert {c.start, c.offset, c.old_bytes} == {{0, 4}, 4, 1}

      assert [c] = changes("né x\n|ü", "x")
      assert {c.start, c.offset, c.old_end, c.old_bytes} == {{1, 0}, 6, {0, 2}, 2}
    end

    test "undo and redo are recorded as the changes they are" do
      assert [deleted, restored, again] = changes("one |two", "dwu<C-r>")
      assert {deleted.old_bytes, deleted.new_bytes} == {3, 0}
      assert {restored.old_bytes, restored.text} == {0, "two"}
      assert {again.old_bytes, again.new_bytes} == {3, 0}
      assert Enum.map([deleted, restored, again], & &1.tick) == [3, 4, 5]
    end
  end

  property "the records, applied in order to the text as it was, give the text as it is" do
    check all(
            fixture <- Generator.fixture(tabs: true),
            keys <- Generator.keys(:mixed),
            max_runs: 400
          ) do
      sim = Sim.start(fixture)
      before = Sim.text(sim)
      sim = Sim.keys(%{sim | buf: Buffer.listen(sim.buf)}, keys)
      {changes, buf} = Buffer.take_changes(sim.buf)

      assert replay(before, changes) == Sim.text(sim)

      # each change is one tick, and the last is the buffer's
      ticks = Enum.map(changes, & &1.tick)
      assert ticks == Enum.to_list(3..(length(changes) + 2)//1)
      assert Buffer.changedtick(buf) == length(changes) + 2
    end
  end

  property "each record's lines and columns say the same as its bytes" do
    check all(
            fixture <- Generator.fixture(tabs: true),
            keys <- Generator.keys(:mixed),
            max_runs: 400
          ) do
      sim = Sim.start(fixture)
      sim = Sim.keys(%{sim | buf: Buffer.listen(sim.buf)}, keys)
      {changes, _} = Buffer.take_changes(sim.buf)

      Enum.reduce(changes, Sim.text(Sim.start(fixture)), fn c, text ->
        lines = String.split(text, "\n")
        {line, column} = c.start

        # `offset` is where `start` is
        before = lines |> Enum.take(line) |> Enum.map(&(byte_size(&1) + 1)) |> Enum.sum()
        assert c.offset == before + column

        # the text that went ran as far as `old_end` says, and as many lines
        removed = binary_part(text, c.offset, c.old_bytes)
        assert c.old_end == span(removed)
        assert c.new_end == span(c.text)
        assert c.last - c.first == elem(c.old_end, 0) + 1
        assert c.new_last - c.first == elem(c.new_end, 0) + 1

        text = replay(text, [c])
        # lines outside the changed ones are as they were
        now = String.split(text, "\n")
        assert Enum.take(now, c.first) == Enum.take(lines, c.first)
        assert Enum.drop(now, c.new_last) == Enum.drop(lines, c.last)
        text
      end)
    end
  end

  defp span(text) do
    case String.split(text, "\n") do
      [one] -> {0, byte_size(one)}
      many -> {length(many) - 1, byte_size(List.last(many))}
    end
  end
end
