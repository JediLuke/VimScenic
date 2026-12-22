# Phase 2: The command line and Ex

Neovim has 564 Ex commands; VimScenic has about 45. Each one is a row in
[ex-commands.md](ex-commands.md) naming the step that builds it. This phase
builds the parser everything else needs and the commands that are not tied
to a later subsystem.

[Back to the plan](README.md)

## Before the steps: corrections to what exists

Found by the same audit ([ex-commands.md](ex-commands.md), rows marked
`partial`).

- [x] **Abbreviated names.** A command answers to every abbreviation
      between its shortest and its full name: `:w`, `:wr`, `:wri`, `:writ`
      and `:write` are one command, and `:sus` is `:suspend`, not `:s`.
      The table of step 2.1 was started for this: the names of all of
      Vim's Ex commands with their shortest forms
      (`priv/ex_commands.exs`, `core/ex/table.ex`), and Vim's rules for
      where a name ends (`:b2`, `:sgi`, `:dl`, `:ka`, `:!ls`). Which
      command a typed name stands for is checked against Neovim's own
      `fullcommand()` for every prefix of every name
      (`test/oracle/ex_names_test.exs`). A command registers under Vim's
      full name and the abbreviations follow.
- [x] **Commands that are accepted and do nothing** say so until built.
      Every command of Vim's that VimScenic does not have, letters or not
      (`:!cmd`, `:&`, `:>`, `:normal`, `:g`), answers `E319: The command is
      not available in this version`, which is what Neovim says of a
      command it was built without. A line that names no command is
      `E492`. A mark (`:'a`) or a pattern (`:/pat/`) as an address is read
      and refused by name until steps 1.2 and 2.1 follow it. A bare `:+`
      and `:-` move a line, as in Vim, and `:*` is the last selection.
      `'<,'>` with no selection ever made is `E20: Mark not set`.
- [x] **`:bd N`** closes buffer N, and `:bd name` the buffer named.
- [x] **`:w {name}`** writes a copy and keeps the buffer's name and its
      unsaved state (a buffer with no name takes the name, as in Vim);
      `:saveas` renames. Neither writes over a file that exists without
      `!` (`E13`).
- [x] **`:s` flags `c` and `n`.** `n` counts the matches and changes
      nothing; `e` makes no match no error. `c` is refused by name, with
      the other flags not built yet (`&`, `p`, `#`, `l`, `r`, a count), so
      that a substitute asked to confirm is never carried out unasked; the
      prompts themselves are step 1.14. `:s` alone and `:sg` (the last
      substitute again) say they are not in this version.
- [x] **`:new` and `:vnew`** open an empty buffer.
- [x] **Names that collide with Vim's are given back.** `:files` is Vim's
      `:ls`; `:lg` is `:lgetfile`; `:diff` abbreviates `:diffupdate`; the
      keys `]f` and `[f` are `gf`. VimScenic's own commands have names
      that start with an uppercase letter, which is Vim's rule for
      commands that are not built in and the form they take as bundled
      plugins in step 6.10: `:Tree`, `:Reveal`, `:Files`, `:Pick`,
      `:LiveGrep`, `:Palette`, `:Replace`, `:Apply`, `:Changes` (the old
      `:diff [REF]`), `:Menubar`, `:Config`, `:Commands`, `:EvalBuffer`.
      As in Vim, such a command answers to any beginning that could be no
      other (`:Tr`), and an ambiguous one is `E464`. A command defined
      from `init.exs` follows the same rule: a lower-case `ex:` name is
      refused with `E183`. `:grep` and `:vimgrep` become Vim's in step
      5.7, with today's search behind them. The differ's "next changed
      file" keys are `]F` and `[F`. The menus and the README changed with
      them, and every one of these commands is documented inside the
      program (the documentation gate of step 0.1).

## 2.1 Ex parser: ranges, modifiers, bars

- [ ] **A table of every Ex command:** full name, shortest abbreviation
      (these two are done: see the corrections above),
      what it accepts (range, count, bang, register, file names, `+cmd`,
      `++opt`, whether `|` ends it, whether it is allowed in the cmdwin or
      in a sandbox, its default range), and its completion kind. Generated
      from `priv/ex_commands.exs`. Parsing is then one function for all.
- [ ] **Ranges:** line numbers, `.`, `$`, `%`, `'m`, `'<,'>`, `/pat/`,
      `?pat?`, `\/` `\?` `\&` (last search or substitute pattern), `*`
      (the last Visual area), `+N` `-N` offsets (several, a missing number
      meaning 1), chained patterns `/a//b/`, what line 0 means per command,
      ranges widened to whole closed folds, `;` (the cursor moves before the second address),
      default ranges per command, a count after the command, backwards
      ranges asking to swap, `E16` for an invalid one. `:N` alone goes to
      the line (exists).
- [ ] **`|` separates commands,** except in the commands that take the rest
      of the line (`:g`, `:normal`, `:!` …); in a `:map` a `|` ends the
      command unless written `<Bar>`, `\|` or `Ctrl-V |`; `<NL>` separates
      too; `"` starts a comment where Vim allows it; `:|` prints the line
      and a colon after a range is ignored.
- [ ] **Command modifiers,** which wrap any command: `:silent[!]`,
      `:unsilent`, `:verbose`, `:vertical`, `:horizontal`, `:tab`,
      `:aboveleft` `:leftabove`, `:belowright` `:rightbelow`, `:topleft`,
      `:botright`, `:keepalt`, `:keepjumps`, `:keepmarks`, `:keeppatterns`,
      `:lockmarks`, `:noautocmd`, `:noswapfile`, `:confirm`, `:hide`,
      `:filter[!] /pat/` (filters the output of the command).
- [ ] **Special characters in file arguments:** `%`, `#`, `#N`, `##`,
      `#<N`, `<cword>`, `<cWORD>`, `<cexpr>`, `<cfile>`, `<afile>`,
      `<abuf>`, `<amatch>`, `<sfile>`, `<script>`, `<slnum>`, `<client>`,
      with the modifiers `:p :h :t :r :e :~ :. :s?pat?sub? :gs :S`;
      backticks (`` `cmd` `` and `` `=expr` `` with Elixir), wildcards
      `* ** ? [abc] {a,b}`, `~` and environment variables; `\` escapes.
- [ ] **`+cmd` and `++opt`** before a file name: `:e +42 f`, `:e +/pat f`,
      `++enc=`, `++ff=`, `++bin`, `++nobin`, `++bad=`, `++edit`, `++p`.
- [ ] **Errors carry Vim's numbers and words** (`E492: Not an editor
      command`, `E481: No range allowed`, `E488: Trailing characters` …),
      because scripts and users search for them.
- [ ] **Abbreviated names resolve as Vim's do** (`:s` is `:substitute`, not
      `:split`), and user commands must start with an uppercase letter.

**Where:** `core/ex.ex` grows from 181 lines into the real parser;
`priv/ex_commands.exs`; `runtime/commands.ex` keeps the implementations.
**Done when:** every command line in Neovim's `cmdline.txt` examples parses
to the same command, range and arguments (a table-driven test).

## 2.2 Ex editing commands

- [ ] **Line commands:** `:d [x] [count]`, `:y`, `:pu[!] [x]`, `:iput`
      (put with indent), `:m`, `:t`/`:co`, `:j[!]`, `:>` `:<`, `:norm[!]`,
      `:p`, `:nu`/`:#`, `:l`, `:=`, `:z` (with its flags), `:go`,
      `:dl` `:dp` style print flags (`l`, `#`, `p`) after a command.
- [ ] **`:g/pat/cmd` and `:v`:** mark matching lines first, then run the
      command on each mark that still exists; default command `:p`; a
      nested `:g` or `:v` works on the current line only and may not take
      a range (`E147`), which is what makes `:g/a/v/b/cmd` work; `:g` with
      `:normal`; sets both the last search and the last substitute
      pattern; no jumps recorded; one undo step; interruptible.
- [ ] **`:normal[!] {keys}`** on a range, running to completion (an
      unfinished command is aborted), with mappings unless `!`.
- [ ] **`:sort`** with `!`, `i`, `n`, `f`, `x`, `o`, `b`, `u`, `r` and a
      `/pattern/`; stable. **`:uniq`** (0.13) with its flags.
- [ ] **`:a`, `:i`, `:c`:** read lines until a lone `.`; `:startinsert[!]`,
      `:startreplace`, `:startgreplace`, `:stopinsert`.
- [ ] **`:undo` `:redo`** and the commands of 1.13; `:retab` (1.12);
      `:center` `:left` `:right` (1.11); `:k` `:mark` (1.2).
- [ ] Every command here is one undo step and sets `'[` and `']`.

## 2.3 Command-line editing, completion, history, cmdwin

Today: arrows, Home/End, `Ctrl-B`/`Ctrl-E`, `Ctrl-U`, `Ctrl-W`,
`Ctrl-R {reg}`, history with Up/Down, Tab for a command or file name.

- [ ] **All editing keys** of the command line ([keys.md](keys.md),
      "Command-line editing"): `Ctrl-V`/`Ctrl-Q`, `Ctrl-K` (digraph),
      `Ctrl-R` variants (1.1), `Ctrl-\ e` (replace the line with an Elixir
      expression's result), `<S-Left>` `<C-Left>` word moves, `<Insert>`
      overstrike, `<Del>`, `Ctrl-C`, `Ctrl-]`, `Ctrl-J`, mouse click.
- [ ] **Completion kinds:** commands, file names, directories, buffers,
      options and their values (`:set opt=<Tab>`), help tags, highlight
      groups, events, mappings, user commands, colour schemes, file types,
      shell commands, environment variables, tags, arguments of user
      commands (`-complete=`, with custom Elixir functions returning plain
      items or items with kind, menu and info for the popup).
- [ ] **`'wildmenu'`, `'wildmode'`, `'wildoptions'`** (`pum`, `fuzzy`,
      `tagfile`, `exacttext`), `'wildchar'`, `'wildcharm'`, `'wildignore'`,
      `'wildignorecase'`, `'suffixes'`; keys `<Tab>` `<S-Tab>` `Ctrl-N`
      `Ctrl-P` `Ctrl-D` (list) `Ctrl-A` (insert all) `Ctrl-L` (longest),
      `Ctrl-Z` (complete by `'wildmode'` whatever `'wildchar'` is),
      and in the popup `<Left>` `<Right>` `<Up>` `<Down>` `Ctrl-Y` `Ctrl-E`.
- [ ] **Five histories:** command, search, expression, input, debug;
      `'history'` entries each; `:history [type] [first,last]`; `<Up>`
      and `<Down>` recall entries starting with what is typed, `<S-Up>`,
      `<PageUp>` walk all; duplicates move to the end.
- [ ] **Command-line window** (`q:`, `q/`, `q?`, `Ctrl-F` from the command
      line, `'cedit'`, `'cmdwinheight'`): the history as a buffer, edited
      with all of Normal and Insert mode; `<CR>` runs the line. As in 0.13
      it is an ordinary buffer and window: other windows can be used while
      it is open, `'inccommand'` works in it, and its type character is in
      the status column. `CmdwinEnter`, `CmdwinLeave`.
- [ ] **Events:** `CmdlineEnter`, `CmdlineLeavePre`, `CmdlineLeave`,
      `CmdlineChanged`, `CursorMovedC`.
- [ ] **Ex mode** (`:exmode`, `1q:`): in 0.13 a command-line window that
      stays open and acts as a command prompt, each `<CR>` running a line;
      `:visual` leaves it. Scripted (non-interactive) Ex mode is `-es`
      (8.1).
- [ ] **The command line seen from a script:** read its text, cursor,
      type and prompt while it is being edited; replace the text or move
      the cursor; the type of the command-line window; the state of
      completion (`cmdcomplete_info`, the completion kind in use, whether
      the wild menu is showing); trigger completion from a mapping
      (`wildtrigger`), which gives automatic completion as you type,
      inside `/`, `?`, `:g`, `:v` and `:vimgrep` patterns too; fuzzy
      matching (`matchfuzzy`, fzy scoring).
- [ ] **Prompts a script opens:** a highlight callback colours the text as
      it is typed (`input()`'s `highlight`); hidden input for secrets;
      completion kinds; the Elixir prompts (`:elixir`, `:=`, `"=`) complete
      module, function, option and variable names.
- [ ] **Prompts typed like a command line:** `input()`, `confirm()`,
      `inputlist()` equivalents use the same editor and history.

**Where:** the `cmdline` part of `core/vim.ex`, `gui/cmdline_view.ex`, and
the popup from step 4.8.

## 2.4 `:set` and friends

On the registry of step 0.2.

- [ ] **Every form:** `:set` (changed options), `:set all`, `:set opt`,
      `opt?`, `noopt`, `opt!`/`invopt`, `opt&` (default), `opt&vim`,
      `all&`, `opt=value`, `opt:value`, `opt+=`, `opt^=`, `opt-=`,
      `opt<` (drop the local value), several per line, values with escaped
      spaces and `|`.
- [ ] **`:setlocal`, `:setglobal`** with the same forms; what plain `:set`
      does for each scope follows Vim.
- [ ] **List and flag options** add and remove items the way Vim does
      (commas for lists, single characters for flags, no duplicates).
- [ ] **Expansion in values:** `~`, environment variables, for options
      that hold paths.
- [ ] **`:verbose set opt?`** says where an option was last set (file and
      line of the script).
- [ ] **`:options`** opens a buffer listing every option by group with its
      current value, where `<CR>` on a line changes it.
- [ ] **Number options accept** decimal, hex and octal; out-of-range and
      wrong-type values give Vim's errors (`E474`, `E521`).

## 2.5 Mappings, abbreviations, user commands, menus

Today: `map/4`, `unmap/3` and `mappings/1` in `init.exs`, which make
mappings as Vim has them (`Core.Maps`, read through `Core.Typeahead`:
modes, `remap:`, `nowait:`, `buffer:`, the wait of `'timeoutlen'`,
`'maxmapdepth'`; step 0.6); the key bindings the editor ships with, which
are data too and are read by the interpreter (`Core.Keymap`); named
commands; a menu bar.

- [ ] **The `:map` family from the command line:** `:map`, `:nmap`,
      `:vmap`, `:xmap`, `:smap`, `:omap`, `:map!`, `:imap`, `:lmap`,
      `:cmap`, `:tmap`, each with `nore`, `un` and `mapclear` forms;
      listing with no arguments (and where it was defined under
      `:verbose`).
- [ ] **Map arguments:** `<buffer>`, `<nowait>`, `<silent>`, `<expr>` (the
      right side is an Elixir function returning keys), `<unique>`,
      `<script>` and `<special>` accepted; `<Cmd>…<CR>` right sides that
      run without leaving the mode; `<Plug>` names; `<Leader>`,
      `<LocalLeader>` from `g:mapleader`, `g:maplocalleader`.
- [ ] **Operator-pending mappings and `omap`-defined text objects;**
      mappings for Select, Terminal and Lang-Arg modes.
- [ ] **Recursive and non-recursive expansion,** ambiguity resolved by
      `'timeoutlen'` (0.6), a mapping that starts with its own left side
      not recursing, `'maxmapdepth'`.
- [ ] **Neovim's default mappings** (`:help default-mappings`), every one,
      each an ordinary mapping a user can remove: `Y` (as `y$`); `Ctrl-U`
      and `Ctrl-W` in Insert starting an undo step; `Ctrl-L`; `&` (as
      `:&&`); Visual `@` (run a register on each selected line), Visual
      `*` and `#` (search for the selection); `gc`, `gcc` (7.9); `gO`,
      `K`, `gra`, `gri`, `grn`, `grr`, `grt`, `grx`, `Ctrl-S` in Insert
      (7.2); `]d [d ]D [D`, `Ctrl-W d` (7.3); the bracket pairs `[q ]q [Q
      ]Q [ Ctrl-Q ] Ctrl-Q` (quickfix), `[l ]l [L ]L [ Ctrl-L ] Ctrl-L`
      (location list), `[t ]t [T ]T [ Ctrl-T ] Ctrl-T` (tags), `[a ]a [A
      ]A` (arguments), `[b ]b [B ]B` (buffers), `[<Space> ]<Space>` (add
      a blank line); `an`, `in`, `]n`, `[n` (7.1); the default mouse popup
      menu (4.9). Neovim's default autocommands and default option values
      (`:help nvim-defaults`) come with them.
- [ ] **Abbreviations:** `:ab`, `:iab`, `:cab`, `nore` and `un` forms,
      `:abclear`, the three kinds (full-id, end-id, non-id), expansion on a
      non-keyword character, `Ctrl-]`, `Ctrl-V` to avoid; `<expr>` and
      `<buffer>`.
- [ ] **User commands from the command line:** `:command[!]` with `-nargs`,
      `-range`, `-count`, `-addr`, `-bang`, `-bar`, `-register`, `-buffer`,
      `-complete`, `-keepscript`, `-preview` (live preview like
      `'inccommand'`), `-desc`; replacement text escapes `<args>`,
      `<q-args>`, `<f-args>`, `<line1>`, `<line2>`, `<range>`, `<count>`,
      `<bang>`, `<mods>`, `<reg>`, `<lt>`; `:delcommand`, `:comclear`;
      `CmdUndefined`. The right side may be Ex text or, from Elixir, a
      function (as `define_command/4` does today).
- [ ] **`:menu` drives the menu bar.** `:menu`, `:noremenu`, `:unmenu` for
      every mode, `:amenu`, priorities, `-sep-` separators, sub-menus by
      dotted paths (the bar has none today), `&` accelerators, `<Tab>`
      right-aligned text, `:tmenu` tooltips, `:emenu` to run an item,
      `:popup` for the mouse menu `PopUp`, `MenuPopup` event, `'menuitems'`,
      `:menu enable` and `disable`. VimScenic's own default menus are
      defined through this, and so is the `ToolBar` menu that the toolbar
      of step 8.2 shows as buttons.

## 2.6 Messages

Today: one echo area and an `[Eval]` buffer.

- [ ] **Message history** (`:messages`, `:messages clear`, `g<` to see the
      last output again), kinds (normal, error, warning, more, confirm,
      search count, progress) with their highlight groups.
- [ ] **`'cmdheight'`** (0 hides the line, per tab page in 0.13),
      `'showcmd'`, `'showcmdloc'`, `'showmode'`, `'ruler'`, `'report'`
      ("3 lines yanked" threshold), `'shortmess'` with every flag,
      `'more'` and the more-prompt keys, the hit-enter prompt,
      `'verbose'`, `'verbosefile'`, `'debug'`, `'belloff'`,
      `'errorbells'`, `'visualbell'`, `'warn'`.
- [ ] **Neovim's newer message UI** (`ui2`): messages in their own small
      window that expands, a pager for long output, a dialog window for
      prompts, `'messagesopt'` (`hit-enter`, `wait:`, `history:`, `pager`,
      `timeout`), a command line that overlays windows when it grows
      beyond `'cmdheight'`.
- [ ] **Progress messages** (`nvim_echo` with a kind and percent) and the
      `Progress` event, shown in the status line or message window; slow
      `:write` and `:edit` report progress; `'busy'`.
- [ ] **`:silent`, `:unsilent`, `:verbose`** (2.1) and **`:redir`** to a
      file, a register or a variable; `:redraw[!]`, `:redrawstatus`,
      `:redrawtabline`.
- [ ] **Confirm dialogs** (`'confirm'`, `:confirm`): save, discard or
      cancel on `:q`, `:e`, `:bd` with unsaved changes.
- [ ] **Error messages carry Vim's `E` numbers.**

## 2.7 Scripting commands in Elixir

The scripting language is Elixir. Vimscript's control flow (`:if`, `:for`,
`:function`, `:let` …) is intentionally excluded; these are the commands
kept, taking Elixir where Vim takes Vimscript or Lua.

- [ ] **`:elixir {code}`** (alias of today's `:eval`; stands in for
      `:lua`), **`:elixir << EOF`** heredocs in sourced files,
      **`:exdo {code}`** (runs for each line of a range with `line` and
      `linenr` bound, replacing the line with the result; stands in for
      `:luado`), **`:exfile {path}`** (`:luafile`), **`:= {expr}`** prints.
- [ ] **`:echo`, `:echon`, `:echomsg`, `:echoerr`, `:echohl`** with an
      Elixir expression; **`:execute`** builds a command line from Elixir
      strings; **`:call`** runs an expression for its effect;
      **`:eval`** stays.
- [ ] **`:source`** for `.exs` files (exists), for a range of the current
      buffer, and for **`.vim` files limited to plain Ex commands** (set,
      map, command, autocmd, highlight, colorscheme) so simple vimrc-style
      files work; anything else in them is reported with its line.
- [ ] **`:runtime[!] {file}`**, **`:scriptnames`** (6.1); `SourcePre`,
      `SourcePost`, `SourceCmd`.
- [ ] **Bindings carry over** between evaluations (as now); each script
      file is evaluated in its own binding with the API imported.

## 2.8 Shell and directories

- [ ] **`:!cmd`, `:!!`,** with `%` and `#` expanded and `!` meaning the
      last command; output shown in the message pager; `Ctrl-C` sends
      SIGINT. **`:{range}!filter`** replaces lines with the program's
      output (and `!{motion}` of 1.8). **`:r !cmd`**, **`:w !cmd`**.
- [ ] **Shell options:** `'shell'`, `'shellcmdflag'`, `'shellpipe'`,
      `'shellredir'`, `'shellquote'`, `'shellxquote'`, `'shellxescape'`,
      `'shellslash'`, `'shelltemp'`.
- [ ] **`system()` and `systemlist()`** equivalents in the API.
- [ ] **Events:** `ShellCmdPost`, `ShellFilterPost`, `FilterReadPre/Post`,
      `FilterWritePre/Post`.
- [ ] **Directories:** `:cd`, `:cd -`, `:lcd` (window), `:tcd` (tab page),
      `:bcd` (buffer, 0.13), each with `!` to unset; `:pwd` says which
      scope applies; `'autochdir'`, `'cdpath'`, `'cdhome'`; `DirChangedPre`,
      `DirChanged`.
- [ ] **`:sleep`** (with `m`), interruptible.
