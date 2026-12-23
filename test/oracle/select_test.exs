defmodule VimScenic.Oracle.SelectTest do
  @moduledoc """
  Select mode, against the real Neovim: the Visual mode in which what is
  typed takes the place of the selection. How it is begun (`gh`, `gH`,
  `g CTRL-H`, CTRL-G, and `v` or a shifted cursor key when 'selectmode'
  says so), what a character, Backspace, CTRL-O and CTRL-R do in it, how
  `.` repeats what was typed, and 'keymodel'.

  Each case is typed into both editors, and the text, the cursor, the mode
  (`s`, `S`, CTRL-S, and `vs` for the one command after CTRL-O), the
  registers, the marks and both lists must be the same.
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two\nthree four\n\nfive\nlast"
  @opts [lists: true, marks: ~w(' . [ ] < > ^), registers: ~w(a " 0 1 2 -)]

  defp same(keys, opts \\ []) do
    {text, opts} = Keyword.pop(opts, :text, @text)
    for k <- List.wrap(keys), do: assert_parity(text, k, Keyword.merge(@opts, opts))
  end

  describe "beginning Select mode" do
    test "gh, gH and g CTRL-H, with a count as v, V and CTRL-V take one" do
      same(["gh", "gH", "g<C-h>", "3gh", "2gH", "2g<C-h>", "vl<Esc>gh", "gh<Right><Esc>gh"])
    end

    test "CTRL-G goes from Visual mode to Select mode and back" do
      same(["gh<C-g>", "v<C-g>", "V<C-g>", "<C-v><C-g>", "vl<C-g><C-g>", "gh<Esc>gv<C-g>"])
    end

    test "in Visual mode gh, gH and g CTRL-H are v, V and CTRL-V, into Select mode" do
      same(["vlgh", "vlgH", "Vgh", "vg<C-h>", "Vjgh<Right>", "<C-v>jlgH", "vgV", "gV"])
    end

    test "Escape and CTRL-C leave it, and gv then selects in Visual mode" do
      same(["gh<Esc>", "gh<C-c>", "gh<Right><Esc>gv", "gh<Right>X<Esc>gv", "gHX<Esc>gv"])
    end
  end

  describe "in Select mode" do
    test "a key that is no character is a command of Visual mode" do
      same(["gh<Right>", "gh<Down>", "gh<End>", "gh<Home>", "gh<Left>", "gh<Tab>", "gh<PageDown>"])

      same([
        "gh<C-v>",
        "gh<Down><Right><C-v>",
        "gh<S-Right>",
        "v<S-Right>",
        "<S-Right>",
        "w<S-Left>"
      ])

      same(["gh<C-\\><C-n>", "v<C-\\><C-n>", "v$<C-\\><C-g>j", "<C-\\><C-n>", "2<C-\\><C-n>x"])
    end

    test "a character takes the place of the selection, and is the first one typed" do
      same(["ghX", "ghX<Esc>", "gh<Right>X<Esc>", "gh<Right><Right>X<Esc>", "ghXY<Esc>"])
      same(["gh<CR><Esc>", "gh2<Esc>", "gh\"<Esc>", "gh<Space><Esc>", "ghw<Esc>", "gh$<Esc>"])
      same(["gh<End>X<Esc>", "gh<Down><End>X<Esc>", "2jghX<Esc>", "gh<Right>XY<Esc>u"])
      same(["gh<Right>X<Esc>u<C-r>", "g<C-h><Down><Right>X<Esc>"])
    end

    test "a selection of lines is changed as the characters of those lines" do
      same(["gHX<Esc>", "gH<Down>X<Esc>", "4jgHX<Esc>", "gH<Down><Down>X<Esc>", "jgH<Up>X<Esc>"])
      same(["2jgHX<Esc>", "3jgH<Down>X<Esc>", "gHX<Esc>j1v", "gh<Right>X<Esc>w1v"])
    end

    test "Backspace and Delete delete it, lines as lines" do
      same(["gh<Right><BS>", "gh<Right><Del>", "gh<Right><C-h>", "gH<BS>", "gH<Del>", "jgH<BS>"])
      same(["4jgH<BS>", "g<C-h><Down><Right><BS>", "2jgh<BS>", "2jgH<BS>"])
    end

    test "CTRL-R names the register for what is deleted" do
      same(["gh<Right><C-r>aX<Esc>", "gh<Right><C-r>a<BS>", "gh<Right><C-r>_X<Esc>"])
      same(["gh<Right><C-r>\"X<Esc>", "gH<C-r>aX<Esc>", "gh<C-r><Esc>", "gh<C-r>?X<Esc>"])
      same(["gh<Right><C-r>a<BS>jgh<Right><C-r>A<BS>"])
    end

    test "CTRL-O is Visual mode for one command" do
      same(["gh<C-o>", "gH<C-o>", "g<C-h><C-o>", "gh<C-o>l", "gh<C-o>lX<Esc>", "gh<C-o>d"])
      same(["gh<C-o>ed", "gh<C-o>iwX<Esc>", "gh<C-o><Esc>", "gh<C-o>v", "gh<C-o>V", "gh<C-o><C-g>"])
      same(["gh<C-o>2l", "gh<C-o>2lX<Esc>", "gh<C-o>\"ay", "gh<C-o>o", "gh<C-o>$X<Esc>"])
    end
  end

  describe ". after Select mode" do
    test "changes as much text again, to what was typed" do
      same(["gh<Right>X<Esc>w.", "gh<Right>XY<Esc>w.", "gHX<Esc>j.", "gH<Down>X<Esc>j."])
      same(["g<C-h><Down><Right>X<Esc>w.", "gh<Right><C-r>aX<Esc>w."])
    end

    test "deletes as much text again after Backspace" do
      same(["gh<Right><BS>w.", "gH<BS>."])
    end

    test "a selection that was in Select mode is not made again by its keys" do
      same(["v<C-g><C-g>ldw.", "gh<C-g>ldw.", "vl<C-g><C-g>dw."])
    end
  end

  describe "'keymodel'" do
    test "startsel: a shifted cursor key begins a selection and moves as the key does" do
      opts = [set: [keymodel: "startsel"]]

      same(
        ["<S-Right>", "<S-Right><S-Right>", "<S-Down>", "<S-End>", "<S-Home>", "w<S-Left>"],
        opts
      )

      same(["<S-Right>x", "<S-Right><Right>", "v<S-Right>", "<S-Right><S-Down>d", "j<S-Up>"], opts)
      same(["3<S-Right>", "<S-PageDown>"], opts)
    end

    test "stopsel: a cursor key without Shift ends the selection" do
      opts = [set: [keymodel: "startsel,stopsel"]]
      same(["<S-Right><S-Right><Left>", "v<Right>", "vl<Down>", "gh<Right>", "vll<Left>x"], opts)
      same(["v<End>", "V<Down>", "vj<Home>", "v<PageDown>", "v<C-f>", "vl<C-n>", "v2<Right>"], opts)
      same(["vl", "vlh", "v<S-Right>", "v$<Down>"], opts)
    end
  end

  describe "'selectmode'" do
    test "key: a shifted cursor key begins Select mode" do
      opts = [set: [selectmode: "key", keymodel: "startsel"]]

      same(
        ["<S-Right>", "<S-Right>X<Esc>", "<S-Right><S-Right>X<Esc>", "v", "<S-Down>X<Esc>"],
        opts
      )
    end

    test "cmd: v, V, CTRL-V and gv begin Select mode" do
      opts = [set: [selectmode: "cmd"]]

      same(
        ["v", "V", "<C-v>", "v<Right>X<Esc>", "vl<Esc>gv", "vX<Esc>", "gh", "v<C-g>", "2v"],
        opts
      )

      same(["v<Esc>gv<Right>X<Esc>"], opts)
    end

    test "all of them, with stopsel" do
      opts = [set: [selectmode: "mouse,key,cmd", keymodel: "stopsel"]]
      same(["v<Right>", "v", "gh<Down>"], opts)
    end
  end
end
