#!/usr/bin/env bash
# Changes the theme of a real kitty and checks that the status line's colours follow.
#   tests/kitty.sh                      kitty/palette_watcher.py, with a stand-in program
#   tests/kitty.sh claude agy codex     the status line of the real tools named
#
# kitty runs hidden, with its own configuration, cache and runtime directory, so the
# windows in use keep their theme. The tools are the installed ones with your login:
# nothing is sent to a model, and a tool that is not logged in or asks whether to
# trust this directory shows no line and fails. The themes come from kitty's cache.
# shellcheck disable=SC2016,SC2329 # the stand-in expands its own variables; within calls functions
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
THEMES=("Solarized Light" Kanagawa "Tokyo Night Day" "Gruvbox Light" "Solarized Dark" Monokai)
CACHE=${KITTY_CACHE_DIRECTORY:-${XDG_CACHE_HOME:-$HOME/.cache}/kitty}
skip() {
    echo "SKIP  kitty: $*"
    exit 0
}
for tool in kitty kitten jq python3; do
    command -v "$tool" >/dev/null 2>&1 || skip "$tool is not installed"
done
[[ -n ${WAYLAND_DISPLAY:-}${DISPLAY:-} ]] || skip "no display"
[[ -r $CACHE/kitty-themes.zip ]] || skip "no themes in its cache; run kitten themes once"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-kitty.XXXXXX")
pids=()
cleanup() {
    ((${#pids[@]})) && kill "${pids[@]}" 2>/dev/null
    wait 2>/dev/null
    rm -rf -- "$WORK"
}
trap cleanup EXIT

passed=0
failed=0
is() {
    if [[ $2 == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  kitty: %s: got [%s], want [%s]\n' "$1" "$2" "$3"
    fi
}

# Starts a kitty of its own in $dir that runs $2...; its process is $pid.
start() {
    local hidden=minimized
    dir=$WORK/$1
    shift
    mkdir "$dir" "$dir/run" "$dir/config" "$dir/cache"
    chmod 700 "$dir/run"
    cp "$REPO"/kitty/* "$dir/config/"
    cp "$CACHE/kitty-themes.zip" "$dir/cache/"
    printf '%s\n' 'allow_remote_control socket-only' 'remember_window_size no' 'initial_window_width 230c' \
        'initial_window_height 34c' 'font_size 8' 'confirm_os_window_close 0' >>"$dir/config/kitty.conf"
    # Where Wayland's socket is looked for.
    [[ ${WAYLAND_DISPLAY:-/} == /* ]] || ln -s "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" "$dir/run/"
    [[ $(kitty --help 2>/dev/null) == *hidden* ]] && hidden=hidden
    (
        cd "$REPO" || exit 1
        export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=${XDG_RUNTIME_DIR:-}/bus}
        export XDG_RUNTIME_DIR=$dir/run KITTY_CONFIG_DIRECTORY=$dir/config KITTY_CACHE_DIRECTORY=$dir/cache
        exec kitty --start-as="$hidden" --listen-on="unix:$dir/socket" "$@"
    ) >"$dir/log" 2>&1 &
    pid=$!
    pids+=("$pid")
}
control() { kitten @ --to "unix:$dir/socket" "$@"; }
# Waits up to $1 tenths of a second until the rest succeeds.
within() {
    local n=$1
    shift
    while ((n--)); do
        "$@" >/dev/null 2>&1 && return 0
        sleep 0.1
    done
    return 1
}
# Only this kitty reads its configuration again.
theme() {
    KITTY_CONFIG_DIRECTORY=$dir/config KITTY_CACHE_DIRECTORY=$dir/cache \
        kitten themes --cache-age=-1 --reload-in=none "$1" && kill -USR1 "$pid"
}
# The colours kitty itself says it has.
colors() {
    control get-colors | awk '{ c[$1] = substr($2, 2) }
        END { line = c["background"] " " c["foreground"]; for (i = 0; i < 16; i++) line = line " " c["color" i]; print line }'
}
file_of() { cat "$dir/run/terminal-palette-$pid-$1" 2>/dev/null; }
follows() { [[ -n $(file_of 1) && $(file_of 1) == "$(colors)" ]]; }
changed() { [[ $(colors) != "$before" ]]; }

watcher() {
    local theme signals
    : >"$WORK/signals"
    start watcher bash -c 'trap "echo >>\"\$0\"" WINCH; while :; do sleep 0.1; done' "$WORK/signals"
    if ! within 100 control ls; then
        is "kitty starts" "$(tail -n 1 "$dir/log")" ""
        return
    fi
    within 50 follows
    is "a new window's colours are there" "$(file_of 1)" "$(colors)"
    for theme in "${THEMES[@]}"; do
        before=$(colors)
        signals=$(wc -l <"$WORK/signals")
        theme "$theme"
        within 50 changed
        within 50 follows
        is "$theme: the file follows" "$(file_of 1)" "$(colors)"
        is "$theme: so do those of a tool without a window" "$(cat "$dir/run/terminal-palette")" "$(colors)"
        redrawn() { (($(wc -l <"$WORK/signals") > signals)); }
        within 20 redrawn
        is "$theme: the program is told to redraw" "$?" 0
    done
    control launch --type=tab sleep 60 >/dev/null
    within 50 test -e "$dir/run/terminal-palette-$pid-2"
    is "a second window has its own" "$?" 0
    control close-window --match id:2
    within 50 test ! -e "$dir/run/terminal-palette-$pid-2"
    is "which goes with it" "$?" 0
    is "kitty reports no error" "$(grep -c Traceback "$dir/log")" 0
}

# The last lines of the screen from the model's icon on. Claude Code's own second
# line is not ours.
line_of() {
    control get-text --ansi | python3 -I -c 'import sys
lines = sys.stdin.buffer.read().decode().split("\n")
found = [n for n, line in enumerate(lines) if "\U000f06a9" in line]
print("\n".join(lines[found[-1]:][:int(sys.argv[1])]) if found else "")' "$([[ $1 == claude ]] && echo 1 || echo 2)"
}
shows_line() { [[ -n $(line_of "$1") ]]; }
real() {
    local tool=$1 theme
    local -a command
    passed=0
    failed=0
    command=("$(command -v "$tool")")
    # Codex hands an MCP server only a few variables, and this is not one of them.
    [[ $tool == codex ]] && command+=(-c "mcp_servers.statusline.env.XDG_RUNTIME_DIR=\"$WORK/codex/run\"")
    start "$tool" "${command[@]}"
    if ! within 300 shows_line "$tool"; then
        is "$tool shows its status line" no yes
        return
    fi
    for theme in "${THEMES[@]}"; do
        before=$(colors)
        theme "$theme"
        within 50 changed
        # Longer than the slowest refresh, Claude Code's 2 seconds.
        sleep 3
        is "$tool, $theme" "$(line_of "$tool" | python3 "$REPO/tests/contrast.py" "$(colors)")" ""
    done
}

if (($# == 0)); then
    watcher
    ((failed)) && exit 1
    echo "PASS  kitty: $passed checks"
    exit 0
fi
status=0
jobs=()
for tool in "$@"; do
    case $tool in claude | agy | codex) ;; *)
        echo "usage: tests/kitty.sh [claude] [agy] [codex]" >&2
        exit 2
        ;;
    esac
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "SKIP  kitty: $tool is not installed"
        continue
    fi
    (
        pids=()
        trap '((${#pids[@]})) && kill "${pids[@]}" 2>/dev/null; wait' EXIT
        real "$tool"
        ((failed)) && exit 1
        echo "PASS  kitty: $tool, readable in $passed themes"
    ) &
    jobs+=("$!")
done
for job in "${jobs[@]}"; do wait "$job" || status=1; done
exit "$status"
