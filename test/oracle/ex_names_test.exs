defmodule VimScenic.Oracle.ExNamesTest do
  @moduledoc """
  The table of Ex command names (`VimScenic.Core.Ex.Table`) against Neovim's
  own: which command a typed name stands for, asked of Neovim's
  `fullcommand()` for every prefix of every name and for every name of one
  to three letters.
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.Core.Ex.Table
  alias VimScenic.Oracle

  # What VimScenic reads a typed name as: the full name, or "" for none.
  defp ours(typed) do
    case Table.split(typed) do
      {"", _} -> ""
      {name, _rest} -> with({:ok, full} <- Table.full(name), do: full) |> or_none()
    end
  end

  defp or_none(:error), do: ""
  defp or_none(full), do: full

  defp neovim(names) do
    Oracle.lua(
      """
      local out = {}
      for i, name in ipairs(...) do
        local ok, full = pcall(vim.fn.fullcommand, name)
        out[i] = ok and full or ""
      end
      return out
      """,
      [names]
    )
  end

  defp differing(names) do
    for {name, theirs} <- Enum.zip(names, neovim(names)), ours(name) != theirs do
      {name, ours: ours(name), neovim: theirs}
    end
  end

  test "every prefix of every command name is the command Neovim says" do
    names =
      for {full, _} <- Table.all(), n <- 1..String.length(full), uniq: true do
        String.slice(full, 0, n)
      end

    assert differing(names) == []
  end

  test "every name of one to three letters is the command Neovim says, or none" do
    letters = Enum.map(?a..?z, &<<&1>>)
    # of the names that begin with a capital only `:Next` is Vim's; the
    # others Neovim knows are commands it defines for itself in Lua
    one = letters ++ ["N"]
    two = for a <- one, b <- letters ++ ["I", "N"], do: a <> b
    three = for a <- letters, b <- letters, c <- letters, do: a <> b <> c

    assert differing(one ++ two ++ three) == []
  end

  test "names with something straight after them" do
    names =
      ~w(dl dp dell delp deletel deletep dep del ka ke kee keep kx sg sgi sc scr sci scip si sig sil
         sim sI sr sre sIg py3 python3 py3do pyx b2 a1 w! !ls !! @@ @a &&  ~ # = > >> < Zzz Zzz2)

    assert differing(names) == []
  end

  test "Neovim has no command the table lacks, and the table none that Neovim lacks" do
    theirs =
      "return vim.fn.getcompletion('', 'command')"
      |> Oracle.lua()
      # its own commands written in Lua (`:Inspect`, `:Open` …) are not Vim's
      |> Enum.reject(&(&1 =~ ~r/^[A-Z]/ and &1 != "Next"))
      |> Enum.sort()

    ours = Table.all() |> Enum.map(&elem(&1, 0)) |> Enum.sort()
    assert ours -- theirs == []
    assert theirs -- ours == []
  end
end
