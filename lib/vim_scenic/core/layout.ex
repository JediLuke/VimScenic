defmodule VimScenic.Core.Layout do
  @moduledoc """
  The arrangement of panes: a split tree, an optional dock on the left, and
  which pane has focus.

      tree :: {:leaf, pane} | {:split, :row | :column, ratio, tree, tree}

  A `:row` split puts its children side by side, a `:column` split stacks
  them. Geometry is in character cells, so every pane is a whole number of
  rows and columns. Everything here is a pure function of the layout and the
  size of the window.
  """

  defstruct tree: nil, dock: nil, focus: nil, history: []

  @type pane :: term
  @type tree :: {:leaf, pane} | {:split, :row | :column, float, tree, tree}
  @type rect :: {x :: integer, y :: integer, w :: integer, h :: integer}
  @type t :: %__MODULE__{}

  @min_cols 6
  @min_rows 2

  @spec new(pane) :: t
  def new(pane), do: %__MODULE__{tree: {:leaf, pane}, focus: pane, history: [pane]}

  @doc "Every pane, the dock first, then the tree left to right, top to bottom."
  @spec panes(t) :: [pane]
  def panes(%__MODULE__{tree: tree, dock: dock}) do
    if(dock, do: [dock.pane], else: []) ++ leaves(tree)
  end

  @doc "The panes in the split tree, without the dock."
  @spec main_panes(t) :: [pane]
  def main_panes(%__MODULE__{tree: tree}), do: leaves(tree)

  defp leaves({:leaf, pane}), do: [pane]
  defp leaves({:split, _, _, a, b}), do: leaves(a) ++ leaves(b)

  @spec member?(t, pane) :: boolean
  def member?(layout, pane), do: pane in panes(layout)

  @spec dock?(t, pane) :: boolean
  def dock?(%__MODULE__{dock: %{pane: pane}}, pane), do: true
  def dock?(_layout, _pane), do: false

  @doc "Give focus to a pane. Focus history is most recent first."
  @spec focus(t, pane) :: t
  def focus(%__MODULE__{} = layout, pane) do
    if member?(layout, pane) do
      %{layout | focus: pane, history: [pane | List.delete(layout.history, pane)]}
    else
      layout
    end
  end

  @doc """
  Split `pane`, putting `new` after it: to the right for `:row`, below for
  `:column`. The new pane takes focus.
  """
  @spec split(t, pane, :row | :column, pane, float) :: t
  def split(%__MODULE__{} = layout, pane, direction, new, ratio \\ 0.5) do
    tree = replace(layout.tree, pane, {:split, direction, ratio, {:leaf, pane}, {:leaf, new}})
    focus(%{layout | tree: tree}, new)
  end

  @doc "Whether splitting `pane` would leave both halves usable at this window size."
  @spec room?(t, pane, :row | :column, {integer, integer}) :: boolean
  def room?(layout, pane, direction, size) do
    case rects(layout, size)[pane] do
      {_, _, w, _h} when direction == :row -> div(w - 1, 2) >= @min_cols
      {_, _, _w, h} -> div(h, 2) >= @min_rows
      nil -> false
    end
  end

  @doc """
  Remove a pane. Its sibling takes the space, and focus goes to the most
  recently focused pane that is left. Removing the last pane of the tree is
  refused with `:last`.
  """
  @spec close(t, pane) :: {:ok, t} | {:error, :last | :unknown}
  def close(%__MODULE__{dock: %{pane: pane}} = layout, pane) do
    {:ok, refocus(%{layout | dock: nil}, pane)}
  end

  def close(%__MODULE__{tree: {:leaf, pane}}, pane), do: {:error, :last}

  def close(%__MODULE__{} = layout, pane) do
    if pane in leaves(layout.tree) do
      {:ok, refocus(%{layout | tree: remove(layout.tree, pane)}, pane)}
    else
      {:error, :unknown}
    end
  end

  defp refocus(layout, closed) do
    history = List.delete(layout.history, closed)

    focus =
      if layout.focus == closed, do: List.first(history) || hd(panes(layout)), else: layout.focus

    %{layout | history: history, focus: focus}
  end

  @doc "Close every pane in the tree but this one. The dock stays."
  @spec only(t, pane) :: t
  def only(%__MODULE__{} = layout, pane) do
    if pane in leaves(layout.tree) do
      keep = [pane | if(layout.dock, do: [layout.dock.pane], else: [])]

      %{
        layout
        | tree: {:leaf, pane},
          focus: pane,
          history: Enum.filter(layout.history, &(&1 in keep))
      }
    else
      layout
    end
  end

  @doc "Open the dock on the left with a pane in it."
  @spec open_dock(t, pane, pos_integer) :: t
  def open_dock(%__MODULE__{} = layout, pane, width \\ 32) do
    %{layout | dock: %{pane: pane, width: width}}
  end

  defp replace({:leaf, pane}, pane, with), do: with
  defp replace({:leaf, _} = leaf, _pane, _with), do: leaf

  defp replace({:split, dir, ratio, a, b}, pane, with) do
    {:split, dir, ratio, replace(a, pane, with), replace(b, pane, with)}
  end

  defp remove({:split, _, _, {:leaf, pane}, other}, pane), do: other
  defp remove({:split, _, _, other, {:leaf, pane}}, pane), do: other

  defp remove({:split, dir, ratio, a, b}, pane),
    do: {:split, dir, ratio, remove(a, pane), remove(b, pane)}

  defp remove(leaf, _pane), do: leaf

  @doc """
  The rectangle of every pane, in cells, for a window of `{cols, rows}`.

  A `:row` split leaves one column between its children for a separator, and
  so does the dock.
  """
  @spec rects(t, {integer, integer}) :: %{pane => rect}
  def rects(%__MODULE__{tree: tree, dock: dock}, {cols, rows}) do
    case dock do
      nil ->
        place(tree, {0, 0, cols, rows}, %{})

      %{pane: pane, width: width} ->
        width = width |> min(cols - @min_cols - 1) |> max(0)
        place(tree, {width + 1, 0, max(cols - width - 1, 0), rows}, %{pane => {0, 0, width, rows}})
    end
  end

  defp place({:leaf, pane}, rect, acc), do: Map.put(acc, pane, rect)

  defp place({:split, :row, ratio, a, b}, {x, y, w, h}, acc) do
    left = max(round((w - 1) * ratio), 0)
    acc = place(a, {x, y, left, h}, acc)
    place(b, {x + left + 1, y, max(w - left - 1, 0), h}, acc)
  end

  defp place({:split, :column, ratio, a, b}, {x, y, w, h}, acc) do
    top = max(round(h * ratio), 0)
    acc = place(a, {x, y, w, top}, acc)
    place(b, {x, y + top, w, max(h - top, 0)}, acc)
  end

  @doc """
  The pane next to `pane` in a direction: the nearest one whose side faces
  it, preferring the one that shares the most of the edge, then the lower id.
  """
  @spec neighbor(%{pane => rect}, pane, :left | :right | :up | :down) :: pane | nil
  def neighbor(rects, pane, direction) do
    case rects[pane] do
      nil ->
        nil

      me ->
        rects
        |> Enum.reject(fn {id, _} -> id == pane end)
        |> Enum.map(fn {id, rect} ->
          {id, gap(me, rect, direction), overlap(me, rect, direction)}
        end)
        |> Enum.filter(fn {_, gap, overlap} -> gap != nil and overlap > 0 end)
        |> Enum.sort_by(fn {id, gap, overlap} -> {gap, -overlap, id} end)
        |> case do
          [{id, _, _} | _] -> id
          [] -> nil
        end
    end
  end

  # Distance from my edge to the other pane's facing edge, or nil when the
  # other pane is not on that side.
  defp gap({x, _, _, _}, {ox, _, ow, _}, :left), do: if(ox + ow <= x, do: x - (ox + ow))
  defp gap({x, _, w, _}, {ox, _, _, _}, :right), do: if(ox >= x + w, do: ox - (x + w))
  defp gap({_, y, _, _}, {_, oy, _, oh}, :up), do: if(oy + oh <= y, do: y - (oy + oh))
  defp gap({_, y, _, h}, {_, oy, _, _}, :down), do: if(oy >= y + h, do: oy - (y + h))

  defp overlap({_, y, _, h}, {_, oy, _, oh}, dir) when dir in [:left, :right] do
    min(y + h, oy + oh) - max(y, oy)
  end

  defp overlap({x, _, w, _}, {ox, _, ow, _}, _dir), do: min(x + w, ox + ow) - max(x, ox)

  @doc "The pane whose rectangle contains a cell."
  @spec pane_at(%{pane => rect}, {integer, integer}) :: pane | nil
  def pane_at(rects, {cx, cy}) do
    Enum.find_value(rects, fn {id, {x, y, w, h}} ->
      if cx >= x and cx < x + w and cy >= y and cy < y + h, do: id
    end)
  end

  @doc "The pane after or before `pane` in reading order."
  @spec cycle(t, pane, 1 | -1) :: pane
  def cycle(layout, pane, step) do
    all = panes(layout)
    index = Enum.find_index(all, &(&1 == pane)) || 0
    Enum.at(all, Integer.mod(index + step, length(all)))
  end
end
