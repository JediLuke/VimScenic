defmodule VimScenic.JumpsSpex do
  @moduledoc """
  Going back to where one was.

  A jump (`G`, a search, a mark, `%`) leaves the place it was made from on
  the window's jump list, and `CTRL-O` goes back through those places and
  `CTRL-I` forward again, from file to file if need be. Every change
  leaves its place on the buffer's change list, which `g;` and `g,` go
  along. `gi` takes up inserting where it was last left.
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

  @text "|one two three\n  four five\nsix\n\nseven eight\nnine"

  spex "Going back along the jumps", description: "CTRL-O and CTRL-I" do
    scenario "CTRL-O goes back through the places jumps were made from" do
      given_ "three jumps down a text", context do
        Window.start_marked(@text)
        Window.keys("3G5GG")
        Window.await_marked("one two three\n  four five\nsix\n\nseven eight\n|nine")
        {:ok, context}
      end

      when_ "CTRL-O is pressed", context do
        Window.keys("<C-o>")
        {:ok, context}
      end

      then_ "the cursor is where the last jump was made from", context do
        Window.await_marked("one two three\n  four five\nsix\n\n|seven eight\nnine")
        {:ok, context}
      end

      and_ "twice more it is back at the top", context do
        Window.keys("<C-o><C-o>")
        Window.await_marked(@text)
        {:ok, context}
      end
    end

    scenario "CTRL-I goes forward again, as far as the place CTRL-O was first pressed at" do
      given_ "three jumps, and all of them gone back", context do
        Window.start_marked(@text)
        Window.keys("3G5GG<C-o><C-o><C-o>")
        Window.await_marked(@text)
        {:ok, context}
      end

      when_ "CTRL-I is pressed with a count of three", context do
        Window.keys("3<C-i>")
        {:ok, context}
      end

      then_ "the cursor is on the last line again", context do
        Window.await_marked("one two three\n  four five\nsix\n\nseven eight\n|nine")
        {:ok, context}
      end

      and_ "there is nowhere further forward to go", context do
        Window.keys("<C-i>")
        Window.keys("<Tab>")
        Window.await_marked("one two three\n  four five\nsix\n\nseven eight\n|nine")
        {:ok, context}
      end
    end

    scenario "moving a line or a word at a time leaves nothing to go back to" do
      given_ "a window with no jumps, and a cursor walked down and along with j and w", context do
        Window.start_marked(@text)
        # (the file was gone to from the empty buffer the editor starts
        # with, which was a jump, in Vim as here)
        Window.keys(":clearjumps<CR>")
        Window.keys("jjww")
        Window.await_marked("one two three\n  four five\nsix\n\n|seven eight\nnine")
        {:ok, context}
      end

      when_ "CTRL-O is pressed", context do
        Window.keys("<C-o>")
        {:ok, context}
      end

      then_ "the cursor stays where it is", context do
        Window.await_marked("one two three\n  four five\nsix\n\n|seven eight\nnine")
        {:ok, context}
      end
    end

    scenario "the places follow their lines when lines are put in above them" do
      given_ "a jump made from the third line", context do
        Window.start_marked(@text)
        Window.keys("3Ggg")
        {:ok, context}
      end

      when_ "a line is opened above everything, and CTRL-O is pressed", context do
        Window.keys("Onew<Esc>")
        Window.keys("<C-o>")
        {:ok, context}
      end

      then_ "the cursor is on the same line of text as before, one line further down", context do
        Window.await_marked("new\none two three\n  four five\n|six\n\nseven eight\nnine")
        {:ok, context}
      end
    end
  end

  spex "Jumps from file to file", description: "a window's jump list goes with it" do
    scenario "CTRL-O goes back to the file the window showed before, and to the place" do
      given_ "a cursor on the third line of one file, and then another file in the window",
             context do
        Window.start_with(%{"a.txt" => "one\ntwo\nthree\n", "b.txt" => "other\nsecond\n"},
          open: "a.txt"
        )

        Window.keys("G")
        Window.keys(":e b.txt<CR>")
        Window.await_status(1, "b.txt")
        {:ok, context}
      end

      when_ "CTRL-O is pressed", context do
        Window.keys("<C-o>")
        {:ok, context}
      end

      then_ "the first file is shown again, with the cursor on its third line", context do
        Window.await_status(1, "a.txt")
        Window.await_marked("one\ntwo\n|three")
        {:ok, context}
      end

      and_ "CTRL-I goes forward to the second file", context do
        Window.keys("<C-i>")
        Window.await_status(1, "b.txt")
        Window.await_marked("|other\nsecond")
        {:ok, context}
      end
    end
  end

  spex "Listing the jumps", description: ":jumps and :clearjumps" do
    scenario ":jumps lists the places, and marks where the window is among them" do
      given_ "two jumps, and one step back", context do
        Window.start_marked(@text)
        Window.keys("3GG<C-o>")
        {:ok, context}
      end

      when_ ":jumps is run", context do
        Window.keys(":jumps<CR>")
        {:ok, context}
      end

      then_ "each place is a line, counted from the one the window is at", context do
        Window.await(fn -> length(Window.messages()) >= 4 end)

        assert Window.messages() == [
                 " jump line  col file/text",
                 "   1     1    0 one two three",
                 ">  0     3    0 six",
                 "   1     6    0 nine"
               ]

        {:ok, context}
      end
    end

    scenario ":clearjumps empties the list" do
      given_ "two jumps", context do
        Window.start_marked(@text)
        Window.keys("3GG")
        {:ok, context}
      end

      when_ ":clearjumps is run, and CTRL-O pressed", context do
        Window.keys(":clearjumps<CR>")
        Window.keys("<C-o>")
        {:ok, context}
      end

      then_ "the cursor has nowhere to go back to", context do
        Window.await_marked("one two three\n  four five\nsix\n\nseven eight\n|nine")
        {:ok, context}
      end
    end
  end

  spex "Going back along the changes", description: "g; g, and :changes" do
    scenario "g; goes back through the places changes were made" do
      given_ "a character deleted on the first, the last and the second line", context do
        Window.start_marked(@text)
        Window.keys("xGxggjx")
        Window.await_marked("ne two three\n| four five\nsix\n\nseven eight\nine")
        {:ok, context}
      end

      when_ "g; is typed twice", context do
        Window.keys("g;g;")
        {:ok, context}
      end

      then_ "the cursor is where the change before the last was made", context do
        Window.await_marked("ne two three\n four five\nsix\n\nseven eight\n|ine")
        {:ok, context}
      end

      and_ "g, goes forward again", context do
        Window.keys("g,")
        Window.await_marked("ne two three\n| four five\nsix\n\nseven eight\nine")
        {:ok, context}
      end
    end

    scenario "at either end of the list the editor says so" do
      given_ "one change", context do
        Window.start_marked(@text)
        Window.keys("x")
        {:ok, context}
      end

      when_ "g; is typed twice", context do
        Window.keys("g;g;")
        {:ok, context}
      end

      then_ "the message is Vim's", context do
        Window.await_message("E662: At start of changelist")
        {:ok, context}
      end

      and_ "g, past the newest change says that too", context do
        Window.keys("g,")
        Window.await_message("E663: At end of changelist")
        {:ok, context}
      end
    end

    scenario "with no changes there is nothing to go to" do
      given_ "a text nothing was changed in", context do
        Window.start_marked(@text)
        {:ok, context}
      end

      when_ "g; is typed", context do
        Window.keys("g;")
        {:ok, context}
      end

      then_ "the editor says the list is empty", context do
        Window.await_message("E664: Changelist is empty")
        {:ok, context}
      end
    end

    scenario ":changes lists the places" do
      given_ "changes on the first and the last line", context do
        Window.start_marked(@text)
        Window.keys("xGx")
        {:ok, context}
      end

      when_ ":changes is run", context do
        Window.keys(":changes<CR>")
        {:ok, context}
      end

      then_ "each change is a line, the newest nearest the mark", context do
        Window.await(fn -> length(Window.messages()) >= 4 end)

        assert Window.messages() == [
                 "change line  col text",
                 "    2     1    0 ne two three",
                 "    1     6    0 ine",
                 ">"
               ]

        {:ok, context}
      end
    end
  end

  spex "Taking up inserting again", description: "gi" do
    scenario "gi inserts where Insert mode was last left" do
      given_ "text typed in the first line, and the cursor taken elsewhere", context do
        Window.start_marked(@text)
        Window.keys("wix<Esc>G")
        Window.await_marked("one xtwo three\n  four five\nsix\n\nseven eight\nnin|e")
        {:ok, context}
      end

      when_ "gi is typed, and then more text", context do
        Window.keys("giyz<Esc>")
        {:ok, context}
      end

      then_ "the text goes in right after what was typed before", context do
        Window.await_marked("one xy|ztwo three\n  four five\nsix\n\nseven eight\nnine")
        {:ok, context}
      end
    end
  end
end
