defmodule VimScenic.Core.Ex do
  @moduledoc """
  Parsing for `:` command lines.

  `parse/1` splits a line into an optional range, the command's name, a `!`
  and the rest. The name is resolved against Vim's command table
  (`VimScenic.Core.Ex.Table`): `command` is `{:vim, full_name}` for one of
  Vim's commands, however it was abbreviated, and `{:own, name}` for a name
  that begins with a capital letter, which is how Vim names every command
  that is not built in. Whether the editor has the command is for the
  workspace to say. Addresses stay symbolic (`{:cur, 0}`, `{:last, 0}`)
  because only the buffer knows where the cursor and the last line are.
  """

  alias VimScenic.Core.Ex.Table

  @type address ::
          {:abs, non_neg_integer}
          | {:cur, integer}
          | {:last, integer}
          | {:mark, String.t(), integer}
          | {:pattern, String.t() | :last_search | :last_substitute, :forward | :backward, integer}
  @type range :: :all | {address, address}
  @type command :: {:vim, String.t()} | {:own, String.t()} | nil
  @type t :: %{
          range: range | nil,
          name: String.t(),
          command: command,
          bang: boolean,
          arg: String.t()
        }

  @doc """
  Parse a command line.

  `name` is the name as typed and `command` what it stands for; a line that
  is only a range has the name `""`. `arg` is everything after the name and
  its `!`, less the white space before it; white space at its end is kept,
  since to `:s` it is text.

      iex> VimScenic.Core.Ex.parse("2,5w! copy.txt")
      {:ok,
       %{range: {{:abs, 1}, {:abs, 4}}, name: "w", command: {:vim, "write"}, bang: true, arg: "copy.txt"}}
  """
  @spec parse(String.t()) :: {:ok, t} | {:error, String.t()}
  def parse(text) do
    text = skip(text)

    with {:ok, range, rest} <- range(text) do
      {name, rest} = rest |> skip() |> Table.split()

      cond do
        name == "" and String.trim(rest) == "" ->
          {:ok, %{range: range, name: "", command: nil, bang: false, arg: ""}}

        name == "" ->
          {:error, "E492: Not an editor command: #{String.trim(text)}"}

        true ->
          # `:!!` is `:!` given a `!`, not `:!` with a bang
          {bang, arg} =
            case rest do
              "!" <> more when name != "!" -> {true, more}
              _ -> {false, rest}
            end

          {:ok,
           %{
             range: range,
             name: name,
             command: command(name),
             bang: bang,
             arg: String.trim_leading(arg)
           }}
      end
    end
  end

  @doc """
  Whether the editor can find the lines a range names. Marks other than
  those of the last selection, and patterns used as addresses, are parsed
  and not yet followed; a range that uses one is refused, with the reason,
  so that it is never read as some other line.
  """
  @spec check_range(range | nil) :: :ok | {:error, String.t()}
  def check_range({a, b}), do: with(:ok <- check_address(a), do: check_address(b))
  def check_range(_), do: :ok

  defp check_address({:mark, name, _}) when name not in ["<", ">"],
    do: {:error, "Marks are not in this version"}

  defp check_address({:pattern, _, _, _}),
    do: {:error, "A pattern as a line address is not in this version"}

  defp check_address(_), do: :ok

  # White space and colons before a range or a name count for nothing.
  defp skip(text), do: String.replace(text, ~r/^[\s:]+/u, "")

  defp command(name) do
    case Table.full(name) do
      {:ok, full} -> {:vim, full}
      :error -> if name =~ ~r/^[A-Z]/, do: {:own, name}, else: nil
    end
  end

  defp range("%" <> rest), do: {:ok, :all, rest}
  # the last Visual area, as `'<,'>`
  defp range("*" <> rest), do: {:ok, {{:mark, "<", 0}, {:mark, ">", 0}}, rest}

  defp range(text) do
    case address(text) do
      {:ok, a, "," <> rest} ->
        case address(rest) do
          {:ok, b, rest} -> {:ok, {a, b}, rest}
          :none -> {:ok, {a, {:cur, 0}}, rest}
          {:error, _} = error -> error
        end

      {:ok, a, rest} ->
        {:ok, {a, a}, rest}

      :none ->
        {:ok, nil, text}

      {:error, _} = error ->
        error
    end
  end

  defp address(text) do
    base =
      case text do
        "." <> rest ->
          {{:cur, 0}, rest}

        "$" <> rest ->
          {{:last, 0}, rest}

        "'" <> rest ->
          case String.next_grapheme(rest) do
            {mark, rest} -> {{:mark, mark, 0}, rest}
            nil -> {:error, "E20: Mark not set"}
          end

        "\\/" <> rest ->
          {{:pattern, :last_search, :forward, 0}, rest}

        "\\?" <> rest ->
          {{:pattern, :last_search, :backward, 0}, rest}

        "\\&" <> rest ->
          {{:pattern, :last_substitute, :forward, 0}, rest}

        <<delim, rest::binary>> when delim in [?/, ??] ->
          {pattern, rest} = until(rest, <<delim>>)
          {{:pattern, pattern, if(delim == ?/, do: :forward, else: :backward), 0}, rest}

        _ ->
          cond do
            # `+2`, `-1` and a bare `+` count from the current line
            text =~ ~r/^[+-]/ ->
              {{:cur, 0}, text}

            match?({n, _} when n >= 0, Integer.parse(text)) ->
              {n, rest} = Integer.parse(text)
              {{:abs, max(n - 1, 0)}, rest}

            true ->
              nil
          end
      end

    case base do
      nil -> :none
      {:error, _} = error -> error
      {addr, rest} -> offsets(addr, rest)
    end
  end

  # A pattern used as an address: up to its closing delimiter, which may be
  # left off at the end of the line; `\/` in it is a `/`.
  defp until(text, delim) do
    case do_split(String.graphemes(text), delim, "", []) do
      [pattern] -> {pattern, ""}
      [pattern | rest] -> {pattern, Enum.join(rest, delim)}
    end
  end

  # `+3`, `-2`, and a sign with no number, which is one line.
  defp offsets(addr, rest) do
    case Regex.run(~r/^([+-])(\d*)(.*)$/s, rest) do
      [_, sign, digits, tail] ->
        n = if digits == "", do: 1, else: String.to_integer(digits)
        offsets(shift(addr, if(sign == "-", do: -n, else: n)), tail)

      _ ->
        {:ok, addr, rest}
    end
  end

  defp shift({:abs, n}, by), do: {:abs, max(n + by, 0)}
  defp shift({:cur, n}, by), do: {:cur, n + by}
  defp shift({:last, n}, by), do: {:last, n + by}
  defp shift({:mark, m, n}, by), do: {:mark, m, n + by}
  defp shift({:pattern, p, dir, n}, by), do: {:pattern, p, dir, n + by}

  @doc """
  Split the argument of `:s`: `/pattern/replacement/flags`, with any
  punctuation as the delimiter. A delimiter in the pattern or replacement is
  written with a backslash, which stays (it is the pattern's and the
  replacement's to read), and a delimiter inside a collection of the
  pattern is part of it: `:s/[/.]/-/`. A `[` that nothing closes takes the
  rest of the line for the pattern, as in Vim.
  """
  @spec substitute(String.t()) ::
          {:ok, {String.t(), String.t(), [String.t()]}} | {:error, String.t()}
  @no_repeat "Repeating the last substitute is not in this version"
  def substitute(arg) do
    case String.next_grapheme(arg) do
      # `:s` alone, `:s g` and `:sg` do the last substitute again
      nil ->
        {:error, @no_repeat}

      {delim, rest} ->
        cond do
          # what Vim reads as flags for the last substitute, not as a delimiter
          delim =~ ~r/^[0-9cegriIp|"]$/ ->
            {:error, @no_repeat}

          delim =~ ~r/^[[:alnum:]\s"|\\]$/u ->
            {:error, "E146: Regular expressions can't be delimited by letters"}

          true ->
            case pattern_end(String.graphemes(rest), delim, true, []) do
              {pattern, nil} ->
                {:ok, {pattern, "", []}}

              {pattern, rest} ->
                case replacement_end(rest, delim, []) do
                  {replacement, nil} -> {:ok, {pattern, replacement, []}}
                  {replacement, flags} -> flags(pattern, replacement, Enum.join(flags))
                end
            end
        end
    end
  end

  # The flags VimScenic has: g (every match on a line), i and I (case),
  # n (count, change nothing), e (no match is no error). Vim's others are
  # refused by name; a flag that asks for something to be confirmed or
  # shown must not be dropped and the change made regardless.
  defp flags(pattern, replacement, flags) do
    flags = flags |> String.trim() |> String.graphemes()

    case Enum.find(flags, &(&1 not in ~w(g i I n e))) do
      nil ->
        {:ok, {pattern, replacement, flags}}

      flag ->
        if flag =~ ~r/^[&c#lpr0-9 ]$/,
          do: {:error, "The #{flag_name(flag)} of :s is not in this version"},
          else: {:error, "E488: Trailing characters: #{Enum.join(flags)}"}
    end
  end

  defp flag_name(flag) when flag in ~w(& c # l p r), do: "#{flag} flag"
  defp flag_name(_digit_or_space), do: "count"

  @doc """
  The fields of a delimited argument such as `/pattern/replacement/flags`:
  everything between occurrences of its first character, an escaped
  delimiter (`\\/`) being part of a field.

      iex> VimScenic.Core.Ex.fields("/a b/c d/")
      ["a b", "c d", ""]
  """
  @spec fields(String.t()) :: [String.t()]
  def fields(""), do: []

  def fields(text) do
    {delim, rest} = String.split_at(text, 1)
    split_unescaped(rest, delim)
  end

  @doc """
  A file name as typed after a command. The rest of the line is the name,
  spaces and all; a backslash before a space is dropped, so the name can
  also be typed the way Vim wants it: `:e my\\ notes.txt`.
  """
  @spec file_name(String.t()) :: String.t()
  def file_name(text), do: String.replace(text, "\\ ", " ")

  @doc "Split words the way a shell would for simple cases: quotes group, backslash escapes."
  @spec words(String.t()) :: [String.t()]
  def words(text), do: do_words(String.graphemes(text), "", [], nil)

  defp do_words([], cur, acc, _q), do: Enum.reverse(if cur == "", do: acc, else: [cur | acc])
  # A backslash keeps a space or a quote in the word. Before anything else
  # it stays where it is: the word is most often a pattern, and `\d` or
  # `\1` must reach the pattern compiler as written.
  defp do_words(["\\", g | rest], cur, acc, q) when g in [" ", "\t", "\"", "'"],
    do: do_words(rest, cur <> g, acc, q)

  defp do_words(["\\", g | rest], cur, acc, q), do: do_words(rest, cur <> "\\" <> g, acc, q)
  defp do_words([q | rest], cur, acc, q), do: do_words(rest, cur, acc, nil)
  defp do_words([g | rest], cur, acc, nil) when g in ["\"", "'"], do: do_words(rest, cur, acc, g)

  defp do_words([g | rest], cur, acc, nil) when g in [" ", "\t"] do
    do_words(rest, "", if(cur == "", do: acc, else: [cur | acc]), nil)
  end

  defp do_words([g | rest], cur, acc, q), do: do_words(rest, cur <> g, acc, q)

  # Where the pattern of `:s` ends (Vim's skip_regexp): at the delimiter,
  # unless it comes after a backslash or inside a collection. `magic?` is
  # whether a bare `[` starts a collection: not after `\V`, where `\[` does.
  defp pattern_end([], _delim, _magic?, acc), do: {join(acc), nil}
  defp pattern_end([delim | rest], delim, _magic?, acc), do: {join(acc), rest}

  defp pattern_end(["[" | rest], delim, true, acc), do: collection(rest, delim, true, ["[" | acc])

  defp pattern_end(["\\", "[" | rest], delim, false, acc),
    do: collection(rest, delim, false, ["[", "\\" | acc])

  defp pattern_end(["\\", g | rest], delim, magic?, acc) do
    magic? =
      case g do
        "v" -> true
        "V" -> false
        _ -> magic?
      end

    pattern_end(rest, delim, magic?, [g, "\\" | acc])
  end

  defp pattern_end([g | rest], delim, magic?, acc), do: pattern_end(rest, delim, magic?, [g | acc])

  # a collection, to its `]`: with none, the rest of the line is the pattern
  defp collection(rest, delim, magic?, acc) do
    case inside(rest) do
      {taken, ["]" | rest]} -> pattern_end(rest, delim, magic?, ["]" | Enum.reverse(taken) ++ acc])
      {taken, []} -> {join(Enum.reverse(taken) ++ acc), nil}
    end
  end

  # what is inside a collection (Vim's skip_anyof)
  defp inside(["^" | rest]), do: after_first(rest, ["^"])
  defp inside(rest), do: after_first(rest, [])

  defp after_first([g | rest], taken) when g in ["]", "-"], do: items(rest, [g | taken])
  defp after_first(rest, taken), do: items(rest, taken)

  defp items([], taken), do: {Enum.reverse(taken), []}
  defp items(["]" | _] = rest, taken), do: {Enum.reverse(taken), rest}
  defp items(["-", g | rest], taken) when g != "]", do: items(rest, [g, "-" | taken])

  defp items(["\\", g | rest], taken) when g in ~w(] ^ - n \\ r t e b d o x u U),
    do: items(rest, [g, "\\" | taken])

  # [:alpha:], [=a=] and [.a.] go as one
  defp items(["[", kind | rest], taken) when kind in [":", "=", "."] do
    case Enum.split_while(rest, &(&1 != kind)) do
      {name, [^kind, "]" | rest]} ->
        items(rest, ["]", kind | Enum.reverse(name)] ++ [kind, "[" | taken])

      _ ->
        items([kind | rest], ["[" | taken])
    end
  end

  defp items([g | rest], taken), do: items(rest, [g | taken])

  # where the replacement ends: at the delimiter that no backslash is before
  defp replacement_end([], _delim, acc), do: {join(acc), nil}
  defp replacement_end([delim | rest], delim, acc), do: {join(acc), rest}

  defp replacement_end(["\\", g | rest], delim, acc),
    do: replacement_end(rest, delim, [g, "\\" | acc])

  defp replacement_end([g | rest], delim, acc), do: replacement_end(rest, delim, [g | acc])

  defp join(reversed), do: reversed |> Enum.reverse() |> Enum.join()

  defp split_unescaped(text, delim), do: do_split(String.graphemes(text), delim, "", [])

  defp do_split([], _delim, cur, acc), do: Enum.reverse([cur | acc])
  defp do_split(["\\", d | rest], d, cur, acc), do: do_split(rest, d, cur <> d, acc)
  defp do_split(["\\", g | rest], d, cur, acc), do: do_split(rest, d, cur <> "\\" <> g, acc)
  defp do_split([d | rest], d, cur, acc), do: do_split(rest, d, "", [cur | acc])
  defp do_split([g | rest], d, cur, acc), do: do_split(rest, d, cur <> g, acc)
end
