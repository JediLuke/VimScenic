defmodule VimScenic.Core.Pattern do
  @moduledoc """
  Search patterns.

  Patterns are PCRE, as Elixir's `Regex` takes them, not Vim's dialect. Case
  follows smartcase: a pattern with no capital letter matches either case.
  """

  @type opts :: [case: :smart | :sensitive | :insensitive, literal: boolean]

  @spec compile(String.t(), opts) :: {:ok, Regex.t()} | {:error, String.t()}
  def compile(source, opts \\ []) do
    source = if opts[:literal], do: Regex.escape(source), else: source

    flags =
      case Keyword.get(opts, :case, :smart) do
        :sensitive -> "u"
        :insensitive -> "ui"
        :smart -> if source =~ ~r/\p{Lu}/u, do: "u", else: "ui"
      end

    case Regex.compile(source, flags) do
      {:ok, regex} -> {:ok, regex}
      {:error, {reason, at}} -> {:error, "invalid pattern: #{reason} at #{at}"}
      {:error, reason} -> {:error, "invalid pattern: #{inspect(reason)}"}
    end
  end

  @doc "The pattern that matches `word` as a whole word."
  @spec word(String.t()) :: String.t()
  def word(word) do
    if word =~ ~r/^\w+$/u, do: "\\b" <> Regex.escape(word) <> "\\b", else: Regex.escape(word)
  end

  @doc """
  Turn a Vim-style replacement into one `Regex.replace/4` takes: `&` becomes
  the whole match and `\\1` stays a group reference. `\\&` is a literal `&`.
  """
  @spec replacement(String.t()) :: String.t()
  def replacement(text) do
    text
    |> String.replace(~r/\\&|&/, fn
      "\\&" -> "&"
      "&" -> "\\0"
    end)
    |> String.replace("\\n", "\n")
    |> String.replace("\\t", "\t")
  end
end
