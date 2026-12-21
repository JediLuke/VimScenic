defmodule VimScenic.GUI.Draw do
  @moduledoc """
  Drawing helpers shared by the components.
  """

  import Scenic.Primitives, only: [text: 3, rect: 3]

  @doc """
  Draw a string on the cell grid, its first character at pixel `x` on the row
  whose top is `y`.

  Scenic drops leading spaces when it draws text, so they are measured here
  and turned into an offset; without that, indented code slides to the left.
  """
  def string(graph, string, x, y, m, opts \\ []) do
    trimmed = String.trim_leading(string, " ")

    if trimmed == "" do
      graph
    else
      lead = String.length(string) - String.length(trimmed)
      text(graph, trimmed, [translate: {x + lead * m.char_w, y + m.baseline}] ++ opts)
    end
  end

  @doc """
  Make the drawing depend on `term`.

  Scenic records a graph's semantic metadata only when what the graph draws
  has changed. Metadata that says more than the picture does (how many lines
  a document has, the part of a command line scrolled out of sight) would
  go stale whenever it changed alone. This adds a primitive that paints
  nothing and whose position is a fingerprint of `term`, so that a change
  to `term` is a change to the drawing.
  """
  def stamp(graph, term) do
    rect(graph, {0, 0}, fill: {0, 0, 0, 0}, translate: {-1, -1 - :erlang.phash2(term, 1_000_000)})
  end
end
