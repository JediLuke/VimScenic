import Config

config :logger, level: :warning

# Unit tests never open a window. Spex start one themselves through
# VimScenic.TestHelpers.Window.
config :vim_scenic,
  window: false,
  load_user_config: false,
  clipboard: :memory

config :scenic_mcp,
  port: String.to_integer(System.get_env("VIM_SCENIC_MCP_TEST_PORT") || "9978"),
  app_name: "VimScenic"

config :sexy_spex, quiet: false

# The recovery tests kill the workspace many times in a few seconds. Left at
# the default, the supervisor would take the fourth crash in five seconds as
# a crash loop and stop the editor.
config :vim_scenic, max_restarts: 1_000
