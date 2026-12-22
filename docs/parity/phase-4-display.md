# Phase 4: Display

What a window draws. Today a frame is rows of cells with colours, a cursor
and a selection, a gutter with line numbers, and one status line per pane.
Lines do not wrap, and every character is one cell wide.

[Back to the plan](README.md)

## 4.1 Wrapping and sideways scrolling

- [ ] **`'wrap'`:** a long line continues on the next screen row. The frame
      builder maps buffer positions to screen rows and back; every motion
      that says "screen line" (`gj gk g0 g$ gm`, 1.7) uses that map.
- [ ] **`'linebreak'`** (break at `'breakat'` characters), **`'breakindent'`**
      and `'breakindentopt'` (continuation rows keep the indent),
      **`'showbreak'`** (a marker at the start of a continuation).
- [ ] **A line taller than the window:** `'display'` (`lastline`,
      `truncate`, `uhex`, `msgsep`) and **`'smoothscroll'`** (scroll by
      screen rows inside a long line).
- [ ] **Without wrap:** `'sidescroll'`, `'sidescrolloff'`, and `zh zl zH zL
      zs ze z<Left> z<Right>`; `extends` and `precedes` markers (4.3).
- [ ] **`'scrolloff'` in full** (exists as a global), `'scrolloffpad'`
      (0.13: centring at the end of the file), `'scrolljump'`.
- [ ] **Wrapping accounts for** double-width characters, tabs, concealed
      text (0.13: wrap at the concealed width), inline virtual text (6.4),
      the columns of 4.2, and folds (4.4).
- [ ] The differ's filler rows and the picker's lists keep working: they
      are the same row map with extra rows.

**Where:** `core/frame.ex` (a new row map), `core/motion.ex`,
`gui/pane_view.ex`.

## 4.2 Columns beside the text

- [ ] **`'number'`, `'relativenumber'`** (both: the current line shows its
      number), `'numberwidth'`.
- [ ] **`'signcolumn'`** (`auto`, `auto:N`, `yes:N`, `no`, `number`): signs
      from decorations (6.4), by priority.
- [ ] **`'foldcolumn'`** (4.4).
- [ ] **`'statuscolumn'`:** the whole left margin from a format string with
      the items of 4.6 plus `%l %r %s %C`, evaluated per row, clickable.
- [ ] **`'cursorline'`, `'cursorlineopt'`** (`line`, `number`, `screenline`,
      `both`), **`'cursorcolumn'`**, **`'colorcolumn'`** (absolute or
      relative to `'textwidth'`).
- [ ] The gutter becomes a list of column providers, so each of these and
      a plugin's own can add to it.

## 4.3 Characters and cells

- [ ] **Width of a character:** double-width (East Asian, emoji) takes two
      cells and the cursor covers both; combining characters join the cell
      of their base (`'maxcombine'` is accepted); `'ambiwidth'`, `'emoji'`.
      Today these drift (a current limit).
- [ ] **Fonts:** a fallback chain so CJK and emoji have glyphs
      (`'guifontwide'`, 8.2); a missing glyph is drawn as a box, not a gap.
- [ ] **`'list'` and `'listchars'`** (`eol tab space multispace lead
      leadmultispace trail extends precedes conceal nbsp`); **`'fillchars'`**
      (`stl stlnc wbar horiz vert … fold foldopen foldclose foldsep diff
      msgsep eob lastline trunc truncrl`).
- [ ] **Tabs** drawn to `'tabstop'`/`'vartabstop'`; unprintable characters
      as `^X` or `<xx>` (`'display'` `uhex`).
- [ ] **`'virtualedit'`** (`block`, `insert`, `all`, `onemore`): the cursor
      may stand where there is no character.
- [ ] **Concealing:** `'conceallevel'` 0–3 and `'concealcursor'` hide or
      replace text marked by decorations or the syntax tree.
- [ ] **`'iskeyword'`, `'isident'`** define words for motions, `*`,
      completion and `\k` (0.5).

## 4.4 Folding

- [ ] **Fold data per window:** nested ranges, each open or closed, kept in
      step with edits. A closed fold is one screen row.
- [ ] **Six methods (`'foldmethod'`):** `manual`; `indent` (with
      `'foldignore'`); `expr` (`'foldexpr'`, an Elixir function giving a
      level per line: numbers, `>1`, `<1`, `a1`, `s1`, `=`, `-1`);
      `marker` (`'foldmarker'`, numbered markers); `syntax` (from the
      syntax tree, 7.1, and the language server's folding ranges, 7.2);
      `diff` (unchanged text in diff mode, 7.6).
- [ ] **Commands:** `zf{motion}`, `zF`, `:fold`, `zd`, `zD`, `zE`, `zo`,
      `zO`, `zc`, `zC`, `za`, `zA`, `zv`, `zx`, `zX`, `zm`, `zM`, `zr`,
      `zR`, `zn`, `zN`, `zi`, `:foldopen[!]`, `:foldclose[!]`,
      `:folddoopen`, `:folddoclosed`.
- [ ] **Moving over folds:** `zj`, `zk`, `[z`, `]z`; `j` and `k` treat a
      closed fold as one line; an operator on a closed fold takes all of
      it (`dd` deletes the fold).
- [ ] **Options:** `'foldenable'`, `'foldlevel'`, `'foldlevelstart'`,
      `'foldminlines'`, `'foldnestmax'`, `'foldopen'` (which commands open
      folds), `'foldclose'`, `'foldtext'` (the closed line's text; empty
      shows the first line with its colours), `'foldcolumn'`,
      `'fillchars'` fold items.
- [ ] **Kept across** `:mkview`/`:loadview` and sessions (5.5).
- [ ] Search, `:s` and `:g` see inside closed folds; `'foldopen'` decides
      whether a match opens one.

**Where:** new pure `core/fold.ex`; the row map of 4.1.

## 4.5 Highlight groups and colour schemes

Today `gui/theme.ex` is a fixed table of colours.

- [ ] **Highlight groups as data:** foreground, background, special
      colour, bold, italic, underline styles (single, double, curl, dotted,
      dashed), strikethrough, reverse, blend, a font (0.13), and links to
      other groups. `:highlight` in all forms (set, `link`, `default`,
      `clear`, list), colours by name or `#rrggbb`.
- [ ] **Every built-in group** Neovim defines (`:help highlight-groups`):
      `Normal`, `NormalNC`, `NormalFloat`, `FloatBorder`, `FloatTitle`,
      `FloatFooter`, `Visual`, `Search`, `IncSearch`, `CurSearch`,
      `Substitute`, `CursorLine`, `CursorLineNr`, `LineNr`, `SignColumn`,
      `Folded`, `FoldColumn`, `StatusLine`, `StatusLineNC`, `TabLine…`,
      `WinBar`, `WinSeparator`, `Pmenu…`, `PmenuKind`, `PmenuExtra`,
      `WildMenu`, `MatchParen`, `NonText`, `Whitespace`, `SpecialKey`,
      `EndOfBuffer`, `Conceal`, `Directory`, `ErrorMsg`, `WarningMsg`,
      `ModeMsg`, `MoreMsg`, `Question`, `Title`, `Dimmed`, `MCursor`,
      `Diff…`, `Spell…`, `Diagnostic…`, `Added`, `Changed`, `Removed`, the
      syntax groups (`Comment`, `String`, `Function` …) and the `@capture`
      and `@lsp` groups with their fallbacks.
- [ ] **`:colorscheme`** loads `colors/{name}.exs` or a `.vim` scheme made
      only of `:highlight` commands; the default scheme and the schemes
      Neovim ships are ported; `'background'`; `ColorSchemePre`,
      `ColorScheme`; `g:colors_name`.
- [ ] **Per-window colours:** `'winhighlight'` remaps groups in a window;
      `'winblend'`, `'pumblend'` (see-through floats).
- [ ] **`:match`, `:2match`, `:3match`** and `matchadd()` equivalents
      highlight a pattern in a window with a priority.
- [ ] **Priorities** between syntax, the syntax tree, semantic tokens,
      decorations, search, Visual and the cursor line follow Neovim's
      order.
- [ ] Makeup's token types map to the standard syntax groups, so a colour
      scheme changes colouring of the five languages that exist now.

**Where:** new `core/highlight.ex` (groups and resolution, pure);
`gui/theme.ex` becomes the default scheme.

## 4.6 Status line, tab line, window bar, title

- [ ] **The format language** (`'statusline'`): `%f %F %t %m %M %r %R %h %H
      %w %W %y %Y %q %k %n %b %B %o %O %l %L %c %v %V %p %P %S %a`,
      `%{expr}` and `%{%expr%}` and `%0{` with Elixir, groups `%( %)`,
      width and truncation (`%-0{minwid}.{maxwid}`, `%<`), alignment `%=`
      (also inside groups, 0.13), highlight `%#Group#`, `%*`, `%1*`, the
      scope form `%#(…%#)` (0.13), click regions `%@Fun@…%X`, `%T`.
- [ ] **Used by:** `'statusline'` (global-local), `'tabline'`, `'winbar'`,
      `'rulerformat'`, `'statuscolumn'`, `'titlestring'`, `'iconstring'`,
      `'guitablabel'`.
- [ ] **`'laststatus'`** 0–3 (3 is one status line for all windows),
      `'showtabline'`, `'ruler'`, **`'title'`** (the OS window title, with
      `'titlelen'`, `'titleold'`).
- [ ] **Neovim's default status line,** which shows diagnostics counts, a
      busy indicator, the ruler, and the host name in an SSH session.
- [ ] Today's status line (mode chip, name, position) becomes the default
      value of `'statusline'` in VimScenic's shipped config, so it can be
      changed like any other.

## 4.7 File types and syntax colouring

Neovim ships several hundred regex syntax files and detects far more file
types than that. The detection is kept; the syntax files are intentionally not (see
the exclusions in the plan), and colouring comes from lexers and syntax
trees.

- [ ] **Detection** by extension, file name, path pattern, first line
      (`#!`), and contents, with the same answers as Neovim's
      `vim.filetype` for the same name. The table is generated from
      Neovim's `filetype.lua` data into `priv/filetypes.exs`. A script can
      add rules. `'filetype'`, `:setfiletype`, `FileType` event,
      `:filetype on|off|plugin|indent|detect`, modeline `ft=`.
- [ ] **File-type plugins:** `ftplugin/{ft}.exs` and `after/ftplugin/…` run
      when the type is set, with buffer-local options and maps;
      `b:undo_ftplugin`; `indent/{ft}.exs`. Shipped for the languages
      VimScenic colours: at least `'commentstring'`, `'comments'`,
      `'shiftwidth'`-style defaults, `'iskeyword'`, `'matchpairs'`,
      `'formatoptions'`, `'suffixesadd'`, `'include'`, `'define'`.
- [ ] **`'syntax'`** names the colouring in use (defaults to the file
      type); `:syntax on|off|enable|reset`, `:syntax sync fromstart` and
      `'synmaxcol'` accepted; `:syntax match|keyword|region` accepted in
      a reduced form: keyword lists and single-line matches become a small
      lexer, so a simple user syntax works. `Syntax` event.
- [ ] **More lexers** until the syntax tree (7.1) takes over: Markdown,
      HTML/HEEx, CSS, YAML, TOML, shell, Dockerfile, Lua, Python, Rust, Go,
      diff, Git commit and rebase files, Vim help.
- [ ] **Long lines and big files** keep today's guard rails.

## 4.8 Popup menu and floating surfaces

Drawing primitives that 2.3, 6.5, 7.2 and 7.4 need.

- [ ] **A floating surface** drawn over windows: position, size, z-order,
      border styles (`none single double rounded solid shadow bold` or
      eight characters), title and footer with alignment, blending, and
      its own `Normal`. `'winborder'` is the default border.
- [ ] **The popup menu:** a list with columns (abbreviation, kind, extra),
      a selected row, a scroll thumb, an info float beside it; placed
      above or below the cursor to fit; `'pumheight'`, `'pumwidth'`,
      `'pummaxwidth'`, `'pumborder'`, `'pumblend'`; mouse selection.
- [ ] One `FloatView` component and one `PopupView` component, each fed by
      a retained source like the other views; the picker and the menu
      bar's dropdowns are re-based on them.

## 4.9 Mouse

Today: a click focuses and places the cursor, the wheel scrolls.

- [ ] **`'mouse'`** per mode (`n v i c h a r`); `'mousemodel'` (`popup`,
      `popup_setpos`, `extend`); `'mousefocus'`, `'mousehide'`,
      `'mousetime'`, `'mousemoveevent'`, `'mouseshape'` (pointer shapes).
- [ ] **Selecting:** drag starts Visual; double-click a word, triple a
      line, quadruple a block; Shift-click or right-click extends; `Alt`
      drag makes a block; a drag beyond the window edge scrolls.
- [ ] **`<MiddleMouse>`** pastes the selection register `"*`. As in
      Neovim, selecting text does not copy it: `"*` is written only by a
      yank.
- [ ] **Right-click popup menu** (`PopUp`, defined through `:menu`), with
      Neovim's default items (go to definition, references, open in
      browser, inspect, cut, copy, paste, select all, how to disable).
- [ ] **Chrome:** drag a separator or a status line to resize; click a
      status-line or tab-line region; click a fold column mark; drag tabs.
- [ ] **Wheel:** `'mousescroll'` (`ver:3,hor:6`), Shift for pages, the
      sideways wheel; scrolls the window under the pointer.
- [ ] **`Ctrl-click`** toggles an extra cursor (1.16); `g<LeftMouse>` and
      `Ctrl-RightMouse` follow and pop tags (5.8).
- [ ] **Mouse keys are mappable** (`<LeftMouse>`, `<2-LeftMouse>`,
      `<LeftDrag>`, `<LeftRelease>`, `<ScrollWheelUp>` …) in every mode.
- [ ] The pointer positions already reach the workspace as fractional
      cells; drags and releases are added in `gui/root_scene.ex`.
