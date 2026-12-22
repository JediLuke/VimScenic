defmodule VimScenic.Runtime.Config do
  @moduledoc """
  Your `init.exs`.

  At startup the editor evaluates one file: `$XDG_CONFIG_HOME/vim_scenic/init.exs`
  (usually `~/.config/vim_scenic/init.exs`), with `VimScenic.API` imported. That
  is where commands are defined and keys are bound:

      map(:normal, "<Space>e", "tree.toggle")
      map(:normal, "<Space>f", "picker.files")

      define_command("date.insert", "Insert today's date", fn _args ->
        keys("i" <> Date.to_string(Date.utc_today()) <> "<Esc>")
      end, ex: ["date"])

  A mistake in the file is reported in the echo area and the editor starts
  anyway. Nothing else is evaluated automatically; in particular, opening a
  project never runs code from it.
  """

  alias VimScenic.Runtime.{Eval, Events, Session}

  @doc "Where init.exs is looked for."
  def init_file do
    Application.get_env(:vim_scenic, :init_file) ||
      Path.join([
        System.get_env("XDG_CONFIG_HOME") || Path.join(System.user_home!(), ".config"),
        "vim_scenic",
        "init.exs"
      ])
  end

  @doc "Arrange for init.exs to be evaluated once the workspace is running."
  def load(%Session{} = s, opts) do
    path = opts[:init] || (Application.get_env(:vim_scenic, :load_user_config, true) && init_file())

    # `VimEnter` is announced when the file has been evaluated, so that a
    # handler it adds hears of it; with no file, at once.
    if path && File.regular?(path) do
      send(self(), {:workspace, &source(&1, path)})
    else
      send(self(), {:workspace, &Events.entered/1})
    end

    s
  end

  defp source(s, path) do
    case File.read(path) do
      {:ok, code} -> Eval.eval(s, code, path, announce: "", file: path, then: &Events.entered/1)
      {:error, _} -> Events.entered(s)
    end
  end
end
