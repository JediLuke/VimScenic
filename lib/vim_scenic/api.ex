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

  alias VimScenic.Core.Keymap
  alias VimScenic.Runtime.{Commands, Document, Options, Session, Workspace}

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

  @doc "The mode: `:normal`, `:insert`, `:visual`, `:visual_line` or `:cmdline`."
  def mode, do: Workspace.read(& &1.vim.mode)

  @doc "The message in the echo area, or nil."
  def message, do: Workspace.read(&(&1.message && &1.message.text))

  @doc "The project directory."
  def root, do: Workspace.read(& &1.root)

  @doc "The focused pane's id."
  def focused, do: Workspace.read(&Session.focus/1)

  @doc "Every pane: `%{id:, focused:, rect:, buffer:, name:, path:, kind:, cursor:}`."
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

  @doc "Every open buffer: `%{id:, name:, path:, kind:, dirty:, lines:}`."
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

  @doc "The text in a register, or nil. The unnamed register is `\"\\\"\"`."
  def register(name \\ "\"") do
    Workspace.read(fn s ->
      case Session.get_register(s, name) do
        nil -> nil
        %{text: text} -> text
      end
    end)
  end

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
  Bind keys in a mode (`:normal`, `:visual` or `:insert`) to a command name,
  or to other keys with `{:keys, "..."}`.

      map(:normal, "<Space>w", "buffer.save")
      map(:insert, "jk", {:keys, "<Esc>"})
  """
  @spec map(atom, String.t(), String.t() | {:keys, String.t()}) :: :ok
  def map(mode, keys, binding) do
    Workspace.update(fn s -> {%{s | keymap: Keymap.put(s.keymap, mode, keys, binding)}, :ok} end)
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

  @doc "Remove a key binding."
  @spec unmap(atom, String.t()) :: :ok
  def unmap(mode, keys) do
    Workspace.update(fn s -> {%{s | keymap: Keymap.delete(s.keymap, mode, keys)}, :ok} end)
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
          keys: Keymap.keys_for(s.keymap, :normal, name)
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
