defmodule VimScenic.MenuBarSpex do
  @moduledoc """
  The menu bar.

  Everything the editor can do is reachable by a key or a `:` command, and
  none of that is on screen. The bar puts it there: seven menus across the
  top of the window, each item with the keys that do the same thing printed
  beside it.

  These scenarios use the bar the way a person would: with real clicks and
  pointer movement at the pixels where the titles and items are drawn, and
  with F10, Alt and the arrows. What they read back is what the bar drew,
  taken from Scenic.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 180_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @files %{
    "notes.txt" => "some notes\nwith a needle in them\nand a second needle\n",
    "words.txt" => "one two three\nfour five six\n",
    "lib/alpha.ex" => "alpha here\n",
    "lib/beta.ex" => "beta here\n"
  }

  @titles ~w(File Edit Search View Go Tools Help)

  defp labels, do: Enum.map(Window.menu_items(), & &1.label)
  defp selected, do: (Window.menu() || %{})[:selected]
  defp title(name), do: Enum.find(Window.menu_titles(), &(&1.label == name))

  defp open(name) do
    Window.click_menu(name)
    Window.await_menu(name)
  end

  # Wait for the item to be drawn, and return what it says about itself.
  defp item(label) do
    Window.await(fn -> Window.menu_item(label) end, 3_000, fn ->
      "the open menu shows #{inspect(labels())}"
    end)
  end

  defp cmdline(expected) do
    Window.await(fn -> Window.cmdline() == expected end, 3_000, fn ->
      "the command line is #{inspect(Window.cmdline())}"
    end)
  end

  defp bar(label) do
    Window.await(fn -> (picker = Window.picker()) && picker.label == label && picker end)
  end

  spex "A bar of menus across the top", description: "Seen, clicked and pointed at" do
    scenario "it is there when the editor starts, above the panes" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      then_ "the bar shows seven menus and none is open", context do
        assert %{items: @titles, open: nil} = Window.menu_bar()
        assert Enum.map(Window.menu_titles(), & &1.label) == @titles
        assert Window.menu() == nil
        {:ok, context}
      end

      and_ "the pane starts where the bar ends, and the titles are inside the bar", context do
        {_x, y, _w, h} = Window.menu_title_rect("File")
        assert y == 0
        assert Window.bounds(1).top == h
        {:ok, context}
      end

      and_ "the bar took no rows from the text: there are 39 under it", context do
        assert {_cols, 39} = Window.window_cells()
        {:ok, context}
      end
    end

    scenario "a click on a title opens its menu, and a second click closes it" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "File is clicked", context do
        Window.click_menu("File")
        Window.await_menu("File")
        {:ok, context}
      end

      then_ "its items hang under it, nothing selected yet", context do
        assert ["New File", "Open File…", "Open Path…", "Open Folder…", "Save" | _] = labels()
        assert List.last(labels()) == "Quit"
        assert selected() == nil
        assert Window.menu_bar().open == "File"
        assert title("File").open
        refute title("Edit").open
        {:ok, context}
      end

      and_ "the menu is under the bar, and starts at its title's left edge", context do
        {tx, _ty, _tw, th} = Window.menu_title_rect("File")
        {ix, iy, _iw, _ih} = Window.menu_item_rect("New File")
        assert iy >= th
        assert_in_delta ix, tx, 1.0
        {:ok, context}
      end

      and_ "the text under it has not moved or changed", context do
        assert hd(Window.rows(1)) == "some notes"
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ "clicking File again closes it", context do
        Window.click_menu("File")
        Window.await_menu(nil)
        assert Window.menu_bar().open == nil
        {:ok, context}
      end
    end

    scenario "a click on an item does what it says" do
      given_ "one pane", context do
        Window.start_with(@files, open: "notes.txt")
        assert Window.pane_ids() == [1]
        {:ok, context}
      end

      when_ "View is opened and Split Right is clicked", context do
        open("View")
        Window.click_menu_item("Split Right")
        {:ok, context}
      end

      then_ "there are two panes and the menu is gone", context do
        Window.await(fn -> Window.pane_ids() == [1, 2] end)
        Window.await_menu(nil)
        assert Window.focused_pane() == 2
        {:ok, context}
      end
    end

    scenario "each item prints the keys that do the same thing, and they do" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      then_ "View shows the pane keys", context do
        open("View")
        assert item("Split Right").hint == "Ctrl-w v"
        assert item("Split Down").hint == "Ctrl-w s"
        assert item("File Tree").hint == ":Tree"
        {:ok, context}
      end

      and_ "File shows the : commands", context do
        Window.hover_menu("File")
        Window.await_menu("File")
        assert item("Save").hint == ":w"
        assert item("Open Path…").hint == ":e"
        assert item("Quit").hint == ":qa"
        {:ok, context}
      end

      and_ "Edit shows the grammar's own keys", context do
        Window.hover_menu("Edit")
        Window.await_menu("Edit")
        assert item("Undo").hint == "u"
        assert item("Redo").hint == "Ctrl-r"
        assert item("Select All").hint == "ggVG"
        {:ok, context}
      end

      and_ "typing what Split Right printed splits the pane", context do
        Window.keys("<Esc>")
        Window.await_menu(nil)
        Window.keys("<C-w>v")
        Window.await(fn -> Window.pane_ids() == [1, 2] end)
        {:ok, context}
      end
    end

    scenario "with a menu open, moving along the bar opens each menu in turn" do
      given_ "File open", context do
        Window.start_with(@files, open: "notes.txt")
        open("File")
        {:ok, context}
      end

      when_ "the pointer moves over Edit, then Help, without a click", context do
        Window.hover_menu("Edit")
        Window.await_menu("Edit")
        edit = labels()
        Window.hover_menu("Help")
        Window.await_menu("Help")
        {:ok, Map.put(context, :edit, edit)}
      end

      then_ "each opened as the pointer reached it", context do
        assert "Undo" in context.edit
        assert labels() == ["Commands and Keys", "About VimScenic"]
        assert title("Help").open
        refute title("File").open
        {:ok, context}
      end

      and_ "moving down into the menu selects the item under the pointer", context do
        Window.hover_menu_item("About VimScenic")
        Window.await(fn -> selected() == "About VimScenic" end)
        assert item("About VimScenic").selected
        refute item("Commands and Keys").selected
        {:ok, context}
      end

      and_ "Enter then runs it", context do
        Window.keys("<CR>")
        Window.await_menu(nil)
        Window.await_message("VimScenic")
        {:ok, context}
      end
    end

    scenario "the pointer lights the title it is over, and only while it is there" do
      given_ "no menu open", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "the pointer rests on Go", context do
        Window.hover_menu("Go")
        Window.await(fn -> title("Go").hover end)
        {:ok, context}
      end

      then_ "Go is lit, nothing else, and no menu opened", context do
        assert for(t <- Window.menu_titles(), t.hover, do: t.label) == ["Go"]
        assert Window.menu() == nil
        {:ok, context}
      end

      and_ "moving into the text puts the light out", context do
        %{left: left, top: top} = Window.bounds(1)
        Window.hover({left + 200, top + 200})
        Window.await(fn -> not title("Go").hover end)
        {:ok, context}
      end

      and_ "so does leaving the window by its top edge, straight off the bar", context do
        Window.hover_menu("Tools")
        Window.await(fn -> title("Tools").hover end)
        {x, _y, w, _h} = Window.menu_title_rect("Tools")
        Window.raw({:viewport, {:exit, {x + w / 2, -1.0}}})
        Window.await(fn -> not title("Tools").hover end)
        {:ok, context}
      end
    end

    scenario "a click away closes the menu and lands where it was aimed" do
      given_ "File open over the text", context do
        Window.start_with(@files, open: "notes.txt")
        open("File")
        {:ok, context}
      end

      when_ "the text is clicked, to the right of the menu", context do
        Window.click_cell(1, 1, 30)
        {:ok, context}
      end

      then_ "the menu closes and the cursor goes to the place clicked", context do
        Window.await_menu(nil)
        # past the end of "with a needle in them": its last character
        Window.await_cursor(1, {1, 20})
        {:ok, context}
      end
    end

    scenario "what cannot be done now is greyed, and a click on it does nothing" do
      given_ "one pane, so there is no pane to close", context do
        Window.start_with(@files, open: "notes.txt")
        open("View")
        {:ok, context}
      end

      then_ "Close Pane and Close Other Panes say they are not available", context do
        refute item("Close Pane").enabled
        refute item("Close Other Panes").enabled
        assert item("Split Right").enabled
        {:ok, context}
      end

      and_ "clicking Close Pane leaves the menu open and the pane there", context do
        Window.click_menu_item("Close Pane")
        Window.await_menu("View")
        assert Window.pane_ids() == [1]
        {:ok, context}
      end

      and_ "after a split they can be chosen", context do
        Window.click_menu_item("Split Right")
        Window.await(fn -> Window.pane_ids() == [1, 2] end)
        open("View")
        assert item("Close Pane").enabled
        Window.click_menu_item("Close Pane")
        Window.await(fn -> Window.pane_ids() == [1] end)
        {:ok, context}
      end
    end

    scenario "a click on the bar ends a command line, and drops a command half typed" do
      given_ "a command line with something typed", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys(":wq")
        cmdline(":wq")
        {:ok, context}
      end

      when_ "Edit is clicked", context do
        Window.click_menu("Edit")
        Window.await_menu("Edit")
        {:ok, context}
      end

      then_ "the command line is gone, and nothing was written or closed", context do
        assert Window.cmdline() == nil
        assert Window.pane_ids() == [1]
        {:ok, context}
      end

      and_ "d2 followed by a visit to the menus does not delete two words later", context do
        Window.keys("<Esc>")
        Window.await_menu(nil)
        Window.keys("d2")
        open("File")
        Window.keys("<Esc>")
        Window.await_menu(nil)
        Window.keys("w")
        Window.await_cursor(1, {0, 4})
        assert hd(Window.rows(1)) == "one two three"
        {:ok, context}
      end
    end
  end

  spex "The menus from the keyboard", description: "F10, Alt and the arrows" do
    scenario "F10 opens the first menu; the arrows move; Escape closes" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "F10 is pressed", context do
        Window.keys("<F10>")
        Window.await_menu("File")
        {:ok, context}
      end

      then_ "File is open with its first item selected", context do
        Window.await(fn -> selected() == "New File" end)
        {:ok, context}
      end

      and_ "Down moves the selection, passing over the dividers", context do
        Window.keys("<Down><Down><Down><Down>")
        Window.await(fn -> selected() == "Save" end)
        {:ok, context}
      end

      and_ "Right goes to Edit and Left twice goes round to Help", context do
        Window.keys("<Right>")
        Window.await_menu("Edit")
        Window.await(fn -> selected() == "Undo" end)
        Window.keys("<Left><Left>")
        Window.await_menu("Help")
        {:ok, context}
      end

      and_ "Escape closes it and the editor is as it was", context do
        Window.keys("<Esc>")
        Window.await_menu(nil)
        assert Window.mode(1) == "NORMAL"
        assert hd(Window.rows(1)) == "some notes"
        {:ok, context}
      end
    end

    scenario "Alt and a menu's letter opens that menu, and Enter runs the selected item" do
      given_ "one pane", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "Alt-v is pressed, then Down three times and Enter", context do
        Window.keys("<M-v>")
        Window.await_menu("View")
        Window.keys("<Down><Down><Down>")
        Window.await(fn -> selected() == "Split Right" end)
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "the pane is split", context do
        Window.await(fn -> Window.pane_ids() == [1, 2] end)
        Window.await_menu(nil)
        {:ok, context}
      end

      and_ "every menu has its letter", context do
        for {letter, name} <- Enum.zip(~w(f e s v g t h), @titles) do
          Window.keys("<M-#{letter}>")
          Window.await_menu(name)
          Window.keys("<Esc>")
          Window.await_menu(nil)
        end

        {:ok, context}
      end
    end

    scenario "keys pressed while a menu is open do not reach the text" do
      given_ "a file", context do
        Window.start_with(@files, open: "words.txt")
        {:ok, context}
      end

      when_ "F10 is pressed and then dd, x and i are typed", context do
        Window.keys("<F10>")
        Window.await_menu("File")
        Window.keys("ddxi")
        {:ok, context}
      end

      then_ "the menu is still open and the text is untouched", context do
        Window.await_menu("File")
        assert Window.rows(1) |> Enum.take(2) == ["one two three", "four five six"]
        Window.keys("<Esc>")
        Window.await_menu(nil)
        assert Window.mode(1) == "NORMAL"
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "a menu opened in the middle of an insert leaves the insert going" do
      given_ "an insert under way", context do
        Window.start_with(@files)
        Window.keys("ihello ")
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      when_ "Alt-e opens Edit and Escape closes it", context do
        Window.keys("<M-e>")
        Window.await_menu("Edit")
        assert Window.mode(1) == "INSERT"
        Window.keys("<Esc>")
        Window.await_menu(nil)
        {:ok, context}
      end

      then_ "typing carries on where it was", context do
        assert Window.mode(1) == "INSERT"
        Window.keys("world<Esc>")
        Window.await_rows(1, ["hello world"])
        {:ok, context}
      end
    end

    scenario "on the command line F10 opens no menu, and Alt is Escape and the key, as in Neovim" do
      given_ "a command line", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys(":e")
        cmdline(":e")
        {:ok, context}
      end

      when_ "F10 is pressed", context do
        Window.keys("<F10>")
        {:ok, context}
      end

      then_ "no menu opens and the command line is still being typed", context do
        assert Window.menu() == nil
        assert Window.cmdline() == ":e"
        {:ok, context}
      end

      when_ "Alt-l is pressed, which nothing is mapped to there", context do
        Window.keys("<M-l>")
        {:ok, context}
      end

      then_ "the command line is left, as on Escape, and l has moved the cursor", context do
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.menu() == nil
        Window.await(fn -> match?(%{row: 0, col: 1}, Window.cursor(1)) end)
        {:ok, context}
      end
    end
  end

  spex "File", description: "New, open, save, close, quit" do
    scenario "Save writes the buffer to its file" do
      given_ "a file with a change", context do
        dir = Window.start_with(@files, open: "notes.txt")
        Window.keys("ccchanged<Esc>")
        Window.await(fn -> Window.pane(1).modified end)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "File → Save is clicked", context do
        Window.choose("File", "Save")
        {:ok, context}
      end

      then_ "the file on disk has the change and the buffer is clean", context do
        Window.await_message("written")
        assert Project.read(context.dir, "notes.txt") =~ ~r/^changed\n/
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "Open Path… starts :e for you to finish; New File gives an empty buffer" do
      given_ "a project", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "File → Open Path… is clicked", context do
        Window.choose("File", "Open Path…")
        {:ok, context}
      end

      then_ "the command line holds :e and a space", context do
        cmdline(":e ")
        {:ok, context}
      end

      and_ "typing a name and Enter opens the file", context do
        Window.keys("lib/alpha.ex<CR>")
        Window.await_status(1, "lib/alpha.ex")
        Window.await_rows(1, ["alpha here"])
        {:ok, context}
      end

      and_ "File → New File shows an empty unnamed buffer", context do
        Window.choose("File", "New File")
        Window.await_status(1, "[No Name]")
        assert Window.rows(1) == [""]
        {:ok, context}
      end
    end

    scenario "Save As… starts :saveas, and the name typed becomes the file" do
      given_ "a new buffer with text", context do
        dir = Window.start_with(@files)
        Window.keys("ifresh text<Esc>")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "File → Save As… is clicked and a name is typed", context do
        Window.choose("File", "Save As…")
        cmdline(":saveas ")
        Window.keys("fresh.txt<CR>")
        {:ok, context}
      end

      then_ "the file exists with that text", context do
        Window.await_message("written")
        assert Project.read(context.dir, "fresh.txt") == "fresh text\n"
        Window.await_status(1, "fresh.txt")
        {:ok, context}
      end
    end

    scenario "Open File… and Open Folder…" do
      given_ "a project", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      then_ "Open File… opens the file picker", context do
        Window.choose("File", "Open File…")
        bar("Files")
        Window.keys("beta")
        Window.await(fn -> List.first(Window.picker().items) == "lib/beta.ex" end)
        Window.keys("<CR>")
        Window.await_status(1, "lib/beta.ex")
        {:ok, context}
      end

      and_ "Open Folder… starts :cd", context do
        Window.choose("File", "Open Folder…")
        cmdline(":cd ")
        Window.keys("lib<CR>")
        Window.await_message("lib")
        {:ok, context}
      end
    end

    scenario "Quit refuses while there is unsaved work, and Close Buffer too" do
      given_ "a buffer with an unsaved change", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("x")
        Window.await(fn -> Window.pane(1).modified end)
        {:ok, context}
      end

      when_ "File → Quit is clicked", context do
        Window.choose("File", "Quit")
        {:ok, context}
      end

      then_ "the editor says why it will not, and stays", context do
        Window.await(fn -> Window.error?() end)
        refute VimScenic.API.quit?()
        {:ok, context}
      end

      and_ "File → Close Buffer refuses for the same reason", context do
        Window.choose("File", "Close Buffer")
        Window.await(fn -> Window.error?() end)
        Window.await_status(1, "notes.txt")
        {:ok, context}
      end

      and_ "once the change is undone, Quit is granted", context do
        Window.keys("u")
        Window.await(fn -> not Window.pane(1).modified end)
        Window.choose("File", "Quit")
        Window.await(fn -> VimScenic.API.quit?() end)
        {:ok, context}
      end
    end
  end

  spex "Edit", description: "Undo, redo and the clipboard" do
    scenario "Copy takes the selection, Paste puts it at the cursor" do
      given_ "the word two selected", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys("wve")
        assert Window.mode(1) == "VISUAL"
        {:ok, context}
      end

      when_ "Edit is opened", context do
        open("Edit")
        {:ok, context}
      end

      then_ "the selection is still there under the menu", context do
        assert Window.mode(1) == "VISUAL"
        assert Window.selection(1) == [{0, {4, 6}}]
        {:ok, context}
      end

      and_ "Copy copies it and ends the selection", context do
        Window.click_menu_item("Copy")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        assert VimScenic.API.register("+") == "two"
        {:ok, context}
      end

      and_ "Paste, with the cursor at the start of the next line, puts it there", context do
        Window.keys("j0")
        Window.choose("Edit", "Paste")
        Window.await_rows(1, ["one two three", "twofour five six"])
        {:ok, context}
      end
    end

    scenario "Cut, Undo and Redo" do
      given_ "the word one selected", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys("ve")
        {:ok, context}
      end

      when_ "Edit → Cut is clicked", context do
        Window.choose("Edit", "Cut")
        {:ok, context}
      end

      then_ "the word is gone from the text and on the clipboard", context do
        Window.await_rows(1, [" two three", "four five six"])
        assert VimScenic.API.register("+") == "one"
        {:ok, context}
      end

      and_ "Undo brings it back", context do
        Window.choose("Edit", "Undo")
        Window.await_rows(1, ["one two three", "four five six"])
        {:ok, context}
      end

      and_ "Redo takes it out again", context do
        Window.choose("Edit", "Redo")
        Window.await_rows(1, [" two three", "four five six"])
        {:ok, context}
      end
    end

    scenario "with nothing selected, Copy and Cut take the line" do
      given_ "the cursor on the second line", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys("j")
        {:ok, context}
      end

      when_ "Edit → Cut is clicked", context do
        Window.choose("Edit", "Cut")
        {:ok, context}
      end

      then_ "the line is gone", context do
        Window.await_all_rows(1, ["one two three"])
        {:ok, context}
      end

      and_ "Paste puts the whole line back above the cursor's line", context do
        Window.choose("Edit", "Paste")
        Window.await_all_rows(1, ["four five six", "one two three"])
        {:ok, context}
      end
    end

    scenario "Paste while inserting goes in at the cursor and the insert carries on" do
      given_ "a word on the clipboard and an insert under way", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys(~s|wve"+yGo<lt>|)
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      when_ "Edit → Paste is clicked", context do
        Window.choose("Edit", "Paste")
        {:ok, context}
      end

      then_ "the word is in, the mode is still insert, and typing goes on after it", context do
        Window.await(fn -> Enum.at(Window.rows(1), 2) == "<two" end)
        assert Window.mode(1) == "INSERT"
        Window.keys("><Esc>")
        Window.await_rows(1, ["one two three", "four five six", "<two>"])
        {:ok, context}
      end
    end

    scenario "Select All selects every line" do
      given_ "a file, the cursor in the middle of it", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys("jw")
        {:ok, context}
      end

      when_ "Edit → Select All is clicked", context do
        Window.choose("Edit", "Select All")
        {:ok, context}
      end

      then_ "both lines are selected, whole", context do
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        assert [{0, _}, {1, _}] = Window.selection(1)
        {:ok, context}
      end

      and_ "an operator then acts on all of it", context do
        Window.keys("d")
        Window.await_all_rows(1, [""])
        {:ok, context}
      end
    end
  end

  spex "Search", description: "In the buffer and across the project" do
    scenario "Find…, Find Next and Find Previous" do
      given_ "a file with needle in it twice", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "Search → Find… is clicked", context do
        Window.choose("Search", "Find…")
        {:ok, context}
      end

      then_ "the search prompt opens", context do
        cmdline("/")
        {:ok, context}
      end

      and_ "typing a word and Enter goes to its first match", context do
        Window.keys("needle<CR>")
        Window.await_cursor(1, {1, 7})
        {:ok, context}
      end

      and_ "Find Next goes to the next, and Find Previous back", context do
        Window.choose("Search", "Find Next")
        Window.await_cursor(1, {2, 13})
        Window.choose("Search", "Find Previous")
        Window.await_cursor(1, {1, 7})
        {:ok, context}
      end
    end

    scenario "Replace… starts a substitution over the whole buffer, or over the selection" do
      given_ "a file", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "Search → Replace… is clicked", context do
        Window.choose("Search", "Replace…")
        {:ok, context}
      end

      then_ "the command line holds :%s/ ready for a pattern", context do
        cmdline(":%s/")
        Window.keys("needle/pin/<CR>")
        Window.await_rows(1, ["some notes", "with a pin in them", "and a second pin"])
        {:ok, context}
      end

      and_ "over a selection it holds the selection's range instead", context do
        Window.keys("ggV")
        Window.choose("Search", "Replace…")
        cmdline(":'<,'>s/")
        Window.keys("s/S/g<CR>")
        Window.await_rows(1, ["Some noteS", "with a pin in them", "and a second pin"])
        {:ok, context}
      end
    end

    scenario "Find in Project… lists every match, and the result items come alive" do
      given_ "a project with needle in one file", context do
        Window.start_with(@files, open: "words.txt")
        open("Search")
        refute item("Next Result").enabled
        refute item("Show Results").enabled
        {:ok, context}
      end

      when_ "Find in Project… is clicked and a word typed", context do
        Window.click_menu_item("Find in Project…")
        cmdline(":grep ")
        Window.keys("needle<CR>")
        {:ok, context}
      end

      then_ "a list of the matches opens below", context do
        list = Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 != 1)) end)
        Window.await_text(list, "with a needle in them")
        {:ok, Map.put(context, :list, list)}
      end

      and_ "Search → Next Result can now be chosen, and goes to a match", context do
        open("Search")
        assert item("Next Result").enabled
        assert item("Next Result").hint == "]q"
        Window.click_menu_item("Next Result")
        Window.await_status(1, "notes.txt")
        {:ok, context}
      end
    end

    scenario "Find as You Type… and Replace in Project…" do
      given_ "a project", context do
        Window.start_with(@files, open: "words.txt")
        {:ok, context}
      end

      then_ "Find as You Type… opens the search bar", context do
        Window.choose("Search", "Find as You Type…")
        bar("Grep")
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "Replace in Project… starts :Replace, and the review opens", context do
        Window.choose("Search", "Replace in Project…")
        cmdline(":Replace ")
        Window.keys("needle pin<CR>")
        list = Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 != 1)) end)
        Window.await_text(list, "pin")
        {:ok, context}
      end
    end
  end

  spex "View", description: "The tree, the panes and the bar itself" do
    scenario "File Tree opens the tree and is ticked while it is open" do
      given_ "no tree", context do
        Window.start_with(@files, open: "notes.txt")
        open("View")
        refute item("File Tree").checked
        {:ok, context}
      end

      when_ "File Tree is clicked", context do
        Window.click_menu_item("File Tree")
        {:ok, context}
      end

      then_ "the tree is in a pane on the left", context do
        tree = Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 != 1)) end)
        Window.await_text(tree, "notes.txt")
        assert Window.bounds(tree).left < Window.bounds(1).left
        {:ok, Map.put(context, :tree, tree)}
      end

      and_ "the item is ticked now", context do
        open("View")
        assert item("File Tree").checked
        {:ok, context}
      end

      and_ "clicking it again closes the tree", context do
        Window.click_menu_item("File Tree")
        Window.await(fn -> Window.pane_ids() == [1] end)
        {:ok, context}
      end
    end

    scenario "Reveal File in Tree opens the tree on the file being edited" do
      given_ "a file in a subdirectory", context do
        Window.start_with(@files, open: "lib/beta.ex")
        {:ok, context}
      end

      when_ "View → Reveal File in Tree is clicked", context do
        Window.choose("View", "Reveal File in Tree")
        {:ok, context}
      end

      then_ "the tree is open with the cursor on that file", context do
        tree = Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 != 1)) end)
        Window.await_text(tree, "beta.ex")
        Window.await(fn -> Window.focused_pane() == tree end)
        %{row: row} = Window.cursor(tree)
        assert Enum.at(Window.rows(tree), row) =~ "beta.ex"
        {:ok, context}
      end
    end

    scenario "Split Down, Next Pane and Close Other Panes" do
      given_ "one pane", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "View → Split Down is clicked twice", context do
        Window.choose("View", "Split Down")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        Window.choose("View", "Split Down")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        {:ok, context}
      end

      then_ "three panes are stacked, the newest focused", context do
        assert Window.focused_pane() == 3
        tops = Enum.map(Window.pane_ids(), &Window.bounds(&1).top)
        assert tops == Enum.uniq(tops)
        {:ok, context}
      end

      and_ "Next Pane moves the focus on", context do
        before = Window.focused_pane()
        Window.choose("View", "Next Pane")
        Window.await(fn -> Window.focused_pane() != before end)
        {:ok, context}
      end

      and_ "Close Other Panes leaves the focused one", context do
        keep = Window.focused_pane()
        Window.choose("View", "Close Other Panes")
        Window.await(fn -> Window.pane_ids() == [keep] end)
        {:ok, context}
      end
    end

    scenario "Menu Bar hides the bar, the text takes its place, and F10 brings it back" do
      given_ "the bar shown", context do
        Window.start_with(@files, open: "notes.txt")
        {cols, rows} = Window.window_cells()
        {:ok, Map.merge(context, %{cols: cols, rows: rows, top: Window.bounds(1).top})}
      end

      when_ "View → Menu Bar is clicked", context do
        open("View")
        assert item("Menu Bar").checked
        Window.click_menu_item("Menu Bar")
        {:ok, context}
      end

      then_ "the bar is gone and the editor says how to get it back", context do
        Window.await(fn -> Window.menu_bar() == nil end)
        assert Window.menu_titles() == []
        Window.await_message("F10 or :Menubar")
        {:ok, context}
      end

      and_ "the pane starts at the top of the window and has a row more", context do
        Window.await(fn -> Window.bounds(1).top == 0 end)
        rows = context.rows
        Window.await(fn -> match?({_, r} when r > rows, Window.window_cells()) end)
        {:ok, context}
      end

      and_ "F10 shows the bar again, with File open", context do
        Window.keys("<F10>")
        Window.await(fn -> Window.menu_bar() != nil end)
        Window.await_menu("File")
        Window.keys("<Esc>")
        top = context.top
        Window.await(fn -> Window.bounds(1).top == top end)
        size = {context.cols, context.rows}
        Window.await(fn -> Window.window_cells() == size end)
        {:ok, context}
      end

      and_ ":Menubar does the same from the command line", context do
        Window.keys(":Menubar<CR>")
        Window.await(fn -> Window.menu_bar() == nil end)
        Window.keys(":Menubar<CR>")
        Window.await(fn -> Window.menu_bar() != nil end)
        {:ok, context}
      end
    end

    scenario "Changed Files opens the differ, in a Git project" do
      given_ "a repository with one file changed since the commit", context do
        dir = Project.create(@files)
        Project.git_init(dir)
        Project.write(dir, "words.txt", "one two three\nfour FIVE six\n")
        Window.start(dir)
        Window.keys(":e notes.txt<CR>")
        Window.await_status(1, "notes.txt")
        open("View")
        refute item("Changed Files").checked
        {:ok, context}
      end

      when_ "Changed Files is clicked", context do
        Window.click_menu_item("Changed Files")
        {:ok, context}
      end

      then_ "the changed file is listed on the left", context do
        list = Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 != 1)) end)
        Window.await_text(list, "words.txt")
        {:ok, Map.put(context, :list, list)}
      end

      and_ "the item is ticked, and Go's change items can be chosen", context do
        open("View")
        assert item("Changed Files").checked
        Window.hover_menu("Go")
        Window.await_menu("Go")
        assert item("Next Changed File").enabled
        assert item("Next Change").hint == "]c"
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "clicking Changed Files again leaves the differ", context do
        Window.choose("View", "Changed Files")
        Window.await(fn -> Window.pane_ids() == [1] end)
        {:ok, context}
      end
    end

    scenario "outside a Git project, Changed Files says why it cannot" do
      given_ "a directory that is no repository", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, context}
      end

      when_ "View → Changed Files is clicked", context do
        Window.choose("View", "Changed Files")
        {:ok, context}
      end

      then_ "there is an error, and no pane was opened", context do
        Window.await(fn -> Window.error?() end)
        assert Window.message() =~ "Git"
        assert Window.pane_ids() == [1]
        {:ok, context}
      end
    end
  end

  spex "Go, Tools and Help", description: "Places, the command bar and what there is" do
    scenario "Go to Line… asks for a number; Go to Buffer… lists the buffers" do
      given_ "two files open", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys(":e words.txt<CR>")
        Window.await_status(1, "words.txt")
        Window.keys(":e notes.txt<CR>")
        Window.await_status(1, "notes.txt")
        {:ok, context}
      end

      when_ "Go → Go to Line… is clicked", context do
        Window.choose("Go", "Go to Line…")
        {:ok, context}
      end

      then_ "it asks which line, and goes there", context do
        cmdline("Go to line: ")
        Window.keys("3<CR>")
        Window.await_cursor(1, {2, 0})
        {:ok, context}
      end

      and_ "something that is no number is refused", context do
        Window.choose("Go", "Go to Line…")
        cmdline("Go to line: ")
        Window.keys("soon<CR>")
        Window.await_message("A line number is needed")
        Window.await_cursor(1, {2, 0})
        {:ok, context}
      end

      and_ "Go to Buffer… lists the open buffers to pick from", context do
        Window.choose("Go", "Go to Buffer…")
        picker = bar("Buffers")
        assert "words.txt" in picker.items
        Window.keys("words<CR>")
        Window.await_status(1, "words.txt")
        {:ok, context}
      end

      and_ "Next Buffer and Previous Buffer walk them", context do
        Window.choose("Go", "Next Buffer")
        Window.await(fn -> not (Window.status(1) =~ "words.txt") end)
        Window.choose("Go", "Previous Buffer")
        Window.await_status(1, "words.txt")
        {:ok, context}
      end
    end

    scenario "Tools: the command bar, Elixir, and what is open" do
      given_ "a file", context do
        Window.start_with(@files, open: "words.txt")
        {:ok, context}
      end

      then_ "Command Bar… opens the command bar, and shows Alt-x beside it", context do
        open("Tools")
        assert item("Command Bar…").hint == "Alt-x"
        Window.click_menu_item("Command Bar…")
        bar("M-x")
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "Evaluate Elixir… starts :eval", context do
        Window.choose("Tools", "Evaluate Elixir…")
        cmdline(":eval ")
        Window.keys("6 * 7<CR>")
        Window.await_message("42")
        {:ok, context}
      end

      and_ "Open Buffers lists them in the echo area", context do
        Window.choose("Tools", "Open Buffers")
        Window.await(fn -> Enum.any?(Window.messages(), &(&1 =~ "words.txt")) end)
        {:ok, context}
      end

      and_ "Registers shows what was yanked", context do
        Window.keys("yiw")
        Window.choose("Tools", "Registers")
        Window.await(fn -> Enum.any?(Window.messages(), &(&1 =~ "one")) end)
        {:ok, context}
      end
    end

    scenario "Help: every command, and which editor this is" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "words.txt")
        {:ok, context}
      end

      then_ "Commands and Keys opens the list of commands, the menu's own among them", context do
        Window.choose("Help", "Commands and Keys")
        help = Window.await(fn -> Window.focused_pane() end)
        Window.await_text(help, "buffer.save")
        assert Enum.any?(VimScenic.API.commands(), &(&1.name == "menu.open" and "<F10>" in &1.keys))
        {:ok, context}
      end

      and_ "About VimScenic names the editor and its version", context do
        Window.choose("Help", "About VimScenic")
        Window.await_message("VimScenic")
        assert Window.message() =~ ~r/VimScenic \d+\.\d+/
        {:ok, context}
      end
    end
  end

  spex "The bar in a small window", description: "No size leaves an item out of reach" do
    scenario "a menu taller than the window scrolls, with the keys and with the wheel" do
      given_ "a window too short for the Search menu", context do
        Window.start_with(@files, open: "notes.txt")
        Window.resize({900, 200})
        {:ok, context}
      end

      when_ "Search is opened", context do
        open("Search")
        {:ok, context}
      end

      then_ "the items drawn are inside the window, and not all of them fit", context do
        {_, height} = Window.window_pixels()
        shown = labels()
        assert hd(shown) == "Find…"
        refute "Previous Result" in shown

        for label <- shown do
          {_x, y, _w, h} = Window.menu_item_rect(label)
          assert y + h <= height
        end

        {:ok, Map.put(context, :first, shown)}
      end

      and_ "End goes to the last item, scrolling it into the window", context do
        Window.keys("<End>")
        # the result items are greyed without results: the last that can be chosen
        Window.await(fn -> selected() == "Replace in Project…" end)
        {_, height} = Window.window_pixels()
        {_x, y, _w, h} = Window.menu_item_rect("Replace in Project…")
        assert y + h <= height
        refute "Find…" in labels()
        {:ok, context}
      end

      and_ "the wheel scrolls it back to the top", context do
        {x, y, w, h} = Window.menu_item_rect(hd(labels()))

        for _ <- 1..12 do
          Window.raw({:cursor_scroll, {{0.0, 1.0}, {x + w / 2, y + h / 2}}})
        end

        Window.await(fn -> hd(labels()) == "Find…" end)
        assert hd(Window.rows(1)) == "some notes"
        {:ok, context}
      end

      and_ "a click on an item that had to be scrolled to still chooses it", context do
        Window.keys("<End>")
        Window.await(fn -> selected() == "Replace in Project…" end)
        Window.click_menu_item("Replace in Project…")
        cmdline(":Replace ")
        Window.keys("<Esc>")
        Window.resize(Window.default_size())
        {:ok, context}
      end
    end

    scenario "a menu near the right edge of a narrow window stays inside it" do
      given_ "a window barely wider than the bar", context do
        Window.start_with(@files, open: "notes.txt")
        Window.resize({480, 500})
        {:ok, context}
      end

      when_ "Help, the last menu, is opened", context do
        open("Help")
        {:ok, context}
      end

      then_ "its items end inside the window", context do
        {width, _} = Window.window_pixels()

        for label <- labels() do
          {x, _y, w, _h} = Window.menu_item_rect(label)
          assert x >= 0 and x + w <= width
        end

        {:ok, context}
      end

      and_ "they can still be clicked", context do
        Window.click_menu_item("About VimScenic")
        Window.await_message("VimScenic")
        Window.resize(Window.default_size())
        {:ok, context}
      end
    end
  end

  spex "The bar survives what the panes survive",
    description: "Crashes",
    fail_on_error_logs: false do
    scenario "the bar's own component is killed with a menu open" do
      given_ "Edit open", context do
        Window.start_with(@files, open: "notes.txt")
        open("Edit")
        {:ok, Map.put(context, :items, labels())}
      end

      when_ "the process drawing the bar is killed", context do
        pid = Window.component_pid(:menu)
        assert is_pid(pid)
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.component_pid(:menu)) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the bar and the open menu are drawn again as they were", context do
        Window.await(fn -> Window.menu_bar() != nil end, 10_000)
        Window.await_menu("Edit", 10_000)
        assert labels() == context.items
        {:ok, context}
      end

      and_ "the menu still works", context do
        Window.click_menu_item("Select All")
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        {:ok, context}
      end
    end

    scenario "the workspace is killed with a menu open" do
      given_ "File open and unsaved text in a buffer", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("ccunsaved<Esc>")
        open("File")
        {:ok, context}
      end

      when_ "the workspace is killed", context do
        pid = Window.workspace_pid()
        Process.exit(pid, :kill)
        Window.await(fn -> (new = Window.workspace_pid()) && new != pid end, 10_000)
        {:ok, context}
      end

      then_ "the bar is back with no menu open, and the editor says what it kept", context do
        Window.await(fn -> Window.menu_bar() != nil and Window.menu() == nil end, 10_000)
        Window.await_message("restarted after an error", 10_000)
        {:ok, context}
      end

      and_ "the menus work again, and the buffer is still there to go to", context do
        Window.choose("Go", "Go to Buffer…")
        picker = bar("Buffers")
        assert "notes.txt" in picker.items
        Window.keys("notes<CR>")
        Window.await_rows(1, ["unsaved"])
        {:ok, context}
      end
    end
  end
end
