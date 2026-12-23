defmodule VimScenic.Runtime.JumpsTest do
  @moduledoc """
  The jump list and the change list in the running editor: a jump list
  that goes with its window from buffer to buffer, `:jumps`, `:clearjumps`
  and `:changes`, and the lists from a script. (How the lists are kept is
  tested without an editor in `test/core/jumps_test.exs`, and against
  Neovim in `test/oracle/jumps_test.exs`.)
  """
  use VimScenic.EditorCase

  @moduletag files: %{
               "a.txt" => "one two three\n  four five\nsix\n\nseven eight\nnine\n",
               "b.txt" => "other file\nsecond\nthird\n"
             }

  setup do
    ex("e a.txt")
    :ok
  end

  describe "CTRL-O and CTRL-I" do
    test "go back through the places jumps were made from, and forward again" do
      keys("3G5GG")
      keys("<C-o>")
      assert cursor() == {5, 1}
      keys("<C-o><C-o>")
      assert cursor() == {1, 1}
      keys("<C-i>")
      assert cursor() == {3, 1}
      keys("2<Tab>")
      assert cursor() == {6, 1}
      # past either end nothing moves
      keys("<C-i>")
      assert cursor() == {6, 1}
      keys("9<C-o>")
      assert cursor() == {6, 1}
    end

    test "do nothing in Visual mode, and call an operator off" do
      keys("3GGv<C-o>")
      assert {mode(), cursor()} == {:visual, {6, 1}}
      keys("<Esc>d<C-o>")
      assert {mode(), text()} == {:normal, "one two three\n  four five\nsix\n\nseven eight\nnine"}
    end
  end

  describe "a jump list goes with its window" do
    test "to another file is a jump, and CTRL-O comes back to the file and the place" do
      keys("3Gw")
      ex("e b.txt")
      keys("G")
      keys("<C-o>")
      assert {pane().name, cursor()} == {"b.txt", {1, 1}}
      keys("<C-o>")
      assert {pane().name, cursor()} == {"a.txt", {4, 1}}
      keys("<C-o>")
      assert {pane().name, cursor()} == {"a.txt", {1, 1}}
      keys("3<C-i>")
      assert {pane().name, cursor()} == {"b.txt", {3, 1}}
    end

    test "the places in a buffer that is deleted go with it" do
      keys("3G")
      ex("e b.txt")
      keys("G")
      ex("enew")
      ex("bdelete b.txt")
      {places, at} = jumplist()
      assert {Enum.map(places, &{&1.text, &1.line}), at} == {[{"a.txt", 1}, {"a.txt", 3}], 2}
      keys("<C-o>")
      assert {pane().name, cursor()} == {"a.txt", {3, 1}}
    end

    test "without clean in 'jumpoptions' they stay, and are stepped over" do
      assert :ok = set_option("jumpoptions", "")
      keys("3G")
      ex("e b.txt")
      keys("G")
      ex("enew")
      ex("bdelete b.txt")
      {places, at} = jumplist()
      assert {length(places), at} == {4, 4}
      keys("<C-o>")
      assert {pane().name, cursor()} == {"a.txt", {3, 1}}
    end

    test "a window split from another has its jump list" do
      keys("3G5G")
      ex("split")
      keys("<C-o>")
      assert cursor() == {3, 1}
      keys("<C-o>")
      assert cursor() == {1, 1}
    end
  end

  describe ":jumps and :clearjumps" do
    test ":jumps lists the places, and marks the one the window is at" do
      ex("jumps")
      assert message() == " jump line  col file/text\n>"
      keys("3G5Gwgg")
      ex("jumps")

      assert message() ==
               Enum.join(
                 [
                   " jump line  col file/text",
                   "   3     1    0 one two three",
                   "   2     3    0 six",
                   "   1     5    6 seven eight",
                   ">"
                 ],
                 "\n"
               )

      keys("<C-o><C-o>")
      ex("jumps")

      assert message() ==
               Enum.join(
                 [
                   " jump line  col file/text",
                   ">  0     3    0 six",
                   "   1     5    6 seven eight",
                   "   2     1    6 one two three"
                 ],
                 "\n"
               )
    end

    test ":jumps names the file of a place in another buffer" do
      keys("3G")
      ex("e b.txt")
      ex("jumps")

      assert message() ==
               " jump line  col file/text\n   2     1    0 a.txt\n   1     3    0 a.txt\n>"
    end

    test "the file was gone to from the editor's first buffer, which was a jump" do
      keys("jj<C-o>")
      assert cursor() == {1, 1}
    end

    test ":jumps drops for good a place on the line the cursor is on" do
      ex("jumps")
      keys("jj<C-o>")
      assert cursor() == {3, 1}
    end

    test ":jumps names a buffer that has no file as the status line does" do
      ex("enew")
      ex("split")
      ex("e b.txt")
      ex("jumps")
      assert message() =~ ~r/^   1     1    0 \[No Name\]$/m
    end

    test ":clearjumps empties the list" do
      keys("3G5G")
      ex("clearjumps")
      ex("jumps")
      assert message() == " jump line  col file/text\n>"
      keys("<C-o>")
      assert cursor() == {5, 1}
    end
  end

  describe "the change list" do
    test "g; and g, go back and forward through the places changes were made" do
      keys("xGxggjx")
      keys("g;")
      assert cursor() == {2, 1}
      keys("g;")
      assert cursor() == {6, 1}
      keys("g;g;")
      assert cursor() == {1, 1}
      assert message() == "E662: At start of changelist"
      keys("2g,")
      assert cursor() == {2, 1}
      keys("g,")
      assert message() == "E663: At end of changelist"
    end

    test "with no changes says so" do
      keys("g;")
      assert message() == "E664: Changelist is empty"
    end

    test ":changes lists the places, and where the window is among them" do
      ex("changes")
      assert message() == "change line  col text\n>"
      keys("xGx")
      ex("changes")

      assert message() ==
               "change line  col text\n    2     1    0 ne two three\n    1     6    0 ine\n>"

      keys("g;g;")
      ex("changes")

      assert message() ==
               "change line  col text\n>   0     1    0 ne two three\n    1     6    0 ine"
    end

    test "gi inserts where Insert mode was last left" do
      keys("wix<Esc>Ggiy<Esc>")
      assert text() =~ ~r/^one xytwo three\n/
      assert cursor() == {1, 6}
    end
  end

  describe "'jumpoptions'" do
    test "with stack, a jump made after going back drops the places that lay ahead" do
      assert :ok = set_option("jumpoptions", "stack")
      keys("3G5GG<C-o><C-o>")
      assert cursor() == {3, 1}
      keys("2G")
      {places, at} = jumplist()
      assert {Enum.map(places, & &1.line), at} == {[1, 3], 2}

      assert {:error, "E474: Invalid argument" <> _} = set_option("jumpoptions", "pile")
    end
  end

  describe "the lists from a script" do
    test "jumplist/0 and changelist/0 give the places and where the window is" do
      assert jumplist() == {[], 0}
      assert changelist() == {[], 0}
      keys("3Gx5G")

      assert jumplist() ==
               {[%{line: 1, column: 1, text: "one two three"}, %{line: 3, column: 1, text: "ix"}],
                2}

      assert changelist() == {[%{line: 3, column: 1, text: "ix"}], 1}
    end
  end
end
