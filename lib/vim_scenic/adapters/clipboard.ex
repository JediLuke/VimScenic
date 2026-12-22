defmodule VimScenic.Adapters.Clipboard do
  @moduledoc """
  The system clipboard and the primary selection, behind the `+` and `*`
  registers.

  Uses wl-copy/wl-paste under Wayland, xclip or xsel under X11 and
  pbcopy/pbpaste on macOS, whichever is installed. With
  `config :vim_scenic, clipboard: :memory` (the test default) it is an Agent,
  so tests never touch the desktop's clipboard.
  """

  use Agent

  @typedoc "The clipboard (`\"+`), or the primary selection of X11 and Wayland (`\"*`)."
  @type which :: :clipboard | :primary

  def start_link(_opts), do: Agent.start_link(fn -> %{} end, name: __MODULE__)

  @spec copy(String.t(), which) :: :ok | {:error, String.t()}
  def copy(text, which \\ :clipboard) do
    case backend(which) do
      :memory -> Agent.update(__MODULE__, &Map.put(&1, which, text))
      {copy, _paste} -> run_copy(copy, text)
      nil -> {:error, "no clipboard tool found (wl-copy, xclip, xsel or pbcopy)"}
    end
  end

  @spec paste(which) :: {:ok, String.t()} | {:error, String.t()}
  def paste(which \\ :clipboard) do
    case backend(which) do
      :memory ->
        case Agent.get(__MODULE__, & &1[which]) do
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

  @doc "Forget what the in-memory clipboard holds (tests)."
  def clear, do: Agent.update(__MODULE__, fn _ -> %{} end)

  defp run_copy({cmd, args}, text) do
    port = Port.open({:spawn_executable, System.find_executable(cmd)}, [:binary, args: args])
    Port.command(port, text)
    Port.close(port)
    :ok
  rescue
    e -> {:error, Exception.message(e)}
  end

  defp backend(which) do
    case Application.get_env(:vim_scenic, :clipboard, :system) do
      :memory -> :memory
      _ -> system_backend(which)
    end
  end

  # The tools, and how each is told which of the two to use. macOS has the
  # one clipboard, which is both.
  defp system_backend(which) do
    primary? = which == :primary

    candidates = [
      {System.get_env("WAYLAND_DISPLAY"), "wl-copy",
       {"wl-copy", if(primary?, do: ["--primary"], else: [])},
       {"wl-paste", ["--no-newline"] ++ if(primary?, do: ["--primary"], else: [])}},
      {System.get_env("DISPLAY"), "xclip",
       {"xclip", ["-selection", if(primary?, do: "primary", else: "clipboard"), "-i"]},
       {"xclip", ["-selection", if(primary?, do: "primary", else: "clipboard"), "-o"]}},
      {System.get_env("DISPLAY"), "xsel",
       {"xsel", [if(primary?, do: "--primary", else: "--clipboard"), "--input"]},
       {"xsel", [if(primary?, do: "--primary", else: "--clipboard"), "--output"]}},
      {"always", "pbcopy", {"pbcopy", []}, {"pbpaste", []}}
    ]

    Enum.find_value(candidates, fn {env, probe, copy, paste} ->
      if env not in [nil, ""] and System.find_executable(probe), do: {copy, paste}
    end)
  end
end
