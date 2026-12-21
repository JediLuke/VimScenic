defmodule VimScenic.Runtime.Search do
  @moduledoc """
  Commands for project-wide find and replace.

  `:grep pattern` lists every matching line in a results buffer. `:replace
  pattern replacement` lists them with the line as it would become; dismiss
  what should stay (`dd`), then apply the rest (`A` or `:apply`). Files that
  are open change through their buffer, as one undo step each; the others
  are rewritten on disk.

  Flags, before the pattern: `-F` literal text, `-i` ignore case, `-s` match
  case, `-w` whole words, `-g GLOB` only files matching the glob.
  """

  alias VimScenic.Adapters.Files
  alias VimScenic.Core.{Edit, Ex, Pattern, Text}
  alias VimScenic.Runtime.{Commands, Document, Session}

  def commands do
    [
      %{
        name: "project.grep",
        doc: "Find a pattern in every file of the project",
        ex: ~w(grep gr vimgrep),
        arg: "pattern",
        run: &grep/2
      },
      %{
        name: "project.replace",
        doc: "Replace a pattern across the project, with a review first",
        ex: ~w(replace),
        arg: "pattern replacement",
        run: &replace/2
      },
      %{
        name: "replace.apply",
        doc: "Apply the replacements that have not been dismissed",
        ex: ~w(apply),
        run: &apply_plan/2
      },
      %{
        name: "search.next_result",
        doc: "Go to the next search result",
        ex: ~w(cn cnext),
        run: &step(&1, &2, 1)
      },
      %{
        name: "search.previous_result",
        doc: "Go to the previous search result",
        ex: ~w(cp cprevious cN cNext),
        run: &step(&1, &2, -1)
      },
      %{
        name: "search.results",
        doc: "Show the search results again",
        ex: ~w(copen cw),
        run: &reopen/2
      }
    ]
  end

  # ── starting a search ───────────────────────────────────────────────────

  @grep_usage "Usage: grep [-F] [-i] [-s] [-w] [-g GLOB] pattern"

  defp grep(_s, %{arg: ""}), do: {:error, @grep_usage}

  defp grep(s, %{arg: arg}) do
    case flags(arg) do
      # flags and nothing to look for
      {_flags, ""} ->
        {:error, @grep_usage}

      {flags, pattern} ->
        with {:ok, regex} <- compile(pattern, flags) do
          start(s, %{
            source: pattern,
            regex: regex,
            include: flags[:glob],
            rerun: {"project.grep", arg}
          })
        end
    end
  end

  defp replace(s, %{arg: arg}) do
    {flags, rest} = flags(arg)

    parsed =
      case {rest, delimited(rest)} do
        {"", _} ->
          :error

        {_, {pattern, replacement}} ->
          {pattern, replacement}

        _ ->
          case Ex.words(rest) do
            [pattern] -> {pattern, ""}
            [pattern, replacement] -> {pattern, replacement}
            _ -> :error
          end
      end

    with {pattern, replacement} <- parsed,
         {:ok, regex} <- compile(pattern, flags) do
      # a literal search takes its replacement literally too
      replacement =
        if flags[:literal],
          do: String.replace(replacement, ["\\", "&"], &("\\" <> &1)),
          else: replacement

      start(s, %{
        source: pattern,
        regex: regex,
        replacement: replacement,
        include: flags[:glob],
        rerun: {"project.replace", arg}
      })
    else
      :error ->
        {:error,
         "Usage: replace [-F] [-i] [-s] [-w] [-g GLOB] pattern replacement   (quote either to include spaces, or write /pattern/replacement/)"}

      {:error, message} ->
        {:error, message}
    end
  end

  # `/pattern/replacement/`, with the closing slash. Only a slash delimits,
  # and only this exact shape counts: a pattern is free to begin with a
  # bracket, a dot or a caret, and two paths (`/usr/bin /opt/bin`) are two
  # words, not fields.
  defp delimited("/" <> _ = text) do
    case Ex.fields(text) do
      [pattern, replacement, flags] when pattern != "" ->
        if flags =~ ~r/^[a-z]*$/, do: {pattern, replacement}

      _ ->
        nil
    end
  end

  defp delimited(_text), do: nil

  defp flags(arg), do: take_flags(String.trim_leading(arg), %{})

  defp take_flags("-F " <> rest, acc),
    do: take_flags(String.trim_leading(rest), Map.put(acc, :literal, true))

  defp take_flags("-i " <> rest, acc),
    do: take_flags(String.trim_leading(rest), Map.put(acc, :case, :insensitive))

  defp take_flags("-s " <> rest, acc),
    do: take_flags(String.trim_leading(rest), Map.put(acc, :case, :sensitive))

  defp take_flags("-w " <> rest, acc),
    do: take_flags(String.trim_leading(rest), Map.put(acc, :word, true))

  defp take_flags("-g " <> rest, acc) do
    case String.split(String.trim_leading(rest), ~r/\s+/, parts: 2) do
      [glob, rest] -> take_flags(rest, Map.put(acc, :glob, glob))
      [glob] -> {Map.put(acc, :glob, glob), ""}
    end
  end

  defp take_flags(rest, acc), do: {acc, rest}

  defp compile(pattern, flags) do
    source = if flags[:literal], do: Regex.escape(pattern), else: pattern
    source = if flags[:word], do: "\\b(?:" <> source <> ")\\b", else: source
    Pattern.compile(source, case: flags[:case] || :smart)
  end

  defp start(s, args) do
    s = Session.leave_mode(s)

    # unsaved buffers are searched as they are, not as they are on disk
    overrides =
      for doc <- Session.documents(s), doc.kind == :file, doc.dirty, into: %{} do
        {doc.path, Document.contents(s.docs[doc.id].pid)}
      end

    old = s.special[:search]
    pane = old && pane_showing(s, old)
    provider = {VimScenic.Providers.Search, Map.merge(args, %{root: s.root, overrides: overrides})}
    {:ok, s, doc} = Session.start_doc(s, provider: provider, name: "search", role: :search)
    s = %{s | special: Map.put(s.special, :search, doc)}

    s =
      cond do
        pane ->
          Session.show(s, pane, doc)

        true ->
          target = Session.target_pane(s) || Session.focus(s)

          case Session.split(s, :column, pane: target, doc: doc, ratio: 0.62) do
            {:ok, s} -> s
            {:error, _} -> Session.show(s, target, doc)
          end
      end

    s = if old && pane_showing(s, old) == nil, do: Session.drop_doc(s, old), else: s
    Session.focus_pane(s, pane_showing(s, doc))
  end

  defp pane_showing(s, doc) do
    Enum.find_value(s.panes, fn {pane, record} -> if record.doc == doc, do: pane end)
  end

  defp reopen(s, _args) do
    case s.special[:search] do
      nil ->
        {:error, "No search results"}

      doc ->
        case pane_showing(s, doc) do
          nil ->
            target = Session.target_pane(s) || Session.focus(s)
            with {:ok, s} <- Session.split(s, :column, pane: target, doc: doc, ratio: 0.62), do: s

          pane ->
            Session.focus_pane(s, pane)
        end
    end
  end

  defp step(s, _args, step) do
    case s.special[:search] do
      nil -> {:error, "No search results"}
      doc -> Commands.effects(s, Document.provide(s.docs[doc].pid, nil, {:step, step}))
    end
  end

  # ── applying a replace ──────────────────────────────────────────────────

  defp apply_plan(s, _args) do
    with doc when doc != nil <- s.special[:search],
         pid = s.docs[doc].pid,
         [{:plan, plan}] when is_list(plan) and plan != [] <- Document.provide(pid, nil, :plan) do
      {s, outcomes} = Enum.reduce(plan, {s, %{}}, &apply_file/2)
      Document.provide(pid, nil, {:applied, outcomes})

      applied = Enum.count(outcomes, fn {_, outcome} -> outcome == :applied end)

      files =
        outcomes
        |> Enum.filter(fn {_, o} -> o == :applied end)
        |> Enum.map(fn {{path, _}, _} -> path end)
        |> Enum.uniq()
        |> length()

      missed = map_size(outcomes) - applied
      note = if missed > 0, do: "; #{missed} not applied (see the results)", else: ""
      Session.info(s, "Replaced #{count(applied, "line")} in #{count(files, "file")}#{note}")
    else
      _ -> {:error, "Nothing to apply"}
    end
  end

  defp count(1, noun), do: "1 #{noun}"
  defp count(n, noun), do: "#{n} #{noun}s"

  defp apply_file(%{path: path, entries: entries}, {s, outcomes}) do
    results =
      case Enum.find(s.docs, fn {_, doc} -> doc.path == path end) do
        {_id, doc} -> apply_to_buffer(doc.pid, entries)
        nil -> apply_to_disk(path, entries)
      end

    outcomes =
      Enum.reduce(results, outcomes, fn {line, outcome}, acc ->
        Map.put(acc, {path, line}, outcome)
      end)

    s = Enum.reduce(Map.keys(s.docs), s, &VimScenic.Runtime.Diff.changed(&2, &1))
    {s, outcomes}
  end

  # A file that is open changes through its buffer, so the change can be undone.
  defp apply_to_buffer(pid, entries) do
    {ready, stale} =
      Enum.split_with(entries, fn entry -> Document.lines(pid, entry.line, 1) == [entry.before] end)

    edits = for e <- ready, do: Edit.new({e.line, 0}, {e.line, String.length(e.before)}, e.after)

    applied =
      case edits do
        [] -> :ok
        _ -> Document.edit(pid, edits)
      end

    for(
      e <- ready,
      do: {e.line, if(applied == :ok, do: :applied, else: {:failed, to_string(elem(applied, 1))})}
    ) ++
      for(e <- stale, do: {e.line, {:skipped, "the line changed"}})
  end

  defp apply_to_disk(path, entries) do
    with {:ok, binary, _stamp} <- Files.read(path),
         true <- String.valid?(binary) do
      {text, format} = Text.from_string(binary)

      {text, results} =
        Enum.reduce(entries, {text, []}, fn entry, {text, results} ->
          if Text.line(text, entry.line) == entry.before do
            {Text.replace_lines(text, entry.line, 1, [entry.after]),
             [{entry.line, :applied} | results]}
          else
            {text, [{entry.line, {:skipped, "the line changed"}} | results]}
          end
        end)

      if Enum.any?(results, fn {_, outcome} -> outcome == :applied end) do
        case Files.write(path, Text.to_iodata(text, format)) do
          {:ok, _} ->
            results

          {:error, reason} ->
            for {line, outcome} <- results,
                do:
                  {line,
                   if(outcome == :applied, do: {:failed, Files.explain(reason)}, else: outcome)}
        end
      else
        results
      end
    else
      {:error, reason} -> for e <- entries, do: {e.line, {:failed, Files.explain(reason)}}
      false -> for e <- entries, do: {e.line, {:failed, "not a text file"}}
    end
  end
end
