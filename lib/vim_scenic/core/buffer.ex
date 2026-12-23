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

  alias VimScenic.Core.{Block, Cells, Edit, Jumps, Marks, Motion, Options, Text, TextObject}
  alias VimScenic.Core.VimRegex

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
              # the screen cell the cursor was last worked out to be in:
              # what `want` becomes when a command says to aim from where
              # the cursor is (see `set_cursor/4`)
              vcol: nil,
              # where the cursor was when that cell was worked out
              vcol_at: nil,
              visual: nil,
              insert: false,
              top: 0,
              left: 0,
              rows: 24,
              cols: 80,
              # the mark `'`, where the cursor was before the last jump: one
              # to a window (the rest of the marks are the buffer's)
              marks: %{"'" => {0, 0}},
              # the jump list (`VimScenic.Core.Jumps`): the places jumps were
              # made from, oldest first, and where in it the window is
              jumps: [],
              jump_idx: 0,
              # where the window is in the buffer's change list
              change_idx: 0,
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
            # What a command changes joins the undo step before it when the
            # command is given as `{:joined, command}`: it came of keys that
            # were not typed (a mapping, a register being run), with no
            # typed key since the step before. Vim ends an undo step when
            # it takes a typed key, not when a command ends.
            joining: false,
            # Where the cursor was, and what the text was, when the last
            # command that did not join began: `{view, cursor, revision}`.
            # Vim takes a typed command and all that a mapping or a register
            # then does as one action, and an undo of what it changed puts
            # the cursor where it was when the action began (before the
            # motions a register began with), as long as nothing else had
            # changed the text by then.
            origin: nil,
            # whether the newest undo step can still be joined: not once
            # there has been an undo or a redo
            undo_open: false,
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
            # An operator was given a jump to a mark with a backtick and the
            # jump failed. Vim is left believing the next operator's motion
            # is such a jump too, so what that one deletes goes to register
            # 1 however small; any other command in between clears it.
            reg_one_left: false,
            # how big the selection of the last Visual operation was: what a
            # count before `v`, `V` or CTRL-V selects again (`resel/3`)
            resel: nil,
            # 'selection' exclusive: whether the last motion of the last
            # selection left its cursor one after the character it went to
            # (Vim's Visual.select_exclu_adj). An operator that ends the
            # selection leaves this as it is, and the next selection begins
            # with it: its first `e`, `f` or `t` then steps back first.
            exclu_adj: false,
            # The buffer's marks (see `VimScenic.Core.Marks`): `a`–`z`; those
            # of `A`–`Z` and `0`–`9` that are in this text; `[` and `]`; `.`,
            # `^` and `"`; and the two ends of the last Visual area as they
            # were left, `<` where it was started and `>` where the cursor
            # was, with its `:type`.
            marks: %{"\"" => {0, 0}},
            # The change list: the places changes were made, oldest first,
            # a hundred at most. A change on the line of the newest place,
            # and near it, takes its place instead of adding one; and only
            # the first change of an undo step may add one (`new_change`).
            changelist: [],
            new_change: false,
            # while an undo step that is one block of lines to Vim is taken
            # back edit by edit, the change list hears nothing: the block is
            # reported once, after
            mute: false,
            # during an undo or a redo: the blocks of lines that are as
            # long after as before, whose turn has not come yet (see
            # `changed_block/2`)
            pending: nil,
            # a block that is being typed into (`I`, `A` or `c` of a
            # blockwise selection): what is typed on its first line goes
            # into its other lines when Insert mode is left
            block_typing: nil,
            # the view whose command is being run: the window the change
            # list counts as the current one
            acting: nil,
            # where the text being typed in Insert mode began (Vim's
            # Insstart), or `:moved` once the cursor has been moved and
            # nothing typed since
            insstart: nil,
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
      globals: Keyword.get(opts, :globals, %{}),
      marks: if(Keyword.get(opts, :read, false), do: read_marks(text), else: %{"\"" => {0, 0}})
    }
  end

  # A text read from a file has the marks Vim gives one: `'[` on its first
  # line and `']` on its last.
  defp read_marks(text),
    do: %{"\"" => {0, 0}, "[" => {0, 0}, "]" => {Text.last_line(text), 0}}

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

  # 'selection'. `exclusive`: the character at the later end of a selection
  # is not part of it. `old`: the cursor does not go past the end of a line
  # while selecting.
  defp exclusive?(buf), do: opt(buf, "selection") == "exclusive"

  # Whether the cursor of a view may rest after the last character of a
  # line: in Insert mode, and in Visual mode unless 'selection' is `old`.
  defp past_end?(buf, v), do: v.insert or (v.visual != nil and one_more?(buf))

  defp one_more?(buf), do: opt(buf, "selection") != "old"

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
    new(text, Keyword.merge([read: true] ++ Map.to_list(format), opts))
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
          %View{
            cursor: v.cursor,
            want: v.want,
            top: v.top,
            left: v.left,
            options: v.options,
            marks: Map.take(v.marks, ["'"]),
            # a window made from another has its jump list
            jumps: v.jumps,
            jump_idx: v.jump_idx,
            change_idx: v.change_idx
          }

        nil ->
          %View{change_idx: length(buf.changelist)}
      end

    # (a window that showed another buffer brings its jump list with it)
    base =
      case opts[:jumps] do
        {jumps, index} -> %{base | jumps: jumps, jump_idx: index}
        nil -> base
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

    # where the cursor was when the buffer was left is its mark `"`
    marks =
      case buf.views[id] do
        %View{cursor: cursor} -> Map.put(buf.marks, "\"", cursor)
        nil -> buf.marks
      end

    %{buf | views: Map.delete(buf.views, id), marks: marks}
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
        marks: Map.merge(buf.marks, Map.take(read_marks(text), ["[", "]"])),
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
  def apply(%__MODULE__{} = buf, id, {:joined, cmd}) do
    {buf, receipt} = command(%{buf | joining: true}, id, cmd)
    {%{buf | joining: false}, receipt}
  end

  # (a command that does not join ends the undo step there was, whether or
  # not it changes anything itself: nothing later joins that step. It is
  # where an action begins.)
  def apply(%__MODULE__{} = buf, id, cmd) do
    origin =
      case buf.views[id] do
        nil -> nil
        v -> {id, before_change(v), buf.revision}
      end

    command(%{buf | undo_open: false, origin: origin}, id, cmd)
  end

  defp command(buf, id, cmd) do
    if is_map_key(buf.views, id) do
      buf = if insert_cmd?(cmd), do: buf, else: close_session(buf)
      before = buf
      had_group? = buf.group != nil

      try do
        top = buf.views[id].top
        inserting? = buf.views[id].insert
        buf = insert_resumed(%{buf | acting: id}, id, cmd)
        {buf, receipt} = run(buf, id, buf.views[id], cmd)
        buf = buf |> insert_started(id, inserting?, cmd) |> check_pcmark(id)
        buf = %{buf | reg_one_left: false, acting: nil}

        buf =
          if not had_group? and buf.group != nil and not buf.group.session,
            do: close_group(buf),
            else: buf

        buf = if scroll_cmd?(cmd), do: buf, else: reveal(buf, id)
        {drop_lead(buf, id, top, cmd), receipt}
      catch
        thrown -> failure(thrown, before, id, cmd)
      end
      |> then(fn {buf, receipt} ->
        now = buf.views[id]
        was = before.views[id]
        moved? = now != nil and now.cursor != was.cursor

        reshaped? =
          now != nil and not moved? and is_map(now.visual) and is_map(was.visual) and
            now.visual.anchor != was.visual.anchor

        {kept_adjust(buf, was, now, cmd), %{receipt | moved: moved?, reshaped: reshaped?}}
      end)
    else
      {buf, receipt(error: "no such view")}
    end
  end

  # What becomes of the selection's `exclu_adj` when the selection ends.
  # Leaving Visual mode clears it (Vim's end_visual_mode). An operator ends
  # the selection without that: it steps the later end of a selection by
  # characters back onto its character, which clears it, and where there
  # is no such end to step back (a selection of one place, lines, a block)
  # it is left as it was.
  #
  # (`D`, `Y`, `C`, `S`, `R`, `I` and `A` take the selection as lines: Vim
  # has made it one by lines before the operator sees it, and nothing is
  # stepped back.)
  defp kept_adjust(buf, %{visual: %{} = visual} = was, %{visual: nil}, cmd) do
    by_lines? =
      match?({:operate, _, :selection_lines, _}, cmd) or match?({:block_insert, _}, cmd)

    kept =
      cmd not in [:visual_end, :visual_escape] and Map.get(visual, :exclu_adj, false) and
        not (visual.type == :char and visual.anchor != was.cursor and not by_lines?)

    %{buf | exclu_adj: kept}
  end

  defp kept_adjust(buf, _was, _now, _cmd), do: buf

  defp failure(thrown, before, id, cmd) do
    case thrown do
      {:buffer_error, message} ->
        left? = match?({:operate, _op, {:motion, {:mark, _name, :exact}}, _count}, cmd)

        before =
          if mark_jump?(cmd),
            do: set_cursor(before, id, before.views[id].cursor),
            else: before

        {%{before | reg_one_left: left?}, receipt(error: message)}

      # the command failed, and the buffer is as the command left it
      {:failed, buf} ->
        {%{check_pcmark(buf, id) | acting: nil, reg_one_left: false}, receipt(error: "")}

      {:failed, buf, message} ->
        {%{check_pcmark(buf, id) | acting: nil, reg_one_left: false}, receipt(error: message)}
    end
  end

  # A jump to a mark, on its own or given to an operator. One that fails
  # still leaves the cursor aiming for the column it is in.
  defp mark_jump?({:move, motion, _count}), do: mark_jump?(motion)
  defp mark_jump?({:operate, _op, {:motion, motion}, _count}), do: mark_jump?(motion)
  defp mark_jump?({:mark, _name, _how}), do: true
  defp mark_jump?({:mark, _name, _how, _keep}), do: true
  defp mark_jump?(_cmd), do: false

  # A view that scrolled by itself starts at the top of a line again.
  defp drop_lead(buf, _id, _top, {:scroll_to_row, _}), do: buf

  defp drop_lead(buf, id, top, _cmd) do
    case buf.views[id] do
      %{top: ^top} -> buf
      %{lead: 0} -> buf
      view -> put_view(buf, id, %{view | lead: 0})
    end
  end

  # Text typed after the cursor was moved in Insert mode is a new stretch of
  # inserted text, which begins where the cursor is.
  defp insert_resumed(%{insstart: :moved} = buf, id, cmd) do
    typing? =
      insert_cmd?(cmd) and cmd != :insert_end and not match?({:insert_move, _}, cmd) and
        not match?({:insert_goto, _}, cmd)

    if typing?, do: %{buf | insstart: buf.views[id].cursor}, else: buf
  end

  defp insert_resumed(buf, _id, _cmd), do: buf

  # Where Insert mode was entered is where the inserted text begins: for a
  # line that was opened, its first column.
  defp insert_started(buf, id, false, cmd) do
    case buf.views[id] do
      %{insert: true, cursor: {l, c}} ->
        opened? = match?({:insert_begin, where} when where in [:open_below, :open_above], cmd)
        %{buf | insstart: {l, if(opened?, do: 0, else: c)}}

      _ ->
        buf
    end
  end

  defp insert_started(buf, _id, _inserting?, _cmd), do: buf

  defp insert_cmd?(cmd) when cmd in @insert_cmds, do: true
  defp insert_cmd?({:insert_text, _}), do: true
  defp insert_cmd?({:insert_register, _, _}), do: true
  defp insert_cmd?({:insert_move, _}), do: true
  defp insert_cmd?({:insert_goto, _}), do: true
  defp insert_cmd?(_), do: false

  defp scroll_cmd?(:escape), do: true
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
        yank: nil,
        # whether the cursor is somewhere else than before the command;
        # whether the other end of the selection is, and the cursor is not
        moved: false,
        reshaped: false,
        # a mark the command set: `{name, {line, column}}`
        mark: nil,
        # a place in the jump list that is in another buffer, to be gone
        # to: `{file, {line, column}, count}`
        go: nil
      },
      Map.new(fields)
    )
  end

  defp fail(message), do: throw({:buffer_error, message})

  # ── movement ────────────────────────────────────────────────────────────

  defp run(buf, id, v, {:move, motion, count}) do
    typed_search? = match?({:typed_search, _, _}, motion)
    jump? = jump?(motion)
    {motion, buf, search} = prepare_motion(buf, v, motion)
    # (with 'selection' exclusive, a motion that takes its last character
    # leaves the cursor after it, and the next one starts from the
    # character again)
    {buf, v, stepped_back?} = unadjust_for_sel(buf, id, v, motion)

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

        {land(buf, id, pos, want), receipt(search: search, error: motion_error(motion))}

      {:ok, %{pos: pos, want: want} = found} ->
        # a jump leaves the mark `'` where it started
        buf = if jump?, do: set_pcmark(buf, id), else: buf

        case adjust_for_sel(buf, id, motion, found) do
          nil -> {land(buf, id, pos, want), receipt(search: search)}
          buf -> {buf, receipt(search: search)}
        end

      # (a word end that is not found leaves the cursor where it was
      # stepped back to, and so do `F` and `T`, and `;` with nothing to
      # repeat. After `f` and `t` Vim steps forward again as it does after
      # a motion: when the cursor is on a character, after where the
      # selection began. So not from the end of the line above, where a
      # step back from the first column went, and not the other end of a
      # selection made backwards, when that was the end stepped back.)
      :error when stepped_back? != false ->
        forward? =
          match?({:find, _, how, _} when how in [:f, :t], motion) or
            match?({:find, _, how} when how in [:f, :t], motion)

        {sl, sc} = v.cursor

        again? =
          forward? and stepped_back? == :cursor and sc < Text.line_len(buf.text, sl) and
            v.visual.anchor < v.cursor

        if again?,
          do: fail(motion_error(motion)),
          else: throw({:failed, buf, motion_error(motion)})

      :error ->
        fail(motion_error(motion))
    end
  end

  # `m`: a mark at the cursor, or at `pos` (`:mark`, a script).
  defp run(buf, id, v, {:set_mark, name}), do: run(buf, id, v, {:set_mark, name, v.cursor})

  defp run(buf, id, v, {:set_mark, name, pos}) do
    name = if name == "`", do: "'", else: name

    cond do
      # (kept even where the cursor is: it is its own previous mark)
      name == "'" ->
        marks = Map.merge(v.marks, %{"'" => pos, "'prev" => pos})

        # (at the cursor it goes on the jump list, as a jump from here would)
        {jumps, index} =
          if pos == v.cursor,
            do: Jumps.push(v.jumps, v.jump_idx, %{at: pos, file: nil}, stack?(buf)),
            else: {v.jumps, v.jump_idx}

        {put_view(buf, id, %{v | marks: marks, jumps: jumps, jump_idx: index}),
         receipt(mark: {name, pos})}

      name in ["[", "]"] or name =~ ~r/^[a-zA-Z0-9]$/ ->
        buf = %{buf | marks: Map.put(buf.marks, name, pos)}
        {forget_saved_mark(buf, name), receipt(mark: {name, pos})}

      # the ends of the Visual area `gv` selects, a characterwise one if
      # there has been none
      name in ["<", ">"] ->
        marks = buf.marks |> Map.put(name, pos) |> Map.put_new(:type, :char)
        {%{buf | marks: marks}, receipt(mark: {name, pos})}

      true ->
        fail("")
    end
  end

  # CTRL-O and CTRL-I: back and forward in the jump list. The first step
  # back from past its newest place is a jump itself: where the cursor is
  # goes on the list.
  defp run(buf, id, v, {:jump, count}) do
    case Jumps.move(v.jumps, v.jump_idx, count, %{at: v.cursor, file: nil}, stack?(buf)) do
      # (the list was tidied all the same)
      {:none, jumps, index, added?} ->
        buf = if added?, do: set_pcmark(buf, id, false), else: buf
        throw({:failed, put_view(buf, id, %{buf.views[id] | jumps: jumps, jump_idx: index})})

      {:ok, place, jumps, index, added?} ->
        buf = if added?, do: set_pcmark(buf, id, false), else: buf
        buf = put_view(buf, id, %{buf.views[id] | jumps: jumps, jump_idx: index})

        case place do
          %{file: nil, at: {l, _} = pos} ->
            # (the window is at the place in its list even when the place
            # is on a line that is no longer there, and cannot be gone to)
            if l > Text.last_line(buf.text),
              do: throw({:failed, buf, "E19: Mark has invalid line number"})

            {set_cursor(buf, id, Text.clamp(buf.text, pos, false)), receipt()}

          # in another buffer: whoever shows buffers goes there
          %{file: file, at: pos} ->
            {buf, receipt(go: {file, pos, count})}
        end
    end
  end

  defp run(buf, id, v, :clear_jumps),
    do: {put_view(buf, id, %{v | jumps: [], jump_idx: 0}), receipt()}

  # `:jumps` tidies the list before it shows it, and the list stays tidied.
  defp run(buf, id, %{cursor: {line, _}} = v, :tidy_jumps) do
    {jumps, index} = Jumps.cleanup(v.jumps, v.jump_idx, line, stack?(buf))
    {put_view(buf, id, %{v | jumps: jumps, jump_idx: index}), receipt()}
  end

  # `g;` and `g,`: back and forward in the change list.
  defp run(buf, id, v, {:change_jump, count}) do
    case Jumps.change(length(buf.changelist), v.change_idx, count) do
      :empty ->
        fail("E664: Changelist is empty")

      :start ->
        fail("E662: At start of changelist")

      :end ->
        fail("E663: At end of changelist")

      {:ok, index} ->
        {l, _} = pos = Enum.at(buf.changelist, index)
        buf = put_view(buf, id, %{v | change_idx: index})

        # (as with the jump list: the window is at the place either way)
        if l > Text.last_line(buf.text),
          do: throw({:failed, buf, "E19: Mark has invalid line number"})

        {set_cursor(buf, id, Text.clamp(buf.text, pos, false)), receipt()}
    end
  end

  # `gi` where nothing can be inserted (in Visual mode, after an operator):
  # all that is left of it is the cursor on the place Insert mode was last
  # left, if it ever was.
  defp run(buf, id, v, :goto_last_insert) do
    case buf.marks["^"] do
      nil ->
        {buf, receipt()}

      {l, c} ->
        l = min(l, Text.last_line(buf.text))
        # (a selection may end after the last character of a line)
        {set_cursor(buf, id, Text.clamp(buf.text, {l, c}, past_end?(buf, v))), receipt()}
    end
  end

  # Keys that are no command, or a command with nothing to do (`.` with
  # nothing to repeat): a command that failed, and nothing else.
  defp run(_buf, _id, _v, :beep), do: fail("")

  # Escape in Normal mode: nothing here, but it is a command, and so ends
  # what one command leaves for the next (`reg_one_left`).
  defp run(buf, _id, _v, :escape), do: {buf, receipt()}

  defp run(buf, _id, _v, {:delete_marks, names}),
    do: {%{buf | marks: Map.drop(buf.marks, names)}, receipt()}

  defp run(buf, id, _v, {:goto, pos}), do: {set_cursor(buf, id, pos), receipt()}

  # A click while inserting: the caret moves and the insert goes on, as it
  # does for the arrow keys. The caret may sit after the last character.
  defp run(buf, id, v, {:insert_goto, pos}),
    do: {buf |> insert_stopped(v.cursor) |> set_cursor(id, pos), receipt()}

  # `:42`, `:$`, `:.+3`
  defp run(buf, id, v, {:goto_line, addr}) do
    last = Text.last_line(buf.text)
    line = addr |> address(all_marks(buf, v), elem(v.cursor, 0), last) |> max(0) |> min(last)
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

  # A yank into the black hole yanks nothing: the cursor goes where a yank
  # leaves it, and the marks `[` and `]` stay as they were.
  defp run(buf, id, v, {:operate, :yank_away, target, count}) do
    {yanked, receipt} = run(buf, id, v, {:operate, :yank, target, count})
    marks = yanked.marks |> Map.drop(["[", "]"]) |> Map.merge(Map.take(buf.marks, ["[", "]"]))
    {%{yanked | marks: marks}, receipt}
  end

  # In Select mode a selection of lines is operated on as the characters
  # of those lines: from the first column of its first line to the end of
  # its last, where a selection takes the line break with it. (What `gv`
  # selects again is the lines.)
  defp run(
         buf,
         id,
         %{visual: %{type: :line, anchor: {al, _}} = visual} = v,
         {:operate, op, :selection_chars, count}
       ) do
    buf = remember_visual(buf, id)
    {cl, _} = v.cursor
    len = &Text.line_len(buf.text, &1)
    {anchor, cursor} = if al <= cl, do: {{al, 0}, {cl, len.(cl)}}, else: {{al, len.(al)}, {cl, 0}}
    visual = Map.merge(visual, %{type: :char, anchor: anchor, remembered: true, whole: true})
    v = %{v | visual: visual, cursor: cursor}
    buf = buf |> put_view(id, v) |> resel(v, :selection)
    run(buf, id, v, {:operate, op, :selection_chars, count})
  end

  defp run(buf, id, v, {:operate, op, target, count}) do
    reg_one = reg_one?(target) or buf.reg_one_left
    jump? = jump_target?(target)

    # the Visual area is the one the operator is given, as it was before
    # the text changed
    {buf, target} =
      case {target, v.visual} do
        {:selection_chars, %{remembered: true, type: :char}} -> {buf, :selection}
        {:selection_chars, _} -> {buf |> remember_visual(id) |> resel(v, :selection), :selection}
        _ -> {buf |> remember_visual(id) |> resel(v, target), target}
      end

    # (`D` and `C` of a block take it to the end of every line, and that is
    # the area `gv` selects again)
    buf =
      if target == :selection_eol and is_map_key(buf.marks, :want),
        do: %{buf | marks: Map.put(buf.marks, :want, :eol)},
        else: buf

    {target, buf, search} = prepare_target(buf, v, op, target)

    {buf, receipt} =
      case region(buf, v, op, target, count) do
        {:ok, region} ->
          buf = if jump?, do: set_pcmark(buf, id), else: buf
          {after_op, receipt} = operate(buf, id, v, op, target, region, count)
          {operated(after_op, buf, op, region), receipt}

        # a motion that fell short calls the operator off, and the cursor
        # stays where the motion left it
        {:moved, pos, want} ->
          # (a block that is looked for and not found is a jump all the same)
          buf = if jump? and match?({:object, _}, target), do: set_pcmark(buf, id), else: buf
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

  defp run(buf, id, v, {:paste, where, register, count}) do
    buf = resel(buf, v, :selection)
    # (`zp` and `zP`: a block goes in without spaces after its lines)
    {where, register} =
      case where do
        :after_inner -> {:after, register && Map.put(register, :inner, true)}
        :before_inner -> {:before, register && Map.put(register, :inner, true)}
        where -> {where, register}
      end

    lines_before = buf.text.count
    none_before? = buf.no_lines
    {buf, receipt} = paste(remember_visual(buf, id), id, v, where, register, count)

    # a put over a selection leaves the Visual area on what was put
    buf =
      case {v.visual, buf.marks} do
        {%{}, %{"[" => start, "]" => {sl, sc} = stop}} ->
          # (where the selection does not take its last character, the
          # area ends one after what was put)
          # (when every line was selected, or the text had no lines as
          # it was, Vim steps on while the empty line that is left is still
          # there: the area then ends after the last line)
          all? =
            none_before? or
              (match?(%{type: :line}, v.visual) and
                 sort(elem(v.visual.anchor, 0), elem(v.cursor, 0)) == {0, lines_before - 1})

          stop =
            cond do
              not exclusive?(buf) ->
                stop

              sc < Text.line_len(buf.text, sl) ->
                {sl, sc + 1}

              sl < Text.last_line(buf.text) + if(all? and register != nil, do: 1, else: 0) ->
                {sl + 1, 0}

              true ->
                stop
            end

          %{buf | marks: Map.merge(buf.marks, %{"<" => start, ">" => stop})}

        _ ->
          buf
      end

    {buf, receipt}
  end

  defp run(buf, id, v, {:replace_char, char, count}) do
    n = count || 1
    {l, c} = v.cursor
    if c + n > Text.line_len(buf.text, l), do: fail("")

    buf = buf |> touch(id) |> edit(id, Edit.new({l, c}, {l, c + n}, String.duplicate(char, n)))
    buf = buf |> op_marks({l, c}, {l, c + n - 1}) |> put_mark(".", {l, c + n - 1})
    {set_cursor(buf, id, {l, c + n - 1}), receipt()}
  end

  defp run(buf, id, v, {:toggle_case, count}) do
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)
    if len == 0, do: fail("")
    stop = min(c + (count || 1), len)
    swapped = buf.text |> Text.range({l, c}, {l, stop}) |> swap_case()

    revision = buf.revision
    buf = buf |> touch(id) |> edit(id, Edit.new({l, c}, {l, stop}, swapped))
    # (`]` is the column before the one the cursor ends in, which at the end
    # of the line is the last but one)
    buf =
      if buf.revision != revision,
        do: op_marks(buf, {l, c}, {l, max(min(stop, len - 1) - 1, 0)}),
        else: buf

    {set_cursor(buf, id, {l, min(stop, len - 1)}), receipt()}
  end

  # `J`. Two lines unless the count says more; a count that asks for more
  # lines than there are joins those there are, and one that is left with
  # the cursor's line alone joins nothing and goes to its first column.
  defp run(buf, id, v, {:join, count}) do
    buf = resel(buf, v, :selection)
    before = buf
    last = Text.last_line(buf.text)

    {first, times} =
      case v.visual do
        # (the lines of the selection as an operator takes it: with
        # 'selection' exclusive or old, not the line it only begins)
        %{} ->
          {:ok, r} = region(buf, v, :join, :selection, nil)
          {l1, l2} = region_lines(r)
          {l1, if(l1 >= last, do: :none, else: max(l2 - l1, 1))}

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
      throw({:failed, buf |> end_visual(id) |> set_cursor(id, start)})
    end

    {joined, col, parts} = buf.text |> Text.slice(first, times + 1) |> join_lines()
    stop = {first + times, Text.line_len(buf.text, first + times)}
    first_len = Text.line_len(buf.text, first)

    # the marks of each line joined on go with its text to the first line
    moved = fn marks ->
      parts
      |> Enum.with_index(1)
      |> Enum.reverse()
      |> Enum.reduce(marks, fn {{at, spaces, lead}, t}, marks ->
        Marks.joined(marks, first + t, -t, at - (lead - spaces), lead - spaces)
      end)
      |> Marks.deleted(first + 1, first + times)
    end

    buf =
      buf
      |> remember_visual(id)
      |> touch(id)
      # (Vim reports the change at the end of the first line, and then on
      # the line that was joined on and is gone)
      |> edit(id, Edit.new({first, 0}, stop, joined),
        marks: moved,
        changes: [{first, first_len}] ++ if(times > 0, do: [{first + 1, 0}], else: [])
      )
      |> op_marks({first, first_len}, {first, String.length(joined)})

    # (Vim writes the joined line back even when it is the line it read:
    # a buffer that had no lines has one from then on)
    buf = %{buf | no_lines: false}

    # a count cut down to the lines there were is the count `.` repeats
    redo = if v.visual == nil and count != nil and times + 1 != count, do: {:join, times + 1}
    buf = buf |> end_visual(id) |> set_cursor(id, {first, col})

    # (Over a block Vim sent the cursor to the block's corners by their
    # screen columns first, and the join reports its change at the end of
    # the first line, after the cursor: a cursor that ends where it was
    # before the join is still taken to be in the corner's cell. That is
    # so when the lines joined on were the last of the text. Otherwise
    # Vim deletes them with its cursor on them, which is a change at the
    # cursor, and the cell is worked out again.)
    buf =
      with %{type: :block} <- v.visual,
           true <- first + times == last,
           {:ok, %{kind: :block} = r} <- region(before, v, :join, :selection, nil),
           true <- elem(r.start, 1) < first_len,
           %{cursor: cursor} = now when cursor == v.cursor <- buf.views[id],
           cell when is_integer(cell) <- block_cell(before, v, r) do
        put_view(buf, id, %{now | want: cell, vcol: cell})
      else
        _ -> buf
      end

    {buf, receipt(redo: redo)}
  end

  # ── undo ────────────────────────────────────────────────────────────────

  # With nothing to undo the cursor stays, but from then on aims for the
  # column it is in.
  defp run(%{undo: []} = buf, id, v, {:undo, _count}),
    do: {set_cursor(buf, id, v.cursor), receipt(error: "Already at oldest change")}

  defp run(%{redo: []} = buf, id, v, {:redo, _count}),
    do: {set_cursor(buf, id, v.cursor), receipt(error: "Already at newest change")}

  defp run(buf, id, v, {:undo, count}) do
    # (An undo that comes of a mapping or a register, after changes that
    # came of it too, takes those changes back and no more, whatever its
    # count: Vim then does as vi did.)
    count = if buf.joining and buf.undo_open, do: 1, else: count

    # (a count of more steps than there are takes back those there are, and
    # is then a command that failed: what was to come after it is dropped)
    if count != nil and count > length(buf.undo) do
      {done, _} = run(buf, id, buf.views[id], {:undo, length(buf.undo)})
      throw({:failed, done})
    end

    done =
      Enum.reduce(1..(count || 1), buf, fn _, b ->
        case b.undo do
          [] ->
            b

          [entry | rest] ->
            was_empty = b.no_lines
            {b, marks} = begin_undo(b, id)

            # (the commands that joined the step are taken back with it,
            # the last of them first)
            b =
              [entry | Map.get(entry, :joined, [])]
              |> Enum.reverse()
              |> Enum.reduce(%{b | pending: {:undo, []}}, &undo_part(&2, id, &1))

            b = %{flush_pending(b) | pending: nil}
            {b, entry} = end_undo(b, entry, marks)
            {b, entry} = emptied(b, entry, was_empty)
            # the cursor goes back to where it was before the change was made
            b = %{b | undo: rest, redo: [entry | b.redo], undo_open: false, origin: nil}
            set_cursor(b, id, entry.before)
        end
      end)

    {if(done.undo == buf.undo, do: done, else: stale_cell(done, id, v)), receipt()}
  end

  defp run(buf, id, v, {:redo, count}) do
    if count != nil and count > length(buf.redo) do
      {done, _} = run(buf, id, buf.views[id], {:redo, length(buf.redo)})
      throw({:failed, done})
    end

    done =
      Enum.reduce(1..(count || 1), buf, fn _, b ->
        case b.redo do
          [] ->
            b

          [entry | rest] ->
            was_empty = b.no_lines
            {b, marks} = begin_undo(b, id)
            parts = [entry | Map.get(entry, :joined, [])]
            final = length(parts) - 1

            # (where no line of the step is the one the cursor was on
            # before the change, the cursor goes to the screen column it is
            # in now, on the first changed line: Vim's beginline() without
            # 'startofline')
            {at_l, at_c} = b.views[id].cursor
            cell = Cells.want(Text.line!(b.text, at_l), at_c, opt(b, "tabstop"), false)

            # (the cursor is placed once, for all that the step changed,
            # by where it was before the first of it)
            {b, {pos, _topmost}} =
              parts
              |> Enum.with_index()
              |> Enum.reduce(
                {%{b | pending: {:redo, []}}, {b.views[id].cursor, :infinity}},
                fn {part, i}, {b, placed} ->
                  redo_part(b, id, part, entry.before, placed, i == final)
                end
              )

            b = %{flush_pending(b) | pending: nil}
            b = replayed(b, id, pos, entry.before, cell)
            {b, entry} = end_undo(b, entry, marks)
            {b, entry} = emptied(b, entry, was_empty)
            %{b | redo: rest, undo: [entry | b.undo], undo_open: false, origin: nil}
        end
      end)

    {if(done.redo == buf.redo, do: done, else: stale_cell(done, id, v)), receipt()}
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

        # `gi`: where Insert mode was last left, if anywhere
        :last_insert ->
          case buf.marks["^"] do
            nil ->
              set_cursor(buf, id, {l, c})

            {ml, mc} ->
              ml = min(ml, Text.last_line(buf.text))
              set_cursor(buf, id, {ml, min(mc, Text.line_len(buf.text, ml))})
          end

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
        join = Edit.delete({l - 1, prev}, {l, 0})

        # (on the line the typing began on, Vim keeps this line for undo and
        # then the two it joins: an undo gives the two back and then this
        # one, a redo the other way round. See `undo_edit/4`.)
        join = if match?({^l, _}, buf.insstart), do: Map.put(join, :began, l), else: join
        buf = edit(buf, id, join)

        # the text being typed now begins at the end of the line above, if
        # it began on this one
        insstart =
          case buf.insstart do
            {^l, _} -> {l - 1, prev}
            other -> other
          end

        {%{set_cursor(buf, id, {l - 1, prev}) | ai: false, insstart: insstart}, receipt()}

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

      # (`kept`: Vim keeps the two lines for undo before it joins them)
      l < Text.last_line(buf.text) ->
        join = Map.put(Edit.delete({l, len}, {l + 1, 0}), :kept, true)
        {%{edit(buf, id, join) | ai: false}, receipt()}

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
    buf = insert_stopped(buf, v.cursor)
    {%{set_cursor(buf, id, {l, Text.line_len(buf.text, l)}, :eol) | ai: false}, receipt()}
  end

  # Moving the cursor ends the typing of one stretch of text. An automatic
  # indent that was not typed after is taken away when the line is left.
  defp run(buf, id, v, {:insert_move, motion}) do
    ctx = %{(buf |> motion_ctx(v)) | past_end: true, visual: false}

    case Motion.resolve(buf.text, v.cursor, motion, 1, ctx) do
      {:ok, %{pos: {tl, _} = pos, want: want}} ->
        {l, _} = v.cursor
        buf = insert_stopped(buf, v.cursor)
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
    # (In the first column the cursor does not step back, but on a tab Vim
    # works its cell out again all the same, as Normal mode has it.)
    want = if dropped.revision != buf.revision, do: v.want
    # the text typed is from where it began to where the cursor is, which is
    # also where Insert mode was left (the mark `^`)
    dropped = dropped |> insert_stopped({l, c}) |> put_mark("^", {l, c})
    buf = put_view(dropped, id, %{dropped.views[id] | insert: false})
    buf = set_cursor(buf, id, {l, max(c - 1, 0)}, want)
    buf = block_typed(buf, id)
    {close_group(%{buf | ai: false, insstart: nil}), receipt()}
  end

  # ── visual mode ─────────────────────────────────────────────────────────

  # A count before `v`, `V` or CTRL-V. After an operation on a selection it
  # selects as much text again as that selection held, `count` times, of
  # the kind that selection was (whichever of the three keys is typed).
  # Before any, it selects `count` characters, or `count` lines.
  defp run(buf, id, v, {:visual_begin, type, count}) when is_integer(count) and count > 0 do
    case buf.resel do
      nil ->
        {buf, _} = run(buf, id, v, {:visual_begin, type})

        # (a selection that does not take the character under the cursor
        # goes one further, to hold as many)
        steps = if type != :line and exclusive?(buf), do: count, else: count - 1

        buf =
          if steps > 0 do
            motion = if type == :line, do: :down, else: :right

            try do
              elem(run(buf, id, buf.views[id], {:move, motion, steps}), 0)
            catch
              {:buffer_error, _} -> buf
              {:failed, moved} -> moved
              {:failed, moved, _} -> moved
            end
          else
            buf
          end

        {buf, receipt()}

      %{type: kind, vcol: vcol, lines: lines} ->
        tab = max(opt(buf, "tabstop"), 1)
        {l, c} = v.cursor
        last = Text.last_line(buf.text)
        bottom = if kind != :char or lines > 1, do: min(l + lines * count - 1, last), else: l
        line = Text.line!(buf.text, bottom)
        visual = %{type: kind, anchor: v.cursor, origin: v.cursor}
        # (what the last selection left of `exclu_adj` is not cleared here)
        visual = if buf.exclu_adj, do: Map.put(visual, :exclu_adj, true), else: visual
        buf = put_view(buf, id, %{v | visual: visual})
        here = Text.line!(buf.text, l)

        buf =
          cond do
            vcol == :eol ->
              set_cursor(buf, id, {bottom, String.length(line)}, :eol)

            kind == :line ->
              set_cursor(buf, id, {bottom, c})

            # so many screen columns on from the cell Vim knows the cursor
            # to be in (on a tab its last, as a rule), unless a selection
            # by characters of several lines gives the column itself
            true ->
              from =
                if kind == :char and lines > 1,
                  do: nil,
                  else: v.vcol || Cells.want(here, c, tab, false)

              one = if exclusive?(buf), do: 0, else: 1
              want = if from, do: from + vcol * count - one, else: vcol
              # (a block goes on aiming for that column; the others for
              # the one the cursor came to)
              keep = if kind == :block, do: want
              set_cursor(buf, id, {bottom, Block.column(line, want, tab, one_more?(buf))}, keep)
          end

        {buf, receipt(visual: kind)}
    end
  end

  defp run(buf, id, v, {:visual_begin, type, _count}), do: run(buf, id, v, {:visual_begin, type})

  defp run(buf, id, v, {:visual_begin, type}) do
    # `origin` is where the cursor stood when the selection was started:
    # undoing whatever is done with the selection puts it back there
    visual = %{type: type, anchor: v.cursor, origin: v.cursor}

    # (Vim clears what the last selection left of `exclu_adj` here, but
    # not for a selection by characters or a block when 'selection' is
    # exclusive)
    visual =
      if buf.exclu_adj and type != :line and exclusive?(buf),
        do: Map.put(visual, :exclu_adj, true),
        else: visual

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

  # Escape. As `:visual_end`, and the column the cursor aims for is the
  # one it is in: after `$` it no longer goes to the end of every line.
  # (Leaving with `v`, `V` or CTRL-V keeps the column aimed for.)
  defp run(buf, id, v, :visual_escape) do
    buf = end_visual(buf, id)
    now = buf.views[id]
    {l, c} = now.cursor

    # (the cell as last worked out, where the cursor stayed; else the one
    # it is in now, in Normal mode)
    want =
      if now.cursor == v.cursor and is_integer(v.vcol),
        do: v.vcol,
        else: Cells.want(Text.line!(buf.text, l), c, opt(buf, "tabstop"), false)

    {put_view(buf, id, %{now | want: want, vcol: want}), receipt()}
  end

  # `r` over a selection: every character of it becomes the one typed.
  defp run(buf, id, %{visual: %{}} = v, {:visual_replace, char}) do
    buf = buf |> remember_visual(id) |> resel(v, :selection)
    {:ok, r} = region(buf, v, :replace, :selection, nil)

    case r do
      %{kind: :block} ->
        made = fn line, bd, _l -> block_replace_line(line, bd, char, r) || line end
        {l1, c1} = r.start
        prep = [is_del: true, op: :replace]
        lines = Text.last_line(buf.text)
        tab = max(opt(buf, "tabstop"), 1)

        # (A line break: every line with text in the block is broken in
        # two. Vim moves the marks below each new line down, from the line
        # after the next: a mark on the line right under a broken one
        # stays, and is on the new line.)
        marks =
          if char in ["\r", "\n"] do
            broken =
              for l <- r.l1..r.l2,
                  Block.prep(Text.line!(buf.text, l), r.left, r.right, tab, prep).textlen != 0,
                  do: l

            fn marks ->
              broken
              |> Enum.with_index()
              |> Enum.reduce(marks, fn {l, done}, marks -> Marks.added(marks, l + done + 2, 1) end)
            end
          end

        buf = buf |> end_visual(id) |> block_edit(id, r, prep, [{l1, c1}], made, marks)
        # (a line break adds a line for every line that had text in the block)
        {l2, c2} = r.stop
        buf = op_marks(buf, r.start, {l2 + Text.last_line(buf.text) - lines, c2})
        {set_cursor(buf, id, r.start), receipt()}

      # every character from the first to the last; a line break stays
      _ ->
        {from, to} =
          case r do
            %{kind: :line, l1: l1, l2: l2} -> {{l1, 0}, {l2, Text.line_len(buf.text, l2)}}
            %{kind: :char, from: from, to: to} -> {from, to}
          end

        old = Text.range(buf.text, from, to)
        new = String.replace(old, ~r/[^\n]/u, char)

        last =
          if r.kind == :line,
            do: {r.l2, last_col(buf.text, r.l2)},
            else: r[:stop] || back(buf.text, to)

        buf = buf |> end_visual(id) |> touch(id)
        buf = %{buf | group: Map.put_new(buf.group, :span, {elem(from, 0), elem(last, 0)})}
        buf = edit(buf, id, Edit.new(from, to, new), changes: [from])
        buf = op_marks(buf, from, last)
        {set_cursor(buf, id, from), receipt()}
    end
  end

  # `I` and `A` on a blockwise selection: what is typed on its first line
  # goes in at the left edge of every line of it, or after the right edge
  # (Vim's op_insert). On any other selection they type before its first
  # line and after its last.
  defp run(buf, id, %{visual: %{type: :block}} = v, {:block_insert, kind}) do
    buf = buf |> remember_visual(id) |> resel(v, :selection)
    r = block_region(buf, v, false)
    tab = max(opt(buf, "tabstop"), 1)
    {l1, c1} = r.start
    line = Text.line!(buf.text, l1)
    op = if kind == :insert, do: :insert, else: :append
    bd = Block.prep(line, r.left, r.right, tab, is_del: true, op: op)
    pre_textlen = String.length(line) - bd.textcol - if(kind == :append, do: bd.textlen, else: 0)
    buf = buf |> end_visual(id) |> begin_session(id)

    {buf, bd} =
      case kind do
        :insert ->
          {set_cursor(buf, id, {l1, c1}), bd}

        # after the block; a first line that is too short is made longer
        :append ->
          c = min(String.length(line), max(c1, bd.textcol + bd.textlen))

          if bd.short? and not r.dollar do
            pad = String.duplicate(" ", bd.endspaces)
            # (Vim types the spaces one by one: the last is the place it reports)
            at = [{l1, c + bd.endspaces - 1}]
            buf = edit(buf, id, Edit.insert({l1, c}, pad), map_self: true, changes: at)

            {set_cursor(buf, id, {l1, c + bd.endspaces}),
             %{bd | textlen: bd.textlen + bd.endspaces}}
          else
            {set_cursor(buf, id, {l1, c}), bd}
          end
      end

    typing = %{kind: kind, view: id, r: r, bd: bd, pre_textlen: pre_textlen}
    {%{buf | block_typing: typing}, receipt()}
  end

  defp run(buf, id, %{visual: %{anchor: {al, _}}} = v, {:block_insert, kind}) do
    tab = max(opt(buf, "tabstop"), 1)
    # (the selection is taken by lines: the end it was started at counts
    # from its first column, and the cursor's end from where the cursor is)
    {{l1, c1} = start, {l2, c2} = stop} = sort({al, 0}, v.cursor)

    buf =
      buf
      |> remember_visual(id)
      |> resel(v, :selection_lines)
      |> end_visual(id)
      |> begin_session(id)

    at =
      case kind do
        :insert ->
          start

        # at its end, and past the character there when that is another
        # screen column than the one the selection begins in (Vim compares
        # the two columns, and for a selection of several lines the first
        # is column 0)
        :append ->
          line = Text.line!(buf.text, l2)
          {_, last_cell} = Cells.span(line, c2, tab)

          first_cell =
            if l1 == l2, do: elem(Cells.span(Text.line!(buf.text, l1), c1, tab), 0), else: 0

          cond do
            # (after `$` Vim has not worked the two columns out, and takes
            # them for the same: it types before the last character)
            v.want == :eol -> {l2, max(min(c2, String.length(line) - 1), 0)}
            line != "" and first_cell != last_cell -> {l2, c2 + 1}
            true -> stop
          end
      end

    {set_cursor(buf, id, at), receipt()}
  end

  # `:` over a selection: the cursor goes to where the selection begins
  # (its upper left corner, for a block), as it does for any operator.
  defp run(buf, id, %{visual: %{anchor: {al, _} = anchor, type: type}} = v, :visual_colon) do
    start =
      case type do
        :block -> block_region(buf, v, false).start
        :line -> min({al, 0}, v.cursor)
        :char -> min(anchor, v.cursor)
      end

    {buf |> resel(v, :selection) |> end_visual(id) |> set_cursor(id, start), receipt()}
  end

  defp run(buf, _id, _v, :visual_colon), do: {buf, receipt()}

  # `O`: of a block, the other corner on the same line (Vim's
  # v_swap_corners); of any other selection, its other end.
  defp run(buf, id, %{visual: %{type: :block} = vis} = v, :visual_swap_side) do
    tab = max(opt(buf, "tabstop"), 1)
    {al, ac} = vis.anchor
    {cl, cc} = v.cursor
    anchor_cells = Cells.span(Text.line!(buf.text, al), ac, tab)
    cursor_cells = Cells.span(Text.line!(buf.text, cl), cc, tab)

    {left, right} =
      if vis.anchor <= v.cursor,
        do: block_cols(buf, anchor_cells, cursor_cells),
        else: block_cols(buf, cursor_cells, anchor_cells)

    at = fn l, vcol -> {l, Block.column(Text.line!(buf.text, l), vcol, tab, one_more?(buf))} end
    # ('selection' exclusive: the lower right corner is one column further,
    # since its column is not taken)
    excl = fn lower? -> if lower? and exclusive?(buf), do: 1, else: 0 end
    to_right = right + excl.(cl >= al)

    # the cursor goes to the right edge, or, when it is there, to the left
    {anchor, cursor, want} =
      if at.(cl, to_right) == v.cursor,
        do: {at.(al, right + excl.(cl <= al)), at.(cl, left), left},
        else: {at.(al, left), at.(cl, to_right), to_right}

    buf = put_view(buf, id, %{v | visual: %{vis | anchor: anchor}})
    # (Vim puts the cursor there by its screen column, and so works out
    # again which cell of a tab it is in, also where it did not move)
    {set_cursor(buf, id, cursor, want, true), receipt()}
  end

  defp run(buf, id, v, :visual_swap_side), do: run(buf, id, v, :visual_swap)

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
    last = Text.last_line(buf.text)
    before = buf.marks

    # (with a selection under way, it becomes the one remembered: `gv`
    # then goes back and forth between the two)
    buf = if v.visual != nil and is_map_key(before, "<"), do: remember_visual(buf, id), else: buf
    v = buf.views[id]

    case before do
      # from where the selection was started to where its cursor was
      %{"<" => {l, _} = from, ">" => to, :type => type} = marks when l <= last ->
        # (`gv` does not clear what the last selection left of `exclu_adj`)
        carried =
          if v.visual == nil and buf.exclu_adj,
            do: %{exclu_adj: true},
            else: Map.take(v.visual || %{}, [:exclu_adj])

        buf =
          put_view(buf, id, %{
            v
            | visual:
                Map.merge(carried, %{
                  type: type,
                  anchor: Text.clamp(buf.text, from, one_more?(buf)),
                  origin: v.cursor
                })
          })

        # (a block that reached to the end of every line does so again)
        want = if type == :block and marks[:want] == :eol, do: :eol

        # the interpreter is told which kind of selection it is now in
        {set_cursor(buf, id, to, want), receipt(visual: type)}

      _ ->
        fail("")
    end
  end

  defp run(buf, id, v, {:visual_object, object}), do: run(buf, id, v, {:visual_object, object, nil})

  # An object typed over a selection: it takes the object, or grows by one
  # when it holds one already. The interpreter is told which kind of
  # selection it is in now.
  defp run(buf, id, %{visual: visual} = v, {:visual_object, object, count}) when visual != nil do
    # (a block object looked for from a selection that has not grown yet is
    # a jump, as it is for an operator)
    buf =
      if jump_target?({:object, object}) and visual.anchor == v.cursor,
        do: set_pcmark(buf, id),
        else: buf

    v = buf.views[id]
    {_scope, key} = object
    excl? = exclusive?(buf)
    as_it_was = v

    # ('selection' exclusive: the cursor is after the last character of the
    # selection, and a word or a quoted string is looked for from that
    # character; of a selection made backwards, a quoted string from the
    # character before its other end)
    {v, visual} =
      cond do
        not excl? or key == "p" or is_map_key(TextObject.brackets(), key) ->
          {v, visual}

        # (a quoted string is looked for in one line: over a selection of
        # more Vim gives up before it steps anything back)
        key in ["\"", "'", "`"] and elem(visual.anchor, 0) != elem(v.cursor, 0) ->
          {v, visual}

        # (a quoted string is still looked for from the column the cursor
        # was in before it stepped back: Vim reads that column first)
        visual.anchor < v.cursor ->
          {%{v | cursor: before_place(buf.text, v.cursor)},
           Map.put(visual, :col_start, elem(v.cursor, 1))}

        # (a quoted string, over a selection made backwards: Vim steps the
        # other end back, and then takes the selection as one made
        # forwards, unless that leaves it with nothing)
        v.cursor < visual.anchor and key not in ["w", "W"] ->
          back = before_place(buf.text, visual.anchor)

          from = elem(v.cursor, 1)

          if back == v.cursor,
            do: {v, visual |> Map.put(:anchor, back) |> Map.put(:col_start, from)},
            else:
              {%{v | cursor: back},
               visual |> Map.put(:anchor, v.cursor) |> Map.put(:col_start, from)}

        true ->
          {v, visual}
      end

    forward? = visual.anchor <= v.cursor

    case TextObject.select(buf.text, v.cursor, visual, object, count || 1) do
      {:ok, %{start: start, cursor: cursor, type: type} = found} ->
        type =
          cond do
            type == :keep ->
              visual.type

            # (a word or a quoted string makes a selection of lines one of
            # characters, and leaves a block a block)
            type == :char and visual.type == :block and key != "p" and
                not is_map_key(TextObject.brackets(), key) ->
              :block

            true ->
              type
          end

        visual = %{visual | type: type, anchor: start || visual.anchor}

        visual =
          if Map.get(found, :stepped_back, false),
            do: Map.put(visual, :exclu_adj, false),
            else: visual

        visual = Map.delete(visual, :col_start)

        # (words that end with a line break end before the next line)
        whole? = Map.get(found, :kind) != :exclusive

        # (... and is left after the last character of what was found)
        cursor =
          cond do
            not excl? or key == "p" ->
              cursor

            # (what is in brackets that ends with a line break has the
            # cursor after the end of the line already)
            is_map_key(TextObject.brackets(), key) ->
              {cl, cc} = cursor
              if cc >= Text.line_len(buf.text, cl), do: cursor, else: after_place(buf.text, cursor)

            key in ["w", "W"] and whole? and visual.anchor <= cursor ->
              after_place(buf.text, cursor)

            key not in ["w", "W"] and forward? ->
              after_place(buf.text, cursor)

            true ->
              cursor
          end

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

      # (a quoted string that is not found leaves the selection as it was,
      # except that one made backwards has its other end one character
      # back and the cursor one on: Vim puts back only the cursor. A word
      # leaves the cursor on the character it was looked for from.)
      :error when key not in ["w", "W"] ->
        quoted? = key != "p" and not is_map_key(TextObject.brackets(), key)
        was = as_it_was

        # (the one case Vim does not put back: a selection made backwards
        # over two characters is left as one made forwards)
        # (a quoted string is looked for in one line only: a selection
        # of more lines is given up at once)
        flipped? =
          excl? and quoted? and was.cursor < was.visual.anchor and
            elem(was.cursor, 0) == elem(was.visual.anchor, 0) and
            before_place(buf.text, was.visual.anchor) == was.cursor

        buf =
          if flipped? do
            buf
            |> put_view(id, %{was | visual: %{was.visual | anchor: was.cursor}})
            |> set_cursor(id, after_place(buf.text, was.cursor))
          else
            buf |> put_view(id, was) |> set_cursor(id, was.cursor)
          end

        {buf, receipt(error: "")}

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
      hits == 0 and "e" in flags ->
        {buf, receipt()}

      hits == 0 ->
        fail("E486: Pattern not found: #{source}")

      count? ->
        {buf, receipt(message: counted(hits, "match", "matches", lines))}

      true ->
        {l1, l2} = line_range(buf, v, range)
        # `:s` is a jump; the marks `[` and `]` are the lines it was given
        {buf, receipt} = buf |> set_pcmark(id) |> substituted(id, subs, hits, lines)
        {op_marks(buf, {l1, 0}, {min(l2, Text.last_line(buf.text)), 0}), receipt}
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

  # A jump to a mark is a motion to where the mark is: `'x` to its line,
  # `` `x `` to the place itself. (A fourth element says the jump is not to
  # leave the mark `'` behind: `g'`, `` g` ``.)
  defp prepare_motion(buf, v, {:mark, name, how, :keep}),
    do: prepare_motion(buf, v, {:mark, name, how})

  defp prepare_motion(buf, v, {:mark, name, how}) do
    case mark_pos(buf, v, name) do
      {:ok, {l, _} = pos} ->
        if l > Text.last_line(buf.text), do: fail("E19: Mark has invalid line number")
        {{:at, pos, how}, buf, nil}

      {:error, message} ->
        fail(message)
    end
  end

  # `]'`, `['`, `` ]` ``, `` [` ``: among the marks a to z
  defp prepare_motion(buf, _v, {:next_mark, dir, how}),
    do: {{:next_mark, dir, how, Map.take(buf.marks, Marks.lower())}, buf, nil}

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
  defp reg_one?({:motion, {:mark, _, :exact}}), do: true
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
       when target in [:selection, :selection_lines, :selection_eol, :selection_trim],
       do: :error

  # A selection. `D`, `Y`, `C` and their kin (`:selection_lines`) take the
  # lines of whatever is selected.
  defp region(buf, %{visual: visual} = v, _op, target, _count)
       when target in [:selection, :selection_lines, :selection_eol, :selection_trim] do
    type = if target == :selection_lines, do: :line, else: visual.type

    case type do
      :block ->
        {:ok,
         Map.put(block_region(buf, v, target == :selection_eol), :trim, target == :selection_trim)}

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
        {from, {ll, lc} = last} = sort(visual.anchor, v.cursor)
        at_end? = lc >= Text.line_len(buf.text, ll)

        cond do
          # 'selection' is `old`: a selection that ends on an empty line
          # takes no line break, and is as a motion to that place is
          opt(buf, "selection") == "old" and at_end? ->
            {:ok, Map.put(motion_region(buf.text, from, last, :exclusive, false), :visual, true)}

          # ... `exclusive`: the character at its later end is not taken
          # (a selection of one place takes that character all the same)
          exclusive?(buf) and from != last and not Map.get(visual, :whole, false) ->
            {:ok,
             %{
               kind: :char,
               from: from,
               to: last,
               start: from,
               adjusted: false,
               visual: true,
               empty: false,
               stop: if(lc > 0, do: {ll, lc - 1}),
               # (ending at the start of a line it ends with the line
               # break before, and operators on lines stop there)
               through: if(lc > 0, do: ll, else: ll - 1)
             }}

          true ->
            to = after_selected(buf.text, last)

            {:ok,
             %{
               kind: :char,
               from: from,
               to: to,
               start: from,
               adjusted: false,
               visual: true,
               empty: from == to,
               # its last character, when the selection ends on one (ending on
               # the end of a line it takes the line break, and is exclusive)
               stop: if(not at_end?, do: last),
               # the line it ends on is one of its lines
               through: ll
             }}
        end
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
      empty: false,
      # the line it ends on is one of its lines, even an empty one
      through: elem(to, 0),
      # its last character (on an empty line there is none after it to
      # count back from)
      stop: to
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
          adjusted: true,
          # the line it was pulled back to is one of its lines, even an
          # empty one
          through: tl - 1
        })
    end
  end

  defp in_indent?(text, {l, c}), do: c <= String.length(Motion.leading_ws(Text.line!(text, l)))

  # A blockwise selection as an operator takes it (Vim's get_op_vcol): the
  # screen columns of its edges, both inside it, and its corners. After
  # `$` (or for `D` and `C`, `to_eol?`) the right edge is the end of the
  # longest line, and each line is taken to its own end.
  defp block_region(buf, %{visual: visual} = v, to_eol?) do
    tab = max(opt(buf, "tabstop"), 1)
    {{l1, c1}, {l2, c2}} = sort(visual.anchor, v.cursor)
    {s1, e1} = Cells.span(Text.line!(buf.text, l1), c1, tab)
    {s2, e2} = Cells.span(Text.line!(buf.text, l2), c2, tab)
    left = min(s1, s2)
    dollar? = to_eol? or v.want == :eol

    right =
      cond do
        dollar? ->
          l1..l2 |> Enum.map(&Block.cells(Text.line!(buf.text, &1), tab)) |> Enum.max()

        true ->
          elem(block_cols(buf, {s1, e1}, {s2, e2}), 1)
      end

    # (the corners, where Vim's cursor comes to when it is sent to them:
    # after the end of a line that is too short, unless 'selection' is `old`)
    start = {l1, Block.column(Text.line!(buf.text, l1), left, tab, one_more?(buf))}
    stop = {l2, Block.column(Text.line!(buf.text, l2), right, tab, one_more?(buf))}

    %{
      kind: :block,
      l1: l1,
      l2: l2,
      left: left,
      right: right,
      dollar: dollar?,
      start: start,
      stop: stop,
      adjusted: false,
      visual: true,
      empty: false
    }
  end

  # How much text the selection of a Visual operation holds, for a count
  # before `v` (Vim's Visual.resel): its kind, its lines, and its screen
  # columns: how many, for a block or a selection in one line; the column
  # it ends in, for one of several lines; `:eol` when it was made with `$`.
  defp resel(buf, %{visual: %{anchor: {al, ac}, type: type}} = v, target)
       when target in [:selection, :selection_lines, :selection_eol, :selection_trim] do
    tab = max(opt(buf, "tabstop"), 1)
    kind = if target == :selection_lines, do: :line, else: type
    # (taken by lines, the end the selection was started at counts from
    # its first column)
    anchor = if kind == :line, do: {al, 0}, else: {al, ac}
    {{l1, c1} = first, last} = sort(anchor, v.cursor)

    # ('selection' exclusive: the character at the later end is not one
    # of the selection's)
    {l2, c2} =
      if kind == :char and first != last and exclusive?(buf) and
           not Map.get(v.visual, :whole, false),
         do: before_pos(buf.text, last),
         else: last

    lines = l2 - l1 + 1
    {_, last_cell} = Cells.span(Text.line!(buf.text, l2), c2, tab)

    vcol =
      cond do
        v.want == :eol or target == :selection_eol ->
          :eol

        kind == :block ->
          r = block_region(buf, v, false)
          r.right - r.left + 1

        lines <= 1 ->
          last_cell - elem(Cells.span(Text.line!(buf.text, l1), c1, tab), 0) + 1

        true ->
          last_cell
      end

    %{buf | resel: %{type: kind, vcol: vcol, lines: lines}}
  end

  defp resel(buf, _v, _target), do: buf

  @adjusted [:word_end, :WORD_end, :match_pair, :last_nonblank]

  # Vim's adjust_for_sel: in a selection that does not take the character
  # under the cursor, a motion to the last character of something goes one
  # further, so that the character is taken.
  defp adjust_for_sel(buf, id, motion, %{pos: {l, c} = pos} = found) do
    v = buf.views[id]

    with %{anchor: anchor} = visual <- v.visual,
         true <- exclusive?(buf) and Map.get(found, :kind) == :inclusive,
         true <-
           motion in @adjusted or match?({:find, _, _}, motion) or match?({:find, _, _, _}, motion),
         true <- c < Text.line_len(buf.text, l) and anchor < pos do
      buf
      |> put_view(id, %{v | visual: Map.put(visual, :exclu_adj, true)})
      |> set_cursor(id, {l, c + 1})
    else
      _ -> nil
    end
  end

  # ... and its unadjust_for_sel, before `e`, `f`, `t`, `;` and `,` look
  # for the next place: the later end of the selection steps back onto the
  # character.
  defp unadjust_for_sel(buf, id, %{visual: %{type: :char, exclu_adj: true} = visual} = v, motion)
       when motion in [:word_end, :WORD_end, :no_find] or
              (is_tuple(motion) and elem(motion, 0) == :find) do
    cond do
      # (nothing to step back, and the selection goes on as it is)
      not exclusive?(buf) or visual.anchor == v.cursor ->
        {buf, v, false}

      visual.anchor < v.cursor ->
        visual = Map.put(visual, :exclu_adj, false)
        {l, c} = back = before_pos(buf.text, v.cursor)
        # (the cursor has moved: the cell it is in is that of the place
        # it is in now. The column it aims for is as it was.)
        cell = Cells.want(Text.line!(buf.text, l), c, max(opt(buf, "tabstop"), 1), true)
        v = %{v | visual: visual, cursor: back, vcol: cell, vcol_at: back}
        {put_view(buf, id, v), v, :cursor}

      true ->
        visual = Map.put(visual, :exclu_adj, false)
        v = %{v | visual: %{visual | anchor: before_pos(buf.text, visual.anchor)}}
        {put_view(buf, id, v), v, :anchor}
    end
  end

  defp unadjust_for_sel(buf, _id, v, _motion), do: {buf, v, false}

  # The place one character back: at the first column, the end of the line
  # before (Vim's unadjust_for_sel_inner).
  defp before_pos(_text, {l, c}) when c > 0, do: {l, c - 1}
  defp before_pos(text, {l, 0}) when l > 0, do: {l - 1, Text.line_len(text, l - 1)}
  defp before_pos(_text, pos), do: pos

  # The place one character back, as Vim's dec() goes: from the first
  # column to the end of the line before.
  defp before_place(text, pos), do: before_pos(text, pos)

  # The place one character on: after the last character of a line, and
  # from there the start of the next line (Vim's inc()).
  defp after_place(text, {l, c}) do
    cond do
      c < Text.line_len(text, l) -> {l, c + 1}
      l < Text.last_line(text) -> {l + 1, 0}
      true -> {l, c}
    end
  end

  # The screen columns of a block's edges, from the cells of its upper and
  # its lower corner (Vim's getvcols). With 'selection' exclusive the column
  # of the lower corner is not taken, where that corner is the one to the
  # right.
  defp block_cols(buf, {s1, e1}, {s2, e2}) do
    right =
      if e2 > e1 do
        if exclusive?(buf) and s2 - 1 >= e1, do: s2 - 1, else: e2
      else
        e1
      end

    {min(s1, s2), right}
  end

  # What a block puts in a register: its lines, and how wide it is (one
  # less than its cells, as Vim keeps it).
  defp block_register(buf, r, trim? \\ false) do
    tab = max(opt(buf, "tabstop"), 1)

    lines =
      for l <- r.l1..r.l2, do: Block.yanked(Text.line!(buf.text, l), r.left, r.right, tab, trim?)

    width = r.right - r.left
    width = if r.dollar and width > 0, do: width - 1, else: width
    %{text: Enum.join(lines, "\n"), linewise: false, block: width}
  end

  # The lines of a block made over by `fun`, which is given each line and
  # what the block is on it (`Block.prep/5`), as one edit of all its lines:
  # Vim keeps them for undo together.
  defp block_edit(buf, id, r, prep, changes, fun, marks \\ nil) do
    tab = max(opt(buf, "tabstop"), 1)

    lines =
      for l <- r.l1..r.l2 do
        line = Text.line!(buf.text, l)
        fun.(line, Block.prep(line, r.left, r.right, tab, prep), l)
      end

    stop = {r.l2, Text.line_len(buf.text, r.l2)}
    new = Enum.join(lines, "\n")

    changes =
      if is_function(changes),
        do: changes.(new != Text.range(buf.text, {r.l1, 0}, stop)),
        else: changes

    buf = touch(buf, id)
    buf = %{buf | group: Map.put_new(buf.group, :span, {r.l1, r.l2})}
    same? = new == Text.range(buf.text, {r.l1, 0}, stop)

    # (lines kept for undo and then not changed: the next edit of the step
    # carries them, so that an undo gives them back in their turn)
    buf =
      if same?,
        do: %{
          buf
          | group:
              Map.update(
                buf.group,
                :kept,
                [{r.l1, r.l2 - r.l1 + 1}],
                &[{r.l1, r.l2 - r.l1 + 1} | &1]
              )
        },
        else: buf

    opts = if marks, do: [changes: changes, marks: marks], else: [changes: changes]
    edit(buf, id, Edit.new({r.l1, 0}, stop, new), opts)
  end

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

  # Vim's block delete: each line loses the characters of the block, and a
  # character the edges cut is made up with spaces. (A block on one empty
  # line: there is nothing to delete, and nothing is done.)
  defp operate(buf, id, _v, :delete, _target, %{kind: :block} = r, _count) do
    if block_on_nothing?(buf.text, r) do
      {buf |> end_visual(id) |> set_cursor(id, r.start), receipt()}
    else
      block_delete(buf, id, r)
    end
  end

  defp operate(buf, id, v, :delete, _target, %{kind: :line, l1: l1, l2: l2} = r, _count) do
    register = line_register(buf.text, l1, l2)
    # every line going leaves no lines; but one empty line was no line to take
    all? = l1 == 0 and l2 == Text.last_line(buf.text) and Text.lines(buf.text) != [""]
    # (the one empty line of an empty text is no line to take: nothing is
    # deleted, and there is nothing for undo to keep)
    buf = if Text.lines(buf.text) == [""], do: buf, else: touch(buf, id)
    buf = buf |> edit(id, delete_lines(buf.text, l1, l2)) |> end_visual(id)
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

  defp operate(buf, id, v, :yank, _target, %{kind: :char, from: from, to: to} = r, _count) do
    register = %{text: Text.range(buf.text, from, to), linewise: false}
    want = yank_want(buf, v, r.start, elem(to, 0) - elem(from, 0) + 1, v && v.vcol)
    {buf |> end_visual(id) |> rest_in_cell(id, r.start, want), receipt(register: register)}
  end

  defp operate(buf, id, v, :yank, _target, %{kind: :block} = r, _count) do
    count = r.l2 - r.l1 + 1
    message = if count > 2, do: "block of #{count} lines yanked"

    want = yank_want(buf, v, r.start, count, block_cell(buf, v, r))

    {buf |> end_visual(id) |> rest_in_cell(id, r.start, want),
     receipt(register: block_register(buf, r, Map.get(r, :trim, false)), message: message)}
  end

  defp operate(buf, id, v, :yank, _target, %{kind: :line, l1: l1, l2: l2} = r, _count) do
    register = line_register(buf.text, l1, l2)
    count = l2 - l1 + 1
    message = if count > 2, do: "#{count} lines yanked"
    want = yank_want(buf, v, r.start, count, v && v.vcol)

    {buf |> end_visual(id) |> rest_in_cell(id, r.start, want),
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

  # A block is changed by deleting it and typing on its first line; what
  # is typed there goes into the other lines when Insert mode is left
  # (Vim's op_change).
  defp operate(buf, id, _v, :change, _target, %{kind: :block} = r, _count) do
    {start_l, start_c} = r.start

    {buf, receipt} = block_delete(buf, id, r)
    buf = op_marks(buf, r.start, {r.l2, start_c})
    buf = begin_session(buf, id)
    {l, c} = buf.views[id].cursor
    len = Text.line_len(buf.text, l)
    # (the line ends before the block began: typing goes after its end)
    c = if start_c > c and len > 0, do: c + 1, else: c
    buf = set_cursor(buf, id, {l, c})
    line = Text.line!(buf.text, start_l)

    typing = %{
      kind: :change,
      view: id,
      r: r,
      pre_textlen: String.length(line),
      pre_indent: String.length(Motion.leading_ws(line)),
      textcol: c
    }

    {%{buf | block_typing: typing}, receipt}
  end

  defp operate(buf, id, _v, :change, _target, %{kind: :line, l1: l1, l2: l2}, _count) do
    register = line_register(buf.text, l1, l2)
    indent = if opt(buf, "autoindent"), do: indent_of(buf, l1), else: ""
    buf = buf |> touch(id) |> begin_session(id)
    change = Map.put(Edit.new({l1, 0}, {l2, Text.line_len(buf.text, l2)}, indent), :lines, true)
    buf = edit(buf, id, change)
    # the indent that was kept goes again if nothing is typed after it
    buf = %{buf | ai: opt(buf, "autoindent")}

    {buf |> end_visual(id) |> set_cursor(id, {l1, String.length(indent)}),
     receipt(register: register)}
  end

  # A block is shifted from its left edge: the text before it stays
  # (Vim's shift_block). Empty lines, and lines that end before the block,
  # are left as they are.
  defp operate(buf, id, _v, op, _target, %{kind: :block} = r, count)
       when op in [:indent, :outdent] do
    tab = max(opt(buf, "tabstop"), 1)
    total = (count || 1) * shift_width(buf)
    expand? = opt(buf, "expandtab")

    shifted = fn line, bd, _l ->
      cond do
        line == "" or bd.short? -> line
        op == :indent -> block_shift_right(line, bd, total, tab, expand?)
        true -> block_shift_left(line, bd, r.left, total, tab)
      end
    end

    # (Vim reports each line it shifts, where the white space begins, and
    # then the first line of the block)
    changes =
      for l <- r.l1..r.l2,
          line = Text.line!(buf.text, l),
          bd = Block.prep(line, r.left, r.right, tab, is_del: true),
          line != "" and not bd.short? do
        pre = bd.pre_whitesp_c - if(bd.startspaces != 0, do: 1, else: 0)
        {l, if(op == :indent, do: bd.textcol - pre, else: bd.textcol)}
      end

    # (Vim's shift_block sets its State to Insert mode and gives up on a
    # line that ends before the block without setting it back. The cell
    # of the cursor is then worked out as Insert mode has it: on a tab,
    # the tab's first.)
    short? =
      Enum.any?(r.l1..r.l2, fn l ->
        line = Text.line!(buf.text, l)
        line != "" and Block.prep(line, r.left, r.right, tab, is_del: true).short?
      end)

    {l1, c1} = r.start
    buf = buf |> end_visual(id) |> block_edit(id, r, [is_del: true], changes ++ [{l1, 0}], shifted)
    buf = set_cursor(buf, id, {l1, c1})
    now = buf.views[id]
    {nl, nc} = now.cursor
    line = Text.line!(buf.text, nl)

    buf =
      if short? and String.at(line, nc) == "\t" do
        {first, _} = Cells.span(line, nc, tab)
        put_view(buf, id, %{now | want: first, vcol: first})
      else
        buf
      end

    {buf, receipt()}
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

  defp operate(buf, id, v, op, _target, %{kind: :block} = r, _count)
       when op in [:upper, :lower, :swap_case] do
    fun =
      case op do
        :upper -> &String.upcase/1
        :lower -> &String.downcase/1
        :swap_case -> &swap_case/1
      end

    made = fn line, bd, _l ->
      String.slice(line, 0, bd.textcol) <>
        fun.(String.slice(line, bd.textcol, bd.textlen)) <>
        String.slice(line, (bd.textcol + bd.textlen)..-1//1)
    end

    # (Vim reports a change only when a character changed)
    changes = fn changed? -> if changed?, do: [{r.l1, 0}], else: [] end
    was = buf.text
    # (where no character changed, the cursor aims as after a yank)
    want = yank_want(buf, v, r.start, 0, block_cell(buf, v, r))
    buf = buf |> end_visual(id) |> block_edit(id, r, [], changes, made)
    {rest_in_cell(buf, id, r.start, if(buf.text == was, do: want)), receipt()}
  end

  defp operate(buf, id, v, op, _target, r, _count) when op in [:upper, :lower, :swap_case] do
    was = buf.text
    # (where no character changed, the cursor aims as after a yank)
    want = yank_want(buf, v, r.start, 0, v && v.vcol)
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

    {buf |> end_visual(id) |> rest_in_cell(id, r.start, if(buf.text == was, do: want)), receipt()}
  end

  defp operate(_buf, _id, _v, op, _target, _region, _count), do: fail("unknown operator #{op}")

  # The column the cursor aims for after a selection is yanked: `nil` when
  # it is the one of the place the cursor comes to.
  #
  # Vim works the column out when the command is over, from the cell it
  # last worked out for the cursor (`base`) if the cursor is where it was
  # before the yank, and from where the cursor is if it is not. A yank of
  # more lines than 'report' says so, and draws the window first, while the
  # cursor is still where the yank left it: at the upper end of the
  # selection, which may be after the end of its line. The column is then
  # worked out there, and stays when the cursor is brought back onto a
  # character.
  defp yank_want(buf, %{visual: %{}} = v, {l, c} = pre, lines, base) do
    if lines > opt(buf, "report") do
      if pre == v.cursor and base != nil,
        do: base,
        else: Cells.want(Text.line!(buf.text, l), c, max(opt(buf, "tabstop"), 1), false)
    else
      if Text.clamp(buf.text, pre, false) == v.cursor, do: base
    end
  end

  defp yank_want(_buf, _v, _pre, _lines, _base), do: nil

  # The cursor where a yank leaves it, in the cell Vim has for it (`nil`:
  # to be worked out). That cell is the column it aims for, and it is the
  # cell Vim goes on from while the cursor stays there (`land/4`), unless
  # the cursor had to be brought back onto a character.
  defp rest_in_cell(buf, id, pos, nil), do: set_cursor(buf, id, pos)

  defp rest_in_cell(buf, id, pos, cell) do
    buf = set_cursor(buf, id, pos, cell)

    case buf.views[id] do
      %{cursor: ^pos} = v when is_integer(cell) -> put_view(buf, id, %{v | vcol: cell})
      _ -> buf
    end
  end

  # The cell Vim knows the cursor to be in when an operator has taken a
  # block: `nil` when it is to be worked out. Vim sends the cursor to the
  # lower right corner and then to the upper left one by their screen
  # columns (coladvance), and what that leaves of the cell is: the column
  # asked for, where a character begins there that is no tab; the cell as
  # it was, on a tab that begins there; and nothing, where the line stops
  # short of the column or the column is inside a tab.
  defp block_cell(buf, v, r) do
    tab = max(opt(buf, "tabstop"), 1)

    sent = fn l, {_, c}, cell ->
      line = Text.line!(buf.text, l)
      cells = Block.cells(line, tab)

      cond do
        if(one_more?(buf), do: cells < cell, else: cells <= cell) -> :none
        String.at(line, c) != "\t" -> :set
        elem(Cells.span(line, c, tab), 0) == cell -> :same
        true -> :none
      end
    end

    case {sent.(r.l2, r.stop, r.right), sent.(r.l1, r.start, r.left)} do
      {_, :set} -> r.left
      {_, :none} -> nil
      {:set, :same} -> r.right
      {:none, :same} -> nil
      {:same, :same} -> v && v.vcol
    end
  end

  defp block_delete(buf, id, r) do
    tab = max(opt(buf, "tabstop"), 1)
    register = block_register(buf, r)
    first = Block.prep(Text.line!(buf.text, r.l1), r.left, r.right, tab, is_del: true)
    {l1, c1} = r.start
    col = if first.textlen == 0, do: c1, else: first.textcol + first.startspaces

    taken = fn line, bd, _l ->
      if bd.textlen == 0 do
        line
      else
        String.slice(line, 0, bd.textcol) <>
          String.duplicate(" ", bd.startspaces + bd.endspaces) <>
          String.slice(line, (bd.textcol + bd.textlen)..-1//1)
      end
    end

    # (the place Vim reports is the cursor's, once it is on a character)
    after_len = String.length(taken.(Text.line!(buf.text, l1), first, l1))
    at = {l1, min(col, max(after_len - 1, 0))}
    buf = buf |> end_visual(id) |> block_edit(id, r, [is_del: true], [at], taken)
    {set_cursor(buf, id, at), receipt(register: register)}
  end

  defp block_on_nothing?(text, %{l1: l, l2: l}), do: Text.line_len(text, l) == 0
  defp block_on_nothing?(_text, _r), do: false

  defp shift_width(buf) do
    case opt(buf, "shiftwidth") do
      0 -> max(opt(buf, "tabstop"), 1)
      sw -> sw
    end
  end

  # `>` on one line of a block: the white space at the block's left edge
  # grows by `total` cells, and is made of tabs and spaces again.
  defp block_shift_right(line, bd, total, tab, expand?) do
    chars = String.graphemes(line)
    total = total + bd.pre_whitesp
    ws_vcol = bd.start_vcol - bd.pre_whitesp
    # (a tab the edge cut is white space of the block)
    textstart = if bd.startspaces != 0, do: bd.textcol + 1, else: bd.textcol

    {textstart, total} =
      chars
      |> Enum.drop(textstart)
      |> Enum.reduce_while({textstart, total, bd.start_vcol}, fn char, {at, total, vcol} ->
        if char in [" ", "\t"] do
          w = Block.width(char, vcol, tab)
          {:cont, {at + 1, total + w, vcol + w}}
        else
          {:halt, {at, total, vcol}}
        end
      end)
      |> then(fn {at, total, _vcol} -> {at, total} end)

    {tabs, spaces} =
      if expand? do
        {0, total}
      else
        first = tab - rem(ws_vcol, tab)

        if total >= first,
          do: {1 + div(total - first, tab), rem(total - first, tab)},
          else: {0, total}
      end

    col_pre = bd.pre_whitesp_c - if(bd.startspaces != 0, do: 1, else: 0)

    String.slice(line, 0, bd.textcol - col_pre) <>
      String.duplicate("\t", tabs) <>
      String.duplicate(" ", spaces) <> Enum.join(Enum.drop(chars, textstart))
  end

  # `<` on one line of a block: the white space the block begins with
  # shrinks by `total` cells, as far as there is any.
  defp block_shift_left(line, bd, left, total, tab) do
    chars = String.graphemes(line)
    non_white = if bd.startspaces != 0, do: bd.textcol + 1, else: bd.textcol

    {non_white, non_white_col} =
      chars
      |> Enum.drop(non_white)
      |> Enum.reduce_while({non_white, bd.start_vcol}, fn char, {at, vcol} ->
        if char in [" ", "\t"],
          do: {:cont, {at + 1, vcol + Block.width(char, vcol, tab)}},
          else: {:halt, {at, vcol}}
      end)

    destination = non_white_col - min(non_white_col - left, total)
    width = if bd.startspaces != 0, do: bd.start_vcol - bd.start_char_vcols, else: bd.start_vcol

    # what is kept as it is: up to the last character that ends at or
    # before the column the text moves to
    {keep, width} =
      chars
      |> Enum.drop(bd.textcol)
      |> Enum.reduce_while({bd.textcol, width}, fn char, {at, width} ->
        w = Block.width(char, width, tab)

        if width < destination and width + w <= destination,
          do: {:cont, {at + 1, width + w}},
          else: {:halt, {at, width}}
      end)

    String.slice(line, 0, keep) <>
      String.duplicate(" ", destination - width) <> Enum.join(Enum.drop(chars, non_white))
  end

  # `r` on one line of a block (Vim's op_replace): every cell of the block
  # that has text becomes the character, and a tab the edges cut gives way
  # to spaces. `nil` when the line has nothing in the block.
  defp block_replace_line(line, bd, char, r) do
    if bd.textlen == 0 do
      nil
    else
      cells = r.right - r.left + 1
      cells = if bd.short?, do: cells - (r.right - bd.end_vcol + 1), else: cells
      head = String.slice(line, 0, bd.textcol) <> String.duplicate(" ", bd.startspaces)
      rest = String.slice(line, (bd.textcol + bd.textlen)..-1//1)

      cond do
        # a line break: the block's text goes, and the line is broken there
        char in ["\r", "\n"] ->
          head <> "\n" <> rest

        bd.short? ->
          head <> String.duplicate(char, max(cells, 0))

        true ->
          head <>
            String.duplicate(char, max(cells, 0)) <> String.duplicate(" ", bd.endspaces) <> rest
      end
    end
  end

  # What was typed on the first line of a block goes into its other lines
  # (the end of Vim's op_insert and op_change, and its block_insert).
  defp block_typed(%{block_typing: nil} = buf, _id), do: buf

  defp block_typed(%{block_typing: %{view: id, r: r} = typing} = buf, id) do
    buf = %{buf | block_typing: nil}
    {l, _} = buf.views[id].cursor

    cond do
      # the cursor left the line: there is no saying what was typed
      l != r.l1 and typing.kind != :change ->
        buf

      typing.kind == :change and r.l1 == r.l2 ->
        buf

      typing.kind == :change ->
        block_changed(buf, id, typing)

      # (the column the cursor aims for is worked out again, as for a
      # cursor in Normal mode: on a tab that is its last cell)
      true ->
        buf = block_inserted(buf, id, typing)
        set_cursor(buf, id, buf.views[id].cursor)
    end
  end

  defp block_typed(buf, _id), do: %{buf | block_typing: nil}

  defp block_changed(buf, id, %{r: r} = typing) do
    tab = max(opt(buf, "tabstop"), 1)
    first = Text.line!(buf.text, r.l1)

    # (an indent that changed while typing moves what was typed along)
    moved =
      if typing.textcol > typing.pre_indent,
        do: String.length(Motion.leading_ws(first)) - typing.pre_indent,
        else: 0

    count = String.length(first) - (typing.pre_textlen + moved)

    if count > 0 do
      typed = String.slice(first, typing.textcol + moved, count)

      lines =
        for l <- (r.l1 + 1)..r.l2//1 do
          line = Text.line!(buf.text, l)
          bd = Block.prep(line, r.left, r.right, tab, is_del: true)

          if bd.short?,
            do: line,
            else:
              String.slice(line, 0, bd.textcol) <> typed <> String.slice(line, bd.textcol..-1//1)
        end

      stop = {r.l2, Text.line_len(buf.text, r.l2)}

      # (`apart`: not part of what was typed. `covered`: Vim keeps nothing
      # for undo here, the lines are among those the delete kept.)
      more =
        Edit.new({r.l1 + 1, 0}, stop, Enum.join(lines, "\n"))
        |> Map.merge(%{apart: true, covered: true})

      edit(buf, id, more, changes: [{r.l1 + 1, 0}])
    else
      buf
    end
  end

  defp block_inserted(buf, id, %{r: r, kind: kind, bd: bd} = typing) do
    tab = max(opt(buf, "tabstop"), 1)
    first = Text.line!(buf.text, r.l1)
    len = String.length(first)
    op = if kind == :insert, do: :insert, else: :append
    now = Block.prep(first, r.left, r.right, tab, is_del: true, op: op)

    # (the block as it is on the first line now, unless it reached to the
    # end of every line and has grown with what was typed)
    {bd, pre_textlen} =
      if not r.dollar or now.textlen < bd.textlen do
        pre =
          if kind == :append,
            do: typing.pre_textlen + now.textlen - bd.textlen,
            else: typing.pre_textlen

        textlen = if kind == :append and now.endspaces != 0, do: now.textlen - 1, else: now.textlen
        {%{bd | textcol: now.textcol, textlen: textlen}, pre}
      else
        {bd, typing.pre_textlen}
      end

    add = min(if(kind == :append, do: bd.textcol + bd.textlen, else: bd.textcol), len)
    count = len - add - pre_textlen

    if pre_textlen >= 0 and count > 0 do
      typed = String.slice(first, add, count)

      {lines, reached} =
        Enum.map_reduce((r.l1 + 1)..r.l2//1, 0, fn l, reached ->
          line = Text.line!(buf.text, l)
          bd = Block.prep(line, r.left, r.right, tab, is_del: true, op: op)

          case block_insert_line(line, bd, typed, kind, r) do
            nil -> {line, reached}
            {new, offset} -> {new, if(l == r.l2, do: offset, else: reached)}
          end
        end)

      stop = {r.l2, Text.line_len(buf.text, r.l2)}

      # (`apart`: Vim keeps these lines for undo as a block of their own,
      # after the line that was typed in)
      buf =
        if r.l2 > r.l1 do
          more = Map.put(Edit.new({r.l1 + 1, 0}, stop, Enum.join(lines, "\n")), :apart, true)
          buf |> edit(id, more, changes: [{r.l1 + 1, 0}]) |> put_mark("]", {r.l2, reached})
        else
          # (a block of one line: Vim keeps the place below it for undo)
          %{buf | group: Map.put(buf.group, :gap_after, r.l1 + 1)}
        end

      set_cursor(buf, id, {r.l1, elem(r.start, 1)})
    else
      buf
    end
  end

  # One line of Vim's block_insert: `text` goes in at the block's left edge
  # (`:insert`) or after its right one (`:append`), with spaces where a tab
  # is cut or the line is too short. `nil` when the line is left alone.
  defp block_insert_line(line, bd, text, kind, r) do
    chars = String.graphemes(line)

    {offset, spaces, count, cells} =
      cond do
        kind == :insert and bd.short? ->
          {nil, 0, 0, 0}

        kind == :insert ->
          {bd.textcol, bd.startspaces,
           if(bd.startspaces != 0, do: bd.start_char_vcols - 1, else: 0), bd.start_char_vcols}

        not bd.short? ->
          spaces = if bd.endspaces != 0, do: bd.end_char_vcols - bd.endspaces, else: 0
          count = if spaces != 0, do: bd.end_char_vcols - 1, else: 0

          {bd.textcol + bd.textlen - if(spaces != 0, do: 1, else: 0), spaces, count,
           bd.end_char_vcols}

        # the line ends before the block's right edge: spaces up to it,
        # unless the block is one that reaches to the end of every line
        true ->
          spaces = if r.dollar, do: 0, else: r.right - bd.end_vcol + 1
          {bd.textcol + bd.textlen, spaces, spaces, bd.end_char_vcols}
      end

    if offset == nil do
      nil
    else
      spaces = max(spaces, 0)
      head = Enum.join(Enum.take(chars, offset)) <> String.duplicate(" ", spaces) <> text
      rest = Enum.drop(chars, offset)

      # (a tab the edge cut: the cells of it after the text are spaces too)
      {rest, count} =
        cond do
          spaces > 0 and not bd.short? and List.first(rest) == "\t" ->
            {[String.duplicate(" ", cells - spaces) | tl(rest)], count + 1}

          spaces > 0 and not bd.short? ->
            {rest, spaces}

          true ->
            {rest, count}
        end

      reached = offset + String.length(text) + if(spaces > 0, do: count, else: 0)
      {head <> Enum.join(rest), reached}
    end
  end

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

  defp region_lines(%{kind: kind, l1: l1, l2: l2}) when kind in [:line, :block], do: {l1, l2}

  defp region_lines(%{kind: :char, from: {l1, _}, through: l2}), do: {l1, l2}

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
    {deleted, %{register: replaced}} =
      operate(buf, id, %{v | want: 0}, :delete, :selection, region, nil)

    nothing? = deleted.revision == buf.revision

    # (a delete of nothing kept the cursor's line for undo, and then the
    # put the place below it)
    deleted =
      case {region, deleted.group} do
        {%{kind: :char, from: {l, _}}, %{} = group} when nothing? ->
          %{deleted | group: Map.put_new(group, :span, [{:gap, l + 1}, {l, l}])}

        # (a block that holds nothing: its lines were kept all the same)
        {%{kind: :block, l1: l1, l2: l2}, %{} = group} when nothing? ->
          %{deleted | group: Map.put(group, :span, [{:gap, l1 + 1}, {l1, l2}])}

        _ ->
          deleted
      end

    buf = deleted |> put_begun(id) |> operated(buf, :delete, region) |> all_lines_put()

    # (the place the put kept for undo, below the cursor's line, is one
    # more thing an undo gives back)
    buf =
      if nothing? do
        buf
      else
        {l, _} = buf.views[id].cursor
        %{buf | group: Map.put(buf.group, :gap_after, l + 1)}
      end

    # (a selection of nothing but the place after the last character of a
    # line deletes nothing, and Vim's cursor is still on that place when
    # the put gives up)
    at =
      case region do
        %{kind: :char, from: from} when nothing? -> from
        _ -> buf.views[id].cursor
      end

    {op_marks(buf, at, at),
     receipt(register: if(where == :after, do: replaced), error: "Nothing in register")}
  end

  # (a put begins by setting `[` and `]` where the cursor is, and this one
  # gets no further)
  defp paste(buf, id, v, _where, nil, _count) do
    buf = buf |> put_begun(id) |> op_marks(v.cursor, v.cursor)
    {buf, receipt(error: "Nothing in register")}
  end

  # A put over a blockwise selection (Vim's nv_put_opt and do_put). The
  # block is deleted, and then:
  #
  #   * whole lines go below the line the selection was ended on (`p`), or
  #     above its first line (`P`);
  #   * a block goes where the block was;
  #   * one line of characters goes into every line of the selection, at
  #     the block's left edge (lines that end before it are passed over);
  #   * characters of more lines go in once, at the upper left corner.
  defp paste(buf, id, %{visual: %{type: :block}} = v, where, %{text: text} = register, count) do
    r = block_region(buf, v, false)
    {deleted, %{register: replaced}} = operate(buf, id, v, :delete, :selection, r, nil)

    # (the column the block began in is where the delete left the mark `[`;
    # a block on one empty line is not deleted, and the mark is as some
    # command before left it)
    {_, start_c} =
      if block_on_nothing?(buf.text, r), do: Map.get(buf.marks, "[", r.start), else: r.start

    buf = deleted |> operated(buf, :delete, r) |> touch(id)
    now = buf.views[id]
    no_lines? = buf.no_lines
    {l, c} = now.cursor
    # (a put begins by keeping the place below the cursor's line for undo)
    buf = %{buf | group: Map.put(buf.group, :gap_after, l + 1)}
    # (before the cursor, or after it when the line now ends before the
    # column the block began in)
    side = if c < start_c, do: :after, else: :before
    {end_line, _} = v.cursor

    {buf, _} =
      cond do
        # (lines go below the line the selection ended on. The put began
        # on the block's first line, and the place below that line is the
        # one it kept for undo, before the place the lines go to.)
        register.linewise and where == :after and min(end_line, Text.last_line(buf.text)) != l ->
          at = {min(end_line, Text.last_line(buf.text)), 0}

          group =
            buf.group
            |> Map.delete(:gap_after)
            |> Map.update(:kept, [{l + 1, 0}], &[{l + 1, 0} | &1])

          paste(
            %{buf | group: group},
            id,
            %{now | cursor: at},
            :after,
            Map.put(register, :begun, true),
            count
          )

        register.linewise and where == :after ->
          at = {min(end_line, Text.last_line(buf.text)), 0}
          paste(buf, id, %{now | cursor: at}, :after, register, count)

        register.linewise or is_integer(register[:block]) or String.contains?(text, "\n") ->
          paste(buf, id, now, side, register, count)

        true ->
          {put_in_lines(buf, id, {l, c}, side, r.l2, text, count || 1), nil}
      end

    buf = emptied_put(buf, id, no_lines?)

    # `p` leaves the text it replaced in the register; `P` does not
    {buf, receipt(register: if(where == :after, do: replaced))}
  end

  defp paste(buf, id, %{visual: %{}} = v, where, register, count) do
    {:ok, region} = region(buf, v, :delete, :selection, nil)
    last_before = Text.last_line(buf.text)
    began = v.cursor

    {deleted, %{register: replaced}} =
      operate(buf, id, %{v | want: 0}, :delete, :selection, region, nil)

    nothing? = deleted.revision == buf.revision

    # (a delete of nothing kept the cursor's line for undo, and then the
    # put the place below it: where the put changes nothing either, an
    # undo still gives both back)
    deleted =
      case {region, deleted.group} do
        {%{kind: :char, from: {l, _}}, %{} = group} when nothing? ->
          %{deleted | group: Map.put_new(group, :span, [{:gap, l + 1}, {l, l}])}

        _ ->
          deleted
      end

    buf = deleted |> put_begun(id) |> operated(buf, :delete, region)

    by_chars? = v.visual.type == :char
    v = buf.views[id]
    no_lines? = buf.no_lines

    span =
      case region do
        # ('selection' old: a selection by characters that was deleted as
        # lines is still put over as one by characters, at the cursor)
        %{kind: :line} when by_chars? -> {:char, v.cursor, v.cursor}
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
          lines = length(String.split(body, "\n"))
          # (the lines go in above the empty line that was left, and what
          # was marked on it is carried down past them)
          put = Map.put(Edit.insert({0, 0}, body), :gap, 0)
          carried = &Marks.added(&1, 0, lines)

          # (Vim moves the marks and then reports the change, on the first
          # line put. An empty line put is the empty line that was there:
          # nothing in the text is different, and the marks go down all
          # the same)
          buf =
            if body == "",
              do: buf |> move_marks(id, carried) |> put_mark(".", {0, 0}) |> put_nothing(),
              else: edit(buf, id, put, marks: carried, changes: [{0, 0}])

          # (the line that is left is one that was put: the buffer has lines)
          buf = %{buf | no_lines: false}

          stop = Text.last_line(buf.text)

          buf =
            buf
            |> op_marks({0, 0}, {stop, last_col(buf.text, stop)})
            |> put_mark(".", {stop + 1, 0})

          {set_cursor(buf, id, {0, Motion.first_nonblank(buf.text, 0)}), nil}

        {{:line, l1, _}, _} ->
          # the selected lines are gone; put the text where they were (as
          # lines, whatever the register holds: a block too)
          register = register |> Map.delete(:block) |> Map.put(:linewise, true)

          if l1 > Text.last_line(buf.text) do
            last = Text.last_line(buf.text)
            {buf, receipt} = paste(buf, id, %{v | cursor: {last, 0}}, :after, register, count)
            now = buf.views[id]

            # (Vim sent the cursor to the first column of the line the
            # delete left it on, and that is still the cell it takes the
            # cursor to be in when the cursor ends where it began: the
            # lines were put below it, and nothing told it otherwise)
            buf =
              if now.cursor == began and String.at(Text.line!(buf.text, last), 0) != "\t",
                do: put_view(buf, id, %{now | want: 0, vcol: 0}),
                else: buf

            {buf, receipt}
          else
            paste(buf, id, %{v | cursor: {l1, 0}}, :before, register, count)
          end

        {{:char, from, _}, true} ->
          # (the line is split in two and the lines are put in between:
          # what is marked on the lines below goes down past them and past
          # the split, also marks left on lines that are no longer there)
          put = Map.put(Edit.insert(from, "\n" <> register.text <> "\n"), :gap, elem(from, 0))
          buf = edit(buf, id, put)
          line = elem(from, 0) + 1
          stop = line + length(String.split(register.text, "\n")) - 1

          buf =
            buf
            |> op_marks({line, 0}, {stop, last_col(buf.text, stop)})
            |> put_mark(".", {line, 0})

          # (where there were no lines, the empty line the split left below
          # what was put is deleted last, with no mark moved for it, and is
          # where the mark `.` then is)
          buf = emptied_put(buf, id, no_lines?)
          {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), nil}

        {{:char, {l, c} = from, _}, false} ->
          # (a selection that reached the end of its line leaves the cursor
          # on the character before it, and the text is put after that
          # one: which is where `[` is when the text begins with a line
          # break)
          {buf, receipt} =
            if c > 0 and c >= Text.line_len(buf.text, l),
              do: paste(buf, id, %{v | cursor: {l, c - 1}}, :after, register, count),
              else: paste(buf, id, %{v | cursor: from}, :before, register, count)

          # (A put of no text changes nothing, but Vim kept the place below
          # the cursor's line for undo and then that line, as for any put.
          # After a delete that did change the text an undo gives them
          # back first, in their turn.)
          buf =
            if register.text == "" and not is_map_key(register, :block) and not nothing?,
              do: %{buf | group: buf.group |> Map.put(:line_after, l) |> Map.put(:gap_after, l + 1)},
              else: buf

          {emptied_put(buf, id, no_lines?), receipt}
      end

    # `p` leaves the text it replaced in the register; `P` does not
    {buf, receipt(register: if(where == :after, do: replaced))}
  end

  defp paste(buf, id, v, where, %{text: text, linewise: true} = register, count) do
    body = text |> List.duplicate(count || 1) |> Enum.join("\n")
    {l, _} = v.cursor

    {e, line} =
      case where do
        :after ->
          {whole(Edit.insert({l, Text.line_len(buf.text, l)}, "\n" <> body), :after), l + 1}

        :before ->
          {whole(Edit.insert({l, 0}, body <> "\n"), :before), l}
      end

    # (`gap`: before it puts anything, Vim keeps for undo the place below
    # the cursor's line; see `undo_edit/4`. In a buffer that is one empty
    # line it keeps that line too, as if the lines were to take its place.
    # `begun`: the put began on another line, and the place below that
    # one is kept already.)
    e = if one_empty_line?(buf), do: Map.put(e, :with_empty, true), else: e
    e = if Map.get(register, :begun, false), do: e, else: Map.put(e, :gap, l)
    buf = edit(buf, id, e)
    stop = line + length(String.split(body, "\n")) - 1
    buf = op_marks(buf, {line, 0}, {stop, last_col(buf.text, stop)})
    {set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)}), receipt()}
  end

  # Putting no text is an undo step and nothing else: the cursor stays.
  # (A put begins by setting `[` and `]` where the cursor is.)
  defp paste(buf, id, _v, _where, %{text: ""} = register, _count)
       when not is_map_key(register, :block) do
    {l, _} = cursor = buf.views[id].cursor
    buf = touch(buf, id)
    # (Vim kept the place below the cursor's line for undo, as every put
    # does, and then the cursor's line, into which nothing went)
    buf = %{buf | group: Map.put_new(buf.group, :span, [{l, l}, {:gap, l + 1}])}
    # (and from then on it aims for the column it is in, as after any put:
    # `$` and then `"_p`)
    {buf |> op_marks(cursor, cursor) |> set_cursor(id, cursor), receipt()}
  end

  # A block is put as a block (Vim's do_put): each of its lines goes into
  # a line of the text at the same screen column, lines that are too short
  # are made longer with spaces, and lines are added when the text ends
  # before the block does. Its lines are made as wide as the block with
  # spaces, unless they go at the end of a line (or `inner?`, for `zp`).
  defp paste(buf, id, v, where, %{block: width, text: text} = register, count)
       when is_integer(width) do
    tab = max(opt(buf, "tabstop"), 1)
    rows = String.split(text, "\n")
    times = count || 1
    {l, c} = v.cursor
    line = Text.line!(buf.text, l)
    {first, last_cell} = Cells.span(line, c, tab)
    on_char? = c < String.length(line)
    # the screen column the block goes to, and the cursor's column for it
    {col, c} = if where == :after and on_char?, do: {last_cell + 1, c + 1}, else: {first, c}
    last = Text.last_line(buf.text)
    inner? = Map.get(register, :inner, false)

    put =
      rows
      |> Enum.with_index(l)
      |> Enum.map(fn {row, at} ->
        old = if at <= last, do: Text.line!(buf.text, at), else: ""
        chars = String.graphemes(old)

        # the character the column falls on or after
        {textcol, vcol, incr} =
          Enum.reduce_while(chars, {0, 0, 0}, fn char, {i, vcol, incr} ->
            if vcol < col do
              w = Block.width(char, vcol, tab)
              {:cont, {i + 1, vcol + w, w}}
            else
              {:halt, {i, vcol, incr}}
            end
          end)

        short? = vcol < col or (vcol == col and textcol == length(chars))

        # (a column inside a tab: the tab gives way to spaces around the block)
        {startspaces, endspaces, textcol, cut} =
          cond do
            vcol < col ->
              {col - vcol, 0, textcol, 0}

            vcol > col and Enum.at(chars, textcol - 1) == "\t" ->
              {incr - (vcol - col), vcol - col, textcol - 1, 1}

            vcol > col ->
              {incr - (vcol - col), 0, textcol - 1, 0}

            true ->
              {0, 0, textcol, 0}
          end

        cells = row |> String.graphemes() |> Enum.map(&Block.width(&1, 0, tab)) |> Enum.sum()
        spaces = if inner?, do: 0, else: max(width + 1 - cells, 0)

        body =
          Enum.map_join(1..times, fn j ->
            if (j < times or not short?) and spaces > 0,
              do: row <> String.duplicate(" ", spaces),
              else: row
          end)

        new =
          String.slice(old, 0, textcol) <>
            String.duplicate(" ", startspaces) <>
            body <> String.duplicate(" ", endspaces) <> String.slice(old, (textcol + cut)..-1//1)

        {new, startspaces, textcol + startspaces + String.length(body) + endspaces}
      end)

    lines = Enum.map(put, &elem(&1, 0))
    {_, startspaces, _} = hd(put)
    {_, _, reached} = List.last(put)
    bottom = l + length(rows) - 1

    # (Vim keeps one line more than the block has for undo, when there is one)
    kept = min(bottom + 1, last)
    lines = if kept > bottom, do: lines ++ [Text.line!(buf.text, kept)], else: lines
    stop = {min(kept, last), Text.line_len(buf.text, min(kept, last))}
    buf = touch(buf, id)

    # (lines that are added come after the last line: no mark moves)
    buf =
      edit(buf, id, Edit.new({l, 0}, stop, Enum.join(lines, "\n")),
        changes: [{l, 0}],
        marks: & &1
      )

    cursor = {l, c + startspaces}
    buf = op_marks(buf, cursor, {bottom, max(reached - 1, 0)})
    {set_cursor(buf, id, cursor), receipt()}
  end

  defp paste(buf, id, v, where, %{text: text}, count) do
    body = String.duplicate(text, count || 1)
    {l, c} = v.cursor
    len = Text.line_len(buf.text, l)
    at = if where == :after, do: {l, min(c + 1, len)}, else: {l, c}
    buf = edit(buf, id, Map.put(Edit.insert(at, body), :gap, l))
    {sl, sc} = Edit.end_of(at, body)
    cursor = if String.contains?(body, "\n"), do: at, else: {sl, max(sc - 1, 0)}
    # (Vim steps past the character under the cursor only when the first
    # line of what it puts has text)
    start = if String.starts_with?(body, "\n"), do: {l, c}, else: at
    buf = op_marks(buf, start, {sl, max(sc - 1, 0)})
    {set_cursor(buf, id, cursor), receipt()}
  end

  # One line of characters put into every line from the cursor's down to
  # line `bottom`, at the screen column the cursor is in (after its
  # character, for `:after`). A line that ends before that column is left
  # as it is.
  defp put_in_lines(buf, id, {l, c}, side, bottom, text, count) do
    tab = max(opt(buf, "tabstop"), 1)
    first = Text.line!(buf.text, l)
    body = String.duplicate(text, count)
    size = String.length(body)
    # (with nothing to put, Vim does not step past the cursor's character)
    c = if side == :after and c < String.length(first) and size > 0, do: c + 1, else: c
    {vcol, _} = Cells.span(first, c, tab)

    rows =
      for at <- l..max(bottom, l) do
        line = Text.line!(buf.text, at)
        col = if at == l, do: c, else: Block.column(line, vcol, tab, one_more?(buf))
        # (with 'selection' `old` the column must be on a character: the
        # place after the last one is not somewhere the cursor can be)
        cells = Block.cells(line, tab)

        reaches? =
          at == l or cells > vcol or
            if(one_more?(buf), do: cells == vcol, else: line == "" and vcol == 0)

        if reaches? and size > 0,
          do: {String.slice(line, 0, col) <> body <> String.slice(line, col..-1//1), {at, col}},
          else: {line, nil}
      end

    changes = for {_line, at} <- rows, at != nil, do: at
    stop = {max(bottom, l), Text.line_len(buf.text, max(bottom, l))}
    new = Enum.map_join(rows, "\n", &elem(&1, 0))
    buf = buf |> touch(id) |> edit(id, Edit.new({l, 0}, stop, new), changes: changes)
    cursor = {l, c + max(size - 1, 0)}
    buf = op_marks(buf, {l, c}, cursor)
    set_cursor(buf, id, cursor)
  end

  # A put keeps the place below the cursor's line for undo before it looks
  # in the register: it is an undo step even when it then changes nothing,
  # and that place is what undoing it says was changed.
  defp put_begun(buf, id) do
    buf = touch(buf, id)
    {l, _} = buf.views[id].cursor
    %{buf | group: Map.put_new(buf.group, :span, {:gap, l + 1})}
  end

  # Vim's buf_is_empty(): one line, with nothing in it (whether or not it
  # is the line a buffer with no lines is left with).
  defp one_empty_line?(buf), do: buf.text.count == 1 and Text.line_len(buf.text, 0) == 0

  # A put of an empty text where there were no lines leaves the text as it
  # was, but Vim put a line and took one: undoing the step says the first
  # line was changed.
  defp put_nothing(%{group: %{edits: []} = group} = buf),
    do: %{buf | group: Map.put(group, :span, {0, 0})}

  defp put_nothing(buf), do: buf

  # Where there were no lines, an empty line that is still the last after
  # a put over a selection is deleted, and that is the last change Vim
  # reports. It moves no marks for it, and keeps nothing for undo for it
  # (`covered`): to an undo or a redo the line went with what was put.
  defp emptied_put(buf, id, no_lines?) do
    last = Text.last_line(buf.text)

    cond do
      not no_lines? or Text.line!(buf.text, last) != "" ->
        buf

      last == 0 ->
        buf |> put_mark(".", {1, 0}) |> put_nothing()

      true ->
        gone =
          {last - 1, Text.line_len(buf.text, last - 1)}
          |> Edit.delete({last, 0})
          |> whole(:after)
          |> Map.put(:covered, true)

        edit(buf, id, gone, marks: & &1, changes: [{last, 0}])
    end
  end

  # After an undo or a redo the cursor aims for the cell Vim knows it to be
  # in, and Vim works that out again only for a cursor that has moved. One
  # that is back where it was, on a tab the change had taken away, is
  # still in the cell of what stood there: the tab's first, not its last
  # (`xu` on a tab, and then `k`).
  defp stale_cell(buf, id, %{cursor: cursor, vcol: cell, visual: nil}) when is_integer(cell) do
    case buf.views[id] do
      %{cursor: ^cursor} = now -> put_view(buf, id, %{now | want: cell, vcol: cell})
      _ -> buf
    end
  end

  defp stale_cell(buf, _id, _was), do: buf

  # A put over a selection of every line ends by deleting the empty line
  # that was left for it, below what was put: that is the last change Vim
  # reports, and where the mark `.` is.
  defp all_lines_put(%{no_lines: true} = buf),
    do: put_mark(buf, ".", {Text.last_line(buf.text) + 1, 0})

  defp all_lines_put(buf), do: buf

  # ── join ────────────────────────────────────────────────────────────────

  # Lines joined into one, and the column where the last of them begins.
  # Each line after the first loses its leading white space and is given one
  # space in front, unless it is empty or starts with `)`, or what was put
  # before it ended in a space or a tab. (Vim's do_join.)
  #
  # Also, for each line joined on: where in the joined line the space before
  # it stands (or would), how many spaces were put there, and how much white
  # space the line lost from its start.
  defp join_lines([first | rest]) do
    {text, _last, col, parts} =
      Enum.reduce(rest, {first, String.last(first), 0, []}, fn whole, {text, last, _col, parts} ->
        line = String.replace(whole, ~r/^[ \t]+/, "")

        space =
          if line != "" and not String.starts_with?(line, ")") and text != "" and
               last not in [" ", "\t"],
             do: " ",
             else: ""

        at = String.length(text)
        part = {at, String.length(space), String.length(whole) - String.length(line)}
        {text <> space <> line, String.last(line), at, [part | parts]}
      end)

    {text, col, Enum.reverse(parts)}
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

    # (Vim reports the change where the break was typed, whatever white
    # space around it went with it)
    buf =
      buf
      |> edit(id, Edit.new(from, to, "\n" <> indent), changes: [{l, c}])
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
  #
  # `placed` is where the cursor would go so far and the topmost block seen
  # (`{cursor, :infinity}` to begin with); `final?` says these are the last
  # edits of the step. `replayed/4` then puts the cursor there.
  defp replay(buf, id, edits, saved, placed, final?) do
    last = length(edits) - 1
    indexed = Enum.with_index(edits)

    # one edit made again, and where the cursor goes for it; `raw?` when
    # the marks are moved for a whole piece (`stay_pieces/2`)
    step = fn {e, i}, {b, pos, topmost}, raw? ->
      # (lines the step kept before this edit and did not change are
      # blocks of Vim's too, the oldest first: the cursor goes back to
      # where it was when that is in one of them)
      {pos, topmost} =
        e
        |> Map.get(:kept_before, [])
        |> Enum.reverse()
        |> Enum.reduce({pos, topmost}, fn {at, n}, {pos, topmost} ->
          lines = Text.slice(b.text, at, n)
          place(pos, topmost, %{first: at, old: lines, new: lines}, saved, false)
        end)

      block = block(b.text, e)
      b = if raw?, do: raw_edit(b, e), else: undo_edit(b, id, e, :redo)
      now = Text.slice(b.text, block.first, block.new)
      {pos, topmost} = place(pos, topmost, %{block | new: now}, saved, final? and i == last)
      {b, pos, topmost}
    end

    {before, pieces} = stay_pieces(indexed, &elem(&1, 0)) || {indexed, []}
    made = Enum.reduce(before, Tuple.insert_at(placed, 0, buf), &step.(&1, &2, false))

    {buf, pos, topmost} =
      Enum.reduce(pieces, made, fn [{join, _i} | _] = piece, {b, pos, topmost} ->
        {first, _} = join.from
        {old, new} = {2, 2 + lines_made(piece, &elem(&1, 0))}
        # (on the way forward the line the typing began on comes first)
        b = changed_block({join.began, 1, 1}, b)
        b = if old != new, do: flush_pending(b), else: b
        {b, pos, topmost} = Enum.reduce(piece, {b, pos, topmost}, &step.(&1, &2, true))
        b = move_marks(b, id, &Marks.replaced(&1, first, old, new))
        {changed_block({first, old, new}, b), pos, topmost}
      end)

    {buf, {pos, topmost}}
  end

  defp replayed(buf, id, {line, _col}, {saved_line, saved_col}, cell) do
    # one line below where it was, it goes back to where it was (for `o`)
    line = if saved_line + 1 == line and line > 0, do: line - 1, else: line
    line = min(line, Text.last_line(buf.text))

    cond do
      line == saved_line ->
        set_cursor(buf, id, {line, saved_col})

      opt(buf, "startofline") ->
        set_cursor(buf, id, {line, Motion.first_nonblank(buf.text, line)})

      true ->
        tab = max(opt(buf, "tabstop"), 1)
        set_cursor(buf, id, {line, Block.column(Text.line!(buf.text, line), cell, tab, false)})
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
      # where the cursor was lies in this block or right beside it: it goes
      # back there, and no block after this one says otherwise
      saved_line >= first - 1 and saved_line <= first + size ->
        {saved, -1}

      first >= topmost ->
        {pos, topmost}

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
    marks = all_marks(buf, v)

    {a, b} =
      case range do
        nil ->
          {l, l}

        :current ->
          {l, l}

        :all ->
          {0, last}

        :marks ->
          {address({:mark, "<", 0}, marks, l, last), address({:mark, ">", 0}, marks, l, last)}

        {a, b} ->
          {address(a, marks, l, last), address(b, marks, l, last)}
      end

    a = a |> max(0) |> min(last)
    {a, b |> max(a) |> min(last)}
  end

  defp address(n, _marks, _l, _last) when is_integer(n), do: n
  defp address({:abs, n}, _marks, _l, _last), do: n
  defp address({:cur, off}, _marks, l, _last), do: l + off
  defp address({:last, off}, _marks, _l, last), do: last + off

  defp address({:mark, name, off}, marks, _l, last) do
    case marks[if(name == "`", do: "'", else: name)] do
      {line, _} when line > last -> fail("E19: Mark has invalid line number")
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
      # (a command that reports its change itself does so even when the
      # text comes out as it was: `J` with nothing to join)
      Enum.reduce(opts[:changes] || [], buf, &put_mark(&2, ".", &1))
    else
      v = buf.views[id]
      # (the first change of an undo step is the one that may add a place
      # to the change list)
      buf = %{buf | new_change: buf.new_change or first_of_step?(buf)}
      group = buf.group || open_group(buf, v, id, false)

      # (see `open_group/4`: the cursor as it is now, or where the change
      # begins when that is before it, as it is for a delete backwards)
      group =
        if Map.get(group, :at_first_edit, false) and group.edits == [] do
          {before, later} = if opts[:changes], do: {[], opts[:changes]}, else: Marks.changes(e)
          %{group | before: min(v.cursor, hd(before ++ later)), at_first_edit: false}
        else
          group
        end

      except = if opts[:map_self], do: nil, else: id

      # (blocks of lines the step kept for undo before this edit, without
      # changing them: see `block_edit/6` and `undo_edit/4`)
      {e, group} =
        case Map.get(group, :kept, []) do
          [] -> {e, group}
          kept -> {Map.put(e, :kept_before, kept), Map.delete(group, :kept)}
        end

      old = buf.text
      # undoing an edit of whole lines is an edit of the same whole lines
      inverse =
        Map.merge(
          inverse,
          Map.take(
            e,
            ~w(whole lines gap with_empty began kept apart kept_before covered)a
          )
        )

      # The places Vim reports as changed: some before it moves the marks
      # (and the change list with them), some after. A command that says
      # where its changes are reports them all after.
      {before, later} = if opts[:changes], do: {[], opts[:changes]}, else: Marks.changes(e)

      buf =
        record(
          %{
            buf
            | text: text,
              revision: buf.revision + 1,
              no_lines: false,
              group: %{group | edits: [{e, inverse} | group.edits]},
              views: map_views(buf.views, text, e, except, opts[:affinity] || :right)
          },
          old,
          e.from,
          inverse.text,
          e.text
        )

      buf = Enum.reduce(before, buf, &put_mark(&2, ".", &1))
      buf = move_marks(buf, id, opts[:marks] || (&Marks.edited(&1, e)))
      Enum.reduce(later, buf, &put_mark(&2, ".", &1))
    end
  end

  # ── marks ───────────────────────────────────────────────────────────

  @doc """
  The marks that are set, as a view of the buffer has them: each
  `{line, column}`, counted from 0. The column is the one Vim keeps, which
  may be past the end of the line (`VimScenic.Core.Marks.shown/2` reads it
  as `getpos()` does). `'` is the view's own; `<` and `>` are the earlier
  and the later end of the last Visual area.
  """
  @spec marks(t, term) :: Marks.t()
  def marks(%__MODULE__{} = buf, id) do
    case buf.views[id] do
      nil -> all_marks(buf, %View{marks: %{}})
      v -> all_marks(buf, v)
    end
  end

  @doc """
  A view's jump list as `:jumps` shows it, and where in it the view is:
  `{places, index}`, each place `%{at: {line, column}, file: file}` with
  `file` nil for this buffer. Places that say the same as a later one are
  left out, as they are before any use of the list.
  """
  @spec jumplist(t, term) :: {Jumps.t(), non_neg_integer}
  def jumplist(%__MODULE__{} = buf, id) do
    case buf.views[id] do
      nil -> {[], 0}
      %{cursor: {line, _}} = v -> Jumps.cleanup(v.jumps, v.jump_idx, line, stack?(buf))
    end
  end

  @doc """
  A view's jump list as it is kept, for the window to take to another
  buffer. With `leaving?`, the place the cursor is at is added first:
  going to another buffer is a jump.
  """
  @spec take_jumps(t, term, boolean) :: {Jumps.t(), non_neg_integer}
  def take_jumps(%__MODULE__{} = buf, id, leaving?) do
    case buf.views[id] do
      nil -> {[], 0}
      v when leaving? -> Jumps.push(v.jumps, v.jump_idx, %{at: v.cursor, file: nil}, stack?(buf))
      v -> {v.jumps, v.jump_idx}
    end
  end

  @doc "Take the places that are in `file`, another buffer, out of every view's jump list."
  @spec forget_jumps(t, term) :: t
  def forget_jumps(%__MODULE__{} = buf, file) do
    views =
      Map.new(buf.views, fn {id, v} ->
        {jumps, index} = Jumps.forget(v.jumps, v.jump_idx, file)
        {id, %{v | jumps: jumps, jump_idx: index}}
      end)

    %{buf | views: views}
  end

  @doc "The buffer's change list and where in it a view is: `{places, index}`."
  @spec changelist(t, term) :: {[Marks.pos()], non_neg_integer}
  def changelist(%__MODULE__{} = buf, id) do
    case buf.views[id] do
      nil -> {buf.changelist, length(buf.changelist)}
      v -> {buf.changelist, v.change_idx}
    end
  end

  @doc "Take marks away, by name (`:delmarks`). The mark `'` cannot be."
  @spec delete_marks(t, [String.t()]) :: t
  def delete_marks(%__MODULE__{} = buf, names), do: %{buf | marks: Map.drop(buf.marks, names)}

  defp all_marks(buf, v) do
    buf.marks
    |> Map.drop(["<", ">", :type, :want])
    |> Map.merge(Marks.visual(buf.marks))
    |> Map.merge(Map.take(v.marks, ["'"]))
  end

  # Where a mark is, for a jump to it: `{`, `}` are the paragraph around
  # the cursor, the rest are kept.
  defp mark_pos(buf, v, name) do
    name = if name == "`", do: "'", else: name

    cond do
      not Marks.name?(name) ->
        {:error, "E78: Unknown mark"}

      name in ["{", "}"] ->
        motion = if name == "{", do: :para_back, else: :para_fwd

        case Motion.resolve(buf.text, v.cursor, motion, 1, motion_ctx(buf, v)) do
          {:ok, %{pos: pos}} -> {:ok, pos}
          :error -> {:error, "E20: Mark not set"}
        end

      true ->
        case all_marks(buf, v)[name] do
          nil -> {:error, "E20: Mark not set"}
          pos -> {:ok, pos}
        end
    end
  end

  # What an operator is given that is a jump: a motion that is one, or a
  # block object (`i(`, `a{`, `i<`), which Vim looks for from the cursor
  # and so counts as one.
  defp jump_target?({:motion, motion}), do: jump?(motion)
  defp jump_target?({:object, {_scope, key}}), do: key in ~w/( ) b [ ] { } B < >/
  defp jump_target?(_target), do: false

  # The motions Vim calls jumps: the place one leaves is the mark `'`.
  defp jump?(motion)
       when motion in [:file_start, :file_end, :screen_top, :screen_middle, :screen_bottom] or
              motion in [:para_fwd, :para_back, :match_pair],
       do: true

  defp jump?({:search, _, _}), do: true
  defp jump?({:search, _, _, _}), do: true
  defp jump?({:typed_search, _, _}), do: true
  defp jump?({:search_word, _}), do: true
  defp jump?({:mark, _, _}), do: true
  defp jump?({:next_mark, _, _}), do: true
  defp jump?(_motion), do: false

  # Vim's setpcmark: the mark `'` is where the cursor is, and what it was is
  # kept until the command is over (see `check_pcmark/2`).
  #
  # The place also goes on the window's jump list (not with `push?` false:
  # CTRL-O has put it there itself).
  defp set_pcmark(buf, id, push? \\ true) do
    v = buf.views[id]

    marks =
      case v.marks["'"] do
        nil -> Map.delete(v.marks, "'prev")
        was -> Map.put(v.marks, "'prev", was)
      end

    {jumps, index} =
      if push?,
        do: Jumps.push(v.jumps, v.jump_idx, %{at: v.cursor, file: nil}, stack?(buf)),
        else: {v.jumps, v.jump_idx}

    put_view(buf, id, %{v | marks: Map.put(marks, "'", v.cursor), jumps: jumps, jump_idx: index})
  end

  defp stack?(buf), do: "stack" in String.split(opt(buf, "jumpoptions") || "", ",")

  # Vim's checkpcmark, at the end of a command: a jump that went nowhere, or
  # whose starting place was deleted, leaves the mark `'` as it was before.
  #
  # A change (`c` and a jump) is not over until its insert is: the check
  # waits for that.
  defp check_pcmark(buf, id) do
    case buf.views[id] do
      %{insert: true} ->
        buf

      %{marks: %{"'prev" => was} = marks} = v ->
        marks = Map.delete(marks, "'prev")
        marks = if marks["'"] in [nil, v.cursor], do: Map.put(marks, "'", was), else: marks
        put_view(buf, id, %{v | marks: marks})

      %{marks: marks} = v when is_map_key(marks, "'prev") ->
        put_view(buf, id, %{v | marks: Map.delete(marks, "'prev")})

      _ ->
        buf
    end
  end

  # The mark `.` is the newest place of the change list. A change takes
  # that place over; it adds one only as the first change of an undo step
  # (and until one has been added), and then only on another line, or far
  # along the same one. The window that made the change is after the
  # newest place; another window that was there stays there.
  defp put_mark(%{mute: true} = buf, ".", pos),
    do: %{buf | marks: Map.put(buf.marks, ".", pos)}

  defp put_mark(buf, ".", {l, c} = pos) do
    add? =
      case List.last(buf.changelist) do
        nil -> true
        {pl, pc} -> buf.new_change and (pl != l or pc + 79 < c or c + 79 < pc)
      end

    changes = if add?, do: buf.changelist ++ [pos], else: List.replace_at(buf.changelist, -1, pos)
    full? = length(changes) > Jumps.size()
    changes = if full?, do: tl(changes), else: changes
    was = length(buf.changelist)

    views =
      Map.new(buf.views, fn {id, v} ->
        index = if full? and v.change_idx > 0, do: v.change_idx - 1, else: v.change_idx

        index =
          cond do
            id == buf.acting -> length(changes)
            add? and v.change_idx == was -> index + 1
            true -> index
          end

        {id, %{v | change_idx: index}}
      end)

    %{
      buf
      | marks: Map.put(buf.marks, ".", pos),
        changelist: changes,
        new_change: buf.new_change and not add?,
        views: views
    }
  end

  defp put_mark(buf, name, pos), do: %{buf | marks: Map.put(buf.marks, name, pos)}

  # Places kept in a list (the change list, a jump list), moved as marks
  # that stay on the place of a deleted line are.
  defp move_places([], _how), do: []

  defp move_places(places, how) do
    named =
      places |> Enum.with_index() |> Map.new(fn {pos, i} -> {"#" <> Integer.to_string(i), pos} end)

    moved = how.(named)
    Enum.map(0..(length(places) - 1), &moved["#" <> Integer.to_string(&1)])
  end

  # The marks `[` and `]`: the first and the last character of the text a
  # command changed or yanked.
  defp op_marks(buf, start, stop),
    do: %{buf | marks: Map.merge(buf.marks, %{"[" => start, "]" => stop})}

  # The buffer's marks and those of the view that made a change, moved by `how`.
  #
  # The change list moves too, and the places of this buffer in every
  # view's jump list.
  defp move_marks(buf, id, how) do
    views =
      Map.new(buf.views, fn {view, v} ->
        here = for %{file: nil, at: at} <- v.jumps, do: at

        {jumps, []} =
          Enum.map_reduce(v.jumps, move_places(here, how), fn
            %{file: nil} = place, [at | rest] -> {%{place | at: at}, rest}
            place, rest -> {place, rest}
          end)

        {view, %{v | jumps: jumps, marks: if(view == id, do: how.(v.marks), else: v.marks)}}
      end)

    %{buf | marks: how.(buf.marks), changelist: move_places(buf.changelist, how), views: views}
  end

  # The position before `pos`, at the end of the line above from a first
  # column (Vim's decl).
  defp back(_text, {l, c}) when c > 0, do: {l, c - 1}
  defp back(text, {l, _c}) when l > 0, do: {l - 1, Text.line_len(text, l - 1)}
  defp back(_text, pos), do: pos

  # The character before `pos`: from a first column, the last character of
  # the line above (Vim's decl, which does not stop on the end of a line).
  defp back_char(_text, {l, c}) when c > 0, do: {l, c - 1}
  defp back_char(text, {l, _c}) when l > 0, do: {l - 1, last_col(text, l - 1)}
  defp back_char(_text, pos), do: pos

  defp last_col(text, l), do: max(Text.line_len(text, l) - 1, 0)

  # The marks `[` and `]` (and `.`, where the text itself does not say) as
  # each of Vim's operators leaves them. `before` is the buffer the operator
  # was given, `r` the region it worked on.
  defp operated(buf, before, op, r) do
    last = Text.last_line(buf.text)

    case {op, r} do
      {:yank, %{kind: :line, l1: l1, l2: l2}} ->
        op_marks(buf, {l1, 0}, {l2, Marks.maxcol()})

      {:yank, %{kind: :char, from: from, to: to}} ->
        op_marks(buf, from, r[:stop] || back_char(before.text, to))

      # a block: its upper left corner, and for a yank its lower right one;
      # after a delete, the corner's column on the last line
      {:yank, %{kind: :block}} ->
        op_marks(buf, r.start, r.stop)

      {:delete, %{kind: :block}} ->
        if block_on_nothing?(before.text, r),
          do: buf,
          else: op_marks(buf, r.start, {r.l2, elem(r.start, 1)})

      {:change, %{kind: :block}} ->
        buf

      {op, %{kind: :block}} when op in [:upper, :lower, :swap_case] ->
        op_marks(buf, r.start, r.stop)

      # a motion that went nowhere deleted nothing, and so did one on an
      # empty line
      {op, %{kind: :char, empty: true}} when op in [:delete, :change] ->
        buf

      {op, %{kind: :char, from: same, to: same}} when op in [:delete, :change] ->
        buf

      {:change, %{kind: :line, l1: l1}} ->
        {_, c} =
          buf.views
          |> Map.values()
          |> Enum.find(%{cursor: {l1, 0}}, & &1.insert)
          |> Map.get(:cursor)

        buf |> op_marks(r.start, r.start) |> put_mark(".", {l1, c})

      {op, _} when op in [:delete, :change] ->
        op_marks(buf, r.start, r.start)

      {op, _} when op in [:indent, :outdent] ->
        {l1, l2} = region_lines(r)
        l2 = min(l2, last)
        buf |> op_marks(r.start, {l2, last_col(buf.text, l2)}) |> put_mark(".", {l1, 0})

      {_case, %{kind: :line, l1: l1, l2: l2}} ->
        buf = op_marks(buf, {l1, 0}, {l2, last_col(buf.text, l2)})
        if buf.revision != before.revision, do: put_mark(buf, ".", {l1, 0}), else: buf

      {_case, %{kind: :char, from: from, to: to}} ->
        buf = op_marks(buf, from, r[:stop] || back(before.text, to))
        if buf.revision != before.revision, do: put_mark(buf, ".", from), else: buf
    end
    |> touched_lines(r, op)
  end

  # The lines an operator was given, kept with its undo step: when the step
  # changed nothing (`>>` on empty lines), they are what undoing it says was
  # changed.
  defp touched_lines(%{group: %{} = group} = buf, r, op) do
    span =
      case r do
        %{kind: :line, l1: l1, l2: l2} ->
          {l1, l2}

        # (an operator that goes by characters keeps every line the region
        # reaches: of a selection that ends with a line break, the line
        # after it too)
        %{kind: :char, visual: true, adjusted: false, from: {l1, _}, to: {l2, 0}}
        when op in [:swap_case, :upper, :lower] and l2 > l1 ->
          {l1, l2}

        _ ->
          region_lines(r)
      end

    %{buf | group: Map.put_new(group, :span, span)}
  end

  defp touched_lines(buf, _r, _op), do: buf

  # Typing stopped (the cursor was moved, or Insert mode left) with the
  # cursor at `pos`: the marks `[` and `]` are the text that was typed.
  defp insert_stopped(%{insstart: {_, _} = start} = buf, pos),
    do: %{op_marks(buf, start, pos) | insstart: :moved}

  defp insert_stopped(buf, _pos), do: buf

  # The Visual area as the marks `<` and `>` keep it: where the selection
  # was started and where its cursor is. An operator is given it before it
  # changes the text; leaving Visual mode any other way sets it then.
  defp remember_visual(buf, id) do
    case buf.views[id] do
      %{visual: %{type: type, anchor: anchor} = visual} = v ->
        marks =
          Map.merge(buf.marks, %{"<" => anchor, ">" => v.cursor, :type => type, :want => v.want})

        put_view(%{buf | marks: marks}, id, %{v | visual: Map.put(visual, :remembered, true)})

      _ ->
        buf
    end
  end

  # Before an undo or a redo: the place left is the mark `'`, and `[` and
  # `]` are to be the lines it changes. The marks `a`–`z` and the Visual
  # area as they are now are handed back for `end_undo/3`.
  defp begin_undo(buf, id) do
    buf = set_pcmark(buf, id)
    # (Vim starts `[` on the last line and `]` nowhere, and each block of
    # lines the undo changes then pulls them in: see `changed_block/2`)
    marks = buf.marks |> Map.delete("]") |> Map.put("[", {Text.last_line(buf.text), 0})
    {%{buf | marks: marks}, kept_marks(buf)}
  end

  defp kept_marks(buf), do: Map.take(buf.marks, Marks.lower() ++ ["<", ">", :type, :want])

  # A mark that is set is no longer one the newest change knows of: undoing
  # that change must not put the mark back where it was before it. (The
  # change that was undone last, when there is one, is the one that forgets
  # it. Vim's u_update_named_mark.)
  defp forget_saved_mark(buf, <<letter>> = name) when letter in ?a..?z do
    forget = fn [entry | rest] -> [Map.update(entry, :marks, %{}, &Map.delete(&1, name)) | rest] end

    case buf do
      %{redo: [_ | _] = redo} -> %{buf | redo: forget.(redo)}
      %{undo: [_ | _] = undo} -> %{buf | undo: forget.(undo)}
      _ -> buf
    end
  end

  defp forget_saved_mark(buf, _name), do: buf

  # One command's part of an undo step, taken back or made again.
  #
  # The marks `[` and `]` are worked out for the part alone, and then put
  # together with those of the parts before it (the later commands, when
  # undoing): what an earlier part marked only moves as the lines of this
  # one come and go (`changed_block/2`).
  defp part_begun(b) do
    outer =
      for {key, name} <- [outer_start: "[", outer_stop: "]"],
          pos = b.marks[name],
          into: %{},
          do: {key, pos}

    marks = b.marks |> Map.delete("]") |> Map.put("[", {Text.last_line(b.text), 0})
    %{b | marks: Map.merge(marks, outer)}
  end

  defp part_done(b, part, lines_before, direction) do
    b = if one_block?(part), do: one_block_moved(b, part, lines_before, direction), else: b
    {outer_start, marks} = Map.pop(b.marks, :outer_start)
    {outer_stop, marks} = Map.pop(marks, :outer_stop)
    start = if outer_start, do: min(marks["["], outer_start), else: marks["["]

    stop =
      case {marks["]"], outer_stop} do
        {nil, stop} -> stop
        {stop, nil} -> stop
        {a, b} -> max(a, b)
      end

    marks = Map.put(marks, "[", start)
    %{b | marks: if(stop, do: Map.put(marks, "]", stop), else: marks)}
  end

  # What was typed in one stay in Insert mode is one block to Vim: the
  # marks of the parts before it move below it by the lines it gained or
  # lost, and those in it stay.
  defp one_block_moved(b, part, lines_before, direction) do
    delta = b.text.count - lines_before

    first =
      part.edits
      |> Enum.map(fn
        {%{lines: true, from: {l1, _}}, _inv} -> l1
        {fwd, _inv} -> elem(Marks.block(fwd), 0)
      end)
      |> Enum.min()

    # the lines of the block before the stay: none when it began by
    # opening a line, and the line it was typed in otherwise
    {first_edit, _} = hd(part.edits)
    was = if first_edit[:whole] in [:before, :after], do: 0, else: 1
    # ... and how many it is where the marks still stand
    size = if direction == :undo, do: was - delta, else: was

    outer =
      for key <- [:outer_start, :outer_stop],
          {l, c} <- [b.marks[key]],
          is_integer(l),
          into: %{},
          do: {key, if(l > first + size - 1, do: {l + delta, c}, else: {l, c})}

    %{b | marks: Map.merge(b.marks, outer)}
  end

  defp undo_part(b, id, part) do
    lines = b.text.count
    # (a line the step kept last of all and did not change, and before it
    # a place between two lines)
    b = if is_integer(part[:line_after]), do: changed_block({part.line_after, 1, 1}, b), else: b
    b = if is_integer(part[:gap_after]), do: changed_block({part.gap_after, 0, 0}, b), else: b

    case stay_pieces(part.edits, &elem(&1, 0)) do
      {before, pieces} ->
        b = pieces |> Enum.reverse() |> Enum.reduce(part_begun(b), &undo_piece(&2, id, &1))

        b =
          before
          |> Enum.reverse()
          |> Enum.reduce(b, fn {_fwd, inv}, acc -> undo_edit(acc, id, inv, :undo) end)

        part_done(b, part, lines, :undo)

      nil ->
        {b, stay} = stay_begun(b, part)

        b =
          part.edits
          |> Enum.reverse()
          |> Enum.reduce(%{part_begun(b) | mute: one_block?(part)}, fn {_fwd, inv}, acc ->
            undo_edit(acc, id, inv, :undo)
          end)
          |> undone_nothing(part)

        part_done(one_block(%{b | mute: false}, part, :undo, stay), part, lines, :undo)
    end
  end

  # What was typed in a stay in Insert mode in which a Backspace joined the
  # line above the one the typing began on, cut at each such join:
  # `{before, pieces}`, or nil when there was none.
  #
  # Vim keeps the two lines for undo before it joins them, and what is
  # typed after that, line breaks and all, is part of that block until the
  # next such join: an undo puts the two lines back for however many there
  # are by then, and moves the marks once, by the difference. (Typed line
  # by line, the edits would each move them.) A Delete that joins two lines
  # has a block of its own, and such a stay is left to its edits.
  defp stay_pieces(items, fwd) do
    {before, rest} = Enum.split_while(items, &(not is_integer(fwd.(&1)[:began])))

    pieces =
      Enum.chunk_while(
        rest,
        [],
        fn item, piece ->
          if is_integer(fwd.(item)[:began]) and piece != [],
            do: {:cont, Enum.reverse(piece), [item]},
            else: {:cont, [item | piece]}
        end,
        fn
          [] -> {:cont, []}
          piece -> {:cont, Enum.reverse(piece), []}
        end
      )

    plain? =
      Enum.all?(rest, fn item ->
        e = fwd.(item)
        e[:kept] != true and e[:lines] != true and e[:whole] == nil
      end)

    if pieces != [] and plain?, do: {before, pieces}, else: nil
  end

  # How many lines the edits of a piece made (or, below zero, took).
  defp lines_made(piece, fwd) do
    piece
    |> Enum.map(fn item ->
      {_first, was, now} = Marks.block(fwd.(item))
      now - was
    end)
    |> Enum.sum()
  end

  defp undo_piece(b, id, [{join, _inv} | _] = piece) do
    {first, _} = join.from
    {old, new} = {2 + lines_made(piece, &elem(&1, 0)), 2}
    b = if old != new, do: flush_pending(b), else: b
    b = piece |> Enum.reverse() |> Enum.reduce(b, fn {_fwd, inv}, b -> raw_edit(b, inv) end)
    b = move_marks(b, id, &Marks.replaced(&1, first, old, new))
    # (the two lines, and then the line the typing began on, which Vim kept
    # before them)
    changed_block({join.began, 1, 1}, changed_block({first, old, new}, b))
  end

  # Before a stay in Insert mode is undone or redone: the one line it was
  # typed in, when it stayed in one (its turn then comes with the other
  # lines that are as long as they were: `changed_block/2`), and where the
  # mark `.` is, to be left there until then. A stay that made or took
  # lines changes what the line numbers mean: what was waiting goes first.
  defp stay_begun(b, part) do
    if one_block?(part) do
      blocks =
        Enum.map(part.edits, fn {fwd, _inv} ->
          if fwd[:lines] || fwd[:whole], do: nil, else: Marks.block(fwd)
        end)

      case Enum.uniq(blocks) do
        [{line, 1, 1}] -> {b, {line, b.marks["."]}}
        _ -> {flush_pending(b), nil}
      end
    else
      {b, nil}
    end
  end

  defp redo_part(b, id, part, saved, placed, final?) do
    edits = Enum.map(part.edits, &elem(&1, 0))

    lines = b.text.count
    {b, stay} = stay_begun(b, part)

    {b, placed} =
      replay(%{part_begun(b) | mute: one_block?(part)}, id, edits, saved, placed, final?)

    b = undone_nothing(b, part)
    placed = place_nothing(b, part, placed, saved, final?)
    b = part_done(one_block(%{b | mute: false}, part, :redo, stay), part, lines, :redo)
    b = if is_integer(part[:gap_after]), do: changed_block({part.gap_after, 0, 0}, b), else: b
    b = if is_integer(part[:line_after]), do: changed_block({part.line_after, 1, 1}, b), else: b
    {b, placed}
  end

  # Where a redo puts the cursor for a step that changed no text: by the
  # lines the step kept, as for any other (`place/5`).
  defp place_nothing(b, %{edits: []} = part, placed, saved, final?) do
    line = part[:line] || elem(part.before, 0)
    spans = List.wrap(Map.get(part, :span) || {line, line})
    last = length(spans) - 1

    spans
    |> Enum.with_index()
    |> Enum.reduce(placed, fn {span, i}, {pos, topmost} ->
      {first, lines} =
        case span do
          {:gap, at} -> {at, []}
          {l1, l2} -> {l1, Text.slice(b.text, l1, l2 - l1 + 1)}
        end

      place(pos, topmost, %{first: first, old: lines, new: lines}, saved, final? and i == last)
    end)
  end

  defp place_nothing(_b, _part, placed, _saved, _final?), do: placed

  # One edit of an undo or a redo. Vim moves marks then by the block of
  # lines the edit replaces, not by what the edit did: a mark in a block
  # that grows or shrinks goes, or is left on its first line.
  defp undo_edit(buf, id, e, direction) do
    {first, old, new} =
      block =
      case Marks.block(e) do
        # (every line taken: to Vim's undo the one empty line a buffer
        # always has is what they became)
        {first, old, 0} when is_map_key(e, :whole) and e.whole == :all -> {first, old, 1}
        # (lines put into a buffer that was one empty line: that line was
        # kept with the place they went to)
        {_first, old, new} when is_map_key(e, :with_empty) -> {0, old + 1, new + 1}
        block -> block
      end

    # (lines come or go: the blocks that are waiting have their turn first,
    # while their line numbers still mean what they did)
    buf = if old != new and not buf.mute, do: flush_pending(buf), else: buf
    buf = buf |> raw_edit(e) |> move_marks(id, &Marks.replaced(&1, first, old, new))
    {l1, _} = e.from

    # The blocks Vim's undo has for this edit, newest first. A change of
    # whole lines kept its first line apart from those it took; a put first
    # kept the place below the cursor's line (where nothing then changed).
    blocks =
      cond do
        e[:covered] == true -> []
        e[:lines] == true -> [{l1, 1, 1}] ++ if(old > 0 or new > 0, do: [block], else: [])
        e[:with_empty] -> [block]
        is_integer(e[:gap]) -> [block, {e.gap + 1, 0, 0}]
        is_integer(e[:began]) -> [block, {e.began, 1, 1}]
        true -> [block]
      end

    # (older than the edit: blocks that were kept and not changed, the
    # newest of them first)
    blocks = blocks ++ for {at, n} <- Map.get(e, :kept_before, []), do: {at, n, n}
    blocks = if direction == :redo, do: Enum.reverse(blocks), else: blocks
    Enum.reduce(blocks, buf, &changed_block/2)
  end

  # What one block of an undo or a redo does to the marks `[`, `]` and `.`:
  # a block of `old` lines from line `first` is `new` lines now.
  #
  # The blocks are given back in the order Vim holds them in, which is not
  # always the order they were made in. Vim keeps a line for undo once in a
  # step: a command that changes a line which an earlier command of the
  # step changed finds it kept, and moves it to the front of what the step
  # holds; a line that lies in a longer block kept before is not kept again
  # at all. That goes for as long as no lines came or went between the two
  # (Vim's u_savecommon). So a block that is as long after as before waits
  # (`pending`), and when a block that is not comes up, or the step ends,
  # those that wait have their turn in Vim's order (`flush_pending/1`).
  defp changed_block({first, n, n}, %{pending: {direction, blocks}, mute: false} = buf)
       when n >= 1,
       do: %{buf | pending: {direction, [{first, n} | blocks]}}

  defp changed_block({_first, old, new} = block, %{pending: {_, _}, mute: false} = buf)
       when old != new,
       do: report_block(block, flush_pending(buf))

  defp changed_block(block, buf), do: report_block(block, buf)

  defp flush_pending(%{pending: {direction, [_ | _] = blocks}} = buf) do
    # (an undo met the last command first; a redo the first)
    in_time = if direction == :undo, do: blocks, else: Enum.reverse(blocks)
    kept = Enum.reduce(in_time, [], &keep_for_undo/2)
    order = if direction == :undo, do: kept, else: Enum.reverse(kept)

    Enum.reduce(order, %{buf | pending: {direction, []}}, fn {first, n}, buf ->
      report_block({first, n, n}, buf)
    end)
  end

  defp flush_pending(buf), do: buf

  # One more block kept for undo, the newest first. A single line is looked
  # for among the ten blocks kept last: kept by itself before, it is that
  # block again, now the newest. (Kept as one of several lines, it is kept
  # once more: Vim gives up looking there.)
  defp keep_for_undo({line, 1} = block, kept) do
    found =
      kept
      |> Enum.take(10)
      |> Enum.find_index(fn {first, n} -> line >= first and line <= first + n - 1 end)

    case found && Enum.at(kept, found) do
      {_line, 1} -> [block | List.delete_at(kept, found)]
      _ -> [block | kept]
    end
  end

  defp keep_for_undo(block, kept), do: [block | kept]

  defp report_block({first, old, new}, buf) do
    stop = if new == 0, do: first, else: first + new - 1

    # (a line marked by an earlier block moves with this one)
    shift = fn {l, c} = pos ->
      if old != new and l > first + old - 1, do: {l + new - old, c}, else: pos
    end

    # (what was typed in one stay in Insert mode is one block to Vim: a line
    # an earlier edit of it marked is no further down than the block now
    # reaches)
    within = fn {l, c} = pos ->
      if buf.mute and l >= first and l <= first + old - 1,
        do: {min(l, stop), c},
        else: shift.(pos)
    end

    start = min(within.(buf.marks["["]), {first, 0})

    stop =
      case buf.marks["]"] do
        nil -> {stop, 0}
        pos -> max(within.(pos), {stop, 0})
      end

    # (the marks of the parts before this one; a part that is one block
    # moves them once, when it is done: `part_done/4`)
    outer =
      for key <- [:outer_start, :outer_stop],
          pos = buf.marks[key],
          not buf.mute,
          into: %{},
          do: {key, shift.(pos)}

    buf = %{buf | marks: Map.merge(buf.marks, outer)}

    buf = %{buf | marks: Map.merge(buf.marks, %{"[" => start, "]" => stop})}
    if old > 0 or new > 0, do: put_mark(buf, ".", {first, 0}), else: buf
  end

  # A step that changed no text (`x` on an empty line, `>>` with nothing to
  # shift) is still undone and redone, and the line it was made on is what
  # the marks `[`, `]` and `.` then say was changed.
  defp undone_nothing(buf, %{edits: [], before: {line, _}} = entry) do
    line = Map.get(entry, :line) || line

    (Map.get(entry, :span) || {line, line})
    |> List.wrap()
    |> Enum.reduce(buf, fn
      # no line was kept for the step, only a place between two
      {:gap, at}, buf -> changed_block({at, 0, 0}, buf)
      {l1, l2}, buf -> changed_block({l1, l2 - l1 + 1, l2 - l1 + 1}, buf)
    end)
  end

  defp undone_nothing(buf, _entry), do: buf

  # What was typed in one stay in Insert mode is one block of lines to
  # Vim's undo, whatever it was typed as: the mark `.` is its first line.
  #
  # A change of whole lines is the exception: the lines it took are a block
  # of their own, older than the one that was typed in, so an undo ends
  # with them and a redo with the line typed in.
  defp one_block(buf, %{edits: edits} = entry, direction, stay) do
    if one_block?(entry) do
      first =
        edits
        |> Enum.map(fn
          {%{lines: true, from: {l1, _}}, _inv} -> l1
          {fwd, _inv} -> elem(Marks.block(fwd), 0)
        end)
        |> Enum.min()

      took? =
        Enum.any?(edits, fn {fwd, _inv} ->
          fwd[:lines] == true and elem(Marks.block(fwd), 1) > 0
        end)

      places =
        cond do
          took? and direction == :undo -> [{first, 0}, {first + 1, 0}]
          took? -> [{first + 1, 0}, {first, 0}]
          true -> [{first, 0}]
        end

      case {buf.pending, stay} do
        # (one line, as long as it was: it waits its turn, and the mark
        # `.` stays where it was until then)
        {{way, blocks}, {line, dot}} ->
          marks = if dot, do: Map.put(buf.marks, ".", dot), else: Map.delete(buf.marks, ".")
          %{buf | marks: marks, pending: {way, [{line, 1} | blocks]}}

        _ ->
          Enum.reduce(places, buf, &put_mark(&2, ".", &1))
      end
    else
      buf
    end
  end

  # Whether an undo step is one block to Vim: what was typed in one stay in
  # Insert mode, unless a Backspace or a Delete over a line break kept the
  # two lines it joined as a block of their own (the blocks are then as the
  # edits are).
  defp one_block?(%{session: true, edits: [_ | _] = edits}) do
    not Enum.any?(edits, fn {fwd, _inv} ->
      {_, was, now} = Marks.block(fwd)
      fwd[:apart] == true or (fwd[:lines] != true and fwd[:whole] == nil and was > now)
    end)
  end

  defp one_block?(_entry), do: false

  # An undo step knows whether the buffer had no lines on its other side
  # (Vim's UH_EMPTYBUF): a text that is empty again once the step is undone
  # or redone is then a buffer with no lines again. What the buffer was on
  # this side is kept with the step for the way back.
  defp emptied(buf, entry, was) do
    empty? =
      Map.get(entry, :no_lines, false) and Text.last_line(buf.text) == 0 and
        Text.line!(buf.text, 0) == ""

    {%{buf | no_lines: buf.no_lines or empty?}, Map.put(entry, :no_lines, was)}
  end

  # After an undo or a redo: `[` and `]` are brought into the text; a mark
  # `a`–`z` that the change took away is put back as it was when the change
  # was made, and so is the Visual area. What they were before this undo is
  # kept with the change, for the redo.
  defp end_undo(buf, entry, before) do
    last = Text.last_line(buf.text)
    kept = Map.get(entry, :marks, %{})

    clamped =
      for name <- ["[", "]"], {l, c} <- [buf.marks[name]], into: %{}, do: {name, {min(l, last), c}}

    lower = for name <- Marks.lower(), pos = kept[name], into: %{}, do: {name, pos}

    visual? = kept["<"] != nil
    visual = if visual?, do: Map.take(kept, ["<", ">", :type, :want]), else: %{}

    marks =
      if(visual?, do: Map.drop(buf.marks, ["<", ">", :type, :want]), else: buf.marks)
      |> Map.merge(clamped)
      |> Map.merge(lower)
      |> Map.merge(visual)

    for_redo =
      before
      |> Map.take(Marks.lower())
      |> Map.merge(Map.take(if(visual?, do: before, else: kept), ["<", ">", :type, :want]))

    {%{buf | marks: marks}, Map.put(entry, :marks, for_redo)}
  end

  # A new undo step. It keeps the marks `a`–`z` and the Visual area as they
  # are before the change, which is what undoing it puts back.
  defp open_group(buf, v, id, session?) do
    {before, at_first_edit?} =
      case buf.origin do
        {^id, cursor, revision} when revision == buf.revision ->
          {cursor, false}

        # (the text has changed since the action began: Vim then keeps the
        # cursor as it is when the first lines are kept for undo, which is
        # where the change begins)
        _ ->
          {before_change(v), buf.joining}
      end

    %{
      session: session?,
      view: id,
      before: before,
      at_first_edit: at_first_edit?,
      # the line the step's first command began on: the one Vim kept for
      # undo when the command then changed nothing (`undone_nothing/2`)
      line: elem(before_change(v), 0),
      edits: [],
      marks: kept_marks(buf),
      # whether the buffer had no lines before the step (Vim's UH_EMPTYBUF)
      no_lines: buf.no_lines,
      # whether the step joins the one before it (see `joining`)
      joined: joins?(buf)
    }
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
    group = buf.group || open_group(buf, v, id, false)

    %{
      buf
      | group: Map.put(group, :touched, true),
        new_change: buf.new_change or first_of_step?(buf)
    }
  end

  # Whether what is about to be done begins an undo step: there is none
  # open, or the one that is open (typing that has typed nothing yet) has
  # changed nothing so far. (Vim's b_new_change is set when the first lines
  # of a step are kept for undo, not when Insert mode is entered.)
  defp first_of_step?(%{group: nil} = buf), do: not joins?(buf)

  defp first_of_step?(%{group: group}) do
    group.edits == [] and not Map.get(group, :touched, false) and
      not Map.get(group, :joined, false)
  end

  # Where undo puts the cursor back: where it was before the command, which
  # for a change made to a selection is where the selection was started.
  defp before_change(%{visual: %{origin: origin}}), do: origin
  defp before_change(%{cursor: cursor}), do: cursor

  defp begin_session(buf, id) do
    if buf.read_only, do: fail("Buffer is read-only")
    v = buf.views[id]
    group = buf.group || open_group(buf, v, id, true)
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
      after: cursor_after,
      marks: Map.get(group, :marks, %{}),
      span: Map.get(group, :span),
      line: Map.get(group, :line),
      gap_after: Map.get(group, :gap_after),
      line_after: Map.get(group, :line_after),
      session: group.session,
      no_lines: Map.get(group, :no_lines, false)
    }

    undo =
      case buf.undo do
        # (the step it joins is another step from here on, for what was
        # saved: its text is no longer the text that was written)
        [top | rest] when is_map_key(group, :joined) and group.joined ->
          [%{Map.update(top, :joined, [entry], &(&1 ++ [entry])) | id: buf.next_id} | rest]

        undo ->
          Enum.take([entry | undo], @undo_limit)
      end

    %{buf | group: nil, undo: undo, redo: [], next_id: buf.next_id + 1, undo_open: true}
  end

  # Whether what a command is about to change joins the newest undo step.
  defp joins?(buf), do: buf.joining and buf.undo_open and buf.undo != []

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
    marks = all_marks(buf, v)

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
        %{visual: %{anchor: anchor, type: type}} ->
          {sort(anchor, v.cursor), type}

        _ ->
          case buf.marks do
            %{"<" => from, ">" => to, :type => type} -> {sort(from, to), type}
            _ -> nil
          end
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
      visual: v.visual != nil and opt(buf, "selection") != "old",
      past_end: past_end?(buf, v),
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
  defp set_cursor(buf, id, pos, want \\ nil, again? \\ false) do
    v = buf.views[id]
    {l, c} = Text.clamp(buf.text, pos, past_end?(buf, v))
    # On a tab the cursor is drawn at the tab's last cell, except in Insert
    # mode and at the near end of a selection, where it is at its first.
    # (and anywhere in a selection when 'selection' is exclusive)
    start? = v.insert or (v.visual != nil and (exclusive?(buf) or {l, c} <= v.visual.anchor))
    line = Text.line!(buf.text, l)
    tab = opt(buf, "tabstop")

    # (The cell a cursor on a tab is in is one thing in Normal mode and
    # another at the near end of a selection. Vim works it out again only
    # when the cursor has moved: one that stays where it is while a
    # selection is made keeps the cell it had.)
    vcol =
      with true <- v.visual != nil and {l, c} == v.cursor and not again?,
           "\t" <- String.at(line, c),
           {first, last} = Cells.span(line, c, max(tab, 1)),
           # (sent to a screen column that is inside the tab, the cursor
           # has not come to that column, and Vim works the cell out again:
           # `gg` on the first line)
           true <- want in [nil, first],
           # (never worked out here: the cursor was put there in Normal mode)
           kept = v.vcol || last,
           # (a cell Vim had for this very place is kept whatever it is:
           # the far corner's, after a block was yanked)
           true <- kept in [first, last] or v.vcol_at == {l, c} do
        kept
      else
        _ -> Cells.want(line, c, tab, start?)
      end

    put_view(buf, id, %{v | cursor: {l, c}, want: want || vcol, vcol: vcol, vcol_at: {l, c}})
  end

  # Where a motion in Normal mode leaves the cursor. Vim works out the cell
  # a cursor is in only when the cursor has moved, so a motion that leaves
  # it where it is (`0` in the first column) goes on from the cell Vim had
  # for it, right or not: after a block was yanked that is the cell of the
  # block's far corner, and `0` and then `G` go there.
  defp land(buf, id, pos, want) do
    case buf.views[id] do
      %{cursor: ^pos, vcol_at: ^pos, vcol: cell, visual: nil, insert: false} = v
      when want == nil and is_integer(cell) ->
        put_view(buf, id, %{v | want: cell})

      _ ->
        set_cursor(buf, id, pos, want)
    end
  end

  defp end_visual(buf, id) do
    case buf.views[id] do
      %{visual: %{} = visual} ->
        buf = if visual[:remembered], do: buf, else: remember_visual(buf, id)
        v = buf.views[id]
        # out of Visual mode the cursor rests on a character again
        cursor = Text.clamp(buf.text, v.cursor, v.insert)
        put_view(buf, id, %{v | visual: nil, cursor: cursor})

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
