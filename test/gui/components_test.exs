defmodule VimScenic.GUI.ComponentsTest do
  @moduledoc """
  The parts of the components that need no window: what parameters they
  accept, and the drawing helpers they share.
  """
  use ExUnit.Case, async: true

  alias VimScenic.GUI.{CmdlineView, Draw, Font, MenuView, PaneView, PickerView}
  alias Scenic.Graph

  @metrics %{char_w: 10.0, line_h: 20.0, baseline: 15.0}

  defp primitives(graph) do
    graph.primitives |> Map.delete(0) |> Map.values()
  end

  describe "parameters" do
    test "a pane view is told which pane it draws" do
      assert PaneView.validate(%{pane: 3}) == {:ok, %{pane: 3}}
      assert {:error, "PaneView takes %{pane: id}, got :wrong"} = PaneView.validate(:wrong)
      assert {:error, _} = PaneView.validate(nil)
      assert {:error, _} = PaneView.validate(%{id: 3})
    end

    test "the command line, the command bar and the menu bar take none" do
      assert CmdlineView.validate(nil) == {:ok, nil}
      assert {:error, "CmdlineView takes no parameters, got 1"} = CmdlineView.validate(1)
      assert PickerView.validate(nil) == {:ok, nil}
      assert {:error, "PickerView takes no parameters, got %{}"} = PickerView.validate(%{})
      assert MenuView.validate(nil) == {:ok, nil}
      assert {:error, "MenuView takes no parameters, got :bar"} = MenuView.validate(:bar)
    end
  end

  describe "the grid under the menu bar" do
    test "the bar is a little taller than a row of text" do
      m = Font.metrics()
      assert m.bar_h > m.line_h
      assert Font.top(true) == m.bar_h
      assert Font.top(false) == 0
    end

    test "a pixel is a point on the grid, with a negative row on the bar" do
      m = Font.metrics()
      top = m.bar_h

      assert Font.point({0, top}, top) == {0.0, 0.0}
      assert {x, y} = Font.point({m.char_w * 3.5, top + m.line_h * 2.25}, top)
      assert_in_delta x, 3.5, 0.001
      assert_in_delta y, 2.25, 0.001

      # anywhere on the bar is above row 0
      assert {_, row} = Font.point({10, 0}, top)
      assert row < 0
      assert {_, row} = Font.point({10, top - 1}, top)
      assert row < 0

      # with no bar the grid starts at the top of the window
      assert Font.point({0, 0}) == {0.0, 0.0}
    end

    test "the rows that fit are counted under the bar" do
      m = Font.metrics()
      assert {_, 10} = Font.cells({800, m.line_h * 10})
      assert {_, 9} = Font.cells({800, m.line_h * 10 + m.bar_h - 1 - m.bar_h})
    end
  end

  describe "Draw.string" do
    test "text is placed on the row's baseline" do
      [text] = Graph.build() |> Draw.string("word", 30.0, 40.0, @metrics) |> primitives()
      assert text.data == "word"
      assert text.transforms.translate == {30.0, 55.0}
    end

    test "leading spaces become an offset, since Scenic would drop them" do
      [text] = Graph.build() |> Draw.string("    word", 30.0, 40.0, @metrics) |> primitives()
      assert text.data == "word"
      assert text.transforms.translate == {70.0, 55.0}
    end

    test "spaces inside and after the text are kept as they are" do
      [text] = Graph.build() |> Draw.string("a  b ", 0.0, 0.0, @metrics) |> primitives()
      assert text.data == "a  b "
    end

    test "a string of nothing but spaces draws nothing" do
      graph = Graph.build()
      assert Draw.string(graph, "    ", 0.0, 0.0, @metrics) == graph
      assert Draw.string(graph, "", 0.0, 0.0, @metrics) == graph
    end

    test "options are passed on to the primitive" do
      [text] =
        Graph.build() |> Draw.string("x", 0.0, 0.0, @metrics, fill: :red, id: :mine) |> primitives()

      assert text.id == :mine
      assert text.styles.fill == {:color, {:color_rgba, {255, 0, 0, 255}}}
    end
  end

  describe "Draw.stamp" do
    test "paints nothing, and sits somewhere that depends on the term" do
      [one] = Graph.build() |> Draw.stamp({:lines, 10}) |> primitives()
      [same] = Graph.build() |> Draw.stamp({:lines, 10}) |> primitives()
      [other] = Graph.build() |> Draw.stamp({:lines, 11}) |> primitives()
      assert one.data == {0, 0}
      assert one.transforms.translate == same.transforms.translate
      assert one.transforms.translate != other.transforms.translate
      # off the top-left corner of the window, where nothing shows
      {x, y} = one.transforms.translate
      assert x < 0 and y < 0
    end
  end
end
