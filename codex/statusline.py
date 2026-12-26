#!/usr/bin/env python3
"""Codex status line: the Claude Code one, served over MCP.

Codex takes no shell command for its footer. It asks an MCP server for a tree
of coloured text about once a second and sends the thread's state along. This
server rewrites that state as the JSON Claude Code sends, runs
~/.claude/statusline-command.sh on it, and turns the coloured text into a tree.
A second line holds the items chosen in Codex's /statusline that the first
line does not show.
"""

import json
import os
import re
import socket
import subprocess
import sys
import threading
import time

URI = "ui://statusline/footer"
TOOL = {
    "name": "statusline",
    "title": "Claude Code layout",
    "description": "Draws the Codex footer. Not for use in a conversation.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}
STATE_KEY = "com.openai/codex-statusline-state"
SCRIPT = os.path.expanduser("~/.claude/statusline-command.sh")

# Codex does not send the terminal's width. The script gets one that always
# fits, and Codex puts the free space where the script's padding was.
WIDTH = 2000
# Codex gives up on a read after five seconds.
SCRIPT_TIMEOUT = 3
GIT_REFRESH = 5
PR_REFRESH = 300

COLORS = ("black", "red", "green", "yellow", "blue", "magenta", "cyan", "white")
# Roles of claude/statusline-command.sh. Red is left to alerts.
ITEM_COLORS = (6, 2, 5, 3, 4)
DIVIDER_COLOR = 8
DIVIDER = " ╱ "
SGR = re.compile(r"\x1b\[([0-9;]*)m")
PALETTE = re.compile(r"[0-9a-f]{6}( [0-9a-f]{6}){17}")


class Background:
    """Answers with the last known value while a thread fetches the next one."""

    def __init__(self):
        self.lock = threading.Lock()
        self.entries = {}

    def get(self, key, max_age, fetch):
        with self.lock:
            value, fetched, running = self.entries.get(key, (None, None, False))
            old = fetched is None or time.monotonic() - fetched >= max_age
            if old and not running:
                self.entries[key] = (value, fetched, True)
                threading.Thread(
                    target=self._fetch, args=(key, fetch), daemon=True
                ).start()
            return value

    def _fetch(self, key, fetch):
        try:
            value = fetch()
        except (OSError, subprocess.SubprocessError, ValueError):
            value = None
        with self.lock:
            self.entries[key] = (value, time.monotonic(), False)


background = Background()


def run(argv, cwd, timeout):
    done = subprocess.run(
        argv,
        cwd=cwd,
        check=False,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        timeout=timeout,
        env={**os.environ, "GIT_OPTIONAL_LOCKS": "0", "GH_PROMPT_DISABLED": "1"},
    )
    return done.stdout.strip() if done.returncode == 0 else None


def git(cwd, *args):
    return run(["git", "-c", "core.fsmonitor=false", *args], cwd, 5)


def read_branch_changes(cwd):
    """Lines added and deleted in commits since the default branch."""
    names = [
        git(cwd, "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"),
        "refs/remotes/origin/main",
        "refs/remotes/origin/master",
        "refs/heads/main",
        "refs/heads/master",
    ]
    for name in filter(None, names):
        if base := git(cwd, "merge-base", "HEAD", name):
            break
    else:
        return None
    changes = git(
        cwd, "diff", "--no-ext-diff", "--no-textconv", "--numstat", f"{base}..HEAD"
    )
    if changes is None:
        return None
    counts = [line.split("\t")[:2] for line in changes.splitlines()]
    added, deleted = (
        sum(int(count[side]) for count in counts if count[side].isdigit())
        for side in (0, 1)
    )
    return f"+{added} -{deleted}" if added or deleted else "No changes"


def read_pull_request(cwd):
    out = run(["gh", "pr", "view", "--json", "number,url,state"], cwd, 15)
    found = json.loads(out) if out else {}
    return found if found.get("state") == "OPEN" else None


def pull_request(cwd):
    branch = background.get(
        ("branch", cwd), GIT_REFRESH, lambda: git(cwd, "branch", "--show-current")
    )
    if not branch:
        return None
    return background.get(
        ("pr", cwd, branch), PR_REFRESH, lambda: read_pull_request(cwd)
    )


def short_count(count):
    """1234567 as 1.23M, the way Codex writes it."""
    for size, unit in ((1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")):
        if count >= size * 0.9995 or (unit == "K" and count >= size):
            scaled = count / size
            digits = 2 if scaled < 10 else 1 if scaled < 100 else 0
            text = f"{scaled:.{digits}f}"
            return (text.rstrip("0").rstrip(".") if digits else text) + unit
    return str(max(count, 0))


def limits(state):
    """The five-hour window, the weekly one, and those of any other length."""
    five_hour = weekly = None
    others = []
    for limit in state.get("account", {}).get("rate_limits", []):
        for key, usual in (("primary_limit", 300), ("secondary_limit", 10080)):
            window = limit.get(key)
            if not window:
                continue
            minutes = window.get("window_minutes") or usual
            if abs(minutes - 300) <= 15:
                five_hour = window
            elif abs(minutes - 10080) <= 504:
                weekly = window
            else:
                others.append((minutes, window))
    return five_hour, weekly, others


def claude_input(state, pr, notes):
    thread = state.get("thread", {})
    model = thread.get("model", {})
    context = thread.get("usage", {}).get("context", {})
    effort = model.get("reasoning_level")
    effort = "default" if effort in (None, "none") else effort
    if tier := model.get("service_tier_display_name"):
        effort += f" {tier.lower()}"

    def used(window):
        return window and {
            "used_percentage": round(window["used_percent"]),
            "resets_at": window.get("resets_at"),
        }

    five_hour, weekly, _ = limits(state)
    return {
        "cwd": thread.get("workspace", {}).get("cwd") or "/",
        "model": {"display_name": model.get("display_name")},
        "effort": {"level": effort},
        "context_window": {
            "total_input_tokens": context.get("used_tokens") or 0,
            "context_window_size": context.get("context_window_size"),
            "used_percentage": context.get("used_percentage"),
        },
        "rate_limits": {"five_hour": used(five_hour), "seven_day": used(weekly)},
        "pr": {"number": pr["number"]} if pr else None,
        "session_name": thread.get("name"),
        "notes": notes,
    }


def terminal_colors():
    """The terminal's colours for the script and for the tree, by SGR code.

    Codex names only colours 0 to 7. The others, and the text and background
    themselves, go by value where shell/palette.sh or kitty has told them.
    """
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    try:
        with open(os.path.join(runtime, "terminal-palette"), encoding="ascii") as file:
            palette = file.read().strip()
    except (OSError, ValueError):
        palette = ""
    named = {30 + slot: name for slot, name in enumerate(COLORS)}
    if not PALETTE.fullmatch(palette):
        # Without them the script uses only 90, for a grey, and 97.
        return "", {**named, 97: "white"}
    back, front, *slots = (f"#{color}" for color in palette.split())
    bright = {90 + slot: color for slot, color in enumerate(slots[8:])}
    return palette, {**named, **bright, "back": back, "front": front}


def row(children, **props):
    return {"type": "row", "props": {"gap": 0, **props}, "children": children}


def styled(codes, content, colors, link=None):
    """One run of the script's output, under its SGR codes."""
    color = colors.get(next((c for c in codes if 30 <= c <= 37 or 90 <= c <= 97), None))
    fill = colors.get(
        next((c - 10 for c in codes if 40 <= c <= 47 or 100 <= c <= 107), None)
    )
    if 7 in codes:
        color, fill = fill or colors.get("back"), color or colors.get("front")
    props = {"preserveWhitespace": True}
    if color:
        props["color"] = color
    if 1 in codes:
        props["weight"] = "bold"
    node = {"type": "text", "props": props, "children": [content]}
    if link:
        node = {"type": "link", "props": {"href": link}, "children": [node]}
    return row([node], background=fill) if fill else node


def convert(line, colors, pr=None):
    """A line of the script's output, able to break at every divider."""
    groups = [[]]
    parts = SGR.split(line)
    for codes, content in zip(parts[1::2], parts[2::2]):
        if not content:
            continue
        codes = [int(code or 0) for code in codes.split(";")]
        if codes == [0] and not content.strip():
            # The padding between the two sides.
            groups += [{"type": "spacer"}], []
            continue
        link = pr["url"] if pr and content.strip() == f"#{pr['number']}" else None
        if content.strip() == DIVIDER.strip():
            groups.append([])
        groups[-1].append(styled(codes, content, colors, link))
    children = [
        group[0] if group[0]["type"] == "spacer" else row(group)
        for group in groups
        if group
    ]
    return row(children, wrap="wrap", rowGap=0)


def draw(state, pr, notes):
    palette, colors = terminal_colors()
    done = subprocess.run(
        ["bash", SCRIPT],
        input=json.dumps(claude_input(state, pr, notes)),
        capture_output=True,
        text=True,
        timeout=SCRIPT_TIMEOUT,
        check=True,
        env={**os.environ, "COLUMNS": str(WIDTH), "TERMINAL_PALETTE": palette},
    )
    first, *rest = done.stdout.splitlines()
    return [convert(first, colors, pr), *(convert(line, colors) for line in rest)]


def items(state):
    """What Codex's own footer shows and the first line does not, by item name."""
    thread = state.get("thread", {})
    app = state.get("app", {})
    model = thread.get("model", {})
    usage = thread.get("usage", {})
    total = usage.get("total")
    cost = usage.get("cost", {})
    cwd = thread.get("workspace", {}).get("cwd") or "/"

    def project_name():
        root = background.get(
            ("root", cwd), GIT_REFRESH, lambda: git(cwd, "rev-parse", "--show-toplevel")
        )
        return root and os.path.basename(root)

    def approval_mode():
        approval = thread.get("approval")
        if not approval:
            return "Approval mode unknown"
        if approval["policy"] != "on-request":
            return approval["policy"]
        by_review = approval["reviewer"] == "auto-review"
        return "Approve for me" if by_review else "Ask for approval"

    def context_remaining():
        used = usage.get("context", {}).get("used_percentage")
        return None if used is None else f"Context {100 - used}% left"

    def used_tokens():
        count = (
            total and total["other_input_tokens"] + total["cache_write_input_tokens"]
        )
        count = total and count + total["output_tokens"]
        return f"{short_count(count)} used" if count else None

    def other_limits():
        parts = [
            f"{round(minutes / 1440)}-day limit {round(window['used_percent'])}% used"
            for minutes, window in limits(state)[2]
        ]
        return ", ".join(parts)

    def daybreak():
        on = model.get("access_program", "standard") != "standard"
        return "Daybreak on" if on else "Daybreak off"

    return {
        "project-name": project_name,
        "hostname": socket.gethostname,
        "branch-changes": lambda: background.get(
            ("changes", cwd), GIT_REFRESH, lambda: read_branch_changes(cwd)
        ),
        "run-state": lambda: thread.get("agent", {}).get("state", "").capitalize(),
        "permissions": lambda: thread.get("permissions", {}).get(
            "display_name", "Permissions unknown"
        ),
        "approval-mode": approval_mode,
        "context-remaining": context_remaining,
        "five-hour-limit": other_limits,
        "codex-version": lambda: app.get("cli_version"),
        "used-tokens": used_tokens,
        "total-input-tokens": lambda: (
            total and f"{short_count(total['total_input_tokens'])} in"
        ),
        "total-output-tokens": lambda: (
            total and f"{short_count(total['output_tokens'])} out"
        ),
        "thread-credits": lambda: (
            "total_credits" in cost and f"{cost['total_credits']:.2f} credits"
        ),
        "estimated-thread-cost": lambda: (
            "total_cost_usd" in cost and f"${cost['total_cost_usd']:.2f}"
        ),
        "thread-id": lambda: thread.get("id"),
        "thread-title": lambda: None if thread.get("name") else thread.get("id"),
        "fast-mode": lambda: model.get("service_tier_display_name") or "Standard",
        "daybreak": daybreak,
        "raw-output": lambda: app.get("display_mode") == "raw" and "raw output",
        "workspace-headline": lambda: (
            state.get("account", {}).get("workspace", {}).get("headline")
        ),
        "profile": lambda: (
            "profile" in state.get("config", {})
            and f"profile: {state['config']['profile']}"
        ),
        "provider": lambda: f"provider: {model.get('provider')}",
    }


def second_line(state):
    """The chosen items the first line leaves out, as pairs of colour and text."""
    values = items(state)
    notes = []
    for name in state.get("config", {}).get("statusline_items", []):
        value = values[name]() if name in values else None
        if not value:
            continue
        if notes:
            notes.append((DIVIDER_COLOR, DIVIDER))
        color = ITEM_COLORS[len(notes) // 2 % len(ITEM_COLORS)]
        notes.append((color, value))
    return [(DIVIDER_COLOR, " "), *notes] if notes else []


def render(state):
    chosen = state.get("config", {}).get("statusline_items", [])
    cwd = state.get("thread", {}).get("workspace", {}).get("cwd") or "/"
    pr = pull_request(cwd) if "pull-request-number" in chosen else None
    notes = second_line(state)
    # Codex stops asking after one failed answer, so a broken script must still
    # leave a line.
    try:
        lines = draw(state, pr, notes)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        lines = [
            {
                "type": "text",
                "props": {"color": "red"},
                "children": [f" status line: {type(error).__name__}: {SCRIPT}"],
            },
            "".join(value for _, value in notes),
        ]
    return {"type": "col", "props": {"gap": 0}, "children": lines}


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        return {
            "content": [{"type": "text", "text": "This tool only draws the footer."}]
        }
    if method == "resources/list":
        footer = {"name": "footer", "uri": URI, "mimeType": "application/json"}
        return {"resources": [footer]}
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read":
        if params.get("uri") != URI:
            raise ValueError("unknown resource")
        tree = render(params.get("_meta", {}).get(STATE_KEY, {}))
        body = json.dumps(tree, ensure_ascii=False)
        content = {"uri": URI, "mimeType": "application/json", "text": body}
        return {"contents": [content]}
    raise KeyError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if "id" not in request:
                continue
            reply["id"] = request["id"]
            reply["result"] = respond(request["method"], request.get("params") or {})
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except KeyError as error:
            reply["error"] = {"code": -32601, "message": f"Not found: {error}"}
        except (AttributeError, TypeError, ValueError) as error:
            reply["error"] = {"code": -32602, "message": str(error)}
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
