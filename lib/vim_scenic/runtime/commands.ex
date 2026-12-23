defmodule VimScenic.Runtime.Commands do
  @moduledoc """
  The command registry and the built-in commands.

  Everything the editor can do beyond the editing grammar is a named command:
  a name, a line of documentation and a function. Keys reach commands through
  the keymap, `:` reaches them through their Ex names, and the command bar
  lists them by name. A command that cannot run without being told something
  says what in `arg:`, and the command bar and the menus then ask for it. A command added from `init.exs` sits in the same
  registry.

  An Ex name (`ex:`) is either the full name of one of Vim's commands, which
  then answers to every abbreviation Vim gives it (`"write"` is `:w`, `:wr`
  … `:write`), or a name of the editor's own, which begins with a capital
  letter as Vim requires of every command that is not built in (`"Tree"`).

  A built-in command is `fn session, args -> session | {:error, message}`.
  `args` carries what the caller supplied: `:arg` (the rest of the `:` line),
  `:bang`, `:range`, `:ex` (the name it was called by), `:count` and `:args`
  (from a key binding). A command that sets `raw: true` is given its
  argument with the white space at its end.
  """

  alias VimScenic.Core.Ex.Table
  alias VimScenic.Core.{Layout, Marks, Vim}
  alias VimScenic.Runtime.{Document, Events, Options, Session}

  @doc "Put every built-in command into a session."
  def install(%Session{} = s) do
    modules = [
      __MODULE__,
      VimScenic.Runtime.Tree,
      VimScenic.Runtime.Search,
      VimScenic.Runtime.Diff,
      VimScenic.Runtime.Picker,
      VimScenic.Runtime.Eval,
      VimScenic.Runtime.Editing,
      VimScenic.Runtime.MenuBar
    ]

    modules |> Enum.flat_map(& &1.commands()) |> Enum.reduce(s, &register(&2, &1))
  end

  @doc "Add or replace a command. Its Ex names must be ones `ex_name/1` accepts."
  def register(%Session{} = s, %{name: name} = command) do
    command = Map.merge(%{doc: "", ex: [], user: false}, command)

    for ex <- command.ex, {:error, why} <- [ex_name(ex)] do
      raise ArgumentError, "command #{name}: #{why}"
    end

    ex = Enum.reduce(command.ex, s.ex, &Map.put(&2, &1, name))
    %{s | commands: Map.put(s.commands, name, command), ex: ex}
  end

  @doc """
  Whether a command may be given this Ex name: the full name of one of
  Vim's commands, or a name of its own that begins with a capital letter and
  goes on with letters and digits.
  """
  @spec ex_name(String.t()) :: :ok | {:error, String.t()}
  def ex_name(name) do
    cond do
      Table.command?(name) ->
        :ok

      name =~ ~r/^[A-Z][A-Za-z0-9]*$/ ->
        :ok

      match?({:ok, _}, Table.full(name)) ->
        {:ok, full} = Table.full(name)
        {:error, ":#{name} is short for Vim's :#{full}; give the full name, or a name of your own"}

      true ->
        {:error, "E183: User defined commands must start with an uppercase letter: #{name}"}
    end
  end

  @doc "An Ex name as the editor shows it: `:w[rite]`, `:Tree`."
  def ex_shown(name), do: ":" <> Table.written(name)

  @doc """
  An Ex name as a menu shows it beside an item: the short form people type
  (`:w`, `:sp`), or the whole name where cutting it short saves a letter or
  two and costs the meaning (`:enew`, not `:ene`).
  """
  def ex_short(name) do
    short = if Table.command?(name), do: Table.short(name), else: name
    saved = String.length(name) - String.length(short)
    ":" <> if(saved > 2 or String.length(short) < 3, do: short, else: name)
  end

  @doc "A prompt other than `:` was accepted."
  def prompt(s, {:eval}, text), do: {:ok, VimScenic.Runtime.Eval.eval(s, text)}

  def prompt(s, {:command, name}, text),
    do: VimScenic.Runtime.Workspace.command(s, name, %{arg: text})

  def prompt(s, _tag, _text), do: {:ok, s}

  @doc "Carry out effects a provider asked the workspace for."
  def effects(%Session{} = s, effects), do: Enum.reduce(effects, s, &effect(&2, &1))

  defp effect(s, {:message, text}), do: Session.info(s, text)
  defp effect(s, {:error, text}), do: Session.error(s, text)

  defp effect(s, {:open, path, opts}) do
    pane = Session.target_pane(s) || Session.focus(s)

    case Session.open(s, path, pane: pane, cursor: opts[:cursor]) do
      {:ok, s} -> if opts[:stay], do: s, else: Session.focus_pane(s, pane)
      {:error, message} -> Session.error(s, "#{path}: #{message}")
    end
  end

  defp effect(s, {:command, name, args}) do
    {_, s} = VimScenic.Runtime.Workspace.command(s, name, args)
    s
  end

  defp effect(s, {:diff, entry}), do: VimScenic.Runtime.Diff.open_entry(s, entry)
  defp effect(s, _other), do: s

  # ── the built-in commands ───────────────────────────────────────────────

  def commands do
    [
      %{
        name: "buffer.save",
        doc: "Write the buffer to its file; with a name, write a copy there",
        ex: ~w(write),
        run: &save(&1, &2, :write)
      },
      %{
        name: "buffer.save_as",
        doc: "Write the buffer to the file named, which it is from then on",
        ex: ~w(saveas),
        arg: "file",
        run: &save(&1, &2, :saveas)
      },
      %{
        name: "buffer.save_all",
        doc: "Write every changed buffer",
        ex: ~w(wall),
        run: &save_all/2
      },
      %{
        name: "buffer.save_quit",
        doc: "Write the buffer and close the pane",
        ex: ~w(wq xit exit),
        run: &save_quit/2
      },
      %{
        name: "buffer.edit",
        doc: "Open a file in this pane; with ! and no name, reload from disk",
        ex: ~w(edit),
        arg: "file",
        run: &edit/2
      },
      %{
        name: "buffer.new",
        doc: "A new empty buffer in this pane",
        ex: ~w(enew),
        run: &new_buffer/2
      },
      %{
        name: "buffer.list",
        doc: "List the open buffers",
        ex: ~w(ls buffers files),
        run: &list/2
      },
      %{
        name: "buffer.switch",
        doc: "Show a buffer by number or name",
        ex: ~w(buffer),
        arg: "number or name",
        run: &switch/2
      },
      %{name: "buffer.next", doc: "Show the next buffer", ex: ~w(bnext), run: &cycle(&1, &2, 1)},
      %{
        name: "buffer.previous",
        doc: "Show the previous buffer",
        ex: ~w(bprevious bNext),
        run: &cycle(&1, &2, -1)
      },
      %{
        name: "buffer.delete",
        doc: "Close this buffer, or the one given by number or name",
        ex: ~w(bdelete),
        run: &delete/2
      },
      %{
        name: "buffer.info",
        doc: "Show the file name and cursor position",
        ex: ~w(file),
        run: &file_info/2
      },
      %{
        name: "buffer.substitute",
        doc: "Replace a pattern in the buffer: s/pattern/replacement/flags",
        ex: ~w(substitute),
        arg: "/pattern/replacement/flags",
        raw: true,
        run: &substitute/2
      },
      %{
        name: "pane.split_horizontal",
        doc: "Split the pane, one above the other",
        ex: ~w(split),
        run: &split(&1, &2, :column)
      },
      %{
        name: "pane.new_horizontal",
        doc: "A new empty buffer, or the file named, in a pane above this one",
        ex: ~w(new),
        run: &split_new(&1, &2, :column)
      },
      %{
        name: "pane.split_vertical",
        doc: "Split the pane, side by side",
        ex: ~w(vsplit),
        run: &split(&1, &2, :row)
      },
      %{
        name: "pane.new_vertical",
        doc: "A new empty buffer, or the file named, in a pane beside this one",
        ex: ~w(vnew),
        run: &split_new(&1, &2, :row)
      },
      %{
        name: "pane.close",
        doc: "Close the pane; its buffer stays open",
        ex: ~w(close),
        run: &close/2
      },
      %{
        name: "pane.quit",
        doc: "Close the pane, or quit when it is the last",
        ex: ~w(quit),
        run: &quit/2
      },
      %{name: "pane.only", doc: "Close every other pane", ex: ~w(only), run: &only/2},
      %{name: "pane.focus_left", doc: "Focus the pane to the left", run: &focus(&1, &2, :left)},
      %{name: "pane.focus_right", doc: "Focus the pane to the right", run: &focus(&1, &2, :right)},
      %{name: "pane.focus_up", doc: "Focus the pane above", run: &focus(&1, &2, :up)},
      %{name: "pane.focus_down", doc: "Focus the pane below", run: &focus(&1, &2, :down)},
      %{name: "pane.focus_next", doc: "Focus the next pane", run: &focus_cycle(&1, &2, 1)},
      %{name: "pane.focus_previous", doc: "Focus the previous pane", run: &focus_cycle(&1, &2, -1)},
      %{
        name: "pane.focus_last",
        doc: "Focus the pane that had focus before this one",
        run: &focus_last/2
      },
      %{
        name: "editor.quit",
        doc: "Quit; refuses while a buffer has unsaved changes",
        ex: ~w(qall quitall),
        run: &quit_all/2
      },
      %{
        name: "editor.save_quit",
        doc: "Write every changed buffer and quit",
        ex: ~w(wqall xall),
        run: &save_quit_all/2
      },
      %{
        name: "search.clear_highlight",
        doc: "Stop highlighting the last search",
        ex: ~w(nohlsearch),
        run: &clear_highlight/2
      },
      %{
        name: "edit.paste_clipboard",
        doc: "Insert the system clipboard at the cursor",
        run: &paste_clipboard/2
      },
      %{
        name: "registers.show",
        doc: "Show what the registers hold",
        ex: ~w(registers display),
        run: &registers/2
      },
      %{
        name: "registers.execute",
        doc:
          "Run a register's lines as Ex commands, after going to the line given; @@ the one run last, @: the last command line",
        ex: ~w(@),
        arg: "register",
        run: &execute_register/2
      },
      %{
        name: "jumps.show",
        doc: "Show the jump list of this window: the places CTRL-O and CTRL-I go to",
        ex: ~w(jumps),
        run: &jumps/2
      },
      %{
        name: "jumps.clear",
        doc: "Empty the jump list of this window",
        ex: ~w(clearjumps),
        run: &clear_jumps/2
      },
      %{
        name: "changes.show",
        doc: "Show the change list of this buffer: the places g; and g, go to",
        ex: ~w(changes),
        run: &changes/2
      },
      %{
        name: "marks.show",
        doc: "Show the marks that are set, or those named",
        ex: ~w(marks),
        run: &marks/2
      },
      %{
        name: "marks.set",
        doc: "Set a mark on a line: the last line of the range, or the cursor's",
        ex: ~w(mark k),
        arg: "mark",
        run: &mark/2
      },
      %{
        name: "marks.delete",
        doc: "Delete the marks named (a-d for a to d); with ! the marks a to z",
        ex: ~w(delmarks),
        arg: "marks",
        run: &delmarks/2
      },
      %{
        name: "settings.set",
        doc:
          "Set an option here and for buffers and windows opened later; alone, list those not at their defaults",
        ex: ~w(set),
        arg: "option",
        run: &set(&1, &2, :both)
      },
      %{
        name: "settings.set_local",
        doc: "Set an option for this buffer or window only",
        ex: ~w(setlocal),
        arg: "option",
        run: &set(&1, &2, :local)
      },
      %{
        name: "settings.set_global",
        doc: "Set the value of an option that buffers and windows opened later start from",
        ex: ~w(setglobal),
        arg: "option",
        run: &set(&1, &2, :global)
      },
      %{
        name: "help.open",
        doc: "Show the help for a command, a key or an option; with no subject, list them all",
        ex: ~w(help),
        run: &help/2
      },
      %{
        name: "help.commands",
        doc: "List every command, its Ex names and its keys",
        ex: ~w(Commands),
        run: &help(&1, %{&2 | arg: "commands"})
      },
      %{name: "editor.cd", doc: "Show or change the project directory", ex: ~w(cd pwd), run: &cd/2}
    ]
  end

  # ── files ───────────────────────────────────────────────────────────────

  defp save(_s, %{arg: ""}, :saveas), do: {:error, "E471: Argument required"}

  defp save(s, args, how) do
    {id, doc} = Session.doc_of(s)
    path = if args.arg != "", do: Session.expand(s, VimScenic.Core.Ex.file_name(args.arg))

    case write(s, id, path, args.bang, how) do
      {{:ok, report}, s} ->
        s = Session.refresh_doc(s, id)
        name = Session.display_name(s, report.path)
        if report.named, do: Document.rename(doc.pid, name)
        new = if report.new, do: " [New]", else: ""

        s
        |> VimScenic.Runtime.Diff.changed(id)
        |> Session.info("\"#{name}\"#{new} #{report.lines}L, #{report.bytes}B written")
        |> Events.emit("BufWritePost", buf: id, file: name, match: report.path)

      # a handler of BufWriteCmd wrote it, or was to
      {:handled, s} ->
        s

      {{:error, message}, s} ->
        {:error, message, s}
    end
  end

  # Write a buffer to its file, or to `path`, with the events of writing.
  # `BufWritePre` comes first: its handlers may change the text that is
  # written, and an error in one calls the write off. When anything listens
  # to `BufWriteCmd` it is announced in place of the write, which is then
  # the handler's to do. `BufWritePost` is the caller's to announce, once
  # the buffer has its new name.
  defp write(s, id, path, force?, how) do
    doc = s.docs[id]
    target = path || doc.path

    if target == nil or not Events.any?(s, ~w(BufWritePre BufWriteCmd)) do
      {Document.save(doc.pid, path, force?, how), s}
    else
      about = [buf: id, file: Session.display_name(s, target), match: target]

      case Events.attempt(s, "BufWritePre", about) do
        {:error, s} ->
          {{:error, (s.message && s.message.text) || "The write was called off"}, s}

        {:ok, s} ->
          cond do
            not is_map_key(s.docs, id) ->
              {{:error, "E203: Autocommands deleted or unloaded buffer to be written"}, s}

            Events.any?(s, "BufWriteCmd") ->
              {:handled, Events.emit(s, "BufWriteCmd", about)}

            true ->
              {Document.save(doc.pid, path, force?, how), s}
          end
      end
    end
  end

  defp save_all(s, _args) do
    {results, s} =
      for %{dirty: true, id: id, kind: kind, name: name} <- Session.documents(s),
          kind != :list,
          reduce: {[], s} do
        {results, s} ->
          path = s.docs[id] && s.docs[id].path

          if path do
            case write(s, id, nil, false, :write) do
              {{:ok, _} = ok, s} ->
                {[{name, ok} | results],
                 Events.emit(s, "BufWritePost", buf: id, file: name, match: path)}

              {:handled, s} ->
                {[{name, {:ok, :handled}} | results], s}

              {error, s} ->
                {[{name, error} | results], s}
            end
          else
            {[{name, nil} | results], s}
          end
      end

    results = Enum.reverse(results)
    failed = for {name, result} <- results, not match?({:ok, _}, result), do: name
    s = Enum.reduce(Map.keys(s.docs), s, &VimScenic.Runtime.Diff.changed(&2, &1))

    case failed do
      [] when length(results) == 1 -> Session.info(s, "1 buffer written")
      [] -> Session.info(s, "#{length(results)} buffers written")
      names -> {:error, "Could not write: #{Enum.join(names, ", ")}", s}
    end
  end

  defp save_quit(s, args) do
    {_, doc} = Session.doc_of(s)
    info = Document.info(doc.pid)

    if info.dirty or args.arg != "" do
      with %Session{} = s <- save(s, args, :write), do: quit(s, %{args | bang: false})
    else
      quit(s, args)
    end
  end

  defp edit(s, %{arg: "", bang: true}) do
    s = Events.allow!(s, :text)
    {id, doc} = Session.doc_of(s)

    case Document.reload(doc.pid) do
      :ok ->
        s |> VimScenic.Runtime.Diff.changed(id) |> reread(id) |> Session.info("Reloaded from disk")

      {:error, message} ->
        {:error, message}
    end
  end

  defp edit(_s, %{arg: ""}), do: {:error, "No file name"}

  defp edit(s, %{arg: typed} = args) do
    s = to_file_pane(s)
    path = VimScenic.Core.Ex.file_name(typed)

    case Session.open(s, path) do
      {:ok, s} -> if Map.get(args, :bang, false), do: discard_changes(s), else: announce(s)
      {:error, message} -> {:error, "#{path}: #{message}"}
    end
  end

  # What Vim announces when the buffer in the window is read again from its
  # file: it is unloaded, read, and entered anew.
  defp reread(s, id) do
    s
    |> Events.emit("BufUnload", buf: id)
    |> Events.reread(id)
    |> Events.emit("BufEnter", buf: id)
    |> Events.emit("BufWinEnter", buf: id)
  end

  # `:e! name` shows the file as it is on disk, whatever was changed in its
  # buffer since.
  defp discard_changes(s) do
    {id, doc} = Session.doc_of(s)

    if Document.info(doc.pid).dirty do
      case Document.reload(doc.pid) do
        :ok -> s |> VimScenic.Runtime.Diff.changed(id) |> Events.reread(id) |> announce()
        # the buffer is shown by now, with its changes: that much did happen
        {:error, message} -> {:error, message, s}
      end
    else
      announce(s)
    end
  end

  # A file asked for from the tree or a results list opens in the pane files
  # go to, not over the list.
  defp to_file_pane(s) do
    s = Session.leave_mode(s)
    {_, doc} = Session.doc_of(s)

    case doc.kind == :list && Session.target_pane(s) do
      pane when is_integer(pane) -> Session.focus_pane(s, pane)
      _ -> s
    end
  end

  # What Vim says when a file is opened: its name and size, or why it is unusual.
  defp announce(s) do
    {_, doc} = Session.doc_of(s)
    info = Document.info(doc.pid)
    note = if info.notice, do: " [#{info.notice}]", else: ""
    Session.info(s, "\"#{info.name}\" #{info.lines}L#{note}")
  end

  defp new_buffer(s, _args) do
    s = to_file_pane(s)
    {:ok, s, doc} = Session.scratch(s, "", "[No Name]")
    Session.show(s, Session.focus(s), doc)
  end

  defp list(s, _args) do
    shown = for {_, %{doc: doc}} <- s.panes, into: MapSet.new(), do: doc
    {current, _} = Session.doc_of(s)

    # the buffers you edit; the tree, the lists and the help page have
    # numbers too and are not listed
    lines =
      for doc <- Session.documents(s), doc.listed do
        flags =
          Enum.join([
            if(doc.id == current, do: "%", else: " "),
            if(doc.id in shown, do: "a", else: "h"),
            if(doc.read_only, do: "=", else: " "),
            if(doc.dirty, do: "+", else: " ")
          ])

        "#{String.pad_leading(to_string(doc.id), 3)} #{flags} \"#{doc.name}\" #{lines(doc.lines)}"
      end

    Session.info(s, Enum.join(lines, "\n"))
  end

  defp switch(_s, %{arg: ""}), do: {:error, "Which buffer? Give its number or part of its name"}

  defp switch(s, %{arg: arg}) do
    with {:ok, id} <- buffer_named(s, arg) do
      s = to_file_pane(s)
      Session.show(s, Session.focus(s), id)
    end
  end

  # The buffer a number or a name stands for: the number it is listed under,
  # its whole name, or a part of its name that no other buffer's name has.
  defp buffer_named(s, arg) do
    docs = Enum.filter(Session.documents(s), &(&1.kind != :list))

    found =
      case Integer.parse(arg) do
        {n, ""} ->
          Enum.filter(docs, &(&1.id == n))

        _ ->
          case Enum.filter(docs, &(&1.name == arg)) do
            [] -> Enum.filter(docs, &String.contains?(&1.name, arg))
            exact -> exact
          end
      end

    case found do
      [doc] ->
        {:ok, doc.id}

      [] ->
        {:error, "No buffer matches #{arg}"}

      many ->
        {:error, "More than one buffer matches #{arg}: #{Enum.map_join(many, ", ", & &1.name)}"}
    end
  end

  defp cycle(s, _args, step) do
    ids = for doc <- Session.documents(s), doc.listed, do: doc.id

    case ids do
      [] ->
        s

      _ ->
        s = to_file_pane(s)
        {current, _} = Session.doc_of(s)
        index = Enum.find_index(ids, &(&1 == current)) || 0
        Session.show(s, Session.focus(s), Enum.at(ids, Integer.mod(index + step, length(ids))))
    end
  end

  # `:bd` closes the buffer in this pane; `:bd 3` and `:bd name` the one named.
  defp delete(s, %{arg: ""} = args), do: delete_buffer(s, elem(Session.doc_of(s), 0), args)

  defp delete(s, args) do
    with {:ok, id} <- buffer_named(s, args.arg), do: delete_buffer(s, id, args)
  end

  defp delete_buffer(s, id, args) do
    info = Document.info(s.docs[id].pid)

    if info.dirty and not args.bang do
      {:error, "No write since last change for \"#{info.name}\" (add ! to override)"}
    else
      s = Events.allow!(s, :delete)
      s = if id == elem(Session.doc_of(s), 0), do: Session.leave_mode(s), else: s
      others = for d <- Session.documents(s), d.listed, d.id != id, do: d.id

      {s, replacement} =
        case others do
          [other | _] ->
            {s, other}

          [] ->
            {:ok, s, fresh} = Session.scratch(s, "", "[No Name]")
            {s, fresh}
        end

      panes = for {pane, %{doc: ^id}} <- s.panes, do: pane

      # the dock closes with its list; any other pane shows another buffer
      s =
        Enum.reduce(panes, s, fn pane, s ->
          with true <- Layout.dock?(s.layout, pane),
               {:ok, s} <- Session.close_pane(s, pane) do
            s
          else
            # (the buffer is not hidden when its last window lets go of it:
            # it is unloaded)
            _ -> Session.show(s, pane, replacement, leaving: :delete)
          end
        end)

      Session.drop_doc(s, id)
    end
  end

  defp lines(1), do: "1 line"
  defp lines(n), do: "#{n} lines"

  defp file_info(s, _args) do
    {_, doc} = Session.doc_of(s)
    info = Document.info(doc.pid)
    view = Document.view(doc.pid, Session.focus(s))
    {line, _} = view.cursor
    percent = if info.lines <= 1, do: 100, else: div((line + 1) * 100, info.lines)
    modified = if info.dirty, do: " [Modified]", else: ""
    Session.info(s, "\"#{info.name}\"#{modified} #{lines(info.lines)} --#{percent}%--")
  end

  defp substitute(s, args) do
    with {:ok, {pattern, replacement, flags}} <- VimScenic.Core.Ex.substitute(args.arg) do
      case Session.buf(s, {:substitute, args.range, pattern, replacement, flags}) do
        {:ok, s} -> s
        {:error, s} -> {:error, (s.message && s.message.text) || "Substitute failed", s}
      end
    end
  end

  # ── panes ───────────────────────────────────────────────────────────────

  # A split asked for from the tree, or one that names a file while a list
  # has focus, splits the file pane you came from: the dock holds one pane,
  # and the file should not replace what that pane shows.
  defp split(s, args, direction) do
    {_, doc} = Session.doc_of(s)

    pane =
      if doc.kind == :list and args.arg != "",
        do: Session.target_pane(s) || Session.focus(s),
        else: pane_to_split(s)

    with {:ok, split} <- Session.split(s, direction, pane: pane) do
      if args.arg == "" do
        split
      else
        # The pane was made for the file. If the file cannot be opened the
        # pane goes again, so that a failed `:vs name` changes nothing.
        case edit(split, args) do
          {:error, message} -> {:error, message, unsplit(split)}
          {:error, message, failed} -> {:error, message, unsplit(failed)}
          opened -> opened
        end
      end
    end
  end

  # `:new` and `:vnew`: a pane with an empty buffer in it, or with the file named.
  defp split_new(s, %{arg: ""}, direction) do
    with {:ok, s} <- Session.split(s, direction, pane: pane_to_split(s)) do
      {:ok, s, doc} = Session.scratch(s, "", "[No Name]")
      Session.show(s, Session.focus(s), doc)
    end
  end

  defp split_new(s, args, direction), do: split(s, args, direction)

  defp unsplit(s) do
    case Session.close_pane(s, Session.focus(s)) do
      {:ok, s} -> s
      {:error, _} -> s
    end
  end

  # The focused pane, or from the dock the file pane you came from.
  defp pane_to_split(s) do
    focus = Session.focus(s)
    if Layout.dock?(s.layout, focus), do: Session.target_pane(s) || focus, else: focus
  end

  defp close(s, _args) do
    case Session.close_pane(s, Session.focus(s)) do
      {:ok, s} -> s
      {:error, :last} -> {:error, "Cannot close the last pane"}
      {:error, _} -> s
    end
  end

  defp quit(s, args) do
    case Session.close_pane(s, Session.focus(s)) do
      {:ok, s} -> s
      {:error, :last} -> quit_all(s, args)
      {:error, _} -> s
    end
  end

  defp only(s, _args), do: Session.only(Session.leave_mode(s), main_pane(s))

  defp main_pane(s) do
    pane = Session.focus(s)
    if Layout.dock?(s.layout, pane), do: Session.target_pane(s) || pane, else: pane
  end

  defp focus(s, _args, direction) do
    case Layout.neighbor(Session.rects(s), Session.focus(s), direction) do
      nil -> s
      pane -> Session.focus_pane(s, pane)
    end
  end

  defp focus_cycle(s, _args, step) do
    Session.focus_pane(s, Layout.cycle(s.layout, Session.focus(s), step))
  end

  defp focus_last(s, _args) do
    case s.layout.history do
      [_, previous | _] -> Session.focus_pane(s, previous)
      _ -> s
    end
  end

  # ── quitting ────────────────────────────────────────────────────────────

  defp quit_all(s, args) do
    case Session.dirty_documents(s) do
      [first | _] when not args.bang ->
        {:error, "No write since last change for \"#{first.name}\" (add ! to override)"}

      _ ->
        %{Session.leave_mode(s) | quit: true}
    end
  end

  defp save_quit_all(s, args) do
    with %Session{} = s <- save_all(s, args), do: quit_all(s, args)
  end

  # ── everything else ─────────────────────────────────────────────────────

  defp clear_highlight(s, _args) do
    Enum.reduce(Map.keys(s.panes), s, fn pane, s ->
      elem(Session.buf(s, {:set_pattern, nil}, pane: pane), 1)
    end)
  end

  defp paste_clipboard(s, _args) do
    case Session.get_register(s, "+") do
      nil ->
        {:error, "The clipboard is empty"}

      %{text: text, linewise: linewise} ->
        text = if linewise, do: text <> "\n", else: text
        elem(Session.buf(s, {:insert_text, text}), 1)
    end
  end

  # `:registers`, as Vim prints it: the type, the name, and the text with
  # its line breaks and tabs shown (`^J`, `^I`), cut to the width of the
  # window. With an argument, only the registers it names.
  defp registers(s, args) do
    wanted = args.arg |> String.replace(~r/[\s"]/, "") |> String.graphemes()
    {cols, _rows} = s.size

    lines =
      for {name, %{text: text, linewise: linewise}} <- Session.registers(s),
          wanted == [] or name in wanted or String.upcase(name) in wanted do
        shown = shown(if(linewise, do: text <> "\n", else: text))
        String.slice("  #{if linewise, do: "l", else: "c"}  \"#{name}   #{shown}", 0, cols - 1)
      end

    Session.info(s, Enum.join(["Type Name Content" | lines], "\n"))
  end

  # `:[addr]@{register}`: the cursor goes to the line given, and each line
  # of the register is then a command line. With no register it is the one
  # run last (`:@@` says so outright).
  defp execute_register(s, args) do
    register =
      case String.trim(args.arg) do
        "" -> "@"
        name -> String.first(name)
      end

    view = Document.view(elem(Session.doc_of(s), 1).pid, Session.focus(s))
    {_, col} = view.cursor

    case range_line(view, Map.get(args, :range)) do
      {:error, message} ->
        {:error, message}

      line ->
        s =
          if line,
            do: elem(Session.buf(s, {:goto, {min(max(line, 0), view.lines - 1), col}}), 1),
            else: s

        elem(VimScenic.Runtime.Macros.execute(s, register, 1, ex: true), 1)
    end
  end

  # The line the last address of a range names: nil with no range, and an
  # error for a mark that is not set.
  defp range_line(_view, nil), do: nil

  defp range_line(view, {_, address}) do
    {cursor_line, _} = view.cursor

    case address do
      {:abs, n} -> n
      {:cur, off} -> cursor_line + off
      {:last, off} -> view.lines - 1 + off
      {:mark, mark, off} -> mark_line(view, mark, off)
    end
  end

  # `:jumps` and `:changes`, as Vim prints them: how far each place is from
  # the one the window is at (which has a `>`), its line and column, and
  # the text of its line, or the name of the file for a place in another
  # buffer. A `>` on a line of its own says the window is past the newest
  # place.
  defp jumps(s, _args) do
    # (the places that say the same as a later one go for good, as in Vim)
    s = elem(Session.buf(s, :tidy_jumps), 1)
    {places, at} = Session.lists(s).jumps
    Session.info(s, listed(" jump line  col file/text", places, at, 2, s))
  end

  defp changes(s, _args) do
    {places, at} = Session.lists(s).changes
    Session.info(s, listed("change line  col text", places, at, 3, s))
  end

  defp listed(title, places, at, width, s) do
    {cols, _rows} = s.size

    rows =
      for {%{at: {line, col}, text: text}, i} <- Enum.with_index(places) do
        row =
          "#{if i == at, do: ">", else: " "} #{String.pad_leading("#{abs(i - at)}", width)} " <>
            "#{String.pad_leading("#{line + 1}", 5)} #{String.pad_leading("#{col}", 4)} " <>
            String.trim_leading(text)

        String.slice(row, 0, cols - 1)
      end

    Enum.join([title | rows] ++ if(at == length(places), do: [">"], else: []), "\n")
  end

  defp clear_jumps(s, _args), do: elem(Session.buf(s, :clear_jumps), 1)

  # `:marks`, as Vim prints it: the name, the line and the column, and the
  # text of the line the mark is on, or the name of the file for a mark in
  # another one. With an argument, only the marks it names.
  defp marks(s, args) do
    wanted = args.arg |> String.replace("`", "'") |> String.graphemes()
    {cols, _rows} = s.size

    rows =
      for {name, {line, col}, text} <- Session.marks(s), wanted == [] or name in wanted do
        row =
          " #{name} #{String.pad_leading("#{line + 1}", 6)} #{String.pad_leading("#{col}", 4)} " <>
            String.trim_leading(text)

        String.slice(row, 0, cols - 1)
      end

    case rows do
      [] when wanted != [] -> {:error, "E283: No marks matching \"#{args.arg}\""}
      _ -> Session.info(s, Enum.join(["mark line  col file/text" | rows], "\n"))
    end
  end

  # `:mark x`, `:k x` and `:kx`: the mark goes on the last line of the range
  # (the cursor's line with none), in its first column.
  defp mark(s, args) do
    name = String.trim(args.arg)

    cond do
      name == "" ->
        {:error, "E471: Argument required"}

      String.length(name) > 1 ->
        {:error, "E488: Trailing characters: #{name}"}

      name =~ ~r/^[a-zA-Z0-9'`\[\]<>]$/ ->
        view = Document.view(elem(Session.doc_of(s), 1).pid, Session.focus(s))
        {cursor_line, _} = view.cursor
        last = view.lines - 1
        line = range_line(view, Map.get(args, :range)) || cursor_line

        case line do
          {:error, message} ->
            {:error, message}

          line ->
            pos = {line |> max(0) |> min(last), 0}
            elem(Session.buf(s, {:set_mark, name, pos}), 1)
        end

      true ->
        {:error, "E191: Argument must be a letter or forward/backward quote"}
    end
  end

  defp mark_line(view, name, off) do
    case view.marks[if(name == "`", do: "'", else: name)] do
      {line, _} -> line + off
      nil -> {:error, "E20: Mark not set"}
    end
  end

  # `:delmarks a b`, `:delmarks a-d`, `:delmarks!`. The marks named before
  # one that cannot be are gone all the same, as in Vim.
  defp delmarks(s, %{bang: true} = args) do
    if String.trim(args.arg) == "",
      do: Session.delete_marks(s, Marks.lower()),
      else: {:error, "E474: Invalid argument"}
  end

  defp delmarks(s, args) do
    case String.trim(args.arg) do
      "" ->
        {:error, "E471: Argument required"}

      arg ->
        {names, error} = delmarks_named(String.graphemes(arg), [])
        s = Session.delete_marks(s, Enum.reverse(names))
        if error, do: Session.error(s, error), else: s
    end
  end

  defp delmarks_named([], names), do: {names, nil}
  defp delmarks_named([" " | rest], names), do: delmarks_named(rest, names)

  defp delmarks_named([from, "-", to | rest] = all, names) do
    kind = fn c ->
      cond do
        c =~ ~r/^[a-z]$/ -> :lower
        c =~ ~r/^[A-Z]$/ -> :upper
        c =~ ~r/^[0-9]$/ -> :digit
        true -> nil
      end
    end

    if kind.(from) != nil and kind.(from) == kind.(to) and from <= to do
      <<a>> = from
      <<b>> = to
      delmarks_named(rest, Enum.reverse(Enum.map(a..b, &<<&1>>)) ++ names)
    else
      {names, "E475: Invalid argument: #{Enum.join(all)}"}
    end
  end

  defp delmarks_named([name | rest] = all, names) do
    if name =~ ~r/^[a-zA-Z0-9"^.\[\]<>]$/,
      do: delmarks_named(rest, [name | names]),
      else: {names, "E475: Invalid argument: #{Enum.join(all)}"}
  end

  # a control character as Vim shows it: ^J for a line break, ^I for a tab
  defp shown(text) do
    Regex.replace(~r/[\x00-\x1f]/, text, fn <<c>> -> "^" <> <<c + ?@>> end)
  end

  @doc "The options VimScenic has built: `%{name:, short:, doc:}`."
  def options do
    Enum.map(VimScenic.Core.Options.built(), &Map.take(&1, [:name, :short, :doc]))
  end

  # `:set` with nothing lists the options that are not at their defaults;
  # with settings, carries them out in turn and stops at the first that is
  # wrong. A setting is `name` (switch a boolean on; show anything else),
  # `noname`, `name?` or `name=value`.
  #
  # `how` is which values change: `:both` for `:set` (the value here and the
  # global one), `:local` for `:setlocal`, `:global` for `:setglobal`.
  defp set(s, %{arg: arg}, how) do
    case String.split(arg) do
      [] -> Session.info(s, Enum.join([listing(how) | Options.changed(s, how)], "\n"))
      settings -> Enum.reduce_while(settings, s, &set_one(&1, &2, how))
    end
  end

  defp listing(:both), do: "--- Options ---"
  defp listing(:local), do: "--- Local option values ---"
  defp listing(:global), do: "--- Global option values ---"

  defp set_one(setting, s, how) do
    case setting(s, setting, how) do
      {:ok, %Session{} = s} -> {:cont, s}
      # a name alone, or with ?, asks what the option is set to
      {:show, line} -> {:halt, Session.info(s, line)}
      {:error, message} -> {:halt, {:error, "#{message}: #{setting}"}}
    end
  end

  defp setting(s, setting, how) do
    cond do
      # forms of Vim's that are to come (step 2.4): name! invname name& name< += ^= -= all
      setting == "all" or setting =~ ~r/^(inv\w+|\w+[!&<]|\w+[+^-]=.*|\w+:.*)$/ ->
        {:error, "This form of :set is not in this version"}

      # a terminal's key codes (`t_Co=256`), which old configurations set:
      # taken and ignored, as Neovim takes and ignores them
      setting =~ ~r/^t_..(=.*|\?)?$/ ->
        {:ok, s}

      match?([_, _], String.split(setting, "=", parts: 2)) ->
        [name, text] = String.split(setting, "=", parts: 2)

        with {:ok, option} <- Options.fetch(name),
             {:ok, value} <- VimScenic.Core.Options.cast(option, text) do
          Options.set(s, name, value, how)
        end

      String.ends_with?(setting, "?") ->
        name = setting |> String.trim_trailing("?") |> String.replace_prefix("no", "")

        name =
          if match?({:ok, _}, Options.fetch(name)),
            do: name,
            else: String.trim_trailing(setting, "?")

        with {:ok, _} <- Options.fetch(name), do: {:show, Options.show(s, name, how)}

      true ->
        set_switch(s, setting, how)
    end
  end

  # `name` and `noname`.
  defp set_switch(s, setting, how) do
    case Options.fetch(setting) do
      {:ok, %{type: :boolean}} ->
        Options.set(s, setting, true, how)

      {:ok, _} ->
        {:show, Options.show(s, setting, how)}

      {:error, _} = unknown ->
        with "no" <> name <- setting,
             {:ok, %{type: :boolean}} <- Options.fetch(name) do
          Options.set(s, name, false, how)
        else
          {:ok, _not_boolean} -> {:error, "E474: Invalid argument"}
          _ -> unknown
        end
    end
  end

  defp cd(s, %{arg: ""}), do: Session.info(s, s.root)

  defp cd(s, %{arg: typed}) do
    dir = VimScenic.Core.Ex.file_name(typed)
    path = Session.expand(s, dir)

    if File.dir?(path) do
      about = [file: path, match: "global"]

      s =
        Events.emit(
          s,
          "DirChangedPre",
          about ++ [data: %{directory: path, scope: "global", changed_window: false}]
        )

      s = Session.info(%{s | root: path}, path)

      Events.emit(
        s,
        "DirChanged",
        about ++ [data: %{cwd: path, scope: "global", changed_window: false}]
      )
    else
      {:error, "Not a directory: #{dir}"}
    end
  end

  # `:help` opens the page; `:help {subject}` opens it at the subject's entry.
  defp help(s, %{arg: subject}) do
    with {:ok, line} <- help_line(s, subject),
         {:ok, s} <- Session.split(s, :column, pane: pane_to_split(s)) do
      {:ok, s, doc} =
        Session.scratch(s, VimScenic.Runtime.Help.text(s), "[Help]",
          read_only: true,
          transient: true
        )

      s = Session.show(s, Session.focus(s), doc)
      {_, s} = Session.buf(s, {:goto_line, {:abs, line}})
      s
    end
  end

  defp help_line(_s, ""), do: {:ok, 0}
  defp help_line(s, subject), do: VimScenic.Runtime.Help.find(s, subject)

  # ── command-line completion ─────────────────────────────────────────────

  # Vim's commands that take a file name.
  @file_commands ~w(edit write saveas split vsplit new vnew cd source)

  @doc "Tab on the command line: complete a command name, or a path after a file command."
  def complete(%Session{vim: %{cmdline: %{label: ":", text: text}}} = s) do
    case String.split(text, ~r/\s+/, parts: 2) do
      [word] ->
        put_completion(s, text, "", word, Map.keys(s.ex))

      [command, typed] ->
        if match?({:ok, full} when full in @file_commands, Table.full(command)),
          do: complete_path(s, text, command, typed),
          else: s
    end
  end

  def complete(s), do: s

  defp complete_path(s, text, command, typed) do
    partial = VimScenic.Core.Ex.file_name(typed)

    {dir, base} =
      if String.ends_with?(partial, "/"),
        do: {partial, ""},
        else: {Path.dirname(partial), Path.basename(partial)}

    # What stays in front of the name being completed, slash included.
    dir_shown =
      cond do
        String.ends_with?(partial, "/") -> partial
        dir == "." and not String.starts_with?(partial, "./") -> ""
        String.ends_with?(dir, "/") -> dir
        true -> dir <> "/"
      end

    entries =
      case File.ls(Session.expand(s, dir)) do
        {:ok, names} ->
          for name <- names do
            if File.dir?(Session.expand(s, Path.join(dir, name))), do: name <> "/", else: name
          end

        _ ->
          []
      end

    put_completion(s, text, command <> " " <> dir_shown, base, entries)
  end

  defp put_completion(s, original, prefix, partial, candidates) do
    case candidates |> Enum.filter(&String.starts_with?(&1, partial)) |> Enum.sort() do
      [] ->
        s

      [only] ->
        %{s | vim: Vim.set_cmdline(s.vim, prefix <> only)}

      many ->
        common = Enum.reduce(many, &common_prefix/2)
        text = prefix <> common
        s = %{s | vim: Vim.set_cmdline(s.vim, text)}
        if text == original, do: Session.info(s, Enum.join(Enum.take(many, 40), "  ")), else: s
    end
  end

  defp common_prefix(a, b) do
    a
    |> String.graphemes()
    |> Enum.zip(String.graphemes(b))
    |> Enum.take_while(fn {x, y} -> x == y end)
    |> Enum.map_join(&elem(&1, 0))
  end
end
