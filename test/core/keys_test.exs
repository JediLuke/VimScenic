defmodule VimScenic.Core.KeysTest do
  @moduledoc """
  Keys by name: every name Vim has for a key is read, a key has one
  spelling, and a key printed is read back as itself. (That the names and
  the printing are Neovim's is `test/oracle/key_names_test.exs`.)
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias VimScenic.Core.Keys

  doctest VimScenic.Core.Keys

  @modifiers ~w(S C M A T D 2 3 4)

  describe "names" do
    test "every name of the table is one key, whatever its case" do
      for {name, _} <- Keys.names() do
        assert [key] = Keys.parse("<#{name}>")
        assert Keys.parse("<#{String.upcase(name)}>") == [key]
      end
    end

    test "different names of one key are one key" do
      assert Keys.parse("<Return>") == Keys.parse("<CR>")
      assert Keys.parse("<Enter>") == ["<CR>"]
      assert Keys.parse("<BackSpace>") == ["<BS>"]
      assert Keys.parse("<Delete>") == ["<Del>"]
      assert Keys.parse("<Ins>") == ["<Insert>"]
      assert Keys.parse("<LineFeed>") == ["<NL>"]
      assert Keys.parse("<KPPlus>") == ["<kPlus>"]
      assert Keys.parse("<MouseDown>") == ["<ScrollWheelUp>"]
      assert Keys.parse("<xF1>") == ["<F1>"]
    end

    test "the keys Vim has that a keyboard seldom has" do
      assert Keys.parse("<F63><Help><Undo><Find><Select><kOrigin><k0><Nul>") ==
               ~w(<F63> <Help> <Undo> <Find> <Select> <kOrigin> <k0> <Nul>)

      assert Keys.parse("<LeftMouse><2-LeftMouse><C-LeftDrag><ScrollWheelDown>") ==
               ~w(<LeftMouse> <2-LeftMouse> <C-LeftDrag> <ScrollWheelDown>)

      assert Keys.parse("<Plug><Cmd><Ignore>") == ~w(<Plug> <Cmd> <Ignore>)
      assert Keys.parse("<t_ku>") == ["<t_ku>"]
    end

    test "the characters that have names type themselves" do
      assert Keys.parse("<Space><lt><Bar><Bslash>") == [" ", "<", "|", "\\"]
      assert Keys.parse("<Char-65><Char-0x41><Char-0101><Char-233>") == ["A", "A", "A", "é"]
      assert Keys.parse("<Char-27><Char-9><Char-13><Char-1>") == ["<Esc>", "<Tab>", "<CR>", "<C-a>"]
    end

    test "what is not a key is the characters it is written with" do
      assert Keys.parse("<a>") == ["<", "a", ">"]
      assert Keys.parse("<Nop>") == ["<", "N", "o", "p", ">"]
      assert Keys.parse("<F64>") == String.graphemes("<F64>")
      assert Keys.parse("a<b") == ["a", "<", "b"]
      assert Keys.parse("<Char-0>") == String.graphemes("<Char-0>")
    end

    test "<Leader> is the leader" do
      assert Keys.parse("<Leader>w") == ["\\", "w"]
      assert Keys.parse("<leader>w", leader: " ") == [" ", "w"]
      assert Keys.parse("<LocalLeader>w", localleader: ",") == [",", "w"]
    end
  end

  describe "modifiers" do
    test "in any order and either case, with A for M" do
      assert Keys.parse("<C-M-x>") == Keys.parse("<M-C-x>")
      assert Keys.parse("<c-m-x>") == Keys.parse("<M-C-x>")
      assert Keys.parse("<A-x>") == ["<M-x>"]
      assert Keys.parse("<D-C-S-Tab>") == ["<C-S-D-Tab>"]
      assert Keys.parse("<T-x>") == ["<T-x>"]
    end

    test "Shift with a letter is the capital; Ctrl with a letter ignores its case" do
      assert Keys.parse("<S-a>") == ["A"]
      assert Keys.parse("<M-S-a>") == ["<M-A>"]
      assert Keys.parse("<C-W>") == ["<C-w>"]
      assert Keys.parse("<C-S-v>") == ["<C-S-v>"]
      assert Keys.parse("<S-1>") == ["<S-1>"]
      assert Keys.parse("<S-Tab>") == ["<S-Tab>"]
    end

    test "Ctrl with [ i m j @ ? is another key, whatever else is held" do
      assert Keys.parse("<C-[><C-i><C-m><C-j><C-@>") == ~w(<Esc> <Tab> <CR> <NL> <Nul>)
      assert Keys.parse("<C-S-i>") == ["<S-Tab>"]
      assert Keys.parse("<M-C-[>") == ["<M-Esc>"]
      assert Keys.parse("<C-?>") == [<<127>>]
      assert Keys.parse("<C-h>") == ["<C-h>"]
    end

    test "the key may be a - or a >" do
      assert Keys.parse("<C-->") == ["<C-->"]
      assert Keys.parse("<M->>x") == ["<M->>", "x"]
      assert Keys.parse("<C-Space>") == ["<C-Space>"]
    end
  end

  describe "printing" do
    test "as Neovim prints a key" do
      assert Keys.print(" ") == "<Space>"
      assert Keys.print("<") == "<lt>"
      assert Keys.print("|") == "<Bar>"
      assert Keys.print("\\") == "<Bslash>"
      assert Keys.print("a") == "a"
      assert Keys.print("<C-w>") == "<C-W>"
      assert Keys.print("<C-M-a>") == "<M-C-A>"
      assert Keys.print("<C-S-D-Tab>") == "<C-S-D-Tab>"
      assert Keys.print("<M-|>") == "<M-Bar>"
      assert Keys.print("<C-\\>") == "<C-\\>"
      assert Keys.print("<M-\\>") == "<M-Bslash>"
      assert Keys.print("<NL>") == "<NL>"
      assert Keys.print("<S-^?>") == "<S-^?>"
    end

    property "a key printed is read back as the same key" do
      names = Map.keys(Keys.names())
      chars = ~w(a Z 1 @ [ ] \\ ^ _ ? - > < | é) ++ [" "]

      check all(
              base <- StreamData.member_of(names ++ chars),
              mods <- StreamData.list_of(StreamData.member_of(@modifiers), max_length: 4)
            ) do
        written = "<" <> Enum.map_join(Enum.uniq(mods), &(&1 <> "-")) <> base <> ">"

        case Keys.parse(written) do
          [key] ->
            assert Keys.parse(Keys.print(key)) == [key],
                   "#{written} is #{key}, printed #{Keys.print(key)}"

            # and it has one spelling: written the other way round it is the same
            other = "<" <> Enum.map_join(Enum.reverse(Enum.uniq(mods)), &(&1 <> "-")) <> base <> ">"
            assert Keys.parse(other) == [key]

          # a character alone between < and > is no key
          keys ->
            assert mods == [] or Enum.join(keys) == written
        end
      end
    end
  end

  describe "keys as the text of a register" do
    test "keys that type a character are the character, and the rest are Vim's three" do
      assert Keys.to_text(["i", "x", "<BS>", "<Esc>"]) == "ix\u0080kb\e"
      assert Keys.to_text(["<", " ", "é", "<CR>", "<Tab>", "<NL>"]) == "< é\r\t\n"

      assert Keys.to_text(["<C-w>", "<C-Left>", "<S-Tab>", "<M-x>"]) ==
               "\u0017\u0080ýU\u0080kB\u0080ü\bx"
    end

    test "the text is read back as the keys" do
      for keys <- [
            ~w(i x <BS> <Esc>),
            ~w(<C-w> w),
            ~w(<M-x> <C-S-Left> <D-a> <F5> <S-F5> <Nul>),
            ["<", ">"]
          ] do
        assert keys |> Keys.to_text() |> Keys.from_text() == keys
      end
    end

    test "what is no key in a text is passed over, and a kept byte 0x80 is that character" do
      assert Keys.from_text("a\u0080zzb") == ["a", "b"]
      assert Keys.from_text("\u0080ü\u0002\u0080zzb") == ["b"]
      assert Keys.from_text("\u0080þX") == ["\u0080"]
      # (what is no name of a key is written as it stands)
      assert Keys.to_text(["<>"]) == "<>"
    end
  end
end
