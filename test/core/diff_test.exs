defmodule VimScenic.Core.DiffTest do
  use ExUnit.Case, async: true

  alias VimScenic.Core.Diff

  test "identical texts need nothing" do
    assert Diff.align(~w(a b c), ~w(a b c)) == %{
             left: %{fill: %{}, line_bg: %{}},
             right: %{fill: %{}, line_bg: %{}},
             hunks: []
           }
  end

  test "an added line leaves a filler on the left" do
    align = Diff.align(~w(a c), ~w(a b c))
    assert align.right.line_bg == %{1 => :added}
    assert align.left.fill == %{1 => 1}
    assert align.right.fill == %{}
    assert align.hunks == [%{left: 1, right: 1}]
  end

  test "a removed line leaves a filler on the right" do
    align = Diff.align(~w(a b c), ~w(a c))
    assert align.left.line_bg == %{1 => :removed}
    assert align.right.fill == %{1 => 1}
  end

  test "a changed line is paired" do
    align = Diff.align(~w(a b c), ~w(a x c))
    assert align.left.line_bg == %{1 => :changed}
    assert align.right.line_bg == %{1 => :changed}
    assert align.left.fill == %{} and align.right.fill == %{}
  end

  test "an uneven change pairs what it can and fills the rest" do
    align = Diff.align(~w(a b c), ~w(a x y z c))
    assert align.left.line_bg == %{1 => :changed}
    assert align.right.line_bg == %{1 => :changed, 2 => :added, 3 => :added}
    # two fillers on the left before "c"
    assert align.left.fill == %{2 => 2}
  end

  test "both sides have the same number of rows" do
    left = ~w(a b c d e f g)
    right = ~w(a x c e f1 f2 g h)
    align = Diff.align(left, right)
    rows = fn lines, side -> length(lines) + Enum.sum(Map.values(side.fill)) end
    assert rows.(left, align.left) == rows.(right, align.right)
  end

  test "next and previous hunk" do
    align = Diff.align(~w(a b c d e), ~w(a B c d E))
    assert Diff.next_hunk(align, :right, 0, 1) == 1
    assert Diff.next_hunk(align, :right, 1, 1) == 4
    assert Diff.next_hunk(align, :right, 4, 1) == nil
    assert Diff.next_hunk(align, :right, 4, -1) == 1
  end
end
