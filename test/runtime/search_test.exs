defmodule VimScenic.Runtime.SearchTest do
  use VimScenic.EditorCase

  @moduletag files: %{
               "lib/a.ex" => "def alpha do\n  old_name(1)\nend\n",
               "lib/b.ex" => "old_name(2) + old_name(3)\nnothing here\n",
               "notes.txt" => "Old_Name appears here\n",
               "bin.dat" => <<0, 1, 2, 111, 108, 100, 95, 110, 97, 109, 101>>,
               ".gitignore" => "ignored/\n",
               "ignored/c.ex" => "old_name(4)\n"
             }

  defp results, do: Enum.find(panes(), &(&1.kind == :list))
  defp wait_done, do: eventually(fn -> not (text(results().id) =~ "searching") end, 5_000)

  describe ":grep" do
    test "lists matching lines grouped by file" do
      ex("e lib/a.ex")
      ex("grep old_name")
      wait_done()

      assert text() ==
               Enum.join(
                 [
                   "Find \"old_name\"   3 lines in 3 files",
                   "lib/a.ex (1)",
                   "  2:   old_name(1)",
                   "lib/b.ex (1)",
                   "  1: old_name(2) + old_name(3)",
                   "notes.txt (1)",
                   "  1: Old_Name appears here"
                 ],
                 "\n"
               )
    end

    test "opens below the file and takes focus" do
      ex("e lib/a.ex")
      ex("grep old_name")
      assert [%{name: "lib/a.ex", focused: false}, %{kind: :list, focused: true}] = panes()
    end

    test "Enter jumps to the match in the file pane" do
      ex("e notes.txt")
      ex("grep old_name")
      wait_done()
      keys("4j<CR>")
      assert %{name: "lib/b.ex", cursor: {1, 1}, focused: true} = pane()
    end

    test "]q and [q walk the results from anywhere" do
      ex("e notes.txt")
      ex("grep old_name")
      wait_done()
      keys("<C-w>k")
      keys("]q")
      assert %{name: "lib/a.ex", cursor: {2, 3}} = pane()
      keys("]q")
      assert %{name: "lib/b.ex", cursor: {1, 1}} = pane()
      keys("[q")
      assert %{name: "lib/a.ex"} = pane()
      assert message() =~ "(1 of 3)"
    end

    test "a capital letter makes the search match case" do
      ex("grep Old_Name")
      wait_done()
      assert text() =~ "1 line in 1 file"
    end

    test "-F takes the pattern literally and -w matches whole words" do
      ex("grep -F old_name(2)")
      wait_done()
      assert text() =~ "1 line in 1 file"

      ex("grep -w old")
      wait_done()
      assert text() =~ "no matches"
    end

    test "-g limits the files" do
      ex("grep -g *.txt old_name")
      wait_done()
      assert text() =~ "1 line in 1 file"
    end

    test "ignored and binary files are skipped" do
      ex("grep old_name")
      wait_done()
      refute text() =~ "ignored/c.ex"
      refute text() =~ "bin.dat"
    end

    test "an unsaved buffer is searched as it is" do
      ex("e lib/a.ex")
      keys("ggOold_name(0)<Esc>")
      ex("grep old_name")
      wait_done()
      assert text() =~ "lib/a.ex (2)"
      assert text() =~ "  1: old_name(0)"
      assert text() =~ "  3:   old_name(1)"
    end

    test "a second search replaces the first in the same pane" do
      ex("grep old_name")
      wait_done()
      ex("grep nothing")
      wait_done()
      assert length(panes()) == 2
      assert text() =~ "Find \"nothing\""
    end

    test "an invalid pattern is an error" do
      assert {:error, message} = ex("grep (unclosed")
      assert message =~ "invalid pattern"
    end

    test "dd removes a result from the list" do
      ex("grep old_name")
      wait_done()
      keys("jdd")
      refute text() =~ "lib/a.ex"
    end
  end

  describe ":Replace" do
    test "shows each line before and after" do
      ex("Replace old_name new_name")
      wait_done()

      assert text() =~ "Replace \"old_name\" with \"new_name\"   3 lines in 3 files"
      assert text() =~ "  2 -   old_name(1)\n    +   new_name(1)"
      assert text() =~ "  1 - old_name(2) + old_name(3)\n    + new_name(2) + new_name(3)"
    end

    test "nothing changes until it is applied", %{dir: dir} do
      ex("Replace old_name new_name")
      wait_done()
      assert File.read!(Path.join(dir, "lib/a.ex")) =~ "old_name"
    end

    test "applies what was not dismissed", %{dir: dir} do
      ex("e lib/a.ex")
      ex("Replace -s old_name new_name")
      wait_done()
      # dismiss lib/b.ex as a whole file
      keys("/lib\\/b<CR>dd")
      assert text() =~ "(dismissed)"
      keys("A")

      assert message() =~ "Replaced 1 line in 1 file"
      # the open file changed through its buffer and is not yet saved
      assert text(1) == "def alpha do\n  new_name(1)\nend"
      assert pane(1).dirty
      assert File.read!(Path.join(dir, "lib/a.ex")) =~ "old_name(1)"
      # the dismissed file is untouched
      assert File.read!(Path.join(dir, "lib/b.ex")) == "old_name(2) + old_name(3)\nnothing here\n"
    end

    test "files that are not open are rewritten on disk", %{dir: dir} do
      ex("Replace -s old_name new_name")
      wait_done()
      keys("A")
      assert File.read!(Path.join(dir, "lib/a.ex")) == "def alpha do\n  new_name(1)\nend\n"
      assert File.read!(Path.join(dir, "lib/b.ex")) == "new_name(2) + new_name(3)\nnothing here\n"
      assert File.read!(Path.join(dir, "notes.txt")) == "Old_Name appears here\n"
    end

    test "a replace in an open buffer is one undo step" do
      ex("e lib/b.ex")
      ex("Replace -s old_name new_name")
      wait_done()
      keys("A<C-w>k")
      assert text() == "new_name(2) + new_name(3)\nnothing here"
      keys("u")
      assert text() == "old_name(2) + old_name(3)\nnothing here"
    end

    test "a line that changed after the preview is not rewritten", %{dir: dir} do
      ex("Replace -s old_name new_name")
      wait_done()
      File.write!(Path.join(dir, "lib/a.ex"), "def alpha do\n  old_name(1, :changed)\nend\n")
      keys("A")
      assert message() =~ "Replaced 1 line in 1 file; 1 not applied"
      assert File.read!(Path.join(dir, "lib/a.ex")) =~ "old_name(1, :changed)"
      assert text() =~ "not applied: the line changed"
    end

    test "groups and the whole match can be used" do
      ex("Replace /old_(name)/[&:\\1]/")
      wait_done()
      assert text() =~ "+   [old_name:name](1)"
    end

    test "-F replaces literally" do
      ex(~s[Replace -F "old_name(1)" "f(&)"])
      wait_done()
      assert text() =~ "+   f(&)"
    end

    test "applying twice does nothing the second time" do
      ex("Replace -s old_name new_name")
      wait_done()
      keys("A")
      assert {:error, "Nothing to apply"} = ex("Apply")
    end
  end
end
