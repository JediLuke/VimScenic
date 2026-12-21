defmodule VimScenic.Providers.Search do
  @moduledoc """
  Project-wide search results, and the preview for a project-wide replace.

  The search runs as a job off the document process. Results are grouped by
  file; each matching line is one entry, identified by its path and line so
  the cursor and the dismissals survive a refresh.

  With a replacement, every entry shows the line before and after. Entries
  can be dismissed one at a time or a file at a time, and nothing is written
  until the remaining entries are applied. What is applied is exactly what
  was previewed: an entry whose line no longer reads as it did is skipped
  and reported, never rewritten.
  """

  @behaviour VimScenic.Core.Provider

  alias VimScenic.Adapters.Finder
  alias VimScenic.Core.{Keymap, Pattern}

  defstruct root: nil,
            source: "",
            regex: nil,
            replacement: nil,
            rerun: nil,
            status: :searching,
            files: [],
            lines: 0,
            truncated: false,
            dismissed: MapSet.new(),
            outcomes: nil,
            current: nil

  @max_shown 400

  @impl true
  def init(%{root: root, regex: regex, source: source} = args) do
    state = %__MODULE__{
      root: root,
      source: source,
      regex: regex,
      replacement: args[:replacement],
      rerun: args[:rerun]
    }

    opts = [overrides: args[:overrides] || %{}, include: args[:include]]
    {state, [{:job, :search, fn -> Finder.search(root, regex, opts) end}]}
  end

  @impl true
  def title(%{replacement: nil, source: source}), do: "find: #{source}"
  def title(%{source: source}), do: "replace: #{source}"

  @impl true
  def keymap do
    Keymap.new([
      {:normal, "<CR>", {"list.action", [:activate]}},
      {:normal, "o", {"list.action", [:activate]}},
      {:normal, "dd", {"list.action", [:dismiss]}},
      {:normal, "U", {"list.action", [:restore]}},
      {:normal, "R", {"list.action", [:rerun]}},
      {:normal, "A", {"replace.apply", []}},
      {:normal, "q", {"pane.close", []}}
    ])
  end

  # ── rows ────────────────────────────────────────────────────────────────

  @impl true
  def rows(state) do
    width =
      state.files
      |> Enum.flat_map(& &1.hits)
      |> Enum.map(&(&1.line + 1))
      |> Enum.max(fn -> 1 end)
      |> Integer.digits()
      |> length()

    [header(state) | Enum.flat_map(state.files, &file_rows(state, &1, width))]
  end

  defp header(state) do
    what =
      case state.replacement do
        nil -> "Find \"#{state.source}\""
        replacement -> "Replace \"#{state.source}\" with \"#{replacement}\""
      end

    files = length(state.files)

    summary =
      case state.status do
        :searching ->
          "searching…"

        {:error, message} ->
          message

        :done when state.lines == 0 ->
          "no matches"

        :done ->
          "#{count(state.lines, "line")} in #{count(files, "file")}" <>
            if(state.truncated, do: " (more not shown)", else: "")
      end

    hint =
      cond do
        state.outcomes != nil ->
          "   " <> outcome_summary(state)

        state.replacement != nil and state.status == :done and state.lines > 0 ->
          "   A apply · dd dismiss · U restore"

        true ->
          ""
      end

    text = "#{what}   #{summary}#{hint}"
    %{id: :header, text: text, spans: [{0, String.length(what), :header}], data: nil}
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  defp outcome_summary(state) do
    values = Map.values(state.outcomes)
    applied = Enum.count(values, &(&1 == :applied))
    skipped = length(values) - applied

    "replaced #{count(applied, "line")}" <>
      if(skipped > 0, do: ", #{skipped} not applied", else: "")
  end

  defp file_rows(state, file, width) do
    entries = Enum.reject(file.hits, &hidden?(state, file, &1))

    case entries do
      [] ->
        []

      _ ->
        head = "#{file.rel} (#{length(entries)})"

        head_row = %{
          id: {:file, file.path},
          text: head,
          spans: [{0, String.length(head), :directory}],
          data: {:file, file}
        }

        [head_row | Enum.flat_map(entries, &entry_rows(state, file, &1, width))]
    end
  end

  # In a plain search a dismissed line just leaves the list.
  defp hidden?(%{replacement: nil} = state, file, hit),
    do: MapSet.member?(state.dismissed, {file.path, hit.line})

  defp hidden?(_state, _file, _hit), do: false

  defp entry_rows(%{replacement: nil}, file, hit, width) do
    prefix = "  " <> String.pad_leading(Integer.to_string(hit.line + 1), width) <> ": "
    shift = String.length(prefix)
    text = String.slice(hit.text, 0, @max_shown)
    spans = [{0, shift, :dim} | for({c, n} <- hit.matches, do: {c + shift, n, :hit})]
    [%{id: {file.path, hit.line}, text: prefix <> text, spans: spans, data: {:hit, file, hit}}]
  end

  defp entry_rows(state, file, hit, width) do
    id = {file.path, hit.line}
    dismissed? = MapSet.member?(state.dismissed, id)
    number = String.pad_leading(Integer.to_string(hit.line + 1), width)
    before_prefix = "  " <> number <> " - "
    after_prefix = "  " <> String.duplicate(" ", width) <> " + "
    shift = String.length(before_prefix)
    replaced = replace(state, hit.text)

    note =
      case state.outcomes && state.outcomes[id] do
        nil -> ""
        :applied -> "    ✓"
        {:skipped, reason} -> "    not applied: #{reason}"
        {:failed, reason} -> "    failed: #{reason}"
      end

    if dismissed? do
      [
        %{
          id: id,
          text: before_prefix <> String.slice(hit.text, 0, @max_shown) <> "    (dismissed)",
          spans: [{0, 2_000, :strike}],
          bg: :dismissed,
          data: {:hit, file, hit}
        }
      ]
    else
      [
        %{
          id: id,
          text: before_prefix <> String.slice(hit.text, 0, @max_shown),
          spans: [{0, shift, :del} | for({c, n} <- hit.matches, do: {c + shift, n, :hit})],
          bg: :removed,
          data: {:hit, file, hit}
        },
        %{
          id: {:after, file.path, hit.line},
          text: after_prefix <> String.slice(replaced, 0, @max_shown) <> note,
          spans: [{0, shift, :add}],
          bg: :added,
          data: {:hit, file, hit}
        }
      ]
    end
  end

  defp replace(state, line) do
    Regex.replace(state.regex, line, Pattern.replacement(state.replacement))
  end

  # ── messages ────────────────────────────────────────────────────────────

  @impl true
  def handle({:job, :search, %{files: files, lines: lines, truncated: truncated}}, _row, state) do
    {%{state | status: :done, files: files, lines: lines, truncated: truncated}, []}
  end

  def handle({:job, :search, {:error, reason}}, _row, state) do
    {%{state | status: {:error, "search failed: #{inspect(reason)}"}}, []}
  end

  def handle(:activate, %{data: {:hit, file, hit}}, state) do
    {%{state | current: {file.path, hit.line}}, [open(file, hit)]}
  end

  def handle(:activate, %{data: {:file, file}}, state) do
    case Enum.reject(file.hits, &MapSet.member?(state.dismissed, {file.path, &1.line})) do
      [hit | _] -> {%{state | current: {file.path, hit.line}}, [open(file, hit)]}
      [] -> {state, []}
    end
  end

  def handle(:dismiss, %{data: {:hit, file, hit}}, state) when state.outcomes == nil do
    {%{state | dismissed: MapSet.put(state.dismissed, {file.path, hit.line})}, []}
  end

  def handle(:dismiss, %{data: {:file, file}}, state) when state.outcomes == nil do
    ids = for hit <- file.hits, do: {file.path, hit.line}
    {%{state | dismissed: MapSet.union(state.dismissed, MapSet.new(ids))}, []}
  end

  def handle(:restore, _row, state) when state.outcomes == nil,
    do: {%{state | dismissed: MapSet.new()}, []}

  def handle(:rerun, _row, %{rerun: {command, arg}} = state),
    do: {state, [{:command, command, %{arg: arg}}]}

  # Next or previous entry from the current one, wrapping round.
  def handle({:step, step}, _row, state) do
    entries =
      for file <- state.files,
          hit <- file.hits,
          not MapSet.member?(state.dismissed, {file.path, hit.line}),
          do: {file, hit}

    case entries do
      [] ->
        {state, [{:error, "No search results"}]}

      _ ->
        index =
          Enum.find_index(entries, fn {file, hit} -> {file.path, hit.line} == state.current end)

        next =
          if index,
            do: Integer.mod(index + step, length(entries)),
            else: if(step > 0, do: 0, else: length(entries) - 1)

        {file, hit} = Enum.at(entries, next)
        id = {file.path, hit.line}

        effects = [
          {:select, id},
          open(file, hit),
          {:message, "(#{next + 1} of #{length(entries)}) #{file.rel}"}
        ]

        {%{state | current: id}, effects}
    end
  end

  # The replacements to make, frozen: everything not dismissed.
  def handle(:plan, _row, %{replacement: replacement} = state)
      when replacement != nil and state.outcomes == nil do
    plan =
      for file <- state.files,
          entries =
            for(
              hit <- file.hits,
              not MapSet.member?(state.dismissed, {file.path, hit.line}),
              do: %{line: hit.line, before: hit.text, after: replace(state, hit.text)}
            ),
          entries != [],
          do: %{path: file.path, rel: file.rel, entries: entries}

    {state, [{:plan, plan}]}
  end

  def handle(:plan, _row, state), do: {state, [{:plan, nil}]}

  def handle({:applied, outcomes}, _row, state), do: {%{state | outcomes: outcomes}, []}
  def handle(_message, _row, state), do: {state, []}

  defp open(file, hit) do
    [{col, _} | _] = hit.matches
    {:open, file.path, cursor: {hit.line, col}}
  end
end
