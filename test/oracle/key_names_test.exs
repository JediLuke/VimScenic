defmodule VimScenic.Oracle.KeyNamesTest do
  @moduledoc """
  The names of keys, against the real Neovim: everything Vim reads between
  `<` and `>` for a key is read here as the same key, and printed the way
  Neovim prints it.

  Each thing written is given to Neovim (`nvim_replace_termcodes`, then
  `keytrans`) and to `VimScenic.Core.Keys` (`parse`, then `print`).
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.Core.Keys
  alias VimScenic.Oracle

  # what Neovim makes of each: its own spelling, or the text as it stood
  # where it is no key
  defp neovim(written) do
    Oracle.lua(
      """
      local out = {}
      for i, typed in ipairs(...) do
        local ok, raw = pcall(vim.api.nvim_replace_termcodes, typed, true, true, true)
        out[i] = ok and vim.fn.keytrans(raw) or typed
      end
      return out
      """,
      [written]
    )
  end

  defp ours(written), do: written |> Keys.parse() |> Enum.map_join(&Keys.print/1)

  defp assert_same(written) do
    differing =
      for {typed, theirs} <- Enum.zip(written, neovim(written)),
          ours = ours(typed),
          ours != theirs do
        "  #{typed}: Neovim #{theirs}, VimScenic #{ours}"
      end

    assert differing == [], Enum.join(Enum.take(differing, 30), "\n")
  end

  @mods ["", "S-", "C-", "M-", "A-", "D-", "T-", "C-S-", "S-C-", "C-M-", "M-C-", "M-S-"] ++
          ["C-M-S-", "D-C-", "2-", "3-", "4-", "C-2-", "s-", "c-", "m-", "a-", "d-", "t-"]

  test "the table is Neovim's: every name in it is a key there, by that spelling" do
    names = Map.keys(Keys.names())
    spelled = neovim(Enum.map(names, &"<#{&1}>"))

    for {name, theirs} <- Enum.zip(names, spelled) do
      assert theirs == "<#{Keys.names()[name]}>", "<#{name}>"
    end
  end

  test "every name, in either case and with every modifier" do
    names = Map.keys(Keys.names())

    written =
      for name <- names,
          mod <- @mods,
          cased <- [name, String.upcase(name), String.capitalize(name)] do
        "<#{mod}#{cased}>"
      end

    assert_same(Enum.uniq(written))
  end

  test "a character with every modifier" do
    chars =
      ~w(a A z Z 0 1 9 @ [ ] \\ ^ _ ? ! ; : - + = , . / ' " ` ~ * # $ % & \( \) { } | < > é É ß 日) ++
        [" "]

    assert_same(for char <- chars, mod <- @mods, do: "<#{mod}#{char}>")
  end

  test "a character by its number" do
    # (128 and 155 are left out, and the emoji is one without those bytes:
    # Neovim's keytrans prints a character with the byte 0x80 or 0x9b in it
    # with what it escapes that byte by)
    numbers = Enum.concat([1..127, 129..154, 156..160, [0, 233, 0x20AC, 0x1F601]])

    written =
      for n <- numbers, mod <- ["", "S-", "C-", "M-", "C-S-", "M-S-"] do
        "<#{mod}Char-#{n}>"
      end

    assert_same(written)

    assert_same(
      ~w(<Char-0x41> <Char-0101> <Char-0x7f> <Char-033> <char-65> <CHAR-65> <Char-> <Char-x>)
    )
  end

  test "what is not a key stays as it was written" do
    assert_same(~w(<a> <foo> <F64> <F0> <C-> <-a> <S> <> <C-foo> <Q-a> <5-a> <Nop> <SID> <C-Nop>))
  end

  test "<Leader> and <LocalLeader> are the leader: a backslash, unless one is set" do
    assert_same(~w(<Leader> <LocalLeader> <leader>x <S-Leader>))
    assert Keys.parse("<Leader>f", leader: " ") == [" ", "f"]
    assert Keys.parse("<LocalLeader>f", localleader: ",") == [",", "f"]
  end

  test "keys one after another, with text between" do
    assert_same(["ciw<lt>b><Esc>", "<C-w><C-v>x<CR>", "a<b<Tab>c>d", "<<Up>>", "<Space><S-Space> "])
  end
end
