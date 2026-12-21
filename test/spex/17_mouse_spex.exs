defmodule VimScenic.MouseSpex do
  @moduledoc """
  The mouse: a click puts the cursor under the pointer and gives that pane
  the keyboard.

  Clicks are aimed at character cells, computed from where the pane and its
  text were drawn, and what is checked afterwards is the document's cursor
  and the cell the caret is drawn in. A click that lands a cell off, or in
  the wrong pane, or that the editor acts on twice, fails here.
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

  @text "first line here\nsecond\n\nfourth line is longer than the rest\nfifth\n"

  spex "Clicking in the text", description: "The cursor goes to the cell clicked" do
    scenario "a click on a character puts the cursor on it" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      then_ "each click lands on the cell that was aimed at", context do
        for {row, col} <- [{0, 0}, {0, 6}, {3, 12}, {1, 3}, {4, 4}, {0, 14}] do
          Window.click_cell(1, row, col)
          Window.await_cursor(1, {row, col})
          assert Window.status(1) =~ "#{row + 1}:#{col + 1}"
        end

        {:ok, context}
      end

      and_ "the pane is in normal mode and nothing was changed", context do
        assert Window.mode(1) == "NORMAL"
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "a click past the end of a line lands on its last character" do
      given_ "a file with a short line", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "the click is far to the right of the word 'second'", context do
        Window.click_cell(1, 1, 30)
        {:ok, context}
      end

      then_ "the cursor is on the d", context do
        Window.await_cursor(1, {1, 5})
        {:ok, context}
      end

      and_ "a click on an empty line puts the cursor at its start", context do
        Window.click_cell(1, 2, 10)
        Window.await_cursor(1, {2, 0})
        {:ok, context}
      end
    end

    scenario "a click below the last line lands on the last line" do
      given_ "a file of five lines in a tall pane", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "the click is many rows below the text", context do
        Window.click_cell(1, 20, 2)
        {:ok, context}
      end

      then_ "the cursor is on the fifth line", context do
        Window.await_status(1, "5:")
        assert Window.cursor(1).row == 4
        {:ok, context}
      end
    end

    scenario "a click in a scrolled pane counts from what is shown" do
      given_ "a long file scrolled down", context do
        text = Enum.map_join(1..300, "\n", &"row #{&1} of the file")
        Window.start_with(%{"long.txt" => text}, open: "long.txt")
        Window.keys("150Gzt")
        Window.await_status(1, "150:1")
        {:ok, context}
      end

      when_ "the seventh row on screen is clicked", context do
        line = Enum.at(Window.lines_shown(1), 6)
        Window.click_cell(1, 6, 4)
        {:ok, Map.put(context, :line, line)}
      end

      then_ "the cursor is on the line that row shows", context do
        Window.await_status(1, "#{context.line}:5")
        Window.await_cursor(1, {6, 4})
        {:ok, context}
      end
    end

    scenario "a click on a line scrolled sideways counts the hidden columns" do
      given_ "a line wider than the window, scrolled to its end", context do
        {cols, _} = Window.window_cells()

        line =
          Enum.map_join(
            1..div(cols * 2, 10),
            "",
            &String.pad_leading(Integer.to_string(&1), 10, ".")
          )

        Window.start_with(%{"wide.txt" => line}, open: "wide.txt")
        Window.keys("$")

        Window.await(fn ->
          String.ends_with?(line, hd(Window.rows(1))) and hd(Window.rows(1)) != ""
        end)

        {:ok, Map.put(context, :line, line)}
      end

      when_ "the fifth cell on screen is clicked", context do
        shown = hd(Window.rows(1))
        hidden = String.length(context.line) - String.length(shown)
        Window.click_cell(1, 0, 4)
        {:ok, Map.put(context, :expected_col, hidden + 4)}
      end

      then_ "the cursor's column is the hidden part plus four", context do
        Window.await_status(1, "1:#{context.expected_col + 1}")
        {:ok, context}
      end
    end

    scenario "a click on text after a tab lands on the right character" do
      given_ "a line that starts with a tab", context do
        Window.start_with(%{"tabs.txt" => "\tindented with a tab\n"}, open: "tabs.txt")
        {:ok, context}
      end

      when_ "the cell showing the letter i is clicked", context do
        row = hd(Window.rows(1))
        col = row |> String.graphemes() |> Enum.find_index(&(&1 == "i"))
        Window.click_cell(1, 0, col)
        {:ok, Map.put(context, :col, col)}
      end

      then_ "the cursor is on the second character of the line, drawn where it was clicked",
            context do
        Window.await_status(1, "1:2")
        Window.await_cursor(1, {0, context.col})
        Window.keys("x")
        Window.await(fn -> String.trim(hd(Window.rows(1))) == "ndented with a tab" end)
        {:ok, context}
      end
    end

    scenario "a click in the line-number gutter lands at the start of that line" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys("$")
        {:ok, context}
      end

      when_ "the gutter is clicked beside the fourth line", context do
        {x, y, _, h} = Window.cell_rect(1, 3, 0)
        Window.click({Window.bounds(1).left + 4, y + h / 2})
        assert x > Window.bounds(1).left + 4
        {:ok, context}
      end

      then_ "the cursor is at the start of the fourth line", context do
        Window.await_status(1, "4:1")
        {:ok, context}
      end
    end
  end

  spex "Clicks and modes",
    description: "What a click does to an insert, a selection, a command line" do
    scenario "a click while inserting moves the caret and the typing goes on there" do
      given_ "text being typed at the end of the first line", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys("Atyped")
        Window.await_text(1, "first line heretyped")
        {:ok, context}
      end

      when_ "another line is clicked and more is typed", context do
        Window.click_cell(1, 3, 2)
        Window.await_cursor(1, {3, 2})
        Window.keys("MORE")
        {:ok, context}
      end

      then_ "the editor is still inserting, and the new text is where the click was", context do
        Window.await(fn ->
          Enum.at(Window.rows(1), 3) == "foMOREurth line is longer than the rest"
        end)

        assert Window.mode(1) == "INSERT"
        assert Window.cursor(1) == %{row: 3, col: 6, shape: :bar}
        assert hd(Window.rows(1)) == "first line heretyped"
        {:ok, context}
      end

      and_ "a click past the end of a line puts the caret after its last character", context do
        Window.click_cell(1, 1, 40)
        Window.await_cursor(1, {1, 6})
        Window.keys("!")
        Window.await(fn -> Enum.at(Window.rows(1), 1) == "second!" end)
        {:ok, context}
      end

      and_ "Escape ends the insert as usual", context do
        Window.keys("<Esc>")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        {:ok, context}
      end
    end

    scenario "a click ends a selection" do
      given_ "a selection", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.keys("vee")
        Window.await(fn -> Window.selection(1) != [] end)
        {:ok, context}
      end

      when_ "the text is clicked", context do
        Window.click_cell(1, 4, 1)
        {:ok, context}
      end

      then_ "nothing is selected and the cursor is where the click was", context do
        Window.await(fn -> Window.selection(1) == [] end)
        assert Window.mode(1) == "NORMAL"
        Window.await_cursor(1, {4, 1})
        {:ok, context}
      end
    end

    scenario "other buttons do nothing" do
      given_ "the cursor at a known place", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        Window.click_cell(1, 0, 3)
        Window.await_cursor(1, {0, 3})
        {:ok, context}
      end

      when_ "the right and middle buttons are clicked elsewhere", context do
        {x, y, w, h} = Window.cell_rect(1, 3, 8)

        for button <- [:btn_right, :btn_middle], state <- [1, 0] do
          Window.raw({:cursor_button, {button, state, [], {x + w / 2, y + h / 2}}})
        end

        {:ok, context}
      end

      then_ "the cursor has not moved", context do
        assert Window.cursor(1) == %{row: 0, col: 3, shape: :block}
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "releasing the button does not click again" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "the button goes down on one cell and comes up on another", context do
        {x1, y1, w, h} = Window.cell_rect(1, 1, 2)
        {x2, y2, _, _} = Window.cell_rect(1, 4, 0)
        Window.raw({:cursor_button, {:btn_left, 1, [], {x1 + w / 2, y1 + h / 2}}})
        Window.raw({:cursor_button, {:btn_left, 0, [], {x2 + w / 2, y2 + h / 2}}})
        {:ok, context}
      end

      then_ "the cursor is where the button went down", context do
        Window.await_cursor(1, {1, 2})
        {:ok, context}
      end
    end
  end

  spex "Clicks and panes", description: "A click chooses the pane the next keys go to" do
    scenario "clicking a pane gives it the keyboard" do
      given_ "two panes with different files, the second focused", context do
        Window.start_with(%{"a.txt" => "alpha one\nalpha two\n", "b.txt" => "beta one\nbeta two\n"},
          open: "a.txt"
        )

        Window.keys(":vs b.txt<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        [a, b] = Window.pane_ids()
        Window.await_text(b, "beta one")
        {:ok, Map.merge(context, %{a: a, b: b})}
      end

      when_ "the first pane is clicked and a key follows at once", context do
        Window.click_cell(context.a, 1, 6)
        Window.keys("x")
        {:ok, context}
      end

      then_ "the key acted in the clicked pane, at the clicked place", context do
        Window.await(fn -> Window.rows(context.a) == ["alpha one", "alpha wo"] end)
        assert Window.rows(context.b) == ["beta one", "beta two"]
        assert Window.focused_pane() == context.a
        {:ok, context}
      end

      and_ "clicking back and typing acts on the other", context do
        Window.click_cell(context.b, 0, 0)
        Window.keys("x")
        Window.await(fn -> Window.rows(context.b) == ["eta one", "beta two"] end)
        assert Window.rows(context.a) == ["alpha one", "alpha wo"]
        {:ok, context}
      end
    end

    scenario "clicking another pane while inserting ends the insert in the first" do
      given_ "two panes, typing in the second", context do
        Window.start_with(%{"a.txt" => "alpha\n", "b.txt" => "beta\n"}, open: "a.txt")
        Window.keys(":vs b.txt<CR>")
        [a, b] = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        Window.await_text(b, "beta")
        Window.keys("Ityped ")
        {:ok, Map.merge(context, %{a: a, b: b})}
      end

      when_ "the first pane is clicked and more is typed", context do
        Window.click_cell(context.a, 0, 0)
        Window.keys("x")
        {:ok, context}
      end

      then_ "the second pane kept what was typed and nothing more went into it", context do
        Window.await(fn -> Window.rows(context.a) == ["lpha"] end)
        assert Window.rows(context.b) == ["typed beta"]
        assert Window.mode(context.a) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "many clicks and keys in a row are each handled once, in order" do
      given_ "two panes", context do
        Window.start_with(%{"a.txt" => "alpha\n", "b.txt" => "beta\n"}, open: "a.txt")
        Window.keys(":vs b.txt<CR>")
        [a, b] = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        Window.await_text(b, "beta")
        {:ok, Map.merge(context, %{a: a, b: b})}
      end

      when_ "forty times: click one, type a letter there; click the other, type another", context do
        for _ <- 1..40 do
          Window.click_cell(context.a, 0, 0)
          Window.keys("iA<Esc>")
          Window.click_cell(context.b, 0, 0)
          Window.keys("iB<Esc>")
        end

        {:ok, context}
      end

      then_ "each pane has exactly its forty letters", context do
        Window.await(fn -> Window.rows(context.a) == [String.duplicate("A", 40) <> "alpha"] end)
        assert Window.rows(context.b) == [String.duplicate("B", 40) <> "beta"]
        {:ok, context}
      end
    end

    scenario "a click drops a command that was half typed" do
      given_ "a file, with d2 typed and nothing after it", context do
        Window.start_with(%{"a.txt" => "one two three\nfour five six\nseven eight nine\n"},
          open: "a.txt"
        )

        Window.keys("d2")
        {:ok, context}
      end

      when_ "another line is clicked, and then w is pressed", context do
        Window.click_cell(1, 2, 0)
        Window.await_status(1, "3:1")
        Window.keys("w")
        {:ok, context}
      end

      then_ "w is a motion on its own: nothing was deleted where the click landed", context do
        Window.await_status(1, "3:7")
        assert Window.rows(1) == ["one two three", "four five six", "seven eight nine"]
        refute Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ "a register named before the click is forgotten too", context do
        Window.keys(~s|"a|)
        Window.click_cell(1, 0, 0)
        Window.await_status(1, "1:1")
        Window.keys("x")
        Window.await_all_rows(1, ["ne two three", "four five six", "seven eight nine"])
        # the letter went to the unnamed register only
        Window.keys(~s|$"ap|)
        Window.await_message("Nothing in register a")
        {:ok, context}
      end
    end
  end
end
