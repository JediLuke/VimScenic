defmodule VimScenic.Semantic do
  @moduledoc """
  What is on screen, described by meaning instead of pixels.

  Every pane is a node with a role, a name, its state and the actions it
  accepts; so are the command line, the command bar, the menu bar and the
  menu that is open. This is the surface
  for anything that needs to understand or drive the editor without looking
  at a picture of it: tests, Scenic MCP, an accessibility bridge.

      VimScenic.Semantic.nodes()
      #=> [%{id: {:editor, 1}, role: :text_editor, label: "lib/app.ex",
      #      focused: true, editable: true, cursor: {42, 18}, selection: nil,
      #      lines: 310, visible: {30, 68}, actions: [:focus, ...], bounds: ...}]

  Text is read by range. Asking for lines 100 to 150 of a 100 MB file reads
  those lines from the document and nothing else, and does not move the
  user's cursor:

      VimScenic.Semantic.get_text({:editor, 1}, range: {100, 150})

  Actions go through the same commands as keys do, so they obey the same
  rules: a read-only buffer refuses an insert whoever asks.

  Lines and columns are one-based. A node id stays the same for as long as
  its pane exists; an action on a pane that has gone returns
  `{:error, :no_such_node}`.

  The same facts are attached to the Scenic graph as semantic metadata on
  each pane, so Scenic's own semantic table sees them too.
  """

  alias VimScenic.Core.{Layout, Menu}
  alias VimScenic.Runtime.{Document, MenuBar, Picker, Session, Workspace}

  @type id ::
          {:editor, pos_integer}
          | {:list, pos_integer}
          | :command_line
          | :command_bar
          | :message
          | :menu_bar
          | :menu

  @doc "Every node on screen, panes in reading order first."
  @spec nodes() :: [map]
  def nodes do
    Workspace.read(fn s ->
      rects = Session.rects(s)
      panes = for pane <- Layout.panes(s.layout), do: pane_node(s, pane, rects[pane])
      panes ++ line_nodes(s) ++ bar_nodes(s) ++ menu_nodes(s)
    end)
  end

  @doc "One node, or nil."
  @spec node(id) :: map | nil
  def node(id), do: Enum.find(nodes(), &(&1.id == id))

  @doc "The node that has focus."
  @spec focused() :: map | nil
  def focused, do: Enum.find(nodes(), & &1.focused)

  @doc """
  Lines of a pane's text. `range: {first, last}` is inclusive; without it,
  the lines currently visible are returned.
  """
  @spec get_text(id, keyword) :: {:ok, [String.t()]} | {:error, :no_such_node}
  def get_text(id, opts \\ []) do
    with_pane(id, fn s, pane ->
      {_, doc} = Session.doc_of(s, pane)

      {first, last} =
        case opts[:range] do
          {first, last} ->
            {first, last}

          nil ->
            view = Document.view(doc.pid, pane)
            {view.top + 1, view.top + view.rows}
        end

      {s, {:ok, Document.lines(doc.pid, max(first, 1) - 1, max(last - max(first, 1) + 1, 0))}}
    end)
  end

  @spec get_cursor(id) :: {:ok, {pos_integer, pos_integer}} | {:error, :no_such_node}
  def get_cursor(id) do
    with_pane(id, fn s, pane ->
      {line, col} = view(s, pane).cursor
      {s, {:ok, {line + 1, col + 1}}}
    end)
  end

  @doc "The selection as `%{type:, from:, to:}` with both ends included, or nil."
  @spec get_selection(id) :: {:ok, map | nil} | {:error, :no_such_node}
  def get_selection(id) do
    with_pane(id, fn s, pane -> {s, {:ok, selection(view(s, pane))}} end)
  end

  @doc """
  Act on a node.

    * `:focus`
    * `{:set_cursor, {line, column}}`
    * `{:scroll_to, line}` — make a line the first one shown
    * `{:insert, text}` — insert at the cursor, as one undo step
    * `:activate` — on a list: what Enter does on the current row

  On `:menu_bar`:

    * `{:open, title}` — open a menu, as a click on its title does
    * `:close`
    * `{:choose, title, label}` — choose an item, as a click on it does;
      `{:error, :disabled}` when it cannot be chosen now
  """
  @spec perform(id, term) :: :ok | {:error, term}
  def perform(:menu_bar, action) do
    Workspace.update(fn s ->
      case menu_act(s, action) do
        {:ok, s} -> {s, :ok}
        {:error, reason} -> {s, {:error, reason}}
      end
    end)
  end

  def perform(id, action) do
    with_pane(id, fn s, pane -> act(s, pane, action) end)
  end

  defp menu_act(%{menu: %{shown: false}}, _action), do: {:error, :no_such_node}

  defp menu_act(s, {:open, title}) do
    case Enum.find_index(s.menu.menus, &(&1.title == title)) do
      nil -> {:error, :no_such_item}
      index -> {:ok, %{Workspace.dismiss(s) | menu: Menu.open(s.menu, index, MenuBar.ctx(s))}}
    end
  end

  defp menu_act(s, :close), do: {:ok, %{s | menu: Menu.close(s.menu)}}
  defp menu_act(s, {:choose, title, label}), do: MenuBar.choose(Workspace.dismiss(s), title, label)
  defp menu_act(_s, action), do: {:error, {:unsupported, action}}

  defp act(s, pane, :focus), do: {Session.focus_pane(s, pane), :ok}

  defp act(s, pane, {:set_cursor, {line, col}}) do
    result(Session.buf(s, {:goto, {line - 1, col - 1}}, pane: pane))
  end

  defp act(s, pane, {:scroll_to, line}),
    do: result(Session.buf(s, {:scroll_to, line - 1}, pane: pane))

  defp act(s, pane, {:insert, text}) do
    with {:ok, s} <- Session.buf(s, {:insert_begin, :before}, pane: pane),
         {:ok, s} <- Session.buf(s, {:insert_text, text}, pane: pane) do
      result(Session.buf(s, :insert_end, pane: pane))
    else
      {:error, s} -> {s, {:error, s.message && s.message.text}}
    end
  end

  defp act(s, pane, :activate) do
    s = Session.focus_pane(s, pane)
    {status, s} = Workspace.command(s, "list.action", %{args: [:activate]})
    {s, status}
  end

  defp act(s, _pane, action), do: {s, {:error, {:unsupported, action}}}

  defp result({:ok, s}), do: {s, :ok}
  defp result({:error, s}), do: {s, {:error, s.message && s.message.text}}

  # ── nodes ───────────────────────────────────────────────────────────────

  defp pane_node(s, pane, rect) do
    {_, doc} = Session.doc_of(s, pane)
    info = Document.info(doc.pid)
    view = Document.view(doc.pid, pane)
    {line, col} = view.cursor
    list? = info.kind == :list

    %{
      id: {if(list?, do: :list, else: :editor), pane},
      role: if(list?, do: :list, else: :text_editor),
      label: info.name,
      focused:
        pane == Session.focus(s) and s.picker == nil and s.vim.mode != :cmdline and
          not Menu.open?(s.menu),
      editable: not info.read_only,
      modified: info.dirty,
      cursor: {line + 1, col + 1},
      selection: selection(view),
      lines: info.lines,
      visible: {view.top + 1, min(view.top + view.rows, info.lines)},
      actions:
        if(list?,
          do: [:focus, :set_cursor, :scroll_to, :activate],
          else: [:focus, :set_cursor, :scroll_to, :insert]
        ),
      bounds: bounds(rect, s)
    }
  end

  defp line_nodes(s) do
    line =
      case s.vim.cmdline do
        nil ->
          []

        %{label: label, text: text} ->
          [
            %{
              id: :command_line,
              role: :text_input,
              label: label,
              value: text,
              focused: s.picker == nil and not Menu.open?(s.menu),
              actions: []
            }
          ]
      end

    message =
      case s.message do
        nil ->
          []

        %{text: text, kind: kind} ->
          [
            %{
              id: :message,
              role: if(kind == :error, do: :alert, else: :status),
              value: text,
              focused: false,
              actions: []
            }
          ]
      end

    line ++ message
  end

  defp bar_nodes(s) do
    case Picker.snapshot(s) do
      nil ->
        []

      picker ->
        items = Enum.map(picker.items, & &1.label)

        [
          %{
            id: :command_bar,
            role: :combobox,
            label: picker.title,
            value: picker.query,
            items: items,
            selected: Enum.at(items, picker.selected - picker.offset),
            total: picker.total,
            focused: true,
            actions: []
          }
        ]
    end
  end

  defp selection(%{selection: nil}), do: nil

  defp selection(%{selection: %{type: type, from: {fl, fc}, to: {tl, tc}}}) do
    %{type: type, from: {fl + 1, fc + 1}, to: {tl + 1, tc + 1}}
  end

  # The menu bar, and the menu hanging from it while one is open. Each title
  # and each item says where it is, so a tool can point at it.
  defp menu_nodes(%{menu: %{shown: false}}), do: []

  defp menu_nodes(s) do
    view = MenuBar.snapshot(s)
    open = Enum.find(view.titles, &(&1.state == :open))

    bar = %{
      id: :menu_bar,
      role: :menu_bar,
      items:
        for t <- view.titles do
          %{label: t.title, open: t.state == :open, bounds: pixels({t.x, -1, t.w, 1}, s)}
        end,
      open: open && open.title,
      focused: false,
      actions: [:open, :close, :choose]
    }

    case view.dropdown do
      nil ->
        [bar]

      menu ->
        items =
          for %{kind: :item} = row <- menu.rows do
            row
            |> Map.take([:label, :hint, :enabled, :checked, :selected])
            |> Map.put(:bounds, pixels({menu.x, row.y, menu.w, 1}, s))
          end

        selected = Enum.find(items, & &1.selected)

        [
          bar,
          %{
            id: :menu,
            role: :menu,
            label: menu.title,
            items: items,
            selected: selected && selected.label,
            focused: true,
            actions: []
          }
        ]
    end
  end

  # Cells always; pixels when the font has been measured, which needs the window's assets.
  defp bounds(nil, _s), do: nil

  defp bounds({x, y, w, h} = rect, s) do
    %{cells: %{left: x, top: y, width: w, height: h}, pixels: pixels(rect, s)}
  end

  # Where a rectangle of cells is in the window. The grid starts under the
  # menu bar, and row -1 is the bar itself, whatever its height.
  defp pixels({x, y, w, h}, s) do
    m = VimScenic.GUI.Font.metrics()
    top = VimScenic.GUI.Font.top(s.menu.shown)

    if y < 0 do
      %{left: x * m.char_w, top: 0, width: w * m.char_w, height: top}
    else
      %{left: x * m.char_w, top: top + y * m.line_h, width: w * m.char_w, height: h * m.line_h}
    end
  rescue
    _ -> nil
  end

  defp view(s, pane) do
    {_, doc} = Session.doc_of(s, pane)
    Document.view(doc.pid, pane)
  end

  defp with_pane({kind, pane}, fun) when kind in [:editor, :list] do
    Workspace.update(fn s ->
      if is_map_key(s.panes, pane) and Layout.member?(s.layout, pane) do
        fun.(s, pane)
      else
        {s, {:error, :no_such_node}}
      end
    end)
  end

  defp with_pane(_id, _fun), do: {:error, :no_such_node}
end
