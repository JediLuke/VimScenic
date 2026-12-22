defmodule VimScenic.EditorCase do
  @moduledoc """
  For tests that drive the real runtime without a window.

  Each test gets a fresh session rooted in its own temporary directory.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      import VimScenic.API
      import VimScenic.EditorCase
    end
  end

  setup context do
    dir = Path.join(System.tmp_dir!(), "vsc_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    on_exit(fn ->
      # a search or a listing still running would be left looking through a
      # directory that is about to go
      for pid <- Task.Supervisor.children(VimScenic.Jobs) do
        Task.Supervisor.terminate_child(VimScenic.Jobs, pid)
      end

      File.rm_rf!(dir)
    end)

    for {path, content} <- context[:files] || %{} do
      full = Path.join(dir, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end

    Application.put_env(:vim_scenic, :on_quit, :ignore)
    # the clipboard the tests have is in memory, and starts empty
    VimScenic.Adapters.Clipboard.clear()
    # The editor starts with the option values the tests are written against
    # (test_helper.exs configures them), unless the test says which it wants:
    # `@tag options: %{}` for VimScenic's defaults.
    options = if context[:options], do: [options: context[:options]], else: []
    :ok = VimScenic.API.reset([root: dir, size: context[:size] || {100, 30}] ++ options)
    {:ok, dir: dir}
  end

  @doc "The focused buffer's text with `|` in front of the cursor."
  def marked(pane \\ nil) do
    {line, col} = VimScenic.API.cursor(pane)

    VimScenic.API.lines(pane, 1, :all)
    |> Enum.with_index(1)
    |> Enum.map_join("\n", fn
      {text, ^line} -> String.slice(text, 0, col - 1) <> "|" <> String.slice(text, (col - 1)..-1//1)
      {text, _} -> text
    end)
  end

  @doc "Wait until `fun` returns something truthy, or fail after `timeout` ms."
  def eventually(fun, timeout \\ 2_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    wait(fun, deadline)
  end

  defp wait(fun, deadline) do
    case fun.() do
      falsy when falsy in [nil, false] ->
        if System.monotonic_time(:millisecond) > deadline do
          flunk("condition was not met in time")
        else
          Process.sleep(10)
          wait(fun, deadline)
        end

      value ->
        value
    end
  end
end
