defmodule VimScenic.Oracle.RegexTest do
  @moduledoc """
  Patterns in Vim's syntax, given to Neovim and to VimScenic
  (`VimScenic.Oracle.Regex`): each is searched for from the top, again and
  again, and given to `:s` with the `g` flag, and both must find the same
  places and leave the same text, or refuse with the same message.

  First the patterns written by hand (`test/support/oracle/regex_cases.exs`:
  every example in Neovim's `pattern.txt`, then every item of the syntax),
  then patterns made at random (`VimScenic.Oracle.RegexGenerator`).

  Where Vim's own answer comes from the order its engine happens to try
  things in, VimScenic's is the plain one. Those are named here, each with
  what it is, and counted among the random patterns of the wild kind.
  """
  use VimScenic.OracleCase, async: true

  alias VimScenic.Oracle.{Regex, RegexGenerator}

  @sections "test/support/oracle/regex_cases.exs" |> Code.eval_file() |> elem(0)

  # Written cases where the two differ, and why.
  @known %{
    "\\%(a\\zeb\\)\\@=" =>
      "\\ze inside a look-ahead: Vim takes it for the end of the match when it tries the look-ahead first, and not when it tries what follows first",
    "x\\%(a\\zeb\\)\\@=" => "the same",
    "\\(\\n\\)\\zs\\(.\\)" =>
      "a group in a line that :s has already replaced: Vim reads the group out of the new text",
    "\\(\\n\\)\\+\\zs" => "the same",
    "\\(\\n\\)\\zs" => "the same"
  }

  for {section, cases} <- @sections do
    test "written: #{section}" do
      cases = Enum.map(unquote(Macro.escape(cases)), &Regex.case/1)
      differing = Regex.differences(cases)
      unexpected = Enum.reject(differing, fn {c, _, _} -> is_map_key(@known, c.pat) end)
      assert unexpected == [], Regex.report(unexpected)
    end
  end

  test "the differences named here are differences still" do
    cases = for {_, cases} <- @sections, c <- cases, do: Regex.case(c)
    differing = cases |> Regex.differences() |> MapSet.new(fn {c, _, _} -> c.pat end)
    assert Enum.sort(differing) == @known |> Map.keys() |> Enum.sort()
  end

  @tag timeout: :infinity
  test "5,000 patterns made at random give Neovim's answer" do
    differing = 5000 |> RegexGenerator.cases(2026) |> Regex.differences()
    assert differing == [], Regex.report(differing)
  end

  @tag timeout: :infinity
  test "of 5,000 made of everything at once, 99 in 100 give Neovim's answer" do
    differing = 5000 |> RegexGenerator.cases(2026, wild: true) |> Regex.differences()
    # (about 15 differ: see the module's note, and the plan's step 0.5)
    assert length(differing) <= 50, Regex.report(differing)
  end
end
