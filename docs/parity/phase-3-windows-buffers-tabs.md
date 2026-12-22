# Phase 3: Windows, buffers and tab pages

Today: splits, focus by direction, close, only; a buffer list with next,
previous and delete. "Pane" in VimScenic's code is Vim's "window".

[Back to the plan](README.md)

## 3.1 Windows

- [ ] **Every `Ctrl-W` command** (75 rows in [keys.md](keys.md)) and
      `:wincmd`: focus `h j k l w W p t b`, with counts; `n`, `s`, `v`,
      `c`, `q`, `o`; `^` (split to the alternate file).
- [ ] **Resizing:** `Ctrl-W + - < >` with counts, `Ctrl-W _` and
      `Ctrl-W |` (set or maximise), `Ctrl-W =` (equalise), `:resize`,
      `:vertical resize`, `z{N}<CR>`; dragging a separator or status line
      with the mouse (4.9).
- [ ] **Moving windows:** `Ctrl-W H J K L` (to the far edge, full width or
      height), `Ctrl-W r R` (rotate), `Ctrl-W x` (exchange), `Ctrl-W T`
      (to a new tab page).
- [ ] **Sizes obey options:** `'winheight'`, `'winwidth'` (the current
      window grows to at least this), `'winminheight'`, `'winminwidth'`,
      `'winfixheight'`, `'winfixwidth'`, `'equalalways'`, `'eadirection'`.
      The layout tree in `core/layout.ex` holds fractions today; it gains
      fixed sizes and minimums.
- [ ] **Where a split goes:** `'splitbelow'`, `'splitright'` (today always
      right or below), and the modifiers of step 2.1; `'splitkeep'`
      (`cursor`, `screen`, `topline`) keeps the text still when a split
      opens or closes.
- [ ] **Opening commands:** `:new`, `:vnew`, `:sview`, `:sfind`, `:split
      +cmd file`, `:all`, `:sall`, `:ball`, `:sball`, `:hide`, `:unhide`,
      `:sunhide`, `:only[!]`, `:close[!]`, `:quit` rules for the last
      window, `'winpinned'` (a window closed only when named), `'winfixbuf'`
      (a window that refuses another buffer).
- [ ] **`:windo {cmd}`,** and running a command in another window without
      visible focus change (used by the API).
- [ ] **Linked scrolling:** `'scrollbind'`, `'cursorbind'`, `'scrollopt'`
      (`ver`, `hor`, `jump`), `:syncbind`. The differ's two panes scroll
      together already; that mechanism becomes these options.
- [ ] **Preview window:** `:pedit`, `:pbuffer`, `:pclose`, `Ctrl-W z`,
      `Ctrl-W P`, `'previewwindow'`, `'previewheight'`, `'previewpopup'`
      (0.13: show the preview in a floating window).
- [ ] **Window-local state:** options (0.2), the jump list (1.3), the
      alternate file, the argument list when local (3.3), the local
      directory (2.8), `w:` variables.
- [ ] **A window is never left showing nothing:** closing the last window
      of a buffer follows `'hidden'` and `'bufhidden'` (3.2).
- [ ] **The limit of 32 panes** (a fixed pool of PubSub sources) is raised
      or removed; a layout with more windows than fit shrinks them to
      `'winminheight'` rows as Vim does.
- [ ] **Events:** `WinNewPre`, `WinNew`, `WinEnter`, `WinLeave`,
      `WinClosed`, `WinResized`, `WinScrolled`.

## 3.2 Buffer list

- [ ] **Buffer states:** loaded or not, listed or not, hidden, modified,
      read-only, not modifiable; `:ls` shows the flags (`u % # a h - = R F
      ? + x`) and accepts filters (`:ls!`, `:ls +`, `:ls a` …).
- [ ] **Kinds of buffer** by `'buftype'`: normal, `nofile`, `nowrite`,
      `acwrite`, `quickfix`, `help`, `terminal`, `prompt`; with
      `'bufhidden'` (`hide`, `unload`, `delete`, `wipe`), `'buflisted'`,
      `'swapfile'`. The tree, results and changes lists become `nofile`
      buffers by these rules instead of special cases.
- [ ] **Prompt buffers:** an input area after a prompt at the end of the
      buffer, with a callback on `<CR>` and one on `Ctrl-C`. The input may
      be several lines (Shift-Enter, paste, `o`, `O`), with undo and redo;
      `a i A I` go to the input; the text above cannot be edited; a script
      sets and reads the prompt, reads the pending input and appends
      output above it; the buffer is not marked modified; `Ctrl-W` is the
      window prefix in Insert mode; `'scrollback'` limits the history.
- [ ] **`'hidden'`:** a modified buffer may leave its window; without it,
      `E37` unless `!`; `'autowrite'`, `'autowriteall'`, `'confirm'`.
- [ ] **Commands:** `:b` (number, name, unique partial name with
      completion), `:bn`, `:bp`/`:bN`, `:bf`/`:br`, `:bl`, `:bm`
      (next modified), `:balt` (set the alternate), `:badd`, `:bd`,
      `:bun`, `:bw`, each with ranges and `!`; the `:sb…` split forms;
      `:bufdo`; `:file {name}` (rename), `:0file`; `:drop`; `:view`,
      `:ex`, `:visual`; `:enew[!]`; `:edit` with `+cmd`, `++opt`, `#N`.
- [ ] **Alternate file:** `Ctrl-^`, `N Ctrl-^`, `#` in file arguments,
      `:keepalt`.
- [ ] **Unloading and wiping** follow Vim: `:bd` unloads the buffer,
      takes it off the list and clears its options, variables, mappings
      and abbreviations, keeping its marks and name; `:bw` forgets
      everything. The window shows the most recent jump-list entry in a
      loaded buffer; the last listed buffer is emptied instead of removed;
      the empty unnamed buffer is reused, keeping its number.
- [ ] **Options tied to the buffer's file:** `'modifiable'`, `'readonly'`,
      `'modified'` (settable), `'write'`, `'writeany'`.
- [ ] **Events:** `BufNew`, `BufAdd`, `BufDelete`, `BufWipeout`,
      `BufUnload`, `BufHidden`, `BufEnter`, `BufLeave`, `BufWinEnter`,
      `BufWinLeave`, `BufFilePre`, `BufFilePost`.

**Where:** `runtime/session.ex`, `runtime/document.ex`,
`runtime/commands.ex`.

## 3.3 Argument list

- [ ] **The list of files given at startup,** global, with a local list per
      window (`:arglocal`, `:argglobal`).
- [ ] **Commands:** `:args` (show, or set with wildcards), `:argadd`,
      `:argdelete`, `:argdedupe`, `:argedit`, `:argument N`, `:next`,
      `:Next`/`:previous`, `:first`/`:rewind`, `:last`, their split forms
      (`:sargument`, `:snext` …), `:wnext`, `:wNext`/`:wprevious`,
      `:argdo`.
- [ ] **`##`** in a file argument is the whole list; the title and `:ls`
      mark where you are ("file 2 of 5").
- [ ] Quitting with files left to edit asks once (`E173`).

## 3.4 Tab pages

- [ ] **A tab page is a layout of windows.** The session holds a list of
      layouts; windows, their sizes, the local directory (`:tcd`) and `t:`
      variables belong to a tab page. `'cmdheight'` can differ per tab
      page (0.13).
- [ ] **Commands:** `:tabnew`, `:tabedit`, `:tabfind`, `:tab {cmd}`,
      `:tabclose`, `:tabonly`, `:tabnext`, `:tabprevious`/`:tabNext`,
      `:tabfirst`/`:tabrewind`, `:tablast`, `:tabmove`, `:tabs`, `:tabdo`,
      with Vim's count and `+N`/`-N`/`$`/`#` forms.
- [ ] **Keys:** `gt`, `gT`, `{N}gt`, `g<Tab>` and `Ctrl-<Tab>` (last
      accessed), `Ctrl-W gt`, `Ctrl-W T`, `Ctrl-PageUp/Down`.
- [ ] **The tab line** drawn above the windows: labels, the current tab,
      modified marks, a close mark, clicks to select, close and drag to
      reorder; `'showtabline'`, `'tabline'` (4.6), `'tabpagemax'`,
      `'tabclose'` (which tab is selected after a close).
- [ ] **Events:** `TabNew`, `TabNewEntered`, `TabEnter`, `TabLeave`,
      `TabClosedPre`, `TabClosed`, `TabMoved`.
- [ ] The menu bar sits above the tab line; both take whole rows above the
      cell grid, as the bar does now.

## 3.5 Finding files and include search

- [ ] **`gf`, `gF` (with line number), `Ctrl-W f F gf gF`, `[f` `]f`,
      Visual `gf`:** open the file named under the cursor, looked up
      through `'path'` (with `**` and `;` upward search), `'suffixesadd'`,
      `'includeexpr'`, `'isfname'`; `file://` URIs (0.13). A missing file
      is `E447`, not created (the Roadmap's "create it" is a plugin
      mapping).
- [ ] **`:find`, `:sfind`, `:tabfind`** with completion through `'path'`,
      and `'findfunc'` (an Elixir function supplying the candidates).
- [ ] **Include search,** which follows `'include'` lines through
      `'path'`: `[i ]i [I ]I [ Ctrl-I ] Ctrl-I Ctrl-W i`, `:isearch`,
      `:ilist`, `:ijump`, `:isplit` for identifiers; `[d ]d [D ]D
      [ Ctrl-D ] Ctrl-D Ctrl-W d`, `:dsearch`, `:dlist`, `:djump`,
      `:dsplit` for `'define'` lines; `:psearch`; `:checkpath[!]`.
      Neovim's default mappings give `[d ]d [D ]D` and `Ctrl-W d` to
      diagnostics (7.3); the commands remain.
