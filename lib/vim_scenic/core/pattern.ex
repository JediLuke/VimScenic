defmodule VimScenic.Core.Pattern do
  @moduledoc """
  Search patterns.

  Patterns are PCRE, as Elixir's `Regex` takes them, not Vim's dialect
  (step 0.5 of the parity plan brings that). How case is taken is the
  caller's to say: `:sensitive`, `:insensitive`, or `:smart`, where a
  pattern with no capital letter matches either case. The buffer chooses
  from 'ignorecase' and 'smartcase'.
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

  @doc """
  The pattern `*` makes of the text under the cursor: the text itself, held
  to a word boundary at whichever ends are word characters.
  """
  @spec word(String.t()) :: String.t()
  def word(word) do
    first = if String.first(word) =~ ~r/^\w$/u, do: "\\b", else: ""
    last = if String.last(word) =~ ~r/^\w$/u, do: "\\b", else: ""
    first <> Regex.escape(word) <> last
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
