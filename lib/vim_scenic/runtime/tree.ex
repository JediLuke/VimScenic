defmodule VimScenic.Runtime.Tree do
  @moduledoc """
  Commands for the file tree and for list buffers in general.

  The tree is a list buffer in the dock, so reaching it is ordinary pane
  navigation (`C-w h`) and moving in it is ordinary motion.
  """

  alias VimScenic.Runtime.{Commands, Document, Session}

  def commands do
    [
      %{name: "tree.toggle", doc: "Show or hide the file tree", ex: ~w(tree), run: &toggle/2},
      %{name: "tree.focus", doc: "Go to the file tree, opening it if needed", run: &focus/2},
      %{
        name: "tree.reveal",
        doc: "Show the current file in the tree",
        ex: ~w(reveal),
        run: &reveal/2
      },
      %{
        name: "list.action",
        doc: "Act on the row under the cursor in a list buffer",
        run: &action/2
      }
    ]
  end

  defp toggle(s, _args) do
    case tree_pane(s) do
      nil -> focus(s, %{})
      pane -> close(s, pane)
    end
  end

  defp close(s, pane) do
    case Session.close_pane(s, pane) do
      {:ok, s} -> s
      {:error, _} -> s
    end
  end

  defp focus(s, _args) do
    {s, pane} = ensure_shown(s)
    Session.focus_pane(s, pane)
  end

  defp reveal(s, _args) do
    target = Session.target_pane(s)
    path = target && elem(Session.doc_of(s, target), 1).path

    if path do
      {s, pane} = ensure_shown(s)
      {_, doc} = Session.doc_of(s, pane)
      effects = Document.provide(doc.pid, pane, {:reveal, path})
      s |> Commands.effects(effects) |> Session.focus_pane(pane)
    else
      {:error, "No file to show"}
    end
  end

  defp action(s, %{args: [action | _]}) do
    pane = Session.focus(s)
    {_, doc} = Session.doc_of(s, pane)

    if doc.kind == :list do
      Commands.effects(s, Document.provide(doc.pid, pane, action))
    else
      s
    end
  end

  defp action(s, _args), do: s

  # The pane showing the tree, when there is one.
  defp tree_pane(s) do
    tree = s.special[:tree]
    Enum.find_value(s.panes, fn {pane, %{doc: doc}} -> if doc == tree and tree != nil, do: pane end)
  end

  @doc "Put a list document in the dock, opening the dock if it is closed."
  def show_in_dock(%Session{} = s, doc) do
    case s.layout.dock do
      %{pane: pane} -> {Session.show(s, pane, doc), pane}
      nil -> Session.open_dock(s, doc)
    end
  end

  defp ensure_shown(s) do
    case tree_pane(s) do
      nil ->
        {s, doc} = ensure_doc(s)
        show_in_dock(s, doc)

      pane ->
        {s, pane}
    end
  end

  defp ensure_doc(s) do
    case s.special[:tree] do
      nil ->
        provider = {VimScenic.Providers.Tree, %{root: s.root}}
        {:ok, s, doc} = Session.start_doc(s, provider: provider, name: "tree", role: :tree)
        {%{s | special: Map.put(s.special, :tree, doc)}, doc}

      doc ->
        {s, doc}
    end
  end
end
