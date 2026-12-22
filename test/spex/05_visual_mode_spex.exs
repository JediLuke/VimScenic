defmodule VimScenic.VisualModeSpex do
  @moduledoc """
  Selecting text.

  A selection is something you see, so these read it off the screen: which
  cells each row draws as selected, what the status line calls the mode, and
  where the caret is. Then the operators are applied to it.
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

  spex "Selecting by character", description: "v, what it draws, and how it ends" do
    scenario "v selects the character under the cursor and grows with motions" do
      given_ "a line with the cursor on its second word", context do
        Window.start_marked("one |two three")
        {:ok, context}
      end

      when_ "v is pressed", context do
        Window.keys("v")
        {:ok, context}
      end

      then_ "the mode is VISUAL and one cell is selected", context do
        Window.await(fn -> Window.mode(1) == "VISUAL" end)
        assert Window.selection(1) == [{0, {4, 4}}]
        {:ok, context}
      end

      and_ "e extends the selection to the end of the word", context do
        Window.keys("e")
        Window.await(fn -> Window.selection(1) == [{0, {4, 6}}] end)
        assert Window.cursor(1).col == 6
        {:ok, context}
      end

      and_ "the text itself is unchanged", context do
        assert Window.rows(1) == ["one two three"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "o moves the caret to the other end of the selection" do
      given_ "a selection of a word", context do
        Window.start_marked("one |two three")
        Window.keys("ve")
        Window.await(fn -> Window.selection(1) == [{0, {4, 6}}] end)
        {:ok, context}
      end

      when_ "o is pressed and the selection extended backwards", context do
        Window.keys("o")
        Window.await_cursor(1, {0, 4})
        Window.keys("b")
        {:ok, context}
      end

      then_ "it grew at its start and kept its end", context do
        Window.await(fn -> Window.selection(1) == [{0, {0, 6}}] end)
        {:ok, context}
      end
    end

    scenario "a selection across lines covers the end of each line it passes" do
      given_ "three lines", context do
        Window.start_marked("on|e\ntwo\nthree")
        {:ok, context}
      end

      when_ "v is pressed and the cursor moved two lines down", context do
        Window.keys("vjj")
        {:ok, context}
      end

      then_ "the first line is selected from the cursor past its end", context do
        Window.await(fn -> length(Window.selection(1)) == 3 end)
        [{0, first}, {1, middle}, {2, last}] = Window.selection(1)
        # "one" is 3 cells; the cell after it stands for the line break
        assert first == {2, 3}
        assert middle == {0, 3}
        assert last == {0, 2}
        {:ok, context}
      end
    end

    scenario "Escape ends the selection and v ends it too" do
      given_ "a selection", context do
        Window.start_marked("one |two three")
        Window.keys("vl")
        Window.await(fn -> Window.selection(1) != [] end)
        {:ok, context}
      end

      then_ "Escape leaves normal mode and nothing selected", context do
        Window.keys("<Esc>")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        assert Window.selection(1) == []
        {:ok, context}
      end

      and_ "pressing v twice does the same", context do
        Window.keys("vv")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        assert Window.selection(1) == []
        {:ok, context}
      end
    end
  end

  spex "Selecting by line", description: "V and switching between the two kinds" do
    scenario "V selects whole lines whatever the column" do
      given_ "the cursor in the middle of the second of three lines", context do
        Window.start_marked("first\nsec|ond line\nthird")
        {:ok, context}
      end

      when_ "V is pressed", context do
        Window.keys("V")
        {:ok, context}
      end

      then_ "the mode is V-LINE and the whole line is selected", context do
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        assert [{1, {0, last}}] = Window.selection(1)
        assert last >= String.length("second line") - 1
        {:ok, context}
      end

      and_ "j adds the next line", context do
        Window.keys("j")
        Window.await(fn -> Enum.map(Window.selection(1), &elem(&1, 0)) == [1, 2] end)
        {:ok, context}
      end

      and_ "d deletes both lines whole", context do
        Window.keys("d")
        # the cursor keeps its column, as in Neovim ('nostartofline')
        Window.await_marked("fir|st")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "v and V switch the kind of selection without losing it" do
      given_ "a linewise selection of two lines", context do
        Window.start_marked("|alpha\nbeta\ngamma")
        Window.keys("Vj")
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        {:ok, context}
      end

      when_ "v is pressed", context do
        Window.keys("v")
        {:ok, context}
      end

      then_ "it becomes a selection by character between the same two ends", context do
        Window.await(fn -> Window.mode(1) == "VISUAL" end)
        assert [{0, {0, _}}, {1, {0, 0}}] = Window.selection(1)
        {:ok, context}
      end

      and_ "V makes it linewise again", context do
        Window.keys("V")
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        assert Enum.map(Window.selection(1), &elem(&1, 0)) == [0, 1]
        {:ok, context}
      end
    end
  end

  spex "Operating on a selection", description: "Each operator applied to what is selected" do
    scenario "the operators" do
      given_ "selections made with v and V", context do
        {:ok, context}
      end

      then_ "d deletes the selected characters", context do
        Window.start_marked("one |two three")
        Window.keys("ved")
        Window.await_marked("one | three")
        {:ok, context}
      end

      and_ "x does the same", context do
        Window.start_marked("one |two three")
        Window.keys("vex")
        Window.await_marked("one | three")
        {:ok, context}
      end

      and_ "c deletes them and starts inserting", context do
        Window.start_marked("one |two three")
        Window.keys("vecTWO<Esc>")
        Window.await_marked("one TW|O three")
        {:ok, context}
      end

      and_ "y copies without changing the text, and p pastes the copy", context do
        Window.start_marked("one |two three")
        Window.keys("vey$p")
        Window.await_marked("one two threetw|o")
        {:ok, context}
      end

      and_ "U and u change case", context do
        Window.start_marked("one |two three")
        Window.keys("veU")
        Window.await_marked("one |TWO three")
        Window.keys("veu")
        Window.await_marked("one |two three")
        {:ok, context}
      end

      and_ "~ swaps case", context do
        Window.start_marked("|aBc def")
        Window.keys("ve~")
        Window.await_marked("|AbC def")
        {:ok, context}
      end

      and_ "> and < shift the selected lines", context do
        Window.start_marked("|one\ntwo\nthree")
        # the cursor stays in the column it was in, as in Neovim
        Window.keys("Vj>")
        Window.await_marked("|  one\n  two\nthree")
        Window.keys("Vj<lt>")
        Window.await_marked("|one\ntwo\nthree")
        {:ok, context}
      end

      and_ "J joins the selected lines", context do
        Window.start_marked("|one\ntwo\nthree")
        Window.keys("VjJ")
        Window.await(fn -> Window.rows(1) == ["one two", "three"] end)
        {:ok, context}
      end

      and_ "after an operator the selection is gone and the mode is normal", context do
        Window.start_marked("one |two three")
        Window.keys("vey")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        assert Window.selection(1) == []
        {:ok, context}
      end
    end

    scenario "text objects select what they name" do
      given_ "a line of code", context do
        {:ok, context}
      end

      then_ "iw selects the word under the cursor", context do
        Window.start_marked("call(arg_o|ne, \"two words\")")
        Window.keys("viw")
        Window.await(fn -> Window.selection(1) == [{0, {5, 11}}] end)
        {:ok, context}
      end

      and_ "i( selects inside the brackets and a( includes them", context do
        Window.start_marked("call(arg_o|ne, \"two words\")")
        Window.keys("vi(")
        Window.await(fn -> Window.selection(1) == [{0, {5, 24}}] end)
        Window.keys("<Esc>va(")
        Window.await(fn -> Window.selection(1) == [{0, {4, 25}}] end)
        {:ok, context}
      end

      and_ "i\" selects inside the quotes", context do
        Window.start_marked("call(arg_one, \"two w|ords\")")
        Window.keys("vi\"d")
        Window.await_marked("call(arg_one, \"|\")")
        {:ok, context}
      end

      and_ "ip selects the paragraph", context do
        Window.start_marked("a\n\nb|1\nb2\n\nc")
        Window.keys("vipd")
        Window.await(fn -> Window.rows(1) == ["a", "", "", "c"] end)
        {:ok, context}
      end
    end

    scenario "a selection is the range of the command line" do
      given_ "two of four lines selected", context do
        Window.start_marked("x1\n|x2\nx3\nx4")
        Window.keys("Vj")
        Window.await(fn -> Window.mode(1) == "V-LINE" end)
        {:ok, context}
      end

      when_ ": is pressed", context do
        Window.keys(":")
        {:ok, context}
      end

      then_ "the command line starts with the range of the selection", context do
        Window.await(fn -> Window.cmdline() == ":'<,'>" end)
        {:ok, context}
      end

      and_ "a substitute then touches only the selected lines", context do
        Window.keys("s/x/y/<CR>")
        Window.await(fn -> Window.rows(1) == ["x1", "y2", "y3", "x4"] end)
        assert Window.mode(1) == "NORMAL"
        assert Window.selection(1) == []
        {:ok, context}
      end
    end

    scenario "a selection belongs to its pane" do
      given_ "one buffer in two panes", context do
        Window.start_marked("|one two\nthree")
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ "text is selected in the focused pane", context do
        Window.keys("ve")
        focused = Window.focused_pane()
        Window.await(fn -> Window.selection(focused) != [] end)
        {:ok, Map.put(context, :focused, focused)}
      end

      then_ "the other pane draws no selection", context do
        [other] = Window.pane_ids() -- [context.focused]
        assert Window.selection(other) == []
        assert Window.rows(other) == Window.rows(context.focused)
        {:ok, context}
      end
    end
  end
end
