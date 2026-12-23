defmodule VimScenic.Oracle.Generated do
  @moduledoc """
  Runs generated cases in both editors and keeps what it finds.

  `check/2` runs a kind of key sequence (see `VimScenic.Oracle.Generator`)
  over random texts, in as many processes as there are cores, until one
  finds a case where VimScenic and Neovim end in different states. That
  case is shrunk to the smallest that still differs.

  `save/3` writes such a case to `test/oracle/regressions/` with Neovim's
  answer in it. From then on `test/oracle/regressions_test.exs` runs it on
  every `mix test`, with no Neovim needed.

  The number of cases is `ORACLE_RUNS` (200 for each kind unless set); the
  parity plan's bar for a step is 10,000.
  """

  alias VimScenic.Oracle
  alias VimScenic.Oracle.Generator
  alias VimScenic.Parity

  @dir Path.expand("../../oracle/regressions", __DIR__)

  @doc "Where saved cases live."
  def dir, do: @dir

  @doc """
  The marks read back and compared after every generated case: the two the
  generator sets, and those Vim keeps itself.
  """
  def marks, do: ~w(a b [ ] < > ' . ^)

  # (After an undo of what a register did, `[` and `]` can be a line from
  # Vim's when the register typed line breaks: Vim keeps its lines for undo
  # in more pieces than are counted here. Written down with step 1.4, and
  # left out of what the generated macros compare; ORACLE_ALL_MARKS=1 puts
  # them back, for the step that takes that on.)
  def marks(:macros) do
    if System.get_env("ORACLE_ALL_MARKS"), do: marks(), else: marks() -- ["[", "]"]
  end

  def marks(_kind), do: marks()

  @doc "How many cases a kind is given."
  def runs do
    case System.get_env("ORACLE_RUNS") do
      nil -> 200
      n -> String.to_integer(n)
    end
  end

  @doc """
  Run `runs` generated cases of `kind`. `:ok`, or `{:differ, fixture, keys,
  fields}` for the smallest case found that differs.
  """
  def check(kind, opts \\ []) do
    runs = opts[:runs] || runs()
    seed = opts[:seed] || ExUnit.configuration()[:seed] || 0
    workers = min(System.schedulers_online(), max(div(runs, 20), 1))
    each = div(runs + workers - 1, workers)
    # 'expandtab', so that a shift makes no tabs either: see `Generator.fixture/1`
    opts = Keyword.put_new(opts, :set, expandtab: not Keyword.get(opts, :tabs, false))
    # the marks that are compared after every case, and the jump list and
    # the change list
    opts = opts |> Keyword.put_new(:marks, marks(kind)) |> Keyword.put_new(:lists, true)
    generator = StreamData.tuple({Generator.fixture(opts), Generator.keys(kind)})

    1..workers
    |> Task.async_stream(
      fn worker ->
        StreamData.check_all(
          generator,
          [initial_seed: {seed, worker, 0}, max_runs: each, max_shrinking_steps: 150],
          fn {fixture, keys} ->
            case compare(fixture, keys, opts) do
              :same -> {:ok, nil}
              {:differ, fields} -> {:error, {fixture, keys, fields}}
            end
          end
        )
      end,
      max_concurrency: workers,
      timeout: :infinity,
      ordered: false
    )
    |> Enum.flat_map(fn
      {:ok, {:ok, _}} -> []
      {:ok, {:error, %{shrunk_failure: failure}}} -> [failure]
    end)
    |> case do
      [] -> :ok
      failures -> {:differ, Enum.uniq(failures)}
    end
  end

  # Neovim can end in Normal mode with the cursor after the last character
  # of a line: deleting a Visual selection that is nothing but the end of
  # the last line leaves it there. No key is meant to leave that behind and
  # VimScenic does not; an ending like it is not compared
  # (docs/parity/phase-1-grammar.md, "Differences found on the way").
  defp beyond_line?(%{mode: "n", lines: lines, cursor: {l, c}}),
    do: c > 0 and c >= String.length(Enum.at(lines, l) || "")

  defp beyond_line?(_), do: false

  # A case in which either editor falls over, or does not come back, is a
  # case that differs. (One that did not come back is given a second, longer
  # try first: with every core busy starting Neovims, ten seconds can pass
  # for a case that takes a twentieth of one alone.)
  defp compare(fixture, keys, opts, limit \\ 10_000) do
    task =
      Task.async(fn ->
        try do
          Parity.compare(
            fixture,
            keys,
            [incomparable: &beyond_line?/1] ++
              Keyword.take(opts, [:set, :fields, :rows, :cols, :marks, :lists])
          )
        rescue
          error -> {:differ, [{:raised, Exception.message(error), nil}]}
        end
      end)

    case Task.yield(task, limit) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _ when limit < 30_000 -> compare(fixture, keys, opts, 30_000)
      _ -> {:differ, [{:hung, "no answer in 30 s, at the second try", nil}]}
    end
  end

  @doc "Write a differing case, with Neovim's answer, where the regression test finds it."
  def save(fixture, keys, opts \\ []) do
    {lines, cursor} = Oracle.fixture(fixture)
    opts = opts |> Keyword.put_new(:marks, marks()) |> Keyword.put_new(:lists, true)
    expected = Oracle.run({lines, cursor}, keys, opts)

    record = %{
      fixture: {lines, cursor},
      keys: keys,
      opts: Keyword.take(opts, [:set, :fields, :rows, :cols, :marks, :lists]),
      expected:
        Map.take(expected, [:lines, :cursor, :mode, :registers, :marks, :jumps, :changes, :top]),
      neovim: Oracle.version()
    }

    File.mkdir_p!(@dir)
    name = "case_" <> Integer.to_string(:erlang.phash2({lines, cursor, keys}), 36) <> ".exs"
    path = Path.join(@dir, name)
    File.write!(path, inspect(record, pretty: true, limit: :infinity) <> "\n")
    path
  end

  @doc "Every saved case, as `{path, record}`."
  def saved do
    for path <- Path.wildcard(Path.join(@dir, "*.exs")) do
      {record, _} = Code.eval_file(path)
      {path, record}
    end
  end
end
