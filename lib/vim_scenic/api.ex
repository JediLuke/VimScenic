defmodule VimScenic.API do
  @moduledoc """
  The editor's public API.

  This is what `init.exs`, evaluated Elixir (`:eval`), tests and other tools
  use. It talks to the running workspace; nothing here exposes a pid, a
  Scenic graph or a PubSub source.

  Lines and columns are one-based, as the status line shows them.

      import VimScenic.API

      keys("ggdG")
      ex("vsplit lib/app.ex")
      command("tree.toggle")
      text() |> String.length()
  """

  alias VimScenic.Core.{Typeahead, VimRegex}

  alias VimScenic.Runtime.{
    Commands,
    Document,
    Events,
    Mappings,
    Options,
    Session,
    Vars,
    Workspace
  }

  # ── doing things ────────────────────────────────────────────────────────

  @doc "Feed keys in Vim notation (`\"ciwfoo<Esc>\"`, `\"<C-w>v\"`) and wait for them to be handled."
  @spec keys(String.t()) :: :ok
  def keys(string), do: Workspace.keys(string)

  @doc "Run a `:` command line, without the colon."
  @spec ex(String.t()) :: :ok | {:error, String.t() | nil}
  def ex(text), do: Workspace.ex(text)

  @doc "Run a named command, as the command bar does."
  @spec command(String.t(), map | String.t()) :: :ok | {:error, String.t() | nil}
  def command(name, args \\ %{})
  def command(name, arg) when is_binary(arg), do: Workspace.command(name, %{arg: arg})
  def command(name, args) when is_map(args), do: Workspace.command(name, args)

  @doc "Open a file in the focused pane."
  @spec open(Path.t()) :: :ok | {:error, String.t() | nil}
  def open(path), do: Workspace.command("buffer.edit", %{arg: path})

  @doc "Show a message in the echo area."
  @spec message(term) :: :ok
  def message(text) do
    text = if is_binary(text), do: text, else: inspect(text, pretty: true)
    Workspace.update(fn s -> {Session.info(s, text), :ok} end)
  end

  # ── reading ─────────────────────────────────────────────────────────────

  @doc """
  The mode: `:normal`, `:insert`, `:visual`, `:visual_line`, `:visual_block`,
  `:select`, `:select_line`, `:select_block` or `:cmdline`.
  """
  def mode, do: Workspace.read(&VimScenic.Core.Vim.shown(&1.vim))

  @doc "The message in the echo area, or nil."
  def message, do: Workspace.read(&(&1.message && &1.message.text))

  @doc "The project directory."
  def root, do: Workspace.read(& &1.root)

  @doc "The focused pane's id."
  def focused, do: Workspace.read(&Session.focus/1)

  @doc """
  Every pane: `%{id:, winid:, winnr:, focused:, rect:, buffer:, name:, path:,
  kind:, cursor:}`.

  A window has two numbers, as in Vim. `winid` is its own for as long as it
  lives and is never given to another window (1000 upward); `winnr` is its
  place among the windows now, from 1, and changes as windows open and
  close. `buffer` is the number of the buffer it shows.
  """
  def panes do
    Workspace.read(fn s ->
      rects = Session.rects(s)

      for pane <- VimScenic.Core.Layout.panes(s.layout) do
        {doc_id, doc} = Session.doc_of(s, pane)
        info = Document.info(doc.pid)
        view = Document.view(doc.pid, pane)
        {line, col} = view.cursor

        %{
          id: pane,
          winid: Session.winid(pane),
          winnr: Session.winnr(s, pane),
          focused: pane == Session.focus(s),
          rect: rects[pane],
          buffer: doc_id,
          name: info.name,
          path: info.path,
          kind: info.kind,
          dirty: info.dirty,
          cursor: {line + 1, col + 1},
          top: view.top + 1
        }
      end
    end)
  end

  @doc "One pane, the focused one by default."
  def pane(id \\ nil) do
    id = id || focused()
    Enum.find(panes(), &(&1.id == id))
  end

  @doc """
  Every buffer: `%{id:, name:, path:, kind:, dirty:, lines:, listed:,
  changedtick:}`, the tree and the lists among them.

  `id` is the buffer's number, which no other buffer is given in the same
  run. `listed` is whether `:ls` shows it: the buffers you edit are, the
  tree, the lists and the help page are not. `changedtick` counts the
  changes to its text.
  """
  def buffers, do: Workspace.read(&Session.documents/1)

  @doc "The whole text of the buffer in a pane, lines joined with newlines."
  def text(pane \\ nil), do: pane |> lines(1, :all) |> Enum.join("\n")

  @doc "Lines `first..first+count-1` of the buffer in a pane. `count` may be `:all`."
  def lines(pane \\ nil, first, count) do
    Workspace.read(fn s ->
      {_, doc} = Session.doc_of(s, pane)
      count = if count == :all, do: Document.info(doc.pid).lines, else: count
      Document.lines(doc.pid, first - 1, count)
    end)
  end

  @doc "The cursor of a pane as `{line, column}`."
  def cursor(pane \\ nil), do: pane(pane).cursor

  @doc """
  Where a mark is, as `{line, column}` counted as `cursor/1` counts them,
  or nil when it is not set here: `"a"` to `"z"`, the marks Vim keeps
  itself (`"'"`, `"["`, `"]"`, `"<"`, `">"`, `"."`, `"^"`, `"\\""`), and
  those of `"A"` to `"Z"` that are in this buffer. The column is brought
  into the line, as Vim's `getpos()` brings it.

      mark("a")
  """
  @spec mark(String.t()) :: {pos_integer, pos_integer} | nil
  def mark(name) when is_binary(name) do
    Workspace.read(fn s ->
      case List.keyfind(Session.marks(s), if(name == "`", do: "'", else: name), 0) do
        {_, {line, col}, _} ->
          {id, _} = Session.doc_of(s)
          # (a mark in another file is not a place in this one)
          if match?(%{doc: other} when other != id, s.file_marks[name]),
            do: nil,
            else: {line + 1, col + 1}

        nil ->
          nil
      end
    end)
  end

  @doc """
  The marks that are set, in the order `:marks` lists them: each
  `%{name:, line:, column:, text:}`, where `text` is the line the mark is
  on, or the name of the file for a mark in another one.
  """
  @spec marks() :: [map]
  def marks do
    Workspace.read(fn s ->
      for {name, {line, col}, text} <- Session.marks(s),
          do: %{name: name, line: line + 1, column: col + 1, text: text}
    end)
  end

  @doc """
  The register keys are being recorded into with `q`, or `""`: Vim's
  `reg_recording()`.
  """
  @spec reg_recording() :: String.t()
  def reg_recording, do: Workspace.read(&(VimScenic.Runtime.Macros.recording(&1) || ""))

  @doc "The register whose keys are being read (`@`), or `\"\"`: Vim's `reg_executing()`."
  @spec reg_executing() :: String.t()
  def reg_executing, do: Workspace.read(&(VimScenic.Runtime.Macros.executing(&1) || ""))

  @doc "The register that was last recorded into, or `\"\"`: Vim's `reg_recorded()`."
  @spec reg_recorded() :: String.t()
  def reg_recorded, do: Workspace.read(&(VimScenic.Runtime.Macros.recorded(&1) || ""))

  @doc """
  The jump list of the focused window, oldest place first, and where in it
  the window is: `{places, index}`, each place `%{line:, column:, text:}`
  counted as `cursor/1` counts them, with the text of its line or, for a
  place in another buffer, that buffer's name. `index` counts from 0; at
  the length of the list, the window has not gone back. Vim's
  `getjumplist()`.
  """
  @spec jumplist() :: {[map], non_neg_integer}
  def jumplist, do: Workspace.read(&places(Session.lists(&1).jumps))

  @doc "The change list of the focused buffer, as `jumplist/0` gives the jump list: Vim's `getchangelist()`."
  @spec changelist() :: {[map], non_neg_integer}
  def changelist, do: Workspace.read(&places(Session.lists(&1).changes))

  defp places({places, index}) do
    {for(
       %{at: {line, col}, text: text} <- places,
       do: %{line: line + 1, column: col + 1, text: text}
     ), index}
  end

  @doc """
  Set a mark, at the cursor or at `{line, column}`: a letter, `"'"`,
  `"["`, `"]"`, `"<"` or `">"`. A capital names this file for the whole
  editor: a jump to it from another buffer comes back here.

      set_mark("a")
      set_mark("B", {10, 1})
  """
  @spec set_mark(String.t(), {pos_integer, pos_integer} | nil) :: :ok | {:error, String.t()}
  def set_mark(name, pos \\ nil) when is_binary(name) do
    cmd =
      case pos do
        nil -> {:set_mark, name}
        {line, col} -> {:set_mark, name, {max(line - 1, 0), max(col - 1, 0)}}
      end

    Workspace.update(fn s ->
      case Session.buf(s, cmd) do
        {:ok, s} -> {s, :ok}
        {:error, s} -> {s, {:error, "E474: Invalid argument: #{name}"}}
      end
    end)
  end

  @doc """
  Delete marks, by name: `delete_marks(["a", "B"])`. The mark `'` cannot
  be deleted.
  """
  @spec delete_marks([String.t()]) :: :ok
  def delete_marks(names) when is_list(names) do
    Workspace.update(fn s -> {Session.delete_marks(s, names -- ["'", "`"]), :ok} end)
  end

  @doc """
  The text in a register, or nil when it holds none: Vim's `getreg()`. The
  unnamed register is `"\\""`, and the rest are Vim's: `"0"` the last yank,
  `"1"` to `"9"` deletes of a line or more, `"-"` smaller ones, `"a"` to
  `"z"`, `"+"` the clipboard and `"*"` the selection, `"."` the last
  inserted text, `":"` the last command line, `"%"` the name of the file,
  `"/"` the last search pattern.

      register("0")
  """
  def register(name \\ "\"") do
    Workspace.read(fn s ->
      case Session.get_register(s, name) do
        nil -> nil
        %{text: text} -> text
      end
    end)
  end

  @doc """
  Whether a register holds whole lines (`:line`) or characters (`:char`),
  or nil when it holds nothing: Vim's `getregtype()`.
  """
  @spec register_type(String.t()) :: :line | :char | nil
  def register_type(name \\ "\"") do
    Workspace.read(fn s ->
      case Session.get_register(s, name) do
        nil -> nil
        %{linewise: true} -> :line
        %{} -> :char
      end
    end)
  end

  @doc """
  Put text in a register: Vim's `setreg()`. Nothing is shifted, as nothing
  was deleted. `linewise: true` makes it whole lines (so does a text that
  ends in a line break); a capital letter adds to its register. `"/"` sets
  the last search pattern; the other read-only registers are refused.

      set_register("a", "one two")
      set_register("b", "a whole line", linewise: true)
  """
  @spec set_register(String.t(), String.t(), keyword) :: :ok | {:error, String.t()}
  def set_register(name, text, opts \\ []) when is_binary(name) and is_binary(text) do
    linewise = opts[:linewise] || String.ends_with?(text, "\n")
    value = %{text: String.trim_trailing(text, "\n"), linewise: !!linewise}

    Workspace.update(fn s ->
      cond do
        name in [".", ":", "%", "#", "="] ->
          {s, {:error, "E354: Invalid register name: '#{name}'"}}

        not (VimScenic.Core.Registers.writable?(name) or name == "/") ->
          {s, {:error, "E354: Invalid register name: '#{name}'"}}

        true ->
          {Session.put_register(s, name, value), :ok}
      end
    end)
  end

  @doc """
  Have a function called when one of Vim's events happens: an autocommand.

      autocmd("BufWritePre", [], fn event -> message("writing " <> event.file) end)
      autocmd(["InsertEnter", "InsertLeave"], [], fn %{event: event} -> … end)
      autocmd("TextChanged", [buffer: true], fn _ -> … end)

  `events` is an event's name or a list of names, any of Neovim's (an event
  VimScenic does not fire yet is accepted and waits for the step that
  builds what it is about; `:help` lists the ones that fire). `opts`:

    * `buffer: number` or `buffer: true` (the current buffer): only that
      buffer's events, and the handler goes when the buffer does
    * `nested: true`: what the handler does announces its own events, as
      Vim's `++nested`; otherwise it announces nothing
    * `once: true`: the handler is taken away when it has run once

  The function is given `%{id:, event:, group:, buf:, file:, match:, win:,
  data:}`: the buffer the event is about, its name, what a pattern would be
  matched against, a window id, and the fields Vim puts in `v:event`. It may
  call the API. Returning `:delete` takes it away. Handlers of an event run
  in the order they were added, and the editor waits for each: no key is
  read until the last has returned (`Ctrl-C` stops one that does not).

  Some handlers decide what happens next, through the value Vim uses:
  `set_var(:v, "char", "X")` in a handler of `InsertCharPre` is what gets
  typed, `set_var(:v, "event", %{abort: true})` in one of `CmdlineLeave`
  calls the command off, `set_var(:v, "fcs_choice", "reload")` in one of
  `FileChangedShell` reads the file again. A handler of a `…Pre` event that
  raises calls off what was about to happen. And some may not do some
  things (`InsertCharPre` and `TextYankPost` may not change the text): the
  call that tries returns Vim's error.

  Returns `{:ok, id}`; `del_autocmd(id)` takes the handler away.
  (`:autocmd`, patterns and groups are step 6.2 of the parity plan.)
  """
  @spec autocmd(String.t() | [String.t()], keyword, (map -> term)) ::
          {:ok, pos_integer} | {:error, String.t()}
  def autocmd(events, opts \\ [], fun) when is_function(fun, 1) do
    Workspace.update(fn s ->
      case Events.add(s, events, opts, fun) do
        {:ok, s, id} -> {s, {:ok, id}}
        {:error, message} -> {s, {:error, message}}
      end
    end)
  end

  @doc "Take away a handler `autocmd/3` added."
  @spec del_autocmd(pos_integer) :: :ok
  def del_autocmd(id), do: Workspace.update(fn s -> {Events.remove(s, id), :ok} end)

  @doc """
  The handlers there are, in the order they run, for one event or for all:
  `%{id:, event:, buffer:, nested:, once:}`.
  """
  @spec autocmds(String.t() | nil) :: [map]
  def autocmds(event \\ nil), do: Workspace.read(&Events.list(&1, event))

  @doc """
  Have the calling process told of every change to a buffer's text (the
  focused one, or the buffer with that number). After each change it is sent
  `{:buffer_changes, buffer, changes}`: the bytes that went and what came,
  in the numbers Neovim gives `on_bytes` and `on_lines` (see
  `t:VimScenic.Core.Buffer.change/0`). Applied in order to a copy of the
  text, the changes keep the copy the same as the buffer.

  Returns `{:ok, changedtick}`: the tick the text was at, which the first
  change told of will be one more than. `unlisten/1` stops it, and so does
  the process ending.
  """
  @spec listen(pos_integer | nil) :: {:ok, pos_integer} | {:error, String.t()}
  def listen(buffer \\ nil), do: with_buffer(buffer, &Document.listen/1)

  @doc "Stop what `listen/1` started."
  @spec unlisten(pos_integer | nil) :: :ok | {:error, String.t()}
  def unlisten(buffer \\ nil), do: with_buffer(buffer, &Document.unlisten/1)

  # Call the document of a buffer from this process, which is the one that
  # listens.
  defp with_buffer(buffer, fun) do
    found =
      Workspace.read(fn s ->
        id = buffer || elem(Session.doc_of(s), 0)
        s.docs[id] || {:error, "E86: Buffer #{id} does not exist"}
      end)

    case found do
      %{pid: pid} -> fun.(pid)
      error -> error
    end
  end

  # ── patterns ────────────────────────────────────────────────────────────

  @doc """
  A pattern in Vim's syntax, made ready to match with: what `vim.regex()`
  is in Neovim. As there, it matches case whatever `'ignorecase'` says
  (write `\\c` in it for either case).

      {:ok, word} = regex("\\<\\k\\+\\>")
      regex_match(word, "  über x")
      #=> {2, 7}

  A pattern that is not one is `{:error, message}`, with Vim's message.
  """
  @spec regex(String.t()) :: {:ok, VimRegex.t()} | {:error, String.t()}
  def regex(pattern), do: VimRegex.compile(pattern)

  @doc """
  Where a pattern first matches in a string: `{from, to}` in bytes, from 0,
  `to` being the byte after the match (as `regex:match_str()` gives them),
  or nil when it does not match. The pattern is one `regex/1` made, or its
  text. To match the whole string, begin the pattern with `^` and end it
  with `$`.
  """
  @spec regex_match(VimRegex.t() | String.t(), String.t()) ::
          {non_neg_integer, non_neg_integer} | nil | {:error, String.t()}
  def regex_match(pattern, string) when is_binary(pattern) do
    with {:ok, regex} <- regex(pattern), do: regex_match(regex, string)
  end

  def regex_match(%VimRegex{} = regex, string), do: VimRegex.match_bytes(regex, string)

  @doc """
  Where a pattern first matches in a line of a buffer (the focused one, or
  the one with that number), as `regex_match/2`. With `{from, to}`, bytes
  of the line from 0, only that part of the line is looked at, and what
  comes back counts from `from` (as `regex:match_line()` does).
  """
  @spec regex_match_line(
          VimRegex.t() | String.t(),
          pos_integer | nil,
          pos_integer,
          {non_neg_integer, non_neg_integer} | nil
        ) ::
          {non_neg_integer, non_neg_integer} | nil | {:error, String.t()}
  def regex_match_line(pattern, buffer \\ nil, line, part \\ nil) do
    case with_buffer(buffer, &Document.lines(&1, line - 1, 1)) do
      [text] ->
        text =
          case part do
            nil ->
              text

            {from, to} ->
              binary_part(text, min(from, byte_size(text)), max(min(to, byte_size(text)) - from, 0))
          end

        regex_match(pattern, text)

      [] ->
        {:error, "E966: Invalid line number: #{line}"}

      error ->
        error
    end
  end

  @doc """
  The value of a variable, or `default` when there is none by that name.

  A scope is `:g` (the editor), `:b` and `:w` (the focused window and its
  buffer), `:t` (the tab page), `:v` (the editor's own values, by Vim's
  names), `{:b, buffer_number}` or `{:w, window_id}`.

      get_var(:g, "my_plugin_enabled", true)
      get_var(:b, "changedtick")
      get_var(:v, "count1")
  """
  @spec get_var(Vars.scope(), String.t(), term) :: term
  def get_var(scope, name, default \\ nil) do
    Workspace.read(fn s ->
      case Vars.fetch(s, scope, name) do
        {:ok, value} -> value
        :error -> default
      end
    end)
  end

  @doc "Every variable of a scope, as a map from name to value."
  @spec vars(Vars.scope()) :: map
  def vars(scope), do: Workspace.read(&Vars.all(&1, scope))

  @doc """
  Set a variable to any term. A buffer's variables go when the buffer does,
  and a window's with the window.

      set_var(:g, "my_plugin_enabled", false)
      set_var({:b, 3}, "formatter", &MyFormatter.run/1)
  """
  @spec set_var(Vars.scope(), String.t(), term) :: :ok | {:error, String.t()}
  def set_var(scope, name, value) do
    Workspace.update(fn s ->
      case Vars.put(s, scope, name, value) do
        {:ok, s} -> {s, :ok}
        {:error, message} -> {s, {:error, message}}
      end
    end)
  end

  @doc "Take a variable away."
  @spec del_var(Vars.scope(), String.t()) :: :ok | {:error, String.t()}
  def del_var(scope, name) do
    Workspace.update(fn s ->
      case Vars.delete(s, scope, name) do
        {:ok, s} -> {s, :ok}
        {:error, message} -> {s, {:error, message}}
      end
    end)
  end

  @doc """
  Call `fun` whenever a variable of a scope is set, changed or deleted.
  `key` is a name, or a name ending in `*` for every name that begins so.
  The function is given `%{scope:, key:, old:, new:}`, with `old` and `new`
  as `{:ok, value}` or `:error` when there was or is no such variable.
  Returns `{:ok, ref}`; `unwatch_var(ref)` stops it.

      {:ok, ref} = watch_var(:g, "theme*", fn change -> message(inspect(change.new)) end)
  """
  @spec watch_var(Vars.scope(), String.t(), (map -> term)) ::
          {:ok, reference} | {:error, String.t()}
  def watch_var(scope, key, fun) when is_function(fun, 1) do
    Workspace.update(fn s ->
      case Vars.watch(s, scope, key, fun) do
        {:ok, s, ref} -> {s, {:ok, ref}}
        {:error, message} -> {s, {:error, message}}
      end
    end)
  end

  @doc "Stop a watch started with `watch_var/3`."
  @spec unwatch_var(reference) :: :ok
  def unwatch_var(ref), do: Workspace.update(fn s -> {Vars.unwatch(s, ref), :ok} end)

  @doc """
  The value of an option, by its name or short name: as the focused window
  has it, or with `:global` the value new buffers and windows start from.
  `nil` for a name that is not one of Vim's options.

      option("tabstop")            #=> 8
      option("sw", :global)        #=> 8
  """
  @spec option(String.t(), :here | :global) :: term
  def option(name, which \\ :here) do
    how = if which == :global, do: :global, else: :both

    Workspace.read(fn s ->
      case Options.fetch(name) do
        {:ok, _} -> Options.get(s, name, how)
        {:error, _} -> nil
      end
    end)
  end

  @doc """
  Set an option, as `:set` does: here, and for buffers and windows opened
  later. `:local` sets it here only (`:setlocal`), `:global` only for those
  opened later (`:setglobal`).

      set_option("shiftwidth", 2)
      set_option("expandtab", true)
      set_option("number", true, :local)

  The value is of the option's type: a number, `true` or `false`, or text.
  An option that names something to call (`'operatorfunc'`, `'indentexpr'`)
  also takes a function. Any of Vim's options can be set; one VimScenic has
  not built keeps its value and has no effect yet.
  """
  @spec set_option(String.t(), term, :both | :local | :global) :: :ok | {:error, String.t()}
  def set_option(name, value, how \\ :both) when how in [:both, :local, :global] do
    Workspace.update(fn s ->
      case Options.set(s, name, value, how) do
        {:ok, s} -> {s, :ok}
        {:error, message} -> {s, {:error, "#{message}: #{name}"}}
      end
    end)
  end

  # ── extending ───────────────────────────────────────────────────────────

  @doc """
  Define a command. It appears in the command bar under `name`, and `:name`
  runs it when `ex:` names are given.

      define_command("date.insert", "Insert today's date", fn _args ->
        keys("i" <> Date.to_string(Date.utc_today()) <> "<Esc>")
      end, ex: ["Date"])

  An `ex:` name begins with a capital letter and goes on with letters and
  digits, which is Vim's rule for a command that is not built in; it keeps
  your commands apart from Vim's own, those VimScenic has and those it will
  have. `:Date` then answers to `:Da` and `:Dat` too, where no other
  command begins that way.

  The function runs in its own process, so it is free to call this API. It
  receives a map with `:arg` (the rest of a `:` line), `:bang` and `:count`.
  """
  @spec define_command(String.t(), String.t(), (map -> term), keyword) :: :ok | {:error, String.t()}
  def define_command(name, doc, fun, opts \\ []) when is_function(fun, 1) do
    ex = opts[:ex] || []

    case Enum.find_value(ex, &with(:ok <- Commands.ex_name(&1), do: nil)) do
      nil ->
        command = %{name: name, doc: doc, run: fun, user: true, ex: ex}
        Workspace.update(fn s -> {Commands.register(s, command), :ok} end)

      {:error, why} ->
        {:error, why}
    end
  end

  @doc """
  Map keys in a mode to a command, by its name (or `{name, args}`), or to
  other keys with `{:keys, "..."}`: Vim's `:map`.

      map(:normal, "<Space>w", "buffer.save")
      map(:insert, "jk", {:keys, "<Esc>"})
      map([:normal, :visual], "<Leader>y", {:keys, "\"+y"})

  The modes are `:normal`, `:visual`, `:operator` (where an operator waits
  for its motion), `:insert`, `:cmdline`, `:lang` (Vim's `:lmap`: what is
  typed as text while `'iminsert'` is 1), `:select` and `:terminal`; a list
  maps in each.

  Keys are read through mappings as they are in Vim. The longest mapping
  the keys spell is the one taken, so while they could still become a
  longer one the editor waits: for `'timeoutlen'` milliseconds, or for ever
  with `'notimeout'`. No mapping applies where a command takes a character
  itself (after `f`, `"`, `g`, `CTRL-W`), and one that stands for itself is
  stopped after `'maxmapdepth'` rounds with E223.

  Options:

    * `remap: true`: the keys on the right are themselves mapped again
      (`:map`); without it they are not (`:noremap`);
    * `nowait: true`: do not wait for a longer mapping of the editor's
      (Vim's `<nowait>`, which goes with `buffer:`);
    * `buffer: true` (this buffer) or `buffer: number`: the mapping is that
      buffer's alone. It is looked up before the editor's, and goes when
      the buffer does;
    * `desc: "..."`.

  `<Leader>` and `<LocalLeader>` in the keys are `g:mapleader` and
  `g:maplocalleader` as they are when the mapping is made (a backslash when
  unset).

      map(:normal, "K", "my.lookup", buffer: true, nowait: true)
  """
  @spec map(
          atom | [atom],
          String.t(),
          String.t() | {String.t(), list} | {:keys, String.t()},
          keyword
        ) ::
          :ok | {:error, String.t()}
  def map(mode, keys, binding, opts \\ []) do
    Workspace.update(&Mappings.map(&1, mode, keys, binding, opts))
  end

  @doc """
  The mappings of a mode, this buffer's first, newest first: each `%{lhs:,
  rhs:, mode:, buffer:, remap:, nowait:, silent:, desc:}`, where `rhs` is
  `{:keys, keys}` or `{:command, name, args}`.
  """
  @spec mappings(atom) :: [map]
  def mappings(mode \\ :normal), do: Workspace.read(&Mappings.list(&1, mode))

  @doc """
  Put keys in the typeahead, to be read as if they came from the keyboard:
  Vim's `feedkeys()`. They are read when the script that calls this is
  done, after any keys already waiting.

  `flags` is a string of Vim's letters: `m` the keys are mapped (so by
  default), `n` they are not, `t` they count as typed, `i` they go before
  what is waiting instead of after it, `x` they are read now, and so is
  everything else that waits, before this returns.

      feedkeys("ggVG")
      feedkeys("<Esc>", "n")
  """
  @spec feedkeys(String.t(), String.t()) :: :ok
  def feedkeys(keys, flags \\ "m") when is_binary(keys) and is_binary(flags) do
    has? = &String.contains?(flags, &1)
    opts = [remap: not has?.("n"), typed: has?.("t"), front: has?.("i")]
    parsed = VimScenic.Core.Keys.parse(keys, simplify: false)

    Workspace.update(fn s ->
      {%{s | typeahead: Typeahead.feed(s.typeahead, parsed, opts)}, :ok}
    end)

    # with `x` the keys are read here and now: typing nothing does that
    if has?.("x"), do: Workspace.keys(""), else: :ok
  end

  @doc """
  Put the keys that are waiting to be read aside, so that a prompt opened
  next does not take them for its answer: Vim's `inputsave()`.
  `inputrestore/0` brings them back.
  """
  @spec inputsave() :: :ok
  def inputsave do
    Workspace.update(fn s -> {%{s | typeahead: Typeahead.save(s.typeahead)}, :ok} end)
  end

  @doc "Bring back the keys `inputsave/0` put aside. An error when it was not called first."
  @spec inputrestore() :: :ok | {:error, String.t()}
  def inputrestore do
    Workspace.update(fn s ->
      case Typeahead.restore(s.typeahead) do
        {:ok, typeahead} -> {%{s | typeahead: typeahead}, :ok}
        :error -> {s, {:error, "called inputrestore() more often than inputsave()"}}
      end
    end)
  end

  @doc """
  Add an item to a menu on the menu bar. A menu with that title is made
  when there is none. The item runs a command, built in or your own:

      add_menu_item("Tools", "Insert Date", "date.insert")
  """
  @spec add_menu_item(String.t(), String.t(), String.t()) :: :ok
  def add_menu_item(menu, label, command) do
    Workspace.update(fn s ->
      {%{s | menu: VimScenic.Core.Menu.add(s.menu, menu, VimScenic.Core.Menu.item(label, command))},
       :ok}
    end)
  end

  @doc """
  Remove a mapping; with `buffer:`, one that belongs to a buffer. Where
  there is no mapping for the keys, a key binding the editor ships with is
  removed instead, so a default can be taken away:

      unmap(:normal, "<F10>")
  """
  @spec unmap(atom | [atom], String.t(), keyword) :: :ok | {:error, String.t()}
  def unmap(mode, keys, opts \\ []) do
    Workspace.update(&Mappings.unmap(&1, mode, keys, opts))
  end

  @doc """
  The command a name typed after `:` runs, or `nil` when it runs none.

      ex_command("w")     #=> "buffer.save"
      ex_command("Tr")    #=> "tree.toggle"
      ex_command("sus")   #=> nil    (Vim's :suspend, which is not here)
  """
  @spec ex_command(String.t()) :: String.t() | nil
  def ex_command(typed) do
    Workspace.read(fn s ->
      case Workspace.ex_lookup(s, typed) do
        {:ok, name} -> name
        {:error, _} -> nil
      end
    end)
  end

  @doc "Every command: `%{name:, doc:, ex:, keys:}`."
  def commands do
    Workspace.read(fn s ->
      for {name, command} <- Enum.sort(s.commands) do
        %{
          name: name,
          doc: command.doc,
          ex: command.ex,
          keys: Mappings.keys_for(s, :normal, name)
        }
      end
    end)
  end

  @doc "Open the editor window, when the editor was started without one. `opts[:size]` is in pixels."
  def open_window(opts \\ []), do: VimScenic.GUI.Window.start(opts)

  @doc """
  Ask the editor to quit, as the window's close button does. It refuses,
  with a message, while a buffer has unsaved changes.
  """
  def request_quit, do: Workspace.request_quit()

  @doc """
  Whether the editor has agreed to quit. Normally the VM stops at that
  moment; with `config :vim_scenic, on_quit: :ignore` (as tests set it) the
  editor keeps running and this says that it would have gone.
  """
  def quit?, do: Workspace.snapshot().layout.quit

  @doc "Close everything and start a fresh session in `opts[:root]`. For tests."
  def reset(opts \\ []), do: Workspace.reset(opts)
end
