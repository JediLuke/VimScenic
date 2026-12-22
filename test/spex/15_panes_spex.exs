defmodule VimScenic.PanesSpex do
  @moduledoc """
  Split panes.

  A pane is a view: it has its own cursor and its own scroll position, and
  two panes may show the same buffer. These scenarios split, move between,
  close and resize panes, and check both what each pane shows and where it
  is: the panes must tile the window with nothing overlapping and nothing
  left over.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @text Enum.map_join(1..80, "\n", &"line number #{&1}") <> "\n"

  defp panes(count) do
    Window.await(fn -> length(Window.pane_ids()) == count end)
    Window.pane_ids()
  end

  defp rects, do: for(id <- Window.pane_ids(), do: {id, Window.bounds(id)})

  # Every pair of panes is apart, and together they cover the area above the
  # command line apart from the one-cell dividers between side-by-side panes.
  defp assert_tiled do
    all = rects()
    {cell_w, cell_h} = Window.cell_size()
    {cols, rows} = Window.window_cells()

    for {a, ra} <- all, {b, rb} <- all, a < b do
      apart? =
        ra.left + ra.width <= rb.left + 0.5 or rb.left + rb.width <= ra.left + 0.5 or
          ra.top + ra.height <= rb.top + 0.5 or rb.top + rb.height <= ra.top + 0.5

      assert apart?, "panes #{a} and #{b} overlap: #{inspect(ra)} #{inspect(rb)}"
    end

    covered = all |> Enum.map(fn {_, r} -> r.width * r.height end) |> Enum.sum()
    whole = cols * cell_w * (rows - 1) * cell_h
    # a divider between side-by-side panes takes one column, at most one per pane
    dividers = (length(all) - 1) * cell_w * (rows - 1) * cell_h
    assert covered <= whole + 1
    assert covered >= whole - dividers - 1
  end

  spex "Splitting", description: ":sp :vs and what each pane shows" do
    scenario "a vertical split puts two panes side by side on the same buffer" do
      given_ "a file in one pane", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ ":vs is run", context do
        Window.keys(":vs<CR>")
        {:ok, context}
      end

      then_ "there are two panes showing the file, the new one focused", context do
        [first, second] = panes(2)
        Window.await_text(second, "line number 1")
        assert Window.rows(first) == Window.rows(second)
        assert Window.focused_pane() == second
        assert Window.mode(second) == "NORMAL"
        # the pane that lost the keyboard shows no mode, once it has been
        # drawn again (it was last drawn with the command line open)
        Window.await(fn -> Window.mode(first) == nil end)
        {:ok, context}
      end

      and_ "they sit side by side, the same height, and tile the window", context do
        [{_, left}, {_, right}] = Enum.sort_by(rects(), fn {_, r} -> r.left end)
        assert left.top == right.top
        assert left.height == right.height
        assert right.left > left.left + left.width - 1
        assert_in_delta left.width, right.width, 2 * elem(Window.cell_size(), 0)
        assert_tiled()
        {:ok, context}
      end

      and_ "the unfocused pane draws its caret as an outline", context do
        [first, second] = Window.pane_ids()
        assert Window.cursor(second).shape == :block
        assert Window.cursor(first).shape == :outline
        {:ok, context}
      end
    end

    scenario "a horizontal split puts one pane above the other" do
      given_ "a file in one pane", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ ":sp is run", context do
        Window.keys(":sp<CR>")
        {:ok, context}
      end

      then_ "the two panes are the same width, one above the other", context do
        panes(2)
        [{_, top}, {_, bottom}] = Enum.sort_by(rects(), fn {_, r} -> r.top end)
        assert top.left == bottom.left
        assert top.width == bottom.width
        assert bottom.top >= top.top + top.height - 0.5
        assert_tiled()
        {:ok, context}
      end

      and_ "each has its own status line", context do
        for id <- Window.pane_ids(), do: assert(Window.status(id) =~ "a.txt")
        {:ok, context}
      end
    end

    scenario "a split can open another file" do
      given_ "two files", context do
        Window.start_with(%{"a.txt" => "in a\n", "b.txt" => "in b\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ ":vs b.txt is run", context do
        Window.keys(":vs b.txt<CR>")
        {:ok, context}
      end

      then_ "the new pane shows b and the old one still shows a", context do
        [first, second] = panes(2)
        Window.await_all_rows(second, ["in b"])
        assert Window.rows(first) == ["in a"]
        assert Window.status(first) =~ "a.txt"
        assert Window.status(second) =~ "b.txt"
        {:ok, context}
      end
    end

    scenario "the keys Ctrl-w s and Ctrl-w v split too" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "Ctrl-w v and then Ctrl-w s are pressed", context do
        Window.keys("<C-w>v")
        panes(2)
        Window.keys("<C-w>s")
        {:ok, context}
      end

      then_ "there are three panes and they tile the window", context do
        panes(3)
        assert_tiled()
        {:ok, context}
      end
    end

    scenario "a pane too small to split says so" do
      given_ "a file split until the panes are narrow", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        for _ <- 1..12, do: Window.keys(":vs<CR>")
        {:ok, Map.put(context, :before, length(Window.pane_ids()))}
      end

      when_ "one more split is asked for", context do
        Window.keys(":vs<CR>")
        {:ok, context}
      end

      then_ "it is refused with a reason, and nothing changes", context do
        Window.await_message("Not enough room")
        assert Window.error?()
        assert length(Window.pane_ids()) == context.before
        assert context.before < 13
        assert_tiled()
        {:ok, context}
      end
    end
  end

  spex "Two views of one buffer", description: "Independent cursors, shared text" do
    scenario "an edit in one pane appears in the other" do
      given_ "one file in two panes", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys(":vs<CR>")
        {:ok, Map.put(context, :panes, panes(2))}
      end

      when_ "the first line is changed in the focused pane", context do
        Window.keys("ccCHANGED HERE<Esc>")
        {:ok, context}
      end

      then_ "both panes show the change", context do
        for id <- context.panes, do: Window.await_text(id, "CHANGED HERE")
        for id <- context.panes, do: assert(Window.status(id) =~ "[+]")
        {:ok, context}
      end
    end

    scenario "each pane keeps its own cursor and scroll position" do
      given_ "one file in two panes", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys(":vs<CR>")
        {:ok, Map.put(context, :panes, panes(2))}
      end

      when_ "the focused pane goes to line 70", context do
        Window.keys("70G")
        {:ok, context}
      end

      then_ "it shows line 70 and the other still shows the top", context do
        [first, second] = context.panes
        Window.await_status(second, "70:1")
        Window.await_text(second, "line number 70")
        assert Window.status(first) =~ "1:1"
        assert List.first(Window.rows(first)) == "line number 1"
        refute Window.text(first) =~ "line number 70"
        {:ok, context}
      end
    end

    scenario "a cursor in another pane stays on its text when lines are added above it" do
      given_ "two panes, one with its cursor on line 4", context do
        Window.start_marked("l1\nl2\nl3\n|l4\nl5")
        Window.keys(":vs<CR>")
        [first, second] = panes(2)
        Window.await_status(first, "4:1")
        {:ok, Map.merge(context, %{first: first, second: second})}
      end

      when_ "two lines are added at the top in the other pane", context do
        Window.keys("ggOnew a<CR>new b<Esc>")
        {:ok, context}
      end

      then_ "the first pane's cursor has moved down with its line", context do
        Window.await_status(context.first, "6:1")
        row = Window.cursor(context.first).row
        assert Enum.at(Window.rows(context.first), row) == "l4"
        {:ok, context}
      end
    end

    scenario "a cursor in another pane survives its line being deleted" do
      given_ "two panes, one with its cursor on the last line", context do
        Window.start_marked("l1\nl2\n|l3")
        Window.keys(":vs<CR>")
        [first, second] = panes(2)
        {:ok, Map.merge(context, %{first: first, second: second})}
      end

      when_ "the other pane deletes every line", context do
        Window.keys("ggdG")
        {:ok, context}
      end

      then_ "both panes show the empty buffer with the cursor at its start", context do
        for id <- [context.first, context.second] do
          Window.await_all_rows(id, [""])
          Window.await_status(id, "1:1")
        end

        {:ok, context}
      end
    end
  end

  spex "Moving between panes", description: "Ctrl-w and its directions" do
    scenario "focus moves by direction" do
      given_ "three panes: a on the left, b above c on the right", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n", "c.txt" => "ccc\n"},
          open: "a.txt"
        )

        Window.keys(":vs b.txt<CR>:sp c.txt<CR>")
        [a, b, c] = panes(3)
        Window.await_status(c, "c.txt")
        {:ok, Map.merge(context, %{a: a, b: b, c: c})}
      end

      then_ "the newest pane has the focus", context do
        assert Window.focused_pane() == context.c
        {:ok, context}
      end

      and_ "a new pane opens below the one it split: Ctrl-w k goes up to b, Ctrl-w j back down",
           context do
        assert Window.bounds(context.c).top > Window.bounds(context.b).top
        Window.keys("<C-w>k")
        Window.await(fn -> Window.focused_pane() == context.b end)
        Window.keys("<C-w>j")
        Window.await(fn -> Window.focused_pane() == context.c end)
        {:ok, context}
      end

      and_ "Ctrl-w h goes left to a, Ctrl-w l comes back", context do
        Window.keys("<C-w>h")
        Window.await(fn -> Window.focused_pane() == context.a end)
        Window.keys("<C-w>l")
        Window.await(fn -> Window.focused_pane() in [context.b, context.c] end)
        {:ok, context}
      end

      and_ "moving towards an edge with no pane does nothing", context do
        Window.keys("<C-w>h<C-w>h<C-w>h<C-w>k<C-w>k")
        Window.await(fn -> Window.focused_pane() == context.a end)
        refute Window.error?()
        {:ok, context}
      end

      and_ "typing goes to the pane that has the focus and no other", context do
        Window.keys("iX<Esc>")
        Window.await_all_rows(context.a, ["Xaaa"])
        assert Window.rows(context.b) == ["bbb"]
        assert Window.rows(context.c) == ["ccc"]
        {:ok, context}
      end
    end

    scenario "Ctrl-w w cycles and Ctrl-w p returns" do
      given_ "three panes", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        Window.keys(":vs<CR>:vs<CR>")
        {:ok, Map.put(context, :panes, panes(3))}
      end

      then_ "Ctrl-w w visits every pane and comes back round", context do
        start = Window.focused_pane()

        visited =
          for _ <- 1..3 do
            Window.keys("<C-w>w")
            Window.focused_pane()
          end

        assert Enum.sort(visited) == Enum.sort(context.panes)
        assert List.last(visited) == start
        {:ok, context}
      end

      and_ "Ctrl-w p goes to the pane that had the focus before", context do
        before = Window.focused_pane()
        Window.keys("<C-w>w")
        refute Window.focused_pane() == before
        Window.keys("<C-w>p")
        Window.await(fn -> Window.focused_pane() == before end)
        {:ok, context}
      end

      and_ "exactly one pane is ever drawn as focused", context do
        for _ <- 1..4 do
          Window.keys("<C-w>w")
          assert Enum.count(Window.pane_ids(), &Window.pane(&1).focused) == 1
          assert Enum.count(Window.pane_ids(), &(Window.mode(&1) != nil)) == 1
        end

        {:ok, context}
      end
    end
  end

  spex "Closing panes", description: ":q :close :only" do
    scenario ":q closes the pane and the others take its room" do
      given_ "three panes", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys(":vs<CR>:sp<CR>")
        panes(3)
        {:ok, context}
      end

      when_ ":q is run", context do
        Window.keys(":q<CR>")
        {:ok, context}
      end

      then_ "two panes are left, tiling the window, one of them focused", context do
        panes(2)
        assert_tiled()
        assert Window.focused_pane() in Window.pane_ids()
        refute VimScenic.API.quit?()
        {:ok, context}
      end

      and_ "the buffer is still open", context do
        for id <- Window.pane_ids(), do: assert(Window.status(id) =~ "a.txt")
        {:ok, context}
      end
    end

    scenario ":only keeps the focused pane" do
      given_ "three panes on three files, the middle one focused", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n", "c.txt" => "ccc\n"},
          open: "a.txt"
        )

        Window.keys(":vs b.txt<CR>:vs c.txt<CR>")
        [_, b, _] = panes(3)
        Window.click_pane(b)
        Window.await(fn -> Window.focused_pane() == b end)
        {:ok, Map.put(context, :b, b)}
      end

      when_ ":only is run", context do
        Window.keys(":only<CR>")
        {:ok, context}
      end

      then_ "that pane alone is left, filling the window", context do
        Window.await(fn -> Window.pane_ids() == [context.b] end)
        assert Window.rows(context.b) == ["bbb"]
        assert Window.bounds(context.b).left == 0
        assert_tiled()
        {:ok, context}
      end

      and_ "the other files are still open as hidden buffers", context do
        Window.keys(":ls<CR>")
        Window.await(fn -> length(Window.messages()) == 3 end)
        {:ok, context}
      end
    end

    scenario ":close refuses to close the last pane" do
      given_ "one pane", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ ":close is run", context do
        Window.keys(":close<CR>")
        {:ok, context}
      end

      then_ "the pane stays and the editor has not quit", context do
        Window.await(fn -> Window.error?() end)
        assert Window.pane_ids() == [1]
        refute VimScenic.API.quit?()
        {:ok, context}
      end
    end

    scenario "a closed pane's number is not given to a new pane's old content" do
      given_ "a split closed and a new split made on another file", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n"}, open: "a.txt")
        Window.keys(":vs<CR>")
        panes(2)
        Window.keys(":q<CR>")
        panes(1)
        Window.keys(":vs b.txt<CR>")
        {:ok, context}
      end

      then_ "the new pane shows only the new file, never the old pane's rows", context do
        [_, new] = panes(2)
        Window.await_all_rows(new, ["bbb"])
        {:ok, context}
      end
    end

    scenario "a split for a file that cannot be opened leaves the window as it was" do
      given_ "a file filling the window", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n", "dir/inside.txt" => "x\n"},
          open: "a.txt"
        )

        {:ok, Map.put(context, :before, rects())}
      end

      when_ ":vs is given a directory", context do
        Window.keys(":vs dir<CR>")
        {:ok, context}
      end

      then_ "it says why, and there is still one pane, where it was, with the keyboard", context do
        Window.await_message("dir: is a directory")
        assert Window.error?()
        assert rects() == context.before
        assert Window.focused_pane() == 1
        assert Window.rows(1) == ["aaa"]
        {:ok, context}
      end

      and_ "the same goes for :sp and :new", context do
        Window.keys(":sp dir<CR>")
        Window.await_message("dir: is a directory")
        Window.keys(":new dir<CR>")
        Window.await_message("dir: is a directory")
        assert rects() == context.before
        {:ok, context}
      end

      and_ "splits made afterwards, of another buffer, work and keep its unsaved text", context do
        Window.keys(":e b.txt<CR>")
        Window.await_all_rows(1, ["bbb"])
        Window.keys("x:vs<CR>:sp a.txt<CR>")
        [first, second, third] = panes(3)
        Window.await_all_rows(first, ["bb"])
        Window.await_all_rows(second, ["bb"])
        Window.await_all_rows(third, ["aaa"])
        Window.await_status(first, "[+]")
        assert_tiled()
        {:ok, context}
      end
    end
  end
end
