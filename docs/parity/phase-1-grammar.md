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

Today the keys answer "not in this version".

- [ ] **Lowercase marks `a`–`z`** per buffer; **uppercase `A`–`Z`** global,
      with a file; **`0`–`9`** set from the ShaDa file (5.4).
- [ ] **Automatic marks:** `'[` `']` (last changed or yanked text), `'<`
      `'>` (last Visual area), `''`/` `` ` (before the last jump), `'"`
      (position when the buffer was last left), `'^` (where Insert mode was
      last stopped), `'.` (last change), `'(` `')` `'{` `'}` (sentence and
      paragraph around the cursor).
- [ ] **`m{a-zA-Z}`, `m'`, `` m` ``, `m[`, `m]`, `m<`, `m>`, `:mark`, `:k`.**
- [ ] **Jumps:** `'x` to the first non-blank of the line, `` `x `` to the
      exact position; `g'` and `` g` `` without changing the jump list;
      `]'` `['` `` ]` `` `` [` `` to the next and previous lowercase mark.
      An uppercase mark in another file opens that file.
- [ ] **As motions:** `d'a` is linewise, ``d`a`` characterwise and exclusive.
- [ ] **In ranges:** `:'a,'bd`, `:'<,'>` (already used by Visual `:`).
- [ ] **Marks move with the text.** Lines inserted or deleted above shift
      a mark; deleting the marked line deletes the mark (lowercase) —
      except with `:lockmarks` and `:keepmarks`. Undo puts marks back, with
      the 0.13 rule that a mark moved since is not put back.
- [ ] **`:marks`** (optionally for given marks), **`:delmarks`** (`a-d`,
      `!` for all lowercase), with tab completion.
- [ ] **`MarkSet` event.**
- [ ] The buffer view's existing `marks` field is the home for per-window
      marks (`''`, `'<`, `'>`); buffer marks move into `Core.Buffer`.

**Done when:** oracle cases mixing edits, marks and undo agree.

## 1.3 Jump list and change list

- [ ] **Jump list per window,** up to 100 entries, entries for a line
      merged; a "jump" is what Vim calls one: `'`, `` ` ``, `G`, `/`, `?`,
      `n`, `N`, `%`, `(`, `)`, `[[`, `]]`, `{`, `}`, `:s`, `:tag`, `L`, `M`,
      `H`, and opening another file.
- [ ] **`Ctrl-O`, `Ctrl-I`/`<Tab>`** with counts; crossing into another
      buffer opens it; **`:jumps`**, **`:clearjumps`**.
- [ ] **`'jumpoptions'`:** `stack` (browser-like), `view` (restore the
      scroll position), `clean` (drop entries for wiped buffers).
- [ ] **`:keepjumps`** runs a command without adding entries.
- [ ] **Change list per buffer,** up to 100 positions; **`g;`**, **`g,`**
      with counts; **`:changes`**.
- [ ] **`gi`** inserts where Insert mode was last stopped (`'^`).
- [ ] A split copies the jump list of the window it came from.

## 1.4 Macros

- [ ] **`q{0-9a-zA-Z"}`** starts recording typed keys into a register (an
      uppercase name appends); **`q`** stops. Keys are recorded as typed,
      before mappings apply.
- [ ] **`@{reg}`** runs a register as keys, `@@` repeats, a count repeats
      it; `@:` repeats the last command line; `@=` runs the result of an
      Elixir expression. A failing command stops the macro.
- [ ] **`:@`, `:*`, `:@@`** run a register as Ex commands, per line of a
      range.
- [ ] **Recursion** (a macro that calls itself) runs until a command fails;
      `Ctrl-C` stops it.
- [ ] **Recording shows** in the mode message ("recording @a") and in the
      status line item; `RecordingEnter` and `RecordingLeave` fire;
      `reg_recording()` and `reg_executing()` are readable from scripts.
- [ ] **`.` inside a macro** and a macro inside `:normal` behave as in Vim.
- [ ] In 0.13 plain `Q` belongs to multiple cursors (1.16); `@@` and the
      mapping a user makes stand in for the old "replay last recording".

**Where:** recording is a field of `Core.Vim` (there is a `recording` flag
already); playback goes through the typeahead buffer of step 0.6.

## 1.5 Visual block, Select mode, the rest of Visual

Today: `v` and `V`, operators on the selection, `o`, `gv`, `p`.

- [ ] **Blockwise Visual `Ctrl-V`:** a rectangle by virtual columns; `$`
      extends every line to its end; `o` and `O` move to the other corners.
- [ ] **Block operators:** `d`, `y`, `c` (same text on every line),
      `I` and `A` (insert or append on every line, shown on the first while
      typing), `r{char}`, `<` `>` (shift from the block's left edge), `J`,
      `u`, `U`, `~`, `:` with the range, `Ctrl-A`/`Ctrl-X` and
      `g Ctrl-A`/`g Ctrl-X` (a rising sequence).
- [ ] **Blockwise registers:** `p` puts a block as a block, padding short
      lines; `zp`, `zP`, `zy` do it without trailing spaces.
- [ ] **Short lines and tabs:** a block through a tab splits it as Vim
      does; `'virtualedit'=block` lets the block reach past line ends.
- [ ] **Switching kinds:** `v`, `V`, `Ctrl-V` from one Visual mode to
      another keep the area; the same key leaves Visual mode.
- [ ] **`gv`** reselects with the same kind; `gV` suppresses reselection in
      Select-mode mappings; `'<` `'>` hold the last area per buffer.
- [ ] **`1v`** selects the same amount of text as the last Visual area.
- [ ] **`'selection'`** (`inclusive`, `exclusive`, `old`) decides whether
      the character under the cursor is in the area and whether the cursor
      may go past the end of the line.
- [ ] **Select mode:** `gh`, `gH`, `g Ctrl-H`; `Ctrl-G` toggles between
      Visual and Select; a printable key replaces the selection and starts
      Insert; `Ctrl-O` runs one Visual command; `'selectmode'` and
      `'keymodel'` (shifted arrow keys start and extend a selection).
- [ ] **Repeating a Visual operation is semantic** (Neovim's rule, unlike
      Vim's): `.` replays the captured keys, selection and operator, at
      the cursor, so `viwd` then `.` deletes the word there whatever its
      size. A count given to `.` is put before the replayed keys. When the
      selection was made by something that cannot be replayed (the mouse,
      a search, an Ex command, scrolling, `gv`), `.` acts on a region of
      the same size, which is also what the `visual-fixed-size` setting
      asks for always. Today Visual operations are not repeated at all.
- [ ] **Remaining Visual keys:** `v_K`, `v_Ctrl-]`, `v_!`, `v_=`, `v_gq`,
      `v_gJ`, `v_gw`, `v_g?`, `Ctrl-\ Ctrl-N`, `Ctrl-\ Ctrl-G`, `<BS>` in
      Select mode.

**Where:** `core/vim.ex` (new modes `:visual_block`, `:select`, …),
`core/buffer.ex` (block edits), `core/frame.ex` (drawing a block).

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
