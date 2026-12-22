defmodule VimScenic.Runtime.RegistersTest do
  @moduledoc """
  The registers in the running editor: the clipboard and the selection, the
  ones that are read from the editor's state, the expression register, what
  `:registers` prints and what the command line's CTRL-R takes from the
  buffer. (Which register a yank or a delete fills is tested without an
  editor in `test/core/registers_test.exs`, and against Neovim in
  `test/oracle/registers_test.exs`.)
  """
  use VimScenic.EditorCase

  alias VimScenic.Adapters.Clipboard

  @moduletag files: %{"a.txt" => "one two three\n  four five\nsix\n", "b.txt" => "bee\n"}

  setup do
    ex("e a.txt")
    :ok
  end

  describe "the registers Vim fills by rule" do
    test "a yank is in \"0, a line deleted in \"1 and the rest of a line in \"-" do
      keys("yiwjddkx")
      assert register("0") == "one"
      assert register("1") == "  four five"
      assert register_type("1") == :line
      assert register("-") == "o"
      assert register_type("-") == :char
      assert register() == "o"
      keys("dd")
      assert {register("1"), register("2")} == {"ne two three", "  four five"}
    end

    test "can be set from a script, and nothing is shifted" do
      assert :ok = set_register("a", "word")
      assert :ok = set_register("b", "a line\n")
      assert :ok = set_register("A", " more")
      assert {register("a"), register_type("a")} == {"word more", :char}
      assert {register("b"), register_type("b")} == {"a line", :line}
      assert register() == "word more"
      keys("\"bp")
      assert text() =~ ~r/^one two three\na line\n/
      assert {:error, "E354: Invalid register name: '.'"} = set_register(".", "x")
      assert {:error, "E354: Invalid register name: '?'"} = set_register("?", "x")
    end
  end

  describe "the clipboard and the selection" do
    test "\"+ is the clipboard and \"* the selection" do
      keys(~s("+yiww"*yiw))
      assert Clipboard.paste(:clipboard) == {:ok, "one"}
      assert Clipboard.paste(:primary) == {:ok, "two"}
      assert register("+") == "one"
      assert register("*") == "two"
      Clipboard.copy("from outside", :primary)
      keys(~s($"*p))
      assert text() =~ ~r/^one two threefrom outside\n/
    end

    test "'clipboard' makes one, the other or both of them the unnamed register" do
      assert :ok = set_option("clipboard", "unnamed")
      keys("yiw")
      assert Clipboard.paste(:primary) == {:ok, "one"}
      assert Clipboard.paste(:clipboard) == {:error, "clipboard is empty"}
      Clipboard.copy("picked", :primary)
      keys("$p")
      assert text() =~ ~r/^one two threepicked\n/

      assert :ok = set_option("clipboard", "unnamed,unnamedplus")
      keys("jyy")
      assert Clipboard.paste(:primary) == {:ok, "  four five\n"}
      assert Clipboard.paste(:clipboard) == {:ok, "  four five\n"}
      # with both, a put comes from the clipboard
      Clipboard.copy("copied", :clipboard)
      keys("Gp")
      assert text() =~ ~r/sixcopied$/

      assert {:error, "E474: Invalid argument" <> _} = set_option("clipboard", "autoselect")
      assert {:error, "E474: Invalid argument" <> _} = set_option("clipboard", "unnamed,unnamed")
    end
  end

  describe "the registers that can only be read" do
    test "\". is the last inserted text, and is put by typing it again" do
      keys("Ahello<Esc>")
      assert register(".") == "hello"
      keys("j\".p")
      assert text() =~ ~r/\n  four fivehello\n/
      # a line break in it is typed, so the new line is indented as a typed one
      set_option("autoindent", true)
      keys("ggOx<CR>y<Esc>")
      assert register(".") == "x\ny"
      keys("jj$\".p")
      assert text() =~ ~r/\n  four fivehellox\n  y\n/
    end

    test "\": is the last command line, \"/ the last search and \"% the name of the file" do
      ex("e b.txt")
      keys(":set tabstop=8<CR>/be<CR>")
      assert register(":") == "set tabstop=8"
      assert register("/") == "be"
      assert register("%") == "b.txt"
      keys("\"%p")
      assert text() == "bb.txtee"
      keys("\":p")
      assert text() == "bb.txtset tabstop=8ee"
      keys("\"/P")
      assert text() == "bb.txtset tabstop=be8ee"
    end

    test "\"/ can be set from a script, and is then what n looks for" do
      assert :ok = set_register("/", "five")
      keys("ggn")
      assert cursor() == {2, 8}
    end

    test "a yank or a delete into one is refused, and nothing is deleted" do
      for name <- ~w(. : % /) do
        keys(~s("#{name}dd))
        assert text() =~ ~r/^one two three\n/
      end

      assert register("1") == nil
    end

    test "putting one that holds nothing says so" do
      keys("\".p")
      assert message() == "E29: No inserted text yet"
      keys("\":p")
      assert message() == "E353: Nothing in register :"
    end
  end

  describe "the expression register" do
    test "\"= asks for an Elixir expression, and the put that follows puts what it comes to" do
      keys(~s("=6 * 7<CR>p))
      assert text() =~ ~r/^o42ne two three\n/
      # a list is whole lines
      keys(~s("=["one", "two"]<CR>p))
      assert text() =~ ~r/^o42ne two three\none\ntwo\n/
      # the API is in scope, and with nothing typed the last expression is used again
      keys(~s(gg"=String.upcase\(register\("0"\) || "none"\)<CR>P))
      assert text() =~ ~r/^NONEo42ne/
      keys(~s("=<CR>P))
      assert text() =~ ~r/^NONNONEEo42ne/
    end

    test "takes a count, and leaves the command off when Escape is pressed" do
      keys(~s(3"="ab"<CR>p))
      assert text() =~ ~r/^oabababne two three\n/
      keys(~s("=<Esc>p))
      assert mode() == :normal
    end

    test "an expression that fails says so and puts nothing" do
      keys(~s("=1 / 0<CR>p))
      assert message() =~ "bad argument in arithmetic expression"
      assert text() =~ ~r/^one two three\n/
    end

    test "CTRL-R = in Insert mode inserts what the expression comes to" do
      keys(~s(A <C-r>=1 + 1<CR>!<Esc>))
      assert text() =~ ~r/^one two three 2!\n/
      assert mode() == :normal
      # and . types the same again
      keys("j.")
      assert text() =~ ~r/\n  four five 2!\n/
    end

    test "is listed with its expression, and cannot be yanked into" do
      keys(~s("=1 + 1<CR>p"=yy))
      ex("registers =")
      assert message() == "Type Name Content\n  c  \"=   1 + 1"
    end
  end

  describe ":registers" do
    test "lists them as Vim does, in Vim's order, and only those named when some are" do
      keys(~s(yiw"ayyjddx))
      keys("Aend<Esc>")
      ex("registers")

      assert message() ==
               Enum.join(
                 [
                   "Type Name Content",
                   ~s(  c  ""   s),
                   ~s(  c  "0   one),
                   ~s(  l  "1     four five^J),
                   ~s(  l  "a   one two three^J),
                   ~s(  c  "-   s),
                   ~s(  c  ".   end),
                   ~s(  c  "%   a.txt)
                 ],
                 "\n"
               )

      ex("registers a-")
      assert message() =~ ~r/^Type Name Content\n  l  "a   one two three\^J\n  c  "-   .$/
      ex("display z")
      assert message() == "Type Name Content"
    end

    test "shows a tab as ^I and cuts a long register at the width of the window" do
      set_register("t", "a\tb")
      set_register("l", String.duplicate("abcdefghij", 30))
      ex("registers tl")
      [_, long, tab] = String.split(message(), "\n")
      assert tab == ~s(  c  "t   a^Ib)
      assert String.length(long) == 99
    end
  end

  describe "CTRL-R on the command line" do
    test "takes a register, with or without CTRL-R, CTRL-O or CTRL-P before its name" do
      keys("yiw")
      keys(":<C-r>0")
      assert VimScenic.Runtime.Workspace.snapshot().input.cmdline.text == "one"
      keys("<C-r><C-r>0<C-r><C-o>0<C-r><C-p>0")
      assert VimScenic.Runtime.Workspace.snapshot().input.cmdline.text == "oneoneoneone"
      keys("<Esc>")
    end

    test "takes the word, the WORD, the file name and the line under the cursor" do
      ex("e b.txt")
      keys("ccsee lib/app.ex:12 now<Esc>0w")

      for {key, expected} <- [
            {"<C-w>", "lib"},
            {"<C-a>", "lib/app.ex:12"},
            {"<C-f>", "lib/app.ex"},
            {"<C-l>", "see lib/app.ex:12 now"}
          ] do
        keys(":<C-r>" <> key)
        assert VimScenic.Runtime.Workspace.snapshot().input.cmdline.text == expected
        keys("<Esc>")
      end
    end
  end
end
