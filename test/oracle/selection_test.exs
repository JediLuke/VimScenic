defmodule VimScenic.Oracle.SelectionTest do
  @moduledoc """
  The option 'selection', against the real Neovim. With `exclusive` the
  character at the later end of a selection is not part of it, and a motion
  to the last character of something leaves the cursor after that
  character; with `old` the cursor does not go past the end of a line
  while a selection is made, and a selection takes no line break.

  The same keys are typed into both editors under each value, and the
  text, the cursor, the mode, the registers, the marks and both lists must
  be the same. (The generated cases of `generated_test.exs` run the kinds
  `:visual`, `:block` and `:select` under these values too.)
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\nfour (five) six\n\n\tseven eight\nlast"
  @opts [lists: true, marks: ~w(' . [ ] < > ^), registers: ~w(a " 0 1 2 -)]

  defp same(keys, how, text \\ @text) do
    opts = Keyword.merge(@opts, set: [selection: how])
    for k <- List.wrap(keys), do: assert_parity(text, k, opts)
  end

  for how <- ~w(exclusive old inclusive) do
    describe "with 'selection' #{how}" do
      @how how

      test "operators take the selection" do
        same(
          ~w(v vd vy vld vly vlld vjd vjy v3ld vlrx vl~ vlJ vjJ vl> vlcX<Esc> vlo vlod vlohd),
          @how
        )

        same(
          ["wvbd", "wvhd", "wvhhd", "$vd", "$vhd", "$v0d", "2jvd", "2jvy", "2jvjd", "vjjd"],
          @how
        )

        same(["Vd", "Vjd", "V$d", "vGd", "vG$d", "v}d", "vl:<Esc>", "ylvlp", "yiwwvep"], @how)
      end

      test "the end of a line, and the line break" do
        same(["v$", "v$d", "v$y", "v$hd", "vj$d", "v$jd", "2jv$d", "4jv$d", "v$o", "v$od"], @how)
      end

      test "motions to the last character of something" do
        same(~w(ve vee veh vel veo veod ved vey vwd vfod vtwd v;d vecX<Esc>), @how)
        same(["v%", "jwv%d", "vg_d", "v/two<CR>d", "vnd", "ve;", "veTa", "veTad", "veFod"], @how)
        same(["vefeTo", "veTn", "vlTo", "vllTod", "veawd", "veo;d."], @how)
        same(["veofzd", "veofz", "veoFzd", "veo;d", "veoed", "veofod", "veotwd"], @how, "|one two")
      end

      test "text objects over a selection" do
        same(["viwd", "viw", "vawd", "v2iwd", "vi(d", "jwvi(", "jwva(d", "vipd", "vip"], @how)
        same(["vwi\"d", "viwi\"d", "vji\"y", "vfai\"d", "wv0i\"", "wv0i\"d", "$v0i\"d"], @how)
        same(["v0i(d", "vki(d", "jvki\"dj."], @how)
        same(["vMiw", "vMiwd", "vjiw", "vjjiw", "vGiwd"], @how, "|  \n\n  ")
      end

      test "a count before v, and gv" do
        same(["3vd", "vld.", "vlyw1vd", "vlyw1v", "vey1v", "vjly1v", "2<C-v>d", "3V"], @how)
        same(["vl<Esc>gv", "vl<Esc>gvd", "ve<Esc>gvd", "vjl<Esc>gvy", "v$<Esc>gvd"], @how)
      end

      test "a block" do
        same(
          ["<C-v>d", "<C-v>ld", "<C-v>jld", "<C-v>jly", "<C-v>jl", "<C-v>j$d", "<C-v>jlrx"],
          @how
        )

        same(["<C-v>jlIX<Esc>", "<C-v>jlAX<Esc>", "<C-v>jlcX<Esc>", "<C-v>jlo", "<C-v>jlO"], @how)
        same(["<C-v>jlOd", "l<C-v>jhd", "<C-v>jey", "<C-v>jlyGp", "3j<C-v>ld", "<C-v>$y"], @how)
        same(["x<C-v>ojP", "x<C-v>jp", "xj<C-v>kP"], @how, "o|ne one ()\n  ")

        same(
          ["yl<C-v>jjP", "ylll<C-v>jjP", "yll<C-v>jjP", "yll<C-v>jjp", "ylll<C-v>jjhP"],
          @how,
          "|abc\nd\nefg"
        )
      end

      test "A and I on a selection that is no block" do
        same(
          ["vlA X<Esc>", "vlIX<Esc>", "v$A X<Esc>", "v$AX<Esc>", "vj$AX<Esc>", "V$AX<Esc>"],
          @how
        )

        same(
          ["v$hAX<Esc>", "v$IX<Esc>", "2jv$AX<Esc>", "wv$AX<Esc>", "veAX<Esc>", "vjAX<Esc>"],
          @how
        )
      end

      test "Select mode" do
        same(["ghX<Esc>", "gh<Right>X<Esc>", "gHX<Esc>", "gH<Down>X<Esc>", "gh<Right><BS>"], @how)

        same(
          ["gh<End>X<Esc>", "g<C-h><Down><Right>X<Esc>", "gHX<Esc>j.", "gh<Right>X<Esc>w."],
          @how
        )
      end

      test "a put over a selection" do
        same(["vkp", "vkd", "vkpw.", "vky", "vkpu", "vkdp"], @how, "\n|\n\n")
        same(["vkp", "vkpw.", "vky"], @how, "a\n|b\nc\nd")
        same(["cjone<Esc>Vp", "yyVp", "yyjVp", "ylVp"], @how, "|\n")
        same(["Vp", "Vp.", "Vpu"], @how, "|\n  ")
        same(["Vp"], @how, "|")
      end

      test "a word object that fails, a put, and ." do
        same(["2g_v2iw", "2g_v2iwp", "2g_v2iwp.", "2g_v2iwp1vp", "2g_v2iwd1v"], @how, "|\none")
        same(["viw", "v2iw", "v2iw<Esc>", "viwd", "v2iwd", "ylv2iwp", "vaw", "v2aw"], @how, "\n|")
      end

      test "a put into the lines of a block that do not reach its column" do
        same(["x<C-v>kkp", "x<C-v>kkP", "x<C-v>kkd"], @how, "\n  \n\no|ne one one")
        same(["Cone<Esc><C-v>ejp", "Cone<Esc><C-v>ejd"], @how, "|  \n\n\n  ")
        same(["D<C-v>ep", "D<C-v>ed"], @how, "\n\n\nab| one.\n\n  ")
      end

      test "a put over nothing that puts nothing, and an undo of it" do
        same(["Yvp", "Yvpu", "Yvpu.", "YvPu", "Yvpu<C-r>", "vp", "vpu"], @how, "|\n\n")
        same(["Yvpu", "Yvpu<C-r>", "kYjvpu", "kYjvpu<C-r>", "kyljvpu", "kyljvPu"], @how, "a\n|\nb")
      end

      test "what is in brackets and ends with a line break" do
        same(["vi[", "vi[d", "va[", "va[d", "vi[o", "lvi[", "vi[y"], @how, "|[ one\n]")
      end

      test "a quoted string, from where the cursor was" do
        same(
          ["v2li`", "v2li`d", "v2li`d.", "vi`", "v2la`", "vli`", "v3li`", "v4li`"],
          @how,
          "`|one`"
        )

        same(
          [
            "v2li`d",
            "v3li`",
            "v3li`d",
            "v4li`d",
            "vi`i`",
            "vi`i`d",
            "va`a`d",
            "v3la`d",
            "v3li`i`d"
          ],
          @how,
          "x `|one` y `two` z"
        )
      end

      test "what a motion left of its step forward outlives an operator" do
        same(["vebd", "vebd.", "vebd1.", "vebd2.", "v2ld2vebd", "2vebd"], @how, "  (|NE)")

        same(
          ["gUi(vebd", "gUi(vebd.", "gUi(vebd2.", "gUi(vebd2vebd", "3lvebd2.", "3lvebdvle"],
          @how,
          "|  (one)"
        )

        text = "|ab cd ef gh\nab cd ef gh\nab cd ef gh"

        same(
          ["<C-v>edvled", "<C-v>ejdvled", "Veyvled", "vebdvled", "vebdvlfed", "vebdvlted"],
          @how,
          text
        )

        same(
          ["vebdvl;d", "veyvled", "ve<Esc>vled", "vebdgved", "vebd2ved", "vebd<C-v>led"],
          @how,
          text
        )

        same(
          ["vebygvled", "veb:<Esc>vled", "vebdVled", "vebdvled.", "veb~vled", "vebrxvled"],
          @how,
          text
        )

        same(
          ["vebJvled", "vebpvled", "vebcx<Esc>vled", "<C-v>eIx<Esc>vled", "veVdvled"],
          @how,
          text
        )

        same(["vebd1ved", "vebdu2ved", "vebdvl<Esc>vled", "vebovled", "veb<Esc>gved"], @how, text)
      end

      test "f and t that fail after a step back from the first column" do
        same(
          ["v3g_0fad", "v3g_0fa", "v3g_0ta<Esc>", "vj0fzd", "v3g_0Fad", "v3g_0;d"],
          @how,
          "|\n\n  "
        )

        text = "|ab cd\nef gh\n  "

        same(
          ["vej0fzd", "vejfzd", "ve$fzd", "vej0tzd", "vej0Fzd", "vej0;d", "vefzd", "veofzd"],
          @how,
          text
        )
      end

      test "the column aimed for after a find that failed and left the cursor stepped back" do
        keys = [
          "veTa<Esc>j.",
          "veTa<Esc>j",
          "veTaj",
          "veFa<Esc>j",
          "vefz<Esc>j",
          "ve;<Esc>j",
          "veTayj"
        ]

        same(
          keys ++ ["veeTz<Esc>j", "ve$Tz<Esc>j", "veTzo<Esc>j", "veTz~j"],
          @how,
          "|one one one one\n[one foo_bar]"
        )
      end

      test "the cell of a cursor on a tab in a selection" do
        keys = ["<C-v>j0kd", "<C-v>j0k<Esc>", "<C-v>j<Esc>k", "vj0k<Esc>", "$<C-v>j0k<Esc>"]
        same(keys ++ ["<C-v>jk<Esc>", "$vjk<Esc>", "<C-v>j$0k<Esc>"], @how, "|one\n\t")
      end

      test "a put over a block where the text had no lines left, or the block holds nothing" do
        same(["2D<C-v>p", "2D<C-v>P", "2D<C-v>d", "2Dvp", "2D<C-v>pu"], @how, "|\n")
        keys = ["e<C-v>lo$p", "e<C-v>lo$pu", "e<C-v>$pu", "e<C-v>lopu", "e<C-v>lo$du", "evlpu"]
        same(keys, @how, "|\n\n\none\n")
      end

      test "the capital operators take the selection as lines, and step nothing back" do
        text = "  o|ne. two three\n(one) two\nx y z"
        same(["v0eC<Esc>u.", "v0eSone<Esc>.", "v0eD.", "v0eDu.", "v0eYv0ed", "v0eXu."], @how, text)

        same(
          ["veDuvled", "veYvled", "veCx<Esc>uvled", "veIx<Esc>uvled", "veAx<Esc>uvled"],
          @how,
          text
        )

        same(
          ["ve>vled", "veJuvled", "<C-v>eDuvled", "VeDuvled", "veyvled", "v0ecx<Esc>u."],
          @how,
          text
        )
      end

      test "what is in braces when only indent stands before the closing one" do
        keys = ["vi{", "vi{d", "vi{y", "vi{o", "jvi{d", "$vi{d", "vi{c!<Esc>", "va{d", "lvi{"]
        same(keys, @how, "|one {\n  }\nx")
        same(["vi{", "vi{d", "jvi{d", "vi(", "vi(d", "3lvi(d"], @how, "|f() {\n}\nx")
        same(["vi{d", "jvi{d", "jjvi{d", "vi{i{d"], @how, "|a {\n  b\n  }")
      end

      test "a word object on a new selection takes the step back the last one left" do
        text = "|\n\n\n(one one one)\none one one one"
        keys = ["v2awe", "v2aweS<Esc>", "v2aweS<Esc>.", "v2aweS<Esc>v2aw", "v2aweS<Esc>v2awe"]
        same(keys ++ ["v2aweS<Esc>vaw", "v2aweS<Esc>viw", "v2aweS<Esc>v2iw"], @how, text)
        text = "|\n\n(one)  one\n\n\none one one"
        keys = ["v2iwf ", "v2iwf D", "v2iwf Dw.", "v2iwf Dwv2iw", "v2iwf Dwv2iwf ", "v2iwf Dwviwiw"]
        same(keys, @how, text)
      end

      test "a motion that leaves the cursor where it is goes on from the cell Vim had for it" do
        # (after a block is yanked that is the cell of the block's far corner)
        same(
          [
            "w<C-v>0Guj.",
            "w<C-v>0Gu.",
            "w<C-v>0Guj0G",
            "w<C-v>0Gu0G",
            "w<C-v>0Gyj0G",
            "w<C-v>0yj0G",
            "w<C-v>0uk0gg",
            "w<C-v>0yl0G",
            "w<C-v>0y^G",
            "w<C-v>0y0^G",
            "w<C-v>0yv0G",
            "w<C-v>0y<C-v>0G",
            "w<C-v>0yv0<Esc>G",
            "w<C-v>0y0i<Esc>G",
            "w<C-v>0yFzG",
            "w<C-v>0yhG",
            "w<C-v>0ygeG",
            "w<C-v>0ybG",
            "w<C-v>0y0|G",
            "w<C-v>0y0x0G",
            "w<C-v>0y0<C-v>y0G",
            "wv0y0G",
            "wv0yG",
            "wv0<Esc>0G",
            "wv0<Esc>G"
          ],
          @how,
          "|\tone"
        )

        same(
          [
            "lv0<Esc>0j",
            "lv0<Esc>j",
            "l<C-v>0<Esc>0j",
            "l<C-v>0y0j",
            "l<C-v>0yj",
            "l<C-v>0y0jk",
            "lv0y0j",
            "lv0<Esc>^j",
            "lv0<Esc>0ji<Esc>k",
            "l<C-v>0y0jk0j",
            "l<C-v>0yjk0j",
            "0j",
            "l0j",
            "l0jk0j",
            "l<C-v>0d0j",
            "l<C-v>0~0j",
            "lvy0j",
            "j0k",
            "jv0<Esc>0k",
            "jlv0<Esc>0k",
            "jl<C-v>0y0k"
          ],
          @how,
          "|\tone\nabcdefghijkl\n\ttwo"
        )
      end

      test "a block shifted over a line that ends before it, with the cursor on a tab" do
        same(
          ["<C-v>2j>jP", "<C-v>2j>j", "<C-v>2j<lt>j", "<C-v>2j>k"],
          @how,
          "\t|one\none\nfoo_bar\n\n\n"
        )
      end

      test "a quoted string over a selection of more than one line" do
        keys = ["}vggi\"", "}vggi\"J", "}vggi\"<Esc>", "jvki\"<Esc>", "jvka\"<Esc>", "}vgga\"d"]
        same(keys, @how, "|\"\" one\n\n")
      end

      test "J takes the lines of the selection as an operator sees them" do
        same(["veJ", "v']J", "vjJ", "vjjJ", "v3jJ"], @how, "|\n\n\n\n")
        same(["v/foo<CR>J"], @how, "|\n\n\nfoo_bar")
      end
    end
  end
end
