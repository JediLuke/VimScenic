defmodule VimScenic.TestHelpers.Screen do
  @moduledoc """
  The pixels that reached the screen, read back from the X server.

  Everything else the spex read is what a component told Scenic to draw. This
  reads what was painted, which is the only way to catch "it is in the graph,
  but in the wrong place, the wrong colour, or not there at all".

  A grab is the editor's window as raw RGB. Checks on it are relative (this
  cell is painted differently from that one) so they do not depend on a
  theme. `available?/0` says whether pixels can be read here at all: it needs
  an X display and python-xlib, which `scripts/xgrab.py` uses.
  """

  alias VimScenic.TestHelpers.Window

  @type color :: {0..255, 0..255, 0..255}
  @type shot :: %{width: pos_integer, height: pos_integer, data: binary}

  @doc "Whether the screen can be read on this machine."
  def available? do
    display() != nil and System.find_executable("python3") != nil and
      match?({_, 0}, System.cmd("python3", ["-c", "import Xlib"], stderr_to_stdout: true))
  end

  @doc "The editor's window as it is on screen now."
  @spec grab() :: shot
  def grab do
    path = Path.join(System.tmp_dir!(), "vsc_shot_#{System.unique_integer([:positive])}.ppm")
    script = Path.expand("scripts/xgrab.py")

    try do
      {out, status} =
        System.cmd("python3", [script, display(), path, "VimScenic"], stderr_to_stdout: true)

      if status != 0 or out =~ "no window", do: raise("could not read the screen: #{out}")
      <<"P6\n", rest::binary>> = File.read!(path)
      [size, rest] = String.split(rest, "\n", parts: 2)
      [w, h] = size |> String.split(" ") |> Enum.map(&String.to_integer/1)
      <<"255\n", data::binary>> = rest
      %{width: w, height: h, data: data}
    after
      File.rm(path)
    end
  end

  @doc """
  Ask the editor's window to close, the way a window manager does when its
  close button is clicked: a WM_DELETE_WINDOW message from the X server.
  """
  def request_close do
    script = Path.expand("scripts/xclose.py")
    {out, status} = System.cmd("python3", [script, display(), "VimScenic"], stderr_to_stdout: true)
    if status != 0, do: raise("could not ask the window to close: #{out}")
    :ok
  end

  @doc "Grab until `condition` holds for a grab, and return that grab. The driver paints after the graph changes."
  def await(condition, timeout \\ 4_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_await(condition, deadline)
  end

  @doc """
  The window once it has stopped changing: two grabs in a row that are
  pixel for pixel the same. The driver paints a moment after the graph
  changes, so a single grab can still show what was there before.
  """
  @spec settled(pos_integer) :: shot
  def settled(timeout \\ 3_000) do
    Process.sleep(60)
    do_settled(grab(), System.monotonic_time(:millisecond) + timeout)
  end

  defp do_settled(previous, deadline) do
    Process.sleep(50)
    shot = grab()

    cond do
      shot.data == previous.data -> shot
      System.monotonic_time(:millisecond) > deadline -> raise "the screen never stopped changing"
      true -> do_settled(shot, deadline)
    end
  end

  defp do_await(condition, deadline) do
    shot = grab()

    cond do
      condition.(shot) ->
        shot

      System.monotonic_time(:millisecond) > deadline ->
        raise "the screen never showed what was expected"

      true ->
        do_await(condition, deadline)
    end
  end

  @doc "One pixel."
  @spec pixel(shot, {number, number}) :: color
  def pixel(%{width: w, height: h, data: data}, {x, y}) do
    x = x |> round() |> max(0) |> min(w - 1)
    y = y |> round() |> max(0) |> min(h - 1)
    offset = (y * w + x) * 3
    <<_::binary-size(^offset), r, g, b, _::binary>> = data
    {r, g, b}
  end

  @doc "How many pixels of each colour a rectangle `{x, y, width, height}` holds."
  @spec colors(shot, {number, number, number, number}) :: %{color => pos_integer}
  def colors(shot, {x, y, w, h}) do
    for py <- trunc(y)..(trunc(y + h) - 1)//1, px <- trunc(x)..(trunc(x + w) - 1)//1, reduce: %{} do
      acc -> Map.update(acc, pixel(shot, {px, py}), 1, &(&1 + 1))
    end
  end

  @doc "The colour most of a rectangle is painted in."
  def background(shot, rect) do
    {color, _} = shot |> colors(rect) |> Enum.max_by(&elem(&1, 1))
    color
  end

  @doc """
  The colour a rectangle's glyph is drawn in: the pixel farthest from the
  background. Nil when nothing in the rectangle stands out from it.
  """
  def ink(shot, rect) do
    all = colors(shot, rect)
    {bg, _} = Enum.max_by(all, &elem(&1, 1))

    {color, far} =
      all |> Map.keys() |> Enum.map(&{&1, distance(&1, bg)}) |> Enum.max_by(&elem(&1, 1))

    if far > 40, do: color
  end

  @doc "What one character cell of a pane's text looks like: `%{background:, ink:}`."
  def cell(shot, pane, row, col) do
    rect = inset(Window.cell_rect(pane, row, col))
    %{background: background(shot, rect), ink: ink(shot, rect)}
  end

  @doc "How far apart two colours are (0 to about 441)."
  def distance({r1, g1, b1}, {r2, g2, b2}) do
    :math.sqrt((r1 - r2) ** 2 + (g1 - g2) ** 2 + (b1 - b2) ** 2)
  end

  @doc "Whether two colours are the same to the eye."
  def same?(a, b), do: distance(a, b) < 12

  # A cell's neighbours bleed into its edge pixels; look inside it.
  defp inset({x, y, w, h}), do: {x + 1, y + 1, w - 2, h - 2}

  defp display do
    case System.get_env("DISPLAY") do
      empty when empty in [nil, ""] -> nil
      display -> display
    end
  end
end
