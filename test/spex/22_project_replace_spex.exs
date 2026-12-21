defmodule VimScenic.ProjectReplaceSpex do
  @moduledoc """
  Replacing text across the project, with a review first.

  `:replace` writes nothing. It lists every line it would change beside
  what it would become; lines and whole files can be dismissed and
  restored; `A` applies the rest. The assertions that matter are on the
  disk and on the open buffers: what was dismissed must be untouched, what
  is open must change through its buffer so it can be undone, and a line
  that no longer reads as it did in the preview must be left alone.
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

  @cart "defmodule Cart do\n  def total(items), do: Enum.sum(items)\nend\n"
  @order "defmodule Order do\n  def place(items) do\n    total = Cart.total(items)\n    {:ok, total}\n  end\nend\n"
  @test_file "assert Cart.total([1, 2]) == 3\n"

  @files %{"lib/cart.ex" => @cart, "lib/order.ex" => @order, "test/cart_test.exs" => @test_file}

  defp list, do: Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list))

  defp replace(args) do
    Window.keys(":replace #{args}<CR>")
    pane = Window.await(fn -> list() end)

    Window.await(fn ->
      (hd(Window.rows(pane)) || "") =~ ~r/^Replace .*(\d+ lines? in \d+ files?|no matches)/
    end)

    pane
  end

  defp unchanged?(dir),
    do: Enum.all?(@files, fn {path, text} -> Project.read(dir, path) == text end)

  spex "The preview", description: "What :replace shows before anything is written" do
    scenario "each matching line is shown as it is and as it would become" do
      given_ "a project with the word in three files", context do
        dir = Window.start_with(@files)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":replace total sum_of is run", context do
        {:ok, Map.put(context, :pane, replace("total sum_of"))}
      end

      then_ "the list pairs every line with its replacement, file by file", context do
        assert Window.rows(context.pane) == [
                 "Replace \"total\" with \"sum_of\"   4 lines in 3 files   A apply · dd dismiss · U restore",
                 "lib/cart.ex (1)",
                 "  2 -   def total(items), do: Enum.sum(items)",
                 "    +   def sum_of(items), do: Enum.sum(items)",
                 "lib/order.ex (2)",
                 "  3 -     total = Cart.total(items)",
                 "    +     sum_of = Cart.sum_of(items)",
                 "  4 -     {:ok, total}",
                 "    +     {:ok, sum_of}",
                 "test/cart_test.exs (1)",
                 "  1 - assert Cart.total([1, 2]) == 3",
                 "    + assert Cart.sum_of([1, 2]) == 3"
               ]

        {:ok, context}
      end

      and_ "nothing has been written", context do
        assert unchanged?(context.dir)
        {:ok, context}
      end

      and_ "closing the list without applying writes nothing either", context do
        Window.keys("q")
        Window.await(fn -> list() == nil end)
        assert unchanged?(context.dir)
        {:ok, context}
      end
    end

    scenario "a line can be dismissed, a whole file can, and U brings them back" do
      given_ "a preview", context do
        dir = Window.start_with(@files)
        {:ok, Map.merge(context, %{dir: dir, pane: replace("total sum_of")})}
      end

      when_ "dd is pressed on one line", context do
        Window.keys("/ok, total<CR>dd")
        {:ok, context}
      end

      then_ "the line is marked dismissed and its replacement is no longer shown", context do
        Window.await_text(context.pane, "  4 -     {:ok, total}    (dismissed)")
        refute Window.text(context.pane) =~ "{:ok, sum_of}"
        assert Window.text(context.pane) =~ "sum_of = Cart.sum_of(items)"
        {:ok, context}
      end

      and_ "dd on a file's heading dismisses every line under it", context do
        Window.keys("/^test<CR>dd")
        Window.await_text(context.pane, "  1 - assert Cart.total([1, 2]) == 3    (dismissed)")
        refute Window.text(context.pane) =~ "Cart.sum_of([1, 2])"
        {:ok, context}
      end

      and_ "U restores everything that was dismissed", context do
        Window.keys("U")
        Window.await(fn -> not (Window.text(context.pane) =~ "(dismissed)") end)
        assert Window.text(context.pane) =~ "{:ok, sum_of}"
        assert Window.text(context.pane) =~ "Cart.sum_of([1, 2])"
        {:ok, context}
      end

      and_ "through all of it, the disk is untouched", context do
        assert unchanged?(context.dir)
        {:ok, context}
      end
    end
  end

  spex "Applying", description: "What A writes, and what it leaves alone" do
    scenario "files that are not open are rewritten on disk; dismissed lines are not" do
      given_ "a preview with the test file dismissed", context do
        dir = Window.start_with(@files)
        pane = replace("total sum_of")
        Window.keys("/^test<CR>dd")
        Window.await_text(pane, "(dismissed)")
        {:ok, Map.merge(context, %{dir: dir, pane: pane})}
      end

      when_ "A is pressed", context do
        Window.keys("A")
        {:ok, context}
      end

      then_ "the two other files hold the replacement", context do
        Window.await(fn -> Project.read(context.dir, "lib/cart.ex") =~ "def sum_of(items)" end)

        assert Project.read(context.dir, "lib/order.ex") ==
                 "defmodule Order do\n  def place(items) do\n    sum_of = Cart.sum_of(items)\n    {:ok, sum_of}\n  end\nend\n"

        {:ok, context}
      end

      and_ "the dismissed file is byte for byte what it was", context do
        assert Project.read(context.dir, "test/cart_test.exs") == @test_file
        {:ok, context}
      end

      and_ "the echo area counts what was replaced", context do
        Window.await_message("Replaced 3 lines in 2 files")
        refute Window.error?()
        {:ok, context}
      end
    end

    scenario "a file that is open changes through its buffer, as one undo step" do
      given_ "one of the files open, and a preview", context do
        dir = Window.start_with(@files, open: "lib/order.ex")
        {:ok, Map.merge(context, %{dir: dir, pane: replace("total sum_of")})}
      end

      when_ "A is pressed", context do
        Window.keys("A")
        Window.await_message("Replaced")
        {:ok, context}
      end

      then_ "the pane showing the file shows the replacement and is marked modified", context do
        Window.await_text(1, "sum_of = Cart.sum_of(items)")
        Window.await_text(1, "{:ok, sum_of}")
        Window.await_status(1, "[+]")
        {:ok, context}
      end

      and_ "its file on disk is not written yet: that is the user's to save", context do
        assert Project.read(context.dir, "lib/order.ex") == @order
        {:ok, context}
      end

      and_ "the files that were not open were written", context do
        assert Project.read(context.dir, "lib/cart.ex") =~ "def sum_of"
        {:ok, context}
      end

      and_ "one u in that pane undoes both of its lines", context do
        Window.keys("<C-w>k")
        Window.await(fn -> Window.focused_pane() == 1 end)
        Window.keys("u")
        Window.await_text(1, "total = Cart.total(items)")
        Window.await_text(1, "{:ok, total}")
        {:ok, context}
      end
    end

    scenario "a line that changed after the preview is left alone and reported" do
      given_ "a preview, after which one file is edited by another program", context do
        dir = Window.start_with(@files)
        pane = replace("total sum_of")

        Project.write(
          dir,
          "lib/cart.ex",
          "defmodule Cart do\n  def total(list), do: Enum.sum(list)\nend\n"
        )

        {:ok, Map.merge(context, %{dir: dir, pane: pane})}
      end

      when_ "A is pressed", context do
        Window.keys("A")
        {:ok, context}
      end

      then_ "the edited file keeps the other program's text", context do
        Window.await(fn -> Project.read(context.dir, "lib/order.ex") =~ "sum_of" end)

        assert Project.read(context.dir, "lib/cart.ex") ==
                 "defmodule Cart do\n  def total(list), do: Enum.sum(list)\nend\n"

        {:ok, context}
      end

      and_ "the message counts what was replaced and what was not", context do
        Window.await_message("Replaced 3 lines in 2 files; 1 not applied")
        {:ok, context}
      end

      and_ "the list marks each line: done, or not applied and why", context do
        Window.await_text(context.pane, "not applied: the line changed")
        text = Window.text(context.pane)
        assert text =~ "    +     sum_of = Cart.sum_of(items)    ✓"

        assert text =~
                 "    +   def sum_of(items), do: Enum.sum(items)    not applied: the line changed"

        assert hd(Window.rows(context.pane)) =~ "replaced 3 lines, 1 not applied"
        {:ok, context}
      end
    end

    scenario "applying twice changes nothing the second time" do
      given_ "a preview already applied", context do
        dir = Window.start_with(@files)
        pane = replace("total sum_of")
        Window.keys("A")
        Window.await_message("Replaced 4 lines in 3 files")
        after_first = for {path, _} <- @files, into: %{}, do: {path, Project.read(dir, path)}
        {:ok, Map.merge(context, %{dir: dir, pane: pane, after_first: after_first})}
      end

      when_ "A is pressed again", context do
        Window.keys("A")
        {:ok, context}
      end

      then_ "the files are exactly as the first apply left them", context do
        Window.await_message("Nothing to apply")
        for {path, text} <- context.after_first, do: assert(Project.read(context.dir, path) == text)
        {:ok, context}
      end
    end

    scenario ":apply does what A does, from anywhere" do
      given_ "a preview, and the keyboard back in the file pane", context do
        dir = Window.start_with(@files, open: "lib/cart.ex")
        pane = replace("total sum_of")
        Window.keys("<C-w>k")
        Window.await(fn -> Window.focused_pane() != pane end)
        {:ok, Map.merge(context, %{dir: dir, pane: pane})}
      end

      when_ ":apply is run", context do
        Window.keys(":apply<CR>")
        {:ok, context}
      end

      then_ "the replacements are made", context do
        Window.await_message("Replaced")
        assert Project.read(context.dir, "lib/order.ex") =~ "Cart.sum_of(items)"
        {:ok, context}
      end
    end

    scenario ":apply with nothing to apply is an error" do
      given_ "no replace has been previewed", context do
        Window.start_with(@files)
        {:ok, context}
      end

      when_ ":apply is run", context do
        Window.keys(":apply<CR>")
        {:ok, context}
      end

      then_ "the editor says so", context do
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end
    end
  end

  spex "Patterns and replacements", description: "Groups, literal text, spaces, case" do
    scenario "the replacement can reuse groups and the whole match" do
      given_ "a project", context do
        dir = Window.start_with(%{"a.txt" => "call(alpha, beta)\nnote: here\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "\\1 and \\2 stand for the groups", context do
        pane = replace("\"call\\((\\w+), (\\w+)\\)\" \"call(\\2, \\1)\"")
        assert Window.text(pane) =~ "    + call(beta, alpha)"
        {:ok, context}
      end

      and_ "& stands for the whole match", context do
        # <lt> is how the key notation writes a literal <
        pane = replace("note <lt>&>")
        assert Window.text(pane) =~ "    + <note>: here"
        {:ok, context}
      end
    end

    scenario "the /pattern/replacement/ form keeps spaces without quoting" do
      given_ "a file with a phrase", context do
        dir = Window.start_with(%{"a.txt" => "the quick brown fox\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the phrase is replaced by another with spaces", context do
        pane = replace("/quick brown/slow red/")
        Window.keys("A")
        {:ok, Map.put(context, :pane, pane)}
      end

      then_ "the file holds the new phrase", context do
        Window.await(fn -> Project.read(context.dir, "a.txt") == "the slow red fox\n" end)
        {:ok, context}
      end
    end

    scenario "-F takes both the pattern and the replacement as plain text" do
      given_ "a file with characters that mean something in a pattern", context do
        dir = Window.start_with(%{"a.txt" => "price (USD) is $5.00 & more\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the bracketed text is replaced literally, by text with an & in it", context do
        replace("-F (USD) [R&D]")
        Window.keys("A")
        {:ok, context}
      end

      then_ "neither the brackets nor the & were taken for anything else", context do
        Window.await(fn ->
          Project.read(context.dir, "a.txt") == "price [R&D] is $5.00 & more\n"
        end)

        {:ok, context}
      end
    end

    scenario "with only a pattern, the matches are deleted" do
      given_ "a file", context do
        dir = Window.start_with(%{"a.txt" => "keep REMOVE keep\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":replace is given one argument and applied", context do
        pane = replace("\" REMOVE\"")
        assert Window.text(pane) =~ "    + keep keep"
        Window.keys("A")
        {:ok, context}
      end

      then_ "the matched text is gone", context do
        Window.await(fn -> Project.read(context.dir, "a.txt") == "keep keep\n" end)
        {:ok, context}
      end
    end

    scenario ":replace without arguments, or with a bad pattern, is an error" do
      given_ "a project", context do
        dir = Window.start_with(@files)
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ ":replace alone explains how to use it", context do
        Window.keys(":replace<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end

      and_ "an unclosed bracket is reported", context do
        Window.keys(":replace ( x<CR>")
        Window.await(fn -> Window.error?() end)
        {:ok, context}
      end

      and_ "nothing was written", context do
        assert unchanged?(context.dir)
        {:ok, context}
      end
    end

    scenario "a pattern that matches nothing gives an empty preview" do
      given_ "a project", context do
        dir = Window.start_with(@files)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "a word that is nowhere is to be replaced", context do
        {:ok, Map.put(context, :pane, replace("zebracrossing lion"))}
      end

      then_ "the list says there is nothing, and A changes nothing", context do
        assert hd(Window.rows(context.pane)) =~ "no matches"
        Window.keys("A")
        assert unchanged?(context.dir)
        {:ok, context}
      end
    end
  end
end
