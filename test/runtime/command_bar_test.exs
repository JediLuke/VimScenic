defmodule VimScenic.Runtime.CommandBarTest do
  use VimScenic.EditorCase

  alias VimScenic.Runtime.Workspace

  @moduletag files: %{
               "lib/app.ex" => "defmodule App do\n  def hello, do: :world\nend\n",
               "lib/other.ex" => "other\n",
               "README.md" => "readme\n"
             }

  defp picker, do: Workspace.snapshot().picker

  describe "M-x" do
    test "lists every command and narrows as you type" do
      keys("<M-x>")
      assert %{title: "M-x", query: "", total: total} = picker()
      assert total == length(commands())

      keys("psv")

      assert %{query: "psv", items: [%{label: "pane.split_vertical", positions: [0, 5, 11]} | _]} =
               picker()
    end

    test "Enter runs the selected command" do
      keys("<M-x>pane.split_v<CR>")
      assert picker() == nil
      assert length(panes()) == 2
    end

    test "arrows choose another candidate" do
      keys("<M-x>pane.focus")
      first = hd(picker().items).label
      keys("<Down><CR>")
      assert picker() == nil
      refute first == nil
    end

    test "Esc closes it and changes nothing" do
      keys("<M-x>buffer<Esc>")
      assert picker() == nil
      assert mode() == :normal
      assert length(panes()) == 1
    end

    test "typing goes to the bar, not the buffer" do
      keys("<M-x>dd<Esc>")
      assert text() == ""
    end

    test "a command that needs an argument asks for it" do
      keys("<M-x>buffer.edit<CR>")
      assert %{cmdline: %{label: "buffer.edit (file): "}} = Workspace.snapshot().input
      keys("lib/app.ex<CR>")
      assert pane().name == "lib/app.ex"
    end

    test "it shows the keys and ex name of a command" do
      keys("<M-x>pane.split_vertical")
      assert hd(picker().items).detail =~ "<C-w>v"
      assert hd(picker().items).detail =~ ":vs"
    end

    test "the window scrolls with the selection" do
      keys("<M-x>")
      for _ <- 1..20, do: keys("<C-n>")
      assert %{selected: 20, offset: offset} = picker()
      assert offset > 0
    end
  end

  describe "pickers" do
    test "files" do
      ex("files")
      eventually(fn -> picker().total == 3 end)
      keys("other<CR>")
      assert pane().name == "lib/other.ex"
    end

    test "buffers" do
      ex("e lib/app.ex")
      ex("e README.md")
      ex("pick")
      keys("app<CR>")
      assert pane().name == "lib/app.ex"
    end

    test "live grep" do
      ex("livegrep")
      keys("hello")
      eventually(fn -> picker().total == 1 end, 5_000)
      assert hd(picker().items).label =~ "lib/app.ex:2: def hello"
      keys("<CR>")
      assert %{name: "lib/app.ex", cursor: {2, 7}} = pane()
    end

    test "live grep ignores a search that was overtaken" do
      ex("livegrep")
      keys("wor")
      keys("ld")
      eventually(fn -> picker().total == 1 end, 5_000)
      assert picker().query == "world"
    end
  end

  describe "eval" do
    test "a short result goes to the echo area" do
      ex("eval 1 + 2")
      eventually(fn -> message() == "=> 3" end)
    end

    test "the editor API is in scope" do
      ex("e README.md")
      ex(~s[eval keys("ggdd"); text()])
      eventually(fn -> message() == ~s(=> "") end)
      assert text() == ""
    end

    test "variables carry over to the next evaluation" do
      ex("eval x = 20")
      eventually(fn -> message() == "=> 20" end)
      ex("eval x * 2 + 2")
      eventually(fn -> message() == "=> 42" end)
    end

    test "a long result goes to the eval buffer" do
      ex("eval Enum.map(1..40, &(&1 * 1000))")
      eventually(fn -> Enum.any?(panes(), &(&1.name == "[Eval]")) end)
      log = text(Enum.find(panes(), &(&1.name == "[Eval]")).id)
      assert log =~ "iex> Enum.map(1..40"
      assert log =~ "40000"
      # focus stays where it was
      refute pane().name == "[Eval]"
    end

    test "an error is reported, not raised" do
      ex("eval raise \"boom\"")

      eventually(fn ->
        (message() || "") =~ "boom" or Enum.any?(panes(), &(&1.name == "[Eval]"))
      end)

      assert mode() == :normal
    end

    test "output written with IO.puts is shown" do
      ex(~s[eval IO.puts("printed"); :ok])
      eventually(fn -> Enum.any?(panes(), &(&1.name == "[Eval]")) end)
      assert text(Enum.find(panes(), &(&1.name == "[Eval]")).id) =~ "printed\n:ok"
    end

    test "M-: asks for an expression" do
      keys("<M-:>")
      assert %{cmdline: %{label: "eval: "}} = Workspace.snapshot().input
      keys("2 * 21<CR>")
      eventually(fn -> message() == "=> 42" end)
    end
  end

  describe "extending the editor" do
    test "a command can be defined, found in the bar, bound to a key and run" do
      :ok =
        define_command("demo.shout", "Upper-case the current line", fn _args -> keys("gUU") end,
          ex: ["shout"]
        )

      map(:normal, "<Space>u", "demo.shout")

      ex("e README.md")

      # from the bar
      keys("<M-x>demo.sh")
      assert %{items: [%{label: "demo.shout"} | _]} = picker()
      keys("<CR>")
      eventually(fn -> text() == "README" end)

      # by its key
      keys("u")
      assert text() == "readme"
      keys("<Space>u")
      eventually(fn -> text() == "README" end)

      # by its ex name
      keys("u")
      ex("shout")
      eventually(fn -> text() == "README" end)
    end

    test "a command receives its argument" do
      define_command("demo.say", "Echo the argument", fn args -> message("said " <> args.arg) end,
        ex: ["say"]
      )

      ex("say hello there")
      eventually(fn -> message() == "said hello there" end)
    end

    test "a command that raises is reported" do
      define_command("demo.bad", "Raises", fn _ -> raise "nope" end)
      command("demo.bad")
      eventually(fn -> message() == "demo.bad: nope" end)
    end

    test "keys can be bound to keys" do
      map(:insert, "jk", {:keys, "<Esc>"})
      keys("ihellojk")
      assert mode() == :normal
      assert text() == "hello"
      # a lone j is still typed
      keys("ajx<Esc>")
      assert text() == "hellojx"
    end

    test "a binding can be removed" do
      map(:normal, "<Space>w", "pane.split_vertical")
      unmap(:normal, "<Space>w")
      keys("<Space>w")
      assert length(panes()) == 1
    end

    test "init.exs is evaluated with the API in scope", %{dir: dir} do
      init = Path.join(dir, "init.exs")

      File.write!(init, """
      map(:normal, "<Space>v", "pane.split_vertical")
      define_command("init.mark", "Set by init.exs", fn _ -> message("from init") end, ex: ["initmark"])
      """)

      reset(root: dir, init: init)
      eventually(fn -> Enum.any?(commands(), &(&1.name == "init.mark")) end)
      keys("<Space>v")
      assert length(panes()) == 2
      ex("initmark")
      eventually(fn -> message() == "from init" end)
    end

    test "a broken init.exs is reported and the editor still starts", %{dir: dir} do
      init = Path.join(dir, "init.exs")

      File.write!(
        init,
        "map(:normal, \"<Space>v\", \"pane.split_vertical\")\nthis is not elixir (\n"
      )

      reset(root: dir, init: init)
      eventually(fn -> message() != nil or Enum.any?(panes(), &(&1.name == "[Eval]")) end)
      assert :ok = ex("vs")
      assert length(panes()) >= 2
    end

    test "the example init.exs loads cleanly", %{dir: dir} do
      reset(root: dir, init: Path.expand("examples/init.exs"))
      eventually(fn -> Enum.any?(commands(), &(&1.name == "project.todo")) end)
      assert message() == nil
      assert Enum.find(commands(), &(&1.name == "tree.toggle")).keys == ["<Space>e"]

      # its bindings work
      keys("ihellojk")
      assert mode() == :normal
      ex("wc")
      eventually(fn -> message() == "1 word" end)
      keys("o two three<Esc>")
      ex("wc")
      eventually(fn -> message() == "3 words" end)

      # its commands are in the menus, and its keys are printed there
      row = fn label ->
        Enum.find(Workspace.snapshot().menu.dropdown.rows, &(&1[:label] == label))
      end

      added? = &VimScenic.Core.Menu.find(&1.menu, "Search", "TODOs in Project")
      eventually(fn -> Workspace.read(added?) end)
      keys("<M-s>")
      assert %{hint: ":todo"} = row.("TODOs in Project")
      keys("<M-t>")
      assert %{hint: ":wc", enabled: true} = row.("Word Count")
      assert %{hint: ":date"} = row.("Insert Date")
      keys("<M-v>")
      assert %{hint: "Space e"} = row.("File Tree")
      keys("<Esc>")
    end

    test ":source evaluates a file", %{dir: dir} do
      File.write!(
        Path.join(dir, "extra.exs"),
        ~s[map(:normal, "<Space>s", "pane.split_horizontal")\n]
      )

      ex("source extra.exs")
      eventually(fn -> message() == "Loaded extra.exs" end)
      keys("<Space>s")
      assert length(panes()) == 2
    end

    test ":help lists the commands" do
      ex("help")
      assert pane().name == "[Help]"
      assert text() =~ "pane.split_vertical"
      assert text() =~ ":vs"
    end
  end
end
