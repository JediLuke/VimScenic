defmodule VimScenic.LargeAndOddFilesSpex do
  @moduledoc """
  Files at the edges of what a file can be.

  Very long, very wide, empty, made of nothing but line breaks, deep in a
  tree of directories, among thousands of siblings, with names that have
  spaces in them. The editor does not have to be fast with all of these,
  only correct, and never broken by them.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 300_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  spex "Long files", description: "Hundreds of thousands of lines" do
    scenario "a file of 300,000 lines can be read from end to end and edited" do
      given_ "the file", context do
        text = Enum.map_join(1..300_000, "\n", &"entry #{&1}") <> "\n"
        dir = Window.start_with(%{"long.log" => text}, open: "long.log")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "the pane says how long it is, and the gutter has room for six digits", context do
        assert Window.pane(1).lines == 300_000
        {cell_w, _} = Window.cell_size()
        {x, _, _, _} = Window.cell_rect(1, 0, 0)
        assert_in_delta x, 7 * cell_w, 0.5
        {:ok, context}
      end

      and_ "G shows the last line, numbered 300000", context do
        Window.keys("G")
        Window.await_status(1, "300000:1")
        assert List.last(Window.rows(1)) == "entry 300000"
        assert List.last(Window.lines_shown(1)) == 300_000
        {:ok, context}
      end

      and_ "a line in the middle is reached by number and by search", context do
        Window.keys(":150000<CR>")
        Window.await_status(1, "150000:1")
        Window.keys("/entry 222222$<CR>")
        Window.await_status(1, "222222:1")
        {:ok, context}
      end

      and_ "an edit at each end and a write change exactly those bytes", context do
        Window.keys("ggIfirst <Esc>GA last<Esc>:w<CR>")
        Window.await_message("written")
        written = Project.read(context.dir, "long.log")
        assert String.starts_with?(written, "first entry 1\nentry 2\n")
        assert String.ends_with?(written, "entry 299999\nentry 300000 last\n")

        assert byte_size(written) ==
                 byte_size(Enum.map_join(1..300_000, "\n", &"entry #{&1}")) + 1 + 11

        {:ok, context}
      end
    end

    scenario "deleting most of a very long file, and undoing it" do
      given_ "a file of 100,000 lines", context do
        text = Enum.map_join(1..100_000, "\n", &"row #{&1}")
        Window.start_with(%{"rows.txt" => text}, open: "rows.txt")
        {:ok, context}
      end

      when_ "everything from line 11 to the end is deleted", context do
        Window.keys("11GdG")
        {:ok, context}
      end

      then_ "ten lines are left", context do
        Window.await(fn -> Window.pane(1).lines == 10 end)
        assert List.last(Window.rows(1)) == "row 10"
        {:ok, context}
      end

      and_ "u brings all of them back", context do
        Window.keys("u")
        Window.await(fn -> Window.pane(1).lines == 100_000 end)
        Window.keys("G")
        Window.await_status(1, "100000:1")
        assert List.last(Window.rows(1)) == "row 100000"
        {:ok, context}
      end
    end
  end

  spex "Wide files", description: "One enormous line" do
    scenario "a file that is one line of a million characters" do
      given_ "the file", context do
        line = String.duplicate("0123456789", 100_000)
        dir = Window.start_with(%{"wide.txt" => line}, open: "wide.txt")
        {:ok, Map.merge(context, %{dir: dir, line: line})}
      end

      then_ "it opens as one line and the row shows its beginning", context do
        assert Window.pane(1).lines == 1
        assert String.starts_with?(context.line, hd(Window.rows(1)))
        {:ok, context}
      end

      and_ "$ reaches its end", context do
        Window.keys("$")
        Window.await_status(1, "1:1000000", 10_000)
        assert String.ends_with?(context.line, hd(Window.rows(1)))
        {:ok, context}
      end

      and_ "text typed at its end is there, and the file is written whole", context do
        Window.keys("AEND<Esc>:w<CR>")
        Window.await_message("written", 10_000)
        assert Project.read(context.dir, "wide.txt") == context.line <> "END"
        {:ok, context}
      end

      and_ "the editor still answers at once afterwards", context do
        Window.keys("0")
        Window.await_status(1, "1:1 ")
        {:ok, context}
      end
    end

    scenario "a few very long lines among ordinary ones" do
      given_ "a file with a 50,000-character line between short lines", context do
        text = "short one\n" <> String.duplicate("wide ", 10_000) <> "\nshort two\n"
        Window.start_with(%{"mixed.txt" => text}, open: "mixed.txt")
        {:ok, context}
      end

      then_ "moving down through it and back keeps the short lines whole", context do
        Window.keys("j$jk0k")
        Window.await_status(1, "1:1 ")
        assert hd(Window.rows(1)) == "short one"
        assert Enum.at(Window.rows(1), 2) == "short two"
        {:ok, context}
      end
    end
  end

  spex "Nearly empty files", description: "Nothing, and nothing but line breaks" do
    scenario "an empty file" do
      given_ "a file of zero bytes", context do
        dir = Window.start_with(%{"empty.txt" => ""}, open: "empty.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "it is one empty line, and every motion is harmless", context do
        assert Window.rows(1) == [""]
        for keys <- ~w(j k h l w b e 0 $ G gg } { x dd D J p u), do: Window.keys(keys)
        assert Window.rows(1) == [""]
        assert Window.mode(1) == "NORMAL"
        {:ok, context}
      end

      and_ "it is not marked modified by keys that changed nothing", context do
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "a file of nothing but line breaks" do
      given_ "a file of five newlines", context do
        dir = Window.start_with(%{"blank.txt" => "\n\n\n\n\n"}, open: "blank.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "it is five empty lines", context do
        assert Window.rows(1) == ["", "", "", "", ""]
        assert Window.pane(1).lines == 5
        {:ok, context}
      end

      and_ "deleting two and writing leaves three newlines", context do
        Window.keys("2dd:w<CR>")
        Window.await_message("written")
        assert Project.read(context.dir, "blank.txt") == "\n\n\n"
        {:ok, context}
      end
    end

    scenario "a file that is one character with no newline" do
      given_ "the file", context do
        dir = Window.start_with(%{"x.txt" => "x"}, open: "x.txt")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "the character is deleted and the file written", context do
        Window.keys("x:w<CR>")
        Window.await_message("written")
        {:ok, context}
      end

      then_ "the file is empty", context do
        assert Project.read(context.dir, "x.txt") == ""
        {:ok, context}
      end
    end
  end

  spex "Names and places", description: "Spaces, depth and crowds" do
    scenario "a file whose name has spaces" do
      given_ "a file called 'my notes.txt' in 'a folder'", context do
        dir = Window.start_with(%{"a folder/my notes.txt" => "spaced out\n"})
        {:ok, Map.put(context, :dir, dir)}
      end

      then_ "it opens when the spaces are escaped", context do
        Window.keys(":e a\\ folder/my\\ notes.txt<CR>")
        Window.await_all_rows(1, ["spaced out"])
        assert Window.status(1) =~ "a folder/my notes.txt"
        {:ok, context}
      end

      and_ "it is written back to the same name", context do
        Window.keys("x:w<CR>")
        Window.await_message("written")
        assert Project.read(context.dir, "a folder/my notes.txt") == "paced out\n"
        {:ok, context}
      end

      and_ "the tree lists it and opens it", context do
        Window.keys(":Reveal<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(tree, "my notes.txt")
        Window.await_text(tree, "- a folder/")
        {:ok, context}
      end
    end

    scenario "a file thirty directories down" do
      given_ "a deeply nested file", context do
        path = Enum.map_join(1..30, "/", &"d#{&1}") <> "/deep.txt"
        dir = Window.start_with(%{path => "at the bottom\n"})
        {:ok, Map.merge(context, %{dir: dir, path: path})}
      end

      then_ "it opens by its path", context do
        Window.keys(":e #{context.path}<CR>")
        Window.await_all_rows(1, ["at the bottom"])
        {:ok, context}
      end

      and_ ":Reveal opens every directory down to it", context do
        Window.keys(":Reveal<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await(fn -> Window.pane(tree).lines >= 32 end)
        {:ok, lines} = VimScenic.Semantic.get_text({:list, tree}, range: {1, 40})
        assert Enum.any?(lines, &(&1 =~ "deep.txt"))
        assert Enum.count(lines, &(&1 =~ ~r/^\s*- d\d+\/$/)) == 30
        {:ok, context}
      end

      and_ "the file picker finds it by name", context do
        Window.keys(":Files<CR>")
        Window.await(fn -> Window.picker() != nil end)
        Window.keys("deep")
        Window.await(fn -> (picker = Window.picker()) && picker.items == [context.path] end)
        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "a directory of three thousand files" do
      given_ "the directory", context do
        files =
          for n <- 1..3_000,
              into: %{},
              do: {"crowd/f#{String.pad_leading("#{n}", 4, "0")}.txt", "#{n}\n"}

        dir = Window.start_with(files)
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ "it is opened in the tree", context do
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(tree, "crowd/")
        Window.keys("jl")
        {:ok, Map.put(context, :tree, tree)}
      end

      then_ "the tree lists its files in order and stays responsive", context do
        Window.await_text(context.tree, "f0001.txt", 10_000)
        assert Window.pane(context.tree).lines > 100
        Window.keys("G")
        Window.await(fn -> Window.cursor(context.tree) != nil end)
        Window.keys("gg")
        assert Window.cursor(context.tree).row == 0
        {:ok, context}
      end

      and_ "a file in it can be found by search and opened", context do
        Window.keys("/f0042<CR><CR>")
        [editor] = Window.pane_ids() -- [context.tree]
        Window.await_all_rows(editor, ["42"], 10_000)
        {:ok, context}
      end
    end
  end
end
