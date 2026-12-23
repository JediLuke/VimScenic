defmodule VimScenic.Oracle do
  @moduledoc """
  The real Neovim, asked what the right answer is.

      Oracle.run("|one two", "dw")
      #=> %{lines: ["two"], cursor: {0, 0}, mode: "n", top: 0,
      #     registers: %{"\\"" => {["one "], :char}}}

  Every call starts its own `nvim --headless --clean -u NONE --noplugin -n
  --embed`, loads the text, types the keys and reads the state back over
  msgpack-RPC. A fresh Neovim for each case costs a few milliseconds and
  means nothing leaks from one case into the next: not the last change `.`
  repeats, not the last search, not a register.

  `--noplugin` keeps the plugins Neovim ships with out of it (matchit, which
  takes over `%`; matchparen; the directory browser), so what answers is
  the editor itself. Its built-in default mappings stay: `Y` is `y$`. The
  bundled plugins are step 7.9 of the plan, each with its own checks.

  `VimScenic.Parity.run/3` answers the same question from VimScenic's own
  core, in the same shape, so a test is one comparison.

  ## The fixture

  A text with `|` in front of the character the cursor is on (as the grammar
  tests write it), or `{lines, {line, col}}` with both counted from 0 when
  the text may itself contain a `|`.

  ## Options

    * `:rows`, `:cols` — the size of the window (20 by 80)
    * `:set` — options by their Vim names, set in both editors. Neovim's own
      defaults otherwise: see `defaults/0`
    * `:nvim_set` — options given to Neovim only, for behaviour VimScenic
      has no option for yet
    * `:lists` — when true, the jump list and the change list are read
      back too, as `jumps` and `changes`: each `{places, index}`
    * `:marks` — names of the marks to read back (none unless asked);
      those that are set come back in `marks`, each `{line, column}`
    * `:registers` — names of the registers to read back (the unnamed one
      and `a` to `z`)

  The version of Neovim that counts is the one named in
  `docs/parity/NVIM_VERSION`. `status/0` says whether it is on `PATH`.
  """

  alias VimScenic.Core.Keys
  alias VimScenic.Oracle.Msgpack
  alias VimScenic.Sim

  @version_file Path.expand("../../docs/parity/NVIM_VERSION", __DIR__)
  @external_resource @version_file
  @version @version_file |> File.read!() |> String.trim()

  @timeout 5_000

  # Neovim's defaults for the options VimScenic's core knows today. Both
  # editors are given these, so a case never depends on whose default it is.
  @defaults [
    tabstop: 8,
    shiftwidth: 8,
    expandtab: false,
    autoindent: true,
    scrolloff: 0,
    startofline: false,
    ignorecase: false,
    smartcase: false
  ]

  # the unnamed register, "0 to "9, "- and "a to "z
  @registers ["\"", "-"] ++ Enum.map(?0..?9, &<<&1>>) ++ Enum.map(?a..?z, &<<&1>>)

  @setup """
  local lines, cur, o = ...
  -- a key that might start a mapping waits for the next key, not for a clock
  vim.o.timeout = false
  vim.o.ttimeout = false
  vim.o.more = false
  -- with 'showmode', an error message in Visual mode is held on screen for four
  -- seconds before the mode message may cover it; nothing else depends on it
  vim.o.showmode = false
  -- VimScenic does not wrap long lines yet (step 4.1), so Neovim is not to either:
  -- `gj` is then `j`, as it is in VimScenic
  vim.o.wrap = false
  -- nor does it show what `:s` would do while it is typed ('inccommand', step
  -- 1.15); in Neovim that preview leaves the mark '' on the first match
  vim.o.inccommand = ""
  for name, value in pairs(o.set) do vim.o[name] = value end
  -- The text is read from a file, as an editor's text is. Put in through the
  -- API it would be a change: the '. mark and the change list would have it,
  -- and the mark '' would be gone with the line that was replaced.
  local name = vim.fn.tempname()
  vim.fn.writefile(lines, name)
  vim.o.fileformats = "unix"
  vim.cmd("silent edit " .. vim.fn.fnameescape(name))
  -- (going to the file from the empty buffer was a jump: an editor started
  -- on a file has made none)
  vim.cmd("clearjumps")
  vim.fn.setcursorcharpos(cur[1], cur[2])
  return vim.fn.winheight(0)
  """

  @snapshot """
  local names, marked, lists = ...
  -- the jump list and the change list: each place as {line, column} counted
  -- from 0, the column in characters and no further than the line reaches,
  -- and where in the list the window is
  local function places(list)
    local out = {}
    for _, item in ipairs(list) do
      local line = vim.fn.getline(item.lnum)
      local col = vim.fn.charidx(line, item.col)
      if col < 0 then col = vim.fn.strchars(line) end
      out[#out + 1] = { item.lnum - 1, col }
    end
    return out
  end
  local jumps, changes
  if lists then
    local j = vim.fn.getjumplist()
    jumps = { places(j[1]), j[2] }
    local c = vim.fn.getchangelist()
    changes = { places(c[1]), c[2] }
  end
  local marks = {}
  for _, name in ipairs(marked or {}) do
    local pos = vim.fn.getcharpos("'" .. name)
    if pos[2] > 0 then marks[name] = { pos[2] - 1, pos[3] - 1 } end
  end
  local regs = {}
  for _, name in ipairs(names) do
    local info = vim.fn.getreginfo(name)
    if info.regcontents then regs[name] = { info.regcontents, info.regtype } end
  end
  local pos = vim.fn.getcursorcharpos()
  return {
    lines = vim.api.nvim_buf_get_lines(0, 0, -1, false),
    cursor = { pos[2] - 1, pos[3] - 1 },
    mode = vim.api.nvim_get_mode().mode,
    top = vim.fn.line('w0') - 1,
    regs = regs,
    marks = marks,
    jumps = jumps,
    changes = changes,
    errmsg = vim.v.errmsg,
  }
  """

  @doc "The Neovim version the plan is written against."
  def version, do: @version

  @doc "The option values both editors are given unless a case says otherwise."
  def defaults, do: @defaults

  @doc "`:ok` when the pinned Neovim is on `PATH`, or `{:skip, why}`."
  @spec status() :: :ok | {:skip, String.t()}
  def status do
    case :persistent_term.get({__MODULE__, :status}, nil) do
      nil ->
        status = find()
        :persistent_term.put({__MODULE__, :status}, status)
        status

      status ->
        status
    end
  end

  defp find do
    with path when is_binary(path) <- System.find_executable("nvim"),
         {out, 0} <- System.cmd(path, ["--version"], stderr_to_stdout: true),
         [first | _] = String.split(out, "\n"),
         true <- first == "NVIM " <> @version || {:wrong, first} do
      :persistent_term.put({__MODULE__, :path}, path)
      :ok
    else
      nil -> {:skip, "no nvim on PATH (the oracle needs Neovim #{@version})"}
      {:wrong, first} -> {:skip, "the oracle needs Neovim #{@version}; PATH has #{first}"}
      _ -> {:skip, "nvim on PATH could not be run"}
    end
  end

  @doc "Load the fixture into a fresh Neovim, type `keys`, and read the state back."
  @spec run(String.t() | {[String.t()], {non_neg_integer, non_neg_integer}}, String.t(), keyword) ::
          map
  def run(fixture, keys, opts \\ []) do
    {lines, {l, c}} = fixture(fixture)
    set = @defaults |> Keyword.merge(opts[:set] || []) |> Keyword.merge(opts[:nvim_set] || [])
    rows = opts[:rows] || 20

    session(fn nvim ->
      cols = opts[:cols] || 80
      # A screen is attached, as one always is when Neovim is used: it then
      # redraws after every key, and some of what it remembers (the column
      # the cursor aims for when it stands on a tab) is settled by redrawing.
      request(nvim, "nvim_ui_attach", [cols, rows + 2, %{"ext_linegrid" => true}])
      setup = %{set: Map.new(set)}
      ^rows = request(nvim, "nvim_exec_lua", [@setup, [lines, [l + 1, c + 1], setup]])

      # One key at a time, each taken before the next is sent, as keys come
      # from a keyboard. Sent all at once they are typeahead, and Neovim
      # treats typeahead differently in places: a failed `f` throws away a
      # mapped key that was already waiting behind it.
      for key <- Keys.parse(keys) do
        typed = input_key(key)
        written = request(nvim, "nvim_input", [typed])
        if written != byte_size(typed), do: raise("Neovim took #{written} bytes of #{typed}")
        settle(nvim, 20)
      end

      nvim
      |> request("nvim_exec_lua", [
        @snapshot,
        [opts[:registers] || @registers, opts[:marks] || [], opts[:lists] || false]
      ])
      |> snapshot()
    end)
  end

  @doc """
  Run Lua in a Neovim started for the purpose and return what it returns:
  `code` is a chunk, `args` what it finds in `...`.

      Oracle.lua("return vim.fn.fullcommand(...)", ["s"])
      #=> "substitute"
  """
  @spec lua(String.t(), [term]) :: term
  def lua(code, args \\ []), do: session(&request(&1, "nvim_exec_lua", [code, args]))

  @doc """
  A fresh Neovim with a screen, taken through `steps` in order, each
  finished before the next: `{:keys, "…"}` typed one key at a time,
  `{:input, "…"}` typed all at once and not waited for, `{:pause, ms}`,
  `{:ex, "…"}` run as a command line, `{:lua, code}` or `{:lua, code, args}`.
  Returns what the last step returned (keys return `:ok`).

  `opts[:args]` are added to Neovim's command line (`["--cmd", "…"]` runs
  before anything is loaded); `opts[:cd]` is the directory it starts in.
  """
  @spec script([tuple], keyword) :: term
  def script(steps, opts \\ []) do
    session(
      fn nvim ->
        request(nvim, "nvim_ui_attach", [
          opts[:cols] || 80,
          (opts[:rows] || 20) + 2,
          %{"ext_linegrid" => true}
        ])

        Enum.reduce(steps, nil, fn
          {:keys, keys}, _ ->
            for key <- Keys.parse(keys) do
              request(nvim, "nvim_input", [input_key(key)])
              settle(nvim, 20)
            end

            :ok

          # keys as they are written, all at once: what is typed faster
          # than the editor reads it. Nothing waits for them to be taken.
          {:input, typed}, _ ->
            request(nvim, "nvim_input", [typed])
            :ok

          # nothing is typed for so long
          {:pause, ms}, _ ->
            Process.sleep(ms)
            :ok

          {:ex, line}, _ ->
            request(nvim, "nvim_command", [line])

          {:lua, code}, _ ->
            request(nvim, "nvim_exec_lua", [code, []])

          {:lua, code, args}, _ ->
            request(nvim, "nvim_exec_lua", [code, args])
        end)
      end,
      opts
    )
  end

  @doc false
  def fixture({lines, cursor}) when is_list(lines), do: {lines, cursor}

  def fixture(marked) when is_binary(marked) do
    {text, cursor} = Sim.unmark(marked)
    {String.split(text, "\n"), cursor}
  end

  # `nvim_input` reads Vim's key notation, in which a `<` that is typed is `<lt>`.
  defp input_key("<"), do: "<lt>"
  defp input_key(key), do: key

  # `nvim_get_mode` answers once the key typed has been taken: Neovim is then
  # idle, or (`blocking`) waiting for the rest of a command. A prompt that
  # wants Enter before anything else can happen is given it.
  defp settle(_nvim, 0), do: raise("Neovim is still at a prompt")

  defp settle(nvim, tries) do
    case request(nvim, "nvim_get_mode", []) do
      %{"blocking" => true, "mode" => "r" <> _} ->
        request(nvim, "nvim_input", ["<CR>"])
        settle(nvim, tries - 1)

      %{} ->
        :ok
    end
  end

  defp snapshot(%{} = raw) do
    {l, c} = List.to_tuple(raw["cursor"])

    %{
      lines: Enum.map(raw["lines"], &text/1),
      cursor: {l, c},
      mode: raw["mode"],
      top: raw["top"],
      registers: registers(raw["regs"]),
      marks: marks(raw["marks"]),
      jumps: places(raw["jumps"]),
      changes: places(raw["changes"]),
      error: raw["errmsg"]
    }
  end

  # the jump list or the change list, when it was asked for: `{places, index}`
  defp places([places, index]) when is_list(places),
    do: {Enum.map(places, fn [l, c] -> {l, c} end), index}

  # (an empty Lua table arrives as a map)
  defp places([%{}, index]), do: {[], index}
  defp places(_none), do: nil

  # the marks asked for that are set: `{line, column}`, counted from 0
  defp marks(%{} = marks), do: Map.new(marks, fn {name, [l, c]} -> {name, {l, c}} end)
  defp marks(_none), do: %{}

  # An empty Lua table arrives as an empty list.
  defp registers([]), do: %{}

  defp registers(%{} = regs) do
    Map.new(regs, fn {name, [lines, type]} ->
      {name, {Enum.map(lines, &text/1), register_type(type)}}
    end)
  end

  @doc """
  Bytes of Neovim's as text. A key that types nothing is three bytes to
  Vim, the first of them 0x80, which is no text alone; a register that
  keys were recorded into has such bytes in it. VimScenic keeps the
  character of that number in the byte's place (`VimScenic.Core.Keys.to_text/1`),
  and so each byte that is no character where it stands is made that here.
  """
  def text(bytes) when is_binary(bytes) do
    if String.valid?(bytes), do: bytes, else: scrub(bytes, "")
  end

  defp scrub("", acc), do: acc
  defp scrub(<<char::utf8, rest::binary>>, acc), do: scrub(rest, acc <> <<char::utf8>>)
  defp scrub(<<byte, rest::binary>>, acc), do: scrub(rest, acc <> <<byte::utf8>>)

  defp register_type("v"), do: :char
  defp register_type("V"), do: :line
  defp register_type(<<0x16, width::binary>>), do: {:block, String.to_integer(width)}

  # ── one Neovim ──────────────────────────────────────────────────────────

  # (one line: `--cmd` takes one command)
  @clipboard "lua local held = {} " <>
               "local function copy(name) return function(lines, regtype) held[name] = { lines, regtype } end end " <>
               "local function paste(name) return function() return held[name] or {} end end " <>
               "vim.g.clipboard = { name = 'oracle', " <>
               "copy = { ['+'] = copy('+'), ['*'] = copy('*') }, " <>
               "paste = { ['+'] = paste('+'), ['*'] = paste('*') } }"

  defp session(fun, opts \\ []) do
    :ok = status()
    path = :persistent_term.get({__MODULE__, :path})

    # Neovim is given a clipboard of its own, kept in memory: without it
    # `"+` and `"*` are the clipboard of whoever runs the tests, which a
    # case would read, and a yank would overwrite.
    args =
      ["--headless", "--clean", "-u", "NONE", "--noplugin", "-n", "--embed", "--cmd", @clipboard] ++
        (opts[:args] || [])

    where = if opts[:cd], do: [cd: opts[:cd]], else: []

    port =
      Port.open({:spawn_executable, path}, [:binary, :stream, :exit_status, args: args] ++ where)

    {:os_pid, os_pid} = Port.info(port, :os_pid)
    Process.put({__MODULE__, :buffer}, "")

    try do
      fun.(port)
    after
      # closing its channel is how an embedded Neovim is told to go
      if Port.info(port), do: Port.close(port)
      # one that did not go is ended by its own process id, never by name
      System.cmd("kill", ["-9", Integer.to_string(os_pid)], stderr_to_stdout: true)
      flush(port)
    end
  end

  defp flush(port) do
    receive do
      {^port, _} -> flush(port)
    after
      0 -> :ok
    end
  end

  defp request(port, method, params) do
    id = System.unique_integer([:positive])
    Port.command(port, Msgpack.encode([0, id, method, params]))
    await(port, id, method)
  end

  defp await(port, id, method) do
    case Msgpack.decode(Process.get({__MODULE__, :buffer})) do
      {:ok, [1, ^id, nil, result], rest} ->
        Process.put({__MODULE__, :buffer}, rest)
        result

      {:ok, [1, ^id, error, _], _rest} ->
        raise("Neovim refused #{method}: #{inspect(error)}")

      # a notification, or the answer to a request already given up on
      {:ok, _other, rest} ->
        Process.put({__MODULE__, :buffer}, rest)
        await(port, id, method)

      :more ->
        receive do
          {^port, {:data, data}} ->
            Process.put({__MODULE__, :buffer}, Process.get({__MODULE__, :buffer}) <> data)
            await(port, id, method)

          {^port, {:exit_status, status}} ->
            raise("Neovim exited with status #{status} during #{method}")
        after
          @timeout -> raise("Neovim did not answer #{method} within #{@timeout} ms")
        end
    end
  end
end
