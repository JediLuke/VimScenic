defmodule VimScenic.Core.Cells do
  @moduledoc """
  Screen columns.

  A position in a line is a grapheme index, but where it is drawn depends on
  the tabs before it. The column the cursor aims for when it moves up and
  down (`curswant` in Vim) is a screen column, and so is the count of `|`.

  Every grapheme but a tab is one cell wide here; double-width characters
  come with step 4.3 of the parity plan.
  """

  @doc """
  The first and last cell of the grapheme at `col`. Past the end of the line
  both are the cell after the last one.
  """
  @spec span(String.t(), non_neg_integer, pos_integer) :: {non_neg_integer, non_neg_integer}
  def span(line, col, tab) do
    if String.contains?(line, "\t") do
      line |> String.graphemes() |> walk(col, 0, tab)
    else
      at = min(col, String.length(line))
      {at, at}
    end
  end

  defp walk([], _col, at, _tab), do: {at, at}
  defp walk([g | _], 0, at, tab), do: {at, at + width(g, at, tab) - 1}
  defp walk([g | rest], col, at, tab), do: walk(rest, col - 1, at + width(g, at, tab), tab)

  @doc """
  The grapheme drawn at `cell`: the index of the one whose cells include it,
  or the length of the line when the line stops short of it.
  """
  @spec col(String.t(), non_neg_integer, pos_integer) :: non_neg_integer
  def col(line, cell, tab) do
    if String.contains?(line, "\t") do
      line |> String.graphemes() |> find(cell, 0, 0, tab)
    else
      min(cell, String.length(line))
    end
  end

  defp find([], _cell, _at, i, _tab), do: i

  defp find([g | rest], cell, at, i, tab) do
    next = at + width(g, at, tab)
    if cell < next, do: i, else: find(rest, cell, next, i + 1, tab)
  end

  @doc """
  The cell a cursor at `col` aims for when it next moves up or down. On a
  tab that is the tab's last cell, where the cursor is drawn, unless
  `start?` (insert mode, where it is drawn at the tab's first cell).
  """
  @spec want(String.t(), non_neg_integer, pos_integer, boolean) :: non_neg_integer
  def want(line, col, tab, start? \\ false) do
    {first, last} = span(line, col, tab)
    if start?, do: first, else: last
  end

  defp width("\t", at, tab), do: tab - rem(at, tab)
  defp width(_g, _at, _tab), do: 1
end
