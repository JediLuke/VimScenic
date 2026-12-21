defmodule VimScenic.Adapters.Git do
  @moduledoc """
  The few read-only Git questions the differ asks.

  Nothing here changes a repository. Paths are relative to the directory the
  commands run in, which is the project root.
  """

  @type change :: %{
          status: :added | :modified | :deleted | :renamed,
          path: String.t(),
          old_path: String.t() | nil
        }

  @spec repo?(Path.t()) :: boolean
  def repo?(root), do: match?({:ok, _}, git(root, ["rev-parse", "--git-dir"]))

  @doc """
  The commit to compare against.

  With a ref, that ref. Without one, the merge-base of HEAD and the default
  branch, which is what a pull request would show. In a repository with no
  default branch to compare with, or on that branch itself, it is HEAD, so
  the diff is the uncommitted work.
  """
  @spec base(Path.t(), String.t() | nil) ::
          {:ok, %{sha: String.t(), label: String.t()}} | {:error, String.t()}
  def base(root, ref \\ nil)

  def base(root, nil) do
    with true <- repo?(root) || {:error, "Not a Git repository"},
         {:ok, head} <- rev(root, "HEAD") do
      case default_branch(root) do
        nil ->
          {:ok, %{sha: head, label: "HEAD"}}

        branch ->
          case git(root, ["merge-base", "HEAD", branch]) do
            {:ok, ^head} -> {:ok, %{sha: head, label: "HEAD"}}
            {:ok, sha} -> {:ok, %{sha: sha, label: branch}}
            {:error, _} -> {:ok, %{sha: head, label: "HEAD"}}
          end
      end
    else
      {:error, "Not a Git repository"} = error -> error
      {:error, _} -> {:error, "This repository has no commits yet"}
    end
  end

  def base(root, ref) do
    cond do
      not repo?(root) ->
        {:error, "Not a Git repository"}

      true ->
        case rev(root, ref) do
          {:ok, sha} -> {:ok, %{sha: sha, label: ref}}
          {:error, _} -> {:error, "Unknown revision: #{ref}"}
        end
    end
  end

  defp rev(root, ref), do: git(root, ["rev-parse", "--verify", "--quiet", ref <> "^{commit}"])

  defp default_branch(root) do
    remote_head =
      case git(root, ["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"]) do
        {:ok, name} when name != "" -> name
        _ -> nil
      end

    Enum.find([remote_head, "origin/main", "origin/master", "main", "master"], fn name ->
      name != nil and match?({:ok, _}, rev(root, name))
    end)
  end

  @doc "Files that differ from `sha` in the working tree, untracked files included."
  @spec changes(Path.t(), String.t()) :: {:ok, [change]} | {:error, String.t()}
  def changes(root, sha) do
    # Outside a repository `git diff` turns into a different command and
    # answers with a page of usage, so that case is asked about first.
    with true <- repo?(root) || {:error, "Not a Git repository"},
         {:ok, diff} <-
           git(root, ["diff", "--name-status", "-z", "-M", "--relative", sha], trim: false),
         {:ok, untracked} <-
           git(root, ["ls-files", "--others", "--exclude-standard", "-z"], trim: false) do
      tracked = parse_status(String.split(diff, "\0", trim: true))

      extra =
        for path <- String.split(untracked, "\0", trim: true),
            do: %{status: :added, path: path, old_path: nil}

      {:ok, Enum.sort_by(tracked ++ extra, & &1.path)}
    end
  end

  defp parse_status([]), do: []

  defp parse_status(["R" <> _, old, new | rest]) do
    [%{status: :renamed, path: new, old_path: old} | parse_status(rest)]
  end

  defp parse_status(["C" <> _, _old, new | rest]),
    do: [%{status: :added, path: new, old_path: nil} | parse_status(rest)]

  defp parse_status([code, path | rest]) do
    status =
      case code do
        "A" <> _ -> :added
        "D" <> _ -> :deleted
        _ -> :modified
      end

    [%{status: status, path: path, old_path: nil} | parse_status(rest)]
  end

  defp parse_status([_dangling]), do: []

  @doc "The contents of a file as it was at `sha`."
  @spec show(Path.t(), String.t(), String.t()) :: {:ok, binary} | {:error, String.t()}
  def show(root, sha, path), do: git(root, ["show", sha <> ":./" <> path], trim: false)

  defp git(root, args, opts \\ []) do
    case File.dir?(root) && System.find_executable("git") do
      false ->
        {:error, "No such directory: #{root}"}

      nil ->
        {:error, "git is not installed"}

      git ->
        case VimScenic.Adapters.Command.run(git, args,
               cd: root,
               stderr_to_stdout: true,
               env: [{"GIT_OPTIONAL_LOCKS", "0"}]
             ) do
          {out, 0} -> {:ok, if(Keyword.get(opts, :trim, true), do: String.trim(out), else: out)}
          # the first line says what went wrong; the rest is hints and usage
          {out, _} -> {:error, out |> String.trim() |> String.split("\n") |> hd()}
        end
    end
  rescue
    error -> {:error, Exception.message(error)}
  end
end
