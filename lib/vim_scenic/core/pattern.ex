defmodule VimScenic.Core.Pattern do
  @moduledoc """
  Patterns for what is not Vim's: the project search and the pickers.

  They are PCRE, as Elixir's `Regex` takes them. What Vim itself matches
  with (`/`, `?`, `*`, `:s`) takes Vim's syntax: `VimScenic.Core.VimRegex`.

  How case is taken is the caller's to say: `:sensitive`, `:insensitive`,
  or `:smart`, where a pattern with no capital letter matches either case.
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
