# How this list was checked

[Back to the plan](README.md)

The plan was written by one author. Whether it covers base Neovim was then
checked three ways, each independent of the plan's text. This page records
the method, the numbers, and what the check changed. Checked on
2026-12-22 against Neovim v0.13.0.

## 1. Every indexed entry, mechanically

Neovim's reference documentation lists its own surface: every key of every
mode and every Ex command (`index.txt`), every option (`options.txt`),
every autocommand event (`autocmd.txt`), every API function (`api.txt`),
every Vimscript built-in function (`vimfn.txt`) and every function of its
Lua modules (`lua.txt`, `lsp.txt`, `treesitter.txt`, `diagnostic.txt`).
`scripts/parity/extract.py` reads those files into `nvim.json`: **2,857
entries**. `classify.py` gives each one a step of the plan, an adaptation,
or a stated exclusion, and exits with an error if any entry has none.
`render.py` writes the tables. Nothing in those lists can be forgotten,
because the list is not ours.

| Table | Entries | To build | Adapted | Excluded |
|---|---|---|---|---|
| Keys (ten mode tables) | 717 | 715 | 1 | 1 |
| Ex commands | 564 | 492 | 16 | 56 |
| Options | 364 | 347 | 0 | 17 |
| Events | 136 | 130 | 5 | 1 |
| API functions | 171 | 137 | 9 | 25 |
| Vimscript functions | 446 | 269 | 150 | 27 |
| Lua API functions | 459 | 322 | 137 | 0 |

("To build" here includes what is already done; see part 3. The live
counts are in [progress.md](progress.md).)

What this cannot see: behaviour that no single key, command or option
names. That is part 2.

## 2. Every documented behaviour, by independent readers

Two readers who had not seen the plan and did not look at VimScenic went
through Neovim's documentation, file by file, and wrote down every
behaviour a faithful clone would have to reproduce: one on the editing
side (motions, changes, windows, files, quickfix, folding, spelling, diff,
options, the user manual), one on the platform side (API, events, Lua and
Vimscript as capabilities, language servers, diagnostics, syntax trees,
the terminal, jobs, packages, bundled plugins, and the release notes of
0.10 to 0.13).

- Editing side: **1,812 behaviours**.
- Platform side: **1,782 behaviours**.

Six checkers, each starting from nothing but the plan and a third of one
list, then gave **every one of the 3,594 lines** a verdict: the plan
covers it (naming the step), an exclusion covers it (naming the reason),
the plan mentions the feature but not this rule, or the plan has nothing.

| Verdict | Lines | Share |
|---|---|---|
| Covered by a step as written | 2,342 | 65% |
| Feature in the plan, this rule not spelled out | 776 | 22% |
| Nothing in the plan | 62 | 2% |
| Falls under a stated exclusion | 414 | 12% |

The 838 lines of the second and third rows are now in the plan: every
covered or added behaviour is a checklist line under its step in
`behaviours-phase-0` … `8` (3,180 lines, the added ones marked †), and the
excluded ones are listed with their reasons in
[behaviours-excluded.md](behaviours-excluded.md). So the answer to "do
this list and what exists cover core Neovim" is: after the additions,
every behaviour the two readers found is either a line to build or a
stated exclusion, and none is unaccounted for.

Of the 414 excluded lines, 379 were placed under an exclusion by the
checkers and 35 were moved there afterwards by decision, each under a
reason that is now in the plan's exclusion table: per-language runtime
files for languages VimScenic does not ship, detached top-level windows,
Windows-only behaviour, WebAssembly, deprecated API names,
private API functions, Neovim's build system.

### What the check changed in the plan

Statements that were wrong and were corrected:

- Repeating a Visual operation is semantic in Neovim, not fixed-size.
- Ex mode in 0.13 is a persistent command-line window, not a `:` loop.
- The `'exrc'` prompt has no "allow": a file is viewed, then trusted with
  `:trust`.
- A terminal shows `[Process exited]` as virtual text, not as buffer text.
- Prompt buffers take multi-line input.
- A nested `:g` is allowed on the current line.
- `:bdelete` clears the buffer's options, variables and mappings.
- A modeline may set global options.
- Redefining an autocommand adds a second one; it does not replace.
- matchit is on by default; tar archives can be written back; the ShaDa
  file can be edited, not only viewed.
- Selecting text does not copy it to `"*`.
- `-Es` reads standard input as text, `-es` as commands.
- `'grepprg'=internal` means "`:grep` acts as `:vimgrep`".
- A swap file exists for every loaded file, not only modified ones.
- Several `v:` values are writable.

Structure that was missing and was added:

- Tab-page option scope and options that hold a function (0.2).
- Locks while a handler runs, nesting depth, the frozen handler set, and
  handlers that decide an outcome (0.4).
- The sandbox for expressions from untrusted places (5.9).
- The command line as seen from a script, and programmatic completion
  (2.3).
- A plugin taking over the message, command-line and popup-menu widgets
  (6.5).
- The language-server client as an object scripts use, configs as data,
  handler levels (7.2); the rest of the syntax-tree API (7.1); diagnostic
  details (7.3); terminal buffer rules and more of the emulator (7.5).
- A system-wide config and three runtime directories (6.1).
- Keys and commands that Neovim's index does not list: `:sg`, `:sc` and
  the other substitute-repeat forms; an Ex command as an operator's
  motion; command-line `Ctrl-Z`; `g==`; `]r` `[r`; `Ctrl-W <Enter>` in the
  quickfix window.
- Two more tables, [functions.md](functions.md) and
  [lua-api.md](lua-api.md), so that every scripting function has a stated
  home.
- Exclusions that had been implied but not stated (see the plan's table).

## 3. What VimScenic does today, by audit

A separate reader audited the existing editor against the same index:
reading the core, running the repository's 285-row grammar table, and
feeding about 690 key sequences of its own to the pure core. Result, over
the 1,645 keys, Ex commands and options:

| | Entries |
|---|---|
| Done (the ordinary use matches Vim) | 256 |
| Partial (works, with a difference) | 88 |
| Recognised only to say "not in this version" | 31 |
| Not built | 1,270 |

The statuses are in `scripts/parity/have.json` with the evidence for each
(a line of code, a test, or the probe that was run). The audit also found
about twenty places where a key that exists behaves differently from Vim,
and 120 rows that match in the ordinary case and differ at an edge. Those
are the "corrections to what exists" at the top of phases 1 and 2.

## What this check does not establish

- **It is a check of documents, not of behaviour.** No Neovim was run.
  The readers worked from Neovim's manual, and the checkers judged the
  plan's text. Behaviour that Neovim has and its manual does not describe
  is not in any list. Step 0.1 builds the oracle that compares VimScenic
  with a running Neovim; that is the real test and it starts with the
  first step.
- **"Covered" means named, not specified.** A checker accepted a line
  when a step names the behaviour or a feature whose documented behaviour
  includes it. The behaviour files carry the detail; the step text does
  not repeat it.
- **Placement is a checker's judgement.** A behaviour may sit under a
  neighbouring step to the one that will build it. The readers' lists
  also contain near-duplicates, mostly a release-note line repeating a
  reference line.
- **The plan changed while it was being checked.** Corrections went in
  during the run; each checker re-read the plan and re-judged before
  finishing, and says so in its report. The four corrections made after
  the last checker finished (the `'grepprg'`, swap-file, `'charconvert'`
  and spell-file wording) were not re-checked.
- **Parts of the audit rest on reading, not running.** Keys were fed to
  the pure core; commands that need the window (files, panes, lists) were
  judged from the code and the tests.
- **Some of Neovim's manual was skimmed** by the platform reader: the
  per-language section of `syntax.txt`, the Lua and libuv references, and
  the netrw help.

## Keeping it true

- When a step lands: set its rows to `have` in `scripts/parity/have.json`,
  run `python3 scripts/parity/render.py`, tick its boxes in the phase file
  and the behaviour file, in the same commit.
- `python3 scripts/parity/render.py --check` fails if the tables are
  stale; it belongs in `mix precommit`.
- When Neovim releases: put its docs through `extract.py`, change
  `NVIM_VERSION`, and `classify.py` will name every new entry that needs
  a home. The behaviour files are not regenerated (they hold ticks); the
  release notes are read and lines added by hand.
