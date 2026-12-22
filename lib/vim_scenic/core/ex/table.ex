defmodule VimScenic.Core.Ex.Table do
  @moduledoc """
  The names of Vim's Ex commands: every command of the Neovim release the
  parity plan is pinned to, with the shortest abbreviation it answers to.

  A command line names a command by any abbreviation between the shortest
  and the full name: `:s`, `:su`, `:sub` … `:substitute` are one command,
  and `:sus` is another (`:suspend`). The table says which, for commands
  VimScenic has and for those it does not have yet, so that a command not
  built is answered as such and its name is never taken for something else.

  The table is `priv/ex_commands.exs`, written by
  `scripts/parity/ex_table.py` and read when this module is compiled.
  """

  @file_path Path.expand("../../../../priv/ex_commands.exs", __DIR__)
  @external_resource @file_path
  {table, _} = Code.eval_file(@file_path)
  @table table

  # every form a command answers to, to its full name
  @forms (for {full, short} <- @table,
              n <- String.length(short)..String.length(full),
              into: %{} do
            {String.slice(full, 0, n), full}
          end)

  @shorts Map.new(@table)

  # The one-character commands that are not letters.
  @symbols ~w(@ ! = > < & ~ #)

  @doc "Every command as `{full name, shortest abbreviation}`."
  @spec all() :: [{String.t(), String.t()}]
  def all, do: @table

  @doc """
  The command a typed name stands for.

      iex> VimScenic.Core.Ex.Table.full("s")
      {:ok, "substitute"}
      iex> VimScenic.Core.Ex.Table.full("sus")
      {:ok, "suspend"}
      iex> VimScenic.Core.Ex.Table.full("xyzzy")
      :error
  """
  @spec full(String.t()) :: {:ok, String.t()} | :error
  def full(typed), do: Map.fetch(@forms, typed)

  @doc "Whether `name` is the full name of one of Vim's commands."
  @spec command?(String.t()) :: boolean
  def command?(name), do: is_map_key(@shorts, name)

  @doc """
  The shortest abbreviation of a command, by its full name.

      iex> VimScenic.Core.Ex.Table.short("substitute")
      "s"
  """
  @spec short(String.t()) :: String.t()
  def short(full), do: Map.fetch!(@shorts, full)

  @doc """
  A command written as Vim's manual writes it: the part that may be left off
  in brackets.

      iex> VimScenic.Core.Ex.Table.written("write")
      "w[rite]"
      iex> VimScenic.Core.Ex.Table.written("wq")
      "wq"
  """
  @spec written(String.t()) :: String.t()
  def written(full) do
    case Map.fetch(@shorts, full) do
      {:ok, ^full} -> full
      {:ok, short} -> short <> "[" <> String.replace_prefix(full, short, "") <> "]"
      :error -> full
    end
  end

  @doc """
  Split the start of a command line (after its range) into the name typed
  and what follows it.

  Vim's rules for where a name ends: letters, and no further, so that
  `:b2` is `:b` with `2`. One of `@ ! = > < & ~ #` is a name by itself. A
  name that begins with a capital may go on with digits (`:Tree2`), as may
  the `py` commands (`:py3`). Three commands take what follows them with no
  space between: `:k` its mark (`:ka`), `:s` its flags (`:sg`), and
  `:delete` an `l` or `p` (`:dl`).

      iex> VimScenic.Core.Ex.Table.split("w! name")
      {"w", "! name"}
      iex> VimScenic.Core.Ex.Table.split("sgi")
      {"s", "gi"}
      iex> VimScenic.Core.Ex.Table.split("dl")
      {"d", "l"}
      iex> VimScenic.Core.Ex.Table.split("!ls")
      {"!", "ls"}
  """
  @spec split(String.t()) :: {String.t(), String.t()}
  def split(text) do
    cond do
      k?(text) -> String.split_at(text, 1)
      s_with_flags?(text) -> String.split_at(text, 1)
      true -> ordinary(text)
    end
  end

  defp ordinary(text) do
    {name, rest} = take(text, &letter?/1)

    cond do
      name == "" ->
        case String.first(text) do
          symbol when symbol in @symbols -> String.split_at(text, 1)
          _ -> {"", text}
        end

      String.starts_with?(name, "py") or (capital?(name) and not is_map_key(@forms, name)) ->
        {more, rest} = take(rest, &alnum?/1)
        {name <> more, rest}

      true ->
        delete_flag(name, rest)
    end
  end

  # `:dl`, `:dell`, `:deletep`: `:delete`, in any of its forms, with an `l`
  # or a `p` straight after it.
  defp delete_flag("d" <> _ = name, rest) do
    {body, flag} = String.split_at(name, -1)

    if flag in ["l", "p"] and body != "" and String.starts_with?("delete", body) and
         not String.starts_with?("delete", name),
       do: {body, flag <> rest},
       else: {name, rest}
  end

  defp delete_flag(name, rest), do: {name, rest}

  # `:k` may be followed at once by any character, the mark it sets; only
  # `:kee…` is another command (`:keepmarks` and its kin).
  defp k?("k" <> rest), do: not String.starts_with?(rest, "ee")
  defp k?(_), do: false

  # `:s` may be followed at once by its flags c, g, i, I and r, where that
  # does not spell another command (`:scriptnames`, `:sign`, `:silent`,
  # `:simalt`, `:srewind` …).
  defp s_with_flags?(<<"s", b, rest::binary>>) do
    c = fn i -> if byte_size(rest) > i, do: :binary.at(rest, i) end

    case b do
      ?c ->
        c.(0) == nil or (c.(0) not in ~c"sr" and (c.(1) == nil or (c.(1) != ?i and c.(2) != ?p)))

      ?g ->
        true

      ?i ->
        c.(0) not in ~c"mlg"

      ?I ->
        true

      ?r ->
        c.(0) != ?e

      _ ->
        false
    end
  end

  defp s_with_flags?(_), do: false

  defp take(text, fun) do
    n = text |> String.to_charlist() |> Enum.take_while(fun) |> length()
    String.split_at(text, n)
  end

  defp letter?(c), do: c in ?a..?z or c in ?A..?Z
  defp alnum?(c), do: letter?(c) or c in ?0..?9
  defp capital?(<<c, _::binary>>), do: c in ?A..?Z
end
