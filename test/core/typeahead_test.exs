defmodule VimScenic.Core.TypeaheadTest do
  @moduledoc """
  The keys waiting to be read and the mappings that stand for them, with
  no editor behind them: what `next/4` answers, key by key. (That the
  answers are Neovim's is `test/oracle/mappings_test.exs`.)
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Langmap, Maps, Typeahead, Vim}

  doctest VimScenic.Core.Langmap

  @normal %{modes: [:normal], zero: false, command: true}
  @insert %{modes: [:insert], zero: false, command: false}
  @none %{modes: [], zero: false, command: true}

  defp maps(entries) do
    Enum.reduce(entries, Maps.new(), fn
      {mode, lhs, rhs}, maps -> elem(Maps.put(maps, mode, lhs, rhs), 1)
      {mode, lhs, rhs, opts}, maps -> elem(Maps.put(maps, mode, lhs, rhs, opts), 1)
    end)
  end

  # every key that comes out, until the typeahead waits or is empty
  defp read(ta, tables, expect \\ @normal, opts \\ []) do
    case Typeahead.next(ta, tables, expect, opts) do
      {:key, key, _info, ta} ->
        {keys, how, ta} = read(ta, tables, expect, opts)
        {[key | keys], how, ta}

      {:wait, ta} ->
        {[], :wait, ta}

      {:empty, ta} ->
        {[], :empty, ta}

      {:error, message, ta} ->
        {keys, how, ta} = read(ta, tables, expect, opts)
        {[{:error, message} | keys], how, ta}
    end
  end

  defp typed(keys), do: Typeahead.type(Typeahead.new(), keys)

  describe "the tables" do
    test "a mapping is replaced where it stands, and the newest of the others is first" do
      maps =
        maps([
          {:normal, "a", {:keys, "x"}},
          {:normal, "b", {:keys, "y"}},
          {:normal, "a", {:keys, "z"}}
        ])

      assert [%{lhs: ["b"]}, %{lhs: ["a"], rhs: {:keys, ["z"]}}] = Maps.list(maps, :normal)
    end

    test "the right side is keys or a command" do
      maps =
        maps([
          {:normal, "a", "buffer.save"},
          {:normal, "b", {"menu.open", ["file"]}},
          {:normal, "c", :nop}
        ])

      assert [
               %{rhs: {:keys, []}},
               %{rhs: {:command, "menu.open", ["file"]}},
               %{rhs: {:command, "buffer.save", []}}
             ] =
               Maps.list(maps, :normal)

      assert Maps.keys_for([nil, maps], :normal, "buffer.save") == ["a"]
    end

    test "what cannot be a mapping is refused" do
      assert {:error, "E474: Invalid argument"} = Maps.put(Maps.new(), :normal, "", {:keys, "x"})
      assert {:error, _} = Maps.put(Maps.new(), :nowhere, "a", {:keys, "x"})
      assert {:error, _} = Maps.put(Maps.new(), :normal, "a", 42)
    end

    test "a left side written with a chord is kept as the chord and as the plain key, and listed once" do
      maps = maps([{:normal, "<C-i>", {:keys, "x"}}])
      assert [%{lhs: ["<Tab>"]}] = Maps.list(maps, :normal)
      assert Maps.begins?([maps], [:normal], "<C-i>")
      assert Maps.begins?([maps], [:normal], "<Tab>")
      assert {:ok, gone} = Maps.delete(maps, :normal, "<C-i>")
      refute Maps.any?([gone], [:normal])
    end

    test "delete says when there is nothing to delete, and clear takes a whole mode" do
      maps = maps([{:normal, "a", {:keys, "x"}}, {:insert, "a", {:keys, "y"}}])
      assert Maps.delete(maps, :normal, "b") == :error
      assert Maps.list(Maps.clear(maps, :normal), :normal) == []
      assert Maps.any?([Maps.clear(maps, :normal)], [:insert])
    end

    test "<Leader> is the leader given" do
      {:ok, maps} = Maps.put(Maps.new(), :normal, "<Leader>w", {:keys, "<Leader>x"}, leader: " ")
      assert [%{lhs: [" ", "w"], rhs: {:keys, [" ", "x"]}}] = Maps.list(maps, :normal)
    end
  end

  describe "reading" do
    test "a key with no mapping is itself" do
      assert {["a", "b"], :empty, _} = read(typed(["a", "b"]), [Maps.new()])
    end

    test "a mapping's keys take the place of its left side" do
      maps = maps([{:normal, "Q", {:keys, "dd"}}])
      assert {["x", "d", "d", "y"], :empty, _} = read(typed(["x", "Q", "y"]), [maps])
    end

    test "a mapping to a command comes in a key's place" do
      maps = maps([{:normal, " w", "buffer.save"}])
      assert {[{:command, "buffer.save", []}], :empty, _} = read(typed([" ", "w"]), [maps])
    end

    test "keys that begin a mapping wait, and are read as they are once the wait is over" do
      maps = maps([{:normal, "ab", {:keys, "x"}}])
      assert {[], :wait, ta} = read(typed(["a"]), [maps])
      assert {["a"], :empty, _} = read(Typeahead.timed_out(ta), [maps])
      assert {["x"], :empty, _} = read(Typeahead.type(ta, ["b"]), [maps])
      assert {["a", "c"], :empty, _} = read(Typeahead.type(ta, ["c"]), [maps])
    end

    test "a shorter mapping is taken when the wait for a longer one is over" do
      maps = maps([{:normal, "a", {:keys, "x"}}, {:normal, "ab", {:keys, "y"}}])
      assert {[], :wait, ta} = read(typed(["a"]), [maps])
      assert {["x"], :empty, _} = read(Typeahead.timed_out(ta), [maps])
    end

    test "after a wait is over, what is left may wait again" do
      maps = maps([{:normal, "abc", {:keys, "x"}}, {:normal, "bd", {:keys, "y"}}])
      assert {[], :wait, ta} = read(typed(["a", "b"]), [maps])
      assert {["a"], :wait, ta} = read(Typeahead.timed_out(ta), [maps])
      assert {["y"], :empty, _} = read(Typeahead.type(ta, ["d"]), [maps])
    end

    test "nowait: a buffer's mapping does not wait for the editor's longer one" do
      all = maps([{:normal, "ab", {:keys, "y"}}])
      own = maps([{:normal, "a", {:keys, "x"}, nowait: true}])
      assert {["x"], :empty, _} = read(typed(["a"]), [own, all])
      # without it, it waits
      own = maps([{:normal, "a", {:keys, "x"}}])
      assert {[], :wait, _} = read(typed(["a"]), [own, all])
    end

    test "the right side of a mapping is mapped again only when it says so" do
      maps = maps([{:normal, "x", {:keys, "dd"}}, {:normal, "Q", {:keys, "x"}}])
      assert {["x"], :empty, _} = read(typed(["Q"]), [maps])
      maps = maps([{:normal, "x", {:keys, "dd"}}, {:normal, "Q", {:keys, "x"}, remap: true}])
      assert {["d", "d"], :empty, _} = read(typed(["Q"]), [maps])
    end

    test "a right side that begins with its left side is not mapped there again" do
      maps =
        maps([
          {:insert, "a", {:keys, "ab"}, remap: true},
          {:insert, "b", {:keys, "c"}, remap: true}
        ])

      assert {["a", "c"], :empty, _} = read(typed(["a"]), [maps], @insert)
    end

    test "mappings that stand for each other stop at 'maxmapdepth'" do
      maps =
        maps([{:normal, "x", {:keys, "y"}, remap: true}, {:normal, "y", {:keys, "x"}, remap: true}])

      assert {[{:error, "E223: Recursive mapping"}, "z"], :empty, _} =
               read(typed(["x", "z"]), [maps], @normal, maxmapdepth: 20)
    end

    test "no mapping where none is expected, and none for the 0 of a count" do
      maps = maps([{:normal, "t", {:keys, "x"}}, {:normal, "0", {:keys, "x"}}])
      assert {["t"], :empty, _} = read(typed(["t"]), [maps], @none)
      assert {["0"], :empty, _} = read(typed(["0"]), [maps], %{@normal | zero: true})
      assert {["x"], :empty, _} = read(typed(["0"]), [maps])
    end

    test "only the mappings of the mode expected" do
      maps = maps([{:normal, "w", {:keys, "b"}}, {:operator, "w", {:keys, "e"}}])
      assert {["b"], :empty, _} = read(typed(["w"]), [maps])
      assert {["e"], :empty, _} = read(typed(["w"]), [maps], %{@normal | modes: [:operator]})
      assert {["w"], :empty, _} = read(typed(["w"]), [maps], @insert)
    end

    test ":lmap mappings are for what is typed, not for what a mapping gave" do
      maps = maps([{:lang, "a", {:keys, "α"}}, {:insert, "Q", {:keys, "a"}, remap: true}])
      lang = %{modes: [:insert, :lang], zero: false, command: false}
      assert {["α"], :empty, _} = read(typed(["a"]), [maps], lang)
      assert {["a"], :empty, _} = read(typed(["Q"]), [maps], lang)
    end
  end

  describe "where keys come from" do
    test "typed keys go to the end; a mapping's and a register's to the front" do
      ta = typed(["a"]) |> Typeahead.insert(["x", "y"]) |> Typeahead.type(["b"])
      assert Typeahead.pending(ta) == ["x", "y", "a", "b"]
      assert Typeahead.mapped?(ta)
      refute Typeahead.mapped?(typed(["a"]))
    end

    test "feedkeys: at the end and mapped, or as it says" do
      maps = maps([{:normal, "Q", {:keys, "x"}}])
      assert {["a", "x"], :empty, _} = read(Typeahead.feed(typed(["a"]), ["Q"]), [maps])

      assert {["a", "Q"], :empty, _} =
               read(Typeahead.feed(typed(["a"]), ["Q"], remap: false), [maps])

      assert {["x", "a"], :empty, _} =
               read(Typeahead.feed(typed(["a"]), ["Q"], front: true), [maps])
    end

    test "stuffed keys are read first and are never mapped" do
      maps = maps([{:normal, "Q", {:keys, "x"}}])
      ta = typed(["a"]) |> Typeahead.stuff(["Q"])
      assert {["Q", "a"], :empty, _} = read(ta, [maps])
    end

    test "a failure takes what a mapping put there and leaves what was typed" do
      ta = typed(["a"]) |> Typeahead.insert(["x", "y"]) |> Typeahead.stuff(["s"])
      assert ta |> Typeahead.flush(:mapped) |> Typeahead.pending() == ["a"]
      assert Typeahead.empty?(Typeahead.flush(ta, :all))
    end

    test "inputsave puts the waiting keys aside and inputrestore brings them back" do
      saved = Typeahead.save(typed(["a", "b"]))
      assert Typeahead.empty?(saved)
      {:ok, back} = saved |> Typeahead.type(["c"]) |> Typeahead.flush(:all) |> Typeahead.restore()
      assert Typeahead.pending(back) == ["a", "b"]
      assert Typeahead.restore(back) == :error
    end
  end

  describe "keys a keyboard can tell apart" do
    test "a pressed chord is the plain key when no mapping is for the chord" do
      assert {["<Tab>"], :empty, _} = read(typed(["<C-i>"]), [Maps.new()])
      assert {["<Tab>"], :empty, _} = read(typed(["<C-i>"]), [Maps.new()], @none)
      maps = maps([{:normal, "<Tab>", {:keys, "x"}}])
      assert {["x"], :empty, _} = read(typed(["<C-i>"]), [maps])
      maps = maps([{:normal, "<C-i>", {:keys, "x"}}, {:normal, "<Tab>", {:keys, "y"}}])
      assert {["x"], :empty, _} = read(typed(["<C-i>"]), [maps])
      assert {["y"], :empty, _} = read(typed(["<Tab>"]), [maps])
      maps = maps([{:normal, "a<Tab>", {:keys, "x"}}])
      assert {["x"], :empty, _} = read(typed(["a", "<C-i>"]), [maps])
    end

    test "an Alt chord that is neither mapped nor a command is Escape and the key" do
      assert {["<Esc>", "j"], :empty, _} = read(typed(["<M-j>"]), [Maps.new()])
      assert {["<Esc>", "<Down>"], :empty, _} = read(typed(["<M-Down>"]), [Maps.new()])
      # not where a command takes the key itself, and not when it was not typed
      assert {["<M-j>"], :empty, _} = read(typed(["<M-j>"]), [Maps.new()], @none)
      assert {["<M-j>"], :empty, _} = read(Typeahead.feed(Typeahead.new(), ["<M-j>"]), [Maps.new()])
      # a command of the editor's own keeps its key
      bound = fn key -> key == "<M-x>" end
      assert {["<M-x>"], :empty, _} = read(typed(["<M-x>"]), [Maps.new()], @normal, bound: bound)
      # and the key after the Escape is mapped
      maps = maps([{:normal, "j", {:keys, "x"}}])
      assert {["<Esc>", "x"], :empty, _} = read(typed(["<M-j>"]), [maps])
    end
  end

  describe "'langmap'" do
    test "says what a typed character is where a command is read" do
      {:ok, table} = Langmap.parse("aw,bx")
      opts = [langmap: table]

      assert {["w", "x", "c"], :empty, _} =
               read(typed(["a", "b", "c"]), [Maps.new()], @normal, opts)

      assert {["a"], :empty, _} = read(typed(["a"]), [Maps.new()], @insert, opts)
      assert {["a"], :empty, _} = read(typed(["a"]), [Maps.new()], %{@none | command: false}, opts)
    end

    test "comes before mappings, and leaves what a mapping gave alone unless 'langremap'" do
      {:ok, table} = Langmap.parse("ax")
      maps = maps([{:normal, "x", {:keys, "dd"}}, {:normal, "Q", {:keys, "a"}}])
      assert {["d", "d"], :empty, _} = read(typed(["a"]), [maps], @normal, langmap: table)
      assert {["a"], :empty, _} = read(typed(["Q"]), [maps], @normal, langmap: table)

      assert {["x"], :empty, _} =
               read(typed(["Q"]), [maps], @normal, langmap: table, langremap: true)
    end
  end

  describe "what the interpreter expects of the next key" do
    defp after_keys(keys, mode \\ :normal) do
      vim =
        Enum.reduce(keys, %{Vim.new() | mode: mode}, fn key, vim -> elem(Vim.feed(vim, key), 0) end)

      Vim.expects(vim)
    end

    test "a command: Normal mode's mappings, after a count and a register too" do
      assert after_keys([]) == %{map: :normal, zero: false, command: true}
      assert after_keys(["3"]) == %{map: :normal, zero: true, command: true}
      assert after_keys(["\"", "a"]) == %{map: :normal, zero: false, command: true}
      assert after_keys([], :visual).map == :visual
    end

    test "after an operator: the operator-pending ones" do
      assert after_keys(["d"]).map == :operator
      assert after_keys(["d", "2"]) == %{map: :operator, zero: true, command: true}
      assert after_keys(["g", "U"]).map == :operator
    end

    test "nothing where a command takes the key itself" do
      for keys <- [["\""], ["f"], ["g"], ["z"], ["<C-w>"], ["d", "i"], ["d", "f"], ["r"], ["m"]] do
        assert after_keys(keys).map == nil, inspect(keys)
      end

      # the character f, t and r take is text
      refute after_keys(["f"]).command
      refute after_keys(["d", "t"]).command
      assert after_keys(["g"]).command
    end

    test "Insert mode and the command line: their own, and text" do
      assert after_keys(["i"]) == %{map: :insert, zero: false, command: false}
      assert after_keys(["i", "<C-r>"]).map == nil
      assert after_keys([":"]) == %{map: :cmdline, zero: false, command: false}
    end

    test "a mapped command takes the count and the register typed before it" do
      vim = Enum.reduce(["\"", "a", "3"], Vim.new(), fn key, vim -> elem(Vim.feed(vim, key), 0) end)

      assert {vim, [{:command, "buffer.save", [], 3}]} =
               Vim.feed(vim, {:command, "buffer.save", []})

      assert vim.keys == []
      assert {vim.count, vim.register} == {3, "a"}
    end
  end
end
