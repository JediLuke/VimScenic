defmodule VimScenic.TestHelpers.Model do
  @moduledoc """
  A second, deliberately small implementation of the editor's editing rules,
  written from the rules and sharing no code with the editor.

  The conformance spex generates random commands, types them into the real
  window and applies them here, and the two must agree on the text and on
  where the cursor is. A key that is lost, doubled, reordered or sent to the
  wrong place anywhere between the keyboard and the screen shows up as a
  difference.

  ## The rules, as this model states them

  Normal mode. The cursor sits on a character: its column is at most the
  line's length minus one (0 on an empty line).

    * `h` `l` move within the line. `j` `k` move a line and go to the wanted
      column, which is the column last chosen by a sideways move; after `$`
      it is the end of whatever line the cursor lands on. A move that cannot
      move leaves the wanted column as it was.
    * `0` goes to the first column, `$` to the last character.
    * `x` deletes the character under the cursor. On an empty line it has
      nothing to delete, and the column the cursor is in is the wanted
      column afterwards all the same (so `$x` there forgets the `$`).
    * `D` deletes from the cursor to the end of the line.
    * `dd` deletes the line; the cursor goes to the wanted column of the
      line that takes its place (Neovim's 'nostartofline'), and that is
      then the wanted column. The last remaining line becomes empty.
    * `i` inserts at the cursor, `a` after it, `I` at the first non-blank,
      `A` at the end. `o` and `O` open a line below or above, indented like
      the current line. Each makes the column it starts in the wanted column.

  Insert mode. The cursor sits between characters: its column is at most the
  line's length.

    * A character is inserted at the cursor.
    * Enter splits the line. The new line starts with the indent of the line
      that was split, or as much of it as lay before the cursor, and the
      text carried down to it loses its own leading spaces.
    * An indent that `o`, `O` or Enter put in is automatic until something
      is typed after it, the cursor is moved along the line (Left or Right
      that has nowhere to go moves nothing; Home and End always count), or
      Delete is pressed, whether or not it had anything to delete. While it
      is, and the cursor is at the end of its line, it is taken away again
      by Escape, by Up or Down to another line, and (from the line being
      left) by Enter.
    * Backspace deletes the character before the cursor; at the start of a
      line it joins the line to the one above. When only spaces lie before
      the cursor, it goes back to the previous indent stop (two columns).
      An automatic indent backspaced down to one column or none, or joined
      to the line above, is automatic no longer.
    * Delete removes the character at the cursor, or joins the next line.
    * Left and Right stay on the line. Up and Down keep the wanted column.
      Home and End go to the ends; after End the wanted column is the end.
    * Escape returns to normal mode and steps back one column. When it took
      an automatic indent away, or the cursor was in the first column and
      so did not step back, the wanted column stays what it was.
  """

  defstruct lines: [""], line: 0, col: 0, want: 0, mode: :normal, auto: false

  @indent 2

  @type op ::
          {:type, String.t()}
          | :enter
          | :backspace
          | :delete
          | :left
          | :right
          | :up
          | :down
          | :home
          | :end
          | :escape
          | :h
          | :j
          | :k
          | :l
          | :zero
          | :dollar
          | :x
          | :D
          | :dd
          | :i
          | :a
          | :I
          | :A
          | :o
          | :O

  @insert_ops [:enter, :backspace, :delete, :left, :right, :up, :down, :home, :end, :escape]
  @normal_ops [:h, :j, :k, :l, :zero, :dollar, :x, :D, :dd, :i, :a, :I, :A, :o, :O]

  @doc "A model holding `text`, in normal mode with the cursor at the start."
  def new(text \\ ""), do: %__MODULE__{lines: String.split(text, "\n")}

  @doc "The text."
  def text(%__MODULE__{lines: lines}), do: Enum.join(lines, "\n")

  @doc "The cursor as `{line, column}`, counted from 0."
  def cursor(%__MODULE__{line: l, col: c}), do: {l, c}

  @doc "The operations that make sense in the model's mode."
  def ops(%__MODULE__{mode: :insert}), do: @insert_ops
  def ops(%__MODULE__{mode: :normal}), do: @normal_ops

  @doc "The keys that perform an operation, in the notation `Window.keys/1` takes."
  def keys({:type, " "}), do: "<Space>"
  def keys({:type, char}), do: char
  def keys(:enter), do: "<CR>"
  def keys(:backspace), do: "<BS>"
  def keys(:delete), do: "<Del>"
  def keys(:left), do: "<Left>"
  def keys(:right), do: "<Right>"
  def keys(:up), do: "<Up>"
  def keys(:down), do: "<Down>"
  def keys(:home), do: "<Home>"
  def keys(:end), do: "<End>"
  def keys(:escape), do: "<Esc>"
  def keys(:zero), do: "0"
  def keys(:dollar), do: "$"
  def keys(op) when op in @normal_ops, do: Atom.to_string(op)

  @doc "Apply one operation."
  def apply(%__MODULE__{mode: :insert} = m, op), do: insert(m, op)
  def apply(%__MODULE__{mode: :normal} = m, op), do: normal(m, op)

  # ── insert mode ─────────────────────────────────────────────────────────

  defp insert(m, {:type, char}) do
    {before, rest} = split(m)
    %{m | auto: false} |> put_line(before <> char <> rest) |> at(m.line, m.col + 1)
  end

  defp insert(m, :enter) do
    {before, rest} = split(m)
    indent = indent_of(before)
    # an automatic indent nothing was typed after does not stay behind
    kept = if m.auto, do: String.trim_trailing(before, " "), else: before
    carried = String.trim_leading(rest, " ")
    lines = List.replace_at(m.lines, m.line, kept) |> List.insert_at(m.line + 1, indent <> carried)
    at(%{m | lines: lines, auto: indent != ""}, m.line + 1, String.length(indent))
  end

  defp insert(%{col: 0, line: 0} = m, :backspace), do: m

  defp insert(%{col: 0} = m, :backspace) do
    above = Enum.at(m.lines, m.line - 1)
    lines = m.lines |> List.replace_at(m.line - 1, above <> current(m)) |> List.delete_at(m.line)
    at(%{m | lines: lines, auto: false}, m.line - 1, String.length(above))
  end

  defp insert(m, :backspace) do
    {before, rest} = split(m)

    # among the spaces of an indent, back to the indent stop before
    count =
      if String.trim(before, " ") == "",
        do: m.col - div(m.col - 1, @indent) * @indent,
        else: 1

    col = m.col - count
    m = %{m | auto: m.auto and col > 1}
    m |> put_line(String.slice(before, 0, col) <> rest) |> at(m.line, col)
  end

  defp insert(m, :delete) do
    {before, rest} = split(m)

    cond do
      rest != "" ->
        %{m | auto: false}
        |> put_line(before <> String.slice(rest, 1..-1//1))
        |> at(m.line, m.col)

      m.line < length(m.lines) - 1 ->
        below = Enum.at(m.lines, m.line + 1)
        lines = m.lines |> List.replace_at(m.line, before <> below) |> List.delete_at(m.line + 1)
        at(%{m | lines: lines, auto: false}, m.line, m.col)

      # nothing to delete, and the indent is automatic no longer all the same
      true ->
        %{m | auto: false}
    end
  end

  # Left or Right that has nowhere to go is no movement: an automatic
  # indent stays automatic.
  defp insert(%{col: 0} = m, :left), do: m
  defp insert(m, :left), do: at(%{m | auto: false}, m.line, m.col - 1)

  defp insert(m, :right) do
    if m.col < len(m), do: at(%{m | auto: false}, m.line, m.col + 1), else: m
  end

  defp insert(m, :home), do: at(%{m | auto: false}, m.line, 0)
  defp insert(m, :end), do: %{at(%{m | auto: false}, m.line, len(m)) | want: :end}
  defp insert(m, :up), do: leave_line(m, -1)
  defp insert(m, :down), do: leave_line(m, 1)

  defp insert(m, :escape) do
    left = drop_auto(m)
    col = min(m.col, String.length(Enum.at(left.lines, m.line)))
    stays? = left.lines != m.lines or col == 0
    m = %{left | mode: :normal, auto: false, col: max(col - 1, 0)}
    if stays?, do: m, else: %{m | want: m.col}
  end

  # Up or Down to another line: an automatic indent on the line left goes.
  defp leave_line(m, step) do
    moved = vertical(m, step, 0)
    if moved.line == m.line, do: m, else: %{moved | lines: drop_auto(m).lines, auto: false}
  end

  # The lines with the automatic indent of the cursor's line taken away,
  # when there is one and the cursor is at the end of it.
  defp drop_auto(%{auto: true} = m) do
    if m.col >= len(m), do: put_line(m, String.trim_trailing(current(m), " ")), else: m
  end

  defp drop_auto(m), do: m

  # ── normal mode ─────────────────────────────────────────────────────────

  # A sideways move that cannot move changes nothing, the wanted column
  # included: `$` then `l` then `j` still lands at the end of the next line.
  defp normal(%{col: 0} = m, :h), do: m
  defp normal(m, :h), do: at(m, m.line, m.col - 1)
  defp normal(m, :l), do: if(m.col >= last(m), do: m, else: at(m, m.line, m.col + 1))
  defp normal(m, :j), do: vertical(m, 1, 1)
  defp normal(m, :k), do: vertical(m, -1, 1)
  defp normal(m, :zero), do: at(m, m.line, 0)
  defp normal(m, :dollar), do: %{at(m, m.line, last(m)) | want: :end}

  defp normal(m, :x) do
    if current(m) == "" do
      at(m, m.line, 0)
    else
      {before, rest} = split(m)
      m = put_line(m, before <> String.slice(rest, 1..-1//1))
      at(m, m.line, min(m.col, last(m)))
    end
  end

  defp normal(m, :D) do
    {before, _} = split(m)
    m = put_line(m, before)
    at(m, m.line, last(m))
  end

  defp normal(%{lines: [_only]} = m, :dd), do: at(%{m | lines: [""]}, 0, 0)

  defp normal(m, :dd) do
    lines = List.delete_at(m.lines, m.line)
    line = min(m.line, length(lines) - 1)
    m = %{m | lines: lines, line: line}
    at(m, line, if(m.want == :end, do: last(m), else: min(m.want, last(m))))
  end

  # Starting an insert makes the column the cursor is in the wanted column,
  # even when a shorter line had pulled it left of where it wanted to be.
  defp normal(m, :i), do: at(%{m | mode: :insert}, m.line, m.col)
  defp normal(m, :a), do: at(%{m | mode: :insert}, m.line, min(m.col + 1, len(m)))
  defp normal(m, :I), do: at(%{m | mode: :insert}, m.line, insert_start(m))
  defp normal(m, :A), do: at(%{m | mode: :insert}, m.line, len(m))

  defp normal(m, :o) do
    indent = indent_of(current(m))
    lines = List.insert_at(m.lines, m.line + 1, indent)
    at(%{m | lines: lines, mode: :insert, auto: indent != ""}, m.line + 1, String.length(indent))
  end

  defp normal(m, :O) do
    indent = indent_of(current(m))
    lines = List.insert_at(m.lines, m.line, indent)
    at(%{m | lines: lines, mode: :insert, auto: indent != ""}, m.line, String.length(indent))
  end

  # ── shared ──────────────────────────────────────────────────────────────

  # `slack` is how far short of the line's length the cursor must stop:
  # 0 in insert mode, 1 in normal mode.
  defp vertical(m, step, slack) do
    line = m.line + step

    if line < 0 or line >= length(m.lines) do
      m
    else
      limit = max(String.length(Enum.at(m.lines, line)) - slack, 0)
      col = if m.want == :end, do: limit, else: min(m.want, limit)
      %{m | line: line, col: col}
    end
  end

  defp at(m, line, col), do: %{m | line: line, col: col, want: col}
  defp current(m), do: Enum.at(m.lines, m.line)
  defp len(m), do: String.length(current(m))
  defp last(m), do: max(len(m) - 1, 0)
  defp split(m), do: String.split_at(current(m), m.col)
  defp put_line(m, text), do: %{m | lines: List.replace_at(m.lines, m.line, text)}
  defp indent_of(text), do: hd(Regex.run(~r/^[ \t]*/, text))

  # Where `I` starts: the first non-blank column, or on a line of blanks
  # after them.
  defp insert_start(m), do: min(String.length(indent_of(current(m))), len(m))
end
