defmodule VimScenic.UndoRedoRepeatSpex do
  @moduledoc """
  Taking changes back, putting them back, and doing them again.

  Three rules carry most of the weight. One command is one undo step. An
  insert, from the key that began it to Escape, is one step however much was
  typed. And `.` repeats the last change, typed text included.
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

  spex "Undo and redo", description: "u and Ctrl-r" do
    scenario "u takes back the last change and Ctrl-r puts it back" do
      given_ "three words", context do
        Window.start_marked("|alpha beta gamma")
        {:ok, context}
      end

      when_ "two words are deleted one after the other", context do
        Window.keys("dwdw")
        Window.await_marked("|gamma")
        {:ok, context}
      end

      then_ "u brings back the second deletion only", context do
        Window.keys("u")
        Window.await(fn -> Window.rows(1) == ["beta gamma"] end)
        {:ok, context}
      end

      and_ "u again brings back the first", context do
        Window.keys("u")
        Window.await(fn -> Window.rows(1) == ["alpha beta gamma"] end)
        {:ok, context}
      end

      and_ "Ctrl-r redoes them in order", context do
        Window.keys("<C-r>")
        Window.await(fn -> Window.rows(1) == ["beta gamma"] end)
        Window.keys("<C-r>")
        Window.await(fn -> Window.rows(1) == ["gamma"] end)
        {:ok, context}
      end
    end

    scenario "everything typed in one insert is one step" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "three lines are typed before Escape", context do
        Window.keys("ifirst<CR>second<CR>third<Esc>")
        Window.await_all_rows(1, ["first", "second", "third"])
        {:ok, context}
      end

      then_ "one u removes all of it", context do
        Window.keys("u")
        Window.await_all_rows(1, [""])
        {:ok, context}
      end

      and_ "one Ctrl-r brings all of it back", context do
        Window.keys("<C-r>")
        Window.await_all_rows(1, ["first", "second", "third"])
        {:ok, context}
      end
    end

    scenario "the line opened by o is undone with what was typed on it" do
      given_ "one line", context do
        Window.start_marked("|only")
        {:ok, context}
      end

      when_ "o opens a line, text is typed, and u pressed", context do
        Window.keys("onew line<Esc>u")
        {:ok, context}
      end

      then_ "the opened line is gone as well", context do
        Window.await_all_rows(1, ["only"])
        {:ok, context}
      end
    end

    scenario "a count undoes that many changes" do
      given_ "four deletions", context do
        Window.start_marked("|a b c d e")
        Window.keys("dwdwdwdw")
        Window.await_marked("|e")
        {:ok, context}
      end

      when_ "3u is pressed", context do
        Window.keys("3u")
        {:ok, context}
      end

      then_ "three of them are back", context do
        Window.await(fn -> Window.rows(1) == ["b c d e"] end)
        {:ok, context}
      end
    end

    scenario "a new change forgets what could have been redone" do
      given_ "a change undone", context do
        Window.start_marked("|one two")
        Window.keys("dwu")
        Window.await(fn -> Window.rows(1) == ["one two"] end)
        {:ok, context}
      end

      when_ "a different change is made, and Ctrl-r pressed", context do
        Window.keys("x")
        Window.await(fn -> Window.rows(1) == ["ne two"] end)
        Window.keys("<C-r>")
        {:ok, context}
      end

      then_ "there is nothing to redo, and the echo area says so", context do
        Window.await_message("newest change")
        assert Window.rows(1) == ["ne two"]
        {:ok, context}
      end
    end

    scenario "undo with nothing to undo is an error, not a change" do
      given_ "a file just opened", context do
        Window.start_marked("|untouched")
        {:ok, context}
      end

      when_ "u is pressed", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "the echo area says this is the oldest change", context do
        Window.await_message("oldest change")
        assert Window.rows(1) == ["untouched"]
        {:ok, context}
      end
    end

    scenario "undoing back to what is on disk clears the modified mark" do
      given_ "a file changed once", context do
        Window.start_marked("|saved text")
        Window.keys("x")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      when_ "the change is undone", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "the buffer is no longer marked modified", context do
        Window.await(fn -> not (Window.status(1) =~ "[+]") end)
        refute Window.pane(1).modified
        {:ok, context}
      end

      and_ "redoing it marks it again", context do
        Window.keys("<C-r>")
        Window.await_status(1, "[+]")
        {:ok, context}
      end
    end

    scenario "undoing past a save marks the buffer modified" do
      given_ "a change that was saved", context do
        dir = Window.start_marked("|abc")
        Window.keys("x:w<CR>")
        Window.await(fn -> not (Window.status(1) =~ "[+]") end)
        assert Project.read(dir, "text.txt") == "bc"
        {:ok, context}
      end

      when_ "the change is undone", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "the buffer differs from the file again, and says so", context do
        Window.await_all_rows(1, ["abc"])
        Window.await_status(1, "[+]")
        {:ok, context}
      end
    end

    scenario "an undo is seen in every pane showing the buffer" do
      given_ "one buffer in two panes, changed in one", context do
        Window.start_marked("|one two")
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        Window.keys("dw")
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(Window.rows(&1) == ["two"])) end)
        {:ok, context}
      end

      when_ "the change is undone", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "both panes show the text as it was", context do
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(Window.rows(&1) == ["one two"])) end)
        {:ok, context}
      end
    end

    scenario "each buffer has its own history" do
      given_ "two files, each changed", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n"}, open: "a.txt")
        Window.keys("x:e b.txt<CR>")
        Window.await_status(1, "b.txt")
        Window.keys("xx")
        Window.await_all_rows(1, ["b"])
        {:ok, context}
      end

      when_ "u is pressed three times in the second", context do
        Window.keys("uuu")
        {:ok, context}
      end

      then_ "only its own two changes are undone", context do
        Window.await_all_rows(1, ["bbb"])
        Window.keys(":b a.txt<CR>")
        Window.await_all_rows(1, ["aa"])
        {:ok, context}
      end
    end
  end

  spex "Repeating the last change", description: "The dot command" do
    scenario "the dot command" do
      given_ "changes of several kinds", context do
        {:ok, context}
      end

      then_ ". repeats a delete", context do
        Window.start_marked("|one two three four")
        Window.keys("dw..")
        Window.await_marked("|four")
        {:ok, context}
      end

      and_ ". repeats a change with the text that was typed", context do
        Window.start_marked("|foo foo foo")
        Window.keys("cwbar<Esc>w.w.")
        Window.await_marked("bar bar ba|r")
        {:ok, context}
      end

      and_ ". repeats an append", context do
        Window.start_marked("|a\nb\nc")
        Window.keys("A;<Esc>j.j.")
        Window.await_marked("a;\nb;\nc|;")
        {:ok, context}
      end

      and_ ". repeats a line deletion, and takes a new count", context do
        Window.start_marked("|1\n2\n3\n4\n5\n6")
        Window.keys("dd2.")
        Window.await_marked("|4\n5\n6")
        {:ok, context}
      end

      and_ ". repeats an indent", context do
        Window.start_marked("|x")
        # the cursor stays in the column it was in, as in Neovim
        Window.keys(">>..")
        Window.await_marked("|      x")
        {:ok, context}
      end

      and_ "a motion between does not change what . repeats", context do
        Window.start_marked("|aXbXcX")
        Window.keys("fXxfX.fX.")
        Window.await_marked("ab|c")
        {:ok, context}
      end

      and_ "each repeat is its own undo step", context do
        Window.start_marked("|one two three four")
        Window.keys("dw..u")
        Window.await(fn -> Window.rows(1) == ["three four"] end)
        {:ok, context}
      end
    end

    scenario ". before any change does nothing" do
      given_ "a file just opened", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ ". is pressed", context do
        Window.keys(".")
        {:ok, context}
      end

      then_ "nothing changed", context do
        assert Window.rows(1) == ["text"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end
  end
end
