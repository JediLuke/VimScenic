defmodule VimScenic.Core.ParityTablesTest do
  @moduledoc """
  The files the parity scripts write are the files in the repository: the
  tables the editor reads (`priv/ex_commands.exs`, `priv/vim_keys.exs`) and
  the tables of the plan (`docs/parity/*.md`). A change to the inventory or
  to `have.json` that was not followed by `mix parity` fails here.
  """
  use ExUnit.Case, async: true

  @python System.find_executable("python3")
  @root Path.expand("../..", __DIR__)

  for script <- ~w(ex_table.py key_table.py render.py) do
    if @python == nil do
      @tag skip: "python3 is not on PATH"
    end

    test "#{script} would write what is there" do
      {out, status} =
        System.cmd(@python, ["scripts/parity/#{unquote(script)}", "--check"],
          cd: @root,
          stderr_to_stdout: true
        )

      assert status == 0, out <> "\nrun: mix parity"
    end
  end
end
