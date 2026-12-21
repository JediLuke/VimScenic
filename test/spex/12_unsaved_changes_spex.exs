defmodule VimScenic.UnsavedChangesSpex do
  @moduledoc """
  Unsaved work is never thrown away by accident.

  Every way of closing something is tried against a buffer with unsaved
  changes: `:q`, `:qa`, `:bd`, the window's close request. Each must refuse
  and say which buffer is in the way; each has a form with `!` that means
  it; and the forms that write first must have written.

  The editor under test is told not to stop the VM when it quits, so "it
  quit" is visible as the echo area's last word instead of a dead test run.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Screen, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  # Where the X server can be reached, the close request is the real one: the
  # message a window manager sends when its close button is clicked.
  defp close_window do
    if Screen.available?(), do: Screen.request_close(), else: VimScenic.API.request_quit()
  end

  defp dirty_file do
    dir = Window.start_with(%{"work.txt" => "saved\n"}, open: "work.txt")
    Window.keys("ccunsaved work<Esc>")
    Window.await_status(1, "[+]")
    dir
  end

  spex "Quitting with unsaved changes", description: ":q :q! :wq :x ZZ ZQ" do
    scenario ":q refuses and names the buffer" do
      given_ "a file with unsaved changes in the only pane", context do
        {:ok, Map.put(context, :dir, dirty_file())}
      end

      when_ ":q is run", context do
        Window.keys(":q<CR>")
        {:ok, context}
      end

      then_ "an error names the file and offers !", context do
        Window.await_message("No write since last change")
        assert Window.message() =~ "work.txt"
        assert Window.message() =~ "!"
        assert Window.error?()
        {:ok, context}
      end

      and_ "the editor is still open with the change intact", context do
        assert Window.rows(1) == ["unsaved work"]
        assert Window.status(1) =~ "[+]"
        assert Project.read(context.dir, "work.txt") == "saved\n"
        {:ok, context}
      end
    end

    scenario ":q! quits and the file keeps what was on disk" do
      given_ "a file with unsaved changes", context do
        {:ok, Map.put(context, :dir, dirty_file())}
      end

      when_ ":q! is run", context do
        Window.keys(":q!<CR>")
        {:ok, context}
      end

      then_ "the editor has quit", context do
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end

      and_ "the change was not written", context do
        assert Project.read(context.dir, "work.txt") == "saved\n"
        {:ok, context}
      end
    end

    scenario ":wq writes and quits" do
      given_ "a file with unsaved changes", context do
        {:ok, Map.put(context, :dir, dirty_file())}
      end

      when_ ":wq is run", context do
        Window.keys(":wq<CR>")
        {:ok, context}
      end

      then_ "the file is written and the editor has quit", context do
        Window.await(fn -> Project.read(context.dir, "work.txt") == "unsaved work\n" end)
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end
    end

    scenario ":x and ZZ write and quit too; ZQ quits without writing" do
      given_ "a changed file each time", context do
        {:ok, context}
      end

      then_ ":x writes", context do
        dir = dirty_file()
        Window.keys(":x<CR>")
        Window.await(fn -> Project.read(dir, "work.txt") == "unsaved work\n" end)
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end

      and_ "ZZ writes", context do
        dir = dirty_file()
        Window.keys("ZZ")
        Window.await(fn -> Project.read(dir, "work.txt") == "unsaved work\n" end)
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end

      and_ "ZQ does not", context do
        dir = dirty_file()
        Window.keys("ZQ")
        Window.await(fn -> VimScenic.API.quit?() end)
        assert Project.read(dir, "work.txt") == "saved\n"
        {:ok, context}
      end
    end

    scenario ":q with nothing unsaved just quits" do
      given_ "a file opened and not changed", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        refute VimScenic.API.quit?()
        {:ok, context}
      end

      when_ ":q is run", context do
        Window.keys(":q<CR>")
        {:ok, context}
      end

      then_ "the editor has quit without complaint", context do
        Window.await(fn -> VimScenic.API.quit?() end)
        refute Window.error?()
        {:ok, context}
      end
    end
  end

  spex "Closing panes and buffers with unsaved changes", description: ":q in a split, :bd, :qa" do
    scenario ":q on one of two panes showing the buffer just closes the pane" do
      given_ "a changed buffer in two panes", context do
        dirty_file()
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ ":q is run", context do
        Window.keys(":q<CR>")
        {:ok, context}
      end

      then_ "one pane is left, with the change, and nothing has quit", context do
        Window.await(fn -> length(Window.pane_ids()) == 1 end)
        [pane] = Window.pane_ids()
        assert Window.rows(pane) == ["unsaved work"]
        refute VimScenic.API.quit?()
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "a changed buffer that is no longer shown still blocks quitting" do
      given_ "a changed file replaced in its pane by another", context do
        dir =
          Window.start_with(%{"work.txt" => "saved\n", "other.txt" => "other\n"}, open: "work.txt")

        Window.keys("ccunsaved work<Esc>:e other.txt<CR>")
        Window.await_all_rows(1, ["other"])
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":q is run in the pane showing the clean file", context do
        Window.keys(":q<CR>")
        {:ok, context}
      end

      then_ "it refuses, naming the hidden buffer", context do
        Window.await_message("No write since last change")
        assert Window.message() =~ "work.txt"
        refute VimScenic.API.quit?()
        {:ok, context}
      end

      and_ ":qa refuses the same way", context do
        Window.keys(":qa<CR>")
        Window.await_message("work.txt")
        refute VimScenic.API.quit?()
        {:ok, context}
      end

      and_ ":wqa writes it and quits", context do
        Window.keys(":wqa<CR>")
        Window.await(fn -> Project.read(context.dir, "work.txt") == "unsaved work\n" end)
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end
    end

    scenario ":qa! quits with everything unsaved" do
      given_ "two changed files", context do
        dir = Window.start_with(%{"a.txt" => "a\n", "b.txt" => "b\n"}, open: "a.txt")
        Window.keys("x:e b.txt<CR>")
        Window.await_all_rows(1, ["b"])
        Window.keys("x")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":qa! is run", context do
        Window.keys(":qa!<CR>")
        {:ok, context}
      end

      then_ "the editor quits and neither file changed", context do
        Window.await(fn -> VimScenic.API.quit?() end)
        assert Project.read(context.dir, "a.txt") == "a\n"
        assert Project.read(context.dir, "b.txt") == "b\n"
        {:ok, context}
      end
    end

    scenario ":bd refuses to drop a changed buffer; :bd! drops it" do
      given_ "a changed file", context do
        {:ok, Map.put(context, :dir, dirty_file())}
      end

      when_ ":bd is run", context do
        Window.keys(":bd<CR>")
        {:ok, context}
      end

      then_ "it refuses and the buffer is still shown", context do
        Window.await_message("No write since last change")
        assert Window.rows(1) == ["unsaved work"]
        {:ok, context}
      end

      and_ ":bd! drops it, and the pane shows an empty buffer", context do
        Window.keys(":bd!<CR>")
        Window.await(fn -> Window.pane(1).label == "[No Name]" end)
        assert Window.rows(1) == [""]
        assert Project.read(context.dir, "work.txt") == "saved\n"
        {:ok, context}
      end
    end

    scenario "the window's close button asks the same question as :qa" do
      given_ "a file with unsaved changes", context do
        {:ok, Map.put(context, :dir, dirty_file())}
      end

      when_ "the window is asked to close", context do
        close_window()
        {:ok, context}
      end

      then_ "it stays open and says why", context do
        Window.await_message("No write since last change")
        refute VimScenic.API.quit?()
        assert Window.rows(1) == ["unsaved work"]
        {:ok, context}
      end

      and_ "once the file is written, the same request closes it", context do
        Window.keys(":w<CR>")
        Window.await_message("written")
        close_window()
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end
    end
  end
end
