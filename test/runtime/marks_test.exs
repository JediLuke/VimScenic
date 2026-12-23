defmodule VimScenic.Runtime.MarksTest do
  @moduledoc """
  Marks in the running editor: the marks that name a file and take a jump
  to another buffer, `:marks`, `:mark`, `:k` and `:delmarks`, marks in the
  ranges of commands, the `MarkSet` event, and marks from a script. (Where
  a mark is put and how it moves is tested without an editor in
  `test/core/marks_test.exs`, and against Neovim in
  `test/oracle/marks_test.exs`.)
  """
  use VimScenic.EditorCase

  @moduletag files: %{
               "a.txt" => "one two three\n  four five\nsix\n\nseven eight\nnine\n",
               "b.txt" => "other file\nsecond\n"
             }

  setup do
    ex("e a.txt")
    :ok
  end

  describe "m and the jumps" do
    test "a mark is set where the cursor is; ' goes to its line and ` to the place" do
      keys("wmajj'a")
      assert cursor() == {1, 1}
      keys("jj`a")
      assert cursor() == {1, 5}
      # '' is where the jump came from
      keys("``")
      assert cursor() == {3, 1}
      assert mark("a") == {1, 5}
      assert mark("'") == {1, 5}
    end

    test "a mark that is not set, and a name that is no mark, say so" do
      keys("'q")
      assert message() == "E20: Mark not set"
      keys("`?")
      assert message() == "E78: Unknown mark"
      keys("d'q")
      assert message() == "E20: Mark not set"
      assert text() =~ ~r/^one two three\n/
      assert mode() == :normal
    end

    test "a mark is an operator's motion: ' whole lines, ` up to the mark" do
      keys("jmajjd'a")
      assert text() == "one two three\nseven eight\nnine"
      keys("u")
      keys("ggwmajjwy`a")
      assert register() == "two three\n  four five\nsix"
    end

    test "the sentence marks are said to be missing" do
      keys("'(")
      assert message() == "The marks ( and ) are not in this version"
    end
  end

  describe "a mark that names a file" do
    test "takes a jump from another buffer back to its file" do
      keys("jwmA")
      ex("e b.txt")
      assert pane().name == "b.txt"
      keys("'A")
      assert pane().name == "a.txt"
      assert cursor() == {2, 3}
      ex("e b.txt")
      keys("`A")
      assert {pane().name, cursor()} == {"a.txt", {2, 3}}
    end

    test "is in one buffer at a time" do
      keys("jmA")
      ex("e b.txt")
      keys("jmA")
      ex("e a.txt")
      assert mark("A") == nil
      keys("'A")
      assert {pane().name, cursor()} == {"b.txt", {2, 1}}
    end

    test "moves with the text of its file while another file is being looked at" do
      keys("GmA")
      keys("ggOnew<Esc>")
      ex("w")
      ex("e b.txt")
      keys("'A")
      assert {pane().name, cursor()} == {"a.txt", {7, 1}}
    end

    test "takes no operator to another file: the operator is called off" do
      keys("3GmA")
      ex("e b.txt")
      keys("d'A")
      assert pane().name == "b.txt"
      assert text() == "other file\nsecond"
      assert mode() == :normal
      # in its own file it is a mark like any other
      ex("e a.txt")
      keys("ggd'A")
      assert text() == "\nseven eight\nnine"
    end

    test "is gone to by g' as well, and deleted from wherever it is" do
      keys("jmA")
      ex("e b.txt")
      keys("g'A")
      assert {pane().name, cursor()} == {"a.txt", {2, 3}}
      ex("e b.txt")
      ex("delmarks A")
      ex("e a.txt")
      assert mark("A") == nil
    end

    test "opens its file again when the buffer has been deleted, where the mark was set" do
      keys("jjmA")
      ex("e b.txt")
      ex("bdelete a.txt")

      assert Enum.find(marks(), &(&1.name == "A")) == %{
               name: "A",
               line: 3,
               column: 1,
               text: "a.txt"
             }

      keys("'A")
      assert {pane().name, cursor()} == {"a.txt", {3, 1}}
      assert mark("A") == {3, 1}
    end

    test "is listed with its file's name from another buffer" do
      keys("jmA")
      ex("e b.txt")
      ex("marks A")
      assert message() == "mark line  col file/text\n A      2    0 a.txt"

      assert Enum.find(marks(), &(&1.name == "A")) == %{
               name: "A",
               line: 2,
               column: 1,
               text: "a.txt"
             }
    end
  end

  describe ":marks" do
    test "lists the marks that are set as Vim does, in Vim's order" do
      keys("wmajwmbGmCggjmD")
      ex("marks")

      assert message() ==
               Enum.join(
                 [
                   "mark line  col file/text",
                   " '      6    3 nine",
                   " a      1    4 one two three",
                   " b      2    7 four five",
                   " C      6    3 nine",
                   " D      2    7 four five",
                   " \"      1    0 one two three",
                   " [      1    0 one two three",
                   " ]      6    0 nine"
                 ],
                 "\n"
               )
    end

    test "lists only the marks named, and says when none of them is set" do
      keys("wmajwmb")
      ex("marks a'")

      assert message() ==
               "mark line  col file/text\n '      1    0 one two three\n a      1    4 one two three"

      ex("marks xyz")
      assert message() == "E283: No marks matching \"xyz\""
    end

    test "shows the marks the editor keeps: the changed text, the last change, the Visual area" do
      keys("3Gvj<Esc>ix<Esc>")
      ex("marks [].^<>")

      assert message() ==
               Enum.join(
                 [
                   "mark line  col file/text",
                   " [      4    0 x",
                   " ]      4    1 x",
                   " ^      4    1 x",
                   " .      4    0 x",
                   " <      3    0 six",
                   " >      4    0 x"
                 ],
                 "\n"
               )
    end
  end

  describe ":mark and :k" do
    test "set a mark on the last line of the range, in its first column" do
      keys("wj")
      ex("mark x")
      assert mark("x") == {2, 1}
      ex("2,3mark y")
      assert mark("y") == {3, 1}
      ex("4k z")
      assert mark("z") == {4, 1}
      ex("kw")
      assert mark("w") == {2, 1}
      ex("$mark '")
      keys("``")
      assert cursor() == {6, 1}
    end

    test "take the range's addresses: a line from the cursor, and another mark's line" do
      keys("jma")
      ex(".+2mark x")
      assert mark("x") == {4, 1}
      ex("'a+1mark y")
      assert mark("y") == {3, 1}
      ex("'qmark z")
      assert message() == "E20: Mark not set"
      assert mark("z") == nil
    end

    test "want one name, and a name that can be a mark" do
      ex("mark")
      assert message() == "E471: Argument required"
      ex("mark xy")
      assert message() == "E488: Trailing characters: xy"
      ex("mark ?")
      assert message() == "E191: Argument must be a letter or forward/backward quote"
    end
  end

  describe ":delmarks" do
    setup do
      keys("mamAjmbjmcjmd")
      :ok
    end

    test "deletes the marks named, and those from one name to another" do
      ex("delmarks a c-d")
      assert Enum.map(marks(), & &1.name) -- ["'", "\"", "[", "]"] == ["b", "A"]
      ex("delmarks A")
      assert mark("A") == nil
      keys("'A")
      assert message() == "E20: Mark not set"
    end

    test "with ! deletes a to z and nothing else" do
      ex("delmarks!")
      assert Enum.map(marks(), & &1.name) -- ["'", "\"", "[", "]"] == ["A"]
    end

    test "deletes the marks the editor keeps, but not ''" do
      keys("vj<Esc>ix<Esc>")
      ex("delmarks \"[]<>.^")
      assert Enum.map(marks(), & &1.name) -- ~w(a b c d A) == ["'"]
    end

    test "takes digits and capitals in ranges of their own kind" do
      ex("mark 1")
      ex("mark 2")
      ex("delmarks 1-2 A-C")
      assert Enum.map(marks(), & &1.name) -- ["'", "\"", "[", "]"] == ~w(a b c d)
      ex("delmarks a-?")
      assert message() == "E475: Invalid argument: a-?"
    end

    test "says what is wrong with its argument" do
      ex("delmarks")
      assert message() == "E471: Argument required"
      ex("delmarks! a")
      assert message() == "E474: Invalid argument"
      ex("delmarks d-a")
      assert message() == "E475: Invalid argument: d-a"
      ex("delmarks a-D")
      assert message() == "E475: Invalid argument: a-D"
      # what came before the name that is no mark is deleted all the same
      ex("delmarks a b, c")
      assert message() == "E475: Invalid argument: , c"
      assert mark("a") == nil and mark("b") == nil
      assert mark("c") == {3, 1}
    end
  end

  describe "marks in the range of a command" do
    test ":'a,'b names the lines of two marks" do
      keys("jmajjmb")
      ex("'a,'bs/^/> /")
      assert text() == "one two three\n>   four five\n> six\n> \nseven eight\nnine"
      keys("gg")
      ex("'b")
      assert cursor() == {4, 1}
    end

    test "a mark that is not set is an error, and nothing is done" do
      ex("'q,'rs/o/0/")
      assert message() == "E20: Mark not set"
      assert text() =~ ~r/^one two three/
    end

    test ":'<,'> is the lines of the last Visual area, which belongs to the buffer" do
      keys("jVj<Esc>gg")
      ex("'<,'>s/$/!/")
      assert text() == "one two three\n  four five!\nsix!\n\nseven eight\nnine"
    end
  end

  describe "the MarkSet event" do
    test "tells of a mark set by m, by :mark and from a script, with its name and place" do
      me = self()
      {:ok, _} = autocmd("MarkSet", [], fn event -> send(me, {:set, event.match, event.data}) end)

      keys("jwma")
      assert_receive {:set, "a", %{name: "a", line: 2, col: 2}}
      ex("3mark B")
      assert_receive {:set, "B", %{name: "B", line: 3, col: 0}}
      assert :ok = set_mark("c", {4, 1})
      assert_receive {:set, "c", %{name: "c", line: 4, col: 0}}

      # not of the marks the editor sets itself, nor of m' and m[
      keys("m'm[Gx")
      refute_receive {:set, _, _}, 50
    end

    test "tells of a mark deleted, with line and column 0" do
      me = self()
      keys("mamB")
      {:ok, _} = autocmd("MarkSet", [], fn event -> send(me, {:set, event.data}) end)
      ex("delmarks aB")
      assert_receive {:set, %{name: "a", line: 0, col: 0}}
      assert_receive {:set, %{name: "B", line: 0, col: 0}}
    end
  end

  describe "marks from a script" do
    test "are read with their lines and columns counted from 1, as the cursor is" do
      keys("jwma")
      assert mark("a") == {2, 3}
      assert mark("`") == {1, 1}
      assert mark("q") == nil

      assert %{name: "a", line: 2, column: 3, text: "  four five"} in marks()
    end

    test "are set at the cursor or at a place, and deleted by name" do
      assert :ok = set_mark("a")
      assert :ok = set_mark("B", {3, 2})
      assert {mark("a"), mark("B")} == {{1, 1}, {3, 2}}
      keys("G'B")
      assert cursor() == {3, 1}
      assert {:error, "E474: Invalid argument: ."} = set_mark(".")

      assert :ok = delete_marks(["a", "B", "'"])
      assert {mark("a"), mark("B")} == {nil, nil}
      # '' cannot be deleted
      assert mark("'") != nil
    end

    test "a column past the end of the line is read as its last character" do
      keys("$ma0D")
      assert mark("a") == {1, 1}
      ex("marks a")
      assert message() == "mark line  col file/text\n a      1    0 "
    end
  end
end
