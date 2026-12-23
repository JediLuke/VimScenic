defmodule VimScenic.Runtime.MacrosTest do
  @moduledoc """
  Recording keys into a register and running a register as keys, in the
  running editor: the registers, the status line, the events, the script
  functions, `@:`, `@=` and `:@`, and one `u` for all that a register did.
  (That the keys do what Neovim's do is `test/oracle/macros_test.exs`.)
  """
  use VimScenic.EditorCase

  @moduletag files: %{"a.txt" => "one two three\nfour five\nsix\nseven\n"}

  setup do
    ex("e a.txt")
    :ok
  end

  describe "q" do
    test "records the keys that are typed into a register, and @ types them again" do
      keys("qaxjq")
      assert register("a") == "xj"
      assert register_type("a") == :char
      assert text() == "ne two three\nfour five\nsix\nseven"
      keys("@a")
      assert text() == "ne two three\nour five\nsix\nseven"
      keys("@@")
      assert text() == "ne two three\nour five\nix\nseven"
    end

    test "keeps keys that type nothing as Vim keeps them: U+0080 and two characters" do
      keys("qaix<BS>y<Esc>q")
      assert register("a") == "ix\u0080kby\e"
      keys("j@a")
      assert text() == "yone two three\nyfour five\nsix\nseven"
    end

    test "a capital adds to what the register holds" do
      keys("qaxqqAjxq")
      assert register("a") == "xjx"
    end

    test "the unnamed register is not the one recorded into" do
      keys("yiwqaxq")
      assert register("\"") == "o"
      assert register("0") == "one"
    end

    test "a name that is no register is a command that failed" do
      keys("q_")
      assert reg_recording() == ""
      assert mode() == :normal
    end
  end

  describe "while recording" do
    test "the register can be asked for, and afterwards the one that was recorded into" do
      assert {reg_recording(), reg_recorded()} == {"", ""}
      keys("qa")
      assert reg_recording() == "a"
      keys("xq")
      assert {reg_recording(), reg_recorded()} == {"", "a"}
    end

    test "RecordingEnter and RecordingLeave are announced, the second with the keys" do
      me = self()
      autocmd("RecordingEnter", fn _ -> send(me, :enter) end)
      autocmd("RecordingLeave", fn event -> send(me, {:leave, event.data}) end)
      keys("qaxjq")
      assert_receive :enter
      assert_receive {:leave, %{regname: "a", regcontents: "xj"}}
    end
  end

  describe "@" do
    test "a count runs the register that many times, and a failure stops it all" do
      keys("qaxjq")
      keys("9@a")
      # three more lines had a character to lose; then `j` had nowhere to go
      assert text() == "ne two three\nour five\nix\neven"
      keys("x")
      assert text() == "ne two three\nour five\nix\nven"
    end

    test "all that a register did is undone at once" do
      keys("qaxq3@a")
      assert text() == "two three\nfour five\nsix\nseven"
      keys("u")
      assert text() == "ne two three\nfour five\nsix\nseven"
      keys("<C-r>")
      assert text() == "two three\nfour five\nsix\nseven"
    end

    test "a register that runs itself goes on until a command fails" do
      keys("qaqqaxj@aq")
      keys("gg@a")
      assert text() == "e two three\nour five\nix\neven"
    end

    test "says what is wrong: no register run yet, no such register, nothing inserted yet" do
      keys("@@")
      assert message() == "E748: No previously used register"
      keys("@%")
      assert message() == "E354: Invalid register name: '%'"
      keys("@.")
      assert message() == "E29: No inserted text yet"
      keys("@:")
      assert message() == "E30: No previous command line"
    end

    test "a register that holds nothing fails without a word" do
      keys("@z")
      assert message() == nil
    end

    test "no register is being executed once its keys have been read" do
      keys("qaxq@a")
      assert reg_executing() == ""
    end
  end

  describe "@: and @=" do
    test "@: runs the last command line again, and @@ after it does too" do
      keys(":s/o/0/<CR>")
      keys("j@:")
      assert text() == "0ne two three\nf0ur five\nsix\nseven"
      keys("G@@")
      assert message() =~ "E486"
    end

    test "@= with an expression that fails says so, and runs nothing" do
      keys("@=1 +<CR>")
      assert message() =~ "="
      assert text() == "one two three\nfour five\nsix\nseven"
    end

    test "@= reads what an expression comes to as keys" do
      keys("@=\"x\" <> \"jx\"<CR>")
      assert text() == "ne two three\nour five\nsix\nseven"
    end
  end

  describe ":@" do
    test "runs each line of a register as an Ex command" do
      set_register("a", "s/one/1/\ns/two/2/")
      ex("@a")
      assert text() == "1 2 three\nfour five\nsix\nseven"
    end

    test "goes to the line given first, and :@@ runs the register again" do
      set_register("a", "s/e/E/")
      ex("2@a")
      assert text() == "one two three\nfour fivE\nsix\nseven"
      ex("4@@")
      assert text() == "one two three\nfour fivE\nsix\nsEven"
    end
  end
end
