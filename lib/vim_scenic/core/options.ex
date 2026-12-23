defmodule VimScenic.Core.Options do
  @moduledoc """
  Vim's options: every option of the Neovim release the parity plan is
  pinned to, with its short name, type, scope and default, and for those
  VimScenic has built the line of help each carries.

  An option is one of three things to VimScenic. *Built*: it has a
  description here, and something reads its value. *Known*: it is one of
  Vim's, so `:set` takes it, keeps the value and gives it back, and a
  configuration that sets it goes on working; it has no effect yet.
  *Unknown*: not an option of Vim's, which `:set` refuses.

  ## Where values live

  An option has a scope. A *global* option has one value. A *buffer* option
  has a value in each buffer, and a *window* option in each window; either
  also has a global value, which a new buffer or window starts from, and a
  *global-local* option of either kind has a local value only where one was
  set and uses the global value everywhere else. The stores themselves are
  plain maps of name to value, kept by whoever owns the scope (the session,
  the buffer, a view of it); `get/2` reads an option through them, nearest
  first, and falls back to the default.

  The table is `priv/options.exs`, written by
  `scripts/parity/options_table.py` from Neovim's own table of options and
  read when this module is compiled.
  """

  @type scope :: :global | :buffer | :window | :tab
  @type value :: boolean | integer | String.t() | (... -> term) | nil
  @type store :: %{optional(String.t()) => value}
  @type option :: %{
          name: String.t(),
          short: String.t() | nil,
          type: :boolean | :number | :string,
          scope: scope,
          global_local: boolean,
          list: nil | :comma | :flags | :comma_flags,
          default: value,
          doc: String.t() | nil
        }

  # What each option VimScenic has built does, in a line. An option is
  # "built" by being given its line here, in the commit that makes
  # something read it.
  @docs %{
    "tabstop" => "How many columns a tab character is wide",
    "shiftwidth" =>
      "How many columns > and < shift by, and Tab and Backspace move by in an indent; 0 means 'tabstop'",
    "expandtab" =>
      "Tab types spaces, and an indent is written with spaces, instead of tab characters",
    "autoindent" => "A new line starts with the indent of the line before",
    "startofline" =>
      "G, gg, H, M, L, a line number, dd, << and >> go to the first non-blank instead of keeping the column",
    "ignorecase" => "Searches take upper and lower case as the same",
    "smartcase" =>
      "With 'ignorecase', a pattern that has a capital letter in it matches case after all",
    "scrolloff" => "How many lines are kept in view above and below the cursor",
    "jumpoptions" =>
      "How the jump list is kept: with stack, a jump made after going back drops the places that lay ahead, as a browser does",
    "clipboard" =>
      "With unnamedplus, yanks and deletes also go to the system clipboard and puts come from it; with unnamed, the selection",
    "updatetime" =>
      "How many milliseconds pass without a key in Normal mode before CursorHold is announced",
    "maxmempattern" =>
      "How far one match of a pattern may go before it is given up with E363 (in Vim, kilobytes of memory)",
    "redrawtime" =>
      "How many milliseconds highlighting what the last search matches may take, before it is left out",
    "regexpengine" =>
      "Which of Vim's two pattern engines to use: taken, and ignored (there is one here)",
    "timeout" =>
      "Keys that begin a mapping are waited on for 'timeoutlen' only; without it, until the next key",
    "timeoutlen" => "How many milliseconds the rest of a mapping is waited for",
    "ttimeout" =>
      "A terminal's key code is waited on for 'ttimeoutlen' only: taken, and ignored (keys come whole from the window)",
    "ttimeoutlen" =>
      "How many milliseconds the rest of a terminal's key code is waited for: taken, and ignored",
    "maxmapdepth" =>
      "How many times in a row mappings may stand for mappings before it is given up with E223",
    "langmap" =>
      "Characters of another keyboard layout, and the command characters they are in Normal mode",
    "langremap" => "'langmap' applies to what a mapping gives as well as to what is typed",
    "langnoremap" => "The opposite of 'langremap', and kept in step with it",
    "iminsert" =>
      "1: what is typed as text in Insert mode goes through :lmap mappings; CTRL-^ switches it",
    "imsearch" => "As 'iminsert', for a search pattern being typed; -1 is the value of 'iminsert'",
    "imdisable" =>
      "Use no input method: taken, and ignored (characters come composed from the window)",
    "imcmdline" => "Use an input method on the command line: taken, and ignored",
    "selection" =>
      "What a selection takes: inclusive (the character under the cursor too), exclusive (not that one), old (as inclusive, and the cursor does not go past the end of a line)",
    "selectmode" =>
      "What begins Select mode instead of Visual mode: cmd (v, V and CTRL-V), key (a shifted cursor key), mouse",
    "keymodel" =>
      "startsel: a shifted cursor key begins a selection; stopsel: a cursor key without Shift ends it"
  }

  @file_path Path.expand("../../../priv/options.exs", __DIR__)
  @external_resource @file_path
  {table, _} = Code.eval_file(@file_path)

  @options (for {name, short, type, scope, global_local, list, default} <- table do
              %{
                name: name,
                short: short,
                type: type,
                scope: scope,
                global_local: global_local,
                list: list,
                # a default Neovim works out from the machine it runs on is
                # worked out here by the step that builds the option
                default: if(default == :computed, do: nil, else: default),
                doc: Map.get(@docs, name)
              }
            end)

  for name <- Map.keys(@docs), not Enum.any?(@options, &(&1.name == name)) do
    raise "VimScenic.Core.Options describes '#{name}', which is not one of Vim's options"
  end

  # Names Vim had for options Neovim renamed, which Neovim still takes.
  @old_names %{
    "viminfo" => "shada",
    "vi" => "shada",
    "viminfofile" => "shadafile",
    "vif" => "shadafile"
  }

  @by_name (for option <- @options, key <- [option.name, option.short], key != nil, into: %{} do
              {key, option}
            end)
           |> then(fn by_name ->
             Enum.reduce(@old_names, by_name, fn {old, name}, acc ->
               Map.put(acc, old, Map.fetch!(by_name, name))
             end)
           end)

  @defaults Map.new(@options, &{&1.name, &1.default})

  # Options whose value is something to call: a function from a script, or
  # the name of one (`Module.function`) from `:set`.
  @callable ~w(operatorfunc omnifunc completefunc tagfunc findfunc thesaurusfunc quickfixtextfunc
               formatexpr foldexpr indentexpr includeexpr diffexpr patchexpr charconvert
               foldtext statuscolumn)

  @doc "Every option, by name."
  @spec all() :: [option]
  def all, do: @options

  @doc "The options VimScenic has built: those with a description."
  @spec built() :: [option]
  def built, do: Enum.filter(@options, & &1.doc)

  @doc """
  An option by its name or its short name, or by a name Vim had for it that
  Neovim still takes (`viminfo` is `'shada'`).

      iex> {:ok, option} = VimScenic.Core.Options.fetch("ts")
      iex> {option.name, option.type, option.scope, option.default}
      {"tabstop", :number, :buffer, 8}
      iex> VimScenic.Core.Options.fetch("nosuchoption")
      :error
  """
  @spec fetch(String.t()) :: {:ok, option} | :error
  def fetch(name), do: Map.fetch(@by_name, name)

  @doc "The default of an option, by its full name."
  @spec default(String.t()) :: value
  def default(name), do: Map.fetch!(@defaults, name)

  @doc """
  The value of an option read through stores, nearest first: the first that
  holds it, or its default.

      iex> VimScenic.Core.Options.get("tabstop", [%{}, %{"tabstop" => 4}])
      4
      iex> VimScenic.Core.Options.get("tabstop", [%{}, %{}])
      8
  """
  @spec get(String.t(), [store]) :: value
  def get(name, []), do: Map.fetch!(@defaults, name)

  def get(name, [store | rest]) do
    case store do
      %{^name => value} -> value
      _ -> get(name, rest)
    end
  end

  @doc """
  The value text typed after `name=` stands for, or why it is no value for
  the option: the start of Vim's message, for the caller to finish with
  what was typed. A number is checked as `check/2` checks it.

      iex> {:ok, option} = VimScenic.Core.Options.fetch("tabstop")
      iex> VimScenic.Core.Options.cast(option, "4")
      {:ok, 4}
      iex> VimScenic.Core.Options.cast(option, "four")
      {:error, "E521: Number required after ="}
  """
  @spec cast(option, String.t()) :: {:ok, value} | {:error, String.t()}
  def cast(%{type: :number} = option, text) do
    case Integer.parse(text) do
      {n, ""} -> with(:ok <- check(option, n), do: {:ok, n})
      _ -> {:error, "E521: Number required after ="}
    end
  end

  def cast(%{type: :boolean}, _text), do: {:error, "E474: Invalid argument"}

  def cast(%{type: :string} = option, text), do: with(:ok <- check(option, text), do: {:ok, text})

  @doc """
  Whether a value is one the option can hold: of its type, and within what
  Vim allows it (a tab is at least one column wide). An error is the start
  of Vim's message.
  """
  @spec check(option, term) :: :ok | {:error, String.t()}
  def check(%{type: :boolean}, value) when is_boolean(value), do: :ok

  def check(%{type: :number, name: name}, value) when is_integer(value) do
    cond do
      name in ~w(tabstop) and value < 1 ->
        {:error, "E487: Argument must be positive"}

      name in ~w(shiftwidth scrolloff timeoutlen) and value < 0 ->
        {:error, "E487: Argument must be positive"}

      # (Neovim has no input method of its own: 2 is not a value there)
      name == "iminsert" and value not in 0..1 ->
        {:error, "E474: Invalid argument"}

      name == "imsearch" and value not in -1..1 ->
        {:error, "E474: Invalid argument"}

      true ->
        :ok
    end
  end

  def check(%{type: :string, name: "clipboard"}, value) when is_binary(value) do
    # `unnamed` (the selection, `"*`), `unnamedplus` (the clipboard, `"+`)
    # or both
    flags = String.split(value, ",", trim: true)

    if Enum.all?(flags, &(&1 in ["unnamed", "unnamedplus"])) and flags == Enum.uniq(flags),
      do: :ok,
      else: {:error, "E474: Invalid argument"}
  end

  def check(%{type: :string, name: "jumpoptions"}, value) when is_binary(value) do
    flags = String.split(value, ",", trim: true)

    if Enum.all?(flags, &(&1 in ["stack", "view", "clean"])),
      do: :ok,
      else: {:error, "E474: Invalid argument"}
  end

  def check(%{type: :string, name: "selection"}, value) when is_binary(value) do
    if value in ["inclusive", "exclusive", "old"], do: :ok, else: {:error, "E474: Invalid argument"}
  end

  def check(%{type: :string, name: name}, value)
      when is_binary(value) and name in ["selectmode", "keymodel"] do
    known = %{"selectmode" => ~w(mouse key cmd), "keymodel" => ~w(startsel stopsel)}[name]

    if Enum.all?(String.split(value, ",", trim: true), &(&1 in known)),
      do: :ok,
      else: {:error, "E474: Invalid argument"}
  end

  def check(%{type: :string, name: "langmap"}, value) when is_binary(value) do
    with {:ok, _table} <- VimScenic.Core.Langmap.parse(value), do: :ok
  end

  def check(%{type: :string}, value) when is_binary(value), do: :ok

  def check(%{type: :string, name: name}, value) when is_function(value) and name in @callable,
    do: :ok

  def check(_option, _value), do: {:error, "E474: Invalid argument"}

  @doc """
  An option and a value as `:set` shows them, and would take them back.

      iex> {:ok, option} = VimScenic.Core.Options.fetch("et")
      iex> VimScenic.Core.Options.show(option, false)
      "noexpandtab"
      iex> {:ok, option} = VimScenic.Core.Options.fetch("ts")
      iex> VimScenic.Core.Options.show(option, 4)
      "  tabstop=4"
  """
  @spec show(option, value) :: String.t()
  def show(%{type: :boolean, name: name}, value), do: if(value, do: "  ", else: "no") <> name
  def show(%{name: name}, value) when is_function(value), do: "  #{name}=#{inspect(value)}"
  def show(%{name: name}, value), do: "  #{name}=#{value}"
end
