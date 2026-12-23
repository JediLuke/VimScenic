# Phase 1: The editing grammar

Everything typed in Normal, Visual, Insert and Replace mode. All of it is
pure code in `VimScenic.Core`, and all of it is checked against the oracle
(step 0.1). The key-by-key rows are in [keys.md](keys.md).

[Back to the plan](README.md)

## Before the steps: corrections to what exists

An audit of the present grammar against Neovim's index (the rows marked
`partial` in [keys.md](keys.md), with what differs) found these. They are
fixed first, each with an oracle case
(`test/oracle/corrections_test.exs`), so the base the steps build on is
right.

- [x] **`g_`** goes to the last non-blank character.
- [x] **`t` and `T`** stop before an adjacent match as Vim does (`tb` on
      `ababa` stays; `;` after `t` goes on to the next one).
- [x] **A count before a text object** is honoured (`d2aw`, `d2i(`,
      `d2ip`, `2i"`).
- [x] **A count before `o` and `O`** opens that many lines (`3ox<Esc>`).
- [x] **`H` and `L`** land `'scrolloff'` lines inside the window, so they
      never scroll; under an operator they go where the count says.
- [x] **`{count}%`** goes to that percentage of the file.
- [x] **A text object in Visual mode extends the selection** (`vi(i(`
      grows, `vawaw` takes two words, `Vipip` two paragraphs).
- [x] **Visual `P`** leaves the unnamed register alone.
- [x] **`/` and `?` take a count** (the Nth match).
- [x] **Keys not built yet say so in Visual mode too.** `q`, `@` and
      `Ctrl-V` there take the argument they take in Vim and answer "not in
      this version"; `q:`, `q/`, `q?` and `@:` name what they are. (The
      audit also listed `dqa` entering Insert mode as a fault. It is what
      Neovim does: after an operator `q` and `@` call the operator off and
      the next key is a command of its own. The oracle settled it.)
- [x] **`Ctrl-W` commands work from Visual mode.** From Insert they wait
      for `Ctrl-O`, which is step 1.10.
- [ ] **Every row marked `done` that carries a note** in
      [keys.md](keys.md) is brought into line. Done: counts on text
      objects; `*` and `#` take the identifier at or after the cursor and
      follow `'ignorecase'`; `Y` is `y$` by a default binding, as Neovim
      has it; `<BS>`, `Ctrl-H` and `<Space>` cross lines as the default
      `'whichwrap'` allows; quote objects honour `'quoteescape'`; `|`
      counts screen columns. Still to do: counts for `Ctrl-D`, `Ctrl-U`,
      `Ctrl-F`, `Ctrl-B`, `zt`, `zz`, `zb` (step 1.7); `%` knows only
      `( ) [ ] { }` (step 1.7); `r<CR>` (step 1.8); `gj` and `gk` as
      screen-line motions (step 4.1).
- [x] The README's table of supported keys is corrected wherever one of
      these was claimed.

### What the oracle found beyond the list

Running generated cases in both editors (step 0.1) turned up far more than
the audit had. All of this is fixed, and covered by
`test/oracle/corrections_test.exs` and the generated runs:

- **Defaults.** Neovim's `'startofline'` is off: `G`, `gg`, `H`, `M`, `L`,
  a line number, and linewise `d`, `<<`, `>>` keep the cursor's column.
  `'ignorecase'` and `'smartcase'` are off. All three are options now, with
  Neovim's defaults.
- **The column the cursor aims for** (`curswant`) is a screen column, not a
  character count, so it is right across tabs; and which commands leave it
  alone, refresh it, or set it to "end of line" follows Vim command by
  command, including commands that fail (`2$` on the last line still aims
  for line ends).
- **Word motions and word, bracket, quote and paragraph objects** are
  Vim's own algorithms carried over step for step (`core/scan.ex`,
  `core/text_object.ex`): `w` on the last word of a text goes to its last
  character, `dw` at the end of a line stops there, `cw` on white space,
  `d3b` near the top moves and deletes nothing, a bracket object looks
  ahead for a pair when the cursor is in none, an escaped bracket does not
  count, and an object that cannot be completed leaves the cursor where the
  attempt got to.
- **Where an operator leaves the cursor**, for each operator and each kind
  of span, and the exceptions: an exclusive motion ending in column 0, a
  delete that starts in the indent and ends at white space (it takes whole
  lines), a count on `dd` that has no line to go down to.
- **In Visual mode the cursor may rest on the end of a line,** and a
  selection ending there takes the line break (`v$d` joins lines).
- **Registers and nothing to take:** `x` on an empty line leaves the
  register alone, `C` there empties it, `c0` in column 0 touches nothing;
  after every line has been deleted there is nothing to delete.
- **Autoindent:** an indent put in automatically and not typed after is
  taken away again on `<Esc>`, on Enter and on leaving the line; Enter
  carries the text down without its leading white space; Backspace in an
  indent goes back a `'shiftwidth'` (`'smarttab'`). `<Del>` ends the
  indent's being automatic whether or not it had anything to delete;
  `<Left>` and `<Right>` with nowhere to go do not. A `<Del>` that had
  nothing to delete is still typed again by `.`, where it may have.
- **Undo:** a command that changes nothing is still a step `u` takes back
  (`>>` with no indent to lose, `~` on a digit, a put from an empty
  register); undo returns the cursor to where it was before the command,
  which for a change to a selection is where the selection began. Redo
  does too while that place is still in or beside the lines the change
  touches; when it is not (`dk` redone: the line it was typed on is gone;
  a `:1,2s` typed from far below) the cursor goes to the first line that
  changed, in the column it is in. (A generated case found this one after
  the first 50,000 had passed; it is kept in `test/oracle/regressions`.)
- **`.`:** a count on it re-counts an insert and `r`; a put is what it
  repeats even when the register was empty; `3J` with two lines left is
  repeated as `2J`.
- **`J`** works out its spaces over all the lines at once, as Vim does (two
  blank lines between do not swallow the space).
- **`g~`, `gU`, `gu` on a motion that goes nowhere** change the whole line
  from column 0 (one character on the first line). It is a quirk of Vim's,
  and it is Neovim's behaviour.

### Differences found and still open

Written down so that they are not found twice. None of these is in the
generated runs' way: the generator leaves each out, and says so where it
does (`test/support/oracle/generator.ex`).

- [ ] **The cursor's aim on a tab.** Which screen column the cursor aims
      for once it rests on a tab (the tab's first cell or its last) depends
      in Neovim on the mode the screen was last drawn in since the cursor
      moved. VimScenic uses the last cell in Normal mode and the first in
      Insert mode and at the near end of a selection, which is right in the
      ordinary case and not after a failed search or an undo that leaves
      the cursor on a tab. Generated texts have no tabs for this reason;
      fixed cases cover tabs. (Step 4.3.)
- [ ] **How far the window scrolls when the cursor jumps.** Neovim centres
      the cursor when it lands more than about half a window away;
      VimScenic scrolls the least distance. `H`, `M` and `L` are right
      relative to the window, so only the first line shown differs, which
      is why the oracle compares it only on request. (Steps 1.7 and 4.1.)
- [ ] **`*` and `#` in Visual mode** are, in Neovim, default mappings that
      search for the selected text. Here they extend the selection to the
      next word, as in Vim. (Step 2.5.)
- [ ] **`.` after a change made to a selection** repeats nothing here.
      (Step 1.15.) Likewise a Backspace that reached back before where an
      insert began is typed again for each count of `.`, where Neovim
      types again only what took effect.
- [ ] **Sentence motions** `(` and `)`: when a change fails, the text that
      was to be typed runs as commands, and these two are not built. (Step
      1.7.)
- [ ] **`J` and comment leaders** (`'formatoptions'` `j`, on by default in
      Neovim) are not looked at. (Step 1.11.)
- [ ] **Numbered and small-delete registers** are not kept, so the oracle
      compares the unnamed and the named ones only. (Step 1.1.)
- [x] **Patterns** were PCRE. They are Vim's since step 0.5: read as Vim
      reads them and compared with Neovim, written cases and random ones.
- [ ] **Deleting a Visual selection that is nothing but the end of the
      last line** (`vGo2$x` from a longer line above: both ends of the
      selection are past the last character of the last line). Nothing is
      deleted in either editor, but Neovim leaves the cursor past the last
      character, in Normal mode, and the next key acts from there (`i`
      appends, `P` puts at the end, `r` fails). Here the cursor goes back
      onto the last character. Generated runs that end that way in Neovim
      are not compared. (Step 1.5.)
- [x] **Option defaults** were VimScenic's own (`tabstop` 4, `shiftwidth`
      2, `expandtab`, `scrolloff` 2). They are Neovim's since step 0.2 (8,
      8, off, 0).

## 1.1 Registers

Before this step: unnamed, named (with append), black hole, `"+`.

- [x] **Numbered registers.** `"0` holds the last yank. `"1` holds the last
      delete or change of a line or more (or made with a motion that Vim
      counts as big: `%`, `(`, `)`, `` ` ``, `/`, `?`, `n`, `N`, `{`, `}`),
      and each such delete shifts `"1` to `"2` … `"8` to `"9`. The rules
      are `op_yank` and `op_delete` of Vim's `ops.c`, in
      `Core.Registers`: a yank writes the register it names or `"0`; a
      delete writes the one it names, `"1` when it is whole lines or
      reaches into another line, and `"-` when it names none and stays
      within a line; the unnamed register is whichever was written last.
      `*` and `#` count as searches too (Vim's code has them so, its
      manual does not). `"1pu.u.` walks back through the deletes: a
      change that named `"1` to `"8` is repeated with the next register.
      *Not yet:* `(`, `)` and a jump to a mark are not built (steps 1.7
      and 1.2); they will say `reg_one` as the others do.
- [x] **Small delete register `"-`** for deletes of less than a line.
- [x] **Read-only registers:** `".` last inserted text, `"%` current file
      name, `"#` alternate file name, `":` last command line, `"/` last
      search pattern (writable with `:let`'s replacement, the API). A yank
      or a delete that names one is refused. `".p` types the last insert
      again after the cursor (`".P` before it), with its line breaks
      indented as typed ones are, and an insert that typed nothing leaves
      `".` empty (`E29`). `set_register("/", ...)` sets the pattern `n`
      looks for. *Not yet:* `"#`, until there is an alternate file (step
      3.2); `".` holds the text as it ended up, where Vim keeps a
      Backspace that was typed as a key in it.
- [x] **Selection registers:** `"*` is the primary selection (X11) and `"+`
      the clipboard; `'clipboard'` values `unnamed` and `unnamedplus`
      together. The clipboard adapter asks `wl-copy --primary`, `xclip
      -selection primary` or `xsel --primary` for the selection; on macOS
      the two are one. With no clipboard to ask, a put from `"+` is what
      was last yanked there, as in Vim.
- [x] **Expression register `"=`:** prompts for an **Elixir** expression on
      the command line and uses its result as text (a list becomes lines).
      `"=` in Normal and Visual mode and `CTRL-R =` in Insert mode ask on
      a command line labelled `=`; the expression is evaluated each time
      the register is read, in the editor's turn, with the API in scope
      and the variables `:eval` bound. A text that ends in a line break is
      whole lines, as a list of texts is; anything else is written as it
      would be printed. An empty expression means the last one; one that
      raises says so and puts nothing. *Not yet:* `CTRL-R =` on a command
      line (a command line inside a command line, step 2.3).
- [x] **Register type is kept:** characterwise, linewise or blockwise with
      its width, and is honoured by `p` and `P`; `:put` forces linewise.
      Characters and lines are kept and honoured; `register_type/1` says
      which. *Not yet:* blockwise comes with Visual block (step 1.5), and
      `:put` with the Ex editing commands (step 2.2).
- [x] **Uppercase appends,** and appending a linewise text to a
      characterwise register makes it linewise: on the same line when
      both are characters, as lines of their own when either is lines.
- [x] **`:registers`** lists all of them in Vim's format and order, with
      type letter; `:registers ab` lists only those named. (`^J` for a
      line break, `^I` for a tab, cut at the width of the window.)
- [x] **`Ctrl-R` variants** in Insert and on the command line:
      `Ctrl-R Ctrl-R` (literal), `Ctrl-R Ctrl-O` (literal, no auto-indent),
      `Ctrl-R Ctrl-P` (fix indent); on the command line `Ctrl-R Ctrl-W`
      (word), `Ctrl-R Ctrl-A` (WORD), `Ctrl-R Ctrl-F` (file name),
      `Ctrl-R Ctrl-L` (line). In Insert mode this is as Neovim 0.13 has
      it, which is not as Vim's manual says: `CTRL-R` types a register of
      one line (so the line break of whole lines is indented by
      `'autoindent'`), and puts a named or numbered register or the
      clipboard of several lines as it is; the unnamed register and `"-`
      are always typed. `CTRL-R CTRL-O` is a put before the cursor, whole
      lines above the line being typed; `CTRL-R CTRL-P` gives what it puts
      the indent of the line, as `]p` will. `.` types again the text a
      `CTRL-R` typed, whatever the register holds by then.
- [x] **Recording into a register** (1.4) and **the register a deleting
      Visual paste leaves** (`v_p` puts the replaced text in the unnamed
      register; `v_P` does not). What a Visual `p` replaces goes where a
      delete of it would: `"1` or `"-`. A put from the black hole puts
      nothing and is no error, and over whole lines leaves an empty one.
      Recording is step 1.4.

Also here, because registers showed it: a count and a register may be
typed in any order and more than once (`3"ap`, `"a3p`; in `2"a"b3p` the
counts multiply and the last register is the one); a key after `"` that
names no register calls the command off; `"a.` repeats a change into
register `a` when the change named none.

Differences, for the steps that own them:

- `.` after a put over a Visual selection does nothing here; Vim makes the
  put again over as much text. (Step 1.15.)
- The oracle's own Neovim is given a clipboard kept in memory. Without it
  `"+` and `"*` in a test were the clipboard of whoever ran the tests.

**Where:** registers live in `runtime/session.ex`; the shift rules are in
the pure `core/registers.ex`, so they are tested without a process.
**Done when:** generated delete/yank/put sequences leave all registers equal
to the oracle's.

## 1.2 Marks

Before this step the keys answered "not in this version".

- [x] **Lowercase marks `a`–`z`** per buffer; **uppercase `A`–`Z`** global,
      with a file; **`0`–`9`** set from the ShaDa file (5.4). A buffer
      keeps its own marks (`Core.Buffer`, with the names and the rules in
      `Core.Marks`); the session knows which buffer each of `A`–`Z` is in,
      so that it is in one at a time. *Not yet:* nothing sets `0`–`9` until
      there is a ShaDa file, though `:mark 1` does, as in Neovim; a mark
      `A`–`Z` in a buffer that was wiped is where it was set, not where
      its line has since gone.
- [x] **Automatic marks:** `'[` `']` (last changed or yanked text), `'<`
      `'>` (last Visual area), `''`/` `` ` (before the last jump), `'"`
      (position when the buffer was last left), `'^` (where Insert mode was
      last stopped), `'.` (last change), `'(` `')` `'{` `'}` (sentence and
      paragraph around the cursor). Each command leaves `'[`, `']` and
      `'.` where Vim's leaves them, which is not always where one would
      guess: after `J` they are the join and the end of the line, after a
      delete both are where it began, `'.` after a join is the line that
      went, a yank into the black hole sets none, a put that finds nothing
      sets both at the cursor. A column may be past the end of its line;
      it is brought in when the mark is used or read. The Visual area
      belongs to the buffer, as in Vim, and after a put over a selection
      it is what was put. *Not yet:* `'(` and `')` come with the sentence
      motions (step 1.7) and answer as not built; `'"` is not remembered
      between runs (step 5.4).
- [x] **`m{a-zA-Z}`, `m'`, `` m` ``, `m[`, `m]`, `m<`, `m>`, `:mark`, `:k`.**
- [x] **Jumps:** `'x` to the first non-blank of the line, `` `x `` to the
      exact position; `g'` and `` g` `` without changing the jump list;
      `]'` `['` `` ]` `` `` [` `` to the next and previous lowercase mark.
      An uppercase mark in another file opens that file. `''` is Vim's
      `setpcmark` and `checkpcmark`: `G gg / ? n N * # % { } H M L`, a
      jump to a mark, `:s`, undo, redo and a block object (`i(`, `a{`) set
      it where they start, and a jump that ends where it began, or whose
      starting line was deleted by the command, leaves it as it was.
      `E20` for a mark that is not set, `E78` for a name that is no mark,
      `E19` for a mark below the last line. A jump that fails still
      leaves the cursor aiming for the column it is in.
- [x] **As motions:** `d'a` is linewise, ``d`a`` characterwise and exclusive,
      and what it deletes goes to register 1 however small.
- [x] **In ranges:** `:'a,'bd`, `:'<,'>` (already used by Visual `:`). Any
      mark, for the commands that take a range; `:'a` goes to its line.
      (`:d` itself is step 2.2.)
- [x] **Marks move with the text.** Lines inserted or deleted above shift
      a mark; deleting the marked line deletes the mark (lowercase) —
      except with `:lockmarks` and `:keepmarks`. Undo puts marks back, with
      the 0.13 rule that a mark moved since is not put back. Vim does not
      follow characters: lines put in or taken out move the marks below
      them, a line joined on takes its marks to the line it joins, and
      typing in a line moves nothing (`mark_adjust` and `mark_col_adjust`,
      ported). `a`–`z`, `''`, `'.`, `'^` go with a deleted line; `A`–`Z`
      and the Visual area stay on its place. Undo and redo move marks by
      the blocks of lines they change, as Vim's do, then put back each
      mark `a`–`z` the change took away and the Visual area as it was
      when the change was made. *Not yet:* `:lockmarks`, `:keepmarks` and
      `:keepjumps` come with the command modifiers (step 2.1).
- [x] **`:marks`** (optionally for given marks), **`:delmarks`** (`a-d`,
      `!` for all lowercase), with tab completion. `:marks` prints as Vim
      does, in Vim's order, the line's text or for a mark in another file
      the file's name; the errors are Vim's (`E283`, `E471`, `E474`,
      `E475`, `E488`, `E191`). *Not yet:* Tab completes the commands'
      names, not their arguments.
- [x] **`MarkSet` event.** For `m`, `:mark`, `:k` and `set_mark/2`, and
      with line and column 0 for `:delmarks` and `delete_marks/1`; of the
      marks `a`–`z` and `A`–`Z`.
- [x] The buffer view's existing `marks` field is the home for per-window
      marks (`''`, `'<`, `'>`); buffer marks move into `Core.Buffer`. The
      view keeps `''` alone: the Visual area turned out to be the
      buffer's in Vim, and is kept there.

For scripts: `mark/1`, `marks/0`, `set_mark/2`, `delete_marks/1`.

**Done when:** oracle cases mixing edits, marks and undo agree. They do:
some 600 fixed cases in `test/oracle/marks_test.exs`, and the generated
cases now set marks, jump to them and give them to operators, and compare
`a b [ ] < > ' . ^` after every case (10,000 of each kind).

What the oracle had to be taught on the way: its text is now read from a
file, as an editor's is. Put in through the API it was itself a change,
which left `'.` set, `''` unset and a first entry in the change list.

Differences, written down rather than copied:

- Given `'A` for a mark in another file, an operator is called off, as in
  Vim. Neovim goes to the file and works from the line number the cursor
  had in the file it left.
- After an operator given `g'` or `` g` ``, Neovim's `.` waits for a mark's
  name to be typed: it does not keep the one that was used. Here `.`
  repeats with the same mark.
- Vim's slip after ``d`x`` for a mark that is not set (the next delete
  goes to register 1) is copied, because the generated cases find it.
- (Closed by step 1.4: the mark `'.` after text is typed by a mapping is
  where the text begins, as in Vim, which takes the characters that are
  waiting together.)
- With `'inccommand'` (step 1.14) Neovim's preview of `:s` leaves `''` on
  the first match; the oracle runs with it off.

## 1.3 Jump list and change list

Before this step `Ctrl-O`, `Ctrl-I`, `g;`, `g,` and `gi` answered "not in
this version".

- [x] **Jump list per window,** up to 100 entries, entries for a line
      merged; a "jump" is what Vim calls one: `'`, `` ` ``, `G`, `/`, `?`,
      `n`, `N`, `%`, `(`, `)`, `[[`, `]]`, `{`, `}`, `:s`, `:tag`, `L`, `M`,
      `H`, and opening another file. The list is Vim's `setpcmark`,
      `cleanup_jumplist` and `get_jumplist`, ported (`Core.Jumps`): what
      sets `''` adds the place it is set to, `m'` included; of two places
      on one line the later is kept; and a newest place on the line the
      cursor is on is dropped, so that a jump which went nowhere leaves
      nothing to go back to. The places move with the text as marks do,
      and one on a deleted line stays where the line was. *Not yet:* `(`,
      `)`, `[[` and `]]` come with step 1.7 and `:tag` with step 5.8.
- [x] **`Ctrl-O`, `Ctrl-I`/`<Tab>`** with counts; crossing into another
      buffer opens it; **`:jumps`**, **`:clearjumps`**. The first `Ctrl-O`
      puts the place it is pressed at on the list, so that `Ctrl-I` can
      come back to it. After an operator and in Visual mode the keys do
      nothing, as in Vim. A place on a line that is no longer there is not
      gone to (`E19`), but the window is at it in the list. `:jumps` prints
      as Vim does: how far each place is from the window's, its line and
      column, the line's text or the other file's name, and `>` at the
      window's place.
- [x] **`'jumpoptions'`:** `stack` (browser-like), `view` (restore the
      scroll position), `clean` (drop entries for wiped buffers). With
      `stack`, a jump made after going back drops the places that lay
      ahead, and only a place right before its like is dropped. With
      `clean`, which is there unless taken out, the places of a buffer
      that is deleted go out of every window's list. *Not yet:* `view`
      is taken and does nothing; without `clean` a place in a deleted
      buffer is stepped over, where Vim would read the file again.
- [x] **`:keepjumps`** runs a command without adding entries. *Not yet:*
      it comes with the command modifiers (step 2.1).
- [x] **Change list per buffer,** up to 100 positions; **`g;`**, **`g,`**
      with counts; **`:changes`**. A change on the line of the newest
      place, within 79 columns of it, takes that place over; and only the
      first change Vim reports for an undo step may add one, which makes
      the order of its reports matter: a delete across lines is reported
      where it begins before the lines below are joined on, lines changed
      as lines (`3cc`) are reported below the first line and then on it,
      a typed line break where the cursor was. `g;` is no jump. `E662`,
      `E663` and `E664` at the ends and for an empty list. Each window is
      somewhere of its own in the list; the one that makes a change is
      after the newest place.
- [x] **`gi`** inserts where Insert mode was last stopped (`'^`), or at
      the cursor when it never was; a count types the text that many
      times; said again with `.` it is `i`.
- [x] A split copies the jump list of the window it came from.

For scripts: `jumplist/0` and `changelist/0` (Vim's `getjumplist()` and
`getchangelist()`, for the focused window).

**Done when:** the oracle agrees on both lists. It does: some 300 fixed
cases in `test/oracle/jumps_test.exs`, and the generated cases now go
along both lists and use `gi`, and compare every place of both lists, and
where the window is in each, after every case (10,000 of each kind).

What else the generated cases found on the way:

- A command that fails in the interpreter (keys that are no command, `.`
  with nothing to repeat, `;` with nothing to find again) is a command
  all the same: it clears what a failed ``d`x`` left behind (step 1.2).
- A put over a selection with nothing in the register is an undo step
  even when nothing was selected to delete.
- `Ctrl-O` that goes nowhere still tidies the list, and `:jumps` tidies
  it for good.
- Insert mode entered and left with nothing typed begins no change; and
  undoing what was typed in one stay there is one change to the list, on
  its first line, however many edits it was.
- `3J` on the only line joins nothing, but Vim writes the line back: a
  buffer whose lines were all deleted has a line again, and `cc` after it
  yanks that line.
- Where every line was deleted, a put over a selection ends by deleting
  an empty last line, whatever was put; a put from `"_` there puts an
  empty text, and undoing it says the first line was changed. An undo
  step knows whether the buffer had no lines on its other side, so that
  undoing what was typed there leaves a buffer with no lines again.
- A put over a selection that reached the end of its line goes after the
  character before it, which is where `'[` then is when the text put
  begins with a line break. A put that finds nothing in the register,
  over a selection of nothing but the place after the last character,
  leaves `'[` and `']` on that place.

Differences, written down rather than copied:

- While a window shows one buffer, the places of its jump list that are
  in another are not moved when that other buffer's lines are (Vim moves
  them in every window). They are right again as far as the lines above
  them were left alone.
- `jumplist/0` reads the list tidied and leaves it as it is; Vim's
  `getjumplist()` tidies it for good.
- The 79 columns of the change list are Vim's `'textwidth'` when that is
  set (step 1.11).
- Neither list is kept from one run to the next (the ShaDa file, step
  5.4).
- `gi` after an operator or in Visual mode is, in Vim, an object with no
  name: nothing happens, except that the cursor has already gone to where
  Insert mode was last left. That is copied, because the generated cases
  find it.
- `.` after `V"_p` over the one line of a buffer whose lines had all been
  deleted leaves two empty lines in Neovim and one here.
- Where every line was deleted, Vim undoes a put (`p`, `o`) by a block of
  lines that takes in the one empty line the buffer shows. The places of
  the change list that are older than the put can then be a line or two
  from Neovim's once it is undone and another change made (`dGpuvp`).
  The text, the cursor and the marks are the same.
- `d` over a selection of nothing but the place after the last character
  of the last line leaves Neovim's cursor on that place, in Normal mode;
  here it is on the last character.

## 1.4 Macros

Before this step `q` and `@` answered "not in this version".

- [x] **`q{0-9a-zA-Z"}`** starts recording typed keys into a register (an
      uppercase name appends); **`q`** stops. Keys are recorded as typed,
      before mappings apply. The typeahead keeps them as they are read
      (`Core.Typeahead`): the keys of a mapping's left side, not what they
      stand for, and nothing that a mapping, a register or a script put
      in. The `q` that ends the recording is left out, with whatever was
      read along with it. The keys are the register's text, as characters:
      a capital adds to the end of what the register holds, `"` is
      register 0, and the unnamed register goes on naming what it named.
      As in Vim, the character `f`, `t` and `r` take is followed by an
      `<Ignore>`, and a name that is no register is a command that failed.
- [x] **`@{reg}`** runs a register as keys, `@@` repeats, a count repeats
      it; `@:` repeats the last command line; `@=` runs the result of an
      Elixir expression. A failing command stops the macro. The register's
      keys go in front of what is waiting, to be read as the right side of
      a mapping is, once for each of the count; a command that fails drops
      what is left of them all, and the keys typed after are still read.
      Any register that can be read can be run (`".`, `"-`, `"*`); `E748`
      with no register run before, `E354` for `%` and `#`, `E30` with no
      command line, `E29` with nothing inserted, and nothing said for a
      register that holds nothing. After an operator `@` calls it off; in
      Visual mode it runs on the selection. While a register is being run
      `q` does nothing.
- [x] **`:@`, `:*`, `:@@`** run a register as Ex commands, per line of a
      range. `:[addr]@{reg}` goes to the line and makes each line of the
      register a command line; `:@@` runs the one run last and `:@:` the
      last command line. *Not yet:* `:*` is the range of the Visual area,
      as it is in Vim unless `'cpoptions'` has `*`.
- [x] **Recursion** (a macro that calls itself) runs until a command fails;
      `Ctrl-C` stops it.
- [x] **Recording shows** in the mode message ("recording @a") and in the
      status line item; `RecordingEnter` and `RecordingLeave` fire;
      `reg_recording()` and `reg_executing()` are readable from scripts.
      The status line says `recording @a` after the mode; there is no
      separate mode message. `reg_recording/0`, `reg_executing/0` and
      `reg_recorded/0`; `RecordingLeave` is given the register's name and
      the keys.
- [x] **`.` inside a macro** and a macro inside `:normal` behave as in Vim.
      *Not yet:* `:normal` is step 2.2.
- [x] In 0.13 plain `Q` belongs to multiple cursors (1.16); `@@` and the
      mapping a user makes stand in for the old "replay last recording".

**Where:** recording is a field of `Core.Vim` (there is a `recording` flag
already); playback goes through the typeahead buffer of step 0.6.

Three things Vim does for any keys that are not typed came with this
step, for mappings (step 0.6) as much as for registers:

- **One undo step.** Vim ends an undo step when it takes a typed key, not
  when a command ends: all that a mapping or a register changes is undone
  by one `u`, and `3@a` is one step. A command that comes of keys that
  were not typed, with no typed key since the command before, joins that
  command's step (`{:joined, command}` to `Core.Buffer`).
- **Where undo puts the cursor.** In this Neovim an undo puts the cursor
  where it was when the action began, which for a register is before the
  motions it starts with (`qa0ix<Esc>q`, `@a` from the middle of a line,
  `u`: the cursor is back in the middle). An undo that is part of what a
  register does takes back what the register changed before it and no
  more, whatever its count, as vi's did.
- **Text goes in at once.** Typing in Insert mode, Vim takes the plain
  characters that are already waiting together, up to a hundred of them:
  the text a register types is one change where it begins, so `'.` and
  the change list say so.

**Done when:** recorded macros replay identically in the oracle. They do:
some 230 fixed cases in `test/oracle/macros_test.exs`, and a sixth kind of
generated case records a register, does something between, and runs it
(with a count, with `@@`, then undone), compared as the others are.

What else the generated cases found on the way:

- An undo or a redo of more steps than there are does those there are and
  is then a command that failed: in a register, what came after it is
  dropped.
- A mark that is set is forgotten by the change before it: undoing that
  change does not put the mark back (Vim's `u_update_named_mark`, read in
  Neovim's source; step 1.2 had guessed at it).
- Vim clears what a failed ``d`x`` left behind (step 1.2) at the end of
  any command that is no operator and no `x`, `D`, `Y` and the like: `q`,
  `@` and a jump that fails are such commands.
- Redo puts the cursor where it was before the change when that place is
  in or beside any block the change made, whichever comes first.
- Lines put into a text that is one empty line are kept for undo together
  with that line (Vim's `buf_is_empty()` in `do_put`): undone, what was
  marked on it is forgotten, as if the line had been replaced.
- `.` types text again at once, also when it was typed in pieces the
  first time (a register's text with an `<Ignore>` in it).
- Vim keeps a line for undo once in a step. When a register changes a
  line, another, and the first again, an undo gives the first back once,
  before the other: `'.` is then on the other. A line that lies in a
  longer block kept before is not kept again at all. (Vim's
  `u_savecommon`, which looks for the line among the ten blocks kept last,
  as long as no lines came or went, and moves it to the front.) An undo
  and a redo here give the blocks back in that order.
- `.` records an `<Ignore>` when the change it repeats began with a
  command that read a character (`cfx`), as when that command is typed;
  and as the text of the change is read after that character, a `q` right
  after such a `.` does not take the `<Ignore>` away with it.
- A command that changes nothing (`~` on a space) still keeps its line
  for undo, and an undo says that line was changed, wherever the register
  that ran it began.
- A Backspace that joins the line above the one typing began on (`i<BS>`
  at the start of a line): Vim keeps that line for undo and then the two
  it joins, so an undo gives back the two and then the one, and `'.` is
  on the lower line; a redo goes the other way round. What is typed after
  the join, line breaks and all, belongs to the block of the two lines:
  an undo moves the marks once, by how many lines there are by then
  (`o<BS><CR>` moves none).

Differences, written down rather than copied:

- A key that types nothing is, in a register, the character U+0080 and
  Vim's two characters after it (`<BS>` is U+0080, `k`, `b`); Vim has the
  byte 0x80 there, which is no text. A register stays text here, and can
  be put, edited and yanked back; put in a buffer it shows as Vim's does.
- A `Ctrl-J` that was recorded is a line break in the register; in Vim it
  is a NUL inside one line.
- After an undo of what a register did, `'[` and `']` can be a line from
  Vim's when the register typed line breaks (`o<CR>`), and after a redo
  the cursor too: Vim keeps the lines of one stay in Insert mode for undo
  in more pieces than are counted here (the undo tree, step 1.13).
- A line break that is typed and taken back with Backspace in the same
  stay in Insert mode (`i<CR><BS>`), undone: `']` is a line further down
  than Vim's and `'^` is forgotten. Marks move here with each edit that is
  taken back; to Vim the stay is one block, as long after as before, and
  moves none (step 1.13).
- `@_` and `@/` run register 0, as they do in Vim.
- `@:` runs the last command line that was typed; one a script ran
  (`ex/1`) is not it.

## 1.5 Visual block, Select mode, the rest of Visual

Before this step: `v` and `V`, operators on the selection, `o`, `gv`, `p`.

- [x] **Blockwise Visual `Ctrl-V`:** a rectangle by virtual columns; `$`
      extends every line to its end; `o` and `O` move to the other corners.
      What a block is on one line (which characters, and what becomes of a
      tab an edge cuts) is `Core.Block`, Vim's `block_prep` ported step by
      step; the corners and columns are Vim's `get_op_vcol`.
- [x] **Block operators:** `d`, `y`, `c` (same text on every line),
      `I` and `A` (insert or append on every line, shown on the first while
      typing), `r{char}`, `<` `>` (shift from the block's left edge), `J`,
      `u`, `U`, `~` (and `gu`, `gU`, `g~`, on any selection), `:` with the
      range. `D` and `C` take every line to
      its end; `X` and `Y` take the block; `S` and `R` the lines. `r` works
      on any selection. *Not yet:* `Ctrl-A`/`Ctrl-X` and
      `g Ctrl-A`/`g Ctrl-X` (they come with step 1.8, which has the Normal
      mode commands).
- [x] **Blockwise registers:** `p` puts a block as a block, padding short
      lines; `zp`, `zP`, `zy` do it without trailing spaces. Over a
      selection: lines go below a block (`p`) or above it (`P`), a block
      goes where the block was, and one line of characters goes into every
      line of the block (Neovim's rule). A capital register adds lines to
      a block and keeps it a block.
- [x] **Short lines and tabs:** a block through a tab splits it as Vim
      does. *Not yet:* `'virtualedit'=block` lets the block reach past
      line ends (the option is step 4.3's).
- [x] **Switching kinds:** `v`, `V`, `Ctrl-V` from one Visual mode to
      another keep the area; the same key leaves Visual mode. So does
      `Ctrl-\ Ctrl-N` (and `Ctrl-\ Ctrl-G`), keeping the column the cursor
      aims for; `Escape` makes that the column the cursor is in.
- [x] **`gv`** reselects with the same kind (and to the end of every line,
      for a block made with `$`); typed while a selection is made it goes
      to the one before, and back; `'<` `'>` hold the last area per buffer.
      `gV` says that the key `<Select>` is not to select it again.
- [x] **`1v`** selects the same amount of text as the last Visual area: a
      count before `v`, `V` or `Ctrl-V` (Vim's `Visual.resel`, kept with
      the buffer here; in Vim it is one for the whole editor).
- [x] **`'selection'`** (`inclusive`, `exclusive`, `old`) decides whether
      the character under the cursor is in the area and whether the cursor
      may go past the end of the line. It reaches operators, the motions
      that end on a last character (`e`, `f`, `t`, `%`, `g_`), text
      objects, the block's right edge, `O`, the count before `v`, puts,
      and what is drawn as selected.
- [x] **Select mode:** `gh`, `gH`, `g Ctrl-H`; `Ctrl-G` toggles between
      Visual and Select; a printable key replaces the selection and starts
      Insert; Backspace deletes it; `Ctrl-O` runs one Visual command;
      `Ctrl-R {register}` names the register for what is deleted;
      `'selectmode'` (`cmd`, `key`) and `'keymodel'` (shifted cursor keys
      start and extend a selection, unshifted ones end it). The modes are
      `s`, `S`, `CTRL-S`, and `vs` for the one command after `Ctrl-O`.
      *Not yet:* `'selectmode'` `mouse` has no mouse selection to act on
      (step 4.9); in Insert mode a shifted cursor key begins no selection
      (it needs `Ctrl-O` there, step 1.10); a Visual-mode mapping used in
      Select mode is to run in Visual mode and come back (`<Select>` is
      taken; `:vmap` and `:smap` are step 2.5's).
- [x] **Repeating a Visual operation is semantic** (Neovim's rule, unlike
      Vim's): `.` types the keys of the selection and of the operation
      again where the cursor then is, so `viwd` then `.` deletes the word
      there whatever its size. A count given to `.` goes before those keys
      (`2.` after `vld` is `2vld`, and stays). Which keys are kept is
      Neovim's rule: not one that only beeped; a search that moved the
      cursor; never a scroll. `D`, `X`, `C`, `S` and `R` are repeated as
      the operator they stand for (`vD` then `.` is `vd`). A selection
      that `gv` made is given as much text again (`1v` and the operation);
      one that was moved by a scroll or was in Select mode likewise for an
      operator, and a put over it is repeated as the put alone. When a key
      typed again fails, the rest is dropped and the selection ends.
- [x] **Remaining Visual keys of this step:** `Ctrl-\ Ctrl-N`,
      `Ctrl-\ Ctrl-G`, `Ctrl-G`, `<BS>` and `Ctrl-H` in Select mode,
      `Ctrl-O`. (`v_K`, `v_Ctrl-]`, `v_!`, `v_=`, `v_gq`, `v_gJ`, `v_gw`
      and `v_g?` come with the steps that have their Normal mode
      commands: the tables in [keys.md](keys.md) name them.)

**Where:** `core/block.ex` (a block on one line), `core/vim.ex` (the mode
`:visual_block`, Select mode, the keys kept for `.`), `core/buffer.ex`
(block edits, `block_typing` for what is typed into every line, the
region of a selection under `'selection'`), `core/frame.ex` (drawing).

**Checked by:** `test/oracle/visual_block_test.exs` (some 700 fixed
cases, on a text with a short line, an empty line and tabs),
`test/oracle/select_test.exs`, `test/oracle/selection_test.exs` (the same
cases under each value of `'selection'`), the generated kinds `:block`
(with and without tabs) and `:select`, the kinds `:visual` and `:block`
run again with `'selection'` `exclusive` and `old`,
`test/core/block_test.exs`, and the spex `44` and `45`.

What the oracle found on the way, beyond the block itself:

- Vim works out the screen cell of a cursor on a tab again only when the
  cursor has moved. In Normal mode that cell is the tab's last, at the
  near end of a selection its first: a cursor that stays where it is
  while a selection begins (`<C-v>0`, `<C-v>o`) goes on aiming for the
  last cell. The view keeps the cell as last worked out (`vcol`). `O`
  sends the cursor to its place by screen column, and so works it out
  again.
- After a block yank the cursor is on the block's upper left corner, and
  when it was there already it goes on aiming for the column it was in,
  also where that is past the end of the line.
- `gv` selects the area as it was, also where the text has got shorter
  since: its ends may be after the end of their lines.
- `A` on a selection that is no block types at the selection's end as it
  stands, and one character further only when that end is in another
  screen column than the selection's first column (Vim compares two
  columns it works out for a block). After `$` it has not worked them
  out, and types before the last character of the line. `I` types where
  the selection begins, at the first column if it was started there.
- `:` over a selection leaves the cursor where the selection begins.
- `r<CR>` on a block breaks every line where the block was, and moves
  the marks below each new line from the line after the next (a mark on
  the line right under a broken one stays).
- A redo of a step that changed nothing (`x` on an empty line, undone)
  brings the cursor back to the line the step was made on.
- A put begins by keeping the place below the cursor's line for undo; a
  block that is typed into on one line keeps the place below it; lines
  that a block operator kept and did not change (a block delete on empty
  lines) are still given back by an undo, in their turn. A put over a
  selection with nothing in the register deletes the selection, and an
  undo gives it back with the place below it.
- `Escape` in Visual mode makes the column the cursor is in the one it
  aims for (after `v$<Esc>`, `j` no longer goes to the end of the line);
  leaving with `v`, or `Ctrl-\ Ctrl-N`, keeps the column aimed for.
- A put that fails is still what `.` repeats, with the count it was
  given (`p2.` with nothing in the register, a yank, `.` puts twice).
- A paragraph object over a selection that runs out of text takes what
  there was and has failed all the same; a word or a quoted string leaves
  a block a block (only brackets make it a selection by characters).
- With `'selection'` exclusive Vim remembers that a motion left the
  cursor after its character, and the next `e`, `f` or `t`, and the word
  objects that look for a word's end, step back first. A quoted string
  is looked for in one line, and where it is not found a selection made
  backwards over two characters is left as one made forwards.
- With `'selection'` old a one-line register is put into the lines of a
  block only where the column is on a character.
- `Ctrl-O` in Visual mode is called off (it is Select mode's key).
- The column the cursor aims for after a yank is worked out when the
  command is over: from the cell Vim last worked out for the cursor, when
  the cursor is where it was, and from where it is otherwise. A yank of
  more lines than `'report'` says so and draws the window first, while the
  cursor is still at the upper end of the selection, which may be after
  the end of its line: the cursor then goes on aiming for that place
  (`vkkky` and `j`), and after a yank of fewer lines for the last
  character. For a block Vim sends the cursor to both corners by their
  screen columns, and the cell is the column asked for, unless the corner
  is a tab.
- With `'selection'` exclusive, the note that a motion left the cursor
  after its character (Vim's `select_exclu_adj`) outlives the selection
  when an operator ends it without stepping the cursor back (`vebd`: the
  selection is one place; `veD`, `veC`, `veI`: the capital operators
  take the selection as lines, and step nothing back). The next
  selection begins with it, a plain `v` too, and its first `e`, `f` or
  `t` steps back first. Leaving Visual mode with `Escape` clears it.
- A put of no text over a selection (a register that holds an empty
  string) changes nothing after the delete, but the cursor's line and the
  place below it were kept for undo, and an undo gives them back first.
- A redo that puts the cursor on a line it was not on before the change
  sends it to the screen column it is in, not to the same character.
- After an undo or a redo the cursor aims for the cell Vim last worked
  out for it, and Vim works that out again only for a cursor that has
  moved: `xu` on a tab leaves the cursor on the tab and aiming for its
  first cell, where before it aimed for its last. In a selection under
  `'selection'` exclusive the cell of a cursor on a tab is always the
  tab's first.
- A cursor sent to a screen column that is inside a tab (`gg` on the
  first line, the corners of a block) has not come to that column, and
  Vim then works its cell out again; sent to the tab's first column it
  keeps the cell it had.
- A case operator that changes nothing (`~` over a tab and a bracket)
  leaves the cursor aiming as a yank does; one that changes a character
  aims for where the cursor is.
- Lines put over the last lines of the text, with the cursor ending
  where it began (`VLp` on the last line, twice): the cursor then aims
  for the first column, because that is where Vim sent it after the
  delete, and the lines were put below it.
- Which keys `.` types again goes by what kind of key it is: a key
  that is no character (`<S-Right>`, `<BS>`, `<PageDown>`) is not typed
  again, and a selection it moved is given as much text again; the plain
  cursor keys, `<Home>` and `<End>` are typed again like any motion.
- A count before `CTRL-V` counts its columns from the cell Vim knows the
  cursor to be in: on a tab its last cell, and after a block was joined
  with the cursor ending where it began, the block's left column.
- `vi{` where only indent stands before the closing brace, on the line
  after the opening one, takes the line break and the indent, selected
  from the end backwards; only a pair with nothing at all between its
  brackets fails.
- A put from the black hole register (`"_p`) is a put of no text, not
  a failure: an undo step, and the cursor then aims for the column it is
  in (after `$` it no longer goes to the end of every line).
- Vim's shift of a block (`<C-v>…>`) sets its state to Insert mode for
  each line and gives up on a line that ends before the block without
  setting it back. Until the next command the cursor's cell is worked
  out as in Insert mode: on a tab, the tab's first.
- A join over a block leaves the cursor in the cell of the block's corner
  only when the lines joined on were the last of the text: otherwise
  Vim deletes them with its cursor on them, and works the cell out again.
- A redo places the cursor by every block of lines the step kept, changed
  or not: after `yy<C-v>jp`, `u` and `Ctrl-R` the cursor is on the block's
  first line, which was kept for the delete, not on the line put.
- The step back that a motion of the last selection left to come is
  taken by a word object on a new selection too (`v2aw` after `veS`),
  where Vim's end_word() is the one that looks.
- Vim works out the cell a cursor is in only when the cursor has moved.
  A motion in Normal mode that leaves it where it is (`0` in the first
  column, a `b` that finds nothing) goes on from the cell Vim had for it,
  and after a yank of a block that is the cell of the block's far
  corner: `w<C-v>0y0G` on a line that begins with a tab ends on the
  character after the tab. A yank now leaves that cell with the cursor
  as well as the column it aims for, and it is kept through `v` too.
- When Insert mode is left on a tab Vim works the cell out again, as
  Normal mode has it, also in the first column where the cursor does not
  step back: `i<Esc>j` on a line that begins with a tab aims for the
  tab's last cell. (It was taken to be the first.)
- Lines put over a selection by characters: Vim splits the line, puts
  the lines in between, and moves what is marked below by the lines and
  the split, also marks left on lines that are gone (the change list's,
  after every line was put over). Where the text had no lines it then
  deletes the empty line the split left, moving no mark and keeping
  nothing for undo: `V}iwp` and then `.`.
- `;` and `,` given to an operator are read again when `.` repeats it:
  they look for what was looked for last by then, which a find typed
  since has changed, also one that failed (`d;`, `fz`, `.` deletes
  nothing). This was wrong in Normal mode before: `.` looked for what
  `;` had found the first time.
- `f` and `t` that fail after the cursor stepped back for
  `'selection'` exclusive step forward again only from a character that
  is after the selection's start: not from the end of the line above,
  where a step back from the first column went.
- In one undo step, a line is kept by itself again when it was kept
  before only as one of several lines (a macro that begins with `guG` and
  then types into one of the lines): an undo gives back the line and then
  the lines.

Differences, written down rather than copied:

- After `<C-v><` has left a line shorter than the block's column, Vim's
  cursor is past the end of the line until a command moves it, and the
  next command begins there (`i` types after the end). Here the cursor is
  on the last character. (As with `vwowd`, step 1.3.) The same after a
  `J` that fails over a block whose cursor was after the end of the last
  line, and after `<C-v>>` on a line that ends in the block: a put with
  nothing in the register then leaves `'[` and `']` one column further
  right in Vim.
- A line break typed while a block is changed or typed into (`<C-v>jcx<CR>`):
  undone and redone, `'.` is on the first line in Vim, whose kept lines
  grow with what is typed; here it is on the line after. (Vim's own
  documentation says a block change cannot take a line break.) Likewise
  a line break typed over a selection that took a line break
  (`vc<CR>one<Esc>u` on an empty line): `']` is one line further down
  here. Both are step 1.13's, with Vim's list of kept lines.
- The size a count before `v` selects again is kept with the buffer; in
  Vim it is one for all buffers. So is the note of `'selection'`
  exclusive that outlives a selection.
- A put of lines over a selection by characters (`yyvjp`), undone and
  redone: Vim keeps the split of the line and the put as two blocks, and
  after the redo `'.` is on the line put; here it is one block, and `'.`
  is on the line above. (Step 1.13.)
- With `'keymodel'` `startsel`, `.` after an operation on a selection
  that a shifted cursor key began: Neovim types the cursor keys again
  without beginning a selection, and the operator is left waiting for a
  motion. Here the selection is begun again and the operation done.
- `'report'` is read for the column a yank leaves the cursor aiming for,
  and not yet for the messages (`3 lines yanked` and the like are said
  for more than two lines whatever it is set to).
- `gv` works out the column the cursor aims for from where the cursor is;
  Vim puts back the column it last aimed for when the area was left,
  which can be older than the cursor's place. For a block made with `$`
  both select to the end of every line again.
- `A` after `$` on a selection that is no block: Vim compares two columns
  that it has not worked out, and so what it does depends on the Visual
  operation before it; here it is what Vim does first (before the last
  character).
- In Select mode a key is looked up in the mappings made for Select mode
  only; `:vmap`, which is for both modes, comes with step 2.5.
## 1.6 Replace modes

- [ ] **`R`:** typed characters overwrite; `<BS>` restores what was there;
      at the end of the line it appends; a count repeats the typed text;
      `<Insert>` toggles between Insert and Replace.
- [ ] **Virtual Replace `gR`:** replaces screen columns, so a tab is only
      eaten when the text reaches it. **`gr{char}`** is its one-character
      form.
- [ ] `r<CR>` breaks the line; `r` with a count; `r` over a tab honours
      `'expandtab'`.
- [ ] Undo, `.` and abbreviations work as in Insert mode; the mode message
      says `-- REPLACE --` or `-- VREPLACE --`; the cursor takes the shape
      `'guicursor'` gives for `r`.

## 1.7 Remaining motions and scrolling

Each of these is a row in [keys.md](keys.md); grouped here by kind.

- [ ] **Sentences `(` `)`** by Vim's definition (`.`, `!`, `?` followed by
      closers and white space; paragraph boundaries end a sentence).
- [ ] **Sections `[[` `]]` `[]` `][`,** with `'sections'` and
      `'paragraphs'` nroff macros.
- [ ] **Unmatched brackets:** `[(` `[{` `])` `]}`; `[#` `]#` (conditionals),
      `[*` `]*` `[/` `]/` (comments), `[m` `]m` `[M` `]M` (methods).
- [ ] **Word ends backwards `ge` `gE`.**
- [ ] **Screen-line motions:** `g0` `g^` `g$` `gm` `gM` `g<Home>` `g<End>`
      (with wrapping, step 4.1); `gj` `gk` exist.
- [ ] **`go`** to a byte; **`N%`** to a percentage; **`|`** exists.
- [ ] **`gd` `gD`** to the local or global declaration (search-based).
- [ ] **Line motions with all their keys:** `<CR>`, `+`, `-`, `_`, `Ctrl-M`,
      `Ctrl-N`, `Ctrl-P`, `Ctrl-J`, `<Space>`, `<BS>`, `Ctrl-H`, the arrow
      and Home/End/Page keys with Shift and Ctrl.
- [ ] **`'whichwrap'`** lets `h`, `l`, `<Space>`, `<BS>` and arrows cross
      line ends; **`'startofline'`** decides whether `G`, `gg`, `Ctrl-D` and
      others keep the column.
- [ ] **Scrolling leftovers:** `z<CR>` `z.` `z-` (as `zt zz zb` but to the
      first non-blank), `z+` `z^` (next and previous page), `zN<CR>` (set
      the window height), `'scroll'` and a count for `Ctrl-D`/`Ctrl-U`,
      `'scrolljump'`, `'window'`.
- [ ] **Exclusive, inclusive and linewise** are attributes of each motion,
      with Vim's two special cases (`o_v` rules in 1.15; an exclusive motion
      ending in column 1 becomes inclusive on the line before, and linewise
      if it also started at or before the first non-blank).
- [ ] **Keys that are only prefixes or aliases** (`[`, `]`, `g`, `z`) show
      their pending state in `'showcmd'`.

**Where:** `core/motion.ex`, the `@motions` table in `core/vim.ex`.

## 1.8 Remaining operators and Normal commands

- [ ] **`Ctrl-A` `Ctrl-X`** on the number at or after the cursor, with
      `'nrformats'` (`bin`, `hex`, `octal`, `alpha`, `unsigned`, `blank`),
      negative numbers, leading zeros kept, counts.
- [ ] **`!{motion}` and `!!`:** filter lines through a program (needs 2.8).
- [ ] **`g?{motion}`, `g??`:** rot13. **`g@{motion}`:** call
      `'operatorfunc'` (an Elixir function), which is how a plugin defines
      an operator.
- [ ] **`gJ`:** join without inserting spaces; **`J`** in full: removes
      leading white space and comment leaders (`'formatoptions'` `j`),
      two spaces after a period with `'joinspaces'`.
- [ ] **`gp` `gP`** (cursor after the text), **`]p` `[p` `]P` `[P`** (put
      with the indent of the current line).
- [ ] **`&`** repeats the last `:s`; **`g&`** on all lines with its flags
      (with 1.14).
- [ ] **`ga`, `g8`, `:ascii`:** the character under the cursor as decimal,
      hex, octal, and its UTF-8 bytes; composing characters listed.
- [ ] **`Ctrl-G`, `g Ctrl-G`:** file name, position, word and byte counts
      (also for a Visual area).
- [ ] **`K`:** run `'keywordprg'` on the word (default `:Man`; `:help` in
      help and Vim files; with a language server attached, hover).
- [ ] **`ZZ` `ZQ`** (write and close; close without writing), **`ZR`**
      (restart, 8.4).
- [ ] **`U`** undoes all latest changes on one line (with 1.13).
- [ ] **`gs`** sleeps; **`Ctrl-L`** redraws and, by Neovim's default
      mapping, clears search highlight, updates diffs and clears extra
      cursors; **`Ctrl-C`** interrupts; **`Ctrl-\ Ctrl-N`** goes to Normal
      mode from any mode; `Ctrl-\ Ctrl-G` likewise.
- [ ] **`'tildeop'`** makes `~` an operator; **`'casemap'`** controls case
      folding of special characters for `gu`, `gU`, `~`.
- [ ] **`<Del>`** as `x`, and in a count deletes the last digit.
- [ ] **`gI`** inserts in column 1; `o` and `O` continue comment leaders
      (`'formatoptions'` `o`, `r`).

## 1.9 Text objects

Today: words, quotes, brackets, paragraphs.

- [ ] **Sentences `is` `as`.**
- [ ] **Tags `it` `at`:** the innermost matching XML or HTML tag pair,
      repeating to select the next outer pair.
- [ ] **Whole buffer `al`, inner line `il`** (new in 0.13).
- [ ] **Counts:** `2aw`, `3ap`, `2i(` select more or outer levels.
- [ ] **In Visual mode an object extends the selection,** and repeating it
      grows the area (`vipip`, `vi(i(`).
- [ ] **Quote objects follow Vim's line rules:** only on one line, the
      quote the cursor is in is found by counting from the line start,
      `'quoteescape'` for escaped quotes, `a"` takes trailing white space,
      `2i"` includes the quotes.
- [ ] **Bracket objects** skip brackets inside strings as `%` does (with
      `'matchpairs'`), and `i(` on an empty pair or one spanning lines
      behaves as Vim's.
- [ ] Syntax-tree objects (`an`, `in`, `]n`, `[n`) come with step 7.1.

**Where:** `core/text_object.ex`.

## 1.10 Insert mode

Today: the entry commands, `Ctrl-W`, `Ctrl-U`, `Ctrl-R {reg}`, arrows.

- [ ] **A count repeats the insert:** `3ix<Esc>`, `5o…`, `3A…`.
- [ ] **`Ctrl-O {command}`** runs one Normal command and returns;
      `Ctrl-\ Ctrl-O` the same without moving the cursor.
- [ ] **`Ctrl-T` `Ctrl-D`** shift the line by `'shiftwidth'`; `0 Ctrl-D`
      removes all indent, `^ Ctrl-D` removes it for this line only.
- [ ] **`Ctrl-V` / `Ctrl-Q {key}`** insert literally; `Ctrl-V` 065, `u20ac`,
      `x41`, `o101` insert by code; `Ctrl-Shift-V` likewise.
- [ ] **`Ctrl-K {c1}{c2}`** inserts a digraph, from the table of RFC 1345
      (about 1,300 pairs); `:digraphs` lists and defines them; `'digraph'`
      allows `c1 <BS> c2`.
- [ ] **`Ctrl-A`** inserts the last inserted text again; **`Ctrl-@`** does
      and leaves Insert mode.
- [ ] **`Ctrl-E` `Ctrl-Y`** copy the character from the line below or above.
- [ ] **`Ctrl-G u`** starts a new undo step; **`Ctrl-G U`** keeps the next
      cursor move in the same step; **`Ctrl-G j` `Ctrl-G k`** move a line
      to the column where the insert began.
- [ ] **Cursor keys end the undo step,** and with Shift or Ctrl move by
      words or to the buffer ends; `<Home>` `<End>` `<PageUp>` `<PageDown>`
      `<Del>`; the wheel scrolls without leaving Insert mode.
- [ ] **`'backspace'`** (`indent`, `eol`, `start`, `nostop`) decides what
      `<BS>`, `Ctrl-W` and `Ctrl-U` may delete; `'softtabstop'` and
      `'smarttab'` make `<BS>` and `<Tab>` work in indent steps; `<Tab>`
      with `'expandtab'`, `'vartabstop'`.
- [ ] **`<Insert>`** toggles Replace; **`Ctrl-C`** leaves without firing
      `InsertLeave` or expanding an abbreviation; `Ctrl-[` as `<Esc>`.
- [ ] **`'showmatch'`/`'matchtime'`:** jump briefly to the bracket that the
      one just typed matches. **`'delcombine'`**, **`'infercase'`**.
- [ ] **`Ctrl-]`** expands an abbreviation without adding a character
      (abbreviations themselves are step 2.5).
- [ ] **Events:** `InsertEnter`, `InsertLeavePre`, `InsertLeave`,
      `InsertChange`, `InsertCharPre` (a handler may change the character).
- [ ] **`.` repeats** the whole insert including the keys above; `gi`.
- [ ] Insert-mode completion (`Ctrl-N`, `Ctrl-P`, `Ctrl-X …`) is step 7.4;
      auto-wrapping at `'textwidth'` is step 1.11.

## 1.11 Formatting text

- [ ] **`gq{motion}`, `gqq`, `gw` (cursor stays), Visual `gq`:** rewrap to
      `'textwidth'` (or the window width, or 79), paragraph by paragraph.
- [ ] **`'formatoptions'`,** every flag: `t` `c` `r` `o` `/` `q` `w` `a`
      (automatic reformatting as you type) `n` (numbered lists by
      `'formatlistpat'`) `2` `v` `b` `l` `m` `M` `B` `1` `]` `j` `p`.
- [ ] **`'comments'`:** three-piece, nested and flagged comment leaders, so
      wrapped comment lines get their leader and lists inside comments
      keep their indent.
- [ ] **Auto-wrap while typing** at `'textwidth'` or `'wrapmargin'`.
- [ ] **`'formatprg'`** (filter through a program) and **`'formatexpr'`**
      (an Elixir function, which the language client sets in step 7.2).
- [ ] **`:center`, `:left`, `:right`** with a width or indent.
- [ ] **`'joinspaces'`** and `'cpoptions'` `J` for sentence spacing.

**Where:** new pure `core/format.ex`.

## 1.12 Indenting

Today: `>` `<`, `'autoindent'`, the three tab options.

- [ ] **`={motion}`, `==`, Visual `=`:** re-indent with `'equalprg'`, or
      `'indentexpr'`, or C indenting, or Lisp indenting, in that order.
- [ ] **`'smartindent'`** and **`'cindent'`** with `'cinoptions'`,
      `'cinkeys'`, `'cinwords'`, `'cinscopedecls'`; **`'lisp'`**,
      `'lispwords'`, `'lispoptions'`.
- [ ] **`'indentexpr'` and `'indentkeys'`:** an Elixir function per file
      type returns the indent of a line; typing one of the keys re-indents
      the current line. An indent function for Elixir ships in the box
      (from the syntax tree once 7.1 exists).
- [ ] **`'copyindent'`, `'preserveindent'`** keep the mix of tabs and
      spaces; **`'shiftround'`** rounds `>` `<` to a multiple of
      `'shiftwidth'`; `'shiftwidth'=0` follows `'tabstop'`.
- [ ] **`'softtabstop'`, `'smarttab'`, `'vartabstop'`, `'varsofttabstop'`.**
- [ ] **`:retab`** (with `!` and a new tab stop), **`:>` `:<`** with counts.
- [ ] `>`/`<` in block Visual shift from the block's column (1.5).

**Where:** new pure `core/indent.ex`; `core/buffer.ex` calls it.

## 1.13 Undo tree

Today: a linear undo and redo list of 2,000 steps.

- [ ] **Undo is a tree:** a change after an undo starts a new branch and
      the old one is kept. Each state has a sequence number and a time.
- [ ] **`u`, `Ctrl-R`** walk the current branch; **`g-`, `g+`** walk states
      in time order across branches; **`:undo N`** jumps to state N
      (`:undo 0` to the original text).
- [ ] **`:earlier` and `:later`** by count, by time (`10s`, `5m`, `2h`,
      `1d`) or by file writes (`1f`).
- [ ] **`:undolist`** shows the leaves; **`:undojoin`** merges the next
      change into the previous step.
- [ ] **`U`** (line undo) is itself a change that can be undone.
- [ ] **`'undolevels'`:** the depth; `0` gives Vi's one level; `-1` none;
      setting it closes the current undo block.
- [ ] **What forms one step** follows Vim: a Normal command, a whole
      insert (unless broken by `Ctrl-G u`, a cursor key or `'formatoptions'`
      `a`), an Ex command, one macro replay as its separate commands.
- [ ] **Undo restores** the cursor to where it was before the change (the
      0.13 behaviour), the marks (1.2), and the modified flag when the
      state matches the last write.

Kept on disk between runs by step 5.3.

**Where:** `core/buffer.ex` (the `undo`/`redo` lists become a tree).

## 1.14 Search and substitute

Today: `/ ? n N * #` with highlighting and incremental search; `:s` with
ranges. Patterns are Vim's (step 0.5), and with them came: `*` and `#`
making `\<word\>` with what means something in a pattern escaped, and not
going by `'smartcase'` (nor does `n` after them); `\?` after `?`; `:s`
across lines, `:s/\n//` as a join, the pattern of `:s` ending where Vim
ends it, `~` in a pattern, `E486` and `E35` as Vim words them.

- [ ] **Offsets:** `/pat/e`, `/pat/s+2`, `/pat/b-1`, `/pat/+3` (lines),
      `/pat/;/pat2/` (search again from the match), `//` with a new offset.
- [ ] **`/<CR>`, `?<CR>`, `n`, `N`** reuse the last pattern and offset; the
      direction of `n` follows the last search; a count finds the Nth.
- [ ] **`*`, `#`** match whole words (`\<…\>`) for keyword characters,
      **`g*`, `g#`** without; both set the search register and history.
- [ ] **`gn`, `gN`:** select the next match as a Visual area, or act on it
      as a text object (`cgn`, then `.` to do the next).
- [ ] **`'wrapscan'`** with "search hit BOTTOM" messages and the
      `SearchWrapped` event; **`'ignorecase'`, `'smartcase'`** (today
      smartcase is always on); **`'hlsearch'`**, **`'incsearch'`** as
      options; `v:hlsearch`.
- [ ] **Search count** in the message area (`[3/17]`, capped by
      `'maxsearchcount'`), and `searchcount()` for scripts.
- [ ] **While typing a search:** `Ctrl-G` and `Ctrl-T` step to the next
      and previous match; `Ctrl-L` adds the next character of the match;
      `Ctrl-R Ctrl-W` adds the word under the cursor.
- [ ] **Search history** apart from command history (2.3).
- [ ] **`:s` in full:** flags `&` `c` `e` `g` `i` `I` `n` `p` `#` `l` `r`
      and a count; confirm prompts (`y n a q l ^E ^Y`); any delimiter;
      replacement specials `&`, `\0`–`\9`, `~`, `\u \U \l \L \e \E`, `\n`,
      `\r`, `\t`, a real line break; **`\=`** with an **Elixir**
      expression (the match is available as `submatch(n)`).
- [ ] **`:&`, `:&&`, `:~`, `&`, `g&`**; `:s` with no pattern reuses the
      last search or last substitute as Vim defines; `:smagic`,
      `:snomagic`; the two-and-three-letter repeat forms (`:sg`, `:sc`,
      `:sgi`, `:sr`, `:sI` and the rest of `:help :s_flags`' table), which
      Neovim's index does not list one by one; `:s` with the replacement
      or the closing separator left out; `:s\/`, `:s\?`, `:s\&`.
- [ ] **`'inccommand'`** (`nosplit`, `split`): the effect of `:s` shown
      live while typing, with off-screen matches in a preview window.
- [ ] **`:g` and `:v`** are step 2.2.
- [ ] **`'hlsearch'` drawing** for matches that span lines and for
      zero-width matches; `CurSearch` for the match under the cursor.

## 1.15 Repeat, counts, forced motions

- [ ] **`.` repeats everything Vim repeats:** Visual operations (1.5),
      inserts with counts, `:s` via `&`, an operator with `gn`, a mapping
      that sets `repeat`. A new count replaces the old one.
- [ ] **Counts multiply:** `2d3w` deletes six words; a count after `"x`
      and before the operator both work; `0` is a motion only when no
      count is being typed.
- [ ] **`o_v`, `o_V`, `o_Ctrl-V`:** force an operator's motion to be
      characterwise (and toggle inclusive/exclusive), linewise or
      blockwise: `dvj`, `dVw`, `d<C-v>j`.
- [ ] **An Ex command as a motion:** `d:call search('x')<CR>` and any
      `:` command typed after an operator moves the cursor, and the
      operator acts from the old position to the new, characterwise and
      exclusive (or as `o_v` forces).
- [ ] **`'cpoptions'`:** stored and reported, and every flag Neovim's
      `cpo-` list documents is honoured (`a A b B c C d D e E f F i I J K
      l L m M n o O p P q r R s S t u v W x X y Z ! $ % + > ; ~ _`), each
      tested where its behaviour lives.
- [ ] **`CmdAtom`** fires after each atomic user action (0.13).
- [ ] **`'showcmd'`** shows the pending count, register and operator.

## 1.16 Multiple cursors

New in Neovim 0.13 (`:help multicursor`), so it is part of the base.

- [ ] **Extra cursors in a buffer** at which each action of the main cursor
      is replayed as it is made. Replay is by action, not by keys: Normal
      commands, mappings and macros replay at each cursor; Insert-mode
      typing appears at each cursor as it is typed; a Visual sequence is
      run again per cursor so each selects its own word or block.
- [ ] **`Q`** toggles a cursor at the main cursor's position (`1Q` adds,
      `2Q` removes) and turns follow mode off. **`{Visual}Q`** places one
      on each line of the selection at the cursor column and turns follow
      mode on.
- [ ] **`zq{motion}`** places a cursor at every target of the motion from
      here to the end of the buffer (`zqw` every word, `zqgn` every match,
      `zq*` every occurrence of the word), setting each cursor's Visual
      area so `gv` selects its match. **`{Visual}zq{motion}`** limits it
      to the selection; in a block it acts per line from the block's left
      column. Text objects and `<Cmd>` or `:` mappings are not accepted as
      the motion.
- [ ] **`<C-LeftMouse>`** toggles a cursor under the pointer without moving
      the main cursor or changing window; nothing in Insert mode.
- [ ] **Follow mode** (`q=`, `1q=` on, `2q=` off, the `'follow'` option):
      cursor-relative motions (`w`, `fx`, `*`) replay at each cursor;
      absolute ones (`G`, global marks, `Ctrl-O`) and motions that fail do
      not. Cursors that arrive at the same place merge.
- [ ] **`]C` `[C`** jump to the next and previous cursor; **`Ctrl-L`**
      clears them (and they can be cleared through their namespace);
      **`gQ`** restores the previous set.
- [ ] **Registers are per cursor** while cursors exist: each reads and
      writes its own. When the session ends the yanks are joined, linewise.
- [ ] **Marks `'<` `'>` `'[` `']` `'.` `'^` are per cursor;** the jump list
      and change list stay global.
- [ ] **Undo is atomic:** one `u` reverts the edits at all cursors.
- [ ] **Folds are ignored during replay:** `dd` deletes the line at each
      cursor, not a closed fold's contents; the main cursor keeps normal
      fold behaviour.
- [ ] **Cursors belong to a buffer** and replay only while it is current;
      **`Ctrl-C`** interrupts the replay.
- [ ] **Drawn with the `MCursor` highlight group.** A script API adds,
      lists and removes cursors (`mcursor-api`).

The buffer already keeps one cursor per pane and carries other panes'
cursors along with edits; extra cursors reuse that machinery, and the
`CmdAtom` boundary of step 1.15 is what gets replayed.

**Where:** `core/buffer.ex` (a view holds a list of cursors), `core/vim.ex`,
`core/frame.ex`.
**Done when:** every paragraph of Neovim's `multicursor` section has a test,
and the oracle covers the keys like any others.
