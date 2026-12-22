defmodule VimScenic.Runtime.ListsTest do
  @moduledoc """
  The tree and the list of changed files at their edges: directories that
  cannot be read, links, files outside the project, a repository that breaks
  under the list, and comparisons the window has no room for.
  """
  use VimScenic.EditorCase

  @moduletag files: %{
               "README.md" => "readme\n",
               "lib/app.ex" => "one\ntwo\nthree\n",
               "lib/deep/inner.ex" => "inner\n",
               "empty/.keep" => "",
               "top.txt" => "top\n"
             }

  defp list, do: Enum.find(panes(), &(&1.kind == :list))
  defp shown, do: text(list().id)
  defp rows, do: String.split(shown(), "\n")

  describe "the tree" do
    test "a link to a file is a file, and opens what it points to", %{dir: dir} do
      File.ln_s!("README.md", Path.join(dir, "link.md"))
      ex("Tree")
      assert "    link.md" in rows()
      keys("/link<CR><CR>")
      assert text() == "readme"
    end

    test "a link to a directory is marked with an @ and is not followed", %{dir: dir} do
      # a link back up the tree would otherwise never end
      File.ln_s!(".", Path.join(dir, "loop"))
      ex("Tree")
      assert "    loop@" in rows()
      before = shown()
      keys("/loop<CR><CR>l")
      assert shown() == before
      assert pane().kind == :list
    end

    test "a directory that cannot be read says why instead of listing nothing", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "locked"))
      File.chmod!(Path.join(dir, "locked"), 0o000)
      on_exit(fn -> File.chmod(Path.join(dir, "locked"), 0o700) end)
      ex("Tree")
      keys("/locked<CR>l")
      eventually(fn -> shown() =~ "permission denied" end)
      # and the rest of the tree still works
      keys("/README<CR><CR>")
      assert text() == "readme"
    end

    test "l on a directory that is open goes to its first entry, and does nothing in an empty one" do
      ex("Tree")
      keys("/lib<CR>l")
      assert shown() =~ "  - lib/"
      line = elem(cursor(), 0)
      keys("l")
      assert elem(cursor(), 0) == line + 1
      ex("set")
      keys("H/empty<CR>l")
      eventually(fn -> shown() =~ "  - empty/" end)
      line = elem(cursor(), 0)
      keys("H")
      eventually(fn -> not (shown() =~ ".keep") end)
      keys("l")
      assert elem(cursor(), 0) == line
    end

    test "the arrows open and close directories too" do
      ex("Tree")
      keys("/lib<CR><Right>")
      assert shown() =~ "  - lib/"
      keys("<Left>")
      assert shown() =~ "  + lib/"
    end

    test "h on a file goes to the directory it is in; h on that closes it" do
      ex("Tree")
      keys("/lib<CR>l/app<CR>")
      keys("h")
      assert Enum.at(rows(), elem(cursor(), 0) - 1) == "  - lib/"
      keys("h")
      assert shown() =~ "  + lib/"
    end

    test "R reads the directories again", %{dir: dir} do
      ex("Tree")
      File.write!(Path.join(dir, "appeared.txt"), "")
      keys("R")
      eventually(fn -> shown() =~ "appeared.txt" end, 5_000)
    end

    test "revealing a file outside the project says it is not under it", %{dir: dir} do
      outside =
        Path.join(System.tmp_dir!(), "vsc_outside_#{System.unique_integer([:positive])}.txt")

      File.write!(outside, "elsewhere\n")
      on_exit(fn -> File.rm(outside) end)
      ex("e " <> outside)
      assert text() == "elsewhere"
      ex("Reveal")
      eventually(fn -> (message() || "") =~ "is not under #{dir}" end)
    end

    test "revealing a file opens every directory down to it" do
      ex("e lib/deep/inner.ex")
      assert :ok = ex("Reveal")
      eventually(fn -> shown() =~ "        inner.ex" end)
      assert Enum.slice(rows(), 2, 3) == ["  - lib/", "    - deep/", "        inner.ex"]
      assert Enum.at(rows(), elem(cursor(list().id), 0) - 1) == "        inner.ex"
    end

    test "keys that edit do nothing in it, and it cannot be written" do
      ex("Tree")
      before = shown()
      for keys <- ["x", "dd", "ix<Esc>", "p", ">>", "J", "~", "cc<Esc>", "u"], do: keys(keys)
      assert shown() == before
      assert mode() == :normal
    end
  end

  describe "the list of changes" do
    setup %{dir: dir} do
      git = fn args -> {_, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true) end
      git.(["init", "-q", "-b", "main"])
      git.(["config", "user.email", "test@example.com"])
      git.(["config", "user.name", "Test"])
      git.(["add", "."])
      git.(["commit", "-q", "-m", "first"])
      File.write!(Path.join(dir, "lib/app.ex"), "one\nTWO\nthree\n")
      File.write!(Path.join(dir, "lib/deep/inner.ex"), "inner changed\n")
      File.write!(Path.join(dir, "top.txt"), "top changed\n")
      {:ok, git: git}
    end

    defp loaded, do: eventually(fn -> list() != nil and not (shown() =~ "loading") end, 5_000)

    test "Enter, l and h fold and unfold a directory" do
      ex("Changes")
      loaded()
      assert tl(rows()) == ["- lib/", "  - deep/", "    M inner.ex", "  M app.ex", "M top.txt"]
      keys("/deep<CR>h")
      assert tl(rows()) == ["- lib/", "  + deep/", "  M app.ex", "M top.txt"]
      keys("l")
      assert "    M inner.ex" in rows()
      keys("<CR>")
      refute "    M inner.ex" in rows()
      keys("o")
      assert "    M inner.ex" in rows()
    end

    test "h on a file goes to its directory, and does nothing for a file at the top" do
      ex("Changes")
      loaded()
      keys("/inner<CR>h")
      assert Enum.at(rows(), elem(cursor(), 0) - 1) == "  - deep/"
      keys("/top<CR>")
      line = elem(cursor(), 0)
      keys("h")
      assert elem(cursor(), 0) == line
    end

    test "R lists the changes again", %{dir: dir} do
      ex("Changes")
      loaded()
      File.write!(Path.join(dir, "new.txt"), "new\n")
      keys("R")
      eventually(fn -> shown() =~ "A new.txt" end, 5_000)
      assert shown() =~ "4 changed"
    end

    test "when git can no longer answer, the list says what it said", %{dir: dir} do
      ex("Changes")
      loaded()
      File.rm_rf!(Path.join(dir, ".git"))
      keys("R")
      eventually(fn -> hd(rows()) =~ "Not a Git repository" end, 5_000)
      # one line, not the page of usage git prints outside a repository
      refute hd(rows()) =~ "usage"
      # the editor is unharmed, and the list closes as usual
      keys("q")
      assert list() == nil
    end

    test "with nothing changed it says so", %{git: git} do
      git.(["checkout", "-q", "."])
      ex("Changes")
      loaded()
      assert shown() =~ "no changes"
      keys("<CR>")
      assert length(panes()) == 2
    end

    test "]F and [F go round the changed files, and need a comparison to be open" do
      ex("Changes")
      loaded()
      keys("]F")
      assert message() == "Not in a comparison (use :Changes)"
      keys("/app<CR><CR>")
      assert pane().name == "lib/app.ex"
      keys("]F")
      assert pane().name == "lib/deep/inner.ex"
      keys("]F")
      assert pane().name == "top.txt"
      keys("]F")
      assert pane().name == "lib/app.ex"
      keys("[F")
      assert pane().name == "top.txt"
    end

    test "]c says when there are no more changes, and that it needs a comparison" do
      ex("Changes")
      loaded()
      keys("/app<CR><CR>")
      assert cursor() == {2, 1}
      keys("]c")
      assert message() == "No more changes"
      keys("[c")
      assert message() == "No more changes"
      keys("<C-w>h<C-w>h")
      assert pane().kind == :list
      keys("]c")
      assert message() == "Not in a comparison (use :Changes)"
    end

    test "a file whose base version is binary is shown as such", %{dir: dir, git: git} do
      File.write!(Path.join(dir, "blob.dat"), <<0, 255, 1, 254>>)
      git.(["add", "blob.dat"])
      git.(["commit", "-q", "-m", "blob"])
      File.write!(Path.join(dir, "blob.dat"), "now text\n")
      ex("Changes")
      loaded()
      keys("/blob<CR><CR>")
      [_, left, right] = panes()
      assert text(left.id) == "(binary file)"
      assert text(right.id) == "now text"
    end

    test ":Changes again starts a fresh list, and :diffoff with none open is nothing" do
      ex("Changes")
      loaded()
      keys("/app<CR><CR>")
      assert length(panes()) == 3
      assert :ok = ex("Changes HEAD")
      loaded()
      assert length(panes()) == 2
      assert :ok = ex("diffoff")
      assert list() == nil
      assert :ok = ex("diffoff")
    end

    test "closing the base side by hand ends the comparison quietly" do
      ex("Changes")
      loaded()
      keys("/app<CR><CR>")
      [_, left, right] = panes()
      keys("<C-w>h")
      assert focused() == left.id
      ex("q")
      assert length(panes()) == 2
      keys("]c")
      assert message() == "Not in a comparison (use :Changes)"
      # the working file is an ordinary buffer again, and can be edited
      assert pane(right.id).name == "lib/app.ex"
      assert :ok = ex("diffoff")
      assert [%{name: "lib/app.ex"}] = panes()
    end

    @tag size: {30, 6}
    test "in a window too narrow for two panes, the working file is shown alone" do
      ex("Changes")
      loaded()
      keys("/top<CR><CR>")
      assert pane().name == "top.txt"
      assert text() == "top changed"
      assert length(panes()) == 2
    end

    test "files of more than forty thousand lines are shown side by side without alignment", %{
      dir: dir,
      git: git
    } do
      big = Enum.map_join(1..40_100, "\n", &"line #{&1}") <> "\n"
      File.write!(Path.join(dir, "big.txt"), big)
      git.(["add", "big.txt"])
      git.(["commit", "-q", "-m", "big"])
      File.write!(Path.join(dir, "big.txt"), String.replace(big, "line 5\n", "line five\n"))
      ex("Changes")
      loaded()
      keys("/big<CR><CR>")
      [_, left, right] = panes()
      assert pane(right.id).name == "big.txt"
      assert VimScenic.API.lines(left.id, 5, 1) == ["line 5"]
      assert VimScenic.API.lines(right.id, 5, 1) == ["line five"]
      keys("]c")
      assert message() == "No more changes"
    end
  end

  describe "list.action" do
    test "does nothing in a buffer that is not a list, or without an action" do
      ex("e README.md")
      assert :ok = command("list.action", %{args: [:activate]})
      assert :ok = command("list.action")
      assert text() == "readme"
      assert length(panes()) == 1
    end

    test "an action a list does not know is ignored" do
      ex("Tree")
      before = shown()
      assert :ok = command("list.action", %{args: [:no_such_action]})
      assert shown() == before
    end
  end
end
