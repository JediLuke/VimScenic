defmodule VimScenic.Runtime.TreeTest do
  use VimScenic.EditorCase

  @moduletag files: %{
               "README.md" => "readme\n",
               "lib/app.ex" => "defmodule App do\nend\n",
               "lib/deep/inner.ex" => "inner\n",
               "test/app_test.exs" => "test\n",
               ".hidden" => "secret\n"
             }

  defp tree, do: Enum.find(panes(), &(&1.kind == :list))

  test "opens in a dock on the left and takes focus", %{dir: dir} do
    ex("tree")
    assert %{focused: true, rect: {0, 0, 32, 29}} = tree()

    assert text() ==
             Enum.join(["- #{Path.basename(dir)}/", "  + lib/", "  + test/", "    README.md"], "\n")
  end

  test "toggling hides it and gives focus back" do
    ex("e README.md")
    ex("tree")
    ex("tree")
    assert tree() == nil
    assert pane().name == "README.md"
  end

  test "Enter opens a directory, then a file in the pane that had focus" do
    ex("tree")
    keys("j<CR>")
    assert text() =~ "  - lib/\n    + deep/\n      app.ex"
    keys("jj<CR>")
    assert %{name: "lib/app.ex", focused: true} = pane()
    assert text() == "defmodule App do\nend"
    # the tree stays open
    assert tree() != nil
  end

  test "l and h expand and collapse" do
    ex("tree")
    keys("jl")
    assert text() =~ "- lib/"
    keys("l")
    assert cursor() == {3, 1}
    keys("h")
    assert cursor() == {2, 1}
    keys("h")
    assert text() =~ "+ lib/"
  end

  test "ordinary motions work in the tree" do
    ex("tree")
    # `G` keeps the cursor's column, as it does in Neovim ('nostartofline')
    keys("G")
    assert cursor() == {4, 1}
    keys("gg/README<CR>")
    assert cursor() == {4, 5}
  end

  test "the tree cannot be edited" do
    ex("tree")
    before = text()
    keys("ddxD")
    assert text() == before
    keys("i")
    assert mode() == :normal
    assert message() == "Buffer is read-only"
  end

  test "it is reached with pane navigation" do
    ex("e README.md")
    ex("tree")
    keys("<C-w>l")
    assert pane().name == "README.md"
    keys("<C-w>h")
    assert pane().kind == :list
  end

  test "reveal shows the current file" do
    ex("e lib/deep/inner.ex")
    ex("reveal")
    assert pane().kind == :list
    {line, _} = cursor()
    assert Enum.at(String.split(text(), "\n"), line - 1) =~ "inner.ex"
  end

  test "hidden files are shown on request" do
    ex("tree")
    refute text() =~ ".hidden"
    keys("H")
    assert text() =~ ".hidden"
  end

  test "it follows the disk", %{dir: dir} do
    ex("tree")
    File.write!(Path.join(dir, "added.txt"), "new")
    eventually(fn -> text() =~ "added.txt" end, 6_000)
    File.rm!(Path.join(dir, "added.txt"))
    eventually(fn -> not (text() =~ "added.txt") end, 6_000)
  end

  test "the cursor stays on its file when rows appear above it", %{dir: dir} do
    ex("tree")
    keys("G")
    File.write!(Path.join(dir, "AAA.txt"), "new")
    eventually(fn -> text() =~ "AAA.txt" end, 6_000)
    {line, _} = cursor()
    assert Enum.at(String.split(text(), "\n"), line - 1) =~ "README.md"
  end

  test ":q in the tree closes the tree, not the editor" do
    ex("tree")
    ex("q")
    assert tree() == nil
    refute VimScenic.Runtime.Workspace.snapshot().layout.quit
  end

  describe "commands given while the tree has focus" do
    setup do
      ex("e README.md")
      ex("tree")
      :ok
    end

    test ":bd closes the tree and leaves the file pane alone" do
      assert :ok = ex("bd")
      assert [%{name: "README.md", focused: true}] = panes()
    end

    test ":help opens beside the file pane" do
      assert :ok = ex("help")
      assert ["README.md", "[Help]"] == for(p <- panes(), p.kind != :list, do: p.name)
      assert tree().rect == {0, 0, 32, 29}
    end

    test ":config opens in the file pane" do
      assert :ok = ex("config")
      assert tree() != nil
      assert pane().name =~ "init.exs"
      refute pane().kind == :list
    end

    test ":evalbuffer refuses to run a list" do
      assert {:error, "This buffer is a list, not code"} = ex("evalbuffer")
    end

    test "the tree's process dying closes the dock" do
      id = tree().buffer
      pid = VimScenic.Runtime.Workspace.read(fn s -> s.docs[id].pid end)
      Process.exit(pid, :kill)
      eventually(fn -> tree() == nil end, 5_000)
      assert [%{name: "README.md"}] = panes()

      # and it opens again
      assert :ok = ex("tree")
      assert tree().focused
    end
  end

  describe "splitting from the tree" do
    test ":vs FILE opens the file beside the pane you came from" do
      ex("e README.md")
      ex("tree")
      assert tree().focused

      assert :ok = ex("vs lib/app.ex")
      assert ["README.md", "lib/app.ex"] == for(p <- panes(), p.kind != :list, do: p.name)
      assert pane().name == "lib/app.ex"
      assert text(1) == "readme"

      # every pane bound is a pane on screen: nothing is left holding a source
      assert VimScenic.Runtime.Workspace.read(fn s -> map_size(s.panes) end) == length(panes())
    end

    test "a split with no file splits the file pane, not the dock" do
      ex("e README.md")
      ex("tree")
      keys("<C-w>s")

      assert [%{name: "README.md"}, %{name: "README.md"}] =
               Enum.filter(panes(), &(&1.kind != :list))

      assert tree().rect == {0, 0, 32, 29}
      assert pane().name == "README.md"
      assert VimScenic.Runtime.Workspace.read(fn s -> map_size(s.panes) end) == length(panes())
    end

    test ":sp FILE from the search results keeps the pane you came from" do
      ex("e README.md")
      ex("grep readme")
      eventually(fn -> Enum.any?(panes(), &(&1.kind == :list and &1.focused)) end)

      assert :ok = ex("sp lib/app.ex")
      names = for p <- panes(), p.kind != :list, do: p.name
      assert Enum.sort(names) == ["README.md", "lib/app.ex"]
      assert pane().name == "lib/app.ex"
    end
  end
end
