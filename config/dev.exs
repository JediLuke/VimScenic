import Config

# scenic_mcp port. VIM_SCENIC_MCP_PORT overrides it, for when another Scenic
# app on the machine already has this one.
config :scenic_mcp,
  port: String.to_integer(System.get_env("VIM_SCENIC_MCP_PORT") || "9988"),
  app_name: "VimScenic"
