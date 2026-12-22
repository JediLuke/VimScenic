defmodule VimScenic.Core.VimRegex.Parser do
  @moduledoc """
  Reads a pattern in Vim's syntax into a tree.

  This is Vim's own reader, function for function (`peekchr`, `reg`,
  `regbranch`, `regconcat`, `regpiece`, `regatom` of its `regexp.c`), because
  what a character means in a Vim pattern depends on where it stands: `*` is
  an ordinary character at the start of a pattern, `^` an anchor only there,
  `$` only at the end of a branch, and all of it shifts with `\\v`, `\\m`,
  `\\M` and `\\V`. Reading it any other way gives other answers at the edges.

  The tree:

      pattern  {:alt, [branch]}
      branch   {:and, [concat]}        every concat must match at the place;
                                       the last is what matches
      concat   [piece]
      piece    atom
               {:rep, atom, min, max | :inf, greedy?}
               {:look, :ahead | :not_ahead | :behind | :not_behind | :atomic, atom, limit}
      atom     {:lit, codepoint}  :bol  :eol  :bow  :eow  :zs  :ze  :bof  :eof
               :nl                              an end of line (`\\n`)
               {:class, letter, nl?}            `\\s`, `\\_s` …; `?.` is any character
               {:coll, negated?, [item], nl?}   `[…]`; an item is a codepoint,
                                                `{:range, a, b}` or `{:named, name}`
                                                or `{:equivalent, codepoint}`
               {:group, n, pattern}  {:ncgroup, pattern}  {:backref, n}
               {:optseq, [atom]}                `\\%[…]`
               :cursor  :visual  {:mark, name, cmp}
               {:lnum, n | :cursor, cmp}  {:col, …}  {:vcol, …}     cmp is :eq, :lt or :gt
               :composing

  With the tree come the flags found on the way: `\\c` or `\\C`, `\\Z`, and
  how many groups there are. A pattern that is not one is `{:error, message}`
  with Vim's message: the one Neovim gives, which for most mistakes is the
  message of the engine it tries first (the ones that begin "(NFA regexp)").
  """

  @type flags :: %{icase: boolean | nil, icombine: boolean, groups: non_neg_integer}

  # every character that a backslash can make special, or ordinary
  @meta ~c"%&()*+.123456789<=>?@ACDFHIKLMOPSUVWXZ[_acdfhiklmnopsuvwxz{|~"
  @class_chars ~c".iIkKfFpPsSdDxXoOwWhHaAlLuU"
  @multis [?*, ?+, ?=, ??, ?{, ?@]
  @names ~w(alnum alpha blank cntrl digit graph lower print punct space upper xdigit tab return
            backspace escape ident keyword fname)

  @doc """
  Parse a pattern. `opts[:magic]` is whether `'magic'` is on (it is, unless
  told otherwise); `opts[:tilde]` is the last substitute string, for `~`.
  """
  @spec parse(String.t(), keyword) :: {:ok, term, flags} | {:error, String.t()}
  def parse(source, opts \\ []) do
    # \%#=1 at the very start chooses an engine, of which there is one here
    source = String.replace(source, ~r/^\\%#=[0-2]/, "")

    st = %{
      p: String.to_charlist(source),
      cur: nil,
      magic: if(Keyword.get(opts, :magic, true), do: 3, else: 2),
      at_start: true,
      prev_at_start: false,
      prev: nil,
      prevprev: nil,
      after_slash: 0,
      npar: 0,
      closed: MapSet.new(),
      icase: nil,
      icombine: false,
      tilde: opts[:tilde]
    }

    {tree, _number, st} = reg(st, :none)
    icase = if st.icase == :both, do: true, else: st.icase
    {:ok, tree, %{icase: icase, icombine: st.icombine, groups: st.npar}}
  catch
    {:regex_error, message} -> {:error, message}
  end

  defp error(message), do: throw({:regex_error, message})

  # "\\" before an item's name in a message, unless the pattern is very magic
  defp bs(st), do: if(st.magic == 4, do: "", else: "\\")

  # ── the reader of characters (Vim's peekchr, skipchr, getchr) ───────────

  # The next character and what it means here: `{:m, c}` when it is special
  # ("magic"), the codepoint when it stands for itself, `:eos` at the end.
  defp peek(%{cur: nil} = st) do
    {tok, st} = lex(st)
    {tok, %{st | cur: tok}}
  end

  defp peek(st), do: {st.cur, st}

  defp lex(%{p: []} = st), do: {:eos, st}

  defp lex(%{p: [c | rest]} = st) do
    cond do
      c in ~c".[~" ->
        {if(st.magic >= 3, do: {:m, c}, else: c), st}

      c in ~c"(){%+=?@!&|<>#\"',-:;`/" ->
        {if(st.magic == 4, do: {:m, c}, else: c), st}

      # `*` is not special as the very first character, after `^`, or after
      # `\(`, `\|`, `\&`; but `\(\*` is, since the backslash asked for it
      c == ?* ->
        special =
          st.magic >= 3 and not st.at_start and
            not (st.prev_at_start and st.prev == {:m, ?^}) and
            (st.after_slash > 0 or st.prev not in [{:m, ?(}, {:m, ?&}, {:m, ?|}])

        {if(special, do: {:m, ?*}, else: ?*), st}

      # `^` is an anchor as the very first character, and after `\(`, `\|`,
      # `\&`, `\n` and `\%(`
      c == ?^ ->
        special =
          st.magic >= 2 and
            (st.at_start or st.magic == 4 or st.prev in [{:m, ?(}, {:m, ?|}, {:m, ?&}, {:m, ?n}] or
               (plain(st.prev) == ?( and st.prevprev == {:m, ?%}))

        if special,
          do: {{:m, ?^}, %{st | at_start: true, prev_at_start: false}},
          else: {?^, st}

      # `$` is an anchor as the very last character, and before `\|`, `\)`,
      # `\&` and `\n`
      c == ?$ ->
        {if(st.magic >= 2 and ends_branch?(rest, st.magic), do: {:m, ?$}, else: ?$), st}

      c == ?\\ ->
        backslash(st, rest)

      true ->
        {c, st}
    end
  end

  defp backslash(st, []), do: {?\\, st}

  defp backslash(st, [c | _] = rest) do
    cond do
      # one that can be special: what it is without the backslash, turned round
      c <= ?~ and c in @meta ->
        inner = %{
          st
          | p: rest,
            prev_at_start: st.at_start,
            at_start: false,
            after_slash: st.after_slash + 1
        }

        {tok, inner} = lex(inner)
        {toggle(tok), %{inner | p: st.p, after_slash: st.after_slash}}

      c == ?r ->
        {13, st}

      c == ?t ->
        {9, st}

      c == ?e ->
        {27, st}

      c == ?b ->
        {8, st}

      st.magic == 1 and c in [?$, ?^] ->
        {{:m, c}, st}

      # a character that is never special: the backslash does nothing
      true ->
        {c, st}
    end
  end

  defp toggle({:m, c}), do: c
  defp toggle(c) when is_integer(c), do: {:m, c}
  defp toggle(:eos), do: :eos

  defp plain({:m, c}), do: c
  defp plain(other), do: other

  # What follows a `$` makes it the end of a branch: nothing, `\|`, `\)`,
  # `\&`, `\n`. Items that only set a flag (`\c`, `\v` …) are looked past.
  defp ends_branch?(rest, magic), do: ends_branch?(rest, magic, magic == 4)

  defp ends_branch?([?\\, c | rest], magic, all) when c in ~c"cCmMvVZ" do
    all =
      cond do
        c == ?v -> true
        c in ~c"mMV" -> false
        true -> all
      end

    ends_branch?(rest, magic, all)
  end

  defp ends_branch?(rest, magic, all) do
    case rest do
      [] -> true
      [?\\, c | _] when c in ~c"|&)n" -> true
      [c | _] when c in ~c"|&)" and all -> true
      _ -> magic == 4
    end
  end

  # Take the character just looked at.
  defp skip(st) do
    {_, st} = peek(st)

    len =
      case st.p do
        [?\\, _ | _] -> 2
        [_ | _] -> 1
        [] -> 0
      end

    %{
      st
      | p: Enum.drop(st.p, len),
        prev_at_start: st.at_start,
        at_start: false,
        prevprev: st.prev,
        prev: st.cur,
        cur: nil
    }
  end

  # Take it, and let what follows still count as being at the start: for
  # the items that match nothing (`\c`, `\v`).
  defp skip_keepstart(st) do
    after_it = skip(st)
    %{after_it | at_start: st.prev_at_start, prev: st.prev, prevprev: st.prevprev}
  end

  defp get(st) do
    {tok, st} = peek(st)
    {tok, skip(st)}
  end

  # After reading straight from the text (the inside of `\{…}` or `[…]`):
  # what is next is to be looked at afresh.
  defp resume(st, rest),
    do: %{
      st
      | p: rest,
        cur: nil,
        prevprev: st.prev,
        prev: nil,
        prev_at_start: st.at_start,
        at_start: false
    }

  # ── the grammar ─────────────────────────────────────────────────────────

  # pattern: branches separated by \|
  defp reg(st, paren) do
    {number, st} =
      case paren do
        :paren ->
          if st.npar >= 9, do: error("E872: (NFA regexp) Too many '('")
          {st.npar + 1, %{st | npar: st.npar + 1}}

        _ ->
          {nil, st}
      end

    {first, st} = regbranch(st)
    {branches, st} = more_branches(st, [first])

    st =
      case paren do
        :none ->
          case peek(st) do
            {:eos, st} -> st
            {{:m, ?)}, st} -> error("E55: Unmatched #{bs(st)})")
            {_, _} -> error("E873: (NFA regexp) proper termination error")
          end

        _ ->
          # the name of the group is spelled as it was when it was opened
          case get(st) do
            {{:m, ?)}, st} -> st
            {_, st} when paren == :nparen -> error("E53: Unmatched #{bs(st)}%(")
            {_, st} -> error("E54: Unmatched #{bs(st)}(")
          end
      end

    st = if number, do: %{st | closed: MapSet.put(st.closed, number)}, else: st
    {{:alt, branches}, number, st}
  end

  defp more_branches(st, acc) do
    case peek(st) do
      {{:m, ?|}, st} ->
        {branch, st} = regbranch(skip(st))
        more_branches(st, [branch | acc])

      {_, st} ->
        {Enum.reverse(acc), st}
    end
  end

  # branch: concats separated by \&
  defp regbranch(st) do
    {first, st} = regconcat(st, [])
    {concats, st} = more_concats(st, [first])
    {{:and, concats}, st}
  end

  defp more_concats(st, acc) do
    case peek(st) do
      {{:m, ?&}, st} ->
        {concat, st} = regconcat(skip(st), [])
        more_concats(st, [concat | acc])

      {_, st} ->
        {Enum.reverse(acc), st}
    end
  end

  # concat: pieces, and the items that set a flag for the whole pattern
  defp regconcat(st, acc) do
    case peek(st) do
      {tok, st} when tok in [:eos, {:m, ?|}, {:m, ?&}, {:m, ?)}] ->
        {Enum.reverse(acc), st}

      {{:m, ?Z}, st} ->
        regconcat(skip_keepstart(%{st | icombine: true}), acc)

      {{:m, ?c}, st} ->
        regconcat(
          skip_keepstart(%{st | icase: if(st.icase == false, do: :both, else: st.icase || true)}),
          acc
        )

      {{:m, ?C}, st} ->
        regconcat(
          skip_keepstart(%{st | icase: if(st.icase in [true, :both], do: :both, else: false)}),
          acc
        )

      {{:m, c}, st} when c in ~c"vmMV" ->
        level = %{?v => 4, ?m => 3, ?M => 2, ?V => 1}[c]
        regconcat(%{skip_keepstart(st) | magic: level, cur: nil}, acc)

      {_, st} ->
        {piece, st} = regpiece(st)
        regconcat(st, [piece | acc])
    end
  end

  # piece: an atom and what may follow it
  defp regpiece(st) do
    {atom, st} = regatom(st)

    case peek(st) do
      {{:m, op}, st} when op in @multis ->
        st = skip(st)
        {piece, st} = multi(st, op, atom)

        # a multi cannot follow a multi
        case peek(st) do
          {{:m, next}, _} when next in @multis ->
            error("E871: (NFA regexp) Can't have a multi follow a multi")

          {_, st} ->
            {piece, st}
        end

      {_, st} ->
        {atom, st}
    end
  end

  defp multi(st, ?*, atom), do: {{:rep, atom, 0, :inf, true}, st}
  defp multi(st, ?+, atom), do: {{:rep, atom, 1, :inf, true}, st}
  defp multi(st, op, atom) when op in [?=, ??], do: {{:rep, atom, 0, 1, true}, st}

  # \{n,m}  \{n}  \{n,}  \{,m}  \{}  and the same after a - for "as few as possible"
  defp multi(st, ?{, atom) do
    {lazy, p} =
      case st.p do
        [?- | rest] -> {true, rest}
        rest -> {false, rest}
      end

    {min, after_min} = digits(p)

    {max, p} =
      case after_min do
        [?, | rest] ->
          case digits(rest) do
            {nil, rest} -> {:inf, rest}
            {max, rest} -> {max, rest}
          end

        rest ->
          {if(min, do: min, else: :inf), rest}
      end

    # either \{…} or \{…\}
    p = if match?([?\\ | _], p), do: tl(p), else: p

    case p do
      [?} | rest] ->
        min = min || 0
        {min, max} = if is_integer(max) and min > max, do: {max, min}, else: {min, max}
        {{:rep, atom, min, max, not lazy}, resume(st, rest)}

      _ ->
        error("E554: Syntax error in #{bs(st)}{...}")
    end
  end

  # \@=  \@!  \@>  \@<=  \@<!  and a limit before < as in \@123<=
  defp multi(st, ?@, atom) do
    {limit, p} = digits(st.p)
    st = %{st | p: p, cur: nil}
    {tok, st} = get(st)

    {kind, last, st} =
      case plain(tok) do
        ?= ->
          {:ahead, tok, st}

        ?! ->
          {:not_ahead, tok, st}

        ?> ->
          {:atomic, tok, st}

        ?< ->
          {tok, st} = get(st)

          case plain(tok) do
            ?= -> {:behind, tok, st}
            ?! -> {:not_behind, tok, st}
            _ -> {nil, tok, st}
          end

        _ ->
          {nil, tok, st}
      end

    if kind == nil, do: error("E869: (NFA) Unknown operator '\\@" <> shown(last))
    {{:look, kind, atom, limit}, st}
  end

  defp digits(p) do
    case Enum.split_while(p, &(&1 in ?0..?9)) do
      {[], rest} -> {nil, rest}
      {digits, rest} -> {List.to_integer(digits), rest}
    end
  end

  # atom
  defp regatom(st) do
    {tok, st} = get(st)

    case tok do
      {:m, ?^} ->
        {:bol, st}

      {:m, ?$} ->
        {:eol, st}

      {:m, ?<} ->
        {:bow, st}

      {:m, ?>} ->
        {:eow, st}

      {:m, ?_} ->
        underscore(st)

      # a dot with combining characters after it is those alone
      {:m, ?.} ->
        composed(st, nil, {:class, ?., false})

      {:m, c} when c in @class_chars ->
        {{:class, c, false}, st}

      {:m, ?n} ->
        {:nl, st}

      {:m, ?(} ->
        group(st, :paren)

      {:m, c} when c in @multis ->
        follows_nothing(st, c)

      {:m, ?~} ->
        tilde(st)

      {:m, c} when c in ?1..?9 ->
        backref(st, c - ?0)

      {:m, ?z} ->
        after_z(st)

      {:m, ?%} ->
        percent(st)

      {:m, ?[} ->
        collection(st, false)

      {:m, c} ->
        {{:lit, c}, st}

      :eos ->
        error("E865: (NFA) Regexp end encountered prematurely")

      c when is_integer(c) ->
        if composing?(c), do: composed(st, nil, c), else: composed(st, c, {:lit, c})
    end
  end

  # A character and the combining characters written after it are one item:
  # `{:composed, character, combining characters}`, the character nil where
  # they stand alone (at the start, or after a dot). With none after it, the
  # item is `plain`.
  defp composed(st, base, plain) do
    first = if is_integer(plain), do: [plain], else: []

    case Enum.split_while(st.p, &composing?/1) do
      {[], _} when first == [] -> {plain, st}
      {marks, rest} -> {{:composed, base, first ++ marks}, %{st | p: rest, cur: nil}}
    end
  end

  @doc "Whether a character is a combining one: an accent that goes on the character before it."
  @spec composing?(char) :: boolean
  def composing?(c), do: c >= 0x300 and String.match?(<<c::utf8>>, ~r/^\p{M}$/u)

  defp group(st, paren) do
    {tree, number, st} = reg(st, paren)
    {if(number, do: {:group, number, tree}, else: {:ncgroup, tree}), st}
  end

  defp follows_nothing(_st, c), do: error("E866: (NFA regexp) Misplaced #{<<c::utf8>>}")

  # a character as a message quotes it after an operator: the character and
  # the closing quote, or nothing at all at the end of the pattern
  defp shown(:eos), do: ""
  defp shown(tok), do: <<plain(tok)::utf8>> <> "'"

  # ~ is the last substitute string, to be matched as it is written
  defp tilde(%{tilde: nil}), do: error("E33: No previous substitute regular expression")

  defp tilde(st) do
    case String.to_charlist(st.tilde) do
      [] -> {{:ncgroup, {:alt, [{:and, [[]]}]}}, st}
      chars -> {{:ncgroup, {:alt, [{:and, [Enum.map(chars, &{:lit, &1})]}]}}, st}
    end
  end

  # A reference to a group that is not closed yet is a mistake, unless a
  # look-behind follows somewhere in the pattern (Vim lets it by then,
  # without looking further: the group may be the one looked behind for).
  defp backref(st, n) do
    cond do
      MapSet.member?(st.closed, n) -> {{:backref, n}, st}
      behind_follows?(st.p) -> {{:backref, n}, st}
      true -> error("E65: Illegal back reference")
    end
  end

  defp behind_follows?([?@, ?<, c | _]) when c in [?!, ?=], do: true
  defp behind_follows?([_ | rest]), do: behind_follows?(rest)
  defp behind_follows?([]), do: false

  # \_x: x with the end of line let in
  defp underscore(st) do
    {tok, st} = get(st)

    case plain(tok) do
      ?^ -> {:bol, st}
      ?$ -> {:eol, st}
      ?[ -> collection(st, true)
      c when c in @class_chars -> {{:class, c, true}, st}
      :eos -> error("E865: (NFA) Regexp end encountered prematurely")
      c -> error("E877: (NFA regexp) Invalid character class: #{c}")
    end
  end

  defp after_z(st) do
    {tok, st} = get(st)

    case plain(tok) do
      ?s -> {repeatable(st, :zs, "\\zs"), st}
      ?e -> {repeatable(st, :ze, "\\ze"), st}
      ?( -> error("E66: \\z( not allowed here")
      c when c in ?1..?9 -> error("E67: \\z1 - \\z9 not allowed here")
      _ -> error("E867: (NFA) Unknown operator '\\z" <> shown(tok))
    end
  end

  # \zs and \ze match nothing: there is nothing to repeat
  defp repeatable(st, atom, name) do
    case peek(st) do
      {{:m, c}, _} when c in @multis -> error("E888: (NFA regexp) cannot repeat #{name}")
      _ -> atom
    end
  end

  defp percent(st) do
    {tok, st} = get(st)

    case plain(tok) do
      ?( -> group(st, :nparen)
      ?^ -> {:bof, st}
      ?$ -> {:eof, st}
      ?# -> cursor_or_engine(st)
      ?V -> {:visual, st}
      ?C -> {:composing, st}
      ?[ -> optional_sequence(st)
      c when c in ~c"doxuU" -> code(st, c)
      c when c in ?0..?9 or c in [?<, ?>, ?', ?.] -> position(st, c)
      _ -> error("E867: (NFA) Unknown operator '\\%" <> shown(tok))
    end
  end

  # \%#=1 chooses an engine: at the very start of the pattern, where it is
  # taken off before the pattern is read. Anywhere else it is a mistake.
  defp cursor_or_engine(%{p: [?=, c | _]}) when c in ?0..?2,
    do: error("E1281: Atom '\\%#=#{<<c::utf8>>}' must be at the start of the pattern")

  defp cursor_or_engine(st), do: {:cursor, st}

  # \%[abc]: a, then perhaps b, then perhaps c
  defp optional_sequence(st), do: sequence(st, [])

  defp sequence(st, acc) do
    case peek(st) do
      {?], st} ->
        if acc == [], do: error("E70: Empty #{bs(st)}%[]")
        {{:optseq, Enum.reverse(acc)}, skip(st)}

      {:eos, st} ->
        error("E69: Missing ] after #{bs(st)}%[")

      {_, st} ->
        {atom, st} = regatom(st)
        sequence(st, [atom | acc])
    end
  end

  # \%d123  \%o40  \%x2a  \%u20ac  \%U1234abcd: a character by its number
  defp code(st, kind) do
    {number, rest} = number(kind, st.p)
    if number == nil, do: error("E678: Invalid character after #{bs(st)}%[dxouU]")
    # character 0 is how Vim keeps an end of line inside a line
    {{:lit, if(number == 0, do: 10, else: number)}, resume(st, rest)}
  end

  defp number(?d, p), do: digits(p)

  defp number(?o, p) do
    {taken, rest} = take_octal(p, [], 0)
    {if(taken == [], do: nil, else: List.to_integer(taken, 8)), rest}
  end

  defp number(?x, p), do: hex(p, 2)
  defp number(?u, p), do: hex(p, 4)
  defp number(?U, p), do: hex(p, 8)

  defp take_octal([c | rest], acc, value) when c in ?0..?7 and length(acc) < 3 and value < 0o40,
    do: take_octal(rest, acc ++ [c], value * 8 + c - ?0)

  defp take_octal(rest, acc, _value), do: {acc, rest}

  defp hex(p, max) do
    {taken, rest} = take_hex(p, max, [])
    {if(taken == [], do: nil, else: List.to_integer(taken, 16)), rest}
  end

  defp take_hex([c | rest], n, acc) when n > 0 and (c in ?0..?9 or c in ?a..?f or c in ?A..?F),
    do: take_hex(rest, n - 1, acc ++ [c])

  defp take_hex(rest, _n, acc), do: {acc, rest}

  # \%23l  \%<23l  \%>23l  and c and v for l; \%.l for the cursor's;
  # \%'m  \%<'m  \%>'m for a mark
  defp position(st, c) do
    {cmp, c, st} =
      case c do
        ?< -> next(st, :lt)
        ?> -> next(st, :gt)
        _ -> {:eq, c, st}
      end

    {cursor?, c, st} =
      if plain(c) == ?. do
        {tok, st} = get(st)
        {true, tok, st}
      else
        {false, c, st}
      end

    # the first digit, for the message about a number after the dot
    digit = if is_integer(c) and c in ?0..?9, do: c
    {n, c, st} = number_at(st, c, nil)

    cond do
      cursor? and digit != nil ->
        error("E1204: No Number allowed after .: '\\%#{<<digit::utf8>>}'")

      plain(c) in [?l, ?c, ?v] and (cursor? or n != nil) ->
        kind = %{?l => :lnum, ?c => :col, ?v => :vcol}[plain(c)]
        {{kind, if(cursor?, do: :cursor, else: n), cmp}, st}

      plain(c) in [?l, ?c, ?v] ->
        error("E1273: (NFA regexp) missing value in '\\%#{<<plain(c)::utf8>>}'")

      plain(c) == ?' and n in [nil, 0] ->
        # a mark with no name after it is a mark that is nowhere
        case get(st) do
          {:eos, st} -> {{:mark, "", cmp}, st}
          {mark, st} -> {{:mark, <<plain(mark)::utf8>>, cmp}, st}
        end

      true ->
        error("E867: (NFA) Unknown operator '\\%" <> shown(c))
    end
  end

  defp next(st, tag) do
    {tok, st} = get(st)
    {tag, tok, st}
  end

  defp number_at(st, c, n) when c in ?0..?9 do
    {tok, st} = get(st)
    number_at(st, tok, (n || 0) * 10 + c - ?0)
  end

  defp number_at(st, c, n), do: {n, c, st}

  # ── [...] ───────────────────────────────────────────────────────────────

  # The `[` has been taken. With no `]` to close it, it was an ordinary `[`.
  defp collection(st, nl?) do
    case closing(st.p) do
      # with no ] to close it, the [ is an ordinary character (and so is \_[)
      nil ->
        {{:lit, ?[}, st}

      _ ->
        {negated, p} =
          case st.p do
            [?^ | rest] -> {true, rest}
            rest -> {false, rest}
          end

        # at the start ] and - are themselves
        {items, start, p} =
          case p do
            [c | rest] when c in [?], ?-] -> {[c], c, rest}
            rest -> {[], nil, rest}
          end

        {items, nl?, rest} = items(p, items, start, nl?)
        # (combining characters after the ] go with it, and are not looked for)
        {{:coll, negated, Enum.reverse(items), nl?},
         resume(st, Enum.drop_while(rest, &composing?/1))}
    end
  end

  # Whether there is a ] that closes the collection (Vim's skip_anyof).
  defp closing(p) do
    p = if match?([?^ | _], p), do: tl(p), else: p
    p = if match?([c | _] when c in [?], ?-], p), do: tl(p), else: p
    closing_from(p)
  end

  defp closing_from([]), do: nil
  defp closing_from([?] | rest]), do: rest
  defp closing_from([?-, c | rest]) when c != ?], do: closing_from(rest)
  defp closing_from([?\\, c | rest]) when c in ~c"]^-n\\rtebdoxuU", do: closing_from(rest)

  defp closing_from([?[ | _] = p) do
    case bracketed(p) do
      {_, rest} -> closing_from(rest)
      nil -> closing_from(tl(p))
    end
  end

  defp closing_from([_ | rest]), do: closing_from(rest)

  # [:name:]  [=x=]  [.x.]
  defp bracketed([?[, ?: | rest]) do
    Enum.find_value(@names, fn name ->
      chars = String.to_charlist(name <> ":]")
      if List.starts_with?(rest, chars), do: {{:named, name}, Enum.drop(rest, length(chars))}
    end)
  end

  defp bracketed([?[, ?=, c, ?=, ?] | rest]), do: {{:equivalent, c}, rest}
  defp bracketed([?[, ?., c, ?., ?] | rest]), do: {c, rest}
  defp bracketed(_), do: nil

  defp items([?] | rest], acc, _start, nl?), do: {acc, nl?, rest}
  defp items([], _acc, _start, _nl?), do: error("E769: Missing ] after [")

  defp items([?- | rest], acc, start, nl?) do
    # the - is itself at the end, after a range or a class, and before \n
    if match?([?] | _], rest) or rest == [] or start == nil or match?([?\\, ?n | _], rest) do
      items(rest, [?- | acc], ?-, nl?)
    else
      {stop, rest} =
        case bracketed(rest) do
          {c, after_it} when is_integer(c) -> {c, after_it}
          _ -> {hd(rest), tl(rest)}
        end

      {stop, rest} = if stop == ?\\, do: escaped_number(rest), else: {stop, rest}
      if start > stop, do: error("E944: Reverse range in character class")

      items(rest, [{:range, start, stop} | tl(acc)], nil, nl?)
    end
  end

  defp items([?\\, ?n | rest], acc, _start, _nl?), do: items(rest, acc, nil, true)

  defp items([?\\, c | rest], acc, _start, nl?) when c in ~c"doxuU" do
    {code, rest} = escaped_number([c | rest])
    code = if code == 0, do: 10, else: code
    items(rest, [code | acc], code, nl?)
  end

  defp items([?\\, c | rest], acc, _start, nl?) when c in ~c"]^-\\rteb" do
    code = Map.get(%{?r => 13, ?t => 9, ?e => 27, ?b => 8}, c, c)
    items(rest, [code | acc], code, nl?)
  end

  defp items([?[ | _] = p, acc, _start, nl?) do
    case bracketed(p) do
      {c, rest} when is_integer(c) -> items(rest, [c | acc], nil, nl?)
      {item, rest} -> items(rest, [item | acc], nil, nl?)
      # an ordinary [, which may begin a range
      nil -> items(tl(p), [?[ | acc], ?[, nl?)
    end
  end

  defp items([c | rest], acc, _start, nl?), do: items(rest, [c | acc], c, nl?)

  # after a backslash in a collection: d123 o40 x20 u20AC U…; a number that
  # is not there leaves the backslash to stand for itself
  defp escaped_number([kind | rest] = p) when kind in ~c"doxuU" do
    case number(kind, rest) do
      {nil, _} -> {?\\, p}
      {code, rest} -> {code, rest}
    end
  end

  defp escaped_number(p), do: {?\\, p}
end
