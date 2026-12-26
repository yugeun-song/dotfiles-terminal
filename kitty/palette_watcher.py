"""Keeps each window's colours in $XDG_RUNTIME_DIR, for the AI tools' status lines.

kitty calls this inside its own process when a tab bar changes, which a new theme
always does, or when a window is laid out. So a line on the screen can follow the
theme at once, and kitty needs no remote control.
claude/statusline-command.sh reads terminal-palette-<kitty's PID>-<window>.
codex/statusline.py belongs to no window and reads terminal-palette, the colours
of the window used last. Both hold the background, the foreground and colours 0
to 15 as RRGGBB.
"""

import os
import signal

from kitty.fast_data_types import add_timer
from kitty.window import Watchers

# Titles change many times a second while a tool works.
DELAY = 0.1
# An older kitty (0.32 in Ubuntu 24.04) does not tell of a changed tab bar, so there
# the colours are looked at every two seconds.
TOLD = "on_tab_bar_dirty" in Watchers.__annotations__
INTERVAL = 2

folder = os.environ.get("XDG_RUNTIME_DIR", "")
prefix = os.path.join(folder, "terminal-palette")
written = {}
waiting = False


def save(path, palette):
    if written.get(path) == palette:
        return
    try:
        with open(f"{path}.new", "w", encoding="ascii") as file:
            file.write(palette + "\n")
        os.replace(f"{path}.new", path)
        written[path] = palette
    except OSError:
        pass


def redraw(window):
    """Antigravity CLI runs its status line only when something changes.

    A new window size counts, and a program that does not care ignores the signal.
    """
    try:
        os.killpg(os.tcgetpgrp(window.child.child_fd), signal.SIGWINCH)
    except (AttributeError, OSError, TypeError):
        pass


def schedule(boss, delay):
    global waiting
    if folder and not waiting:
        waiting = True
        add_timer(lambda timer: update(boss), delay, False)


def update(boss):
    global waiting
    waiting = False
    active = boss.active_window
    for window in boss.all_windows:
        profile = window.screen.color_profile
        # kitty's own encoding of colour N of the table.
        table = (profile.as_color(slot << 8 | 1) for slot in range(16))
        colors = (profile.default_bg, profile.default_fg, *table)
        palette = " ".join(f"{int(color) & 0xFFFFFF:06x}" for color in colors)
        path = f"{prefix}-{os.getpid()}-{window.id}"
        before = written.get(path)
        save(path, palette)
        if before and before != palette:
            redraw(window)
        if window is active:
            save(prefix, palette)
    if not TOLD:
        schedule(boss, INTERVAL)


def on_tab_bar_dirty(boss, window, data):
    schedule(boss, DELAY)


# A new window is laid out, which need not change a tab bar.
on_resize = on_tab_bar_dirty


def on_focus_change(boss, window, data):
    if data["focused"]:
        # Another kitty may have written its own colours there since.
        written.pop(prefix, None)
        on_tab_bar_dirty(boss, window, data)


def on_close(boss, window, data):
    path = f"{prefix}-{os.getpid()}-{window.id}"
    if written.pop(path, None):
        try:
            os.unlink(path)
        except OSError:
            pass
