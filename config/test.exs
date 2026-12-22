import Config

config :logger, level: :warning

# Unit tests never open a window. Spex start one themselves through
# VimScenic.TestHelpers.Window.
config :vim_scenic,
  window: false,
  load_user_config: false,
  clipboard: :memory,
  # The option values the tests and spex are written against (see
  # VimScenic.House in test/support). VimScenic's own defaults are Neovim's;
  # a test that is about the defaults starts its editor with `options: %{}`.
  options: %{"tabstop" => 4, "shiftwidth" => 2, "expandtab" => true, "scrolloff" => 2}

config :scenic_mcp,
  port: String.to_integer(System.get_env("VIM_SCENIC_MCP_TEST_PORT") || "9978"),
  app_name: "VimScenic"

config :sexy_spex, quiet: false

# The recovery tests kill the workspace many times in a few seconds. Left at
# the default, the supervisor would take the fourth crash in five seconds as
# a crash loop and stop the editor.
config :vim_scenic, max_restarts: 1_000
