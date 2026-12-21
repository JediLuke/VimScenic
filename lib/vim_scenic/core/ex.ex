defmodule VimScenic.Core.Ex do
  @moduledoc """
  Parsing for `:` command lines.

  `parse/1` splits a line into an optional range, a command name, a `!` and
  the rest. It does not know what the commands are; the workspace looks the
  name up among its aliases. Addresses stay symbolic (`{:cur, 0}`, `{:last,
  0}`) because only the buffer knows where the cursor and the last line are.
  """

  @type address ::
          {:abs, non_neg_integer}
          | {:cur, integer}
          | {:last, integer}
          | {:mark, String.t(), integer}
  @type range :: :all | {address, address}
  @type t :: %{range: range | nil, name: String.t(), bang: boolean, arg: String.t()}

  @spec parse(String.t()) :: {:ok, t} | {:error, String.t()}
  def parse(text) do
    text = text |> String.trim_leading(":") |> String.trim()

    with {:ok, range, rest} <- range(text) do
      case Regex.run(~r/^([a-zA-Z]*)(!?)\s*(.*)$/su, String.trim_leading(rest)) do
        [_, name, bang, arg] -> {:ok, %{range: range, name: name, bang: bang == "!", arg: arg}}
        _ -> {:error, "Not an editor command: #{text}"}
      end
    end
  end

  defp range("%" <> rest), do: {:ok, :all, rest}

  defp range(text) do
    case address(text) do
      {:ok, a, "," <> rest} ->
        case address(rest) do
          {:ok, b, rest} -> {:ok, {a, b}, rest}
          :none -> {:ok, {a, {:cur, 0}}, rest}
        end

      {:ok, a, rest} ->
        {:ok, {a, a}, rest}

      :none ->
        {:ok, nil, text}
    end
  end

  defp address(text) do
    base =
      case text do
        "." <> rest ->
          {{:cur, 0}, rest}

        "$" <> rest ->
          {{:last, 0}, rest}

        "'<" <> rest ->
          {{:mark, "<", 0}, rest}

        "'>" <> rest ->
          {{:mark, ">", 0}, rest}

        _ ->
          cond do
            # `+2` and `-1` count from the current line; a bare sign is not a number
            text =~ ~r/^[+-]\d/ ->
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
      {addr, rest} -> offsets(addr, rest)
    end
  end

  defp offsets(addr, rest) do
    case Regex.run(~r/^([+-])(\d+)(.*)$/s, rest) do
      [_, sign, digits, tail] ->
        n = String.to_integer(digits) * if(sign == "-", do: -1, else: 1)
        offsets(shift(addr, n), tail)

      _ ->
        {:ok, addr, rest}
    end
  end

  defp shift({:abs, n}, by), do: {:abs, max(n + by, 0)}
  defp shift({:cur, n}, by), do: {:cur, n + by}
  defp shift({:last, n}, by), do: {:last, n + by}
  defp shift({:mark, m, n}, by), do: {:mark, m, n + by}

  @doc """
  Split the argument of `:s`: `/pattern/replacement/flags`, with any
  punctuation as the delimiter. A delimiter in the pattern or replacement is
  written with a backslash.
  """
  @spec substitute(String.t()) ::
          {:ok, {String.t(), String.t(), [String.t()]}} | {:error, String.t()}
  def substitute(""), do: {:error, "No previous substitute"}

  def substitute(arg) do
    {delim, rest} = String.next_grapheme(arg)

    if delim =~ ~r/^[[:alnum:]\s"|\\]$/u do
      {:error, "Regular expressions can't be delimited by letters"}
    else
      case split_unescaped(rest, delim) do
        [pattern] ->
          {:ok, {pattern, "", []}}

        [pattern, replacement] ->
          {:ok, {pattern, replacement, []}}

        [pattern, replacement, flags | _] ->
          {:ok, {pattern, replacement, String.graphemes(String.trim(flags))}}
      end
    end
  end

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

  defp split_unescaped(text, delim), do: do_split(String.graphemes(text), delim, "", [])

  defp do_split([], _delim, cur, acc), do: Enum.reverse([cur | acc])
  defp do_split(["\\", d | rest], d, cur, acc), do: do_split(rest, d, cur <> d, acc)
  defp do_split(["\\", g | rest], d, cur, acc), do: do_split(rest, d, cur <> "\\" <> g, acc)
  defp do_split([d | rest], d, cur, acc), do: do_split(rest, d, "", [cur | acc])
  defp do_split([g | rest], d, cur, acc), do: do_split(rest, d, cur <> g, acc)
end
