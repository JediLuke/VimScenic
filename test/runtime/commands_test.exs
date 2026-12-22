defmodule VimScenic.Runtime.CommandsTest do
  @moduledoc """
  The `:` commands, options, registers and the command line itself, driven
  through the runtime without a window.
  """
  use VimScenic.EditorCase

  alias VimScenic.Adapters.Clipboard
  alias VimScenic.Runtime.Workspace

  @moduletag files: %{
               "a.txt" => "one two\nthree\n",
               "ab.txt" => "bee\n",
               "lib/app.ex" => "defmodule App do\nend\n",
               "lib/api.ex" => "defmodule Api do\nend\n",
               "a folder/my notes.txt" => "spaced out\n"
             }

  defp cmdline, do: (line = Workspace.snapshot().input.cmdline) && line.text

  describe ":set" do
    test "an option is set for this buffer and for buffers opened later, as in Vim" do
      ex("e a.txt")
      ex("vs ab.txt")
      assert :ok = ex("set sw=8")
      keys(">>")
      assert text() == "        bee"
      # the buffer that was already open keeps the value it had
      keys("<C-w>h>>")
      assert text() == "  one two\nthree"
      # one opened afterwards starts from the new value
      ex("e lib/app.ex")
      keys(">>")
      assert text() == "        defmodule App do\nend"
    end

    test "with no argument it lists the options that are not at their defaults" do
      assert :ok = ex("set")

      # the values the tests start with (config/test.exs), which differ from Neovim's
      assert message() == "--- Options ---\n  expandtab\n  scrolloff=2\n  shiftwidth=2\n  tabstop=4"
      ex("set noet ts=8 ic")
      ex("set")
      assert message() == "--- Options ---\n  ignorecase\n  scrolloff=2\n  shiftwidth=2"
    end

    test "a name alone, or with ?, asks what it is set to" do
      ex("set sw?")
      assert message() == "  shiftwidth=2"
      ex("set shiftwidth")
      assert message() == "  shiftwidth=2"
      ex("set noai")
      ex("set ai?")
      assert message() == "noautoindent"
      ex("set et?")
      assert message() == "  expandtab"
      ex("set clipboard?")
      assert message() == "  clipboard="
    end

    test "several settings can be given at once" do
      assert :ok = ex("set ts=3 sw=4 noet")

      for {name, shown} <- [{"ts", "  tabstop=3"}, {"sw", "  shiftwidth=4"}, {"et", "noexpandtab"}] do
        ex("set #{name}?")
        assert message() == shown
      end
    end

    test "what it does not understand is refused, and nothing is changed" do
      # the messages are Vim's, with what was typed
      assert ex("set nosuch") == {:error, "E518: Unknown option: nosuch"}
      assert ex("set nosuch=3") == {:error, "E518: Unknown option: nosuch=3"}
      assert ex("set sw=x") == {:error, "E521: Number required after =: sw=x"}
      assert ex("set ts=0") == {:error, "E487: Argument must be positive: ts=0"}
      assert ex("set sw=-1") == {:error, "E487: Argument must be positive: sw=-1"}
      assert ex("set et=1") == {:error, "E474: Invalid argument: et=1"}
      assert ex("set nots") == {:error, "E474: Invalid argument: nots"}
      assert ex("set clipboard=bogus") == {:error, "E474: Invalid argument: clipboard=bogus"}
      # settings before the one that is wrong are made; it and those after are not
      assert ex("set ts=3 sw=x noet") == {:error, "E521: Number required after =: sw=x"}

      for {name, shown} <- [{"ts", "  tabstop=3"}, {"sw", "  shiftwidth=2"}, {"et", "  expandtab"}] do
        ex("set #{name}?")
        assert message() == shown
      end
    end

    test "forms of Vim's that are to come say so" do
      for setting <- ~w(all ts& et! invet ts< sw+=2 ts:4) do
        assert ex("set " <> setting) ==
                 {:error, "This form of :set is not in this version: #{setting}"}
      end
    end

    test "noautoindent makes o and O start at the margin" do
      ex("e a.txt")
      keys("I    <Esc>")
      keys("oindented<Esc>")
      assert text() == "    one two\n    indented\nthree"
      ex("set noai")
      keys("oflush<Esc>Oabove<Esc>")
      assert text() == "    one two\n    indented\nabove\nflush\nthree"
    end

    test "clipboard=unnamedplus makes yanks go to the system clipboard" do
      ex("e a.txt")
      ex("set clipboard=unnamedplus")
      ex("set clipboard?")
      assert message() == "  clipboard=unnamedplus"
      keys("yiw")
      assert Clipboard.paste() == {:ok, "one"}
      ex("set clipboard=")
      keys("wyiw")
      assert Clipboard.paste() == {:ok, "one"}
    end
  end

  describe "registers" do
    test "a capital letter appends to the register of that letter" do
      ex("e a.txt")
      keys(~s|"ayiww"Ayiw|)
      assert register("a") == "onetwo"
    end

    test "appending whole lines to a word makes the register linewise" do
      ex("e a.txt")
      keys(~s|"ayiwj"AyyG"ap|)
      assert register("a") == "one\nthree"
      assert text() == "one two\nthree\none\nthree"
    end

    test "appending to a register that is empty just fills it" do
      ex("e a.txt")
      keys(~s|"Zyiw|)
      assert register("z") == "one"
    end

    test "a capital letter reads the same register" do
      ex("e a.txt")
      keys(~s|"ayiw$"Ap|)
      assert text() == "one twoone\nthree"
    end

    test "the black hole register takes text and keeps nothing" do
      ex("e a.txt")
      keys(~s|yiwj"_dd|)
      assert register() == "one"
      assert text() == "one two"
      # read, it is an empty text (Vim's getreg('_'))
      assert register("_") == ""
    end

    test "a register nothing was put in is nil" do
      assert register("q") == nil
      assert register() == nil
    end

    test ":reg lists them, with whole lines marked" do
      ex("e a.txt")
      keys(~s|yiw"byy|)
      ex("reg")
      # as Vim prints them: the unnamed one, "0 from the first yank, the
      # clipboard, and the name of the file
      assert message() ==
               "Type Name Content\n  l  \"\"   one two^J\n  c  \"0   one\n  l  \"b   one two^J\n  c  \"%   a.txt"

      ex("reg b0")
      assert message() == "Type Name Content\n  c  \"0   one\n  l  \"b   one two^J"
    end

    test "text from the clipboard that ends in a line break is pasted as whole lines" do
      ex("e a.txt")
      Clipboard.copy("a whole line\n")
      keys(~s|"+p|)
      assert text() == "one two\na whole line\nthree"
      Clipboard.copy("a word")
      keys(~s|gg"+P|)
      assert text() == "a wordone two\na whole line\nthree"
    end

    test "a clipboard that cannot be reached is reported, and the yank still fills the register" do
      Application.put_env(:vim_scenic, :clipboard, :system)
      display = System.get_env("DISPLAY")
      wayland = System.get_env("WAYLAND_DISPLAY")
      path = System.get_env("PATH")

      on_exit(fn ->
        Application.put_env(:vim_scenic, :clipboard, :memory)

        for {name, value} <- [{"DISPLAY", display}, {"WAYLAND_DISPLAY", wayland}, {"PATH", path}] do
          if value, do: System.put_env(name, value), else: System.delete_env(name)
        end
      end)

      # no display and no tools: there is no clipboard to talk to
      System.delete_env("DISPLAY")
      System.delete_env("WAYLAND_DISPLAY")
      System.put_env("PATH", "/nonexistent")
      ex("e a.txt")
      keys(~s|"+yiw|)
      assert message() =~ "Clipboard: no clipboard tool found"
      assert register() == "one"
      # with no clipboard to ask, a put from "+ is what was last yanked
      # there from here, as in Vim
      keys(~s|$"+p|)
      assert text() == "one twoone\nthree"
    end

    test "Ctrl-r with a register that holds nothing puts nothing in" do
      keys("iab<C-r>qcd<Esc>")
      assert text() == "abcd"
      keys(":e<C-r>q")
      assert cmdline() == "e"
      keys("<Esc>")
    end

    test "pasting from an empty clipboard says so" do
      Clipboard.clear()
      keys("i<C-S-v>")
      assert message() == "The clipboard is empty"
      assert mode() == :insert
    end

    test "the paste keys insert the clipboard while typing" do
      Clipboard.copy("pasted")
      keys("i<C-S-v> and <S-Insert><Esc>")
      assert text() == "pasted and pasted"
    end

    test "the paste keys put the clipboard on the command line, first line only" do
      Clipboard.copy("a.txt\nsecond line")
      keys(":e <C-S-v>")
      assert cmdline() == "e a.txt"
      keys("<CR>")
      assert pane().name == "a.txt"
    end

    test "Ctrl-r and a register name put that register on the command line" do
      ex("e a.txt")
      keys("yiw:s/<C-r>\"/1/<CR>")
      assert text() == "1 two\nthree"
      # Esc at the prompt for a register name cancels that, not the line
      keys(":ab<C-r><Esc>")
      assert mode() == :cmdline
      assert cmdline() == "ab"
      keys("<Esc>")
      assert mode() == :normal
    end
  end

  describe "buffers" do
    test ":b with a name that fits more than one buffer names them" do
      ex("e a.txt")
      ex("e ab.txt")
      assert ex("b a") == {:error, "More than one buffer matches a: a.txt, ab.txt"}
      assert :ok = ex("b ab")
      assert pane().name == "ab.txt"
    end

    test ":b with a name or number that fits none says so" do
      assert ex("b zzz") == {:error, "No buffer matches zzz"}
      assert ex("b 99") == {:error, "No buffer matches 99"}
    end

    test ":ls and :f count one line as one line" do
      ex("e ab.txt")
      ex("ls")
      assert message() =~ ~s|"ab.txt" 1 line|
      refute message() =~ "1 lines"
      ex("f")
      assert message() == ~s|"ab.txt" 1 line --100%--|
      ex("e a.txt")
      ex("f")
      assert message() == ~s|"a.txt" 2 lines --50%--|
    end

    test ":bn and :bp go round the buffers" do
      ex("e a.txt")
      ex("e ab.txt")
      ex("bn")
      assert pane().name == "a.txt"
      ex("bp")
      assert pane().name == "ab.txt"
      ex("bN")
      assert pane().name == "a.txt"
    end

    test ":enew gives an empty unnamed buffer and keeps the file" do
      ex("e a.txt")
      ex("enew")
      assert pane().name == "[No Name]"
      assert text() == ""
      assert Enum.any?(buffers(), &(&1.name == "a.txt"))
    end
  end

  describe "files" do
    test ":e! NAME opens the file as it is on disk, dropping changes made to it" do
      ex("e a.txt")
      keys("x")
      ex("e ab.txt")
      assert :ok = ex("e! a.txt")
      assert text() == "one two\nthree"
      refute pane().dirty
    end

    test ":e! alone reloads the current file" do
      ex("e a.txt")
      keys("x")
      assert :ok = ex("e!")
      assert message() == "Reloaded from disk"
      assert text() == "one two\nthree"
      refute pane().dirty
    end

    test ":e with nothing to open says so" do
      assert ex("e") == {:error, "No file name"}
      assert ex("e!") == {:error, "No file name"}
    end

    test "a name with spaces can be typed as it is, or with the spaces escaped", %{dir: dir} do
      assert :ok = ex("e a folder/my notes.txt")
      assert text() == "spaced out"
      ex("enew")
      assert :ok = ex(~S(e a\ folder/my\ notes.txt))
      assert text() == "spaced out"
      keys("x")
      assert :ok = ex(~S(w a\ folder/a\ copy.txt))
      assert File.read!(Path.join(dir, "a folder/a copy.txt")) == "paced out\n"
      assert :ok = ex(~S(cd a\ folder))
      assert root() == Path.join(dir, "a folder")
    end

    test ":e! NAME says so when the file cannot be read again", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      ex("e ab.txt")
      File.rm!(Path.join(dir, "a.txt"))
      workspace = Process.whereis(Workspace)
      assert {:error, "Can't read " <> _} = ex("e! a.txt")
      # the buffer is shown, and still has its unsaved text
      assert pane().name == "a.txt"
      assert text() == "ne two\nthree"
      assert pane().dirty
      # nothing fell over on the way
      assert Process.whereis(Workspace) == workspace
      assert :ok = ex("w")
      assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
    end

    test "a file the tree cannot open is reported, and the pane keeps what it showed", %{dir: dir} do
      File.write!(Path.join(dir, "secret.txt"), "x\n")
      File.chmod!(Path.join(dir, "secret.txt"), 0o000)
      on_exit(fn -> File.chmod(Path.join(dir, "secret.txt"), 0o600) end)
      ex("e a.txt")
      ex("Tree")
      keys("/secret<CR><CR>")
      eventually(fn -> (message() || "") =~ "secret.txt: permission denied" end)
      assert pane(1).name == "a.txt"
    end

    test "a directory cannot be opened or written over" do
      assert ex("e lib") == {:error, "lib: is a directory"}
      keys("ix<Esc>")
      assert {:error, "Can't write " <> rest} = ex("w lib")
      assert rest =~ "is a directory"
    end

    test ":cd changes the project directory and :pwd shows it", %{dir: dir} do
      assert ex("cd nodir") == {:error, "Not a directory: nodir"}
      assert :ok = ex("cd lib")
      ex("pwd")
      assert message() == Path.join(dir, "lib")
      assert :ok = ex("e app.ex")
      assert text() == "defmodule App do\nend"
    end

    test ":wq saves when there is something to save, and closes the pane", %{dir: dir} do
      ex("e a.txt")
      ex("vs")
      assert :ok = ex("wq")
      assert length(panes()) == 1
      ex("vs")
      keys("x")
      assert :ok = ex("x")
      assert length(panes()) == 1
      assert File.read!(Path.join(dir, "a.txt")) == "ne two\nthree\n"
    end

    test ":wa writes every changed buffer and says how many", %{dir: dir} do
      ex("e a.txt")
      keys("x")
      ex("wa")
      assert message() == "1 buffer written"
      ex("vs ab.txt")
      keys("x<C-w>hx")
      ex("wa")
      assert message() == "2 buffers written"
      assert File.read!(Path.join(dir, "ab.txt")) == "ee\n"
      ex("wa")
      assert message() == "0 buffers written"
    end

    test ":wa names the buffers it could not write", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "ro"))
      File.write!(Path.join(dir, "ro/f.txt"), "x\n")
      ex("e ro/f.txt")
      keys("x")
      File.chmod!(Path.join(dir, "ro"), 0o500)
      on_exit(fn -> File.chmod(Path.join(dir, "ro"), 0o700) end)
      assert ex("wa") == {:error, "Could not write: ro/f.txt"}
      assert {:error, "Can't write " <> rest} = ex("w")
      assert rest =~ "permission denied"
      assert pane().dirty
    end
  end

  describe "a split for a file that cannot be opened" do
    test "leaves no pane behind", %{dir: dir} do
      File.write!(Path.join(dir, "secret.txt"), "x\n")
      File.chmod!(Path.join(dir, "secret.txt"), 0o000)
      on_exit(fn -> File.chmod(Path.join(dir, "secret.txt"), 0o600) end)
      ex("e a.txt")
      assert ex("vs lib") == {:error, "lib: is a directory"}
      assert ex("sp secret.txt") == {:error, "secret.txt: permission denied"}
      assert ex("new lib") == {:error, "lib: is a directory"}
      assert [%{id: 1, name: "a.txt", focused: true, rect: {0, 0, 100, 29}}] = panes()
    end

    test "leaves nothing behind in the documents either: later splits of other buffers work" do
      workspace = Process.whereis(Workspace)
      assert {:error, _} = ex("vs lib")
      assert :ok = ex("e ab.txt")
      keys("x")
      assert :ok = ex("vs")
      assert :ok = ex("sp a.txt")
      assert Enum.map(Enum.sort_by(panes(), & &1.id), & &1.name) == ["ab.txt", "ab.txt", "a.txt"]
      # the buffer that was edited meanwhile is whole
      assert text(1) == "ee"
      assert pane(1).dirty
      assert Process.whereis(Workspace) == workspace
    end

    test "from the tree, the keyboard goes back to the tree" do
      ex("e a.txt")
      ex("Tree")
      tree = focused()
      assert {:error, "lib: is a directory"} = ex("vs lib")
      assert focused() == tree
      assert length(panes()) == 2
      # and the same command with a file that opens still works
      assert :ok = ex("vs ab.txt")
      assert pane().name == "ab.txt"
      assert length(panes()) == 3
    end

    test "many failed splits do not use up the panes" do
      for _ <- 1..40, do: assert({:error, _} = ex("vs lib"))
      assert length(panes()) == 1
      for command <- ["vs", "sp", "vs", "sp"], do: assert(:ok = ex(command))
      assert length(panes()) == 5
      # and every pane is on a slot of its own
      slots = Workspace.read(fn s -> for {_, record} <- s.panes, do: record.source end)
      assert length(Enum.uniq(slots)) == 5
    end
  end

  describe "a slot the session thought was free" do
    test "costs a slot, not a document: the pane gets the next one" do
      next = Workspace.read(&hd(&1.free))
      test = self()

      holder =
        spawn(fn ->
          {:ok, _} = Scenic.PubSub.register(next)
          send(test, :held)

          receive do
            :stop -> :ok
          end
        end)

      assert_receive :held
      ex("e a.txt")
      keys("x")
      assert :ok = ex("vs ab.txt")
      assert pane().name == "ab.txt"
      assert text() == "bee"
      refute Workspace.read(& &1.panes[2].source) == next
      # nothing was lost on the way
      assert text(1) == "ne two\nthree"
      send(holder, :stop)
    end
  end

  describe "the command line" do
    test "Tab completes a command name, and lists the candidates when there are several" do
      keys(":vsp<Tab>")
      assert cmdline() == "vsplit"
      keys("<Esc>:w<Tab>")
      assert cmdline() == "w"
      assert message() == "wall  wq  wqall  write"
      # the editor's own commands, which begin with a capital
      keys("<Esc>:Li<Tab>")
      assert cmdline() == "LiveGrep"
    end

    test "Tab completes a file name, keeping the directory in front of it" do
      keys(":e a<Tab>")
      assert cmdline() == "e a"
      assert message() == "a folder/  a.txt  ab.txt"
      keys("<Esc>:e lib/ap<Tab>")
      assert cmdline() == "e lib/ap"
      assert message() == "api.ex  app.ex"
      keys("p<Tab>")
      assert cmdline() == "e lib/app.ex"
      keys("<Esc>:e li<Tab>")
      assert cmdline() == "e lib/"
    end

    test "Tab after a directory completes as far as its entries agree" do
      keys(":e lib/<Tab>")
      assert cmdline() == "e lib/ap"
    end

    test "Tab completes a name with a space in it" do
      keys(":e a f<Tab>")
      assert cmdline() == "e a folder/"
      keys("<Tab>")
      assert cmdline() == "e a folder/my notes.txt"
      keys("<CR>")
      assert text() == "spaced out"
    end

    test "Tab with nothing to offer leaves the line alone" do
      keys(":e nodir/x<Tab>")
      assert cmdline() == "e nodir/x"
      assert message() == nil
      keys("<Esc>:e zzz<Tab>")
      assert cmdline() == "e zzz"
      keys("<Esc>:frobnicate x<Tab>")
      assert cmdline() == "frobnicate x"
    end

    test "Tab in a search is not completion" do
      ex("e a.txt")
      keys("/tw<Tab>")
      assert cmdline() == "tw"
      keys("<Esc>")
    end

    test "a line number past the end goes to the last line" do
      ex("e a.txt")
      ex("10")
      assert cursor() == {2, 1}
      ex("0")
      assert cursor() == {1, 1}
    end
  end

  describe "keys this version does not have" do
    for {keys, what} <- [
          {"ma", "Marks are"},
          {"'a", "Marks are"},
          {"`a", "Marks are"},
          {"qa", "Macros are"},
          {"@a", "Macros are"},
          {"R", "Replace mode is"},
          {"<C-v>", "Visual block mode is"}
        ] do
      test "#{keys} says so and does nothing else" do
        ex("e a.txt")
        keys(unquote(keys))
        assert message() == unquote(what) <> " not in this version"
        assert text() == "one two\nthree"
        assert mode() == :normal
        # and the keys after it are read afresh, not as part of it
        keys("x")
        assert text() == "ne two\nthree"
      end
    end

    test "the q that would end a recording is swallowed, not read as a command" do
      ex("e a.txt")
      keys("qaxq")
      assert text() == "ne two\nthree"
      keys("x")
      assert text() == "e two\nthree"
    end
  end

  describe "commands by name" do
    test "a command takes its argument as a string or a map" do
      assert :ok = command("buffer.edit", "a.txt")
      assert pane().name == "a.txt"
      assert :ok = command("buffer.edit", %{arg: "ab.txt"})
      assert pane().name == "ab.txt"
      assert :ok = open("a.txt")
      assert pane().name == "a.txt"
    end

    test "a command that does not exist is an error" do
      assert command("no.such") == {:error, "Unknown command: no.such"}
    end

    test "focus can go back the way it came" do
      ex("vs")
      ex("vs")
      assert focused() == 3
      command("pane.focus_previous")
      assert focused() == 2
      command("pane.focus_next")
      assert focused() == 3
      command("pane.focus_next")
      assert focused() == 1
    end

    test "a message can be put in the echo area" do
      message("hello")
      assert message() == "hello"
    end

    test "usage is given for commands that need an argument" do
      assert ex("source") == {:error, "Usage: source <file>"}
      assert ex("eval") == {:error, "Usage: eval <Elixir expression>"}
      assert {:error, "Usage: grep" <> _} = ex("grep")
      assert {:error, "Usage: replace" <> _} = ex("Replace")
      assert ex("Apply") == {:error, "Nothing to apply"}
      assert ex("cn") == {:error, "No search results"}
      assert ex("copen") == {:error, "No search results"}
      assert ex("Reveal") == {:error, "No file to show"}
      assert {:error, message} = ex("source nope.exs")
      assert message =~ "no such file or directory"
    end

    test "the differ's keys say there is no comparison when there is none" do
      keys("]c")
      assert message() == "Not in a comparison (use :Changes)"
      keys("]F")
      assert message() == "Not in a comparison (use :Changes)"
      assert :ok = ex("diffoff")
    end
  end

  describe "quitting" do
    test "a request to quit is granted when nothing is unsaved" do
      refute quit?()
      request_quit()
      eventually(fn -> quit?() end)
    end

    test "and refused, with the buffer named, when something is" do
      keys("ix<Esc>")
      request_quit()
      eventually(fn -> message() != nil end)
      assert message() == ~s|No write since last change for "[No Name]" (add ! to override)|
      refute quit?()
    end
  end
end
