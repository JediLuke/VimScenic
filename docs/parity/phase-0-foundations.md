# Phase 0: Foundations

Six pieces that almost every later step leans on. Building them first means
nothing later has to be taken apart to fit them in.

[Back to the plan](README.md)

## 0.1 Oracle and parity harness

A way to ask the real Neovim what the right answer is, and a way to know
how far along we are.

- [x] **Oracle runner.** `test/support/oracle.ex` starts a Neovim of its
      own for every case (`nvim --headless --clean -u NONE --noplugin -n
      --embed`, about 6 ms), talks to it over msgpack-RPC on its standard
      input and output (a small codec in `test/support/oracle/msgpack.ex`,
      never shipped), and offers
      `Oracle.run(fixture, keys, opts) :: %{lines, cursor, mode, registers, top}`.
      One Neovim per case, so nothing leaks from one case into the next:
      not the change `.` repeats, not the last search. Options are set to
      the same values in both editors before the keys are fed.

      How Neovim is run matters, and each choice was forced by a case:
      - **Its bundled plugins are off** (`--noplugin`): matchit takes over
        `%`. The built-in default mappings stay (`Y` is `y$`). The bundled
        plugins are step 7.9, with checks of their own.
      - **A screen is attached** (`nvim_ui_attach`), as one always is in
        use. Neovim redraws after each key, and what it remembers about the
        cursor's column is settled by redrawing.
      - **Keys are sent one at a time,** each taken before the next, as a
        keyboard sends them. Sent together they are typeahead, which Neovim
        treats differently in places (a failed `f` discards a mapped key
        waiting behind it).
      - **'wrap' is off,** because VimScenic does not wrap yet (step 4.1):
        `gj` is then `j` in both. **'showmode' is off,** because with it an
        error in Visual mode holds the screen for four seconds.
- [x] **The same call against our core.** `Parity.run/3`
      (`test/support/parity.ex`) loads the fixture into a `Core.Buffer`,
      feeds the keys through `Core.Vim` with the default key bindings, and
      returns the same map. `assert_parity(text, keys)` runs both and shows
      the fields that differ. The text, cursor, mode and registers are
      compared; the first line shown (`top`) only when a case asks.
- [x] **Tagged and skippable.** Oracle tests `use VimScenic.OracleCase`,
      which tags them `:oracle`. `test/test_helper.exs` leaves them out,
      saying why, when the Neovim named in `docs/parity/NVIM_VERSION` is not
      on `PATH`. `mix test.oracle` runs only them.
- [x] **Generated cases.** `test/support/oracle/generator.ex` makes small
      random texts and key sequences from the grammar, in five kinds
      (motions, operators, inserts, Visual, mixed);
      `test/oracle/generated_test.exs` runs `ORACLE_RUNS` of each (200
      unless set) in both editors, on every core. Each phase-1 step widens
      the grammar to the keys it adds. A case that differs is shrunk and
      saved to `test/oracle/regressions/` with Neovim's answer, and
      `test/oracle/regressions_test.exs` runs it without Neovim from then
      on.
- [x] **The grammar table against Neovim.** Every row of the table the
      unit tests and the grammar spex share
      (`test/support/test_helpers/grammar.ex`) is run in Neovim by
      `test/oracle/grammar_table_test.exs`: what the table says is what
      Neovim does. 25 of its 285 rows said otherwise and were corrected;
      one is left out with its reason (Vim's pattern syntax, step 0.5).
- [ ] **Ex cases the same way:** `Oracle.ex(lines, ":command")` for steps in
      phase 2 that only change text, cursor, registers or marks. (The
      oracle already takes `:command<CR>` as keys; what is missing is the
      runtime's Ex commands on the VimScenic side of the comparison, which
      today's simulator has only a few of.) One part is in place because it
      needs no editing: which command a typed name stands for is checked
      against Neovim's own `fullcommand()` for every prefix of every
      command name and every name of one to three letters
      (`test/oracle/ex_names_test.exs`).
- [x] **Progress report.** `mix parity` regenerates the tables in this
      directory from `scripts/parity/have.json`, and the two tables the
      editor itself reads (`priv/ex_commands.exs`, `priv/vim_keys.exs`: the
      names of Vim's Ex commands and its keys, from the same inventory),
      and prints the count of entries done per step. A step is not finished
      until its rows in `have.json` say `have` and the tables are
      regenerated in the same commit; `test/core/parity_tables_test.exs`
      fails when they are stale.
- [x] **Documentation gate.** Documentation is on the list, not after
      it. Every command (Vim's and VimScenic's own), key binding, option
      and API function carries a description where it is defined, and the
      program shows it: `:help {name}`, `:Commands`, the command bar and
      the menus (the message line says what the selected item does). A
      test fails when anything registered has no description, and when a
      row is marked `done` with no help entry
      (`test/runtime/documentation_test.exs`). Until the manual of step 7.8
      exists, `:help` is one page generated from these descriptions
      (`runtime/help.ex`); `:help dd`, `:help i_CTRL-W`, `:help :w` and
      `:help 'tabstop'` open it at the entry, by Vim's own help tags. The
      keys' descriptions are in `core/vim/help.ex`. From here on a step
      that sets a row to `have` writes its line of help in the same commit,
      or the gate fails.
- [x] **Recognition test.** `test/core/recognition_test.exs` types every
      key of Neovim's key indexes at the interpreter, in its mode, and
      checks that every key marked `have` is taken as a command and every
      key not yet built is answered with "not in this version" and is
      neither read as something else nor dropped without a word. To make
      that true the interpreter was given Vim's whole key table
      (`core/vim/table.ex`): a key its grammar does not know is looked up
      there, and one Vim has is answered as not built after taking what it
      takes in Vim: an operator its motion (`gqap` is no longer `a` and a
      typed `p`), a key that takes a character that character (`]f` is no
      longer `f` waiting for one). The same holds for the command line
      (step 2.1's table: `E319` for a command of Vim's that is not built).

**Where:** `test/support/`, `test/oracle/`, `scripts/parity/`, `mix.exs`
(aliases); in `lib/`, the two tables of Vim's names and the help page
(`core/ex/table.ex`, `core/vim/table.ex`, `core/vim/help.ex`,
`runtime/help.ex`).
**Done when:** the existing grammar passes 10,000 generated oracle cases, or
each difference found is either fixed or written down in the tables as a
`partial` with its reason.
**Where it stands:** done, except Ex cases through the oracle, which wait
for the Ex commands of phase 2 to exist on VimScenic's side. The existing
grammar passes 10,000 generated cases of each kind; getting there is what
the "corrections" at the head of [phase 1](phase-1-grammar.md) record, with
the differences still open written down beside them.

## 0.2 Options system

Before this step six options lived in a map on the buffer and `:set`
changed them for every buffer. Neovim has 379 (364 in its manual, and the
old names it still takes), each with a type, a scope and a default.

- [x] **`Core.Options` registry.** One entry per option: name, short name,
      type (`:boolean | :number | :string`), for strings whether it is a
      comma list, a flag list or free text, scope (`:global`, `:buffer`,
      `:window`, `:tab`, and whether it is global-local), default, a check
      of its values, and whether it is *built* (it has its line of help),
      *known* (taken, kept and given back, so configs do not fail), or
      *unknown*. The registry is generated at compile time from
      `priv/options.exs`, which lists all 379 and is written by
      `scripts/parity/options_table.py` from Neovim's own table
      (`nvim_get_all_options_info()`); `test/oracle/options_test.exs` holds
      it to that table. A default that depends on the machine Neovim runs
      on is left for the step that builds the option to work out.
- [ ] **Four scopes, four stores.** Global values in the session; buffer
      values in `Core.Buffer`; window values with the pane and in its view.
      Reading an option for a window resolves window, then buffer, then
      global, as Vim does for global-local options (`'autoread'`,
      `'makeprg'`, `'statusline'` …). *Done so far:* those three stores and
      the resolution, with a property test. *Still to do:* tab-page values
      (`'cmdheight'` is tab-local in 0.13; kept with the global values
      until there are tab pages, step 3.4), and Vim's three layers for
      window-local options (the value in this window, the window's own
      "global" value that a new buffer shown in it starts from, and the
      value remembered per buffer and window): a window has one layer here,
      which goes with it from buffer to buffer.
- [x] **A new window or buffer copies** the values Vim copies: a split
      takes the window options of the window it came from; a new buffer
      takes the global values of buffer options, and from then on they are
      its own (`:setglobal` changes no buffer that is open).
- [ ] **`Runtime.Options.set/4` is the only way in.** It validates and
      stores, for `:set` (here and globally), `:setlocal` and `:setglobal`,
      with what each leaves in each store checked against Neovim
      (`test/oracle/options_test.exs`). *Still to do:* emit `OptionSet`
      (step 0.4) with old and new value and the scope, and let a step that
      implements an option register a function to run on change (for
      example `'number'` asks every pane showing the buffer for a new
      frame). Nothing built so far needs one: a document redraws its panes
      when an option of its own changes.
- [x] **Options that name a function.** `'operatorfunc'`, `'omnifunc'`,
      `'completefunc'`, `'tagfunc'`, `'findfunc'`, `'formatexpr'`,
      `'foldexpr'`, `'indentexpr'`, `'includeexpr'`, `'statuscolumn'` and
      the other "func" and "expr" options accept an Elixir function value
      from scripts (`set_option/2`), or the text `Module.function` from
      `:set` (what `v:lua.` does in Neovim). Reading one back gives the
      function to Elixir and a printable hint to `:set opt?`. What each is
      called with (`v:lnum`, `v:count`, `v:char`, `v:fname` and so on
      become arguments) is documented by the step that builds it.
- [x] **Old names Neovim still accepts** are accepted: `'gdefault'`,
      `'magic'`, `'paste'`, `'langnoremap'`, `'compatible'`, and `viminfo`
      for `'shada'`; a terminal's key codes (`t_Co`) are taken and ignored.
      Their behaviour, where 0.13 still has it, comes with the steps that
      build what they change.
- [ ] **`OptionSet` data as Vim's:** `v:option_new`, `_old`, `_oldlocal`,
      `_oldglobal`, `_type` and `_command`; a change of the modified flag
      is announced this way too. (With the event bus, step 0.4.)
- [ ] **Path options expand** `~` and environment variables however they
      are set, and list options edit by item (`+=`, `^=`, `-=` on
      `key:value` lists replace by key). (With the full `:set` syntax,
      step 2.4.)
- [x] **Move the six** (nine by now). `tabstop`, `shiftwidth`, `expandtab`,
      `autoindent` are buffer options, `scrolloff` global-local to window,
      `startofline`, `ignorecase`, `smartcase` and `clipboard` global. The
      `opts` map on `Core.Buffer` is gone. Their defaults are Neovim's:
      a tab of eight columns, `'shiftwidth'` 8, `'noexpandtab'`,
      `'scrolloff'` 0. (The tests and spex written against two-column
      indents of spaces start their editors with those values, as a
      configuration would: `config :vim_scenic, options:` in
      `config/test.exs`.)
- [x] **Behaviour for unknown and ignored options:** `E518: Unknown option`
      for a name not in Neovim's list; a known but unimplemented option is
      stored and reported back by `:set opt?` so a config that sets it keeps
      working. (`:checkhealth`, step 8.4, will list the ones a config set
      that do nothing yet.)

The full `:set` syntax is step 2.4 (`:set`, `:setlocal` and `:setglobal`
take the forms `opt`, `noopt`, `opt?` and `opt=value` so far, and say of the
others that they are to come); each option is implemented by the step its
row names in [options.md](options.md).

**Where:** `core/options.ex`, `priv/options.exs`, `runtime/options.ex`;
changes in `core/buffer.ex`, `runtime/session.ex`, `runtime/document.ex`,
`runtime/commands.ex`; `set_option/3` and `option/2` in the API.
**Done when:** the existing tests pass on the new stores, and a property
test shows window → buffer → global resolution for every scope.
**Where it stands:** that bar is met. What is left waits on other steps:
the `OptionSet` event (0.4), tab-page values and the three layers of
window options (3.1, 3.4), and the list and path forms of `:set` (2.4).

## 0.3 Handles and scoped state

Scripts and Ex commands name buffers, windows and tab pages by number.

- [x] **Buffer numbers** that are never reused in a run (`:ls`, `:b N`,
      `buffers()`); the differ's and the tree's buffers get numbers too, and
      are *unlisted*, as are the help page and the evaluation log: `:ls`
      leaves them out and `:bn`/`:bp` pass them by. (`:ls!` and the rest of
      the buffer list are step 3.2.)
- [ ] **Window ids** (1000 upward, never reused) as well as window numbers
      (position in the layout, 1 upward): `winid` and `winnr` of every pane
      in `panes()`, and `{:w, winid}` wherever a window is named. *Still to
      do:* **tab page handles**, with tab pages (step 3.4); until then
      there is one tab page.
- [x] **Variables with scope:** a key-value store per buffer (`b:`), window
      (`w:`), tab page (`t:`) and one global (`g:`), holding any Elixir
      term (`get_var/3`, `set_var/3`, `del_var/2`, `vars/1`).
      `b:changedtick` counts changes to a buffer. The editor's own values
      are the `v:` names, all of Neovim's (held to its own list by
      `test/oracle/vvars_test.exs`): the ones VimScenic gives a meaning to
      so far are read from the session (`v:count`, `v:count1`,
      `v:prevcount`, `v:register`, `v:errmsg`, `v:statusmsg`,
      `v:searchforward`, `v:echospace`, the constants), the rest read as
      the value Neovim starts with until their step builds them, and the
      writable ones are writable (`v:hlsearch`, `v:errmsg`, `v:warningmsg`,
      `v:statusmsg`, `v:char`, `v:completed_item`, `v:fcs_choice`,
      `v:swapchoice`, `v:this_session`, `v:searchforward` and the others
      Neovim lets a script write). A script can watch a store for changes
      to a key (`watch_var/3`, a name or a prefix with `*`).
- [x] **Buffer-local and window-local things have one home:** a buffer's
      options and its variables are in its document, its key bindings
      (`map(…, buffer: true)`) with its record in the session, and all of
      them die with it; a window's options and variables are with its pane,
      go with it from buffer to buffer, and die with it. A watch on a
      buffer's or a window's variables ends with it. (User commands and
      autocommands that belong to a buffer come with steps 2.5 and 6.2,
      and live in the same places.)
- [x] **`changedtick` and change records.** Every edit produces a record
      (first line, old last line, new last line, byte offsets and lengths:
      the numbers Neovim gives `on_bytes` and `on_lines`, and the text that
      came) that later feeds change listeners (6.3), tree-sitter (7.1) and
      the language client (7.2). The record is built in `Core.Buffer`,
      where the edit is known exactly, and only while someone listens
      (`Buffer.listen/2`, `Document.listen/2`, `listen/1` in the API): with
      nobody listening an edit costs what it did. Undo, redo and a reload
      from disk are recorded as the changes they are.

**Where:** `runtime/session.ex`, `runtime/document.ex`, `runtime/vars.ex`,
`core/buffer.ex`, `core/text.ex`, `core/vim.ex` (the last count and
register), the API.
**Done when:** `:ls` shows stable numbers across opening and closing, and a
test shows change records replay one buffer into another exactly.
**Where it stands:** that bar is met (`test/runtime/handles_test.exs`,
`test/core/changes_test.exs`: a property replays the records of generated
key sequences, and a listener in the running editor keeps a true copy
through edits, substitutes, undo, redo and a reload). Tab page handles wait
for tab pages.

## 0.4 Event bus

Neovim has 136 autocommand events. The user-facing `:autocmd` is step 6.2;
this step is the plumbing, so each later step can announce what it does as
it is built.

- [x] **`Runtime.Events.emit(session, event, fields)`** from the workspace
      (a document tells the workspace, which announces on its own turn),
      with the data Neovim passes: buffer, file, match, window, and the
      event's own fields (`v:event`). The names are Neovim's, old ones
      among them (`priv/events.exs`, written from the pinned Neovim by
      `scripts/parity/events_table.py`; `VimScenic.Core.Events`). From
      Elixir a handler is added with `autocmd(events, opts, fun)`, the form
      step 6.2 builds on.
- [x] **Ordering as in Vim.** Handlers for an event run in the order they
      were added, on the workspace's own turn, before the next key is read:
      each runs in a process of its own, and the workspace answers what it
      asks of the API and takes nothing else until it has returned
      (`Ctrl-C` stops one that does not). *Pre* events run before the
      action and can change or veto it where Vim allows (`BufWritePre` may
      edit the text; `BufWriteCmd` replaces the write).
- [x] **No re-entry by default.** An event raised while handling an event
      is dropped unless the handler asked for nesting (`nested: true`, as
      `++nested` does); nesting stops at depth 10 (`E218`). The exceptions
      are Vim's: some events fire even inside a non-nested handler
      (`Chan*`, `CmdUndefined`, `FuncUndefined`, `Signal`, `TermRequest`,
      `TermResponse`), some never give rise to themselves, and a scroll
      caused by a handler is announced afterwards, not dropped.
- [x] **Locks while a handler runs.** Each event states what its handlers
      may not do, with Vim's errors: the text lock (no buffer changes, no
      switching buffers or windows, `E565`), the layout lock for window
      events (`E1312`), "may not edit another buffer" (`E788`) and "may not
      change buffer information" (`E811`). API calls honour the same locks:
      the call that tries is answered with the error and nothing of it is
      done. The sandbox of step 5.9 is one more of them. *Not yet:* `E201`
      (a `*ReadPre` handler that changes the current buffer) and `E1546`.
- [x] **The handler set is fixed when the event fires:** handlers added
      during it wait for the next time; one taken away meanwhile does not
      run, and neither do buffer-local handlers of a buffer wiped meanwhile.
- [x] **Handlers that decide the outcome** through the value Vim uses:
      `v:char` (`InsertCharPre`), `v:fcs_choice` (`FileChangedShell`),
      abort for `CmdlineLeave` (`set_var(:v, "event", %{abort: true})`); a
      handler that raises in a `*Pre` event abandons the command and the
      matching `*Post` event does not fire. (`v:swapchoice` has nothing to
      decide: there are no swap files.)
- [x] **For some events the current buffer is not the event's buffer**
      (`BufAdd`, `BufDelete`, `BufUnload`, `BufWipeout`); the data says
      which is which (`buf`). The search pattern and `.` are saved and
      restored around handlers. *Not yet:* the highlighting of the pattern,
      which a handler's search changes until the next search (with
      `'hlsearch'`, step 2.3).
- [x] **The first events,** from what exists today: `BufNew`, `BufAdd`,
      `BufReadPre`, `BufReadPost`, `BufNewFile`, `BufEnter`, `BufLeave`,
      `BufWinEnter`, `BufWinLeave`, `BufWritePre`, `BufWritePost`,
      `BufDelete`, `BufUnload`, `BufWipeout`, `WinNew`, `WinEnter`,
      `WinLeave`, `WinClosed`, `WinResized`, `WinScrolled`, `InsertEnter`,
      `InsertLeave`, `InsertCharPre`, `ModeChanged`, `CursorMoved`,
      `CursorMovedI`, `TextChanged`, `TextChangedI`, `TextYankPost`,
      `CmdlineEnter`, `CmdlineLeave`, `CmdlineChanged`, `VimEnter`,
      `VimLeavePre`, `VimLeave`, `VimResized`, `OptionSet`, `DirChanged`,
      `FileChangedShell`, `SafeState`; and with them `BufHidden`,
      `BufWriteCmd`, `CmdlineLeavePre`, `InsertLeavePre`, `DirChangedPre`,
      `ExitPre` and `FileChangedShellPost`, which come at the same places.
      *Not yet:* `FocusGained` and `FocusLost`: the window does not say
      when it gains or loses the keyboard.
- [x] **`CursorHold`** after `'updatetime'` with no key, by a timer the
      workspace cancels on input. (`'updatetime'` is built for it.)
- [x] **Cost when nobody listens is nothing:** an event with no handler
      builds no data, and with no handler at all nothing is worked out
      about a key or asked of a document.
- [x] **In the program:** `:help events` lists every event that fires with
      what it tells of, `:help BufEnter` goes to one, and one of Vim's that
      does not fire yet is answered as such. The documentation gate holds
      the list to the parity tables.

**Where:** `core/events.ex` (the names and each event's rules),
`runtime/events.ex` (the bus), calls in `runtime/session.ex` (buffers and
windows), `runtime/workspace.ex` (keys, modes, the main loop),
`runtime/commands.ex` (writing, directories), `runtime/options.ex`.
**Done when:** a test subscribes to every event above and sees them in
Vim's order for: open a file, edit, write, split, close.
**Where it stands:** that bar is met, against Neovim itself:
`test/oracle/events_test.exs` types the same keys into Neovim and into
VimScenic, listening to every event that fires, and compares what each
announced after every step, for that scenario and for operators, Insert
mode, Visual mode, buffers, windows, the command line, options and the
directory. `test/runtime/events_test.exs` holds the bus to its rules, and
the spex show a handler in `init.exs` at work.

To match Neovim's order the first file edited now takes the number of the
empty buffer the editor starts with, as in Vim (a behaviour of step 0.3):
`a.txt` is buffer 1, not 2.

Differences found on the way, for the steps that own them:

- `:bdelete` takes a buffer away for good, as `:bwipeout` does, so
  `BufWipeout` follows `BufDelete`; and a buffer with no name that nothing
  was typed in goes when its last window shows something else, where Vim
  hides it. (Step 3.2.)
- `:edit {file}` naming the file already in the window reads it again in
  Vim; here it does nothing. (Step 3.2.)
- A change that leaves the text as it was (`rx` on an `x`) counts as a
  change in Neovim (`TextChanged`, `b:changedtick`); here it is an undo
  step and nothing more. (Step 1.x, with the rest of `r`.)
- Neovim announces `OptionSet` for `'modified'` when a buffer first
  changes and when it is written. `'modified'` is not an option yet.
  (Step 3.2.)
- `InsertEnter` handlers see the mode as Insert already, and
  `v:insertmode` is not set. (Step 1.9, with Replace mode.)
- `BufFilePre` and `BufFilePost` (`:saveas`, `:file`) are not announced.
  (Step 3.2.)
- Commands defined with `define_command/4` still run beside the editor,
  not on its turn as handlers do: keys typed while one runs are not held
  back. (Step 2.5; `Runtime.Events.inside/2` is the way.)

## 0.5 Vim regular expressions

Decided: `/`, `?`, `:s`, `:g`, `:vimgrep`, `:syntax`-like matching and every
option that holds a pattern take **Vim's** syntax. Elixir's `:re` (PCRE)
stays the engine; a translator sits in front of it.

- [x] **`Core.VimRegex.compile(source, opts)`** returning a compiled
      pattern and the flags found. Pure, and total: a pattern is read as
      Vim reads it (a port of Vim's own reader, `Core.VimRegex.Parser`) and
      is either refused with the message Neovim gives or written out for
      PCRE; never a crash. (Neovim's messages for most mistakes are those
      of its newer engine, `E866`, `E869`, `E871` and their kin, and those
      are the ones given.)
- [x] **Magic levels:** `\m` (default), `\v`, `\M`, `\V`, switchable inside
      the pattern.
- [x] **Atoms:** `.`, `^`, `$`, `\<`, `\>`, `\zs`, `\ze`, `\_.`, `\_s` and
      the other `\_x` (match across lines), `\n`, `\r`, `\t`, `\e`, `\b`,
      `~` (last substitute string), `\%^`, `\%$`, `\%V` (inside the Visual
      area, a block too), `\%#` (cursor), `\%'m` (mark), `\%23l` `\%<23l`
      `\%>23l` and the same for `c` and `v` (line, column, virtual column,
      and `.` for the cursor's), `\%d123` `\%x2a` `\%u20ac` `\%U…` (code
      points), `\%[…]` (optional sequence), `\%C` and `\Z` (combining
      characters). *Not yet:* a position item in a pattern that also
      crosses lines is refused.
- [x] **Classes:** `\i \I \k \K \f \F \p \P \s \S \d \D \x \X \o \O \w \W
      \h \H \a \A \l \L \u \U`, `[…]` with `[:alpha:]` and friends,
      equivalence classes `[[=a=]]`. What each takes is asked of Neovim,
      over all of Unicode, and written down (`priv/regex_classes.exs`, by
      `scripts/parity/regex_table.py`). *Not yet:* `\i`, `\k` and `\f` are
      those of the options' defaults: `'iskeyword'`, `'isident'` and
      `'isfname'` are step 4.3.
- [x] **Multis:** `*`, `\+`, `\=`, `\?`, `\{n,m}`, `\{-n,m}` (as few as
      possible), `\@>`, `\@=`, `\@!`, `\@<=`, `\@<!`. A look-behind may be
      of any length up to 255 characters, or the limit written (`\@3<=`).
- [x] **Groups:** `\(…\)`, `\%(…\)`, `\|`, `\&` (both branches must match
      at the same place), back references `\1`–`\9`, `\z(…\)` out (syntax
      files only).
- [x] **Case:** `\c`, `\C`, with `'ignorecase'` and `'smartcase'` applied
      when neither is present. `\l` and `\u` keep to their case and
      `[a-z]` does not, as in Vim. `*` and `#` never go by `'smartcase'`,
      and neither does the search they made when `n`, `N` or `/<CR>` makes
      it again.
- [x] **Match semantics that differ from PCRE** are handled, not ignored:
      Vim's alternation and `\&`, `\zs` setting the start after the match
      was found (and a later `\zs` cancelling an earlier `\ze`), `$`
      meaning end of line only at the end of a branch, `\{}` counts (past
      PCRE's 65535 too), line-crossing atoms working on a buffer that
      stores lines apart, the start of a line after the last line break,
      and characters with combining characters: a class takes the
      character whole, a character written out does not match one that has
      an accent more, combining characters written in the pattern are
      looked for in any order, and a match does not end inside a character.
- [x] **A matcher over the buffer,** not over one string, each a port of
      Vim's own loop: `search/5` forward and backward from a position with
      wrap-around (`searchit`: matches found by searching do not overlap),
      `substitutions/4` for `:s` (`do_sub`: a match of nothing counts once
      in a place; a match across lines joins them, and what is left of the
      last line is looked through with the replacement before it; `:s/\n//`
      is a join) and `highlights/4` for what is shown. One match may take
      the steps `'maxmempattern'` allows (`E363`), and highlighting gives
      up after `'redrawtime'`; both options are built for it. *Not yet:*
      `Ctrl-C` stopping a search (step 0.6).
- [x] **`'regexpengine'`** is accepted and ignored, and so is `\%#=1` at
      the start of a pattern.
- [x] **Project search and the pickers keep PCRE,** since they are not Vim
      features (`Core.Pattern`); `:vimgrep` (step 5.7) uses Vim's syntax.
- [x] **For scripts:** `regex/1`, `regex_match/2` and `regex_match_line/4`
      in `VimScenic.API`, which are Neovim's `vim.regex()`,
      `regex:match_str()` and `regex:match_line()`.

**Where:** `core/vim_regex.ex` and `core/vim_regex/parser.ex`;
`core/pattern.ex` is what is left for the project search; `core/buffer.ex`
(`/`, `?`, `n`, `N`, `*`, `#`, `:s`), `core/motion.ex`, `core/frame.ex`
(highlighting), `core/ex.ex` (where the pattern of `:s` ends: not at a
delimiter inside a collection), `core/vim.ex` (`\?` after `?`).
**Done when:** every example in Neovim's `pattern.txt` gives the same
matches in the oracle, plus 5,000 generated patterns over random text.
**Where it stands:** that bar is met. `test/oracle/regex_test.exs` gives
each pattern to Neovim and to VimScenic, searches for it from the top again
and again, and runs `:s` with the `g` flag over every line: the places
found, the text left and the message of a pattern refused must be the same.
It does so for every example of `pattern.txt` and every item of the syntax
(some 600 patterns written by hand, in
`test/support/oracle/regex_cases.exs`), and for 5,000 patterns made at
random from what people write: characters, classes, collections, groups,
alternatives, multis greedy and not, anchors, `\zs` and `\ze`, optional
sequences, patterns across lines, text with tabs and accents. All of them
agree (50,000 did, while this was built). `test/oracle/search_test.exs`
types searches and substitutes into both editors (141 cases), and
`test/core/vim_regex_test.exs` and `test/core/search_test.exs` hold the
same without Neovim at hand.

**Where Vim's answer is its engine's, not its syntax's.** PCRE tries
alternatives in the order written and goes back; Vim's engine follows all
of them at once, and where two of its threads meet, which one wins is a
matter of its insides. A second 5,000 random patterns are made of
everything at once to find those places (look-arounds and `\&` inside
repeats, back references, `\zs` inside groups that repeat): about 15 of the
5,000 differ, and the test holds that number under 50. They are of these
kinds, and in each VimScenic gives the plain answer:

- A `\ze` inside a look-ahead (`\(a\zeb\)\@=`) ends the match there in Vim
  when its engine tries the look-ahead before what follows it, and not
  when it tries it after; which it does is decided by a guess at which is
  cheaper. Here a `\zs` or `\ze` inside a look-around, in `\@>`, or in a
  branch before `\&` says nothing.
- Where an alternative that can match nothing stands beside `^`, `\<` or a
  look-around (`^a\{-}\|b\=`), Vim may give the longer match, the anchor
  having held its thread back a step. Here the first alternative that
  matches is the one.
- A group that repeats and matches nothing the last time round
  (`\(\w\=\)\+`) keeps what it took the time before in Vim; here it has
  taken nothing.
- `\@>` over an optional sequence, and back references to groups inside
  look-arounds, in a handful of shapes; and three patterns where Vim's own
  engine gives up with `E363` and this one answers.
- In `:s`, a group that lies in a line already replaced (`\(\n\)\zs.`) is
  read by Vim out of the new text.
- Text with combining characters: where a character written in the pattern
  meets a letter that has an accent in the text, Vim's engine starts taking
  that letter and its accent as two characters, for every part of the
  pattern at once (`.\=a` then finds the accent alone). Here a class
  always takes the letter whole.

Other differences, for the steps that own them:

- A pattern PCRE needs more steps for than `'maxmempattern'` allows is
  given up with `E363` where Vim's engine, which never goes back, would
  find its match: `.*a.*b` on a line of some thousand characters without a
  `b`. (Step 8.3.)
- A search in a file of 200,000 lines takes about 0.2 s, and `:%s` making
  200,000 replacements 1.6 s; a pattern across lines joins the buffer for
  each search. (Step 8.3.)
- Two messages where Vim gives a second after the first: `a\{` is `E554`
  and then `E870`, a reversed range in `:s` is `E944` and then `E476`;
  here the first alone.
- The replacement of `:s` takes `&`, `\0`–`\9`, `\r`, `\n`, `\t` and a
  backslash before any other character; `\u`, `\U`, `\l`, `\L`, `\e`, `\E`,
  `~` and `\=` are step 1.14, with the flags `&`, `c`, `p`, `#`, `l`, `r`.
  `:s` does not make its pattern the one `n` repeats, and what it last put
  in place (`~` in a pattern) is kept by buffer, not once for the editor.
  (Step 1.14.)
- A search offset (`/pat/e+1`, `/pat/;/other/`) is not read: the whole
  line after `/` is the pattern. (Step 1.14.)
- A match that takes a line break is highlighted in the characters of each
  line, not at the line break itself; one that began above the first line
  shown is not highlighted, as in Vim, and one that runs more than 100
  lines below the last line shown is followed no further. (Step 1.14.)

## 0.6 Keys, typeahead and timeouts

- [x] **Every key name Vim knows** parses and prints: `<F1>`–`<F63>`,
      `<Help>`, `<Undo>`, `<Find>`, `<Select>`, `<kOrigin>`, `<Char-N>`,
      keypad keys (`<kPlus>`, `<k0>` …), `<Nul>`, `<NL>`, `<Bar>`, `<Bslash>`,
      `<lt>`, modifiers `<S-…>`, `<C-…>`, `<M-…>`/`<A-…>`, `<T-…>`, `<D-…>`,
      combined (`<C-S-…>`), mouse keys (`<LeftMouse>`, `<LeftDrag>`,
      `<LeftRelease>`, `<2-LeftMouse>` …, wheel keys), `<t_xx>`, and
      `<Plug>`, `<Cmd>`, `<Ignore>`, `<Leader>`, `<LocalLeader>`. The names
      are asked of Neovim (`priv/key_names.exs`, 186 of them with the
      other names of each key, by `scripts/parity/key_names_table.py`), and
      `Core.Keys.parse/2` reads what Neovim reads as the same key: Shift
      with a letter is the capital, Ctrl with `[ i m j @ ?` is `<Esc>`
      `<Tab>` `<CR>` `<NL>` `<Nul>` and DEL whatever else is held, and a
      key may be `-` or `>`. `Core.Keys.print/1` spells a key as Neovim
      does (`<C-W>`, `<M-C-A>`, `<Space>`). `<Nop>` and `<SID>` are no
      keys, as in Vim: they are read where a mapping is given (step 2.5).
      `test/oracle/key_names_test.exs` holds reading and printing to
      Neovim over every name with 24 spellings of the modifiers, and
      `test/core/keys_test.exs` has the round trip as a property.
      Ctrl-J is now written `<NL>`, as Vim writes it. *Not yet:* the
      keypad keys and the mouse keys do not come from the window as these
      keys (steps 4.9 and below).
- [x] **A typeahead buffer** between the window and the interpreter, so
      keys from a mapping, `:normal`, a macro, `feedkeys()` and the keyboard
      queue in the order Vim defines, with "remap or not" carried per key.
      `Core.Typeahead` is Vim's `vgetorpeek()` and `handle_mapping()`: a
      typed key goes to the end, the right side of a mapping to the front
      in place of its left side, `feedkeys()` to the end or the front, and
      each key remembers whether it may be mapped and whether it was typed.
      Mappings are in `Core.Maps` (the editor's table and one for each
      buffer that has its own), and the interpreter says what the next key
      is to it (`Vim.expects/1`): Normal mode's mappings where a command
      begins, after a count and a register too, but not for the `0` of a
      count; the operator-pending ones after an operator; none for the key
      `f`, `"`, `g`, `z`, `[`, `CTRL-W`, `r`, `m`, `q` or `i_CTRL-R` takes.
      The longest mapping spelled out is taken; a right side is mapped
      again only with `remap: true`, and not where it begins with its own
      left side; a command that fails takes with it what a mapping (or
      `feedkeys`) had put in front, and leaves what was typed. `map/4` now
      makes such a mapping (to keys or to a command, in `:normal`,
      `:visual`, `:operator`, `:insert`, `:cmdline`, `:lang`, or a list of
      modes; `<Leader>` is `g:mapleader`), `mappings/1` lists them, and
      `feedkeys/2` takes Vim's flags `m n t i x`. The key bindings the
      editor ships with (`CTRL-W s`, `]q`, Alt-x) are not mappings: they
      stay in `Core.Keymap`, read by the interpreter, and wait on no
      clock; `unmap/3` still removes one. 95 scripts of mappings and
      typing end in Neovim's text, cursor, mode and error
      (`test/oracle/mappings_test.exs`, which runs each in both).
      *Not yet:* `:normal` (step 2.2) and macros (step 1.4) are not built,
      and will put their keys here; a command a user defines runs beside
      the editor, not in its turn, so keys it feeds are read when it asks,
      not after the mapping that ran it (step 2.7); the `:map` commands,
      `<silent>`, `<expr>`, `<Plug>` and `<Cmd>` are step 2.5.
- [x] **Timeouts:** `'timeout'`, `'timeoutlen'` for a mapping with a longer
      mapping pending (today a prefix waits for ever), `'ttimeout'` and
      `'ttimeoutlen'` accepted; `<nowait>` mappings. Keys that begin a
      mapping wait for the rest of it for `'timeoutlen'` milliseconds, and
      are then read as they are (a shorter mapping they spell is taken);
      with `'notimeout'` they wait for the next key; at `'timeoutlen'` 0
      they do not wait. `nowait: true` on a buffer's mapping does not wait
      for a longer one of the editor's; among mappings of one table it is
      the one made last that decides, as in Vim. `'ttimeout'` and
      `'ttimeoutlen'` are taken and ignored: a key comes whole from the
      window. The oracle test asks Neovim a question it answers only once
      it has stopped waiting, so neither side sleeps.
- [x] **`'maxmapdepth'`** stops runaway recursive mappings with `E223`:
      mappings that stand for mappings that many times without a key
      coming of it. (A mapping that runs itself after doing something,
      `wbQ` for `Q`, is not stopped by this in Vim or here: it goes on
      until a key of it fails, or Ctrl-C.)
- [x] **`'langmap'` and `'langremap'`:** keys translated in Normal mode
      before mappings are looked up; multibyte entries; `:lmap`, `'keymap'`
      and `:loadkeymap` for typing another script in Insert mode, toggled
      with `Ctrl-^`; `'iminsert'`, `'imsearch'`. `'langmap'` is read as
      Vim's `did_set_langmap` reads it (pairs, or two lists either side of
      a semicolon, backslashes, any character; `E357` and `E358` for the
      25 values tried against Neovim) and says what a typed character is
      where a command is read: in Normal and Visual mode and after an
      operator, before mappings, and not for text (Insert mode, the
      command line, the character after `f`, `t` and `r`). What a mapping
      gives is left alone unless `'langremap'` (`'langnoremap'` is its
      opposite and kept in step). `:lang` mappings (Vim's `:lmap`, made
      with `map(:lang, ...)`) apply to text that is typed while
      `'iminsert'` is 1 (for a search, `'imsearch'`, or `'iminsert'` while
      that is -1): in Insert mode, in a search pattern, and for the
      character `f`, `t` and `r` take. `CTRL-^` in Insert mode and on the
      command line switches it, when there are such mappings. *Not yet:*
      `'keymap'` and `:loadkeymap` read a file of the runtime directories
      (step 6.1); the `:lmap` command itself is step 2.5.
- [x] **Input methods:** composed characters and dead keys arrive from the
      window as finished characters; `'imdisable'`, `'imcmdline'` accepted.
      (`test/runtime/input_test.exs` types `é` as the window sends it.
      The two options are taken and ignored, and `'iminsert'` takes 0 and
      1 as in Neovim, which has no input method of its own either.)
- [x] **`Ctrl-C` interrupts:** a long search, a `:g`, a macro or a script
      can be stopped; the workspace checks an interrupt flag between steps
      of anything that loops. While waiting for input it only does the
      mode's own action and keeps the typeahead; when it interrupts a
      command it is not also processed as a key; child processes get
      SIGINT first. A key is a message, and waits its turn behind what the
      editor is doing, so the window counts a Ctrl-C where anything can
      see it (`Runtime.Interrupt`) before it sends it. The typeahead is
      looked at between two keys: a mapping that would never end stops,
      what was typed ahead goes, and the Ctrl-C is the key (Escape, where
      a mapping was typing text). A search asks between lines and answers
      `Interrupted`; a handler or an evaluated script is stopped as
      before. Keys typed before the Ctrl-C while the editor was busy are
      thrown away with the rest, and the Ctrl-C that stopped a command is
      not read a second time. A Ctrl-C that is mapped in the mode the
      editor is in interrupts nothing, as in Vim. *Not yet:* `:g` and
      macros are not built (steps 2.2 and 1.4) and will ask the same
      flag; the editor starts no shell commands yet for SIGINT to go to
      (step 2.8).
- [x] **Alt chords:** case-sensitive (`<M-a>` is not `<M-A>`); an unmapped
      Alt chord in Insert, Visual or the command line acts as `<Esc>`
      followed by the key. `<C-I>` and `<Tab>`, `<C-M>` and `<CR>`,
      `<C-[>` and `<Esc>` are separate keys for mappings. An Alt chord
      that nothing is mapped to is Escape and then the key in every mode,
      Normal too, as it is in Neovim, and the key after the Escape is
      mapped; not where a command takes the key itself (`f<M-x>`). The
      window sends Ctrl-I, Ctrl-M and Ctrl-[ as the chords they are: a
      mapping for the chord is looked for first, and with none the key is
      Tab, Enter or Escape (`Keys.simplify/1`). A left side written
      `<C-i>` is kept under both, so pressing either runs it unless
      `<Tab>` has a mapping of its own.
- [x] **Typeahead saved and restored** around a prompt (`inputsave`,
      `inputrestore`): `inputsave/0` puts the waiting keys aside and
      `inputrestore/0` brings them back, one level for each call.

Differences, for the steps that own them:

- Alt-x, Alt-: and Alt with a menu's letter are commands of VimScenic's
  own in Normal, Visual and Insert mode, so they are not Escape and the
  key there, as an unmapped Alt chord is in Neovim. `unmap/3` gives one
  back. On the command line they are not commands, and are Escape and the
  key.
- What takes the rest of a mapping with it is a command that fails here.
  Most of those fail in Vim too (`fz` with no `z`, `l` at the end of a
  line). `x` on an empty line fails here and does not in Vim, so a mapping
  that deletes its way along a line and runs itself again stops here and
  goes on in Vim until Ctrl-C. (Step 1.8.)
- Keys that are waiting for the rest of a mapping are not shown while they
  wait (`'showcmd'`, step 1.15).
- With `'langmap'`, Vim applies the table to the second and later keys of
  a mapping's left side in Insert mode too; here it is applied where
  commands are read, and nowhere else.
- When a mapping is made again for a mode, it keeps its place among the
  others; in Vim it keeps it only if it was made for exactly the same
  modes. The place matters to `nowait` alone.

**Where:** `core/keys.ex`, `core/keymap.ex`, `core/vim.ex` (pending-key
handling), `runtime/workspace.ex`, `gui/root_scene.ex`; and, new,
`core/typeahead.ex`, `core/maps.ex`, `core/langmap.ex`,
`runtime/mappings.ex`, `runtime/interrupt.ex`.
**Done when:** the key-name round trip is a property test over every name
in Neovim's `key-notation`, and mapping timeouts match the oracle.
