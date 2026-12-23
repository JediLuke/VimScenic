defmodule VimScenic.Core.JumpsTest do
  @moduledoc """
  The jump list and the change list with no editor behind them
  (`VimScenic.Core.Jumps`), and the buffer's side of them: what counts as
  a jump, how the lists follow the text, and what `g;` says at either end.
  What Neovim does with the same keys is in `test/oracle/jumps_test.exs`.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Buffer, Jumps}
  alias VimScenic.Sim

  defp place(line, col \\ 0, file \\ nil), do: %{at: {line, col}, file: file}
  defp lines(jumps), do: Enum.map(jumps, &elem(&1.at, 0))

  describe "push/4" do
    test "adds the place, and leaves the window past the newest" do
      assert {[%{at: {3, 1}}], 1} = Jumps.push([], 0, place(3, 1), false)
      {jumps, index} = Jumps.push([place(1), place(2)], 0, place(9), false)
      assert {lines(jumps), index} == {[1, 2, 9], 3}
    end

    test "with stack, drops what lay after the place the window had gone back to" do
      list = [place(1), place(2), place(3), place(4)]
      {jumps, index} = Jumps.push(list, 1, place(9), true)
      assert {lines(jumps), index} == {[1, 2, 9], 3}
      # at the newest place, or past it, there is nothing ahead to drop
      {jumps, index} = Jumps.push(list, 3, place(9), true)
      assert {lines(jumps), index} == {[1, 2, 3, 4, 9], 5}
    end

    test "a full list loses its oldest place" do
      full = for l <- 1..Jumps.size(), do: place(l)
      {jumps, index} = Jumps.push(full, Jumps.size(), place(500), false)
      assert length(jumps) == Jumps.size()
      assert {hd(lines(jumps)), List.last(lines(jumps)), index} == {2, 500, Jumps.size()}
    end
  end

  describe "cleanup/4" do
    test "keeps the later of two places on one line of one file" do
      list = [place(1), place(2), place(1, 5), place(3)]
      assert {[%{at: {2, 0}}, %{at: {1, 5}}, %{at: {3, 0}}], 3} = Jumps.cleanup(list, 4, 9, false)
      # the same line of another file is another place
      list = [place(1), place(1, 0, :other)]
      assert {^list, 2} = Jumps.cleanup(list, 2, 9, false)
    end

    test "the window stays at its place as the places before it go" do
      list = [place(1), place(2), place(1), place(3)]
      assert {jumps, 1} = Jumps.cleanup(list, 2, 9, false)
      assert lines(jumps) == [2, 1, 3]
    end

    test "with stack only a place right before its like goes" do
      list = [place(1), place(2), place(1), place(1)]
      assert {jumps, 3} = Jumps.cleanup(list, 4, 9, true)
      assert lines(jumps) == [1, 2, 1]
    end

    test "past the newest place, a newest place on the cursor's line goes" do
      assert {[%{at: {1, 0}}], 1} = Jumps.cleanup([place(1), place(4)], 2, 4, false)
      # not when the window has gone back, and not a place in another file
      assert {[_, _], 1} = Jumps.cleanup([place(1), place(4)], 1, 4, false)
      assert {[_, _], 2} = Jumps.cleanup([place(1), place(4, 0, :other)], 2, 4, false)
    end
  end

  describe "move/5" do
    test "the first step back adds where the cursor is, and steps over it" do
      list = [place(1), place(3)]
      assert {:ok, %{at: {3, 0}}, jumps, 1, true} = Jumps.move(list, 2, -1, place(7, 2), false)
      assert lines(jumps) == [1, 3, 7]
      assert {:ok, %{at: {1, 0}}, ^jumps, 0, false} = Jumps.move(jumps, 1, -1, place(3), false)
      assert {:ok, %{at: {7, 2}}, ^jumps, 2, false} = Jumps.move(jumps, 0, 2, place(1), false)
    end

    test "goes nowhere past either end, and the list is tidied all the same" do
      assert {:none, [], 0, false} = Jumps.move([], 0, -1, place(0), false)
      list = [place(1), place(3)]
      assert {:none, ^list, 2, false} = Jumps.move(list, 2, -3, place(7), false)
      assert {:none, ^list, 2, false} = Jumps.move(list, 2, 1, place(7), false)
      # (the newest place was the cursor's line: gone, and with it the way back)
      assert {:none, [], 0, false} = Jumps.move([place(7)], 1, -1, place(7), false)
    end

    test "a full list that loses its oldest place may be too short for the count" do
      full = for l <- 1..Jumps.size(), do: place(l)
      size = Jumps.size()
      assert {:none, jumps, index, true} = Jumps.move(full, size, -size, place(500), false)
      assert {length(jumps), index} == {size, size - 1}
    end
  end

  describe "forget/3" do
    test "takes out the places of a buffer that is gone, and the window stays at its place" do
      list = [place(1, 0, :gone), place(2), place(3, 0, :gone), place(4), place(5, 0, :gone)]
      assert {jumps, 1} = Jumps.forget(list, 3, :gone)
      assert lines(jumps) == [2, 4]
      assert {^jumps, 2} = Jumps.forget(list, 5, :gone)
      assert {^jumps, 0} = Jumps.forget(list, 0, :gone)
      assert {^list, 3} = Jumps.forget(list, 3, :other)
    end
  end

  describe "change/3" do
    test "stops at either end, and says so when it is there already" do
      assert Jumps.change(0, 0, -1) == :empty
      assert Jumps.change(3, 3, -1) == {:ok, 2}
      assert Jumps.change(3, 2, -9) == {:ok, 0}
      assert Jumps.change(3, 0, -1) == :start
      assert Jumps.change(3, 0, 9) == {:ok, 2}
      assert Jumps.change(3, 2, 1) == :end
    end
  end

  # ── the buffer's side ───────────────────────────────────────────────────

  @text "one two three\n  four five\nsix\n\nseven eight\nnine\nten\neleven"

  defp sim(text \\ @text), do: Sim.start({String.split(text, "\n"), {0, 0}})
  defp jumps(sim), do: jumplist(Buffer.jumplist(sim.buf, Sim.view_id()))
  defp jumplist({places, index}), do: {Enum.map(places, & &1.at), index}
  defp changes(sim), do: Buffer.changelist(sim.buf, Sim.view_id())

  describe "what is a jump" do
    test "G, a search, a mark, a paragraph, % and the screen lines are; j and w are not" do
      for {keys, from} <- [
            {"G", {0, 0}},
            {"/six<CR>", {0, 0}},
            {"jma3G`a", {2, 0}},
            {"}", {0, 0}},
            {"L", {0, 0}},
            {"3Gm'gg", {2, 0}}
          ] do
        {places, _} = sim() |> Sim.keys(keys) |> jumps()
        assert List.last(places) == from, keys
      end

      assert {[], 0} = sim() |> Sim.keys("jjwwe$0") |> jumps()
    end

    test "a jump to where the cursor already is leaves no place behind" do
      assert {[], 0} = sim() |> Sim.keys("gg") |> jumps()
      assert {[{0, 0}], 1} = sim() |> Sim.keys("3G3G") |> jumps()
    end
  end

  describe "the lists follow the text" do
    test "lines put above carry the places down, and lines taken bring them up" do
      s = Sim.keys(sim(), "3Gx5GggOnew<Esc>")
      assert {[{1, 0}, {3, 0}, {5, 0}], 3} = jumps(s)
      assert {[{3, 0}, {0, 2}], 2} = changes(s)

      s = Sim.keys(sim(), "5Gx7Ggg2dd")
      assert {[{0, 0}, {2, 0}, {4, 0}], 3} = jumps(s)
      assert {[{2, 0}, {0, 0}], 2} = changes(s)
    end

    test "a place on a line that is deleted stays where the line was" do
      s = Sim.keys(sim(), "3GxGgg3dd")
      assert {[{0, 0}, {4, 0}], 2} = jumps(s)
      assert {[{0, 0}], 1} = changes(s)
    end

    test "a place on a line that is gone cannot be gone to, but the window is at it" do
      s = Sim.keys(sim("one\ntwo\nthree"), "jdjg;")
      assert Sim.cursor(s) == {0, 0}
      assert {[{1, 0}], 0} = changes(s)

      # the jump list the same: CTRL-O steps to the place and stays put
      s = Sim.keys(sim("one\ntwo\nthree"), "Gggjdj<C-o>")
      assert Sim.cursor(s) == {0, 0}
      assert {[{1, 0}, {0, 0}], 0} = jumps(s)
    end

    test "a view that is not there has no lists" do
      buf = sim().buf
      assert Buffer.jumplist(buf, :nobody) == {[], 0}
      assert Buffer.take_jumps(buf, :nobody, true) == {[], 0}
      assert Buffer.changelist(buf, :nobody) == {[], 0}
    end
  end

  describe "the change list" do
    test "changes near each other on one line are one place" do
      assert {[{0, 2}], 1} = sim() |> Sim.keys("xlxlx") |> changes()
      assert {[{0, 0}, {1, 0}], 2} = sim() |> Sim.keys("xjx") |> changes()

      long = String.duplicate("x", 90)
      assert {[{0, 89}, {0, 0}], 2} = sim("") |> Sim.keys("i#{long}<Esc>0x") |> changes()
    end

    test "only the first change of a command may add a place" do
      # typing is one command: its changes move the one place
      assert {[{1, 2}], 1} = sim("") |> Sim.keys("ione<CR>two<Esc>") |> changes()
    end

    test "a list of a hundred places loses its oldest" do
      text = Enum.map_join(1..120, "\n", &"line #{&1}")
      s = Enum.reduce(1..110, sim(text), fn _, s -> Sim.keys(s, "xj") end)
      {places, index} = changes(s)
      assert {length(places), index, hd(places)} == {100, 100, {10, 0}}
    end
  end

  describe "gi" do
    test "inserts where Insert mode was left, and at the cursor when it never was" do
      s = Sim.keys(sim("one two"), "wix<Esc>0giy<Esc>")
      assert Sim.text(s) == "one xytwo"
      assert Sim.text(Sim.keys(sim("one two"), "wgiy<Esc>")) == "one ytwo"
    end

    test "a place past the end of its line, or of the text, is the nearest there is" do
      s = Sim.keys(sim("one two\nlast"), "GAxyz<Esc>ggdGgi!<Esc>")
      assert Sim.text(s) == "!"
    end

    test "said again with . it inserts at the cursor" do
      assert Sim.text(Sim.keys(sim(""), "gione<Esc>.")) == "ononee"
    end
  end
end
