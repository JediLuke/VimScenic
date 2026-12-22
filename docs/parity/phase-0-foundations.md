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

- [ ] **Buffer numbers** that are never reused in a run (`:ls`, `:b N`,
      `bufnr()`); the differ's and the tree's buffers get numbers too, and
      are *unlisted*.
- [ ] **Window ids** (1000 upward, never reused) as well as window numbers
      (position in the layout, 1 upward), and **tab page handles**.
- [ ] **Variables with scope:** a key-value store per buffer (`b:`), window
      (`w:`), tab page (`t:`) and one global (`g:`), holding any Elixir
      term. `b:changedtick` counts changes to a buffer. Read-only editor
      values (`v:count`, `v:register` and the rest of the 99 `v:` names)
      are functions on the session, each row of a table in the manual;
      the writable ones are writable (`v:hlsearch`, `v:errmsg`,
      `v:warningmsg`, `v:statusmsg`, `v:char`, `v:completed_item`,
      `v:fcs_choice`, `v:swapchoice`, `v:this_session`, `v:searchforward`).
      A script can watch a store for changes to a key.
- [ ] **Buffer-local and window-local things have one home:** keymaps,
      user commands, autocommands, options and variables that belong to a
      buffer die with it. `Runtime.Document` owns its buffer's; the
      workspace owns windows'.
- [ ] **`changedtick` and change records.** Every edit produces a record
      (first line, old last line, new last line, byte offsets and lengths)
      that later feeds change listeners (6.3), tree-sitter (7.1) and the
      language client (7.2). The record is built in `Core.Buffer.apply/3`,
      where the edit is known exactly.

**Where:** `runtime/session.ex`, `runtime/document.ex`, `core/buffer.ex`,
`core/layout.ex`.
**Done when:** `:ls` shows stable numbers across opening and closing, and a
test shows change records replay one buffer into another exactly.

## 0.4 Event bus

Neovim has 136 autocommand events. The user-facing `:autocmd` is step 6.2;
this step is the plumbing, so each later step can announce what it does as
it is built.

- [ ] **`Runtime.Events.emit(event, data)`** from the workspace and from
      documents, with the data Neovim passes: buffer, file, match, window,
      and event-specific fields.
- [ ] **Ordering as in Vim.** Handlers for an event run in the order they
      were added, on the workspace's own turn, before the next key is read.
      *Pre* events run before the action and can change or veto it where
      Vim allows (`BufWritePre` may edit the text; `BufWriteCmd` replaces
      the write).
- [ ] **No re-entry by default.** An event raised while handling an event
      is dropped unless the handler asked for nesting, as `++nested` does;
      nesting stops at depth 10 (`E218`). The exceptions are Vim's: some
      events fire even inside a non-nested handler (`Chan*`,
      `CmdUndefined`, `Signal`, `TermRequest`), some never recurse, and a
      scroll caused by a handler is announced afterwards, not dropped.
- [ ] **Locks while a handler runs.** Each event states what its handlers
      may not do, with Vim's errors: the text lock (no buffer changes, no
      switching buffers or windows, `E565`/`E523`), the layout lock for
      window events, "may not change the layout" for `DiffUpdated`. API
      calls honour the same locks, and the sandbox of step 5.9 is one more
      of them.
- [ ] **The handler set is fixed when the event fires:** handlers added
      during it wait for the next time; buffer-local handlers of a buffer
      wiped meanwhile are skipped.
- [ ] **Handlers that decide the outcome** through the value Vim uses:
      `v:char` (`InsertCharPre`), `v:swapchoice` (`SwapExists`),
      `v:fcs_choice` (`FileChangedShell`), abort for `CmdlineLeave`; a
      handler that raises in a `*Pre` event abandons the command and the
      matching `*Post` event does not fire.
- [ ] **For some events the current buffer is not the event's buffer**
      (`BufAdd`, `BufDelete`, `BufUnload`, `BufWipeout`); the data says
      which is which. The search pattern, its highlighting and `.` are
      saved and restored around handlers.
- [ ] **The first events,** from what exists today: `BufNew`, `BufAdd`,
      `BufReadPre`, `BufReadPost`, `BufNewFile`, `BufEnter`, `BufLeave`,
      `BufWinEnter`, `BufWinLeave`, `BufWritePre`, `BufWritePost`,
      `BufDelete`, `BufUnload`, `BufWipeout`, `WinNew`, `WinEnter`,
      `WinLeave`, `WinClosed`, `WinResized`, `WinScrolled`, `InsertEnter`,
      `InsertLeave`, `InsertCharPre`, `ModeChanged`, `CursorMoved`,
      `CursorMovedI`, `TextChanged`, `TextChangedI`, `TextYankPost`,
      `CmdlineEnter`, `CmdlineLeave`, `CmdlineChanged`, `VimEnter`,
      `VimLeavePre`, `VimLeave`, `VimResized`, `FocusGained`, `FocusLost`,
      `OptionSet`, `DirChanged`, `FileChangedShell`, `SafeState`.
- [ ] **`CursorHold`** after `'updatetime'` with no key, by a timer the
      workspace cancels on input.
- [ ] **Cost when nobody listens is nothing:** an event with no handler
      builds no data.

**Where:** new `runtime/events.ex`; calls added in `runtime/workspace.ex`
and `runtime/document.ex`.
**Done when:** a test subscribes to every event above and sees them in
Vim's order for: open a file, edit, write, split, close.

## 0.5 Vim regular expressions

Decided: `/`, `?`, `:s`, `:g`, `:vimgrep`, `:syntax`-like matching and every
option that holds a pattern take **Vim's** syntax. Elixir's `:re` (PCRE)
stays the engine; a translator sits in front of it.

- [ ] **`Core.VimRegex.compile(source, opts)`** returning a compiled
      pattern and the flags found. Pure, and total: a pattern it cannot
      translate is an error with Vim's message (`E486`, `E54` …), never a
      crash and never a different match.
- [ ] **Magic levels:** `\m` (default), `\v`, `\M`, `\V`, switchable inside
      the pattern.
- [ ] **Atoms:** `.`, `^`, `$`, `\<`, `\>`, `\zs`, `\ze`, `\_.`, `\_s` and
      the other `\_x` (match across lines), `\n`, `\r`, `\t`, `\e`, `\b`,
      `~` (last substitute string), `\%^`, `\%$`, `\%V` (inside the Visual
      area), `\%#` (cursor), `\%'m` (mark), `\%23l` `\%<23l` `\%>23l` and
      the same for `c` and `v` (line, column, virtual column), `\%d123`
      `\%x2a` `\%u20ac` `\%U…` (code points), `\%[…]` (optional sequence),
      `\%C` (ignore combining characters).
- [ ] **Classes:** `\i \I \k \K \f \F \p \P \s \S \d \D \x \X \o \O \w \W
      \h \H \a \A \l \L \u \U`, each tied to the option that defines it
      (`'iskeyword'`, `'isident'`, `'isfname'`), `[…]` with `[:alpha:]` and
      friends, equivalence classes `[[=a=]]`.
- [ ] **Multis:** `*`, `\+`, `\=`, `\?`, `\{n,m}`, `\{-n,m}` (as few as
      possible), `\@>`, `\@=`, `\@!`, `\@<=`, `\@<!` (with Vim's limits on
      look-behind length).
- [ ] **Groups:** `\(…\)`, `\%(…\)`, `\|`, `\&` (both branches must match
      at the same place), back references `\1`–`\9`, `\z(…\)` out (syntax
      files only).
- [ ] **Case:** `\c`, `\C`, with `'ignorecase'` and `'smartcase'` applied
      when neither is present.
- [ ] **Match semantics that differ from PCRE** are handled, not ignored:
      Vim's alternation and `\&`, `\zs` setting the start after the match
      was found, `$` meaning end of line only at the end of a branch,
      `\{}` counts, line-crossing atoms working on a buffer that stores
      lines apart.
- [ ] **A matcher over the buffer,** not over one string: forward and
      backward search from a position, wrap-around, with a time budget
      (`'redrawtime'`, `'maxmempattern'`) so a bad pattern cannot hang the
      editor; `Ctrl-C` stops it.
- [ ] **`'regexpengine'`** is accepted and ignored.
- [ ] **Project search and the pickers keep PCRE** behind a flag, since
      they are not Vim features; `:vimgrep` uses Vim's syntax.

**Where:** new `core/vim_regex.ex`; `core/pattern.ex` becomes a thin caller;
`core/buffer.ex` search functions.
**Done when:** every example in Neovim's `pattern.txt` gives the same
matches in the oracle, plus 5,000 generated patterns over random text.

## 0.6 Keys, typeahead and timeouts

- [ ] **Every key name Vim knows** parses and prints: `<F1>`–`<F63>`,
      `<Help>`, `<Undo>`, `<Find>`, `<Select>`, `<kOrigin>`, `<Char-N>`,
      keypad keys (`<kPlus>`, `<k0>` …), `<Nul>`, `<NL>`, `<Bar>`, `<Bslash>`,
      `<lt>`, modifiers `<S-…>`, `<C-…>`, `<M-…>`/`<A-…>`, `<D-…>`, combined
      (`<C-S-…>`), mouse keys (`<LeftMouse>`, `<LeftDrag>`, `<LeftRelease>`,
      `<2-LeftMouse>` …, wheel keys), and the pseudo-keys `<Nop>`,
      `<Plug>`, `<Cmd>`, `<Ignore>`, `<Leader>`, `<LocalLeader>`.
- [ ] **A typeahead buffer** between the window and the interpreter, so
      keys from a mapping, `:normal`, a macro, `feedkeys()` and the keyboard
      queue in the order Vim defines, with "remap or not" carried per key.
- [ ] **Timeouts:** `'timeout'`, `'timeoutlen'` for a mapping with a longer
      mapping pending (today a prefix waits for ever), `'ttimeout'` and
      `'ttimeoutlen'` accepted; `<nowait>` mappings.
- [ ] **`'maxmapdepth'`** stops runaway recursive mappings with `E223`.
- [ ] **`'langmap'` and `'langremap'`:** keys translated in Normal mode
      before mappings are looked up; multibyte entries; `:lmap`, `'keymap'`
      and `:loadkeymap` for typing another script in Insert mode, toggled
      with `Ctrl-^`; `'iminsert'`, `'imsearch'`.
- [ ] **Input methods:** composed characters and dead keys arrive from the
      window as finished characters; `'imdisable'`, `'imcmdline'` accepted.
- [ ] **`Ctrl-C` interrupts:** a long search, a `:g`, a macro or a script
      can be stopped; the workspace checks an interrupt flag between steps
      of anything that loops. While waiting for input it only does the
      mode's own action and keeps the typeahead; when it interrupts a
      command it is not also processed as a key; child processes get
      SIGINT first.
- [ ] **Alt chords:** case-sensitive (`<M-a>` is not `<M-A>`); an unmapped
      Alt chord in Insert, Visual or the command line acts as `<Esc>`
      followed by the key. `<C-I>` and `<Tab>`, `<C-M>` and `<CR>`,
      `<C-[>` and `<Esc>` are separate keys for mappings.
- [ ] **Typeahead saved and restored** around a prompt (`inputsave`,
      `inputrestore`).

**Where:** `core/keys.ex`, `core/keymap.ex`, `core/vim.ex` (pending-key
handling), `runtime/workspace.ex`, `gui/root_scene.ex`.
**Done when:** the key-name round trip is a property test over every name
in Neovim's `key-notation`, and mapping timeouts match the oracle.
