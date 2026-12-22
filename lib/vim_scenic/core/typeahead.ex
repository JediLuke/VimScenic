defmodule VimScenic.Core.Typeahead do
  @moduledoc """
  The keys waiting to be read, and what stands for them: Vim's typeahead
  buffer, with its mappings worked off at the front.

  Every key reaches the interpreter through here, wherever it comes from:

    * the keyboard puts a key at the end (`type/2`);
    * a mapping puts its right side at the front, in place of the keys that
      spelled its left side;
    * `feedkeys()` puts keys at the end, or at the front, and says whether
      they may be mapped (`feed/3`);
    * a register being run puts its keys at the front (`insert/3`);
    * `stuff/2` is for keys that are read before any of those and are never
      mapped.

  Each key remembers whether it may be mapped (the right side of a
  `noremap` may not) and whether it was typed.

  `next/4` gives the next key for the interpreter. It is told what the
  interpreter expects, because that decides the mappings: Normal mode's
  after nothing or a count, the operator-pending ones after `d`, none at
  all for the character `f` or `"` takes. It answers:

    * `{:key, key, info, typeahead}`: this key now. A mapping to a command
      comes as `{:command, name, args}` in the key's place;
    * `{:wait, typeahead}`: the keys so far begin a mapping, and may yet
      become a longer one. More keys are needed, or `timed_out/1` once
      `'timeoutlen'` has passed, after which the keys are taken as they are;
    * `{:error, "E223: Recursive mapping", typeahead}`: mappings stood for
      mappings `'maxmapdepth'` times without a key coming of it;
    * `{:empty, typeahead}`.

  This is `vgetorpeek()` and `handle_mapping()` of Vim's `getchar.c`, with
  the rules in the order they have there.
  """

  alias VimScenic.Core.{Keys, Langmap, Maps}

  defstruct stuffed: [], keys: [], depth: 0, timedout: false, saved: []

  # {key, may it be mapped, was it typed, is it from a silent mapping}
  @typep item :: {Keys.key(), boolean, boolean, boolean}
  @type t :: %__MODULE__{
          stuffed: [Keys.key()],
          keys: [item],
          depth: non_neg_integer,
          timedout: boolean,
          saved: [{[Keys.key()], [item]}]
        }

  @typedoc """
  What the interpreter expects of the next key:

    * `modes`: the modes whose mappings may stand for it; `[]` for none;
    * `zero`: a count is being typed, so `0` is a digit and is not mapped;
    * `command`: it is read as a command, not as text, so `'langmap'`
      applies to it.
  """
  @type expect :: %{modes: [Maps.mode()], zero: boolean, command: boolean}

  @type info :: %{typed: boolean, silent: boolean}

  @spec new() :: t
  def new, do: %__MODULE__{}

  @doc "Whether no key is waiting."
  @spec empty?(t) :: boolean
  def empty?(%__MODULE__{stuffed: [], keys: []}), do: true
  def empty?(%__MODULE__{}), do: false

  @doc "The keys that are waiting, in the order they will be read."
  @spec pending(t) :: [Keys.key()]
  def pending(%__MODULE__{stuffed: stuffed, keys: keys}),
    do: stuffed ++ Enum.map(keys, &elem(&1, 0))

  @doc "Whether the key at the front was put there by a mapping (or by a script), not typed."
  @spec mapped?(t) :: boolean
  def mapped?(%__MODULE__{stuffed: [_ | _]}), do: true
  def mapped?(%__MODULE__{keys: [{_key, _remap, false, _silent} | _]}), do: true
  def mapped?(%__MODULE__{}), do: false

  @doc "Keys from the keyboard: they go to the end, and mappings apply to them."
  @spec type(t, [Keys.key()]) :: t
  def type(%__MODULE__{} = ta, keys),
    do: %{ta | keys: ta.keys ++ Enum.map(keys, &{&1, true, true, false})}

  @doc """
  Keys from a script, as `feedkeys()` gives them: at the end, mapped, and
  not as if typed. `remap: false` keeps mappings from them, `typed: true`
  has them count as typed, `front: true` puts them before what is waiting.
  """
  @spec feed(t, [Keys.key()], keyword) :: t
  def feed(%__MODULE__{} = ta, keys, opts \\ []) do
    remap = Keyword.get(opts, :remap, true)
    typed = Keyword.get(opts, :typed, false)
    items = Enum.map(keys, &{&1, remap, typed, false})
    if opts[:front], do: %{ta | keys: items ++ ta.keys}, else: %{ta | keys: ta.keys ++ items}
  end

  @doc """
  Keys put before all that is waiting, as the right side of a mapping is and
  a register that is run. `remap:` is `true`, `false`, or `:rest` for all
  but the first key (a right side that begins with its own left side).
  """
  @spec insert(t, [Keys.key()], keyword) :: t
  def insert(%__MODULE__{} = ta, keys, opts \\ []) do
    silent = !!opts[:silent]

    items =
      case Keyword.get(opts, :remap, true) do
        :rest ->
          keys |> Enum.with_index() |> Enum.map(fn {key, i} -> {key, i > 0, false, silent} end)

        remap ->
          Enum.map(keys, &{&1, remap, false, silent})
      end

    %{ta | keys: items ++ ta.keys}
  end

  @doc "Keys that are read before any others and are never mapped."
  @spec stuff(t, [Keys.key()]) :: t
  def stuff(%__MODULE__{} = ta, keys), do: %{ta | stuffed: ta.stuffed ++ keys}

  @doc """
  Throw keys away. `:mapped`, after a command failed: what was stuffed and
  what a mapping (or a script) put at the front, so that the rest of a
  mapping does not run once a step of it has failed; what was typed stays.
  `:all`, on an interrupt: everything.
  """
  @spec flush(t, :mapped | :all) :: t
  def flush(%__MODULE__{} = ta, :mapped) do
    keys = Enum.drop_while(ta.keys, fn {_key, _remap, typed, _silent} -> not typed end)
    %{ta | stuffed: [], keys: keys, depth: 0, timedout: false}
  end

  def flush(%__MODULE__{} = ta, :all), do: %{ta | stuffed: [], keys: [], depth: 0, timedout: false}

  @doc "Put the waiting keys aside (Vim's `inputsave()`), for a prompt that must not read them."
  @spec save(t) :: t
  def save(%__MODULE__{} = ta),
    do: %{ta | saved: [{ta.stuffed, ta.keys} | ta.saved], stuffed: [], keys: [], timedout: false}

  @doc "Bring back the keys last put aside (`inputrestore()`): `:error` when none were."
  @spec restore(t) :: {:ok, t} | :error
  def restore(%__MODULE__{saved: []}), do: :error

  def restore(%__MODULE__{saved: [{stuffed, keys} | saved]} = ta),
    do: {:ok, %{ta | saved: saved, stuffed: stuffed, keys: keys, timedout: false}}

  @doc "The wait for the rest of a mapping is over: take the keys as they are."
  @spec timed_out(t) :: t
  def timed_out(%__MODULE__{keys: []} = ta), do: ta
  def timed_out(%__MODULE__{} = ta), do: %{ta | timedout: true}

  @doc """
  The next key for the interpreter (see the module's description).

  `tables` are the mappings, a buffer's before the editor's. Options:

    * `maxmapdepth:` (1000);
    * `langmap:` a table of `VimScenic.Core.Langmap`, and `langremap:`;
    * `bound:` a function that says whether a key is a command of the
      editor's own in the mode it would be read in. An Alt chord that is
      neither mapped nor that is Escape followed by the key, as in Neovim.
  """
  @spec next(t, [Maps.t() | nil], expect, keyword) ::
          {:key, Keys.key() | {:command, String.t(), list}, info, t}
          | {:wait, t}
          | {:error, String.t(), t}
          | {:empty, t}
  def next(%__MODULE__{stuffed: [key | rest]} = ta, _tables, _expect, _opts),
    do: {:key, key, %{typed: false, silent: false}, %{ta | stuffed: rest, depth: 0}}

  def next(%__MODULE__{keys: []} = ta, _tables, _expect, _opts),
    do: {:empty, %{ta | depth: 0, timedout: false}}

  def next(%__MODULE__{keys: [{key, remap, typed, _silent} | _]} = ta, tables, expect, opts) do
    mapping? =
      expect.modes != [] and not (expect.zero and key == "0") and
        (remap or key == "<Plug>") and Maps.any?(tables, expect.modes)

    if mapping? do
      # `:lmap` mappings are for what is typed, never for what was mapped
      modes = if typed, do: expect.modes, else: expect.modes -- [:lang]
      looked = looked(ta, expect, opts)

      case Maps.match(tables, modes, looked, ta.timedout) do
        :partial ->
          {:wait, ta}

        {:full, entry, reach} ->
          # a chord further on, made the plain key, may spell a longer mapping
          with true <- reach > length(entry.lhs),
               {:ok, ta} <- plain(ta, reach + 1) do
            next(ta, tables, expect, opts)
          else
            _ -> apply_mapping(ta, entry, tables, expect, opts)
          end

        {:none, reach} ->
          case plain(ta, reach + 1) do
            {:ok, ta} -> next(ta, tables, expect, opts)
            :error -> deliver(ta, tables, expect, opts)
          end
      end
    else
      deliver(ta, tables, expect, opts)
    end
  end

  # The waiting keys as mappings are looked for in them: with 'langmap'
  # applied where commands are read.
  defp looked(ta, expect, opts) do
    table = opts[:langmap]

    if table != nil and table != %{} and expect.command do
      remap? = !!opts[:langremap]

      Enum.map(ta.keys, fn {key, remap, typed, _silent} ->
        {if(typed or remap?, do: Langmap.adjust(table, key), else: key), remap}
      end)
    else
      Enum.map(ta.keys, fn {key, remap, _typed, _silent} -> {key, remap} end)
    end
  end

  # Make the first pressed chord among the first `within` keys the plain
  # key (`<C-i>` to `<Tab>`): `:error` when there is none.
  defp plain(ta, within) do
    case Enum.find_index(Enum.take(ta.keys, within), fn {key, _, _, _} ->
           Keys.simplify(key) != key
         end) do
      nil ->
        :error

      at ->
        {key, remap, typed, silent} = Enum.at(ta.keys, at)

        {:ok,
         %{ta | keys: List.replace_at(ta.keys, at, {Keys.simplify(key), remap, typed, silent})}}
    end
  end

  # The keys of the left side go, and the right side takes their place.
  defp apply_mapping(ta, entry, tables, expect, opts) do
    {taken, rest} = Enum.split(ta.keys, length(entry.lhs))
    depth = ta.depth + 1
    silent = entry.silent or Enum.any?(taken, fn {_, _, _, silent} -> silent end)
    typed = Enum.all?(taken, fn {_, _, typed, _} -> typed end)

    cond do
      depth >= Keyword.get(opts, :maxmapdepth, 1000) ->
        ta = flush(%{ta | keys: rest}, :mapped)
        {:error, "E223: Recursive mapping", ta}

      match?({:command, _, _}, entry.rhs) ->
        ta = %{ta | keys: rest, depth: 0, timedout: false}
        {:key, entry.rhs, %{typed: typed, silent: silent}, ta}

      true ->
        {:keys, keys} = entry.rhs

        remap =
          cond do
            not entry.remap -> false
            # a right side that begins with its left side: that much is not
            # mapped again, or it would never end
            List.starts_with?(keys, entry.lhs) -> :rest
            true -> true
          end

        %{ta | keys: rest, depth: depth}
        |> insert(keys, remap: remap, silent: silent)
        |> next(tables, expect, opts)
    end
  end

  # No mapping stands for the key at the front: it is the next key.
  defp deliver(%{keys: [{key, _remap, typed, silent} | rest]} = ta, tables, expect, opts) do
    key = Keys.simplify(key)
    bound = opts[:bound] || fn _key -> false end

    case Keys.alt(key) do
      # an Alt chord that nothing is mapped to and that is no command is
      # Escape and then the key, both as if typed
      {:ok, under} when typed and expect.modes != [] ->
        if bound.(key) do
          take(ta, key, typed, silent, rest, expect, opts)
        else
          keys = [{"<Esc>", true, true, silent}, {under, true, true, silent} | rest]
          next(%{ta | keys: keys}, tables, expect, opts)
        end

      _ ->
        take(ta, key, typed, silent, rest, expect, opts)
    end
  end

  defp take(ta, key, typed, silent, rest, expect, opts) do
    table = opts[:langmap]

    key =
      if table != nil and expect.command and (typed or opts[:langremap]),
        do: Langmap.adjust(table, key),
        else: key

    {:key, key, %{typed: typed, silent: silent}, %{ta | keys: rest, depth: 0, timedout: false}}
  end
end
