"""Ask a window to close, the way a window manager's close button does.

usage: python3 xclose.py DISPLAY window-title-substring
"""
import sys

from Xlib import X, display, protocol


def find_window(win, needle):
    try:
        name = win.get_wm_name()
    except Exception:
        name = None
    if isinstance(name, bytes):
        name = name.decode("utf-8", "replace")
    if name and needle in name:
        return win
    for child in win.query_tree().children:
        found = find_window(child, needle)
        if found is not None:
            return found
    return None


def main():
    d = display.Display(sys.argv[1])
    win = find_window(d.screen().root, sys.argv[2])
    if win is None:
        print("xclose: no window titled *%s*" % sys.argv[2], file=sys.stderr)
        sys.exit(1)
    event = protocol.event.ClientMessage(
        window=win,
        client_type=d.intern_atom("WM_PROTOCOLS"),
        data=(32, [d.intern_atom("WM_DELETE_WINDOW"), X.CurrentTime, 0, 0, 0]),
    )
    win.send_event(event, event_mask=X.NoEventMask)
    d.flush()
    d.sync()
    print("close requested")


if __name__ == "__main__":
    main()
