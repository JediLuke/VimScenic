defmodule VimScenic.Runtime.DocumentationTest do
  @moduledoc """
  The documentation gate of the parity plan (step 0.1): everything the
  editor has carries a description where it is defined, and `:help` shows
  it. A command, key, option or API function without one fails here, and so
  does a row the parity tables call built that `:help` has no entry for.
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.{Keymap, Vim}
  alias VimScenic.Runtime.{Commands, Help, Workspace}

  @have_path Path.expand("../../scripts/parity/have.json", __DIR__)
  @external_resource @have_path
  @built (for row <- @have_path |> File.read!() |> JSON.decode!() |> Map.fetch!("rows"),
              row["status"] in ["have", "partial"] do
            {row["section"], row["tag"]}
          end)

  @key_sections ~w(insert normal objects ctrl_w brackets g z operator_pending visual cmdline_edit)

  defp find(subject), do: Workspace.read(&Help.find(&1, subject))
  defp page, do: Workspace.read(&Help.page/1)

  describe "what is registered carries a description" do
    test "every command" do
      for command <- commands() do
        assert String.trim(command.doc) != "", "#{command.name} has no description"
      end
    end

    test "every default key binding runs a command that exists, or stands for keys" do
      names = MapSet.new(commands(), & &1.name)

      for {mode, keys, binding} <- Keymap.to_list(Keymap.default()) do
        case binding do
          {:keys, typed} -> assert is_binary(typed)
          {name, _args} -> assert name in names, "#{mode} #{keys} runs #{name}, which is no command"
        end
      end
    end

    test "every option" do
      for option <- Commands.options() do
        assert String.trim(option.doc) != "", "'#{option.name}' has no description"
      end

      # and :set knows each by both its names
      for %{name: name, short: short} <- Commands.options(), typed <- [name, short], typed != nil do
        assert :ok = ex("set #{typed}?")
        assert message() =~ ~r/^\s*(no)?#{name}(=|$)/
      end
    end

    test "an option is built exactly when the parity tables say so" do
      built = for %{name: name} <- Commands.options(), do: "'#{name}'"
      tables = for {"options", tag} <- @built, do: tag
      assert Enum.sort(built) == Enum.sort(tables)
    end

    test "every item of the menus, from the command it runs" do
      doc = Workspace.read(&VimScenic.Runtime.MenuBar.ctx(&1).doc)

      for menu <- VimScenic.Core.Menu.default(), item <- menu.items, item != :divider do
        assert String.trim(doc.(item)) != "", "#{menu.title} → #{item.label} has no description"
      end
    end

    test "every function of the API" do
      {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(VimScenic.API)

      undocumented =
        for {{:function, name, arity}, _, _, doc, _} <- docs, doc in [:none, %{}], do: {name, arity}

      assert undocumented == []
    end
  end

  describe "what the parity tables call built has an entry in :help" do
    test "every key" do
      missing =
        for {section, tag} <- @built,
            section in @key_sections,
            Vim.Help.text(section, tag) == nil do
          {section, tag}
        end

      assert missing == []
    end

    test "and no key has an entry that the tables do not call built" do
      built = MapSet.new(@built)

      extra =
        for %{section: s, tags: tags} <- Vim.Help.all(),
            tag <- tags,
            {s, tag} not in built,
            do: {s, tag}

      assert extra == []
    end

    test "every Ex command" do
      missing =
        for {"ex", ":" <> _ = tag} <- @built,
            tag not in [":", ":range"],
            match?({:error, _}, find(tag)),
            do: tag

      assert missing == []
    end

    test "every option" do
      missing = for {"options", tag} <- @built, match?({:error, _}, find(tag)), do: tag
      assert missing == []
    end

    test "every event, and the tables call an event built exactly when the editor fires it" do
      built = for {"events", tag} <- @built, do: tag
      assert Enum.sort(built) == VimScenic.Core.Events.fired()

      {lines, index} = page()

      for event <- built do
        assert Enum.at(lines, Map.fetch!(index, event)) =~ VimScenic.Core.Events.doc(event)
      end
    end

    test "every entry of the page is found by its subject, on a line that says what it does" do
      {lines, index} = page()

      for %{section: section, tags: tags, text: text} <- Vim.Help.all(), tag <- tags do
        # a tag two modes share (an object after an operator and in Visual
        # mode) is found once; both entries say the same
        line = Enum.at(lines, Map.fetch!(index, tag))
        assert line =~ tag
        assert line =~ text or Vim.Help.text(section, tag) == text
      end

      for command <- commands() do
        assert Enum.at(lines, Map.fetch!(index, command.name)) =~ command.doc
      end
    end
  end

  describe ":help" do
    test "with no subject opens the page at its top" do
      assert :ok = ex("help")
      assert pane().name == "[Help]"
      assert cursor() == {1, 1}
      assert text() =~ "VimScenic help"
      assert text() =~ "NORMAL MODE"
      assert text() =~ "OPTIONS"
      # it is a page to read, not to edit
      keys("dd")
      assert message() =~ "read-only"
    end

    test "with a key's help tag opens it at that key" do
      for {subject, says} <- [
            {"dd", "Delete N lines"},
            {"i_CTRL-W", "Delete the word before the cursor"},
            {"v_o", "Go to the other end of the selection"},
            {"CTRL-W_s", "Split the window, one above the other"},
            {"v_iw", "A word, or a run of white space"},
            {"c_CTRL-U", "Delete what is before the cursor"}
          ] do
        reset(root: root())
        assert :ok = ex("help " <> subject), subject
        {line, _} = cursor()
        assert text() |> String.split("\n") |> Enum.at(line - 1) =~ says
      end
    end

    test "with an Ex command, however it is cut short, opens it at that command" do
      for subject <- ~w(:w :wri :write :Tree :Tr buffer.save) do
        reset(root: root())
        assert :ok = ex("help " <> subject), subject
        {line, _} = cursor()
        shown = text() |> String.split("\n") |> Enum.at(line - 1)
        assert shown =~ ~r/^(buffer\.save|tree\.toggle) /
      end
    end

    test "with an option, by either name and with or without quotes, opens it at that option" do
      for subject <- ~w('tabstop' tabstop 'ts' ts) do
        reset(root: root())
        assert :ok = ex("help " <> subject), subject
        {line, _} = cursor()

        assert text() |> String.split("\n") |> Enum.at(line - 1) =~
                 "How many columns a tab character is wide"
      end
    end

    test "says of one of Vim's keys or commands that is not built that it is not, and opens nothing" do
      assert ex("help gq") ==
               {:error, "E149: gq is one of Vim's keys that VimScenic does not have yet"}

      assert ex("help :sus") ==
               {:error, "E149: :suspend is one of Vim's commands that VimScenic does not have yet"}

      assert ex("help xyzzy") == {:error, "E149: Sorry, no help for xyzzy"}
      assert ex("help :Zzz") == {:error, "E149: Sorry, no help for :Zzz"}

      assert ex("help FileType") ==
               {:error,
                "E149: FileType is one of Vim's events that VimScenic does not announce yet"}

      assert length(panes()) == 1
    end

    test "with an event's name, in any case or by an old name, opens it at that event" do
      assert :ok = ex("help bufenter")
      {line, _} = cursor()
      assert Enum.at(lines(1, :all), line - 1) =~ ~r/^BufEnter\s+A buffer was entered/
      ex("q")
      assert :ok = ex("help BufRead")
      {line, _} = cursor()
      assert Enum.at(lines(1, :all), line - 1) =~ ~r/^BufReadPost\s/
      ex("q")
      assert :ok = ex("help events")
      {line, _} = cursor()
      assert Enum.at(lines(1, :all), line - 1) == "EVENTS"
    end

    test "while a menu is open, the message line says what the selected item does" do
      message = fn -> Workspace.snapshot().input.message end

      # File, and its first item
      keys("<M-f>")
      assert message.() == %{text: "A new empty buffer in this pane", kind: :info}
      keys("<Down>")
      assert message.() == %{text: "Find a file in the project by name", kind: :info}
      # the tip is shown, not kept: it goes with the menu
      keys("<Esc>")
      assert message.() == nil
      assert message() == nil
    end

    test ":Commands opens the page at the list of commands" do
      assert :ok = ex("Commands")
      {line, _} = cursor()
      assert text() |> String.split("\n") |> Enum.at(line - 1) == "COMMANDS"
    end
  end
end
