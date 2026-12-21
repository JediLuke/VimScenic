defmodule VimScenic.Adapters.Files do
  @moduledoc """
  Reading and writing files.

  A save writes a temporary file beside the target and renames it over the
  target, so a crash mid-write leaves the old file intact. The file's mode is
  kept. A symlink is followed, so the link survives and its target is
  replaced.
  """

  @type stamp :: %{mtime: term, size: non_neg_integer}

  @spec read(Path.t()) :: {:ok, binary, stamp} | {:error, File.posix()}
  def read(path) do
    with {:ok, binary} <- File.read(path),
         {:ok, stamp} <- stamp(path) do
      {:ok, binary, stamp}
    end
  end

  @doc "A cheap fingerprint of the file on disk, to notice changes made elsewhere."
  @spec stamp(Path.t()) :: {:ok, stamp} | {:error, File.posix()}
  def stamp(path) do
    case File.stat(path, time: :posix) do
      {:ok, %File.Stat{type: :regular, mtime: mtime, size: size}} ->
        {:ok, %{mtime: mtime, size: size}}

      {:ok, %File.Stat{type: :directory}} ->
        {:error, :eisdir}

      {:ok, _} ->
        {:error, :einval}

      error ->
        error
    end
  end

  @spec write(Path.t(), iodata) :: {:ok, stamp} | {:error, File.posix()}
  def write(path, data) do
    target = resolve_link(path)
    temp = target <> ".vsc-" <> Base.url_encode64(:crypto.strong_rand_bytes(6), padding: false)

    mode =
      case File.stat(target) do
        {:ok, %File.Stat{mode: mode}} -> mode
        _ -> nil
      end

    with :ok <- File.mkdir_p(Path.dirname(target)),
         :ok <- File.write(temp, data, [:sync]),
         :ok <- if(mode, do: File.chmod(temp, mode), else: :ok),
         :ok <- File.rename(temp, target) do
      stamp(target)
    else
      {:error, reason} ->
        File.rm(temp)
        {:error, reason}
    end
  end

  defp resolve_link(path) do
    case File.read_link(path) do
      {:ok, target} -> target |> Path.expand(Path.dirname(path)) |> resolve_link()
      _ -> path
    end
  end

  @doc "A message for the user for a file error."
  @spec explain(atom) :: String.t()
  def explain(:enoent), do: "no such file or directory"
  def explain(:eacces), do: "permission denied"
  def explain(:eisdir), do: "is a directory"
  def explain(:enospc), do: "no space left on device"
  def explain(:erofs), do: "read-only file system"
  def explain(reason), do: reason |> :file.format_error() |> List.to_string()
end
