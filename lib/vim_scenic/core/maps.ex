defmodule VimScenic.Core.Maps do
  @moduledoc """
  Mappings, as Vim has them: keys that stand for other keys, or for a
  command, in one mode.

  A table holds the mappings of every mode, each mode's newest first. There
  is one table for the editor and one for each buffer that has mappings of
  its own (Vim's `<buffer>`), and `match/4` is given both, the buffer's
  first.

  A mapping is not a key binding of the editor's own (`VimScenic.Core.Keymap`
  holds those: `CTRL-W s` is a command of Vim's, not a mapping). Mappings
  are looked for first, in the keys waiting to be read
  (`VimScenic.Core.Typeahead`), and by Vim's rules:

    * the longest mapping the keys spell out is taken;
    * while the keys could still become a longer mapping, nothing is taken
      (`:partial`): more keys are waited for, until `'timeoutlen'` has
      passed;
    * a `nowait` mapping does not wait for a longer one that comes after it
      in the tables, which a mapping of the editor's always does to a
      buffer's;
    * a key that came from a mapping whose right side is not to be mapped
      again matches nothing.

  ## Modes

  `:normal`, `:visual`, `:select`, `:operator` (after an operator, where a
  motion is read), `:insert`, `:cmdline`, `:lang` (Vim's `:lmap`: what is
  typed as text while `'iminsert'` is 1) and `:terminal`.

  ## The left side

  A left side is written in Vim's notation. Ctrl with `i`, `m` and `[` can
  be told from Tab, Enter and Escape by a keyboard, so `<C-i>` is kept both
  as the chord and as `<Tab>`, as Vim keeps it: pressing either runs the
  mapping, unless `<Tab>` has one of its own.
  """

  alias VimScenic.Core.Keys

  defstruct modes: %{}

  @modes [:normal, :visual, :select, :operator, :insert, :cmdline, :lang, :terminal]

  @type mode ::
          :normal | :visual | :select | :operator | :insert | :cmdline | :lang | :terminal
  @type rhs :: {:keys, [Keys.key()]} | {:command, String.t(), list}
  @type entry :: %{
          lhs: [Keys.key()],
          rhs: rhs,
          remap: boolean,
          nowait: boolean,
          silent: boolean,
          desc: String.t() | nil,
          # the same mapping under the chord its left side was written with
          # (`<C-i>` beside `<Tab>`), which is not listed twice
          alt: boolean
        }
  @type t :: %__MODULE__{modes: %{mode => [entry]}}

  @doc "The modes a mapping can be for."
  @spec modes() :: [mode]
  def modes, do: @modes

  @spec new() :: t
  def new, do: %__MODULE__{}

  @doc """
  Map `lhs` in `mode` to `rhs`: keys (`{:keys, "..."}`, which may be empty:
  Vim's `<Nop>`) or a command (`{name, args}`, or its name).

  Options: `remap: true` has the keys of the right side mapped again
  (`:map` rather than `:noremap`), `nowait: true`, `silent: true`, `desc:`,
  and `leader:` and `localleader:` for `<Leader>` in either side.

  A mapping that exists for the same keys in the mode is replaced where it
  stands.
  """
  @spec put(t, mode, String.t(), term, keyword) :: {:ok, t} | {:error, String.t()}
  def put(%__MODULE__{} = maps, mode, lhs, rhs, opts \\ []) when is_binary(lhs) do
    names = Keyword.take(opts, [:leader, :localleader])
    plain = Keys.parse(lhs, names)
    pressed = Keys.parse(lhs, [simplify: false] ++ names)

    with :ok <- known(mode),
         true <- plain != [] || {:error, "E474: Invalid argument"},
         {:ok, rhs} <- right(rhs, names) do
      entry = %{
        lhs: plain,
        rhs: rhs,
        remap: !!opts[:remap],
        nowait: !!opts[:nowait],
        silent: !!opts[:silent],
        desc: opts[:desc],
        alt: false
      }

      maps = store(maps, mode, entry)

      maps =
        if pressed == plain, do: maps, else: store(maps, mode, %{entry | lhs: pressed, alt: true})

      {:ok, maps}
    end
  end

  defp known(mode) when mode in @modes, do: :ok
  defp known(mode), do: {:error, "#{inspect(mode)} is not a mode a mapping can be for"}

  defp right({:keys, keys}, names) when is_binary(keys),
    do: {:ok, {:keys, Keys.parse(keys, [simplify: false] ++ names)}}

  defp right({:keys, keys}, _names) when is_list(keys), do: {:ok, {:keys, keys}}
  defp right(:nop, _names), do: {:ok, {:keys, []}}
  defp right(name, _names) when is_binary(name), do: {:ok, {:command, name, []}}

  defp right({name, args}, _names) when is_binary(name) and is_list(args),
    do: {:ok, {:command, name, args}}

  defp right(other, _names),
    do: {:error, "#{inspect(other)} is not something keys can be mapped to"}

  defp store(maps, mode, entry) do
    entries = Map.get(maps.modes, mode, [])

    entries =
      case Enum.find_index(entries, &(&1.lhs == entry.lhs)) do
        nil -> [entry | entries]
        at -> List.replace_at(entries, at, entry)
      end

    %{maps | modes: Map.put(maps.modes, mode, entries)}
  end

  @doc "Remove the mapping of `lhs` in `mode`: `:error` when there is none."
  @spec delete(t, mode, String.t(), keyword) :: {:ok, t} | :error
  def delete(%__MODULE__{} = maps, mode, lhs, opts \\ []) when is_binary(lhs) do
    names = Keyword.take(opts, [:leader, :localleader])
    sides = Enum.uniq([Keys.parse(lhs, names), Keys.parse(lhs, [simplify: false] ++ names)])
    entries = Map.get(maps.modes, mode, [])

    case Enum.reject(entries, &(&1.lhs in sides)) do
      ^entries -> :error
      [] -> {:ok, %{maps | modes: Map.delete(maps.modes, mode)}}
      left -> {:ok, %{maps | modes: Map.put(maps.modes, mode, left)}}
    end
  end

  @doc "Remove every mapping of a mode."
  @spec clear(t, mode) :: t
  def clear(%__MODULE__{} = maps, mode), do: %{maps | modes: Map.delete(maps.modes, mode)}

  @doc "The mappings of a mode, newest first, each once."
  @spec list(t | nil, mode) :: [entry]
  def list(nil, _mode), do: []
  def list(%__MODULE__{modes: modes}, mode), do: modes |> Map.get(mode, []) |> Enum.reject(& &1.alt)

  @doc "Whether any of the tables has a mapping for one of the modes."
  @spec any?([t | nil], [mode]) :: boolean
  def any?(tables, modes) do
    Enum.any?(tables, fn
      nil -> false
      %__MODULE__{modes: have} -> Enum.any?(modes, &(Map.get(have, &1, []) != []))
    end)
  end

  @doc "Whether a mapping of one of the modes begins with `key`."
  @spec begins?([t | nil], [mode], Keys.key()) :: boolean
  def begins?(tables, modes, key) do
    Enum.any?(candidates(tables, modes), &match?([^key | _], &1.lhs))
  end

  @doc "The keys mapped to a command in a mode, in Vim's notation."
  @spec keys_for([t | nil], mode, String.t()) :: [String.t()]
  def keys_for(tables, mode, name) do
    for table <- tables, %{rhs: {:command, ^name, _}, lhs: lhs} <- list(table, mode) do
      Keys.format(lhs)
    end
  end

  @doc """
  What the keys waiting to be read are, by the mappings of `modes` in
  `tables` (a buffer's table before the editor's). `keys` are the waiting
  keys, each with whether it may be mapped.

    * `{:full, entry, reach}`: the first keys are the left side of `entry`,
      the longest that is spelled out in full;
    * `:partial`: the keys begin a mapping and more are needed to tell;
      never when `timedout?`, which is how a wait ends;
    * `{:none, reach}`: no mapping.

  `reach` is how many of the keys the mapping that came closest without
  matching agreed with: a key within one more than that is where a pressed
  chord (`<C-i>`) may yet be made the plain key (`<Tab>`) to try again.
  """
  @spec match([t | nil], [mode], [{Keys.key(), boolean}], boolean) ::
          {:full, entry, non_neg_integer} | :partial | {:none, non_neg_integer}
  def match(tables, modes, keys, timedout?) do
    have = length(keys)
    # <Plug> stands for a mapping wherever it comes from
    always? = match?([{"<Plug>", _} | _], keys)

    found =
      Enum.reduce_while(candidates(tables, modes), {nil, 0}, fn entry, {best, reach} ->
        want = length(entry.lhs)
        agreed = agree(entry.lhs, keys, 0)

        cond do
          # a key that may not be mapped again is in the way
          agreed in [want, have] and not always? and locked?(keys, agreed) ->
            {:cont, {best, reach}}

          agreed == want ->
            if best == nil or want > length(best.lhs),
              do: {:cont, {entry, reach}},
              else: {:cont, {best, reach}}

          agreed == have ->
            if timedout? or (best != nil and best.nowait),
              do: {:cont, {best, reach}},
              else: {:halt, :partial}

          true ->
            {:cont, {best, max(reach, agreed)}}
        end
      end)

    case found do
      :partial -> :partial
      {nil, reach} -> {:none, reach}
      {entry, reach} -> {:full, entry, reach}
    end
  end

  defp candidates(tables, modes) do
    for %__MODULE__{modes: have} <- tables,
        mode <- modes,
        entry <- Map.get(have, mode, []),
        do: entry
  end

  defp agree([key | lhs], [{key, _} | keys], n), do: agree(lhs, keys, n + 1)
  defp agree(_lhs, _keys, n), do: n

  defp locked?(keys, n), do: keys |> Enum.take(n) |> Enum.any?(fn {_key, remap} -> not remap end)
end
