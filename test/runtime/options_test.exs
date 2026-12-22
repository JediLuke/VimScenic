defmodule VimScenic.Runtime.OptionsTest do
  @moduledoc """
  Options in the running editor: where their values live, what `:set`,
  `:setlocal` and `:setglobal` change, and what is done with an option that
  VimScenic has not built or that is not one of Vim's.
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.Options

  @moduletag files: %{"a.txt" => "one\n", "b.txt" => "two\n", "c.txt" => "three\n"}

  defp local(name), do: option(name)
  defp global(name), do: option(name, :global)

  describe "the defaults" do
    # an editor started with nothing configured
    @describetag options: %{}

    test "are Neovim's" do
      for {name, value} <- [
            {"tabstop", 8},
            {"shiftwidth", 8},
            {"expandtab", false},
            {"autoindent", true},
            {"scrolloff", 0},
            {"startofline", false},
            {"ignorecase", false},
            {"smartcase", false},
            {"clipboard", ""}
          ] do
        assert {name, local(name)} == {name, value}
        assert {name, global(name)} == {name, value}
      end

      assert :ok = ex("set")
      assert message() == "--- Options ---"
    end

    test "are what the editor does: an indent is a tab, eight columns wide" do
      ex("e a.txt")
      keys(">>")
      assert text() == "\tone"
      keys("A<CR>x<Esc>")
      assert text() == "\tone\n\tx"
      # the cursor is in the ninth column of the screen
      assert marked() == "\tone\n\t|x"
      keys("0i<Tab><Esc>")
      assert text() == "\tone\n\t\tx"
    end
  end

  describe ":set" do
    test "changes a buffer's option here and for buffers opened later; those open keep theirs" do
      ex("e a.txt")
      ex("e b.txt")
      assert :ok = ex("set ts=3")
      assert {local("ts"), global("ts")} == {3, 3}
      ex("b a.txt")
      assert {local("ts"), global("ts")} == {4, 3}
      ex("e c.txt")
      assert {local("ts"), global("ts")} == {3, 3}
    end

    test "changes a window's option here and for windows opened later" do
      # 'number' is one of Vim's that is not built: it is kept all the same
      ex("e a.txt")
      ex("vs")
      assert :ok = ex("set number")
      assert {local("nu"), global("nu")} == {true, true}
      keys("<C-w>h")
      assert {local("nu"), global("nu")} == {false, true}
    end

    test "leaves no local value of a global-local option behind" do
      ex("e a.txt")
      ex("setlocal so=5")
      assert {local("so"), global("so")} == {5, 2}
      ex("set so=1")
      assert {local("so"), global("so")} == {1, 1}
      # the value now follows the global one
      ex("setglobal so=7")
      assert {local("so"), global("so")} == {7, 7}
    end
  end

  describe ":setlocal and :setglobal" do
    test ":setlocal changes the value here only" do
      ex("e a.txt")
      assert :ok = ex("setlocal sw=6")
      assert {local("sw"), global("sw")} == {6, 2}
      ex("e b.txt")
      assert local("sw") == 2
      ex("b a.txt")
      assert local("sw") == 6
      keys(">>")
      assert text() == "      one"
    end

    test ":setglobal changes what buffers opened later start from, and no buffer that is open" do
      ex("e a.txt")
      assert :ok = ex("setglobal sw=6")
      assert {local("sw"), global("sw")} == {2, 6}
      keys(">>")
      assert text() == "  one"
      ex("e b.txt")
      assert local("sw") == 6
    end

    test "they list and show their own side" do
      ex("e a.txt")
      ex("setlocal ts=3")
      ex("setlocal ts?")
      assert message() == "  tabstop=3"
      ex("setglobal ts?")
      assert message() == "  tabstop=4"
      ex("setlocal")
      assert message() =~ "--- Local option values ---"
      assert message() =~ "  tabstop=3"
      ex("setglobal")
      assert message() =~ "--- Global option values ---"
      assert message() =~ "  tabstop=4"
    end
  end

  describe "a window's options" do
    test "go with the window from buffer to buffer" do
      ex("e a.txt")
      ex("setlocal so=9")
      ex("e b.txt")
      assert local("so") == 9
      ex("b a.txt")
      assert local("so") == 9
    end

    test "are copied by a split, and are then each window's own" do
      ex("e a.txt")
      ex("setlocal so=9")
      ex("vs")
      assert local("so") == 9
      ex("setlocal so=0")
      assert local("so") == 0
      keys("<C-w>h")
      assert local("so") == 9
      # a window on another buffer starts from the window it was made from too
      ex("vnew")
      assert local("so") == 9
    end

    test "the two windows on one buffer scroll by their own 'scrolloff'" do
      File.write!(Path.join(root(), "long.txt"), Enum.map_join(1..60, "\n", &"line #{&1}"))
      reset(root: root(), size: {100, 30})
      ex("e long.txt")
      ex("vs")
      ex("setlocal so=0")
      keys("L")
      {bottom, _} = cursor()
      keys("<C-w>h")
      ex("setlocal so=5")
      keys("L")
      {margin, _} = cursor()
      assert bottom - margin == 5
    end
  end

  describe "an option VimScenic has not built" do
    test "is taken, kept and given back, so a configuration that sets it goes on working" do
      assert :ok = ex("set number relativenumber textwidth=72 formatoptions=tcq listchars=tab:>-")

      for {name, shown} <- [
            {"nu", "  number"},
            {"rnu", "  relativenumber"},
            {"tw", "  textwidth=72"},
            {"fo", "  formatoptions=tcq"},
            {"lcs", "  listchars=tab:>-"}
          ] do
        ex("set #{name}?")
        assert message() == shown
      end

      ex("set")
      assert message() =~ "  textwidth=72"
    end

    test "is every option of Vim's: each can be set to its default and read back" do
      for option <- Options.all(), option.default != nil do
        assert :ok = set_option(option.name, option.default), option.name
        assert option(option.name) == option.default
      end
    end
  end

  describe "an old name" do
    test "that Neovim still takes is taken" do
      assert :ok = ex("set viminfo='50")
      ex("set shada?")
      assert message() == "  shada='50"
      # the old switches whose time has passed are options still
      assert :ok = ex("set nocompatible magic nopaste gdefault")
      # and a terminal's key codes are taken and ignored
      assert :ok = ex("set t_Co=256")
    end
  end

  describe "an option that is not Vim's" do
    test "is refused" do
      assert ex("set nosuchoption") == {:error, "E518: Unknown option: nosuchoption"}
      assert set_option("nosuchoption", 1) == {:error, "E518: Unknown option: nosuchoption"}
      assert option("nosuchoption") == nil
    end
  end

  describe "from a script" do
    test "set_option takes a value of the option's type, and refuses another" do
      assert :ok = set_option("shiftwidth", 3)
      assert option("sw") == 3
      assert :ok = set_option("expandtab", false, :local)
      assert {option("et"), option("et", :global)} == {false, true}
      assert set_option("shiftwidth", "three") == {:error, "E474: Invalid argument: shiftwidth"}
      assert set_option("tabstop", 0) == {:error, "E487: Argument must be positive: tabstop"}
      assert option("sw") == 3
    end

    test "an option that names something to call takes a function" do
      fun = fn _ -> :ok end
      assert :ok = set_option("operatorfunc", fun)
      assert option("operatorfunc") == fun
      assert :ok = set_option("operatorfunc", "MyModule.operator")
      assert option("opfunc") == "MyModule.operator"
      # one that names nothing to call does not
      assert {:error, _} = set_option("textwidth", fun)
    end

    test "an init.exs sets options for the editor it starts", %{dir: dir} do
      init = Path.join(dir, "init.exs")
      File.write!(init, ~s|set_option("shiftwidth", 5)\nset_option("ignorecase", true)\n|)
      reset(root: dir, init: init)
      eventually(fn -> option("shiftwidth") == 5 end)
      assert option("ignorecase")
      ex("e a.txt")
      keys(">>")
      assert text() == "     one"
    end
  end
end
