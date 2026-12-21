defmodule VimScenic.FilesSpex do
  @moduledoc """
  Files: opening them, writing them, and leaving their bytes alone.

  What is asserted here is the disk. A status line that says "written" is
  not evidence; the bytes are. The same goes the other way: a file's line
  endings, its missing final newline, an encoding the editor does not speak
  — none of these may change because the file was opened and one character
  typed.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  spex "Opening files", description: ":e and what it reports" do
    scenario "an existing file is shown and described" do
      given_ "a project with a file of three lines", context do
        dir = Window.start_with(%{"notes.txt" => "first\nsecond\nthird\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":e names it", context do
        Window.keys(":e notes.txt<CR>")
        {:ok, context}
      end

      then_ "its lines are drawn and the echo area gives its name and length", context do
        Window.await_all_rows(1, ["first", "second", "third"])
        Window.await_message("\"notes.txt\" 3L")
        refute Window.error?()
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "a name that does not exist opens an empty buffer for a new file" do
      given_ "a project without that file", context do
        dir = Window.start_with(%{})
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":e names a file in a directory that does not exist either", context do
        Window.keys(":e deep/down/new.txt<CR>")
        {:ok, context}
      end

      then_ "the buffer is empty, named, and marked as a new file", context do
        Window.await_status(1, "deep/down/new.txt")
        Window.await_status(1, "[new file]")
        assert Window.rows(1) == [""]
        refute Window.pane(1).modified
        {:ok, context}
      end

      and_ "nothing is created on disk until it is written", context do
        refute Project.exists?(context.dir, "deep")
        {:ok, context}
      end

      and_ ":w creates the directories and the file", context do
        Window.keys("icontent<Esc>:w<CR>")
        Window.await(fn -> Project.exists?(context.dir, "deep/down/new.txt") end)
        assert Project.read(context.dir, "deep/down/new.txt") == "content\n"
        Window.await(fn -> not (Window.status(1) =~ "[new file]") end)
        {:ok, context}
      end
    end

    scenario "a path may be absolute, or outside the project" do
      given_ "a file outside the project", context do
        outside = Project.scratch_dir()
        File.write!(Path.join(outside, "elsewhere.txt"), "far away\n")
        Window.start_with(%{})
        {:ok, Map.put(context, :outside, outside)}
      end

      when_ "it is opened by its full path", context do
        Window.keys(":e #{context.outside}/elsewhere.txt<CR>")
        {:ok, context}
      end

      then_ "it is shown, under its full path", context do
        Window.await_all_rows(1, ["far away"])
        assert Window.status(1) =~ context.outside
        {:ok, context}
      end
    end

    scenario "a directory is not a file" do
      given_ "a project with a directory", context do
        Window.start_with(%{"lib/a.ex" => "x\n"})
        {:ok, context}
      end

      when_ ":e names the directory", context do
        Window.keys(":e lib<CR>")
        {:ok, context}
      end

      then_ "an error says so and the pane keeps its buffer", context do
        Window.await_message("is a directory")
        assert Window.error?()
        assert Window.pane(1).label == "[No Name]"
        {:ok, context}
      end
    end

    scenario ":e without a name is an error" do
      given_ "a fresh editor", context do
        Window.start_with(%{})
        {:ok, context}
      end

      when_ ":e is run alone", context do
        Window.keys(":e<CR>")
        {:ok, context}
      end

      then_ "the echo area asks for a file name", context do
        Window.await_message("No file name")
        assert Window.error?()
        {:ok, context}
      end
    end

    scenario "opening a file that is already open shows the same buffer" do
      given_ "a file with an unsaved change, then another file", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n"}, open: "a.txt")
        Window.keys("x:e b.txt<CR>")
        Window.await_all_rows(1, ["bbb"])
        {:ok, context}
      end

      when_ "the first is opened again", context do
        Window.keys(":e a.txt<CR>")
        {:ok, context}
      end

      then_ "the unsaved change is still there: it is the buffer, not a fresh read", context do
        Window.await_all_rows(1, ["aa"])
        Window.await_status(1, "[+]")
        {:ok, context}
      end
    end
  end

  spex "Writing files", description: ":w, and what reaches the disk" do
    scenario ":w writes the buffer and clears the modified mark" do
      given_ "a file with a change", context do
        dir = Window.start_with(%{"notes.txt" => "first line\nsecond line\n"}, open: "notes.txt")
        Window.keys("cwFIRST<Esc>Goadded at the end<Esc>")
        Window.await_status(1, "[+]")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "the disk still holds the old text", context do
        assert Project.read(context.dir, "notes.txt") == "first line\nsecond line\n"
        {:ok, context}
      end

      and_ "after :w the disk holds the new text", context do
        Window.keys(":w<CR>")
        Window.await_message("written")

        assert Project.read(context.dir, "notes.txt") ==
                 "FIRST line\nsecond line\nadded at the end\n"

        {:ok, context}
      end

      and_ "the message gives the size and the mark is gone", context do
        assert Window.message() == "\"notes.txt\" 3L, 40B written"
        assert byte_size(Project.read(context.dir, "notes.txt")) == 40
        refute Window.status(1) =~ "[+]"
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario ":w with a name saves as that file and the buffer takes the name" do
      given_ "an unnamed buffer with text", context do
        dir = Window.start_with(%{})
        Window.keys("isaved under a name<Esc>")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":w is given a name", context do
        Window.keys(":w named.txt<CR>")
        {:ok, context}
      end

      then_ "the file exists and the status line shows its name", context do
        Window.await(fn -> Project.exists?(context.dir, "named.txt") end)
        assert Project.read(context.dir, "named.txt") == "saved under a name\n"
        Window.await_status(1, "named.txt")
        refute Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ "a later :w writes to that name", context do
        Window.keys("A!<Esc>:w<CR>")
        Window.await(fn -> Project.read(context.dir, "named.txt") == "saved under a name!\n" end)
        {:ok, context}
      end
    end

    scenario "a buffer with no name cannot be written without one" do
      given_ "an unnamed buffer with text", context do
        Window.start_with(%{})
        Window.keys("itext<Esc>")
        {:ok, context}
      end

      when_ ":w is run", context do
        Window.keys(":w<CR>")
        {:ok, context}
      end

      then_ "an error asks for a name and the buffer stays modified", context do
        Window.await_message("No file name")
        assert Window.error?()
        assert Window.status(1) =~ "[+]"
        {:ok, context}
      end
    end

    scenario "a write that fails says why and loses nothing" do
      given_ "a file in a directory that has become read-only", context do
        dir = Window.start_with(%{"locked/file.txt" => "original\n"}, open: "locked/file.txt")
        Window.keys("x")
        File.chmod!(Path.join(dir, "locked/file.txt"), 0o444)
        File.chmod!(Path.join(dir, "locked"), 0o555)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":w is run", context do
        Window.keys(":w<CR>")
        {:ok, context}
      end

      then_ "the error names the file and the reason", context do
        Window.await_message("Can't write")
        assert Window.message() =~ "permission denied"
        assert Window.error?()
        {:ok, context}
      end

      and_ "the file is as it was and the buffer still has the change", context do
        File.chmod!(Path.join(context.dir, "locked"), 0o755)
        assert Project.read(context.dir, "locked/file.txt") == "original\n"
        assert Window.rows(1) == ["riginal"]
        assert Window.status(1) =~ "[+]"
        {:ok, context}
      end
    end

    scenario ":wa writes every changed buffer" do
      given_ "two files, both changed", context do
        dir = Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n"}, open: "a.txt")
        Window.keys("x:e b.txt<CR>")
        Window.await_all_rows(1, ["bbb"])
        Window.keys("x")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":wa is run", context do
        Window.keys(":wa<CR>")
        {:ok, context}
      end

      then_ "both files on disk have their change", context do
        Window.await(fn ->
          Project.read(context.dir, "a.txt") == "aa\n" and
            Project.read(context.dir, "b.txt") == "bb\n"
        end)

        {:ok, context}
      end
    end

    scenario "writing keeps the file's permissions" do
      given_ "an executable script", context do
        dir = Window.start_with(%{"run.sh" => "#!/bin/sh\necho hi\n"})
        File.chmod!(Path.join(dir, "run.sh"), 0o755)
        Window.keys(":e run.sh<CR>")
        Window.await_text(1, "echo hi")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "it is changed and written", context do
        Window.keys("Go# more<Esc>:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      then_ "it is still executable", context do
        import Bitwise
        assert (File.stat!(Path.join(context.dir, "run.sh")).mode &&& 0o777) == 0o755
        {:ok, context}
      end
    end
  end

  spex "Leaving a file's bytes alone", description: "Line endings, final newlines and encodings" do
    scenario "Windows line endings survive an edit" do
      given_ "a file with CRLF line endings", context do
        dir = Window.start_with(%{"dos.txt" => "one\r\ntwo\r\nthree\r\n"}, open: "dos.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "the carriage returns are not shown as text", context do
        Window.await_all_rows(1, ["one", "two", "three"])
        {:ok, context}
      end

      and_ "after an edit and :w every line still ends in CRLF", context do
        Window.keys("jcwTWO<Esc>otwo and a half<Esc>:w<CR>")
        Window.await_message("written")
        assert Project.read(context.dir, "dos.txt") == "one\r\nTWO\r\ntwo and a half\r\nthree\r\n"
        {:ok, context}
      end
    end

    scenario "a file without a final newline does not gain one" do
      given_ "a file whose last line has no newline", context do
        dir = Window.start_with(%{"bare.txt" => "one\ntwo"}, open: "bare.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "it is edited and written", context do
        Window.keys("x:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      then_ "it still ends without one", context do
        assert Project.read(context.dir, "bare.txt") == "ne\ntwo"
        {:ok, context}
      end
    end

    scenario "an empty file stays empty" do
      given_ "a file of zero bytes", context do
        dir = Window.start_with(%{"empty.txt" => ""}, open: "empty.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "text is typed, removed again, and the file written", context do
        Window.keys("ix<Esc>x:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      then_ "it is zero bytes again, not a lone newline", context do
        assert Project.read(context.dir, "empty.txt") == ""
        {:ok, context}
      end
    end

    scenario "a file that is not UTF-8 is shown but not changed" do
      given_ "a file in Latin-1", context do
        dir = Window.start_with(%{"latin.txt" => <<"caf", 0xE9, "\n">>}, open: "latin.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "it is readable, and marked read-only with the reason", context do
        Window.await_all_rows(1, ["café"])
        assert Window.status(1) =~ "[RO]"
        assert Window.status(1) =~ "not UTF-8"
        assert Window.pane(1).read_only
        {:ok, context}
      end

      and_ "an edit is refused", context do
        Window.keys("x")
        Window.await_message("read-only")
        assert Window.error?()
        assert Window.rows(1) == ["café"]
        {:ok, context}
      end

      and_ ":w is refused, and the bytes on disk are untouched", context do
        Window.keys(":w<CR>")
        Window.await_message("read-only")
        assert Project.read(context.dir, "latin.txt") == <<"caf", 0xE9, "\n">>
        {:ok, context}
      end
    end

    scenario "a binary file opens without harm" do
      given_ "a file of arbitrary bytes", context do
        bytes = <<0, 1, 2, 255, 254, 10, 0, 65, 66, 10>>
        dir = Window.start_with(%{"blob.bin" => bytes}, open: "blob.bin")
        {:ok, Map.merge(context, %{dir: dir, bytes: bytes})}
      end

      then_ "it is read-only and the editor still works", context do
        Window.await_status(1, "[RO]")
        Window.keys("Gggjx")
        Window.await_message("read-only")
        assert Project.read(context.dir, "blob.bin") == context.bytes
        Window.keys(":enew<CR>ifine<Esc>")
        Window.await_all_rows(1, ["fine"])
        {:ok, context}
      end
    end
  end

  spex "Reloading", description: ":e! takes the file as it is on disk" do
    scenario ":e! throws away unsaved changes" do
      given_ "a file with unsaved changes", context do
        Window.start_with(%{"a.txt" => "on disk\n"}, open: "a.txt")
        Window.keys("ccchanged in the buffer<Esc>")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      when_ ":e! is run", context do
        Window.keys(":e!<CR>")
        {:ok, context}
      end

      then_ "the buffer is the file again, and unmodified", context do
        Window.await_all_rows(1, ["on disk"])
        Window.await_message("Reloaded")
        refute Window.status(1) =~ "[+]"
        {:ok, context}
      end
    end

    scenario ":e! with the file's own name does the same" do
      given_ "a file with unsaved changes", context do
        Window.start_with(%{"a.txt" => "on disk\n"}, open: "a.txt")
        Window.keys("ccchanged<Esc>")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      when_ ":e! a.txt is run", context do
        Window.keys(":e! a.txt<CR>")
        {:ok, context}
      end

      then_ "the changes are gone", context do
        Window.await_all_rows(1, ["on disk"])
        Window.await(fn -> not (Window.status(1) =~ "[+]") end)
        {:ok, context}
      end
    end
  end
end
