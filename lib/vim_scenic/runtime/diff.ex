defmodule VimScenic.Runtime.Diff do
  @moduledoc """
  The differ: a branch review inside the editor.

  `:Changes` compares the working tree with a base commit; with no argument the
  base is where the current branch left the default branch, so the list is
  what a pull request would contain plus whatever is not committed yet. The
  changed files appear as a tree in the dock. Opening one shows two panes:
  the base version on the left, read-only, and the working copy on the
  right, editable.

  The two panes are aligned with filler rows and scroll together. The
  comparison is against the text in the buffer, not the file on disk, so it
  follows edits as they are made.

  Nothing here changes the repository.
  """

  alias VimScenic.Adapters.Git
  alias VimScenic.Core.{Diff, Layout}
  alias VimScenic.Runtime.{Commands, Document, Session, Tree}

  @max_lines 40_000

  def commands do
    [
      %{
        name: "diff.open",
        doc:
          "Compare the working tree with a base commit; default is where this branch left the main branch",
        ex: ~w(Changes),
        run: &open/2
      },
      %{name: "diff.close", doc: "Leave the differ", ex: ~w(diffoff), run: &close/2},
      %{name: "diff.toggle", doc: "Open the differ, or leave it", run: &toggle/2},
      %{name: "diff.next_hunk", doc: "Go to the next change in the file", run: &hunk(&1, &2, 1)},
      %{
        name: "diff.previous_hunk",
        doc: "Go to the previous change in the file",
        run: &hunk(&1, &2, -1)
      },
      %{name: "diff.next_file", doc: "Compare the next changed file", run: &file(&1, &2, 1)},
      %{
        name: "diff.previous_file",
        doc: "Compare the previous changed file",
        run: &file(&1, &2, -1)
      }
    ]
  end

  # ── the changed-files list ──────────────────────────────────────────────

  defp open(s, args) do
    ref = if args.arg == "", do: nil, else: args.arg

    with {:ok, base} <- Git.base(s.root, ref) do
      s = if s.diff, do: close(s, args), else: s
      provider = {VimScenic.Providers.Changes, %{root: s.root, base: base}}

      {:ok, s, list} =
        Session.start_doc(s, provider: provider, name: "changes", role: :changes, transient: true)

      {s, pane} = Tree.show_in_dock(Session.leave_mode(s), list)

      %{s | diff: %{base: base, list: list, view: nil}}
      |> Session.focus_pane(pane)
      |> Session.info("Comparing with #{base.label} (#{String.slice(base.sha, 0, 7)})")
    end
  end

  defp toggle(%Session{diff: nil} = s, args), do: open(s, args)
  defp toggle(s, args), do: close(s, args)

  defp close(%Session{diff: nil} = s, _args), do: s

  defp close(%Session{diff: diff} = s, _args) do
    s = Session.leave_mode(s)

    s =
      case live_view(s) do
        nil ->
          s

        view ->
          Document.set_decor(pid(s, view.right_doc), view.right, %{})

          case Session.close_pane(s, view.left) do
            {:ok, s} -> s
            {:error, _} -> s
          end
      end

    s =
      case Enum.find(s.panes, fn {_, record} -> record.doc == diff.list end) do
        {pane, _} -> elem(Session.close_pane(s, pane), 1)
        nil -> s
      end

    %{Session.drop_doc(s, diff.list) | diff: nil}
  end

  # ── opening one file side by side ───────────────────────────────────────

  @doc "Show a changed file beside its base version."
  def open_entry(%Session{diff: nil} = s, _change), do: s

  def open_entry(%Session{diff: diff} = s, change) do
    label = "#{diff.base.label} #{String.slice(diff.base.sha, 0, 7)}"

    base_text =
      case change.status do
        :added ->
          ""

        _ ->
          case Git.show(s.root, diff.base.sha, change.old_path || change.path) do
            {:ok, text} -> if String.valid?(text), do: text, else: "(binary file)"
            {:error, message} -> "(#{message})"
          end
      end

    left_name = "#{change.old_path || change.path} @ #{label}"
    {:ok, s, left_doc} = Session.scratch(s, base_text, left_name, read_only: true, transient: true)

    right =
      if change.status == :deleted do
        Session.scratch(s, "", "#{change.path} (deleted)", read_only: true, transient: true)
      else
        Session.file_doc(s, change.path)
      end

    case right do
      {:ok, s, right_doc} ->
        {s, left, right} = place(Session.leave_mode(s), left_doc, right_doc)

        view = %{
          left: left,
          right: right,
          left_doc: left_doc,
          right_doc: right_doc,
          change: change,
          align: nil,
          revision: nil,
          synced: nil
        }

        %{s | diff: %{s.diff | view: view}}
        |> refresh()
        |> Session.focus_pane(right)
        |> first_hunk()

      {:error, message} ->
        Session.error(Session.drop_doc(s, left_doc), "#{change.path}: #{message}")
    end
  end

  # Reuse the two panes of the comparison that is open; otherwise turn the
  # pane files open into into the base side and split it for the working copy.
  defp place(s, left_doc, right_doc) do
    case live_panes(s) do
      {left, right} ->
        {s |> Session.show(left, left_doc) |> Session.show(right, right_doc), left, right}

      nil ->
        target = Session.target_pane(s) || hd(Layout.main_panes(s.layout))
        s = Session.show(s, target, left_doc)

        case Session.split(s, :row, pane: target, doc: right_doc) do
          {:ok, s} -> {s, target, Session.focus(s)}
          {:error, _} -> {Session.show(s, target, right_doc), target, target}
        end
    end
  end

  defp first_hunk(
         %Session{diff: %{view: %{align: %{hunks: [%{right: line} | _]}, right: right}}} = s
       ) do
    elem(Session.buf(s, {:goto, {line, 0}, :center}, pane: right), 1)
  end

  defp first_hunk(s), do: s

  # The comparison panes, while both still exist.
  defp live_panes(%Session{diff: %{view: %{left: left, right: right}}} = s) do
    if left != right and Layout.member?(s.layout, left) and Layout.member?(s.layout, right),
      do: {left, right}
  end

  defp live_panes(_s), do: nil

  # The comparison, while its panes still show its two documents.
  defp live_view(%Session{diff: %{view: %{} = view}} = s) do
    showing? = fn pane, doc -> match?(%{doc: ^doc}, s.panes[pane]) end
    if showing?.(view.left, view.left_doc) and showing?.(view.right, view.right_doc), do: view
  end

  defp live_view(_s), do: nil

  defp pid(s, doc), do: s.docs[doc].pid

  # ── keeping the comparison current ──────────────────────────────────────

  @doc "Recompute the alignment from the two buffers as they are now."
  def refresh(%Session{} = s) do
    case live_view(s) do
      nil ->
        s

      view ->
        left = pid(s, view.left_doc)
        right = pid(s, view.right_doc)
        left_info = Document.info(left)
        right_info = Document.info(right)

        align =
          if left_info.lines > @max_lines or right_info.lines > @max_lines do
            %{left: %{fill: %{}, line_bg: %{}}, right: %{fill: %{}, line_bg: %{}}, hunks: []}
          else
            # A file that was added has no lines on the base side, and one
            # that was deleted has none on the working side. (Their buffers
            # hold one empty line, which is not a line of the file.)
            Diff.align(
              if(view.change.status == :added,
                do: [],
                else: Document.lines(left, 0, left_info.lines)
              ),
              if(view.change.status == :deleted,
                do: [],
                else: Document.lines(right, 0, right_info.lines)
              )
            )
          end

        Document.set_decor(left, view.left, Map.put(align.left, :label, "base"))
        Document.set_decor(right, view.right, Map.put(align.right, :label, hunks_label(align)))
        put_in(s.diff.view, %{view | align: align, revision: right_info.revision})
    end
  end

  defp hunks_label(%{hunks: []}), do: "no changes"
  defp hunks_label(%{hunks: [_]}), do: "1 change"
  defp hunks_label(%{hunks: hunks}), do: "#{length(hunks)} changes"

  @doc """
  Called after every buffer command. In a comparison pane it realigns after
  an edit and moves the other pane to the same row.
  """
  def after_command(%Session{diff: %{view: %{left: left, right: right}}} = s, pane, summary)
      when pane in [left, right] do
    case live_view(s) do
      nil ->
        s

      view ->
        edited? = pane == right and summary.revision != view.revision
        s = if edited?, do: refresh(s), else: s
        view = s.diff.view

        {doc, other, other_doc} =
          if pane == left,
            do: {view.left_doc, right, view.right_doc},
            else: {view.right_doc, left, view.left_doc}

        row = if edited?, do: Document.view(pid(s, doc), pane).top_row, else: summary.top_row

        if row != view.synced or edited? do
          Document.command(pid(s, other_doc), other, {:scroll_to_row, row})
          put_in(s.diff.view.synced, row)
        else
          s
        end
    end
  end

  def after_command(s, _pane, _summary), do: s

  @doc "A document was saved or reloaded: the list of changes may differ, and so may the comparison."
  def changed(%Session{diff: nil} = s, _doc), do: s

  def changed(%Session{diff: diff} = s, doc) do
    if is_map_key(s.docs, diff.list), do: Document.provide(pid(s, diff.list), nil, :refresh)
    if diff.view && diff.view.right_doc == doc, do: refresh(s), else: s
  end

  # ── moving through changes ──────────────────────────────────────────────

  defp hunk(s, _args, step) do
    pane = Session.focus(s)

    case live_view(s) do
      %{left: left, right: right, align: align} when pane in [left, right] and align != nil ->
        side = if pane == left, do: :left, else: :right
        {line, _} = Document.view(elem(Session.doc_of(s, pane), 1).pid, pane).cursor

        case Diff.next_hunk(align, side, line, step) do
          nil -> {:error, "No more changes"}
          target -> elem(Session.buf(s, {:goto, {target, 0}, :center}), 1)
        end

      _ ->
        {:error, "Not in a comparison (use :Changes)"}
    end
  end

  defp file(%Session{diff: %{view: %{change: change}, list: list}} = s, _args, step) do
    Commands.effects(s, Document.provide(pid(s, list), nil, {:neighbour, change.path, step}))
  end

  defp file(_s, _args, _step), do: {:error, "Not in a comparison (use :Changes)"}
end
