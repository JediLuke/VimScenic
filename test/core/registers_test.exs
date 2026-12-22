defmodule VimScenic.Core.RegistersTest do
  @moduledoc """
  Which register a yank and a delete go to, with no editor behind them.
  (That the rules are Neovim's is `test/oracle/registers_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.Registers

  defp chars(text), do: %{text: text, linewise: false}
  defp lines(text), do: %{text: text, linewise: true}
  defp held(regs), do: Map.new(Registers.to_map(regs), fn {name, value} -> {name, value.text} end)

  describe "a yank" do
    test "with no register named goes to \"0, which is then the unnamed one" do
      regs = Registers.yank(Registers.new(), nil, chars("one"))
      assert held(regs) == %{"\"" => "one", "0" => "one"}
    end

    test "into a named register leaves \"0 alone" do
      regs =
        Registers.new() |> Registers.yank(nil, chars("one")) |> Registers.yank("a", chars("two"))

      assert held(regs) == %{"\"" => "two", "0" => "one", "a" => "two"}
    end

    test "named \"\" outright is \"0" do
      assert held(Registers.yank(Registers.new(), "\"", chars("one"))) == %{
               "\"" => "one",
               "0" => "one"
             }
    end
  end

  describe "a delete" do
    test "within a line goes to \"-" do
      regs = Registers.delete(Registers.new(), nil, chars("word"))
      assert held(regs) == %{"\"" => "word", "-" => "word"}
    end

    test "of lines, or of characters across lines, goes to \"1" do
      assert held(Registers.delete(Registers.new(), nil, lines("a line"))) == %{
               "\"" => "a line",
               "1" => "a line"
             }

      assert held(Registers.delete(Registers.new(), nil, chars("end\nstart"))) == %{
               "\"" => "end\nstart",
               "1" => "end\nstart"
             }
    end

    test "each one to \"1 moves the others down, and \"9 falls off" do
      regs = Enum.reduce(1..11, Registers.new(), &Registers.delete(&2, nil, lines("line #{&1}")))
      assert Registers.get(regs, "1").text == "line 11"
      assert Registers.get(regs, "9").text == "line 3"
      assert map_size(held(regs)) == 10
    end

    test "after a motion that says so goes to \"1 and to \"-" do
      regs = Registers.delete(Registers.new(), nil, chars("word"), reg_one: true)
      assert held(regs) == %{"\"" => "word", "-" => "word", "1" => "word"}
    end

    test "into a named register: that one, and \"1 as well when it is lines" do
      assert held(Registers.delete(Registers.new(), "a", chars("word"))) == %{
               "\"" => "word",
               "a" => "word"
             }

      assert held(Registers.delete(Registers.new(), "a", lines("line"))) == %{
               "\"" => "line",
               "a" => "line",
               "1" => "line"
             }
    end

    test "into the black hole touches nothing" do
      regs = Registers.yank(Registers.new(), nil, chars("kept"))
      assert Registers.delete(regs, "_", lines("gone")) == regs
      assert Registers.yank(regs, "_", lines("gone")) == regs
    end
  end

  describe "a capital letter" do
    test "adds: on the same line when both are characters, as lines when either is lines" do
      regs =
        Registers.new() |> Registers.yank("a", chars("one ")) |> Registers.yank("A", chars("two"))

      assert Registers.get(regs, "a") == chars("one two")
      regs = Registers.yank(regs, "A", lines("three"))
      assert Registers.get(regs, "a") == lines("one two\nthree")
      regs = Registers.yank(regs, "A", chars("four"))
      assert Registers.get(regs, "a") == lines("one two\nthree\nfour")
      # and reads as its letter
      assert Registers.get(regs, "A") == Registers.get(regs, "a")
    end

    test "a delete that adds leaves the unnamed register the one added to" do
      regs =
        Registers.new() |> Registers.yank("a", lines("one")) |> Registers.delete("A", lines("two"))

      assert Registers.get(regs, nil) == lines("one\ntwo")
      assert Registers.get(regs, "1") == lines("two")
    end
  end

  describe "reading" do
    test "the unnamed register is the one written last" do
      regs =
        Registers.new()
        |> Registers.yank(nil, chars("yanked"))
        |> Registers.delete(nil, chars("deleted"))

      assert Registers.get(regs, nil) == chars("deleted")
      assert Registers.get(regs, "\"") == chars("deleted")
      assert Registers.get(regs, "0") == chars("yanked")
    end

    test "the black hole is an empty text, and a register nothing was put in is nil" do
      assert Registers.get(Registers.new(), "_") == chars("")
      assert Registers.get(Registers.new(), "q") == nil
      assert Registers.get(Registers.new(), nil) == nil
    end

    test "put sets one outright, and shifts nothing" do
      regs =
        Registers.new() |> Registers.delete(nil, lines("one")) |> Registers.put("1", lines("set"))

      assert held(regs) == %{"\"" => "set", "1" => "set"}
    end

    test "list is in the order :registers shows them" do
      regs =
        Registers.new()
        |> Registers.yank("b", chars("b"))
        |> Registers.delete(nil, chars("small"))
        |> Registers.delete(nil, lines("big"))
        |> Registers.yank(nil, chars("yank"))

      assert Enum.map(Registers.list(regs), &elem(&1, 0)) == ["\"", "0", "1", "b", "-"]
    end

    test "which names can be written" do
      for name <- ~w(a Z 0 9 - " * + _), do: assert(Registers.writable?(name), name)
      for name <- ~w(. : % / = ! ab) ++ ["<Esc>"], do: refute(Registers.writable?(name), name)
    end
  end

  describe "taking in what a command says it put" do
    test "a yank, a delete, and a delete after a search" do
      assert held(Registers.take(Registers.new(), nil, chars("x"), %{operator: "y"})) == %{
               "\"" => "x",
               "0" => "x"
             }

      assert held(Registers.take(Registers.new(), nil, chars("x"), %{operator: "d"})) == %{
               "\"" => "x",
               "-" => "x"
             }

      assert held(Registers.take(Registers.new(), nil, chars("x"), nil)) == %{
               "\"" => "x",
               "-" => "x"
             }

      assert held(Registers.take(Registers.new(), nil, chars("x"), %{operator: "c", reg_one: true})) ==
               %{"\"" => "x", "-" => "x", "1" => "x"}
    end

    test "which commands write a register" do
      assert Registers.writes?({:operate, :delete, {:motion, :word_fwd}, nil})
      assert Registers.writes?({:operate, :yank, :line, 2})
      refute Registers.writes?({:operate, :indent, :line, nil})
      refute Registers.writes?({:paste, :after, nil, nil})
    end
  end

  describe "a register typed into text (CTRL-R)" do
    test "one line is typed; whole lines end in a line break" do
      assert Registers.insertion("a", chars("word"), :typed) == [{:insert_text, "word"}]

      assert Registers.insertion("a", lines("line"), :typed) == [
               {:insert_text, "line"},
               {:insert_text, "\n"}
             ]
    end

    test "several lines of a named register are put as they are" do
      value = chars("one\n  two")
      assert Registers.insertion("a", value, :typed) == [{:insert_register, value, false}]
      assert Registers.insertion("0", value, :typed) == [{:insert_register, value, false}]
      assert Registers.insertion("+", value, :typed) == [{:insert_register, value, false}]
    end

    test "several lines of the unnamed register are typed, line break by line break" do
      assert Registers.insertion("\"", chars("one\n  two"), :typed) ==
               [{:insert_text, "one"}, {:insert_text, "\n"}, {:insert_text, "  two"}]

      assert Registers.insertion(nil, lines("one\ntwo"), :typed) ==
               [
                 {:insert_text, "one"},
                 {:insert_text, "\n"},
                 {:insert_text, "two"},
                 {:insert_text, "\n"}
               ]
    end

    test "CTRL-R CTRL-O and CTRL-P always put, the second fixing the indent" do
      value = chars("word")
      assert Registers.insertion("a", value, :literal) == [{:insert_register, value, false}]
      assert Registers.insertion("\"", value, :fix_indent) == [{:insert_register, value, true}]
    end
  end
end
