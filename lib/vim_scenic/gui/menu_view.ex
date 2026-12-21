defmodule VimScenic.GUI.MenuView do
  @moduledoc """
  The menu bar across the top of the window, and the menu hanging from it
  while one is open.

  Draws from the workspace's retained menu state, which arrives already
  laid out in cells (`VimScenic.Core.Menu.view/2`); nothing here decides
  where anything goes or what a click means. Takes no input itself.

  The bar is above the cell grid the panes are on and a little taller than
  a row of text. A dropdown starts at the grid's first row, so its rows
  line up with the rows of text under it.
  """

  use Scenic.Component, has_children: false

  import Scenic.Primitives, only: [rect: 3, line: 3, triangle: 3]

  alias VimScenic.GUI.{Draw, Font, Theme}
  alias VimScenic.Runtime.Sources
  alias Scenic.Graph

  @impl Scenic.Component
  def validate(nil), do: {:ok, nil}
  def validate(other), do: {:error, "MenuView takes no parameters, got #{inspect(other)}"}

  @impl Scenic.Scene
  def init(scene, _param, _opts) do
    Scenic.PubSub.subscribe(Sources.menu())
    {:ok, scene |> assign(menu: Sources.read(Sources.menu())) |> draw()}
  end

  @impl GenServer
  def handle_info({{Scenic.PubSub, :data}, {source, message, _time}}, scene) do
    if Sources.newest?(source, message),
      do: {:noreply, scene |> assign(menu: message.value) |> draw()},
      else: {:noreply, scene}
  end

  def handle_info(_message, scene), do: {:noreply, scene}

  defp draw(scene) do
    m = Font.metrics()
    graph = Graph.build(font: :mono, font_size: m.size)

    graph =
      case scene.assigns.menu do
        %{shown: true} = menu ->
          graph |> bar(menu, m) |> dropdown(menu.dropdown, m) |> titles(menu, m)

        _hidden ->
          graph
      end

    push_graph(scene, graph)
  end

  # ── the bar ─────────────────────────────────────────────────────────────

  defp bar(graph, menu, m) do
    # past the last whole column, to the window's edge
    width = (menu.cols + 2) * m.char_w
    open = Enum.find(menu.titles, &(&1.state == :open))

    graph
    |> rect({width, m.bar_h},
      fill: Theme.color(:menu_bg),
      id: :vsc_menubar,
      semantic: %{
        type: :menu_bar,
        role: :menubar,
        items: Enum.map(menu.titles, & &1.title),
        open: open && open.title
      }
    )
    |> rect({width, 1}, fill: Theme.color(:separator), translate: {0, m.bar_h - 1})
  end

  # Drawn after the dropdown: the open title's box covers the dropdown's top
  # edge, so the two read as one shape.
  defp titles(graph, menu, m) do
    text_y = (m.bar_h - m.line_h) / 2

    menu.titles
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {title, index}, g ->
      x = round(title.x * m.char_w)
      w = round(title.w * m.char_w)

      g =
        case title.state do
          :open ->
            g
            |> rect({w, m.bar_h}, fill: Theme.color(:popup_border), translate: {x, 0})
            |> rect({w - 2, m.bar_h}, fill: Theme.color(:popup_bg), translate: {x + 1, 1})

          :hover ->
            rect(g, {w, m.bar_h - 1}, fill: Theme.color(:menu_hover), translate: {x, 0})

          nil ->
            g
        end

      g =
        Draw.string(g, title.title, (title.x + 1) * m.char_w, text_y, m,
          fill: Theme.color(:fg),
          id: {:vsc_menu_title, index},
          semantic: %{
            type: :menu_title,
            role: :menuitem,
            label: title.title,
            open: title.state == :open,
            hover: title.state == :hover
          }
        )

      # the letter that opens this menu with Alt
      case title.underline do
        nil ->
          g

        at ->
          rect(g, {m.char_w - 2, 1},
            fill: Theme.color(:dim),
            translate: {(title.x + 1 + at) * m.char_w + 1, round(text_y + m.baseline + 2)}
          )
      end
    end)
  end

  # ── the open menu ───────────────────────────────────────────────────────

  defp dropdown(graph, nil, _m), do: graph

  defp dropdown(graph, menu, m) do
    x = round(menu.x * m.char_w)
    w = round(menu.w * m.char_w)
    h = round(menu.h * m.line_h)
    # one pixel up, so its top edge is the bar's bottom rule
    y = m.bar_h - 1
    selected = Enum.find(menu.rows, & &1[:selected])

    graph =
      graph
      |> rect({w, h + 1},
        fill: Theme.color(:popup_border),
        translate: {x, y},
        id: :vsc_menu,
        semantic: %{
          type: :menu,
          role: :menu,
          label: menu.title,
          items: for(%{kind: :item, label: label} <- menu.rows, do: label),
          selected: selected && selected.label
        }
      )
      |> rect({w - 2, h - 1}, fill: Theme.color(:popup_bg), translate: {x + 1, y + 1})

    graph = Enum.reduce(menu.rows, graph, &row(&2, &1, menu, x, w, m))
    more(graph, menu, x + w / 2, m.bar_h, h)
  end

  defp row(g, %{kind: :divider, y: y}, _menu, x, w, m) do
    rect(g, {w - 2, 1},
      fill: Theme.color(:popup_border),
      translate: {x + 1, round(m.bar_h + (y + 0.25) * m.line_h)}
    )
  end

  defp row(g, %{kind: :item} = row, menu, x, w, m) do
    y = m.bar_h + row.y * m.line_h

    {fg, dim} =
      cond do
        not row.enabled -> {Theme.color(:strike), Theme.color(:strike)}
        row.selected -> {Theme.color(:menu_selected_fg), Theme.color(:menu_selected_fg)}
        true -> {Theme.color(:fg), Theme.color(:dim)}
      end

    g =
      if row.selected,
        do: rect(g, {w - 2, m.line_h}, fill: Theme.color(:menu_selected), translate: {x + 1, y}),
        else: g

    g = if row.checked, do: tick(g, x + m.char_w, y, m, fg), else: g
    label = String.slice(row.label, 0, max(menu.w - menu.label_x - 1, 0))

    g =
      Draw.string(g, label, x + menu.label_x * m.char_w, y, m,
        fill: fg,
        id: {:vsc_menu_item, row.index},
        semantic: %{
          type: :menu_item,
          role: :menuitem,
          label: row.label,
          hint: row.hint,
          enabled: row.enabled,
          checked: row.checked,
          selected: row.selected
        }
      )

    hint = String.length(row.hint)

    # the keys go at the right edge, when the menu is wide enough for both
    if hint > 0 and menu.label_x + String.length(label) + 2 + hint + 1 <= menu.w do
      Draw.string(g, row.hint, x + (menu.w - 1 - hint) * m.char_w, y, m, fill: dim)
    else
      g
    end
  end

  # A tick, drawn rather than typed: the font need not have one.
  defp tick(g, x, y, m, color) do
    a = {x + m.char_w * 0.1, y + m.line_h * 0.52}
    b = {x + m.char_w * 0.42, y + m.line_h * 0.72}
    c = {x + m.char_w * 1.0, y + m.line_h * 0.3}

    g
    |> line({a, b}, stroke: {2, color}, cap: :round)
    |> line({b, c}, stroke: {2, color}, cap: :round)
  end

  # Small arrows on the edges of a menu that has more than fits.
  defp more(g, menu, cx, top, h) do
    color = Theme.color(:dim)

    g =
      if menu.above,
        do: triangle(g, {{cx - 4, top + 4.5}, {cx + 4, top + 4.5}, {cx, top + 0.5}}, fill: color),
        else: g

    bottom = top + h

    if menu.below,
      do:
        triangle(g, {{cx - 4, bottom - 5.5}, {cx + 4, bottom - 5.5}, {cx, bottom - 1.5}},
          fill: color
        ),
      else: g
  end
end
