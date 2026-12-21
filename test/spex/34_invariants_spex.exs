defmodule VimScenic.InvariantsSpex do
  @moduledoc """
  Whatever is typed, some things are always true.

  The model conformance spex checks that a small set of commands does
  exactly the right thing. This one checks that a large set does nothing
  wrong. Commands are drawn at random from most of the grammar (motions,
  operators, text objects, selections, searches, substitutes, undo) and
  typed into the window; between bursts, the editor must still be sane:

    * it is in normal mode once Escape has been pressed, with nothing open
    * the cursor is on a line that exists and a column that line has
    * the pane has drawn consecutive lines, each as the document has it
    * the caret is drawn on the cursor's own line and column
    * the status line gives the cursor's position
    * no process logged an error (a crash anywhere fails the spex)

  and at the end, undoing everything gives back the text it started with.

  Every run prints its seed; `SPEX_SEED=n` replays it.
  """
  use SexySpex

  alias VimScenic.Semantic
  alias VimScenic.TestHelpers.{Project, Window}

  @moduletag timeout: 600_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @text """
  defmodule Shop.Cart do
    @moduledoc "A cart of items (each with a price and a quantity)."

    def total(items) do
      Enum.reduce(items, 0, fn item, acc -> acc + price_of(item) end)
    end

    defp price_of(%{price: price, qty: qty}), do: price * qty

    def empty?(items), do: items == []

    def add(items, item) do
      [item | items]
    end

    def remove(items, name) do
      Enum.reject(items, fn item -> item.name == name end)
    end

    # the names of everything in the cart, sorted
    def names(items) do
      items
      |> Enum.map(& &1.name)
      |> Enum.sort()
    end
  end
  """

  @commands [
              # motions
              ~w(h j k l w b e W B E 0 ^ $ gg G { } % H M L + - 3j 2k 2w 3b 4l fa te Fo ; , 5G 12G),
              # scrolling
              ~w(<C-d> <C-u> <C-e> <C-y> <C-f> <C-b> zz zt zb),
              # edits
              ~w(x X dw db de dd D J ~ rz >> <lt><lt> yyp yiwP ddp guiw gUiw g~~ dap dip di( da" ci(X<Esc> 2dd 3x d$ d0 dG dgg yy p P xp),
              [
                "cwzed<Esc>",
                "ciwnew<Esc>",
                "ccfresh line<Esc>",
                "ofoo bar<Esc>",
                "Oabove this<Esc>",
                "ihey <Esc>"
              ],
              [
                "A at the end<Esc>",
                "I  <Esc>",
                "a<CR>split<Esc>",
                "i<BS><BS><Esc>",
                "A<CR><CR>gap<Esc>",
                "Sreplaced<Esc>"
              ],
              # selections
              [
                "vjd",
                "viwy",
                "Vjy",
                "v$y",
                "vex",
                "Vd",
                "vip>",
                "vjJ",
                "viwU",
                "v3ly",
                "Vjj<lt>",
                "vi(d",
                "v<Esc>",
                "V<Esc>"
              ],
              # undo, redo, repeat
              ~w(u u u <C-r> . 2. 3u),
              # searching
              [
                "/item<CR>",
                "/def<CR>",
                "?end<CR>",
                "/zzzz<CR>",
                "n",
                "n",
                "N",
                "*",
                "#",
                ":noh<CR>",
                "d/end<CR>"
              ],
              # the command line
              [
                ":s/e/E/<CR>",
                ":%s/item/thing/g<CR>",
                ":3<CR>",
                ":$<CR>",
                ":1,3s/a/A/<CR>",
                ":s/zzzz/y/<CR>",
                ":<Esc>",
                "/<Esc>"
              ],
              # nonsense that must do no harm
              [
                "<Esc>",
                "<Esc><Esc>",
                "dz",
                "gz",
                "<F9>",
                "ma",
                "qa",
                "999j",
                "999l",
                "0x0x",
                "10000G"
              ]
            ]
            |> List.flatten()

  defp seed do
    case System.get_env("SPEX_SEED") do
      nil -> :erlang.phash2({System.os_time(), self(), :invariants}, 1_000_000)
      given -> String.to_integer(given)
    end
  end

  defp document(pane) do
    id = {:editor, pane}
    %{lines: count} = Semantic.node(id)
    {:ok, lines} = Semantic.get_text(id, range: {1, count})
    {:ok, cursor} = Semantic.get_cursor(id)
    {lines, cursor}
  end

  # How many cells of text fit across a pane.
  defp text_columns(pane) do
    {x, _, cell_w, _} = Window.cell_rect(pane, 0, 0)
    %{left: left, width: width} = Window.bounds(pane)
    floor((left + width - x) / cell_w + 0.01)
  end

  # What a pane should have drawn of the document's lines, given how far it
  # is scrolled sideways: a line longer than the pane is clipped.
  defp drawn?(pane, lines, shown, scroll) do
    columns = text_columns(pane)

    Enum.zip(Window.rows(pane), shown)
    |> Enum.all?(fn {row, line} ->
      rest = String.slice(Enum.at(lines, line - 1), scroll..-1//1)
      # the pane may give its last column to the divider beside it
      row == String.slice(rest, 0, columns) or row == String.slice(rest, 0, columns - 1)
    end)
  end

  # What must hold between bursts. Returns nil, or what was wrong.
  defp wrong(pane) do
    {lines, {line, col}} = document(pane)
    shown = Window.lines_shown(pane)
    rows = Window.rows(pane)
    caret = Window.cursor(pane)
    text = Enum.at(lines, line - 1)
    # the text has no tabs, so the sideways scroll is how far the caret's
    # cell is from the cursor's column
    scroll = if caret, do: col - 1 - caret.col, else: 0

    cond do
      Window.mode(pane) != "NORMAL" ->
        "the mode is #{inspect(Window.mode(pane))} after Escape"

      Window.cmdline() != nil or Window.picker() != nil ->
        "something is still open: #{inspect(Window.cmdline() || Window.picker())}"

      lines == [] ->
        "the document has no lines"

      line < 1 or line > length(lines) ->
        "the cursor is on line #{line} of #{length(lines)}"

      col < 1 or col > max(String.length(text), 1) ->
        "the cursor is at column #{col} of a line #{String.length(text)} long: #{inspect(text)}"

      shown == [] or Enum.any?(shown, &is_nil/1) or length(shown) != length(rows) ->
        "the pane drew lines #{inspect(shown)} in #{length(rows)} rows"

      shown != Enum.to_list(hd(shown)..List.last(shown)) ->
        "the rows are not consecutive lines: #{inspect(shown)}"

      line not in shown ->
        "the cursor's line #{line} is not on screen (#{hd(shown)}..#{List.last(shown)})"

      caret == nil or caret.shape != :block ->
        "the caret is #{inspect(caret)}"

      Enum.at(shown, caret.row) != line ->
        "the caret is drawn on row #{caret.row}, which shows line #{Enum.at(shown, caret.row)}, but the cursor is on line #{line}"

      scroll < 0 or caret.col >= text_columns(pane) ->
        "the caret is drawn at column #{caret.col} of #{text_columns(pane)}; the cursor is at column #{col}"

      not drawn?(pane, lines, shown, scroll) ->
        "the rows drawn are not lines #{hd(shown)}..#{List.last(shown)} of the document from column #{scroll + 1}:\n" <>
          Enum.join(rows, "\n") <>
          "\n-- the document has --\n" <> Enum.join(Enum.map(shown, &Enum.at(lines, &1 - 1)), "\n")

      not (Window.status(pane) =~ "#{line}:#{col}") ->
        "the status line says #{inspect(Window.status(pane))}, the cursor is at #{line}:#{col}"

      Window.pane(pane).lines != length(lines) ->
        "the pane says #{Window.pane(pane).lines} lines, the document has #{length(lines)}"

      true ->
        nil
    end
  end

  defp check!(pane, seed, typed) do
    Window.keys("<Esc><Esc>")

    try do
      Window.await(fn -> wrong(pane) == nil end, 2_000)
    rescue
      _ ->
        flunk("""
        An invariant does not hold.

        seed: #{seed}   (replay with SPEX_SEED=#{seed})
        typed: #{typed |> Enum.reverse() |> Enum.join(" ")}

        #{wrong(pane)}
        """)
    end
  end

  defp session(seed, bursts, per_burst, pane \\ 1) do
    :rand.seed(:exsss, {seed, seed + 7, seed + 13})

    Enum.reduce(1..bursts, [], fn _, typed ->
      keys = for _ <- 1..per_burst, do: Enum.random(@commands)
      Enum.each(keys, &Window.keys/1)
      typed = Enum.reverse(keys) ++ typed
      check!(pane, seed, typed)
      typed
    end)
  end

  spex "Invariants under random commands", description: "Most of the grammar, at random" do
    scenario "the vocabulary is broad" do
      given_ "the commands this spex draws from", context do
        {:ok, Map.put(context, :commands, @commands)}
      end

      then_ "there are well over a hundred, without repeats that would skew the draw much",
            context do
        assert length(context.commands) > 130
        assert length(Enum.uniq(context.commands)) > 120
        {:ok, context}
      end
    end

    scenario "eight sessions of 150 random commands in one pane" do
      given_ "a seed", context do
        seed = seed()
        IO.puts("\n    invariants seed: #{seed}")
        {:ok, Map.put(context, :seed, seed)}
      end

      then_ "every invariant holds after every burst of ten", context do
        for n <- 0..7 do
          Window.start_with(%{"cart.ex" => @text}, open: "cart.ex")
          session(context.seed + n * 101, 15, 10)
        end

        {:ok, context}
      end
    end

    scenario "the same in a short, narrow window, where everything scrolls" do
      given_ "a small window and a seed", context do
        seed = seed() + 5_000
        Window.start_with(%{"cart.ex" => @text}, open: "cart.ex")
        Window.resize({700, 260})
        {:ok, Map.put(context, :seed, seed)}
      end

      then_ "every invariant holds after every burst", context do
        session(context.seed, 20, 10)
        Window.resize(Window.default_size())
        {:ok, context}
      end
    end

    scenario "with a second pane on the same buffer, both panes stay coherent" do
      given_ "one buffer in two panes, and a seed", context do
        seed = seed() + 9_000
        Window.start_with(%{"cart.ex" => @text}, open: "cart.ex")
        Window.keys(":vs<CR>")

        [first, second] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        Window.keys("<C-w>h")
        Window.await(fn -> Window.focused_pane() == first end)
        Window.keys("12G")
        Window.keys("<C-w>l")
        Window.await(fn -> Window.focused_pane() == second end)
        {:ok, Map.merge(context, %{seed: seed, first: first, second: second})}
      end

      when_ "150 random commands are typed in one of them", context do
        typed = session(context.seed, 15, 10, context.second)
        {:ok, Map.put(context, :typed, typed)}
      end

      then_ "the other pane has drawn consecutive lines of the same document", context do
        {lines, _} = document(context.second)

        Window.await(
          fn ->
            shown = Window.lines_shown(context.first)

            shown != [] and Enum.all?(shown, &is_integer/1) and
              shown == Enum.to_list(hd(shown)..List.last(shown)) and
              Enum.any?(0..200, &drawn?(context.first, lines, shown, &1))
          end,
          3_000,
          fn ->
            "seed #{context.seed}: the other pane drew lines #{inspect(Window.lines_shown(context.first))}:\n" <>
              Enum.join(Window.rows(context.first), "\n")
          end
        )

        {:ok, context}
      end

      and_ "its own cursor is on a line and column that exist", context do
        {lines, _} = document(context.second)
        {:ok, {line, col}} = Semantic.get_cursor({:editor, context.first})
        assert line in 1..length(lines)
        assert col in 1..max(String.length(Enum.at(lines, line - 1)), 1)
        {:ok, context}
      end
    end
  end

  spex "Undo is a way back", description: "From anywhere the random commands led" do
    scenario "after 200 random commands, undoing everything restores the file" do
      given_ "a file and a seed", context do
        seed = seed() + 20_000
        dir = Window.start_with(%{"cart.ex" => @text}, open: "cart.ex")
        typed = session(seed, 20, 10)
        {:ok, Map.merge(context, %{seed: seed, dir: dir, typed: typed})}
      end

      when_ "u is pressed many more times than there were changes", context do
        for _ <- 1..12, do: Window.keys(String.duplicate("u", 40))
        Window.keys("<Esc>")
        {:ok, context}
      end

      then_ "the buffer is the file's text again", context do
        {lines, _} = document(1)
        want = String.split(String.trim_trailing(@text, "\n"), "\n")

        assert lines == want, """
        seed #{context.seed}: undo did not restore the text.
        typed: #{context.typed |> Enum.reverse() |> Enum.join(" ")}
        """

        {:ok, context}
      end

      and_ "and it is no longer marked as modified", context do
        Window.await(fn -> not Window.pane(1).modified end)
        {:ok, context}
      end

      and_ "the file on disk was never written", context do
        assert Project.read(context.dir, "cart.ex") == @text
        {:ok, context}
      end
    end
  end
end
