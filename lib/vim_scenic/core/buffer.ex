defmodule VimScenic.Core.Buffer do
  @moduledoc """
  The editable state of one document, and the reducer that changes it.

  A buffer holds the text, its undo history, and one `View` for every pane
  showing it. Cursors belong to views, so the same document in two panes has
  two independent cursors, and an edit made through one view carries the
  other views' cursors along with the text they sit on.

  `apply/3` takes a command tagged with the view it came from and returns the
  new buffer and a receipt. Commands are semantic (`{:operate, :delete,
  {:motion, :word_fwd}, 3}`), never keys: the buffer resolves motions against
  its own text. A command either applies completely or leaves the buffer
  untouched and says why in `receipt.error`.

  This module is pure. `VimScenic.Runtime.Document` hosts one in a process.
  """

  alias VimScenic.Core.{Edit, Motion, Pattern, Text, TextObject}

  defmodule View do
    @moduledoc """
    One pane's place in a buffer: cursor, selection and scroll position.

    `fill` is for views that show filler rows (the differ): a map from a line
    to the number of blank rows drawn before it. `lead` is how many of the
    top line's fillers are on screen, which lets a view be scrolled to a row
    in the middle of a filler block so two panes stay aligned row for row.
    """
    defstruct cursor: {0, 0},
              want: 0,
              visual: nil,
              insert: false,
              top: 0,
              left: 0,
              rows: 24,
              cols: 80,
              marks: %{},
              fill: %{},
              lead: 0

    @type t :: %__MODULE__{}
  end

  defstruct text: %Text{},
            eol: "\n",
            final_newline: true,
            blank: true,
            revision: 0,
            undo: [],
            redo: [],
            group: nil,
            next_id: 1,
            saved_id: 0,
            views: %{},
            read_only: false,
            pattern: nil,
            opts: %{tab_width: 4, expand_tab: true, shift_width: 2, auto_indent: true, scrolloff: 2}

  @type t :: %__MODULE__{}
  @type receipt :: %{
          error: String.t() | nil,
          message: String.t() | nil,
          register: %{text: String.t(), linewise: boolean} | nil,
          search: %{source: String.t(), dir: :forward | :backward} | nil
        }

  @undo_limit 2_000

  # ── construction ────────────────────────────────────────────────────────

  @spec new(Text.t(), keyword) :: t
  def new(text \\ %Text{}, opts \\ []) do
    %__MODULE__{
      text: text,
      eol: Keyword.get(opts, :eol, "\n"),
      final_newline: Keyword.get(opts, :final_newline, true),
      blank: Keyword.get(opts, :blank, true),
      read_only: Keyword.get(opts, :read_only, false)
    }
  end

  @spec from_string(binary, keyword) :: t
  def from_string(binary, opts \\ []) do
    {text, format} = Text.from_string(binary)
    new(text, Keyword.merge(Map.to_list(format), opts))
  end

  @spec contents(t) :: binary
  def contents(%__MODULE__{} = buf) do
    buf.text
    |> Text.to_iodata(Map.take(buf, [:eol, :final_newline, :blank]))
    |> IO.iodata_to_binary()
  end

  @doc "Attach a view. A new view starts where `from` is, or at the top."
  @spec attach(t, term, keyword) :: t
  def attach(%__MODULE__{} = buf, id, opts \\ []) do
    base =
      case buf.views[opts[:from]] do
        %View{} = v -> %View{cursor: v.cursor, want: v.want, top: v.top, left: v.left}
        nil -> %View{}
      end

    view = %{
      base
      | rows: Keyword.get(opts, :rows, base.rows),
        cols: Keyword.get(opts, :cols, base.cols)
    }

    cursor = Text.clamp(buf.text, Keyword.get(opts, :cursor, view.cursor), false)
    view = %{view | cursor: cursor, want: if(opts[:cursor], do: elem(cursor, 1), else: view.want)}
    reveal(%{buf | views: Map.put(buf.views, id, view)}, id)
  end

  @spec detach(t, term) :: t
  def detach(%__MODULE__{} = buf, id) do
    buf = if buf.group && buf.group.view == id, do: close_group(buf), else: buf
    %{buf | views: Map.delete(buf.views, id)}
  end

  @spec resize(t, term, pos_integer, pos_integer) :: t
  def resize(%__MODULE__{} = buf, id, rows, cols) do
    case buf.views[id] do
      nil -> buf
      v -> reveal(put_view(buf, id, %{v | rows: max(rows, 1), cols: max(cols, 1)}), id)
    end
  end

  @doc "Whether the text differs from what was last saved."
  @spec dirty?(t) :: boolean
  def dirty?(%__MODULE__{} = buf) do
    top_id(buf) != buf.saved_id or (buf.group != nil and buf.group.edits != [])
  end

  @spec mark_saved(t) :: t
  def mark_saved(%__MODULE__{} = buf) do
    buf = close_group(buf)
    %{buf | saved_id: top_id(buf)}
  end

  defp top_id(%{undo: []}), do: 0
  defp top_id(%{undo: [%{id: id} | _]}), do: id

  @doc """
  Replace the whole text, as a reload from disk or a list refresh does.
  History is dropped, and every cursor is clamped onto the new text.
  """
  @spec reset(t, Text.t(), keyword) :: t
  def reset(%__MODULE__{} = buf, %Text{} = text, opts \\ []) do
    views =
      Map.new(buf.views, fn {id, v} ->
        cursor = Text.clamp(text, Map.get(opts[:cursors] || %{}, id, v.cursor), false)

        {id,
         %{v | cursor: cursor, visual: nil, insert: false, top: min(v.top, Text.last_line(text))}}
      end)

    buf = %{
      buf
      | text: text,
        views: views,
        undo: [],
        redo: [],
        group: nil,
        saved_id: 0,
        revision: buf.revision + 1,
        eol: Keyword.get(opts, :eol, buf.eol),
        final_newline: Keyword.get(opts, :final_newline, buf.final_newline),
        blank: Keyword.get(opts, :blank, buf.blank)
    }

    Enum.reduce(Map.keys(views), buf, &reveal(&2, &1))
  end

  # ── the reducer ─────────────────────────────────────────────────────────

  @insert_cmds [:insert_end, :insert_backspace, :insert_delete, :insert_delete_word] ++
                 [:insert_delete_line, :insert_tab]

  @spec apply(t, term, term) :: {t, receipt}
  def apply(%__MODULE__{} = buf, id, cmd) do
    if is_map_key(buf.views, id) do
      buf = if insert_cmd?(cmd), do: buf, else: close_session(buf)
      before = buf
      had_group? = buf.group != nil

      try do
        top = buf.views[id].top
        {buf, receipt} = run(buf, id, buf.views[id], cmd)

        buf =
          if not had_group? and buf.group != nil and not buf.group.session,
            do: close_group(buf),
            else: buf

        buf = if scroll_cmd?(cmd), do: buf, else: reveal(buf, id)
        {drop_lead(buf, id, top, cmd), receipt}
      catch
        {:buffer_error, message} -> {before, receipt(error: message)}
      end
    else
      {buf, receipt(error: "no such view")}
    end
  end

  # A view that scrolled by itself starts at the top of a line again.
  defp drop_lead(buf, _id, _top, {:scroll_to_row, _}), do: buf

  defp drop_lead(buf, id, top, _cmd) do
    case buf.views[id] do
      %{top: ^top} -> buf
      %{lead: 0} -> buf
      view -> put_view(buf, id, %{view | lead: 0})
    end
  end

  defp insert_cmd?(cmd) when cmd in @insert_cmds, do: true
  defp insert_cmd?({:insert_text, _}), do: true
  defp insert_cmd?({:insert_move, _}), do: true
  defp insert_cmd?({:insert_goto, _}), do: true
  defp insert_cmd?(_), do: false

  defp scroll_cmd?({:scroll, _, _}), do: true
  defp scroll_cmd?({:goto, _, :center}), do: true
  defp scroll_cmd?({:scroll_to, _}), do: true
  defp scroll_cmd?({:scroll_to_row, _}), do: true
  defp scroll_cmd?({:scroll_cursor, _}), do: true
  defp scroll_cmd?(_), do: false

  defp receipt(fields \\ []) do
    Map.merge(%{error: nil, message: nil, register: nil, search: nil, visual: nil}, Map.new(fields))
  end

  defp fail(message), do: throw({:buffer_error, message})

  # ── movement ────────────────────────────────────────────────────────────

  defp run(buf, id, v, {:move, motion, count}) do
    {motion, buf, search} = prepare_motion(buf, v, motion)
    ctx = %{want: v.want, top: v.top, rows: v.rows, past_end: v.insert}

    case Motion.resolve(buf.text, v.cursor, motion, count, ctx) do
      {:ok, %{pos: pos, want: want}} ->
        {set_cursor(buf, id, pos, want), receipt(search: search)}

      :error ->
        fail(motion_error(motion))
    end
  end

  defp run(buf, id, _v, {:goto, pos}), do: {set_cursor(buf, id, pos), receipt()}

  # A click while inserting: the caret moves and the insert goes on, as it
  # does for the arrow keys. The caret may sit after the last character.
  defp run(buf, id, _v, {:insert_goto, pos}), do: {set_cursor(buf, id, pos), receipt()}

  # `:42`, `:$`, `:.+3`
  defp run(buf, id, v, {:goto_line, addr}) do
    last = Text.last_line(buf.text)
    line = addr |> address(v, elem(v.cursor, 0), last) |> max(0) |> min(last)
    {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), receipt()}
  end

  defp run(buf, id, v, {:goto, pos, :center}) do
    buf = set_cursor(buf, id, pos)
    {l, _} = buf.views[id].cursor
    visible? = l >= v.top and l < v.top + v.rows

    view = buf.views[id]
    view = if visible?, do: view, else: %{view | top: max(l - div(v.rows, 2), 0)}
    {put_view(buf, id, %{view | left: reveal_column(view)}), receipt()}
  end

  # ── scrolling ───────────────────────────────────────────────────────────

  defp run(buf, id, v, {:scroll, :lines, n}) do
    top = (v.top + n) |> max(0) |> min(Text.last_line(buf.text))
    {keep_cursor_in_view(buf, id, %{v | top: top}), receipt()}
  end

  defp run(buf, id, v, {:scroll, unit, dir}) when unit in [:half, :page] do
    amount = if unit == :half, do: max(div(v.rows, 2), 1), else: max(v.rows - 2, 1)
    last = Text.last_line(buf.text)
    {l, _} = v.cursor
    target = (l + dir * amount) |> max(0) |> min(last)

    if target == l do
      fail("")
    else
      top = (v.top + dir * amount) |> max(0) |> min(last)
      v = %{v | top: top, cursor: {target, Motion.want_col(buf.text, target, v.want)}}
      {keep_cursor_in_view(buf, id, v), receipt()}
    end
  end

  defp run(buf, id, v, {:scroll_to, top}) do
    top = top |> max(0) |> min(Text.last_line(buf.text))
    {keep_cursor_in_view(buf, id, %{v | top: top}), receipt()}
  end

  # Scroll so that display row `row` (lines and fillers both counted) is the
  # first on screen. This is how the other pane of a diff follows.
  defp run(buf, id, v, {:scroll_to_row, row}) do
    last = Text.last_line(buf.text)
    top = Enum.find(0..last//1, last, fn line -> display_row(v, line) >= row end)
    lead = min(max(display_row(v, top) - row, 0), Map.get(v.fill, top, 0))
    {keep_cursor_in_view(buf, id, %{v | top: top, lead: lead}), receipt()}
  end

  defp run(buf, id, v, {:scroll_cursor, where}) do
    {l, _} = v.cursor

    top =
      case where do
        :top -> l
        :center -> l - div(v.rows, 2)
        :bottom -> l - v.rows + 1
      end

    {put_view(buf, id, %{v | top: max(top, 0)}), receipt()}
  end

  # ── operators ───────────────────────────────────────────────────────────

  defp run(buf, id, v, {:operate, op, target, count}) do
    {target, buf, _search} = prepare_target(buf, v, op, target)

    case target_span(buf, v, op, target, count) do
      {:ok, span} -> operate(buf, id, v, op, target, span, count)
      :error -> fail("")
    end
  end

  defp run(buf, id, v, {:paste, where, register, count}),
    do: paste(buf, id, v, where, register, count)

  defp run(buf, id, v, {:replace_char, char, count}) do
    n = count || 1
    {l, c} = v.cursor
    if c + n > Text.line_len(buf.text, l), do: fail("")

    buf = edit(buf, id, Edit.new({l, c}, {l, c + n}, String.duplicate(char, n)))
    {set_cursor(buf, id, {l, c + n - 1}), receipt()}
  end

  defp run(buf, id, v, {:toggle_case, count}) do
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)
    if len == 0, do: fail("")
    stop = min(c + (count || 1), len)
    swapped = buf.text |> Text.range({l, c}, {l, stop}) |> swap_case()

    buf = edit(buf, id, Edit.new({l, c}, {l, stop}, swapped))
    {set_cursor(buf, id, {l, min(stop, len - 1)}), receipt()}
  end

  defp run(buf, id, v, {:join, count}) do
    {first, times} =
      case v.visual do
        %{anchor: {al, _}} ->
          {cl, _} = v.cursor
          {min(al, cl), max(abs(al - cl), 1)}

        nil ->
          {elem(v.cursor, 0), max((count || 2) - 1, 1)}
      end

    if first >= Text.last_line(buf.text), do: fail("")

    {buf, col} =
      Enum.reduce(1..times, {buf, 0}, fn _, {b, col} ->
        if first >= Text.last_line(b.text), do: {b, col}, else: join_next(b, id, first)
      end)

    {buf |> end_visual(id) |> set_cursor(id, {first, col}), receipt()}
  end

  # ── undo ────────────────────────────────────────────────────────────────

  defp run(buf, id, _v, {:undo, count}) do
    if buf.undo == [], do: fail("Already at oldest change")

    buf =
      Enum.reduce(1..(count || 1), buf, fn _, b ->
        case b.undo do
          [] ->
            b

          [entry | rest] ->
            b =
              entry.edits
              |> Enum.reverse()
              |> Enum.reduce(b, fn {_fwd, inv}, acc -> raw_edit(acc, inv) end)

            set_cursor(%{b | undo: rest, redo: [entry | b.redo]}, id, entry.before)
        end
      end)

    {buf, receipt()}
  end

  defp run(buf, id, _v, {:redo, count}) do
    if buf.redo == [], do: fail("Already at newest change")

    buf =
      Enum.reduce(1..(count || 1), buf, fn _, b ->
        case b.redo do
          [] ->
            b

          [entry | rest] ->
            b = Enum.reduce(entry.edits, b, fn {fwd, _inv}, acc -> raw_edit(acc, fwd) end)
            [{first, _} | _] = entry.edits
            set_cursor(%{b | redo: rest, undo: [entry | b.undo]}, id, first.from)
        end
      end)

    {buf, receipt()}
  end

  # ── insert sessions ─────────────────────────────────────────────────────

  defp run(buf, id, v, {:insert_begin, where}) do
    buf = begin_session(buf, id)
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)

    buf =
      case where do
        :before ->
          set_cursor(buf, id, {l, c})

        :after ->
          set_cursor(buf, id, {l, min(c + 1, len)})

        :line_start ->
          set_cursor(buf, id, {l, String.length(Motion.leading_ws(Text.line!(buf.text, l)))})

        :line_end ->
          set_cursor(buf, id, {l, len})

        :open_below ->
          indent = if buf.opts.auto_indent, do: indent_of(buf, l), else: ""

          buf
          |> edit(id, Edit.insert({l, len}, "\n" <> indent))
          |> set_cursor(id, {l + 1, String.length(indent)})

        :open_above ->
          indent = if buf.opts.auto_indent, do: indent_of(buf, l), else: ""

          buf
          |> edit(id, Edit.insert({l, 0}, indent <> "\n"))
          |> set_cursor(id, {l, String.length(indent)})
      end

    {end_visual(buf, id), receipt()}
  end

  defp run(buf, id, v, {:insert_text, text}) do
    {l, c} = v.cursor

    text =
      if text == "\n" and buf.opts.auto_indent do
        indent = buf |> indent_of(l) |> String.slice(0, c)
        "\n" <> indent
      else
        text
      end

    buf = edit(buf, id, Edit.insert({l, c}, text))
    {set_cursor(buf, id, Edit.end_of({l, c}, text)), receipt()}
  end

  defp run(buf, id, v, :insert_tab) do
    {_, c} = v.cursor
    sw = buf.opts.shift_width
    text = if buf.opts.expand_tab, do: String.duplicate(" ", sw - rem(c, sw)), else: "\t"
    run(buf, id, v, {:insert_text, text})
  end

  defp run(buf, id, v, :insert_backspace) do
    {l, c} = v.cursor

    cond do
      c > 0 ->
        before = buf.text |> Text.line!(l) |> String.slice(0, c)
        sw = buf.opts.shift_width

        del =
          if buf.opts.expand_tab and String.trim(before, " ") == "" and c >= sw do
            if rem(c, sw) == 0, do: sw, else: rem(c, sw)
          else
            1
          end

        buf = edit(buf, id, Edit.delete({l, c - del}, {l, c}))
        {set_cursor(buf, id, {l, c - del}), receipt()}

      l > 0 ->
        prev = Text.line_len(buf.text, l - 1)
        buf = edit(buf, id, Edit.delete({l - 1, prev}, {l, 0}))
        {set_cursor(buf, id, {l - 1, prev}), receipt()}

      true ->
        {buf, receipt()}
    end
  end

  defp run(buf, id, v, :insert_delete) do
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)

    cond do
      c < len -> {edit(buf, id, Edit.delete({l, c}, {l, c + 1})), receipt()}
      l < Text.last_line(buf.text) -> {edit(buf, id, Edit.delete({l, len}, {l + 1, 0})), receipt()}
      true -> {buf, receipt()}
    end
  end

  defp run(buf, id, v, :insert_delete_word) do
    {l, c} = v.cursor

    if c == 0 do
      run(buf, id, v, :insert_backspace)
    else
      {:ok, %{pos: {tl, tc}}} = Motion.resolve(buf.text, v.cursor, :word_back, 1, %{})
      from = if tl < l, do: {l, 0}, else: {l, tc}
      buf = edit(buf, id, Edit.delete(from, {l, c}))
      {set_cursor(buf, id, from), receipt()}
    end
  end

  defp run(buf, id, v, :insert_delete_line) do
    {l, c} = v.cursor
    indent = String.length(Motion.leading_ws(Text.line!(buf.text, l)))
    from = if c > indent, do: {l, indent}, else: {l, 0}

    if from == {l, c} do
      {buf, receipt()}
    else
      buf = edit(buf, id, Edit.delete(from, {l, c}))
      {set_cursor(buf, id, from), receipt()}
    end
  end

  # End while inserting, like `$`, means the end of whatever line the cursor
  # goes to next: Up and Down after it land at line ends.
  defp run(buf, id, v, {:insert_move, :line_end}) do
    {l, _} = v.cursor
    {set_cursor(buf, id, {l, Text.line_len(buf.text, l)}, :eol), receipt()}
  end

  defp run(buf, id, v, {:insert_move, motion}) do
    ctx = %{want: v.want, top: v.top, rows: v.rows, past_end: true}

    case Motion.resolve(buf.text, v.cursor, motion, 1, ctx) do
      {:ok, %{pos: pos, want: want}} -> {set_cursor(buf, id, pos, want), receipt()}
      :error -> {buf, receipt()}
    end
  end

  defp run(buf, id, v, :insert_end) do
    {l, c} = v.cursor
    buf = put_view(buf, id, %{v | insert: false})
    buf = set_cursor(buf, id, {l, max(c - 1, 0)})
    {close_group(buf), receipt()}
  end

  # ── visual mode ─────────────────────────────────────────────────────────

  defp run(buf, id, v, {:visual_begin, type}) do
    {put_view(buf, id, %{v | visual: %{type: type, anchor: v.cursor}}), receipt()}
  end

  defp run(buf, id, v, {:visual_type, type}) do
    visual = if v.visual, do: %{v.visual | type: type}, else: %{type: type, anchor: v.cursor}
    {put_view(buf, id, %{v | visual: visual}), receipt()}
  end

  defp run(buf, id, _v, :visual_end), do: {end_visual(buf, id), receipt()}

  defp run(buf, id, v, :visual_swap) do
    case v.visual do
      nil ->
        {buf, receipt()}

      vis ->
        {set_cursor(put_view(buf, id, %{v | visual: %{vis | anchor: v.cursor}}), id, vis.anchor),
         receipt()}
    end
  end

  defp run(buf, id, v, :visual_reselect) do
    case v.marks do
      %{"<" => from, ">" => to, :type => type} ->
        buf =
          put_view(buf, id, %{v | visual: %{type: type, anchor: Text.clamp(buf.text, from, false)}})

        # the interpreter is told which kind of selection it is now in
        {set_cursor(buf, id, to), receipt(visual: type)}

      _ ->
        fail("")
    end
  end

  defp run(buf, id, v, {:visual_object, object}) do
    case TextObject.resolve(buf.text, v.cursor, object) do
      {:ok, {from, {tl, tc}, :char}} ->
        buf = put_view(buf, id, %{v | visual: %{type: :char, anchor: from}})
        {set_cursor(buf, id, {tl, max(tc - 1, 0)}), receipt()}

      {:ok, {{fl, _}, {tl, _}, :line}} ->
        buf = put_view(buf, id, %{v | visual: %{type: :line, anchor: {fl, 0}}})
        {set_cursor(buf, id, {tl, 0}), receipt()}

      :error ->
        fail("")
    end
  end

  # ── search and substitute ───────────────────────────────────────────────

  defp run(buf, _id, _v, {:set_pattern, nil}), do: {%{buf | pattern: nil}, receipt()}

  defp run(buf, _id, _v, {:set_pattern, source}) do
    case Pattern.compile(source) do
      {:ok, regex} -> {%{buf | pattern: regex}, receipt()}
      {:error, _} -> {buf, receipt()}
    end
  end

  defp run(buf, id, v, {:substitute, range, source, replacement, flags}) do
    case_opt = if "i" in flags, do: :insensitive, else: :smart

    regex =
      case Pattern.compile(source, case: case_opt) do
        {:ok, regex} -> regex
        {:error, message} -> fail(message)
      end

    {l1, l2} = line_range(buf, v, range)
    global? = "g" in flags
    lines = Text.slice(buf.text, l1, l2 - l1 + 1)
    replacement = Pattern.replacement(replacement)

    {new_lines, hits, changed} =
      lines
      |> Enum.with_index(l1)
      |> Enum.reduce({[], 0, []}, fn {line, l}, {acc, hits, changed} ->
        found = length(Motion.matches(regex, line))
        found = if global?, do: found, else: min(found, 1)

        if found == 0 do
          {[line | acc], hits, changed}
        else
          {[Regex.replace(regex, line, replacement, global: global?) | acc], hits + found,
           [l | changed]}
        end
      end)

    if hits == 0, do: fail("Pattern not found: #{source}")

    new_lines = Enum.reverse(new_lines)
    last_changed = hd(changed)
    first_changed = List.last(changed)

    segment =
      new_lines
      |> Enum.slice(first_changed - l1, last_changed - first_changed + 1)
      |> Enum.join("\n")

    from = {first_changed, 0}
    to = {last_changed, Text.line_len(buf.text, last_changed)}

    buf = buf |> edit(id, Edit.new(from, to, segment)) |> end_visual(id)
    buf = set_cursor(buf, id, {last_changed, Motion.first_nonblank(buf.text, last_changed)})
    lines_word = if length(changed) == 1, do: "line", else: "lines"
    hits_word = if hits == 1, do: "substitution", else: "substitutions"

    {%{buf | pattern: regex},
     receipt(message: "#{hits} #{hits_word} on #{length(changed)} #{lines_word}")}
  end

  # Edits from outside the grammar (project replace). They must not overlap
  # and are applied last first, so earlier positions stay valid.
  defp run(buf, id, _v, {:apply_edits, edits}) do
    buf =
      edits
      |> Enum.sort_by(& &1.from, :desc)
      |> Enum.reduce(buf, fn e, b -> edit(b, id, e, map_self: true) end)

    {buf, receipt()}
  end

  defp run(_buf, _id, _v, cmd), do: fail("unknown command: #{inspect(cmd)}")

  # ── operator spans ──────────────────────────────────────────────────────

  # `*`, `#` and searches by source become a motion over a compiled pattern.
  defp prepare_motion(buf, v, {:search_word, dir}) do
    case TextObject.resolve(buf.text, v.cursor, {:inner, "w"}) do
      {:ok, {from, to, :char}} ->
        word = Text.range(buf.text, from, to)
        if String.trim(word) == "", do: fail("No word under cursor")
        source = Pattern.word(word)
        {:ok, regex} = Pattern.compile(source, case: :sensitive)
        {{:search, regex, dir}, %{buf | pattern: regex}, %{source: source, dir: dir}}

      :error ->
        fail("No word under cursor")
    end
  end

  # A search by source comes from `/`, `?`, `n` or `N`. It does not say what
  # the last search is: `/` and `?` have said so already, and `N` searching
  # the other way must not turn the search around for the next `N`.
  defp prepare_motion(buf, _v, {:search, source, dir}) when is_binary(source) do
    case Pattern.compile(source) do
      {:ok, regex} -> {{:search, regex, dir}, %{buf | pattern: regex}, nil}
      {:error, message} -> fail(message)
    end
  end

  defp prepare_motion(buf, _v, motion), do: {motion, buf, nil}

  defp prepare_target(buf, v, op, {:motion, motion}) do
    {motion, buf, search} = prepare_motion(buf, v, motion)
    {{:motion, change_motion(buf, v, op, motion)}, buf, search}
  end

  defp prepare_target(buf, _v, _op, target), do: {target, buf, nil}

  # `cw` on a word behaves like `ce`.
  defp change_motion(buf, v, :change, motion) when motion in [:word_fwd, :WORD_fwd] do
    {l, c} = v.cursor
    on = buf.text |> Text.line!(l) |> String.at(c)

    cond do
      on == nil or on in [" ", "\t"] -> motion
      motion == :word_fwd -> :word_end_here
      true -> :WORD_end_here
    end
  end

  defp change_motion(_buf, _v, _op, motion), do: motion

  defp motion_error({:search, %Regex{source: source}, _}), do: "Pattern not found: #{source}"
  defp motion_error(_), do: ""

  defp target_span(buf, v, _op, {:motion, motion}, count) do
    ctx = %{want: v.want, top: v.top, rows: v.rows, operator: true}

    case Motion.resolve(buf.text, v.cursor, motion, count, ctx) do
      {:ok, %{pos: pos, kind: kind}} -> {:ok, span(buf.text, v.cursor, pos, kind)}
      :error -> :error
    end
  end

  defp target_span(buf, v, _op, {:object, object}, _count) do
    case TextObject.resolve(buf.text, v.cursor, object) do
      {:ok, {from, to, :char}} -> {:ok, {:char, from, to}}
      {:ok, {{l1, _}, {l2, _}, :line}} -> {:ok, {:line, l1, l2}}
      :error -> :error
    end
  end

  defp target_span(buf, v, _op, :line, count) do
    {l, _} = v.cursor
    {:ok, {:line, l, min(l + (count || 1) - 1, Text.last_line(buf.text))}}
  end

  defp target_span(_buf, %{visual: nil}, _op, :selection, _count), do: :error

  defp target_span(buf, v, _op, :selection, _count) do
    {from, to} = sort(v.visual.anchor, v.cursor)

    case v.visual.type do
      :line -> {:ok, {:line, elem(from, 0), elem(to, 0)}}
      :char -> {:ok, {:char, from, after_pos(buf.text, to)}}
    end
  end

  defp target_span(buf, v, _op, :selection_lines, _count) do
    {from, to} = sort((v.visual && v.visual.anchor) || v.cursor, v.cursor)
    _ = buf
    {:ok, {:line, elem(from, 0), elem(to, 0)}}
  end

  defp span(_text, a, b, :linewise) do
    {{l1, _}, {l2, _}} = sort(a, b)
    {:line, l1, l2}
  end

  defp span(text, a, b, :inclusive) do
    {from, to} = sort(a, b)
    {:char, from, after_pos(text, to)}
  end

  # An exclusive motion that ends at the start of a later line stops at the
  # end of the line before, and takes whole lines when it also started at or
  # before the first non-blank.
  defp span(text, a, b, :exclusive) do
    {{fl, fc} = from, {tl, tc} = to} = sort(a, b)

    cond do
      tc == 0 and tl > fl and fc <= String.length(Motion.leading_ws(Text.line!(text, fl))) ->
        {:line, fl, tl - 1}

      tc == 0 and tl > fl ->
        {:char, from, {tl - 1, Text.line_len(text, tl - 1)}}

      true ->
        {:char, from, to}
    end
  end

  defp sort(a, b) when a <= b, do: {a, b}
  defp sort(a, b), do: {b, a}

  defp after_pos(text, {l, c}), do: {l, min(c + 1, Text.line_len(text, l))}

  # ── operators ───────────────────────────────────────────────────────────

  defp operate(buf, id, _v, :delete, _target, {:char, from, to}, _count) do
    if from == to, do: fail("")
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    buf = buf |> edit(id, Edit.delete(from, to)) |> end_visual(id) |> set_cursor(id, from)
    {buf, receipt(register: register)}
  end

  defp operate(buf, id, _v, :delete, _target, {:line, l1, l2}, _count) do
    register = line_register(buf.text, l1, l2)
    buf = buf |> edit(id, delete_lines(buf.text, l1, l2)) |> end_visual(id)
    l = min(l1, Text.last_line(buf.text))
    {set_cursor(buf, id, {l, Motion.first_nonblank(buf.text, l)}), receipt(register: register)}
  end

  defp operate(buf, id, _v, :yank, _target, {:char, from, to}, _count) do
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    {buf |> end_visual(id) |> set_cursor(id, from), receipt(register: register)}
  end

  defp operate(buf, id, v, :yank, target, {:line, l1, l2}, _count) do
    register = line_register(buf.text, l1, l2)
    {_, c} = v.cursor
    buf = end_visual(buf, id)
    buf = if target == :line, do: buf, else: set_cursor(buf, id, {l1, c})
    count = l2 - l1 + 1
    message = if count > 2, do: "#{count} lines yanked"
    {buf, receipt(register: register, message: message)}
  end

  defp operate(buf, id, _v, :change, _target, {:char, from, to}, _count) do
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    buf = begin_session(buf, id)
    buf = if from == to, do: buf, else: edit(buf, id, Edit.delete(from, to))
    {buf |> end_visual(id) |> set_cursor(id, from), receipt(register: register)}
  end

  defp operate(buf, id, _v, :change, _target, {:line, l1, l2}, _count) do
    register = line_register(buf.text, l1, l2)
    indent = if buf.opts.auto_indent, do: indent_of(buf, l1), else: ""
    buf = begin_session(buf, id)
    buf = edit(buf, id, Edit.new({l1, 0}, {l2, Text.line_len(buf.text, l2)}, indent))

    {buf |> end_visual(id) |> set_cursor(id, {l1, String.length(indent)}),
     receipt(register: register)}
  end

  defp operate(buf, id, _v, op, target, span, count) when op in [:indent, :outdent] do
    {l1, l2} = span_lines(span)
    sw = buf.opts.shift_width
    # In visual mode the count is how far to shift; `3>>` shifts three lines once.
    steps = if target == :selection, do: count || 1, else: 1
    by = if op == :indent, do: sw * steps, else: -sw * steps

    lines =
      buf.text
      |> Text.slice(l1, l2 - l1 + 1)
      |> Enum.map(fn
        "" -> ""
        line -> shift_indent(line, by, buf.opts)
      end)

    buf = replace_block(buf, id, l1, l2, lines) |> end_visual(id)
    {set_cursor(buf, id, {l1, Motion.first_nonblank(buf.text, l1)}), receipt()}
  end

  defp operate(buf, id, _v, op, _target, span, _count) when op in [:upper, :lower, :swap_case] do
    fun =
      case op do
        :upper -> &String.upcase/1
        :lower -> &String.downcase/1
        :swap_case -> &swap_case/1
      end

    case span do
      {:char, from, to} ->
        text = fun.(Text.range(buf.text, from, to))

        {buf |> edit(id, Edit.new(from, to, text)) |> end_visual(id) |> set_cursor(id, from),
         receipt()}

      {:line, l1, l2} ->
        lines = buf.text |> Text.slice(l1, l2 - l1 + 1) |> Enum.map(fun)
        buf = replace_block(buf, id, l1, l2, lines) |> end_visual(id)
        {set_cursor(buf, id, {l1, Motion.first_nonblank(buf.text, l1)}), receipt()}
    end
  end

  defp operate(_buf, _id, _v, op, _target, _span, _count), do: fail("unknown operator #{op}")

  defp span_lines({:line, l1, l2}), do: {l1, l2}

  defp span_lines({:char, {l1, _}, {l2, c2}}),
    do: {l1, if(c2 == 0 and l2 > l1, do: l2 - 1, else: l2)}

  defp replace_block(buf, id, l1, l2, lines) do
    old = Text.slice(buf.text, l1, l2 - l1 + 1)

    if old == lines do
      buf
    else
      edit(buf, id, Edit.new({l1, 0}, {l2, Text.line_len(buf.text, l2)}, Enum.join(lines, "\n")))
    end
  end

  # Move a line's indentation `by` columns, to the left when negative. The
  # indent is measured in columns, a tab reaching to its next stop, and is
  # written back as spaces, or as tabs then spaces under `noexpandtab`.
  defp shift_indent(line, by, opts) do
    ws = Motion.leading_ws(line)
    rest = binary_part(line, byte_size(ws), byte_size(line) - byte_size(ws))
    tab = max(opts.tab_width, 1)

    width =
      ws
      |> String.graphemes()
      |> Enum.reduce(0, fn
        "\t", col -> col + tab - rem(col, tab)
        _, col -> col + 1
      end)

    width = max(width + by, 0)

    indent =
      if opts.expand_tab,
        do: String.duplicate(" ", width),
        else: String.duplicate("\t", div(width, tab)) <> String.duplicate(" ", rem(width, tab))

    indent <> rest
  end

  defp swap_case(text) do
    text
    |> String.graphemes()
    |> Enum.map_join(fn g ->
      up = String.upcase(g)
      if g == up, do: String.downcase(g), else: up
    end)
  end

  defp line_register(text, l1, l2) do
    %{text: text |> Text.slice(l1, l2 - l1 + 1) |> Enum.join("\n"), linewise: true}
  end

  defp delete_lines(text, l1, l2) do
    last = Text.last_line(text)

    cond do
      l2 < last -> Edit.delete({l1, 0}, {l2 + 1, 0})
      l1 > 0 -> Edit.delete({l1 - 1, Text.line_len(text, l1 - 1)}, {l2, Text.line_len(text, l2)})
      true -> Edit.delete({0, 0}, {l2, Text.line_len(text, l2)})
    end
  end

  # ── paste ───────────────────────────────────────────────────────────────

  defp paste(_buf, _id, _v, _where, nil, _count), do: fail("Nothing in register")

  defp paste(buf, id, %{visual: %{}} = v, _where, register, count) do
    {:ok, span} = target_span(buf, v, :delete, :selection, nil)
    last_before = Text.last_line(buf.text)
    {buf, %{register: replaced}} = operate(buf, id, v, :delete, :selection, span, nil)
    v = buf.views[id]

    {buf, _} =
      case {span, register.linewise} do
        {{:line, 0, ^last_before}, _} ->
          # every line was selected: the text is all there is now. What is
          # left of the buffer is its one empty line, which the text fills.
          body = register.text |> List.duplicate(count || 1) |> Enum.join("\n")
          buf = edit(buf, id, Edit.insert({0, 0}, body))
          {set_cursor(buf, id, {0, Motion.first_nonblank(buf.text, 0)}), nil}

        {{:line, l1, _}, _} ->
          # the selected lines are gone; put the text where they were
          register = %{register | linewise: true}

          if l1 > Text.last_line(buf.text) do
            paste(buf, id, %{v | cursor: {Text.last_line(buf.text), 0}}, :after, register, count)
          else
            paste(buf, id, %{v | cursor: {l1, 0}}, :before, register, count)
          end

        {{:char, from, _}, true} ->
          buf = edit(buf, id, Edit.insert(from, "\n" <> register.text <> "\n"))
          {set_cursor(buf, id, {elem(from, 0) + 1, 0}), nil}

        {{:char, from, _}, false} ->
          paste(buf, id, %{v | cursor: from}, :before, register, count)
      end

    {buf, receipt(register: replaced)}
  end

  defp paste(buf, id, v, where, %{text: text, linewise: true}, count) do
    body = text |> List.duplicate(count || 1) |> Enum.join("\n")
    {l, _} = v.cursor

    {e, line} =
      case where do
        :after -> {Edit.insert({l, Text.line_len(buf.text, l)}, "\n" <> body), l + 1}
        :before -> {Edit.insert({l, 0}, body <> "\n"), l}
      end

    buf = edit(buf, id, e)
    {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), receipt()}
  end

  defp paste(buf, id, v, where, %{text: text}, count) do
    body = String.duplicate(text, count || 1)
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)
    at = if where == :after, do: {l, min(c + 1, len)}, else: {l, c}
    buf = edit(buf, id, Edit.insert(at, body))
    {sl, sc} = Edit.end_of(at, body)
    cursor = if String.contains?(body, "\n"), do: at, else: {sl, max(sc - 1, 0)}
    {set_cursor(buf, id, cursor), receipt()}
  end

  # ── join ────────────────────────────────────────────────────────────────

  defp join_next(buf, id, l) do
    cur = Text.line!(buf.text, l)
    next = Text.line!(buf.text, l + 1)

    trimmed =
      String.trim_leading(next, " ") |> String.trim_leading("\t") |> String.trim_leading(" ")

    cur_len = String.length(cur)

    sep =
      cond do
        cur == "" or trimmed == "" -> ""
        String.ends_with?(cur, [" ", "\t"]) -> ""
        String.starts_with?(trimmed, ")") -> ""
        true -> " "
      end

    skip = String.length(next) - String.length(trimmed)
    {edit(buf, id, Edit.new({l, cur_len}, {l + 1, skip}, sep)), cur_len}
  end

  # ── ranges for ex commands ──────────────────────────────────────────────

  defp line_range(buf, v, range) do
    last = Text.last_line(buf.text)
    {l, _} = v.cursor

    {a, b} =
      case range do
        nil -> {l, l}
        :current -> {l, l}
        :all -> {0, last}
        :marks -> {address({:mark, "<", 0}, v, l, last), address({:mark, ">", 0}, v, l, last)}
        {a, b} -> {address(a, v, l, last), address(b, v, l, last)}
      end

    a = a |> max(0) |> min(last)
    {a, b |> max(a) |> min(last)}
  end

  defp address(n, _v, _l, _last) when is_integer(n), do: n
  defp address({:abs, n}, _v, _l, _last), do: n
  defp address({:cur, off}, _v, l, _last), do: l + off
  defp address({:last, off}, _v, _l, last), do: last + off

  defp address({:mark, name, off}, v, l, _last) do
    case v.marks[name] do
      {line, _} -> line + off
      nil -> l
    end
  end

  # ── editing primitives ──────────────────────────────────────────────────

  # Apply one edit on behalf of view `id`: record it for undo and carry every
  # other view across it. The acting view's cursor is set by the command.
  defp edit(buf, id, e, opts \\ []) do
    if buf.read_only, do: fail("Buffer is read-only")
    e = %{e | from: Text.clamp(buf.text, e.from), to: Text.clamp(buf.text, e.to)}
    {text, inverse, _stop} = Edit.apply(buf.text, e)

    # An edit that puts back exactly what it took out changed nothing: `dd`
    # on the one empty line of an empty buffer, `cc` on an empty line. It is
    # no undo step, and the buffer has no unsaved change because of it.
    if inverse.text == e.text do
      buf
    else
      v = buf.views[id]
      group = buf.group || %{session: false, view: id, before: v.cursor, edits: []}
      except = if opts[:map_self], do: nil, else: id

      %{
        buf
        | text: text,
          revision: buf.revision + 1,
          group: %{group | edits: [{e, inverse} | group.edits]},
          views: map_views(buf.views, text, e, except, opts[:affinity] || :right)
      }
    end
  end

  # Apply an edit outside any undo group (undo and redo themselves).
  defp raw_edit(buf, e) do
    {text, _inverse, _stop} = Edit.apply(buf.text, e)

    %{
      buf
      | text: text,
        revision: buf.revision + 1,
        views: map_views(buf.views, text, e, nil, :right)
    }
  end

  # A cursor in another pane sits on a character, so it follows that
  # character: text inserted right in front of it pushes it along.
  defp map_views(views, text, e, except, affinity) do
    Map.new(views, fn
      {^except, v} ->
        {except, v}

      {id, v} ->
        cursor = v.cursor |> Edit.map(e, affinity) |> then(&Text.clamp(text, &1, v.insert))

        visual =
          case v.visual do
            nil ->
              nil

            vis ->
              %{
                vis
                | anchor: vis.anchor |> Edit.map(e, affinity) |> then(&Text.clamp(text, &1, false))
              }
          end

        # The first line shown stays the first line shown: text put in above
        # it carries the view along, but text put in exactly at its start
        # comes into view. (The cursor is different: it stays on its character.)
        {top, _} = Edit.map({v.top, 0}, e, :left)
        {id, %{v | cursor: cursor, visual: visual, top: min(top, Text.last_line(text))}}
    end)
  end

  defp begin_session(buf, id) do
    if buf.read_only, do: fail("Buffer is read-only")
    v = buf.views[id]
    group = buf.group || %{session: true, view: id, before: v.cursor, edits: []}
    put_view(%{buf | group: %{group | session: true}}, id, %{v | insert: true})
  end

  # An insert session left open by one command must not swallow the next.
  defp close_session(%{group: %{session: true, view: id}} = buf) do
    buf =
      case buf.views[id] do
        nil -> buf
        v -> put_view(buf, id, %{v | insert: false, cursor: Text.clamp(buf.text, v.cursor, false)})
      end

    close_group(buf)
  end

  defp close_session(buf), do: buf

  defp close_group(%{group: nil} = buf), do: buf
  defp close_group(%{group: %{edits: []}} = buf), do: %{buf | group: nil}

  defp close_group(%{group: group} = buf) do
    cursor_after =
      case buf.views[group.view] do
        nil -> group.before
        v -> v.cursor
      end

    entry = %{
      id: buf.next_id,
      edits: Enum.reverse(group.edits),
      before: group.before,
      after: cursor_after
    }

    %{
      buf
      | group: nil,
        undo: Enum.take([entry | buf.undo], @undo_limit),
        redo: [],
        next_id: buf.next_id + 1
    }
  end

  defp indent_of(buf, l), do: Motion.leading_ws(Text.line!(buf.text, l))

  # ── views ───────────────────────────────────────────────────────────────

  defp put_view(buf, id, view), do: %{buf | views: Map.put(buf.views, id, view)}

  defp set_cursor(buf, id, pos, want \\ nil) do
    v = buf.views[id]
    {l, c} = Text.clamp(buf.text, pos, v.insert)
    put_view(buf, id, %{v | cursor: {l, c}, want: want || c})
  end

  defp end_visual(buf, id) do
    case buf.views[id] do
      %{visual: %{type: type, anchor: anchor}} = v ->
        {from, to} = sort(anchor, v.cursor)
        marks = v.marks |> Map.put("<", from) |> Map.put(">", to) |> Map.put(:type, type)
        put_view(buf, id, %{v | visual: nil, marks: marks})

      _ ->
        buf
    end
  end

  @doc "The row a line is drawn on when every line and filler above it is counted."
  @spec display_row(View.t(), non_neg_integer) :: non_neg_integer
  def display_row(%View{fill: fill}, line) when map_size(fill) == 0, do: line

  def display_row(%View{fill: fill}, line) do
    line + Enum.reduce(fill, 0, fn {at, n}, acc -> if at <= line, do: acc + n, else: acc end)
  end

  @doc "The number of rows drawn between line `a` and line `b`, counting filler rows."
  @spec rows_between(View.t(), integer, integer) :: integer
  def rows_between(%View{fill: fill}, a, b) when map_size(fill) == 0, do: b - a

  def rows_between(%View{fill: fill}, a, b) when b >= a do
    b - a +
      Enum.reduce(fill, 0, fn {line, n}, acc ->
        if line > a and line <= b, do: acc + n, else: acc
      end)
  end

  def rows_between(view, a, b), do: -rows_between(view, b, a)

  # Scroll the view the least distance that puts the cursor on screen.
  defp reveal(buf, id) do
    v = buf.views[id]
    {l, _} = v.cursor
    so = min(buf.opts.scrolloff, div(max(v.rows - 1, 0), 2))
    last = Text.last_line(buf.text)

    top =
      cond do
        l < v.top + so -> max(l - so, 0)
        rows_between(v, v.top, l) > v.rows - 1 - so -> scroll_down_to(v, l, so, last)
        true -> v.top
      end

    put_view(buf, id, %{v | top: top |> min(last) |> max(0), left: reveal_column(v)})
  end

  # The sideways scroll that puts the cursor's column on screen, moving the
  # least distance.
  defp reveal_column(%View{cursor: {_, c}} = v) do
    cond do
      c < v.left -> c
      c >= v.left + v.cols -> c - v.cols + 1
      true -> max(v.left, 0)
    end
  end

  # The smallest top that leaves `l` at least `so` rows above the bottom.
  # The margin never scrolls past the end of the text.
  defp scroll_down_to(%{fill: fill} = v, l, so, last) when map_size(fill) == 0 do
    (l - v.rows + 1 + so) |> min(max(last - v.rows + 1, v.top)) |> max(l - v.rows + 1)
  end

  defp scroll_down_to(v, l, so, last) do
    Enum.find(v.top..l, l, fn top -> rows_between(v, top, l) <= v.rows - 1 - so end) |> min(last)
  end

  defp keep_cursor_in_view(buf, id, v) do
    {l, _} = v.cursor
    so = min(buf.opts.scrolloff, div(max(v.rows - 1, 0), 2))
    last = Text.last_line(buf.text)
    low = min(v.top + so, last)
    high = max(min(v.top + v.rows - 1 - so, last), low)
    # the first and last screens have no room to keep the margin
    low = if v.top == 0, do: 0, else: low
    target = l |> max(low) |> min(high)

    v =
      if target == l do
        v
      else
        %{v | cursor: {target, Motion.want_col(buf.text, target, v.want)}}
      end

    put_view(buf, id, v)
  end
end
