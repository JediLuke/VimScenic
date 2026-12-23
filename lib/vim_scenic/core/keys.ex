defmodule VimScenic.Core.Keys do
  @moduledoc """
  Keys in Vim notation.

  A key is a string: a printable grapheme (`"a"`, `"A"`, `" "`, `"<"`) or a
  name in angle brackets (`"<Esc>"`, `"<CR>"`, `"<C-w>"`, `"<M-x>"`). The same
  notation is used by keymaps, by tests and by the driver, and `parse/1` turns
  a string of it (`"ciwfoo<Esc>"`) into a list of keys.

  `parse/1` takes every name Vim has for a key, whatever its case
  (`<Return>`, `<kPlus>`, `<F63>`, `<ScrollWheelUp>`: `priv/key_names.exs`,
  from Neovim itself), `<Char-65>`, `<t_xx>`, and the modifiers `S-`, `C-`,
  `M-` or `A-`, `T-`, `D-` and `2-` to `4-` in any order. One key has one
  spelling here, so two ways of writing it give the same string; it is the
  spelling the editor has always used (`<C-w>`, `" "`). `print/1` gives a
  key as Neovim itself prints it (`<C-W>`, `<Space>`), which `parse/1`
  reads back.

  `from_input/1` produces these keys from Scenic input events. Printable text
  arrives as codepoints; chords and keys that type nothing arrive as key
  events. A printable key press is ignored here because its codepoint follows.
  """

  # every name for a key, in lower case, with the name Neovim prints it by
  @names_file Path.join(:code.priv_dir(:vim_scenic), "key_names.exs")
  @external_resource @names_file
  @names @names_file |> Code.eval_file() |> elem(0) |> Map.new()

  # the bytes Neovim keeps each named key as, and the keys that have bytes
  # of their own when Shift or Ctrl is held
  @codes_file Path.join(:code.priv_dir(:vim_scenic), "key_codes.exs")
  @external_resource @codes_file
  @codes @codes_file |> Code.eval_file() |> elem(0)
  @key_codes Map.new(@codes.keys)
  @modified_codes Map.new(@codes.modified, fn {mod, key, bytes} -> {{mod, key}, bytes} end)

  # the bit of each modifier in the byte that follows 0x80 0xFC
  @mod_bits [{"S", 0x02}, {"C", 0x04}, {"M", 0x08}, {"T", 0x10}, {"4", 0x60}, {"3", 0x40}] ++
              [{"2", 0x20}, {"D", 0x80}]

  # the keys that are written here without their name: a character that
  # types itself
  @plain %{"Space" => " ", "lt" => "<", "Bar" => "|", "Bslash" => "\\"}
  @named_plain Map.new(@plain, fn {name, char} -> {char, name} end)

  # the character Vim calls DEL (Ctrl-?), which is written ^? after a modifier
  @del <<127>>

  # the modifiers, in the order a key is written with them here, and in the
  # order Neovim prints them
  @mods ~w(C M T S 2 3 4 D)
  @printed ~w(M T C S 2 3 4 D)

  @special_keys %{
    key_esc: "Esc",
    key_enter: "CR",
    key_kpenter: "CR",
    key_tab: "Tab",
    key_backspace: "BS",
    key_delete: "Del",
    key_up: "Up",
    key_down: "Down",
    key_left: "Left",
    key_right: "Right",
    key_home: "Home",
    key_end: "End",
    key_pageup: "PageUp",
    key_pagedown: "PageDown",
    key_insert: "Insert"
  }

  @printable_keys %{
    key_space: {"Space", "Space"},
    key_apostrophe: {"'", "\""},
    key_comma: {",", "<"},
    key_minus: {"-", "_"},
    key_dot: {".", ">"},
    key_slash: {"/", "?"},
    key_semicolon: {";", ":"},
    key_equal: {"=", "+"},
    key_leftbrace: {"[", "{"},
    key_backslash: {"\\", "|"},
    key_rightbrace: {"]", "}"},
    key_grave: {"`", "~"},
    key_0: {"0", ")"},
    key_1: {"1", "!"},
    key_2: {"2", "@"},
    key_3: {"3", "#"},
    key_4: {"4", "$"},
    key_5: {"5", "%"},
    key_6: {"6", "^"},
    key_7: {"7", "&"},
    key_8: {"8", "*"},
    key_9: {"9", "("}
  }

  @type key :: String.t()

  @doc """
  Split a string of Vim notation into keys. What is between `<` and `>` and
  is not a key stays as the characters it is (`<Nop>` is five keys, as it is
  to Vim: it means nothing only where a mapping is given).

  `<Leader>` and `<LocalLeader>` are the keys `opts[:leader]` and
  `opts[:localleader]` say, a backslash unless said.

  Ctrl with `i`, `m` and `[` is Tab, Enter and Escape, and is read as them.
  With `simplify: false` it stays the chord that was pressed (`<C-i>`), as
  a key comes from the keyboard: a mapping may then tell the two apart, and
  `simplify/1` is what makes it the plain key when none does.
  """
  @spec parse(String.t(), keyword) :: [key]
  def parse(string, opts \\ []) when is_binary(string), do: do_parse(string, opts, [])

  defp do_parse("", _opts, acc), do: Enum.reverse(acc)

  defp do_parse("<" <> rest, opts, acc) do
    with [name, tail] <- String.split(rest, ">", parts: 2),
         {name, tail} = closing(name, tail),
         {:ok, keys} <- named(name, opts) do
      do_parse(tail, opts, Enum.reverse(List.wrap(keys)) ++ acc)
    else
      _ -> do_parse(rest, opts, ["<" | acc])
    end
  end

  defp do_parse(string, opts, acc) do
    {g, rest} = String.next_grapheme(string)
    do_parse(rest, opts, [g | acc])
  end

  # the key itself may be a `>`: <C->>
  defp closing(name, ">" <> tail) when name != "" do
    if String.ends_with?(name, "-"), do: {name <> ">", tail}, else: {name, ">" <> tail}
  end

  defp closing(name, tail), do: {name, tail}

  # `<Esc>`, `<C-w>`, `<M-x>`, `<C-S-Tab>`, `<F5>`, `<Char-65>`, `<t_ku>`
  defp named(name, opts) do
    {mods, base} = split_mods(name, [])
    lower = String.downcase(base)
    simplify = Keyword.get(opts, :simplify, true)

    cond do
      base == "" ->
        :error

      # the leader is a key, or several, of the user's choosing
      mods == [] and lower == "leader" ->
        {:ok, parse(Keyword.get(opts, :leader, "\\"))}

      mods == [] and lower == "localleader" ->
        {:ok, parse(Keyword.get(opts, :localleader, "\\"))}

      is_map_key(@names, lower) ->
        {:ok, chord(mods, @names[lower], simplify)}

      base == "^?" ->
        {:ok, chord(mods, @del, simplify)}

      match?("char-" <> _, lower) ->
        with {:ok, char} <- by_number(lower), do: {:ok, chord(mods, char, simplify)}

      lower =~ ~r/^t_..$/u and mods == [] ->
        {:ok, "<t_" <> String.slice(base, 2, 2) <> ">"}

      # a character alone between < and > is not a key: with a modifier it is
      mods != [] and String.length(base) == 1 ->
        {:ok, chord(mods, base, simplify)}

      true ->
        :error
    end
  end

  # <Char-65>, <Char-0x41>, <Char-0101>: a character by its number
  defp by_number("char-" <> digits) do
    parsed =
      case digits do
        "0x" <> hex -> Integer.parse(hex, 16)
        "0" <> octal when octal != "" -> Integer.parse(octal, 8)
        decimal -> Integer.parse(decimal)
      end

    case parsed do
      {n, ""} when n > 0 and n <= 0x10FFFF -> {:ok, of_code(n)}
      _ -> :error
    end
  end

  # the key that types a character: the control characters are keys of
  # their own
  defp of_code(9), do: "Tab"
  defp of_code(10), do: "NL"
  defp of_code(13), do: "CR"
  defp of_code(27), do: "Esc"
  defp of_code(32), do: "Space"
  defp of_code(n) when n < 27, do: {:ctrl, <<n + ?a - 1>>}
  defp of_code(n) when n in 28..31, do: {:ctrl, <<n + ?@>>}
  defp of_code(127), do: @del
  defp of_code(n), do: <<n::utf8>>

  # S- C- M- (or A-) T- D- and 2- 3- 4-, in either case, before the name;
  # what is left is the name, which may itself be a - or have one in it
  defp split_mods(<<m, "-", rest::binary>>, acc) when m in ~c"CcMmAaSsDdTt234" and rest != "" do
    mod =
      case String.upcase(<<m>>) do
        "A" -> "M"
        other -> other
      end

    split_mods(rest, [mod | acc])
  end

  defp split_mods(base, acc), do: {Enum.reverse(acc), base}

  # A key from its modifiers and its name (or the character it types), as
  # it is written here. What Vim folds, this folds: Shift with a letter is
  # the capital; Ctrl with a letter ignores its case (`<C-W>` and `<C-w>`
  # are one key); Ctrl with `[`, `i`, `m`, `j`, `@` and `?` are <Esc>,
  # <Tab>, <CR>, <NL>, <Nul> and DEL, whatever else is held. The first
  # three are folded only when `simplify` says so: pressed, they are
  # chords, which a mapping may be given for (`simplify/1`).
  @folded %{"[" => "Esc", "i" => "Tab", "m" => "CR", "j" => "NL", "@" => "Nul", "?" => @del}
  @pressed ["[", "i", "m"]

  defp chord(mods, base, simplify \\ true)

  defp chord(mods, {:ctrl, char}, simplify),
    do: chord(Enum.uniq(["C" | mods]), char, simplify)

  defp chord(mods, base, simplify) do
    base = Map.get(@plain, base, base)
    letter? = base =~ ~r/^[A-Za-z]$/
    lower = String.downcase(base)

    {mods, base} =
      cond do
        "C" in mods and is_map_key(@folded, lower) and (simplify or lower not in @pressed) ->
          {mods -- ["C"], @folded[lower]}

        "C" in mods and letter? ->
          {mods, String.downcase(base)}

        "S" in mods and letter? ->
          {mods -- ["S"], String.upcase(base)}

        true ->
          {mods, base}
      end

    case Enum.filter(@mods, &(&1 in mods)) do
      [] -> if String.length(base) == 1, do: base, else: "<" <> base <> ">"
      ordered -> "<" <> Enum.map_join(ordered, &(&1 <> "-")) <> written(base) <> ">"
    end
  end

  # a character that types itself, as it is written after a modifier
  defp written(" "), do: "Space"
  defp written(@del), do: "^?"
  defp written(base), do: base

  @doc """
  A key as Neovim prints it (`keytrans()`, the listing of `:map`):
  `<Space>`, `<lt>`, `<C-W>`, `<M-C-A>`, `<NL>`. `parse/1` reads it back as
  the same key.

      iex> VimScenic.Core.Keys.print("<C-w>")
      "<C-W>"
      iex> VimScenic.Core.Keys.print(" ")
      "<Space>"
      iex> VimScenic.Core.Keys.parse("<C-j>")
      ["<NL>"]
      iex> VimScenic.Core.Keys.parse("<M-C-A>") == VimScenic.Core.Keys.parse("<C-M-a>")
      true
  """
  @spec print(key) :: String.t()
  def print(key) when is_map_key(@named_plain, key), do: "<" <> @named_plain[key] <> ">"

  def print("<" <> _ = key) do
    case Regex.run(~r/^<((?:[CMTSD234]-)*)(.+)>$/u, key) do
      [_, mods, base] ->
        mods = for <<m <- String.replace(mods, "-", "")>>, do: <<m>>

        {mods, base} =
          cond do
            "C" in mods and base =~ ~r/^[a-z]$/ -> {mods, String.upcase(base)}
            # after Ctrl a backslash is written as itself
            "C" in mods and base == "\\" -> {mods, base}
            true -> {mods, Map.get(@named_plain, base, base)}
          end

        "<" <> Enum.map_join(Enum.filter(@printed, &(&1 in mods)), &(&1 <> "-")) <> base <> ">"

      nil ->
        key
    end
  end

  def print(key), do: key

  @doc """
  A key as the interpreter is given it. Ctrl with `i`, `m` and `[` is
  pressed as a chord and is Tab, Enter and Escape to every command; a
  mapping is looked for under the chord first, and this is what the key
  becomes when there is none.

      iex> VimScenic.Core.Keys.simplify("<C-i>")
      "<Tab>"
      iex> VimScenic.Core.Keys.simplify("<C-S-m>")
      "<S-CR>"
      iex> VimScenic.Core.Keys.simplify("<C-w>")
      "<C-w>"
  """
  @spec simplify(key) :: key
  def simplify("<" <> _ = key) do
    with [_, mods, base] when base in @pressed <- Regex.run(~r/^<((?:[CMTSD234]-)+)(.)>$/u, key),
         mods = for(<<m <- String.replace(mods, "-", "")>>, do: <<m>>),
         true <- "C" in mods do
      chord(mods, base, true)
    else
      _ -> key
    end
  end

  def simplify(key), do: key

  @doc """
  The key that Alt was held with, when Alt is all that was held: `{:ok,
  key}`, or `:error` for any other key. (Neovim takes an Alt chord nothing
  is mapped to as Escape and then the key: a terminal sends the same bytes
  for both.) A mouse key is no such chord.

      iex> VimScenic.Core.Keys.alt("<M-j>")
      {:ok, "j"}
      iex> VimScenic.Core.Keys.alt("<M-Down>")
      {:ok, "<Down>"}
      iex> VimScenic.Core.Keys.alt("<M-C-x>")
      :error
  """
  @spec alt(key) :: {:ok, key} | :error
  def alt("<M-" <> rest) do
    base = String.slice(rest, 0..-2//1)

    cond do
      base == "" or base =~ ~r/^[CTSD234]-./u -> :error
      base =~ ~r/Mouse|Drag|Release|ScrollWheel/ -> :error
      is_map_key(@plain, base) -> {:ok, @plain[base]}
      String.length(base) == 1 -> {:ok, base}
      true -> {:ok, "<" <> base <> ">"}
    end
  end

  def alt(_key), do: :error

  @doc """
  Keys as the text a register holds for them: what `q` records, and what
  `@` reads back as keys (`from_text/1`).

  A key that types a character is that character, and Ctrl with a letter
  is the control character (`<Esc>` is `"\\e"`, `<CR>` is `"\\r"`). Any
  other key is three characters, the first of them U+0080: `<BS>` is
  `"\\u0080kb"`, as Vim has it (Vim has the byte 0x80 there, which is no
  text; here it is the character of that number, so that a register stays
  text and can be put and yanked back). A key held with modifiers is
  U+0080, U+00FC and the modifiers, and then the key.

      iex> VimScenic.Core.Keys.to_text(["i", "x", "<BS>", "<Esc>"])
      "ix\\u0080kb\\e"
      iex> VimScenic.Core.Keys.to_text(["<C-w>", "<S-Tab>", "<M-x>"])
      "\\u0017\\u0080kB\\u0080\\u00FC\\bx"
  """
  @spec to_text([key]) :: String.t()
  def to_text(keys) when is_list(keys), do: Enum.map_join(keys, &encode/1)

  defp encode("<" <> _ = key) when key != "<" do
    case Regex.run(~r/^<((?:[CMTSD234]-)*)(.+)>$/u, key) do
      [_, mods, base] ->
        mods = for <<m <- String.replace(mods, "-", "")>>, do: <<m>>
        base = if base == "^?", do: @del, else: base
        coded(mods, base)

      nil ->
        key
    end
  end

  defp encode(key), do: key

  # Vim's order: a key that has bytes of its own with Shift, or else with
  # Ctrl, is those bytes and the modifier is gone; Ctrl with a letter or one
  # of `? @ [ \ ] ^ _` is the control character; what is still held then
  # goes before the key.
  defp coded(mods, base) do
    {mods, code} =
      cond do
        "S" in mods and is_map_key(@modified_codes, {"S", base}) ->
          {mods -- ["S"], special(@modified_codes[{"S", base}])}

        "C" in mods and is_map_key(@modified_codes, {"C", base}) ->
          {mods -- ["C"], special(@modified_codes[{"C", base}])}

        is_map_key(@key_codes, base) ->
          {mods, special(@key_codes[base])}

        "C" in mods and base =~ ~r/^[a-zA-Z?@\[\\\]^_]$/ ->
          <<char>> = String.upcase(base)
          {mods -- ["C"], <<Bitwise.bxor(char, 0x40)>>}

        true ->
          {mods, base}
      end

    case Enum.reduce(@mod_bits, 0, fn {m, bit}, acc -> if m in mods, do: acc + bit, else: acc end) do
      0 -> code
      mask -> <<0x80::utf8, 0xFC::utf8, mask::utf8>> <> code
    end
  end

  # the bytes of a key as text: a byte that is no character alone is the
  # character of its number
  defp special(bytes), do: for(b <- bytes, into: "", do: <<b::utf8>>)

  # the keys that are three bytes to Vim, by those bytes as text
  @by_code (for {name, [128, _, _] = bytes} <- @codes.keys, into: %{} do
              {for(b <- bytes, into: "", do: <<b::utf8>>), name}
            end)
           |> Map.merge(
             for {mod, name, [128, _, _] = bytes} <- @codes.modified, into: %{} do
               {for(b <- bytes, into: "", do: <<b::utf8>>), mod <> "-" <> name}
             end
           )

  @doc """
  The keys a register's text is when it is run with `@`: `to_text/1`
  backwards. A line break in the text is `<NL>`, as it is to Vim.

      iex> VimScenic.Core.Keys.from_text("ix\\u0080kb\\e")
      ["i", "x", "<BS>", "<Esc>"]
      iex> VimScenic.Core.Keys.from_text("\\u0080\\u00FC\\bx\\n")
      ["<M-x>", "<NL>"]
  """
  @spec from_text(String.t()) :: [key]
  def from_text(text) when is_binary(text), do: decode(text, [])

  defp decode("", acc), do: Enum.reverse(acc)

  defp decode(text, acc) do
    case one(text) do
      {nil, rest} -> decode(rest, acc)
      {key, rest} -> decode(rest, [key | acc])
    end
  end

  # the first key of a text, and the rest of the text
  # (0x80 0xFE X is Vim's way to keep a byte 0x80 that is no key)
  defp one(<<0x80::utf8, 0xFE::utf8, ?X, rest::binary>>), do: {<<0x80::utf8>>, rest}

  defp one(<<0x80::utf8, 0xFC::utf8, mask::utf8, rest::binary>>) do
    mods = for {m, bit} <- @mod_bits, Bitwise.band(mask, bit) == bit, do: m
    # (the bits of 4- hold those of 2- and 3-)
    mods = if "4" in mods, do: mods -- ["2", "3"], else: mods

    case one(rest) do
      {nil, rest} ->
        {nil, rest}

      {key, rest} ->
        name =
          case key do
            "<" <> named when named != "" -> String.slice(named, 0..-2//1)
            char -> written(Map.get(@named_plain, char, char))
          end

        [key] = parse("<" <> Enum.map_join(mods, &(&1 <> "-")) <> name <> ">", simplify: false)
        {key, rest}
    end
  end

  defp one(<<0x80::utf8, a::utf8, b::utf8, rest::binary>>) do
    case @by_code[<<0x80::utf8, a::utf8, b::utf8>>] do
      nil -> {nil, rest}
      name -> {hd(parse("<" <> name <> ">", simplify: false)), rest}
    end
  end

  defp one(<<char, rest::binary>>) when char < 32 or char == 127,
    do: {hd(parse("<Char-#{char}>", simplify: false)), rest}

  defp one(text), do: String.next_grapheme(text)

  @doc "Every name Vim has for a key, in lower case, with the name Neovim prints the key by."
  @spec names() :: %{String.t() => String.t()}
  def names, do: @names

  @doc "Join keys back into notation, for display."
  @spec format([key]) :: String.t()
  def format(keys) do
    Enum.map_join(keys, fn
      " " -> "<Space>"
      key -> key
    end)
  end

  @doc """
  Keys as a person would say them: `<C-w>v` is `Ctrl-w v`, `<M-x>` is
  `Alt-x`, `]q` stays `]q`.
  """
  @spec describe(String.t() | [key]) :: String.t()
  def describe(keys) when is_binary(keys), do: keys |> parse() |> describe()

  def describe(keys) when is_list(keys) do
    keys
    |> Enum.map(&spoken/1)
    |> Enum.reduce({"", true}, fn {text, plain?}, {acc, after_plain?} ->
      # plain keys run together; a chord or a named key stands apart
      gap = if acc == "" or (plain? and after_plain?), do: "", else: " "
      {acc <> gap <> text, plain?}
    end)
    |> elem(0)
  end

  @mod_names %{
    ?C => "Ctrl",
    ?M => "Alt",
    ?T => "Meta",
    ?S => "Shift",
    ?D => "Super",
    ?2 => "Double",
    ?3 => "Triple",
    ?4 => "Quadruple"
  }
  @key_names %{"CR" => "Enter", "lt" => "<", "BS" => "Backspace", "Del" => "Delete"}

  defp spoken(" "), do: {"Space", false}

  defp spoken(key) do
    case Regex.run(~r/^<((?:[CMTSD234]-)*)(.+)>$/u, key) do
      [_, mods, base] ->
        mods = for <<m <- String.replace(mods, "-", "")>>, do: @mod_names[m]
        {Enum.join(mods ++ [Map.get(@key_names, base, base)], "-"), false}

      nil ->
        {key, true}
    end
  end

  @doc "Whether a key types a character."
  @spec printable?(key) :: boolean
  def printable?("<" <> rest) when rest != "", do: false
  def printable?(_key), do: true

  @doc """
  The key for a Scenic input event, or nil when the event is not a key press
  the editor acts on.
  """
  @spec from_input(term) :: key | nil
  def from_input({:codepoint, {codepoint, mods}}) when is_binary(codepoint) do
    if Enum.any?(mods, &(&1 in [:ctrl, :alt, :meta])), do: nil, else: codepoint
  end

  def from_input({:key, {key, state, mods}}) when state in [1, 2] do
    held = Enum.filter([:ctrl, :alt, :shift, :meta], &(&1 in mods))
    command? = Enum.any?(held, &(&1 in [:ctrl, :alt, :meta]))

    cond do
      is_map_key(@special_keys, key) ->
        special(@special_keys[key], held)

      f_key?(key) ->
        special("F" <> (key |> Atom.to_string() |> String.replace_prefix("key_f", "")), held)

      not command? ->
        nil

      true ->
        case printable_base(key, :shift in held, :ctrl in held) do
          nil -> nil
          # (Ctrl-I as it was pressed, not yet Tab: see `simplify/1`)
          {base, shift_used?} -> chord(mod_letters(held, shift_used?), base, false)
        end
    end
  end

  def from_input(_event), do: nil

  defp special(name, []), do: "<" <> name <> ">"
  defp special(name, held), do: chord(mod_letters(held, false), name)

  defp mod_letters(held, shift_used?) do
    Enum.flat_map(held, fn
      :ctrl -> ["C"]
      :alt -> ["M"]
      :meta -> ["D"]
      :shift -> if shift_used?, do: [], else: ["S"]
    end)
  end

  defp f_key?(key), do: Atom.to_string(key) =~ ~r/^key_f\d{1,2}$/

  # The character a printable key stands for in a chord, and whether Shift
  # was folded into it (`<M-:>` rather than `<M-S-;>`).
  defp printable_base(key, shift?, ctrl?) do
    case Atom.to_string(key) do
      # Ctrl ignores a letter's case, so Shift stays a modifier: `<C-S-v>`.
      <<"key_", letter>> when letter in ?a..?z and ctrl? ->
        {<<letter>>, false}

      <<"key_", letter>> when letter in ?a..?z ->
        if shift?, do: {String.upcase(<<letter>>), true}, else: {<<letter>>, false}

      _ ->
        case @printable_keys[key] do
          nil -> nil
          {"Space", _} -> {"Space", false}
          {plain, shifted} -> if shift?, do: {shifted, true}, else: {plain, false}
        end
    end
  end
end
