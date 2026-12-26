#!/usr/bin/env bash
# packages.sh on stubs for the package managers and sudo, with no /usr/bin on
# PATH: only the missing ones are installed, under the distribution's own names;
# nothing without a terminal, under --check, or on an image. Then distro.sh on
# the os-release files of real distributions.
set -uo pipefail

REPO=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf -- "${WORK:?}"' EXIT
failed=0 passed=0
ok() {
    if [[ "$2" == "$3" ]]; then
        passed=$((passed + 1))
    else
        failed=$((failed + 1))
        printf 'FAIL  packages: %s: got [%s], want [%s]\n' "$1" "$2" "$3"
    fi
}

S=$WORK/stub
mkdir -p "$WORK/bin" "$WORK/sys" "$S" "$WORK/repo"
cp "$REPO"/{packages,distro,report}.sh "$WORK/repo/"
printf 'zsh\nkitty # a note\n\neza\n' >"$WORK/repo/packages.txt"
printf 'eza debian=eza-deb ubuntu=- fedora=- # a note\n' >"$WORK/repo/packages-names.txt"
cat >"$WORK/bin/pacman" <<'STUB'
#!/usr/bin/env bash
case $1 in
    -T) shift; shift; m=0
        for p in "$@"; do grep -qxF -- "$p" "$STUB/missing" && { echo "$p"; m=1; }; done
        exit $(( m ? 127 : 0 )) ;;
    -Si) shift; shift; b=0
        for p in "$@"; do grep -qxF -- "$p" "$STUB/absent" 2>/dev/null && { echo "error: package '$p' was not found" >&2; b=1; }; done
        exit "$b" ;;
    *) echo "pacman $*" >>"$STUB/log"
        [[ -e $STUB/useless ]] || : >"$STUB/missing" ;;
esac
STUB
# The other three share one stub: each name in "missing" is not installed, and
# each in "absent" is in no repository.
cat >"$WORK/bin/dpkg-query" <<'STUB'
#!/usr/bin/env bash
has() { grep -qxF -- "$2" "$STUB/$1" 2>/dev/null; }
name=${*: -1}
case ${0##*/} in
    dpkg-query) has missing "$name" || printf installed ;;
    rpm) ! has missing "$name" ;;
    apt-cache) has absent "$name" || echo "Package: $name" ;;
    *)
        if [[ $* == *--provides* ]]; then
            ! has absent "$name"
        elif [[ $* == *repoquery* || $* == *search* ]]; then
            for name in "$@"; do
                has missing "$name" && ! has absent "$name" || continue
                if [[ ${0##*/} == dnf ]]; then echo "$name"; else echo "  | $name | text | package"; fi
            done
        else
            echo "${0##*/} $*" >>"$STUB/log"
            [[ -e $STUB/useless ]] || : >"$STUB/missing"
        fi
        ;;
esac
STUB
for t in rpm apt-cache apt-get dnf zypper; do cp "$WORK/bin/dpkg-query" "$WORK/bin/$t"; done
cat >"$WORK/bin/sudo" <<'STUB'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB/log"
exec "$@"
STUB
chmod +x "$WORK/bin"/*
for t in bash env setsid timeout python3 dirname readlink sed sort grep cat tr awk; do ln -s -- "$(command -v "$t")" "$WORK/sys/$t"; done
cat >"$WORK/pty.py" <<'PTY'
import os, pty, select, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
out = b""
while select.select([fd], [], [], 20)[0]:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    out += data
sys.stdout.write(out.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PTY
printf 'ID=arch\n' >"$WORK/arch"
printf 'ID=debian\n' >"$WORK/debian"
printf 'ID="rocky"\nID_LIKE="rhel centos fedora"\n' >"$WORK/fedora"
printf 'ID="opensuse-tumbleweed"\nID_LIKE="opensuse suse"\n' >"$WORK/suse"
printf 'ID=steamos\nID_LIKE=arch\n' >"$WORK/steamos"
printf 'ID=nixos\n' >"$WORK/nixos"
run() { env -i HOME="$WORK" PATH="$WORK/bin:$WORK/sys" STUB="$S" DOTFILES_OS_RELEASE="$WORK/$1" DOTFILES_OSTREE="${ostree:-/none}" DOTFILES_KERNEL_RELEASE="${kernel:-/dev/null}" timeout 30 "${@:2}"; }
for t in pacman sudo dpkg-query rpm apt-cache apt-get dnf zypper; do
    [[ $(run arch bash -c "command -v $t") == "$WORK/bin/$t" ]] || {
        echo "FAIL  packages: $t is not its stub; no test was run"
        exit 1
    }
done
setup() {
    : >"$S/log"
    rm -f "$S/absent" "$S/useless"
    printf '%s\n' "$@" >"$S/missing"
}
log() { tr '\n' ';' <"$S/log"; }

setup ""
out=$(run arch setsid -w bash "$WORK/repo/packages.sh" </dev/null 2>&1)
code=$?
ok "nothing missing: said, and nothing done" "$code:$out:$(log)" "0:[  OK  ] packages  all 3 are installed:"
setup kitty eza
out=$(run arch python3 -I "$WORK/pty.py" bash "$WORK/repo/packages.sh" 2>&1)
code=$?
ok "the missing ones only, --needed" "$code:$(log)" "0:sudo pacman -S --needed -- eza kitty;pacman -S --needed -- eza kitty;"
setup kitty eza
printf 'eza\n' >"$S/absent"
out=$(run arch python3 -I "$WORK/pty.py" bash "$WORK/repo/packages.sh" 2>&1)
code=$?
[[ $out == *"[ WARN ] packages  1 in no enabled repository"* ]]
named=$?
ok "and is named" "$named" 0
ok "one no repository carries is left" "$code:$(log)" "0:sudo pacman -S --needed -- kitty;pacman -S --needed -- kitty;"
setup kitty
: >"$S/useless"
out=$(run arch python3 -I "$WORK/pty.py" bash "$WORK/repo/packages.sh" 2>&1)
code=$?
[[ $out == *"[FAILED] packages  pacman ended well, but 1 are still missing"* ]]
named=$?
ok "a manager that installs nothing is not believed" "$code:$named" "1:0"
setup kitty
out=$(run arch setsid -w bash "$WORK/repo/packages.sh" </dev/null 2>&1)
code=$?
ok "no terminal: exit 3, nothing installed" "$code:$(log)" "3:"
out=$(run arch setsid -w bash "$WORK/repo/packages.sh" --check </dev/null 2>&1)
code=$?
ok "--check installs nothing" "$code:$(log)" "0:"
in_terminal() {
    out=$(run "$1" python3 -I "$WORK/pty.py" bash "$WORK/repo/packages.sh" 2>&1)
    code=$?
}
setup kitty eza-deb eza
in_terminal debian
ok "Debian: apt, and its own name" "$code:$(log)" "0:sudo apt-get install -- eza-deb kitty;apt-get install -- eza-deb kitty;"
printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\n' >"$WORK/mint"
setup kitty eza-deb eza
in_terminal mint
ok "Mint: what Ubuntu lacks counts before Debian" "$code:$(log)" "0:sudo apt-get install -- kitty;apt-get install -- kitty;"
setup kitty eza-deb eza
in_terminal fedora
ok "Rocky: dnf, without what it lacks" "$code:$(log | sed 's/.*;sudo/sudo/')" "0:sudo dnf install -- kitty;dnf install -- kitty;"
setup kitty eza
echo eza >"$S/absent"
in_terminal suse
ok "openSUSE: zypper, without what no repository has" "$code:$(log)" "0:sudo zypper install -- kitty;zypper install -- kitty;"
echo 6.6.87.2-microsoft-standard-WSL2 >"$WORK/kernel"
setup kitty wl-clipboard eza
printf 'kitty wsl=-\n' >>"$WORK/repo/packages-names.txt"
kernel=$WORK/kernel in_terminal arch
ok "WSL: no terminal of its own" "$code:$(log)" "0:sudo pacman -S --needed -- eza;pacman -S --needed -- eza;"
setup kitty
in_terminal steamos
ok "SteamOS is an image: nothing" "$code:$(log)" "0:"
ostree=$WORK/arch in_terminal fedora
ok "Fedora Atomic is an image: nothing" "$code:$(log)" "0:"
in_terminal nixos
ok "an unknown distribution: nothing" "$code:$(log)" "0:"
mv "$WORK/bin/dnf" "$WORK/dnf"
in_terminal fedora
ok "without the package manager: nothing" "$code:$(log)" "0:"

wsl() {
    echo "$2" >"$WORK/kernel"
    ok "kernel $2" "$(DOTFILES_KERNEL_RELEASE=$WORK/kernel bash -c '. "$0/distro.sh"; in_wsl && echo yes || echo no' "$REPO")" "$1"
}
wsl yes 6.6.87.2-microsoft-standard-WSL2
wsl yes 4.4.0-19041-Microsoft
wsl no 7.3.10-arch1-1

family() {
    printf '%b' "$2" >"$WORK/release"
    ok "$1 is known" "$(bash -c '. "$0/distro.sh"; distro_family "$1"' "$REPO" "$WORK/release")" "$3"
}
family Ubuntu 'NAME="Ubuntu"\nID=ubuntu\nID_LIKE=debian\n' debian
family "Linux Mint" 'ID=linuxmint\nID_LIKE="ubuntu debian"\n' debian
family Fedora 'ID=fedora\n' fedora
family RHEL 'ID="rhel"\nID_LIKE="fedora"\n' fedora
family "openSUSE Leap" "ID='opensuse-leap'\nID_LIKE='suse opensuse'\n" suse
family "a derivative no list names" 'ID=newname\nID_LIKE="something arch"' arch
family Alpine 'ID=alpine\n' alpine
family NixOS 'ID=nixos\n' ""
family "a file that only mentions Arch" 'NAME="Arch"\nVARIANT_ID=arch\nID=other\n' ""

if ((failed)); then exit 1; fi
echo "PASS  packages: $passed checks"
