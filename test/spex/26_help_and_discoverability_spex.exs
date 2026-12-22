defmodule VimScenic.HelpAndDiscoverabilitySpex do
  @moduledoc """
  Otherwise how would anyone know it exists.

  Everything the editor can do has to be findable from inside it. `:help`
  lists every command with its ex names and its keys; the command bar
  offers every command; and each key the documentation promises is tried
  here and must do what it says. The table of keys is written out below,
  not read from the editor's keymap: deriving it from the thing under test
  would assert nothing.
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

  # The bindings a user is told about, with the command each should run.
  @documented_keys [
    {"<C-w>s", "pane.split_horizontal"},
    {"<C-w>v", "pane.split_vertical"},
    {"<C-w>h", "pane.focus_left"},
    {"<C-w>j", "pane.focus_down"},
    {"<C-w>k", "pane.focus_up"},
    {"<C-w>l", "pane.focus_right"},
    {"<C-w>w", "pane.focus_next"},
    {"<C-w>p", "pane.focus_last"},
    {"<C-w>c", "pane.close"},
    {"<C-w>q", "pane.quit"},
    {"<C-w>o", "pane.only"},
    {"<M-x>", "command.palette"},
    {"<M-:>", "eval.prompt"},
    {"]q", "search.next_result"},
    {"[q", "search.previous_result"},
    {"]c", "diff.next_hunk"},
    {"[c", "diff.previous_hunk"},
    {"]F", "diff.next_file"},
    {"[F", "diff.previous_file"},
    {"<C-l>", "search.clear_highlight"},
    {"<C-g>", "buffer.info"}
  ]

  # The Ex names a user is told about, as they are typed: Vim's cut short
  # the way people cut them, the editor's own with their capital.
  @documented_ex ~w(w q wq x qa wqa e enew sp vs new vnew close only ls b bn bp bd sav s noh
                    set reg grep cn cp copen diffoff eval source help cd pwd
                    Tree Reveal Replace Apply Changes Files Pick LiveGrep Palette
                    EvalBuffer Config Commands Menubar)

  defp help_pane, do: Enum.find(Window.pane_ids(), &(Window.pane(&1).label == "[Help]"))

  defp help_text do
    Window.keys(":help<CR>")
    pane = Window.await(fn -> help_pane() end)
    {:ok, lines} = VimScenic.Semantic.get_text({:editor, pane}, range: {1, Window.pane(pane).lines})
    {pane, lines}
  end

  spex ":help", description: "The list of everything" do
    scenario ":help opens a read-only list beside the buffer" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => "content\n"}, open: "a.txt")
        {:ok, context}
      end

      when_ ":help is run", context do
        {pane, lines} = help_text()
        {:ok, Map.merge(context, %{pane: pane, lines: lines})}
      end

      then_ "a [Help] pane is open, focused and read-only", context do
        assert Window.focused_pane() == context.pane
        assert Window.pane(context.pane).read_only
        assert length(Window.pane_ids()) == 2
        {:ok, context}
      end

      and_ "the file is still shown beside it", context do
        [other] = Window.pane_ids() -- [context.pane]
        assert Window.rows(other) == ["content"]
        {:ok, context}
      end

      and_ "it can be searched and scrolled like any buffer", context do
        Window.keys("/pane\\.split_vertical<CR>")

        row =
          Window.await(fn ->
            (c = Window.cursor(context.pane)) && Enum.at(Window.rows(context.pane), c.row)
          end)

        assert row =~ "pane.split_vertical"
        {:ok, context}
      end

      and_ "it cannot be edited, and :q closes it", context do
        Window.keys("dd")
        Window.await_message("read-only")
        Window.keys(":q<CR>")
        Window.await(fn -> help_pane() == nil end)
        assert length(Window.pane_ids()) == 1
        {:ok, context}
      end
    end

    scenario "every command is listed, with what it does" do
      given_ "the help text and the editor's commands", context do
        Window.start_with(%{})
        {_, lines} = help_text()
        {:ok, Map.merge(context, %{lines: lines, commands: VimScenic.API.commands()})}
      end

      then_ "each command's name is on a line of its own", context do
        missing =
          for c <- context.commands,
              not Enum.any?(context.lines, &String.starts_with?(&1, c.name)),
              do: c.name

        assert missing == [], "not in :help: #{inspect(missing)}"
        {:ok, context}
      end

      and_ "each line says what the command does", context do
        for c <- context.commands do
          line = Enum.find(context.lines, &String.starts_with?(&1, c.name))
          assert line =~ c.doc, "#{c.name}'s line does not carry its description"
          assert String.length(c.doc) > 8, "#{c.name} has no real description"
        end

        {:ok, context}
      end

      and_ "each line shows the command's ex names and keys", context do
        # one of Vim's is written as its manual writes it, the part that
        # may be left off in brackets: :w[rite]
        for c <- context.commands, ex <- c.ex do
          line = Enum.find(context.lines, &String.starts_with?(&1, c.name))

          assert String.replace(line, ~r/[\[\]]/, "") =~ ":" <> ex,
                 "#{c.name}'s line does not show :#{ex}"
        end

        for c <- context.commands, key <- c.keys do
          line = Enum.find(context.lines, &String.starts_with?(&1, c.name))
          assert line =~ key, "#{c.name}'s line does not show #{key}"
        end

        {:ok, context}
      end

      and_ "there are no two commands with one name, or one ex name", context do
        names = Enum.map(context.commands, & &1.name)
        assert names == Enum.uniq(names)
        ex = Enum.flat_map(context.commands, & &1.ex)
        assert ex -- Enum.uniq(ex) == []
        {:ok, context}
      end
    end

    scenario "a command defined by the user appears in :help too" do
      given_ "a command defined while the editor runs", context do
        Window.start_with(%{})

        Window.keys(
          ~s|:eval define_command("my.thing", "Does my thing for me", fn _ -> :ok end, ex: ["MyThing"])<CR>|
        )

        Window.await(fn -> Enum.any?(VimScenic.API.commands(), &(&1.name == "my.thing")) end)
        {:ok, context}
      end

      when_ ":help is opened", context do
        {_, lines} = help_text()
        {:ok, Map.put(context, :lines, lines)}
      end

      then_ "it is listed with its description and ex name", context do
        line = Enum.find(context.lines, &String.starts_with?(&1, "my.thing"))
        assert line =~ "Does my thing for me"
        assert line =~ ":MyThing"
        {:ok, context}
      end
    end
  end

  spex "What the documentation promises", description: "Every key and ex name it mentions exists" do
    scenario "every documented key is bound to the command it is said to run" do
      given_ "the editor's commands", context do
        Window.start_with(%{})
        {:ok, Map.put(context, :commands, VimScenic.API.commands())}
      end

      then_ "each key is among its command's keys", context do
        wrong =
          for {key, name} <- @documented_keys,
              command = Enum.find(context.commands, &(&1.name == name)),
              command == nil or key not in command.keys,
              do: {key, name}

        assert wrong == [], "documented but not bound: #{inspect(wrong)}"
        {:ok, context}
      end
    end

    scenario "every documented ex name runs a command" do
      given_ "the editor's commands", context do
        Window.start_with(%{})
        {:ok, context}
      end

      then_ "each name, as typed, is a command the editor has", context do
        missing = for typed <- @documented_ex, VimScenic.API.ex_command(typed) == nil, do: typed
        assert missing == [], "documented but unknown: #{inspect(missing)}"
        {:ok, context}
      end
    end

    scenario "the command bar offers every command" do
      given_ "the command bar open", context do
        Window.start_with(%{})
        Window.keys("<M-x>")
        picker = Window.await(fn -> Window.picker() end)
        {:ok, Map.put(context, :picker, picker)}
      end

      then_ "typing any command's full name puts it first", context do
        for name <-
              ~w(buffer.save pane.only tree.toggle project.grep diff.open eval.run help.open settings.set) do
          Window.keys("<C-u>" <> name)

          Window.await(fn -> List.first(Window.picker().items) == name end, 3_000, fn ->
            "#{name}: #{inspect(Window.picker())}"
          end)
        end

        Window.keys("<Esc>")
        {:ok, context}
      end
    end

    scenario "the pane keys do what their names say" do
      given_ "a file", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      then_ "Ctrl-w v and Ctrl-w s split, Ctrl-w c closes, Ctrl-w o leaves one", context do
        Window.keys("<C-w>v")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        Window.keys("<C-w>s")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)
        Window.keys("<C-w>c")
        Window.await(fn -> length(Window.pane_ids()) == 2 end)
        Window.keys("<C-w>o")
        Window.await(fn -> length(Window.pane_ids()) == 1 end)
        {:ok, context}
      end
    end

    scenario "no default key is bound to a command that does not exist" do
      given_ "the editor's commands and their keys", context do
        Window.start_with(%{})
        {:ok, Map.put(context, :commands, VimScenic.API.commands())}
      end

      then_ "every key listed belongs to exactly one command", context do
        keys = Enum.flat_map(context.commands, fn c -> Enum.map(c.keys, &{&1, c.name}) end)

        doubled =
          keys
          |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
          |> Enum.filter(fn {_, names} -> length(names) > 1 end)

        assert doubled == [], "one key, several commands: #{inspect(doubled)}"
        {:ok, context}
      end
    end
  end
end
