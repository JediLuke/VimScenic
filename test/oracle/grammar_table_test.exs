defmodule VimScenic.Oracle.GrammarTableTest do
  @moduledoc """
  Every row of the grammar table (`VimScenic.TestHelpers.Grammar`) run in
  Neovim: what the table says VimScenic does is what Neovim does.

  The table is written against the option values VimScenic starts with
  today, so Neovim is given the same ones. A row left out is named here
  with the step of the parity plan that brings it in.
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.{Oracle, Sim}

  @options [set: [tabstop: 4, shiftwidth: 2, expandtab: true, autoindent: true, scrolloff: 2]]

  # Rows whose answer is VimScenic's own for now.
  @left_out %{
    ":s with a group" => "patterns are not Vim's yet: \\(a\\) is written (a) (step 0.5)"
  }

  for {name, before, keys, expected} <- VimScenic.TestHelpers.Grammar.cases(),
      not is_map_key(@left_out, name) do
    test "#{name}: #{keys}" do
      theirs = Oracle.run(unquote(before), unquote(keys), @options)
      assert render(theirs) == unquote(expected)
      # and the two agree on more than the table shows: mode and registers
      assert_parity(unquote(before), unquote(keys), @options)
    end
  end

  test "the rows left out are rows of the table" do
    names = for {name, _, _, _} <- VimScenic.TestHelpers.Grammar.cases(), do: name
    for {name, _why} <- @left_out, do: assert(name in names)
    # the simulator the table is run on answers them as the table says
    for {name, before, keys, expected} <- VimScenic.TestHelpers.Grammar.cases(),
        is_map_key(@left_out, name) do
      assert Sim.run(before, keys) == expected
    end
  end

  defp render(%{lines: lines, cursor: {l, c}}) do
    lines
    |> Enum.with_index()
    |> Enum.map_join("\n", fn
      {line, ^l} -> String.slice(line, 0, c) <> "|" <> String.slice(line, c..-1//1)
      {line, _} -> line
    end)
  end
end
