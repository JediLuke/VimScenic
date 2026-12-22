defmodule VimScenic.Core.Langmap do
  @moduledoc """
  `'langmap'`: characters of another keyboard layout that stand for the
  characters Vim's commands are, so that Normal mode can be used without
  switching the keyboard back.

  The value is a list of parts between commas, each one of two forms:
  pairs written one after another (`aAbB`: `a` is `A`, `b` is `B`), or two
  lists either side of a semicolon (`ab;AB`). A backslash takes the next
  character as itself. `parse/1` reads it as Vim's `did_set_langmap` does,
  with its two errors.

  The table says what a typed character is where a command is expected: in
  Normal and Visual mode and after an operator, and never for text (in
  Insert mode, on the command line, after `f` or `r`). What comes from a
  mapping is left alone unless `'langremap'` is set.
  """

  @type t :: %{String.t() => String.t()}

  @doc """
  The table for a value of the option.

      iex> VimScenic.Core.Langmap.parse("aAbB,xy;XY")
      {:ok, %{"a" => "A", "b" => "B", "x" => "X", "y" => "Y"}}
      iex> VimScenic.Core.Langmap.parse("ab;A")
      {:error, "E357: 'langmap': Matching character missing for b"}
      iex> VimScenic.Core.Langmap.parse("ab;ABC")
      {:error, "E358: 'langmap': Extra characters after semicolon: C"}
  """
  @spec parse(String.t()) :: {:ok, t} | {:error, String.t()}
  def parse(value) when is_binary(value) do
    chars = value |> String.codepoints() |> List.to_tuple()
    part(chars, 0, %{})
  catch
    {:langmap, message} -> {:error, message}
  end

  defp at(chars, i) when i < tuple_size(chars), do: elem(chars, i)
  defp at(_chars, _i), do: nil

  # One part, up to its comma: find out which form it has, then read it.
  defp part(chars, p, table) do
    if at(chars, p) == nil do
      {:ok, table}
    else
      second =
        case chars |> ends(p) |> then(&{&1, at(chars, &1)}) do
          {q, ";"} -> q + 1
          _ -> nil
        end

      pairs(chars, p, second, table)
    end
  end

  # where the comma, the semicolon or the end of the value is
  defp ends(chars, q) do
    case at(chars, q) do
      c when c in [nil, ",", ";"] -> q
      "\\" -> if at(chars, q + 1) == nil, do: ends(chars, q + 1), else: ends(chars, q + 2)
      _ -> ends(chars, q + 1)
    end
  end

  defp pairs(chars, p, second, table) do
    case at(chars, p) do
      nil ->
        {:ok, table}

      "," ->
        part(chars, p + 1, table)

      _ ->
        p = escaped(chars, p)
        from = at(chars, p)

        # the character it stands for: the next one, or the one at the same
        # place after the semicolon
        {p, second, to} =
          if second == nil do
            p = p + 1

            case at(chars, p) do
              "," -> {p, nil, nil}
              "\\" -> {p + 1, nil, at(chars, p + 1)}
              c -> {p, nil, c}
            end
          else
            case at(chars, second) do
              "," -> {p, second, nil}
              "\\" -> {p, second + 1, at(chars, second + 1)}
              c -> {p, second, c}
            end
          end

        if to == nil,
          do: throw({:langmap, "E357: 'langmap': Matching character missing for #{from}"})

        table = Map.put(table, from, to)
        p = p + 1

        cond do
          second == nil ->
            pairs(chars, p, nil, table)

          at(chars, p) == ";" ->
            # the first list is done: nothing but a comma may follow the second
            rest = second + 1

            case at(chars, rest) do
              nil ->
                {:ok, table}

              "," ->
                part(chars, rest + 1, table)

              _ ->
                left = chars |> Tuple.to_list() |> Enum.drop(rest) |> Enum.join()
                throw({:langmap, "E358: 'langmap': Extra characters after semicolon: #{left}"})
            end

          true ->
            pairs(chars, p, second + 1, table)
        end
    end
  end

  defp escaped(chars, p) do
    if at(chars, p) == "\\" and at(chars, p + 1) != nil, do: p + 1, else: p
  end

  @doc "What a typed character is, by the table."
  @spec adjust(t | nil, String.t()) :: String.t()
  def adjust(nil, key), do: key
  def adjust(table, key), do: Map.get(table, key, key)
end
