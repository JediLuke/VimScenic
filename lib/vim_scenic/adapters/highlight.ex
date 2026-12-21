defmodule VimScenic.Adapters.Highlight do
  @moduledoc """
  Syntax colouring with Makeup's lexers (Elixir, Erlang, JSON, C,
  JavaScript).

  The result is keyed by the text of a line, not its number: `%{"  def run do"
  => spans}`. A line that moves keeps its colours without anything being
  recomputed, and a pane only ever looks up the lines it shows. A whole file
  is lexed in the background after an edit; until that lands, a line that is
  not in the map yet is lexed on its own, which is right except inside a
  construct that spans lines.
  """

  @type span :: {non_neg_integer, pos_integer, atom}

  @doc "The lexer for a file name, or nil when there is none."
  @spec lexer(String.t() | nil) :: {module, keyword} | nil
  def lexer(nil), do: nil

  def lexer(name) do
    extension = name |> Path.extname() |> String.trim_leading(".")

    case Makeup.Registry.fetch_lexer_by_extension(extension) do
      {:ok, lexer} -> lexer
      :error -> nil
    end
  end

  @doc "Lex a whole text, given as its lines. Returns spans by line text."
  @spec lines([String.t()], {module, keyword}) :: %{String.t() => [span]}
  def lines(lines, {lexer, opts}) do
    lines
    |> Enum.join("\n")
    |> lexer.lex(opts)
    |> by_line()
  rescue
    _ -> %{}
  end

  @doc "Lex one line on its own."
  @spec line(String.t(), {module, keyword}) :: [span]
  def line(text, {lexer, opts}) do
    text |> lexer.lex(opts) |> by_line() |> Map.get(text, [])
  rescue
    _ -> []
  end

  # Walk the tokens, cutting at newlines: a token may span several lines.
  defp by_line(tokens) do
    {map, line, _col, spans} =
      Enum.reduce(tokens, {%{}, [], 0, []}, fn {type, _meta, value}, acc ->
        class = class(type)

        # A lexer may give a token of one character as a bare codepoint
        # (the JavaScript one does for a name like `x`, the Erlang one for
        # a number like `1`), which is not chardata until it is in a list.
        value
        |> List.wrap()
        |> IO.chardata_to_string()
        |> String.split("\n")
        |> Enum.with_index()
        |> Enum.reduce(acc, fn {part, index}, {map, line, col, spans} ->
          {map, line, col, spans} =
            if index > 0, do: {finish(map, line, spans), [], 0, []}, else: {map, line, col, spans}

          len = String.length(part)
          spans = if class != nil and len > 0, do: [{col, len, class} | spans], else: spans
          {map, [part | line], col + len, spans}
        end)
      end)

    finish(map, line, spans)
  end

  defp finish(map, _line, []), do: map

  defp finish(map, line, spans),
    do: Map.put(map, line |> Enum.reverse() |> IO.iodata_to_binary(), Enum.reverse(spans))

  defp class(type) do
    case Atom.to_string(type) do
      "keyword" <> _ -> :keyword
      "operator_word" -> :keyword
      "string_symbol" -> :atom
      "string" <> _ -> :string
      "comment" <> _ -> :comment
      "number" <> _ -> :number
      "name_function" <> _ -> :function
      "name_class" -> :module
      "name_namespace" -> :module
      "name_constant" -> :number
      "name_attribute" -> :atom
      "name_builtin" <> _ -> :number
      "name_decorator" -> :function
      "name_tag" -> :keyword
      _ -> nil
    end
  end
end
