defmodule VimScenic.Runtime.TypeaheadTest do
  @moduledoc """
  Keys on their way to the interpreter in the running editor: mappings and
  the wait for the rest of one, keys from a script, Ctrl-C while the editor
  is busy, and the options that say how keys are read. (The rules themselves
  are tested without an editor in `test/core/typeahead_test.exs`, and
  against Neovim in `test/oracle/mappings_test.exs`.)
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.Typeahead
  alias VimScenic.Runtime.Workspace

  @moduletag files: %{"a.txt" => "one two three\nfour five six\nseven\n", "b.txt" => "bee\n"}

  @ctrl_c {:key, {:key_c, 1, [:ctrl]}}

  setup do
    ex("e a.txt")
    :ok
  end

  defp waiting, do: Workspace.read(&Typeahead.pending(&1.typeahead))

  describe "a mapping" do
    test "to keys stands for them, with the count and the register typed before it" do
      map(:normal, "Q", {:keys, "x"})
      keys("3Q")
      assert text() =~ ~r/^ two three/
      map(:normal, "Y", {:keys, "yw"})
      keys("\"aY")
      assert register("a") == " "
    end

    test "to a command runs it, with the count typed before it" do
      define_command("demo.count", "Say the count", fn args ->
        message("count #{inspect(args[:count])}")
      end)

      map(:normal, "<Space>c", "demo.count")
      keys("4<Space>c")
      eventually(fn -> message() == "count 4" end)
      # and the key is shown beside the command where commands are listed
      assert Enum.find(commands(), &(&1.name == "demo.count")).keys == ["<Space>c"]
    end

    test "is mapped again only when it says so, and stopped when it goes round" do
      map(:normal, "x", {:keys, "dd"})
      map(:normal, "Q", {:keys, "x"})
      keys("Q")
      assert text() =~ ~r/^ne two three/
      map(:normal, "Q", {:keys, "x"}, remap: true)
      keys("Q")
      assert text() =~ ~r/^four five six/

      map(:normal, "y", {:keys, "z"}, remap: true)
      map(:normal, "z", {:keys, "y"}, remap: true)
      keys("y")
      assert message() == "E223: Recursive mapping"
    end

    test "loses the rest of its keys when one of them fails" do
      map(:normal, "Q", {:keys, "fzx"})
      keys("Q")
      assert text() =~ ~r/^one two three/
      assert waiting() == []
    end

    test "can be for several modes at once, and is listed" do
      assert :ok = map([:normal, :visual], "Q", {:keys, "x"}, desc: "delete it")

      assert [%{lhs: "Q", rhs: {:keys, ["x"]}, desc: "delete it", buffer: false, remap: false}] =
               mappings(:normal)

      assert [%{lhs: "Q"}] = mappings(:visual)
      assert mappings(:insert) == []
      keys("vlQ")
      assert text() =~ ~r/^e two three/
      assert :ok = unmap([:normal, :visual], "Q")
      assert mappings(:normal) == []
    end

    test "that cannot be made says why" do
      assert {:error, "E474: Invalid argument"} = map(:normal, "", {:keys, "x"})
      assert {:error, _} = map(:sideways, "Q", {:keys, "x"})
      assert {:error, "E86: Buffer 99 does not exist"} = map(:normal, "Q", {:keys, "x"}, buffer: 99)
    end

    test "after an operator only an operator-pending one applies" do
      map(:normal, "w", {:keys, "b"})
      map(:operator, "w", {:keys, "e"})
      keys("dw")
      assert text() =~ ~r/^ two three/
    end

    test "<Leader> is g:mapleader as it is when the mapping is made" do
      set_var(:g, "mapleader", ",")
      map(:normal, "<Leader>x", {:keys, "dd"})
      keys(",x")
      assert text() =~ ~r/^four five six/
    end
  end

  describe "the wait for the rest of a mapping" do
    test "ends after 'timeoutlen', and the keys are read as they are" do
      set_option("timeoutlen", 40)
      map(:normal, "ab", {:keys, "x"})
      keys("a")
      assert mode() == :normal
      assert waiting() == ["a"]
      eventually(fn -> mode() == :insert end)
      assert waiting() == []
    end

    test "ends at once when the rest is typed, or something else is" do
      map(:normal, "ab", {:keys, "x"})
      keys("ab")
      assert text() =~ ~r/^ne two three/
      keys("al")
      assert mode() == :insert
      assert text() =~ ~r/^nle two three/
    end

    test "never ends with 'notimeout', until a key is typed" do
      set_option("timeout", false)
      map(:normal, "xb", {:keys, "dd"})
      keys("x")
      Process.sleep(80)
      assert waiting() == ["x"]
      assert text() =~ ~r/^one two three/
      keys("l")
      assert text() =~ ~r/^ne two three/
    end

    test "a buffer's nowait mapping does not wait for a longer one of the editor's" do
      map(:normal, "ab", {:keys, "dd"})
      map(:normal, "a", {:keys, "x"}, buffer: true, nowait: true)
      keys("a")
      assert text() =~ ~r/^ne two three/
      assert waiting() == []
    end

    test "in Insert mode what was held back is typed after all" do
      set_option("timeoutlen", 40)
      map(:insert, "jk", {:keys, "<Esc>"})
      keys("ij")
      assert text() =~ ~r/^one two three/
      eventually(fn -> text() =~ ~r/^jone two three/ end)
      keys("jk")
      assert mode() == :normal
      assert text() =~ ~r/^jone two three/
    end
  end

  describe "keys from a script" do
    test "feedkeys: read after the script, mapped unless it says not" do
      map(:normal, "Q", {:keys, "x"})
      assert :ok = feedkeys("Q")
      assert text() =~ ~r/^ne two three/
      map(:normal, "l", {:keys, "dd"})
      assert :ok = feedkeys("lx", "n")
      assert text() =~ ~r/^n two three/
    end

    test "feedkeys: behind the keys that are waiting, or with i before them" do
      set_option("timeout", false)
      map(:normal, "ab", {:keys, "dd"})
      keys("a")
      assert waiting() == ["a"]
      # before them: read at once, and the a still waits
      assert :ok = feedkeys("x", "i")
      assert text() =~ ~r/^ne two three/
      assert waiting() == ["a"]
      # behind them: it is the rest of the mapping
      assert :ok = feedkeys("b")
      assert text() =~ ~r/^four five six/
      assert waiting() == []
    end

    test "feedkeys with x reads them before it returns" do
      assert :ok = feedkeys("dd", "x")
      assert text() =~ ~r/^four five six/
    end

    test "feedkeys in a handler: read when the handler is done" do
      autocmd("InsertLeave", fn _ -> feedkeys("x") end)
      keys("iab<Esc>")
      assert text() =~ ~r/^aone two three/
    end

    test "what fails takes the fed keys behind it, as it takes a mapping's" do
      assert :ok = feedkeys("fzx")
      assert text() =~ ~r/^one two three/
      assert waiting() == []
    end

    test "inputsave puts the keys that are waiting aside, and inputrestore brings them back" do
      set_option("timeout", false)
      map(:normal, "ab", {:keys, "dd"})
      keys("a")
      assert waiting() == ["a"]
      assert :ok = inputsave()
      assert waiting() == []
      # what is typed meanwhile is read on its own
      keys("x")
      assert text() =~ ~r/^ne two three/
      assert :ok = inputrestore()
      assert waiting() == ["a"]
      keys("b")
      assert text() =~ ~r/^four five six/
      assert inputrestore() == {:error, "called inputrestore() more often than inputsave()"}
    end
  end

  describe "Ctrl-C" do
    test "stops a mapping that runs itself for ever, and is not read as a key as well" do
      map(:normal, "Q", {:keys, "wbQ"}, remap: true)

      Task.start(fn ->
        Process.sleep(100)
        Workspace.input(@ctrl_c)
      end)

      started = System.monotonic_time(:millisecond)
      keys("Q")
      assert System.monotonic_time(:millisecond) - started < 5_000
      assert waiting() == []
      assert mode() == :normal
      # the editor goes on as before
      keys("x")
      assert text() =~ ~r/^(ne|one wo) two three|^one wo three/
    end

    test "takes with it what was typed before it while the editor was busy" do
      map(:normal, "Q", {:keys, "wbQ"}, remap: true)

      Task.start(fn ->
        Process.sleep(100)
        Workspace.input({:codepoint, {"D", []}})
        Workspace.input(@ctrl_c)
      end)

      keys("Q")
      # (what is in the queue is read before this question is)
      assert text() =~ ~r/^one two three/
      # what is typed after it is read
      Workspace.input({:codepoint, {"D", []}})

      eventually(fn ->
        text() =~
          ~r/^\nfour|^(o|on|one |one t|one tw|one two |one two t|one two th|one two thr|one two thre)?\n/
      end)
    end

    test "with nothing to stop is a key: it leaves Insert mode" do
      keys("ix")
      Workspace.input(@ctrl_c)
      eventually(fn -> mode() == :normal end)
      assert text() =~ ~r/^xone two three/
    end

    test "that is mapped is only a key" do
      map(:normal, "<C-c>", {:keys, "x"})
      # (the editor has to have said that it is mapped: that is after a change)
      keys("l")
      Workspace.input(@ctrl_c)
      eventually(fn -> text() =~ ~r/^oe two three/ end)
    end

    test "stops a search, which says so" do
      alias VimScenic.Core.{Text, VimRegex}
      {:ok, regex} = VimRegex.compile("nowhere")
      text = Text.new(List.duplicate("some text", 50))
      context = VimRegex.context(text, {0, 0}, interrupt: fn -> true end)

      assert VimRegex.search(regex, text, {0, 0}, :forward, context: context) ==
               {:error, "Interrupted"}

      context = VimRegex.context(text, {0, 0}, interrupt: fn -> false end)
      assert VimRegex.search(regex, text, {0, 0}, :forward, context: context) == :error
    end
  end

  describe "keys a keyboard can tell apart" do
    test "CTRL-I and Tab may be mapped apart; unmapped, CTRL-I is Tab" do
      map(:normal, "<C-i>", {:keys, "x"})
      map(:normal, "<Tab>", {:keys, "dd"})
      Workspace.input({:key, {:key_i, 1, [:ctrl]}})
      eventually(fn -> text() =~ ~r/^ne two three/ end)
      Workspace.input({:key, {:key_tab, 1, []}})
      eventually(fn -> text() =~ ~r/^four five six/ end)

      unmap(:normal, "<C-i>")
      keys("i")
      Workspace.input({:key, {:key_i, 1, [:ctrl]}})
      eventually(fn -> text() =~ ~r/^\s+four five six/ end)
    end

    test "an Alt chord nothing is mapped to is Escape and then the key; a command's own key stays" do
      keys("i<M-j>")
      assert mode() == :normal
      assert cursor() == {2, 1}
      map(:normal, "<M-j>", {:keys, "x"})
      keys("<M-j>")
      assert text() =~ ~r/\nour five six/
      # Alt-x is the command bar, in Insert mode too
      keys("i<M-x>")
      assert Workspace.snapshot().picker != nil
    end
  end

  describe "the options" do
    test "'langmap' says what a typed character is as a command, and refuses what Vim refuses" do
      assert {:error, "E357: 'langmap': Matching character missing for c" <> _} =
               set_option("langmap", "abc")

      assert {:error, "E358: 'langmap': Extra characters after semicolon: C" <> _} =
               set_option("langmap", "ab;ABC")

      assert :ok = set_option("langmap", "ёx,йw")
      keys("й")
      assert cursor() == {1, 5}
      keys("ё")
      assert text() =~ ~r/^one wo three/
      # not for text: what is inserted, and the character r takes
      keys("iё<Esc>rй")
      assert text() =~ ~r/^one йwo three/
    end

    test "'langremap' and 'langnoremap' are one switch" do
      assert option("langnoremap") == true
      assert :ok = set_option("langremap", true)
      assert option("langnoremap") == false
      assert :ok = set_option("langnoremap", true)
      assert option("langremap") == false
    end

    test "the values Vim refuses are refused" do
      assert {:error, "E487: Argument must be positive" <> _} = set_option("timeoutlen", -1)
      assert {:error, "E474: Invalid argument" <> _} = set_option("iminsert", 2)
      assert {:error, "E474: Invalid argument" <> _} = set_option("imsearch", -2)
      assert :ok = set_option("imsearch", -1)
      assert :ok = set_option("maxmapdepth", 0)
      assert :ok = set_option("ttimeoutlen", -1)
    end

    test "'maxmapdepth' is how many mappings in a row" do
      for {from, to} <- [{"a", "b"}, {"b", "c"}, {"c", "x"}],
          do: map(:normal, from, {:keys, to}, remap: true)

      set_option("maxmapdepth", 3)
      keys("a")
      assert message() == "E223: Recursive mapping"
      assert text() =~ ~r/^one two three/
      set_option("maxmapdepth", 4)
      keys("a")
      assert text() =~ ~r/^ne two three/
    end
  end

  describe ":lmap mappings" do
    test "are for text typed while 'iminsert' is 1, which CTRL-^ switches" do
      map(:lang, "a", {:keys, "α"})
      keys("ia")
      assert text() =~ ~r/^aone/
      keys("<C-^>a")
      assert option("iminsert") == 1
      assert text() =~ ~r/^aαone/
      # the character r takes is text too; a command is not
      keys("<Esc>ra")
      assert text() =~ ~r/^aαone/ or text() =~ ~r/^αone/
      keys("a<C-^>a<Esc>")
      assert option("iminsert") == 0
    end

    test "CTRL-^ does nothing when there are none" do
      keys("i<C-^>a<Esc>")
      assert option("iminsert") == 0
      assert text() =~ ~r/^aone/
    end

    test "a search has 'imsearch', which is 'iminsert' while it is -1" do
      map(:lang, "t", {:keys, "f"})
      keys("/t<C-^>t<CR>")
      # the second t was typed as f: the pattern is tf, which is nowhere
      assert message() =~ "E486"
      assert option("iminsert") == 1
      set_option("imsearch", 0)
      keys("/t<C-^>")
      assert option("imsearch") == 1
      keys("<Esc>")
    end
  end
end
