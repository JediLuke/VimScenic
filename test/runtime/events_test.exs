defmodule VimScenic.Runtime.EventsTest do
  @moduledoc """
  The event bus: who is told, in what order, what a handler may do and what
  it decides. (That the events come where Neovim's come is
  `test/oracle/events_test.exs`.)
  """
  use VimScenic.EditorCase

  alias VimScenic.Runtime.{Document, Events, Workspace}

  @moduletag files: %{"a.txt" => "one two\nthree\n", "b.txt" => "bee\n", "c.txt" => "sea\n"}

  # A handler that tells the test of the event, and the test's way of
  # reading what it has been told so far.
  defp tell(events, opts \\ []) do
    me = self()
    {:ok, id} = autocmd(events, opts, fn event -> send(me, {:event, event}) end)
    id
  end

  defp told do
    # the workspace has finished, and so have the handlers it was waiting for
    mode()
    collect([])
  end

  defp collect(acc) do
    receive do
      {:event, event} -> collect([event | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp names, do: Enum.map(told(), & &1.event)

  describe "a handler" do
    test "is told what the event is about", %{dir: dir} do
      id = tell("BufEnter")
      ex("e a.txt")

      assert [event] = told()
      assert event.id == id
      assert event.event == "BufEnter"
      assert event.buf == pane().buffer
      assert event.file == "a.txt"
      assert event.match == Path.join(dir, "a.txt")
      assert event.win == pane().winid
      assert event.group == nil
      assert event.data == %{}
    end

    test "is named by Vim's name for the event, in any case, an old name too" do
      assert {:ok, id} = autocmd("bufread", [], fn _ -> :ok end)
      assert [%{id: ^id, event: "BufReadPost"}] = autocmds()
      assert [%{event: "BufReadPost"}] = autocmds("BUFREADPOST")
      assert autocmds("BufEnter") == []

      assert autocmd("NoSuchEvent", [], fn _ -> :ok end) ==
               {:error, "E216: No such event: NoSuchEvent"}

      assert autocmd([], [], fn _ -> :ok end) == {:error, "E216: No such event: "}
      # an event that does not fire yet is still an event
      assert {:ok, _} = autocmd("FileType", [], fn _ -> :ok end)
      # patterns and groups are step 6.2's
      assert autocmd("BufEnter", [pattern: "*.ex"], fn _ -> :ok end) ==
               {:error, "The pattern option of autocmd is not in this version"}
    end

    test "for several events is one handler, taken away as one" do
      id = tell(["InsertEnter", "InsertLeave"])
      assert Enum.map(autocmds(), &{&1.id, &1.event}) == [{id, "InsertEnter"}, {id, "InsertLeave"}]
      keys("i")
      keys("<Esc>")
      assert names() == ["InsertEnter", "InsertLeave"]
      assert :ok = del_autocmd(id)
      assert autocmds() == []
      keys("i<Esc>")
      assert names() == []
    end

    test "with once: true runs once; one that returns :delete is taken away" do
      tell("InsertEnter", once: true)
      me = self()

      {:ok, _} =
        autocmd("InsertLeave", [], fn event ->
          send(me, {:event, event})
          :delete
        end)

      keys("i<Esc>")
      keys("i<Esc>")
      assert names() == ["InsertEnter", "InsertLeave"]
      assert autocmds() == []
    end

    test "of one buffer hears only of that buffer, and goes when the buffer does" do
      ex("e a.txt")
      a = pane().buffer
      tell("InsertEnter", buffer: true)
      tell("BufEnter", buffer: a)
      keys("i<Esc>")
      assert names() == ["InsertEnter"]

      ex("e b.txt")
      keys("i<Esc>")
      assert names() == []
      ex("b a.txt")
      assert names() == ["BufEnter"]

      ex("bd!")
      assert autocmds() == []

      assert autocmd("BufEnter", [buffer: a], fn _ -> :ok end) ==
               {:error, "E680: <buffer=#{a}>: invalid buffer number"}
    end

    test "may call the editor, and sees what the event is about in v:event" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("TextYankPost", [], fn event ->
          send(me, {:inside, text(), get_var(:v, "event"), event.data, cursor(), ex("echo")})
        end)

      keys("yw")
      assert_receive {:inside, "one two\nthree", data, data, {1, 1}, _}

      assert data == %{
               operator: "y",
               regcontents: ["one "],
               regname: "",
               regtype: "v",
               inclusive: false,
               visual: false
             }

      # and nowhere else
      assert get_var(:v, "event") == %{}
    end
  end

  describe "the handlers of an event" do
    test "run in the order they were added, and the editor reads no key until the last has returned" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("InsertEnter", [], fn _ ->
          send(me, :first_started)
          Process.sleep(150)
          send(me, {:first, text()})
        end)

      {:ok, _} = autocmd("InsertEnter", [], fn _ -> send(me, {:second, text()}) end)

      typist = Task.async(fn -> keys("i") end)
      assert_receive :first_started
      # typed while the first handler is still running
      later = Task.async(fn -> keys("X<Esc>") end)
      Task.await(typist)
      Task.await(later)

      # neither handler saw the X: it was not read until both had returned
      assert_receive {:first, "one two\nthree"}
      assert_receive {:second, "one two\nthree"}
      assert text() == "Xone two\nthree"
    end

    test "are those there were when it fired: one added meanwhile waits, one taken away does not run" do
      me = self()
      later = fn _ -> send(me, {:ran, :added_meanwhile}) end
      {:ok, first_time} = Agent.start_link(fn -> true end)

      {:ok, _} =
        autocmd("InsertEnter", [], fn _ ->
          send(me, {:ran, :first})

          if Agent.get_and_update(first_time, &{&1, false}) do
            [_, second | _] = autocmds("InsertEnter")
            del_autocmd(second.id)
            autocmd("InsertEnter", [], later)
          end
        end)

      {:ok, _} = autocmd("InsertEnter", [], fn _ -> send(me, {:ran, :taken_away}) end)

      keys("i<Esc>")
      mode()
      assert_received {:ran, :first}
      refute_received {:ran, _}

      keys("i<Esc>")
      mode()
      assert_received {:ran, :first}
      assert_received {:ran, :added_meanwhile}
      refute_received {:ran, :taken_away}
    end

    test "all run when one of them raises, and the error is in the message line" do
      {:ok, _} = autocmd("InsertEnter", [], fn _ -> raise "boom" end)
      tell("InsertEnter")
      keys("i")
      assert names() == ["InsertEnter"]
      assert message() == "Error in InsertEnter handler: boom"
      assert mode() == :insert

      keys("<Esc>")
      {:ok, _} = autocmd("InsertLeave", [], fn _ -> throw(:ball) end)
      {:ok, _} = autocmd("InsertLeave", [], fn _ -> exit(:gone) end)
      keys("i<Esc>")
      assert message() =~ "Error in InsertLeave handler: "
      assert mode() == :normal
    end

    test "Ctrl-C stops one that does not return" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("InsertEnter", [], fn _ ->
          send(me, :started)
          Process.sleep(:infinity)
        end)

      typist = Task.async(fn -> keys("i") end)
      assert_receive :started
      Workspace.input({:key, {:key_c, 1, [:ctrl]}})
      assert Task.await(typist) == :ok
      assert message() == "Error in InsertEnter handler: Interrupted"
      assert mode() == :insert
    end
  end

  describe "what is put back after the handlers" do
    test "the pattern n searches for and the change . repeats are the user's, whatever a handler did" do
      File.write!(Path.join(root(), "a.txt"), "one two one\nthree two\nfour two\n")
      ex("e! a.txt")
      # the user's search and the user's change
      for key <- ~w(/ o n e <CR>), do: keys(key)
      keys("0")
      keys("x")
      assert text() == "ne two one\nthree two\nfour two"

      # a handler that searches for something else and changes something else
      {:ok, id} = autocmd("DirChanged", [], fn _ -> keys("/two<CR>") && keys("rT") end)
      ex("cd .")
      assert text() == "ne Two one\nthree two\nfour two"
      del_autocmd(id)

      # `.` is still the user's x, and `n` still goes to "one"
      keys("0")
      keys(".")
      assert text() == "e Two one\nthree two\nfour two"
      keys("n")
      assert cursor() == {1, 7}
    end
  end

  describe "nesting" do
    test "what a handler does announces nothing, unless it asked for nesting" do
      tell("BufReadPost")
      {:ok, plain} = autocmd("DirChanged", [], fn _ -> ex("e b.txt") end)
      ex("cd .")
      assert pane().name == "b.txt"
      assert names() == []

      del_autocmd(plain)
      {:ok, _} = autocmd("DirChanged", [nested: true], fn _ -> ex("e c.txt") end)
      ex("cd .")
      assert pane().name == "c.txt"
      assert [%{event: "BufReadPost", file: "c.txt"}] = told()
    end

    test "goes ten deep and no deeper" do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      {:ok, _} =
        autocmd("BufEnter", [nested: true], fn _ ->
          Agent.update(counter, &(&1 + 1))
          ex("enew")
        end)

      ex("e a.txt")
      assert Agent.get(counter, & &1) == 10
      assert get_var(:v, "errmsg") == "E218: Autocommand nesting too deep"
    end

    test "an event that cannot give rise to itself does not, even nested" do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      {:ok, _} =
        autocmd("OptionSet", [nested: true], fn _ ->
          Agent.update(counter, &(&1 + 1))
          ex("set sw=3")
        end)

      ex("set ts=5")
      assert Agent.get(counter, & &1) == 1
      assert option("sw") == 3
    end
  end

  describe "what a handler may not do" do
    test "a handler of InsertCharPre may not change the text, nor leave the window" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("InsertCharPre", [], fn _ ->
          send(me, {:tried, ex("%s/o/0/"), ex("split"), ex("e b.txt"), ex("bd!"), text()})
        end)

      keys("iX<Esc>")
      refused = {:error, "E565: Not allowed to change text or change window"}
      assert_receive {:tried, ^refused, ^refused, ^refused, ^refused, "one two\nthree"}
      # the character typed went in, and nothing else happened
      assert text() == "Xone two\nthree"
      assert length(panes()) == 1
      assert pane().name == "a.txt"
    end

    test "nor may a handler of TextYankPost, though it may look" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("TextYankPost", [], fn _ -> send(me, {:tried, keys("x"), message(), text()}) end)

      keys("dw")

      assert_receive {:tried, :ok, "E565: Not allowed to change text or change window",
                      "two\nthree"}

      assert text() == "two\nthree"
    end

    test "a handler of FileChangedShell may not go to another buffer or delete one", %{dir: dir} do
      ex("e b.txt")
      ex("e a.txt")
      keys("x")
      me = self()

      {:ok, _} =
        autocmd("FileChangedShell", [], fn _ ->
          send(me, {:tried, ex("b b.txt"), ex("bd! b.txt"), ex("split")})
        end)

      path = Path.join(dir, "a.txt")
      File.write!(path, "written elsewhere\n")
      File.touch!(path, System.os_time(:second) + 100)
      doc = Workspace.read(fn s -> elem(VimScenic.Runtime.Session.doc_of(s), 1).pid end)
      send(doc, :check_disk)
      Document.info(doc)

      refused = {:error, "E811: Not allowed to change buffer information now"}
      # (a window may be opened: it is buffers that may not be touched)
      assert_receive {:tried, ^refused, ^refused, :ok}
      assert pane().name == "a.txt"
      assert Enum.any?(buffers(), &(&1.name == "b.txt"))
    end

    test "the lock is over when the handler is" do
      ex("e a.txt")
      tell("InsertCharPre")
      keys("iX<Esc>")
      assert :ok = ex("%s/o/0/")
      assert text() == "X0ne two\nthree"
    end
  end

  describe "a handler that decides what happens" do
    test "InsertCharPre: v:char is what was typed, and what the handler leaves there is what goes in" do
      ex("e a.txt")
      me = self()

      {:ok, id} =
        autocmd("InsertCharPre", [], fn _ ->
          send(me, {:char, get_var(:v, "char")})
          if get_var(:v, "char") == "a", do: set_var(:v, "char", "<A>")
          if get_var(:v, "char") == "b", do: set_var(:v, "char", "")
        end)

      keys("i")
      for key <- ~w(a b c), do: keys(key)
      keys("<Tab>")
      keys("<Esc>")
      assert_received {:char, "a"}
      assert_received {:char, "b"}
      assert_received {:char, "c"}
      assert_received {:char, "\t"}
      # (the Tab the handler left alone is a Tab: here, to the next indent stop)
      assert text() == "<A>c  one two\nthree"
      assert get_var(:v, "char") == ""

      # not for <CR> or <BS>, and not for what `.` types again
      keys("o")
      keys("<CR>")
      keys("<BS>")
      keys("<Esc>")
      keys(".")
      refute_received {:char, _}
      del_autocmd(id)
    end

    test "CmdlineLeave: a handler calls the command off by setting abort" do
      ex("e a.txt")
      me = self()

      {:ok, _} =
        autocmd("CmdlineLeave", [], fn event ->
          send(me, {:leaving, event.data})
          if event.data.cmdtype == ":", do: set_var(:v, "event", %{abort: true})
        end)

      for key <- ~w(: d <CR>), do: keys(key)
      assert_received {:leaving, %{abort: false, cmdtype: ":", cmdlevel: 1}}
      # the line was not deleted
      assert text() == "one two\nthree"
      assert mode() == :normal

      # a search is let through, and abort cannot be taken back
      for key <- ~w(/ t h <CR>), do: keys(key)
      assert_received {:leaving, %{abort: false, cmdtype: "/"}}
      assert cursor() == {2, 1}
      for key <- ~w(: <Esc>), do: keys(key)
      assert_received {:leaving, %{abort: true}}

      # nothing else in v:event can be changed, here or anywhere
      assert set_var(:v, "event", %{abort: true}) ==
               {:error, "E46: Cannot change read-only variable \"v:event\""}
    end

    test "BufWritePre: an error calls the write off, and BufWritePost is not announced", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      {:ok, id} = autocmd("BufWritePre", [], fn _ -> raise "not today" end)
      tell("BufWritePost")
      assert ex("w") == {:error, "Error in BufWritePre handler: not today"}
      assert File.read!(Path.join(dir, "a.txt")) == "one two\nthree\n"
      assert names() == []
      assert Enum.find(buffers(), &(&1.name == "a.txt")).dirty

      del_autocmd(id)
      assert :ok = ex("w")
      assert [%{event: "BufWritePost", file: "a.txt"}] = told()
      assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
    end

    test "BufWritePre: what a handler changes is what is written", %{dir: dir} do
      ex("e a.txt")
      {:ok, _} = autocmd("BufWritePre", [], fn _ -> ex("%s/three/3/") end)
      assert :ok = ex("w")
      assert File.read!(Path.join(dir, "a.txt")) == "one two\n3\n"
      refute Enum.find(buffers(), &(&1.name == "a.txt")).dirty
    end

    test "BufWriteCmd: a handler writes in place of the editor", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      me = self()
      tell("BufWritePost")
      {:ok, _} = autocmd("BufWriteCmd", [], fn event -> send(me, {:write, event.match, text()}) end)
      assert :ok = ex("w")
      assert_received {:write, path, "ne two\nthree"}
      assert path == Path.join(dir, "a.txt")
      # the editor wrote nothing and announced no write
      assert File.read!(path) == "one two\nthree\n"
      assert names() == []
    end

    test "FileChangedShell: v:fcs_choice says whether the file is read again", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      me = self()

      {:ok, _} =
        autocmd("FileChangedShell", [], fn event ->
          send(me, {:changed, event.file, get_var(:v, "fcs_reason")})
          set_var(:v, "fcs_choice", "reload")
        end)

      tell("FileChangedShellPost")
      path = Path.join(dir, "a.txt")
      File.write!(path, "written elsewhere\n")
      File.touch!(path, System.os_time(:second) + 100)
      doc = Workspace.read(fn s -> elem(VimScenic.Runtime.Session.doc_of(s), 1).pid end)
      send(doc, :check_disk)
      Document.info(doc)

      assert_receive {:changed, "a.txt", "conflict"}
      eventually(fn -> text() == "written elsewhere" end)
      assert names() == ["FileChangedShellPost"]
      assert get_var(:v, "fcs_choice") == ""
    end
  end

  describe "options, directories and yanks" do
    test "OptionSet: the option's name is the pattern, and what it was and is are in v:" do
      me = self()

      {:ok, _} =
        autocmd("OptionSet", [], fn event ->
          names =
            ~w(option_new option_old option_oldlocal option_oldglobal option_type option_command)

          send(me, {:set, event.match, Enum.map(names, &get_var(:v, &1))})
        end)

      ex("set ts=6")
      assert_received {:set, "tabstop", [6, 4, 4, 4, "global", "set"]}
      ex("setlocal sw=3")
      assert_received {:set, "shiftwidth", [3, 2, 2, "", "local", "setlocal"]}
      ex("setglobal sw=5")
      assert_received {:set, "shiftwidth", [5, 2, "", 2, "global", "setglobal"]}
      ex("set noet")
      assert_received {:set, "expandtab", [false, true, true, true, "global", "set"]}
      # set to what it is: still set
      ex("set ts=6")
      assert_received {:set, "tabstop", [6, 6, 6, 6, "global", "set"]}
      # from Elixir too
      set_option("scrolloff", 7)
      assert_received {:set, "scrolloff", [7, 2, 2, 2, "global", "set"]}

      # asking is not setting, and neither is a mistake
      ex("set ts?")
      ex("set ts=0")
      refute_received {:set, _, _}
      assert get_var(:v, "option_new") == ""
    end

    test "DirChanged and DirChangedPre say where", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "sub"))
      tell(["DirChangedPre", "DirChanged"])
      ex("cd sub")
      sub = Path.join(dir, "sub")

      assert [
               %{
                 event: "DirChangedPre",
                 match: "global",
                 file: ^sub,
                 data: %{directory: ^sub, scope: "global"}
               },
               %{
                 event: "DirChanged",
                 match: "global",
                 data: %{cwd: ^sub, scope: "global", changed_window: false}
               }
             ] = told()

      # a directory that is not there is no change
      ex("cd nowhere")
      assert told() == []
    end

    test "TextYankPost says what went where; the black hole takes nothing" do
      ex("e a.txt")
      tell("TextYankPost")
      keys("yy")
      keys(~s|"adw|)
      keys("vly")
      keys(~s|"_dd|)

      assert [
               %{
                 data: %{
                   operator: "y",
                   regtype: "V",
                   regcontents: ["one two"],
                   regname: "",
                   visual: false
                 }
               },
               %{
                 data: %{
                   operator: "d",
                   regtype: "v",
                   regcontents: ["one "],
                   regname: "a",
                   visual: false
                 }
               },
               %{
                 data: %{
                   operator: "y",
                   regtype: "v",
                   regcontents: ["tw"],
                   regname: "",
                   visual: true,
                   inclusive: true
                 }
               }
             ] = told()
    end
  end

  describe "buffers and windows" do
    test "the first file takes the number of the empty buffer the editor started with" do
      tell(
        ~w(BufNew BufAdd BufUnload BufDelete BufWipeout BufReadPre BufReadPost BufEnter BufWinEnter BufLeave)
      )

      assert [%{id: 1, name: "[No Name]"}] = Enum.filter(buffers(), & &1.listed)
      ex("e a.txt")
      assert [%{id: 1, name: "a.txt"}] = Enum.filter(buffers(), & &1.listed)

      # Vim's order: the empty buffer is given up, not left
      assert Enum.map(told(), &{&1.event, &1.buf, &1.file}) == [
               {"BufUnload", 1, ""},
               {"BufDelete", 1, ""},
               {"BufWipeout", 1, ""},
               {"BufNew", 1, "a.txt"},
               {"BufAdd", 1, "a.txt"},
               {"BufReadPre", 1, "a.txt"},
               {"BufReadPost", 1, "a.txt"},
               {"BufEnter", 1, "a.txt"},
               {"BufWinEnter", 1, "a.txt"}
             ]

      # the next is a buffer of its own
      ex("e b.txt")

      assert Enum.map(Enum.filter(buffers(), & &1.listed), &{&1.id, &1.name}) == [
               {1, "a.txt"},
               {2, "b.txt"}
             ]

      # and a buffer that was typed in is not given up
      ex("enew")
      keys("ix<Esc>")
      ex("e! c.txt")
      assert Enum.map(Enum.filter(buffers(), & &1.listed), & &1.id) == [1, 2, 3, 4]
    end

    test "a file that is not there is BufNewFile, and is not read" do
      tell(~w(BufNewFile BufReadPre BufReadPost))
      ex("e nosuch.txt")
      assert [%{event: "BufNewFile", file: "nosuch.txt"}] = told()
    end

    test ":bdelete takes the buffer away for good: BufWipeout follows BufDelete" do
      ex("e a.txt")
      ex("e b.txt")
      a = Enum.find(buffers(), &(&1.name == "a.txt")).id
      tell(~w(BufUnload BufDelete BufWipeout BufHidden))
      ex("bd a.txt")

      assert Enum.map(told(), &{&1.event, &1.buf}) == [
               {"BufUnload", a},
               {"BufDelete", a},
               {"BufWipeout", a}
             ]
    end

    test "a buffer :ls does not show is new, and is not added to the list" do
      ex("e a.txt")
      tell(~w(BufNew BufAdd BufHidden))
      ex("Tree")
      tree = Enum.find(buffers(), &(&1.kind == :list)).id
      assert Enum.map(told(), &{&1.event, &1.buf}) == [{"BufNew", tree}]
      # closed, the tree is hidden: it is there when it is opened again
      ex("Tree")
      assert Enum.map(told(), &{&1.event, &1.buf}) == [{"BufHidden", tree}]
    end

    test "window events name the window by its id" do
      ex("e a.txt")
      tell(~w(WinNew WinEnter WinLeave WinClosed))
      ex("split")

      assert Enum.map(told(), &{&1.event, &1.win}) == [
               {"WinLeave", 1000},
               {"WinNew", 1001},
               {"WinEnter", 1001}
             ]

      ex("close")

      assert Enum.map(told(), &{&1.event, &1.win, &1.match}) == [
               {"WinLeave", 1001, Path.join(root(), "a.txt")},
               {"WinClosed", 1001, "1001"},
               {"WinEnter", 1000, Path.join(root(), "a.txt")}
             ]
    end
  end

  describe "the events of the main loop" do
    test "come once the editor has finished with what it was given: keys together are typeahead" do
      ex("e a.txt")
      tell(~w(CursorMoved TextChanged))
      told()
      keys("l")
      keys("l")
      assert names() == ["CursorMoved", "CursorMoved"]
      # typed together, there is one moment after the last of them
      keys("hhxx")
      assert names() == ["CursorMoved", "TextChanged"]
      # nothing moved and nothing changed
      keys("yy")
      assert names() == []
    end

    test "CursorMoved tells of a change to the line under the cursor, not of one elsewhere" do
      ex("e a.txt")
      tell("CursorMoved")
      told()
      keys("rz")
      assert names() == ["CursorMoved"]
      ex("2s/three/3/")
      # (:s goes to the line it changed)
      assert names() == ["CursorMoved"]
      keys("gg")
      told()

      Workspace.update(fn s ->
        {elem(
           VimScenic.Runtime.Session.buf(
             s,
             {:apply_edits, [VimScenic.Core.Edit.insert({1, 0}, "x")]}
           ),
           1
         ), :ok}
      end)

      assert names() == []
    end

    test "TextChangedI tells of what Insert mode changed, and TextChanged then keeps quiet" do
      ex("e a.txt")
      tell(~w(TextChanged TextChangedI))
      keys("x")
      assert names() == ["TextChanged"]
      keys("i")
      assert names() == []
      keys("a")
      keys("b")
      keys("<Esc>")
      assert names() == ["TextChangedI", "TextChangedI"]
      # the line `o` opens is a change of Insert mode's
      keys("o")
      keys("<Esc>")
      assert names() == ["TextChangedI"]
    end

    test "with only TextChanged listening, it tells of an insert when Insert mode is left" do
      ex("e a.txt")
      tell("TextChanged")
      keys("i")
      keys("a")
      assert names() == []
      keys("<Esc>")
      assert names() == ["TextChanged"]
      keys("i")
      keys("<Esc>")
      assert names() == []
    end

    test "TextChanged tells of a change made before anyone was listening" do
      ex("e a.txt")
      keys("x")
      tell("TextChanged")
      assert names() == ["TextChanged"]
    end

    test "WinResized names the windows whose size changed, WinScrolled says by how much" do
      File.write!(Path.join(root(), "long.txt"), Enum.map_join(1..200, "\n", &"line #{&1}"))
      ex("e long.txt")
      tell(~w(WinResized WinScrolled))
      told()
      ex("vsplit")

      assert [
               %{event: "WinResized", data: %{windows: windows}},
               %{event: "WinScrolled", data: scrolled}
             ] = told()

      assert Enum.sort(windows) == [1000, 1001]
      assert scrolled["1000"].width < 0
      assert scrolled["1001"].width > 0

      keys("<C-e>")
      assert [%{event: "WinScrolled", match: match, data: data}] = told()
      assert match == to_string(pane().winid)
      assert data[match].topline == 1
      assert data["all"].topline == 1
      # nothing moved: nothing said
      keys("l")
      assert told() == []
    end

    test "a scroll a handler of WinScrolled makes is announced the next time, not lost and not at once" do
      File.write!(Path.join(root(), "long.txt"), Enum.map_join(1..200, "\n", &"line #{&1}"))
      ex("e long.txt")
      me = self()

      {:ok, _} =
        autocmd("WinScrolled", [], fn event ->
          send(me, {:event, event})
          # a scroll of one line is answered with three more
          if event.data["all"].topline == 1, do: keys("3<C-e>")
        end)

      told()
      keys("<C-e>")
      # the handler ran once: its own scroll did not call it again
      assert [%{data: %{"all" => %{topline: 1}}}] = told()
      # and the scroll it made is told of when the editor next comes to rest
      keys("l")
      assert [%{data: %{"all" => %{topline: 3}}}] = told()
    end

    test "VimResized comes when the editor's window is another size" do
      tell("VimResized")
      Workspace.resize(90, 30)
      assert names() == ["VimResized"]
      # told the size it already is, nothing has changed
      Workspace.resize(90, 30)
      assert names() == []
    end

    test "SafeState comes when nothing is half typed" do
      ex("e a.txt")
      tell("SafeState")
      told()
      keys("d")
      assert names() == []
      keys("w")
      assert names() == ["SafeState"]
      keys("\"")
      keys("a")
      assert names() == []
      keys("p")
      assert names() == ["SafeState"]
    end

    test "CursorHold comes after 'updatetime' with no key, once, and not while something is half typed" do
      ex("e a.txt")
      ex("set updatetime=40")
      tell("CursorHold")
      keys("l")
      assert told() == []
      Process.sleep(120)
      assert names() == ["CursorHold"]
      # not again until a key has been typed
      Process.sleep(120)
      assert names() == []

      # a key before the time is up starts the clock again
      ex("set updatetime=150")
      keys("l")
      Process.sleep(80)
      keys("l")
      Process.sleep(100)
      assert names() == []
      Process.sleep(120)
      assert names() == ["CursorHold"]

      # an operator waiting for its motion, or Insert mode, is not holding still
      ex("set updatetime=30")
      keys("d")
      Process.sleep(100)
      assert names() == []
      keys("<Esc>i")
      Process.sleep(100)
      assert names() == []
    end
  end

  describe "starting and leaving" do
    test "VimEnter comes when init.exs has been read, after the first buffer is entered", %{
      dir: dir
    } do
      init = Path.join(dir, "init.exs")

      File.write!(init, """
      for event <- ~w(BufWinEnter BufEnter VimEnter CursorMoved) do
        autocmd(event, [], fn e -> set_var(:g, "seen", get_var(:g, "seen", []) ++ [e.event]) end)
      end
      """)

      :ok = reset(root: dir, init: init)
      eventually(fn -> get_var(:g, "seen", []) |> length() >= 4 end)
      assert get_var(:g, "seen") == ~w(BufWinEnter BufEnter VimEnter CursorMoved)
    end

    test "leaving is ExitPre, each shown buffer leaving its window, VimLeavePre, VimLeave" do
      ex("e a.txt")
      ex("split b.txt")
      tell(~w(ExitPre BufWinLeave BufUnload VimLeavePre VimLeave))
      ex("qa")

      assert Enum.map(told(), &{&1.event, &1.file}) == [
               {"ExitPre", "b.txt"},
               {"BufWinLeave", "a.txt"},
               {"BufUnload", "a.txt"},
               {"BufWinLeave", "b.txt"},
               {"BufUnload", "b.txt"},
               {"VimLeavePre", "b.txt"},
               {"VimLeave", "b.txt"}
             ]

      # once
      mode()
      assert told() == []
    end
  end

  describe "an event nobody listens to" do
    test "builds no data, whether or not other events are listened to" do
      built = fn -> raise "the data was built" end
      assert Workspace.read(fn s -> Events.emit(s, "BufEnter", built) && :quiet end) == :quiet
      tell("InsertEnter")
      assert Workspace.read(fn s -> Events.emit(s, "BufEnter", built) && :quiet end) == :quiet
      assert Workspace.read(&Events.any?(&1, "InsertEnter"))
      refute Workspace.read(&Events.any?(&1, ["BufEnter", "BufLeave"]))
    end
  end
end
