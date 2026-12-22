# A starting point for ~/.config/vim_scenic/init.exs.
#
# This file is plain Elixir, evaluated once at startup with VimScenic.API
# imported. `:config` opens yours; `:source %` style reloading is
# `:source ~/.config/vim_scenic/init.exs`.

# ── options ─────────────────────────────────────────────────────────────
# The defaults are Neovim's: a tab is eight columns and Tab types one. Set
# what you would set in a vimrc; `:set` does the same for one session.

set_option("shiftwidth", 2)
set_option("expandtab", true)
set_option("scrolloff", 2)
set_option("ignorecase", true)
set_option("smartcase", true)

# ── keys ────────────────────────────────────────────────────────────────
# VimScenic ships no leader bindings. These use Space as the leader.

map(:normal, "<Space>e", "tree.toggle")
map(:normal, "<Space>r", "tree.reveal")
map(:normal, "<Space>f", "picker.files")
map(:normal, "<Space>b", "picker.buffers")
map(:normal, "<Space>/", "picker.grep")
map(:normal, "<Space>w", "buffer.save")
map(:normal, "<Space>d", "diff.open")

# Leave insert mode by typing jk. (Keys that begin a mapping wait for the
# rest of it, as in Vim: a j alone is typed after 'timeoutlen', a second.
# set_option("timeoutlen", 300) makes the wait shorter.)
map(:insert, "jk", {:keys, "<Esc>"})

# Move between panes without the Ctrl-w prefix.
map(:normal, "<C-h>", "pane.focus_left")
map(:normal, "<C-l>", "pane.focus_right")

# ── commands ────────────────────────────────────────────────────────────
# A command gets a map with :arg (the rest of a `:` line), :bang and :count,
# and runs in its own process, so it can call anything in VimScenic.API.

define_command(
  "date.insert",
  "Insert today's date at the cursor",
  fn _args -> keys("i" <> Date.to_string(Date.utc_today()) <> "<Esc>") end,
  ex: ["Date"]
)

define_command(
  "buffer.word_count",
  "Count the words in the buffer",
  fn _args ->
    words = text() |> String.split() |> length()
    message(if words == 1, do: "1 word", else: "#{words} words")
  end,
  ex: ["Wc"]
)

define_command(
  "project.todo",
  "Find every TODO and FIXME in the project",
  fn _args -> ex("grep -s TODO|FIXME") end,
  ex: ["Todo"]
)

# ── events ──────────────────────────────────────────────────────────────
# A function called when one of Vim's events happens (`:help events` lists
# them). It is given %{event:, buf:, file:, match:, win:, data:}, and the
# editor waits for it.

# Take trailing spaces off before a file is written.
autocmd("BufWritePre", [], fn _event -> ex("%s/  *$//e") end)

# Say which file was written.
autocmd("BufWritePost", [], fn event -> message("wrote " <> event.file) end)

# ── menus ───────────────────────────────────────────────────────────────
# A command of your own can sit in a menu beside the built-in ones. A title
# there is no menu for makes a new menu.

add_menu_item("Tools", "Insert Date", "date.insert")
add_menu_item("Tools", "Word Count", "buffer.word_count")
add_menu_item("Search", "TODOs in Project", "project.todo")

# The usual editing commands have names, so the usual keys can be given to
# them without spelling out Vim's.
# map(:normal, "<C-s>", "buffer.save")
# map(:insert, "<C-s>", "buffer.save")
# map(:normal, "<C-z>", "edit.undo")

# Use the system clipboard for every yank and paste.
# ex("set clipboard=unnamedplus")
