#!/usr/bin/env bash
# Asks each program installed here to read its configuration from this repository,
# on a temporary HOME. A distribution's version may be years older than the one the
# file was written for, and says then what it does not know.
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-configs.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

passed=0
failed=0
# $1 the program, $2 what it complained of.
quiet() {
    if [[ -z $2 ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  configs: %s: %s\n' "$1" "${2//$'\n'/; }"
    fi
}
have() {
    command -v "$1" >/dev/null 2>&1 && return 0
    echo "SKIP  configs: $1 is not installed"
    return 1
}
at_home() { env HOME="$WORK" XDG_CONFIG_HOME="$WORK/.config" XDG_RUNTIME_DIR="$WORK" LANG=C.UTF-8 TERM=xterm-256color timeout 20 "$@"; }

if have kitty; then
    quiet kitty "$(at_home kitty +runpy '
import sys
from kitty.config import load_config
bad = []
load_config(sys.argv[-1], accumulate_bad_lines=bad)
for line in bad: print(line.number, line.line, line.exception)' "$REPO/kitty/kitty.conf" 2>&1 |
        grep -v 'Ignoring unknown config key')" # an older kitty does without, silently
fi
profile=$REPO/ghostty/config.ghostty
if ! awk '
    FNR == NR { if ($2 == "=") config[$1] = substr($0, index($0, "=") + 2); next }
    $1 == "font_family" { expected["font-family"] = substr($0, 13) }
    $1 == "font_size" { expected["font-size"] = $2 + 0 }
    $1 == "symbol_map" { expected["font-codepoint-map"] = $2 "=" $3 }
    $1 == "modify_font" && $2 == "cell_width" { expected["adjust-cell-width"] = ($3 - 100) "%" }
    END {
        for (key in expected) if (config[key] != expected[key]) {
            print "FAIL  configs: Ghostty " key " differs from kitty"
            bad = 1
        }
        exit bad
    }' "$profile" "$REPO/kitty/kitty.conf"; then
    failed=$((failed + 1))
fi
if have ghostty; then
    version=$(at_home ghostty +version 2>&1)
    if [[ $version =~ ^Ghostty\ ([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 4))); then
        if out=$(at_home ghostty +validate-config --config-file="$profile" 2>&1); then
            quiet ghostty "$out"
        else
            quiet ghostty "${out:-validation failed}"
        fi
    else
        echo "SKIP  configs: Ghostty needs 1.4 or newer"
    fi
fi
if have tmux; then
    # The server reads the file as it starts, and reports only in its window.
    quiet tmux "$(at_home tmux -S "$WORK/tmux" -f /dev/null new-session -d 'sleep 20' \; source-file "$REPO/tmux/tmux.conf" 2>&1)"
    at_home tmux -S "$WORK/tmux" kill-server 2>/dev/null
fi
if have gdb; then
    quiet gdb "$(at_home gdb -nx -q -batch -ex "source $REPO/gdb/debug-max.gdb" -ex 'echo the-end' 2>&1 | sed 's/the-end$//')"
fi
if have fzf && have zsh; then
    # What zshrc gives fzf, without the rest of zshrc.
    options=$(sed -n "/^export FZF_DEFAULT_OPTS='/,/^'/p" "$REPO/zsh/zshrc")
    quiet fzf "$(at_home zsh -fc "$options"$'\n''print word | fzf --filter=word >/dev/null' 2>&1)"
fi
if have git; then quiet git "$(at_home git config --file "$REPO/git/gitconfig" --list 2>&1 >/dev/null)"; fi
if have fastfetch; then quiet fastfetch "$(at_home fastfetch --config "$REPO/fastfetch/config.jsonc" --pipe 2>&1 >/dev/null)"; fi
for shell in bash zsh; do
    have "$shell" || continue
    # shellcheck disable=SC2016 # the shell under test expands them
    quiet "$shell's shared files" "$(at_home "$shell" -c 'for f in "$0"/shell/*.sh; do . "$f" || echo "$f failed"; done' "$REPO" 2>&1)"
done

if ((failed)); then exit 1; fi
echo "PASS  configs: $passed programs read theirs"
