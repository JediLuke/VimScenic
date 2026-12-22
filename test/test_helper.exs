# Tests tagged :window open a real window and need a display:
#
#     VIM_SCENIC_DISPLAY=:79 scripts/test --include window
#
# Tests tagged :oracle compare VimScenic with the real Neovim. They run
# whenever the version named in docs/parity/NVIM_VERSION is on PATH, and are
# left out, with the reason, when it is not. `mix test.oracle` runs only them.
exclude =
  case VimScenic.Oracle.status() do
    :ok ->
      [:window]

    {:skip, why} ->
      IO.puts(:stderr, "Leaving out the oracle tests: " <> why)
      [:window, :oracle]
  end

ExUnit.start(exclude: exclude)
