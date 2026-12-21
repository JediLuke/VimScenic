defmodule VimScenic.Core.MenuTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.{Keys, Menu}

  @facts %{tree: false, diff: false, results: false, split: false, panes: false, menubar: true}

  defp ctx(opts \\ []) do
    %{size: opts[:size] || {120, 40}, facts: Map.merge(@facts, Map.new(opts[:facts] || []))}
  end

  # a small bar of its own, so the tests do not move when the shipped menus do
  defp small do
    Menu.new([
      Menu.menu("File", "f", [
        Menu.item("New", "buffer.new"),
        Menu.item("Save", "buffer.save", hint: ":w"),
        :divider,
        Menu.item("Compare", "diff.open", enabled: :diff),
        Menu.item("Tree", "tree.toggle", checked: :tree),
        Menu.ex("Open…", "e ")
      ]),
      Menu.menu("Edit", "e", [Menu.item("Undo", "edit.undo", hint: "u")]),
      Menu.menu("Help", "h", [:divider, Menu.item("About", "help.about")])
    ])
  end

  defp opened(index \\ 0, opts \\ []), do: Menu.open(small(), index, ctx(), opts)
  defp label(m), do: m.selected && Enum.at(Enum.at(m.menus, m.open).items, m.selected).label

  defp press(m, keys, ctx \\ ctx()),
    do: Enum.reduce(Keys.parse(keys), m, &elem(Menu.key(&2, &1, ctx), 0))

  describe "the menus that ship" do
    test "each has a title, a letter of that title for Alt, and no letter is used twice" do
      menus = Menu.default()
      keys = Enum.map(menus, & &1.key)
      assert keys == Enum.uniq(keys)

      for menu <- menus do
        assert menu.key in (menu.title |> String.downcase() |> String.graphemes())
        assert menu.id == String.downcase(menu.title)
      end
    end

    test "every item runs a command or starts a command line, never both" do
      for menu <- Menu.default(), item <- menu.items, item != :divider do
        assert is_binary(item.label) and item.label != ""
        assert is_map_key(item, :command) != is_map_key(item, :ex), inspect(item)
      end
    end

    test "no menu starts or ends with a divider, or has two in a row" do
      for menu <- Menu.default() do
        assert hd(menu.items) != :divider
        assert List.last(menu.items) != :divider

        for [a, b] <- Enum.chunk_every(menu.items, 2, 1, :discard) do
          refute a == :divider and b == :divider
        end
      end
    end

    test "no label is used twice in one menu" do
      for menu <- Menu.default() do
        labels = for %{label: label} <- menu.items, do: label
        assert labels == Enum.uniq(labels)
      end
    end
  end

  describe "the bar" do
    test "titles sit side by side from the second column, a column of space either side of each" do
      assert [
               %{index: 0, id: "file", title: "File", x: 1, w: 6},
               %{index: 1, id: "edit", title: "Edit", x: 7, w: 6},
               %{index: 2, id: "help", title: "Help", x: 13, w: 6}
             ] = Menu.titles(small())
    end

    test "a point above row 0 is on the bar: on a title, or beside them" do
      m = small()
      assert Menu.at(m, {1, -1}, ctx()) == {:title, 0}
      assert Menu.at(m, {6.9, -0.1}, ctx()) == {:title, 0}
      assert Menu.at(m, {7, -1}, ctx()) == {:title, 1}
      assert Menu.at(m, {0.5, -1}, ctx()) == :bar
      assert Menu.at(m, {40, -1}, ctx()) == :bar
    end

    test "with no menu open, nothing below the bar belongs to it" do
      assert Menu.at(small(), {2, 0}, ctx()) == nil
    end

    test "a hidden bar is nowhere" do
      m = Menu.show(small(), false)
      assert Menu.at(m, {2, -1}, ctx()) == nil
      refute Menu.view(m, ctx()).shown
    end

    test "hiding the bar closes the open menu, and opening one shows the bar again" do
      m = Menu.show(opened(), false)
      refute Menu.open?(m)
      refute m.shown
      m = Menu.open(m, 1, ctx())
      assert m.shown and m.open == 1
    end
  end

  describe "opening" do
    test "opens with nothing selected, or with the first item when asked" do
      assert opened().selected == nil
      assert label(opened(0, select: true)) == "New"
    end

    test "the first item is the first that can be chosen: a divider is passed over" do
      assert label(opened(2, select: true)) == "About"
    end

    test "a position that is no menu changes nothing" do
      assert Menu.open(small(), 7, ctx()) == small()
      assert Menu.open(small(), -1, ctx()) == small()
    end

    test "index/2 finds a menu by id" do
      assert Menu.index(small(), "edit") == 1
      assert Menu.index(small(), "nope") == nil
    end
  end

  describe "keys" do
    test "down and up move over the items that can be chosen, around the ends" do
      m = opened(0, select: true)
      assert label(press(m, "j")) == "Save"
      # the divider and Compare, which needs a diff, are passed over
      assert label(press(m, "jj")) == "Tree"
      assert label(press(m, "jjj")) == "Open…"
      assert label(press(m, "jjjj")) == "New"
      assert label(press(m, "k")) == "Open…"
      assert label(press(m, "<Down><C-n>")) == "Tree"
      assert label(press(m, "<Up><C-p>")) == "Tree"
    end

    test "an item that needs a fact can be reached while the fact holds" do
      m = opened(0, select: true)
      assert label(press(m, "jj", ctx(facts: [diff: true]))) == "Compare"
    end

    test "with nothing selected, down starts at the top and up at the bottom" do
      assert label(press(opened(), "j")) == "New"
      assert label(press(opened(), "k")) == "Open…"
    end

    test "Home and End go to the first and last item" do
      m = press(opened(0, select: true), "jj")
      assert label(press(m, "<Home>")) == "New"
      assert label(press(m, "<End>")) == "Open…"
    end

    test "left and right change menu, around the ends, selecting its first item" do
      m = opened(0, select: true)
      assert %{open: 1} = right = press(m, "l")
      assert label(right) == "Undo"
      assert %{open: 2} = press(m, "h")
      assert %{open: 0} = press(m, "<Right><Right><Right>")
      assert %{open: 1} = press(m, "<Tab>")
      assert %{open: 2} = press(m, "<S-Tab>")
      assert %{open: 2} = press(m, "<Left>")
    end

    test "Alt and a menu's letter goes to that menu; the open menu's letter closes it" do
      m = opened(0, select: true)
      assert %{open: 2} = press(m, "<M-h>")
      refute Menu.open?(press(m, "<M-f>"))
      # a letter no menu has
      assert press(m, "<M-q>") == m
    end

    test "Escape, Ctrl-c and F10 close it" do
      for key <- ["<Esc>", "<C-c>", "<F10>"] do
        refute Menu.open?(press(opened(0, select: true), key))
      end
    end

    test "Enter and Space choose the selected item and close the menu" do
      for key <- ["<CR>", " "] do
        {m, result} = Menu.key(press(opened(0, select: true), "j"), key, ctx())
        assert {:run, %{label: "Save", command: "buffer.save"}} = result
        refute Menu.open?(m)
      end
    end

    test "Enter with nothing selected selects the first item and chooses nothing" do
      {m, result} = Menu.key(opened(), "<CR>", ctx())
      assert result == nil
      assert label(m) == "New"
    end

    test "an item that stopped being available while selected cannot be chosen" do
      m = press(opened(0, select: true), "jj", ctx(facts: [diff: true]))
      assert label(m) == "Compare"
      assert {^m, nil} = Menu.key(m, "<CR>", ctx())
    end

    test "any other key is swallowed" do
      m = opened(0, select: true)
      assert {^m, nil} = Menu.key(m, "x", ctx())
      assert {^m, nil} = Menu.key(m, "<C-w>", ctx())
    end

    test "a key means nothing to a closed bar" do
      m = small()
      assert {^m, nil} = Menu.key(m, "j", ctx())
    end

    test "a menu with nothing that can be chosen keeps nothing selected" do
      m = Menu.new([Menu.menu("Only", nil, [Menu.item("Compare", "diff.open", enabled: :diff)])])
      m = Menu.open(m, 0, ctx(), select: true)
      assert m.selected == nil
      assert press(m, "j").selected == nil
    end
  end

  describe "the open menu's shape" do
    test "hangs from the first row under its title, wide enough for labels and keys" do
      d = Menu.dropdown(opened(), ctx())
      assert d.x == 1
      # tick column, the longest label ("Compare"), a gap, the longest key (":e"), a column
      assert d.label_x == 3
      assert d.w == 18
      assert [%{index: 0, y: 0.25, h: 1.0} | _] = d.entries
      assert length(d.entries) == 6
      refute d.above or d.below
    end

    test "an item is one row tall and a divider half a row" do
      d = Menu.dropdown(opened(), ctx())
      assert Enum.map(d.entries, & &1.y) == [0.25, 1.25, 2.25, 2.75, 3.75, 4.75]
      assert d.h == 6.0
    end

    test "labels start at the edge when no item has a tick" do
      assert Menu.dropdown(opened(1), ctx()).label_x == 1
    end

    test "grows with the keys printed beside its items" do
      wide = Map.put(ctx(), :hint, fn _item -> "Ctrl-Shift-Alt-F12" end)
      assert Menu.dropdown(opened(), wide).w == 3 + 7 + 3 + 18 + 1
    end

    test "moves left to stay inside a window it would run out of" do
      d = Menu.dropdown(opened(2), ctx(size: {24, 40}))
      assert d.x + d.w == 24
    end

    test "is never wider than the window" do
      d = Menu.dropdown(opened(), ctx(size: {10, 40}))
      assert d.x == 0 and d.w == 10
    end

    test "no menu open, no shape" do
      assert Menu.dropdown(small(), ctx()) == nil
    end
  end

  describe "a menu taller than the window" do
    defp short, do: ctx(size: {120, 3})

    test "shows as many entries as fit and says there are more below" do
      d = Menu.dropdown(Menu.open(small(), 0, short()), short())
      # New, Save and the divider under them: two and a half rows
      assert Enum.map(d.entries, & &1.index) == [0, 1, 2]
      assert d.below and not d.above
      assert d.h <= 3
    end

    test "moving the selection scrolls it into sight" do
      m = Menu.open(small(), 0, short(), select: true)
      m = press(m, "jj", short())
      assert label(m) == "Tree"
      d = Menu.dropdown(m, short())
      assert 4 in Enum.map(d.entries, & &1.index)
      assert d.above

      m = press(m, "<Home>", short())
      assert Menu.dropdown(m, short()).offset == 0
    end

    test "the wheel scrolls it, and stops at either end" do
      m = Menu.open(small(), 0, short())
      over = {2, 1}

      {down, :menu} = Menu.scroll(m, over, 3, short())
      assert down.offset == 1

      {bottom, :menu} =
        Enum.reduce(1..10, {m, :menu}, fn _, {m, _} -> Menu.scroll(m, over, 1, short()) end)

      d = Menu.dropdown(bottom, short())
      assert List.last(d.entries).index == 5
      refute d.below

      {top, :menu} =
        Enum.reduce(1..10, {bottom, :menu}, fn _, {m, _} -> Menu.scroll(m, over, -1, short()) end)

      assert top.offset == 0
    end

    test "the wheel over the bar does nothing, and anywhere else is not the menu's" do
      m = Menu.open(small(), 0, short())
      assert {^m, :menu} = Menu.scroll(Menu.close(m) |> Map.put(:open, 0), {2, -1}, 1, ctx())
      assert {_, :pass} = Menu.scroll(m, {60, 1}, 1, short())
      closed = small()
      assert {^closed, :menu} = Menu.scroll(closed, {2, -1}, 1, ctx())
      assert {^closed, :pass} = Menu.scroll(closed, {2, 1}, 1, ctx())
    end
  end

  describe "the pointer" do
    test "over a title lights it, and leaving puts the light out" do
      m = Menu.pointer(small(), {8, -0.5}, ctx())
      assert m.hover == 1
      refute Menu.open?(m)
      assert Menu.pointer(m, {8, 3}, ctx()).hover == nil
      assert Menu.pointer(m, nil, ctx()).hover == nil
    end

    test "while a menu is open, the menu under the pointer opens instead" do
      m = Menu.pointer(opened(0, select: true), {8, -0.5}, ctx())
      assert m.open == 1
      assert m.selected == nil
    end

    test "over the open menu's own title it changes nothing but the light" do
      m = opened()
      assert Menu.pointer(m, {2, -0.5}, ctx()) == %{m | hover: 0}
    end

    test "over an item selects it; over a divider or an unavailable item keeps the selection" do
      m = Menu.pointer(opened(), {3, 1.5}, ctx())
      assert label(m) == "Save"
      assert label(Menu.pointer(m, {3, 2.4}, ctx())) == "Save"
      assert label(Menu.pointer(m, {3, 3.0}, ctx())) == "Save"
      assert label(Menu.pointer(m, {60, 20}, ctx())) == "Save"
    end
  end

  describe "a click" do
    test "on a title opens its menu, and on the open one's title closes it" do
      {m, :menu} = Menu.click(small(), {2, -0.5}, ctx())
      assert m.open == 0 and m.selected == nil
      {m, :menu} = Menu.click(m, {2, -0.5}, ctx())
      refute Menu.open?(m)
    end

    test "on another title goes to that menu" do
      {m, :menu} = Menu.click(opened(), {14, -0.5}, ctx())
      assert m.open == 2
    end

    test "on the bar beside the titles closes the menu and goes no further" do
      {m, :menu} = Menu.click(opened(), {60, -0.5}, ctx())
      refute Menu.open?(m)
    end

    test "on an item chooses it and closes the menu" do
      {m, {:run, item}} = Menu.click(opened(), {3, 5.2}, ctx())
      assert item == %{label: "Open…", ex: "e "}
      refute Menu.open?(m)
    end

    test "on a divider, or an item that cannot be chosen, leaves the menu open" do
      m = opened()
      assert {^m, :menu} = Menu.click(m, {3, 2.4}, ctx())
      assert {^m, :menu} = Menu.click(m, {3, 3.0}, ctx())
    end

    test "anywhere else closes the menu and belongs to what is under it" do
      {m, :pass} = Menu.click(opened(), {60, 20}, ctx())
      refute Menu.open?(m)
      # just past the menu's right edge and just under its last row
      assert {_, :pass} = Menu.click(opened(), {19.1, 1}, ctx())
      assert {_, :pass} = Menu.click(opened(), {3, 6.1}, ctx())
    end

    test "with no menu open, below the bar is not the bar's" do
      m = small()
      assert {^m, :pass} = Menu.click(m, {3, 1}, ctx())
    end
  end

  describe "what the view is given" do
    test "the titles, where they are, which letter to underline and which is open or lit" do
      view = Menu.view(%{opened(1) | hover: 2}, ctx())
      assert view.shown and view.cols == 120

      assert [
               %{title: "File", x: 1, w: 6, underline: 0, state: nil},
               %{title: "Edit", state: :open},
               %{title: "Help", state: :hover}
             ] = view.titles
    end

    test "the letter underlined is the first one in the title that matches the key" do
      m =
        Menu.new([
          Menu.menu("Search", "s", []),
          Menu.menu("Tools", "o", []),
          Menu.menu("Plain", [])
        ])

      assert [%{underline: 0}, %{underline: 1}, %{underline: nil}] = Menu.view(m, ctx()).titles
    end

    test "the open menu's rows, with ticks, availability, keys and the selection" do
      view = Menu.view(press(opened(0, select: true), "j"), ctx(facts: [tree: true]))

      assert %{title: "File", x: 1, w: 18, label_x: 3, above: false, below: false, rows: rows} =
               view.dropdown

      assert [
               %{kind: :item, label: "New", hint: "", enabled: true, checked: nil, selected: false},
               %{kind: :item, label: "Save", hint: ":w", selected: true},
               %{kind: :divider, y: 2.25},
               %{kind: :item, label: "Compare", enabled: false},
               %{kind: :item, label: "Tree", checked: true},
               %{kind: :item, label: "Open…", hint: ""}
             ] = rows
    end

    test "keys beside an item come from the caller when it says how" do
      hint = fn item -> "<" <> item.label <> ">" end
      view = Menu.view(opened(1), Map.put(ctx(), :hint, hint))
      assert [%{hint: "<Undo>"}] = view.dropdown.rows
    end

    test "nothing open, no rows" do
      assert Menu.view(small(), ctx()).dropdown == nil
    end
  end

  describe "adding to the bar" do
    test "an item goes at the end of the menu with that title" do
      m = Menu.add(small(), "Edit", Menu.item("Redo", "edit.redo"))
      assert [%{label: "Undo"}, %{label: "Redo"}] = Enum.at(m.menus, 1).items
    end

    test "a title there is no menu for makes one, before Help" do
      m = Menu.add(small(), "Mine", Menu.item("Hello", "my.hello"))
      assert Enum.map(m.menus, & &1.title) == ["File", "Edit", "Mine", "Help"]
      assert %{id: "mine", key: nil, items: [%{command: "my.hello"}]} = Enum.at(m.menus, 2)
    end

    test "find/3 looks an item up by its menu's title and its label" do
      assert {0, %{command: "buffer.save"}} = Menu.find(small(), "File", "Save")
      assert Menu.find(small(), "File", "Nope") == nil
      assert Menu.find(small(), "Nope", "Save") == nil
    end
  end

  describe "at any window size" do
    property "every menu fits in the window, and every item can be reached with the keys" do
      check all(cols <- integer(10..220), rows <- integer(3..70)) do
        ctx = %{size: {cols, rows}, facts: Map.new(@facts, fn {k, _} -> {k, true} end)}
        bar = Menu.new()

        for {menu, index} <- Enum.with_index(bar.menus) do
          m = Menu.open(bar, index, ctx, select: true)
          d = Menu.dropdown(m, ctx)
          assert d.x >= 0 and d.x + d.w <= cols
          assert d.h <= rows

          wanted = for {item, i} <- Enum.with_index(menu.items), item != :divider, do: i

          {seen, _} =
            Enum.reduce(wanted, {[], m}, fn _, {seen, m} ->
              shown = Enum.map(Menu.dropdown(m, ctx).entries, & &1.index)
              # what is selected is always in sight
              assert m.selected in shown
              {m2, nil} = Menu.key(m, "j", ctx)
              {[m.selected | seen], m2}
            end)

          assert Enum.sort(seen) == wanted
        end
      end
    end

    property "a click on a row that is drawn chooses the item drawn there" do
      check all(
              cols <- integer(10..220),
              rows <- integer(3..70),
              index <- integer(0..6),
              offset <- integer(0..12)
            ) do
        ctx = %{size: {cols, rows}, facts: Map.new(@facts, fn {k, _} -> {k, true} end)}
        m = %{Menu.open(Menu.new(), index, ctx) | offset: offset}
        view = Menu.view(m, ctx)

        for %{kind: :item, y: y, label: label} <- view.dropdown.rows do
          point = {view.dropdown.x + view.dropdown.w / 2, y + 0.5}
          assert {_, {:run, %{label: ^label}}} = Menu.click(m, point, ctx)
        end
      end
    end
  end

  describe "Keys.describe/1" do
    test "says keys the way a person would" do
      assert Keys.describe("<C-w>v") == "Ctrl-w v"
      assert Keys.describe("<M-x>") == "Alt-x"
      assert Keys.describe("]q") == "]q"
      assert Keys.describe("gg") == "gg"
      assert Keys.describe("<F10>") == "F10"
      assert Keys.describe("<C-S-v>") == "Ctrl-Shift-v"
      assert Keys.describe("<S-Insert>") == "Shift-Insert"
      assert Keys.describe("<Space>e") == "Space e"
      assert Keys.describe("<CR>") == "Enter"
      assert Keys.describe("<C-w><C-v>") == "Ctrl-w Ctrl-v"
      assert Keys.describe("g<C-g>x") == "g Ctrl-g x"
      assert Keys.describe("<D-s>") == "Super-s"
      assert Keys.describe(["d", "d"]) == "dd"
    end
  end
end
