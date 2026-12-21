defmodule VimScenic.GUI.Font do
  @moduledoc """
  The editor font's measurements.

  Everything on screen sits on a grid of cells one character wide and one
  line tall, so these few numbers decide where every pane, row and cursor
  goes.
  """

  @type t :: %{
          size: pos_integer,
          char_w: float,
          line_h: pos_integer,
          baseline: number,
          bar_h: pos_integer
        }

  @spec metrics() :: t
  def metrics do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        metrics = measure(Application.get_env(:vim_scenic, :font_size, 16))
        :persistent_term.put(__MODULE__, metrics)
        metrics

      metrics ->
        metrics
    end
  end

  defp measure(size) do
    {:ok, {Scenic.Assets.Static.Font, fm}} = Scenic.Assets.Static.meta(:mono)
    line_h = ceil(size * 1.35)
    ascent = FontMetrics.ascent(size, fm)
    descent = FontMetrics.descent(size, fm)

    %{
      size: size,
      char_w: FontMetrics.width("M", size, fm),
      line_h: line_h,
      # where the alphabetic baseline sits inside a row, text centred vertically
      baseline: (line_h + ascent + descent) / 2,
      # the menu bar sits above the grid and is a little taller than a row
      bar_h: line_h + 6
    }
  end

  @doc "How many whole cells fit in a window of `{width, height}` pixels."
  @spec cells({number, number}) :: {pos_integer, pos_integer}
  def cells({w, h}) do
    m = metrics()
    {max(trunc(w / m.char_w), 1), max(trunc(h / m.line_h), 1)}
  end

  @doc """
  A pixel as a point on the grid, fractions of a cell included, when the
  grid starts `top` pixels down the window. A row below zero is above the
  grid: on the menu bar.
  """
  @spec point({number, number}, number) :: {float, float}
  def point({x, y}, top \\ 0) do
    m = metrics()
    {x / m.char_w, (y - top) / m.line_h}
  end

  @doc "How far down the window the grid starts: the height of the menu bar while it is shown."
  @spec top(boolean) :: non_neg_integer
  def top(true), do: metrics().bar_h
  def top(false), do: 0
end
