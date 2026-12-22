defmodule VimScenic.RecoverySpex do
  @moduledoc """
  Parts of the editor die. What is left has to carry on.

  Each scenario kills a process the way a bug would, and then looks at the
  window. A pane's component must come back showing what it showed. A
  document that dies must take only itself. And if the process that owns
  the whole session dies, the open files, unsaved changes included, must
  still be there afterwards.

  The processes are found the way an operator would find them: by asking
  the runtime which process is drawing which pane. These spex therefore
  log errors on purpose, and say so.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 120_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @text Enum.map_join(1..60, "\n", &"row #{&1}") <> "\n"

  spex "A pane's component dies",
    description: "It comes back showing the same thing",
    fail_on_error_logs: false do
    scenario "the pane is redrawn as it was, and goes on working" do
      given_ "a file scrolled to its middle, with the cursor on a line", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys("30Gzt4l")
        Window.await_status(1, "30:5")

        {:ok,
         Map.merge(context, %{
           rows: Window.rows(1),
           status: Window.status(1),
           caret: Window.cursor(1)
         })}
      end

      when_ "the process drawing the pane is killed", context do
        pid = Window.component_pid(1)
        assert is_pid(pid)
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.component_pid(1)) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the same rows, status line and caret are drawn again", context do
        Window.await(fn -> Window.rows(1) == context.rows end, 10_000)
        assert Window.status(1) == context.status
        assert Window.cursor(1) == context.caret
        {:ok, context}
      end

      and_ "keys still reach it and edits still show", context do
        Window.keys("ccREPLACED<Esc>")
        Window.await_text(1, "REPLACED")
        {:ok, context}
      end
    end

    scenario "with several panes, only the one killed is affected" do
      given_ "three panes", context do
        Window.start_with(%{"a.txt" => @text, "b.txt" => "bee\n"}, open: "a.txt")
        Window.keys(":vs b.txt<CR>:sp<CR>")
        panes = Window.await(fn -> match?([_, _, _], Window.pane_ids()) && Window.pane_ids() end)
        before = for id <- panes, into: %{}, do: {id, {Window.rows(id), Window.component_pid(id)}}
        {:ok, Map.merge(context, %{panes: panes, before: before})}
      end

      when_ "the first pane's component is killed", context do
        {_, pid} = context.before[hd(context.panes)]
        Process.exit(pid, :kill)

        Window.await(
          fn -> (new = Window.component_pid(hd(context.panes))) && new != pid end,
          10_000
        )

        {:ok, context}
      end

      then_ "all three show what they showed", context do
        for id <- context.panes do
          {rows, _} = context.before[id]
          Window.await(fn -> Window.rows(id) == rows end, 10_000)
        end

        {:ok, context}
      end

      and_ "the other two are the same processes as before", context do
        for id <- tl(context.panes) do
          {_, pid} = context.before[id]
          assert Window.component_pid(id) == pid
        end

        {:ok, context}
      end
    end
  end

  spex "A document dies", description: "It takes only itself down", fail_on_error_logs: false do
    scenario "its pane gets an empty buffer and says what happened; the other is untouched" do
      given_ "two files side by side, both with unsaved changes", context do
        Window.start_with(%{"a.txt" => "alpha\n", "b.txt" => "beta\n"}, open: "a.txt")
        Window.keys("x:vs b.txt<CR>")
        [a, b] = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        Window.await_all_rows(b, ["beta"])
        Window.keys("x")
        Window.await_all_rows(b, ["eta"])
        {:ok, Map.merge(context, %{a: a, b: b})}
      end

      when_ "the process holding the second file is killed", context do
        Process.exit(Window.document_pid(context.b), :kill)
        {:ok, context}
      end

      then_ "that pane shows an empty unnamed buffer", context do
        Window.await(fn -> Window.pane(context.b).label == "[No Name]" end, 10_000)
        assert Window.rows(context.b) == [""]
        {:ok, context}
      end

      and_ "the echo area names the file that was lost", context do
        Window.await_message("b.txt")
        assert Window.error?()
        {:ok, context}
      end

      and_ "the first file is as it was, unsaved change and all", context do
        assert Window.rows(context.a) == ["lpha"]
        assert Window.status(context.a) =~ "[+]"
        {:ok, context}
      end

      and_ "the editor works: the lost file can be opened again from disk", context do
        Window.keys(":e b.txt<CR>")
        Window.await_all_rows(Window.focused_pane(), ["beta"])
        {:ok, context}
      end
    end

    scenario "a document shown in two panes dies: both panes recover" do
      given_ "one file in two panes", context do
        Window.start_with(%{"a.txt" => "alpha\n"}, open: "a.txt")
        Window.keys(":vs<CR>")
        panes = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        {:ok, Map.put(context, :panes, panes)}
      end

      when_ "its process is killed", context do
        Process.exit(Window.document_pid(hd(context.panes)), :kill)
        {:ok, context}
      end

      then_ "both panes show an empty buffer and both take keys", context do
        for id <- context.panes,
            do: Window.await(fn -> Window.pane(id).label == "[No Name]" end, 10_000)

        Window.keys("ihello<Esc>")
        Window.await_text(Window.focused_pane(), "hello")
        {:ok, context}
      end
    end

    scenario "the tree's document dies: the dock closes and can be opened again" do
      given_ "the tree beside a file", context do
        Window.start_with(%{"a.txt" => "alpha\n"}, open: "a.txt")
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "its process is killed", context do
        Process.exit(Window.document_pid(context.tree), :kill)
        {:ok, context}
      end

      then_ "the dock is gone and the file fills the window", context do
        Window.await(fn -> length(Window.pane_ids()) == 1 end, 10_000)
        [pane] = Window.pane_ids()
        assert Window.rows(pane) == ["alpha"]
        assert Window.bounds(pane).left == 0
        {:ok, context}
      end

      and_ ":Tree opens a fresh one", context do
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(tree, "a.txt")
        {:ok, context}
      end
    end
  end

  spex "The session's process dies",
    description: "Open files survive, unsaved changes included",
    fail_on_error_logs: false do
    scenario "the editor comes back with the buffers it had" do
      given_ "two files open, one with unsaved changes, in a split", context do
        dir = Window.start_with(%{"a.txt" => "saved text\n", "b.txt" => "other\n"}, open: "a.txt")
        Window.keys("ccnot saved yet<Esc>:vs b.txt<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the process that owns the session is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the window shows one pane again, and says the editor restarted", context do
        Window.await(
          fn -> Window.pane_ids() == [1] and Window.pane(1)[:label] == "[No Name]" end,
          10_000
        )

        Window.await_message("restarted after an error", 10_000)
        assert Window.message() =~ "2 buffers were kept, 1 with unsaved changes"
        {:ok, context}
      end

      and_ "the pane fills the window, as it did before", context do
        {width, height} = Window.window_pixels()
        {cell_w, cell_h} = Window.cell_size()
        bounds = Window.bounds(1)
        # under the menu bar
        assert bounds.left == 0 and bounds.top == Window.top()
        assert_in_delta bounds.width, width, cell_w
        # the last row belongs to the command line
        assert_in_delta bounds.top + bounds.height, height - cell_h, cell_h
        {:ok, context}
      end

      and_ "the unsaved text is still in its buffer", context do
        Window.keys(":b a.txt<CR>")
        Window.await_all_rows(1, ["not saved yet"])
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      and_ "its undo history came through as well", context do
        Window.keys("u")
        Window.await_all_rows(1, ["saved text"])
        {:ok, context}
      end

      and_ "the disk was never touched by any of this", context do
        assert Project.read(context.dir, "a.txt") == "saved text\n"
        {:ok, context}
      end

      and_ "the editor is fully usable: split, edit, save", context do
        Window.keys("<C-r>:w<CR>")
        Window.await(fn -> Project.read(context.dir, "a.txt") == "not saved yet\n" end)
        Window.keys(":vs b.txt<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end
    end

    scenario "it dies while the first pane still shows the buffer the editor started with" do
      given_ "text typed into the unnamed buffer of a fresh editor, and never saved", context do
        Window.start_with(%{})
        Window.keys("inotes that exist nowhere else<Esc>")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      when_ "the session's process is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the editor comes back with an empty pane, and says a buffer was kept", context do
        Window.await_message("1 buffer was kept, 1 with unsaved changes", 10_000)
        Window.await(fn -> Window.pane_ids() == [1] and Window.rows(1) == [""] end, 10_000)
        {:ok, context}
      end

      and_ "the text is one :bn away, still unsaved", context do
        Window.keys(":bn<CR>")
        Window.await_all_rows(1, ["notes that exist nowhere else"])
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      and_ "killed again straight away, it comes back again with the text", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        Window.await_message("1 buffer was kept, 1 with unsaved changes", 10_000)
        Window.keys(":bn<CR>")
        Window.await_all_rows(1, ["notes that exist nowhere else"])
        {:ok, context}
      end
    end

    scenario "it dies in a fresh editor nobody has typed in: there is nothing to report" do
      given_ "a fresh editor", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "the session's process is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "one empty pane is shown and it takes keys", context do
        Window.await(fn -> Window.pane_ids() == [1] and Window.rows(1) == [""] end, 10_000)
        Window.keys("istill here<Esc>")
        Window.await_all_rows(1, ["still here"])
        {:ok, context}
      end

      and_ "no buffer is said to have been kept, because none held anything", context do
        Window.keys(":ls<CR>")
        Window.await(fn -> Window.messages() != [] end)
        assert length(Window.messages()) == 1
        {:ok, context}
      end
    end

    scenario "it dies with the command bar open: the bar does not stay on screen" do
      given_ "the command bar open over a file", context do
        Window.start_with(%{"a.txt" => "content\n"}, open: "a.txt")
        Window.keys("<M-x>pane")
        Window.await(fn -> (picker = Window.picker()) && picker.value == "pane" end)
        {:ok, context}
      end

      when_ "the session's process is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the bar is gone, and a pane has the keyboard", context do
        Window.await(fn -> Window.picker() == nil end, 10_000)
        Window.await(fn -> Window.focused_pane() == 1 end, 10_000)
        {:ok, context}
      end

      and_ "keys go to the buffer, not to a bar that is no longer there", context do
        Window.keys("<Esc>ityped<Esc>")
        Window.await_text(1, "typed")
        assert Window.picker() == nil
        {:ok, context}
      end
    end

    scenario "it dies with the command line open: the command line closes" do
      given_ "a half-typed command", context do
        Window.start_with(%{"a.txt" => "content\n"}, open: "a.txt")
        Window.keys(":%s/content/")
        Window.await(fn -> Window.cmdline() == ":%s/content/" end)
        {:ok, context}
      end

      when_ "the session's process is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "no command line is shown and the editor is in normal mode", context do
        Window.await(fn -> Window.cmdline() == nil end, 10_000)
        Window.await(fn -> Window.mode(1) == "NORMAL" end, 10_000)
        {:ok, context}
      end

      and_ "the file it was about is still open, untouched", context do
        Window.keys(":b a.txt<CR>")
        Window.await_all_rows(1, ["content"])
        {:ok, context}
      end
    end
  end
end
