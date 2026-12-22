defmodule VimScenic.Core.Scan do
  @moduledoc """
  A cursor that walks a text one character at a time.

  Vim's word motions and text objects are written against a cursor that
  steps with `inc` and `dec` and can rest on the end of a line (the place
  after its last character, Vim's NUL), and they rely on what those steps
  report. This is that cursor, so the algorithms can be carried over as they
  are and agree with Vim at every edge: empty lines, the last word of the
  buffer, a count that runs off the end.

  The line under the cursor is kept as a tuple of graphemes, so a step costs
  nothing until it crosses to another line.
  """

  alias VimScenic.Core.Text

  defstruct [:text, :l, :c, :line]

  @type t :: %__MODULE__{}

  @spec at(Text.t(), Text.pos()) :: t
  def at(text, {l, c}) do
    line = text |> Text.line!(l) |> String.graphemes() |> List.to_tuple()
    %__MODULE__{text: text, l: l, c: min(c, tuple_size(line)), line: line}
  end

  @spec pos(t) :: Text.pos()
  def pos(%__MODULE__{l: l, c: c}), do: {l, c}

  @doc "The character under the cursor, or nil at the end of a line."
  def char(%__MODULE__{c: c, line: line}) when c < tuple_size(line), do: elem(line, c)
  def char(%__MODULE__{}), do: nil

  @doc "The number of characters in the cursor's line."
  def len(%__MODULE__{line: line}), do: tuple_size(line)

  @doc "Whether the cursor's line is empty."
  def empty_line?(%__MODULE__{line: line}), do: tuple_size(line) == 0

  @doc "Whether the cursor is on the last line."
  def last_line?(%__MODULE__{text: text, l: l}), do: l >= Text.last_line(text)

  @doc """
  One character forward. Returns `{code, cursor}`: 0 for a step inside the
  line, 2 for a step onto the end of the line, 1 for a step to the start of
  the next line, -1 when there is nowhere to go.
  """
  @spec inc(t) :: {-1 | 0 | 1 | 2, t}
  def inc(%__MODULE__{c: c, line: line} = s) when c < tuple_size(line) do
    {if(c + 1 < tuple_size(line), do: 0, else: 2), %{s | c: c + 1}}
  end

  def inc(%__MODULE__{text: text, l: l} = s) do
    if l < Text.last_line(text), do: {1, at(text, {l + 1, 0})}, else: {-1, s}
  end

  @doc """
  One character back. Returns `{code, cursor}`: 0 for a step inside the
  line, 1 for a step to the end of the line before, -1 at the start of the
  text.
  """
  @spec dec(t) :: {-1 | 0 | 1, t}
  def dec(%__MODULE__{c: c} = s) when c > 0, do: {0, %{s | c: c - 1}}

  def dec(%__MODULE__{text: text, l: l}) when l > 0 do
    prev = at(text, {l - 1, 0})
    {1, %{prev | c: tuple_size(prev.line)}}
  end

  def dec(%__MODULE__{} = s), do: {-1, s}

  @doc "`inc/1`, but never resting on the end of a line that has characters."
  def incl(%__MODULE__{} = s) do
    case inc(s) do
      {r, %{c: c} = s} when r >= 1 and c > 0 -> inc(s)
      other -> other
    end
  end

  @doc "`dec/1`, but never resting on the end of a line that has characters."
  def decl(%__MODULE__{} = s) do
    case dec(s) do
      {1, %{c: c} = s} when c > 0 -> dec(s)
      other -> other
    end
  end

  @doc """
  The class of the character under the cursor: 0 for white space and the end
  of a line, 1 for punctuation, 2 for a word character. With `big?` (`W`,
  `B`, `E`) everything that is not white space is one class.
  """
  @spec class(t, boolean) :: 0 | 1 | 2
  def class(%__MODULE__{} = s, big?), do: class_of(char(s), big?)

  @doc false
  def class_of(nil, _big?), do: 0
  def class_of(g, _big?) when g in [" ", "\t"], do: 0
  def class_of(_g, true), do: 1
  def class_of(<<c>>, _) when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_, do: 2
  def class_of(<<c>>, _) when c < 128, do: 1
  # a no-break space is white space to the eye but a word character to Vim
  def class_of(_g, _), do: 2

  # ── words ───────────────────────────────────────────────────────────────
  #
  # These four are Vim's fwd_word, bck_word, end_word and bckend_word, step
  # for step. Each returns `{:ok | :fail, cursor}`; the cursor has moved as
  # far as it got either way, which is what the callers build on.

  @doc "`w`: forward `count` words. With `eol?` (an operator is waiting) the last word stops at the end of its line."
  def fwd_word(%__MODULE__{} = s, count, big?, eol?) when count > 0 do
    sclass = class(s, big?)
    last? = last_line?(s)
    {i, s} = inc(s)

    cond do
      i == -1 or (i >= 1 and last?) -> {:fail, s}
      i >= 1 and eol? and count == 1 -> {:ok, s}
      true -> fwd_past_word(s, sclass, count, big?, eol?, last?)
    end
  end

  def fwd_word(%__MODULE__{} = s, _count, _big?, _eol?), do: {:ok, s}

  # one character past the end of the word the cursor started in
  defp fwd_past_word(s, sclass, count, big?, eol?, last?) do
    if sclass != 0 and class(s, big?) == sclass do
      {i, s} = inc(s)

      if i == -1 or (i >= 1 and eol? and count == 1),
        do: {:ok, s},
        else: fwd_past_word(s, sclass, count, big?, eol?, last?)
    else
      fwd_to_nonwhite(s, count, big?, eol?, last?)
    end
  end

  # on to the next character that is not white space; an empty line counts
  defp fwd_to_nonwhite(s, count, big?, eol?, last?) do
    cond do
      class(s, big?) != 0 or (s.c == 0 and empty_line?(s)) ->
        fwd_word(s, count - 1, big?, eol?)

      true ->
        {i, s} = inc(s)

        # the end of the text stops it, and for an operator's last word so
        # does the end of the line
        if i == -1 or (i >= 1 and (last? or (eol? and count == 1))),
          do: {:ok, s},
          else: fwd_to_nonwhite(s, count, big?, eol?, last?)
    end
  end

  @doc "`b`: back `count` words. With `stop?`, a cursor already on the start of a word stays for the first of them."
  def bck_word(%__MODULE__{} = s, count, big?, stop?) when count > 0 do
    sclass = class(s, big?)

    case dec(s) do
      {-1, s} ->
        {:fail, s}

      {_, s} ->
        if not stop? or sclass == class(s, big?) or sclass == 0 do
          case bck_over_white(s, big?) do
            {:empty_line, s} -> bck_word(s, count - 1, big?, false)
            {:top, s} -> {:ok, s}
            {:word, s} -> bck_to_word_start(s, count, big?)
          end
        else
          {_, s} = inc(s)
          bck_word(s, count - 1, big?, false)
        end
    end
  end

  def bck_word(%__MODULE__{} = s, _count, _big?, _stop?), do: {:ok, s}

  defp bck_over_white(s, big?) do
    cond do
      class(s, big?) != 0 ->
        {:word, s}

      s.c == 0 and empty_line?(s) ->
        {:empty_line, s}

      true ->
        case dec(s) do
          {-1, s} -> {:top, s}
          {_, s} -> bck_over_white(s, big?)
        end
    end
  end

  defp bck_to_word_start(s, count, big?) do
    case skip_chars(s, class(s, big?), big?, :back) do
      {:eof, s} ->
        {:ok, s}

      {:ok, s} ->
        # overshot: one forward
        {_, s} = inc(s)
        bck_word(s, count - 1, big?, false)
    end
  end

  @doc """
  `e`: to the end of the `count`th word. With `stop?`, a cursor already on
  the end of a word stays for the first of them (`cw`); with `empty?`, an
  empty line stops it.
  """
  def end_word(%__MODULE__{} = s, count, big?, stop?, empty?) when count > 0 do
    sclass = class(s, big?)

    case inc(s) do
      {-1, s} ->
        {:fail, s}

      {_, s} ->
        cond do
          # in the middle of a word: go to its end
          class(s, big?) == sclass and sclass != 0 ->
            case skip_chars(s, sclass, big?, :fwd) do
              {:eof, s} -> {:fail, s}
              {:ok, s} -> end_word_back(s, count, big?, empty?)
            end

          # at the end of a word: go to the end of the next one
          not stop? or sclass == 0 ->
            case end_over_white(s, big?, empty?) do
              {:empty_line, s} ->
                end_word(s, count - 1, big?, false, empty?)

              {:eof, s} ->
                {:fail, s}

              {:word, s} ->
                case skip_chars(s, class(s, big?), big?, :fwd) do
                  {:eof, s} -> {:fail, s}
                  {:ok, s} -> end_word_back(s, count, big?, empty?)
                end
            end

          true ->
            end_word_back(s, count, big?, empty?)
        end
    end
  end

  def end_word(%__MODULE__{} = s, _count, _big?, _stop?, _empty?), do: {:ok, s}

  # overshot: one character back
  defp end_word_back(s, count, big?, empty?) do
    {_, s} = dec(s)
    end_word(s, count - 1, big?, false, empty?)
  end

  defp end_over_white(s, big?, empty?) do
    cond do
      class(s, big?) != 0 ->
        {:word, s}

      empty? and s.c == 0 and empty_line?(s) ->
        {:empty_line, s}

      true ->
        case inc(s) do
          {-1, s} -> {:eof, s}
          {_, s} -> end_over_white(s, big?, empty?)
        end
    end
  end

  @doc "`ge`: back to the end of the `count`th word before. With `eol?` the end of a line stops it."
  def bckend_word(%__MODULE__{} = s, count, big?, eol?) when count > 0 do
    sclass = class(s, big?)

    case dec(s) do
      {-1, s} ->
        {:fail, s}

      {1, s} when eol? ->
        {:ok, s}

      {_, s} ->
        case bckend_before_word(s, sclass, big?, eol?) do
          {:done, s} -> {:ok, s}
          {:on, s} -> bckend_word(s, count - 1, big?, eol?)
        end
    end
  end

  def bckend_word(%__MODULE__{} = s, _count, _big?, _eol?), do: {:ok, s}

  # back to before the start of the word the cursor started in, then over
  # the white space before it
  defp bckend_before_word(s, sclass, big?, eol?) do
    if sclass != 0 and class(s, big?) == sclass do
      case dec(s) do
        {-1, s} -> {:done, s}
        {1, s} when eol? -> {:done, s}
        {_, s} -> bckend_before_word(s, sclass, big?, eol?)
      end
    else
      bckend_over_white(s, big?, eol?)
    end
  end

  defp bckend_over_white(s, big?, eol?) do
    cond do
      class(s, big?) != 0 or (s.c == 0 and empty_line?(s)) ->
        {:on, s}

      true ->
        case dec(s) do
          {-1, s} -> {:done, s}
          {1, s} when eol? -> {:done, s}
          {_, s} -> bckend_over_white(s, big?, eol?)
        end
    end
  end

  @doc "Back to the start of the word, or of the run of white space, under the cursor. Stays on its line."
  def back_in_line(%__MODULE__{} = s, big?) do
    sclass = class(s, big?)
    do_back_in_line(s, sclass, big?)
  end

  defp do_back_in_line(%{c: 0} = s, _sclass, _big?), do: s

  defp do_back_in_line(s, sclass, big?) do
    {_, prev} = dec(s)
    if class(prev, big?) != sclass, do: s, else: do_back_in_line(prev, sclass, big?)
  end

  # Over a run of one class. `{:eof, cursor}` when the text ran out.
  defp skip_chars(s, cclass, big?, dir) do
    if class(s, big?) == cclass do
      case if(dir == :fwd, do: inc(s), else: dec(s)) do
        {-1, s} -> {:eof, s}
        {_, s} -> skip_chars(s, cclass, big?, dir)
      end
    else
      {:ok, s}
    end
  end
end
