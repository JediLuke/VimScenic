defmodule VimScenic.Runtime.MenuBar do
  @moduledoc """
  The menu bar in the session: what it knows about the editor, and what
  choosing an item does.

  The bar itself is `VimScenic.Core.Menu`, which is pure. This module gives it
  the facts it asks for (is the tree open, is there more than one pane, what
  key is bound to a command) and carries out the item it hands back, which
  is always one of two things: run a command that is already in the
  registry, or open the command line with the start of one typed.

  A menu never changes the mode on its way open, so a selection is still
  there for Copy and an insert carries on after Paste.
  """

  alias VimScenic.Core.{Keymap, Keys, Layout, Menu, Vim}
  alias VimScenic.Runtime.{Session, Workspace}

  def commands do
    [
      %{
        name: "menu.open",
        doc: "Open a menu from the keyboard: the first, or the one a key binding names",
        run: &open/2
      },
      %{
        name: "menu.toggle",
        doc: "Show or hide the menu bar",
        ex: ~w(Menubar),
        run: &toggle/2
      }
    ]
  end

  defp open(s, args) do
    index = with [id | _] <- args.args, index when index != nil <- Menu.index(s.menu, id), do: index
    index = if is_integer(index), do: index, else: 0
    %{s | menu: Menu.open(s.menu, index, ctx(s), select: true)}
  end

  defp toggle(s, _args) do
    if s.menu.shown do
      Session.info(
        %{s | menu: Menu.show(s.menu, false)},
        "Menu bar hidden. F10 or :Menubar brings it back"
      )
    else
      %{s | menu: Menu.show(s.menu, true)}
    end
  end

  # ── what the bar is told about the session ──────────────────────────────

  @doc "The context `VimScenic.Core.Menu` works in: the window's size, facts about the session, and how to print an item's keys."
  def ctx(%Session{} = s) do
    %{size: s.size, facts: facts(s), hint: &hint(s, &1), doc: &doc(s, &1)}
  end

  # What an item does: the description of the command it runs, or of the
  # command its `:` line begins with.
  defp doc(s, %{command: name}), do: (s.commands[name] || %{doc: ""}).doc

  defp doc(s, %{ex: text}) do
    case Workspace.ex_lookup(s, text) do
      {:ok, name} -> s.commands[name].doc
      {:error, _} -> ""
    end
  end

  defp facts(s) do
    tree = s.special[:tree]

    %{
      tree: tree != nil and Enum.any?(s.panes, fn {_, pane} -> pane.doc == tree end),
      diff: s.diff != nil,
      results: s.special[:search] != nil,
      split: length(Layout.main_panes(s.layout)) > 1,
      panes: length(Layout.panes(s.layout)) > 1,
      menubar: s.menu.shown
    }
  end

  # What to print beside an item: the key bound to its command, or failing
  # that the keys the item names itself, or the command's `:` name.
  defp hint(_s, %{ex: text}), do: ":" <> String.trim(text)

  defp hint(s, %{command: name} = item) do
    args = item[:args] || []
    # the keys mapped to it, then those it ships with
    mapped =
      for table <- VimScenic.Runtime.Mappings.tables(s),
          %{rhs: {:command, ^name, ^args}, lhs: lhs} <- VimScenic.Core.Maps.list(table, :normal),
          do: Keys.format(lhs)

    bound = mapped ++ for {:normal, keys, {^name, ^args}} <- Keymap.to_list(s.keymap), do: keys

    cond do
      bound != [] -> bound |> Enum.min_by(&String.length/1) |> Keys.describe()
      item[:hint] -> item.hint
      true -> ex_name(s.commands[name])
    end
  end

  defp ex_name(%{ex: [name | _]}), do: VimScenic.Runtime.Commands.ex_short(name)
  defp ex_name(_command), do: ""

  # ── input ───────────────────────────────────────────────────────────────

  @doc "A key while a menu is open."
  def key(%Session{} = s, key) do
    {menu, result} = Menu.key(s.menu, key, ctx(s))
    chosen(%{s | menu: menu}, result)
  end

  @doc """
  A click at a point, in cells. `{:menu, session}` when the bar or an open
  menu took it; `{:pass, session}` when it belongs to what is underneath
  (an open menu has been closed by it).
  """
  def click(%Session{} = s, point) do
    ctx = ctx(s)

    # A click on the bar ends a command line or the command bar, as Escape
    # would, and drops a command half typed: the menu gets the keys now.
    s = if Menu.at(s.menu, point, ctx) != nil, do: Workspace.dismiss(s), else: s

    case Menu.click(s.menu, point, ctx) do
      {menu, :pass} -> {:pass, %{s | menu: menu}}
      {menu, result} -> {:menu, chosen(%{s | menu: menu}, result)}
    end
  end

  @doc "The wheel over a point: `{:menu, session}` when it was over the bar or an open menu."
  def scroll(%Session{} = s, point, lines) do
    {menu, result} = Menu.scroll(s.menu, point, lines, ctx(s))
    {result, %{s | menu: menu}}
  end

  @doc "The bar after the pointer moved to a point, or left the window (`nil`)."
  def pointer(%Session{} = s, point), do: Menu.pointer(s.menu, point, ctx(s))

  defp chosen(s, {:run, item}), do: run(s, item)
  defp chosen(s, _nothing), do: s

  @doc """
  Choose an item by its menu's title and its own label, as a click on it
  would. `{:error, :no_such_item}` or `{:error, :disabled}` when it cannot be.
  """
  def choose(%Session{} = s, title, label) do
    case Menu.find(s.menu, title, label) do
      nil ->
        {:error, :no_such_item}

      {_index, item} ->
        if Menu.enabled?(item, ctx(s)),
          do: {:ok, run(%{s | menu: Menu.close(s.menu)}, item)},
          else: {:error, :disabled}
    end
  end

  # ── carrying an item out ────────────────────────────────────────────────

  @doc "Do what an item says."
  def run(%Session{} = s, %{ex: text} = item) do
    # Over a selection the command line starts with its range, and an item
    # can say what to type after that instead.
    {s, text} =
      if s.vim.mode in [:visual, :visual_line, :visual_block] and item[:visual_ex],
        do: {s, item.visual_ex},
        else: {Session.leave_mode(s), text}

    s = Workspace.type(s, ":")
    %{s | vim: Vim.type(s.vim, text)}
  end

  def run(%Session{} = s, %{command: name} = item) do
    case s.commands[name] do
      # a command that needs to be told something asks for it
      %{arg: label} when is_binary(label) and not is_map_key(item, :args) ->
        s = Session.leave_mode(s)
        prompt = item[:prompt] || "#{name} (#{label}): "
        %{s | vim: Vim.prompt(s.vim, prompt, {:command, name})}

      _ ->
        {_, s} = Workspace.command(s, name, %{args: item[:args] || []})
        s
    end
  end

  # ── what is published ───────────────────────────────────────────────────

  @doc "What the view draws: see `VimScenic.Core.Menu.view/2`."
  def snapshot(%Session{} = s), do: Menu.view(s.menu, ctx(s))

  @doc "What the selected item of the open menu does, in a line, or `nil`."
  def tip(%Session{} = s) do
    case snapshot(s) do
      %{dropdown: %{tip: tip}} when is_binary(tip) -> tip
      _ -> nil
    end
  end
end
