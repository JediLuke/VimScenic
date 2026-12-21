defmodule VimScenic.Runtime.RecoveryTest do
  use VimScenic.EditorCase

  alias VimScenic.Runtime.{Sources, Workspace}

  @moduletag files: %{"a.txt" => "saved text\n", "b.txt" => "other\n"}

  test "documents survive the workspace dying, unsaved changes included" do
    ex("e a.txt")
    keys("ccnot saved yet<Esc>")
    ex("vs b.txt")
    assert pane(1).dirty

    old = Process.whereis(Workspace)
    Process.exit(old, :kill)
    eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)
    eventually(fn -> (message() || "") =~ "restarted after an error" end, 5_000)

    assert message() =~ "2 buffers were kept, 1 with unsaved changes"

    # a fresh layout, with the old buffers a :b away
    assert [%{name: "[No Name]"}] = panes()
    names = buffers() |> Enum.map(& &1.name) |> Enum.sort()
    assert "a.txt" in names and "b.txt" in names

    assert :ok = ex("b a.txt")
    assert text() == "not saved yet"
    assert pane().dirty

    # and undo still works: the history was kept too
    keys("u")
    assert text() == "saved text"
  end

  @tag size: {90, 25}
  test "the workspace comes back laid out for the window it had" do
    assert [%{rect: {0, 0, 90, 24}}] = panes()

    old = Process.whereis(Workspace)
    Process.exit(old, :kill)
    eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)

    # not the default of 120 by 40: nothing would tell it the real size
    # again until the window was next resized
    eventually(fn -> match?([%{rect: {0, 0, 90, 24}}], panes()) end, 5_000)
    ex("vs")
    # two panes and the divider between them, across all 90 columns
    assert [%{rect: {0, 0, 45, 24}}, %{rect: {46, 0, 44, 24}}] = Enum.sort_by(panes(), & &1.rect)
  end

  test "the workspace comes back in the directory :cd last named", %{dir: dir} do
    File.mkdir_p!(Path.join(dir, "sub"))
    assert :ok = ex("cd sub")

    old = Process.whereis(Workspace)
    Process.exit(old, :kill)
    eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)

    ex("pwd")
    assert message() == Path.join(dir, "sub")
  end

  test "an untouched unnamed buffer is not reported as kept" do
    old = Process.whereis(Workspace)
    Process.exit(old, :kill)
    eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)

    assert [%{name: "[No Name]"}] = panes()
    assert length(buffers()) == 1
    assert message() == nil
  end

  test "it dies twice in a row and still comes back with the documents" do
    ex("e a.txt")
    keys("x")

    for _ <- 1..2 do
      old = Process.whereis(Workspace)
      Process.exit(old, :kill)
      eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)
      eventually(fn -> (message() || "") =~ "1 buffer was kept, 1 with unsaved changes" end, 5_000)
    end

    assert :ok = ex("b a.txt")
    assert text() == "aved text"
  end

  test "it dies with the command bar open: nothing stays open in its successor" do
    keys("<M-x>pane")
    eventually(fn -> match?(%{query: "pane"}, Sources.read(Sources.picker())) end)

    old = Process.whereis(Workspace)
    Process.exit(old, :kill)
    eventually(fn -> (pid = Process.whereis(Workspace)) && pid != old end, 5_000)

    # what a component reading the sources would draw: no bar, no command line
    eventually(fn -> Sources.read(Sources.picker()) == nil end, 5_000)
    eventually(fn -> match?(%{cmdline: nil}, Sources.read(Sources.input())) end, 5_000)
    assert mode() == :normal
    keys("ityped<Esc>")
    assert text() == "typed"
  end

  test "a document that dies takes only itself down" do
    ex("e a.txt")
    ex("vs b.txt")
    doc = Enum.find(buffers(), &(&1.name == "b.txt"))
    pid = Workspace.read(fn s -> s.docs[doc.id].pid end)

    Process.exit(pid, :kill)
    eventually(fn -> pane(2).name == "[No Name]" end, 5_000)
    assert message() =~ "b.txt crashed"
    assert pane(1).name == "a.txt"
    assert text(1) == "saved text"
  end

  describe "a document that dies while the workspace is waiting on it" do
    # The document is held still, the workspace is sent something that needs
    # it, and then the document is killed: the workspace's call to it fails
    # at that instant, which is the case its handlers have to survive.
    defp doc_pid(name) do
      Workspace.read(fn s ->
        Enum.find_value(s.docs, fn {_, doc} ->
          doc.path && Path.basename(doc.path) == name && doc.pid
        end)
      end)
    end

    defp kill_during(fun) do
      ex("e a.txt")
      ex("vs b.txt")
      pid = doc_pid("b.txt")
      :sys.suspend(pid)
      task = Task.async(fun)
      # let the workspace reach its call to the document
      Process.sleep(50)
      Process.exit(pid, :kill)
      result = Task.await(task, 5_000)
      eventually(fn -> pane(2).name == "[No Name]" end, 5_000)
      result
    end

    test "a command that was waiting gets an error back, and the editor carries on" do
      assert kill_during(fn -> ex("s/o/0/") end) == {:error, "A buffer stopped unexpectedly"}
      assert message() =~ "b.txt crashed"
      assert text(1) == "saved text"
      keys("ityped<Esc>")
      assert text() == "typed"
    end

    test "keys that were waiting are dropped, never applied to another buffer" do
      assert kill_during(fn -> keys("dd") end) == {:error, "A buffer stopped unexpectedly"}
      assert text(1) == "saved text"
      assert text(2) == ""
    end

    test "input from the window that was waiting is dropped too" do
      kill_during(fn ->
        Workspace.input({:codepoint, {"x", []}})
        :sent
      end)

      assert text(1) == "saved text"
      assert Process.alive?(Process.whereis(Workspace))
      assert mode() == :normal
    end

    test "a question that was waiting is answered once the document is forgotten" do
      # the question is asked again of the pane's new, empty buffer
      assert kill_during(fn -> text(2) end) == ""
    end
  end
end
