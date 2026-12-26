#!/usr/bin/env bash
# Runs bootstrap.sh on a temporary HOME with stand-ins for git's network, chsh and
# the account, and checks that it says what happened, above all when it failed.
# shellcheck disable=SC2016 # the stand-ins expand their own variables
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-bootstrap.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT
if ! ZSH=$(command -v zsh); then
    echo "SKIP  bootstrap: zsh is not installed"
    exit 0
fi

passed=0
failed=0
is() {
    if [[ $2 == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  bootstrap: %s: got [%s], want [%s]\n' "$1" "$2" "$3"
    fi
}
# The lines of the last run that hold $2.
says() { is "$1" "$(grep -cF -- "$2" <<<"$out")" 1; }

mkdir "$WORK/bin" "$WORK/home"
REAL_GIT=$(command -v git)
# Any address is the same local repository, except one that is unreachable.
git -c init.defaultBranch=main init -q "$WORK/origin"
in_origin() { git -C "$WORK/origin" -c user.name=test -c user.email=test@test -c commit.gpgsign=false "$@"; }
in_origin commit -q --allow-empty -m one
cat >"$WORK/bin/git" <<EOF
#!/usr/bin/env bash
args=()
for arg; do
    if [[ \$arg == https://* ]]; then
        if [[ -n \${UNREACHABLE:-} && \$arg == *"\$UNREACHABLE"* ]]; then
            echo "fatal: unable to access '\$arg'" >&2
            exit 128
        fi
        arg=file://$WORK/origin
    fi
    args+=("\$arg")
done
exec "$REAL_GIT" "\${args[@]}"
EOF
printf '#!/bin/sh\nexit 1\n' >"$WORK/bin/gh"
# Reads the login shell from a file, which chsh changes unless it is stubborn.
printf '#!/bin/sh\necho "me:x:1:1::/home/me:$(cat "%s/shell")"\n' "$WORK" >"$WORK/bin/getent"
printf '#!/bin/sh\n[ -e "%s/stubborn" ] || echo "$2" >"%s/shell"\n' "$WORK" "$WORK" >"$WORK/bin/chsh"
printf '#!/bin/sh\ncase $1 in -n | -v | -k) exit 0 ;; esac\nexec "$@"\n' >"$WORK/bin/sudo"
chmod +x "$WORK/bin/"*
echo /bin/sh >"$WORK/shell"

run() {
    out=$(env -i HOME="$WORK/home" USER=me PATH="$WORK/bin:$PATH" LANG=C.UTF-8 GIT_CONFIG_NOSYSTEM=1 "$@" \
        bash "$REPO/bootstrap.sh" </dev/null 2>&1)
    code=$?
}

if [[ $(PATH="$WORK/bin:$PATH" command -v chsh) != "$WORK/bin/chsh" ]]; then
    echo "FAIL  bootstrap: chsh is not its stand-in; no test was run"
    exit 1
fi
if grep -qxF "$ZSH" /etc/shells 2>/dev/null; then
    : >"$WORK/stubborn"
    run
    is "a login shell that did not change" "$code" 1
    says "is not believed" "[FAILED] login shell  not changed; it is still /bin/sh"
    says "and the end says so" "[FAILED] bootstrap  1 not done"
    rm "$WORK/stubborn"
    rm -rf "$WORK/home/.oh-my-zsh"
    run
    is "a first run" "$code" 0
    says "clones" "[  OK  ] powerlevel10k  cloned"
    says "names the missing identity" "[ TODO ] git identity"
    says "changes the login shell" "[  OK  ] login shell  /bin/sh -> "
    says "and is ready" "[  OK  ] bootstrap  ready"
    in_origin commit -q --allow-empty -m two
    run
    is "a second run" "$code:$(grep -c 'updated, .* to ' <<<"$out")" "0:4"
    run
    is "a third has nothing to do" "$code:$(grep -c 'up to date' <<<"$out")" "0:4"
    git -C "$WORK/home/.oh-my-zsh" -c user.name=test -c user.email=test@test commit -q --allow-empty -m mine
    in_origin commit -q --allow-empty -m three
    run
    is "a clone that cannot be updated" "$code" 0
    says "is a warning" "[ WARN ] oh-my-zsh  not updated; still at "
    says "that the end repeats" "[ WARN ] bootstrap  ready, but 1 not updated"
else
    echo "SKIP  bootstrap: /etc/shells does not list $ZSH"
fi
rm -rf "$WORK/home/.oh-my-zsh"
run UNREACHABLE=powerlevel10k
is "a clone that fails" "$code" 1
says "is reported" "[FAILED] powerlevel10k  not cloned"
says "with git's reason" "         fatal: unable to access"
is "and the others are there" "$(grep -c ' cloned$' <<<"$out")" 3
is "the end does not say ready" "$(grep -c '  ready' <<<"$out")" 0
is "no colour in a file" "$(grep -c $'\e' <<<"$out")" 0

if ((failed)); then exit 1; fi
echo "PASS  bootstrap: $passed checks"
