defmodule VimScenic.SelectModeSpex do
  @moduledoc """
  Select mode, and what counts as selected.

  Select mode is Visual mode for people who type over a selection: `gh`
  (or `gH` for lines, `g Ctrl-h` for a block) begins it, the cursor keys
  make the selection, and the first character typed takes its place.
  Backspace deletes it. `Ctrl-g` goes to Visual mode and back, and `Ctrl-o`
  gives one Visual command.

  The option 'selection' says what a selection takes: with `exclusive` the
  character under the cursor at its later end is not part of it, and is
  not drawn as selected.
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

  @text "|one two\nthree four\nfive six"

  spex "Typing over a selection", description: "gh, the cursor keys, a character, Backspace" do
    scenario "gh begins Select mode, and the status line says so" do
      given_ "a text", context do
        Window.start_marked(@text)
        {:ok, context}
      end

      when_ "gh and Right twice", context do
        Window.keys("gh<Right><Right>")
        {:ok, context}
      end

      then_ "the mode is SELECT and three characters are selected", context do
        Window.await(fn -> Window.mode(1) == "SELECT" end)
        assert Window.selection(1) == [{0, {0, 2}}]
        {:ok, context}
      end
    end

    scenario "A character typed takes the place of the selection" do
      given_ "the first word selected in Select mode", context do
        Window.start_marked(@text)
        Window.keys("gh<Right><Right>")
        Window.await(fn -> Window.mode(1) == "SELECT" end)
        {:ok, context}
      end

      when_ "a word is typed", context do
        Window.keys("four")
        {:ok, context}
      end

      then_ "it stands where the selection was, and the mode is INSERT", context do
        Window.await(fn -> hd(Window.rows(1)) =~ "four two" end)
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      and_ "an undo gives the word back", context do
        Window.keys("<Esc>u")
        Window.await(fn -> hd(Window.rows(1)) =~ "one two" end)
        {:ok, context}
      end
    end

    scenario "Backspace deletes the selection" do
      given_ "the first word and the space after it selected", context do
        Window.start_marked(@text)
        Window.keys("gh<Right><Right><Right>")
        Window.await(fn -> Window.selection(1) == [{0, {0, 3}}] end)
        {:ok, context}
      end

      when_ "Backspace is pressed", context do
        Window.keys("<BS>")
        {:ok, context}
      end

      then_ "the word is gone and the mode is NORMAL", context do
        Window.await(fn -> hd(Window.rows(1)) =~ ~r/^\s*\d*\s*two\s*$/ end)
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "gH selects lines, and what is typed takes the place of their text" do
      given_ "a text", context do
        Window.start_marked(@text)
        {:ok, context}
      end

      when_ "gH, and then a letter", context do
        Window.keys("gH")
        Window.await(fn -> Window.mode(1) == "S-LINE" end)
        Window.keys("x<Esc>")
        {:ok, context}
      end

      then_ "the line is gone, and the letter begins the next one", context do
        Window.await(fn -> hd(Window.rows(1)) =~ "xthree four" end)
        {:ok, context}
      end
    end
  end

  spex "Between Select mode and Visual mode", description: "Ctrl-g and Ctrl-o" do
    scenario "Ctrl-g goes to Visual mode and back" do
      given_ "a selection in Select mode", context do
        Window.start_marked(@text)
        Window.keys("gh<Right>")
        Window.await(fn -> Window.mode(1) == "SELECT" end)
        {:ok, context}
      end

      when_ "Ctrl-g is pressed", context do
        Window.keys("<C-g>")
        {:ok, context}
      end

      then_ "the mode is VISUAL, with the same selection", context do
        Window.await(fn -> Window.mode(1) == "VISUAL" end)
        assert Window.selection(1) == [{0, {0, 1}}]
        {:ok, context}
      end

      and_ "Ctrl-g again is Select mode", context do
        Window.keys("<C-g>")
        Window.await(fn -> Window.mode(1) == "SELECT" end)
        {:ok, context}
      end
    end

    scenario "Ctrl-o is Visual mode for one command" do
      given_ "a selection in Select mode", context do
        Window.start_marked(@text)
        Window.keys("gh")
        Window.await(fn -> Window.mode(1) == "SELECT" end)
        {:ok, context}
      end

      when_ "Ctrl-o and then e", context do
        Window.keys("<C-o>e")
        {:ok, context}
      end

      then_ "the selection reaches the end of the word, and it is Select mode again", context do
        Window.await(fn -> Window.selection(1) == [{0, {0, 2}}] end)
        assert Window.mode(1) == "SELECT"
        {:ok, context}
      end

      and_ "an e typed now is text", context do
        Window.keys("e<Esc>")
        Window.await(fn -> hd(Window.rows(1)) =~ "e two" end)
        refute hd(Window.rows(1)) =~ "one"
        {:ok, context}
      end
    end
  end

  spex "What a selection takes", description: "the option 'selection'" do
    scenario "With exclusive, the character under the cursor is not selected" do
      given_ "a text, and 'selection' set to exclusive", context do
        Window.start_marked(@text)
        Window.keys(":set selection=exclusive<CR>")
        {:ok, context}
      end

      when_ "v and l twice", context do
        Window.keys("vll")
        {:ok, context}
      end

      then_ "two characters are drawn as selected, with the cursor after them", context do
        Window.await(fn -> match?(%{row: 0, col: 2}, Window.cursor(1)) end)
        assert Window.selection(1) == [{0, {0, 1}}]
        {:ok, context}
      end

      and_ "d deletes those two", context do
        Window.keys("d")
        Window.await(fn -> hd(Window.rows(1)) =~ ~r/^\s*\d*\s*e two/ end)
        Window.keys(":set selection=inclusive<CR>")
        {:ok, context}
      end
    end
  end
end
