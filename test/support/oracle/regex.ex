defmodule VimScenic.Oracle.Regex do
  @moduledoc """
  What a pattern matches, from the real Neovim (`nvim/1`) and from
  `VimScenic.Core.VimRegex` (`ours/1`), in the same form.

  A case is `%{pat:, lines:, ic:, scs:}`: a pattern, the lines it is tried
  on, and `'ignorecase'` and `'smartcase'`. What comes back for each:

    * `:error`, the message, when the pattern is refused; else
    * `:scan`: every match in every line, as `:s` with `g` steps through
      them: `{line, byte, text, groups}`;
    * `:search`: where a forward search repeated from the top puts the
      cursor: `{line, byte}`.

  All the cases are given to one Neovim, so thousands cost a second.
  """

  alias VimScenic.Core.{Text, VimRegex}
  alias VimScenic.Oracle

  @script File.read!(Path.expand("regex.lua", __DIR__))
  @external_resource Path.expand("regex.lua", __DIR__)

  @spec nvim([map]) :: [map]
  def nvim(cases) do
    args =
      for c <- cases,
          do: %{"pat" => c.pat, "lines" => c.lines, "ic" => !!c[:ic], "scs" => !!c[:scs]}

    for res <- Oracle.lua(@script, [args]) do
      case res do
        %{"error" => message} ->
          %{error: message}

        %{"search" => search, "lines" => lines} ->
          %{search: for([line, byte] <- list(search), do: {line, byte}), lines: lines}
      end
    end
  end

  # an empty Lua table arrives as a map
  defp list(%{} = empty) when map_size(empty) == 0, do: []
  defp list(list) when is_list(list), do: list

  @doc "A case as written, `{pattern, lines}` or `{pattern, lines, opts}`, as the map the rest takes."
  @spec case(
          {String.t(), [String.t()] | String.t()}
          | {String.t(), [String.t()] | String.t(), keyword}
        ) :: map
  def case({pat, lines}), do: %{pat: pat, lines: List.wrap(lines)}
  def case({pat, lines, opts}), do: Map.merge(%{pat: pat, lines: List.wrap(lines)}, Map.new(opts))

  @doc "The cases the two editors answer differently, each with Neovim's answer and VimScenic's."
  @spec differences([map]) :: [{map, map, map}]
  def differences(cases) do
    for {c, theirs} <- Enum.zip(cases, nvim(cases)), ours = ours(c), ours != theirs do
      {c, theirs, ours}
    end
  end

  @doc "Differences, to read."
  @spec report([{map, map, map}]) :: String.t()
  def report(differences) do
    shown =
      for {c, theirs, ours} <- Enum.take(differences, 10) do
        flags = Enum.join(for(f <- [:ic, :scs], c[f], do: " #{f}"))

        """
          #{inspect(c.pat)} on #{inspect(c.lines)}#{flags}
            Neovim:    #{inspect(theirs, limit: :infinity)}
            VimScenic: #{inspect(ours, limit: :infinity)}
        """
      end

    "#{length(differences)} differ.\n" <> Enum.join(shown, "\n")
  end

  @spec ours(map) :: map
  def ours(c) do
    lines = c.lines
    text = Text.new(lines)

    with {:ok, plain} <- VimRegex.compile(c.pat, ignorecase: !!c[:ic]),
         {:ok, smart} <- VimRegex.compile(c.pat, ignorecase: !!c[:ic], smartcase: !!c[:scs]) do
      search = walk(smart, text, lines, nil, [])
      # :s runs with the cursor where the searches left it
      cursor = if search == [], do: {0, 0}, else: cursor(lines, List.last(search))

      case VimRegex.substitutions(plain, text, {0, length(lines) - 1},
             global: true,
             context: VimRegex.context(text, cursor),
             replace: &"<#{&1.text}:#{&1.groups[1]}:#{&1.groups[2]}>"
           ) do
        {:ok, subs} -> %{search: search, lines: substitute(lines, subs)}
        {:error, message} -> %{error: message}
      end
    else
      {:error, message} -> %{error: message}
    end
  end

  # where the cursor rests for a match at a byte of a line: never past the
  # last character
  defp cursor(lines, {l, byte}) do
    line = Enum.at(lines, l)
    {l, min(String.length(binary_part(line, 0, byte)), max(String.length(line) - 1, 0))}
  end

  # <match:group 1:group 2> in place of every match (cut out by bytes: a
  # match may begin or end inside a character)
  defp substitute(lines, subs) do
    starts = lines |> Enum.scan(0, &(byte_size(&1) + 1 + &2)) |> then(&[0 | &1]) |> List.to_tuple()
    old = Enum.join(lines, "\n")
    offset = fn {l, byte} -> elem(starts, l) + byte end

    {parts, at} =
      Enum.map_reduce(subs, 0, fn %{bytes: {a, b}} = sub, at ->
        {[binary_part(old, at, offset.(a) - at), sub.with], offset.(b)}
      end)

    [parts, binary_part(old, at, byte_size(old) - at)]
    |> IO.iodata_to_binary()
    |> String.split("\n")
  end

  # a forward search repeated from the top, never going round: the first
  # may be at the very start, each one after begins after the cursor, which
  # is never past the last character of a line
  defp walk(_re, _text, _lines, _pos, acc) when length(acc) >= 60, do: Enum.reverse(acc)

  defp walk(re, text, lines, pos, acc) do
    context = VimRegex.context(text, pos || {0, 0})

    found =
      case pos do
        nil -> VimRegex.search(re, text, {0, 0}, :forward, at_cursor: true, context: context)
        pos -> VimRegex.search(re, text, pos, :forward, context: context)
      end

    case found do
      {:ok, {l, c}, false} ->
        line = Enum.at(lines, l)
        cursor = {l, min(c, max(String.length(line) - 1, 0))}
        walk(re, text, lines, cursor, [{l, byte_size(String.slice(line, 0, c))} | acc])

      _ ->
        Enum.reverse(acc)
    end
  end
end
