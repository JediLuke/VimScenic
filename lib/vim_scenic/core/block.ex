defmodule VimScenic.Core.Block do
  @moduledoc """
  A rectangle of text: the part of one line that lies between two screen
  columns, as Vim measures it for a blockwise selection (`block_prep` of
  Vim's `ops.c`, ported step by step).

  A block is given by the screen columns of its left and right edge,
  counted from 0 and both inside it. On each line the edges fall where
  they fall: in the middle of a tab, past the end of a short line, or on
  no character at all. `prep/5` says, for one line, which characters lie
  in the block and how many cells of a character that the edges cut are
  to be made up with spaces.

  What comes back:

    * `textcol`, `textlen`: where the characters of the line that belong
      to the block begin, and how many there are;
    * `startspaces`, `endspaces`: the cells of a cut character (a tab) at
      either edge that are inside the block, or, for a delete, the cells
      that are left outside it and must be put back as spaces;
    * `start_vcol`, `end_vcol`: the screen column where those characters
      begin, and the one after the last of them;
    * `short?`: the line ends before the block's right edge (or before
      its left one, and then `textlen` is 0);
    * `one_char?`: the whole block lies inside one character;
    * `start_char_vcols`, `end_char_vcols`: how many cells the characters
      at the edges take;
    * `pre_whitesp`, `pre_whitesp_c`: the cells and the characters of
      white space that end just before the block.

  The options are Vim's: `is_del` when the text is to be taken out or
  changed in place, `op` (`:insert`, `:append`, `:replace`, `:lshift` or
  nil) for the operators it treats in their own way, `inclusive` (true,
  as it is for a selection) and `virtual` ('virtualedit').
  """

  defstruct startspaces: 0,
            endspaces: 0,
            textlen: 0,
            textcol: 0,
            start_vcol: 0,
            end_vcol: 0,
            short?: false,
            one_char?: false,
            pre_whitesp: 0,
            pre_whitesp_c: 0,
            start_char_vcols: 0,
            end_char_vcols: 0

  @type t :: %__MODULE__{}

  @doc "The part of `line` between the screen columns `left` and `right`."
  @spec prep(String.t(), non_neg_integer, non_neg_integer, pos_integer, keyword) :: t
  def prep(line, left, right, tab, opts \\ []) do
    chars = line |> String.graphemes() |> List.to_tuple()
    count = tuple_size(chars)
    del? = Keyword.get(opts, :is_del, false)
    op = opts[:op]

    # up to the left edge
    {vcol, incr, pstart, prev_pstart, white, white_c} =
      before(chars, count, left, tab, {0, 0, 0, 0, 0, 0})

    bd = %__MODULE__{
      start_vcol: vcol,
      start_char_vcols: incr,
      pre_whitesp: white,
      pre_whitesp_c: white_c
    }

    cond do
      # the line is too short
      vcol < left ->
        spaces = if not del? or op == :append, do: right - left + 1, else: 0
        %{bd | end_vcol: vcol, short?: true, endspaces: spaces, textcol: pstart}

      # it is all in one character
      vcol > right ->
        startspaces = vcol - left
        startspaces = if del? and startspaces != 0, do: incr - startspaces, else: startspaces

        {startspaces, endspaces} =
          case op do
            :insert ->
              {startspaces, incr - startspaces}

            :append ->
              startspaces = startspaces + right - left + 1
              {startspaces, incr - startspaces}

            _ ->
              if del? and op != :lshift,
                do: {incr - (vcol - left), vcol - right - 1},
                else: {right - left + 1, 0}
          end

        # (for a delete the character that was cut is taken whole)
        first = if del? and startspaces != 0, do: prev_pstart, else: pstart

        %{
          bd
          | one_char?: true,
            startspaces: startspaces,
            endspaces: endspaces,
            end_vcol: vcol,
            end_char_vcols: incr,
            textcol: first,
            textlen: pstart - first
        }

      true ->
        startspaces = vcol - left
        startspaces = if del? and startspaces != 0, do: incr - startspaces, else: startspaces

        {end_vcol, incr, pend, prev_pend} =
          within(chars, count, right, tab, {vcol, incr, pstart, pstart})

        {short?, endspaces, pend} =
          cond do
            # the line is too short
            end_vcol <= right and (not del? or op in [:append, :replace]) ->
              spaces =
                if op == :append or opts[:virtual],
                  do: right - end_vcol + if(Keyword.get(opts, :inclusive, true), do: 1, else: 0),
                  else: 0

              {true, spaces, pend}

            end_vcol > right ->
              endspaces = end_vcol - right - 1

              if not del? and endspaces != 0,
                do: {false, incr - endspaces, if(pend != pstart, do: prev_pend, else: pend)},
                else: {false, endspaces, pend}

            true ->
              {false, 0, pend}
          end

        pstart = if del? and startspaces != 0, do: prev_pstart, else: pstart

        %{
          bd
          | startspaces: startspaces,
            endspaces: endspaces,
            short?: short?,
            end_vcol: end_vcol,
            end_char_vcols: incr,
            textcol: pstart,
            textlen: pend - pstart
        }
    end
  end

  # (Vim's first loop: characters that begin before the left edge)
  defp before(chars, count, left, tab, {vcol, _incr, at, _prev, white, white_c})
       when vcol < left and at < count do
    char = elem(chars, at)
    incr = width(char, vcol, tab)

    {white, white_c} =
      if char in [" ", "\t"], do: {white + incr, white_c + 1}, else: {0, 0}

    before(chars, count, left, tab, {vcol + incr, incr, at + 1, at, white, white_c})
  end

  defp before(_chars, _count, _left, _tab, {vcol, incr, at, prev, white, white_c}),
    do: {vcol, incr, at, prev, white, white_c}

  # (Vim's second loop: characters that begin at or before the right edge)
  defp within(chars, count, right, tab, {vcol, _incr, at, _prev})
       when vcol <= right and at < count do
    incr = width(elem(chars, at), vcol, tab)
    within(chars, count, right, tab, {vcol + incr, incr, at + 1, at})
  end

  defp within(_chars, _count, _right, _tab, acc), do: acc

  @doc "How many cells a character takes when it begins at screen column `at`."
  @spec width(String.t(), non_neg_integer, pos_integer) :: pos_integer
  def width("\t", at, tab), do: tab - rem(at, tab)
  def width(_char, _at, _tab), do: 1

  @doc "How many cells a line takes."
  @spec cells(String.t(), pos_integer) :: non_neg_integer
  def cells(line, tab) do
    line |> String.graphemes() |> Enum.reduce(0, fn char, at -> at + width(char, at, tab) end)
  end

  @doc """
  The character of `line` that screen column `vcol` falls in (Vim's
  `coladvance`): past the last character when the line is shorter and
  `one_more?` (as it is while a selection is made), the last character
  otherwise.
  """
  @spec column(String.t(), non_neg_integer, pos_integer, boolean) :: non_neg_integer
  def column(line, vcol, tab, one_more? \\ true) do
    chars = String.graphemes(line)

    {at, reached} =
      Enum.reduce_while(chars, {0, 0}, fn char, {at, col} ->
        if col <= vcol, do: {:cont, {at + 1, col + width(char, col, tab)}}, else: {:halt, {at, col}}
      end)

    if reached > vcol or not one_more?, do: max(at - 1, 0), else: at
  end

  @doc """
  The lines of a block as a register keeps them: the characters of each
  line, with spaces for the cells of a cut character, and with spaces up
  to the right edge after a character that reaches over it (Vim's
  `yank_copy_line`). `trim?` leaves out white space at the end (`zy`).
  """
  @spec yanked(String.t(), non_neg_integer, non_neg_integer, pos_integer, boolean) :: String.t()
  def yanked(line, left, right, tab, trim? \\ false) do
    bd = prep(line, left, right, tab)
    endspaces = if trim?, do: 0, else: bd.endspaces

    text =
      String.duplicate(" ", bd.startspaces) <>
        String.slice(line, bd.textcol, bd.textlen) <> String.duplicate(" ", endspaces)

    if trim?, do: String.replace(text, ~r/[ \t]+$/, ""), else: text
  end
end
