defmodule VimScenic.Core.Frame do
  @moduledoc """
  What one pane shows of a buffer: the visible rows and nothing else.

  A frame is self-contained. It carries the rows on screen with their
  decorations, the cursor and selection as they fall on those rows, and the
  few facts a status line needs. Its size depends on the size of the pane,
  never on the size of the document, which is what keeps typing in a large
  file cheap: an edit costs the edit plus one frame per pane showing it.

  Columns in a frame are display columns, measured from the left edge of the
  pane: tabs are already expanded and horizontal scroll already applied.
  """

  alias VimScenic.Core.{Buffer, Cells, Text, VimRegex}

  @type row :: %{
          line: non_neg_integer | nil,
          text: String.t(),
          spans: [{non_neg_integer, pos_integer, atom}],
          bg: atom | nil,
          sel: {non_neg_integer, non_neg_integer} | nil,
          matches: [{non_neg_integer, pos_integer}]
        }

  @type t :: %{
          revision: non_neg_integer,
          top: non_neg_integer,
          left: non_neg_integer,
          total: pos_integer,
          gutter: non_neg_integer,
          rows: [row],
          cursor:
            %{
              row: non_neg_integer,
              col: non_neg_integer,
              line: non_neg_integer,
              column: non_neg_integer
            }
            | nil,
          visual: :char | :line | :block | nil,
          insert: boolean,
          dirty: boolean,
          read_only: boolean
        }

  @doc """
  Build the frame for one view.

  `opts[:decorate]` is a function from `{line_number, text}` to `{spans,
  background}` for that line; spans are `{col, length, class}` in grapheme
  columns. `opts[:gutter]` turns line numbers off when false.
  """
  @spec build(Buffer.t(), term, keyword) :: t
  def build(%Buffer{} = buf, view_id, opts \\ []) do
    v = Map.fetch!(buf.views, view_id)
    decorate = Keyword.get(opts, :decorate, fn _line, _text -> {[], nil} end)
    tab = Buffer.option(buf, "tabstop")
    total = Text.line_count(buf.text)
    selection = selection(v, buf, tab)
    found = found(buf, v)

    rows =
      buf.text
      |> Text.slice(v.top, v.rows)
      |> Enum.with_index(v.top)
      |> Enum.flat_map(fn {text, l} ->
        count = if l > v.top, do: Map.get(v.fill, l, 0), else: min(v.lead, Map.get(v.fill, l, 0))
        fillers = List.duplicate(filler(), count)
        fillers ++ [row(text, l, v, tab, Map.get(found, l, []), selection, decorate)]
      end)
      |> Enum.take(v.rows)

    {cl, cc} = v.cursor

    cursor =
      case Enum.find_index(rows, &(&1.line == cl)) do
        nil ->
          nil

        index ->
          col = display_col(Text.line!(buf.text, cl), cc, tab) - v.left
          if col >= 0 and col <= v.cols, do: %{row: index, col: col, line: cl, column: cc}
      end

    %{
      revision: buf.revision,
      top: v.top,
      left: v.left,
      total: total,
      gutter: if(Keyword.get(opts, :gutter, true), do: gutter_width(total), else: 0),
      rows: rows,
      cursor: cursor,
      position: {cl, cc},
      visual: v.visual && v.visual.type,
      insert: v.insert,
      dirty: Buffer.dirty?(buf),
      read_only: buf.read_only
    }
  end

  @doc "Width of the line-number gutter in cells, including the space after the number."
  @spec gutter_width(pos_integer) :: pos_integer
  def gutter_width(total), do: max(length(Integer.digits(total)), 3) + 1

  defp filler, do: %{line: nil, text: "", spans: [], bg: :filler, sel: nil, matches: []}

  # What the last search matches in the lines shown, by line. Looking is
  # given up after 'redrawtime', and nothing is highlighted then.
  defp found(%Buffer{pattern: nil}, _v), do: %{}

  defp found(buf, v) do
    deadline = System.monotonic_time(:millisecond) + Buffer.option(buf, "redrawtime")
    context = buf |> Buffer.regex_context(v) |> Map.put(:deadline, deadline)
    VimRegex.highlights(buf.pattern, buf.text, {v.top, v.top + v.rows - 1}, context)
  end

  defp row(text, l, v, tab, matches, selection, decorate) do
    {spans, bg} = decorate.(l, text)
    tabs? = String.contains?(text, "\t")
    col = if tabs?, do: &display_col(text, &1, tab), else: & &1
    shown = if tabs?, do: expand_tabs(text, tab), else: text
    len = String.length(text)

    %{
      line: l,
      text: String.slice(shown, v.left, v.cols),
      spans: clip_all(spans, col, v),
      bg: bg,
      sel:
        case row_selection(selection, l, len) do
          {:block, left, :eol} -> clip_sel({:cells, left, max(col.(len) + 1, left + 1)}, col, v)
          {:block, left, right} -> clip_sel({:cells, left, right + 1}, col, v)
          cols -> clip_sel(cols, col, v)
        end,
      matches:
        for(
          {c, n, _} <- clip_all(Enum.map(matches, fn {c, n} -> {c, n, nil} end), col, v),
          do: {c, n}
        )
    }
  end

  # The selected grapheme columns of line `l`: `{from, to}` with `to`
  # exclusive. A selected line end counts as one extra column, so an empty
  # selected line still shows.
  defp row_selection(nil, _l, _len), do: nil

  defp row_selection(%{type: :line, from: {fl, _}, to: {tl, _}}, l, len) do
    if l >= fl and l <= tl, do: {0, len + 1}
  end

  defp row_selection(%{type: :block, from: {fl, _}, to: {tl, _}} = block, l, _len) do
    if l >= fl and l <= tl, do: {:block, block.left, block.right}
  end

  defp row_selection(%{type: :char, from: {fl, fc}, to: {tl, tc}}, l, len) do
    cond do
      l < fl or l > tl -> nil
      fl == tl -> {fc, tc + 1}
      l == fl -> {fc, len + 1}
      l == tl -> {0, tc + 1}
      true -> {0, len + 1}
    end
  end

  defp selection(%{visual: nil}, _buf, _tab), do: nil

  # a block is the screen columns between its corners, on every line of it;
  # after `$` each line is selected to its end
  defp selection(%{visual: %{type: :block, anchor: anchor}, cursor: cursor} = v, buf, tab) do
    {{l1, c1}, {l2, c2}} = if anchor <= cursor, do: {anchor, cursor}, else: {cursor, anchor}
    {s1, e1} = Cells.span(Text.line!(buf.text, l1), c1, tab)
    {s2, e2} = Cells.span(Text.line!(buf.text, l2), c2, tab)

    # ('selection' exclusive: the column of the lower corner is not part
    # of the block, where that corner is the one to the right)
    edge = if e2 > e1 and exclusive?(buf) and s2 - 1 >= e1, do: s2 - 1, else: max(e1, e2)
    right = if v.want == :eol, do: :eol, else: edge
    %{type: :block, from: {l1, 0}, to: {l2, 0}, left: min(s1, s2), right: right}
  end

  defp selection(%{visual: %{type: type, anchor: anchor}, cursor: cursor}, buf, _tab) do
    {from, to} = if anchor <= cursor, do: {anchor, cursor}, else: {cursor, anchor}

    # (... and of a selection by characters, the character at its later end
    # is not part of it)
    to =
      case to do
        _ when type != :char or from == to ->
          to

        {l, c} when c > 0 ->
          if exclusive?(buf), do: {l, c - 1}, else: to

        {l, 0} when l > 0 ->
          if exclusive?(buf), do: {l - 1, Text.line_len(buf.text, l - 1)}, else: to

        _ ->
          to
      end

    %{type: type, from: from, to: to}
  end

  defp exclusive?(buf), do: Buffer.option(buf, "selection") == "exclusive"

  defp clip_sel(nil, _col, _v), do: nil

  # (already in screen columns: a block)
  defp clip_sel({:cells, a, b}, _col, v) do
    a = max(a - v.left, 0)
    b = min(b - v.left, v.cols)
    if b > a, do: {a, b}
  end

  defp clip_sel({from, to}, col, v) do
    a = max(col.(from) - v.left, 0)
    b = min(col.(to) - v.left, v.cols)
    if b > a, do: {a, b}
  end

  # Convert `{col, length, class}` spans to display columns inside the view.
  defp clip_all(spans, col, v) do
    Enum.flat_map(spans, fn {c, n, class} ->
      a = max(col.(c) - v.left, 0)
      b = min(col.(c + n) - v.left, v.cols)
      if b > a, do: [{a, b - a, class}], else: []
    end)
  end

  @doc "The display column of grapheme column `c` on a line, with tabs expanded."
  @spec display_col(String.t(), non_neg_integer, pos_integer) :: non_neg_integer
  def display_col(line, c, tab) do
    if String.contains?(line, "\t") do
      line
      |> String.graphemes()
      |> Enum.take(c)
      |> Enum.reduce(0, fn
        "\t", at -> at + tab - rem(at, tab)
        _, at -> at + 1
      end)
    else
      c
    end
  end

  @doc "The grapheme column at display column `d` on a line: the inverse of `display_col/3`."
  @spec grapheme_col(String.t(), non_neg_integer, pos_integer) :: non_neg_integer
  def grapheme_col(line, d, tab) do
    if String.contains?(line, "\t") do
      line
      |> String.graphemes()
      |> Enum.reduce_while({0, 0}, fn g, {at, i} ->
        next = if g == "\t", do: at + tab - rem(at, tab), else: at + 1
        if next > d, do: {:halt, {at, i}}, else: {:cont, {next, i + 1}}
      end)
      |> elem(1)
    else
      d
    end
  end

  defp expand_tabs(line, tab) do
    line
    |> String.graphemes()
    |> Enum.reduce({[], 0}, fn
      "\t", {acc, at} ->
        pad = tab - rem(at, tab)
        {[String.duplicate(" ", pad) | acc], at + pad}

      g, {acc, at} ->
        {[g | acc], at + 1}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> IO.iodata_to_binary()
  end
end
