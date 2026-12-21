defmodule VimScenic.InsertModeSpex do
  @moduledoc """
  Typing text.

  Insert mode is where most keys are spent, so every key that means
  something in it is pressed here and the result read off the screen: the
  characters, Enter, Backspace, Delete, Tab, the arrows, Home and End,
  Ctrl-w and Ctrl-u, and the ways in (`i a I A o O`) and out (`Esc`).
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

  spex "Typing text into a buffer", description: "Characters, line breaks and deletion" do
    scenario "typed characters appear at the caret, in order" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "i is pressed and a sentence is typed", context do
        Window.keys("iHello, World")
        {:ok, context}
      end

      then_ "the sentence is drawn", context do
        Window.await_all_rows(1, ["Hello, World"])
        {:ok, context}
      end

      and_ "the status line says INSERT and marks the buffer modified", context do
        assert Window.mode(1) == "INSERT"
        assert Window.status(1) =~ "[+]"
        assert Window.pane(1).modified
        {:ok, context}
      end

      and_ "the caret is a bar after the last character", context do
        assert Window.cursor(1) == %{row: 0, col: 12, shape: :bar}
        {:ok, context}
      end
    end

    scenario "Enter starts a new line" do
      given_ "a line being typed", context do
        Window.start_with(%{})
        Window.keys("ifirst")
        {:ok, context}
      end

      when_ "Enter is pressed and more is typed", context do
        Window.keys("<CR>second<CR><CR>fourth")
        {:ok, context}
      end

      then_ "each Enter made a line, the empty one included", context do
        Window.await_all_rows(1, ["first", "second", "", "fourth"])
        assert Window.lines_shown(1) == [1, 2, 3, 4]
        assert Window.cursor(1) == %{row: 3, col: 6, shape: :bar}
        assert Window.status(1) =~ "4:7"
        {:ok, context}
      end
    end

    scenario "Enter in the middle of a line splits it there" do
      given_ "the caret inside a word", context do
        Window.start_marked("split|here")
        {:ok, context}
      end

      when_ "i and Enter are pressed", context do
        Window.keys("i<CR>")
        {:ok, context}
      end

      then_ "the text after the caret moved to a new line", context do
        Window.await_all_rows(1, ["split", "here"])
        assert Window.cursor(1) == %{row: 1, col: 0, shape: :bar}
        {:ok, context}
      end
    end

    scenario "Backspace deletes backwards and joins lines" do
      given_ "two lines, the caret at the end of the second", context do
        Window.start_with(%{})
        Window.keys("ione<CR>two")
        Window.await_all_rows(1, ["one", "two"])
        {:ok, context}
      end

      when_ "Backspace is pressed once", context do
        Window.keys("<BS>")
        {:ok, context}
      end

      then_ "the last character is gone", context do
        Window.await_all_rows(1, ["one", "tw"])
        {:ok, context}
      end

      and_ "three more presses delete the rest and join the lines", context do
        Window.keys("<BS><BS><BS>")
        Window.await_all_rows(1, ["one"])
        assert Window.cursor(1) == %{row: 0, col: 3, shape: :bar}
        {:ok, context}
      end

      and_ "Backspace at the very start does nothing", context do
        Window.keys("<BS><BS><BS><BS><BS>")
        Window.await_all_rows(1, [""])
        assert Window.cursor(1) == %{row: 0, col: 0, shape: :bar}
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "Delete removes forwards and joins the next line" do
      given_ "the caret at the start of two lines", context do
        Window.start_marked("|ab\ncd")
        {:ok, context}
      end

      when_ "i and Delete are pressed", context do
        Window.keys("i<Del>")
        {:ok, context}
      end

      then_ "the character under the caret is gone and the caret stays", context do
        Window.await_all_rows(1, ["b", "cd"])
        assert Window.cursor(1) == %{row: 0, col: 0, shape: :bar}
        {:ok, context}
      end

      and_ "at the end of the line, Delete pulls the next line up", context do
        Window.keys("<Del><Del>")
        Window.await_all_rows(1, ["cd"])
        {:ok, context}
      end

      and_ "at the very end it does nothing", context do
        Window.keys("<Del><Del><Del><Del>")
        Window.await_all_rows(1, [""])
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "Tab indents to the next stop with spaces" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "Tab is pressed at the start and again after one character", context do
        Window.keys("i<Tab>a<Tab>b")
        {:ok, context}
      end

      then_ "each Tab went to the next multiple of the indent width", context do
        # shiftwidth is 2: column 0 goes to 2, column 3 goes to 4
        Window.await_all_rows(1, ["  a b"])
        {:ok, context}
      end

      and_ "no tab character was stored", context do
        refute Window.marked(1) =~ "\t"
        {:ok, context}
      end
    end

    scenario "Backspace in the indent goes back a whole stop" do
      given_ "a line indented by four spaces", context do
        Window.start_with(%{})
        Window.keys("i<Tab><Tab>")
        Window.await_all_rows(1, ["    "])
        {:ok, context}
      end

      when_ "Backspace is pressed once", context do
        Window.keys("<BS>")
        {:ok, context}
      end

      then_ "two spaces are left", context do
        Window.await_all_rows(1, ["  "])
        {:ok, context}
      end
    end

    scenario "a new line keeps the indent of the one before" do
      given_ "an indented line", context do
        Window.start_with(%{})
        Window.keys("i    indented")
        {:ok, context}
      end

      when_ "Enter is pressed and text typed", context do
        Window.keys("<CR>next")
        {:ok, context}
      end

      then_ "the new line starts at the same column", context do
        Window.await_all_rows(1, ["    indented", "    next"])
        {:ok, context}
      end
    end
  end

  spex "Moving while inserting", description: "Arrows, Home, End and the word and line deletes" do
    scenario "the arrows move the caret and typing lands there" do
      given_ "a typed word", context do
        Window.start_with(%{})
        Window.keys("iHello World")
        {:ok, context}
      end

      when_ "Left is pressed three times and X typed", context do
        Window.keys("<Left><Left><Left>X")
        {:ok, context}
      end

      then_ "X is three characters from the end", context do
        Window.await_all_rows(1, ["Hello WoXrld"])
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      and_ "Right moves forward again", context do
        Window.keys("<Right>Y")
        Window.await_all_rows(1, ["Hello WoXrYld"])
        {:ok, context}
      end
    end

    scenario "Left and Right stop at the ends of the line" do
      given_ "two lines, the caret on the second", context do
        Window.start_with(%{})
        Window.keys("iab<CR>cd")
        {:ok, context}
      end

      when_ "Left is pressed far more often than the line is long", context do
        Window.keys("<Left><Left><Left><Left><Left>")
        {:ok, context}
      end

      then_ "the caret is at the start of the same line", context do
        assert Window.cursor(1) == %{row: 1, col: 0, shape: :bar}
        {:ok, context}
      end

      and_ "Right stops after the last character of the same line", context do
        Window.keys("<Right><Right><Right><Right><Right>")
        assert Window.cursor(1) == %{row: 1, col: 2, shape: :bar}
        {:ok, context}
      end
    end

    scenario "Up and Down keep the column where the lines allow" do
      given_ "a long line, a short one and a long one", context do
        Window.start_with(%{})
        Window.keys("ilong line one<CR>ab<CR>long line three")
        Window.await_all_rows(1, ["long line one", "ab", "long line three"])
        {:ok, context}
      end

      when_ "the caret is put at column 9 and Up pressed twice", context do
        Window.keys("<Home><Right><Right><Right><Right><Right><Right><Right><Right><Right>")
        assert Window.cursor(1) == %{row: 2, col: 9, shape: :bar}
        Window.keys("<Up>")
        {:ok, context}
      end

      then_ "the short line holds the caret at its end", context do
        assert Window.cursor(1) == %{row: 1, col: 2, shape: :bar}
        {:ok, context}
      end

      and_ "the next long line gets column 9 back", context do
        Window.keys("<Up>")
        assert Window.cursor(1) == %{row: 0, col: 9, shape: :bar}
        Window.keys("^")
        Window.await_all_rows(1, ["long line^ one", "ab", "long line three"])
        {:ok, context}
      end
    end

    scenario "Home and End go to the ends of the line" do
      given_ "a typed line", context do
        Window.start_with(%{})
        Window.keys("imiddle")
        {:ok, context}
      end

      when_ "Home, a character, End and a character are pressed", context do
        Window.keys("<Home>[<End>]")
        {:ok, context}
      end

      then_ "the characters are at the two ends", context do
        Window.await_all_rows(1, ["[middle]"])
        {:ok, context}
      end
    end

    scenario "Ctrl-w deletes the word before the caret" do
      given_ "three typed words", context do
        Window.start_with(%{})
        Window.keys("ione two three")
        {:ok, context}
      end

      when_ "Ctrl-w is pressed", context do
        Window.keys("<C-w>")
        {:ok, context}
      end

      then_ "the last word is gone and insert mode continues", context do
        Window.await_all_rows(1, ["one two "])
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      and_ "Ctrl-u deletes the rest of what was typed on the line", context do
        Window.keys("<C-u>")
        Window.await_all_rows(1, [""])
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end
    end
  end

  spex "Entering and leaving insert mode", description: "i a I A o O and Escape" do
    scenario "each way in puts the caret where it says" do
      given_ "a line with the cursor inside a word", context do
        {:ok, context}
      end

      then_ "i inserts before the cursor", context do
        Window.start_marked("  one t|wo")
        Window.keys("iX<Esc>")
        Window.await_marked("  one t|Xwo")
        {:ok, context}
      end

      and_ "a inserts after it", context do
        Window.start_marked("  one t|wo")
        Window.keys("aX<Esc>")
        Window.await_marked("  one tw|Xo")
        {:ok, context}
      end

      and_ "I inserts at the first non-blank", context do
        Window.start_marked("  one t|wo")
        Window.keys("IX<Esc>")
        Window.await_marked("  |Xone two")
        {:ok, context}
      end

      and_ "A inserts at the end", context do
        Window.start_marked("  one t|wo")
        Window.keys("AX<Esc>")
        Window.await_marked("  one two|X")
        {:ok, context}
      end

      and_ "o opens a line below, indented alike", context do
        Window.start_marked("  one t|wo\nlast")
        Window.keys("oX<Esc>")
        Window.await_marked("  one two\n  |X\nlast")
        {:ok, context}
      end

      and_ "O opens a line above", context do
        Window.start_marked("first\n  one t|wo")
        Window.keys("OX<Esc>")
        Window.await_marked("first\n  |X\n  one two")
        {:ok, context}
      end
    end

    scenario "Escape goes back to normal mode and steps back one column" do
      given_ "text being typed", context do
        Window.start_with(%{})
        Window.keys("iabc")
        assert Window.cursor(1) == %{row: 0, col: 3, shape: :bar}
        {:ok, context}
      end

      when_ "Escape is pressed", context do
        Window.keys("<Esc>")
        {:ok, context}
      end

      then_ "the mode is NORMAL and the block is on the last character", context do
        assert Window.mode(1) == "NORMAL"
        assert Window.cursor(1) == %{row: 0, col: 2, shape: :block}
        Window.await_all_rows(1, ["abc"])
        {:ok, context}
      end

      and_ "Escape again changes nothing", context do
        Window.keys("<Esc><Esc>")
        assert Window.mode(1) == "NORMAL"
        assert Window.cursor(1) == %{row: 0, col: 2, shape: :block}
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "Ctrl-[ is Escape" do
      given_ "insert mode", context do
        Window.start_with(%{})
        Window.keys("iabc")
        {:ok, context}
      end

      when_ "Ctrl-[ is pressed", context do
        Window.keys("<C-[>")
        {:ok, context}
      end

      then_ "the editor is in normal mode", context do
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        Window.await_all_rows(1, ["abc"])
        {:ok, context}
      end
    end

    scenario "a long burst of typing arrives whole and in order" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "300 characters are typed without a pause", context do
        text =
          Enum.map_join(1..60, "", fn n ->
            String.pad_leading(Integer.to_string(n), 4, "0") <> "."
          end)

        Window.keys("i" <> text)
        {:ok, Map.put(context, :text, text)}
      end

      then_ "the buffer holds exactly those characters", context do
        Window.await(fn -> Window.marked(1) == context.text <> "|" end, 5_000, fn ->
          Window.marked(1)
        end)

        {:ok, context}
      end
    end
  end
end
