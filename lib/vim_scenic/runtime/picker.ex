defmodule VimScenic.Runtime.Picker do
  @moduledoc """
  The command bar and the pickers that share its interface.

  `Alt-x` lists every command in the registry; type to narrow the list,
  Enter runs the selected one. The same bar picks a file, an open buffer or
  a line found by searching the project as you type.

  While a picker is open it gets every key. Looking a command up and
  evaluating Elixir are separate things: the bar only ever runs a command
  that is already registered.
  """

  alias VimScenic.Adapters.Finder
  alias VimScenic.Core.{Fuzzy, Keys, Pattern, Vim}
  alias VimScenic.Runtime.{Commands, Document, Session, Workspace}

  @visible 14
  @grep_limit 200

  def commands do
    [
      %{
        name: "command.palette",
        doc: "Find a command by name and run it",
        ex: ~w(Palette),
        run: &palette/2
      },
      %{
        name: "picker.files",
        doc: "Find a file in the project by name",
        ex: ~w(Files),
        run: &files/2
      },
      %{name: "picker.buffers", doc: "Find an open buffer by name", ex: ~w(Pick), run: &buffers/2},
      %{
        name: "picker.grep",
        doc: "Search the project as you type",
        ex: ~w(LiveGrep),
        run: &grep/2
      }
    ]
  end

  # ── opening ─────────────────────────────────────────────────────────────

  defp palette(s, _args) do
    items =
      for {name, command} <- Enum.sort(s.commands) do
        keys = s |> VimScenic.Runtime.Mappings.keys_for(:normal, name) |> Enum.take(2)
        ex = command.ex |> Enum.take(1) |> Enum.map(&(":" <> &1))
        hint = Enum.join(keys ++ ex, " ")
        %{label: name, detail: String.trim("#{command.doc}  #{hint}"), value: name}
      end

    open(s, :commands, "M-x", items)
  end

  defp files(s, _args) do
    workspace = self()
    root = s.root

    Task.Supervisor.start_child(VimScenic.Jobs, fn ->
      items =
        for path <- Finder.files(root), do: %{label: path, detail: "", value: Path.join(root, path)}

      send(workspace, {:workspace, &loaded(&1, :files, items)})
    end)

    open(s, :files, "Files", [], "listing…")
  end

  defp buffers(s, _args) do
    items =
      for doc <- Session.documents(s), doc.kind != :list do
        lines = if doc.lines == 1, do: "1 line", else: "#{doc.lines} lines"
        detail = lines <> if(doc.dirty, do: "  [+]", else: "")
        %{label: doc.name, detail: detail, value: doc.id}
      end

    open(s, :buffers, "Buffers", items)
  end

  defp grep(s, _args) do
    overrides =
      for doc <- Session.documents(s), doc.kind == :file, doc.dirty, into: %{} do
        {doc.path, Document.contents(s.docs[doc.id].pid)}
      end

    s = open(s, :grep, "Grep", [], "type to search")
    put_in(s.picker[:overrides], overrides)
  end

  defp open(s, kind, title, items, note \\ nil) do
    picker = %{
      kind: kind,
      title: title,
      query: "",
      pos: 0,
      items: items,
      matches: [],
      selected: 0,
      offset: 0,
      gen: 0,
      task: nil,
      note: note
    }

    refilter(%{Session.leave_mode(s) | picker: picker})
  end

  @doc false
  # The file list arrived.
  def loaded(%Session{picker: %{kind: kind} = picker} = s, kind, items) do
    refilter(%{s | picker: %{picker | items: items, note: nil}})
  end

  def loaded(s, _kind, _items), do: s

  # ── what the view draws ─────────────────────────────────────────────────

  def snapshot(%Session{picker: nil}), do: nil

  def snapshot(%Session{picker: picker}) do
    shown =
      picker.matches
      |> Enum.slice(picker.offset, @visible)
      |> Enum.map(&%{label: &1.item.label, detail: &1.item.detail, positions: &1.positions})

    shown =
      if shown == [] and picker.note,
        do: [%{label: picker.note, detail: "", positions: []}],
        else: shown

    %{
      title: picker.title,
      query: picker.query,
      pos: picker.pos,
      total: length(picker.matches),
      selected: picker.selected,
      offset: picker.offset,
      items: shown
    }
  end

  # ── keys ────────────────────────────────────────────────────────────────

  def key(%Session{picker: picker} = s, key) do
    case key do
      k when k in ["<Esc>", "<C-c>", "<C-g>"] ->
        close(s)

      "<CR>" ->
        accept(s)

      k when k in ["<Down>", "<C-n>", "<NL>", "<Tab>"] ->
        move(s, 1)

      k when k in ["<Up>", "<C-p>", "<C-k>", "<S-Tab>"] ->
        move(s, -1)

      "<PageDown>" ->
        move(s, @visible)

      "<PageUp>" ->
        move(s, -@visible)

      k when k in ["<BS>", "<C-h>"] ->
        if picker.pos > 0,
          do: edit(s, splice(picker, picker.pos - 1, 1, ""), picker.pos - 1),
          else: s

      "<Del>" ->
        edit(s, splice(picker, picker.pos, 1, ""), picker.pos)

      "<Left>" ->
        put_in(s.picker.pos, max(picker.pos - 1, 0))

      "<Right>" ->
        put_in(s.picker.pos, min(picker.pos + 1, String.length(picker.query)))

      "<Home>" ->
        put_in(s.picker.pos, 0)

      "<End>" ->
        put_in(s.picker.pos, String.length(picker.query))

      "<C-u>" ->
        edit(s, String.slice(picker.query, picker.pos..-1//1), 0)

      "<C-w>" ->
        delete_word(s)

      # the desktop's paste keys: the first line of the clipboard goes in
      k when k in ["<C-S-v>", "<S-Insert>"] ->
        case Session.get_register(s, "+") do
          nil ->
            s

          %{text: text} ->
            line = text |> String.split("\n") |> hd()
            edit(s, splice(picker, picker.pos, 0, line), picker.pos + String.length(line))
        end

      k ->
        if Keys.printable?(k),
          do: edit(s, splice(picker, picker.pos, 0, k), picker.pos + 1),
          else: s
    end
  end

  defp splice(picker, at, del, ins) do
    String.slice(picker.query, 0, at) <> ins <> String.slice(picker.query, (at + del)..-1//1)
  end

  defp delete_word(%Session{picker: picker} = s) do
    kept = picker.query |> String.slice(0, picker.pos) |> String.replace(~r/\S+\s*$/u, "")
    edit(s, kept <> String.slice(picker.query, picker.pos..-1//1), String.length(kept))
  end

  defp edit(%Session{picker: picker} = s, query, pos) do
    s = %{s | picker: %{picker | query: query, pos: pos}}
    if picker.kind == :grep, do: start_grep(s), else: refilter(s)
  end

  defp refilter(%Session{picker: picker} = s) do
    matches = Fuzzy.filter(picker.items, picker.query, & &1.label)
    %{s | picker: %{picker | matches: matches, selected: 0, offset: 0}}
  end

  defp move(%Session{picker: %{matches: []}} = s, _step), do: s

  defp move(%Session{picker: picker} = s, step) do
    count = length(picker.matches)

    selected =
      if abs(step) == 1,
        do: Integer.mod(picker.selected + step, count),
        else: (picker.selected + step) |> max(0) |> min(count - 1)

    offset =
      cond do
        selected < picker.offset -> selected
        selected >= picker.offset + @visible -> selected - @visible + 1
        true -> picker.offset
      end

    %{s | picker: %{picker | selected: selected, offset: offset}}
  end

  defp close(%Session{picker: picker} = s) do
    stop(picker.task)
    %{s | picker: nil}
  end

  # ── searching as you type ───────────────────────────────────────────────

  defp start_grep(%Session{picker: picker} = s) do
    stop(picker.task)
    gen = picker.gen + 1

    regex =
      case Pattern.compile(picker.query) do
        {:ok, regex} -> regex
        {:error, _} -> elem(Pattern.compile(picker.query, literal: true), 1)
      end

    if String.length(String.trim(picker.query)) < 2 do
      %{
        s
        | picker: %{
            picker
            | gen: gen,
              task: nil,
              matches: [],
              note: "type to search",
              selected: 0,
              offset: 0
          }
      }
    else
      workspace = self()
      root = s.root
      overrides = picker.overrides

      {:ok, task} =
        Task.Supervisor.start_child(VimScenic.Jobs, fn ->
          result = Finder.search(root, regex, limit: @grep_limit, overrides: overrides)
          send(workspace, {:workspace, &grep_done(&1, gen, result)})
        end)

      %{s | picker: %{picker | gen: gen, task: task, note: "searching…"}}
    end
  end

  defp stop(nil), do: :ok
  defp stop(task), do: Task.Supervisor.terminate_child(VimScenic.Jobs, task)

  @doc false
  # A search finished. Only the one for what is typed now counts.
  def grep_done(%Session{picker: %{kind: :grep, gen: gen} = picker} = s, gen, result) do
    matches =
      for file <- result.files, hit <- file.hits do
        prefix = "#{file.rel}:#{hit.line + 1}: "
        text = String.trim_leading(hit.text)
        shift = String.length(prefix) - (String.length(hit.text) - String.length(text))
        [{col, _} | _] = hit.matches

        positions =
          for {c, n} <- hit.matches,
              p <- c..(c + n - 1),
              p + shift >= String.length(prefix),
              do: p + shift

        item = %{
          label: prefix <> String.slice(text, 0, 200),
          detail: "",
          value: {file.path, hit.line, col}
        }

        %{item: item, score: 0, positions: positions}
      end

    note = if matches == [], do: "no matches"
    %{s | picker: %{picker | matches: matches, task: nil, note: note, selected: 0, offset: 0}}
  end

  def grep_done(s, _gen, _result), do: s

  # ── accepting ───────────────────────────────────────────────────────────

  defp accept(%Session{picker: picker} = s) do
    case Enum.at(picker.matches, picker.selected) do
      nil -> s
      %{item: item} -> chosen(close(s), picker.kind, item.value)
    end
  end

  # A command that needs an argument asks for it on the command line.
  defp chosen(s, :commands, name) do
    case s.commands[name] do
      %{arg: label} when is_binary(label) ->
        %{s | vim: Vim.prompt(s.vim, "#{name} (#{label}): ", {:command, name})}

      _ ->
        {_, s} = Workspace.command(s, name, %{})
        s
    end
  end

  defp chosen(s, :files, path), do: Commands.effects(s, [{:open, path, []}])

  defp chosen(s, :buffers, doc) do
    pane = Session.target_pane(s) || Session.focus(s)
    s |> Session.show(pane, doc) |> Session.focus_pane(pane)
  end

  defp chosen(s, :grep, {path, line, col}),
    do: Commands.effects(s, [{:open, path, cursor: {line, col}}])
end
