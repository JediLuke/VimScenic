# The tour the README's gif shows: the menus, the tree, some editing, the
# command bar, a project search and the differ, in about forty seconds.
#
#   scripts/make_readme_gif        record it and write assets/demo.gif
#
# Everything is typed and clicked through the real window, at a pace a
# person can follow, and each step waits to see what it expects before the
# next one starts. A step that does not get there raises, so a tour that
# plays to the end is a tour in which everything shown worked.
#
# With a file name as its argument the tour records the display to that file
# while it plays (see scripts/make_readme_gif); without one it only plays.
alias VimScenic.TestHelpers.{Project, Window}

record_to = List.first(System.argv())
display = System.get_env("DISPLAY") || raise "the tour needs an X display"
{width, height} = size = {1280, 760}

# ── a small project, with work in progress for the differ ─────────────────

# lines short enough to be read whole in the differ's two panes
cart = """
defmodule Shop.Cart do
  defstruct items: []

  def add(cart, item, n \\\\ 1) do
    %{cart | items: [{item, n} | cart.items]}
  end

  def total(%{items: items}) do
    Enum.reduce(items, 0, fn {item, n}, sum ->
      sum + item.price * n
    end)
  end
end
"""

price = fn rate ->
  """
  defmodule Shop.Price do
    @tax #{rate}

    def with_tax(amount) do
      Float.round(amount * (1 + @tax), 2)
    end
  end
  """
end

files = %{
  "README.md" => "# Shop\n\nA small shop, for trying an editor on.\n",
  "lib/shop.ex" => """
  defmodule Shop do
    @moduledoc "A small shop."

    alias Shop.{Cart, Price}

    def checkout(cart) do
      cart
      |> Cart.total()
      |> Price.with_tax()
    end
  end
  """,
  "lib/shop/cart.ex" => cart,
  "lib/shop/price.ex" => price.("0.10"),
  "lib/shop/legacy.ex" => "defmodule Shop.Legacy do\n  def total(items), do: length(items)\nend\n",
  "test/cart_test.exs" => """
  defmodule Shop.CartTest do
    use ExUnit.Case

    test "an empty cart costs nothing" do
      assert Shop.Cart.total(%Shop.Cart{}) == 0
    end
  end
  """
}

dir = Path.join(Project.scratch_dir(), "shop")
for {path, text} <- files, do: Project.write(dir, path, text)
Project.git_init(dir)

# since the last commit: a rate changed, a module added and one removed
Project.write(dir, "lib/shop/price.ex", price.("0.15"))
Project.delete(dir, "lib/shop/legacy.ex")

Project.write(dir, "lib/shop/coupon.ex", """
defmodule Shop.Coupon do
  def apply(total, percent) do
    total * (100 - percent) / 100
  end
end
""")

# ── how the tour moves ────────────────────────────────────────────────────

pause = &Process.sleep/1
pointer = Path.expand("scripts/xpointer.py")

# The window has no frame on a bare X display, so its pixels are the screen's.
glide = fn {x, y} ->
  {_, 0} = System.cmd("python3", [pointer, display, "glide", "#{x}", "#{y}", "320"])
  pause.(250)
end

center = fn {x, y, w, h} -> {x + w / 2, y + h / 2} end

click = fn ->
  {_, 0} = System.cmd("python3", [pointer, display, "click"])
  pause.(120)
end

# One key at a time, the way they are typed.
type = fn text, gap ->
  for key <- Regex.scan(~r/<[^<>]+>|./u, text) do
    Window.keys(hd(key))
    pause.(gap)
  end
end

press = fn keys, hold ->
  Window.keys(keys)
  pause.(hold)
end

other_pane = fn known ->
  Window.await(fn -> Enum.find(Window.pane_ids(), &(&1 not in known)) end)
end

choose = fn menu, item ->
  {title_x, _} = title = center.(Window.menu_title_rect(menu))
  glide.(title)
  click.()
  Window.await_menu(menu)
  pause.(650)
  # straight down from the title, as a hand does: a diagonal would cross the
  # next title on the way, and that menu would open instead
  {_, item_y} = center.(Window.menu_item_rect(item))
  glide.({title_x, item_y})
  pause.(350)
  click.()
  Window.await_menu(nil)
end

# ── the tour ──────────────────────────────────────────────────────────────

Window.start(dir, window: size)
Window.keys(":e lib/shop.ex<CR>")
Window.await_status(1, "lib/shop.ex")
Window.keys("<Esc>")
Window.await(fn -> Window.messages() == [] end)

{_, 0} =
  System.cmd("python3", [pointer, display, "glide", "#{width - 200}", "#{height - 200}", "30"])

recorder =
  if record_to do
    ffmpeg = System.find_executable("ffmpeg") || raise "recording needs ffmpeg"

    port =
      Port.open({:spawn_executable, ffmpeg}, [
        :binary,
        :exit_status,
        args:
          ~w(-y -loglevel error -f x11grab -draw_mouse 1 -framerate 15) ++
            ["-video_size", "#{width}x#{height}", "-i", "#{display}+0,0"] ++
            ~w(-c:v libx264rgb -crf 0 -preset ultrafast) ++ [record_to]
      ])

    pause.(900)
    port
  end

# The recorder is stopped whether the tour gets to its end or not: left
# running, it would go on filming an empty display.
stop_recording = fn ->
  if recorder do
    {:os_pid, os_pid} = Port.info(recorder, :os_pid)
    Port.command(recorder, "q")

    receive do
      {^recorder, {:exit_status, _}} -> :ok
    after
      5_000 -> System.cmd("kill", ["-INT", "#{os_pid}"])
    end
  end
end

tour = fn ->
  pause.(1200)

  # 1. The menus say what there is. View → File Tree.
  choose.("View", "File Tree")
  tree = other_pane.([1])
  Window.await_text(tree, "README.md")
  pause.(900)

  # 2. The tree is a buffer: j, k and l move in it, Enter opens.
  press.("j", 300)
  press.("l", 450)
  Window.await_text(tree, "shop.ex")
  press.("j", 300)
  press.("l", 450)
  Window.await_text(tree, "cart.ex")
  press.("j", 450)
  press.("<CR>", 0)
  Window.await_status(1, "lib/shop/cart.ex")
  pause.(1000)

  # 3. Vim's grammar: search, open a line, change a word, repeat.
  type.("/add", 110)
  press.("<CR>", 500)
  press.("O", 250)
  type.(~s|@doc "Put an item in the cart."|, 45)
  press.("<Esc>", 600)
  type.("/sum", 110)
  press.("<CR>", 600)
  type.("cw", 160)
  type.("acc", 110)
  press.("<Esc>", 450)
  press.("n", 450)
  press.(".", 700)
  type.(":w", 130)
  press.("<CR>", 0)
  Window.await_message("written")
  pause.(1000)

  # 4. Find across the project, and walk the results.
  type.(":grep total", 85)
  press.("<CR>", 0)
  results = other_pane.([1, tree])
  Window.await_text(results, "total")
  pause.(1400)
  press.("]q", 850)
  press.("]q", 850)
  press.("]q", 1000)
  type.(":only", 100)
  press.("<CR>", 0)
  Window.await(fn -> length(Window.pane_ids()) == 2 end)
  pause.(600)

  # 5. A split, and the command bar: every command by name, then a file by name.
  press.("<C-w>v", 700)
  split = other_pane.([1, tree, results])
  press.("<M-x>", 500)
  Window.await(fn -> Window.picker() end)
  type.("files", 120)
  Window.await(fn -> List.first(Window.picker().items) == "picker.files" end)
  pause.(600)
  press.("<CR>", 500)
  Window.await(fn -> match?(%{label: "Files"}, Window.picker()) end)
  type.("price", 120)
  Window.await(fn -> List.first(Window.picker().items) == "lib/shop/price.ex" end)
  pause.(600)
  press.("<CR>", 0)
  Window.await_status(split, "lib/shop/price.ex")
  pause.(1100)
  type.(":only", 100)
  press.("<CR>", 0)
  Window.await(fn -> length(Window.pane_ids()) == 2 end)
  pause.(500)

  # 6. The differ: what changed since the last commit, side by side.
  choose.("View", "Changed Files")
  changes = Window.await(fn -> Enum.find(Window.pane_ids(), &(Window.text(&1) =~ "coupon.ex")) end)
  Window.await_text(changes, "cart.ex")
  pause.(1300)

  goto = fn name ->
    target = Window.await(fn -> Enum.find_index(Window.rows(changes), &(&1 =~ name)) end)

    for _ <- 1..20, Window.cursor(changes).row != target do
      press.(if(Window.cursor(changes).row < target, do: "j", else: "k"), 220)
    end
  end

  showing = fn name ->
    Window.await(fn -> Enum.any?(Window.pane_ids(), &(Window.status(&1) =~ name)) end)
  end

  goto.("cart.ex")
  pause.(300)
  press.("<CR>", 0)
  Window.await(fn -> length(Window.pane_ids()) == 3 end)
  showing.("cart.ex @")
  pause.(2000)
  press.("]c", 1300)

  # it follows the buffer: a line typed now is a change at once
  press.("k", 300)
  press.("O", 300)
  type.("def empty?(cart), do: cart.items == []", 45)
  press.("<CR>", 150)
  press.("<Esc>", 1700)

  # the next changed file, and the next: added, deleted, modified
  press.("]f", 0)
  showing.("coupon.ex")
  pause.(1500)
  press.("]f", 0)
  showing.("legacy.ex")
  pause.(1500)
  press.("]f", 0)
  showing.("price.ex")
  pause.(2600)
end

try do
  tour.()
after
  stop_recording.()
  Project.remove_all()
end
