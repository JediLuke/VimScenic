defmodule VimScenic.CommandLineSpex do
  @moduledoc """
  The command line: `:` and what can be typed after it.

  Opening it, editing it, completing it, recalling what was typed before,
  leaving it, and what it says when it does not understand. Also here: keys
  Vim has that this editor does not, which must say so instead of being
  read as some other command.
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

  spex "Opening and leaving the command line", description: ": Enter Escape Backspace" do
    scenario ": opens the command line at the bottom" do
      given_ "a buffer", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ ": is pressed and a command typed", context do
        Window.keys(":echo")
        {:ok, context}
      end

      then_ "the command line shows a colon and what was typed", context do
        Window.await(fn -> Window.cmdline() == ":echo" end)
        {:ok, context}
      end

      and_ "the status line says COMMAND and the pane's caret is an outline", context do
        assert Window.mode(1) == "COMMAND"
        assert Window.cursor(1).shape == :outline
        assert Window.focused_pane() == nil
        {:ok, context}
      end

      and_ "the buffer is untouched", context do
        assert Window.rows(1) == ["text"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "Escape leaves without running anything" do
      given_ "a command typed but not run", context do
        Window.start_marked("|keep\nthis")
        Window.keys(":%s/keep/lose/")
        Window.await(fn -> Window.cmdline() == ":%s/keep/lose/" end)
        {:ok, context}
      end

      when_ "Escape is pressed", context do
        Window.keys("<Esc>")
        {:ok, context}
      end

      then_ "the command line is closed and the buffer unchanged", context do
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.rows(1) == ["keep", "this"]
        assert Window.mode(1) == "NORMAL"
        assert Window.focused_pane() == 1
        {:ok, context}
      end
    end

    scenario "Backspace deletes, and on an empty line it closes" do
      given_ "two characters typed", context do
        Window.start_marked("|text")
        Window.keys(":ab")
        {:ok, context}
      end

      then_ "one Backspace removes one character", context do
        Window.keys("<BS>")
        Window.await(fn -> Window.cmdline() == ":a" end)
        {:ok, context}
      end

      and_ "the next leaves an empty command line, still open", context do
        Window.keys("<BS>")
        Window.await(fn -> Window.cmdline() == ":" end)
        {:ok, context}
      end

      and_ "one more closes it", context do
        Window.keys("<BS>")
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "Enter on an empty command line does nothing" do
      given_ "an open, empty command line", context do
        Window.start_marked("|text")
        Window.keys(":")
        {:ok, context}
      end

      when_ "Enter is pressed", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "it closes with no message and no change", context do
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.messages() == []
        assert Window.rows(1) == ["text"]
        {:ok, context}
      end
    end
  end

  spex "Editing the command line", description: "Moving, deleting, completing, recalling" do
    scenario "the arrows move within the line and typing lands at the caret" do
      given_ "a typed command", context do
        Window.start_marked("|text")
        Window.keys(":abc")
        {:ok, context}
      end

      when_ "Left is pressed twice and a character typed", context do
        Window.keys("<Left><Left>X")
        {:ok, context}
      end

      then_ "it is inserted two from the end", context do
        Window.await(fn -> Window.cmdline() == ":aXbc" end)
        {:ok, context}
      end

      and_ "Ctrl-w deletes the word before the caret", context do
        Window.keys("<Esc>:one two<C-w>")
        Window.await(fn -> Window.cmdline() == ":one " end)
        {:ok, context}
      end

      and_ "Ctrl-u deletes back to the start", context do
        Window.keys("<C-u>")
        Window.await(fn -> Window.cmdline() == ":" end)
        {:ok, context}
      end
    end

    scenario "Tab completes a command name and a file name" do
      given_ "a project with a file", context do
        Window.start_with(%{"README.md" => "r\n", "lib/app.ex" => "x\n"})
        {:ok, context}
      end

      then_ "the start of a command becomes the command", context do
        Window.keys(":bu<Tab>")
        Window.await(fn -> Window.cmdline() == ":buffer" end)
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "the start of a file name becomes the file name", context do
        Window.keys(":e REA<Tab>")
        Window.await(fn -> Window.cmdline() == ":e README.md" end)
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "a directory completes with its slash, so the next Tab goes inside", context do
        Window.keys(":e li<Tab>")
        Window.await(fn -> Window.cmdline() == ":e lib/" end)
        Window.keys("a<Tab>")
        Window.await(fn -> Window.cmdline() == ":e lib/app.ex" end)
        Window.keys("<CR>")
        Window.await_status(1, "lib/app.ex")
        {:ok, context}
      end

      and_ "Tab with nothing to complete changes nothing", context do
        Window.keys(":e zzz<Tab>")
        Window.await(fn -> Window.cmdline() == ":e zzz" end)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "when several names fit, Tab completes what they share and lists them" do
      given_ "two files and two directories with similar names", context do
        Window.start_with(%{
          "README.md" => "r\n",
          "READY.md" => "r\n",
          "lib/a.ex" => "x\n",
          "libs/b.ex" => "x\n"
        })

        {:ok, context}
      end

      when_ "Tab is pressed after the start they share", context do
        Window.keys(":e RE<Tab>")
        {:ok, context}
      end

      then_ "the line grows to the last letter they have in common", context do
        Window.await(fn -> Window.cmdline() == ":e READ" end)
        {:ok, context}
      end

      and_ "a second Tab lists the candidates above the command line, which stays open", context do
        Window.keys("<Tab>")
        Window.await(fn -> Window.messages() == ["README.md  READY.md"] end)
        assert Window.cmdline() == ":e READ"
        refute Window.error?()
        {:ok, context}
      end

      and_ "typing the next letter and Tab finishes the name", context do
        Window.keys("M<Tab>")
        Window.await(fn -> Window.cmdline() == ":e README.md" end)
        assert Window.messages() == []
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "commands are listed the same way", context do
        Window.keys(":w<Tab>")
        Window.await(fn -> Window.messages() != [] end)
        assert hd(Window.messages()) =~ ~r/^wall\s+wq\s+wqall\s+write$/
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "Up and Down recall earlier commands" do
      given_ "two commands run", context do
        Window.start_marked("|text")
        Window.keys(":pwd<CR>")
        Window.keys(":ls<CR>")
        {:ok, context}
      end

      when_ "the command line is opened and Up pressed", context do
        Window.keys(":<Up>")
        {:ok, context}
      end

      then_ "the last command is back", context do
        Window.await(fn -> Window.cmdline() == ":ls" end)
        {:ok, context}
      end

      and_ "Up again recalls the one before, Down returns", context do
        Window.keys("<Up>")
        Window.await(fn -> Window.cmdline() == ":pwd" end)
        Window.keys("<Down>")
        Window.await(fn -> Window.cmdline() == ":ls" end)
        Window.keys("<Esc>")
        {:ok, context}
      end

      and_ "searches have a history of their own", context do
        Window.keys("/text<CR>")
        Window.keys("/<Up>")
        Window.await(fn -> Window.cmdline() == "/text" end)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end

  spex "What the command line understands",
    description: "Line numbers, names, errors and messages" do
    scenario "a number goes to that line" do
      given_ "a file of forty lines", context do
        text = Enum.map_join(1..40, "\n", &"line #{&1}")
        Window.start_with(%{"a.txt" => text}, open: "a.txt")
        {:ok, context}
      end

      then_ ":17 goes to line 17", context do
        Window.keys(":17<CR>")
        Window.await_status(1, "17:1")
        {:ok, context}
      end

      and_ ":$ goes to the last line", context do
        Window.keys(":$<CR>")
        Window.await_status(1, "40:1")
        {:ok, context}
      end

      and_ "a number past the end goes to the last line", context do
        Window.keys(":1<CR>:999<CR>")
        Window.await_status(1, "40:1")
        {:ok, context}
      end
    end

    scenario "a command can be given by its short or its full name" do
      given_ "a modified file", context do
        dir = Window.start_with(%{"a.txt" => "one\n"}, open: "a.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ ":write saves as :w does", context do
        Window.keys("x:write<CR>")
        Window.await(fn -> Project.read(context.dir, "a.txt") == "ne\n" end)
        Window.keys("x:w<CR>")
        Window.await(fn -> Project.read(context.dir, "a.txt") == "e\n" end)
        {:ok, context}
      end
    end

    scenario "something that is not a command" do
      given_ "a buffer", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ "a made-up command is run", context do
        Window.keys(":frobnicate now<CR>")
        {:ok, context}
      end

      then_ "the echo area says so, as an error, and nothing changes", context do
        Window.await_message("Not an editor command: frobnicate")
        assert Window.error?()
        assert Window.rows(1) == ["text"]
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "a message lasts until the next key" do
      given_ "a message in the echo area", context do
        Window.start_marked("|a\nb")
        Window.keys(":pwd<CR>")
        Window.await(fn -> Window.messages() != [] end)
        {:ok, context}
      end

      when_ "a key is pressed", context do
        Window.keys("j")
        {:ok, context}
      end

      then_ "the message is gone", context do
        Window.await(fn -> Window.messages() == [] end)
        {:ok, context}
      end
    end

    scenario "a message of several lines is shown whole, above the panes' last rows" do
      given_ "three buffers", context do
        Window.start_with(%{"a.txt" => "a\n", "b.txt" => "b\n", "c.txt" => "c\n"}, open: "a.txt")
        Window.keys(":e b.txt<CR>:e c.txt<CR>")
        Window.await_status(1, "c.txt")
        {:ok, context}
      end

      when_ ":ls is run", context do
        Window.keys(":ls<CR>")
        {:ok, context}
      end

      then_ "there is a line for each buffer", context do
        Window.await(fn -> length(Window.messages()) == 3 end)
        [a, b, c] = Window.messages()
        assert a =~ "\"a.txt\"" and b =~ "\"b.txt\"" and c =~ "\"c.txt\""
        assert c =~ "%a"
        assert a =~ "1 line" and not (a =~ "1 lines")
        {:ok, context}
      end
    end

    scenario "a command line wider than the window scrolls to keep the caret in sight" do
      given_ "a buffer", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ "a command of 400 characters is typed, ending in a word of its own", context do
        Window.keys(":" <> String.duplicate("long ", 79) <> "END")
        {:ok, context}
      end

      then_ "the editor holds all of it", context do
        Window.await(fn ->
          match?(
            %{value: value} when byte_size(value) == 398,
            VimScenic.Semantic.node(:command_line)
          )
        end)

        {:ok, context}
      end

      and_ "what is drawn is its end, where the caret is", context do
        Window.await(fn -> String.ends_with?(Window.cmdline_shown() || "", "long END") end)
        {cols, _} = Window.window_cells()
        assert String.length(Window.cmdline_shown()) <= cols
        {:ok, context}
      end

      and_ "Escape closes it and the buffer is as it was", context do
        Window.keys("<Esc>")
        Window.await(fn -> Window.cmdline() == nil end)
        assert Window.rows(1) == ["text"]
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end
  end

  spex "Keys Vim has and this editor does not",
    description: "They say so; they are not read as something else" do
    scenario "marks, macros, replace mode and block selection" do
      given_ "a buffer in normal mode", context do
        {:ok, context}
      end

      then_ "ma sets no mark, and is not read as the a that starts an insert", context do
        Window.start_marked("|text")
        Window.keys("ma")
        Window.await_message("Marks are not in this version")
        assert Window.mode(1) == "NORMAL"
        assert Window.rows(1) == ["text"]
        {:ok, context}
      end

      and_ "'a and `a jump nowhere, and d'a deletes nothing", context do
        Window.start_marked("|text\nmore")
        Window.keys("'a")
        Window.await_message("Marks are not in this version")
        Window.keys("`a")
        Window.await_message("Marks are not in this version")
        Window.keys("d'a")
        Window.await_message("Marks are not in this version")
        assert Window.mode(1) == "NORMAL"
        assert Window.rows(1) == ["text", "more"]
        {:ok, context}
      end

      and_ "qa starts no recording, and the q that would end one does nothing", context do
        Window.start_marked("|text")
        Window.keys("qa")
        Window.await_message("Macros are not in this version")
        Window.keys("x")
        Window.await_all_rows(1, ["ext"])
        Window.keys("q")
        Window.keys("x")
        Window.await_all_rows(1, ["xt"])
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ "@a runs nothing", context do
        Window.start_marked("|text")
        Window.keys("@a")
        Window.await_message("Macros are not in this version")
        assert Window.rows(1) == ["text"]
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ "R and Ctrl-v say what they are", context do
        Window.start_marked("|text")
        Window.keys("R")
        Window.await_message("Replace mode is not in this version")
        Window.keys("<C-v>")
        Window.await_message("Visual block mode is not in this version")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "a key that means nothing is ignored" do
      given_ "a buffer", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ "keys with no meaning in normal mode are pressed", context do
        Window.keys("<F5>")
        Window.keys("<C-k>")
        Window.keys("]x")
        {:ok, context}
      end

      then_ "nothing changed and the next command works", context do
        assert Window.rows(1) == ["text"]
        Window.keys("x")
        Window.await_all_rows(1, ["ext"])
        {:ok, context}
      end
    end

    scenario "any key of Vim's that is not built says so, and takes what it takes in Vim" do
      given_ "a buffer in normal mode", context do
        {:ok, context}
      end

      then_ "gq takes its motion: gqap is not the a that starts an insert", context do
        Window.start_marked("|text here")
        Window.keys("gqap")
        Window.await_message("gq is not in this version")
        assert Window.mode(1) == "NORMAL"
        assert Window.rows(1) == ["text here"]
        {:ok, context}
      end

      and_ "]f is not f waiting for a character", context do
        Window.start_marked("|text here")
        Window.keys("]f")
        Window.await_message("]f is not in this version")
        Window.keys("x")
        Window.await_all_rows(1, ["ext here"])
        {:ok, context}
      end

      and_ "grx replaces nothing, and its x deletes nothing", context do
        Window.start_marked("|text here")
        Window.keys("grx")
        Window.await_message("gr is not in this version")
        assert Window.rows(1) == ["text here"]
        {:ok, context}
      end

      and_ "in Insert mode Ctrl-V and the key after it type nothing", context do
        Window.start_marked("|text")
        Window.keys("i<C-v>x")
        Window.await_message("CTRL-V is not in this version")
        assert Window.mode(1) == "INSERT"
        assert Window.rows(1) == ["text"]
        {:ok, context}
      end

      and_ "a command of Vim's that is not built says so on the command line", context do
        Window.start_marked("|text")
        Window.keys(":normal dd<CR>")
        Window.await_message("E319: The command is not available in this version: normal dd")
        assert Window.rows(1) == ["text"]
        {:ok, context}
      end
    end

    scenario "the desktop's paste keys work on the command line" do
      given_ "a file name on the clipboard", context do
        Window.start_with(%{"notes.txt" => "the notes\n", "names.txt" => "notes.txt\nand more\n"},
          open: "names.txt"
        )

        # two lines go to the clipboard: the name, and one after it
        Window.keys(~s|"+yj|)
        {:ok, context}
      end

      when_ "Ctrl-Shift-V is pressed after :e", context do
        Window.keys(":e <C-S-v>")
        {:ok, context}
      end

      then_ "the first line of the clipboard is on the command line, and no more", context do
        Window.await(fn -> Window.cmdline() == ":e notes.txt" end)
        {:ok, context}
      end

      and_ "Enter opens that file", context do
        Window.keys("<CR>")
        Window.await_all_rows(1, ["the notes"])
        {:ok, context}
      end

      and_ "Shift-Insert does the same, in a search", context do
        Window.keys(":e names.txt<CR>")
        Window.await_status(1, "names.txt")
        Window.keys("gg/<S-Insert>")
        Window.await(fn -> Window.cmdline() == "/notes.txt" end)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end
end
