defmodule VimScenic.Oracle.MacrosTest do
  @moduledoc """
  Recording keys into a register and running a register as keys, against
  the real Neovim: what `q` keeps and where, what `@` does with a count,
  with a failure part-way, with a register that runs another or itself,
  and what one `u` takes back afterwards. Each case is typed into both
  editors, and the text, the cursor, the mode, the registers, the marks
  and both lists must be the same.

  (The generated cases of `generated_test.exs` record and run registers
  too: the kind `:macros`.)

  A key that types nothing is three bytes in Neovim's register, the first
  of them 0x80; here it is three characters, the first of them U+0080
  (`VimScenic.Core.Keys.to_text/1`). The oracle reads Neovim's bytes that
  way (`VimScenic.Oracle.text/1`), so the two compare as equal.
  """
  use VimScenic.OracleCase, async: true

  import VimScenic.Parity, only: [assert_parity: 3]

  @text "|one two three\nfour five\nsix\nseven eight\nnine"
  @registers ~w(a b " 0 1 -)

  defp same(keys, text \\ @text, opts \\ []) do
    for k <- List.wrap(keys) do
      opts = Keyword.merge([lists: true, marks: ~w([ ] ' . ^), registers: @registers], opts)
      assert_parity(text, k, opts)
    end
  end

  # (after an undo of what a register did, `[` and `]` are left out: see
  # the differences written down with step 1.4)
  defp undone(keys, text \\ @text), do: same(keys, text, marks: ~w(' . ^))

  describe "q" do
    test "keeps the keys that are typed, as characters, and leaves out the q that ends it" do
      same(["qaxq", "qaxjxq", "qaix<Esc>q", "qaA<CR>z<Esc>q", "qai<Tab><Esc>q", "qa<Space>q"])
    end

    test "keeps a key that types nothing as three: Backspace, the arrows, Delete, Home, End" do
      same([
        "qaix<BS>y<Esc>q",
        "qaix<Left>y<Esc>q",
        "qa<Down><Right>xq",
        "qai<Del><Home><End><Esc>q",
        "qa<PageDown>q",
        "qa<C-Left>q",
        "qa<F2>q"
      ])
    end

    test "keeps Ctrl with a letter as the control character, and text as it is" do
      same(["qa<C-a>q", "qaw<C-v>jq<Esc>", "qai<C-r>\"<Esc>q", "qaié<Esc>q", "qai<lt>x><Esc>q"])
      same(["qa<C-i>q", "qa<C-@>q"])
    end

    test "keeps an <Ignore> after the character f, t and r take, unless q comes right after" do
      same(["qarZlq", "qafwxq", "qatwxq", "qaFoq", "qafaq", "qaraq", "qadfwq", "qadfw0q"])
      same(["qa<lt>f(.0q"], "|one one  (one)")
      # (`.` reads the character again, also for a change that then typed text)
      same(["qacfe<Esc>.0q@a", "qacfeX<Esc>w.0q", "qarZl.0q"], "|one x1\n\n\n")
      # (the text is read after the character: a q after such a `.` leaves the <Ignore>)
      same(["qacFo<Esc>.q@a2@@", "qacfe<Esc>.q", "qadfe.q", "qarZ.q"], "one o|ne.e")
    end

    test "a capital adds to the register, and a recording of nothing empties it" do
      same(["qaxqqAxxq", "qAxq", "qaq", "qaxqqaq", "qaxqqbxxq"])
    end

    test "records into register 0 for \", into a digit, and leaves the unnamed register alone" do
      same(["q\"xq", "q1xq", "yiwqaxqp", "qaxqp", "qaxq\"ap"])
    end

    test "a name that is no register fails, and the key after it is a command" do
      same(["q_x", "q-x", "q.x"])
    end

    test "is not undone: the register stays" do
      same(["qaxqu", "qaix<Esc>qu"])
    end
  end

  describe "@" do
    test "runs the register as if its keys were typed" do
      same(["qaxq@a", "qaxjq@a", "qaix<Esc>q@a", "qaA!<Esc>jq@a", "qadwq@a", "qaxq@A"])
    end

    test "a count runs it that many times, and @@ runs the one run last" do
      same(["qaxq2@a", "qaxq3@a", "qaxq@a@@", "qaxq3@@", "qaA!<Esc>jq@a@@", "qaix<Esc>q3@a"])
      same(["qaxxq@aj@@", "2qaxjq2@a", "qa3xq@a", "3qaxq", "qad2wq@a"])
    end

    test "a command that fails ends it, with what was left of the count" do
      same(["qaxjq5@a", "qaxjq2@ax", "qaxlq20@a", "qajq5@a", "qakq@a", "qakq@ax", "qakxq2@a"])
      same(["qafzxq@ax", "qaxfzxq@a", "qa$lxq@a", "qahxq@a", "qaGjxq@a", "qa/zzz<CR>xq@ax"])
    end

    test "a register that holds nothing fails without a word; one that was emptied does nothing" do
      same(["@a", "@_", "@-", "@\"", "qaq@a", "qaqqAxq@a"])
    end

    test "says what is wrong with the register named" do
      same(["@@", "qaxq@@", "@:", "@.", "@%"])
    end

    test "any register can be run: the unnamed one, 0, the small delete, what was typed last" do
      same(["yiw@\"", "yy@\"", "wyiw@0", "xu@-", "qaxqGA@a<Esc>0y$@\""])
    end

    test "after an operator @ calls it off and takes no register" do
      same(["qaxqjd@a", "qaxqjy@a"])
    end

    test "in Visual mode it runs on the selection" do
      same(["qaxqv@a", "qavjdq@a", "qavexq2@a", "qaviwq@ad", "vjqaxq", "qavq"])
    end

    test "searches and the dot command work inside it, and . after it repeats its last change" do
      same(["qa/four<CR>xq@ax", "qa*xq@a", "qax.q@a", "qadw.q@a", "qaix<Esc>.q@a"])
      same(["qaxq@a.", "qaxjq@a.", "qadwq@aj.", "qaix<Esc>q@a.", "qaA!<Esc>q@aj.", "qaxqj@a."])
      same(["x qa.q@a", "xqa.jq3@a"])
    end

    test ". after it types the text again at once, though an <Ignore> had split it" do
      # (recorded as commands that failed, `tw` among them: run, they are text)
      same(["qbc'.two<Esc>q@b", "qbc'.two<Esc>q@b.", "qbc'.two<Esc>q@bj."], "|")
      same(["qbafxy<Esc>q@b.", "qbcwrab<Esc>q@bw."])
    end

    test "one register can run another, and a register that runs itself ends when a command fails" do
      same(["qaxqqb@ajq@b", "qaxqqb@aj@aq@b", "qaxqqb@ajq3@b", "qbxqqa@bj@aq"])
      same(["qaqqaxj@aq@a", "qaxqqbx@bq"])
    end

    test "q does nothing while a register is being run" do
      same(["qaxq:1<CR>@a", "qa0q:2<CR>@a"])
    end
  end

  describe "text typed by a register" do
    test "goes in at once: the change is where it begins" do
      same([
        "qaihello<Esc>q",
        "qaihello<Esc>qj@a",
        "qaihello<Esc>qj@ag;",
        "qaAxy<Esc>jq2@a",
        "qaAxy<Esc>jq2@ag;g;",
        "qaohello world<Esc>q@a",
        "qaIab<Esc>jq3@a",
        "qacwnew<Esc>wq@a",
        "qaihello<CR>there<Esc>qj@a",
        "qaix<Esc>q@a`.",
        "qaiab<Esc>q3@a`[",
        "qaiab cd<Esc>q@a`]"
      ])
    end
  end

  describe "u after a register was run" do
    test "takes back all it changed, however many times it ran" do
      undone(["qaxq3@au", "qaxq3@auu", "qaxjq3@au", "qaxjq9@au", "qaix<Esc>q3@au", "qaxq5@a3u"])
      undone(["qaA!<Esc>jq3@auu", "qaohi<Esc>q2@au", "qaddq2@au", "qaJq2@au", "qa~q5@au"])
      undone(["qaywPq2@au", "qarZlq3@au", "qaxpq3@au", "qa>>q2@au", "qa2xq2@au", "qadwq2@au."])
    end

    test "each run that was typed is a step of its own" do
      undone(["qaxq@a@@u", "qaxq@a@@uu", "qaxqxx@au", "qaxqxx@auu", "qaxq2@aG@@u", "qaxq@aux"])
    end

    test "puts the cursor where it was before the register ran, before the motions it began with" do
      undone(["qajO<Esc>q@au"], "|")
      undone(["qa0ione<Esc>qx@au", "qalioneone<Esc>q0@au", "qawione<Esc>q0@au"], "|")
      undone(["qahioneoneone<Esc>q@au"], "|one")
      undone(["qa0~ql@au"], "|one.")
      undone(["qa+<lt><lt>q@au"], "|\n\n\n")
      undone(["qahraql@au"], "|  one")
      undone(["qa0Cone<Esc>q@au"], "|")
    end

    test "gives back a line the register changed twice once, where it changed it last" do
      undone(["qaxjxkxq@au", "qaxjxkxq@au<C-r>", "qaxjxkq3@au", "qaxjxjxkkq2@au", "qa~j~kq3@au"])
      undone(["qc''C<Esc>q/foo<CR>3@cu", "qc''C<Esc>q/foo<CR>3@cu<C-r>"], "|\nfoo")
    end

    test "gives the lines back in the order Vim kept them in, whatever was typed in them" do
      undone(["qcy2k<lt>0gione<Esc>q_3@cu", "qcy2k<lt>0gione<Esc>q_3@cu<C-r>"], "()\n\n\n|\n")
      undone(["qc<lt>0<lt>kLq2@cu", "qc<lt>0<lt>kLq2@cu@@", "qc<lt>0<lt>kLq2@cu<C-r>"], "|\n")
      undone(["qaix<Esc>jiy<Esc>kq3@au", "qaix<Esc>jiy<Esc>kq3@au<C-r>", "qa>>j>jkq2@au"])
    end

    test "gives back a line by itself that was first kept as one of several" do
      keys = ["qcguggjaone<Esc>q@cu", "qcguggjaone<Esc>q@cu@@", "qcguGjaone<Esc>qgg@cu"]
      undone(keys ++ ["qcguGjaone<Esc>qgg@cu<C-r>", "qcxjaone<Esc>ggq@cu"], "|\n")
    end

    test "a command of it that changed nothing is undone on the line it was given on" do
      undone(["qc-.jq3~@cu", "qc-.jq3~@cuu", "qck3~jq@cu"], "\n\n  \n|  \n")
    end

    test "redo makes it all again" do
      undone(["qaxq3@au<C-r>", "qaxjq3@au<C-r>", "qaix<Esc>q2@au<C-r>", "qaddq2@au<C-r>u"])
    end

    test "a register can be run after an undo, and undone again" do
      undone(["qaxqu@a", "qaxquu@a", "qaxqu@au"])
    end
  end

  describe "u inside a register" do
    test "takes back what the register changed before it, whatever its count" do
      undone(["qaaone<Esc>uq@a2@@"], "|  one ")
      undone(["qa2uione<Esc>q@a", "qao<Esc>uq2@a"], "|")
      undone(["qb2uq\"Bx@b"], "|one.")
    end

    test "an undo or a redo of more steps than there are fails, having done those there were" do
      same(["x3u", "xx5u", "xu3<C-r>", "3u", "xu2<C-r>x"])
    end
  end

  describe "what a failed command leaves for the next" do
    test "is cleared by q, by @ and by a jump that fails" do
      for keys <- ["qax<lt>`aq@a", "<lt>`a<C-o>x", "<lt>`aqax", "<lt>`a@bx"] do
        assert_parity("|one", keys, registers: ~w(" - 1 a))
      end
    end
  end
end
