defmodule VimScenic.Core.Jumps do
  @moduledoc """
  The jump list of a window: the places jumps were made from, oldest
  first, and where in it the window is. Vim's `setpcmark`,
  `cleanup_jumplist` and `get_jumplist`, with no editor behind them.

  A place is `%{at: {line, column}, file: file}`. `file` is nil for the
  buffer the list is kept with, and whatever names another one otherwise:
  the list belongs to a window, which may have shown several.

  The index is from 0 to the length of the list. At the length, the window
  is past the newest place: it has not gone back yet.
  """

  @type place :: %{at: {non_neg_integer, non_neg_integer}, file: term}
  @type t :: [place]

  @size 100

  @doc "How many places a list keeps (Vim's JUMPLISTSIZE)."
  @spec size() :: pos_integer
  def size, do: @size

  @doc """
  Add the place a jump is made from. The window is then past the newest
  place. With `stack?` (`'jumpoptions'` has `stack`), what lay after the
  place the window had gone back to is dropped first, as a browser's
  history does. A full list loses its oldest place.
  """
  @spec push(t, non_neg_integer, place, boolean) :: {t, non_neg_integer}
  def push(jumps, index, place, stack?) do
    jumps = if stack? and index < length(jumps) - 1, do: Enum.take(jumps, index + 1), else: jumps
    jumps = jumps ++ [place]
    jumps = if length(jumps) > @size, do: tl(jumps), else: jumps
    {jumps, length(jumps)}
  end

  @doc """
  Take out the places that say the same as a later one: the same line of
  the same file. With `stack?` only a place right before its like goes.
  And when the window is past the newest place and that place is the line
  the cursor is on (`here`, in the list's own buffer), it goes too: a jump
  back to where one already is would be no jump.
  """
  @spec cleanup(t, non_neg_integer, non_neg_integer, boolean) :: {t, non_neg_integer}
  def cleanup(jumps, index, here, stack?) do
    length = length(jumps)
    lines = Enum.map(jumps, &{&1.file, elem(&1.at, 0)})

    {kept, index} =
      jumps
      |> Enum.with_index()
      |> Enum.reduce({[], index}, fn {place, from}, {kept, index} ->
        # the window's place in the list moves up with the places before it
        index = if index == from, do: length(kept), else: index
        later = Enum.find_index(Enum.drop(lines, from + 1), &(&1 == Enum.at(lines, from)))

        drop? =
          case later do
            nil -> false
            0 -> true
            _ -> not stack?
          end

        {if(drop?, do: kept, else: [place | kept]), index}
      end)

    kept = Enum.reverse(kept)
    index = if index == length, do: length(kept), else: index

    case List.last(kept) do
      %{file: nil, at: {^here, _}} when index == length(kept) ->
        {Enum.drop(kept, -1), index - 1}

      _ ->
        {kept, index}
    end
  end

  @doc """
  Go `count` places along the list (back when negative): `CTRL-O` and
  `CTRL-I`. `:ok` and the place gone to, or `:none` when the list does not
  reach that far; either way the list and the index as they then are (the
  list is tidied even when nothing is gone to). `now` is where the cursor
  is: the first step back from past the newest place adds it to the list,
  so that there is a way forward again (`added?` says it was).
  """
  @spec move(t, non_neg_integer, integer, place, boolean) ::
          {:ok, place, t, non_neg_integer, added? :: boolean}
          | {:none, t, non_neg_integer, added? :: boolean}
  def move(jumps, index, count, now, stack?) do
    {line, _} = now.at
    {jumps, index} = cleanup(jumps, index, line, stack?)

    cond do
      jumps == [] ->
        {:none, jumps, index, false}

      index + count < 0 or index + count >= length(jumps) ->
        {:none, jumps, index, false}

      # past the newest place: where the cursor is goes on the list, and
      # is the place that is stepped over
      index == length(jumps) ->
        {jumps, index} = push(jumps, index, now, stack?)

        # (a full list lost its oldest place to make room, and may now be
        # too short for the count)
        if index - 1 + count < 0,
          do: {:none, jumps, index - 1, true},
          else: {:ok, Enum.at(jumps, index - 1 + count), jumps, index - 1 + count, true}

      true ->
        {:ok, Enum.at(jumps, index + count), jumps, index + count, false}
    end
  end

  @doc """
  Take out every place that is in `file`: its buffer is gone, and
  `'jumpoptions'` has `clean`. The window stays at the place it was at.
  """
  @spec forget(t, non_neg_integer, term) :: {t, non_neg_integer}
  def forget(jumps, index, file) do
    before = jumps |> Enum.take(index) |> Enum.count(&(&1.file == file))
    {Enum.reject(jumps, &(&1.file == file)), index - before}
  end

  @doc """
  Go `count` places along a change list of `length` places from `index`
  (back when negative): `g;` and `g,`. The new index, which stops at
  either end, or `:start` or `:end` when it is there already, or `:empty`.
  """
  @spec change(non_neg_integer, non_neg_integer, integer) ::
          {:ok, non_neg_integer} | :start | :end | :empty
  def change(0, _index, _count), do: :empty

  def change(length, index, count) do
    cond do
      index + count < 0 -> if index == 0, do: :start, else: {:ok, 0}
      index + count >= length -> if index == length - 1, do: :end, else: {:ok, length - 1}
      true -> {:ok, index + count}
    end
  end
end
