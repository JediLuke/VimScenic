defmodule VimScenic.GUI.WindowTest do
  @moduledoc """
  The assumptions the design rests on, tested against a real window:

    * a pane's component survives every change of layout
    * a pane component that dies comes back showing the same thing
    * input is never duplicated and never lands in the wrong pane
    * a burst of edits converges on the last one
  """
  use ExUnit.Case

  alias VimScenic.API
  alias VimScenic.TestHelpers.Window

  @moduletag :window
  @moduletag timeout: 120_000

  # The window goes when these tests are done. One left open would go on
  # telling the workspace its own size (it does whenever the menu bar comes
  # or goes), in the middle of tests that have no window and have asked for
  # a size of their own.
  setup_all do
    on_exit(&VimScenic.GUI.Window.stop/0)
    :ok
  end

  setup do
    dir = Path.join(System.tmp_dir!(), "vsc_window_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "a.txt"), Enum.map_join(1..80, "\n", &"alpha #{&1}") <> "\n")
    File.write!(Path.join(dir, "b.txt"), Enum.map_join(1..80, "\n", &"beta #{&1}") <> "\n")
    on_exit(fn -> File.rm_rf!(dir) end)
    Window.start(dir)
    Window.keys(":e a.txt<CR>")
    Window.await_text(1, "alpha 1")
    {:ok, dir: dir}
  end

  # The process drawing a pane, found the way an observer would: by looking
  # for the scene whose parameters name that pane.
  defp pane_pid(pane) do
    Enum.find(Process.list(), fn pid ->
      with {:dictionary, dict} <- Process.info(pid, :dictionary),
           {Scenic.Scene, :init, 1} <- dict[:"$initial_call"],
           %{module: VimScenic.GUI.PaneView, assigns: %{pane: ^pane}} <- safe_state(pid) do
        true
      else
        _ -> false
      end
    end)
  end

  defp safe_state(pid) do
    :sys.get_state(pid, 5_000)
  catch
    _, _ -> nil
  end

  test "a pane's component is the same process through splits, closes, the dock and resizes" do
    pid = pane_pid(1)
    assert is_pid(pid)

    for _ <- 1..25 do
      API.ex("vs")
      API.ex("sp b.txt")
      API.ex("Tree")
      API.ex("Tree")
      :ok = VimScenic.Semantic.perform({:editor, 1}, :focus)
      API.ex("only")
      VimScenic.Runtime.Workspace.resize(Enum.random(90..140), Enum.random(25..38))
    end

    Window.await(fn -> Window.pane_ids() == [1] end)
    assert pane_pid(1) == pid
    assert Process.alive?(pid)
  end

  test "panes that close stop, and their source is released" do
    API.ex("vs b.txt")
    Window.await_text(2, "beta 1")
    second = pane_pid(2)
    source = Enum.find(VimScenic.Runtime.Workspace.snapshot().layout.panes, &(&1.id == 2)).source
    assert Scenic.PubSub.get(source) != nil

    API.ex("q")
    Window.await(fn -> Window.pane_ids() == [1] end)
    Window.await(fn -> not Process.alive?(second) end)
    Window.await(fn -> Scenic.PubSub.get(source) == nil end)
  end

  test "a pane component that is killed comes back showing the same rows" do
    Window.keys("20Gzt")
    Window.await_text(1, "alpha 20")
    before = Window.rows(1)
    pid = pane_pid(1)

    Process.exit(pid, :kill)
    Window.await(fn -> (new = pane_pid(1)) && new != pid end, 10_000)
    Window.await(fn -> Window.rows(1) == before end, 10_000)

    # and it is live again: an edit shows up
    Window.keys("ccREPLACED<Esc>")
    Window.await_text(1, "REPLACED")
  end

  test "a pane never shows the buffer it showed before" do
    for _ <- 1..20 do
      API.ex("e b.txt")
      Window.await(fn -> List.first(Window.rows(1)) == "beta 1" end)
      API.ex("e a.txt")
      Window.await(fn -> List.first(Window.rows(1)) == "alpha 1" end)
    end
  end

  test "every key press is handled once, in the pane that was clicked" do
    API.ex("e! a.txt")
    API.ex("vs b.txt")
    Window.await_text(2, "beta 1")

    # 60 rounds: click one pane, type a letter there; click the other, type another.
    for _ <- 1..60 do
      Window.click_pane(1)
      Window.keys("0iA<Esc>")
      Window.click_pane(2)
      Window.keys("0iB<Esc>")
    end

    assert API.lines(1, 1, 1) == [String.duplicate("A", 60) <> "alpha 1"]
    assert API.lines(2, 1, 1) == [String.duplicate("B", 60) <> "beta 1"]
  end

  test "a burst of edits ends with the last one on screen" do
    Window.keys("gg")
    for n <- 1..300, do: API.keys("cc#{n}<Esc>")
    Window.await(fn -> List.first(Window.rows(1)) == "300" end)
    assert API.lines(1, 1) == ["300"]
  end

  # From a key entering the driver to the typed text being in the graph of
  # every pane given, polled without sleeping. Types 25 characters at the
  # start of each of four lines, so nothing scrolls sideways.
  defp type_and_time(panes, first_line) do
    for batch <- 0..3, n <- 1..25 do
      if n == 1 do
        Window.keys(if batch == 0, do: "0i", else: "<Esc>j0i")
        Window.await(fn -> API.mode() == :insert end)
      end

      expected = String.duplicate("x", n) <> "line #{first_line + batch}:"
      started = System.monotonic_time(:microsecond)

      for event <- [{:key, {:key_x, 1, []}}, {:codepoint, {"x", []}}, {:key, {:key_x, 0, []}}] do
        {:ok, :sent} = ScenicMcp.Tools.send_input(event)
      end

      shown? = fn pane -> Enum.any?(Window.rows(pane), &String.starts_with?(&1, expected)) end

      spin = fn spin ->
        elapsed = System.monotonic_time(:microsecond) - started

        cond do
          Enum.all?(panes, shown?) ->
            elapsed

          elapsed > 5_000_000 ->
            flunk("#{inspect(expected)} did not show in panes #{inspect(panes)} within 5 s")

          true ->
            spin.(spin)
        end
      end

      spin.(spin)
    end
    |> Enum.sort()
    |> then(fn sorted -> {Enum.at(sorted, 50), Enum.at(sorted, 95), List.last(sorted)} end)
  after
    Window.keys("<Esc>")
  end

  test "typing in a 10 MiB file shows up quickly, in one pane and in four" do
    lines = 131_072

    text = fn n ->
      "line #{n}: the quick brown fox jumps over the lazy dog and keeps on running #{n}"
    end

    path = Path.join(API.root(), "big.txt")
    File.write!(path, Enum.map_join(1..lines, "\n", text))
    assert File.stat!(path).size > 10 * 1024 * 1024

    API.ex("e big.txt")
    Window.await_text(1, "line 1: the quick")
    Window.keys("65536Gzt")
    Window.await_text(1, "line 65536:")

    {p50, p95, max} = type_and_time([1], 65_536)
    IO.puts("\n    key to graph, 10 MiB, 1 pane:  p50 #{p50} µs, p95 #{p95} µs, max #{max} µs")
    assert p95 < 33_000

    # four panes on the same document, all showing the lines typed next
    Window.keys("j0")
    for split <- ["vs", "sp", "sp"], do: assert(:ok = API.ex(split))
    Window.await(fn -> length(Window.pane_ids()) == 4 end)
    panes = Window.pane_ids()
    for _ <- panes, do: Window.keys("zt<C-w>w")
    for pane <- panes, do: Window.await_text(pane, "line 65540:")

    {p50, p95, max} = type_and_time(panes, 65_540)
    IO.puts("    key to graph, 10 MiB, 4 panes: p50 #{p50} µs, p95 #{p95} µs, max #{max} µs")
    assert p95 < 50_000
    assert max < 100_000
  end

  test "the window can be resized" do
    {:ok, viewport} = Scenic.ViewPort.info(:main_viewport)

    # The driver reports the real size once at startup, which can land after
    # a size sent here, so keep asking until it holds.
    resize = fn size, fits? ->
      Window.await(fn ->
        Scenic.ViewPort.Input.send(viewport, {:viewport, {:reshape, size}})
        Process.sleep(50)
        fits?.(length(Window.rows(1)))
      end)
    end

    resize.({900, 500}, &(&1 in 1..29))
    resize.({1400, 888}, &(&1 > 30))
  end
end
