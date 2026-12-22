defmodule VimScenic.GUI.Window do
  @moduledoc """
  The Scenic viewport: one window with `VimScenic.GUI.RootScene` in it.
  """

  @viewport :main_viewport

  @doc "Open the window. Does nothing when it is already open."
  def start(opts \\ []) do
    case Process.whereis(@viewport) do
      nil ->
        {:ok, _} = Scenic.ViewPort.start(config(opts))
        :ok

      _pid ->
        :ok
    end
  end

  @doc """
  Close the window, if one is open. The editor goes on without it, and
  `start/1` opens another.
  """
  def stop do
    case Process.whereis(@viewport) do
      nil ->
        :ok

      pid ->
        {:ok, viewport} = Scenic.ViewPort.info(pid)
        Scenic.ViewPort.stop(viewport)
        :ok
    end
  end

  def config(opts \\ []) do
    title = opts[:title] || Application.get_env(:vim_scenic, :window_title, "VimScenic")
    size = opts[:size] || Application.get_env(:vim_scenic, :window_size, {1440, 900})

    [
      name: @viewport,
      size: size,
      default_scene: {VimScenic.GUI.RootScene, []},
      drivers: [
        [
          name: :scenic_driver,
          module: Scenic.Driver.Local,
          window: [title: title, resizeable: true],
          on_close: {__MODULE__, :close_requested, []}
        ]
      ]
    ]
  end

  @doc false
  # The close button asks the workspace, which refuses while there are
  # unsaved changes. When it agrees, the workspace stops the system itself.
  def close_requested(_reason) do
    VimScenic.Runtime.Workspace.request_quit()
    :defer
  end
end
