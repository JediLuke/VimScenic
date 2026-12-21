defmodule VimScenic.Adapters.Command do
  @moduledoc """
  Running a program for a background job.

  A job can be stopped at any moment: its results list was closed, or a new
  search replaced it. If it is stopped in the instant the system is starting
  the program, the VM's port helper is left writing to a pipe nobody reads
  and complains on stderr. So while the program runs, the job holds a stop
  that arrives, and acts on it as soon as the program has returned.
  """

  @doc "As `System.cmd/3`. Exits afterwards if the process was told to stop meanwhile."
  @spec run(binary, [binary], keyword) :: {Collectable.t(), non_neg_integer}
  def run(command, args, opts \\ []) do
    trapping = Process.flag(:trap_exit, true)

    try do
      System.cmd(command, args, opts)
    after
      Process.flag(:trap_exit, trapping)
      stop_if_asked()
    end
  end

  # While exits were trapped, the port's own exit arrived as a message, and
  # so did any request to stop. The first is dropped; the second is obeyed.
  defp stop_if_asked do
    receive do
      {:EXIT, port, _reason} when is_port(port) -> stop_if_asked()
      {:EXIT, pid, reason} when is_pid(pid) -> exit(reason)
    after
      0 -> :ok
    end
  end
end
