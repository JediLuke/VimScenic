defmodule VimScenic.Core.Vim.Help do
  @moduledoc """
  What each key of the editing grammar does, in a line.

  This is the description the keys of `VimScenic.Core.Vim` carry: `:help`
  shows it, and a test holds every key the parity tables call built to
  having one. An entry is named by the index it is in and its help tag, as
  the tables are (`"normal"`/`"dd"`, `"insert"`/`"i_CTRL-W"`,
  `"visual"`/`"v_o"`), so `:help dd` and `:help i_CTRL-W` find it the way
  they do in Vim.

  In the text, `N` is the count typed before the command, `{motion}` a
  motion or text object, and `{char}` the next key typed.
  """

  alias VimScenic.Core.Vim.Table

  @type entry :: %{section: String.t(), tags: [String.t()], text: String.t()}

  @around "; with a count, N of them, and in Visual mode the selection grows by it"

  @entries [
    # ── Normal mode: moving ───────────────────────────────────────────────
    {"normal", ~w(h <Left>), "Move left N characters; stops at the start of the line"},
    {"normal", ~w(l <Right>), "Move right N characters; stops at the end of the line"},
    {"normal", ~w(<BS> CTRL-H), "Move left N characters, going back over the ends of lines"},
    {"normal", ~w(<Space>), "Move right N characters, going on over the ends of lines"},
    {"normal", ~w(j <Down> CTRL-J <NL> CTRL-N), "Move down N lines, keeping to the column"},
    {"normal", ~w(k <Up> CTRL-P), "Move up N lines, keeping to the column"},
    {"normal", ~w(+ <CR> CTRL-M), "Move down N lines, to the first non-blank character"},
    {"normal", ~w(-), "Move up N lines, to the first non-blank character"},
    {"normal", ~w(_), "Move down N-1 lines, to the first non-blank character"},
    {"normal", ~w(0 <Home>), "Move to the first character of the line"},
    {"normal", ~w(^), "Move to the first non-blank character of the line"},
    {"normal", ~w($ <End>), "Move to the end of the line, N-1 lines further down"},
    {"normal", ~w(bar), "Move to screen column N"},
    {"normal", ~w(w <S-Right>), "Move forward N words"},
    {"normal", ~w(W), "Move forward N WORDS (runs of characters that are not blank)"},
    {"normal", ~w(b <S-Left>), "Move back N words"},
    {"normal", ~w(B), "Move back N WORDS"},
    {"normal", ~w(e), "Move forward to the end of the Nth word"},
    {"normal", ~w(E), "Move forward to the end of the Nth WORD"},
    {"normal", ~w(f), "Move to the Nth {char} to the right"},
    {"normal", ~w(F), "Move to the Nth {char} to the left"},
    {"normal", ~w(t), "Move to just before the Nth {char} to the right"},
    {"normal", ~w(T), "Move to just after the Nth {char} to the left"},
    {"normal", ~w(;), "Repeat the last f, t, F or T, N times"},
    {"normal", ~w(,), "Repeat the last f, t, F or T the other way, N times"},
    {"normal", ~w({), "Move back N paragraphs"},
    {"normal", ~w(}), "Move forward N paragraphs"},
    {"normal", ~w(%), "Move to the bracket that matches the one under or after the cursor"},
    {"normal", ~w(N%), "Move to the line N percent of the way through the text"},
    {"normal", ~w(G), "Go to line N; with no count, the last line"},
    {"normal", ~w(H), "Go to the Nth line from the top of the window"},
    {"normal", ~w(M), "Go to the middle line of the window"},
    {"normal", ~w(L), "Go to the Nth line from the bottom of the window"},
    {"normal", ~w(<LeftMouse>),
     "Put the cursor where the pointer is, and give that window the keyboard"},
    # ── Normal mode: searching ────────────────────────────────────────────
    {"normal", ~w(/), "Search forward for the Nth match of {pattern}"},
    {"normal", ~w(/<CR>), "Search forward for the last pattern again"},
    {"normal", ~w(?), "Search backward for the Nth match of {pattern}"},
    {"normal", ~w(?<CR>), "Search backward for the last pattern again"},
    {"normal", ~w(n), "Repeat the last search, N times"},
    {"normal", ~w(N), "Repeat the last search the other way, N times"},
    {"normal", ~w(star), "Search forward for the word under or after the cursor"},
    {"normal", ~w(#), "Search backward for the word under or after the cursor"},
    {"normal", ~w(CTRL-L), "Stop highlighting the last search"},
    # ── Normal mode: scrolling ────────────────────────────────────────────
    {"normal", ~w(CTRL-F <PageDown> <S-Down>), "Scroll down a page"},
    {"normal", ~w(CTRL-B <PageUp> <S-Up>), "Scroll up a page"},
    {"normal", ~w(CTRL-\\_CTRL-N CTRL-\\_CTRL-G),
     "Go to Normal mode: here, drop what was half typed"},
    {"normal", ~w(CTRL-D), "Scroll down half a page"},
    {"normal", ~w(CTRL-U), "Scroll up half a page"},
    {"normal", ~w(CTRL-E), "Scroll the window N lines down the text"},
    {"normal", ~w(CTRL-Y), "Scroll the window N lines up the text"},
    # ── Normal mode: inserting ────────────────────────────────────────────
    {"normal", ~w(i), "Insert text before the cursor, N times"},
    {"normal", ~w(a), "Append text after the cursor, N times"},
    {"normal", ~w(I), "Insert text before the first non-blank character of the line, N times"},
    {"normal", ~w(A), "Append text at the end of the line, N times"},
    {"normal", ~w(o), "Open N lines below the cursor's and insert text"},
    {"normal", ~w(O), "Open N lines above the cursor's and insert text"},
    # ── Normal mode: changing ─────────────────────────────────────────────
    {"normal", ~w(d), "Delete the text {motion} covers, into the register"},
    {"normal", ~w(dd), "Delete N lines, into the register"},
    {"normal", ~w(D), "Delete to the end of the line, and N-1 lines more"},
    {"normal", ~w(x <Del>), "Delete N characters under and after the cursor"},
    {"normal", ~w(X), "Delete N characters before the cursor"},
    {"normal", ~w(c), "Delete the text {motion} covers and insert in its place"},
    {"normal", ~w(cc S), "Change N lines: delete their text and insert"},
    {"normal", ~w(C), "Change to the end of the line, and N-1 lines more"},
    {"normal", ~w(s), "Change N characters: delete them and insert"},
    {"normal", ~w(r), "Replace N characters with {char}"},
    {"normal", ~w(~), "Switch the case of N characters and move past them"},
    {"normal", ~w(J), "Join N lines (two at least), with a space where Vim puts one"},
    {"normal", ~w(<), "Shift the lines {motion} covers one 'shiftwidth' left"},
    {"normal", ~w(<<), "Shift N lines one 'shiftwidth' left"},
    {"normal", ~w(>), "Shift the lines {motion} covers one 'shiftwidth' right"},
    {"normal", ~w(>>), "Shift N lines one 'shiftwidth' right"},
    {"normal", ~w(.), "Repeat the last change; a count takes the place of its own"},
    {"normal", ~w(u), "Undo N changes"},
    {"normal", ~w(CTRL-R), "Redo N changes that were undone"},
    {"normal", ["q"],
     "Record the keys typed from here on into register {0-9a-zA-Z\"} (a capital adds to it); q again ends the recording"},
    {"normal", ["@"], "Run the keys in register {a-z} N times, as if they were typed"},
    {"normal", ["@@"], "Run the register that @ ran last, N times"},
    {"normal", ["@:"], "Run the last command line again, N times"},
    {"normal", ~w(CTRL-O),
     "Go back N places in the jump list: to where the cursor was before the jumps that brought it here"},
    {"normal", ["CTRL-I", "<Tab>"], "Go forward N places in the jump list, after CTRL-O"},
    # ── Normal mode: registers ────────────────────────────────────────────
    # ── Normal mode: marks ────────────────────────────────────────────────
    {"normal", ~w(m),
     "Set mark {mark} at the cursor: a to z for this buffer, A to Z for the editor (with the file); ' and ` the place before the last jump; [ ] < >"},
    {"normal", ["'"],
     "Go to the first non-blank of the line mark {mark} is on; a mark A to Z may be in another file, which is opened"},
    {"normal", ["`"], "Go to mark {mark}, the line and the column"},
    {"normal", ["''"], "Go to the line the cursor was on before the last jump"},
    {"normal", ["``"], "Go to where the cursor was before the last jump"},
    {"normal", ["'[", "`["], "Go to the start of the text last changed, yanked or put"},
    {"normal", ["']", "`]"], "Go to the end of the text last changed, yanked or put"},
    {"normal", ["'<", "`<"], "Go to the start of the last Visual area"},
    {"normal", ["'>", "`>"], "Go to the end of the last Visual area"},
    {"normal", ["'{", "`{"], "Go to the start of the paragraph the cursor is in"},
    {"normal", ["'}", "`}"], "Go to the end of the paragraph the cursor is in"},
    {"normal", ~w(quote),
     "Use register {register} for the delete, yank or put that follows: a to z (A to Z adds), 0 the last yank, 1 to 9 and - what was deleted, _ keeps nothing, + the clipboard, * the selection, = an Elixir expression; . : % and / can only be put from"},
    {"normal", ~w(y), "Yank (copy) the text {motion} covers into the register"},
    {"normal", ~w(yy), "Yank N lines into the register"},
    {"normal", ~w(Y), "Yank to the end of the line, as y$ (a default binding, as in Neovim)"},
    {"normal", ~w(p), "Put the register's text after the cursor, N times"},
    {"normal", ~w(P), "Put the register's text before the cursor, N times"},
    # ── Normal mode: the rest ─────────────────────────────────────────────
    {"normal", ~w(count), "A count N for the command that follows"},
    {"normal", ~w(v), "Start selecting characters (Visual mode)"},
    {"normal", ~w(CTRL-V),
     "Start selecting a block: the rectangle between where the cursor is and where it goes"},
    {"normal", ~w(V), "Start selecting whole lines (Visual mode, by line)"},
    {"normal", ~w(:), "Open the command line"},
    {"normal", ~w(N:), "Open the command line with the range of N lines from the cursor"},
    {"normal", ~w(ZZ), "Write the buffer if it is changed, and close the window"},
    {"normal", ~w(ZQ), "Close the window without writing"},
    {"normal", ~w(CTRL-C), "Call off the command being typed"},
    {"normal", ~w(CTRL-G),
     "Show the file's name, whether it is changed, how many lines it has and how far down the cursor is"},
    {"normal", ~w(CTRL-W), "Begin a window command: see the CTRL-W entries"},
    {"normal", ~w(g), "Begin a g command: see the g entries"},
    {"normal", ~w(z), "Begin a z command: see the z entries"},
    {"normal", ["["], "Begin a square-bracket command: see [c"},
    {"normal", ["]"], "Begin a square-bracket command: see ]c"},
    # ── g, z and square brackets ──────────────────────────────────────────
    {"g", ~w(gg), "Go to line N; with no count, the first line"},
    {"g", ~w(g_), "Move to the last non-blank character of the line, N-1 lines further down"},
    {"g", ~w(gj), "Move down N lines (lines do not wrap yet, so as j does)"},
    {"g", ~w(gk), "Move up N lines (lines do not wrap yet, so as k does)"},
    {"g", ~w(gu), "Make the text {motion} covers lower case"},
    {"g", ~w(gU), "Make the text {motion} covers upper case"},
    {"g", ~w(g~), "Switch the case of the text {motion} covers"},
    {"g", ~w(gv), "Select again what was last selected"},
    {"g", ~w(gh gH g_CTRL-H),
     "Start Select mode, by characters, lines or as a block: what is typed then takes the place of the selection"},
    {"g", ~w(gV),
     "At the end of a mapping made for Select mode: do not select the last area again"},
    {"g", ["g;"], "Go back N places in the change list: to where earlier changes were made"},
    {"g", ["g,"], "Go forward N places in the change list, after g;"},
    {"g", ["gi"], "Insert text where Insert mode was last left, N times"},
    {"g", ["g'"], "Go to the line of mark {mark}, and leave the mark ' as it is"},
    {"g", ["g`"], "Go to mark {mark}, and leave the mark ' as it is"},
    {"z", ~w(zt z<CR>), "Scroll so that the cursor's line is at the top of the window"},
    {"z", ~w(zz z.), "Scroll so that the cursor's line is in the middle of the window"},
    {"z", ~w(zb z-), "Scroll so that the cursor's line is at the bottom of the window"},
    {"z", ~w(zy), "Yank, as y does; of a block, without the white space at the end of its lines"},
    {"z", ~w(zp zP), "Put, as p and P do; a block goes in without spaces after its lines"},
    {"brackets", ["]'"], "Go to the first non-blank of the Nth next line with a mark a to z"},
    {"brackets", ["['"], "Go to the first non-blank of the Nth line before with a mark a to z"},
    {"brackets", ["]`"], "Go to the Nth next mark a to z"},
    {"brackets", ["[`"], "Go to the Nth mark a to z before the cursor"},
    {"brackets", ["]c"], "Go to the next change, in the differ"},
    {"brackets", ["[c"], "Go to the previous change, in the differ"},
    # ── Window commands ───────────────────────────────────────────────────
    {"ctrl_w", ~w(CTRL-W_s CTRL-W_CTRL-S), "Split the window, one above the other"},
    {"ctrl_w", ~w(CTRL-W_v CTRL-W_CTRL-V), "Split the window, side by side"},
    {"ctrl_w", ~w(CTRL-W_h CTRL-W_CTRL-H CTRL-W_<Left>), "Go to the window on the left"},
    {"ctrl_w", ~w(CTRL-W_j CTRL-W_CTRL-J CTRL-W_<Down>), "Go to the window below"},
    {"ctrl_w", ~w(CTRL-W_k CTRL-W_CTRL-K CTRL-W_<Up>), "Go to the window above"},
    {"ctrl_w", ~w(CTRL-W_l CTRL-W_CTRL-L CTRL-W_<Right>), "Go to the window on the right"},
    {"ctrl_w", ~w(CTRL-W_w CTRL-W_CTRL-W), "Go to the next window"},
    {"ctrl_w", ~w(CTRL-W_W), "Go to the previous window"},
    {"ctrl_w", ~w(CTRL-W_p), "Go to the window that had the keyboard before this one"},
    {"ctrl_w", ~w(CTRL-W_c), "Close the window; its buffer stays open"},
    {"ctrl_w", ~w(CTRL-W_q), "Close the window, or quit when it is the last"},
    {"ctrl_w", ~w(CTRL-W_o CTRL-W_CTRL-O), "Close every other window"},
    # ── Visual mode ───────────────────────────────────────────────────────
    {"visual", ~w(v_<Esc> v_CTRL-C), "Stop selecting"},
    {"visual", ~w(v_v), "Select by character, or stop selecting when already doing so"},
    {"visual", ~w(v_V), "Select whole lines, or stop selecting when already doing so"},
    {"visual", ~w(v_CTRL-V), "Select a block, or stop selecting when already doing so"},
    {"visual", ~w(v_o), "Go to the other end of the selection"},
    {"visual", ~w(v_CTRL-G), "Go from Visual mode to Select mode, or back"},
    {"visual", ~w(v_<BS> v_CTRL-H),
     "In Select mode: delete the selection; in Visual mode: move left, as h does"},
    {"visual", ~w(v_CTRL-O), "In Select mode: Visual mode for one command"},
    {"visual", ~w(v_CTRL-\\_CTRL-N v_CTRL-\\_CTRL-G), "Stop selecting and go to Normal mode"},
    {"visual", ~w(v_gv),
     "Select the area that was selected before this one, which then is the one remembered"},
    {"visual", ~w(v_O),
     "Go to the other corner of a block on the same line; to the other end of any other selection"},
    {"visual", ~w(v_r), "Make every character of the selection the one typed next"},
    {"visual", ~w(v_b_I), "Type at the left edge of every line of a block"},
    {"visual", ~w(v_b_A), "Type after the right edge of every line of a block"},
    {"visual", ~w(v_:), "Open the command line with the range of the selected lines"},
    {"visual", ~w(v_d v_x), "Delete the selection, into the register"},
    {"visual", ~w(v_D v_X), "Delete the selected lines whole"},
    {"visual", ~w(v_y), "Yank the selection into the register"},
    {"visual", ~w(v_Y), "Yank the selected lines whole"},
    {"visual", ~w(v_c v_s), "Delete the selection and insert in its place"},
    {"visual", ~w(v_C v_S v_R), "Change the selected lines whole"},
    {"visual", ~w(v_p),
     "Put the register's text in place of the selection; what it replaced goes into the unnamed register"},
    {"visual", ~w(v_P),
     "Put the register's text in place of the selection, and leave the registers as they were"},
    {"visual", ~w(v_J), "Join the selected lines"},
    {"visual", ["v_<"], "Shift the selected lines N 'shiftwidth's left"},
    {"visual", ["v_>"], "Shift the selected lines N 'shiftwidth's right"},
    {"visual", ~w(v_u), "Make the selection lower case"},
    {"visual", ~w(v_U), "Make the selection upper case"},
    {"visual", ~w(v_~), "Switch the case of the selection"},
    # ── Text objects, after an operator and in Visual mode ────────────────
    {"objects", ~w(v_aw), "A word and the white space after it, or before it" <> @around},
    {"objects", ~w(v_iw), "A word, or a run of white space" <> @around},
    {"objects", ~w(v_aW), "A WORD and the white space after it, or before it" <> @around},
    {"objects", ~w(v_iW), "A WORD, or a run of white space" <> @around},
    {"objects", ~w(v_ap), "A paragraph and the blank lines after it, or before it" <> @around},
    {"objects", ~w(v_ip), "A paragraph, or a run of blank lines" <> @around},
    {"objects", ["v_aquote", "v_a'", "v_a`"],
     "A quoted string on the line with its quotes, and the white space after it"},
    {"objects", ["v_iquote", "v_i'", "v_i`"],
     "What is between the quotes of a string on the line; with a count of 2, the quotes too"},
    {"objects", ["v_a(", "v_a)", "v_ab"],
     "A ( ) block with its brackets; with a count, the Nth block out"},
    {"objects", ["v_i(", "v_i)", "v_ib"],
     "What is inside a ( ) block; with a count, the Nth block out"},
    {"objects", ["v_a[", "v_a]"], "A [ ] block with its brackets; with a count, the Nth block out"},
    {"objects", ["v_i[", "v_i]"], "What is inside a [ ] block; with a count, the Nth block out"},
    {"objects", ["v_a<", "v_a>"], "A < > block with its brackets; with a count, the Nth block out"},
    {"objects", ["v_i<", "v_i>"], "What is inside a < > block; with a count, the Nth block out"},
    {"objects", ["v_a{", "v_a}", "v_aB"],
     "A { } block with its brackets; with a count, the Nth block out"},
    {"objects", ["v_i{", "v_i}", "v_iB"],
     "What is inside a { } block; with a count, the Nth block out"},
    # ── Insert mode ───────────────────────────────────────────────────────
    {"insert", ~w(i_<Esc> i_CTRL-[ i_CTRL-C), "End the insert and go back to Normal mode"},
    {"insert", ~w(i_<CR> i_CTRL-M i_CTRL-J i_<NL>),
     "Begin a new line, indented as this one when 'autoindent' is set"},
    {"insert", ~w(i_<Tab> i_CTRL-I),
     "Insert a tab; with 'expandtab', spaces to the next 'shiftwidth' stop"},
    {"insert", ~w(i_<BS> i_CTRL-H),
     "Delete the character before the cursor; in an indent, back to the last 'shiftwidth' stop"},
    {"insert", ~w(i_<Del>), "Delete the character under the cursor"},
    {"insert", ~w(i_CTRL-W), "Delete the word before the cursor"},
    {"insert", ~w(i_CTRL-U),
     "Delete what is before the cursor on the line: back to the indent, then the indent"},
    {"insert", ~w(i_CTRL-R),
     "Insert the text of register {register}: one line as if typed, several lines of a named register as they are; = asks for an Elixir expression"},
    {"insert", ~w(i_CTRL-R_CTRL-R), "Insert the text of register {register}, as CTRL-R does"},
    {"insert", ~w(i_CTRL-R_CTRL-O),
     "Put register {register} before the cursor as it is, with no indent added; whole lines go above this line"},
    {"insert", ~w(i_CTRL-R_CTRL-P),
     "As CTRL-R CTRL-O, and give what is put the indent of this line"},
    {"insert", ~w(i_CTRL-^),
     "Switch :lmap mappings on or off for what is typed ('iminsert'), when there are any"},
    {"insert", ~w(i_<Left>), "Move the cursor left"},
    {"insert", ~w(i_<Right>), "Move the cursor right"},
    {"insert", ~w(i_<Up>), "Move the cursor up a line"},
    {"insert", ~w(i_<Down>), "Move the cursor down a line"},
    {"insert", ~w(i_<Home>), "Move the cursor to the start of the line"},
    {"insert", ~w(i_<End>), "Move the cursor to the end of the line"},
    {"insert", ~w(i_<LeftMouse>), "Put the cursor where the pointer is and go on inserting there"},
    {"insert", ~w(i_<ScrollWheelDown>), "Scroll the window under the pointer down the text"},
    {"insert", ~w(i_<ScrollWheelUp>), "Scroll the window under the pointer up the text"},
    # ── The command line ──────────────────────────────────────────────────
    {"cmdline_edit", ~w(c_<CR> c_CTRL-M c_CTRL-J c_<NL>), "Run the command line"},
    {"cmdline_edit", ~w(c_<Esc> c_CTRL-[ c_CTRL-C), "Leave the command line without running it"},
    {"cmdline_edit", ~w(c_<BS> c_CTRL-H),
     "Delete the character before the cursor; on an empty line, leave the command line"},
    {"cmdline_edit", ~w(c_<Del>), "Delete the character under the cursor"},
    {"cmdline_edit", ~w(c_CTRL-W), "Delete the word before the cursor"},
    {"cmdline_edit", ~w(c_CTRL-U), "Delete what is before the cursor"},
    {"cmdline_edit", ~w(c_CTRL-^),
     "Switch :lmap mappings on or off for a search being typed ('imsearch', or 'iminsert')"},
    {"cmdline_edit", ~w(c_<Left>), "Move the cursor left"},
    {"cmdline_edit", ~w(c_<Right>), "Move the cursor right"},
    {"cmdline_edit", ~w(c_CTRL-B c_<Home>), "Move the cursor to the start of the command line"},
    {"cmdline_edit", ~w(c_CTRL-E c_<End>), "Move the cursor to the end of the command line"},
    {"cmdline_edit", ~w(c_<Up> c_CTRL-P), "Recall the command line run before this one"},
    {"cmdline_edit", ~w(c_<Down> c_CTRL-N), "Recall the command line run after this one"},
    {"cmdline_edit", ~w(c_<Tab> c_CTRL-I c_wildchar),
     "Complete the command's name, or the file name after a command that takes one"},
    {"cmdline_edit", ~w(c_CTRL-R), "Insert the text of register {regname}"},
    {"cmdline_edit", ~w(c_CTRL-R_CTRL-R),
     "Insert register {regname}; or with CTRL-W, CTRL-A, CTRL-F or CTRL-L the word, the WORD, the file name or the line under the cursor"},
    {"cmdline_edit", ~w(c_CTRL-R_CTRL-O), "Insert register {regname}, as CTRL-R does"}
  ]

  # In Visual mode the objects are the same keys with the same help tags.
  @all (for {section, tags, text} <- @entries do
          %{section: section, tags: tags, text: text}
        end) ++
         (for {"objects", tags, text} <- @entries do
            %{section: "visual", tags: tags, text: text}
          end)

  @by_tag (for entry <- @all, tag <- entry.tags, into: %{} do
             {{entry.section, tag}, entry.text}
           end)

  # Tags that spell a key out in words, and entries that stand for several keys.
  @written %{
    "quote" => "\"{register}",
    "star" => "*",
    "bar" => "|",
    "count" => "1 … 9",
    "N%" => "{count}%",
    "N:" => "{count}:",
    "CTRL-W" => "CTRL-W {char}",
    "g" => "g{char}",
    "z" => "z{char}",
    "[" => "[{char}",
    "]" => "]{char}",
    "/" => "/{pattern}<CR>",
    "?" => "?{pattern}<CR>",
    "c_wildchar" => "'wildchar'",
    "v_aquote" => "a\"",
    "v_iquote" => "i\""
  }

  @doc "Every entry: the index it is in, its help tags and its line of help."
  @spec all() :: [entry]
  def all, do: @all

  @doc """
  The line of help for a key, by the index it is in and its help tag.

      iex> VimScenic.Core.Vim.Help.text("normal", "dd")
      "Delete N lines, into the register"
      iex> VimScenic.Core.Vim.Help.text("normal", "gq")
      nil
  """
  @spec text(String.t(), String.t()) :: String.t() | nil
  def text(section, tag), do: Map.get(@by_tag, {section, tag})

  @doc """
  The keys of an entry as Vim's manual writes them.

      iex> VimScenic.Core.Vim.Help.keys("normal", "d")
      "[\\"x]d{motion}"
      iex> VimScenic.Core.Vim.Help.keys("insert", "i_CTRL-W")
      "CTRL-W"
  """
  @spec keys(String.t(), String.t()) :: String.t()
  def keys(section, tag) do
    case Enum.find(Table.all(), &(&1.section == section and &1.tag == tag)) do
      %{key: key} -> key
      # an entry the key table leaves out: the mouse, a count, a table of keys
      nil -> Map.get(@written, tag) || String.replace(tag, ~r/^[ivc]_/, "")
    end
  end
end
