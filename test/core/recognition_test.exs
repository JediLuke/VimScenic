defmodule VimScenic.Core.RecognitionTest do
  @moduledoc """
  Every key command of Vim's, typed at the interpreter: one the parity
  tables say VimScenic has is taken as a command, and one they say it has
  not is answered "not in this version" and is never read as something
  else or dropped without a word.

  The keys are `VimScenic.Core.Vim.Table` (Neovim's key indexes); the
  statuses are `scripts/parity/have.json`, where a row left out is a
  command that is not built.
  """
  use ExUnit.Case, async: true

  alias VimScenic.Core.{Keymap, Vim}
  alias VimScenic.Core.Vim.Table

  @have_path Path.expand("../../scripts/parity/have.json", __DIR__)
  @external_resource @have_path
  @status (for row <- @have_path |> File.read!() |> JSON.decode!() |> Map.fetch!("rows"),
               into: %{} do
             {{row["section"], row["tag"], row["key"]}, row["status"]}
           end)

  # Keys VimScenic gives a meaning of its own, where a desktop's convention
  # and Vim's differ. Each is a decision, written down here and in the
  # tables, and not a key that was overlooked.
  @own %{
    {"insert", "i_CTRL-SHIFT-V"} => "pastes the clipboard, as desktop programs have it"
  }

  # Rows that cannot be told from another by typing the keys alone.
  @untold %{
    {"normal", "q", "q"} => "`q` that ends a recording is the `q` that begins one",
    {"visual", "v_<BS>", "<BS>"} =>
      "in the index for what it does in Select mode; in Visual mode it is a motion",
    {"visual", "v_CTRL-H", "CTRL-H"} => "as <BS>"
  }

  # What is typed to reach the mode a key belongs to. The command line is
  # given a history and some text with the cursor inside it, so that every
  # key that moves or recalls has something to act on.
  @enter %{
    normal: [],
    visual: ["v"],
    insert: ["i"],
    cmdline: [":", "1", "<CR>", ":", "a", "b", "<Left>"],
    operator: ["d"],
    object: ["d"]
  }

  # Commands that repeat, and so need something to repeat.
  @first %{"," => ["f", "x"], ";" => ["f", "x"], "." => ["x"]}

  # What is typed after a key that takes something.
  @follows %{nil => [], :char => ["x"], :char2 => ["x", "y"], :motion => ["w"]}

  defp feed(keys) do
    ctx = %{keymaps: [Keymap.default()]}

    Enum.reduce(keys, {Vim.new(), []}, fn key, {st, acc} ->
      {st, cmds} = Vim.feed(st, key, ctx)
      # whoever runs the commands says they applied; a change is then what `.` repeats
      {if(cmds == [], do: st, else: Vim.succeeded(st)), acc ++ cmds}
    end)
  end

  # :unsupported when the interpreter says the key is not built, :taken when
  # it made a command of it or is waiting for more, :ignored when it did
  # nothing at all.
  defp answer(entry) do
    enter = Map.get(@first, entry.tag, []) ++ @enter[entry.mode]
    before = feed(enter)
    {st, cmds} = feed(enter ++ entry.keys ++ @follows[entry.arg])
    new = cmds -- elem(before, 1)

    cond do
      Enum.any?(new, &match?({:unsupported, _}, &1)) -> :unsupported
      new != [] or st != elem(before, 0) -> :taken
      true -> :ignored
    end
  end

  defp status(entry) do
    if is_map_key(@untold, {entry.section, entry.tag, entry.key}),
      do: "untold",
      else: Map.get(@status, {entry.section, entry.tag, entry.key}, "missing")
  end

  test "a key the tables say is built is taken as a command" do
    wrong =
      for entry <- Table.all(),
          status(entry) in ["have", "partial"],
          answer(entry) != :taken,
          do: {entry.section, entry.tag, entry.shown, answer(entry)}

    assert wrong == []
  end

  test "a key the tables say is not built says so, and is nothing else" do
    wrong =
      for entry <- Table.all(),
          status(entry) in ["missing", "stub"],
          not is_map_key(@own, {entry.section, entry.tag}),
          answer(entry) != :unsupported,
          do: {entry.section, entry.tag, entry.shown, answer(entry)}

    assert wrong == []
  end

  test "the keys with a meaning of their own are rows of the tables, and do something" do
    for {{section, tag}, _why} <- @own do
      entry = Enum.find(Table.all(), &(&1.section == section and &1.tag == tag))
      assert entry, "#{section} #{tag} is not a key of Vim's"
      assert answer(entry) == :taken
    end
  end

  test "every row of the tables that names a key is a key of Vim's" do
    known = MapSet.new(Table.all(), &{&1.section, &1.tag, &1.key})
    sections = MapSet.new(Table.all(), & &1.section)

    unknown =
      for {{section, tag, key}, _} <- @status,
          section in sections,
          {section, tag, key} not in known,
          # the mouse is not sent to the interpreter as keys
          not (tag =~ ~r/Mouse|ScrollWheel/),
          do: {section, tag, key}

    assert Enum.sort(unknown) == Enum.sort(skipped_rows())
  end

  # Rows of have.json for index entries the key table leaves out on purpose
  # (see SKIP in scripts/parity/key_table.py): rows that stand for a table
  # given entry by entry elsewhere, a key again with a count, and what is
  # typed on the command line after `/`.
  defp skipped_rows do
    [
      {"cmdline_edit", "c_wildchar", "'wildchar'"},
      {"normal", "/<CR>", "/<CR>"},
      {"normal", "?<CR>", "?<CR>"},
      {"normal", "CTRL-W", "CTRL-W {char}"},
      {"normal", "N%", "{count}%"},
      {"normal", "N:", "{count}:"},
      {"normal", "N<Del>", "{count}<Del>"},
      {"normal", "[", "[{char}"},
      {"normal", "]", "]{char}"},
      {"normal", "g", "g{char}"},
      {"normal", "z", "z{char}"},
      # `~` as an operator, which it is only when 'tildeop' is set
      {"normal", "~", "~{motion}"},
      {"z", "zN<CR>", "z{height}<CR>"}
    ] ++ for(digit <- 1..9, do: {"normal", "count", "#{digit}"})
  end

  describe "a key that is not built" do
    test "takes what it takes in Vim, so that nothing after it is misread" do
      # an operator takes its motion: `gqap` is not `a` and a typed `p`
      assert {%{mode: :normal}, [{:unsupported, "gq is"}]} = feed(~w(g q a p))
      assert {%{mode: :normal}, [{:unsupported, "gq is"}]} = feed(~w(g q q))
      assert {%{mode: :normal}, [{:unsupported, "= is"}]} = feed(~w(= =))
      assert {%{mode: :normal}, [{:unsupported, "= is"}]} = feed(~w(= 2 j))
      # a key that takes a character takes it: `grx` is not `x`
      assert {%{mode: :normal, keys: []}, [{:unsupported, "gr is"}]} = feed(~w(g r x))
      # `]f` is not `f` waiting for a character
      assert {%{keys: []}, [{:unsupported, "]f is"}]} = feed(~w(] f))
    end

    test "is answered after an operator too" do
      assert {%{mode: :normal}, [{:unsupported, "( is"}]} = feed(~w[d (])
      assert {%{mode: :normal}, [{:unsupported, "]] is"}]} = feed(~w(d ] ]))
      assert {%{mode: :normal}, [{:unsupported, "as is"}]} = feed(~w(d a s))
      assert {%{mode: :normal}, [{:unsupported, "do is"}]} = feed(~w(d o))
      # a command that is built and is no motion calls the operator off
      assert {%{mode: :normal, keys: []}, [{:buf, :beep, nil}]} = feed(~w(d x))
    end

    test "in Visual mode leaves the selection as it was" do
      assert {%{mode: :visual}, [_begin, {:unsupported, "gq is"}]} = feed(~w(v g q))
      assert {%{mode: :visual}, [_begin, {:unsupported, "as is"}]} = feed(~w(v a s))
    end

    test "in Insert mode is not typed, and neither is what it takes" do
      assert {%{mode: :insert}, [_begin, {:unsupported, "CTRL-V is"}]} = feed(["i", "<C-v>", "x"])

      assert {%{mode: :insert}, [_begin, {:unsupported, "CTRL-X CTRL-F is"}]} =
               feed(["i", "<C-x>", "<C-f>"])

      assert {%{mode: :insert}, [_begin, {:unsupported, "CTRL-G u is"}]} = feed(["i", "<C-g>", "u"])
      # a key that turns out to begin nothing is dropped; the next is itself
      assert {%{mode: :insert}, [_begin, {:buf, {:insert_text, "a"}, nil}]} =
               feed(["i", "<C-x>", "a"])
    end

    test "a key Vim has no command for is a command that failed, and nothing else" do
      # (the buffer is told: what one failed command leaves for the next is
      # cleared, and the rest of a mapping is dropped)
      assert {%{mode: :normal, keys: []}, [{:buf, :beep, nil}]} = feed(["<F5>"])
      assert {%{mode: :normal, keys: []}, [{:buf, :beep, nil}]} = feed(["]", "x"])
      assert {%{mode: :insert}, [_begin]} = feed(["i", "<F5>"])
    end
  end
end
