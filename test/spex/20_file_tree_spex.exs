defmodule VimScenic.FileTreeSpex do
  @moduledoc """
  The file tree.

  It is a buffer in a pane in a dock on the left, so everything that moves
  a cursor moves in it; what it adds is what Enter, `l`, `h`, `H`, `R` and
  `q` do. The scenarios drive it by keyboard only, read its rows off the
  screen, and check the disk and the other pane for what it opened.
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
    "README.md" => "readme\n",
    "Zebra.txt" => "z\n",
    "apple.txt" => "a\n",
    ".hidden" => "secret\n",
    "lib/app.ex" => "defmodule App do\nend\n",
    "lib/app/deep/worker.ex" => "defmodule App.Deep.Worker do\nend\n",
    "test/app_test.exs" => "test\n"
  }

  defp open_tree(files \\ @files, opts \\ []) do
    dir = Window.start_with(files, opts)
    Window.keys(":tree<CR>")
    tree = Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)
    Window.await(fn -> Window.rows(tree) != [] end)
    {dir, tree}
  end

  defp editor(tree), do: hd(Window.pane_ids() -- [tree])
  defp current_row(tree), do: Enum.at(Window.rows(tree), Window.cursor(tree).row)

  # Put the tree's cursor on the row showing `name`.
  defp goto(tree, name) do
    index = Window.await(fn -> Enum.find_index(Window.rows(tree), &(String.trim(&1) =~ name)) end)
    Window.keys("#{index + 1}G")
    Window.await(fn -> Window.cursor(tree).row == index end)
  end

  spex "Opening the tree", description: "Where it goes and what it lists" do
    scenario ":tree opens a dock on the left listing the project" do
      given_ "a project and an editor with one pane", context do
        dir = Window.start_with(@files)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":tree is run", context do
        Window.keys(":tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "the tree is to the left of the editing pane and has the keyboard", context do
        Window.await(fn -> Window.focused_pane() == context.tree end)
        tree = Window.bounds(context.tree)
        pane = Window.bounds(editor(context.tree))
        assert tree.left == 0
        assert pane.left >= tree.left + tree.width
        assert tree.height == pane.height
        {:ok, context}
      end

      and_ "it lists the project: its name, then directories, then files, each sorted without regard to case",
           context do
        assert Window.rows(context.tree) == [
                 "- #{Path.basename(context.dir)}/",
                 "  + lib/",
                 "  + test/",
                 "    apple.txt",
                 "    README.md",
                 "    Zebra.txt"
               ]

        {:ok, context}
      end

      and_ "dotfiles are not listed", context do
        refute Window.text(context.tree) =~ ".hidden"
        {:ok, context}
      end

      and_ "its status line counts the rows", context do
        assert Window.status(context.tree) =~ "1/6"
        {:ok, context}
      end
    end

    scenario ":tree again closes it and gives the keyboard back" do
      given_ "a file open and the tree open", context do
        {_, tree} = open_tree(@files, open: "README.md")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ ":tree is run again", context do
        Window.keys(":tree<CR>")
        {:ok, context}
      end

      then_ "one pane is left, showing the file, focused, and as wide as the window", context do
        Window.await(fn -> Window.pane_ids() == [1] end)
        assert Window.focused_pane() == 1
        assert Window.status(1) =~ "README.md"
        assert Window.bounds(1).left == 0
        {:ok, context}
      end

      and_ "q in the tree closes it the same way", context do
        Window.keys(":tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await(fn -> Window.focused_pane() == tree end)
        Window.keys("q")
        Window.await(fn -> Window.pane_ids() == [1] end)
        assert Window.focused_pane() == 1
        {:ok, context}
      end
    end

    scenario "the tree is read-only" do
      given_ "the tree", context do
        {_, tree} = open_tree()
        {:ok, Map.merge(context, %{tree: tree, rows: Window.rows(tree)})}
      end

      when_ "editing keys are pressed in it", context do
        for keys <- ["x", "dd", "D", "J", ">>", "~", "rX"], do: Window.keys(keys)
        {:ok, context}
      end

      then_ "its rows are unchanged", context do
        assert Window.rows(context.tree) == context.rows
        assert Window.pane(context.tree).read_only
        {:ok, context}
      end
    end
  end

  spex "Moving in the tree", description: "It is a buffer: motions, counts and search work" do
    scenario "motions, counts and search" do
      given_ "the tree with lib/ expanded", context do
        {_, tree} = open_tree()
        goto(tree, "lib/")
        Window.keys("l")
        Window.await_text(tree, "- lib/")
        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "j and k move a row at a time, and a count moves several", context do
        Window.keys("gg")
        Window.keys("j")
        assert Window.cursor(context.tree).row == 1
        Window.keys("3j")
        assert Window.cursor(context.tree).row == 4
        Window.keys("2k")
        assert Window.cursor(context.tree).row == 2
        {:ok, context}
      end

      and_ "G and gg go to the ends", context do
        Window.keys("G")
        assert Window.cursor(context.tree).row == length(Window.rows(context.tree)) - 1
        Window.keys("gg")
        assert Window.cursor(context.tree).row == 0
        {:ok, context}
      end

      and_ "a search finds a name", context do
        Window.keys("/Zebra<CR>")
        Window.await(fn -> current_row(context.tree) =~ "Zebra.txt" end)
        {:ok, context}
      end

      and_ "the status line follows the cursor", context do
        row = Window.cursor(context.tree).row + 1
        assert Window.status(context.tree) =~ "#{row}/#{length(Window.rows(context.tree))}"
        {:ok, context}
      end
    end
  end

  spex "Directories", description: "Expanding, collapsing and nesting" do
    scenario "Enter and l open a directory; h closes it" do
      given_ "the tree with its cursor on lib/", context do
        {_, tree} = open_tree()
        goto(tree, "lib/")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "l is pressed", context do
        Window.keys("l")
        {:ok, context}
      end

      then_ "lib/ is marked open and its entries follow it, indented, directories first", context do
        Window.await_text(context.tree, "- lib/")
        rows = Window.rows(context.tree)
        at = Enum.find_index(rows, &(&1 == "  - lib/"))
        assert Enum.slice(rows, at, 4) == ["  - lib/", "    + app/", "      app.ex", "  + test/"]
        {:ok, context}
      end

      and_ "the cursor is still on lib/", context do
        assert current_row(context.tree) == "  - lib/"
        {:ok, context}
      end

      and_ "h closes it again", context do
        Window.keys("h")
        Window.await_text(context.tree, "+ lib/")
        refute Window.text(context.tree) =~ "app.ex"
        {:ok, context}
      end

      and_ "Enter opens it as l did", context do
        Window.keys("<CR>")
        Window.await_text(context.tree, "- lib/")
        assert Window.text(context.tree) =~ "app.ex"
        {:ok, context}
      end
    end

    scenario "h on an entry inside a directory goes to that directory" do
      given_ "lib/ open and the cursor on a file inside it", context do
        {_, tree} = open_tree()
        goto(tree, "lib/")
        Window.keys("l")
        Window.await_text(tree, "app.ex")
        goto(tree, "app.ex")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "h is pressed", context do
        Window.keys("h")
        {:ok, context}
      end

      then_ "the cursor is on lib/, which is still open", context do
        Window.await(fn -> current_row(context.tree) == "  - lib/" end)
        {:ok, context}
      end
    end

    scenario "directories nest, and a closed directory remembers what was open inside" do
      given_ "three levels opened", context do
        {_, tree} = open_tree()
        goto(tree, "lib/")
        Window.keys("l")
        goto(tree, "app/")
        Window.keys("l")
        goto(tree, "deep/")
        Window.keys("l")
        Window.await_text(tree, "worker.ex")
        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "each level is indented two more columns", context do
        rows = Window.rows(context.tree)
        assert "  - lib/" in rows
        assert "    - app/" in rows
        assert "      - deep/" in rows
        assert "          worker.ex" in rows
        {:ok, context}
      end

      and_ "closing lib/ hides all of it", context do
        goto(context.tree, "lib/")
        Window.keys("h")
        Window.await(fn -> not (Window.text(context.tree) =~ "worker.ex") end)
        {:ok, context}
      end

      and_ "opening lib/ again shows the levels that were open", context do
        Window.keys("l")
        Window.await_text(context.tree, "worker.ex")
        {:ok, context}
      end
    end

    scenario "an empty directory opens to nothing" do
      given_ "a project with an empty directory", context do
        dir = Window.start_with(%{"a.txt" => "a\n"})
        File.mkdir_p!(Path.join(dir, "hollow"))
        Window.keys(":tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(tree, "hollow/")
        goto(tree, "hollow/")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "it is opened", context do
        Window.keys("l")
        {:ok, context}
      end

      then_ "it is marked open and no rows were added", context do
        Window.await_text(context.tree, "- hollow/")
        assert length(Window.rows(context.tree)) == 3
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "H shows dotfiles, and hides them again" do
      given_ "the tree", context do
        {_, tree} = open_tree()
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "H is pressed", context do
        Window.keys("H")
        {:ok, context}
      end

      then_ ".hidden is listed", context do
        Window.await_text(context.tree, ".hidden")
        {:ok, context}
      end

      and_ "H again hides it", context do
        Window.keys("H")
        Window.await(fn -> not (Window.text(context.tree) =~ ".hidden") end)
        {:ok, context}
      end
    end
  end

  spex "Opening files from the tree", description: "Enter and o" do
    scenario "Enter on a file opens it in the pane beside the tree and moves there" do
      given_ "the tree with the cursor on a nested file", context do
        {_, tree} = open_tree()
        goto(tree, "lib/")
        Window.keys("l")
        goto(tree, "app.ex")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "Enter is pressed", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "the file is in the editing pane, which now has the keyboard", context do
        pane = editor(context.tree)
        Window.await_all_rows(pane, ["defmodule App do", "end"])
        Window.await_status(pane, "lib/app.ex")
        Window.await(fn -> Window.focused_pane() == pane end)
        assert Window.mode(pane) == "NORMAL"
        {:ok, context}
      end

      and_ "the tree is still open, and still shows what it showed", context do
        assert Window.text(context.tree) =~ "app.ex"
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end

      and_ "typing now edits the file", context do
        Window.keys("ccchanged<Esc>")
        Window.await_text(editor(context.tree), "changed")
        {:ok, context}
      end
    end

    scenario "o opens a file as Enter does" do
      given_ "the tree with the cursor on a file", context do
        {_, tree} = open_tree()
        goto(tree, "README.md")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "o is pressed", context do
        Window.keys("o")
        {:ok, context}
      end

      then_ "the file is shown beside the tree", context do
        Window.await_all_rows(editor(context.tree), ["readme"])
        {:ok, context}
      end
    end

    scenario "with several panes, the file opens in the one that last had the keyboard" do
      given_ "two editing panes, the left one used last, and the tree", context do
        Window.start_with(@files, open: "apple.txt")
        Window.keys(":vs Zebra.txt<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        [left, right] = Window.pane_ids()
        Window.keys("<C-w>h")
        Window.await(fn -> Window.focused_pane() == left end)
        Window.keys(":tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        goto(tree, "README.md")
        {:ok, Map.merge(context, %{left: left, right: right, tree: tree})}
      end

      when_ "a file is opened from the tree", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "it replaces what the left pane showed, and the right pane is untouched", context do
        Window.await_all_rows(context.left, ["readme"])
        assert Window.rows(context.right) == ["z"]
        assert Window.focused_pane() == context.left
        {:ok, context}
      end
    end

    scenario "opening the same file twice does not open it twice" do
      given_ "a file opened from the tree and changed", context do
        {_, tree} = open_tree()
        goto(tree, "README.md")
        Window.keys("<CR>")
        pane = editor(tree)
        Window.await_all_rows(pane, ["readme"])
        Window.keys("x<C-w>h")
        Window.await(fn -> Window.focused_pane() == tree end)
        {:ok, Map.merge(context, %{tree: tree, pane: pane})}
      end

      when_ "it is opened from the tree again", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "the pane shows the same buffer, change included", context do
        Window.await(fn -> Window.focused_pane() == context.pane end)
        assert Window.rows(context.pane) == ["eadme"]
        assert Window.status(context.pane) =~ "[+]"
        {:ok, context}
      end
    end
  end

  spex "The tree and the disk", description: "It follows what is there" do
    scenario "a file created on disk appears without being asked" do
      given_ "the tree open", context do
        {dir, tree} = open_tree(%{"a.txt" => "a\n"})
        {:ok, Map.merge(context, %{dir: dir, tree: tree})}
      end

      when_ "a file appears on disk", context do
        Project.write(context.dir, "brand_new.txt", "hi\n")
        {:ok, context}
      end

      then_ "it appears in the tree, in its sorted place", context do
        Window.await_text(context.tree, "brand_new.txt", 8_000)
        assert Enum.drop(Window.rows(context.tree), 1) == ["    a.txt", "    brand_new.txt"]
        {:ok, context}
      end
    end

    scenario "a file deleted on disk disappears, and the cursor stays on a real row" do
      given_ "the tree with the cursor on its last row", context do
        {dir, tree} = open_tree(%{"a.txt" => "a\n", "b.txt" => "b\n", "c.txt" => "c\n"})
        Window.keys("G")
        {:ok, Map.merge(context, %{dir: dir, tree: tree})}
      end

      when_ "that file is deleted", context do
        Process.sleep(1_100)
        Project.delete(context.dir, "c.txt")
        {:ok, context}
      end

      then_ "its row is gone and the cursor is on the new last row", context do
        Window.await(fn -> not (Window.text(context.tree) =~ "c.txt") end, 8_000)
        assert Window.cursor(context.tree).row == length(Window.rows(context.tree)) - 1
        assert current_row(context.tree) =~ "b.txt"
        {:ok, context}
      end
    end

    scenario "a change inside an open directory shows up; inside a closed one it waits" do
      given_ "lib/ open and test/ closed", context do
        {dir, tree} = open_tree()
        goto(tree, "lib/")
        Window.keys("l")
        Window.await_text(tree, "app.ex")
        {:ok, Map.merge(context, %{dir: dir, tree: tree})}
      end

      when_ "a file is added to each", context do
        Project.write(context.dir, "lib/added.ex", "x\n")
        Project.write(context.dir, "test/added_test.exs", "x\n")
        {:ok, context}
      end

      then_ "the one in lib/ appears", context do
        Window.await_text(context.tree, "added.ex", 8_000)
        refute Window.text(context.tree) =~ "added_test.exs"
        {:ok, context}
      end

      and_ "the one in test/ is there when test/ is opened", context do
        goto(context.tree, "test/")
        Window.keys("l")
        Window.await_text(context.tree, "added_test.exs")
        {:ok, context}
      end
    end

    scenario "R reads the disk again at once" do
      given_ "the tree", context do
        {dir, tree} = open_tree(%{"a.txt" => "a\n"})
        {:ok, Map.merge(context, %{dir: dir, tree: tree})}
      end

      when_ "a file is created and R pressed straight away", context do
        Project.write(context.dir, "now.txt", "x\n")
        Window.keys("R")
        {:ok, context}
      end

      then_ "the file is listed well inside the watcher's interval", context do
        Window.await_text(context.tree, "now.txt", 1_000)
        {:ok, context}
      end
    end
  end

  spex "Finding the current file", description: ":reveal" do
    scenario ":reveal opens the tree down to the file being edited" do
      given_ "a deeply nested file open and no tree", context do
        files = %{"lib/one/two/target.ex" => "x\n", "lib/other.ex" => "y\n", "top.txt" => "t\n"}
        Window.start_with(files, open: "lib/one/two/target.ex")
        {:ok, context}
      end

      when_ ":reveal is run", context do
        Window.keys(":reveal<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "every directory on the way is open", context do
        Window.await_text(context.tree, "target.ex")
        rows = Window.rows(context.tree)
        assert "  - lib/" in rows
        assert "    - one/" in rows
        assert "      - two/" in rows
        {:ok, context}
      end

      and_ "the tree's cursor is on the file", context do
        Window.await(fn -> current_row(context.tree) =~ "target.ex" end)
        {:ok, context}
      end

      and_ "the tree has the keyboard", context do
        assert Window.focused_pane() == context.tree
        {:ok, context}
      end
    end

    scenario ":reveal with the tree already open moves its cursor" do
      given_ "the tree open, then another file opened by name", context do
        {_, tree} = open_tree()
        Window.keys(":e test/app_test.exs<CR>")
        pane = editor(tree)
        Window.await_status(pane, "test/app_test.exs")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ ":reveal is run", context do
        Window.keys(":reveal<CR>")
        {:ok, context}
      end

      then_ "test/ is open and the cursor is on the file", context do
        Window.await_text(context.tree, "- test/")
        Window.await(fn -> current_row(context.tree) =~ "app_test.exs" end)
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end
    end

    scenario ":reveal on a buffer with no file says so" do
      given_ "an unnamed buffer", context do
        Window.start_with(@files)
        {:ok, context}
      end

      when_ ":reveal is run", context do
        Window.keys(":reveal<CR>")
        {:ok, context}
      end

      then_ "the editor explains and does not fall over", context do
        Window.await(fn -> Window.messages() != [] or length(Window.pane_ids()) == 2 end)
        Window.keys("<Esc>")
        assert Window.pane_ids() != []
        {:ok, context}
      end
    end
  end
end
