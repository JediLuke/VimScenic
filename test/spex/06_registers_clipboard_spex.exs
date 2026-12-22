defmodule VimScenic.RegistersClipboardSpex do
  @moduledoc """
  Copying, pasting, and where the copies are kept.

  The unnamed register, the named ones, and the system clipboard. The
  clipboard in the test configuration is held in memory, so nothing here
  touches the clipboard of the machine the spex run on, and what one editor
  copied another can still paste.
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

  spex "Yank and paste", description: "The unnamed register" do
    scenario "characters are pasted into the line, lines onto their own line" do
      given_ "text to copy from", context do
        {:ok, context}
      end

      then_ "a yanked word is pasted after the cursor by p", context do
        Window.start_marked("|one two")
        Window.keys("yw$p")
        Window.await_marked("one twoone| ")
        {:ok, context}
      end

      and_ "and before the cursor by P", context do
        Window.start_marked("|one two")
        Window.keys("ywwP")
        Window.await_marked("one one| two")
        {:ok, context}
      end

      and_ "a yanked line is pasted below by p, whatever the column", context do
        Window.start_marked("on|e\ntwo")
        Window.keys("yyp")
        Window.await_marked("one\n|one\ntwo")
        {:ok, context}
      end

      and_ "and above by P", context do
        Window.start_marked("one\nt|wo")
        Window.keys("yyP")
        Window.await_marked("one\n|two\ntwo")
        {:ok, context}
      end

      and_ "a count pastes that many copies", context do
        Window.start_marked("|ab")
        Window.keys("yl3p")
        Window.await_marked("aaa|ab")
        {:ok, context}
      end

      and_ "a line pasted at the end of the file goes after the last line", context do
        Window.start_marked("|first\nlast")
        Window.keys("yyGp")
        Window.await_marked("first\nlast\n|first")
        {:ok, context}
      end
    end

    scenario "yanking says how much when it is more than a couple of lines" do
      given_ "five lines", context do
        Window.start_marked("|1\n2\n3\n4\n5")
        {:ok, context}
      end

      when_ "four lines are yanked", context do
        Window.keys("4yy")
        {:ok, context}
      end

      then_ "the echo area says so, and the text is unchanged", context do
        Window.await_message("4 lines yanked")
        assert Window.rows(1) == ~w(1 2 3 4 5)
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "what was deleted can be pasted" do
      given_ "two words", context do
        Window.start_marked("|one two")
        {:ok, context}
      end

      when_ "the first is deleted and pasted at the end", context do
        Window.keys("dw$p")
        {:ok, context}
      end

      then_ "the words have changed places", context do
        Window.await_marked("twoone| ")
        {:ok, context}
      end
    end

    scenario "pasting from an empty register is an error, not a change" do
      given_ "a fresh editor with text", context do
        Window.start_marked("|text")
        {:ok, context}
      end

      when_ "p is pressed before anything was yanked", context do
        Window.keys("p")
        {:ok, context}
      end

      then_ "the echo area says the register is empty", context do
        Window.await_message("Nothing in register")
        assert Window.error?()
        assert Window.rows(1) == ["text"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "registers are shared by every buffer and pane" do
      given_ "two files side by side", context do
        Window.start_with(%{"a.txt" => "from a\n", "b.txt" => "in b\n"}, open: "a.txt")
        Window.keys("yy:vs b.txt<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end

      when_ "a line yanked in one is pasted in the other", context do
        Window.keys("p")
        {:ok, context}
      end

      then_ "the second file holds the line from the first", context do
        pane = Window.focused_pane()
        Window.await(fn -> Window.rows(pane) == ["in b", "from a"] end)
        {:ok, context}
      end
    end
  end

  spex "Named registers", description: "\"a to \"z, appending, and :reg" do
    scenario "a named register keeps its text while the unnamed one changes" do
      given_ "three words", context do
        Window.start_marked("|one two three")
        {:ok, context}
      end

      when_ "the first is yanked into a, and the second deleted normally", context do
        Window.keys("\"ayw")
        Window.keys("wdw")
        {:ok, context}
      end

      then_ "\"ap still pastes the first word", context do
        Window.keys("$\"ap")
        Window.await_marked("one threeone| ")
        {:ok, context}
      end

      and_ "plain p pastes the deleted word", context do
        Window.keys("p")
        Window.await_marked("one threeone two| ")
        {:ok, context}
      end
    end

    scenario "a capital letter appends to the register" do
      given_ "three words", context do
        Window.start_marked("|one two three")
        {:ok, context}
      end

      when_ "the first goes into a and the second is appended with A", context do
        Window.keys("\"ayw")
        Window.keys("w\"Ayw")
        {:ok, context}
      end

      then_ "\"ap pastes both", context do
        Window.keys("$\"ap")
        Window.await_marked("one two threeone two| ")
        {:ok, context}
      end
    end

    scenario ":reg lists what the registers hold" do
      given_ "a word in a named register and a line in the unnamed one", context do
        Window.start_marked("|alpha beta\nsecond line")
        Window.keys("\"qyiwjyy")
        {:ok, context}
      end

      when_ ":reg is run", context do
        Window.keys(":reg<CR>")
        {:ok, context}
      end

      then_ "each register is on a line of its own with its kind", context do
        Window.await(fn -> length(Window.messages()) >= 3 end)
        lines = Window.messages()
        assert hd(lines) == "Type Name Content"
        # as Vim prints them: the kind, the name, the text with ^J for the
        # line break of a whole line
        assert Enum.any?(lines, &(&1 =~ ~r/^\s*c  "q   alpha$/))
        assert Enum.any?(lines, &(&1 =~ ~r/^\s*l  ""   second line\^J$/))
        {:ok, context}
      end
    end

    scenario "Ctrl-r pastes a register while inserting and on the command line" do
      given_ "a yanked word", context do
        Window.start_marked("|word rest")
        Window.keys("\"zyiw")
        {:ok, context}
      end

      when_ "Ctrl-r z is pressed in insert mode", context do
        Window.keys("A <C-r>z<Esc>")
        {:ok, context}
      end

      then_ "the word is inserted at the caret", context do
        Window.await_marked("word rest wor|d")
        {:ok, context}
      end

      and_ "on the command line it is typed into the line", context do
        Window.keys(":echo <C-r>z")
        Window.await(fn -> Window.cmdline() == ":echo word" end)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end

  spex "The registers Vim fills by rule", description: "\"0, \"1 to \"9, \"-, \". and \"=" do
    scenario "a yank stays in \"0 while deletes go by" do
      given_ "a yanked word, and then a line deleted", context do
        Window.start_marked("|keep this\nsecond\nthird")
        Window.keys("yiwjdd")
        Window.await_marked("keep this\n|third")
        {:ok, context}
      end

      then_ "p puts the deleted line, and \"0p still the yanked word", context do
        Window.keys("\"0P")
        Window.await_marked("keep this\nkee|pthird")
        {:ok, context}
      end
    end

    scenario "deleted lines move down the numbered registers, and . walks back through them" do
      given_ "three lines deleted one after another", context do
        Window.start_marked("|first\nsecond\nthird\nlast")
        Window.keys("dddddd")
        Window.await_marked("|last")
        {:ok, context}
      end

      when_ "\"1p is typed, and then . twice", context do
        Window.keys("\"1p..")
        {:ok, context}
      end

      then_ "the lines come back newest first: \"1, then \"2, then \"3", context do
        Window.await_marked("last\nthird\nsecond\n|first")
        {:ok, context}
      end
    end

    scenario "what is deleted within a line is in \"-, and leaves the numbered ones alone" do
      given_ "a line deleted and then a word", context do
        Window.start_marked("|whole line\nsome words here")
        Window.keys("dddw")
        Window.await_marked("|words here")
        {:ok, context}
      end

      then_ "\"-p puts the word and \"1p the line", context do
        Window.keys("\"-P")
        Window.await_marked("some| words here")
        Window.keys("\"1p")
        Window.await_marked("some words here\n|whole line")
        {:ok, context}
      end
    end

    scenario "\"= puts what an Elixir expression comes to" do
      given_ "a line of text", context do
        Window.start_marked("|total: ")
        {:ok, context}
      end

      when_ "\"= is typed, an expression, Enter and then p", context do
        Window.keys("$\"=")
        Window.await(fn -> Window.cmdline() == "=" end)
        Window.keys("6 * 7<CR>p")
        {:ok, context}
      end

      then_ "its value is put", context do
        Window.await_marked("total: 4|2")
        {:ok, context}
      end
    end

    scenario "\". is the text last typed, and \".p types it again" do
      given_ "a word typed at the end of a line", context do
        Window.start_marked("|one\ntwo")
        Window.keys("A again<Esc>")
        Window.await_marked("one agai|n\ntwo")
        {:ok, context}
      end

      when_ "\".p is typed on the next line", context do
        Window.keys("j$\".p")
        {:ok, context}
      end

      then_ "the same text is there too", context do
        Window.await_marked("one again\ntwo agai|n")
        {:ok, context}
      end
    end
  end

  spex "The system clipboard", description: "The + register and paste keys" do
    scenario "\"+y copies to the clipboard and \"+p pastes from it" do
      given_ "a word copied to the clipboard", context do
        Window.start_marked("|shared text")
        Window.keys("\"+yiw")
        {:ok, context}
      end

      when_ "a new editor is started and \"+p pressed", context do
        Window.start_marked("|x")
        Window.keys("\"+p")
        {:ok, context}
      end

      then_ "the word from the first editor is pasted: it left by the clipboard", context do
        Window.await_marked("xshare|d")
        {:ok, context}
      end
    end

    scenario "the paste keys insert the clipboard while typing" do
      given_ "text on the clipboard", context do
        Window.start_marked("|CLIP")
        Window.keys("\"+yiw")
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "Ctrl-Shift-V is pressed in insert mode", context do
        Window.keys("ia <C-S-v>")
        {:ok, context}
      end

      then_ "the clipboard's text is inserted", context do
        Window.await_all_rows(1, ["a CLIP"])
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      and_ "Shift-Insert does the same", context do
        Window.keys(" <S-Insert>")
        Window.await_all_rows(1, ["a CLIP CLIP"])
        {:ok, context}
      end
    end

    scenario "a plain yank stays off the clipboard unless asked" do
      given_ "known text on the clipboard", context do
        Window.start_marked("|ONCLIP other")
        Window.keys("\"+yiw")
        {:ok, context}
      end

      when_ "another word is yanked without naming a register", context do
        Window.keys("wyiw")
        {:ok, context}
      end

      then_ "the clipboard still holds the first", context do
        Window.keys("$\"+p")
        Window.await_marked("ONCLIP otherONCLI|P")
        {:ok, context}
      end
    end

    scenario "with clipboard=unnamedplus every yank goes to the clipboard" do
      given_ "the option set", context do
        Window.start_marked("|everywhere now")
        Window.keys(":set clipboard=unnamedplus<CR>")
        {:ok, context}
      end

      when_ "a word is yanked plainly, and a new editor started", context do
        Window.keys("yiw")
        Window.start_marked("|x")
        {:ok, context}
      end

      then_ "\"+p in the new editor pastes that word", context do
        Window.keys("\"+p")
        Window.await_marked("xeverywher|e")
        {:ok, context}
      end
    end
  end
end
