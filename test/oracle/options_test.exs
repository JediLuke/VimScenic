defmodule VimScenic.Oracle.OptionsTest do
  @moduledoc """
  The option registry (`VimScenic.Core.Options`, from `priv/options.exs`)
  against Neovim's own table of options, and what `:set`, `:setlocal` and
  `:setglobal` leave in each store, run in both editors.
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.Options
  alias VimScenic.Oracle

  @moduletag :oracle
  @moduletag files: %{"a.txt" => "one\n"}

  test "the registry is Neovim's table: names, short names, types, scopes and kinds of list" do
    theirs =
      Oracle.lua("""
      local out = {}
      for name, o in pairs(vim.api.nvim_get_all_options_info()) do
        out[name] = {o.shortname, o.type, o.scope, o.global_local, o.commalist, o.flaglist}
      end
      return out
      """)

    ours =
      for option <- Options.all(), into: %{} do
        scope = %{global: "global", buffer: "buf", window: "win", tab: "tab"}[option.scope]
        comma = option.list in [:comma, :comma_flags]
        flags = option.list in [:flags, :comma_flags]

        {option.name,
         [option.short || "", to_string(option.type), scope, option.global_local, comma, flags]}
      end

    assert Map.keys(ours) -- Map.keys(theirs) == []
    assert Map.keys(theirs) -- Map.keys(ours) == []
    assert for({name, row} <- ours, theirs[name] != row, do: {name, row, theirs[name]}) == []
  end

  test "the defaults are Neovim's, where they do not depend on the machine" do
    theirs =
      Oracle.lua("""
      local out = {}
      for name, o in pairs(vim.api.nvim_get_all_options_info()) do out[name] = o.default end
      return out
      """)

    differing =
      for option <- Options.all(),
          option.default != nil,
          # Neovim's default is a Lua expression of its own
          option.name != "statusline",
          theirs[option.name] != option.default,
          do: {option.name, option.default, theirs[option.name]}

    assert differing == []
  end

  # What some options are in each editor after a list of commands: the value
  # in force where the cursor is, and the global value new buffers and
  # windows start from, as `%{name => [here, global]}`.
  defp neovim(commands, names) do
    Oracle.lua(
      """
      local commands, names = ...
      for _, c in ipairs(commands) do vim.cmd(c) end
      local out = {}
      for _, n in ipairs(names) do
        out[n] = {vim.api.nvim_get_option_value(n, {}), vim.api.nvim_get_option_value(n, {scope = "global"})}
      end
      return out
      """,
      [commands, names]
    )
  end

  defp ours(commands, names) do
    reset(root: root(), options: %{})
    for command <- commands, do: assert(:ok = ex(command), command)
    for name <- names, into: %{}, do: {name, [option(name), option(name, :global)]}
  end

  for commands <- [
        ["set ts=4"],
        ["setlocal ts=4"],
        ["setglobal ts=4"],
        ["set ts=4", "enew"],
        ["setlocal ts=4", "enew"],
        ["setglobal ts=4", "enew"],
        ["set ts=4", "setglobal ts=3", "enew"],
        ["set sw=2 et", "new", "setlocal sw=6 noet"],
        ["set sw=2 et", "new", "setlocal sw=6 noet", "wincmd p"],
        ["setlocal so=2"],
        ["setlocal so=2", "set so=5"],
        ["setlocal so=2", "setglobal so=7"],
        ["setlocal so=2", "split"],
        ["setlocal so=2", "split", "setlocal so=4", "wincmd p"],
        ["set so=3", "vnew"],
        ["set ic scs", "enew"],
        ["set number", "split", "setlocal nonumber"],
        ["set number", "split", "setlocal nonumber", "wincmd p"],
        ["setglobal number", "split"]
      ] do
    test "after #{Enum.join(commands, " | ")} the stores hold what Neovim's hold" do
      names = ~w(tabstop shiftwidth expandtab scrolloff ignorecase smartcase number)
      commands = unquote(commands)
      # VimScenic has no :wincmd yet: it is the key
      mine = Enum.map(commands, &if(&1 == "wincmd p", do: {:keys, "<C-w>p"}, else: &1))

      reset(root: root(), options: %{})

      for command <- mine do
        case command do
          {:keys, typed} -> keys(typed)
          command -> assert :ok = ex(command), command
        end
      end

      ours = for name <- names, into: %{}, do: {name, [option(name), option(name, :global)]}
      assert ours == neovim(commands, names)
    end
  end

  test "ours/2 is here so that a case can be tried by hand" do
    assert %{"tabstop" => [4, 4]} = ours(["set ts=4"], ["tabstop"])
  end
end
