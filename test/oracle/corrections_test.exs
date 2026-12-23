defmodule VimScenic.Oracle.CorrectionsTest do
  @moduledoc """
  The corrections at the head of phase 1 of the parity plan, each as cases
  run in both editors, and the behaviour the first generated runs brought to
  light. A case is a text with `|` before the cursor and the keys typed.
  """
  use VimScenic.OracleCase, async: true

  sol = [set: [startofline: true]]

  cases = [
    {"g_ goes to the last non-blank",
     [
       {"|one two  ", "g_"},
       {"|  ", "g_"},
       {"|", "g_"},
       {"|one \ntwo  \nx", "2g_"},
       {"|one \ntwo  \nx", "5g_"},
       {"one \ntwo  \n|x ", "3g_"},
       {"|one two  \nx", "dg_"},
       {"one |two  \nxyzzy plugh", "g_j"},
       {"|one two  ", "vg_d"}
     ]},
    {"t and T stop before a match next to the cursor; ; goes on",
     [
       {"|ababa", "tb"},
       {"|ababa", "dtb"},
       {"|ababa", "tb;"},
       {"a|baba", "tb;"},
       {"abab|a", "Tb"},
       {"abab|a", "Tb;"},
       {"|ababa", "2tb"},
       {"|ababa", "tb,"},
       {"|a b a b a", "tb;,,"}
     ]},
    {"a count before a text object",
     [
       {"|one two three four", "d2aw"},
       {"|one two three four", "2daw"},
       {"|one two three four", "d3iw"},
       {"one t|wo three four", "v2aw"},
       {"f(a, (b|, c), d)", "d2i("},
       {"f(a, (b|, c), d)", "d2a("},
       {"say \"he|llo\" now", "d2i\""},
       {"a\n\n|b\nc\n\nd\ne", "d2ip"},
       {"a  \n|b", "d3iw"}
     ]},
    {"a count before o and O opens that many lines",
     [
       {"|a", "3ox<Esc>"},
       {"|a", "3Ox<Esc>"},
       {"  |a", "2oxy<Esc>"},
       {"|a\nb", "2Oxy<Esc>u"},
       {"|a", "3ox<Esc>."}
     ]},
    {"a count before % goes that far through the lines",
     [
       {"|a\nb\nc\nd\ne\nf\ng\nh\ni\nj", "50%"},
       {"|a\nb\nc\nd\ne\nf\ng\nh\ni\nj", "1%"},
       {"|a\nb\nc\nd\ne\nf\ng\nh\ni\nj", "100%"},
       {"|a\nb\nc\nd\ne\nf\ng\nh\ni\nj", "101%"},
       {"a\nb\n|c\nd\ne\nf\ng\nh\ni\nj", "d70%"}
     ]},
    {"a text object in Visual mode extends the selection",
     [
       {"one t|wo three four", "viwiw"},
       {"one t|wo three four", "vawaw"},
       {"one two th|ree four", "vawohaw"},
       {"f(a, (b|, c), d)", "vi(i("},
       {"f(a, (b|, c), d)", "vi(i(i("},
       {"f(a, (b|, c), d)", "va(a("},
       {"say \"he|llo\" now", "vi\"i\""},
       {"a\n\n|b\nc\n\nd\ne", "vipip"},
       {"a\n\n|b\nc\n\nd\ne", "Vipipip"},
       {"|one\n\none\n\nx", "V2ip"}
     ]},
    {"Visual P leaves the unnamed register alone; p does not",
     [
       {"|one two", "yiwwviwP"},
       {"|one two", "yiwwviwp"},
       {"o|ne\n  ", "yiwjVP"},
       {"o|ne\n  ", "yiwjVp"},
       {"o|ne two", "veP"},
       {"o|ne two", "vep"}
     ]},
    {"/ and ? take a count",
     [
       {"|a x b x c x", "2/x<CR>"},
       {"|a x b x c x", "3/x<CR>"},
       {"a x b x c |x", "2?x<CR>"},
       {"|a x b x c x", "d2/x<CR>"}
     ]},
    {"keys that take an argument take it in every mode",
     [
       # after an operator these call the operator off, and the key after
       # them is a command of its own, as in Vim
       {"|one two", "dqa"},
       {"|one two", "d@a"},
       {"|one two", "dma"},
       {"|one two", "dRa"}
     ]},
    {"'startofline' is off, as in Neovim, and can be set",
     [
       {"|one\n  two", "G"},
       {"|one\n  two", "G", sol},
       {"one\ntw|o\nthree", "dG"},
       {"one\ntw|o\nthree", "dG", sol},
       {"ab|c\nlonger\nx", "$dd"},
       {"ab|c\nlonger\nx", "$Gk"},
       {"  one t|wo", ">>"},
       {"  one t|wo", ">>", sol},
       {"a\n  one t|wo\nx", ":1<CR>"},
       {"a\n  one t|wo\nx", ":1<CR>", sol},
       {"a\n  one t|wo\nx", "L"},
       {"a\n  one t|wo\nx", "L", sol}
     ]},
    {"where an operator leaves the cursor",
     [
       {"  one t|wo\nx", "gUU"},
       {"  one t|wo\nx", "gUj"},
       {"abcdef\nab|cdef\n  abcdef", "gUk"},
       {"abcdef\nab|cdef\n  abcdef", ">k"},
       {"abcdef\nab|cdef\n  abcdef", "yk"},
       {"a\n  one t|wo\nx", "VU"},
       {"a\n  one t|wo\nx", "Vjy"},
       {"abcdef\nab|cdef\nabcdef", "Vkd"},
       {"|one", "y_"},
       {"|one", "<lt>$"}
     ]},
    {"the cursor may rest on the end of a line in Visual mode",
     [
       {"one |two\nthree", "v$d"},
       {"one |two\nthree", "v$y"},
       {"one |two\nthree", "vllld"},
       {"on|e\n\nthree", "vjd"},
       {"a\n  one t|wo\nx", "vkd"},
       {"one tw|o\nthree", "v$<Esc>"},
       {"one tw|o", "v$d"}
     ]},
    {"Space and Backspace cross lines, as 'whichwrap' has them",
     [
       {"on|e\ntwo", " "},
       {"o|ne\ntwo", "3 "},
       {"on|e\ntwo", "d "},
       {"o|ne\ntwo", "d3 "},
       {"|\nx", "d "},
       {"one\n|two", "<BS>"},
       {"one\n|two", "d<BS>"},
       {"one\nt|wo", "3<BS>"},
       {"one\n|two", "<C-h>"},
       {"on|e\ntwo", "l"},
       {"one\n|two", "h"}
     ]},
    {"words at the ends of lines and of the text",
     [
       {"one |two", "w"},
       {"one tw|o", "w"},
       {"|  \nx", "dw"},
       {"a|  \nx", "dw"},
       {"|  \nx", "d2w"},
       {"|\n\none\n", "y2w"},
       {"one |two", "de"},
       {"one tw|o", "de"},
       {"|one two", "d3b"},
       {"one |two", "d3b"}
     ]},
    {"paragraphs",
     [
       {"|one", "2}"},
       {"|one\n\ntwo", "}"},
       {"one\n\n|two", "}"},
       {"one\n\n|two", "{"},
       {"one\n\ntw|o", "2{"},
       {"|one\n\ntwo", "d}"}
     ]},
    {"* and # take the word at or after the cursor",
     [
       {"|() one", "*"},
       {"one one.  |one one", "*"},
       {"b|ar bar", "#"},
       {"|\"one\" a", "*"},
       {"|b one b", "d*"},
       {"|b one b", "g~*n"},
       {"|+= x +=", "$*"}
     ]},
    {"brackets: the next pair when the cursor is in none, and escapes",
     [
       {"x |f(a) y", "di("},
       {"|x\nf(a) y", "di("},
       {"f(\n  a|,\n  b\n)", "di("},
       {"if (x) {\n  a|;\n  b;\n}", "ci{"},
       {"a (|) b", "di("},
       {"a (|) b", "ci(x"},
       {"f(a \\( b|, c)", "di("},
       {"|x ()", "vi("}
     ]},
    {"Y is y$ and takes a register and a count",
     [
       {"one |two\nthree", "Yjp"},
       {"|one\ntwo\nthree", "2YGp"},
       {"one |two", "\"aY$\"ap"}
     ]},
    {"autoindent that nothing is typed after is taken away again",
     [
       {"  |a", "o<Esc>"},
       {"  |a", "ox<Esc>"},
       {"  |a", "o<CR>x<Esc>"},
       {"  |a", "A<CR><CR>b<Esc>"},
       {"  a  |b", "i<CR><Esc>"},
       {"  |a", "o<Up>x<Esc>"},
       {"  |a", "o<Left>x<Esc>"},
       {"  |a", "ox<BS><Esc>"},
       {"  |a", "o<BS><Esc>"},
       {"  |a", "cc<Esc>"},
       {"  |a\n    b", "cj<Esc>"},
       {"    |one", "s<CR><Esc>"},
       {"  |\n", "S<BS><Esc>"},
       {"|", "cc <CR><BS><BS><Esc>"}
     ]},
    {"registers and nothing to take",
     [
       {"|\nx", "d$"},
       {"|\nx", "y$"},
       {"|\nx", "x"},
       {"|", "C<Esc>"},
       {"x\n|one two", "c0"},
       {"|one", "dddd"},
       {"|one", "ddyy"},
       {"|", "dd\"add"},
       {"|one", "xxxdd"}
     ]},
    {"a change that changes nothing is still an undo step",
     [
       {"o|ne", "<lt><lt>u"},
       {"1 |2", "~u"},
       {"o|ne", "d0d0u"},
       {"on|e", "3J"},
       {"on|e", "3Ju"},
       {"on|e", "reu"},
       {"|one ", "pwu"},
       {"|\n", "Jpu"}
     ]},
    {"undo and redo put the cursor back where it was before the change",
     [
       {"one\ntwo\nth|ree\nfour", "dku"},
       {"one two th|ree", "dbu"},
       {"one two th|ree", "dbu<C-r>"},
       {"one\ntwo\nth|ree\nfour", "dkuu<C-r>"},
       {"one\ntwo\nth|ree\nfour", "kkAx<Esc>jju"},
       {"|abcdef\nabcdef", "lvlldu"},
       {"|abcdef\nabcdef", "lllvhhohdu"},
       {"|abcdef\nabcdef\nabcdef", "jlVjdu"}
     ]},
    {"redo puts the cursor back where it was only if that is still by the change",
     [
       # the line the command was typed on is gone: the cursor is on the first line that changed
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "dku<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "dggu<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "Vkdu<C-r>"},
       {"\n\n|\n\n\n", "cgg<Esc>u<C-r>"},
       # it is still there, or the change is beside it: back where it was
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "dju<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "dGu<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "ckx<Esc>u<C-r>"},
       {"\n\n\n|\n\n", "ck<Esc>u<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "yykPu<C-r>"},
       {"one two\nthree four\nfive six\nse|ven\neight\nnine", "Ox<Esc>u<C-r>"},
       # a change made from far away
       {"one two\nthree four\nfive six\nseven\nei|ght\nnine", ":1,2s/e/E/<CR>u"},
       {"one two\nthree four\nfive six\nseven\nei|ght\nnine", ":1,2s/e/E/<CR>u<C-r>"},
       {"one two\nthree four\nfive six\nseven\nei|ght\nnine", ":1,2s/e/E/<CR>Gu<C-r>"},
       {"on|e two\nthree four\nfive six\nseven\neight\nnine", ":5s/e/E/<CR>ggu<C-r>"},
       {"one two\nthr|ee four\nfive six\nseven\neight\nnine", "ddGu<C-r>"},
       {"one two\nthr|ee four\nfive six\nseven\neight\nnine", "yyGpggu<C-r>"}
     ]},
    {"an automatic indent, and the keys that have nothing to do",
     [
       # Left and Right with nowhere to go move nothing: the indent is still automatic
       {"  |a", "o<Right><Esc>", set: [expandtab: true, shiftwidth: 2]},
       {"  |a", "o<Down><Esc>", set: [expandtab: true, shiftwidth: 2]},
       # Home and End count as movement wherever the cursor is, and so does Left that moves
       {"  |a", "o<End><Esc>", set: [expandtab: true, shiftwidth: 2]},
       {"  |a", "o<Home><Esc>", set: [expandtab: true, shiftwidth: 2]},
       {"  |a", "o<Left><Right><Esc>", set: [expandtab: true, shiftwidth: 2]},
       # Delete ends it whether or not it had anything to delete
       {"  |a", "o<Del><Esc>", set: [expandtab: true, shiftwidth: 2]},
       {"  |a", "o<Del><CR>x<Esc>", set: [expandtab: true, shiftwidth: 2]},
       {"  |a\n  b", "o<Del><Esc>", set: [expandtab: true, shiftwidth: 2]},
       # and a Delete that had nothing to delete is typed again by `.`
       {"a\nb\n|c", "Ax<Del><Esc>gg."},
       {"a\nb\n|c", "A<Del><Esc>gg."},
       {"a\nb\n|c", "Ax<Del><Esc>ggj."},
       # a Backspace at the very start is not
       {"|a\nb", "i<BS>x<Esc>j."}
     ]},
    {"x with nothing to delete still makes the cursor's column the wanted one",
     [
       {"abcd\n|\nxyzw", "$xj"},
       {"abcd\n|\nxyzw", "$j"},
       {"abcd\n|", "$xdd"},
       {"abcd\n|", "$dd"},
       {"abcd\n|x\nxyzw", "$xxj"}
     ]},
    {"what . repeats",
     [
       {"|one", "ra2."},
       {"|\n\n\none\n", "o<Esc>2."},
       {"|one", "rap ."},
       {"|one\n", "3J."},
       {"  |\n\n\n", "cc<BS>one<Esc>."}
     ]},
    {"; and , after an operator are read again by ., with what was looked for last by then",
     [
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;f;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0f;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0fz."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0tw."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "$F,d,."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "$F,d,T;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,c;x<Esc>0f;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "t,d;0tw."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;jfc0."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d,."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;03."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0fzf;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0vf;<Esc>0."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,d;0df;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,g~;0f;."},
       {"|one, two; three, four; five, six; seven, eight\na b c d e f g h", "f,>;0f;."},
       {"|a. one one", "T <lt>,T,w."},
       {"|a. one one", "T <lt>,fzw."},
       {"|a. one one", "T <lt>,V%T,yw."}
     ]},
    {"leaving Insert mode on a tab: its cell is worked out again, as Normal mode has it",
     [
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "a<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "I<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "A<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Esc>0j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "ix<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "ix<Esc>0j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "ix<BS><Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Tab><Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Tab><Esc>0j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "O<Esc>jj"},
       {"|\tone\nabcdefghijkl\n\ttwo", "o<Esc>k"},
       {"|\tone\nabcdefghijkl\n\ttwo", "s<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "sx<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "cl<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Left><Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Home><Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "li<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "lI<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "li<Home><Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "gi<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<Esc>ji<Esc>k"},
       {"|\tone\nabcdefghijkl\n\ttwo", "ji<Esc>ki<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "i<C-c>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "xi<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "2jli<Esc>k"},
       {"|\tone\nabcdefghijkl\n\ttwo", "2jlI<Esc>k"},
       {"|\tone\nabcdefghijkl\n\ttwo", "l<C-v>0yi<Esc>j"},
       {"|\tone\nabcdefghijkl\n\ttwo", "l<C-v>0yi<Esc>0j"}
     ]},
    {"g~, gU and gu on a motion that goes nowhere",
     [
       {"x\n|one two", "g~0"},
       {"|one two", "g~0"},
       {"x\no|ne two", "g~0"},
       {"x\n|one two", "gUh"}
     ]},
    {"J",
     [
       {"|  \n\none", "3J"},
       {"|one\n  two", "J"},
       {"|one \n  two", "J"},
       {"|one\n)", "J"},
       {"|one", "vwJ"},
       {"o|ne", "VJ"}
     ]},
    {"'ignorecase' and 'smartcase' are off, as in Neovim, and can be set",
     [
       {"|a One one", "/one<CR>"},
       {"|a One one", "/one<CR>", [set: [ignorecase: true]]},
       {"|a one One", "/One<CR>", [set: [ignorecase: true, smartcase: true]]},
       {"|one One", "*", [set: [ignorecase: true, smartcase: true]]}
     ]},
    {"columns count screen cells where there are tabs",
     [
       {"|\tone\nabcdefghijkl", "wj"},
       {"|\tone\nabcdefghijkl", "9|"},
       {"|one\n\ttwo", "3|j"},
       {"  one t|wo", ">>"},
       {"|one", "9|"}
     ]}
  ]

  for {name, list} <- cases do
    describe name do
      for item <- list do
        {fixture, keys, opts} =
          case item do
            {fixture, keys} -> {fixture, keys, []}
            {fixture, keys, opts} -> {fixture, keys, opts}
          end

        test "#{keys} on #{inspect(fixture)} #{inspect(opts)}" do
          assert_parity(unquote(fixture), unquote(keys), unquote(opts))
        end
      end
    end
  end
end
