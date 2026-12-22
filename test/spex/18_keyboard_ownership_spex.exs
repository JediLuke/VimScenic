defmodule VimScenic.KeyboardOwnershipSpex do
  @moduledoc """
  Exactly one thing owns the keyboard.

  A key must do one thing in one place. The ways that goes wrong are all
  quiet: a key typed into the command line that also edits the buffer, an
  Enter in the editor that also opens the file the tree's cursor is on, a
  pane that still thinks it has the focus after another took it. Each
  scenario puts a second possible owner on screen, types, and checks that
  only the intended one saw the keys.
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

  @files %{"a.txt" => "alpha\nbeta\ngamma\n", "lib/one.ex" => "one\n", "lib/two.ex" => "two\n"}

  # How many places say the keys are theirs: focused panes, an open command
  # line, an open command bar.
  defp owners do
    panes = Enum.count(Window.pane_ids(), &Window.pane(&1).focused)
    panes + if(Window.cmdline(), do: 1, else: 0) + if(Window.picker(), do: 1, else: 0)
  end

  spex "One owner at a time", description: "Panes, the command line and the command bar" do
    scenario "there is always exactly one owner" do
      given_ "a file, a split and the tree", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      then_ "one pane owns the keys", context do
        assert owners() == 1
        {:ok, context}
      end

      and_ "with the command line open, it alone does", context do
        Window.keys(":")
        Window.await(fn -> Window.cmdline() == ":" end)
        assert owners() == 1
        Window.keys("<Esc>")
        Window.await(fn -> Window.cmdline() == nil end)
        assert owners() == 1
        {:ok, context}
      end

      and_ "with the command bar open, it alone does", context do
        Window.keys("<M-x>")
        Window.await(fn -> Window.picker() != nil end)
        assert owners() == 1
        Window.keys("<Esc>")
        Window.await(fn -> Window.picker() == nil end)
        assert owners() == 1
        {:ok, context}
      end

      and_ "with the tree open and focused, the tree alone does", context do
        Window.keys(":Tree<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        assert owners() == 1
        assert Window.pane(Window.focused_pane()).type == :list
        {:ok, context}
      end

      and_ "through every Ctrl-w w, still one", context do
        for _ <- 1..6 do
          Window.keys("<C-w>w")
          assert owners() == 1
        end

        {:ok, context}
      end
    end

    scenario "keys typed into the command line do not reach the buffer" do
      given_ "a buffer and an open command line", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys(":")
        Window.await(fn -> Window.cmdline() == ":" end)
        {:ok, context}
      end

      when_ "keys that would all edit or move in normal mode are typed", context do
        Window.keys("ddxGJp")
        {:ok, context}
      end

      then_ "they are text on the command line", context do
        Window.await(fn -> Window.cmdline() == ":ddxGJp" end)
        {:ok, context}
      end

      and_ "the buffer and its cursor have not changed", context do
        assert Window.rows(1) == ["alpha", "beta", "gamma"]
        assert Window.status(1) =~ "1:1"
        refute Window.pane(1).modified
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "keys typed into the command bar do not reach the buffer" do
      given_ "a buffer and the command bar open", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys("<M-x>")
        Window.await(fn -> Window.picker() != nil end)
        {:ok, context}
      end

      when_ "editing keys are typed", context do
        Window.keys("ddx")
        {:ok, context}
      end

      then_ "they are the bar's query", context do
        Window.await(fn -> Window.picker().value == "ddx" end)
        {:ok, context}
      end

      and_ "the buffer is untouched, before and after the bar is closed", context do
        assert Window.rows(1) == ["alpha", "beta", "gamma"]
        Window.keys("<Esc>")
        Window.await(fn -> Window.picker() == nil end)
        assert Window.rows(1) == ["alpha", "beta", "gamma"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "Enter that runs a command is not also given to the buffer" do
      given_ "the cursor on the first of three lines", context do
        Window.start_with(@files, open: "a.txt")
        {:ok, context}
      end

      when_ "a command is run with Enter", context do
        Window.keys(":pwd<CR>")
        {:ok, context}
      end

      then_ "the cursor did not move down a line, as Enter does in normal mode", context do
        Window.await(fn -> Window.messages() != [] end)
        assert Window.status(1) =~ "1:1"
        {:ok, context}
      end
    end
  end

  spex "The tree beside the editor", description: "Keys go to one of them" do
    scenario "Enter in the editor does not act on the tree" do
      given_ "the tree's cursor on another file, and the editor focused", context do
        Window.start_with(Map.put(@files, "b.txt", "bee\n"), open: "a.txt")
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await(fn -> Window.focused_pane() == tree end)
        Window.keys("/b\\.txt<CR>")
        row = Window.await(fn -> (c = Window.cursor(tree)) && Enum.at(Window.rows(tree), c.row) end)
        assert row =~ "b.txt"
        Window.keys("<C-w>l")
        Window.await(fn -> Window.focused_pane() != tree end)
        {:ok, Map.merge(context, %{tree: tree, editor: Window.focused_pane()})}
      end

      when_ "Enter, o and l, which all open things in the tree, are pressed in the editor",
            context do
        Window.keys("<CR>")
        Window.keys("l")
        {:ok, context}
      end

      then_ "the editor still shows its own file: the tree opened nothing", context do
        assert Window.status(context.editor) =~ "a.txt"
        assert Window.rows(context.editor) == ["alpha", "beta", "gamma"]
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end

      and_ "the keys did what they do in the editor: down a line, right a column", context do
        assert Window.status(context.editor) =~ "2:2"
        {:ok, context}
      end

      and_ "the tree's cursor has not moved", context do
        row = Enum.at(Window.rows(context.tree), Window.cursor(context.tree).row)
        assert row =~ "b.txt"
        {:ok, context}
      end
    end

    scenario "keys in the tree do not edit the file beside it" do
      given_ "the tree focused beside a file", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await(fn -> Window.focused_pane() == tree end)
        [editor] = Window.pane_ids() -- [tree]
        {:ok, Map.merge(context, %{tree: tree, editor: editor})}
      end

      when_ "keys that edit are pressed", context do
        Window.keys("x")
        Window.keys("dd")
        Window.keys("ihello<Esc>")
        Window.keys("p")
        {:ok, context}
      end

      then_ "the file is untouched and unmodified", context do
        assert Window.rows(context.editor) == ["alpha", "beta", "gamma"]
        refute Window.pane(context.editor).modified
        {:ok, context}
      end

      and_ "the tree did not take them as text either", context do
        refute Window.text(context.tree) =~ "hello"
        assert Window.pane(context.tree).read_only
        {:ok, context}
      end
    end

    scenario "typing in the editor with the tree open goes to the editor alone" do
      given_ "the tree open and the editor focused", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.keys("<C-w>l")
        Window.await(fn -> Window.focused_pane() != tree end)

        {:ok,
         Map.merge(context, %{
           tree: tree,
           tree_rows: Window.rows(tree),
           tree_status: Window.status(tree)
         })}
      end

      when_ "a line is typed, with j, k, Enter and o in it", context do
        Window.keys("Ojkjk ok<CR>look<Esc>")
        {:ok, context}
      end

      then_ "the editor has the text", context do
        editor = Window.focused_pane()
        Window.await(fn -> Enum.take(Window.rows(editor), 2) == ["jkjk ok", "look"] end)
        {:ok, context}
      end

      and_ "the tree's rows and cursor are exactly as they were", context do
        assert Window.rows(context.tree) == context.tree_rows
        assert Window.status(context.tree) == context.tree_status
        {:ok, context}
      end
    end
  end

  spex "Keys left over from a chord", description: "A prefix waits; it does not leak" do
    scenario "a prefix key waits for the rest of the command" do
      given_ "a buffer", context do
        Window.start_with(@files, open: "a.txt")
        {:ok, context}
      end

      when_ "d is pressed alone", context do
        Window.keys("d")
        {:ok, context}
      end

      then_ "nothing has happened yet", context do
        assert Window.rows(1) == ["alpha", "beta", "gamma"]
        {:ok, context}
      end

      and_ "Escape forgets it: the next d starts over", context do
        Window.keys("<Esc>")
        # had the d been kept, this l would have deleted a character
        Window.keys("l")
        assert Window.rows(1) == ["alpha", "beta", "gamma"]
        Window.keys("dd")
        Window.await_all_rows(1, ["beta", "gamma"])
        {:ok, context}
      end
    end

    scenario "Ctrl-w followed by a key that is not a pane command does nothing more" do
      given_ "two panes", context do
        Window.start_with(@files, open: "a.txt")
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ "Ctrl-w is followed by x, which means nothing after it", context do
        Window.keys("<C-w>x")
        {:ok, context}
      end

      then_ "no character was deleted and the panes are as they were", context do
        for id <- Window.pane_ids(), do: assert(Window.rows(id) == ["alpha", "beta", "gamma"])
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end
    end

    scenario "keys pressed while one mode is ending are not lost or doubled" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "insert, command line and normal commands follow one another without a pause",
            context do
        Window.keys("iabc<Esc>:s/b/B/<CR>Adef<Esc>0x:s/c/C/<CR>$x")
        {:ok, context}
      end

      then_ "every one of them was applied once, in order", context do
        Window.await_all_rows(1, ["BCde"])
        {:ok, context}
      end
    end
  end
end
