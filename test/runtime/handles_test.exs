defmodule VimScenic.Runtime.HandlesTest do
  @moduledoc """
  The numbers scripts and Ex commands name buffers and windows by, and the
  variables that belong to the editor, a buffer, a window and a tab page.
  """
  use VimScenic.EditorCase

  @moduletag files: %{"a.txt" => "one\n", "b.txt" => "two\n", "c.txt" => "three\n"}

  defp numbers, do: for(b <- buffers(), b.listed, do: {b.id, b.name})

  defp ls do
    ex("ls")
    for line <- String.split(message(), "\n"), do: line |> String.trim() |> String.split() |> hd()
  end

  describe "buffer numbers" do
    test "are given once: closing a buffer does not free its number", %{dir: _dir} do
      ex("e a.txt")
      ex("e b.txt")
      ex("e c.txt")
      assert [{a, "a.txt"}, {b, "b.txt"}, {c, "c.txt"}] = numbers()
      assert ls() == Enum.map([a, b, c], &to_string/1)

      ex("bd #{b}")
      assert numbers() == [{a, "a.txt"}, {c, "c.txt"}]
      assert ls() == Enum.map([a, c], &to_string/1)

      # opened again, the file is a new buffer with a new number
      ex("e b.txt")
      assert [{^a, "a.txt"}, {^c, "c.txt"}, {again, "b.txt"}] = numbers()
      assert again > c
      # and :b N still means what it meant
      ex("b #{a}")
      assert pane().name == "a.txt"
    end

    test "are given to the tree and the lists too, which :ls leaves out" do
      ex("e a.txt")
      ex("Tree")
      tree = Enum.find(buffers(), &(&1.kind == :list))
      assert is_integer(tree.id)
      refute tree.listed
      refute to_string(tree.id) in ls()
      # the help page has a number and is not listed either
      ex("Tree")
      ex("help")
      help = Enum.find(buffers(), &(&1.name == "[Help]"))
      refute help.listed
      refute to_string(help.id) in ls()
      ex("q")
      # :bn goes round the buffers that are listed
      ex("e b.txt")
      seen = for _ <- 1..4, do: ex("bn") && pane().name
      assert Enum.sort(Enum.uniq(seen)) == ["a.txt", "b.txt"]
    end
  end

  describe "windows" do
    test "have an id that is theirs alone, and a number that is their place" do
      ex("e a.txt")
      assert [%{winid: 1000, winnr: 1}] = panes()
      ex("vs")
      ex("vs")
      assert Enum.map(panes(), & &1.winid) |> Enum.sort() == [1000, 1001, 1002]
      assert Enum.map(panes(), & &1.winnr) == [1, 2, 3]

      # close the middle one: the ids stay, the numbers close up
      middle = Enum.at(panes(), 1)
      keys("<C-w>h")
      assert pane().winid == middle.winid
      ex("close")
      assert Enum.map(panes(), & &1.winnr) == [1, 2]
      refute middle.winid in Enum.map(panes(), & &1.winid)

      # a window opened now is given an id no window has had
      ex("vs")
      assert Enum.max(Enum.map(panes(), & &1.winid)) == 1003
    end
  end

  describe "variables" do
    test "the editor's hold any term, and are read back, listed and deleted" do
      assert get_var(:g, "nothing") == nil
      assert get_var(:g, "nothing", :fallback) == :fallback
      assert :ok = set_var(:g, "answer", 42)
      assert :ok = set_var(:g, "fun", &String.upcase/1)
      assert :ok = set_var(:g, "nil_is_a_value", nil)
      assert get_var(:g, "answer") == 42
      assert get_var(:g, "fun").("x") == "X"
      assert get_var(:g, "nil_is_a_value", :fallback) == nil
      assert Map.keys(vars(:g)) |> Enum.sort() == ["answer", "fun", "nil_is_a_value"]
      assert :ok = del_var(:g, "answer")
      assert get_var(:g, "answer") == nil
      assert del_var(:g, "answer") == {:error, "E108: No such variable: \"g:answer\""}
    end

    test "a buffer's are its own, and go when it goes" do
      ex("e a.txt")
      a = pane().buffer
      set_var(:b, "kind", :first)
      ex("e b.txt")
      assert get_var(:b, "kind") == nil
      set_var(:b, "kind", :second)
      assert get_var({:b, a}, "kind") == :first
      ex("b a.txt")
      assert get_var(:b, "kind") == :first

      ex("bd b.txt")
      ex("bd!")
      assert set_var({:b, a}, "kind", :gone) == {:error, "E86: Buffer #{a} does not exist"}
      assert get_var({:b, a}, "kind") == nil
    end

    test "b:changedtick counts the changes to the buffer, and cannot be written" do
      ex("e a.txt")
      before = get_var(:b, "changedtick")
      keys("x")
      assert get_var(:b, "changedtick") == before + 1
      keys("u")
      assert get_var(:b, "changedtick") == before + 2
      keys("yyl")
      assert get_var(:b, "changedtick") == before + 2

      assert pane().buffer
             |> then(&Enum.find(buffers(), fn b -> b.id == &1 end))
             |> Map.fetch!(:changedtick) == before + 2

      assert set_var(:b, "changedtick", 0) ==
               {:error, "E46: Cannot change read-only variable \"b:changedtick\""}

      assert del_var(:b, "changedtick") == {:error, "E795: Cannot delete variable b:changedtick"}
      assert "changedtick" in Map.keys(vars(:b))
    end

    test "a window's are its own, by its id, and go when it goes" do
      ex("e a.txt")
      set_var(:w, "side", :left)
      ex("vs")
      assert get_var(:w, "side") == nil
      set_var(:w, "side", :right)
      [left, right] = Enum.sort(Enum.map(panes(), & &1.winid))
      assert get_var({:w, left}, "side") == :left
      assert get_var({:w, right}, "side") == :right
      # they stay with the window when it shows another buffer
      ex("e b.txt")
      assert get_var(:w, "side") == :right

      ex("close")

      assert set_var({:w, right}, "side", :gone) ==
               {:error, "E957: Invalid window number: #{right}"}
    end

    test "the tab page has its own" do
      assert :ok = set_var(:t, "name", "work")
      assert get_var(:t, "name") == "work"
      assert get_var(:g, "name") == nil
    end
  end

  describe "what belongs to a buffer" do
    test "a key binding of a buffer's own is that buffer's, comes first, and goes with it" do
      ex("e a.txt")
      a = pane().buffer
      assert :ok = map(:normal, "Q", {:keys, "x"}, buffer: true)
      # the buffer's own binding is found before the editor's
      assert :ok = map(:normal, "X", {:keys, "ix<Esc>"})
      assert :ok = map(:normal, "X", {:keys, "A!<Esc>"}, buffer: a)
      keys("Q")
      assert text() == "ne"
      keys("X")
      assert text() == "ne!"

      # in another buffer Q is unbound and X is the editor's
      ex("e b.txt")
      keys("Q")
      assert text() == "two"
      keys("X")
      assert text() == "xtwo"

      # unbound from the buffer, the editor's shows through again
      assert :ok = unmap(:normal, "X", buffer: a)
      ex("b a.txt")
      keys("X")
      # (the cursor is where it was left, on the !)
      assert text() == "nex!"

      ex("bd!")

      assert map(:normal, "Q", {:keys, "x"}, buffer: a) ==
               {:error, "E86: Buffer #{a} does not exist"}
    end

    test "its options and its variables go with it too" do
      ex("e a.txt")
      a = pane().buffer
      ex("setlocal sw=7")
      set_var(:b, "mine", true)
      ex("e b.txt")
      ex("bd #{a}")
      # opened again it is a new buffer, with nothing of the old one's
      ex("e a.txt")
      refute pane().buffer == a
      assert option("sw") == 2
      assert get_var(:b, "mine") == nil
    end
  end

  describe "listening to a buffer" do
    # a copy of the text, kept up by nothing but the changes told of
    defp follow(copy, expected_tick) do
      receive do
        {:buffer_changes, _buffer, changes} ->
          copy =
            Enum.reduce(changes, copy, fn c, text ->
              binary_part(text, 0, c.offset) <>
                c.text <>
                binary_part(text, c.offset + c.old_bytes, byte_size(text) - c.offset - c.old_bytes)
            end)

          if List.last(changes).tick >= expected_tick, do: copy, else: follow(copy, expected_tick)
      after
        1_000 -> flunk("no changes were told of")
      end
    end

    test "a listener that applies what it is told has the buffer's text, whatever was done to it",
         %{dir: dir} do
      File.write!(Path.join(dir, "long.txt"), "alpha beta\ngamma délta\n\nomega\n")
      ex("e long.txt")
      copy = text()
      assert {:ok, tick} = listen()
      assert tick == get_var(:b, "changedtick")

      steps = [
        {:keys, "dw"},
        {:keys, "jA and more<Esc>"},
        {:keys, "ggOnew first line<CR>second<Esc>"},
        {:ex, "%s/a/A/g"},
        {:keys, "u"},
        {:keys, "<C-r>"},
        {:keys, "Gdd"},
        {:keys, "ggVjJ"},
        {:keys, "yyp>>"}
      ]

      Enum.reduce(steps, copy, fn step, copy ->
        case step do
          {:keys, typed} -> keys(typed)
          {:ex, line} -> assert :ok = ex(line)
        end

        copy = follow(copy, get_var(:b, "changedtick"))
        assert copy == text(), "after #{inspect(step)}"
        copy
      end)
    end

    test "a file read again from disk is told as one change" do
      ex("e a.txt")
      {:ok, _} = listen()
      File.write!(Path.join(root(), "a.txt"), "changed\non disk\n")
      assert :ok = ex("e!")
      assert_receive {:buffer_changes, _, [%{start: {0, 0}, text: "changed\non disk"}]}
    end

    test "nothing is told of what changes nothing, and listening can be ended" do
      ex("e a.txt")
      {:ok, _} = listen()
      keys("yyl$")
      refute_receive {:buffer_changes, _, _}, 50
      keys("x")
      assert_receive {:buffer_changes, buffer, [%{old_bytes: 1, new_bytes: 0}]}
      assert buffer == pane().buffer

      assert :ok = unlisten()
      keys("x")
      refute_receive {:buffer_changes, _, _}, 50
      assert listen(999) == {:error, "E86: Buffer 999 does not exist"}
    end

    test "a listener that ends is forgotten, and the buffer stops keeping records" do
      ex("e a.txt")
      buffer = pane().buffer
      me = self()

      listener =
        spawn(fn ->
          send(me, {:listening, listen(buffer)})
          Process.sleep(:infinity)
        end)

      assert_receive {:listening, {:ok, _}}
      doc = VimScenic.Runtime.Workspace.read(& &1.docs[buffer].pid)
      assert :sys.get_state(doc).buf.listening
      Process.exit(listener, :kill)
      eventually(fn -> not :sys.get_state(doc).buf.listening end)
      keys("x")
      assert :sys.get_state(doc).buf.changes == []
    end
  end

  describe "v:" do
    test "holds the count and register of the last command" do
      ex("e a.txt")
      assert {get_var(:v, "count"), get_var(:v, "count1"), get_var(:v, "register")} == {0, 1, "\""}
      keys(~s|"a3yl|)
      assert {get_var(:v, "count"), get_var(:v, "count1"), get_var(:v, "register")} == {3, 3, "a"}
      keys("l")
      assert {get_var(:v, "count"), get_var(:v, "count1"), get_var(:v, "prevcount")} == {0, 1, 3}
      # an operator's count and its motion's are one count
      keys("2y2l")
      assert get_var(:v, "count") == 4
    end

    test "holds the last message and the last error" do
      ex("e a.txt")
      assert get_var(:v, "statusmsg") =~ "a.txt"
      ex("nosuchcommand")
      assert get_var(:v, "errmsg") == "E492: Not an editor command: nosuchcommand"
      # a script may clear it to see whether what it runs next fails
      assert :ok = set_var(:v, "errmsg", "")
      assert get_var(:v, "errmsg") == ""
    end

    test "says which way the last search went, and can turn it round" do
      ex("e a.txt")
      assert get_var(:v, "searchforward") == 1
      keys("?o<CR>")
      assert get_var(:v, "searchforward") == 0
      assert :ok = set_var(:v, "searchforward", 1)
      assert get_var(:v, "searchforward") == 1
    end

    test "has Vim's names, and refuses to write the ones Vim does not let be written" do
      names = VimScenic.Runtime.Vars.v_names()
      assert length(names) > 90

      assert set_var(:v, "count", 3) ==
               {:error, "E46: Cannot change read-only variable \"v:count\""}

      assert set_var(:v, "nosuch", 3) == {:error, "E461: Illegal variable name: v:nosuch"}
      assert del_var(:v, "errmsg") == {:error, "E795: Cannot delete variable v:errmsg"}
      assert get_var(:v, "true") == true
      assert get_var(:v, "null", :fallback) == nil
      assert get_var(:v, "nosuch", :fallback) == :fallback
      assert get_var(:v, "progname") == "vim_scenic"
      # one that is written keeps what it was given
      assert :ok = set_var(:v, "this_session", "work.vim")
      assert vars(:v)["this_session"] == "work.vim"
    end
  end

  describe "watching" do
    defp collect do
      me = self()
      fn change -> send(me, {:changed, change}) end
    end

    test "a function is told when a variable is set, changed and deleted" do
      {:ok, ref} = watch_var(:g, "theme", collect())
      set_var(:g, "theme", :dark)
      assert_receive {:changed, %{scope: :g, key: "theme", old: :error, new: {:ok, :dark}}}
      set_var(:g, "theme", :light)
      assert_receive {:changed, %{old: {:ok, :dark}, new: {:ok, :light}}}
      # set to what it already is, there is nothing to tell
      set_var(:g, "theme", :light)
      refute_receive {:changed, _}, 50
      del_var(:g, "theme")
      assert_receive {:changed, %{old: {:ok, :light}, new: :error}}
      # another name is not its business
      set_var(:g, "other", 1)
      refute_receive {:changed, _}, 50

      assert :ok = unwatch_var(ref)
      set_var(:g, "theme", :dark)
      refute_receive {:changed, _}, 50
    end

    test "a name ending in * watches every name that begins so" do
      {:ok, _} = watch_var(:g, "plug_*", collect())
      set_var(:g, "plug_a", 1)
      set_var(:g, "plug_b", 2)
      set_var(:g, "other", 3)
      assert_receive {:changed, %{key: "plug_a"}}
      assert_receive {:changed, %{key: "plug_b"}}
      refute_receive {:changed, %{key: "other"}}, 50
    end

    test "a buffer's and a window's variables are watched by scope, and the watch ends with them" do
      ex("e a.txt")
      a = pane().buffer
      {:ok, _} = watch_var(:b, "*", collect())
      {:ok, _} = watch_var(:w, "*", collect())
      winid = pane().winid
      set_var(:b, "x", 1)
      assert_receive {:changed, %{scope: {:b, ^a}, key: "x"}}
      set_var(:w, "y", 2)
      assert_receive {:changed, %{scope: {:w, ^winid}, key: "y"}}

      # another buffer's variables are not this watch's
      ex("e b.txt")
      set_var(:b, "x", 1)
      refute_receive {:changed, %{key: "x"}}, 50

      ex("bd! a.txt")
      assert VimScenic.Runtime.Workspace.read(& &1.watchers) |> Enum.map(& &1.scope) == [{:w, 1}]
      assert watch_var({:b, a}, "*", collect()) == {:error, "E86: Buffer #{a} does not exist"}
    end

    test "the function runs where it can call the editor" do
      {:ok, _} = watch_var(:g, "shout", fn %{new: {:ok, text}} -> message(String.upcase(text)) end)
      set_var(:g, "shout", "hello")
      eventually(fn -> message() == "HELLO" end)
    end
  end
end
