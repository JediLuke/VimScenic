defmodule VimScenic.EvalAndConfigSpex do
  @moduledoc """
  Elixir in the editor: evaluating it, and extending the editor with it.

  `:eval` and Alt-: evaluate an expression with the editor's API in scope.
  `init.exs` is evaluated at startup and can define commands, bind keys and
  have functions called on Vim's events; `:source` does the same for any
  file. What is checked: results and
  errors as the editor shows them, that a command defined this way is a
  command like any other, and that a mistake in a config file costs a
  message and nothing else.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 120_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @init """
  define_command(
    "demo.stamp",
    "Put STAMP at the start of the line",
    fn _args -> keys("ISTAMP <Esc>") end,
    ex: ["Stamp"]
  )

  map(:normal, "<Space>s", "demo.stamp")
  map(:insert, "jk", {:keys, "<Esc>"})
  """

  defp eval_pane, do: Enum.find(Window.pane_ids(), &(Window.pane(&1).label == "[Eval]"))

  spex "Evaluating Elixir", description: ":eval and Alt-:" do
    scenario "a short result is shown in the echo area" do
      given_ "a buffer with three words", context do
        Window.start_with(%{"a.txt" => "one two three\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "an expression over the buffer's text is evaluated", context do
        Window.keys(~s[:eval text() |> String.split() |> length()<CR>])
        {:ok, context}
      end

      then_ "the result follows an arrow", context do
        Window.await_message("=> 3")
        refute Window.error?()
        {:ok, context}
      end

      and_ "the buffer was only read", context do
        assert Window.rows(1) == ["one two three"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "an expression can drive the editor" do
      given_ "a buffer", context do
        Window.start_with(%{"a.txt" => "one two three\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "an expression types keys", context do
        Window.keys(~s[:eval keys("dw")<CR>])
        {:ok, context}
      end

      then_ "the keys acted on the buffer", context do
        Window.await_all_rows(1, ["two three"])
        {:ok, context}
      end

      and_ "an expression can run a command line too", context do
        Window.keys(~s[:eval ex("s/two/2/")<CR>])
        Window.await_all_rows(1, ["2 three"])
        {:ok, context}
      end
    end

    scenario "Alt-: asks for an expression" do
      given_ "a buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "Alt-: is pressed and an expression typed", context do
        Window.keys("<M-:>")
        Window.await(fn -> (Window.cmdline() || "") =~ "eval" end)
        Window.keys("6 * 7<CR>")
        {:ok, context}
      end

      then_ "it is evaluated", context do
        Window.await_message("=> 42")
        {:ok, context}
      end
    end

    scenario "variables carry over from one evaluation to the next" do
      given_ "a variable bound by one evaluation", context do
        Window.start_with(%{})
        Window.keys(":eval rate = 5<CR>")
        Window.await_message("=> 5")
        {:ok, context}
      end

      when_ "a later evaluation uses it", context do
        Window.keys(":eval rate * 3<CR>")
        {:ok, context}
      end

      then_ "it still has its value", context do
        Window.await_message("=> 15")
        {:ok, context}
      end
    end

    scenario "a long result goes to a buffer of its own" do
      given_ "a buffer", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "an expression with a long result is evaluated", context do
        Window.keys(":eval Enum.map(1..60, &(&1 * &1))<CR>")
        {:ok, context}
      end

      then_ "an [Eval] pane opens holding the expression and its result", context do
        pane = Window.await(fn -> eval_pane() end)
        Window.await_text(pane, "3600")
        assert Window.text(pane) =~ "Enum.map(1..60"
        {:ok, context}
      end

      and_ "the keyboard stays in the file", context do
        assert Window.pane(Window.focused_pane()).label == "a.txt"
        {:ok, context}
      end
    end

    scenario "an error is reported with its message, and the editor carries on" do
      given_ "a buffer", context do
        Window.start_with(%{"a.txt" => "safe\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "an expression raises", context do
        Window.keys(~s[:eval raise "boom"<CR>])
        {:ok, context}
      end

      then_ "the echo area says it failed, as an error", context do
        Window.await_message("Evaluation failed")
        assert Window.error?()
        {:ok, context}
      end

      and_ "the [Eval] buffer has the reason", context do
        pane = Window.await(fn -> eval_pane() end)
        Window.await_text(pane, "boom")
        {:ok, context}
      end

      and_ "the editor works as before", context do
        Window.keys("x")
        Window.await_text(Window.focused_pane(), "afe")
        Window.keys(":eval 1 + 1<CR>")
        Window.await_message("=> 2")
        {:ok, context}
      end
    end

    scenario "code that does not compile is an error too" do
      given_ "a buffer", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ "an unfinished expression is evaluated", context do
        Window.keys(":eval 1 +<CR>")
        {:ok, context}
      end

      then_ "it is reported and nothing else happens", context do
        Window.await(fn -> Window.error?() end)
        Window.keys(":eval :still_alive<CR>")
        Window.await_message("=> :still_alive")
        {:ok, context}
      end
    end

    scenario ":EvalBuffer evaluates the buffer" do
      given_ "a buffer of Elixir", context do
        Window.start_with(%{"calc.exs" => "a = 20\nb = 22\na + b\n"}, open: "calc.exs")
        {:ok, context}
      end

      when_ ":EvalBuffer is run", context do
        Window.keys(":EvalBuffer<CR>")
        {:ok, context}
      end

      then_ "the value of its last expression is shown", context do
        Window.await_message("=> 42")
        {:ok, context}
      end
    end
  end

  spex "init.exs", description: "Commands and keys defined at startup" do
    scenario "a command from init.exs can be run three ways" do
      given_ "an init.exs that defines a command and binds a key", context do
        dir = Project.create(%{"init.exs" => @init, "a.txt" => "first\nsecond\nthird\n"})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        Window.keys(":e a.txt<CR>")
        Window.await_text(1, "first")
        {:ok, context}
      end

      then_ "it is in the command bar under its name, and runs from there", context do
        Window.keys("<M-x>stamp")
        Window.await(fn -> (picker = Window.picker()) && "demo.stamp" in picker.items end)
        Window.keys("<CR>")
        Window.await_text(1, "STAMP first")
        {:ok, context}
      end

      and_ "the key bound to it runs it", context do
        Window.keys("j<Space>s")
        Window.await_text(1, "STAMP second")
        {:ok, context}
      end

      and_ "its ex name runs it", context do
        Window.keys("j:Stamp<CR>")
        Window.await_text(1, "STAMP third")
        {:ok, context}
      end

      and_ "a key sequence bound in insert mode works while typing", context do
        Window.keys("Otyped jk")
        Window.await(fn -> Window.mode(1) == "NORMAL" end)
        Window.await_text(1, "typed ")
        refute Window.text(1) =~ "jk"
        {:ok, context}
      end
    end

    scenario "the first key of a binding still types itself when the binding is not completed" do
      given_ "jk bound to Escape in insert mode", context do
        dir = Project.create(%{"init.exs" => @init})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        {:ok, context}
      end

      when_ "a word with a j not followed by k is typed", context do
        Window.keys("ijam jar<Esc>")
        {:ok, context}
      end

      then_ "every letter is in the buffer", context do
        Window.await_all_rows(1, ["jam jar"])
        {:ok, context}
      end
    end

    scenario "a mistake in init.exs is reported and the editor starts anyway" do
      given_ "an init.exs that fails halfway", context do
        init = """
        map(:normal, "<Space>w", "buffer.save")
        raise "the config is broken"
        map(:normal, "<Space>q", "pane.quit")
        """

        dir = Project.create(%{"init.exs" => init, "a.txt" => "content\n"})
        VimScenic.API.reset(root: dir, init: Path.join(dir, "init.exs"))
        VimScenic.API.open_window()
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "the editor is up, and says what went wrong", context do
        Window.await_message("init.exs failed", 10_000)
        assert Window.message() =~ "the config is broken"
        assert Window.error?()
        {:ok, context}
      end

      and_ "it works: a file can be opened and edited", context do
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["content"])
        Window.keys("x")
        Window.await_all_rows(1, ["ontent"])
        {:ok, context}
      end

      and_ "what was set before the mistake is in effect", context do
        Window.keys("<Space>w")
        Window.await(fn -> Project.read(context.dir, "a.txt") == "ontent\n" end)
        {:ok, context}
      end
    end

    scenario "an option set in init.exs holds for files opened later" do
      given_ "an init.exs that sets the indent width to 6", context do
        dir = Project.create(%{"init.exs" => ~s[ex("set shiftwidth=6")\n], "a.txt" => "x\n"})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        {:ok, context}
      end

      when_ "a file is opened and a line indented", context do
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["x"])
        Window.keys(">>")
        {:ok, context}
      end

      then_ "it moves six columns", context do
        Window.await_all_rows(1, ["      x"])
        {:ok, context}
      end
    end
  end

  spex "Reacting to what happens",
    description: "autocmd: a function called on one of Vim's events" do
    scenario "a handler in init.exs runs before a file is written, and what it changes is written" do
      given_ "an init.exs that heads every file it writes", context do
        init = """
        autocmd("BufWritePre", [], fn _ -> keys("ggOwritten by a handler<Esc>") end)
        """

        dir = Project.create(%{"init.exs" => init, "a.txt" => "x\n"})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "a file is opened and written", context do
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["x"])
        Window.keys(":w<CR>")
        {:ok, context}
      end

      then_ "the line the handler put in is in the window and in the file", context do
        Window.await_all_rows(1, ["written by a handler", "x"])
        assert File.read!(Path.join(context.dir, "a.txt")) == "written by a handler\nx\n"
        refute Window.status(1) =~ "[+]"
        {:ok, context}
      end
    end

    scenario "a handler decides what a typed character becomes" do
      given_ "an init.exs that turns a typed q into Q", context do
        init = """
        autocmd("InsertCharPre", [], fn _ ->
          if get_var(:v, "char") == "q", do: set_var(:v, "char", "Q")
        end)
        """

        dir = Project.create(%{"init.exs" => init, "a.txt" => "x\n"})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["x"])
        {:ok, context}
      end

      when_ "q, u and q are typed in Insert mode", context do
        Window.keys("iquq<Esc>")
        {:ok, context}
      end

      then_ "each q went in as Q, and the u as itself", context do
        Window.await_all_rows(1, ["QuQx"])
        {:ok, context}
      end
    end

    scenario "a handler that fails is reported, and the editor carries on" do
      given_ "an init.exs whose handler raises when Insert mode is entered", context do
        init = """
        autocmd("InsertEnter", [], fn _ -> raise "no inserting today" end)
        """

        dir = Project.create(%{"init.exs" => init, "a.txt" => "x\n"})
        Window.start(dir, init: Path.join(dir, "init.exs"))
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["x"])
        {:ok, context}
      end

      when_ "i is typed", context do
        Window.keys("i")
        {:ok, context}
      end

      then_ "the message line says which handler failed and why, and Insert mode is on all the same",
            context do
        Window.await(fn ->
          (Window.message() || "") == "Error in InsertEnter handler: no inserting today"
        end)

        Window.keys("ok<Esc>")
        Window.await_all_rows(1, ["okx"])
        {:ok, context}
      end
    end
  end

  spex "Changing the editor while it runs", description: ":source, define_command, map, unmap" do
    scenario ":source evaluates a file as init.exs is" do
      given_ "a file of configuration, and an editor started without it", context do
        dir = Project.create(%{"extra.exs" => @init, "a.txt" => "line\n"})
        Window.start(dir)
        Window.keys(":e a.txt<CR>")
        Window.await_all_rows(1, ["line"])
        {:ok, context}
      end

      then_ "before it is sourced, the command does not exist", context do
        Window.keys(":Stamp<CR>")
        Window.await_message("Not an editor command")
        {:ok, context}
      end

      and_ "after :source, it does", context do
        Window.keys(":source extra.exs<CR>")
        Window.await(fn -> Enum.any?(VimScenic.API.commands(), &(&1.name == "demo.stamp")) end)
        Window.keys(":Stamp<CR>")
        Window.await_all_rows(1, ["STAMP line"])
        {:ok, context}
      end

      and_ ":source of a file that is not there is an error", context do
        Window.keys(":source nothing.exs<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end
    end

    scenario "a key can be bound and unbound from :eval" do
      given_ "a buffer of three lines", context do
        Window.start_with(%{"a.txt" => "1\n2\n3\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "a key is bound to a sequence of keys", context do
        Window.keys(~s[:eval map(:normal, "<lt>Space>d", {:keys, "dd"})<CR>])
        Window.await(fn -> Window.messages() != [] end)
        Window.keys("<Space>d")
        {:ok, context}
      end

      then_ "pressing it runs them", context do
        Window.await_all_rows(1, ["2", "3"])
        {:ok, context}
      end

      and_ "after unmap it does nothing", context do
        Window.keys(~s[:eval unmap(:normal, "<lt>Space>d")<CR>])
        Window.await(fn -> Window.messages() != [] end)
        Window.keys("<Space>d")
        assert Window.rows(1) == ["2", "3"]
        {:ok, context}
      end
    end

    scenario "a built-in key can be rebound" do
      given_ "Ctrl-l, which normally clears search highlights", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ "it is bound to a split instead", context do
        Window.keys(~s[:eval map(:normal, "<lt>C-l>", "pane.split_vertical")<CR>])
        Window.await(fn -> Window.messages() != [] end)
        Window.keys("<C-l>")
        {:ok, context}
      end

      then_ "pressing it splits", context do
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, context}
      end
    end

    scenario "a command that fails says so and harms nothing" do
      given_ "a command whose body raises", context do
        Window.start_with(%{"a.txt" => "safe\n"}, open: "a.txt")

        Window.keys(
          ~s|:eval define_command("demo.bad", "Always fails", fn _ -> raise "nope" end, ex: ["Bad"])<CR>|
        )

        Window.await(fn -> Enum.any?(VimScenic.API.commands(), &(&1.name == "demo.bad")) end)
        {:ok, context}
      end

      when_ "it is run", context do
        Window.keys(":Bad<CR>")
        {:ok, context}
      end

      then_ "an error is shown and the editor is still usable", context do
        Window.await(fn -> Window.error?() end)
        Window.keys("x")
        Window.await_text(Window.focused_pane(), "afe")
        {:ok, context}
      end
    end

    scenario "a command that takes its time does not freeze the editor" do
      given_ "a command that waits half a second before acting", context do
        Window.start_with(%{"a.txt" => "one\ntwo\n"}, open: "a.txt")

        Window.keys(
          ~s|:eval define_command("demo.slow", "Waits", fn _ -> Process.sleep(500); keys("Gdd") end, ex: ["Slow"])<CR>|
        )

        Window.await(fn -> Enum.any?(VimScenic.API.commands(), &(&1.name == "demo.slow")) end)
        {:ok, context}
      end

      when_ "it is started and keys are pressed straight away", context do
        Window.keys(":Slow<CR>")
        Window.keys("x")
        {:ok, context}
      end

      then_ "the keys were handled at once, before the command finished", context do
        Window.await_all_rows(1, ["ne", "two"], 300)
        {:ok, context}
      end

      and_ "the command's own keys arrive when it is done", context do
        Window.await_all_rows(1, ["ne"], 3_000)
        {:ok, context}
      end
    end

    scenario ":EvalBuffer with a range runs only those lines" do
      given_ "a buffer of four lines of Elixir, the third with a side effect", context do
        code = "a = 2\nb = a * 21\nmessage(\"should not run\")\nb + 1\n"
        Window.start_with(%{"code.exs" => code}, open: "code.exs")
        {:ok, context}
      end

      when_ "lines 1 and 2 are evaluated", context do
        Window.keys(":1,2EvalBuffer<CR>")
        {:ok, context}
      end

      then_ "the result is that of the second line, and the third never ran", context do
        Window.await_message("=> 42")
        refute Enum.join(Window.messages(), "\n") =~ "should not run"
        {:ok, context}
      end

      and_ "a selection evaluates the lines selected", context do
        Window.keys("ggV:EvalBuffer<CR>")
        Window.await_message("=> 2")
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end
    end
  end
end
