defmodule VimScenic.Core.VimConformanceTest do
  @moduledoc """
  The grammar as a table: a text with `|` before the cursor, keys, and the
  text expected afterwards. Each row is its own test, named by its keys.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Sim

  cases = VimScenic.TestHelpers.Grammar.cases()

  for {name, before, keys, expected} <- cases do
    test "#{name}: #{keys}" do
      assert Sim.run(unquote(before), unquote(keys)) == unquote(expected)
    end
  end

  describe "registers" do
    test "a delete fills the unnamed register" do
      sim = "|one two" |> Sim.start() |> Sim.keys("dw")
      assert Sim.register(sim) == %{text: "one ", linewise: false}
    end

    test "dd fills it linewise" do
      sim = "|one\ntwo" |> Sim.start() |> Sim.keys("dd")
      assert Sim.register(sim) == %{text: "one", linewise: true}
    end

    test "a yank fills it without changing the text" do
      sim = "|one two" |> Sim.start() |> Sim.keys("yiw")
      assert Sim.register(sim) == %{text: "one", linewise: false}
      assert Sim.text(sim) == "one two"
    end
  end

  describe "modes" do
    test "i enters insert mode and Esc leaves it" do
      sim = "|one" |> Sim.start() |> Sim.keys("i")
      assert Sim.mode(sim) == :insert
      assert sim |> Sim.keys("<Esc>") |> Sim.mode() == :normal
    end

    test "v and V" do
      assert "|one" |> Sim.start() |> Sim.keys("v") |> Sim.mode() == :visual
      assert "|one" |> Sim.start() |> Sim.keys("V") |> Sim.mode() == :visual_line
      assert "|one" |> Sim.start() |> Sim.keys("vd") |> Sim.mode() == :normal
    end

    test "an operator that fails does not enter insert mode" do
      assert "|one" |> Sim.start() |> Sim.keys("cfz") |> Sim.mode() == :normal
    end

    test "an unfinished command waits" do
      sim = "|one two" |> Sim.start() |> Sim.keys("d2")
      assert sim.vim.keys == ["d", "2"]
      assert Sim.render(Sim.keys(sim, "w")) == "|"
    end

    test "Esc cancels a pending command" do
      assert Sim.run("|one two", "d<Esc>w") == "one |two"
    end
  end

  describe "command-line history" do
    # Not in the shared table: in a window the history also holds whatever
    # was typed to set the scene.
    test "Up goes back through what was run, and stays on the oldest" do
      keys = ":3<CR>gg:2<CR>gg:<Up><Up><Up><Up><CR>"
      assert Sim.run("|a\nb\nc", keys) == "a\nb\n|c"
    end

    test "Down comes forward again, and past the newest the line is empty" do
      assert Sim.run("|a\nb\nc", ":3<CR>gg:2<CR>gg:<Up><Up><Down><CR>") == "a\n|b\nc"
      sim = "|a\nb\nc" |> Sim.start() |> Sim.keys(":3<CR>:<Up><Down>")
      assert sim.vim.cmdline.text == ""
    end

    test "searches and commands keep separate histories" do
      sim = "|one two" |> Sim.start() |> Sim.keys("/two<CR>:1<CR>/<Up>")
      assert sim.vim.cmdline.text == "two"
      sim = Sim.keys(sim, "<Esc>:<Up>")
      assert sim.vim.cmdline.text == "1"
    end

    test "a line that was cancelled is not remembered" do
      sim = "|one" |> Sim.start() |> Sim.keys(":1<CR>:99<Esc>:<Up>")
      assert sim.vim.cmdline.text == "1"
    end
  end

  describe "scrolling" do
    setup do
      text = "|" <> Enum.map_join(1..100, "\n", &"line #{&1}")
      {:ok, sim: Sim.start(text, rows: 10)}
    end

    test "the view follows the cursor", %{sim: sim} do
      sim = Sim.keys(sim, "20j")
      view = Sim.view(sim)
      assert Sim.cursor(sim) == {20, 0}
      assert view.top <= 20 and 20 < view.top + view.rows
    end

    test "C-d moves half a screen", %{sim: sim} do
      sim = Sim.keys(sim, "<C-d>")
      assert Sim.view(sim).top == 5
      assert elem(Sim.cursor(sim), 0) in 5..14
    end

    test "zt puts the cursor line at the top", %{sim: sim} do
      sim = Sim.keys(sim, "30Gzt")
      assert Sim.view(sim).top == 29
    end

    test "C-e scrolls and drags the cursor along", %{sim: sim} do
      sim = Sim.keys(sim, "5<C-e>")
      assert Sim.view(sim).top == 5
      assert elem(Sim.cursor(sim), 0) >= 5
    end

    test "G goes to the end and shows it", %{sim: sim} do
      sim = Sim.keys(sim, "G")
      assert Sim.cursor(sim) == {99, 0}
      assert Sim.view(sim).top == 90
    end
  end
end
