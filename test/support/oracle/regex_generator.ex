defmodule VimScenic.Oracle.RegexGenerator do
  @moduledoc """
  Patterns made at random, in Vim's syntax, and lines to try them on: the
  cases `VimScenic.Oracle.Regex` gives to Neovim and to VimScenic.

  A pattern is built as a tree and written out, so that every one is a
  pattern Vim accepts: groups are closed, a back reference names a group
  that is, a multi follows something. The alphabet is small, so that
  patterns match often.

  There are two kinds. The plain kind is what people write: characters,
  classes, collections, groups, alternation, multis greedy and not, the
  anchors, `\\zs` and `\\ze`, optional sequences and patterns that cross
  lines. VimScenic must give Vim's answer for every one of them.

  The wild kind (`wild: true`) adds what Vim itself answers by the order
  its engine happens to try things in: look-arounds and `\\&` mixed with
  the rest, back references, `\\zs` inside groups that repeat, a multi on
  something that can match nothing, and alternatives that can match
  nothing. There a small share of answers differs (see
  docs/parity/phase-0-foundations.md), and the test says how small.

  The same seed gives the same cases.
  """

  @letters ~w(a b c A B 1)
  # The last is a letter with a combining accent: one character of two code
  # points. Its letter is none the patterns write out: where a pattern's own
  # character meets such a letter, Vim's answer is one more that comes of
  # the order its engine tries things in (see the plan's step 0.5).
  @text_chars ["a", "b", "c", "A", "B", "1", " ", " ", ".", "\t", "é", "e\u0301"]

  @doc "`count` cases from a seed: `%{pat:, lines:, ic:, scs:}`. `opts`: `wild:`."
  def cases(count, seed, opts \\ []) do
    :rand.seed(:exsss, {seed, seed * 7 + 1, seed * 13 + 5})
    wild = Keyword.get(opts, :wild, false)
    for _ <- 1..count, do: one(wild)
  end

  defp one(wild) do
    mode = %{wild: wild, nl: pick(10) == 0, top: true}
    {source, _groups, _nullable} = pattern(mode, 3, 0)
    prefix = Enum.at(["", "", "", "", "", "\\c", "\\C"], pick(7))

    %{
      pat: prefix <> source,
      lines: for(_ <- 1..(1 + pick(4)), do: line()),
      ic: pick(4) == 0,
      scs: pick(4) == 0
    }
  end

  defp line do
    1..(pick(12) + 1)//1
    |> Enum.map_join(fn _ -> Enum.at(@text_chars, pick(length(@text_chars))) end)
    |> String.slice(0, pick(13))
  end

  defp pick(n), do: :rand.uniform(n) - 1

  # Each of these gives `{text, groups so far, whether it can match nothing}`.

  # branches separated by \|
  defp pattern(mode, depth, groups) do
    {first, groups, nullable} = branch(mode, depth, groups)

    if pick(6) == 0 do
      {second, groups, nullable2} = branch(mode, depth, groups)

      if mode.wild do
        {first <> "\\|" <> second, groups, nullable or nullable2}
      else
        # an alternative that can match nothing is given something to match
        {solid(first, nullable) <> "\\|" <> solid(second, nullable2), groups, false}
      end
    else
      {first, groups, nullable}
    end
  end

  defp solid(text, true), do: text <> Enum.at(@letters, pick(length(@letters)))
  defp solid(text, false), do: text

  # concats separated by \&
  defp branch(mode, depth, groups) do
    {first, groups, nullable} = concat(mode, depth, groups)

    if mode.wild and pick(14) == 0 do
      {second, groups, nullable2} = concat(mode, depth, groups)
      {first <> "\\&" <> second, groups, nullable and nullable2}
    else
      {first, groups, nullable}
    end
  end

  defp concat(mode, depth, groups) do
    Enum.reduce(1..(1 + pick(3)), {"", groups, true}, fn _, {acc, groups, nullable} ->
      {piece, groups, nullable2} = piece(mode, depth, groups)
      {acc <> piece, groups, nullable and nullable2}
    end)
  end

  defp piece(mode, depth, groups) do
    {atom, groups, repeatable, nullable} = atom(mode, depth, groups)

    {multi, optional} =
      if repeatable and (mode.wild or not nullable) do
        case pick(14) do
          0 -> {"*", true}
          1 -> {"\\+", false}
          2 -> {"\\=", true}
          3 -> {"\\?", true}
          4 -> with(n = pick(3), do: {"\\{#{n},#{2 + pick(2)}}", n == 0})
          5 -> with(n = pick(2), do: {"\\{-#{n},#{1 + pick(3)}}", n == 0})
          6 -> {"\\{#{1 + pick(2)}}", false}
          7 -> {"\\{-}", true}
          8 -> {"\\{-1,}", false}
          _ -> {"", false}
        end
      else
        {"", false}
      end

    {atom <> multi, groups, nullable or optional}
  end

  defp letter, do: Enum.at(@letters, pick(length(@letters)))

  # {text, groups so far, whether a multi may follow, whether it can match nothing}
  defp atom(mode, depth, groups) do
    case pick(if(depth > 0, do: 30, else: 20)) do
      n when n < 8 ->
        {letter(), groups, true, false}

      8 ->
        {".", groups, true, false}

      9 ->
        {Enum.at(~w(\\s \\S \\w \\W \\d \\a \\l \\u \\x \\h \\k), pick(11)), groups, true, false}

      10 ->
        {Enum.at(
           ["[ab]", "[^a]", "[a-c]", "[^a-c ]", "[A-B1]", "[[:alpha:]]", "[[:upper:]]", "[ab\\t ]"],
           pick(8)
         ), groups, true, false}

      11 ->
        {" ", groups, true, false}

      12 ->
        {Enum.at(["\\<", "\\>", "^", "$", "\\_^", "\\_$"], pick(6)), groups, false, true}

      13 ->
        # \zs and \ze inside a group, or in a pattern that crosses lines,
        # are for the wild kind
        if mode.wild or (mode.top and not mode.nl),
          do: {Enum.at(["\\zs", "\\ze"], pick(2)), groups, false, true},
          else: {letter(), groups, true, false}

      14 ->
        if mode.wild and groups > 0,
          do: {"\\#{1 + pick(groups)}", groups, true, true},
          else: {"b", groups, true, false}

      15 ->
        {"\\.", groups, true, false}

      16 when mode.nl ->
        {Enum.at(["\\n", "\\_s", "\\_.", "\\_[ab]"], pick(4)), groups, true, false}

      17 when mode.nl ->
        {"\\n", groups, true, false}

      n when n in 16..19 ->
        {letter(), groups, true, false}

      n when n in 20..23 and groups < 8 ->
        {inner, after_inner, nullable} = pattern(%{mode | top: false}, depth - 1, groups + 1)
        {"\\(" <> inner <> "\\)", after_inner, true, nullable}

      n when n in 24..25 ->
        {inner, groups, nullable} = pattern(%{mode | top: false}, depth - 1, groups)
        {"\\%(" <> inner <> "\\)", groups, true, nullable}

      26 when mode.wild ->
        {inner, _, _} = pattern(%{mode | top: false, nl: false}, depth - 1, 9)
        {"\\%(" <> inner <> "\\)" <> Enum.at(["\\@=", "\\@!"], pick(2)), groups, false, true}

      27 when mode.wild ->
        # a look-behind over something of a fixed, small size
        behind = Enum.at(["a", "ab", "[ab]", "\\s", "a\\|b", "\\<"], pick(6))
        {"\\%(" <> behind <> "\\)" <> Enum.at(["\\@<=", "\\@<!"], pick(2)), groups, false, true}

      28 when mode.wild ->
        {inner, _, nullable} = pattern(%{mode | top: false, nl: false}, depth - 1, 9)
        {"\\%(" <> inner <> "\\)\\@>", groups, false, nullable}

      29 ->
        {"\\%[ab]", groups, false, true}

      _ ->
        {letter(), groups, true, false}
    end
  end
end
