defmodule VimScenic.GrammarSpex do
  @moduledoc """
  The Vim grammar, typed into the real window.

  `VimScenic.TestHelpers.Grammar` is a table of some two hundred cases: a
  text, keys, the text expected. The unit tests run it against the
  interpreter and the buffer with no process in sight. This runs the very
  same table through everything else: the driver, the root scene, the
  workspace, a document process, a frame, a pane. A case that passes there
  and fails here has been lost, doubled or reordered on the way.

  Each case is checked twice. The document's text and cursor are read
  through the semantic layer; then, where the text has no tabs, the rows the
  pane drew and the cell the caret was drawn in must say the same thing.
  """
  use SexySpex

  alias VimScenic.TestHelpers.{Grammar, Project, Window}

  setup_all do
    {:ok, _} = Application.ensure_all_started(:vim_scenic)
    :ok
  end

  setup do
    on_exit(&Project.remove_all/0)
    :ok
  end

  # Run cases and return those that failed, so one run reports all of them.
  defp failures(cases) do
    Enum.flat_map(cases, fn {name, before, keys, expected} ->
      Window.start_marked(before)
      Window.keys(keys <> "<Esc>")

      try do
        Window.await_marked(1, expected, 1_500)
        screen_agrees!(expected)
        []
      rescue
        error -> [{name, keys, Exception.message(error)}]
      end
    end)
  end

  # What was drawn must match the document: the rows are its lines and the
  # caret is on the cursor's cell.
  defp screen_agrees!(expected) do
    unless String.contains?(expected, "\t") do
      lines = expected |> String.replace("|", "", global: false) |> String.split("\n")
      row = Enum.find_index(String.split(expected, "\n"), &String.contains?(&1, "|"))
      [before | _] = expected |> String.split("\n") |> Enum.at(row) |> String.split("|", parts: 2)

      Window.await_all_rows(1, lines, 1_500)
      Window.await_cursor(1, {row, String.length(before)}, 1_500)
    end
  end

  defp report([]), do: :ok

  defp report(failed) do
    flunk(
      "#{length(failed)} grammar cases differ in the window:\n\n" <>
        Enum.map_join(failed, "\n\n", fn {name, keys, why} -> "#{name} (#{keys})\n#{why}" end)
    )
  end

  defp slice(part, of) do
    cases = Grammar.cases()
    size = ceil(length(cases) / of)
    Enum.slice(cases, (part - 1) * size, size)
  end

  spex "The grammar table through the window",
    description: "Every case of the shared table, typed as keys" do
    scenario "the table is the one the unit tests use, and it is not small" do
      given_ "the shared table", context do
        {:ok, Map.put(context, :cases, Grammar.cases())}
      end

      then_ "it holds well over a hundred cases with unique names", context do
        names = Enum.map(context.cases, &elem(&1, 0))
        assert length(names) > 150
        assert names == Enum.uniq(names)
        {:ok, context}
      end
    end

    scenario "the first quarter of the table" do
      given_ "a real window", context do
        {:ok, context}
      end

      then_ "every case ends with the expected text, cursor and screen", context do
        1 |> slice(4) |> failures() |> report()
        {:ok, context}
      end
    end

    scenario "the second quarter" do
      given_ "a real window", context do
        {:ok, context}
      end

      then_ "every case ends with the expected text, cursor and screen", context do
        2 |> slice(4) |> failures() |> report()
        {:ok, context}
      end
    end

    scenario "the third quarter" do
      given_ "a real window", context do
        {:ok, context}
      end

      then_ "every case ends with the expected text, cursor and screen", context do
        3 |> slice(4) |> failures() |> report()
        {:ok, context}
      end
    end

    scenario "the last quarter" do
      given_ "a real window", context do
        {:ok, context}
      end

      then_ "every case ends with the expected text, cursor and screen", context do
        4 |> slice(4) |> failures() |> report()
        {:ok, context}
      end
    end
  end
end
