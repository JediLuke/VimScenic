# The plan: VimScenic to base Neovim

VimScenic is a Vim clone on Scenic, in Elixir. The goal of this plan is for
VimScenic itself to be **functionally equivalent to base Neovim**: Neovim
as installed, with no third-party plugins. Look, feel and keys are Vim's.
The one deliberate difference is the scripting language: Neovim is scripted
in Lua and Vimscript, VimScenic in Elixir.

"Base Neovim" here means **Neovim v0.13.0** (the release of 2026-12-09),
pinned in [NVIM_VERSION](NVIM_VERSION). Its reference documentation is the
definition of done.

This directory is the checklist.

| File | What it is |
|---|---|
| this file | scope, decisions, exclusions, what exists, the order of work, how the list was checked |
| `phase-0` … `phase-8` | the implementation guide: every step, with what to build |
| [keys.md](keys.md) | every key of every mode in Neovim's index, with its status and step |
| [ex-commands.md](ex-commands.md) | every Ex command |
| [options.md](options.md) | every option |
| [events.md](events.md) | every autocommand event |
| [api.md](api.md) | every API function |
| [functions.md](functions.md) | every Vimscript built-in function: Elixir's library, or API |
| [lua-api.md](lua-api.md) | every function of Neovim's Lua modules, and what provides it |
| [behaviours-phase-0](behaviours-phase-0.md) … [8](behaviours-phase-8.md) | every documented behaviour, step by step, as a checklist (3,180 lines) |
| [behaviours-excluded.md](behaviours-excluded.md) | the behaviours that fall under an exclusion, each with its reason |
| [progress.md](progress.md) | counts per table and per step |
| [VERIFICATION.md](VERIFICATION.md) | how this list was checked against Neovim, and what the check found |

The seven tables are generated (`python3 scripts/parity/render.py`) from
Neovim's own documentation, so they cannot leave an entry out: the script
fails if any key, command, option, event or function has no step, no
adaptation and no stated exclusion.

**Platforms:** Linux and macOS, where Scenic's local driver runs.

## Decisions

1. **Patterns are Vim's.** `/`, `:s`, `:g` and every pattern option take
   Vim's regular-expression syntax, translated for Elixir's regex engine
   (step 0.5, which is built: `/`, `?`, `*`, `#` and `:s` take it).
2. **Scripting is Elixir.** `init.exs` and `.exs` files for configuration;
   compiled Elixir packages for plugins. There is no Lua and no Vimscript
   engine.
3. **Plugins are fetched from Git,** with a lock file (step 6.8). Hex is
   not used for now.
4. **VimScenic is its own window.** It does not run in a terminal and does
   not serve remote user interfaces.
5. **A little further than Neovim where a GUI allows.** Scrollbars, a
   toolbar and sign icons, which Vim's GUI documentation describes and
   Neovim's own interface cannot draw, are in scope (steps 2.5, 6.4, 8.2).
6. **Everything is documented in the program.** Writing the help for a
   feature is part of building it, and a test enforces it (steps 0.1,
   7.8). VimScenic's own commands whose names collide with Vim's take
   names that start with an uppercase letter, Vim's rule for commands
   that are not built in.
7. **The diff view is core, the Git part is a plugin.** Comparing two
   buffers side by side is Vim's diff mode (step 7.6). Listing the files
   that changed against a commit moves out to a bundled plugin (step
   6.10), as do the file tree, the pickers, the command bar and project
   replace. Neovim ships plugins in the box the same way.

## Intentionally excluded

These parts of base Neovim are left out on purpose. Each excluded row in
the tables carries its reason; this is the list of reasons.

| Excluded | Why | What stands in for it |
|---|---|---|
| The Lua engine, `:lua`, the Lua standard library | Scripting is Elixir | `:elixir`, `:exdo`, `:exfile`; Elixir's library (steps 2.7, 6.7) |
| Vimscript as a language: `:if`, `:for`, `:while`, `:function`, `:let`, `:try` and the rest of its control flow; its debugger and profiler; about 450 built-in functions | Scripting is Elixir | `.exs` scripts; the editor functions among them become API (step 6.3). Ex commands that take an expression (`:echo`, `:execute`, `"=`, `\=`) take an Elixir one |
| Lua and Vimscript plugins | They need those engines | Plugins are written in Elixir. A guide to porting ships (step 6.7) |
| Python, Ruby, Perl and Node hosts (`:python`, `:ruby`, `:perl`, providers), remote plugins | Other-language hosts | none |
| The terminal user interface: terminfo, `'term'`, `'termguicolors'`, terminal key codes, OSC 52 clipboard through a host terminal | VimScenic draws its own window | the window (step 8.2) |
| Remote user interfaces and the msgpack-RPC protocol: `--embed`, `nvim_ui_attach`, `:detach`, `:connect`, UI events | The window and the editor are one program | a JSON-RPC socket for remote control (step 6.9) |
| Neovim's several hundred regex syntax files and the full `:syntax` language | Colouring comes from lexers and syntax trees | Makeup lexers, tree-sitter (steps 4.7, 7.1); a reduced `:syntax` |
| Neovim's help text | It describes Neovim | VimScenic's own manual in the same format with the same tags (step 7.8) |
| Right-to-left editing and Arabic shaping (`'rightleft'`, `'arabic'`, `'revins'`) | Not planned | none |
| Translated messages and menus (`:language`, `'langmenu'`) | Not planned | none |
| Vim's binary file formats: `.swp`, `.spl`, undo files, ShaDa | Our own formats do the same jobs | steps 5.2, 5.3, 5.4, 7.7 |
| `netrw`, `termdebug`, `swapmouse`, `old-zip`, `rplugin` | Optional or replaced in Neovim itself, or tied to Vimscript | the directory browser (step 7.9) |
| Neovim's per-language runtime files: file-type plugins, indent scripts and compiler definitions for several hundred languages, with their settings and commands | They are Vimscript and Lua | VimScenic ships its own for the languages it supports (Elixir, EEx and HEEx, Erlang, Markdown, JSON, C, JavaScript, Lua, shell, Git files, help), in a documented format (steps 1.12, 4.7, 5.7); others come as plugins |
| Private API functions (`nvim__*`) and names Neovim has deprecated in its API | Unstable, or on their way out | The current names. Deprecated option, event and command names that 0.13 still accepts are kept (steps 0.2, 6.2) |
| Vimscript's test helpers (`assert_*`, `test_*`) and calls into C libraries (`libcall`) | Tied to Vimscript | ExUnit and the oracle (step 0.1); a NIF or a port |
| File dialogs | Neovim has none either | `:browse oldfiles` is a pick list and `:browse edit` opens the directory browser, as in Neovim (steps 5.4, 7.9) |
| Detached top-level windows (`CTRL-W ge`) and tear-off menus | VimScenic is one window for now | none |
| `less.sh` and the other Vimscript macros shipped with Neovim | Vimscript | none |
| WebAssembly: tree-sitter parsers compiled to WASM, building the editor for a browser | Optional build features of Neovim | Native parsers (step 7.1) |
| Windows-only behaviour (path rules, the pseudo-console) | No Scenic driver for Windows today | Deferred, not refused |
| Fetching plugins from Hex | Decided: Git only for now | Git (step 6.8) |

Everything else in base Neovim is in scope. Neovim's documented fixed
limits (path length, mapping length, option string length, display width)
are met or exceeded, never lowered.

## What VimScenic has today

The tables mark each entry `done`, `partial` or `to do`;
[progress.md](progress.md) has the counts. In short:

- **Editing grammar:** Normal, Insert, Visual and Visual-line modes;
  counts, registers (unnamed, named, black hole, clipboard), most motions,
  the operators `d c y > < gu gU g~`, text objects for words, quotes,
  brackets and paragraphs, `.`, linear undo and redo, `/ ? n N * #`.
- **Command line:** about 45 commands (files, buffers, windows, `:s` with
  ranges, `:set` for six options, `:noh`, `:reg`), history, completion of
  command and file names.
- **Windows and buffers:** splits, focus by direction, close, only; a
  buffer list; one cursor per window on a shared buffer.
- **Display:** line numbers, colouring for five languages, search
  highlight, a status line per window, mouse click and wheel.
- **Files:** UTF-8 files, saved with conflict detection, watched on disk.
- **Scripting:** `init.exs`, `:eval`, `:source`, a 22-function API, named
  commands, data-driven keymaps.

VimScenic also has things base Neovim does not, which stay (most as
bundled plugins after step 6.10):

- a menu bar that shows every command with its keys;
- a command bar (`Alt-x`) and fuzzy pickers for files, buffers and lines;
- project-wide search and a previewed project-wide replace;
- a Git differ: the files changed against a commit, side by side;
- a file tree in a dock;
- a semantic description of the window for tests and tools;
- crash containment: the workspace, each document and each view restart
  on their own.

## Order of work

Nine phases. Within a phase the steps are in a workable order; "needs"
lines in the steps name what must come first.

| Phase | Steps | What it gives |
|---|---|---|
| [0 Foundations](phase-0-foundations.md) | 0.1–0.6 | An oracle that checks us against real Neovim; options with scopes; handles; the event bus; Vim regex; the key and timeout model |
| [1 The editing grammar](phase-1-grammar.md) | 1.1–1.16 | Every key of Normal, Visual, Insert and Replace mode: registers, marks, jumps, macros, block and Select mode, formatting, indenting, the undo tree, search, multiple cursors |
| [2 The command line and Ex](phase-2-command-line.md) | 2.1–2.8 | The full Ex parser, the editing commands, command-line editing and completion, `:set`, mappings, user commands, `:menu`, messages, scripting commands, the shell |
| [3 Windows, buffers, tab pages](phase-3-windows-buffers-tabs.md) | 3.1–3.5 | All window commands, buffer kinds, the argument list, tab pages, `gf` and include search |
| [4 Display](phase-4-display.md) | 4.1–4.9 | Wrapping, the columns beside the text, wide characters, folding, highlight groups and colour schemes, status and tab lines, file types, floats and the popup menu, the mouse |
| [5 Files, persistence, lists](phase-5-files-persistence-lists.md) | 5.1–5.9 | Encodings and line endings, swap files, persistent undo, ShaDa, sessions, quickfix, `:make` and `:grep`, tags, modelines and trust |
| [6 The plugin platform](phase-6-plugin-platform.md) | 6.1–6.10 | Runtime directories, autocommands, the editor API, decorations, floating windows, processes, the library map, packages from Git, remote control, our extras moved out as plugins |
| [7 Built-in subsystems](phase-7-built-in-subsystems.md) | 7.1–7.9 | Syntax trees, the language-server client, diagnostics, completion and snippets, the terminal, diff mode, spelling, help, the plugins in the box |
| [8 The application](phase-8-application.md) | 8.1–8.4 | Command-line arguments, fonts and cursor, performance budgets, health checks and restart |

Why this order: phase 0 exists so that nothing built later has to be
taken apart. Phases 1 to 5 are Vim proper and are testable against the
oracle key for key. Phase 6 comes after them because the API has to expose
the options, windows, buffers and events those phases create; its event
bus and option registry are in phase 0 so each earlier step can announce
itself as it is built. Phase 7 is written on the platform of phase 6, the
way Neovim writes these subsystems on its own API.

After this plan: a separate repository of Elixir plugins and configuration
that brings VimScenic to the standard of a heavily customised Neovim
setup. The [Roadmap](../../README.md#roadmap) in the main README lists
those features; they are not part of base Neovim and not part of this
plan.

## How each step is done

1. Read the step's section of Neovim's manual; the tables link each entry
   to its step.
2. Write the oracle cases (step 0.1) or, for what the oracle cannot see
   (drawing, windows, files), spex scenarios against the real window.
3. Build it in the pure core where it can be pure.
4. Set the entries to `have` in `scripts/parity/have.json`, run
   `python3 scripts/parity/render.py`, and tick the step's boxes.
5. Write the help text for it (step 7.8 collects these).

A box in a phase file is ticked only when its behaviour is tested. An
entry is `partial`, with the difference written down, rather than `done`
when it differs from Neovim in a way a user could notice.

## How this list was checked

See [VERIFICATION.md](VERIFICATION.md).
