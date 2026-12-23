defmodule VimScenic.Oracle.JumpsTest do
  @moduledoc """
  The jump list and the change list, against the real Neovim: what puts a
  place on them, how `CTRL-O`, `CTRL-I`, `g;` and `g,` go along them, how
  the places follow the text, `gi`, and `'jumpoptions'`. Each case is
  typed into both editors, and the text, the cursor, the mode, the marks
  `'` `.` `^` and both lists (every place, and where the window is among
  them) must be the same.

  (The generated cases of `generated_test.exs` use these keys too, and
  compare both lists after every one.)
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\n  four five\nsix\n\nseven eight\nnine\nten\neleven"

  defp same(keys, text \\ @text, opts \\ []) do
    for k <- List.wrap(keys) do
      assert_parity(text, k, Keyword.merge([lists: true, marks: ~w(' . ^), registers: []], opts))
    end
  end

  describe "a text that was just read" do
    test "has no jumps and no changes, and the keys say so" do
      same(["", "<C-o>", "<C-i>", "<Tab>", "g;", "g,", "j<C-o>", "0<C-o>", "3G0<C-o>"])
    end
  end

  describe "the jump list" do
    test "a jump puts the place it was made from on the list" do
      same(["G", "Ggg", "GggG", "3G5G7G", "3Gw3G", "3G5Gw3G5G", "}}{", "3GHML", "3G%"])
    end

    test "a jump to the line the cursor is on leaves nothing" do
      same(["3G3G", "GG", "gg", "/five<CR>nN", "*<C-o>", "/e<CR>nn<C-o><C-o>"])
    end

    test "of two places on one line the later is kept" do
      same(["3G5G3G5G", "3G5G3G5G<C-o>", "3G5G3G5G<C-o><C-o>", "3G5G``", "3G5G``<C-o>"])
    end

    test "CTRL-O goes back, and the first step puts where the cursor was on the list" do
      same([
        "3G5G7G<C-o>",
        "3G5G7G<C-o><C-o>",
        "3G5G7G<C-o><C-o><C-o>",
        "3G5G7G<C-o><C-o><C-o><C-o>",
        "G<C-o>",
        "G<C-o><C-o>",
        "3G5G<C-o>``",
        "3G5Gu<C-o>"
      ])
    end

    test "CTRL-I and Tab go forward again" do
      same([
        "3G5G7G<C-o><C-o><C-i>",
        "3G5G7G<C-o><C-o><Tab>",
        "G<C-o><C-i>",
        "G<C-o><C-i><C-i>",
        "wma3G'a<C-o><C-i>"
      ])
    end

    test "a count goes that many places, or nowhere when there are not that many" do
      same([
        "3G5G7G2<C-o>",
        "3G5G7G3<C-o>",
        "3G5G7G4<C-o>",
        "3G5G7G9<C-o>",
        "3G5G7G<C-o><C-o>2<C-i>",
        "3G5G7G<C-o><C-o>9<C-i>",
        "3G5G7G2<C-o>2<C-i>",
        "3G5G7G<C-o>1<C-i>",
        "3G5G7G<C-o>3<C-i>"
      ])
    end

    test "a jump made after going back is put at the end, and the place gone from moves there" do
      same(["3G5G<C-o>7G", "3G5G<C-o><C-o>7G", "3G5G<C-o><C-o>7G<C-o>", "3G5G<C-o>3G"])
    end

    test "m' and m` are jumps made on purpose" do
      same(["3Gm'5G<C-o>", "3Gm'<C-o>", "3Gm`5G<C-o><C-o>", "3G5Gm'<C-o><C-o>"])
    end

    test "searches, marks, paragraphs and screen lines are gone back from" do
      same([
        "/e<CR>n<C-o>",
        "/e<CR>nn<C-o><C-o><C-o>",
        "*n<C-o><C-o>",
        "3G%<C-o>",
        "}}<C-o><C-o>",
        "3GH<C-o>",
        "wma3G`a<C-o>",
        "wma3G`a'a",
        "wma3Gg`a"
      ])
    end

    test "a line address is no jump" do
      same(["3G5G7G:1<CR><C-o>"])
    end

    test "after an operator and in Visual mode the keys do nothing" do
      same([
        "3Gd<C-o>",
        "3Gd<Tab>",
        "3Gy<C-o>",
        "3G5G<C-o>d<C-i>",
        "3G5Gc<C-o>x<Esc>",
        "3Gv5G<C-o>",
        "3Gv5G<C-i>",
        "3G5G7G<C-o><C-o>v<C-i>"
      ])
    end

    test "a step that goes nowhere still drops the place the cursor is on" do
      same(["<lt>i(<C-o>o<Esc>"], "|")
    end
  end

  describe "the jump list follows the text" do
    test "lines put in and taken out move the places" do
      same([
        "3G5G7Ggg2dd",
        "3G5G7Ggg2dd<C-o>",
        "3G5G7Ggg5dd",
        "3G5G7Ggg5dd<C-o>",
        "3G5G7Gggdj<C-o>",
        "3G5GggOx<Esc>",
        "3G5GggOx<Esc><C-o>",
        "3G5G7G4GJ",
        "3G5G7G4GJ<C-o>"
      ])
    end

    test "undo and redo are jumps, and move the places back" do
      same(["x3Gu", "x3Gu<C-o>", "x3Gu<C-r><C-o>", "3Gx5GuG<C-o><C-o>", "3G5G<C-o>x"])
    end

    test "a place on a line that is gone stays in the list" do
      same(["jioneone<Esc>vi(D"], "|  \n")
      same(["dG"], "  \n  \na |ab")
      same(["jione<Esc>vggRone  x<Esc>"], "\n\n|\n")
    end
  end

  describe "'jumpoptions' with stack" do
    @stack [set: [jumpoptions: "stack"]]

    test "a jump made after going back drops the places that lay ahead" do
      same(
        [
          "3G5G7G",
          "3G5G7G<C-o>",
          "3G5G7G<C-o><C-o>",
          "3G5G7G<C-o><C-o>2G",
          "3G5G7G<C-o><C-o>2G<C-o>",
          "3G5G7G<C-o><C-o>2G<C-o><C-i>",
          "3G5G7G<C-o><C-o><C-o>8G",
          "3G5G7G<C-o><C-o><C-o>8G<C-o><C-o>",
          "3G5G7G<C-o><C-o>m'",
          "3G5G7G<C-o><C-o>m'<C-o>",
          "3G5G7G<C-o><C-o><C-o>G<C-i>",
          "3G5G<C-o>3G",
          "3G5G<C-o><C-o>3G<C-o>"
        ],
        @text,
        @stack
      )
    end

    test "only a place right before its like is dropped" do
      same(
        [
          "3G5G3G5G",
          "3G5G3G5G<C-o>",
          "3G5G3G5G<C-o><C-o>",
          "3G5G3G5G<C-o><C-o><C-o>",
          "3G3G5G5G",
          "3G5G5G3G<C-o><C-o>",
          "3G5G<C-o>``",
          "3G5G<C-o><C-o>``",
          "3G5G7Ggg<C-o>dd<C-o>",
          "3G5G7G4GJ<C-o><C-o>",
          "G<C-o><C-i>"
        ],
        @text,
        @stack
      )
    end
  end

  describe "the change list" do
    test "a change puts its place on the list, and one near the last takes its place" do
      same(["x", "xxx", "xlxlx", "x$x", "x$x0x", "xjxjx", "xjxkx", "xGxggx", "xjddkx"])
    end

    test "changes far apart on one line are two places" do
      long = String.duplicate("x", 85)
      same(["A#{long}<Esc>0x", "A#{long}<Esc>0xg;"])
    end

    test "typing is one change, wherever it ends" do
      same(["ix<Esc>", "ione two<Esc>", "ione<CR>two<Esc>", "Ax<Esc>", "ix<Esc>jiy<Esc>kiz<Esc>"])
    end

    test "g; goes back and g, forward, with a count, and each says when it is at the end" do
      same([
        "xg;",
        "xg,",
        "xjxjxg;",
        "xjxjxg;g;",
        "xjxjxg;g;g;",
        "xjxjxg;g;g;g;",
        "xjxjxg;g;g,",
        "xjxjxg;g;g,g,",
        "xjxjxg;g;g,g,g,",
        "xjxjx2g;",
        "xjxjx9g;",
        "xjxjx9g;9g,",
        "xjxjxgg3g;",
        "xGxggx3g;",
        "xGxggx4g;",
        "xGxggxg;g;g;2g,",
        "xGxggxg;g;g;3g,"
      ])
    end

    test "g; is no jump, and a change made after it is put at the end" do
      same([
        "3Gxggg;``",
        "3Gxggg;<C-o>",
        "3Gxgg5Gg;g;",
        "xjxjxg;g;x",
        "xjxjxg;g;xg;",
        "3Gx5Gxggg;x",
        "3Gx5Gxggg;xg;g;"
      ])
    end

    test "after an operator g; does nothing; in Visual mode it moves the cursor" do
      same(["dg;", "xGxggxdg;", "xjxg;yg;", "xjxvg;", "xGxggxvg;", "xGxggxvg;<Esc>g;"])
    end

    test "the places follow the text, and a deleted line's place stays where the line was" do
      same([
        "xjxggOz<Esc>",
        "xjxjxggdd",
        "xjxjxggdj",
        "xjxjxgg3dd",
        "xjxjxggJ",
        "xjjxkJ",
        "xGxgg3ddg;g;",
        "3Gxggdjg;"
      ])
    end

    test "a place on a line that is gone cannot be gone to, but the window is at it" do
      same(["xGxggdGg;g;", "xGxggdGg;g;g,", "Gxkddg;", "GxkddGg;"])
      same(["2O<Esc>djg;"], "|")
      same(["djg;vd"], "\n|\n")
    end

    test "undo and redo are changes where they put the text back" do
      same(["xjxu", "xjxug;", "xjxuu", "xjxuu<C-r>", "xjxjxuug;g;", "3GxuGg;", "3GxuG<C-r>g;"])
      same(["S<CR>one<Esc>.u"], "\n\n\n|  one")
    end

    test "Insert mode entered and left with nothing typed is no change, and begins none" do
      same(["Ji<Esc>u", "Ja<Esc>u", "JA<Esc>jx", "Ji<Esc>jx"], "|\n")
      same(["xi<Esc>jx", "xjA<Esc>u", "xGi<Esc>ggu"])
    end

    test "undoing what was typed in one stay in Insert mode is one change, on its first line" do
      same(
        [
          "i<CR>one<Esc>d-2u",
          "i<CR>one<Esc>d-uu",
          "i<CR>one<Esc>dkuu",
          "i<CR>one<Esc>dduu",
          "i<CR>one<Esc>uu",
          "i<CR>one<Esc>u<C-r>",
          "oone<Esc>dGuu",
          "oone<Esc>dGu<C-r>u",
          "ix<Esc>jxuu"
        ],
        "|"
      )

      same(["jccone<CR>two<Esc>ggxGu", "j2ccone<Esc>ggxGu", "j2ccone<Esc>ggxGu<C-r>"])
    end

    test "lines changed as lines are reported below the first, then on it" do
      same(["ione<Esc>2ccone<Esc>"], "|\n\n\n\n")
      same(["oone<Esc>cggone<Esc>", "ooneone<Esc>ckone<Esc>gUU"], "|")
      same(["ione<Esc>vggcone<Esc>"], "\n|")
    end

    test "a put over every line is reported on the first line put, then below the last" do
      same(["Cone<Esc>Vp", "s<Esc>Vp"], "|  ")
      same(["Cone<Esc>Vp"], "|")
      same(["Cone<Esc>Vp"], "|one.")
      same(["cwone<Esc>Vp"], "|one")
      same(["xV/foo<CR>p"], "(foo)\n\n\n|  ")
      same(["mad'av\"ap"], "|  ")
    end
  end

  describe "where every line was deleted" do
    @marks [marks: ~w([ ] < > .)]

    test "a put over a selection is an undo step, and reports the line below the last" do
      same(
        [
          "dGV\"ap",
          "dGv\"ap",
          "dGV\"_p",
          "dGv\"_p",
          "dGV\"_P",
          "dGv\"_P",
          "dGV\"0p",
          "3dev\"_p",
          "3deV\"_p",
          "dGVp",
          "dGvp"
        ],
        "|\n\n\n",
        @marks
      )
    end

    test "undoing one says where it was" do
      same(
        ["dGV\"_pu", "dGv\"_pu", "dGV\"apu", "dGv\"apu", "dGV\"_pu<C-r>", "dGVpu", "dGvpu"],
        "|\n\n\n",
        @marks
      )
    end

    test "a text put that ends in an empty line loses that line" do
      same(
        ["vj\"aydGv\"ap", "vj\"aydGV\"ap", "vj\"aydGv\"apu", "vj\"aydGv\"aP"],
        "|one\n\nx",
        @marks
      )
    end

    test "a change there that is undone leaves a buffer with no lines again" do
      same(
        [
          "dGCone<Esc>uvp",
          "dGCone<Esc>uVp",
          "dGCone<Esc>up",
          "dGCone<Esc>uP",
          "dGCone<Esc>u<C-r>uvp",
          "dGione<Esc>udd",
          "dGione<Esc>ucc<Esc>",
          "dGione<Esc>u<C-r>Vp",
          "dGxuvp",
          "dGx.uuvp",
          "dGuvp",
          "dGu<C-r>vp",
          "dGu<C-r>uVp",
          "dGVpuVp",
          "dGvpuvp",
          "dGOone<Esc>uvp",
          "dGione<Esc>ddvp",
          "dGione<Esc>dduvp",
          "dGione<Esc>dduuvp",
          "dG3Juvp",
          "dGJvp",
          "dGione<CR><Esc>uvp",
          "dGione<Esc>xuuvp"
        ],
        "|  ",
        @marks
      )
    end

    test "J with a count and nothing to join gives the buffer a line again" do
      for keys <- ["dd3JcG<Esc>", "dd3Jdd", "dd3JVp", "dd3Ju", "dd2Jdd", "ddJdd", "ddVJdd"] do
        assert_parity("|  ", keys, registers: ~w(" 1 2 -), lists: true, marks: ~w([ ] .))
      end

      assert_parity("|  ", "dd3JcG<CR><Esc>V00{<lt>", registers: ~w(" 1 2))
    end
  end

  describe "lines put into a text that is one empty line" do
    test "take that line with them when they are undone: what was on it is forgotten" do
      marks = [marks: ~w([ ] ' . ^)]
      same(["yGpu", "yGPu", "yGpu<C-r>", "yGPu<C-r>", "yyp", "yyP", "yy3pu", "yGpyGu"], "|", marks)
      same(["yGpu", "yGpgg<C-o>u", "mayGpu", "mayGPu`a", "yGpkmajuu"], "|", marks: ~w(a ' .))
      # ... and one line with something in it is not such a text
      same(["yGpu", "yGPu", "yGpu<C-r>"], "|x", marks)
    end
  end

  describe "a stay in Insert mode that joined the line above and went on" do
    test "is undone and redone by the blocks Vim kept: marks move once for each" do
      same(
        [
          "o<BS><CR><Esc>u",
          "jo<BS><CR><Esc>u",
          "jo<BS><CR><Esc>u<C-r>",
          "jO<BS><CR>x<Esc>u",
          "jO<BS><CR>x<Esc>u<C-r>",
          "jji<BS><BS><CR><Esc>u",
          "jji<BS><BS><CR><Esc>u<C-r>",
          "ji<BS><CR><CR><Esc>u",
          "ji<BS><CR><CR><Esc>u<C-r>",
          "jix<BS><BS>y<CR>z<Esc>u",
          "jjGkki<BS><CR><Esc>u",
          "jjGkki<BS><CR><Esc>u<C-o>",
          "G''i<BS><CR><Esc>u",
          "Ggg''i<BS><CR><CR><Esc>u<C-r>u"
        ],
        "|a\nb\nc\nd",
        marks: ~w(' . [ ] ^)
      )

      same(["o<BS><CR><Esc>u", "o<Esc>a<BS><Esc>u", "o<Esc>a<BS><Esc>o<Esc>uu"], "|",
        marks: ~w(' . [ ])
      )
    end

    test "a Delete that joins two lines is a block of its own" do
      same(
        ["jA<Del><Esc>u", "jA<Del><Esc>u<C-r>", "ji<BS><Del><Esc>u", "ji<BS><Del><Esc>u<C-r>"],
        "|a\nb\nc\nd",
        marks: ~w(' . [ ] ^)
      )
    end
  end

  describe "a put that finds nothing, over a selection of nothing" do
    test "marks the place after the last character, where the cursor still is" do
      same(["vwowp", "vwowy", "vwowc", "vwow\"ap", "vwowP"], "\n\n\n|\n  ", marks: ~w([ ] < > .))
    end
  end

  describe "gi" do
    test "inserts where Insert mode was last left, or at the cursor when it never was" do
      same([
        "giy<Esc>",
        "ix<Esc>gi",
        "ix<Esc>Ggiy<Esc>",
        "ix<Esc>jjgix<Esc>",
        "ix<Esc>jjgi<Esc>g;",
        "Ax<Esc>ggjgi<Esc>",
        "ix<Left><Left>y<Esc>giz<Esc>"
      ])
    end

    test "a place that is past its line, or whose line is gone, is the nearest there is" do
      same([
        "ix<Esc>ggddgiy<Esc>",
        "A<Esc>ggdfegiy<Esc>",
        "jix<Esc>kdd2giy<Esc>",
        "ix<Esc>ddgiy<Esc>",
        "Aabc<Esc>0Dgix<Esc>",
        "ix<Esc>u3giy<Esc>"
      ])
    end

    test "a count types the text that many times, and . says it again at the cursor" do
      same(["3gix<Esc>", "ix<Esc>jjdgi.", "xGix<Esc>ggdgi."])
      same(["gione<Esc>."], "|")
    end

    test "after an operator and in Visual mode it only goes to the place" do
      same([
        "ix<Esc>dgi",
        "ix<Esc>Gygi",
        "ix<Esc>jjdgix",
        "wix<Esc>G2dgi",
        "ix<Esc>Gcgix<Esc>",
        "dgi",
        "vgi",
        "ix<Esc>Gvgi",
        "ix<Esc>GVgid",
        "ix<Esc>Gvgix",
        "wix<Esc>Gvgio",
        "ix<Esc>Gvgi<Esc>gv",
        "Gix<Esc>ggdGvgi"
      ])
    end

    test "in Visual mode the place after the last character of a line is where the selection ends" do
      same([
        "Ax<Esc>ggjvgi",
        "Ax<Esc>ggjvgid",
        "Ax<Esc>ggjvgiy",
        "Ax<Esc>ggjvgih",
        "Ax<Esc>ggjvgio",
        "Ax<Esc>ggjVgid",
        "Ax<Esc>ggvgix",
        "Ax<Esc>ggjvgic!<Esc>",
        "Ax<Esc>ggjvgi<Esc>gv",
        "Ax<Esc>ggjvgip"
      ])
    end
  end

  describe "what a failed command leaves for the next" do
    test "is cleared by a . with nothing to repeat, and by ; with nothing to find again" do
      for keys <- ["c`a.x1<Esc>vd", "<lt>`a<lt>;x"] do
        assert_parity("|  ", keys, registers: ~w(" - 1))
      end
    end
  end
end
