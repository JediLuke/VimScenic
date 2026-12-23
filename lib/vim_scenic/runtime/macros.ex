defmodule VimScenic.Runtime.Macros do
  @moduledoc """
  Recording keys into a register (`q`) and running a register as keys
  (`@`, `:@`).

  Both are the typeahead's doing (`VimScenic.Core.Typeahead`): it keeps
  the keys that are typed while a recording is on, and a register that is
  run puts its keys in front of what is waiting, to be read as the right
  side of a mapping is. What is here is the part that needs the session:
  the registers, the events, and Vim's errors.
  """

  alias VimScenic.Core.{Keys, Registers, Typeahead}
  alias VimScenic.Runtime.{Events, Session, Workspace}

  @doc "Begin recording into `register`: `q{register}`."
  def start(%Session{} = s, _register) do
    Events.emit(%{s | typeahead: Typeahead.record(s.typeahead)}, "RecordingEnter")
  end

  @doc """
  End the recording, and put the keys that were typed in `register` (added
  to what it holds, for a capital). A handler of `RecordingLeave` is told
  the register and the keys first.
  """
  def stop(%Session{} = s, register) do
    {keys, typeahead} = Typeahead.recorded(s.typeahead)
    text = Keys.to_text(keys)

    s =
      Events.emit(%{s | typeahead: typeahead}, "RecordingLeave",
        data: %{regname: register, regcontents: text}
      )

    %{s | registers: Registers.record(s.registers, register, text), recorded: register}
  end

  @doc """
  Read a register's text as keys, `count` times: `@{register}`. `"@"` is
  the register read last, `":"` the last command line. With `ex: true`
  each line of the register is a command line (`:@{register}`).
  """
  def execute(s, register, count, opts \\ [])

  def execute(%Session{executed: nil} = s, "@", _count, _opts),
    do: {:error, Session.error(s, "E748: No previously used register")}

  def execute(%Session{} = s, "@", count, opts), do: execute(s, s.executed, count, opts)

  def execute(%Session{} = s, register, count, opts) do
    cond do
      register in ["%", "#"] or not (register =~ ~r{^[0-9a-zA-Z"\-_*+.:=/]$}) ->
        {:error, Session.error(s, "E354: Invalid register name: '#{register}'")}

      register == ":" ->
        case Session.get_register(s, ":") do
          nil ->
            {:error, Session.error(s, "E30: No previous command line")}

          %{text: line} ->
            run(s, [":" | Keys.from_text(line)] ++ ["<CR>"], register, count, remap: false)
        end

      register == "." and Session.get_register(s, ".") == nil ->
        {:error, Session.error(s, "E29: No inserted text yet")}

      true ->
        # (Vim reads register 0 for the two it has no text for)
        from = if register in ["_", "/"], do: "0", else: register

        case Workspace.register_value(s, from) do
          {nil, s} ->
            {:error, s}

          {{:error, message}, s} ->
            {:error, Session.error(s, message)}

          {value, s} ->
            if opts[:ex],
              do: run(s, lines(value), register, count, remap: false, silent: true),
              else: run(s, Registers.keys(value), register, count, [])
        end
    end
  end

  # each line of a register as a command line of its own
  defp lines(%{text: text}) do
    text
    |> String.split("\n")
    |> Enum.flat_map(fn line -> [":" | Keys.from_text(line)] ++ ["<CR>"] end)
  end

  defp run(s, keys, register, count, opts) do
    typeahead =
      Enum.reduce(1..count, s.typeahead, fn _, ta -> Typeahead.run(ta, keys, register, opts) end)

    {:ok, %{s | typeahead: typeahead, executed: register}}
  end

  @doc "The register keys are being recorded into, or nil."
  def recording(%Session{vim: %{recording: register}}) when is_binary(register), do: register
  def recording(%Session{}), do: nil

  @doc "The register whose keys are being read, or nil."
  def executing(%Session{} = s), do: Typeahead.executing(s.typeahead)

  @doc "The register that was last recorded into, or nil."
  def recorded(%Session{recorded: register}), do: register
end
