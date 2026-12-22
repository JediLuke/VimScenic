# Phase 6: The plugin platform, in Elixir

Neovim is scripted in Lua and Vimscript. VimScenic is scripted in Elixir:
`.exs` files for configuration and small additions, compiled Elixir
packages for plugins, fetched from Git. This phase gives Elixir code
everything Neovim gives Lua. The function-by-function rows are in
[api.md](api.md) and the events in [events.md](events.md).

Today: `init.exs` with `map`, `unmap`, `define_command`, `add_menu_item`,
`keys`, `ex`, `command`, readers for text, cursor, mode and registers, and
`:eval`, `:source`, `:EvalBuffer`.

[Back to the plan](README.md)

## 6.1 Runtime directories and startup order

- [ ] **Directories searched in order** (`'runtimepath'`): the user config
      (`~/.config/vim_scenic`), data directory `site`, each package, the
      files shipped with VimScenic, then the `after/` of each in reverse.
- [ ] **A system-wide config** (`sysinit.exs` in one of the
      `$XDG_CONFIG_DIRS`) is read before the user's; `$VIM_SCENIC_INIT`
      can hold commands to run in place of the config file (as `$VIMINIT`
      does); `$MYVIMRC` and the runtime directory are readable by scripts.
- [ ] **What each directory may hold:** `init.exs`; `plugin/*.exs` (run at
      startup, alphabetically, `after/` last); `ftdetect/`, `ftplugin/`
      (also `{ft}_{name}.exs` and `{ft}/{name}.exs`), `keymap/`, `tutor/`,
      `indent/`, `syntax/`, `compiler/`, `colors/`,
      `lsp/` (server configs), `queries/` (syntax-tree queries), `spell/`,
      `doc/` (help), `lib/` (Elixir modules compiled on first use),
      `pack/*/start/*` and `pack/*/opt/*` (`'packpath'`).
- [ ] **Startup sequence** as `:help startup` numbers it: arguments read;
      environment and directories; `--cmd` commands; the config file
      (`-u`, `--clean`, `$VIM_SCENIC_APPNAME`); file-type detection on;
      `plugin/` scripts of every runtime directory and `start` package
      (`'loadplugins'`, `--noplugin`); ShaDa read; `-S`, `-c`, `+cmd`;
      buffers loaded; `VimEnter`.
- [ ] **`:runtime[!] [where] {file}`**, **`:packadd[!] {name}`**,
      **`:packloadall`**, **`:scriptnames`** (every file sourced, with its
      number); `:verbose` shows which file set an option or mapping.
- [ ] **A mistake in any script** is reported with file and line and the
      rest still loads (true of `init.exs` today).
- [ ] **Elixir modules from `lib/`** are compiled into a per-package
      namespace on first use and cached on disk by content hash, so
      startup does not pay for them (Neovim's loader cache).

## 6.2 Autocommands

On the bus of step 0.4.

- [ ] **`:autocmd [group] {events} {pattern} [++once] [++nested] {cmd}`**
      with an Ex command; from Elixir, `autocmd(events, opts, fun)` with a
      function that receives the event data (`id`, `event`, `group`,
      `file`, `match`, `buf`, `win`, `data`) and may return `:delete`.
- [ ] **Patterns:** file globs (`*.ex`, `*/lib/*`, `{a,b}`), matched
      against the full path and the tail as Vim does; `<buffer>`,
      `<buffer=N>`; for `FileType`, `OptionSet`, `User`, `ModeChanged`
      (`n:i`), `TermClose` and others the pattern matches the event's own
      value.
- [ ] **Groups:** `:augroup {name}` … `:augroup END`, `:autocmd! {group}`,
      `:augroup! {name}`. Defining the same autocommand twice runs it
      twice, as in Vim, which is why a group is cleared with `:autocmd!`
      before it is filled; the Elixir form has a `clear: true` option for
      the group.
- [ ] **Listing and removing:** `:autocmd`, `:autocmd {event}`,
      `:autocmd!`, by id from Elixir.
- [ ] **Running by hand:** `:doautocmd [<nomodeline>] [group] {event}
      [pattern]`, `:doautoall`; **`User` events** for plugins.
- [ ] **Suppressing:** `:noautocmd`, `'eventignore'`, `'eventignorewin'`.
- [ ] **All 136 events of [events.md](events.md)** fire where Neovim fires
      them, plus the ones later steps add outside that list: `LspAttach`,
      `LspDetach`, `LspNotify`, `LspProgress`, `LspRequest`,
      `LspTokenUpdate`, `DiagnosticChanged`, `PackChangedPre`,
      `PackChanged`, `DirReadPost`.
- [ ] **A handler that raises** is reported once with its source and does
      not stop the other handlers. In a `*Pre` event it abandons the
      command, as an error in a Vim autocommand does (0.4).
- [ ] **The pattern language of `:autocmd`** is Vim's, not a shell glob:
      `*` crosses `/` and matches dot files, `\{n,m\}`, `\,`, with
      `$VAR` and `~` expanded when the command is defined (the Elixir
      form takes the pattern literally). An empty pattern or event list
      means "match nothing", which differs from leaving it out.
- [ ] **Neovim's default autocommands** live in named groups a user can
      clear (`nvim.terminal`, `nvim.cmdwin`, `nvim.swapfile`, `nvim.exrc`,
      `nvim.progress`, `nvim.popupmenu` …); VimScenic's do the same under
      the same names.
- [ ] **Old event names** Neovim still accepts are accepted (`BufCreate`,
      `BufRead` and `BufWrite` as aliases, the never-firing ones).

## 6.3 Editor API

`VimScenic.API` grows from 22 functions to cover the 171 public `nvim_*`
functions, with Elixir names and shapes. A second module,
`VimScenic.API.Nvim`, offers the same functions under Neovim's names and
argument orders, so ported plugins read alike.

- [ ] **Buffers:** create (listed or scratch), delete, load, validity,
      name; line count, get and set lines, get and set text by position,
      byte offsets; options and variables; `changedtick`; marks get, set
      and delete; keymaps; user commands; **attach** to receive every
      change (`on_lines`, `on_bytes`, `on_changedtick`, `on_detach`,
      `on_reload`) from the change records of step 0.3; run a function
      "in" a buffer.
- [ ] **Windows:** list, current, set current; buffer shown; cursor get
      and set; height, width, resize (with an anchor edge, 0.13); position;
      number; tab page; options and variables; close and hide; run a
      function "in" a window; text height (wrapping-aware).
- [ ] **Tab pages:** list, current, windows, variables, number, set
      current.
- [ ] **Global:** mode (with `blocking`); current line; `feedkeys` and
      `input` (queued through the typeahead of 0.6, with the `n m t i x`
      flags); `replace_termcodes`; `paste` (as bracketed paste, phases) and
      `put`; run Ex (`exec2` with captured output, `cmd` from a structured
      command, `parse_cmd`); options (`get_option_value`,
      `set_option_value` with scope and the 0.13 `operation` field,
      `get_option_info2`, `get_all_options_info`); variables (`g:`, `v:`);
      keymaps (`set_keymap`, `del_keymap`, `get_keymap`, per mode); user
      commands (`create_user_command`, `del_user_command`, `get_commands`);
      runtime files (`get_runtime_file`, `list_runtime_paths`); colours
      by name; string width; `get_context`/`load_context`; current
      directory.
- [ ] **Conveniences Neovim's Lua has:** `vim.o / bo / wo / go / opt`
      style option access with list operations; `vim.g / b / w / t / v`;
      `vim.keymap.set/del` (modes, `buffer`, `expr`, `remap`, `desc`,
      `nowait`, `silent`); `vim.cmd`; `vim.fn`-style access to the editor
      functions that matter (see below); `vim.on_key`; `vim.schedule`,
      `vim.defer_fn`, `vim.wait`.
- [ ] **Editor functions Vimscript exposes and plugins rely on,** as API:
      `getpos/setpos`, `getcurpos`, `line`, `col`, `virtcol`,
      `getline/setline/append/deletebufline`, `search`, `searchpos`,
      `searchpair`, `searchcount`, `matchadd/matchdelete/getmatches`,
      `getreg/setreg/getreginfo`, `getmarklist`, `getjumplist`,
      `getchangelist`, `gettagstack/settagstack`, `winsaveview/
      winrestview`, `win_gotoid`, `win_findbuf`, `winlayout`, `screenpos`,
      `getwininfo`, `getbufinfo`, `gettabinfo`, `bufnr`, `bufname`,
      `bufadd`, `bufload`, `expand`, `fnamemodify`, `glob`, `globpath`,
      `findfile`, `finddir`, `input`, `inputlist`, `confirm`, `getchar`,
      `getcharstr`, `complete`, `complete_info`, `pumvisible`, `mode`,
      `visualmode`, `state`, `undotree`, `histadd/histget`, `foldlevel`,
      `foldclosed`, `foldtext`, `indent`, `shiftwidth`, `synID`-style
      inspection (`inspect_pos`), `strdisplaywidth`, `getcompletion`,
      `exists`-style feature tests, `timer_start`, `reg_recording`,
      `reg_executing`, `prompt_setcallback`.
- [ ] **Everything is callable from any process** and serialised through
      the workspace, as `API` is today; a call made from inside a handler
      running on the workspace's turn does not deadlock.
- [ ] **Errors are tagged tuples or raise `VimScenic.Error`** with Vim's
      `E` number where there is one.

## 6.4 Decorations

Nothing like this exists today; the differ's colours and the search
highlight are special cases in the frame builder.

- [ ] **Namespaces** by name; clearing a namespace in a range.
- [ ] **Extmarks:** a position (or a range) in a buffer that moves with
      edits, with left or right gravity, `invalidate` and `undo_restore`,
      looked up by id, by range, with details. Stored in an interval tree
      per buffer in `Core`.
- [ ] **What an extmark can draw:** a highlight group over its range
      (`hl_group`, `hl_eol`, `hl_mode`, priority); virtual text at the end
      of the line, overlaid, right-aligned, at a window column, or
      **inline** (shifting the text); virtual lines above or below
      (`virt_lines`, with overflow `wrap`/`auto`); a sign (text and
      groups) in the sign column; line, number-column and cursor-line
      highlights; conceal with a replacement character; `url` (a
      hyperlink); spell on or off; `strict`, `ephemeral`.
- [ ] **`:sign`** (`define`, `place`, `unplace`, `jump`, `list`,
      `undefine`) and `sign_*` functions on top of extmarks; a sign may
      carry an icon (`icon=`), which VimScenic draws since it is a GUI.
- [ ] **Decoration providers:** callbacks per redraw (`on_start`, `on_buf`,
      `on_win`, `on_line`, `on_range`, `on_end`) that add ephemeral
      decorations only for what is on screen.
- [ ] **Highlight API:** `set_hl` (per namespace too), `get_hl`,
      `get_hl_id_by_name`, `set_hl_ns` (per window), `hl.range`,
      `hl.hl_op` (flash a yanked or put region; `TextYankPost`,
      `TextPutPost`).
- [ ] **The frame builder reads decorations** for the rows it draws, in
      priority order with the layers of 4.5; inline text and virtual lines
      go through the row map of 4.1.
- [ ] **Re-based on decorations:** search highlight, the differ's line
      colours and filler rows, diagnostics (7.3), matchparen (7.9), extra
      cursors (1.16), `:match`.
- [ ] **`:marks` lists extmarks** of a namespace (0.13).

**Where:** new pure `core/extmark.ex`, `core/decoration.ex`;
`core/frame.ex`; `gui/pane_view.ex`.

## 6.5 Floating windows and UI hooks

On the drawing primitive of step 4.8.

- [ ] **`open_win`:** a float (relative to editor, window, cursor, mouse
      or the tab line; anchor; row and column; size; `focusable`; `zindex`;
      `border`, `title`, `footer`; `style: minimal`; `noautocmd`; `hide`;
      `fixed`; `mouse`) or a new split of a given window (`split`, `win`,
      `vertical`); `win_get_config`, `win_set_config` (a float can become
      a split and back); `:fclose[!]`.
- [ ] **Floats are windows:** they hold any buffer, take focus if
      focusable, scroll, have options; `Ctrl-W` commands skip unfocusable
      ones.
- [ ] **UI hooks a plugin can replace:** `ui.select(items, opts, cb)`,
      `ui.input(opts, cb)`, `ui.open(path_or_url)`, `notify(msg, level)`.
      The defaults use the command line and message area; VimScenic's
      picker registers itself for `select`. Built-ins that choose from a
      list go through `select` (`:tselect`, `z=`, `:recover`, `:browse
      oldfiles`).
- [ ] **`echo`** with chunks and highlight groups, history, kinds, and
      progress (id, percent, status, title).
- [ ] **Evaluate a status-line format** (`eval_statusline`) for any window,
      with the highlights it yields.
- [ ] **Images:** `ui.img` shows an image at a position in a window or
      float (0.13). Scenic draws images natively.
- [ ] **Popup menu from a script:** show, select an item, hide; its
      geometry on demand.
- [ ] **Taking over the editor's own widgets:** a plugin can subscribe to
      what the editor would draw for messages, the command line, the
      popup menu and the tab line, and draw them itself (Neovim's
      `ui_attach`; how the newer message UI is built). The built-in
      drawing steps back for each widget a plugin claims.
- [ ] **Progress status** for the status line (`ui.progress_status`).
- [ ] **Fixed z-order levels:** floats 50, the completion menu 100, the
      message pager 200, the command-line menu 250.

## 6.6 Processes, timers, channels

- [ ] **`system(cmd, opts, on_exit)`:** start a process with arguments,
      working directory, environment, stdin, text or binary output,
      timeout; stream stdout and stderr to callbacks; `wait`, `kill`,
      `write`, `is_closing`; SIGTERM then SIGKILL after two seconds.
      Built on Erlang ports; no shell unless asked.
- [ ] **Job functions** under Neovim's names: `jobstart` (with `pty`,
      `term`, `rpc`, `detach`, `clear_env`), `jobstop`, `jobwait`,
      `jobpid`, `jobresize`, `chansend`, `chanclose`, channel info and the
      `ChanOpen`, `ChanInfo`, `ChanClose` events.
- [ ] **Sockets:** `sockconnect` (TCP, Unix), `serverstart`; raw bytes or
      framed messages.
- [ ] **Timers and scheduling:** one-shot and repeating timers, `defer`,
      `schedule` (run on the workspace's turn), `wait(ms, cond)`.
- [ ] **Files and watching:** change notifications for a path; directory
      walking; stat, read, write, rename, remove, mkdir with parents.
- [ ] **HTTP:** `net.request` (method, headers, body, streamed or whole).
- [ ] **Async helpers** (`vim.async` in 0.13): tasks, await, cancellation.
      Elixir has `Task`; the API documents the mapping and offers
      `API.Task` helpers that cancel with the plugin.
- [ ] **Everything a plugin starts is linked to the plugin's supervisor**
      (6.8) and stops with it.

## 6.7 Standard library

Lua needed a library; Elixir has one. Each Neovim module is either mapped
to what Elixir already offers or provided.

| Neovim | In VimScenic |
|---|---|
| `vim.fs` (find, root, dir, normalize, joinpath, parents, basename, dirname, abspath, relpath, rm, mkdir, slug) | `Path`, `File`, plus `API.FS.find/2`, `root/2`, `dir/2` |
| `vim.json`, `vim.mpack`, `vim.base64` | `JSON` (Elixir's), `:erlang.term_to_binary`, `Base` |
| `vim.iter`, `vim.list`, `vim.tbl_*`, `vim.islist`, `vim.deepcopy`, `vim.deep_equal` | `Enum`, `Stream`, `Map`, `Keyword`; values are immutable |
| `vim.text`, `vim.split`, `vim.gsplit`, `vim.trim`, `vim.startswith`, `vim.endswith`, `vim.pesc` | `String`, `Regex` |
| `vim.text.diff` (was `vim.diff`) | `API.Diff.diff/3` on `core/diff.ex`, with the same options (7.6) |
| `vim.uri` (parse, new, join, normalize, to/from file name, query strings) | `URI`, plus `API.URI.to_path/1`, `from_path/1` |
| `vim.version` (parse, compare, ranges), `vim.fn.has` | `Version`, `API.has?/1` |
| `vim.glob`, `vim.lpeg`, `vim.re`, `vim.regex` | `API.Glob` (exists as `core/glob.ex`), `NimbleParsec` not required, `API.Regex` for Vim patterns (0.5) |
| `vim.inspect`, `vim.print`, `vim.validate`, `vim.log` | `inspect/2`, `dbg/1`, pattern matching and guards, `Logger` (to the log file of 8.4) |
| `vim.keycode`, `vim.keymap`, `vim.cmd`, `vim.api`, `vim.fn` | `API` (6.3) |
| `vim.filetype` (add, match, get_option, inspect) | `API.Filetype` (4.7) |
| `vim.hl` | `API.Highlight` (6.4) |
| `vim.pos`, `vim.range` | `API.Pos`, `API.Range` structs: buffer-aware positions, conversion to offsets, marks and LSP positions |
| `vim.secure` (read with trust, trust) | `API.Secure` (5.9) |
| `vim.loader` | the compile cache of 6.1 |
| `vim.health` | `API.Health` (8.4) |
| `vim.snippet`, `vim.lsp`, `vim.diagnostic`, `vim.treesitter`, `vim.spell`, `vim.ui`, `vim.pack`, `vim.net`, `vim.system`, `vim.uv`, `vim.async` | steps 7.4, 7.2, 7.3, 7.1, 7.7, 6.5, 6.8, 6.6 |
| Lua itself, LuaJIT `bit`, `luv` | Elixir and OTP |
| Vimscript's ~450 built-in functions | string, list, math, dict, time, file functions: Elixir's own. Editor functions: the list in 6.3 |

- [ ] The table above becomes `docs/porting.md`, a guide for porting a Lua
      plugin, with one worked example.

## 6.8 Packages

Decided: plugins are fetched from Git. Hex is not used for now.

- [ ] **A plugin is a Git repository** with the runtime layout of 6.1
      (`plugin/`, `lib/`, `ftplugin/`, `doc/` …) and an optional
      `plugin.exs` manifest (name, version, the VimScenic version needed,
      other plugins it needs by Git URL).
- [ ] **`pack_add`** in `init.exs`, after Neovim's `vim.pack.add`: a list
      of sources (`"https://github.com/user/repo"`, or a map with `src`,
      `name`, `version` as a branch, tag, commit or version range). Missing
      ones are cloned (with a confirm prompt the first time) into
      `site/pack/core/opt/` under the data directory and loaded.
- [ ] **Lock file** (`'packlockfile'`, a JSON file beside `init.exs`):
      the source, version and resolved commit of every plugin, meant to be
      committed with the config; a fresh machine installs exactly those,
      and `:packupdate ++lockfile` brings a machine in line with it.
- [ ] **`pack_update`** / `:packupdate`: fetch, show the pending changes
      (log and diff per plugin) in a buffer, apply on `:write`, discard on
      close; `:packdel`; `pack_get` lists plugins with state and pending
      revision. `PackChangedPre` and `PackChanged` events (install, update,
      delete) let a plugin run a build step.
- [ ] **Compilation:** a package's `lib/` is compiled in its own
      namespace prefix check (modules must sit under the plugin's top
      module), with the compile cache of 6.1. Compile errors are reported
      per plugin and never stop startup.
- [ ] **Dependencies on Elixir libraries:** a plugin may vendor code in
      its repository; fetching from Hex is intentionally not offered yet.
- [ ] **Supervision:** each plugin gets a supervisor under
      `VimScenic.Plugins`. Processes, timers, jobs, autocommands, keymaps,
      commands, namespaces and highlights it creates are recorded against
      it, so disabling or reloading a plugin removes everything it added.
      A plugin that crashes repeatedly is stopped and named in a message;
      the editor carries on.
- [ ] **Loading on demand:** helpers that define a stub command, key or
      event and load the plugin on first use (what lazy-loading managers
      do), plus `:packadd` for `opt` plugins.
- [ ] **No sandbox:** a plugin runs with the user's privileges, as in
      Neovim; the docs say so, and installs show the URL and commit.
- [ ] **`:checkhealth`** reports each plugin's state (8.4), and a plugin
      can add its own checks.

## 6.9 Remote control

Neovim is a server with a msgpack-RPC API and remote UIs. VimScenic's
window and editor are one program, so remote UIs are excluded; controlling
a running editor is kept.

- [ ] **A socket per instance** (`--listen {addr}`, `v:servername`,
      `serverstart`, `serverlist`, `serverstop`), Unix socket by default.
- [ ] **From the shell:** `vimscenic --server {addr} --remote file…`
      (open in the running instance), `--remote-tab`, `--remote-silent`,
      `--remote-wait` (return when the buffer is closed: usable as
      `$EDITOR` and `$GIT_EDITOR`), `--remote-send {keys}`,
      `--remote-expr {elixir}`.
- [ ] **The protocol** is JSON-RPC over the socket exposing the API of
      6.3 by name, with requests, responses and notifications
      (`rpcrequest`, `rpcnotify` equivalents; `RemoteReply`). It is not
      msgpack-RPC and Neovim clients do not connect; that compatibility is
      an intentional exclusion.
- [ ] **Trust:** the socket is owner-only; a TCP address requires a token.
- [ ] `scenic_mcp`, used by the tests today, stays a development tool and
      is not this.

## 6.10 Bundled plugins moved out of the core

Neovim ships plugins in the box (`runtime/plugin`, `pack/dist/opt`).
VimScenic's own extras move to the same footing, which also proves the
platform. Each keeps its commands and tests.

- [ ] **Git differ** (`:Changes [REF]`, the changed-files tree, `]F` `[F`):
      a plugin on diff mode (7.6), jobs (6.6), a `nofile` buffer and
      decorations. The two-pane comparison itself is core diff mode.
- [ ] **File tree** (`:Tree`, `:Reveal`): merges with Neovim's directory
      browser (7.9); the tree view is the plugin.
- [ ] **Pickers and command bar** (`Alt-x`, `:Files`, `:Pick`,
      `:LiveGrep`): a plugin that also registers as `ui.select`.
- [ ] **Project replace with preview** (`:Replace`, `:Apply`): a plugin on
      quickfix (5.6).
- [ ] **Menu bar defaults:** the seven menus become `:menu` definitions in
      a shipped `plugin/menus.exs` (2.5); the bar itself is the editor's
      rendering of `:menu`.
- [ ] **The semantic layer** (`VimScenic.Semantic`) stays in the core: it
      is how tests and tools see the window.
- [ ] After this step `lib/vim_scenic` contains no Git code and no picker
      code, and `mix test` passes with `--noplugin`.
