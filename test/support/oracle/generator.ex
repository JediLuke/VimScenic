defmodule VimScenic.Oracle.Generator do
  @moduledoc """
  Generated cases for the oracle: small random texts and key sequences made
  from the grammar VimScenic has, to be run in both editors.

  `fixture/0` is a text of a few lines with a cursor somewhere in it. The
  key generators are grouped by what they exercise (`:motions`,
  `:operators`, `:inserts`, `:visual`, `:mixed`), so a difference found
  says where to look. Each step of phase 1 widens these to the keys it adds.

  A key sequence is a string in Vim notation, as the tests write keys.
  """

  import StreamData
  require ExUnitProperties

  @words ~w(one two foo bar a b ab abc x1 foo_bar Baz)
  @finds ~w(a b o e n t x . , \( \)) ++ [" "]

  # ── texts ───────────────────────────────────────────────────────────────

  @doc """
  A text and a cursor on one of its characters: `{lines, {line, col}}`.

  Without `tabs: true` no line has a tab in it. Which column the cursor
  aims for once it rests on a tab depends in Neovim on when the screen was
  last drawn, which VimScenic does not model yet (see the known differences
  in `docs/parity/phase-1-grammar.md`); texts with tabs are for runs that
  look at that on purpose.
  """
  def fixture(opts \\ []) do
    ExUnitProperties.gen all(
                           lines <-
                             list_of(line(Keyword.get(opts, :tabs, false)),
                               min_length: 1,
                               max_length: 6
                             ),
                           l <- integer(0..(length(lines) - 1)),
                           len = String.length(Enum.at(lines, l)),
                           c <- integer(0..max(len - 1, 0))
                         ) do
      {lines, {l, c}}
    end
  end

  defp line(tabs?) do
    tab = if tabs?, do: "\t", else: "  "

    frequency([
      {2, constant("")},
      {1, member_of(["  ", tab, " "])},
      {12,
       ExUnitProperties.gen all(
                              indent <-
                                frequency([
                                  {6, constant("")},
                                  {2, constant("  ")},
                                  {1, constant("    ")},
                                  {1, constant(tab)}
                                ]),
                              parts <- list_of(part(), min_length: 1, max_length: 5),
                              gaps <- list_of(member_of([" ", " ", " ", "  ", ""]), length: 5),
                              trail <- frequency([{8, constant("")}, {1, constant(" ")}])
                            ) do
         body =
           parts
           |> Enum.zip(gaps)
           |> Enum.map_join(fn {part, gap} -> part <> gap end)
           |> String.trim_trailing()

         indent <> body <> trail
       end}
    ])
  end

  defp part do
    frequency([
      {8, member_of(@words)},
      {2, map({member_of(@words), member_of(~w(. , ; : !))}, fn {w, p} -> w <> p end)},
      {2,
       map(
         {member_of([{"(", ")"}, {"[", "]"}, {"{", "}"}, {"<", ">"}]),
          list_of(member_of(@words), max_length: 3)},
         fn {{open, close}, words} -> open <> Enum.join(words, " ") <> close end
       )},
      {1,
       map({member_of(["\"", "'", "`"]), list_of(member_of(@words), max_length: 2)}, fn {q, words} ->
         q <> Enum.join(words, " ") <> q
       end)},
      {1, member_of(~w/( ) [ ] { } = + - " '/)}
    ])
  end

  # ── keys ────────────────────────────────────────────────────────────────

  @doc "Key sequences of one kind: `:motions`, `:operators`, `:inserts`, `:visual` or `:mixed`."
  def keys(:motions), do: sequence(motion(), 1, 5)

  def keys(:operators),
    do: sequence(frequency([{4, operator()}, {2, simple()}, {1, motion()}]), 1, 4)

  def keys(:inserts), do: sequence(frequency([{4, insert()}, {1, motion()}, {1, simple()}]), 1, 3)
  # What `.` repeats after a change made to a selection is step 1.15, so a
  # selection is used last in a sequence, with nothing after it to repeat it.
  def keys(:visual) do
    map(
      {sequence(frequency([{1, motion()}, {1, simple()}, {1, operator()}]), 0, 2), visual()},
      fn {before, visual} -> before <> visual end
    )
  end

  def keys(:mixed) do
    map(
      {sequence(frequency([{3, motion()}, {3, operator()}, {3, simple()}, {2, insert()}]), 1, 6),
       frequency([{2, constant("")}, {1, visual()}])},
      fn {before, visual} -> before <> visual end
    )
  end

  defp sequence(command, min, max) do
    map(list_of(command, min_length: min, max_length: max), &Enum.join/1)
  end

  defp count, do: frequency([{5, constant("")}, {2, map(integer(2..3), &Integer.to_string/1)}])

  @plain ~w(h l j k w W b B e E ^ $ G gg { } % + - _ | ; , H M L g_ gj gk)

  @doc "One motion, with or without a count."
  def motion(mode \\ :normal) do
    frequency([
      {1, constant("0")},
      {12, map({count(), member_of(@plain)}, fn {count, motion} -> count <> motion end)},
      {4,
       map({count(), member_of(~w(f F t T)), member_of(@finds)}, fn {count, find, char} ->
         count <> find <> char
       end)},
      {2, search(mode)}
    ])
  end

  # In Visual mode `*` and `#` are not motions in Neovim but default
  # mappings that search for the selected text (step 2.5), so they are left
  # out there until those mappings are built.
  defp search(mode) do
    frequency(
      [
        {2,
         map({member_of(["/", "?"]), member_of(@words)}, fn {key, word} ->
           key <> word <> "<CR>"
         end)},
        {2, member_of(~w(n N))}
      ] ++ if(mode == :normal, do: [{1, member_of(~w(* #))}], else: [])
    )
  end

  defp object do
    map(
      {count(), member_of(~w(i a)), member_of(~w/w W p ( ) b [ ] { } B > " ' `/ ++ ["<lt>"])},
      fn {count, scope, object} -> count <> scope <> object end
    )
  end

  # No register, most of the time; else a named one, sometimes to be added
  # to, or one of those Vim fills by rule (a number, "-, "" and the black
  # hole).
  defp register do
    frequency([
      {12, constant("")},
      {2, map(member_of(~w(a b)), &("\"" <> &1))},
      {1, map(member_of(~w(A B)), &("\"" <> &1))},
      {1, map(member_of(~w(0 1 2 9 - " _)), &("\"" <> &1))}
    ])
  end

  @doubled %{
    "d" => ["d"],
    "y" => ["y"],
    "c" => ["c"],
    ">" => [">"],
    "<lt>" => ["<lt>"],
    "gu" => ["u", "gu"],
    "gU" => ["U", "gU"],
    "g~" => ["~", "g~"]
  }

  @doc "An operator with its motion or object, or doubled. A change is given its text and an Esc."
  def operator do
    ExUnitProperties.gen all(
                           register <- register(),
                           count <- count(),
                           op <- member_of(Map.keys(@doubled)),
                           target <-
                             frequency([
                               {5, motion()},
                               {4, object()},
                               {2, member_of(@doubled[op])}
                             ]),
                           text <- typed()
                         ) do
      register <> count <> op <> target <> if(op == "c", do: text <> "<Esc>", else: "")
    end
  end

  @doc "A command that is a key or two: `x`, `p`, `J`, `r`, `~`, undo, redo, repeat."
  def simple do
    frequency([
      {6,
       map({register(), count(), member_of(~w(x X D Y p P))}, fn {register, count, key} ->
         register <> count <> key
       end)},
      {3, map({count(), member_of(~w(J ~))}, fn {count, key} -> count <> key end)},
      {2,
       map({count(), member_of(~w(a x . ) ++ [" "])}, fn {count, char} -> count <> "r" <> char end)},
      {2, map({member_of(~w(C s S)), typed()}, fn {key, text} -> key <> text <> "<Esc>" end)},
      {4, map({count(), member_of(["u", "<C-r>", "."])}, fn {count, key} -> count <> key end)}
    ])
  end

  @doc "An insert from `i`, `a`, `I`, `A`, `o` or `O` to Esc."
  def insert do
    map({count(), member_of(~w(i a I A o O)), typed()}, fn {count, key, text} ->
      count <> key <> text <> "<Esc>"
    end)
  end

  defp typed do
    map(
      list_of(
        frequency([
          {6, member_of(@words)},
          {3, constant(" ")},
          # no `(` or `)`: when a change fails, what was to be typed runs as
          # commands, and those two are sentence motions (step 1.7)
          {2, member_of(~w(. , x))},
          {1, constant("<CR>")},
          # Backspace only over a word typed just before it. One that reaches
          # back before where the insert started takes effect the first time
          # and not when `.` types it again, and what a count then repeats is
          # step 1.15; fixed cases cover Backspace over a line break and in
          # an indent.
          {1, map(member_of(@words), &(&1 <> "<BS>"))}
        ]),
        max_length: 4
      ),
      &Enum.join/1
    )
  end

  @doc "A selection made and used: `v` or `V`, some motions or objects, and what is done with it."
  def visual do
    ExUnitProperties.gen all(
                           start <- member_of(~w(v V)),
                           moves <-
                             list_of(
                               frequency([{3, motion(:visual)}, {2, object()}, {1, constant("o")}]),
                               max_length: 3
                             ),
                           register <- register(),
                           action <-
                             frequency([
                               {8, member_of(~w(d x y > ~ u U J p P D X Y) ++ ["<lt>", "<Esc>"])},
                               {2,
                                map({member_of(~w(c C s S R)), typed()}, fn {key, text} ->
                                  key <> text <> "<Esc>"
                                end)}
                             ])
                         ) do
      start <> Enum.join(moves) <> register <> action
    end
  end
end
