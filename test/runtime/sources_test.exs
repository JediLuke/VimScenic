defmodule VimScenic.Runtime.SourcesTest do
  @moduledoc """
  The retained sources the workspace and the documents publish on.
  """
  use VimScenic.EditorCase

  alias VimScenic.Runtime.Sources

  # a slot no test's panes will have reached
  @slot List.last(Sources.view_slots())

  test "the sources are fixed names, and the pool of slots is bounded" do
    assert Sources.layout() == :vsc_layout
    assert Sources.input() == :vsc_input
    assert Sources.picker() == :vsc_picker
    assert length(Sources.view_slots()) == 32
    assert Enum.uniq(Sources.view_slots()) == Sources.view_slots()
    assert Enum.all?(Sources.view_slots(), &is_atom/1)
  end

  # Publishing is a message to Scenic.PubSub, so what was just published is
  # there a moment later, not at once.
  test "read gives what the workspace last published" do
    eventually(fn ->
      match?(
        %{size: {100, 30}, focus: 1, mode: :normal, quit: false, panes: [%{id: 1}]},
        Sources.read(Sources.layout())
      )
    end)

    eventually(fn ->
      match?(%{mode: "NORMAL", cmdline: nil, message: nil}, Sources.read(Sources.input()))
    end)

    eventually(fn -> Sources.read(Sources.picker()) == nil end)
    keys(":wq")

    eventually(fn ->
      match?(
        %{mode: "COMMAND", cmdline: %{label: ":", text: "wq", pos: 2}},
        Sources.read(Sources.input())
      )
    end)
  end

  test "a source nothing was published on reads as nil" do
    assert Sources.read(@slot) == nil
  end

  test "a message is the newest when nothing newer has been published" do
    # wait until the last thing published has landed
    eventually(fn -> match?(%{value: %{mode: "NORMAL"}}, Scenic.PubSub.get(Sources.input())) end)
    current = Scenic.PubSub.get(Sources.input())
    assert Sources.newest?(Sources.input(), current)
    keys("i")
    eventually(fn -> Scenic.PubSub.get(Sources.input()).rev > current.rev end)
    refute Sources.newest?(Sources.input(), current)
    assert Sources.newest?(Sources.input(), Scenic.PubSub.get(Sources.input()))
  end

  test "anything else counts as the newest: there is nothing to compare it with" do
    assert Sources.newest?(@slot, %{rev: 1})
    assert Sources.newest?(Sources.input(), :not_a_published_value)
    assert Sources.newest?(Sources.input(), %{value: 1})
  end

  test "registering waits for the writer before to let go" do
    test = self()

    holder =
      spawn(fn ->
        {:ok, _} = Scenic.PubSub.register(@slot)
        send(test, :held)

        receive do
          :release -> Scenic.PubSub.unregister(@slot)
        end

        receive do
          :stop -> :ok
        end
      end)

    assert_receive :held
    # it is taken, and stays taken for as long as this is willing to wait
    assert Sources.register(@slot, 3) == {:error, :already_registered}
    Process.send_after(holder, :release, 30)
    assert Sources.register(@slot) == :ok
    Scenic.PubSub.unregister(@slot)
    send(holder, :stop)
  end

  test "a source that does not exist to Scenic cannot be registered twice by one writer" do
    assert Sources.register(@slot) == :ok
    assert Sources.register(@slot) == :ok
    Scenic.PubSub.unregister(@slot)
  end
end
