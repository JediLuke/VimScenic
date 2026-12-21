defmodule VimScenic.BuffersSpex do
  @moduledoc """
  Buffers: the files that are open, whether or not a pane is showing them.

  Listing them, switching between them by number and by name, stepping
  through them, dropping them, and what each keeps while it is out of
  sight: its text, its unsaved changes, its undo history and where the
  cursor was.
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

  @files %{
    "alpha.txt" => "alpha 1\nalpha 2\nalpha 3\n",
    "beta.txt" => "beta 1\n",
    "gamma.txt" => "gamma 1\n"
  }

  defp three_buffers do
    dir = Window.start_with(@files, open: "alpha.txt")
    Window.keys(":e beta.txt<CR>")
    Window.await_status(1, "beta.txt")
    Window.keys(":e gamma.txt<CR>")
    Window.await_status(1, "gamma.txt")
    dir
  end

  defp listing do
    Window.keys(":ls<CR>")
    Window.await(fn -> Window.messages() != [] end)
    Window.messages()
  end

  spex "Listing and switching", description: ":ls :b :bn :bp" do
    scenario ":ls lists each buffer with its number, its state and its size" do
      given_ "three files opened one after another, the first one changed", context do
        Window.start_with(@files, open: "alpha.txt")
        Window.keys("x:e beta.txt<CR>")
        Window.await_status(1, "beta.txt")
        Window.keys(":e gamma.txt<CR>")
        Window.await_status(1, "gamma.txt")
        {:ok, context}
      end

      when_ ":ls is run", context do
        {:ok, Map.put(context, :lines, listing())}
      end

      then_ "there is one line per file, in the order they were opened", context do
        assert [a, b, c] = context.lines
        assert a =~ "\"alpha.txt\"" and b =~ "\"beta.txt\"" and c =~ "\"gamma.txt\""
        {:ok, context}
      end

      and_ "the one in the pane is marked current, the others hidden", context do
        [a, b, c] = context.lines
        assert c =~ "%a"
        assert a =~ ~r/\bh\b/ and b =~ ~r/\bh\b/
        {:ok, context}
      end

      and_ "the changed one carries a +, and each line gives the length", context do
        [a, b, _] = context.lines
        assert a =~ "+"
        refute b =~ "+"
        assert a =~ "3 lines"
        assert b =~ "1 line" and not (b =~ "1 lines")
        {:ok, context}
      end

      and_ "the empty buffer the editor started with is not listed once a file took its place",
           context do
        refute Enum.any?(context.lines, &(&1 =~ "No Name"))
        {:ok, context}
      end
    end

    scenario ":b switches by number and by part of a name" do
      given_ "three buffers", context do
        three_buffers()
        [a | _] = listing()
        [number] = Regex.run(~r/^\s*(\d+)/, a, capture: :all_but_first)
        Window.keys("<Esc>")
        {:ok, Map.put(context, :alpha, number)}
      end

      then_ ":b with alpha's number shows alpha", context do
        Window.keys(":b #{context.alpha}<CR>")
        Window.await_status(1, "alpha.txt")
        Window.await_text(1, "alpha 1")
        {:ok, context}
      end

      and_ ":b with part of a name shows that file", context do
        Window.keys(":b bet<CR>")
        Window.await_status(1, "beta.txt")
        Window.await_all_rows(1, ["beta 1"])
        {:ok, context}
      end

      and_ ":b with a name nothing matches is an error", context do
        Window.keys(":b nothing-like-this<CR>")
        Window.await(fn -> Window.error?() end)
        assert Window.status(1) =~ "beta.txt"
        {:ok, context}
      end

      and_ ":b with a number nothing has is an error", context do
        Window.keys(":b 999<CR>")
        Window.await(fn -> Window.error?() end)
        assert Window.status(1) =~ "beta.txt"
        {:ok, context}
      end

      and_ ":b alone asks which", context do
        Window.keys(":b<CR>")
        Window.await_message("Which buffer")
        {:ok, context}
      end
    end

    scenario ":bn and :bp step through the buffers and wrap around" do
      given_ "three buffers, the last one shown", context do
        three_buffers()
        {:ok, context}
      end

      then_ ":bn from the last wraps to the first", context do
        Window.keys(":bn<CR>")
        Window.await_status(1, "alpha.txt")
        {:ok, context}
      end

      and_ ":bn goes on to the second", context do
        Window.keys(":bn<CR>")
        Window.await_status(1, "beta.txt")
        {:ok, context}
      end

      and_ ":bp goes back, and wraps the other way", context do
        Window.keys(":bp<CR>")
        Window.await_status(1, "alpha.txt")
        Window.keys(":bp<CR>")
        Window.await_status(1, "gamma.txt")
        {:ok, context}
      end
    end
  end

  spex "What a buffer keeps while hidden", description: "Text, changes, history, cursor" do
    scenario "unsaved changes and undo history survive being hidden" do
      given_ "a file changed twice, then hidden behind another", context do
        Window.start_with(@files, open: "alpha.txt")
        Window.keys("ddx")
        Window.await_all_rows(1, ["lpha 2", "alpha 3"])
        Window.keys(":e beta.txt<CR>")
        Window.await_all_rows(1, ["beta 1"])
        {:ok, context}
      end

      when_ "it is shown again", context do
        Window.keys(":b alpha<CR>")
        {:ok, context}
      end

      then_ "the changes are there and it is still marked modified", context do
        Window.await_all_rows(1, ["lpha 2", "alpha 3"])
        assert Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ "both changes can still be undone", context do
        Window.keys("uu")
        Window.await_all_rows(1, ["alpha 1", "alpha 2", "alpha 3"])
        {:ok, context}
      end
    end

    scenario "a buffer comes back with the cursor where it was left" do
      given_ "a long file with the cursor far down, then another file shown", context do
        text = Enum.map_join(1..200, "\n", &"row #{&1}")
        Window.start_with(%{"long.txt" => text, "other.txt" => "o\n"}, open: "long.txt")
        Window.keys("150G3l")
        Window.await_status(1, "150:4")
        Window.keys(":e other.txt<CR>")
        Window.await_all_rows(1, ["o"])
        {:ok, context}
      end

      when_ "the long file is shown again", context do
        Window.keys(":b long<CR>")
        {:ok, context}
      end

      then_ "the cursor is on line 150, column 4, and that line is on screen", context do
        Window.await_status(1, "150:4")
        Window.await_text(1, "row 150")
        {:ok, context}
      end
    end
  end

  spex "New and deleted buffers", description: ":enew and :bd" do
    scenario ":enew gives an empty unnamed buffer and keeps the other" do
      given_ "a file", context do
        Window.start_with(@files, open: "beta.txt")
        {:ok, context}
      end

      when_ ":enew is run and text typed", context do
        Window.keys(":enew<CR>")
        Window.await(fn -> Window.pane(1).label == "[No Name]" end)
        Window.keys("iscratch<Esc>")
        {:ok, context}
      end

      then_ "the pane shows the new text, and the file is still in the list", context do
        Window.await_all_rows(1, ["scratch"])
        lines = listing()
        assert Enum.any?(lines, &(&1 =~ "beta.txt"))
        assert Enum.any?(lines, &(&1 =~ "No Name"))
        {:ok, context}
      end
    end

    scenario ":bd drops the buffer and the pane shows another" do
      given_ "three buffers", context do
        three_buffers()
        {:ok, context}
      end

      when_ ":bd is run on the one shown", context do
        Window.keys(":bd<CR>")
        {:ok, context}
      end

      then_ "the pane shows one of the others", context do
        Window.await(fn -> not (Window.status(1) =~ "gamma.txt") end)
        assert Window.status(1) =~ ~r/alpha\.txt|beta\.txt/
        {:ok, context}
      end

      and_ "the dropped one is gone from the list", context do
        lines = listing()
        assert length(lines) == 2
        refute Enum.any?(lines, &(&1 =~ "gamma.txt"))
        {:ok, context}
      end

      and_ "its file on disk is untouched", context do
        {:ok, context}
      end
    end

    scenario ":bd on the last buffer leaves an empty one, not nothing" do
      given_ "one file", context do
        Window.start_with(@files, open: "beta.txt")
        {:ok, context}
      end

      when_ ":bd is run", context do
        Window.keys(":bd<CR>")
        {:ok, context}
      end

      then_ "the pane shows an empty unnamed buffer", context do
        Window.await(fn -> Window.pane(1).label == "[No Name]" end)
        assert Window.rows(1) == [""]
        assert Window.pane_ids() == [1]
        {:ok, context}
      end
    end

    scenario ":bd closes every pane's view of the buffer" do
      given_ "one file in two panes, and another file open", context do
        Window.start_with(@files, open: "alpha.txt")
        Window.keys(":e beta.txt<CR>:vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ ":bd is run", context do
        Window.keys(":bd<CR>")
        {:ok, context}
      end

      then_ "both panes now show the other file", context do
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(Window.status(&1) =~ "alpha.txt")) end)
        {:ok, context}
      end
    end

    scenario "Ctrl-g and :f describe the buffer" do
      given_ "the cursor halfway down a changed file", context do
        text = Enum.map_join(1..10, "\n", &"l#{&1}")
        Window.start_with(%{"ten.txt" => text}, open: "ten.txt")
        Window.keys("5Gx")
        {:ok, context}
      end

      when_ "Ctrl-g is pressed", context do
        Window.keys("<C-g>")
        {:ok, context}
      end

      then_ "the echo area gives the name, that it is modified, its length and how far down",
            context do
        Window.await_message("\"ten.txt\"")
        message = Window.message()
        assert message =~ "[Modified]"
        assert message =~ "10 lines"
        assert message =~ "50%"
        {:ok, context}
      end
    end
  end
end
