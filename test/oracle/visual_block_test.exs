defmodule VimScenic.Oracle.VisualBlockTest do
  @moduledoc """
  Blockwise Visual mode, against the real Neovim: the rectangle a
  selection is, what each operator does with it line by line, what a
  blockwise register is and how it is put, and typing into every line of a
  block. Each case is typed into both editors, and the text, the cursor,
  the mode, the registers (with their kind and width), the marks and both
  lists must be the same.

  The text has a short line, an empty line and a line with tabs, because a
  block is a matter of screen columns: its edges fall where they fall.

  (The generated cases of `generated_test.exs` make blocks too, the kind
  `:block`, with and without tabs in the text.)
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\nfour five\nsix\n\nseven eight nine\n\tten\televen\na"
  @opts [lists: true, marks: ~w(' . [ ] < > ^), registers: ~w(a " 0 1 -)]

  defp same(keys, text \\ @text, opts \\ []) do
    for k <- List.wrap(keys), do: assert_parity(text, k, Keyword.merge(@opts, opts))
  end

  describe "the selection" do
    test "CTRL-V starts it, the motions make it, and the mode says so" do
      same(["<C-v>", "l<C-v>jl", "w<C-v>jj$", "<C-v>G", "4j<C-v>jlll", "5j<C-v>l", "<C-v>3j2l"])
    end

    test "o goes to the other corner, O to the other corner of the same line" do
      same([
        "<C-v>jlo",
        "<C-v>jlO",
        "<C-v>jlOO",
        "<C-v>jloO",
        "<C-v>jlOod",
        "<C-v>jlOy",
        "vjlO",
        "VjO"
      ])
    end

    test "v, V and CTRL-V go from one kind of selection to another, and the same key ends it" do
      same([
        "<C-v>jlv",
        "<C-v>jlV",
        "<C-v>jl<C-v>",
        "vjl<C-v>",
        "Vjl<C-v>d",
        "vjl<C-v>y",
        "<C-v>jlvd"
      ])
    end

    test "gv selects the block again, as a block, to the end of every line if it was" do
      same(["l<C-v>jld<Esc>gv", "l<C-v>jl<Esc>gvd", "w<C-v>jj$<Esc>gvd", "l<C-v>jly:1<CR>gv"])
      same(["<C-v>Cone<Esc>gvd", "<C-v>$cone<Esc>gv", "<C-v>Dgv", "<C-v>$<Esc>ione<Esc>gv"], "|")
      # (the area is what it was, also where the text has got shorter)
      same(["<C-v>dgvd", "<C-v>ldgvd", "<C-v>lodgvd"], "  o|ne")
    end

    test ": takes the lines of it, and the cursor goes to where it begins" do
      same([
        "l<C-v>jl:<Esc>",
        "vjl:<Esc>",
        "wVj:<Esc>",
        "jwvk:<Esc>",
        "jwVk:<Esc>",
        "jw<C-v>kh:<Esc>"
      ])
    end
  end

  describe "a count before v, V and CTRL-V" do
    @words "|one two three four\nfive six seven\neight\n\nnine ten eleven twelve\n\tx y z\nlast line here"

    test "with no operation on a selection before, selects so many characters or lines" do
      same(["3v", "3V", "3<C-v>", "1v", "2vd", "3Vd", "4<C-v>d", "9v", "9V"], @words)
    end

    test "selects as much again as the last operation's selection held, of that kind" do
      same(
        ["vey1v", "veyw1v", "veyw2v", "veyw1vd", "wvedb1v", "wvecX<Esc>0w1vd", "vlrx3l1v"],
        @words
      )

      same(["vjy1v", "vjyjw1v", "vjly2j1v", "vjJ1v", "veyG1v", "vey5j1v", "5jvly1v"], @words)
      same(["Vjyjj1v", "Vjyjj2v", "Vyj1Vd", "veyj1V", "Vyw1v", "Vjy5j1v"], @words)

      same(
        ["l<C-v>jlyww1v", "l<C-v>jlyww2v", "l<C-v>jlyww1vd", "5jvlyj1<C-v>", "l<C-v>jlIX<Esc>w1v"],
        @words
      )
    end

    test "a selection made with $ is one to the end of the line again" do
      same(["l<C-v>jj$yj1v", "v$yj1v", "v$yj1vd"], @words)
    end
  end

  describe "gv while a selection is made" do
    test "selects the one before it, and that one is then the one remembered" do
      words = "|one two three four\nfive six seven\neight\n\nnine ten eleven twelve"
      same(["vlygv", "vly<Esc>gv", "vlywvegv", "vlywvegvgv", "vlywvegvd", "Vjy<Esc>wv$gv"], words)
      same(["l<C-v>jly3jvlgvd", "vlyjVgvy", "vegv", "veogvo", "vlywvegvgvgvy"], words)
    end
  end

  describe "a count before CTRL-V, from the cell Vim knows the cursor to be in" do
    test "on a tab that is the tab's last cell" do
      text = "|ab\tcd\nab\tcdefghijklmnop\nab\tcdefghijklmnop"
      keys = ["<C-v>lyjll1<C-v>d", "<C-v>lyjll1<C-v>", "<C-v>lyjll2<C-v>d", "<C-v>lyjf\t1<C-v>d"]
      same(keys ++ ["<C-v>lyj3|1<C-v>d", "vlyjll1vd", "<C-v>lyjlljk1<C-v>d"], text)
    end

    test "after a block is joined and the cursor ends where it was, the block's left column" do
      keys = ["x<C-v>wJ1v", "x<C-v>wJ1vJ", "x<C-v>wJ.", "x<C-v><S-Right>J.", "xvwJ1vJ"]
      same(keys ++ ["x<C-v><C-g><S-Right><C-o>J.", "x<C-v>wJ<C-v>wJ"], "  |\"one\"\n")
    end

    test "but not when lines below the joined ones are left: the cell is worked out again" do
      same(["<C-v>jbJjP", "<C-v>jbJj", "<C-v>jbJ1v"], "\n|a (\n\none")
      same(["<C-v>$Jj.", "<C-v>$Jj"], "\n\n\n|  \none\none")
      same(["<C-v>kjbJjP", "<C-v>jbJj"], "|one.\n\none one")
      same(["<C-v>eoOJj.", "<C-v>eoOJj"], "|  \none\n  \n")
      same(["<C-v>$ooJj.", "<C-v>$ooJj"], "|one\none\n  \n")
    end
  end

  describe ". after an operation on a selection" do
    @text "|one two three four\nfive six seven\neight nine\n\nten eleven twelve\n\tx y z\nlast line here\nthe end"

    test "types the keys of the selection and the operation again, where the cursor is" do
      same(["vld.", "viwdw.", "viwd.", "vedw.", "vjdj.", "Vd.", "Vjd.", "Vjdj.", "vjld2j."], @text)
      same(["l<C-v>jld.", "l<C-v>jl>.", "l<C-v>jld..", "vlojd.", "vipd.", "vapdj.", "Vjdp."], @text)
      same(["vlrxw.", "viwrx3w.", "vjJj.", "viw~w.", "viwUw.", "viwuw.", "Vj>j.", "Vj<lt>."], @text)
    end

    test "with what was typed for a change" do
      same(["viwcX<Esc>w.", "viwcX<Esc>ww.", "vecXY<Esc>j0.", "l<C-v>jlcX<Esc>jj."], @text)
      same(["l<C-v>jIX<Esc>jj.", "l<C-v>jAX<Esc>jj.", "vlcZ<Esc>l2.", "vlcZ<Esc>l2.."], @text)
    end

    test "a put over a selection is repeated too, and a yank is not" do
      same(
        ["yiwwviwpw.", "yiwwviwPw.", "vlyviwpw.", "viwyw.", "viwdwviwy.", "vy.", "viwdvly."],
        @text
      )
    end

    test "a count given to . goes before the keys, and stays there" do
      same(["viwdw2.", "viwdw3.", "vedw3.", "v2ldw.", "v3ldww.", "2vd.", "v3ld3."], @text)

      long =
        "|abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz\nsecond line of text\nthird"

      same(["vld2.", "vld2.3.", "vld2..", "vd3..", "vd3.2.", "v2ld3.", "<C-v>jld2.", "Vd2."], long)
    end

    test "with the register and the count of the operation" do
      same(["vl\"adw.", "viw\"_dw.", "viwd\"a.", "\"avld.", "vl\"ad2.", "v3>.", "Vj2>j."], @text)
    end

    test "D, X, C, S and R are repeated as the operator they stand for" do
      same(["vD.", "vDj.", "vXj.", "vCx<Esc>j.", "vSx<Esc>j.", "vRx<Esc>j.", "vlsx<Esc>w."], @text)
      same(["l<C-v>jDjj.", "l<C-v>jCx<Esc>jj.", "l<C-v>jXjj.", "l<C-v>j$Djj."], @text)
      same(["vD.", "vS<Esc>.", "vC<Esc>.", "<C-v>D."], "|\n\none")
    end

    test "an operation that fails is still the one repeated" do
      same(["vJw.", "GvJk.", "JvJw."], "|\n\n\none one")
    end

    test "a selection that keys cannot make again is one of the same size" do
      same(
        ["vlygvdw.", "vld<Esc>gvdw.", "viwd<Esc>wgvd", "vjgvdw.", "v<C-d>dgg.", "v<C-e>d."],
        @text
      )
    end

    test "a put over a selection gv made is given as much text again" do
      same(
        ["ylvl<Esc>gvpw.", "yiwwve<Esc>gvpww.", "yiwwve<Esc>gvPww.", "yiwwve<Esc>gv\"0pww."],
        @text
      )

      same(["yiwwve<Esc>gv2pww.", "ylvjgvp.", "yyVj<Esc>gvpj.", "yiwwvepw."], @text)
    end

    test "a put over a selection that was lost to its keys is repeated as the put alone" do
      same(["ylv<C-d>pgg.", "yiwwgh<Right><C-g>pw.", "yiwwv<C-g><C-g>epww."], @text)
    end

    test "a key that is no character is not typed again, but the plain cursor keys are" do
      text =
        "|one two three four five six seven eight\nnine ten eleven twelve thirteen\nx y z w v u t s r q"

      same(["v<S-Right>dw.", "v<Right>dw.", "v<S-Right><Right>dw.", "v<Right><S-Right>dw."], text)

      same(
        ["vl<BS>dw.", "vll<BS>dw.", "vl<C-h>dw.", "v<S-Down>dj.", "v<Down>dj.", "v<End>dj."],
        text
      )

      same(["v<S-End>dj.", "wv<Home>dw.", "wv<S-Home>dw.", "wwv<S-Left>dw.", "wwv<Left>dw."], text)
      same(["v<PageDown>d.", "ylv<S-Right>pw.", "ylv<Right>pw.", "v<S-Right>cx<Esc>w."], text)

      same(
        ["v<S-Right>dw2.", "<C-v><S-Right>jdw.", "V<S-Down>dj.", "v3<S-Right>dw.", "v<Space>dw."],
        text
      )

      # ('keymodel' with startsel: in a selection the key is the one without Shift)
      same(["v<S-Right>dw.", "v<S-Down>dj."], text, set: [keymodel: "startsel"])
    end

    test "a search typed while the selection is made is typed again" do
      same(
        ["v/six<CR>dw.", "v/t<CR>dw.", "v/e<CR>d.", "$v?t<CR>dG.", "v/zzz<CR>d.", "v/t<Esc>ld."],
        @text
      )
    end

    test "a command that only beeped is not typed again; one that failed otherwise is" do
      same(["v$ld.", "Gvjd.", "vhd.", "vfzd.", "vfwfzdw.", "v3jd.", "vnd.", "vjzzd."], @text)
      same(["g_<C-v>ed.", "<C-v>ljw>.", "vgga(d2."], "|one")
      same(["<C-v>ljw>."], "|  ")
      same(["vgga(d2.", "vgga(d."], "|one one\n()")
    end

    test "when a key typed again fails, the rest is dropped and the selection ends" do
      same(["vfod$.", "vjdG.", "v2jdGk.", "vtedG$."], @text)
    end

    test "undo takes the repeated operation back as one step" do
      same(["viwdu.", "viwdwu.", "viwdw.u", "viwdw.uu", "viwdw.u<C-r>"], @text)
    end
  end

  describe "leaving Visual mode" do
    test "with Escape the cursor aims for the column it is in, and no longer for the line end" do
      text = "|\nab\n\n\none"
      same(["v$<Esc>4j", "V$<Esc>4j", "v$<C-c>4j", "<C-v>$<Esc>4j", "<C-v>j$jj<Esc>j"], text)
      same(["jv$<Esc>j3j", "j<C-v>$<Esc>3j", "jV$<Esc>3j", "jv$V<Esc>3j", "4jv$<Esc>kkkj"], text)
    end

    test "with the key that began it the column aimed for stays" do
      same(["v$v4j", "<C-v>$<C-v>4j", "V$V4j", "jv$vj3j", "jlv$hv3j", "4j$vv4kj"], "|\nab\n\n\none")
    end

    test "on a tab the cell is the one last worked out" do
      text = "|\tab\n0123456789\n\nx\ty"
      same(["v<Esc>j", "vl<Esc>hj", "vlh<Esc>j", "lvh<Esc>j", "<C-v>O<Esc>j", "V<Esc>j"], text)
      same(["3jlv<Esc>k", "3jlvh<Esc>lk", "3jlvho<Esc>k", "<C-v>0<Esc>j", "<C-v>O0<Esc>j"], text)
    end

    test "O works the cell out again, also where the cursor stays" do
      same(["<C-v>O0j", "<C-v>0j", "<C-v>O0jd", "<C-v>O0jdp", "<C-v>Oj", "<C-v>O0jo"], "|\t\none")

      same(
        ["<C-v>jO0k<Esc>j", "3jl<C-v>O0k", "3jl<C-v>Okk", "3jl<C-v>lOOkk"],
        "|\tab\n0123456789\n\nx\ty"
      )
    end
  end

  describe "adding to a register with a capital" do
    test "a block stays a block, as wide as it was, and gets more lines" do
      same(["<C-v>\"ay<C-v>\"Ay", "<C-v>j\"ayl<C-v>\"Ay", "<C-v>\"ayv\"Ay"], "|ab\ncd")
      same(["<C-v>j\"ayl<C-v>j\"Ay\"ap", "<C-v>\"ayl<C-v>jl\"Ay\"ap", "<C-v>\"ayV\"Ay"], "|ab\ncd")
      same(["<C-v>\"Ac<Esc>.", "<C-v>\"ay<C-v>\"Ay", "<C-v>\"ad<C-v>\"Ad"], "|")
    end

    test "characters stay characters, whatever is added" do
      same(["v\"ayl<C-v>\"Ay", "v\"ayl<C-v>j\"Ay\"ap", "vl\"ay<C-v>j\"Ay\"aP"], "|ab\ncd")
    end
  end

  describe "a put over a selection with nothing in the register" do
    test "deletes the selection, and undo gives it back with the place below it" do
      text = "|one two\n\nab\n\nthree four five"
      same(["vpu", "Vpu", "vlpu", "Vjpu", "vjpu", "wvpu", "jvpu", "jVpu", "4jVpu", "4jvepu"], text)
      same(["jvpu<C-r>", "jVpu<C-r>", "Vpu<C-r>", "vlpu<C-r>", "GVpu", "ggVGpu", "vGpu"], text)
      same(["<C-v>jlpu", "j<C-v>pu", "j<C-v>jpu", "jvjpu", "$vjpu", "vlPu", "VPu", "jvPu"], text)
      same(["vp", "vpu", "vpu<C-r>", "Vp", "Vpu", "<C-v>pu", "vpu.", "Vnpu."], "|\n")
    end

    test "a put that fails is still what . repeats, with the count it was given" do
      same(["p2.vy.", "p2.", "p2.ylp", "p2.yl.", "\"1p.yl.", "P3.yl.."], "|  ")
    end
  end

  describe "d, x, X, D and y" do
    test "take the block out of every line, into a register that is a block" do
      same(["l<C-v>jld", "l<C-v>jjjld", "l<C-v>jjjlx", "l<C-v>jjjlX", "l<C-v>4jd", "<C-v>Gd"])

      same([
        "l<C-v>jly",
        "l<C-v>jjjly",
        "l<C-v>jjjlY",
        "<C-v>j\"ay\"aP",
        "<C-v>jl\"Ay",
        "wyiw<C-v>jl\"Ay"
      ])
    end

    test "after $ every line is taken to its end; D does that for any block" do
      same(["w<C-v>jj$d", "w<C-v>jj$y", "w<C-v>jjD", "<C-v>G$d", "l<C-v>jlD"])
    end

    test "a tab that an edge cuts is made up with spaces" do
      same([
        "5j<C-v>ld",
        "5jl<C-v>ld",
        "5jl<C-v>ly",
        "4j<C-v>jld",
        "4j<C-v>jlly",
        "5j3l<C-v>d",
        "5j<C-v>ly"
      ])
    end

    test "an empty line has nothing to give, and a block on one empty line is not deleted" do
      same(["3j<C-v>d", "3j<C-v>y", "3j<C-v>kd", "3j<C-v>jd", "3j<C-v>x"])
    end

    test "are undone and redone as one block of lines" do
      same(["l<C-v>jldu", "l<C-v>jldu<C-r>", "l<C-v>jjjldu", "w<C-v>jj$du<C-r>"])
    end

    test "the cursor goes to the upper left corner, and aims for it" do
      same(["jj<C-v>ggyjP", "<C-v>YjP"], "  \none\n  one |one")
      same(["<C-v>YjP", "<C-v>0jy", "<C-v>bjdp"], "|\tone\n  ")
      same(["<C-v>loeYjP"], "\n\n| \none\n")
    end
  end

  describe "p and P of a block" do
    test "put it as a block, at the cursor's column, on the lines from the cursor's down" do
      same([
        "l<C-v>jlyP",
        "l<C-v>jlyp",
        "l<C-v>jlyjjp",
        "l<C-v>jly3p",
        "l<C-v>jlyjj5lp",
        "l<C-v>jlyPu"
      ])
    end

    test "make short lines longer with spaces, and add lines where the text ends" do
      same([
        "l<C-v>jlyGp",
        "l<C-v>jlyGP",
        "l<C-v>jjjy$p",
        "w<C-v>jj$yGp",
        "w<C-v>jj$y0P",
        "<C-v>jly3jp"
      ])

      same(["2D<C-v>ggdjP"], "\n\n\n|\n")
    end

    test "split a tab the column falls in" do
      same(["4j<C-v>jllyP", "5jl<C-v>lyP", "5jl<C-v>lyp", "l<C-v>jly5jp", "l<C-v>jly5jlp"])
    end

    test "an empty block is put too, and is a change" do
      same(["<C-v>Yp", "<C-v>cone<Esc>p", "<C-v>c<Esc>3p", "<C-v>Y3p"], "|")
      same(["<C-v>c<Esc>3p"], "|\n\n")
    end
  end

  describe "zy, zp and zP" do
    @ragged "|ab  cd\nefg\nh i jkl\n\n\tx y"

    test "zy yanks a block without the white space at the end of its lines" do
      same(
        ["<C-v>jj3lzy", "<C-v>jj3ly", "<C-v>4j$zy", "4j<C-v>lzy", "vlzy", "Vjzy", "zyw", "zyy"],
        @ragged
      )
    end

    test "zp and zP put a block without spaces after its lines" do
      same(
        ["<C-v>jj3lzyGzp", "<C-v>jj3lzyGzP", "<C-v>jj3lyGzp", "<C-v>jj3lyGp", "<C-v>jj3ly$zp"],
        @ragged
      )

      same(["l<C-v>jlly3lzP", "<C-v>jj3lzyG2zp", "<C-v>jj3lzy$p"], @ragged)
    end

    test "any other text they put as p and P do, over a selection too" do
      same(["yiwzp", "yyzp", "yyzP", "ywzP", "2zp", "zp", "zP"], @ragged)
      same(["<C-v>jlyjvlzp", "<C-v>jlyjVzp", "<C-v>jly<C-v>jlzp"], @ragged)
    end
  end

  describe "the column the cursor aims for after a yank" do
    test "of a block whose corner is a tab" do
      same(["<C-v>kYj.", "<C-v>kYj", "<C-v>kyj", "<C-v>kykj", "<C-v>lkyj"], "\n\n\t\n|  ")
      same(["e<C-v>eggYjP", "e<C-v>eggYj", "e<C-v>eggyj", "<C-v>eyj", "<C-v>lyj"], "|\tone\n  ")
    end

    test "of lines, when the cursor was at the selection's upper end already" do
      same(["v2GYj.", "v2GYj", "v2Gyj", "V2GYj", "vkoYj", "vkYj", "$vkoYj"], "\n  \none\n\non|e")
    end

    test "of more lines than 'report', from after the end of a line: the cursor aims for there" do
      keys = [
        "vkkkyj",
        "v3kyjj",
        "v3k\"ayj",
        "V3kyj",
        "<C-v>3kyj",
        "v3kYj",
        "v3kJj",
        "v3k~j",
        "v3kUj"
      ]

      same(keys, "  \none\none\non|e\none")
      same(["vkkyj", "Vkkyj", "<C-v>kkyj", "vkkYj", "vkkyjj"], "  \none\non|e\none")
      same(["v4k$yj", "V4k$yj", "<C-v>4k$yj", "v4k$Yj", "v4kyj"], "ab\none two\nx\nx\n|x")
    end

    test "of no more lines than that: the cursor aims for where it comes to" do
      same(["vkyj", "vkYj", "Vkyj", "<C-v>kyj", "vkyjj", "vk<Esc>j"], "  \non|e\none")
      same(["vk$yj", "Vk$yj", "<C-v>k$yj"], "ab\n|one two")
    end

    test "of a cursor sent to a screen column inside a tab: the cell is worked out again" do
      same(["<C-v>gg0jggd", "<C-v>gg0j", "<C-v>0jd", "<C-v>jggyj", "<C-v>jkd", "vgg0j"], "|\t\n  ")
      keys = ["<C-v>OyjP", "<C-v>Oyj", "<C-v>yjP", "<C-v>oyjP", "<C-v>O<Esc>j", "<C-v>jOkyj"]
      same(keys ++ ["<C-v>jOyj", "<C-v>OOyj", "vOyj"], "|\t\none")

      same(
        ["<C-v>jOyj", "<C-v>jOkyj", "<C-v>jjOyj", "<C-v>jjOkkyj", "<C-v>jlOyj", "<C-v>jlOOyj"],
        "a|\tb\nabcdefghijklm\n\tx"
      )
    end

    test "after a case operator that changed nothing, as after a yank" do
      text = "|\t() one  one\n  one one.\n\t(x"
      same(["<C-v>lo~jP", "<C-v>lo~j", "<C-v>l~j", "<C-v>loUj", "<C-v>llo~j", "<C-v>lllo~j"], text)
      same(["v~j", "vlo~j", "V~j", "<C-v>~j", "<C-v>O~j", "<C-v>jlo~j", "<C-v>log~j"], text)
      same(["2j<C-v>kk~j", "2j<C-v>kkl~j", "2jvkk~j", "2jVkk~j", "<C-v>lorxj", "<C-v>lo~.j"], text)
    end

    test "after an undo that leaves the cursor where it was, on a tab the change had taken" do
      keys = ["xuk", "lxuk", "ia<Esc>uk", "aq<Esc>uk", "xu<C-r>uk", "rauk", "~uk", "sq<Esc>uk"]
      same(keys ++ ["rau<C-v>k<Esc>", "xu.uk", "raurbuk", "Xuk"], "abcdefghijklmnop\nx|\ty")
      same(["rau<C-v>gg<Esc>", "rauk", "xuk"], "  \n|\t")
    end

    test "after lines are put over the last lines, with the cursor back where it was" do
      keys = ["yyVLpVLpVL", "yyVLpVLpVLp", "cca<Esc>VLp.", "yyVLp..", "yyVLpVLp", "yyVGpVGpk"]
      same(keys, "\n\n\n|  one")
    end

    test "of a block whose upper left corner is a tab, from either end" do
      text = "\tone\nabcdefghijkl\nabcdefghijkl\nabcdefghijkl"
      same(["<C-v>jlyj", "<C-v>jjlyj", "<C-v>jlOyj", "<C-v>jloyj", "<C-v>jjloyj"], "|" <> text)

      same(
        ["<C-v>kyj", "<C-v>jkkyj", "<C-v>jokkyj", "<C-v>klyj", "<C-v>kOyj", "<C-v>jokkOyj"],
        String.replace(text, "\na", "\na|", global: false)
      )
    end
  end

  describe "a put of no text" do
    test "from the black hole register: the cursor then aims for the column it is in" do
      same(["2$\"_pvD", "2$vD", "2$\"_p", "$\"_pj", "$\"_pk", "$\"_Pk", "2$\"_pk"], "|  \n")
      same(["$\"_p<C-v>Gd", "$\"_p<C-v>G", "$\"_pG"], "|  ")
      same(["$\"_pj", "$\"_pjk", "$j\"_pk", "$v\"_pj", "$vh\"_pj"], "|abcdef\nab")
    end
  end

  describe "a redo after an operation on a block" do
    test "puts the cursor by the lines the block kept, changed or not" do
      keys = ["yy<C-v>jpu<C-r>", "yy<C-v>jjpu<C-r>", "yy<C-v>pu<C-r>", "yy<C-v>jPu<C-r>"]
      more = ["yyj<C-v>jpu<C-r>", "yyjj<C-v>kpu<C-r>", "yyG<C-v>kpu<C-r>", "yy<C-v>jpu<C-r>u<C-r>"]

      ops = [
        "<C-v>jdu<C-r>",
        "j<C-v>jdu<C-r>",
        "<C-v>j~u<C-r>",
        "j<C-v>jrxu<C-r>",
        "jl<C-v>jl>u<C-r>"
      ]

      same(keys ++ more ++ ops ++ ["S<Esc><C-v>jpu<C-r>"], "|\n\n\n\n")
      same(keys ++ more ++ ops, "|one two\nthree four\n\nfive six\nseven")
    end
  end

  describe "> and < over a line that ends before the block" do
    test "leave the cursor in the first cell of a tab it is on" do
      text = "\t|one\none\nfoo_bar\n\n\n"
      same(["<C-v>2j>j", "<C-v>2j>", "<C-v>2j<lt>j", "<C-v>j>j", "<C-v>jj$>j", "l<C-v>2j>j"], text)
    end
  end

  describe "a put over a selection" do
    @abc "|abcd\nefgh\nijkl\nmnop\n"

    test "of lines over a selection by characters: marks below go down past the split" do
      # (also marks left on lines that are gone, as the change list's are
      # when every line was put over; and where the text had no lines the
      # empty line left below is deleted with no mark moved for it)
      one = [
        "V}iwp.",
        "V}iwpViwp",
        "V}iwp.u",
        "V}iwp..",
        "V}iwpViwpu",
        "Vpviwp",
        "Vpvp",
        "Vpvpu",
        "Vpv$p",
        "VpvP",
        "Vpvpp",
        "Vpvpvp",
        "Vpvp.",
        "VdvP",
        "Vdvp",
        "yyVdvp",
        "yyVdvpu",
        "yyvp",
        "yyvlp",
        "yyv$p",
        "Vyvp"
      ]

      more = [
        "VGpviwp",
        "VGpvp",
        "jmaggVGpvp",
        "jmaGmbggVGpvp",
        "VGpvpu",
        "VGp.",
        "GmaggVGpvp`a",
        "VGpvpg;",
        "VGpvpg;g;",
        "jVjpggvp",
        "yyjvp",
        "yyGvp",
        "yyGv$p",
        "jmajmbggyyjvlp",
        "yyjviwp",
        "yyGmajmbkvp",
        "VGygg<C-v>jp",
        "yyjv$p",
        "jmaggyyjv$p"
      ]

      marks = [marks: ~w(a b ' . [ ] < > ^)]
      same(one ++ ["Vpvpu<C-r>", "V}iwpViwpu<C-r>"], "|one", marks)
      same(one ++ more, "|one two\nthree\nfour five", marks)
    end

    test "of a block: lines go below it or above it, a block goes where it was" do
      same(
        ["yyl<C-v>jlp", "yyl<C-v>jlP", "yjl<C-v>jlp", "l<C-v>jly<C-v>jlp", "l<C-v>jlyG<C-v>p"],
        @abc
      )

      same(["l<C-v>jlyj<C-v>jjlP", "yyl<C-v>jlpu", "yyjl<C-v>klp"], @abc)
    end

    test "of a block: one line of characters goes into every line of it" do
      same(["yll<C-v>jlp", "yll<C-v>jlP", "yll<C-v>jl3p", "y2ll<C-v>jjlp", "yll<C-v>jj$p"], @abc)

      same(
        ["yiwl<C-v>jl\"0p", "yll<C-v>jlpgv", "yll<C-v>jlpu", "yll<C-v>jlpu<C-r>", "y$l<C-v>jjlp"],
        @abc
      )
    end

    test "of a block on an empty line, or with nothing to put" do
      same(["4j<C-v>p", "yl4j<C-v>p", "yl4jk<C-v>jp", "ylGk$<C-v>jp", "<C-v>pu", "<C-v>jpu"], @abc)
      same(["<C-v>\"_p"], " | ")
      same(["S<Esc><C-v>P", "Cone<Esc><C-v>p"], "|  ")
    end

    test "of characters or lines: a block is put as a block, or as lines" do
      same(
        ["l<C-v>jly2lvlp", "l<C-v>jly2lvjp", "l<C-v>jlyjVp", "l<C-v>jlyjVP", "l<C-v>jlyjVpu"],
        @abc
      )
    end
  end

  describe "~, u and U" do
    test "gu, gU and g~ are the same operators on a selection" do
      keys = ["vlgU", "vlgu", "vlg~", "Vg~", "<C-v>jlgU", "vjgU.", "vlgUw.", "vlg~j."]
      same(keys, "o|ne Two\nthree\nfour")
    end

    test "change the case of the block on every line" do
      same([
        "l<C-v>jl~",
        "l<C-v>jjjlU",
        "l<C-v>jlu",
        "w<C-v>jj$~",
        "5j<C-v>l~",
        "5jl<C-v>jU",
        "l<C-v>jl~u"
      ])
    end
  end

  describe "r" do
    test "fills the block with one character, and splits a tab an edge cuts" do
      same([
        "l<C-v>jlrx",
        "l<C-v>jjjlrx",
        "w<C-v>jj$rx",
        "5j<C-v>lrx",
        "5jl<C-v>lrx",
        "5jl<C-v>llrx"
      ])

      same(["l<C-v>jlr<Space>", "l<C-v>jlrxu", "l<C-v>jlr<Tab>"])
    end

    test "with Enter breaks every line where the block was" do
      same(["l<C-v>jlr<CR>", "l<C-v>jjjlr<CR>"])
    end

    test "over any other selection replaces every character, and keeps the line breaks" do
      same(["vjlrx", "Vjrx", "vjrx", "3jvjrx", "vlr<CR>", "wviwrx", "vrx", "v$rx"])
    end
  end

  describe "> and <" do
    test "shift the text from the block's left edge on, and leave what is before it" do
      same(["l<C-v>jl>", "l<C-v>jj2>", "l<C-v>jjj>", "w<C-v>jj$>", "l<C-v>jl>u", "4l<C-v>jjj>"])
      same(["l<C-v>jl<lt>", "4j5l<C-v>jl>", "x<C-v>G2>"])
    end

    test "make the white space of tabs and spaces again" do
      same(["5j<C-v>l>", "5jl<C-v>l>", "5jl<C-v>l<lt>", "5jll<C-v>l<lt>", "4j5l<C-v>jjl>"])
      same(["l<C-v>jl>", "4l<C-v>j>", "5j<C-v>>"], @text, set: [expandtab: false])
    end

    test "< takes no more than the white space the block begins with" do
      same(["3l<C-v>j<lt>", "4l<C-v>jj3<lt>", "<C-v>j<lt>"], "|one    two\n  three  four\n\tfive")
    end
  end

  describe "J" do
    test "made from below over a tab, undone and redone: the cursor keeps its screen column" do
      keys = ["G<C-v>ggJu<C-r>", "GvggJu<C-r>", "jlvkJu<C-r>", "j$vkJu<C-r>", "jVkJu<C-r>"]
      same(keys ++ ["vjJu<C-r>", "GvggJu<C-r>u<C-r>"], "|\n\tab ")
      same(keys, "|x\n\tab ")
      same(keys, "|\n  ab ")
      same(keys, "|\n\tab\nc")
    end

    test "joins the lines of the block" do
      same(["l<C-v>jlJ", "l<C-v>jjlJ", "<C-v>J", "<C-v>GJ"])
    end
  end

  describe "c, s and C" do
    test "delete the block and type the same text into every line of it" do
      same([
        "l<C-v>jlcX<Esc>",
        "l<C-v>jjjlcXY<Esc>",
        "l<C-v>jjjlsXY<Esc>",
        "5j<C-v>jlcX<Esc>",
        "5jl<C-v>jlcX<Esc>"
      ])
    end

    test "C changes every line to its end, and S and R change the lines whole" do
      same([
        "w<C-v>jj$cX<Esc>",
        "w<C-v>jjCX<Esc>",
        "l<C-v>jlC<Esc>",
        "l<C-v>jlSX<Esc>",
        "l<C-v>jlRX<Esc>"
      ])
    end

    test "with nothing typed only delete; on an empty line they still type" do
      same(["l<C-v>jlc<Esc>", "3j<C-v>cX<Esc>", "3j<C-v>jcX<Esc>", "3jk<C-v>jjcX<Esc>"])
    end

    test "are one undo step, given back as the lines the delete kept" do
      same(["l<C-v>jlcX<Esc>u", "l<C-v>jlcX<Esc>u<C-r>", "l<C-v>jjjlcXY<Esc>u<C-r>"])
      same(["<C-v>jcone<Esc>u<C-r>", "<C-v>Gcone<Esc>u<C-r>", "<C-v>jcone<Esc>u"], "|\n\n\n")
    end
  end

  describe "I and A" do
    test "type at the block's left edge, or after its right edge, on every line" do
      same([
        "l<C-v>jlIX<Esc>",
        "l<C-v>jjjlIXY<Esc>",
        "l<C-v>jjjlAXY<Esc>",
        "4l<C-v>jjjAX<Esc>",
        "4l<C-v>jjjIX<Esc>"
      ])

      same(["ll<C-v>jjjkAX<Esc>", "l<C-v>jjIX<BS>Y<Esc>", "l<C-v>jlI<Esc>", "l<C-v>jlA<Esc>"])
    end

    test "I leaves a line that ends before the block; A makes it longer with spaces" do
      same([
        "4l<C-v>jjIX<Esc>",
        "4l<C-v>jjAX<Esc>",
        "3j<C-v>jIX<Esc>",
        "3j<C-v>jAX<Esc>",
        "3jk<C-v>jjAX<Esc>"
      ])

      same(["jj<C-v>ggA<Esc>"], "\n\n | ")
    end

    test "after $ A types at the end of every line, however long" do
      same(["w<C-v>jj$AX<Esc>", "w<C-v>jj$IX<Esc>", "<C-v>G$A;<Esc>"])
    end

    test "a tab that the edge cuts gives way to spaces around what is typed" do
      same([
        "5j<C-v>jlIX<Esc>",
        "5jl<C-v>jlIX<Esc>",
        "5jl<C-v>jlAX<Esc>",
        "5j<C-v>jAX<Esc>",
        "4j3l<C-v>jIX<Esc>"
      ])

      same(["<C-v>GA<Esc>"], "|\n\n\n\tone")
    end

    test "are one undo step: the line typed in, and then the other lines" do
      same(["l<C-v>jlIX<Esc>u", "l<C-v>jlAX<Esc>u<C-r>", "l<C-v>jjjlIXY<Esc>u<C-r>"])
      same(["<C-v>Ione<Esc>", "<C-v>Ione<Esc>u", "<C-v>jIone<Esc>u", "<C-v>jAone<Esc>u"], "|\n")
    end

    test "on a selection that is no block type before its first line, and at its end" do
      same([
        "vjIX<Esc>",
        "vjAX<Esc>",
        "VjIX<Esc>",
        "VjAX<Esc>",
        "wvjhIX<Esc>",
        "jwvkIX<Esc>",
        "jwVkIX<Esc>"
      ])

      same([
        "vjlAX<Esc>",
        "jvkAX<Esc>",
        "jwVkAX<Esc>",
        "wvlAX<Esc>",
        "wvAX<Esc>",
        "wVAX<Esc>",
        "3jvAX<Esc>"
      ])
    end
  end
end
