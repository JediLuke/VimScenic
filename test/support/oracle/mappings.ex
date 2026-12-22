defmodule VimScenic.Oracle.Mappings do
  @moduledoc """
  A script of mappings, options and typing, run in the real Neovim
  (`nvim/2`) and in VimScenic's core (`ours/2`), with the state each ends in
  in the same shape: the lines, the cursor, the mode and the last error.

  The steps:

    * `{:map, mode, lhs, rhs}` or `{:map, mode, lhs, rhs, opts}`: `mode` is
      one of `VimScenic.Core.Maps`, `rhs` the keys (`""` for `<Nop>`), and
      `opts` may say `remap: false` (`:noremap`), `nowait: true` and
      `buffer: true`;
    * `{:set, option, value}`;
    * `{:type, keys}`: keys typed faster than they are read, all waiting at
      once;
    * `:pause`: nothing is typed for longer than `'timeoutlen'`.

  Neither side sleeps. Neovim is given a short `'timeoutlen'` and asked a
  question it answers only once it has stopped waiting for the rest of a
  mapping; the core is told that the time has passed. So a script must not
  type in two steps what is meant to be typed quickly: one `{:type, ...}`
  between pauses.
  """

  alias VimScenic.{Oracle, Parity, Sim}

  @letters %{
    normal: "n",
    visual: "x",
    select: "s",
    operator: "o",
    insert: "i",
    cmdline: "c",
    lang: "l"
  }

  @state """
  local pos = vim.fn.getcursorcharpos()
  return {
    lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
    cursor = { pos[2] - 1, pos[3] - 1 },
    mode = vim.api.nvim_get_mode().mode,
    errmsg = vim.v.errmsg,
  }
  """

  @spec nvim(String.t(), [term]) :: map
  def nvim(fixture, steps) do
    {lines, {l, c}} = Oracle.fixture(fixture)

    setup =
      {:lua,
       """
       local lines, cur = ...
       vim.o.timeoutlen = 20
       vim.o.showmode = false
       vim.o.wrap = false
       vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
       vim.fn.setcursorcharpos(cur[1], cur[2])
       """, [lines, [l + 1, c + 1]]}

    raw = Oracle.script([setup] ++ Enum.map(steps, &step/1) ++ [{:lua, @state}])
    [line, col] = raw["cursor"]
    %{lines: raw["lines"], cursor: {line, col}, mode: raw["mode"], error: error(raw["errmsg"])}
  end

  defp step({:map, mode, lhs, rhs}), do: step({:map, mode, lhs, rhs, []})

  defp step({:map, mode, lhs, rhs, opts}) do
    command = @letters[mode] <> if(Keyword.get(opts, :remap, true), do: "map", else: "noremap")

    args =
      if(opts[:buffer], do: "<buffer>", else: "") <> if(opts[:nowait], do: "<nowait>", else: "")

    rhs = if rhs == "", do: "<Nop>", else: rhs
    {:ex, Enum.join([command, args, bar(lhs), bar(rhs)] |> Enum.reject(&(&1 == "")), " ")}
  end

  defp step({:set, name, true}), do: {:ex, "set #{name}"}
  defp step({:set, name, false}), do: {:ex, "set no#{name}"}

  defp step({:set, name, value}),
    do: {:ex, "set #{name}=#{String.replace(to_string(value), ~r/[ |\\\\]/, "\\\\\\0")}"}

  defp step({:type, keys}), do: {:input, keys}
  # (answered only when Neovim is no longer waiting for the rest of a mapping)
  defp step(:pause), do: {:lua, "return 1"}

  # a bar would end the command
  defp bar(keys), do: String.replace(keys, "|", "<Bar>")

  defp error(""), do: nil
  defp error(message), do: message

  @spec ours(String.t(), [term]) :: map
  def ours(fixture, steps) do
    sim =
      Enum.reduce(steps, Sim.start(Oracle.fixture(fixture), options: options()), fn
        {:map, mode, lhs, rhs}, sim ->
          Sim.map(sim, mode, lhs, {:keys, rhs}, remap: true)

        {:map, mode, lhs, rhs, opts}, sim ->
          Sim.map(sim, mode, lhs, {:keys, rhs}, Keyword.merge([remap: true], opts))

        {:set, name, value}, sim ->
          Sim.set(sim, name, value)

        {:type, keys}, sim ->
          Sim.type(sim, keys)

        :pause, sim ->
          Sim.pause(sim)
      end)

    Map.take(Parity.state(sim), [:lines, :cursor, :mode, :error])
  end

  # the buffer's options as Neovim has them when nothing is set
  defp options, do: Map.new(Oracle.defaults(), fn {name, value} -> {to_string(name), value} end)

  @doc "The fields in which the two differ, each `{field, Neovim's, VimScenic's}`."
  @spec differences(String.t(), [term]) :: [{atom, term, term}]
  def differences(fixture, steps) do
    theirs = nvim(fixture, steps)
    ours = ours(fixture, steps)

    for field <- [:lines, :cursor, :mode, :error],
        same?(field, theirs[field], ours[field]) == false do
      {field, theirs[field], ours[field]}
    end
  end

  # an error is compared by its number: what failed, not how it is worded
  defp same?(:error, theirs, ours), do: number(theirs) == number(ours)
  defp same?(_field, theirs, ours), do: theirs == ours

  defp number(nil), do: nil
  defp number(message), do: Regex.run(~r/^E\d+/, message) |> List.wrap() |> List.first()
end
