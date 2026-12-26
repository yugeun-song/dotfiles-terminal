#!/usr/bin/env bash
# Looks for what must not be in a public repository: this user's account, host, home
# and mail address, which are asked of the machine and not written here, and the
# usual shapes of keys. Covers each file git would add, and the commits that are not
# pushed yet, since a value removed again is still in them. Prints only where a
# find is, never the find.
#   tests/private.sh [DIRECTORY]
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)

# Prints "place: what" for each find below $1.
finds() {
    python3 -I - "$1" "$(id -un)" "$(uname -n)" "${HOME%/}" <<'EOF'
import re, subprocess, sys

root, user, host, home = sys.argv[1:]


def git(*arguments):
    return subprocess.run(["git", "-C", root, *arguments], capture_output=True).stdout.decode(errors="replace")


# Names that say nothing about anyone, as in a container.
COMMON = {"root", "user", "test", "tester", "admin", "runner", "ubuntu", "debian", "fedora", "localhost", "archlinux"}
word = lambda text: r"(?<![\w-])" + re.escape(text) + r"(?![\w-])"
shapes = {
    "a private key": r"-----BEGIN [A-Z ]*PRIVATE KEY",
    "an API key": r"\bsk-(ant-|proj-)?[\w-]{20,}|\bAIza[\w-]{35}|\bAKIA[0-9A-Z]{16}\b",
    "a GitHub token": r"\bgh[pousr]_\w{30,}|\bgithub_pat_\w{20,}",
    "a Slack token": r"\bxox[abprs]-[\w-]{10,}",
    "a web token": r"\beyJ[\w-]{10,}\.eyJ[\w-]{10,}",
    "a password in an address": r"://(?!user:pw@)[\w.%+-]+:[^/\s@\"'$<{]+@",
}
for what, name in (("the account name", user), ("the host name", host)):
    if len(name) > 3 and name.lower() not in COMMON:
        shapes[what] = word(name)
if home.count("/") > 1 and home.rsplit("/", 1)[1] not in COMMON:
    shapes["the home directory"] = word(home)
if mail := git("config", "user.email").strip():
    if not mail.endswith((".example.com", "@example.com", "noreply.github.com")):
        shapes["the mail address"] = re.escape(mail)
shapes = {what: re.compile(shape) for what, shape in shapes.items()}


def search(place, text):
    for number, line in enumerate(text.splitlines(), 1):
        for what, shape in shapes.items():
            if shape.search(line):
                print(f"{place(number)}: {what}")


for name in filter(None, git("ls-files", "-coz", "--exclude-standard").split("\0")):
    search(lambda number: "a file name", name)
    try:
        with open(f"{root}/{name}", "rb") as file:
            search(lambda number: f"{name}:{number}", file.read().decode(errors="replace"))
    except OSError:
        pass  # deleted, or a link to nowhere
for commit in git("rev-list", "@{upstream}..HEAD").split():
    search(lambda number: f"commit {commit[:9]}", git("show", "--format=%B", commit))
EOF
}

# It must find what is planted, or its silence means nothing.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-private.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
git init -q "$WORK"
git -C "$WORK" config user.email "someone@mail.test"
printf 'a\nkey = sk-ant-%s\n' "$(printf 'x%.0s' {1..30})" >"$WORK/key"
echo "write to someone@mail.test" >"$WORK/mail"
printf '%s%s\n' '-----BEGIN OPENSSH PRIV' 'ATE KEY-----' >"$WORK/ssh"
echo "https://me:hunter""2@host/" >"$WORK/address"
got=$(finds "$WORK" | grep -v 'account\|host name\|home' | sort | tr '\n' ';')
want="address:1: a password in an address;key:2: an API key;mail:1: the mail address;ssh:1: a private key;"
if [[ $got != "$want" ]]; then
    echo "FAIL  private: planted values were not found: got [$got]"
    exit 1
fi

root=$(git -C "${1:-$REPO}" rev-parse --show-toplevel 2>/dev/null) || {
    echo "SKIP  private: not a git checkout"
    exit 0
}
found=$(finds "$root")
if [[ -n $found ]]; then
    echo "FAIL  private: these must not be published"
    printf '      %s\n' "${found//$'\n'/$'\n      '}"
    exit 1
fi
echo "PASS  private: nothing of this machine or user, and no key"
