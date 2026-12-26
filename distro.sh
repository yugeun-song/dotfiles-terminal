# shellcheck shell=bash
# Which distribution this is. Sourced by install.sh and packages.sh, never run.
# DOTFILES_OS_RELEASE replaces /etc/os-release in the tests.

# The os-release file in use, or nothing.
os_release_file() {
    local file
    for file in "${DOTFILES_OS_RELEASE:-/etc/os-release}" "${DOTFILES_OS_RELEASE:-/usr/lib/os-release}"; do
        if [[ -r $file ]]; then
            printf '%s' "$file"
            return 0
        fi
    done
}

os_release_field() {
    local key=$1 file=$2 line value=""
    # A last line without a newline still counts.
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line == "$key="* ]]; then
            value=${line#*=}
            value=${value#[\"\']}
            value=${value%[\"\']}
        fi
    done <"$file"
    printf '%s' "$value"
}

# The family of the os-release file $1, or nothing. ID first, then the ID_LIKE
# words, so a derivative is known by its parent.
distro_family() {
    local word
    local -a words
    read -ra words <<<"$(os_release_field ID "$1") $(os_release_field ID_LIKE "$1")"
    for word in "${words[@]}"; do
        case $word in
            arch | manjaro | endeavouros | cachyos | garuda | artix) echo arch ;;
            debian | ubuntu | linuxmint | pop | elementary | zorin | kali | raspbian) echo debian ;;
            fedora | rhel | centos | rocky | almalinux | ol) echo fedora ;;
            opensuse* | sles | suse) echo suse ;;
            void | gentoo | alpine) echo "$word" ;;
            *) continue ;;
        esac
        return 0
    done
}

# True on the Windows Subsystem for Linux, whose terminal, fonts and kernel are
# not the distribution's. A container on it is not: it shows the same kernel.
# DOTFILES_KERNEL_RELEASE names a stand-in for the kernel's release in the tests.
in_wsl() {
    local release=""
    if [[ -n ${DOTFILES_KERNEL_RELEASE:-} ]]; then
        read -r release <"$DOTFILES_KERNEL_RELEASE" || :
    elif [[ ! -e /.dockerenv && ! -e /run/.containerenv ]]; then
        read -r release </proc/sys/kernel/osrelease || :
    fi
    [[ ${release,,} == *microsoft* ]]
}

# True where the system is an image: a package manager is there, but what it
# installs is refused or gone after the next update (Fedora Atomic, openSUSE
# MicroOS, SteamOS).
image_based() {
    [[ -e ${DOTFILES_OSTREE:-/run/ostree-booted} || $(os_release_field ID "$1") == steamos ]] ||
        command -v transactional-update >/dev/null 2>&1
}
