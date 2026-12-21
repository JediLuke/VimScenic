defmodule VimScenic.Runtime.BarAndEvalTest do
  @moduledoc """
  The command bar's own line editing and paging, live grep at its edges, and
  evaluating Elixir: ranges of a buffer, the ways an evaluation can fail,
  and commands defined by the user that fail.
  """
  use VimScenic.EditorCase

  alias VimScenic.Adapters.Clipboard
  alias VimScenic.Runtime.Workspace

  @moduletag files: %{
               "code.exs" => "a = 2\nb = a * 21\nIO.puts(\"side effect\")\nb + 1\n",
               "lib/app.ex" => "defmodule App do\n  def hello(x), do: x\nend\n"
             }

  defp picker, do: Workspace.snapshot().picker
  defp eval_pane, do: Enum.find(panes(), &(&1.name == "[Eval]"))
  defp eval_log, do: text(eventually(fn -> eval_pane() end).id)

  describe "editing the command bar's line" do
    test "Home, End, the arrows, Delete and Backspace" do
      keys("<M-x>pane.close")
      assert %{query: "pane.close", pos: 10} = picker()
      keys("<Home><Del>")
      assert %{query: "ane.close", pos: 0} = picker()
      keys("<End><BS>")
      assert %{query: "ane.clos", pos: 8} = picker()
      keys("<Left><Left><Left>X<Right>Y")
      assert %{query: "ane.cXlYos", pos: 8} = picker()
    end

    test "the arrows stop at the ends of the line" do
      keys("<M-x>ab<Left><Left><Left><Left>")
      assert picker().pos == 0
      keys("<Right><Right><Right><Right>")
      assert picker().pos == 2
    end

    test "Backspace on an empty line leaves the bar open" do
      keys("<M-x><BS><BS>")
      assert %{query: ""} = picker()
    end

    test "Backspace at the start of the line takes nothing" do
      keys("<M-x>pane<Home><BS>")
      assert %{query: "pane", pos: 0} = picker()
    end

    test "Ctrl-u clears back to the start, Ctrl-w takes a word" do
      keys("<M-x>buffer next one<C-w>")
      assert %{query: "buffer next ", pos: 12} = picker()
      keys("<C-w>")
      assert %{query: "buffer ", pos: 7} = picker()
      keys("list<Left><Left><C-u>")
      assert %{query: "st", pos: 0} = picker()
    end

    test "the paste keys put the clipboard's first line in" do
      Clipboard.copy("pane.cl\nand a second line")
      keys("<M-x><C-S-v>")
      assert %{query: "pane.cl", pos: 7} = picker()
      keys("<S-Insert>")
      assert picker().query == "pane.clpane.cl"
      Agent.update(Clipboard, fn _ -> nil end)
      keys("<C-u><C-S-v>")
      assert picker().query == ""
    end

    test "each edit narrows the list again and starts at its top" do
      keys("<M-x>")
      everything = picker().total
      keys("<Down><Down>pane")
      assert %{selected: 0, total: some} = picker()
      assert some < everything
      keys("<C-u>")
      assert picker().total == everything
    end

    test "Ctrl-g and Ctrl-c close it, like Escape" do
      keys("<M-x><C-g>")
      assert picker() == nil
      keys("<M-x><C-c>")
      assert picker() == nil
      assert mode() == :normal
    end
  end

  describe "moving through the candidates" do
    test "Page Down and Page Up move a page and stop at the ends" do
      keys("<M-x>")
      total = picker().total
      keys("<PageDown>")
      page = picker().selected
      assert page > 1
      for _ <- 1..20, do: keys("<PageDown>")
      assert picker().selected == total - 1
      keys("<PageUp>")
      assert picker().selected == total - 1 - page
      for _ <- 1..20, do: keys("<PageUp>")
      assert picker().selected == 0
    end

    test "the arrows wrap round; Tab and Shift-Tab are the arrows" do
      keys("<M-x>")
      total = picker().total
      keys("<Up>")
      assert picker().selected == total - 1
      keys("<Down>")
      assert picker().selected == 0
      keys("<Tab><Tab><S-Tab>")
      assert picker().selected == 1
      keys("<C-n><C-j><C-p><C-k>")
      assert picker().selected == 1
    end

    test "the item selected is always among those shown" do
      keys("<M-x>")

      for key <- ["<PageDown>", "<PageDown>", "<Down>", "<PageUp>", "<Up>", "<Up>", "<PageDown>"] do
        keys(key)
        %{selected: selected, offset: offset, items: items} = picker()
        assert selected >= offset and selected < offset + length(items)
      end
    end

    test "with nothing to choose from, the keys that move do nothing" do
      keys("<M-x>zzzzqq<Down><Up><PageDown><PageUp>")
      assert %{total: 0, selected: 0} = picker()
      # nor does Enter: there is nothing to run, and the line can be mended
      keys("<CR>")
      assert %{query: "zzzzqq"} = picker()
      keys("<Esc>")
      assert picker() == nil
    end
  end

  describe "live grep" do
    test "searches an unsaved buffer as it is" do
      ex("e lib/app.ex")
      keys("Gounsaved_marker<Esc>")
      ex("livegrep")
      keys("unsaved_marker")
      eventually(fn -> picker().total == 1 end, 5_000)
      assert hd(picker().items).label == "lib/app.ex:4: unsaved_marker"
    end

    test "a pattern that is not a valid expression is looked for as plain text" do
      ex("livegrep")
      keys("hello(")
      eventually(fn -> picker().total == 1 end, 5_000)
      assert hd(picker().items).label =~ "def hello(x)"
    end

    test "emptying the line empties the results" do
      ex("livegrep")
      keys("hello")
      eventually(fn -> picker().total == 1 end, 5_000)
      keys("<C-u>")
      eventually(fn -> picker().total == 0 end, 5_000)
      keys("<Esc>")
      assert picker() == nil
    end

    test "results of a search that was overtaken, or whose bar has closed, are dropped" do
      ex("livegrep")
      keys("hello")
      eventually(fn -> picker().total == 1 end, 5_000)
      stale = %{files: [], lines: 0, truncated: false}
      Workspace.update(fn s -> {VimScenic.Runtime.Picker.grep_done(s, -1, stale), :ok} end)
      assert picker().total == 1
      keys("<Esc>")
      Workspace.update(fn s -> {VimScenic.Runtime.Picker.grep_done(s, 1, stale), :ok} end)
      assert picker() == nil
    end

    test "closing the bar stops the search it was running" do
      before = Task.Supervisor.children(VimScenic.Jobs)
      ex("livegrep")
      keys("hello<Esc>")
      eventually(fn -> Task.Supervisor.children(VimScenic.Jobs) -- before == [] end)
    end
  end

  describe "the file picker" do
    test "a list that arrives after the bar was closed is dropped" do
      ex("files")
      keys("<Esc>")
      mode()
      assert picker() == nil
      # and one that arrives for another kind of bar does not fill it
      keys("<M-x>")
      total = picker().total

      Workspace.update(fn s ->
        {VimScenic.Runtime.Picker.loaded(s, :files, [%{label: "stray", detail: "", value: "x"}]),
         :ok}
      end)

      assert picker().total == total
    end
  end

  describe ":evalbuffer" do
    test "runs the whole buffer" do
      ex("e code.exs")
      assert :ok = ex("evalbuffer")
      log = eval_log()
      assert log =~ "iex> a = 2\n...> b = a * 21"
      assert log =~ "side effect\n43"
    end

    test "with a range, runs only those lines" do
      ex("e code.exs")
      assert :ok = ex("1,2evalbuffer")
      eventually(fn -> message() == "=> 42" end)
      assert eval_pane() == nil
      assert :ok = ex("1evalbuffer")
      eventually(fn -> message() == "=> 2" end)
    end

    test "from a selection, runs the lines selected" do
      ex("e code.exs")
      keys("Vj:evalbuffer<CR>")
      eventually(fn -> message() == "=> 42" end)
      assert mode() == :normal
    end

    test "addresses may be relative to the cursor or the end" do
      ex("e code.exs")
      keys("j")
      assert :ok = ex(".-1,.evalbuffer")
      eventually(fn -> message() == "=> 42" end)
      assert :ok = ex("$-3,$-2evalbuffer")
      eventually(fn -> message() == "=> 42" end)
      # a range that runs off the end stops at the end
      assert :ok = ex("1,99evalbuffer")
      assert eval_log() =~ "side effect\n43"
    end

    test "'<,'> with no selection ever made is the line under the cursor" do
      ex("e code.exs")
      assert :ok = ex("'<,'>evalbuffer")
      eventually(fn -> message() == "=> 2" end)
    end
  end

  describe "an evaluation that fails" do
    for {code, shown} <- [
          {"throw(:ball)", "** (throw) :ball"},
          {"exit(:boom)", "** (exit) :boom"},
          {~s|raise "bad"|, "** (RuntimeError) bad"},
          {"1 +", "** (TokenMissingError)"},
          {":erlang.error(:badarg)", "** (ArgumentError)"}
        ] do
      test "#{code} is reported and logged, and the editor carries on" do
        assert :ok = ex("eval " <> unquote(code))
        eventually(fn -> message() == "Evaluation failed; see [Eval]" end)
        assert eval_log() =~ unquote(shown)
        assert eval_log() =~ "iex> " <> unquote(code)
        assert :ok = ex("eval 1 + 1")
        eventually(fn -> message() == "=> 2" end)
      end
    end

    test "the log keeps every evaluation, and its pane is reused" do
      ex("eval Enum.to_list(1..60)")
      eventually(fn -> eval_pane() != nil end)
      ex("eval Enum.to_list(100..160)")
      eventually(fn -> eval_log() =~ "iex> Enum.to_list(100..160)" end)
      assert eval_log() =~ "iex> Enum.to_list(1..60)"
      assert length(panes()) == 2
    end

    test "the log's pane comes back when it was closed" do
      ex("eval Enum.to_list(1..60)")
      eventually(fn -> eval_pane() != nil end)
      keys("<C-w>j")
      ex("q")
      assert eval_pane() == nil
      ex("eval Enum.to_list(100..160)")
      eventually(fn -> eval_pane() != nil end)
      assert eval_log() =~ "iex> Enum.to_list(1..60)"
    end

    @tag size: {40, 4}
    test "in a window too small for the log's pane, the message still says where to look" do
      ex("eval Enum.to_list(1..60)")
      eventually(fn -> message() == "The result is in [Eval]: :b Eval" end)
      assert length(panes()) == 1
      assert Enum.any?(buffers(), &(&1.name == "[Eval]"))
      assert :ok = ex("b Eval")
      assert text() =~ "iex> Enum.to_list(1..60)"
    end
  end

  describe "a command the user defined that fails" do
    for {name, fun, message} <- [
          {"t.throw", quote(do: fn _ -> throw(:ball) end), "t.throw: :throw :ball"},
          {"t.exit", quote(do: fn _ -> exit(:boom) end), "t.exit: :exit :boom"},
          {"t.raise", quote(do: fn _ -> raise "bad" end), "t.raise: bad"}
        ] do
      test "#{name} is reported with its name" do
        define_command(unquote(name), "fails", unquote(fun))
        assert :ok = command(unquote(name))
        eventually(fn -> message() == unquote(message) end)
        # and the editor is unharmed
        keys("iok<Esc>")
        assert text() == "ok"
      end
    end
  end
end
