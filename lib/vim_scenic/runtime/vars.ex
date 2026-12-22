defmodule VimScenic.Runtime.Vars do
  @moduledoc """
  Variables with a scope, as Vim has them: a store of names and values for
  the editor (`g:`), for each buffer (`b:`), each window (`w:`) and each tab
  page (`t:`), and the editor's own values (`v:`). A value is any Elixir
  term.

  A scope is named as `:g`, `:t`, `:v`, `:b` and `:w` (the focused window
  and its buffer), `{:b, buffer_number}` or `{:w, window_id}`.

  ## Where they live

  A buffer's variables are kept by its document and a window's with its
  pane, so each dies with what it belongs to and nothing has to be cleared
  up. `g:` and `t:` are in the session (there is one tab page until step 3.4
  of the parity plan).

  `b:changedtick` is the one name a buffer gives without being asked: how
  many times its text has changed (`VimScenic.Core.Buffer.changedtick/1`).
  It is read, never written.

  ## `v:`

  The names are Vim's: every `v:` variable of the Neovim release the plan is
  pinned to (the test in `test/oracle` holds the table to Neovim's own). One
  VimScenic gives a meaning to is read from the session; one it does not
  have yet reads as the value Neovim starts with. The ones Vim lets a script
  write can be written.

  ## Watching

  `watch/4` calls a function whenever a key of `g:`, `b:`, `w:` or `t:` is
  set, changed or deleted, with what it was and what it is.
  """

  alias VimScenic.Core.Options
  alias VimScenic.Runtime.{Document, Events, Session}

  @type scope :: :g | :t | :v | :b | :w | {:b, pos_integer} | {:w, pos_integer}

  # Vim's `v:` variables: the value each starts with, and whether a script
  # may write it. Lists and dictionaries are Elixir's; `v:null` is `nil`.
  @v %{
    "argf" => {[], false},
    "argv" => {[], false},
    "cascading" => {false, false},
    "char" => {"", true},
    "charconvert_from" => {"", false},
    "charconvert_to" => {"", false},
    "cmdarg" => {"", false},
    "cmdbang" => {0, false},
    "collate" => {"C", false},
    "completed_item" => {%{}, true},
    "count" => {0, false},
    "count1" => {1, false},
    "ctype" => {"C", false},
    "dying" => {0, false},
    "echospace" => {0, false},
    "errmsg" => {"", true},
    "errors" => {[], true},
    "event" => {%{}, false},
    "exception" => {"", false},
    "exiting" => {nil, false},
    "exitreason" => {"", false},
    "false" => {false, false},
    "fcs_choice" => {"", true},
    "fcs_reason" => {"", false},
    "fname" => {"", false},
    "fname_diff" => {"", false},
    "fname_in" => {"", false},
    "fname_new" => {"", false},
    "fname_out" => {"", false},
    "folddashes" => {"", true},
    "foldend" => {0, true},
    "foldlevel" => {0, true},
    "foldstart" => {0, true},
    "hlsearch" => {1, true},
    "insertmode" => {"", false},
    "lang" => {"C", false},
    "lc_time" => {"C", false},
    "lnum" => {0, true},
    "lua" => {nil, false},
    "maxcol" => {2_147_483_647, false},
    "mouse_col" => {0, true},
    "mouse_lnum" => {0, true},
    "mouse_win" => {0, true},
    "mouse_winid" => {0, true},
    "msgpack_types" => {%{}, false},
    "null" => {nil, false},
    "numbermax" => {9_223_372_036_854_775_807, false},
    "numbermin" => {-9_223_372_036_854_775_808, false},
    "numbersize" => {64, false},
    "oldfiles" => {[], true},
    "operator" => {"", false},
    "option_command" => {"", false},
    "option_new" => {"", false},
    "option_old" => {"", false},
    "option_oldglobal" => {"", false},
    "option_oldlocal" => {"", false},
    "option_type" => {"", false},
    "prevcount" => {0, false},
    "profiling" => {0, false},
    "progname" => {"vim_scenic", false},
    "progpath" => {"", false},
    "register" => {"\"", false},
    "relnum" => {0, false},
    "scrollstart" => {"", true},
    "searchforward" => {1, true},
    "servername" => {"", false},
    "shell_error" => {0, false},
    "stacktrace" => {[], false},
    "startreason" => {"normal", false},
    "starttime" => {0, false},
    "statusmsg" => {"", true},
    "stderr" => {2, false},
    "swapchoice" => {"", true},
    "swapcommand" => {"", false},
    "swapname" => {"", false},
    "t_blob" => {10, false},
    "t_bool" => {6, false},
    "t_dict" => {4, false},
    "t_float" => {5, false},
    "t_func" => {2, false},
    "t_list" => {3, false},
    "t_number" => {0, false},
    "t_string" => {1, false},
    "termrequest" => {"", false},
    "termresponse" => {"", false},
    "testing" => {0, true},
    "this_session" => {"", true},
    "throwpoint" => {"", false},
    "true" => {true, false},
    "useractive" => {0, false},
    "version" => {801, false},
    "versionlong" => {8_012_424, false},
    "vim_did_enter" => {1, false},
    "vim_did_init" => {1, false},
    "virtnum" => {0, false},
    "warningmsg" => {"", true},
    "windowid" => {0, true}
  }

  # The `v:` names VimScenic gives a meaning to: these are read from the
  # session, or are constants that are true of it.
  @live ~w(count count1 prevcount register errmsg statusmsg searchforward echospace starttime
           event char fcs_choice fcs_reason option_new option_old option_oldlocal option_oldglobal
           option_type option_command
           progname true false null maxcol numbermax numbermin numbersize vim_did_enter
           vim_did_init version versionlong t_blob t_bool t_dict t_float t_func t_list t_number
           t_string)

  @doc "Every `v:` name, with whether a script may write it and whether VimScenic gives it a meaning yet."
  @spec v_names() :: [%{name: String.t(), writable: boolean, built: boolean}]
  def v_names do
    for {name, {_initial, writable}} <- Enum.sort(@v) do
      %{name: name, writable: writable, built: name in @live}
    end
  end

  @doc """
  The value of a variable: `{:ok, value}`, or `:error` when there is none by
  that name in that scope (or no such buffer or window).
  """
  @spec fetch(Session.t(), scope, String.t()) :: {:ok, term} | :error
  def fetch(%Session{} = s, :v, name) do
    case @v do
      %{^name => {initial, _}} -> {:ok, v(s, name, Map.get(s.v, name, initial))}
      _ -> :error
    end
  end

  def fetch(%Session{} = s, scope, name) do
    with {:ok, store} <- store(s, scope), do: Map.fetch(store, name)
  end

  @doc "Every variable of a scope, as a map."
  @spec all(Session.t(), scope) :: map
  def all(%Session{} = s, :v),
    do: Map.new(@v, fn {name, _} -> {name, elem(fetch(s, :v, name), 1)} end)

  def all(%Session{} = s, scope) do
    case store(s, scope) do
      {:ok, store} -> store
      :error -> %{}
    end
  end

  @doc """
  Set a variable. `nil` is a value like any other; `delete/3` takes a
  variable away. An error is Vim's: a name that cannot be written, a scope
  that is not there.
  """
  @spec put(Session.t(), scope, String.t(), term) :: {:ok, Session.t()} | {:error, String.t()}
  # the data of the event being handled, where its handlers may change it
  def put(%Session{} = s, :v, "event", value) when is_map(value), do: Events.put_data(s, value)

  def put(%Session{} = s, :v, name, value) do
    case @v do
      %{^name => {_, true}} -> {:ok, put_v(s, name, value)}
      %{^name => {_, false}} -> {:error, "E46: Cannot change read-only variable \"v:#{name}\""}
      _ -> {:error, "E461: Illegal variable name: v:#{name}"}
    end
  end

  def put(%Session{}, scope, "changedtick", _value) when scope == :b or elem(scope, 0) == :b,
    do: {:error, "E46: Cannot change read-only variable \"b:changedtick\""}

  def put(%Session{} = s, scope, name, value) when is_binary(name) do
    with {:ok, scope} <- resolve(s, scope) do
      old = fetch(s, scope, name)
      s = write(s, scope, &Map.put(&1, name, value))
      {:ok, notify(s, scope, name, old, {:ok, value})}
    end
  end

  @doc "Take a variable away. Deleting one that is not there is an error, as `:unlet` has it."
  @spec delete(Session.t(), scope, String.t()) :: {:ok, Session.t()} | {:error, String.t()}
  def delete(%Session{}, :v, name), do: {:error, "E795: Cannot delete variable v:#{name}"}

  def delete(%Session{} = s, scope, name) do
    with {:ok, scope} <- resolve(s, scope) do
      case fetch(s, scope, name) do
        {:ok, _} when name == "changedtick" and elem(scope, 0) == :b ->
          {:error, "E795: Cannot delete variable b:changedtick"}

        {:ok, _} = old ->
          s = write(s, scope, &Map.delete(&1, name))
          {:ok, notify(s, scope, name, old, :error)}

        :error ->
          {:error, "E108: No such variable: \"#{prefix(scope)}#{name}\""}
      end
    end
  end

  # ── watching ────────────────────────────────────────────────────────────

  @doc """
  Call `fun` whenever a variable of a scope is set, changed or deleted.
  `key` is a name, or a name ending in `*` for every name that begins so
  (`"*"` for all). The function is given
  `%{scope:, key:, old:, new:}`, where `old` and `new` are `{:ok, value}` or
  `:error` for a variable that was not or is no longer there; it runs in a
  process of its own, so it may call the API.

  Returns the session and a reference to stop watching with. Watching a
  buffer or a window ends with it.
  """
  @spec watch(Session.t(), scope, String.t(), (map -> term)) ::
          {:ok, Session.t(), reference} | {:error, String.t()}
  def watch(%Session{} = s, scope, key, fun) when is_function(fun, 1) and scope != :v do
    with {:ok, scope} <- resolve(s, scope) do
      ref = make_ref()
      {:ok, %{s | watchers: [%{ref: ref, scope: scope, key: key, fun: fun} | s.watchers]}, ref}
    end
  end

  @doc "Stop a watch."
  @spec unwatch(Session.t(), reference) :: Session.t()
  def unwatch(%Session{} = s, ref), do: %{s | watchers: Enum.reject(s.watchers, &(&1.ref == ref))}

  @doc "Forget the watches on what is gone: a buffer that was closed, a window that was shut."
  @spec prune(Session.t()) :: Session.t()
  def prune(%Session{} = s) do
    alive? = fn
      {:b, id} -> is_map_key(s.docs, id)
      {:w, pane} -> is_map_key(s.panes, pane)
      _ -> true
    end

    %{s | watchers: Enum.filter(s.watchers, &alive?.(&1.scope))}
  end

  defp notify(s, _scope, _name, same, same), do: s

  defp notify(s, scope, name, old, new) do
    change = %{scope: shown(scope), key: name, old: old, new: new}

    for %{scope: ^scope, key: key, fun: fun} <- s.watchers, matches?(key, name) do
      Task.Supervisor.start_child(VimScenic.Jobs, fn -> fun.(change) end)
    end

    s
  end

  defp matches?(key, name) do
    case String.split_at(key, -1) do
      {prefix, "*"} -> String.starts_with?(name, prefix)
      _ -> key == name
    end
  end

  # ── the stores ──────────────────────────────────────────────────────────

  # A scope as it is kept: `{:b, id}` and `{:w, pane}` by what they belong to.
  defp resolve(_s, scope) when scope in [:g, :t], do: {:ok, scope}
  defp resolve(s, :b), do: {:ok, {:b, elem(Session.doc_of(s), 0)}}
  defp resolve(s, :w), do: {:ok, {:w, Session.focus(s)}}

  defp resolve(s, {:b, id}) do
    if is_map_key(s.docs, id),
      do: {:ok, {:b, id}},
      else: {:error, "E86: Buffer #{id} does not exist"}
  end

  defp resolve(s, {:w, winid}) do
    pane = Session.pane_of_winid(winid)

    if is_map_key(s.panes, pane) and s.panes[pane][:source] != nil,
      do: {:ok, {:w, pane}},
      else: {:error, "E957: Invalid window number: #{winid}"}
  end

  defp resolve(_s, scope), do: {:error, "E461: Illegal variable name: #{inspect(scope)}"}

  defp store(s, scope) do
    case resolve(s, scope) do
      {:ok, :g} -> {:ok, s.vars}
      {:ok, :t} -> {:ok, s.tab_vars}
      {:ok, {:w, pane}} -> {:ok, Map.get(s.panes[pane], :vars, %{})}
      {:ok, {:b, id}} -> {:ok, Document.vars(s.docs[id].pid)}
      {:error, _} -> :error
    end
  end

  defp write(s, :g, fun), do: %{s | vars: fun.(s.vars)}
  defp write(s, :t, fun), do: %{s | tab_vars: fun.(s.tab_vars)}

  defp write(s, {:w, pane}, fun) do
    record = s.panes[pane]
    %{s | panes: Map.put(s.panes, pane, Map.put(record, :vars, fun.(Map.get(record, :vars, %{}))))}
  end

  defp write(s, {:b, id}, fun) do
    Document.update_vars(s.docs[id].pid, fun)
    s
  end

  # A scope as a script names it: a window by its id.
  defp shown({:w, pane}), do: {:w, Session.winid(pane)}
  defp shown(scope), do: scope

  defp prefix({kind, _}), do: "#{kind}:"
  defp prefix(kind), do: "#{kind}:"

  # ── v: ──────────────────────────────────────────────────────────────────

  # what the event being handled is about, while it is being handled
  defp v(s, "event", _), do: Events.data(s)
  defp v(s, "count", _), do: s.vim.count
  defp v(s, "count1", _), do: max(s.vim.count, 1)
  defp v(s, "prevcount", _), do: s.vim.prev_count
  defp v(s, "starttime", _), do: s.started

  defp v(s, "register", _) do
    s.vim.register ||
      if(Options.get("clipboard", [s.options]) == "unnamedplus", do: "+", else: "\"")
  end

  defp v(s, "searchforward", _) do
    if match?(%{dir: :backward}, s.search), do: 0, else: 1
  end

  # room on the message line before a message would have to be cut short
  defp v(%{size: {cols, _}}, "echospace", _), do: max(cols - 12, 0)
  defp v(_s, _name, value), do: value

  # the direction `n` goes is the direction of the last search
  defp put_v(s, "searchforward", value) do
    dir = if value in [0, false], do: :backward, else: :forward
    if s.search, do: %{s | search: %{s.search | dir: dir}}, else: s
  end

  defp put_v(s, name, value), do: %{s | v: Map.put(s.v, name, value)}
end
