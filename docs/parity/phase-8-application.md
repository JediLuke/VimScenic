# Phase 8: The application around the editor

Starting up, the window itself, speed limits, and the commands that report
on the editor's own health.

[Back to the plan](README.md)

## 8.1 Startup and command-line arguments

Today: `bin/vimscenic [file | directory]…`, extra files opening in splits.

- [ ] **File arguments:** `file…` fills the argument list (3.3) and opens
      the first; `-o[N]`, `-O[N]`, `-p[N]` open in horizontal splits,
      vertical splits or tab pages; `+[N]`, `+/{pat}`, `+{cmd}`,
      `-c {cmd}` (up to ten), `--cmd {cmd}` (before the config); `-` reads
      standard input into a buffer; `--` ends the options.
- [ ] **Modes:** `-d` diff mode (7.6); `-R` read-only; `-M` not
      modifiable; `-m` no writing; `-b` binary; `-n` no swap file; `-r`
      list or recover swap files (5.2); `-q [errorfile]` (5.6);
      `-t {tag}` (5.8); `-S [session]` (5.5); `-s {scriptin}` (keys from a
      file); `-w`/`-W {scriptout}` (record keys typed).
- [ ] **Config selection:** `-u {file}`, `-u NONE`, `-u NORC`, `--clean`
      (no config, no user plugins, default paths), `--noplugin`,
      `-i {shada}`, `-i NONE`, `$VIM_SCENIC_APPNAME` (another config and
      data directory name), the XDG directories (`stdpath` equivalents:
      config, data, state, cache, log, run).
- [ ] **Scripted and headless runs:** `--headless` (no window; used by
      tests and scripts), `-l {script.exs} [args]` (run a script and
      exit, arguments in `argv`), `-es` (silent mode: standard input is
      read and run as Ex commands), `-Es` (silent mode: standard input is
      read as text into buffer 1, commands come from `-c` and `+`), both
      without a window, without ShaDa and with prompts dismissed; exit
      codes, `:cquit N`; `stdioopen` for a script that talks on standard
      input and output.
- [ ] **Remote flags** (6.9): `--listen`, `--server`, `--remote…`.
- [ ] **Information:** `--version`, `--help`, `--startuptime {file}`
      (a timed log of the startup sequence), `-V[N][file]` (verbose),
      `-D` excluded (Vimscript debugger).
- [ ] **Events and values:** `VimEnter`, `VimLeavePre`, `VimLeave`,
      `ExitPre`, `QuitPre`, `StdinReadPre`, `StdinReadPost`, `Signal`,
      `v:argv`, `v:progname`, `v:exiting`, `v:exitreason`, `v:startreason`,
      `v:vim_did_enter`.
- [ ] **Exiting:** prompts for unsaved buffers (unless forced), ShaDa
      written, swap files removed, jobs stopped, a clean exit on SIGTERM
      and SIGHUP (preserving swap files).
- [ ] **A release build:** `mix release` produces one runnable directory
      so users need not have Elixir installed; `bin/vimscenic` remains
      for development.

## 8.2 The window: fonts, cursor, clipboard

VimScenic is its own GUI, which base Neovim is not; these are the options
and behaviours Neovim defines for GUIs.

- [ ] **`'guifont'`** (name and size, `:h` height, with fallbacks and
      `'guifontwide'`), **`'linespace'`**; changing them re-measures the
      cell and re-lays the window. Bold and italic faces; ligatures off.
- [ ] **`'guicursor'`:** per mode (`n v c i r o ci cr sm t`) a shape
      (block, vertical bar, horizontal bar with a percentage), blink
      timings (`blinkwait`, `blinkon`, `blinkoff`), and highlight groups;
      a dimmed cursor under an unfocused float (0.13).
- [ ] **`'columns'`, `'lines'`** readable and settable (resizing the
      window); `VimResized`; the window remembers size and position
      between runs; full screen.
- [ ] **`'title'`** sets the OS window title (4.6); an application icon.
- [ ] **Clipboard:** `"+` and `"*` through the system (exists for `"+`),
      primary selection on X11 and Wayland, large contents without
      blocking, `g:clipboard` to supply custom copy and paste functions.
- [ ] **Focus:** `FocusGained`, `FocusLost`; `'autoread'` checks on focus.
- [ ] **Drag and drop** a file onto the window opens it.
- [ ] **Paste as paste:** text pasted from the system arrives as one
      paste (not as typed keys), so it is one undo step and triggers no
      mappings or auto-indent.
- [ ] **`Ctrl-Z`, `:suspend`, `:stop`** minimise the window (adapted:
      there is no shell to return to); `VimSuspend`, `VimResume`.
- [ ] **High-DPI scaling** and a zoom command (font size up and down).
- [ ] **Scrollbars** (a step beyond Neovim, whose own interface cannot
      draw them): a vertical scrollbar per window whose thumb shows the
      visible fraction of the buffer, draggable, with a click in the
      trough paging; a horizontal one when `'wrap'` is off. Switched by
      `'guioptions'` `r` `l` `R` `L` `b`, as in Vim's GUI.
- [ ] **A toolbar** (likewise): the items of the `ToolBar` menu (2.5) as a
      row of buttons with icons and tooltips, switched by `'guioptions'`
      `T`.
- [ ] **`'guioptions'`** honoured for what VimScenic draws: `m` (menu
      bar), `T` (toolbar), `r l R L b` (scrollbars), `e` (tab line); the
      other flags are accepted and ignored.
- [ ] **Accepted and ignored:** `'browsedir'`, `'winaltkeys'`,
      `'mousehide'` where the platform cannot do it.

## 8.3 Performance limits

Measured, with a budget each, in the existing benchmark suite.

- [ ] **Large files:** opening, scrolling and editing a 1 GB file and a
      file with one 100 MB line stay within today's budgets after
      wrapping, folds, decorations and syntax trees are added.
- [ ] **Many decorations:** 100,000 extmarks in a buffer; redraw cost
      depends on what is on screen.
- [ ] **Regex safety:** `'redrawtime'` stops slow pattern highlighting and
      says so; `'maxmempattern'`; `'synmaxcol'`.
- [ ] **`:g` and `:sort`** on a million lines in seconds, interruptible.
- [ ] **Startup:** under 100 ms to first frame with an empty config; the
      compile cache (6.1) keeps a config with thirty plugins under 300 ms.
- [ ] **`'lazyredraw'`** (no redraw while a macro runs), `'redrawdebug'`
      and `'writedelay'` accepted.
- [ ] **Input latency:** a key to its frame under 8 ms at the 99th
      percentile in a 10,000-line file with a language server attached.

## 8.4 Health, version, logs, restart

- [ ] **`:checkhealth [name…]`:** runs checks and writes a report buffer:
      the configuration (options set that do nothing yet, deprecated
      calls), the runtime (versions of Erlang, Elixir, Scenic, the driver;
      fonts; clipboard tool), performance (file watchers), language
      servers (`vim.lsp`: clients, roots, capabilities, the log), syntax
      trees (parsers and queries found), plugins (state, errors), and any
      check a plugin registers (`API.Health.start/ok/warn/error/info`).
- [ ] **`:version`** (exists) lists the build, the Neovim version this
      parity table tracks, and the features present; `has?/1`.
- [ ] **`:intro`** and the start screen when no file is given
      (`'shortmess'` `I` turns it off).
- [ ] **`:log`** opens the log files; `:messages` (2.6); `:uptime`.
- [ ] **`:restart`** and `ZR`: start a fresh editor in place, restoring
      the session (windows, buffers, cursors) unless `!`; `v:startreason`.
- [ ] **Crash handling** as today (workspace takeover, document loss
      reported), plus swap-file recovery (5.2) when the whole VM dies.
- [ ] **Deprecation notices** for our own API (`API.deprecate/3`), shown
      once and listed by `:checkhealth`.
