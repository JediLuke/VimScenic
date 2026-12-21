defmodule VimScenic.Providers.Tree do
  @moduledoc """
  The file tree.

  Directories are read when they are opened, never before, and a directory
  that is closed (or hidden inside a closed one) is not looked at again until
  it is opened. Open directories are checked every couple of seconds by
  their modification time, which changes when an entry is added, removed or
  renamed, so the tree follows the disk without re-listing everything.

  Rows are identified by path, so the cursor stays on the same file when the
  rows around it change.
  """

  @behaviour VimScenic.Core.Provider

  alias VimScenic.Adapters.Files
  alias VimScenic.Core.Keymap

  @poll_ms 2_000
  @max_entries 2_000

  defstruct root: nil, expanded: MapSet.new(), dirs: %{}, hidden: false

  @impl true
  def init(%{root: root}) do
    state = load(%__MODULE__{root: root, expanded: MapSet.new([root])}, root)
    {state, [{:after, @poll_ms, :poll}]}
  end

  @impl true
  def title(state), do: Path.basename(state.root) <> "/"

  @impl true
  def keymap do
    Keymap.new([
      {:normal, "<CR>", {"list.action", [:activate]}},
      {:normal, "o", {"list.action", [:activate]}},
      {:normal, "l", {"list.action", [:expand]}},
      {:normal, "<Right>", {"list.action", [:expand]}},
      {:normal, "h", {"list.action", [:collapse]}},
      {:normal, "<Left>", {"list.action", [:collapse]}},
      {:normal, "R", {"list.action", [:refresh]}},
      {:normal, "H", {"list.action", [:toggle_hidden]}},
      {:normal, "q", {"tree.toggle", []}}
    ])
  end

  @impl true
  def rows(state) do
    open? = MapSet.member?(state.expanded, state.root)
    root = %{name: Path.basename(state.root), path: state.root, kind: :dir}
    [row(root, 0, open?) | if(open?, do: children(state, state.root, 1), else: [])]
  end

  defp children(state, dir, depth) do
    pad = String.duplicate("  ", depth)

    case state.dirs[dir] do
      nil ->
        []

      %{error: error} when error != nil ->
        [
          %{
            id: {:note, dir},
            text: pad <> "  (" <> error <> ")",
            spans: [{0, 400, :dim}],
            data: nil
          }
        ]

      %{entries: entries, more: more} ->
        shown =
          entries
          |> Enum.filter(&(state.hidden or not String.starts_with?(&1.name, ".")))
          |> Enum.flat_map(fn entry ->
            open? = entry.kind == :dir and MapSet.member?(state.expanded, entry.path)

            [
              row(entry, depth, open?)
              | if(open?, do: children(state, entry.path, depth + 1), else: [])
            ]
          end)

        if more > 0 do
          shown ++
            [
              %{
                id: {:more, dir},
                text: pad <> "  … #{more} more",
                spans: [{0, 400, :dim}],
                data: nil
              }
            ]
        else
          shown
        end
    end
  end

  defp row(entry, depth, open?) do
    pad = String.duplicate("  ", depth)

    {text, spans} =
      case entry.kind do
        :dir ->
          {pad <> if(open?, do: "- ", else: "+ ") <> entry.name <> "/", [{0, 400, :directory}]}

        :link ->
          {pad <> "  " <> entry.name <> "@", [{0, 400, :atom}]}

        :file ->
          {pad <> "  " <> entry.name, []}
      end

    %{id: entry.path, text: text, spans: spans, data: %{path: entry.path, kind: entry.kind}}
  end

  @impl true
  def handle(:activate, %{data: %{kind: :dir, path: path}}, state), do: {toggle(state, path), []}

  def handle(:activate, %{data: %{kind: :file, path: path}}, state),
    do: {state, [{:open, path, []}]}

  def handle(:expand, %{data: %{kind: :dir, path: path}}, state) do
    if MapSet.member?(state.expanded, path) do
      case children(state, path, 0) do
        [%{id: first} | _] -> {state, [{:select, first}]}
        [] -> {state, []}
      end
    else
      {toggle(state, path), []}
    end
  end

  def handle(:collapse, %{data: %{path: path, kind: kind}}, state) do
    cond do
      kind == :dir and MapSet.member?(state.expanded, path) -> {toggle(state, path), []}
      path == state.root -> {state, []}
      true -> {state, [{:select, Path.dirname(path)}]}
    end
  end

  def handle(:refresh, _row, state), do: {reload(state, fn _dir, _entry -> true end), []}
  def handle(:toggle_hidden, _row, state), do: {%{state | hidden: not state.hidden}, []}

  def handle(:poll, _row, state) do
    now = System.os_time(:second)

    # Modification times have one-second resolution, so a directory touched
    # in the last few seconds is listed again even if its time looks the same.
    state =
      reload(state, fn dir, entry ->
        stamp = stamp(dir)
        stamp != entry.stamp or (is_integer(stamp) and now - stamp <= 3)
      end)

    {state, [{:after, @poll_ms, :poll}]}
  end

  # Open every directory between the root and the path, then point at it.
  def handle({:reveal, path}, _row, state) do
    if String.starts_with?(path, state.root <> "/") do
      parts = path |> Path.relative_to(state.root) |> Path.split() |> Enum.drop(-1)
      dirs = Enum.scan(parts, state.root, &Path.join(&2, &1))

      hidden =
        state.hidden or
          Enum.any?(Path.split(Path.relative_to(path, state.root)), &String.starts_with?(&1, "."))

      state =
        Enum.reduce([state.root | dirs], %{state | hidden: hidden}, fn dir, state ->
          state = %{state | expanded: MapSet.put(state.expanded, dir)}
          if is_map_key(state.dirs, dir), do: state, else: load(state, dir)
        end)

      {state, [{:select, path}]}
    else
      {state, [{:error, "#{Path.basename(path)} is not under #{state.root}"}]}
    end
  end

  def handle(_message, _row, state), do: {state, []}

  defp toggle(state, path) do
    if MapSet.member?(state.expanded, path) do
      %{state | expanded: MapSet.delete(state.expanded, path)}
    else
      load(%{state | expanded: MapSet.put(state.expanded, path)}, path)
    end
  end

  # Re-read the open directories that are on screen and pass `changed?`.
  defp reload(state, changed?) do
    Enum.reduce(visible_dirs(state, state.root), state, fn dir, state ->
      case state.dirs[dir] do
        nil -> load(state, dir)
        entry -> if changed?.(dir, entry), do: load(state, dir), else: state
      end
    end)
  end

  defp visible_dirs(state, dir) do
    if MapSet.member?(state.expanded, dir) do
      nested =
        for %{kind: :dir, path: path} <- (state.dirs[dir] || %{entries: []}).entries,
            found <- visible_dirs(state, path),
            do: found

      [dir | nested]
    else
      []
    end
  end

  defp load(state, dir) do
    listing =
      case File.ls(dir) do
        {:ok, names} ->
          entries =
            names
            |> Enum.sort()
            |> Enum.take(@max_entries)
            |> Enum.map(&%{name: &1, path: Path.join(dir, &1), kind: kind(Path.join(dir, &1))})
            |> Enum.sort_by(&{&1.kind != :dir, String.downcase(&1.name)})

          %{
            stamp: stamp(dir),
            entries: entries,
            error: nil,
            more: max(length(names) - @max_entries, 0)
          }

        {:error, reason} ->
          %{stamp: stamp(dir), entries: [], error: Files.explain(reason), more: 0}
      end

    %{state | dirs: Map.put(state.dirs, dir, listing)}
  end

  # A link to a directory is shown but not opened: following links is how a
  # tree walks in circles.
  defp kind(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :directory}} -> :dir
      {:ok, %File.Stat{type: :symlink}} -> if File.dir?(path), do: :link, else: :file
      _ -> :file
    end
  end

  defp stamp(dir) do
    case File.stat(dir, time: :posix) do
      {:ok, %File.Stat{mtime: mtime}} -> mtime
      _ -> nil
    end
  end
end
