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

  alias VimScenic.Core.{Cells, Edit, Motion, Options, Text, TextObject, VimRegex}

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
              lead: 0,
              # the values this window has of options that are local to a
              # window ('scrolloff', where it was set for this window)
              options: %{}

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
            # the last pattern searched for here, compiled: what is highlighted;
            # and how it took case, where that was not as the options say
            # (`*`, the i and I flags of `:s`)
            pattern: nil,
            pattern_how: [],
            # what the last `:s` here put in place of its matches: `~` in a pattern
            last_sub: nil,
            # an indent was put in for the line being typed and nothing has
            # been typed after it yet (Vim's did_ai): it goes again if the
            # line is left that way
            ai: false,
            # every line was deleted, and what is left is the one empty line
            # a text always has (Vim's ML_EMPTY): there is nothing to delete
            no_lines: false,
            # how to ask whether Ctrl-C has been pressed: whoever owns the
            # buffer says, and a search through a long text asks between
            # lines (nil: nothing can stop one)
            interrupt: nil,
            # Change records (see `listen/2`): whether they are kept, and
            # those made since they were last taken, newest first.
            listening: false,
            changes: [],
            # the first and last line changed since this was last asked
            # (`take_touched/1`), or nil: what `CursorMoved` needs to know
            # that the line under the cursor is not the text it was
            touched: nil,
            # Options (see `VimScenic.Core.Options`). `options` holds the
            # values this buffer has of options that are local to a buffer;
            # `globals` is the global values as the buffer was last told
            # them, which is where every other option is read from. A view
            # holds the values local to its window.
            options: %{},
            globals: %{}

  @type t :: %__MODULE__{}
  @typedoc """
  One change to the text, as a listener is told of it: the bytes at
  `offset` that were replaced, and what replaced them.

    * `tick` — the buffer's `changedtick/1` after the change
    * `start` — `{line, byte column}` where the change begins
    * `offset` — how many bytes of the text come before `start`
    * `old_end`, `old_bytes` — how far the replaced text ran from `start`, as
      `{lines, byte column}` (the column is counted from `start`'s when the
      text ran over no line ending), and its length in bytes
    * `new_end`, `new_bytes` — the same for the text now there
    * `first`, `last`, `new_last` — the lines changed: `first` up to but not
      including `last` before the change, and up to `new_last` after it
    * `text` — the text now there

  A line ending counts as one byte. These are the numbers Neovim gives a
  buffer's `on_bytes` and `on_lines` listeners.
  """
  @type change :: %{
          tick: pos_integer,
          start: {non_neg_integer, non_neg_integer},
          offset: non_neg_integer,
          old_end: {non_neg_integer, non_neg_integer},
          old_bytes: non_neg_integer,
          new_end: {non_neg_integer, non_neg_integer},
          new_bytes: non_neg_integer,
          first: non_neg_integer,
          last: pos_integer,
          new_last: pos_integer,
          text: String.t()
        }

  @type receipt :: %{
          error: String.t() | nil,
          message: String.t() | nil,
          register: %{text: String.t(), linewise: boolean} | nil,
          search:
            %{
              required(:source) => String.t(),
              required(:dir) => :forward | :backward,
              optional(:no_scs) => true
            }
            | nil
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
      read_only: Keyword.get(opts, :read_only, false),
      options: Keyword.get(opts, :options, %{}),
      globals: Keyword.get(opts, :globals, %{})
    }
  end

  @doc """
  How many times the text has changed, counted as Vim counts `b:changedtick`:
  2 for a buffer nothing has happened to, and one more for every change,
  undo and redo among them. It never goes back, so two readings that are
  equal mean the text is what it was.
  """
  @spec changedtick(t) :: pos_integer
  def changedtick(%__MODULE__{revision: revision}), do: revision + 2

  @doc """
  Keep, or stop keeping, a record of every change to the text for
  `take_changes/1`. Nothing is kept until this is asked for: with nobody
  listening an edit costs what it cost before.
  """
  @spec listen(t, boolean) :: t
  def listen(%__MODULE__{} = buf, on? \\ true),
    do: %{buf | listening: on?, changes: if(on?, do: buf.changes, else: [])}

  @doc """
  The changes made since they were last taken, oldest first, and the buffer
  with none waiting. Applied in order to a copy of the text as it was, they
  give the text as it is.
  """
  @spec take_changes(t) :: {[change], t}
  def take_changes(%__MODULE__{changes: changes} = buf),
    do: {Enum.reverse(changes), %{buf | changes: []}}

  @doc """
  The first and last line changed since this was last asked, as
  `{first, last}` counted from 0, or `nil` when no text was changed; and the
  buffer with that forgotten.
  """
  @spec take_touched(t) :: {{non_neg_integer, non_neg_integer} | nil, t}
  def take_touched(%__MODULE__{touched: touched} = buf), do: {touched, %{buf | touched: nil}}

  @doc """
  The value of an option as this buffer has it, or as the view `id` of it
  has it: the window's value, then the buffer's, then the global one, then
  the option's default.
  """
  @spec option(t, String.t()) :: Options.value()
  def option(%__MODULE__{} = buf, name), do: Options.get(name, [buf.options, buf.globals])

  @spec option(t, term, String.t()) :: Options.value()
  def option(%__MODULE__{} = buf, id, name) do
    case buf.views[id] do
      %View{options: local} -> Options.get(name, [local, buf.options, buf.globals])
      nil -> option(buf, name)
    end
  end

  @doc """
  Set an option's value in one of the buffer's stores: `:local` (this
  buffer), `:global` (the global value as the buffer knows it) or
  `{:window, id}` (the view `id`). `nil` takes a local value away, so that
  the global one shows through again.
  """
  @spec put_option(t, :local | :global | {:window, term}, String.t(), Options.value()) :: t
  def put_option(%__MODULE__{} = buf, :local, name, value),
    do: again(%{buf | options: put_value(buf.options, name, value)}, name)

  def put_option(%__MODULE__{} = buf, :global, name, value),
    do: again(%{buf | globals: put_value(buf.globals, name, value)}, name)

  def put_option(%__MODULE__{} = buf, {:window, id}, name, value) do
    case buf.views[id] do
      %View{} = v -> put_view(buf, id, %{v | options: put_value(v.options, name, value)})
      nil -> buf
    end
  end

  # 'ignorecase' and 'smartcase' are looked at each time a pattern is used:
  # what is highlighted is the last pattern as they now say.
  defp again(%__MODULE__{pattern: %VimRegex{source: source}} = buf, name)
       when name in ["ignorecase", "smartcase"] do
    case compile(buf, source, buf.pattern_how) do
      {:ok, regex} -> %{buf | pattern: regex}
      {:error, _} -> buf
    end
  end

  defp again(buf, _name), do: buf

  defp put_value(store, name, nil), do: Map.delete(store, name)
  defp put_value(store, name, value), do: Map.put(store, name, value)

  defp opt(buf, name), do: Options.get(name, [buf.options, buf.globals])

  defp opt(buf, %View{options: local}, name),
    do: Options.get(name, [local, buf.options, buf.globals])

  # 'shiftwidth', where 0 stands for 'tabstop'.
  defp shiftwidth(buf) do
    case opt(buf, "shiftwidth") do
      0 -> opt(buf, "tabstop")
      n -> n
    end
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
        # a window made from another starts where that one is, with its
        # window options
        %View{} = v ->
          %View{cursor: v.cursor, want: v.want, top: v.top, left: v.left, options: v.options}

        nil ->
          %View{}
      end

    view = %{
      base
      | rows: Keyword.get(opts, :rows, base.rows),
        cols: Keyword.get(opts, :cols, base.cols),
        options: Keyword.get(opts, :options, base.options)
    }

    {l, c} = cursor = Text.clamp(buf.text, Keyword.get(opts, :cursor, view.cursor), false)

    want =
      if opts[:cursor],
        do: Cells.want(Text.line!(buf.text, l), c, opt(buf, "tabstop")),
        else: view.want

    view = %{view | cursor: cursor, want: want}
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

  # The newest undo step that changed the text. Steps that changed nothing
  # do not make a buffer differ from what was saved.
  defp top_id(%{undo: undo}) do
    case Enum.find(undo, &(&1.edits != [])) do
      nil -> 0
      %{id: id} -> id
    end
  end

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

    old = buf.text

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

    # to a listener, the whole of the old text gave way to the whole of the new
    buf =
      if buf.listening,
        do: record(buf, old, {0, 0}, Text.to_string(old), Text.to_string(text)),
        else: %{buf | touched: {0, max(Text.last_line(old), Text.last_line(text))}}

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
        {:joined_nothing, buf} -> {buf, receipt(error: "")}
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
  defp insert_cmd?({:insert_register, _, _}), do: true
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
    Map.merge(
      %{
        error: nil,
        message: nil,
        register: nil,
        search: nil,
        visual: nil,
        redo: nil,
        untyped: false,
        yank: nil
      },
      Map.new(fields)
    )
  end

  defp fail(message), do: throw({:buffer_error, message})

  # ── movement ────────────────────────────────────────────────────────────

  defp run(buf, id, v, {:move, motion, count}) do
    typed_search? = match?({:typed_search, _, _}, motion)
    {motion, buf, search} = prepare_motion(buf, v, motion)

    case Motion.resolve(buf.text, v.cursor, motion, count, motion_ctx(buf, v)) do
      # a motion that ran out of text moves as far as it got, and has failed
      {:ok, %{pos: {l, c} = pos, want: want, fail: _}} ->
        # After a search typed on the command line the cursor was last drawn
        # with the command line open, where on a tab it stands at the tab's
        # first cell; that is the column it then aims for.
        want =
          if typed_search?,
            do: Cells.want(Text.line!(buf.text, l), c, opt(buf, "tabstop"), true),
            else: want

        {set_cursor(buf, id, pos, want), receipt(search: search, error: motion_error(motion))}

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
    {rest_on(buf, id, v, line, true), receipt()}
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
      v = %{v | top: top, cursor: {target, want_col(buf, v, target)}}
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
    reg_one = reg_one?(target)
    {target, buf, search} = prepare_target(buf, v, op, target)

    {buf, receipt} =
      case region(buf, v, op, target, count) do
        {:ok, region} ->
          operate(buf, id, v, op, target, region, count)

        # a motion that fell short calls the operator off, and the cursor
        # stays where the motion left it
        {:moved, pos, want} ->
          {set_cursor(buf, id, pos, want), receipt(error: target_error(target))}

        :error ->
          fail("")
      end

    # what `TextYankPost` tells of the text that went to a register
    receipt =
      if receipt.register do
        how = %{
          operator: Map.get(%{delete: "d", yank: "y", change: "c"}, op, "d"),
          visual: v.visual != nil,
          inclusive: v.visual != nil and not receipt.register.linewise,
          # after these motions a delete goes to register 1 however small
          reg_one: reg_one
        }

        %{receipt | yank: how}
      else
        receipt
      end

    # `d*` leaves the word it looked for as the last search, as `*` does
    {buf, if(search, do: %{receipt | search: search}, else: receipt)}
  end

  defp run(buf, id, v, {:paste, where, register, count}),
    do: paste(buf, id, v, where, register, count)

  defp run(buf, id, v, {:replace_char, char, count}) do
    n = count || 1
    {l, c} = v.cursor
    if c + n > Text.line_len(buf.text, l), do: fail("")

    buf = buf |> touch(id) |> edit(id, Edit.new({l, c}, {l, c + n}, String.duplicate(char, n)))
    {set_cursor(buf, id, {l, c + n - 1}), receipt()}
  end

  defp run(buf, id, v, {:toggle_case, count}) do
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)
    if len == 0, do: fail("")
    stop = min(c + (count || 1), len)
    swapped = buf.text |> Text.range({l, c}, {l, stop}) |> swap_case()

    buf = buf |> touch(id) |> edit(id, Edit.new({l, c}, {l, stop}, swapped))
    {set_cursor(buf, id, {l, min(stop, len - 1)}), receipt()}
  end

  # `J`. Two lines unless the count says more; a count that asks for more
  # lines than there are joins those there are, and one that is left with
  # the cursor's line alone joins nothing and goes to its first column.
  defp run(buf, id, v, {:join, count}) do
    last = Text.last_line(buf.text)

    {first, times} =
      case v.visual do
        %{anchor: {al, _}} ->
          {cl, _} = v.cursor
          {min(al, cl), if(min(al, cl) >= last, do: :none, else: max(abs(al - cl), 1))}

        nil ->
          {l, _} = v.cursor
          lines = max(count || 2, 2)

          cond do
            l + lines - 1 <= last -> {l, lines - 1}
            lines <= 2 -> fail("")
            true -> {l, last - l}
          end
      end

    # A selection on the last line has no line to join to. The selection
    # still ends, with the cursor at its start.
    if times == :none do
      {:ok, %{start: start}} = region(buf, v, :join, :selection, nil)
      throw({:joined_nothing, buf |> end_visual(id) |> set_cursor(id, start)})
    end

    {joined, col} = buf.text |> Text.slice(first, times + 1) |> join_lines()
    stop = {first + times, Text.line_len(buf.text, first + times)}
    buf = buf |> touch(id) |> edit(id, Edit.new({first, 0}, stop, joined))

    # a count cut down to the lines there were is the count `.` repeats
    redo = if v.visual == nil and count != nil and times + 1 != count, do: {:join, times + 1}
    {buf |> end_visual(id) |> set_cursor(id, {first, col}), receipt(redo: redo)}
  end

  # ── undo ────────────────────────────────────────────────────────────────

  # With nothing to undo the cursor stays, but from then on aims for the
  # column it is in.
  defp run(%{undo: []} = buf, id, v, {:undo, _count}),
    do: {set_cursor(buf, id, v.cursor), receipt(error: "Already at oldest change")}

  defp run(%{redo: []} = buf, id, v, {:redo, _count}),
    do: {set_cursor(buf, id, v.cursor), receipt(error: "Already at newest change")}

  defp run(buf, id, _v, {:undo, count}) do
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

            # the cursor goes back to where it was before the change was made
            set_cursor(%{b | undo: rest, redo: [entry | b.redo]}, id, entry.before)
        end
      end)

    {buf, receipt()}
  end

  defp run(buf, id, _v, {:redo, count}) do
    buf =
      Enum.reduce(1..(count || 1), buf, fn _, b ->
        case b.redo do
          [] ->
            b

          [entry | rest] ->
            %{b | redo: rest, undo: [entry | b.undo]}
            |> replay(id, Enum.map(entry.edits, &elem(&1, 0)), entry.before)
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
          indent = auto_indent(buf, Text.line!(buf.text, l))

          buf
          |> edit(id, whole(Edit.insert({l, len}, "\n" <> indent), :after))
          |> set_cursor(id, {l + 1, String.length(indent)})
          |> Map.put(:ai, indent != "")

        :open_above ->
          indent = auto_indent(buf, Text.line!(buf.text, l))

          buf
          |> edit(id, whole(Edit.insert({l, 0}, indent <> "\n"), :before))
          |> set_cursor(id, {l, String.length(indent)})
          |> Map.put(:ai, indent != "")
      end

    {end_visual(buf, id), receipt()}
  end

  # Enter. With 'autoindent' the new line starts with the indent of the text
  # before the cursor, and the text carried down to it loses its own leading
  # white space. An indent put in automatically and not typed after goes.
  defp run(buf, id, v, {:insert_text, "\n"}) do
    if opt(buf, "autoindent"),
      do: insert_line_break(buf, id, v),
      else: insert_text(buf, id, v, "\n")
  end

  defp run(buf, id, v, {:insert_text, text}), do: insert_text(buf, id, v, text)

  # A register put into the text being typed, as it is (CTRL-R CTRL-O and
  # CTRL-R CTRL-P): a put before the cursor, with the cursor left after it.
  # Whole lines go above the line being typed. With `fix`, what is put is
  # given the indent of the line it is put in, as `]p` gives it.
  defp run(buf, id, v, {:insert_register, %{text: text, linewise: true}, fix}) do
    {l, _c} = v.cursor
    lines = String.split(text, "\n")

    lines =
      if fix, do: reindent(buf, lines, indent_width(buf, Text.line!(buf.text, l))), else: lines

    buf = edit(buf, id, Edit.insert({l, 0}, Enum.join(lines, "\n") <> "\n"))
    {%{set_cursor(buf, id, {l + length(lines), 0}) | ai: false}, receipt()}
  end

  defp run(buf, id, v, {:insert_register, %{text: text}, fix}) do
    {l, c} = v.cursor

    case String.split(text, "\n") do
      [first | [_ | _] = rest] when fix ->
        # the lines after the first are lines of their own, the last of them
        # with what stood after the cursor: those are given the indent
        line = Text.line!(buf.text, l)
        tail = String.slice(line, c..-1//1)
        {middle, [last]} = Enum.split(rest, -1)
        fixed = reindent(buf, middle ++ [last <> tail], indent_width(buf, line))

        buf =
          edit(
            buf,
            id,
            Edit.new({l, c}, {l, String.length(line)}, Enum.join([first | fixed], "\n"))
          )

        grown = String.length(List.last(fixed)) - String.length(last <> tail)
        cursor = {l + length(rest), max(String.length(last) + grown, 0)}
        {%{set_cursor(buf, id, cursor) | ai: false}, receipt()}

      _ ->
        insert_text(buf, id, v, text)
    end
  end

  defp run(buf, id, v, :insert_tab) do
    buf = %{buf | ai: false}
    {_, c} = v.cursor
    sw = max(shiftwidth(buf), 1)
    text = if opt(buf, "expandtab"), do: String.duplicate(" ", sw - rem(c, sw)), else: "\t"
    insert_text(buf, id, v, text)
  end

  defp run(buf, id, v, :insert_backspace) do
    {l, c} = v.cursor

    cond do
      # In a line's indent, Backspace goes back to the last multiple of
      # 'shiftwidth' ('smarttab'): white space is taken until the cursor is
      # there or before, and spaces put back if a tab took it too far.
      c > 0 ->
        before = buf.text |> Text.line!(l) |> String.slice(0, c)

        if String.replace(before, [" ", "\t"], "") == "" do
          tab = max(opt(buf, "tabstop"), 1)
          sw = max(shiftwidth(buf), 1)
          {width, _} = Cells.span(before <> "x", c, tab)
          want = div(width - 1, sw) * sw
          kept = drop_to_width(before, want, tab)
          {kept_width, _} = Cells.span(kept <> "x", String.length(kept), tab)
          new = kept <> String.duplicate(" ", max(want - kept_width, 0))
          buf = edit(buf, id, Edit.new({l, 0}, {l, c}, new))
          # an automatic indent backspaced down to a column or none is no
          # longer one to take away
          ai = buf.ai and String.length(new) > 1
          {%{set_cursor(buf, id, {l, String.length(new)}) | ai: ai}, receipt()}
        else
          buf = edit(buf, id, Edit.delete({l, c - 1}, {l, c}))
          {%{set_cursor(buf, id, {l, c - 1}) | ai: buf.ai and c - 1 > 1}, receipt()}
        end

      # over the line break: what was typed before it is no automatic indent
      l > 0 ->
        prev = Text.line_len(buf.text, l - 1)
        buf = edit(buf, id, Edit.delete({l - 1, prev}, {l, 0}))
        {%{set_cursor(buf, id, {l - 1, prev}) | ai: false}, receipt()}

      true ->
        nothing_typed(buf)
    end
  end

  defp run(buf, id, v, :insert_delete) do
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)

    cond do
      c < len ->
        {%{edit(buf, id, Edit.delete({l, c}, {l, c + 1})) | ai: false}, receipt()}

      l < Text.last_line(buf.text) ->
        {%{edit(buf, id, Edit.delete({l, len}, {l + 1, 0})) | ai: false}, receipt()}

      # Nothing to delete. It was typed all the same: an automatic indent
      # is one no longer, and `.` types the Delete again, where it may have
      # something to delete (unlike a Backspace at the very start).
      true ->
        {%{buf | ai: false}, receipt()}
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
      nothing_typed(buf)
    else
      buf = edit(buf, id, Edit.delete(from, {l, c}))
      {set_cursor(buf, id, from), receipt()}
    end
  end

  # End while inserting, like `$`, means the end of whatever line the cursor
  # goes to next: Up and Down after it land at line ends.
  defp run(buf, id, v, {:insert_move, :line_end}) do
    {l, _} = v.cursor
    {%{set_cursor(buf, id, {l, Text.line_len(buf.text, l)}, :eol) | ai: false}, receipt()}
  end

  # Moving the cursor ends the typing of one stretch of text. An automatic
  # indent that was not typed after is taken away when the line is left.
  defp run(buf, id, v, {:insert_move, motion}) do
    ctx = %{(buf |> motion_ctx(v)) | past_end: true, visual: false}

    case Motion.resolve(buf.text, v.cursor, motion, 1, ctx) do
      {:ok, %{pos: {tl, _} = pos, want: want}} ->
        {l, _} = v.cursor
        buf = if tl != l, do: drop_auto_indent(buf, id, v.cursor), else: buf
        {%{set_cursor(buf, id, pos, want) | ai: false}, receipt()}

      :error ->
        {buf, receipt()}
    end
  end

  defp run(buf, id, v, :insert_end) do
    dropped = drop_auto_indent(buf, id, v.cursor)
    # When an automatic indent was taken away, the cursor goes on aiming for
    # the column after it.
    {l, c} = Text.clamp(dropped.text, v.cursor, true)
    # Likewise when the cursor is in the first column and so does not step
    # back: it was last drawn in Insert mode, at the first cell of a tab.
    want = if dropped.revision != buf.revision or c == 0, do: v.want
    buf = put_view(dropped, id, %{dropped.views[id] | insert: false})
    buf = set_cursor(buf, id, {l, max(c - 1, 0)}, want)
    {close_group(%{buf | ai: false}), receipt()}
  end

  # ── visual mode ─────────────────────────────────────────────────────────

  defp run(buf, id, v, {:visual_begin, type}) do
    # `origin` is where the cursor stood when the selection was started:
    # undoing whatever is done with the selection puts it back there
    visual = %{type: type, anchor: v.cursor, origin: v.cursor}
    {put_view(buf, id, %{v | visual: visual}), receipt()}
  end

  defp run(buf, id, v, {:visual_type, type}) do
    visual =
      if v.visual,
        do: %{v.visual | type: type},
        else: %{type: type, anchor: v.cursor, origin: v.cursor}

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
          put_view(buf, id, %{
            v
            | visual: %{type: type, anchor: Text.clamp(buf.text, from, false), origin: v.cursor}
          })

        # the interpreter is told which kind of selection it is now in
        {set_cursor(buf, id, to), receipt(visual: type)}

      _ ->
        fail("")
    end
  end

  defp run(buf, id, v, {:visual_object, object}), do: run(buf, id, v, {:visual_object, object, nil})

  # An object typed over a selection: it takes the object, or grows by one
  # when it holds one already. The interpreter is told which kind of
  # selection it is in now.
  defp run(buf, id, %{visual: visual} = v, {:visual_object, object, count}) when visual != nil do
    case TextObject.select(buf.text, v.cursor, visual, object, count || 1) do
      {:ok, %{start: start, cursor: cursor, type: type}} ->
        type = if type == :keep, do: visual.type, else: type
        visual = %{visual | type: type, anchor: start || visual.anchor}
        buf = put_view(buf, id, %{v | visual: visual})
        {set_cursor(buf, id, cursor), receipt(visual: type)}

      # it could not be completed: the cursor stays where the attempt got to
      {:fail, pos} ->
        {set_cursor(buf, id, pos), receipt(error: "")}

      # ... and so does the start of the selection, where it had moved; the
      # kind of selection is the one it was
      {:fail, pos, anchor} ->
        buf = put_view(buf, id, %{v | visual: %{visual | anchor: anchor}})
        {set_cursor(buf, id, pos), receipt(error: "")}

      :error ->
        {set_cursor(buf, id, v.cursor), receipt(error: "")}
    end
  end

  # ── search and substitute ───────────────────────────────────────────────

  defp run(buf, _id, _v, {:set_pattern, nil}),
    do: {%{buf | pattern: nil, pattern_how: []}, receipt()}

  defp run(buf, _id, _v, {:set_pattern, source}) do
    case compile(buf, source) do
      {:ok, regex} -> {%{buf | pattern: regex, pattern_how: []}, receipt()}
      {:error, _} -> {buf, receipt()}
    end
  end

  # `:s/\n//` is not a substitution in Vim but a join: the lines of the
  # range and the one after them become one, with nothing put between them,
  # and the cursor goes where the last of them was joined on.
  defp run(buf, id, v, {:substitute, range, "\\n", "", flags}) when flags in [[], ["g"]] do
    {l1, l2} = line_range(buf, v, range)
    until = min(l2 + 1, Text.last_line(buf.text))
    {:ok, regex} = compile(buf, "\\n")
    buf = %{buf | pattern: regex, pattern_how: []}

    if until > l1 do
      lines = Text.slice(buf.text, l1, until - l1 + 1)
      col = lines |> Enum.drop(-1) |> Enum.map(&String.length/1) |> Enum.sum()
      stop = {until, Text.line_len(buf.text, until)}
      buf = buf |> edit(id, Edit.new({l1, 0}, stop, Enum.join(lines))) |> end_visual(id)

      {set_cursor(buf, id, {l1, col}),
       receipt(message: counted(until - l1, "substitution", "substitutions", 1))}
    else
      {buf, receipt()}
    end
  end

  defp run(buf, id, v, {:substitute, range, source, replacement, flags}) do
    # no pattern stands for the last one searched for
    source =
      cond do
        source != "" -> source
        buf.pattern -> buf.pattern.source
        true -> fail("E35: No previous regular expression")
      end

    how =
      cond do
        "i" in flags -> [ignorecase: true, smartcase: false]
        "I" in flags -> [ignorecase: false]
        true -> []
      end

    regex =
      case compile(buf, source, how) do
        {:ok, regex} -> regex
        {:error, message} -> fail(message)
      end

    # `n` counts and changes nothing; with `e`, finding nothing is no error
    count? = "n" in flags

    subs =
      case VimRegex.substitutions(regex, buf.text, line_range(buf, v, range),
             global: "g" in flags,
             count: count?,
             replace: &replacement(replacement, &1),
             context: regex_context(buf, v)
           ) do
        {:ok, subs} -> subs
        {:error, message} -> fail(message)
      end

    hits = length(subs)
    lines = subs |> Enum.map(&elem(&1.from, 0)) |> Enum.uniq() |> length()

    buf = %{
      buf
      | pattern: regex,
        pattern_how: how,
        last_sub: if(count?, do: buf.last_sub, else: replacement)
    }

    cond do
      hits == 0 and "e" in flags -> {buf, receipt()}
      hits == 0 -> fail("E486: Pattern not found: #{source}")
      count? -> {buf, receipt(message: counted(hits, "match", "matches", lines))}
      true -> substituted(buf, id, subs, hits, lines)
    end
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
  # `*` takes the word under the cursor or, failing that, the next one on
  # the line, and looks for it from where that word starts.
  defp prepare_motion(buf, v, {:search_word, dir}) do
    {l, c} = v.cursor

    case word_at(Text.line!(buf.text, l), c) do
      {start, word} ->
        source = VimRegex.word(word, dir)

        # `*` and `#` follow 'ignorecase' but never 'smartcase'
        case compile(buf, source, smartcase: false) do
          {:ok, regex} ->
            {{:search, regex, dir, {l, start}},
             %{buf | pattern: regex, pattern_how: [smartcase: false]},
             %{source: source, dir: dir, no_scs: true}}

          {:error, message} ->
            fail(message)
        end

      nil ->
        fail("E348: No string under cursor")
    end
  end

  # A search by source comes from `/`, `?`, `n` or `N`. It does not say what
  # the last search is: `/` and `?` have said so already, and `N` searching
  # the other way must not turn the search around for the next `N`.
  # A search typed after `/` or `?`, as against one repeated with `n`.
  defp prepare_motion(buf, v, {:typed_search, what, dir}),
    do: prepare_motion(buf, v, {:search, what, dir})

  # (a search `*` or `#` made, made again, goes on not going by 'smartcase')
  defp prepare_motion(buf, v, {:search, %{source: source, no_scs: true}, dir}),
    do: prepare_motion(buf, v, {:search, source, dir, smartcase: false})

  defp prepare_motion(buf, v, {:search, source, dir}) when is_binary(source),
    do: prepare_motion(buf, v, {:search, source, dir, []})

  defp prepare_motion(buf, _v, {:search, source, dir, how}) when is_binary(source) do
    case compile(buf, source, how) do
      {:ok, regex} -> {{:search, regex, dir}, %{buf | pattern: regex, pattern_how: how}, nil}
      {:error, message} -> fail(message)
    end
  end

  defp prepare_motion(buf, _v, motion), do: {motion, buf, nil}

  @doc """
  The text under the cursor of a view, as the command line's CTRL-R CTRL-W
  and its kin put it there: the `:word` (the identifier at or after the
  cursor, as `*` takes it), the `:WORD` (up to white space either side),
  the `:file` name (characters a file name is made of), or the `:line`.
  Nil when there is none.
  """
  @spec under_cursor(t, term, :word | :WORD | :file | :line) :: String.t() | nil
  def under_cursor(%__MODULE__{} = buf, id, kind) do
    {l, c} = buf.views[id].cursor
    line = Text.line!(buf.text, l)

    case kind do
      :line ->
        line

      :word ->
        with {_start, word} <- word_at(line, c), do: word

      :WORD ->
        run_at(line, c, &(&1 not in [" ", "\t"]))

      # (the characters of 'isfname' at its default)
      :file ->
        run_at(line, c, &(&1 =~ ~r/^[\p{L}\p{N}\/.\-_+,#$%~=]$/u))
    end
  end

  # the run of characters `test` holds for that the column is in, or the
  # first such run after it
  defp run_at(line, col, test) do
    chars = String.graphemes(line)

    case Enum.find(col..(length(chars) - 1)//1, &test.(Enum.at(chars, &1))) do
      nil ->
        nil

      at ->
        before = chars |> Enum.take(at) |> Enum.reverse() |> Enum.take_while(test) |> Enum.reverse()
        rest = chars |> Enum.drop(at) |> Enum.take_while(test)
        Enum.join(before ++ rest)
    end
  end

  # The identifier at or after `col`: a run of word characters. When the
  # rest of the line has none, the run of other characters there, up to the
  # next white space. (Vim's find_ident_under_cursor.)
  defp word_at(line, col) do
    chars = line |> String.graphemes() |> List.to_tuple()
    n = tuple_size(chars)
    class = fn i -> VimScenic.Core.Scan.class_of(elem(chars, i), false) end
    from = fn test -> Enum.find(col..(n - 1)//1, test) end

    case from.(&(class.(&1) == 2)) do
      nil ->
        case from.(&(class.(&1) != 0)) do
          nil ->
            nil

          at ->
            start = run_start(at, &(class.(&1) == class.(at)))
            stop = Enum.find(at..(n - 1)//1, n, &(class.(&1) == 0))
            {start, slice(chars, start, stop)}
        end

      at ->
        start = run_start(at, &(class.(&1) == 2))
        stop = Enum.find(at..(n - 1)//1, n, &(class.(&1) != 2))
        {start, slice(chars, start, stop)}
    end
  end

  defp run_start(at, same?) do
    if at > 0 and same?.(at - 1), do: run_start(at - 1, same?), else: at
  end

  defp slice(chars, from, to), do: Enum.map_join(from..(to - 1)//1, &elem(chars, &1))

  defp prepare_target(buf, v, op, {:motion, motion}) do
    {motion, buf, search} = prepare_motion(buf, v, motion)
    {{:motion, change_motion(buf, v, op, motion)}, buf, search}
  end

  defp prepare_target(buf, _v, _op, target), do: {target, buf, nil}

  # The motions after which Vim puts what is deleted in register 1 even
  # when it is less than a line, as Vi did: `%`, `{`, `}`, `/`, `?`, `n`,
  # `N`, `*` and `#` (and `(`, `)` and a jump to a mark, when they are
  # built).
  defp reg_one?({:motion, motion}) when motion in [:match_pair, :para_fwd, :para_back], do: true
  defp reg_one?({:motion, {:search, _, _}}), do: true
  defp reg_one?({:motion, {:typed_search, _, _}}), do: true
  # (`*` and `#` are searches to Vim's code, though its manual leaves them out)
  defp reg_one?({:motion, {:search_word, _}}), do: true
  defp reg_one?(_target), do: false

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

  defp motion_error({:search, %VimRegex{source: source}, _}),
    do: "E486: Pattern not found: #{source}"

  defp motion_error({:search, %VimRegex{source: source}, _, _}),
    do: "E486: Pattern not found: #{source}"

  defp motion_error(:no_search), do: "E35: No previous regular expression"
  defp motion_error(_), do: ""

  defp target_error({:motion, motion}), do: motion_error(motion)
  defp target_error(_), do: ""

  # What an operator works on (`oap` in Vim's source):
  #
  #   kind      `:char`, the text from `from` up to but not including `to`;
  #             or `:line`, the lines `l1` to `l2`
  #   start     the earlier end of it, where the cursor is put before the
  #             operator runs
  #   adjusted  an exclusive motion that ended in column 0 was pulled back
  #             to the line before
  #   visual    it came from a selection
  #
  # `:error` when the target cannot be found, `{:moved, pos, want}` when its
  # motion fell short in a way that calls the operator off.
  defp region(buf, v, op, {:motion, motion}, count) do
    ctx = buf |> motion_ctx(v) |> Map.merge(%{operator: op, past_end: false})

    case Motion.resolve(buf.text, v.cursor, motion, count, ctx) do
      {:ok, %{pos: pos, want: want, fail: :hard}} ->
        {:moved, pos, want}

      {:ok, %{pos: pos, kind: kind} = found} ->
        region = motion_region(buf.text, v.cursor, pos, kind, Map.get(found, :no_adjust, false))
        # the column the motion itself said to aim for (`$`, `g_`, `|`), if it did
        {:ok, Map.put(region, :want, Map.get(found, :aim) || found.want)}

      :error ->
        :error
    end
  end

  # A text object says where it starts and where the cursor ends, and from
  # there on it is a motion from the one to the other.
  defp region(buf, v, _op, {:object, object}, count) do
    case TextObject.select(buf.text, v.cursor, nil, object, count || 1) do
      {:ok, %{start: start, cursor: cursor, kind: kind}} ->
        {:ok, motion_region(buf.text, start, cursor, kind, false)}

      {:fail, pos} ->
        {:moved, pos, nil}

      {:fail, pos, _anchor} ->
        {:moved, pos, nil}

      # no such object: nothing moves, but the cursor now aims for the
      # column it is in
      :error ->
        {:moved, v.cursor, nil}
    end
  end

  # `dd`, `cc`, `yy`, `>>`, `guu`: this line and `count - 1` below it. There
  # must be a line below for a count to count.
  defp region(buf, v, op, :line, count) do
    {l, c} = v.cursor
    last = Text.last_line(buf.text)
    n = count || 1

    if n > 1 and l >= last do
      :error
    else
      # On one line, anything but a yank, a delete or a shift first goes to
      # the line's first non-blank, and the operator starts from the earlier
      # of there and the cursor.
      start =
        if n == 1 and op not in [:yank, :delete, :indent, :outdent],
          do: {l, min(c, Motion.first_nonblank(buf.text, l))},
          else: {l, c}

      {:ok,
       %{
         kind: :line,
         l1: l,
         l2: min(l + n - 1, last),
         start: start,
         adjusted: false,
         visual: false,
         empty: false
       }}
    end
  end

  defp region(_buf, %{visual: nil}, _op, target, _count)
       when target in [:selection, :selection_lines],
       do: :error

  # A selection. `D`, `Y`, `C` and their kin (`:selection_lines`) take the
  # lines of whatever is selected.
  defp region(buf, %{visual: visual} = v, _op, target, _count)
       when target in [:selection, :selection_lines] do
    type = if target == :selection_lines, do: :line, else: visual.type

    case type do
      :line ->
        {al, _} = visual.anchor
        {cl, _} = v.cursor
        # the selection's own end counts from column 0; the cursor's keeps its column
        start = min({al, 0}, v.cursor)

        {:ok,
         %{
           kind: :line,
           l1: min(al, cl),
           l2: max(al, cl),
           start: start,
           adjusted: false,
           visual: true,
           empty: false
         }}

      :char ->
        {from, to} = sort(visual.anchor, v.cursor)
        to = after_selected(buf.text, to)

        {:ok,
         %{
           kind: :char,
           from: from,
           to: to,
           start: from,
           adjusted: false,
           visual: true,
           empty: from == to
         }}
    end
  end

  # The region between where an operator started and where its motion led.
  # `empty` is Vim's `oap->empty`: an exclusive motion that went nowhere.
  defp motion_region(_text, a, b, :linewise, _no_adjust?) do
    {{l1, _} = start, {l2, _}} = sort(a, b)
    %{kind: :line, l1: l1, l2: l2, start: start, adjusted: false, visual: false, empty: false}
  end

  defp motion_region(text, a, b, :inclusive, _no_adjust?) do
    {from, to} = sort(a, b)

    %{
      kind: :char,
      from: from,
      to: after_pos(text, to),
      start: from,
      adjusted: false,
      visual: false,
      empty: false
    }
  end

  # An exclusive motion that ends at the start of a later line stops at the
  # end of the line before, and takes whole lines when it also started at or
  # before the first non-blank. (Backspace over a line break says not to.)
  defp motion_region(text, a, b, :exclusive, no_adjust?) do
    {{fl, _} = from, {tl, tc} = to} = sort(a, b)
    base = %{start: from, adjusted: false, visual: false, empty: a == b}

    cond do
      no_adjust? or tc != 0 or tl == fl ->
        Map.merge(base, %{kind: :char, from: from, to: to})

      in_indent?(text, from) ->
        Map.merge(base, %{kind: :line, l1: fl, l2: tl - 1, adjusted: true})

      true ->
        Map.merge(base, %{
          kind: :char,
          from: from,
          to: {tl - 1, Text.line_len(text, tl - 1)},
          adjusted: true
        })
    end
  end

  defp in_indent?(text, {l, c}), do: c <= String.length(Motion.leading_ws(Text.line!(text, l)))

  defp sort(a, b) when a <= b, do: {a, b}
  defp sort(a, b), do: {b, a}

  defp after_pos(text, {l, c}), do: {l, min(c + 1, Text.line_len(text, l))}

  # The place after the last character selected. A selection that ends on
  # the end of a line (an empty line, or after `$`) takes the line break too.
  defp after_selected(text, {l, c}) do
    len = Text.line_len(text, l)

    cond do
      c < len -> {l, c + 1}
      l < Text.last_line(text) -> {l + 1, 0}
      true -> {l, len}
    end
  end

  # ── operators ───────────────────────────────────────────────────────────

  # Nothing is deleted or changed where there are no lines: the one empty
  # line of a text that was emptied line by line.
  defp operate(%{no_lines: true} = buf, id, _v, op, _target, r, _count)
       when op in [:delete, :change] do
    buf = if op == :change, do: buf |> touch(id) |> begin_session(id), else: buf
    {buf |> end_visual(id) |> set_cursor(id, r.start), receipt()}
  end

  # A delete over several lines that starts in the indent and leaves nothing
  # but white space after its end takes whole lines.
  defp operate(
         buf,
         id,
         v,
         :delete,
         target,
         %{kind: :char, visual: false, from: {fl, _} = from, to: {tl, tc}} = r,
         count
       )
       when tl > fl do
    rest = buf.text |> Text.line!(tl) |> String.slice(tc..-1//1)

    if String.replace(rest, [" ", "\t"], "") == "" and in_indent?(buf.text, from) do
      operate(buf, id, v, :delete, target, Map.merge(r, %{kind: :line, l1: fl, l2: tl}), count)
    else
      delete_chars(buf, id, r)
    end
  end

  defp operate(buf, id, _v, :delete, _target, %{kind: :char} = r, _count),
    do: delete_chars(buf, id, r)

  defp operate(buf, id, v, :delete, _target, %{kind: :line, l1: l1, l2: l2} = r, _count) do
    register = line_register(buf.text, l1, l2)
    # every line going leaves no lines; but one empty line was no line to take
    all? = l1 == 0 and l2 == Text.last_line(buf.text) and Text.lines(buf.text) != [""]
    buf = buf |> touch(id) |> edit(id, delete_lines(buf.text, l1, l2)) |> end_visual(id)
    buf = %{buf | no_lines: all?}
    l = min(l1, Text.last_line(buf.text))

    # the cursor keeps its column (see `rest_on/5`), but not after a motion
    # that was pulled back from the start of the next line
    buf =
      if r.adjusted,
        do: set_cursor(buf, id, {l, Motion.first_nonblank(buf.text, l)}),
        else: rest_on(buf, id, v, l, false)

    {buf, receipt(register: register)}
  end

  defp operate(buf, id, _v, :yank, _target, %{kind: :char, from: from, to: to} = r, _count) do
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    {buf |> end_visual(id) |> set_cursor(id, r.start), receipt(register: register)}
  end

  defp operate(buf, id, _v, :yank, _target, %{kind: :line, l1: l1, l2: l2} = r, _count) do
    register = line_register(buf.text, l1, l2)
    count = l2 - l1 + 1
    message = if count > 2, do: "#{count} lines yanked"

    {buf |> end_visual(id) |> set_cursor(id, r.start),
     receipt(register: register, message: message)}
  end

  defp operate(buf, id, _v, :change, _target, %{kind: :char, from: from, to: to} = r, _count) do
    # a motion that went nowhere is still a change begun, but no register is
    # touched; one that took in the end of an empty line leaves it empty
    register = if not r.empty, do: %{text: Text.range(buf.text, from, to), linewise: false}
    buf = buf |> touch(id) |> begin_session(id)
    buf = if from == to, do: buf, else: edit(buf, id, Edit.delete(from, to))
    {buf |> end_visual(id) |> set_cursor(id, from), receipt(register: register)}
  end

  defp operate(buf, id, _v, :change, _target, %{kind: :line, l1: l1, l2: l2}, _count) do
    register = line_register(buf.text, l1, l2)
    indent = if opt(buf, "autoindent"), do: indent_of(buf, l1), else: ""
    buf = buf |> touch(id) |> begin_session(id)
    buf = edit(buf, id, Edit.new({l1, 0}, {l2, Text.line_len(buf.text, l2)}, indent))
    # the indent that was kept goes again if nothing is typed after it
    buf = %{buf | ai: opt(buf, "autoindent")}

    {buf |> end_visual(id) |> set_cursor(id, {l1, String.length(indent)}),
     receipt(register: register)}
  end

  defp operate(buf, id, v, op, _target, r, count) when op in [:indent, :outdent] do
    buf = touch(buf, id)
    {l1, l2} = region_lines(r)
    sw = max(shiftwidth(buf), 1)
    # In visual mode the count is how far to shift; `3>>` shifts three lines once.
    steps = if r.visual, do: count || 1, else: 1
    by = if op == :indent, do: sw * steps, else: -sw * steps

    lines =
      buf.text
      |> Text.slice(l1, l2 - l1 + 1)
      |> Enum.map(fn
        "" -> ""
        line -> shift_indent(line, by, buf)
      end)

    buf = replace_block(buf, id, l1, l2, lines) |> end_visual(id)

    cond do
      opt(buf, "startofline") ->
        {set_cursor(buf, id, {l1, Motion.first_nonblank(buf.text, l1)}), receipt()}

      # over whole lines the cursor goes to the column it was aiming for
      r.kind == :line and not r.adjusted ->
        {set_cursor(buf, id, {l1, want_col(buf, v, l1)}), receipt()}

      # otherwise it goes to the column it aimed for (the one the motion
      # named, if it named one), and aims from there afterwards
      true ->
        want = Map.get(r, :want) || v.want
        col = Motion.want_col(buf.text, l1, want, false, opt(buf, "tabstop"))
        {set_cursor(buf, id, {l1, col}), receipt()}
    end
  end

  defp operate(buf, id, _v, op, _target, r, _count) when op in [:upper, :lower, :swap_case] do
    buf = touch(buf, id)

    fun =
      case op do
        :upper -> &String.upcase/1
        :lower -> &String.downcase/1
        :swap_case -> &swap_case/1
      end

    buf =
      case r do
        # A motion that went nowhere. Vim steps back one character for the
        # end of the span, which from column 0 lands on the line before:
        # the whole line is then taken, or on the first line one character.
        %{kind: :char, empty: true, start: {l, c}} ->
          len = Text.line_len(buf.text, l)
          to = if l == 0, do: {l, min(1, len)}, else: {l, len}

          if c > 0 or len == 0,
            do: buf,
            else: edit(buf, id, Edit.new({l, 0}, to, fun.(Text.range(buf.text, {l, 0}, to))))

        %{kind: :char, from: from, to: to} ->
          edit(buf, id, Edit.new(from, to, fun.(Text.range(buf.text, from, to))))

        %{kind: :line, l1: l1, l2: l2} ->
          lines = buf.text |> Text.slice(l1, l2 - l1 + 1) |> Enum.map(fun)
          replace_block(buf, id, l1, l2, lines)
      end

    {buf |> end_visual(id) |> set_cursor(id, r.start), receipt()}
  end

  defp operate(_buf, _id, _v, op, _target, _region, _count), do: fail("unknown operator #{op}")

  # Nothing to take is not a failure, and no register is touched: a motion
  # that went nowhere, or a delete on an empty line.
  defp delete_chars(buf, id, %{from: from, to: to} = r) when from == to do
    # a motion that went nowhere is still an undo step; `x` on an empty line is not
    buf = if r.empty, do: touch(buf, id), else: buf
    {buf |> end_visual(id) |> set_cursor(id, from), receipt()}
  end

  defp delete_chars(buf, id, %{from: from, to: to}) do
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    buf = buf |> edit(id, Edit.delete(from, to)) |> end_visual(id) |> set_cursor(id, from)
    {buf, receipt(register: register)}
  end

  defp region_lines(%{kind: :line, l1: l1, l2: l2}), do: {l1, l2}

  defp region_lines(%{kind: :char, from: {l1, _}, to: {l2, c2}}),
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
  defp shift_indent(line, by, buf) do
    ws = Motion.leading_ws(line)
    rest = binary_part(line, byte_size(ws), byte_size(line) - byte_size(ws))
    tab = max(opt(buf, "tabstop"), 1)

    width =
      ws
      |> String.graphemes()
      |> Enum.reduce(0, fn
        "\t", col -> col + tab - rem(col, tab)
        _, col -> col + 1
      end)

    indent_string(max(width + by, 0), buf) <> rest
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

    # (`whole` says which lines the edit takes entire, for undo: those from
    # its first line, those after its first line, or every line there is)
    cond do
      l2 < last ->
        whole(Edit.delete({l1, 0}, {l2 + 1, 0}), :before)

      l1 > 0 ->
        Edit.delete({l1 - 1, Text.line_len(text, l1 - 1)}, {l2, Text.line_len(text, l2)})
        |> whole(:after)

      true ->
        whole(Edit.delete({0, 0}, {l2, Text.line_len(text, l2)}), :all)
    end
  end

  # An edit that takes or puts whole lines, and which they are.
  defp whole(edit, which), do: Map.put(edit, :whole, which)

  # ── paste ───────────────────────────────────────────────────────────────

  # Nothing to put. In Visual mode the selection is still taken away, and
  # either way it is an undo step, as it is in Vim.
  defp paste(buf, id, %{visual: %{}} = v, where, nil, _count) do
    {:ok, region} = region(buf, v, :delete, :selection, nil)
    # the selection is deleted as from the first column
    {buf, %{register: replaced}} =
      operate(buf, id, %{v | want: 0}, :delete, :selection, region, nil)

    {buf, receipt(register: if(where == :after, do: replaced), error: "Nothing in register")}
  end

  defp paste(buf, id, _v, _where, nil, _count),
    do: {touch(buf, id), receipt(error: "Nothing in register")}

  defp paste(buf, id, %{visual: %{}} = v, where, register, count) do
    {:ok, region} = region(buf, v, :delete, :selection, nil)
    last_before = Text.last_line(buf.text)

    {buf, %{register: replaced}} =
      operate(buf, id, %{v | want: 0}, :delete, :selection, region, nil)

    v = buf.views[id]

    span =
      case region do
        %{kind: :line, l1: l1, l2: l2} -> {:line, l1, l2}
        %{kind: :char, from: from, to: to} -> {:char, from, to}
      end

    {buf, _} =
      case {span, register.linewise} do
        {{:line, 0, ^last_before}, _} when buf.no_lines ->
          # every line was selected: the text is all there is now. What is
          # left of the buffer is its one empty line, which the text fills.
          # (A text that was one empty line had no line to lose, and keeps it.)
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
          # where there were no lines, the empty line a text always has is
          # not kept after them
          tail = if buf.no_lines, do: "", else: "\n"
          buf = edit(buf, id, Edit.insert(from, "\n" <> register.text <> tail))
          line = elem(from, 0) + 1
          {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), nil}

        {{:char, from, _}, false} ->
          paste(buf, id, %{v | cursor: from}, :before, register, count)
      end

    # `p` leaves the text it replaced in the register; `P` does not
    {buf, receipt(register: if(where == :after, do: replaced))}
  end

  defp paste(buf, id, v, where, %{text: text, linewise: true}, count) do
    body = text |> List.duplicate(count || 1) |> Enum.join("\n")
    {l, _} = v.cursor

    {e, line} =
      case where do
        :after ->
          {whole(Edit.insert({l, Text.line_len(buf.text, l)}, "\n" <> body), :after), l + 1}

        :before ->
          {whole(Edit.insert({l, 0}, body <> "\n"), :before), l}
      end

    buf = edit(buf, id, e)
    {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), receipt()}
  end

  # Putting no text is an undo step and nothing else: the cursor stays.
  defp paste(buf, id, _v, _where, %{text: ""}, _count), do: {touch(buf, id), receipt()}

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

  # Lines joined into one, and the column where the last of them begins.
  # Each line after the first loses its leading white space and is given one
  # space in front, unless it is empty or starts with `)`, or what was put
  # before it ended in a space or a tab. (Vim's do_join.)
  defp join_lines([first | rest]) do
    {text, _last, col} =
      Enum.reduce(rest, {first, String.last(first), 0}, fn line, {text, last, _col} ->
        line = String.replace(line, ~r/^[ \t]+/, "")

        space =
          if line != "" and not String.starts_with?(line, ")") and text != "" and
               last not in [" ", "\t"],
             do: " ",
             else: ""

        {text <> space <> line, String.last(line), String.length(text)}
      end)

    {text, col}
  end

  # Put what `:s` replaced in place, as one edit from the first line it
  # changed to the last. The cursor goes to the last line that was changed.
  defp substituted(buf, id, subs, hits, lines) do
    {first, _} = hd(subs).from
    {last, _} = List.last(subs).to
    from = {first, 0}
    to = {last, Text.line_len(buf.text, last)}

    # The lines from the first changed to the last, and where each begins in
    # them: a match is cut out by its bytes, since it may begin or end
    # inside a character (between a letter and a combining accent).
    old = Text.slice(buf.text, first, last - first + 1)
    starts = old |> Enum.scan(0, &(byte_size(&1) + 1 + &2)) |> then(&[0 | &1]) |> List.to_tuple()
    old = Enum.join(old, "\n")
    offset = fn {l, byte} -> elem(starts, l - first) + byte end

    {parts, at} =
      Enum.map_reduce(subs, 0, fn %{bytes: {a, b}} = sub, at ->
        {[binary_part(old, at, offset.(a) - at), sub.with], offset.(b)}
      end)

    # the line the last replacement ends in, in the new text
    before_rest = IO.iodata_to_binary(parts)
    landed = first + (before_rest |> String.split("\n") |> length()) - 1
    segment = before_rest <> binary_part(old, at, byte_size(old) - at)

    buf = buf |> edit(id, Edit.new(from, to, segment)) |> end_visual(id)
    buf = set_cursor(buf, id, {landed, Motion.first_nonblank(buf.text, landed)})
    {buf, receipt(message: counted(hits, "substitution", "substitutions", lines))}
  end

  # What a match is replaced with: `&` and `\0` are the match, `\1` to `\9`
  # what a group took, `\r` and `\n` a line break, `\t` a tab, and any
  # other character after a backslash is itself.
  defp replacement(template, sub), do: IO.iodata_to_binary(replacement(template, sub, []))

  defp replacement("", _sub, acc), do: Enum.reverse(acc)

  defp replacement("\\" <> <<c::utf8, rest::binary>>, sub, acc) when c in ?1..?9,
    do: replacement(rest, sub, [Map.get(sub.groups, c - ?0, "") | acc])

  defp replacement("\\0" <> rest, sub, acc), do: replacement(rest, sub, [sub.text | acc])

  defp replacement("\\" <> <<c::utf8, rest::binary>>, sub, acc) when c in [?n, ?r],
    do: replacement(rest, sub, ["\n" | acc])

  defp replacement("\\t" <> rest, sub, acc), do: replacement(rest, sub, ["\t" | acc])

  defp replacement("\\" <> <<c::utf8, rest::binary>>, sub, acc),
    do: replacement(rest, sub, [<<c::utf8>> | acc])

  defp replacement("&" <> rest, sub, acc), do: replacement(rest, sub, [sub.text | acc])

  defp replacement(<<c::utf8, rest::binary>>, sub, acc),
    do: replacement(rest, sub, [<<c::utf8>> | acc])

  defp counted(hits, one, many, lines) do
    "#{hits} #{if hits == 1, do: one, else: many} on #{lines} #{if lines == 1, do: "line", else: "lines"}"
  end

  defp insert_text(buf, id, v, text) do
    {l, c} = v.cursor
    buf = edit(buf, id, Edit.insert({l, c}, text))
    {%{set_cursor(buf, id, Edit.end_of({l, c}, text)) | ai: false}, receipt()}
  end

  defp insert_line_break(buf, id, v) do
    {l, c} = v.cursor
    line = Text.line!(buf.text, l)
    before = String.slice(line, 0, c)
    rest = String.slice(line, c..-1//1)

    kept = if buf.ai, do: String.replace(before, ~r/[ \t]+$/, ""), else: before
    carried = String.replace(rest, ~r/^[ \t]+/, "")
    indent = auto_indent(buf, before)

    from = {l, String.length(kept)}
    to = {l, c + String.length(rest) - String.length(carried)}

    buf =
      buf
      |> edit(id, Edit.new(from, to, "\n" <> indent))
      |> set_cursor(id, {l + 1, String.length(indent)})

    {%{buf | ai: indent != ""}, receipt()}
  end

  # Make the edits of an undo step again, and put the cursor where Vim puts
  # it after a redo.
  #
  # Each edit changes a block of lines. Where the cursor was before the
  # change was first made (`saved`) is the place to go back to if it lies in
  # or beside the topmost block as that block now stands; otherwise the
  # cursor goes to the first line of it that changed, in the column it is
  # in. So redoing most changes puts the cursor where undoing them did, but
  # `dk` redone leaves it on the line above where it was typed (the line it
  # was typed on is gone), and a `:1,2s` typed from far below leaves it on
  # line 1.
  defp replay(buf, id, edits, {saved_line, saved_col} = saved) do
    last = length(edits) - 1

    {buf, {line, col}, _top} =
      edits
      |> Enum.with_index()
      |> Enum.reduce({buf, buf.views[id].cursor, :infinity}, fn {e, i}, {b, pos, topmost} ->
        block = block(b.text, e)
        b = raw_edit(b, e)
        now = Text.slice(b.text, block.first, block.new)
        {pos, topmost} = place(pos, topmost, %{block | new: now}, saved, i == last)
        {b, pos, topmost}
      end)

    # one line below where it was, it goes back to where it was (for `o`)
    line = if saved_line + 1 == line and line > 0, do: line - 1, else: line
    line = min(line, Text.last_line(buf.text))

    cond do
      line == saved_line -> set_cursor(buf, id, {line, saved_col})
      opt(buf, "startofline") -> set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)})
      true -> set_cursor(buf, id, {line, col})
    end
  end

  # The lines an edit replaces, as Vim's undo sees them: whole lines. An
  # edit that takes or puts lines entire (`dd`, a put of lines, `o`) says
  # which, since its positions alone cannot: between two empty lines the
  # start of one is the end of the other. Any other edit changes the lines
  # it reaches into, which stay.
  defp block(text, %{from: from, to: to, text: ins} = e) do
    {l1, _} = Text.clamp(text, from)
    {l2, _} = Text.clamp(text, to)
    breaks = ins |> :binary.matches("\n") |> length()

    case e[:whole] do
      :before ->
        %{first: l1, old: Text.slice(text, l1, l2 - l1), new: breaks}

      :after ->
        %{first: l1 + 1, old: Text.slice(text, l1 + 1, l2 - l1), new: breaks}

      :all ->
        new = if ins == "", do: 0, else: breaks + 1
        %{first: l1, old: Text.slice(text, l1, l2 - l1 + 1), new: new}

      nil ->
        %{first: l1, old: Text.slice(text, l1, l2 - l1 + 1), new: breaks + 1}
    end
  end

  # Where the cursor goes for one block, given where it would go so far and
  # the topmost block seen (`:infinity` when none has placed it yet).
  defp place({_, col} = pos, topmost, %{first: first, old: old, new: new}, saved, last?) do
    {saved_line, _} = saved
    size = length(new)

    cond do
      first >= topmost ->
        {pos, topmost}

      # where the cursor was lies in this block or right beside it
      saved_line >= first - 1 and saved_line <= first + size ->
        {saved, saved_line}

      true ->
        same = new |> Enum.zip(old) |> Enum.take_while(fn {a, b} -> a == b end) |> length()

        cond do
          same == size and topmost == :infinity and last? -> {{first, col}, first}
          same < size -> {{first + same, col}, first + same}
          true -> {pos, topmost}
        end
    end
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

  defp address({:mark, name, off}, v, _l, _last) do
    case v.marks[name] do
      {line, _} -> line + off
      nil -> fail("E20: Mark not set")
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
      group = buf.group || %{session: false, view: id, before: before_change(v), edits: []}
      except = if opts[:map_self], do: nil, else: id

      old = buf.text

      record(
        %{
          buf
          | text: text,
            revision: buf.revision + 1,
            no_lines: false,
            # undoing an edit of whole lines is an edit of the same whole lines
            group: %{group | edits: [{e, Map.merge(inverse, Map.take(e, [:whole]))} | group.edits]},
            views: map_views(buf.views, text, e, except, opts[:affinity] || :right)
        },
        old,
        e.from,
        inverse.text,
        e.text
      )
    end
  end

  # Apply an edit outside any undo group (undo and redo themselves).
  defp raw_edit(buf, e) do
    old = buf.text
    {text, inverse, _stop} = Edit.apply(old, e)

    record(
      %{
        buf
        | text: text,
          revision: buf.revision + 1,
          no_lines: false,
          views: map_views(buf.views, text, e, nil, :right)
      },
      old,
      Text.clamp(old, e.from),
      inverse.text,
      e.text
    )
  end

  # Keep a record of a change for whoever is listening: `removed`, which
  # began at `from` in the text as it was (`old`), gave way to `inserted`.
  defp record(buf, old, {line, _} = from, removed, inserted) do
    {old_lines, _} = span(removed)
    {new_lines, _} = span(inserted)
    last = line + max(old_lines, new_lines)

    touched =
      case buf.touched do
        nil -> {line, last}
        {first, stop} -> {min(first, line), max(stop, last)}
      end

    buf = %{buf | touched: touched}
    if buf.listening, do: keep(buf, old, from, removed, inserted), else: buf
  end

  defp keep(buf, old, {line, col}, removed, inserted) do
    column = old |> Text.line!(line) |> String.slice(0, col) |> byte_size()
    {old_lines, _} = old_end = span(removed)
    {new_lines, _} = new_end = span(inserted)

    change = %{
      tick: changedtick(buf),
      start: {line, column},
      offset: Text.byte_offset(old, line) + column,
      old_end: old_end,
      old_bytes: byte_size(removed),
      new_end: new_end,
      new_bytes: byte_size(inserted),
      first: line,
      last: line + old_lines + 1,
      new_last: line + new_lines + 1,
      text: inserted
    }

    %{buf | changes: [change | buf.changes]}
  end

  # How far a piece of text runs: the line endings in it, and the bytes after
  # the last of them.
  defp span(text) do
    case :binary.split(text, "\n", [:global]) do
      [one] -> {0, byte_size(one)}
      many -> {length(many) - 1, byte_size(List.last(many))}
    end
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

  # A command that sets out to change text is an undo step even when the
  # text comes out the same (`>>` on a line with no indent to lose, `~` on a
  # digit), as it is in Vim: `u` then takes back that step and nothing else.
  defp touch(buf, id) do
    if buf.read_only, do: fail("Buffer is read-only")
    v = buf.views[id]
    group = buf.group || %{session: false, view: id, before: before_change(v), edits: []}
    %{buf | group: Map.put(group, :touched, true)}
  end

  # Where undo puts the cursor back: where it was before the command, which
  # for a change made to a selection is where the selection was started.
  defp before_change(%{visual: %{origin: origin}}), do: origin
  defp before_change(%{cursor: cursor}), do: cursor

  defp begin_session(buf, id) do
    if buf.read_only, do: fail("Buffer is read-only")
    v = buf.views[id]
    group = buf.group || %{session: true, view: id, before: before_change(v), edits: []}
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

  # Nothing was changed, and nothing set out to change anything.
  defp close_group(%{group: %{edits: []} = group} = buf) when not is_map_key(group, :touched),
    do: %{buf | group: nil}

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

  # A key typed in Insert mode that had nothing to do (Backspace at the very
  # start). The receipt says so, and the interpreter leaves it out of what
  # `.` types again. It is not a failure: the keys after it still count.
  defp nothing_typed(buf), do: {buf, receipt(untyped: true)}

  # The indent a new line is given under 'autoindent': as wide as the white
  # space `line` starts with, made of tabs and spaces as 'expandtab' and
  # 'tabstop' say (not a copy of that white space).
  defp auto_indent(buf, line) do
    if opt(buf, "autoindent") do
      tab = max(opt(buf, "tabstop"), 1)
      white = Motion.leading_ws(line)
      {width, _} = Cells.span(white <> "x", String.length(white), tab)
      indent_string(width, buf)
    else
      ""
    end
  end

  # `white` with characters taken off its end until it is no wider than `width`.
  defp drop_to_width(white, width, tab) do
    {now, _} = Cells.span(white <> "x", String.length(white), tab)

    if now > width and white != "",
      do: drop_to_width(String.slice(white, 0..-2//1), width, tab),
      else: white
  end

  # how many columns wide the white space a line starts with is
  defp indent_width(buf, line) do
    white = Motion.leading_ws(line)
    {width, _} = Cells.span(white <> "x", String.length(white), max(opt(buf, "tabstop"), 1))
    width
  end

  # Lines with their indent made over, as Vim's put does with PUT_FIXINDENT:
  # the first line that is not empty is given `width`, and the ones after it
  # keep their indent relative to that one. Empty lines stay empty.
  defp reindent(buf, lines, width) do
    {lines, _diff} =
      Enum.map_reduce(lines, nil, fn
        "", diff ->
          {"", diff}

        line, diff ->
          own = indent_width(buf, line)
          diff = diff || width - own
          {indent_string(max(own + diff, 0), buf) <> String.replace(line, ~r/^[ \t]+/, ""), diff}
      end)

    lines
  end

  defp indent_string(width, buf) do
    tab = max(opt(buf, "tabstop"), 1)

    if opt(buf, "expandtab"),
      do: String.duplicate(" ", width),
      else: String.duplicate("\t", div(width, tab)) <> String.duplicate(" ", rem(width, tab))
  end

  # Take away the white space at the end of the line the cursor is on, when
  # it is an automatic indent with nothing typed after it and the cursor is
  # at the end of it.
  defp drop_auto_indent(%{ai: false} = buf, _id, _cursor), do: buf

  defp drop_auto_indent(buf, id, {l, c}) do
    line = Text.line!(buf.text, l)
    kept = String.replace(line, ~r/[ \t]+$/, "")

    if c >= String.length(line) and kept != line do
      edit(buf, id, Edit.delete({l, String.length(kept)}, {l, String.length(line)}), map_self: true)
    else
      buf
    end
  end

  # How a search pattern takes case: 'ignorecase' and 'smartcase'.
  # A pattern as the options here take it: 'ignorecase' and 'smartcase'
  # (unless `how` says otherwise), 'maxmempattern', and the last thing `:s`
  # put in place, for `~`.
  defp compile(buf, source, how \\ []) do
    VimRegex.compile(
      source,
      Keyword.merge(
        [
          ignorecase: opt(buf, "ignorecase"),
          smartcase: opt(buf, "smartcase"),
          maxmempattern: opt(buf, "maxmempattern"),
          tilde: buf.last_sub
        ],
        how
      )
    )
  end

  @doc """
  What the items of a pattern that ask where they are (`\\%#`, `\\%V`,
  `\\%'m`, `\\%23v`) are measured against in a view: the cursor, the marks,
  the Visual area or the last there was, and how wide a tab is.
  """
  @spec regex_context(t, View.t()) :: VimRegex.context()
  def regex_context(%__MODULE__{} = buf, %View{} = v) do
    tab = opt(buf, "tabstop")
    marks = for {name, pos} <- v.marks, is_binary(name), into: %{}, do: {name, pos}

    VimRegex.context(buf.text, v.cursor,
      tabstop: tab,
      marks: marks,
      visual: visual_area(buf, v, tab),
      interrupt: buf.interrupt
    )
  end

  # the Visual area, or the one `gv` would select again
  defp visual_area(buf, v, tab) do
    area =
      case v do
        %{visual: %{anchor: anchor, type: type}} -> {sort(anchor, v.cursor), type}
        %{marks: %{"<" => from, ">" => to, type: type}} -> {{from, to}, type}
        _ -> nil
      end

    case area do
      nil ->
        nil

      {{from, to}, :block} ->
        # a block is the screen columns between its corners
        {l1, _} = from
        {l2, _} = to
        cols = for {l, c} <- [from, to], do: Cells.want(Text.line!(buf.text, l), c, tab, true) + 1
        {{l1, Enum.min(cols)}, {l2, Enum.max(cols)}, :block}

      {{from, to}, type} ->
        {from, to, type}
    end
  end

  defp motion_ctx(buf, v) do
    %{
      want: v.want,
      top: v.top,
      rows: v.rows,
      tab: opt(buf, "tabstop"),
      so: opt(buf, v, "scrolloff"),
      sol: opt(buf, "startofline"),
      visual: v.visual != nil,
      past_end: v.insert or v.visual != nil,
      regex: regex_context(buf, v)
    }
  end

  # The column on line `l` that the view's wanted screen column lands on.
  defp want_col(buf, v, l), do: Motion.want_col(buf.text, l, v.want, false, opt(buf, "tabstop"))

  # Put the cursor on a line a linewise command leaves it on. Under
  # 'startofline' that is the line's first non-blank; without it the cursor
  # goes to the column it was aiming for before the command (`v` is the view
  # as the command found it). A line number goes on aiming for that column
  # (`keep_want?`); after a delete the cursor aims from where it landed.
  defp rest_on(buf, id, v, l, keep_want?) do
    cond do
      opt(buf, "startofline") -> set_cursor(buf, id, {l, Motion.first_nonblank(buf.text, l)})
      keep_want? -> set_cursor(buf, id, {l, want_col(buf, v, l)}, v.want)
      true -> set_cursor(buf, id, {l, want_col(buf, v, l)})
    end
  end

  # ── views ───────────────────────────────────────────────────────────────

  defp put_view(buf, id, view), do: %{buf | views: Map.put(buf.views, id, view)}

  # `want` is the screen column the cursor aims for when it next moves up or
  # down (or `:eol`). Left out, it is where the cursor now is. In Insert and
  # Visual mode the cursor may rest after the last character of a line.
  defp set_cursor(buf, id, pos, want \\ nil) do
    v = buf.views[id]
    {l, c} = Text.clamp(buf.text, pos, v.insert or v.visual != nil)
    # On a tab the cursor is drawn at the tab's last cell, except in Insert
    # mode and at the near end of a selection, where it is at its first.
    start? = v.insert or (v.visual != nil and {l, c} <= v.visual.anchor)
    want = want || Cells.want(Text.line!(buf.text, l), c, opt(buf, "tabstop"), start?)
    put_view(buf, id, %{v | cursor: {l, c}, want: want})
  end

  defp end_visual(buf, id) do
    case buf.views[id] do
      %{visual: %{type: type, anchor: anchor}} = v ->
        {from, to} = sort(anchor, v.cursor)
        marks = v.marks |> Map.put("<", from) |> Map.put(">", to) |> Map.put(:type, type)
        # out of Visual mode the cursor rests on a character again
        cursor = Text.clamp(buf.text, v.cursor, v.insert)
        put_view(buf, id, %{v | visual: nil, marks: marks, cursor: cursor})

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
    so = min(opt(buf, v, "scrolloff"), div(max(v.rows - 1, 0), 2))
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
    so = min(opt(buf, v, "scrolloff"), div(max(v.rows - 1, 0), 2))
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
        %{v | cursor: {target, want_col(buf, v, target)}}
      end

    put_view(buf, id, v)
  end
end
