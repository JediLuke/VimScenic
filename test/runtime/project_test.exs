defmodule VimScenic.Runtime.ProjectTest do
  @moduledoc """
  Finding and replacing across a project, seen from the edges: how the
  arguments are read, what happens to a replacement that cannot be made, and
  the keys of the results list.
  """
  use VimScenic.EditorCase

  @moduletag files: %{
               "lib/a.ex" => "def alpha do\n  old_name(1)\nend\n",
               "lib/b.ex" => "old_name(2) + old_name(3)\nnothing here\n",
               "lib/deep/c.ex" => "old_name(9)\n",
               "notes.txt" => "a.b and a/b and [x] and \\d+ 42\n"
             }

  defp results, do: Enum.find(panes(), &(&1.kind == :list))
  defp shown, do: text(results().id)
  defp wait_done, do: eventually(fn -> results() != nil and not (shown() =~ "searching") end, 5_000)

  defp find(arg) do
    assert :ok = ex("grep " <> arg)
    wait_done()
    shown()
  end

  defp plan(arg) do
    assert :ok = ex("Replace " <> arg)
    wait_done()
    shown()
  end

  describe "the arguments of :grep" do
    test "a glob with no slash names files in any directory" do
      listing = find("-g *.ex old_name")
      assert listing =~ ~s|Find "old_name"   3 lines in 3 files|
      assert listing =~ "lib/deep/c.ex (1)"
      refute listing =~ "notes.txt"
    end

    test "a glob with a slash is a path from the project directory" do
      listing = find("-g lib/*.ex old_name")
      assert listing =~ "2 lines in 2 files"
      refute listing =~ "deep"
    end

    test "flags with nothing to look for are a usage error" do
      assert {:error, "Usage: grep" <> _} = ex("grep -g *.txt")
      assert {:error, "Usage: grep" <> _} = ex("grep")
      assert results() == nil
    end

    test "the rest of the line is the pattern, spaces and quotes included" do
      assert find("and a/b and") =~ ~s|Find "and a/b and"   1 line in 1 file|
      assert find(~s|"a.b"|) =~ "no matches"
    end

    test "-i ignores case and -s insists on it" do
      assert find("-i OLD_NAME") =~ "3 lines in 3 files"
      assert find("-s OLD_NAME") =~ "no matches"
      # with neither, a capital in the pattern makes it exact
      assert find("Old_name") =~ "no matches"
    end

    test "-w matches whole words only" do
      assert find("-w a") =~ "1 line in 1 file"
      assert find("-w old") =~ "no matches"
      assert find("old") =~ "3 lines in 3 files"
    end

    test "-F takes the pattern as plain text" do
      assert find("-F [x]") =~ "1 line in 1 file"
      assert find(~S(-F \d+)) =~ "1 line in 1 file"
      assert {:error, "invalid pattern: " <> _} = ex("grep [x")
    end
  end

  describe "the arguments of :Replace" do
    test "two words are a pattern and what to put in its place" do
      listing = plan("a.b X")
      # a.b is a pattern: the dot matches the slash too
      assert listing =~ "    + X and X and [x]"
    end

    test "-F makes both sides plain text" do
      assert plan("-F a.b X") =~ "    + X and a/b and [x]"
      assert plan(~S(-F 42 \1&)) =~ ~S(    + a.b and a/b and [x] and \d+ \1&)
    end

    test "a backslash in the pattern reaches the pattern, and groups can be used" do
      assert plan(~S(\d+ N)) =~ "    +   old_name(N)"
      assert plan(~S[(\w+)_name \1_id]) =~ "    +   old_id(1)"
    end

    test "slashes delimit a pattern and a replacement that hold spaces or slashes" do
      assert plan(~S(/a\/b and/a-b or/)) =~ "    + a.b and a-b or [x]"
    end

    test "slashes that do not make the whole form are part of the pattern" do
      assert plan("/zzz/yyy") =~ ~s|Replace "/zzz/yyy" with ""   no matches|
      assert plan("a/b a-b") =~ "    + a.b and a-b and [x]"
    end

    test "quotes group words" do
      assert plan(~s|"a.b and" both|) =~ "    + both both [x]"
    end

    test "a pattern alone takes the matches out" do
      listing = plan("old_name")
      assert listing =~ ~s|Replace "old_name" with ""|
      assert listing =~ "    +   (1)"
    end

    test "a pattern that starts with punctuation is still a pattern" do
      assert plan(~S(\[x\] y)) =~ "    + a.b and a/b and y and"
      assert plan(".b Q") =~ "    + aQ and aQ and"
    end

    test "three words, or nothing, are a usage error" do
      assert {:error, "Usage: replace" <> _} = ex("Replace a b c")
      assert {:error, "Usage: replace" <> _} = ex("Replace")
      assert {:error, "Usage: replace" <> _} = ex("Replace -g *.ex")
    end

    test "-g limits where it looks" do
      listing = plan("-g *.txt and AND")
      assert listing =~ "1 line in 1 file"
      assert plan("-g deep/*.ex old_name n") =~ "no matches"
      assert plan("-g lib/deep/*.ex old_name n") =~ "1 line in 1 file"
    end
  end

  describe "replacements that cannot be made" do
    setup do
      plan("old_name new")
      :ok
    end

    test "a line that changed since the preview is left alone and marked", %{dir: dir} do
      File.write!(Path.join(dir, "lib/b.ex"), "different now\n")
      keys("A")
      assert message() == "Replaced 2 lines in 2 files; 1 not applied (see the results)"
      assert shown() =~ "+ new(2) + new(3)    not applied: the line changed"
      assert shown() =~ "replaced 2 lines, 1 not applied"
      assert File.read!(Path.join(dir, "lib/b.ex")) == "different now\n"
      assert File.read!(Path.join(dir, "lib/a.ex")) == "def alpha do\n  new(1)\nend\n"
    end

    test "a file that has gone is reported", %{dir: dir} do
      File.rm!(Path.join(dir, "lib/b.ex"))
      keys("A")
      assert shown() =~ "+ new(2) + new(3)    failed: no such file or directory"
      refute File.exists?(Path.join(dir, "lib/b.ex"))
    end

    test "a file that is no longer text is not touched", %{dir: dir} do
      File.write!(Path.join(dir, "lib/b.ex"), <<255, 254, 0>>)
      keys("A")
      assert shown() =~ "failed: not a text file"
      assert File.read!(Path.join(dir, "lib/b.ex")) == <<255, 254, 0>>
    end

    test "a file that cannot be written is reported, and the rest still go through", %{dir: dir} do
      File.chmod!(Path.join(dir, "lib/deep"), 0o500)
      on_exit(fn -> File.chmod(Path.join(dir, "lib/deep"), 0o700) end)
      keys("A")
      assert message() == "Replaced 2 lines in 2 files; 1 not applied (see the results)"
      assert shown() =~ "+ new(9)    failed: permission denied"
      assert File.read!(Path.join(dir, "lib/deep/c.ex")) == "old_name(9)\n"
      assert File.read!(Path.join(dir, "lib/a.ex")) =~ "new(1)"
    end

    test "an open buffer whose line changed is skipped too", %{dir: dir} do
      keys("<C-w>k")
      ex("e lib/a.ex")
      keys("jIx<Esc>")
      keys("<C-w>j")
      keys("A")
      assert message() == "Replaced 2 lines in 2 files; 1 not applied (see the results)"
      assert text(1) == "def alpha do\n  xold_name(1)\nend"
      assert File.read!(Path.join(dir, "lib/a.ex")) =~ "old_name(1)"
    end

    test "applying a second time does nothing" do
      keys("A")
      assert message() == "Replaced 3 lines in 3 files"
      assert ex("Apply") == {:error, "Nothing to apply"}
    end

    test "U brings back everything that was dismissed" do
      keys("jdd")
      assert shown() =~ "(dismissed)"
      keys("U")
      refute shown() =~ "(dismissed)"
      keys("A")
      assert message() == "Replaced 3 lines in 3 files"
    end

    test "after applying, lines can no longer be dismissed or restored" do
      keys("A")
      before = shown()
      keys("jddU")
      assert shown() == before
    end
  end

  describe "the results list" do
    test "R runs the search again", %{dir: dir} do
      assert find("old_name") =~ "3 lines in 3 files"
      File.write!(Path.join(dir, "new.txt"), "old_name once more\n")
      keys("R")
      eventually(fn -> shown() =~ "4 lines in 4 files" end, 5_000)
    end

    test "Enter on a file's heading goes to its first hit" do
      find("old_name")
      keys("/lib\\/b<CR><CR>")
      assert %{name: "lib/b.ex", cursor: {1, 1}} = pane()
    end

    test "Enter on a heading whose hits were all dismissed does nothing" do
      plan("old_name new")
      keys("/lib\\/b<CR>dd<CR>")
      assert pane().kind == :list
      assert shown() =~ "(dismissed)"
    end

    test "Enter on the summary line does nothing" do
      find("old_name")
      keys("gg<CR>")
      assert pane().kind == :list
    end

    test ":cn and :cp step through the hits and wrap round" do
      find("old_name")
      assert :ok = ex("cn")
      assert message() == "(1 of 3) lib/a.ex"
      assert :ok = ex("cp")
      assert message() == "(3 of 3) lib/deep/c.ex"
      assert :ok = ex("cn")
      assert message() == "(1 of 3) lib/a.ex"
    end

    test ":copen brings the list back after it was closed, and focuses it when it is open" do
      ex("e lib/a.ex")
      find("old_name")
      keys("q")
      assert results() == nil
      assert :ok = ex("copen")
      assert results().focused
      keys("<C-w>k")
      refute results().focused
      assert :ok = ex("copen")
      assert results().focused
    end

    test "a search with no hits says so, and stepping through it is an error" do
      assert find("zzzzzz") =~ ~s|Find "zzzzzz"   no matches|
      keys("]q")
      assert message() == "No search results"
    end

    @tag size: {40, 4}
    test "in a window too small to split, the results take the pane" do
      ex("e lib/a.ex")
      assert :ok = ex("grep old_name")
      wait_done()
      assert [%{kind: :list}] = panes()
      keys("jj<CR>")
      assert pane().name == "lib/a.ex"
    end
  end

  describe "a search that is still running" do
    test "is stopped when its results are closed" do
      jobs = fn -> Task.Supervisor.children(VimScenic.Jobs) end
      before = jobs.()
      assert :ok = ex("grep old_name")
      keys("q")
      # nothing started for that list is left running
      eventually(fn -> jobs.() -- before == [] end)
      assert results() == nil
    end

    test "is stopped when another search replaces it" do
      jobs = fn -> Task.Supervisor.children(VimScenic.Jobs) end
      before = jobs.()
      for _ <- 1..5, do: ex("grep old_name")
      wait_done()
      eventually(fn -> jobs.() -- before == [] end)
      assert shown() =~ "3 lines in 3 files"
    end
  end
end
