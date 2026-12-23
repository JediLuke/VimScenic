defmodule VimScenic.Runtime.Session do
  @moduledoc """
  The workspace's state, and the operations on it.

  One session holds everything that has to change together: the layout and
  focus, which document each pane shows, the Vim interpreter's state, the
  registers, the last search, the keymap and the command registry. It is a
  plain struct; `VimScenic.Runtime.Workspace` is the process that owns it.

  Documents are separate processes. A session reaches them only through
  `VimScenic.Runtime.Document`, and keeps for each pane the slot its frames
  are published on and a generation that changes whenever the pane is bound
  to a different document, so a late frame from the old document is ignored.
  """

  alias VimScenic.Adapters.Clipboard
  alias VimScenic.Core.{Jumps, Keymap, Layout, Marks, Menu, Registers, Vim}
  alias VimScenic.Runtime.Events
  alias VimScenic.Runtime.{Document, Sources}

  defstruct key_typed: true,
            root: nil,
            size: {120, 40},
            layout: nil,
            panes: %{},
            docs: %{},
            next_pane: 1,
            next_doc: 1,
            free: [],
            vim: nil,
            registers: %VimScenic.Core.Registers{},
            # the expression the register "= holds: Elixir, evaluated each
            # time the register is read
            expression: nil,
            # The marks that belong to the editor and name a file, `A`–`Z`
            # and `0`–`9`: which buffer each is in, the file's path, and
            # where it was set. The buffer keeps the mark itself, and moves
            # it with its text.
            file_marks: %{},
            search: nil,
            message: nil,
            # the key bindings the editor ships with, read by the
            # interpreter; mappings, which stand for keys before it reads
            # them, and the keys waiting to be read (see
            # `VimScenic.Runtime.Mappings`); the timer of a wait for the rest
            # of a mapping; and the Ctrl-C up to which typed keys were
            # thrown away (`VimScenic.Runtime.Interrupt`)
            keymap: nil,
            maps: %VimScenic.Core.Maps{},
            typeahead: %VimScenic.Core.Typeahead{},
            # Whether a key has been typed (in Normal or Visual mode) since
            # the last command a key gave a buffer. That command is then an
            # undo step of its own; one that comes of a mapping or of a
            # register being run, with no key typed before it, joins the
            # step there is, as in Vim. `joining` says so for what an Ex
            # command does while it runs.
            synced: true,
            joining: false,
            # the register `@` read last (for `@@`), and the one `q` last
            # recorded into
            executed: nil,
            recorded: nil,
            waiting: nil,
            flushed: 0,
            commands: %{},
            ex: %{},
            picker: nil,
            menu: nil,
            special: %{},
            # buffers whose going has been announced and that are not gone yet
            unloaded: [],
            diff: nil,
            results: nil,
            quit: false,
            published: %{},
            # the global values of options that have been set (see
            # `VimScenic.Runtime.Options`); a window's own values are kept
            # with its pane, a buffer's in its document
            options: %{},
            dock_width: 32,
            # variables with a scope (see `VimScenic.Runtime.Vars`): the
            # editor's (`g:`), the tab page's (`t:`), what has been written
            # to `v:`, and who is watching; a window's are kept with its
            # pane and a buffer's in its document
            vars: %{},
            tab_vars: %{},
            v: %{},
            watchers: [],
            started: 0,
            # the event bus: who listens to what, and what is being
            # announced now (see `VimScenic.Runtime.Events`)
            events: %VimScenic.Runtime.Events{},
            user: %{}

  @type t :: %__MODULE__{}

  @no_name "[No Name]"

  @doc "A fresh session with one pane showing an empty buffer."
  @spec new(keyword) :: t
  def new(opts \\ []) do
    session = %__MODULE__{
      root: Path.expand(opts[:root] || File.cwd!()),
      size: opts[:size] || {120, 40},
      # the global option values to start with: those given, or those the
      # application embedding the editor configures (`config :vim_scenic,
      # options: %{"shiftwidth" => 2}`); an init.exs sets its own after that
      options: Map.new(opts[:options] || Application.get_env(:vim_scenic, :options, %{})),
      started: System.monotonic_time(:nanosecond),
      free: Sources.view_slots(),
      vim: Vim.new(),
      keymap: Keymap.default(),
      menu: Menu.new()
    }

    {:ok, session, doc} = scratch(session, "", @no_name)
    session = %{session | layout: Layout.new(1), next_pane: 2}
    attach(session, 1, doc, [])
  end

  # ── reading the session ─────────────────────────────────────────────────

  def focus(%__MODULE__{layout: layout}), do: layout.focus

  @doc "The document shown in a pane (the focused one by default)."
  def doc_of(%__MODULE__{} = s, pane \\ nil) do
    id = s.panes[pane || focus(s)].doc
    {id, s.docs[id]}
  end

  @doc "The rectangle of every pane, in cells. The last row of the window is the command line."
  def rects(%__MODULE__{layout: layout, size: {cols, rows}}) do
    Layout.rects(layout, {cols, max(rows - 1, 1)})
  end

  def expand(%__MODULE__{root: root}, path), do: Path.expand(path, root)

  def display_name(%__MODULE__{root: root}, path) do
    case Path.relative_to(path, root) do
      ^path -> path |> String.replace_prefix(System.user_home() || "\0", "~")
      relative -> relative
    end
  end

  @doc "Documents in the order they were opened, with what `:ls` shows."
  def documents(%__MODULE__{} = s) do
    s.docs
    |> Enum.sort()
    |> Enum.map(fn {id, doc} ->
      info = Document.info(doc.pid)
      Map.merge(info, %{id: id, role: doc.role, listed: listed?(doc)})
    end)
  end

  # A buffer is *listed* when it is one you edit: a file, or a buffer of
  # your own. The tree, the lists of results and changes, the base side of a
  # comparison, the help page and the evaluation log have numbers like any
  # buffer and are left out of `:ls`, as Vim leaves out its help buffers.
  defp listed?(doc), do: doc.kind != :list and not doc.transient and doc.role == nil

  @doc "Whether `:ls` shows the buffer with that number."
  def listed?(%__MODULE__{} = s, id), do: is_map_key(s.docs, id) and listed?(s.docs[id])

  def dirty_documents(s), do: Enum.filter(documents(s), & &1.dirty)

  @doc "The most recently focused pane that shows a file or scratch buffer, to open things into."
  def target_pane(%__MODULE__{} = s) do
    editable? = fn pane ->
      case s.panes[pane] do
        %{doc: doc} -> s.docs[doc].kind != :list and not Layout.dock?(s.layout, pane)
        nil -> false
      end
    end

    Enum.find(s.layout.history, editable?) || Enum.find(Layout.main_panes(s.layout), editable?)
  end

  # ── messages ────────────────────────────────────────────────────────────

  # What is said is also what `v:statusmsg` and `v:errmsg` then hold.
  def info(%__MODULE__{} = s, text),
    do: %{s | message: %{text: text, kind: :info}, v: Map.put(s.v, "statusmsg", text)}

  def error(%__MODULE__{} = s, text),
    do: %{s | message: %{text: text, kind: :error}, v: Map.put(s.v, "errmsg", text)}

  # ── handles ─────────────────────────────────────────────────────────────
  #
  # Scripts and Ex commands name windows by number, in two ways, as in Vim.
  # A window *id* is the window's for as long as it lives and is never
  # given to another: 1000 upward. A window *number* is its place among the
  # windows now, 1 upward in the order of the layout, and changes as
  # windows open and close. Buffer numbers are the documents' ids: 1
  # upward, never given twice in a run.

  @doc "The window id of a pane."
  def winid(pane) when is_integer(pane), do: pane + 999

  @doc "The pane a window id names (which may no longer be there)."
  def pane_of_winid(winid) when is_integer(winid), do: winid - 999

  @doc "The window number of a pane: its place in the layout, from 1, or `nil`."
  def winnr(%__MODULE__{layout: layout}, pane) do
    case Enum.find_index(Layout.panes(layout), &(&1 == pane)) do
      nil -> nil
      index -> index + 1
    end
  end

  @doc "The pane with a window number, or `nil`."
  def pane_of_winnr(%__MODULE__{layout: layout}, number) when is_integer(number) and number > 0,
    do: Enum.at(Layout.panes(layout), number - 1)

  def pane_of_winnr(_s, _number), do: nil

  # ── documents ───────────────────────────────────────────────────────────

  @doc "Start a document and add it to the session."
  def start_doc(%__MODULE__{} = s, opts) do
    id = s.next_doc

    # a new buffer starts from the global values of the options
    start = [id: id, globals: s.options] ++ Keyword.drop(opts, [:role, :transient])
    # (asked before it is read: whether there is a file to read)
    file = if is_binary(opts[:path]), do: (File.regular?(opts[:path]) && :read) || :new_file

    case Document.start(start) do
      {:ok, pid} ->
        ref = Process.monitor(pid)
        info = Document.info(pid)
        # its file is announced as read when the buffer is first entered
        s = if file && info.kind == :file, do: Events.unread(s, id, file), else: s

        doc = %{
          pid: pid,
          ref: ref,
          kind: info.kind,
          path: info.path,
          keymap: info.keymap,
          role: opts[:role],
          transient: !!opts[:transient],
          last: nil
        }

        {:ok, %{s | docs: Map.put(s.docs, id, doc), next_doc: id + 1}, id}

      {:error, {:shutdown, {:file, reason}}} ->
        {:error, VimScenic.Adapters.Files.explain(reason)}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  @doc "Take in a document that was already running (see `Workspace` on restarts)."
  def adopt_doc(%__MODULE__{} = s, pid, info) do
    id = max(s.next_doc, (info.id || 0) + 1)

    doc = %{
      pid: pid,
      ref: Process.monitor(pid),
      kind: info.kind,
      path: info.path,
      keymap: nil,
      role: nil,
      transient: false,
      last: nil
    }

    # keep the number the document had, so :b 3 still means what it did
    key = if is_map_key(s.docs, info.id) or info.id == nil, do: id, else: info.id
    Document.rename(pid, info.name)
    %{s | docs: Map.put(s.docs, key, doc), next_doc: max(id, key + 1)}
  end

  def scratch(%__MODULE__{} = s, text, name, opts \\ []) do
    start_doc(s, [text: text, name: name] ++ opts)
  end

  @doc "The document for a path, opening it if it is not open yet."
  def file_doc(%__MODULE__{} = s, path) do
    path = expand(s, path)

    case Enum.find(s.docs, fn {_, doc} -> doc.path == path end) do
      {id, _} -> {:ok, s, id}
      nil -> start_doc(s, path: path, name: display_name(s, path))
    end
  end

  @doc "Stop a document that no pane shows."
  def drop_doc(%__MODULE__{} = s, id) do
    case s.docs[id] do
      nil ->
        s

      _doc ->
        # told while the buffer can still be read
        s = unload(s, id)

        case s.docs[id] do
          nil ->
            s

          doc ->
            Process.demonitor(doc.ref, [:flush])
            if Process.alive?(doc.pid), do: Document.stop(doc.pid)
            special = s.special |> Enum.reject(fn {_, v} -> v == id end) |> Map.new()

            s = %{
              s
              | docs: Map.delete(s.docs, id),
                special: special,
                unloaded: List.delete(s.unloaded, id)
            }

            s |> Events.forget_buffer(id) |> forget_jumps(id)
        end
    end
  end

  # With `clean` in 'jumpoptions' (as it is unless taken out), the places
  # that were in a buffer go with it, out of every window's jump list.
  defp forget_jumps(s, id) do
    if "clean" in String.split(VimScenic.Core.Options.get("jumpoptions", [s.options]), ",") do
      for {_, doc} <- s.docs, Process.alive?(doc.pid), do: Document.forget_jumps(doc.pid, id)

      panes =
        Map.new(s.panes, fn
          {pane, %{jumps: {jumps, index}} = record} ->
            {pane, %{record | jumps: Jumps.forget(jumps, index, id)}}

          other ->
            other
        end)

      %{s | panes: panes}
    else
      s
    end
  end

  @doc """
  Announce that a buffer is going for good, once: `BufUnload`, `BufDelete`
  when it was listed, `BufWipeout`. (Until the buffer list of step 3.2,
  `:bdelete` is Vim's `:bwipeout`: the buffer does not stay behind unlisted.)
  """
  def unload(%__MODULE__{} = s, id) do
    if id in s.unloaded or not is_map_key(s.docs, id) or
         not Events.any?(s, ~w(BufUnload BufDelete BufWipeout)) do
      s
    else
      listed = listed?(s.docs[id])
      s = %{s | unloaded: [id | s.unloaded]}
      s = Events.emit(s, "BufUnload", buf: id)
      s = if listed, do: Events.emit(s, "BufDelete", buf: id), else: s
      Events.emit(s, "BufWipeout", buf: id)
    end
  end

  @doc "Refresh what the session caches about a document after a save or rename."
  def refresh_doc(%__MODULE__{} = s, id) do
    info = Document.info(s.docs[id].pid)
    put_in(s.docs[id], %{s.docs[id] | kind: info.kind, path: info.path})
  end

  # ── panes ───────────────────────────────────────────────────────────────

  @doc "Show a document in a pane. `opts[:cursor]` puts the cursor somewhere particular."
  def show(%__MODULE__{} = s, pane, doc_id, opts \\ []) do
    case s.panes[pane] do
      %{doc: ^doc_id} ->
        case opts[:cursor] do
          nil -> s
          pos -> elem(buf(s, {:goto, pos, :center}, pane: pane), 1)
        end

      record ->
        s = Events.allow!(s, :switch)
        had = record != nil
        old = record && record.source && record.doc
        focused? = pane == focus(s)
        reuse = reusable(s, pane, doc_id)
        leaving = opts[:leaving]
        opts = Keyword.delete(opts, :leaving)
        opts = Keyword.put_new(opts, :cursor, s.docs[doc_id].last)
        opts = if opts[:cursor], do: opts, else: Keyword.delete(opts, :cursor)

        # Vim's order: the new buffer is made, the old one is left, the new
        # one is read and entered. A buffer nothing was ever typed in is
        # not left: it is given up, and the new buffer has its number.
        s =
          if reuse do
            s
          else
            s = Events.new_buffer(s, doc_id)
            s = if focused? and old, do: Events.emit(s, "BufLeave", buf: old), else: s
            last_window(s, pane, old)
          end

        if (not had or is_map_key(s.panes, pane)) and is_map_key(s.docs, doc_id) do
          # (going to another buffer is a jump, unless it is a step along
          # the jump list itself)
          # (a buffer that is given up for the new one gives it its number,
          # and the places that were in it are in the new one, as in Vim)
          s = s |> detach(pane, opts[:jump] != false, reuse && doc_id) |> hidden(old, leaving)
          s = attach(s, pane, doc_id, opts)

          {s, id} =
            if reuse && not is_map_key(s.docs, reuse),
              do: {renumber(s, doc_id, reuse), reuse},
              else: {s, doc_id}

          s = s |> Events.new_buffer(id) |> Events.read(id)
          s = if focused?, do: Events.emit(s, "BufEnter", buf: id), else: s
          s = Events.emit(s, "BufWinEnter", buf: id, win: winid(pane))

          if opts[:cursor] && is_map_key(s.panes, pane),
            do: elem(buf(s, {:scroll_cursor, :center}, pane: pane), 1),
            else: s
        else
          # a handler closed the window or deleted the buffer
          s
        end
    end
  end

  # The number of the buffer a pane shows, when Vim would give that number
  # to `new` instead of a new one: the pane shows a buffer with no name
  # that nothing was ever typed in, no other pane shows it, and `new` is a
  # buffer just made, to be edited, that has not been shown anywhere.
  defp reusable(s, pane, new) do
    with %{doc: old, source: source} when old != new and source != nil <- s.panes[pane],
         true <- new == s.next_doc - 1,
         %{role: nil, transient: false, kind: kind} when kind != :list <- s.docs[new],
         %{kind: :scratch, role: nil, transient: false} = doc <- s.docs[old],
         [^pane] <- for({p, r} <- s.panes, r.doc == old, r.source != nil, do: p),
         %{name: @no_name, dirty: false, lines: 1} <- Document.info(doc.pid),
         %{views: []} <- Document.info(s.docs[new].pid) do
      old
    else
      _ -> nil
    end
  end

  # Give a buffer another number: the one a buffer it takes the place of had.
  defp renumber(s, from, to) do
    {doc, docs} = Map.pop(s.docs, from)
    Document.renumber(doc.pid, to)

    panes =
      Map.new(s.panes, fn {pane, record} ->
        {pane, if(record[:doc] == from, do: %{record | doc: to}, else: record)}
      end)

    special = Map.new(s.special, fn {name, id} -> {name, if(id == from, do: to, else: id)} end)
    next = if s.next_doc == from + 1, do: from, else: s.next_doc
    s = %{s | docs: Map.put(docs, to, doc), panes: panes, special: special, next_doc: next}
    Events.renumbered(s, from, to)
  end

  # `BufWinLeave`: a buffer is about to leave the last window that shows it.
  defp last_window(s, _pane, nil), do: s

  defp last_window(s, pane, doc) do
    if is_map_key(s.docs, doc) and shown_in(s, doc) == [pane],
      do: Events.emit(s, "BufWinLeave", buf: doc, win: winid(pane)),
      else: s
  end

  # `BufHidden`: a buffer no window shows any more is still there. One
  # that is being deleted is unloaded instead.
  defp hidden(s, nil, _leaving), do: s

  defp hidden(s, doc, leaving) do
    cond do
      not is_map_key(s.docs, doc) or shown_in(s, doc) != [] -> s
      leaving == :delete -> unload(s, doc)
      true -> Events.emit(s, "BufHidden", buf: doc)
    end
  end

  # The panes that show a buffer.
  defp shown_in(s, doc),
    do: for({pane, %{doc: ^doc, source: source}} <- s.panes, source != nil, do: pane)

  @doc "Open a file in a pane."
  def open(%__MODULE__{} = s, path, opts \\ []) do
    pane = opts[:pane] || focus(s)

    with {:ok, s, doc} <- file_doc(s, path) do
      {:ok, show(s, pane, doc, Keyword.take(opts, [:cursor]))}
    end
  end

  @doc "Split the focused pane. The new pane shows the same document with its own cursor."
  def split(%__MODULE__{} = s, direction, opts \\ []) do
    pane = opts[:pane] || focus(s)
    {cols, rows} = s.size

    cond do
      # the dock holds one pane; splits belong to the panes beside it
      pane not in Layout.main_panes(s.layout) ->
        {:error, "This pane cannot be split"}

      not Layout.room?(s.layout, pane, direction, {cols, max(rows - 1, 1)}) ->
        {:error, "Not enough room"}

      length(s.free) <= dock_reserve(s) ->
        {:error, "Too many panes"}

      true ->
        split_into(s, pane, direction, opts)
    end
  end

  # Every pane publishes on one of a fixed pool of sources. One is kept back
  # for the dock while it is closed, so the tree can always be opened.
  defp dock_reserve(%__MODULE__{layout: %{dock: nil}}), do: 1
  defp dock_reserve(_s), do: 0

  defp split_into(s, pane, direction, opts) do
    s = Events.allow!(s, :layout)
    new = s.next_pane
    {same, _} = doc_of(s, pane)
    doc = opts[:doc] || same
    was = focus(s)
    {current, _} = doc_of(s)
    s = leave_mode(s)
    s = Events.emit(s, "WinLeave", win: winid(was))
    layout = Layout.split(s.layout, pane, direction, new, opts[:ratio] || 0.5)
    s = %{s | layout: layout, next_pane: new + 1}
    from = if doc == same, do: [from: pane], else: []
    # a window made from another starts with that window's options
    s = %{s | panes: Map.put(s.panes, new, %{gen: 0, options: pane_options(s, pane)})}
    s = s |> attach(new, doc, from) |> sync_geometry()

    # Vim's order: the window is made and entered on the buffer it was
    # split from, and then the other buffer is edited in it.
    s =
      s
      |> Events.emit("WinNew", win: winid(new), buf: current)
      |> Events.emit("WinEnter", win: winid(new), buf: current)

    s =
      if doc != current do
        s
        |> Events.new_buffer(doc)
        |> Events.emit("BufLeave", buf: current)
        |> Events.read(doc)
        |> Events.emit("BufEnter", buf: doc)
        |> Events.emit("BufWinEnter", buf: doc, win: winid(new))
      else
        s
      end

    {:ok, s}
  end

  @doc "Close a pane. The document stays open. Closing the last pane is refused with `:last`."
  def close_pane(%__MODULE__{} = s, pane) do
    case Layout.close(s.layout, pane) do
      {:ok, layout} ->
        s = Events.allow!(s, :layout)
        focused? = pane == focus(s)
        s = if focused?, do: leave_mode(s), else: s
        doc = s.panes[pane].doc
        # the window the focus goes to, and whether it shows another buffer
        next = layout.focus
        other? = focused? and s.panes[next].doc != doc

        # Vim's order: the buffer and the window are left, the window is
        # closed, its buffer leaves it, and the next window is entered.
        s = if other?, do: Events.emit(s, "BufLeave", buf: doc), else: s
        s = if focused?, do: Events.emit(s, "WinLeave", win: winid(pane), buf: doc), else: s
        s = closed(s, pane, doc)

        if is_map_key(s.panes, pane) and Layout.member?(s.layout, pane) do
          s = s |> detach(pane) |> hidden(doc, nil)
          {:ok, layout} = Layout.close(s.layout, pane)
          s = sync_geometry(%{s | layout: layout, panes: Map.delete(s.panes, pane)})

          s =
            if focused? and is_map_key(s.panes, next) do
              to = s.panes[next].doc
              s = Events.emit(s, "WinEnter", win: winid(next), buf: to)
              if other?, do: Events.emit(s, "BufEnter", buf: to), else: s
            else
              s
            end

          {:ok, s}
        else
          # a handler closed it already
          {:ok, s}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  # `WinClosed`, then `BufWinLeave` when the window was the buffer's last.
  defp closed(s, pane, doc) do
    id = to_string(winid(pane))
    s = Events.emit(s, "WinClosed", win: winid(pane), buf: doc, file: id, match: id)
    last_window(s, pane, doc)
  end

  def only(%__MODULE__{} = s, pane) do
    s = Events.allow!(s, :layout)
    closing = Layout.main_panes(s.layout) -- [pane]

    s =
      Enum.reduce(closing, s, fn p, s ->
        case s.panes[p] do
          %{doc: doc} ->
            s = s |> closed(p, doc) |> detach(p) |> hidden(doc, nil)
            %{s | panes: Map.delete(s.panes, p)}

          nil ->
            s
        end
      end)

    sync_geometry(%{s | layout: Layout.only(s.layout, pane)})
  end

  @doc "Move focus. Leaves insert and visual mode first, as a focus change ends an insert."
  def focus_pane(%__MODULE__{} = s, pane) do
    if pane == focus(s) or not Layout.member?(s.layout, pane) do
      s
    else
      s = Events.allow!(s, :switch)
      s = leave_mode(s)
      was = focus(s)
      {from, _} = doc_of(s, was)
      {to, _} = doc_of(s, pane)

      # Vim's order: the buffer is left before the window, and the window
      # is entered before the buffer.
      s = if from != to, do: Events.emit(s, "BufLeave", buf: from), else: s
      s = Events.emit(s, "WinLeave", win: winid(was), buf: from)

      if Layout.member?(s.layout, pane) do
        s = %{s | layout: Layout.focus(s.layout, pane)}
        {to, _} = doc_of(s, pane)
        s = Events.emit(s, "WinEnter", win: winid(pane), buf: to)
        if from != to, do: Events.emit(s, "BufEnter", buf: to), else: s
      else
        # a handler closed the window that was to be entered
        s
      end
    end
  end

  @doc "Put a pane in the dock on the left, showing `doc`."
  def open_dock(%__MODULE__{} = s, doc) do
    s = Events.allow!(s, :layout)
    pane = s.next_pane
    layout = Layout.open_dock(s.layout, pane, s.dock_width)
    s = %{s | layout: layout, next_pane: pane + 1}
    s = s |> Events.new_buffer(doc) |> attach(pane, doc, []) |> sync_geometry()

    s =
      s
      |> Events.emit("WinNew", win: winid(pane))
      |> Events.emit("BufWinEnter", buf: doc, win: winid(pane))

    {s, pane}
  end

  @doc "End an insert or a selection in the focused pane and go back to normal mode."
  def leave_mode(%__MODULE__{vim: vim} = s) do
    s =
      case vim.mode do
        :insert -> elem(buf(s, :insert_end), 1)
        mode when mode in [:visual, :visual_line, :visual_block] -> elem(buf(s, :visual_end), 1)
        _ -> s
      end

    %{s | vim: Vim.reset(s.vim)}
  end

  @doc "Tell every document whose pane changed size."
  def sync_geometry(%__MODULE__{} = s) do
    rects = rects(s)

    panes =
      Map.new(s.panes, fn {pane, record} ->
        case rects[pane] do
          {_, _, w, h} when {w, h} != record.size ->
            Document.resize(s.docs[record.doc].pid, pane, {w, h})
            {pane, %{record | size: {w, h}}}

          _ ->
            {pane, record}
        end
      end)

    %{s | panes: panes}
  end

  defp attach(%__MODULE__{free: [slot | free]} = s, pane, doc_id, opts) do
    gen = if(s.panes[pane], do: s.panes[pane].gen, else: 0) + 1
    size = pane_size(s, pane)

    # the window's own option values go with it from buffer to buffer
    options = pane_options(s, pane)
    opts = Keyword.put(opts, :options, options)

    # ... and so does its jump list: the places that are in this buffer are
    # this buffer's to keep (and to move when its text does)
    opts =
      case s.panes[pane] do
        %{jumps: {jumps, index}} ->
          here = Enum.map(jumps, &if(&1.file == doc_id, do: %{&1 | file: nil}, else: &1))
          if Keyword.has_key?(opts, :from), do: opts, else: Keyword.put(opts, :jumps, {here, index})

        _ ->
          opts
      end

    case Document.attach(s.docs[doc_id].pid, pane, slot, {pane, gen}, size, opts) do
      :ok ->
        # the window's variables stay with it too
        vars = Map.get(s.panes[pane] || %{}, :vars, %{})
        record = %{doc: doc_id, source: slot, gen: gen, size: size, options: options, vars: vars}
        %{s | free: free, panes: Map.put(s.panes, pane, record)}

      # A slot that was thought free still has a writer. It is left out of
      # the pool, and the pane gets the next one: a slot is lost, not a pane.
      {:error, :slot_taken} ->
        attach(%{s | free: free}, pane, doc_id, opts)
    end
  end

  @doc "The values a pane has of options that are local to a window."
  def pane_options(%__MODULE__{} = s, pane) do
    case s.panes[pane] do
      %{options: options} -> options
      _ -> %{}
    end
  end

  # Release a pane's hold on its document. The slot goes to the back of the
  # free list so it is not handed out again straight away.
  defp detach(%__MODULE__{} = s, pane, leaving? \\ true, heir \\ nil) do
    case s.panes[pane] do
      %{doc: doc_id, source: slot} = record ->
        doc = s.docs[doc_id]
        last = Document.view(doc.pid, pane)

        # the window's jump list goes with it: the places in the buffer it
        # leaves are named by that buffer from here on (or by `heir`, the
        # buffer that takes its place and its number)
        {jumps, index} = Document.take_jumps(doc.pid, pane, leaving?)
        named = heir || doc_id
        jumps = Enum.map(jumps, &if(&1.file == nil, do: %{&1 | file: named}, else: &1))
        record = record |> Map.put(:jumps, {jumps, index}) |> Map.put(:source, nil)

        remaining = Document.detach(doc.pid, pane)
        s = %{s | free: s.free ++ [slot], panes: Map.put(s.panes, pane, record)}
        s = put_in(s.docs[doc_id].last, last && last.cursor)
        if remaining == 0, do: forget_if_disposable(s, doc_id), else: s

      nil ->
        s
    end
  end

  # An untouched unnamed buffer, or a document made for one view (the base
  # side of a diff), goes away with its last pane.
  defp forget_if_disposable(s, doc_id) do
    doc = s.docs[doc_id]
    info = Document.info(doc.pid)

    cond do
      doc.transient ->
        drop_doc(s, doc_id)

      doc.kind == :scratch and info.name == @no_name and not info.dirty and info.lines == 1 ->
        drop_doc(s, doc_id)

      true ->
        s
    end
  end

  defp pane_size(s, pane) do
    case rects(s)[pane] do
      {_, _, w, h} -> {w, h}
      nil -> {80, 24}
    end
  end

  # ── buffer commands ─────────────────────────────────────────────────────

  @doc """
  Run a buffer command in a pane (the focused one by default) and take in
  its receipt: yanked text goes to `opts[:register]`, a search becomes the
  last search, and an error becomes the message.
  """
  def buf(%__MODULE__{} = s, cmd, opts \\ []) do
    pane = opts[:pane] || focus(s)
    # a jump to a mark that is in another file goes to the file first
    named = mark_named(cmd)
    elsewhere? = mark_elsewhere?(s, pane, named)
    jump? = match?({:move, _, _}, cmd)
    s = if elsewhere? and jump?, do: to_file_mark(s, pane, named), else: s
    %{doc: doc_id} = s.panes[pane]

    cond do
      # a yank or a delete into a register that can only be read is refused
      read_only_register?(opts[:register]) and Registers.writes?(cmd) ->
        {:error, s}

      # an operator is not taken to another file: it is called off, as in
      # Vim (Neovim goes to the file and works from the line number the
      # cursor had in the one it left)
      elsewhere? and not jump? ->
        {:error, s}

      true ->
        run_buf(s, pane, doc_id, cmd, opts)
    end
  end

  defp run_buf(s, pane, doc_id, cmd, opts) do
    cmd = if opts[:joined] || s.joining, do: {:joined, cmd}, else: cmd

    # (while a handler runs that may not change text, the document refuses to)
    {receipt, summary} =
      Document.command(s.docs[doc_id].pid, pane, cmd, Events.refusal(s, :text))

    s = receipt(s, receipt, opts[:register])
    s = yanked(s, doc_id, receipt, opts[:register])
    s = marked(s, doc_id, receipt.mark)
    s = went(s, pane, receipt.go)
    s = VimScenic.Runtime.Diff.after_command(s, pane, summary)
    {if(receipt.error, do: :error, else: :ok), s}
  end

  # A step along the jump list came to a place in another buffer: the pane
  # shows that buffer, with the cursor on the place. A buffer that is gone
  # is stepped over, on to the next place the same way.
  defp went(s, _pane, nil), do: s

  defp went(s, pane, {file, pos, count}) do
    if is_map_key(s.docs, file),
      do: show(s, pane, file, cursor: pos, jump: false),
      else: elem(buf(s, {:jump, if(count < 0, do: -1, else: 1)}, pane: pane), 1)
  end

  @doc """
  The jump list of a pane (the focused one by default) and the change list
  of its buffer, as `:jumps` and `:changes` show them:
  `%{jumps: {places, index}, changes: {places, index}}`, each place
  `%{at: {line, column}, text: text}`, where `text` is the place's line,
  or for a place in another buffer that buffer's name.
  """
  def lists(%__MODULE__{} = s, pane \\ nil) do
    pane = pane || focus(s)
    {_, doc} = doc_of(s, pane)
    %{jumps: {jumps, at}} = lists = Document.lists(doc.pid, pane)

    jumps =
      Enum.map(jumps, fn
        %{file: nil} = place ->
          Map.take(place, [:at, :text])

        %{file: file, at: at} ->
          name =
            case s.docs[file] do
              %{path: path} when is_binary(path) -> display_name(s, path)
              %{pid: pid} -> Document.info(pid).name
              nil -> "-invalid-"
            end

          %{at: at, text: name}
      end)

    %{
      lists
      | jumps: {jumps, at},
        changes:
          {Enum.map(elem(lists.changes, 0), &Map.take(&1, [:at, :text])), elem(lists.changes, 1)}
    }
  end

  # ── marks ───────────────────────────────────────────────────────────────
  #
  # A buffer keeps its own marks (`VimScenic.Core.Buffer`). What is here is
  # the marks that name a file, which are one set for the editor, and the
  # `MarkSet` event.

  # the mark a command jumps to, if it jumps to one
  defp mark_named({:move, motion, _count}), do: mark_named(motion)
  defp mark_named({:operate, _op, {:motion, motion}, _count}), do: mark_named(motion)
  defp mark_named({:mark, name, _how}), do: name
  defp mark_named({:mark, name, _how, _keep}), do: name
  defp mark_named(_cmd), do: nil

  # whether the mark names a file and is in another one than the pane shows
  defp mark_elsewhere?(s, pane, name) do
    here = s.panes[pane].doc
    Marks.file?(name) and match?(%{doc: doc} when doc != here, s.file_marks[name])
  end

  defp to_file_mark(s, pane, name) do
    with %{doc: doc} = mark <- s.file_marks[name] do
      cond do
        is_map_key(s.docs, doc) ->
          show(s, pane, doc)

        # its buffer is gone: the file is opened again, and the mark is
        # where it was set
        mark.path ->
          case open(s, mark.path, pane: pane) do
            {:ok, s} ->
              {id, doc} = doc_of(s, pane)
              Document.command(doc.pid, pane, {:set_mark, name, mark.pos})
              put_in(s.file_marks[name], %{mark | doc: id})

            _ ->
              s
          end

        true ->
          s
      end
    else
      _ -> s
    end
  end

  # A mark was set. One that names a file is in this buffer now and in no
  # other; `MarkSet` tells of the marks a to z and A to Z.
  defp marked(s, _doc, nil), do: s

  defp marked(s, doc, {name, {line, col} = pos}) do
    s =
      if Marks.file?(name) do
        case s.file_marks[name] do
          %{doc: other} when other != doc and is_map_key(s.docs, other) ->
            Document.delete_marks(s.docs[other].pid, [name])

          _ ->
            :ok
        end

        put_in(s.file_marks[name], %{doc: doc, path: s.docs[doc].path, pos: pos})
      else
        s
      end

    mark_set(s, doc, name, line + 1, col)
  end

  defp mark_set(s, doc, name, line, col) do
    if name =~ ~r/^[a-zA-Z]$/ do
      Events.emit(s, "MarkSet", fn ->
        [buf: doc, match: name, data: %{name: name, line: line, col: col}]
      end)
    else
      s
    end
  end

  @doc """
  The marks that are set, as `:marks` lists them: each
  `{name, {line, column}, text}`, in Vim's order. For a mark of the buffer
  in `pane` (the focused one by default), `text` is the line it is on; for
  a mark in another file, the file's name.
  """
  def marks(%__MODULE__{} = s, pane \\ nil) do
    pane = pane || focus(s)
    {id, doc} = doc_of(s, pane)
    here = Document.marks(doc.pid, pane)

    elsewhere =
      for {name, %{doc: other} = mark} <- s.file_marks, other != id, into: %{} do
        pos =
          case s.docs[other] do
            nil -> mark.pos
            %{pid: pid} -> get_in(Document.marks(pid, nil), [name, :pos]) || mark.pos
          end

        {name, %{pos: pos, text: if(mark.path, do: display_name(s, mark.path), else: "")}}
      end

    all = Map.merge(here, elsewhere)
    for name <- Marks.listed(), mark = all[name], do: {name, mark.pos, mark.text}
  end

  @doc """
  Take marks away, by name: from the buffer in the focused pane, and for a
  mark that names a file, from wherever it is. `MarkSet` tells of each with
  the place `{0, 0}`.
  """
  def delete_marks(%__MODULE__{} = s, names) do
    {id, doc} = doc_of(s)
    Document.delete_marks(doc.pid, names)

    Enum.reduce(names, s, fn name, s ->
      s =
        case s.file_marks[name] do
          nil ->
            s

          %{doc: other} ->
            if other != id and is_map_key(s.docs, other),
              do: Document.delete_marks(s.docs[other].pid, [name])

            %{s | file_marks: Map.delete(s.file_marks, name)}
        end

      mark_set(s, id, name, 0, 0)
    end)
  end

  # `TextYankPost`: text went to a register (not to the black hole).
  defp yanked(s, doc, %{register: %{text: text, linewise: linewise}} = receipt, register)
       when register != "_" do
    Events.emit(s, "TextYankPost", fn ->
      how = receipt.yank || %{operator: "d", visual: false, inclusive: false}

      data = %{
        operator: how.operator,
        regcontents: String.split(text, "\n"),
        regname: register || "",
        regtype: if(linewise, do: "V", else: "v"),
        inclusive: how.inclusive,
        visual: how.visual
      }

      [buf: doc, data: data]
    end)
  end

  defp yanked(s, _doc, _receipt, _register), do: s

  defp receipt(s, receipt, register) do
    s =
      if receipt.register,
        do: take_register(s, register, receipt.register, receipt.yank),
        else: s

    s = if receipt.search, do: %{s | search: receipt.search}, else: s
    s = if receipt.message, do: info(s, receipt.message), else: s
    s = if receipt.visual, do: %{s | vim: VimScenic.Core.Vim.visual(s.vim, receipt.visual)}, else: s
    s = if receipt.redo, do: %{s | vim: VimScenic.Core.Vim.redo_with(s.vim, receipt.redo)}, else: s
    s = if receipt.untyped, do: %{s | vim: VimScenic.Core.Vim.untyped(s.vim)}, else: s
    s = if receipt.moved, do: %{s | vim: VimScenic.Core.Vim.moved(s.vim)}, else: s
    s = if receipt.reshaped, do: %{s | vim: VimScenic.Core.Vim.reshaped(s.vim)}, else: s
    if receipt.error not in [nil, ""], do: error(s, receipt.error), else: s
  end

  # ── registers ───────────────────────────────────────────────────────────
  #
  # Which register a yank or a delete goes to is Vim's rule
  # (`VimScenic.Core.Registers`). What is here is the rest: the clipboard
  # and the selection behind `"+` and `"*`, and the registers that are read
  # from the editor's state and never written: `".`, `":`, `"%`, `"#`, `"/`.

  @read_only ~w(. : %)

  @doc "Whether a register can only be read: a yank or a delete that names it is refused."
  def read_only_register?(name), do: name in @read_only or name in ["/", "="]

  # Text a buffer command put in a register: `how` is what the command said
  # of it (a yank, or a delete and of what kind).
  defp take_register(%__MODULE__{} = s, name, value, how) do
    s = %{s | registers: Registers.take(s.registers, name, value, how)}
    if name == "_", do: s, else: to_clipboard(s, name, value)
  end

  @doc """
  Set a register outright, as a script does. `nil` is the unnamed register;
  `"+` and `"*` are the clipboard and the selection; `"/` is the last
  search pattern. The other read-only registers are refused.
  """
  def put_register(%__MODULE__{} = s, "/", %{text: text}),
    do: %{s | search: %{source: text, dir: (s.search && s.search.dir) || :forward}}

  def put_register(%__MODULE__{} = s, name, _value) when name in @read_only,
    do: error(s, "E354: Invalid register name: '#{name}'")

  def put_register(%__MODULE__{} = s, name, value) do
    s = %{s | registers: Registers.put(s.registers, name, value)}
    to_clipboard(s, name, value)
  end

  # Which of the system's two a register is: `"+` the clipboard, `"*` the
  # selection, and the unnamed register whichever 'clipboard' says (both,
  # when it says both).
  defp clipboards(_s, "+"), do: [:clipboard]
  defp clipboards(_s, "*"), do: [:primary]

  defp clipboards(s, name) when name in [nil, "\""] do
    flags = VimScenic.Core.Options.get("clipboard", [s.options]) |> String.split(",")

    if("unnamedplus" in flags, do: [:clipboard], else: []) ++
      if("unnamed" in flags, do: [:primary], else: [])
  end

  defp clipboards(_s, _name), do: []

  defp to_clipboard(s, name, value) do
    text = if value.linewise, do: value.text <> "\n", else: value.text

    Enum.reduce(clipboards(s, name), s, fn which, s ->
      case Clipboard.copy(text, which) do
        :ok -> s
        {:error, reason} -> error(s, "Clipboard: #{reason}")
      end
    end)
  end

  @doc """
  What a register holds, as `%{text:, linewise:}`, or nil. `nil` is the
  unnamed register.
  """
  def get_register(%__MODULE__{} = s, "."), do: chars(VimScenic.Core.Vim.last_inserted(s.vim))

  def get_register(%__MODULE__{} = s, ":"),
    do: chars(s.vim.history |> Map.get(":", []) |> List.first())

  def get_register(%__MODULE__{} = s, "/"), do: chars(s.search && s.search.source)

  def get_register(%__MODULE__{} = s, "%") do
    {_id, doc} = doc_of(s)
    chars(doc.path && Path.relative_to(doc.path, s.root))
  end

  # (the alternate file: there is none to name until step 3.1)
  def get_register(%__MODULE__{}, "#"), do: nil

  def get_register(%__MODULE__{} = s, name) do
    case clipboards(s, name) do
      [which | _] ->
        case Clipboard.paste(which) do
          {:ok, text} ->
            if String.ends_with?(text, "\n"),
              do: %{text: String.trim_trailing(text, "\n"), linewise: true},
              else: %{text: text, linewise: false}

          # no clipboard to ask: what was last put there from here
          {:error, _} ->
            Registers.get(s.registers, name)
        end

      [] ->
        Registers.get(s.registers, name)
    end
  end

  defp chars(text) when text in [nil, ""], do: nil
  defp chars(text), do: %{text: text, linewise: false}

  @doc "Every register that holds something, in the order `:registers` lists them: `{name, value}`."
  def registers(%__MODULE__{} = s) do
    held =
      for name <- Registers.names() ++ ~w(. : % # /), value = get_register(s, name), value != nil do
        {name, value}
      end

    # the expression register shows its expression
    held ++ if(s.expression, do: [{"=", %{text: s.expression, linewise: false}}], else: [])
  end
end
