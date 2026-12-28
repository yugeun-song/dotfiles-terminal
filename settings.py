#!/usr/bin/env python3
"""Adds this repository's settings to the settings file of an AI tool.

    settings.py [--check] <settings here> <the tool's file>

The tools write to these files themselves, and ai-global-config keeps the
approval settings in them. So a key is added only where the file has none; a
value that is there always stays. Prints "+ key" for each key added, or with
--check to be added, and "~ key" for each one that has another value. JSON
needs only Python 3.11, TOML also tomlkit, which keeps the file's comments.
Exit status: 0 done, 1 the file could not be read, 3 tomlkit is missing.
"""

import json
import os
import sys
import tempfile

# Settings whose keys only make sense together: taken whole or not at all.
WHOLE = {
    ("statusLine",),
    ("tui", "status_line_provider"),
}
# Every entry of these lists stands alone, so the missing ones are added.
UNITED = {("permissions", "deny"), ("plugins",)}


def is_whole(path):
    return path in WHOLE or (path[0] == "mcp_servers" and len(path) == 2)


def is_empty(path, value):
    """agy writes a status line without a command where none is set."""
    return path == ("statusLine",) and not value.get("command")


def merge(ours, theirs, path=()):
    """Fills in theirs and yields what it did as (sign, key)."""
    for key, value in ours.items():
        here = (*path, key)
        name = ".".join(here)
        if key not in theirs:
            theirs[key] = value
            yield "+", name
            continue
        present = theirs[key]
        if here in UNITED and isinstance(present, list):
            for entry in value:
                if entry not in present:
                    present.append(entry)
                    yield "+", f"{name}: {entry}"
        elif isinstance(value, dict) and isinstance(present, dict):
            if is_empty(here, present):
                theirs[key] = value
                yield "+", name
            elif not is_whole(here):
                yield from merge(value, present, here)
            elif present != value:
                yield "~", name
        elif present != value:
            yield "~", name


def write(path, text):
    """Replaces the file in one step. A link stays, and its target changes."""
    path = os.path.realpath(path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o600
    handle, new = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".settings.")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as file:
            file.write(text)
        os.chmod(new, mode)
        os.replace(new, path)
    except OSError:
        os.unlink(new)
        raise


def main(arguments):
    check = arguments[:1] == ["--check"]
    source, target = arguments[1:] if check else arguments
    if source.endswith(".toml"):
        try:
            import tomlkit
        except ImportError:
            print("tomlkit is not installed", file=sys.stderr)
            return 3
        load, dump = tomlkit.parse, tomlkit.dumps
    else:
        load = json.loads

        def dump(data):
            return json.dumps(data, indent=2, ensure_ascii=False) + "\n"

    try:
        with open(source, encoding="utf-8") as file:
            ours = load(file.read())
        text = ""
        if os.path.exists(target):
            with open(target, encoding="utf-8") as file:
                text = file.read()
        if not text.strip():
            text = "" if source.endswith(".toml") else "{}"
        theirs = load(text)
        if not hasattr(theirs, "items"):
            raise ValueError("not a table of settings")
        done = list(merge(ours, theirs))
        for sign, name in done:
            print(sign, name)
        if not check and any(sign == "+" for sign, _ in done):
            write(target, dump(theirs))
    except (OSError, ValueError) as error:
        print(f"{type(error).__name__}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
