#!/usr/bin/env bash
# Installs what packages.txt names and the system lacks, before install.sh
# checks its premise (zsh, kitty, nvim and git come from here), with pacman,
# apt, dnf or zypper. Never a reinstall, and never a system upgrade. Without a
# terminal it only says what is missing.
#   packages.sh [--check]     exit 1: some did not install; 3: missing, and no
#                             terminal to install in
set -uo pipefail

HERE=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
# shellcheck source=distro.sh
. "$HERE/distro.sh" || exit 1
# shellcheck source=report.sh
. "$HERE/report.sh" || exit 1
CHECK=0
case ${1:-} in "") ;; --check) CHECK=1 ;; *)
    echo "usage: packages.sh [--check]" >&2
    exit 2
    ;;
esac

release=$(os_release_file)
[[ -n $release ]] || exit 0
family=$(distro_family "$release")
# missing prints those of its arguments that are not installed, and unknown
# those no enabled repository has.
case $family in
    arch)
        manager=pacman
        install=(pacman -S --needed)
        # -T knows what another package provides. Never -Sy, a partial upgrade.
        missing() { pacman -T -- "$@" 2>/dev/null; }
        unknown() { pacman -Si -- "$@" 2>&1 >/dev/null | sed -nE "s/^error: package '([^']+)' was not found$/\1/p"; }
        ;;
    debian)
        manager=apt-get
        install=(apt-get install)
        missing() {
            local name
            for name in "$@"; do
                [[ $(dpkg-query -W -f='${db:Status-Status}' "$name" 2>/dev/null) == installed ]] || echo "$name"
            done
        }
        unknown() {
            local name
            for name in "$@"; do
                [[ -n $(apt-cache show --no-all-versions "$name" 2>/dev/null) ]] || echo "$name"
            done
        }
        ;;
    fedora)
        manager=dnf
        install=(dnf install)
        ;;
    suse)
        manager=zypper
        install=(zypper install)
        ;;
    # install.sh names the programs that are missing, and the command for each.
    *)
        skip packages "not installed for you on this distribution"
        exit 0
        ;;
esac
command -v "$manager" >/dev/null 2>&1 || {
    warn packages "not checked: $manager is not here"
    exit 0
}
if [[ $family == fedora || $family == suse ]]; then
    missing() {
        local name
        for name in "$@"; do rpm -q --whatprovides "$name" >/dev/null 2>&1 || echo "$name"; done
    }
    unknown() {
        local known name
        if [[ $family == fedora ]]; then
            known=$(dnf -q repoquery --queryformat '%{name}\n' "$@" 2>/dev/null)
        else
            known=$(zypper -q --non-interactive search --match-exact "$@" 2>/dev/null | sed -nE 's/^[^|]*\| *([^ |]+) *\|.*/\1/p')
        fi
        for name in "$@"; do
            grep -qxF -- "$name" <<<"$known" && continue
            # Both also install by what a package provides (npm in Fedora).
            if [[ $family == fedora ]]; then
                [[ -n $(dnf -q repoquery --whatprovides "$name" 2>/dev/null) ]] || echo "$name"
            else
                zypper -q --non-interactive search --provides --match-exact "$name" >/dev/null 2>&1 || echo "$name"
            fi
        done
    }
fi

# The names in packages.txt are Arch's. packages-names.txt has those that differ by
# family, by a parent's ID and by this one's, the last of which counts.
read -ra ids <<<"$(os_release_field ID "$release") $(os_release_field ID_LIKE "$release")"
declare -A renamed=()
while read -r name others; do
    for other in $others; do renamed[$name,${other%%=*}]=${other#*=}; done
done < <(sed 's/#.*//' -- "$HERE/packages-names.txt")
wsl=0
in_wsl && wsl=1
mapfile -t want < <(sed -E 's/#.*//; s/[[:space:]]+//g; /^$/d' -- "$HERE/packages.txt" | while read -r name; do
    here=$name
    if [[ $family != arch ]]; then
        here=${renamed[$name,$family]:-$here}
        for ((i = ${#ids[@]} - 1; i >= 0; i--)); do here=${renamed[$name,${ids[i]}]:-$here}; done
    fi
    ((wsl)) && here=${renamed[$name,wsl]:-$here}
    [[ $here == - ]] || echo "$here"
done | LC_ALL=C sort -u)
mapfile -t need < <(missing "${want[@]}")
((${#need[@]})) || {
    ok packages "all ${#want[@]} are installed"
    exit 0
}

# Not in any enabled repository: said, and left. dnf and zypper would fetch their
# lists for this, and --check writes nothing.
absent=()
if ! ((CHECK)) || [[ $family == arch || $family == debian ]]; then
    mapfile -t absent < <(unknown "${need[@]}")
fi
get=()
for p in "${need[@]}"; do [[ " ${absent[*]} " == *" $p "* ]] || get+=("$p"); done
if ((${#absent[@]})); then
    warn packages "${#absent[@]} in no enabled repository"
    details "${absent[*]}"
    if [[ $family == debian ]]; then
        details "if apt has never fetched its lists here, run sudo apt-get update first"
    elif [[ $family == fedora && ${ids[0]} != fedora ]]; then
        details "RHEL and its rebuilds have some only in EPEL (https://docs.fedoraproject.org/en-US/epel/)"
    fi
fi
((${#get[@]})) || exit 0
if ((CHECK)); then
    todo packages "${#get[@]} of ${#want[@]} are missing"
    details "${get[*]}"
    exit 0
fi
if image_based "$release"; then
    warn packages "${#get[@]} are missing; this system is an image, so add them the way it provides"
    details "${get[*]}"
    exit 0
fi
if ! { : </dev/tty; } 2>/dev/null; then
    warn packages "${#get[@]} are missing, with no terminal to confirm them in; run ./install.sh in one"
    details "${get[*]}"
    exit 3
fi
info packages "${#get[@]} are missing; $manager shows them and asks"
details "${get[*]}"
as_root=(sudo)
((EUID)) || as_root=()
# shellcheck disable=SC2024 # the terminal is read here, as the manager's answers
if ! "${as_root[@]}" "${install[@]}" -- "${get[@]}" </dev/tty; then
    failed packages "$manager did not install them; if it could not fetch, update the system first"
    exit 1
fi
# What the manager says is not taken on trust.
mapfile -t need < <(missing "${get[@]}")
if ((${#need[@]})); then
    failed packages "$manager ended well, but ${#need[@]} are still missing"
    details "${need[*]}" >&2
    exit 1
fi
ok packages "${#get[@]} installed"
