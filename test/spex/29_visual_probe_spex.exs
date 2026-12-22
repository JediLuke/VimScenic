defmodule VimScenic.VisualProbeSpex do
  @moduledoc """
  What is painted, where.

  Every other spex reads what a component told Scenic to draw. That cannot
  see a caret painted one cell off, indentation that slid to the left, a
  long line bleeding into the pane beside it, or a selection that is in the
  graph but the colour of the background. This one reads the screen: the
  window's pixels, fetched from the X server after the driver has painted.

  The checks are relative. A caret cell must differ from its neighbours; a
  selected cell must match the other selected cells and not the unselected
  ones. No colour of any theme is written here.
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

  defp cell(shot, pane \\ 1, row, col), do: Screen.cell(shot, pane, row, col)
  defp bg(shot, pane \\ 1, row, col), do: cell(shot, pane, row, col).background
  defp ink?(shot, pane \\ 1, row, col), do: cell(shot, pane, row, col).ink != nil

  # How many pixels of `colour` a rectangle holds.
  defp count(shot, rect, colour) do
    shot
    |> Screen.colors(rect)
    |> Enum.filter(fn {c, _} -> Screen.same?(c, colour) end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.sum()
  end

  spex "The caret", description: "A block, a bar, an outline; on the right cell" do
    scenario "in normal mode the caret is a filled cell, exactly where the cursor is" do
      given_ "the cursor on the fifth character of the second line", context do
        Window.start_marked("first line\nseco|nd line\nthird line")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 1, 4), bg(shot, 1, 3)) end)
        {:ok, Map.put(context, :shot, shot)}
      end

      then_ "that cell is filled with a colour its neighbours do not have", context do
        caret = bg(context.shot, 1, 4)
        refute Screen.same?(caret, bg(context.shot, 1, 3))
        refute Screen.same?(caret, bg(context.shot, 1, 5))
        {:ok, Map.put(context, :caret, caret)}
      end

      and_ "no other cell of the text is filled with it", context do
        for row <- 0..2, col <- 0..9, {row, col} != {1, 4} do
          refute Screen.same?(bg(context.shot, row, col), context.caret),
                 "cell #{row},#{col} looks like the caret"
        end

        {:ok, context}
      end

      and_ "the character under it is still drawn, in a colour that shows on the caret", context do
        %{ink: ink, background: background} = cell(context.shot, 1, 4)
        assert ink != nil
        assert Screen.distance(ink, background) > 80
        {:ok, context}
      end
    end

    scenario "the caret moves with the cursor and leaves nothing behind" do
      given_ "the caret at a known cell", context do
        Window.start_marked("|abcdef\nghijkl")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 0), bg(shot, 0, 3)) end)
        {:ok, Map.put(context, :caret, bg(shot, 0, 0))}
      end

      when_ "the cursor moves right three and down one", context do
        Window.keys("lllj")
        {:ok, context}
      end

      then_ "the caret is painted on the new cell and the old one is plain again", context do
        shot = Screen.await(fn shot -> Screen.same?(bg(shot, 1, 3), context.caret) end)
        refute Screen.same?(bg(shot, 0, 0), context.caret)
        refute Screen.same?(bg(shot, 0, 3), context.caret)
        {:ok, context}
      end
    end

    scenario "while inserting, the caret is a thin bar before the character" do
      given_ "insert mode with the caret before the third character", context do
        Window.start_marked("ab|cdef")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 2), bg(shot, 0, 4)) end)
        caret = bg(shot, 0, 2)
        Window.keys("i")
        {:ok, Map.put(context, :caret, caret)}
      end

      then_ "a strip a few pixels wide at the cell's left edge has the caret's colour", context do
        {x, y, w, h} = Window.cell_rect(1, 0, 2)

        shot =
          Screen.await(fn shot ->
            count(shot, {x, y, 3, h}, context.caret) > 0 and
              count(shot, {x + 4, y, w - 4, h}, context.caret) == 0
          end)

        strip = count(shot, {x, y, 3, h}, context.caret)
        # two pixels wide, the height of the row
        assert strip >= h and strip <= 3 * h
        {:ok, context}
      end

      and_ "the character it stands before is drawn in its own colour, not covered", context do
        shot = Screen.grab()
        assert ink?(shot, 0, 2)
        assert Screen.same?(cell(shot, 0, 2).ink, cell(shot, 0, 4).ink)
        {:ok, context}
      end
    end

    scenario "a pane without the keyboard shows its caret as an outline" do
      given_ "two panes on one buffer", context do
        Window.start_marked("ab|cdef\nsecond")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 2), bg(shot, 0, 4)) end)
        caret = bg(shot, 0, 2)
        Window.keys(":vs<CR>")

        [first, second] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        {:ok, Map.merge(context, %{caret: caret, first: first, second: second})}
      end

      then_ "the focused pane's caret cell is filled", context do
        shot =
          Screen.await(fn shot -> Screen.same?(bg(shot, context.second, 0, 2), context.caret) end)

        {:ok, Map.put(context, :shot, shot)}
      end

      and_ "the other pane's caret cell is not filled, but a line is drawn around it", context do
        refute Screen.same?(bg(context.shot, context.first, 0, 2), context.caret)
        {x, y, w, h} = Window.cell_rect(context.first, 0, 2)
        plain = bg(context.shot, context.first, 1, 20)

        # pixels that are neither background nor glyph: the outline. Its
        # one-pixel line falls between pixels, so it is the caret's colour
        # thinned out, and it runs round the cell: about its perimeter.
        outline =
          context.shot
          |> Screen.colors({x - 1, y - 1, w + 2, h + 2})
          |> Enum.filter(fn {colour, _} ->
            Screen.distance(colour, plain) > 40 and
              Screen.distance(colour, context.caret) < Screen.distance(plain, context.caret) * 0.7
          end)
          |> Enum.map(&elem(&1, 1))
          |> Enum.sum()

        assert outline > h, "no outline around the unfocused caret (#{outline} pixels)"
        assert outline < w * h * 0.8
        {:ok, context}
      end
    end
  end

  spex "Text is where its columns say", description: "Indentation, the gutter, tabs" do
    scenario "indented text starts at its column" do
      given_ "lines indented by 0, 2, 4 and 8 spaces", context do
        Window.start_with(%{"indent.txt" => "\nzero\n  two\n    four\n        eight\n"},
          open: "indent.txt"
        )

        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "each line's first glyph is painted in the cell after its spaces, and not before",
            context do
        for {row, indent} <- [{1, 0}, {2, 2}, {3, 4}, {4, 8}] do
          assert ink?(context.shot, row, indent), "row #{row}: nothing painted at column #{indent}"

          for col <- 0..(indent - 1)//1 do
            refute ink?(context.shot, row, col),
                   "row #{row}: something painted in the indent, at column #{col}"
          end
        end

        {:ok, context}
      end

      and_ "the glyph after the first is in the next cell", context do
        for {row, indent} <- [{1, 0}, {2, 2}, {3, 4}, {4, 8}] do
          assert ink?(context.shot, row, indent + 1)
        end

        {:ok, context}
      end
    end

    scenario "spaces inside a line keep the words apart by exactly their width" do
      given_ "words separated by one, three and five spaces", context do
        Window.start_with(%{"gaps.txt" => "\na b   c     d\n"}, open: "gaps.txt")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "glyphs are painted at columns 0, 2, 6 and 12 and nowhere between", context do
        painted = for col <- 0..14, ink?(context.shot, 1, col), do: col
        assert painted == [0, 2, 6, 12]
        {:ok, context}
      end
    end

    scenario "a tab moves the text to the next tab stop" do
      given_ "a line with a tab before a word, and one with a letter and a tab", context do
        Window.start_with(%{"tabs.txt" => "\n\tword\na\tword\n"}, open: "tabs.txt")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "both words start at column 4, and the tab's cells are blank", context do
        assert ink?(context.shot, 1, 4)
        for col <- 0..3, do: refute(ink?(context.shot, 1, col))
        assert ink?(context.shot, 2, 0)
        for col <- 1..3, do: refute(ink?(context.shot, 2, col))
        assert ink?(context.shot, 2, 4)
        {:ok, context}
      end
    end

    scenario "line numbers are in the gutter, right-aligned, and the text is clear of them" do
      given_ "a file of twelve lines", context do
        text = Enum.map_join(1..12, "\n", &"L#{&1}")
        Window.start_with(%{"twelve.txt" => text}, open: "twelve.txt")
        Window.keys("G")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "the cell before the text is blank on every row", context do
        for row <- 0..11,
            do: refute(ink?(context.shot, row, -1), "row #{row}: the gutter touches the text")

        {:ok, context}
      end

      and_ "a one-digit number is painted two cells before the text, a two-digit number three",
           context do
        # line 5: one digit, in the cell at -2
        assert ink?(context.shot, 4, -2)
        refute ink?(context.shot, 4, -3)
        # line 11: two digits, in the cells at -3 and -2
        assert ink?(context.shot, 10, -2)
        assert ink?(context.shot, 10, -3)
        refute ink?(context.shot, 10, -4)
        {:ok, context}
      end
    end
  end

  spex "Selections and matches", description: "They are painted, on the right cells" do
    scenario "selected cells are painted alike and unlike the rest" do
      given_ "a word selected in the middle of a line", context do
        Window.start_marked("one |two three\nsecond line")
        Window.keys("ve")
        Window.await(fn -> Window.selection(1) == [{0, {4, 6}}] end)
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 4), bg(shot, 0, 2)) end)
        {:ok, Map.put(context, :shot, shot)}
      end

      then_ "the cells of the word, other than the caret's, share one background", context do
        assert Screen.same?(bg(context.shot, 0, 4), bg(context.shot, 0, 5))
        {:ok, context}
      end

      and_ "cells before and after the word, and on the next line, are not painted that way",
           context do
        selected = bg(context.shot, 0, 4)

        for {row, col} <- [{0, 0}, {0, 2}, {0, 3}, {0, 7}, {0, 9}, {1, 4}, {1, 5}] do
          refute Screen.same?(bg(context.shot, row, col), selected),
                 "cell #{row},#{col} is painted as selected"
        end

        {:ok, context}
      end

      and_ "after Escape nothing is painted as selected", context do
        selected = bg(context.shot, 0, 4)
        Window.keys("<Esc>")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 4), selected) end)
        refute Screen.same?(bg(shot, 0, 5), selected)
        {:ok, context}
      end
    end

    scenario "search matches are painted on the cells that match" do
      given_ "a line with a word twice, and a search for it", context do
        Window.start_marked("|x cat y cat z\nno match here")
        Window.keys("/cat<CR>gg0")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 9), bg(shot, 0, 7)) end)
        {:ok, Map.put(context, :shot, shot)}
      end

      then_ "both occurrences have the match background", context do
        match = bg(context.shot, 0, 9)

        for col <- [2, 3, 4, 8, 9, 10],
            do: assert(Screen.same?(bg(context.shot, 0, col), match), "column #{col}")

        {:ok, context}
      end

      and_ "the letters between and the other line do not", context do
        match = bg(context.shot, 0, 9)

        for {row, col} <- [{0, 1}, {0, 5}, {0, 6}, {0, 7}, {0, 11}, {1, 3}, {1, 9}] do
          refute Screen.same?(bg(context.shot, row, col), match), "cell #{row},#{col}"
        end

        {:ok, context}
      end

      and_ ":noh takes the paint away", context do
        match = bg(context.shot, 0, 9)
        Window.keys(":noh<CR>")
        shot = Screen.await(fn shot -> not Screen.same?(bg(shot, 0, 9), match) end)
        refute Screen.same?(bg(shot, 0, 3), match)
        {:ok, context}
      end
    end
  end

  spex "Panes keep to themselves", description: "Nothing is painted outside its pane" do
    scenario "a long line does not run into the pane beside it" do
      given_ "a very long line in the left of two panes, the right showing a short file", context do
        long = String.duplicate("W", 400)

        Window.start_with(%{"long.txt" => "\n" <> long <> "\n", "short.txt" => "\n\n\n"},
          open: "long.txt"
        )

        Window.keys(":vs short.txt<CR>")

        [left, right] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        Window.await_status(right, "short.txt")
        {:ok, Map.merge(context, %{shot: Screen.settled(), left: left, right: right})}
      end

      then_ "the left pane's row is full of text up to its edge", context do
        {cell_w, _} = Window.cell_size()
        {x, _, _, _} = Window.cell_rect(context.left, 1, 0)

        last =
          trunc((Window.bounds(context.left).left + Window.bounds(context.left).width - x) / cell_w) -
            1

        assert ink?(context.shot, context.left, 1, last - 1)
        {:ok, context}
      end

      and_ "the right pane's row, at the same height, has no text at all", context do
        # (the line number is in the gutter, left of column 0)
        for col <- 0..30,
            do:
              refute(
                ink?(context.shot, context.right, 1, col),
                "text at column #{col} of the right pane"
              )

        {:ok, context}
      end
    end

    scenario "the status line is painted on the pane's last row and nowhere else" do
      given_ "a file shorter than the pane", context do
        Window.start_with(%{"a.txt" => "one\ntwo\n"}, open: "a.txt")
        {:ok, Map.put(context, :shot, Screen.settled())}
      end

      then_ "the last row has a different background from the rows of text", context do
        {_, cell_h} = Window.cell_size()
        last_row = round(Window.bounds(1).height / cell_h) - 1
        refute Screen.same?(bg(context.shot, last_row, 30), bg(context.shot, 5, 30))
        assert ink?(context.shot, last_row, 0) or ink?(context.shot, last_row, 1)
        {:ok, Map.put(context, :last_row, last_row)}
      end

      and_ "the row above it is ordinary", context do
        assert Screen.same?(bg(context.shot, context.last_row - 1, 30), bg(context.shot, 5, 30))
        {:ok, context}
      end
    end

    scenario "the focused pane's status line looks different from the others'" do
      given_ "two panes", context do
        Window.start_with(%{"a.txt" => "one\n"}, open: "a.txt")
        Window.keys(":vs<CR>")

        [first, second] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        Window.await(fn -> Window.focused_pane() == second end)
        {_, cell_h} = Window.cell_size()
        last_row = round(Window.bounds(first).height / cell_h) - 1
        {:ok, Map.merge(context, %{first: first, second: second, last_row: last_row})}
      end

      then_ "the two status lines are painted in different colours", context do
        shot =
          Screen.await(fn shot ->
            not Screen.same?(
              bg(shot, context.first, context.last_row, 40),
              bg(shot, context.second, context.last_row, 40)
            )
          end)

        {:ok, Map.put(context, :focused_colour, bg(shot, context.second, context.last_row, 40))}
      end

      and_ "when the focus moves, the colours swap", context do
        Window.keys("<C-w>h")

        Screen.await(fn shot ->
          Screen.same?(bg(shot, context.first, context.last_row, 40), context.focused_colour)
        end)

        {:ok, context}
      end
    end

    scenario "the tree's dock has its own background, and the editor's starts where the dock ends" do
      given_ "the tree beside a file", context do
        Window.start_with(%{"a.txt" => "one\n"}, open: "a.txt")
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        [editor] = Window.pane_ids() -- [tree]
        Window.keys("<C-w>l")
        {:ok, Map.merge(context, %{tree: tree, editor: editor})}
      end

      then_ "a blank cell in the dock is a different colour from a blank cell in the editor",
            context do
        shot = Screen.settled()
        # the two are close by design, so this asks only that they are not identical
        assert bg(shot, context.tree, 12, 5) != bg(shot, context.editor, 12, 5)
        {:ok, context}
      end
    end
  end

  spex "Differ tints", description: "Changed rows are painted as changed" do
    scenario "added, removed and changed rows each have a tint of their own, and fillers a fourth" do
      given_ "a modified file open in the differ", context do
        dir = Project.create(%{"f.txt" => "one\ntwo\nthree\nfour\nfive\nsix\n"})
        Project.git_init(dir)
        Project.write(dir, "f.txt", "one\nTWO\nthree\nadded\nfour\nsix\n")
        Window.start(dir)
        Window.keys(":Changes<CR>")

        list =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(list, "f.txt")
        Window.keys("G<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        [base, work] = Window.pane_ids() -- [list]
        Window.await_all_rows(work, ["one", "TWO", "three", "added", "four", "", "six"])
        Window.keys("gg")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "on the working side, the changed row and the added row differ from an unchanged row and from each other",
            context do
        shot =
          Screen.await(fn shot ->
            not Screen.same?(bg(shot, context.work, 3, 20), bg(shot, context.work, 2, 20))
          end)

        plain = bg(shot, context.work, 2, 20)
        changed = bg(shot, context.work, 1, 20)
        added = bg(shot, context.work, 3, 20)
        refute Screen.same?(changed, plain)
        refute Screen.same?(added, plain)
        refute Screen.same?(added, changed)
        {:ok, Map.merge(context, %{shot: shot, plain: plain, changed: changed, added: added})}
      end

      and_ "on the base side, the changed row has the same tint and the removed row one of its own",
           context do
        assert Screen.same?(bg(context.shot, context.base, 1, 20), context.changed)
        removed = bg(context.shot, context.base, 5, 20)
        refute Screen.same?(removed, bg(context.shot, context.base, 2, 20))
        refute Screen.same?(removed, context.added)
        {:ok, context}
      end

      and_ "the filler facing the added row is painted as neither text nor change", context do
        filler = bg(context.shot, context.base, 3, 20)
        refute Screen.same?(filler, context.added)
        refute Screen.same?(filler, context.changed)
        refute ink?(context.shot, context.base, 3, 0)
        {:ok, context}
      end

      and_ "the tint runs the width of the row, not just under the text", context do
        assert Screen.same?(bg(context.shot, context.work, 3, 40), context.added)
        {:ok, context}
      end
    end
  end
end
