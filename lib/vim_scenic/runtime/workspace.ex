defmodule VimScenic.Runtime.Workspace do
  @moduledoc """
  The one process that owns the editor session.

  Every key, click and scroll comes here, in the order the window delivered
  it, and is handled to completion before the next: the key goes through the
  Vim interpreter, the commands that come out are run against the focused
  document or the session, and the results are published. Because focus,
  mode, layout and pane bindings all live in this one process, a click on
  pane B followed at once by a key can never type into pane A.

  The workspace publishes four small retained sources (see
  `VimScenic.Runtime.Sources`): the layout, the input state, the picker and
  the menu bar.
  Document text never passes through it; each document publishes its own
  panes' frames.
  """

  use GenServer

  alias VimScenic.Core.{Ex, Keys, Layout, Menu, Typeahead, Vim}

  alias VimScenic.Runtime.{
    Commands,
    Document,
    Events,
    Interrupt,
    Macros,
    Mappings,
    MenuBar,
    Picker,
    Session,
    Sources
  }

  # ── client ──────────────────────────────────────────────────────────────

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  # Where the size and directory are kept for a successor: the application
  # environment, which outlives this process and is cleared when the
  # application starts.
  @kept :workspace_kept

  @doc """
  Deliver a Scenic input event. Events that are not key presses are ignored.

  A Ctrl-C is counted here, in the caller's process, before it is sent: the
  workspace may be too busy to read it, and what keeps it busy looks at the
  count (`VimScenic.Runtime.Interrupt`). Every key carries the count as it
  stood when it was pressed.
  """
  def input(event) do
    {kind, stamp} = if interrupt?(event), do: Interrupt.signal(), else: {:key, Interrupt.stamp()}
    GenServer.cast(__MODULE__, {:input, event, stamp, kind})
  end

  # Ctrl-C, pressed with nothing else held
  defp interrupt?({:key, {:key_c, 1, mods}}),
    do: :ctrl in mods and not Enum.any?(mods, &(&1 in [:alt, :shift, :meta]))

  defp interrupt?(_event), do: false

  @doc """
  Type keys in Vim notation, one after another, and wait until they have
  been handled. They are read as keys from the keyboard are: mappings
  apply, and keys that begin a mapping wait for the rest of it.
  """
  def keys(string), do: GenServer.call(__MODULE__, {:keys, string}, 60_000)

  def resize(cols, rows), do: GenServer.cast(__MODULE__, {:resize, cols, rows})

  @doc """
  A click at a cell. Columns count from the left of the window and rows from
  the top of the pane area, so a negative row is on the menu bar. Fractions
  of a cell are allowed: a menu's dividers are half a row tall.
  """
  def click(x, y), do: GenServer.cast(__MODULE__, {:click, x, y})
  def scroll(x, y, lines), do: GenServer.cast(__MODULE__, {:scroll, x, y, lines})

  @doc "The pointer moved to a cell (as for `click/2`), or left the window (`nil`)."
  def pointer(point), do: GenServer.cast(__MODULE__, {:pointer, point})

  @doc "Run a named command."
  def command(name, args \\ %{}), do: GenServer.call(__MODULE__, {:command, name, args}, 60_000)

  @doc "Run a `:` command line."
  def ex(text), do: GenServer.call(__MODULE__, {:ex, text}, 60_000)

  @doc "What the workspace publishes, read directly: `%{layout:, input:, picker:, menu:}`."
  def snapshot, do: GenServer.call(__MODULE__, :snapshot)

  @doc "Run a function over the session and return its second element; the first replaces the session."
  def update(fun), do: GenServer.call(__MODULE__, {:update, fun}, 60_000)

  @doc "Read from the session."
  def read(fun), do: GenServer.call(__MODULE__, {:read, fun}, 60_000)

  @doc "Close everything and start a fresh session. `opts[:root]` is the project directory."
  def reset(opts \\ []), do: GenServer.call(__MODULE__, {:reset, opts}, 60_000)

  @doc "Ask to quit, as the window's close button does."
  def request_quit, do: GenServer.cast(__MODULE__, :request_quit)

  # ── server ──────────────────────────────────────────────────────────────

  @impl true
  def init(opts) do
    # A workspace replacing one that died starts where that one was: at the
    # window's size, which the window will not say again until it is next
    # resized, and in the directory `:cd` last named. (Scenic.PubSub drops a
    # source's value when its writer dies, so the last layout published is
    # no place to look for them.)
    opts = Keyword.merge(opts, Application.get_env(:vim_scenic, @kept, []))
    Interrupt.ensure()
    Interrupt.reset()

    for source <- [Sources.layout(), Sources.input(), Sources.picker(), Sources.menu()] do
      :ok = Sources.register(source)
    end

    # Documents are supervised apart from the workspace, so they outlive it.
    # A workspace that starts and finds documents is a replacement for one
    # that died. It takes them over before it does anything else: each one
    # lets go of the slot it was drawing on, and the fresh session's first
    # pane needs the first slot at once.
    orphans = orphans()
    {:ok, opts |> fresh() |> adopt(orphans) |> publish()}
  end

  defp orphans do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(VimScenic.Documents),
        is_pid(pid),
        info = take_over(pid),
        do: {pid, info}
  end

  # What a surviving document holds, or nil when that is nothing worth
  # keeping: a list can be asked for again, and an unnamed buffer nobody
  # typed in is empty.
  defp take_over(pid) do
    info = Document.adopt(pid, self())

    if info.kind == :list or (info.path == nil and not info.dirty and info.name == "[No Name]") do
      Document.stop(pid)
      nil
    else
      info
    end
  catch
    # it died on the way
    :exit, _ -> nil
  end

  # The documents taken over become buffers of the new session, unsaved
  # changes and all, and the editor says what happened.
  defp adopt(s, []), do: s

  defp adopt(s, orphans) do
    s = Enum.reduce(orphans, s, fn {pid, info}, s -> Session.adopt_doc(s, pid, info) end)
    unsaved = Enum.count(orphans, fn {_, info} -> info.dirty end)
    note = if unsaved > 0, do: ", #{unsaved} with unsaved changes", else: ""

    kept =
      case orphans do
        [_] -> "1 buffer was kept"
        _ -> "#{length(orphans)} buffers were kept"
      end

    Session.error(s, "The editor restarted after an error. #{kept}#{note}: see :ls")
  end

  defp fresh(opts) do
    opts
    |> Session.new()
    |> Commands.install()
    |> VimScenic.Runtime.Config.load(opts)
  end

  # Every handler runs through `change/2`, `answer/2` or `look/2`. A document
  # can die at any moment, and a call to a dead one would take the workspace
  # with it; these catch that, forget the document, and carry on. What was
  # being done at that instant is dropped, never applied twice.

  @impl true
  def handle_cast({:input, event, stamp, kind}, s) do
    cond do
      # typed before a Ctrl-C that stopped something: gone with the rest of
      # what was typed ahead
      stamp < s.flushed ->
        {:noreply, s}

      # the Ctrl-C that did the stopping is not a key as well
      kind == :interrupt and stamp <= s.flushed ->
        {:noreply, s}

      true ->
        case Keys.from_input(event) do
          nil ->
            {:noreply, s}

          key ->
            # a Ctrl-C that is read as a key stops nothing any more
            if kind == :interrupt, do: Interrupt.read(stamp)
            change(s, &typed(&1, key))
        end
    end
  end

  def handle_cast({:resize, cols, rows}, s) do
    size = {max(cols, 10), max(rows, 3)}

    change(s, fn s ->
      resized? = size != s.size
      s = Session.sync_geometry(%{s | size: size})
      if resized?, do: Events.emit(s, "VimResized"), else: s
    end)
  end

  def handle_cast({:click, x, y}, s), do: change(s, &click_at(&1, x, y))

  def handle_cast({:scroll, x, y, lines}, s) do
    case MenuBar.scroll(s, {x, y}, lines) do
      {:menu, s} ->
        change(s, & &1)

      {:pass, s} ->
        case Layout.pane_at(Session.rects(s), {floor(x), floor(y)}) do
          nil -> {:noreply, s}
          pane -> change(s, &elem(Session.buf(&1, {:scroll, :lines, lines}, pane: pane), 1))
        end
    end
  end

  # The pointer moves far more often than it matters: only a move that
  # changes what the bar shows is a change.
  def handle_cast({:pointer, point}, s) do
    case MenuBar.pointer(s, point) do
      menu when menu == s.menu -> {:noreply, s}
      menu -> change(s, &%{&1 | menu: menu})
    end
  end

  def handle_cast(:request_quit, s), do: change(s, &elem(command(&1, "editor.quit", %{}), 1))

  @impl true
  def handle_call({:keys, string}, _from, s) do
    answer(s, fn s -> {:ok, type_keys(s, string)} end)
  end

  def handle_call({:command, name, args}, _from, s) do
    answer(s, fn s ->
      {status, s} = command(%{s | message: nil}, name, args)
      {reply(status, s), s}
    end)
  end

  def handle_call({:ex, text}, _from, s) do
    answer(s, fn s ->
      {status, s} = ex(%{s | message: nil}, text)
      {reply(status, s), s}
    end)
  end

  def handle_call(:snapshot, _from, s), do: {:reply, snapshot(s), s}

  def handle_call({:update, fun}, _from, s) do
    answer(s, fn s ->
      {s, result} = fun.(s)
      {result, s}
    end)
  end

  def handle_call({:read, fun}, _from, s), do: look(s, fun)

  def handle_call({:reset, opts}, _from, s) do
    for {_, doc} <- s.docs do
      Process.demonitor(doc.ref, [:flush])
      if Process.alive?(doc.pid), do: Document.stop(doc.pid)
    end

    unwait(s)
    Interrupt.reset()
    opts = Keyword.put_new(opts, :size, s.size)
    {:reply, :ok, opts |> fresh() |> publish()}
  end

  defp reply(:ok, _s), do: :ok
  defp reply(:error, s), do: {:error, s.message && s.message.text}

  defp snapshot(s) do
    %{
      layout: layout_snapshot(s),
      input: input_snapshot(s),
      picker: Picker.snapshot(s),
      menu: MenuBar.snapshot(s)
    }
  end

  @doc false
  # Answer a request made of the workspace while it is waiting for a
  # handler of the user's to return (`VimScenic.Runtime.Events.inside/2`):
  # what `handle_call/3` does with it, without the publishing and the
  # events of the main loop, which wait until the workspace is back at its
  # own. `{reply, session}`.
  #
  # A handler may be forbidden something (`Events.allow!/2`): the request
  # that tried it is abandoned whole, and Vim's error is its answer.
  def serve(request, %Session{} = s) do
    case request do
      {:keys, string} ->
        {:ok, type_keys(s, string)}

      {:command, name, args} ->
        {status, s} = command(%{s | message: nil}, name, args)
        {reply(status, s), s}

      {:ex, text} ->
        {status, s} = ex(%{s | message: nil}, text)
        {reply(status, s), s}

      :snapshot ->
        {snapshot(s), s}

      {:update, fun} ->
        {s, result} = fun.(s)
        {result, s}

      {:read, fun} ->
        {fun.(s), s}

      {:reset, _opts} ->
        {{:error, "E565: Not allowed to start the editor again from a handler"}, s}

      _other ->
        {{:error, "Unknown request"}, s}
    end
  catch
    {:locked, message} ->
      {{:error, message}, Session.error(s, message)}

    :exit, {_, {GenServer, :call, [pid | _]}} when is_pid(pid) ->
      {{:error, "A buffer stopped unexpectedly"}, reap(s)}
  end

  @impl true
  def handle_info({:doc_event, id, event}, s) when is_map_key(s.docs, id) do
    change(s, &doc_event(&1, id, event))
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, s) do
    case Enum.find(s.docs, fn {_, doc} -> doc.ref == ref end) do
      {id, _doc} -> change(s, &doc_down(&1, id, reason))
      nil -> {:noreply, s}
    end
  end

  def handle_info({:workspace, fun}, s) when is_function(fun, 1), do: change(s, fun)

  # 'timeoutlen' has passed with no key: what was waiting for the rest of a
  # mapping is read as it stands
  def handle_info({:mapping_timeout, token}, %{waiting: {_timer, token}} = s) do
    change(s, fn s -> pump(%{s | waiting: nil, typeahead: Typeahead.timed_out(s.typeahead)}) end)
  end

  def handle_info({:cursor_hold, token}, s), do: change(s, &Events.held(&1, token))
  def handle_info(_message, s), do: {:noreply, s}

  # A change with nothing to report back.
  defp change(s, fun) do
    {:noreply, s |> fun.() |> settle() |> finish()}
  catch
    :exit, {_, {GenServer, :call, [pid | _]}} when is_pid(pid) ->
      {:noreply, s |> reap() |> finish()}
  end

  # A change whose caller is waiting: `fun` returns `{reply, session}`.
  defp answer(s, fun) do
    {reply, s} = fun.(s)
    {:reply, reply, s |> settle() |> finish()}
  catch
    :exit, {_, {GenServer, :call, [pid | _]}} when is_pid(pid) ->
      {:reply, {:error, "A buffer stopped unexpectedly"}, s |> reap() |> finish()}
  end

  # A question. It changes nothing, so it is safe to ask again once the dead
  # document has been forgotten.
  defp look(s, fun) do
    {:reply, fun.(s), s}
  catch
    :exit, {_, {GenServer, :call, [pid | _]}} when is_pid(pid) ->
      s = s |> reap() |> finish()
      {:reply, fun.(s), s}
  end

  # Forget every document that is no longer running.
  defp reap(s) do
    dead = for {id, doc} <- s.docs, not Process.alive?(doc.pid), do: {id, doc}

    Enum.reduce(dead, s, fn {id, doc}, s ->
      Process.demonitor(doc.ref, [:flush])
      doc_down(s, id, :crashed)
    end)
  end

  # ── keys ────────────────────────────────────────────────────────────────
  #
  # A key that is typed joins the typeahead (`VimScenic.Core.Typeahead`),
  # and the typeahead is worked off: each key goes to whatever takes keys
  # now, unless a mapping stands for it. Keys from a script (`feedkeys`)
  # join it too, and are read once the script is done (`settle/1`).

  defp type_keys(s, string) do
    string |> Keys.parse(simplify: false) |> Enum.reduce(s, &typed(&2, &1))
  end

  defp typed(s, key) do
    s = unwait(s)
    pump(%{s | typeahead: Typeahead.type(s.typeahead, [key])})
  end

  # Keys a script left waiting are read when the editor is back at its own.
  defp settle(%{waiting: nil} = s),
    do: if(Typeahead.empty?(s.typeahead), do: s, else: pump(s))

  defp settle(s), do: s

  defp pump(s) do
    if Interrupt.pending?() do
      s |> interrupted() |> pump()
    else
      case Mappings.next(s) do
        {:key, key, info, typeahead} ->
          synced = s.synced or (info.typed and s.vim.mode not in [:insert, :cmdline])
          s = %{s | typeahead: typeahead, synced: synced, key_typed: info.typed}
          {key, s} = with_text_ahead(s, key)
          s |> key(key) |> pump()

        # the keys so far begin a mapping: the rest is waited for
        {:wait, typeahead} ->
          wait(%{s | typeahead: typeahead})

        {:empty, typeahead} ->
          %{s | typeahead: typeahead}

        # mappings that stand for one another, round and round
        {:error, message, typeahead} ->
          %{s | typeahead: typeahead} |> Session.error(message) |> pump()
      end
    end
  end

  # In Insert mode a plain character is typed together with the plain
  # characters that are already waiting after it, as Vim types them: what a
  # mapping or a register types is one change, not one for each character.
  # (Not when a handler wants each character before it goes in.)
  defp with_text_ahead(%{vim: %{mode: :insert, keys: []}, picker: nil} = s, key) do
    if Typeahead.plain?(key) and not Menu.open?(s.menu) and not Events.any?(s, ["InsertCharPre"]) do
      {more, typeahead} =
        Typeahead.text_ahead(s.typeahead, Mappings.tables(s), [:insert, :lang], 99)

      {key <> more, %{s | typeahead: typeahead}}
    else
      {key, s}
    end
  end

  defp with_text_ahead(s, key), do: {key, s}

  # With 'timeout' the wait ends after 'timeoutlen'; without, with the next key.
  defp wait(s) do
    if VimScenic.Core.Options.get("timeout", [s.options]) do
      token = make_ref()
      ms = max(VimScenic.Core.Options.get("timeoutlen", [s.options]), 0)
      %{s | waiting: {Process.send_after(self(), {:mapping_timeout, token}, ms), token}}
    else
      s
    end
  end

  defp unwait(%{waiting: nil} = s), do: s

  defp unwait(%{waiting: {timer, _token}} = s) do
    Process.cancel_timer(timer)
    %{s | waiting: nil}
  end

  # Ctrl-C was pressed and nothing has answered it: all that is waiting to
  # be read goes, and the Ctrl-C is the key now. Where a mapping was typing
  # text it is Escape, which ends the typing, as in Vim.
  defp interrupted(s) do
    inside? = Typeahead.mapped?(s.typeahead) and s.vim.mode in [:insert, :cmdline]
    s = unwait(%{s | typeahead: Typeahead.flush(s.typeahead, :all), flushed: Interrupt.answer()})
    key(s, if(inside?, do: "<Esc>", else: "<C-c>"))
  end

  # A command that fails takes with it the rest of the mapping it was part
  # of. One that Ctrl-C stopped takes everything that was typed ahead, and
  # the Ctrl-C is not read as a key as well.
  defp failed(s) do
    if Interrupt.pending?() do
      %{s | typeahead: Typeahead.flush(s.typeahead, :all), flushed: Interrupt.answer()}
    else
      # (when what `.` was typing again is dropped while a selection is
      # being made, the selection ends: the operator that would have ended
      # it is among what was dropped)
      s =
        if Typeahead.stuffed?(s.typeahead) and
             s.vim.mode in [:visual, :visual_line, :visual_block],
           do: Session.leave_mode(s),
           else: s

      %{s | typeahead: Typeahead.flush(s.typeahead, :mapped)}
    end
  end

  # One key (or the command a mapping stands for) to whatever takes keys
  # now. `keymaps` is nil for a key that was typed, which the interpreter
  # looks up in the buffer's keymap and then the session's.
  defp key(s, key, keymaps \\ nil) do
    s = %{s | message: nil}

    cond do
      Menu.open?(s.menu) ->
        MenuBar.key(s, key)

      s.picker ->
        Picker.key(s, key)

      true ->
        keymaps = keymaps || [elem(Session.doc_of(s), 1).keymap, s.keymap]
        s = Events.typed(s)
        was = s.vim

        ctx = %{
          keymaps: keymaps,
          search: s.search,
          executing: Typeahead.executing(s.typeahead),
          # (what begins Select mode, for keys that were typed)
          selectmode: listed(s, "selectmode"),
          keymodel: listed(s, "keymodel"),
          typed: s.key_typed
        }

        {vim, cmds} = Vim.feed(s.vim, key, ctx)

        # with nobody listening, nothing is worked out about the key
        if s.events.handlers == [] do
          taken(%{s | vim: vim}, cmds)
        else
          announced(s, key, was, vim, cmds)
        end
    end
  end

  defp listed(s, option),
    do: String.split(VimScenic.Core.Options.get(option, [s.options]), ",", trim: true)

  # Run what the interpreter made of a key, and tell it whether that failed.
  defp taken(s, cmds) do
    case run(s, cmds) do
      {:ok, s} -> %{s | vim: Vim.succeeded(s.vim)}
      {_, after_run} -> failed(%{after_run | vim: Vim.failed(after_run.vim, said?(s, after_run))})
    end
  end

  # whether a command that failed said why (an error message, not a beep)
  defp said?(before, now),
    do: match?(%{kind: :error}, now.message) and now.message != before.message

  # The same, with the events of a key announced where Vim announces them:
  # the command line and Insert mode being left before what the key does,
  # everything else after.
  defp announced(s, key, was, vim, cmds) do
    from = Vim.mode_name(was)
    to = Vim.mode_name(vim)

    cond do
      # <CR>, <Esc> or a backspace out of the command line
      from == "c" and to != "c" ->
        type = cmdtype(was.cmdline)
        fields = [file: type, match: type]
        typed = [abort: key in ["<Esc>", "<C-c>"], cmdtype: type, cmdlevel: 1]
        s = Events.emit(s, "CmdlineLeavePre", fields ++ [data: Map.new(typed)])
        {data, s} = Events.ask(s, "CmdlineLeave", fields ++ [data: Map.new(typed)])
        # a handler may call the command off
        cmds = if data[:abort] and not typed[:abort], do: [], else: cmds
        s = mode_changed(%{s | vim: vim}, "c", to)
        s |> taken(cmds) |> mode_changed(to, nil)

      from == "i" and to != "i" ->
        s = Events.emit(s, "InsertLeavePre")
        s = taken(%{s | vim: vim}, cmds)
        s |> mode_changed("i", nil) |> Events.emit("InsertLeave")

      to == "c" and from != "c" ->
        type = cmdtype(vim.cmdline)
        s = taken(%{s | vim: vim}, cmds)
        fields = [file: type, match: type, data: %{cmdtype: type, cmdlevel: 1}]
        s |> Events.emit("CmdlineEnter", fields) |> mode_changed(from, nil)

      from == "c" ->
        s = taken(%{s | vim: vim}, cmds)

        if s.vim.cmdline && was.cmdline && s.vim.cmdline.text != was.cmdline.text do
          type = cmdtype(s.vim.cmdline)

          Events.emit(s, "CmdlineChanged",
            file: type,
            match: type,
            data: %{cmdtype: type, cmdlevel: 1}
          )
        else
          s
        end

      true ->
        # an operator is a moment of Operator-pending mode, even `x`
        {s, from} =
          if from == "n" and Enum.any?(cmds, &match?({:buf, {:operate, _, _, _}, _}, &1)),
            do: {mode_changed(%{s | vim: vim}, "n", "no"), "no"},
            else: {%{s | vim: vim}, from}

        s = s |> typed_char(from, cmds) |> then(fn {s, cmds} -> taken(s, cmds) end)

        # `i`, `o`, `cw`: the text is changed first and Insert mode entered after
        s =
          if from != "i" and Vim.mode_name(s.vim) == "i", do: Events.emit(s, "InsertEnter"), else: s

        mode_changed(s, from, nil)
    end
  end

  # `ModeChanged`, from one of Vim's mode names to another (the mode the
  # interpreter is in now when `to` is nil). Its pattern is `old:new`.
  defp mode_changed(s, from, to) do
    to = to || Vim.mode_name(s.vim)

    if from == to do
      s
    else
      match = from <> ":" <> to
      Events.emit(s, "ModeChanged", file: "", match: match, data: %{old_mode: from, new_mode: to})
    end
  end

  # `InsertCharPre`: a character typed in Insert mode is about to go in.
  # `v:char` is the character, and a handler may make it another text, or
  # none. It is not announced for text that was not typed (`.`, a register).
  defp typed_char(s, "i", [{:buf, insert, nil}] = cmds)
       when insert == :insert_tab or elem(insert, 0) == :insert_text do
    char = if insert == :insert_tab, do: "\t", else: elem(insert, 1)

    if char != "\n" and Events.any?(s, "InsertCharPre") do
      s = %{s | v: Map.put(s.v, "char", char)}
      s = Events.emit(s, "InsertCharPre")
      {now, v} = Map.pop(s.v, "char", "")
      s = %{s | v: v}

      cond do
        now == char -> {s, cmds}
        now == "" -> {s, []}
        true -> {s, [{:buf, {:insert_text, now}, nil}]}
      end
    else
      {s, cmds}
    end
  end

  defp typed_char(s, _from, cmds), do: {s, cmds}

  # What kind of command line it is, as `v:event.cmdtype` has it.
  defp cmdtype(%{label: label}) when label in [":", "/", "?"], do: label
  defp cmdtype(_line), do: "@"

  @doc false
  # Type keys as the grammar alone reads them. No keymap is consulted, the
  # user's or a list buffer's, so `u` is undo whatever it has been mapped to.
  def type(%Session{} = s, keys), do: keys |> Keys.parse() |> Enum.reduce(s, &key(&2, &1, []))

  @doc false
  # Put away whatever was taking the keys or waiting for more of them: the
  # command line and the command bar close, as on Escape, and a command half
  # typed (`d2`, `"a`, `<C-w>`) is dropped. It was meant for where the
  # cursor was, and must not land on the next key somewhere else.
  def dismiss(%Session{} = s) do
    s = if s.picker != nil or s.vim.mode == :cmdline, do: key(s, "<Esc>"), else: s
    unwait(%{s | vim: %{s.vim | keys: []}, typeahead: Typeahead.flush(s.typeahead, :all)})
  end

  defp run(s, cmds) do
    Enum.reduce_while(cmds, {:ok, s}, fn cmd, {_, s} ->
      case exec(s, cmd) do
        {:ok, s} -> {:cont, {:ok, s}}
        {:error, s} -> {:halt, {:error, s}}
      end
    end)
  end

  # What a key does to a buffer is an undo step of its own when a key was
  # typed since the command before it. What a mapping or a register does
  # with no key typed in between joins the step there is.
  defp buf(s, cmd, opts \\ []),
    do: Session.buf(%{s | synced: false}, cmd, Keyword.put(opts, :joined, not s.synced))

  defp exec(s, {:buf, cmd, register}), do: buf(s, cmd, register: register)

  defp exec(s, {:record, :start, register}), do: {:ok, Macros.start(s, register)}
  defp exec(s, {:record, :stop, register}), do: {:ok, Macros.stop(s, register)}
  defp exec(s, {:record, :ignore}), do: {:ok, %{s | typeahead: Typeahead.ignore(s.typeahead)}}
  defp exec(s, {:redo_keys, keys}), do: {:ok, %{s | typeahead: Typeahead.stuff(s.typeahead, keys)}}

  defp exec(s, {:record, :ignored}),
    do: {:ok, %{s | typeahead: Typeahead.ignore(s.typeahead, true)}}

  defp exec(s, {:execute, register, count}), do: Macros.execute(s, register, count)

  defp exec(s, {:paste, where, register, count}) do
    case register_value(s, register) do
      # the buffer is still told: a put of nothing is an undo step, and over
      # a selection it takes the selection away
      {nil, s} ->
        {_, s} = buf(s, {:paste, where, nil, count})

        message =
          if register == ".",
            do: "E29: No inserted text yet",
            else: "E353: Nothing in register #{register || "\""}"

        {:error, Session.error(s, message)}

      {{:error, message}, s} ->
        {:error, Session.error(s, message)}

      {value, s} ->
        buf(s, {:paste, where, value, count})
    end
  end

  # the expression the register "= is to hold; none typed leaves the last
  defp exec(s, {:expression, ""}), do: {:ok, s}
  defp exec(s, {:expression, text}), do: {:ok, %{s | expression: text}}

  # CTRL-R CTRL-W and the like on the command line: what is under the
  # cursor in the buffer
  defp exec(s, {:cmdline_object, kind}) do
    {_id, doc} = Session.doc_of(s)

    case Document.under_cursor(doc.pid, Session.focus(s), kind) do
      nil -> {:error, s}
      text -> {:ok, %{s | vim: Vim.type(s.vim, text)}}
    end
  end

  # CTRL-^ where text is typed: 'iminsert' (for a search, 'imsearch' unless
  # it is -1) goes between 0 and 1, when there are `:lmap` mappings to use
  defp exec(s, :lang_toggle) do
    if VimScenic.Core.Maps.any?(Mappings.tables(s), [:lang]) do
      search? = match?(%{cmdline: %{label: label}} when label in ["/", "?"], s.vim)
      own? = search? and VimScenic.Runtime.Options.get(s, "imsearch") != -1
      name = if own?, do: "imsearch", else: "iminsert"
      VimScenic.Runtime.Options.set(s, name, 1 - VimScenic.Runtime.Options.get(s, name))
    else
      {:ok, s}
    end
  end

  defp exec(s, {:insert_register, register}), do: exec(s, {:insert_register, register, :typed})

  # CTRL-R in Insert mode: as typed, as it is, or as it is with its indent
  # made the line's (`VimScenic.Core.Registers.insertion/3` says which)
  defp exec(s, {:insert_register, register, how}) do
    case register_value(s, register) do
      {nil, s} ->
        {:ok, s}

      {{:error, message}, s} ->
        {:error, Session.error(s, message)}

      {value, s} ->
        cmds = VimScenic.Core.Registers.insertion(register, value, how)

        # `.` types this text again, whatever the register holds by then
        # (the forms that put it read the register again, as in Vim)
        s =
          if how == :typed,
            do: %{s | vim: Vim.typed_out(s.vim, {:insert_register, register}, cmds)},
            else: s

        Enum.reduce_while(cmds, {:ok, s}, fn cmd, {_, s} ->
          case buf(s, cmd) do
            {:ok, s} -> {:cont, {:ok, s}}
            {:error, s} -> {:halt, {:error, s}}
          end
        end)
    end
  end

  defp exec(s, {:cmdline_register, register}) do
    case register_value(s, register) do
      {nil, s} -> {:ok, s}
      {{:error, message}, s} -> {:error, Session.error(s, message)}
      # a command line is one line: of several, the first is what goes in
      {%{text: text}, s} -> {:ok, %{s | vim: Vim.type(s.vim, text |> String.split("\n") |> hd())}}
    end
  end

  defp exec(s, {:search, %{source: _} = again, dir}),
    do: {:ok, %{s | search: Map.put(again, :dir, dir)}}

  defp exec(s, {:search, source, dir}), do: {:ok, %{s | search: %{source: source, dir: dir}}}

  defp exec(s, {:incsearch, source}) do
    {_, s} = Session.buf(s, {:set_pattern, source})
    {:ok, s}
  end

  # (what an Ex command changes joins the undo step there is, as what a
  # key does, when no key was typed since: `:s` in a register being run)
  defp exec(s, {:prompt, :ex, text}) do
    {result, s} = ex(%{s | joining: not s.synced}, text)
    {result, %{s | joining: false, synced: false}}
  end

  defp exec(s, {:prompt, tag, text}), do: Commands.prompt(s, tag, text)
  defp exec(s, {:command, name, args, count}), do: command(s, name, %{args: args, count: count})
  defp exec(s, {:unsupported, what}), do: {:error, Session.error(s, what <> " not in this version")}
  defp exec(s, :complete), do: {:ok, Commands.complete(s)}
  defp exec(s, :escape), do: {:ok, s}
  defp exec(s, _other), do: {:ok, s}

  # What a register holds now: `{value | nil | {:error, message}, session}`.
  # The expression register is evaluated here, each time it is read.
  @doc false
  def register_value(s, "=") do
    case s.expression do
      nil ->
        {nil, s}

      code ->
        case VimScenic.Runtime.Eval.value(s, code) do
          {{:ok, value}, s} -> {as_register(value), s}
          {{:error, message}, s} -> {{:error, message}, s}
        end
    end
  end

  def register_value(s, register), do: {Session.get_register(s, register), s}

  # What an expression came to, as text for a register: a list is lines, a
  # text that ends in a line break is whole lines, and anything else is
  # written as it would be printed.
  defp as_register(list) when is_list(list) do
    if Enum.all?(list, &is_binary/1),
      do: %{text: Enum.join(list, "\n"), linewise: true},
      else: %{text: inspect(list), linewise: false}
  end

  defp as_register(text) when is_binary(text) do
    if String.ends_with?(text, "\n"),
      do: %{text: String.trim_trailing(text, "\n"), linewise: true},
      else: %{text: text, linewise: false}
  end

  defp as_register(value) do
    text = if String.Chars.impl_for(value), do: to_string(value), else: inspect(value)
    %{text: text, linewise: false}
  end

  # ── commands ────────────────────────────────────────────────────────────

  @doc false
  def ex(%Session{} = s, text) do
    with {:ok, parsed} <- Ex.parse(text),
         :ok <- Ex.check_range(parsed.range) do
      case parsed do
        %{name: "", range: nil} ->
          {:ok, s}

        %{name: "", range: {_, address}} ->
          Session.buf(s, {:goto_line, address})

        %{name: "", range: :all} ->
          Session.buf(s, {:goto_line, {:last, 0}})

        %{command: command} ->
          case ex_command(s, command, text) do
            {:ok, name} -> command(s, name, ex_args(s.commands[name], parsed))
            {:error, message} -> {:error, Session.error(s, message)}
          end
      end
    else
      {:error, message} -> {:error, Session.error(s, message)}
    end
  end

  @doc """
  The command a name typed after `:` runs, as `{:ok, command_name}`, or why
  it runs none.
  """
  @spec ex_lookup(Session.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def ex_lookup(%Session{} = s, typed) do
    with {:ok, %{command: command}} <- Ex.parse(typed), do: ex_command(s, command, typed)
  end

  # The command a name on the command line runs. One of Vim's commands is
  # found by its full name, however it was typed; one the editor does not
  # have is answered as Neovim answers a command it was built without. The
  # editor's own commands and those a configuration defines begin with a
  # capital, and answer to any beginning that could be no other.
  defp ex_command(s, {:vim, full}, text) do
    case s.ex[full] do
      nil -> {:error, "E319: The command is not available in this version: #{line(text)}"}
      name -> {:ok, name}
    end
  end

  defp ex_command(s, {:own, typed}, text) do
    case s.ex[typed] do
      nil ->
        case for {ex, name} <- s.ex, String.starts_with?(ex, typed), uniq: true, do: name do
          [name] -> {:ok, name}
          [] -> {:error, "E492: Not an editor command: #{line(text)}"}
          _ -> {:error, "E464: Ambiguous use of user-defined command: #{line(text)}"}
        end

      name ->
        {:ok, name}
    end
  end

  defp ex_command(_s, nil, text), do: {:error, "E492: Not an editor command: #{line(text)}"}

  defp line(text), do: text |> String.trim() |> String.trim_leading(":")

  # What a command is given of the line: the name it was called by, and its
  # argument without the white space after it, unless that is text to the
  # command (`:s/a/b /`).
  defp ex_args(command, parsed) do
    {_, ex} = parsed.command
    arg = if command[:raw], do: parsed.arg, else: String.trim_trailing(parsed.arg)
    parsed |> Map.drop([:name, :command]) |> Map.merge(%{arg: arg, ex: ex})
  end

  @doc false
  def command(%Session{} = s, name, args) do
    args = Map.merge(%{arg: "", bang: false, range: nil, count: nil, args: [], ex: nil}, args)

    case s.commands[name] do
      nil ->
        {:error, Session.error(s, "Unknown command: #{name}")}

      %{user: true, run: fun} ->
        {:ok, VimScenic.Runtime.Eval.run_user_command(s, name, fun, args)}

      %{run: fun} ->
        case fun.(s, args) do
          %Session{} = s -> {:ok, s}
          {:ok, %Session{} = s} -> {:ok, s}
          {:error, message} when is_binary(message) -> {:error, Session.error(s, message)}
          {:error, message, %Session{} = s} -> {:error, Session.error(s, message)}
        end
    end
  end

  # ── mouse ───────────────────────────────────────────────────────────────

  defp click_at(s, x, y) do
    case MenuBar.click(s, {x, y}) do
      # on the bar or in an open menu: nothing underneath is clicked
      {:menu, s} -> s
      # anywhere else; a menu that was open has closed
      {:pass, s} -> click_cell(s, floor(x), floor(y))
    end
  end

  defp click_cell(s, x, y) do
    # A click away from the command line or the command bar dismisses it,
    # as Escape would, and is then an ordinary click.
    s = dismiss(s)
    rects = Session.rects(s)

    case Layout.pane_at(rects, {x, y}) do
      nil ->
        s

      pane ->
        s = Session.focus_pane(%{s | message: nil}, pane)
        # a click ends a selection; an insert goes on at the place clicked
        s =
          if s.vim.mode in [:visual, :visual_line, :visual_block],
            do: Session.leave_mode(s),
            else: s

        {rx, ry, _w, h} = rects[pane]
        {_, doc} = Session.doc_of(s, pane)
        # the last row of a pane is its status line
        if y - ry < h - 1, do: Document.click(doc.pid, pane, y - ry, x - rx)
        s
    end
  end

  # ── documents ───────────────────────────────────────────────────────────

  # The file changed under a buffer with unsaved changes. A handler of
  # `FileChangedShell` decides what happens, by `v:fcs_choice`: "reload" or
  # "edit" read the file again and the changes are lost; anything else
  # leaves the buffer alone. With no handler the editor says so and waits.
  defp doc_event(s, id, :changed_on_disk) do
    name = Document.info(s.docs[id].pid).name

    if Events.any?(s, "FileChangedShell") do
      s = %{s | v: Map.merge(s.v, %{"fcs_reason" => "conflict", "fcs_choice" => ""})}
      s = Events.emit(s, "FileChangedShell", buf: id)
      {choice, v} = Map.pop(s.v, "fcs_choice", "")
      s = %{s | v: Map.delete(v, "fcs_reason")}

      if choice in ["reload", "edit"] and is_map_key(s.docs, id) do
        case Document.reload(s.docs[id].pid) do
          :ok -> s |> Events.reread(id) |> Events.emit("FileChangedShellPost", buf: id)
          {:error, message} -> Session.error(s, message)
        end
      else
        s
      end
    else
      Session.error(s, "#{name} changed on disk, and this buffer has unsaved changes")
    end
  end

  defp doc_event(s, id, :reloaded) do
    name = Document.info(s.docs[id].pid).name

    s
    |> Session.info("#{name} changed on disk: reloaded")
    |> VimScenic.Runtime.Diff.changed(id)
    |> Events.reread(id)
    |> Events.emit("FileChangedShellPost", buf: id)
  end

  defp doc_event(s, _id, {:effects, effects}), do: Commands.effects(s, effects)
  defp doc_event(s, _id, _event), do: s

  # A document that crashed takes its unsaved text with it. Say so, and give
  # its panes an empty buffer; never quietly reopen the file as if clean.
  defp doc_down(s, id, reason) do
    panes = for {pane, %{doc: ^id}} <- s.panes, do: pane
    name = (s.docs[id].path && Session.display_name(s, s.docs[id].path)) || "buffer #{id}"
    special = s.special |> Enum.reject(fn {_, v} -> v == id end) |> Map.new()
    s = Events.forget_buffer(%{s | docs: Map.delete(s.docs, id), special: special}, id)

    s =
      Enum.reduce(panes, s, fn pane, s ->
        record = s.panes[pane]
        # the dead document's slot was released when it went down
        s = %{s | panes: Map.delete(s.panes, pane), free: s.free ++ [record.source]}

        # the dock closes with its list; any other pane gets an empty buffer
        with true <- Layout.dock?(s.layout, pane),
             {:ok, layout} <- Layout.close(s.layout, pane) do
          Session.sync_geometry(%{s | layout: layout})
        else
          _ ->
            {:ok, s, doc} = Session.scratch(s, "", "[No Name]")
            Session.show(s, pane, doc)
        end
      end)

    if reason in [:normal, :shutdown],
      do: s,
      else: Session.error(s, "#{name} crashed; its unsaved changes are lost")
  end

  # ── publishing ──────────────────────────────────────────────────────────

  # After anything that may have changed the session: publish, then act on a
  # quit that was granted.
  defp finish(s) do
    # a watch on the variables of a buffer or window that is gone is over
    s = if s.watchers == [], do: s, else: VimScenic.Runtime.Vars.prune(s)
    # what the editor did is done: the events of the main loop, and those of
    # leaving when it was told to quit
    s = if s.quit, do: Events.leaving(s), else: Events.idle(s)
    s = publish(s)
    Interrupt.mapped(Mappings.interrupt_mapped?(s))

    if s.quit do
      case Application.get_env(:vim_scenic, :on_quit, :stop) do
        :stop -> System.stop(0)
        _ -> :ok
      end
    end

    s
  end

  defp publish(s) do
    snapshots = %{
      Sources.layout() => layout_snapshot(s),
      Sources.input() => input_snapshot(s),
      Sources.picker() => Picker.snapshot(s),
      Sources.menu() => MenuBar.snapshot(s)
    }

    # Each published value carries a revision, so a component that is behind
    # can tell that a newer one is already on its way and skip to it.
    revision = Map.get(s.published, :revision, 0)

    {revision, _} =
      Enum.reduce(snapshots, {revision, nil}, fn {source, value}, {revision, _} ->
        # A source this workspace has not written yet is always written,
        # even when the value is nil: the retained value may be from before
        # a restart, and a command bar that was open then must close.
        if Map.fetch(s.published, source) != {:ok, value} do
          Scenic.PubSub.publish(source, %{rev: revision + 1, value: value})
          {revision + 1, nil}
        else
          {revision, nil}
        end
      end)

    # what a replacement would need to be told (see `init/1`)
    kept = [size: s.size, root: s.root]
    if s.published[:kept] != kept, do: Application.put_env(:vim_scenic, @kept, kept)

    %{s | published: snapshots |> Map.put(:revision, revision) |> Map.put(:kept, kept)}
  end

  defp layout_snapshot(s) do
    rects = Session.rects(s)

    panes =
      for pane <- Layout.panes(s.layout), record = s.panes[pane], rect = rects[pane] do
        %{
          id: pane,
          rect: rect,
          source: record.source,
          token: {pane, record.gen},
          doc: record.doc,
          dock: Layout.dock?(s.layout, pane)
        }
      end

    # while the command bar is open, typing does not go to a pane
    mode = if s.picker, do: :cmdline, else: Vim.shown(s.vim)

    %{
      size: s.size,
      focus: Session.focus(s),
      mode: mode,
      # the register keys are being recorded into, for the status line
      recording: s.vim.recording || nil,
      panes: panes,
      quit: s.quit,
      # the bar takes room above the panes, so whether it is there is layout
      menubar: s.menu.shown
    }
  end

  defp input_snapshot(s) do
    line = s.vim.cmdline

    %{
      mode: Vim.label(s.vim),
      pending: Keys.format(s.vim.keys),
      cmdline: line && %{label: line.label, text: line.text, pos: line.pos},
      message: menu_tip(s) || s.message
    }
  end

  # While a menu is open, the message line says what the selected item does.
  # It is shown, not stored: it goes when the menu closes.
  defp menu_tip(s) do
    case MenuBar.tip(s) do
      nil -> nil
      tip -> %{text: tip, kind: :info}
    end
  end
end
