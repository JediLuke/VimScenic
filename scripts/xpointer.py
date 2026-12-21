"""Move and click the real X pointer, as a hand on a mouse would.

The demo recording uses this for the menus, so the pointer is in the
picture and the clicks take the same road as a person's: X server, window,
driver.

usage: python3 xpointer.py DISPLAY ACTION...
  glide X Y [MS]   move to (X, Y) in a straight line over MS milliseconds
  click            press and release the left button
  sleep MS
"""
import sys
import time

from Xlib import X, display
from Xlib.ext import xtest


def main():
    d = display.Display(sys.argv[1])
    root = d.screen().root
    args = sys.argv[2:]
    i = 0
    while i < len(args):
        action = args[i]
        if action == "glide":
            x, y = int(float(args[i + 1])), int(float(args[i + 2]))
            ms = 260
            i += 3
            if i < len(args) and args[i].isdigit():
                ms = int(args[i])
                i += 1
            start = root.query_pointer()
            steps = max(ms // 16, 1)
            for n in range(1, steps + 1):
                t = n / steps
                # ease in and out, so it does not look like a machine
                t = t * t * (3 - 2 * t)
                px = round(start.root_x + (x - start.root_x) * t)
                py = round(start.root_y + (y - start.root_y) * t)
                xtest.fake_input(d, X.MotionNotify, x=px, y=py)
                d.sync()
                time.sleep(ms / steps / 1000)
        elif action == "click":
            xtest.fake_input(d, X.ButtonPress, 1)
            d.sync()
            time.sleep(0.06)
            xtest.fake_input(d, X.ButtonRelease, 1)
            d.sync()
            i += 1
        elif action == "sleep":
            time.sleep(int(args[i + 1]) / 1000)
            i += 2
        else:
            sys.exit("xpointer: unknown action %r" % action)


if __name__ == "__main__":
    main()
