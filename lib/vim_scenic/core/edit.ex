defmodule VimScenic.Core.Edit do
  @moduledoc """
  One replacement in a text: the range `[from, to)` becomes `text`.

  Applying an edit returns its inverse, which is what undo stores, and the
  position where the inserted text ends. `map/3` carries any other position
  across the edit, which is how every cursor that was not the one typing
  stays on the text it was on.
  """

  alias VimScenic.Core.Text

  @type t :: %{from: Text.pos(), to: Text.pos(), text: String.t()}

  @spec new(Text.pos(), Text.pos(), String.t()) :: t
  def new(from, to, text) when from <= to, do: %{from: from, to: to, text: text}
  def new(from, to, text), do: %{from: to, to: from, text: text}

  @spec insert(Text.pos(), String.t()) :: t
  def insert(at, text), do: %{from: at, to: at, text: text}

  @spec delete(Text.pos(), Text.pos()) :: t
  def delete(from, to), do: new(from, to, "")

  @doc "Apply an edit. Returns the new text, the inverse edit and where the insertion ends."
  @spec apply(Text.t(), t) :: {Text.t(), t, Text.pos()}
  def apply(%Text{} = text, %{from: from, to: to, text: ins}) do
    {l1, c1} = from = Text.clamp(text, from)
    {l2, c2} = to = Text.clamp(text, to)
    removed = Text.range(text, from, to)

    first = Text.line!(text, l1)
    last = if l2 == l1, do: first, else: Text.line!(text, l2)
    prefix = String.slice(first, 0, c1)
    suffix = String.slice(last, c2..-1//1)

    new_lines = :binary.split(prefix <> ins <> suffix, "\n", [:global])
    text = Text.replace_lines(text, l1, l2 - l1 + 1, new_lines)
    stop = end_of(from, ins)

    {text, %{from: from, to: stop, text: removed}, stop}
  end

  @doc "Where text inserted at `from` ends."
  @spec end_of(Text.pos(), String.t()) :: Text.pos()
  def end_of({l, c}, ins) do
    case :binary.split(ins, "\n", [:global]) do
      [one] -> {l, c + String.length(one)}
      many -> {l + length(many) - 1, String.length(List.last(many))}
    end
  end

  @doc """
  Carry a position across an edit.

  A position before the edit is unchanged. A position inside the replaced
  range lands on its start. A position after it moves by the size of the
  change. At the start of an insertion, `:right` affinity moves past the
  inserted text (a typing cursor) and `:left` stays before it (anything else).
  """
  @spec map(Text.pos(), t, :left | :right) :: Text.pos()
  def map(pos, %{from: from, to: to, text: ins}, affinity \\ :left) do
    stop = end_of(from, ins)

    cond do
      pos < from -> pos
      pos == from and (affinity == :left or from != to) -> from
      pos == from -> stop
      pos < to -> from
      true -> shift(pos, to, stop)
    end
  end

  defp shift({l, c}, {tl, tc}, {sl, sc}) when l == tl, do: {sl, sc + (c - tc)}
  defp shift({l, c}, {tl, _}, {sl, _}), do: {l + (sl - tl), c}
end
