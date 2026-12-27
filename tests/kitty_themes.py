#!/usr/bin/env python3
"""Runs the status line under every theme of kitty's collection.

    tests/kitty_themes.py                 check all of them
    tests/kitty_themes.py --show [NAME]   print the line in each theme whose name has NAME

The themes come from the archive that `kitten themes` keeps in kitty's cache, so
nothing is fetched. Each line must be readable, its alert must stand out, and red,
green and yellow must keep their meaning (docs/status-line-colors.md).
"""

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.dont_write_bytecode = True
from contrast import problems, segments  # noqa: E402

SCRIPT = Path(__file__).resolve().parent.parent / "claude/statusline-command.sh"
CACHE = os.environ.get("KITTY_CACHE_DIRECTORY") or os.path.join(
    os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "kitty"
)
NAMES = ["background", "foreground", *(f"color{slot}" for slot in range(16))]
# kitty's own colours, for what a theme leaves out.
DEFAULTS = (
    "000000 dddddd 000000 cc0403 19cb00 cecb00 0d73cc cb1ed1 0dcdcd dddddd"
    " 767676 f2201f 23fd00 fffd00 1a8fff fd28ff 14ffff ffffff"
).split()


def themes():
    with zipfile.ZipFile(os.path.join(CACHE, "kitty-themes.zip")) as archive:
        for name in sorted(archive.namelist()):
            if name.endswith(".conf"):
                colors = dict(zip(NAMES, DEFAULTS))
                for line in archive.read(name).decode().splitlines():
                    if found := re.match(
                        r"\s*(\w+)\s+#([0-9a-fA-F]{6}|[0-9a-fA-F]{3})\s*$", line
                    ):
                        key, value = found[1], found[2].lower()
                        if key in colors:
                            colors[key] = (
                                value
                                if len(value) == 6
                                else "".join(c * 2 for c in value)
                            )
                yield Path(name).stem, list(colors.values())


def run(palette, folder):
    sample = {
        "cwd": folder,
        "model": {"display_name": "Model"},
        "effort": {"level": "high"},
        "session_name": "title",
        "context_window": {
            "total_input_tokens": 350000,
            "context_window_size": 1000000,
        },
        "rate_limits": {
            "five_hour": {"used_percentage": 23},
            "seven_day": {"used_percentage": 84},
        },
    }
    env = {
        "PATH": os.environ["PATH"],
        "HOME": folder,
        "COLUMNS": "200",
        "TERMINAL_PALETTE": " ".join(palette),
    }
    done = subprocess.run(
        ["bash", str(SCRIPT)],
        input=json.dumps(sample),
        capture_output=True,
        text=True,
        env={**env, "XDG_RUNTIME_DIR": folder},
    )
    return done.stdout + done.stderr


def meaning(line, palette):
    """The roles that mean something keep their colour, its twin or plain text."""
    for text, look, *_ in segments(line, palette):
        for word, own in (("5-hour", 32), ("weekly", 33)):
            if word in text and not {own, own + 60, 39} & set(look):
                yield f"{word} has another role's colour"
        # The bar of the alert is red too.
        if "84%" not in text and "━" not in text and {31, 91, 41, 101} & set(look):
            yield f"red without an alert: {text.strip()}"


def main():
    if not shutil.which("jq"):
        print("SKIP  themes: jq is not installed")
        return 0
    try:
        known = dict(themes())
    except OSError:
        print("SKIP  themes: no archive in kitty's cache; `kitten themes` fetches it")
        return 0
    show = sys.argv[1:2] == ["--show"]
    if show:
        part = " ".join(sys.argv[2:]).lower()
        known = {
            name: palette
            for name, palette in known.items()
            if part in name.lower().replace("_", " ")
        }
    with tempfile.TemporaryDirectory(prefix="dotfiles-terminal-themes.") as folder:
        subprocess.run(["git", "init", "-q", "-b", "main", folder], check=True)
        with ThreadPoolExecutor(os.cpu_count()) as pool:
            lines = dict(
                zip(
                    known,
                    pool.map(lambda palette: run(palette, folder), known.values()),
                )
            )
    failed = 0
    for name, palette in known.items():
        if show:
            print(name)
            for text, look, *colors in segments(lines[name].rstrip("\n"), palette):
                ink, fill = (
                    ";".join(str(int(color[i : i + 2], 16)) for i in (0, 2, 4))
                    for color in colors
                )
                print(
                    f"\x1b[{'1;' if 1 in look else ''}38;2;{ink};48;2;{fill}m{text}\x1b[0m",
                    end="",
                )
            print()
            continue
        for problem in (
            *problems(lines[name], palette, "84%", ("23%", "35%")),
            *meaning(lines[name], palette),
        ):
            print(f"FAIL  themes: {name}: {problem}")
            failed = 1
    if not (show or failed):
        print(f"PASS  themes: {len(known)} themes")
    return failed


if __name__ == "__main__":
    sys.exit(main())
