defmodule VimScenic.Application do
  @moduledoc """
  The supervision tree.

  Documents are started before the workspace and supervised apart from it.
  The window is optional: with `config :vim_scenic, window: false` (the test
  default) the whole editor runs headless and is driven through
  `VimScenic.API`.
  """
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    root = System.get_env("VIM_SCENIC_CWD") || File.cwd!()

    # a workspace restarted by the supervisor reads this; the first one must not
    Application.delete_env(:vim_scenic, :workspace_kept)

    children = [
      {Task.Supervisor, name: VimScenic.Jobs},
      {DynamicSupervisor, name: VimScenic.Documents, strategy: :one_for_one},
      VimScenic.Adapters.Clipboard,
      # Scenic with no viewport: this starts Scenic.PubSub. The window, when
      # there is one, is started once the workspace is up.
      {Scenic, []},
      {VimScenic.Runtime.Workspace, root: root}
    ]

    with {:ok, supervisor} <-
           Supervisor.start_link(children,
             strategy: :one_for_one,
             # how many crashes in five seconds before the editor gives up
             max_restarts: Application.get_env(:vim_scenic, :max_restarts, 3),
             name: VimScenic.Supervisor
           ) do
      if Application.get_env(:vim_scenic, :window, true), do: VimScenic.GUI.Window.start()
      start_mcp()
      open_arguments()
      {:ok, supervisor}
    end
  end

  # scenic_mcp lets tools drive and inspect the window. It is a development
  # aid: the editor starts without it when its port is taken or it is absent.
  defp start_mcp do
    if Code.ensure_loaded?(ScenicMcp.Application) do
      case Application.ensure_all_started(:scenic_mcp) do
        {:ok, _} -> :ok
        {:error, reason} -> Logger.warning("scenic_mcp was not started: #{inspect(reason)}")
      end
    end
  end

  # bin/vimscenic passes the files named on its command line in VIM_SCENIC_FILES, one per line.
  defp open_arguments do
    files = (System.get_env("VIM_SCENIC_FILES") || "") |> String.split("\n", trim: true)

    case files do
      [] ->
        :ok

      [first | rest] ->
        VimScenic.Runtime.Workspace.ex("edit " <> first)
        Enum.each(rest, &VimScenic.Runtime.Workspace.ex("vsplit " <> &1))
    end
  end
end
