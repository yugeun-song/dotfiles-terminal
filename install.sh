#!/usr/bin/env bash
#
# Installs the terminal configuration into $HOME, or updates it there: it first
# brings this checkout up to its upstream, then places what is new.
#
#   ./install.sh             install or update
#   ./install.sh --offline   the same with this checkout as it is
#   ./install.sh --check     report what is behind or conflicting; writes nothing
#   ./install.sh --force     overwrite conflicts without asking
#
# Exit status: 0 everything applied and current; 1 stopped, or a step failed or
# is left to the user (named in the report); 2 usage.
#
# Premise: a distribution this script recognises (Arch is the one tested;
# Debian/Ubuntu, Fedora/RHEL, openSUSE, Void, Gentoo and Alpine are known by
# their package managers), GNU coreutils, zsh with Oh My Zsh, powerlevel10k
# and its two plugins (./bootstrap.sh), kitty (not in WSL), nvim and git. When one is
# missing, or the session would read these files from somewhere else, nothing
# is written: a half-applied shell setup is worse than none.
#
# Files are copied, never linked, so an installed path never resolves back
# into the checkout. A target holding content this repository did not install
# is a conflict: its diff is shown and the user decides.
#
# Test hooks: DOTFILES_OS_RELEASE replaces /etc/os-release, DOTFILES_ROOT_EL
# replaces /usr/local/bin/el.

set -Eeuo pipefail
# Under a umask of 002 (Fedora's and Ubuntu's, for user private groups) the
# directories made here would be group-writable; nothing here should be.
umask 022

usage() {
    cat <<'EOF'
usage: ./install.sh [--check | --force] [--offline]
  (none)      install or update, asking before overwriting anything this repository did not install
  --offline   install this checkout as it is, without asking its upstream for newer commits
  --check     report what is behind or conflicting; writes nothing, exit 1 if anything is
  --force     overwrite conflicts without asking
EOF
}

MODE=install
FORCE=0
OFFLINE=0
ARGUMENTS=("$@")
for arg in "$@"; do
    case $arg in
        --check) MODE=check ;;
        --force) FORCE=1 ;;
        --offline) OFFLINE=1 ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 2
            ;;
    esac
done
if [[ $MODE == check ]] && ((FORCE)); then
    echo "install: --check writes nothing, so --force has no meaning with it" >&2
    exit 2
fi

if [[ $(uname -s) != Linux ]]; then
    echo "install: this is for Linux only; on Windows, run it inside WSL; nothing was written" >&2
    exit 1
fi
if [[ ${HOME:-} != /* || ! -d ${HOME:-} ]]; then
    echo "install: HOME is not an existing absolute directory; nothing was written" >&2
    exit 1
fi

SRC=$(cd -- "$(dirname -- "$(readlink -f -- "$0")")" && pwd)
# shellcheck source=distro.sh
. "$SRC/distro.sh"
# shellcheck source=report.sh
. "$SRC/report.sh"
STAMP=$(date +%Y%m%d-%H%M%S)
ROOT_EL=${DOTFILES_ROOT_EL:-/usr/local/bin/el}

# The XDG spec says a relative value is invalid and must be ignored.
xdg_dir() {
    local value=${!1:-}
    if [[ $value == /* ]]; then printf '%s' "${value%/}"; else printf '%s' "$2"; fi
}
CONFIG=$(xdg_dir XDG_CONFIG_HOME "$HOME/.config")
STATE=$(xdg_dir XDG_STATE_HOME "$HOME/.local/state")/dotfiles-terminal
MANIFEST_FILE=$STATE/installed
# zshrc pins ZSH here, so bootstrap.sh clones here; ZSH_CUSTOM is honoured
# by Oh My Zsh itself.
OMZ=$HOME/.oh-my-zsh
OMZ_CUSTOM=${ZSH_CUSTOM:-$OMZ/custom}

HAVE_GIT=0
IN_GIT=0
if command -v git >/dev/null 2>&1; then
    HAVE_GIT=1
    if git -C "$SRC" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        IN_GIT=1
    fi
fi

declare -A MANIFEST=()
MANIFEST_DIRTY=0
INSTALLED=0 UNCHANGED=0 REMOVED=0 FORCED=0
DRIFT=0
PROBLEMS=() BROKEN=() UNDONE=() NOTES=()
STEP=0
FINISHING=0
NO_PWNDBG=0
WORK=""
FAMILY="" PRETTY=""
DISTRO=$(os_release_field ID "$(os_release_file)" 2>/dev/null) || DISTRO=""
WSL=0
if in_wsl; then WSL=1; fi
CONFLICTED=0

# ---- output --------------------------------------------------------------

# $HOME as ~, so a line names the path a user would type.
tilde() {
    if [[ $1 == "$HOME" || $1 == "$HOME"/* ]]; then printf '~%s' "${1#"$HOME"}"; else printf '%s' "$1"; fi
}

# Each group of steps ends in one line with its status and its count, then a line
# for each thing it did or found. They are kept until then, because the status
# comes first.
GROUP_LABEL="" GROUP_LINES=() GROUP_WROTE=0 GROUP_SAME=0 GROUP_TODO=0 GROUP_BROKEN=0 GROUP_UNSURE=0
group_open() {
    GROUP_LABEL=$1 GROUP_LINES=() GROUP_WROTE=0 GROUP_SAME=0 GROUP_TODO=0 GROUP_BROKEN=0 GROUP_UNSURE=0
}
say() { GROUP_LINES+=("$1"); }
wrote() {
    INSTALLED=$((INSTALLED + 1))
    GROUP_WROTE=$((GROUP_WROTE + 1))
    say "$GREEN+$RESET $1"
}
same() {
    UNCHANGED=$((UNCHANGED + 1))
    GROUP_SAME=$((GROUP_SAME + 1))
}
# Done as far as this script dares; the user should look at it.
unsure() {
    GROUP_UNSURE=$((GROUP_UNSURE + 1))
    look "$1"
}
look() { say "$YELLOW! $1$RESET"; }
# $1 is a step this run could not do. The rest goes on, and the run fails.
broken() {
    BROKEN+=("$1")
    GROUP_BROKEN=$((GROUP_BROKEN + 1))
    say "$RED✗ $1$RESET"
}
group_close() {
    local tally
    if [[ $MODE == check ]]; then
        tally=current
        ((GROUP_TODO)) && tally="$GROUP_TODO to apply"
    else
        tally="$GROUP_SAME unchanged"
        ((GROUP_WROTE)) && tally="$GROUP_WROTE written, $tally"
    fi
    if ((GROUP_BROKEN)); then
        failed "$GROUP_LABEL" "$GROUP_BROKEN not done, $tally"
        details "${GROUP_LINES[@]}" >&2
        GROUP_LABEL=""
        return 0
    elif ((GROUP_TODO)); then
        todo "$GROUP_LABEL" "$tally"
    elif ((GROUP_UNSURE)); then
        warn "$GROUP_LABEL" "$tally, $GROUP_UNSURE to look at"
    else
        ok "$GROUP_LABEL" "$tally"
    fi
    details "${GROUP_LINES[@]}"
    GROUP_LABEL=""
}

# ---- update --------------------------------------------------------------

# Fast-forwards this checkout, and starts over as its newer version. Changes or
# commits made here are never touched: then this version is what gets installed.
update_checkout() {
    local behind before said
    ((IN_GIT && ! OFFLINE)) && [[ $MODE == install && -z ${DOTFILES_UPDATED:-} ]] || return 0
    git -C "$SRC" rev-parse --verify --quiet '@{upstream}' >/dev/null || return 0
    if [[ -n $(git -C "$SRC" status --porcelain 2>/dev/null) ]]; then
        info repository "not updated, because it has changes of its own; they are installed"
        return 0
    fi
    working "asking for a newer version"
    # Never a question here: a key that needs a passphrase counts as unreachable.
    if ! said=$(GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND="ssh -o BatchMode=yes" \
        timeout 30 git -C "$SRC" fetch --quiet 2>&1); then
        warn repository "its upstream did not answer, so it may be behind; this version is installed"
        details "${said##*$'\n'}"
        return 0
    fi
    before=$(git -C "$SRC" rev-parse --short HEAD)
    behind=$(git -C "$SRC" rev-list --count 'HEAD..@{upstream}')
    if ((behind == 0)); then
        ok repository "up to date at $before"
    elif git -C "$SRC" merge --ff-only --quiet '@{upstream}' >/dev/null 2>&1; then
        ok repository "updated by $behind commits, $before to $(git -C "$SRC" rev-parse --short HEAD)"
        DOTFILES_UPDATED=1 exec bash "$SRC/install.sh" "${ARGUMENTS[@]}"
    else
        warn repository "$behind commits behind, with commits of its own; this version is installed"
    fi
}

# ---- premise -------------------------------------------------------------

install_hint() {
    case $FAMILY in
        arch) echo "pacman -S $1" ;;
        debian) echo "apt install $1" ;;
        fedora) echo "dnf install $1" ;;
        suse) echo "zypper install $1" ;;
        void) echo "xbps-install -S $1" ;;
        gentoo) echo "emerge $1" ;;
        alpine) echo "apk add $1" ;;
        *) echo "your package manager ($1)" ;;
    esac
}

# The first dotted number on a program's --version line, or nothing.
version_of() {
    local out
    out=$("$@" 2>/dev/null | head -n 1) || :
    [[ $out =~ ([0-9]+\.[0-9]+(\.[0-9]+)?) ]] && printf '%s' "${BASH_REMATCH[1]}"
    return 0
}

check_premise() {
    local os f tool package sys probe session session_env help missing=""
    os=$(os_release_file)
    if [[ -z $os ]]; then
        PROBLEMS+=("no readable os-release, so the distribution is unknown")
    else
        PRETTY=$(os_release_field PRETTY_NAME "$os")
        PRETTY=${PRETTY:-$(os_release_field ID "$os")}
        PRETTY=${PRETTY:-an unknown system}
        FAMILY=$(distro_family "$os")
        if [[ -z $FAMILY ]]; then
            PROBLEMS+=("$PRETTY is not a distribution this repository recognises (Arch, Debian/Ubuntu, Fedora/RHEL, openSUSE, Void, Gentoo, Alpine)")
        fi
    fi

    for tool in "zsh:zsh:the shell this configures" "kitty:kitty:the terminal kitty.conf is for" \
        "nvim:neovim:the editor, man pager and scrollback pager" \
        "git:git:the git include, and telling this repository's files from others" \
        "cmp:diffutils:comparing files" "find:findutils:listing files" "awk:gawk:reading them" \
        "flock:util-linux:keeping a second install out"; do
        IFS=: read -r f package _ <<<"$tool"
        # Windows Terminal, or any other, shows a shell in WSL.
        if [[ $f == kitty ]] && ((WSL)); then continue; fi
        if ! command -v "$f" >/dev/null 2>&1; then
            PROBLEMS+=("$f is not installed (${tool##*:}); install it: $(install_hint "$package")")
        fi
    done
    # busybox's mv has no -T, and every write here is a rename with it.
    # Captured, not piped into grep -q: an early close would trip pipefail.
    help=$(mv --help 2>&1 || :)
    if [[ $help != *--no-target-directory* ]]; then
        PROBLEMS+=("mv lacks -T, so this is not GNU coreutils; install it: $(install_hint coreutils)")
    fi

    if [[ ! -r $OMZ/oh-my-zsh.sh ]]; then missing+=", Oh My Zsh in $(tilde "$OMZ")"; fi
    for f in themes/powerlevel10k plugins/zsh-autosuggestions plugins/zsh-syntax-highlighting; do
        if [[ ! -d $OMZ_CUSTOM/$f ]]; then missing+=", $(tilde "$OMZ_CUSTOM/$f")"; fi
    done
    if [[ -n $missing ]]; then
        PROBLEMS+=("zshrc needs ${missing#, }; run ./bootstrap.sh first")
    fi

    # zsh reads every startup file from ZDOTDIR when it is set, so a ~/.zshrc
    # written here would be ignored. -f still reads the system zshenv. It is asked
    # in a home that has a ~/.zshenv, as this one will: Alpine's sets ZDOTDIR only
    # where there is none.
    if [[ -n ${ZDOTDIR:-} && ${ZDOTDIR%/} != "${HOME%/}" ]]; then
        PROBLEMS+=("ZDOTDIR is $(tilde "$ZDOTDIR"), so zsh would ignore ~/.zshrc; unset it or set it to \$HOME")
    elif command -v zsh >/dev/null 2>&1; then
        probe=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal.XXXXXX")
        : >"$probe/.zshenv"
        # shellcheck disable=SC2016 # zsh expands it, not this shell
        sys=$(env -i HOME="$probe" PATH="$PATH" zsh -f -c 'print -r -- "${ZDOTDIR-}"' 2>/dev/null) || sys=""
        rm -rf -- "$probe"
        if [[ -n $sys && ${sys%/} != "$probe" ]]; then
            PROBLEMS+=("the system zshenv sets ZDOTDIR to ${sys/#"$probe"/\~}, so zsh would ignore ~/.zshrc")
        fi
    fi

    # Files go where this shell's XDG_CONFIG_HOME says; kitty, tmux and the
    # rest start from the session's environment, which the user manager holds.
    if command -v systemctl >/dev/null 2>&1 && session_env=$(systemctl --user show-environment 2>/dev/null); then
        session=$(awk '/^XDG_CONFIG_HOME=/ { sub(/^[^=]*=/, ""); print; exit }' <<<"$session_env")
        # A value with a space or a special comes as $'...'; read raw it was
        # taken for a relative path, and two equal settings were called
        # different.
        if [[ $session == "\$'"*"'" ]]; then
            session=${session:2:-1}
            session=${session//\\\'/\'}
            session=$(printf '%b' "$session")
        fi
        if [[ $session != /* ]]; then session=$HOME/.config; fi
        if [[ ${session%/} != "$CONFIG" ]]; then
            PROBLEMS+=("files would go to $(tilde "$CONFIG"), but the session's programs read $(tilde "${session%/}"): XDG_CONFIG_HOME differs between this shell and the systemd user manager")
        fi
    fi
    if [[ -n ${KITTY_CONFIG_DIRECTORY:-} && ${KITTY_CONFIG_DIRECTORY%/} != "$CONFIG/kitty" ]]; then
        PROBLEMS+=("KITTY_CONFIG_DIRECTORY is $(tilde "$KITTY_CONFIG_DIRECTORY"), so kitty would not read $(tilde "$CONFIG/kitty")")
    fi
}

# Even nvim --version creates ~/.local/state/nvim/nvim.log unless its log goes
# elsewhere, kitty --version (0.32) its configuration directory, and --check
# promises to write nothing.
premise_line() {
    local line="$PRETTY ($FAMILY family)" tool v
    if ((WSL)); then line+=" in WSL"; fi
    for tool in zsh kitty nvim git; do
        command -v "$tool" >/dev/null 2>&1 || continue
        v=$(NVIM_LOG_FILE=/dev/null KITTY_CONFIG_DIRECTORY=/dev/null version_of "$tool" --version)
        line+=", $tool${v:+ $v}"
    done
    ok premise "$line"
}

# ---- ownership -----------------------------------------------------------

blob_of() {
    git hash-object --no-filters -- "$1"
}

load_manifest() {
    local blob path
    [[ -f $MANIFEST_FILE && -r $MANIFEST_FILE ]] || return 0
    while IFS=$'\t' read -r blob path; do
        if [[ -n $blob && -n $path ]]; then MANIFEST[$path]=$blob; fi
    done <"$MANIFEST_FILE"
}

save_manifest() {
    local tmp path
    ((MANIFEST_DIRTY)) || return 0
    mkdir -p -- "$STATE" || return 1
    tmp=$MANIFEST_FILE.new-$$
    {
        for path in "${!MANIFEST[@]}"; do
            if [[ -n ${MANIFEST[$path]} ]]; then printf '%s\t%s\n' "${MANIFEST[$path]}" "$path"; fi
        done | LC_ALL=C sort -t $'\t' -k2
    } >"$tmp" && mv -fT -- "$tmp" "$MANIFEST_FILE"
}

remember() {
    local blob
    ((HAVE_GIT)) || return 0
    blob=$(blob_of "$1") || return 0
    if [[ ${MANIFEST[$1]:-} != "$blob" ]]; then
        MANIFEST[$1]=$blob
        MANIFEST_DIRTY=1
    fi
}

# True when the content at $1 is something this repository installed: the
# source itself ($2), what an earlier run recorded, or a version committed
# here. The record covers uncommitted edits installed while working.
ours() {
    local target=$1 source=${2:-} blob
    if [[ -n $source ]] && cmp -s -- "$target" "$source"; then return 0; fi
    ((HAVE_GIT)) || return 1
    blob=$(blob_of "$target" 2>/dev/null) || return 1
    if [[ ${MANIFEST[$target]:-} == "$blob" ]]; then return 0; fi
    if ((IN_GIT)) && [[ $(git -C "$SRC" cat-file -t "$blob" 2>/dev/null) == blob ]]; then return 0; fi
    return 1
}

# ---- conflicts -----------------------------------------------------------

# diff -u with each line numbered on both sides.
show_diff() {
    { diff -u -- "$1" "$2" 2>&1 || :; } | awk -v red="$RED" -v green="$GREEN" -v cyan="$CYAN" \
        -v dim="$DIM" -v reset="$RESET" -v old_label="$3" -v new_label="$4" '
        NR == 1 && /^--- /   { printf "%s--- %s%s\n", red, old_label, reset; next }
        NR == 2 && /^\+\+\+ / { printf "%s+++ %s%s\n", green, new_label, reset; next }
        /^@@ / {
            split($2, o, ","); split($3, n, ",")
            old = substr(o[1], 2) + 0; new = substr(n[1], 2) + 0
            printf "%s%s%s\n", cyan, $0, reset; next
        }
        /^-/  { printf "%s%5s %5s │ %s%s\n", red, old, "", $0, reset; old++; next }
        /^\+/ { printf "%s%5s %5s │ %s%s\n", green, "", new, $0, reset; new++; next }
        /^ /  { printf "%5s %5s │ %s\n", old, new, $0; old++; new++; next }
        { printf "%s%s%s\n", dim, $0, reset }'
}

# 0 to go ahead, 1 to keep the file. Asked on the terminal, so a redirected
# stdout still gets an answer; without a terminal the answer is no.
ask() {
    local verb=$1 target=$2 answer
    if ! { exec 3<>/dev/tty; } 2>/dev/null; then
        details "${YELLOW}no terminal to ask on; rerun in a terminal to choose, or with --force$RESET" >&2
        return 1
    fi
    while :; do
        printf '%s %s? [y] yes  [n] no, keep it and stop  [a] all, this and every later conflict: ' \
            "$verb" "$(tilde "$target")" >&3
        if ! IFS= read -r answer <&3; then
            printf '\n' >&3
            answer=n
        fi
        case ${answer,,} in
            y | yes)
                exec 3>&-
                return 0
                ;;
            n | no)
                exec 3>&-
                return 1
                ;;
            a | all)
                FORCE=1
                exec 3>&-
                return 0
                ;;
        esac
    done
}

# $1 Overwrite or Remove, $2 target, $3 label of the repository side, $4 its
# content (/dev/null for a removal). Returns to go ahead; stops on a no.
# Whatever goes ahead is marked, so its line says it came after a conflict.
conflict() {
    local verb=$1 target=$2
    CONFLICTED=1
    if ((FORCE)); then
        FORCED=$((FORCED + 1))
        return 0
    fi
    todo conflict "$(tilde "$target"): not what this repository installed"
    show_diff "$target" "$4" "$(tilde "$target") (installed)" "$3"
    if ask "$verb" "$target"; then
        FORCED=$((FORCED + 1))
        return 0
    fi
    stop "kept $(tilde "$target") as it is"
}

# ---- writes --------------------------------------------------------------

# $3 is the file's name in the report.
write_file() {
    local src=$1 dst=$2 name=$3 dir tmp
    dir=$(dirname -- "$dst")
    mkdir -p -- "$dir" || stop "could not create $(tilde "$dir")"
    tmp=$dst.new-$$
    # Never writable by group or others, whatever the checkout's mode: a
    # clone under umask 002 gives 664, and both shells skip a profile.d file
    # like that.
    if ! { cp -a -- "$src" "$tmp" && chmod go-w -- "$tmp"; }; then
        rm -f -- "$tmp"
        stop "could not write $(tilde "$dst")"
    fi
    # rename(2): a watcher never sees the path missing, and a link left by
    # an older install is replaced, not written through.
    if ! mv -fT -- "$tmp" "$dst"; then
        rm -f -- "$tmp"
        stop "could not replace $(tilde "$dst")"
    fi
    remember "$dst"
    if ((CONFLICTED)); then
        wrote "$name ${YELLOW}(overwritten after a conflict)$RESET"
    else
        wrote "$name"
    fi
    CONFLICTED=0
}

remove_file() {
    local target=$1 name=$2
    rm -f -- "$target" || stop "could not remove $(tilde "$target")"
    if [[ -n ${MANIFEST[$target]:-} ]]; then
        MANIFEST[$target]=""
        MANIFEST_DIRTY=1
    fi
    REMOVED=$((REMOVED + 1))
    if ((CONFLICTED)); then
        say "$RED-$RESET $name ${YELLOW}(removed after a conflict)$RESET"
    else
        say "$RED-$RESET $name"
    fi
    CONFLICTED=0
}

# A file the shells read from outside any repository before the repository
# took it in (shell/debug.sh was ~/.config/debug-max/debug-max.sh). It goes,
# its directory with it once empty, when it is still a version this
# repository has; one changed by hand stays, and is pointed out.
retire_file() {
    local rel=$1 dst=$2 name
    name=$(tilde "$dst")
    [[ -e $dst ]] || return 0
    if ! ours "$dst" "$SRC/$rel"; then
        NOTES+=("$name is no longer read by the shells ($rel took its place) and was changed by hand, so it stays")
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "stale $name ($rel took its place)"
        return 0
    fi
    remove_file "$dst" "$name"
    rmdir -- "${dst%/*}" 2>/dev/null || :
}

# Older installs linked into the checkout; such a link is ours to replace.
old_link() {
    [[ -L $1 && $(readlink -f -- "$1" 2>/dev/null) == "$SRC"/* ]]
}

pending() {
    GROUP_TODO=$((GROUP_TODO + 1))
    DRIFT=1
    look "$1"
}

# ---- steps ---------------------------------------------------------------

# Overwritten on every run: files this repository authors and nothing else
# writes. $3 names the file in its group's tree.
mirror_file() {
    local rel=$1 src=$SRC/$1 dst=$2 name=${3:-$(tilde "$2")}
    [[ -f $src ]] || stop "the source $rel is missing from the checkout"
    if [[ -d $dst && ! -L $dst ]]; then stop "$(tilde "$dst") is a directory where $rel should go"; fi
    if [[ -e $dst ]] && ! old_link "$dst" && cmp -s -- "$src" "$dst"; then
        if [[ -f $dst && ! -L $dst && -n $(find "$dst" -maxdepth 0 -perm /022 2>/dev/null) ]]; then
            if [[ $MODE == check ]]; then
                pending "writable by others: $name"
                return 0
            fi
            chmod go-w -- "$dst" || stop "could not change the mode of $(tilde "$dst")"
            say "$GREEN+$RESET $name is no longer writable by others"
        fi
        if [[ $MODE == install ]]; then remember "$dst"; fi
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        if [[ ! -e $dst && ! -L $dst ]]; then
            pending "missing $name"
        elif old_link "$dst" || ours "$dst" "$src"; then
            pending "behind $name"
        else
            pending "conflict: $name"
        fi
        return 0
    fi
    if [[ -e $dst || -L $dst ]] && ! old_link "$dst" && ! ours "$dst" "$src"; then
        conflict Overwrite "$dst" "$rel (repository)" "$src"
    fi
    write_file "$src" "$dst" "$name"
}

# Every path the repository had under a directory, at any commit: a prune
# only touches files this repository put there.
history_paths() {
    local rel=$1
    ((IN_GIT)) || return 0
    {
        git -C "$SRC" log --all --format= --name-only --no-renames -- "$rel" 2>/dev/null || :
        git -C "$SRC" ls-files -- "$rel" 2>/dev/null || :
    } | awk -v prefix="$rel/" 'index($0, prefix) == 1 { print substr($0, length(prefix) + 1) }'
}

# File by file, never swapped whole, so a program watching the directory
# sees writes rather than a vanished directory. Files the repository dropped
# go; files it never installed (kitty's current-theme.conf) stay.
mirror_dir() {
    local rel=$1 src=$SRC/$1 dst=$2 r t
    local -A known=()
    [[ -d $src ]] || stop "the source $rel is missing from the checkout"
    if old_link "$dst"; then
        if [[ $MODE == check ]]; then
            pending "behind $(tilde "$dst") (still a link from an older install)"
            return 0
        fi
        rm -f -- "$dst" || stop "could not remove the old link $(tilde "$dst")"
    elif [[ -e $dst && ! -d $dst ]]; then
        stop "$(tilde "$dst") is not a directory; move it away and run this again"
    fi
    while IFS= read -r -d '' -u 4 r; do
        mirror_file "$rel/${r#./}" "$dst/${r#./}" "${r#./}"
    done 4< <(cd -- "$src" && find . -mindepth 1 \( -type f -o -type l \) -print0 | LC_ALL=C sort -z)

    [[ -d $dst ]] || return 0
    while IFS= read -r r; do known[$r]=1; done < <(history_paths "$rel")
    while IFS= read -r -d '' -u 4 r; do
        r=${r#./}
        t=$dst/$r
        [[ -e $src/$r ]] && continue
        if [[ -z ${known[$r]:-} && -z ${MANIFEST[$t]:-} ]]; then
            look "left $r: not from this repository"
            continue
        fi
        if [[ $MODE == check ]]; then
            if ours "$t"; then
                pending "stale $r"
            else
                pending "conflict: $r (gone from the repository and changed since)"
            fi
            continue
        fi
        if ! ours "$t"; then
            conflict Remove "$t" "/dev/null (removed from the repository)" /dev/null
        fi
        remove_file "$t" "$r"
    done 4< <(cd -- "$dst" && find . -mindepth 1 \( -type f -o -type l \) -print0 | LC_ALL=C sort -z)
}

# Copied once, then left alone: p10k configure rewrites the file, and a link
# would let it write through into the checkout. Copy a change back to keep it.
seed_file() {
    local rel=$1 src=$SRC/$1 dst=$2 name
    name=$(tilde "$dst")
    if old_link "$dst"; then
        if [[ $MODE == check ]]; then
            pending "behind $name (still a link from an older install)"
            return 0
        fi
        rm -f -- "$dst" || stop "could not remove the old link $name"
    fi
    if [[ -e $dst ]]; then
        if ! cmp -s -- "$src" "$dst"; then
            NOTES+=("$name differs from $rel and is left alone; copy it back into $rel to keep the change")
        fi
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "missing $name (seeded once)"
        return 0
    fi
    write_file "$src" "$dst" "$name"
}

# Only adds what the tool's file lacks (settings.py): the tool, and
# ai-global-config for its approval settings, write to the same file.
settings_file() {
    local rel=$1 dst=$2 name out status=0 added kept
    name=$(tilde "$dst")
    out=$(python3 "$SRC/settings.py" --check "$SRC/$rel" "$dst" 2>&1) || status=$?
    if ((status)); then
        if ((status == 3)); then
            unsure "$name lacks the settings of $rel, because Python's tomlkit is not installed"
        else
            broken "the settings of $rel are not in $name: ${out##*$'\n'}"
        fi
        return 0
    fi
    kept=$(sed -n 's/^~ //p' <<<"$out")
    if [[ -n $kept ]]; then NOTES+=("$name keeps its own value of: ${kept//$'\n'/, }"); fi
    added=$(grep -c '^+ ' <<<"$out" || :)
    if ((added == 0)); then
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "missing $added settings in $name"
        return 0
    fi
    if [[ -f $dst ]]; then cp -p -- "$dst" "$dst.bak-$STAMP" || stop "could not back up $name"; fi
    python3 "$SRC/settings.py" "$SRC/$rel" "$dst" >/dev/null || stop "could not write $name"
    wrote "$added settings added to $name"
    if [[ -f $dst.bak-$STAMP ]]; then say "  ${DIM}the previous file is $(tilde "$dst.bak-$STAMP")$RESET"; fi
}

# A checkout without the executable bit (core.fileMode=false, an archive)
# still gives an el that runs.
ensure_executable() {
    [[ -x $1 ]] && return 0
    if [[ $MODE == check ]]; then
        pending "behind $(tilde "$1") (not executable)"
        return 0
    fi
    chmod 755 -- "$1" || stop "could not make $(tilde "$1") executable"
    say "$GREEN+$RESET made $(tilde "$1") executable"
}

# gdb reads exactly one user init file, so gdb is asked which. The block at
# its top records where pwndbg's gdbinit.py is and sources presets.py. A raw
# pwndbg source line (pwndbg's setup.sh appends one) moves into the block and
# the inline debug-max block that predates gdb/debug-max.gdb is dropped.
# Other blocks stay; a symlinked init file or markers out of order are left
# alone.
#
# The scan counts the blocks gdb closes with "end": a source line inside one
# (define init-pwndbg ... end) runs with its block and stays in it. The
# bodies of python, guile and document are not gdb commands, so nothing in
# them opens a block. Rewriting, it exits 3 on a marker out of order or
# unclosed instead of dropping everything after it.
# shellcheck disable=SC2016 # an awk program: its $0 is awk's
GDB_SCAN='
function track(line) {
    if (text) {
        if (line ~ /^[[:space:]]*end[[:space:]]*$/) { text = 0; depth-- }
        return
    }
    if (line ~ /^[[:space:]]*end[[:space:]]*$/) { if (depth > 0) depth--; return }
    if (line ~ /^[[:space:]]*(python|guile)[[:space:]]*$/ || line ~ /^[[:space:]]*document([[:space:]]|$)/) { text = 1; depth++; return }
    if (line ~ /^[[:space:]]*(define|if|while|commands)([[:space:]]|$)/) depth++
}
mode == "find" {
    if (depth == 0 && $0 ~ pw_line) { print; exit }
    track($0)
    next
}
$0 == begin { if (ours) bad = 1; ours = 1; next }
ours { if ($0 == end) ours = 0; next }
$0 == end { bad = 1 }
dbg_ok && $0 ~ dbg_begin { if (dbg) bad = 1; dbg = 1; next }
dbg { if ($0 ~ dbg_end) dbg = 0; next }
depth == 0 && $0 ~ pw_line { next }
{ track($0) }
!started && /^[[:space:]]*$/ { next }
{ if (!started) { print ""; started = 1 } print }
END { if (mode != "find" && (ours || dbg || bad)) exit 3 }
'
gdb_presets() {
    local help init raw recorded pwndbg="" candidate block new tmp status=0
    local -a candidates=()
    local begin="# >>> dotfiles-terminal gdb presets >>>"
    local end="# <<< dotfiles-terminal gdb presets <<<"
    local dbg_begin='^# ===== debug-max [(]managed[)]'
    local dbg_end='^# ===== end debug-max =====$'
    local pw_line='^[[:space:]]*source[[:space:]]+.*pwndbg/gdbinit[.]py[[:space:]]*$'
    local dbg_ok=0 moved=0
    command -v gdb >/dev/null 2>&1 || return 0
    help=$(gdb --help 2>/dev/null) || help=""
    init=$(sed -n 's/^ *\* user-specific init file: *//p' <<<"$help")
    init=${init%%$'\n'*}
    if [[ -z $init ]]; then
        init=$CONFIG/gdb/gdbinit
        [[ -f $init ]] || init=$HOME/.gdbinit
    fi
    if [[ -f $init ]]; then
        if [[ $(grep -cxF -- "$begin" "$init" || :) != "$(grep -cxF -- "$end" "$init" || :)" ]]; then
            unsure "$(tilde "$init") has an unpaired gdb presets marker, so it was left alone"
            return 0
        fi
        if grep -qE -- "$dbg_begin" "$init"; then
            if grep -qE -- "$dbg_end" "$init"; then
                dbg_ok=1
            else
                unsure "$(tilde "$init") has a debug-max block without its end marker; that block stays"
            fi
        fi
        raw=$(awk -v mode=find -v pw_line="$pw_line" "$GDB_SCAN" "$init" || :)
        if [[ -n $raw ]]; then
            moved=1
            raw=$(sed -E 's/^[[:space:]]*source[[:space:]]+//; s/[[:space:]]+$//' <<<"$raw")
            candidates+=("${raw/#\~/$HOME}")
        fi
        recorded=$(sed -n 's/^python gdb_presets_pwndbg_source = "\(.*\)"$/\1/p' "$init")
        recorded=${recorded%%$'\n'*}
        if [[ -n $recorded ]]; then candidates+=("$recorded"); fi
    fi
    # A git checkout (pwndbg's own way, on any distribution), then Arch's
    # package.
    candidates+=("$HOME/pwndbg/gdbinit.py" /usr/share/pwndbg/gdbinit.py)
    for candidate in "${candidates[@]}"; do
        if [[ -f $candidate ]]; then
            pwndbg=$candidate
            break
        fi
    done
    # A path the init file named is kept while it is missing (pwndbg being
    # rebuilt); only the two defaults are dropped when absent.
    if [[ -z $pwndbg && ${#candidates[@]} -gt 2 ]]; then pwndbg=${candidates[0]}; fi
    if [[ $pwndbg == *[\"\\]* ]]; then
        unsure "pwndbg's path $pwndbg has a quote or backslash, so it is not recorded and gdb runs without pwndbg"
        pwndbg=""
    fi
    if [[ -z $pwndbg ]]; then NO_PWNDBG=1; fi
    block=$begin$'\n'
    if [[ -n $pwndbg ]]; then block+="python gdb_presets_pwndbg_source = \"$pwndbg\""$'\n'; fi
    block+="source $CONFIG/gdb/presets.py"$'\n'$end
    if [[ -L $init ]]; then
        unsure "$(tilde "$init") is a symlink and was left alone; put this block at its top by hand: ${block//$'\n'/ | }"
        return 0
    fi
    new=$WORK/gdbinit
    {
        printf '%s\n' "$block"
        if [[ -f $init ]]; then
            awk -v mode=rewrite -v begin="$begin" -v end="$end" -v dbg_ok="$dbg_ok" \
                -v dbg_begin="$dbg_begin" -v dbg_end="$dbg_end" -v pw_line="$pw_line" \
                "$GDB_SCAN" "$init" || status=$?
        fi
    } >"$new"
    if ((status == 3)); then
        unsure "$(tilde "$init") has a gdb presets or debug-max marker out of order or unclosed, so it was left alone"
        return 0
    elif ((status)); then
        stop "could not read $(tilde "$init")"
    fi
    if [[ -f $init ]] && cmp -s -- "$new" "$init"; then
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "behind the presets block in $(tilde "$init")"
        return 0
    fi
    mkdir -p -- "$(dirname -- "$init")" || stop "could not create the directory of $(tilde "$init")"
    tmp=$(mktemp "$init.new-XXXXXX") || stop "could not write beside $(tilde "$init")"
    cat -- "$new" >"$tmp" || stop "could not write $(tilde "$tmp")"
    if [[ -f $init ]]; then
        chmod --reference="$init" -- "$tmp" || :
        cp -p -- "$init" "$init.bak-$STAMP" || stop "could not back up $(tilde "$init")"
    fi
    mv -fT -- "$tmp" "$init" || stop "could not replace $(tilde "$init")"
    wrote "presets block in $(tilde "$init")${pwndbg:+, pwndbg at $(tilde "$pwndbg")}"
    if [[ -f $init.bak-$STAMP ]]; then say "  ${DIM}the previous file is $(tilde "$init.bak-$STAMP")$RESET"; fi
    if ((moved)); then say "  ${DIM}its own pwndbg source line moved into the block$RESET"; fi
    if ((dbg_ok)); then say "  ${DIM}the inline debug-max block dropped; it is $(tilde "$CONFIG/gdb/debug-max.gdb") now$RESET"; fi
}

# Included, not linked, so ~/.gitconfig keeps the identity and its own
# entries still override. The path points into this checkout: run this again
# after moving it.
git_include() {
    local include=$SRC/git/gitconfig
    local included
    included=$(git config --global --get-all include.path 2>/dev/null || :)
    if grep -qxF -- "$include" <<<"$included"; then
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "missing the include of $(tilde "$include") in the global git config"
        return 0
    fi
    git config --global --add include.path "$include" || stop "could not add $(tilde "$include") to the global git config"
    wrote "included $(tilde "$include") from the global git config"
}

# irb's completion dialog, its show_doc and ri all read ri data. rdoc writes
# the helpers' part, from the comments in irb/irbrc, into ri's home store,
# beside whatever is there; $STATE/irb-docs records which irbrc it came from.
irb_docs() {
    local store=$HOME/.rdoc stamp=$STATE/irb-docs blob
    command -v rdoc >/dev/null 2>&1 || return 0
    [[ -d $store ]] || store=$(xdg_dir XDG_DATA_HOME "$HOME/.local/share")/rdoc
    blob=$(blob_of "$SRC/irb/irbrc") || return 0
    if [[ -f $store/IrbHelpers/cdesc-IrbHelpers.ri && -r $stamp && $(<"$stamp") == "$blob" ]]; then
        same
        return 0
    fi
    if [[ $MODE == check ]]; then
        pending "behind the irb helpers' documentation in $(tilde "$store")"
        return 0
    fi
    # rdoc takes a file for Ruby by its extension.
    mkdir -p -- "$WORK/irb" || stop "could not create $WORK/irb"
    cp -- "$SRC/irb/irbrc" "$WORK/irb/irbrc.rb" || stop "could not copy irb/irbrc"
    if ! (cd -- "$WORK/irb" && RDOCOPT='' rdoc --ri --quiet --force-update irbrc.rb) >/dev/null 2>&1; then
        broken "rdoc could not write the irb helpers' documentation into $(tilde "$store")"
        return 0
    fi
    printf '%s\n' "$blob" >"$stamp" || stop "could not write $(tilde "$stamp")"
    wrote "the irb helpers' documentation in $(tilde "$store")"
}

# sudo looks for commands only in its secure_path, so `sudo el` needs a
# root-owned copy there. Printed, never run: this script does not use sudo.
el_root_copy() {
    local why="is missing"
    if [[ -f $ROOT_EL ]] && cmp -s -- "$SRC/bin/el" "$ROOT_EL"; then return 0; fi
    if [[ -e $ROOT_EL ]]; then why="differs from bin/el"; fi
    UNDONE+=("sudo el: $ROOT_EL $why; run: sudo install -m 0755 -o root -g root '$SRC/bin/el' $ROOT_EL")
    if [[ $MODE == check ]]; then DRIFT=1; fi
    todo "sudo el" "$ROOT_EL $why, and only you can put it there:"
    details "sudo install -m 0755 -o root -g root '$SRC/bin/el' $ROOT_EL"
}

# Each tool below powers one feature, and each feature does without it.
doctor() {
    local tool families
    local -a missing=()
    for tool in "eza:el" "fzf:Ctrl-R and Ctrl-T in zsh" "tmux:tmux.conf" \
        "gdb:the gdb presets" "node:the node REPL helpers" "iex:the IEx helpers" "irb:the irb helpers" \
        "luajit:the LuaJIT REPL helpers" \
        "yazi:yazi/theme.toml" "gh:git credentials for GitHub" \
        "jq:the status lines of the AI tools"; do
        command -v "${tool%%:*}" >/dev/null 2>&1 || missing+=("${tool%%:*} (${tool#*:})")
    done
    if ((NO_PWNDBG)); then missing+=("pwndbg in ~/pwndbg or /usr/share/pwndbg (gdb runs plain)"); fi
    # In WSL the terminal takes yanks itself, and its fonts are Windows'.
    if ((WSL)); then
        info fonts "install CaskaydiaCove Nerd Font in Windows and choose it in the terminal, or the icons show as boxes"
    elif ! command -v wl-copy >/dev/null 2>&1; then
        missing+=("wl-copy (tmux and zsh vi-mode yanks)")
    fi
    if ((! WSL)) && command -v fc-list >/dev/null 2>&1; then
        families=$(fc-list : family 2>/dev/null || :)
        for tool in "CaskaydiaCove Nerd Font Mono" "Pretendard"; do
            grep -qiF -- "$tool" <<<"$families" || missing+=("font $tool (kitty and Ghostty)")
        done
    fi
    if ((${#missing[@]} == 0)); then
        ok doctor "every optional tool is present"
    else
        skip doctor "${#missing[@]} optional tools are missing; each feature does without its tool"
        details "${missing[@]}"
    fi
}

# ---- the run -------------------------------------------------------------

STEP_KIND=() STEP_SRC=() STEP_DST=()
step() {
    STEP_KIND+=("$1")
    STEP_SRC+=("$2")
    STEP_DST+=("$3")
}

# Directories first, then the single files as one group: files that others
# source come before the files sourcing them (zsh/config and shell before
# zshrc, repl.js before node.sh), so a stopped run leaves no file pointing at
# one not installed yet.
step dir zsh/config "$CONFIG/zsh"
step dir shell "$CONFIG/shell"
if ((! WSL)) || command -v kitty >/dev/null 2>&1; then step dir kitty "$CONFIG/kitty"; fi
if command -v ghostty >/dev/null 2>&1; then
    ghostty_version=$(version_of ghostty +version)
    if [[ $ghostty_version =~ ^([0-9]+)\.([0-9]+) ]] && ((BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && BASH_REMATCH[2] >= 4))); then
        step dir ghostty "$CONFIG/ghostty"
    else
        NOTES+=("Ghostty ${ghostty_version:-unknown}: skipped its files because the cursor shader and equal padding need 1.4 or newer")
    fi
fi
# It paints the logo in Arch's blue; elsewhere fastfetch's own output is right.
if [[ $DISTRO == arch ]]; then step dir fastfetch "$CONFIG/fastfetch"; fi
step dir yazi "$CONFIG/yazi"
step file node/repl.js "$CONFIG/node/repl.js"
# NODE_OPTIONS reaches every node, scripts included; repl.js defines nothing
# outside an interactive REPL.
step file node/node.sh "$CONFIG/profile.d/node.sh"
step file luajit/repl.lua "$CONFIG/luajit/repl.lua"
step file luajit/luajit.sh "$CONFIG/profile.d/luajit.sh"
# File by file: mirroring the directory would prune a gdbinit kept there.
step file gdb/presets.py "$CONFIG/gdb/presets.py"
step file gdb/debug-max.gdb "$CONFIG/gdb/debug-max.gdb"
step file tmux/tmux.conf "$CONFIG/tmux/tmux.conf"
step exe bin/el "$HOME/.local/bin/el"
step exe cnum/cnum.rkt "$HOME/.local/bin/cnum"
step file npm/npmrc "$HOME/.npmrc"
step file claude/statusline-colors.sh "$HOME/.claude/statusline-colors.sh"
step file claude/statusline-command.sh "$HOME/.claude/statusline-command.sh"
step file claude/themes/spaceduck.json "$HOME/.claude/themes/spaceduck.json"
step file agy/statusline-command.sh "$HOME/.gemini/antigravity-cli/statusline-command.sh"
step file codex/statusline.py "$HOME/.codex/statusline.py"
step file opencode/plugins/terminal-status/codex.ts "$CONFIG/opencode/plugins/terminal-status/codex.ts"
step file opencode/plugins/terminal-status/limits.ts "$CONFIG/opencode/plugins/terminal-status/limits.ts"
step file opencode/plugins/terminal-status/index.ts "$CONFIG/opencode/plugins/terminal-status/index.ts"
step file opencode/plugins/terminal-status/tui.tsx "$CONFIG/opencode/plugins/terminal-status/tui.tsx"
step file iex/iex.exs "$HOME/.iex.exs"
step file irb/irbrc "$HOME/.irbrc"
step file zsh/zshenv "$HOME/.zshenv"
step file zsh/zprofile "$HOME/.zprofile"
step file zsh/zshrc "$HOME/.zshrc"
step file bash/bashrc "$HOME/.bashrc"
step gone shell/debug.sh "$HOME/.config/debug-max/debug-max.sh"
step seed zsh/p10k.zsh "$HOME/.p10k.zsh"
# After the files these settings name.
step settings claude/settings.json "$HOME/.claude/settings.json"
step settings agy/settings.json "$HOME/.gemini/antigravity-cli/settings.json"
step settings codex/config.toml "$HOME/.codex/config.toml"
step settings opencode/cli.json "$CONFIG/opencode/cli.json"
step gdb "" "the gdb presets block"
step git git/gitconfig "the global git include"
step ri irb/irbrc "the irb helpers' documentation"
step el bin/el "the root copy of el in $ROOT_EL"

# The group a step is reported in: its own directory, "home files" for
# the single files, "AI tool settings" for the merged ones, "gdb, git and irb"
# for the three managed entries.
group_of() {
    case ${STEP_KIND[$1]} in
        dir) tilde "${STEP_DST[$1]}" ;;
        file | exe | seed | gone) printf 'home files' ;;
        settings) printf 'AI tool settings' ;;
        gdb | git | ri) printf 'gdb, git and irb' ;;
        *) printf '' ;;
    esac
}

run_step() {
    local i=$1
    case ${STEP_KIND[i]} in
        file) mirror_file "${STEP_SRC[i]}" "${STEP_DST[i]}" ;;
        exe)
            mirror_file "${STEP_SRC[i]}" "${STEP_DST[i]}"
            if [[ -e ${STEP_DST[i]} ]]; then ensure_executable "${STEP_DST[i]}"; fi
            ;;
        dir) mirror_dir "${STEP_SRC[i]}" "${STEP_DST[i]}" ;;
        seed) seed_file "${STEP_SRC[i]}" "${STEP_DST[i]}" ;;
        settings) settings_file "${STEP_SRC[i]}" "${STEP_DST[i]}" ;;
        gone) retire_file "${STEP_SRC[i]}" "${STEP_DST[i]}" ;;
        gdb) gdb_presets ;;
        git) git_include ;;
        ri) irb_docs ;;
        el) el_root_copy ;;
    esac
}

finish() {
    local code=$1 i count
    local -a rest=()
    FINISHING=1
    trap - ERR INT TERM
    if [[ $MODE == install ]] && ! save_manifest; then
        BROKEN+=("what was installed is not recorded in $(tilde "$MANIFEST_FILE")")
        failed record "${BROKEN[-1]}"
    fi
    for i in "${NOTES[@]}"; do info note "$i"; done
    if ((STEP >= ${#STEP_KIND[@]})); then doctor; fi
    if [[ -n $WORK ]]; then rm -rf -- "$WORK"; fi

    echo
    count="$INSTALLED written, $UNCHANGED unchanged"
    ((REMOVED)) && count+=", $REMOVED removed"
    if [[ $MODE == check ]]; then
        if ((${#BROKEN[@]})); then
            failed check "${#BROKEN[@]} could not be checked"
            exit 1
        elif ((DRIFT || ${#PROBLEMS[@]})); then
            todo check "run ./install.sh to apply"
            exit 1
        fi
        ok check "everything installed is current"
        exit "$code"
    fi
    if ((code != 0 && STEP < ${#STEP_KIND[@]})); then
        for ((i = STEP; i < ${#STEP_KIND[@]}; i++)); do
            case ${STEP_KIND[i]} in
                dir | file | exe | seed | settings | gone) rest+=("$(tilde "${STEP_DST[i]}")") ;;
                *) rest+=("${STEP_DST[i]}") ;;
            esac
        done
        failed install "$INSTALLED written before the stop; not done:"
        details "${rest[@]}" >&2
    elif ((${#BROKEN[@]})); then
        code=1
        failed install "${#BROKEN[@]} not done ($count)"
        details "${BROKEN[@]}" "${UNDONE[@]}" >&2
    elif ((${#UNDONE[@]})); then
        code=1
        todo install "left undone ($count); see above"
    elif ((WARNINGS)); then
        warn install "in place, but look at the lines marked ! or WARN ($count)"
    else
        ok install "everything is in place ($count) in ${SECONDS}s"
    fi
    exit "$code"
}

stop() {
    if [[ -n $GROUP_LABEL ]]; then
        failed "$GROUP_LABEL" "stopped after $GROUP_WROTE written"
        details "${GROUP_LINES[@]}" >&2
    fi
    failed stopped "$1"
    finish 1
}

# Inside a command substitution the caller sees the failure and decides;
# only the script's own shell stops the run.
# shellcheck disable=SC2329 # called from the ERR trap
on_error() {
    local code=$? line=$1 command=$2
    if ((BASH_SUBSHELL > 0)); then exit "$code"; fi
    if ((FINISHING)); then exit 1; fi
    stop "'$command' failed with status $code (install.sh line $line)"
}

if [[ -z ${DOTFILES_UPDATED:-} ]]; then
    if [[ $MODE == check ]]; then
        title dotfiles-terminal "checking ~"
    elif [[ -f $MANIFEST_FILE ]]; then
        title dotfiles-terminal "updating ~"
    else
        title dotfiles-terminal "installing into ~"
    fi
fi
update_checkout
# Packages before the premise: on a fresh machine they are what meets it.
if [[ $MODE == check ]]; then
    "$SRC/packages.sh" --check || true
else
    packages_status=0
    "$SRC/packages.sh" || packages_status=$?
    case $packages_status in
        0) ;;
        # It has said so itself; the run is not a clean one either.
        3) WARNINGS=$((WARNINGS + 1)) ;;
        *)
            failed install "the packages did not install; nothing was written"
            exit 1
            ;;
    esac
fi
check_premise
if ((${#PROBLEMS[@]})); then
    if [[ $MODE == install ]]; then
        failed premise "the premise is not met; nothing was written"
        details "${PROBLEMS[@]}" >&2
        exit 1
    fi
    failed premise "the premise is not met"
    details "${PROBLEMS[@]}" >&2
else
    premise_line
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-terminal.XXXXXX")
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR
trap 'stop "interrupted"' INT TERM

load_manifest
if [[ $MODE == install ]]; then
    mkdir -p -- "$STATE" || stop "could not create $(tilde "$STATE")"
    exec 9>"$STATE/lock"
    flock -n 9 || stop "another ./install.sh is running"
fi

current=""
for ((STEP = 0; STEP < ${#STEP_KIND[@]}; STEP++)); do
    label=$(group_of "$STEP")
    if [[ $label != "$current" ]]; then
        [[ -n $current ]] && group_close
        current=$label
        [[ -n $current ]] && group_open "$current"
    fi
    run_step "$STEP"
done
[[ -n $current ]] && group_close
finish 0
