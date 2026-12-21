# VimScenic

A keyboard-first, modal editor built on [Scenic](https://github.com/Jediluke/scenic), in Elixir.

Three things in one window:

1. **A Neovim-like editor.** Vim's editing grammar, a file tree, split
   panes, project-wide find and project-wide replace.
2. **A differ.** Changed files against a base commit, side by side, in the
   manner of git-tree-compare.
3. **A command bar for Elixir.** Every command by name (`Alt-x`), Elixir
   evaluated on request, and an `init.exs` that adds commands and key
   bindings.

A **menu bar** puts all of it on screen, with the keys that do each thing
printed beside it, so the editor can be learned from its menus.

![VimScenic: the menus, the file tree, editing, project search, the command bar and the differ](docs/demo.gif)

Fifty seconds of it: the file tree from the View menu, some of Vim's
grammar, a search across the project, the command bar, and the differ
following an edit as it is typed.

## Contents

- [Run it](#run-it)
- [Using it](#using-it)
- [Extending it](#extending-it)
- [How it is built](#how-it-is-built)
- [Testing](#testing)
- [Measured](#measured)
- [Limits and differences from Vim](#limits-and-differences-from-vim)
- [Found in Scenic along the way](#found-in-scenic-along-the-way)
- [License](#license)

## Run it

You need Erlang/OTP 28 and Elixir 1.20 (`.tool-versions` pins them for asdf)
and whatever `scenic_driver_local` needs to open a window on your system
(GLFW and its development headers on Linux).

```sh
mix deps.get
bin/vimscenic                 # the current directory as the project
bin/vimscenic lib/app.ex      # open a file; more files open in splits
bin/vimscenic ~/code/project  # that directory as the project
```

The Scenic forks are pinned to Git revisions in `mix.exs`, so a clone of this
repository alone builds. To work against your own checkouts of them beside
this one (`../scenic`, `../scenic_driver_local`, `../spex`,
`../scenic_mcp_experimental`), set `VIM_SCENIC_LOCAL_DEPS=1` before
`mix deps.get`.

`:q` on the last pane quits, and so does File → Quit. `:help` lists every
command.

## Using it

### Menu bar

Seven menus across the top of the window: File, Edit, Search, View, Go,
Tools and Help. Click a title to open its menu and an item to run it; with
a menu open, moving along the bar opens each in turn. From the keyboard,
`F10` opens the first menu and `Alt` with a menu's underlined letter opens
that one; the arrows (or `h j k l`) move, `Enter` chooses and `Esc` closes.

| | |
|---|---|
| File | new, open by name or by path, open a folder, save, save as, save all, close the buffer, quit |
| Edit | undo, redo, cut, copy, paste (the system clipboard), select all |
| Search | find, next, previous and replace in the buffer; find, find as you type and replace across the project; the results |
| View | the file tree, the changed files, splits and panes, the bar itself |
| Go | a buffer, a line, the next and previous buffer, change and changed file |
| Tools | the command bar, Elixir, the open buffers, the registers, `init.exs` |
| Help | every command and its keys; which editor this is |

Beside each item is how to do the same without the menu: the key bound to
its command (`Ctrl-w v`), the grammar's own keys (`u`, `"+y`) or its `:`
command (`:w`). A key you bind in `init.exs` is printed in their place. An
item ending in `…` asks for something first: most open the command line
with the start of the command typed (`:e `, `:%s/`, `:grep `) for you to
finish.

A menu does not change the mode on its way open. Over a selection, Cut and
Copy take the selection and Replace… starts with its range; with nothing
selected they take the line. Paste while inserting goes in at the cursor
and the insert carries on. Items that cannot do anything now (Close Pane
with one pane, Next Change outside the differ) are greyed, and the tree,
the changed files and the bar are ticked while they are showing.

Keys typed while a menu is open go to the menu, never to the text under
it. A click away from an open menu closes it and is then an ordinary
click. A menu taller than the window scrolls, with the keys or the wheel.

View → Menu Bar (or `:menubar`) hides the bar and gives its room to the
text; `F10` or `:menubar` brings it back.

### Editing

The grammar is stock Vim: an optional register, an optional count, an
operator, and a motion or text object. Everything in this table composes.

| | |
|---|---|
| Modes | normal, insert, visual (`v`), visual line (`V`), command line |
| Motions | `h j k l`, `w b e W B E`, `0 ^ $ g_ \|`, `gg G`, `f F t T ; ,`, `{ }`, `%`, `H M L`, `+ - _`, `gj gk`, `n N * #`, `/ ?` |
| Operators | `d c y`, `> <`, `gu gU g~`, and their doubled forms (`dd`, `yy`, `>>`, …) |
| Text objects | `iw aw iW aW`, `i" a"` (and `'`, `` ` ``), `i( a(` (and `[ { <`, `b B`), `ip ap` |
| Other edits | `x X s S D C Y`, `p P`, `r`, `~`, `J`, `u`, `Ctrl-r`, `.` |
| In visual mode | operators act on the selection; `o` goes to its other end, `gv` selects it again, `D Y C S R X` take whole lines, `p` replaces it |
| Insert | `i a I A o O`; in insert mode `Ctrl-w`, `Ctrl-u`, `Ctrl-r {register}`, arrows |
| Registers | unnamed, named (`"a`; `"A` appends to it), the black hole (`"_`), and the system clipboard (`"+`) |
| Scrolling | `Ctrl-d Ctrl-u Ctrl-f Ctrl-b Ctrl-e Ctrl-y`, `zt zz zb` |
| Command line | `:w :wa :q :qa :wq :x :q! :e :e! :enew :f :cd :pwd`, `:s` and `:%s` with ranges, `:N`, `:noh`, `:set`, `:reg` |

One insert, from entering insert mode to `Esc`, is one undo step, and so is
any other command. `.` repeats the last change, including the text typed.

Searches are regular expressions in Elixir's (PCRE) syntax. A pattern with no
capital letter ignores case.

The command line is edited with the arrows, `Home`/`End` (or `Ctrl-b`,
`Ctrl-e`), `Ctrl-u`, `Ctrl-w` and `Ctrl-r {register}`; `Up` and `Down` go
through what was run before, and `Tab` completes a command name or, after a
command that takes one, a file name. `Ctrl-Shift-V` and `Shift-Insert` paste
the system clipboard while typing, on the command line and in the command
bar.

A file name is the rest of the line, spaces and all (`:e my notes.txt`);
`:e my\ notes.txt` works too.

`:set` changes an option for every buffer, open now or opened later:
`tabstop` (`ts`), `shiftwidth` (`sw`), `expandtab` (`et`), `autoindent`
(`ai`), `scrolloff` (`so`) and `clipboard=unnamedplus`. `:set` alone lists
them and `:set sw?` asks for one.

### Panes and buffers

| | |
|---|---|
| `:sp` `:vs` (or `Ctrl-w s`, `Ctrl-w v`) | split, optionally naming a file |
| `Ctrl-w h/j/k/l` | focus by direction |
| `Ctrl-w w`, `Ctrl-w p` | next pane, last pane |
| `Ctrl-w c`, `:q`, `:only` | close a pane, close or quit, close the others |
| `:ls`, `:b N`, `:b name`, `:bn`, `:bp`, `:bd` | buffers |
| a mouse click | focuses a pane and puts the cursor there; the wheel scrolls the pane under the pointer |

A new pane opens to the right of the one split, or below it. `:vs name` for
a file that cannot be opened changes nothing. The same buffer in two panes
has two cursors. An edit in one pane carries the other pane's cursor along
with the text it is on.

A click ends a selection, closes the command line or the command bar, and
drops a command that was half typed. While inserting, typing carries on at
the place clicked.

### File tree

`:tree` opens the tree in a dock on the left and `:reveal` opens it on the
current file. It is an ordinary buffer in an ordinary pane, so `Ctrl-w h`
reaches it and `j`, `k`, `gg`, `G`, `/` and counts move in it.

| | |
|---|---|
| `Enter`, `o` | open the file in the pane you came from; open or close a directory |
| `l`, `h` | expand, collapse (or go to the parent) |
| `H` | show or hide dotfiles |
| `R` | refresh now (it also follows the disk on its own) |
| `q` | close the tree |

### Find and replace across the project

`:grep pattern` lists every matching line, grouped by file, in a pane below.
`Enter` jumps to a match; `]q` and `[q` (or `:cn`, `:cp`) walk the results
from anywhere.

`:replace pattern replacement` lists every matching line as it is and as it
would become. Nothing is written yet. `dd` dismisses a line, or a whole file
when the cursor is on its heading; `U` restores them. `A` (or `:apply`)
applies the rest. A file that is open changes through its buffer, as one undo
step; the others are rewritten on disk. A line that no longer reads as it did
in the preview is skipped and reported.

Flags go before the pattern: `-F` literal text, `-i` ignore case, `-s` match
case, `-w` whole words, `-g GLOB` only matching files. A glob with no slash
is about the file's name in any directory (`-g *.ex`); with a slash it is a
path from the project directory (`-g lib/*.ex`).

For `:grep` the rest of the line is the pattern, spaces and quotes included.
`:replace` takes two words; quote one to include spaces, or write
`:replace /pattern/replacement/`. With a pattern and no replacement the
matches are taken out.

`R` in the list runs the search again. A search that is still running stops
when its list is closed or replaced.

Unsaved buffers are searched as they are, not as they are on disk. In a Git
repository the files searched are the ones Git knows or does not ignore.

### Differ

`:diff` compares the working tree with where the current branch left the
default branch, which is what a pull request would show, plus anything not
committed. `:diff REF` compares with any commit. The changed files appear as
a tree in the dock, marked `A`, `M`, `D` or `R`.

`Enter` on a file shows the base version on the left, read-only, and the
working copy on the right, editable. Added, removed and changed lines are
coloured, blank filler rows keep unchanged lines level, and the two panes
scroll together. The comparison is with the buffer, so it follows edits as
you type.

| | |
|---|---|
| `]c`, `[c` | next and previous change in the file |
| `]f`, `[f` | next and previous changed file |
| `:diffoff` | leave the differ |

### Command bar

`Alt-x` lists every command. Type a few letters (`psv` finds
`pane.split_vertical`), move with the arrows or `Ctrl-n`/`Ctrl-p`, run with
`Enter`. A command that needs an argument asks for it. The same bar picks a
file (`:files`), an open buffer (`:pick`) or a line found as you type
(`:livegrep`).

`:eval expr`, or `Alt-:`, evaluates Elixir with the editor API in scope:

```
:eval text() |> String.split() |> length()
:eval keys("ggVGy")
```

A short result goes to the echo area and a long one to the `[Eval]` buffer.
Variables carry over from one evaluation to the next.

## Extending it

At startup the editor evaluates `~/.config/vim_scenic/init.exs` (`:config`
opens it) with `VimScenic.API` imported. See
[examples/init.exs](examples/init.exs).

```elixir
map(:normal, "<Space>e", "tree.toggle")
map(:normal, "<Space>f", "picker.files")
map(:insert, "jk", {:keys, "<Esc>"})

define_command("date.insert", "Insert today's date", fn _args ->
  keys("i" <> Date.to_string(Date.utc_today()) <> "<Esc>")
end, ex: ["date"])

add_menu_item("Tools", "Insert Date", "date.insert")
map(:normal, "<C-z>", "edit.undo")
```

A command defined this way is in the same registry as the built-in ones: the
command bar finds it, a key can be bound to it, a menu can hold it, and its
`ex:` names work after `:`. `add_menu_item/3` adds to a menu, or makes a new
one when the title is new. The leader map ships empty; the bindings above
are suggestions.

The usual editing commands have names too, so they can be bound from any
mode without spelling out Vim keys: `edit.undo`, `edit.redo`, `edit.cut`,
`edit.copy`, `edit.paste`, `edit.select_all`, `find.open`, `find.next`,
`find.previous` and `go.line`. Each means what it says whatever its usual
keys have been mapped to. `menu.open` and `menu.toggle` are the bar's own;
`F10` and the `Alt` letters are ordinary bindings to the first, so
`unmap(:insert, "<M-f>")` gives one back.

A mistake in `init.exs` is reported, with the file named, and the editor
starts anyway. `init.exs`, a file you `:source`, a buffer you `:evalbuffer`
(or the lines of it you give as a range or select) and an expression you
type are the only things ever evaluated. Opening a project never runs code from
it. Evaluation runs with
your privileges; it is not a sandbox.

## How it is built

```
            keys, clicks, scroll
                    │
              ┌─────▼─────┐
              │ RootScene │  the only input listener; forwards, decides nothing
              └─────┬─────┘
                    │ in arrival order
┌───────────────────▼───────────────────────────────────────────┐
│ Workspace (one process)                                        │
│ layout · focus · pane→document · Vim state · registers ·       │
│ keymap · command registry · menu bar                           │
└──────┬──────────────────────────────────────────────┬─────────┘
       │ commands, tagged with the pane                │ publishes (retained)
┌──────▼───────┐ ┌──────────────┐              ┌───────▼────────┐
│ Document     │ │ Document     │  one per     │ layout         │
│ text · undo  │ │ ...          │  open        │ input          │
│ a cursor per │ │              │  document    │ picker         │
│ pane         │ │              │              │ menu           │
└──────┬───────┘ └──────┬───────┘              └───────┬────────┘
       │ publishes one frame per pane (retained)       │
┌──────▼──────────────────▼──────────────────────────────▼──────┐
│ PaneView × panes · CmdlineView · PickerView · MenuView         │
│ draw what the sources hold; hold nothing else                  │
└────────────────────────────────────────────────────────────────┘
```

- **`VimScenic.Core` is pure.** Text storage, edits, motions, text objects,
  the buffer reducer, the Vim interpreter, layout, the menu bar, frames,
  fuzzy matching and diff alignment are functions with no process, file, clock or Scenic behind
  them. Its Boundary is strict, so a reference to any other application fails
  the build. The whole grammar runs in tests in milliseconds.
- **One process owns the session.** Focus, mode, layout and which document a
  pane shows change together, in `VimScenic.Runtime.Workspace`. Input reaches
  it from one sender in one order, so a click on pane B followed at once by a
  key cannot type into pane A.
- **One process per open document.** `VimScenic.Runtime.Document` owns the
  text, the undo history and the cursor of every pane attached to it, so an
  edit and the cursors it moves change together. The workspace calls
  documents; documents never call back, they send messages.
- **Panes get frames, not documents.** After a change a document builds, for
  each pane showing it, a frame: the rows on screen with their colours,
  cursor and selection (`VimScenic.Core.Frame`). A frame's size depends on the
  pane, never on the file, which is why typing in a 100 MiB file costs what
  it costs in a small one.
- **State on screen is retained Scenic.PubSub.** The workspace publishes four
  small sources (layout, input, picker, menu) and each document publishes its
  panes' frames on a slot from a fixed pool (`VimScenic.Runtime.Sources`).
  Sources are atoms minted at compile time; nothing turns a path or a counter
  into an atom. A source has one writer at a time, enforced by Scenic.
- **Components hold nothing.** A `PaneView` is told which pane it is and reads
  the rest from the sources. Kill one and it comes back drawing what it drew
  before. A component that falls behind skips to the newest published state
  instead of drawing every one.
- **Lists are buffers.** The tree, search results and changed files are
  read-only buffers whose rows come from a `VimScenic.Core.Provider`, shown in
  ordinary panes. Motions and search work in them with no extra code; each
  adds a small keymap of its own.
- **Everything else a key can do is a named command**, and keymaps are data
  (`VimScenic.Core.Keymap`).
- **The menu bar is data and a pure function.** `VimScenic.Core.Menu` holds
  the menus, lays them out in cells, and says what a key, a click or the
  pointer does to them; choosing an item hands it back, and the workspace
  runs it, which is always a command already in the registry or the start
  of a `:` line. The bar sits above the grid of cells the panes are on, so
  showing it moves no pane's coordinates: the root scene turns every
  pointer position into a point on that grid, with a negative row for the
  bar. `MenuView` draws what is published, already laid out. The pointer
  is passed on only while it is on the bar or a menu is open.
- **A crash is contained.** Documents are supervised apart from the
  workspace. If the workspace dies, its replacement takes the documents
  over, unsaved changes and undo history included, at the window size and
  in the directory the last one had, and says how many buffers it kept. If
  a document dies, its panes get an empty buffer and the editor names the
  file that was lost; nothing is reopened as if it were clean. If a pane's
  component dies it comes back from the retained sources. Background jobs
  (a search, a list of changes, colouring) belong to their document and
  stop with it. Four crashes within five seconds stop the editor
  (`config :vim_scenic, max_restarts: n` changes that).

### What is on screen, by meaning

`VimScenic.Semantic` describes the window as nodes with a role, a name, state
and actions, for tests, tools and an accessibility bridge. The panes, the
command line, the command bar, the menu bar and the open menu are nodes:

```elixir
VimScenic.Semantic.nodes()
#=> [%{id: {:editor, 1}, role: :text_editor, label: "lib/app.ex", focused: true,
#      editable: true, cursor: {42, 18}, selection: nil, lines: 310,
#      visible: {30, 68}, actions: [:focus, :set_cursor, :scroll_to, :insert], ...}]

VimScenic.Semantic.get_text({:editor, 1}, range: {100, 150})
VimScenic.Semantic.perform({:editor, 1}, {:set_cursor, {10, 3}})
VimScenic.Semantic.perform(:menu_bar, {:choose, "View", "Split Right"})
```

The menu bar's node gives each title's rectangle in the window, and the
open menu's node each item's, with its keys and whether it can be chosen.

Text is read by range from the document, so a query costs the lines asked
for, and it does not move the user's cursor. Actions go through the same
commands as keys. Each pane also attaches the same facts, and the text of
each row it draws, to the Scenic graph as semantic metadata.

### Design decisions

| Decision | Taken |
|---|---|
| The buffer core | Its own. Cursors belong to panes, undo is grouped per command. |
| Tree and results as buffers, or widgets | Buffers, backed by providers. |
| Keeping components across layouts | The root names each pane component after its pane, which is enough for Scenic to keep it. No graph differ is needed. |
| A text field widget for panes | Not used. A text field takes the whole document; panes here take frames. `PaneView` has no dependency on the editor and could live in a widget library. |
| One owner or many | A workspace and one process per document. |
| Text storage | Lines in chunks of a few hundred with cached lengths. Measured below. |
| Leader bindings | None ship. |

## Testing

```sh
scripts/test                                          # unit and runtime tests, no window
scripts/xvfb up                                       # a private display for the rest
VIM_SCENIC_DISPLAY=:79 scripts/test --include window  # the tests that need a real window
VIM_SCENIC_DISPLAY=:79 scripts/spex                   # the spex: every feature, through a real window
VIM_SCENIC_DISPLAY=:79 scripts/spex test/spex/08_*    # some of them
VIM_SCENIC_DISPLAY=:79 scripts/coverage               # all of the above, as one coverage report
mix precommit                                         # no warnings, no boundary violations, format, tests
```

There are 971 unit, adapter and runtime tests (979 with the window tests)
and 465 spex scenarios in 39 files. Together they reach 98% of the editor's
lines; what is left is mostly `rescue` clauses and fallbacks for things
that should not happen. The headless tests take about fifteen seconds and
the spex under three minutes.

Four layers:

- **Pure tests** of the core (`test/core`). The Vim grammar is a table: a
  text with the cursor marked, keys, the text expected
  (`test/support/test_helpers/grammar.ex`). Text and layout also have
  property tests against a reference model.
- **Adapter tests** (`test/adapters`) run the clipboard, files, Git, the
  highlighter and the finder against the real thing in a temporary
  directory. The clipboard's "system" tool there is a script, so the
  desktop's clipboard is never touched.
- **Runtime tests** (`test/runtime`) drive the real workspace and documents
  without a window, through `VimScenic.API`.
- **Spex** (`test/spex`): the editor as a user meets it. Keys, clicks and
  the wheel go into a real window through the driver, and results are read
  back from what Scenic was given to draw, or from the screen itself. They
  compile into a Boundary that can reach only `VimScenic.API`,
  `VimScenic.Semantic` and the test helpers, so a scenario cannot pass by
  calling internals; `mix precommit` fails on a spex that tries. Each
  scenario starts a fresh editor in a throwaway project. Checks wait for
  what they expect to appear; the one fixed pause is 20 ms after each batch
  of keys.

What the spex cover, by file:

| | |
|---|---|
| `01`–`03` | launch and the first frame; insert mode; every printable key, shifted and not, and keys from other layouts |
| `04` | the grammar table again, typed into the window: a row that passes in the unit tests and fails here is a fault in between |
| `05`–`10` | visual mode, registers and the clipboard, undo/redo/repeat, searching, `:s`, the command line and the keys this version does not have |
| `11`–`14` | files (new, missing, CRLF, no final newline, not UTF-8, unwritable), unsaved changes and quitting (through a real close request from the window manager), changes on disk, buffers |
| `15`–`19` | panes, scrolling, the mouse, which pane or line owns the keyboard, resizing the window |
| `20`–`23` | the tree, project find, project replace, the differ |
| `24`–`27` | the command bar and pickers, `:eval` and `init.exs`, `:help` and what this README promises, `:set` |
| `28`–`30` | pixels: syntax colours, the caret's three shapes, selections, matches, diff tints, text clipped at its pane, tabs, long lines, other scripts |
| `31` | recovery: a pane's component, a document and the workspace each killed, with unsaved work on screen |
| `32` | the semantic layer against the screen |
| `33` | model conformance: random commands typed into the window and applied to an independent model of the editing rules (`test/support/test_helpers/model.ex`), compared after every few keys; then undo and redo as inverses |
| `34` | invariants under random commands drawn from most of the grammar: the cursor is in the text, the rows are the document's lines, the caret is on the cursor, nothing logged an error |
| `35` | budgets: typing, scrolling, jumping and searching in 1 and 10 MiB files, with the measured figures printed |
| `36`–`37` | very long, very wide and empty files, names with spaces, deep and crowded directories; and one whole sitting from tree to quit |
| `38` | the menu bar: real clicks and pointer movement on the titles and items, `F10` and `Alt`, what each menu does, windows too small for a menu, and the bar's component and the workspace each killed with a menu open |
| `39` | the menu bar's pixels: the bar, the open menu over the text, the selected row, greyed items, ticks, and nothing left behind when a menu closes or the bar is hidden |

The random spex print their seed. `SPEX_SEED=12345 scripts/spex
test/spex/33_*` replays a run exactly.

The helpers the spex are written with are in `test/support/test_helpers`:
`Window` (type, click, point, scroll, resize, choose from a menu, and read
panes, rows, the caret, the status line, the command line, messages and the
menus), `Screen` (the window's pixels,
fetched from the X server), `Project` (throwaway directories and Git
repositories), `Model` and `Grammar`. `scripts/probe DIR "keys" ...` types
keys into a real window and prints what it shows after each step, which is
the quick way to see what the editor does before writing a scenario.

`scripts/make_readme_gif` records the gif at the top of this page again. It
plays `scripts/demo_tour.exs` through the real window, the menus with a
real pointer, and films the display with ffmpeg. Each step of the tour
waits to see what it expects, so a recording that finishes is one in which
everything shown worked.

`test/gui/window_test.exs` checks the assumptions the design rests on
against a real window: a pane's component is the same process through 150
changes of layout, a killed component comes back showing the same rows,
clicks and keys are never duplicated or misrouted, and a burst of edits ends
on the last one.

Without `VIM_SCENIC_DISPLAY`, the window tests and spex open their window
on your desktop. `scripts/xvfb` needs Xvfb on `PATH` or in `$XVFB`. The
pixel spex need an X display and python-xlib, and skip themselves without
them.

## Measured

`MIX_ENV=test mix run scripts/bench.exs`, on an AMD Ryzen AI 9 HX 370, Elixir
1.20.2, OTP 28. Each figure is one key interpreted, applied to the document
and published as a frame to every pane showing it. Drawing is not included.

| File | Panes | Type a character, p50 / p95 | Delete a line, p50 / p95 | Open | Save |
|---|---:|---:|---:|---:|---:|
| 1 MiB | 1 | 39 / 53 µs | 38 / 47 µs | 6 ms | 8 ms |
| 1 MiB | 4 | 76 / 207 µs | 97 / 220 µs | | |
| 10 MiB | 1 | 47 / 81 µs | 50 / 73 µs | 45 ms | 32 ms |
| 10 MiB | 4 | 92 / 329 µs | 87 / 319 µs | | |
| 100 MiB | 1 | 125 / 256 µs | 137 / 167 µs | 526 ms | 336 ms |
| 100 MiB | 4 | 151 / 163 µs | 167 / 188 µs | | |

The aim was 8 ms at p95 from input to the document's receipt on a 1 MiB
file; the table above includes that step and the frames.

Through a real window (`test/gui/window_test.exs`), from a key entering the
driver to the typed text being in the graph of every pane that shows it, on
a 10 MiB file:

| Panes | p50 | p95 | max of 100 |
|---:|---:|---:|---:|
| 1 | 4.0 ms | 7.4 ms | 8.6 ms |
| 4 | 5.2 ms | 8.6 ms | 9.3 ms |

That is one run. Over eight runs p95 ranged from 5.8 to 8.2 ms with one pane
and from 6.3 to 9.1 ms with four, and no key took longer than 10.2 ms.

The plan's target for that case was 50 ms at p95 with four panes, measured
to presentation. These figures stop at the graph: the time the driver takes
to put it on the glass was not measured.

## Limits and differences from Vim

- **Not here yet:** macros, marks, the jumplist, visual block mode, replace
  mode, folds, wrapped lines, relative line numbers, key hints, LSP,
  completion, terminal panes, sessions, tabs. The keys for the first five
  (`q @ m ' \` Ctrl-v R`) say so instead of being read as something else.
- The menu bar has no submenus and no icons. An item shows its state only
  by being greyed or ticked. In a window narrower than the seven titles the
  last of them are out of the pointer's reach; `F10` and the arrows still
  get there. `Alt` with `f e s v g t h` belongs to the bar in normal, visual
  and insert mode.
- Edit → Paste in normal mode puts the text before the cursor, as `P` does,
  and leaves the cursor on its last character.
- Patterns are PCRE, not Vim's dialect, and smartcase is always on.
- Visual-mode operations are not repeated by `.`.
- There is no key timeout: a key that begins a binding waits for the next
  key, so do not bind a sequence that starts with a key you also use alone.
- Columns count graphemes. Double-width characters and emoji are drawn in
  one cell, so the cursor drifts on lines that contain them. The font (IBM
  Plex Mono) has no CJK or emoji glyphs.
- Lines do not wrap; a long line scrolls sideways. Columns on a line with
  tabs scroll slightly early.
- Project search is in Elixir. ripgrep is not used.
- A file that is not UTF-8 opens read-only.
- An edit that changes nothing (`dd` in an empty buffer, `r` with the letter
  already there) is not a change: the buffer is not marked modified. In Vim
  it is.
- `>` and `<` measure the indent in columns and write it back as spaces, or
  as tabs then spaces under `noexpandtab`.
- The tree lists a link to a directory with an `@` and does not follow it.
- A project-wide replace treats a matching line as one entry, whether it has
  one match or several.
- Syntax colouring covers Elixir, Erlang, JSON, C and JavaScript. A file of
  up to 20,000 lines is coloured as a whole; a longer one is coloured a line
  at a time, so a string or comment that runs over several lines is not
  recognised in it. Lines of 1,000 bytes or more are left plain.
- At most 32 panes at once, the tree's included: each publishes on one of a
  fixed pool of 32 sources. A split past that is refused.
- Recovery after a crash keeps documents alive in memory when the workspace
  restarts. There is no recovery file on disk: if the VM dies, unsaved
  changes are lost.
- The semantic layer is the editor's own. Nothing bridges it to a platform
  accessibility API yet, and no screen reader has been tried.

## Found in Scenic along the way

None of these was changed here; each has a workaround in this repository.

- **Text primitives drop leading spaces.** Indented code slid left.
  `VimScenic.GUI.Draw.string/6` measures the indent and offsets the text.
- **The semantic table keeps entries for primitives that are gone.**
  `Scenic.ViewPort.store_semantic_entries/3` inserts and never deletes, so
  rows and panes no longer drawn stay findable by id. The per-graph summary
  in the same table is replaced whole on every push and is correct; the test
  driver reads that.
- **A graph's semantic metadata is only recorded when its picture changes.**
  Metadata that says more than the picture does (a document's line count,
  the part of a command line scrolled out of sight) went stale whenever it
  changed alone. `VimScenic.GUI.Draw.stamp/2` adds a primitive that paints
  nothing and whose position is a fingerprint of the metadata.
- **A restarted component gets its original parameters**, and its parent is
  not told, so anything passed down as a parameter is stale afterwards and
  later updates go to the dead process. Components here take only an
  identity as a parameter and read their state from retained sources.
- **`Scenic.PubSub` drops a source's value when its writer dies.** A
  workspace that replaces one that crashed cannot read what the last one
  published, so what it must know (the window's size, the directory) is
  kept elsewhere, and it publishes every source afresh even when the value
  is nil, or a command bar that was open at the crash would stay drawn.
- **`Scenic.ViewPort.info/1` reports the configured size after a resize**,
  not the window's.

And one in Makeup: the JavaScript and Erlang lexers give a token of a single
character (a name like `x`, a number like `1`) as a bare codepoint, not as
text. `VimScenic.Adapters.Highlight` wraps token values before reading them;
without that, any line with such a token lost all its colours.

## License

MIT; see [LICENSE](LICENSE). The bundled font, IBM Plex Mono, is under the
SIL Open Font License, which is beside it in `assets/fonts/IBM_Plex_Mono`.
