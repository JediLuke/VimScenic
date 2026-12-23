defmodule VimScenic.VisualBlockSpex do
  @moduledoc """
  Selecting a block and working on it.

  `Ctrl-v` selects a rectangle: the screen columns between where the cursor
  was and where it goes, on every line between. An operator then works on
  that part of each line. `$` makes the block reach to the end of every
  line, however long. `I` and `A` type the same text into every line, at
  the block's left edge or after its right one. A block that is yanked is
  put as a block.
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

  @text "|one two\nthree four\nfive six\nseven"

  spex "A block is selected", description: "Ctrl-v, the motions, o and O, gv" do
    scenario "Ctrl-v and motions select a rectangle, and the status line says so" do
      given_ "a text", context do
        Window.start_marked(@text)
        {:ok, context}
      end

      when_ "Ctrl-v, two lines down and three columns right", context do
        Window.keys("<C-v>jjlll")
        {:ok, context}
      end

      then_ "the mode is V-BLOCK, and the same four columns are selected on three lines", context do
        Window.await(fn -> Window.mode(1) == "V-BLOCK" end)
        assert Window.selection(1) == [{0, {0, 3}}, {1, {0, 3}}, {2, {0, 3}}]
        {:ok, context}
      end

      and_ "$ makes every line selected to its end", context do
        Window.keys("$")

        Window.await(fn ->
          Window.selection(1) == [{0, {0, 7}}, {1, {0, 10}}, {2, {0, 8}}]
        end)

        {:ok, context}
      end
    end

    scenario "o and O go to the other corners" do
      given_ "a block of two lines and three columns, the cursor at its lower right", context do
        Window.start_marked(@text)
        Window.keys("l<C-v>jll")
        Window.await(fn -> match?(%{row: 1, col: 3}, Window.cursor(1)) end)
        {:ok, context}
      end

      when_ "O is typed", context do
        Window.keys("O")
        {:ok, context}
      end

      then_ "the cursor is at the lower left corner, and the block is the same", context do
        Window.await(fn -> match?(%{row: 1, col: 1}, Window.cursor(1)) end)
        assert Window.selection(1) == [{0, {1, 3}}, {1, {1, 3}}]
        {:ok, context}
      end

      and_ "o takes it to the upper right corner", context do
        Window.keys("o")
        Window.await(fn -> match?(%{row: 0, col: 3}, Window.cursor(1)) end)
        assert Window.selection(1) == [{0, {1, 3}}, {1, {1, 3}}]
        {:ok, context}
      end
    end

    scenario "gv selects the block again" do
      given_ "a block that was selected and left with Escape", context do
        Window.start_marked(@text)
        Window.keys("l<C-v>jl<Esc>")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        {:ok, context}
      end

      when_ "gv is typed from another line", context do
        Window.keys("Ggv")
        {:ok, context}
      end

      then_ "the same block is selected, as a block", context do
        Window.await(fn -> Window.mode(1) == "V-BLOCK" end)
        assert Window.selection(1) == [{0, {1, 2}}, {1, {1, 2}}]
        {:ok, context}
      end
    end
  end

  spex "Operators work on the block", description: "d, y and p, r, c" do
    scenario "d takes the block out of every line" do
      given_ "the second and third columns of three lines selected", context do
        Window.start_marked(@text)
        Window.keys("l<C-v>jjl")
        {:ok, context}
      end

      when_ "d is typed", context do
        Window.keys("d")
        {:ok, context}
      end

      then_ "each line lost those two characters, and the cursor is where the block began",
            context do
        Window.await_marked("o| two\ntee four\nfe six\nseven")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "a block that was yanked is put as a block" do
      given_ "the first three columns of two lines, yanked", context do
        Window.start_marked(@text)
        Window.keys("<C-v>jlly")
        {:ok, context}
      end

      when_ "it is put at the end of the third line", context do
        Window.keys("jj$p")
        {:ok, context}
      end

      then_ "its lines go into the third line and the one below, side by side", context do
        Window.await_marked("one two\nthree four\nfive six|one\nseven   thr")
        {:ok, context}
      end
    end

    scenario "r fills the block with one character" do
      given_ "a block of two lines and two columns", context do
        Window.start_marked(@text)
        Window.keys("<C-v>jl")
        {:ok, context}
      end

      when_ "r and a dash are typed", context do
        Window.keys("r-")
        {:ok, context}
      end

      then_ "every character of the block is a dash", context do
        Window.await_marked("|--e two\n--ree four\nfive six\nseven")
        {:ok, context}
      end
    end

    scenario "c changes the block to the same text on every line" do
      given_ "the first word of two lines selected as a block", context do
        Window.start_marked("|one two\none four\nfive six")
        Window.keys("<C-v>jll")
        {:ok, context}
      end

      when_ "c, a word and Escape are typed", context do
        Window.keys("cthe<Esc>")
        {:ok, context}
      end

      then_ "both lines begin with the word", context do
        Window.await_marked("th|e two\nthe four\nfive six")
        {:ok, context}
      end

      and_ "one u takes all of it back", context do
        Window.keys("u")
        Window.await_marked("|one two\none four\nfive six")
        {:ok, context}
      end
    end
  end

  spex "Typing into every line", description: "I, A and $A" do
    scenario "I types at the block's left edge on every line" do
      given_ "a block down the first column of three lines", context do
        Window.start_marked(@text)
        Window.keys("<C-v>jj")
        {:ok, context}
      end

      when_ "I, a marker and Escape are typed", context do
        Window.keys("I- <Esc>")
        {:ok, context}
      end

      then_ "every line of the block begins with the marker, and the fourth does not", context do
        Window.await_marked("|- one two\n- three four\n- five six\nseven")
        {:ok, context}
      end
    end

    scenario "while typing, the text shows on the first line only" do
      given_ "a block down the first column of three lines", context do
        Window.start_marked(@text)
        Window.keys("<C-v>jj")
        {:ok, context}
      end

      when_ "I and a marker are typed", context do
        Window.keys("I#")
        {:ok, context}
      end

      then_ "only the first line has it until Escape", context do
        Window.await(fn -> Window.rows(1) == ["#one two", "three four", "five six", "seven"] end)
        assert Window.mode(1) == "INSERT"
        Window.keys("<Esc>")
        Window.await(fn -> Window.rows(1) == ["#one two", "#three four", "#five six", "seven"] end)
        {:ok, context}
      end
    end

    scenario "$A types at the end of every line, however long it is" do
      given_ "a block over three lines, made to reach to the end of each with $", context do
        Window.start_marked(@text)
        Window.keys("<C-v>jj$")
        {:ok, context}
      end

      when_ "A, a semicolon and Escape are typed", context do
        Window.keys("A;<Esc>")
        {:ok, context}
      end

      then_ "each of the three lines ends with a semicolon", context do
        Window.await(fn ->
          Window.rows(1) == ["one two;", "three four;", "five six;", "seven"]
        end)

        {:ok, context}
      end
    end

    scenario "A after a block makes a short line longer" do
      given_ "a block six columns wide over a long line and a short one", context do
        Window.start_marked("|one two three\nab\nfive six seven")
        Window.keys("<C-v>jj5l")
        {:ok, context}
      end

      when_ "A, a bar and Escape are typed", context do
        Window.keys("A|<Esc>")
        {:ok, context}
      end

      then_ "the bar is in the same column on every line, with spaces before it on the short one",
            context do
        Window.await(fn ->
          Window.rows(1) == ["one tw|o three", "ab    |", "five s|ix seven"]
        end)

        {:ok, context}
      end
    end
  end
end
