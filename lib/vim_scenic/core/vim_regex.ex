defmodule VimScenic.Core.VimRegex do
  @moduledoc """
  Patterns in Vim's syntax: what `/`, `?`, `:s` and `*` take.

  A pattern is read as Vim reads it (`VimScenic.Core.VimRegex.Parser`) and
  written out as a pattern for PCRE, which does the matching. What PCRE has
  no word for is done around it:

    * `\\zs` and `\\ze` leave a mark where they stood, and the match is
      taken to begin or end there.
    * `\\&` is a look ahead: `a\\&b` is `b` where `a` also matches.
    * `^` and `$` are anchors only where Vim says they are, and `.` and the
      classes do not match an end of line unless written `\\_.`, `\\_s`.
    * `\\<`, `\\>`, `\\k`, `\\i`, `\\f`, `\\p` and the named classes take the
      characters Vim's take (`priv/regex_classes.exs`, from Neovim itself).
    * `\\l` and `\\u` keep to their case whatever `'ignorecase'` says, as
      Vim's do, while `[a-z]` does not.
    * `\\%23l`, `\\%23c`, `\\%23v`, `\\%#`, `\\%V` and `\\%'m` depend on
      where in the buffer the match is tried, so the pattern for PCRE is
      written for the line it is tried on (`t:context/0`).
    * A look-behind is given the longest length PCRE can bound (255
      characters, or the limit written in `\\@3<=`).
    * In text that has combining characters, a class matches a character
      with its accents, a character written out does not match one that has
      an accent more, and a match does not end inside a character.

  Finding is Vim's too, not PCRE's: `search/5` looks through a line as
  Vim's `searchit` does, `substitutions/4` steps through it as `do_sub`
  does (a match of nothing counts once in a place; a match across lines
  joins them, and what is left is looked through with the replacement
  before it), and `highlights/4` is what `'hlsearch'` shows.

  `compile/2` is total: a pattern is either refused, with the message
  Neovim gives, or matched. A pattern that can match an end of line
  (`\\n`, `\\_.`) is matched against the lines joined; any other against one
  line at a time. The position items in a pattern that crosses lines are
  refused for now.

  One match may take the steps `'maxmempattern'` allows and no more
  (`E363`), and highlighting gives up at `ctx[:deadline]`: PCRE goes back
  over its steps where Vim's engine does not, and a pattern such as
  `\\(a\\+\\)\\+$` would otherwise hold the editor.

  Columns are counted in characters, as everywhere in the core.

  Where Vim's own answer comes from the order its engine tries things in
  (a `\\ze` inside a look-ahead, alternatives that can match nothing next
  to `^` or `\\<`, what a group took in a repeat that matched nothing the
  last time round), the answer here is PCRE's. `docs/parity`'s step 0.5
  names them, and `test/oracle/regex_test.exs` counts them.
  """

  alias VimScenic.Core.Text
  alias VimScenic.Core.VimRegex.Parser

  defstruct [
    :source,
    :tree,
    :icase,
    :icombine,
    :multiline,
    :contextual,
    :regex,
    :names,
    :groups,
    :limit,
    :hasnl,
    :composed
  ]

  @type t :: %__MODULE__{}

  defmodule Error do
    @moduledoc "A pattern was stopped: it took more steps than it is allowed."
    defexception [:message]
  end

  @typedoc """
  Where a pattern is tried: the number of the line (from 0), and what the
  position items are measured against. All but `:line` may be left out.
  `:cursor_byte` and `:cursor_vcol` are the cursor's column in bytes and in
  screen columns, from 1 (`\\%.c`, `\\%.v`). `:visual` is the Visual area,
  or the last there was: its two ends and its kind, and for a block the
  ends are `{line, screen column}` of its corners, top left and bottom
  right. `:deadline` is a monotonic time in milliseconds after which
  matching is given up, and `:interrupt` a function asked between lines
  whether to give up now (Ctrl-C): a search then answers `{:error,
  "Interrupted"}`.
  """
  @type context :: %{
          optional(:line) => non_neg_integer,
          optional(:cursor) => Text.pos(),
          optional(:cursor_byte) => pos_integer,
          optional(:cursor_vcol) => pos_integer,
          optional(:marks) => %{String.t() => Text.pos()},
          optional(:visual) => {Text.pos(), Text.pos(), :char | :line | :block} | nil,
          optional(:tabstop) => pos_integer,
          optional(:deadline) => integer,
          optional(:interrupt) => (-> boolean) | nil
        }

  @typedoc "A match: where it starts and ends in characters, and what each group took."
  @type match :: %{from: non_neg_integer, to: non_neg_integer, groups: %{pos_integer => String.t()}}

  @table Path.join(:code.priv_dir(:vim_scenic), "regex_classes.exs")
  @external_resource @table
  @data @table |> Code.eval_file() |> elem(0)

  # ── character classes, written for PCRE ─────────────────────────────────

  esc = fn c -> "\\x{" <> Integer.to_string(c, 16) <> "}" end

  inside = fn ranges ->
    Enum.map_join(ranges, fn
      {a, a} -> esc.(a)
      {a, b} -> esc.(a) <> "-" <> esc.(b)
    end)
  end

  without_digits = fn ranges ->
    Enum.flat_map(ranges, fn {a, b} ->
      cond do
        b < ?0 or a > ?9 -> [{a, b}]
        true -> Enum.reject([{a, ?0 - 1}, {?9 + 1, b}], fn {x, y} -> x > y end)
      end
    end)
  end

  @option_classes (for {letter, ranges} <- @data.classes, into: %{} do
                     {letter, inside.(ranges)}
                   end)
                  |> Map.merge(
                    for {letter, ranges} <- @data.classes, into: %{} do
                      {String.upcase(letter), inside.(without_digits.(ranges))}
                    end
                  )

  @named for {name, ranges} <- @data.named, into: %{}, do: {name, inside.(ranges)}
  @keyword @option_classes["k"]

  # each character that has equivalents, with the characters equal to it
  @equivalents (for {_letter, ranges} <- @data.equivalents,
                    {a, b} <- ranges,
                    c <- a..b,
                    into: %{} do
                  {c, inside.(ranges)}
                end)

  # the classes that are the same whatever the options are
  @simple %{
    ?s => " \\t",
    ?d => "0-9",
    ?x => "0-9A-Fa-f",
    ?o => "0-7",
    ?w => "0-9A-Za-z_",
    ?h => "A-Za-z_",
    ?a => "A-Za-z",
    ?l => "a-z",
    ?u => "A-Z"
  }

  # ── compiling ───────────────────────────────────────────────────────────

  # how many steps of matching a kilobyte of 'maxmempattern' stands for
  @steps 2000

  @doc """
  Compile a pattern. `opts`: `ignorecase:` and `smartcase:` (the options;
  `\\c` and `\\C` in the pattern override them), `magic:` (on unless said),
  `tilde:` the last substitute string, for `~`, and `maxmempattern:` (the
  option: how far one match may go before it is given up, `E363`).

  Returns `{:ok, pattern}`, or `{:error, message}` with Vim's message for a
  pattern that is not one.
  """
  @spec compile(String.t(), keyword) :: {:ok, t} | {:error, String.t()}
  def compile(source, opts \\ []) when is_binary(source) do
    with {:ok, tree, flags} <- Parser.parse(source, Keyword.take(opts, [:magic, :tilde])) do
      icase =
        case flags.icase do
          nil -> !!opts[:ignorecase] and not (!!opts[:smartcase] and uppercase?(source, opts))
          set -> set
        end

      re = %__MODULE__{
        source: source,
        tree: tree,
        icase: icase,
        icombine: flags.icombine,
        multiline: any?(tree, &crosses_lines?/1),
        contextual: any?(tree, &positional?/1),
        groups: flags.groups,
        hasnl: any?(tree, &has_newline?/1),
        limit: (opts[:maxmempattern] || 1000) * @steps
      }

      cond do
        re.multiline and re.contextual ->
          {:error,
           "A position item (\\%l, \\%c, \\%v, \\%#, \\%V, \\%') in a pattern that crosses lines is not in this version"}

        re.contextual ->
          # written for each line it is tried on; a first writing finds what PCRE refuses
          with {:ok, _} <- build(re, %{line: 0, text: ""}), do: {:ok, re}

        true ->
          # written twice: plainly, and for text with combining characters
          with {:ok, {regex, names}} <- build(re, nil),
               {:ok, {composed, _}} <- build(re, nil, nil, true),
               do: {:ok, %{re | regex: regex, composed: composed, names: names}}
      end
    end
  end

  @doc """
  What the position items are measured against, for a cursor in a text:
  where it is in characters, in bytes and in screen columns. `opts`:
  `tabstop:`, and `marks:`, `visual:` and `deadline:` as in `t:context/0`.
  """
  @spec context(Text.t(), Text.pos(), keyword) :: context
  def context(text, {l, c} = cursor, opts \\ []) do
    line = Text.line!(text, l)
    tab = opts[:tabstop] || 8

    Map.merge(
      %{
        cursor: cursor,
        cursor_byte: byte_size(String.slice(line, 0, c)) + 1,
        cursor_vcol: Enum.at(starts(line, tab), c) || 1,
        tabstop: tab
      },
      Map.new(Keyword.take(opts, [:marks, :visual, :deadline, :interrupt]))
    )
  end

  @doc "Whether the pattern can match an end of line, and so is matched against lines joined."
  @spec multiline?(t) :: boolean
  def multiline?(%__MODULE__{multiline: multiline}), do: multiline

  @doc """
  A text as a pattern that matches it and nothing else: every character is
  itself (`\\V`).
  """
  @spec escape(String.t()) :: String.t()
  def escape(text), do: "\\V" <> String.replace(text, "\\", "\\\\")

  @doc """
  The pattern `*` and `#` make of the text under the cursor (Vim's
  `nv_ident`): the text with what means something in a pattern escaped,
  between `\\<` and `\\>` at the ends that are keyword characters. With
  `whole: false` (`g*`, `g#`) the word may be part of a longer one.

  Searching forward a `/` is escaped too, as it would end the pattern typed
  after `/`.
  """
  @spec word(String.t(), :forward | :backward, keyword) :: String.t()
  def word(text, dir, opts \\ []) do
    special = if dir == :forward, do: ~c"/.*~[^$\\", else: ~c".*~[^$\\"

    escaped =
      for <<c::utf8 <- text>>, into: "" do
        if c in special, do: <<?\\, c::utf8>>, else: <<c::utf8>>
      end

    whole? = Keyword.get(opts, :whole, true)
    first = if whole? and keyword?(String.first(text)), do: "\\<", else: ""
    last = if whole? and keyword?(String.last(text)), do: "\\>", else: ""
    first <> escaped <> last
  end

  @keyword_ranges @data.classes["k"]

  @doc "Whether a character is a keyword character (`\\k`, with `'iskeyword'` as Neovim starts with)."
  @spec keyword?(String.t() | nil) :: boolean
  def keyword?(<<c::utf8, _::binary>>),
    do: Enum.any?(@keyword_ranges, fn {a, b} -> c >= a and c <= b end)

  def keyword?(_), do: false

  # 'smartcase': a capital letter in the pattern, not counting the one in
  # `\S` or `\%V` (Vim's pat_has_uppercase).
  defp uppercase?(source, opts) do
    magic = if Keyword.get(opts, :magic, true), do: 3, else: 2
    upper?(String.to_charlist(source), final_magic(String.to_charlist(source), magic))
  end

  defp final_magic([?\\, c | rest], magic) do
    final_magic(rest, Map.get(%{?v => 4, ?m => 3, ?M => 2, ?V => 1}, c, magic))
  end

  defp final_magic([_ | rest], magic), do: final_magic(rest, magic)
  defp final_magic([], magic), do: magic

  defp upper?([], _magic), do: false
  defp upper?([?\\, c, _ | rest], magic) when magic <= 3 and c in [?_, ?%], do: upper?(rest, magic)
  defp upper?([?\\, _ | rest], magic) when magic <= 3, do: upper?(rest, magic)
  defp upper?([?\\], _magic), do: false
  defp upper?([c, _ | rest], 4) when c in [?%, ?_], do: upper?(rest, 4)

  defp upper?([c | rest], magic) do
    char = <<c::utf8>>
    (String.upcase(char) == char and String.downcase(char) != char) or upper?(rest, magic)
  end

  # ── looking through the tree ────────────────────────────────────────────

  defp any?({:alt, branches}, fun), do: Enum.any?(branches, &any?(&1, fun))

  defp any?({:and, concats}, fun),
    do: Enum.any?(concats, fn pieces -> Enum.any?(pieces, &any?(&1, fun)) end)

  defp any?({:rep, atom, _, _, _} = node, fun), do: fun.(node) or any?(atom, fun)
  defp any?({:look, _, atom, _} = node, fun), do: fun.(node) or any?(atom, fun)
  defp any?({:group, _, tree} = node, fun), do: fun.(node) or any?(tree, fun)
  defp any?({:ncgroup, tree} = node, fun), do: fun.(node) or any?(tree, fun)
  defp any?({:optseq, atoms} = node, fun), do: fun.(node) or Enum.any?(atoms, &any?(&1, fun))
  defp any?(node, fun), do: fun.(node)

  defp crosses_lines?(:nl), do: true
  defp crosses_lines?(:bof), do: true
  defp crosses_lines?(:eof), do: true
  defp crosses_lines?({:class, _, true}), do: true
  defp crosses_lines?({:coll, _, _, true}), do: true
  defp crosses_lines?({:lit, 10}), do: true

  defp crosses_lines?({:coll, false, items, _}),
    do: Enum.any?(items, &(&1 == 10 or match?({:range, a, b} when a <= 10 and b >= 10, &1)))

  defp crosses_lines?(_), do: false

  # What Vim itself counts as a pattern of several lines (its RF_HASNL and
  # RF_LOOKBH): `\n`, a class with `\_`, a look-behind. Not a collection
  # with `\_`: `:s` goes by this where it decides whether a line is done.
  defp has_newline?(:nl), do: true
  defp has_newline?({:class, _, true}), do: true
  defp has_newline?({:look, kind, _, _}) when kind in [:behind, :not_behind], do: true
  defp has_newline?(_), do: false

  defp positional?(node) when node in [:cursor, :visual], do: true
  defp positional?({kind, _, _}) when kind in [:mark, :lnum, :col, :vcol], do: true
  defp positional?(_), do: false

  # ── writing the pattern for PCRE ────────────────────────────────────────

  # The compiled pattern and the names of what to ask it for: the marks
  # `\zs` and `\ze` left, and the groups.
  defp build(%__MODULE__{} = re, ctx, edge \\ nil, composed \\ false) do
    {body, st} =
      emit(re.tree, %{
        zs: [],
        ze: [],
        marks: 0,
        ctx: ctx,
        icombine: re.icombine,
        groups: re.groups,
        aside: false,
        edge: edge,
        composed: composed
      })

    # the marks, by name, in the order they stand in the pattern
    zs = Enum.reverse(st.zs)
    ze = Enum.reverse(st.ze)
    groups = for n <- 1..re.groups//1, do: "g#{n}"
    # In text with combining characters a match begins at a character and
    # ends at one: not between a letter and the combining characters that
    # are part of it (Vim: "that is not really a match"), unless they are
    # ignored (\\Z).
    body =
      if composed and not re.icombine,
        do: ["(?:(?!\\p{M})|(?<![^\\n]))(?:", body, ")(?!\\p{M})"],
        else: body

    source = IO.iodata_to_binary(body)

    case Regex.compile(source, if(re.icase, do: "ui", else: "u")) do
      {:ok, regex} ->
        {:ok, {regex, %{zs: zs, ze: ze, groups: groups}}}

      {:error, {reason, _at}} ->
        {:error, refusal(to_string(reason))}
    end
  catch
    {:regex_error, message} -> {:error, message}
  end

  defp refusal(reason) do
    cond do
      reason =~ "lookbehind" or reason =~ "look-behind" ->
        "A look-behind (\\@<= or \\@<!) with no limit to its length is not in this version"

      reason =~ "too large" or reason =~ "too big" or reason =~ "too complicated" ->
        "E363: Pattern uses more memory than 'maxmempattern'"

      true ->
        "E486: Pattern not found (#{reason})"
    end
  end

  defp emit({:alt, branches}, st) do
    {parts, st} = Enum.map_reduce(branches, st, &emit/2)
    {Enum.intersperse(parts, "|"), st}
  end

  # every concat but the last is looked ahead for; the last is what matches
  defp emit({:and, concats}, st) do
    {ahead, [last]} = Enum.split(concats, -1)

    {looks, st} =
      Enum.map_reduce(ahead, st, fn pieces, st ->
        {body, st} = aside(st, &emit_concat(pieces, &1))
        {["(?=", body, ")"], st}
      end)

    {body, st} = emit_concat(last, st)
    {[looks, body], st}
  end

  # x\\{0} is nothing at all
  defp emit({:rep, _atom, _min, 0, _greedy}, st), do: {"", st}

  defp emit({:rep, atom, min, max, greedy}, st) do
    {body, st} = emit(atom, st)
    lazy = if greedy, do: "", else: "?"

    # one character's worth needs no group round it, and PCRE counts it far
    # more cheaply without
    body =
      case atom do
        {:lit, _} -> if st.icombine, do: ["(?:", body, ")"], else: body
        {:class, _, _} when not st.composed -> body
        {:coll, _, _, _} when not st.composed -> body
        _ -> ["(?:", body, ")"]
      end

    counts =
      for {n, m} <- counts(min, max) do
        count =
          case {n, m} do
            {0, :inf} -> "*"
            {1, :inf} -> "+"
            {0, 1} -> "?"
            {n, :inf} -> "{#{n},}"
            {n, n} -> "{#{n}}"
            {n, m} -> "{#{n},#{m}}"
          end

        [body, count, lazy]
      end

    {["(?:", counts, ")"], st}
  end

  # A look-behind may be no longer than PCRE can bound: 255 characters, or
  # the limit written before it (`\\@3<=`). What repeats without end in it
  # is cut to fit, and one that cannot be as short as its limit never
  # matches.
  defp emit({:look, kind, atom, limit}, st) when kind in [:behind, :not_behind] do
    budget = min(limit || 255, 255)
    {shortest, longest} = extent(atom)

    if shortest > budget do
      {if(kind == :behind, do: "(?!)", else: "(?:)"), st}
    else
      atom = if longest == :inf or longest > budget, do: fit(atom, budget), else: atom
      # (what is looked behind for has to have a longest length, so in it a
      # character is one code point)
      {body, inner} = aside(%{st | composed: false}, &emit(atom, &1))
      st = %{inner | composed: st.composed}
      {[if(kind == :behind, do: "(?<=", else: "(?<!"), body, ")"], st}
    end
  end

  defp emit({:look, kind, atom, _limit}, st) do
    {body, st} = aside(st, &emit(atom, &1))

    open =
      case kind do
        :ahead -> "(?="
        :not_ahead -> "(?!"
        :atomic -> "(?>"
      end

    {[open, body, ")"], st}
  end

  defp emit({:group, n, tree}, st) do
    {body, st} = emit(tree, st)
    {["(?<g#{n}>", body, ")"], st}
  end

  defp emit({:ncgroup, tree}, st) do
    {body, st} = emit(tree, st)
    {["(?:", body, ")"], st}
  end

  # a group that took no part is the empty text to Vim, and no match to PCRE
  # (and a group there is none of is the empty text too)
  defp emit({:backref, n}, %{groups: groups} = st) when n > groups, do: {"", st}
  defp emit({:backref, n}, st), do: {"(?(<g#{n}>)\\k<g#{n}>)", st}

  defp emit({:optseq, atoms}, st) do
    {parts, st} = Enum.map_reduce(atoms, st, &emit/2)
    {List.foldr(parts, [], fn part, rest -> ["(?:", part, rest, ")?"] end), st}
  end

  # With \\Z, combining characters count for nothing: those of the pattern
  # are left out, and any number of them may follow a character of the text.
  defp emit({:lit, c}, %{icombine: true} = st) do
    if String.match?(<<c::utf8>>, ~r/^\p{M}$/u), do: {"", st}, else: {[lit(c), "\\p{M}*"], st}
  end

  defp emit({:lit, c}, st), do: {lit(c), st}
  # \\%C: a combining character, when there is one here
  # A character written with combining characters after it matches one that
  # has them all, in any order, and may have more; written alone (or after
  # a dot) they match any character that has them. The character itself is
  # matched as written, whatever 'ignorecase' says. With \\Z a character's
  # combining characters are not looked at.
  defp emit({:composed, base, marks}, st) do
    has = for m <- marks, do: ["(?=\\p{M}{0,8}?", lit(m), ")"]

    body =
      cond do
        base == nil -> ["(?!\\p{M})[^\\n]", has]
        st.icombine -> ["(?-i:", lit(base), ")"]
        true -> ["(?-i:", lit(base), ")", has]
      end

    {["(?:", body, "\\p{M}{0,8}+)"], st}
  end

  defp emit(:composing, st), do: {"\\p{M}*+", st}
  # The start of a line: no character of a line before it. (After the line
  # break of the last line too, which `^` in PCRE is not.)
  defp emit(:bol, %{edge: nil} = st), do: {"(?<![^\\n])", st}
  defp emit(:eol, st), do: {"(?m:$)", st}
  defp emit(:bow, %{edge: nil} = st), do: {["(?<![", @keyword, "])(?=[", @keyword, "])"], st}
  defp emit(:eow, %{edge: nil} = st), do: {["(?<=[", @keyword, "])(?![", @keyword, "])"], st}

  # With an `edge`, what stands before the place matching starts from (\G)
  # is not what the text has there but what is said: `{line_start?,
  # keyword?}`. That is how `:s` goes on after a match of several lines:
  # with what it put in place of them before it.
  defp emit(:bol, %{edge: {start?, _}} = st),
    do: {["(?:(?!\\G)(?<![^\\n])|\\G", yes(start?), ")"], st}

  defp emit(:bow, %{edge: {_, keyword?}} = st),
    do: {["(?:(?!\\G)(?<![", @keyword, "])|\\G", yes(not keyword?), ")(?=[", @keyword, "])"], st}

  defp emit(:eow, %{edge: {_, keyword?}} = st),
    do: {["(?:(?!\\G)(?<=[", @keyword, "])|\\G", yes(keyword?), ")(?![", @keyword, "])"], st}

  # \\zs and \\ze say where the match begins and ends only on the way of
  # the match itself: in what is looked ahead or behind for, in `\\@>`, and
  # in the concats before a `\\&`, they say nothing
  defp emit(mark, %{aside: true} = st) when mark in [:zs, :ze], do: {"", st}
  defp emit(:zs, st), do: mark(st, :zs)
  defp emit(:ze, st), do: mark(st, :ze)
  # the lines are joined with a line break after each, the last too
  defp emit(:bof, st), do: {"\\A", st}
  defp emit(:eof, st), do: {"(?=\\n\\z)", st}
  defp emit(:nl, st), do: {"\\n", st}

  defp emit({:class, ?., false}, st), do: {whole(st, "."), st}
  defp emit({:class, ?., true}, st), do: {["(?:", whole(st, "."), "|\\n)"], st}

  defp emit({:class, c, nl?}, st) do
    lower = if c in ?A..?Z, do: c + 32, else: c
    negated = c in ?A..?Z and lower in Map.keys(@simple)

    set =
      cond do
        is_map_key(@simple, lower) -> @simple[lower]
        true -> @option_classes[<<c::utf8>>]
      end

    body =
      cond do
        negated and nl? -> ["[^", set, "]"]
        negated -> ["[^", set, "\\n]"]
        nl? -> ["[", set, "\\n]"]
        true -> ["[", set, "]"]
      end

    # \l and \u keep to their case whatever 'ignorecase' says
    {whole(st, if(lower in [?l, ?u], do: ["(?-i:", body, ")"], else: body)), st}
  end

  # In a collection [:upper:] and [:lower:] keep to their case whatever
  # 'ignorecase' says, and everything else follows it; so the two kinds are
  # written apart.
  defp emit({:coll, negated, items, nl?}, st) do
    {fixed, fold} = Enum.split_with(items, &(&1 in [{:named, "upper"}, {:named, "lower"}]))
    fixed = Enum.map(fixed, &item/1)
    fold = Enum.map(fold, &item/1)
    any = if nl?, do: "(?:.|\\n)", else: "."

    body =
      cond do
        fixed == [] and negated and nl? -> ["[^", fold, "]"]
        fixed == [] and negated -> ["[^", fold, "\\n]"]
        fixed == [] and nl? -> ["[", fold, "\\n]"]
        fixed == [] -> ["[", fold, "]"]
        negated and fold == [] -> ["(?:(?!(?-i:[", fixed, "]))", any, ")"]
        negated -> ["(?:(?![", fold, "])(?!(?-i:[", fixed, "]))", any, ")"]
        fold == [] and nl? -> ["(?:\\n|(?-i:[", fixed, "]))"]
        fold == [] -> ["(?-i:[", fixed, "])"]
        nl? -> ["(?:[", fold, "\\n]|(?-i:[", fixed, "]))"]
        true -> ["(?:[", fold, "]|(?-i:[", fixed, "]))"]
      end

    {whole(st, body), st}
  end

  # the items that depend on where the match is tried
  defp emit(node, %{ctx: ctx} = st)
       when node in [:cursor, :visual] or elem(node, 0) in [:mark, :lnum, :col, :vcol] do
    {where(node, ctx || %{line: 0, text: ""}), st}
  end

  # PCRE counts to 65535: a larger count is written as several, one after
  # another
  @most 65_535
  defp counts(min, max) when min > @most,
    do: [{@most, @most} | counts(min - @most, less(max, @most))]

  defp counts(min, max) when is_integer(max) and max > @most,
    do: [{min, @most} | counts(0, max - @most)]

  defp counts(min, max), do: [{min, max}]

  defp less(:inf, _n), do: :inf
  defp less(max, n), do: max - n

  # an empty group with a name, to ask afterwards where it stood; the number
  # says which mark of the pattern it is, counting both kinds
  defp mark(st, kind) do
    n = st.marks + 1
    name = "#{kind}#{n}"
    {["(?<", name, ">)"], st |> Map.put(:marks, n) |> Map.update!(kind, &[{name, n} | &1])}
  end

  # What matches one character matches the combining characters that are
  # part of it too (in the writing for text that has them): `.` matches a
  # letter with its accent. A character written out in the pattern does
  # not, and so "a" does not match in an a with an accent.
  defp whole(%{composed: true}, body), do: ["(?:", body, "\\p{M}*+)"]
  defp whole(_st, body), do: body

  defp yes(true), do: ""
  defp yes(false), do: "(?!)"

  # write something that is off the way of the match
  defp aside(st, fun) do
    {body, inner} = fun.(%{st | aside: true})
    {body, %{inner | aside: st.aside}}
  end

  defp emit_concat(pieces, st) do
    {parts, st} = Enum.map_reduce(pieces, st, &emit/2)
    {parts, st}
  end

  defp lit(c) when c in ?a..?z or c in ?A..?Z or c in ?0..?9, do: <<c>>
  defp lit(c), do: "\\x{" <> Integer.to_string(c, 16) <> "}"

  defp item(c) when is_integer(c), do: "\\x{" <> Integer.to_string(c, 16) <> "}"
  defp item({:range, a, b}), do: [item(a), "-", item(b)]
  defp item({:named, name}), do: Map.fetch!(@named, name)
  defp item({:equivalent, c}), do: Map.get(@equivalents, c) || item(c)

  # ── how long what an item matches can be ────────────────────────────────

  # `{shortest, longest}` in characters; the longest may be `:inf`.
  defp extent({:alt, branches}) do
    extents = Enum.map(branches, &extent/1)
    {extents |> Enum.map(&elem(&1, 0)) |> Enum.min(), extents |> Enum.map(&elem(&1, 1)) |> most()}
  end

  defp extent({:and, concats}), do: extent_of(List.last(concats))
  defp extent({:group, _, tree}), do: extent(tree)
  defp extent({:ncgroup, tree}), do: extent(tree)
  defp extent({:lit, _}), do: {1, 1}
  defp extent({:class, _, _}), do: {1, 1}
  defp extent({:coll, _, _, _}), do: {1, 1}
  defp extent(:nl), do: {1, 1}
  defp extent(:composing), do: {0, 1}
  defp extent({:composed, _, _}), do: {1, 9}
  defp extent({:backref, _}), do: {0, :inf}
  defp extent({:optseq, atoms}), do: {0, atoms |> extent_of() |> elem(1)}

  defp extent({:rep, atom, min, max, _}) do
    {shortest, longest} = extent(atom)
    {shortest * min, times(longest, max)}
  end

  # anchors, marks, look-arounds: no characters
  defp extent(_), do: {0, 0}

  defp extent_of(pieces) do
    Enum.reduce(pieces, {0, 0}, fn piece, {a, b} ->
      {x, y} = extent(piece)
      {a + x, plus(b, y)}
    end)
  end

  defp most(list), do: if(:inf in list, do: :inf, else: Enum.max(list))
  defp plus(:inf, _), do: :inf
  defp plus(_, :inf), do: :inf
  defp plus(a, b), do: a + b
  defp times(0, _), do: 0
  defp times(_, 0), do: 0
  defp times(:inf, _), do: :inf
  defp times(_, :inf), do: :inf
  defp times(a, b), do: a * b

  # The item, with what repeats in it cut down until it can be no longer
  # than `budget` characters.
  defp fit(node, budget) do
    case extent(node) do
      {_, longest} when is_integer(longest) and longest <= budget -> node
      _ -> cut(node, budget)
    end
  end

  defp cut({:alt, branches}, budget), do: {:alt, Enum.map(branches, &cut(&1, budget))}
  defp cut({:and, concats}, budget), do: {:and, Enum.map(concats, &cut_concat(&1, budget))}
  defp cut({:group, n, tree}, budget), do: {:group, n, cut(tree, budget)}
  defp cut({:ncgroup, tree}, budget), do: {:ncgroup, cut(tree, budget)}

  defp cut({:rep, atom, min, max, greedy}, budget) do
    atom = fit(atom, max(div(budget, max(min, 1)), 1))

    case extent(atom) do
      {_, 0} ->
        {:rep, atom, min, max, greedy}

      {_, each} ->
        most = div(budget, each)
        max = if max == :inf, do: most, else: min(max, most)
        {:rep, atom, min(min, max), max, greedy}
    end
  end

  defp cut({:optseq, atoms}, budget), do: {:optseq, Enum.take(atoms, budget)}
  defp cut(node, _budget), do: node

  # what is fixed keeps its length, and what is not shares the rest
  defp cut_concat(pieces, budget) do
    {fixed, loose} =
      Enum.split_with(pieces, fn piece ->
        longest = elem(extent(piece), 1)
        is_integer(longest) and longest <= budget
      end)

    taken = fixed |> Enum.map(&elem(extent(&1), 1)) |> Enum.sum()
    share = max(div(max(budget - taken, 0), max(length(loose), 1)), 0)
    Enum.map(pieces, fn piece -> if piece in loose, do: fit(piece, share), else: piece end)
  end

  # ── the items of position, for one line ─────────────────────────────────

  @always "(?:)"
  @never "(?!)"

  # At character `k` of the line, before it, or after it. PCRE counts code
  # points, and a character may be several (a letter and its accents), so
  # `k` is turned into code points of the line first.
  defp at(_ctx, k) when k < 0, do: @never

  defp at(ctx, k) do
    n = Integer.to_string(points(ctx, k))
    ["(?<=.{", n, "})(?<!.{", n, "}.)"]
  end

  defp before(_ctx, k) when k <= 0, do: @never
  defp before(ctx, k), do: ["(?<!.{", Integer.to_string(points(ctx, k)), "})"]
  defp after_(_ctx, k) when k < 0, do: @always
  defp after_(ctx, k), do: ["(?<=.{", Integer.to_string(points(ctx, k + 1)), "})"]

  # how many code points the first `k` characters of the line are
  defp points(ctx, k) do
    text = Map.get(ctx, :text, "")

    if byte_size(text) == String.length(text) do
      k
    else
      first = String.slice(text, 0, k)
      length(String.to_charlist(first)) + max(k - String.length(first), 0)
    end
  end

  defp where({:lnum, n, cmp}, ctx) do
    n = if n == :cursor, do: elem(Map.get(ctx, :cursor, {0, 0}), 0) + 1, else: n
    line = ctx.line + 1

    if (cmp == :eq and line == n) or (cmp == :lt and line < n) or (cmp == :gt and line > n),
      do: @always,
      else: @never
  end

  # a column is counted in bytes, from 1
  defp where({:col, n, cmp}, ctx) do
    text = Map.get(ctx, :text, "")
    # the cursor's column is the same column on every line
    n = if n == :cursor, do: Map.get(ctx, :cursor_byte, 1), else: n

    cond do
      cmp == :eq -> ((k = char_at_byte(text, n - 1)) && at(ctx, k)) || @never
      # the characters that start before byte n - 1
      cmp == :lt -> before(ctx, chars_before_byte(text, n - 1))
      cmp == :gt -> after_(ctx, chars_before_byte(text, n) - 1)
    end
  end

  # a virtual column is the screen column a character starts in, from 1
  defp where({:vcol, n, cmp}, ctx) do
    text = Map.get(ctx, :text, "")
    tab = Map.get(ctx, :tabstop, 8)
    starts = starts(text, tab)
    n = if n == :cursor, do: Map.get(ctx, :cursor_vcol, 1), else: n

    cond do
      cmp == :eq -> ((k = Enum.find_index(starts, &(&1 == n))) && at(ctx, k)) || @never
      cmp == :lt -> before(ctx, Enum.count(starts, &(&1 < n)))
      cmp == :gt -> after_(ctx, Enum.count(starts, &(&1 <= n)) - 1)
    end
  end

  defp where(:cursor, ctx) do
    case Map.get(ctx, :cursor) do
      {line, col} when line == ctx.line -> at(ctx, col)
      _ -> @never
    end
  end

  defp where({:mark, name, cmp}, ctx) do
    case Map.get(Map.get(ctx, :marks, %{}), name) do
      nil ->
        @never

      {line, col} ->
        cond do
          cmp == :eq and line == ctx.line -> at(ctx, col)
          cmp == :lt and ctx.line < line -> @always
          cmp == :lt and ctx.line == line -> before(ctx, col)
          cmp == :gt and ctx.line > line -> @always
          cmp == :gt and ctx.line == line -> after_(ctx, col)
          true -> @never
        end
    end
  end

  # inside the Visual area, or the one `gv` would select again
  defp where(:visual, ctx) do
    case Map.get(ctx, :visual) do
      {{l1, left}, {l2, right}, :block} when ctx.line >= l1 and ctx.line <= l2 ->
        starts = starts(Map.get(ctx, :text, ""), Map.get(ctx, :tabstop, 8))

        [
          after_(ctx, Enum.count(starts, &(&1 < left)) - 1),
          before(ctx, Enum.count(Enum.drop(starts, -1), &(&1 <= right)))
        ]

      {{l1, c1}, {l2, c2}, type} when ctx.line >= l1 and ctx.line <= l2 ->
        cond do
          type == :line -> @always
          l1 == l2 -> [after_(ctx, c1 - 1), before(ctx, c2 + 1)]
          ctx.line == l1 -> after_(ctx, c1 - 1)
          ctx.line == l2 -> before(ctx, c2 + 1)
          true -> @always
        end

      _ ->
        @never
    end
  end

  # the index of the character that starts at byte `n`, or nil when none
  # does (the end of the line counts as a place a character could start)
  defp char_at_byte(text, n) do
    cond do
      n < 0 or n > byte_size(text) -> nil
      String.valid?(binary_part(text, 0, n)) -> String.length(binary_part(text, 0, n))
      true -> nil
    end
  end

  # how many characters start before byte `n`
  defp chars_before_byte(text, n) do
    text
    |> String.graphemes()
    |> Enum.reduce_while({0, 0}, fn g, {offset, count} ->
      if offset < n, do: {:cont, {offset + byte_size(g), count + 1}}, else: {:halt, {offset, count}}
    end)
    |> elem(1)
  end

  # the screen column each character of a line starts in, and one more for
  # the place after the last
  defp starts(text, tab) do
    {starts, col} =
      text
      |> String.graphemes()
      |> Enum.map_reduce(1, fn g, col ->
        # every character but a tab is one cell wide (see `VimScenic.Core.Cells`)
        width = if g == "\t", do: tab - rem(col - 1, tab), else: 1

        {col, col + width}
      end)

    starts ++ [col]
  end

  # ── matching ────────────────────────────────────────────────────────────

  @limit_message "E363: Pattern uses more memory than 'maxmempattern'"

  # The first match in `subject` that starts at or after byte `offset`, in
  # bytes: `%{from:, to:, whole: {from, to}, groups: [{from, to} | nil]}`.
  #
  # A match that takes more steps than the pattern is allowed, or that is
  # asked for after the time in `ctx[:deadline]`, is thrown out of: see
  # `guarded/1`.
  defp exec(%__MODULE__{} = re, subject, offset, ctx) do
    with deadline when deadline != nil <- ctx[:deadline],
         true <- System.monotonic_time(:millisecond) > deadline do
      throw({:vim_regex, :timeout})
    end

    # Ctrl-C: whoever is searching said how to ask
    with stop when is_function(stop, 0) <- ctx[:interrupt],
         true <- stop.() do
      throw({:vim_regex, :interrupted})
    end

    # text that is all ASCII has no combining characters in it
    composed? =
      case ctx[:composed] do
        nil -> not ascii?(subject)
        known -> known
      end

    {regex, names} =
      cond do
        re.contextual ->
          {:ok, built} = build(re, Map.put(ctx, :text, subject), nil, composed?)
          built

        composed? ->
          {re.composed, re.names}

        true ->
          {re.regex, re.names}
      end

    wanted = [0 | Enum.map(names.zs ++ names.ze, &elem(&1, 0)) ++ names.groups]

    case :re.run(subject, regex.re_pattern, [
           {:capture, wanted, :index},
           {:offset, offset},
           {:match_limit, re.limit},
           :report_errors
         ]) do
      {:match, [{from, len} | rest]} ->
        {zs, rest} = Enum.split(rest, length(names.zs))
        {ze, groups} = Enum.split(rest, length(names.ze))
        to = from + len

        # Where each mark that took part stood, and which mark it is: the
        # later of two is the one further on in the text or, at the same
        # place, further on in the pattern.
        stood = fn found, names ->
          for {{at, _}, {_, n}} <- Enum.zip(found, names), at >= 0, do: {at, n}
        end

        # the match begins at the last \zs, and ends at the last \ze after
        # it: a \zs says again that the end is not known yet
        {start, since} = Enum.max(stood.(zs, names.zs), fn -> {from, 0} end)

        stop =
          case Enum.filter(stood.(ze, names.ze), &(&1 > {start, since})) do
            [] -> to
            after_start -> after_start |> Enum.max() |> elem(0)
          end

        %{
          from: start,
          to: max(stop, start),
          whole: {from, to},
          groups: Enum.map(groups, fn {a, n} -> if a >= 0, do: {a, a + n} end)
        }

      :nomatch ->
        nil

      {:error, _} ->
        throw({:vim_regex, :limit})
    end
  end

  defp ascii?(subject), do: :binary.match(subject, high_bytes()) == :nomatch

  # every byte that is not ASCII, as a pattern to look for (made once)
  defp high_bytes do
    case :persistent_term.get({__MODULE__, :high_bytes}, nil) do
      nil ->
        pattern = :binary.compile_pattern(for byte <- 128..255, do: <<byte>>)
        :persistent_term.put({__MODULE__, :high_bytes}, pattern)
        pattern

      pattern ->
        pattern
    end
  end

  # For lines joined, whether there is anything but ASCII is found out once.
  defp known(ctx, {:joined, subject, _, _, _}), do: Map.put(ctx, :composed, not ascii?(subject))
  defp known(ctx, _view), do: ctx

  # Run what matches, and say so when it was stopped.
  defp guarded(fun) do
    fun.()
  catch
    {:vim_regex, :limit} -> {:error, @limit_message}
    {:vim_regex, :timeout} -> {:error, "The pattern took too long"}
    {:vim_regex, :interrupted} -> {:error, "Interrupted"}
  end

  # the byte after the character that starts at byte `offset`
  defp step(subject, offset) when offset >= byte_size(subject), do: offset + 1

  defp step(subject, offset) do
    <<_::binary-size(^offset), rest::binary>> = subject

    case String.next_grapheme(rest) do
      {g, _} -> offset + byte_size(g)
      nil -> offset + 1
    end
  end

  @doc """
  Every match in a line, left to right, as `:s` with the `g` flag steps
  through them (Vim's `do_sub`): each is looked for where the one before
  ended; a match of nothing found right there does not count, and the
  search moves on a character; and once the end of the line is reached
  there is no more, so a match of nothing at the end of a line counts only
  when it is the first.

  Raises `VimScenic.Core.VimRegex.Error` when the pattern is stopped for
  taking too many steps.
  """
  @spec scan(t, String.t(), context) :: [match]
  def scan(%__MODULE__{} = re, line, ctx \\ %{line: 0}) do
    case guarded(fn -> in_line(line, re, exec(re, line, 0, ctx), 0, nil, ctx, []) end) do
      {:error, message} -> raise __MODULE__.Error, message: message
      found -> Enum.map(found, &in_chars(&1, line))
    end
  end

  @doc """
  Where the pattern first matches in a string, as `{from, to}` in bytes
  (`to` is the byte after the match), or nil. `{:error, message}` when the
  pattern is stopped for taking too many steps.
  """
  @spec match_bytes(t, String.t(), context) ::
          {non_neg_integer, non_neg_integer} | nil | {:error, String.t()}
  def match_bytes(%__MODULE__{} = re, string, ctx \\ %{line: 0}) do
    case guarded(fn -> exec(re, string, 0, ctx) end) do
      %{from: from, to: to} -> {from, to}
      other -> other
    end
  end

  defp in_line(_line, _re, nil, _matchcol, _prev, _ctx, acc), do: Enum.reverse(acc)

  defp in_line(line, re, m, matchcol, prev, ctx, acc) do
    size = byte_size(line)

    {matchcol, prev, acc, last?} =
      if matchcol == prev and m.to == matchcol do
        # nothing, right where the last match ended
        if matchcol == size,
          do: {matchcol, prev, acc, true},
          else: {step(line, matchcol), prev, acc, false}
      else
        {m.to, m.to, [m | acc], false}
      end

    if last? or matchcol >= size,
      do: Enum.reverse(acc),
      else: in_line(line, re, exec(re, line, matchcol, ctx), matchcol, prev, ctx, acc)
  end

  defp in_chars(m, subject) do
    %{
      from: col(subject, m.from, :floor),
      to: col(subject, m.to, :ceil),
      groups: groups(m, subject),
      text: binary_part(subject, m.from, max(m.to - m.from, 0))
    }
  end

  # Columns are counted in characters, and a pattern matches code points, so
  # a match may begin or end inside a character of several (a letter and a
  # combining accent). The column of a byte of a line is then the character
  # it is in (`:floor`: where a match begins) or the one after (`:ceil`:
  # where it ends).
  defp col(line, byte, how) do
    byte = min(byte, byte_size(line))
    count = String.length(binary_part(line, 0, byte))
    if how == :floor and count > 0 and inside?(line, byte, count), do: count - 1, else: count
  end

  # whether the byte is inside a character: what begins there adds no
  # character to the `count` before it
  defp inside?(line, byte, count) do
    case line do
      <<_::binary-size(^byte), c::utf8, _::binary>> when c > 127 ->
        String.length(binary_part(line, 0, byte + byte_size(<<c::utf8>>))) == count

      _ ->
        false
    end
  end

  defp groups(m, subject) do
    m.groups
    |> Enum.with_index(1)
    |> Map.new(fn
      {nil, n} -> {n, ""}
      {{a, b}, n} -> {n, binary_part(subject, a, b - a)}
    end)
  end

  # ── what `:s` replaces ──────────────────────────────────────────────────

  @typedoc """
  One thing `:s` replaces: from where to where, the text there, and what
  each group took. `bytes` is from where to where as `{line, byte of the
  line}`: exact where a match begins or ends inside a character.
  """
  @type sub :: %{
          from: Text.pos(),
          to: Text.pos(),
          bytes: {{non_neg_integer, non_neg_integer}, {non_neg_integer, non_neg_integer}},
          text: String.t(),
          groups: %{pos_integer => String.t()}
        }

  @doc """
  What `:s` replaces in the lines `first..last` of a text, in order: the
  first match of each line, or with `global: true` every one, found as
  Vim's `do_sub` finds them. A match of a pattern that crosses lines may
  end in a later line, and what is left of that line is then looked through
  as a line of its own, with what was put in place of the match before it.

  `opts[:replace]` says what a match is replaced with (a function of the
  match; nothing, when left out), and each match comes back with it as
  `:with`. With `count: true` nothing is replaced, as for `:s///n`.
  `opts[:context]` is what the position items are measured against.

  `{:error, message}` when the pattern is stopped for taking too many steps.
  """
  @spec substitutions(t, Text.t(), {non_neg_integer, non_neg_integer}, keyword) ::
          {:ok, [sub]} | {:error, String.t()}
  def substitutions(%__MODULE__{} = re, text, {first, last}, opts \\ []) do
    ctx = opts[:context] || %{}
    count? = !!opts[:count]
    replace = if count?, do: fn _ -> "" end, else: opts[:replace] || fn _ -> "" end

    guarded(fn ->
      if re.multiline do
        view = view(re, text)
        ctx = known(ctx, view)

        st = %{
          l2: last,
          ctx: ctx,
          size: byte_size(subject(view, first)),
          replace: replace,
          count: count?
        }

        {:ok, across(re, view, st, first, %{consumed: 0, all: !!opts[:global], variants: %{}}, [])}
      else
        {:ok,
         for {line, l} <- text |> Text.slice(first, last - first + 1) |> Enum.with_index(first),
             sub <- within(re, line, l, !!opts[:global], ctx) do
           Map.put(sub, :with, replace.(sub))
         end}
      end
    end)
  end

  # one line, of a pattern that stays within a line
  defp within(re, line, l, global, ctx) do
    ctx = Map.put(ctx, :line, l)
    first = exec(re, line, 0, ctx)
    found = if global, do: in_line(line, re, first, 0, nil, ctx, []), else: List.wrap(first)

    for m <- found do
      chars = in_chars(m, line)

      %{
        from: {l, chars.from},
        to: {l, chars.to},
        bytes: {{l, m.from}, {l, m.to}},
        text: chars.text,
        groups: chars.groups
      }
    end
  end

  # A pattern that crosses lines, over the lines joined. `lnum` is the line
  # to look in next. `s` is what goes from line to line: `consumed`, the
  # byte up to which the text has been replaced already; `all`, whether
  # every match of a line is wanted; and the patterns written for an edge.
  defp across(_re, _view, %{l2: l2}, lnum, _s, acc) when lnum > l2, do: Enum.reverse(acc)

  defp across(re, view, st, lnum, s, acc) do
    {lo, hi} = bounds(view, lnum)
    start = max(lo, s.consumed)

    case start <= hi && exec(re, subject(view, lnum), start, st.ctx) do
      %{whole: {begun, _}} = m when begun <= hi ->
        s = Map.merge(s, %{cur: lnum, matchcol: start, prev: nil, left: :original})
        chain(re, view, st, m, s, acc)

      # the next match there is begins in a later line: on to that line
      %{whole: {begun, _}} when begun < st.size ->
        {next, _} = in_line_of(view, lnum, begun)
        across(re, view, st, max(next, lnum + 1), s, acc)

      # nothing more matches anywhere
      %{} ->
        Enum.reverse(acc)

      nil ->
        Enum.reverse(acc)

      false ->
        across(re, view, st, lnum + 1, s, acc)
    end
  end

  # The matches found one after another from one line. `s.cur` is the line
  # the next is looked for in (the one the last match ended in), from byte
  # `s.matchcol`; `s.left` is what stands before that byte now, where it is
  # no longer what the text had there.
  defp chain(re, view, st, m, s, acc) do
    subject = subject(view, s.cur)

    if m.from >= st.size do
      # after the last line: a line break before \zs at the end of the text
      Enum.reverse(acc)
    else
      tried = s.cur
      {started, _} = position(view, tried, m.from)
      # (the match may begin in a later line, with a line break before \zs)
      later? = started > tried
      {lo, hi} = bounds(view, started)

      {s, acc, skip?, again?, joined?} =
        if s.matchcol == s.prev and m.to == s.matchcol do
          # nothing, right where the last match ended: it does not count
          if s.matchcol == hi,
            do: {%{s | cur: started}, acc, true, false, false},
            else:
              {%{s | cur: started, matchcol: step(subject, s.matchcol), left: :original}, acc,
               false, false, false}
        else
          # a match that takes the line break of the last line ends there
          to = min(m.to, st.size - 1)
          {ended, _} = position(view, started, to)
          joined? = ended > started
          # (the line break is part of what matched all the same). A group
          # that begins before the line the match was looked for in is
          # nothing, as in Vim.
          {floor, _} = bounds(view, tried)

          sub = %{
            from: position(view, started, m.from),
            to: position(view, started, to, :ceil),
            bytes: {in_line_of(view, started, m.from), in_line_of(view, started, to)},
            text: binary_part(subject, m.from, max(m.to - m.from, 0)),
            groups: groups(%{m | groups: Enum.map(m.groups, &since(&1, floor))}, subject)
          }

          sub = Map.put(sub, :with, st.replace.(sub))

          cond do
            # counting changes nothing: a match of several lines is taken
            # to end its line, and the next line is looked at afresh
            st.count and joined? ->
              {%{s | cur: started, matchcol: hi, prev: hi}, [sub | acc], true, false, false}

            st.count ->
              {%{s | cur: started, matchcol: to, prev: to, left: :original}, [sub | acc], false,
               false, false}

            true ->
              s = %{
                s
                | cur: ended,
                  matchcol: to,
                  prev: to,
                  consumed: to,
                  # after a match of several lines the line is written, and
                  # what is before the rest of it is what was put there
                  left:
                    if(joined?,
                      do: {:left, left_of(sub.with, subject, m.from, lo, s)},
                      else: :original
                    ),
                  # past the last line of the range, there is no more to do
                  all: s.all and not (joined? and ended > st.l2)
              }

              # what is left of the line the match ended in is a line of
              # the range too, and gets its turn
              {s, [sub | acc], m.to > st.size - 1, joined? and ended <= st.l2, joined?}
          end
        end

      {_, hi} = bounds(view, s.cur)

      # at the end of a line there is no more to find, unless the pattern is
      # one of several lines (as Vim counts them)
      done? =
        skip? or started > st.l2 or not (s.all or again?) or
          (s.matchcol >= hi and not joined? and not re.hasnl)

      if done? do
        # (after a match that began in a later line, the line after the
        # one that was looked in comes next)
        next = if later?, do: tried + 1, else: s.cur + 1
        across(re, view, st, next, Map.take(s, [:consumed, :all, :variants]), acc)
      else
        {seen, s} = seen_from(re, s)

        case s.matchcol <= hi && begins(seen, subject, s.matchcol, hi, st.ctx) do
          %{} = next -> chain(re, view, st, next, s, acc)
          _ -> across(re, view, st, s.cur + 1, Map.take(s, [:consumed, :all, :variants]), acc)
        end
      end
    end
  end

  # The last character of the line as it stands before the rest of it,
  # after a match of several lines was replaced: nil at the start of a line.
  defp left_of(with, subject, from, lo, s) do
    cond do
      with != "" -> if String.ends_with?(with, "\n"), do: nil, else: String.last(with)
      from == s.matchcol and s.left != :original -> elem(s.left, 1)
      from <= lo -> nil
      true -> String.last(binary_part(subject, lo, from - lo))
    end
  end

  # the pattern as it is tried from `s.matchcol`: written for what stands
  # before that place, where that is not what the text has
  defp seen_from(re, %{left: :original} = s), do: {re, s}

  defp seen_from(re, %{left: {:left, char}} = s) do
    edge = {char == nil, keyword?(char)}

    case s.variants do
      %{^edge => seen} ->
        {seen, s}

      _ ->
        {:ok, {regex, names}} = build(re, nil, edge)
        {:ok, {composed, _}} = build(re, nil, edge, true)
        seen = %{re | regex: regex, composed: composed, names: names}
        {seen, %{s | variants: Map.put(s.variants, edge, seen)}}
    end
  end

  defp since({a, _} = group, floor) when a >= floor, do: group
  defp since(_group, _floor), do: nil

  # ── what is highlighted ─────────────────────────────────────────────────

  @doc "The matches in a line that are not empty, as `{column, length}`: what is highlighted."
  @spec matches(t, String.t(), context) :: [{non_neg_integer, pos_integer}]
  def matches(%__MODULE__{multiline: true}, _line, _ctx), do: []

  def matches(%__MODULE__{} = re, line, ctx) do
    case guarded(fn -> in_one_line(re, line, ctx) end) do
      {:error, _} -> []
      found -> found
    end
  end

  defp in_one_line(re, line, ctx) do
    for %{from: from, to: to} <- walk(re, line, {0, byte_size(line)}, ctx), to > from do
      col = col(line, from, :floor)
      {col, col(line, to, :ceil) - col}
    end
  end

  # how far below the last line shown a match that crosses lines is followed
  @slack 100

  @doc """
  The matches to highlight in the lines `top..bottom` of a text, by line,
  as `{column, length}`. A match that crosses lines is highlighted in each
  line it takes part of, when it begins at `top` or below (as in Vim).

  `ctx[:deadline]`, a monotonic time in milliseconds, is when to give up:
  nothing is highlighted then.
  """
  @spec highlights(t, Text.t(), {non_neg_integer, non_neg_integer}, context) ::
          %{non_neg_integer => [{non_neg_integer, pos_integer}]}
  def highlights(%__MODULE__{} = re, text, {top, bottom}, ctx \\ %{}) do
    last = Text.last_line(text)
    bottom = min(bottom, last)

    found =
      guarded(fn ->
        cond do
          bottom < top ->
            %{}

          re.multiline ->
            # the lines shown and some below, and all of them for a pattern
            # that asks where the text ends
            first = max(top - 1, 0)
            until = if any?(re.tree, &(&1 == :eof)), do: last, else: min(last, bottom + @slack)
            view = joined(text, first, until)
            ctx = known(ctx, view)
            subject = subject(view, top)
            {lo, _} = bounds(view, top)
            {_, hi} = bounds(view, bottom)

            re
            |> sweep(subject, lo, hi, ctx, [])
            |> Enum.flat_map(&by_line(view, &1, top, bottom))
            |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

          true ->
            lines = Text.slice(text, top, bottom - top + 1)

            for {line, l} <- Enum.with_index(lines, top), into: %{} do
              {l, in_one_line(re, line, Map.put(ctx, :line, l))}
            end
        end
      end)

    if is_map(found), do: found, else: %{}
  end

  # every match that begins in the bytes `pos..stop`, each looked for where
  # the one before ended
  defp sweep(re, subject, pos, stop, ctx, acc) do
    case pos <= stop && exec(re, subject, pos, ctx) do
      %{whole: {from, _}} = m when from <= stop ->
        next = if m.to > m.from, do: m.to, else: step(subject, m.to)
        sweep(re, subject, next, stop, ctx, [m | acc])

      _ ->
        Enum.reverse(acc)
    end
  end

  # the part of a match in each line it is in: `{line, {column, length}}`
  defp by_line(_view, %{from: from, to: to}, _top, _bottom) when to <= from, do: []

  defp by_line(view, %{from: from, to: to}, top, bottom) do
    {first, _} = position(view, top, from)
    {last, _} = position(view, top, to)

    for l <- max(first, top)..min(last, bottom)//1,
        {lo, hi} = bounds(view, l),
        a = max(from, lo),
        b = min(to, hi),
        b > a do
      line = line(view, l)
      col = col(line, a - lo, :floor)
      {l, {col, col(line, b - lo, :ceil) - col}}
    end
  end

  # ── searching ───────────────────────────────────────────────────────────
  #
  # Vim's `searchit`. A line is tried from its start; where a match will
  # not do, the next is looked for where it ended (or a character on, when
  # it was a match of nothing), and never past the end of the line. So
  # matches found by searching do not overlap: `/abab` finds three in
  # "abababababab".
  #
  # `subject` is the line, or the lines joined, and `{lo, hi}` the bytes of
  # it the line takes up: a match must begin in the line, and may end past
  # it.

  # every match that begins in the line, in the order a search meets them
  defp walk(re, subject, {lo, hi}, ctx),
    do: walk(re, subject, hi, begins(re, subject, lo, hi, ctx), ctx, [])

  defp walk(_re, _subject, _hi, nil, _ctx, acc), do: Enum.reverse(acc)

  defp walk(re, subject, hi, m, ctx, acc) do
    case onward(re, subject, hi, m, ctx) do
      nil -> Enum.reverse([m | acc])
      next -> walk(re, subject, hi, next, ctx, [m | acc])
    end
  end

  # the first match at or after `offset` that begins in the line
  defp begins(re, subject, offset, hi, ctx) do
    case exec(re, subject, offset, ctx) do
      %{whole: {from, _}} = m when from <= hi -> m
      _ -> nil
    end
  end

  # the match after `m` in the line, or nil when the line has no more
  defp onward(re, subject, hi, m, ctx) do
    cond do
      # it ends in a later line: there is nothing more to find in this one
      m.to > hi ->
        nil

      true ->
        col = next_col(subject, hi, m)
        if col >= hi, do: nil, else: begins(re, subject, col, hi, ctx)
    end
  end

  # where the search goes on from after a match
  defp next_col(subject, hi, m),
    do: if(m.to == m.from and m.to < hi, do: step(subject, m.to), else: m.to)

  # Forward: the first match that begins at byte `min` or later. A match at
  # the very end of the line counts as one character before it, where the
  # cursor would be put. With no `min`, the first match there is.
  defp forward(re, subject, {lo, hi}, min, ctx, at_start) do
    seek(re, subject, hi, begins(re, subject, lo, hi, ctx), min, ctx, at_start)
  end

  defp seek(_re, _subject, _hi, nil, _min, _ctx, _at_start), do: nil
  defp seek(_re, _subject, _hi, m, nil, _ctx, _at_start), do: m

  defp seek(re, subject, hi, m, min, ctx, at_start) do
    at = if m.from == hi, do: m.from - 1, else: m.from

    cond do
      # it begins in a later line (a line break before \zs): past any place in this one
      m.from > hi -> m
      at >= min -> m
      # a match at the cursor will do, and the search is still at the very
      # start of the line: there is nowhere before it to have missed
      at_start != nil and next_col(subject, hi, m) == at_start -> m
      true -> seek(re, subject, hi, onward(re, subject, hi, m, ctx), min, ctx, at_start)
    end
  end

  # Backward: the last match that begins before byte `max` (the last there
  # is, with `:any`).
  defp backward(re, subject, {lo, hi}, max, ctx) do
    re
    |> walk(subject, {lo, hi}, ctx)
    |> Enum.take_while(&(max == :any or &1.from < max))
    |> List.last()
  end

  @doc """
  The next match from a position, forward or backward, going round the end
  of the text: `{:ok, position, wrapped?}`, or `:error` when there is none.
  Forward, a match is one that begins after the position (at it too, with
  `at_cursor: true`); backward, one that begins before it.
  `opts[:context]` is what the position items are measured against.

  `{:error, message}` when the pattern is stopped for taking too many steps.
  """
  @spec search(t, Text.t(), Text.pos(), :forward | :backward, keyword) ::
          {:ok, Text.pos(), boolean} | :error | {:error, String.t()}
  def search(%__MODULE__{} = re, text, {l, c}, dir, opts \\ []) do
    guarded(fn -> seek_from(re, text, {l, c}, dir, opts) end)
  end

  defp seek_from(re, text, {l, c}, dir, opts) do
    ctx = opts[:context] || %{}
    last = Text.last_line(text)
    view = view(re, text)
    ctx = known(ctx, view)
    {lo, _} = bounds(view, l)
    # where the cursor is, in bytes of the subject, and one character on
    here = lo + byte_size(String.slice(line(view, l), 0, c))
    extra = if c < String.length(line(view, l)), do: byte_size(String.at(line(view, l), c)), else: 1

    # where a match is, as a position
    place = fn at, n, m ->
      case m do
        nil ->
          nil

        # past the last line (a line break before \zs at the end of the
        # text): the last character there is
        %{from: from} when re.multiline and from >= byte_size(elem(view, 1)) ->
          {last, max(Text.line_len(text, last) - 1, 0)}

        m ->
          position(at, n, m.from)
      end
    end

    # one line, as it is seen (`at` is the view, or the line itself)
    try_line = fn at, n, how ->
      subject = subject(at, n)
      ctx = Map.put(ctx, :line, n)
      {lo, hi} = bounds(at, n)

      found =
        case how do
          {:forward, min} -> forward(re, subject, {lo, hi}, min, ctx, opts[:at_cursor] && lo)
          {:backward, max} -> backward(re, subject, {lo, hi}, max, ctx)
        end

      place.(at, n, found)
    end

    # The first match in the lines `from..to`, and the last in `to..from`.
    # Lines joined are looked through in one go, not a line at a time.
    later = fn from, to ->
      case view do
        {:joined, _, _, _, _} -> place.(view, from, ahead(re, view, from, to, ctx))
        _ -> through(view, from, to, :up, &try_line.(&1, &2, {:forward, nil}))
      end
    end

    earlier = fn from, to ->
      case view do
        {:joined, _, _, _, _} -> place.(view, from, behind(re, view, to, from, ctx))
        _ -> through(view, from, to, :down, &try_line.(&1, &2, {:backward, :any}))
      end
    end

    found =
      case dir do
        :forward ->
          min = if opts[:at_cursor], do: here, else: here + extra

          with nil <- try_line.(view, l, {:forward, min}),
               nil <- later.(l + 1, last) do
            wrapped(later.(0, l))
          end

        :backward ->
          with nil <- try_line.(view, l, {:backward, here}),
               nil <- earlier.(l - 1, 0) do
            wrapped(earlier.(last, l))
          end
      end

    case found do
      nil -> :error
      {:wrapped, pos} -> {:ok, pos, true}
      pos -> {:ok, pos, false}
    end
  end

  # In lines joined: the first match that begins in the lines `from..to`.
  # The first match from where `from` begins is the first of the first line
  # that has one.
  defp ahead(_re, _view, from, to, _ctx) when from > to, do: nil

  defp ahead(re, {:joined, subject, _, _, _} = view, from, to, ctx) do
    {lo, _} = bounds(view, from)
    {_, hi} = bounds(view, to)

    case exec(re, subject, lo, ctx) do
      %{whole: {start, _}} = m when start <= hi -> m
      _ -> nil
    end
  end

  # In lines joined: the last match that begins in the lines `from..to`, as
  # a search finds matches (the last of the last line that has one). The
  # lines that have a match are found one after another.
  defp behind(_re, _view, from, to, _ctx) when from > to, do: nil

  defp behind(re, {:joined, subject, _, _, _} = view, from, to, ctx) do
    {_, hi} = bounds(view, to)

    case last_with(re, view, from, to, hi, ctx, nil) do
      nil -> nil
      n -> backward(re, subject, bounds(view, n), :any, ctx)
    end
  end

  defp last_with(_re, _view, from, to, _hi, _ctx, found) when from > to, do: found

  defp last_with(re, {:joined, subject, _, _, _} = view, from, to, hi, ctx, found) do
    {lo, _} = bounds(view, from)

    case exec(re, subject, lo, ctx) do
      %{whole: {start, _}} when start <= hi ->
        {n, _} = in_line_of(view, from, start)
        last_with(re, view, n + 1, to, hi, ctx, n)

      _ ->
        found
    end
  end

  # The first thing `fun` gives for a line of `from..to`, going up through
  # the numbers or down, of lines kept apart. They are taken out of the text
  # a batch at a time (to look one up is to walk to it), and given to `fun`
  # as themselves.
  @batch 512

  defp through(_view, from, to, :up, _fun) when from > to, do: nil
  defp through(_view, from, to, :down, _fun) when from < to, do: nil

  defp through({:lines, text} = view, from, to, :up, fun) do
    count = min(@batch, to - from + 1)
    lines = text |> Text.slice(from, count) |> Enum.with_index(from)

    Enum.find_value(lines, fn {line, n} -> fun.({:line, line}, n) end) ||
      through(view, from + count, to, :up, fun)
  end

  defp through({:lines, text} = view, from, to, :down, fun) do
    count = min(@batch, from - to + 1)
    first = from - count + 1
    lines = text |> Text.slice(first, count) |> Enum.with_index(first) |> Enum.reverse()

    Enum.find_value(lines, fn {line, n} -> fun.({:line, line}, n) end) ||
      through(view, first - 1, to, :down, fun)
  end

  defp wrapped(nil), do: nil
  defp wrapped(pos), do: {:wrapped, pos}

  # ── the text as the pattern sees it ─────────────────────────────────────

  # A line at a time, or lines joined, with where each begins.
  defp view(%__MODULE__{multiline: false}, text), do: {:lines, text}
  defp view(%__MODULE__{multiline: true}, text), do: joined(text, 0, Text.last_line(text))

  # the lines `first..last` joined: every line ends in a line break, the
  # last one too, so that `\n` matches there
  defp joined(text, first, last) do
    lines = Text.slice(text, first, last - first + 1)

    starts =
      lines
      |> Enum.scan(0, fn line, at -> at + byte_size(line) + 1 end)
      |> then(&[0 | &1])
      |> List.to_tuple()

    {:joined, Enum.join(lines, "\n") <> "\n", List.to_tuple(lines), starts, first}
  end

  defp line({:lines, text}, n), do: Text.line!(text, n)
  defp line({:line, line}, _n), do: line
  defp line({:joined, _, lines, _, base}, n), do: elem(lines, n - base)

  defp subject({:lines, text}, n), do: Text.line!(text, n)
  defp subject({:line, line}, _n), do: line
  defp subject({:joined, joined, _, _, _}, _n), do: joined

  defp bounds({:lines, text}, n), do: {0, byte_size(Text.line!(text, n))}
  defp bounds({:line, line}, _n), do: {0, byte_size(line)}

  defp bounds({:joined, _, lines, starts, base}, n),
    do: {elem(starts, n - base), elem(starts, n - base) + byte_size(elem(lines, n - base))}

  # the line and column of a byte of the subject (see `col/3`)
  defp position(view, n, offset, how \\ :floor)
  defp position({:lines, text}, n, offset, how), do: {n, col(Text.line!(text, n), offset, how)}
  defp position({:line, line}, n, offset, how), do: {n, col(line, offset, how)}

  defp position({:joined, _, lines, _, base} = view, n, offset, how) do
    {l, byte} = in_line_of(view, n, offset)
    {l, col(elem(lines, l - base), byte, how)}
  end

  # the line a byte of the subject is in, and which byte of that line it is
  defp in_line_of({:lines, text}, n, offset), do: {n, min(offset, byte_size(Text.line!(text, n)))}

  defp in_line_of({:joined, _, lines, starts, base}, _n, offset) do
    i = find_line(starts, offset, 0, tuple_size(lines) - 1)
    {i + base, min(offset - elem(starts, i), byte_size(elem(lines, i)))}
  end

  defp find_line(_starts, _offset, low, high) when low >= high, do: low

  defp find_line(starts, offset, low, high) do
    mid = div(low + high + 1, 2)

    if elem(starts, mid) <= offset,
      do: find_line(starts, offset, mid, high),
      else: find_line(starts, offset, low, mid - 1)
  end
end
