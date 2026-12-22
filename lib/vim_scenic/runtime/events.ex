defmodule VimScenic.Runtime.Events do
  @moduledoc """
  The event bus: Vim's autocommand events, announced as the editor does the
  things they are about, to the functions that asked to be told.

  `:autocmd`, patterns and groups are step 6.2 of the parity plan and sit on
  top of this; here are the events themselves and the rules of announcing
  them, which are Vim's.

  ## Handlers

  A handler is a function of one argument, given what the event is about:

      %{id:, event:, group:, buf:, file:, match:, win:, data:}

  `buf` is the number of the buffer the event is about (which for some
  events is not the current buffer), `file` its name, `match` what a pattern
  would be matched against (the full path for a buffer event, the option's
  name for `OptionSet`, `"n:i"` for `ModeChanged`), `win` a window id and
  `data` the fields Vim gives in `v:event`. A handler that returns `:delete`
  is taken away.

  ## How they are run

  Handlers of an event run in the order they were added, one after another,
  and the editor does nothing else until the last has returned: no key is
  read, no other message is taken. Each runs in a process of its own, so it
  may call `VimScenic.API`; the workspace answers what it asks while it
  waits for it. (Only that process is answered. One it starts, and waits
  for, waits until the handler is over.) `Ctrl-C` stops a handler that does
  not return.

  The handlers that run are those there were when the event fired: one
  added while they run waits for the next time, one taken away meanwhile
  does not run, and neither does one that belonged to a buffer wiped out
  meanwhile.

  ## Nesting

  What a handler does announces nothing, unless the handler was added with
  `nested: true` (Vim's `++nested`): `:edit` in a handler reads the file
  and no `BufRead` handler hears of it. Nested, events go ten deep and no
  deeper (`E218`). A few events are announced whatever is running, because
  they come from outside (`VimScenic.Core.Events.always?/1`), and a few
  never give rise to themselves (`single?/1`).

  ## Locks

  While the handlers of some events run, some things may not be done, and
  doing them is Vim's error (`VimScenic.Core.Events.lock/1`): the text may
  not be changed in a handler of `InsertCharPre` or `TextYankPost`, and so
  on. The lock holds for whatever the handler calls.

  ## What is put back

  The pattern `n` searches for and the change `.` repeats are, after the
  handlers of an event, what they were before: a handler may search and
  edit without the user's next `n` or `.` becoming the handler's.

  ## Errors

  A handler that raises is reported in the message line and the others
  still run. `attempt/3` says whether any did, so that a command can be
  abandoned when a handler of its `…Pre` event failed.

  ## Events of the main loop

  Some events are not announced where the thing happens but when the editor
  has finished with a key and is about to wait for the next: `CursorMoved`,
  `TextChanged`, `WinResized`, `WinScrolled`, `SafeState` and their Insert
  mode forms (`idle/1`). Keys that arrive together, as from `keys/1` or a
  mapping, are typeahead: there is one such moment after the last of them.

  ## Cost

  An event nobody listens to costs a look at an empty list: its data is not
  built, and nothing is asked of any document.
  """

  alias VimScenic.Core.Events, as: Table
  alias VimScenic.Core.{Layout, Options, Vim}
  alias VimScenic.Runtime.{Document, Session, Workspace}

  defstruct handlers: [],
            next: 1,
            # the events being handled now, innermost first:
            # %{event:, nested:, lock:, data:}
            stack: [],
            # what the events of the main loop were last told
            cursor: nil,
            ticks: %{},
            sizes: %{},
            views: %{},
            # the timer of CursorHold: nil (a key was typed since it last
            # ran), a reference (it is running) or :done
            hold: nil,
            # buffers whose BufNew has been announced, and those whose file
            # is still to be announced as read
            announced: MapSet.new(),
            unread: %{},
            # VimEnter has been announced; VimLeave has
            entered: false,
            left: false

  @type handler :: %{
          id: pos_integer,
          event: String.t(),
          buffer: pos_integer | nil,
          nested: boolean,
          once: boolean,
          fun: (map -> term)
        }

  # ── the handlers ────────────────────────────────────────────────────────

  @doc """
  Add a handler for one event or several. `opts`: `buffer:` a buffer number
  (or `true` for the current buffer) to hear only of that buffer's events,
  `nested: true`, `once: true`. Returns the handler's id.
  """
  @spec add(Session.t(), String.t() | [String.t()], keyword, (map -> term)) ::
          {:ok, Session.t(), pos_integer} | {:error, String.t()}
  def add(%Session{events: ev} = s, events, opts, fun) when is_function(fun, 1) do
    with {:ok, names} <- names(List.wrap(events)),
         {:ok, buffer} <- buffer(s, opts[:buffer]),
         :ok <- known(opts) do
      added =
        for event <- names do
          %{
            id: ev.next,
            event: event,
            buffer: buffer,
            nested: !!opts[:nested],
            once: !!opts[:once],
            fun: fun
          }
        end

      {:ok, %{s | events: %{ev | handlers: ev.handlers ++ added, next: ev.next + 1}}, ev.next}
    end
  end

  defp names([]), do: {:error, "E216: No such event: "}

  defp names(events) do
    Enum.reduce_while(events, {:ok, []}, fn event, {:ok, acc} ->
      case Table.canonical(to_string(event)) do
        nil -> {:halt, {:error, "E216: No such event: #{event}"}}
        name -> {:cont, {:ok, acc ++ [name]}}
      end
    end)
  end

  defp buffer(_s, nil), do: {:ok, nil}
  defp buffer(s, true), do: {:ok, elem(Session.doc_of(s), 0)}

  defp buffer(s, id) when is_integer(id) do
    if is_map_key(s.docs, id),
      do: {:ok, id},
      else: {:error, "E680: <buffer=#{id}>: invalid buffer number"}
  end

  defp buffer(_s, other), do: {:error, "E680: <buffer=#{inspect(other)}>: invalid buffer number"}

  # `pattern:` and `group:` are step 6.2's
  defp known(opts) do
    case Keyword.keys(opts) -- [:buffer, :nested, :once] do
      [] -> :ok
      [key | _] -> {:error, "The #{key} option of autocmd is not in this version"}
    end
  end

  @doc "Take a handler away by its id. Taking away one that is not there does nothing."
  @spec remove(Session.t(), pos_integer) :: Session.t()
  def remove(%Session{events: ev} = s, id),
    do: %{s | events: %{ev | handlers: Enum.reject(ev.handlers, &(&1.id == id))}}

  @doc "The handlers, in the order they run: `%{id:, event:, buffer:, nested:, once:}`."
  @spec list(Session.t(), String.t() | nil) :: [map]
  def list(%Session{events: ev}, event \\ nil) do
    event = event && Table.canonical(event)
    for h <- ev.handlers, event == nil or h.event == event, do: Map.delete(h, :fun)
  end

  @doc "Whether anything listens to the event (or to any of several)."
  @spec any?(Session.t(), String.t() | [String.t()]) :: boolean
  def any?(%Session{events: %{handlers: []}}, _events), do: false

  def any?(%Session{events: ev}, events) do
    events = List.wrap(events)
    Enum.any?(ev.handlers, &(&1.event in events))
  end

  @doc "A buffer is gone for good: so are the handlers that were its own."
  @spec forget_buffer(Session.t(), pos_integer) :: Session.t()
  def forget_buffer(%Session{events: ev} = s, id) do
    ev = %{
      ev
      | handlers: Enum.reject(ev.handlers, &(&1.buffer == id)),
        ticks: Map.delete(ev.ticks, id),
        announced: MapSet.delete(ev.announced, id),
        unread: Map.delete(ev.unread, id)
    }

    %{s | events: ev}
  end

  # ── announcing ──────────────────────────────────────────────────────────

  @doc """
  Announce an event. `fields` say what it is about, as a keyword list or a
  function that returns one (called only when somebody listens): `buf:` (the
  current buffer when left out), `file:` and `match:` (the buffer's name and
  path when left out), `win:` and `data:`.
  """
  @spec emit(Session.t(), String.t(), keyword | (-> keyword)) :: Session.t()
  def emit(%Session{events: %{handlers: []}} = s, _event, _fields), do: s
  def emit(%Session{} = s, event, fields), do: s |> announce(event, fields) |> elem(2)

  def emit(%Session{} = s, event), do: emit(s, event, [])

  @doc "Announce an event and say whether its handlers all ran without error: `{:ok | :error, session}`."
  @spec attempt(Session.t(), String.t(), keyword | (-> keyword)) :: {:ok | :error, Session.t()}
  def attempt(%Session{events: %{handlers: []}} = s, _event, _fields), do: {:ok, s}

  def attempt(%Session{} = s, event, fields) do
    {status, _data, s} = announce(s, event, fields)
    {status, s}
  end

  @doc "Announce an event whose handlers may change its data: `{data, session}`, the data as they left it."
  @spec ask(Session.t(), String.t(), keyword | (-> keyword)) :: {map, Session.t()}
  def ask(%Session{} = s, event, fields) do
    case announce(s, event, fields) do
      {_status, nil, s} -> {Map.new((is_function(fields) && []) || fields[:data] || %{}), s}
      {_status, data, s} -> {data, s}
    end
  end

  # `{status, data | nil, session}`: the data is nil when nobody was told.
  defp announce(%Session{events: ev} = s, event, fields) do
    with true <- Enum.any?(ev.handlers, &(&1.event == event)),
         {:ok, s} <- admit(s, event) do
      fields = if is_function(fields, 0), do: fields.(), else: fields
      {buf, file, match} = about(s, fields)

      payload = %{
        event: event,
        group: nil,
        buf: buf,
        file: file,
        match: match,
        win: fields[:win] || Session.winid(Session.focus(s)),
        data: Map.new(fields[:data] || %{})
      }

      # the handlers there are now, for this buffer
      handlers = for h <- ev.handlers, h.event == event, h.buffer in [nil, buf], do: h

      # What the handlers search for and change is their own business: the
      # pattern `n` goes to and the change `.` repeats are afterwards what
      # they were before.
      {search, change} = {s.search, s.vim.last_change}
      {status, data, s} = run(s, handlers, payload, :ok)
      {status, data, %{s | search: search, vim: %{s.vim | last_change: change}}}
    else
      false -> {:ok, nil, s}
      {:drop, s} -> {:ok, nil, s}
    end
  end

  # Whether an event that comes up while handlers run is announced.
  defp admit(%Session{events: %{stack: []}} = s, _event), do: {:ok, s}

  defp admit(%Session{events: %{stack: [running | _] = stack}} = s, event) do
    cond do
      Table.single?(event) and Enum.any?(stack, &(&1.event == event)) -> {:drop, s}
      Table.always?(event) -> {:ok, s}
      not running.nested -> {:drop, s}
      length(stack) >= 10 -> {:drop, Session.error(s, "E218: Autocommand nesting too deep")}
      true -> {:ok, s}
    end
  end

  # What an event is about: the buffer's number, its name, and its path.
  defp about(s, fields) do
    buf = Keyword.get_lazy(fields, :buf, fn -> elem(Session.doc_of(s), 0) end)

    {file, match} =
      case s.docs[buf] do
        %{path: path} when is_binary(path) -> {Session.display_name(s, path), path}
        _ -> {"", ""}
      end

    {buf, Keyword.get(fields, :file, file), Keyword.get(fields, :match, match)}
  end

  defp run(s, [], payload, status), do: {status, payload.data, s}

  defp run(%Session{events: ev} = s, [h | rest], payload, status) do
    if Enum.any?(ev.handlers, &(&1.id == h.id and &1.event == h.event)) do
      # `once` is over before it runs, as Vim's ++once is
      s = if h.once, do: take(s, h), else: s
      frame = %{event: h.event, nested: h.nested, lock: Table.lock(h.event), data: payload.data}
      s = update_in(s.events.stack, &[frame | &1])
      {result, s} = inside(s, fn -> h.fun.(Map.put(payload, :id, h.id)) end)
      [frame | stack] = s.events.stack
      s = put_in(s.events.stack, stack)
      payload = %{payload | data: frame.data}

      case result do
        {:ok, :delete} ->
          run(remove(s, h.id), rest, payload, status)

        {:ok, _} ->
          run(s, rest, payload, status)

        {:error, message} ->
          s = Session.error(s, "Error in #{h.event} handler: #{message}")
          run(s, rest, payload, :error)
      end
    else
      # taken away since the event fired, or its buffer was wiped out
      run(s, rest, payload, status)
    end
  end

  defp take(%Session{events: ev} = s, h) do
    kept = Enum.reject(ev.handlers, &(&1.id == h.id and &1.event == h.event))
    %{s | events: %{ev | handlers: kept}}
  end

  # ── a function of the user's, run while the workspace waits ─────────────

  @doc """
  Run `fun` in a process of its own and wait for it, answering meanwhile
  what it asks of the workspace: `{{:ok, value} | {:error, message},
  session}`. Called in the workspace's process.
  """
  @spec inside(Session.t(), (-> term)) :: {{:ok, term} | {:error, String.t()}, Session.t()}
  def inside(%Session{} = s, fun) when is_function(fun, 0) do
    {pid, ref} = spawn_monitor(fn -> exit({:returned, guarded(fun)}) end)
    serve(s, pid, ref)
  end

  defp guarded(fun) do
    {:ok, fun.()}
  rescue
    error -> {:error, Exception.message(error)}
  catch
    :throw, value -> {:error, "uncaught throw: #{inspect(value)}"}
    :exit, reason -> {:error, "exited: #{inspect(reason)}"}
  end

  defp serve(s, pid, ref) do
    receive do
      {:"$gen_call", {^pid, _tag} = from, request} ->
        {reply, s} = Workspace.serve(request, s)
        GenServer.reply(from, reply)
        serve(s, pid, ref)

      {:DOWN, ^ref, :process, ^pid, {:returned, result}} ->
        {result, s}

      {:DOWN, ^ref, :process, ^pid, reason} ->
        {{:error, "stopped: #{inspect(reason)}"}, s}

      # Ctrl-C, typed while it runs: it stops the handler, and is not read
      # as a key as well
      {:"$gen_cast", {:input, _event, _stamp, :interrupt}} ->
        Process.exit(pid, :kill)
        upto = VimScenic.Runtime.Interrupt.answer()
        typeahead = VimScenic.Core.Typeahead.flush(s.typeahead, :all)

        receive do
          {:DOWN, ^ref, :process, ^pid, _} ->
            {{:error, "Interrupted"}, %{s | flushed: upto, typeahead: typeahead}}
        end
    end
  end

  # ── what a handler may not do ───────────────────────────────────────────

  @doc """
  Vim's error for doing `action` now (`:text`, `:switch`, `:layout`,
  `:delete`), or `nil` when it is allowed: it is not while a handler runs
  whose event forbids it.
  """
  @spec refusal(Session.t(), atom) :: String.t() | nil
  def refusal(%Session{events: %{stack: []}}, _action), do: nil

  def refusal(%Session{events: %{stack: stack}}, action) do
    Enum.find_value(stack, fn frame ->
      if frame.lock && Table.forbids?(frame.lock, action), do: Table.refusal(frame.lock)
    end)
  end

  @doc "Refuse `action` if a handler's event forbids it: the request the handler made is abandoned."
  @spec allow!(Session.t(), atom) :: Session.t()
  def allow!(%Session{} = s, action) do
    case refusal(s, action) do
      nil -> s
      message -> throw({:locked, message})
    end
  end

  # ── the data of the event being handled ─────────────────────────────────

  @doc "The data of the event being handled (`v:event`), or an empty map."
  @spec data(Session.t()) :: map
  def data(%Session{events: %{stack: [frame | _]}}), do: frame.data
  def data(%Session{}), do: %{}

  @doc """
  Change the data of the event being handled, where Vim lets a handler:
  `abort` of `CmdlineLeave`, from false to true.
  """
  @spec put_data(Session.t(), map) :: {:ok, Session.t()} | {:error, String.t()}
  def put_data(%Session{events: %{stack: [%{event: "CmdlineLeave"} = frame | rest]}} = s, %{} = new) do
    abort = frame.data[:abort] || Map.get(new, :abort, Map.get(new, "abort")) == true
    {:ok, put_in(s.events.stack, [%{frame | data: Map.put(frame.data, :abort, abort)} | rest])}
  end

  def put_data(%Session{}, _new), do: {:error, "E46: Cannot change read-only variable \"v:event\""}

  # ── buffers coming and going ────────────────────────────────────────────

  @doc "Announce a buffer that was made, once: `BufNew`, and `BufAdd` when it is listed."
  @spec new_buffer(Session.t(), pos_integer) :: Session.t()
  def new_buffer(%Session{events: ev} = s, id) do
    cond do
      MapSet.member?(ev.announced, id) or not is_map_key(s.docs, id) ->
        s

      ev.handlers == [] ->
        put_in(s.events.announced, MapSet.put(ev.announced, id))

      true ->
        s = put_in(s.events.announced, MapSet.put(ev.announced, id))
        s = emit(s, "BufNew", buf: id)
        if Session.listed?(s, id), do: emit(s, "BufAdd", buf: id), else: s
    end
  end

  @doc "A buffer was given another number: what is remembered about it goes with it."
  @spec renumbered(Session.t(), pos_integer, pos_integer) :: Session.t()
  def renumbered(%Session{events: ev} = s, from, to) do
    move = fn map ->
      case Map.pop(map, from) do
        {nil, map} -> Map.delete(map, to)
        {value, map} -> Map.put(map, to, value)
      end
    end

    announced = ev.announced |> MapSet.delete(from) |> MapSet.delete(to)
    %{s | events: %{ev | unread: move.(ev.unread), ticks: move.(ev.ticks), announced: announced}}
  end

  @doc "A buffer was started from a file (`:read`) or for a file that is not there (`:new_file`): say so when it is first entered."
  @spec unread(Session.t(), pos_integer, :read | :new_file) :: Session.t()
  def unread(%Session{events: ev} = s, id, how),
    do: %{s | events: %{ev | unread: Map.put(ev.unread, id, how)}}

  @doc "Announce the reading of a buffer's file, if it has not been: `BufReadPre` and `BufReadPost`, or `BufNewFile`."
  @spec read(Session.t(), pos_integer) :: Session.t()
  def read(%Session{events: ev} = s, id) do
    case Map.pop(ev.unread, id) do
      {nil, _} ->
        s

      {how, unread} ->
        s = %{s | events: %{ev | unread: unread}}

        case how do
          :read -> s |> emit("BufReadPre", buf: id) |> emit("BufReadPost", buf: id)
          :new_file -> emit(s, "BufNewFile", buf: id)
        end
    end
  end

  @doc "A buffer's text was read again from its file: the text is as the file has it, and no `TextChanged` follows."
  @spec reread(Session.t(), pos_integer) :: Session.t()
  def reread(%Session{events: %{handlers: []}} = s, _id), do: s

  def reread(%Session{} = s, id) do
    s = s |> emit("BufReadPre", buf: id) |> emit("BufReadPost", buf: id)

    case s.docs[id] do
      nil -> s
      doc -> put_in(s.events.ticks[id], %{normal: Document.info(doc.pid).changedtick, insert: nil})
    end
  end

  # ── starting and leaving ────────────────────────────────────────────────

  @doc "The editor has started and the configuration has been read: `BufWinEnter`, `BufEnter`, `VimEnter`."
  @spec entered(Session.t()) :: Session.t()
  def entered(%Session{events: %{entered: true}} = s), do: s

  def entered(%Session{} = s) do
    s = put_in(s.events.entered, true)
    s = Enum.reduce(Map.keys(s.docs), s, &new_buffer(&2, &1))
    {id, _} = Session.doc_of(s)
    s |> emit("BufWinEnter", buf: id) |> emit("BufEnter", buf: id) |> emit("VimEnter", buf: id)
  end

  @doc "The editor is about to stop: `ExitPre`, each shown buffer leaving its window, `VimLeavePre`, `VimLeave`."
  @spec leaving(Session.t()) :: Session.t()
  def leaving(%Session{events: %{left: true}} = s), do: s
  def leaving(%Session{events: %{handlers: []}} = s), do: put_in(s.events.left, true)

  def leaving(%Session{} = s) do
    s = s.events.left |> put_in(true) |> emit("ExitPre")
    shown = for pane <- Layout.panes(s.layout), record = s.panes[pane], uniq: true, do: record.doc

    s =
      Enum.reduce(shown, s, fn id, s ->
        s |> emit("BufWinLeave", buf: id) |> emit("BufUnload", buf: id)
      end)

    s |> emit("VimLeavePre") |> emit("VimLeave")
  end

  # ── the events of the main loop ─────────────────────────────────────────

  @doc """
  The editor has finished with what it was given and is about to wait:
  announce what changed since the last time (`CursorMoved`, `TextChanged`,
  `WinResized`, `WinScrolled`, `SafeState`, their Insert mode forms) and
  start the clock of `CursorHold`.
  """
  @spec idle(Session.t()) :: Session.t()
  def idle(%Session{events: %{handlers: []}} = s), do: s
  def idle(%Session{events: %{entered: false}} = s), do: s
  def idle(%Session{events: %{stack: [_ | _]}} = s), do: s

  def idle(%Session{} = s) do
    mode = Vim.mode_name(s.vim)

    s
    |> unannounced()
    |> moved(mode)
    |> changed(mode)
    |> windows(mode)
    |> safe(mode)
    |> hold(mode)
  end

  # a buffer made without being shown is announced by now
  defp unannounced(s) do
    case for id <- Map.keys(s.docs), not MapSet.member?(s.events.announced, id), do: id do
      [] -> s
      ids -> Enum.reduce(Enum.sort(ids), s, &new_buffer(&2, &1))
    end
  end

  # The cursor is somewhere else than when it was last announced (another
  # window, or another line or column: the same place in another buffer is
  # the same place), or the line it is on was changed. One place is
  # remembered for Normal and Insert mode both, and only what is announced
  # is remembered.
  defp moved(s, mode) do
    event =
      cond do
        mode in ["n", "v", "V"] -> "CursorMoved"
        mode == "i" -> "CursorMovedI"
        true -> nil
      end

    if event && any?(s, event) do
      pane = Session.focus(s)
      {id, doc} = Session.doc_of(s)
      glance = Document.glance(doc.pid, pane)
      {line, _} = glance.cursor

      {moved?, touched?} =
        case {s.events.cursor, glance.touched} do
          {{^pane, ^id, pos}, {first, last}} ->
            {pos != glance.cursor, line >= first and line <= last}

          {{^pane, _, pos}, _} ->
            {pos != glance.cursor, false}

          _ ->
            {true, false}
        end

      if moved? or touched? do
        s = emit(s, event, buf: id)
        # where it is once the handlers have run is what was announced
        {id, doc} = Session.doc_of(s)
        pane = Session.focus(s)
        put_in(s.events.cursor, {pane, id, Document.glance(doc.pid, pane).cursor})
      else
        s
      end
    else
      s
    end
  end

  # The text is not what it was when it was last announced. In Normal mode
  # that is `TextChanged`, in Insert mode `TextChangedI`, which tells only
  # of what was changed since Insert mode was entered or by entering it.
  # Leaving Insert mode, a change `TextChangedI` told of is not told again.
  defp changed(s, mode) do
    cond do
      mode == "c" or not any?(s, ["TextChanged", "TextChangedI"]) ->
        s

      mode == "i" ->
        {id, doc} = Session.doc_of(s)
        tick = Document.glance(doc.pid, Session.focus(s)).tick
        ticks = Map.get(s.events.ticks, id, %{normal: 2, insert: nil})

        if any?(s, "TextChangedI") and ticks.insert != nil and ticks.insert != tick do
          s = emit(s, "TextChangedI", buf: id)
          put_tick(s, id, :insert)
        else
          if ticks.insert == nil, do: put_in(s.events.ticks[id], %{ticks | insert: tick}), else: s
        end

      # an operator waiting for its motion is half a command
      mode == "no" ->
        s

      true ->
        {id, doc} = Session.doc_of(s)
        tick = Document.glance(doc.pid, Session.focus(s)).tick
        ticks = Map.get(s.events.ticks, id, %{normal: 2, insert: nil})
        # what TextChangedI told of last
        ticks =
          if any?(s, "TextChangedI") and ticks.insert == tick,
            do: %{ticks | normal: tick},
            else: ticks

        s = put_in(s.events.ticks[id], %{ticks | insert: tick})

        if any?(s, "TextChanged") and ticks.normal != tick do
          s = emit(s, "TextChanged", buf: id)
          s |> put_tick(id, :normal) |> put_tick(id, :insert)
        else
          s
        end
    end
  end

  defp put_tick(s, id, which) do
    case s.docs[id] do
      nil ->
        s

      doc ->
        tick = Document.info(doc.pid).changedtick
        ticks = Map.get(s.events.ticks, id, %{normal: 2, insert: nil})
        put_in(s.events.ticks[id], Map.put(ticks, which, tick))
    end
  end

  # Windows that are not the size they were (`WinResized`), and windows
  # that show another part of their buffer or are another size
  # (`WinScrolled`). What is remembered is how things stood before the
  # handlers ran, so a scroll a handler makes is announced the next time.
  defp windows(s, mode) do
    if mode != "c" and any?(s, ["WinResized", "WinScrolled"]) do
      rects = Session.rects(s)
      panes = for pane <- Layout.panes(s.layout), is_map_key(rects, pane), do: pane
      sizes = Map.new(panes, fn pane -> {pane, {elem(rects[pane], 2), elem(rects[pane], 3)}} end)
      resized = for pane <- panes, sizes[pane] != s.events.sizes[pane], do: pane

      views =
        if any?(s, "WinScrolled") do
          Map.new(panes, fn pane ->
            view = Document.view(s.docs[s.panes[pane].doc].pid, pane)
            {pane, {(view && view.top) || 0, (view && Map.get(view, :left, 0)) || 0}}
          end)
        else
          %{}
        end

      before = s.events
      s = %{s | events: %{before | sizes: sizes, views: views}}

      s =
        if resized != [] and any?(s, "WinResized") do
          first = to_string(Session.winid(hd(resized)))
          data = %{windows: Enum.map(resized, &Session.winid/1)}
          emit(s, "WinResized", file: first, match: first, data: data)
        else
          s
        end

      scrolled =
        for pane <- panes,
            delta = delta(before.sizes[pane], sizes[pane], before.views[pane], views[pane]),
            delta != nil,
            do: {pane, delta}

      if scrolled != [] and any?(s, "WinScrolled") do
        first = to_string(Session.winid(elem(hd(scrolled), 0)))
        each = Map.new(scrolled, fn {pane, delta} -> {to_string(Session.winid(pane)), delta} end)

        all =
          Enum.reduce(scrolled, %{}, fn {_, delta}, acc ->
            Map.merge(acc, Map.new(delta, fn {k, v} -> {k, abs(v)} end), fn _, a, b -> a + b end)
          end)

        emit(s, "WinScrolled", file: first, match: first, data: Map.put(each, "all", all))
      else
        s
      end
    else
      s
    end
  end

  # How a window's size and view differ from what they were, or nil when
  # they do not. A window that was not there before has only a size.
  defp delta(old_size, {w, h}, old_view, view) do
    {ow, oh} = old_size || {0, 0}
    {top, left} = view || {0, 0}
    {otop, oleft} = old_view || {top, left}

    delta = %{
      width: w - ow,
      height: h - oh,
      topline: top - otop,
      leftcol: left - oleft,
      skipcol: 0,
      topfill: 0
    }

    if Enum.all?(delta, fn {_, v} -> v == 0 end), do: nil, else: delta
  end

  # Nothing is half typed: the editor is about to wait for a key.
  defp safe(s, _mode) do
    if any?(s, "SafeState") and s.vim.keys == [], do: emit(s, "SafeState"), else: s
  end

  # `CursorHold`: no key for 'updatetime' milliseconds in Normal mode, with
  # nothing half typed. Once it has run it does not run again until a key
  # has been typed.
  defp hold(s, mode) do
    cond do
      s.events.hold != nil ->
        s

      mode == "n" and s.vim.keys == [] and not s.vim.recording and any?(s, "CursorHold") ->
        token = make_ref()
        Process.send_after(self(), {:cursor_hold, token}, Options.get("updatetime", [s.options]))
        put_in(s.events.hold, token)

      true ->
        s
    end
  end

  @doc "A key was typed: the clock of `CursorHold` starts again."
  @spec typed(Session.t()) :: Session.t()
  def typed(%Session{events: %{hold: nil}} = s), do: s
  def typed(%Session{} = s), do: put_in(s.events.hold, nil)

  @doc "The clock of `CursorHold` ran out."
  @spec held(Session.t(), reference) :: Session.t()
  def held(%Session{events: %{hold: token}} = s, token) when is_reference(token) do
    s = put_in(s.events.hold, :done)

    if Vim.mode_name(s.vim) == "n" and s.vim.keys == [],
      do: emit(s, "CursorHold"),
      else: s
  end

  def held(%Session{} = s, _stale), do: s
end
