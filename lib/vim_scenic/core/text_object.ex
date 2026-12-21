defmodule VimScenic.Core.TextObject do
  @moduledoc """
  Text objects: the spans `iw`, `aw`, `i"`, `a(` and friends select.

  `resolve/3` returns `{from, to, kind}` with `to` exclusive for `:char`
  spans, and the first and last line for `:line` spans.
  """

  alias VimScenic.Core.{Motion, Text}

  @type span :: {Text.pos(), Text.pos(), :char | :line}

  @quotes ["\"", "'", "`"]
  @brackets %{
    "(" => {"(", ")"},
    ")" => {"(", ")"},
    "b" => {"(", ")"},
    "[" => {"[", "]"},
    "]" => {"[", "]"},
    "{" => {"{", "}"},
    "}" => {"{", "}"},
    "B" => {"{", "}"},
    "<" => {"<", ">"},
    ">" => {"<", ">"}
  }

  @doc "Whether `key` names a text object after `i` or `a`."
  @spec object?(String.t()) :: boolean
  def object?(key), do: key in ["w", "W", "p"] or key in @quotes or is_map_key(@brackets, key)

  @spec resolve(Text.t(), Text.pos(), {:inner | :around, String.t()}) :: {:ok, span} | :error
  def resolve(text, pos, {scope, key}) when key in ["w", "W"],
    do: word(text, pos, scope, key == "W")

  def resolve(text, pos, {scope, key}) when key in @quotes, do: quoted(text, pos, scope, key)
  def resolve(text, pos, {scope, "p"}), do: paragraph(text, pos, scope)

  def resolve(text, pos, {scope, key}) when is_map_key(@brackets, key) do
    {open, close} = @brackets[key]
    bracketed(text, pos, scope, open, close)
  end

  def resolve(_text, _pos, _object), do: :error

  # ── words ───────────────────────────────────────────────────────────────

  defp word(text, {l, c}, scope, big?) do
    line = text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()
    n = tuple_size(line)

    if n == 0 do
      :error
    else
      c = min(c, n - 1)
      cls = Motion.class(elem(line, c), big?)
      from = run_back(line, c, &(Motion.class(&1, big?) == cls))
      to = run_fwd(line, c, n, &(Motion.class(&1, big?) == cls))

      case scope do
        :inner ->
          {:ok, {{l, from}, {l, to}, :char}}

        :around when cls == :space ->
          # whitespace plus the word after it
          next = if to < n, do: Motion.class(elem(line, to), big?), else: nil
          to2 = if next, do: run_fwd(line, to, n, &(Motion.class(&1, big?) == next)), else: to
          {:ok, {{l, from}, {l, to2}, :char}}

        :around ->
          trailing = run_fwd(line, to, n, &(Motion.class(&1, big?) == :space))

          if trailing > to do
            {:ok, {{l, from}, {l, trailing}, :char}}
          else
            leading = if from > 0, do: run_back(line, from - 1, &(Motion.class(&1, big?) == :space))
            starts = if leading && leading < from, do: leading, else: from
            {:ok, {{l, starts}, {l, to}, :char}}
          end
      end
    end
  end

  # Index where the run of matching graphemes containing `c` starts.
  defp run_back(line, c, fun) do
    if c >= 0 and fun.(elem(line, c)), do: run_back(line, c - 1, fun), else: c + 1
  end

  # Index after the run of matching graphemes starting at `c`.
  defp run_fwd(line, c, n, fun) do
    if c < n and fun.(elem(line, c)), do: run_fwd(line, c + 1, n, fun), else: c
  end

  # ── quotes ──────────────────────────────────────────────────────────────

  defp quoted(text, {l, c}, scope, quote) do
    line = text |> Text.line!(l) |> String.graphemes()

    marks =
      line
      |> Enum.with_index()
      |> Enum.filter(fn {g, _} -> g == quote end)
      |> Enum.map(&elem(&1, 1))

    pair =
      marks
      |> Enum.chunk_every(2)
      |> Enum.find(fn
        [_a, b] -> c <= b
        _ -> false
      end)

    case pair do
      [a, b] when scope == :inner ->
        {:ok, {{l, a + 1}, {l, b}, :char}}

      # `a"` takes the white space after the closing quote with it, and the
      # white space before the opening one when there is none after.
      [a, b] ->
        after_ = line |> Enum.drop(b + 1) |> Enum.take_while(&(&1 in [" ", "\t"])) |> length()

        before =
          line
          |> Enum.take(a)
          |> Enum.reverse()
          |> Enum.take_while(&(&1 in [" ", "\t"]))
          |> length()

        if after_ > 0,
          do: {:ok, {{l, a}, {l, b + 1 + after_}, :char}},
          else: {:ok, {{l, a - before}, {l, b + 1}, :char}}

      _ ->
        :error
    end
  end

  # ── brackets ────────────────────────────────────────────────────────────

  @limit 5_000

  defp bracketed(text, pos, scope, open, close) do
    with {:ok, from} <- enclosing_open(text, pos, open, close),
         {:ok, to} <- matching_close(text, from, open, close) do
      {fl, fc} = from
      {tl, tc} = to

      case scope do
        :around -> {:ok, {from, {tl, tc + 1}, :char}}
        :inner -> {:ok, {{fl, fc + 1}, {tl, tc}, :char}}
      end
    end
  end

  # Search backwards from the cursor for the bracket that encloses it. A
  # cursor on the closing bracket belongs to that pair.
  defp enclosing_open(text, {l, c}, open, close) do
    line = text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()
    c = min(c, tuple_size(line) - 1)
    start = if c >= 0 and elem(line, c) == close, do: c - 1, else: c
    back(text, l, line, start, open, close, 0, 0)
  end

  defp back(_text, _l, _line, _i, _open, _close, _depth, lines) when lines > @limit, do: :error

  defp back(text, l, line, i, open, close, depth, lines) do
    cond do
      i < 0 and l == 0 ->
        :error

      i < 0 ->
        prev = text |> Text.line!(l - 1) |> String.graphemes() |> List.to_tuple()
        back(text, l - 1, prev, tuple_size(prev) - 1, open, close, depth, lines + 1)

      elem(line, i) == open and depth == 0 ->
        {:ok, {l, i}}

      elem(line, i) == open ->
        back(text, l, line, i - 1, open, close, depth - 1, lines)

      elem(line, i) == close ->
        back(text, l, line, i - 1, open, close, depth + 1, lines)

      true ->
        back(text, l, line, i - 1, open, close, depth, lines)
    end
  end

  defp matching_close(text, {l, c}, open, close) do
    line = text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()
    fwd(text, l, line, c + 1, open, close, 0, 0)
  end

  defp fwd(_text, _l, _line, _i, _open, _close, _depth, lines) when lines > @limit, do: :error

  defp fwd(text, l, line, i, open, close, depth, lines) do
    cond do
      i >= tuple_size(line) and l >= Text.last_line(text) ->
        :error

      i >= tuple_size(line) ->
        next = text |> Text.line!(l + 1) |> String.graphemes() |> List.to_tuple()
        fwd(text, l + 1, next, 0, open, close, depth, lines + 1)

      elem(line, i) == close and depth == 0 ->
        {:ok, {l, i}}

      elem(line, i) == close ->
        fwd(text, l, line, i + 1, open, close, depth - 1, lines)

      elem(line, i) == open ->
        fwd(text, l, line, i + 1, open, close, depth + 1, lines)

      true ->
        fwd(text, l, line, i + 1, open, close, depth, lines)
    end
  end

  # ── paragraphs ──────────────────────────────────────────────────────────

  defp paragraph(text, {l, _c}, scope) do
    last = Text.last_line(text)
    blank? = &(Text.line!(text, &1) == "")
    kind = blank?.(l)

    first = extend(l, 0, -1, &(blank?.(&1) == kind))
    stop = extend(l, last, 1, &(blank?.(&1) == kind))

    stop =
      if scope == :around and stop < last do
        extend(stop + 1, last, 1, &(blank?.(&1) != kind))
      else
        stop
      end

    {:ok, {{first, 0}, {stop, 0}, :line}}
  end

  # The furthest line from `l` towards `limit` for which `fun` still holds.
  defp extend(l, limit, step, fun) do
    next = l + step
    inside? = if step > 0, do: next <= limit, else: next >= limit
    if inside? and fun.(next), do: extend(next, limit, step, fun), else: l
  end
end
