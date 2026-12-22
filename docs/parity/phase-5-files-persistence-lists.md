# Phase 5: Files, persistence and lists

Today: UTF-8 files open, save and are watched on disk; a file that is not
UTF-8 opens read-only; nothing is kept between runs; search results are a
list buffer with `:cn`, `:cp` and `:copen`.

[Back to the plan](README.md)

## 5.1 Reading and writing files

- [ ] **Encodings:** `'fileencodings'` tried in order on read,
      `'fileencoding'` used on write, `'encoding'` fixed at UTF-8 as in
      Neovim, `'bomb'`, `++enc=` and `++bad=`, conversion errors reported
      with the line; Latin-1, UTF-16 and UTF-32 with and without BOM,
      and the common legacy code pages through Erlang's and the OS's
      converters; `'charconvert'` (an Elixir function) is called when the
      built-in conversion cannot do it. A lossy conversion on write still
      writes the file, leaves the buffer modified and keeps the backup.
- [ ] **Line endings:** `'fileformats'` detection (`unix`, `dos`, `mac`),
      `'fileformat'`, `++ff=`; mixed endings shown as `^M` when read as
      `unix`. The buffer already remembers an `eol`.
- [ ] **End of file:** `'endofline'`, `'endoffile'`, `'fixendofline'`,
      `'binary'` (no conversions at all, `++bin`).
- [ ] **`:write` in full:** `:w {file}`, `:w!`, `:{range}w {file}`,
      `:w >> {file}` (append), `:w !cmd` (2.8), `:update`, `:saveas`,
      `:wall`, `:wq`, `:x`, `:xa`, `:wqa`, `++p` (make parent directories),
      `E13`/`E45`/`E212` and the rest with Vim's wording; `'write'`,
      `'writeany'`.
- [ ] **How a write is done:** `'backup'`, `'writebackup'`, `'backupcopy'`
      (`yes`, `no`, `auto`, `breakhardlink`, `breaksymlink`), `'backupdir'`,
      `'backupext'`, `'backupskip'`, `'patchmode'`, `'fsync'`; permissions,
      ownership and symlinks preserved.
- [ ] **`:read {file}`** below a line; **`:edit!`** (discard changes),
      `:e ++opt`; reading from standard input (`-`); a directory opens the
      directory browser (7.9); `'opendevice'`; `'fileignorecase'`.
- [ ] **Changes outside the editor:** `'autoread'` (watching exists),
      `:checktime`, the "file changed since reading" prompt, a file
      deleted or made read-only outside; `FileChangedShell`,
      `FileChangedShellPost`, `FileChangedRO`.
- [ ] **`*Cmd` events take over I/O:** `BufReadCmd`, `BufWriteCmd`,
      `FileReadCmd`, `FileWriteCmd`, `FileAppendCmd`, `SourceCmd`; this is
      how archive and remote-file plugins work. The other read and write
      events (`BufReadPre/Post`, `BufWritePre/Post`, `FileReadPre/Post`,
      `FileWritePre/Post`, `FileAppendPre/Post`, `BufNewFile`,
      `StdinReadPre/Post`) fire in Vim's order.
- [ ] **Very large files and very long lines** keep today's cost model
      (frames, chunked text); reading shows progress (2.6).

## 5.2 Swap files and recovery

A current limit: if the VM dies, unsaved changes are lost.

- [ ] **A swap file for every loaded file buffer** (not only modified
      ones: its existence is what warns a second editor) in `'directory'`,
      named after the symlink-resolved file with Vim's fall-back names
      when one exists, written after
      `'updatecount'` typed characters or `'updatetime'` ms idle;
      `'swapfile'` per buffer, `:noswapfile`, `-n`.
- [ ] **Format:** our own (the text chunks and the edit log since the last
      write), not Vim's block format; a Vim `.swp` is recognised and
      reported as not readable.
- [ ] **On opening a file with a swap file:** the `SwapExists` event, then
      the choice Vim offers (open read-only, edit anyway, recover, delete,
      quit, abort), skipped when the owning process is still alive on this
      machine and it is this same editor.
- [ ] **`:recover`, `-r` (list), `-r file`,** `:preserve`, `:swapname`.
- [ ] Recovery in memory after a workspace crash (exists) stays.

## 5.3 Persistent undo

- [ ] **`'undofile'`:** the undo tree (1.13) is written beside the file's
      identity in `'undodir'` on write and read back on open, only if the
      text hash matches; `'undoreload'`; `:wundo`, `:rundo`.

## 5.4 ShaDa

- [ ] **A state file** (`'shadafile'`, default in the state directory)
      holding: command, search, expression and input histories; registers;
      global marks and the numbered marks; local marks and the last cursor
      position per file; the jump list; the change list; the buffer list;
      the last search and substitute patterns; variables in capitals;
      `v:oldfiles`.
- [ ] **`'shada'`** decides what and how much (`! " % ' / : < @ f h n r
      s`); `:wshada[!]`, `:rshada[!]`, `:oldfiles`, `:browse oldfiles`
      (through the picker hook, 6.5).
- [ ] **Merging:** several editors running at once merge their entries by
      timestamp when they write, so none overwrites another.
- [ ] **A damaged file** is repaired on the next write, keeping valid
      entries.
- [ ] Our own format (Erlang external terms with a version header);
      Neovim's `.shada` is not read.

## 5.5 Sessions and views

- [ ] **`:mksession[!] [file]`** writes a session: tab pages, window
      layout and sizes, buffers and arguments, cursor positions, folds,
      options, local directories, by `'sessionoptions'`. The file is an
      `.exs` script of API calls, as Vim's is a script of Ex commands;
      `:source` or `-S` restores it; `SessionWritePre`, `SessionWritePost`,
      `SessionLoadPre`, `SessionLoadPost`; `v:this_session`.
- [ ] **`:mkview [N]`, `:loadview [N]`** for one window's folds, cursor
      and local options, by `'viewoptions'`, in `'viewdir'`.
- [ ] **`:mkexrc`, `:mkvimrc`** write the current options and mappings as
      an `.exs` file.
- [ ] **`:restart`** keeps the session across a restart (8.4).

## 5.6 Quickfix and location lists

Today's results list is its own thing with three commands. It becomes
Vim's quickfix, and project search fills it.

- [ ] **A list of entries** (file or buffer, line, column, end, text,
      type, number, pattern, module, valid) with a title, a current entry,
      a context value and an id; **a stack of up to `'chistory'` lists**
      (`:colder`, `:cnewer`, `:chistory`).
- [ ] **One global list and one per window** (the location list, every
      command again with `l`: `:lopen`, `:lnext` …, `'lhistory'`).
- [ ] **Moving:** `:cc [N]`, `:cnext`, `:cprevious`/`:cNext`, `:cfirst`/
      `:crewind`, `:clast`, `:cnfile`, `:cpfile`/`:cNfile`, `:cabove`,
      `:cbelow`, `:cbefore`, `:cafter`, with counts and `!`;
      `'switchbuf'` decides which window shows the entry.
- [ ] **The quickfix window:** `:copen`, `:cclose`, `:cwindow`, `:cbottom`;
      a real buffer (`'buftype'=quickfix`, file type `qf`), read-only,
      `<CR>` jumps, `Ctrl-W <Enter>` opens the entry in a new window,
      follows the current entry; `'quickfixtextfunc'` formats lines;
      positions follow edits in the files.
- [ ] **Filling:** `:cfile`, `:cgetfile`, `:caddfile`, `:cbuffer`,
      `:cgetbuffer`, `:caddbuffer`, `:cexpr`, `:cgetexpr`, `:caddexpr`
      (Elixir expressions), `'errorfile'`, `-q`.
- [ ] **Acting on all:** `:cdo`, `:cfdo`, `:ldo`, `:lfdo`; `:clist`.
- [ ] **`:cquit`** exits with an error code.
- [ ] **`getqflist`/`setqflist` equivalents** with the `what` fields
      (items, title, context, idx, id, nr, size, changedtick, winid,
      qfbufnr, quickfixtextfunc, lines + efm).
- [ ] **`QuickFixCmdPre`, `QuickFixCmdPost`.**
- [ ] The existing `:Replace` preview stays as it is, listed in the plan
      as a bundled plugin on top of this list (6.10).

**Where:** new pure `core/quickfix.ex`; `providers/search.ex` and
`runtime/search.ex` re-based on it.

## 5.7 `:make`, `:grep`, `:vimgrep`, `'errorformat'`

- [ ] **`'errorformat'`** in full: `%f %l %c %v %e %k %m %n %t %r %o %p %s
      %*{conv} %% %.`, multi-line prefixes `%E %W %I %N %A %C %Z %G %O %P
      %Q %D %X`, `%+` and `%-`; the default value; a format for Elixir's
      compiler and ExUnit output shipped with the Elixir file type.
- [ ] **`:make [args]`** runs `'makeprg'` (`$*`), captures output by
      `'shellpipe'` into `'makeef'`, parses it, jumps to the first error
      unless `!`; `:lmake`; `'makeencoding'`; **`:compiler {name}`** sets
      both options from `compiler/{name}.exs` (ships `mix`, `exunit`,
      `credo`, `gcc`, `make`).
- [ ] **`:grep`, `:grepadd`, `:lgrep`, `:lgrepadd`** run `'grepprg'` (the
      default uses `rg --vimgrep` when present, as Neovim's does) and parse
      with `'grepformat'`. With `'grepprg'` set to `internal`, `:grep` acts
      as `:vimgrep`, as in Neovim. Today's built-in Elixir project search
      stays available under its own command in the bundled search plugin
      (6.10).
- [ ] **`:vimgrep /pat/[gjf] files`, `:vimgrepadd`, `:lvimgrep`,
      `:lvimgrepadd`** search with Vim's regex (0.5) through loaded
      buffers and files, `**` wildcards, fuzzy flag.
- [ ] `:helpgrep` and `:lhelpgrep` are step 7.8.

## 5.8 Tags

- [ ] **Tags files** (`'tags'`, with `./` and upward `;` search): the
      sorted and unsorted ctags formats, extended fields (`kind`, `line`,
      `file:`), `!_TAG_FILE_SORTED`, binary search (`'tagbsearch'`),
      `'tagcase'`, `'taglength'`, `'tagrelative'`.
- [ ] **Jumping:** `Ctrl-]`, `{Visual}Ctrl-]`, `g<LeftMouse>`, `:tag`,
      `:tjump`, `g Ctrl-]`, `:tselect`, `g]` (a list to choose from,
      through the picker hook), `:tnext`, `:tprevious`/`:tNext`,
      `:tfirst`/`:trewind`, `:tlast`, the split forms (`:stag`, `Ctrl-W ]`,
      `Ctrl-W g]`, `Ctrl-W g Ctrl-]`), `:ltag`.
- [ ] **The tag stack per window:** `Ctrl-T`, `:pop`, `:tags`,
      `'tagstack'`; readable and settable from scripts.
- [ ] **Preview forms:** `:ptag`, `:ptjump`, `:ptselect`, `:ptnext` …,
      `:ppop`, `Ctrl-W }`, `Ctrl-W g}`.
- [ ] **`'tagfunc'`:** an Elixir function supplies tags; the language
      client sets it (7.2), so `Ctrl-]` goes to the definition.
- [ ] **`'showfulltag'`,** tag completion (`Ctrl-X Ctrl-]`, 7.4),
      `:tag /pattern`, priorities between matches.

## 5.9 Modelines, EditorConfig, exrc and trust

- [ ] **Modelines:** `vim:` and `vi:` lines in the first and last
      `'modelines'` lines set options as `:setlocal` does (a global option
      may be set too, the file opened last winning) and never run code;
      both forms (`vim: opts` and `vim: set opts:`), version-limited ones
      (`vim>800:`); `'modeline'`, `'modelineexpr'`; the options a modeline may not
      set are refused as in Vim.
- [ ] **EditorConfig** (a plugin in the box, 7.9): `.editorconfig` files up
      the tree set `indent_style`, `indent_size`, `tab_width`,
      `end_of_line`, `charset`, `trim_trailing_whitespace`,
      `insert_final_newline`, `max_line_length`, `root`, `spelling_language`;
      `b:editorconfig`; switched off by `g:editorconfig = false`.
- [ ] **`'exrc'`** (off by default): a `.vim_scenic.exs` in the working
      directory, or in a parent directory, is run only if trusted;
      unsetting `'exrc'` in one that is found stops the upward search.
      The prompt offers to view the file, deny or ignore; trusting is a
      separate, deliberate `:trust` after viewing (there is no "allow"
      choice). **`:trust`** (`++deny`, `++remove`), for a file or a
      directory, with the trust database keyed by path and content hash.
      This keeps the present promise that opening a project never runs
      its code unasked. `'secure'`.
- [ ] **The sandbox:** expression options set from a modeline or an
      untrusted file are evaluated with side effects refused (no buffer
      changes, no files, no shell, no mappings or autocommands), and
      `:sandbox {cmd}` runs any command that way. In Elixir this is a
      restricted evaluator that allows only a listed set of API calls.
