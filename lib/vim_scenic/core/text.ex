defmodule VimScenic.Core.Text do
  @moduledoc """
  Line storage for a document.

  Lines are kept in chunks of a few hundred, each with its length cached, so
  reading a window of rows or changing a line costs a walk over the chunk list
  plus one chunk, not a walk over every line. A text always has at least one
  line; an empty document is the single line `""`.

  Lines never contain their terminator. The line ending and whether the file
  ended with one are kept beside the text (see `from_string/1`), so a file
  round-trips byte for byte when nothing in it was edited.

  Positions everywhere in the core are `{line, col}`, zero-based, with `col`
  counting graphemes.
  """

  @chunk 256
  @max 512
  @min 64

  defstruct chunks: [{1, [""]}], count: 1

  @type t :: %__MODULE__{chunks: [{pos_integer, [String.t()]}], count: pos_integer}
  @type pos :: {non_neg_integer, non_neg_integer}

  @spec new([String.t()]) :: t
  def new(lines \\ [""])
  def new([]), do: %__MODULE__{}
  def new(lines) when is_list(lines), do: %__MODULE__{chunks: chunk(lines), count: length(lines)}

  @doc """
  Split file contents into a text and its format.

  A file whose every line ends in CRLF is read as CRLF. A file with mixed
  endings is read as LF, and the stray carriage returns stay in the lines.
  """
  @spec from_string(binary) :: {t, %{eol: String.t(), final_newline: boolean, blank: boolean}}
  def from_string(""), do: {new(), %{eol: "\n", final_newline: true, blank: true}}

  def from_string(binary) when is_binary(binary) do
    final_newline = String.ends_with?(binary, "\n")
    lines = :binary.split(binary, "\n", [:global])
    lines = if final_newline, do: List.delete_at(lines, -1), else: lines
    {terminated, last} = if final_newline, do: {lines, []}, else: Enum.split(lines, -1)

    crlf? = terminated != [] and Enum.all?(terminated, &String.ends_with?(&1, "\r"))

    lines =
      if crlf? do
        Enum.map(terminated, &binary_part(&1, 0, byte_size(&1) - 1)) ++ last
      else
        lines
      end

    {new(lines),
     %{eol: if(crlf?, do: "\r\n", else: "\n"), final_newline: final_newline, blank: false}}
  end

  @doc """
  The bytes of a text in a format, as `from_string/1` reported it. A file of
  zero bytes is `blank`: it reads as one empty line, and writes back as zero
  bytes for as long as that is all it holds.
  """
  @spec to_iodata(t, map) :: iodata
  def to_iodata(%__MODULE__{chunks: [{1, [""]}]}, %{blank: true}), do: []

  def to_iodata(%__MODULE__{} = text, %{eol: eol, final_newline: final}),
    do: to_iodata(text, eol, final)

  @spec to_iodata(t, String.t(), boolean) :: iodata
  def to_iodata(%__MODULE__{} = text, eol \\ "\n", final_newline \\ true) do
    body = text |> lines() |> Enum.intersperse(eol)
    if final_newline, do: [body, eol], else: body
  end

  @spec to_string(t, String.t(), boolean) :: binary
  def to_string(text, eol \\ "\n", final_newline \\ false) do
    text |> to_iodata(eol, final_newline) |> IO.iodata_to_binary()
  end

  @doc """
  How many bytes come before the start of line `n`, counting each line
  ending as one byte. It walks the lines before `n`.

      iex> VimScenic.Core.Text.byte_offset(VimScenic.Core.Text.new(["ab", "é", "c"]), 2)
      6
  """
  @spec byte_offset(t, non_neg_integer) :: non_neg_integer
  def byte_offset(%__MODULE__{chunks: chunks}, n), do: bytes_before(chunks, n, 0)

  defp bytes_before(_chunks, 0, acc), do: acc
  defp bytes_before([], _n, acc), do: acc

  defp bytes_before([{count, lines} | rest], n, acc) when n >= count,
    do: bytes_before(rest, n - count, acc + Enum.reduce(lines, 0, &(byte_size(&1) + 1 + &2)))

  defp bytes_before([{_count, lines} | _], n, acc),
    do: acc + (lines |> Enum.take(n) |> Enum.reduce(0, &(byte_size(&1) + 1 + &2)))

  @spec line_count(t) :: pos_integer
  def line_count(%__MODULE__{count: count}), do: count

  @spec last_line(t) :: non_neg_integer
  def last_line(%__MODULE__{count: count}), do: count - 1

  @doc "The line at `n`, or nil when there is no such line."
  @spec line(t, integer) :: String.t() | nil
  def line(%__MODULE__{count: count}, n) when n < 0 or n >= count, do: nil
  def line(%__MODULE__{chunks: chunks}, n), do: seek(chunks, n)

  defp seek([{c, _} | rest], n) when n >= c, do: seek(rest, n - c)
  defp seek([{_, lines} | _], n), do: Enum.at(lines, n)

  @doc "The line at `n`, or `\"\"` when there is no such line."
  @spec line!(t, integer) :: String.t()
  def line!(text, n), do: line(text, n) || ""

  @doc "Length of line `n` in graphemes."
  @spec line_len(t, integer) :: non_neg_integer
  def line_len(text, n), do: String.length(line!(text, n))

  @doc "Up to `count` lines starting at `first`."
  @spec slice(t, integer, integer) :: [String.t()]
  def slice(%__MODULE__{chunks: chunks}, first, count) do
    do_slice(chunks, max(first, 0), count)
  end

  defp do_slice([], _skip, _take), do: []
  defp do_slice(_chunks, _skip, take) when take <= 0, do: []
  defp do_slice([{c, _} | rest], skip, take) when skip >= c, do: do_slice(rest, skip - c, take)

  defp do_slice([{c, lines} | rest], skip, take) do
    got = min(c - skip, take)
    Enum.slice(lines, skip, got) ++ do_slice(rest, 0, take - got)
  end

  @spec lines(t) :: [String.t()]
  def lines(%__MODULE__{chunks: chunks}), do: Enum.flat_map(chunks, &elem(&1, 1))

  @doc """
  Replace `del` lines starting at `first` with `new`. Deleting every line
  leaves the single empty line.
  """
  @spec replace_lines(t, non_neg_integer, non_neg_integer, [String.t()]) :: t
  def replace_lines(%__MODULE__{chunks: chunks, count: count}, first, del, new) do
    first = first |> max(0) |> min(count)
    del = del |> max(0) |> min(count - first)

    case count - del + length(new) do
      0 -> %__MODULE__{}
      total -> %__MODULE__{chunks: do_replace(chunks, first, del, new), count: total}
    end
  end

  # Walk to the chunk the edit starts in. An edit at the very end of a chunk
  # is applied to that chunk, so appending to the document needs no special
  # case.
  defp do_replace([{c, _} = chunk | rest], first, del, new) when first > c do
    [chunk | do_replace(rest, first - c, del, new)]
  end

  defp do_replace(chunks, first, del, new) do
    {lines, rest} = cover(chunks, max(first + del, 1), [])
    {head, tail} = Enum.split(lines, first)
    rebuilt = head ++ new ++ Enum.drop(tail, del)

    # A run of deletions would otherwise leave a trail of tiny chunks.
    {rebuilt, rest} =
      case rest do
        [{_, next} | rest2] when length(rebuilt) < @min -> {rebuilt ++ next, rest2}
        _ -> {rebuilt, rest}
      end

    chunk(rebuilt) ++ rest
  end

  defp cover([{c, lines} | rest], need, acc) when need > 0, do: cover(rest, need - c, [lines | acc])
  defp cover(rest, _need, acc), do: {acc |> Enum.reverse() |> Enum.concat(), rest}

  defp chunk([]), do: []

  defp chunk(lines) do
    case length(lines) do
      n when n <= @max ->
        [{n, lines}]

      n ->
        pieces = ceil(n / @chunk)
        lines |> Enum.chunk_every(ceil(n / pieces)) |> Enum.map(&{length(&1), &1})
    end
  end

  @doc "Clamp a position onto the text. `past_end` allows the column after the last grapheme."
  @spec clamp(t, pos, boolean) :: pos
  def clamp(%__MODULE__{count: count} = text, {l, c}, past_end \\ true) do
    l = l |> max(0) |> min(count - 1)
    len = line_len(text, l)
    limit = if past_end, do: len, else: max(len - 1, 0)
    {l, c |> max(0) |> min(limit)}
  end

  @doc "The position after the last grapheme of the last line."
  @spec end_pos(t) :: pos
  def end_pos(%__MODULE__{count: count} = text), do: {count - 1, line_len(text, count - 1)}

  @doc "The text between two positions, lines joined with a newline."
  @spec range(t, pos, pos) :: String.t()
  def range(text, {l, c1}, {l, c2}) do
    String.slice(line!(text, l), c1, max(c2 - c1, 0))
  end

  def range(text, {l1, c1}, {l2, c2}) when l2 > l1 do
    [first | rest] = slice(text, l1, l2 - l1 + 1)
    {middle, [last]} = Enum.split(rest, -1)
    head = String.slice(first, c1..-1//1)
    tail = String.slice(last, 0, c2)
    Enum.join([head | middle] ++ [tail], "\n")
  end

  def range(_text, _from, _to), do: ""
end
