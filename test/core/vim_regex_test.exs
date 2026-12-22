defmodule VimScenic.Core.VimRegexTest do
  @moduledoc """
  Patterns in Vim's syntax, without Neovim at hand: what a pattern is read
  as, where it matches, and what `:s` makes of it. What Neovim itself says
  of the same patterns is `test/oracle/regex_test.exs`.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Text, VimRegex}

  defp compile!(source, opts \\ []) do
    {:ok, re} = VimRegex.compile(source, opts)
    re
  end

  # what a pattern matches in a line, as text
  defp found(source, line, opts \\ []) do
    for m <- VimRegex.scan(compile!(source, opts), line), do: m.text
  end

  defp text(lines), do: Text.new(lines)

  # every place a search from the top stops at, going round once
  defp stops(source, lines, opts \\ []) do
    re = compile!(source, opts)
    text = text(lines)

    Stream.unfold({{0, 0}, true}, fn {pos, first?} ->
      case VimRegex.search(re, text, pos, :forward, at_cursor: first?) do
        {:ok, found, false} -> {found, {found, false}}
        _ -> nil
      end
    end)
    |> Enum.take(50)
  end

  # the lines after `:s/pattern/replacement/` over all of them
  defp substituted(source, lines, replace, opts \\ []) do
    text = text(lines)
    replace = if is_binary(replace), do: fn _ -> replace end, else: replace

    {:ok, subs} =
      VimRegex.substitutions(
        compile!(source),
        text,
        {0, length(lines) - 1},
        [replace: replace] ++ opts
      )

    starts = lines |> Enum.scan(0, &(byte_size(&1) + 1 + &2)) |> then(&[0 | &1]) |> List.to_tuple()
    old = Enum.join(lines, "\n")
    offset = fn {l, byte} -> elem(starts, l) + byte end

    {parts, at} =
      Enum.map_reduce(subs, 0, fn %{bytes: {a, b}} = sub, at ->
        {[binary_part(old, at, offset.(a) - at), sub.with], offset.(b)}
      end)

    [parts, binary_part(old, at, byte_size(old) - at)]
    |> IO.iodata_to_binary()
    |> String.split("\n")
  end

  describe "what a pattern is" do
    test "the characters that mean something, at each level of magic" do
      assert found("a.c", "abc a.c") == ["abc", "a.c"]
      assert found("a\\.c", "abc a.c") == ["a.c"]
      assert found("\\Ma.c", "abc a.c") == ["a.c"]
      assert found("\\Ma\\.c", "abc a.c") == ["abc", "a.c"]
      assert found("\\Va.c", "abc a.c") == ["a.c"]
      assert found("\\v(ab)+", "abab (ab)") == ["abab", "ab"]
      assert found("\\(ab\\)\\+", "abab (ab)") == ["abab", "ab"]
      assert found("(ab)+", "abab (ab)+") == ["(ab)+"]
      assert found("\\va|b", "a|b") == ["a", "b"]
      assert found("a\\|b", "a|b") == ["a", "b"]
      assert found("a|b", "a|b") == ["a|b"]
      # the level changes where it is said
      assert found("a.\\Vb.", "axb. axbx") == ["axb."]
    end

    test "the multis" do
      assert found("fo*", "f fo foo") == ["f", "fo", "foo"]
      assert found("fo\\+", "f fo foo") == ["fo", "foo"]
      assert found("fo\\=", "f fo foo") == ["f", "fo", "fo"]
      assert found("fo\\?", "f fo foo") == ["f", "fo", "fo"]
      assert found("o\\{2}", "o oo ooo") == ["oo", "oo"]
      assert found("o\\{2,}", "o oo ooo") == ["oo", "ooo"]
      assert found("o\\{,2}x", "x ox oox ooox") == ["x", "ox", "oox", "oox"]
      assert found("a[bc]\\{-}[cd]", "abcd") == ["abc"]
      assert found("a[bc]*[cd]", "abcd") == ["abcd"]
      # as few as possible, but a match that starts earlier comes first
      assert found("a\\{-}b", "xaaab") == ["aaab"]
      assert found("\\vo{2}", "o oo") == ["oo"]
    end

    test "the classes" do
      line = "ab_1 \tXY-9"
      assert found("\\w\\+", line) == ["ab_1", "XY", "9"]
      assert found("\\W\\+", line) == [" \t", "-"]
      assert found("\\d", line) == ["1", "9"]
      assert found("\\s\\+", line) == [" \t"]
      assert found("\\S\\+", line) == ["ab_1", "XY-9"]
      assert found("\\a\\+", line) == ["ab", "XY"]
      assert found("\\l\\+", line) == ["ab"]
      assert found("\\u\\+", line) == ["XY"]
      assert found("\\h\\w*", line) == ["ab_1", "XY"]
      assert found("\\x\\+", "0fz 9A") == ["0f", "9A"]
      assert found("\\o\\+", "0789") == ["07"]
      # a keyword character is more than a letter of ASCII
      assert found("\\k\\+", "über_x9 日本語") == ["über_x9", "日本語"]
      assert found("\\<\\k\\+\\>", "an über-word") == ["an", "über", "word"]
    end

    test "collections" do
      assert found("[abc]\\+", "cab x") == ["cab"]
      assert found("[^abc ]\\+", "cab xyz") == ["xyz"]
      assert found("[a-c]\\+", "abcd") == ["abc"]
      assert found("[]]", "a]b") == ["]"]
      assert found("[^]]\\+", "a]b") == ["a", "b"]
      assert found("[-a]\\+", "a-b") == ["a-"]
      assert found("[[:alpha:]]\\+", "ab1cd") == ["ab", "cd"]
      assert found("[[:digit:][:space:]]\\+", "a1 2b") == ["1 2"]
      assert found("[\\t]", "a\tb") == ["\t"]
      assert found("[\\d97]", "abc") == ["a"]
      assert found("[[=e=]]\\+", "eéèf") == ["eéè"]
      # with no ] to close it, a [ is itself
      assert found("[ab", "x[ab") == ["[ab"]
    end

    test "groups, alternatives and what a group took" do
      re = compile!("\\(\\w\\+\\) \\(\\w\\+\\)")
      assert [%{text: "one two", groups: %{1 => "one", 2 => "two"}}] = VimRegex.scan(re, "one two")
      # a group that is not for taking
      re = compile!("\\%(a\\|b\\)\\(c\\)")
      assert [%{text: "ac", groups: %{1 => "c"}}, %{text: "bc"}] = VimRegex.scan(re, "ac bc")
      assert found("\\(.\\)\\1", "aabcc") == ["aa", "cc"]
      assert found("\\([a-z]\\).\\1", "ata ehe abc") == ["ata", "ehe"]
      # a group that took nothing is nothing where it is asked for
      assert found("\\(x\\)\\=a\\1", "a") == ["a"]
    end

    test "\\& matches the last branch where the others match too" do
      assert found("foobeep\\&...", "foobeep") == ["foo"]
      assert found(".*Peter\\&.*Bob", "Bob and Peter") == ["Bob"]
      assert found(".*Peter\\&.*Bob", "just Peter") == []
    end

    test "where a match begins and ends" do
      assert found("foo\\zsbar", "foobar bar") == ["bar"]
      assert found("foo\\zebar", "foobar foo") == ["foo"]
      assert found("end\\ze\\(if\\|for\\)", "endif endfor end") == ["end", "end"]
      # the last \zs in the way of the match is the one
      assert found("\\(.\\{-}\\zsFab\\)\\{3}", "Fab Fab Fab Fab") == ["Fab"]
      # and a \zs after a \ze says the end is not known yet
      assert found("\\ze\\zsab", "ab") == ["ab"]
    end

    test "looking ahead and behind" do
      assert found("foo\\(bar\\)\\@=", "foobar foo") == ["foo"]
      assert found("foo\\(bar\\)\\@!", "foobar foobaz") == ["foo"]
      assert found("\\(foo\\)\\@<=bar", "foobar bar") == ["bar"]
      assert found("\\(foo\\)\\@<!bar", "foobar bar") == ["bar"]
      assert [%{from: 7}] = VimRegex.scan(compile!("\\(foo\\)\\@<!bar"), "foobar bar")
      assert found("\\(a*\\)\\@>a", "aaa") == []
      # what is looked behind for may be of any length
      assert found("\\(fo*\\)\\@<=x", "fooox") == ["x"]
      # with a limit, it is looked for no further back
      assert found("\\(foo\\)\\@3<=x", "foox") == ["x"]
      assert found("\\(foo\\)\\@1<=x", "foox") == []
    end

    test "an optional sequence" do
      assert found("r\\%[ead]", "r re rea read reads") == ["r", "re", "rea", "read", "read"]
      assert found("\\<fu\\%[nction]\\>", "fu fun function full") == ["fu", "fun", "function"]
      assert found("index\\%[[[]0[]]]", "index[0] index[") == ["index[0]", "index["]
    end

    test "characters by number" do
      assert found("\\%d97", "abc") == ["a"]
      assert found("\\%x62", "abc") == ["b"]
      assert found("\\%u00e9", "café") == ["é"]
      assert found("\\%U0001F600", "a😀") == ["😀"]
      assert found("\\t", "a\tb") == ["\t"]
      assert found("\\e", "a\eb") == ["\e"]
    end

    test "^ and $ are the start and end of a line only where Vim says" do
      assert found("^a", "a a") == ["a"]
      assert found("a$", "a a") == ["a"]
      assert found("a^b", "a^b") == ["a^b"]
      assert found("a$b", "a$b") == ["a$b"]
      assert found("\\(^a\\)", "a a") == ["a"]
      assert found("x\\|^a", "a a") == ["a"]
      assert found("\\^a", "^a") == ["^a"]
      # * at the start is a star
      assert found("*a", "*a a") == ["*a"]
    end

    test "case" do
      assert found("foo", "foo Foo") == ["foo"]
      assert found("foo", "foo Foo", ignorecase: true) == ["foo", "Foo"]
      assert found("Foo", "foo Foo", ignorecase: true) == ["foo", "Foo"]
      assert found("Foo", "foo Foo", ignorecase: true, smartcase: true) == ["Foo"]
      assert found("foo", "foo Foo", ignorecase: true, smartcase: true) == ["foo", "Foo"]
      assert found("\\cfoo", "foo Foo") == ["foo", "Foo"]
      assert found("foo\\C", "foo Foo", ignorecase: true) == ["foo"]
      # the capital of \S is not a capital of the pattern
      assert found("\\Soo", "foo Foo", ignorecase: true, smartcase: true) == ["foo", "Foo"]
      # \l and \u keep to their case, and [a-z] does not
      assert found("\\l", "aB", ignorecase: true) == ["a"]
      assert found("[a-z]", "aB", ignorecase: true) == ["a", "B"]
      assert found("[[:upper:]]", "aB", ignorecase: true) == ["B"]
    end

    test "~ is what the last :s put in place of its matches" do
      assert found("x~", "xfoo", tilde: "foo") == ["xfoo"]
      assert found("\\~", "a~b", tilde: "foo") == ["~"]
      assert VimRegex.compile("~") == {:error, "E33: No previous substitute regular expression"}
    end

    test "\\%#=1 at the start, for the engine, is read and ignored" do
      assert found("\\%#=1foo", "foo") == ["foo"]

      assert VimRegex.compile("foo\\%#=1") ==
               {:error, "E1281: Atom '\\%#=1' must be at the start of the pattern"}
    end
  end

  describe "what is not a pattern is refused, with Vim's message" do
    for {source, message} <- [
          {"\\(", "E54: Unmatched \\("},
          {"\\)", "E55: Unmatched \\)"},
          {"\\%(", "E53: Unmatched \\%("},
          {"\\v(", "E54: Unmatched ("},
          {"a**", "E871: (NFA regexp) Can't have a multi follow a multi"},
          {"a\\{", "E554: Syntax error in \\{...}"},
          {"\\+", "E866: (NFA regexp) Misplaced +"},
          {"a\\@x", "E869: (NFA) Unknown operator '\\@x'"},
          {"\\(a\\)\\2", "E65: Illegal back reference"},
          {"\\z(a\\)", "E66: \\z( not allowed here"},
          {"\\%q", "E867: (NFA) Unknown operator '\\%q'"},
          {"\\%[", "E69: Missing ] after \\%["},
          {"\\%[]", "E70: Empty \\%[]"},
          {"\\%d", "E678: Invalid character after \\%[dxouU]"},
          {"\\_q", "E877: (NFA regexp) Invalid character class: 113"},
          {"[b-a]", "E944: Reverse range in character class"},
          {"\\zs*", "E888: (NFA regexp) cannot repeat \\zs"},
          {"\\(\\(\\(\\(\\(\\(\\(\\(\\(\\(a\\)\\)\\)\\)\\)\\)\\)\\)\\)\\)",
           "E872: (NFA regexp) Too many '('"},
          {"\\%.5l", "E1204: No Number allowed after .: '\\%5'"}
        ] do
      test "#{source}" do
        assert VimRegex.compile(unquote(source)) == {:error, unquote(message)}
      end
    end
  end

  describe "searching a text" do
    @lines ["foo bar", "baz foo", "", "foo"]

    test "forward, from after the cursor, round the end" do
      re = compile!("foo")
      text = text(@lines)
      assert VimRegex.search(re, text, {0, 0}, :forward) == {:ok, {1, 4}, false}
      assert VimRegex.search(re, text, {1, 4}, :forward) == {:ok, {3, 0}, false}
      assert VimRegex.search(re, text, {3, 0}, :forward) == {:ok, {0, 0}, true}
      # a match at the cursor counts when asked
      assert VimRegex.search(re, text, {0, 0}, :forward, at_cursor: true) == {:ok, {0, 0}, false}
    end

    test "backward, from before the cursor, round the start" do
      re = compile!("foo")
      text = text(@lines)
      assert VimRegex.search(re, text, {3, 0}, :backward) == {:ok, {1, 4}, false}
      assert VimRegex.search(re, text, {1, 4}, :backward) == {:ok, {0, 0}, false}
      assert VimRegex.search(re, text, {0, 0}, :backward) == {:ok, {3, 0}, true}
    end

    test "nothing to find" do
      assert VimRegex.search(compile!("zzz"), text(@lines), {0, 0}, :forward) == :error
      assert VimRegex.search(compile!("zzz"), text(@lines), {0, 0}, :backward) == :error
    end

    test "the only match is found again where the cursor is" do
      assert VimRegex.search(compile!("bar"), text(@lines), {0, 4}, :forward) == {:ok, {0, 4}, true}
    end

    test "matches that a search finds do not overlap" do
      assert stops("abab", ["abababababab"]) == [{0, 0}, {0, 4}, {0, 8}]
    end

    test "a match of nothing is found at every character, and at the end of a line" do
      assert stops("x*", ["ab", ""]) == [{0, 0}, {0, 1}, {1, 0}]
      assert stops("$", ["ab", "", "c"]) == [{0, 2}, {1, 0}, {2, 1}]
    end

    test "a pattern can cross lines" do
      assert VimRegex.multiline?(compile!("bar\\nbaz"))
      refute VimRegex.multiline?(compile!("bar"))
      assert stops("bar\\nbaz", @lines) == [{0, 4}]
      assert stops("foo\\_s*foo", ["foo", "", "  foo", "foo"]) == [{0, 0}, {2, 2}]
      assert stops("\\n", ["a", "b"]) == [{0, 1}, {1, 1}]
      assert stops("\\_.\\{3}", ["ab", "cd"]) == [{0, 0}, {1, 0}]
      assert stops("\\%^a", ["a", "a"]) == [{0, 0}]
      assert stops("a\\%$", ["a", "a"]) == [{1, 0}]
      # backward too
      text = text(["foo", "bar", "foo", "bar"])
      assert VimRegex.search(compile!("foo\\nbar"), text, {3, 0}, :backward) == {:ok, {2, 0}, false}
      assert VimRegex.search(compile!("foo\\nbar"), text, {2, 0}, :backward) == {:ok, {0, 0}, false}
      assert VimRegex.search(compile!("foo\\nbar"), text, {0, 0}, :backward) == {:ok, {2, 0}, true}
    end

    test "a match that begins after a line break begins in the next line" do
      assert stops("bar\\n\\zsbaz", @lines) == [{1, 0}]
      assert stops("\\n\\zs", ["a", "b"]) |> Enum.take(2) == [{1, 0}, {1, 0}]
    end

    test "the items that ask where they are" do
      text = text(["abc abc", "abc abc", "abc abc"])
      ctx = VimRegex.context(text, {1, 4}, marks: %{"a" => {1, 2}}, visual: {{0, 4}, {1, 2}, :char})
      at = fn source -> stops_with(source, text, ctx) end

      assert at.("\\%#abc") == [{1, 4}]
      assert at.("\\%2labc") == [{1, 0}, {1, 4}]
      assert at.("\\%>2labc") == [{2, 0}, {2, 4}]
      assert at.("\\%<2labc") == [{0, 0}, {0, 4}]
      assert at.("\\%.labc") == [{1, 0}, {1, 4}]
      assert at.("\\%5cabc") == [{0, 4}, {1, 4}, {2, 4}]
      assert at.("\\%>2cabc") == [{0, 4}, {1, 4}, {2, 4}]
      assert at.("\\%<3cabc") == [{0, 0}, {1, 0}, {2, 0}]
      assert at.("\\%5vabc") == [{0, 4}, {1, 4}, {2, 4}]
      assert at.("\\%'ac") == [{1, 2}]
      assert at.("\\%>'aabc") == [{1, 4}, {2, 0}, {2, 4}]
      assert at.("\\%Vabc") == [{0, 4}, {1, 0}]
      assert at.("\\%'z") == []
    end

    test "a virtual column counts a tab as the columns it takes" do
      text = text(["a\tb"])
      ctx = VimRegex.context(text, {0, 0}, tabstop: 8)
      assert stops_with("\\%9v.", text, ctx) == [{0, 2}]
      assert stops_with("\\%2v.", text, ctx) == [{0, 1}]
      assert stops_with("\\%>8v.", text, ctx) == [{0, 2}]
    end

    test "inside a Visual block" do
      text = text(["abcdef", "abcdef", "abcdef"])
      ctx = VimRegex.context(text, {0, 0}, visual: {{0, 2}, {1, 4}, :block})
      assert stops_with("\\%V.", text, ctx) == [{0, 1}, {0, 2}, {0, 3}, {1, 1}, {1, 2}, {1, 3}]
    end

    defp stops_with(source, text, ctx) do
      re = compile!(source)

      Stream.unfold({{0, 0}, true}, fn {pos, first?} ->
        case VimRegex.search(re, text, pos, :forward, at_cursor: first?, context: ctx) do
          {:ok, found, false} -> {found, {found, false}}
          _ -> nil
        end
      end)
      |> Enum.take(50)
    end
  end

  describe "what :s replaces" do
    test "the first match of each line, or all of them" do
      lines = ["a a", "b", "a"]
      assert substituted("a", lines, "X") == ["X a", "b", "X"]
      assert substituted("a", lines, "X", global: true) == ["X X", "b", "X"]
    end

    test "each match comes with what it and its groups took" do
      back = fn sub -> "#{sub.groups[2]}#{sub.groups[1]}[#{sub.text}]" end
      assert substituted("\\(a\\)\\(b\\)", ["ab ab"], back, global: true) == ["ba[ab] ba[ab]"]
    end

    test "a match of nothing counts once in a place" do
      assert substituted("x*", ["abxc"], "-", global: true) == ["-a-b-c"]
      assert substituted("$", ["a", ""], ";") == ["a;", ";"]
      assert substituted("^", ["a", ""], "> ") == ["> a", "> "]
      assert substituted("\\<", ["ab cd"], "_", global: true) == ["_ab _cd"]
    end

    test "a match across lines joins them, and what is left of the last is a line of its own" do
      assert substituted("a\\nb", ["a", "b", "a", "b"], "X") == ["X", "X"]
      assert substituted("\\n", ["a", "b", "c"], "-") == ["a-b-c-"]
      assert substituted("foo\\n", ["foo", "foo", "x"], "X") == ["XXx"]
      # what was put in place is what the rest of the line comes after
      assert substituted("^\\n", ["a", "", "", "b"], "X") == ["a", "X", "b"]
      assert substituted("^\\n", ["a", "", "", "b"], "") == ["a", "b"]
    end

    test "counting changes nothing and takes each line by itself" do
      text = text(["a", "a", "a"])
      re = compile!("a\\na")
      assert {:ok, subs} = VimRegex.substitutions(re, text, {0, 2}, count: true)
      assert Enum.map(subs, & &1.from) == [{0, 0}, {1, 0}]
    end

    test "only the lines asked for" do
      text = text(["a", "a", "a"])

      assert {:ok, [%{from: {1, 0}, to: {1, 1}}]} =
               VimRegex.substitutions(compile!("a"), text, {1, 1})
    end

    test "a match that begins inside a character is cut out by its bytes" do
      # an a with a combining accent, and \ze after the a alone
      assert substituted("a\\ze.", ["xa\u0301b"], "o") == ["xo\u0301b"]
    end
  end

  describe "what is highlighted" do
    test "the matches of the lines shown, by line" do
      text = text(["foo bar foo", "x", "foo"])

      assert VimRegex.highlights(compile!("foo"), text, {0, 1}) == %{
               0 => [{0, 3}, {8, 3}],
               1 => []
             }

      assert VimRegex.matches(compile!("o\\+"), "foo boo", %{line: 0}) == [{1, 2}, {5, 2}]
      # a match of nothing is not highlighted
      assert VimRegex.matches(compile!("x*"), "ab", %{line: 0}) == []
    end

    test "a match across lines is highlighted in each line it is in" do
      text = text(["a foo", "bar b", "c"])

      assert VimRegex.highlights(compile!("foo\\nbar"), text, {0, 2}) == %{
               0 => [{2, 3}],
               1 => [{0, 3}]
             }

      # one that began above the lines shown is not
      assert VimRegex.highlights(compile!("foo\\nbar"), text, {1, 2}) == %{}
    end

    test "nothing, once the time for it is up" do
      text = text(["foo"])
      past = System.monotonic_time(:millisecond) - 1
      assert VimRegex.highlights(compile!("foo"), text, {0, 0}, %{deadline: past}) == %{}
    end

    test "the items that ask where they are, by line" do
      text = text(["abc", "abc"])
      ctx = VimRegex.context(text, {1, 1})
      assert VimRegex.highlights(compile!("\\%#."), text, {0, 1}, ctx) == %{0 => [], 1 => [{1, 1}]}
    end
  end

  describe "a pattern that goes too far" do
    test "is given up with E363, by 'maxmempattern'" do
      slow = "\\(a\\+\\)\\+$"
      line = String.duplicate("a", 30) <> "b"
      re = compile!(slow, maxmempattern: 1)
      text = text([line])

      assert VimRegex.search(re, text, {0, 0}, :forward, at_cursor: true) ==
               {:error, "E363: Pattern uses more memory than 'maxmempattern'"}

      assert {:error, "E363" <> _} = VimRegex.substitutions(re, text, {0, 0})
      assert_raise VimRegex.Error, ~r/E363/, fn -> VimRegex.scan(re, line) end
      # and is not highlighted
      assert VimRegex.highlights(re, text, {0, 0}) == %{}
    end

    test "a count past what PCRE counts to is written as several" do
      assert found("a\\{1,70000}", "aaa") == ["aaa"]
      assert found("a\\{65536}", "aaa") == []
    end
  end

  describe "characters with combining characters" do
    @a_acute "a\u0301"

    test "a character written out does not match one that has an accent more" do
      assert found("a", @a_acute <> " a") == ["a"]
      assert found(@a_acute, @a_acute <> " a") == [@a_acute]
    end

    test "written in the pattern, they are looked for in any order, and there may be more" do
      both = "a\u0301\u0302"
      assert found(both, "a\u0302\u0301 a\u0301") == ["a\u0302\u0301"]
      assert found(@a_acute, both <> " a\u0302") == [both]
      # alone, or after a dot, they match any character that has them
      assert found("\u0301", @a_acute <> " b e\u0301") == [@a_acute, "e\u0301"]
      assert found(".\u0301", @a_acute <> " b") == [@a_acute]
      # a multi after them is a multi of the character with them
      assert found(@a_acute <> "\\+", @a_acute <> @a_acute <> "a") == [@a_acute <> @a_acute]
    end

    test "\\Z ignores them, and \\%C steps over them" do
      assert found("\\Za", @a_acute <> " a") == [@a_acute, "a"]
      assert found("a\\%C", @a_acute <> " a") == [@a_acute, "a"]
    end

    test "a class takes the character whole, and columns count it once" do
      assert found(".", "x" <> @a_acute <> "y") == ["x", @a_acute, "y"]

      assert [%{from: 1, to: 2}] =
               VimRegex.scan(compile!("\\a\\zs.\\zey"), "x" <> @a_acute <> "y") |> Enum.take(1)

      assert VimRegex.matches(compile!("[a-z]\\+"), "1 " <> @a_acute <> "b", %{line: 0}) == [{2, 2}]
    end
  end

  describe "the pattern * makes of a word" do
    test "between \\< and \\> where the ends are keyword characters" do
      assert VimRegex.word("foo", :forward) == "\\<foo\\>"
      assert VimRegex.word("foo", :forward, whole: false) == "foo"
      assert VimRegex.word("über", :backward) == "\\<über\\>"
      assert VimRegex.word("->", :forward) == "->"
    end

    test "with what means something in a pattern escaped" do
      assert VimRegex.word("a.b*c", :forward) == "\\<a\\.b\\*c\\>"
      assert VimRegex.word("[~]$^\\", :forward) == "\\[\\~]\\$\\^\\\\"
      # a / would end the pattern typed after /
      assert VimRegex.word("a/b", :forward) == "\\<a\\/b\\>"
      assert VimRegex.word("a/b", :backward) == "\\<a/b\\>"
      assert found(VimRegex.word("a.b*c", :forward), "a.b*c axb*c") == ["a.b*c"]
    end

    test "escape/1 is a text as a pattern that matches it alone" do
      assert found(VimRegex.escape("a.b*[c]\\"), "a.b*[c]\\ axb") == ["a.b*[c]\\"]
    end

    test "keyword?/1" do
      assert VimRegex.keyword?("a")
      assert VimRegex.keyword?("_")
      assert VimRegex.keyword?("é")
      refute VimRegex.keyword?("-")
      refute VimRegex.keyword?(" ")
      refute VimRegex.keyword?(nil)
    end
  end
end
