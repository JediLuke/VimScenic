defmodule VimScenic.GUI.CmdlineView do
  @moduledoc """
  The last row of the window: the command line while one is being typed, and
  otherwise the latest message. A message of several lines grows upward over
  the panes until the next key.

  Draws from the workspace's retained input state and takes no input itself.
  """

  use Scenic.Component, has_children: false

  import Scenic.Primitives, only: [rect: 3, line: 3]

  alias VimScenic.GUI.{Draw, Font, Theme}
  alias VimScenic.Runtime.Sources
  alias Scenic.Graph

  @impl Scenic.Component
  def validate(nil), do: {:ok, nil}
  def validate(other), do: {:error, "CmdlineView takes no parameters, got #{inspect(other)}"}

  @impl Scenic.Scene
  def init(scene, _param, _opts) do
    Scenic.PubSub.subscribe(Sources.input())
    Scenic.PubSub.subscribe(Sources.layout())

    scene =
      assign(scene,
        size: size(Sources.read(Sources.layout())),
        input: Sources.read(Sources.input())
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
        {:noreply, scene |> assign(input: message.value) |> draw()}
    end
  end

  def handle_info(_message, scene), do: {:noreply, scene}

  defp command_line(graph, %{cmdline: %{label: label, text: text, pos: pos}}, cols, rows, m) do
    whole = label <> text
    caret = String.length(label) + pos
    # a line wider than the window scrolls so that the caret stays in sight
    left = max(caret - cols + 1, 0)

    graph
    |> band(rows - 1, 1, cols, m)
    # the part scrolled out of sight is in the metadata but not in the picture
    |> Draw.stamp(whole)
    |> Draw.string(String.slice(whole, left, cols), 0, (rows - 1) * m.line_h, m,
      fill: Theme.color(:fg),
      id: :vsc_cmdline,
      semantic: %{type: :command_line, role: :textbox, label: whole, caret: caret}
    )
    |> rect({2, m.line_h},
      fill: Theme.color(:cursor),
      translate: {(caret - left) * m.char_w, (rows - 1) * m.line_h}
    )
  end

  defp command_line(graph, _input, _cols, _rows, _m), do: graph

  # `bottom` is the row just below the message's last line.
  defp message(graph, %{message: %{text: text, kind: kind}}, cols, bottom, m) do
    lines = text |> String.split("\n") |> Enum.take(-max(bottom - 1, 1))
    first = bottom - length(lines)
    color = Theme.color(if(kind == :error, do: :error, else: :fg))
    graph = band(graph, first, length(lines), cols, m)

    graph =
      if length(lines) > 1 do
        line(graph, {{0, first * m.line_h}, {cols * m.char_w, first * m.line_h}},
          stroke: {1, Theme.color(:popup_border)}
        )
      else
        graph
      end

    lines
    |> Enum.with_index(first)
    |> Enum.reduce(graph, fn {content, row}, g ->
      Draw.string(g, String.slice(content, 0, cols), 0, row * m.line_h, m,
        fill: color,
        id: {:vsc_message, row - first},
        semantic: %{
          type: :message,
          role: if(kind == :error, do: :alert, else: :status),
          label: content
        }
      )
    end)
  end

  defp message(graph, _input, _cols, _bottom, _m), do: graph

  # The window's size in cells comes from the layout, like everything else.
  defp size(%{size: size}), do: size
  defp size(_), do: {120, 40}

  defp draw(scene) do
    %{size: {cols, rows}, input: input} = scene.assigns
    m = Font.metrics()
    graph = Graph.build(font: :mono, font_size: m.size)

    # The command line takes the last row. A message goes above it while it
    # is open (the candidates Tab offers, say) and on the last rows otherwise.
    line_rows = if match?(%{cmdline: %{}}, input), do: 1, else: 0

    graph =
      graph
      |> band(rows - 1, 1, cols, m)
      |> message(input, cols, rows - line_rows, m)
      |> command_line(input, cols, rows, m)

    graph =
      case input do
        %{pending: pending, cmdline: nil} when pending != "" ->
          Draw.string(graph, pending, (cols - 12) * m.char_w, (rows - 1) * m.line_h, m,
            fill: Theme.color(:dim)
          )

        _ ->
          graph
      end

    push_graph(scene, graph)
  end

  defp band(graph, row, count, cols, m) do
    rect(graph, {(cols + 1) * m.char_w, count * m.line_h + m.line_h},
      fill: Theme.color(:cmdline_bg),
      translate: {0, row * m.line_h}
    )
  end
end
