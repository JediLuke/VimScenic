defmodule VimScenic.Runtime.EditingTest do
  use VimScenic.EditorCase

  @moduletag files: %{"a.txt" => "one two\nthree\n", "b.txt" => "bee\n"}

  test "starts with one empty buffer" do
    assert [%{name: "[No Name]", focused: true, cursor: {1, 1}}] = panes()
    assert mode() == :normal
  end

  test "opens, edits and saves a file", %{dir: dir} do
    assert :ok = ex("e a.txt")
    assert text() == "one two\nthree"
    keys("dwAfour<Esc>")
    assert marked() == "twofou|r\nthree"
    assert pane().dirty
    assert :ok = ex("w")
    assert File.read!(Path.join(dir, "a.txt")) == "twofour\nthree\n"
    refute pane().dirty
  end

  test "typed keys go through the same path as :ex" do
    ex("e a.txt")
    keys(":s/one/1/<CR>")
    assert marked() == "|1 two\nthree"
  end

  test "undo back to the saved text is clean again" do
    ex("e a.txt")
    keys("x")
    assert pane().dirty
    keys("u")
    refute pane().dirty
  end

  test "an unknown command is an error and changes nothing" do
    assert {:error, "E492: Not an editor command: frobnicate"} = ex("frobnicate")
  end

  test "saving a buffer with no name asks for one", %{dir: dir} do
    keys("ihello<Esc>")
    assert {:error, "E32: No file name"} = ex("w")
    assert :ok = ex("w new.txt")
    assert File.read!(Path.join(dir, "new.txt")) == "hello\n"
    assert pane().name == "new.txt"
  end

  test "a new file is created on save", %{dir: dir} do
    ex("e nested/dir/new.txt")
    keys("ihi<Esc>")
    assert :ok = ex("w")
    assert File.read!(Path.join(dir, "nested/dir/new.txt")) == "hi\n"
  end

  test "a file with CRLF line endings keeps them", %{dir: dir} do
    File.write!(Path.join(dir, "crlf.txt"), "one\r\ntwo\r\n")
    ex("e crlf.txt")
    assert text() == "one\ntwo"
    keys("x")
    ex("w")
    assert File.read!(Path.join(dir, "crlf.txt")) == "ne\r\ntwo\r\n"
  end

  test "a file without a final newline keeps none", %{dir: dir} do
    File.write!(Path.join(dir, "bare.txt"), "one")
    ex("e bare.txt")
    keys("x")
    ex("w")
    assert File.read!(Path.join(dir, "bare.txt")) == "ne"
  end

  test "quitting with unsaved changes is refused" do
    ex("e a.txt")
    keys("x")
    assert {:error, message} = ex("q")
    assert message =~ "No write since last change"
    assert :ok = ex("q!")
  end

  test "yank in one file, paste in another" do
    ex("e a.txt")
    keys("yiw")
    ex("e b.txt")
    keys("P")
    assert marked() == "on|ebee"
    ex("b a.txt")
    assert text() == "one two\nthree"
  end

  test "the system clipboard is a register" do
    ex("e a.txt")
    keys("\"+yiw")
    assert VimScenic.Adapters.Clipboard.paste() == {:ok, "one"}
    keys("$\"+p")
    assert marked() == "one twoon|e\nthree"
  end

  test ":ls lists buffers and :b switches" do
    ex("e a.txt")
    ex("e b.txt")
    ex("ls")
    assert message() =~ ~s("a.txt")
    assert message() =~ ~s("b.txt")
    assert :ok = ex("b a.txt")
    assert pane().name == "a.txt"
    assert {:error, _} = ex("b nope")
  end

  test "reopening a buffer restores its cursor" do
    ex("e a.txt")
    keys("jl")
    ex("e b.txt")
    ex("b a.txt")
    assert cursor() == {2, 2}
  end

  test "a file changed on disk reloads when the buffer is clean", %{dir: dir} do
    ex("e a.txt")
    File.write!(Path.join(dir, "a.txt"), "changed elsewhere\n")
    eventually(fn -> text() == "changed elsewhere" end, 5_000)
  end

  test "a file changed on disk does not overwrite unsaved changes", %{dir: dir} do
    ex("e a.txt")
    keys("x")
    File.write!(Path.join(dir, "a.txt"), "changed elsewhere, longer\n")
    eventually(fn -> (message() || "") =~ "changed on disk" end, 5_000)
    assert text() == "ne two\nthree"
    assert {:error, message} = ex("w")
    assert message =~ "changed on disk"
    assert :ok = ex("w!")
    assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
  end
end
