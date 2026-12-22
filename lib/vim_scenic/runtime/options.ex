defmodule VimScenic.Runtime.Options do
  @moduledoc """
  Setting and reading options: the one way in.

  The options themselves, with their types, scopes and defaults, are
  `VimScenic.Core.Options`. This module knows where their values live in a
  running editor and keeps the stores in step:

    * the global values, in the session (`session.options`), and told to
      every buffer, which reads them when it has no value of its own
    * a buffer's values, in its document
    * a window's values, with its pane, and told to the view the pane has
      of whatever buffer it shows

  `set/4` does what Vim's three commands do. `:set` (`:both`) changes the
  value here, in the focused window or its buffer, and the global value that
  new buffers and windows start from; `:setlocal` (`:local`) only the value
  here; `:setglobal` (`:global`) only the global one. Buffers and windows
  that already exist keep what they have, whatever happens to the global
  value. An option that is *global-local* is the exception Vim makes: it has
  a local value only where one was set, and `:set` leaves none behind.

  Any of Vim's options can be set and read back. One VimScenic has not
  built has no effect; one that is not Vim's is refused.
  """

  alias VimScenic.Core.Options
  alias VimScenic.Runtime.{Document, Events, Session}

  @type how :: :both | :local | :global

  @doc """
  Set an option, by its name or its short name. An error is the start of
  Vim's message for it (`"E518: Unknown option"`), for the caller to finish
  with what was typed.
  """
  @spec set(Session.t(), String.t(), Options.value(), how) ::
          {:ok, Session.t()} | {:error, String.t()}
  def set(%Session{} = s, name, value, how \\ :both) do
    with {:ok, option} <- fetch(name),
         :ok <- Options.check(option, value) do
      if Events.any?(s, "OptionSet") do
        was = {Options.get(option.name, stores(s)), Options.get(option.name, [s.options])}

        {:ok,
         s
         |> put(option, value, how)
         |> paired(option, value)
         |> option_set(option, value, how, was)}
      else
        {:ok, s |> put(option, value, how) |> paired(option, value)}
      end
    end
  end

  # 'langremap' and 'langnoremap' are one switch with two names
  @pairs %{"langremap" => "langnoremap", "langnoremap" => "langremap"}

  defp paired(s, %{name: name}, value) when is_map_key(@pairs, name),
    do: %{s | options: Map.put(s.options, @pairs[name], not value)}

  defp paired(s, _option, _value), do: s

  # `OptionSet`: an option was set (whether or not to another value). Its
  # pattern is the option's name, and what it was and is are in `v:`:
  # `v:option_new`, `v:option_old`, `v:option_oldlocal`, `v:option_oldglobal`
  # (the value here and the global one, each given when the command set
  # it), `v:option_type` and `v:option_command`. Setting an option in a
  # handler of it does not announce it again.
  defp option_set(s, option, value, how, {local, global}) do
    {old, oldlocal, oldglobal, type, command} =
      case how do
        :both -> {local, local, global, "global", "set"}
        :local -> {local, local, "", "local", "setlocal"}
        :global -> {global, "", global, "global", "setglobal"}
      end

    during = %{
      "option_new" => value,
      "option_old" => old,
      "option_oldlocal" => oldlocal,
      "option_oldglobal" => oldglobal,
      "option_type" => type,
      "option_command" => command
    }

    s = %{s | v: Map.merge(s.v, during)}
    s = Events.emit(s, "OptionSet", file: "", match: option.name)
    %{s | v: Map.drop(s.v, Map.keys(during))}
  end

  @doc "An option by its name or short name, or the start of Vim's message that there is none."
  @spec fetch(String.t()) :: {:ok, Options.option()} | {:error, String.t()}
  def fetch(name) do
    case Options.fetch(name) do
      {:ok, option} -> {:ok, option}
      :error -> {:error, "E518: Unknown option"}
    end
  end

  @doc """
  The value of an option: as the focused window sees it (`:both`, `:local`),
  or the global value that new buffers and windows start from (`:global`).
  """
  @spec get(Session.t(), String.t(), how) :: Options.value()
  def get(%Session{} = s, name, how \\ :both) do
    {:ok, option} = Options.fetch(name)
    Options.get(option.name, stores(s, option, how))
  end

  @doc "An option and its value, as `:set` shows them."
  @spec show(Session.t(), String.t(), how) :: String.t()
  def show(%Session{} = s, name, how \\ :both) do
    {:ok, option} = Options.fetch(name)
    Options.show(option, get(s, name, how))
  end

  @doc "Every option whose value is not its default, as `:set` lists them."
  @spec changed(Session.t(), how) :: [String.t()]
  def changed(%Session{} = s, how \\ :both) do
    here = stores(s)

    Options.all()
    # `:setlocal` lists the options that have a value here; `:setglobal` all
    |> Enum.filter(&(how != :local or &1.scope in [:buffer, :window]))
    |> Enum.flat_map(fn option ->
      global? = how == :global or option.scope in [:global, :tab]
      value = Options.get(option.name, if(global?, do: [s.options], else: here))
      if value == option.default, do: [], else: [Options.show(option, value)]
    end)
  end

  defp stores(s, option, how) do
    if how == :global or option.scope in [:global, :tab], do: [s.options], else: stores(s)
  end

  # The stores the focused window reads through, nearest first.
  defp stores(s) do
    pane = Session.focus(s)
    {_, doc} = Session.doc_of(s)
    Document.options(doc.pid, pane)
  end

  # ── storing ─────────────────────────────────────────────────────────────

  defp put(s, %{scope: scope} = option, value, _how) when scope in [:global, :tab],
    do: put_global(s, option, value)

  defp put(s, option, value, how) do
    s = if how == :local, do: s, else: put_global(s, option, value)

    cond do
      how == :global -> s
      # `:set` on a global-local option leaves no local value behind
      option.global_local and how == :both -> put_local(s, option, nil)
      true -> put_local(s, option, value)
    end
  end

  defp put_local(s, %{scope: :buffer, name: name}, value) do
    {_, doc} = Session.doc_of(s)
    Document.put_option(doc.pid, :local, name, value)
    s
  end

  defp put_local(s, %{scope: :window, name: name}, value),
    do: put_pane(s, Session.focus(s), name, value)

  defp put_pane(s, pane, name, value) do
    record = s.panes[pane]

    options =
      if value == nil,
        do: Map.delete(record.options, name),
        else: Map.put(record.options, name, value)

    Document.put_option(s.docs[record.doc].pid, {:window, pane}, name, value)
    %{s | panes: Map.put(s.panes, pane, %{record | options: options})}
  end

  # The global value changes. What exists keeps the value it has: a buffer
  # or window that was reading the old global value is given it as its own
  # first. (Not so a global-local option, where reading the global value is
  # the point.)
  defp put_global(s, %{name: name} = option, value) do
    s = if option.global_local, do: s, else: keep(s, option)
    for {_, doc} <- s.docs, do: Document.put_option(doc.pid, :global, name, value)
    %{s | options: Map.put(s.options, name, value)}
  end

  defp keep(s, %{scope: :buffer, name: name}) do
    for {_, doc} <- s.docs, do: Document.keep_option(doc.pid, name)
    s
  end

  defp keep(s, %{scope: :window, name: name}) do
    Enum.reduce(s.panes, s, fn {pane, record}, s ->
      if record[:source] == nil or is_map_key(record.options, name),
        do: s,
        else: put_pane(s, pane, name, Options.get(name, [s.options]))
    end)
  end

  defp keep(s, _option), do: s
end
