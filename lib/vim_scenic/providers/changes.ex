defmodule VimScenic.Providers.Changes do
  @moduledoc """
  The files that differ from a base commit, as a tree.

  This is the differ's file list: what a pull request against the base would
  touch, including work that is not committed yet. Each file is marked added
  (`A`), modified (`M`), deleted (`D`) or renamed (`R`). Enter on a file
  opens it side by side with its base version.
  """

  @behaviour VimScenic.Core.Provider

  alias VimScenic.Adapters.Git
  alias VimScenic.Core.Keymap

  defstruct root: nil, base: nil, status: :loading, changes: [], collapsed: MapSet.new()

  @impl true
  def init(%{root: root, base: base}) do
    {%__MODULE__{root: root, base: base}, [load(root, base)]}
  end

  defp load(root, base), do: {:job, :changes, fn -> Git.changes(root, base.sha) end}

  @impl true
  def title(state), do: "changes vs #{state.base.label}"

  @impl true
  def keymap do
    Keymap.new([
      {:normal, "<CR>", {"list.action", [:activate]}},
      {:normal, "o", {"list.action", [:activate]}},
      {:normal, "l", {"list.action", [:expand]}},
      {:normal, "h", {"list.action", [:collapse]}},
      {:normal, "R", {"list.action", [:refresh]}},
      {:normal, "q", {"diff.close", []}}
    ])
  end

  @impl true
  def rows(state) do
    short = String.slice(state.base.sha, 0, 7)

    summary =
      case state.status do
        :loading -> "loading…"
        {:error, message} -> message
        :done when state.changes == [] -> "no changes"
        :done -> "#{length(state.changes)} changed"
      end

    head = "#{state.base.label} (#{short})  #{summary}"
    header = %{id: :header, text: head, spans: [{0, String.length(head), :header}], data: nil}
    [header | tree_rows(state, tree(state.changes), "", 0)]
  end

  # %{"lib" => {:dir, %{...}}, "mix.exs" => {:file, change}}
  defp tree(changes) do
    Enum.reduce(changes, %{}, fn change, tree -> insert(tree, Path.split(change.path), change) end)
  end

  defp insert(tree, [name], change), do: Map.put(tree, name, {:file, change})

  defp insert(tree, [dir | rest], change) do
    {:dir, sub} = Map.get(tree, dir, {:dir, %{}})
    Map.put(tree, dir, {:dir, insert(sub, rest, change)})
  end

  defp tree_rows(state, tree, prefix, depth) do
    pad = String.duplicate("  ", depth)

    tree
    |> Enum.sort_by(fn {name, node} -> {elem(node, 0) != :dir, String.downcase(name)} end)
    |> Enum.flat_map(fn
      {name, {:dir, sub}} ->
        path = prefix <> name
        open? = not MapSet.member?(state.collapsed, path)
        text = pad <> if(open?, do: "- ", else: "+ ") <> name <> "/"
        row = %{id: {:dir, path}, text: text, spans: [{0, 400, :directory}], data: {:dir, path}}
        [row | if(open?, do: tree_rows(state, sub, path <> "/", depth + 1), else: [])]

      {name, {:file, change}} ->
        {letter, class} = mark(change.status)
        from = if change.old_path, do: "  (was #{change.old_path})", else: ""
        text = pad <> letter <> " " <> name <> from
        lead = String.length(pad)

        spans =
          [{lead, 1, class}] ++
            if(from != "", do: [{lead + 2 + String.length(name), 400, :dim}], else: [])

        [%{id: {:file, change.path}, text: text, spans: spans, data: {:file, change}}]
    end)
  end

  defp mark(:added), do: {"A", :add}
  defp mark(:modified), do: {"M", :mod}
  defp mark(:deleted), do: {"D", :del}
  defp mark(:renamed), do: {"R", :mod}

  @impl true
  def handle({:job, :changes, {:ok, changes}}, _row, state),
    do: {%{state | status: :done, changes: changes}, []}

  def handle({:job, :changes, {:error, message}}, _row, state),
    do: {%{state | status: {:error, message}}, []}

  def handle(:refresh, _row, state), do: {state, [load(state.root, state.base)]}

  def handle(:activate, %{data: {:file, change}}, state), do: {state, [{:diff, change}]}
  def handle(:activate, %{data: {:dir, path}}, state), do: {toggle(state, path), []}

  def handle(:expand, %{data: {:dir, path}}, state) do
    {%{state | collapsed: MapSet.delete(state.collapsed, path)}, []}
  end

  def handle(:collapse, %{data: {:dir, path}}, state) do
    {%{state | collapsed: MapSet.put(state.collapsed, path)}, []}
  end

  def handle(:collapse, %{data: {:file, change}}, state) do
    case Path.dirname(change.path) do
      "." -> {state, []}
      dir -> {state, [{:select, {:dir, dir}}]}
    end
  end

  def handle({:neighbour, path, step}, _row, state) do
    paths = Enum.map(state.changes, & &1.path)

    case Enum.find_index(paths, &(&1 == path)) do
      nil ->
        {state, []}

      index ->
        change = Enum.at(state.changes, Integer.mod(index + step, length(paths)))
        {state, [{:select, {:file, change.path}}, {:diff, change}]}
    end
  end

  def handle(_message, _row, state), do: {state, []}

  defp toggle(state, path) do
    if MapSet.member?(state.collapsed, path) do
      %{state | collapsed: MapSet.delete(state.collapsed, path)}
    else
      %{state | collapsed: MapSet.put(state.collapsed, path)}
    end
  end
end
