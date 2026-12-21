# Dev helper: open the window on the current DISPLAY, run the keys given as
# arguments (each argument is fed with VimScenic.API.keys/1, or run as ex when
# it starts with ":"), then save a screenshot.
#
#   MIX_ENV=test DISPLAY=:79 mix run scripts/demo_shot.exs OUT.png ROOT ":e file" "jjdw"
[out, root | steps] = System.argv()

Application.put_env(:vim_scenic, :on_quit, :ignore)
VimScenic.API.reset(root: root)
VimScenic.GUI.Window.start(size: {1400, 888})
Process.sleep(1500)

for step <- steps do
  case step do
    ":" <> ex -> VimScenic.API.ex(ex)
    "sleep " <> ms -> Process.sleep(String.to_integer(ms))
    keys -> VimScenic.API.keys(keys)
  end
end

Process.sleep(700)
{output, _} = System.cmd("python3", ["scripts/xgrab.py", System.get_env("DISPLAY"), out, "VimScenic"], stderr_to_stdout: true)
IO.puts(output)
