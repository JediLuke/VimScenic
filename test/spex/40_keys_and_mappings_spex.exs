defmodule VimScenic.KeysAndMappingsSpex do
  @moduledoc """
  Keys on their way to a command, typed on the real keyboard path: a
  mapping and the wait for the rest of it, keys a keyboard tells apart that
  a terminal cannot, an Alt chord nothing is mapped to, mappings that go
  round, and Ctrl-C stopping what would never end.

  What is checked is what the window shows. The rules themselves are held to
  Neovim in `test/oracle/mappings_test.exs`.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 120_000

  @files %{"words.txt" => "one two three\nfour five six\n"}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  # run an expression and wait until the editor has answered it
  defp eval(expression) do
    Window.keys(":eval " <> String.replace(expression, "<", "<lt>") <> "<CR>")
    Window.await(fn -> Window.messages() != [] end)
  end

  spex "Mappings",
    description: "keys that stand for other keys, and the wait for the rest of one" do
    scenario "keys that begin a mapping are held back, and typed after all when the rest does not come" do
      given_ "jk mapped to Escape in Insert mode, and a short 'timeoutlen'", context do
        Window.start_with(@files, open: "words.txt")
        eval(~s[map(:insert, "jk", {:keys, "<Esc>"})])
        Window.keys(":set timeoutlen=200<CR>")
        {:ok, context}
      end

      when_ "i and then j are typed", context do
        Window.keys("ij")
        {:ok, context}
      end

      then_ "the j is typed once the wait is over, not before", context do
        Window.await_marked(1, "j|one two three\nfour five six")
        assert Window.mode(1) == "INSERT"
        {:ok, context}
      end

      when_ "j and k are typed one after the other", context do
        Window.keys("jk")
        {:ok, context}
      end

      then_ "they are the mapping: Insert mode is left and neither was typed", context do
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        Window.await_marked(1, "|jone two three\nfour five six")
        {:ok, context}
      end
    end

    scenario "a mapping takes the count typed before it, and its keys are not mapped again" do
      given_ "Q mapped to x, and x mapped to dd", context do
        Window.start_with(@files, open: "words.txt")
        eval(~s[map(:normal, "x", {:keys, "dd"})])
        eval(~s[map(:normal, "Q", {:keys, "x"})])
        {:ok, context}
      end

      when_ "3Q is typed", context do
        Window.keys("3Q")
        {:ok, context}
      end

      then_ "three characters go, not three lines", context do
        Window.await_marked(1, "| two three\nfour five six")
        {:ok, context}
      end
    end

    scenario "mappings that stand for each other are stopped, and the editor says so" do
      given_ "y mapped to z and z to y, each to be mapped again", context do
        Window.start_with(@files, open: "words.txt")
        eval(~s[map(:normal, "y", {:keys, "z"}, remap: true)])
        eval(~s[map(:normal, "z", {:keys, "y"}, remap: true)])
        {:ok, context}
      end

      when_ "y is typed", context do
        Window.keys("y")
        {:ok, context}
      end

      then_ "the message is Vim's, and the text is as it was", context do
        Window.await_message("E223: Recursive mapping")
        assert Window.marked(1) == "|one two three\nfour five six"
        {:ok, context}
      end
    end
  end

  spex "Keys", description: "what the keyboard sends, and what it is taken for" do
    scenario "Tab and Ctrl-I can be mapped apart, and without a mapping Ctrl-I is Tab" do
      given_ "Ctrl-I mapped to x and Tab to dd", context do
        Window.start_with(@files, open: "words.txt")
        eval(~s[map(:normal, "<C-i>", {:keys, "x"})])
        eval(~s[map(:normal, "<Tab>", {:keys, "dd"})])
        {:ok, context}
      end

      when_ "Ctrl-I is pressed", context do
        Window.keys("<C-i>")
        {:ok, context}
      end

      then_ "a character goes", context do
        Window.await_marked(1, "|ne two three\nfour five six")
        {:ok, context}
      end

      when_ "Tab is pressed", context do
        Window.keys("<Tab>")
        {:ok, context}
      end

      then_ "a line goes", context do
        Window.await_marked(1, "|four five six")
        {:ok, context}
      end
    end

    scenario "an Alt chord nothing is mapped to is Escape and then the key" do
      given_ "Insert mode on the first line", context do
        Window.start_with(@files, open: "words.txt")
        Window.keys("i")
        Window.await(fn -> Window.mode(1) == "INSERT" end)
        {:ok, context}
      end

      when_ "Alt-j is pressed", context do
        Window.keys("<M-j>")
        {:ok, context}
      end

      then_ "Insert mode is left and the cursor has gone down a line", context do
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        Window.await_marked(1, "one two three\n|four five six")
        {:ok, context}
      end
    end

    scenario "Ctrl-C stops a mapping that would never end" do
      given_ "Q mapped to a word forward, a word back, and Q again", context do
        Window.start_with(@files, open: "words.txt")
        eval(~s[map(:normal, "Q", {:keys, "wbQ"}, remap: true)])
        {:ok, context}
      end

      when_ "Q is pressed, and then Ctrl-C", context do
        Window.keys("Q<C-c>")
        {:ok, context}
      end

      then_ "the editor is back: the next key is read", context do
        Window.keys("0D")
        Window.await_marked(1, "|\nfour five six")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end
  end
end
