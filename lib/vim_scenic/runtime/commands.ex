defmodule VimScenic.Runtime.Commands do
  @moduledoc """
  The command registry and the built-in commands.

  Everything the editor can do beyond the editing grammar is a named command:
  a name, a line of documentation and a function. Keys reach commands through
  the keymap, `:` reaches them through ex aliases, and the command bar lists
  them by name. A command added from `init.exs` sits in the same registry.

  A built-in command is `fn session, args -> session | {:error, message}`.
  `args` carries what the caller supplied: `:arg` (the rest of the `:` line),
  `:bang`, `:range`, `:count` and `:args` (from a key binding).
  """

  alias VimScenic.Core.{Keymap, Layout, Vim}
  alias VimScenic.Runtime.{Document, Session}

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

  @doc "Add or replace a command."
  def register(%Session{} = s, %{name: name} = command) do
    command = Map.merge(%{doc: "", ex: [], user: false}, command)
    ex = Enum.reduce(command.ex, s.ex, &Map.put(&2, &1, name))
    %{s | commands: Map.put(s.commands, name, command), ex: ex}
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
        doc: "Write the buffer to its file, or to the file named",
        ex: ~w(w write),
        run: &save/2
      },
      %{
        name: "buffer.save_all",
        doc: "Write every changed buffer",
        ex: ~w(wa wall),
        run: &save_all/2
      },
      %{
        name: "buffer.save_quit",
        doc: "Write the buffer and close the pane",
        ex: ~w(wq x xit),
        run: &save_quit/2
      },
      %{
        name: "buffer.edit",
        doc: "Open a file in this pane; with ! and no name, reload from disk",
        ex: ~w(e edit),
        arg: "file",
        run: &edit/2
      },
      %{
        name: "buffer.new",
        doc: "A new empty buffer in this pane",
        ex: ~w(enew),
        run: &new_buffer/2
      },
      %{name: "buffer.list", doc: "List the open buffers", ex: ~w(ls buffers), run: &list/2},
      %{
        name: "buffer.switch",
        doc: "Show a buffer by number or name",
        ex: ~w(b buffer),
        arg: "number or name",
        run: &switch/2
      },
      %{name: "buffer.next", doc: "Show the next buffer", ex: ~w(bn bnext), run: &cycle(&1, &2, 1)},
      %{
        name: "buffer.previous",
        doc: "Show the previous buffer",
        ex: ~w(bp bprevious bN),
        run: &cycle(&1, &2, -1)
      },
      %{name: "buffer.delete", doc: "Close a buffer", ex: ~w(bd bdelete), run: &delete/2},
      %{
        name: "buffer.info",
        doc: "Show the file name and cursor position",
        ex: ~w(f file),
        run: &file_info/2
      },
      %{
        name: "buffer.substitute",
        doc: "Replace a pattern in the buffer: s/pattern/replacement/flags",
        ex: ~w(s substitute),
        arg: "/pattern/replacement/flags",
        run: &substitute/2
      },
      %{
        name: "pane.split_horizontal",
        doc: "Split the pane, one above the other",
        ex: ~w(sp split new),
        run: &split(&1, &2, :column)
      },
      %{
        name: "pane.split_vertical",
        doc: "Split the pane, side by side",
        ex: ~w(vs vsplit vnew),
        run: &split(&1, &2, :row)
      },
      %{
        name: "pane.close",
        doc: "Close the pane; its buffer stays open",
        ex: ~w(clo close),
        run: &close/2
      },
      %{
        name: "pane.quit",
        doc: "Close the pane, or quit when it is the last",
        ex: ~w(q quit),
        run: &quit/2
      },
      %{name: "pane.only", doc: "Close every other pane", ex: ~w(on only), run: &only/2},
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
        ex: ~w(qa qall quita quitall),
        run: &quit_all/2
      },
      %{
        name: "editor.save_quit",
        doc: "Write every changed buffer and quit",
        ex: ~w(wqa wqall xa xall),
        run: &save_quit_all/2
      },
      %{
        name: "search.clear_highlight",
        doc: "Stop highlighting the last search",
        ex: ~w(noh nohlsearch),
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
        ex: ~w(reg registers di display),
        run: &registers/2
      },
      %{
        name: "settings.set",
        doc:
          "Set an option: tabstop, shiftwidth, expandtab, autoindent, startofline, ignorecase, smartcase, scrolloff, clipboard",
        ex: ~w(se set),
        arg: "option",
        run: &set/2
      },
      %{
        name: "help.open",
        doc: "List every command, its ex names and its keys",
        ex: ~w(h help commands),
        run: &help/2
      },
      %{name: "editor.cd", doc: "Show or change the project directory", ex: ~w(cd pwd), run: &cd/2}
    ]
  end

  # ── files ───────────────────────────────────────────────────────────────

  defp save(s, args) do
    {id, doc} = Session.doc_of(s)
    path = if args.arg != "", do: Session.expand(s, VimScenic.Core.Ex.file_name(args.arg))

    case Document.save(doc.pid, path, args.bang) do
      {:ok, report} ->
        s = Session.refresh_doc(s, id)
        name = Session.display_name(s, report.path)
        if path, do: Document.rename(doc.pid, name)

        s
        |> VimScenic.Runtime.Diff.changed(id)
        |> Session.info("\"#{name}\" #{report.lines}L, #{report.bytes}B written")

      {:error, message} ->
        {:error, message}
    end
  end

  defp save_all(s, _args) do
    results =
      for %{dirty: true, id: id, kind: kind, name: name} <- Session.documents(s), kind != :list do
        {name, s.docs[id].path && Document.save(s.docs[id].pid, nil, false)}
      end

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
      with %Session{} = s <- save(s, args), do: quit(s, %{args | bang: false})
    else
      quit(s, args)
    end
  end

  defp edit(s, %{arg: "", bang: true}) do
    {id, doc} = Session.doc_of(s)

    case Document.reload(doc.pid) do
      :ok -> s |> VimScenic.Runtime.Diff.changed(id) |> Session.info("Reloaded from disk")
      {:error, message} -> {:error, message}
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

  # `:e! name` shows the file as it is on disk, whatever was changed in its
  # buffer since.
  defp discard_changes(s) do
    {id, doc} = Session.doc_of(s)

    if Document.info(doc.pid).dirty do
      case Document.reload(doc.pid) do
        :ok -> s |> VimScenic.Runtime.Diff.changed(id) |> announce()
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

    lines =
      for doc <- Session.documents(s), doc.kind != :list do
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
    docs = Enum.filter(Session.documents(s), &(&1.kind != :list))

    found =
      case Integer.parse(arg) do
        {n, ""} -> Enum.filter(docs, &(&1.id == n))
        _ -> Enum.filter(docs, &String.contains?(&1.name, arg))
      end

    case found do
      [doc] ->
        s = to_file_pane(s)
        Session.show(s, Session.focus(s), doc.id)

      [] ->
        {:error, "No buffer matches #{arg}"}

      many ->
        {:error, "More than one buffer matches #{arg}: #{Enum.map_join(many, ", ", & &1.name)}"}
    end
  end

  defp cycle(s, _args, step) do
    ids = for doc <- Session.documents(s), doc.kind != :list, do: doc.id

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

  defp delete(s, args) do
    {id, doc} = Session.doc_of(s)
    info = Document.info(doc.pid)

    if info.dirty and not args.bang do
      {:error, "No write since last change for \"#{info.name}\" (add ! to override)"}
    else
      s = Session.leave_mode(s)
      others = for d <- Session.documents(s), d.kind != :list, d.id != id, do: d.id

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
            _ -> Session.show(s, pane, replacement)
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

  defp registers(s, _args) do
    lines =
      for {name, %{text: text, linewise: linewise}} <- Enum.sort(s.registers) do
        shown = text |> String.replace("\n", "^J") |> String.slice(0, 60)
        "#{if linewise, do: "l", else: "c"}  \"#{name}   #{shown}"
      end

    Session.info(s, Enum.join(["Type Name Content" | lines], "\n"))
  end

  @numbers %{
    "tabstop" => :tab_width,
    "ts" => :tab_width,
    "shiftwidth" => :shift_width,
    "sw" => :shift_width,
    "scrolloff" => :scrolloff,
    "so" => :scrolloff
  }

  @switches %{
    "expandtab" => :expand_tab,
    "et" => :expand_tab,
    "autoindent" => :auto_indent,
    "ai" => :auto_indent,
    "startofline" => :startofline,
    "sol" => :startofline,
    "ignorecase" => :ignorecase,
    "ic" => :ignorecase,
    "smartcase" => :smartcase,
    "scs" => :smartcase
  }

  # Options hold for every buffer, open now or opened later: an init.exs
  # that sets shiftwidth means it for the files you go on to open.
  defp set(s, %{arg: arg}) do
    case String.split(arg) do
      [] -> Session.info(s, s |> option_lines() |> Enum.join("\n"))
      settings -> Enum.reduce_while(settings, s, &set_one/2)
    end
  end

  defp set_one(setting, s) do
    case String.split(setting, "=", parts: 2) do
      [name, value] when is_map_key(@numbers, name) ->
        case Integer.parse(value) do
          {n, ""} when n >= 0 ->
            n = if @numbers[name] == :scrolloff, do: n, else: max(n, 1)
            {:cont, put_option(s, @numbers[name], n)}

          _ ->
            {:halt, {:error, "Number required: #{setting}"}}
        end

      ["clipboard", value] when value in ["unnamedplus", ""] ->
        mode = if value == "", do: :register, else: :unnamedplus
        {:cont, %{s | options: %{s.options | clipboard: mode}}}

      [name] when is_map_key(@switches, name) ->
        {:cont, put_option(s, @switches[name], true)}

      ["no" <> name] when is_map_key(@switches, name) ->
        {:cont, put_option(s, @switches[name], false)}

      [name] ->
        case option_line(s, String.trim_trailing(name, "?")) do
          nil -> {:halt, {:error, "Unknown option: #{setting}"}}
          # a name alone, or with ?, asks what the option is set to
          line -> {:halt, Session.info(s, line)}
        end

      _ ->
        {:halt, {:error, "Unknown option: #{setting}"}}
    end
  end

  defp put_option(s, key, value) do
    for {_, doc} <- s.docs, do: Document.set_option(doc.pid, key, value)
    %{s | options: %{s.options | buffer: Map.put(s.options.buffer, key, value)}}
  end

  defp option_lines(s) do
    for name <-
          ~w(tabstop shiftwidth expandtab autoindent startofline ignorecase smartcase scrolloff clipboard),
        do: option_line(s, name)
  end

  # One option as `:set` would take it back: `  tabstop=4`, `noexpandtab`.
  defp option_line(s, name) do
    values = Map.merge(%VimScenic.Core.Buffer{}.opts, s.options.buffer)

    cond do
      is_map_key(@numbers, name) ->
        "  #{long_name(name)}=#{values[@numbers[name]]}"

      is_map_key(@switches, name) ->
        if(values[@switches[name]], do: "  ", else: "no") <> long_name(name)

      name == "clipboard" ->
        "  clipboard=" <> if(s.options.clipboard == :unnamedplus, do: "unnamedplus", else: "")

      true ->
        nil
    end
  end

  defp long_name(name) do
    %{
      "ts" => "tabstop",
      "sw" => "shiftwidth",
      "so" => "scrolloff",
      "et" => "expandtab",
      "ai" => "autoindent",
      "sol" => "startofline",
      "ic" => "ignorecase",
      "scs" => "smartcase"
    }
    |> Map.get(name, name)
  end

  defp cd(s, %{arg: ""}), do: Session.info(s, s.root)

  defp cd(s, %{arg: typed}) do
    dir = VimScenic.Core.Ex.file_name(typed)
    path = Session.expand(s, dir)

    if File.dir?(path),
      do: Session.info(%{s | root: path}, path),
      else: {:error, "Not a directory: #{dir}"}
  end

  defp help(s, _args) do
    with {:ok, s} <- Session.split(s, :column, pane: pane_to_split(s)) do
      {:ok, s, doc} = Session.scratch(s, help_text(s), "[Help]", read_only: true, transient: true)
      Session.show(s, Session.focus(s), doc)
    end
  end

  @doc "The help buffer: every command with its ex names and keys."
  def help_text(%Session{} = s) do
    rows =
      for {name, command} <- Enum.sort(s.commands) do
        ex = Enum.map_join(command.ex, " ", &(":" <> &1))
        keys = s.keymap |> Keymap.keys_for(:normal, name) |> Enum.join(" ")
        {name, ex, keys, command.doc}
      end

    w1 = rows |> Enum.map(&String.length(elem(&1, 0))) |> Enum.max(fn -> 0 end)
    w2 = rows |> Enum.map(&String.length(elem(&1, 1))) |> Enum.max(fn -> 0 end)
    w3 = rows |> Enum.map(&String.length(elem(&1, 2))) |> Enum.max(fn -> 0 end)

    body =
      Enum.map(rows, fn {name, ex, keys, doc} ->
        String.trim_trailing(
          "#{String.pad_trailing(name, w1)}  #{String.pad_trailing(ex, w2)}  #{String.pad_trailing(keys, w3)}  #{doc}"
        )
      end)

    Enum.join(
      [
        "vim_scenic commands",
        "",
        "Run one by name from the command bar (Alt-x), by its ex name after :, or by its keys.",
        "The editing grammar (operators, motions, counts, text objects) is stock Vim and is not listed.",
        ""
        | body
      ],
      "\n"
    )
  end

  # ── command-line completion ─────────────────────────────────────────────

  @file_commands ~w(e edit w write sp split vs vsplit cd source so)

  @doc "Tab on the command line: complete a command name, or a path after a file command."
  def complete(%Session{vim: %{cmdline: %{label: ":", text: text}}} = s) do
    case String.split(text, ~r/\s+/, parts: 2) do
      [word] ->
        put_completion(s, text, "", word, Map.keys(s.ex))

      [command, typed] when command in @file_commands ->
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

      _ ->
        s
    end
  end

  def complete(s), do: s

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
