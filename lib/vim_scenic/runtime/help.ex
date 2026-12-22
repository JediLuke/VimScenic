defmodule VimScenic.Runtime.Help do
  @moduledoc """
  `:help`: one page, written from the descriptions that commands, keys and
  options carry where they are defined.

  The page lists every command with its Ex names and keys, every key of the
  editing grammar by mode, and every option. `:help {subject}` opens it at
  the entry for the subject, which is named as Vim names it:

    * a key by its help tag: `dd`, `i_CTRL-W`, `v_o`, `CTRL-W_s`
    * an Ex command with its colon, however it is cut short: `:w`, `:Tree`
    * an option in quotes or bare, by either of its names: `'tabstop'`, `ts`
    * one of the editor's commands by name: `buffer.save`
    * an event by its name, in any case: `BufEnter`

  Vim's keys and commands that VimScenic does not have are known by name
  (`VimScenic.Core.Vim.Table`, `VimScenic.Core.Ex.Table`), so asking about
  one says that it is not built instead of that there is no such thing.

  Until there is a manual (step 7.8 of the parity plan) this page is the
  help.
  """

  alias VimScenic.Core.{Events, Keymap, Vim}
  alias VimScenic.Core.Ex.Table, as: ExTable
  alias VimScenic.Runtime.{Commands, Session, Workspace}

  @sections [
    {"normal", "NORMAL MODE"},
    {"g", "COMMANDS THAT BEGIN WITH g"},
    {"z", "COMMANDS THAT BEGIN WITH z"},
    {"brackets", "SQUARE BRACKET COMMANDS"},
    {"ctrl_w", "WINDOW COMMANDS"},
    {"visual", "VISUAL MODE"},
    {"objects", "TEXT OBJECTS, AFTER AN OPERATOR OR IN VISUAL MODE"},
    {"insert", "INSERT MODE"},
    {"cmdline_edit", "THE COMMAND LINE"}
  ]

  @doc """
  The page: its lines, and for each subject the number of its line (from 0).
  """
  @spec page(Session.t()) :: {[String.t()], %{String.t() => non_neg_integer}}
  def page(%Session{} = s) do
    blocks = [intro(), commands(s)] ++ keys() ++ [options(s), events()]

    {lines, index, _} =
      Enum.reduce(blocks, {[], %{}, 0}, fn block, {lines, index, at} ->
        index =
          block
          |> Enum.with_index(at)
          |> Enum.reduce(index, fn {{_line, subjects}, n}, index ->
            Enum.reduce(subjects, index, &Map.put_new(&2, &1, n))
          end)

        {lines ++ Enum.map(block, &elem(&1, 0)), index, at + length(block)}
      end)

    {lines, index}
  end

  @doc "The page as text, for the buffer `:help` opens."
  @spec text(Session.t()) :: String.t()
  def text(%Session{} = s), do: s |> page() |> elem(0) |> Enum.join("\n")

  @doc """
  The line of the page a subject is on, or why there is none: the subject
  is one of Vim's that VimScenic does not have, or it is nothing known.
  """
  @spec find(Session.t(), String.t()) :: {:ok, non_neg_integer} | {:error, String.t()}
  def find(%Session{} = s, subject) do
    {_, index} = page(s)

    with :error <- Map.fetch(index, subject),
         :error <- command(s, index, subject),
         :error <- option(index, subject),
         :error <- event(index, subject) do
      {:error, missing(subject)}
    end
  end

  # `BufEnter`, `bufenter`, `BufRead` (which is BufReadPost)
  defp event(index, subject) do
    case Events.canonical(subject) do
      nil -> :error
      name -> Map.fetch(index, name)
    end
  end

  # `:w`, `:wri`, `:Tr`: whatever a name typed after `:` runs.
  defp command(s, index, ":" <> typed) do
    case Workspace.ex_lookup(s, typed) do
      {:ok, name} -> Map.fetch(index, name)
      {:error, _} -> :error
    end
  end

  defp command(_s, _index, _subject), do: :error

  # `'ts'`, `ts`, `'tabstop'`
  defp option(index, subject) do
    name = String.trim(subject, "'")

    case Enum.find(Commands.options(), &(name in [&1.name, &1.short])) do
      %{name: name} -> Map.fetch(index, "'#{name}'")
      nil -> :error
    end
  end

  defp missing(":" <> typed = subject) do
    case ExTable.full(typed) do
      {:ok, full} -> "E149: :#{full} is one of Vim's commands that VimScenic does not have yet"
      :error -> "E149: Sorry, no help for #{subject}"
    end
  end

  defp missing(subject) do
    cond do
      Enum.any?(Vim.Table.all(), &(&1.tag == subject)) ->
        "E149: #{subject} is one of Vim's keys that VimScenic does not have yet"

      event = Events.canonical(subject) ->
        "E149: #{event} is one of Vim's events that VimScenic does not announce yet"

      true ->
        "E149: Sorry, no help for #{subject}"
    end
  end

  # ── the page, block by block: {line, subjects found on it} ──────────────

  defp intro do
    for line <- [
          "VimScenic help",
          "",
          ":help {subject} goes to one entry. A subject is a key by its help tag (dd, i_CTRL-W,",
          "v_o, CTRL-W_s), an Ex command with its colon (:w, :Tree), an option ('tabstop') or the",
          "name of a command (buffer.save). The page is an ordinary buffer: search it with /.",
          "",
          "In the text N is a count typed first, {motion} a motion or text object, {char} one key.",
          ""
        ],
        do: {line, []}
  end

  defp commands(s) do
    rows =
      for {name, command} <- Enum.sort(s.commands) do
        ex = Enum.map_join(command.ex, " ", &Commands.ex_shown/1)
        keys = s.keymap |> Keymap.keys_for(:normal, name) |> Enum.join(" ")
        {[name, ex, keys, command.doc], [name | Enum.map(command.ex, &(":" <> &1))]}
      end

    head = [
      {"COMMANDS", ["commands"]},
      {"", []},
      {"Run one by name from the command bar (Alt-x), by its Ex name after :, or by its keys.", []},
      {"An Ex name of Vim's may be cut short as far as the bracket: :w[rite] is :w, :wr, :wri …",
       []},
      {"", []}
    ]

    head ++ table(rows) ++ [{"", []}]
  end

  defp keys do
    for {section, title} <- @sections do
      rows =
        for %{section: ^section, tags: tags, text: text} <- Vim.Help.all() do
          shown = tags |> Enum.map(&Vim.Help.keys(section, &1)) |> Enum.uniq() |> Enum.join("  ")
          {[Enum.join(tags, " "), shown, text], tags}
        end

      [{title, []}, {"", []}] ++ table(rows) ++ [{"", []}]
    end
  end

  defp options(s) do
    rows =
      for option <- Commands.options() do
        names = "'#{option.name}'" <> if(option.short, do: " '#{option.short}'", else: "")

        {[names, String.trim(VimScenic.Runtime.Options.show(s, option.name)), option.doc],
         ["'#{option.name}'"]}
      end

    [
      {"OPTIONS", ["options"]},
      {"", []},
      {":set {option} changes one; :set alone lists them.", []},
      {"", []}
    ] ++
      table(rows) ++ [{"", []}]
  end

  defp events do
    rows = for name <- Events.fired(), do: {[name, Events.doc(name)], [name]}

    [
      {"EVENTS", ["events"]},
      {"", []},
      {"autocmd(event, [], fn event -> … end) in init.exs has a function called when one of these",
       []},
      {"happens. Vim's other events are taken too, and wait for what they are about to be built.",
       []},
      {"", []}
    ] ++
      table(rows)
  end

  # Rows of cells as lines in columns, the last cell left to run on.
  defp table(rows) do
    cells = Enum.map(rows, &elem(&1, 0))
    columns = cells |> hd() |> length()

    widths =
      for i <- 0..(columns - 2)//1 do
        cells |> Enum.map(&String.length(Enum.at(&1, i))) |> Enum.max(fn -> 0 end)
      end

    for {cells, subjects} <- rows do
      {padded, [last]} = Enum.split(cells, -1)

      line =
        padded
        |> Enum.zip(widths)
        |> Enum.map_join("  ", fn {cell, width} -> String.pad_trailing(cell, width) end)

      {String.trim_trailing(line <> "  " <> last), subjects}
    end
  end
end
