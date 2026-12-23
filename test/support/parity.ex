defmodule VimScenic.Parity do
  @moduledoc """
  VimScenic's own core, asked the question `VimScenic.Oracle` asks Neovim.

      Parity.run("|one two", "dw") == Oracle.run("|one two", "dw")

  `run/3` loads the fixture into a `Core.Buffer`, feeds the keys through
  `Core.Vim` (by way of `VimScenic.Sim`) and returns the state in the
  oracle's shape. `compare/3` runs both and reports the fields that differ,
  and `assert_parity/3` is that as an assertion.

  The fields compared are the text, the cursor, the mode and the registers.
  `:top` (the first line shown) is compared when a case asks for it with
  `fields: [:top]`: how far a window scrolls is its own subject (steps 1.7
  and 4.1).
  """

  import ExUnit.Assertions

  alias VimScenic.{Oracle, Sim}

  @fields [:lines, :cursor, :mode, :registers, :marks, :jumps, :changes]

  @doc "Load the fixture into VimScenic's core, type `keys`, and read the state back."
  @spec run(String.t() | {[String.t()], {non_neg_integer, non_neg_integer}}, String.t(), keyword) ::
          map
  def run(fixture, keys, opts \\ []) do
    set = Keyword.merge(Oracle.defaults(), opts[:set] || [])

    # both editors are given the same values, by the options' own names
    options =
      for {name, value} <- set, into: %{} do
        name = to_string(name)

        unless Enum.any?(VimScenic.Core.Options.built(), &(&1.name == name)),
          do: raise("VimScenic has not built '#{name}' yet")

        {name, value}
      end

    sim =
      fixture
      |> Oracle.fixture()
      |> Sim.start(rows: opts[:rows] || 20, cols: opts[:cols] || 80, options: options)
      |> Sim.keys(keys)

    sim |> state(opts[:registers], opts[:marks] || []) |> Map.merge(lists(sim, opts[:lists]))
  end

  # The jump list and the change list, as the oracle reads Neovim's: each
  # place `{line, column}`, the column no further than its line reaches.
  defp lists(_sim, falsy) when falsy in [nil, false], do: %{jumps: nil, changes: nil}

  defp lists(sim, true) do
    lines = String.split(Sim.text(sim), "\n")

    # (a place on a line that is no longer there is read at column 0)
    place = fn {l, c} ->
      {l, min(c, lines |> Enum.at(l, "") |> String.length())}
    end

    {jumps, at} = VimScenic.Core.Buffer.jumplist(sim.buf, Sim.view_id())
    {changes, change} = VimScenic.Core.Buffer.changelist(sim.buf, Sim.view_id())

    %{
      jumps: {Enum.map(jumps, &place.(&1.at)), at},
      changes: {Enum.map(changes, place), change}
    }
  end

  @doc "The state of a `VimScenic.Sim` in the oracle's shape, with the registers named (all, unless said)."
  @spec state(Sim.t(), [String.t()] | nil, [String.t()]) :: map
  def state(%Sim{} = sim, names \\ nil, marked \\ []) do
    registers = VimScenic.Core.Registers.to_map(sim.registers)
    names = names || Map.keys(registers)
    lines = String.split(Sim.text(sim), "\n")

    %{
      lines: String.split(Sim.text(sim), "\n"),
      cursor: Sim.cursor(sim),
      mode: mode(sim.vim),
      top: Sim.view(sim).top,
      registers: for(name <- names, reg = registers[name], into: %{}, do: {name, register(reg)}),
      marks: marks(sim, marked, lines),
      error: List.first(sim.errors)
    }
  end

  # The marks named that are set, read as Neovim's getcharpos() reads them:
  # a mark below the last line is measured against the last line, and a
  # column past the end of the line is brought into it.
  defp marks(sim, names, lines) do
    all = VimScenic.Core.Buffer.marks(sim.buf, Sim.view_id())

    for name <- names, {l, c} <- [all[name]], into: %{} do
      length = lines |> Enum.at(min(l, length(lines) - 1)) |> String.length()
      {name, {l, VimScenic.Core.Marks.shown(c, length)}}
    end
  end

  # Neovim's own names for the modes: `mode(1)`.
  defp mode(%{mode: :normal} = vim) do
    if VimScenic.Core.Vim.label(vim) == "O-PENDING", do: "no", else: "n"
  end

  defp mode(vim), do: VimScenic.Core.Vim.mode_name(vim)

  defp register(%{text: text, linewise: true}), do: {String.split(text, "\n"), :line}

  # (Vim keeps a block's width as one less than its cells, and says the cells)
  defp register(%{text: text, block: width}) when is_integer(width),
    do: {String.split(text, "\n"), {:block, width + 1}}

  defp register(%{text: text}), do: {String.split(text, "\n"), :char}

  @doc """
  Run a case in both editors. `:same`, or `{:differ, fields}` with each
  differing field as `{field, ours, neovims}`.

  `opts[:incomparable]` is a test of Neovim's ending for one that is not to
  be compared (see `VimScenic.Oracle.Generated`): such a case is `:same`.
  """
  def compare(fixture, keys, opts \\ []) do
    ours = run(fixture, keys, opts)
    theirs = Oracle.run(fixture, keys, opts)
    fields = @fields ++ (opts[:fields] || [])
    incomparable = opts[:incomparable] || fn _ -> false end

    case for f <- fields, ours[f] != theirs[f], do: {f, ours[f], theirs[f]} do
      [] -> :same
      differing -> if incomparable.(theirs), do: :same, else: {:differ, differing}
    end
  end

  @doc "Fail unless VimScenic and Neovim end in the same state."
  def assert_parity(fixture, keys, opts \\ []) do
    case compare(fixture, keys, opts) do
      :same -> :ok
      {:differ, fields} -> flunk(report(fixture, keys, fields))
    end
  end

  @doc false
  def report(fixture, keys, fields) do
    {lines, cursor} = Oracle.fixture(fixture)

    differences =
      Enum.map_join(fields, "\n", fn {field, ours, theirs} ->
        "  #{field}\n    VimScenic: #{inspect(ours)}\n    Neovim:    #{inspect(theirs)}"
      end)

    """
    VimScenic and Neovim differ.
      text:   #{inspect(lines)}
      cursor: #{inspect(cursor)}
      keys:   #{keys}
    #{differences}
    """
  end
end
