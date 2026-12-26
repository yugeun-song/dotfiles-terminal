#!/usr/bin/env bash
# Once on a fresh machine, before ./install.sh: clones what zshrc needs but
# this repository does not carry (Oh My Zsh, with powerlevel10k and two
# plugins in its custom directory, since Oh My Zsh does not load the
# distribution packages' copies from /usr/share), clones the nvim
# configuration and makes zsh the login shell. Re-runnable: existing clones
# are fast-forwarded.
set -uo pipefail

case ${1:-} in
    "") ;;
    -h | --help)
        echo "usage: ./bootstrap.sh   (no options; reaches the network and runs sudo chsh or usermod)"
        exit 0
        ;;
    *)
        echo "usage: ./bootstrap.sh   (no options)" >&2
        exit 2
        ;;
esac

# shellcheck source=report.sh
. "$(dirname -- "$(readlink -f -- "$0")")/report.sh" || exit 1

# Where zshrc looks: it pins ZSH, and Oh My Zsh itself honours ZSH_CUSTOM.
ZSH_DIR=$HOME/.oh-my-zsh
CUSTOM=${ZSH_CUSTOM:-$ZSH_DIR/custom}
USER_NAME=${USER:-$(id -un)}

# Only changing the login shell needs root; the keepalive stops sudo timing
# out mid-run, and runs only while this script does: a killed run left it
# renewing the timestamp every 50 s.
sudo_keepalive=
sudo_asked=0
acquire_sudo() {
    [[ $EUID -eq 0 ]] && return 0
    command -v sudo >/dev/null 2>&1 || return 1
    sudo -n true 2>/dev/null && return 0
    sudo -v 2>/dev/null || return 1
    sudo_asked=1
    (
        trap 'kill "${nap:-}" 2>/dev/null; exit 0' TERM
        while kill -0 "$$" 2>/dev/null; do
            sudo -n true 2>/dev/null || exit 0
            sleep 50 &
            nap=$!
            wait "$nap" || :
        done
    ) &
    sudo_keepalive=$!
    return 0
}
# The timestamp this run asked for would let anything on this terminal use
# sudo without a password for minutes more; one that was there before stays.
cleanup() {
    [[ -n "$sudo_keepalive" ]] && kill "$sudo_keepalive" 2>/dev/null
    ((sudo_asked)) && sudo -k 2>/dev/null
    return 0
}
trap cleanup EXIT

as_root() {
    if ((EUID == 0)); then "$@"; else sudo "$@"; fi
}

PROBLEMS=0
problem() {
    PROBLEMS=$((PROBLEMS + 1))
    failed "$@"
}

# What git last said goes under the step's line.
git_said=()
quietly() {
    local out status=0
    out=$("$@" 2>&1) || status=$?
    git_said=()
    [[ -n $out ]] && mapfile -t git_said <<<"$out"
    return "$status"
}

# Brings the clone $1 up to date; $2 is its name.
update() {
    local before after
    working "updating $2"
    before=$(git -C "$1" rev-parse --short HEAD 2>/dev/null)
    if ! quietly git -C "$1" pull --ff-only --quiet; then
        warn "$2" "not updated; still at ${before:-an unknown commit}"
        details "${git_said[@]}"
        return 0
    fi
    after=$(git -C "$1" rev-parse --short HEAD 2>/dev/null)
    if [[ $before == "$after" ]]; then ok "$2" "up to date"; else ok "$2" "updated, $before to $after"; fi
}

clone() {
    local url="$1" dest="$2" name="$3"
    if [[ -d "$dest/.git" ]]; then
        update "$dest" "$name"
    elif [[ -e "$dest" ]]; then
        problem "$name" "$dest exists and is not a git clone, so it was left alone"
    else
        working "cloning $name"
        if quietly git clone "${@:4}" --quiet "$url" "$dest"; then
            ok "$name" "cloned"
        else
            problem "$name" "not cloned from $url"
            details "${git_said[@]}" >&2
        fi
    fi
}

title dotfiles-terminal "preparing ~ for ./install.sh"
command -v git >/dev/null 2>&1 || {
    failed git "not installed; nothing was done"
    exit 1
}

clone https://github.com/ohmyzsh/ohmyzsh.git \
    "$ZSH_DIR" "oh-my-zsh" --depth 1
clone https://github.com/romkatv/powerlevel10k.git \
    "$CUSTOM/themes/powerlevel10k" "powerlevel10k" --depth 1
clone https://github.com/zsh-users/zsh-autosuggestions \
    "$CUSTOM/plugins/zsh-autosuggestions" "zsh-autosuggestions" --depth 1
clone https://github.com/zsh-users/zsh-syntax-highlighting.git \
    "$CUSTOM/plugins/zsh-syntax-highlighting" "zsh-syntax-highlighting" --depth 1

# The identity is set by hand, never by a script.
if [[ -z "$(git config --global user.name)" || -z "$(git config --global user.email)" ]]; then
    todo "git identity" "not set; set it before committing:"
    details "git config --global user.name  'Your Name'" "git config --global user.email 'you@example.com'"
fi

# The nvim configuration is its own repository at ~/nvim-config, linked (not
# copied) as ~/.config/nvim so edits land in the checkout. Its owner comes
# from the gh login unless NVIM_CONFIG_URL is set: no account name is
# written here.
NVIM_SRC="${NVIM_CONFIG_DIR:-$HOME/nvim-config}"
NVIM_LINK="${XDG_CONFIG_HOME:-$HOME/.config}/nvim"
if [[ -d "$NVIM_SRC/.git" ]]; then
    update "$NVIM_SRC" "nvim configuration"
elif [[ -e "$NVIM_SRC" || -e "$NVIM_LINK" ]]; then
    ok "nvim configuration" "one is already in place and was left alone"
elif [[ -n "${NVIM_CONFIG_URL:-}" ]] || { command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; }; then
    url=${NVIM_CONFIG_URL:-}
    if [[ -z $url ]]; then
        login=$(gh api user --jq '.login' 2>/dev/null) || login=""
        [[ -n $login ]] && url="https://github.com/$login/nvim-config.git"
    fi
    if [[ -z $url ]]; then
        problem "nvim configuration" "gh is logged in but did not name the account; set NVIM_CONFIG_URL"
    else
        mkdir -p "$(dirname "$NVIM_SRC")"
        clone "$url" "$NVIM_SRC" "nvim configuration"
    fi
else
    skip "nvim configuration" "none here, and NVIM_CONFIG_URL names none"
fi
if [[ -d "$NVIM_SRC" && ! -e "$NVIM_LINK" ]]; then
    mkdir -p "$(dirname "$NVIM_LINK")"
    if ln -s "$NVIM_SRC" "$NVIM_LINK"; then
        ok "nvim link" "$NVIM_LINK -> $NVIM_SRC"
    else
        problem "nvim link" "could not link $NVIM_LINK to $NVIM_SRC"
    fi
fi

# A fresh account gets bash; zshrc only applies once zsh is the login shell.
# Fedora finds it as /usr/sbin/zsh first, but lists only its other names.
ZSH_BIN="$(command -v zsh || true)"
while read -r candidate; do
    if grep -qxF "$candidate" /etc/shells 2>/dev/null; then
        ZSH_BIN=$candidate
        break
    fi
done < <(type -aP zsh)
CURRENT_SHELL="$(getent passwd "$USER_NAME" | cut -d: -f7)"
# Fedora and RHEL put chsh in util-linux-user, which minimal installs lack;
# shadow's usermod is there (Alpine has neither until shadow is installed).
if command -v chsh >/dev/null 2>&1; then
    set_shell=(chsh -s "$ZSH_BIN" "$USER_NAME")
else
    set_shell=(usermod --shell "$ZSH_BIN" "$USER_NAME")
fi

if [[ -z "$ZSH_BIN" ]]; then
    problem "login shell" "zsh is not installed, so it was left as $CURRENT_SHELL"
elif [[ "$CURRENT_SHELL" == "$ZSH_BIN" ]]; then
    ok "login shell" "already $ZSH_BIN"
elif ! grep -qxF "$ZSH_BIN" /etc/shells 2>/dev/null; then
    # chsh refuses an unlisted shell without saying why, and login services
    # check the list too.
    problem "login shell" "not changed, because /etc/shells does not list $ZSH_BIN; run:"
    details "echo $ZSH_BIN | sudo tee -a /etc/shells" >&2
elif acquire_sudo && as_root "${set_shell[@]}" &&
    [[ "$(getent passwd "$USER_NAME" | cut -d: -f7)" == "$ZSH_BIN" ]]; then
    ok "login shell" "$CURRENT_SHELL -> $ZSH_BIN (takes effect at the next login)"
else
    problem "login shell" "not changed; it is still $CURRENT_SHELL; run:"
    details "sudo ${set_shell[*]}" >&2
fi

echo
if ((PROBLEMS)); then
    failed bootstrap "$PROBLEMS not done; see FAILED above"
    exit 1
elif ((WARNINGS)); then
    warn bootstrap "ready, but $WARNINGS not updated; now run ./install.sh"
else
    ok bootstrap "ready; now run ./install.sh"
fi
