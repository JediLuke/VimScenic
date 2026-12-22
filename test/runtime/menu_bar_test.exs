defmodule VimScenic.Runtime.MenuBarTest do
  use VimScenic.EditorCase

  alias VimScenic.Runtime.{Sources, Workspace}
  alias VimScenic.Semantic

  @moduletag files: %{
               "a.txt" => Enum.map_join(1..60, "\n", &"line #{&1}") <> "\n",
               "b.txt" => "one two three\nfour five six\n"
             }

  defp menu, do: Workspace.snapshot().menu
  defp open, do: menu().dropdown
  defp cmdline, do: Workspace.snapshot().input.cmdline
  defp rows, do: for(%{kind: :item} = row <- open().rows, do: row)
  defp row(label), do: Enum.find(rows(), &(&1.label == label))
  defp selected, do: Enum.find_value(rows(), &(&1.selected && &1.label))

  # a click in the middle of a title, and of an item of the open menu
  defp click_title(title) do
    t = Enum.find(menu().titles, &(&1.title == title))
    Workspace.click(t.x + t.w / 2, -0.5)
    menu()
  end

  defp click_item(label) do
    %{x: x, w: w} = open()
    Workspace.click(x + w / 2, row(label).y + 0.5)
    menu()
  end

  defp point_at(point) do
    Workspace.pointer(point)
    menu()
  end

  describe "the bar" do
    test "is there from the start, with the menus that ship" do
      assert %{shown: true, cols: 100, dropdown: nil, titles: titles} = menu()
      assert Enum.map(titles, & &1.title) == ~w(File Edit Search View Go Tools Help)
      assert Workspace.snapshot().layout.menubar
    end

    test "is published, retained, for the view to draw" do
      keys("<F10>")
      eventually(fn -> match?(%{dropdown: %{title: "File"}}, Sources.read(Sources.menu())) end)
      keys("<Esc>")
      eventually(fn -> match?(%{dropdown: nil}, Sources.read(Sources.menu())) end)
    end

    test "takes no rows from the panes: it is above the grid" do
      assert [%{rect: {0, 0, 100, 29}}] = panes()
    end

    test ":Menubar hides it and says how to get it back; F10 shows it again and opens a menu" do
      assert :ok = ex("Menubar")
      refute menu().shown
      refute Workspace.snapshot().layout.menubar
      assert message() == "Menu bar hidden. F10 or :Menubar brings it back"

      keys("<F10>")
      assert %{shown: true, dropdown: %{title: "File"}} = menu()
      keys("<Esc>")

      ex("Menubar")
      ex("Menubar")
      assert menu().shown
    end
  end

  describe "from the keyboard" do
    test "F10 opens the first menu with its first item selected" do
      keys("<F10>")
      assert %{title: "File"} = open()
      assert selected() == "New File"
    end

    test "Alt and a menu's letter opens that menu" do
      for {key, title} <- [
            f: "File",
            e: "Edit",
            s: "Search",
            v: "View",
            g: "Go",
            t: "Tools",
            h: "Help"
          ] do
        keys("<M-#{key}>")
        assert %{title: ^title} = open()
        keys("<Esc>")
        assert open() == nil
      end
    end

    test "arrows move, Enter chooses" do
      keys("<M-v>")
      keys("<Down><Down><Down>")
      assert selected() == "Split Right"
      keys("<CR>")
      assert open() == nil
      assert length(panes()) == 2
    end

    test "h j k l move too, and left and right change menu" do
      keys("<M-e>jj")
      assert selected() == "Cut"
      keys("k")
      assert selected() == "Redo"
      keys("l")
      assert %{title: "Search"} = open()
      keys("hh")
      assert %{title: "File"} = open()
    end

    test "keys go to the menu, not the buffer under it" do
      ex("e b.txt")
      keys("<F10>ddxiabc<Esc>")
      assert open() == nil
      assert text() == "one two three\nfour five six"
      assert mode() == :normal
    end

    test "a menu opened while inserting leaves the insert going" do
      keys("iab<M-f>")
      assert %{title: "File"} = open()
      assert mode() == :insert
      keys("<Esc>")
      assert open() == nil
      assert mode() == :insert
      keys("c<Esc>")
      assert text() == "abc"
    end

    test "a menu opened over a selection leaves the selection" do
      ex("e b.txt")
      keys("vee<M-e>")
      assert %{title: "Edit"} = open()
      assert mode() == :visual
    end

    test "on the command line and in the command bar the keys are just keys" do
      keys(":<F10>")
      assert open() == nil
      assert cmdline() != nil
      keys("<Esc><M-x><F10>")
      assert open() == nil
      assert Workspace.snapshot().picker != nil
    end

    test "the commands can be run by name, and menu.open takes a menu's id" do
      assert :ok = command("menu.open")
      assert %{title: "File"} = open()
      keys("<Esc>")
      assert :ok = command("menu.open", %{args: ["tools"]})
      assert %{title: "Tools"} = open()
      keys("<Esc>")
      assert :ok = command("menu.open", %{args: ["no such menu"]})
      assert %{title: "File"} = open()
    end

    test "the keys are bindings like any other, and can be changed" do
      map(:normal, "<F9>", {"menu.open", ["help"]})
      unmap(:normal, "<F10>")
      keys("<F10>")
      assert open() == nil
      keys("<F9>")
      assert %{title: "Help"} = open()
    end
  end

  describe "with the mouse" do
    test "a click on a title opens its menu, with nothing selected yet" do
      assert %{dropdown: %{title: "Edit"}} = click_title("Edit")
      assert selected() == nil
    end

    test "a click on the open menu's title closes it" do
      click_title("Edit")
      assert %{dropdown: nil} = click_title("Edit")
    end

    test "a click on an item runs it" do
      click_title("View")
      click_item("Split Down")
      assert open() == nil
      assert [%{rect: {0, 0, 100, 15}}, %{rect: {0, 15, 100, 14}}] = panes()
    end

    test "a click on a divider or an item that cannot be chosen leaves the menu open" do
      click_title("View")
      refute row("Close Pane").enabled
      click_item("Close Pane")
      assert %{title: "View"} = open()
      divider = Enum.find(open().rows, &(&1.kind == :divider))
      Workspace.click(open().x + 2, divider.y + 0.2)
      assert %{title: "View"} = open()
    end

    test "a click anywhere else closes the menu and is then an ordinary click" do
      ex("e a.txt")
      click_title("File")
      Workspace.click(60, 20)
      assert open() == nil
      # past the end of "line 21", so on its last character
      assert cursor() == {21, 7}
    end

    test "a click on the bar beside the titles closes the menu and moves nothing" do
      ex("e a.txt")
      click_title("File")
      Workspace.click(80, -0.5)
      assert open() == nil
      assert cursor() == {1, 1}
    end

    test "a click on a title ends a command line and drops a command half typed" do
      ex("e b.txt")
      keys(":wq")
      click_title("File")
      assert cmdline() == nil
      assert %{title: "File"} = open()
      keys("<Esc>")

      keys("d2")
      click_title("File")
      keys("<Esc>w")
      assert text() == "one two three\nfour five six"
      assert cursor() == {1, 5}
    end

    test "a click on a title closes the command bar" do
      keys("<M-x>")
      click_title("Help")
      assert Workspace.snapshot().picker == nil
      assert %{title: "Help"} = open()
    end

    test "the pointer lights the title it is over" do
      assert [%{state: nil}, %{state: :hover} | _] = point_at({8, -0.5}).titles
      assert Enum.all?(point_at({8, 5}).titles, &(&1.state == nil))
      point_at({8, -0.5})
      assert Enum.all?(point_at(nil).titles, &(&1.state == nil))
    end

    test "with a menu open, moving along the bar opens each menu in turn" do
      click_title("File")
      t = Enum.find(menu().titles, &(&1.title == "Go"))
      assert %{dropdown: %{title: "Go"}} = point_at({t.x + 1, -0.5})
    end

    test "the pointer selects the item it is over" do
      click_title("File")
      %{x: x} = open()
      point_at({x + 3, row("Save").y + 0.5})
      assert selected() == "Save"
      # and Enter then chooses it
      ex_before = message()
      keys("<CR>")
      assert open() == nil
      assert message() != ex_before
    end

    test "the wheel over an open menu does not scroll the pane under it" do
      ex("e a.txt")
      click_title("File")
      Workspace.scroll(3, 2, 3)
      assert pane().top == 1
      assert %{title: "File"} = open()
      # away from the menu it scrolls the pane as ever
      Workspace.scroll(60, 20, 3)
      assert pane().top == 4
    end

    @tag size: {100, 6}
    test "the wheel scrolls a menu that is taller than the window" do
      click_title("Search")
      assert open().below
      first = hd(open().rows).label
      Workspace.scroll(open().x + 2, 2, 3)
      assert open().above
      refute hd(open().rows)[:label] == first
    end
  end

  describe "what the items say" do
    test "the key bound to a command is printed beside it, as a person would say it" do
      keys("<M-v>")
      assert row("Split Right").hint == "Ctrl-w v"
      assert row("Split Down").hint == "Ctrl-w s"
      assert row("Close Other Panes").hint == "Ctrl-w o"
      keys("<M-t>")
      assert row("Command Bar…").hint == "Alt-x"
    end

    test "a command with no key shows its : name, and an item that starts a command line shows that" do
      keys("<M-f>")
      assert row("Save").hint == ":w"
      assert row("New File").hint == ":enew"
      assert row("Open Path…").hint == ":e"
      assert row("Quit").hint == ":qa"
    end

    test "editing commands show the keys the grammar gives them" do
      keys("<M-e>")
      assert row("Undo").hint == "u"
      assert row("Redo").hint == "Ctrl-r"
      assert row("Copy").hint == ~s("+y)
    end

    test "a key you bind takes the place of what was printed" do
      map(:normal, "<C-z>", "edit.undo")
      keys("<M-e>")
      assert row("Undo").hint == "Ctrl-z"
    end

    test "File Tree is ticked while the tree is open" do
      keys("<M-v>")
      refute row("File Tree").checked
      assert row("Menu Bar").checked
      keys("<Esc>")
      ex("Tree")
      keys("<M-v>")
      assert row("File Tree").checked
    end

    test "what cannot be done now cannot be chosen" do
      keys("<M-v>")
      refute row("Close Pane").enabled
      refute row("Close Other Panes").enabled
      refute row("Next Pane").enabled
      keys("<Esc>")
      ex("vs")
      keys("<M-v>")
      assert row("Close Pane").enabled
      assert row("Next Pane").enabled
      keys("<M-g>")
      refute row("Next Change").enabled
      keys("<M-s>")
      refute row("Next Result").enabled
    end

    test "search results make their items available" do
      ex("grep line 5")
      eventually(fn -> length(panes()) == 2 end)
      keys("<M-s>")
      assert row("Next Result").enabled
      assert row("Show Results").enabled
    end

    test "every item names a command that exists" do
      {commands, ex_names} = Workspace.read(&{Map.keys(&1.commands), Map.keys(&1.ex)})

      for menu <- VimScenic.Core.Menu.default(), item <- menu.items, item != :divider do
        case item do
          %{command: name} ->
            assert name in commands,
                   "#{menu.title} → #{item.label} runs #{name}, which is no command"

          %{ex: text} ->
            {:ok, %{command: {_, name}}} = VimScenic.Core.Ex.parse(text)
            assert name in ex_names, "#{menu.title} → #{item.label} types :#{text}"
        end
      end
    end
  end

  describe "choosing" do
    test "an item that starts a command line leaves it open with the start typed" do
      keys("<M-f>")
      click_item("Open Path…")
      assert %{label: ":", text: "e "} = cmdline()
      keys("b.txt<CR>")
      assert pane().name == "b.txt"
    end

    test "Replace… starts a substitution over the whole buffer, or over the selection" do
      ex("e b.txt")
      keys("<M-s>")
      click_item("Replace…")
      assert %{label: ":", text: "%s/"} = cmdline()
      keys("one/1/<CR>")
      assert text() == "1 two three\nfour five six"

      keys("Vj<M-s>")
      click_item("Replace…")
      assert %{text: "'<,'>s/"} = cmdline()
      keys("t/T/<CR>")
      assert text() == "1 Two three\nfour five six"
    end

    test "an item that starts a command line ends an insert first" do
      keys("iabc<M-f>")
      click_item("Save As…")
      assert %{text: "saveas "} = cmdline()
      keys("<Esc>")
      assert mode() == :normal
      assert text() == "abc"
    end

    test "Go to Line… asks for a number and goes there" do
      ex("e a.txt")
      keys("<M-g>")
      click_item("Go to Line…")
      assert %{label: "Go to line: ", text: ""} = cmdline()
      keys("42<CR>")
      assert cursor() == {42, 1}
    end

    test "Save writes the file" do
      ex("e b.txt")
      keys("ccchanged<Esc><M-f>")
      click_item("Save")
      assert message() =~ "written"
      refute pane().dirty
    end

    test "an item whose command fails says why, like the command" do
      keys("<M-f>")
      click_item("Save")
      assert message() =~ "No file name"
    end

    test "Quit refuses while there is unsaved work" do
      keys("ix<Esc><M-f>")
      click_item("Quit")
      refute quit?()
      keys("u<M-f>")
      click_item("Quit")
      assert quit?()
    end

    test "File Tree opens and closes the tree" do
      keys("<M-v>")
      click_item("File Tree")
      assert [%{kind: :list, focused: true}, %{name: "[No Name]"}] = panes()
      keys("<M-v>")
      click_item("File Tree")
      assert [%{name: "[No Name]"}] = panes()
    end

    test "Menu Bar hides the bar" do
      keys("<M-v>")
      click_item("Menu Bar")
      refute menu().shown
      assert open() == nil
    end

    test "Command Bar… opens the command bar" do
      keys("<M-t>")
      click_item("Command Bar…")
      assert %{title: "M-x"} = Workspace.snapshot().picker
    end

    test "About says which editor this is" do
      keys("<M-h>")
      click_item("About VimScenic")
      assert message() =~ ~r/^VimScenic \d+\.\d+/
    end
  end

  describe "the editing commands, by name" do
    test "undo and redo, from normal mode and from the middle of an insert" do
      keys("ione<Esc>otwo<Esc>")
      assert :ok = command("edit.undo")
      assert text() == "one"
      assert :ok = command("edit.redo")
      assert text() == "one\ntwo"

      keys("othree")
      assert :ok = command("edit.undo")
      assert mode() == :normal
      assert text() == "one\ntwo"
    end

    test "undo with nothing to undo says so" do
      assert {:error, message} = command("edit.undo")
      assert message =~ "oldest change"
    end

    test "they mean what they say whatever the keys have been mapped to" do
      keys("ione<Esc>otwo<Esc>")
      map(:normal, "u", {:keys, "dd"})
      assert :ok = command("edit.undo")
      assert text() == "one"
    end

    test "copy takes the selection, or the line when nothing is selected" do
      ex("e b.txt")
      keys("wve")
      assert :ok = command("edit.copy")
      assert register("+") == "two"
      assert mode() == :normal

      keys("j")
      assert :ok = command("edit.copy")
      assert register("+") == "four five six"
      assert text() == "one two three\nfour five six"
    end

    test "cut takes it out as well" do
      ex("e b.txt")
      keys("wve")
      assert :ok = command("edit.cut")
      assert register("+") == "two"
      assert text() == "one  three\nfour five six"
      assert :ok = command("edit.cut")
      assert text() == "four five six"
    end

    test "paste puts the clipboard at the cursor" do
      ex("e b.txt")
      keys(~s(wve"+y0))
      assert :ok = command("edit.paste")
      assert text() == "twoone two three\nfour five six"
    end

    test "paste over a selection replaces it" do
      ex("e b.txt")
      keys(~s(wve"+yj0wve))
      assert :ok = command("edit.paste")
      assert text() == "one two three\nfour two six"
    end

    test "paste while inserting goes in at the cursor, and the insert carries on" do
      ex("e b.txt")
      keys(~s(wve"+yGo<))
      assert :ok = command("edit.paste")
      assert mode() == :insert
      keys("><Esc>")
      assert text() == "one two three\nfour five six\n<two>"
    end

    test "paste from an empty clipboard says so" do
      Agent.update(VimScenic.Adapters.Clipboard, fn _ -> nil end)
      assert {:error, message} = command("edit.paste")
      assert message =~ "Nothing in register"
      keys("i")
      assert {:error, "The clipboard is empty"} = command("edit.paste")
    end

    test "select all selects every line" do
      ex("e b.txt")
      keys("jw")
      assert :ok = command("edit.select_all")
      assert mode() == :visual_line
      keys("y")
      assert register() == "one two three\nfour five six"
    end

    test "find opens the search prompt; next and previous walk the matches" do
      ex("e a.txt")
      assert :ok = command("find.open")
      assert %{label: "/"} = cmdline()
      keys("line 2<CR>")
      assert cursor() == {2, 1}
      assert :ok = command("find.next")
      assert cursor() == {20, 1}
      assert :ok = command("find.previous")
      assert cursor() == {2, 1}
    end

    test "go.line goes to a line, and wants a number" do
      ex("e a.txt")
      assert :ok = command("go.line", "17")
      assert cursor() == {17, 1}
      assert {:error, "A line number is needed"} = command("go.line", "soon")
      assert {:error, "A line number is needed"} = command("go.line", "0")
      # past the end is the last line, as :N is
      assert :ok = command("go.line", "900")
      assert cursor() == {60, 1}
    end

    test ":version says which editor this is" do
      assert :ok = ex("version")
      assert message() =~ "VimScenic"
    end

    test "diff.toggle opens the differ, and says why when it cannot" do
      assert {:error, message} = command("diff.toggle")
      assert message =~ "Git"
    end

    test "they are in the command bar with the rest" do
      names = Enum.map(commands(), & &1.name)

      for name <-
            ~w(edit.undo edit.redo edit.cut edit.copy edit.paste edit.select_all) ++
              ~w(find.open find.next find.previous go.line help.about menu.open menu.toggle diff.toggle) do
        assert name in names
      end
    end
  end

  describe "the differ, from the View menu" do
    @describetag :tmp_repo

    test "Changed Files opens it, is ticked while it is open, and closes it", %{dir: dir} do
      git = fn args -> System.cmd("git", args, cd: dir, stderr_to_stdout: true) end
      git.(~w(init -q -b main))
      git.(~w(config user.email test@example.com))
      git.(~w(config user.name Test))
      git.(~w(add -A))
      git.(~w(commit -q -m first))
      File.write!(Path.join(dir, "b.txt"), "changed\n")

      keys("<M-v>")
      refute row("Changed Files").checked
      click_item("Changed Files")
      assert [%{name: "changes" <> _, kind: :list}, _] = panes()

      keys("<M-v>")
      assert row("Changed Files").checked
      keys("<M-g>")
      assert row("Next Changed File").enabled
      keys("<M-v>")
      click_item("Changed Files")
      assert [%{name: "[No Name]"}] = panes()
    end
  end

  describe "by meaning" do
    test "the bar is a node that says where each title is" do
      assert %{role: :menu_bar, open: nil, focused: false, items: items} = Semantic.node(:menu_bar)
      assert Enum.map(items, & &1.label) == ~w(File Edit Search View Go Tools Help)
      assert [%{bounds: %{left: left, top: 0, width: width, height: height}} | _] = items
      assert left > 0 and width > 0 and height > 0
      assert Semantic.node(:menu) == nil
    end

    test "the open menu is a node too, and has the keys" do
      assert :ok = Semantic.perform(:menu_bar, {:open, "Edit"})
      assert %{open: "Edit"} = Semantic.node(:menu_bar)

      assert %{role: :menu, label: "Edit", focused: true, selected: nil, items: items} =
               Semantic.node(:menu)

      assert [%{label: "Undo", hint: "u", enabled: true, checked: nil, bounds: %{top: top}} | _] =
               items

      # under the bar
      bar = hd(Semantic.node(:menu_bar).items).bounds
      assert top >= bar.height

      refute Semantic.node({:editor, 1}).focused
      assert Semantic.focused().id == :menu

      keys("j")
      assert %{selected: "Undo"} = Semantic.node(:menu)
      assert :ok = Semantic.perform(:menu_bar, :close)
      assert Semantic.node(:menu) == nil
      assert Semantic.node({:editor, 1}).focused
    end

    test "an item can be chosen by its menu and its label" do
      assert :ok = Semantic.perform(:menu_bar, {:choose, "View", "Split Right"})
      assert length(panes()) == 2
      assert open() == nil
    end

    test "choosing what cannot be chosen, or is not there, is an error" do
      assert {:error, :disabled} = Semantic.perform(:menu_bar, {:choose, "Go", "Next Change"})
      assert {:error, :no_such_item} = Semantic.perform(:menu_bar, {:choose, "Go", "Home"})
      assert {:error, :no_such_item} = Semantic.perform(:menu_bar, {:open, "Window"})
      assert {:error, {:unsupported, :wiggle}} = Semantic.perform(:menu_bar, :wiggle)
    end

    test "a hidden bar is not a node" do
      ex("Menubar")
      assert Semantic.node(:menu_bar) == nil
      assert {:error, :no_such_node} = Semantic.perform(:menu_bar, {:open, "File"})
    end

    test "opening a menu this way ends a command line first" do
      keys(":wq")
      assert :ok = Semantic.perform(:menu_bar, {:open, "File"})
      assert cmdline() == nil
    end

    test "panes say where they are in the window: under the bar while it is shown" do
      top = fn -> Semantic.node({:editor, 1}).bounds.pixels.top end
      shown = top.()
      assert shown > 0
      ex("Menubar")
      assert top.() == 0
    end
  end

  describe "from init.exs" do
    test "add_menu_item/3 puts a command of your own in a menu" do
      define_command("my.hello", "Say hello", fn _ -> message("hello") end)
      assert :ok = add_menu_item("Tools", "Say Hello", "my.hello")
      keys("<M-t>")
      assert %{enabled: true} = row("Say Hello")
      click_item("Say Hello")
      eventually(fn -> message() == "hello" end)
    end

    test "a title there is no menu for makes one, before Help" do
      add_menu_item("Project", "Search It", "picker.grep")
      titles = Enum.map(menu().titles, & &1.title)
      assert titles == ~w(File Edit Search View Go Tools Project Help)
      click_title("Project")
      click_item("Search It")
      assert %{title: "Grep"} = Workspace.snapshot().picker
    end
  end

  describe "when the workspace restarts" do
    test "a menu that was open is closed, and the bar is still there" do
      keys("<M-f>")
      eventually(fn -> match?(%{dropdown: %{}}, Sources.read(Sources.menu())) end)

      old = Process.whereis(Workspace)
      Process.exit(old, :kill)
      eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)

      eventually(
        fn -> match?(%{shown: true, dropdown: nil}, Sources.read(Sources.menu())) end,
        5_000
      )

      assert open() == nil
    end
  end
end
