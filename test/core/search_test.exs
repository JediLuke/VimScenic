defmodule VimScenic.Core.SearchTest do
  @moduledoc """
  Searching and substituting through the grammar and the buffer, with
  patterns in Vim's syntax: what moves, what changes, what is said and what
  is highlighted. (The same in Neovim is `test/oracle/search_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.Frame
  alias VimScenic.Sim

  defp sim(marked, keys, opts \\ []), do: marked |> Sim.start(opts) |> Sim.keys(keys)

  defp options(extra), do: [options: Map.merge(Map.new(VimScenic.House.options()), Map.new(extra))]

  # what the frame highlights, as `{line, [{column, length}]}` of the lines that have any
  defp highlighted(sim) do
    [view] = Map.keys(sim.buf.views)
    for row <- Frame.build(sim.buf, view).rows, row.matches != [], do: {row.line, row.matches}
  end

  describe "searching" do
    test "a pattern is Vim's" do
      assert Sim.run("|x (a) a+ a", "/(a)<CR>") == "x |(a) a+ a"
      assert Sim.run("|x (a) a+ a", "/a+<CR>") == "x (a) |a+ a"
      assert Sim.run("|x aa a", "/a\\+ <CR>") == "x |aa a"
      assert Sim.run("|x foo food", "/\\<foo\\>.<CR>n") == "x |foo food"
      assert Sim.run("|one\ntwo\nthree", "/o\\nt<CR>") == "one\ntw|o\nthree"
    end

    test "what is not found, or is not a pattern, is said and moves nothing" do
      s = sim("|one two", "/zzz<CR>")
      assert Sim.render(s) == "|one two"
      assert hd(s.errors) == "E486: Pattern not found: zzz"

      s = sim("|one two", "/\\(<CR>")
      assert Sim.render(s) == "|one two"
      assert hd(s.errors) == "E54: Unmatched \\("

      assert hd(sim("|one", "n").errors) == "E35: No previous regular expression"
    end

    test "* makes a pattern of the word, and what means something in it is escaped" do
      s = sim("|ab abc ab", "*")
      assert Sim.render(s) == "ab abc |ab"
      assert s.search == %{source: "\\<ab\\>", dir: :forward, no_scs: true}
      # not a word (and no word after it on the line): no \< and \>, and
      # every character itself
      s = sim("|.* -- .*", "*")
      assert Sim.render(s) == ".* -- |.*"
      assert s.search.source == "\\.\\*"
    end

    test "* does not go by 'smartcase', and n after it does not either" do
      both = options(%{"ignorecase" => true, "smartcase" => true})
      assert Sim.run("|Foo foo Foo", "*", both) == "Foo |foo Foo"
      assert Sim.run("|Foo foo Foo", "*n", both) == "Foo foo |Foo"
      # a search typed does
      assert Sim.run("|Foo foo Foo", "/Foo<CR>", both) == "Foo foo |Foo"
      # and the same search typed again, with nothing after /, is the one * made
      assert Sim.run("|Foo foo Foo", "*/<CR>", both) == "Foo foo |Foo"
    end
  end

  describe ":s" do
    test "groups, the whole match, and line breaks" do
      assert Sim.run("|ab ab", ":s/\\(a\\)\\(b\\)/\\2\\1/g<CR>") == "|ba ba"
      assert Sim.run("|ab", ":s/ab/[&]\\&\\0/<CR>") == "|[ab]&ab"
      assert Sim.run("|a b", ":s/ /\\r/<CR>") == "a\n|b"
      assert Sim.run("|a b", ":s/ /\\t/<CR>") == "|a\tb"
      assert Sim.run("|a.b", ":s/\\./\\\\/<CR>") == "|a\\b"
    end

    test "the flags i and I, and the options" do
      assert Sim.run("|Foo foo", ":s/foo/x/g<CR>") == "|Foo x"
      assert Sim.run("|Foo foo", ":s/foo/x/gi<CR>") == "|x x"
      assert Sim.run("|Foo foo", ":s/foo/x/gI<CR>", options(%{"ignorecase" => true})) == "|Foo x"
      assert Sim.run("|Foo foo", ":s/foo/x/g<CR>", options(%{"ignorecase" => true})) == "|x x"
    end

    test "says how much it did, and where nothing matched" do
      s = sim("|a a\nb\na", ":%s/a/x/g<CR>")
      assert Sim.render(s) == "x x\nb\n|x"
      assert hd(s.messages) == "3 substitutions on 2 lines"

      s = sim("|a a\nb\na", ":%s/a//gn<CR>")
      assert Sim.render(s) == "|a a\nb\na"
      assert hd(s.messages) == "3 matches on 2 lines"

      s = sim("|a", ":s/z/x/<CR>")
      assert hd(s.errors) == "E486: Pattern not found: z"
      assert sim("|a", ":s/z/x/e<CR>").errors == []
    end

    test "with no pattern, the last one searched for" do
      assert Sim.run("|a b a", "/b<CR>:s//x/<CR>") == "|a x a"
      assert hd(sim("|a", ":s//x/<CR>").errors) == "E35: No previous regular expression"
    end

    test "~ in a pattern is what the last :s put in place" do
      assert Sim.run("|a b\nc b", ":s/a/c/<CR>/~ b<CR>") == "c b\n|c b"
      assert hd(sim("|a", "/~<CR>").errors) == "E33: No previous substitute regular expression"
    end

    test "across lines" do
      assert Sim.run("|a,\nb,\nc", ":%s/,\\n/, /<CR>") == "|a, b, c"
      assert Sim.run("|a\n\n\nb", ":%s/^\\n//<CR>") == "a\n|b"
      assert Sim.run("|a b", ":s/ /\\r/<CR>u") == "|a b"
    end

    test ":s/\\n// joins the lines of the range and the one after, and leaves the cursor at the last join" do
      s = sim("|ab\ncd\n  ef\ngh", ":1,2s/\\n//<CR>")
      assert Sim.render(s) == "abcd|  ef\ngh"
      assert hd(s.messages) == "2 substitutions on 1 line"
      assert Sim.run("|ab\ncd\nef", ":%s/\\n//<CR>") == "abcd|ef"
      assert Sim.run("ab\n|cd", ":s/\\n//<CR>") == "ab\n|cd"
      assert Sim.run("|ab\ncd", ":s/\\n//<CR>u") == "|ab\ncd"
    end
  end

  describe "where the pattern of :s ends" do
    alias VimScenic.Core.Ex

    test "at the delimiter, unless it is after a backslash or inside a collection" do
      assert Ex.substitute("/a/b/g") == {:ok, {"a", "b", ["g"]}}
      assert Ex.substitute("/[/.]/-/g") == {:ok, {"[/.]", "-", ["g"]}}
      assert Ex.substitute("/[^/]*/x/") == {:ok, {"[^/]*", "x", []}}
      assert Ex.substitute("/[]/]/x/") == {:ok, {"[]/]", "x", []}}
      assert Ex.substitute("/[[:alpha:]/]/x/") == {:ok, {"[[:alpha:]/]", "x", []}}
      # the backslash stays: it is the pattern's, and the replacement's, to read
      assert Ex.substitute("/a\\/b/x\\/y/") == {:ok, {"a\\/b", "x\\/y", []}}
      assert Ex.substitute("#a/b#x#") == {:ok, {"a/b", "x", []}}
      assert Ex.substitute("+p\\+q+x+") == {:ok, {"p\\+q", "x", []}}
    end

    test "a [ that nothing closes takes the rest of the line" do
      assert Ex.substitute("/[/x/") == {:ok, {"[/x/", "", []}}
    end

    test "after \\V a bare [ is a character, and \\[ begins a collection" do
      # (the pattern ends at the first /, and what is after the ] is no flag)
      assert Ex.substitute("/\\V[/]/x/") == {:error, "E488: Trailing characters: x/"}
      assert Ex.substitute("/\\V[/]/") == {:ok, {"\\V[", "]", []}}
      assert Ex.substitute("/\\V\\[/.]/x/g") == {:ok, {"\\V\\[/.]", "x", ["g"]}}
    end

    test "the pattern alone, or with its replacement" do
      assert Ex.substitute("/a") == {:ok, {"a", "", []}}
      assert Ex.substitute("/a/b") == {:ok, {"a", "b", []}}
    end
  end

  describe "what is highlighted" do
    test "the matches of the last search" do
      assert highlighted(sim("|foo bar\nx foo", "/foo<CR>")) == [{0, [{0, 3}]}, {1, [{2, 3}]}]
      assert highlighted(sim("|foo bar\nx foo", "/o\\+ <CR>")) == [{0, [{1, 3}]}]
      # what is not a pattern highlights nothing
      assert highlighted(sim("|foo (bar", "/\\(<CR>")) == []
    end

    test "the matches of :s and of *" do
      assert highlighted(sim("|ab ab\nab", ":s/a/x/<CR>")) == [{0, [{3, 1}]}, {1, [{0, 1}]}]
      assert highlighted(sim("|ab abc ab", "*")) == [{0, [{0, 2}, {7, 2}]}]
    end

    test "a match across lines, in each line it is in" do
      assert highlighted(sim("|a foo\nbar b\nfoo", "/foo\\nbar<CR>")) == [
               {0, [{2, 3}]},
               {1, [{0, 3}]}
             ]
    end

    test "the items that go by the cursor follow it" do
      s = sim("|abc\nabc", "/\\%#.<CR>")
      # (the search finds nothing new: the match is where the cursor is)
      assert highlighted(s) == [{0, [{0, 1}]}]
      assert highlighted(Sim.keys(s, "jl")) == [{1, [{1, 1}]}]
    end

    test "'ignorecase' and 'smartcase' are looked at anew when they change" do
      alias VimScenic.Core.Buffer
      s = sim("|foo Foo", "/foo<CR>")
      assert highlighted(s) == [{0, [{0, 3}]}]
      s = %{s | buf: Buffer.put_option(s.buf, :global, "ignorecase", true)}
      assert highlighted(s) == [{0, [{0, 3}, {4, 3}]}]
      # the word * took goes on not going by 'smartcase'
      s = sim("|Foo foo", "*")

      s = %{
        s
        | buf:
            s.buf
            |> Buffer.put_option(:global, "ignorecase", true)
            |> Buffer.put_option(:global, "smartcase", true)
      }

      assert highlighted(s) == [{0, [{0, 3}, {4, 3}]}]
    end

    test "nothing, when 'redrawtime' leaves no time for it" do
      assert highlighted(sim("|foo foo", "/foo<CR>", options(%{"redrawtime" => -1}))) == []
    end
  end
end
