defmodule VimScenic.MenuBarPixelsSpex do
  @moduledoc """
  The menu bar as it is painted.

  The other menu spex read what the bar told Scenic it drew. This one reads
  the window's pixels back from the X server, to catch a bar that is in the
  graph but the colour of the text behind it, a menu drawn under the panes
  instead of over them, a selection nobody can see, or a tick that is not
  there.

  The checks are relative: this region differs from that one. No colour of
  any theme is written here.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Screen, Window}

  @moduletag timeout: 120_000

  unless Screen.available?() do
    @moduletag skip: "the screen cannot be read here: this needs an X display and python-xlib"
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @files %{"notes.txt" => "some notes\nwith a needle in them\nand a second needle\n"}

  # A rectangle a little inside another, away from borders and neighbours.
  defp inside({x, y, w, h}, by \\ 3), do: {x + by, y + by, w - 2 * by, h - 2 * by}

  # A stretch of the bar to the right of the last title, where nothing is written.
  defp blank_bar do
    {x, _y, w, h} = Window.menu_title_rect("Help")
    {x + w + 60, 4, 200, h - 10}
  end

  # A stretch of the pane below the file's three lines, where nothing is written.
  defp blank_pane do
    %{left: left, top: top, width: width} = Window.bounds(1)
    {left + width - 400, top + 300, 300, 80}
  end

  # Where an item's tick would be: the cell before its label.
  defp tick_rect(label) do
    {x, y, _w, h} = Window.menu_item_rect(label)
    {cell_w, _} = Window.cell_size()
    {x + cell_w, y + 2, cell_w * 1.2, h - 4}
  end

  spex "The bar on screen", description: "Read back from the X server" do
    scenario "the bar is painted, and not in the colour of the text area" do
      given_ "a fresh editor", context do
        Window.start_with(@files, open: "notes.txt")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "the bar's background differs from the pane's", context do
        bar = Screen.background(context.shot, blank_bar())
        pane = Screen.background(context.shot, blank_pane())
        refute Screen.same?(bar, pane)
        {:ok, Map.put(context, :bar, bar)}
      end

      and_ "every title is written on it, in something that stands out", context do
        for title <- ~w(File Edit Search View Go Tools Help) do
          rect = inside(Window.menu_title_rect(title))
          assert Screen.same?(Screen.background(context.shot, rect), context.bar)
          ink = Screen.ink(context.shot, rect)
          assert ink != nil, "#{title} is not painted"
          assert Screen.distance(ink, context.bar) > 80
        end

        {:ok, context}
      end

      and_ "the bar ends where the pane begins: the row under it is the pane's first", context do
        %{left: left, top: top, width: width} = Window.bounds(1)
        # the first line of text is painted just under the bar
        assert Screen.ink(context.shot, {left, top + 2, width / 4, 18}) != nil
        {:ok, context}
      end
    end

    scenario "an open menu is painted over the text, and leaves nothing behind" do
      given_ "a file whose first lines are where the File menu will hang", context do
        Window.start_with(@files, open: "notes.txt")
        # any key takes away the message that announced the file
        Window.keys("<Esc>")
        Window.await(fn -> Window.messages() == [] end)
        {:ok, Map.put(context, :before, Screen.settled())}
      end

      when_ "F10 opens the File menu", context do
        Window.keys("<F10>")
        Window.await_menu("File")
        {:ok, Map.put(context, :open, Screen.settled())}
      end

      then_ "its rows are painted in a colour that is not the pane's", context do
        row = inside(Window.menu_item_rect("Quit"))
        menu = Screen.background(context.open, row)
        refute Screen.same?(menu, Screen.background(context.open, blank_pane()))
        # where there was text or empty pane before, there is menu now
        refute Screen.same?(menu, Screen.background(context.before, row))
        assert Screen.ink(context.open, row) != nil
        {:ok, Map.put(context, :menu, menu)}
      end

      and_ "the selected row is painted differently from the others", context do
        selected = Screen.background(context.open, inside(Window.menu_item_rect("New File")))
        refute Screen.same?(selected, context.menu)
        other = Screen.background(context.open, inside(Window.menu_item_rect("Save")))
        assert Screen.same?(other, context.menu)
        {:ok, Map.put(context, :selected, selected)}
      end

      and_ "Down moves the paint with the selection", context do
        Window.keys("<Down>")
        Window.await(fn -> Window.menu().selected == "Open File…" end)
        shot = Screen.settled()
        now = Screen.background(shot, inside(Window.menu_item_rect("Open File…")))
        assert Screen.same?(now, context.selected)
        was = Screen.background(shot, inside(Window.menu_item_rect("New File")))
        assert Screen.same?(was, context.menu)
        {:ok, context}
      end

      and_ "Escape puts back exactly what was there", context do
        Window.keys("<Esc>")
        Window.await_menu(nil)
        assert Screen.settled().data == context.before.data
        {:ok, context}
      end
    end

    scenario "the title under the pointer is lit, and the open one joins its menu" do
      given_ "the pointer away from the bar", context do
        Window.start_with(@files, open: "notes.txt")
        %{left: left, top: top} = Window.bounds(1)
        Window.hover({left + 300, top + 300})
        shot = Screen.settled()

        {:ok,
         Map.put(context, :plain, Screen.background(shot, inside(Window.menu_title_rect("Go"))))}
      end

      when_ "the pointer rests on Go", context do
        Window.hover_menu("Go")
        Window.await(fn -> Enum.any?(Window.menu_titles(), &(&1.label == "Go" and &1.hover)) end)
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "Go's background changes and its neighbours' do not", context do
        lit = Screen.background(context.shot, inside(Window.menu_title_rect("Go")))
        refute Screen.same?(lit, context.plain)

        for title <- ~w(View Tools) do
          other = Screen.background(context.shot, inside(Window.menu_title_rect(title)))
          assert Screen.same?(other, context.plain)
        end

        {:ok, context}
      end

      and_ "clicked, the title takes the colour of the menu hanging from it", context do
        Window.click_menu("Go")
        Window.await_menu("Go")
        shot = Screen.settled()
        title = Screen.background(shot, inside(Window.menu_title_rect("Go")))
        menu = Screen.background(shot, inside(Window.menu_item_rect("Next Buffer")))
        assert Screen.same?(title, menu)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "a greyed item is fainter, and a tick is painted only where it belongs" do
      given_ "the View menu open in a single pane", context do
        Window.start_with(@files, open: "notes.txt")
        Window.click_menu("View")
        Window.await_menu("View")
        # away from the items, so no row is highlighted under the pointer
        Window.hover_menu("View")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "Close Pane, which cannot be chosen, is written fainter than Split Right", context do
        shot = context.shot
        menu = Screen.background(shot, inside(Window.menu_item_rect("Split Right")))
        strong = Screen.ink(shot, inside(Window.menu_item_rect("Split Right")))
        faint = Screen.ink(shot, inside(Window.menu_item_rect("Close Pane")))
        assert strong != nil and faint != nil
        assert Screen.distance(faint, menu) < Screen.distance(strong, menu) - 40
        {:ok, context}
      end

      and_ "Menu Bar has a tick and File Tree has none", context do
        assert Screen.ink(context.shot, tick_rect("Menu Bar")) != nil
        assert Screen.ink(context.shot, tick_rect("File Tree")) == nil
        {:ok, context}
      end

      and_ "once the tree is open, File Tree has one too", context do
        Window.click_menu_item("File Tree")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        Window.click_menu("View")
        Window.await_menu("View")
        Window.hover_menu("View")
        assert Screen.ink(Screen.settled(), tick_rect("File Tree")) != nil
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "a hidden bar leaves nothing painted where it was" do
      given_ "the bar shown, the cursor off the first line", context do
        Window.start_with(@files, open: "notes.txt")
        Window.keys("G")
        shot = Screen.settled()
        strip = blank_bar()

        context =
          Map.merge(context, %{
            strip: strip,
            bar: Screen.background(shot, strip),
            pane: Screen.background(shot, blank_pane())
          })

        {:ok, context}
      end

      when_ "the bar is hidden", context do
        Window.keys(":Menubar<CR>")
        Window.await(fn -> Window.menu_bar() == nil end)
        Window.await(fn -> Window.bounds(1).top == 0 end)
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "where the bar was is pane now", context do
        now = Screen.background(context.shot, context.strip)
        assert Screen.same?(now, context.pane)
        refute Screen.same?(now, context.bar)
        {:ok, context}
      end

      and_ "the first line of the file is at the very top of the window", context do
        %{left: left, width: width} = Window.bounds(1)
        assert Screen.ink(context.shot, {left, 2, width / 4, 18}) != nil
        Window.keys(":Menubar<CR>")
        Window.await(fn -> Window.menu_bar() != nil end)
        {:ok, context}
      end
    end
  end
end
