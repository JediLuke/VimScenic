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
            commands: [],
            # whether a key has been typed (in Normal or Visual mode) since
            # the last buffer command: the next one then begins an undo
            # step of its own, as in Vim; one that comes of a mapping or a
            # register with no typed key before it joins the step there is
            synced: true,
            # whether the key being read was typed (and not a mapping's)
            key_typed: true,
            # the register `@` read last, for `@@`
            executed: nil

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
    # (the text is as if read from a file: the marks `[` and `]` say so)
    buf = lines |> Text.new() |> Buffer.new(blank: false, options: options, read: true)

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
      command: expects.command,
      text: expects.map == nil and not expects.command and sim.vim.mode not in [:insert, :cmdline]
    }

    opts = [
      maxmapdepth: Map.get(sim.settings, "maxmapdepth", 1000),
      langmap: langmap(sim),
      langremap: Map.get(sim.settings, "langremap", false),
      bound: fn key -> Keymap.lookup([Keymap.default()], sim.vim.mode, [key]) != :none end
    ]

    case Typeahead.next(sim.typeahead, [sim.buffer_maps, sim.maps], expect, opts) do
      {:key, key, info, typeahead} ->
        synced = sim.synced or (info.typed and sim.vim.mode not in [:insert, :cmdline])
        {key, typeahead} = with_text_ahead(sim, key, typeahead)
        pump(key(%{sim | typeahead: typeahead, synced: synced, key_typed: info.typed}, key))

      {:wait, typeahead} ->
        %{sim | typeahead: typeahead}

      {:empty, typeahead} ->
        %{sim | typeahead: typeahead}

      {:error, message, typeahead} ->
        pump(%{sim | typeahead: typeahead, errors: [message | sim.errors]})
    end
  end

  # In Insert mode a plain character is typed together with the plain
  # characters that are already waiting after it, as Vim types them.
  defp with_text_ahead(%{vim: %{mode: :insert, keys: []}} = sim, key, typeahead) do
    if Typeahead.plain?(key) do
      {more, typeahead} =
        Typeahead.text_ahead(typeahead, [sim.buffer_maps, sim.maps], [:insert, :lang], 99)

      {key <> more, typeahead}
    else
      {key, typeahead}
    end
  end

  defp with_text_ahead(_sim, key, typeahead), do: {key, typeahead}

  defp langmap(sim) do
    case Map.get(sim.settings, "langmap", "") do
      "" -> nil
      value -> value |> Langmap.parse() |> elem(1)
    end
  end

  defp key(sim, key) do
    # the bindings VimScenic ships with are part of how it answers a key:
    # `Y` is `y$` by one of them, as it is in Neovim
    ctx = %{
      search: sim.search,
      keymaps: [Keymap.default()],
      executing: Typeahead.executing(sim.typeahead),
      selectmode: String.split(Buffer.option(sim.buf, "selectmode"), ",", trim: true),
      keymodel: String.split(Buffer.option(sim.buf, "keymodel"), ",", trim: true),
      typed: sim.key_typed
    }

    {vim, cmds} = Vim.feed(sim.vim, key, ctx)
    was = sim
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
      sim = unselect(sim)
      said? = match?([message | _] when message != "", sim.errors) and sim.errors != was.errors
      %{sim | vim: Vim.failed(sim.vim, said?), typeahead: Typeahead.flush(sim.typeahead, :mapped)}
    end
  end

  # When what `.` was typing again is dropped while a selection is being
  # made, the selection ends: the operator that would have ended it is
  # among what was dropped.
  defp unselect(%{vim: %{mode: mode}} = sim) when mode in [:visual, :visual_line, :visual_block] do
    if Typeahead.stuffed?(sim.typeahead) do
      {buf, _} = Buffer.apply(sim.buf, :sim, {:joined, :visual_end})
      %{sim | buf: buf, vim: Vim.reset(sim.vim)}
    else
      sim
    end
  end

  defp unselect(sim), do: sim

  # a yank or a delete into a register that can only be read is refused
  defp exec(sim, {:buf, cmd, register}) when register in [".", ":", "%", "/"] do
    if Registers.writes?(cmd), do: {:error, sim}, else: exec(sim, {:buf, cmd, nil})
  end

  defp exec(sim, {:buf, cmd, register}) do
    cmd = if sim.synced, do: cmd, else: {:joined, cmd}
    {buf, receipt} = Buffer.apply(sim.buf, @view, cmd)
    sim = %{sim | buf: buf, synced: false}

    sim =
      case receipt.register do
        nil -> sim
        value -> %{sim | registers: Registers.take(sim.registers, register, value, receipt.yank)}
      end

    sim = if receipt.search, do: %{sim | search: receipt.search}, else: sim
    sim = if receipt.visual, do: %{sim | vim: Vim.visual(sim.vim, receipt.visual)}, else: sim
    sim = if receipt.redo, do: %{sim | vim: Vim.redo_with(sim.vim, receipt.redo)}, else: sim
    sim = if receipt.untyped, do: %{sim | vim: Vim.untyped(sim.vim)}, else: sim
    sim = if receipt.moved, do: %{sim | vim: Vim.moved(sim.vim)}, else: sim
    sim = if receipt.reshaped, do: %{sim | vim: Vim.reshaped(sim.vim)}, else: sim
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

  # `q`: keep the keys that are typed, and put them in a register
  defp exec(sim, {:record, :start, _register}),
    do: {:ok, %{sim | typeahead: Typeahead.record(sim.typeahead)}}

  defp exec(sim, {:redo_keys, keys}),
    do: {:ok, %{sim | typeahead: Typeahead.stuff(sim.typeahead, keys)}}

  defp exec(sim, {:record, :ignore}),
    do: {:ok, %{sim | typeahead: Typeahead.ignore(sim.typeahead)}}

  defp exec(sim, {:record, :ignored}),
    do: {:ok, %{sim | typeahead: Typeahead.ignore(sim.typeahead, true)}}

  defp exec(sim, {:record, :stop, register}) do
    {keys, typeahead} = Typeahead.recorded(sim.typeahead)
    registers = Registers.record(sim.registers, register, Keys.to_text(keys))
    {:ok, %{sim | typeahead: typeahead, registers: registers}}
  end

  # `@`: a register's text is the keys read next
  defp exec(sim, {:execute, "@", count}) do
    case sim.executed do
      nil -> {:error, %{sim | errors: ["E748: No previously used register" | sim.errors]}}
      register -> exec(sim, {:execute, register, count})
    end
  end

  defp exec(sim, {:execute, register, count}) do
    cond do
      register in ["%", "#"] or not (register =~ ~r/^[0-9a-zA-Z"\-_*+.:=\/]$/) ->
        {:error, %{sim | errors: ["E354: Invalid register name: '#{register}'" | sim.errors]}}

      register == ":" ->
        {:error, %{sim | errors: ["E30: No previous command line" | sim.errors]}}

      register == "." and Vim.last_inserted(sim.vim) in [nil, ""] ->
        {:error, %{sim | errors: ["E29: No inserted text yet" | sim.errors]}}

      true ->
        # (Vim reads register 0 for the two it has no text for)
        from = if register in ["_", "/"], do: "0", else: register

        value =
          if register == ".",
            do: %{text: Vim.last_inserted(sim.vim), linewise: false},
            else: Registers.get(sim.registers, from)

        case Registers.keys(value) do
          nil ->
            {:error, %{sim | errors: ["" | sim.errors]}}

          keys ->
            typeahead =
              Enum.reduce(1..count, sim.typeahead, fn _, ta -> Typeahead.run(ta, keys, from) end)

            {:ok, %{sim | typeahead: typeahead, executed: register}}
        end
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

  @doc "The name the simulator's one view has in its buffer."
  def view_id, do: @view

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
