defmodule VimScenic.Oracle.SearchTest do
  @moduledoc """
  Searching and substituting as they are typed, in both editors: `/`, `?`,
  `n`, `N`, `*`, `#`, a search as an operator's target, and `:s`, with
  patterns in Vim's syntax. (What a pattern matches is `regex_test.exs`.)

  A case is a text with its cursor and the keys typed.
  """
  use VimScenic.OracleCase, async: true

  text = {["foo bar foo", "Foo baz.qux", "  foo(bar)", "", "x foo_bar foo", "a/b a.b a*b"], {0, 0}}
  mid = {["foo bar foo", "Foo baz.qux", "  foo(bar)", "", "x foo_bar foo", "a/b a.b a*b"], {2, 3}}
  marks = {["a/b a.b a-b", "x [y] z?w", "p+q pp+q a]b"], {0, 0}}
  ic = [set: [ignorecase: true]]
  scs = [set: [ignorecase: true, smartcase: true]]

  cases = [
    {"/ and ?, n and N, and a count",
     [
       {text, "/foo<CR>"},
       {text, "/foo<CR>n"},
       {text, "/foo<CR>nn"},
       {text, "/foo<CR>nnnn"},
       {text, "/foo<CR>N"},
       {text, "?foo<CR>"},
       {text, "?foo<CR>n"},
       {text, "?foo<CR>N"},
       {text, "3/foo<CR>"},
       {text, "/foo<CR>2n"},
       {text, "/nomatch<CR>"}
     ]},
    {"case: 'ignorecase', 'smartcase', \\c and \\C",
     [
       {text, "/Foo<CR>", ic},
       {text, "/foo<CR>", ic},
       {text, "/Foo<CR>", scs},
       {text, "/foo<CR>n", scs},
       {text, "/\\cfoo<CR>n"},
       {text, "/\\CFoo<CR>", ic}
     ]},
    {"patterns in Vim's syntax",
     [
       {text, "/ba[rz]<CR>n"},
       {text, "/\\<foo\\><CR>nn"},
       {text, "/foo\\>.<CR>"},
       {text, "/\\vfoo|baz<CR>nn"},
       {text, "/b.\\{-}o<CR>"},
       {text, "/o\\+ <CR>"},
       {text, "/^\\s*foo<CR>"},
       {text, "/foo$<CR>"},
       {text, "/bar\\nFoo<CR>"},
       {text, "/foo\\_s*Foo<CR>"},
       {text, "/\\n\\n<CR>"}
     ]},
    {"what is not a pattern moves nothing",
     [
       {text, "/\\(<CR>"},
       {text, "/[<CR>"},
       {text, "/a**<CR>"}
     ]},
    {"* and # take the word under the cursor, whole",
     [
       {text, "*"},
       {text, "*n"},
       {text, "#"},
       {text, "w*"},
       {mid, "*"},
       {mid, "#"},
       {mid, "*N"},
       {text, "jw*"},
       {text, "jwww*"},
       {text, "4jw*"},
       {text, "4jw*n"},
       {text, "5j*"},
       {text, "5jl*"},
       {text, "5jw*"},
       {text, "5jwl*"},
       {text, "5jwwl*"},
       {text, "5jwwl#"}
     ]},
    {"* and # never go by 'smartcase', and neither does the search made again",
     [
       {text, "j*", ic},
       {text, "j*", scs},
       {text, "j*n", scs},
       {text, "j*nn", scs},
       {text, "*n", scs},
       {text, "j*/<CR>", scs},
       {text, "j#n", scs}
     ]},
    {"a search is where an operator goes to",
     [
       {text, "d/bar<CR>"},
       {text, "d/foo<CR>"},
       {text, "c/Foo<CR>X<Esc>"},
       {text, "y/baz<CR>"},
       {text, "d?foo<CR>"},
       {text, "wd?foo<CR>"},
       {text, "/bar<CR>dn"},
       {text, "/foo<CR>dN"},
       {text, "v/Foo<CR>d"},
       {text, "d*"}
     ]},
    {":s",
     [
       {text, ":s/foo/X/<CR>"},
       {text, ":s/foo/X/g<CR>"},
       {text, ":%s/foo/X/g<CR>"},
       {text, ":%s/FOO/X/gi<CR>"},
       {text, ":%s/foo/X/gI<CR>", ic},
       {text, ":%s/\\(fo\\)\\(o\\)/\\2\\1/g<CR>"},
       {text, ":%s/foo/[&]/g<CR>"},
       {text, ":%s/foo/\\&/g<CR>"},
       {text, ":%s/o\\+/\\0\\0/g<CR>"},
       {text, ":%s/$/;/<CR>"},
       {text, ":%s/^/> /<CR>"},
       {text, ":%s/\\s\\+$//e<CR>"},
       {text, ":%s/x*/-/g<CR>"},
       {text, ":1,2s/o/0/g<CR>"},
       {text, ":%s/zzz/X/<CR>"},
       {text, ":%s/zzz/X/e<CR>"},
       {text, ":%s/foo//gn<CR>"},
       {text, ":%s/a\\/b/X/<CR>"},
       {text, ":%s#a/b#X#<CR>"},
       {text, ":%s/a.b/X/g<CR>"},
       {text, ":%s/a\\.b/X/g<CR>"},
       {text, ":%s/a\\*b/X/g<CR>"},
       {text, ":%s/\\vfoo(_bar)?/X/g<CR>"},
       {text, ":%s/\\Vfoo(bar)/X/<CR>"},
       {text, ":%s/\\%2lfoo/X/i<CR>"},
       {text, ":%s/\\%>3c\\<foo/X/g<CR>"},
       {text, ":%s/foo/X/g<CR>u"},
       {text, ":%s/foo/X/g<CR>uu"}
     ]},
    {":s across lines, and lines made by it",
     [
       {text, ":%s/\\n//<CR>"},
       {text, ":1,2s/\\n//<CR>"},
       {text, ":s/\\n//<CR>"},
       {text, "G:s/\\n//<CR>"},
       {text, ":%s/\\n/-/<CR>"},
       {text, ":%s/bar\\n/BAR /<CR>"},
       {text, ":%s/foo\\nFoo/X/<CR>"},
       {text, ":%s/^\\n//<CR>"},
       {text, ":%s/^\\n/X/<CR>"},
       {text, ":%s/foo/a\\rb/<CR>"},
       {text, ":%s/ /\\r/g<CR>"},
       {text, ":%s/\\n//<CR>u"}
     ]},
    {"where the pattern of :s ends: not at a delimiter after a backslash or in a collection",
     [
       {marks, ":s/[/.]/-/g<CR>"},
       {marks, ":s/[/]/x/<CR>"},
       {marks, ":%s/[/x/<CR>"},
       {marks, "j:s/[/x/<CR>"},
       {marks, "j:s/\\[/x/<CR>"},
       {marks, ":s/a\\/b/x/<CR>"},
       {marks, ":s#a/b#x#<CR>"},
       {marks, ":s#a\\#b#x#<CR>"},
       {marks, "2j:s+p\\+q+x+<CR>"},
       {marks, "2j:s+p\\++x+<CR>"},
       {marks, ":s/a.b/x\\/y/<CR>"},
       {marks, ":s&a.b&x\\&y&<CR>"},
       {marks, ":s/[^/]*/x/<CR>"},
       {marks, ":s/[]/]/x/g<CR>"},
       {marks, "2j:s/[]/]/x/g<CR>"},
       {marks, ":s/[[:alpha:]/]/x/g<CR>"},
       {marks, ":s/\\V[/]/x/<CR>"},
       {marks, ":s/\\V\\[/.]/x/g<CR>"},
       {marks, ":s/\\v[/.]/x/g<CR>"},
       {marks, ":s/a/b<CR>"},
       {marks, ":s/a<CR>"}
     ]},
    {"after ? a question mark is typed \\?, and after / a slash \\/",
     [
       {marks, "G$?z\\?w<CR>"},
       {marks, "G$?z?w<CR>"},
       {marks, "G$?a\\/b<CR>"},
       {marks, "G$?a/b<CR>"},
       {marks, "/a\\/b<CR>"},
       {marks, "/z?w<CR>"},
       {marks, "/z\\?w<CR>"},
       {marks, "G$?z\\?w<CR>n"},
       {marks, "G$?[?]<CR>"},
       {marks, "/[/]<CR>"}
     ]},
    {"no pattern is the last one, and ~ what was last put in place",
     [
       {text, "/bar<CR>:s//X/<CR>"},
       {text, "/bar<CR>:%s//X/g<CR>"},
       {text, ":s/foo/bar/<CR>/\\~<CR>"},
       {text, ":s/foo/baz/<CR>/~<CR>"},
       {text, ":s/foo/X/<CR>/bar<CR>:s/~/Y/<CR>"}
     ]}
  ]

  for {name, list} <- cases do
    describe name do
      for item <- list do
        {fixture, keys, opts} =
          case item do
            {fixture, keys} -> {fixture, keys, []}
            {fixture, keys, opts} -> {fixture, keys, opts}
          end

        test "#{keys} at #{inspect(elem(fixture, 1))} #{inspect(opts)}" do
          assert_parity(unquote(Macro.escape(fixture)), unquote(keys), unquote(opts))
        end
      end
    end
  end
end
