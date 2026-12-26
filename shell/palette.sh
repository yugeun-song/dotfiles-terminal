# Starts claude, codex and agy with the terminal's colours, from which their
# status lines (claude/statusline-command.sh) choose. kitty's own watcher
# (kitty/palette_watcher.py) also follows a theme that changes later, so a window
# it has written a file for is not asked. The terminal is asked here, before the
# program starts: later its answer would land in the program's input.
# TERMINAL_PALETTE holds the background, the foreground and colours 0 to 15 as
# RRGGBB. The file is for Codex, whose background server does not see this
# shell's environment.
# Sourced by zshrc and bashrc, never run.
# shellcheck shell=sh

terminal_palette() (
    saved=$(stty -g) || return 0
    trap 'stty "$saved"' EXIT
    trap 'exit 130' INT TERM
    # A read ends after 0.3 seconds without a byte.
    stty -echo -icanon min 0 time 3 || return 0
    query=$(printf '\033]11;?\007\033]10;?\007')
    slot=0
    while [ "$slot" -lt 16 ]; do
        query=$query$(printf '\033]4;%d;?\007' "$slot")
        slot=$((slot + 1))
    done
    # Every terminal answers the last question, its type, so the wait ends
    # there even when it knows none of the others.
    printf '%s\033[c' "$query" >/dev/tty
    answer=
    while part=$(dd bs=4096 count=1 2>/dev/null | tr '\033\007' '[\n*]' && printf .) && [ "$part" != . ]; do
        answer=$answer${part%.}
        case $answer in *'[?'*c*) break ;; esac
    done
    printf '%s\n' "$answer" | LC_ALL=C awk '
        function hex(channel) { return length(channel) == 1 ? channel channel : substr(channel, 1, 2) }
        match($0, /rgba?:[0-9A-Fa-f]+\/[0-9A-Fa-f]+\/[0-9A-Fa-f]+/) {
            split(substr($0, RSTART, RLENGTH), channel, /[:\/]/)
            split($0, field, ";")
            sub(/^.*\]/, "", field[1])
            name = field[1] == "4" ? field[2] : field[1] == "11" ? "back" : field[1] == "10" ? "front" : ""
            color[name] = tolower(hex(channel[2]) hex(channel[3]) hex(channel[4]))
        }
        END {
            line = color["back"] " " color["front"]
            for (slot = 0; slot < 16; slot++) line = line " " color[slot ""]
            if (line ~ /^[0-9a-f]+( [0-9a-f]+)*$/ && split(line, all, " ") == 18) print line
        }'
)

with_terminal_palette() {
    if [ -r "${XDG_RUNTIME_DIR:-}/terminal-palette-${KITTY_PID:-}-${KITTY_WINDOW_ID:-}" ]; then
        command "$@"
        return
    fi
    _palette=
    if [ -t 0 ] && [ -t 1 ]; then _palette=$(terminal_palette 2>/dev/null); fi
    if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ]; then
        if [ -n "$_palette" ]; then
            printf '%s\n' "$_palette" >"$XDG_RUNTIME_DIR/terminal-palette.$$" &&
                mv -f "$XDG_RUNTIME_DIR/terminal-palette.$$" "$XDG_RUNTIME_DIR/terminal-palette"
        elif [ -t 1 ]; then
            rm -f "$XDG_RUNTIME_DIR/terminal-palette"
        fi
    fi
    TERMINAL_PALETTE=$_palette command "$@"
}

claude() { with_terminal_palette claude "$@"; }
codex() { with_terminal_palette codex "$@"; }
agy() { with_terminal_palette agy "$@"; }
