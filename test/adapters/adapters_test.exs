defmodule VimScenic.AdaptersTest do
  @moduledoc """
  The adapters on their own: the clipboard, files, Git, the highlighter and
  the finder. Each talks to something outside the editor, so each is tested
  against the real thing in a temporary directory.

  The clipboard is the exception. Its tests must never touch the desktop's
  clipboard, so the "system" tool they run is a small script standing in
  for `xclip` that keeps what it is given in a file.
  """
  # not async: the clipboard and Git tests change PATH and DISPLAY for the VM
  use ExUnit.Case, async: false

  alias VimScenic.Adapters.{Clipboard, Command, Files, Finder, Git, Highlight}

  setup do
    dir = Path.join(System.tmp_dir!(), "vsc_adapters_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    on_exit(fn ->
      # a test may have made part of it unwritable
      System.cmd("chmod", ["-R", "u+rwx", dir], stderr_to_stdout: true)
      File.rm_rf!(dir)
    end)

    {:ok, dir: dir}
  end

  defp put_env(name, value) do
    old = System.get_env(name)
    if value, do: System.put_env(name, value), else: System.delete_env(name)
    on_exit(fn -> if old, do: System.put_env(name, old), else: System.delete_env(name) end)
  end

  defp put_app_env(key, value) do
    old = Application.fetch_env(:vim_scenic, key)
    Application.put_env(:vim_scenic, key, value)

    on_exit(fn ->
      case old do
        {:ok, value} -> Application.put_env(:vim_scenic, key, value)
        :error -> Application.delete_env(:vim_scenic, key)
      end
    end)
  end

  defp eventually(fun, tries \\ 200) do
    cond do
      fun.() -> true
      tries == 0 -> flunk("condition was not met in time")
      true -> Process.sleep(10) && eventually(fun, tries - 1)
    end
  end

  defp git!(dir, args) do
    env = [
      {"GIT_AUTHOR_NAME", "t"},
      {"GIT_AUTHOR_EMAIL", "t@example.invalid"},
      {"GIT_COMMITTER_NAME", "t"},
      {"GIT_COMMITTER_EMAIL", "t@example.invalid"},
      {"GIT_CONFIG_GLOBAL", "/dev/null"},
      {"GIT_CONFIG_SYSTEM", "/dev/null"}
    ]

    {out, 0} = System.cmd("git", args, cd: dir, stderr_to_stdout: true, env: env)
    String.trim(out)
  end

  defp repo(dir, files) do
    for {path, content} <- files do
      File.mkdir_p!(Path.dirname(Path.join(dir, path)))
      File.write!(Path.join(dir, path), content)
    end

    git!(dir, ["init", "-q", "-b", "main", "."])
    git!(dir, ["add", "-A"])
    git!(dir, ["commit", "-q", "-m", "first"])
    dir
  end

  describe "Command" do
    test "runs a program and gives its output and exit status" do
      assert Command.run("/bin/sh", ["-c", "echo out; exit 3"]) == {"out\n", 3}
      assert Command.run("/bin/sh", ["-c", "echo here; pwd"], cd: "/") == {"here\n/\n", 0}
    end

    test "leaves nothing behind in the caller's mailbox, and its exit trapping as it was" do
      assert Process.flag(:trap_exit, false) == false
      assert {_, 0} = Command.run("/bin/true", [])
      refute_receive _, 20
      assert Process.flag(:trap_exit, true) == false
      assert {_, 0} = Command.run("/bin/true", [])
      refute_receive {:EXIT, _, _}, 20
      assert Process.flag(:trap_exit, false) == true
    end

    test "a job told to stop while its program runs stops once the program has returned" do
      test = self()

      {:ok, pid} =
        Task.start(fn ->
          send(test, :started)
          Command.run("/bin/sh", ["-c", "sleep 0.3"])
          send(test, :went_on)
        end)

      assert_receive :started
      Process.sleep(50)
      ref = Process.monitor(pid)
      Process.exit(pid, :shutdown)
      # not at once: the program is allowed to finish
      refute_receive {:DOWN, ^ref, _, _, _}, 100
      assert_receive {:DOWN, ^ref, :process, ^pid, :shutdown}, 2_000
      refute_received :went_on
    end

    test "a program that cannot be started raises, as System.cmd does" do
      assert_raise ErlangError, fn -> Command.run("/no/such/program", []) end
      assert Process.flag(:trap_exit, false) == false
    end
  end

  describe "Clipboard, in memory" do
    setup do
      put_app_env(:clipboard, :memory)
      Agent.update(Clipboard, fn _ -> nil end)
      :ok
    end

    test "it is empty until something is copied" do
      assert Clipboard.paste() == {:error, "clipboard is empty"}
      assert Clipboard.copy("one\ntwo") == :ok
      assert Clipboard.paste() == {:ok, "one\ntwo"}
      assert Clipboard.copy("") == :ok
      assert Clipboard.paste() == {:ok, ""}
    end
  end

  describe "Clipboard, through a tool" do
    # A stand-in for xclip: `-i` keeps its input in a file, `-o` prints it.
    setup %{dir: dir} do
      bin = Path.join(dir, "bin")
      File.mkdir_p!(bin)
      store = Path.join(dir, "clip")

      File.write!(Path.join(bin, "xclip"), """
      #!/bin/sh
      for last in "$@"; do :; done
      if [ "$last" = "-i" ]; then /bin/cat > "#{store}"; else /bin/cat "#{store}"; fi
      """)

      File.chmod!(Path.join(bin, "xclip"), 0o755)
      put_app_env(:clipboard, :system)
      put_env("WAYLAND_DISPLAY", nil)
      put_env("DISPLAY", ":no-such-display")
      put_env("PATH", bin)
      {:ok, store: store, bin: bin}
    end

    test "copy hands the text to the tool, and paste reads it back", %{store: store} do
      assert Clipboard.copy("héllo\nworld") == :ok
      eventually(fn -> File.read(store) == {:ok, "héllo\nworld"} end)
      assert Clipboard.paste() == {:ok, "héllo\nworld"}
    end

    test "a tool that fails means an empty clipboard", %{store: store} do
      refute File.exists?(store)
      assert Clipboard.paste() == {:error, "clipboard is empty"}
    end

    test "with no display there is no tool to use" do
      put_env("DISPLAY", nil)
      assert {:error, "no clipboard tool found" <> _} = Clipboard.copy("x")
      assert {:error, "no clipboard tool found" <> _} = Clipboard.paste()
    end

    test "with a display but no tool installed, it says so", %{bin: bin} do
      File.rm!(Path.join(bin, "xclip"))
      assert {:error, "no clipboard tool found" <> _} = Clipboard.copy("x")
      assert {:error, "no clipboard tool found" <> _} = Clipboard.paste()
    end

    test "a tool that cannot be run is an error, not a crash", %{bin: bin} do
      # found, since it is executable, but not something the system can run
      File.write!(Path.join(bin, "xclip"), <<0, 1, 2, 3>>)
      assert {:error, message} = Clipboard.paste()
      assert is_binary(message)
    end
  end

  describe "Files" do
    test "read gives the bytes and a stamp; the stamp changes when the file does", %{dir: dir} do
      path = Path.join(dir, "a.txt")
      File.write!(path, "one")
      assert {:ok, "one", %{size: 3} = stamp} = Files.read(path)
      assert Files.stamp(path) == {:ok, stamp}
      File.write!(path, "longer")
      assert {:ok, %{size: 6}} = Files.stamp(path)
    end

    test "what is not a regular file has no stamp", %{dir: dir} do
      assert Files.stamp(dir) == {:error, :eisdir}
      assert Files.stamp("/dev/null") == {:error, :einval}
      assert Files.stamp(Path.join(dir, "missing")) == {:error, :enoent}
      assert Files.read(Path.join(dir, "missing")) == {:error, :enoent}
      assert Files.read(dir) == {:error, :eisdir}
    end

    test "write creates the directories it needs and leaves no temporary file", %{dir: dir} do
      path = Path.join(dir, "deep/er/file.txt")
      assert {:ok, %{size: 5}} = Files.write(path, ["he", "llo"])
      assert File.read!(path) == "hello"
      assert File.ls!(Path.dirname(path)) == ["file.txt"]
    end

    test "write keeps the file's mode", %{dir: dir} do
      path = Path.join(dir, "run.sh")
      File.write!(path, "#!/bin/sh\n")
      File.chmod!(path, 0o750)
      assert {:ok, _} = Files.write(path, "#!/bin/sh\necho\n")
      assert Bitwise.band(File.stat!(path).mode, 0o777) == 0o750
    end

    test "write through a link replaces the target and keeps the link", %{dir: dir} do
      target = Path.join(dir, "real.txt")
      link = Path.join(dir, "link.txt")
      File.write!(target, "old")
      File.ln_s!("real.txt", link)
      assert {:ok, _} = Files.write(link, "new")
      assert File.read!(target) == "new"
      assert File.read_link(link) == {:ok, "real.txt"}
    end

    test "write through a chain of links reaches the last target", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "sub"))
      target = Path.join(dir, "sub/real.txt")
      File.write!(target, "old")
      File.ln_s!("sub/real.txt", Path.join(dir, "one"))
      File.ln_s!("one", Path.join(dir, "two"))
      assert {:ok, _} = Files.write(Path.join(dir, "two"), "new")
      assert File.read!(target) == "new"
      assert File.read_link(Path.join(dir, "two")) == {:ok, "one"}
    end

    test "a write that cannot be made leaves the old file and no litter", %{dir: dir} do
      locked = Path.join(dir, "locked")
      File.mkdir_p!(locked)
      path = Path.join(locked, "a.txt")
      File.write!(path, "old")
      File.chmod!(locked, 0o500)
      assert Files.write(path, "new") == {:error, :eacces}
      assert File.read!(path) == "old"
      assert File.ls!(locked) == ["a.txt"]
    end

    test "errors are put in words" do
      assert Files.explain(:enoent) == "no such file or directory"
      assert Files.explain(:eacces) == "permission denied"
      assert Files.explain(:eisdir) == "is a directory"
      assert Files.explain(:enospc) == "no space left on device"
      assert Files.explain(:erofs) == "read-only file system"
      assert Files.explain(:eexist) == "file already exists"
    end
  end

  describe "Git" do
    test "a directory that is not a repository, or is not there", %{dir: dir} do
      refute Git.repo?(dir)
      refute Git.repo?(Path.join(dir, "missing"))
      assert Git.base(dir) == {:error, "Not a Git repository"}
      assert Git.base(dir, "main") == {:error, "Not a Git repository"}

      assert Git.show(Path.join(dir, "missing"), "HEAD", "a") ==
               {:error, "No such directory: #{dir}/missing"}
    end

    test "a repository with no commits yet", %{dir: dir} do
      git!(dir, ["init", "-q", "-b", "main", "."])
      assert Git.repo?(dir)
      assert Git.base(dir) == {:error, "This repository has no commits yet"}
    end

    test "on the main branch the base is HEAD", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      head = git!(dir, ["rev-parse", "HEAD"])
      assert Git.base(dir) == {:ok, %{sha: head, label: "HEAD"}}
      assert Git.base(dir, nil) == {:ok, %{sha: head, label: "HEAD"}}
    end

    test "with no main or master to compare with, the base is HEAD", %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "one\n")
      git!(dir, ["init", "-q", "-b", "trunk", "."])
      git!(dir, ["add", "-A"])
      git!(dir, ["commit", "-q", "-m", "first"])
      head = git!(dir, ["rev-parse", "HEAD"])
      assert Git.base(dir) == {:ok, %{sha: head, label: "HEAD"}}
    end

    test "on another branch the base is where it left main", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      fork = git!(dir, ["rev-parse", "HEAD"])
      git!(dir, ["checkout", "-q", "-b", "feature"])
      File.write!(Path.join(dir, "a.txt"), "two\n")
      git!(dir, ["commit", "-q", "-am", "second"])
      assert Git.base(dir) == {:ok, %{sha: fork, label: "main"}}
    end

    test "a branch that shares no history with main is compared with its own HEAD", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      git!(dir, ["checkout", "-q", "--orphan", "island"])
      git!(dir, ["commit", "-q", "-m", "alone"])
      head = git!(dir, ["rev-parse", "HEAD"])
      assert Git.base(dir) == {:ok, %{sha: head, label: "HEAD"}}
    end

    test "with a remote, the base is the remote's default branch", %{dir: dir} do
      origin = repo(Path.join(dir, "origin") |> tap(&File.mkdir_p!/1), %{"a.txt" => "one\n"})
      clone = Path.join(dir, "clone")
      git!(dir, ["clone", "-q", origin, clone])
      fork = git!(clone, ["rev-parse", "HEAD"])
      git!(clone, ["checkout", "-q", "-b", "feature"])
      File.write!(Path.join(clone, "a.txt"), "two\n")
      git!(clone, ["commit", "-q", "-am", "second"])
      assert Git.base(clone) == {:ok, %{sha: fork, label: "origin/main"}}
    end

    test "a named base is looked up, and an unknown one is refused", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      head = git!(dir, ["rev-parse", "HEAD"])
      git!(dir, ["tag", "v1"])
      assert Git.base(dir, "v1") == {:ok, %{sha: head, label: "v1"}}
      assert Git.base(dir, "HEAD") == {:ok, %{sha: head, label: "HEAD"}}
      assert Git.base(dir, "nope") == {:error, "Unknown revision: nope"}
    end

    test "changes lists what was modified, added, deleted, renamed and never tracked", %{dir: dir} do
      repo(dir, %{
        "keep.txt" => "same\n",
        "edit.txt" => "one\n",
        "gone.txt" => "bye\n",
        "old_name.txt" => Enum.map_join(1..20, "\n", &"line #{&1}") <> "\n"
      })

      head = git!(dir, ["rev-parse", "HEAD"])
      File.write!(Path.join(dir, "edit.txt"), "two\n")
      File.rm!(Path.join(dir, "gone.txt"))
      git!(dir, ["mv", "old_name.txt", "new_name.txt"])
      File.write!(Path.join(dir, "staged.txt"), "staged\n")
      git!(dir, ["add", "staged.txt"])
      File.write!(Path.join(dir, "loose.txt"), "untracked\n")
      File.write!(Path.join(dir, ".gitignore"), "ignored.txt\n")
      File.write!(Path.join(dir, "ignored.txt"), "never listed\n")

      assert {:ok, changes} = Git.changes(dir, head)

      assert changes == [
               %{status: :added, path: ".gitignore", old_path: nil},
               %{status: :modified, path: "edit.txt", old_path: nil},
               %{status: :deleted, path: "gone.txt", old_path: nil},
               %{status: :added, path: "loose.txt", old_path: nil},
               %{status: :renamed, path: "new_name.txt", old_path: "old_name.txt"},
               %{status: :added, path: "staged.txt", old_path: nil}
             ]
    end

    test "changes against something that is not a commit is an error, in one line", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      assert {:error, message} = Git.changes(dir, "0000000000000000000000000000000000000000")
      assert message =~ "fatal:"
      refute message =~ "\n"
    end

    test "changes outside a repository says so, not a page of git's usage", %{dir: dir} do
      assert Git.changes(dir, "HEAD") == {:error, "Not a Git repository"}
      repo(dir, %{"a.txt" => "one\n"})
      File.rm_rf!(Path.join(dir, ".git"))
      assert Git.changes(dir, "HEAD") == {:error, "Not a Git repository"}
    end

    test "show gives a file as it was, byte for byte", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n\n", "sub/b.txt" => "bee"})
      head = git!(dir, ["rev-parse", "HEAD"])
      File.write!(Path.join(dir, "a.txt"), "changed\n")
      assert Git.show(dir, head, "a.txt") == {:ok, "one\n\n"}
      assert Git.show(dir, head, "sub/b.txt") == {:ok, "bee"}
      assert {:error, _} = Git.show(dir, head, "missing.txt")
    end

    test "without git on the PATH it says so", %{dir: dir} do
      repo(dir, %{"a.txt" => "one\n"})
      put_env("PATH", Path.join(dir, "empty"))
      assert Git.show(dir, "HEAD", "a.txt") == {:error, "git is not installed"}
      refute Git.repo?(dir)
      # the finder falls back to walking the tree
      assert Finder.files(dir) == ["a.txt"]
    end
  end

  describe "Highlight" do
    test "a lexer is chosen by the file's extension" do
      assert {Makeup.Lexers.ElixirLexer, _} = Highlight.lexer("lib/a.ex")
      assert {Makeup.Lexers.ElixirLexer, _} = Highlight.lexer("test/a_test.exs")
      assert Highlight.lexer("a.json") != nil
      assert Highlight.lexer("notes.txt") == nil
      assert Highlight.lexer("Makefile") == nil
      assert Highlight.lexer(nil) == nil
    end

    test "a line is cut into coloured spans" do
      lexer = Highlight.lexer("a.ex")
      spans = Highlight.line(~s(def run, do: "hi" # note), lexer)
      assert {0, 3, :keyword} in spans
      assert {13, 4, :string} in spans
      assert {18, 6, :comment} in spans
      assert Highlight.line("", lexer) == []
    end

    test "module names, attributes, atoms and numbers each have a class" do
      lexer = Highlight.lexer("a.ex")

      classes = fn text ->
        text |> Highlight.line(lexer) |> Enum.map(&elem(&1, 2)) |> Enum.uniq()
      end

      assert :module in classes.("defmodule Shop.Cart do")
      assert :atom in classes.("@moduledoc false")
      assert :atom in classes.("x = :ok")
      assert :number in classes.("x = 42")
      assert :function in classes.("def total(items) do")
      assert :number in classes.("__MODULE__")
    end

    test "a whole text is coloured by line, so a construct across lines is right" do
      lexer = Highlight.lexer("a.ex")
      text = ["x = \"\"\"", "not code: def", "\"\"\"", "def after_it, do: 1"]
      map = Highlight.lines(text, lexer)
      assert [{0, 13, :string}] = map["not code: def"]
      assert {0, 3, :keyword} in map["def after_it, do: 1"]
      # on its own, the middle line would be read as code
      assert {10, 3, :keyword} in Highlight.line("not code: def", lexer)
    end

    test "other languages are coloured too" do
      classes = fn name, text ->
        text |> Highlight.line(Highlight.lexer(name)) |> Enum.map(&elem(&1, 2))
      end

      assert :number in classes.("a.json", ~s({"key": 12}))
      assert :keyword in classes.("a.c", "int main(void) { return 0; }")
      assert :comment in classes.("a.js", "function f() { return 1; } // c")
      assert :string in classes.("a.erl", ~s|start() -> "text".|)
    end

    test "a token of a single character does not cost the line its colours" do
      # the JavaScript lexer gives a one-letter name as a bare codepoint, and
      # the Erlang lexer a one-digit number
      js = Highlight.lexer("a.js")
      assert {0, 3, :keyword} in Highlight.line("var x = 1;", js)
      assert {0, 3, :keyword} in Highlight.line("for (i = 0; i < n; i++) { f(i); }", js)
      erl = Highlight.lexer("a.erl")
      assert {12, 1, :number} in Highlight.line("f(X) -> X + 1.", erl)

      whole = Highlight.lines(["var x = 1;", "function f(a) { return a; }"], js)
      assert {0, 3, :keyword} in whole["var x = 1;"]
      assert {0, 8, :keyword} in whole["function f(a) { return a; }"]
    end

    test "a lexer that raises gives no colours rather than an error" do
      broken = {__MODULE__.BrokenLexer, []}
      assert Highlight.line("anything", broken) == []
      assert Highlight.lines(["anything"], broken) == %{}
    end
  end

  defmodule BrokenLexer do
    def lex(_text, _opts), do: raise("no")
  end

  describe "Finder, outside a repository" do
    test "files walks the tree, honouring ignore files at every level", %{dir: dir} do
      files = %{
        "a.txt" => "",
        "b.log" => "",
        "src/c.ex" => "",
        "src/tmp/d.ex" => "",
        "src/keep.log" => "",
        "build/out.bin" => "",
        ".git/config" => "",
        ".gitignore" => "*.log\n/build/\n",
        "src/.ignore" => "tmp/\n!keep.log\n"
      }

      for {path, content} <- files do
        File.mkdir_p!(Path.dirname(Path.join(dir, path)))
        File.write!(Path.join(dir, path), content)
      end

      File.ln_s!("a.txt", Path.join(dir, "link.txt"))

      assert Finder.files(dir) == [".gitignore", "a.txt", "src/.ignore", "src/c.ex", "src/keep.log"]
    end

    test "a directory that cannot be read is skipped", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "open"))
      File.mkdir_p!(Path.join(dir, "shut"))
      File.write!(Path.join(dir, "open/a.txt"), "")
      File.write!(Path.join(dir, "shut/b.txt"), "")
      File.chmod!(Path.join(dir, "shut"), 0o000)
      assert Finder.files(dir) == ["open/a.txt"]
    end

    test "a directory that is not there has no files", %{dir: dir} do
      assert Finder.files(Path.join(dir, "missing")) == []
    end
  end

  describe "Finder, searching" do
    setup %{dir: dir} do
      File.write!(Path.join(dir, "a.txt"), "one needle\ntwo\nneedle needle\n")
      File.write!(Path.join(dir, "b.txt"), "no match\n")
      File.write!(Path.join(dir, "c.md"), "a needle in markdown\r\nsecond line\r\n")
      File.write!(Path.join(dir, "bin.dat"), <<0, 1, 2, "needle", 0>>)
      :ok
    end

    test "matches are reported by line, with every match on the line", %{dir: dir} do
      result = Finder.search(dir, ~r/needle/)
      assert result.lines == 3
      refute result.truncated

      assert [
               %{rel: "a.txt", hits: hits},
               %{rel: "c.md", hits: [%{line: 0, text: "a needle in markdown"}]}
             ] = result.files

      assert hits == [
               %{line: 0, text: "one needle", matches: [{4, 6}]},
               %{line: 2, text: "needle needle", matches: [{0, 6}, {7, 6}]}
             ]
    end

    test "a glob limits the files searched", %{dir: dir} do
      assert [%{rel: "c.md"}] = Finder.search(dir, ~r/needle/, include: "*.md").files
      assert Finder.search(dir, ~r/needle/, include: "*.none").files == []
    end

    test "a glob with no slash is about the file name, in any directory", %{dir: dir} do
      File.mkdir_p!(Path.join(dir, "lib/deep"))
      File.write!(Path.join(dir, "lib/x.ex"), "needle\n")
      File.write!(Path.join(dir, "lib/deep/y.ex"), "needle\n")
      File.write!(Path.join(dir, "top.ex"), "needle\n")
      found = fn glob -> Enum.map(Finder.search(dir, ~r/needle/, include: glob).files, & &1.rel) end
      assert found.("*.ex") == ["lib/deep/y.ex", "lib/x.ex", "top.ex"]
      # with a slash it is a path from the root
      assert found.("lib/*.ex") == ["lib/x.ex"]
      assert found.("lib/**/*.ex") == ["lib/deep/y.ex", "lib/x.ex"]
      assert found.("**/y.ex") == ["lib/deep/y.ex"]
      assert found.("x.ex") == ["lib/x.ex"]
    end

    test "the limit counts lines, and says when it cut the results short", %{dir: dir} do
      result = Finder.search(dir, ~r/needle/, limit: 2)
      assert result.lines == 2
      assert result.truncated
      assert [%{rel: "a.txt", hits: [_, _]}] = result.files

      result = Finder.search(dir, ~r/needle/, limit: 1)
      assert result.truncated
      assert [%{rel: "a.txt", hits: [%{line: 0}]}] = result.files
    end

    test "text given for a path is searched instead of the file", %{dir: dir} do
      overrides = %{
        Path.join(dir, "b.txt") => "now it has a needle",
        Path.join(dir, "new.txt") => "needle in a file that is not on disk",
        "/elsewhere/x.txt" => "needle outside the project"
      }

      result = Finder.search(dir, ~r/needle/, overrides: overrides)
      assert Enum.map(result.files, & &1.rel) == ["a.txt", "b.txt", "c.md", "new.txt"]
    end

    test "columns are counted in characters, not bytes" do
      assert Finder.hits("héllo wörld", ~r/wörld/u) == [
               %{line: 0, text: "héllo wörld", matches: [{6, 5}]}
             ]

      assert Finder.hits("a\r\nb needle", ~r/needle/) == [
               %{line: 1, text: "b needle", matches: [{2, 6}]}
             ]

      assert Finder.hits("", ~r/x/) == []
    end
  end
end
