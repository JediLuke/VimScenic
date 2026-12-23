defmodule VimScenic.Runtime.ExNamesTest do
  @moduledoc """
  How a name on the command line finds its command: Vim's commands by any of
  their abbreviations, the editor's own by their capitalised names, and what
  is said of a command that is neither or is not built yet.
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.Ex.Table
  alias VimScenic.Runtime.{Commands, Workspace}

  @moduletag files: %{"a.txt" => "one two\nthree\n", "b.txt" => "bee\n", "c.txt" => "sea\n"}

  describe "one of Vim's commands" do
    test "answers to every abbreviation between its shortest and its full name", %{dir: dir} do
      ex("e a.txt")

      for typed <- ~w(w wr wri writ write) do
        keys("x")
        assert :ok = ex(typed), ":#{typed}"
        refute pane().dirty
      end

      assert File.read!(Path.join(dir, "a.txt")) == "wo\nthree\n"
    end

    test "is never taken for another that begins the same way" do
      ex("e a.txt")
      # :s is :substitute; :sus is :suspend, which is not here
      assert :ok = ex("su/one/1/")
      assert text() == "1 two\nthree"
      assert ex("sus") == {:error, "E319: The command is not available in this version: sus"}
      assert text() == "1 two\nthree"
    end

    test "that is not built says so, whatever it is, and does nothing" do
      ex("e a.txt")

      for line <- ["!ls", "&", "&&", ">", "2,3<", "~", "=", "#", "normal dd", "g/one/d", "t0"] do
        assert ex(line) == {:error, "E319: The command is not available in this version: #{line}"}
      end

      assert text() == "one two\nthree"
      refute pane().dirty
    end

    test "every one of them is either built or says it is not" do
      {registered, own} =
        Workspace.read(fn s -> Enum.split_with(Map.keys(s.ex), &Table.command?/1) end)

      assert registered != []
      # the editor's own names all begin with a capital, and none is Vim's
      for name <- own, do: assert(name =~ ~r/^[A-Z][A-Za-z0-9]*$/)

      for {full, short} <- Table.all(), full not in registered, typed <- Enum.uniq([short, full]) do
        assert {:error, "E319: " <> _} = ex(typed), ":#{typed} was taken for something"
      end
    end

    test "a line that names no command is an error" do
      assert ex("frobnicate") == {:error, "E492: Not an editor command: frobnicate"}
      assert ex("(") == {:error, "E492: Not an editor command: ("}
      assert ex("1;2d") == {:error, "E492: Not an editor command: 1;2d"}
    end
  end

  describe "an address" do
    test "may be a sign alone, which is one line" do
      ex("e a.txt")
      assert :ok = ex("+")
      assert cursor() == {2, 1}
      assert :ok = ex("-")
      assert cursor() == {1, 1}
    end

    test "that names a mark is the mark's line; one that names a pattern is refused until those are built" do
      ex("e a.txt")
      assert ex("'a") == {:error, "E20: Mark not set"}
      keys("jmagg")
      assert :ok = ex("'a")
      assert cursor() == {2, 1}
      keys("gg")
      assert ex("/three/") == {:error, "A pattern as a line address is not in this version"}
      assert ex("?one?d") == {:error, "A pattern as a line address is not in this version"}
      assert cursor() == {1, 1}
      assert text() == "one two\nthree"
    end

    test "'<,'> with no selection ever made names no lines" do
      ex("e a.txt")
      assert ex("'<,'>s/o/0/") == {:error, "E20: Mark not set"}
      keys("Vj<Esc>")
      assert :ok = ex("'<,'>s/o/0/")
      assert text() == "0ne two\nthree"
      # `*` is the same range
      assert :ok = ex("*s/e/E/")
      assert text() == "0nE two\nthrEe"
    end
  end

  describe "one of the editor's own commands" do
    test "begins with a capital, and its old name is not a command" do
      assert :ok = ex("Tree")
      assert Enum.any?(panes(), &(&1.kind == :list))
      assert :ok = ex("Tree")
      assert ex("tree") == {:error, "E492: Not an editor command: tree"}
    end

    test "answers to any beginning that could be no other command" do
      assert :ok = ex("Tr")
      assert Enum.any?(panes(), &(&1.kind == :list))
      assert :ok = ex("Tre")
      refute Enum.any?(panes(), &(&1.kind == :list))
      # :Re could be :Reveal or :Replace
      assert ex("Re") == {:error, "E464: Ambiguous use of user-defined command: Re"}
      assert ex("Zzz") == {:error, "E492: Not an editor command: Zzz"}
    end

    test "a name Vim has is Vim's: :files lists buffers, :diff is not the differ" do
      ex("e a.txt")
      assert :ok = ex("files")
      assert message() =~ ~s("a.txt")
      # :diff is short for :diffupdate
      assert ex("diff") == {:error, "E319: The command is not available in this version: diff"}
      assert ex("lg") == {:error, "E319: The command is not available in this version: lg"}
    end
  end

  describe "a command's Ex names" do
    test "are Vim's full names or capitalised ones, and nothing else" do
      assert Commands.ex_name("write") == :ok
      assert Commands.ex_name("Tree") == :ok
      assert Commands.ex_name("Tree2") == :ok

      assert Commands.ex_name("w") ==
               {:error, ":w is short for Vim's :write; give the full name, or a name of your own"}

      assert {:error, "E183: " <> _} = Commands.ex_name("date")
      assert {:error, "E183: " <> _} = Commands.ex_name("My-Command")
    end

    test "a command from init.exs with a lower-case name is refused, and says why" do
      assert {:error, "E183: User defined commands must start with an uppercase letter: shout"} =
               define_command("demo.shout", "Shout", fn _ -> :ok end, ex: ["shout"])

      refute Enum.any?(commands(), &(&1.name == "demo.shout"))
      assert :ok = define_command("demo.shout", "Shout", fn _ -> :ok end, ex: ["Shout"])
      assert Enum.any?(commands(), &(&1.name == "demo.shout"))
    end

    test "are shown as Vim's manual writes them" do
      assert Commands.ex_shown("write") == ":w[rite]"
      assert Commands.ex_shown("wq") == ":wq"
      assert Commands.ex_shown("Tree") == ":Tree"
      # beside a menu item: the short form, unless it saves next to nothing
      assert Commands.ex_short("write") == ":w"
      assert Commands.ex_short("qall") == ":qa"
      assert Commands.ex_short("enew") == ":enew"
      assert Commands.ex_short("close") == ":close"
      assert Commands.ex_short("LiveGrep") == ":LiveGrep"
    end
  end

  describe ":bd" do
    test "with a number or a name closes that buffer and leaves this one" do
      ex("e a.txt")
      ex("e b.txt")
      ex("e c.txt")
      [a, b, _c] = for doc <- VimScenic.API.buffers(), do: doc.id

      assert :ok = ex("bd #{a}")
      assert pane().name == "c.txt"
      assert Enum.map(VimScenic.API.buffers(), & &1.name) == ["b.txt", "c.txt"]

      assert :ok = ex("bd b.txt")
      assert pane().name == "c.txt"
      assert Enum.map(VimScenic.API.buffers(), & &1.name) == ["c.txt"]
      refute b in Enum.map(VimScenic.API.buffers(), & &1.id)

      assert ex("bd 99") == {:error, "No buffer matches 99"}
      assert ex("bd nosuch") == {:error, "No buffer matches nosuch"}
    end

    test "refuses a buffer with unsaved changes unless forced" do
      ex("e a.txt")
      keys("x")
      ex("e b.txt")
      assert {:error, "No write since last change" <> _} = ex("bd a.txt")
      assert :ok = ex("bd! a.txt")
      assert Enum.map(VimScenic.API.buffers(), & &1.name) == ["b.txt"]
    end
  end

  describe ":new and :vnew" do
    test "open a pane with an empty buffer in it" do
      ex("e a.txt")
      assert :ok = ex("new")
      assert length(panes()) == 2
      assert pane().name == "[No Name]"
      assert text() == ""
      assert :ok = ex("vnew")
      assert length(panes()) == 3
      assert pane().name == "[No Name]"
      # the file is still shown where it was
      assert Enum.any?(panes(), &(&1.name == "a.txt"))
    end

    test "with a name, open that file in the new pane" do
      ex("e a.txt")
      assert :ok = ex("vne b.txt")
      assert pane().name == "b.txt"
      assert length(panes()) == 2
    end
  end

  describe ":s" do
    test "with the n flag counts the matches and changes nothing" do
      ex("e a.txt")
      assert :ok = ex("%s/t/T/gn")
      assert message() == "2 matches on 2 lines"
      assert text() == "one two\nthree"
      refute pane().dirty
    end

    test "refuses the flags it does not have, and makes no change" do
      ex("e a.txt")
      assert ex("s/one/1/c") == {:error, "The c flag of :s is not in this version"}
      assert ex("sg") == {:error, "Repeating the last substitute is not in this version"}
      assert text() == "one two\nthree"
    end

    test "keeps white space at the end of what it is given" do
      ex("e a.txt")
      keys(":s/one/1 <CR>")
      assert text() == "1  two\nthree"
    end
  end
end
