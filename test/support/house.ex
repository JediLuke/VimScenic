defmodule VimScenic.House do
  @moduledoc """
  The option values most of the tests are written against.

  VimScenic's defaults are Neovim's (`'tabstop'` 8, `'shiftwidth'` 8,
  `'noexpandtab'`, `'scrolloff'` 0). The tests and spex that predate that
  were written with two-column indents of spaces and a scroll margin, and
  what they check is how editing behaves, not what the defaults are; so the
  editors they start are given these values, as a configuration would give
  them. The defaults themselves are checked where the option values are
  left alone (`test/oracle`, `test/runtime/options_test.exs`).
  """

  @doc "The values, as a map from option name to value (they are set in config/test.exs)."
  def options, do: Application.fetch_env!(:vim_scenic, :options)

  @doc "A buffer of the pure core with these values, for tests that build one themselves."
  def buffer(text, opts \\ []) do
    VimScenic.Core.Buffer.from_string(text, Keyword.put_new(opts, :options, options()))
  end
end
