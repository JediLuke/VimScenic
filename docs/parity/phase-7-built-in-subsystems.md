# Phase 7: The big built-in subsystems

Base Neovim includes a syntax-tree engine, a language-server client, a
diagnostics framework, completion, a terminal emulator, diff mode, spell
checking, a help system and a handful of plugins in the box. None of these
exist in VimScenic yet, except a two-pane diff view inside the Git differ.
They are built on the platform of phase 6, as Neovim builds them on its
Lua API.

[Back to the plan](README.md)

## 7.1 Syntax trees

- [ ] **Tree-sitter itself** through a NIF binding to the C library
      (parsers are C; there is no pure-Elixir route). The NIF is small:
      load a grammar, parse and re-parse with edits, walk nodes, run
      queries. It runs on a dirty scheduler and never blocks the workspace.
      A crash-safety note goes in the docs: a NIF fault takes the VM down,
      which is why 5.2 (swap files) comes first.
- [ ] **Parsers in the box,** as Neovim bundles C, Lua, Markdown, Markdown
      inline, query, Vim, Vimdoc and diff: VimScenic bundles those plus
      Elixir, HEEx, EEx and Erlang. Others install as `parser/{lang}.so`
      on the runtime path; ABI version checked.
- [ ] **One tree per buffer and language, kept current:** each edit record
      (0.3) is applied to the tree and re-parsed incrementally, off the
      workspace's process, with a time budget; a pane draws with the last
      finished tree.
- [ ] **Language injections:** a buffer parsed by several grammars
      (HEEx in `~H`, code blocks in Markdown, regex in strings), from
      `injections.scm` queries, with combined and per-range children.
- [ ] **Queries:** the S-expression language with captures, predicates
      (`#eq? #match? #lua-match?`→`#pattern?`, `#contains? #any-of?
      #has-ancestor? #has-parent?` and their `not-`/`any-` forms) and
      directives (`#set! #offset! #gsub! #trim!`), `; inherits:` and
      `; extends`, user-defined predicates and directives in Elixir;
      files `queries/{lang}/{highlights,injections,folds,locals}.scm`.
- [ ] **Highlighting** from `highlights.scm`: captures map to `@capture`
      highlight groups (4.5) with fallbacks (`@keyword.function` →
      `@keyword`), `priority`, `conceal` (and `@noconceal`), `@spell` /
      `@nospell`, `url`; replaces the lexer for languages that have a
      parser; started per buffer by `treesitter.start/2` (the file-type
      plugins shipped call it).
- [ ] **Folds** (`foldexpr`), **text objects and motions by node:**
      `an` `in` (grow and shrink the selection by node), `]n` `[n` (next
      and previous sibling), Visual `]N` `[N` (extend to a sibling),
      `treesitter.select/1` (0.13).
- [ ] **API:** get a parser, parse (sync or async with a callback), the
      language tree and its children, node at a position, node text,
      ranges, is-ancestor, captures at a position or over a range,
      iterate captures and matches of a query, register a language for a
      file type, the `TSNode`/`TSTree`/`TSQuery` operations.
- [ ] **The rest of the API:** a parser from an explicit path and symbol
      name; a parser over a string; parse a given range, the root only or
      everything; validity, invalidate, destroy; language introspection
      and the supported ABI range; callbacks on bytes changed, tree
      changed, child added or removed and detach, each with a way to
      unregister; get, set and list the query files of a language; parse
      a query from text; injection properties (`injection.language`,
      `.filename`, `.self`, `.parent`, `.include-children`, `.combined`);
      per-language capture groups (`@comment.lua`); line-level conceal.
- [ ] **For query files:** a linter that reports mistakes as diagnostics
      and omni completion of node and capture names.
- [ ] WebAssembly parsers are intentionally excluded (an optional build
      feature of Neovim).
- [ ] **Tools:** `:InspectTree` (the tree in a window, following the
      cursor), `:EditQuery` (try a query live), `:Inspect` and
      `inspect_pos` (which captures, extmarks and semantic tokens apply
      under the cursor or over a range).
- [ ] **Indent for Elixir** from the tree (1.12).

**Where:** `c_src/` and a thin `VimScenic.Treesitter` adapter; pure query
handling stays out of `Core` (it needs the NIF) in `runtime/treesitter/`.

## 7.2 Language server client

- [ ] **Transport and lifecycle:** JSON-RPC over stdio, TCP or a pipe;
      `initialize` with capabilities; `shutdown`/`exit`; restart; a client
      per (config, root directory), reused across buffers; workspace
      folders; `reuse_client` predicate.
- [ ] **Configuration as in Neovim 0.11+:** `lsp.config(name, opts)`
      merges with files `lsp/{name}.exs` on the runtime path and the `*`
      defaults; `lsp.enable(name)` starts the server when a buffer of one
      of its `filetypes` opens and a `root_markers` entry is found (or
      `root_dir` function); `cmd`, `settings`, `init_options`,
      `capabilities`, `on_init`, `on_attach`, `on_exit`, `handlers`,
      `before_init`, `offset_encoding`. A config for Expert (Elixir) ships
      but is not enabled by default.
- [ ] **`:lsp`** (`enable`, `disable`, `restart`, `stop`),
      `:checkhealth vim.lsp`, a log file with levels.
- [ ] **Document sync:** `didOpen`, `didChange` (incremental, from the
      edit records of 0.3; position encodings UTF-8/16/32), `willSave`,
      `willSaveWaitUntil`, `didSave`, `didClose`; file operations and
      `didChangeWatchedFiles`, `didChangeConfiguration`,
      `workspace/configuration`, `workspace/applyEdit` (with resource
      operations: create, rename, delete), `window/showMessage`,
      `showMessageRequest`, `showDocument`, `workDoneProgress`.
- [ ] **Requests a user makes** (`lsp.buf.*`): hover, signature help,
      definition, declaration, type definition, implementation
      (following `'switchbuf'`, with one result or a list into quickfix or
      a custom handler), references, document symbols, workspace symbols,
      rename (with `prepareRename`), code action (filtered, applied or
      listed through `ui.select`), format and range format (sync or
      async, per-client timeout), document highlight and clear,
      incoming and outgoing calls, type hierarchy, selection range,
      add/remove/list workspace folders.
- [ ] **Features that run by themselves:** diagnostics (push and pull,
      into 7.3), completion (7.4), inlay hints, semantic tokens (as
      `@lsp.type.*` highlights with priorities; `LspTokenUpdate`), code
      lens (display, refresh, run), folding ranges (`lsp.foldexpr`,
      `foldtext`, refresh), document colour (colours shown inline),
      inline completion (ghost text), linked editing ranges, on-type
      formatting, document links (`gx`).
- [ ] **Defaults set when a client attaches,** if the option is unset:
      `'omnifunc'`, `'tagfunc'` (so `Ctrl-]` goes to the definition),
      `'formatexpr'` (so `gq` formats through the server), `K` for hover.
      **Global default mappings:** `grn` rename, `gra` code action, `grr`
      references, `gri` implementation, `grt` type definition, `grx` run
      code lens, `gO` document symbols, `Ctrl-S` in Insert for signature
      help, `an`/`in` falling back to selection range.
- [ ] **Events:** `LspAttach`, `LspDetach`, `LspNotify`, `LspProgress`,
      `LspRequest`, `LspTokenUpdate`.
- [ ] **Utilities plugins use:** apply text edits and workspace edits,
      convert positions and ranges with the client's encoding, make
      position/range params, open a float with Markdown content (stylised:
      code blocks coloured, links concealed), jump to a location, locations
      to quickfix items, symbols to items.
- [ ] **Dynamic registration** of capabilities where Neovim supports it.
- [ ] **The client as an object scripts use:** list and fetch clients
      (by id, name, buffer, method); whether a buffer is attached;
      `request`, `request_sync`, `notify`, `cancel_request` on a client,
      and buffer-wide `request_all`; `supports_method`; the client's
      readable state (server and dynamic capabilities, attached buffers,
      requests in flight, progress ring, root, workspace folders,
      settings); `exec_cmd` and the client-side command registry (global
      and per client); `stop` with force and a timeout at exit;
      `lsp.status()`.
- [ ] **Configs as data:** read back, replace, list (`get_configs`),
      `is_enabled`; merge order `*`, then `lsp/`, then `after/lsp/`, then
      code, with lists replaced not merged; `root_markers` with priority
      groups; `workspace_required`; `cmd` as a function (an in-process
      server written in Elixir, or a custom transport); `cmd_cwd`,
      `cmd_env`, `detached`; `trace`; `on_error`; `get_language_id`;
      direct `lsp.start`.
- [ ] **Handlers:** four levels of override (per call, per client, per
      config, global) and their priority; the document version in the
      handler context so stale replies are dropped; JSON `null` kept
      distinct from an absent field (a tagged value, since a map lookup
      gives `nil` for both); the protocol's constants and error codes
      exposed both ways.
- [ ] **More requests:** colour presentations, workspace diagnostics,
      range-only and multi-line semantic tokens, pull-diagnostic details
      (previous result id, related documents, refresh).
- [ ] Each client is a process under the plugin supervisor tree; a server
      that dies is restarted with back-off and reported.

**Where:** `lib/vim_scenic/lsp/` (client, protocol, sync, handlers), on
6.3–6.6.

## 7.3 Diagnostics

- [ ] **A store** of diagnostics per buffer and namespace: range, severity
      (error, warn, info, hint), message, source, code, user data.
      `diagnostic.set`, `get`, `reset`, `count`, `enable`/`is_enabled`,
      `hide`, `show`, per buffer and per namespace.
- [ ] **Display, each switchable in `diagnostic.config`:** underline;
      virtual text at the end of the line (with source, prefix, spacing,
      current-line-only); virtual lines below (with overflow, 0.13);
      signs with per-severity text and line highlights; a floating window
      (scope `cursor`/`line`/`buffer`, header, source, prefix, border);
      `severity_sort`; `update_in_insert`; a jump setting. Drawn with
      decorations (6.4) in the `Diagnostic…` highlight groups.
- [ ] **Moving:** `jump({count, severity, float})`; default mappings
      `]d` `[d` (next and previous), `]D` `[D` (last and first),
      `Ctrl-W d` (float under the cursor).
- [ ] **Into lists:** `setqflist`, `setloclist`, `toqflist`, `fromqflist`.
- [ ] **Details that are easy to miss:** severity filters as one level, a
      minimum and maximum, or a list, accepted everywhere; config
      precedence (per call, then namespace, then global), each display
      option as off, on, a table or a function; virtual text off by
      default; `current_line` for virtual text and lines; sign priority
      raised by severity under `severity_sort`; deprecated and
      unnecessary code styled by the underline handler; related
      information in the float with `gf` to follow it; `get_next` and
      `get_prev` without moving; list namespaces and their metadata;
      `setqflist` reusing the list with the same title.
- [ ] **`diagnostic.status()`** for the status line (Neovim's default
      status line shows it); `match` to parse a message by pattern;
      custom handlers (`diagnostic.handlers`); **`DiagnosticChanged`**.
- [ ] Anything may publish diagnostics, not only language servers:
      `:make` output, a linter plugin.

## 7.4 Completion and snippets

- [ ] **Insert-mode completion,** all sub-modes of `Ctrl-X`: whole lines
      (`Ctrl-L`), keywords in this buffer (`Ctrl-N`/`Ctrl-P`), in
      `'complete'` sources (other buffers, windows, unloaded buffers,
      tags, includes, dictionary, thesaurus, functions `F{func}`),
      `Ctrl-K` dictionary, `Ctrl-T` thesaurus, `Ctrl-I` included files,
      `Ctrl-]` tags, `Ctrl-F` file names (with `'path'` under `pathopt`),
      `Ctrl-D` definitions, `Ctrl-V` Ex command line, `Ctrl-U`
      `'completefunc'`, `Ctrl-O` `'omnifunc'`, `Ctrl-R` registers, `s`
      spelling, `Ctrl-Z` stop; `Ctrl-E` and `Ctrl-Y` to cancel or accept;
      `Ctrl-X Ctrl-E`/`Ctrl-Y` scroll.
- [ ] **The popup menu** (4.8) with `'completeopt'` (`menu`, `menuone`,
      `longest`, `preview`, `popup`, `noinsert`, `noselect`, `fuzzy`,
      `nosort`, `preinsert`, `preselect`, `pathopt`), `'completeitemalign'`,
      `'pumheight'`; items with word, abbreviation, menu, info, kind,
      `icase`, `dup`, `empty`, user data, highlight groups, `commit_chars`
      (0.13); `'infercase'`; `'completeslash'`; `'completetimeout'`.
- [ ] **`'autocomplete'`** (0.12): the menu appears as you type, with
      `'autocompletedelay'` and `'autocompletetimeout'`.
- [ ] **`complete()`-driven completion** from a script; `complete_info`,
      `pumvisible`; events `CompleteChanged`, `CompleteDonePre`,
      `CompleteDone`, `TextChangedP`.
- [ ] **LSP completion** (`lsp.completion.enable` with `autotrigger`,
      trigger characters, `convert`): items from the server, resolved for
      documentation, with text edits, additional edits (auto-import),
      snippet expansion, `preselect`, commit characters, `applyKind`;
      `lsp.completion.get`.
- [ ] **Command-line completion popup** (2.3) shares the menu.
- [ ] **Snippets** (`snippet.expand`, `jump`, `active`, `stop`): the LSP
      snippet grammar — tab stops, placeholders, choices, variables,
      nested snippets (0.13), transforms; `<Tab>` and `<S-Tab>` jump while
      a snippet is active; the tab stop being edited is shown.
- [ ] **Inline completion** (ghost text from a server), accepted whole or
      in part.

## 7.5 Terminal

The largest single item: a terminal emulator inside a buffer.

- [ ] **A VT emulator** in Elixir (pure, in `Core`: a state machine from
      bytes to a grid of cells with attributes): cursor movement, erase,
      insert and delete, scroll regions, alternate screen, SGR colours
      (16, 256, true colour) and attributes, tab stops, wrap, title
      (OSC 0/2), modes (application cursor keys, bracketed paste, mouse
      reporting 1000/1002/1003/1006, focus reporting), device status
      replies. Tested against `vttest` recordings and against Neovim's
      terminal for the same byte streams.
- [ ] **A pseudo-terminal** for the child: OTP has no PTY, so a small
      port program (`priv/pty`, C) opens one and relays bytes and
      window-size changes. Shipped pre-built for Linux and macOS, built
      from source otherwise.
- [ ] **`:terminal [cmd]`**, `jobstart(cmd, term: true)`, `open_term`
      (a terminal fed by a script, no process): the grid is a buffer
      (`'buftype'=terminal`), with `'scrollback'` lines of history that
      Normal mode can move, search and yank in.
- [ ] **Terminal mode:** keys go to the job; `Ctrl-\ Ctrl-N` to Normal
      mode; `Ctrl-\ Ctrl-O` for one command; `:tmap` mappings; `i`, `a`
      return; pasting (`p`, `"+p`, the mouse) sends text to the job with
      bracketed paste and `'termpastefilter'`.
- [ ] **Resizing** the window resizes the job's terminal; the cursor
      shape and visibility follow the job; the job's title becomes
      `b:term_title`.
- [ ] **OSC sequences Neovim handles:** OSC 7 (directory), OSC 8
      (hyperlinks, as `url` decorations), OSC 52 (clipboard, through
      `TermRequest`), OSC 133 (prompt marks; `[[` and `]]` jump between
      prompts); unknown requests raise `TermRequest` for plugins.
- [ ] **Events:** `TermOpen`, `TermEnter`, `TermLeave`, `TermClose` (with
      the exit status), `TermRequest`, `TextChangedT`.
- [ ] **Process state shown without touching the buffer:** `[Process
      exited N]` as virtual text and the exit code in the status line; a
      suspended job shows `[Process suspended]` and resumes on a key; a
      `:terminal` with no argument closes on a clean shell exit. These,
      the colour-query replies (OSC 10/11) and the prompt marks are
      default autocommands in the `nvim.terminal` group, so a user can
      remove them.
- [ ] **Terminal buffers are their own kind:** named
      `term://{cwd}//{pid}:{cmd}` (a session restores one by running the
      command again); number, sign and fold columns off; the view follows
      the output only while the cursor is on the last line; text cannot
      be changed by editing commands; hidden, not wiped, when its window
      closes; some window options are forced while in Terminal mode; the
      mouse acts on the buffer unless the job asked for mouse reports; no
      cursor when unfocused; the bell honours `'belloff'`.
- [ ] **More of the emulator:** scrollback reflowed on resize; CSI 3 J
      (clear scrollback); synchronized output (mode 2026); theme-change
      reports (mode 2031); the Kitty keyboard protocol's "disambiguate"
      level; APC sequences passed to `TermRequest`; the 16-colour palette
      from `g:terminal_color_0` … `15`; OSC 52 handled internally (copy
      only; reads refused); sane termios defaults in the PTY helper;
      children get the editor's server address in their environment.
- [ ] **`open_term` over a buffer that has text** replays it through the
      emulator, which makes the editor an ANSI pager.
- [ ] **`:!` output and `:make`** may run in the same emulator so colours
      and progress bars show.

## 7.6 Diff mode

The Git differ already aligns two versions with filler rows and linked
scrolling. That becomes Vim's diff mode on any buffers.

- [ ] **`:diffthis`, `:diffoff[!]`, `:diffsplit {file}`, `:diffpatch
      {patch}`, `:diffupdate[!]`,** `vimscenic -d a b [c …]` for two to
      eight buffers; `'diff'` window option; setting it also sets
      `'scrollbind'`, `'cursorbind'`, `'foldmethod'=diff`, no wrap (and
      `:diffoff` restores them).
- [ ] **Display:** `DiffAdd`, `DiffChange`, `DiffDelete`, `DiffText`,
      `DiffTextAdd`; filler lines; unchanged regions folded with
      `context:N` lines; changed parts within a line marked
      (`inline:simple|char|word`).
- [ ] **`]c` `[c`** (exist in the differ), **`do` / `:diffget`** and
      **`dp` / `:diffput`** with a range and a buffer argument.
- [ ] **`'diffopt'`:** `filler`, `context`, `iblank`, `icase`, `iwhite`,
      `iwhiteall`, `iwhiteeol`, `horizontal`, `vertical`, `closeoff`,
      `hiddenoff`, `foldcolumn`, `followwrap`, `internal`,
      `indent-heuristic`, `algorithm:myers|minimal|patience|histogram`,
      `linematch:N`, `inline:…`, `anchor`; `'diffanchors'`; `'diffexpr'`
      and `'patchexpr'` as Elixir functions.
- [ ] **The diff engine** (`core/diff.ex`, 83 lines of line alignment
      today) gains the four algorithms, the white-space and case options,
      line matching within hunks, and word and character diffs; exposed
      as `API.Diff.diff/3` (unified text or hunk indices).
- [ ] **`DiffUpdated`** event; diffs update as either buffer is edited.
- [ ] **In the box, optional:** `:DiffTool` (compare two directories
      through the quickfix list).

## 7.7 Spelling

- [ ] **`'spell'`, `'spelllang'`** (several languages and regions),
      `'spellfile'` (personal word lists), `'spelloptions'` (`camel`,
      `noplainbuffer`), `'spellcapcheck'`, `'spellsuggest'`.
- [ ] **Marking:** bad, rare, local-region and capitalisation errors in
      `SpellBad`, `SpellRare`, `SpellLocal`, `SpellCap`, only in text the
      syntax marks for spelling (`@spell`), as you type.
- [ ] **Moving and fixing:** `]s` `[s` `]S` `[S`, `]r` `[r` (rare words); `z=` (suggestions,
      through `ui.select`), `1z=`; `zg` `zG` `zw` `zW` `zug` `zuw` `zuG`
      `zuW`; `:spellgood`, `:spellwrong`, `:spellrare`, `:spellundo`,
      `:spellrepall`, `:spellinfo`, `:spelldump`; `Ctrl-X s` (7.4).
- [ ] **Word lists:** `.dic`/`.aff` files read directly in the dialect
      Vim's `:mkspell` reads (its own items such as `FOL`/`LOW`/`UPP`,
      `MIDWORD`, `RARE`, `PFXPOSTPONE`, `NOBREAK`, `SAL` and `SOFO` sound
      folding; the Hunspell items Vim ignores are ignored), and plain word
      lists with their flags and regions; compiled to a compact trie on
      first use;
      `:mkspell` builds from them. Vim's `.spl` binary format is not read.
      English ships; others are fetched on `SpellFileMissing`.
- [ ] **Suggestions** by edit distance and sound-alike (`'spellsuggest'`
      methods `best`, `double`, `fast`, counts, timeout, file, expr).
- [ ] `spell.check(text)` for scripts.

## 7.8 Help

- [ ] **`:help {subject}`** opens a help window on a tag; `:help` with
      completion, `:help {subject}@{lang}` accepted; `Ctrl-]` and
      double-click follow `|links|`, `Ctrl-T` returns; `:helpclose`;
      `'helpheight'`, `'helpfile'`, `'helplang'`; `<F1>`.
- [ ] **Everything is documented in the program.** VimScenic's own
      commands (`:Tree`, `:Files`, `:Changes` and the rest), its menu bar,
      its API and every difference from Neovim have help pages, reached
      with `:help`, and the documentation gate of step 0.1 keeps it so.
- [ ] **VimScenic's own manual** in Vim's help format (`doc/*.txt` with
      `*tags*`), written as each step lands: every command, key, option,
      event and API function has a tag, with the same tag names as
      Neovim's where the feature is the same, so `:help dd` works. This
      directory's tables are the tag list to cover.
- [ ] **`:helptags {dir}`** builds a tags file for a plugin's `doc/`;
      plugins' help is found through the runtime path.
- [ ] **`:helpgrep`, `:lhelpgrep`** into the quickfix list.
- [ ] **Help buffers** are read-only, `'buftype'=help`, coloured by the
      Vimdoc parser, with `gO` showing an outline, `[[` and `]]` moving by
      section; tables render (0.13); `g==` runs the code block under the
      cursor (Elixir, in VimScenic's manual).
- [ ] **`K`** on a word looks it up (`'keywordprg'`, default `:help` for
      help and config files).
- [ ] **`:Tutor`:** an interactive lesson for VimScenic (the bundled
      tutor plugin's format: a Markdown-like file with checked answers).
- [ ] **`:Man {page}`** renders a man page in a buffer with links
      (bundled plugin; needs `man` on the system).
- [ ] Today's `:help` (the list of commands and keys) becomes `:help
      index`-style generated pages.

## 7.9 Plugins in the box

What ships in Neovim's `runtime/plugin` and `pack/dist/opt`, each as a
VimScenic plugin on the platform of phase 6.

- [ ] **Commenting:** `gc{motion}`, `gcc`, Visual `gc`, the `gc` text
      object, using `'commentstring'` (from the syntax tree for embedded
      languages).
- [ ] **matchparen:** the bracket matching the one under the cursor is
      highlighted (`MatchParen`), with `'matchpairs'`; `:NoMatchParen`,
      `:DoMatchParen`.
- [ ] **matchit** (on by default, as in Neovim): `%` between words
      (`if`/`else`/`end`, `do`/`end`, HTML tags) by `b:match_words`,
      `b:match_ignorecase`, `b:match_skip`; `g%`, `[%`, `]%`, `a%`;
      `:MatchDisable`, `:MatchEnable`.
- [ ] **Open:** `gx` opens the path or URL under the cursor with the
      system handler (`ui.open`), `:Open`; LSP document links.
- [ ] **Directory browser** (`nvim.dir`): `:edit {dir}`, and `:browse
      edit`, `:browse split` and the like with no file, list a directory
      in a buffer; `<CR>` opens an entry, `-` goes up; `DirReadPost` for sorting
      and filtering. VimScenic's tree (6.10) sits beside it.
- [ ] **Archives and compressed files:** browse `.zip` (read-only, `x`
      extracts) and `.tar*` (members can be edited and written back,
      extracted, and compared with `:TarDiff`) on the directory browser;
      edit `.gz`, `.bz2`, `.xz`, `.zst` transparently. Member paths are
      checked against traversal, members get no swap file, and the tools
      run only if allowed (`g:plugin_exec`-style switches).
- [ ] **Each plugin in the box can be switched off** before it loads (a
      `g:loaded_…` guard, as Neovim's have), and the directory browser can
      be replaced by a plugin that claims directories.
- [ ] **Remote files:** `:edit https://…` fetches read-only.
- [ ] **EditorConfig** (5.9). **Spell file download** (7.7).
- [ ] **Man pages** and **Tutor** (7.8).
- [ ] **ShaDa file editor:** opening the state file shows it readable,
      and writing the buffer writes the file back.
- [ ] **Optional (`:packadd`):** `cfilter` (`:Cfilter`, `:Lfilter` on
      quickfix lists), `justify`, `nohlsearch` (highlight goes off after a
      pause or a move), `nvim.undotree` (`:Undotree`, a window on the
      tree of 1.13), `nvim.difftool` (7.6), `nvim.tohtml` (`:TOhtml`).
- [ ] **Intentionally excluded:** `netrw` (optional in 0.13; replaced by
      the directory browser), `termdebug` (drives gdb through Vimscript),
      `swapmouse`, `old-zip`, `rplugin` (remote plugin hosts), `osc52`
      (a terminal-UI clipboard route).
