defmodule VimScenic.Runtime.PanesTest do
  use VimScenic.EditorCase

  @moduletag files: %{"a.txt" => "one two\nthree\nfour\n", "b.txt" => "bee\n"}

  test ":vs shows the same buffer with an independent cursor" do
    ex("e a.txt")
    keys("j")
    ex("vs")
    assert [%{id: 1, cursor: {2, 1}}, %{id: 2, cursor: {2, 1}, focused: true}] = panes()

    keys("gg")
    assert pane(2).cursor == {1, 1}
    assert pane(1).cursor == {2, 1}
  end

  test "an edit in one pane moves the other pane's cursor with its text" do
    ex("e a.txt")
    keys("j")
    ex("vs")
    # pane 1's cursor is on "three"; delete the first line from pane 2
    keys("ggdd")
    assert pane(1).cursor == {1, 1}
    assert text(1) == "three\nfour"

    # insert a line above from pane 2: pane 1 stays on "three"
    keys("Onew<Esc>")
    assert pane(1).cursor == {2, 1}
  end

  test "typing before another pane's cursor on the same line shifts it" do
    ex("e a.txt")
    keys("w")
    ex("vs")
    keys("0iXX<Esc>")
    assert text() == "XXone two\nthree\nfour"
    assert pane(1).cursor == {1, 7}
  end

  test "the panes share the window" do
    ex("vs")
    assert [%{rect: {0, 0, 50, 29}}, %{rect: {51, 0, 49, 29}}] = panes()
    ex("sp")
    assert [_, %{rect: {51, 0, 49, 15}}, %{rect: {51, 15, 49, 14}}] = panes()
  end

  test "C-w moves focus by direction" do
    ex("vs")
    ex("sp")
    assert focused() == 3
    keys("<C-w>k")
    assert focused() == 2
    keys("<C-w>h")
    assert focused() == 1
    keys("<C-w>l")
    assert focused() in [2, 3]
    keys("<C-w>j<C-w>j")
    assert focused() == 3
  end

  test "C-w c closes a pane and keeps the buffer" do
    ex("e a.txt")
    ex("vs b.txt")
    keys("<C-w>c")
    assert [%{id: 1, name: "a.txt"}] = panes()
    assert Enum.any?(buffers(), &(&1.name == "b.txt"))
  end

  test "closing a pane never loses another pane's edits" do
    ex("e a.txt")
    ex("vs")
    keys("x")
    ex("q")
    assert text() == "ne two\nthree\nfour"
    assert pane().dirty
  end

  test ":only closes the others" do
    ex("vs")
    ex("sp")
    keys("<C-w>h")
    ex("only")
    assert [%{id: 1}] = panes()
  end

  test ":q on the last pane quits" do
    assert :ok = ex("q")
    assert VimScenic.Runtime.Workspace.snapshot().layout.quit
  end

  test "splitting leaves insert mode" do
    keys("ihello")
    assert mode() == :insert
    ex("vs")
    assert mode() == :normal
  end

  test "a pane too small to split is refused" do
    for _ <- 1..3, do: ex("vs")
    results = for _ <- 1..6, do: ex("vs")
    assert Enum.any?(results, &match?({:error, "Not enough room"}, &1))
  end

  test "undo in one pane leaves the other pane's cursor on valid text" do
    ex("e a.txt")
    keys("G")
    ex("vs")
    keys("ggdGu")
    assert text(1) == "one two\nthree\nfour"
    {line, _} = pane(1).cursor
    assert line in 1..3
  end

  describe "the limit on panes" do
    test "a split past the pool of frame sources is refused, and the tree still opens" do
      reset(root: root(), size: {4000, 400})
      widest = fn -> Enum.max_by(panes(), fn pane -> elem(pane.rect, 2) end) end

      results =
        for _ <- 1..40 do
          :ok = VimScenic.Semantic.perform({:editor, widest.().id}, :focus)
          ex("vs")
        end

      # 32 sources: 31 panes, and one kept for the dock
      assert Enum.count(results, &(&1 == :ok)) == 30
      assert {:error, "Too many panes"} in results
      assert length(panes()) == 31

      # a pane can still change what it shows, and the tree can still open
      assert :ok = ex("enew")
      assert :ok = ex("tree")
      assert length(panes()) == 32
      assert {:error, "Too many panes"} = ex("vs")

      # closing panes gives the room back
      assert :ok = ex("tree")
      assert :ok = ex("only")
      assert [_one] = panes()
      assert :ok = ex("vs")
    end
  end
end
