#!/usr/bin/env bash
# Replays a first install on other distributions, each in a new container: what the
# README says to run, by an ordinary user, in a terminal. Then the shells it set up,
# and every check here (tests/run.sh), with kitty on a virtual display.
#   tests/distributions.sh [IMAGE...]     without one: the images below
#
# IMAGE+wsl replays it as in WSL: Microsoft's kernel release, Windows' directories on
# PATH, no kitty, no display and no runtime directory. It is a stand-in: Windows
# itself, its terminal and its clipboard are not there.
#
# Needs podman or docker and a network. It downloads a few hundred MB for each image
# and takes 5 to 15 minutes. The checkout is mounted read-only, nothing is written
# outside the containers but a log for each image, and the images stay.
# CONTAINER_PREFIX names the containers, CONTAINER_OPTIONS adds options for the engine.
set -uo pipefail

IMAGES=(archlinux:latest ubuntu:24.04 ubuntu:24.04+wsl debian:stable fedora:latest rockylinux/rockylinux:9 opensuse/tumbleweed:latest alpine:latest)
LIMIT=2400

# ---- inside a container, as root ----

prepare() {
    case " $ID ${ID_LIKE:-} " in
        *" debian "*)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -q && apt-get install -yq sudo python3 ca-certificates git xvfb libgl1-mesa-dri
            ;;
        # The image has busybox's less, which conflicts with man's.
        *suse*) zypper -n install --force-resolution less findutils gawk sudo python3 git-core xorg-x11-server-Xvfb Mesa-dri ;;
        *" fedora "*)
            dnf install -yq sudo python3 git && {
                [[ $ID == fedora ]] || dnf install -yq epel-release
            } && dnf install -yq xorg-x11-server-Xvfb mesa-dri-drivers
            ;;
        *" arch "*) pacman -Syu --noconfirm --needed sudo python git xorg-server-xvfb mesa ;;
        *" alpine "*)
            # install.sh only names what is missing here.
            apk add -q sudo shadow python3 git zsh kitty neovim coreutils diffutils findutils gawk grep sed util-linux \
                util-linux-misc less fzf tmux jq py3-tomlkit nodejs ruby ruby-irb ruby-rdoc luajit gdb man-db procps-ng \
                ncurses xvfb mesa-dri-gallium font-dejavu
            ;;
        *) return 1 ;;
    esac
}

# Runs a command on a terminal and says yes to each question of a package manager.
write_terminal() {
    cat >/tmp/terminal.py <<'EOF'
import os, pty, re, select, sys

QUESTION = re.compile(rb"(\[Y/n\]|\[y/N\]|\[y/n[^\]]*\]|\(y\):|Is this ok.*:|\(default=\d+\):|every later conflict:)\s*$")
STYLE = re.compile(rb"\x1b\[[0-9;?]*[a-zA-Z]|\x1b\(B")
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
tail = b""
while select.select([fd], [], [], 600)[0]:
    try:
        data = os.read(fd, 65536)
    except OSError:
        break
    os.write(1, data)
    tail = (tail + data)[-300:]
    if QUESTION.search(STYLE.sub(b"", tail)):
        # A choice between packages has a default of its own.
        os.write(fd, b"\n" if b"default=" in tail[-20:] else b"y\n")
        tail = b""
else:
    print("\nno output for 10 minutes")
    os.kill(pid, 9)
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]) & 255)
EOF
}

bad=0
# $1 the step, $2 whether it went well (0), $3 what to show of it when not.
step() {
    if (($2 == 0)); then
        echo "RESULT PASS $1"
    else
        bad=1
        echo "RESULT FAIL $1"
        [[ -n ${3:-} ]] && tail -n 25 "$3" | sed 's/^/RESULT       /'
    fi
}
as_user() { sudo -u tester -H env TERM=xterm-256color LANG=C.UTF-8 "${session[@]}" "$@"; }
in_checkout() { as_user bash -c 'cd ~/dotfiles && exec python3 /tmp/terminal.py "$@"' - "$@"; }
# Runs $2... in the checkout; its text goes to $log, its status to $code.
replay() {
    log=/tmp/$1.log
    shift
    in_checkout "$@" 2>&1 | tee /dev/stderr | tr -d '\r' | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' >"$log"
    code=${PIPESTATUS[0]}
}
session=()
holds() { grep -qF -- "$1" "$log"; }

inside() {
    local log code shell family=1 wsl=0
    [[ ${1:-} == wsl ]] && wsl=1
    # shellcheck source=/dev/null
    . /etc/os-release
    echo "RESULT NAME $PRETTY_NAME$( ((wsl)) && echo ', as in WSL')"
    [[ $ID == alpine ]] && family=0
    if ! prepare >/tmp/prepare.log 2>&1; then
        step "the image's own packages" 1 /tmp/prepare.log
        return 1
    fi
    write_terminal
    useradd -m -s /bin/bash tester
    echo 'tester ALL=(ALL) NOPASSWD: ALL' >/etc/sudoers.d/tester
    mkdir /home/tester/dotfiles
    cp -R /src/. /home/tester/dotfiles/
    if [[ -r /themes.zip ]]; then
        mkdir -p /home/tester/.cache/kitty
        cp /themes.zip /home/tester/.cache/kitty/kitty-themes.zip
    fi
    chown -R tester /home/tester
    if ((wsl)); then
        echo 6.6.87.2-microsoft-standard-WSL2 >/tmp/kernel
        mkdir -p "/mnt/c/Program Files/nodejs"
        printf '#!/bin/sh\necho the one of Windows\n' >"/mnt/c/Program Files/nodejs/claude"
        chmod +x "/mnt/c/Program Files/nodejs/claude"
        session=(DOTFILES_KERNEL_RELEASE=/tmp/kernel WSL_DISTRO_NAME=Test WT_SESSION=test
            "PATH=$PATH:/mnt/c/Program Files/nodejs")
    fi

    replay first ./install.sh
    if ((family)); then
        holds "] packages  " && ! holds "[FAILED] packages"
        step "install.sh installs the packages" "$?" "$log"
        # RHEL and its rebuilds depend on which other repositories are enabled.
        if [[ " ${ID_LIKE:-} " != *" rhel "* ]]; then
            ! holds "in no enabled repository"
            step "each package is in the official repositories" "$?" "$log"
        elif holds "in no enabled repository"; then
            echo "RESULT NOTE $(grep -A1 'in no enabled repository' "$log" | tail -n 1)"
        fi
    fi
    ((code == 1)) && holds "run ./bootstrap.sh first" && holds "nothing was written" && ! holds " is not installed ("
    step "and asks for bootstrap.sh, for that alone" "$?" "$log"
    replay bootstrap ./bootstrap.sh
    ((code == 0)) && [[ $(getent passwd tester) == */zsh ]]
    step "bootstrap.sh ends well, with zsh as the login shell" "$?" "$log"
    replay second ./install.sh
    ((code == 1)) && holds "[ TODO ] sudo el" && ! holds FAILED
    step "install.sh leaves only el to the user" "$?" "$log"
    install -m 0755 /src/bin/el /usr/local/bin/el
    replay third ./install.sh
    ((code == 0)) && holds "everything is in place (0 written"
    step "and has nothing left to do" "$?" "$log"
    replay check ./install.sh --check
    step "install.sh --check agrees" "$code" "$log"
    # Not a login bash: whether that reads ~/.bashrc is the distribution's choice.
    for shell in "zsh -lic" "bash -ic"; do
        # shellcheck disable=SC2086 # two words
        replay shell $shell 'type claude el debugmax >/dev/null && echo "all there"'
        holds "all there"
        step "$shell has the helpers" "$?" "$log"
    done
    if ((wsl)); then
        ! command -v kitty >/dev/null && [[ ! -e /home/tester/.config/kitty ]]
        step "WSL gets no kitty" "$?"
        as_user mkdir -p /home/tester/.local/bin
        printf '#!/bin/sh\necho the one of Linux\n' >/home/tester/.local/bin/claude
        chmod +x /home/tester/.local/bin/claude
        replay claude zsh -lic 'command claude'
        holds "the one of Linux"
        step "Linux' own programs come before Windows'" "$?" "$log"
        replay yank zsh -ic '_clipboard_backends'
        holds osc52
        step "yanks go to the terminal" "$?" "$log"
        rm /home/tester/.local/bin/claude
        replay checks tests/run.sh
    elif command -v Xvfb >/dev/null; then
        Xvfb :7 -screen 0 1920x1080x24 >/dev/null 2>&1 &
        mkdir -m 700 /tmp/run
        chown tester /tmp/run
        replay checks env DISPLAY=:7 XDG_RUNTIME_DIR=/tmp/run LIBGL_ALWAYS_SOFTWARE=1 tests/run.sh
    fi
    sed -n 's/^SKIP  /RESULT NOTE not checked: /p' "$log"
    grep '^FAIL' "$log" >/tmp/failures.log
    step "tests/run.sh" "$code" /tmp/failures.log
    return "$bad"
}

if [[ ${1:-} == --inside ]]; then
    inside "${2:-}"
    exit
fi

# ---- outside ----

if [[ ${1:-} == -* ]]; then
    echo "usage: tests/distributions.sh [IMAGE...]" >&2
    exit 2
fi
REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
if command -v podman >/dev/null 2>&1; then
    engine=podman
    options=(--timeout "$LIMIT")
elif command -v docker >/dev/null 2>&1; then
    engine=docker
    options=()
else
    echo "SKIP  distributions: neither podman nor docker is installed"
    exit 0
fi
read -ra extra <<<"${CONTAINER_OPTIONS:-}"
themes=${KITTY_CACHE_DIRECTORY:-${XDG_CACHE_HOME:-$HOME/.cache}/kitty}/kitty-themes.zip
[[ -r $themes ]] && options+=(-v "$themes:/themes.zip:ro")
LOGS=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal-distributions.XXXXXX")
(($#)) || set -- "${IMAGES[@]}"

names=()
trap '"$engine" rm -f "${names[@]}" >/dev/null 2>&1; exit 130' INT TERM
echo "replaying on $# images with $engine; the logs are in $LOGS"
jobs=()
for image; do
    name=${CONTAINER_PREFIX:-dotfiles-terminal-test}-$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    names+=("$name")
    # Without the label's check, a host with SELinux refuses the mount.
    source=${image%+wsl}
    timeout "$((LIMIT + 60))" "$engine" run --rm --name "$name" --security-opt label=disable "${options[@]}" \
        "${extra[@]}" -v "$REPO:/src:ro" "docker.io/$([[ $source == */* ]] || echo library/)$source" \
        sh -c 'command -v bash >/dev/null || apk add -q bash; exec bash /src/tests/distributions.sh --inside "$1"' - "$([[ $image == *+wsl ]] && echo wsl)" >"$LOGS/${image//[\/:]/-}.log" 2>&1 &
    jobs+=("$!")
done
status=0
for image; do
    wait "${jobs[0]}"
    code=$?
    jobs=("${jobs[@]:1}")
    log=$LOGS/${image//[\/:]/-}.log
    echo "== $(sed -n 's/^RESULT NAME //p' "$log" || :) ($image)"
    sed -nE 's/^RESULT (PASS|FAIL|NOTE)? ?/\1  /p' "$log" | grep -v '^  NAME'
    # It may have ended before it could say so.
    if ((code)); then
        status=1
        grep -q '^RESULT FAIL' "$log" || { echo "FAIL  the container ended with status $code:" && tail -n 5 "$log"; }
    fi
done
((status)) && echo "some distributions failed" || echo "every distribution passed"
exit "$status"
