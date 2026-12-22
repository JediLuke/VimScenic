defmodule VimScenic.Core.Vim.Table do
  @moduledoc """
  Vim's key commands: every one in the key indexes of the Neovim release the
  parity plan is pinned to, by mode, as the keys typed for it.

  The interpreter (`VimScenic.Core.Vim`) asks this table about keys its own
  grammar does not know. A key Vim has and VimScenic has not built yet is
  then answered as such, taking whatever follows it in Vim (the character
  after `gr`, the motion after `gq`), so that it is never read as some other
  command: without the table `]f` would be `f` waiting for a character, and
  `gqap` would be `a` followed by a typed `p`.

  The table is `priv/vim_keys.exs`, written by `scripts/parity/key_table.py`
  and read when this module is compiled.
  """

  alias VimScenic.Core.Keys

  @type mode :: :normal | :visual | :insert | :cmdline | :operator | :object
  @type entry :: %{
          mode: mode,
          section: String.t(),
          tag: String.t(),
          key: String.t(),
          keys: [Keys.key()],
          arg: nil | :char | :char2 | :motion,
          shown: String.t()
        }

  @file_path Path.expand("../../../../priv/vim_keys.exs", __DIR__)
  @external_resource @file_path
  {table, _} = Code.eval_file(@file_path)

  @entries (for {mode, section, tag, key, keys, arg, shown} <- table do
              %{
                mode: mode,
                section: section,
                tag: tag,
                key: key,
                keys: Keys.parse(keys),
                arg: arg,
                shown: shown
              }
            end)

  @by_mode Enum.group_by(@entries, & &1.mode)

  @doc "Every entry."
  @spec all() :: [entry]
  def all, do: @entries

  @doc "The entries of one mode."
  @spec all(mode) :: [entry]
  def all(mode), do: Map.get(@by_mode, mode, [])

  @doc """
  What Vim makes of `keys` in a mode.

    * `{:command, entry}`: they are a command of Vim's, complete with what
      it takes after its keys (an operator is complete without its motion)
    * `:wait`: they begin one or more commands, or a command's argument is
      still to come
    * `:none`: Vim has no such command

      iex> {:command, entry} = VimScenic.Core.Vim.Table.lookup(:normal, ["g", "q"])
      iex> {entry.tag, entry.arg}
      {"gq", :motion}
      iex> VimScenic.Core.Vim.Table.lookup(:normal, ["g", "r"])
      :wait
      iex> VimScenic.Core.Vim.Table.lookup(:normal, ["<F5>"])
      :none
  """
  @spec lookup(mode, [Keys.key()]) :: {:command, entry} | :wait | :none
  def lookup(mode, keys) do
    entries = all(mode)
    n = length(keys)

    complete =
      entries
      |> Enum.filter(&(List.starts_with?(keys, &1.keys) and n == length(&1.keys) + arity(&1.arg)))
      |> Enum.max_by(&length(&1.keys), fn -> nil end)

    cond do
      complete != nil -> {:command, complete}
      Enum.any?(entries, &begins?(&1, keys, n)) -> :wait
      true -> :none
    end
  end

  @doc """
  The operator `keys` begin with, when Vim has one there: `{entry, rest}`,
  where `rest` is what was typed after the operator's own keys.
  """
  @spec operator([Keys.key()]) :: {entry, [Keys.key()]} | nil
  def operator(keys) do
    all(:normal)
    |> Enum.filter(&(&1.arg == :motion and List.starts_with?(keys, &1.keys)))
    |> Enum.max_by(&length(&1.keys), fn -> nil end)
    |> case do
      nil -> nil
      entry -> {entry, Enum.drop(keys, length(entry.keys))}
    end
  end

  # the keys a command takes after its own
  defp arity(:char), do: 1
  defp arity(:char2), do: 2
  defp arity(_), do: 0

  # `keys` are the start of the entry's keys, or all of them with part of
  # its argument
  defp begins?(entry, keys, n) do
    own = length(entry.keys)

    (n < own and List.starts_with?(entry.keys, keys)) or
      (n >= own and n < own + arity(entry.arg) and List.starts_with?(keys, entry.keys))
  end
end
