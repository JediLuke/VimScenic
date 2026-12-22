defmodule VimScenic.Oracle.Events do
  @moduledoc """
  The events an editor announces for a list of steps, each step a string of
  keys: from the real Neovim (`nvim/3`) and from VimScenic (`ours/2`), in
  the same form, so that the two can be compared step by step.

  Each event is a line: its name, the number of the buffer it is about, and
  what a pattern would be matched against (a file's name without its
  directory). For `TextYankPost` the operator, the kind of register and
  whether it was a selection follow.

  Keys are typed one at a time, each taken before the next: keys that
  arrive together are typeahead, and the events of the main loop
  (`CursorMoved`, `TextChanged`) are not announced between them.

  What is left out of the comparison, and why:

    * `OptionSet` for `'modified'`, which Neovim announces when a buffer
      first changes and when it is written: `'modified'` is not an option
      yet.
    * Which window `WinResized` and `WinScrolled` name: a split's new window
      is above in Vim and below here until step 3.1.
  """

  alias VimScenic.{API, Oracle}
  alias VimScenic.Core.Keys

  @logger Path.expand("events.lua", __DIR__)

  @doc "The events of the plan's list that an editor can be listened to for."
  def listened, do: VimScenic.Core.Events.fired() -- ~w(SafeState CursorHold BufWriteCmd)

  @doc "What Neovim announces for each step, started in `dir`."
  @spec nvim([String.t()], String.t(), [String.t()]) :: [[String.t()]]
  def nvim(steps, dir, events \\ listened()) do
    only = "lua _G.only = {" <> Enum.map_join(events, ",", &inspect/1) <> "}"

    take =
      "local l = _G.evlog; _G.evlog = {}; _G.all = _G.all or {}; _G.all[#_G.all + 1] = l; return true"

    script =
      [{:lua, "_G.evlog = {}; return true"}] ++
        Enum.flat_map(steps, &[{:keys, &1}, {:lua, take}]) ++ [{:lua, "return _G.all"}]

    script
    |> Oracle.script(args: ["--cmd", only, "--cmd", "luafile #{@logger}"], cd: dir)
    |> Enum.map(fn events ->
      events
      |> Enum.reject(&(&1["event"] == "OptionSet" and &1["match"] == "modified"))
      # an event about no buffer in particular is given the current one
      |> Enum.map(fn e ->
        buf = if e["buf"] == 0, do: e["cur"], else: e["buf"]
        line(e["event"], buf, e["match"], e["data"])
      end)
    end)
  end

  @doc "What VimScenic announces for each step, in the session that is running."
  @spec ours([String.t()], [String.t()]) :: [[String.t()]]
  def ours(steps, events \\ listened()) do
    me = self()
    tag = make_ref()

    {:ok, id} =
      API.autocmd(events, [], fn e ->
        data = Map.new(e.data, fn {key, value} -> {to_string(key), value} end)
        send(me, {tag, line(e.event, e.buf, e.match, data)})
      end)

    # what registering the handler itself gave rise to is not a step's
    API.mode()
    drain(tag, [])

    seen =
      for step <- steps do
        for key <- Keys.parse(step), do: API.keys(key)
        # the workspace has finished with the keys, and so have the handlers
        API.mode()
        drain(tag, [])
      end

    API.del_autocmd(id)
    seen
  end

  defp drain(tag, acc) do
    receive do
      {^tag, line} -> drain(tag, [line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp line(event, buf, match, data) do
    match =
      if String.contains?(match, "/") and
           event not in ~w(CmdlineEnter CmdlineLeave CmdlineLeavePre CmdlineChanged),
         do: Path.basename(match),
         else: match

    case event do
      "TextYankPost" ->
        "#{event} #{buf} #{match} #{data["operator"]} #{data["regtype"]} visual=#{data["visual"]} #{inspect(data["regcontents"])}"

      resized when resized in ~w(WinResized WinScrolled) ->
        "#{event} #{buf}"

      "CmdlineLeave" ->
        "#{event} #{buf} #{match} abort=#{data["abort"]}"

      _ ->
        "#{event} #{buf} #{match}"
    end
  end
end
