defmodule VimScenic.Oracle.RegressionsTest do
  @moduledoc """
  Cases the generated runs once found VimScenic and Neovim to differ on,
  kept with Neovim's answer in them (`test/oracle/regressions/*.exs`). They
  need no Neovim to run, so a difference once found and fixed stays fixed on
  every `mix test`.

  A case carrying `pending: "why"` is a difference written down and not yet
  closed; it is skipped, and the reason is its name.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Oracle.Generated

  for {path, record} <- Generated.saved() do
    name = Path.basename(path, ".exs")
    # (a case saved before marks and the lists were compared has none in it)
    later = for field <- [:marks, :jumps, :changes], is_map_key(record.expected, field), do: field
    fields = [:lines, :cursor, :mode, :registers] ++ later ++ (record.opts[:fields] || [])

    if record[:pending] do
      @tag skip: record.pending
    end

    test "#{name}: #{record.keys} on #{inspect(elem(record.fixture, 0))}" do
      record = unquote(Macro.escape(record))
      ours = VimScenic.Parity.run(record.fixture, record.keys, record.opts)

      for field <- unquote(fields) do
        assert {field, ours[field]} == {field, record.expected[field]}
      end
    end
  end

  test "the directory of saved cases is there" do
    assert is_list(Generated.saved())
  end
end
