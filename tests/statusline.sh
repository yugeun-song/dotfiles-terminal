#!/usr/bin/env bash
# Feeds claude/statusline-command.sh the JSON Claude Code sends and checks what
# it prints, on a temporary HOME and a repository of its own.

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
    env -i HOME="$WORK" PATH="$PATH" LANG=C.UTF-8 COLUMNS="$1" GIT_CONFIG_NOSYSTEM=1 \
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

if ((failed)); then exit 1; fi
echo "PASS  status line: $passed cases"
