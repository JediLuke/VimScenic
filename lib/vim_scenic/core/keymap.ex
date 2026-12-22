defmodule VimScenic.Core.Keymap do
  @moduledoc """
  Key bindings as data.

  A keymap maps a key sequence, per mode, to a binding: a named command with
  arguments (`{"pane.split_vertical", []}`) or another key sequence
  (`{:keys, "<Esc>"}`). The editing grammar itself (operators, motions,
  counts) is not here; it is built into `VimScenic.Core.Vim`. Everything else
  a key can do is a binding, so changing the defaults is a change of data.
  """

  alias VimScenic.Core.Keys

  defstruct modes: %{}

  @type binding :: {String.t(), list} | {:keys, String.t()}
  @type t :: %__MODULE__{modes: %{atom => %{bindings: map, prefixes: MapSet.t()}}}

  @spec new([{atom, String.t(), binding}]) :: t
  def new(entries \\ []) do
    Enum.reduce(entries, %__MODULE__{}, fn {mode, keys, binding}, map ->
      put(map, mode, keys, binding)
    end)
  end

  @doc "Bind `keys` (Vim notation) in `mode`."
  @spec put(t, atom, String.t() | [Keys.key()], binding | String.t()) :: t
  def put(%__MODULE__{} = map, mode, keys, binding) do
    keys = if is_binary(keys), do: Keys.parse(keys), else: keys
    binding = if is_binary(binding), do: {binding, []}, else: binding
    entry = Map.get(map.modes, mode, %{bindings: %{}, prefixes: MapSet.new()})

    prefixes =
      Enum.reduce(1..(length(keys) - 1)//1, entry.prefixes, &MapSet.put(&2, Enum.take(keys, &1)))

    entry = %{bindings: Map.put(entry.bindings, keys, binding), prefixes: prefixes}
    %{map | modes: Map.put(map.modes, mode, entry)}
  end

  @spec delete(t, atom, String.t()) :: t
  def delete(%__MODULE__{} = map, mode, keys) do
    keys = Keys.parse(keys)

    case map.modes[mode] do
      nil ->
        map

      entry ->
        entries = for {k, b} <- Map.delete(entry.bindings, keys), do: {mode, k, b}
        rest = %{map | modes: Map.delete(map.modes, mode)}
        Enum.reduce(entries, rest, fn {m, k, b}, acc -> put(acc, m, k, b) end)
    end
  end

  @doc """
  Look `keys` up in a list of keymaps, first match wins.

  Returns `{:exact, binding}`, `:prefix` when the keys begin a longer binding,
  or `:none`.
  """
  @spec lookup([t | nil], atom, [Keys.key()]) :: {:exact, binding} | :prefix | :none
  def lookup(maps, mode, keys) do
    entries = for %__MODULE__{modes: %{^mode => entry}} <- maps, do: entry

    cond do
      entry = Enum.find(entries, &is_map_key(&1.bindings, keys)) -> {:exact, entry.bindings[keys]}
      Enum.any?(entries, &MapSet.member?(&1.prefixes, keys)) -> :prefix
      true -> :none
    end
  end

  @doc "Every binding, as `{mode, keys, binding}`."
  @spec to_list(t) :: [{atom, String.t(), binding}]
  def to_list(%__MODULE__{modes: modes}) do
    for {mode, entry} <- modes, {keys, binding} <- entry.bindings do
      {mode, Keys.format(keys), binding}
    end
    |> Enum.sort()
  end

  @doc "The keys bound to a command in a mode, for showing beside its name."
  @spec keys_for(t, atom, String.t()) :: [String.t()]
  def keys_for(%__MODULE__{} = map, mode, name) do
    for {^mode, keys, {^name, _}} <- to_list(map), do: keys
  end

  @doc """
  The bindings vim_scenic ships with. The leader map is empty.
  """
  @spec default() :: t
  def default do
    panes = [
      {:normal, "<C-w>s", "pane.split_horizontal"},
      {:normal, "<C-w><C-s>", "pane.split_horizontal"},
      {:normal, "<C-w>v", "pane.split_vertical"},
      {:normal, "<C-w><C-v>", "pane.split_vertical"},
      {:normal, "<C-w>h", "pane.focus_left"},
      {:normal, "<C-w>j", "pane.focus_down"},
      {:normal, "<C-w>k", "pane.focus_up"},
      {:normal, "<C-w>l", "pane.focus_right"},
      {:normal, "<C-w><C-h>", "pane.focus_left"},
      {:normal, "<C-w><C-j>", "pane.focus_down"},
      {:normal, "<C-w><C-k>", "pane.focus_up"},
      {:normal, "<C-w><C-l>", "pane.focus_right"},
      {:normal, "<C-w><Left>", "pane.focus_left"},
      {:normal, "<C-w><Down>", "pane.focus_down"},
      {:normal, "<C-w><Up>", "pane.focus_up"},
      {:normal, "<C-w><Right>", "pane.focus_right"},
      {:normal, "<C-w>w", "pane.focus_next"},
      {:normal, "<C-w><C-w>", "pane.focus_next"},
      {:normal, "<C-w>W", "pane.focus_previous"},
      {:normal, "<C-w>p", "pane.focus_last"},
      {:normal, "<C-w>c", "pane.close"},
      {:normal, "<C-w>q", "pane.quit"},
      {:normal, "<C-w>o", "pane.only"},
      {:normal, "<C-w><C-o>", "pane.only"}
    ]

    # the window commands work from Visual mode as well
    panes = panes ++ for({:normal, keys, command} <- panes, do: {:visual, keys, command})

    new(
      panes ++
        [
          # Neovim's own default: yank to the end of the line, as `D` deletes to it
          {:normal, "Y", {:keys, "y$"}},
          # the command bar
          {:normal, "<M-x>", "command.palette"},
          {:visual, "<M-x>", "command.palette"},
          {:insert, "<M-x>", "command.palette"},
          {:normal, "<M-:>", "eval.prompt"},
          # search results and diff hunks, from anywhere
          {:normal, "]q", "search.next_result"},
          {:normal, "[q", "search.previous_result"},
          {:normal, "]c", "diff.next_hunk"},
          {:normal, "[c", "diff.previous_hunk"},
          # (`]f` and `[f` are Vim's, the same as `gf`)
          {:normal, "]F", "diff.next_file"},
          {:normal, "[F", "diff.previous_file"},
          # misc
          {:normal, "<C-l>", "search.clear_highlight"},
          {:normal, "<C-g>", "buffer.info"},
          {:insert, "<C-S-v>", "edit.paste_clipboard"},
          {:insert, "<S-Insert>", "edit.paste_clipboard"}
        ]
    )
    |> menu_keys()
  end

  # F10 opens the first menu and Alt with a menu's letter opens that one,
  # whatever is being done at the time.
  defp menu_keys(map) do
    letters =
      [{"f", "file"}, {"e", "edit"}, {"s", "search"}, {"v", "view"}, {"g", "go"}] ++
        [{"t", "tools"}, {"h", "help"}]

    for mode <- [:normal, :visual, :insert], reduce: map do
      map ->
        map = put(map, mode, "<F10>", "menu.open")

        Enum.reduce(letters, map, fn {letter, id}, map ->
          put(map, mode, "<M-#{letter}>", {"menu.open", [id]})
        end)
    end
  end
end
