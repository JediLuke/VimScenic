defmodule VimScenic.SubstituteSpex do
  @moduledoc """
  Replacing text in the buffer with `:s`.

  Ranges, flags, groups, delimiters, what it reports, and that one
  substitute, however many lines it touched, is one undo step.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  defp after_ex(marked, command) do
    Window.start_marked(marked)
    Window.keys(":" <> command <> "<CR>")
    Window.await(fn -> Window.cmdline() == nil end)
    Window.rows(1)
  end

  spex "Substituting", description: "Where :s applies and how much it changes" do
    scenario "ranges and flags" do
      given_ "lines with repeated words", context do
        {:ok, context}
      end

      then_ ":s changes the first match on the current line", context do
        assert after_ex("a a a\n|a a a", "s/a/b/") == ["a a a", "b a a"]
        {:ok, context}
      end

      and_ "the g flag changes every match on it", context do
        assert after_ex("a a a\n|a a a", "s/a/b/g") == ["a a a", "b b b"]
        {:ok, context}
      end

      and_ ":%s changes every line", context do
        assert after_ex("|a a\na a\na a", "%s/a/b/") == ["b a", "b a", "b a"]
        {:ok, context}
      end

      and_ ":%s with g changes everything", context do
        assert after_ex("|a a\na a\na a", "%s/a/b/g") == ["b b", "b b", "b b"]
        {:ok, context}
      end

      and_ "a line range changes only those lines", context do
        assert after_ex("|a\na\na\na", "2,3s/a/b/") == ["a", "b", "b", "a"]
        {:ok, context}
      end

      and_ "a range can end at the last line", context do
        assert after_ex("|a\na\na\na", "3,$s/a/b/") == ["a", "a", "b", "b"]
        {:ok, context}
      end

      and_ "a range can start from the current line", context do
        assert after_ex("a\n|a\na\na", ".,+1s/a/b/") == ["a", "b", "b", "a"]
        {:ok, context}
      end
    end

    scenario "patterns and replacements" do
      given_ "text to rewrite", context do
        {:ok, context}
      end

      then_ "the pattern is a regular expression, in Vim's syntax", context do
        assert after_ex("|id 42 and id 7", "s/\\d\\+/N/g") == ["id N and id N"]
        {:ok, context}
      end

      and_ "groups can be reused in the replacement", context do
        assert after_ex("|john smith", "s/\\(\\w\\+\\) \\(\\w\\+\\)/\\2, \\1/") == ["smith, john"]
        assert after_ex("|john smith", "s/\\v(\\w+) (\\w+)/\\2, \\1/") == ["smith, john"]
        {:ok, context}
      end

      and_ "a pattern with a line break in it joins lines", context do
        assert after_ex("|one,\ntwo,\nthree", "%s/,\\n/, /") == ["one, two, three"]
        {:ok, context}
      end

      and_ "a line break in the replacement breaks a line", context do
        assert after_ex("|one two", "s/ /\\r/") == ["one", "two"]
        {:ok, context}
      end

      and_ "a slash inside square brackets is part of the pattern", context do
        assert after_ex("|a/b.c", "s/[/.]/-/g") == ["a-b-c"]
        {:ok, context}
      end

      and_ "& stands for the whole match", context do
        assert after_ex("|word", "s/word/[&]/") == ["[word]"]
        {:ok, context}
      end

      and_ "another delimiter lets the pattern hold a slash", context do
        assert after_ex("|a/b/c", "s#/#::#g") == ["a::b::c"]
        {:ok, context}
      end

      and_ "an empty replacement deletes the match", context do
        assert after_ex("|remove this word", "s/ this//") == ["remove word"]
        {:ok, context}
      end

      and_ "case counts, as in Neovim", context do
        assert after_ex("|Word word WORD", "s/word/x/g") == ["Word x WORD"]
        {:ok, context}
      end

      and_ "the i flag ignores it", context do
        assert after_ex("|Word word WORD", "s/word/x/gi") == ["x x x"]
        {:ok, context}
      end
    end

    scenario "what it says afterwards" do
      given_ "four lines, three of them matching", context do
        Window.start_marked("|x x\nx\nnone\nx")
        {:ok, context}
      end

      when_ "every match is replaced", context do
        Window.keys(":%s/x/y/g<CR>")
        {:ok, context}
      end

      then_ "the echo area counts the substitutions and the lines", context do
        Window.await_message("4 substitutions on 3 lines")
        refute Window.error?()
        {:ok, context}
      end

      and_ "the buffer is marked modified", context do
        Window.await_status(1, "[+]")
        {:ok, context}
      end
    end

    scenario "a pattern that matches nothing changes nothing" do
      given_ "a text", context do
        Window.start_marked("|some text")
        {:ok, context}
      end

      when_ "a substitute for a missing word is run", context do
        Window.keys(":%s/zebra/horse/<CR>")
        {:ok, context}
      end

      then_ "it is reported as an error and the buffer is not modified", context do
        Window.await_message("Pattern not found: zebra")
        assert Window.error?()
        assert Window.rows(1) == ["some text"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "one substitute is one undo step" do
      given_ "many lines changed by one command", context do
        Window.start_marked("|a\na\na\na\na")
        Window.keys(":%s/a/b/<CR>")
        Window.await_all_rows(1, ~w(b b b b b))
        {:ok, context}
      end

      when_ "u is pressed once", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "every line is back", context do
        Window.await_all_rows(1, ~w(a a a a a))
        {:ok, context}
      end

      and_ "one Ctrl-r redoes them all", context do
        Window.keys("<C-r>")
        Window.await_all_rows(1, ~w(b b b b b))
        {:ok, context}
      end
    end

    scenario "a substitute with a bad pattern is an error" do
      given_ "a text", context do
        Window.start_marked("|a (b")
        {:ok, context}
      end

      when_ "the pattern is a group that is not closed", context do
        Window.keys(":s/\\(b/x/<CR>")
        {:ok, context}
      end

      then_ "an error is shown and the text is unchanged", context do
        Window.await(fn -> Window.error?() end)
        assert Window.rows(1) == ["a (b"]
        {:ok, context}
      end
    end
  end
end
