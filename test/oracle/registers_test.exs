defmodule VimScenic.Oracle.RegistersTest do
  @moduledoc """
  The registers, against the real Neovim: which of them a yank, a delete
  and a change fill, what a put takes from each, and what CTRL-R types of
  one. Each case is typed into both editors, and the text, the cursor, the
  mode and the registers named must be the same.

  (The generated cases of `generated_test.exs` name registers too, and
  compare `""`, `"-`, `"0` to `"9` and `"a` to `"z` after every one.)
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\nfour five six\nseven eight\nnine ten"
  @regs ~w(" 0 1 2 3 4 - a b)

  defp same(keys, text \\ @text, opts \\ []) do
    for k <- List.wrap(keys), do: assert_parity(text, k, [registers: @regs] ++ opts)
  end

  describe "a yank" do
    test "fills \"0, or the register it names, and that one is the unnamed register" do
      same([
        "yw",
        "yy",
        ~s("ayw),
        ~s("ayy),
        ~s(""yw),
        ~s("0yy),
        ~s("1yy),
        ~s("-yw),
        "vly",
        "Vy",
        ~s("aVy)
      ])

      same(["y*", "2\"ayy", "v3\"ay"])
    end
  end

  describe "a delete" do
    test "of less than a line fills \"-" do
      same(~w(dw x X D d2w dfx dl dh d2l diw daw d0 wd0 wdb d$ vld dwdwdw 3x))
      same(["cwX<Esc>", "sX<Esc>", "C<Esc>"])
    end

    test "of a line or more fills \"1, and moves the others down" do
      same(~w(dd dj dk dG dgg dip dap Vd vjd dddddd dddw dwdd yydd ddyy yyjdd))
      same(["ccX<Esc>", "SX<Esc>", "dddddddd\"1p\"2p\"3p\"4p"])
    end

    test "after a search, %, { or } fills \"1 however small it is" do
      same([
        "d}",
        "wd{",
        "d%",
        "f d%",
        "d/five<CR>",
        "dn",
        "/five<CR>ggdn\"1p\"-p",
        "/t<CR>ggdn\"1P",
        "wdN"
      ])

      same(["d*", "wwd#", "c*<Esc>"], "|x y x")
    end

    test "into a named register fills that, and \"1 too when it is a line or more" do
      same([
        ~s("adw),
        ~s("add),
        ~s("ax),
        ~s("aD),
        ~s("aC<Esc>),
        ~s("avjd),
        ~s("aywdd),
        ~s("1dd),
        ~s("-dd),
        ~s("2dwdd),
        ~s(""dd),
        ~s(""dw)
      ])
    end

    test "into the black hole fills nothing" do
      same([
        ~s(yw"_dd),
        ~s("_dw),
        ~s(dw"_yy),
        ~s(V"_d),
        ~s(V"_y),
        ~s(yw"_ddp),
        ~s(dw"_ddp),
        ~s("ayw"_ddp)
      ])
    end
  end

  describe "a capital letter" do
    test "adds to the register: on the same line, or as lines when either is lines" do
      same([
        ~s("ayw"Ayw),
        ~s("ayw"Ayy),
        ~s("ayy"Ayw),
        ~s("ayy"Ayy),
        ~s("ayw"Adw),
        ~s("ayw"Add),
        ~s("add"Add)
      ])

      same([
        ~s("Ayy"Ayy),
        ~s("ayw"Ayy"ap),
        ~s("ayy"Ayw"ap),
        ~s("ayw"Ayw"ap),
        ~s("Ayyp),
        ~s("ayy"Addp),
        ~s("ayw"Adwp),
        ~s("ayw"Addp"1p)
      ])

      same([~s("Ayw), ~s("Add)])
    end
  end

  describe "a put" do
    test "takes the unnamed register, or the one it names" do
      same([
        "ywP",
        "dwyyP",
        "yyddp",
        "ddyy\"1p",
        "dwdd\"-p",
        "yyjddkP",
        "yyjdd\"0P",
        "dwdd\"-P",
        "ddx\"1p\"-p",
        "xxxx\"-p"
      ])

      same([
        "dwyiwp\"-p",
        "yiw\"-P",
        "vjdp",
        "vjd\"1p",
        "vly\"0p",
        "Vy\"0p",
        "vld\"-p",
        "ddp\"1p\"2p",
        "\"ayy\"bdd\"ap\"bp\"\"p"
      ])

      same(["yyp", "\"0p", "\"1p", "\"-p", "\"zp", "\"\"p", "yy\"\"p", "dd\"\"P", "\"add\"aP\"ap"])
    end

    test "over a selection leaves what it replaced in the registers a delete would; P leaves them alone" do
      same([
        "yiwwviwp",
        "yiwwviwP",
        "yiwwviwpP",
        "\"ayiwwviw\"ap",
        "ddjviwp",
        "yiwwviwp\"1p",
        "yiwwviwp\"-p",
        "yiwwviwpp"
      ])

      same([
        "yiwwviwPp",
        "yyjVp\"1p",
        "yyjVpp",
        "yyjVPp",
        "ywjVp",
        "yiwjviw\"ap",
        "\"ayiwjviw\"ap\"ap",
        "\"ayiwjviw\"aP\"\"p",
        "yiwjVjp\"2p"
      ])
    end

    test "from the black hole puts nothing, and over whole lines leaves an empty one" do
      same(["\"_p", "3\"_p", "\"_yy\"_p", "yy\"_p"], "|x y")
      same(["V\"_p", "V3\"_p", "vj\"_p", "yyjV\"_p", "yyjV\"_P", "\"ayyjV\"_p", "ddV\"_p"], "|x\ny")
      same(["viw\"_p", "yiwwviw\"_p", "\"ayiwwviw\"_p", "i<C-r>_<Esc>"], "|x y")
      same(["V\"_p", "yyVp", "yyVP", "Vp", "v\"_p"], "|")
    end
  end

  describe "the count and the register" do
    test "may come in either order, and more than once" do
      same([
        ~s(3"ax),
        ~s("a3x),
        ~s(2"a3x),
        ~s(yy3"0p),
        ~s(yy2"02p),
        ~s(3"add),
        ~s("a2d2w),
        ~s(2"ad2w),
        ~s(2"a2d2w),
        ~s(10"ax),
        ~s("a10x)
      ])

      same([
        ~s("a"bx),
        ~s("2"ax),
        ~s(2"a"b3x),
        ~s(3"1p),
        ~s(dd2"1p),
        ~s("a2Y),
        ~s(2"aY),
        ~s(2"aD),
        ~s(w2"aX)
      ])
    end

    test "what is typed after the quote and names no register calls the command off" do
      same([~s(2"<Esc>x), ~s(1"a0), ~s(2"a)])
    end
  end

  describe "the dot command" do
    test "repeats a change that named \"1 to \"8 with the next register" do
      same([
        "ddddu\"1pu.u.",
        "dddddd\"1pu.u.",
        "dddd\"1p..",
        "\"1dd.",
        "\"1yy.",
        "\"8ddj.",
        "\"9ddj.",
        "dd\"1P.",
        "\"1dw.",
        "dddd\"2p."
      ])
    end

    test "takes a register of its own for a change that named none" do
      same(["x2\"a.", "dw\"a2.", "\"add.", "\"Add.", "2\"a.", "dw.", "dd.", "ywj."])
    end
  end

  describe "CTRL-R in Insert mode" do
    @indented "|  x\np\n\tq\np\n  r\np\ns"
    @several [~s(jvjfq"ay), ~s(3jvjfr"cy), ~s(5jvj"dy)]

    test "puts a named register of several lines as it is, with no indent added" do
      for {yank, name} <- Enum.zip(@several, ~w(a c d)),
          how <- ["", "<C-r>", "<C-o>"],
          ai <- [true, false] do
        same(yank <> "ggA<C-r>#{how}#{name}z<Esc>", @indented, set: [autoindent: ai])
      end
    end

    test "CTRL-R CTRL-P gives what it puts the indent of the line" do
      for {yank, name} <- Enum.zip(@several, ~w(a c d)), at <- ["ggA", "ggi"] do
        same(yank <> "#{at}<C-r><C-p>#{name}z<Esc>", @indented, set: [autoindent: true])
      end
    end

    @lines "|  alpha beta\n\tgamma\ndelta"
    @ai [set: [autoindent: true]]

    test "types one line, with the line break of whole lines, which 'autoindent' indents" do
      for at <- ["A ", "wi", "I"], how <- ["", "<C-r>"], ai <- [true, false] do
        same(~s("ayy#{at}<C-r>#{how}az<Esc>), @lines, set: [autoindent: ai])
        same(~s("ayiw#{at}<C-r>#{how}az<Esc>), @lines, set: [autoindent: ai])
      end
    end

    test "CTRL-R CTRL-O and CTRL-P put whole lines above the line being typed" do
      for at <- ["A ", "wi", "jA ", "GA "],
          how <- ["<C-o>", "<C-p>"],
          yank <- [~s("ayy), ~s("ayj), ~s(j"ayygg)] do
        same(~s(#{yank}#{at}<C-r>#{how}az<Esc>), @lines, @ai)
      end
    end

    test "types the unnamed register and \"-, whatever they hold" do
      same(
        [
          "yiwA <C-r>\"<Esc>",
          "yiwA <C-r>0<Esc>",
          "xA <C-r>-<Esc>",
          "ddA <C-r>1<Esc>",
          "yyA <C-r>\"z<Esc>",
          "yjA <C-r>\"z<Esc>"
        ],
        @lines,
        @ai
      )
    end

    test "an empty register inserts nothing" do
      same(
        [
          "A<C-r>z!<Esc>",
          "A<C-r><C-o>z!<Esc>",
          "A<C-r>_!<Esc>",
          "A<C-r><Esc>!<Esc>",
          "A<C-r><C-r><Esc>!<Esc>"
        ],
        @lines
      )
    end

    test "is repeated by . as the text it typed, whatever the register holds by then" do
      same([~s("ayiwA <C-r>a<Esc>j.), ~s("ayiwA <C-r>a<Esc>"ayyj.)], @lines, @ai)
    end
  end

  describe "the last inserted text" do
    test "\". is put by typing it again, and CTRL-R . types it" do
      same(
        [
          "ione<Esc>A <C-r>.<Esc>",
          "ione<BS>x<Esc>A <C-r>.<Esc>",
          "ione<Esc>\".p",
          "ione<Esc>x\".p",
          "ione<CR>two<Esc>\".p"
        ],
        @lines,
        @ai
      )

      same(
        [
          "ione<Esc>\".P",
          "ione<Esc>2\".p",
          "ione<Esc>ix<Esc>\".p",
          "ione<Esc>i<Esc>\".p",
          "\".p",
          "A<C-r>.<Esc>"
        ],
        @lines,
        @ai
      )
    end
  end
end
