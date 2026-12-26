#!/usr/bin/env bash
# Feeds claude/statusline-command.sh the JSON Claude Code sends and checks what
# it prints, on a temporary HOME and a repository of its own. Then does the same
# for agy/statusline-command.sh with the JSON Antigravity CLI sends, and for
# codex/statusline.py with the requests Codex sends.

set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if ! command -v jq >/dev/null 2>&1; then
    echo "SKIP  status line: jq is not installed"
    exit 0
fi
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-statusline.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

passed=0
failed=0
is() {
    if [[ $2 == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  status line: %s: got [%s], want [%s]\n' "$1" "$2" "$3"
    fi
}

# $1 is the terminal width, $2 the JSON. Colours, dividers and icons go and runs of
# spaces become one, so the cases below compare plain text.
raw() {
    env -i HOME="$WORK" XDG_RUNTIME_DIR="$WORK" TERMINAL_PALETTE="${palette:-}" KITTY_PID="${window_of:-}" \
        KITTY_WINDOW_ID="${window:-}" PATH="$PATH" LANG=C.UTF-8 COLUMNS="$1" GIT_CONFIG_NOSYSTEM=1 \
        bash "$REPO/claude/statusline-command.sh" <<<"$2" 2>/dev/null
}
uncoloured() { raw "$@" | sed $'s/\e\\[[0-9;]*m//g'; }
plain() {
    uncoloured "$@" | python3 -I -c 'import re, sys
text = sys.stdin.buffer.read().decode()
text = re.sub("[╱\ue000-\uf8ff\U000f0000-\U000fffff]", " ", text)
print("\n".join(" ".join(line.split()) for line in text.splitlines()))'
}
in_repo() { git -C "$WORK/repo" -c user.name=test -c user.email=test@test -c commit.gpgsign=false "$@"; }

now=$(date +%s)
# Half a minute past each mark, so a slow run still prints the same time.
input=$(jq -n --arg dir "$WORK/repo" --argjson now "$now" '{
    workspace: {current_dir: $dir}, model: {display_name: "Opus"}, effort: {level: "high"}, fast_mode: true,
    context_window: {total_input_tokens: 350000, context_window_size: 1000000},
    rate_limits: {five_hour: {used_percentage: 23.5, resets_at: ($now + 7830)},
                  seven_day: {used_percentage: 84, resets_at: ($now + 183630)}}}')

git init -q -b main "$WORK/repo"
echo 1 >"$WORK/repo/a"
echo 1 >"$WORK/repo/b"
in_repo add .
in_repo commit -qm initial
usage="context 35% used, 350k of 1M tokens"
usage+=" 5-hour limit 23% used, resets in 2h 10m weekly limit 84% used, resets in 2d 3h effort high fast"
background_of_git() { raw 200 "$input" | LC_ALL=C grep -oP '\e\[0;1;\K4\d(?=;\d+m \xee\x82\xa0)'; }
is "a clean repository" "$(plain 200 "$input")" "Opus main ~/repo $usage"
is "the line fills the width" "$(uncoloured 200 "$input" | python3 -I -c \
    'import sys; print(len(sys.stdin.buffer.read().decode().rstrip("\n")))')" 196
is "a clean repository is green" "$(background_of_git)" 42
echo 1 >"$WORK/repo/new file"
is "untracked files leave it green" "$(background_of_git)" 42
echo 2 >"$WORK/repo/a"
in_repo stash -q
echo 3 >"$WORK/repo/a"
echo 2 >"$WORK/repo/b"
in_repo add b
is "changes turn it to the third colour" "$(background_of_git)" 43
is "stash, staged, unstaged, untracked" "$(plain 200 "$input")" "Opus main 1 1 1 1 ~/repo $usage"
named=$(jq '.session_name = "상태 줄 꾸미기"' <<<"$input")
is "the session name" "$(plain 240 "$named")" "Opus main 1 1 1 1 ~/repo 상태 줄 꾸미기 $usage"
# Six Hangul syllables take two columns each, so six characters fewer fill the line.
is "a Korean name counts two columns a syllable" "$(uncoloured 240 "$named" | python3 -I -c \
    'import sys; print(len(sys.stdin.buffer.read().decode().rstrip("\n")))')" 230
long=$(jq '.session_name = "a name much longer than the forty columns it gets"' <<<"$input")
is "a long session name is cut" "$(plain 260 "$long" | grep -o 'a name.*…')" "a name much longer than the forty colum…"
is "two lines where one is too narrow" "$(plain 160 "$input")" "Opus main 1 1 1 1 ~/repo
$usage"
is "no details where they do not fit" "$(plain 80 "$input" | sed -n 2p)" \
    "context 35% 5-hour limit 23% weekly limit 84% effort high fast"
is "before the first response" "$(plain 120 '{"cwd":"/","model":{"display_name":"Opus"}}')" "Opus /"
is "no control character from a directory name" \
    "$(raw 120 '{"cwd":"/x\u001b]0;title\u0007"}' | tr -cd '\a')$(plain 120 '{"cwd":"/x\u001b]0;title\u0007"}')" "/x]0;title"
is "only use past the threshold is red" \
    "$(raw 200 "$input" | LC_ALL=C grep -oP '\[0;1;31m[^\e]*?\K\d+%')" "84%"
is "only the ends and the git state are filled" \
    "$(raw 200 "$input" | LC_ALL=C grep -oP '\[0;1;4\d;\d+m (\S+ )?\K(Opus|main|context|5-hour|weekly|effort)' | tr '\n' ' ')" "Opus main effort "
is "every part has a colour of its own" "$(raw 240 "$named" | LC_ALL=C grep -oP '\[0;3\d(?=m[^\e]*(~|상태|context|5-hour|weekly))' |
    tr -d '[' | tr '\n' ' ')" "0;35 0;36 0;34 0;32 0;33 "
# Colours come from the terminal: background, foreground, 0 to 15. Blue is light
# here, so white on it cannot be read.
palette="000000 ffffff 000000 cc0000 00cc00 cccc00 66ccff cc66cc 000033 cccccc 666666 ff0000 00ff00 ffff00 0000ff ff00ff 000044 ffffff"
dark_blue=${palette/66ccff/0000cc}
dark_blue=${dark_blue/0000ff/6688ff}
role_of() { raw 240 "$named" | grep -oP "\e\[0;\K\d+(?=m $1)"; }
is "text on a fill is what shows up on it" "$(raw 240 "$named" | grep -oP '\e\[0;1;44;\K\d+')" 30
is "a role without a colour that can be read borrows a free one" "$(role_of 상태)" 95
is "a dark colour gives way to its bright twin" \
    "$(palette=$dark_blue && role_of context)" 94
# kitty's file for the window is newer than what the tool started with.
echo "$dark_blue" >"$WORK/terminal-palette-1-2"
is "kitty's colours of the moment come first" "$(window_of=1 window=2 role_of context)" 94
is "another window's do not count" "$(window_of=1 window=3 role_of context)" 34
is "a damaged palette is as good as none" "$(palette=${dark_blue/6688ff/xyz} && role_of context)" 34

# The promises of docs/status-line-colors.md on palettes made to break them.
palettes() {
    python3 -I - <<'EOF'
import random

def row(*colors):
    print(*colors)

grey = lambda v: f"{v:02x}" * 3
row("f5f5dc", "3c3836", *["f5f5dc"] * 16)  # beige on beige
row("f5f5dc", "3c3836", *["f5e6c8", "eeddbb"] * 8)
row("000000", "ffffff", *["000000"] * 8, *["ffffff"] * 8)
row("101010", "e0e0e0", *map(grey, range(0, 256, 17)))  # no hue at all
row("ffffff", "000000", *map(grey, range(0, 256, 17)))
row("002b36", "839496", *["cc3344"] * 7, "eeeeee", "002b36", *["cc3344"] * 7)  # one hue, hidden grey
random.seed(1)
for _ in range(60):
    dark = random.random() < 0.6
    ends = [f"{random.randrange(48):02x}{random.randrange(48):02x}{random.randrange(48):02x}",
            f"{random.randrange(200, 256):02x}{random.randrange(200, 256):02x}{random.randrange(200, 256):02x}"]
    row(*(ends if dark else ends[::-1]), *(f"{random.randrange(1 << 24):06x}" for _ in range(16)))
EOF
}
# Prints what is wrong with the line on standard input: text under a contrast of
# 2.75 (the script estimates, and aims at 2.9), and roles that look the same.
broken() {
    python3 -I -c '
import re, sys
back, front, *slots = sys.argv[1].split()
def light(color):
    parts = [int(color[i : i + 2], 16) / 255 for i in (0, 2, 4)]
    parts = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in parts]
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
def contrast(a, b):
    low, high = sorted((light(a), light(b)))
    return (high + 0.05) / (low + 0.05)
looks = {}
for codes, text in re.findall(r"\x1b\[([\d;]*)m([^\x1b]*)", sys.stdin.read()):
    ink, fill, codes = front, back, [int(code or 0) for code in codes.split(";")]
    for code in codes:
        if 30 <= code <= 37: ink = slots[code - 30]
        elif 90 <= code <= 97: ink = slots[code - 82]
        elif 40 <= code <= 47: fill = slots[code - 40]
        elif 100 <= code <= 107: fill = slots[code - 92]
    if 7 in codes: ink, fill = fill, ink
    text = text.strip(" \n\ue0b0\ue0b1\ue0b2")
    if text and contrast(ink, fill) < 2.75: print("unreadable:", text)
    if text: looks[text.split()[0]] = codes
if looks["84%"] in (looks["23%"], looks["35%"]): print("the alert does not stand out")
' "$1"
}
while read -r palette; do
    is "readable on $palette" "$(raw 240 "$named" | broken "$palette")" ""
done < <(palettes)
palette=
is "only the 16 colours" "$(raw 200 "$input" | grep -cE '[34]8;[25];')" 0
in_repo checkout -qb other
in_repo commit -qam other
in_repo checkout -q main
echo 4 >"$WORK/repo/a"
in_repo commit -qam main
in_repo merge -q other >/dev/null 2>&1
is "a conflict is on red" "$(background_of_git)" 41
raw 120 'not json' >/dev/null
is "input that is not JSON fails" "$?" 1

mkdir "$WORK/.claude"
cp "$REPO"/claude/*.sh "$WORK/.claude/"
# The same two filters as above, on the agy script.
raw() {
    env -i HOME="$WORK" XDG_RUNTIME_DIR="$WORK" TERMINAL_PALETTE="${palette:-}" PATH="$PATH" LANG=C.UTF-8 bash "$REPO/agy/statusline-command.sh" \
        <<<"$(jq --argjson width "$1" '.terminal_width = $width' <<<"$2")" 2>/dev/null
}
agy=$(jq -n --argjson now "$now" '{
    cwd: "/", workspace: {current_dir: "/"}, cycle_mode: "auto", conversation_title: "a title",
    model: {id: "gemini-4-neon-medium", display_name: "Gemini Neon (Medium)", effort: "medium"},
    context_window: {total_input_tokens: 350000, context_window_size: 1000000},
    quota: {"gemini-5h": {remaining_fraction: 0.93, reset_time: ($now + 7830 | todate)},
            "gemini-weekly": {remaining_fraction: 0.16, reset_time: ($now + 183630 | todate)},
            "3p-5h": {remaining_fraction: 1}, "3p-weekly": {remaining_fraction: 0.5}}}')
usage="context 35% used, 350k of 1M tokens 5-hour limit 7% used, resets in 2h 10m"
usage+=" weekly limit 84% used, resets in 2d 3h effort medium"
is "agy: the line and the mode" "$(plain 200 "$agy")" "Gemini Neon / a title $usage
⏵⏵ auto mode on (shift+tab to cycle)"
is "agy: two columns stay free at each side" "$(uncoloured 200 "$agy" | python3 -I -c \
    'import sys; line = sys.stdin.buffer.read().decode().split("\n")[0]; print(len(line), line[:3] == "   ")')" "198 True"
is "agy: a model from another maker has its own limits" \
    "$(plain 200 "$(jq '.model = {id: "claude-opus-5-5-high", display_name: "Claude Opus 5.5 (High)", effort: "high"}' <<<"$agy")" | sed -n 1p)" \
    "Claude Opus 5.5 / a title context 35% used, 350k of 1M tokens 5-hour limit 0% weekly limit 50% effort high"
is "agy: before a model and the limits are known" \
    "$(plain 120 '{"cwd":"/","model":null,"context_window":{"context_window_size":0}}')" "/"
HOME=$WORK bash "$REPO/agy/statusline-command.sh" <<<'not json' >/dev/null 2>&1
is "agy: input that is not JSON fails" "$?" 1

# Codex: a repository of its own, asked twice, because the git items are
# fetched behind the first answer. The tree is printed as plain text.
in_repo reset -q --hard main
in_repo checkout -qb feature
echo 5 >"$WORK/repo/a"
in_repo commit -qam feature
codex() {
    HOME=$WORK XDG_RUNTIME_DIR=$WORK python3 -I - "$REPO/codex/statusline.py" "$1" <<'EOF'
import json, re, subprocess, sys, time

server = subprocess.Popen(["python3", "-I", sys.argv[1]], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def ask(method, **params):
    print(json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}), file=server.stdin, flush=True)
    return json.loads(server.stdout.readline())["result"]


def plain(node):
    if node is None or isinstance(node, str):
        return node or ""
    end = "\n" if node["type"] == "col" else ""
    return " " if node["type"] == "spacer" else end.join(map(plain, node["children"]))


uri = ask("tools/list")["tools"][0]["_meta"]["openai/ui"]["entrypoints"][0]["resourceUri"]
for wait in (1, 0):
    meta = {"com.openai/codex-statusline-state": json.loads(sys.argv[2])}
    tree = json.loads(ask("resources/read", uri=uri, _meta=meta)["contents"][0]["text"])
    time.sleep(wait)
server.stdin.close()
text = re.sub("[╱\ue000-\uf8ff\U000f0000-\U000fffff]", " ", plain(tree))
print("\n".join(" ".join(line.split()) for line in text.splitlines()))
EOF
}
state=$(jq -n --arg dir "$WORK/repo" --argjson now "$now" '{
    account: {rate_limits: [{limit_id: "codex", primary_limit: {used_percent: 7, window_minutes: 300, resets_at: ($now + 7830)},
        secondary_limit: {used_percent: 84, window_minutes: 10080, resets_at: ($now + 183630)}}]},
    app: {cli_version: "1.0", display_mode: "standard"},
    config: {statusline_items: ["model", "project-name", "permissions", "used-tokens", "branch-changes", "run-state", "context-remaining", "weekly-limit"]},
    thread: {id: "id", name: "a title", agent: {state: "ready"}, workspace: {cwd: $dir},
        model: {display_name: "GPT", provider: "openai", reasoning_level: "high"}, permissions: {display_name: "Workspace"},
        usage: {context: {context_window_size: 1000000, used_tokens: 350000, used_percentage: 34},
            total: {total_input_tokens: 9000, cache_read_input_tokens: 8000, cache_write_input_tokens: 0, other_input_tokens: 1000, output_tokens: 234}}}}')
usage="context 34% used, 350k of 1M tokens 5-hour limit 7% used, resets in 2h 10m"
usage+=" weekly limit 84% used, resets in 2d 3h effort high"
is "codex: the line and the items it does not show" "$(codex "$state")" "GPT feature 1 1 ~/repo a title $usage
repo Workspace 1.23K used +1 -1 Ready Context 66% left"
is "codex: before a thread has any state" "$(codex '{}')" "/ effort default"
rm "$WORK/.claude/statusline-command.sh"
is "codex: a missing script still leaves both lines" "$(codex "$state" | sed 's/: .*//')" "status line
repo Workspace 1.23K used +1 -1 Ready Context 66% left"

# shell/palette.sh, on a terminal that answers in small pieces, and on one that
# only gives its type.
cat >"$WORK/terminal.py" <<'EOF'
import os, pty, select, sys, time

pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], [sys.argv[1], "-c", '. "$0/shell/palette.sh"; with_terminal_palette sh -c "echo; echo got \\$TERMINAL_PALETTE"', sys.argv[2]])
colors = [(11, "0f111b"), (10, "ecf0c1"), *((f"4;{n}", f"{n * 0x101010:06x}") for n in range(16))]
known = [f"\x1b]{code};rgb:{c[:2] * 2}/{c[2:4] * 2}/{c[4:] * 2}\x1b\\" for code, c in colors]
answer = ("".join(known) if sys.argv[3] == "all" else "") + "\x1b[?62;c"
out = b""
while select.select([fd], [], [], 5)[0]:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    out += data
    if b"\x1b[c" in out and answer:
        for start in range(0, len(answer), 37):
            os.write(fd, answer[start : start + 37].encode())
            time.sleep(0.002)
        answer = ""
print(out.decode().split("got", 1)[-1].strip())
EOF
want="0f111b ecf0c1"
for n in {0..15}; do want+=$(printf ' %06x' $((n * 0x101010))); done
for shell in bash zsh; do
    command -v "$shell" >/dev/null 2>&1 || continue
    is "$shell: the terminal's colours reach the tool" \
        "$(XDG_RUNTIME_DIR=$WORK python3 -I "$WORK/terminal.py" "$shell" "$REPO" all)" "$want"
    is "$shell: and the file" "$(cat "$WORK/terminal-palette")" "$want"
    is "$shell: a terminal that does not tell leaves none" \
        "$(XDG_RUNTIME_DIR=$WORK python3 -I "$WORK/terminal.py" "$shell" "$REPO" none)$(cat "$WORK/terminal-palette" 2>/dev/null)" ""
done

# kitty/palette_watcher.py, with stand-ins for kitty's own objects.
rm -f "$WORK"/terminal-palette*
is "kitty: each window's colours, and those of the one in use" "$(
    XDG_RUNTIME_DIR=$WORK python3 -I - "$REPO" <<'EOF'
import os, sys, types
from types import SimpleNamespace as Thing

timers = []
module = types.ModuleType("kitty.fast_data_types")
module.add_timer = lambda call, delay, repeats: timers.append(call)
window_module = types.ModuleType("kitty.window")
window_module.Watchers = type("Watchers", (), {"__annotations__": {"on_tab_bar_dirty": list}})
sys.modules.update({"kitty": types.ModuleType("kitty"), "kitty.fast_data_types": module, "kitty.window": window_module})
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(sys.argv[1], "kitty"))
import palette_watcher as watcher


def window(number, back):
    profile = Thing(default_bg=back, default_fg=0xFFFFFF, as_color=lambda code: code >> 8)
    return Thing(id=number, screen=Thing(color_profile=profile), child=Thing(child_fd=number))


def read(name):
    try:
        with open(os.path.join(os.environ["XDG_RUNTIME_DIR"], name)) as file:
            return file.read().split()[0]
    except OSError:
        return "none"


windows = [window(1, 0x111111), window(2, 0x222222)]
boss = Thing(all_windows=windows, active_window=windows[1])
for _ in range(3):
    watcher.on_tab_bar_dirty(boss, windows[0], {})
print(len(timers), end=" ")
timers.pop()(None)
mine = f"terminal-palette-{os.getpid()}-"
print(read(mine + "1"), read(mine + "2"), read("terminal-palette"), end=" ")
with open(watcher.prefix, "w") as file:
    file.write("another kitty's")
watcher.on_focus_change(boss, windows[1], {"focused": True})
timers.pop()(None)
print(read("terminal-palette"), end=" ")
signalled = []
os.tcgetpgrp, os.killpg = lambda fd: fd, lambda group, number: signalled.append(group)
windows[1].screen.color_profile.default_bg = 0x333333
watcher.on_tab_bar_dirty(boss, windows[1], {})
timers.pop()(None)
print(signalled, read(mine + "2"), end=" ")
watcher.on_close(boss, windows[0], {})
print(read(mine + "1"), read(mine + "2"))
os.unlink(os.path.join(os.environ["XDG_RUNTIME_DIR"], mine + "2"))
EOF
)" "1 111111 222222 222222 222222 [2] 333333 none 333333"

if ((failed)); then exit 1; fi
echo "PASS  status line: $passed cases"
