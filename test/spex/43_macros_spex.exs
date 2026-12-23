defmodule VimScenic.MacrosSpex do
  @moduledoc """
  Recording keys and playing them back.

  `q` and a letter begins recording the keys that are typed into that
  register, and `q` ends it; `@` and the letter types them again, `@@`
  once more, and a count as many times as it says. A run that hits a
  command it cannot do stops there. All that a run changed is one undo
  step.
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

  @text "|one\ntwo\nthree\nfour"

  spex "Recording and playing back", description: "q, @ and @@" do
    scenario "keys recorded on one line are played back on the next" do
      given_ "an exclamation mark added to the first line while recording into a", context do
        Window.start_marked(@text)
        Window.keys("qaA!<Esc>jq")
        Window.await_marked("one!\ntw|o\nthree\nfour")
        {:ok, context}
      end

      when_ "@a is typed", context do
        Window.keys("@a")
        {:ok, context}
      end

      then_ "the second line has its mark too, and the cursor is a line further down", context do
        Window.await_marked("one!\ntwo!\nthr|ee\nfour")
        {:ok, context}
      end

      and_ "@@ does it once more", context do
        Window.keys("@@")
        Window.await_marked("one!\ntwo!\nthree!\nfou|r")
        {:ok, context}
      end
    end

    scenario "the status line says which register is being recorded into" do
      given_ "a text", context do
        Window.start_marked(@text)
        refute Window.status(1) =~ "recording"
        {:ok, context}
      end

      when_ "qa is typed", context do
        Window.keys("qa")
        {:ok, context}
      end

      then_ "the status line says so until q ends the recording", context do
        Window.await(fn -> Window.status(1) =~ "recording @a" end)
        Window.keys("xq")
        Window.await(fn -> not (Window.status(1) =~ "recording") end)
        {:ok, context}
      end
    end

    scenario "what was recorded is the register's text, and can be put" do
      given_ "a recording of a deleted character and a step down", context do
        Window.start_marked(@text)
        Window.keys("qaxjq")
        Window.await_marked("ne\n|two\nthree\nfour")
        {:ok, context}
      end

      when_ "the register is put", context do
        Window.keys("\"ap")
        {:ok, context}
      end

      then_ "the keys are there as text", context do
        Window.await_marked("ne\ntx|jwo\nthree\nfour")
        {:ok, context}
      end
    end
  end

  spex "Playing back many times", description: "a count, a failure, and undo" do
    scenario "a count plays the register that many times, and stops where a command fails" do
      given_ "a recording that deletes a character and goes down a line", context do
        Window.start_marked(@text)
        Window.keys("qaxjq")
        {:ok, context}
      end

      when_ "it is played back nine times with three lines left", context do
        Window.keys("9@a")
        {:ok, context}
      end

      then_ "each of those lines lost a character, and it stopped on the last", context do
        Window.await_marked("ne\nwo\nhree\n|our")
        {:ok, context}
      end

      and_ "the keys typed after it are still read", context do
        Window.keys("x")
        Window.await_marked("ne\nwo\nhree\n|ur")
        {:ok, context}
      end
    end

    scenario "one u takes back everything a playback did" do
      given_ "a recording played back three times", context do
        Window.start_marked("|abcdef")
        Window.keys("qaxq")
        Window.keys("3@a")
        Window.await_marked("|ef")
        {:ok, context}
      end

      when_ "u is typed once", context do
        Window.keys("u")
        {:ok, context}
      end

      then_ "all three are undone, and not the recording itself", context do
        Window.await_marked("|bcdef")
        {:ok, context}
      end

      and_ "Ctrl-R makes them again", context do
        Window.keys("<C-r>")
        Window.await_marked("|ef")
        {:ok, context}
      end
    end

    scenario "Ctrl-C stops a register that runs itself without end" do
      given_ "a register that goes a word forward, a word back, and runs itself", context do
        Window.start_marked("|one two three\nfour")
        # (emptied first, so that running it while it is recorded does nothing)
        Window.keys("qaqqawb@aq")
        {:ok, context}
      end

      when_ "it is run, and then Ctrl-C is pressed", context do
        Window.keys("@a<C-c>")
        {:ok, context}
      end

      then_ "the editor is back: the next keys are read", context do
        Window.keys("0D")
        Window.await_marked("|\nfour")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end

    scenario "a register that was never filled runs nothing" do
      given_ "a text", context do
        Window.start_marked(@text)
        {:ok, context}
      end

      when_ "@z is typed, and then @@ with nothing run before", context do
        Window.keys("@z")
        Window.keys("j")
        Window.await_marked("one\n|two\nthree\nfour")
        {:ok, context}
      end

      then_ "nothing changed", context do
        assert Window.rows(1) == ["one", "two", "three", "four"]
        {:ok, context}
      end
    end
  end

  spex "Command lines again", description: "@: and :@" do
    scenario "@: runs the last command line again" do
      given_ "a substitution made on the first line", context do
        Window.start_marked("|one one\ntwo one\nthree")
        Window.keys(":s/one/1/<CR>")
        Window.await_marked("|1 one\ntwo one\nthree")
        {:ok, context}
      end

      when_ "@: is typed on the second line", context do
        Window.keys("j@:")
        {:ok, context}
      end

      then_ "the same substitution is made there", context do
        Window.await_marked("1 one\n|two 1\nthree")
        {:ok, context}
      end
    end

    scenario ":@ runs the lines of a register as commands" do
      given_ "a line that is a command, yanked", context do
        Window.start_marked("|s/two/2/\none two")
        Window.keys("yyj")
        {:ok, context}
      end

      when_ ":@\" is run on the second line", context do
        Window.keys(":@\"<CR>")
        {:ok, context}
      end

      then_ "the command was run there", context do
        Window.await_marked("s/two/2/\n|one 2")
        {:ok, context}
      end
    end
  end
end
