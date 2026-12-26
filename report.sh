# shellcheck shell=bash
# How install.sh, packages.sh and bootstrap.sh report. Sourced, never run. After
# systemd's boot log: a step ends in one line that begins with its status, and its
# details follow, indented. A step that failed is never reported as anything else.
#
#   OK      done, or already so        TODO    left for the user to do
#   WARN    done, but look at it       SKIP    not done, and nothing needs it
#   FAILED  not done (on stderr)       INFO    neither good nor bad

# Colour only for a terminal, and never when NO_COLOR asks for none. The words and
# signs stay, so the report says the same without it.
# shellcheck disable=SC2034 # the scripts that source this use the rest
if [[ -t 1 && -z ${NO_COLOR:-} && ${TERM:-dumb} != dumb ]]; then
    REPORT_LIVE=1
    RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BLUE=$'\e[34m' CYAN=$'\e[36m'
    BOLD=$'\e[1m' DIM=$'\e[2m' RESET=$'\e[0m'
else
    REPORT_LIVE=0
    RED='' GREEN='' YELLOW='' BLUE='' CYAN='' BOLD='' DIM='' RESET=''
fi
WARNINGS=0

# $1 the colour, $2 the status in six columns, $3 the step, $4 what to say of it.
report() {
    ((REPORT_LIVE)) && printf '\r\e[K'
    printf '[%s%s%s] %s%s%s%s\n' "$BOLD$1" "$2" "$RESET" "$BOLD" "$3" "$RESET" "${4:+  $4}"
}
ok() { report "$GREEN" "  OK  " "$1" "$DIM${2:-}$RESET"; }
info() { report "$BLUE" " INFO " "$1" "$DIM${2:-}$RESET"; }
skip() { report "$CYAN" " SKIP " "$1" "${2:-}"; }
todo() { report "$YELLOW" " TODO " "$1" "${2:-}"; }
warn() {
    WARNINGS=$((WARNINGS + 1))
    report "$YELLOW" " WARN " "$1" "${2:-}"
}
failed() { report "$RED" "FAILED" "$1" "${2:-}" >&2; }

# Lines under a step, each as it is, so that a command can be copied.
details() {
    local line
    for line in "$@"; do printf '         %s\n' "$line"; done
}

# What is being done, until the step's own line takes its place.
working() {
    ((REPORT_LIVE)) && printf '\r\e[K[%s ···· %s] %s' "$DIM" "$RESET" "$1"
    return 0
}

title() { printf '%s%s%s  %s%s%s\n\n' "$BOLD$CYAN" "$1" "$RESET" "$DIM" "$2" "$RESET"; }
