defmodule VimScenic.Core.LayoutTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.Layout

  test "one pane fills the window" do
    assert Layout.rects(Layout.new(1), {100, 30}) == %{1 => {0, 0, 100, 30}}
  end

  test "a row split leaves a column between the panes" do
    layout = Layout.split(Layout.new(1), 1, :row, 2)
    assert Layout.rects(layout, {101, 30}) == %{1 => {0, 0, 50, 30}, 2 => {51, 0, 50, 30}}
    assert layout.focus == 2
  end

  test "a column split stacks them" do
    layout = Layout.split(Layout.new(1), 1, :column, 2)
    assert Layout.rects(layout, {100, 30}) == %{1 => {0, 0, 100, 15}, 2 => {0, 15, 100, 15}}
  end

  test "the dock takes the left edge" do
    layout = Layout.new(1) |> Layout.open_dock(9, 30)
    assert Layout.rects(layout, {100, 30}) == %{9 => {0, 0, 30, 30}, 1 => {31, 0, 69, 30}}
    assert Layout.panes(layout) == [9, 1]
    assert Layout.dock?(layout, 9)
  end

  test "closing gives the space to the sibling and focus to the last pane used" do
    layout = Layout.new(1) |> Layout.split(1, :row, 2) |> Layout.split(2, :column, 3)
    assert layout.focus == 3
    {:ok, layout} = Layout.close(layout, 3)
    assert layout.focus == 2
    assert Layout.rects(layout, {101, 30}) == %{1 => {0, 0, 50, 30}, 2 => {51, 0, 50, 30}}
    {:ok, layout} = Layout.close(layout, 2)
    assert Layout.close(layout, 1) == {:error, :last}
  end

  test "neighbours by direction" do
    #  1 | 2
    #    | 3
    layout = Layout.new(1) |> Layout.split(1, :row, 2) |> Layout.split(2, :column, 3)
    rects = Layout.rects(layout, {101, 30})
    assert Layout.neighbor(rects, 1, :right) == 2
    assert Layout.neighbor(rects, 2, :left) == 1
    assert Layout.neighbor(rects, 3, :left) == 1
    assert Layout.neighbor(rects, 2, :down) == 3
    assert Layout.neighbor(rects, 3, :up) == 2
    assert Layout.neighbor(rects, 1, :left) == nil
    assert Layout.neighbor(rects, 1, :up) == nil
  end

  test "pane_at finds the pane under a cell and nothing in a separator" do
    layout = Layout.split(Layout.new(1), 1, :row, 2)
    rects = Layout.rects(layout, {101, 30})
    assert Layout.pane_at(rects, {10, 10}) == 1
    assert Layout.pane_at(rects, {60, 10}) == 2
    assert Layout.pane_at(rects, {50, 10}) == nil
  end

  test "only keeps one pane and the dock" do
    layout =
      Layout.new(1)
      |> Layout.split(1, :row, 2)
      |> Layout.split(2, :column, 3)
      |> Layout.open_dock(9)

    assert Layout.panes(Layout.only(layout, 2)) == [9, 2]
  end

  property "any sequence of splits and closes leaves panes that tile without overlap, and one focus" do
    op =
      StreamData.tuple({StreamData.member_of([:row, :column, :close]), StreamData.integer(0..20)})

    check all(ops <- StreamData.list_of(op, max_length: 30)) do
      {layout, _next} =
        Enum.reduce(ops, {Layout.new(1), 2}, fn {op, pick}, {layout, next} ->
          panes = Layout.main_panes(layout)
          pane = Enum.at(panes, rem(pick, length(panes)))

          case op do
            :close ->
              case Layout.close(layout, pane) do
                {:ok, layout} -> {layout, next}
                {:error, :last} -> {layout, next}
              end

            direction ->
              {Layout.split(layout, pane, direction, next), next + 1}
          end
        end)

      size = {400, 200}
      rects = Layout.rects(layout, size)
      panes = Layout.panes(layout)

      assert Map.keys(rects) |> Enum.sort() == Enum.sort(panes)
      assert layout.focus in panes
      assert Enum.uniq(layout.history) == layout.history
      assert Enum.all?(layout.history, &(&1 in panes))

      for {a, {ax, ay, aw, ah}} <- rects, {b, {bx, by, bw, bh}} <- rects, a < b do
        overlap? = ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
        refute overlap?, "panes #{a} and #{b} overlap"
      end

      for {_, {x, y, w, h}} <- rects do
        assert x >= 0 and y >= 0 and x + w <= 400 and y + h <= 200
      end
    end
  end
end
