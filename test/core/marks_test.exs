defmodule VimScenic.Core.MarksTest do
  @moduledoc """
  How marks move when lines do, with no editor behind them, and the
  buffer's own marks in the places the oracle cannot reach: two views of
  one buffer, a view that leaves, a text that is read again. (That the
  rules are Neovim's is `test/oracle/marks_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Buffer, Marks}

  @marks %{"a" => {2, 3}, "A" => {2, 1}, "'" => {2, 0}, "." => {2, 5}, "<" => {2, 2}, "[" => {2, 0}}

  describe "lines put in and taken out" do
    test "lines added at or above a mark move it down; below it they do not" do
      assert Marks.added(@marks, 2, 3)["a"] == {5, 3}
      assert Marks.added(@marks, 0, 1)["A"] == {3, 1}
      assert Marks.added(@marks, 3, 4) == @marks
    end

    test "lines deleted above a mark move it up" do
      assert Marks.deleted(@marks, 0, 1)["a"] == {0, 3}
    end

    test "a deleted line takes a to z, ', . with it and leaves A to Z and the Visual area on its place" do
      marks = Marks.deleted(@marks, 1, 3)
      refute is_map_key(marks, "a")
      refute is_map_key(marks, "'")
      refute is_map_key(marks, ".")
      assert marks["A"] == {1, 1}
      assert marks["<"] == {1, 2}
    end

    test "'[ and '] are moved by nothing" do
      assert Marks.deleted(@marks, 0, 5)["["] == {2, 0}
      assert Marks.added(@marks, 0, 5)["["] == {2, 0}
      assert Marks.joined(@marks, 2, -1, 9)["["] == {2, 0}
    end

    test "'\" stays at the top of the buffer until it has been anywhere else" do
      marks = %{"\"" => {0, 0}}
      assert Marks.added(marks, 0, 3) == marks
      assert Marks.deleted(marks, 0, 0) == marks
      assert Marks.added(%{"\"" => {1, 0}}, 0, 3) == %{"\"" => {4, 0}}
    end

    test "a block that is as long as it was moves nothing" do
      assert Marks.replaced(@marks, 0, 4, 4) == @marks
    end

    test "what is not a mark's name is left alone" do
      assert Marks.deleted(%{:type => :line, "a" => {0, 0}}, 0, 0) == %{type: :line}
    end
  end

  describe "a line joined to the one before" do
    test "takes its marks there, along by the width of what is before them" do
      assert Marks.joined(%{"a" => {2, 3}, "b" => {1, 0}}, 2, -1, 10) == %{
               "a" => {1, 13},
               "b" => {1, 0}
             }
    end

    test "a mark in the white space the line lost stands where its text begins" do
      # the line lost four spaces and was given one: three more went than came
      assert Marks.joined(%{"a" => {2, 1}}, 2, -1, 7, 3) == %{"a" => {1, 10}}
      assert Marks.joined(%{"a" => {2, 5}}, 2, -1, 7, 3) == %{"a" => {1, 12}}
    end

    test "'\" does not go along" do
      assert Marks.joined(%{"\"" => {2, 1}}, 2, -1, 7) == %{"\"" => {2, 1}}
    end
  end

  describe "what an edit does, by its shape" do
    defp edit(from, to, text, more \\ %{}), do: Map.merge(%{from: from, to: to, text: text}, more)

    test "typing in a line moves nothing, not even the marks after it" do
      assert Marks.edited(@marks, edit({2, 0}, {2, 0}, "typed")) == @marks
      assert Marks.edited(@marks, edit({2, 0}, {2, 4}, "")) == @marks
    end

    test "a line break typed moves the lines below, and leaves the marks of its own line" do
      marks = Marks.edited(%{"a" => {2, 9}, "b" => {3, 0}}, edit({2, 4}, {2, 4}, "\n"))
      assert marks == %{"a" => {2, 9}, "b" => {4, 0}}
    end

    test "whole lines deleted take their marks" do
      marks = %{"a" => {1, 0}, "b" => {2, 0}, "c" => {3, 0}}
      assert Marks.edited(marks, edit({1, 0}, {3, 0}, "", %{whole: :before})) == %{"c" => {1, 0}}
      # the last lines of a text go from the end of the line before them
      assert Marks.edited(marks, edit({1, 5}, {3, 4}, "", %{whole: :after})) == %{"a" => {1, 0}}
    end

    test "whole lines put move the marks from there on" do
      marks = %{"a" => {1, 0}, "b" => {2, 0}}

      assert Marks.edited(marks, edit({1, 0}, {1, 0}, "x\ny\n", %{whole: :before})) == %{
               "a" => {3, 0},
               "b" => {4, 0}
             }

      assert Marks.edited(marks, edit({1, 4}, {1, 4}, "\nx", %{whole: :after})) == %{
               "a" => {1, 0},
               "b" => {3, 0}
             }
    end

    test "a delete across lines takes the lines between and joins the last to the first" do
      marks = %{"a" => {1, 2}, "b" => {2, 0}, "c" => {3, 6}, "d" => {4, 1}}

      assert Marks.edited(marks, edit({1, 4}, {3, 2}, "")) == %{
               "a" => {1, 2},
               "c" => {1, 10},
               "d" => {2, 1}
             }
    end

    test "a change of whole lines keeps the marks of its first line" do
      marks = %{"a" => {1, 2}, "b" => {2, 0}, "c" => {3, 0}}

      assert Marks.edited(marks, edit({1, 0}, {2, 5}, "  ", %{lines: true})) == %{
               "a" => {1, 2},
               "c" => {2, 0}
             }
    end

    test "lines changed where they stand move nothing" do
      marks = %{"a" => {1, 2}, "b" => {2, 0}}
      assert Marks.edited(marks, edit({1, 0}, {2, 3}, "ONE\nTWO")) == marks
    end
  end

  describe "the block of lines an edit is to undo" do
    test "is the lines the edit reaches into, or the whole lines it takes or puts" do
      assert Marks.block(edit({2, 1}, {2, 4}, "x")) == {2, 1, 1}
      assert Marks.block(edit({2, 1}, {4, 0}, "")) == {2, 3, 1}
      assert Marks.block(edit({2, 0}, {4, 0}, "", %{whole: :before})) == {2, 2, 0}
      assert Marks.block(edit({1, 3}, {3, 3}, "", %{whole: :after})) == {2, 2, 0}
      assert Marks.block(edit({0, 0}, {2, 3}, "", %{whole: :all})) == {0, 3, 0}
      assert Marks.block(edit({2, 0}, {4, 3}, "", %{lines: true})) == {3, 2, 0}
    end
  end

  describe "where the mark . goes for an edit" do
    test "in a line, where the edit begins; lines taken or put, the first of them" do
      assert Marks.changed_at(edit({2, 4}, {2, 6}, "")) == {2, 4}
      assert Marks.changed_at(edit({2, 0}, {4, 0}, "", %{whole: :before})) == {2, 0}
      assert Marks.changed_at(edit({1, 3}, {3, 3}, "", %{whole: :after})) == {2, 0}
      assert Marks.changed_at(edit({2, 4}, {3, 1}, "")) == {3, 0}
      assert Marks.changed_at(edit({2, 0}, {3, 3}, "ONE\nTWO")) == {2, 0}
    end
  end

  describe "the next mark a to z" do
    @lower %{"a" => {0, 4}, "b" => {2, 2}, "c" => {2, 2}, "A" => {1, 0}}

    test "is the nearest after the cursor, or before it" do
      assert Marks.next(@lower, {0, 4}, :forward, false) == {2, 2}
      assert Marks.next(@lower, {0, 0}, :forward, false) == {0, 4}
      assert Marks.next(@lower, {2, 2}, :backward, false) == {0, 4}
      assert Marks.next(@lower, {2, 2}, :forward, false) == nil
      assert Marks.next(@lower, {0, 4}, :backward, false) == nil
    end

    test "for a line-wise jump is on another line" do
      assert Marks.next(@lower, {0, 0}, :forward, true) == {2, 2}
      assert Marks.next(@lower, {2, 9}, :backward, true) == {0, 4}
    end
  end

  describe "reading marks" do
    test "the Visual area is its earlier end and its later, and whole lines for a selection of lines" do
      assert Marks.visual(%{"<" => {2, 3}, ">" => {0, 1}, :type => :char}) == %{
               "<" => {0, 1},
               ">" => {2, 3}
             }

      assert Marks.visual(%{"<" => {2, 3}, ">" => {0, 1}, :type => :line}) == %{
               "<" => {0, 0},
               ">" => {2, Marks.maxcol()}
             }

      assert Marks.visual(%{"<" => {2, 3}}) == %{"<" => {2, 3}, ">" => {2, 3}}
      assert Marks.visual(%{}) == %{}
    end

    test "a column past the end of the line is shown as the last character" do
      assert Marks.shown(3, 10) == 3
      assert Marks.shown(10, 10) == 10
      assert Marks.shown(11, 10) == 9
      assert Marks.shown(Marks.maxcol(), 10) == 9
      assert Marks.shown(4, 0) == 0
    end

    test "which names are marks" do
      for name <- ~w(a z A Z 0 9 ' ` [ ] < > . ^ " { } \( \)), do: assert(Marks.name?(name), name)
      for name <- ~w(? ! - ab), do: refute(Marks.name?(name), name)
      assert Marks.file?("A") and Marks.file?("0")
      refute Marks.file?("a") or Marks.file?(nil)
      assert hd(Marks.listed()) == "'" and List.last(Marks.listed()) == ">"
      assert length(Marks.lower()) == 26 and length(Marks.file()) == 36
    end
  end

  describe "the buffer's marks" do
    defp buffer(text, opts \\ []) do
      text |> VimScenic.House.buffer(opts) |> Buffer.attach(:v, rows: 10, cols: 40)
    end

    defp run(buf, view \\ :v, cmds) do
      Enum.reduce(List.wrap(cmds), buf, fn cmd, buf -> elem(Buffer.apply(buf, view, cmd), 0) end)
    end

    test "a text that was read has '[ and '] on its first and last line; a new one has not" do
      assert Buffer.marks(buffer("one\ntwo\nthree"), :v) == %{
               "'" => {0, 0},
               "\"" => {0, 0},
               "[" => {0, 0},
               "]" => {2, 0}
             }

      new = Buffer.attach(Buffer.new(), :v, rows: 5, cols: 20)
      assert Buffer.marks(new, :v) == %{"'" => {0, 0}, "\"" => {0, 0}}
    end

    test "the marks a to z and the changed text are the buffer's; '' is each view's own" do
      buf = buffer("one\ntwo\nthree") |> Buffer.attach(:w, from: :v)
      buf = run(buf, :v, [{:move, :file_end, nil}, {:set_mark, "a"}])
      buf = run(buf, :w, [{:move, :down, nil}, {:move, :file_start, nil}])

      assert Buffer.marks(buf, :v)["a"] == {2, 0}
      assert Buffer.marks(buf, :w)["a"] == {2, 0}
      assert Buffer.marks(buf, :v)["'"] == {0, 0}
      assert Buffer.marks(buf, :w)["'"] == {1, 0}
    end

    test "a view made from another starts with its ''" do
      buf = buffer("one\ntwo\nthree") |> run([{:move, :file_end, nil}, {:move, :file_start, nil}])
      buf = Buffer.attach(buf, :w, from: :v)
      assert Buffer.marks(buf, :w)["'"] == {2, 0}
    end

    test "where the cursor was when a view left is the mark \"" do
      buf = buffer("one\ntwo\nthree") |> run([{:move, :file_end, nil}, {:move, :right, nil}])
      buf = Buffer.detach(buf, :v) |> Buffer.attach(:w, rows: 5, cols: 20)
      assert Buffer.marks(buf, :w)["\""] == {2, 1}
      {_, receipt} = Buffer.apply(buf, :w, {:move, {:mark, "\"", :exact}, nil})
      assert receipt.error == nil
    end

    test "a text read again has '[ and '] on its new first and last line" do
      buf = buffer("one\ntwo") |> run({:set_mark, "a"})
      buf = Buffer.reset(buf, VimScenic.Core.Text.new(["a", "b", "c", "d"]))
      assert Buffer.marks(buf, :v)["]"] == {3, 0}
      assert Buffer.marks(buf, :v)["a"] == {0, 0}
    end

    test "a mark below the last line cannot be jumped to" do
      buf = buffer("one\ntwo") |> run({:set_mark, "a", {7, 0}})
      {same, receipt} = Buffer.apply(buf, :v, {:move, {:mark, "a", :line}, nil})
      assert receipt.error == "E19: Mark has invalid line number"
      assert same.views[:v].cursor == {0, 0}
    end

    test "marks are deleted by name" do
      buf = buffer("one\ntwo") |> run([{:set_mark, "a"}, {:set_mark, "B"}, {:delete_marks, ["a"]}])
      assert Map.keys(Buffer.marks(buf, :v)) -- ["'", "\"", "[", "]"] == ["B"]

      assert Buffer.delete_marks(buf, ["B", "["]) |> Buffer.marks(:v) |> Map.keys() == [
               "\"",
               "'",
               "]"
             ]
    end

    test "a view that is not there has no '' of its own" do
      assert Buffer.marks(buffer("one"), :nobody) == %{"\"" => {0, 0}, "[" => {0, 0}, "]" => {0, 0}}
    end

    test "a name m cannot set fails, and sets nothing" do
      {buf, receipt} = Buffer.apply(buffer("one"), :v, {:set_mark, "."})
      assert receipt.error == ""
      refute is_map_key(Buffer.marks(buf, :v), ".")
    end
  end
end
