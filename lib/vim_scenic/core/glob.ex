defmodule VimScenic.Core.Glob do
  @moduledoc """
  Glob patterns, and the subset of `.gitignore` built on them.

  `*` matches within a path segment, `**` across segments, `?` one character
  and `[abc]` a class. In an ignore file a pattern with no slash matches at
  any depth, a leading slash anchors it to the directory of the file, a
  trailing slash restricts it to directories, and `!` re-includes.
  """

  @type rule :: %{regex: Regex.t(), dir_only: boolean, negated: boolean}

  @doc "Compile a glob into a regex over a `/`-separated relative path."
  @spec compile(String.t()) :: Regex.t()
  def compile(glob), do: Regex.compile!("^" <> translate(glob) <> "$", "u")

  @spec match?(String.t() | Regex.t(), String.t()) :: boolean
  def match?(%Regex{} = regex, path), do: Regex.match?(regex, path)
  def match?(glob, path) when is_binary(glob), do: Regex.match?(compile(glob), path)

  defp translate(""), do: ""
  defp translate("**/" <> rest), do: "(?:.*/)?" <> translate(rest)
  defp translate("**" <> rest), do: ".*" <> translate(rest)
  defp translate("*" <> rest), do: "[^/]*" <> translate(rest)
  defp translate("?" <> rest), do: "[^/]" <> translate(rest)

  defp translate("[" <> rest) do
    case String.split(rest, "]", parts: 2) do
      [class, tail] when class != "" ->
        class =
          if String.starts_with?(class, "!"), do: "^" <> String.slice(class, 1..-1//1), else: class

        "[" <> String.replace(class, "\\", "\\\\") <> "]" <> translate(tail)

      _ ->
        "\\[" <> translate(rest)
    end
  end

  defp translate(other) do
    {g, rest} = String.next_grapheme(other)
    Regex.escape(g) <> translate(rest)
  end

  @doc "Parse the lines of an ignore file into rules, in order."
  @spec ignore_rules(String.t()) :: [rule]
  def ignore_rules(contents) do
    contents
    |> String.split(~r/\r?\n/)
    |> Enum.map(&String.trim_trailing/1)
    |> Enum.reject(&(&1 == "" or String.starts_with?(&1, "#")))
    |> Enum.map(&rule/1)
  end

  defp rule(line) do
    {negated, line} =
      case line do
        "!" <> rest -> {true, rest}
        "\\" <> rest -> {false, rest}
        _ -> {false, line}
      end

    {dir_only, line} =
      if String.ends_with?(line, "/"),
        do: {true, String.trim_trailing(line, "/")},
        else: {false, line}

    anchored? = String.contains?(line, "/")
    pattern = String.trim_leading(line, "/")
    glob = if anchored?, do: pattern, else: "**/" <> pattern

    %{regex: compile(glob), dir_only: dir_only, negated: negated}
  end

  @doc "Whether a path, relative to the ignore file, is ignored. The last matching rule decides."
  @spec ignored?([rule], String.t(), boolean) :: boolean
  def ignored?(rules, path, dir?), do: decision(rules, path, dir?) == :ignored

  @doc """
  What one ignore file says about a path: `:ignored`, `:kept` (a rule
  starting with `!` matched last), or nil when no rule matches. Nil is what
  lets an ignore file further up the tree have its say.
  """
  @spec decision([rule], String.t(), boolean) :: :ignored | :kept | nil
  def decision(rules, path, dir?) do
    Enum.reduce(rules, nil, fn rule, decided ->
      cond do
        not (dir? or not rule.dir_only) -> decided
        not Regex.match?(rule.regex, path) -> decided
        rule.negated -> :kept
        true -> :ignored
      end
    end)
  end
end
