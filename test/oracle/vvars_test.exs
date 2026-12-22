defmodule VimScenic.Oracle.VVarsTest do
  @moduledoc "The names of the `v:` variables, and which may be written, against Neovim's own."
  use VimScenic.EditorCase

  alias VimScenic.Oracle
  alias VimScenic.Runtime.Vars

  @moduletag :oracle

  # Names Neovim's `v:` holds that are its own workings and no part of what
  # a script is told about: empty values of each type, and the balloon
  # evaluation it no longer does.
  @internal ~w(_null_blob _null_dict _null_list _null_string beval_bufnr beval_col beval_lnum
               beval_text beval_winid beval_winnr)

  test "the names are Neovim's, and so is which of them a script may write" do
    theirs =
      Oracle.lua("""
      local out = {}
      for name, _ in pairs(vim.fn.eval("v:")) do
        out[name] = pcall(function() vim.cmd("let v:" .. name .. " = v:" .. name) end)
      end
      return out
      """)
      |> Map.drop(@internal)

    ours = Map.new(Vars.v_names(), &{&1.name, &1.writable})
    assert Map.keys(ours) -- Map.keys(theirs) == []
    assert Map.keys(theirs) -- Map.keys(ours) == []
    assert for({name, writable} <- ours, theirs[name] != writable, do: name) == []
  end

  test "the values that are the same in any editor are Neovim's" do
    # (v:numbermax and v:numbermin are left out: Lua holds them as floats)
    names = ~w(count count1 prevcount false true maxcol numbersize searchforward
               t_blob t_bool t_dict t_float t_func t_list t_number t_string version versionlong
               vim_did_enter vim_did_init shell_error cmdbang dying profiling testing windowid)

    theirs =
      Oracle.lua(
        """
        local out = {}
        for _, name in ipairs(...) do out[name] = vim.v[name] end
        return out
        """,
        [names]
      )

    # in an editor that has just started, as Neovim has
    for name <- names do
      assert {name, get_var(:v, name, :none)} == {name, theirs[name]}
    end
  end
end
