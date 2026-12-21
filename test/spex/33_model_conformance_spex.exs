defmodule VimScenic.ModelConformanceSpex do
  @moduledoc """
  The editor against an independent model of itself.

  `VimScenic.TestHelpers.Model` is a second, small implementation of the
  editing rules, written from the rules and sharing no code with the
  editor. This spex makes up sequences of commands at random, types each
  sequence into the real window as keys, applies the same sequence to the
  model, and after every few commands requires that the two agree: on the
  text, on the cursor, and on what the pane has drawn.

  Nothing in the pipeline can lose, double, reorder or misdirect a key
  without the two worlds coming apart: not the driver, the root scene, the
  workspace, the interpreter, the document, the frame or the pane.

  Every run prints its seed. To replay one exactly:

      SPEX_SEED=12345 scripts/spex test/spex/33_model_conformance_spex.exs
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Model, Project, Window}

  @moduletag timeout: 600_000

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  @runs 12
  @batches 10
  @batch 6
  @letters ~w(a b c d e f g h)

  defp seed do
    case System.get_env("SPEX_SEED") do
      nil -> :erlang.phash2({System.os_time(), self()}, 1_000_000)
      given -> String.to_integer(given)
    end
  end

  # One command for the model's mode, weighted so that documents grow and
  # every command comes up.
  defp random_op(%Model{mode: :insert}) do
    case :rand.uniform(100) do
      n when n <= 46 -> {:type, Enum.random(@letters)}
      n when n <= 58 -> {:type, " "}
      n when n <= 68 -> :enter
      n when n <= 76 -> :backspace
      n when n <= 80 -> :delete
      n when n <= 92 -> Enum.random([:left, :right, :up, :down, :home, :end])
      _ -> :escape
    end
  end

  defp random_op(%Model{mode: :normal}) do
    case :rand.uniform(100) do
      n when n <= 45 -> Enum.random([:i, :a, :I, :A, :o, :O])
      n when n <= 78 -> Enum.random([:h, :j, :k, :l, :zero, :dollar])
      _ -> Enum.random([:x, :D, :dd])
    end
  end

  defp expected(%Model{lines: lines, line: line, col: col}) do
    lines
    |> List.update_at(line, fn text ->
      {before, rest} = String.split_at(text, col)
      before <> "|" <> rest
    end)
    |> Enum.join("\n")
  end

  # The two worlds agree on the document, and the pane has drawn it.
  defp agree!(model, seed, history, pane \\ 1) do
    want = expected(model)
    shape = if model.mode == :insert, do: :bar, else: :block
    caret = %{row: model.line, col: model.col, shape: shape}
    mode = if model.mode == :insert, do: "INSERT", else: "NORMAL"

    agreed? = fn ->
      Window.marked(pane) == want and Window.rows(pane) == model.lines and
        Window.cursor(pane) == caret and
        Window.mode(pane) == mode and Window.status(pane) =~ "#{model.line + 1}:#{model.col + 1}"
    end

    try do
      Window.await(agreed?, 2_000)
    rescue
      _ ->
        flunk("""
        The editor and the model disagree.

        seed: #{seed}   (replay with SPEX_SEED=#{seed})
        keys: #{history |> Enum.reverse() |> Enum.map_join("", &Model.keys/1)}

        the model, #{mode}, cursor at |:
        #{indent(want)}

        the editor's document:
        #{indent(Window.marked(pane))}

        the pane drew, with its caret at #{inspect(Window.cursor(pane))} (the model: #{inspect(caret)}):
        #{indent(Enum.join(Window.rows(pane), "\n"))}

        status line: #{Window.status(pane)}
        """)
    end
  end

  defp indent(text), do: text |> String.split("\n") |> Enum.map_join("\n", &("    ‹" <> &1 <> "›"))

  # One run: a fresh buffer, batches of random commands, a check after each.
  defp run(seed) do
    :rand.seed(:exsss, {seed, seed + 1, seed + 2})
    Window.start_with(%{})

    Enum.reduce(1..@batches, {Model.new(""), []}, fn _, {model, history} ->
      {model, ops} =
        Enum.reduce(1..@batch, {model, []}, fn _, {model, ops} ->
          op = random_op(model)
          {Model.apply(model, op), [op | ops]}
        end)

      Window.keys(ops |> Enum.reverse() |> Enum.map_join("", &Model.keys/1))
      history = ops ++ history
      agree!(model, seed, history)
      {model, history}
    end)
  end

  spex "The editor and the model agree",
    description: "Random commands, typed into the window and applied to the model" do
    scenario "the model itself behaves on a known sequence" do
      given_ "a hand-written sequence with a known result", context do
        ops = [
          :i,
          {:type, "a"},
          {:type, "b"},
          :enter,
          {:type, "c"},
          :escape,
          :k,
          :dollar,
          :x,
          :o,
          {:type, "z"},
          :escape
        ]

        {:ok, Map.put(context, :model, Enum.reduce(ops, Model.new(""), &Model.apply(&2, &1)))}
      end

      then_ "the model ends where a reader of the rules would say", context do
        assert Model.text(context.model) == "a\nz\nc"
        assert Model.cursor(context.model) == {1, 0}
        assert context.model.mode == :normal
        {:ok, context}
      end
    end

    scenario "#{@runs} random sessions of #{@batches * @batch} commands each" do
      given_ "a seed", context do
        seed = seed()
        IO.puts("\n    model conformance seed: #{seed}")
        {:ok, Map.put(context, :seed, seed)}
      end

      then_ "after every #{@batch} commands the window and the model agree", context do
        for n <- 0..(@runs - 1), do: run(context.seed + n * 1_000)
        {:ok, context}
      end
    end

    scenario "the same commands in a pane beside another pane on the same buffer" do
      given_ "one buffer in two panes, and a seed", context do
        seed = seed() + 500
        :rand.seed(:exsss, {seed, seed + 1, seed + 2})
        Window.start_with(%{})
        Window.keys(":vs<CR>")

        [first, second] =
          Window.await(fn -> match?([_, _], Window.pane_ids()) && Window.pane_ids() end)

        {:ok, Map.merge(context, %{seed: seed, first: first, second: second})}
      end

      when_ "sixty random commands are typed in the focused pane", context do
        {model, history} =
          Enum.reduce(1..60, {Model.new(""), []}, fn _, {model, history} ->
            op = random_op(model)
            {Model.apply(model, op), [op | history]}
          end)

        Window.keys(history |> Enum.reverse() |> Enum.map_join("", &Model.keys/1))
        {:ok, Map.merge(context, %{model: model, history: history})}
      end

      then_ "the focused pane agrees with the model, caret included", context do
        agree!(context.model, context.seed, context.history, context.second)
        {:ok, context}
      end

      and_ "the other pane shows the same text, from its first line", context do
        Window.await(fn -> Window.rows(context.first) == context.model.lines end, 3_000, fn ->
          """
          seed #{context.seed}; keys: #{context.history |> Enum.reverse() |> Enum.map_join("", &Model.keys/1)}
          the document:
          #{indent(Enum.join(context.model.lines, "\n"))}
          the pane beside the one typed in drew lines #{inspect(Window.lines_shown(context.first))}:
          #{indent(Enum.join(Window.rows(context.first), "\n"))}
          its status line: #{Window.status(context.first)}
          """
        end)

        {:ok, context}
      end
    end
  end

  spex "Undo and redo are inverses", description: "For any sequence of edits" do
    scenario "undoing everything gives the first text back; redoing everything gives the last" do
      given_ "a starting text, and random edits made to it", context do
        seed = seed() + 900
        :rand.seed(:exsss, {seed, seed + 1, seed + 2})
        start = "first line\n  second line\nthird"
        Window.start_marked("|" <> start)

        {model, history} =
          Enum.reduce(1..80, {Model.new(start), []}, fn _, {model, history} ->
            op = random_op(model)
            {Model.apply(model, op), [op | history]}
          end)

        # end in normal mode, so the last insert is a finished change
        {model, history} =
          if model.mode == :insert,
            do: {Model.apply(model, :escape), [:escape | history]},
            else: {model, history}

        Window.keys(history |> Enum.reverse() |> Enum.map_join("", &Model.keys/1))
        agree!(model, seed, history)
        {:ok, Map.merge(context, %{seed: seed, start: start, model: model})}
      end

      when_ "u is pressed more times than there were changes", context do
        Window.keys(String.duplicate("u", 90))
        {:ok, context}
      end

      then_ "the buffer is the starting text, and is no longer marked modified", context do
        Window.await_all_rows(1, String.split(context.start, "\n"), 3_000)

        Window.await(fn -> not Window.pane(1).modified end, 2_000, fn ->
          "seed #{context.seed}: still marked modified"
        end)

        {:ok, context}
      end

      and_ "Ctrl-r pressed as often gives the edited text back", context do
        Window.keys(String.duplicate("<C-r>", 90))
        Window.await_all_rows(1, context.model.lines, 3_000)
        {:ok, context}
      end

      and_ "and undoing it all once more gives the start again", context do
        Window.keys(String.duplicate("u", 90))
        Window.await_all_rows(1, String.split(context.start, "\n"), 3_000)
        {:ok, context}
      end
    end
  end
end
