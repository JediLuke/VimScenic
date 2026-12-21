defmodule VimScenic.TestHelpers.Project do
  @moduledoc "Throwaway project directories for spex."

  @created {__MODULE__, :created}

  @doc "Create a directory holding `files` (`%{relative_path => contents}`)."
  def create(files \\ %{}) do
    dir = Path.join(System.tmp_dir!(), "vsc_spex_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    :persistent_term.put(@created, [dir | :persistent_term.get(@created, [])])

    for {path, contents} <- files do
      full = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, contents)
    end

    dir
  end

  @doc "A directory outside any project, for config files and the like."
  def scratch_dir do
    dir = Path.join(System.tmp_dir!(), "vsc_spex_scratch_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    :persistent_term.put(@created, [dir | :persistent_term.get(@created, [])])
    dir
  end

  @doc "Make the directory a Git repository with everything committed on `main`."
  def git_init(dir) do
    for args <- [
          ["init", "-q", "-b", "main"],
          ["config", "user.email", "spex@example.com"],
          ["config", "user.name", "Spex"],
          ["add", "-A"],
          ["commit", "-q", "-m", "base"]
        ] do
      {_, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true)
    end

    dir
  end

  def git(dir, args) do
    {out, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true)
    out
  end

  def read(dir, path), do: File.read!(Path.join(dir, path))
  def exists?(dir, path), do: File.exists?(Path.join(dir, path))

  def write(dir, path, contents) do
    full = Path.join(dir, path)
    File.mkdir_p!(Path.dirname(full))
    File.write!(full, contents)
  end

  def delete(dir, path), do: File.rm_rf!(Path.join(dir, path))

  def remove(dir) do
    unlock(dir)
    File.rm_rf!(dir)
  end

  @doc "Remove every directory created since the last call. For `on_exit`."
  def remove_all do
    for dir <- :persistent_term.get(@created, []) do
      unlock(dir)
      File.rm_rf(dir)
    end

    :persistent_term.put(@created, [])
    :ok
  end

  # A scenario that made a directory read-only and then failed leaves it so,
  # and a read-only directory cannot be emptied.
  defp unlock(dir) do
    if File.dir?(dir) do
      File.chmod(dir, 0o755)

      case File.ls(dir) do
        {:ok, names} -> Enum.each(names, &unlock(Path.join(dir, &1)))
        {:error, _} -> :ok
      end
    end
  end
end
