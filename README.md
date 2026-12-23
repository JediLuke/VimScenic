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
- [Roadmap](#roadmap)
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

`:q` on the last pane quits, and so does File → Quit. `:help` opens a page
of every command, key and option with what each does, and `:help dd`,
`:help :w` or `:help 'tabstop'` opens it at that entry.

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
While a menu is open, the message line says what the selected item does.

View → Menu Bar (or `:Menubar`) hides the bar and gives its room to the
text; `F10` or `:Menubar` brings it back.

### Editing

The grammar is stock Vim: an optional register, an optional count, an
operator, and a motion or text object. Everything in this table composes.

| | |
|---|---|
| Modes | normal, insert, visual (`v`), visual line (`V`), command line |
| Motions | `h j k l`, `Space` and `Backspace` (which cross lines), `w b e W B E`, `0 ^ $ g_ \|`, `gg G`, `f F t T ; ,`, `{ }`, `%` (with a count: that percentage through the file), `H M L`, `+ - _`, `gj gk`, `n N * #`, `/ ?` |
| Operators | `d c y`, `> <`, `gu gU g~`, and their doubled forms (`dd`, `yy`, `>>`, …) |
| Text objects | `iw aw iW aW`, `i" a"` (and `'`, `` ` ``), `i( a(` (and `[ { <`, `b B`), `ip ap`; each takes a count (`d2aw`, `d2i(`) |
| Other edits | `x X s S D C Y`, `p P`, `r`, `~`, `J`, `u`, `Ctrl-r`, `.` |
| In visual mode | operators act on the selection (`u`, `U`, `~`, or `gu`, `gU`, `g~`, change its case); a text object extends it (`vawaw`, `vi(i(`); `o` goes to its other end, `gv` selects it again, `D Y C S R X` take whole lines, `p` and `P` replace it (`P` leaves the register as it was). A count before `v` selects as much text again as the last selection held. `:set selection=exclusive` leaves the character under the cursor out of it |
| Insert | `i a I A o O`; in insert mode `Ctrl-w`, `Ctrl-u`, `Ctrl-r {register}` (and `Ctrl-r Ctrl-o`, `Ctrl-r Ctrl-p`, `Ctrl-r =`), arrows |
| Registers | Vim's, by Vim's rules: unnamed; `"0` the last yank; `"1`–`"9` deletes of a line or more, moving down as more come (`"1pu.u.` walks back through them); `"-` smaller deletes; named (`"a`; `"A` adds to it); the black hole (`"_`); the clipboard (`"+`) and the selection (`"*`); `".` `":` `"%` `"/` to put from; `"=` puts what an Elixir expression comes to (`"=6*7<CR>p`). `:registers` lists them |
| Marks | `m{a-z}` for the buffer and `m{A-Z}` for the editor (a jump to one opens its file); `'x` to the mark's line and `` `x `` to the place, as motions too (`d'a`, ``y`a``); `g'` and `` g` ``, `]'` `['` `` ]` `` `` [` ``; the marks Vim keeps itself: `''` before the last jump, `'[` `']` the text last changed or yanked, `'<` `'>` the last selection, `'.` the last change, `'^` where Insert mode was left. They move with the text as Vim moves them, and undo puts back what a change took. `:marks`, `:mark`, `:k`, `:delmarks`; in ranges (`:'a,'bs/…/`) |
| Jumps and changes | `Ctrl-O` back and `Ctrl-I` (or `Tab`) forward through the places jumps were made from, with counts, from file to file; each window has its own list, and a split starts with its parent's. `g;` and `g,` through the places changes were made. `gi` to insert where Insert mode was last left. `:jumps`, `:clearjumps`, `:changes`; `'jumpoptions'` with `stack` for a list that works as a browser's history does |
| Macros | `q{register}` records the keys that are typed and `q` ends it; `@{register}` plays them back, `@@` again, a count as many times; a capital adds to a register. A playback stops at a command that fails, runs itself if recorded to, and is one undo step. `@:` the last command line again, `@=` the keys an Elixir expression comes to, `:@{register}` a register's lines as commands. The status line says `recording @a` |
| Visual block | `Ctrl-v` selects a rectangle of screen columns; `$` takes every line to its end; `o` and `O` go to the other corners. `d` `y` `c` `r` `~` `u` `U` `<` `>` `J` work on the block, `I` and `A` type the same text into every line of it, `D` and `C` go to the end of each line. A block that is yanked is put as a block (`p`, `P`; `zp`, `zP` and `zy` without trailing spaces), and over a block one line of text goes into every line. `gv` selects it again; a count before `v` selects as much as the last operation did |
| Select mode | `gh` (`gH` for lines, `g Ctrl-h` for a block) selects as `v` does, and then what is typed takes the place of the selection: the cursor keys make it, a character replaces it, `Backspace` deletes it. `Ctrl-g` goes to Visual mode and back, `Ctrl-o` gives one Visual command, `Ctrl-r {register}` says where the deleted text goes. With `:set selectmode=cmd` it is `v` that begins it, and with `:set keymodel=startsel,stopsel` a shifted cursor key begins a selection and an unshifted one ends it |
| Repeating | `.` repeats the last change. After an operation on a selection it types the keys of the selection and the operation again where the cursor is (Neovim's way): `viwd` and then `.` deletes the word there, whatever its size. A count before `.` goes before those keys, and stays |
| Scrolling | `Ctrl-d Ctrl-u Ctrl-f Ctrl-b Ctrl-e Ctrl-y`, `zt zz zb` |
| Command line | `:w :wa :q :qa :wq :x :q! :e :e! :enew :sav :f :cd :pwd`, `:s` and `:%s` with ranges, `:N`, `:noh`, `:set`, `:reg`, `:marks`, `:mark`, `:delmarks`, `:jumps`, `:clearjumps`, `:changes`, `:@` |

One insert, from entering insert mode to `Esc`, is one undo step, and so is
any other command. `.` repeats the last change, including the text typed.

Patterns are Vim's. `/`, `?`, `*`, `#` and `:s` take what Neovim takes:
`\(…\)` and `\|`, `\<word\>`, `\v` for the short forms, `\zs` and `\ze`,
`\{-}` for as few as possible, `\n` for a line break (`:%s/,\n/, /` joins
lines), `\%V` for the selection, and the rest of `:help pattern`. What is
not a pattern is refused with Neovim's message. Each of them is compared
with Neovim itself, see [Testing](#testing). Case counts, as it does in
Neovim, until `:set ignorecase` (with `smartcase`, a pattern with no
capital letter then ignores case; `\c` and `\C` in a pattern say so
there). `/` and `?` take a count.

Defaults follow Neovim where VimScenic has the option: `Y` yanks to the end
of the line, and `G`, `gg`, `dd`, `>>` and their kin leave the cursor in its
column (`:set startofline` sends it to the first non-blank instead).

A command of Vim's answers to every abbreviation Vim gives it: `:w`, `:wr`
and `:write` are one command, `:s` is `:substitute` and `:sus` is not. One
that VimScenic does not have yet says so (`E319`) and is never taken for
another. The editor's own commands begin with a capital letter, which is
Vim's rule for a command that is not built in: `:Tree`, `:Files`,
`:Changes`. They can be cut short too, as far as no other command begins
the same way (`:Tr`); `:Commands` lists them all.

`:w name` writes a copy and the buffer stays what it was; `:sav name` writes
there and carries on as that file. Neither writes over a file that exists
unless given a `!`. `:s` takes the flags `g`, `i`, `I`, `n` (count the
matches, change nothing) and `e`.

The command line is edited with the arrows, `Home`/`End` (or `Ctrl-b`,
`Ctrl-e`), `Ctrl-u`, `Ctrl-w` and `Ctrl-r {register}` (`Ctrl-r Ctrl-w` puts
the word under the cursor there, `Ctrl-r Ctrl-a` the WORD, `Ctrl-r Ctrl-f`
the file name and `Ctrl-r Ctrl-l` the line); `Up` and `Down` go
through what was run before, and `Tab` completes a command name or, after a
command that takes one, a file name. `Ctrl-Shift-V` and `Shift-Insert` paste
the system clipboard while typing, on the command line and in the command
bar.

A file name is the rest of the line, spaces and all (`:e my notes.txt`);
`:e my\ notes.txt` works too.

Options are Vim's, with Vim's scopes and Neovim's defaults: a tab is eight
columns, `>>` shifts by eight, and `Tab` types a tab character, until you
say otherwise. `:set sw=2 et` changes an option here, in this buffer or
window, and for buffers and windows opened later; buffers that are already
open keep what they have. `:setlocal` changes it here only and `:setglobal`
only for those to come. `:set` alone lists the options that are not at
their defaults, and `:set sw?` asks for one.

The options that do something so far are `tabstop` (`ts`), `shiftwidth`
(`sw`), `expandtab` (`et`), `autoindent` (`ai`), `startofline` (`sol`),
`ignorecase` (`ic`), `smartcase` (`scs`), `scrolloff` (`so`),
`selection` (`sel`: whether a selection takes the character under the
cursor), `selectmode` (`slm`), `keymodel` (`km`) and
`clipboard=unnamedplus`. Every other option of Vim's is known by name: it
can be set and is given back, so a configuration that sets it goes on
working, and it takes effect when its part of the editor is built. A name
that is no option of Vim's is refused (`E518`).

### Panes and buffers

| | |
|---|---|
| `:sp` `:vs` (or `Ctrl-w s`, `Ctrl-w v`) | split, optionally naming a file |
| `:new` `:vnew` | split, with an empty buffer in the new pane (or the file named) |
| `Ctrl-w h/j/k/l` | focus by direction |
| `Ctrl-w w`, `Ctrl-w p` | next pane, last pane |
| `Ctrl-w c`, `:q`, `:only` | close a pane, close or quit, close the others |
| `:ls`, `:b N`, `:b name`, `:bn`, `:bp`, `:bd`, `:bd N`, `:bd name` | buffers |
| a mouse click | focuses a pane and puts the cursor there; the wheel scrolls the pane under the pointer |

A new pane opens to the right of the one split, or below it. `:vs name` for
a file that cannot be opened changes nothing. The same buffer in two panes
has two cursors. An edit in one pane carries the other pane's cursor along
with the text it is on.

A click ends a selection, closes the command line or the command bar, and
drops a command that was half typed. While inserting, typing carries on at
the place clicked.

### File tree

`:Tree` opens the tree in a dock on the left and `:Reveal` opens it on the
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
from anywhere. The patterns here are regular expressions as Elixir takes
them (PCRE), not Vim's: this search is the editor's own.

`:Replace pattern replacement` lists every matching line as it is and as it
would become. Nothing is written yet. `dd` dismisses a line, or a whole file
when the cursor is on its heading; `U` restores them. `A` (or `:Apply`)
applies the rest. A file that is open changes through its buffer, as one undo
step; the others are rewritten on disk. A line that no longer reads as it did
in the preview is skipped and reported.

Flags go before the pattern: `-F` literal text, `-i` ignore case, `-s` match
case, `-w` whole words, `-g GLOB` only matching files. A glob with no slash
is about the file's name in any directory (`-g *.ex`); with a slash it is a
path from the project directory (`-g lib/*.ex`).

For `:grep` the rest of the line is the pattern, spaces and quotes included.
`:Replace` takes two words; quote one to include spaces, or write
`:Replace /pattern/replacement/`. With a pattern and no replacement the
matches are taken out.

`R` in the list runs the search again. A search that is still running stops
when its list is closed or replaced.

Unsaved buffers are searched as they are, not as they are on disk. In a Git
repository the files searched are the ones Git knows or does not ignore.

### Differ

`:Changes` compares the working tree with where the current branch left the
default branch, which is what a pull request would show, plus anything not
committed. `:Changes REF` compares with any commit. The changed files appear as
a tree in the dock, marked `A`, `M`, `D` or `R`.

`Enter` on a file shows the base version on the left, read-only, and the
working copy on the right, editable. Added, removed and changed lines are
coloured, blank filler rows keep unchanged lines level, and the two panes
scroll together. The comparison is with the buffer, so it follows edits as
you type.

| | |
|---|---|
| `]c`, `[c` | next and previous change in the file |
| `]F`, `[F` | next and previous changed file |
| `:diffoff` | leave the differ |

### Command bar

`Alt-x` lists every command. Type a few letters (`psv` finds
`pane.split_vertical`), move with the arrows or `Ctrl-n`/`Ctrl-p`, run with
`Enter`. A command that needs an argument asks for it. The same bar picks a
file (`:Files`), an open buffer (`:Pick`) or a line found as you type
(`:LiveGrep`).

`:eval expr`, or `Alt-:`, evaluates Elixir with the editor API in scope:

```
:eval text() |> String.split() |> length()
:eval keys("ggVGy")
```

A short result goes to the echo area and a long one to the `[Eval]` buffer.
Variables carry over from one evaluation to the next.

## Extending it

At startup the editor evaluates `~/.config/vim_scenic/init.exs` (`:Config`
opens it) with `VimScenic.API` imported. See
[examples/init.exs](examples/init.exs).

```elixir
set_option("shiftwidth", 2)
set_option("expandtab", true)

map(:normal, "<Space>e", "tree.toggle")
map(:normal, "<Space>f", "picker.files")
map(:insert, "jk", {:keys, "<Esc>"})

define_command("date.insert", "Insert today's date", fn _args ->
  keys("i" <> Date.to_string(Date.utc_today()) <> "<Esc>")
end, ex: ["Date"])

add_menu_item("Tools", "Insert Date", "date.insert")
map(:normal, "<C-z>", "edit.undo")
```

A command defined this way is in the same registry as the built-in ones: the
command bar finds it, a key can be bound to it, a menu can hold it, and its
`ex:` names work after `:`. `add_menu_item/3` adds to a menu, or makes a new
one when the title is new. The leader map ships empty; the bindings above
are suggestions.

`map/4` makes a mapping as Vim's `:noremap` does (`remap: true` for `:map`),
in `:normal`, `:visual`, `:operator`, `:insert`, `:cmdline` or `:lang`, or
in a list of them, and keys are read through mappings as Vim reads them.
The longest mapping the keys spell is taken, so keys that begin one wait
for the rest: with `jk` mapped as above, a `j` typed in Insert mode
appears once `'timeoutlen'` (a second) has passed with no `k`
(`:set timeoutlen=300`; `:set notimeout` waits for ever). No mapping
applies where a command takes the next key itself (`fj`, `"j`), a count
and a register typed before a mapped key go to what it stands for, and
after an operator only `:operator` mappings apply. `nowait: true` and
`buffer: true` are Vim's `<nowait>` and `<buffer>`, and `<Leader>` is
`g:mapleader`. Mappings that stand for one another are stopped with E223
after `'maxmapdepth'` rounds, and Ctrl-C stops one that would never end.
Ctrl-I and Tab (and Ctrl-M and Enter, Ctrl-[ and Escape) can be mapped
apart; an Alt chord nothing is mapped to is Escape and then the key, as in
Neovim. `'langmap'` lets Normal mode be used from a keyboard that types
another script. For scripts there are `feedkeys/2`, `inputsave/0`,
`inputrestore/0` and `mappings/1`.

A script has Vim's handles and scopes to work with:

```elixir
buffers()                       # every buffer, by a number that is never given twice
panes()                         # every window, with its winid (1000 up) and its winnr
map(:normal, "K", "my.lookup", buffer: true)   # a binding that is this buffer's alone

set_var(:g, "my_plugin", %{on: true})          # g: b: w: t: hold any term
get_var(:b, "changedtick")                     # how many times this buffer has changed
get_var(:v, "count1")                          # v: by Vim's names
watch_var(:g, "my_*", fn change -> … end)      # told when a variable changes

{:ok, tick} = listen()          # then {:buffer_changes, buffer, changes} after every edit

{:ok, word} = regex("\\<\\k\\+\\>")               # a pattern in Vim's syntax, as vim.regex() makes
regex_match(word, "  über x")                  # {2, 7}: where it matches, in bytes
regex_match_line("^\\s*def", 3)                 # the same in line 3 of the buffer
```

What belongs to a buffer (its options, its variables, its key bindings)
goes when the buffer does, and what belongs to a window goes with the
window. A change record says which bytes went and what came, in the numbers
Neovim gives `on_bytes`; applied in order to a copy of the text, the records
keep the copy the same as the buffer.

### Events

`autocmd/3` has a function called when one of Vim's events happens:

```elixir
# before a file is written: what the handler changes is what is written
autocmd("BufWritePre", [], fn _ -> ex("%s/  *$//e") end)

# for one buffer only, and only once
autocmd("InsertEnter", [buffer: true, once: true], fn event -> message(event.file) end)

# a handler decides, through the value Vim uses
autocmd("InsertCharPre", [], fn _ ->
  if get_var(:v, "char") == "\t", do: set_var(:v, "char", "  ")
end)
```

The function is given what the event is about: `%{event:, buf:, file:,
match:, win:, data:}`, where `data` is what Vim puts in `v:event`. Handlers
of an event run in the order they were added, and the editor waits for
each: no key is read until the last has returned (`Ctrl-C` stops one that
does not). The rules are Vim's:

- What a handler does announces nothing, unless it was added with
  `nested: true`; nested, events go ten deep (`E218`).
- A handler of a `…Pre` event that raises calls off what was about to
  happen: the file is not written.
- Some handlers may not do some things: one of `InsertCharPre` or
  `TextYankPost` may not change the text, and the call that tries returns
  `E565`.
- `CursorMoved`, `TextChanged` and their kind come when the editor has
  finished with a key, once for keys that arrive together.

`:help events` lists the events that fire, each with what it tells of.
Their order was checked against Neovim itself, event by event, for opening,
editing, writing, splitting and closing. The names are all of Neovim's, so
a handler for an event that does not fire yet is accepted and waits.
`:autocmd`, patterns and groups are still to come.

The usual editing commands have names too, so they can be bound from any
mode without spelling out Vim keys: `edit.undo`, `edit.redo`, `edit.cut`,
`edit.copy`, `edit.paste`, `edit.select_all`, `find.open`, `find.next`,
`find.previous` and `go.line`. Each means what it says whatever its usual
keys have been mapped to. `menu.open` and `menu.toggle` are the bar's own;
`F10` and the `Alt` letters are ordinary bindings to the first, so
`unmap(:insert, "<M-f>")` gives one back.

A mistake in `init.exs` is reported, with the file named, and the editor
starts anyway. `init.exs`, a file you `:source`, a buffer you `:EvalBuffer`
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
mix test.oracle                                       # only the comparisons with the real Neovim
```

There are 2,603 unit, adapter, runtime and oracle tests (2,611 with the
window tests) and 531 spex scenarios in 45 files. Together they reach 96%
of the editor's lines; what is left is mostly `rescue` clauses and
fallbacks for things that should not happen. The headless tests take about
a minute and the spex about three minutes.

Five layers:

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
- **Oracle tests** (`test/oracle`) ask the real Neovim. The same keys are
  typed into a fresh Neovim (the release named in
  `docs/parity/NVIM_VERSION`) and into VimScenic, and what each ends up
  with is compared: the text, the cursor, the mode, the registers, the marks,
  the jump list and the change list; for
  events, what each announced and in what order; for patterns, where each
  finds them and what `:s` leaves; for mappings, which one stands for the
  keys and when the wait for a longer one ends; for the names of keys, how
  each is read and written. There are fixed cases and
  generated ones (`ORACLE_RUNS=10000 mix test.oracle` runs ten thousand of
  each kind; a case that ever differed is kept in `test/oracle/regressions`).
  They are left out, with a line saying so, when that Neovim is not on
  `PATH`.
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
| `40` | keys and mappings: keys that begin a mapping held back until the rest comes or the wait ends, a count before a mapping, mappings that stand for each other stopped, Tab and `Ctrl-i` told apart, an unmapped Alt chord, and `Ctrl-c` stopping a mapping that would never end |
| `41` | marks: `m` and the jumps, `''`, marks given to operators, marks that follow the text and come back with undo, a mark that names another file, `:marks` and `:delmarks` |
| `42` | jumps and changes: `Ctrl-O` and `Ctrl-I` along the jumps and from file to file, places that follow their lines, `:jumps` and `:clearjumps`, `g;` and `g,` with what they say at either end, `:changes`, and `gi` |
| `43` | macros: keys recorded and played back, `@@` and a count, a playback that stops where a command fails, one `u` for all of it, `Ctrl-c` on a register that runs itself, `recording @a` in the status line, `@:` and `:@` |
| `44` | visual block: the rectangle and `$`, `o` and `O`, `gv`; `d`, a block put as a block, `r`, `c`; `I`, `A` and `$A` typing into every line |
| `45` | Select mode: `gh` and the cursor keys, a character typed over the selection, `Backspace`, `gH`; `Ctrl-g` and `Ctrl-o`; `'selection'` set to exclusive, drawn and deleted |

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

## Roadmap

VimScenic is a proof of concept: a Vim clone on Scenic. The work ahead is
in two parts.

**First, base Neovim.** VimScenic itself is to be functionally equivalent
to Neovim as installed, with no plugins: Vim's look, feel and keys, with
Elixir where Neovim has Lua. That plan is a checklist of every key,
command, option, event and API function of Neovim 0.13, each with the step
that builds it: [docs/parity](docs/parity/README.md).

**Then, the plugins a working setup collects.** Neovim's plugins are Lua
and will not run here, so what they do is to be written in Elixir, as
plugins fetched from Git, in a repository of their own. The list below is
what that takes. It was drawn, plugin by plugin, from a Neovim
configuration in daily use, and each line says what the thing does for the
person at the keyboard. Some of it is base Neovim (a language-server
client, syntax trees, a terminal, folds, marks, sessions) and is built by
the first part; the rest sits on top. None of it is built yet; an item
leaves the list when it is. No keys are proposed: each becomes a named
command, in the menus and the command bar, to bind as you like.

### Pickers

The command bar picks a command, a file, a buffer or a line found as you
type. Still to come:

- **A preview beside the list.** The entry under the cursor is shown in a
  pane next to the results: the file itself, coloured, and for a search hit
  scrolled to the line and the match marked. The picker takes the whole
  window while it is open.
- **Resume.** Reopen the last picker as it was left: its query, its results
  and the entry it was on.
- **Send to the results list.** One key turns what a picker is showing into
  the results pane, to walk with `]q` and `[q`.
- **Mark several entries** and open them, or send them, together.
- **Open the choice in a split** as well as in the pane you came from.
- **A smart file list.** Open buffers, recent files and the project's files
  in one list, ordered by how recently and how often each was used.
- **Recent files,** remembered from one run to the next.
- **More to pick from:** the lines of this buffer, registers (to paste
  one), marks, key bindings, earlier commands and searches, help, messages,
  changed hunks, commits and branches, and symbols and diagnostics once
  there is a language server.
- **Switches while it is open:** hidden files, ignored files, follow links,
  and the `:grep` flags in find-as-you-type.

### File tree

- **File operations:** a new file or directory, rename, move, copy, and
  delete to the trash. An open buffer follows its file when it is renamed.
- **Git state:** modified, added, untracked and ignored files marked, and
  the directories that hold them.
- **Preview:** the file under the cursor in a floating pane, without
  opening it. An image is shown as the image.
- **A directory as text.** The listing as a buffer you edit: change a name
  to rename, delete a line to delete, write to apply. Columns for
  permissions, size and date.
- **A column view:** the parent, the directory and what is in the entry
  under the cursor, side by side.

### Git

The differ compares the working tree with a commit. Still to come:

- **Signs in the gutter** of any buffer for added, changed and removed
  lines, with next and previous change, a look at what the lines were, and
  resetting or staging one hunk.
- **Changed characters** marked inside a changed line of a diff, not only
  the line.
- **An inline diff,** old and new in one pane, as well as side by side.
- **Blame:** who last changed each line, when and in which commit, as a
  column beside the file or for the current line alone.
- **File history.** The commits that touched this file. Open the file as it
  was at one of them, read-only, in a split; or compare the working copy
  with it. The same for the current line or selection.
- **The project's log:** commits and their diffs, to browse.
- **Search the history** for text that was added or removed, or for words
  in commit messages.
- **A status view.** Staged, unstaged and untracked files; stage and
  unstage a file or a hunk; commit, with the message in a buffer; amend,
  stash, switch and create branches, fetch, pull, push and rebase.
- **Conflicts:** each conflict marked, with ours, theirs, both or neither
  to take, next and previous, and a two- or three-way view for a hard one.
- **A link to this line** on the Git host, copied or opened in a browser.
- **Worktrees:** list, create, switch.
- **Pull requests and issues:** list, check out, read the changed files,
  comment, review, merge.
- **Jujutsu** as well as Git: log, diff, conflicts.
- **Patch files** opened as the diffs of the files they change.

### Language servers and completion

- **A language server client.** A server per language (Expert for Elixir),
  started when a file of that language opens, restartable, with its
  progress shown while it works.
- **Diagnostics:** underlines, signs in the gutter, the message on request,
  next and previous (errors only, if asked), a list for the buffer or the
  project, and a switch to hide them.
- **Hover:** the documentation for what is under the cursor in a floating
  pane that scrolls, with its Markdown drawn. **Signature help** while
  arguments are typed.
- **Go to** definition, references, implementation and type; a picker with
  a preview when there are several.
- **Rename** a symbol, with the result shown as the new name is typed.
- **Code actions** and **code lenses**; organise imports.
- **Symbols:** an outline of the file in a side pane, a picker for the
  symbols of the file or the project, and a trail of where the cursor is
  (module, function).
- **Inlay hints:** inferred types and parameter names, in the line or at
  its end.
- **Format on save,** and format a selection, with a formatter per
  language (`mix format`) and a time limit.
- **Lint on save** with outside tools (Credo), reported as diagnostics.
- **Check the project** (`mix compile`, `:make`) and walk its errors in the
  results list.
- **Completion:** a list while typing, from the language server, the words
  of open buffers, the words of the project, file paths and snippets, with
  the documentation of the entry beside it. On the command line too.
- **Snippets:** expansions with fields to step through, read from VS Code
  snippet files, and a picker for them.
- **For Elixir:** nested calls into a pipe and back, expand a macro, go
  between a module and its test, `mix` tasks by name.

### Syntax

Colouring is by Makeup's lexers, for five languages, and knows tokens but
not structure. Still to come:

- **A syntax tree** for each buffer, and with it more languages, and
  languages inside others: HEEx in `~H`, code blocks in Markdown.
- **Select by syntax:** grow the selection to the enclosing node, and
  shrink it back.
- **Text objects by syntax:** function, module, argument, call.
- **Motions by syntax:** the next and previous function or module, its
  start or its end.
- **Swap** an argument or a function with its neighbour.
- **Folds by syntax,** a look inside a closed fold without opening it, and
  closing or opening every fold of one kind.
- **Sticky context:** the lines that open the enclosing module and function
  stay at the top of the pane once they have scrolled past.
- **Block-end hints:** the line that opened a block, shown faintly after
  its distant `end`.
- **Matching pairs:** the partner of the bracket or keyword under the
  cursor is lit, and `%` goes between `do` and `end`.
- **`end` typed for you** after `do` and `fn`; HTML tags closed, and
  renamed in pairs.
- **Split and join:** a list, map or call between one line and one item to
  a line.
- **Comment and uncomment** by motion or selection, with the right marker
  for the language at that spot.
- **Indent guides,** the current scope picked out, and an option to dim
  everything outside it.

### Moving around

- **Jump labels.** Type a character or two and every match on screen gets a
  letter; press the letter to go there. It is a motion, so it works after
  an operator; it labels `/` matches too; and it can act on text somewhere
  else and come back.
- **Marks in view:** shown in the gutter, listed in a picker, and named
  bookmarks kept per project.
- **Pinned files:** a short numbered list per project, with a command for
  "the first", "the second" and so on, kept as text you can edit.
- **Back and forward** through where the cursor has been, and through where
  the edits were.
- **Peek at a line:** `:123` shows line 123 while it is typed, before
  `Enter`.
- **Open what is under the cursor:** a file path (making the file if there
  is none), or a link in the browser.
- **Stay centred:** an option that keeps the cursor line in the middle of
  the pane while moving, searching and scrolling.
- **The other buffer:** one command to flip to the buffer you were in last.

### Editing

- **Surround:** add, change and delete the quotes, brackets or tags around
  something.
- **More text objects:** an argument, any bracket, a function call, an
  indent level, part of a `snake_case` or `camelCase` word, a key or a
  value, a link, the whole buffer; and the next or the last of each.
- **Multiple cursors:** one on every match of a word or every line of a
  selection, all typing at once.
- **Pairs:** the closing bracket or quote typed for you, and `Tab` steps
  out past it.
- **Move lines:** carry the selected lines up or down, indented to suit.
- **Selections that last:** indenting keeps the selection, and pasting over
  one keeps what was yanked.
- **Indentation found out** from the file, and `.editorconfig` honoured.
- **Undo:** the history as a tree to walk, with a diff of each state;
  kept on disk from one run to the next; and an option to break one long
  insert into steps at punctuation.
- **Show what changed:** yanked text flashes, and so does text put back or
  taken away by undo, redo and paste.
- **Macros in view:** what is being recorded shown in the status line,
  several of them kept, and one opened as text to correct.
- **Debug prints:** put an `IO.inspect` of what is under the cursor on the
  next line, labelled, and take them all out again.
- **Refactors:** extract a function, a variable or a block; inline a
  variable.
- **Colours:** a colour written in the text is shown in that colour, and a
  picker adjusts it.
- **Notes in comments:** `TODO`, `FIXME`, `HACK` and `NOTE` stand out, and
  all of them across the project can be listed.
- **Whitespace:** shown inside a selection; marks for non-breaking spaces,
  trailing spaces and a line running off the pane.
- **Small things:** a blank line above or below, and paste as a new line,
  without leaving normal mode; write a file you do not own, asking for the
  password.

### Search and replace

- **The match count** in the status line: 3 of 17.
- **Replace from here:** start a replace with the word under the cursor or
  the selection already filled in.
- **A replace panel:** pattern, replacement and file filter as fields, the
  results following each change to them.
- **Results with a preview:** the hit under the cursor shown beside the
  list, and the list filtered by typing.
- **ripgrep** used for project search when it is installed.

### The interface

- **Key hints.** After the first key of a binding, a panel lists what can
  follow, with what each does and groups named (git, code, debug). The
  same after `"` for registers, `'` for marks, and `g`, `z` and `Ctrl-w`.
- **A fuller status line:** branch, lines added and removed, diagnostics,
  the language server, file type and size, the match count, a recording in
  progress; parts dropped in order as the pane narrows; one line for the
  whole window as an option.
- **Messages as notifications** in a corner, with a history to browse;
  long output goes to a split; the output of any `:` command can be sent
  to a buffer.
- **Floating panes** for documentation, previews and questions.
- **Questions asked:** closing a changed buffer offers save, discard or
  cancel.
- **A start screen:** recent files and projects, the usual first moves.
- **A minimap** beside a pane, marked with search hits, diagnostics and
  Git changes; click to go.
- **Themes:** colour schemes to choose from, light and dark, set in
  `init.exs`.
- **The mode by colour:** the cursor line and its number take the colour
  of the mode.
- **Line numbers:** relative; and a gutter put together to order from
  numbers, signs and fold marks.
- **Wrapped lines** that keep their indent.
- **Zen:** one buffer, centred, everything else out of sight.
- **Motion:** smooth scrolling, a cursor that glides, panes that open
  rather than appear.
- **Icons** for file types in the tree, the pickers and the status line.
- **Images** opened as pictures.

### Running things

- **Terminal panes:** a shell in a pane, with long scrollback and the pane
  keys still working.
- **Tests:** run the nearest test, this file, the last run, or everything;
  a pass or fail mark beside each test and the failure in the line; an
  output pane; a tree of the tests; watch and re-run on save.
- **Tasks:** `mix` tasks and other project commands from a list, shown
  while they run, re-run with a key, their errors in the results list.
- **A debugger:** breakpoints, plain and conditional; continue, step in,
  over, out and back; run to the cursor; values shown beside the code;
  panes for scopes, the stack, watches and breakpoints; set up for
  `mix test` and a Phoenix server.
- **Evaluate elsewhere:** send a line, a selection or a file to IEx in a
  pane; attach to a running node; a scratch buffer evaluated as you type,
  the result beside each line.
- **Databases:** saved connections, tables to browse, a query run from a
  buffer with its rows in a pane, table and column names completed.
- **Notebooks:** a buffer in cells, a cell run with its output under it.
- **Assistants:** suggestions inline as you type, taken whole or a word at
  a time; a chat about the selection or the buffer; an agent in a side
  pane, given files and selections, whose changes arrive as diffs to
  accept or refuse.

### Documents and data

- **Markdown drawn in place:** headings, lists, tables, code blocks and
  check boxes shown as such while editing; a live preview; a table of
  contents made for you.
- **Typst and LaTeX:** compile and preview.
- **Structured data as a graph:** JSON, YAML, TOML and XML as boxes and
  arrows to explore.

### Sessions and the outside

- **Sessions:** the panes, buffers and cursors of a project brought back
  when it is opened again, and a restart that keeps them.
- **Remembered between runs:** registers, marks, command and search
  history, recent files.
- **Open from the shell** in the editor already running, and wait there
  for a commit message (`$EDITOR`, `$GIT_EDITOR`).
- **Settings for one project,** read as data, never run as code.
- **`init.exs` applied again** when it is saved.

### Extensions in Elixir

`init.exs` adds commands, keys and menu items today. A plugin needs more:

- **Packages:** named in `init.exs`, fetched from Git or Hex, pinned by a
  lock file, checked for updates, listed in a pane, and loaded on first use
  (a command, a key, a file type, an event).
- **Events:** the bus is there (see [Events](#events)); `:autocmd` with
  patterns and groups is not, nor are the events of what is not built yet
  (a file type recognised, completion, a terminal).
- **Decorations:** signs, highlights, and text drawn beside or between
  lines that is not in the buffer.
- **Sources and parts:** a plugin's own picker source, completion source,
  results, status-line part or kind of pane.
- **Jobs:** outside programs and timers, tied to the plugin's life.
- **Settings by file type,** and options a plugin declares that `:set`
  then knows.
- **Isolation:** each plugin supervised on its own, so one that crashes is
  reported and restarted and the editor carries on.

### Vim's own

Everything Vim and Neovim do out of the box that VimScenic does not yet:
replace mode, folds,
wrapped lines, tab pages and the long remainder. The full list, entry by
entry, is the parity plan in [docs/parity](docs/parity/README.md).

## Limits and differences from Vim

- **Not here yet:** what the [parity plan](docs/parity/README.md) and the
  [Roadmap](#roadmap) list. VimScenic knows every key and every `:` command
  of Vim by name, so one it has not built says so ("gq is not in this
  version", `E319` for a command) and is never read as something else: an
  operator that is not built still takes its motion, and a key that takes
  a character still takes it.
- The menu bar has no submenus and no icons. An item shows its state only
  by being greyed or ticked. In a window narrower than the seven titles the
  last of them are out of the pointer's reach; `F10` and the arrows still
  get there. `Alt` with `f e s v g t h` belongs to the bar in normal, visual
  and insert mode.
- Edit → Paste in normal mode puts the text before the cursor, as `P` does,
  and leaves the cursor on its last character.
- Patterns are Vim's, with PCRE doing the matching underneath. A pattern
  that sends PCRE back over its steps too often on one line is given up
  with `E363` where Vim would get there (`'maxmempattern'` sets how soon).
  Where Vim's answer comes from the order its engine tries things in (a
  `\ze` inside a look-ahead, an alternative that can match nothing beside
  `^`) the answer here is the plain one:
  [the list](docs/parity/phase-0-foundations.md#05-vim-regular-expressions).
  `:s` has no `c`, `&`, `p`, `#`, `l` or `r` flag, and its replacement no
  `\u`, `~` or `\=` yet; a search takes no offset (`/pat/e`). The project
  search and the pickers take PCRE.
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
