defmodule VimScenic.Core.Keys do
  @moduledoc """
  Keys in Vim notation.

  A key is a string: a printable grapheme (`"a"`, `"A"`, `" "`, `"<"`) or a
  name in angle brackets (`"<Esc>"`, `"<CR>"`, `"<C-w>"`, `"<M-x>"`). The same
  notation is used by keymaps, by tests and by the driver, and `parse/1` turns
  a string of it (`"ciwfoo<Esc>"`) into a list of keys.

  `from_input/1` produces these keys from Scenic input events. Printable text
  arrives as codepoints; chords and keys that type nothing arrive as key
  events. A printable key press is ignored here because its codepoint follows.
  """

  @named %{
    "esc" => "<Esc>",
    "cr" => "<CR>",
    "enter" => "<CR>",
    "return" => "<CR>",
    "tab" => "<Tab>",
    "bs" => "<BS>",
    "del" => "<Del>",
    "up" => "<Up>",
    "down" => "<Down>",
    "left" => "<Left>",
    "right" => "<Right>",
    "home" => "<Home>",
    "end" => "<End>",
    "pageup" => "<PageUp>",
    "pagedown" => "<PageDown>",
    "insert" => "<Insert>",
    "space" => " ",
    "lt" => "<",
    "bar" => "|",
    "bslash" => "\\"
  }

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

  @doc "Split a string of Vim notation into keys."
  @spec parse(String.t()) :: [key]
  def parse(string) when is_binary(string), do: do_parse(string, [])

  defp do_parse("", acc), do: Enum.reverse(acc)

  defp do_parse("<" <> rest, acc) do
    with [name, tail] <- String.split(rest, ">", parts: 2),
         {:ok, key} <- named(name) do
      do_parse(tail, [key | acc])
    else
      _ -> do_parse(rest, ["<" | acc])
    end
  end

  defp do_parse(string, acc) do
    {g, rest} = String.next_grapheme(string)
    do_parse(rest, [g | acc])
  end

  # `<Esc>`, `<C-w>`, `<M-x>`, `<C-S-Tab>`, `<F5>`
  defp named(name) do
    {mods, base} = split_mods(name, [])
    lower = String.downcase(base)

    cond do
      base == "" ->
        :error

      mods == [] and is_map_key(@named, lower) ->
        {:ok, @named[lower]}

      mods == [] and lower =~ ~r/^f\d{1,2}$/ ->
        {:ok, "<F" <> String.slice(lower, 1..-1//1) <> ">"}

      mods == [] ->
        :error

      true ->
        {:ok, chord(mods, canonical_base(base))}
    end
  end

  defp split_mods(<<m, "-", rest::binary>>, acc) when m in ~c"CcMmAaSsDd" and rest != "" do
    mod =
      case <<m>> |> String.upcase() do
        "A" -> "M"
        other -> other
      end

    split_mods(rest, [mod | acc])
  end

  defp split_mods(base, acc), do: {Enum.reverse(acc), base}

  defp canonical_base(base) do
    lower = String.downcase(base)

    cond do
      lower == "space" ->
        "Space"

      is_map_key(@named, lower) ->
        @named[lower] |> String.trim_leading("<") |> String.trim_trailing(">")

      lower =~ ~r/^f\d{1,2}$/ ->
        "F" <> String.slice(lower, 1..-1//1)

      true ->
        base
    end
  end

  # Build a chord in canonical order. Ctrl with a letter ignores case, as in
  # Vim: `<C-W>` and `<C-w>` are the same key.
  defp chord(mods, base) do
    base = if "C" in mods and String.length(base) == 1, do: String.downcase(base), else: base
    ordered = Enum.filter(["C", "M", "S", "D"], &(&1 in mods))

    case {ordered, base} do
      {["C"], "["} -> "<Esc>"
      {["C"], "m"} -> "<CR>"
      {["C"], "i"} -> "<Tab>"
      _ -> "<" <> Enum.map_join(ordered, &(&1 <> "-")) <> base <> ">"
    end
  end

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

  @mod_names %{?C => "Ctrl", ?M => "Alt", ?S => "Shift", ?D => "Super"}
  @key_names %{"CR" => "Enter", "lt" => "<", "BS" => "Backspace", "Del" => "Delete"}

  defp spoken(" "), do: {"Space", false}

  defp spoken(key) do
    case Regex.run(~r/^<((?:[CMSD]-)*)(.+)>$/u, key) do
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
          {base, shift_used?} -> chord(mod_letters(held, shift_used?), base)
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
