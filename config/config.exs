import Config

config :scenic, :assets, module: VimScenic.Assets

config :logger, level: :info

import_config "#{Mix.env()}.exs"
