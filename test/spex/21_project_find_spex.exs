defmodule VimScenic.ProjectFindSpex do
  @moduledoc """
  Finding text across the project.

  `:grep` fills a list of matching lines, grouped by file, in a pane of its
  own. The scenarios check the list as drawn, jump from it into files, walk
  the results from the editor, and try the flags, the files that must be
  skipped, and the buffers that must be searched as they are and not as
  they are on disk.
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

  @files %{
    "lib/cart.ex" => "defmodule Cart do\n  def total(items), do: Enum.sum(items)\nend\n",
    "lib/order.ex" =>
      "defmodule Order do\n  def place(items) do\n    total = Cart.total(items)\n    {:ok, total}\n  end\nend\n",
    "test/cart_test.exs" => "assert Cart.total([1, 2]) == 3\n",
    "notes.txt" => "Total and TOTAL\n"
  }

  defp results, do: Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list))

  # Run a search and wait for its list to be complete.
  defp grep(args) do
    Window.keys(":grep #{args}<CR>")
    pane = Window.await(fn -> results() end)

    Window.await(fn ->
      (first = List.first(Window.rows(pane))) && first =~ ~r/\d+ lines? in \d+ files?|no matches/
    end)

    pane
  end

  defp editor, do: hd(Window.pane_ids() -- [results()])

  spex "Searching the project", description: ":grep and its list" do
    scenario "the list groups matching lines by file" do
      given_ "a project with matches in four files", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, context}
      end

      when_ ":grep total is run", context do
        {:ok, Map.put(context, :pane, grep("total"))}
      end

      then_ "the list is a heading, then each file with its count and its lines", context do
        assert Window.rows(context.pane) == [
                 "Find \"total\"   5 lines in 4 files",
                 "lib/cart.ex (1)",
                 "  2:   def total(items), do: Enum.sum(items)",
                 "lib/order.ex (2)",
                 "  3:     total = Cart.total(items)",
                 "  4:     {:ok, total}",
                 "notes.txt (1)",
                 "  1: Total and TOTAL",
                 "test/cart_test.exs (1)",
                 "  1: assert Cart.total([1, 2]) == 3"
               ]

        {:ok, context}
      end

      and_ "the list opened below the file and has the keyboard", context do
        assert Window.focused_pane() == context.pane
        assert Window.bounds(context.pane).top > Window.bounds(editor()).top
        assert Window.status(context.pane) =~ "find: total"
        {:ok, context}
      end

      and_ "the file pane still shows the file", context do
        assert Window.status(editor()) =~ "lib/cart.ex"
        {:ok, context}
      end
    end

    scenario "Enter on a line jumps to it in the file pane" do
      given_ "a list of results", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, Map.put(context, :pane, grep("total"))}
      end

      when_ "the cursor is put on a line of another file and Enter pressed", context do
        Window.keys("/Cart\\.total\\(items<CR>")
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "the file pane shows that file with the cursor on the match", context do
        pane = editor()
        Window.await_status(pane, "lib/order.ex")
        Window.await_status(pane, "3:")
        assert Window.focused_pane() == pane
        row = Window.cursor(pane).row
        assert Enum.at(Window.rows(pane), row) == "    total = Cart.total(items)"
        {:ok, context}
      end

      and_ "the list is still open", context do
        assert Window.rows(context.pane) |> hd() =~ "5 lines in 4 files"
        {:ok, context}
      end
    end

    scenario "Enter on a file's heading goes to its first match" do
      given_ "a list of results with the cursor on a file heading", context do
        Window.start_with(@files, open: "lib/cart.ex")
        pane = grep("total")
        Window.keys("/^test<CR>")
        {:ok, Map.put(context, :pane, pane)}
      end

      when_ "Enter is pressed", context do
        Window.keys("<CR>")
        {:ok, context}
      end

      then_ "that file is shown at its first match", context do
        Window.await_status(editor(), "test/cart_test.exs")
        Window.await_status(editor(), "1:")
        {:ok, context}
      end
    end

    scenario "]q and [q walk the results from the editor, and wrap around" do
      given_ "results, and the keyboard back in the file pane", context do
        Window.start_with(@files, open: "lib/cart.ex")
        pane = grep("total")
        Window.keys("<C-w>k")
        Window.await(fn -> Window.focused_pane() != pane end)
        {:ok, Map.put(context, :pane, pane)}
      end

      then_ "]q visits each match in order and says which it is", context do
        expected = [
          {"lib/cart.ex", "2:", "(1 of 5)"},
          {"lib/order.ex", "3:", "(2 of 5)"},
          {"lib/order.ex", "4:", "(3 of 5)"},
          {"notes.txt", "1:", "(4 of 5)"},
          {"test/cart_test.exs", "1:", "(5 of 5)"}
        ]

        for {file, line, count} <- expected do
          Window.keys("]q")
          Window.await_message(count)
          Window.await_status(editor(), file)
          Window.await_status(editor(), line)
        end

        {:ok, context}
      end

      and_ "after the last it wraps to the first", context do
        Window.keys("]q")
        Window.await_message("(1 of 5)")
        Window.await_status(editor(), "lib/cart.ex")
        {:ok, context}
      end

      and_ "[q goes backwards, wrapping to the last", context do
        Window.keys("[q")
        Window.await_message("(5 of 5)")
        Window.await_status(editor(), "test/cart_test.exs")
        {:ok, context}
      end

      and_ "the list's own cursor follows along", context do
        row = Window.cursor(context.pane).row
        assert Enum.at(Window.rows(context.pane), row) == "  1: assert Cart.total([1, 2]) == 3"
        {:ok, context}
      end
    end

    scenario "the list can be closed and brought back" do
      given_ "results", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, Map.put(context, :pane, grep("total"))}
      end

      when_ "q is pressed in the list", context do
        Window.keys("q")
        {:ok, context}
      end

      then_ "the list's pane is gone and the file pane has the keyboard", context do
        Window.await(fn -> results() == nil end)
        assert length(Window.pane_ids()) == 1
        {:ok, context}
      end

      and_ "]q still works without the list on screen", context do
        Window.keys("]q")
        Window.await_message("of 5)")
        {:ok, context}
      end

      and_ ":copen shows the same results again", context do
        Window.keys(":copen<CR>")
        pane = Window.await(fn -> results() end)
        Window.await(fn -> (hd(Window.rows(pane)) || "") =~ "5 lines in 4 files" end)
        {:ok, context}
      end
    end

    scenario "a second search replaces the first in the same pane" do
      given_ "results for one word", context do
        Window.start_with(@files, open: "lib/cart.ex")
        grep("total")
        {:ok, context}
      end

      when_ "another word is searched for", context do
        {:ok, Map.put(context, :pane, grep("place"))}
      end

      then_ "there is still one list, now for the new word", context do
        assert Enum.count(Window.pane_ids(), &(Window.pane(&1).type == :list)) == 1
        assert hd(Window.rows(context.pane)) == "Find \"place\"   1 line in 1 file"
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end
    end
  end

  spex "What is searched and how", description: "Flags, skipped files, unsaved buffers" do
    scenario "case" do
      given_ "files with the word in several cases", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, context}
      end

      then_ "a pattern without capitals ignores case", context do
        pane = grep("total")
        assert Window.text(pane) =~ "Total and TOTAL"
        {:ok, context}
      end

      and_ "a pattern with a capital matches only that spelling", context do
        pane = grep("Total")
        assert hd(Window.rows(pane)) == "Find \"Total\"   1 line in 1 file"
        {:ok, context}
      end

      and_ "-s matches case even without capitals", context do
        pane = grep("-s total")
        assert hd(Window.rows(pane)) =~ "4 lines in 3 files"
        refute Window.text(pane) =~ "notes.txt"
        {:ok, context}
      end

      and_ "-i ignores case even with capitals", context do
        pane = grep("-i TOTAL")
        assert hd(Window.rows(pane)) =~ "5 lines in 4 files"
        {:ok, context}
      end
    end

    scenario "whole words, literal text and file globs" do
      given_ "the project", context do
        Window.start_with(
          Map.merge(@files, %{
            "regex.txt" => "a.b and axb\nsubtotal\n",
            "quoted.txt" => "say \"hello world\" twice\nhello world unquoted\n"
          }),
          open: "lib/cart.ex"
        )

        {:ok, context}
      end

      then_ "-w does not match inside a longer word", context do
        pane = grep("-w total")
        refute Window.text(pane) =~ "subtotal"
        assert hd(Window.rows(pane)) =~ "5 lines in 4 files"
        pane = grep("total")
        assert Window.text(pane) =~ "subtotal"
        {:ok, context}
      end

      and_ "the pattern is a regular expression, unless -F says it is text", context do
        pane = grep("a.b")
        assert Window.text(pane) =~ "  1: a.b and axb"
        pane = grep("-F a.b")
        assert hd(Window.rows(pane)) =~ "1 line in 1 file"
        pane = grep("ax?b")
        assert hd(Window.rows(pane)) =~ "1 line in 1 file"
        {:ok, context}
      end

      and_ "-g limits the search to files matching a glob", context do
        pane = grep("-g *.txt total")
        text = Window.text(pane)
        assert text =~ "notes.txt"
        assert text =~ "regex.txt"
        refute text =~ "lib/cart.ex"
        {:ok, context}
      end

      and_ "the rest of the line is the pattern: spaces need no quoting", context do
        pane = grep("Total and")
        assert hd(Window.rows(pane)) == "Find \"Total and\"   1 line in 1 file"
        {:ok, context}
      end

      and_ "so quotes are searched for like any other character", context do
        pane = grep("\"hello world\"")
        assert Window.text(pane) =~ "  1: say \"hello world\" twice"
        assert hd(Window.rows(pane)) =~ "1 line in 1 file"
        {:ok, context}
      end
    end

    scenario "a search that finds nothing says so" do
      given_ "the project", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, context}
      end

      when_ "a word that is nowhere is searched for", context do
        {:ok, Map.put(context, :pane, grep("zebracrossing"))}
      end

      then_ "the list holds the heading alone, saying there were no matches", context do
        assert Window.rows(context.pane) == ["Find \"zebracrossing\"   no matches"]
        {:ok, context}
      end

      and_ "]q has nowhere to go and says so", context do
        Window.keys("]q")
        Window.await(fn -> Window.messages() != [] end)
        assert Window.status(editor()) =~ "lib/cart.ex"
        {:ok, context}
      end
    end

    scenario "a bad pattern and a missing pattern are errors" do
      given_ "the project", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, context}
      end

      then_ "an unclosed bracket is reported", context do
        Window.keys(":grep (<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end

      and_ ":grep alone asks for a pattern", context do
        Window.keys(":grep<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end

      and_ "the file pane is as it was", context do
        assert Window.status(editor()) =~ "lib/cart.ex"
        {:ok, context}
      end
    end

    scenario "ignored and binary files are skipped" do
      given_ "a Git repository with an ignored directory and a binary file", context do
        dir =
          Project.create(%{
            "src/main.txt" => "needle here\n",
            "build/out.txt" => "needle in build\n",
            ".gitignore" => "build/\n",
            "blob.bin" => <<0, 1, 2, "needle", 0>>
          })

        Project.git_init(dir)
        Window.start(dir)
        {:ok, context}
      end

      when_ "the word is searched for", context do
        {:ok, Map.put(context, :pane, grep("needle"))}
      end

      then_ "only the tracked text file is listed", context do
        assert Window.rows(context.pane) == [
                 "Find \"needle\"   1 line in 1 file",
                 "src/main.txt (1)",
                 "  1: needle here"
               ]

        {:ok, context}
      end
    end

    scenario "an unsaved buffer is searched as it is, not as it is on disk" do
      given_ "a file whose buffer has an unsaved line", context do
        Window.start_with(@files, open: "lib/cart.ex")
        Window.keys("Go# zanzibar is only in the buffer<Esc>")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      when_ "the unsaved word is searched for", context do
        {:ok, Map.put(context, :pane, grep("zanzibar"))}
      end

      then_ "the buffer's line is found, at its line number in the buffer", context do
        assert Window.rows(context.pane) == [
                 "Find \"zanzibar\"   1 line in 1 file",
                 "lib/cart.ex (1)",
                 "  4: # zanzibar is only in the buffer"
               ]

        {:ok, context}
      end
    end

    scenario "a result in a file that is not open yet opens it" do
      given_ "results, with only one of the files open", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, Map.put(context, :pane, grep("TOTAL"))}
      end

      when_ "the only result is opened", context do
        Window.keys("jj<CR>")
        {:ok, context}
      end

      then_ "the file is opened and shown at the match", context do
        Window.await_status(editor(), "notes.txt")
        Window.await_all_rows(editor(), ["Total and TOTAL"])
        {:ok, context}
      end
    end

    scenario "results can be dismissed from the list" do
      given_ "results", context do
        Window.start_with(@files, open: "lib/cart.ex")
        {:ok, Map.put(context, :pane, grep("total"))}
      end

      when_ "dd is pressed on a result line", context do
        Window.keys("/ok, total<CR>dd")
        {:ok, context}
      end

      then_ "that line leaves the list", context do
        Window.await(fn -> not (Window.text(context.pane) =~ "{:ok, total}") end)
        assert Window.text(context.pane) =~ "total = Cart.total(items)"
        {:ok, context}
      end
    end

    scenario "a glob with no slash names files wherever they are" do
      given_ "a project with source files in directories", context do
        Window.start_with(@files)
        {:ok, context}
      end

      then_ "-g *.ex finds matches in lib/, and not in the test or the notes", context do
        pane = grep("-g *.ex total")
        text = Window.text(pane)
        assert text =~ "lib/cart.ex"
        assert text =~ "lib/order.ex"
        refute text =~ "cart_test.exs"
        refute text =~ "notes.txt"
        {:ok, context}
      end

      and_ "with a slash it is a path from the project directory", context do
        pane = grep("-g test/*.exs total")
        text = Window.text(pane)
        assert text =~ "test/cart_test.exs"
        refute text =~ "lib/"
        {:ok, context}
      end

      and_ "flags with nothing to look for are refused, and the list is left alone", context do
        before = Window.text(results())
        Window.keys(":grep -g *.ex<CR>")
        Window.await_message("Usage: grep")
        assert Window.text(results()) == before
        {:ok, context}
      end
    end
  end
end
