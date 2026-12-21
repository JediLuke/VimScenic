defmodule VimScenic.LaunchSpex do
  @moduledoc """
  The editor starts, and what it draws is where it should be.

  Every other spex takes this for granted: one pane, one empty buffer,
  normal mode, a caret, a status line, an empty echo area. The second half
  asks *where* things are, measured from what was drawn, because "it is in
  the graph" says nothing about a status line drawn over the text or a pane
  that stops short of the window's edge.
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

  spex "The editor starts with one empty buffer",
    description: "What is on screen before a key is pressed" do
    scenario "one pane shows one empty, unnamed buffer" do
      given_ "an empty project", context do
        {:ok, Map.put(context, :dir, Window.start_with(%{}))}
      end

      then_ "there is one pane and it has the keyboard", context do
        assert Window.pane_ids() == [1]
        assert Window.focused_pane() == 1
        assert Window.pane(1).label == "[No Name]"
        {:ok, context}
      end

      and_ "the buffer is one empty line, unmodified", context do
        assert Window.rows(1) == [""]
        assert Window.pane(1).lines == 1
        refute Window.pane(1).modified
        assert Window.lines_shown(1) == [1]
        {:ok, context}
      end

      and_ "the status line shows the mode, the name and the position", context do
        assert Window.mode(1) == "NORMAL"
        assert Window.status(1) =~ "[No Name]"
        assert Window.status(1) =~ "1:1"
        refute Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ "nothing else is open", context do
        assert Window.cmdline() == nil
        assert Window.messages() == []
        assert Window.picker() == nil
        {:ok, context}
      end
    end

    scenario "the caret is a block on the first cell" do
      given_ "a fresh editor", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "a block caret is drawn at row 0, column 0", context do
        assert Window.cursor(1) == %{row: 0, col: 0, shape: :block}
        {:ok, context}
      end
    end

    scenario "the project directory is the one the editor was started in" do
      given_ "an editor started in a directory", context do
        {:ok, Map.put(context, :dir, Window.start_with(%{"a.txt" => "a\n"}))}
      end

      when_ ":pwd is asked", context do
        Window.keys(":pwd<CR>")
        {:ok, context}
      end

      then_ "the echo area shows that directory", context do
        Window.await_message(Path.basename(context.dir))
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "every start is a clean slate" do
      given_ "an editor with a split, a dirty buffer and a register", context do
        Window.start_with(%{"a.txt" => "kept\n"}, open: "a.txt")
        Window.keys("yyivs dirty<Esc>:vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ "the editor is started again", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "one pane, no buffers carried over, nothing to paste", context do
        Window.await(fn -> Window.pane_ids() == [1] end)
        Window.await_all_rows(1, [""])
        Window.keys("p")
        Window.await_all_rows(1, [""])
        Window.keys(":ls<CR>")
        Window.await(fn -> Window.messages() != [] end)
        refute Enum.any?(Window.messages(), &(&1 =~ "a.txt"))
        {:ok, context}
      end
    end
  end

  spex "The window is laid out as it should be",
    description: "Positions measured from what was drawn" do
    scenario "the pane fills the window, leaving one row for the command line" do
      given_ "a fresh editor", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "the pane starts at the left edge, right under the menu bar", context do
        %{left: left, top: top} = Window.bounds(1)
        assert Window.top() > 0
        assert {left, top} == {0, Window.top()}
        {:ok, context}
      end

      and_ "it is as wide as the window, to within a cell", context do
        {cell_w, _} = Window.cell_size()
        {width, _} = Window.window_pixels()
        %{width: pane_w} = Window.bounds(1)
        assert_in_delta pane_w, width, cell_w
        assert pane_w <= width
        {:ok, context}
      end

      and_ "it stops one row above the bottom, to within a cell", context do
        {_, cell_h} = Window.cell_size()
        {_, height} = Window.window_pixels()
        %{top: top, height: pane_h} = Window.bounds(1)
        assert top + pane_h + cell_h <= height
        assert_in_delta top + pane_h + cell_h, height, cell_h
        {:ok, context}
      end
    end

    scenario "text rows never reach the status line" do
      given_ "a file longer than the window", context do
        text = Enum.map_join(1..300, "\n", &"line #{&1}")
        Window.start_with(%{"long.txt" => text}, open: "long.txt")
        {:ok, context}
      end

      then_ "the rows drawn fill the pane except its last row", context do
        {_, cell_h} = Window.cell_size()
        pane_rows = round(Window.bounds(1).height / cell_h)
        assert length(Window.rows(1)) == pane_rows - 1
        assert List.first(Window.rows(1)) == "line 1"
        assert List.last(Window.rows(1)) == "line #{pane_rows - 1}"
        {:ok, context}
      end

      and_ "the lines shown are consecutive from 1", context do
        shown = Window.lines_shown(1)
        assert shown == Enum.to_list(1..length(shown))
        {:ok, context}
      end
    end

    scenario "the line-number gutter is as wide as the largest number needs" do
      given_ "a file of 9 lines and a file of 12,000", context do
        short = Enum.map_join(1..9, "\n", &"s#{&1}")
        long = Enum.map_join(1..12_000, "\n", &"l#{&1}")
        Window.start_with(%{"short.txt" => short, "long.txt" => long}, open: "short.txt")
        {:ok, context}
      end

      then_ "a short file gets room for three digits and a space", context do
        {cell_w, _} = Window.cell_size()
        {x, _, _, _} = Window.cell_rect(1, 0, 0)
        assert_in_delta x - Window.bounds(1).left, 4 * cell_w, 0.5
        {:ok, context}
      end

      and_ "12,000 lines get room for five digits and a space", context do
        Window.keys(":e long.txt<CR>")
        Window.await_text(1, "l1")
        {cell_w, _} = Window.cell_size()
        {x, _, _, _} = Window.cell_rect(1, 0, 0)
        assert_in_delta x - Window.bounds(1).left, 6 * cell_w, 0.5
        {:ok, context}
      end
    end

    scenario "a file named on the way in is what the first pane shows" do
      given_ "a project with a file", context do
        Window.start_with(%{"notes.txt" => "first line\nsecond line\nthird line\n"},
          open: "notes.txt"
        )

        {:ok, context}
      end

      then_ "its lines are drawn and its name is in the status line", context do
        Window.await_all_rows(1, ["first line", "second line", "third line"])
        assert Window.status(1) =~ "notes.txt"
        assert Window.pane(1).lines == 3
        refute Window.pane(1).modified
        {:ok, context}
      end
    end
  end
end
