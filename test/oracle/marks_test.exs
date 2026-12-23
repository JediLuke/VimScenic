defmodule VimScenic.Oracle.MarksTest do
  @moduledoc """
  Marks, against the real Neovim: where `m` puts them, where the editor
  puts its own (`'`, `[`, `]`, `<`, `>`, `.`, `^`), how they move when the
  text does, and what a jump to one does. Each case is typed into both
  editors, and the text, the cursor, the mode and the marks must be the
  same.

  (The generated cases of `generated_test.exs` set marks and jump to them
  too, and compare these marks after every one.)
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\n  four five\nsix\n\nseven eight\nnine"
  @marks ~w(a b c [ ] < > ' . ^ ")

  defp same(keys, text \\ @text, opts \\ []) do
    for k <- List.wrap(keys), do: assert_parity(text, k, [marks: @marks, registers: []] ++ opts)
  end

  describe "a text that was just read" do
    test "has '' and '\" on its first line, and '[ and '] on its first and last" do
      same(["", "``", "''", "j``", "jl''", "'[", "']", "`]", "G`[", "'\"", "j'\"", "`\""])
    end

    test "has no '. '^ '< and no mark a, and says so" do
      same(["'.", "'^", "'<", "'a", "`a", "'z", "d'z", "'A", "'1"])
    end

    test "a name that is no mark is an unknown mark" do
      same(["'?", "`?", "mx", "m?", "m.", "m}", "m<Esc>x", "'<Esc>x"])
    end
  end

  describe "m" do
    test "sets a mark where the cursor is, and ' and ` go to it" do
      same(["wmajj'a", "wmajj`a", "wmaG`a``", "wmaG`a''", "wmajmbGmc", "ma", "mAjmB"])
    end

    test "sets the place before the last jump, the changed text and the Visual area" do
      same([
        "wm'G''",
        "wm`G``",
        "jwm'gg``",
        "m[jm]",
        "jwm[ggm]",
        "m<jm>gv",
        "wm>jm<gv",
        "jm<kwm>gv",
        "wm<gv",
        "wm>gv"
      ])
    end
  end

  describe "a jump" do
    test "leaves '' where it started: G gg / ? n * # % { } H M L" do
      same([
        "G",
        "Ggg",
        "G''",
        "G``",
        "jG''''",
        "3G",
        "3G``",
        "2Gk3G``",
        "2G3G``",
        "2G3G``````",
        "GggG``",
        "Gj``"
      ])

      same([
        "/five<CR>",
        "/five<CR>``",
        "/five<CR>''",
        "*",
        "*``",
        "}",
        "}``",
        "}{",
        "H",
        "L",
        "M",
        "jjH``"
      ])
    end

    test "that goes nowhere, or fails, leaves '' as it was" do
      same(["gg", "jgg``", "n", "%", "wf(%``", "G``G``", "j", "jk``", "w", "5l``"])
    end

    test "g' and g` go to a mark and leave '' alone" do
      same(["wmajjg'a``", "wmajjg`a", "wmajg`a``", "jg''", "Gg``g``"])
    end

    test "to { and } is to where the paragraph motions would go" do
      same(["'{", "'}", "`}", "j`{", "5G'{", "5G`}", "d'}"])
    end

    test "to a mark whose line is gone says the mark is not set" do
      same([
        "wmaggdd`a",
        "jmaggdd'a",
        "wmaD`a",
        "wmaggdG`a",
        "Gmaggjd3j`a",
        "GmakdG`a",
        "Gmadd'a",
        "wmaxjj`a"
      ])
    end

    test "that fails leaves the cursor aiming for the column it is in" do
      same(["eG'aM", "wwG`bgg", "$j'zk"], "|\none one one one\n\n")
    end

    test "]' ]` [' and [` go to the next mark a to z and the one before" do
      for from <- ["gg", "G"], keys <- ["]'", "]`", "2]'", "9]'", "['", "[`", "2[`"] do
        same("wmajjmb3Gmc" <> from <> keys)
      end

      same([
        "]'",
        "]`",
        "w]'",
        "jw['",
        "wma]`",
        "wma0]`",
        "wma$[`",
        "wmajmbgg]'``",
        "wmajjmb3Gmcggd]'",
        "wmajjmb3Gmcggd]`"
      ])
    end
  end

  describe "a mark given to an operator" do
    test "' takes whole lines and ` up to the mark" do
      same([
        "wmajjd'a",
        "wmajjd`a",
        "wmajjy'a",
        "wmajjy`a",
        "wmajjwd`a",
        "jmakkd'a",
        "wmajjc`ax<Esc>",
        "jwmakd'a",
        "jwmakd`a"
      ])

      same(["jwmaggd`a", "wma$d`a", "wmad`a", "wmajjwv`a", "wmajjV'a"])
    end

    test "what ` deletes goes to register 1 however small" do
      for keys <- ["wwma0d`a", "wwma0\"xd`a", "wwma0dg`a", "wwma0c`ax<Esc>", "wwma0d'a"] do
        assert_parity(@text, keys, registers: ~w(" 1 - x))
      end
    end

    test "after a ` that failed, the next delete goes to register 1 too (a slip of Vim's)" do
      for keys <- [
            "d`zx",
            "<lt>`ax",
            "y`zx",
            "d`zdw",
            "d`zxx",
            "d`zxux",
            "d`z\"adw\"1p",
            "d`zwx",
            "d`z<Esc>x",
            "d`zyydw",
            "d`zvd",
            "d`zix<Esc>x",
            "d'zx",
            "`zx",
            "g`zx"
          ] do
        assert_parity(@text, keys, registers: ~w(" 1 2 - a))
      end
    end
  end

  describe "marks move with the text" do
    test "lines put in above move them down, and a deleted line takes a to z with it" do
      same([
        "wmajmbggOx<Esc>",
        "wmajmbggdd",
        "jmajmbkdd",
        "jmajmbggdj",
        "jwmaox<Esc>",
        "jwmaOx<Esc>",
        "jwmayyp",
        "jwmayyP",
        "jwmakyyp",
        "jwmakyyjp"
      ])

      same(["jwmadd", "jwmaggVGd", "jwmaggdG", "wmajdk", "wmadip", "Gmaggjd3j"])
    end

    test "what is typed or deleted in a line moves nothing" do
      same([
        "jwma0x",
        "jwma0ix<Esc>",
        "jwmaD",
        "jwma0D",
        "jwmacc<Esc>",
        "jwmaS<Esc>",
        "jwma>>",
        "jwma:s/four/4/<CR>"
      ])
    end

    test "a line break typed leaves the marks of its line and moves those below" do
      same(["jwmai<CR><Esc>", "jwmabi<CR><Esc>", "jwma0i<CR><Esc>", "jwmaA<CR><Esc>"])
    end

    test "a line joined on takes its marks to the line it is joined to" do
      same([
        "jwmakJ",
        "jwmak3J",
        "jwmajmbgg3J",
        "jwmakwvjd",
        "jwmakwd/four<CR>",
        "jmajI<BS><Esc>",
        "jmajmbi<BS><Esc>",
        "vjJ"
      ])
    end

    test "the Visual area stays on the lines it was, and '' goes with its line" do
      same([
        "vj<Esc>ggdd",
        "jvj<Esc>ggOx<Esc>",
        "Vd",
        "jVjd",
        "vjd",
        "wvjd",
        "vjc<Esc>",
        "dd",
        "dj",
        "jdk",
        "Gdd",
        "dip",
        "d}",
        "wdG",
        "jdgg"
      ])
    end
  end

  describe "undo and redo" do
    test "put back a mark a to z that the change took, and not one set since" do
      same([
        "jwmaddu",
        "jwmaggdGu",
        "wmajdku",
        "wmadipu",
        "majmbddu",
        "jmaddu`a",
        "jmaddu<C-r>",
        "jmaddu<C-r>u",
        "jmakJu",
        "jwmakJu"
      ])

      same([
        "maxjmau",
        "maxjmbu",
        "jmaddjmau",
        "jmaddjmauu",
        "wmaxu",
        "wmaggOx<Esc>u",
        "wmaggOx<Esc>jjmau",
        "wmaggOx<Esc>u<C-r>",
        "jmaxmbu",
        "jmaxjmbu<C-r>",
        "jmakJjmau"
      ])
    end

    test "put back the Visual area there was when the change was made" do
      same(["vj<Esc>ggOx<Esc>u", "vj<Esc>xjvj<Esc>u", "vj<Esc>xu", "vjdu", "vjdugv", "Vjdugvd"])
    end

    test "are jumps, and set '[ '] and '. to the lines they changed" do
      same([
        "xu",
        "jxu",
        "jxu``",
        "Gxggu",
        "Gxggu``",
        "ddu",
        "jddu",
        "jddGu``",
        "xu<C-r>",
        "jxggu<C-r>",
        "jxggu<C-r>``",
        "Gxggjuu``",
        "3Gx5Gxggu``u``"
      ])

      for at <- ["", "j", "jj", "G"],
          change <- [
            "dd",
            "dj",
            "x",
            "J",
            "oz<Esc>",
            "Oz<Esc>",
            "ccz<Esc>",
            "2ccz<Esc>",
            ">>",
            ">j",
            "guj",
            "rx"
          ] do
        same([at <> change <> "u", at <> change <> "u<C-r>"])
      end

      same([
        "ix<CR>y<Esc>u",
        "ix<CR>y<Esc>u<C-r>",
        "jA<CR>y<Esc>u<C-r>",
        "2i<CR><Esc>u",
        "cG<Esc>u",
        "c2jx<Esc>u<C-r>",
        "o<BS><Esc>u"
      ])
    end

    test "of a put: Vim keeps the place below the cursor's line for undo before it puts" do
      for at <- ["", "jj", "G"], yank <- ["yy", "yj", "y2j", "yw"], put <- ["p", "P"] do
        same([yank <> at <> put <> "u", yank <> at <> put <> "u<C-r>"], "|a\nb\nc\nd\ne\nf")
      end

      same(
        ["pu", "Pu", "jpu", "GPu", "jjyyVpu<C-r>", "jjyyVjpu<C-r>", "yyjjPjjpuu<C-r><C-r>"],
        "|a\nb\nc\nd\ne\nf"
      )
    end

    test "of a Backspace that joined the line above: the two lines, then the one typing began on" do
      same(
        [
          "ji<BS><Esc>u",
          "ji<BS><Esc>u<C-r>",
          "ja<BS><Esc>u",
          "jix<BS><BS><Esc>u",
          "jji<BS><BS><Esc>u",
          "jji<BS><BS><Esc>u<C-r>",
          "o<Esc>a<BS><Esc>u",
          "o<Esc>a<BS><Esc>o<Esc>uu",
          "jI<BS>x<Esc>u"
        ],
        "|a\nb\nc\nd"
      )
    end

    test "a redo of a step that changed nothing brings the cursor back to its line" do
      same(["xuG<C-r>", "xue<C-r>", "xuj<C-r>", ">>uG<C-r>", "jxugg<C-r>"], "|\n\n\n")
    end

    test "of a step that changed nothing" do
      same(
        ["xu", "dlu", "dhu", "Du", "xjxuu", "ddu", "dGu", "C<Esc>ddu", ">>u", "<lt>ju"],
        "|\n\n\nx"
      )

      same(["ddu", "dGu", "xu", "pu"], "|")
    end
  end

  describe "the changed text: '[ and ']" do
    test "after a yank, from its first character to its last" do
      same([
        "yy",
        "wyw",
        "jyiw",
        "yj",
        "jyk",
        "y}",
        "wy0",
        "wyb",
        "yG",
        "Gygg",
        "jyip",
        "wvey",
        "wvjy",
        "wvjoy",
        "Vjy",
        "jVky",
        "viwy"
      ])

      same(["Y", "jY", "yl", "y$", "yh", "y0", "v$y", "vy", "vjy"], "|ab\n\ncd\n")
      same(["jy0", "jyh", "jyb", "Gvy"], "|ab\ncd\n")
    end

    test "a yank into the black hole leaves them alone" do
      same(["\"_yy", "w\"_yw", "v\"_y", "v\"_Y", "ix<Esc>\"_yy"])
    end

    test "after a delete, where it began; nothing deleted leaves them alone" do
      same([
        "x",
        "3x",
        "wX",
        "D",
        "wD",
        "dd",
        "jdd",
        "wdw",
        "wde",
        "wd$",
        "wd0",
        "wjdk",
        "jwdd",
        "4GD",
        "4Gx",
        "4Gdiw"
      ])
    end

    test "after text is typed, from where it began to where Insert mode was left" do
      same([
        "ix<Esc>",
        "ixy<Esc>",
        "ione<CR><Esc>",
        "ione<CR>two<Esc>",
        "A<CR><Esc>",
        "o<Esc>",
        "O<Esc>",
        "jo<Esc>",
        "i<Esc>",
        "wi<Esc>",
        "A<Esc>",
        "jI<Esc>",
        "jIx<Esc>"
      ])

      same([
        "ix<BS><Esc>",
        "ixy<BS><Esc>",
        "wi<BS><Esc>",
        "ji<BS><Esc>",
        "wi<C-w><Esc>",
        "A<C-u><Esc>",
        "ix<Left>y<Esc>",
        "ix<Down>y<Esc>"
      ])

      same([
        "wcw<Esc>",
        "wcwx<Esc>",
        "cc<Esc>",
        "jcc<Esc>",
        "jccx<Esc>",
        "S<Esc>",
        "ws<Esc>",
        "wsx<Esc>",
        "wC<Esc>",
        "jwmaox<Esc>",
        "jwmaOx<Esc>"
      ])
    end

    test "after text is typed again by a count or by ., which goes in at once" do
      same([
        "3ix<Esc>",
        "2ofoo<Esc>",
        "ix<Esc>.",
        "wix<Esc>w.",
        "3ixy<Esc>",
        "2ia<CR>b<Esc>",
        "ione two<Esc>j."
      ])
    end

    test "after a put, the text that was put; one that fails, where the cursor is" do
      same([
        "yyp",
        "yyP",
        "yyjp",
        "yyGp",
        "yy3p",
        "ywp",
        "wywP",
        "yw3p",
        "yjp",
        "yjP",
        "wy$jp",
        "wvjyGp",
        "wvjyGP",
        "vjyp",
        "p",
        "jP"
      ])

      same(["ione<Esc>c{<Esc>p", "\"_p", "jw\"_P"], "|\n\n\n")
    end

    test "after a put over a selection, and the Visual area is then what was put" do
      same([
        "yiwjwviwp",
        "yyjVp",
        "ywjVp",
        "yyjviwp",
        "viwp",
        "Vp",
        "yyVGp",
        "yjVGp",
        "ywVGp",
        "yyjVggp",
        "wv\"_p",
        "jwv\"_p"
      ])

      same(["ddvp", "deVGp", "deVp", "yyVp", "Vp"], "|\n")
    end

    test "after a put over a selection that reached the end of its line: put after the character before" do
      # (what is put begins with a line break, so '[ is where the cursor was left)
      same(["c{ one<Esc>viwp"], "\n\n\n\na |one")
      same(["jyj$kvep", "jyj$kv$hp", "wyjGviwp", "wyj$vp"])
    end

    test "after J, the place of the join and the end of the line" do
      same(["J", "jJ", "3J", "GJ", "G3J", "4GJ", "9J"])
    end

    test "after a shift, r, ~ and the case operators" do
      same([
        ">>",
        "j>>",
        "j>j",
        "j<lt><lt>",
        "j<lt>j",
        "3>>",
        "wj>>",
        "jVj>",
        "w>_",
        "j2>_",
        "vk>",
        "4G>e"
      ])

      same([
        "wrX",
        "w3rX",
        "w3~",
        "~",
        "$~",
        "w9~",
        "g~~",
        "jg~~",
        "guiw",
        "wgUiw",
        "wviwU",
        "vj~",
        "wvj~",
        "jgU0",
        "5GgU0"
      ])
    end

    test "after :s, the lines it was given" do
      same([
        ":s/two/2/<CR>",
        ":%s/e/E/g<CR>",
        "j:s/four/4/<CR>",
        "G:1,3s/o/0/<CR>",
        ":s/zzz/y/<CR>"
      ])
    end
  end

  describe "the last change: '." do
    test "is where the last character went in or came out" do
      same([
        "x",
        "wx",
        "wD",
        "ix<Esc>",
        "wAend<Esc>",
        "ofoo<Esc>",
        "Ofoo<Esc>",
        "ione<CR>two<Esc>",
        "jcwXY<Esc>",
        "jccXY<Esc>",
        "jA<CR><Esc>"
      ])
    end

    test "after lines are joined or deleted is the line that went" do
      same(["J", "jJ", "3J", "vjd", "wvjd", "dd", "jdd", "Gdd", "ji<BS><Esc>", "A<Del><Esc>"])
    end
  end

  describe "where Insert mode was left: '^" do
    test "is where the cursor was before Escape moved it back" do
      same([
        "ix<Esc>",
        "wix<Esc>",
        "A x<Esc>",
        "ix<Esc>jiy<Esc>",
        "ix<Esc>'^",
        "ix<Esc>G`^",
        "jAx<Esc>ggdd`^",
        "i<Esc>",
        "wi<Esc>"
      ])
    end
  end

  describe "block objects" do
    test "are jumps: '' is where the cursor was" do
      same(
        ["<lt>i{", "di(", "wdi(", "$di(", "ci(x<Esc>", "vi(<Esc>", "vli(<Esc>", "dG<lt>i("],
        "|a\n\n  (b c) d\n{}\n"
      )
    end
  end
end
