defmodule VimScenic.Core.Menu do
  @moduledoc """
  The menu bar: what is in it, where each part of it is, and what a key, the
  pointer or a click does to it.

  A menu is a title and a list of entries. An entry is `:divider` or an item:

      %{label: "Save", command: "buffer.save"}
      %{label: "Open Path…", ex: "e "}

  An item with `:command` runs that command. An item with `:ex` opens the
  command line with that text typed, for the user to finish. Nothing here
  runs anything: choosing an item returns it, and the caller acts on it.

  Whether an item can be chosen, whether it is ticked, and what is printed
  beside it are facts about the session, so the functions that need them
  take a context:

      %{size: {cols, rows}, facts: %{diff: true, ...}, hint: fn item -> "Ctrl-w v" end}

  An item with `enabled: :diff` can be chosen while `facts.diff` is true, and
  one with `checked: :tree` is ticked while `facts.tree` is.

  Geometry is in cells. Columns count from the left of the window. Rows
  count from the top of the pane area, so the bar itself is above row 0 and
  anything with a negative row is on it. A dropdown hangs from row 0 over
  the panes; an item is one row tall and a divider half a row. A dropdown
  taller than the window shows as many entries as fit and scrolls.
  """

  alias VimScenic.Core.Keys

  defstruct menus: [], shown: true, open: nil, selected: nil, hover: nil, offset: 0

  @type item :: %{required(:label) => String.t(), optional(atom) => term}
  @type entry :: item | :divider
  @type menu :: %{id: String.t(), title: String.t(), key: String.t() | nil, items: [entry]}
  @type ctx :: %{
          required(:size) => {integer, integer},
          optional(:facts) => map,
          optional(:hint) => (item -> String.t()),
          optional(:doc) => (item -> String.t())
        }
  @type t :: %__MODULE__{
          menus: [menu],
          shown: boolean,
          open: non_neg_integer | nil,
          selected: non_neg_integer | nil,
          hover: non_neg_integer | nil,
          offset: non_neg_integer
        }

  # rows of padding above and below a dropdown's entries
  @pad 0.25
  @divider 0.5
  @min_width 18

  @spec new([menu]) :: t
  def new(menus \\ default()), do: %__MODULE__{menus: menus}

  @doc "The menus vim_scenic ships with."
  @spec default() :: [menu]
  def default do
    [
      menu("File", "f", [
        item("New File", "buffer.new"),
        item("Open File…", "picker.files"),
        ex("Open Path…", "e "),
        ex("Open Folder…", "cd "),
        :divider,
        item("Save", "buffer.save"),
        ex("Save As…", "saveas "),
        item("Save All", "buffer.save_all"),
        :divider,
        item("Close Buffer", "buffer.delete"),
        item("Quit", "editor.quit")
      ]),
      menu("Edit", "e", [
        item("Undo", "edit.undo", hint: "u"),
        item("Redo", "edit.redo", hint: "Ctrl-r"),
        :divider,
        item("Cut", "edit.cut", hint: ~s("+d)),
        item("Copy", "edit.copy", hint: ~s("+y)),
        item("Paste", "edit.paste", hint: ~s("+P)),
        :divider,
        item("Select All", "edit.select_all", hint: "ggVG")
      ]),
      menu("Search", "s", [
        item("Find…", "find.open", hint: "/"),
        item("Find Next", "find.next", hint: "n"),
        item("Find Previous", "find.previous", hint: "N"),
        ex("Replace…", "%s/", visual_ex: "s/"),
        item("Clear Highlight", "search.clear_highlight"),
        :divider,
        ex("Find in Project…", "grep "),
        item("Find as You Type…", "picker.grep"),
        ex("Replace in Project…", "Replace "),
        :divider,
        item("Show Results", "search.results", enabled: :results),
        item("Next Result", "search.next_result", enabled: :results),
        item("Previous Result", "search.previous_result", enabled: :results)
      ]),
      menu("View", "v", [
        item("File Tree", "tree.toggle", checked: :tree),
        item("Reveal File in Tree", "tree.reveal"),
        item("Changed Files", "diff.toggle", hint: ":Changes", checked: :diff),
        :divider,
        item("Split Right", "pane.split_vertical"),
        item("Split Down", "pane.split_horizontal"),
        item("Next Pane", "pane.focus_next", enabled: :panes),
        item("Close Pane", "pane.close", enabled: :split),
        item("Close Other Panes", "pane.only", enabled: :split),
        :divider,
        item("Menu Bar", "menu.toggle", checked: :menubar)
      ]),
      menu("Go", "g", [
        item("Go to Buffer…", "picker.buffers"),
        item("Go to Line…", "go.line", hint: ":N", prompt: "Go to line: "),
        :divider,
        item("Next Buffer", "buffer.next"),
        item("Previous Buffer", "buffer.previous"),
        :divider,
        item("Next Change", "diff.next_hunk", enabled: :diff),
        item("Previous Change", "diff.previous_hunk", enabled: :diff),
        item("Next Changed File", "diff.next_file", enabled: :diff),
        item("Previous Changed File", "diff.previous_file", enabled: :diff)
      ]),
      menu("Tools", "t", [
        item("Command Bar…", "command.palette"),
        :divider,
        ex("Evaluate Elixir…", "eval "),
        item("Evaluate Buffer", "eval.buffer"),
        :divider,
        item("Open Buffers", "buffer.list"),
        item("Registers", "registers.show"),
        item("Settings (init.exs)", "config.edit")
      ]),
      menu("Help", "h", [
        item("Commands and Keys", "help.open"),
        item("About VimScenic", "help.about")
      ])
    ]
  end

  @doc "A menu. `key` is the letter that opens it with Alt, or nil."
  @spec menu(String.t(), String.t() | nil, [entry]) :: menu
  def menu(title, key \\ nil, items) do
    %{id: String.downcase(title), title: title, key: key, items: items}
  end

  @doc "An item that runs a command. Options: `:args`, `:hint`, `:prompt`, `:enabled`, `:checked`."
  @spec item(String.t(), String.t(), keyword) :: item
  def item(label, command, opts \\ []) do
    Map.merge(%{label: label, command: command}, Map.new(opts))
  end

  @doc "An item that opens the command line with `text` typed. `:visual_ex` is typed instead over a selection."
  @spec ex(String.t(), String.t(), keyword) :: item
  def ex(label, text, opts \\ []), do: Map.merge(%{label: label, ex: text}, Map.new(opts))

  @doc """
  Add an entry to the menu with this title, making the menu when there is
  none. A new menu goes before Help, which stays last.
  """
  @spec add(t, String.t(), entry) :: t
  def add(%__MODULE__{menus: menus} = m, title, entry) do
    id = String.downcase(title)

    menus =
      if Enum.any?(menus, &(&1.id == id)) do
        Enum.map(menus, fn
          %{id: ^id} = menu -> %{menu | items: menu.items ++ [entry]}
          menu -> menu
        end)
      else
        {last, rest} = Enum.split_with(menus, &(&1.id == "help"))
        rest ++ [menu(title, nil, [entry])] ++ last
      end

    %{m | menus: menus}
  end

  # ── state ───────────────────────────────────────────────────────────────

  @spec open?(t) :: boolean
  def open?(%__MODULE__{open: open}), do: open != nil

  @doc "The position of the menu with an id, or nil."
  @spec index(t, String.t()) :: non_neg_integer | nil
  def index(%__MODULE__{menus: menus}, id), do: Enum.find_index(menus, &(&1.id == id))

  @doc """
  Open a menu by position. With `select: true` its first item that can be
  chosen is selected, as when it is opened from the keyboard. Opening shows
  the bar if it was hidden.
  """
  @spec open(t, non_neg_integer, ctx, keyword) :: t
  def open(%__MODULE__{menus: menus} = m, index, ctx, opts \\ []) do
    if index >= 0 and index < length(menus) do
      m = %{m | shown: true, open: index, selected: nil, offset: 0}
      if opts[:select], do: step(m, 1, ctx), else: m
    else
      m
    end
  end

  @spec close(t) :: t
  def close(%__MODULE__{} = m), do: %{m | open: nil, selected: nil, offset: 0}

  @doc "Show or hide the bar. Hiding it closes an open menu."
  @spec show(t, boolean) :: t
  def show(%__MODULE__{} = m, true), do: %{m | shown: true}
  def show(%__MODULE__{} = m, false), do: %{close(m) | shown: false, hover: nil}

  # ── geometry ────────────────────────────────────────────────────────────

  @doc "Where each title is on the bar: `%{index:, id:, title:, key:, x:, w:}`, in columns."
  @spec titles(t) :: [map]
  def titles(%__MODULE__{menus: menus}) do
    {titles, _} =
      menus
      |> Enum.with_index()
      |> Enum.map_reduce(1, fn {menu, index}, x ->
        # a column of space either side of the word
        w = String.length(menu.title) + 2
        {%{index: index, id: menu.id, title: menu.title, key: menu.key, x: x, w: w}, x + w}
      end)

    titles
  end

  @doc """
  The open menu as it is laid out, or nil when none is open:

      %{index:, x:, w:, h:, label_x:, above:, below:,
        entries: [%{index:, y:, h:, entry:}]}

  `entries` are the ones in sight; `above` and `below` say whether more are
  scrolled out of it. `label_x` is the column, inside the dropdown, where
  labels start: past the tick when any item has one.
  """
  @spec dropdown(t, ctx) :: map | nil
  def dropdown(%__MODULE__{open: nil}, _ctx), do: nil

  def dropdown(%__MODULE__{menus: menus, open: open} = m, %{size: {cols, rows}} = ctx) do
    menu = Enum.at(menus, open)
    title = Enum.at(titles(m), open)
    items = Enum.reject(menu.items, &(&1 == :divider))
    label_x = if Enum.any?(items, &is_map_key(&1, :checked)), do: 3, else: 1
    labels = items |> Enum.map(&String.length(&1.label)) |> Enum.max(fn -> 0 end)
    hints = items |> Enum.map(&String.length(hint(&1, ctx))) |> Enum.max(fn -> 0 end)
    hint_block = if hints > 0, do: hints + 3, else: 0
    w = (label_x + labels + hint_block + 1) |> max(@min_width) |> min(max(cols, 1))
    x = title.x |> min(cols - w) |> max(0)

    heights = Enum.map(menu.items, &height/1)
    room = max(rows - 2 * @pad, 1.0)
    offset = m.offset |> min(max_offset(heights, room)) |> max(0)

    {entries, _} =
      menu.items
      |> Enum.zip(heights)
      |> Enum.with_index()
      |> Enum.drop(offset)
      |> Enum.reduce_while({[], @pad}, fn {{entry, h}, index}, {acc, y} ->
        if y + h <= room + @pad,
          do: {:cont, {[%{index: index, y: y, h: h, entry: entry} | acc], y + h}},
          else: {:halt, {acc, y}}
      end)

    entries = Enum.reverse(entries)
    bottom = entries |> Enum.map(&(&1.y + &1.h)) |> Enum.max(fn -> @pad end)

    %{
      index: open,
      x: x,
      w: w,
      h: bottom + @pad,
      label_x: label_x,
      offset: offset,
      above: offset > 0,
      below: offset + length(entries) < length(menu.items),
      entries: entries
    }
  end

  defp height(:divider), do: @divider
  defp height(_item), do: 1.0

  # The furthest a list of this many heights can be scrolled: the first
  # offset from which everything left fits.
  defp max_offset(heights, room) do
    heights
    |> Enum.reverse()
    |> Enum.reduce_while({0.0, length(heights)}, fn h, {sum, offset} ->
      if sum + h <= room, do: {:cont, {sum + h, offset - 1}}, else: {:halt, {sum, offset}}
    end)
    |> elem(1)
  end

  @doc """
  What is at a point, given in cells (fractions allowed):

    * `{:title, index}` — a title on the bar
    * `:bar` — the bar, beside the titles
    * `{:item, index}` — an item of the open menu that can be chosen
    * `:menu` — the open menu, on a divider, its edge or an item that cannot be chosen
    * `nil` — anything else
  """
  @spec at(t, {number, number}, ctx) :: {:title, integer} | {:item, integer} | :bar | :menu | nil
  def at(%__MODULE__{shown: true} = m, {x, y}, _ctx) when y < 0 do
    case Enum.find(titles(m), &(x >= &1.x and x < &1.x + &1.w)) do
      nil -> :bar
      title -> {:title, title.index}
    end
  end

  def at(%__MODULE__{} = m, {x, y}, ctx) do
    case dropdown(m, ctx) do
      %{x: left, w: w, h: h, entries: entries}
      when x >= left and x < left + w and y >= 0 and y < h ->
        case Enum.find(entries, &(y >= &1.y and y < &1.y + &1.h)) do
          %{entry: entry, index: index} when entry != :divider ->
            if enabled?(entry, ctx), do: {:item, index}, else: :menu

          _ ->
            :menu
        end

      _ ->
        nil
    end
  end

  # ── what happens to it ──────────────────────────────────────────────────

  @doc """
  The pointer moved to a point, or left the window (`nil`). Over a title
  the title lights; while a menu is open, the menu under the pointer opens
  and the item under it is selected.
  """
  @spec pointer(t, {number, number} | nil, ctx) :: t
  def pointer(%__MODULE__{} = m, nil, _ctx), do: %{m | hover: nil}

  def pointer(%__MODULE__{} = m, point, ctx) do
    case at(m, point, ctx) do
      {:title, index} when m.open != nil and m.open != index ->
        %{open(m, index, ctx) | hover: index}

      {:title, index} ->
        %{m | hover: index}

      {:item, index} ->
        %{m | hover: nil, selected: index}

      _ ->
        %{m | hover: nil}
    end
  end

  @doc """
  A click at a point. Returns the menu and what the click came to:

    * `:menu` — it was on the bar or in the open menu, and is dealt with
    * `{:run, item}` — an item was chosen; the menu is closed
    * `:pass` — it was somewhere else; an open menu is closed, and the click
      belongs to whatever is under it
  """
  @spec click(t, {number, number}, ctx) :: {t, :menu | :pass | {:run, item}}
  def click(%__MODULE__{} = m, point, ctx) do
    case at(m, point, ctx) do
      {:title, index} when m.open == index -> {close(m), :menu}
      {:title, index} -> {%{open(m, index, ctx) | hover: index}, :menu}
      :bar -> {close(m), :menu}
      {:item, index} -> {close(m), {:run, entry(m, index)}}
      :menu -> {m, :menu}
      nil -> {close(m), :pass}
    end
  end

  @doc "The wheel turned over a point. An open menu that does not fit scrolls; `:pass` when it was not over a menu."
  @spec scroll(t, {number, number}, integer, ctx) :: {t, :menu | :pass}
  def scroll(%__MODULE__{} = m, point, lines, ctx) do
    case at(m, point, ctx) do
      nil ->
        {m, :pass}

      _over_a_menu ->
        case dropdown(m, ctx) do
          nil ->
            {m, :menu}

          %{offset: offset} ->
            step = if lines > 0, do: 1, else: -1
            # dropdown/2 keeps the offset in range
            moved = dropdown(%{m | offset: max(offset + step, 0)}, ctx)
            {%{m | offset: moved.offset}, :menu}
        end
    end
  end

  @doc """
  A key while a menu is open. Returns the menu and `{:run, item}` when the
  key chose one. Keys with no meaning here are swallowed: nothing is typed
  into the buffer under an open menu.
  """
  @spec key(t, Keys.key(), ctx) :: {t, nil | {:run, item}}
  def key(%__MODULE__{open: nil} = m, _key, _ctx), do: {m, nil}

  def key(%__MODULE__{} = m, key, ctx) do
    case key do
      k when k in ["<Esc>", "<C-c>", "<C-[>", "<F10>"] ->
        {close(m), nil}

      k when k in ["<Left>", "h", "<S-Tab>"] ->
        {switch(m, -1, ctx), nil}

      k when k in ["<Right>", "l", "<Tab>"] ->
        {switch(m, 1, ctx), nil}

      k when k in ["<Down>", "j", "<C-n>"] ->
        {step(m, 1, ctx), nil}

      k when k in ["<Up>", "k", "<C-p>"] ->
        {step(m, -1, ctx), nil}

      "<Home>" ->
        {step(%{m | selected: nil}, 1, ctx), nil}

      "<End>" ->
        {step(%{m | selected: nil}, -1, ctx), nil}

      k when k in ["<CR>", " "] ->
        choose(m, ctx)

      "<M-" <> _ ->
        case Enum.find(titles(m), &("<M-#{&1.key}>" == key)) do
          nil -> {m, nil}
          %{index: index} when index == m.open -> {close(m), nil}
          %{index: index} -> {open(m, index, ctx, select: true), nil}
        end

      _ ->
        {m, nil}
    end
  end

  defp choose(%__MODULE__{selected: nil} = m, ctx), do: {step(m, 1, ctx), nil}

  defp choose(%__MODULE__{selected: selected} = m, ctx) do
    item = entry(m, selected)
    if enabled?(item, ctx), do: {close(m), {:run, item}}, else: {m, nil}
  end

  # The menu to the left or right, around the ends, with its first item selected.
  defp switch(%__MODULE__{menus: menus, open: open} = m, by, ctx) do
    open(m, Integer.mod(open + by, length(menus)), ctx, select: true)
  end

  # The next item that can be chosen, up or down, around the ends. With
  # nothing selected, down starts at the top and up at the bottom.
  defp step(%__MODULE__{menus: menus, open: open, selected: selected} = m, by, ctx) do
    items = Enum.at(menus, open).items
    count = length(items)
    from = selected || if(by > 0, do: -1, else: count)

    next =
      Enum.find(1..count//1, fn n ->
        entry = Enum.at(items, Integer.mod(from + by * n, count))
        entry != :divider and enabled?(entry, ctx)
      end)

    case next do
      nil -> m
      n -> reveal(%{m | selected: Integer.mod(from + by * n, count)}, ctx)
    end
  end

  # Scroll a menu that does not fit until the selected item is in sight.
  defp reveal(%__MODULE__{selected: selected} = m, ctx) do
    m = if selected < m.offset, do: %{m | offset: selected}, else: m
    %{entries: entries, offset: offset} = dropdown(m, ctx)

    cond do
      Enum.any?(entries, &(&1.index == selected)) -> %{m | offset: offset}
      entries == [] -> m
      true -> reveal(%{m | offset: offset + 1}, ctx)
    end
  end

  defp entry(%__MODULE__{menus: menus, open: open}, index) do
    menus |> Enum.at(open) |> Map.fetch!(:items) |> Enum.at(index)
  end

  @doc "The item of the menu titled `title` whose label is `label`, or nil."
  @spec find(t, String.t(), String.t()) :: {non_neg_integer, item} | nil
  def find(%__MODULE__{menus: menus}, title, label) do
    Enum.find_value(Enum.with_index(menus), fn {menu, index} ->
      if menu.title == title do
        Enum.find_value(menu.items, fn
          %{label: ^label} = item -> {index, item}
          _ -> nil
        end)
      end
    end)
  end

  @spec enabled?(item, ctx) :: boolean
  def enabled?(%{enabled: fact}, ctx), do: !!Map.get(ctx[:facts] || %{}, fact)
  def enabled?(_item, _ctx), do: true

  defp checked(%{checked: fact}, ctx), do: !!Map.get(ctx[:facts] || %{}, fact)
  defp checked(_item, _ctx), do: nil

  defp hint(item, ctx) do
    case ctx[:hint] do
      nil -> item[:hint] || ""
      fun -> fun.(item)
    end
  end

  # What an item does, in a line: the description of the command it runs.
  defp doc(item, ctx) do
    case ctx[:doc] do
      nil -> ""
      fun -> fun.(item)
    end
  end

  # ── what the view draws ─────────────────────────────────────────────────

  @doc """
  Everything a view needs to draw the bar and the open menu, already laid
  out:

      %{shown: true, cols: 120,
        titles: [%{title: "File", x: 1, w: 6, underline: 0, state: :open | :hover | nil}],
        dropdown: nil | %{title:, x:, w:, h:, label_x:, above:, below:, tip:,
          rows: [%{kind: :item, index:, y:, label:, hint:, doc:, enabled:, checked:, selected:}
                 | %{kind: :divider, y:}]}}

  `underline` is the position in the title of the letter that opens it with
  Alt, or nil. `doc` is what the item does, in a line, and `tip` the `doc` of
  the item that is selected, for showing while the menu is open.
  """
  @spec view(t, ctx) :: map
  def view(%__MODULE__{} = m, %{size: {cols, _}} = ctx) do
    titles =
      for t <- titles(m) do
        state =
          cond do
            m.open == t.index -> :open
            m.hover == t.index -> :hover
            true -> nil
          end

        %{title: t.title, x: t.x, w: t.w, underline: underline(t), state: state}
      end

    %{shown: m.shown, cols: cols, titles: titles, dropdown: if(m.shown, do: rows(m, ctx))}
  end

  defp underline(%{key: nil}), do: nil

  defp underline(%{key: key, title: title}) do
    title
    |> String.downcase()
    |> String.graphemes()
    |> Enum.find_index(&(&1 == key))
  end

  defp rows(m, ctx) do
    case dropdown(m, ctx) do
      nil ->
        nil

      dropdown ->
        rows =
          for %{index: index, y: y, entry: entry} <- dropdown.entries do
            case entry do
              :divider ->
                %{kind: :divider, index: index, y: y}

              item ->
                %{
                  kind: :item,
                  index: index,
                  y: y,
                  label: item.label,
                  hint: hint(item, ctx),
                  doc: doc(item, ctx),
                  enabled: enabled?(item, ctx),
                  checked: checked(item, ctx),
                  selected: m.selected == index
                }
            end
          end

        tip =
          Enum.find_value(rows, &((&1.kind == :item and &1.selected and &1.doc != "") && &1.doc))

        dropdown
        |> Map.take([:x, :w, :h, :label_x, :above, :below])
        |> Map.merge(%{title: Enum.at(m.menus, m.open).title, rows: rows, tip: tip})
    end
  end
end
