defmodule VimScenic.Oracle.GeneratedTest do
  @moduledoc """
  Generated cases: random small texts and key sequences from the grammar
  VimScenic has, run in both editors (see `VimScenic.Oracle.Generator`).

  Each kind runs `ORACLE_RUNS` cases (200 unless set). A case that differs
  is shrunk, saved under `test/oracle/regressions/` with Neovim's answer,
  and reported; from then on `regressions_test.exs` runs it without Neovim.

      ORACLE_RUNS=10000 mix test.oracle
  """
  use VimScenic.OracleCase, async: false

  alias VimScenic.Oracle.Generated
  alias VimScenic.Parity

  # (a block is a matter of screen columns: its cases are run over tabs too)
  for {kind, opts} <- [
        motions: [],
        operators: [],
        inserts: [],
        visual: [],
        block: [],
        block: [tabs: true],
        mixed: [],
        macros: [],
        select: [],
        # ('selection': the character at the later end of a selection is
        # not part of it; or the cursor does not go past the end of a line)
        visual: [set: [expandtab: true, selection: "exclusive"]],
        visual: [set: [expandtab: true, selection: "old"]],
        block: [set: [expandtab: true, selection: "exclusive"]],
        block: [set: [expandtab: true, selection: "old"]],
        select: [set: [expandtab: true, selection: "exclusive"]]
      ] do
    @tag timeout: :infinity
    test "generated #{kind}#{if opts[:tabs], do: " over tabs"}#{if opts[:set], do: " with 'selection' " <> opts[:set][:selection]} end in the same state in both editors" do
      case Generated.check(unquote(kind), unquote(opts)) do
        :ok ->
          :ok

        {:differ, failures} ->
          report =
            for {fixture, keys, fields} <- failures do
              saved =
                case fields do
                  [{tag, _, _}] when tag in [:raised, :hung] ->
                    "(not saved: #{tag})"

                  _ ->
                    saved = Generated.save(fixture, keys, Keyword.take(unquote(opts), [:set]))
                    "saved to " <> Path.relative_to_cwd(saved)
                end

              Parity.report(fixture, keys, fields) <> "  " <> saved <> "\n"
            end

          flunk(Enum.join(report, "\n"))
      end
    end
  end
end
