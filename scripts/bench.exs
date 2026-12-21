# Typing latency on large files, without a window.
#
#   MIX_ENV=test mix run scripts/bench.exs
#
# Each figure is the time for one key to be interpreted, applied to the
# document and published as a frame to every pane showing it, measured from
# the caller. Drawing is not included (see test/gui/window_test.exs for that).
alias VimScenic.API

Application.put_env(:vim_scenic, :on_quit, :ignore)
dir = Path.join(System.tmp_dir!(), "vsc_bench_#{System.unique_integer([:positive])}")
File.mkdir_p!(dir)

line = fn i -> "line #{i}: the quick brown fox jumps over the lazy dog #{rem(i * 7, 1000)} and keeps on going" end

for {name, bytes} <- [{"1 MiB", 1_048_576}, {"10 MiB", 10_485_760}, {"100 MiB", 104_857_600}] do
  lines = div(bytes, 80)
  path = Path.join(dir, "big.txt")
  File.write!(path, Enum.map_join(1..lines, "\n", line))

  for panes <- [1, 4] do
    API.reset(root: dir, size: {200, 60})
    {open_us, _} = :timer.tc(fn -> API.ex("e big.txt") end)
    if panes == 4, do: Enum.each(["vs", "sp", "sp"], &API.ex/1)
    API.keys("#{div(lines, 2)}G")

    measure = fn label, setup, keys ->
      API.keys(setup)
      for _ <- 1..20, do: API.keys(keys)

      times =
        for _ <- 1..300 do
          {us, _} = :timer.tc(fn -> API.keys(keys) end)
          us
        end
        |> Enum.sort()

      pct = fn p -> Enum.at(times, round(p * (length(times) - 1))) end
      IO.puts("  #{String.pad_trailing(label, 22)} p50 #{String.pad_leading(to_string(pct.(0.5)), 6)} µs   p95 #{String.pad_leading(to_string(pct.(0.95)), 6)} µs   p99 #{String.pad_leading(to_string(pct.(0.99)), 6)} µs")
      API.keys("<Esc>")
    end

    IO.puts("#{name}, #{lines} lines, #{panes} pane(s)   (opened in #{div(open_us, 1000)} ms)")
    measure.("type a character", "i", "x")
    measure.("move down (j)", "", "j")
    measure.("delete a line (dd)", "", "dd")
    measure.("open a line (o<Esc>)", "", "o<Esc>")
    measure.("undo (u)", "", "u")
    {save_us, _} = :timer.tc(fn -> API.ex("w") end)
    IO.puts("  save                   #{div(save_us, 1000)} ms")
  end
end

File.rm_rf!(dir)
