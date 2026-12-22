defmodule VimScenic.Runtime.DiffTest do
  use VimScenic.EditorCase

  @moduletag files: %{
               "lib/keep.ex" => "one\ntwo\nthree\nfour\nfive\n",
               "lib/gone.ex" => "bye\n",
               "lib/old_name.ex" =>
                 "renamed content that is long enough to be detected as a rename\nline two\nline three\n",
               "README.md" => "readme\n"
             }

  setup %{dir: dir} do
    git = fn args -> {_, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true) end
    git.(["init", "-q", "-b", "main"])
    git.(["config", "user.email", "test@example.com"])
    git.(["config", "user.name", "Test"])
    git.(["add", "."])
    git.(["commit", "-q", "-m", "first"])
    git.(["checkout", "-q", "-b", "feature"])

    File.write!(Path.join(dir, "lib/keep.ex"), "one\nTWO\nthree\nextra\nfour\nfive\n")
    File.rm!(Path.join(dir, "lib/gone.ex"))
    File.rename!(Path.join(dir, "lib/old_name.ex"), Path.join(dir, "lib/new_name.ex"))
    git.(["add", "-A"])
    git.(["commit", "-q", "-m", "second"])
    # and one file that is not committed at all
    File.write!(Path.join(dir, "notes.txt"), "untracked\n")

    VimScenic.API.reset(root: dir, size: {120, 30})
    {:ok, git: git}
  end

  defp list, do: Enum.find(panes(), &(&1.kind == :list))
  defp loaded, do: eventually(fn -> not (text(list().id) =~ "loading") end, 5_000)

  test "lists what differs from where the branch left main" do
    assert :ok = ex("Changes")
    loaded()

    assert text(list().id) =~ "main ("
    assert text(list().id) =~ "4 changed"

    assert text(list().id) |> String.split("\n") |> tl() == [
             "- lib/",
             "  D gone.ex",
             "  M keep.ex",
             "  R new_name.ex  (was lib/old_name.ex)",
             "A notes.txt"
           ]
  end

  test "opening a file shows base and working copy side by side" do
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")

    assert [_list, left, right] = panes()
    assert left.name =~ "lib/keep.ex @ main"
    assert text(left.id) == "one\ntwo\nthree\nfour\nfive"
    assert right.name == "lib/keep.ex"
    assert right.focused
    # the cursor starts on the first change
    assert right.cursor == {2, 1}
  end

  test "the base side cannot be edited and the working side can" do
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")
    keys("x")
    assert text() =~ "WO\n"
    keys("<C-w>hx")
    assert message() == "Buffer is read-only"
  end

  test "]c and [c move between changes" do
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")
    keys("]c")
    assert cursor() == {4, 1}
    assert {:error, "No more changes"} = command("diff.next_hunk")
    keys("[c")
    assert cursor() == {2, 1}
  end

  test "the panes scroll together and stay aligned" do
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")
    [_, left, right] = panes()

    frames = fn ->
      layout = VimScenic.Runtime.Workspace.snapshot().layout

      for id <- [left.id, right.id],
          pane = Enum.find(layout.panes, &(&1.id == id)),
          do: Scenic.PubSub.get(pane.source)
    end

    [lf, rf] = eventually(fn -> if Enum.all?(frames.(), & &1), do: frames.() end)
    # "extra" on the right is faced by a filler on the left
    assert Enum.map(rf.rows, & &1.line) == [0, 1, 2, 3, 4, 5]
    assert Enum.map(lf.rows, & &1.line) == [0, 1, 2, nil, 3, 4]
    assert Enum.at(rf.rows, 1).bg == :changed
    assert Enum.at(lf.rows, 1).bg == :changed
    assert Enum.at(rf.rows, 3).bg == :added
    assert Enum.at(lf.rows, 3).bg == :filler
  end

  test "an edit realigns straight away" do
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")
    # put line two back as it was: one change is left
    keys("ggjcctwo<Esc>")
    assert {:error, "No more changes"} = command("diff.previous_hunk")
    keys("gg]c")
    assert cursor() == {4, 1}
  end

  test "a deleted file shows its base beside nothing" do
    ex("Changes")
    loaded()
    keys("/gone<CR><CR>")
    [_, left, right] = panes()
    assert text(left.id) == "bye"
    assert right.name == "lib/gone.ex (deleted)"
    assert text(right.id) == ""
  end

  test "an added file shows nothing on the base side" do
    ex("Changes")
    loaded()
    keys("/notes<CR><CR>")
    [_, left, right] = panes()
    assert text(left.id) == ""
    assert text(right.id) == "untracked"
  end

  test "a renamed file is compared with its old path" do
    ex("Changes")
    loaded()
    keys("/new_name<CR><CR>")
    [_, left, right] = panes()
    assert left.name =~ "lib/old_name.ex @ main"
    assert right.name == "lib/new_name.ex"
    assert text(left.id) == text(right.id)
  end

  test "]F goes to the next changed file in the same two panes" do
    ex("Changes")
    loaded()
    keys("/gone<CR><CR>")
    keys("]F")
    assert length(panes()) == 3
    assert pane().name == "lib/keep.ex"
  end

  test "a base can be named" do
    assert :ok = ex("Changes HEAD")
    loaded()
    assert text(list().id) |> String.split("\n") |> tl() == ["A notes.txt"]
    assert {:error, "Unknown revision: nope"} = ex("Changes nope")
  end

  test "saving refreshes the list", %{dir: dir} do
    ex("Changes HEAD")
    loaded()
    ex("e README.md")
    keys("x")
    ex("w")
    eventually(fn -> text(list().id) =~ "M README.md" end, 5_000)
    _ = dir
  end

  test ":diffoff puts things back" do
    ex("e README.md")
    ex("Changes")
    loaded()
    keys("/keep<CR><CR>")
    ex("diffoff")
    assert [%{name: "lib/keep.ex"}] = panes()
  end

  test "outside a repository it says so", %{dir: dir} do
    other = Path.join(System.tmp_dir!(), "vsc_norepo_#{System.unique_integer([:positive])}")
    File.mkdir_p!(other)
    on_exit(fn -> File.rm_rf!(other) end)
    VimScenic.API.reset(root: other)
    assert {:error, "Not a Git repository"} = ex("Changes")
    _ = dir
  end
end
