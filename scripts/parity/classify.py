#!/usr/bin/env python3
"""Assign every entry of the Neovim inventory to a step of the plan.

usage: classify.py NVIM_JSON OUT_JSON

Each entry gets {"step": "1.2", "kind": "build" | "adapted" | "out", "note": ""}.
"adapted" means it is provided in a different form (the note says how) by the
step named. "out" means it is not planned (the note says why). An entry no
rule covers is an error: the script exits 1 and lists them, so nothing can
be dropped silently.
"""
import json
import re
import sys

STEPS = {
    "0.1": "Oracle and parity harness",
    "0.2": "Options system",
    "0.3": "Handles and scoped state",
    "0.4": "Event bus",
    "0.5": "Vim regular expressions",
    "0.6": "Keys, typeahead and timeouts",
    "1.1": "Registers",
    "1.2": "Marks",
    "1.3": "Jump list and change list",
    "1.4": "Macros",
    "1.5": "Visual block, Select mode, rest of Visual",
    "1.6": "Replace modes",
    "1.7": "Remaining motions and scrolling",
    "1.8": "Remaining operators and normal commands",
    "1.9": "Text objects",
    "1.10": "Insert mode",
    "1.11": "Formatting text",
    "1.12": "Indenting",
    "1.13": "Undo tree",
    "1.14": "Search and substitute",
    "1.15": "Repeat, counts, forced motions",
    "1.16": "Multiple cursors",
    "2.1": "Ex parser: ranges, modifiers, bars",
    "2.2": "Ex editing commands",
    "2.3": "Command-line editing, completion, history, cmdwin",
    "2.4": ":set and friends",
    "2.5": "Mappings, abbreviations, user commands, menus",
    "2.6": "Messages",
    "2.7": "Scripting commands in Elixir",
    "2.8": "Shell and directories",
    "3.1": "Windows",
    "3.2": "Buffer list",
    "3.3": "Argument list",
    "3.4": "Tab pages",
    "3.5": "Finding files and include search",
    "4.1": "Wrapping and sideways scrolling",
    "4.2": "Columns beside the text",
    "4.3": "Characters and cells",
    "4.4": "Folding",
    "4.5": "Highlight groups and colour schemes",
    "4.6": "Status line, tab line, window bar, title",
    "4.7": "File types and syntax colouring",
    "4.8": "Popup menu and floating surfaces",
    "4.9": "Mouse",
    "5.1": "Reading and writing files",
    "5.2": "Swap files and recovery",
    "5.3": "Persistent undo",
    "5.4": "ShaDa",
    "5.5": "Sessions and views",
    "5.6": "Quickfix and location lists",
    "5.7": ":make, :grep, :vimgrep, errorformat",
    "5.8": "Tags",
    "5.9": "Modelines, EditorConfig, exrc and trust",
    "6.1": "Runtime directories and startup order",
    "6.2": "Autocommands",
    "6.3": "Editor API",
    "6.4": "Decorations",
    "6.5": "Floating windows and UI hooks",
    "6.6": "Processes, timers, channels",
    "6.7": "Standard library",
    "6.8": "Packages",
    "6.9": "Remote control",
    "6.10": "Bundled plugins moved out of the core",
    "7.1": "Syntax trees",
    "7.2": "Language server client",
    "7.3": "Diagnostics",
    "7.4": "Completion and snippets",
    "7.5": "Terminal",
    "7.6": "Diff mode",
    "7.7": "Spelling",
    "7.8": "Help",
    "7.9": "Plugins in the box",
    "8.1": "Startup and command-line arguments",
    "8.2": "The window: fonts, cursor, clipboard",
    "8.3": "Performance limits",
    "8.4": "Health, version, logs, restart",
}


def B(step, note=""):
    return {"step": step, "kind": "build", "note": note}


def A(step, note):
    return {"step": step, "kind": "adapted", "note": note}


def OUT(note):
    return {"step": "", "kind": "out", "note": note}


RTL = "right-to-left and Arabic shaping are not planned"
TUI = "terminal UI only; VimScenic draws its own window"
HOST = "other-language hosts are not planned; Elixir is the scripting language"
VIML = "Vimscript control flow; scripts are Elixir (.exs), step 2.7"


# ------------------------------------------------------------------ insert
def insert(tag):
    if tag in ("i_CTRL-N", "i_CTRL-P", "i_CTRL-X", "complete_CTRL-E", "complete_CTRL-Y") or tag.startswith("i_CTRL-X_"):
        return B("7.4")
    if tag in ("i_digraph", "i_CTRL-K"):
        return B("1.10", "digraphs")
    if tag == "i_CTRL-^":
        return B("0.6", "toggles :lmap / 'iminsert'")
    if tag == "i_CTRL-_":
        return OUT(RTL)
    if "Mouse" in tag or "ScrollWheel" in tag:
        return B("4.9")
    if tag in ("i_<F1>", "i_<Help>"):
        return B("7.8")
    return B("1.10")


# ------------------------------------------------------------------ normal
NORMAL = {}
for t in "CTRL-A CTRL-X".split():
    NORMAL[t] = B("1.8")
for t in "CTRL-B CTRL-D CTRL-E CTRL-F CTRL-U CTRL-Y".split():
    NORMAL[t] = B("1.7")
for t in ("<BS> CTRL-H <Space> <NL> <S-NL> CTRL-J <CR> <S-CR> CTRL-M CTRL-N CTRL-P + <S-Plus> - <S-Minus> , ; $ % N% 0 ^ _ bar "
          "( ) { } B b E e W w F f T t G H L M h j k l [ ] g z "
          "<C-End> <C-Home> <C-Left> <C-Right> <Down> <End> <Home> <Left> <PageDown> <PageUp> <Right> "
          "<S-Down> <S-Left> <S-Right> <S-Up> <Up>").split():
    NORMAL[t] = B("1.7")
for t in "<Tab> CTRL-I CTRL-O".split():
    NORMAL[t] = B("1.3")
for t in "CTRL-<Tab> <C-Tab>".split():
    NORMAL[t] = B("3.4")
for t in "CTRL-R u U <Undo>".split():
    NORMAL[t] = B("1.13")
for t in "CTRL-T CTRL-]".split():
    NORMAL[t] = B("5.8")
for t in "CTRL-V V v".split():
    NORMAL[t] = B("1.5")
NORMAL["CTRL-W"] = B("3.1")
NORMAL["CTRL-^"] = B("3.2")
NORMAL["CTRL-Z"] = A("8.2", "minimises the window; there is no shell to suspend to")
NORMAL["CTRL-L"] = B("1.8", "redraw; by default also :nohlsearch, :diffupdate and clears extra cursors")
for t in "CTRL-C CTRL-G CTRL-\\_CTRL-N CTRL-\\_CTRL-G K ZZ ZQ <Del> N<Del>".split():
    NORMAL[t] = B("1.8")
for t in "! !!".split():
    NORMAL[t] = B("1.8", "filter through a program; needs step 2.8")
NORMAL["quote"] = B("1.1")
for t in "# star n N / ? /<CR> ?<CR> &".split():
    NORMAL[t] = B("1.14")
for t in "' '' '( ') '< '> '[ '] '{ '} ` `` `( `) `< `> `[ `] `{ `} m".split():
    NORMAL[t] = B("1.2")
for t in ". count".split():
    NORMAL[t] = B("1.15")
for t in ": N:".split():
    NORMAL[t] = B("2.1")
for t in "< << > >> = ==".split():
    NORMAL[t] = B("1.12")
for t in "@ @: @@ q".split():
    NORMAL[t] = B("1.4")
NORMAL["Q"] = B("1.16", "in 0.13 Q toggles an extra cursor; replaying the last recorded register moved")
for t in "q: q/ q?".split():
    NORMAL[t] = B("2.3")
for t in "A a I i O o <Insert>".split():
    NORMAL[t] = B("1.10")
NORMAL["R"] = B("1.6")
for t in "S s C c cc D d dd X x Y y yy p P r J ~".split():
    NORMAL[t] = B("1.8")
for t in "do dp".split():
    NORMAL[t] = B("7.6")
for t in "<F1> <Help>".split():
    NORMAL[t] = B("7.8")
for t in "<C-LeftMouse> <C-RightMouse> <LeftMouse> <MiddleMouse> <RightMouse> <S-LeftMouse> <S-RightMouse>".split():
    NORMAL[t] = B("4.9")


def objects(tag):
    return B("1.9")


# ------------------------------------------------------------------ CTRL-W
def ctrl_w(tag):
    k = tag[len("CTRL-W_"):]
    if k in ("CTRL-]", "]", "g]", "g_CTRL-]", "}", "g}"):
        return B("5.8")
    if k in ("f", "F", "gf", "gF", "CTRL-F", "i", "CTRL-I"):
        return B("3.5")
    if k in ("d", "CTRL-D"):
        return B("3.5", "definition search; Neovim's default maps make CTRL-W d the diagnostic float (7.3)")
    if k in ("gt", "gT", "g<Tab>", "T"):
        return B("3.4")
    if k in ("^", "CTRL-^"):
        return B("3.2")
    return B("3.1")


def brackets(tag):
    k = tag
    if re.match(r"^[\[\]](_CTRL-D|_CTRL-I|D|I|d|i|f)$", k):
        return B("3.5")
    if k in ("['", "]'", "[`", "]`"):
        return B("1.2")
    if k in ("[c", "]c"):
        return B("7.6")
    if k in ("[C", "]C"):
        return B("1.16")
    if k in ("[P", "]P", "[p", "]p"):
        return B("1.8")
    if k in ("[s", "]s"):
        return B("7.7")
    if k in ("[z", "]z"):
        return B("4.4")
    if "Mouse" in k:
        return B("4.9")
    return B("1.7")


G = {}
for t in "g_CTRL-G g8 ga g? g?g? gJ gP gp gU gu g~ g@ gs".split():
    G[t] = B("1.8")
G["g_CTRL-A"] = B("1.8")
for t in "g_CTRL-H gh gH gV gv".split():
    G[t] = B("1.5")
for t in "g_CTRL-] g]".split():
    G[t] = B("5.8")
for t in "g# gstar gN gn g&".split():
    G[t] = B("1.14")
for t in "g$ g0 g^ g_ gm gM gj gk g<Down> g<Up> g<End> g<Home> ge gE go gg gD gd".split():
    G[t] = B("1.7")
for t in "g' g`".split():
    G[t] = B("1.2")
for t in "g+ g-".split():
    G[t] = B("1.13")
for t in "g, g;".split():
    G[t] = B("1.3")
G["g<"] = B("2.6")
for t in "gf gF".split():
    G[t] = B("3.5")
for t in "gI gi".split():
    G[t] = B("1.10")
for t in "gR gr".split():
    G[t] = B("1.6")
for t in "gT gt g<Tab>".split():
    G[t] = B("3.4")
for t in "gq gw".split():
    G[t] = B("1.11")
G["gx"] = B("7.9")
for t in "g<LeftMouse> g<RightMouse>".split():
    G[t] = B("4.9")


def z(tag):
    if tag in ("z=", "zG", "zW", "zg", "zw", "zuw", "zug", "zuW", "zuG"):
        return B("7.7")
    if tag in ("zA zC zD zE zF zM zN zO zR zX za zc zd zf zi zj zk zm zn zo zr zv zx").split():
        return B("4.4")
    if tag in ("zH", "zL", "ze", "zh", "zl", "zs", "z<Left>", "z<Right>"):
        return B("4.1")
    if tag in ("zp", "zP", "zy"):
        return B("1.5")
    return B("1.7")


def operator_pending(tag):
    return B("1.15")


def visual(tag):
    if re.match(r"^v_[ai]", tag) and tag not in ("v_iquote", "v_aquote") or tag in ("v_iquote", "v_aquote"):
        return B("1.9")
    if tag in ("v_CTRL-A", "v_CTRL-X", "v_g_CTRL-A", "v_g_CTRL-X", "v_K", "v_!", "v_J", "v_gJ"):
        return B("1.8")
    if tag == "v_CTRL-]":
        return B("5.8")
    if tag == "v_:":
        return B("2.1")
    if tag in ("v_<", "v_>", "v_="):
        return B("1.12")
    if tag == "v_gq":
        return B("1.11")
    if tag in ("v_C v_D v_P v_R v_S v_U v_X v_Y v_c v_d v_p v_r v_s v_u v_x v_y v_~").split():
        return B("1.8")
    return B("1.5")


def cmdline_edit(tag):
    if tag in ("c_digraph", "c_CTRL-K"):
        return B("1.10", "digraphs")
    if tag in ("c_CTRL-G", "c_CTRL-T"):
        return B("1.14", "next and previous match while searching incrementally")
    if tag == "c_CTRL-^":
        return B("0.6")
    if tag == "c_<LeftMouse>":
        return B("4.9")
    return B("2.3")


# ---------------------------------------------------------------------- ex
def exname(key):
    return re.sub(r"[\[\]]", "", key).lstrip(":")


EX = {}


def ex_set(step, names, note="", kind="build"):
    for n in names.split():
        EX[n] = {"step": step, "kind": kind, "note": note}


ex_set("2.1", "range aboveleft belowright botright topleft leftabove rightbelow vertical horizontal tab silent unsilent "
       "verbose confirm keepalt keepmarks keepjumps keeppatterns lockmarks noswapfile filter")
EX[""] = B("2.1")
ex_set("2.2", "# number print list = z < > append change insert copy t delete deletep dl move join yank put iput "
       "normal global vglobal sort uniq goto startinsert startreplace startgreplace stopinsert")
ex_set("1.14", "& ~ substitute smagic snomagic nohlsearch")
ex_set("1.4", "@ @@ *")
ex_set("1.2", "k mark marks delmarks")
ex_set("1.3", "jumps clearjumps changes")
ex_set("1.1", "registers display")
ex_set("1.13", "undo redo undojoin undolist earlier later")
ex_set("1.12", "retab")
ex_set("1.11", "center left right")
ex_set("1.8", "ascii")
ex_set("1.10", "digraphs")
ex_set("2.3", "history exmode")
ex_set("2.4", "set setlocal setglobal options")
ex_set("2.5", "map noremap unmap mapclear nmap nnoremap nunmap nmapclear vmap vnoremap vunmap vmapclear "
       "xmap xnoremap xunmap xmapclear smap snoremap sunmap smapclear omap onoremap ounmap omapclear "
       "imap inoremap iunmap imapclear cmap cnoremap cunmap cmapclear lmap lnoremap lunmap lmapclear "
       "tmap tnoremap tunmap tmapclear "
       "abbreviate noreabbrev unabbreviate abclear iabbrev inoreabbrev iunabbrev iabclear "
       "cabbrev cnoreabbrev cunabbrev cabclear command delcommand comclear")
ex_set("2.5", "menu noremenu unmenu amenu anoremenu aunmenu nmenu nnoremenu nunmenu vmenu vnoremenu vunmenu "
       "xmenu xnoremenu xunmenu smenu snoremenu sunmenu omenu onoremenu ounmenu imenu inoremenu iunmenu "
       "cmenu cnoremenu cunmenu tlmenu tlnoremenu tlunmenu emenu popup tmenu tunmenu",
       "defines items of the menu bar VimScenic already draws")
ex_set("0.6", "loadkeymap")
ex_set("2.6", "messages redir redraw redrawstatus redrawtabline")
ex_set("2.6", "mode", "clears and redraws; takes no argument")
ex_set("2.7", "echo echoerr echohl echomsg echon execute eval call",
       "takes an Elixir expression instead of a Vimscript one", "adapted")
ex_set("2.7", "lua luado luafile", "as :elixir, :exdo and :exfile", "adapted")
ex_set("2.7", "source")
ex_set("6.1", "runtime scriptnames packadd packloadall")
ex_set("2.8", "! !! cd chdir lcd lchdir tcd tchdir bcd bchdir pwd sleep sleep!")
ex_set("3.1", "split new vsplit vnew sview close only hide unhide sunhide all sall ball sball resize wincmd windo "
       "pedit pclose pbuffer syncbind")
ex_set("6.5", "fclose")
ex_set("3.2", "buffer bNext bnext bprevious bfirst blast brewind bmodified badd balt bdelete bunload bwipeout "
       "buffers files ls bufdo sbuffer sbNext sbnext sbprevious sbfirst sblast sbrewind sbmodified file enew "
       "edit ex visual view drop")
ex_set("3.3", "args argadd argdedupe argdelete argedit argdo argglobal arglocal argument next Next previous rewind "
       "first last sargument snext sNext sprevious srewind sfirst slast wnext wNext wprevious")
ex_set("3.4", "tabNext tabclose tabdo tabedit tabfind tabfirst tablast tabmove tabnew tabnext tabonly tabprevious "
       "tabrewind tabs")
ex_set("3.5", "find sfind checkpath isearch ilist ijump isplit dsearch dlist djump dsplit psearch")
ex_set("4.4", "fold foldclose foldopen folddoopen folddoclosed")
ex_set("4.5", "highlight colorscheme match 2match 3match")
ex_set("4.7", "filetype setfiletype syntax")
ex_set("5.1", "write wall wq wqall xit xall exit update saveas read quit quitall qall checktime")
ex_set("5.2", "preserve recover swapname")
ex_set("5.3", "wundo rundo")
ex_set("5.4", "wshada rshada oldfiles")
ex_set("5.5", "mksession mkview loadview mkexrc mkvimrc")
ex_set("5.6", "cNext cNfile cabove caddbuffer caddexpr caddfile cafter cbefore cbelow cbottom cbuffer cc cclose cdo "
       "cfdo cexpr cfile cfirst cgetbuffer cgetexpr cgetfile chistory clast clist cnext cnewer cnfile colder copen "
       "cprevious cpfile cquit crewind cwindow "
       "lNext lNfile labove laddexpr laddbuffer laddfile lafter lbefore lbelow lbottom lbuffer lclose ldo lfdo lexpr "
       "lfile lfirst lgetbuffer lgetexpr lgetfile lhistory ll llast llist lnext lnewer lnfile lolder lopen lprevious "
       "lpfile lrewind lwindow")
ex_set("5.7", "make lmake grep grepadd lgrep lgrepadd vimgrep vimgrepadd lvimgrep lvimgrepadd compiler")
ex_set("5.8", "tag tags tNext tfirst tjump tlast tnext tprevious trewind tselect pop stag stjump stselect ltag "
       "ptag ptNext ptfirst ptjump ptlast ptnext ptprevious ptrewind ptselect ppop")
ex_set("5.9", "trust sandbox")
ex_set("6.2", "autocmd augroup doautocmd doautoall noautocmd")
ex_set("6.4", "sign")
ex_set("6.8", "packdel packupdate")
ex_set("7.2", "lsp")
ex_set("7.5", "terminal")
ex_set("7.6", "diffupdate diffget diffoff diffpatch diffput diffsplit diffthis")
ex_set("7.7", "spelldump spellgood spellinfo spellrare spellrepall spellundo spellwrong mkspell")
ex_set("7.8", "help helpclose helpgrep helptags lhelpgrep exusage viusage")
ex_set("8.4", "checkhealth intro version restart log uptime")
ex_set("8.2", "suspend stop", "minimises the window; there is no shell to suspend to", "adapted")
ex_set("", "if else elseif endif for endfor while endwhile continue break try catch finally endtry throw function "
       "endfunction delfunction return let unlet const lockvar unlockvar finish defer scriptencoding",
       VIML, "out")
ex_set("", "debug debuggreedy breakadd breakdel breaklist profile profdel syntime",
       "Vimscript debugger and profiler; Elixir's own tools apply to .exs scripts", "out")
ex_set("", "perl perldo perlfile python python3 py3 py3do py3file pydo pyfile pyx pythonx pyxdo pyxfile "
       "ruby rubydo rubyfile", HOST, "out")
ex_set("8.2", "gui gvim", "VimScenic is already a window: does nothing", "adapted")
ex_set("8.2", "winpos")
ex_set("", "winsize", "obsolete in Vim itself; :resize, 'lines' and 'columns' do this", "out")
ex_set("", "language menutranslate", "translated messages and menus are not planned", "out")
ex_set("7.9", "browse", ":browse oldfiles is a pick list (5.4); :browse edit and the like open the directory browser; there are no file dialogs, as in Neovim", "adapted")
ex_set("", "detach", "remote UIs are not planned: the window and the editor are one program (see 6.9)", "out")


def ex(tag, key):
    name = exname(key)
    if name == "{range}":
        name = "range"
    if name in EX:
        return dict(EX[name])
    return None


# ----------------------------------------------------------------- options
OPT = {}


def opt_set(step, names, note="", kind="build"):
    for n in names.split():
        OPT[n] = {"step": step, "kind": kind, "note": note}


opt_set("0.6", "timeout timeoutlen ttimeout ttimeoutlen langmap langremap keymap iminsert imsearch imcmdline "
        "imdisable maxmapdepth")
opt_set("1.1", "clipboard")
opt_set("1.3", "jumpoptions")
opt_set("1.5", "selection selectmode keymodel")
opt_set("1.7", "startofline whichwrap paragraphs sections scroll window")
opt_set("1.8", "nrformats tildeop operatorfunc casemap")
opt_set("1.10", "backspace digraph delcombine quoteescape showmatch matchtime matchpairs")
opt_set("1.11", "textwidth wrapmargin formatoptions formatlistpat formatexpr formatprg comments joinspaces")
opt_set("1.12", "autoindent smartindent cindent cinkeys cinoptions cinscopedecls cinwords indentexpr indentkeys "
        "lisp lispoptions lispwords copyindent preserveindent shiftround shiftwidth softtabstop smarttab tabstop "
        "vartabstop varsofttabstop expandtab equalprg")
opt_set("1.13", "undolevels")
opt_set("1.14", "hlsearch incsearch inccommand ignorecase smartcase wrapscan maxsearchcount")
opt_set("0.5", "regexpengine maxmempattern")
opt_set("1.15", "cpoptions")
opt_set("1.16", "follow")
opt_set("2.3", "cedit cmdwinheight history wildchar wildcharm wildignore wildignorecase wildmenu wildmode "
        "wildoptions suffixes")
opt_set("2.5", "menuitems")
opt_set("2.6", "cmdheight more report shortmess showcmd showcmdloc showmode verbose verbosefile messagesopt debug "
        "belloff errorbells visualbell warn busy")
opt_set("2.8", "shell shellcmdflag shellpipe shellquote shellredir shellslash shelltemp shellxescape shellxquote "
        "autochdir cdhome cdpath")
opt_set("3.1", "equalalways eadirection splitbelow splitright splitkeep winheight winwidth winminheight "
        "winminwidth winfixheight winfixwidth winfixbuf winpinned scrollbind cursorbind scrollopt previewheight "
        "previewwindow previewpopup")
opt_set("3.2", "hidden bufhidden buflisted buftype modifiable modified readonly autowrite autowriteall confirm "
        "write writeany")
opt_set("3.4", "showtabline tabpagemax tabclose")
opt_set("3.5", "path suffixesadd include includeexpr define isfname findfunc")
opt_set("4.1", "wrap linebreak breakat breakindent breakindentopt showbreak sidescroll sidescrolloff smoothscroll "
        "display scrolljump scrolloff scrolloffpad")
opt_set("4.2", "number relativenumber numberwidth signcolumn statuscolumn cursorline cursorlineopt cursorcolumn "
        "colorcolumn")
opt_set("4.3", "list listchars fillchars ambiwidth emoji conceallevel concealcursor virtualedit isident iskeyword "
        "maxcombine")
opt_set("4.4", "foldclose foldcolumn foldenable foldexpr foldignore foldlevel foldlevelstart foldmarker foldmethod "
        "foldminlines foldnestmax foldopen foldtext")
opt_set("4.5", "background winhighlight")
opt_set("4.6", "statusline laststatus tabline winbar ruler rulerformat title titlelen titleold titlestring icon "
        "iconstring guitablabel guitabtooltip")
opt_set("4.7", "filetype syntax synmaxcol")
opt_set("4.8", "pumheight pumwidth pummaxwidth pumborder pumblend winborder winblend")
opt_set("4.9", "mouse mousefocus mousehide mousemodel mousemoveevent mousescroll mouseshape mousetime")
opt_set("5.1", "fileencoding fileencodings encoding fileformat fileformats bomb endofline endoffile fixendofline "
        "binary backup backupcopy backupdir backupext backupskip writebackup patchmode fsync autoread "
        "fileignorecase charconvert opendevice")
opt_set("5.2", "swapfile directory updatecount updatetime")
opt_set("5.3", "undofile undodir undoreload")
opt_set("5.4", "shada shadafile")
opt_set("5.5", "sessionoptions viewoptions viewdir")
opt_set("5.6", "switchbuf quickfixtextfunc chistory lhistory errorfile")
opt_set("5.7", "errorformat makeprg makeef makeencoding grepprg grepformat")
opt_set("5.8", "tags tagbsearch tagcase tagfunc taglength tagrelative tagstack showfulltag")
opt_set("5.9", "modeline modelines modelineexpr exrc secure")
opt_set("6.1", "runtimepath packpath loadplugins")
opt_set("6.2", "eventignore eventignorewin")
opt_set("6.8", "packlockfile")
opt_set("7.4", "complete completefunc completeitemalign completeopt completeslash completetimeout omnifunc "
        "dictionary thesaurus thesaurusfunc infercase autocomplete autocompletedelay autocompletetimeout")
opt_set("7.5", "scrollback termpastefilter channel")
opt_set("7.6", "diff diffopt diffexpr diffanchors patchexpr")
opt_set("7.7", "spell spellcapcheck spellfile spelllang spelloptions spellsuggest mkspellmem")
opt_set("7.8", "helpfile helpheight helplang keywordprg")
opt_set("7.9", "commentstring")
opt_set("8.2", "guifont guifontwide linespace guicursor columns lines")
opt_set("8.3", "lazyredraw redrawtime redrawdebug writedelay")
opt_set("", "term ttyfast ttytype termbidi termsync termguicolors", TUI, "out")
opt_set("", "arabic arabicshape rightleft rightleftcmd revins allowrevins", RTL, "out")
opt_set("", "pyxversion", HOST, "out")
opt_set("", "langmenu", "translated menus are not planned", "out")
opt_set("8.2", "guioptions", "the flags for the menu bar, toolbar, scrollbars and tab line; the rest ignored")
opt_set("", "browsedir winaltkeys", "accepted and ignored, as in Neovim", "out")
opt_set("", "maxfuncdepth", "a Vimscript limit", "out")


def option(tag):
    return dict(OPT[tag.strip("'")]) if tag.strip("'") in OPT else None


# ------------------------------------------------------------------ events
def event(tag):
    src = {
        "Buf": "3.2", "File": "5.1", "Filter": "2.8", "Stdin": "8.1", "Cmdline": "2.3", "Cmdwin": "2.3",
        "CmdUndefined": "2.5", "CmdAtom": "1.15", "Color": "4.5", "Complete": "7.4", "Cursor": "0.4",
        "Diff": "7.6", "Dir": "2.8", "Exit": "8.1", "Focus": "8.2", "FuncUndefined": "", "Insert": "1.10",
        "MarkSet": "1.2", "MenuPopup": "2.5", "ModeChanged": "0.4", "OptionSet": "0.2", "Progress": "2.6",
        "QuickFix": "5.6", "Quit": "5.1", "Recording": "1.4", "RemoteReply": "6.9", "SafeState": "0.4",
        "SearchWrapped": "1.14", "Session": "5.5", "Shell": "2.8", "Signal": "8.1", "Source": "2.7",
        "SpellFileMissing": "7.7", "SwapExists": "5.2", "Syntax": "4.7", "Tab": "3.4", "Term": "7.5",
        "Text": "0.4", "UI": "8.2", "User": "6.2", "Vim": "8.1", "Win": "3.1", "Chan": "6.6",
    }
    if tag == "FuncUndefined":
        return OUT("Vimscript autoload; Elixir modules load on first call")
    if tag in ("TermResponse", "UIEnter", "UILeave", "VimSuspend", "VimResume"):
        return A("6.2", "fires for the one built-in window (start, minimise, restore); no terminal replies")
    for prefix in sorted(src, key=len, reverse=True):
        if tag.startswith(prefix):
            return B("6.2", "fires from step %s" % src[prefix])
    if tag == "FileType":
        return B("6.2", "fires from step 4.7")
    return None


# --------------------------------------------------------------------- api
def api(tag):
    n = tag[:-2]
    if n.startswith("nvim__"):
        return OUT("private, unstable function")
    if n.startswith("nvim_ui_") or n in ("nvim_list_uis",):
        return OUT("remote UI protocol; the window and the editor are one program")
    if n in ("nvim_exec_lua", "nvim_execute_lua"):
        return A("6.3", "evaluates Elixir")
    if n in ("nvim_eval", "nvim_call_function", "nvim_call_dict_function", "nvim_command_output", "nvim_parse_expression"):
        return A("6.3", "Vimscript expressions become Elixir; the Ex side is nvim_exec2/nvim_cmd")
    if re.search(r"extmark|namespace|_hl|highlight|decoration", n) or n in ("nvim_buf_clear_namespace",):
        return B("6.4")
    if n in ("nvim_open_win", "nvim_win_get_config", "nvim_win_set_config", "nvim_select_popupmenu_item",
             "nvim_echo", "nvim_err_write", "nvim_err_writeln", "nvim_out_write", "nvim_notify",
             "nvim_eval_statusline", "nvim_win_text_height", "nvim_win_resize"):
        return B("6.5")
    if re.search(r"autocmd|augroup", n):
        return B("6.2")
    if n in ("nvim_open_term",):
        return B("7.5")
    if n in ("nvim_chan_send", "nvim_chan_set", "nvim_list_chans", "nvim_get_chan_info"):
        return B("6.6")
    if n in ("nvim_get_api_info", "nvim_set_client_info", "nvim_subscribe", "nvim_unsubscribe",
             "nvim_get_proc", "nvim_get_proc_children"):
        return A("6.9", "over the remote socket; process info comes from the BEAM and the OS")
    return B("6.3")


# --------------------------------------------------------------- functions
ELIXIR = "Elixir's own library"
FN_GROUP = {
    "String manipulation": A("6.7", ELIXIR + " (String, Regex)"),
    "List manipulation": A("6.7", ELIXIR + " (Enum, List)"),
    "Dictionary manipulation": A("6.7", ELIXIR + " (Map)"),
    "Floating point computation": A("6.7", ELIXIR + " (Float, :math)"),
    "Blob manipulation": A("6.7", ELIXIR + " (binaries)"),
    "Other computation": A("6.7", ELIXIR + " (Bitwise, :rand, :crypto)"),
    "Date and Time": A("6.7", ELIXIR + " (DateTime, Calendar)"),
    "Variables": A("6.7", ELIXIR + "; values are immutable and typed by pattern matching"),
    "System functions and manipulation of files": A("6.7", ELIXIR + " (File, Path, System)"),
    "Cursor and mark position": B("6.3"),
    "Working with text in the current buffer": B("6.3"),
    "Working with text in another buffer": B("6.3"),
    "Buffers, windows and the argument list": B("6.3"),
    "Command line": B("6.3", "the command line of step 2.3, seen from a script"),
    "Quickfix and location lists": B("5.6"),
    "Insert mode completion": B("7.4"),
    "Folding": B("4.4"),
    "Syntax and highlighting": B("6.4"),
    "Spelling": B("7.7"),
    "History": B("2.3"),
    "Interactive": B("6.3"),
    "GUI": B("8.2"),
    "Vim server": B("6.9"),
    "Window size and position": B("8.2"),
    "Mappings and Menus": B("2.5"),
    "Signs": B("6.4"),
    "Testing": OUT("test helpers for Vimscript; ExUnit and the oracle of step 0.1 do this"),
    "Timers": B("6.6"),
    "Tags": B("5.8"),
    "Prompt Buffer": B("3.2"),
    "Registers": B("1.1"),
    "Various": B("6.3"),
}
FN = {}


def fn_set(c, names):
    for n in names.split():
        FN[n] = c


fn_set(B("6.3", "takes Vim patterns or editor state, so it is API"),
       "shellescape fnameescape keytrans strtrans strdisplaywidth strwidth charclass execute match matchend "
       "matchstr matchstrpos matchlist matchfuzzy matchfuzzypos matchbufline matchstrlist substitute submatch "
       "expand expandcmd fnamemodify findfile finddir glob globpath glob2regpat getcwd haslocaldir chdir "
       "system systemlist stdpath pathshorten interrupt state")
fn_set(B("0.3"), "getbufvar setbufvar getwinvar setwinvar gettabvar settabvar gettabwinvar settabwinvar")
fn_set(B("1.10", "digraphs"), "digraph_get digraph_getlist digraph_set digraph_setlist")
fn_set(OUT("no file dialog, as in Neovim"), "browse browsedir")
fn_set(A("6.3", "evaluates Elixir"), "luaeval")
fn_set(OUT(HOST), "py3eval pyeval pyxeval perleval rubyeval")
fn_set(OUT("calls into a C library; a NIF or a port is the Elixir way"), "libcall libcallnr")
fn_set(A("6.9", "over the remote socket"), "api_info")
fn_set(B("6.6"), "chanclose chansend jobpid jobresize jobstart jobstop jobwait sockconnect stdioopen")
fn_set(B("6.9"), "serverstart serverstop")
fn_set(OUT("watches a Vimscript dictionary; subscribe to events instead"), "dictwatcheradd dictwatcherdel")
fn_set(OUT("Vimscript object identity"), "id")
fn_set(A("6.7", ELIXIR), "json_decode json_encode msgpackdump msgpackparse strpbrk strcasestr strspn strcspn "
       "strstr strchr strrchr")
fn_set(B("2.5"), "menu_get")
fn_set(B("3.2"), "prompt_appendbuf prompt_getinput")
fn_set(B("1.4"), "reg_recorded")
fn_set(OUT("test helper"), "test_garbagecollect_now")
fn_set(OUT("Windows only"), "windowsversion")


def function(r):
    name = r["tag"][:-2]
    if name in FN:
        return dict(FN[name])
    if r["group"] in FN_GROUP:
        return dict(FN_GROUP[r["group"]])
    return None


# --------------------------------------------------------------------- lua
LUA_MOD = {}


def lua_set(c, mods):
    for m in mods.split():
        LUA_MOD[m] = c


lua_set(B("7.2"), "Client vim.lsp vim.lsp.buf vim.lsp.codelens vim.lsp.document_color vim.lsp.inlay_hint "
        "vim.lsp.linked_editing_range vim.lsp.log vim.lsp.on_type_formatting vim.lsp.protocol vim.lsp.rpc "
        "vim.lsp.semantic_tokens vim.lsp.util")
lua_set(B("7.4"), "vim.lsp.completion vim.lsp.inline_completion vim.snippet")
lua_set(B("7.3"), "vim.lsp.diagnostic vim.diagnostic")
lua_set(B("7.1"), "LanguageTree Query TSNode TSQuery TSTree vim.treesitter vim.treesitter.language vim.treesitter.query")
lua_set(B("6.5"), "vim.ui vim.ui.img")
lua_set(B("6.8"), "vim.pack")
lua_set(B("8.4"), "vim.health vim.log")
lua_set(B("4.7"), "vim.filetype")
lua_set(B("6.4"), "vim.hl")
lua_set(B("6.3"), "vim.keymap vim.pos vim.range")
lua_set(B("5.9"), "vim.secure")
lua_set(B("7.7"), "vim.spell")
lua_set(B("6.6"), "vim.net SystemObj")
lua_set(B("6.7", "URI, plus API.URI"), "vim.uri")
lua_set(B("6.7", "core/glob.ex, as API.Glob"), "vim.glob")
lua_set(B("0.5", "Vim patterns for scripts"), "regex")
lua_set(A("6.1", "the compile cache"), "vim.loader")
lua_set(A("6.7", "Path and File, plus API.FS.find, root and dir"), "vim.fs")
lua_set(A("6.7", ELIXIR), "Iter IterArray vim.base64 vim.json vim.list vim.mpack vim.version VersionRange Ringbuf")
lua_set(A("6.7", "LPeg is a Lua parsing library; binary pattern matching or a parser library in Elixir"),
        "vim.lpeg vim.re Pattern")
LUA_FN = {}


def luafn_set(c, names):
    for n in names.split():
        LUA_FN[n] = c


luafn_set(B("6.3"), "vim.call() vim.cmd() vim.keycode() vim.on_key() vim.paste() vim.opt:append() vim.opt:get() "
          "vim.opt:prepend() vim.opt:remove() vim.str_byteindex() vim.str_utfindex() vim.str_utf_end() "
          "vim.str_utf_pos() vim.str_utf_start()")
luafn_set(B("6.6"), "vim.defer_fn() vim.schedule() vim.schedule_wrap() vim.wait() vim.in_fast_event() vim.system()")
luafn_set(B("6.5"), "vim.notify() vim.notify_once() vim.print() vim.ui_attach() vim.ui_detach()")
luafn_set(B("7.1"), "vim.inspect_pos() vim.show_pos()")
luafn_set(B("8.4"), "vim.deprecate()")
luafn_set(B("6.9"), "vim.rpcnotify() vim.rpcrequest()")
luafn_set(B("0.5", "Vim patterns for scripts"), "vim.regex()")
luafn_set(A("7.4", "an omni function for Elixir in .exs buffers"), "vim.lua_omnifunc()")
luafn_set(B("7.6"), "vim.text.diff()")


def lua(r):
    if r["tag"] in LUA_FN:
        return dict(LUA_FN[r["tag"]])
    if r["module"] == "vim":
        return A("6.7", ELIXIR)
    if r["module"] == "vim.text":
        return A("6.7", ELIXIR + " (String)")
    if r["module"] in LUA_MOD:
        return dict(LUA_MOD[r["module"]])
    return None


SECTIONS = {
    "functions": function,
    "lua": lua,
    "insert": lambda r: insert(r["tag"]),
    "normal": lambda r: NORMAL.get(r["tag"]),
    "objects": lambda r: objects(r["tag"]),
    "ctrl_w": lambda r: ctrl_w(r["tag"]),
    "brackets": lambda r: brackets(r["tag"]),
    "g": lambda r: G.get(r["tag"]),
    "z": lambda r: z(r["tag"]),
    "operator_pending": lambda r: operator_pending(r["tag"]),
    "visual": lambda r: visual(r["tag"]),
    "cmdline_edit": lambda r: cmdline_edit(r["tag"]),
    "ex": lambda r: ex(r["tag"], r["key"]),
    "options": lambda r: option(r["tag"]),
    "events": lambda r: event(r["tag"]),
    "api": lambda r: api(r["tag"]),
}


def main():
    inv = json.load(open(sys.argv[1]))
    out, missing = {}, []
    for sec, fn in SECTIONS.items():
        rows = []
        for r in inv[sec]:
            c = fn(r)
            if c is None:
                missing.append((sec, r["tag"], r.get("key", "")))
                continue
            assert c["kind"] == "out" or c["step"] in STEPS, (sec, r["tag"], c)
            rows.append({**r, **c})
        out[sec] = rows
    out["steps"] = STEPS
    json.dump(out, open(sys.argv[2], "w"), indent=1, ensure_ascii=False)
    for sec in SECTIONS:
        kinds = {}
        for r in out[sec]:
            kinds[r["kind"]] = kinds.get(r["kind"], 0) + 1
        print("%-18s %4d  %s" % (sec, len(out[sec]), kinds))
    if missing:
        print("UNCLASSIFIED:", len(missing))
        for m in missing:
            print("  ", m)
        sys.exit(1)


main()
