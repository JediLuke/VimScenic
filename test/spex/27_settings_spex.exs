defmodule VimScenic.SettingsSpex do
  @moduledoc """
  Options: `:set`.

  Each option is set and then seen to work, by typing the keys it governs
  and reading the result. Options hold for every buffer, including ones
  opened afterwards.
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

  spex "Setting options", description: "Each option and its effect" do
    scenario "shiftwidth is how far > and < move, and how wide Tab is" do
      given_ "a line", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      then_ "by default a shift is two columns", context do
        Window.keys(">>")
        Window.await_all_rows(1, ["  text"])
        {:ok, context}
      end

      and_ "after :set shiftwidth=4 it is four", context do
        Window.keys(":set shiftwidth=4<CR>>>")
        Window.await_all_rows(1, ["      text"])
        {:ok, context}
      end

      and_ "Tab in insert mode goes to the next multiple of four", context do
        Window.keys("0Dix<Tab>y<Esc>")
        Window.await_all_rows(1, ["x   y"])
        {:ok, context}
      end

      and_ ":set sw=8 is the short form", context do
        Window.keys("cct<Esc>:set sw=8<CR>>>")
        Window.await_all_rows(1, ["        t"])
        {:ok, context}
      end
    end

    scenario "expandtab decides whether Tab types spaces or a tab character" do
      given_ "an empty buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "by default Tab types spaces", context do
        Window.keys("i<Tab>x<Esc>")
        Window.await(fn -> Window.marked(1) == "  |x" end)
        {:ok, context}
      end

      and_ "after :set noexpandtab it types a tab character", context do
        Window.keys(":set noexpandtab<CR>0Di<Tab>x<Esc>")
        Window.await(fn -> Window.marked(1) == "\t|x" end)
        {:ok, context}
      end

      and_ ":set expandtab goes back to spaces", context do
        Window.keys(":set expandtab<CR>0Di<Tab>x<Esc>")
        Window.await(fn -> Window.marked(1) == "  |x" end)
        {:ok, context}
      end
    end

    scenario "tabstop is how wide a tab character is shown" do
      given_ "a file with a tab before a word", context do
        Window.start_with(%{"t.txt" => "\tword\n"}, open: "t.txt")
        {:ok, context}
      end

      then_ "by default the word starts in the fifth cell", context do
        Window.await_all_rows(1, ["    word"])
        {:ok, context}
      end

      and_ "after :set tabstop=8 it starts in the ninth", context do
        Window.keys(":set tabstop=8<CR>")
        Window.await_all_rows(1, ["        word"])
        {:ok, context}
      end

      and_ "the file's bytes have not changed", context do
        assert Window.marked(1) == "|\tword"
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "scrolloff is how many lines are kept visible around the cursor" do
      given_ "a long file", context do
        text = Enum.map_join(1..300, "\n", &"row #{&1}")
        Window.start_with(%{"long.txt" => text}, open: "long.txt")
        {:ok, Map.put(context, :height, length(Window.rows(1)))}
      end

      when_ "scrolloff is set to 8 and the cursor moved down past the screen", context do
        Window.keys(":set scrolloff=8<CR>")
        Window.keys("#{context.height + 10}j")
        {:ok, context}
      end

      then_ "eight lines are still shown below the cursor", context do
        Window.await(fn -> hd(Window.lines_shown(1)) > 1 end)
        assert Window.cursor(1).row == context.height - 9
        {:ok, context}
      end

      and_ "with scrolloff=0 the cursor can sit on the last row", context do
        Window.keys(":set scrolloff=0<CR>L")
        Window.await(fn -> Window.cursor(1).row == context.height - 1 end)
        {:ok, context}
      end
    end

    scenario "autoindent decides whether a new line keeps the indent" do
      given_ "an indented line", context do
        Window.start_marked("    inden|ted")
        {:ok, context}
      end

      then_ "by default o opens a line with the same indent", context do
        Window.keys("ox<Esc>")
        Window.await_all_rows(1, ["    indented", "    x"])
        {:ok, context}
      end

      and_ "after :set noautoindent the new line starts at the edge", context do
        Window.keys(":set noautoindent<CR>oy<Esc>")
        Window.await_all_rows(1, ["    indented", "    x", "y"])
        {:ok, context}
      end
    end
  end

  spex "Asking and listing", description: ":set alone, :set name?, mistakes" do
    scenario ":set alone lists the options that are not at their defaults" do
      given_ "a fresh editor, started with the values the spex are written against", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ ":set is run with nothing after it", context do
        Window.keys(":set<CR>")
        {:ok, context}
      end

      then_ "each is shown the way :set would take it back, under Vim's heading", context do
        Window.await(fn -> length(Window.messages()) >= 5 end)
        lines = Enum.map(Window.messages(), &String.trim/1)
        assert hd(lines) == "--- Options ---"
        assert "tabstop=4" in lines
        assert "shiftwidth=2" in lines
        assert "expandtab" in lines
        assert "scrolloff=2" in lines
        # 'autoindent' is on, which is its default: it is not listed
        refute "autoindent" in lines
        refute Window.error?()
        {:ok, context}
      end

      and_ "an option set back to its default leaves the list, and one changed joins it", context do
        Window.keys(":set tabstop=8 noexpandtab ignorecase<CR>:set<CR>")
        Window.await(fn -> Enum.any?(Window.messages(), &(String.trim(&1) == "ignorecase")) end)
        lines = Enum.map(Window.messages(), &String.trim/1)
        refute Enum.any?(lines, &(&1 =~ "tabstop"))
        refute Enum.any?(lines, &(&1 =~ "expandtab"))
        {:ok, context}
      end
    end

    scenario "with nothing configured the defaults are Neovim's" do
      given_ "an editor started with no option values given", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt", options: %{})
        {:ok, context}
      end

      then_ ":set alone has nothing to list", context do
        Window.keys(":set<CR>")
        Window.await_message("--- Options ---")
        assert Window.messages() == ["--- Options ---"]
        {:ok, context}
      end

      and_ "a shift is one tab, drawn eight columns wide", context do
        Window.keys(">>")
        # the buffer holds a tab; the window draws it out to the eighth column
        Window.await(fn -> VimScenic.API.text() == "\ta" end)
        Window.await_all_rows(1, ["        a"])
        {:ok, context}
      end
    end

    scenario ":set name? shows one option" do
      given_ "a fresh editor", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "a number option shows its value", context do
        Window.keys(":set shiftwidth?<CR>")
        Window.await_message("shiftwidth=2")
        {:ok, context}
      end

      and_ "a switch shows whether it is on", context do
        Window.keys(":set noexpandtab<CR>:set expandtab?<CR>")
        Window.await_message("noexpandtab")
        {:ok, context}
      end

      and_ "a number option named without a value shows it too", context do
        Window.keys(":set ts<CR>")
        Window.await_message("tabstop=4")
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "mistakes are errors and change nothing" do
      given_ "a fresh editor", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      then_ "an option that does not exist is named in the error", context do
        Window.keys(":set frobnicate=3<CR>")
        Window.await_message("Unknown option: frobnicate=3")
        assert Window.error?()
        {:ok, context}
      end

      and_ "a number option given a word says a number is needed", context do
        Window.keys(":set shiftwidth=wide<CR>")
        Window.await_message("Number required")
        assert Window.error?()
        {:ok, context}
      end

      and_ "the option still has its old value", context do
        Window.keys(">>")
        Window.await_all_rows(1, ["  text"])
        {:ok, context}
      end
    end
  end

  spex "Options and buffers", description: "A buffer's options are its own, as in Vim" do
    scenario "an option set in one buffer is that buffer's, and the one new buffers start from" do
      given_ "two files, one in each pane", context do
        Window.start_with(%{"a.txt" => "a\n", "b.txt" => "b\n"}, open: "a.txt")
        Window.keys(":vs b.txt<CR>")
        [a, b] = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        Window.await_all_rows(b, ["b"])
        {:ok, Map.merge(context, %{a: a, b: b})}
      end

      when_ "shiftwidth is set while the second has the keyboard", context do
        Window.keys(":set shiftwidth=5<CR>>>")
        Window.await_all_rows(context.b, ["     b"])
        {:ok, context}
      end

      then_ "the first file, which was open already, shifts by what it had", context do
        Window.keys("<C-w>h>>")
        Window.await_all_rows(context.a, ["  a"])
        {:ok, context}
      end

      and_ ":setlocal changes it there alone, and :setglobal for buffers still to come", context do
        Window.keys(":setlocal shiftwidth=1<CR>>>")
        Window.await_all_rows(context.a, ["   a"])
        Window.keys(":setglobal shiftwidth=4<CR>>>")
        Window.await_all_rows(context.a, ["    a"])
        Window.keys(":enew<CR>ix<Esc>>>")
        Window.await_all_rows(context.a, ["    x"])
        {:ok, context}
      end
    end

    scenario "an option set before a file is opened holds for it" do
      given_ "shiftwidth set in the empty buffer the editor starts with", context do
        Window.start_with(%{"later.txt" => "later\n"})
        Window.keys(":set shiftwidth=3<CR>")
        {:ok, context}
      end

      when_ "a file is opened and shifted", context do
        Window.keys(":e later.txt<CR>")
        Window.await_all_rows(1, ["later"])
        Window.keys(">>")
        {:ok, context}
      end

      then_ "it moves three columns", context do
        Window.await_all_rows(1, ["   later"])
        {:ok, context}
      end
    end

    scenario "a new editor starts with the defaults again" do
      given_ "an editor whose options were changed", context do
        Window.start_with(%{})
        Window.keys(":set shiftwidth=7 noexpandtab<CR>")
        {:ok, context}
      end

      when_ "a new one is started", context do
        Window.start_marked("|x")
        Window.keys(">>")
        {:ok, context}
      end

      then_ "a shift is two columns of spaces", context do
        # (the cursor stays in the column it was in, as in Neovim)
        Window.await(fn -> Window.marked(1) == "|  x" end)
        {:ok, context}
      end
    end
  end
end
