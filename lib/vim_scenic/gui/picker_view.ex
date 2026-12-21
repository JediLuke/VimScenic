defmodule VimScenic.GUI.PickerView do
  @moduledoc """
  The command bar: a box near the top of the window with what has been typed
  and the candidates that match it.

  Draws from the workspace's retained picker state, and draws nothing when
  there is none. Takes no input itself.
  """

  use Scenic.Component, has_children: false

  import Scenic.Primitives, only: [rect: 3, rrect: 3]

  alias VimScenic.GUI.{Draw, Font, PaneView, Theme}
  alias VimScenic.Runtime.Sources
  alias Scenic.Graph

  @impl Scenic.Component
  def validate(nil), do: {:ok, nil}
  def validate(other), do: {:error, "PickerView takes no parameters, got #{inspect(other)}"}

  @impl Scenic.Scene
  def init(scene, _param, _opts) do
    Scenic.PubSub.subscribe(Sources.picker())
    Scenic.PubSub.subscribe(Sources.layout())

    scene =
      assign(scene,
        size: size(Sources.read(Sources.layout())),
        picker: Sources.read(Sources.picker())
      )

    {:ok, draw(scene)}
  end

  @impl GenServer
  def handle_info({{Scenic.PubSub, :data}, {source, message, _time}}, scene) do
    cond do
      not Sources.newest?(source, message) ->
        {:noreply, scene}

      source == Sources.layout() ->
        size = size(message.value)
        changed? = size != scene.assigns.size
        {:noreply, if(changed?, do: scene |> assign(size: size) |> draw(), else: scene)}

      true ->
        {:noreply, scene |> assign(picker: message.value) |> draw()}
    end
  end

  def handle_info(_message, scene), do: {:noreply, scene}

  # The window's size in cells comes from the layout, like everything else.
  defp size(%{size: size}), do: size
  defp size(_), do: {120, 40}

  defp draw(scene) do
    %{size: {cols, rows}, picker: picker} = scene.assigns
    m = Font.metrics()
    graph = Graph.build(font: :mono, font_size: m.size)

    graph =
      case picker do
        nil -> graph
        picker -> box(graph, picker, cols, rows, m)
      end

    push_graph(scene, graph)
  end

  defp box(graph, picker, cols, rows, m) do
    width = cols |> Kernel.-(4) |> min(100) |> max(20)
    left = div(cols - width, 2)
    shown = Enum.take(picker.items, max(rows - 6, 1))
    height = length(shown) + 2
    x = left * m.char_w
    y = 1 * m.line_h
    pad = m.char_w

    prompt = picker.title <> " "
    counter = "#{picker.total}"

    graph =
      graph
      |> rrect({width * m.char_w + 2 * pad, height * m.line_h + pad, 6},
        fill: Theme.color(:popup_bg),
        stroke: {1, Theme.color(:popup_border)},
        translate: {x - pad, y - pad / 2},
        id: :vsc_picker,
        semantic: %{
          type: :picker,
          role: :combobox,
          label: picker.title,
          value: picker.query,
          items: Enum.map(shown, & &1.label),
          selected: picker.selected - picker.offset
        }
      )
      |> Draw.string(prompt, x, y, m, fill: Theme.color(:header))
      |> Draw.string(
        String.slice(picker.query, 0, width - String.length(prompt) - String.length(counter) - 2),
        x + String.length(prompt) * m.char_w,
        y,
        m,
        fill: Theme.color(:fg),
        id: :vsc_picker_query
      )
      |> rect({2, m.line_h},
        fill: Theme.color(:cursor),
        translate: {x + (String.length(prompt) + picker.pos) * m.char_w, y}
      )
      |> Draw.string(counter, x + (width - String.length(counter)) * m.char_w, y, m,
        fill: Theme.color(:dim)
      )
      |> rect({width * m.char_w, 1},
        fill: Theme.color(:popup_border),
        translate: {x, y + m.line_h + m.line_h / 4}
      )

    shown
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {item, i}, g ->
      row_y = y + (i + 1.5) * m.line_h
      selected? = i == picker.selected - picker.offset

      g =
        if selected? do
          rect(g, {width * m.char_w + pad, m.line_h},
            fill: Theme.color(:popup_selected),
            translate: {x - pad / 2, row_y}
          )
        else
          g
        end

      label = String.slice(item.label, 0, width)
      spans = for p <- item.positions, p < width, do: {p, 1, :hit}

      g =
        Enum.reduce(PaneView.split_runs(label, spans), g, fn {col, string, class}, g ->
          Draw.string(g, string, x + col * m.char_w, row_y, m, fill: Theme.color(class))
        end)

      room = width - String.length(label) - 2

      if item.detail != "" and room > 8 do
        detail = String.slice(item.detail, 0, room)

        Draw.string(g, detail, x + (width - String.length(detail)) * m.char_w, row_y, m,
          fill: Theme.color(:dim)
        )
      else
        g
      end
    end)
  end
end
