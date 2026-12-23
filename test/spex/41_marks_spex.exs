defmodule VimScenic.MarksSpex do
  @moduledoc """
  Marks: places in the text that have a name.

  `m` and a letter names the place the cursor is at, and `'` or `` ` `` and
  the letter goes back to it; the editor keeps marks of its own, of which
  `''` (where the cursor was before the last jump) is the one most used.
  A capital letter names a place in a file, from any other file.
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

  spex "Setting a mark and going back to it", description: "m, ' and `" do
    scenario "' goes to the mark's line and ` to the very place" do
      given_ "a mark a in the middle of the first line", context do
        Window.start_marked("|one two three\n  four five\nsix")
        Window.keys("wma")
        {:ok, context}
      end

      when_ "the cursor is taken to the last line, and 'a is typed", context do
        Window.keys("G'a")
        {:ok, context}
      end

      then_ "the cursor is on the first non-blank of the mark's line", context do
        Window.await_marked("|one two three\n  four five\nsix")
        {:ok, context}
      end

      and_ "`a from elsewhere puts it on the marked character", context do
        Window.keys("G`a")
        Window.await_marked("one |two three\n  four five\nsix")
        {:ok, context}
      end
    end

    scenario "a mark that is not set says so" do
      given_ "a text with no marks", context do
        Window.start_marked("|one\ntwo")
        {:ok, context}
      end

      when_ "'q is typed", context do
        Window.keys("'q")
        {:ok, context}
      end

      then_ "the message is Vim's, and the cursor has not moved", context do
        Window.await_message("E20: Mark not set")
        Window.await_marked("|one\ntwo")
        {:ok, context}
      end
    end

    scenario "'' goes back to where the last jump started" do
      given_ "the cursor in the middle of a line", context do
        Window.start_marked("one |two\n\nthree\nfour")
        {:ok, context}
      end

      when_ "G jumps to the last line, and `` is typed", context do
        Window.keys("G")
        Window.await_marked("one two\n\nthree\nfou|r")
        Window.keys("``")
        {:ok, context}
      end

      then_ "the cursor is back where it was, and `` again returns", context do
        Window.await_marked("one |two\n\nthree\nfour")
        Window.keys("``")
        Window.await_marked("one two\n\nthree\nfou|r")
        {:ok, context}
      end
    end
  end

  spex "Marks and operators", description: "d'a and d`a" do
    scenario "d'a deletes whole lines, d`a up to the mark" do
      given_ "a mark on the second line", context do
        Window.start_marked("one\ntw|o lines\nthree\nfour words here\nfive")
        Window.keys("ma")
        {:ok, context}
      end

      when_ "d`a is typed from the middle of the fourth line", context do
        Window.keys("jjwd`a")
        {:ok, context}
      end

      then_ "the text between the mark and the cursor is gone", context do
        Window.await_marked("one\ntw|words here\nfive")
        {:ok, context}
      end

      and_ "after undo, d'a from the last line deletes the lines from the mark to it", context do
        Window.keys("uGd'a")
        Window.await_marked("on|e")
        {:ok, context}
      end
    end
  end

  spex "Marks follow the text", description: "lines above, deleted lines, undo" do
    scenario "a line put in above a mark moves it down with its line" do
      given_ "a mark on the word two", context do
        Window.start_marked("one\n|two\nthree")
        Window.keys("ma")
        {:ok, context}
      end

      when_ "a line is opened at the top, and `a typed", context do
        Window.keys("ggOnew<Esc>`a")
        {:ok, context}
      end

      then_ "the cursor is on two, one line further down", context do
        Window.await_marked("new\none\n|two\nthree")
        {:ok, context}
      end
    end

    scenario "deleting the marked line deletes the mark, and undo puts it back" do
      given_ "a mark on a line that is then deleted", context do
        Window.start_marked("one\n|two\nthree")
        Window.keys("madd")
        Window.await_marked("one\n|three")
        {:ok, context}
      end

      when_ "'a is typed", context do
        Window.keys("'a")
        {:ok, context}
      end

      then_ "the mark is not set", context do
        Window.await_message("E20: Mark not set")
        {:ok, context}
      end

      and_ "after undo it is where it was", context do
        Window.keys("uG'a")
        Window.await_marked("one\n|two\nthree")
        {:ok, context}
      end
    end
  end

  spex "A mark that names a file", description: "A to Z" do
    scenario "'A from another file goes back to the file and the line" do
      given_ "a mark A on the second line of one file, and another file shown", context do
        Window.start_with(%{"a.txt" => "one\ntwo\nthree\n", "b.txt" => "other\n"}, open: "a.txt")
        Window.keys("jmA")
        Window.keys(":e b.txt<CR>")
        Window.await_status(1, "b.txt")
        {:ok, context}
      end

      when_ "'A is typed", context do
        Window.keys("'A")
        {:ok, context}
      end

      then_ "the first file is shown again, with the cursor on the marked line", context do
        Window.await_status(1, "a.txt")
        Window.await_marked("one\n|two\nthree")
        {:ok, context}
      end
    end
  end

  spex "Listing and deleting marks", description: ":marks and :delmarks" do
    scenario ":marks lists the marks with their lines and columns" do
      given_ "two marks", context do
        Window.start_marked("|one two\n  three")
        Window.keys("wmajmb")
        {:ok, context}
      end

      when_ ":marks ab is run", context do
        Window.keys(":marks ab<CR>")
        {:ok, context}
      end

      then_ "each is on a line of its own, with the text of its line", context do
        Window.await(fn -> length(Window.messages()) >= 3 end)
        lines = Window.messages()
        assert hd(lines) == "mark line  col file/text"
        assert Enum.any?(lines, &(&1 =~ ~r/^\s*a      1    4 one two$/))
        assert Enum.any?(lines, &(&1 =~ ~r/^\s*b      2    4 three$/))
        {:ok, context}
      end
    end

    scenario ":delmarks takes marks away" do
      given_ "a mark a", context do
        Window.start_marked("|one\ntwo")
        Window.keys("jma")
        {:ok, context}
      end

      when_ ":delmarks a is run, and 'a typed", context do
        Window.keys(":delmarks a<CR>gg'a")
        {:ok, context}
      end

      then_ "the mark is not set any more", context do
        Window.await_message("E20: Mark not set")
        Window.await_marked("|one\ntwo")
        {:ok, context}
      end
    end
  end
end
