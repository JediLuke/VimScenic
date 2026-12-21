defmodule VimScenic.Runtime.InputTest do
  @moduledoc """
  What comes in from the window: key events as the driver sends them,
  clicks, the wheel and a change of size, given to the runtime directly.
  Positions are in character cells.
  """
  use VimScenic.EditorCase

  alias VimScenic.Runtime.Workspace

  @text Enum.map_join(1..100, "\n", &"line #{&1} of the file")
  @moduletag files: %{"long.txt" => @text <> "\n", "b.txt" => "bee\nsecond\n"}

  # The gutter of a file of up to 999 lines is three digits and a space.
  @gutter 4

  # casts are handled in order, so a call made after one waits for it
  defp settle, do: mode()

  describe "key events" do
    test "printable keys arrive as codepoints and the rest as key presses" do
      Workspace.input({:key, {:key_i, 1, []}})
      Workspace.input({:codepoint, {"i", []}})
      Workspace.input({:key, {:key_h, 1, [:shift]}})
      Workspace.input({:codepoint, {"H", [:shift]}})
      Workspace.input({:codepoint, {"é", []}})
      Workspace.input({:key, {:key_enter, 1, []}})
      Workspace.input({:codepoint, {"x", []}})
      Workspace.input({:key, {:key_esc, 1, []}})
      settle()
      assert text() == "Hé\nx"
      assert mode() == :normal
    end

    test "a key held down repeats" do
      Workspace.input({:codepoint, {"i", []}})
      Workspace.input({:codepoint, {"a", []}})
      Workspace.input({:key, {:key_backspace, 1, []}})
      Workspace.input({:codepoint, {"b", []}})
      Workspace.input({:codepoint, {"b", []}})
      Workspace.input({:key, {:key_backspace, 2, []}})
      Workspace.input({:key, {:key_backspace, 0, []}})
      settle()
      assert text() == "b"
    end

    test "chords arrive as key presses with their modifiers" do
      ex("e b.txt")
      Workspace.input({:key, {:key_w, 1, [:ctrl]}})
      Workspace.input({:codepoint, {"v", []}})
      settle()
      assert length(panes()) == 2
      Workspace.input({:key, {:key_x, 1, [:alt]}})
      settle()
      assert Workspace.snapshot().picker != nil
    end

    test "events that are not keys are ignored" do
      for event <- [{:cursor_pos, {10.0, 10.0}}, {:viewport, {:enter, {1.0, 1.0}}}, :nonsense] do
        Workspace.input(event)
      end

      settle()
      assert text() == ""
      assert mode() == :normal
    end

    test "a message the workspace does not know is ignored" do
      send(Process.whereis(Workspace), :hello)
      send(Process.whereis(Workspace), {:DOWN, make_ref(), :process, self(), :normal})
      send(Process.whereis(Workspace), {:doc_event, 9_999, :reloaded})
      assert text() == ""
      assert Process.alive?(Process.whereis(Workspace))
    end

    test "a function sent to the workspace is run on the session" do
      send(
        Process.whereis(Workspace),
        {:workspace, &VimScenic.Runtime.Session.info(&1, "from a job")}
      )

      eventually(fn -> message() == "from a job" end)
    end
  end

  describe "clicks" do
    setup do
      ex("e long.txt")
      :ok
    end

    test "a click puts the cursor on the character under it, past the gutter" do
      Workspace.click(@gutter + 5, 2)
      settle()
      assert cursor() == {3, 6}
      Workspace.click(@gutter, 0)
      settle()
      assert cursor() == {1, 1}
    end

    test "a click in the gutter goes to the start of that line" do
      Workspace.click(1, 4)
      settle()
      assert cursor() == {5, 1}
    end

    test "a click past the end of a line goes to its last character" do
      Workspace.click(90, 0)
      settle()
      assert cursor() == {1, 18}
    end

    test "a click on a scrolled pane counts from the first line shown" do
      keys("50Gzt")
      Workspace.click(@gutter + 2, 3)
      settle()
      assert cursor() == {53, 3}
    end

    test "a click on the status line, or below every pane, does nothing" do
      keys("5G")
      {_, _, _, height} = pane().rect
      Workspace.click(10, height - 1)
      Workspace.click(10, height)
      Workspace.click(500, 500)
      settle()
      assert cursor() == {5, 1}
    end

    test "a click in another pane gives it the keyboard" do
      ex("vs b.txt")
      assert focused() == 2
      Workspace.click(@gutter + 1, 1)
      settle()
      assert focused() == 1
      assert cursor() == {2, 2}
      {x, _, _, _} = pane(2).rect
      Workspace.click(x + @gutter + 2, 1)
      settle()
      assert focused() == 2
      assert cursor() == {2, 3}
    end

    test "a click while typing moves the cursor and typing goes on from there" do
      keys("i")
      Workspace.click(@gutter + 4, 1)
      settle()
      assert mode() == :insert
      keys("X<Esc>")
      assert Enum.at(String.split(text(), "\n"), 1) == "lineX 2 of the file"
      # the whole of it, moves and all, is one insert: one undo
      keys("u")
      assert text() == @text
    end

    test "a click ends a selection" do
      keys("vjj")
      assert mode() == :visual
      Workspace.click(@gutter, 9)
      settle()
      assert mode() == :normal
      assert cursor() == {10, 1}
      keys("x")
      assert Enum.at(String.split(text(), "\n"), 9) == "ine 10 of the file"
    end

    test "a click closes the command line without running it" do
      keys(":%d")
      assert mode() == :cmdline
      Workspace.click(@gutter, 3)
      settle()
      assert mode() == :normal
      assert Workspace.snapshot().input.cmdline == nil
      assert text() == @text
      assert cursor() == {4, 1}
    end

    test "a click closes the command bar" do
      keys("<M-x>pane")
      assert Workspace.snapshot().picker != nil
      Workspace.click(@gutter, 3)
      settle()
      assert Workspace.snapshot().picker == nil
      assert mode() == :normal
    end

    test "a click cancels a half-typed command" do
      keys("d2")
      Workspace.click(@gutter, 3)
      settle()
      keys("w")
      assert text() == @text
      assert cursor() == {4, 6}
    end
  end

  describe "the wheel" do
    setup do
      ex("e long.txt")
      :ok
    end

    test "it scrolls the pane under the pointer by lines" do
      Workspace.scroll(10, 5, 3)
      settle()
      assert pane().top == 4
      Workspace.scroll(10, 5, -2)
      settle()
      assert pane().top == 2
    end

    test "it cannot scroll above the first line" do
      Workspace.scroll(10, 5, -10)
      settle()
      assert pane().top == 1
      assert cursor() == {1, 1}
    end

    test "the cursor is carried along when it would leave the screen" do
      Workspace.scroll(10, 5, 40)
      settle()
      assert pane().top == 41
      {line, _} = cursor()
      assert line >= 41
    end

    test "it scrolls a pane without giving it the keyboard" do
      ex("vs b.txt")
      assert focused() == 2
      Workspace.scroll(5, 5, 6)
      settle()
      assert pane(1).top == 7
      assert focused() == 2
    end

    test "outside every pane it does nothing" do
      Workspace.scroll(500, 500, 3)
      settle()
      assert pane().top == 1
    end
  end

  describe "the window's size" do
    test "the panes are laid out again for the new size" do
      ex("vs")
      Workspace.resize(60, 20)
      settle()

      assert Enum.map(Enum.sort_by(panes(), & &1.id), & &1.rect) == [
               {0, 0, 30, 19},
               {31, 0, 29, 19}
             ]
    end

    test "a size too small to be a window is taken as the smallest one" do
      Workspace.resize(1, 1)
      settle()
      assert pane().rect == {0, 0, 10, 2}
      keys("ihello<Esc>")
      assert text() == "hello"
    end

    test "the view keeps the cursor on screen when the pane gets shorter" do
      ex("e long.txt")
      keys("25G")
      Workspace.resize(100, 10)
      settle()
      %{top: top, cursor: {line, _}} = pane()
      assert line == 25
      assert top <= 25 and 25 < top + 8
    end
  end

  describe "a line of the command line that is only an address" do
    setup do
      ex("e long.txt")
      :ok
    end

    test "a number goes to that line, % to the last, and nothing at all is nothing" do
      assert :ok = ex("42")
      assert cursor() == {42, 1}
      assert :ok = ex("%")
      assert cursor() == {100, 1}
      assert :ok = ex("")
      assert cursor() == {100, 1}
      assert :ok = ex("1,7")
      assert cursor() == {7, 1}
      assert :ok = ex(".-2")
      assert cursor() == {5, 1}
      assert :ok = ex("$")
      assert cursor() == {100, 1}
    end
  end

  describe "the session, reached directly" do
    test "update changes it and returns an answer" do
      assert Workspace.update(fn s ->
               {%{s | message: %{text: "set by hand", kind: :info}}, :done}
             end) == :done

      assert message() == "set by hand"
    end
  end
end
