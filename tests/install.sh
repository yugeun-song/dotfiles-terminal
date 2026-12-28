#!/usr/bin/env bash
# Runs install.sh against a temporary HOME. Nothing reaches the real one: each
# case gets its own HOME, a copy of this checkout as its own repository (so a
# case can commit a change and the installer's git checks see it), stand-ins
# for systemctl, gdb and fc-list, and DOTFILES_OS_RELEASE and DOTFILES_ROOT_EL
# pointing at files of its own. Conflict prompts are answered through a pty.
# Output is plain (NO_COLOR) unless a case asks for colour.
# shellcheck disable=SC2016 # the stand-ins expand their own variables

set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-test.XXXXXX")
trap 'chmod -R u+w -- "$WORK" 2>/dev/null; rm -rf -- "$WORK"' EXIT

passed=0
failed=0
pass() { passed=$((passed + 1)); }
fail() {
    failed=$((failed + 1))
    printf 'FAIL  install: %s\n' "$*"
}
is() { if [[ $2 == "$3" ]]; then pass; else fail "$1: got [$2], want [$3]"; fi; }
has() {
    if grep -qF -- "$3" <<<"$2"; then
        pass
    else
        fail "$1: no [$3] in:"
        printf '%s\n' "$2" | sed 's/^/      /'
    fi
}
lacks() {
    if grep -qF -- "$3" <<<"$2"; then
        fail "$1: unexpected [$3] in:"
        printf '%s\n' "$2" | sed 's/^/      /'
    else
        pass
    fi
}
same() { if cmp -s -- "$2" "$3"; then pass; else fail "$1: $2 differs from $3"; fi; }
differs() { if cmp -s -- "$2" "$3"; then fail "$1: $2 equals $3"; else pass; fi; }

# PATHs without kitty, nvim, and cmp (minimal images of Fedora lack it), for the
# missing-premise cases.
mkdir -p "$WORK/nokitty" "$WORK/nonvim" "$WORK/nocmp"
for f in /usr/bin/* /bin/*; do
    [[ ${f##*/} == kitty ]] || ln -sfn "$f" "$WORK/nokitty/${f##*/}"
    [[ ${f##*/} == nvim ]] || ln -sfn "$f" "$WORK/nonvim/${f##*/}"
    [[ ${f##*/} == cmp ]] || ln -sfn "$f" "$WORK/nocmp/${f##*/}"
done

# Answers prompts on a pty: each answer is sent when the next prompt appears.
cat >"$WORK/answer.py" <<'EOF'
import os, pty, select, sys, time
answers, cmd = sys.argv[1], sys.argv[2:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(cmd[0], cmd)
out, sent, deadline = b"", 0, time.time() + 60
prompt = b"[a] all, this and every later conflict: "
while time.time() < deadline:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            data = os.read(fd, 65536)
        except OSError:
            break
        if not data:
            break
        out += data
        while sent < min(out.count(prompt), len(answers)):
            os.write(fd, answers[sent].encode() + b"\n")
            sent += 1
else:
    os.kill(pid, 9)
_, status = os.waitpid(pid, 0)
sys.stdout.write(out.decode("utf-8", "replace").replace("\r\n", "\n"))
sys.exit(os.waitstatus_to_exitcode(status))
EOF

# One case: $T holds home/, repo/ and the stand-ins.
setup() {
    T=$(mktemp -d "$WORK/case.XXXXXX")
    mkdir -p "$T/home" "$T/bin" "$T/repo"
    (cd "$REPO" && git ls-files -z --cached --others --exclude-standard | xargs -0 cp -a --parents -t "$T/repo")
    git -C "$T/repo" init -q
    git -C "$T/repo" add -A
    git -C "$T/repo" -c user.name=test -c user.email=test@test commit -qm initial
    mkdir -p "$T/home/.oh-my-zsh/custom/themes/powerlevel10k" \
        "$T/home/.oh-my-zsh/custom/plugins/zsh-autosuggestions" \
        "$T/home/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting"
    : >"$T/home/.oh-my-zsh/oh-my-zsh.sh"
    printf 'NAME="Arch Linux"\nPRETTY_NAME="Arch Linux"\nID=arch\n' >"$T/os-release"
    cp -a "$T/repo/bin/el" "$T/root-el"
    : >"$T/session-env"
    printf '#!/bin/sh\n[ "$1 $2" = "--user show-environment" ] && cat "%s"\nexit 0\n' "$T/session-env" >"$T/bin/systemctl"
    printf '#!/bin/sh\necho "   * user-specific init file: $HOME/.gdbinit"\n' >"$T/bin/gdb"
    printf '#!/bin/sh\nprintf "CaskaydiaCove Nerd Font Mono\\nPretendard\\n"\n' >"$T/bin/fc-list"
    # The premise needs kitty, which a machine without a screen may lack.
    command -v kitty >/dev/null 2>&1 || printf '#!/bin/sh\necho "kitty 0.40.0"\n' >"$T/bin/kitty"
    chmod +x "$T/bin/"*
    TPATH=$T/bin:/usr/bin:/bin
}

# The installer with a clean environment; extra NAME=value pairs before "--".
installer() {
    local -a extra=()
    while (($#)) && [[ $1 != -- ]]; do
        extra+=("$1")
        shift
    done
    shift
    env -i HOME="$T/home" PATH="$TPATH" LANG=C.UTF-8 TMPDIR="$T" NO_COLOR=1 GIT_CONFIG_NOSYSTEM=1 \
        DOTFILES_OS_RELEASE="$T/os-release" DOTFILES_ROOT_EL="$T/root-el" "${extra[@]}" "$@"
}
run() {
    out=$(installer -- setsid -w bash "$T/repo/install.sh" "$@" </dev/null 2>&1)
    code=$?
}
run_with() {
    local -a e=()
    while [[ $1 != -- ]]; do
        e+=("$1")
        shift
    done
    shift
    out=$(installer "${e[@]}" -- setsid -w bash "$T/repo/install.sh" "$@" </dev/null 2>&1)
    code=$?
}
answer() {
    local a=$1
    shift
    out=$(installer -- python3 -I "$WORK/answer.py" "$a" bash "$T/repo/install.sh" "$@" 2>&1)
    code=$?
}
# On a pty and without NO_COLOR, as a terminal would run it.
coloured() {
    out=$(env -i HOME="$T/home" PATH="$TPATH" LANG=C.UTF-8 TMPDIR="$T" TERM=xterm GIT_CONFIG_NOSYSTEM=1 \
        DOTFILES_OS_RELEASE="$T/os-release" DOTFILES_ROOT_EL="$T/root-el" \
        python3 -I "$WORK/answer.py" "" bash "$T/repo/install.sh" "$@" 2>&1)
    code=$?
}
esc=$'\e['
plain() { if [[ $2 != *"$esc"* ]]; then pass; else fail "$1: an escape sequence in plain output"; fi; }
commit() { git -C "$T/repo" add -A && git -C "$T/repo" -c user.name=test -c user.email=test@test commit -qm "$1"; }
tree() { (cd "$T/home" && find . -printf '%p %s %T@\n' | LC_ALL=C sort); }
entries() { find "$T/home" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | tr '\n' ' '; }

# ---- usage ----
setup
run --bogus
is "an unknown argument" "$code" 2
has "an unknown argument prints usage" "$out" "usage: ./install.sh"
run --help
is "--help" "$code" 0
run --check --force
is "--check with --force" "$code" 2
is "usage errors write nothing" "$(entries)" ".oh-my-zsh "

# ---- fresh install, then a no-op ----
setup
printf '#!/bin/sh\necho "Ghostty 1.4.0"\n' >"$T/bin/ghostty"
chmod +x "$T/bin/ghostty"
run
is "fresh install" "$code" 0
has "fresh install installs zshrc" "$out" "         + ~/.zshrc"
has "fresh install names the premise" "$out" "[  OK  ] premise  Arch Linux (arch family), zsh"
has "fresh install ends in place" "$out" "[  OK  ] install  everything is in place"
plain "plain output without a terminal" "$out"
same "zshrc content" "$T/home/.zshrc" "$T/repo/zsh/zshrc"
same "Ghostty profile" "$T/home/.config/ghostty/config.ghostty" "$T/repo/ghostty/config.ghostty"
same "Ghostty trail" "$T/home/.config/ghostty/cursor-trail.glsl" "$T/repo/ghostty/cursor-trail.glsl"
same "caps-lock goes under XDG_CONFIG_HOME's default" "$T/home/.config/zsh/caps-lock.zsh" "$T/repo/zsh/config/caps-lock.zsh"
if [[ -x $T/home/.local/bin/el ]]; then pass; else fail "el is executable"; fi
if [[ -x $T/home/.local/bin/cnum ]]; then pass; else fail "cnum is executable"; fi
if [[ -s $T/home/.local/state/dotfiles-terminal/installed ]]; then pass; else fail "the manifest is written"; fi
has "the git include is in the temporary HOME" "$(cat "$T/home/.gitconfig")" "path = $T/repo/git/gitconfig"
has "the gdb block" "$(cat "$T/home/.gdbinit")" "source $T/home/.config/gdb/presets.py"
if command -v rdoc >/dev/null 2>&1 && command -v ri >/dev/null 2>&1; then
    # shellcheck disable=SC2088 # the installer prints the ~ itself
    has "fresh install files the irb documentation" "$out" "the irb helpers' documentation in ~/.local/share/rdoc"
    has "ri finds a helper" "$(installer -- ri --no-pager hex 2>&1)" "hex(value, *options) -> number"
    has "ri finds a type" "$(installer -- ri --no-pager u16 2>&1)" "(uint16_t)value"
    has "ri finds the typed integer" "$(installer -- ri --no-pager IrbHelpers::Int 2>&1)" "Promotion"
    is "only the helpers are documented" "$(find "$T/home/.local/share/rdoc" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')" IrbHelpers
fi
before=$(tree)
run
is "re-run" "$code" 0
has "re-run installs nothing" "$out" "everything is in place (0 written,"
# shellcheck disable=SC2088 # the installer prints the ~ itself
has "an unchanged directory is one line" "$out" "~/.config/kitty  6 unchanged"
is "re-run touches nothing" "$(tree | grep -v '/dotfiles-terminal/lock ')" "$(grep -v '/dotfiles-terminal/lock ' <<<"$before")"
run --check
is "--check when current" "$code" 0
has "--check says current" "$out" "everything installed is current"
echo 'font-size = 12' >>"$T/home/.config/ghostty/config.ghostty"
run --check
has "a local Ghostty edit is a conflict" "$out" "conflict: config.ghostty"
setup
printf '#!/bin/sh\necho "Ghostty 1.3.0"\n' >"$T/bin/ghostty"
chmod +x "$T/bin/ghostty"
run
has "an older Ghostty is skipped" "$out" "Ghostty 1.3.0: skipped"
if [[ -e $T/home/.config/ghostty ]]; then fail "unsupported Ghostty got a profile"; else pass; fi

# ---- conflicts ----
setup
run
printf '# added by another tool\nexport FOO=1\n' >>"$T/home/.zshrc"
before=$(tree)
run --check
is "--check with a conflict" "$code" 1
has "--check names the conflict" "$out" "! conflict: ~/.zshrc"
is "--check writes nothing" "$(tree)" "$before"

answer y
is "conflict answered y" "$code" 0
has "the conflict header" "$out" "[ TODO ] conflict  ~/.zshrc: not what this repository installed"
has "the installed side of the diff" "$out" "--- ~/.zshrc (installed)"
has "the repository side of the diff" "$out" "+++ zsh/zshrc (repository)"
has "removed lines carry their number" "$out" "│ -export FOO=1"
has "the prompt" "$out" "Overwrite ~/.zshrc? [y] yes  [n] no, keep it and stop  [a] all, this and every later conflict:"
has "y marks the overwrite" "$out" "+ ~/.zshrc (overwritten after a conflict)"
plain "plain output on a pty with NO_COLOR" "$out"
same "y overwrites" "$T/home/.zshrc" "$T/repo/zsh/zshrc"

printf 'export FOO=1\n' >>"$T/home/.zshrc"
printf 'export BAR=1\n' >>"$T/home/.bashrc"
answer n
is "conflict answered n" "$code" 1
has "n stops there" "$out" "[FAILED] stopped  kept ~/.zshrc as it is"
has "n lists what was not done" "$out" "written before the stop; not done:"
has "the rest is listed" "$out" "         ~/.bashrc"
differs "n keeps the file" "$T/home/.zshrc" "$T/repo/zsh/zshrc"
differs "n reaches nothing after it" "$T/home/.bashrc" "$T/repo/bash/bashrc"

answer a
is "conflict answered a" "$code" 0
is "a asks once" "$(grep -c 'every later conflict:' <<<"$out")" 1
has "a forces the rest" "$out" "+ ~/.bashrc (overwritten after a conflict)"
same "a overwrites the first" "$T/home/.zshrc" "$T/repo/zsh/zshrc"
same "a overwrites the second" "$T/home/.bashrc" "$T/repo/bash/bashrc"

printf 'export FOO=1\n' >>"$T/home/.zshrc"
run
is "no terminal" "$code" 1
has "no terminal says what to do" "$out" "rerun in a terminal to choose, or with --force"
differs "no terminal keeps the file" "$T/home/.zshrc" "$T/repo/zsh/zshrc"
run --force
is "--force" "$code" 0
has "--force names what it overwrote" "$out" "+ ~/.zshrc (overwritten after a conflict)"
same "--force overwrites" "$T/home/.zshrc" "$T/repo/zsh/zshrc"

# An existing file that was there before any install is a conflict too.
setup
mkdir -p "$T/home/.config/tmux"
printf 'set -g status off\n' >"$T/home/.config/tmux/tmux.conf"
run
is "a file from before the first install" "$code" 1
has "a file from before the first install is a conflict" "$out" "[ TODO ] conflict  ~/.config/tmux/tmux.conf"

# ---- what counts as ours ----
setup
run
printf '\n# local change, not committed\n' >>"$T/repo/zsh/zshrc"
run
is "an uncommitted edit installs" "$code" 0
printf '# another uncommitted change\n' >>"$T/repo/zsh/zshrc"
run
is "the next uncommitted edit is not a conflict" "$code" 0
lacks "the manifest knows the uncommitted install" "$out" "not what this repository installed"
git -C "$T/repo" checkout -q -- zsh/zshrc
printf 'alias x=y\n' >>"$T/repo/zsh/zshrc"
commit "change zshrc"
run --check
is "--check after a commit" "$code" 1
has "--check calls it behind" "$out" "behind ~/.zshrc"
ln -sf "$T/repo/bash/bashrc" "$T/home/.bashrc"
run
is "a link from an older install" "$code" 0
if [[ -f $T/home/.bashrc && ! -L $T/home/.bashrc ]]; then pass; else fail "the old link became a file"; fi

# ---- prune ----
setup
run
printf 'include x\n' >"$T/home/.config/kitty/current-theme.conf"
git -C "$T/repo" rm -q kitty/scroll_mark.py
commit "drop scroll_mark"
run --check
is "--check sees the stale file" "$code" 1
has "--check calls it stale" "$out" "! stale scroll_mark.py"
run
is "prune" "$code" 0
if [[ ! -e $T/home/.config/kitty/scroll_mark.py ]]; then pass; else fail "a dropped file is removed"; fi
if [[ -e $T/home/.config/kitty/current-theme.conf ]]; then pass; else fail "a file the repository never had stays"; fi
has "and it is pointed out" "$out" "left current-theme.conf: not from this repository"
has "the removal is listed" "$out" "         - scroll_mark.py"
printf '# mine\n' >>"$T/home/.config/kitty/search.py"
git -C "$T/repo" rm -q kitty/search.py
commit "drop search"
answer n
is "removing a changed file, answered n" "$code" 1
has "the removal prompt" "$out" "Remove ~/.config/kitty/search.py?"
has "the removal diff" "$out" "+++ /dev/null (removed from the repository)"
if [[ -e $T/home/.config/kitty/search.py ]]; then pass; else fail "n keeps the changed file"; fi
answer y
is "removing a changed file, answered y" "$code" 0
if [[ ! -e $T/home/.config/kitty/search.py ]]; then pass; else fail "y removes it"; fi

# ---- premise ----
setup
for fixture in "debian:debian:Debian GNU/Linux 13:" "ubuntu:debian:Ubuntu 24.04 LTS:debian" \
    "fedora:fedora:Fedora Linux 42:" "rhel:fedora:Red Hat Enterprise Linux 9.5:fedora" \
    "opensuse-tumbleweed:suse:openSUSE Tumbleweed:opensuse suse" "void:void:Void Linux:" \
    "gentoo:gentoo:Gentoo Linux:" "alpine:alpine:Alpine Linux v3.21:" "linuxmint:debian:Linux Mint 22:ubuntu debian"; do
    IFS=: read -r id family name like <<<"$fixture"
    printf 'ID=%s\nID_LIKE="%s"\nPRETTY_NAME="%s"\n' "$id" "$like" "$name" >"$T/os-release"
    run --check
    has "$id is recognised" "$out" "[  OK  ] premise  $name ($family family)"
done
is "recognising writes nothing" "$(entries)" ".oh-my-zsh "
printf 'ID=nixos\nPRETTY_NAME="NixOS 25.05"\n' >"$T/os-release"
run
is "an unknown distribution" "$code" 1
has "an unknown distribution says why" "$out" "NixOS 25.05 is not a distribution this repository recognises"
has "the premise failure heads the output" "$out" "[FAILED] premise  the premise is not met; nothing was written"
is "an unknown distribution writes nothing" "$(entries)" ".oh-my-zsh "
printf 'ID=endeavouros\nID_LIKE=arch\n' >"$T/os-release"
run
is "an Arch derivative" "$code" 0

setup
rm -f "$T/bin/kitty"
echo 6.6.87.2-microsoft-standard-WSL2 >"$T/kernel"
TPATH=$T/bin:$WORK/nokitty
run_with DOTFILES_KERNEL_RELEASE="$T/kernel" --
is "WSL needs no kitty" "$code" 0
if [[ -e $T/home/.config/fastfetch/config.jsonc ]]; then pass; else fail "Arch gets the configuration of its logo"; fi
has "WSL is named" "$out" "Arch Linux (arch family) in WSL, zsh"
if [[ -e $T/home/.config/kitty ]]; then fail "WSL gets no kitty.conf"; else pass; fi
setup
rm -f "$T/bin/kitty"
TPATH=$T/bin:$WORK/nokitty
run
is "kitty missing" "$code" 1
has "kitty missing says so" "$out" "kitty is not installed"
has "kitty missing names Arch's package" "$out" "install it: pacman -S kitty"
is "kitty missing writes nothing" "$(entries)" ".oh-my-zsh "

setup
TPATH=$T/bin:$WORK/nocmp
run
is "cmp missing writes nothing" "$code:$(entries)" "1:.oh-my-zsh "
has "cmp missing names its package" "$out" "install it: pacman -S diffutils"
setup
TPATH=$T/bin:$WORK/nonvim
printf 'ID=debian\nPRETTY_NAME="Debian GNU/Linux 13"\n' >"$T/os-release"
run
is "nvim missing on Debian" "$code" 1
has "nvim missing on Debian names apt" "$out" "install it: apt install neovim"
printf 'ID=fedora\nPRETTY_NAME="Fedora Linux 42"\n' >"$T/os-release"
run
has "nvim missing on Fedora names dnf" "$out" "install it: dnf install neovim"
printf 'ID=rocky\nID_LIKE="rhel centos fedora"\nPRETTY_NAME="Rocky Linux 9"\n' >"$T/os-release"
run
has "nvim missing on Rocky names dnf too" "$out" "install it: dnf install neovim"
printf 'ID=void\nPRETTY_NAME="Void Linux"\n' >"$T/os-release"
run
has "nvim missing on Void names xbps" "$out" "install it: xbps-install -S neovim"

setup
rm -rf -- "$T/home/.oh-my-zsh/custom/themes/powerlevel10k"
run
is "powerlevel10k missing" "$code" 1
has "powerlevel10k missing points at bootstrap" "$out" "run ./bootstrap.sh first"

setup
run_with ZDOTDIR="$T/home/.config/zsh" --
is "ZDOTDIR elsewhere" "$code" 1
has "ZDOTDIR says why" "$out" "so zsh would ignore ~/.zshrc"
is "ZDOTDIR writes nothing" "$(entries)" ".oh-my-zsh "

setup
run_with XDG_CONFIG_HOME="$T/xdg" --
is "XDG_CONFIG_HOME only in this shell" "$code" 1
has "the mismatch is named" "$out" "XDG_CONFIG_HOME differs between this shell and the systemd user manager"
printf 'XDG_CONFIG_HOME=%s\n' "$T/xdg" >"$T/session-env"
run_with XDG_CONFIG_HOME="$T/xdg" --
is "XDG_CONFIG_HOME in both" "$code" 0
if [[ -f $T/xdg/kitty/kitty.conf && -f $T/xdg/zsh/caps-lock.zsh ]]; then pass; else fail "files follow XDG_CONFIG_HOME"; fi

# ---- left undone, failures ----
setup
printf '#!/bin/sh\n' >"$T/root-el"
run
is "a stale root copy of el" "$code" 1
has "the sudo command is printed" "$out" "sudo install -m 0755 -o root -g root '$T/repo/bin/el' $T/root-el"

setup
run
printf '# change\n' >>"$T/repo/kitty/kitty.conf"
chmod 555 "$T/home/.config/kitty"
run
is "an unwritable directory" "$code" 1
has "the failed write is named" "$out" "[FAILED] stopped  could not write ~/.config/kitty/kitty.conf"
has "what remains is listed" "$out" "         ~/.zshrc"
chmod 755 "$T/home/.config/kitty"

# A step that fails lets the rest go on, and the run never ends as if it had worked.
setup
mkdir -p "$T/home/.claude"
echo '{broken' >"$T/home/.claude/settings.json"
run
is "settings that cannot be read" "$code" 1
has "the step is marked as failed" "$out" "[FAILED] AI tool settings  1 not done"
has "the end says so too" "$out" "[FAILED] install  1 not done"
lacks "and claims nothing" "$out" "everything is in place"
same "the rest is installed" "$T/home/.zshrc" "$T/repo/zsh/zshrc"
is "the broken file is left alone" "$(<"$T/home/.claude/settings.json")" '{broken'
setup
printf '#!/bin/sh\nexit 1\n' >"$T/bin/rdoc"
chmod +x "$T/bin/rdoc"
run
is "rdoc fails" "$code" 1
has "and is reported as failed" "$out" "[FAILED] gdb, git and irb  1 not done"
setup
mkdir -p "$T/home/.local/state/dotfiles-terminal/installed"
run
is "the record cannot be written" "$code" 1
has "and that is reported" "$out" "[FAILED] record"
setup
ln -s "$T/elsewhere" "$T/home/.gdbinit"
run
is "a gdbinit that is a link" "$code" 0
has "is something to look at" "$out" "[ WARN ] gdb, git and irb"
has "to the end" "$out" "[ WARN ] install  in place, but"

# ---- update ----
# A bare repository stands for the forge, and a second clone for another machine.
setup
branch=$(git -C "$T/repo" symbolic-ref --short HEAD)
git clone -q --bare "$T/repo" "$T/forge.git"
git -C "$T/repo" remote add origin "$T/forge.git"
git -C "$T/repo" fetch -q origin
git -C "$T/repo" branch -q -u "origin/$branch"
git clone -q "$T/forge.git" "$T/other"
publish() {
    echo "# $1" >>"$T/other/kitty/kitty.conf"
    git -C "$T/other" -c user.name=test -c user.email=test@test commit -qam "$1"
    git -C "$T/other" push -q
}
run
is "an install from a clone" "$code" 0
has "a first run installs" "$out" "dotfiles-terminal  installing into ~"
has "a clone that is current" "$out" "[  OK  ] repository  up to date at "
publish one
before=$(git -C "$T/repo" rev-parse HEAD)
run --offline
has "--offline installs what is here" "$out" "(0 written,"
is "--offline fetches nothing" "$(git -C "$T/repo" rev-parse HEAD '@{upstream}' | sort -u)" "$before"
run --check
is "--check fetches nothing" "$(git -C "$T/repo" rev-parse '@{upstream}')" "$before"
run
is "an update" "$code" 0
has "a later run updates" "$out" "dotfiles-terminal  updating ~"
has "the checkout is updated" "$out" "[  OK  ] repository  updated by 1 commits"
is "the newer file is installed" "$(tail -n 1 "$T/home/.config/kitty/kitty.conf")" "# one"
publish two
echo "# mine" >>"$T/repo/yazi/theme.toml"
run
is "changes made here" "$code" 0
has "stop the update" "$out" "[ INFO ] repository  not updated, because it has changes"
is "and stay" "$(tail -n 1 "$T/repo/yazi/theme.toml")" "# mine"
commit mine
run
is "a commit made here" "$code" 0
has "is a warning" "$out" "[ WARN ] repository  1 commits behind, with commits of its own"
has "to the end" "$out" "[ WARN ] install  in place, but"
git -C "$T/repo" remote set-url origin "$T/gone.git"
run
is "a forge that does not answer" "$code" 0
has "is said" "$out" "[ WARN ] repository  its upstream did not answer"

# ---- colour ----
setup
coloured
is "a coloured run" "$code" 0
has "colour on a terminal" "$out" "$esc"
has "the status is green" "$out" "$esc""32m  OK  "
has "the title is bold cyan" "$out" "$esc""1m$esc""36mdotfiles-terminal"
coloured --check
has "--check is coloured too" "$out" "check$esc""0m  $esc""2meverything installed is current"

# ---- fixes from the 2026-10-14 review ----
# A pwndbg source line inside a define runs with it and stays there; one at
# the top level moves into the presets block.
setup
mkdir -p "$T/home/pwndbg" && : >"$T/home/pwndbg/gdbinit.py"
printf 'define init-pwndbg\n  source %s/pwndbg/gdbinit.py\nend\nset pagination off\n' "$T/home" >"$T/home/.gdbinit"
run
is "a pwndbg line inside a define stays in it" "$(sed -n '/^define init-pwndbg$/,/^end$/p' "$T/home/.gdbinit")" \
    "$(printf 'define init-pwndbg\n  source %s/pwndbg/gdbinit.py\nend' "$T/home")"
lacks "and nothing says it moved" "$out" "its own pwndbg source line moved"
setup
mkdir -p "$T/home/pwndbg" && : >"$T/home/pwndbg/gdbinit.py"
printf 'source %s/pwndbg/gdbinit.py\nset pagination off\n' "$T/home" >"$T/home/.gdbinit"
run
lacks "a top-level pwndbg line moves" "$(sed -n '/<<< dotfiles-terminal gdb presets <<</,$p' "$T/home/.gdbinit")" "pwndbg/gdbinit.py"
has "and says so" "$out" "its own pwndbg source line moved into the block"

# Markers out of order or unclosed: the file stays as it is, with a note,
# not cut at the first marker.
setup
printf '# <<< dotfiles-terminal gdb presets <<<\nset history save on\n# >>> dotfiles-terminal gdb presets >>>\nset pagination off\n' >"$T/home/.gdbinit"
cp "$T/home/.gdbinit" "$T/gdbinit.before"
run
same "an end marker before its begin leaves the file" "$T/home/.gdbinit" "$T/gdbinit.before"
has "and says why" "$out" "marker out of order or unclosed, so it was left alone"
setup
printf '# ===== debug-max (managed) =====\nset a 1\n# ===== debug-max (managed) =====\nset b 2\n# ===== end debug-max =====\ndefine keep\nend\n' >"$T/home/.gdbinit"
cp "$T/home/.gdbinit" "$T/gdbinit.before"
run
same "a debug-max block opened twice leaves the file" "$T/home/.gdbinit" "$T/gdbinit.before"

# A checkout cloned under umask 002 installs nothing writable by others,
# and --check names an installed file that is.
setup
find "$T/repo" -path "$T/repo/.git" -prune -o -type f -exec chmod g+w {} +
run
is "nothing installed is writable by others" "$(find "$T/home" -path "$T/home/.oh-my-zsh" -prune -o -type f -perm /022 -print | wc -l)" 0
chmod g+w "$T/home/.zshrc"
run --check
has "--check: an installed file writable by others" "$out" "writable by others: ~/.zshrc"
run
is "an update takes the write bit back" "$(stat -c %a "$T/home/.zshrc")" 644

# An os-release whose last line has no newline.
setup
printf 'PRETTY_NAME="Arch Linux"\nID=arch' >"$T/os-release"
run --check
has "a last line without a newline is read" "$out" "[  OK  ] premise  Arch Linux (arch family)"

# show-environment quotes a value with a space as $'...'.
setup
printf "XDG_CONFIG_HOME=\$'%s'\n" "$T/home/my config" >"$T/session-env"
run_with XDG_CONFIG_HOME="$T/home/my config" -- --check
lacks "a quoted session value equal to this shell's is no mismatch" "$out" "XDG_CONFIG_HOME differs"

# ---- the debug helpers' old place ----
# A copy this repository wrote goes with its directory; one changed by hand
# stays, and is pointed out.
setup
mkdir -p "$T/home/.config/debug-max"
cp "$T/repo/shell/debug.sh" "$T/home/.config/debug-max/debug-max.sh"
run
has "the old copy goes" "$out" "- ~/.config/debug-max/debug-max.sh"
if [[ -e "$T/home/.config/debug-max" ]]; then fail "its empty directory stays"; else pass; fi
has "the shells read it from the shell directory" "$(cat "$T/home/.zshrc")" '/shell/debug.sh'
setup
mkdir -p "$T/home/.config/debug-max"
{
    cat "$T/repo/shell/debug.sh"
    echo 'alias mine=true'
} >"$T/home/.config/debug-max/debug-max.sh"
run
if [[ -e "$T/home/.config/debug-max/debug-max.sh" ]]; then pass; else fail "a changed copy is kept"; fi
# shellcheck disable=SC2088 # the installer prints the ~ itself
has "and pointed out" "$out" "~/.config/debug-max/debug-max.sh is no longer read by the shells"

# ---- the AI tool settings ----
# Added where the tool's file lacks them; what is there stays.
setup
mkdir -p "$T/home/.claude"
echo '{"model": "mine", "includeGitInstructions": false}' >"$T/home/.claude/settings.json"
run --check
has "--check counts the missing settings" "$out" "settings in ~/.claude/settings.json"
is "and adds none" "$(jq -r 'keys | length' "$T/home/.claude/settings.json")" 2
run
is "a value that is there stays" "$(jq -c '[.model, .includeGitInstructions]' "$T/home/.claude/settings.json")" '["mine",false]'
is "a missing one is added" "$(jq -r .statusLine.command "$T/home/.claude/settings.json")" "bash ~/.claude/statusline-command.sh"
has "the difference is named" "$out" "/.claude/settings.json keeps its own value of: model"
is "the previous file is kept" "$(cat "$T"/home/.claude/settings.json.bak-* | jq -r .model)" mine
is "a new file is private" "$(stat -c %a "$T/home/.gemini/antigravity-cli/settings.json")" 600
run
has "a second run adds nothing" "$out" "(0 written,"

if ((failed)); then
    echo "FAIL  install: $failed of $((passed + failed)) checks"
    exit 1
fi
echo "PASS  install: $passed checks"
