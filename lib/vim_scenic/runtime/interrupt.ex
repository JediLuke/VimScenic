defmodule VimScenic.Runtime.Interrupt do
  @moduledoc """
  Ctrl-C, seen at once.

  A key is a message to the workspace, and a message waits its turn. While
  the workspace is busy (a search through a long file, a mapping that runs
  itself again and again) a Ctrl-C would wait behind the very thing it is
  meant to stop. So the window does two things with one: it counts it here,
  where anything that loops can see it between two steps (`pending?/0`),
  and it sends it as a key like any other.

  Two numbers are kept: how many times Ctrl-C has been pressed, and how many
  of those have been answered. Whoever stops because of one answers them all
  (`answer/0`) and is told the count, and every key is stamped with the count
  as it stood when it was pressed (`stamp/0`, `signal/0`). The workspace can
  then tell what a key in its queue is: one typed before the Ctrl-C that
  stopped something is thrown away with the rest of the typeahead, the
  Ctrl-C that did the stopping is not read a second time as a key, and a
  Ctrl-C that stopped nothing is a key, with whatever the mode makes of it.

  Vim does not interrupt on a Ctrl-C that is mapped in the mode it is in:
  the workspace says when that is so (`mapped/1`), and such a Ctrl-C is only
  a key (`signal/0` answers `{:key, stamp}` for it).
  """

  @key {__MODULE__, :counters}
  @pressed 1
  @answered 2
  @mapped 3

  defp counters do
    case :persistent_term.get(@key, nil) do
      nil ->
        counters = :atomics.new(3, signed: false)
        :persistent_term.put(@key, counters)
        counters

      counters ->
        counters
    end
  end

  @doc "Make sure the counters exist. Called once, by the workspace as it starts."
  @spec ensure() :: :ok
  def ensure do
    counters()
    :ok
  end

  @doc """
  Ctrl-C was pressed: `{:interrupt, stamp}` when it is counted, `{:key,
  stamp}` when it is mapped and is only a key. The stamp goes with the key.
  """
  @spec signal() :: {:interrupt | :key, non_neg_integer}
  def signal do
    counters = counters()

    if :atomics.get(counters, @mapped) == 1,
      do: {:key, :atomics.get(counters, @pressed)},
      else: {:interrupt, :atomics.add_get(counters, @pressed, 1)}
  end

  @doc "The stamp for a key pressed now."
  @spec stamp() :: non_neg_integer
  def stamp, do: :atomics.get(counters(), @pressed)

  @doc "Whether a Ctrl-C has been pressed that nothing has answered yet."
  @spec pending?() :: boolean
  def pending? do
    counters = counters()
    :atomics.get(counters, @pressed) > :atomics.get(counters, @answered)
  end

  @doc "Every Ctrl-C pressed so far is answered: returns how many that is."
  @spec answer() :: non_neg_integer
  def answer do
    counters = counters()
    pressed = :atomics.get(counters, @pressed)
    :atomics.put(counters, @answered, pressed)
    pressed
  end

  @doc "The Ctrl-C with this stamp was read as a key: it stops nothing any more."
  @spec read(non_neg_integer) :: :ok
  def read(stamp) do
    counters = counters()
    if :atomics.get(counters, @answered) < stamp, do: :atomics.put(counters, @answered, stamp)
    :ok
  end

  @doc "Whether Ctrl-C is mapped in the mode the editor is in: it then interrupts nothing."
  @spec mapped(boolean) :: :ok
  def mapped(mapped?), do: :atomics.put(counters(), @mapped, if(mapped?, do: 1, else: 0))

  @doc "Start counting again, as a fresh editor does."
  @spec reset() :: :ok
  def reset do
    counters = counters()
    :atomics.put(counters, @answered, :atomics.get(counters, @pressed))
    :atomics.put(counters, @mapped, 0)
  end
end
