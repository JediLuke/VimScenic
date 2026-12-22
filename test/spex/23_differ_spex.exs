defmodule VimScenic.DifferSpex do
  @moduledoc """
  The differ: what changed against a base commit, file by file, side by side.

  `:Changes` lists the changed files in the dock. Opening one shows the base
  version on the left and the working copy on the right, with rows lined up
  by blank fillers, changed rows tinted, and the two panes scrolling as
  one. These scenarios build real Git repositories, and read the rows, the
  line numbers they carry, and how each is tinted from what the panes drew.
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

  # A repository on a feature branch that changed, added, removed and
  # renamed files since it left main.
  defp branch_with_changes do
    dir =
      Project.create(%{
        "lib/keep.ex" => "one\ntwo\nthree\nfour\nfive\nsix\n",
        "lib/gone.ex" => "bye\n",
        "lib/old_name.ex" => "the same content\nin both\n",
        "untouched.txt" => "same\n"
      })

    Project.git_init(dir)
    Project.git(dir, ["checkout", "-q", "-b", "feature"])
    Project.write(dir, "lib/keep.ex", "one\nTWO\nthree\nadded\nfour\nsix\n")
    Project.git(dir, ["rm", "-q", "lib/gone.ex"])
    Project.git(dir, ["mv", "lib/old_name.ex", "lib/new_name.ex"])
    Project.write(dir, "lib/new.ex", "brand new\n")
    Project.git(dir, ["add", "-A"])
    Project.git(dir, ["commit", "-q", "-m", "work"])
    dir
  end

  defp open_diff(dir, args \\ "") do
    Window.start(dir)
    Window.keys(":Changes#{args}<CR>")
    list = Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)
    Window.await(fn -> (hd(Window.rows(list)) || "") =~ "changed" end)
    list
  end

  # Open a file from the list and return {base pane, working pane}.
  defp open_file(list, name) do
    index = Enum.find_index(Window.rows(list), &(&1 =~ name))
    Window.keys("#{index + 1}G<CR>")
    Window.await(fn -> length(Window.pane_ids()) == 3 end)
    [base, work] = Window.pane_ids() -- [list]
    Window.await(fn -> Window.status(work) =~ name end)
    {base, work}
  end

  defp kinds(pane), do: Enum.map(Window.row_info(pane), & &1.kind)

  spex "The list of changes", description: ":Changes and what the dock shows" do
    scenario "the dock lists each changed file with what happened to it" do
      given_ "a branch that changed, added, removed and renamed files", context do
        {:ok, Map.put(context, :dir, branch_with_changes())}
      end

      when_ ":Changes is run", context do
        {:ok, Map.put(context, :list, open_diff(context.dir))}
      end

      then_ "the heading names the base and counts the files", context do
        assert hd(Window.rows(context.list)) =~ ~r/^main \([0-9a-f]{7}\)\s+4 changed/
        {:ok, context}
      end

      and_ "each file has its status letter, under its directory", context do
        rows = Window.rows(context.list)
        assert "- lib/" in rows
        assert "  D gone.ex" in rows
        assert "  M keep.ex" in rows
        assert "  A new.ex" in rows
        assert Enum.any?(rows, &(&1 =~ ~r/^  R new_name\.ex/))
        refute Enum.any?(rows, &(&1 =~ "untouched"))
        {:ok, context}
      end

      and_ "the list is in the dock on the left, focused, and says what it compares with",
           context do
        assert Window.focused_pane() == context.list
        assert Window.bounds(context.list).left == 0
        Window.await_message("Comparing with main")
        {:ok, context}
      end
    end

    scenario "uncommitted work is part of the comparison" do
      given_ "a branch with a commit, and further edits not committed", context do
        dir = branch_with_changes()
        Project.write(dir, "untouched.txt", "touched now\n")
        Project.write(dir, "scratch.txt", "not even added\n")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":Changes is run", context do
        {:ok, Map.put(context, :list, open_diff(context.dir))}
      end

      then_ "the edited file and the new untracked file are listed too", context do
        rows = Window.rows(context.list)
        # files at the top of the project are not under a directory row
        assert "M untouched.txt" in rows
        assert "A scratch.txt" in rows
        assert hd(rows) =~ "6 changed"
        {:ok, context}
      end
    end

    scenario ":Changes REF compares with any commit" do
      given_ "a repository with two commits on main", context do
        dir = Project.create(%{"a.txt" => "v1\n"})
        Project.git_init(dir)
        Project.write(dir, "a.txt", "v2\n")
        Project.git(dir, ["commit", "-q", "-am", "second"])
        Project.write(dir, "a.txt", "v3\n")
        {:ok, Map.put(context, :dir, dir)}
      end

      when_ ":Changes HEAD~1 is run and the file opened", context do
        list = open_diff(context.dir, " HEAD~1")
        {base, work} = open_file(list, "a.txt")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "the base side is the first commit and the other the working copy", context do
        Window.await_all_rows(context.base, ["v1"])
        Window.await_all_rows(context.work, ["v3"])
        {:ok, context}
      end
    end

    scenario "outside a repository, or with a ref that does not exist, :Changes says why" do
      given_ "a directory that is not a repository", context do
        Window.start_with(%{"a.txt" => "a\n"})
        {:ok, context}
      end

      then_ ":Changes is refused with a reason", context do
        Window.keys(":Changes<CR>")
        Window.await(fn -> Window.error?() end)
        assert Window.pane_ids() == [1]
        {:ok, context}
      end

      and_ "in a repository, an unknown ref is refused too", context do
        dir = Project.create(%{"a.txt" => "a\n"})
        Project.git_init(dir)
        Window.start(dir)
        Window.keys(":Changes no-such-ref<CR>")
        Window.await(fn -> Window.error?() end)
        assert Window.pane_ids() == [1]
        {:ok, context}
      end
    end

    scenario "nothing changed" do
      given_ "a repository with a clean working tree on main", context do
        dir = Project.create(%{"a.txt" => "a\n"})
        Project.git_init(dir)
        Window.start(dir)
        {:ok, context}
      end

      when_ ":Changes is run", context do
        Window.keys(":Changes<CR>")
        {:ok, context}
      end

      then_ "the editor says there is nothing to compare, without breaking", context do
        Window.await(fn ->
          Window.messages() != [] or Enum.any?(Window.pane_ids(), &(Window.text(&1) =~ "0 changed"))
        end)

        Window.keys("<Esc>")
        assert Window.pane_ids() != []
        {:ok, context}
      end
    end
  end

  spex "Side by side", description: "Alignment, tints, scrolling and editing" do
    scenario "a modified file is shown lined up, with fillers and tints" do
      given_ "the changes list", context do
        dir = branch_with_changes()
        {:ok, Map.merge(context, %{dir: dir, list: open_diff(dir)})}
      end

      when_ "the modified file is opened", context do
        {base, work} = open_file(context.list, "keep.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "the base is on the left, read-only, named for its commit", context do
        assert Window.bounds(context.base).left < Window.bounds(context.work).left
        assert Window.status(context.base) =~ "lib/keep.ex @ main"
        assert Window.pane(context.base).read_only
        refute Window.pane(context.work).read_only
        {:ok, context}
      end

      and_ "rows face each other: a filler where one side has no line", context do
        # base:    one two three -     four five six
        # working: one TWO three added four -    six
        Window.await_all_rows(context.work, ["one", "TWO", "three", "added", "four", "", "six"])
        Window.await_all_rows(context.base, ["one", "two", "three", "", "four", "five", "six"])
        {:ok, context}
      end

      and_ "each row carries its own line number, and fillers carry none", context do
        assert Window.lines_shown(context.work) == [1, 2, 3, 4, 5, nil, 6]
        assert Window.lines_shown(context.base) == [1, 2, 3, nil, 4, 5, 6]
        {:ok, context}
      end

      and_ "changed, added and removed rows are tinted; unchanged ones are not", context do
        assert kinds(context.work) == [nil, :changed, nil, :added, nil, :filler, nil]
        assert kinds(context.base) == [nil, :changed, nil, :filler, nil, :removed, nil]
        {:ok, context}
      end

      and_ "the working pane has the keyboard, on the first change, and says how many there are",
           context do
        assert Window.focused_pane() == context.work
        assert Window.status(context.work) =~ "2:1"
        assert Window.status(context.work) =~ "3 changes"
        {:ok, context}
      end
    end

    scenario "]c and [c move between the changes" do
      given_ "a modified file open in the differ", context do
        dir = branch_with_changes()
        {base, work} = open_file(open_diff(dir), "keep.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "]c goes to each change in turn", context do
        Window.keys("]c")
        Window.await_status(context.work, "4:1")
        # the line removed after "four" is a change at the line that follows it
        Window.keys("]c")
        Window.await_status(context.work, "6:1")
        {:ok, context}
      end

      and_ "past the last one it says there are no more", context do
        Window.keys("]c")
        Window.await_message("No more changes")
        {:ok, context}
      end

      and_ "[c goes back", context do
        Window.keys("[c")
        Window.await_status(context.work, "4:1")
        Window.keys("[c")
        Window.await_status(context.work, "2:1")
        {:ok, context}
      end
    end

    scenario "the comparison follows edits to the working copy" do
      given_ "a modified file open in the differ", context do
        dir = branch_with_changes()
        {base, work} = open_file(open_diff(dir), "keep.ex")
        Window.await_all_rows(work, ["one", "TWO", "three", "added", "four", "", "six"])
        {:ok, Map.merge(context, %{dir: dir, base: base, work: work})}
      end

      when_ "the added line is deleted in the working pane", context do
        Window.keys("4Gdd")
        {:ok, context}
      end

      then_ "both sides realign: the filler that faced it is gone", context do
        Window.await_all_rows(context.work, ["one", "TWO", "three", "four", "", "six"])
        Window.await_all_rows(context.base, ["one", "two", "three", "four", "five", "six"])
        {:ok, context}
      end

      and_ "putting the base's text back removes the tint from that row", context do
        Window.keys("2Gcctwo<Esc>")
        Window.await(fn -> Enum.at(kinds(context.work), 1) == nil end)
        assert Enum.at(kinds(context.base), 1) == nil
        {:ok, context}
      end

      and_ "the edits were to the buffer: the file on disk waits for :w", context do
        assert Project.read(context.dir, "lib/keep.ex") == "one\nTWO\nthree\nadded\nfour\nsix\n"
        Window.keys(":w<CR>")

        Window.await(fn ->
          Project.read(context.dir, "lib/keep.ex") == "one\ntwo\nthree\nfour\nsix\n"
        end)

        {:ok, context}
      end
    end

    scenario "the base side cannot be edited" do
      given_ "a modified file open in the differ, with the keyboard in the base pane", context do
        dir = branch_with_changes()
        {base, work} = open_file(open_diff(dir), "keep.ex")
        Window.click_pane(base, 1)
        Window.await(fn -> Window.focused_pane() == base end)
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      when_ "editing keys are pressed there", context do
        Window.keys("dd")
        {:ok, context}
      end

      then_ "it is refused and both sides are as they were", context do
        Window.await_message("read-only")
        assert Enum.at(Window.rows(context.base), 1) == "two"
        assert Enum.at(Window.rows(context.work), 1) == "TWO"
        {:ok, context}
      end
    end

    scenario "the two panes scroll as one" do
      given_ "a long file with a change near its end, open in the differ", context do
        base_text = Enum.map_join(1..300, "\n", &"line #{&1}") <> "\n"
        dir = Project.create(%{"long.txt" => base_text})
        Project.git_init(dir)

        Project.write(
          dir,
          "long.txt",
          String.replace(base_text, "line 250\n", "line 250 changed\nand one more\n")
        )

        {base, work} = open_file(open_diff(dir), "long.txt")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "opening it shows the change on both sides, on the same row", context do
        Window.await_text(context.work, "line 250 changed")
        Window.await_text(context.base, "line 250")
        row = Enum.find_index(Window.rows(context.work), &(&1 == "line 250 changed"))
        assert Enum.at(Window.rows(context.base), row) == "line 250"
        {:ok, context}
      end

      and_ "scrolling the working pane scrolls the base with it", context do
        Window.keys("gg")
        Window.await(fn -> hd(Window.rows(context.work)) == "line 1" end)
        Window.await(fn -> hd(Window.rows(context.base)) == "line 1" end)
        Window.keys("<C-f>")
        Window.await(fn -> hd(Window.rows(context.work)) != "line 1" end)
        Window.await(fn -> hd(Window.rows(context.base)) == hd(Window.rows(context.work)) end)
        {:ok, context}
      end

      and_ "the wheel over the base pane scrolls the working pane too", context do
        before = hd(Window.rows(context.work))
        Window.wheel(context.base, :down, 2)
        Window.await(fn -> hd(Window.rows(context.work)) != before end)
        assert hd(Window.rows(context.base)) == hd(Window.rows(context.work))
        {:ok, context}
      end
    end
  end

  spex "Added, deleted and renamed files",
    description: "One side or the other is empty or elsewhere" do
    scenario "an added file has nothing on the base side" do
      given_ "the changes list", context do
        dir = branch_with_changes()
        {:ok, Map.put(context, :list, open_diff(dir))}
      end

      when_ "the added file is opened", context do
        {base, work} = open_file(context.list, "new.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "the working side shows it, tinted as added, and the base faces it with fillers",
            context do
        Window.await_all_rows(context.work, ["brand new"])
        assert kinds(context.work) == [:added]
        assert Enum.all?(Window.rows(context.base), &(&1 == ""))
        assert :filler in kinds(context.base)
        refute :changed in kinds(context.base)
        {:ok, context}
      end
    end

    scenario "a deleted file has nothing on the working side" do
      given_ "the changes list", context do
        dir = branch_with_changes()
        {:ok, Map.put(context, :list, open_diff(dir))}
      end

      when_ "the deleted file is opened", context do
        {base, work} = open_file(context.list, "gone.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "the base shows what it held, tinted as removed", context do
        Window.await_all_rows(context.base, ["bye"])
        assert kinds(context.base) == [:removed]
        {:ok, context}
      end

      and_ "the working side says the file is deleted and cannot be typed into", context do
        assert Window.status(context.work) =~ "(deleted)"
        assert Window.pane(context.work).read_only
        {:ok, context}
      end
    end

    scenario "a renamed file is compared with the file it was" do
      given_ "the changes list", context do
        dir = branch_with_changes()
        {:ok, Map.put(context, :list, open_diff(dir))}
      end

      when_ "the renamed file is opened", context do
        {base, work} = open_file(context.list, "new_name.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      then_ "the base side is the old file's content under its old name", context do
        Window.await_all_rows(context.base, ["the same content", "in both"])
        assert Window.status(context.base) =~ "old_name.ex"
        {:ok, context}
      end

      and_ "the content is the same, so nothing is tinted", context do
        Window.await_all_rows(context.work, ["the same content", "in both"])
        assert kinds(context.work) == [nil, nil]
        assert kinds(context.base) == [nil, nil]
        {:ok, context}
      end
    end
  end

  spex "From file to file", description: "]f [f and leaving" do
    scenario "]F and [F step through the changed files in the same two panes" do
      given_ "the first changed file open in the differ", context do
        dir = branch_with_changes()
        list = open_diff(dir)
        {base, work} = open_file(list, "gone.ex")
        {:ok, Map.merge(context, %{list: list, base: base, work: work})}
      end

      then_ "]f opens each next file, and the list's cursor follows", context do
        for name <- ["keep.ex", "new.ex", "new_name.ex"] do
          Window.keys("]F")
          Window.await(fn -> Window.status(context.work) =~ name end)
          assert length(Window.pane_ids()) == 3
          row = Enum.at(Window.rows(context.list), Window.cursor(context.list).row)
          assert row =~ name
        end

        {:ok, context}
      end

      and_ "[f goes back", context do
        Window.keys("[F")
        Window.await(fn -> Window.status(context.work) =~ "new.ex" end)
        {:ok, context}
      end
    end

    scenario ":diffoff closes the differ and leaves the file being worked on" do
      given_ "a modified file open in the differ", context do
        dir = branch_with_changes()
        {base, work} = open_file(open_diff(dir), "keep.ex")
        {:ok, Map.merge(context, %{base: base, work: work})}
      end

      when_ ":diffoff is run", context do
        Window.keys(":diffoff<CR>")
        {:ok, context}
      end

      then_ "one pane is left, showing the working file, with no tints or fillers", context do
        Window.await(fn -> length(Window.pane_ids()) == 1 end)
        [pane] = Window.pane_ids()
        Window.await_all_rows(pane, ["one", "TWO", "three", "added", "four", "six"])
        assert Enum.all?(kinds(pane), &is_nil/1)
        assert Window.status(pane) =~ "lib/keep.ex"
        refute Window.status(pane) =~ "changes"
        {:ok, context}
      end

      and_ "the file is still editable", context do
        Window.keys("x")
        Window.await_status(hd(Window.pane_ids()), "[+]")
        {:ok, context}
      end
    end
  end
end
