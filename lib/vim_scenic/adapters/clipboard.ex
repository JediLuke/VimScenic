defmodule VimScenic.Adapters.Clipboard do
  @moduledoc """
  The system clipboard, behind the `+` and `*` registers.

  Uses wl-copy/wl-paste under Wayland, xclip or xsel under X11 and
  pbcopy/pbpaste on macOS, whichever is installed. With
  `config :vim_scenic, clipboard: :memory` (the test default) it is an Agent,
  so tests never touch the desktop's clipboard.
  """

  use Agent

  def start_link(_opts), do: Agent.start_link(fn -> nil end, name: __MODULE__)

  @spec copy(String.t()) :: :ok | {:error, String.t()}
  def copy(text) do
    case backend() do
      :memory -> Agent.update(__MODULE__, fn _ -> text end)
      {copy, _paste} -> run_copy(copy, text)
      nil -> {:error, "no clipboard tool found (wl-copy, xclip, xsel or pbcopy)"}
    end
  end

  @spec paste() :: {:ok, String.t()} | {:error, String.t()}
  def paste do
    case backend() do
      :memory ->
        case Agent.get(__MODULE__, & &1) do
          nil -> {:error, "clipboard is empty"}
          text -> {:ok, text}
        end

      {_copy, {cmd, args}} ->
        case System.cmd(cmd, args, stderr_to_stdout: true) do
          {text, 0} -> {:ok, text}
          {_, _} -> {:error, "clipboard is empty"}
        end

      nil ->
        {:error, "no clipboard tool found (wl-paste, xclip, xsel or pbpaste)"}
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp run_copy({cmd, args}, text) do
    port = Port.open({:spawn_executable, System.find_executable(cmd)}, [:binary, args: args])
    Port.command(port, text)
    Port.close(port)
    :ok
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp backend do
    case Application.get_env(:vim_scenic, :clipboard, :system) do
      :memory -> :memory
      _ -> system_backend()
    end
  end

  defp system_backend do
    candidates = [
      {System.get_env("WAYLAND_DISPLAY"), "wl-copy", {"wl-copy", []},
       {"wl-paste", ["--no-newline"]}},
      {System.get_env("DISPLAY"), "xclip", {"xclip", ["-selection", "clipboard", "-i"]},
       {"xclip", ["-selection", "clipboard", "-o"]}},
      {System.get_env("DISPLAY"), "xsel", {"xsel", ["--clipboard", "--input"]},
       {"xsel", ["--clipboard", "--output"]}},
      {"always", "pbcopy", {"pbcopy", []}, {"pbpaste", []}}
    ]

    Enum.find_value(candidates, fn {env, probe, copy, paste} ->
      if env not in [nil, ""] and System.find_executable(probe), do: {copy, paste}
    end)
  end
end
