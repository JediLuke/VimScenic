defmodule VimScenic.Core.Motion do
  @moduledoc """
  Cursor motions, resolved against a text.

  A motion takes a position and returns where it leads and how an operator
  should treat the span between the two: `:exclusive` (up to, not including,
  the target), `:inclusive` (including it) or `:linewise` (whole lines).

  Nothing here knows about keys. The interpreter turns `3w` into
  `resolve(text, pos, :word_fwd, 3, ctx)`.
  """

  alias VimScenic.Core.{Cells, Scan, Text}

  @type kind :: :exclusive | :inclusive | :linewise
  @type result :: %{pos: Text.pos(), kind: kind, want: non_neg_integer | :eol | nil}

  @doc """
  Resolve `motion` from `pos`.

  `count` is nil when none was typed, which matters to `G`, `gg` and `%`.
  `ctx` carries what a few motions need beyond the text:

    * `:want` — the screen column `j` and `k` aim for, or `:eol`
    * `:tab` — the width of a tab, for turning columns into screen columns
    * `:top`, `:rows`, `:so` — the window and 'scrolloff', for `H`, `M`, `L`
    * `:sol` — 'startofline'
    * `:operator` — true when the motion is an operator's target
    * `:visual` — true in Visual mode, where the cursor may rest on the end
      of a line
    * `:past_end` — true where the cursor may sit after the last character
      (Insert mode and Visual mode)

  A result may carry `:fail`: see `result/3`.
  """
  @spec resolve(Text.t(), Text.pos(), term, pos_integer | nil, map) :: {:ok, result} | :error
  def resolve(text, pos, motion, count, ctx \\ %{})

  # `h` and `l`, and Backspace and Space, which cross to the next line as
  # 'whichwrap' has them do by default. These are Vim's nv_left and nv_right.
  def resolve(text, pos, motion, count, ctx) when motion in [:left, :backspace] do
    left(text, pos, n(count), n(count), motion == :backspace, ctx, false)
  end

  def resolve(text, pos, motion, count, ctx) when motion in [:right, :space] do
    right(text, pos, n(count), n(count), motion == :space, ctx, false)
  end

  def resolve(text, {l, c}, dir, count, ctx) when dir in [:up, :down] do
    target = if dir == :up, do: l - n(count), else: l + n(count)
    target = target |> max(0) |> min(Text.last_line(text))

    if target == l do
      :error
    else
      want = Map.get(ctx, :want) || Cells.want(Text.line!(text, l), c, tab(ctx))
      col = want_col(text, target, want, Map.get(ctx, :past_end, false), tab(ctx))
      {:ok, %{pos: {target, col}, kind: :linewise, want: want}}
    end
  end

  # `w` and `W`. An operator's `w` over the last word of a line stops at the
  # end of that line, not at the first word of the next.
  def resolve(text, pos, motion, count, ctx) when motion in [:word_fwd, :WORD_fwd] do
    {status, s} = Scan.fwd_word(Scan.at(text, pos), n(count), motion == :WORD_fwd, operator?(ctx))

    word_result(pos, s, status, :exclusive, :soft, ctx)
  end

  def resolve(text, pos, motion, count, ctx) when motion in [:word_end, :WORD_end] do
    {status, s} = Scan.end_word(Scan.at(text, pos), n(count), motion == :WORD_end, false, false)
    word_result(pos, s, status, :inclusive, :soft, ctx)
  end

  # `cw` on a word changes to the end of that word, where `ce` from the last
  # letter of a word would run on to the end of the next one.
  def resolve(text, pos, motion, count, ctx) when motion in [:word_end_here, :WORD_end_here] do
    {status, s} =
      Scan.end_word(Scan.at(text, pos), n(count), motion == :WORD_end_here, true, false)

    word_result(pos, s, status, :inclusive, :soft, ctx)
  end

  def resolve(text, pos, motion, count, _ctx) when motion in [:word_back, :WORD_back] do
    {status, s} = Scan.bck_word(Scan.at(text, pos), n(count), motion == :WORD_back, false)
    result(Scan.pos(s), :exclusive, if(status == :fail, do: :hard))
  end

  def resolve(_text, {l, _c}, :line_start, _count, _ctx), do: ok({l, 0}, :exclusive)

  def resolve(text, {l, _c}, :first_nonblank, _count, _ctx) do
    ok({l, first_nonblank(text, l)}, :exclusive)
  end

  # `$`. With a count it goes down, and fails when there is no line below.
  # In Visual mode it rests on the end of the line, after the last character.
  def resolve(text, {l, _c} = pos, :line_end, count, ctx) do
    last = Text.last_line(text)
    target = min(l + n(count) - 1, last)
    len = Text.line_len(text, target)

    cond do
      # nowhere to go down to: nothing moves, but the cursor now aims for
      # the end of whatever line it goes to next
      n(count) > 1 and l >= last -> {:ok, %{pos: pos, kind: :inclusive, want: :eol, fail: :hard}}
      Map.get(ctx, :visual, false) -> {:ok, %{pos: {target, len}, kind: :inclusive, want: :eol}}
      true -> {:ok, %{pos: {target, max(len - 1, 0)}, kind: :inclusive, want: :eol}}
    end
  end

  # `g_`: the last character that is not white space, `count - 1` lines down.
  def resolve(text, {l, _c} = pos, :last_nonblank, count, _ctx) do
    last = Text.last_line(text)

    if n(count) > 1 and l >= last do
      # as for `$`: nothing moves, but the cursor now aims for line ends
      {:ok, %{pos: pos, kind: :inclusive, want: :eol, fail: :hard}}
    else
      target = min(l + n(count) - 1, last)
      line = graphemes(text, target)
      col = last_nonblank(line, tuple_size(line) - 1)
      # on its own the cursor then aims for where it is; a shift over it
      # takes it for the end of the line
      {:ok, %{pos: {target, col}, kind: :inclusive, want: nil, aim: :eol}}
    end
  end

  def resolve(text, _pos, :file_start, count, ctx), do: sol_line(text, n(count) - 1, ctx)

  def resolve(text, _pos, :file_end, count, ctx) do
    sol_line(text, if(count, do: count - 1, else: Text.last_line(text)), ctx)
  end

  def resolve(text, _pos, {:line, line}, _count, ctx), do: sol_line(text, line, ctx)

  def resolve(text, {l, _c}, :next_line_nonblank, count, _ctx) do
    if l >= Text.last_line(text), do: :error, else: goto_line(text, l + n(count))
  end

  def resolve(text, {l, _c}, :prev_line_nonblank, count, _ctx) do
    if l == 0, do: :error, else: goto_line(text, l - n(count))
  end

  # `_` with a count goes down, and fails when there is no line below. For a
  # yank the cursor stays in its column, as it does for `yy`.
  def resolve(text, {l, c}, :line_nonblank, count, ctx) do
    last = Text.last_line(text)

    cond do
      n(count) > 1 and l >= last ->
        :error

      ctx[:operator] == :yank ->
        {:ok, %{pos: {min(l + n(count) - 1, last), c}, kind: :linewise, want: nil}}

      true ->
        goto_line(text, l + n(count) - 1)
    end
  end

  # `|` counts screen columns, and the column asked for stays the one the
  # cursor aims for even where the line is shorter.
  def resolve(text, {l, _c}, :column, count, ctx) do
    line = Text.line!(text, l)
    cell = n(count) - 1
    last = if Map.get(ctx, :past_end, false), do: String.length(line), else: String.length(line) - 1
    col = line |> Cells.col(cell, tab(ctx)) |> min(max(last, 0))
    {:ok, %{pos: {l, col}, kind: :exclusive, want: cell}}
  end

  def resolve(text, pos, {:find, char, how}, count, ctx),
    do: resolve(text, pos, {:find, char, how, false}, count, ctx)

  # `f`, `t`, `F`, `T`, and their repeats `;` and `,`. A `t` stops in front
  # of the character it finds, so one typed in front of a match stays where
  # it is; repeated with `;` it goes on to the next match instead.
  def resolve(text, {l, c}, {:find, char, how, repeat?}, count, _ctx) do
    line = graphemes(text, l)
    dir = if how in [:f, :t], do: 1, else: -1
    till? = how in [:t, :T]
    skip_first? = repeat? and till? and n(count) == 1

    case find_char(line, c, char, dir, n(count), not skip_first?) do
      nil -> :error
      i when till? -> ok({l, i - dir}, if(dir == 1, do: :inclusive, else: :exclusive))
      i -> ok({l, i}, if(dir == 1, do: :inclusive, else: :exclusive))
    end
  end

  # `}` and `{`: Vim's findpar. A count that runs out of paragraphs fails
  # and moves nothing; the last `}` in a text goes to its last character.
  def resolve(text, {l, _c} = pos, dir, count, _ctx) when dir in [:para_fwd, :para_back] do
    step = if dir == :para_fwd, do: 1, else: -1
    last = Text.last_line(text)

    case paragraphs(text, l, step, n(count), last) do
      # nothing moves, but the cursor now aims for the column it is in
      nil ->
        result(pos, :exclusive, :hard)

      ^last when step == 1 ->
        case Text.line_len(text, last) do
          0 -> ok({last, 0}, :exclusive)
          len -> ok({last, len - 1}, :inclusive)
        end

      line ->
        ok({line, 0}, :exclusive)
    end
  end

  # `%` with a count goes that percentage of the way through the lines.
  def resolve(text, _pos, :match_pair, count, ctx) when is_integer(count) do
    if count > 100 do
      :error
    else
      sol_line(text, div(Text.line_count(text) * count + 99, 100) - 1, ctx)
    end
  end

  def resolve(text, pos, :match_pair, _count, _ctx) do
    case match_pair(text, pos) do
      nil -> :error
      target -> ok(target, :inclusive)
    end
  end

  # `n` or `N` with nothing searched for yet. As any search that fails, it
  # leaves the cursor aiming for the column it is in.
  def resolve(_text, pos, :no_search, _count, _ctx), do: result(pos, :exclusive, :hard)

  # A search that starts somewhere other than the cursor: `*` and `#` look
  # from the start of the word they took.
  def resolve(text, _pos, {:search, %Regex{} = regex, dir, from}, count, ctx),
    do: resolve(text, from, {:search, regex, dir}, count, ctx)

  def resolve(text, pos, {:search, %Regex{} = regex, dir}, count, _ctx) do
    {target, _} =
      repeat(pos, n(count), fn p ->
        case search(text, p, regex, dir) do
          {:ok, found, _wrapped} -> found
          :error -> p
        end
      end)

    # A search that finds nothing leaves the cursor where it is, aiming
    # for the column it is in.
    if target == pos and search(text, pos, regex, dir) == :error do
      result(pos, :exclusive, :hard)
    else
      ok(target, :exclusive)
    end
  end

  # `H`, `M` and `L`. On their own they stay 'scrolloff' lines inside the
  # window, so the window never scrolls for them; as an operator's target
  # they go where the count says.
  def resolve(text, _pos, where, count, ctx)
      when where in [:screen_top, :screen_middle, :screen_bottom] do
    top = Map.get(ctx, :top, 0)
    rows = Map.get(ctx, :rows, 24)
    last = Text.last_line(text)
    bottom = min(top + rows - 1, last)

    line =
      case where do
        :screen_top -> min(top + n(count) - 1, last)
        :screen_bottom -> max(bottom - n(count) + 1, 0)
        :screen_middle -> top + div(bottom - top, 2)
      end

    line =
      if Map.get(ctx, :operator, false),
        do: line,
        else: within_scrolloff(line, top, rows, last, Map.get(ctx, :so, 0))

    sol_line(text, line, ctx)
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
  @spec want_col(Text.t(), integer, non_neg_integer | :eol, boolean, pos_integer) ::
          non_neg_integer
  def want_col(text, l, want, past_end? \\ false, tab \\ 8) do
    line = Text.line!(text, l)
    len = String.length(line)
    last = if past_end?, do: len, else: max(len - 1, 0)
    if want == :eol, do: last, else: line |> Cells.col(want, tab) |> min(last)
  end

  @doc """
  The line the cursor may be put on when it must stay `so` lines inside a
  window of `rows` rows starting at `top`: `line` itself, or the nearest
  line that keeps the margin. There is no margin to keep above the first
  line of the text or below its last.
  """
  @spec within_scrolloff(integer, non_neg_integer, pos_integer, non_neg_integer, non_neg_integer) ::
          non_neg_integer
  def within_scrolloff(line, top, rows, last, so) do
    bottom = min(top + rows - 1, last)
    at_start? = top == 0
    at_end? = top + rows - 1 >= last

    above = if at_start?, do: 0, else: so
    below = if at_end?, do: 0, else: so
    above = if at_end?, do: min(above, div(rows - 1, 2)), else: above
    below = if at_start?, do: min(below, div(rows, 2)), else: below

    # the two margins meet in the middle of a window too small for both
    {low, high} = narrow(top, bottom, 0, 0, above, below)

    cond do
      low >= high -> min(low, high)
      line < low and not at_start? -> low
      line > high and not at_end? -> high
      true -> line
    end
  end

  defp narrow(low, high, above, below, above_wanted, below_wanted)
       when (above < above_wanted or below < below_wanted) and low < high do
    {high, below} =
      if below < below_wanted and (below <= above or above >= above_wanted),
        do: {high - 1, below + 1},
        else: {high, below}

    {low, above} =
      if above < above_wanted and (above < below or below >= below_wanted),
        do: {low + 1, above + 1},
        else: {low, above}

    narrow(low, high, above, below, above_wanted, below_wanted)
  end

  defp narrow(low, high, _above, _below, _above_wanted, _below_wanted), do: {low, high}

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

  # A motion that could not go the whole way still says how far it got.
  # `:soft` is a `w` or `e` that ran out of text: on its own the cursor moves
  # and the command counts as failed; an operator carries on with what there
  # is. `:hard` (`b` at the top) calls an operator off as well.
  defp result(pos, kind, nil), do: ok(pos, kind)
  defp result(pos, kind, fail), do: {:ok, %{pos: pos, kind: kind, want: nil, fail: fail}}

  # Where a `w` or `e` ended. A cursor that moved forward onto the end of a
  # line steps back onto the last character, and the motion then includes
  # it; in Visual mode the cursor may rest there.
  defp word_result(pos, s, status, kind, fail, ctx) do
    target = Scan.pos(s)

    {target, kind} =
      if target > pos and s.c > 0 and Scan.char(s) == nil and not Map.get(ctx, :visual, false) do
        {{s.l, s.c - 1}, :inclusive}
      else
        {target, kind}
      end

    result(target, kind, if(status == :fail, do: fail))
  end

  defp goto_line(text, line) do
    line = line |> max(0) |> min(Text.last_line(text))
    {:ok, %{pos: {line, first_nonblank(text, line)}, kind: :linewise, want: nil}}
  end

  # A line reached by `G`, `gg`, `H`, `M`, `L` or a line number. Under
  # 'startofline' the cursor goes to its first non-blank; without it (Neovim's
  # default) it keeps the column it was aiming for, as `j` does.
  defp sol_line(text, line, ctx) do
    if Map.get(ctx, :sol, false) do
      goto_line(text, line)
    else
      line = line |> max(0) |> min(Text.last_line(text))
      want = Map.get(ctx, :want) || 0
      col = want_col(text, line, want, Map.get(ctx, :past_end, false), tab(ctx))
      {:ok, %{pos: {line, col}, kind: :linewise, want: want}}
    end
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

  # Step from `col` in direction `dir` to the `count`th `char`. With `stop?`
  # false the first character looked at is passed over even if it matches.
  defp find_char(_line, col, _char, _dir, 0, _stop?), do: col

  defp find_char(line, col, char, dir, count, stop?) do
    col = col + dir

    cond do
      col < 0 or col >= tuple_size(line) -> nil
      elem(line, col) == char and stop? -> find_char(line, col, char, dir, count - 1, true)
      true -> find_char(line, col, char, dir, count, true)
    end
  end

  defp last_nonblank(line, col) when col > 0 do
    if elem(line, col) in [" ", "\t"], do: last_nonblank(line, col - 1), else: col
  end

  defp last_nonblank(_line, _col), do: 0

  defp tab(ctx), do: Map.get(ctx, :tab, 8)

  # One step left for each of `n`. Backspace at the start of a line goes to
  # the end of the line before; under a delete or a change it stops on that
  # line's end, so what is taken is the line break itself.
  defp left(_text, pos, 0, _total, _wrap?, _ctx, no_adjust?), do: left_result(pos, no_adjust?)

  defp left(text, {l, c}, n, total, wrap?, ctx, no_adjust?) do
    cond do
      c > 0 ->
        left(text, {l, c - 1}, n - 1, total, wrap?, ctx, no_adjust?)

      wrap? and l > 0 ->
        len = Text.line_len(text, l - 1)
        break? = ctx[:operator] in [:delete, :change] and len > 0
        col = if break? or Map.get(ctx, :visual, false), do: len, else: max(len - 1, 0)
        left(text, {l - 1, col}, n - 1, total, wrap?, ctx, no_adjust? or break?)

      # nowhere to go: a failure only when nothing moved and no operator waits
      n == total and not operator?(ctx) ->
        :error

      true ->
        left_result({l, c}, no_adjust?)
    end
  end

  defp left_result(pos, false), do: ok(pos, :exclusive)

  defp left_result(pos, true),
    do: {:ok, %{pos: pos, kind: :exclusive, want: nil, no_adjust: true}}

  # One step right for each of `n`. The cursor does not step onto the end of
  # a line (in Visual mode it may). Under an operator the last character of
  # a line counts as taken when the cursor cannot go on, and Space then
  # counts the line break as one more step.
  defp right(_text, pos, 0, _total, _wrap?, _ctx, incl?), do: right_result(pos, incl?)

  defp right(text, {l, c}, n, total, wrap?, ctx, incl?) do
    len = Text.line_len(text, l)
    visual? = Map.get(ctx, :visual, false)
    blocked? = if visual? or Map.get(ctx, :past_end, false), do: c >= len, else: c >= len - 1

    cond do
      not blocked? ->
        right(text, {l, c + 1}, n - 1, total, wrap?, ctx, incl?)

      wrap? and l < Text.last_line(text) ->
        if operator?(ctx) and not incl? and len > 0 do
          right(text, {l, c}, n - 1, total, wrap?, ctx, true)
        else
          right(text, {l + 1, 0}, n - 1, total, wrap?, ctx, false)
        end

      operator?(ctx) ->
        right_result({l, c}, incl? or len > 0)

      n == total ->
        :error

      true ->
        right_result({l, c}, incl?)
    end
  end

  defp right_result(pos, incl?), do: ok(pos, if(incl?, do: :inclusive, else: :exclusive))

  defp operator?(ctx), do: Map.get(ctx, :operator, false) not in [false, nil]

  defp paragraphs(_text, line, _step, 0, _last), do: line

  defp paragraphs(text, line, step, count, last) do
    case paragraph(text, line, step, true, false, count, last) do
      nil -> nil
      line -> paragraphs(text, line, step, count - 1, last)
    end
  end

  # On from `line` to the next line that starts a paragraph, once a line
  # with something on it has been passed.
  defp paragraph(text, line, step, first?, passed?, count, last) do
    passed? = passed? or Text.line!(text, line) != ""

    cond do
      not first? and passed? and paragraph_boundary?(text, line) -> line
      # the edge of the text: the place to stop, unless there is more to count
      line + step < 0 or line + step > last -> if count > 1, do: nil, else: line
      true -> paragraph(text, line + step, step, false, passed?, count, last)
    end
  end

  defp paragraph_boundary?(text, line), do: Text.line!(text, line) == "" or macro_line?(text, line)

  # 'paragraphs' and 'sections' at their defaults: the nroff macros that
  # start one.
  @paragraph_macros ~w(IP LP PP QP TP HP LI Pp Lp It pp lp ip bp)
  @section_macros ["SH", "NH", "H ", "HU", "nh", "sh"]

  @doc """
  Whether a line that is not empty starts a paragraph or section by itself:
  a form feed, or an nroff macro named in 'paragraphs' or 'sections'.
  """
  @spec macro_line?(Text.t(), non_neg_integer) :: boolean
  def macro_line?(text, line) do
    case Text.line!(text, line) do
      "\f" <> _ -> true
      "." <> rest -> macro?(rest, @section_macros) or macro?(rest, @paragraph_macros)
      _ -> false
    end
  end

  defp macro?(rest, macros) do
    name = rest |> String.slice(0, 2) |> String.pad_trailing(2)
    name in macros
  end

  @pairs %{"(" => ")", "[" => "]", "{" => "}"}
  @closers %{")" => "(", "]" => "[", "}" => "{"}
  @scan_limit 5_000

  defp match_pair(text, {l, c}) do
    line = graphemes(text, l)
    n = tuple_size(line)
    # past the end of the line (as the cursor may be in Visual mode), the
    # last character is where the search starts
    c = if c >= n and n > 0, do: n - 1, else: c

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
