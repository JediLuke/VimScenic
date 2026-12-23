defmodule VimScenic.Oracle.KeyCodesTest do
  @moduledoc """
  Keys as a register holds them, against the real Neovim: what Neovim
  keeps a key as (`nvim_replace_termcodes`) is what `VimScenic.Core.Keys`
  writes for it (`to_text/1`) and reads back as the same key
  (`from_text/1`), with the character U+0080 here where Neovim has the
  byte 0x80.
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.Core.Keys
  alias VimScenic.Oracle

  defp neovim(written) do
    """
    local out = {}
    for i, typed in ipairs(...) do
      out[i] = vim.api.nvim_replace_termcodes(typed, true, true, true)
    end
    return out
    """
    |> Oracle.lua([written])
    |> Enum.map(&Oracle.text/1)
  end

  defp assert_same(written) do
    differing =
      for {typed, theirs} <- Enum.zip(written, neovim(written)),
          ours = typed |> Keys.parse(simplify: false) |> Keys.to_text(),
          ours != theirs do
        "  #{typed}: Neovim #{inspect(theirs)}, VimScenic #{inspect(ours)}"
      end

    assert differing == [], Enum.join(["they differ:" | differing], "\n")

    # and what is written is read back as the key it was
    unread =
      for typed <- written,
          keys = Keys.parse(typed, simplify: false),
          back = keys |> Keys.to_text() |> Keys.from_text(),
          back != Enum.map(keys, &Keys.simplify/1) and back != keys do
        "  #{typed}: #{inspect(keys)} came back as #{inspect(back)}"
      end

    assert unread == [], Enum.join(["not read back:" | unread], "\n")
  end

  defp names do
    Keys.names() |> Map.values() |> Enum.uniq() |> Enum.sort()
  end

  test "every named key" do
    assert_same(for name <- names(), do: "<#{name}>")
  end

  test "every named key with Shift, with Ctrl, with Alt and with the Command key" do
    for mod <- ~w(S C M D) do
      assert_same(for name <- names(), do: "<#{mod}-#{name}>")
    end
  end

  test "named keys with two and three modifiers" do
    for mods <- ~w(C-S- M-S- C-M- M-C-S- D-S- T-),
        name <- ~w(Left Right Up Down Home End Tab F1 F12 BS Del CR Esc Space Insert PageUp) do
      assert_same(["<#{mods}#{name}>"])
    end
  end

  test "characters with modifiers" do
    chars = ~w(a z A Z 1 [ ] @ ? ^ _ - . é) ++ ["\\", "lt", "Bar", "Space"]

    for mods <- ~w(C- M- S- D- T- C-S- M-S- C-M- M-C-S-) do
      assert_same(for char <- chars, do: "<#{mods}#{char}>")
    end
  end

  test "a text of keys" do
    assert_same([
      "ix<BS>y<Esc>",
      "A<CR>z<Esc>",
      "<C-w>w",
      "i<Tab><S-Tab><Esc>",
      ":s/a/b/<CR>",
      "é<Left>ü"
    ])
  end
end
