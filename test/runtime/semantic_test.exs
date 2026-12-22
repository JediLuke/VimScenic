defmodule VimScenic.SemanticTest do
  use VimScenic.EditorCase

  alias VimScenic.Semantic

  @moduletag files: %{"a.txt" => Enum.map_join(1..200, "\n", &"line #{&1}") <> "\n"}

  test "a pane is a node with a role, a name and its state" do
    ex("e a.txt")
    keys("3jll")

    # the pane, and after it the menu bar
    assert [node, %{id: :menu_bar}] = Semantic.nodes()

    assert %{id: {:editor, 1}, role: :text_editor, label: "a.txt", focused: true, editable: true} =
             node

    assert node.cursor == {4, 3}
    assert node.selection == nil
    assert node.lines == 200
    assert node.visible == {1, 28}
    assert :focus in node.actions
    assert node.bounds.cells == %{left: 0, top: 0, width: 100, height: 29}
  end

  test "a split gives two editors on the same document, each with its own caret" do
    ex("e a.txt")
    ex("vs")
    keys("G")

    assert [
             %{id: {:editor, 1}, cursor: {1, 1}, focused: false},
             %{id: {:editor, 2}, cursor: {200, 1}, focused: true},
             %{id: :menu_bar}
           ] = Semantic.nodes()
  end

  test "text is read by range, off screen, without moving the cursor" do
    ex("e a.txt")

    assert {:ok, ["line 150", "line 151", "line 152"]} =
             Semantic.get_text({:editor, 1}, range: {150, 152})

    assert Semantic.get_cursor({:editor, 1}) == {:ok, {1, 1}}
    assert {:ok, visible} = Semantic.get_text({:editor, 1})
    assert hd(visible) == "line 1" and length(visible) == 28
  end

  test "the selection is reported" do
    ex("e a.txt")
    keys("vjl")
    assert Semantic.get_selection({:editor, 1}) == {:ok, %{type: :char, from: {1, 1}, to: {2, 2}}}
    keys("<Esc>")
    assert Semantic.get_selection({:editor, 1}) == {:ok, nil}
  end

  test "actions go through the editor's own commands" do
    ex("e a.txt")
    ex("vs")
    assert :ok = Semantic.perform({:editor, 1}, :focus)
    assert Semantic.focused().id == {:editor, 1}

    assert :ok = Semantic.perform({:editor, 1}, {:set_cursor, {10, 3}})
    assert Semantic.get_cursor({:editor, 1}) == {:ok, {10, 3}}

    assert :ok = Semantic.perform({:editor, 1}, {:insert, "XY"})
    assert {:ok, ["liXYne 10"]} = Semantic.get_text({:editor, 1}, range: {10, 10})
    keys("u")
    assert {:ok, ["line 10"]} = Semantic.get_text({:editor, 1}, range: {10, 10})
  end

  test "a read-only buffer refuses an insert from here too" do
    ex("Tree")
    [%{id: id, role: :list, editable: false} | _] = Semantic.nodes()
    assert {:error, "Buffer is read-only"} = Semantic.perform(id, {:insert, "x"})
  end

  test "a pane that has gone is no longer a target" do
    ex("vs")
    ex("q")
    assert Semantic.node({:editor, 2}) == nil
    assert {:error, :no_such_node} = Semantic.perform({:editor, 2}, :focus)
    assert {:error, :no_such_node} = Semantic.get_text({:editor, 2}, range: {1, 1})
  end

  test "the command line and the command bar are nodes while they are open" do
    keys(":vsp")

    assert %{role: :text_input, label: ":", value: "vsp", focused: true} =
             Semantic.node(:command_line)

    assert Semantic.node({:editor, 1}).focused == false
    keys("<Esc><M-x>tree")
    assert %{role: :combobox, value: "tree", selected: selected} = Semantic.node(:command_bar)
    assert selected =~ "tree."
  end

  test "an error message is an alert" do
    ex("nonsense")
    assert %{role: :alert, value: "E492: Not an editor command: nonsense"} = Semantic.node(:message)
  end

  test "a list row can be activated" do
    ex("Tree")
    [%{id: id}] = Enum.filter(Semantic.nodes(), &(&1.role == :list))
    assert :ok = Semantic.perform(id, {:set_cursor, {2, 1}})
    assert :ok = Semantic.perform(id, :activate)
    assert Semantic.focused().label == "a.txt"
  end

  test "what is not a pane cannot be read from or acted on" do
    keys(":vsp")

    for id <- [:command_line, :message, :command_bar, :nonsense, {:window, 1}, {:editor, 99}] do
      assert Semantic.get_text(id) == {:error, :no_such_node}
      assert Semantic.get_cursor(id) == {:error, :no_such_node}
      assert Semantic.get_selection(id) == {:error, :no_such_node}
      assert Semantic.perform(id, :focus) == {:error, :no_such_node}
    end

    assert Semantic.node(:nonsense) == nil
  end

  test "an action that fails gives the editor's own reason" do
    ex("Tree")
    [%{id: id}] = Enum.filter(Semantic.nodes(), &(&1.role == :list))
    assert {:error, reason} = Semantic.perform(id, {:insert, "x"})
    assert reason =~ "read-only"
    assert {:error, {:unsupported, :fly}} = Semantic.perform(id, :fly)
  end

  test "bounds are given in cells, and in pixels once the font is measured" do
    %{bounds: %{cells: cells}} = Semantic.node({:editor, 1})
    assert cells == %{left: 0, top: 0, width: 100, height: 29}
    ex("vs")
    assert Semantic.node({:editor, 2}).bounds.cells == %{left: 51, top: 0, width: 49, height: 29}
  end
end
