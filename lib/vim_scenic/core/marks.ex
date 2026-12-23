defmodule VimScenic.Core.Marks do
  @moduledoc """
  Marks, and how they move when the text does: Vim's `mark.c`.

  A set of marks is a map from a mark's name to `{line, column}`, counted
  from 0. Which marks a buffer keeps and which a window keeps is the
  buffer's business (`VimScenic.Core.Buffer`); this module has the names and
  the ways Vim moves marks.

  ## Names

    * `a` to `z`: set with `m`, one set to a buffer;
    * `A` to `Z` and `0` to `9`: one set to the editor, each with its file;
    * `'` (and `` ` ``, the same mark): where the cursor was before the
      last jump, one to a window;
    * `[` and `]`: the first and last character of the text last changed or
      yanked; `<` and `>`: the two ends of the last Visual area;
    * `.`: where the last change was made; `^`: where Insert mode was last
      left; `"`: where the cursor was when the buffer was last left.

  ## How marks move

  Vim does not follow characters. A mark is a line and a column, and:

    * when lines are added, the marks below them move down;
    * when lines are deleted, the marks below move up, and a mark on a
      deleted line goes with it or is left where the lines were, by its
      kind: `a`–`z`, `'`, `.`, `^` and `"` go, the capitals and `<` `>`
      stay (`replaced/4`);
    * when a line is joined to the one before, its marks go there, moved
      along by the width of what is now before them (`joined/5`);
    * `[` and `]` are moved by none of these: every change sets them.

  Typing in a line moves no mark, so a mark may come to stand on another
  character, or past the end of its line; it is brought into the text when
  it is used (`shown/2` is how `getpos()` reads one).
  """

  @type pos :: {non_neg_integer, non_neg_integer}
  @type t :: %{optional(String.t()) => pos}

  # the column of a mark that means the end of its line, however long
  @maxcol 2_147_483_647

  @lower Enum.map(?a..?z, &<<&1>>)
  @global Enum.map(?A..?Z, &<<&1>>) ++ Enum.map(?0..?9, &<<&1>>)
  # the marks that go when their line is deleted ("'prev" is the mark `'`
  # as it was before the jump being made: Vim's w_prev_pcmark)
  @going @lower ++ ["'", "'prev", ".", "^", "\""]
  # the marks no change of lines moves
  @fixed ["[", "]"]

  @doc "The column that stands for the end of a line (Vim's MAXCOL)."
  @spec maxcol() :: pos_integer
  def maxcol, do: @maxcol

  @doc "The names `a` to `z`."
  @spec lower() :: [String.t()]
  def lower, do: @lower

  @doc "The names of the marks that belong to the editor and name a file: `A` to `Z`, `0` to `9`."
  @spec file() :: [String.t()]
  def file, do: @global

  @doc "Whether a mark of this name belongs to the editor and names a file."
  @spec file?(term) :: boolean
  def file?(name), do: name in @global

  @doc "Whether a jump can go to a mark of this name, set or not (else `E78: Unknown mark`)."
  @spec name?(String.t()) :: boolean
  def name?(name), do: name =~ ~r/^[a-zA-Z0-9'`\[\]<>.^"(){}]$/

  @doc "The order `:marks` lists them in."
  @spec listed() :: [String.t()]
  def listed, do: ["'"] ++ @lower ++ @global ++ ["\"", "[", "]", "^", ".", "<", ">"]

  @doc """
  A block of `old` lines that began at line `first` gave way to `new`
  lines (Vim's `mark_adjust`): the marks below move by the difference, and
  a mark that was in the block goes with it or is left on `first`, by its
  kind. A block that is as long as it was moves nothing.
  """
  @spec replaced(t, non_neg_integer, non_neg_integer, non_neg_integer) :: t
  def replaced(marks, _first, same, same), do: marks

  def replaced(marks, first, old, new) do
    last = first + old - 1

    marks
    |> Enum.flat_map(fn
      {name, {l, c}} = mark when is_binary(name) and name not in @fixed ->
        cond do
          # where the cursor was when the buffer was left: not while it is
          # still the top of the buffer, where it starts
          name == "\"" and {l, c} == {0, 0} -> [mark]
          l > last -> [{name, {l + new - old, c}}]
          l < first -> [mark]
          name in @going -> []
          true -> [{name, {first, c}}]
        end

      other ->
        [other]
    end)
    |> Map.new()
  end

  @doc "`count` lines were added, the first of them now line `at`: marks from there on move down."
  @spec added(t, non_neg_integer, non_neg_integer) :: t
  def added(marks, at, count), do: replaced(marks, at, 0, count)

  @doc "Lines `first` to `last` were deleted."
  @spec deleted(t, non_neg_integer, integer) :: t
  def deleted(marks, first, last) when last >= first,
    do: replaced(marks, first, last - first + 1, 0)

  def deleted(marks, _first, _last), do: marks

  @doc """
  The text of line `line` now stands on line `line + by`, `col` columns
  further along (Vim's `mark_col_adjust`): the marks of the line go with
  it. `removed` is how many more spaces the line lost from its start than
  were put before it; a mark that was in them stands where the text now
  begins.
  """
  @spec joined(t, non_neg_integer, integer, integer, integer) :: t
  def joined(marks, line, by, col, removed \\ 0)
  def joined(marks, _line, 0, 0, _removed), do: marks

  def joined(marks, line, by, col, removed) do
    Map.new(marks, fn
      {name, {^line, c}} when is_binary(name) and name not in @fixed and name != "\"" ->
        moved =
          cond do
            col < 0 and c <= -col -> 0
            c < removed -> col + removed
            true -> c + col
          end

        {name, {line + by, moved}}

      other ->
        other
    end)
  end

  @doc """
  What an edit does to marks, read off its shape as Vim's own steps would
  have it. The edit replaces `from` to `to` with `text`; `whole` says it
  took or put whole lines, and which (`VimScenic.Core.Buffer`); `lines`
  that it is a change of whole lines, the first of which stays to be typed
  over:

    * whole lines deleted take their marks, and whole lines put move the
      marks below them;
    * a delete that reaches into later lines is a delete of the lines
      between and a join of the last onto the first;
    * a line break typed or put moves the marks of the lines below, and
      leaves those of its own line where they are;
    * lines changed where they stand, as many after as before, move
      nothing.
  """
  @spec edited(t, map) :: t
  def edited(marks, %{from: {l1, c1}, to: {l2, c2}, text: text} = edit) do
    new = breaks(text)
    old = l2 - l1

    cond do
      # lines l1 .. l2 - 1 went, and `new` lines came where they were
      edit[:whole] == :before and c1 == 0 and c2 == 0 ->
        replaced(marks, l1, old, new)

      # lines l1 + 1 .. l2 went (the edit starts at the end of the line before)
      edit[:whole] == :after ->
        replaced(marks, l1 + 1, old, new)

      edit[:whole] == :all ->
        replaced(marks, l1, old + 1, if(text == "", do: 0, else: new + 1))

      edit[:lines] ->
        replaced(marks, l1 + 1, old, new)

      old == new ->
        marks

      # a delete across lines: the lines between go, and the last is joined
      # to the first where the delete began
      new == 0 ->
        marks |> deleted(l1 + 1, l2 - 1) |> joined(l1 + 1, -1, c1) |> deleted(l1 + 1, l1 + 1)

      old == 0 ->
        added(marks, l1 + 1, new)

      old > new ->
        deleted(marks, l1 + new + 1, l2)

      true ->
        added(marks, l2 + 1, new - old)
    end
  end

  @doc """
  The block of lines an edit replaces, as Vim's undo keeps it: the first
  line, how many lines there were and how many there are after. Undo and
  redo move marks by whole blocks (`replaced/4`), not by what was typed.
  """
  @spec block(map) :: {non_neg_integer, non_neg_integer, non_neg_integer}
  def block(%{from: {l1, _}, to: {l2, _}, text: text} = edit) do
    new = breaks(text)
    old = l2 - l1

    cond do
      edit[:whole] == :before -> {l1, old, new}
      edit[:whole] == :after -> {l1 + 1, old, new}
      edit[:whole] == :all -> {l1, old + 1, if(text == "", do: 0, else: new + 1)}
      edit[:lines] -> {l1 + 1, old, new}
      true -> {l1, old + 1, new + 1}
    end
  end

  @doc """
  Where the mark `.` goes for an edit: where Vim's last report of a change
  would have it. In a line, where the edit begins; whole lines put or
  taken, the first of them; a delete across lines, the line after the one
  it began in (the one that was joined on and is gone).
  """
  @spec changed_at(map) :: pos
  def changed_at(edit) do
    {before, later} = changes(edit)
    List.last(before ++ later)
  end

  @doc """
  The places Vim reports as changed for an edit, in the order it reports
  them: `{before, later}`, those it reports before it moves the marks and
  those it reports after. The last of them all is where the mark `.` ends
  up (`changed_at/1`). The first is what decides whether the change list
  gets a new place, and that depends on where the list's newest place is
  at that moment, which is why the two are kept apart:

    * a delete across lines is reported where it begins, and only then are
      the lines below joined on, and reported;
    * whole lines put or taken move the marks first;
    * whole lines changed (`cc` with a count) are the lines below taken,
      and then the first line emptied.
  """
  @spec changes(map) :: {[pos], [pos]}
  def changes(%{from: {l1, _} = from, to: {l2, _}, text: text} = edit) do
    cond do
      edit[:whole] == :before -> {[], [{l1, 0}]}
      edit[:whole] == :after -> {[], [{l1 + 1, 0}]}
      edit[:whole] == :all -> {[], [{l1, 0}]}
      edit[:lines] == true and l2 > l1 -> {[], [{l1 + 1, 0}, {l1, String.length(text)}]}
      l2 == l1 -> {[from], []}
      breaks(text) == 0 -> {[from], [{l1 + 1, 0}]}
      true -> {[], [{l1, 0}]}
    end
  end

  @doc """
  The lowercase mark nearest after (`:forward`) or before `pos`: `` ]` ``
  and `` [` ``. With `line?` the mark must be on another line (`]'`,
  `['`). `nil` when there is none.
  """
  @spec next(map, pos, :forward | :backward, boolean) :: pos | nil
  def next(marks, {l, c}, dir, line?) do
    from =
      cond do
        not line? -> {l, c}
        dir == :forward -> {l, @maxcol}
        true -> {l, 0}
      end

    lower = for name <- @lower, pos = marks[name], do: pos

    case dir do
      :forward -> lower |> Enum.filter(&(&1 > from)) |> Enum.min(fn -> nil end)
      :backward -> lower |> Enum.filter(&(&1 < from)) |> Enum.max(fn -> nil end)
    end
  end

  @doc """
  The two ends of the last Visual area as the marks `<` and `>` give them:
  the earlier and the later, and for a selection of whole lines the first
  column and the end of the line. `marks` holds the two ends as they were
  left (`"<"` where the selection was started, `">"` where the cursor
  was), and `:type`. A mark that is not set is left out.
  """
  @spec visual(map) :: %{optional(String.t()) => pos}
  def visual(%{} = marks) do
    start = marks["<"]
    stop = marks[">"]

    {from, to} =
      cond do
        start == nil -> {stop, stop}
        stop == nil -> {start, start}
        start <= stop -> {start, stop}
        true -> {stop, start}
      end

    case {from, to, marks[:type]} do
      {nil, nil, _} -> %{}
      {{fl, _}, {tl, _}, :line} -> %{"<" => {fl, 0}, ">" => {tl, @maxcol}}
      {from, to, _} -> %{"<" => from, ">" => to}
    end
  end

  @doc """
  A mark's column as `getpos()` and `:marks` give it: a column past the
  end of the line is the last character, the end of the line itself is the
  end of the line, and on an empty line it is the first column. `length`
  is how long the mark's line is.
  """
  @spec shown(non_neg_integer, non_neg_integer) :: non_neg_integer
  def shown(_col, 0), do: 0
  def shown(col, length) when col > length, do: length - 1
  def shown(col, _length), do: col

  defp breaks(text), do: text |> :binary.matches("\n") |> length()
end
