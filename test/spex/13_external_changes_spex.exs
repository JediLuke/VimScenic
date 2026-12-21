defmodule VimScenic.ExternalChangesSpex do
  @moduledoc """
  Files change underneath an editor: a formatter runs, a branch is checked
  out, another program saves.

  Nothing here pokes the editor to make it look. Each scenario writes to
  the disk and waits for the editor's own watcher to notice, so what is
  covered is the whole path: detection, the document, the frame, the pane,
  the echo area.

  The rule under test: a buffer without unsaved changes follows the disk; a
  buffer with them is never overwritten, and writing it over newer content
  on disk has to be asked for with `!`.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 120_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  # mtime has one-second resolution on some filesystems: make sure the write
  # lands in a later second than the read did.
  defp write_later(dir, path, contents) do
    Process.sleep(1_100)
    Project.write(dir, path, contents)
  end

  spex "A file changes on disk", description: "Reload when safe, warn when not" do
    scenario "an unmodified buffer follows the disk" do
      given_ "a file open and unchanged", context do
        dir = Window.start_with(%{"watched.txt" => "before\n"}, open: "watched.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "another program rewrites it", context do
        write_later(context.dir, "watched.txt", "after\nwith a second line\n")
        {:ok, context}
      end

      then_ "the pane shows the new content without being asked", context do
        Window.await_all_rows(1, ["after", "with a second line"], 8_000)
        {:ok, context}
      end

      and_ "the echo area says it was reloaded, and the buffer is not modified", context do
        Window.await_message("changed on disk: reloaded")
        refute Window.error?()
        refute Window.pane(1).modified
        assert Window.pane(1).lines == 2
        {:ok, context}
      end

      and_ "a second change is followed as well", context do
        write_later(context.dir, "watched.txt", "third version\n")
        Window.await_all_rows(1, ["third version"], 8_000)
        {:ok, context}
      end
    end

    scenario "the cursor stays on its line when the file is reloaded" do
      given_ "the cursor on line 30 of a file", context do
        text = Enum.map_join(1..60, "\n", &"line #{&1}") <> "\n"
        dir = Window.start_with(%{"long.txt" => text}, open: "long.txt")
        Window.keys("30G")
        Window.await_status(1, "30:1")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "a line is appended to the file on disk", context do
        text = Enum.map_join(1..60, "\n", &"line #{&1}") <> "\nline 61\n"
        write_later(context.dir, "long.txt", text)
        {:ok, context}
      end

      then_ "the buffer has the new line and the cursor is still on line 30", context do
        Window.await(fn -> Window.pane(1).lines == 61 end, 8_000)
        assert Window.status(1) =~ "30:1"
        {:ok, context}
      end
    end

    scenario "a buffer with unsaved changes is not overwritten" do
      given_ "a file with an unsaved change", context do
        dir = Window.start_with(%{"work.txt" => "on disk\n"}, open: "work.txt")
        Window.keys("ccmy unsaved work<Esc>")
        Window.await_status(1, "[+]")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "another program rewrites the file", context do
        write_later(context.dir, "work.txt", "theirs\n")
        {:ok, context}
      end

      then_ "the editor warns, as an error", context do
        Window.await_message("changed on disk, and this buffer has unsaved changes", 8_000)
        assert Window.error?()
        {:ok, context}
      end

      and_ "the pane still holds the unsaved work", context do
        assert Window.rows(1) == ["my unsaved work"]
        assert Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ ":w refuses to write over the newer file", context do
        Window.keys(":w<CR>")
        Window.await_message("changed on disk since it was read")
        assert Window.message() =~ "!"
        assert Project.read(context.dir, "work.txt") == "theirs\n"
        {:ok, context}
      end

      and_ ":w! writes it", context do
        Window.keys(":w!<CR>")
        Window.await(fn -> Project.read(context.dir, "work.txt") == "my unsaved work\n" end)
        Window.await(fn -> not (Window.status(1) =~ "[+]") end)
        {:ok, context}
      end
    end

    scenario "the other way out of a conflict: :e! takes the disk" do
      given_ "a conflict between the buffer and the disk", context do
        dir = Window.start_with(%{"work.txt" => "on disk\n"}, open: "work.txt")
        Window.keys("ccmine<Esc>")
        write_later(dir, "work.txt", "theirs\n")
        Window.await_message("changed on disk", 8_000)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":e! is run", context do
        Window.keys(":e!<CR>")
        {:ok, context}
      end

      then_ "the buffer is what the other program wrote", context do
        Window.await_all_rows(1, ["theirs"])
        refute Window.status(1) =~ "[+]"
        assert Project.read(context.dir, "work.txt") == "theirs\n"
        {:ok, context}
      end
    end

    scenario "a file whose time changes but whose content does not has not changed" do
      given_ "a file with an unsaved change in its buffer", context do
        dir = Window.start_with(%{"touched.txt" => "the same bytes\n"}, open: "touched.txt")
        Window.keys("A, plus my edit<Esc>")
        Window.await_status(1, "[+]")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the file is touched, and rewritten with the bytes it already had", context do
        Process.sleep(1_100)
        File.touch!(Path.join(context.dir, "touched.txt"))
        Project.write(context.dir, "touched.txt", "the same bytes\n")
        Process.sleep(3_500)
        Window.keys("l")
        {:ok, context}
      end

      then_ "there is no warning: nothing changed on disk", context do
        assert Window.messages() == []
        assert Window.rows(1) == ["the same bytes, plus my edit"]
        {:ok, context}
      end

      and_ ":w writes without having to be forced", context do
        Window.keys(":w<CR>")
        Window.await_message("written")
        assert Project.read(context.dir, "touched.txt") == "the same bytes, plus my edit\n"
        {:ok, context}
      end
    end

    scenario "saving does not trigger the watcher against the editor's own write" do
      given_ "a file changed and saved by the editor", context do
        Window.start_with(%{"mine.txt" => "v1\n"}, open: "mine.txt")
        Window.keys("ccv2<Esc>:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      when_ "more than a watch interval passes and a key is pressed", context do
        Process.sleep(3_500)
        Window.keys("l")
        {:ok, context}
      end

      then_ "there is no talk of a change on disk", context do
        assert Window.messages() == []
        assert Window.rows(1) == ["v2"]
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "a change on disk reaches every pane showing the file" do
      given_ "one file in two panes", context do
        dir = Window.start_with(%{"shared.txt" => "old\n"}, open: "shared.txt")
        Window.keys(":vs<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the file is rewritten", context do
        write_later(context.dir, "shared.txt", "new\n")
        {:ok, context}
      end

      then_ "both panes show the new content", context do
        Window.await(fn -> Enum.all?(Window.pane_ids(), &(Window.rows(&1) == ["new"])) end, 8_000)
        {:ok, context}
      end
    end

    scenario "a file that is not shown is still followed" do
      given_ "a file opened, then replaced in its pane by another", context do
        dir =
          Window.start_with(%{"hidden.txt" => "old\n", "shown.txt" => "x\n"}, open: "hidden.txt")

        Window.keys(":e shown.txt<CR>")
        Window.await_all_rows(1, ["x"])
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the hidden file changes on disk and is then shown again", context do
        write_later(context.dir, "hidden.txt", "new\n")
        Process.sleep(3_500)
        Window.keys(":b hidden.txt<CR>")
        {:ok, context}
      end

      then_ "it shows the new content", context do
        Window.await_all_rows(1, ["new"], 8_000)
        {:ok, context}
      end
    end

    scenario "a file deleted on disk leaves the buffer, which can be written back" do
      given_ "a file open", context do
        dir = Window.start_with(%{"gone.txt" => "still here\n"}, open: "gone.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the file is deleted", context do
        Process.sleep(1_100)
        Project.delete(context.dir, "gone.txt")
        Process.sleep(3_500)
        {:ok, context}
      end

      then_ "the buffer still holds the text and the editor has not complained of a crash",
            context do
        assert Window.rows(1) == ["still here"]
        assert Window.pane(1).label == "gone.txt"
        {:ok, context}
      end

      and_ "a write puts the file back", context do
        Window.keys("A!<Esc>:w!<CR>")
        Window.await(fn -> Project.exists?(context.dir, "gone.txt") end)
        assert Project.read(context.dir, "gone.txt") == "still here!\n"
        {:ok, context}
      end
    end
  end
end
