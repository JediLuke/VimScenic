defmodule VimScenic.ScrollingSpex do
  @moduledoc """
  Scrolling, by key and by wheel.

  What matters is what ends up on screen: which lines the pane draws, in
  order, with no gaps and no repeats, and that the cursor is among them.
  Every scenario reads the line numbers the rows carry rather than trusting
  a scroll offset.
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

  defp long_file(lines \\ 500) do
    text = Enum.map_join(1..lines, "\n", &"row #{&1}") <> "\n"
    Window.start_with(%{"long.txt" => text}, open: "long.txt")
  end

  defp shown, do: Window.lines_shown(1)
  defp top, do: hd(shown())
  defp height, do: length(shown())

  defp cursor_line do
    [_, line] = Regex.run(~r/(\d+):\d+/, Window.status(1))
    String.to_integer(line)
  end

  # What every scroll must leave behind.
  defp assert_coherent do
    lines = shown()

    assert lines == Enum.to_list(hd(lines)..List.last(lines)),
           "the rows are not consecutive lines: #{inspect(lines)}"

    assert Window.rows(1) == Enum.map(lines, &"row #{&1}")

    assert cursor_line() in lines,
           "the cursor's line #{cursor_line()} is not among #{inspect(lines)}"

    assert Enum.at(lines, Window.cursor(1).row) == cursor_line()
  end

  spex "Scrolling by key", description: "Ctrl-d u f b e y and zt zz zb" do
    scenario "Ctrl-d and Ctrl-u move half a screen and take the cursor along" do
      given_ "a long file at its top", context do
        long_file()
        {:ok, Map.put(context, :height, height())}
      end

      when_ "Ctrl-d is pressed", context do
        Window.keys("<C-d>")
        {:ok, context}
      end

      then_ "the view and the cursor are both about half a screen further down", context do
        half = div(context.height, 2)
        Window.await(fn -> top() > 1 end)
        assert_in_delta top(), 1 + half, 2
        assert_in_delta cursor_line(), 1 + half, 2
        assert_coherent()
        {:ok, context}
      end

      and_ "Ctrl-u goes back to the top", context do
        Window.keys("<C-u>")
        Window.await(fn -> top() == 1 end)
        # the cursor went down by half a screen plus the scroll margin, and
        # comes back up by half a screen
        assert cursor_line() <= 3
        assert_coherent()
        {:ok, context}
      end

      and_ "Ctrl-u at the top stays there", context do
        Window.keys("<C-u><C-u>")
        assert top() == 1
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "Ctrl-f and Ctrl-b move a whole screen" do
      given_ "a long file at its top", context do
        long_file()
        {:ok, Map.put(context, :height, height())}
      end

      when_ "Ctrl-f is pressed twice", context do
        Window.keys("<C-f>")
        Window.await(fn -> top() > 1 end)
        first = top()
        Window.keys("<C-f>")
        Window.await(fn -> top() > first end)
        {:ok, Map.put(context, :first, first)}
      end

      then_ "each press moved the view by nearly a screen", context do
        assert_in_delta context.first - 1, context.height, 3
        assert_in_delta top() - context.first, context.height, 3
        assert_coherent()
        {:ok, context}
      end

      and_ "Ctrl-b twice returns to the top", context do
        Window.keys("<C-b><C-b>")
        Window.await(fn -> top() == 1 end)
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "the last screen ends on the last line and scrolls no further" do
      given_ "a long file", context do
        long_file(300)
        {:ok, context}
      end

      when_ "Ctrl-f is pressed far more often than there are screens", context do
        for _ <- 1..30, do: Window.keys("<C-f>")
        {:ok, context}
      end

      then_ "the last line is on screen and the cursor is on a real line", context do
        Window.await(fn -> 300 in shown() end)
        assert cursor_line() <= 300
        assert_coherent()
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "Ctrl-e and Ctrl-y move the view one line and leave the cursor's line alone" do
      given_ "the cursor in the middle of the screen", context do
        long_file()
        Window.keys("20G")
        Window.await_status(1, "20:1")
        {:ok, Map.put(context, :top, top())}
      end

      when_ "Ctrl-e is pressed three times", context do
        Window.keys("<C-e><C-e><C-e>")
        {:ok, context}
      end

      then_ "the view is three lines down and the cursor is still on line 20", context do
        Window.await(fn -> top() == context.top + 3 end)
        assert cursor_line() == 20
        assert_coherent()
        {:ok, context}
      end

      and_ "Ctrl-y moves it back up", context do
        Window.keys("<C-y><C-y><C-y>")
        Window.await(fn -> top() == context.top end)
        assert cursor_line() == 20
        {:ok, context}
      end

      and_ "scrolling the cursor's line off the top carries the cursor to stay in view", context do
        for _ <- 1..40, do: Window.keys("<C-e>")
        Window.await(fn -> top() > 20 end)
        assert cursor_line() >= top()
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "zt, zz and zb put the cursor's line at the top, middle and bottom" do
      given_ "the cursor on line 200", context do
        long_file()
        Window.keys("200G")
        Window.await_status(1, "200:1")
        {:ok, Map.put(context, :height, height())}
      end

      then_ "zt puts line 200 near the top, leaving the scroll margin", context do
        Window.keys("zt")
        Window.await(fn -> Window.cursor(1).row <= 3 end)
        assert cursor_line() == 200
        assert_coherent()
        {:ok, context}
      end

      and_ "zz puts it in the middle", context do
        Window.keys("zz")
        Window.await(fn -> abs(Window.cursor(1).row - div(context.height, 2)) <= 1 end)
        assert cursor_line() == 200
        assert_coherent()
        {:ok, context}
      end

      and_ "zb puts it near the bottom", context do
        Window.keys("zb")
        Window.await(fn -> Window.cursor(1).row >= context.height - 4 end)
        assert cursor_line() == 200
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "moving the cursor keeps a margin of lines in view" do
      given_ "a long file at its top", context do
        long_file()
        {:ok, Map.put(context, :height, height())}
      end

      when_ "j is pressed until the cursor is past the first screen", context do
        Window.keys("#{context.height + 5}j")
        {:ok, context}
      end

      then_ "the view scrolled, and two lines below the cursor are still visible", context do
        Window.await(fn -> top() > 1 end)
        assert Window.cursor(1).row <= context.height - 3
        assert_coherent()
        {:ok, context}
      end

      and_ "G shows the last line at the bottom, and gg returns to the top", context do
        Window.keys("G")
        Window.await(fn -> List.last(shown()) == 500 end)
        assert cursor_line() == 500
        Window.keys("gg")
        Window.await(fn -> top() == 1 end)
        assert_coherent()
        {:ok, context}
      end
    end
  end

  spex "Scrolling by wheel", description: "The pane under the pointer scrolls" do
    scenario "the wheel scrolls three lines a notch" do
      given_ "a long file at its top", context do
        long_file()
        {:ok, context}
      end

      when_ "the wheel is turned down two notches", context do
        Window.wheel(1, :down, 2)
        {:ok, context}
      end

      then_ "the view starts six lines later", context do
        Window.await(fn -> top() == 7 end)
        assert_coherent()
        {:ok, context}
      end

      and_ "turning it up goes back, and stops at the top", context do
        Window.wheel(1, :up, 5)
        Window.await(fn -> top() == 1 end)
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "the wheel scrolls the pane under the pointer without giving it the keyboard" do
      given_ "two panes on a long file, the right one focused", context do
        long_file()
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        [left, right] = Window.pane_ids()
        assert Window.focused_pane() == right
        {:ok, Map.merge(context, %{left: left, right: right})}
      end

      when_ "the wheel is turned over the left pane", context do
        Window.wheel(context.left, :down, 3)
        {:ok, context}
      end

      then_ "the left pane scrolled and the right one did not", context do
        Window.await(fn -> hd(Window.lines_shown(context.left)) == 10 end)
        assert hd(Window.lines_shown(context.right)) == 1
        {:ok, context}
      end

      and_ "the right pane still has the keyboard", context do
        assert Window.focused_pane() == context.right
        Window.keys("x")
        Window.await(fn -> hd(Window.rows(context.right)) == "ow 1" end)
        {:ok, context}
      end
    end

    scenario "the wheel cannot scroll past the end" do
      given_ "a file a little longer than the screen", context do
        long_file(60)
        {:ok, context}
      end

      when_ "the wheel is turned down a long way", context do
        Window.wheel(1, :down, 60)
        {:ok, context}
      end

      then_ "the last line is on screen and something is still shown", context do
        Window.await(fn -> 60 in shown() end)
        assert shown() != []
        assert_coherent()
        {:ok, context}
      end
    end

    scenario "a short file scrolls until its last line is at the top, and no further" do
      given_ "a file of five lines", context do
        long_file(5)
        {:ok, context}
      end

      when_ "the wheel and the scroll keys are used far more than five lines' worth", context do
        Window.wheel(1, :down, 5)
        Window.keys("<C-d><C-f><C-e><C-e><C-e>")
        {:ok, context}
      end

      then_ "the last line is still on screen, with the cursor on it", context do
        assert shown() == [5]
        assert cursor_line() == 5
        assert_coherent()
        refute Window.error?()
        {:ok, context}
      end

      and_ "scrolling back shows all five lines from the first", context do
        Window.wheel(1, :up, 5)
        Window.await(fn -> shown() == [1, 2, 3, 4, 5] end)
        assert_coherent()
        {:ok, context}
      end
    end
  end

  spex "Scrolling sideways", description: "Lines longer than the pane" do
    scenario "the view follows the cursor along a long line and back" do
      given_ "a line three times as wide as the window", context do
        {cols, _} = Window.window_cells()

        line =
          Enum.map_join(
            1..div(cols * 3, 10),
            "",
            &String.pad_leading(Integer.to_string(&1), 10, ".")
          )

        Window.start_with(%{"wide.txt" => line <> "\nshort\n"}, open: "wide.txt")
        {:ok, Map.merge(context, %{line: line, cols: cols})}
      end

      then_ "at the start, the row shows the start of the line", context do
        assert String.starts_with?(context.line, hd(Window.rows(1)))
        assert String.length(hd(Window.rows(1))) < String.length(context.line)
        {:ok, context}
      end

      and_ "$ scrolls sideways so the end of the line and the cursor are on screen", context do
        Window.keys("$")

        Window.await(fn ->
          String.ends_with?(context.line, hd(Window.rows(1))) and hd(Window.rows(1)) != ""
        end)

        caret = Window.cursor(1)
        assert caret.col >= 0 and caret.col < context.cols
        {:ok, context}
      end

      and_ "the short line below is scrolled out of sight along with it", context do
        assert Enum.at(Window.rows(1), 1) == ""
        {:ok, context}
      end

      and_ "0 scrolls back to the start", context do
        Window.keys("0")
        Window.await(fn -> String.starts_with?(context.line, hd(Window.rows(1))) end)
        assert Enum.at(Window.rows(1), 1) == "short"
        assert Window.cursor(1).col == 0
        {:ok, context}
      end
    end
  end
end
