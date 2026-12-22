defmodule VimScenic.Oracle.EventsTest do
  @moduledoc """
  The events VimScenic announces, and the order it announces them in,
  against the real Neovim: the same keys are typed into both, and after
  each step what each announced is compared (`VimScenic.Oracle.Events`).
  """
  use VimScenic.EditorCase

  alias VimScenic.Core.Events, as: Table
  alias VimScenic.Oracle
  alias VimScenic.Oracle.Events

  @moduletag :oracle
  @moduletag options: %{}
  @moduletag files: %{"a.txt" => "one two\nthree four\nfive six\n", "b.txt" => "bee\n"}

  describe "the names" do
    test "are Neovim's, each standing for the event it stands for there" do
      theirs =
        Oracle.lua("""
        local out = {}
        local group = vim.api.nvim_create_augroup("names", { clear = true })
        for _, name in ipairs(vim.fn.getcompletion("", "event")) do
          vim.api.nvim_create_autocmd(name, { group = group, pattern = "*", command = "" })
          out[name] = vim.api.nvim_get_autocmds({ group = group })[1].event
          vim.api.nvim_clear_autocmds({ group = group })
        end
        return out
        """)

      assert Enum.sort(Map.keys(theirs)) == Table.names()
      assert for({name, event} <- theirs, Table.canonical(name) != event, do: name) == []
    end

    test "every event VimScenic fires is one of them" do
      assert Table.fired() -- Table.all() == []
    end
  end

  # Each scenario is typed into a Neovim started in a copy of the test's
  # directory, and into the editor under test.
  defp compare(steps, %{dir: dir}) do
    copy = dir <> "_nvim"
    File.cp_r!(dir, copy)
    on_exit(fn -> File.rm_rf!(copy) end)

    theirs = Events.nvim(steps, copy)
    ours = Events.ours(steps)

    for {step, theirs, ours} <- Enum.zip([steps, theirs, ours]) do
      assert {step, ours} == {step, theirs}
    end
  end

  describe "the order of events" do
    test "for opening a file, editing it, writing it, splitting the window and closing it",
         context do
      compare(
        [":edit a.txt<CR>", "j", "x", "ia<Esc>", "yy", ":w<CR>", ":split<CR>", ":close<CR>"],
        context
      )
    end

    test "for operators, Insert mode, undo and Visual mode", context do
      compare(
        [":edit a.txt<CR>", "dw", "dd", "ox<Esc>", "cwy<Esc>", "u", "<C-r>", "p", "rz", "~"] ++
          [
            "vjd",
            "V<Esc>",
            "vV<Esc>",
            "d<Esc>",
            ">>",
            ".",
            "\"ayy",
            "\"_dd",
            "A<BS><Esc>",
            "i<Esc>"
          ],
        context
      )
    end

    test "for going from buffer to buffer and from window to window", context do
      compare(
        [
          ":edit a.txt<CR>",
          ":edit b.txt<CR>",
          ":b a.txt<CR>",
          ":split b.txt<CR>",
          "<C-w>w",
          "<C-w>w"
        ] ++
          [
            ":close<CR>",
            ":vsplit<CR>",
            "<C-w>w",
            ":q<CR>",
            ":edit nosuch.txt<CR>",
            ":b a.txt<CR>"
          ],
        context
      )
    end

    test "for new buffers and new windows", context do
      compare([":edit a.txt<CR>", ":new<CR>", "<C-w>w", ":enew<CR>", ":vnew<CR>"], context)
    end

    test "for the command line, searching, options and the directory", context do
      compare(
        [
          ":<Esc>",
          ":ab<BS><Esc>",
          ":<BS>",
          "/two<CR>",
          "?one<Esc>",
          ":set ts=4<CR>",
          ":setlocal sw=3<CR>"
        ] ++
          [":setglobal sw=5<CR>", ":set et<CR>", ":set ts?<CR>", ":set ts=0<CR>", ":cd ..<CR>"],
        context
      )
    end

    test "for deleting a buffer that is shown, when there is another", context do
      # (a buffer that is not shown: see the events test on :bdelete, which
      # is Vim's :bwipeout until step 3.2)
      [open_a, open_b, delete] =
        steps = [":edit a.txt<CR>", ":edit b.txt<CR>", ":bdelete<CR>"]

      copy = context.dir <> "_nvim"
      File.cp_r!(context.dir, copy)
      on_exit(fn -> File.rm_rf!(copy) end)
      [their_a, their_b, theirs] = Events.nvim(steps, copy)
      [our_a, our_b, ours] = Events.ours(steps)
      assert {open_a, our_a} == {open_a, their_a}
      assert {open_b, our_b} == {open_b, their_b}
      # the one event more: the buffer does not stay behind unlisted
      assert {delete, ours -- ["BufWipeout 2 b.txt"]} == {delete, theirs}
      assert "BufWipeout 2 b.txt" in ours
    end
  end
end
