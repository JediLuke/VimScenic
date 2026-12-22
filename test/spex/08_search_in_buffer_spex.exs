defmodule VimScenic.SearchInBufferSpex do
  @moduledoc """
  Finding text in the buffer.

  `/` and `?`, `n` and `N`, `*` and `#`. The cursor is only half of it: the
  matches are highlighted, the view scrolls to them, and the search shows
  itself while it is still being typed. All of that is read from what the
  pane drew.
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

  @text "one two three\ntwo four two\nfive Two six\nseven"

  # The cells each row draws as matching: [{row, [{first, last}]}], rows with none left out.
  defp matches(pane) do
    for {info, row} <- Enum.with_index(Window.row_info(pane)),
        info.matches != [],
        do: {row, info.matches}
  end

  spex "Searching forwards and backwards", description: "/ ? n N" do
    scenario "/ goes to the next match and highlights every match" do
      given_ "a text with several matches, and case not counting", context do
        Window.start_marked("|" <> @text)
        # case counts unless told otherwise, as in Neovim
        Window.keys(":set ignorecase<CR>")
        {:ok, context}
      end

      when_ "/two is typed and Enter pressed", context do
        Window.keys("/two<CR>")
        {:ok, context}
      end

      then_ "the cursor is on the first match after where it was", context do
        Window.await_cursor(1, {0, 4})
        assert Window.status(1) =~ "1:5"
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ "every match on screen is highlighted, whatever its case", context do
        assert matches(1) == [{0, [{4, 6}]}, {1, [{0, 2}, {9, 11}]}, {2, [{5, 7}]}]
        {:ok, context}
      end

      and_ "n goes to each match in turn and wraps to the first", context do
        for expected <- [{1, 0}, {1, 9}, {2, 5}, {0, 4}] do
          Window.keys("n")
          Window.await_cursor(1, expected)
        end

        {:ok, context}
      end

      and_ "N goes back the other way", context do
        Window.keys("N")
        Window.await_cursor(1, {2, 5})
        Window.keys("N")
        Window.await_cursor(1, {1, 9})
        {:ok, context}
      end
    end

    scenario "? searches backwards, and n keeps that direction" do
      given_ "the cursor on the last line, and case not counting", context do
        Window.start_marked(String.replace(@text, "seven", "|seven"))
        Window.keys(":set ignorecase<CR>")
        {:ok, context}
      end

      when_ "?two is searched", context do
        Window.keys("?two<CR>")
        {:ok, context}
      end

      then_ "the cursor is on the nearest match before it", context do
        Window.await_cursor(1, {2, 5})
        {:ok, context}
      end

      and_ "n continues backwards, N forwards", context do
        Window.keys("n")
        Window.await_cursor(1, {1, 9})
        Window.keys("N")
        Window.await_cursor(1, {2, 5})
        {:ok, context}
      end
    end

    scenario "the search is shown while it is typed, and Escape puts everything back" do
      given_ "the cursor at the start", context do
        Window.start_marked("|" <> @text)
        {:ok, context}
      end

      when_ "/fo is typed without Enter", context do
        Window.keys("/fo")
        {:ok, context}
      end

      then_ "the command line shows the search and the match is already highlighted", context do
        Window.await(fn -> Window.cmdline() == "/fo" end)
        Window.await(fn -> matches(1) == [{1, [{4, 5}]}] end)
        {:ok, context}
      end

      and_ "Escape removes the highlight and leaves the cursor where it started", context do
        Window.keys("<Esc>")
        Window.await(fn -> Window.cmdline() == nil end)
        Window.await(fn -> matches(1) == [] end)
        assert Window.cursor(1) == %{row: 0, col: 0, shape: :block}
        {:ok, context}
      end
    end

    scenario "a search for something that is not there" do
      given_ "a text", context do
        Window.start_marked("on|e two")
        {:ok, context}
      end

      when_ "a missing word is searched for", context do
        Window.keys("/zebra<CR>")
        {:ok, context}
      end

      then_ "the echo area says it was not found, as an error", context do
        Window.await_message("Pattern not found: zebra")
        assert Window.error?()
        {:ok, context}
      end

      and_ "the cursor has not moved", context do
        assert Window.cursor(1) == %{row: 0, col: 2, shape: :block}
        {:ok, context}
      end
    end

    scenario "a search scrolls the view to a match far away" do
      given_ "a long file", context do
        text = Enum.map_join(1..400, "\n", &"row number #{&1}")
        Window.start_with(%{"long.txt" => text}, open: "long.txt")
        {:ok, context}
      end

      when_ "a line far below is searched for", context do
        Window.keys("/number 333$<CR>")
        {:ok, context}
      end

      then_ "that line is on screen with the cursor on it", context do
        Window.await_text(1, "row number 333")
        Window.await_status(1, "333:5")
        row = Window.cursor(1).row
        assert Enum.at(Window.rows(1), row) == "row number 333"
        assert Enum.at(Window.lines_shown(1), row) == 333
        {:ok, context}
      end
    end
  end

  spex "Patterns", description: "Case, Vim's regular expressions and bad patterns" do
    scenario "case counts, as in Neovim, until 'ignorecase' says it does not" do
      given_ "words in mixed case", context do
        Window.start_marked("|x word Word WORD")
        {:ok, context}
      end

      then_ "/word matches only the one written that way", context do
        Window.keys("/word<CR>")
        Window.await(fn -> matches(1) == [{0, [{2, 5}]}] end)
        {:ok, context}
      end
    end

    scenario "with 'ignorecase' and 'smartcase', a pattern without capitals ignores case; one with a capital does not" do
      given_ "words in mixed case, and both options set", context do
        Window.start_marked("|x word Word WORD")
        Window.keys(":set ignorecase smartcase<CR>")
        {:ok, context}
      end

      then_ "/word matches all three", context do
        Window.keys("/word<CR>")
        Window.await(fn -> matches(1) == [{0, [{2, 5}, {7, 10}, {12, 15}]}] end)
        {:ok, context}
      end

      and_ "/Word matches only the one written that way", context do
        Window.keys("/Word<CR>")
        Window.await(fn -> matches(1) == [{0, [{7, 10}]}] end)
        Window.await_cursor(1, {0, 7})
        {:ok, context}
      end
    end

    scenario "patterns are regular expressions, in Vim's syntax" do
      given_ "a line with numbers", context do
        Window.start_marked("|item 12, item 345, item x")
        {:ok, context}
      end

      then_ "a digit class, one or more times, matches the numbers", context do
        Window.keys("/\\d\\+<CR>")
        Window.await(fn -> matches(1) == [{0, [{5, 6}, {14, 16}]}] end)
        {:ok, context}
      end

      and_ "an anchor matches only at the start of a line", context do
        Window.keys("/^item<CR>")
        Window.await(fn -> matches(1) == [{0, [{0, 3}]}] end)
        {:ok, context}
      end

      and_ "alternation matches either", context do
        Window.keys("/12\\|x$<CR>")
        Window.await(fn -> matches(1) == [{0, [{5, 6}, {24, 24}]}] end)
        {:ok, context}
      end

      and_ "after \\v the short forms do the same", context do
        Window.keys("/\\v\\d+|x$<CR>")
        Window.await(fn -> matches(1) == [{0, [{5, 6}, {14, 16}, {24, 24}]}] end)
        {:ok, context}
      end

      and_ "a whole word is asked for with \\< and \\>", context do
        Window.keys("/\\<item\\><CR>")
        Window.await(fn -> matches(1) == [{0, [{0, 3}, {9, 12}, {19, 22}]}] end)
        {:ok, context}
      end

      and_ "characters that mean something elsewhere are themselves here", context do
        Window.keys("/12, item 345+<CR>")
        Window.await(fn -> Window.error?() end)
        Window.keys("/(12|x)<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end
    end

    scenario "a pattern can go across the end of a line" do
      given_ "two lines", context do
        Window.start_marked("|one\ntwo\nthree")
        {:ok, context}
      end

      when_ "the pattern has a line break in it", context do
        Window.keys("/e\\nt<CR>")
        {:ok, context}
      end

      then_ "the cursor goes where the match begins, and it is highlighted in both lines",
            context do
        Window.await_cursor(1, {0, 2})
        Window.await(fn -> matches(1) == [{0, [{2, 2}]}, {1, [{0, 0}]}] end)
        {:ok, context}
      end
    end

    scenario "a pattern that is not a valid expression is an error and nothing more" do
      given_ "a text", context do
        Window.start_marked("|some (text")
        {:ok, context}
      end

      when_ "a group that is not closed is searched for", context do
        Window.keys("/\\(text<CR>")
        {:ok, context}
      end

      then_ "the echo area reports it and the editor carries on", context do
        Window.await(fn -> Window.error?() end)
        assert Window.mode(1) == "NORMAL"
        Window.keys("x")
        Window.await_marked("|ome (text")
        {:ok, context}
      end
    end
  end

  spex "Searching for the word under the cursor", description: "* and #" do
    scenario "* finds the next whole-word occurrence" do
      given_ "the cursor on a word that also appears inside another", context do
        Window.start_marked("|cat concat cat\ncats cat")
        {:ok, context}
      end

      when_ "* is pressed", context do
        Window.keys("*")
        {:ok, context}
      end

      then_ "the cursor skips the word it is only part of", context do
        Window.await_cursor(1, {0, 11})
        {:ok, context}
      end

      and_ "only whole words are highlighted", context do
        assert matches(1) == [{0, [{0, 2}, {11, 13}]}, {1, [{5, 7}]}]
        {:ok, context}
      end

      and_ "# goes back", context do
        Window.keys("#")
        Window.await_cursor(1, {0, 0})
        {:ok, context}
      end
    end
  end

  spex "Highlights", description: "Turning them off, and searching as a motion" do
    scenario ":noh hides the highlights until the next search" do
      given_ "a search with highlighted matches", context do
        Window.start_marked("|" <> @text)
        Window.keys("/two<CR>")
        Window.await(fn -> matches(1) != [] end)
        {:ok, context}
      end

      when_ ":noh is run", context do
        Window.keys(":noh<CR>")
        {:ok, context}
      end

      then_ "nothing is highlighted", context do
        Window.await(fn -> matches(1) == [] end)
        {:ok, context}
      end

      and_ "n still goes to the next match and shows them again", context do
        Window.keys("n")
        Window.await_cursor(1, {1, 0})
        Window.await(fn -> matches(1) != [] end)
        {:ok, context}
      end

      and_ "Ctrl-l hides them too", context do
        Window.keys("<C-l>")
        Window.await(fn -> matches(1) == [] end)
        {:ok, context}
      end
    end

    scenario "highlights follow the text as it is edited" do
      given_ "two highlighted matches on a line", context do
        Window.start_marked("|ab ab")
        Window.keys("/ab<CR>")
        Window.await(fn -> matches(1) == [{0, [{0, 1}, {3, 4}]}] end)
        {:ok, context}
      end

      when_ "text is inserted at the start of the line", context do
        Window.keys("Ixx <Esc>")
        {:ok, context}
      end

      then_ "the highlights have moved with the words", context do
        Window.await(fn -> matches(1) == [{0, [{3, 4}, {6, 7}]}] end)
        {:ok, context}
      end
    end

    scenario "a search is a motion for an operator" do
      given_ "a sentence", context do
        Window.start_marked("|delete up to here and keep this")
        {:ok, context}
      end

      when_ "d/here is typed", context do
        Window.keys("d/here<CR>")
        {:ok, context}
      end

      then_ "everything before the match is deleted", context do
        Window.await_marked("|here and keep this")
        {:ok, context}
      end
    end

    scenario "the same buffer in two panes shows the highlights in both" do
      given_ "one buffer in two panes", context do
        Window.start_marked("|" <> @text)
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ "a search is made in one", context do
        Window.keys("/four<CR>")
        {:ok, context}
      end

      then_ "both panes highlight the match", context do
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(matches(&1) == [{1, [{4, 7}]}])) end)
        {:ok, context}
      end
    end
  end
end
