defmodule VimScenic.Core.Vim do
  @moduledoc """
  The modal key interpreter.

      feed(state, key, ctx) :: {state, [command]}

  `state` is the mode, the keys typed so far for the command in progress, the
  command line, and what `.` and `;` repeat. The interpreter never sees a
  document: `d3w` comes out as `{:buf, {:operate, :delete, {:motion,
  :word_fwd}, 3}, nil}` and the buffer resolves it. That keeps this module
  pure, so the whole grammar runs in tests without a window or a process.

  ## Commands

    * `{:buf, cmd, register}` — a buffer command for the focused view. When
      the receipt carries text (a yank or delete), it goes to `register`
      (nil is the unnamed register).
    * `{:paste, :after | :before, register, count}`
    * `{:insert_register, register}` — insert a register's text at the cursor,
      as if it were typed; `{:insert_register, register, :literal}` as it is
      with no indent added, `{..., :fix_indent}` with its indent made the
      line's
    * `{:expression, text}` — the expression the register `"=` is to hold
    * `{:cmdline_object, :word | :WORD | :file | :line}` — put what is under
      the cursor in the buffer on the command line
    * `{:search, source, direction}` — remember this as the last search
      (`source` is `%{source:, no_scs: true}` for a search `*` or `#` made,
      being made again)
    * `{:prompt, tag, text}` — a command line was accepted; `tag` is `:ex` for
      `:` and whatever `prompt/4` was given otherwise
    * `{:command, name, args, count}` — a key bound to a named command
    * `{:incsearch, source | nil}` — the search being typed, for highlighting
    * `:complete` — Tab on the command line
    * `:lang_toggle` — CTRL-^ where text is typed: switch `:lmap` mappings
    * `:escape` — Esc with nothing pending
    * `{:unsupported, what}` — a key Vim has and this editor has not built;
      `what` begins the sentence that says so ("gq is", "Marks are")

  ## Keys that are not built

  A key this grammar does not know is looked up in Vim's own table
  (`VimScenic.Core.Vim.Table`). If Vim has it, it is answered with
  `:unsupported`, after taking what the command takes in Vim: the character
  after `gr`, the motion after `gq`. So a key that is not built is never read
  as another command, and never silently dropped. A key Vim has no command
  for is ignored, as Vim ignores it.

  ## Success and failure

  The interpreter cannot know whether `cfx` will find an `x`. It enters insert
  mode optimistically, and whoever runs the commands reports back with
  `succeeded/1` or `failed/1`. A failure returns to normal mode; a success
  commits the change that `.` will repeat.
  """

  alias VimScenic.Core.{Keymap, Keys, TextObject}
  alias VimScenic.Core.Vim.Table

  defstruct mode: :normal,
            keys: [],
            last_find: nil,
            last_change: nil,
            pending_change: nil,
            fallback: nil,
            rec: nil,
            insert_count: 1,
            cmdline: nil,
            history: %{},
            # the text the last insert typed (Vim's `".`), and the commands
            # that typed it
            inserted: nil,
            inserted_cmds: [],
            recording: false,
            # the count and the register typed for the last command that
            # was completed, and the count of the one before it (Vim's
            # v:count, v:register and v:prevcount)
            count: 0,
            prev_count: 0,
            register: nil

  @type mode :: :normal | :insert | :visual | :visual_line | :cmdline
  @type t :: %__MODULE__{}
  @type ctx :: %{
          optional(:keymaps) => [Keymap.t() | nil],
          optional(:search) =>
            %{
              required(:source) => String.t(),
              required(:dir) => :forward | :backward,
              optional(:no_scs) => true
            }
            | nil
        }

  @motions %{
    "h" => :left,
    "<Left>" => :left,
    "<BS>" => :backspace,
    "<C-h>" => :backspace,
    "l" => :right,
    "<Right>" => :right,
    " " => :space,
    "j" => :down,
    "<Down>" => :down,
    "<NL>" => :down,
    "<C-n>" => :down,
    "k" => :up,
    "<Up>" => :up,
    "<C-p>" => :up,
    "w" => :word_fwd,
    "W" => :WORD_fwd,
    "b" => :word_back,
    "B" => :WORD_back,
    "e" => :word_end,
    "E" => :WORD_end,
    "0" => :line_start,
    "<Home>" => :line_start,
    "^" => :first_nonblank,
    "$" => :line_end,
    "<End>" => :line_end,
    "G" => :file_end,
    "{" => :para_back,
    "}" => :para_fwd,
    "%" => :match_pair,
    "H" => :screen_top,
    "M" => :screen_middle,
    "L" => :screen_bottom,
    "+" => :next_line_nonblank,
    "<CR>" => :next_line_nonblank,
    "-" => :prev_line_nonblank,
    "_" => :line_nonblank,
    "|" => :column
  }

  @operators %{
    ["d"] => :delete,
    ["c"] => :change,
    ["y"] => :yank,
    [">"] => :indent,
    ["<"] => :outdent,
    ["g", "u"] => :lower,
    ["g", "U"] => :upper,
    ["g", "~"] => :swap_case
  }

  @scrolls %{
    "<C-d>" => {:scroll, :half, 1},
    "<C-u>" => {:scroll, :half, -1},
    "<C-f>" => {:scroll, :page, 1},
    "<PageDown>" => {:scroll, :page, 1},
    "<C-b>" => {:scroll, :page, -1},
    "<PageUp>" => {:scroll, :page, -1}
  }

  @spec new() :: t
  def new, do: %__MODULE__{}

  @doc """
  Feed one key. In a key's place may come `{:command, name, args}`: what a
  mapping to a command stands for (`VimScenic.Core.Typeahead`). It takes the
  count and the register typed before it, as a key would.
  """
  @spec feed(t, Keys.key() | {:command, String.t(), list}, ctx) :: {t, [term]}
  def feed(state, key, ctx \\ %{})

  def feed(%__MODULE__{mode: :insert} = st, {:command, name, args}, ctx) do
    {st, cmds} = bound(%{st | keys: []}, {name, args}, nil, ctx)
    {record(st, cmds), cmds}
  end

  def feed(%__MODULE__{mode: :cmdline} = st, {:command, name, args}, _ctx),
    do: {%{st | keys: []}, [{:command, name, args, nil}]}

  def feed(%__MODULE__{keys: keys} = st, {:command, name, args}, ctx) do
    {register, count} =
      case take_prefix(keys) do
        {register, count, _rest, _counting} -> {register, count}
        _ -> {nil, nil}
      end

    {st, cmds} = bound(%{st | keys: []}, {name, args}, {register, count}, ctx)
    {%{st | prev_count: st.count, count: count || 0, register: register}, cmds}
  end

  def feed(%__MODULE__{mode: :insert} = st, key, ctx), do: insert(st, key, ctx)
  def feed(%__MODULE__{mode: :cmdline} = st, key, ctx), do: cmdline(st, key, ctx)

  # `"=`: the expression register. Its expression is asked for on a command
  # line of its own, and the command goes on from there with the register
  # named.
  def feed(%__MODULE__{keys: [_ | _] = keys} = st, "=", ctx) do
    if take_prefix(keys) == :wait do
      st = prompt(st, "=", :expression)
      {%{st | cmdline: %{st.cmdline | resume: keys ++ ["="]}}, []}
    else
      feed_command(st, "=", ctx)
    end
  end

  def feed(%__MODULE__{} = st, key, ctx), do: feed_command(st, key, ctx)

  defp feed_command(st, key, ctx) do
    keys = st.keys ++ [key]

    case command(st, keys, ctx) do
      :wait -> {%{st | keys: keys}, []}
      :invalid -> {%{st | keys: []}, []}
      {%__MODULE__{} = st, cmds} -> {remember_prefix(%{st | keys: []}, keys), cmds}
    end
  end

  @doc """
  What the next key is to the interpreter, which decides what may stand for
  it (`VimScenic.Core.Typeahead.next/4`):

    * `map`: the mode whose mappings apply: `:normal` or `:visual` where a
      command begins (after a count and a register too), `:operator` where
      an operator waits for its motion, `:insert`, `:cmdline`; `nil` where
      a command has begun and takes this key itself, as `f`, `"`, `g`,
      `CTRL-W` and `i_CTRL-R` do: Vim maps nothing there;
    * `zero`: a count is being typed, so a `0` is a digit of it;
    * `command`: the key is read as a command and not as text (the
      character after `f`, `t` and `r` is text, and so is all of Insert
      mode and the command line): `'langmap'` applies to commands only.
  """
  @spec expects(t) :: %{map: atom | nil, zero: boolean, command: boolean}
  def expects(%__MODULE__{mode: mode, keys: keys}) when mode in [:insert, :cmdline],
    do: %{map: if(keys == [], do: mode), zero: false, command: false}

  def expects(%__MODULE__{mode: mode, keys: keys}) do
    begins = if mode == :normal, do: :normal, else: :visual

    case take_prefix(keys) do
      # the name of the register
      wait when wait in [:wait, :invalid] ->
        %{map: nil, zero: false, command: true}

      {_register, _count, rest, counting} ->
        with [_ | _] <- rest,
             :normal <- begins,
             {:operator, _op, _keys, after_op} <- split_operator(rest),
             {count, []} <- take_count(after_op) do
          %{map: :operator, zero: count != nil, command: true}
        else
          [] -> %{map: begins, zero: counting, command: true}
          _ -> %{map: nil, zero: false, command: List.last(keys) not in ~w(f F t T r)}
        end
    end
  end

  # What was typed before the command just completed: its register, and its
  # count (for an operator, its own count times its motion's: `2d3w` is 6).
  defp remember_prefix(st, keys) do
    {register, count, rest, _counting} =
      with other when is_atom(other) <- take_prefix(keys), do: {nil, nil, keys, false}

    inner =
      case split_operator(rest) do
        {:operator, _op, _keys, after_op} -> elem(take_count(after_op), 0)
        :none -> nil
      end

    %{st | prev_count: st.count, count: times(count, inner) || 0, register: register}
  end

  @doc "The commands just returned all applied."
  @spec succeeded(t) :: t
  def succeeded(%__MODULE__{pending_change: nil} = st), do: %{st | fallback: nil}

  def succeeded(%__MODULE__{pending_change: change} = st) do
    %{st | last_change: change, pending_change: nil, fallback: nil}
  end

  @doc "One of the commands just returned did not apply."
  @spec failed(t) :: t
  def failed(%__MODULE__{fallback: nil} = st), do: %{st | pending_change: nil, keys: []}

  def failed(%__MODULE__{fallback: mode} = st) do
    %{st | mode: mode, rec: nil, pending_change: nil, fallback: nil, keys: [], insert_count: 1}
  end

  @doc """
  The key just typed in Insert mode had nothing to do (Backspace at the very
  start of the text). It is not part of what was typed: `.` does not type it
  again.
  """
  @spec untyped(t) :: t
  def untyped(%__MODULE__{mode: :insert, rec: [_begin, _ | _] = rec} = st),
    do: %{st | rec: List.delete_at(rec, -1)}

  def untyped(%__MODULE__{} = st), do: st

  @doc """
  The buffer made the change in a way that is repeated differently from how
  it was asked for (`3J` with two lines left is repeated as `2J`).
  """
  @spec redo_with(t, term) :: t
  def redo_with(%__MODULE__{pending_change: [{:buf, _cmd, register}]} = st, cmd),
    do: %{st | pending_change: [{:buf, cmd, register}]}

  def redo_with(%__MODULE__{} = st, _cmd), do: st

  @doc "Enter visual mode over a selection the buffer already has, as `gv` does."
  @spec visual(t, :char | :line) :: t
  def visual(%__MODULE__{} = st, :char), do: %{st | mode: :visual}
  def visual(%__MODULE__{} = st, :line), do: %{st | mode: :visual_line}

  @doc "Back to normal mode with nothing pending, as on a focus change."
  @spec reset(t) :: t
  def reset(%__MODULE__{} = st) do
    %{st | mode: :normal, keys: [], rec: nil, pending_change: nil, fallback: nil, cmdline: nil}
  end

  @doc "Open a command line with a label of your own. Accepting it emits `{:prompt, tag, text}`."
  @spec prompt(t, String.t(), term, String.t()) :: t
  def prompt(%__MODULE__{} = st, label, tag, text \\ "") do
    return = if st.mode == :cmdline, do: st.cmdline.return, else: st.mode

    line = %{
      label: label,
      tag: tag,
      text: text,
      pos: String.length(text),
      hist: nil,
      return: return,
      op: nil,
      count: nil,
      # the keys of a command that was being typed, to go on with after
      # (`"=` asks for its expression in the middle of one)
      resume: []
    }

    %{st | mode: :cmdline, cmdline: line, keys: []}
  end

  @doc "Replace the text on the open command line."
  @spec set_cmdline(t, String.t()) :: t
  def set_cmdline(%__MODULE__{cmdline: nil} = st, _text), do: st

  def set_cmdline(%__MODULE__{cmdline: line} = st, text) do
    %{st | cmdline: %{line | text: text, pos: String.length(text)}}
  end

  @doc "Type text into the open command line at its cursor."
  @spec type(t, String.t()) :: t
  def type(%__MODULE__{cmdline: nil} = st, _text), do: st

  def type(%__MODULE__{cmdline: line} = st, text) do
    text = String.replace(text, ~r/[\r\n]+/, " ")

    %{
      st
      | cmdline: %{
          line
          | text: splice(line, line.pos, 0, text),
            pos: line.pos + String.length(text)
        }
    }
  end

  @doc """
  The mode by the name Vim's `mode()` gives it: `n`, `no` (an operator is
  waiting for its motion), `i`, `v`, `V` or `c`.
  """
  @spec mode_name(t) :: String.t()
  def mode_name(%__MODULE__{mode: :normal, keys: []}), do: "n"

  def mode_name(%__MODULE__{mode: :normal, keys: keys}) do
    with {_register, _count, rest, _counting} <- take_prefix(keys),
         {:operator, _op, _keys, _after} <- split_operator(rest) do
      "no"
    else
      _ -> "n"
    end
  end

  def mode_name(%__MODULE__{mode: :insert}), do: "i"
  def mode_name(%__MODULE__{mode: :visual}), do: "v"
  def mode_name(%__MODULE__{mode: :visual_line}), do: "V"
  def mode_name(%__MODULE__{mode: :cmdline}), do: "c"

  @doc "The mode as shown in the status line."
  @spec label(t) :: String.t()
  def label(%__MODULE__{mode: mode, keys: keys}) do
    case mode do
      :normal -> if Enum.any?(keys, &is_map_key(@operators, [&1])), do: "O-PENDING", else: "NORMAL"
      :insert -> "INSERT"
      :visual -> "VISUAL"
      :visual_line -> "V-LINE"
      :cmdline -> "COMMAND"
    end
  end

  # ── normal and visual: one command ──────────────────────────────────────

  defp command(st, keys, ctx) do
    case take_prefix(keys) do
      :wait ->
        :wait

      # what was typed after `"` names no register: the command is off
      :invalid ->
        :invalid

      {register, count, rest, _counting} ->
        mode = if st.mode == :normal, do: :normal, else: :visual

        cond do
          rest == [] ->
            :wait

          true ->
            case Keymap.lookup(ctx[:keymaps] || [], mode, rest) do
              {:exact, binding} ->
                bound(st, binding, {register, count}, ctx)

              :prefix ->
                :wait

              :none when mode == :normal ->
                st |> normal(register, count, rest, ctx) |> or_unbuilt(st, :normal, rest, ctx)

              :none ->
                st |> visual(register, count, rest, ctx) |> or_unbuilt(st, :visual, rest, ctx)
            end
        end
    end
  end

  # What the grammar could make nothing of may be a command of Vim's that
  # is not built.
  defp or_unbuilt(:invalid, st, :normal, keys, _ctx), do: unbuilt_key(st, :normal, keys)

  defp or_unbuilt(:invalid, st, :visual, keys, ctx) do
    case Table.lookup(:visual, keys) do
      # not a Visual-mode command; one of Normal mode that is built for
      # neither is said to be missing, anything else is no command here
      :none ->
        if normal(st, nil, nil, keys, ctx) == :invalid,
          do: unbuilt_key(st, :normal, keys),
          else: :invalid

      found ->
        answer(st, found)
    end
  end

  defp or_unbuilt(result, _st, _mode, _keys, _ctx), do: result

  defp unbuilt_key(st, mode, keys), do: answer(st, Table.lookup(mode, keys))

  defp answer(st, {:command, entry}), do: {st, [unsupported(entry)]}
  defp answer(_st, :wait), do: :wait
  defp answer(_st, :none), do: :invalid

  defp unsupported(entry), do: {:unsupported, entry.shown <> " is"}

  # What may come before a command: counts and registers, in any order and
  # as many as are typed (`3"ap`, `"a3p`; in `2"a"b3p` the counts multiply
  # and the last register is the one). `:wait` while a register's name is
  # still to come, `:invalid` when what came is the name of no register;
  # else the register, the count, the keys that follow, and whether the
  # last thing typed was a digit of a count.
  defp take_prefix(keys), do: take_prefix(keys, nil, nil, false)

  defp take_prefix(keys, register, count, counting) do
    case take_count(keys) do
      {nil, ["\""]} ->
        :wait

      {nil, ["\"", name | rest]} ->
        if name =~ ~r{^[A-Za-z0-9/.%:=#"\-_*+]$},
          do: take_prefix(rest, name, count, false),
          else: :invalid

      {nil, rest} ->
        {register, count, rest, counting}

      {n, rest} ->
        take_prefix(rest, register, times(count, n), true)
    end
  end

  defp take_count([<<d>> | _] = keys) when d in ?1..?9 do
    {digits, rest} = Enum.split_while(keys, &(&1 =~ ~r/^\d$/))
    {digits |> Enum.join() |> String.to_integer(), rest}
  end

  defp take_count(keys), do: {nil, keys}

  defp times(nil, nil), do: nil
  defp times(a, b), do: (a || 1) * (b || 1)

  # A binding to keys is not itself remapped. A register and a count typed
  # before the bound key apply to the keys it stands for: `"a2Y` is `"a2y$`.
  defp bound(st, {:keys, string}, prefix, ctx) do
    ctx = Map.put(ctx, :keymaps, [])

    (prefix_keys(prefix) ++ Keys.parse(string))
    |> Enum.reduce({%{st | keys: []}, []}, fn key, {st, acc} ->
      {st, cmds} = feed(st, key, ctx)
      {st, acc ++ cmds}
    end)
  end

  defp bound(st, {name, args}, {_register, count}, _ctx),
    do: {st, [{:command, name, args, count}]}

  defp bound(st, {name, args}, count, _ctx), do: {st, [{:command, name, args, count}]}

  defp prefix_keys(nil), do: []

  defp prefix_keys({register, count}) do
    if(register, do: ["\"", register], else: []) ++
      if(count, do: count |> Integer.to_string() |> String.graphemes(), else: [])
  end

  # ── normal mode ─────────────────────────────────────────────────────────

  defp normal(st, register, count, keys, ctx) do
    case split_operator(keys) do
      {:operator, op, op_keys, rest} -> operator(st, register, count, op, op_keys, rest, ctx)
      :none -> simple(st, register, count, keys, ctx)
    end
  end

  defp split_operator([k | rest]) when is_map_key(@operators, [k]),
    do: {:operator, @operators[[k]], [k], rest}

  defp split_operator(["g", k | rest]) when is_map_key(@operators, ["g", k]) do
    {:operator, @operators[["g", k]], ["g", k], rest}
  end

  # One of Vim's operators that is not built still takes its motion, so
  # that `gqap` is not read as `a` and a typed `p`.
  defp split_operator(keys) do
    case Table.operator(keys) do
      {entry, rest} -> {:operator, {:unbuilt, entry}, entry.keys, rest}
      nil -> :none
    end
  end

  defp operator(st, register, count, op, op_keys, rest, ctx) do
    {count2, rest} = take_count(rest)
    total = times(count, count2)
    last_op_key = List.last(op_keys)

    case rest do
      [] ->
        :wait

      # dd, cc, yy, >>, guu
      ^op_keys ->
        operate(st, register, op, :line, total)

      [^last_op_key] when length(op_keys) == 2 ->
        operate(st, register, op, :line, total)

      [scope] when scope in ["i", "a"] ->
        :wait

      [scope, object] when scope in ["i", "a"] ->
        if TextObject.object?(object) do
          operate(st, register, op, {:object, {scope(scope), object}}, total)
        else
          # one of Vim's objects that is not built (`as`, `it`), or no object
          unbuilt_key(normal_mode(st), :object, rest)
        end

      [slash] when slash in ["/", "?"] ->
        st = prompt(st, slash, {:search, dir(slash)})
        {%{st | cmdline: %{st.cmdline | op: {op, total, register}, return: :normal}}, []}

      _ ->
        case motion(st, rest, ctx) do
          {:ok, motion, st} -> operate(st, register, op, {:motion, motion}, total)
          :invalid -> unbuilt_after_operator(st, op_keys, rest, ctx)
          other -> other
        end
    end
  end

  # What follows an operator is no motion the grammar has. It may be a
  # command of Vim's that begins with the operator's key (`do`, `dp`), a
  # key that changes how the motion is taken (`dv…`), or a motion of Vim's
  # that is not built (`d(`, `d]]`). A command that is built and is no
  # motion (`dx`) calls the operator off, as in Vim.
  defp unbuilt_after_operator(st, op_keys, rest, ctx) do
    with :none <- Table.lookup(:normal, op_keys ++ rest),
         :none <- Table.lookup(:operator, rest) do
      case normal(st, nil, nil, rest, ctx) do
        :invalid -> unbuilt_key(st, :normal, rest)
        # a command that is built, or the start of one (`dq`, `dm`): the
        # operator is off, and the key after is a command of its own
        _built -> :invalid
      end
    else
      {:command, entry} -> {normal_mode(st), [unsupported(entry)]}
      :wait -> :wait
    end
  end

  defp scope("i"), do: :inner
  defp scope("a"), do: :around

  defp dir("/"), do: :forward
  defp dir("?"), do: :backward

  defp operate(st, _register, {:unbuilt, entry}, _target, _count),
    do: {normal_mode(st), [unsupported(entry)]}

  defp operate(st, register, op, target, count) do
    cmds = [{:buf, {:operate, op, target, count}, register}]

    case op do
      :yank -> {normal_mode(st), cmds}
      :change -> {%{st | mode: :insert, rec: cmds, insert_count: 1, fallback: :normal}, cmds}
      _ -> {%{normal_mode(st) | pending_change: cmds}, cmds}
    end
  end

  defp normal_mode(st), do: %{st | mode: :normal}

  defp change(st, cmds), do: {%{st | pending_change: cmds}, cmds}

  # A put is what `.` repeats from the moment it is typed, even when there
  # turns out to be nothing in the register.
  defp put(st, cmds), do: {%{st | last_change: cmds, pending_change: cmds}, cmds}

  defp begin_insert(st, cmds, count) do
    {%{st | mode: :insert, rec: cmds, insert_count: count || 1, fallback: :normal}, cmds}
  end

  defp simple(st, register, count, keys, ctx) do
    case keys do
      ["i"] ->
        begin_insert(st, [{:buf, {:insert_begin, :before}, nil}], count)

      ["a"] ->
        begin_insert(st, [{:buf, {:insert_begin, :after}, nil}], count)

      ["I"] ->
        begin_insert(st, [{:buf, {:insert_begin, :line_start}, nil}], count)

      ["A"] ->
        begin_insert(st, [{:buf, {:insert_begin, :line_end}, nil}], count)

      ["o"] ->
        begin_insert(st, [{:buf, {:insert_begin, :open_below}, nil}], count)

      ["O"] ->
        begin_insert(st, [{:buf, {:insert_begin, :open_above}, nil}], count)

      ["Y"] ->
        operate(st, register, :yank, :line, count)

      [k] when k in ["x", "<Del>"] ->
        operate(st, register, :delete, {:motion, :right}, count)

      ["X"] ->
        operate(st, register, :delete, {:motion, :left}, count)

      ["s"] ->
        operate(st, register, :change, {:motion, :right}, count)

      ["S"] ->
        operate(st, register, :change, :line, count)

      ["D"] ->
        operate(st, register, :delete, {:motion, :line_end}, count)

      ["C"] ->
        operate(st, register, :change, {:motion, :line_end}, count)

      # Vim's own `Y`. Neovim's default binding of `Y` to `y$` (in
      # `Keymap.default/0`) is looked up before this is reached.
      ["Y"] ->
        operate(st, register, :yank, :line, count)

      # `".p` is the last insert made again, after the cursor (`".P`:
      # before it): typed, not put, as Vim does it
      [key] when key in ["p", "P"] and register == "." and st.inserted_cmds != [] ->
        begin = [{:buf, {:insert_begin, if(key == "p", do: :after, else: :before)}, nil}]
        change = {:insert, begin, st.inserted_cmds, count || 1}
        {%{st | pending_change: change}, commands(change)}

      ["p"] ->
        put(st, [{:paste, :after, register, count}])

      ["P"] ->
        put(st, [{:paste, :before, register, count}])

      ["u"] ->
        {st, [{:buf, {:undo, count}, nil}]}

      ["<C-r>"] ->
        {st, [{:buf, {:redo, count}, nil}]}

      ["."] ->
        repeat(st, count, register)

      ["J"] ->
        change(st, [{:buf, {:join, count}, nil}])

      ["r"] ->
        :wait

      ["r", char] ->
        if Keys.printable?(char),
          do: change(st, [{:buf, {:replace_char, char, count}, nil}]),
          else: :invalid

      ["~"] ->
        change(st, [{:buf, {:toggle_case, count}, nil}])

      ["v"] ->
        {%{st | mode: :visual}, [{:buf, {:visual_begin, :char}, nil}]}

      ["V"] ->
        {%{st | mode: :visual_line}, [{:buf, {:visual_begin, :line}, nil}]}

      # The last selection again. Which kind it was is the buffer's to say:
      # its receipt puts this interpreter into the matching mode (`visual/2`).
      ["g", "v"] ->
        {st, [{:buf, :visual_reselect, nil}]}

      [":"] ->
        {prompt(st, ":", :ex, if(count, do: ".,.+#{count - 1}", else: "")), []}

      [slash] when slash in ["/", "?"] ->
        st = prompt(st, slash, {:search, dir(slash)})
        {%{st | cmdline: %{st.cmdline | count: count}}, []}

      ["<Esc>"] ->
        {st, [:escape]}

      ["<C-c>"] ->
        {st, [:escape]}

      # Macros, replace mode and block selection are not in this version.
      # Their keys still take the argument they take in Vim, so `qa` is not
      # read as `a`, and the `q` that would end a recording ends one here.
      ["q"] ->
        if st.recording, do: {%{st | recording: false}, []}, else: :wait

      ["q", arg] when arg in [":", "/", "?"] ->
        {st, [{:unsupported, unbuilt("q", arg)}]}

      ["q", _register] ->
        {%{st | recording: true}, [{:unsupported, "Macros are"}]}

      ["@"] ->
        :wait

      ["@", arg] ->
        {st, [{:unsupported, unbuilt("@", arg)}]}

      ["R"] ->
        {st, [{:unsupported, "Replace mode is"}]}

      ["<C-v>"] ->
        {st, [{:unsupported, "Visual block mode is"}]}

      ["Z"] ->
        :wait

      ["Z", "Z"] ->
        {st, [{:prompt, :ex, "x"}]}

      ["Z", "Q"] ->
        {st, [{:prompt, :ex, "q!"}]}

      _ ->
        shared(st, count, keys, ctx)
    end
  end

  # Commands normal and visual mode have in common: motions and scrolling.
  defp shared(st, count, keys, ctx) do
    case keys do
      [k] when is_map_key(@scrolls, k) ->
        {st, [{:buf, @scrolls[k], nil}]}

      ["<C-e>"] ->
        {st, [{:buf, {:scroll, :lines, count || 1}, nil}]}

      ["<C-y>"] ->
        {st, [{:buf, {:scroll, :lines, -(count || 1)}, nil}]}

      ["z"] ->
        :wait

      ["z", k] when k in ["z", "."] ->
        {st, [{:buf, {:scroll_cursor, :center}, nil}]}

      ["z", k] when k in ["t", "<CR>"] ->
        {st, [{:buf, {:scroll_cursor, :top}, nil}]}

      ["z", k] when k in ["b", "-"] ->
        {st, [{:buf, {:scroll_cursor, :bottom}, nil}]}

      # Marks are not in this version; see the note on macros.
      ["m"] ->
        :wait

      ["m", _mark] ->
        {st, [{:unsupported, "Marks are"}]}

      _ ->
        case motion(st, keys, ctx) do
          {:ok, motion, st} -> {st, [{:buf, {:move, motion, count}, nil}]}
          other -> other
        end
    end
  end

  defp motion(st, keys, ctx) do
    case keys do
      [k] when is_map_key(@motions, k) ->
        {:ok, @motions[k], st}

      ["g"] ->
        :wait

      ["g", "g"] ->
        {:ok, :file_start, st}

      ["g", "j"] ->
        {:ok, :down, st}

      ["g", "k"] ->
        {:ok, :up, st}

      ["g", "_"] ->
        {:ok, :last_nonblank, st}

      [k] when k in ["'", "`"] ->
        :wait

      [k, _mark] when k in ["'", "`"] ->
        {st, [{:unsupported, "Marks are"}]}

      [f] when f in ["f", "F", "t", "T"] ->
        :wait

      [f, char] when f in ["f", "F", "t", "T"] ->
        if Keys.printable?(char) do
          how = String.to_existing_atom(f)
          {:ok, {:find, char, how}, %{st | last_find: {char, how}}}
        else
          :invalid
        end

      # with no `f` or `t` before them, `;` and `,` have nothing to repeat
      [";"] ->
        with {char, how} <- st.last_find do
          {:ok, {:find, char, how, true}, st}
        else
          _ -> {st, []}
        end

      [","] ->
        with {char, how} <- st.last_find do
          {:ok, {:find, char, reverse_find(how), true}, st}
        else
          _ -> {st, []}
        end

      [k] when k in ["n", "N"] ->
        case ctx[:search] do
          %{dir: dir} = search ->
            {:ok, {:search, again(search), if(k == "n", do: dir, else: opposite(dir))}, st}

          # nothing has been searched for: the buffer says so
          _ ->
            {:ok, :no_search, st}
        end

      ["*"] ->
        {:ok, {:search_word, :forward}, st}

      ["#"] ->
        {:ok, {:search_word, :backward}, st}

      _ ->
        :invalid
    end
  end

  defp reverse_find(:f), do: :F
  defp reverse_find(:F), do: :f
  defp reverse_find(:t), do: :T
  defp reverse_find(:T), do: :t

  defp opposite(:forward), do: :backward
  defp opposite(:backward), do: :forward

  defp repeat(%{last_change: nil} = st, _count, _register), do: {st, []}

  # A count given to `.` takes the place of the count the change was made
  # with, and is the count the next `.` repeats.
  # A register given to `.` is the one the change is made with again, when
  # the change named none itself.
  defp repeat(%{last_change: change} = st, count, register) do
    change = change |> recount(count) |> next_register() |> in_register(register)
    {%{st | pending_change: change}, commands(change)}
  end

  defp in_register(change, nil), do: change

  defp in_register({:insert, [{:buf, cmd, nil}], typed, times}, register),
    do: {:insert, [{:buf, cmd, register}], typed, times}

  defp in_register([{:buf, cmd, nil} | rest], register), do: [{:buf, cmd, register} | rest]

  defp in_register([{:paste, where, nil, n} | rest], register),
    do: [{:paste, where, register, n} | rest]

  defp in_register(change, _register), do: change

  # A change that named one of the registers "1 to "8 is repeated with the
  # next one: `"1pu.u.u.` goes back through what was deleted.
  defp next_register({:insert, [{:buf, cmd, reg}], typed, times}),
    do: {:insert, [{:buf, cmd, numbered(reg)}], typed, times}

  defp next_register([{:buf, cmd, reg} | rest]), do: [{:buf, cmd, numbered(reg)} | rest]

  defp next_register([{:paste, where, reg, n} | rest]),
    do: [{:paste, where, numbered(reg), n} | rest]

  defp next_register(change), do: change

  defp numbered(<<digit>>) when digit in ?1..?8, do: <<digit + 1>>
  defp numbered(reg), do: reg

  defp recount(change, nil), do: change

  defp recount({:insert, [{:buf, {:operate, op, target, _}, reg}], typed, times}, n),
    do: {:insert, [{:buf, {:operate, op, target, n}, reg}], typed, times}

  defp recount({:insert, begin, typed, _times}, n), do: {:insert, begin, typed, n}

  defp recount([{:buf, {:operate, op, target, _}, reg} | rest], n),
    do: [{:buf, {:operate, op, target, n}, reg} | rest]

  defp recount([{:paste, where, reg, _} | rest], n), do: [{:paste, where, reg, n} | rest]

  defp recount([{:buf, {name, _}, reg}], n) when name in [:join, :toggle_case],
    do: [{:buf, {name, n}, reg}]

  defp recount([{:buf, {:replace_char, char, _}, reg}], n),
    do: [{:buf, {:replace_char, char, n}, reg}]

  defp recount(change, _n), do: change

  # The commands that make a change again. An insert is how it began, what
  # was typed, that again for each further count, and its end.
  defp commands({:insert, begin, typed, times}) do
    begin ++ typed ++ typed_again(begin, typed, times) ++ [{:buf, :insert_end, nil}]
  end

  defp commands(cmds) when is_list(cmds), do: cmds

  # After `o` or `O` each repeat is on a line of its own, opened as Enter
  # would open it.
  defp typed_again(begin, typed, times) do
    typed =
      case begin do
        [{:buf, {:insert_begin, open}, _}] when open in [:open_below, :open_above] ->
          [{:buf, {:insert_text, "\n"}, nil} | typed]

        _ ->
          typed
      end

    typed |> List.duplicate(max(times - 1, 0)) |> Enum.concat()
  end

  # ── visual mode ─────────────────────────────────────────────────────────

  defp visual(st, register, count, keys, ctx) do
    case keys do
      [k] when k in ["<Esc>", "<C-c>"] ->
        {normal_mode(st), [{:buf, :visual_end, nil}]}

      ["v"] ->
        switch_visual(st, :visual, :char)

      ["V"] ->
        switch_visual(st, :visual_line, :line)

      ["o"] ->
        {st, [{:buf, :visual_swap, nil}]}

      [scope] when scope in ["i", "a"] ->
        :wait

      # the buffer answers with the kind of selection this leaves (`ip`
      # selects lines), and whoever runs the command passes it on: `visual/2`
      [scope, object] when scope in ["i", "a"] ->
        if TextObject.object?(object) do
          {st, [{:buf, {:visual_object, {scope(scope), object}, count}, nil}]}
        else
          unbuilt_key(st, :object, keys)
        end

      [k] when k in ["d", "x", "<Del>"] ->
        operate(st, register, :delete, :selection, nil)

      [k] when k in ["D", "X"] ->
        operate(st, register, :delete, :selection_lines, nil)

      ["y"] ->
        operate(st, register, :yank, :selection, nil)

      ["Y"] ->
        operate(st, register, :yank, :selection_lines, nil)

      [k] when k in ["c", "s"] ->
        operate(st, register, :change, :selection, nil)

      [k] when k in ["C", "S", "R"] ->
        operate(st, register, :change, :selection_lines, nil)

      [">"] ->
        operate(st, register, :indent, :selection, count)

      ["<"] ->
        operate(st, register, :outdent, :selection, count)

      ["~"] ->
        operate(st, register, :swap_case, :selection, nil)

      ["u"] ->
        operate(st, register, :lower, :selection, nil)

      ["U"] ->
        operate(st, register, :upper, :selection, nil)

      ["J"] ->
        {normal_mode(st), [{:buf, {:join, nil}, nil}]}

      # both put the register's text in place of the selection; `p` leaves
      # what was selected in the unnamed register and `P` leaves it alone
      ["p"] ->
        {normal_mode(st), [{:paste, :after, register, count}]}

      ["P"] ->
        {normal_mode(st), [{:paste, :before, register, count}]}

      [":"] ->
        {prompt(normal_mode(st), ":", :ex, "'<,'>"), [{:buf, :visual_end, nil}]}

      [slash] when slash in ["/", "?"] ->
        st = prompt(st, slash, {:search, dir(slash)})
        {%{st | cmdline: %{st.cmdline | count: count}}, []}

      # Not in this version, but they take the argument they take in Vim, so
      # the key after them is not read as a command on the selection.
      [k] when k in ["q", "@"] ->
        :wait

      [k, arg] when k in ["q", "@"] ->
        {st, [{:unsupported, unbuilt(k, arg)}]}

      ["<C-v>"] ->
        {st, [{:unsupported, "Visual block mode is"}]}

      _ ->
        shared(st, count, keys, ctx)
    end
  end

  defp unbuilt("q", arg) when arg in [":", "/", "?"], do: "The command-line window is"
  defp unbuilt("@", ":"), do: "Repeating a command line is"
  defp unbuilt(_key, _arg), do: "Macros are"

  defp switch_visual(%{mode: mode} = st, mode, _type),
    do: {normal_mode(st), [{:buf, :visual_end, nil}]}

  defp switch_visual(st, mode, type), do: {%{st | mode: mode}, [{:buf, {:visual_type, type}, nil}]}

  # ── insert mode ─────────────────────────────────────────────────────────

  defp insert(st, key, ctx) do
    keys = st.keys ++ [key]

    case Keymap.lookup(ctx[:keymaps] || [], :insert, keys) do
      {:exact, binding} ->
        {st, cmds} = bound(%{st | keys: []}, binding, nil, ctx)
        {record(st, cmds), cmds}

      :prefix ->
        {%{st | keys: keys}, []}

      :none ->
        # Keys held back as a possible binding are typed after all.
        Enum.reduce(keys, {%{st | keys: []}, []}, fn k, {st, acc} ->
          {st, cmds} = insert_key(st, k)
          {st, acc ++ cmds}
        end)
    end
  end

  # CTRL-R = asks for an expression and inserts what it comes to
  defp insert_key(%{keys: ["<C-r>"]} = st, "="),
    do: {prompt(%{st | keys: []}, "=", {:expression, :insert}), []}

  # CTRL-R CTRL-R, CTRL-R CTRL-O and CTRL-R CTRL-P: the register is still to come
  defp insert_key(%{keys: ["<C-r>"]} = st, key) when key in ["<C-r>", "<C-o>", "<C-p>"],
    do: {%{st | keys: ["<C-r>", key]}, []}

  defp insert_key(%{keys: ["<C-r>" | how]} = st, key)
       when how in [[], ["<C-r>"], ["<C-o>"], ["<C-p>"]] do
    st = %{st | keys: []}

    cmd =
      case how do
        # as if it were typed
        [] -> {:insert_register, key}
        # as it is (here that is the same: a register holds no keys)
        ["<C-r>"] -> {:insert_register, key}
        # as it is, and with no indent given to it
        ["<C-o>"] -> {:insert_register, key, :literal}
        # as it is, with its indent made that of the line
        ["<C-p>"] -> {:insert_register, key, :fix_indent}
      end

    cond do
      # the last inserted text is typed again, whichever form asks for it
      key == "." ->
        Enum.reduce(st.inserted_cmds, {st, []}, fn cmd, {st, acc} ->
          {st, cmds} = typed(st, cmd)
          {st, acc ++ cmds}
        end)

      Keys.printable?(key) ->
        typed(st, cmd)

      true ->
        unbuilt_insert(st, ["<C-r>"] ++ how ++ [key])
    end
  end

  # keys held back as the start of one of Vim's commands that is not built
  defp insert_key(%{keys: [_ | _] = held} = st, key),
    do: unbuilt_insert(%{st | keys: []}, held ++ [key])

  defp insert_key(st, key) do
    case key do
      k when k in ["<Esc>", "<C-c>"] ->
        finish_insert(st)

      # (Ctrl-J and Ctrl-M are Enter, and Ctrl-I is Tab, as in Vim)
      k when k in ["<CR>", "<NL>"] ->
        typed(st, {:buf, {:insert_text, "\n"}, nil})

      k when k in ["<Tab>", "<C-i>"] ->
        typed(st, {:buf, :insert_tab, nil})

      k when k in ["<BS>", "<C-h>"] ->
        typed(st, {:buf, :insert_backspace, nil})

      "<Del>" ->
        typed(st, {:buf, :insert_delete, nil})

      "<C-w>" ->
        typed(st, {:buf, :insert_delete_word, nil})

      "<C-u>" ->
        typed(st, {:buf, :insert_delete_line, nil})

      "<Left>" ->
        typed(st, {:buf, {:insert_move, :left}, nil})

      "<Right>" ->
        typed(st, {:buf, {:insert_move, :right}, nil})

      "<Up>" ->
        typed(st, {:buf, {:insert_move, :up}, nil})

      "<Down>" ->
        typed(st, {:buf, {:insert_move, :down}, nil})

      "<Home>" ->
        typed(st, {:buf, {:insert_move, :line_start}, nil})

      "<End>" ->
        typed(st, {:buf, {:insert_move, :line_end}, nil})

      "<C-r>" ->
        {%{st | keys: ["<C-r>"]}, []}

      # switch :lmap mappings on or off for what is typed here
      "<C-^>" ->
        {st, [:lang_toggle]}

      k ->
        if Keys.printable?(k),
          do: typed(st, {:buf, {:insert_text, k}, nil}),
          else: unbuilt_insert(st, [k])
    end
  end

  # A key Insert mode has nothing for. One of Vim's is answered as not
  # built, once what it takes after it has been typed (`CTRL-V x`,
  # `CTRL-X CTRL-F`); a key that turns out to begin nothing is dropped, and
  # the key after it is taken as itself.
  defp unbuilt_insert(st, keys) do
    case Table.lookup(:insert, keys) do
      {:command, entry} -> {st, [unsupported(entry)]}
      :wait -> {%{st | keys: keys}, []}
      :none when length(keys) > 1 -> insert_key(st, List.last(keys))
      :none -> {st, []}
    end
  end

  defp typed(st, cmd), do: {record(st, [cmd]), [cmd]}

  defp record(%{rec: nil} = st, _cmds), do: st

  defp record(%{rec: rec} = st, cmds) do
    %{st | rec: rec ++ Enum.reject(cmds, &match?({:command, _, _, _}, &1))}
  end

  # Esc: `3ifoo<Esc>` types `foo` twice more, then the session ends.
  defp finish_insert(st) do
    [begin | typed] = st.rec || [nil]
    begin = if begin, do: [begin], else: []
    cmds = typed_again(begin, typed, st.insert_count) ++ [{:buf, :insert_end, nil}]
    change = {:insert, begin, typed, st.insert_count}

    # (an insert that typed nothing leaves `".` empty, as in Vim)
    {inserted, inserted_cmds} =
      case text_typed(typed) do
        "" -> {nil, []}
        text -> {text, typed}
      end

    st = %{
      st
      | mode: :normal,
        rec: nil,
        insert_count: 1,
        pending_change: change,
        inserted: inserted,
        inserted_cmds: inserted_cmds
    }

    {st, cmds}
  end

  # The text an insert typed: its characters, tabs and line breaks, with
  # what Backspace took back taken back. (Vim keeps the Backspace itself in
  # `".`, as a key.)
  defp text_typed(typed) do
    Enum.reduce(typed, "", fn
      {:buf, {:insert_text, text}, _}, acc -> acc <> text
      {:buf, :insert_tab, _}, acc -> acc <> "\t"
      {:buf, :insert_backspace, _}, acc -> String.slice(acc, 0..-2//1)
      _other, acc -> acc
    end)
  end

  @doc """
  The register an insert named with CTRL-R was typed out as these commands:
  they take its place in what the insert is repeated as, so that `.` types
  the same text again whatever the register holds by then, as in Vim.
  """
  @spec typed_out(t, term, [term]) :: t
  def typed_out(%__MODULE__{rec: rec} = st, register_cmd, cmds) when is_list(rec) do
    case Enum.find_index(Enum.reverse(rec), &(&1 == register_cmd)) do
      nil ->
        st

      back ->
        at = length(rec) - 1 - back
        {before, [_ | rest]} = Enum.split(rec, at)
        %{st | rec: before ++ Enum.map(cmds, &{:buf, &1, nil}) ++ rest}
    end
  end

  def typed_out(%__MODULE__{} = st, _register_cmd, _cmds), do: st

  @doc "The text the last insert typed, or nil when it typed none: what the register `\".` holds."
  @spec last_inserted(t) :: String.t() | nil
  def last_inserted(%__MODULE__{inserted: inserted}), do: inserted

  # ── the command line ────────────────────────────────────────────────────

  defp cmdline(%{cmdline: line} = st, key, ctx) do
    case {st.keys, key} do
      # CTRL-R CTRL-W, CTRL-A, CTRL-F and CTRL-L: what is under the cursor
      # in the buffer
      {["<C-r>"], k} when k in ["<C-w>", "<C-a>", "<C-f>", "<C-l>"] ->
        kind = %{"<C-w>" => :word, "<C-a>" => :WORD, "<C-f>" => :file, "<C-l>" => :line}[k]
        {%{st | keys: []}, [{:cmdline_object, kind}]}

      # CTRL-R CTRL-R, CTRL-O and CTRL-P: the register is still to come (on
      # a command line all of them put it in as it is)
      {["<C-r>"], k} when k in ["<C-r>", "<C-o>", "<C-p>"] ->
        {%{st | keys: ["<C-r>", k]}, []}

      {["<C-r>" | how], k} when how in [[], ["<C-r>"], ["<C-o>"], ["<C-p>"]] ->
        st = %{st | keys: []}

        if Keys.printable?(k),
          do: {st, [{:cmdline_register, k}]},
          else: unbuilt_cmdline(st, ["<C-r>"] ++ how ++ [k], ctx)

      # keys held back as the start of one of Vim's commands that is not built
      {[_ | _] = held, k} ->
        unbuilt_cmdline(%{st | keys: []}, held ++ [k], ctx)

      {_, k} when k in ["<Esc>", "<C-c>"] ->
        cancel_cmdline(st)

      # (Ctrl-J and Ctrl-M are Enter, and Ctrl-I is Tab, as in Vim)
      {_, k} when k in ["<CR>", "<NL>"] ->
        accept_cmdline(st, ctx)

      {_, k} when k in ["<BS>", "<C-h>"] ->
        cond do
          line.text == "" -> cancel_cmdline(st)
          line.pos == 0 -> {st, []}
          true -> edit_cmdline(st, splice(line, line.pos - 1, 1, ""), line.pos - 1)
        end

      {_, "<Del>"} ->
        edit_cmdline(st, splice(line, line.pos, 1, ""), line.pos)

      {_, "<Left>"} ->
        {put_pos(st, line.pos - 1), []}

      {_, "<Right>"} ->
        {put_pos(st, line.pos + 1), []}

      {_, k} when k in ["<Home>", "<C-b>"] ->
        {put_pos(st, 0), []}

      {_, k} when k in ["<End>", "<C-e>"] ->
        {put_pos(st, String.length(line.text)), []}

      {_, "<C-u>"} ->
        edit_cmdline(st, String.slice(line.text, line.pos..-1//1), 0)

      {_, "<C-w>"} ->
        before = String.slice(line.text, 0, line.pos)
        kept = String.replace(before, ~r/\S+\s*$/u, "")
        edit_cmdline(st, kept <> String.slice(line.text, line.pos..-1//1), String.length(kept))

      {_, k} when k in ["<Up>", "<C-p>"] ->
        {history(st, 1), []}

      {_, k} when k in ["<Down>", "<C-n>"] ->
        {history(st, -1), []}

      {_, k} when k in ["<Tab>", "<C-i>"] ->
        {st, [:complete]}

      {_, "<C-r>"} ->
        {%{st | keys: ["<C-r>"]}, []}

      {_, "<C-^>"} ->
        {st, [:lang_toggle]}

      # the desktop's paste keys put the clipboard on the line, as `<C-r>+` does
      {_, k} when k in ["<C-S-v>", "<S-Insert>"] ->
        {st, [{:cmdline_register, "+"}]}

      {_, k} ->
        if Keys.printable?(k) do
          edit_cmdline(st, splice(line, line.pos, 0, k), line.pos + 1)
        else
          unbuilt_cmdline(st, [k], ctx)
        end
    end
  end

  # As `unbuilt_insert/2`, for the command line.
  defp unbuilt_cmdline(st, keys, ctx) do
    case Table.lookup(:cmdline, keys) do
      {:command, entry} -> {st, [unsupported(entry)]}
      :wait -> {%{st | keys: keys}, []}
      :none when length(keys) > 1 -> cmdline(st, List.last(keys), ctx)
      :none -> {st, []}
    end
  end

  defp splice(line, at, del, ins) do
    String.slice(line.text, 0, at) <> ins <> String.slice(line.text, (at + del)..-1//1)
  end

  defp put_pos(%{cmdline: line} = st, pos) do
    %{st | cmdline: %{line | pos: pos |> max(0) |> min(String.length(line.text))}}
  end

  defp edit_cmdline(%{cmdline: line} = st, text, pos) do
    st = %{st | cmdline: %{line | text: text, pos: pos, hist: nil}}
    {st, incsearch(line.tag, text)}
  end

  defp incsearch({:search, _}, text), do: [{:incsearch, text}]
  defp incsearch(_tag, _text), do: []

  defp cancel_cmdline(%{cmdline: line} = st) do
    st = %{st | mode: line.return, cmdline: nil, keys: []}
    {st, if(match?({:search, _}, line.tag), do: [{:incsearch, nil}], else: [])}
  end

  defp accept_cmdline(%{cmdline: line} = st, ctx) do
    st = %{
      st
      | mode: line.return,
        cmdline: nil,
        keys: line.resume,
        history: remember(st.history, line)
    }

    case line.tag do
      {:search, dir} ->
        # with nothing typed, the last search again
        what =
          cond do
            line.text == "" -> ctx[:search] && again(ctx[:search])
            # after `?` a question mark is typed `\?`, and is one in the pattern
            dir == :backward -> unescape(line.text, "?")
            true -> line.text
          end

        search(st, what, dir, line.op, line.count)

      # the expression of `"=`: the command it was asked for goes on
      :expression ->
        {st, [{:expression, line.text}]}

      # of CTRL-R = in Insert mode: what it comes to is inserted
      {:expression, :insert} ->
        {record(st, [{:insert_register, "="}]), [{:expression, line.text}, {:insert_register, "="}]}

      tag ->
        {st, [{:prompt, tag, line.text}]}
    end
  end

  defp search(st, nil, _dir, _op, _count), do: {st, [{:incsearch, nil}]}

  defp search(st, what, dir, nil, count) do
    {st, [{:search, what, dir}, {:buf, {:move, {:typed_search, what, dir}, count}, nil}]}
  end

  defp search(st, what, dir, {op, count, register}, _count) do
    {st, cmds} = operate(st, register, op, {:motion, {:typed_search, what, dir}}, count)
    {st, [{:search, what, dir} | cmds]}
  end

  # `\?` as `?`, where the backslash is not itself after a backslash.
  defp unescape("\\" <> <<c::utf8, rest::binary>>, char) do
    if <<c::utf8>> == char,
      do: char <> unescape(rest, char),
      else: "\\" <> <<c::utf8>> <> unescape(rest, char)
  end

  defp unescape(<<c::utf8, rest::binary>>, char), do: <<c::utf8>> <> unescape(rest, char)
  defp unescape("", _char), do: ""

  # The last search, to be made again: its pattern, and with it that it was
  # `*` or `#` that made it, which never go by 'smartcase' (Vim's no_scs).
  defp again(%{source: source, no_scs: true}), do: %{source: source, no_scs: true}
  defp again(%{source: source}), do: source

  defp remember(history, %{text: ""}), do: history

  defp remember(history, %{label: label, text: text}) do
    Map.update(history, label, [text], &Enum.take([text | List.delete(&1, text)], 100))
  end

  defp history(%{cmdline: line, history: history} = st, step) do
    entries = Map.get(history, line.label, [])
    index = (line.hist || -1) + step

    cond do
      index < 0 ->
        %{st | cmdline: %{line | hist: nil, text: "", pos: 0}}

      index >= length(entries) ->
        st

      true ->
        text = Enum.at(entries, index)
        %{st | cmdline: %{line | hist: index, text: text, pos: String.length(text)}}
    end
  end
end
