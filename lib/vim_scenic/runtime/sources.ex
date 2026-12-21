defmodule VimScenic.Runtime.Sources do
  @moduledoc """
  The retained Scenic.PubSub sources vim_scenic publishes on.

  Scenic sources are atoms, so every one of them is minted here, at compile
  time. Nothing in the editor turns a path or a counter into an atom.

    * `layout/0` — where every pane is, and which has focus (workspace)
    * `input/0` — mode, pending keys, command line and message (workspace)
    * `picker/0` — the command bar and its candidates (workspace)
    * `menu/0` — the menu bar and the menu that is open (workspace)
    * `view_slots/0` — a fixed pool; each pane showing a document is given
      one, and the document publishes that pane's frames on it

  Each source has exactly one writer at a time; Scenic.PubSub enforces it.

  The workspace's four sources publish `%{rev: n, value: v}`. `read/1`
  returns the value, and `newest?/2` tells a subscriber whether the message
  it just received is still the latest, which is how a component that has
  fallen behind skips straight to the newest state.
  """

  @slots for n <- 1..32, do: :"vsc_view_#{n}"

  def layout, do: :vsc_layout
  def input, do: :vsc_input
  def picker, do: :vsc_picker
  def menu, do: :vsc_menu
  def view_slots, do: @slots

  @doc """
  Become the writer of a source. The previous writer's release is a message
  to Scenic.PubSub, so wait a moment for it when the source is still held.
  """
  def register(source, attempts \\ 60) do
    case Scenic.PubSub.register(source) do
      {:ok, _} ->
        :ok

      {:error, :already_registered} when attempts > 0 ->
        Process.sleep(5)
        register(source, attempts - 1)

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "The current value of one of the workspace's sources, or nil."
  def read(source) do
    case Scenic.PubSub.get(source) do
      %{value: value} -> value
      _ -> nil
    end
  end

  @doc "Whether a message received from a workspace source is still the latest published."
  def newest?(source, %{rev: rev}) do
    case Scenic.PubSub.get(source) do
      %{rev: latest} -> latest <= rev
      _ -> true
    end
  end

  def newest?(_source, _message), do: true
end
