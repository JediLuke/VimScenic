defmodule VimScenic.Adapters.Finder do
  @moduledoc """
  Finding files in a project and matches in files.

  Inside a Git repository the file list comes from Git, so ignore rules are
  exactly Git's. Elsewhere the tree is walked, skipping `.git` and whatever
  the `.gitignore` and `.ignore` files along the way exclude.

  A search reads each file once and reports matches by line, with columns in
  graphemes. Text passed in `overrides` is searched instead of the file of
  the same path, which is how unsaved buffers are searched as they are and
  never reported twice.
  """

  alias VimScenic.Core.{Glob, Motion}

  @max_file_bytes 5_000_000
  @default_limit 10_000
  @always_skipped ~w(.git .hg .svn)

  @type hit :: %{line: non_neg_integer, text: String.t(), matches: [{non_neg_integer, pos_integer}]}
  @type file :: %{path: Path.t(), rel: String.t(), hits: [hit]}

  @doc "Every file in the project that a search should look at, relative to `root`, sorted."
  @spec files(Path.t()) :: [String.t()]
  def files(root) do
    case git_files(root) do
      {:ok, files} -> files
      :error -> root |> walk("", []) |> Enum.sort()
    end
  end

  defp git_files(root) do
    with true <- File.dir?(root),
         git when is_binary(git) <- System.find_executable("git"),
         {out, 0} <-
           VimScenic.Adapters.Command.run(
             git,
             ["ls-files", "--cached", "--others", "--exclude-standard", "-z"],
             cd: root,
             stderr_to_stdout: true
           ) do
      {:ok, out |> String.split("\0", trim: true) |> Enum.uniq() |> Enum.sort()}
    else
      _ -> :error
    end
  rescue
    _ -> :error
  end

  # `rules` is a list of `{dir_prefix, rules}`, innermost first.
  defp walk(root, rel, rules) do
    dir = Path.join(root, rel)
    rules = local_rules(dir, rel) ++ rules

    case File.ls(dir) do
      {:ok, names} ->
        Enum.flat_map(names, fn name ->
          child = if rel == "", do: name, else: rel <> "/" <> name

          case File.lstat(Path.join(root, child)) do
            {:ok, %File.Stat{type: :directory}} ->
              if name in @always_skipped or ignored?(rules, child, true),
                do: [],
                else: walk(root, child, rules)

            {:ok, %File.Stat{type: :regular}} ->
              if ignored?(rules, child, false), do: [], else: [child]

            _ ->
              []
          end
        end)

      {:error, _} ->
        []
    end
  end

  defp local_rules(dir, rel) do
    for name <- [".gitignore", ".ignore"],
        {:ok, contents} <- [File.read(Path.join(dir, name))],
        do: {rel, Glob.ignore_rules(contents)}
  end

  # The ignore file nearest the path that has anything to say about it
  # decides, as in Git: a `!rule` in a directory keeps what a rule further
  # up would have ignored.
  defp ignored?(rules, path, dir?) do
    Enum.find_value(rules, fn {prefix, rules} ->
      relative = if prefix == "", do: path, else: String.replace_prefix(path, prefix <> "/", "")
      Glob.decision(rules, relative, dir?)
    end) == :ignored
  end

  @doc """
  Search the project.

  Options: `:overrides` (`%{absolute_path => text}`), `:limit` (matching
  lines, default #{@default_limit}), `:include` (a glob: without a slash it
  is matched against the file's name, with one against its path from the
  root).

  Returns `%{files: [file], lines: count, truncated: boolean}`.
  """
  @spec search(Path.t(), Regex.t(), keyword) :: %{
          files: [file],
          lines: non_neg_integer,
          truncated: boolean
        }
  def search(root, %Regex{} = regex, opts \\ []) do
    overrides = Keyword.get(opts, :overrides, %{})
    limit = Keyword.get(opts, :limit, @default_limit)
    # A glob with no slash in it is about the file's name, in whatever
    # directory: `*.ex` finds `lib/a.ex`. With a slash it is a path from
    # the project root, as in an ignore file.
    include =
      case opts[:include] do
        nil -> nil
        glob -> Glob.compile(if String.contains?(glob, "/"), do: glob, else: "**/" <> glob)
      end

    # an unsaved buffer is searched even when its file is new or ignored
    extra =
      for {path, _} <- overrides,
          String.starts_with?(path, root <> "/"),
          do: Path.relative_to(path, root)

    candidates =
      (files(root) ++ extra)
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.filter(&(include == nil or Regex.match?(include, &1)))

    candidates
    |> Task.async_stream(
      fn rel ->
        path = Path.join(root, rel)
        %{path: path, rel: rel, hits: search_file(path, regex, overrides)}
      end,
      max_concurrency: System.schedulers_online(),
      ordered: true,
      timeout: 60_000
    )
    |> Enum.reduce_while(%{files: [], lines: 0, truncated: false}, fn
      {:ok, %{hits: []}}, acc ->
        {:cont, acc}

      {:ok, file}, acc ->
        room = limit - acc.lines

        if length(file.hits) >= room do
          file = %{file | hits: Enum.take(file.hits, room)}
          {:halt, %{acc | files: [file | acc.files], lines: limit, truncated: true}}
        else
          {:cont, %{acc | files: [file | acc.files], lines: acc.lines + length(file.hits)}}
        end

      _, acc ->
        {:cont, acc}
    end)
    |> Map.update!(:files, &Enum.reverse/1)
  end

  defp search_file(path, regex, overrides) do
    case text_of(path, overrides) do
      nil -> []
      text -> hits(text, regex)
    end
  end

  @doc "The matching lines of a text."
  @spec hits(String.t(), Regex.t()) :: [hit]
  def hits(text, regex) do
    text
    |> String.split(~r/\r?\n/)
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, index} ->
      case Motion.matches(regex, line) do
        [] -> []
        matches -> [%{line: index, text: line, matches: matches}]
      end
    end)
  end

  # The text to search for a path, or nil when the file is not text.
  defp text_of(path, overrides) do
    case overrides do
      %{^path => text} ->
        text

      _ ->
        with {:ok, %File.Stat{size: size}} when size <= @max_file_bytes <- File.stat(path),
             {:ok, binary} <- File.read(path),
             false <- binary?(binary),
             true <- String.valid?(binary) do
          binary
        else
          _ -> nil
        end
    end
  end

  defp binary?(binary),
    do: binary |> binary_part(0, min(byte_size(binary), 4096)) |> String.contains?(<<0>>)
end
