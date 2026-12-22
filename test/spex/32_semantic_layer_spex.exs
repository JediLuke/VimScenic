defmodule VimScenic.SemanticLayerSpex do
  @moduledoc """
  The window, described by meaning.

  `VimScenic.Semantic` is the editor without the picture: each pane as a
  node with a role, a name, a state and the actions it takes. Tools, tests
  and an accessibility bridge read it instead of pixels. Its one duty is to
  agree with the screen, so every scenario here asks the semantic layer a
  question and checks the answer against what was drawn, or performs an
  action through it and checks what the window then shows.
  """
  use SexySpex

  alias VimScenic.Semantic
  alias VimScenic.TestHelpers.{Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @text Enum.map_join(1..200, "\n", &"line #{&1}") <> "\n"

  spex "Nodes", description: "What is on screen, as a list" do
    scenario "each pane is a node whose facts match what the pane draws" do
      given_ "a file, a split on another file, and the tree", context do
        Window.start_with(%{"a.txt" => @text, "b.txt" => "bee\n"}, open: "a.txt")
        Window.keys("42G3l:vs b.txt<CR>:Tree<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 3 end)

        # each pane redraws in its own time: wait until the tree, which took
        # the focus when it opened, is the one pane drawn as focused
        Window.await(fn ->
          focused = Enum.filter(Window.pane_ids(), &(Window.pane(&1) || %{})[:focused])
          match?([_], focused) and Window.pane(hd(focused)).type == :list
        end)

        {:ok, Map.put(context, :nodes, Semantic.nodes())}
      end

      then_ "there is a node for each pane drawn, and no other pane node", context do
        ids = for %{id: {kind, pane}} <- context.nodes, kind in [:editor, :list], do: pane
        assert Enum.sort(ids) == Window.pane_ids()
        {:ok, context}
      end

      and_ "files are text editors and the tree is a list", context do
        roles = for %{id: {_, pane}, role: role} <- context.nodes, into: %{}, do: {pane, role}

        for pane <- Window.pane_ids() do
          expected = if Window.pane(pane).type == :list, do: :list, else: :text_editor
          assert roles[pane] == expected
        end

        {:ok, context}
      end

      and_ "each node's name, cursor, length and modified flag are the ones drawn", context do
        for %{id: {_, pane}} = node <- context.nodes do
          drawn = Window.pane(pane)
          assert node.label == drawn.label
          assert node.cursor == drawn.cursor
          assert node.lines == drawn.lines
          assert node.modified == drawn.modified
          assert node.editable == not drawn.read_only
        end

        {:ok, context}
      end

      and_ "exactly one node is focused, and it is the pane drawn as focused", context do
        assert [%{id: {_, pane}}] = Enum.filter(context.nodes, & &1.focused)
        assert pane == Window.focused_pane()
        assert Semantic.focused().id == Enum.find(context.nodes, & &1.focused).id
        {:ok, context}
      end

      and_ "each node's bounds are where the pane was drawn", context do
        for %{id: {_, pane}, bounds: %{pixels: pixels}} <- context.nodes do
          assert pixels == Window.bounds(pane)
        end

        {:ok, context}
      end

      and_ "the lines a node says are visible are the lines the pane drew", context do
        for %{id: {_, pane}, visible: {first, last}} <- context.nodes do
          shown = Enum.reject(Window.lines_shown(pane), &is_nil/1)
          assert first == hd(shown)
          assert last == List.last(shown)
        end

        {:ok, context}
      end
    end

    scenario "the command line, a message and the command bar are nodes while they are open" do
      given_ "a buffer", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      then_ "with nothing open there are the pane and the menu bar", context do
        # the next key dismisses the message that announced the file
        Window.keys("<Esc>")
        Window.await(fn -> Window.messages() == [] end)
        assert Enum.map(Semantic.nodes(), & &1.id) == [{:editor, 1}, :menu_bar]
        {:ok, context}
      end

      and_ "the command line is a text input holding what was typed, and it has the focus",
           context do
        Window.keys(":ech")
        Window.await(fn -> Window.cmdline() == ":ech" end)
        node = Semantic.node(:command_line)
        assert node.role == :text_input
        assert node.label == ":"
        assert node.value == "ech"
        assert node.focused
        refute Semantic.node({:editor, 1}).focused
        Window.keys("<Esc>")
        Window.await(fn -> Semantic.node(:command_line) == nil end)
        {:ok, context}
      end

      and_ "a message is a status node, and an error is an alert", context do
        Window.keys(":pwd<CR>")
        Window.await(fn -> Semantic.node(:message) != nil end)
        assert Semantic.node(:message).role == :status
        assert Semantic.node(:message).value == Enum.join(Window.messages(), "\n")
        Window.keys(":nosuchcommand<CR>")
        Window.await(fn -> (node = Semantic.node(:message)) && node.role == :alert end)
        {:ok, context}
      end

      and_ "the command bar is a node with its query and candidates", context do
        Window.keys("<M-x>psv")
        Window.await(fn -> (picker = Window.picker()) && picker.value == "psv" end)
        node = Semantic.node(:command_bar)
        assert node != nil
        assert node.value == "psv"
        assert node.focused
        refute Semantic.node({:editor, 1}).focused
        Window.keys("<Esc>")
        Window.await(fn -> Semantic.node(:command_bar) == nil end)
        {:ok, context}
      end
    end

    scenario "a node's id lasts as long as its pane and no longer" do
      given_ "two panes", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        Window.keys(":vs<CR>")
        [_, second] = Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)
        {:ok, Map.put(context, :second, second)}
      end

      when_ "the second is closed", context do
        Window.keys(":q<CR>")
        Window.await(fn -> length(Window.pane_ids()) == 1 end)
        {:ok, context}
      end

      then_ "its node is gone, and asking about it is an error, not a crash", context do
        id = {:editor, context.second}
        assert Semantic.node(id) == nil
        assert Semantic.get_text(id) == {:error, :no_such_node}
        assert Semantic.get_cursor(id) == {:error, :no_such_node}
        assert Semantic.perform(id, :focus) == {:error, :no_such_node}
        {:ok, context}
      end

      and_ "the first pane's node is unchanged", context do
        assert Semantic.node({:editor, 1}).label == "a.txt"
        {:ok, context}
      end
    end
  end

  spex "Reading text", description: "By range, without disturbing anything" do
    scenario "the text of a range is exactly those lines" do
      given_ "a file of 200 lines with the cursor at the top", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      then_ "lines 100 to 104 are returned, ends included", context do
        assert Semantic.get_text({:editor, 1}, range: {100, 104}) ==
                 {:ok, ["line 100", "line 101", "line 102", "line 103", "line 104"]}

        {:ok, context}
      end

      and_ "a range running past the end stops at the end", context do
        assert Semantic.get_text({:editor, 1}, range: {199, 500}) == {:ok, ["line 199", "line 200"]}
        {:ok, context}
      end

      and_ "a range wholly past the end is empty", context do
        assert Semantic.get_text({:editor, 1}, range: {300, 310}) == {:ok, []}
        {:ok, context}
      end

      and_ "with no range, the lines are the ones on screen", context do
        {:ok, lines} = Semantic.get_text({:editor, 1})
        assert lines == Window.rows(1)
        {:ok, context}
      end

      and_ "none of this moved the cursor or scrolled the view", context do
        assert Window.status(1) =~ "1:1"
        assert hd(Window.rows(1)) == "line 1"
        {:ok, context}
      end
    end

    scenario "the text read is the buffer's, unsaved changes included" do
      given_ "a file changed and not saved", context do
        Window.start_with(%{"a.txt" => "on disk\n"}, open: "a.txt")
        Window.keys("ccin the buffer<Esc>")
        {:ok, context}
      end

      then_ "the semantic layer reads what the pane shows", context do
        assert Semantic.get_text({:editor, 1}, range: {1, 1}) == {:ok, ["in the buffer"]}
        assert Semantic.node({:editor, 1}).modified
        {:ok, context}
      end
    end

    scenario "the cursor and the selection are reported as the pane draws them" do
      given_ "a selection across two lines", context do
        Window.start_marked("on|e two\nthree four")
        Window.keys("vjl")
        Window.await(fn -> length(Window.selection(1)) == 2 end)
        {:ok, context}
      end

      then_ "the cursor is the line and column in the status line", context do
        {:ok, {line, col}} = Semantic.get_cursor({:editor, 1})
        assert Window.status(1) =~ "#{line}:#{col}"
        assert {line, col} == {2, 4}
        {:ok, context}
      end

      and_ "the selection gives its kind and both ends, counted from one", context do
        assert Semantic.get_selection({:editor, 1}) ==
                 {:ok, %{type: :char, from: {1, 3}, to: {2, 4}}}

        {:ok, context}
      end

      and_ "with nothing selected it is nil", context do
        Window.keys("<Esc>")
        Window.await(fn -> Window.selection(1) == [] end)
        assert Semantic.get_selection({:editor, 1}) == {:ok, nil}
        {:ok, context}
      end
    end
  end

  spex "Acting", description: "Actions go where keys go, and obey the same rules" do
    scenario "focus moves the keyboard to a pane" do
      given_ "two panes, the second focused", context do
        Window.start_with(%{"a.txt" => "aaa\n", "b.txt" => "bbb\n"}, open: "a.txt")
        Window.keys(":vs b.txt<CR>")

        [first, second] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        Window.await(fn -> Window.focused_pane() == second end)
        {:ok, Map.merge(context, %{first: first, second: second})}
      end

      when_ "the first is focused through the semantic layer", context do
        assert :ok = Semantic.perform({:editor, context.first}, :focus)
        {:ok, context}
      end

      then_ "the window shows it focused, and keys go to it", context do
        Window.await(fn -> Window.focused_pane() == context.first end)
        Window.keys("x")
        Window.await_all_rows(context.first, ["aa"])
        assert Window.rows(context.second) == ["bbb"]
        {:ok, context}
      end
    end

    scenario "set_cursor puts the cursor on a line and column, scrolling if it must" do
      given_ "a file of 200 lines", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "the cursor is set to line 150, column 3", context do
        assert :ok = Semantic.perform({:editor, 1}, {:set_cursor, {150, 3}})
        {:ok, context}
      end

      then_ "the status line says so and the line is on screen under the caret", context do
        Window.await_status(1, "150:3")
        row = Window.cursor(1).row
        assert Enum.at(Window.rows(1), row) == "line 150"
        assert Window.cursor(1).col == 2
        {:ok, context}
      end

      and_ "a position past the end is clamped to the text", context do
        assert :ok = Semantic.perform({:editor, 1}, {:set_cursor, {9_999, 99}})
        Window.await_status(1, "200:8")
        {:ok, context}
      end
    end

    scenario "scroll_to moves the view and leaves the document alone" do
      given_ "a file of 200 lines", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      when_ "line 80 is scrolled to the top", context do
        assert :ok = Semantic.perform({:editor, 1}, {:scroll_to, 80})
        {:ok, context}
      end

      then_ "the first row drawn is line 80", context do
        Window.await(fn -> hd(Window.rows(1)) == "line 80" end)
        refute Window.pane(1).modified
        {:ok, context}
      end
    end

    scenario "insert types text at the cursor, as one undo step" do
      given_ "the cursor in the middle of a line", context do
        Window.start_marked("one |three")
        {:ok, context}
      end

      when_ "text is inserted through the semantic layer", context do
        assert :ok = Semantic.perform({:editor, 1}, {:insert, "two "})
        {:ok, context}
      end

      then_ "it is in the buffer and on screen, and the editor is in normal mode", context do
        Window.await_all_rows(1, ["one two three"])
        assert Window.mode(1) == "NORMAL"
        assert Window.status(1) =~ "[+]"
        {:ok, context}
      end

      and_ "one u removes all of it", context do
        Window.keys("u")
        Window.await_all_rows(1, ["one three"])
        {:ok, context}
      end
    end

    scenario "an action is refused where a key would be" do
      given_ "a read-only buffer", context do
        Window.start_with(%{"latin.txt" => <<"caf", 0xE9, "\n">>}, open: "latin.txt")
        Window.await_status(1, "[RO]")
        {:ok, context}
      end

      when_ "an insert is asked for", context do
        {:ok, Map.put(context, :result, Semantic.perform({:editor, 1}, {:insert, "x"}))}
      end

      then_ "it is refused with the reason, and nothing changed", context do
        assert {:error, reason} = context.result
        assert reason =~ "read-only"
        assert Window.rows(1) == ["café"]
        assert Semantic.node({:editor, 1}).editable == false
        {:ok, context}
      end
    end

    scenario "activate on a list does what Enter does" do
      given_ "the tree with its cursor on a file", context do
        Window.start_with(%{"a.txt" => "from the tree\n"})
        Window.keys(":Tree<CR>")

        tree =
          Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.pane(&1).type == :list)) end)

        Window.await_text(tree, "a.txt")
        Window.keys("G")
        {:ok, Map.put(context, :tree, tree)}
      end

      when_ "the list node is activated", context do
        Semantic.perform({:list, context.tree}, :activate)
        {:ok, context}
      end

      then_ "the file under its cursor is opened beside it", context do
        [editor] = Window.pane_ids() -- [context.tree]
        Window.await_all_rows(editor, ["from the tree"])
        {:ok, context}
      end

      and_ "a list node offers activate and no insert; an editor the reverse", context do
        assert :activate in Semantic.node({:list, context.tree}).actions
        refute :insert in Semantic.node({:list, context.tree}).actions
        [editor] = Window.pane_ids() -- [context.tree]
        assert :insert in Semantic.node({:editor, editor}).actions
        refute :activate in Semantic.node({:editor, editor}).actions
        {:ok, context}
      end
    end

    scenario "an action the node does not have is an error" do
      given_ "a buffer", context do
        Window.start_with(%{"a.txt" => "a\n"}, open: "a.txt")
        {:ok, context}
      end

      then_ "an unknown action is refused, and the editor is unharmed", context do
        assert {:error, {:unsupported, :explode}} = Semantic.perform({:editor, 1}, :explode)
        assert Window.rows(1) == ["a"]
        {:ok, context}
      end
    end
  end

  spex "The same facts on the graph", description: "Scenic's own semantic table agrees" do
    scenario "what the pane tells Scenic about itself follows every change" do
      given_ "a long file", context do
        Window.start_with(%{"a.txt" => @text}, open: "a.txt")
        {:ok, context}
      end

      then_ "after a jump, the pane's own metadata has the new cursor", context do
        Window.keys("120G")
        Window.await(fn -> Window.pane(1).cursor == {120, 1} end)
        {:ok, context}
      end

      and_ "after a change that is out of sight, it has the new line count", context do
        # the last line is nowhere near the screen
        Window.keys("gg")
        Window.await(fn -> Window.pane(1).cursor == {1, 1} end)
        :ok = Semantic.perform({:editor, 1}, {:set_cursor, {200, 1}})
        Window.keys("oadded<Esc>gg")
        Window.await(fn -> Window.pane(1).lines == 201 end)
        assert Window.pane(1).modified
        {:ok, context}
      end

      and_ "each row drawn says which line it is", context do
        Window.keys("50Gzt")
        Window.await(fn -> 50 in Window.lines_shown(1) end)

        for {info, row} <- Enum.zip(Window.row_info(1), Window.rows(1)) do
          assert row == "line #{info.line}"
        end

        {:ok, context}
      end
    end
  end
end
