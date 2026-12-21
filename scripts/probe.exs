# Type keys into a real window and print what is on screen after each step.
#
#   VIM_SCENIC_DISPLAY=:79 scripts/probe DIR "keys" "keys" ...
#
# DIR is the project directory ("-" for a new empty one). Keys are in Vim
# notation. A step of the form "wait:TEXT" waits for TEXT to be drawn.
alias VimScenic.TestHelpers.{Project, Window}

[dir | steps] = System.argv()
dir = if dir == "-", do: Project.create(%{}), else: Path.expand(dir)
Window.start(dir)

show = fn label ->
  IO.puts("── #{label}")

  for id <- Window.pane_ids() do
    pane = Window.pane(id) || %{}
    IO.puts("  pane #{id} #{inspect(pane[:label])}#{if pane[:focused], do: " *focused*"} cursor #{inspect(Window.cursor(id))} lines #{inspect(Enum.take(Window.lines_shown(id), 3))}..")
    for row <- Enum.take(Window.rows(id), String.to_integer(System.get_env("ROWS") || "12")), do: IO.puts("    |" <> row)
    selection = Window.selection(id)
    if selection != [], do: IO.puts("    selection #{inspect(selection)}")
    IO.puts("    status: " <> Window.status(id))
  end

  if Window.cmdline(), do: IO.puts("  cmdline: " <> Window.cmdline())
  if Window.messages() != [], do: IO.puts("  message#{if Window.error?(), do: " (error)"}: " <> inspect(Window.messages()))
  if Window.picker(), do: IO.puts("  picker: " <> inspect(Window.picker(), limit: 12, printable_limit: 200))
end

show.("start")

for step <- steps do
  case step do
    "wait:" <> text -> Window.await(fn -> Enum.any?(Window.pane_ids(), &(Window.text(&1) =~ text)) end)
    "sleep:" <> ms -> Process.sleep(String.to_integer(ms))
    keys -> Window.keys(keys)
  end

  Process.sleep(60)
  show.(step)
end

Project.remove_all()
