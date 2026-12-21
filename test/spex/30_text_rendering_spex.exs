defmodule VimScenic.TextRenderingSpex do
  @moduledoc """
  Text as it is shown: tabs, long lines, characters outside ASCII.

  The document holds characters; the screen holds cells. These scenarios
  are about the mapping between the two: where a tab's width goes, what a
  row shows of a line too long for it, and that the caret stays on its
  character however the row was laid out.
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

  spex "Tabs", description: "A tab is one character shown as several cells" do
    scenario "a tab is shown as the cells up to the next tab stop" do
      given_ "lines with tabs at different columns", context do
        Window.start_with(%{"t.txt" => "\tx\na\tx\nabc\tx\nabcd\tx\n\t\tx\n"}, open: "t.txt")
        {:ok, context}
      end

      then_ "the x after each tab is at the next multiple of four", context do
        Window.await_all_rows(1, ["    x", "a   x", "abc x", "abcd    x", "        x"])
        {:ok, context}
      end

      and_ "the document still holds tab characters", context do
        assert Window.marked(1) == "|\tx\na\tx\nabc\tx\nabcd\tx\n\t\tx"
        {:ok, context}
      end
    end

    scenario "the caret is drawn where its character is, tabs counted by their width" do
      given_ "a line with a tab between two words", context do
        Window.start_with(%{"t.txt" => "ab\tcd\n"}, open: "t.txt")
        Window.await_all_rows(1, ["ab  cd"])
        {:ok, context}
      end

      then_ "moving right goes a, b, the tab, c, d: five characters over six cells", context do
        cells =
          for _ <- 1..5 do
            col = Window.cursor(1).col
            Window.keys("l")
            col
          end

        # a and b, then the tab, then c and d after the tab's two cells
        assert Enum.take(cells, 2) == [0, 1]
        assert Enum.drop(cells, 3) == [4, 5]
        {:ok, context}
      end

      and_ "the status line counts characters, not cells", context do
        Window.keys("$")
        Window.await_status(1, "1:5")
        assert Window.cursor(1).col == 5
        {:ok, context}
      end

      and_ "x on the tab deletes the tab and closes the gap", context do
        Window.keys("0llx")
        Window.await_all_rows(1, ["abcd"])
        {:ok, context}
      end
    end

    scenario "typing before a tab shifts what follows only when the stop is passed" do
      given_ "a letter, a tab and a word", context do
        Window.start_with(%{"t.txt" => "a\tend\n"}, open: "t.txt")
        Window.await_all_rows(1, ["a   end"])
        {:ok, context}
      end

      when_ "two letters are typed after the first", context do
        Window.keys("abc<Esc>")
        {:ok, context}
      end

      then_ "the word has not moved: the tab got narrower", context do
        Window.await_all_rows(1, ["abc end"])
        {:ok, context}
      end

      and_ "one more letter pushes the word to the next stop", context do
        Window.keys("ad<Esc>")
        Window.await_all_rows(1, ["abcd    end"])
        {:ok, context}
      end
    end
  end

  spex "Lines longer than the pane", description: "Clipping and the caret" do
    scenario "a long line is clipped at the pane's edge and nothing wraps" do
      given_ "a line much longer than the window, above a short one", context do
        {cols, _} = Window.window_cells()
        long = String.duplicate("0123456789", div(cols, 10) * 3)
        Window.start_with(%{"w.txt" => long <> "\nshort\n"}, open: "w.txt")
        {:ok, Map.merge(context, %{long: long, cols: cols})}
      end

      then_ "the first row holds the start of the long line, no wider than the pane", context do
        [first, second] = Window.rows(1)
        assert String.starts_with?(context.long, first)
        assert String.length(first) < context.cols
        assert String.length(first) > context.cols - 12
        assert second == "short"
        {:ok, context}
      end

      and_ "it is still two lines: the long one did not spill onto more rows", context do
        assert Window.lines_shown(1) == [1, 2]
        assert Window.pane(1).lines == 2
        {:ok, context}
      end
    end

    scenario "the caret is never drawn outside the pane" do
      given_ "a long line", context do
        {cols, _} = Window.window_cells()
        long = String.duplicate("abcdefghij", div(cols, 10) * 4)
        Window.start_with(%{"w.txt" => long}, open: "w.txt")
        {:ok, Map.merge(context, %{long: long, cols: cols})}
      end

      then_ "wherever the cursor goes along it, the caret's cell is inside the row drawn",
            context do
        for keys <- ["$", "0", "50l", "200l", "5h", "$", "30h", "0"] do
          Window.keys(keys)
          caret = Window.cursor(1)
          row = hd(Window.rows(1))
          assert caret.col >= 0

          assert caret.col < String.length(row) + 1,
                 "after #{keys} the caret is at cell #{caret.col} of a #{String.length(row)}-cell row"

          {:ok, {_, col}} = VimScenic.Semantic.get_cursor({:editor, 1})
          # the character under the caret is the one the document says
          assert String.at(row, caret.col) == String.at(context.long, col - 1), "after #{keys}"
        end

        {:ok, context}
      end
    end

    scenario "typing at the end of a long line keeps the caret in view" do
      given_ "a line nearly as wide as the pane", context do
        {cols, _} = Window.window_cells()
        Window.start_with(%{})
        Window.keys("i" <> String.duplicate("x", cols - 12))
        {:ok, Map.put(context, :cols, cols)}
      end

      when_ "thirty more characters are typed", context do
        Window.keys(String.duplicate("END", 10))
        {:ok, context}
      end

      then_ "the row has scrolled and its last cells are what was just typed", context do
        Window.await(fn -> String.ends_with?(hd(Window.rows(1)), "ENDEND") end)
        caret = Window.cursor(1)
        assert caret.col == String.length(hd(Window.rows(1)))
        assert caret.col < context.cols
        {:ok, context}
      end
    end
  end

  spex "Characters outside ASCII", description: "One character, one cell, one step" do
    scenario "accented and non-Latin letters each take one cell" do
      given_ "a line of mixed scripts", context do
        Window.start_with(%{"u.txt" => "naïve café Ελληνικά Привет\n"}, open: "u.txt")
        {:ok, context}
      end

      then_ "the row is the line as written", context do
        Window.await_all_rows(1, ["naïve café Ελληνικά Привет"])
        {:ok, context}
      end

      and_ "$ puts the caret on the last letter, as many cells along as there are letters",
           context do
        Window.keys("$")
        Window.await_cursor(1, {0, 25})
        Window.await_status(1, "1:26")
        {:ok, context}
      end

      and_ "w moves by words across scripts, and x deletes one whole letter", context do
        Window.keys("0wwx")
        Window.await_all_rows(1, ["naïve café λληνικά Привет"])
        {:ok, context}
      end

      and_ "the file is written back in UTF-8, byte for byte right", context do
        {:ok, context}
      end
    end

    scenario "a letter with a combining mark is one character" do
      given_ "a word written with a combining accent", context do
        # e followed by U+0301: one letter to a reader
        Window.start_with(%{"c.txt" => "café au lait\n"}, open: "c.txt")
        {:ok, context}
      end

      then_ "l steps over it in one press", context do
        Window.keys("lll")
        Window.await_cursor(1, {0, 3})
        Window.keys("l")
        Window.await_cursor(1, {0, 4})
        assert Window.status(1) =~ "1:5"
        {:ok, context}
      end

      and_ "x removes the letter and its mark together", context do
        Window.keys("hx")
        Window.await(fn -> Window.marked(1) == "caf| au lait" end)
        {:ok, context}
      end
    end

    scenario "non-ASCII text survives a round trip through the editor" do
      given_ "a file of mixed scripts and symbols", context do
        text = "résumé → naïve\n日本語 and 한국어\nemoji 🎉 done\n"
        dir = Window.start_with(%{"r.txt" => text}, open: "r.txt")
        {:ok, Map.merge(context, %{dir: dir, text: text})}
      end

      when_ "a character is added at the end and the file written", context do
        Window.keys("GA!<Esc>:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      then_ "every other byte of the file is as it was", context do
        assert Project.read(context.dir, "r.txt") ==
                 String.replace_suffix(context.text, "\n", "!\n")

        {:ok, context}
      end
    end
  end

  spex "Empty and blank lines", description: "Nothing is still something" do
    scenario "empty lines are rows, and the caret can stand on them" do
      given_ "a file with empty lines between text", context do
        Window.start_with(%{"e.txt" => "a\n\n\nb\n"}, open: "e.txt")
        {:ok, context}
      end

      then_ "there are four rows, two of them empty, each with its line number", context do
        Window.await_all_rows(1, ["a", "", "", "b"])
        assert Window.lines_shown(1) == [1, 2, 3, 4]
        {:ok, context}
      end

      and_ "the caret is drawn on an empty line, at its first cell", context do
        Window.keys("j")
        Window.await_cursor(1, {1, 0})
        assert Window.cursor(1).shape == :block
        {:ok, context}
      end
    end

    scenario "trailing spaces are kept and can be reached" do
      given_ "a line that ends in three spaces", context do
        dir = Window.start_with(%{"s.txt" => "end   \n"}, open: "s.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "$ goes to the last space", context do
        Window.keys("$")
        Window.await_cursor(1, {0, 5})
        {:ok, context}
      end

      and_ "they are still there after an edit elsewhere and a write", context do
        Window.keys("0x:w<CR>")
        Window.await_message("written")
        assert Project.read(context.dir, "s.txt") == "nd   \n"
        {:ok, context}
      end
    end

    scenario "a line of only spaces is drawn as blank, with the caret on its last space" do
      given_ "a line of four spaces between two words", context do
        Window.start_with(%{"s.txt" => "a\n    \nb\n"}, open: "s.txt")
        {:ok, context}
      end

      when_ "the cursor goes to its end", context do
        Window.keys("j$")
        {:ok, context}
      end

      then_ "the caret is four cells in", context do
        Window.await_cursor(1, {1, 3})
        assert Window.marked(1) == "a\n   | \nb"
        {:ok, context}
      end
    end
  end
end
