defmodule VimScenic.Core.FuzzyTest do
  use ExUnit.Case, async: true

  alias VimScenic.Core.Fuzzy

  defp names(items, query), do: items |> Fuzzy.filter(query) |> Enum.map(& &1.item)

  test "an empty query keeps everything in order" do
    assert names(~w(b a c), "") == ~w(b a c)
  end

  test "characters must appear in order" do
    assert names(~w(pane.split buffer.save), "psl") == ["pane.split"]
    assert names(~w(pane.split), "lps") == []
  end

  test "word starts beat scattered letters" do
    items = ~w(pane.split_vertical perhaps.something.very buffer.save)
    assert hd(names(items, "psv")) == "pane.split_vertical"
  end

  test "a run of consecutive letters beats the same letters apart" do
    assert hd(names(["s_a_v_e_x", "buffer.save"], "save")) == "buffer.save"
  end

  test "shorter candidates win a tie" do
    assert names(["tree.toggle.something", "tree.toggle"], "tree") == [
             "tree.toggle",
             "tree.toggle.something"
           ]
  end

  test "case is ignored unless the query has a capital" do
    assert names(~w(README.md readme.txt), "read") |> Enum.sort() == ~w(README.md readme.txt)
    assert names(~w(README.md readme.txt), "READ") == ["README.md"]
  end

  test "positions say which characters matched" do
    [%{positions: positions}] = Fuzzy.filter(["pane.split_vertical"], "psv")
    assert positions == [0, 5, 11]
  end

  test "paths match on segment starts" do
    items = ["lib/vim_scenic/core/buffer.ex", "lib/vim_scenic/gui/root_scene.ex"]
    assert hd(names(items, "corbuf")) == "lib/vim_scenic/core/buffer.ex"
  end
end
