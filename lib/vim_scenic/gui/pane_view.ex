defmodule VimScenic.GUI.PaneView do
  @moduledoc """
  One pane on screen: a component that draws the frame it is given.

  A pane view is told one thing by its parent: which pane it is. Everything
  else it reads from retained sources. The layout says how big the pane is,
  whether it has focus, and which source carries its frames; that source
  delivers frames (`VimScenic.Core.Frame`), each of which is everything the
  pane shows.

  Because nothing it needs is handed down as a parameter that could go
  stale, the view can be killed at any moment. Scenic restarts it with the
  same pane id, it subscribes again, both sources replay their retained
  value, and it draws what it drew before.

  It takes no input. Keys and clicks go to the root scene. It knows nothing
  about documents, files or Vim, and nothing in it is specific to vim_scenic
  beyond the colours, which makes it a candidate for the widget library.
  """

  use Scenic.Component, has_children: false

  import Scenic.Primitives, only: [rect: 3]

  alias VimScenic.GUI.{Draw, Font, Theme}
  alias VimScenic.Runtime.Sources
  alias Scenic.Graph

  @impl Scenic.Component
  def validate(%{pane: _} = param), do: {:ok, param}
  def validate(other), do: {:error, "PaneView takes %{pane: id}, got #{inspect(other)}"}

  @impl Scenic.Scene
  def init(scene, %{pane: pane}, _opts) do
    Scenic.PubSub.subscribe(Sources.layout())
    scene = assign(scene, pane: pane, param: nil, frame: nil)
    {:ok, scene |> place(Sources.read(Sources.layout())) |> draw()}
  end

  @impl GenServer
  def handle_info({{Scenic.PubSub, :data}, {source, value, _time}}, scene) do
    cond do
      source != Sources.layout() ->
        {:noreply, frame(scene, source, value)}

      Sources.newest?(source, value) ->
        before = scene.assigns.param
        scene = place(scene, value.value)
        {:noreply, if(scene.assigns.param == before, do: scene, else: draw(scene))}

      true ->
        {:noreply, scene}
    end
  end

  def handle_info(_message, scene), do: {:noreply, scene}

  # Take this pane's entry from the layout: its size, its focus, and the
  # source its frames come on.
  defp place(scene, layout) do
    pane = scene.assigns.pane
    old = scene.assigns.param

    param =
      case layout && Enum.find(layout.panes, &(&1.id == pane)) do
        nil ->
          nil

        %{rect: {_, _, cols, rows}} = entry ->
          %{
            pane: pane,
            source: entry.source,
            token: entry.token,
            cols: cols,
            rows: rows,
            focused: pane == layout.focus,
            mode: layout.mode,
            recording: Map.get(layout, :recording),
            dock: entry.dock
          }
      end

    old_source = old && old.source
    new_source = param && param.source

    if old_source != new_source do
      if old_source, do: Scenic.PubSub.unsubscribe(old_source)
      if new_source, do: Scenic.PubSub.subscribe(new_source)
    end

    # A frame for an earlier binding of this pane must not outlive it. The
    # document published its first frame for the new binding before the
    # layout said so, so it is already retained: take it now, and the pane
    # goes from one buffer to the next without a blank frame between.
    frame =
      cond do
        param == nil -> nil
        old && old.token == param.token -> scene.assigns.frame
        true -> retained(param)
      end

    assign(scene, param: param, frame: frame)
  end

  defp retained(%{source: source, token: token}) do
    case Scenic.PubSub.get(source) do
      %{token: ^token} = frame -> frame
      _ -> nil
    end
  end

  defp frame(scene, source, frame) do
    param = scene.assigns.param

    cond do
      param == nil or source != param.source or not is_map(frame) -> scene
      frame.token != param.token -> scene
      superseded?(source, frame) -> scene
      true -> scene |> assign(frame: frame) |> draw()
    end
  end

  # During a burst there is a newer frame retained than the one just
  # received, and it is already on its way. Drawing only the newest keeps a
  # slow pane from falling behind.
  defp superseded?(source, frame) do
    case Scenic.PubSub.get(source) do
      %{token: token, seq: seq} -> token == frame.token and seq > frame.seq
      _ -> false
    end
  end

  # ── drawing ─────────────────────────────────────────────────────────────

  defp draw(%{assigns: %{param: nil}} = scene) do
    push_graph(scene, Graph.build())
  end

  defp draw(scene) do
    %{param: p, frame: f} = scene.assigns
    m = Font.metrics()
    w = p.cols * m.char_w
    h = p.rows * m.line_h
    bg = Theme.color(if(Map.get(p, :dock), do: :dock_bg, else: :bg))

    semantic = semantic(p, f)

    graph =
      Graph.build(font: :mono, font_size: m.size)
      |> rect({w, h}, fill: bg, id: {:vsc_pane, p.pane}, semantic: semantic)
      # Everything the pane and its rows say about themselves, most of which
      # the picture does not show: a row of two spaces paints like a row of
      # three, and a line count paints as nothing at all.
      |> Draw.stamp(
        {semantic, f && Enum.map(f.rows, &{&1.text, &1.line, &1.sel, &1.matches, &1.bg})}
      )

    graph =
      if f, do: graph |> rows(f, p, m, w) |> cursor(f, p, m, bg) |> status(f, p, m, w), else: graph

    push_graph(scene, graph)
  end

  defp semantic(p, nil), do: %{type: :editor, role: :textbox, focused: p.focused}

  defp semantic(p, f) do
    {line, col} = f.position

    %{
      type: if(f.kind == :list, do: :list, else: :editor),
      role: if(f.kind == :list, do: :list, else: :textbox),
      label: f.name,
      # the keyboard is elsewhere while the command line or command bar is open
      focused: p.focused and p.mode != :cmdline,
      read_only: f.read_only,
      modified: f.dirty,
      cursor: {line + 1, col + 1},
      lines: f.total
    }
  end

  defp rows(graph, f, p, m, w) do
    gx = f.gutter * m.char_w
    current = if p.focused and f.cursor, do: f.cursor.row
    {cursor_line, _} = f.position

    f.rows
    |> Enum.with_index()
    |> Enum.reduce(graph, fn {row, i}, g ->
      y = i * m.line_h

      g
      |> row_semantics(row, p.pane, i, gx, y)
      |> row_background(row, i == current and f.visual == nil, w, y, m)
      |> gutter(row, f.gutter, row.line == cursor_line, y, m)
      |> marks(row.matches, :match, gx, y, m)
      |> selection(row.sel, gx, y, m)
      |> runs(row, gx, y, m)
    end)
  end

  # A row is drawn as several runs of colour. This puts the whole row in
  # Scenic's semantic table as one entry, so a test or a screen reader gets
  # the line as it is shown without piecing it together.
  defp row_semantics(g, row, pane, index, gx, y) do
    rect(g, {0, 0},
      translate: {gx, y},
      id: {:vsc_row, pane, index},
      semantic: %{
        type: :row,
        role: :row,
        label: row.text,
        # the one-based line of the document, or nil for a filler row
        line: row.line && row.line + 1,
        # cells selected and cells matching the search, as {first, last} columns
        selection: row.sel && {elem(row.sel, 0), elem(row.sel, 1) - 1},
        matches: Enum.map(row.matches, fn {col, len} -> {col, col + len - 1} end),
        # how the row is tinted: nil, or what the differ says about the line
        kind: row.bg
      }
    )
  end

  defp row_background(g, %{bg: bg}, _current?, w, y, m) when bg != nil do
    rect(g, {w, m.line_h}, fill: Theme.color(bg), translate: {0, y})
  end

  defp row_background(g, _row, true, w, y, m) do
    rect(g, {w, m.line_h}, fill: Theme.color(:cursor_line), translate: {0, y})
  end

  defp row_background(g, _row, _current?, _w, _y, _m), do: g

  defp gutter(g, %{line: nil}, _width, _current?, _y, _m), do: g
  defp gutter(g, _row, 0, _current?, _y, _m), do: g

  defp gutter(g, %{line: line}, width, current?, y, m) do
    label = String.pad_leading(Integer.to_string(line + 1), width - 1)
    color = Theme.color(if(current?, do: :gutter_current, else: :gutter))
    Draw.string(g, label, 0, y, m, fill: color)
  end

  defp marks(g, marks, color, gx, y, m) do
    Enum.reduce(marks, g, fn {c, n}, g ->
      rect(g, {n * m.char_w, m.line_h}, fill: Theme.color(color), translate: {gx + c * m.char_w, y})
    end)
  end

  defp selection(g, nil, _gx, _y, _m), do: g
  defp selection(g, {a, b}, gx, y, m), do: marks(g, [{a, b - a}], :selection, gx, y, m)

  defp runs(g, %{text: ""}, _gx, _y, _m), do: g

  defp runs(g, %{text: text, spans: spans}, gx, y, m) do
    Enum.reduce(split_runs(text, spans), g, fn {col, string, class}, g ->
      Draw.string(g, string, gx + col * m.char_w, y, m, fill: Theme.color(class))
    end)
  end

  @doc """
  Cut a row's text into runs of one colour: `{column, string, class}`.
  Spans are `{column, length, class}`; whatever they leave uncovered is `:fg`.
  """
  def split_runs(text, []), do: [{0, text, :fg}]

  def split_runs(text, spans) do
    len = String.length(text)

    {runs, pos} =
      spans
      |> Enum.sort()
      |> Enum.reduce({[], 0}, fn {c, n, class}, {acc, pos} ->
        from = max(c, pos)
        to = min(c + n, len)

        cond do
          to <= from ->
            {acc, pos}

          from > pos ->
            {[
               {from, String.slice(text, from, to - from), class},
               {pos, String.slice(text, pos, from - pos), :fg} | acc
             ], to}

          true ->
            {[{from, String.slice(text, from, to - from), class} | acc], to}
        end
      end)

    runs = if pos < len, do: [{pos, String.slice(text, pos, len - pos), :fg} | runs], else: runs
    Enum.reverse(runs)
  end

  # Block in normal mode, bar while inserting, outline when the pane is not
  # where typing goes.
  defp cursor(g, %{cursor: nil}, _p, _m, _bg), do: g

  defp cursor(g, f, p, m, bg) do
    %{row: row, col: col} = f.cursor
    x = (f.gutter + col) * m.char_w
    y = row * m.line_h
    color = Theme.color(:cursor)

    # The caret says what it is, so a tool can find it without guessing from
    # shapes: a block in normal mode, a bar while inserting, an outline in a
    # pane that does not have the keyboard.
    caret = fn shape ->
      [id: {:vsc_cursor, p.pane}, semantic: %{type: :cursor, role: :caret, shape: shape}]
    end

    cond do
      not p.focused or p.mode == :cmdline ->
        rect(
          g,
          {m.char_w, m.line_h - 1},
          [stroke: {1, color}, translate: {x, y}] ++ caret.(:outline)
        )

      f.insert ->
        rect(g, {2, m.line_h}, [fill: color, translate: {x, y}] ++ caret.(:bar))

      true ->
        g = rect(g, {m.char_w, m.line_h}, [fill: color, translate: {x, y}] ++ caret.(:block))

        case f.rows |> Enum.at(row) |> Map.get(:text) |> String.at(col) do
          nil -> g
          " " -> g
          char -> Draw.string(g, char, x, y, m, fill: bg)
        end
    end
  end

  defp status(g, f, p, m, w) do
    y = (p.rows - 1) * m.line_h
    focused? = p.focused

    g =
      rect(g, {w, m.line_h},
        fill: Theme.color(if(focused?, do: :status_bg, else: :status_bg_idle)),
        translate: {0, y}
      )

    fg = Theme.color(if(focused?, do: :status_fg, else: :status_fg_idle))

    {g, used} =
      if focused? do
        label = " " <> mode_label(p.mode, f) <> " "
        chip_w = String.length(label) * m.char_w

        g =
          g
          |> rect({chip_w, m.line_h}, fill: Theme.mode(p.mode), translate: {0, y})
          |> Draw.string(label, 0, y, m, fill: Theme.color(:mode_fg))

        {g, String.length(label)}
      else
        {g, 0}
      end

    right = position(f) <> " "
    room = max(p.cols - used - String.length(right) - 2, 0)
    # (as Vim's mode message has it while keys are being recorded)
    recording = if focused? and p[:recording], do: "recording @#{p.recording} ", else: ""
    left = " " <> recording <> title(f)

    left =
      if String.length(left) > room, do: String.slice(left, 0, max(room - 1, 0)) <> "…", else: left

    mode = if focused?, do: mode_label(p.mode, f) <> " ", else: ""

    g =
      Draw.string(g, left, used * m.char_w, y, m,
        fill: fg,
        id: {:vsc_status, p.pane},
        semantic: %{
          type: :status,
          role: :status,
          label: mode <> String.trim(left) <> "  " <> String.trim(right)
        }
      )

    if p.cols - used - String.length(left) > String.length(right) do
      Draw.string(g, right, (p.cols - String.length(right)) * m.char_w, y, m, fill: fg)
    else
      g
    end
  end

  defp mode_label(:insert, _f), do: "INSERT"
  defp mode_label(:visual, _f), do: "VISUAL"
  defp mode_label(:visual_line, _f), do: "V-LINE"
  defp mode_label(:visual_block, _f), do: "V-BLOCK"
  defp mode_label(:select, _f), do: "SELECT"
  defp mode_label(:select_line, _f), do: "S-LINE"
  defp mode_label(:select_block, _f), do: "S-BLOCK"
  defp mode_label(:cmdline, _f), do: "COMMAND"
  defp mode_label(_mode, _f), do: "NORMAL"

  defp title(f) do
    flags =
      Enum.join([
        if(f.dirty, do: " [+]", else: ""),
        if(f.read_only and f.kind != :list, do: " [RO]", else: ""),
        if(f.notice, do: " [#{f.notice}]", else: ""),
        if(f.label, do: "  #{f.label}", else: "")
      ])

    f.name <> flags
  end

  defp position(%{kind: :list, position: {line, _}, total: total}), do: "#{line + 1}/#{total}"

  defp position(%{position: {line, col}, total: total, top: top, rows: rows}) do
    where =
      cond do
        top == 0 and length(rows) >= total -> "All"
        top == 0 -> "Top"
        top + length(rows) >= total -> "Bot"
        true -> "#{div((line + 1) * 100, total)}%"
      end

    "#{line + 1}:#{col + 1}  #{where}"
  end
end
