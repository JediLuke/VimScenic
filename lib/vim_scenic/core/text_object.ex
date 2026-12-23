defmodule VimScenic.Core.TextObject do
  @moduledoc """
  Text objects: what `iw`, `aw`, `i"`, `a(`, `ip` and their kin select.

  `select/5` answers for both of the places an object is used. After an
  operator (`visual` is nil) it gives the start of the object and where the
  cursor ends, which the buffer then treats exactly as it treats a motion
  from the one to the other. In Visual mode it gives the selection's new
  anchor and cursor: an object typed over a selection that already holds one
  extends it (`vawaw` takes two words, `vi(i(` grows to the enclosing pair).

  The four kinds are Vim's `current_word`, `current_quote`, `current_block`
  and `current_par`, carried over step for step on a `Scan` cursor, so a
  count, an empty line or the last word of a buffer comes out as Vim has it.
  """

  alias VimScenic.Core.{Motion, Scan, Text}

  @type selection :: %{
          start: Text.pos(),
          cursor: Text.pos(),
          kind: :inclusive | :exclusive | :linewise,
          type: :char | :line | :keep
        }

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

  # 'quoteescape' at its default.
  @quote_escape ["\\"]

  @doc "Whether `key` names a text object after `i` or `a`."
  @spec object?(String.t()) :: boolean
  def object?(key), do: key in ["w", "W", "p"] or key in @quotes or is_map_key(@brackets, key)

  @doc "The pairs of brackets that are objects, by the keys that name them."
  @spec brackets() :: map
  def brackets, do: @brackets

  @doc """
  Select `count` objects at `cursor`. `visual` is nil after an operator, or
  the selection's `%{anchor: pos, type: :char | :line}` in Visual mode.

  In the answer, `start` is where the object starts (the selection's new
  anchor), `cursor` is where the cursor ends, and `kind` says how an
  operator takes the span between them. `type` is the kind of selection
  Visual mode is left in, `:keep` for the one it was in.

  `{:fail, pos}` is an object that could not be completed (`2iw` on the
  last word of a text) and the place the cursor is left at; `:error` one
  that is not there at all.
  """
  @spec select(
          Text.t(),
          Text.pos(),
          nil | map,
          {:inner | :around, String.t()},
          pos_integer
        ) ::
          {:ok, selection} | {:fail, Text.pos()} | {:fail, Text.pos(), Text.pos()} | :error
  def select(text, cursor, visual, {scope, key}, count \\ 1) do
    include? = scope == :around

    cond do
      key in ["w", "W"] ->
        word(text, cursor, visual, count, include?, key == "W")

      key in @quotes ->
        quoted(text, cursor, visual, count, include?, key)

      key == "p" ->
        paragraph(text, cursor, visual, count, include?)

      is_map_key(@brackets, key) ->
        {open, close} = @brackets[key]
        block(text, cursor, visual, count, include?, open, close)

      true ->
        :error
    end
  catch
    :fail -> :error
    {:fail, pos} -> {:fail, pos}
    # in Visual mode the selection starts where the attempt started it
    {:fail, pos, nil} -> {:fail, pos}
    {:fail, pos, anchor} -> {:fail, pos, anchor}
  end

  @doc """
  The span of one object at `pos`, as `{from, to, :char}` with `to`
  exclusive, or `{first, last, :line}`.
  """
  @spec resolve(Text.t(), Text.pos(), {:inner | :around, String.t()}, pos_integer) ::
          {:ok, {Text.pos(), Text.pos(), :char | :line}} | :error
  def resolve(text, pos, object, count \\ 1) do
    case select(text, pos, nil, object, count) do
      {:ok, %{start: {l1, _}, cursor: {l2, _}, kind: :linewise}} ->
        {:ok, {{l1, 0}, {l2, 0}, :line}}

      {:ok, %{start: start, cursor: {l, c}, kind: :inclusive}} ->
        {:ok, {start, {l, min(c + 1, Text.line_len(text, l))}, :char}}

      {:ok, %{start: start, cursor: cursor, kind: :exclusive}} ->
        {:ok, {start, cursor, :char}}

      _ ->
        :error
    end
  end

  # ── words ───────────────────────────────────────────────────────────────

  defp word(text, cursor, visual, count, include?, big?) do
    s = Scan.at(text, cursor)

    # (With 'selection' exclusive, a selection whose cursor a motion left
    # after its last character: Vim's end_word() steps the later end back
    # onto the character before it looks for the end of a word, once. The
    # note of that outlives the selection, so a selection just begun may
    # have it too.)
    noted? = visual != nil and visual.type == :char and Map.get(visual, :exclu_adj, false)

    # With no selection, or one of a single character: the word or the white
    # space under the cursor.
    {s, start, count, include_white?, anchor, step_back?} =
      if visual == nil or visual.anchor == cursor do
        s = Scan.back_in_line(s, big?)
        start = Scan.pos(s)

        if Scan.class(s, big?) == 0 == include? do
          # on white space and taking white space, or on a word and not: to
          # the end of the word. (end_word() steps back the end where the
          # selection began, when the cursor has gone back from it to the
          # start of the word: nothing comes of that but that it is done.)
          s = ok!(Scan.end_word(s, 1, big?, true, true))
          {s, start, count - 1, false, visual && start, noted? and start == cursor}
        else
          # on a word and taking the white space after it, or on white space
          # alone: up to the start of the next word
          {_, s} = Scan.fwd_word(s, 1, big?, true)
          s = if s.c == 0, do: elem(Scan.decl(s), 1), else: %{s | c: s.c - 1}
          {s, start, count - 1, include?, visual && start, noted?}
        end
      else
        {s, visual.anchor, count, false, visual.anchor, noted?}
      end

    # an object that cannot be completed keeps what was selected so far
    {s, inclusive?, still?} =
      try do
        more_words(s, anchor, count, include?, big?, true, step_back?)
      catch
        {:fail, pos} -> throw({:fail, pos, anchor})
      end

    # With no white space at the end, take the white space in front instead:
    # `daw` on the last word of a sentence. But not a line's indent.
    start =
      if include_white? and (Scan.class(s, big?) != 0 or (s.c == 0 and not inclusive?)) do
        white_before(text, start, big?) || start
      else
        start
      end

    {:ok,
     %{
       start: start,
       cursor: Scan.pos(s),
       kind: if(inclusive?, do: :inclusive, else: :exclusive),
       type: :char,
       # (the step back was taken: the selection is no longer one a motion
       # left the cursor after)
       stepped_back: noted? and not still?
     }}
  end

  defp more_words(s, _anchor, count, _include?, _big?, inclusive?, step_back?) when count <= 0,
    do: {s, inclusive?, step_back?}

  defp more_words(s, anchor, count, include?, big?, _inclusive?, step_back?) do
    if anchor != nil and Scan.pos(s) < anchor do
      # the cursor is at the start of the selection: extend backwards
      s = moved!(Scan.decl(s))

      s =
        if include? != (Scan.class(s, big?) != 0) do
          ok!(Scan.bck_word(s, 1, big?, true))
        else
          s = ok!(Scan.bckend_word(s, 1, big?, true))
          elem(Scan.incl(s), 1)
        end

      more_words(s, anchor, count - 1, include?, big?, true, step_back?)
    else
      s = moved!(Scan.incl(s))

      if include? != (Scan.class(s, big?) == 0) do
        {status, s} = Scan.fwd_word(s, 1, big?, true)
        if status == :fail and count > 1, do: throw({:fail, Scan.pos(s)})

        # an end just past a line break does not take the line break
        if s.c == 0 do
          more_words(s, anchor, count - 1, include?, big?, false, step_back?)
        else
          more_words(%{s | c: s.c - 1}, anchor, count - 1, include?, big?, true, step_back?)
        end
      else
        # (the step back, unless the cursor is where the selection began:
        # then it is still to come)
        {s, step_back?} =
          cond do
            not step_back? or Scan.pos(s) == anchor -> {s, step_back?}
            s.c > 0 -> {%{s | c: s.c - 1}, false}
            s.l > 0 -> {Scan.at(s.text, {s.l - 1, Text.line_len(s.text, s.l - 1)}), false}
            true -> {s, false}
          end

        s = ok!(Scan.end_word(s, 1, big?, true, true))
        more_words(s, anchor, count - 1, include?, big?, true, step_back?)
      end
    end
  end

  # The start of the white space in front of `start`, unless it is the indent.
  defp white_before(_text, {_l, 0}, _big?), do: nil

  defp white_before(text, {l, c}, big?) do
    s = text |> Scan.at({l, c - 1}) |> Scan.back_in_line(big?)
    if Scan.class(s, big?) == 0 and s.c > 0, do: Scan.pos(s)
  end

  # A word object that cannot be completed leaves the cursor where the
  # attempt got to, as Vim does.
  defp ok!({:ok, s}), do: s
  defp ok!({:fail, s}), do: throw({:fail, Scan.pos(s)})

  defp moved!({-1, s}), do: throw({:fail, Scan.pos(s)})
  defp moved!({_, s}), do: s

  # ── quotes ──────────────────────────────────────────────────────────────

  defp quoted(text, {l, col} = cursor, visual, count, include?, q) do
    line = text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()
    at = fn i -> if i >= 0 and i < tuple_size(line), do: elem(line, i) end

    # a selection that runs over lines is beyond this object
    if visual != nil and elem(visual.anchor, 0) != l, do: throw(:fail)

    vcol = visual && elem(visual.anchor, 1)
    vis_empty? = visual == nil or visual.anchor == cursor
    vis_before? = visual != nil and visual.anchor < cursor
    # (the column Vim reads before it steps the cursor back for a
    # selection that does not take its last character: the search for the
    # quotes starts from there)
    col0 = (visual && visual[:col_start]) || col

    # Does the selection exactly span the inside of a pair of quotes? And is
    # there a quote in it?
    {inside_quotes?, selected_quote?} =
      if vis_empty? do
        {false, false}
      else
        {from, to} = if vis_before?, do: {vcol, col}, else: {col, vcol}
        inside? = from > 0 and at.(from - 1) == q and at.(to) != nil and at.(to + 1) == q
        {inside?, Enum.any?(from..to//1, &(at.(&1) == q))}
      end

    {col_start, col_end} =
      cond do
        # already selecting, and on a quote: the next quoted string
        not vis_empty? and at.(col0) == q and vis_before? ->
          col_start = next_quote(line, col0 + 1, q, nil) || throw(:fail)

          case next_quote(line, col_start + 1, q, @quote_escape) do
            # perhaps it was a starting quote
            nil -> {col, col_start}
            col_end -> {col_start, col_end}
          end

        not vis_empty? and at.(col0) == q ->
          col_end = prev_quote(line, col0, q, nil)
          if at.(col_end) != q, do: throw(:fail)
          col_start = prev_quote(line, col_end, q, @quote_escape)
          # perhaps it was an ending quote
          if at.(col_start) != q, do: {col_end, col}, else: {col_start, col_end}

        # on a quote, which may open or close: count from the start of the
        # line. The same with a selection, which may sit between two strings.
        at.(col0) == q or not vis_empty? ->
          first_col =
            cond do
              vis_empty? -> col0
              vis_before? -> next_quote(line, col0, q, nil) || -1
              true -> prev_quote(line, col0, q, nil)
            end

          pair_around(line, 0, first_col, q)

        true ->
          # a starting quote before the cursor, or failing that after it
          col_start = prev_quote(line, col0, q, @quote_escape)

          col_start =
            if at.(col_start) == q,
              do: col_start,
              else: next_quote(line, col_start, q, nil) || throw(:fail)

          col_end = next_quote(line, col_start + 1, q, @quote_escape) || throw(:fail)
          {col_start, col_end}
      end

    # `a"` takes the white space after the closing quote, or before the
    # opening one when there is none after.
    {col_start, col_end} =
      cond do
        not include? -> {col_start, col_end}
        white?(at.(col_end + 1)) -> {col_start, skip_white(at, col_end, 1)}
        true -> {skip_white(at, col_start, -1), col_end}
      end

    # After `vi"` another `i"` takes the quotes; so does `2i"`.
    col_start =
      if not include? and count < 2 and (vis_empty? or not inside_quotes?),
        do: col_start + 1,
        else: col_start

    with_quote? = include? or count > 1 or (not vis_empty? and inside_quotes?)
    # where the cursor ends when the closing quote is taken: one past it
    past = if with_quote?, do: col_end + 1, else: col_end

    cond do
      visual == nil ->
        {:ok, %{start: {l, col_start}, cursor: {l, past}, kind: :exclusive, type: :char}}

      vis_empty? or vis_before? ->
        anchor =
          if vis_empty? or
               (not selected_quote? and
                  (inside_quotes? or
                     (at.(vcol) != q and (vcol == 0 or at.(vcol - 1) != q)))),
             do: {l, col_start},
             else: visual.anchor

        {:ok, %{start: anchor, cursor: {l, max(past - 1, 0)}, kind: :inclusive, type: :char}}

      true ->
        # the cursor is at the start of the selection
        anchor =
          if inside_quotes? or
               (not selected_quote? and at.(vcol) != q and
                  (at.(vcol) == nil or at.(vcol + 1) != q)),
             do: {l, max(past - 1, 0)},
             else: visual.anchor

        {:ok, %{start: anchor, cursor: {l, col_start}, kind: :inclusive, type: :char}}
    end
  end

  # The pair of quotes around `first_col`, pairing them off from `from`.
  defp pair_around(line, from, first_col, q) do
    col_start = next_quote(line, from, q, nil)
    if col_start == nil or col_start > first_col, do: throw(:fail)
    col_end = next_quote(line, col_start + 1, q, @quote_escape) || throw(:fail)

    if col_start <= first_col and first_col <= col_end,
      do: {col_start, col_end},
      else: pair_around(line, col_end + 1, first_col, q)
  end

  # The first quote at or after `col`, or nil. A character after one of
  # `escape` is passed over.
  defp next_quote(line, col, q, escape) do
    cond do
      col >= tuple_size(line) -> nil
      escape != nil and elem(line, col) in escape -> next_quote(line, col + 2, q, escape)
      elem(line, col) == q -> col
      true -> next_quote(line, col + 1, q, escape)
    end
  end

  # The last quote before `col`, or 0. A quote after an odd number of escape
  # characters is not one.
  defp prev_quote(_line, col, _q, _escape) when col <= 0, do: 0

  defp prev_quote(line, col, q, escape) do
    col = col - 1
    n = if escape, do: escapes_before(line, col, escape, 0), else: 0

    cond do
      rem(n, 2) == 1 -> prev_quote(line, col - n, q, escape)
      elem(line, col) == q -> col
      true -> prev_quote(line, col, q, escape)
    end
  end

  defp escapes_before(line, col, escape, n) do
    if col - n > 0 and elem(line, col - n - 1) in escape,
      do: escapes_before(line, col, escape, n + 1),
      else: n
  end

  defp white?(g), do: g in [" ", "\t"]

  defp skip_white(at, col, step) do
    if white?(at.(col + step)) and col + step >= 0, do: skip_white(at, col + step, step), else: col
  end

  # ── brackets ────────────────────────────────────────────────────────────

  defp block(text, cursor, visual, count, include?, open, close) do
    {s, old_start, old_end} =
      cond do
        visual == nil or visual.anchor == cursor ->
          s = Scan.at(text, cursor)
          # a `{` is looked for past the indent
          s = if open == "{", do: out_of_indent(s), else: s
          # on the opening bracket: the block it opens
          s = if Scan.char(s) == open, do: %{s | c: s.c + 1}, else: s
          {s, cursor, cursor}

        visual.anchor < cursor ->
          {Scan.at(text, visual.anchor), visual.anchor, cursor}

        true ->
          {Scan.at(text, cursor), cursor, visual.anchor}
      end

    # The unclosed opening bracket before the cursor, `count` levels out; or,
    # when the cursor is in no block, the `count`th one after it.
    dir = if match(s, :back, open, close), do: :back, else: :fwd
    open_at = nth_match(s, dir, open, close, count)
    close_at = match(open_at, :fwd, close, open) || throw(:fail)

    if include? do
      finish_block(visual, Scan.pos(open_at), close_at, false)
    else
      inside_block(visual, open_at, close_at, old_start, old_end, open, close)
    end
  end

  defp nth_match(s, _dir, _open, _close, 0), do: s

  defp nth_match(s, dir, open, close, n) do
    found = match(s, dir, open, close) || throw(:fail)
    nth_match(found, dir, open, close, n - 1)
  end

  # Without the brackets themselves. In Visual mode, when that is no more
  # than was selected already, the block around it is taken instead.
  defp inside_block(visual, open_at, close_at, old_start, old_end, open, close) do
    start = open_at |> Scan.incl() |> elem(1)
    sol? = close_at.c == 0
    {_, last} = Scan.decl(close_at)
    {last, sol?} = back_out_of_indent(last, sol?)

    start_pos = Scan.pos(start)
    last_pos = Scan.pos(last)

    # In Visual mode there is nothing to select inside an empty pair: the
    # place after the opening bracket is the closing one. (A closing
    # bracket with only indent before it, on the line after the opening
    # one, is no empty pair: the line break and the indent are taken, from
    # the end backwards.)
    if visual != nil and start_pos == Scan.pos(close_at), do: throw(:fail)

    if visual != nil and start_pos >= old_start and old_end >= last_pos and start_pos != last_pos do
      {_, before} = old_start |> then(&Scan.at(open_at.text, &1)) |> Scan.decl()
      open_at = match(before, :back, open, close) || throw(:fail)
      close_at = match(open_at, :fwd, close, open) || throw(:fail)
      inside_block(visual, open_at, close_at, old_start, old_end, open, close)
    else
      finish_block(visual, start_pos, last, sol?)
    end
  end

  # In Visual mode the cursor rests on the last character taken, and a
  # closing bracket at the start of its line gives up the line break before
  # it. After an operator the end is the cursor; an empty pair is no text.
  defp finish_block(nil, start, last, sol?) do
    cond do
      sol? ->
        {_, last} = Scan.incl(last)
        {:ok, %{start: start, cursor: Scan.pos(last), kind: :exclusive, type: :char}}

      start <= Scan.pos(last) ->
        {:ok, %{start: start, cursor: Scan.pos(last), kind: :inclusive, type: :char}}

      true ->
        {:ok, %{start: start, cursor: start, kind: :exclusive, type: :char}}
    end
  end

  defp finish_block(_visual, start, last, sol?) do
    last = if sol? and Scan.char(last) != nil, do: elem(Scan.inc(last), 1), else: last
    {:ok, %{start: start, cursor: Scan.pos(last), kind: :inclusive, type: :char}}
  end

  # Forward while the cursor is in its line's indent.
  defp out_of_indent(s) do
    if in_indent?(s) do
      case Scan.inc(s) do
        {0, s} -> out_of_indent(s)
        {_, s} -> s
      end
    else
      s
    end
  end

  defp back_out_of_indent(s, sol?) do
    if in_indent?(s) do
      case Scan.decl(s) do
        {0, s} -> back_out_of_indent(s, true)
        {_, s} -> {s, true}
      end
    else
      {s, sol?}
    end
  end

  # Whether everything up to and including the cursor is white space.
  defp in_indent?(%Scan{c: c, line: line}) do
    c < tuple_size(line) and Enum.all?(0..c//1, &white?(elem(line, &1)))
  end

  # The nearest `find` in direction `dir` that is not paired off with a
  # `nest` passed on the way. The character under the cursor is not looked
  # at, and a bracket after an odd number of backslashes does not count.
  defp match(s, dir, find, nest), do: do_match(s, dir, find, nest, 0)

  defp do_match(s, dir, find, nest, depth) do
    case step(s, dir, [find, nest]) do
      nil ->
        nil

      s ->
        c = Scan.char(s)

        cond do
          c not in [find, nest] or escaped?(s) -> do_match(s, dir, find, nest, depth)
          c == nest -> do_match(s, dir, find, nest, depth + 1)
          depth == 0 -> s
          true -> do_match(s, dir, find, nest, depth - 1)
        end
    end
  end

  # One character on. Leaving a line, go straight to the next line that has
  # one of the brackets in it: the lines between cannot matter, and a block
  # may be many thousands of lines long.
  defp step(%Scan{c: c, line: line} = s, :fwd, _brackets) when c < tuple_size(line),
    do: %{s | c: c + 1}

  defp step(%Scan{c: c} = s, :back, _brackets) when c > 0, do: %{s | c: c - 1}

  defp step(%Scan{text: text, l: l}, :fwd, brackets) do
    case line_after(text, l + 1, Text.last_line(text), brackets) do
      nil -> nil
      found -> Scan.at(text, {found, 0})
    end
  end

  defp step(%Scan{text: text, l: l}, :back, brackets) do
    case line_before(text, l - 1, brackets) do
      nil ->
        nil

      found ->
        s = Scan.at(text, {found, 0})
        # at the end of that line, to be walked back over
        %{s | c: Scan.len(s)}
    end
  end

  @batch 256

  # The first line from `from` to `last` that contains one of `brackets`.
  defp line_after(_text, from, last, _brackets) when from > last, do: nil

  defp line_after(text, from, last, brackets) do
    count = min(@batch, last - from + 1)

    case text |> Text.slice(from, count) |> Enum.find_index(&String.contains?(&1, brackets)) do
      nil -> line_after(text, from + count, last, brackets)
      i -> from + i
    end
  end

  # The last line from `from` back to the first that contains one of `brackets`.
  defp line_before(_text, from, _brackets) when from < 0, do: nil

  defp line_before(text, from, brackets) do
    first = max(from - @batch + 1, 0)

    text
    |> Text.slice(first, from - first + 1)
    |> Enum.reverse()
    |> Enum.find_index(&String.contains?(&1, brackets))
    |> case do
      nil -> line_before(text, first - 1, brackets)
      i -> from - i
    end
  end

  defp escaped?(%Scan{c: c, line: line}), do: rem(backslashes(line, c - 1, 0), 2) == 1

  defp backslashes(line, i, n) when i >= 0 do
    if elem(line, i) == "\\", do: backslashes(line, i - 1, n + 1), else: n
  end

  defp backslashes(_line, _i, n), do: n

  # ── paragraphs ──────────────────────────────────────────────────────────

  defp paragraph(text, {l, _c}, visual, count, include?) do
    if visual != nil and elem(visual.anchor, 0) != l do
      # a selection of more than one line is extended
      extend_paragraphs(text, l, elem(visual.anchor, 0), count, include?)
    else
      last = Text.last_line(text)
      white = &white_line?(text, &1)
      white_in_front? = white.(l)

      # back to the start of the paragraph, or of the blank lines
      start = para_start(text, l, white_in_front?)

      # past any blank lines
      stop = Enum.find(start..last//1, last + 1, &(not white.(&1))) - 1

      n = if not include? and white_in_front?, do: count - 1, else: count
      stop = more_paragraphs(text, stop, n, include?, white_in_front?, last)

      # no blank lines at the end: take the ones in front, if there are any
      start =
        if not white_in_front? and not white.(stop) and include? do
          blank_run_start(text, start)
        else
          start
        end

      cond do
        # In a selection of lines, from the first line of a paragraph the
        # object counts on from there, so that `Vipip` moves on.
        visual != nil and visual.type == :line and start == l ->
          extend_paragraphs(text, l, elem(visual.anchor, 0), count, include?)

        visual != nil ->
          anchor = if elem(visual.anchor, 0) != start, do: {start, 0}, else: visual.anchor
          {:ok, %{start: anchor, cursor: {stop, 0}, kind: :linewise, type: :line}}

        true ->
          {:ok, %{start: {start, 0}, cursor: {stop, 0}, kind: :linewise, type: :line}}
      end
    end
  end

  defp para_start(_text, 0, _white?), do: 0

  defp para_start(text, l, true) do
    if white_line?(text, l - 1), do: para_start(text, l - 1, true), else: l
  end

  defp para_start(text, l, false) do
    if white_line?(text, l - 1) or start_ps?(text, l), do: l, else: para_start(text, l - 1, false)
  end

  defp blank_run_start(text, l) do
    if l > 0 and white_line?(text, l - 1), do: blank_run_start(text, l - 1), else: l
  end

  defp more_paragraphs(_text, stop, n, _include?, _white_in_front?, _last) when n <= 0, do: stop

  defp more_paragraphs(text, stop, n, include?, white_in_front?, last) do
    if stop >= last, do: throw(:fail)

    do_white? = not include? and white_line?(text, stop + 1)

    # to the end of the paragraph
    stop = if include? or not do_white?, do: para_end(text, stop + 1, last), else: stop

    if n == 1 and white_in_front? and include? do
      stop
    else
      # to the end of the blank lines after it
      stop = if include? or do_white?, do: white_end(text, stop, last), else: stop
      more_paragraphs(text, stop, n - 1, include?, white_in_front?, last)
    end
  end

  defp para_end(text, l, last) do
    if l < last and not white_line?(text, l + 1) and not start_ps?(text, l + 1),
      do: para_end(text, l + 1, last),
      else: l
  end

  defp white_end(text, l, last) do
    if l < last and white_line?(text, l + 1), do: white_end(text, l + 1, last), else: l
  end

  # A selection of more than one line grows by `count` paragraphs at the
  # cursor's end, away from the anchor.
  defp extend_paragraphs(text, l, anchor_line, count, include?) do
    dir = if l < anchor_line, do: -1, else: 1
    edge = if dir == -1, do: 0, else: Text.last_line(text)
    # Running out of lines part of the way takes what there was, and has
    # failed all the same. With no line to take at all the cursor goes to
    # its line's first column.
    case extend_paragraph(text, l, dir, edge, count, include?) do
      {^l, _} -> {:fail, {l, 0}}
      {to, true} -> {:fail, {to, 0}}
      {to, false} -> {:ok, %{start: nil, cursor: {to, 0}, kind: :linewise, type: :keep}}
    end
  end

  # (the line it got to, and whether the text ended before the count did)
  defp extend_paragraph(_text, l, _dir, _edge, 0, _include?), do: {l, false}
  defp extend_paragraph(_text, l, _dir, edge, _n, _include?) when l == edge, do: {l, true}

  defp extend_paragraph(text, l, dir, edge, n, include?) do
    l = extend_step(text, l, dir, edge, include?, nil, 0)
    extend_paragraph(text, l, dir, edge, n - 1, include?)
  end

  # One paragraph, or with `include?` a paragraph and the blank lines
  # belonging to it: up to two runs of lines of one kind.
  defp extend_step(_text, l, _dir, _edge, _include?, _prev_white?, 2), do: l

  defp extend_step(text, l, dir, edge, include?, prev_white?, t) do
    next = l + dir
    white? = white_line?(text, next)

    if prev_white? == white? do
      l
    else
      l = run_end(text, next, dir, edge, white?)

      if not include? or l == edge,
        do: l,
        else: extend_step(text, l, dir, edge, include?, white?, t + 1)
    end
  end

  defp run_end(_text, l, _dir, edge, _white?) when l == edge, do: l

  defp run_end(text, l, dir, edge, white?) do
    boundary? =
      white? != white_line?(text, l + dir) or
        (not white? and start_ps?(text, l + if(dir > 0, do: 1, else: 0)))

    if boundary?, do: l, else: run_end(text, l + dir, dir, edge, white?)
  end

  defp white_line?(text, l), do: String.trim(Text.line!(text, l), " ") |> blank?()

  defp blank?(line), do: String.replace(line, ["\t", " "], "") == ""

  defp start_ps?(text, l), do: Motion.macro_line?(text, l)
end
