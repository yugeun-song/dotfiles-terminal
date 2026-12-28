#!/usr/bin/env bash
# Checks that the AI tool settings here can be public, and that settings.py
# only adds to a file.

set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-settings.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

passed=0
failed=0
is() {
    if [[ $2 == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  settings: %s: got [%s], want [%s]\n' "$1" "$2" "$3"
    fi
}

# Prints what must not be in the files named: their keys and values, one by one.
forbidden() {
    python3 -I - "$@" <<'PY'
import json, re, sys

try:
    import tomllib
except ImportError:  # Python before 3.11; settings.py needs tomlkit anyway
    import tomlkit as tomllib

# What ai-global-config sets, and what belongs to one machine.
KEYS = re.compile(
    r"^(includeGitInstructions|permissions\.(defaultMode|allow)|agentMode|session\.permissions|allowNonWorkspaceAccess"
    r"|approval_policy|approvals_reviewer|sandbox_.*|projects|trustedWorkspaces|hooks|notice|autoMode"
    r"|extraKnownMarketplaces)(\.|$)"
    r"|(^|[._-])(env|headers?|api_?key|token|secret|password|email|account)s?(\.|$)", re.I)
VALUES = re.compile(
    r"/home/|/Users/|[A-Za-z]:\\|[\w.+-]+@[\w-]+\.\w{2,}|://[^/\s]*:[^/\s]*@|-----BEGIN"
    r"|\b(sk|pk|rk)-[\w-]{8}|\bgh[pousr]_|github_pat_|AIza|xox[abprs]-|\beyJ|\bAKIA|[A-Za-z0-9+/_]{40}")


def walk(value, path=()):
    if isinstance(value, dict):
        for key, inner in value.items():
            yield from walk(inner, (*path, key))
    elif isinstance(value, list):
        for inner in value:
            yield from walk(inner, path)
    else:
        yield ".".join(path), str(value)


for name in sys.argv[1:]:
    with open(name, "rb") as file:
        settings = tomllib.load(file) if name.endswith(".toml") else json.load(file)
    for key, value in walk(settings):
        if KEYS.search(key) or VALUES.search(value):
            print(key)
PY
}
is "nothing private in the settings here" \
    "$(forbidden "$REPO"/{claude/settings.json,agy/settings.json,codex/config.toml,opencode/cli.json} 2>&1)" ""
cat >"$WORK/bad.json" <<'EOF2'
{"permissions": {"defaultMode": "auto", "deny": ["Read(~/.netrc)"]}, "env": {"A": "b"}, "agentMode": "auto",
 "path": "/home/someone/x", "note": "sk-abcdefgh1234", "model": "opus"}
EOF2
is "the check finds what is private" "$(forbidden "$WORK/bad.json" | tr '\n' ' ')" \
    "permissions.defaultMode env.A agentMode path note "

merge() { python3 "$REPO/settings.py" "$@"; }
echo '{"model": "a", "statusLine": {"command": "x"}, "nested": {"one": 1}, "permissions": {"deny": ["p", "q"]}}' >"$WORK/ours.json"
echo '{"model": "mine", "statusLine": {"type": "", "command": ""}, "nested": {"two": 2}, "permissions": {"deny": ["z", "p"], "defaultMode": "auto"}}' >"$WORK/theirs.json"
chmod 640 "$WORK/theirs.json"
cp "$WORK/theirs.json" "$WORK/before.json"
is "--check names each key" "$(merge --check "$WORK"/{ours,theirs}.json | tr '\n' ' ')" \
    "~ model + statusLine + nested.one + permissions.deny: q "
is "and writes nothing" "$(cmp "$WORK"/{theirs,before}.json && echo same)" same
merge "$WORK"/{ours,theirs}.json >/dev/null
is "a merge only adds" "$(jq -cS . "$WORK/theirs.json")" \
    '{"model":"mine","nested":{"one":1,"two":2},"permissions":{"defaultMode":"auto","deny":["z","p","q"]},"statusLine":{"command":"x"}}'
is "the mode stays" "$(stat -c %a "$WORK/theirs.json")" 640
is "a second merge adds nothing" "$(merge "$WORK"/{ours,theirs}.json)" "~ model"
echo '{"plugins": ["mine"], "session": {"permissions": "prompt"}}' >"$WORK/cli.json"
merge "$REPO/opencode/cli.json" "$WORK/cli.json" >/dev/null
is "OpenCode's plugins are added to those there" "$(jq -c '[.plugins, .session]' "$WORK/cli.json")" \
    '[["mine","-opencode.sidebar.context"],{"permissions":"prompt"}]'
echo '{"statusLine": null, "model": "a", "nested": {"one": 1}, "permissions": {"deny": ["p", "q"]}}' >"$WORK/off.json"
is "a status line turned off stays off" "$(merge "$WORK"/{ours,off}.json)" "~ statusLine"
merge "$WORK/ours.json" "$WORK/new/file.json" >/dev/null
is "a new file is private" "$(stat -c %a "$WORK/new/file.json")" 600
echo '{broken' >"$WORK/broken.json"
merge "$WORK"/{ours,broken}.json >/dev/null 2>&1
is "a file that cannot be read fails" "$?" 1
is "and stays" "$(<"$WORK/broken.json")" '{broken'

if python3 -c 'import tomlkit' 2>/dev/null; then
    printf 'model = "a"\n[mcp_servers.s]\ncommand = "sh"\nargs = ["x"]\n[mcp_servers.new]\ncommand = "n"\n' >"$WORK/ours.toml"
    printf '# mine\nmodel = "m" # kept\n\n[mcp_servers.s]\nurl = "u"\n\n[projects."/x"]\ntrust_level = "trusted"\n' >"$WORK/theirs.toml"
    is "a server that exists stays whole" "$(merge "$WORK"/{ours,theirs}.toml | tr '\n' ' ')" "~ model ~ mcp_servers.s + mcp_servers.new "
    is "comments stay" "$(grep -c -e '^# mine$' -e '# kept$' "$WORK/theirs.toml")" 2
    is "the rest stays" "$(python3 -c 'import sys, tomlkit; d = tomlkit.load(open(sys.argv[1], "rb")).unwrap(); print(d["model"], d["mcp_servers"], d["projects"])' "$WORK/theirs.toml")" \
        "m {'s': {'url': 'u'}, 'new': {'command': 'n'}} {'/x': {'trust_level': 'trusted'}}"
else
    echo "SKIP  settings, TOML: tomlkit is not installed"
fi

if ((failed)); then exit 1; fi
echo "PASS  settings: $passed checks"
