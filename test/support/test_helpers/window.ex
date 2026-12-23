defmodule VimScenic.TestHelpers.Window do
  @moduledoc """
  Drive the editor through its window.

  `keys/1` takes the same Vim notation as keymaps do (`"ciwfoo<Esc>"`,
  `"<C-w>v"`) and delivers what a keyboard would: for a printable key the
  press, its codepoint and the release; for a chord the press and release
  with the modifiers held. The events enter through the Scenic driver, so
  they take the same road as real input.

  What comes back is read from Scenic, not from the editor: `rows/1` is the
  text of each row a pane drew, taken from Scenic's semantic table.

  Nothing here sleeps for a fixed time to let things settle. `await/2` polls
  a condition until it holds or the time runs out.
  """

  alias VimScenic.API

  @viewport :main_viewport

  # 39 rows of text and a command line under the menu bar
  @size {1400, 888}

  @doc "The size, in pixels, of the window scenarios run in."
  def default_size, do: @size

  @named %{
    "<Esc>" => :key_esc,
    "<CR>" => :key_enter,
    "<Tab>" => :key_tab,
    "<BS>" => :key_backspace,
    "<Del>" => :key_delete,
    "<Up>" => :key_up,
    "<Down>" => :key_down,
    "<Left>" => :key_left,
    "<Right>" => :key_right,
    "<Home>" => :key_home,
    "<End>" => :key_end,
    "<PageUp>" => :key_pageup,
    "<PageDown>" => :key_pagedown,
    "<Insert>" => :key_insert
  }

  @plain %{
    " " => :key_space,
    "'" => :key_apostrophe,
    "," => :key_comma,
    "-" => :key_minus,
    "." => :key_dot,
    "/" => :key_slash,
    ";" => :key_semicolon,
    "=" => :key_equal,
    "[" => :key_leftbrace,
    "\\" => :key_backslash,
    "]" => :key_rightbrace,
    "`" => :key_grave
  }

  @shifted %{
    "\"" => :key_apostrophe,
    "<" => :key_comma,
    "_" => :key_minus,
    ">" => :key_dot,
    "?" => :key_slash,
    ":" => :key_semicolon,
    "+" => :key_equal,
    "{" => :key_leftbrace,
    "|" => :key_backslash,
    "}" => :key_rightbrace,
    "~" => :key_grave,
    ")" => :key_0,
    "!" => :key_1,
    "@" => :key_2,
    "#" => :key_3,
    "$" => :key_4,
    "%" => :key_5,
    "^" => :key_6,
    "&" => :key_7,
    "*" => :key_8,
    "(" => :key_9
  }

  # ── starting ────────────────────────────────────────────────────────────

  @doc """
  A fresh editor in `root`, in a window. The window is opened once and
  reused; every call resets the session, so no scenario sees another's
  buffers, panes or registers.
  """
  def start(root, opts \\ []) do
    Application.put_env(:vim_scenic, :on_quit, :ignore)
    :ok = API.reset(Keyword.merge([root: root], opts))
    :ok = API.open_window(size: opts[:window] || @size)

    # A scenario that failed half-way through a resize must not hand its
    # window size to the next one.
    case :persistent_term.get({__MODULE__, :size}, nil) do
      nil -> :ok
      @size -> :ok
      _ -> resize(@size)
    end

    # The window follows the session a moment later, and until it does it
    # still shows the last scenario. A fresh session is one pane holding an
    # empty unnamed buffer with the keyboard: wait to see exactly that.
    await(
      fn ->
        pane_ids() == [1] and rows(1) == [""] and cmdline() == nil and picker() == nil and
          messages() == [] and menu() == nil and menu_bar() != nil and
          match?(%{label: "[No Name]", modified: false, lines: 1, focused: true}, pane(1)) and
          match?(%{row: 0, col: 0, shape: :block}, cursor(1))
      end,
      10_000,
      fn ->
        "the window shows panes #{inspect(pane_ids())}: #{inspect(pane(1))} rows #{inspect(rows(1))} " <>
          "caret #{inspect(cursor(1))} command line #{inspect(cmdline())} bar #{inspect(picker())} " <>
          "messages #{inspect(messages())} menu bar #{inspect(menu_bar())} menu #{inspect(menu())}"
      end
    )

    :ok
  end

  @doc """
  A fresh editor in a throwaway project holding `files` (`%{path =>
  contents}`). `open:` names a file to show in the first pane. Returns the
  project directory.
  """
  def start_with(files, opts \\ []) do
    dir = VimScenic.TestHelpers.Project.create(files)
    start(dir, Keyword.delete(opts, :open))

    if file = opts[:open] do
      keys(":e #{file}<CR>")
      await_status(1, file)
    end

    dir
  end

  @doc """
  A fresh editor showing `marked`, a text with `|` in front of the character
  the cursor is on. The text is a file in a throwaway project.
  """
  def start_marked(marked, opts \\ []) do
    {text, {line, col}} = unmark(marked)
    dir = start_with(%{"text.txt" => text}, Keyword.put(opts, :open, "text.txt"))
    :ok = VimScenic.Semantic.perform({:editor, 1}, {:set_cursor, {line + 1, col + 1}})
    settle()
    dir
  end

  @doc "A pane's whole text and cursor as a marked text, read through the semantic layer."
  def marked(pane \\ 1) do
    id = node_id(pane)
    %{lines: count} = VimScenic.Semantic.node(id)
    {:ok, lines} = VimScenic.Semantic.get_text(id, range: {1, count})
    {:ok, {line, col}} = VimScenic.Semantic.get_cursor(id)

    lines
    |> List.update_at(line - 1, fn text ->
      {before, rest} = String.split_at(text, col - 1)
      before <> "|" <> rest
    end)
    |> Enum.join("\n")
  end

  @doc "Wait until a pane's text and cursor are `expected`, a marked text."
  def await_marked(pane \\ 1, expected, timeout \\ 3_000) do
    await(fn -> marked(pane) == expected end, timeout, fn ->
      "expected\n#{expected}\nbut the pane holds\n#{marked(pane)}"
    end)
  end

  defp node_id(pane) do
    Enum.find_value(VimScenic.Semantic.nodes(), fn
      %{id: {_, ^pane} = id} -> id
      _ -> nil
    end)
  end

  defp unmark(marked) do
    lines = String.split(marked, "\n")
    line = Enum.find_index(lines, &String.contains?(&1, "|")) || 0
    [before | _] = String.split(Enum.at(lines, line), "|", parts: 2)
    {String.replace(marked, "|", "", global: false), {line, String.length(before)}}
  end

  # ── input ───────────────────────────────────────────────────────────────

  @doc "Type keys, given in Vim notation, as a keyboard would."
  def keys(string) do
    for key <- split(string), event <- events(key), do: send_input(event)
    settle()
  end

  @doc """
  Type keys and return how many microseconds passed until `condition` held.
  Nothing sleeps in between: the keys go in, and the condition is asked
  again and again until it is true. For performance budgets.
  """
  def timed(string, condition, timeout_ms \\ 5_000) do
    events = for key <- split(string), event <- events(key), do: event
    started = System.monotonic_time(:microsecond)
    Enum.each(events, &send_input/1)
    spin(condition, started, timeout_ms * 1_000, string)
  end

  defp spin(condition, started, timeout, what) do
    elapsed = System.monotonic_time(:microsecond) - started

    cond do
      condition.() ->
        elapsed

      elapsed > timeout ->
        raise "#{inspect(what)} had no visible effect within #{div(timeout, 1000)} ms"

      true ->
        spin(condition, started, timeout, what)
    end
  end

  @doc "Click the left button at a pixel."
  def click({x, y}) do
    send_input({:cursor_button, {:btn_left, 1, [], {x * 1.0, y * 1.0}}})
    send_input({:cursor_button, {:btn_left, 0, [], {x * 1.0, y * 1.0}}})
    settle()
  end

  @doc "Click in the middle of a pane's text area, `row` rows down."
  def click_pane(pane, row \\ 0) do
    %{left: left, top: top, width: width} = bounds(pane)
    click({left + width / 2, top + row * row_height() + row_height() / 2})
  end

  @doc "Click the middle of one character cell of a pane's text: `row` and `col` count from 0."
  def click_cell(pane, row, col) do
    {x, y, w, h} = cell_rect(pane, row, col)
    click({x + w / 2, y + h / 2})
  end

  @doc "Turn the mouse wheel over a pane: `:down` shows later lines. One notch is three lines."
  def wheel(pane, direction, notches \\ 1) do
    %{left: left, top: top, width: width, height: height} = bounds(pane)
    dy = if direction == :down, do: -1.0, else: 1.0

    for _ <- 1..notches do
      send_input({:cursor_scroll, {{0.0, dy}, {left + width / 2, top + height / 2}}})
    end

    settle()
  end

  # ── the menu bar ────────────────────────────────────────────────────────

  @doc "Move the pointer to a pixel, without clicking."
  def hover({x, y}) do
    send_input({:cursor_pos, {x * 1.0, y * 1.0}})
    settle()
  end

  @doc "Click the middle of a title on the menu bar."
  def click_menu(title), do: click(center(menu_title_rect(title)))

  @doc "Click the middle of an item of the open menu."
  def click_menu_item(label), do: click(center(menu_item_rect(label)))

  @doc "Move the pointer to the middle of a title on the menu bar."
  def hover_menu(title), do: hover(center(menu_title_rect(title)))

  @doc "Move the pointer to the middle of an item of the open menu."
  def hover_menu_item(label), do: hover(center(menu_item_rect(label)))

  @doc "Open a menu and click one of its items."
  def choose(title, label) do
    click_menu(title)

    await(fn -> match?(%{label: ^title}, menu()) end, 3_000, fn ->
      "the open menu is #{inspect(menu())}"
    end)

    click_menu_item(label)
  end

  @doc "Where a title is on the bar, in pixels: `{x, y, width, height}`."
  def menu_title_rect(title) do
    %{items: items} = VimScenic.Semantic.node(:menu_bar) || raise "there is no menu bar"
    rect(Enum.find(items, &(&1.label == title)) || raise("no menu titled #{inspect(title)}"))
  end

  @doc "Where an item of the open menu is, in pixels: `{x, y, width, height}`."
  def menu_item_rect(label) do
    %{items: items} = VimScenic.Semantic.node(:menu) || raise "no menu is open"
    rect(Enum.find(items, &(&1.label == label)) || raise("the open menu has no #{inspect(label)}"))
  end

  defp rect(%{bounds: %{left: x, top: y, width: w, height: h}}), do: {x, y, w, h}
  defp center({x, y, w, h}), do: {x + w / 2, y + h / 2}

  @doc "How far down the window the panes start, in pixels: the height of the menu bar, or 0 while it is hidden."
  def top do
    case VimScenic.Semantic.node(:menu_bar) do
      %{items: [%{bounds: %{height: height}} | _]} -> height
      _ -> 0
    end
  end

  @doc "The menu bar as drawn: `%{items: titles, open: title | nil}`, or nil when it is hidden."
  def menu_bar, do: semantic(:vsc_menubar)

  @doc "The titles on the menu bar as drawn, left to right, each `%{label:, open:, hover:}`."
  def menu_titles do
    elements()
    |> Enum.flat_map(fn
      %{id: {:vsc_menu_title, index}, semantic: semantic} -> [{index, semantic}]
      _ -> []
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @doc "The open menu as drawn: `%{label:, items:, selected:}`, or nil when none is open."
  def menu, do: semantic(:vsc_menu)

  @doc "The items of the open menu as drawn, top to bottom, each `%{label:, hint:, enabled:, checked:, selected:}`."
  def menu_items do
    elements()
    |> Enum.flat_map(fn
      %{id: {:vsc_menu_item, index}, semantic: semantic} -> [{index, semantic}]
      _ -> []
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @doc "One item of the open menu as drawn, by its label."
  def menu_item(label), do: Enum.find(menu_items(), &(&1.label == label))

  @doc "Wait until the menu with this title is the one open (`nil`: until none is)."
  def await_menu(title, timeout \\ 3_000) do
    await(
      fn -> if title, do: match?(%{label: ^title}, menu()), else: menu() == nil end,
      timeout,
      fn -> "the open menu is #{inspect(menu())}" end
    )
  end

  @doc "Send one event exactly as given, for input a keyboard layout would not produce through `keys/1`."
  def raw(event) do
    send_input(event)
    settle()
  end

  @doc "Resize the window, as the window manager does, and wait until the editor has that many cells."
  def resize({width, height} = size) do
    {:ok, viewport} = Scenic.ViewPort.info(@viewport)
    before = window_cells()
    :persistent_term.put({__MODULE__, :size}, size)

    # The driver reports the real size once at startup, which can land after
    # a size sent here, so keep asking until it holds.
    await(
      fn ->
        Scenic.ViewPort.Input.send(viewport, {:viewport, {:reshape, {width * 1.0, height * 1.0}}})
        Process.sleep(40)
        now = window_cells()
        now != before or size == window_pixels()
      end,
      5_000
    )

    settle()
  end

  @doc "The window's size in character cells, `{columns, rows}`, summed from what is drawn."
  def window_cells do
    nodes = VimScenic.Semantic.nodes()
    panes = for %{id: {kind, _}, bounds: %{cells: c}} <- nodes, kind in [:editor, :list], do: c
    right = panes |> Enum.map(&(&1.left + &1.width)) |> Enum.max(fn -> 0 end)
    bottom = panes |> Enum.map(&(&1.top + &1.height)) |> Enum.max(fn -> 0 end)
    # the command line takes one more row under the panes
    {right, bottom + 1}
  end

  @doc """
  The window's size in pixels, `{width, height}`. Scenic goes on reporting
  the size the window was opened with, so after `resize/1` this is the size
  that was asked for.
  """
  def window_pixels do
    case :persistent_term.get({__MODULE__, :size}, nil) do
      nil ->
        {:ok, %{size: {w, h}}} = Scenic.ViewPort.info(@viewport)
        {round(w), round(h)}

      size ->
        size
    end
  end

  defp send_input(event) do
    {:ok, :sent} = ScenicMcp.Tools.send_input(event)
  end

  # Input is handled in order by one process, so once a question asked after
  # the keys has been answered, the keys have been handled.
  defp settle do
    # the driver hands events to the viewport, the viewport to the root
    # scene, the root scene to the workspace: ask each in turn
    {:ok, driver} = ScenicMcp.Tools.driver_pid()
    :sys.get_state(driver)
    :sys.get_state(Process.whereis(@viewport))
    Process.sleep(20)
    API.mode()
    await_focus_drawn(System.monotonic_time(:millisecond) + 500)
  end

  # The workspace has handled the input by now; each pane draws what it
  # published in its own time. Wait, though not for long, until the pane
  # drawn as focused is the one the workspace gives the keys to (none while
  # the command line or the command bar has them), so that a spex which
  # reads the focus straight after typing reads this state and not the one
  # before it. When the two never agree this gives up and says nothing: the
  # spex's own assertion is what fails.
  defp await_focus_drawn(deadline) do
    wanted =
      case state(workspace_pid()) do
        %{picker: picker, vim: %{mode: mode}} when picker != nil or mode == :cmdline -> []
        %{} -> for %{id: id, focused: true} <- API.panes(), do: id
        nil -> :unknown
      end

    drawn = Enum.filter(pane_ids(), fn id -> (pane(id) || %{})[:focused] end)

    cond do
      wanted == :unknown or drawn == wanted -> :ok
      System.monotonic_time(:millisecond) > deadline -> :ok
      true -> Process.sleep(5) && await_focus_drawn(deadline)
    end
  end

  defp split(string), do: do_split(string, [])

  defp do_split("", acc), do: Enum.reverse(acc)

  defp do_split("<" <> rest = string, acc) do
    case Regex.run(~r/^<((?:[CMSD]-)*)([A-Za-z0-9]+|.)>/u, string) do
      [whole, _mods, _base] -> do_split(String.replace_prefix(string, whole, ""), [whole | acc])
      nil -> do_split(rest, ["<" | acc])
    end
  end

  defp do_split(string, acc) do
    {g, rest} = String.next_grapheme(string)
    do_split(rest, [g | acc])
  end

  # The events one key produces.
  defp events("<lt>"), do: events_for_char("<")
  defp events("<Space>"), do: events_for_char(" ")
  defp events(key) when is_map_key(@named, key), do: press(@named[key], [])

  defp events("<" <> _ = key) when byte_size(key) > 1 do
    case Regex.run(~r/^<((?:[CMSD]-)+)(.+)>$/u, key) do
      [_, mods, base] ->
        mods = for <<m <- String.replace(mods, "-", "")>>, do: mod(m)
        {code, extra} = key_code(base)
        mods = Enum.uniq(mods ++ extra)

        Enum.map(mods, &{:key, {mod_key(&1), 1, []}}) ++
          press(code, mods) ++ Enum.map(mods, &{:key, {mod_key(&1), 0, []}})

      nil ->
        events_for_char(key)
    end
  end

  defp events(char), do: events_for_char(char)

  defp events_for_char(char) do
    case key_code(char) do
      {nil, _} ->
        [{:codepoint, {char, []}}]

      {code, mods} ->
        [{:key, {code, 1, mods}}, {:codepoint, {char, mods}}, {:key, {code, 0, mods}}]
    end
  end

  defp press(code, mods), do: [{:key, {code, 1, mods}}, {:key, {code, 0, mods}}]

  defp mod(?C), do: :ctrl
  defp mod(?M), do: :alt
  defp mod(?S), do: :shift
  defp mod(?D), do: :meta

  defp mod_key(:ctrl), do: :key_leftctrl
  defp mod_key(:alt), do: :key_leftalt
  defp mod_key(:shift), do: :key_leftshift
  defp mod_key(:meta), do: :key_leftmeta

  # The physical key for a character on a US layout, and whether it needs Shift.
  defp key_code(<<c>>) when c in ?a..?z, do: {String.to_atom("key_" <> <<c>>), []}

  defp key_code(<<c>>) when c in ?A..?Z,
    do: {String.to_atom("key_" <> String.downcase(<<c>>)), [:shift]}

  defp key_code(<<c>>) when c in ?0..?9, do: {String.to_atom("key_" <> <<c>>), []}
  defp key_code(char) when is_map_key(@plain, char), do: {@plain[char], []}
  defp key_code(char) when is_map_key(@shifted, char), do: {@shifted[char], [:shift]}

  defp key_code(name) when is_map_key(@named, "<" <> name <> ">"),
    do: {@named["<" <> name <> ">"], []}

  defp key_code("Space"), do: {:key_space, []}
  defp key_code(_), do: {nil, []}

  # ── reading the screen ──────────────────────────────────────────────────

  @doc "The ids of the panes on screen."
  def pane_ids do
    Enum.sort(for %{id: {:vsc_pane, id}} <- elements(), do: id)
  end

  @doc "The text of every row a pane has drawn, top to bottom."
  def rows(pane) do
    elements()
    |> Enum.flat_map(fn
      %{id: {:vsc_row, ^pane, index}, semantic: %{label: text}} -> [{index, text}]
      _ -> []
    end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  @doc "The rows of a pane as one string."
  def text(pane), do: pane |> rows() |> Enum.join("\n")

  @doc "What a pane's root says about it: name, focus, cursor, line count."
  def pane(pane), do: semantic({:vsc_pane, pane})

  @doc "The pane that shows itself as focused, or nil while the command line or command bar has the keys."
  def focused_pane do
    Enum.find(pane_ids(), fn id -> (pane(id) || %{})[:focused] end)
  end

  @doc """
  What each drawn row says about itself, top to bottom: `%{label:, line:,
  selection:, matches:, kind:}`. `line` is the document's line number, or
  nil for a filler row; `selection` and `matches` are columns of the row.
  """
  def row_info(pane) do
    elements()
    |> Enum.flat_map(fn
      %{id: {:vsc_row, ^pane, index}, semantic: semantic} -> [{index, semantic}]
      _ -> []
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  @doc "The document line numbers of the rows drawn, top to bottom (nil for a filler row)."
  def lines_shown(pane), do: pane |> row_info() |> Enum.map(& &1[:line])

  @doc "The selected cells as drawn: `[{row, {first_col, last_col}}]`."
  def selection(pane) do
    for {info, row} <- Enum.with_index(row_info(pane)), info[:selection], do: {row, info.selection}
  end

  @doc """
  Where the caret is drawn in a pane, measured from the primitives: `%{row:,
  col:, shape:}` with the row and column counted in cells of the text area,
  and the shape `:block`, `:bar` or `:outline`. Nil when no caret is drawn.
  """
  def cursor(pane) do
    with %{transforms: %{translate: {cx, cy}}, semantic: %{shape: shape}} <-
           element({:vsc_cursor, pane}),
         %{transforms: %{translate: {gx, _}}} <- element({:vsc_row, pane, 0}) do
      {cw, ch} = cell_size()
      %{row: round(cy / ch), col: round((cx - gx) / cw), shape: shape}
    else
      _ -> nil
    end
  end

  @doc "The mode a pane's status line shows (`\"NORMAL\"`, `\"INSERT\"`, ...), or nil when it shows none."
  def mode(pane) do
    case Regex.run(
           ~r/^\s*(NORMAL|INSERT|VISUAL LINE|VISUAL|V-LINE|V-BLOCK|SELECT|S-LINE|S-BLOCK|COMMAND|PENDING|REPLACE)\b/,
           status(pane)
         ) do
      [_, mode] -> mode
      nil -> nil
    end
  end

  @doc "Every line of the message in the echo area."
  def messages do
    elements()
    |> Enum.flat_map(fn
      %{id: {:vsc_message, n}, semantic: %{label: text}} -> [{n, text}]
      _ -> []
    end)
    |> Enum.sort()
    |> Enum.map(&elem(&1, 1))
  end

  @doc "Whether the echo area is showing an error."
  def error? do
    Enum.any?(elements(), &match?(%{id: {:vsc_message, _}, semantic: %{role: :alert}}, &1))
  end

  @doc "The pixels of one character cell of a pane's text, as `{x, y, width, height}` in the window."
  def cell_rect(pane, row, col) do
    %{left: left, top: top} = bounds(pane)
    {cw, ch} = cell_size()

    gutter =
      case element({:vsc_row, pane, 0}) do
        %{transforms: %{translate: {gx, _}}} -> gx
        _ -> 0
      end

    {left + gutter + col * cw, top + row * ch, cw, ch}
  end

  # ── the processes behind the window ─────────────────────────────────────
  # For recovery spex, which kill them. They are found by asking the runtime
  # what is running, as an operator would, not through the editor.

  @doc "The process drawing a pane, or, for `:menu`, the menu bar."
  def component_pid(:menu) do
    Enum.find(Process.list(), fn pid ->
      with {:dictionary, dict} <- Process.info(pid, :dictionary),
           {Scenic.Scene, :init, 1} <- dict[:"$initial_call"],
           %{module: VimScenic.GUI.MenuView} <- state(pid) do
        true
      else
        _ -> false
      end
    end)
  end

  def component_pid(pane) do
    Enum.find(Process.list(), fn pid ->
      with {:dictionary, dict} <- Process.info(pid, :dictionary),
           {Scenic.Scene, :init, 1} <- dict[:"$initial_call"],
           %{module: VimScenic.GUI.PaneView, assigns: %{pane: ^pane}} <- state(pid) do
        true
      else
        _ -> false
      end
    end)
  end

  @doc "The process holding the document a pane shows."
  def document_pid(pane) do
    %{label: name} = pane(pane)

    VimScenic.Documents
    |> DynamicSupervisor.which_children()
    |> Enum.map(&elem(&1, 1))
    |> Enum.find(fn pid ->
      case state(pid) do
        %{outputs: outputs} = doc -> is_map_key(outputs, pane) and (doc.name == name or true)
        _ -> false
      end
    end)
  end

  @doc "The process that owns the session."
  def workspace_pid, do: Process.whereis(VimScenic.Runtime.Workspace)

  defp state(pid) do
    :sys.get_state(pid, 5_000)
  catch
    _, _ -> nil
  end

  @doc "The size of one character cell in pixels."
  def cell_size do
    %{bounds: %{pixels: %{width: w, height: h}, cells: %{width: cols, height: rows}}} =
      hd(VimScenic.Semantic.nodes())

    {w / cols, h / rows}
  end

  defp element(id), do: Enum.find(elements(), &match?(%{id: ^id}, &1))

  @doc "A pane's status line: mode (when focused), name, flags and position."
  def status(pane), do: label({:vsc_status, pane}) || ""

  @doc "The command line as shown, or nil."
  def cmdline, do: label(:vsc_cmdline)

  @doc "The part of the command line that is drawn: a line wider than the window scrolls."
  def cmdline_shown, do: (element(:vsc_cmdline) || %{})[:content]

  @doc "The first line of the message in the echo area, or nil."
  def message, do: label({:vsc_message, 0})

  @doc "The command bar: `%{label:, value:, items:, selected:}`, or nil when it is closed."
  def picker, do: semantic(:vsc_picker)

  @doc "Every string on screen, in no particular order."
  def all_text, do: ScenicMcp.Query.rendered_text_list()

  @doc "Where a pane is, in pixels."
  def bounds(pane) do
    %{bounds: %{pixels: pixels}} =
      Enum.find(VimScenic.Semantic.nodes(), &match?(%{id: {_, ^pane}}, &1))

    pixels
  end

  defp row_height do
    %{bounds: %{pixels: %{height: h}, cells: %{height: rows}}} = hd(VimScenic.Semantic.nodes())
    h / rows
  end

  defp label(id), do: (semantic(id) || %{})[:label]

  defp semantic(id) do
    Enum.find_value(elements(), fn
      %{id: ^id, semantic: semantic} -> semantic
      _ -> nil
    end)
  end

  # What every graph on screen declared about its primitives. Scenic keeps
  # one summary per graph and replaces it each time the graph is pushed, so
  # this is always what is drawn now.
  defp elements do
    case Scenic.ViewPort.info(@viewport) do
      {:ok, %{semantic_table: table}} when table != nil ->
        for {_graph, %{elements: elements}} <- :ets.tab2list(table),
            {_id, element} <- elements,
            do: element

      _ ->
        []
    end
  end

  # ── waiting ─────────────────────────────────────────────────────────────

  @doc "Wait until `condition` returns something truthy and return it. Raises with `describe` when it does not in time."
  def await(condition, timeout \\ 5_000, describe \\ nil) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_await(condition, deadline, describe)
  end

  defp do_await(condition, deadline, describe) do
    case condition.() do
      falsy when falsy in [nil, false] ->
        if System.monotonic_time(:millisecond) > deadline do
          detail = if describe, do: ": " <> describe.(), else: ""
          raise "the condition did not hold in time" <> detail
        else
          Process.sleep(15)
          do_await(condition, deadline, describe)
        end

      value ->
        value
    end
  end

  @doc "Wait until the echo area shows a message containing `expected`."
  def await_message(expected, timeout \\ 5_000) do
    await(fn -> (message() || "") =~ expected end, timeout, fn ->
      "the message is #{inspect(message())}"
    end)
  end

  @doc "Wait until a pane's status line contains `expected`."
  def await_status(pane, expected, timeout \\ 5_000) do
    await(fn -> status(pane) =~ expected end, timeout, fn ->
      "pane #{pane}'s status line is #{inspect(status(pane))}"
    end)
  end

  @doc "Wait until a pane's first rows are exactly `expected`."
  def await_rows(pane, expected, timeout \\ 5_000) do
    await(fn -> Enum.take(rows(pane), length(expected)) == expected end, timeout, fn ->
      "pane #{pane} shows:\n" <>
        (pane |> rows() |> Enum.take(length(expected) + 2) |> Enum.join("\n"))
    end)
  end

  @doc "Wait until a pane's caret is drawn at `{row, col}` of its text area."
  def await_cursor(pane, {row, col}, timeout \\ 3_000) do
    await(fn -> match?(%{row: ^row, col: ^col}, cursor(pane)) end, timeout, fn ->
      "pane #{pane}'s caret is drawn at #{inspect(cursor(pane))}"
    end)
  end

  @doc "Wait until a pane's rows are exactly `expected`: no more, no fewer."
  def await_all_rows(pane, expected, timeout \\ 3_000) do
    await(fn -> rows(pane) == expected end, timeout, fn ->
      "pane #{pane} shows:\n" <> Enum.join(rows(pane), "\n")
    end)
  end

  @doc "Wait until a pane shows `expected` somewhere in its rows."
  def await_text(pane, expected, timeout \\ 5_000) do
    await(fn -> text(pane) =~ expected end, timeout, fn -> "pane #{pane} shows:\n" <> text(pane) end)
  end
end
