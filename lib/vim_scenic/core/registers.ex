defmodule VimScenic.Core.Registers do
  @moduledoc """
  The registers, and Vim's rules for which of them a yank or a delete goes
  to (`op_yank` and `op_delete` of Vim's `ops.c`).

  A register holds `%{text:, linewise:}`. The ones kept here:

    * `"0`: the last yank that named no register;
    * `"1` to `"9`: deletes of a line or more, newest first. Each such
      delete moves `"1` to `"2`, `"2` to `"3` and so on, and what was in
      `"9` is lost;
    * `"-`: the last delete of less than a line that named no register;
    * `"a` to `"z`: what is put there by name. Named with a capital, a
      yank or delete is added to what the register holds;
    * `"*` and `"+`: what was last sent to the selection and the
      clipboard (whoever owns the registers passes it on to the system);
    * `""`, the unnamed register, is not one of its own: it is whichever
      register was written last, and `get/2` reads that one.

  The black hole `"_` takes text and keeps nothing; read, it is an empty
  text.

  ## Yank

  `y` writes the register it names, or `"0` when it names none, and that
  register becomes the unnamed one.

  ## Delete

  `d`, `c`, `x`, `s` and the rest write up to three registers:

    1. the register named, if one is;
    2. `"1`, shifting the others, when the text is a line or more: whole
       lines, or characters that reach into another line. Also after one of
       the motions Vi always did this for, however little they took
       (`opts[:reg_one]`: `%`, `(`, `)`, `` ` ``, `/`, `?`, `n`, `N`, `{`
       and `}`);
    3. `"-`, when no register was named and the text is within one line.

  The unnamed register is the last of those written, except that a delete
  that adds to a register (`"Add`) leaves it the one added to.
  """

  defstruct slots: %{}, previous: nil

  @type value :: %{text: String.t(), linewise: boolean}
  @type name :: String.t() | nil
  @type t :: %__MODULE__{slots: %{String.t() => value}, previous: String.t() | nil}

  # the registers `:registers` shows from here, in Vim's order
  @order ["\""] ++
           Enum.map(?0..?9, &<<&1>>) ++ Enum.map(?a..?z, &<<&1>>) ++ ["-", "*", "+"]

  @spec new(%{String.t() => value}) :: t
  def new(slots \\ %{}), do: %__MODULE__{slots: Map.delete(slots, "\""), previous: nil}

  @doc """
  Whether a register can be named for writing with `"x`: a letter, a digit,
  `-`, `"`, `*`, `+` or `_`. (`".`, `"%`, `":` and `"/` can only be read.)
  """
  @spec writable?(String.t()) :: boolean
  def writable?(name), do: name =~ ~r/^[A-Za-z0-9\-"*+_]$/

  @doc "Text was yanked, into `name` if a register was named."
  @spec yank(t, name, value) :: t
  def yank(%__MODULE__{} = regs, "_", _value), do: regs
  def yank(%__MODULE__{} = regs, name, value), do: write(regs, name || "0", value)

  @doc """
  Text was deleted, into `name` if a register was named. `reg_one: true`
  says the motion was one after which `"1` is always written.
  """
  @spec delete(t, name, value, keyword) :: t
  def delete(regs, name, value, opts \\ [])
  def delete(%__MODULE__{} = regs, "_", _value, _opts), do: regs

  def delete(%__MODULE__{} = regs, name, value, opts) do
    within_line? = not value.linewise and not String.contains?(value.text, "\n")
    regs = if name, do: write(regs, name, value), else: regs

    regs =
      if not within_line? or opts[:reg_one] do
        slots = Enum.reduce(9..2//-1, regs.slots, &shift/2)
        previous = if append?(name), do: regs.previous, else: "1"
        %{regs | slots: Map.put(slots, "1", value), previous: previous}
      else
        regs
      end

    if name == nil and within_line?, do: write(regs, "-", value), else: regs
  end

  # "8 goes to "9, "7 to "8, ...
  defp shift(n, slots) do
    case slots[<<n - 1 + ?0>>] do
      nil -> Map.delete(slots, <<n + ?0>>)
      value -> Map.put(slots, <<n + ?0>>, value)
    end
  end

  defp append?(<<letter>>) when letter in ?A..?Z, do: true
  defp append?(_name), do: false

  # Write a register by name, and make it the unnamed one. A capital adds
  # to the register: on the same line when it holds characters, as lines of
  # their own when either is lines, and as more lines of the block when it
  # holds a block (which stays as wide as it was). What is added to
  # characters is characters, whatever it was yanked as.
  defp write(regs, <<letter>> = name, value) when letter in ?A..?Z do
    slot = String.downcase(name)

    joined =
      case regs.slots[slot] do
        nil ->
          value

        old ->
          linewise = old.linewise or value.linewise
          block? = not linewise and is_map_key(old, :block)
          apart = if linewise or block?, do: "\n", else: ""
          joined = %{text: old.text <> apart <> value.text, linewise: linewise}
          if block?, do: Map.put(joined, :block, old.block), else: joined
      end

    %{regs | slots: Map.put(regs.slots, slot, joined), previous: slot}
  end

  # `""` named outright is "0
  defp write(regs, "\"", value), do: write(regs, "0", value)

  defp write(regs, name, value),
    do: %{regs | slots: Map.put(regs.slots, name, value), previous: name}

  @doc """
  Take in the text a buffer command put in a register: `how` is what the
  command says of it (`%{operator: "y" | "d" | "c", reg_one: boolean}`, or
  nil for a delete with nothing to say).
  """
  @spec take(t, name, value, map | nil) :: t
  def take(%__MODULE__{} = regs, name, value, %{operator: "y"}), do: yank(regs, name, value)

  def take(%__MODULE__{} = regs, name, value, how),
    do: delete(regs, name, value, reg_one: !!how[:reg_one])

  @doc """
  What a register holds, or nil. The unnamed register (`nil` or `"\\""`) is
  the one written last; a capital reads the register of its letter.
  """
  @spec get(t, name) :: value | nil
  # the black hole gives back nothing, which is not the same as holding
  # nothing: a put from it is no error, and over whole lines it leaves an
  # empty one
  def get(%__MODULE__{}, "_"), do: %{text: "", linewise: false}

  def get(%__MODULE__{} = regs, name) when name in [nil, "\""], do: regs.slots[regs.previous || "0"]

  def get(%__MODULE__{} = regs, <<letter>> = name) when letter in ?A..?Z,
    do: regs.slots[String.downcase(name)]

  def get(%__MODULE__{} = regs, name), do: regs.slots[name]

  @doc """
  Set a register outright, as a script does (Vim's `setreg()`): nothing is
  shifted. A capital adds; the unnamed register becomes this one.
  """
  @spec put(t, name, value) :: t
  def put(%__MODULE__{} = regs, "_", _value), do: regs
  def put(%__MODULE__{} = regs, name, value), do: write(regs, name || "\"", value)

  @doc """
  Keys that were recorded with `q`, as text (`VimScenic.Core.Keys.to_text/1`):
  they are the register from then on, as characters. A capital name adds
  them to the end of what the register holds, on its last line. The
  unnamed register goes on naming what it named; `"` given as the name is
  register 0, as it is in Vim.
  """
  @spec record(t, name, String.t()) :: t
  def record(%__MODULE__{} = regs, "\"", text), do: record(regs, "0", text)

  def record(%__MODULE__{} = regs, <<letter>> = name, text) when letter in ?A..?Z do
    slot = String.downcase(name)

    value =
      case regs.slots[slot] do
        nil -> %{text: text, linewise: false}
        old -> %{old | text: old.text <> text}
      end

    %{regs | slots: Map.put(regs.slots, slot, value)}
  end

  def record(%__MODULE__{} = regs, name, text),
    do: %{regs | slots: Map.put(regs.slots, name, %{text: text, linewise: false})}

  @doc """
  The keys a register is when it is run with `@`, or nil when it holds
  nothing: its text as keys, a line break between its lines (which is the
  key `<NL>`), and after the last when they are whole lines.
  """
  @spec keys(value | nil) :: [VimScenic.Core.Keys.key()] | nil
  def keys(nil), do: nil

  def keys(%{text: text, linewise: linewise}),
    do: VimScenic.Core.Keys.from_text(text <> if(linewise, do: "\n", else: ""))

  @doc """
  The buffer commands that put a register into text being typed
  (`i_CTRL-R`). `how` is `:typed` for CTRL-R and CTRL-R CTRL-R, `:literal`
  for CTRL-R CTRL-O and `:fix_indent` for CTRL-R CTRL-P.

  As typed, the register's lines are typed one after another with Enter
  between them (and after the last, when they are whole lines), so
  `'autoindent'` indents each as it would a typed line. The other two are
  a put before the cursor, which indents nothing; `:fix_indent` then gives
  what was put the indent of the line.

  Neovim puts a register of several lines even on plain CTRL-R, when it is
  a named or numbered register or the clipboard: typing a long text key by
  key was slow and re-indented it. One line is still typed.
  """
  @spec insertion(name, value, :typed | :literal | :fix_indent) :: [term]
  def insertion(name, %{text: text, linewise: linewise} = value, how) do
    lines = String.split(text, "\n")
    put? = how != :typed or (length(lines) > 1 and (name || "") =~ ~r/^[A-Za-z0-9*+]$/)

    if put? do
      [{:insert_register, value, how == :fix_indent}]
    else
      typed = lines |> Enum.map(&{:insert_text, &1}) |> Enum.intersperse({:insert_text, "\n"})
      typed = if linewise, do: typed ++ [{:insert_text, "\n"}], else: typed
      Enum.reject(typed, &(&1 == {:insert_text, ""}))
    end
  end

  @doc "The names of the registers kept here, in the order `:registers` lists them."
  @spec names() :: [String.t()]
  def names, do: @order

  @doc """
  Whether a buffer command puts text in a register: an operator that
  deletes, changes or yanks. One that names a register that can only be
  read is refused before it runs.
  """
  @spec writes?(term) :: boolean
  def writes?({:operate, op, _target, _count}), do: op in [:delete, :change, :yank]
  def writes?(_command), do: false

  @doc "The registers that hold something, in the order `:registers` lists them: `{name, value}`."
  @spec list(t) :: [{String.t(), value}]
  def list(%__MODULE__{} = regs) do
    for name <- @order, value = get(regs, name), value != nil, do: {name, value}
  end

  @doc "Every register by name, with the unnamed one as `\"\\\"\"`: for comparing two sets."
  @spec to_map(t) :: %{String.t() => value}
  def to_map(%__MODULE__{} = regs), do: Map.new(list(regs))
end
