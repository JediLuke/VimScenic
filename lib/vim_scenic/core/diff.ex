defmodule VimScenic.Core.Diff do
  @moduledoc """
  Line alignment for a side-by-side diff.

  `align/2` compares two lists of lines and says, for each side, which lines
  to colour and where to leave blank filler rows so that unchanged lines sit
  on the same row in both panes.

  Fillers are recorded as "this many blank rows before line N". Where one
  side replaced lines with a different number of lines, the paired lines are
  `:changed` and the surplus is `:added` or `:removed`.
  """

  @type side :: %{fill: %{non_neg_integer => pos_integer}, line_bg: %{non_neg_integer => atom}}
  @type t :: %{left: side, right: side, hunks: [%{left: non_neg_integer, right: non_neg_integer}]}

  @spec align([String.t()], [String.t()]) :: t
  def align(left_lines, right_lines) do
    empty = %{fill: %{}, line_bg: %{}}

    {left, right, hunks, _, _} =
      left_lines
      |> List.myers_difference(right_lines)
      |> pair()
      |> Enum.reduce({empty, empty, [], 0, 0}, fn
        {:eq, n}, {left, right, hunks, l, r} ->
          {left, right, hunks, l + n, r + n}

        {:change, removed, added}, {left, right, hunks, l, r} ->
          paired = min(removed, added)

          left =
            left
            |> mark(l, paired, :changed)
            |> mark(l + paired, removed - paired, :removed)
            |> fill(l + removed, added - removed)

          right =
            right
            |> mark(r, paired, :changed)
            |> mark(r + paired, added - paired, :added)
            |> fill(r + added, removed - added)

          {left, right, [%{left: l, right: r} | hunks], l + removed, r + added}
      end)

    %{left: left, right: right, hunks: Enum.reverse(hunks)}
  end

  # Turn the edit script into runs of equal lines and changes, a change being
  # a deletion, an insertion, or one followed by the other.
  defp pair(script) do
    script
    |> Enum.map(fn {kind, lines} -> {kind, length(lines)} end)
    |> do_pair()
  end

  defp do_pair([]), do: []
  defp do_pair([{:eq, n} | rest]), do: [{:eq, n} | do_pair(rest)]
  defp do_pair([{:del, d}, {:ins, i} | rest]), do: [{:change, d, i} | do_pair(rest)]
  defp do_pair([{:ins, i}, {:del, d} | rest]), do: [{:change, d, i} | do_pair(rest)]
  defp do_pair([{:del, d} | rest]), do: [{:change, d, 0} | do_pair(rest)]
  defp do_pair([{:ins, i} | rest]), do: [{:change, 0, i} | do_pair(rest)]

  defp mark(side, _from, count, _bg) when count <= 0, do: side

  defp mark(side, from, count, bg) do
    %{side | line_bg: Enum.reduce(from..(from + count - 1), side.line_bg, &Map.put(&2, &1, bg))}
  end

  defp fill(side, _before, count) when count <= 0, do: side

  defp fill(side, before, count),
    do: %{side | fill: Map.update(side.fill, before, count, &(&1 + count))}

  @doc "The start of the next hunk after `line` on a side, or the previous one before it."
  @spec next_hunk(t, :left | :right, non_neg_integer, 1 | -1) :: non_neg_integer | nil
  def next_hunk(%{hunks: hunks}, side, line, 1),
    do: hunks |> Enum.map(& &1[side]) |> Enum.find(&(&1 > line))

  def next_hunk(%{hunks: hunks}, side, line, -1),
    do: hunks |> Enum.map(& &1[side]) |> Enum.reverse() |> Enum.find(&(&1 < line))
end
