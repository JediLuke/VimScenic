defmodule VimScenic.Core.Motion do
  @moduledoc """
  Cursor motions, resolved against a text.

  A motion takes a position and returns where it leads and how an operator
  should treat the span between the two: `:exclusive` (up to, not including,
  the target), `:inclusive` (including it) or `:linewise` (whole lines).

  Nothing here knows about keys. The interpreter turns `3w` into
  `resolve(text, pos, :word_fwd, 3, ctx)`.
  """

  alias VimScenic.Core.Text

  @type kind :: :exclusive | :inclusive | :linewise
  @type result :: %{pos: Text.pos(), kind: kind, want: non_neg_integer | :eol | nil}

  @doc """
  Resolve `motion` from `pos`.

  `count` is nil when none was typed, which matters to `G`, `gg` and `%`.
  `ctx` carries what a few motions need beyond the text: `:want` (the column
  `j` and `k` aim for), `:top` and `:rows` (for `H`, `M`, `L`), and
  `:operator` (true when the motion is an operator's target).
  """
  @spec resolve(Text.t(), Text.pos(), term, pos_integer | nil, map) :: {:ok, result} | :error
  def resolve(text, pos, motion, count, ctx \\ %{})

  def resolve(_text, {l, c}, :left, count, _ctx) do
    if c == 0, do: :error, else: ok({l, max(c - n(count), 0)}, :exclusive)
  end

  def resolve(text, {l, c}, :right, count, ctx) do
    len = Text.line_len(text, l)
    limit = if ctx[:operator] || ctx[:past_end], do: len, else: max(len - 1, 0)
    if c >= limit, do: :error, else: ok({l, min(c + n(count), limit)}, :exclusive)
  end

  def resolve(text, {l, c}, dir, count, ctx) when dir in [:up, :down] do
    target = if dir == :up, do: l - n(count), else: l + n(count)
    target = target |> max(0) |> min(Text.last_line(text))

    if target == l do
      :error
    else
      want = Map.get(ctx, :want) || c
      past_end? = Map.get(ctx, :past_end, false)
      {:ok, %{pos: {target, want_col(text, target, want, past_end?)}, kind: :linewise, want: want}}
    end
  end

  def resolve(text, pos, motion, count, ctx)
      when motion in [:word_fwd, :WORD_fwd, :word_back, :WORD_back, :word_end, :WORD_end] do
    big? = motion in [:WORD_fwd, :WORD_back, :WORD_end]

    step =
      case motion do
        m when m in [:word_fwd, :WORD_fwd] -> &word_fwd(text, &1, big?)
        m when m in [:word_back, :WORD_back] -> &word_back(text, &1, big?)
        _ -> &word_end(text, &1, big?)
      end

    {target, prev} = repeat(pos, n(count), step)

    cond do
      target == pos ->
        :error

      motion in [:word_end, :WORD_end] ->
        ok(target, :inclusive)

      # As an operator's target, `w` over the last word of a line stops at
      # the end of that line, not at the first word of the next.
      ctx[:operator] && motion in [:word_fwd, :WORD_fwd] && elem(target, 0) > elem(prev, 0) &&
          Text.line_len(text, elem(prev, 0)) > 0 ->
        {pl, _} = prev
        ok({pl, Text.line_len(text, pl)}, :exclusive)

      true ->
        ok(target, :exclusive)
    end
  end

  # `cw` on a word changes to the end of that word, where `ce` from the last
  # letter of a word would run on to the end of the next one.
  def resolve(text, {l, c} = pos, motion, count, _ctx)
      when motion in [:word_end_here, :WORD_end_here] do
    big? = motion == :WORD_end_here
    first = do_word_end(text, l, graphemes(text, l), c, big?)
    {target, _} = repeat(first, n(count) - 1, &word_end(text, &1, big?))
    if target < pos, do: :error, else: ok(target, :inclusive)
  end

  def resolve(_text, {l, _c}, :line_start, _count, _ctx), do: ok({l, 0}, :exclusive)

  def resolve(text, {l, _c}, :first_nonblank, _count, _ctx) do
    ok({l, first_nonblank(text, l)}, :exclusive)
  end

  def resolve(text, {l, _c}, :line_end, count, _ctx) do
    target = min(l + n(count) - 1, Text.last_line(text))
    len = Text.line_len(text, target)

    if len == 0 do
      {:ok, %{pos: {target, 0}, kind: :exclusive, want: :eol}}
    else
      {:ok, %{pos: {target, len - 1}, kind: :inclusive, want: :eol}}
    end
  end

  def resolve(text, _pos, :file_start, count, _ctx), do: goto_line(text, n(count) - 1)

  def resolve(text, _pos, :file_end, count, _ctx) do
    goto_line(text, if(count, do: count - 1, else: Text.last_line(text)))
  end

  def resolve(text, _pos, {:line, line}, _count, _ctx), do: goto_line(text, line)

  def resolve(text, {l, _c}, :next_line_nonblank, count, _ctx) do
    if l >= Text.last_line(text), do: :error, else: goto_line(text, l + n(count))
  end

  def resolve(text, {l, _c}, :prev_line_nonblank, count, _ctx) do
    if l == 0, do: :error, else: goto_line(text, l - n(count))
  end

  def resolve(text, {l, _c}, :line_nonblank, count, _ctx), do: goto_line(text, l + n(count) - 1)

  def resolve(text, {l, _c}, :column, count, _ctx) do
    ok({l, min(n(count) - 1, max(Text.line_len(text, l) - 1, 0))}, :exclusive)
  end

  def resolve(text, {l, c}, {:find, char, how}, count, _ctx) do
    line = graphemes(text, l)

    found =
      case how do
        h when h in [:f, :t] -> find_fwd(line, c + if(h == :t, do: 2, else: 1), char, n(count))
        h when h in [:F, :T] -> find_back(line, c - if(h == :T, do: 2, else: 1), char, n(count))
      end

    case {found, how} do
      {nil, _} -> :error
      {i, :f} -> ok({l, i}, :inclusive)
      {i, :t} -> ok({l, i - 1}, :inclusive)
      {i, :F} -> ok({l, i}, :exclusive)
      {i, :T} -> ok({l, i + 1}, :exclusive)
    end
  end

  def resolve(text, {l, _c} = pos, dir, count, _ctx) when dir in [:para_fwd, :para_back] do
    step = if dir == :para_fwd, do: &para_fwd(text, &1), else: &para_back(text, &1)
    {{tl, _} = target, _} = repeat(pos, n(count), step)
    if tl == l and target == pos, do: :error, else: ok(target, :exclusive)
  end

  def resolve(text, pos, :match_pair, _count, _ctx) do
    case match_pair(text, pos) do
      nil -> :error
      target -> ok(target, :inclusive)
    end
  end

  def resolve(text, pos, {:search, %Regex{} = regex, dir}, count, _ctx) do
    {target, _} =
      repeat(pos, n(count), fn p ->
        case search(text, p, regex, dir) do
          {:ok, found, _wrapped} -> found
          :error -> p
        end
      end)

    if target == pos and search(text, pos, regex, dir) == :error do
      :error
    else
      ok(target, :exclusive)
    end
  end

  def resolve(text, _pos, where, count, ctx)
      when where in [:screen_top, :screen_middle, :screen_bottom] do
    top = Map.get(ctx, :top, 0)
    rows = Map.get(ctx, :rows, 24)
    bottom = min(top + rows - 1, Text.last_line(text))

    line =
      case where do
        :screen_top -> min(top + n(count) - 1, bottom)
        :screen_bottom -> max(bottom - n(count) + 1, top)
        :screen_middle -> top + div(bottom - top, 2)
      end

    goto_line(text, line)
  end

  def resolve(_text, _pos, _motion, _count, _ctx), do: :error

  # ── helpers used by the buffer ──────────────────────────────────────────

  @doc "Column of the first non-blank grapheme on a line."
  @spec first_nonblank(Text.t(), integer) :: non_neg_integer
  def first_nonblank(text, l) do
    line = Text.line!(text, l)
    min(String.length(leading_ws(line)), max(String.length(line) - 1, 0))
  end

  @doc "The leading whitespace of a line."
  @spec leading_ws(String.t()) :: String.t()
  def leading_ws(line) do
    # the pattern matches the empty string, so there is always one match
    [ws] = Regex.run(~r/^[ \t]*/, line)
    ws
  end

  @doc """
  The column a vertical motion lands on when aiming for `want`. In normal
  mode the cursor rests on a character; with `past_end?` (insert mode) it
  may sit after the last one.
  """
  @spec want_col(Text.t(), integer, non_neg_integer | :eol, boolean) :: non_neg_integer
  def want_col(text, l, want, past_end? \\ false) do
    len = Text.line_len(text, l)
    last = if past_end?, do: len, else: max(len - 1, 0)
    if want == :eol, do: last, else: min(want, last)
  end

  @doc "The next match of `regex` from `pos`, wrapping around the text."
  @spec search(Text.t(), Text.pos(), Regex.t(), :forward | :backward) ::
          {:ok, Text.pos(), boolean} | :error
  def search(text, {l, c}, regex, :forward) do
    last = Text.last_line(text)

    with nil <- scan_fwd(text, regex, l, l, &(&1 > c)),
         nil <- scan_fwd(text, regex, l + 1, last, fn _ -> true end) do
      case scan_fwd(text, regex, 0, l, fn _ -> true end) do
        nil -> :error
        found -> {:ok, found, true}
      end
    else
      found -> {:ok, found, false}
    end
  end

  def search(text, {l, c}, regex, :backward) do
    last = Text.last_line(text)

    with nil <- scan_back(text, regex, l, l, &(&1 < c)),
         nil <- scan_back(text, regex, l - 1, 0, fn _ -> true end) do
      case scan_back(text, regex, last, l, fn _ -> true end) do
        nil -> :error
        found -> {:ok, found, true}
      end
    else
      found -> {:ok, found, false}
    end
  end

  @doc "Every match on one line, as `{col, length}` in graphemes."
  @spec matches(Regex.t(), String.t()) :: [{non_neg_integer, pos_integer}]
  def matches(regex, line) do
    regex
    |> Regex.scan(line, return: :index)
    |> Enum.flat_map(fn
      [{_start, 0} | _] ->
        []

      [{start, len} | _] ->
        col = String.length(binary_part(line, 0, start))
        [{col, String.length(binary_part(line, start, len))}]
    end)
  end

  # ── internals ───────────────────────────────────────────────────────────

  defp n(nil), do: 1
  defp n(count), do: count

  defp ok(pos, kind), do: {:ok, %{pos: pos, kind: kind, want: nil}}

  defp goto_line(text, line) do
    line = line |> max(0) |> min(Text.last_line(text))
    {:ok, %{pos: {line, first_nonblank(text, line)}, kind: :linewise, want: nil}}
  end

  # Apply `step` up to `times` times, stopping when it no longer moves.
  # Returns the final position and the one before it.
  defp repeat(pos, times, step), do: do_repeat(pos, pos, times, step)

  defp do_repeat(pos, prev, 0, _step), do: {pos, prev}

  defp do_repeat(pos, prev, times, step) do
    case step.(pos) do
      ^pos -> {pos, prev}
      next -> do_repeat(next, pos, times - 1, step)
    end
  end

  defp graphemes(text, l), do: text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()

  @doc false
  def class(g, big?) do
    cond do
      space?(g) -> :space
      big? -> :word
      word_char?(g) -> :word
      true -> :punct
    end
  end

  defp space?(g), do: g in [" ", "\t", " "]

  defp word_char?(<<c>>) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_, do: true
  defp word_char?(<<c>>) when c < 128, do: false
  defp word_char?(_), do: true

  defp skip(line, c, n, fun) do
    if c < n and fun.(elem(line, c)), do: skip(line, c + 1, n, fun), else: c
  end

  defp skip_back(line, c, fun) do
    if c >= 0 and fun.(elem(line, c)), do: skip_back(line, c - 1, fun), else: c
  end

  defp word_fwd(text, {l, c}, big?) do
    line = graphemes(text, l)
    n = tuple_size(line)

    c =
      if c < n do
        cls = class(elem(line, c), big?)
        if cls == :space, do: c, else: skip(line, c, n, &(class(&1, big?) == cls))
      else
        c
      end

    fwd_nonspace(text, l, line, c)
  end

  # Skip whitespace forward, crossing lines. An empty line is a word.
  defp fwd_nonspace(text, l, line, c) do
    n = tuple_size(line)
    c = skip(line, c, n, &space?/1)

    cond do
      c < n ->
        {l, c}

      l >= Text.last_line(text) ->
        {l, n}

      true ->
        next = graphemes(text, l + 1)
        if tuple_size(next) == 0, do: {l + 1, 0}, else: fwd_nonspace(text, l + 1, next, 0)
    end
  end

  defp word_end(text, {l, c}, big?), do: do_word_end(text, l, graphemes(text, l), c + 1, big?)

  defp do_word_end(text, l, line, c, big?) do
    n = tuple_size(line)
    c = skip(line, c, n, &space?/1)

    cond do
      c < n ->
        cls = class(elem(line, c), big?)
        {l, skip(line, c, n, &(class(&1, big?) == cls)) - 1}

      l >= Text.last_line(text) ->
        {l, max(n - 1, 0)}

      true ->
        do_word_end(text, l + 1, graphemes(text, l + 1), 0, big?)
    end
  end

  defp word_back(text, {l, c}, big?) do
    line = graphemes(text, l)
    do_word_back(text, l, line, min(c, tuple_size(line)) - 1, big?)
  end

  defp do_word_back(text, l, line, c, big?) do
    c = skip_back(line, c, &space?/1)

    cond do
      c >= 0 ->
        cls = class(elem(line, c), big?)
        {l, skip_back(line, c, &(class(&1, big?) == cls)) + 1}

      l == 0 ->
        {0, 0}

      true ->
        prev = graphemes(text, l - 1)

        if tuple_size(prev) == 0 do
          {l - 1, 0}
        else
          do_word_back(text, l - 1, prev, tuple_size(prev) - 1, big?)
        end
    end
  end

  defp find_fwd(line, from, char, count) do
    n = tuple_size(line)

    Enum.reduce_while(max(from, 0)..(n - 1)//1, count, fn i, left ->
      cond do
        elem(line, i) != char -> {:cont, left}
        left == 1 -> {:halt, {:found, i}}
        true -> {:cont, left - 1}
      end
    end)
    |> found()
  end

  defp find_back(line, from, char, count) do
    n = tuple_size(line)

    Enum.reduce_while(min(from, n - 1)..0//-1, count, fn i, left ->
      cond do
        elem(line, i) != char -> {:cont, left}
        left == 1 -> {:halt, {:found, i}}
        true -> {:cont, left - 1}
      end
    end)
    |> found()
  end

  defp found({:found, i}), do: i
  defp found(_), do: nil

  defp para_fwd(text, {l, _c}) do
    last = Text.last_line(text)
    l = walk_lines(text, l, last, 1, &(&1 == ""))
    l = walk_lines(text, l, last, 1, &(&1 != ""))
    if l > last, do: {last, max(Text.line_len(text, last) - 1, 0)}, else: {l, 0}
  end

  defp para_back(text, {l, _c}) do
    l = walk_lines(text, l, 0, -1, &(&1 == ""))
    l = walk_lines(text, l, 0, -1, &(&1 != ""))
    {max(l, 0), 0}
  end

  # Step from `l` towards `stop` while `fun` holds for the line.
  defp walk_lines(text, l, stop, step, fun) do
    inside? = if step > 0, do: l <= stop, else: l >= stop

    if inside? and fun.(Text.line!(text, l)),
      do: walk_lines(text, l + step, stop, step, fun),
      else: l
  end

  @pairs %{"(" => ")", "[" => "]", "{" => "}"}
  @closers %{")" => "(", "]" => "[", "}" => "{"}
  @scan_limit 5_000

  defp match_pair(text, {l, c}) do
    line = graphemes(text, l)
    n = tuple_size(line)

    start =
      Enum.find(c..(n - 1)//1, fn i ->
        Map.has_key?(@pairs, elem(line, i)) or Map.has_key?(@closers, elem(line, i))
      end)

    case start && elem(line, start) do
      nil ->
        nil

      open when is_map_key(@pairs, open) ->
        scan_pair(text, l, line, start + 1, open, @pairs[open], 1, 1, 0)

      close ->
        scan_pair(text, l, line, start - 1, close, @closers[close], 1, -1, 0)
    end
  end

  # Walk graphemes in direction `step`, counting nesting, until the partner.
  defp scan_pair(_text, _l, _line, _i, _same, _other, _depth, _step, lines)
       when lines > @scan_limit,
       do: nil

  defp scan_pair(text, l, line, i, same, other, depth, step, lines) do
    n = tuple_size(line)

    cond do
      i >= n and l >= Text.last_line(text) ->
        nil

      i >= n ->
        scan_pair(text, l + 1, graphemes(text, l + 1), 0, same, other, depth, step, lines + 1)

      i < 0 and l == 0 ->
        nil

      i < 0 ->
        prev = graphemes(text, l - 1)
        scan_pair(text, l - 1, prev, tuple_size(prev) - 1, same, other, depth, step, lines + 1)

      elem(line, i) == other and depth == 1 ->
        {l, i}

      elem(line, i) == other ->
        scan_pair(text, l, line, i + step, same, other, depth - 1, step, lines)

      elem(line, i) == same ->
        scan_pair(text, l, line, i + step, same, other, depth + 1, step, lines)

      true ->
        scan_pair(text, l, line, i + step, same, other, depth, step, lines)
    end
  end

  @batch 256

  # First match in lines `from..to` (ascending) whose column passes `keep`.
  defp scan_fwd(_text, _regex, from, to, _keep) when from > to, do: nil

  defp scan_fwd(text, regex, from, to, keep) do
    count = min(@batch, to - from + 1)

    text
    |> Text.slice(from, count)
    |> Enum.with_index(from)
    |> Enum.find_value(fn {line, l} ->
      case Enum.find(matches(regex, line), fn {col, _} -> keep.(col) end) do
        nil -> nil
        {col, _} -> {l, col}
      end
    end)
    |> case do
      nil -> scan_fwd(text, regex, from + count, to, keep)
      found -> found
    end
  end

  # Last match in lines `from..to` (descending) whose column passes `keep`.
  defp scan_back(_text, _regex, from, to, _keep) when from < to, do: nil

  defp scan_back(text, regex, from, to, keep) do
    count = min(@batch, from - to + 1)
    first = from - count + 1

    text
    |> Text.slice(first, count)
    |> Enum.with_index(first)
    |> Enum.reverse()
    |> Enum.find_value(fn {line, l} ->
      case regex |> matches(line) |> Enum.filter(fn {col, _} -> keep.(col) end) |> List.last() do
        nil -> nil
        {col, _} -> {l, col}
      end
    end)
    |> case do
      nil -> scan_back(text, regex, first - 1, to, keep)
      found -> found
    end
  end
end
