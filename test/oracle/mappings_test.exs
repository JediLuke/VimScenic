defmodule VimScenic.Oracle.MappingsTest do
  @moduledoc """
  How keys are read, against the real Neovim: which mapping stands for
  them, when a wait for a longer mapping ends, where no mapping applies.
  Each script runs in both (`VimScenic.Oracle.Mappings`) and must end in the
  same text, cursor, mode and error.
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.Oracle.Mappings

  @text "|one two three\nfour five six\nseven"

  defp assert_same(steps, fixture \\ @text) do
    differing = Mappings.differences(fixture, steps)

    assert differing == [],
           inspect(steps) <>
             Enum.map_join(differing, fn {field, theirs, ours} ->
               "\n  #{field}: Neovim #{inspect(theirs)}, VimScenic #{inspect(ours)}"
             end)
  end

  describe "a mapping" do
    test "stands for its keys, which are mapped again or not" do
      assert_same([{:map, :normal, "Q", "x"}, {:type, "Q"}])
      assert_same([{:map, :normal, "x", "dd"}, {:map, :normal, "Q", "x"}, {:type, "Q"}])

      assert_same([
        {:map, :normal, "x", "dd"},
        {:map, :normal, "Q", "x", remap: false},
        {:type, "Q"}
      ])

      assert_same([{:map, :normal, "Q", "wwx"}, {:type, "QQ"}])
    end

    test "takes the count and the register typed before it" do
      assert_same([{:map, :normal, "Q", "x"}, {:type, "3Q"}])
      assert_same([{:map, :normal, "Q", "yw"}, {:type, "\"aQw\"aP"}])
      assert_same([{:map, :normal, "d", "x"}, {:type, "2d"}])
    end

    test "to nothing does nothing" do
      assert_same([{:map, :normal, "x", ""}, {:type, "xxl"}])
    end

    test "whose right side begins with its left side does not go round" do
      assert_same([{:map, :insert, "a", "ab"}, {:type, "ia"}])
      assert_same([{:map, :normal, "x", "xl"}, {:type, "x"}])
      assert_same([{:map, :normal, "w", "ww"}, {:type, "w"}])
    end

    test "that goes round is stopped by 'maxmapdepth'" do
      assert_same([{:map, :normal, "x", "y"}, {:map, :normal, "y", "x"}, {:type, "x"}])

      chain =
        for {from, to} <- [{"a", "b"}, {"b", "c"}, {"c", "d"}, {"d", "e"}, {"e", "x"}],
            do: {:map, :normal, from, to}

      assert_same([{:set, "maxmapdepth", 5}] ++ chain ++ [{:type, "a"}])
      assert_same([{:set, "maxmapdepth", 6}] ++ chain ++ [{:type, "a"}])
    end

    test "loses the rest of its keys when one of them fails, and what was typed stays" do
      assert_same([{:map, :normal, "Q", "fzx"}, {:type, "Q"}])
      assert_same([{:map, :normal, "Q", "fzx"}, {:type, "Qx"}])
      # a mapping that runs itself again goes on until a key of it fails
      assert_same([{:map, :normal, "Q", "lQ"}, {:type, "Q"}], "|ab cd")
      assert_same([{:map, :normal, "Q", "wxQ"}, {:type, "Q"}], "|ab cd ef")
    end
  end

  describe "the longest mapping" do
    test "is taken when the keys are all there" do
      assert_same([{:map, :normal, "a", "x"}, {:map, :normal, "ab", "dd"}, {:type, "ab"}])
      assert_same([{:map, :normal, "a", "x"}, {:map, :normal, "ab", "dd"}, {:type, "ac"}])
      assert_same([{:map, :normal, "ab", "x"}, {:type, "ab"}])
      assert_same([{:map, :normal, "ab", "x"}, {:map, :normal, "abc", "dd"}, {:type, "abc"}])
      assert_same([{:map, :normal, "ab", "x"}, {:map, :normal, "abc", "dd"}, {:type, "abl"}])
    end

    test "is waited for, until 'timeoutlen' has passed" do
      assert_same([{:map, :normal, "ab", "x"}, {:type, "a"}, :pause])
      assert_same([{:map, :normal, "a", "x"}, {:map, :normal, "ab", "dd"}, {:type, "a"}, :pause])
      assert_same([{:map, :normal, "abc", "dd"}, {:type, "ab"}, :pause])

      assert_same([
        {:map, :normal, "ab", "x"},
        {:map, :normal, "abc", "dd"},
        {:type, "ab"},
        :pause,
        {:type, "c"}
      ])

      assert_same([{:map, :normal, "xb", "dd"}, {:type, "x"}, :pause, {:type, "b"}, :pause])
    end

    test "is waited for for ever with 'notimeout'" do
      steps = [{:set, "timeout", false}, {:map, :normal, "xb", "dd"}, {:type, "x"}]
      # (Neovim answers nothing while it waits, so the wait is ended by a key)
      assert_same(steps ++ [{:type, "l"}])
      assert_same(steps ++ [{:type, "b"}])
    end

    test "is not waited for with 'timeoutlen' at nothing" do
      assert_same([{:set, "timeoutlen", 0}, {:map, :normal, "xb", "dd"}, {:type, "x"}, :pause])
    end

    test "in Insert mode: what was held back is typed after all" do
      assert_same([{:map, :insert, "jk", "<Esc>"}, {:type, "ij"}, :pause])
      assert_same([{:map, :insert, "jk", "<Esc>"}, {:type, "ijk"}])
      assert_same([{:map, :insert, "jk", "<Esc>"}, {:type, "ijx"}])
      assert_same([{:map, :insert, "jk", "<Esc>", remap: false}, {:type, "ijjk"}])
      assert_same([{:map, :insert, "jk", "<Esc>"}, {:map, :insert, "x", "Y"}, {:type, "ijx"}])
    end
  end

  describe "nowait" do
    test "a buffer's mapping does not wait for a longer one of the editor's" do
      steps = [
        {:map, :normal, "ab", "dd"},
        {:map, :normal, "a", "x", buffer: true, nowait: true},
        {:type, "a"}
      ]

      assert_same([{:set, "timeout", false}] ++ steps ++ [{:type, "l"}])
    end

    test "without it the longer one is waited for, and taken" do
      steps = [{:map, :normal, "ab", "dd"}, {:map, :normal, "a", "x", buffer: true}]
      assert_same(steps ++ [{:type, "ab"}])
      assert_same(steps ++ [{:type, "a"}, :pause])
    end

    test "among the editor's own it is the one made last that decides" do
      assert_same([
        {:set, "timeout", false},
        {:map, :normal, "ab", "dd"},
        {:map, :normal, "a", "x", nowait: true},
        {:type, "al"}
      ])

      assert_same([
        {:set, "timeout", false},
        {:map, :normal, "a", "x", nowait: true},
        {:map, :normal, "ab", "dd"},
        {:type, "ab"}
      ])
    end
  end

  describe "where a mapping applies" do
    test "not to the character f, t, r, a quote, m, ', q or @ takes" do
      assert_same([{:map, :normal, "t", "x"}, {:type, "ft"}])
      assert_same([{:map, :normal, "a", "X"}, {:type, "lra"}])
      assert_same([{:map, :normal, "a", "x"}, {:type, "\"ayw"}])
      assert_same([{:map, :normal, "t", "x"}, {:type, "dtt"}])
    end

    test "not to the second key of g, z, [ and CTRL-W" do
      assert_same([{:map, :normal, "g", "x"}, {:type, "wgg"}])
      assert_same([{:map, :normal, "gg", "x"}, {:type, "wgg"}])
      assert_same([{:map, :normal, "g", "x"}, {:type, "jdgg"}])
      assert_same([{:map, :normal, "u", "x"}, {:type, "gUiw"}])
    end

    test "to a digit of a count, but never to its 0" do
      assert_same([{:map, :normal, "0", "x"}, {:type, "10l"}])
      assert_same([{:map, :normal, "0", "x"}, {:type, "w0"}])
      assert_same([{:map, :normal, "3", "x"}, {:type, "23l"}])
    end

    test "after an operator only the operator-pending ones" do
      assert_same([{:map, :normal, "w", "b"}, {:type, "wdw"}])
      assert_same([{:map, :operator, "w", "e"}, {:type, "dw"}])
      assert_same([{:map, :operator, "w", "e"}, {:type, "d2w"}])
      assert_same([{:map, :operator, "w", "e"}, {:type, "w"}])
      assert_same([{:map, :normal, "i", "x"}, {:type, "diw"}])
    end

    test "Visual mode has its own" do
      assert_same([{:map, :visual, "Q", "d"}, {:type, "vlQ"}])
      assert_same([{:map, :visual, "Q", "d"}, {:type, "Q"}])
      assert_same([{:map, :normal, "l", "x"}, {:type, "vll"}])
    end

    test "Insert mode: not after CTRL-R" do
      assert_same([{:map, :insert, "a", "X"}, {:type, "yiwi<C-r>a<C-r>\""}])
      assert_same([{:map, :insert, "a", "X"}, {:type, "iab"}])
    end
  end

  describe "keys a keyboard can tell apart" do
    test "CTRL-I and Tab, mapped separately or together" do
      assert_same([{:map, :normal, "<C-i>", "x"}, {:map, :normal, "<Tab>", "dd"}, {:type, "<C-i>"}])
      assert_same([{:map, :normal, "<C-i>", "x"}, {:map, :normal, "<Tab>", "dd"}, {:type, "<Tab>"}])
      assert_same([{:map, :normal, "<Tab>", "dd"}, {:type, "<C-i>"}])
      assert_same([{:map, :normal, "<C-i>", "dd"}, {:type, "<Tab>"}])
      assert_same([{:map, :normal, "<C-m>", "x"}, {:type, "<CR>"}])
      assert_same([{:map, :normal, "<CR>", "x"}, {:type, "<C-m>"}])
      assert_same([{:map, :normal, "x<Tab>", "dd"}, {:type, "x<C-i>"}])
    end

    test "CTRL-[ is Escape where nothing is mapped to it" do
      assert_same([{:type, "ix<C-[>"}])
      assert_same([{:map, :insert, "<C-[>", "y"}, {:type, "ix<C-[>"}])
      assert_same([{:map, :insert, "<C-[>", "y"}, {:type, "ix<Esc>"}])
    end
  end

  describe "an Alt chord" do
    test "that nothing is mapped to is Escape and then the key" do
      assert_same([{:type, "<M-j>"}])
      assert_same([{:type, "i<M-l>"}], "o|ne")
      assert_same([{:type, "vl<M-l>"}])
      assert_same([{:type, "<M-J>"}])
      assert_same([{:type, "<M-Down>"}])
      assert_same([{:type, ":echo 1<M-l>"}])
    end

    test "that is mapped is the mapping; the key after the Escape is mapped too" do
      assert_same([{:map, :normal, "<M-j>", "x"}, {:type, "<M-j>"}])
      assert_same([{:map, :normal, "j", "x"}, {:type, "<M-j>"}])
    end

    test "is one key where a command takes a character" do
      assert_same([{:type, "f<M-x>"}])
    end
  end

  describe "'langmap'" do
    test "says what a typed character is as a command, and not as text" do
      assert_same([{:set, "langmap", "aw,bx"}, {:type, "ab"}])
      assert_same([{:set, "langmap", "aw,bx"}, {:type, "fbrb"}], "|a b c")
      assert_same([{:set, "langmap", "ai"}, {:type, "aab<Esc>"}])
      assert_same([{:set, "langmap", "ad"}, {:type, "aa"}])
      assert_same([{:set, "langmap", "bw"}, {:type, "db"}])
    end

    test "applies before mappings, and not to what a mapping gives unless 'langremap'" do
      assert_same([{:set, "langmap", "ax"}, {:map, :normal, "x", "dd"}, {:type, "a"}])

      assert_same([
        {:set, "langmap", "ax"},
        {:map, :normal, "Q", "a!<Esc>", remap: false},
        {:type, "Q"}
      ])

      assert_same([
        {:set, "langmap", "ax"},
        {:set, "langremap", true},
        {:map, :normal, "Q", "a", remap: false},
        {:type, "Q"}
      ])
    end
  end
end
