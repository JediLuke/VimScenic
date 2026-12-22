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
  alias VimScenic.Core.{Keymap, Layout, Menu, Vim}
  alias VimScenic.Runtime.{Document, Sources}

  defstruct root: nil,
            size: {120, 40},
            layout: nil,
            panes: %{},
            docs: %{},
            next_pane: 1,
            next_doc: 1,
            free: [],
            vim: nil,
            registers: %{},
            search: nil,
            message: nil,
            keymap: nil,
            commands: %{},
            ex: %{},
            picker: nil,
            menu: nil,
            special: %{},
            diff: nil,
            results: nil,
            quit: false,
            published: %{},
            # the global values of options that have been set (see
            # `VimScenic.Runtime.Options`); a window's own values are kept
            # with its pane, a buffer's in its document
            options: %{},
            dock_width: 32,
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
    |> Enum.map(fn {id, doc} -> Map.merge(Document.info(doc.pid), %{id: id, role: doc.role}) end)
  end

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

  def info(%__MODULE__{} = s, text), do: %{s | message: %{text: text, kind: :info}}
  def error(%__MODULE__{} = s, text), do: %{s | message: %{text: text, kind: :error}}

  # ── documents ───────────────────────────────────────────────────────────

  @doc "Start a document and add it to the session."
  def start_doc(%__MODULE__{} = s, opts) do
    id = s.next_doc

    # a new buffer starts from the global values of the options
    start = [id: id, globals: s.options] ++ Keyword.drop(opts, [:role, :transient])

    case Document.start(start) do
      {:ok, pid} ->
        ref = Process.monitor(pid)
        info = Document.info(pid)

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

      doc ->
        Process.demonitor(doc.ref, [:flush])
        if Process.alive?(doc.pid), do: Document.stop(doc.pid)
        special = s.special |> Enum.reject(fn {_, v} -> v == id end) |> Map.new()
        %{s | docs: Map.delete(s.docs, id), special: special}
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

      _ ->
        opts = Keyword.put_new(opts, :cursor, s.docs[doc_id].last)
        opts = if opts[:cursor], do: opts, else: Keyword.delete(opts, :cursor)
        s = s |> detach(pane) |> attach(pane, doc_id, opts)
        if opts[:cursor], do: elem(buf(s, {:scroll_cursor, :center}, pane: pane), 1), else: s
    end
  end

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
    new = s.next_pane
    {same, _} = doc_of(s, pane)
    doc = opts[:doc] || same
    s = leave_mode(s)
    layout = Layout.split(s.layout, pane, direction, new, opts[:ratio] || 0.5)
    s = %{s | layout: layout, next_pane: new + 1}
    from = if doc == same, do: [from: pane], else: []
    # a window made from another starts with that window's options
    s = %{s | panes: Map.put(s.panes, new, %{gen: 0, options: pane_options(s, pane)})}
    {:ok, s |> attach(new, doc, from) |> sync_geometry()}
  end

  @doc "Close a pane. The document stays open. Closing the last pane is refused with `:last`."
  def close_pane(%__MODULE__{} = s, pane) do
    case Layout.close(s.layout, pane) do
      {:ok, layout} ->
        s = if pane == focus(s), do: leave_mode(s), else: s
        s = detach(s, pane)
        {:ok, sync_geometry(%{s | layout: layout, panes: Map.delete(s.panes, pane)})}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def only(%__MODULE__{} = s, pane) do
    closing = Layout.main_panes(s.layout) -- [pane]
    s = Enum.reduce(closing, s, fn p, s -> %{detach(s, p) | panes: Map.delete(s.panes, p)} end)
    sync_geometry(%{s | layout: Layout.only(s.layout, pane)})
  end

  @doc "Move focus. Leaves insert and visual mode first, as a focus change ends an insert."
  def focus_pane(%__MODULE__{} = s, pane) do
    if pane == focus(s) or not Layout.member?(s.layout, pane) do
      s
    else
      s = leave_mode(s)
      %{s | layout: Layout.focus(s.layout, pane)}
    end
  end

  @doc "Put a pane in the dock on the left, showing `doc`."
  def open_dock(%__MODULE__{} = s, doc) do
    pane = s.next_pane
    layout = Layout.open_dock(s.layout, pane, s.dock_width)
    s = %{s | layout: layout, next_pane: pane + 1}
    {s |> attach(pane, doc, []) |> sync_geometry(), pane}
  end

  @doc "End an insert or a selection in the focused pane and go back to normal mode."
  def leave_mode(%__MODULE__{vim: vim} = s) do
    s =
      case vim.mode do
        :insert -> elem(buf(s, :insert_end), 1)
        mode when mode in [:visual, :visual_line] -> elem(buf(s, :visual_end), 1)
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

    case Document.attach(s.docs[doc_id].pid, pane, slot, {pane, gen}, size, opts) do
      :ok ->
        record = %{doc: doc_id, source: slot, gen: gen, size: size, options: options}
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
  defp detach(%__MODULE__{} = s, pane) do
    case s.panes[pane] do
      %{doc: doc_id, source: slot} = record ->
        doc = s.docs[doc_id]
        last = Document.view(doc.pid, pane)
        remaining = Document.detach(doc.pid, pane)
        s = %{s | free: s.free ++ [slot], panes: Map.put(s.panes, pane, %{record | source: nil})}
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
    %{doc: doc_id} = s.panes[pane]
    {receipt, summary} = Document.command(s.docs[doc_id].pid, pane, cmd)
    s = receipt(s, receipt, opts[:register])
    s = VimScenic.Runtime.Diff.after_command(s, pane, summary)
    {if(receipt.error, do: :error, else: :ok), s}
  end

  defp receipt(s, receipt, register) do
    s = if receipt.register, do: put_register(s, register, receipt.register), else: s
    s = if receipt.search, do: %{s | search: receipt.search}, else: s
    s = if receipt.message, do: info(s, receipt.message), else: s
    s = if receipt.visual, do: %{s | vim: VimScenic.Core.Vim.visual(s.vim, receipt.visual)}, else: s
    s = if receipt.redo, do: %{s | vim: VimScenic.Core.Vim.redo_with(s.vim, receipt.redo)}, else: s
    s = if receipt.untyped, do: %{s | vim: VimScenic.Core.Vim.untyped(s.vim)}, else: s
    if receipt.error not in [nil, ""], do: error(s, receipt.error), else: s
  end

  # ── registers ───────────────────────────────────────────────────────────

  @doc "Store text in a register. nil is the unnamed register; `+` and `*` are the system clipboard."
  def put_register(%__MODULE__{} = s, "_", _value), do: s

  # A capital letter appends to the register of that letter, as in Vim. If
  # either part is whole lines, so is the result.
  def put_register(%__MODULE__{} = s, <<letter>>, value) when letter in ?A..?Z do
    name = String.downcase(<<letter>>)

    joined =
      case s.registers[name] do
        nil ->
          value

        old ->
          linewise = old.linewise or value.linewise
          %{text: old.text <> if(linewise, do: "\n", else: "") <> value.text, linewise: linewise}
      end

    put_register(s, name, joined)
  end

  def put_register(%__MODULE__{} = s, name, value) do
    clipboard? =
      name in ["+", "*"] or
        (name == nil and VimScenic.Core.Options.get("clipboard", [s.options]) == "unnamedplus")

    s =
      if clipboard? do
        text = if value.linewise, do: value.text <> "\n", else: value.text

        case Clipboard.copy(text) do
          :ok -> s
          {:error, reason} -> error(s, "Clipboard: #{reason}")
        end
      else
        s
      end

    registers = Map.put(s.registers, "\"", value)
    registers = if name in [nil, "+", "*"], do: registers, else: Map.put(registers, name, value)
    %{s | registers: registers}
  end

  def get_register(%__MODULE__{} = s, <<letter>>) when letter in ?A..?Z,
    do: get_register(s, String.downcase(<<letter>>))

  def get_register(%__MODULE__{} = s, name) do
    clipboard? =
      name in ["+", "*"] or
        (name == nil and VimScenic.Core.Options.get("clipboard", [s.options]) == "unnamedplus")

    if clipboard? do
      case Clipboard.paste() do
        {:ok, text} ->
          if String.ends_with?(text, "\n") do
            %{text: String.trim_trailing(text, "\n"), linewise: true}
          else
            %{text: text, linewise: false}
          end

        {:error, _} ->
          s.registers[name || "\""]
      end
    else
      s.registers[name || "\""]
    end
  end
end
