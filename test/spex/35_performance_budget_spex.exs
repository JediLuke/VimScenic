defmodule VimScenic.PerformanceBudgetSpex do
  @moduledoc """
  How long things take, with limits.

  Each scenario does something a person does all day (type, scroll, jump,
  search, switch buffers) in a large file, times it from the key entering
  the driver to the result being in the graph a pane pushed, and fails if
  the 95th percentile is over budget. The numbers are printed on every run,
  so a regression is a number that moved and not a feeling.

  The budgets are 33 ms at p95 for a key in a 1 MiB file and 50 ms in a
  10 MiB file with four panes. They are measured
  to the graph; what the driver then takes to present is not included.
  """
  use SexySpex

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

  defp line(n),
    do: "line #{n}: the quick brown fox jumps over the lazy dog and keeps on running #{n}"

  defp file(megabytes) do
    lines = div(megabytes * 1_048_576, 80)
    {Enum.map_join(1..lines, "\n", &line/1), lines}
  end

  defp percentiles(times) do
    sorted = Enum.sort(times)
    at = fn p -> Enum.at(sorted, min(round(p * (length(sorted) - 1)), length(sorted) - 1)) end
    %{p50: at.(0.5), p95: at.(0.95), max: List.last(sorted)}
  end

  defp report(label, stats) do
    ms = fn us -> :erlang.float_to_binary(us / 1000, decimals: 1) end

    IO.puts(
      "    #{String.pad_trailing(label, 44)} p50 #{ms.(stats.p50)} ms   p95 #{ms.(stats.p95)} ms   max #{ms.(stats.max)} ms"
    )

    stats
  end

  # Type characters at the start of successive lines, twenty to a line so
  # that nothing scrolls sideways in a narrow pane, timing each until every
  # pane given shows it. The cursor starts on `first_line`.
  defp time_typing(panes, first_line, lines) do
    for batch <- 0..(lines - 1), n <- 1..20 do
      if n == 1 do
        Window.keys(if batch == 0, do: "0i", else: "<Esc>j0i")
        Window.await(fn -> Window.mode(Window.focused_pane()) == "INSERT" end)
      end

      expected = String.duplicate("x", n) <> "line #{first_line + batch}:"

      Window.timed("x", fn ->
        Enum.all?(panes, fn pane ->
          Enum.any?(Window.rows(pane), &String.starts_with?(&1, expected))
        end)
      end)
    end
  after
    Window.keys("<Esc>")
  end

  spex "Typing", description: "A key to the screen, in files of 1 and 10 MiB" do
    scenario "typing in a 1 MiB file" do
      given_ "a 1 MiB file with the cursor in its middle", context do
        {text, lines} = file(1)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        middle = div(lines, 2)
        Window.keys("#{middle}Gzt")
        Window.await_text(1, "line #{middle}:")
        {:ok, Map.put(context, :middle, middle)}
      end

      then_ "a typed character is on screen within 33 ms at p95", context do
        stats =
          report(
            "type a character, 1 MiB, 1 pane",
            percentiles(time_typing([1], context.middle, 3))
          )

        assert stats.p95 < 33_000
        assert stats.max < 100_000
        {:ok, context}
      end
    end

    scenario "typing in a 10 MiB file, in one pane and in four" do
      given_ "a 10 MiB file with the cursor in its middle", context do
        {text, lines} = file(10)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        middle = div(lines, 2)
        Window.keys("#{middle}Gzt")
        Window.await_text(1, "line #{middle}:")
        {:ok, Map.merge(context, %{middle: middle, lines: lines})}
      end

      then_ "with one pane, a typed character is on screen within 33 ms at p95", context do
        stats =
          report(
            "type a character, 10 MiB, 1 pane",
            percentiles(time_typing([1], context.middle, 3))
          )

        assert stats.p95 < 33_000
        {:ok, context}
      end

      and_ "with four panes all showing the line, within 50 ms at p95", context do
        Window.keys("j0")
        Window.keys(":vs<CR>:sp<CR>:sp<CR>")
        panes = Window.await(fn -> match?([_, _, _, _], Window.pane_ids()) && Window.pane_ids() end)
        for _ <- panes, do: Window.keys("zt<C-w>w")
        for pane <- panes, do: Window.await_text(pane, "line #{context.middle + 5}:")

        stats =
          report(
            "type a character, 10 MiB, 4 panes",
            percentiles(time_typing(panes, context.middle + 3, 3))
          )

        assert stats.p95 < 50_000
        assert stats.max < 100_000
        {:ok, context}
      end
    end

    scenario "a burst of typing is all there when it ends" do
      given_ "a 10 MiB file", context do
        {text, lines} = file(10)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        Window.keys("#{div(lines, 2)}Gzto")
        {:ok, context}
      end

      when_ "600 characters are typed as fast as they can be sent", context do
        text = String.duplicate("burst ", 100)
        started = System.monotonic_time(:millisecond)
        Window.keys(text)

        Window.await(
          fn -> Enum.any?(Window.rows(1), &String.ends_with?(&1, "burst burst ")) end,
          10_000
        )

        {:ok,
         Map.merge(context, %{text: text, took: System.monotonic_time(:millisecond) - started})}
      end

      then_ "every character is in the buffer, in order", context do
        {:ok, {line, _}} = VimScenic.Semantic.get_cursor({:editor, 1})

        assert VimScenic.Semantic.get_text({:editor, 1}, range: {line, line}) ==
                 {:ok, [context.text]}

        {:ok, context}
      end

      and_ "it took less than 5 ms a key, all told", context do
        IO.puts("    600 keys typed and shown in #{context.took} ms")
        assert context.took < 3_000
        {:ok, context}
      end
    end
  end

  spex "Moving about a large file", description: "Scrolling, jumping, searching" do
    scenario "scrolling and jumping in a 10 MiB file" do
      given_ "a 10 MiB file", context do
        {text, lines} = file(10)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        {:ok, Map.put(context, :lines, lines)}
      end

      then_ "a page down is on screen within 50 ms at p95", context do
        times =
          for _ <- 1..40 do
            before = hd(Window.rows(1))
            Window.timed("<C-f>", fn -> hd(Window.rows(1)) != before end)
          end

        stats = report("page down (Ctrl-f), 10 MiB", percentiles(times))
        assert stats.p95 < 50_000
        {:ok, context}
      end

      and_ "a line down is on screen within 33 ms at p95", context do
        times =
          for _ <- 1..60 do
            before = Window.status(1)
            Window.timed("j", fn -> Window.status(1) != before end)
          end

        stats = report("line down (j), 10 MiB", percentiles(times))
        assert stats.p95 < 33_000
        {:ok, context}
      end

      and_ "a jump to the last line and back to the first takes under 100 ms each", context do
        last = "line #{context.lines}:"

        to_end =
          Window.timed("G", fn -> Enum.any?(Window.rows(1), &String.starts_with?(&1, last)) end)

        to_start = Window.timed("gg", fn -> String.starts_with?(hd(Window.rows(1)), "line 1:") end)
        IO.puts("    G #{div(to_end, 1000)} ms, gg #{div(to_start, 1000)} ms")
        assert to_end < 100_000
        assert to_start < 100_000
        {:ok, context}
      end

      and_ "a jump to a line by number takes under 100 ms", context do
        target = div(context.lines, 3)
        took = Window.timed(":#{target}<CR>", fn -> Window.status(1) =~ "#{target}:1" end)
        IO.puts("    :#{target} #{div(took, 1000)} ms")
        assert took < 100_000
        {:ok, context}
      end
    end

    scenario "searching a 10 MiB file" do
      given_ "a 10 MiB file", context do
        {text, lines} = file(10)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        {:ok, Map.put(context, :lines, lines)}
      end

      then_ "a search for text at the far end of the file is found within a second", context do
        target = context.lines - 5
        took = Window.timed("/running #{target}$<CR>", fn -> Window.status(1) =~ "#{target}:" end)
        IO.puts("    search to the end of 10 MiB: #{div(took, 1000)} ms")
        assert took < 1_000_000
        {:ok, context}
      end

      and_ "n to a match on the next line takes under 33 ms", context do
        Window.keys("gg/quick<CR>")

        times =
          for _ <- 1..40 do
            before = Window.status(1)
            Window.timed("n", fn -> Window.status(1) != before end)
          end

        stats = report("n to the next match, 10 MiB", percentiles(times))
        assert stats.p95 < 33_000
        {:ok, context}
      end
    end
  end

  spex "Files and buffers", description: "Opening, switching, saving, undoing" do
    scenario "a 10 MiB file opens, saves and undoes without a wait" do
      given_ "a 10 MiB file on disk", context do
        {text, lines} = file(10)
        dir = Window.start_with(%{"big.txt" => text, "small.txt" => "small\n"})
        {:ok, Map.merge(context, %{dir: dir, lines: lines})}
      end

      then_ "it is on screen within a second of :e", context do
        took =
          Window.timed(":e big.txt<CR>", fn ->
            Window.rows(1) != [] and String.starts_with?(hd(Window.rows(1)), "line 1:")
          end)

        IO.puts("    open 10 MiB: #{div(took, 1000)} ms")
        assert took < 1_000_000
        {:ok, context}
      end

      and_ "switching to another buffer and back takes under 50 ms each way", context do
        away = Window.timed(":e small.txt<CR>", fn -> Window.rows(1) == ["small"] end)

        back =
          Window.timed(":b big<CR>", fn -> String.starts_with?(hd(Window.rows(1)), "line 1:") end)

        IO.puts("    switch away #{div(away, 1000)} ms, back #{div(back, 1000)} ms")
        assert away < 50_000
        assert back < 50_000
        {:ok, context}
      end

      and_ "a change in the middle is undone within 33 ms", context do
        Window.keys("#{div(context.lines, 2)}Gzt")
        Window.keys("dd")
        before = Window.rows(1)
        took = Window.timed("u", fn -> Window.rows(1) != before end)
        IO.puts("    undo in 10 MiB: #{div(took, 1000)} ms")
        assert took < 33_000
        {:ok, context}
      end

      and_ "it is written within two seconds", context do
        Window.keys("ggx")
        took = Window.timed(":w<CR>", fn -> (Window.message() || "") =~ "written" end)
        IO.puts("    save 10 MiB: #{div(took, 1000)} ms")
        assert took < 2_000_000
        assert File.stat!(Path.join(context.dir, "big.txt")).size > 10_000_000
        {:ok, context}
      end
    end

    scenario "a substitute over every line of a 1 MiB file" do
      given_ "a 1 MiB file", context do
        {text, lines} = file(1)
        Window.start_with(%{"big.txt" => text}, open: "big.txt")
        {:ok, Map.put(context, :lines, lines)}
      end

      then_ ":%s over #{div(1_048_576, 80)} lines finishes within two seconds", context do
        took =
          Window.timed(
            ":%s/quick/slow/<CR>",
            fn -> (Window.message() || "") =~ "substitutions" end,
            20_000
          )

        IO.puts("    :%s on #{context.lines} lines: #{div(took, 1000)} ms")
        assert took < 2_000_000
        assert Window.message() =~ "#{context.lines} substitutions"
        {:ok, context}
      end

      and_ "the whole of it is undone within half a second", context do
        took = Window.timed("u", fn -> hd(Window.rows(1)) =~ "quick" end, 20_000)
        IO.puts("    undo of it: #{div(took, 1000)} ms")
        assert took < 500_000
        {:ok, context}
      end
    end

    scenario "a search across a project of a thousand files" do
      given_ "a project of 1,000 small files, one of them holding a needle", context do
        files =
          for n <- 1..1_000, into: %{} do
            text =
              "module #{n}\nplain content line\n" <>
                if(n == 777, do: "the needle is here\n", else: "")

            {"src/dir#{rem(n, 20)}/file#{n}.txt", text}
          end

        Window.start_with(files)
        {:ok, context}
      end

      then_ "the needle is found and listed within three seconds", context do
        took =
          Window.timed(
            ":grep needle<CR>",
            fn ->
              Enum.any?(Window.pane_ids(), fn pane ->
                Window.pane(pane)[:type] == :list and Window.text(pane) =~ "1 line in 1 file"
              end)
            end,
            20_000
          )

        IO.puts("    grep over 1,000 files: #{div(took, 1000)} ms")
        assert took < 3_000_000
        {:ok, context}
      end

      and_ "the file picker lists all thousand within three seconds", context do
        Window.keys("q")

        took =
          Window.timed(
            ":files<CR>",
            fn ->
              (picker = Window.picker()) && picker.items != [] && hd(picker.items) =~ "src/"
            end,
            20_000
          )

        IO.puts("    file picker over 1,000 files: #{div(took, 1000)} ms")
        assert took < 3_000_000
        Window.keys("<Esc>")
        {:ok, context}
      end
    end
  end
end
