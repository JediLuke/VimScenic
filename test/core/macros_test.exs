defmodule VimScenic.Core.MacrosTest do
  @moduledoc """
  The parts recording and running a register are made of, with no editor
  behind them: what the typeahead keeps of typed keys, how a register's
  text becomes keys, what the interpreter makes of `q` and `@`, and how a
  buffer joins the changes of keys that were not typed into one undo step.
  (That they add up to what Neovim does is `test/oracle/macros_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Buffer, Maps, Registers, Text, Typeahead, Vim}
  alias VimScenic.Sim

  @normal %{modes: [:normal], zero: false, command: true}
  @text %{modes: [], zero: false, command: false, text: true}

  # read every key that is waiting, as the interpreter would in Normal mode
  defp drain(ta, tables \\ [], expect \\ @normal, acc \\ []) do
    case Typeahead.next(ta, tables, expect, []) do
      {:key, key, _info, ta} -> drain(ta, tables, expect, [key | acc])
      {_, ta} -> {Enum.reverse(acc), ta}
    end
  end

  describe "a recording" do
    test "keeps the keys that are typed, and leaves out those of the last reading" do
      ta = Typeahead.record(Typeahead.new())
      assert Typeahead.recording?(ta)
      {_, ta} = ta |> Typeahead.type(~w(x j q)) |> drain()
      assert {~w(x j), ta} = Typeahead.recorded(ta)
      refute Typeahead.recording?(ta)
    end

    test "keeps the keys of a mapping's left side, not what they stand for" do
      {:ok, maps} = Maps.put(%Maps{}, :normal, ",d", {:keys, "dd"})
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type([",", "d", "x", "q"])
      {read, ta} = drain(ta, [maps])
      assert read == ~w(d d x q)
      assert {[",", "d", "x"], _} = Typeahead.recorded(ta)
    end

    test "does not keep what a register or a script put in" do
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.run(~w(x x), "a")
      {_, ta} = ta |> Typeahead.type(~w(j q)) |> drain()
      assert {["j"], _} = Typeahead.recorded(ta)
    end

    test "keeps an <Ignore> after a character read as text, with the next reading" do
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type(["f"])
      {["f"], ta} = drain(ta)
      {["z"], ta} = ta |> Typeahead.type(["z"]) |> drain([], @text)
      {["x"], ta} = ta |> Typeahead.type(["x"]) |> drain()
      {["q"], ta} = ta |> Typeahead.type(["q"]) |> drain()
      assert {["f", "z", "<Ignore>", "x"], _} = Typeahead.recorded(ta)

      # a q right after the character takes the <Ignore> with it
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type(["f"])
      {_, ta} = drain(ta)
      {_, ta} = ta |> Typeahead.type(["z"]) |> drain([], @text)
      {_, ta} = ta |> Typeahead.type(["q"]) |> drain()
      assert {["f", "z"], _} = Typeahead.recorded(ta)
    end

    test "is told of a character read as text that no key brought" do
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type(["."])
      {_, ta} = drain(ta)
      {_, ta} = ta |> Typeahead.ignore() |> Typeahead.type(["0"]) |> drain()
      {_, ta} = ta |> Typeahead.type(["q"]) |> drain()
      assert {[".", "<Ignore>", "0"], _} = Typeahead.recorded(ta)
      # with no recording on there is nothing to tell
      assert Typeahead.ignore(Typeahead.new()) == Typeahead.new()

      # more was read after the character that no key brought: the q that
      # comes next does not take the <Ignore> with it
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type(["."])
      {_, ta} = drain(ta)
      {_, ta} = ta |> Typeahead.ignore(true) |> Typeahead.type(["q"]) |> drain()
      assert {[".", "<Ignore>"], _} = Typeahead.recorded(ta)
    end
  end

  describe "a register being run" do
    test "is read before what was typed, and is the one being executed until a typed key is read" do
      ta = Typeahead.new() |> Typeahead.type(["j"]) |> Typeahead.run(~w(x x), "a")
      assert Typeahead.executing(ta) == "a"
      {:key, "x", %{typed: false}, ta} = Typeahead.next(ta, [], @normal, [])
      assert Typeahead.executing(ta) == "a"
      {:key, "x", _, ta} = Typeahead.next(ta, [], @normal, [])
      {:key, "j", %{typed: true}, ta} = Typeahead.next(ta, [], @normal, [])
      assert Typeahead.executing(ta) == nil
    end

    test "is no longer being executed once no key is left" do
      ta = Typeahead.run(Typeahead.new(), ["x"], "a")
      {["x"], ta} = drain(ta)
      assert Typeahead.executing(ta) == nil
    end

    test "is dropped when a command fails, with what was left of its count" do
      ta = Typeahead.new() |> Typeahead.type(["j"]) |> Typeahead.run(~w(x x), "a")
      assert Typeahead.pending(Typeahead.flush(ta, :mapped)) == ["j"]
    end

    test "can be kept from mappings" do
      {:ok, maps} = Maps.put(%Maps{}, :normal, "x", {:keys, "dd"})
      assert {~w(d d), _} = Typeahead.new() |> Typeahead.run(["x"], "a") |> drain([maps])

      assert {["x"], _} =
               Typeahead.new() |> Typeahead.run(["x"], ":", remap: false) |> drain([maps])
    end
  end

  describe "text_ahead/4" do
    test "takes the plain characters that are waiting, and stops at any other key" do
      ta = Typeahead.run(Typeahead.new(), ~w(e l l o <Esc> x), "a")
      assert {"ello", ta} = Typeahead.text_ahead(ta, [], [:insert], 99)
      assert Typeahead.pending(ta) == ["<Esc>", "x"]
      assert {"", ^ta} = Typeahead.text_ahead(ta, [], [:insert], 99)
    end

    test "takes no more than it is told to, no character of more bytes, and no <" do
      ta = Typeahead.run(Typeahead.new(), ~w(a b c d), "a")
      assert {"ab", ta} = Typeahead.text_ahead(ta, [], [:insert], 2)
      assert Typeahead.pending(ta) == ~w(c d)

      assert {"a", _} =
               Typeahead.new()
               |> Typeahead.run(["a", "é", "b"], "a")
               |> Typeahead.text_ahead([], [:insert], 99)

      assert {"a", _} =
               Typeahead.new()
               |> Typeahead.run(["a", "<", "b"], "a")
               |> Typeahead.text_ahead([], [:insert], 99)
    end

    test "leaves a character a mapping might stand for, and takes it when it may not be mapped" do
      {:ok, maps} = Maps.put(%Maps{}, :insert, "jk", {:keys, "<Esc>"})
      ta = Typeahead.run(Typeahead.new(), ~w(a b), "a")
      assert {"", _} = Typeahead.text_ahead(ta, [maps], [:insert], 99)
      ta = Typeahead.run(Typeahead.new(), ~w(a b), ":", remap: false)
      assert {"ab", _} = Typeahead.text_ahead(ta, [maps], [:insert], 99)
    end

    test "keeps typed characters it takes for a recording, each a reading of its own" do
      ta = Typeahead.new() |> Typeahead.record() |> Typeahead.type(~w(a b <Esc> q))
      {"ab", ta} = Typeahead.text_ahead(ta, [], [:insert], 99)
      {_, ta} = drain(ta)
      assert {["a", "b", "<Esc>"], _} = Typeahead.recorded(ta)
    end

    test "keys that are never mapped are read first, the plain ones at their front together" do
      ta = Typeahead.new() |> Typeahead.run(["a"], "a") |> Typeahead.stuff(~w(x y <Esc> z))
      assert {"xy", rest} = Typeahead.text_ahead(ta, [], [:insert], 99)
      assert rest.stuffed == ["<Esc>", "z"]
      assert rest.keys == ta.keys

      # (no more than asked for, and nothing where a key that is no text is first)
      assert {"x", %{stuffed: ["y", "<Esc>", "z"]}} = Typeahead.text_ahead(ta, [], [:insert], 1)
      assert {"", ^rest} = Typeahead.text_ahead(rest, [], [:insert], 99)
      assert Typeahead.stuffed?(rest)
      refute Typeahead.stuffed?(Typeahead.new())
    end
  end

  describe "the registers" do
    test "a recording is the register's text, as characters, and the unnamed register stays" do
      regs = Registers.new() |> Registers.yank(nil, %{text: "word", linewise: false})
      regs = Registers.record(regs, "a", "xj")
      assert Registers.get(regs, "a") == %{text: "xj", linewise: false}
      assert Registers.get(regs, "\"") == %{text: "word", linewise: false}
    end

    test "a capital adds to the last line of what the register holds, whatever it holds" do
      regs = Registers.new() |> Registers.record("a", "x") |> Registers.record("A", "j")
      assert Registers.get(regs, "a") == %{text: "xj", linewise: false}
      regs = Registers.record(Registers.new(), "B", "x")
      assert Registers.get(regs, "b") == %{text: "x", linewise: false}
      regs = Registers.new() |> Registers.yank("c", %{text: "one\ntwo", linewise: true})

      assert Registers.get(Registers.record(regs, "C", "x"), "c") == %{
               text: "one\ntwox",
               linewise: true
             }
    end

    test "the name \" is register 0" do
      regs = Registers.record(Registers.new(), "\"", "x")
      assert Registers.get(regs, "0") == %{text: "x", linewise: false}
    end

    test "a register's keys: its text, a line break between lines, and after whole lines" do
      assert Registers.keys(nil) == nil
      assert Registers.keys(%{text: "ix\e", linewise: false}) == ["i", "x", "<Esc>"]
      assert Registers.keys(%{text: "x\nx", linewise: false}) == ["x", "<NL>", "x"]
      assert Registers.keys(%{text: "dd", linewise: true}) == ["d", "d", "<NL>"]
      assert Registers.keys(%{text: "", linewise: false}) == []
    end
  end

  describe "the keys q and @" do
    defp feed(keys, st \\ Vim.new(), ctx \\ %{}) do
      Enum.reduce(keys, {st, []}, fn key, {st, _} -> Vim.feed(st, key, ctx) end)
    end

    test "q and a register begin a recording, and q ends it" do
      assert {%{recording: "a"} = st, [{:buf, :escape, nil}, {:record, :start, "a"}]} =
               feed(~w(q a))

      assert {%{recording: false}, [{:buf, :escape, nil}, {:record, :stop, "a"}]} = feed(["q"], st)
    end

    test "a name that is no register is a command that failed" do
      assert {%{recording: false, keys: []}, [{:buf, :beep, nil}]} = feed(~w(q _))
      assert {%{recording: false}, [{:buf, :beep, nil}]} = feed(~w(q .))
    end

    test "@ and a register run it, with the count" do
      assert {_, [{:buf, :escape, nil}, {:execute, "a", 1}]} = feed(~w(@ a))
      assert {_, [{:buf, :escape, nil}, {:execute, "@", 3}]} = feed(~w(3 @ @))
      assert {_, [{:buf, :escape, nil}, {:execute, ":", 1}]} = feed(~w(@ :))
    end

    test "in Visual mode they do the same, and the selection stays" do
      {st, _} = feed(["v"])
      assert {%{mode: :visual}, [{:buf, :escape, nil}, {:execute, "a", 1}]} = feed(~w(@ a), st)
      assert {%{mode: :visual, recording: "b"}, _} = feed(~w(q b), st)
    end

    test "while a register is being run q does nothing and takes no name" do
      assert {%{keys: [], recording: false}, []} = feed(["q"], Vim.new(), %{executing: "a"})
    end

    test "@= asks for an expression, and what it comes to is run" do
      {st, []} = feed(~w(2 @ =))
      assert st.mode == :cmdline
      {_, cmds} = feed(["x", "<CR>"], st)
      assert cmds == [{:expression, "x"}, {:execute, "=", 2}]
    end

    test "<Ignore> is nothing, and what was half typed stays" do
      {st, []} = feed(["d"])
      assert {^st, []} = Vim.feed(st, "<Ignore>", %{})
      {insert, _} = feed(["i"])
      assert {^insert, []} = Vim.feed(insert, "<Ignore>", %{})
    end

    test "a change said again that took a character as text tells a recording so" do
      {st, _} = feed(~w(d f x))
      st = Vim.succeeded(st)
      assert {_, [{:record, :ignore}, {:buf, {:operate, :delete, _, _}, nil}]} = feed(["."], st)
      {st, _} = feed(~w(r x))
      assert {_, [{:record, :ignore} | _]} = feed(["."], Vim.succeeded(st))
      {st, _} = feed(~w(d w))
      assert {_, [{:buf, _, nil}]} = feed(["."], Vim.succeeded(st))
      # (a change that then typed text read that text after the character)
      {st, _} = feed(~w(c f x y <Esc>))
      assert {_, [{:record, :ignored} | _]} = feed(["."], Vim.succeeded(st))
    end
  end

  describe "undo steps of keys that were not typed" do
    defp buffer(text) do
      text
      |> String.split("\n")
      |> Text.new()
      |> Buffer.new(blank: false)
      |> Buffer.attach(:v, rows: 10, cols: 40)
    end

    defp run(buf, cmds), do: Enum.reduce(cmds, buf, &elem(Buffer.apply(&2, :v, &1), 0))
    defp lines(buf), do: buf.text |> Text.lines() |> Enum.join("\n")
    @x {:operate, :delete, {:motion, :right}, nil}

    test "a command that joins is one step with the command before it" do
      buf = run(buffer("abcdef"), [@x, {:joined, @x}, {:joined, @x}])
      assert lines(buf) == "def"
      assert length(buf.undo) == 1
      buf = run(buf, [{:undo, nil}])
      assert lines(buf) == "abcdef"
      assert lines(run(buf, [{:redo, nil}])) == "def"
    end

    test "a command that does not join ends the step, whether or not it changes anything" do
      buf = run(buffer("abcdef"), [@x, {:move, :right, nil}, {:joined, @x}])
      assert length(buf.undo) == 2
      assert lines(run(buf, [{:undo, nil}])) == "bcdef"
    end

    test "nothing joins a step once there has been an undo or a redo" do
      buf = run(buffer("abcdef"), [@x, @x, {:undo, nil}, {:joined, @x}])
      assert length(buf.undo) == 2
      buf = run(buffer("abcdef"), [@x, {:undo, nil}, {:redo, nil}, {:joined, @x}])
      assert length(buf.undo) == 2
    end

    test "what was typed in Insert mode by a command that joins is part of the step" do
      buf =
        run(buffer("abc"), [
          @x,
          {:joined, {:insert_begin, :before}},
          {:joined, {:insert_text, "xy"}},
          {:joined, :insert_end},
          {:joined, {:move, :right, nil}}
        ])

      assert lines(buf) == "xybc"
      assert length(buf.undo) == 1
      assert lines(run(buf, [{:undo, nil}])) == "abc"
    end

    test "undo puts the cursor where it was when the first command of them began" do
      buf = run(buffer("abcdef"), [{:move, :right, 3}])
      # a motion that was typed, then changes that were not
      buf = run(buf, [{:move, :line_start, nil}, {:joined, @x}, {:joined, @x}])
      assert buf.views[:v].cursor == {0, 0}
      buf = run(buf, [{:undo, nil}])
      assert {lines(buf), buf.views[:v].cursor} == {"abcdef", {0, 3}}
    end

    test "an undo that joins takes back the changes it joins and no more, whatever its count" do
      buf = run(buffer("abcdef"), [@x, @x, {:joined, @x}, {:joined, {:undo, 5}}])
      assert lines(buf) == "bcdef"
    end

    test "an undo or a redo of more steps than there are does those there are, and fails" do
      buf = run(buffer("abcdef"), [@x, @x])
      assert {buf, %{error: ""}} = Buffer.apply(buf, :v, {:undo, 5})
      assert lines(buf) == "abcdef"
      assert {buf, %{error: ""}} = Buffer.apply(buf, :v, {:redo, 5})
      assert lines(buf) == "cdef"
      assert {_, %{error: nil}} = Buffer.apply(buf, :v, {:undo, 2})
    end

    test "a mark that is set is not put back by an undo of the change before it" do
      buf = run(buffer("one\ntwo\nthree"), [{:set_mark, "a", {2, 0}}])
      # the change takes the mark's line; the mark is then set again, on a
      # line the undo takes away; the undo does not bring the old one back
      buf = run(buf, [{:move, :down, 2}, {:operate, :delete, :line, nil}, {:set_mark, "a", {1, 0}}])
      buf = run(buf, [{:undo, nil}])
      assert Buffer.marks(buf, :v)["a"] == {1, 0}

      # with the mark left alone, the undo puts it back
      buf = run(buffer("one\ntwo\nthree"), [{:set_mark, "a", {2, 0}}])
      buf = run(buf, [{:move, :down, 2}, {:operate, :delete, :line, nil}, {:undo, nil}])
      assert Buffer.marks(buf, :v)["a"] == {2, 0}
    end
  end

  describe "a mapping's changes" do
    test "are one undo step, and undo goes back to where the key was typed" do
      sim = Sim.start("one |two three") |> Sim.map(:normal, "Z", {:keys, "0xwx"})
      sim = Sim.keys(sim, "Z")
      assert Sim.render(sim) == "ne |wo three"
      assert Sim.render(Sim.keys(sim, "u")) == "one |two three"
    end
  end
end
