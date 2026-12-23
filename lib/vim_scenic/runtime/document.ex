defmodule VimScenic.Runtime.Document do
  @moduledoc """
  One open document: a process that owns a buffer and is the only writer of
  the frames its panes show.

  The document is the authority for its text, its history and the cursor of
  every pane attached to it, so an edit and all the cursors it moves change
  together. After every change it builds a frame for each attached pane (the
  visible rows, see `VimScenic.Core.Frame`) and publishes the ones that
  differ from what that pane already has. A pane that shows a different part
  of the document, or another document, is not told anything.

  File documents also watch their file on disk. List documents (the tree,
  search results) take their rows from a `VimScenic.Core.Provider`.

  Only the workspace calls a document. A document never calls the workspace
  back; it sends it messages (`{:doc_event, id, event}`).
  """

  use GenServer, restart: :temporary

  alias VimScenic.Adapters.{Files, Highlight}
  alias VimScenic.Core.{Buffer, Frame, Provider, Text}

  @disk_poll_ms 1_500
  @highlight_delay_ms 60
  @highlight_max_lines 20_000

  defstruct [
    :id,
    :kind,
    :name,
    :path,
    :buf,
    :disk,
    :disk_hash,
    :provider,
    :pstate,
    :owner,
    # the buffer's variables (`b:`), which go when it goes
    vars: %{},
    # the processes told of every change to the text, by monitor reference
    listeners: %{},
    rows: {},
    outputs: %{},
    decor: %{},
    jobs: %{},
    tasks: %{},
    notice: nil,
    conflict: false,
    lexer: nil,
    colours: %{},
    coloured: nil,
    colouring: false
  ]

  # ── client ──────────────────────────────────────────────────────────────

  @doc """
  Start a document.

    * `[id:, path:]` — a file (it need not exist yet)
    * `[id:, text:, name:]` — a scratch buffer
    * `[id:, provider: {module, args}, name:]` — a list
  """
  def start(opts) do
    opts = Keyword.put_new(opts, :owner, self())
    DynamicSupervisor.start_child(VimScenic.Documents, {__MODULE__, opts})
  end

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  def attach(doc, view, source, token, size, opts \\ []) do
    GenServer.call(doc, {:attach, view, source, token, size, opts})
  end

  def detach(doc, view), do: GenServer.call(doc, {:detach, view})
  def resize(doc, view, size), do: GenServer.call(doc, {:resize, view, size})

  @doc """
  Run a buffer command in a view. With `locked`, an error message, a command
  that would change the text is not run and the message is its error: the
  text may not be changed just now (`VimScenic.Runtime.Events`).
  """
  def command(doc, view, cmd, locked \\ nil), do: GenServer.call(doc, {:command, view, cmd, locked})

  @doc """
  What the events of the main loop ask of a view: where its cursor and its
  top line are, how many times the text has changed, and which lines
  changed since this was last asked (`{first, last}` or nil).
  """
  def glance(doc, view), do: GenServer.call(doc, {:glance, view})

  @doc "The text under a view's cursor (`VimScenic.Core.Buffer.under_cursor/3`), or nil."
  def under_cursor(doc, view, kind), do: GenServer.call(doc, {:under_cursor, view, kind})

  @doc "Give the document another number (see `Session.show/4` on a buffer used again)."
  def renumber(doc, id), do: GenServer.call(doc, {:renumber, id})
  def click(doc, view, row, col), do: GenServer.call(doc, {:click, view, row, col})
  def info(doc), do: GenServer.call(doc, :info)

  @doc """
  Write the buffer. With no `path`, to its own file. With one, `how` says
  what the name is for: `:write` writes a copy there and leaves the buffer
  as it was, name and unsaved changes and all, unless the buffer has no name
  yet, which then takes this one; `:saveas` writes there and the buffer is
  that file from then on. A file already there under another name than the
  buffer's is not written over unless `force?`.

  The report says where it wrote (`:path`), how much (`:lines`, `:bytes`),
  whether the file is new (`:new`) and whether the buffer now goes by that
  name (`:named`).
  """
  def save(doc, path \\ nil, force? \\ false, how \\ :write),
    do: GenServer.call(doc, {:save, path, force?, how}, 30_000)

  def reload(doc), do: GenServer.call(doc, :reload, 30_000)
  def lines(doc, first, count), do: GenServer.call(doc, {:lines, first, count})
  def contents(doc), do: GenServer.call(doc, :contents, 30_000)
  def view(doc, view), do: GenServer.call(doc, {:view, view})

  @doc """
  The marks set in the document as a view has them, each
  `%{pos: {line, column}, text: line}`: the column is the one `:marks`
  shows, brought into the line, and `text` the line the mark is on.
  """
  def marks(doc, view), do: GenServer.call(doc, {:marks, view})

  @doc "Take marks away, by name."
  def delete_marks(doc, names), do: GenServer.call(doc, {:delete_marks, names})

  @doc """
  A view's jump list as it is kept, for its window to take to another
  buffer: `{places, index}` (`VimScenic.Core.Buffer.take_jumps/3`).
  """
  def take_jumps(doc, view, leaving?), do: GenServer.call(doc, {:take_jumps, view, leaving?})

  @doc "Take the places that are in the buffer `file` out of the jump lists of this one's views."
  def forget_jumps(doc, file), do: GenServer.call(doc, {:forget_jumps, file})

  @doc """
  A view's jump list and the buffer's change list as `:jumps` and
  `:changes` show them: `%{jumps: {places, index}, changes: {places,
  index}}`, each place `%{at: {line, column}, file: file, text: line}`
  with the text of its line (nil for a place in another buffer).
  """
  def lists(doc, view), do: GenServer.call(doc, {:lists, view})
  def rename(doc, name), do: GenServer.call(doc, {:rename, name})
  def set_text(doc, text), do: GenServer.call(doc, {:set_text, text}, 30_000)
  def set_decor(doc, view, decor), do: GenServer.call(doc, {:set_decor, view, decor})

  @doc """
  Set an option's value in one of the document's stores: `:local` (this
  buffer), `:global` (the global value as the buffer knows it) or
  `{:window, view}`. See `VimScenic.Core.Buffer.put_option/4`.
  """
  def put_option(doc, scope, name, value),
    do: GenServer.call(doc, {:put_option, scope, name, value})

  @doc "The value of an option as a view of the document has it."
  def option(doc, view, name), do: GenServer.call(doc, {:option, view, name})

  @doc """
  Tell a process of every change to the text from now on. After each change
  it is sent `{:buffer_changes, id, changes}`, where `id` is the document's
  and `changes` are `t:VimScenic.Core.Buffer.change/0` records, oldest
  first: applied in order to a copy of the text, they keep the copy the
  same as the buffer. Returns `{:ok, changedtick}`, the tick the listener
  starts from. Listening ends with `unlisten/2`, or when the process ends.
  """
  def listen(doc, pid \\ self()), do: GenServer.call(doc, {:listen, pid})

  @doc "Stop telling a process of changes."
  def unlisten(doc, pid \\ self()), do: GenServer.call(doc, {:unlisten, pid})

  @doc "The buffer's variables (`b:`), `changedtick` among them."
  def vars(doc), do: GenServer.call(doc, :vars)

  @doc "Change the buffer's variables with a function from the map of them to a new one."
  def update_vars(doc, fun), do: GenServer.call(doc, {:update_vars, fun})

  @doc "The stores a view reads options through, nearest first: the window's, the buffer's, the global values."
  def options(doc, view), do: GenServer.call(doc, {:options, view})

  @doc "Make the value the buffer has of an option its own, ahead of a change to the global value."
  def keep_option(doc, name), do: GenServer.call(doc, {:keep_option, name})
  def row(doc, view), do: GenServer.call(doc, {:row, view})

  @doc "Apply edits that did not come from a pane, as one undo step."
  def edit(doc, edits), do: GenServer.call(doc, {:edit, edits}, 30_000)

  @doc "Send a message to a list document's provider. Returns effects for the workspace."
  def provide(doc, view, message), do: GenServer.call(doc, {:provide, view, message}, 30_000)

  def stop(doc), do: GenServer.stop(doc, :normal)

  @doc """
  Hand a document to a new workspace after the old one died. Its panes are
  gone with the old workspace, so every view is dropped; the text, the undo
  history and the unsaved changes stay.
  """
  def adopt(doc, owner), do: GenServer.call(doc, {:adopt, owner})

  # ── server ──────────────────────────────────────────────────────────────

  @impl true
  def init(opts) do
    state = %__MODULE__{id: opts[:id], owner: opts[:owner], name: opts[:name]}

    started =
      cond do
        path = opts[:path] ->
          init_file(state, path, opts)

        provider = opts[:provider] ->
          init_list(state, provider)

        true ->
          {:ok,
           %{
             state
             | kind: :scratch,
               buf: Buffer.from_string(opts[:text] || "", read_only: !!opts[:read_only])
           }}
      end

    # a new buffer starts from the global values of the options
    with {:ok, state} <- started do
      {:ok, %{state | buf: %{state.buf | globals: opts[:globals] || %{}}}}
    end
  end

  defp init_file(state, path, opts) do
    state = %{
      state
      | kind: :file,
        path: path,
        name: opts[:name] || Path.basename(path),
        lexer: Highlight.lexer(path)
    }

    case Files.read(path) do
      {:ok, binary, stamp} ->
        Process.send_after(self(), :check_disk, @disk_poll_ms)
        {buf, notice} = decode(binary)
        {:ok, %{state | buf: buf, disk: stamp, disk_hash: :erlang.md5(binary), notice: notice}}

      {:error, :enoent} ->
        Process.send_after(self(), :check_disk, @disk_poll_ms)
        {:ok, %{state | buf: Buffer.new(), notice: "new file"}}

      {:error, reason} ->
        {:stop, {:shutdown, {:file, reason}}}
    end
  end

  defp init_list(state, {module, args}) do
    {pstate, effects} = module.init(args)

    state =
      %{
        state
        | kind: :list,
          provider: module,
          pstate: pstate,
          buf: Buffer.new(Text.new(), read_only: true)
      }
      |> refresh_rows()
      |> run_effects(effects)

    {:ok, state}
  end

  # A file that is not UTF-8 is shown, not edited: saving it back as UTF-8
  # would change every byte the user did not touch.
  defp decode(binary) do
    if String.valid?(binary) do
      {Buffer.from_string(binary), nil}
    else
      text = :unicode.characters_to_binary(binary, :latin1)
      {Buffer.from_string(text, read_only: true), "not UTF-8: opened read-only"}
    end
  end

  @impl true
  def handle_call({:attach, view, source, token, size, opts}, _from, state) do
    case VimScenic.Runtime.Sources.register(source) do
      :ok ->
        buf = Buffer.attach(state.buf, view, Keyword.take(opts, [:from, :cursor, :options, :jumps]))
        out = %{source: source, token: token, size: size, seq: 0, last: nil}
        state = %{state | buf: buf, outputs: Map.put(state.outputs, view, out)}
        {:reply, :ok, publish(state)}

      # Another document is still the writer of this source. That is the
      # workspace's mistake to deal with; it is no reason for this document,
      # and whatever unsaved text it holds, to go down.
      {:error, _} ->
        {:reply, {:error, :slot_taken}, state}
    end
  end

  def handle_call({:detach, view}, _from, state) do
    case Map.pop(state.outputs, view) do
      {nil, _} ->
        {:reply, map_size(state.outputs), state}

      {out, outputs} ->
        Scenic.PubSub.unregister(out.source)

        state = %{
          state
          | outputs: outputs,
            buf: Buffer.detach(state.buf, view),
            decor: Map.delete(state.decor, view)
        }

        {:reply, map_size(outputs), publish(state)}
    end
  end

  def handle_call({:resize, view, size}, _from, state) do
    state = update_in(state.outputs, &update_existing(&1, view, fn out -> %{out | size: size} end))
    {:reply, :ok, publish(state)}
  end

  def handle_call({:command, view, cmd, locked}, _from, state) do
    # (a search through a long text can be stopped with Ctrl-C)
    buf = %{state.buf | interrupt: &VimScenic.Runtime.Interrupt.pending?/0}
    {buf, receipt} = Buffer.apply(buf, view, cmd)

    # the text may not be changed now: what the command did is not kept
    {buf, receipt} =
      if locked && buf.revision != state.buf.revision,
        do: {state.buf, %{receipt | error: locked, register: nil, yank: nil, message: nil}},
        else: {buf, receipt}

    state = publish(%{state | buf: buf})
    {:reply, {receipt, summary(state, view)}, state}
  end

  def handle_call({:under_cursor, view, kind}, _from, state) do
    found = if state.buf.views[view], do: Buffer.under_cursor(state.buf, view, kind)
    {:reply, found, state}
  end

  def handle_call({:glance, view}, _from, state) do
    {touched, buf} = Buffer.take_touched(state.buf)
    v = buf.views[view]

    glance = %{
      cursor: (v && v.cursor) || {0, 0},
      top: (v && v.top) || 0,
      left: (v && v.left) || 0,
      tick: Buffer.changedtick(buf),
      touched: touched
    }

    {:reply, glance, %{state | buf: buf}}
  end

  def handle_call({:renumber, id}, _from, state), do: {:reply, :ok, %{state | id: id}}

  def handle_call({:click, view, row, col}, _from, state) do
    case state.buf.views[view] do
      nil ->
        {:reply, :error, state}

      v ->
        line = line_at_row(v, row, Text.last_line(state.buf.text))
        text = Text.line!(state.buf.text, line)
        # `col` counts from the pane's edge: the line numbers come first
        col = max(col - gutter(state), 0)
        column = Frame.grapheme_col(text, col + v.left, Buffer.option(state.buf, "tabstop"))
        goto = if v.insert, do: :insert_goto, else: :goto
        {buf, _} = Buffer.apply(state.buf, view, {goto, {line, column}})
        state = publish(%{state | buf: buf})
        {:reply, :ok, state}
    end
  end

  def handle_call(:info, _from, state), do: {:reply, describe(state), state}

  def handle_call({:adopt, owner}, _from, state) do
    for {_view, out} <- state.outputs, do: Scenic.PubSub.unregister(out.source)
    buf = Enum.reduce(Map.keys(state.buf.views), state.buf, &Buffer.detach(&2, &1))
    state = %{state | owner: owner, outputs: %{}, decor: %{}, buf: buf}
    {:reply, describe(state), state}
  end

  def handle_call({:view, view}, _from, state) do
    {:reply, state.buf.views[view] && summary(state, view), state}
  end

  def handle_call({:marks, view}, _from, state) do
    text = state.buf.text
    last = Text.last_line(text)

    marks =
      for {name, {l, c}} <- Buffer.marks(state.buf, view), into: %{} do
        line = Text.line!(text, min(l, last))
        {name, %{pos: {l, VimScenic.Core.Marks.shown(c, String.length(line))}, text: line}}
      end

    {:reply, marks, state}
  end

  def handle_call({:take_jumps, view, leaving?}, _from, state) do
    {:reply, Buffer.take_jumps(state.buf, view, leaving?), state}
  end

  def handle_call({:forget_jumps, file}, _from, state),
    do: {:reply, :ok, %{state | buf: Buffer.forget_jumps(state.buf, file)}}

  def handle_call({:lists, view}, _from, state) do
    text = state.buf.text
    last = Text.last_line(text)
    line = fn {l, _} -> Text.line!(text, min(l, last)) end
    {jumps, at} = Buffer.jumplist(state.buf, view)
    {changes, change} = Buffer.changelist(state.buf, view)

    jumps =
      Enum.map(jumps, fn place ->
        Map.put(place, :text, if(place.file == nil, do: line.(place.at)))
      end)

    changes = Enum.map(changes, &%{at: &1, file: nil, text: line.(&1)})
    {:reply, %{jumps: {jumps, at}, changes: {changes, change}}, state}
  end

  def handle_call({:delete_marks, names}, _from, state) do
    {:reply, :ok, %{state | buf: Buffer.delete_marks(state.buf, names)}}
  end

  def handle_call({:lines, first, count}, _from, state) do
    {:reply, Text.slice(state.buf.text, first, count), state}
  end

  def handle_call(:contents, _from, state), do: {:reply, Buffer.contents(state.buf), state}

  def handle_call({:rename, name}, _from, state), do: {:reply, :ok, publish(%{state | name: name})}

  def handle_call({:put_option, scope, name, value}, _from, state) do
    {:reply, :ok, publish(%{state | buf: Buffer.put_option(state.buf, scope, name, value)})}
  end

  def handle_call({:option, view, name}, _from, state),
    do: {:reply, Buffer.option(state.buf, view, name), state}

  def handle_call({:listen, pid}, _from, state) do
    state =
      if pid in Map.values(state.listeners),
        do: state,
        else: %{state | listeners: Map.put(state.listeners, Process.monitor(pid), pid)}

    # the buffer keeps records only while somebody wants them
    state = %{state | buf: Buffer.listen(state.buf, true)}
    {:reply, {:ok, Buffer.changedtick(state.buf)}, state}
  end

  def handle_call({:unlisten, pid}, _from, state) do
    {gone, kept} = Enum.split_with(state.listeners, fn {_ref, listener} -> listener == pid end)
    for {ref, _} <- gone, do: Process.demonitor(ref, [:flush])
    {:reply, :ok, stop_listening_if_alone(%{state | listeners: Map.new(kept)})}
  end

  def handle_call(:vars, _from, state),
    do: {:reply, Map.put(state.vars, "changedtick", Buffer.changedtick(state.buf)), state}

  def handle_call({:update_vars, fun}, _from, state),
    do: {:reply, :ok, %{state | vars: fun.(state.vars)}}

  def handle_call({:options, view}, _from, %{buf: buf} = state) do
    window = if v = buf.views[view], do: v.options, else: %{}
    {:reply, [window, buf.options, buf.globals], state}
  end

  # Before the global value of an option changes, a buffer that has been
  # reading it keeps the value it had: a buffer's options are its own from
  # the moment it exists (`:setglobal ts=3` changes no buffer that is open).
  def handle_call({:keep_option, name}, _from, state) do
    buf = state.buf

    buf =
      if is_map_key(buf.options, name),
        do: buf,
        else: Buffer.put_option(buf, :local, name, Buffer.option(buf, name))

    {:reply, :ok, %{state | buf: buf}}
  end

  def handle_call({:set_text, text}, _from, state) do
    {new_text, _format} = Text.from_string(text)
    {:reply, :ok, publish(%{state | buf: Buffer.reset(state.buf, new_text)})}
  end

  def handle_call({:set_decor, view, decor}, _from, state) do
    case state.buf.views[view] do
      nil ->
        {:reply, :error, state}

      v ->
        buf = %{
          state.buf
          | views: Map.put(state.buf.views, view, %{v | fill: Map.get(decor, :fill, %{})})
        }

        state = %{state | buf: buf, decor: Map.put(state.decor, view, decor)}
        {:reply, :ok, publish(state)}
    end
  end

  def handle_call({:save, path, force?, how}, _from, state) do
    case save_file(state, path, force?, how) do
      {:ok, state, report} -> {:reply, {:ok, report}, publish(state)}
      {:error, message} -> {:reply, {:error, message}, state}
    end
  end

  def handle_call(:reload, _from, state) do
    case reload_file(state) do
      {:ok, state} -> {:reply, :ok, publish(state)}
      {:error, message} -> {:reply, {:error, message}, state}
    end
  end

  def handle_call({:row, view}, _from, state), do: {:reply, current_row(state, view), state}

  # Edits from a project-wide replace: no pane made them, so they go through
  # a view of their own that exists only for this call.
  def handle_call({:edit, edits}, _from, state) do
    first = edits |> Enum.map(& &1.from) |> Enum.min()
    buf = Buffer.attach(state.buf, :__edit__, cursor: first)
    {buf, receipt} = Buffer.apply(buf, :__edit__, {:apply_edits, edits})
    state = publish(%{state | buf: Buffer.detach(buf, :__edit__)})
    {:reply, if(receipt.error, do: {:error, receipt.error}, else: :ok), state}
  end

  def handle_call({:provide, _view, _message}, _from, %{provider: nil} = state) do
    {:reply, [], state}
  end

  def handle_call({:provide, view, message}, _from, state) do
    {pstate, effects} = state.provider.handle(message, current_row(state, view), state.pstate)
    {local, remote} = Enum.split_with(effects, &Provider.local_effect?/1)
    views = if view, do: [view], else: Map.keys(state.outputs)
    state = %{state | pstate: pstate} |> refresh_rows() |> run_effects(local, views) |> publish()
    {:reply, remote, state}
  end

  @impl true
  def handle_info(:check_disk, %{kind: :file} = state) do
    Process.send_after(self(), :check_disk, @disk_poll_ms)
    {:noreply, check_disk(state)}
  end

  # Lex the whole text off this process; the colours arrive as a job result.
  def handle_info(:highlight, state) do
    state = %{state | colouring: false}
    revision = state.buf.revision

    if state.lexer != nil and state.coloured != revision and
         Text.line_count(state.buf.text) <= @highlight_max_lines do
      lines = Text.lines(state.buf.text)
      lexer = state.lexer
      {:noreply, start_job(state, {:colours, revision}, fn -> Highlight.lines(lines, lexer) end)}
    else
      {:noreply, state}
    end
  end

  def handle_info({:provider, message}, %{provider: module} = state) when module != nil do
    {:noreply, provider_message(state, message)}
  end

  def handle_info({ref, result}, state) when is_reference(ref) do
    state = %{state | tasks: Map.delete(state.tasks, ref)}

    case Map.pop(state.jobs, ref) do
      {nil, _} ->
        {:noreply, state}

      {{:colours, revision}, jobs} ->
        Process.demonitor(ref, [:flush])
        {:noreply, publish(%{state | jobs: jobs, colours: result, coloured: revision})}

      {tag, jobs} ->
        Process.demonitor(ref, [:flush])
        {:noreply, provider_message(%{state | jobs: jobs}, {:job, tag, result})}
    end
  end

  # a listener that has ended is one fewer to tell
  def handle_info({:DOWN, ref, :process, _pid, _reason}, state)
      when is_map_key(state.listeners, ref) do
    {:noreply, stop_listening_if_alone(%{state | listeners: Map.delete(state.listeners, ref)})}
  end

  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    state = %{state | tasks: Map.delete(state.tasks, ref)}

    case Map.pop(state.jobs, ref) do
      {nil, _} ->
        {:noreply, state}

      {{:colours, _}, jobs} ->
        {:noreply, %{state | jobs: jobs}}

      {tag, jobs} ->
        {:noreply, provider_message(%{state | jobs: jobs}, {:job, tag, {:error, reason}})}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  # A document that is closed takes its unfinished jobs with it: a search of
  # the whole project should not run on for a results list nobody can see.
  @impl true
  def terminate(_reason, state) do
    for {_ref, pid} <- state.tasks, do: Task.Supervisor.terminate_child(VimScenic.Jobs, pid)
    :ok
  end

  defp start_job(state, tag, fun) do
    task = Task.Supervisor.async_nolink(VimScenic.Jobs, fun)

    %{
      state
      | jobs: Map.put(state.jobs, task.ref, tag),
        tasks: Map.put(state.tasks, task.ref, task.pid)
    }
  end

  # ── providers ───────────────────────────────────────────────────────────

  defp provider_message(state, message) do
    {pstate, effects} = state.provider.handle(message, nil, state.pstate)
    {local, remote} = Enum.split_with(effects, &Provider.local_effect?/1)
    if remote != [], do: send(state.owner, {:doc_event, state.id, {:effects, remote}})

    %{state | pstate: pstate}
    |> refresh_rows()
    |> run_effects(local, Map.keys(state.outputs))
    |> publish()
  end

  defp run_effects(state, effects, views \\ []) do
    Enum.reduce(effects, state, fn
      {:select, id}, state ->
        case Enum.find_index(Tuple.to_list(state.rows), &(&1.id == id)) do
          nil ->
            state

          index ->
            buf =
              Enum.reduce(views, state.buf, fn view, buf ->
                elem(Buffer.apply(buf, view, {:goto, {index, 0}}), 0)
              end)

            %{state | buf: buf}
        end

      {:job, tag, fun}, state ->
        start_job(state, tag, fun)

      {:after, ms, message}, state ->
        Process.send_after(self(), {:provider, message}, ms)
        state

      _other, state ->
        state
    end)
  end

  # Rebuild the text from the provider's rows, keeping each cursor on the row
  # it was on.
  defp refresh_rows(%{provider: nil} = state), do: state

  defp refresh_rows(state) do
    rows = state.provider.rows(state.pstate)
    new = List.to_tuple(rows)

    if new == state.rows do
      state
    else
      index = rows |> Enum.with_index() |> Map.new(fn {row, i} -> {row.id, i} end)

      cursors =
        Map.new(state.buf.views, fn {view, v} ->
          {l, c} = v.cursor
          old = if l < tuple_size(state.rows), do: elem(state.rows, l).id
          {view, {Map.get(index, old, l), c}}
        end)

      text = Text.new(if(rows == [], do: [""], else: Enum.map(rows, & &1.text)))
      %{state | rows: new, buf: Buffer.reset(state.buf, text, cursors: cursors)}
    end
  end

  defp current_row(%{provider: nil}, _view), do: nil

  defp current_row(state, view) do
    case state.buf.views[view] do
      %{cursor: {l, _}} when l < tuple_size(state.rows) -> elem(state.rows, l)
      _ -> nil
    end
  end

  # ── files ───────────────────────────────────────────────────────────────

  defp save_file(%{kind: :list}, _path, _force?, _how),
    do: {:error, "This buffer cannot be saved"}

  defp save_file(state, path, force?, how) do
    target = path || state.path
    # another file than the buffer's own
    other? = path != nil and path != state.path
    # written beside the buffer, which stays what it was
    copy? = other? and how == :write and state.path != nil
    exists? = match?({:ok, _}, Files.stamp(target || ""))

    cond do
      target == nil ->
        {:error, "E32: No file name"}

      state.buf.read_only and not force? and not copy? ->
        {:error, "Buffer is read-only (add ! to override)"}

      other? and exists? and not force? ->
        {:error, "E13: File exists (add ! to override)"}

      conflict?(state, target) and not force? ->
        {:error, "File has changed on disk since it was read (add ! to override)"}

      true ->
        data = Buffer.contents(state.buf)

        case Files.write(target, data) do
          {:ok, stamp} ->
            report = %{
              path: target,
              lines: Text.line_count(state.buf.text),
              bytes: IO.iodata_length(data),
              new: not exists?,
              named: other? and not copy?
            }

            {:ok, if(copy?, do: state, else: saved(state, target, stamp, data)), report}

          {:error, reason} ->
            {:error, "Can't write #{target}: #{Files.explain(reason)}"}
        end
    end
  end

  # The buffer is now what `target` holds on disk.
  defp saved(state, target, stamp, data) do
    state = %{
      state
      | buf: Buffer.mark_saved(state.buf),
        disk: stamp,
        disk_hash: :erlang.md5(data),
        conflict: false,
        notice: nil
    }

    if state.path == target,
      do: state,
      else: %{state | kind: :file, path: target, lexer: Highlight.lexer(target), coloured: nil}
  end

  # The file on disk is not the one this buffer was read from or last wrote.
  defp conflict?(state, target) do
    case Files.stamp(target) do
      {:ok, stamp} ->
        target == state.path and state.disk != nil and stamp != state.disk and
          not same_bytes?(state)

      {:error, _} ->
        false
    end
  end

  # A file's time changes without its content changing: it is touched, its
  # mode is changed, a tool rewrites it as it was. That is not a change on
  # disk, so when the time or size differ, the bytes decide.
  defp same_bytes?(%{path: path, disk_hash: hash}) when hash != nil do
    case File.read(path) do
      {:ok, binary} -> :erlang.md5(binary) == hash
      {:error, _} -> false
    end
  end

  defp same_bytes?(_state), do: false

  defp reload_file(%{path: nil}), do: {:error, "No file name"}

  defp reload_file(state) do
    case Files.read(state.path) do
      {:ok, binary, stamp} ->
        {fresh, notice} = decode(binary)

        buf =
          Buffer.reset(%{state.buf | read_only: fresh.read_only}, fresh.text,
            eol: fresh.eol,
            final_newline: fresh.final_newline,
            blank: fresh.blank
          )

        {:ok,
         %{
           state
           | buf: buf,
             disk: stamp,
             disk_hash: :erlang.md5(binary),
             conflict: false,
             notice: notice
         }}

      {:error, reason} ->
        {:error, "Can't read #{state.path}: #{Files.explain(reason)}"}
    end
  end

  # A clean buffer follows its file. A buffer with unsaved changes keeps
  # them, and the next save has to be forced.
  defp check_disk(%{path: path, disk: disk} = state) do
    case Files.stamp(path) do
      {:ok, ^disk} ->
        state

      {:ok, _changed} when disk == nil ->
        state

      {:ok, changed} ->
        cond do
          same_bytes?(state) ->
            %{state | disk: changed}

          state.conflict ->
            state

          Buffer.dirty?(state.buf) ->
            send(state.owner, {:doc_event, state.id, :changed_on_disk})
            %{state | conflict: true}

          true ->
            case reload_file(state) do
              {:ok, state} ->
                send(state.owner, {:doc_event, state.id, :reloaded})
                publish(state)

              {:error, _} ->
                state
            end
        end

      {:error, _} ->
        state
    end
  end

  # ── frames ──────────────────────────────────────────────────────────────

  defp publish(state) do
    state = state |> tell_listeners() |> fit_views() |> recolour()

    outputs =
      Map.new(state.outputs, fn {view, out} ->
        frame = frame(state, view)

        if frame == out.last do
          {view, out}
        else
          seq = out.seq + 1
          Scenic.PubSub.publish(out.source, Map.merge(frame, %{token: out.token, seq: seq}))
          {view, %{out | seq: seq, last: frame}}
        end
      end)

    %{state | outputs: outputs}
  end

  # Hand the changes made since the last time to whoever is listening.
  defp tell_listeners(%{listeners: listeners} = state) when map_size(listeners) == 0, do: state

  defp tell_listeners(state) do
    case Buffer.take_changes(state.buf) do
      {[], _} ->
        state

      {changes, buf} ->
        for {_ref, pid} <- state.listeners, do: send(pid, {:buffer_changes, state.id, changes})
        %{state | buf: buf}
    end
  end

  defp stop_listening_if_alone(%{listeners: listeners} = state) when map_size(listeners) == 0,
    do: %{state | buf: Buffer.listen(state.buf, false)}

  defp stop_listening_if_alone(state), do: state

  # When the text has changed since it was last lexed, lex it again shortly.
  defp recolour(%{lexer: nil} = state), do: state
  defp recolour(%{colouring: true} = state), do: state

  defp recolour(state) do
    if state.coloured != state.buf.revision and map_size(state.outputs) > 0 do
      Process.send_after(self(), :highlight, @highlight_delay_ms)
      %{state | colouring: true}
    else
      state
    end
  end

  # A pane's size is in cells, status line included. The text area is what is
  # left after the status line and the line-number gutter.
  defp fit_views(state) do
    gutter = gutter(state)

    buf =
      Enum.reduce(state.outputs, state.buf, fn {view, %{size: {w, h}}}, buf ->
        rows = max(h - 1, 1)
        cols = max(w - gutter, 1)

        case buf.views[view] do
          %{rows: ^rows, cols: ^cols} -> buf
          _ -> Buffer.resize(buf, view, rows, cols)
        end
      end)

    %{state | buf: buf}
  end

  defp gutter(%{kind: :list}), do: 0
  defp gutter(state), do: Frame.gutter_width(Text.line_count(state.buf.text))

  defp frame(state, view) do
    decor = Map.get(state.decor, view, %{})
    backgrounds = Map.get(decor, :line_bg, %{})
    rows = state.rows

    colours = state.colours
    lexer = state.lexer

    decorate = fn line, text ->
      case state.kind do
        :list when line < tuple_size(rows) ->
          row = elem(rows, line)
          {Map.get(row, :spans, []), Map.get(row, :bg)}

        _ when lexer == nil or text == "" ->
          {[], Map.get(backgrounds, line)}

        _ ->
          spans =
            case colours do
              %{^text => spans} -> spans
              _ when byte_size(text) < 1_000 -> Highlight.line(text, lexer)
              _ -> []
            end

          {spans, Map.get(backgrounds, line)}
      end
    end

    state.buf
    |> Frame.build(view, decorate: decorate, gutter: state.kind != :list)
    |> Map.merge(%{
      doc: state.id,
      kind: state.kind,
      name: title(state),
      path: state.path,
      notice: state.notice,
      label: Map.get(decor, :label)
    })
  end

  defp title(%{provider: nil, name: name}), do: name
  defp title(%{provider: module, pstate: pstate}), do: module.title(pstate)

  defp line_at_row(%{fill: fill, top: top}, row, last) when map_size(fill) == 0,
    do: min(top + row, last)

  defp line_at_row(v, row, last) do
    Enum.find(v.top..last//1, last, fn line -> Buffer.rows_between(v, v.top, line) >= row end)
  end

  defp summary(state, view) do
    v = state.buf.views[view]

    %{
      cursor: v.cursor,
      top: v.top,
      rows: v.rows,
      top_row: Buffer.display_row(v, v.top) - v.lead,
      visual: v.visual && v.visual.type,
      selection: v.visual && selection(v),
      marks: Buffer.marks(state.buf, view),
      insert: v.insert,
      dirty: Buffer.dirty?(state.buf),
      revision: state.buf.revision,
      lines: Text.line_count(state.buf.text)
    }
  end

  defp selection(%{visual: %{type: type, anchor: anchor}, cursor: cursor}) do
    {from, to} = if anchor <= cursor, do: {anchor, cursor}, else: {cursor, anchor}
    %{type: type, from: from, to: to}
  end

  defp describe(state) do
    %{
      id: state.id,
      kind: state.kind,
      name: title(state),
      path: state.path,
      dirty: state.kind != :list and Buffer.dirty?(state.buf),
      read_only: state.buf.read_only,
      lines: Text.line_count(state.buf.text),
      revision: state.buf.revision,
      changedtick: Buffer.changedtick(state.buf),
      views: Map.keys(state.outputs),
      notice: state.notice,
      conflict: state.conflict,
      keymap: state.provider && state.provider.keymap()
    }
  end

  defp update_existing(map, key, fun) do
    case map do
      %{^key => value} -> Map.put(map, key, fun.(value))
      _ -> map
    end
  end
end
