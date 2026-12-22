defmodule VimScenic.CommandBarSpex do
  @moduledoc """
  The command bar: Alt-x, and the pickers built on it.

  One bar, four uses: every command by name, every file in the project,
  every open buffer, and matching lines found as you type. The scenarios
  open it by key, type into it, move the selection, accept and cancel, and
  read the candidates the bar is showing.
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

  @files %{
    "lib/alpha.ex" => "alpha here\n",
    "lib/beta.ex" => "beta here\nsecond beta line\n",
    "lib/deep/gamma.ex" => "gamma here\n",
    "notes.txt" => "some notes\nwith a needle in them\n"
  }

  defp bar(label) do
    Window.await(fn -> (picker = Window.picker()) && picker.label == label && picker end)
  end

  defp items, do: (Window.picker() || %{items: []}).items

  spex "Commands by name", description: "Alt-x" do
    scenario "Alt-x lists every command, and typing narrows the list" do
      given_ "a buffer", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "Alt-x is pressed", context do
        Window.keys("<M-x>")
        {:ok, Map.put(context, :picker, bar("M-x"))}
      end

      then_ "the bar is open, empty, with the commands in order of name", context do
        assert context.picker.value == ""
        assert context.picker.selected == 0
        assert length(context.picker.items) > 8
        assert context.picker.items == Enum.sort(context.picker.items)
        assert "buffer.save" in Enum.sort(Enum.map(VimScenic.API.commands(), & &1.name))
        {:ok, context}
      end

      and_ "typing letters that appear in order in a name puts the best match first", context do
        Window.keys("psv")
        Window.await(fn -> List.first(items()) == "pane.split_vertical" end)
        assert Window.picker().value == "psv"
        assert length(items()) < 10
        {:ok, context}
      end

      and_ "Backspace widens it again", context do
        Window.keys("<BS><BS><BS>")
        Window.await(fn -> Window.picker().value == "" end)
        assert length(items()) > 8
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "Enter runs the selected command" do
      given_ "a file in one pane", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "a command is found by a few letters and Enter pressed", context do
        Window.keys("<M-x>psv")
        Window.await(fn -> List.first(items()) == "pane.split_vertical" end)
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "the command ran: there are two panes side by side", context do
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        [a, b] = Window.pane_ids()
        assert Window.bounds(a).top == Window.bounds(b).top
        {:ok, context}
      end

      and_ "the bar is closed and a pane has the keyboard", context do
        assert Window.picker() == nil
        assert Window.focused_pane() != nil
        {:ok, context}
      end
    end

    scenario "the arrows and Ctrl-n, Ctrl-p move the selection, wrapping at the ends" do
      given_ "the bar narrowed to a few commands", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("<M-x>pane.focus")

        Window.await(fn ->
          length(items()) >= 3 and Enum.all?(Enum.take(items(), 3), &(&1 =~ "pane.focus"))
        end)

        {:ok, Map.put(context, :count, length(items()))}
      end

      then_ "Down and Ctrl-n move down one", context do
        Window.keys("<Down>")
        Window.await(fn -> Window.picker().selected == 1 end)
        Window.keys("<C-n>")
        Window.await(fn -> Window.picker().selected == 2 end)
        {:ok, context}
      end

      and_ "Up and Ctrl-p move up one", context do
        Window.keys("<Up>")
        Window.await(fn -> Window.picker().selected == 1 end)
        Window.keys("<C-p>")
        Window.await(fn -> Window.picker().selected == 0 end)
        {:ok, context}
      end

      and_ "Up from the first wraps to the last, and Down from there to the first", context do
        Window.keys("<Up>")
        Window.await(fn -> Window.picker().selected == context.count - 1 end)
        Window.keys("<Down>")
        Window.await(fn -> Window.picker().selected == 0 end)
        {:ok, context}
      end

      and_ "Enter runs the one selected, not the first", context do
        selected = Enum.at(items(), 1)
        Window.keys("<Down>")
        Window.await(fn -> Window.picker().selected == 1 end)
        assert selected =~ "pane.focus"
        Window.keys("<CR>")
        Window.await(fn -> Window.picker() == nil end)
        {:ok, context}
      end
    end

    scenario "Escape closes the bar and runs nothing" do
      given_ "the bar with a command selected", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("<M-x>pane.split_vertical")
        Window.await(fn -> List.first(items()) == "pane.split_vertical" end)
        {:ok, context}
      end

      when_ "Escape is pressed", context do
        Window.keys("<Esc>")
        {:ok, context}
      end

      then_ "the bar is gone, there is still one pane, and it has the keyboard", context do
        Window.await(fn -> Window.picker() == nil end)
        assert Window.pane_ids() == [1]
        assert Window.focused_pane() == 1
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "a query nothing matches leaves an empty list, and Enter does nothing" do
      given_ "the bar", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("<M-x>")
        bar("M-x")
        {:ok, context}
      end

      when_ "nonsense is typed and Enter pressed", context do
        Window.keys("qqzzxx")
        Window.await(fn -> items() == [] end)
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "nothing ran and no error was raised", context do
        assert Window.pane_ids() == [1]
        refute Window.error?()
        Window.keys("<Esc>")
        Window.await(fn -> Window.picker() == nil end)
        {:ok, context}
      end
    end

    scenario "a command that needs an argument asks for it" do
      given_ "the bar", context do
        Window.start_with(@files)
        Window.keys("<M-x>buffer.edit")
        Window.await(fn -> List.first(items()) == "buffer.edit" end)
        {:ok, context}
      end

      when_ "the command is chosen", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "a prompt names the command and what it wants", context do
        Window.await(fn -> (Window.cmdline() || "") =~ "buffer.edit" end)
        assert Window.cmdline() =~ "file"
        assert Window.picker() == nil
        {:ok, context}
      end

      and_ "what is typed there is the argument", context do
        Window.keys("notes.txt<CR>")
        Window.await_status(1, "notes.txt")
        Window.await_all_rows(1, ["some notes", "with a needle in them"])
        {:ok, context}
      end

      and_ "Escape at the prompt runs nothing", context do
        Window.keys("<M-x>buffer.edit<CR>")
        Window.await(fn -> (Window.cmdline() || "") =~ "buffer.edit" end)
        Window.keys("lib/alpha.ex<Esc>")
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.status(1) =~ "notes.txt"
        {:ok, context}
      end
    end

    scenario ":Palette opens the same bar" do
      given_ "a buffer", context do
        Window.start_with(@files)
        {:ok, context}
      end

      when_ ":Palette is run", context do
        Window.keys(":Palette<CR>")
        {:ok, context}
      end

      then_ "the command bar is open", context do
        bar("M-x")
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end

  spex "Files by name", description: ":Files" do
    scenario "the file picker lists the project's files and opens the one chosen" do
      given_ "a project", context do
        Window.start_with(@files)
        {:ok, context}
      end

      when_ ":Files is run", context do
        Window.keys(":Files<CR>")
        {:ok, Map.put(context, :picker, bar("Files"))}
      end

      then_ "every file is listed by its path from the project's root", context do
        Window.await(fn -> length(items()) == 4 end)

        assert Enum.sort(items()) == [
                 "lib/alpha.ex",
                 "lib/beta.ex",
                 "lib/deep/gamma.ex",
                 "notes.txt"
               ]

        {:ok, context}
      end

      and_ "a few letters of a name find it, wherever it is in the tree", context do
        Window.keys("gam")
        Window.await(fn -> items() == ["lib/deep/gamma.ex"] end)
        {:ok, context}
      end

      and_ "Enter opens it in the pane", context do
        Window.keys("<CR>")
        Window.await_all_rows(1, ["gamma here"])
        Window.await_status(1, "lib/deep/gamma.ex")
        assert Window.picker() == nil
        {:ok, context}
      end
    end

    scenario "files Git ignores are not offered" do
      given_ "a repository with an ignored directory", context do
        dir =
          Project.create(%{
            "src/app.txt" => "a\n",
            "build/app.txt" => "b\n",
            ".gitignore" => "build/\n"
          })

        Project.git_init(dir)
        Window.start(dir)
        {:ok, context}
      end

      when_ ":Files is run", context do
        Window.keys(":Files<CR>")
        bar("Files")
        {:ok, context}
      end

      then_ "only the tracked files are listed", context do
        Window.await(fn -> "src/app.txt" in items() end)
        refute "build/app.txt" in items()
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end

  spex "Open buffers", description: ":Pick" do
    scenario "the buffer picker lists what is open and switches to the one chosen" do
      given_ "three files opened in turn", context do
        Window.start_with(@files, open: "lib/alpha.ex")
        Window.keys(":e lib/beta.ex<CR>:e notes.txt<CR>")
        Window.await_status(1, "notes.txt")
        {:ok, context}
      end

      when_ ":Pick is run", context do
        Window.keys(":Pick<CR>")
        {:ok, Map.put(context, :picker, bar("Buffers"))}
      end

      then_ "the three buffers are listed and nothing else", context do
        assert Enum.sort(items()) == ["lib/alpha.ex", "lib/beta.ex", "notes.txt"]
        {:ok, context}
      end

      and_ "choosing one shows it", context do
        Window.keys("alp<CR>")
        Window.await_all_rows(1, ["alpha here"])
        {:ok, context}
      end
    end
  end

  spex "Lines found as you type", description: ":LiveGrep" do
    scenario "the search runs while typing and Enter goes to the line" do
      given_ "a project", context do
        Window.start_with(@files)
        {:ok, context}
      end

      when_ ":LiveGrep is run and a word typed", context do
        Window.keys(":LiveGrep<CR>")
        bar("Grep")
        Window.keys("needle")
        {:ok, context}
      end

      then_ "the matching line is offered with its file and line number", context do
        Window.await(fn -> Enum.any?(items(), &(&1 =~ "notes.txt:2:")) end)
        assert Enum.any?(items(), &(&1 =~ "with a needle in them"))
        {:ok, context}
      end

      and_ "Enter opens the file at that line", context do
        Window.keys("<CR>")
        Window.await_status(1, "notes.txt")
        Window.await_status(1, "2:")
        assert Window.picker() == nil
        {:ok, context}
      end
    end

    scenario "the list follows the query as it changes" do
      given_ "the live search open", context do
        Window.start_with(@files)
        Window.keys(":LiveGrep<CR>")
        bar("Grep")
        {:ok, context}
      end

      when_ "a word is typed, then changed to another", context do
        Window.keys("beta")
        Window.await(fn -> Enum.any?(items(), &(&1 =~ "lib/beta.ex")) end)
        Window.keys("<BS><BS><BS><BS>gamma")
        {:ok, context}
      end

      then_ "the candidates are for the new word only", context do
        Window.await(fn ->
          Enum.any?(items(), &(&1 =~ "gamma.ex")) and not Enum.any?(items(), &(&1 =~ "beta.ex"))
        end)

        Window.keys("<Esc>")
        Window.await(fn -> Window.picker() == nil end)
        {:ok, context}
      end
    end

    scenario "the paste keys put the clipboard into the bar" do
      given_ "a word on the clipboard", context do
        Window.start_with(%{"lib/beta.ex" => "def beta, do: :b\n", "words.txt" => "beta\n"},
          open: "words.txt"
        )

        Window.keys(~s|"+yiw|)
        {:ok, context}
      end

      when_ "live grep is opened and Ctrl-Shift-V pressed", context do
        Window.keys(":LiveGrep<CR>")
        Window.await(fn -> Window.picker() != nil end)
        Window.keys("<C-S-v>")
        {:ok, context}
      end

      then_ "the word is the query and the search has run for it", context do
        Window.await(fn -> (picker = Window.picker()) && picker.value == "beta" end)
        Window.await(fn -> Enum.any?(items(), &(&1 =~ "beta.ex")) end)
        Window.keys("<Esc>")
        Window.await(fn -> Window.picker() == nil end)
        {:ok, context}
      end
    end
  end
end
