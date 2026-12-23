defmodule VimScenic.Core.MiscTest do
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Ex, Frame, Glob, Keymap, Keys, Buffer}

  describe "Keys" do
    test "parse splits notation into keys" do
      assert Keys.parse("ciwfoo<Esc>") == ["c", "i", "w", "f", "o", "o", "<Esc>"]
      assert Keys.parse("<C-w>v") == ["<C-w>", "v"]
      assert Keys.parse("a<lt>b") == ["a", "<", "b"]
      assert Keys.parse("x < y") == ["x", " ", "<", " ", "y"]
      assert Keys.parse("<Space><CR><BS>") == [" ", "<CR>", "<BS>"]
      assert Keys.parse("<M-x><C-S-v><F5>") == ["<M-x>", "<C-S-v>", "<F5>"]
      assert Keys.parse("<c-W>") == ["<C-w>"]
      assert Keys.parse("<C-[>") == ["<Esc>"]
    end

    test "a printable key press waits for its codepoint" do
      assert Keys.from_input({:key, {:key_a, 1, []}}) == nil
      assert Keys.from_input({:codepoint, {"a", []}}) == "a"
      assert Keys.from_input({:key, {:key_a, 1, [:shift]}}) == nil
      assert Keys.from_input({:codepoint, {"A", [:shift]}}) == "A"
      assert Keys.from_input({:key, {:key_a, 0, []}}) == nil
    end

    test "chords and keys that type nothing come from key events" do
      assert Keys.from_input({:key, {:key_esc, 1, []}}) == "<Esc>"
      assert Keys.from_input({:key, {:key_enter, 2, []}}) == "<CR>"
      assert Keys.from_input({:key, {:key_w, 1, [:ctrl]}}) == "<C-w>"
      assert Keys.from_input({:key, {:key_x, 1, [:alt]}}) == "<M-x>"
      assert Keys.from_input({:key, {:key_semicolon, 1, [:alt, :shift]}}) == "<M-:>"
      assert Keys.from_input({:key, {:key_v, 1, [:ctrl, :shift]}}) == "<C-S-v>"
      assert Keys.from_input({:key, {:key_tab, 1, [:shift]}}) == "<S-Tab>"
      # Ctrl-[ is Escape to every command, and comes as the chord it was
      # pressed as: a mapping may be for the one and not the other
      assert Keys.from_input({:key, {:key_leftbrace, 1, [:ctrl]}}) == "<C-[>"
      assert Keys.simplify("<C-[>") == "<Esc>"
      assert Keys.from_input({:key, {:key_i, 1, [:ctrl]}}) == "<C-i>"
      assert Keys.from_input({:key, {:key_m, 1, [:ctrl, :shift]}}) == "<C-S-m>"
      assert Keys.simplify("<C-S-m>") == "<S-CR>"
      assert Keys.from_input({:key, {:key_j, 1, [:ctrl]}}) == "<NL>"
      assert Keys.from_input({:key, {:key_leftctrl, 1, [:ctrl]}}) == nil
    end

    test "a codepoint typed with a command modifier is not text" do
      assert Keys.from_input({:codepoint, {"x", [:alt]}}) == nil
      assert Keys.from_input({:codepoint, {"w", [:ctrl]}}) == nil
    end
  end

  describe "Keymap" do
    test "exact, prefix and none" do
      map = Keymap.new([{:normal, "<C-w>v", "pane.split_vertical"}, {:normal, "gx", {:keys, "dd"}}])
      assert Keymap.lookup([map], :normal, ["<C-w>", "v"]) == {:exact, {"pane.split_vertical", []}}
      assert Keymap.lookup([map], :normal, ["<C-w>"]) == :prefix
      assert Keymap.lookup([map], :normal, ["g", "x"]) == {:exact, {:keys, "dd"}}
      assert Keymap.lookup([map], :normal, ["x"]) == :none
      assert Keymap.lookup([map], :insert, ["<C-w>"]) == :none
    end

    test "the first keymap wins" do
      local = Keymap.new([{:normal, "<CR>", "list.action"}])
      global = Keymap.new([{:normal, "<CR>", "other"}])
      assert Keymap.lookup([local, global], :normal, ["<CR>"]) == {:exact, {"list.action", []}}
      assert Keymap.lookup([nil, global], :normal, ["<CR>"]) == {:exact, {"other", []}}
    end

    test "delete removes a binding and its prefixes" do
      map = Keymap.new([{:normal, "ab", "x"}]) |> Keymap.delete(:normal, "ab")
      assert Keymap.lookup([map], :normal, ["a"]) == :none
    end
  end

  describe "Ex" do
    test "name, bang and argument" do
      assert Ex.parse("w") ==
               {:ok, %{range: nil, name: "w", command: {:vim, "write"}, bang: false, arg: ""}}

      assert Ex.parse("q!") ==
               {:ok, %{range: nil, name: "q", command: {:vim, "quit"}, bang: true, arg: ""}}

      assert Ex.parse("e  lib/app.ex") ==
               {:ok,
                %{range: nil, name: "e", command: {:vim, "edit"}, bang: false, arg: "lib/app.ex"}}

      assert {:ok, %{name: "b", command: {:vim, "buffer"}, arg: "2"}} = Ex.parse("b2")
    end

    test "a name is one of Vim's commands however it is cut short, one of the editor's own, or neither" do
      for typed <- ~w(s su sub substitute) do
        assert {:ok, %{command: {:vim, "substitute"}}} = Ex.parse(typed <> "/a/b/")
      end

      assert {:ok, %{command: {:vim, "suspend"}}} = Ex.parse("sus")
      # a name of the editor's own begins with a capital, and may hold digits
      assert {:ok, %{name: "Tree", command: {:own, "Tree"}}} = Ex.parse("Tree")
      assert {:ok, %{name: "Tree2", command: {:own, "Tree2"}, arg: "x"}} = Ex.parse("Tree2 x")
      assert {:ok, %{name: "frobnicate", command: nil}} = Ex.parse("frobnicate")
      # one of the commands that are not letters
      assert {:ok, %{name: "!", command: {:vim, "!"}, bang: false, arg: "ls -l"}} =
               Ex.parse("!ls -l")

      assert {:ok, %{name: "!", bang: false, arg: "!"}} = Ex.parse("!!")

      assert {:ok, %{name: ">", command: {:vim, ">"}, range: {{:abs, 1}, {:abs, 2}}}} =
               Ex.parse("2,3>")

      # what follows `:s`, `:d` and `:k` with no space
      assert {:ok, %{name: "s", command: {:vim, "substitute"}, arg: "gi"}} = Ex.parse("sgi")
      assert {:ok, %{name: "d", command: {:vim, "delete"}, arg: "l"}} = Ex.parse("dl")
      assert {:ok, %{name: "k", command: {:vim, "k"}, arg: "a"}} = Ex.parse("ka")
      # white space at the end of the argument is kept: to `:s` it is text
      assert {:ok, %{arg: "/a/b /"}} = Ex.parse("s/a/b /")
      assert {:ok, %{arg: "name  "}} = Ex.parse("e name  ")
      assert Ex.parse("(") == {:error, "E492: Not an editor command: ("}
      assert Ex.parse("  :: w") |> elem(1) |> Map.fetch!(:name) == "w"
    end

    test "addresses the editor parses and cannot follow yet are refused by name" do
      assert {:ok, %{range: {{:mark, "a", 0}, {:mark, "a", 0}}}} = Ex.parse("'a")

      # a mark is followed: whether it is set is the buffer's to say
      assert Ex.check_range({{:mark, "a", 0}, {:mark, "a", 0}}) == :ok
      assert Ex.check_range({{:mark, "<", 0}, {:mark, ">", 0}}) == :ok

      assert Ex.check_range({{:pattern, "two", :forward, 0}, {:cur, 0}}) ==
               {:error, "A pattern as a line address is not in this version"}

      assert {:ok, %{range: {{:pattern, "two", :forward, 0}, _}, name: ""}} = Ex.parse("/two/")
      assert {:ok, %{range: {{:pattern, "a/b", :backward, 1}, _}, name: "d"}} = Ex.parse("?a/b?+1d")
      assert {:ok, %{range: {{:pattern, :last_search, :forward, 0}, _}}} = Ex.parse("\\/")

      assert Ex.check_range({{:pattern, "two", :forward, 0}, {:cur, 0}}) ==
               {:error, "A pattern as a line address is not in this version"}

      # a sign with no number is one line, and `*` is the last selection
      assert {:ok, %{range: {{:cur, 1}, {:cur, 1}}, name: ""}} = Ex.parse("+")
      assert {:ok, %{range: {{:cur, -2}, {:cur, -2}}}} = Ex.parse("--")
      assert {:ok, %{range: {{:abs, 1}, {:last, -1}}, name: "d"}} = Ex.parse("2,$-d")
      assert {:ok, %{range: {{:mark, "<", 0}, {:mark, ">", 0}}, name: "s"}} = Ex.parse("*s/a/b/")
    end

    test "ranges" do
      assert {:ok, %{range: :all, name: "s", arg: "/a/b/g"}} = Ex.parse("%s/a/b/g")
      assert {:ok, %{range: {{:abs, 41}, {:abs, 41}}, name: ""}} = Ex.parse("42")
      assert {:ok, %{range: {{:abs, 1}, {:abs, 4}}, name: "d"}} = Ex.parse("2,5d")
      assert {:ok, %{range: {{:cur, 0}, {:last, 0}}}} = Ex.parse(".,$s/a/b/")
      assert {:ok, %{range: {{:mark, "<", 0}, {:mark, ">", 0}}}} = Ex.parse("'<,'>s/a/b/")
      assert {:ok, %{range: {{:cur, 0}, {:cur, 3}}}} = Ex.parse(".,.+3s/a/b/")
      assert {:ok, %{range: {{:last, 0}, {:last, 0}}, name: ""}} = Ex.parse("$")
    end

    test "substitute arguments" do
      assert Ex.substitute("/a/b/g") == {:ok, {"a", "b", ["g"]}}
      assert Ex.substitute("/a/b") == {:ok, {"a", "b", []}}
      assert Ex.substitute("#a/b#c#") == {:ok, {"a/b", "c", []}}
      # (the backslash stays: it is the pattern's to read)
      assert Ex.substitute("/a\\/b/c/") == {:ok, {"a\\/b", "c", []}}
      assert Ex.substitute("/\\d+/n/gi") == {:ok, {"\\d+", "n", ["g", "i"]}}
      assert {:error, _} = Ex.substitute("xaxbx")
    end

    test "words respects quotes" do
      assert Ex.words(~s(one "two three" four)) == ["one", "two three", "four"]
      assert Ex.words(~s(a\\ b c)) == ["a b", "c"]
    end
  end

  describe "Glob" do
    test "patterns" do
      assert Glob.match?("*.ex", "app.ex")
      refute Glob.match?("*.ex", "lib/app.ex")
      assert Glob.match?("**/*.ex", "lib/deep/app.ex")
      assert Glob.match?("**/*.ex", "app.ex")
      assert Glob.match?("lib/**", "lib/a/b.ex")
      assert Glob.match?("file?.txt", "file1.txt")
      assert Glob.match?("[ab]*.md", "a_notes.md")
      refute Glob.match?("[!ab]*.md", "a_notes.md")
    end

    test "ignore rules, the last match deciding" do
      rules = Glob.ignore_rules("# comment\n_build/\n*.log\n!keep.log\n/top_only.txt\ndocs/*.tmp\n")
      assert Glob.ignored?(rules, "_build", true)
      refute Glob.ignored?(rules, "_build", false)
      assert Glob.ignored?(rules, "deep/_build", true)
      assert Glob.ignored?(rules, "a/b/debug.log", false)
      refute Glob.ignored?(rules, "a/keep.log", false)
      assert Glob.ignored?(rules, "top_only.txt", false)
      refute Glob.ignored?(rules, "sub/top_only.txt", false)
      assert Glob.ignored?(rules, "docs/x.tmp", false)
      refute Glob.ignored?(rules, "other/x.tmp", false)
    end
  end

  describe "Frame" do
    defp frame(text, opts) do
      buf =
        text
        |> VimScenic.House.buffer()
        |> Buffer.attach(:v,
          rows: opts[:rows] || 5,
          cols: opts[:cols] || 20,
          cursor: opts[:cursor] || {0, 0}
        )

      buf =
        Enum.reduce(opts[:cmds] || [], buf, fn cmd, buf -> elem(Buffer.apply(buf, :v, cmd), 0) end)

      Frame.build(buf, :v)
    end

    test "carries only the rows that fit" do
      frame = frame(Enum.map_join(1..100, "\n", &"line #{&1}"), rows: 5)
      assert Enum.map(frame.rows, & &1.text) == ["line 1", "line 2", "line 3", "line 4", "line 5"]
      assert frame.total == 100
      assert frame.gutter == 4
    end

    test "the cursor is in display columns, relative to the view" do
      frame = frame("\tindented", cursor: {0, 1})
      assert hd(frame.rows).text == "    indented"
      assert frame.cursor == %{row: 0, col: 4, line: 0, column: 1}
    end

    test "long lines are clipped and scrolled horizontally" do
      frame = frame(String.duplicate("abcdefghij", 5), cols: 10, cursor: {0, 25})
      assert frame.left == 16
      assert hd(frame.rows).text == "ghijabcdef"
      assert frame.cursor.col == 9
    end

    test "a jump to a far line and column scrolls both ways" do
      text = Enum.map_join(1..100, "\n", fn n -> String.duplicate("x", 60) <> " hit #{n}" end)
      frame = frame(text, rows: 10, cols: 20, cmds: [{:goto, {79, 61}, :center}])

      assert frame.cursor.line == 79
      assert frame.cursor.row in 0..9
      # the least sideways scroll that shows the column: it is the last cell
      assert frame.left == 42
      assert frame.cursor.col == 19
      assert Enum.at(frame.rows, frame.cursor.row).text == String.duplicate("x", 18) <> " h"

      # and back to the left edge
      frame =
        frame(text,
          rows: 10,
          cols: 20,
          cmds: [{:goto, {79, 61}, :center}, {:goto, {3, 0}, :center}]
        )

      assert frame.left == 0
      assert frame.cursor == %{row: frame.cursor.row, col: 0, line: 3, column: 0}
    end

    test "a selection is reported per row" do
      frame =
        frame("one two\nthree\nfour",
          cmds: [{:goto, {0, 4}}, {:visual_begin, :char}, {:goto, {2, 1}}]
        )

      assert Enum.map(frame.rows, & &1.sel) == [{4, 8}, {0, 6}, {0, 2}]
      assert frame.visual == :char
    end

    test "search matches are reported per row" do
      frame = frame("one two one\nnone", cmds: [{:set_pattern, "one"}])
      assert Enum.map(frame.rows, & &1.matches) == [[{0, 3}, {8, 3}], [{1, 3}]]
    end

    test "decorations are clipped to the view" do
      buf = "0123456789abcdef" |> VimScenic.House.buffer() |> Buffer.attach(:v, rows: 2, cols: 8)

      frame =
        Frame.build(buf, :v,
          decorate: fn _, _ -> {[{2, 3, :keyword}, {6, 10, :string}], :added} end
        )

      assert hd(frame.rows).spans == [{2, 3, :keyword}, {6, 2, :string}]
      assert hd(frame.rows).bg == :added
    end
  end
end
