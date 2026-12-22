defmodule VimScenic.Sim do
  @moduledoc """
  A one-buffer editor with no processes: the Vim interpreter feeding a buffer,
  with registers and the last search kept in a map.

  Tests write a text with `|` in front of the cursor, feed keys in Vim
  notation and compare against another marked text:

      assert Sim.run("|one two", "dw") == "|two"

  This covers the grammar. Everything that needs more than one buffer goes
  through the real runtime instead.
  """

  alias VimScenic.Core.{Buffer, Ex, Keymap, Keys, Text, Vim}

  defstruct buf: nil, vim: nil, registers: %{}, search: nil, errors: [], messages: []

  @view :sim

  @doc "Run keys against a marked text and return the marked result."
  def run(marked, keys, opts \\ []), do: marked |> start(opts) |> keys(keys) |> render()

  def start(fixture, opts \\ [])

  # `{lines, cursor}` is for a text that may itself contain a `|`.
  def start({lines, cursor}, opts) when is_list(lines) do
    # `:options` are the buffer's option values, by name; without them the
    # buffer has the values most tests are written against (`VimScenic.House`)
    options = Map.new(opts[:options] || VimScenic.House.options())
    buf = lines |> Text.new() |> Buffer.new(blank: false, options: options)

    buf =
      Buffer.attach(buf, @view, rows: opts[:rows] || 20, cols: opts[:cols] || 80, cursor: cursor)

    %__MODULE__{buf: buf, vim: Vim.new(), registers: opts[:registers] || %{}}
  end

  def start(marked, opts) when is_binary(marked) do
    {text, cursor} = unmark(marked)
    start({String.split(text, "\n"), cursor}, opts)
  end

  def keys(%__MODULE__{} = sim, string) do
    string |> Keys.parse() |> Enum.reduce(sim, &key(&2, &1))
  end

  defp key(sim, key) do
    # the bindings VimScenic ships with are part of how it answers a key:
    # `Y` is `y$` by one of them, as it is in Neovim
    {vim, cmds} = Vim.feed(sim.vim, key, %{search: sim.search, keymaps: [Keymap.default()]})
    sim = %{sim | vim: vim}

    {sim, ok?} =
      Enum.reduce_while(cmds, {sim, true}, fn cmd, {sim, _} ->
        case exec(sim, cmd) do
          {:ok, sim} -> {:cont, {sim, true}}
          {:error, sim} -> {:halt, {sim, false}}
        end
      end)

    %{sim | vim: if(ok?, do: Vim.succeeded(sim.vim), else: Vim.failed(sim.vim))}
  end

  defp exec(sim, {:buf, cmd, register}) do
    {buf, receipt} = Buffer.apply(sim.buf, @view, cmd)
    sim = %{sim | buf: buf}

    sim =
      case receipt.register do
        nil ->
          sim

        value ->
          %{
            sim
            | registers: sim.registers |> Map.put(register || "\"", value) |> Map.put("\"", value)
          }
      end

    sim = if receipt.search, do: %{sim | search: receipt.search}, else: sim
    sim = if receipt.visual, do: %{sim | vim: Vim.visual(sim.vim, receipt.visual)}, else: sim
    sim = if receipt.redo, do: %{sim | vim: Vim.redo_with(sim.vim, receipt.redo)}, else: sim
    sim = if receipt.untyped, do: %{sim | vim: Vim.untyped(sim.vim)}, else: sim
    sim = if receipt.message, do: %{sim | messages: [receipt.message | sim.messages]}, else: sim

    case receipt.error do
      nil -> {:ok, sim}
      error -> {:error, %{sim | errors: [error | sim.errors]}}
    end
  end

  defp exec(sim, {:paste, where, register, count}) do
    exec(sim, {:buf, {:paste, where, sim.registers[register || "\""], count}, nil})
  end

  defp exec(sim, {:insert_register, register}) do
    case sim.registers[register] do
      nil -> {:ok, sim}
      %{text: text} -> exec(sim, {:buf, {:insert_text, text}, nil})
    end
  end

  defp exec(sim, {:search, %{source: _} = again, dir}),
    do: {:ok, %{sim | search: Map.put(again, :dir, dir)}}

  defp exec(sim, {:search, source, dir}), do: {:ok, %{sim | search: %{source: source, dir: dir}}}

  defp exec(sim, {:prompt, :ex, text}) do
    case Ex.parse(text) do
      {:ok, %{name: "", range: {a, _}}} ->
        exec(sim, {:buf, {:move, {:line, line(sim, a)}, nil}, nil})

      {:ok, %{command: {:vim, "substitute"}, range: range, arg: arg}} ->
        case Ex.substitute(arg) do
          {:ok, {pattern, replacement, flags}} ->
            exec(sim, {:buf, {:substitute, range, pattern, replacement, flags}, nil})

          {:error, message} ->
            {:error, %{sim | errors: [message | sim.errors]}}
        end

      {:ok, %{command: {:vim, "nohlsearch"}}} ->
        exec(sim, {:buf, {:set_pattern, nil}, nil})

      other ->
        {:error, %{sim | errors: ["unsupported in Sim: #{inspect(other)}" | sim.errors]}}
    end
  end

  defp exec(sim, {:unsupported, what}) do
    {:error, %{sim | errors: [what <> " not in this version" | sim.errors]}}
  end

  defp exec(sim, _other), do: {:ok, sim}

  defp line(_sim, {:abs, n}), do: n
  defp line(sim, {:last, off}), do: Text.last_line(sim.buf.text) + off
  defp line(sim, {:cur, off}), do: elem(sim.buf.views[@view].cursor, 0) + off

  @doc "The text with `|` in front of the cursor."
  def render(%__MODULE__{buf: buf}) do
    {l, c} = buf.views[@view].cursor

    buf.text
    |> Text.lines()
    |> Enum.with_index()
    |> Enum.map_join("\n", fn
      {line, ^l} -> String.slice(line, 0, c) <> "|" <> String.slice(line, c..-1//1)
      {line, _} -> line
    end)
  end

  def text(%__MODULE__{buf: buf}), do: buf.text |> Text.lines() |> Enum.join("\n")
  def mode(%__MODULE__{vim: vim}), do: vim.mode
  def cursor(%__MODULE__{buf: buf}), do: buf.views[@view].cursor
  def register(%__MODULE__{registers: registers}, name \\ "\""), do: registers[name]
  def view(%__MODULE__{buf: buf}), do: buf.views[@view]

  @doc "Split a marked text into the text and the cursor position."
  def unmark(marked) do
    lines = String.split(marked, "\n")

    cursor =
      lines
      |> Enum.with_index()
      |> Enum.find_value({0, 0}, fn {line, l} ->
        case String.split(line, "|", parts: 2) do
          [before, _] -> {l, String.length(before)}
          _ -> nil
        end
      end)

    {String.replace(marked, "|", "", global: false), cursor}
  end
end
