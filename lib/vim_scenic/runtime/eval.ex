defmodule VimScenic.Runtime.Eval do
  @moduledoc """
  Evaluating Elixir inside the editor.

  `:eval expr` (or `Alt-:`) evaluates an expression with `VimScenic.API`
  imported, so `keys/1`, `ex/1`, `text/0` and the rest are in scope. Variables
  bound in one evaluation are there in the next. A short result goes to the
  echo area; a long one goes to the `[Eval]` buffer.

  Evaluation runs with your privileges, like anything else you run. It is
  not a sandbox. The editor only evaluates what you ask it to: an expression
  you type, a file you `:source`, and your own `init.exs`. It never evaluates
  a file because a project contains it.

  Each evaluation runs in its own process, so it can call the editor API
  (which talks to the workspace) without waiting on itself.
  """

  alias VimScenic.Runtime.{Document, Session}

  def commands do
    [
      %{
        name: "eval.run",
        doc: "Evaluate an Elixir expression with the editor API in scope",
        ex: ~w(eval),
        arg: "expression",
        run: &run/2
      },
      %{name: "eval.prompt", doc: "Ask for an Elixir expression and evaluate it", run: &prompt/2},
      %{
        name: "eval.buffer",
        doc: "Evaluate the buffer, or a range of its lines, as Elixir",
        ex: ~w(EvalBuffer),
        run: &buffer/2
      },
      %{
        name: "config.source",
        doc: "Evaluate an Elixir file, as init.exs is at startup",
        ex: ~w(source),
        arg: "file",
        run: &source/2
      },
      %{name: "config.edit", doc: "Open your init.exs", ex: ~w(Config), run: &edit_config/2}
    ]
  end

  defp run(_s, %{arg: ""}), do: {:error, "Usage: eval <Elixir expression>"}
  defp run(s, %{arg: code}), do: eval(s, code)

  defp prompt(s, _args) do
    %{Session.leave_mode(s) | vim: VimScenic.Core.Vim.prompt(s.vim, "eval: ", {:eval})}
  end

  # A list (the tree, search results) holds text gathered from the project,
  # which nobody wrote to be run.
  defp buffer(s, args) do
    case Session.doc_of(s) do
      {_, %{kind: :list}} -> {:error, "This buffer is a list, not code"}
      {_, doc} -> buffer(s, args, doc)
    end
  end

  defp buffer(s, args, doc) do
    info = Document.info(doc.pid)

    # With a range, only those lines are run: `:'<,'>EvalBuffer` from a
    # selection, `:3,5EvalBuffer`, `:.EvalBuffer` for the line under the cursor.
    case args.range do
      {first, last} ->
        view = Document.view(doc.pid, Session.focus(s))

        if view.marks == nil and match?({:mark, _, _}, first) do
          # no selection was ever made in this pane
          {:error, "E20: Mark not set"}
        else
          from = view |> address(first, info.lines - 1) |> max(0) |> min(info.lines - 1)
          to = view |> address(last, info.lines - 1) |> max(from) |> min(info.lines - 1)
          eval(s, Enum.join(Document.lines(doc.pid, from, to - from + 1), "\n"), info.name)
        end

      _ ->
        eval(s, Enum.join(Document.lines(doc.pid, 0, info.lines), "\n"), info.name)
    end
  end

  # The line an address of a range names, counted from 0.
  defp address(_view, {:abs, n}, _last), do: n
  defp address(%{cursor: {line, _}}, {:cur, offset}, _last), do: line + offset
  defp address(_view, {:last, offset}, last), do: last + offset

  defp address(%{cursor: {line, _}, marks: marks}, {:mark, name, offset}, _last) do
    case {marks, name} do
      {{from, _to}, "<"} -> from + offset
      {{_from, to}, ">"} -> to + offset
      # no selection was ever made in this pane
      _ -> line + offset
    end
  end

  defp source(_s, %{arg: ""}), do: {:error, "Usage: source <file>"}

  defp source(s, %{arg: typed}) do
    path = Session.expand(s, VimScenic.Core.Ex.file_name(typed))

    case File.read(path) do
      {:ok, code} ->
        eval(s, code, path, announce: "Loaded #{Session.display_name(s, path)}", file: path)

      {:error, reason} ->
        {:error, "#{path}: #{VimScenic.Adapters.Files.explain(reason)}"}
    end
  end

  defp edit_config(s, _args) do
    path = VimScenic.Runtime.Config.init_file()
    s = Session.leave_mode(s)
    # into a file pane, never over the tree
    pane = Session.target_pane(s) || Session.focus(s)
    with {:ok, s} <- Session.open(s, path, pane: pane), do: Session.focus_pane(s, pane)
  end

  @doc """
  Evaluate an expression now, in the editor's turn, and give what it comes
  to: `{{:ok, value} | {:error, message}, session}`. It runs in a process
  of its own, with the editor answering what it asks meanwhile, and Ctrl-C
  stops it. Variables bound by `:eval` before are in scope; none is kept.
  """
  @spec value(Session.t(), String.t()) :: {{:ok, term} | {:error, String.t()}, Session.t()}
  def value(%Session{} = s, code) do
    binding = Map.get(s.user, :binding, [])

    VimScenic.Runtime.Events.inside(s, fn ->
      {value, _binding} =
        Code.eval_string("import VimScenic.API\n" <> code, binding, file: "=", line: 0)

      value
    end)
  end

  @doc "Evaluate code in a process of its own; the result comes back as a message."
  def eval(%Session{} = s, code, file \\ "eval", opts \\ []) do
    workspace = self()
    binding = Map.get(s.user, :binding, [])

    Task.Supervisor.start_child(VimScenic.Jobs, fn ->
      {:ok, io} = StringIO.open("")
      Process.group_leader(self(), io)

      result =
        try do
          {value, binding} =
            Code.eval_string("import VimScenic.API\n" <> code, binding, file: file, line: 0)

          {:ok, value, binding}
        rescue
          error -> {:error, Exception.format(:error, error, prune(__STACKTRACE__))}
        catch
          kind, reason -> {:error, Exception.format(kind, reason, prune(__STACKTRACE__))}
        end

      {_, output} = StringIO.contents(io)
      send(workspace, {:workspace, &done(&1, code, result, output, opts)})
    end)

    s
  end

  # Only the frames that belong to the evaluated code are worth showing.
  defp prune(stacktrace),
    do:
      Enum.take_while(stacktrace, fn {module, _, _, _} -> module != :elixir_eval end)
      |> Enum.take(4)

  @doc false
  # A file that loaded cleanly says so in one line, or says nothing at all
  # (init.exs at startup); an expression shows its value.
  def done(s, code, result, output, opts) do
    s = finished(s, code, result, output, opts)
    # what was to follow the evaluation (the editor's start, after init.exs)
    if opts[:then], do: opts[:then].(s), else: s
  end

  defp finished(s, code, {:ok, value, binding}, output, opts) do
    s = remember(s, binding)

    case {opts[:announce], output} do
      {"", ""} -> s
      {text, ""} when is_binary(text) -> Session.info(s, text)
      _ -> show(s, code, output <> inspect(value, pretty: true, limit: 500, width: 100), :info)
    end
  end

  defp finished(s, code, {:error, message}, output, opts) do
    s = show(s, code, output <> String.trim_trailing(message), :error)

    # A file that failed to load is named, with the first line of what went
    # wrong: "Evaluation failed" says nothing about a config read at startup.
    case opts[:file] do
      nil ->
        s

      file ->
        reason = message |> String.split("\n", parts: 2) |> hd() |> String.trim()
        Session.error(s, "#{Session.display_name(s, file)} failed: #{reason}")
    end
  end

  defp remember(s, binding), do: %{s | user: Map.put(s.user, :binding, binding)}

  # One short line goes to the echo area. Anything longer is kept in a buffer.
  defp show(s, code, rendered, kind) do
    {cols, _} = s.size

    if not String.contains?(rendered, "\n") and String.length(rendered) < cols - 4 do
      if kind == :error, do: Session.error(s, rendered), else: Session.info(s, "=> " <> rendered)
    else
      entry =
        "iex> " <> String.replace(String.trim(code), "\n", "\n...> ") <> "\n" <> rendered <> "\n"

      log = Map.get(s.user, :eval_log, "") <> entry <> "\n"
      s = %{s | user: Map.put(s.user, :eval_log, log)}
      {s, shown?} = log_buffer(s, String.trim_trailing(log))

      cond do
        kind == :error -> Session.error(s, "Evaluation failed; see [Eval]")
        shown? -> s
        # too small a window to open a pane for it: say where the result went
        true -> Session.info(s, "The result is in [Eval]: :b Eval")
      end
    end
  end

  defp log_buffer(s, log) do
    {s, doc} =
      case s.special[:eval] do
        nil ->
          {:ok, s, doc} = Session.scratch(s, log, "[Eval]", role: :eval)
          {%{s | special: Map.put(s.special, :eval, doc)}, doc}

        doc ->
          Document.set_text(s.docs[doc].pid, log)
          {s, doc}
      end

    {s, pane} =
      case Enum.find(s.panes, fn {_, record} -> record.doc == doc end) do
        {pane, _} ->
          {s, pane}

        nil ->
          focus = Session.focus(s)
          target = Session.target_pane(s) || focus

          case Session.split(s, :column, pane: target, doc: doc, ratio: 0.62) do
            {:ok, s} ->
              pane = Session.focus(s)
              {Session.focus_pane(s, focus), pane}

            {:error, _} ->
              {s, nil}
          end
      end

    if pane,
      do: {elem(Session.buf(s, {:goto_line, {:last, 0}}, pane: pane), 1), true},
      else: {s, false}
  end

  @doc "Run a command defined through the API. It may call the API, so it gets a process of its own."
  def run_user_command(%Session{} = s, name, fun, args) do
    workspace = self()

    Task.Supervisor.start_child(VimScenic.Jobs, fn ->
      try do
        fun.(Map.take(args, [:arg, :bang, :count, :range]))
      rescue
        error ->
          message = "#{name}: #{Exception.message(error)}"
          send(workspace, {:workspace, &Session.error(&1, message)})
      catch
        kind, reason ->
          message = "#{name}: #{inspect(kind)} #{inspect(reason)}"
          send(workspace, {:workspace, &Session.error(&1, message)})
      end
    end)

    s
  end
end
