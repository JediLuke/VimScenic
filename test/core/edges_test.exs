defmodule VimScenic.Core.EdgesTest do
  @moduledoc """
  The corners of the pure core that no key sequence reaches: defaults,
  views that do not exist, commands that do not exist, and the arguments a
  caller could get wrong.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Buffer, Diff, Edit, Ex, Frame, Fuzzy, Glob, Keymap, Keys, Layout, Motion}
  alias VimScenic.Core.{Pattern, Text, TextObject, Vim}

  defp buffer(string, opts \\ []) do
    string
    |> VimScenic.House.buffer()
    |> Buffer.attach(:v, Keyword.merge([rows: 10, cols: 40], opts))
  end

  defp lines(buf), do: Text.lines(buf.text)

  defp run(buf, cmd, view \\ :v) do
    {buf, receipt} = Buffer.apply(buf, view, cmd)
    assert receipt.error == nil, "#{inspect(cmd)} failed: #{receipt.error}"
    buf
  end

  describe "Buffer views" do
    test "a view attached with no options starts at the top" do
      buf = Buffer.attach(VimScenic.House.buffer("one\ntwo"), :plain)
      assert buf.views[:plain].cursor == {0, 0}
      assert buf.views[:plain].top == 0
    end

    test "a view attached from another starts where that one is" do
      buf = buffer("one\ntwo\nthree") |> run({:goto, {2, 1}}) |> Buffer.attach(:other, from: :v)
      assert buf.views[:other].cursor == {2, 1}
    end

    test "resizing a view that does not exist changes nothing" do
      buf = buffer("one")
      assert Buffer.resize(buf, :nobody, 5, 5) == buf
    end

    test "reset replaces the text, drops the history and clamps every cursor" do
      buf =
        buffer("one\ntwo\nthree") |> run({:goto, {2, 4}}) |> run({:operate, :delete, :line, nil})

      assert Buffer.dirty?(buf)
      {text, _} = Text.from_string("x\n")
      buf = Buffer.reset(buf, text)
      assert lines(buf) == ["x"]
      assert buf.views[:v].cursor == {0, 0}
      refute Buffer.dirty?(buf)
      {_, receipt} = Buffer.apply(buf, :v, {:undo, 1})
      assert receipt.error == "Already at oldest change"
    end

    test "detaching the view that was typing closes its change" do
      buf =
        buffer("one")
        |> Buffer.attach(:w)
        |> run({:insert_begin, :before})
        |> run({:insert_text, "x"})

      buf = Buffer.detach(buf, :v)
      assert buf.group == nil
      # the change is one undo step, undone from the other view
      assert lines(run(buf, {:undo, 1}, :w)) == ["one"]
    end

    test "an edit in one view carries another view's selection along" do
      buf = buffer("one\ntwo\nthree") |> Buffer.attach(:w)
      buf = buf |> run({:goto, {1, 1}}) |> run({:visual_begin, :char}) |> run({:goto, {2, 2}})
      assert buf.views[:v].visual.anchor == {1, 1}
      # a line is put in above, from the other view
      buf = buf |> run({:insert_begin, :open_above}, :w) |> run(:insert_end, :w)
      assert buf.views[:v].visual.anchor == {2, 1}
      assert buf.views[:v].cursor == {3, 2}
    end

    test "an edit above keeps a scrolled view on the lines it showed" do
      text = Enum.map_join(1..50, "\n", &"l#{&1}")
      buf = buffer(text, rows: 5) |> Buffer.attach(:w, rows: 5, cols: 40)
      buf = run(buf, {:goto, {30, 0}})
      top = buf.views[:v].top
      buf = buf |> run({:insert_begin, :open_above}, :w) |> run(:insert_end, :w)
      assert buf.views[:v].top == top + 1
      assert buf.views[:v].cursor == {31, 0}
    end
  end

  describe "Buffer commands" do
    test "a command it does not know is an error, and the buffer is unchanged" do
      buf = buffer("one")
      {after_, receipt} = Buffer.apply(buf, :v, :no_such_command)
      assert receipt.error == "unknown command: :no_such_command"
      assert unchanged?(after_, buf)
    end

    test "an operator it does not know is an error" do
      {_, receipt} = Buffer.apply(buffer("one"), :v, {:operate, :explode, :line, nil})
      assert receipt.error == "unknown operator explode"
    end

    # (all but where the command began, which the buffer notes for undo)
    defp unchanged?(a, b), do: %{a | origin: nil} == %{b | origin: nil}

    test "swapping the ends of a selection that does not exist does nothing" do
      buf = buffer("one")
      assert unchanged?(run(buf, :visual_swap), buf)
    end

    test "reselecting with no selection before fails quietly" do
      {_, receipt} = Buffer.apply(buffer("one"), :v, :visual_reselect)
      assert receipt.error == ""
    end

    test "reselecting reports which kind of selection it was" do
      buf = buffer("one\ntwo") |> run({:visual_begin, :line}) |> run(:visual_end)
      {buf, receipt} = Buffer.apply(buf, :v, :visual_reselect)
      assert receipt.visual == :line
      assert buf.views[:v].visual.type == :line
    end

    test "substitute takes its range as line numbers, the current line, or the last selection" do
      sub = fn buf, range -> run(buf, {:substitute, range, "o", "0", []}) end
      assert lines(sub.(buffer("o\no\no"), {1, 2})) == ["o", "0", "0"]
      assert lines(sub.(buffer("o\no\no"), :current)) == ["0", "o", "o"]
      assert lines(sub.(buffer("o\no\no"), nil)) == ["0", "o", "o"]
      assert lines(sub.(buffer("o\no\no"), :all)) == ["0", "0", "0"]
      # with no selection ever made, '<,'> names no lines, as in Vim
      {_, receipt} = Buffer.apply(buffer("o\no\no"), :v, {:substitute, :marks, "o", "0", []})
      assert receipt.error == "E20: Mark not set"
      assert lines(sub.(buffer("o\no\no"), {{:abs, 0}, {:last, -1}})) == ["0", "0", "o"]
    end

    test "a range that runs off either end is clamped to the text" do
      buf = run(buffer("o\no"), {:substitute, {{:abs, 0}, {:abs, 99}}, "o", "0", []})
      assert lines(buf) == ["0", "0"]
      buf = run(buffer("o\no"), {:substitute, {{:cur, -5}, {:cur, 0}}, "o", "0", []})
      assert lines(buf) == ["0", "o"]
    end

    test "an edit that changes nothing leaves the buffer as it was saved" do
      buf = buffer("")
      # the one empty line of an empty text is no line to delete: as in Vim,
      # nothing is kept for undo
      buf = run(buf, {:operate, :delete, :line, nil})
      refute Buffer.dirty?(buf)
      assert buf.revision == buffer("").revision
      assert buf.undo == []

      # `x` there deletes nothing either, but is a step `u` takes back
      buf = run(buf, {:operate, :delete, {:motion, :right}, nil})
      refute Buffer.dirty?(buf)
      assert buf.revision == buffer("").revision
      assert [%{edits: []}] = buf.undo
    end

    test "a read-only buffer refuses every change" do
      buf = "one" |> VimScenic.House.buffer(read_only: true) |> Buffer.attach(:v, rows: 5, cols: 20)

      for cmd <- [
            {:operate, :delete, :line, nil},
            {:insert_begin, :before},
            {:replace_char, "x", 1}
          ] do
        {after_, receipt} = Buffer.apply(buf, :v, cmd)
        assert receipt.error == "Buffer is read-only"
        assert lines(after_) == ["one"]
      end
    end

    test "rows between two lines are counted both ways" do
      view = buffer("a\nb\nc\nd").views[:v]
      assert Buffer.rows_between(view, 1, 3) == 2
      assert Buffer.rows_between(view, 3, 1) == -2
      filled = %{view | fill: %{2 => 3}}
      assert Buffer.rows_between(filled, 1, 3) == 5
      assert Buffer.rows_between(filled, 3, 1) == -5
      assert Buffer.display_row(filled, 3) == 6
      assert Buffer.display_row(filled, 1) == 1
    end
  end

  describe "indenting" do
    defp shifted(line, keys_cmd, opts) do
      buf =
        Enum.reduce(opts, buffer(line), fn {name, value}, buf ->
          Buffer.put_option(buf, :local, name, value)
        end)

      buf |> run({:operate, keys_cmd, :line, nil}) |> lines() |> hd()
    end

    test "with expandtab the indent is rewritten in spaces" do
      assert shifted("\tx", :indent, []) == "      x"
      assert shifted("\tx", :outdent, []) == "  x"
      assert shifted("  \tx", :outdent, []) == "  x"
    end

    test "with noexpandtab it is rewritten in tabs, then spaces" do
      opts = [{"expandtab", false}, {"tabstop", 4}, {"shiftwidth", 4}]
      assert shifted("x", :indent, opts) == "\tx"
      assert shifted("\tx", :indent, opts) == "\t\tx"
      assert shifted("\t\tx", :outdent, opts) == "\tx"
      assert shifted("      x", :outdent, opts) == "  x"
      assert shifted("  x", :indent, opts) == "\t  x"
    end

    test "an outdent stops at the margin" do
      assert shifted(" x", :outdent, []) == "x"
      assert shifted("x", :outdent, []) == "x"
    end

    test "a line that is only white space is shifted; an empty one is left empty" do
      assert shifted("  ", :indent, []) == "    "
      assert shifted("", :indent, []) == ""
    end
  end

  describe "Text" do
    test "to_string and to_iodata take their line ending and final newline" do
      text = Text.new(["a", "b"])
      assert Text.to_string(text) == "a\nb"
      assert Text.to_string(text, "\r\n", true) == "a\r\nb\r\n"
      assert IO.iodata_to_binary(Text.to_iodata(text)) == "a\nb\n"
      assert IO.iodata_to_binary(Text.to_iodata(text, "\r\n", false)) == "a\r\nb"
    end

    test "an empty list of lines is one empty line" do
      assert Text.lines(Text.new([])) == [""]
      assert Text.lines(Text.new()) == [""]
      assert Text.line_count(Text.new([])) == 1
    end

    test "end_pos is after the last character of the last line" do
      assert Text.end_pos(Text.new(["one", "three"])) == {1, 5}
      assert Text.end_pos(Text.new()) == {0, 0}
    end

    test "a range given backwards is empty" do
      text = Text.new(["one", "two"])
      assert Text.range(text, {1, 0}, {0, 2}) == ""
      assert Text.range(text, {0, 2}, {0, 1}) == ""
      assert Text.range(text, {0, 1}, {1, 2}) == "ne\ntw"
    end

    test "a line that does not exist is nil, or empty when asked for firmly" do
      text = Text.new(["one"])
      assert Text.line(text, 5) == nil
      assert Text.line(text, -1) == nil
      assert Text.line!(text, 5) == ""
      assert Text.line_len(text, 5) == 0
    end
  end

  describe "Edit" do
    test "an edit given back to front is put the right way round" do
      assert Edit.new({2, 0}, {1, 3}, "x") == %{from: {1, 3}, to: {2, 0}, text: "x"}
      assert Edit.new({1, 3}, {2, 0}, "x") == %{from: {1, 3}, to: {2, 0}, text: "x"}
    end
  end

  describe "Layout" do
    test "focusing a pane that is not there changes nothing" do
      layout = Layout.new(1)
      assert Layout.focus(layout, 7) == layout
    end

    test "there is no room to split a pane that is not there" do
      refute Layout.room?(Layout.new(1), 7, :row, {100, 30})
      assert Layout.room?(Layout.new(1), 1, :row, {100, 30})
      refute Layout.room?(Layout.new(1), 1, :row, {10, 30})
      refute Layout.room?(Layout.new(1), 1, :column, {100, 3})
    end

    test "only, for a pane that is not there, changes nothing" do
      layout = Layout.split(Layout.new(1), 1, :row, 2)
      assert Layout.only(layout, 9) == layout
      assert Layout.panes(Layout.only(layout, 2)) == [2]
    end

    test "a pane that is not there has no neighbour" do
      rects = Layout.rects(Layout.new(1), {100, 30})
      assert Layout.neighbor(rects, 9, :left) == nil
      assert Layout.neighbor(rects, 1, :left) == nil
    end

    test "closing a pane that is not there is an error" do
      assert Layout.close(Layout.new(1), 9) == {:error, :unknown}
      assert Layout.close(Layout.new(1), 1) == {:error, :last}
    end
  end

  describe "Glob" do
    test "a compiled glob can be matched directly" do
      regex = Glob.compile("*.ex")
      assert Glob.match?(regex, "a.ex")
      refute Glob.match?(regex, "a.exs")
    end

    test "an unclosed bracket is a literal bracket" do
      assert Glob.match?("a[b", "a[b")
      refute Glob.match?("a[b", "ab")
    end

    test "a class can be negated" do
      assert Glob.match?("[!a]x", "bx")
      refute Glob.match?("[!a]x", "ax")
    end

    test "one ignore file says ignored, kept, or nothing at all" do
      rules = Glob.ignore_rules("*.log\n!keep.log\nbuild/\n")
      assert Glob.decision(rules, "a.log", false) == :ignored
      assert Glob.decision(rules, "keep.log", false) == :kept
      assert Glob.decision(rules, "a.txt", false) == nil
      # a rule ending in a slash is about directories only
      assert Glob.decision(rules, "build", true) == :ignored
      assert Glob.decision(rules, "build", false) == nil
      refute Glob.ignored?(rules, "keep.log", false)
      assert Glob.ignored?(rules, "sub/dir/x.log", false)
    end

    test "an ignore rule that starts with a backslash names a file that starts with ! or #" do
      rules = Glob.ignore_rules("\\!important\n")
      assert Glob.ignored?(rules, "!important", false)
      refute Glob.ignored?(rules, "important", false)
    end
  end

  describe "Keymap" do
    test "a keymap can be made empty or from entries" do
      assert Keymap.to_list(Keymap.new()) == []
      map = Keymap.new([{:normal, "gx", {"a.command", %{}}}])
      assert Keymap.lookup([map], :normal, ["g", "x"]) == {:exact, {"a.command", %{}}}
      assert Keymap.lookup([map], :normal, ["g"]) == :prefix
      assert Keymap.lookup([map], :normal, ["z"]) == :none
    end

    test "deleting from a mode that has no bindings changes nothing" do
      map = Keymap.new()
      assert Keymap.delete(map, :visual, "gx") == map
    end
  end

  describe "Keys" do
    test "names are read without regard to case, and Alt is Meta" do
      assert Keys.parse("<A-x>") == ["<M-x>"]
      assert Keys.parse("<a-X>") == ["<M-X>"]
      assert Keys.parse("<f5>") == ["<F5>"]
      assert Keys.parse("<C-f12>") == ["<C-F12>"]
      assert Keys.parse("<c-space>") == ["<C-Space>"]
      assert Keys.parse("<D-s>") == ["<D-s>"]
    end

    test "Ctrl-m and Ctrl-i are Enter and Tab, as in a terminal" do
      assert Keys.parse("<C-m>") == ["<CR>"]
      assert Keys.parse("<C-i>") == ["<Tab>"]
      assert Keys.parse("<C-[>") == ["<Esc>"]
    end

    test "something in angle brackets that is no key is typed as written" do
      assert Keys.parse("<>") == ["<", ">"]
      assert Keys.parse("<C->") == ["<", "C", "-", ">"]
      assert Keys.parse("a<b") == ["a", "<", "b"]
    end

    test "function keys and the keypad come from key events, with their modifiers" do
      assert Keys.from_input({:key, {:key_f5, 1, []}}) == "<F5>"
      assert Keys.from_input({:key, {:key_f12, 1, [:shift]}}) == "<S-F12>"
      assert Keys.from_input({:key, {:key_f1, 1, [:ctrl]}}) == "<C-F1>"
      assert Keys.from_input({:key, {:key_kpenter, 1, []}}) == "<CR>"
      assert Keys.from_input({:key, {:key_s, 1, [:meta]}}) == "<D-s>"
      assert Keys.from_input({:key, {:key_space, 1, [:ctrl]}}) == "<C-Space>"
      assert Keys.from_input({:key, {:key_1, 1, [:alt]}}) == "<M-1>"
      assert Keys.from_input({:key, {:key_1, 1, [:alt, :shift]}}) == "<M-!>"
    end

    test "a key release and an unknown key are nothing" do
      assert Keys.from_input({:key, {:key_esc, 0, []}}) == nil
      assert Keys.from_input({:key, {:key_no_such_key, 1, [:ctrl]}}) == nil
      assert Keys.from_input({:cursor_pos, {1, 2}}) == nil
    end
  end

  describe "Ex" do
    test "a range with nothing after the comma ends at the current line" do
      assert {:ok, %{range: {{:abs, 1}, {:cur, 0}}, name: "d"}} = Ex.parse("2,d")
    end

    test "offsets apply to every kind of address" do
      assert {:ok, %{range: {{:abs, 3}, {:last, -2}}}} = Ex.parse("2+2,$-2d")
      assert {:ok, %{range: {{:mark, "<", 1}, {:mark, ">", -1}}}} = Ex.parse("'<+1,'>-1d")
      assert {:ok, %{range: {{:cur, 1}, {:cur, 3}}}} = Ex.parse(".+1,.+3d")
      assert {:ok, %{range: {{:cur, 0}, {:cur, 1}}}} = Ex.parse(".,+1d")
      # a line before the first is the first
      assert {:ok, %{range: {{:abs, 0}, _}}} = Ex.parse("1-5,2d")
    end

    test "substitute needs an argument, and a delimiter that is punctuation" do
      # `:s` alone, and `:s` with only flags, do the last substitute again
      for arg <- ["", "g", "gi", "c", "3"] do
        assert Ex.substitute(arg) ==
                 {:error, "Repeating the last substitute is not in this version"}
      end

      assert {:error, "E146: " <> _} = Ex.substitute("xaxbx")
      assert Ex.substitute("/a") == {:ok, {"a", "", []}}
      assert Ex.substitute("/a/b") == {:ok, {"a", "b", []}}
      assert Ex.substitute("#a/b#c#g") == {:ok, {"a/b", "c", ["g"]}}
      # (the backslash stays: it is the pattern's to read)
      assert Ex.substitute("/a\\/b/c/") == {:ok, {"a\\/b", "c", []}}
    end

    test "substitute takes the flags it has, and refuses the rest by name" do
      assert Ex.substitute("/a/b/gIne") == {:ok, {"a", "b", ["g", "I", "n", "e"]}}
      # a flag that asks to confirm is never dropped and the change made anyway
      assert Ex.substitute("/a/b/gc") == {:error, "The c flag of :s is not in this version"}
      assert Ex.substitute("/a/b/&") == {:error, "The & flag of :s is not in this version"}
      assert Ex.substitute("/a/b/ 3") == {:error, "The count of :s is not in this version"}
      assert Ex.substitute("/a/b/x") == {:error, "E488: Trailing characters: x"}
    end

    test "the n flag of :s counts and changes nothing; with e, no match is no error" do
      {buf, receipt} =
        Buffer.apply(buffer("a a\nb\na"), :v, {:substitute, :all, "a", "x", ["g", "n"]})

      assert lines(buf) == ["a a", "b", "a"]
      assert receipt.message == "3 matches on 2 lines"
      refute Buffer.dirty?(buf)

      {buf, receipt} = Buffer.apply(buffer("a"), :v, {:substitute, :all, "a", "x", ["n"]})
      assert {lines(buf), receipt.message} == {["a"], "1 match on 1 line"}

      {_, receipt} = Buffer.apply(buffer("a"), :v, {:substitute, :all, "z", "x", []})
      assert receipt.error == "E486: Pattern not found: z"
      {buf, receipt} = Buffer.apply(buffer("a"), :v, {:substitute, :all, "z", "x", ["e"]})
      assert {lines(buf), receipt.error} == {["a"], nil}
    end

    test "fields splits on its first character" do
      assert Ex.fields("") == []
      assert Ex.fields("/a/b/") == ["a", "b", ""]
      assert Ex.fields(",a\\,b,c") == ["a,b", "c"]
    end

    test "words keeps a backslash unless it escapes a space or a quote" do
      assert Ex.words(~S(a\ b c)) == ["a b", "c"]
      assert Ex.words(~S(\d+ \1)) == ["\\d+", "\\1"]
      assert Ex.words(~S("a b" 'c d')) == ["a b", "c d"]
      assert Ex.words(~S(say \"hi\")) == ["say", "\"hi\""]
      assert Ex.words("  spaced   out  ") == ["spaced", "out"]
      assert Ex.words("") == []
    end

    test "a file name keeps its spaces, escaped or not" do
      assert Ex.file_name(~S(my\ notes.txt)) == "my notes.txt"
      assert Ex.file_name("my notes.txt") == "my notes.txt"
      assert Ex.file_name(~S(a\b.txt)) == ~S(a\b.txt)
    end

    test "a line that is not a command at all is refused" do
      assert {:ok, %{name: "", range: {{:abs, 4}, _}}} = Ex.parse("5")
      assert {:ok, %{name: "w", bang: true, arg: "a.txt"}} = Ex.parse(":w! a.txt")
    end
  end

  describe "Motion" do
    test "resolve can be called without a context" do
      text = Text.new(["one two"])
      assert {:ok, %{pos: {0, 4}}} = Motion.resolve(text, {0, 0}, :word_fwd, 1)
    end

    test "a motion it does not know is an error" do
      assert Motion.resolve(Text.new(["one"]), {0, 0}, :teleport, 1, %{}) == :error
    end

    test "the leading white space of a line" do
      assert Motion.leading_ws("  \tx") == "  \t"
      assert Motion.leading_ws("x") == ""
      assert Motion.leading_ws("") == ""
    end

    test "a bracket's partner is not looked for across more than five thousand lines" do
      far = ["("] ++ List.duplicate("x", 5_100) ++ [")"]
      assert Motion.resolve(Text.new(far), {0, 0}, :match_pair, nil, %{}) == :error
      near = ["("] ++ List.duplicate("x", 100) ++ [")"]
      assert {:ok, %{pos: {101, 0}}} = Motion.resolve(Text.new(near), {0, 0}, :match_pair, nil, %{})
    end
  end

  describe "TextObject" do
    test "an object it does not know is an error" do
      assert TextObject.resolve(Text.new(["one"]), {0, 0}, {:inner, "?"}) == :error
    end

    test "brackets are found however far apart they are, as in Vim" do
      far = Text.new(["("] ++ List.duplicate("x", 5_100) ++ [")"])
      assert {:ok, {{1, 0}, {5_101, 0}, :char}} = TextObject.resolve(far, {2_500, 0}, {:inner, "("})
      assert {:ok, {{1, 0}, {5_101, 0}, :char}} = TextObject.resolve(far, {0, 0}, {:inner, "("})
      assert {:ok, {{1, 0}, {5_101, 0}, :char}} = TextObject.resolve(far, {5_100, 0}, {:inner, "("})
      # and a hundred thousand lines with no bracket in them are passed over quickly
      none = Text.new(List.duplicate("x", 100_000))
      {time, result} = :timer.tc(fn -> TextObject.resolve(none, {50_000, 0}, {:inner, "("}) end)
      assert result == :error
      assert time < 1_000_000
      near = Text.new(["("] ++ List.duplicate("x", 50) ++ [")"])
      assert {:ok, {{1, 0}, {51, 0}, :char}} = TextObject.resolve(near, {50, 0}, {:inner, "("})
    end

    test "nested brackets on later lines are skipped over" do
      text = Text.new(["(a", "(b)", "c)"])
      assert {:ok, {{0, 0}, {2, 2}, :char}} = TextObject.resolve(text, {0, 1}, {:around, "("})
    end
  end

  describe "Vim, called directly" do
    test "feed can be called without a context" do
      {vim, cmds} = Vim.feed(Vim.new(), "x")
      assert vim.mode == :normal
      assert [{:buf, _, _}] = cmds
    end

    test "typing into a command line that is not open does nothing" do
      vim = Vim.new()
      assert Vim.type(vim, "abc") == vim
      assert Vim.set_cmdline(vim, "abc") == vim
    end

    test "typing into an open command line goes in at its cursor" do
      {vim, _} = Vim.feed(Vim.new(), ":")
      vim = Vim.type(vim, "wq")
      assert vim.cmdline.text == "wq"
      {vim, _} = Vim.feed(vim, "<Left>")
      assert Vim.type(vim, "X").cmdline.text == "wXq"
      assert Vim.set_cmdline(vim, "e file").cmdline == %{vim.cmdline | text: "e file", pos: 6}
    end

    test "visual/2 names the mode for each kind of selection" do
      assert Vim.visual(Vim.new(), :char).mode == :visual
      assert Vim.visual(Vim.new(), :line).mode == :visual_line
    end
  end

  describe "Frame, Fuzzy, Diff and Pattern" do
    test "a frame for a view whose cursor is off its rows has no caret" do
      text = Enum.map_join(1..50, "\n", &"l#{&1}")
      buf = buffer(text, rows: 5)
      # put the cursor where the view is not, as another view's edit can
      view = %{buf.views[:v] | cursor: {40, 0}}
      frame = Frame.build(%{buf | views: %{v: view}}, :v)
      assert frame.cursor == nil
      assert length(frame.rows) == 5
    end

    test "a capital after a lower-case letter starts a word, for scoring" do
      [camel] = Fuzzy.filter(["openFile"], "of")
      [plain] = Fuzzy.filter(["openfile"], "of")
      assert camel.score > plain.score
      assert camel.positions == [0, 4]
    end

    test "lines put in before lines taken out are still one change" do
      aligned = Diff.align(["a", "x", "b"], ["a", "y", "z", "b"])
      assert [%{}] = aligned.hunks
      assert Diff.align(["a"], ["a"]).hunks == []
    end

    test "a pattern that does not compile says why" do
      assert {:error, "invalid pattern: " <> _} = Pattern.compile("(")
      assert {:ok, _} = Pattern.compile("(", literal: true)
    end
  end
end
