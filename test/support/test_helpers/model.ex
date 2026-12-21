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
    * `x` deletes the character under the cursor; nothing on an empty line.
    * `D` deletes from the cursor to the end of the line.
    * `dd` deletes the line; the cursor goes to the first non-blank of the
      line that takes its place. The last remaining line becomes empty.
    * `i` inserts at the cursor, `a` after it, `I` at the first non-blank,
      `A` at the end. `o` and `O` open a line below or above, indented like
      the current line. Each makes the column it starts in the wanted column.

  Insert mode. The cursor sits between characters: its column is at most the
  line's length.

    * A character is inserted at the cursor.
    * Enter splits the line. The new line starts with the indent of the line
      that was split, or as much of it as lay before the cursor.
    * Backspace deletes the character before the cursor; at the start of a
      line it joins the line to the one above. When only spaces lie before
      the cursor, it goes back to the previous indent stop (two columns).
    * Delete removes the character at the cursor, or joins the next line.
    * Left and Right stay on the line. Up and Down keep the wanted column.
      Home and End go to the ends; after End the wanted column is the end.
    * Escape returns to normal mode and steps back one column.
  """

  defstruct lines: [""], line: 0, col: 0, want: 0, mode: :normal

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
    m |> put_line(before <> char <> rest) |> at(m.line, m.col + 1)
  end

  defp insert(m, :enter) do
    {before, rest} = split(m)
    indent = String.slice(indent_of(current(m)), 0, m.col)
    lines = List.replace_at(m.lines, m.line, before) |> List.insert_at(m.line + 1, indent <> rest)
    at(%{m | lines: lines}, m.line + 1, String.length(indent))
  end

  defp insert(%{col: 0, line: 0} = m, :backspace), do: m

  defp insert(%{col: 0} = m, :backspace) do
    above = Enum.at(m.lines, m.line - 1)
    lines = m.lines |> List.replace_at(m.line - 1, above <> current(m)) |> List.delete_at(m.line)
    at(%{m | lines: lines}, m.line - 1, String.length(above))
  end

  defp insert(m, :backspace) do
    {before, rest} = split(m)

    count =
      if String.trim(before, " ") == "" and m.col >= @indent do
        if rem(m.col, @indent) == 0, do: @indent, else: rem(m.col, @indent)
      else
        1
      end

    m |> put_line(String.slice(before, 0, m.col - count) <> rest) |> at(m.line, m.col - count)
  end

  defp insert(m, :delete) do
    {before, rest} = split(m)

    cond do
      rest != "" ->
        m |> put_line(before <> String.slice(rest, 1..-1//1)) |> at(m.line, m.col)

      m.line < length(m.lines) - 1 ->
        below = Enum.at(m.lines, m.line + 1)
        lines = m.lines |> List.replace_at(m.line, before <> below) |> List.delete_at(m.line + 1)
        at(%{m | lines: lines}, m.line, m.col)

      true ->
        m
    end
  end

  defp insert(m, :left), do: at(m, m.line, max(m.col - 1, 0))
  defp insert(m, :right), do: at(m, m.line, min(m.col + 1, len(m)))
  defp insert(m, :home), do: at(m, m.line, 0)
  defp insert(m, :end), do: %{at(m, m.line, len(m)) | want: :end}
  defp insert(m, :up), do: vertical(m, -1, 0)
  defp insert(m, :down), do: vertical(m, 1, 0)
  defp insert(m, :escape), do: at(%{m | mode: :normal}, m.line, max(m.col - 1, 0))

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
      m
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
    at(m, line, first_nonblank(m))
  end

  # Starting an insert makes the column the cursor is in the wanted column,
  # even when a shorter line had pulled it left of where it wanted to be.
  defp normal(m, :i), do: at(%{m | mode: :insert}, m.line, m.col)
  defp normal(m, :a), do: at(%{m | mode: :insert}, m.line, min(m.col + 1, len(m)))
  defp normal(m, :I), do: at(%{m | mode: :insert}, m.line, first_nonblank(m, :insert))
  defp normal(m, :A), do: at(%{m | mode: :insert}, m.line, len(m))

  defp normal(m, :o) do
    indent = indent_of(current(m))
    lines = List.insert_at(m.lines, m.line + 1, indent)
    at(%{m | lines: lines, mode: :insert}, m.line + 1, String.length(indent))
  end

  defp normal(m, :O) do
    indent = indent_of(current(m))
    lines = List.insert_at(m.lines, m.line, indent)
    at(%{m | lines: lines, mode: :insert}, m.line, String.length(indent))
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

  # The first non-blank column. On a line of blanks, normal mode rests on the
  # last of them and an insert starts after them.
  defp first_nonblank(m, mode \\ :normal) do
    blanks = String.length(indent_of(current(m)))

    cond do
      blanks < len(m) -> blanks
      mode == :insert -> len(m)
      true -> last(m)
    end
  end
end
