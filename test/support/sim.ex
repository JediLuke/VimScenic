defmodule VimScenic.Sim do
  @moduledoc """
  A one-buffer editor with no processes: the Vim interpreter feeding a buffer,
  with registers and the last search kept in a map.

  Tests write a text with `|` in front of the cursor, feed keys in Vim
  notation and compare against another marked text:

      assert Sim.run("|one two", "dw") == "|two"

  This covers the grammar. Everything that needs more than one buffer goes
  through the real runtime instead.

  Keys reach the interpreter as they do in the editor, through the
  typeahead (`VimScenic.Core.Typeahead`), so mappings work here: `map/5`
  makes one, `keys/2` types keys one at a time as a keyboard does, `type/2`
  types several faster than they are read, and `pause/1` is the time
  `'timeoutlen'` allows for the rest of a mapping going by.
  """

  alias VimScenic.Core.{Buffer, Ex, Keymap, Keys, Langmap, Maps, Registers, Text, Typeahead, Vim}

  defstruct buf: nil,
            vim: nil,
            registers: %Registers{},
            search: nil,
            errors: [],
            messages: [],
            # mappings (the editor's, and this buffer's), the keys waiting,
            # the options that say how keys are read, and the commands
            # mapped keys have run
            maps: %Maps{},
            buffer_maps: %Maps{},
            typeahead: %Typeahead{},
            settings: %{},
            commands: []

  @type t :: %__MODULE__{}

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

    %__MODULE__{buf: buf, vim: Vim.new(), registers: Registers.new(opts[:registers] || %{})}
  end

  def start(marked, opts) when is_binary(marked) do
    {text, cursor} = unmark(marked)
    start({String.split(text, "\n"), cursor}, opts)
  end

  @doc "Type keys one at a time, each read before the next is typed."
  def keys(%__MODULE__{} = sim, string) do
    string
    |> Keys.parse(simplify: false)
    |> Enum.reduce(sim, fn key, sim ->
      pump(%{sim | typeahead: Typeahead.type(sim.typeahead, [key])})
    end)
  end

  @doc "Type keys all at once: faster than they are read."
  def type(%__MODULE__{} = sim, string) do
    pump(%{sim | typeahead: Typeahead.type(sim.typeahead, Keys.parse(string, simplify: false))})
  end

  @doc "Nothing is typed for longer than 'timeoutlen': a wait for the rest of a mapping ends."
  def pause(%__MODULE__{} = sim) do
    if Map.get(sim.settings, "timeout", true),
      do: pump(%{sim | typeahead: Typeahead.timed_out(sim.typeahead)}),
      else: sim
  end

  @doc """
  Map keys, as `VimScenic.Core.Maps.put/5` does: to keys (`{:keys, "..."}`)
  or to a command, whose name then appears in `commands`. `buffer: true`
  makes it this buffer's own.
  """
  def map(%__MODULE__{} = sim, mode, lhs, rhs, opts \\ []) do
    field = if opts[:buffer], do: :buffer_maps, else: :maps
    {:ok, maps} = Maps.put(Map.fetch!(sim, field), mode, lhs, rhs, opts)
    Map.put(sim, field, maps)
  end

  @doc "Set one of the options that say how keys are read ('timeout', 'maxmapdepth', 'langmap', 'langremap')."
  def set(%__MODULE__{} = sim, name, value),
    do: %{sim | settings: Map.put(sim.settings, name, value)}

  # Work the waiting keys off: each to the interpreter in its turn, until
  # none is left or more are needed to tell a mapping.
  defp pump(sim) do
    expects = Vim.expects(sim.vim)

    expect = %{
      modes: List.wrap(expects.map),
      zero: expects.zero,
      command: expects.command
    }

    opts = [
      maxmapdepth: Map.get(sim.settings, "maxmapdepth", 1000),
      langmap: langmap(sim),
      langremap: Map.get(sim.settings, "langremap", false),
      bound: fn key -> Keymap.lookup([Keymap.default()], sim.vim.mode, [key]) != :none end
    ]

    case Typeahead.next(sim.typeahead, [sim.buffer_maps, sim.maps], expect, opts) do
      {:key, key, _info, typeahead} ->
        pump(key(%{sim | typeahead: typeahead}, key))

      {:wait, typeahead} ->
        %{sim | typeahead: typeahead}

      {:empty, typeahead} ->
        %{sim | typeahead: typeahead}

      {:error, message, typeahead} ->
        pump(%{sim | typeahead: typeahead, errors: [message | sim.errors]})
    end
  end

  defp langmap(sim) do
    case Map.get(sim.settings, "langmap", "") do
      "" -> nil
      value -> value |> Langmap.parse() |> elem(1)
    end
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

    if ok? do
      %{sim | vim: Vim.succeeded(sim.vim)}
    else
      # a command that fails takes the rest of the mapping it was part of
      %{sim | vim: Vim.failed(sim.vim), typeahead: Typeahead.flush(sim.typeahead, :mapped)}
    end
  end

  # a yank or a delete into a register that can only be read is refused
  defp exec(sim, {:buf, cmd, register}) when register in [".", ":", "%", "/"] do
    if Registers.writes?(cmd), do: {:error, sim}, else: exec(sim, {:buf, cmd, nil})
  end

  defp exec(sim, {:buf, cmd, register}) do
    {buf, receipt} = Buffer.apply(sim.buf, @view, cmd)
    sim = %{sim | buf: buf}

    sim =
      case receipt.register do
        nil -> sim
        value -> %{sim | registers: Registers.take(sim.registers, register, value, receipt.yank)}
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
    exec(sim, {:buf, {:paste, where, Registers.get(sim.registers, register), count}, nil})
  end

  defp exec(sim, {:insert_register, register}),
    do: exec(sim, {:insert_register, register, :typed})

  defp exec(sim, {:insert_register, register, how}) do
    case Registers.get(sim.registers, register) do
      nil ->
        {:ok, sim}

      value ->
        cmds = Registers.insertion(register, value, how)
        # (`.` types this text again, whatever the register holds by then)
        asked =
          if how == :typed,
            do: {:insert_register, register},
            else: {:insert_register, register, how}

        sim = if how == :typed, do: %{sim | vim: Vim.typed_out(sim.vim, asked, cmds)}, else: sim

        Enum.reduce_while(cmds, {:ok, sim}, fn cmd, {_, sim} ->
          case exec(sim, {:buf, cmd, nil}) do
            {:ok, sim} -> {:cont, {:ok, sim}}
            {:error, sim} -> {:halt, {:error, sim}}
          end
        end)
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

  defp exec(sim, {:command, name, args, count}),
    do: {:ok, %{sim | commands: sim.commands ++ [{name, args, count}]}}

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
  def register(%__MODULE__{registers: registers}, name \\ "\""), do: Registers.get(registers, name)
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
