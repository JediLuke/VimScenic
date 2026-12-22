defmodule VimScenic.Runtime.DocumentsTest do
  @moduledoc """
  A document and its file: what counts as a change on disk, what a save
  refuses, what cannot be edited, and the document process asked directly
  for things only the workspace normally asks.
  """
  use VimScenic.EditorCase

  alias VimScenic.Runtime.{Document, Workspace}

  @moduletag files: %{"a.txt" => "one two\nthree\n", "b.txt" => "bee\n"}

  defp doc_pid(name \\ nil) do
    Workspace.read(fn s ->
      case name do
        nil ->
          elem(VimScenic.Runtime.Session.doc_of(s), 1).pid

        _ ->
          Enum.find_value(s.docs, fn {_, doc} ->
            doc.path && Path.basename(doc.path) == name && doc.pid
          end)
      end
    end)
  end

  # Have the document look at its file now, instead of waiting for its timer.
  defp check_disk(pid \\ nil) do
    pid = pid || doc_pid()
    send(pid, :check_disk)
    Document.info(pid)
    # and let the workspace hear what the document found
    mode()
  end

  # A new modification time that is certainly not the old one.
  defp touch(path, seconds_ahead) do
    File.touch!(path, System.os_time(:second) + seconds_ahead)
  end

  describe "a file touched but not changed" do
    test "is not a change on disk: a clean buffer is left as it is", %{dir: dir} do
      ex("e a.txt")
      keys("j")
      touch(Path.join(dir, "a.txt"), 100)
      check_disk()
      assert message() == nil
      assert cursor() == {2, 1}
    end

    test "is not a change on disk: unsaved changes can still be written without !", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      touch(Path.join(dir, "a.txt"), 100)
      check_disk()
      assert message() == nil
      assert :ok = ex("w")
      assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
    end

    test "nor is a file rewritten with the same bytes", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      File.write!(Path.join(dir, "a.txt"), "one two\nthree\n")
      touch(Path.join(dir, "a.txt"), 200)
      check_disk()
      assert message() == nil
      assert :ok = ex("w")
    end

    test "nor is a change of mode", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      File.chmod!(Path.join(dir, "a.txt"), 0o600)
      touch(Path.join(dir, "a.txt"), 300)
      check_disk()
      assert message() == nil
      assert :ok = ex("w")
      assert Bitwise.band(File.stat!(Path.join(dir, "a.txt")).mode, 0o777) == 0o600
    end
  end

  describe "a file changed on disk" do
    test "a clean buffer takes the new text and says so", %{dir: dir} do
      ex("e a.txt")
      File.write!(Path.join(dir, "a.txt"), "changed elsewhere\n")
      check_disk()
      assert text() == "changed elsewhere"
      assert message() == "a.txt changed on disk: reloaded"
      refute pane().dirty
    end

    test "a buffer with unsaved changes keeps them, says so once, and needs ! to write", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      File.write!(Path.join(dir, "a.txt"), "changed elsewhere\n")
      check_disk()
      assert message() == "a.txt changed on disk, and this buffer has unsaved changes"
      keys("<Esc>")
      check_disk()
      # not said again on every look
      assert message() == nil
      assert ex("w") == {:error, "File has changed on disk since it was read (add ! to override)"}
      assert File.read!(Path.join(dir, "a.txt")) == "changed elsewhere\n"
      assert :ok = ex("w!")
      assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
      # and from then on the two agree again
      keys("x")
      assert :ok = ex("w")
    end

    test "a save is refused even before the buffer has noticed", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      File.write!(Path.join(dir, "a.txt"), "changed elsewhere, just now\n")
      assert ex("w") == {:error, "File has changed on disk since it was read (add ! to override)"}
    end

    test "writing to another name is not a conflict", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      File.write!(Path.join(dir, "a.txt"), "changed elsewhere\n")
      assert :ok = ex("w other.txt")
      assert File.read!(Path.join(dir, "other.txt")) == "ne two\nthree\n"
      # a copy was written: the buffer is still a.txt, and still changed
      assert pane().name == "a.txt"
      assert pane().dirty
      assert message() == "\"other.txt\" [New] 2L, 13B written"
    end

    test ":w NAME does not write over a file that is there, unless told to", %{dir: dir} do
      File.write!(Path.join(dir, "there.txt"), "kept\n")
      ex("e a.txt")
      assert ex("w there.txt") == {:error, "E13: File exists (add ! to override)"}
      assert File.read!(Path.join(dir, "there.txt")) == "kept\n"
      assert :ok = ex("w! there.txt")
      assert File.read!(Path.join(dir, "there.txt")) == "one two\nthree\n"
      assert message() == "\"there.txt\" 2L, 14B written"
      assert pane().name == "a.txt"
    end

    test ":saveas writes to the name and the buffer is that file from then on", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      assert ex("saveas") == {:error, "E471: Argument required"}
      assert :ok = ex("sav kept.txt")
      assert pane().name == "kept.txt"
      refute pane().dirty
      keys("x")
      assert :ok = ex("w")
      assert File.read!(Path.join(dir, "kept.txt")) == "e two\nthree\n"
      # the file it was read from is as it was
      assert File.read!(Path.join(dir, "a.txt")) == "one two\nthree\n"
    end

    test "a buffer with no name takes the name :w gives it", %{dir: dir} do
      keys("ihello<Esc>")
      assert :ok = ex("w fresh.txt")
      assert pane().name == "fresh.txt"
      refute pane().dirty
      assert File.read!(Path.join(dir, "fresh.txt")) == "hello\n"
    end

    test "a file that has gone leaves the buffer as it was", %{dir: dir} do
      ex("e a.txt")
      File.rm!(Path.join(dir, "a.txt"))
      check_disk()
      assert text() == "one two\nthree"
      # nothing is said about it: the message is still the one from opening
      assert message() == ~s|"a.txt" 2L|
      assert {:error, "Can't read " <> rest} = ex("e!")
      assert rest =~ "no such file or directory"
      # and it can simply be written back
      assert :ok = ex("w")
      assert File.read!(Path.join(dir, "a.txt")) == "one two\nthree\n"
    end

    test "a file that appears where a new buffer was going to be written is a conflict", %{dir: dir} do
      ex("e new.txt")
      keys("imine<Esc>")
      assert :ok = ex("w")
      File.write!(Path.join(dir, "new.txt"), "someone else's\n")
      keys("x")
      assert {:error, "File has changed on disk" <> _} = ex("w")
    end
  end

  describe "files that are not text, or cannot be read" do
    test "a file that is not UTF-8 is shown and cannot be edited or, without !, saved", %{dir: dir} do
      File.write!(Path.join(dir, "latin.txt"), <<"caf", 0xE9, "\n">>)
      assert :ok = ex("e latin.txt")
      assert text() == "café"
      assert message() =~ "not UTF-8: opened read-only"
      keys("x")
      assert message() == "Buffer is read-only"
      assert ex("w") == {:error, "Buffer is read-only (add ! to override)"}
      assert File.read!(Path.join(dir, "latin.txt")) == <<"caf", 0xE9, "\n">>
    end

    test "a file that cannot be read is an error, and no buffer is made for it", %{dir: dir} do
      File.write!(Path.join(dir, "secret.txt"), "x\n")
      File.chmod!(Path.join(dir, "secret.txt"), 0o000)
      on_exit(fn -> File.chmod(Path.join(dir, "secret.txt"), 0o600) end)
      assert ex("e secret.txt") == {:error, "secret.txt: permission denied"}
      assert pane().name == "[No Name]"
      refute Enum.any?(buffers(), &(&1.name == "secret.txt"))
    end

    test "a list cannot be saved" do
      ex("Tree")
      assert ex("w") == {:error, "This buffer cannot be saved"}
      assert ex("w tree.txt") == {:error, "This buffer cannot be saved"}
    end
  end

  describe "an edit that changes nothing" do
    test "does not mark the buffer modified" do
      for keys <- ["dd", "cc<Esc>", "D", "x", "J", "~", ">>", "i<Esc>", "A<Esc>", "p"] do
        reset(root: root(), size: {100, 30})
        keys(keys)
        refute pane().dirty, "#{keys} marked an empty buffer modified"
        assert text() == ""
      end
    end

    test "nor does replacing text with itself", %{dir: dir} do
      ex("e a.txt")
      # r puts back the letter that was already there
      keys("ro")
      refute pane().dirty
      # the x after it is the only change of text there is to undo
      keys("xu")
      assert text() == "one two\nthree"
      refute pane().dirty
      # the `r` is an undo step all the same, as it is in Vim, and holds no change
      keys("u")
      assert text() == "one two\nthree"
      refute pane().dirty
      keys("u")
      assert message() == "Already at oldest change"
      assert :ok = ex("q")
      assert File.read!(Path.join(dir, "a.txt")) == "one two\nthree\n"
    end
  end

  describe "the document process, asked directly" do
    test "info describes it" do
      ex("e a.txt")
      info = Document.info(doc_pid())

      assert %{kind: :file, name: "a.txt", dirty: false, read_only: false, lines: 2, views: [1]} =
               info

      assert String.ends_with?(info.path, "/a.txt")
    end

    test "lines and contents give the text; a view gives a pane's cursor and scroll" do
      ex("e a.txt")
      pid = doc_pid()
      assert Document.lines(pid, 0, 1) == ["one two"]
      assert Document.lines(pid, 1, 10) == ["three"]
      assert IO.iodata_to_binary(Document.contents(pid)) == "one two\nthree\n"
      keys("jl")

      assert %{cursor: {1, 1}, top: 0, insert: false, dirty: false, lines: 2} =
               Document.view(pid, 1)

      assert Document.view(pid, 99) == nil
    end

    test "the row under the cursor is nil for a file and the entry for a list" do
      ex("e a.txt")
      assert Document.row(doc_pid(), 1) == nil
      ex("Tree")
      [tree] = for pane <- panes(), pane.kind == :list, do: pane.id
      assert %{text: _} = Document.row(doc_pid(), tree)
      assert Document.row(doc_pid(), 99) == nil
    end

    test "a pane it does not show cannot be clicked, decorated or detached" do
      ex("e a.txt")
      pid = doc_pid()
      assert Document.click(pid, 99, 0, 0) == :error
      assert Document.set_decor(pid, 99, %{fill: %{0 => 1}}) == :error
      assert Document.detach(pid, 99) == 1
      assert pane().name == "a.txt"
    end

    test "set_text replaces the text and the history" do
      ex("e a.txt")
      keys("x")
      assert :ok = Document.set_text(doc_pid(), "all new\ntext\n")
      assert text() == "all new\ntext"
      keys("u")
      assert message() == "Already at oldest change"
    end

    test "save with no arguments writes the file the buffer has", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      assert {:ok, %{lines: 2, bytes: 13, path: path}} = Document.save(doc_pid())
      assert path == Path.join(dir, "a.txt")
      refute pane().dirty
      keys("x")
      assert {:ok, %{bytes: 12}} = Document.save(doc_pid(), Path.join(dir, "c.txt"))
      assert File.read!(Path.join(dir, "c.txt")) == "e two\nthree\n"
    end

    test "edits from outside any pane are one undo step, and are refused on a read-only buffer", %{
      dir: dir
    } do
      ex("e a.txt")
      pid = doc_pid()

      edits = [
        %{from: {0, 0}, to: {0, 3}, text: "ONE"},
        %{from: {1, 0}, to: {1, 5}, text: "THREE"}
      ]

      assert :ok = Document.edit(pid, edits)
      assert text() == "ONE two\nTHREE"
      keys("u")
      assert text() == "one two\nthree"

      File.write!(Path.join(dir, "latin.txt"), <<"caf", 0xE9, "\n">>)
      ex("e latin.txt")

      assert Document.edit(doc_pid(), [%{from: {0, 0}, to: {0, 1}, text: "X"}]) ==
               {:error, "Buffer is read-only"}
    end

    test "a message it does not know is ignored" do
      ex("e a.txt")
      pid = doc_pid()
      send(pid, :no_such_message)
      send(pid, {make_ref(), :a_reply_nobody_waits_for})
      send(pid, {:DOWN, make_ref(), :process, self(), :normal})
      assert Document.info(pid).name == "a.txt"
      assert text() == "one two\nthree"
    end
  end
end
