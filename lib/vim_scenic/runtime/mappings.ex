defmodule VimScenic.Runtime.Mappings do
  @moduledoc """
  The session's mappings and its typeahead: what is waiting to be read, and
  what stands for it.

  The editor's mappings are in the session (`maps`), a buffer's own with its
  document's record (`maps` there), and the keys waiting in `typeahead`
  (`VimScenic.Core.Typeahead`, which has the rules). This module says what
  the session expects of the next key (`expect/1`: the interpreter's word,
  or no mapping at all while a menu or the command bar takes the keys) and
  with which options it is read (`next/1`).

  A key binding the editor ships with is not a mapping and is not here: it
  is in the session's `keymap`, read by the interpreter, and never waits on
  a clock. `unmap/4` still removes one, as it always did.
  """

  alias VimScenic.Core.{Keymap, Langmap, Maps, Menu, Options, Typeahead, Vim}
  alias VimScenic.Runtime.{Session, Vars}

  @doc "The mapping tables keys are looked up in now: the focused buffer's, then the editor's."
  @spec tables(Session.t()) :: [Maps.t() | nil]
  def tables(%Session{} = s) do
    {_id, doc} = Session.doc_of(s)
    [doc[:maps], s.maps]
  end

  @doc """
  Map keys in a mode (or in each of a list of modes), as
  `VimScenic.Core.Maps.put/5` does. `buffer: true` (the focused buffer) or
  `buffer: number` makes it that buffer's own.
  """
  @spec map(Session.t(), atom | [atom], String.t(), term, keyword) ::
          {Session.t(), :ok | {:error, String.t()}}
  def map(%Session{} = s, modes, lhs, rhs, opts \\ []) do
    opts = leaders(s) ++ opts

    change(s, opts[:buffer], fn maps ->
      Enum.reduce_while(List.wrap(modes), {:ok, maps}, fn mode, {:ok, maps} ->
        case Maps.put(maps, mode, lhs, rhs, opts) do
          {:ok, maps} -> {:cont, {:ok, maps}}
          error -> {:halt, error}
        end
      end)
    end)
  end

  @doc """
  Remove a mapping. Where there is none, a key binding the editor ships
  with goes instead (or, with `buffer:`, one the buffer's kind gave it), so
  that a default can be taken away as it always could.
  """
  @spec unmap(Session.t(), atom | [atom], String.t(), keyword) ::
          {Session.t(), :ok | {:error, String.t()}}
  def unmap(%Session{} = s, modes, lhs, opts \\ []) do
    names = leaders(s)

    Enum.reduce_while(List.wrap(modes), {s, :ok}, fn mode, {s, :ok} ->
      result =
        change(s, opts[:buffer], fn maps ->
          case Maps.delete(maps, mode, lhs, names) do
            {:ok, maps} -> {:ok, maps}
            :error -> :none
          end
        end)

      case result do
        {s, :ok} -> {:cont, {s, :ok}}
        {s, :none} -> {:cont, {shipped(s, mode, lhs, opts[:buffer]), :ok}}
        {s, error} -> {:halt, {s, error}}
      end
    end)
  end

  # the binding the editor (or the buffer's kind) ships with
  defp shipped(s, mode, lhs, nil), do: %{s | keymap: Keymap.delete(s.keymap, mode, lhs)}

  defp shipped(s, mode, lhs, buffer) do
    id = if buffer == true, do: elem(Session.doc_of(s), 0), else: buffer

    case s.docs[id] do
      %{keymap: %Keymap{} = keymap} = doc ->
        put_in(s.docs[id], %{doc | keymap: Keymap.delete(keymap, mode, lhs)})

      _ ->
        s
    end
  end

  # Change the editor's table, or one buffer's.
  defp change(s, nil, fun) do
    case fun.(s.maps) do
      {:ok, maps} -> {%{s | maps: maps}, :ok}
      other -> {s, other}
    end
  end

  defp change(s, buffer, fun) do
    id = if buffer == true, do: elem(Session.doc_of(s), 0), else: buffer

    case s.docs[id] do
      nil ->
        {s, {:error, "E86: Buffer #{id} does not exist"}}

      doc ->
        case fun.(doc[:maps] || Maps.new()) do
          {:ok, maps} -> {put_in(s.docs[id], Map.put(doc, :maps, maps)), :ok}
          other -> {s, other}
        end
    end
  end

  # <Leader> and <LocalLeader>, as they are set when a mapping is made
  defp leaders(s) do
    for {opt, name} <- [leader: "mapleader", localleader: "maplocalleader"],
        {:ok, value} when is_binary(value) and value != "" <- [Vars.fetch(s, :g, name)],
        do: {opt, value}
  end

  @doc "The mappings of a mode, the focused buffer's first: `%{lhs:, rhs:, buffer:, ...}`."
  @spec list(Session.t(), atom) :: [map]
  def list(%Session{} = s, mode) do
    [own, all] = tables(s)

    for {table, buffer?} <- [{own, true}, {all, false}], entry <- Maps.list(table, mode) do
      entry
      |> Map.delete(:alt)
      |> Map.merge(%{lhs: VimScenic.Core.Keys.format(entry.lhs), buffer: buffer?, mode: mode})
    end
  end

  @doc "The keys that run a command in a mode: those mapped to it, then those it ships with."
  @spec keys_for(Session.t(), atom, String.t()) :: [String.t()]
  def keys_for(%Session{} = s, mode, name) do
    Enum.uniq(Maps.keys_for(tables(s), mode, name) ++ Keymap.keys_for(s.keymap, mode, name))
  end

  @doc "What the session expects of the next key (`t:VimScenic.Core.Typeahead.expect/0`)."
  @spec expect(Session.t()) :: Typeahead.expect()
  def expect(%Session{} = s) do
    cond do
      # a menu and the command bar take keys as they are
      Menu.open?(s.menu) or s.picker != nil ->
        %{modes: [], zero: false, command: false}

      true ->
        expects = Vim.expects(s.vim)
        # (the character `f`, `t` or `r` takes: a recording says where one was)
        text = expects.map == nil and not expects.command and s.vim.mode not in [:insert, :cmdline]
        %{modes: modes(s, expects), zero: expects.zero, command: expects.command, text: text}
    end
  end

  # `:lmap` mappings are for text, while 'iminsert' (for a search,
  # 'imsearch') says so: in Insert mode, on a command line that is a
  # search, and for the character `f`, `t` and `r` take.
  defp modes(s, %{map: map, command: command}) do
    lang? =
      not command and Maps.any?(tables(s), [:lang]) and
        case {map, s.vim.cmdline} do
          {:cmdline, %{label: label}} when label in ["/", "?"] ->
            case VimScenic.Runtime.Options.get(s, "imsearch") do
              -1 -> VimScenic.Runtime.Options.get(s, "iminsert") == 1
              value -> value == 1
            end

          {:cmdline, _} ->
            false

          _ ->
            VimScenic.Runtime.Options.get(s, "iminsert") == 1
        end

    List.wrap(map) ++ if(lang?, do: [:lang], else: [])
  end

  @doc "The next key for the session, from its typeahead (`VimScenic.Core.Typeahead.next/4`)."
  @spec next(Session.t()) :: term
  def next(%Session{} = s) do
    {_id, doc} = Session.doc_of(s)
    keymaps = [doc.keymap, s.keymap]
    # the mode the editor's own bindings are read in
    mode =
      case s.vim.mode do
        :visual_line -> :visual
        :visual_block -> :visual
        mode -> mode
      end

    opts = [
      maxmapdepth: Options.get("maxmapdepth", [s.options]),
      langmap: langmap(s),
      langremap: Options.get("langremap", [s.options]),
      bound: fn key -> Keymap.lookup(keymaps, mode, [key]) != :none end
    ]

    Typeahead.next(s.typeahead, [doc[:maps], s.maps], expect(s), opts)
  end

  defp langmap(s) do
    case Options.get("langmap", [s.options]) do
      "" ->
        nil

      value ->
        case Langmap.parse(value) do
          {:ok, table} -> table
          {:error, _} -> nil
        end
    end
  end

  @doc "Whether Ctrl-C is mapped in the mode the session is in: it then interrupts nothing."
  @spec interrupt_mapped?(Session.t()) :: boolean
  def interrupt_mapped?(%Session{maps: %Maps{modes: modes}} = s) when modes == %{} do
    case Session.doc_of(s) do
      {_id, %{maps: %Maps{}}} -> ctrl_c?(s)
      _ -> false
    end
  end

  def interrupt_mapped?(%Session{} = s), do: ctrl_c?(s)

  defp ctrl_c?(s) do
    case expect(s).modes do
      [] -> false
      modes -> Maps.begins?(tables(s), modes, "<C-c>")
    end
  end
end
