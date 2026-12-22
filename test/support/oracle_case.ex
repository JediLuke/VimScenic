defmodule VimScenic.OracleCase do
  @moduledoc """
  For tests that ask the real Neovim what the right answer is.

      use VimScenic.OracleCase

      test "dw" do
        assert_parity("|one two", "dw")
      end

  Every such test is tagged `:oracle`. `test/test_helper.exs` leaves them
  out, saying why, when the Neovim named in `docs/parity/NVIM_VERSION` is
  not on `PATH`. `mix test.oracle` runs only them.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      import VimScenic.Parity, only: [assert_parity: 2, assert_parity: 3]
      @moduletag :oracle
    end
  end
end
