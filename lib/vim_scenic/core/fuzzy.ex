defmodule VimScenic.Core.Fuzzy do
  @moduledoc """
  Fuzzy matching for the command bar and the pickers.

  A query matches a candidate when its characters appear in the candidate in
  order. Matches score higher when they are consecutive, start a word
  (`pane.split`, `split_vertical`, `lib/app.ex`), or sit near the start, so
  `psv` finds `pane.split_vertical` ahead of things that merely contain the
  letters. Case is ignored unless the query has a capital.
  """

  @type match :: %{item: term, score: integer, positions: [non_neg_integer]}

  @doc """
  The candidates that match, best first. `text` extracts the string to match
  from an item. An empty query matches everything, in the order given.
  """
  @spec filter([term], String.t(), (term -> String.t())) :: [match]
  def filter(items, query, text \\ & &1)

  def filter(items, "", _text), do: Enum.map(items, &%{item: &1, score: 0, positions: []})

  def filter(items, query, text) do
    exact_case? = query =~ ~r/\p{Lu}/u
    needle = query |> String.replace(" ", "") |> normalize(exact_case?) |> String.graphemes()

    items
    |> Enum.flat_map(fn item ->
      haystack = text.(item)

      case score(
             String.graphemes(haystack),
             String.graphemes(normalize(haystack, exact_case?)),
             needle
           ) do
        nil ->
          []

        {score, positions} ->
          [%{item: item, score: score - div(String.length(haystack), 8), positions: positions}]
      end
    end)
    |> Enum.sort_by(&(-&1.score))
  end

  defp normalize(string, true), do: string
  defp normalize(string, false), do: String.downcase(string)

  @doc false
  # Walk the candidate once, taking each query character at the first place
  # it can go, but preferring a word start when one is still ahead.
  def score(original, folded, needle) do
    original = List.to_tuple(original)
    folded = List.to_tuple(folded)
    do_score(original, folded, needle, 0, nil, 0, [])
  end

  defp do_score(_original, _folded, [], _from, _last, score, positions),
    do: {score, Enum.reverse(positions)}

  defp do_score(original, folded, [char | rest], from, last, score, positions) do
    size = tuple_size(folded)

    case find(folded, char, from, size) do
      nil ->
        nil

      first ->
        # a later word start with the same character beats a mid-word match,
        # unless taking the first keeps a run going
        at =
          cond do
            last != nil and first == last + 1 -> first
            boundary?(original, first) -> first
            true -> find_boundary(original, folded, char, first + 1, size) || first
          end

        # make sure the rest of the query still fits after `at`
        at = if fits?(folded, rest, at + 1, size), do: at, else: first

        bonus =
          cond do
            last != nil and at == last + 1 -> 12
            boundary?(original, at) -> 10
            true -> 1
          end

        gap = if last, do: min(at - last - 1, 6), else: min(at, 6)
        do_score(original, folded, rest, at + 1, at, score + bonus - gap, [at | positions])
    end
  end

  defp find(_folded, _char, from, size) when from >= size, do: nil

  defp find(folded, char, from, size),
    do: if(elem(folded, from) == char, do: from, else: find(folded, char, from + 1, size))

  defp find_boundary(_original, _folded, _char, from, size) when from >= size, do: nil

  defp find_boundary(original, folded, char, from, size) do
    if elem(folded, from) == char and boundary?(original, from) do
      from
    else
      find_boundary(original, folded, char, from + 1, size)
    end
  end

  defp fits?(_folded, [], _from, _size), do: true

  defp fits?(folded, [char | rest], from, size) do
    case find(folded, char, from, size) do
      nil -> false
      at -> fits?(folded, rest, at + 1, size)
    end
  end

  # The start of the string, the character after a separator, or a capital after a lower-case letter.
  defp boundary?(_original, 0), do: true

  defp boundary?(original, at) do
    previous = elem(original, at - 1)
    current = elem(original, at)

    previous in [".", "_", "-", "/", " ", ":"] or
      (current != String.downcase(current) and previous == String.downcase(previous) and
         previous != String.upcase(previous))
  end
end
