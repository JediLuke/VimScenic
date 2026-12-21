defmodule VimScenic.ViewportResizeSpex do
  @moduledoc """
  The window changes size.

  Resizes are sent the way the window system sends them, as reshape events
  to the viewport. After each, the panes must again tile the window, show
  as many rows as fit, and keep the cursor on screen; a burst of them must
  end at the last size without the editor falling over on the way.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    # put the window back to the size every other spex expects
    on_exit(fn ->
      Window.resize(Window.default_size())
      Project.remove_all()
    end)

    :ok
  end

  @text Enum.map_join(1..400, "\n", &"row #{&1}") <> "\n"

  defp rows_that_fit(pane) do
    {_, cell_h} = Window.cell_size()
    round(Window.bounds(pane).height / cell_h) - 1
  end

  defp assert_fits do
    {width, height} = Window.window_pixels()
    {cell_w, cell_h} = Window.cell_size()

    for id <- Window.pane_ids() do
      r = Window.bounds(id)
      assert r.left >= 0 and r.top >= 0

      assert r.left + r.width <= width + cell_w,
             "pane #{id} is wider than the window: #{inspect(r)}"

      assert r.top + r.height + cell_h <= height + cell_h,
             "pane #{id} is taller than the window: #{inspect(r)}"

      assert length(Window.rows(id)) <= rows_that_fit(id)
    end
  end

  spex "Resizing the window", description: "Reflow, row counts and the cursor" do
    scenario "a smaller window shows fewer rows and a larger one more" do
      given_ "a long file in a window of the usual size", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        {:ok, Map.put(context, :rows, length(Window.rows(1)))}
      end

      when_ "the window is made much smaller", context do
        Window.resize({900, 420})
        {:ok, context}
      end

      then_ "fewer rows are drawn, exactly as many as now fit", context do
        Window.await(fn -> length(Window.rows(1)) < context.rows end)
        Window.await(fn -> length(Window.rows(1)) == rows_that_fit(1) end)
        assert_fits()
        assert hd(Window.rows(1)) == "row 1"
        {:ok, context}
      end

      and_ "made larger again, the rows come back", context do
        Window.resize(Window.default_size())
        Window.await(fn -> length(Window.rows(1)) == context.rows end)
        assert_fits()
        {:ok, context}
      end
    end

    scenario "the cursor stays on screen when the window shrinks around it" do
      given_ "the cursor near the bottom of a tall window", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        Window.keys("L")
        line = Enum.at(Window.lines_shown(1), Window.cursor(1).row)
        {:ok, Map.put(context, :line, line)}
      end

      when_ "the window is made short", context do
        Window.resize({1400, 300})
        {:ok, context}
      end

      then_ "the cursor is still on its line, and that line is drawn", context do
        Window.await(fn -> length(Window.rows(1)) == rows_that_fit(1) end)
        Window.await_status(1, "#{context.line}:1")
        assert context.line in Window.lines_shown(1)
        assert Enum.at(Window.lines_shown(1), Window.cursor(1).row) == context.line
        assert_fits()
        {:ok, context}
      end
    end

    scenario "split panes share the new size" do
      given_ "three panes", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        Window.keys(":vs<CR>:sp<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        {:ok, context}
      end

      when_ "the window is made narrower and shorter", context do
        Window.resize({1000, 500})
        {:ok, context}
      end

      then_ "all three are still there, inside the window, apart from each other", context do
        Window.await(fn ->
          Enum.all?(Window.pane_ids(), &(Window.bounds(&1).left + Window.bounds(&1).width <= 1010))
        end)

        assert length(Window.pane_ids()) == 3
        assert_fits()
        rects = for id <- Window.pane_ids(), do: Window.bounds(id)

        for a <- rects, b <- rects, a != b do
          assert a.left + a.width <= b.left + 0.5 or b.left + b.width <= a.left + 0.5 or
                   a.top + a.height <= b.top + 0.5 or b.top + b.height <= a.top + 0.5
        end

        {:ok, context}
      end

      and_ "every pane still shows the file", context do
        for id <- Window.pane_ids(), do: assert(hd(Window.rows(id)) == "row 1")
        {:ok, context}
      end
    end

    scenario "the tree keeps its width and the editor takes the rest" do
      given_ "the tree beside a file", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        Window.keys(":tree<CR><C-w>l")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        tree = Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list))
        {:ok, Map.merge(context, %{tree: tree, width: Window.bounds(tree).width})}
      end

      when_ "the window is made narrower", context do
        Window.resize({1000, 700})
        {:ok, context}
      end

      then_ "the tree is as wide as before and the editor narrower", context do
        [editor] = Window.pane_ids() -- [context.tree]
        Window.await(fn -> Window.bounds(editor).left + Window.bounds(editor).width <= 1010 end)
        assert Window.bounds(context.tree).width == context.width
        assert_fits()
        {:ok, context}
      end
    end

    scenario "a burst of resizes ends at the last size" do
      given_ "a file", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        {:ok, context}
      end

      when_ "the window is dragged through forty sizes without a pause", context do
        {:ok, viewport} = Scenic.ViewPort.info(:main_viewport)

        for n <- 1..40 do
          size = {700 + rem(n * 37, 600) * 1.0, 300 + rem(n * 53, 500) * 1.0}
          Scenic.ViewPort.Input.send(viewport, {:viewport, {:reshape, size}})
        end

        Window.resize({1200, 640})
        {:ok, context}
      end

      then_ "the editor is laid out for the last size, and alive", context do
        Window.await(fn -> length(Window.rows(1)) == rows_that_fit(1) end)
        {cell_w, _} = Window.cell_size()
        assert_in_delta Window.bounds(1).width, 1200, cell_w
        assert_fits()
        Window.keys("Gx")
        Window.await_status(1, "[+]")
        {:ok, context}
      end
    end

    scenario "a window too small for anything still does not break the editor" do
      given_ "three panes", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        Window.keys(":vs<CR>:sp<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        {:ok, context}
      end

      when_ "the window is shrunk to a few cells and then restored", context do
        Window.resize({60, 40})
        Window.keys("j")
        Window.resize(Window.default_size())
        {:ok, context}
      end

      then_ "the three panes are back, showing the file, and keys work", context do
        Window.await(fn ->
          length(Window.pane_ids()) == 3 and Enum.all?(Window.pane_ids(), &(Window.rows(&1) != []))
        end)

        assert_fits()
        Window.keys("ggx")
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(hd(Window.rows(&1)) == "ow 1")) end)
        {:ok, context}
      end
    end

    scenario "the command line stays on the last row after a resize" do
      given_ "a window resized twice", context do
        Window.start_with(%{"long.txt" => @text}, open: "long.txt")
        Window.resize({1100, 520})
        Window.resize({1250, 700})
        {:ok, context}
      end

      when_ "a message is shown", context do
        Window.keys(":pwd<CR>")
        {:ok, context}
      end

      then_ "it is drawn, and the pane ends one row above the window's bottom", context do
        Window.await(fn -> Window.messages() != [] end)
        {_, cell_h} = Window.cell_size()
        {_, height} = Window.window_pixels()
        %{top: top, height: pane_h} = Window.bounds(1)
        assert_in_delta top + pane_h + cell_h, height, cell_h
        {:ok, context}
      end
    end
  end
end
