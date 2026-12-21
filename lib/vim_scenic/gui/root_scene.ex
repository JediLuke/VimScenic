defmodule VimScenic.GUI.RootScene do
  @moduledoc """
  The window's root scene, and the only place input enters the editor.

  It asks for every key, codepoint, click, scroll and movement of the
  pointer, and passes each one to the workspace in the order it arrived. It
  decides nothing itself. No other component listens to the keyboard, so
  there is no question of which component has focus at the moment a key
  lands.

  What it draws is the layout the workspace publishes: the menu bar across
  the top, and under it one `PaneView` per pane, placed by the pane's
  rectangle. Each pane component is named after its pane and told only
  which pane it is, so re-laying out moves a running component instead of
  replacing it, and a component that restarts needs nothing from this scene
  to carry on.

  The panes are on a grid of cells that starts under the bar. This scene is
  where pixels become cells: it tells the workspace how many cells fit, and
  gives it every pointer position as a point on that grid, with a negative
  row for the bar.
  """

  use Scenic.Scene

  import Scenic.Primitives, only: [rect: 3, line: 3, group: 3]

  alias VimScenic.GUI.{CmdlineView, Font, MenuView, PaneView, PickerView, Theme}
  alias VimScenic.Runtime.{Sources, Workspace}
  alias Scenic.Graph
  alias Scenic.Primitive.Component

  @impl Scenic.Scene
  def init(scene, _args, _opts) do
    request_input(scene, [:key, :codepoint, :viewport])
    capture_input(scene, [:cursor_button, :cursor_scroll, :cursor_pos])
    Scenic.PubSub.subscribe(Sources.layout())
    Scenic.PubSub.subscribe(Sources.menu())

    scene =
      scene
      |> assign(
        size: scene.viewport.size,
        layout: Sources.read(Sources.layout()),
        menu_open: open?(Sources.read(Sources.menu())),
        on_bar: false
      )
      |> resize()

    {:ok, draw(scene)}
  end

  @impl Scenic.Scene
  def handle_input({:viewport, {:reshape, size}}, _id, scene) do
    {:noreply, scene |> assign(size: size) |> resize() |> draw()}
  end

  def handle_input({:viewport, {:exit, _position}}, _id, scene) do
    Workspace.pointer(nil)
    {:noreply, assign(scene, on_bar: false)}
  end

  def handle_input({:cursor_button, {:btn_left, 1, _mods, position}}, _id, scene) do
    {x, y} = Font.point(position, top(scene))
    Workspace.click(x, y)
    {:noreply, scene}
  end

  def handle_input({:cursor_scroll, {{_dx, dy}, position}}, _id, scene) do
    {x, y} = Font.point(position, top(scene))
    lines = if dy > 0, do: -max(round(dy * 3), 1), else: max(round(-dy * 3), 1)
    if dy != 0, do: Workspace.scroll(x, y, lines)
    {:noreply, scene}
  end

  # The pointer moves hundreds of times a second and almost none of it
  # matters. It is passed on while it is on the bar, when it has just left
  # the bar, and while a menu is open.
  def handle_input({:cursor_pos, position}, _id, scene) do
    {_x, y} = point = Font.point(position, top(scene))
    on_bar = y < 0
    if on_bar or scene.assigns.on_bar or scene.assigns.menu_open, do: Workspace.pointer(point)
    {:noreply, assign(scene, on_bar: on_bar)}
  end

  def handle_input({kind, _} = event, _id, scene) when kind in [:key, :codepoint] do
    Workspace.input(event)
    {:noreply, scene}
  end

  def handle_input(_event, _id, scene), do: {:noreply, scene}

  @impl GenServer
  def handle_info({{Scenic.PubSub, :data}, {source, message, _time}}, scene) do
    cond do
      not Sources.newest?(source, message) ->
        {:noreply, scene}

      source == Sources.menu() ->
        {:noreply, assign(scene, menu_open: open?(message.value))}

      true ->
        had_bar = bar?(scene.assigns.layout)
        scene = assign(scene, layout: message.value)
        # the bar came or went, so a different number of rows fits under it
        scene = if bar?(message.value) != had_bar, do: resize(scene), else: scene
        {:noreply, draw(scene)}
    end
  end

  def handle_info(_message, scene), do: {:noreply, scene}

  defp open?(%{dropdown: dropdown}), do: dropdown != nil
  defp open?(_), do: false

  # Before the workspace has published a layout the bar is taken to be there.
  defp bar?(%{menubar: shown}), do: shown
  defp bar?(_), do: true

  defp top(scene), do: Font.top(bar?(scene.assigns.layout))

  # Tell the workspace how many cells fit under the bar.
  defp resize(scene) do
    {w, h} = scene.assigns.size
    {cols, rows} = Font.cells({w, h - top(scene)})
    Workspace.resize(cols, rows)
    scene
  end

  defp draw(scene) do
    %{size: {w, h}, layout: layout} = scene.assigns
    m = Font.metrics()

    graph =
      Graph.build(font: :mono, font_size: m.size)
      |> rect({w, h}, fill: Theme.color(:bg))
      |> group(
        fn g ->
          g
          |> panes(layout, m)
          |> Component.add_to_graph({CmdlineView, nil, "vsc-cmdline"}, [])
          |> Component.add_to_graph({PickerView, nil, "vsc-picker"}, [])
        end,
        translate: {0, top(scene)}
      )
      # last, so an open menu is over everything
      |> Component.add_to_graph({MenuView, nil, "vsc-menu"}, [])

    push_graph(scene, graph)
  end

  defp panes(graph, nil, _m), do: graph

  defp panes(graph, layout, m) do
    Enum.reduce(layout.panes, graph, fn pane, g ->
      {x, y, _w, _h} = pane.rect

      g
      |> separator(pane.rect, m)
      |> Component.add_to_graph({PaneView, %{pane: pane.id}, "vsc-pane-#{pane.id}"},
        translate: {x * m.char_w, y * m.line_h}
      )
    end)
  end

  # A thin rule in the empty column to the left of a pane that has a neighbour there.
  defp separator(g, {0, _, _, _}, _m), do: g

  defp separator(g, {x, y, _w, h}, m) do
    px = (x - 0.5) * m.char_w
    line(g, {{px, y * m.line_h}, {px, (y + h) * m.line_h}}, stroke: {1, Theme.color(:popup_border)})
  end
end
