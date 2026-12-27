#!/usr/bin/env bash
# Claude Code status line, laid out as Neovim's lualine: the model and the
# reasoning effort at the two ends, the place at the left, the usage at the
# right. Only the two ends and the git state, coloured as in the p10k prompt,
# have a background; elsewhere each part has text of its own colour.
# statusline-colors.sh chooses those colours from the terminal's.

# The width of a name is counted in characters, not bytes.
export LC_ALL=C.UTF-8

# Claude Code keeps four columns of the terminal for its own spacing.
max_width=$((${COLUMNS:-100} - 4))
alert_percent=80
session_width=40
short_session_width=20
# The columns of the bar before a percentage, and of the one that keeps the line whole.
bar_width=10
narrow_bar_width=5
# Shorter than refreshInterval in settings.json: Claude Code cancels a run that
# is still going when the next one starts.
git_timeout=1

# Colours are roles, numbered as the terminal's colours that play them by default
# (docs/status-line-colors.md). Give two parts that may touch different roles.
model_color=4
clean_color=2
changed_color=3
conflict_color=1
place_color=5
pr_color=3
session_color=6
context_color=4
five_hour_color=2
week_color=3
effort_color=5
alert_color=1
quiet_color=8

here=${BASH_SOURCE[0]%"${BASH_SOURCE[0]##*/}"}
# shellcheck source=claude/statusline-colors.sh
. "${here:-./}statusline-colors.sh" || exit 1

divider=╱
bar_full=━
bar_half=╾
bar_empty=─

# Nerd Font glyphs, as UTF-8 bytes so that any locale prints them.
end_left=$'\xee\x82\xb0'          # U+E0B0
end_same=$'\xee\x82\xb1'          # U+E0B1
end_right=$'\xee\x82\xb2'         # U+E0B2
model_icon=$'\xf3\xb0\x9a\xa9'    # U+F06A9
home_icon=$'\xf3\xb0\x8b\x9c'     # U+F02DC
folder_icon=$'\xf3\xb0\x89\x8b'   # U+F024B
branch_icon=$'\xee\x82\xa0'       # U+E0A0
behind_icon=$'\xef\x81\xa3'       # U+F063
ahead_icon=$'\xef\x81\xa2'        # U+F062
stash_icon=$'\xef\x80\x9c'        # U+F01C
conflict_icon=$'\xef\x81\xb1'     # U+F071
staged_icon=$'\xef\x83\xbe'       # U+F0FE
unstaged_icon=$'\xef\x85\x8b'     # U+F14B
untracked_icon=$'\xef\x81\x99'    # U+F059
pr_icon=$'\xef\x90\x87'           # U+F407
approved_icon=$'\xf3\xb0\x97\xa0' # U+F05E0
changes_icon=$'\xf3\xb0\x85\x99'  # U+F0159
pending_icon=$'\xf3\xb0\x85\x90'  # U+F0150
draft_icon=$'\xf3\xb0\xb2\xb6'    # U+F0CB6

# Control characters are removed: a directory or branch name must not be able
# to send escape sequences to the terminal.
fields=$(jq -r '
    def whole: if type == "number" then floor else "" end;
    [ .workspace.current_dir // .cwd // "",
      .model.display_name // "",
      .effort.level // "",
      (.fast_mode // false),
      (.context_window.total_input_tokens | whole),
      (.context_window.context_window_size | whole),
      (.context_window.used_percentage | whole),
      (.rate_limits.five_hour.used_percentage | whole),
      (.rate_limits.five_hour.resets_at | whole),
      (.rate_limits.seven_day.used_percentage | whole),
      (.rate_limits.seven_day.resets_at | whole),
      .pr.number // "",
      .pr.review_state // "",
      .session_name // "",
      # The second line of the other tools: pairs of a colour and a text.
      ([.notes[]? | map(tostring | gsub("[[:cntrl:]]"; "")) | join("\u001d")] | join("\u001e"))
    ] | map(tostring | gsub("[\u0000-\u001c\u001f\u007f-\u009f]"; "")) | join("\u001f")') || exit 1
IFS=$'\x1f' read -r cwd model effort fast tokens capacity context \
    five_hour five_hour_reset seven_day seven_day_reset pr pr_state session notes <<<"$fields"

# Characters two columns wide: CJK, full-width forms and emoji.
wide_ranges=$'\u1100-\u115f\u2e80-\ua4cf\ua960-\ua97f\uac00-\ud7a3\uf900-\ufaff'
wide_ranges+=$'\ufe30-\ufe6f\uff01-\uff60\uffe0-\uffe6\U0001f300-\U0001faff'

# The columns $1 takes, in "columns".
count_columns() {
    local wide=${1//[!$wide_ranges]/}
    columns=$((${#1} + ${#wide}))
}

# $1 cut to $2 columns, in "cut".
cut_to() {
    cut=$1
    count_columns "$cut"
    ((columns <= $2)) && return
    while ((columns >= $2)); do
        cut=${cut%?}
        count_columns "$cut"
    done
    cut=${cut%"${cut##*[! ]}"}…
}

# A side of the line is built as coloured text and its width in columns.
# background is empty outside the filled parts.
text=
width=0
background=
put() {
    text+=$'\e[0;'"$1m$2"
    count_columns "$2"
    ((width += columns))
}
# $1 in the text and fill colours of role $2.
write_on() {
    local ground
    code_of "${filled[$2]}"
    ground=$code
    if ((ink[$2] == 17)); then
        put "1;7;$ground" "$1"
    else
        code_of "${ink[$2]}"
        put "1;$((ground + 10));$code" "$1"
    fi
}
write_filled() { write_on "$1" "$background"; }
# Bold, or on a fill where the role's colour only shows up as one.
write_accent() {
    if ((color[$1] != filled[$1])) || [[ $1 == "$alert_color" && -n $alert_filled ]]; then
        write_on "$2" "$1"
    else
        code_of "${color[$1]}"
        put "1;$code" "$2"
    fi
}
write_plain() {
    code_of "${color[$1]}"
    put "$code" "$2"
}

# The arrow at the end of a fill.
write_edge() {
    code_of "${filled[$1]}"
    put "$code" "$2"
}

# Starts a part filled with the colour of role $1. An arrow in the colour of a
# filled part before it ends that one.
fill() {
    local last=$background before
    background=$1
    [[ -n $last ]] || return
    code_of "${filled[last]}"
    before=$code
    code_of "${filled[background]}"
    if ((filled[last] == filled[background])); then
        write_filled "$end_same"
    elif ((filled[background] == 16)); then
        put "7;39;$((before + 10))" "$end_left"
    else
        put "$((code + 10));$before" "$end_left"
    fi
}

# Starts a part without a background: an arrow ends a filled part before it,
# and a divider stands between two plain parts.
next_left() {
    if [[ -n $background ]]; then
        write_edge "$background" "$end_left"
        background=
    elif ((width)); then
        write_plain "$quiet_color" " $divider"
    fi
}

time_left() {
    local seconds=$(($1 - EPOCHSECONDS))
    ((seconds > 0)) || seconds=0
    if ((seconds >= 86400)); then
        printf '%dd %dh' $((seconds / 86400)) $((seconds % 86400 / 3600))
    elif ((seconds >= 3600)); then
        printf '%dh %dm' $((seconds / 3600)) $((seconds % 3600 / 60))
    else
        printf '%dm' $((seconds / 60))
    fi
}

short_count() {
    if (($1 >= 1000000)); then
        local tenths=$(($1 / 100000))
        printf '%d' $((tenths / 10))
        ((tenths % 10)) && printf '.%d' $((tenths % 10))
        printf 'M'
    else
        printf '%dk' $(($1 / 1000))
    fi
}

branch=''
behind=0 ahead=0 stashes=0 conflicted=0 staged=0 unstaged=0 untracked=0
read_git() {
    local status line changes commit=''
    status=$(GIT_OPTIONAL_LOCKS=0 timeout "$git_timeout" git -C "$cwd" \
        -c core.fsmonitor=false status --porcelain=v2 --branch --show-stash 2>/dev/null)
    case $? in
        0) ;;
        124)
            branch='...'
            return
            ;;
        *) return ;;
    esac
    while IFS= read -r line; do
        case $line in
            '# branch.oid '*) commit=${line#\# branch.oid } ;;
            '# branch.head '*) branch=${line#\# branch.head } ;;
            '# branch.ab '*)
                read -r ahead behind <<<"${line#\# branch.ab }"
                ahead=${ahead#+} behind=${behind#-}
                ;;
            '# stash '*) stashes=${line#\# stash } ;;
            [12]' '*)
                changes=${line:2:2}
                [[ ${changes:0:1} == . ]] || ((staged += 1))
                [[ ${changes:1:1} == . ]] || ((unstaged += 1))
                ;;
            'u '*) ((conflicted += 1)) ;;
            '? '*) ((untracked += 1)) ;;
        esac
    done <<<"$status"
    [[ $branch == '(detached)' ]] && branch="@${commit:0:8}"
    branch=${branch//[[:cntrl:]]/}
}

fill_git() {
    if ((conflicted)); then
        fill "$conflict_color"
    elif ((staged || unstaged)); then
        fill "$changed_color"
    else
        fill "$clean_color"
    fi
}

# $1 is full or short: short leaves out the parent directories and cuts the
# session name shorter.
build_place() {
    local dir=$cwd name=${cwd##*/} parents='' icon=$folder_icon state_icon='' state_color=$pr_color
    local name_width=$session_width
    [[ $1 == short ]] && name_width=$short_session_width
    text='' width=0 background=''
    if [[ -n $model ]]; then
        fill "$model_color"
        write_filled " $model_icon $model "
    fi
    if [[ -n $branch ]]; then
        fill_git
        write_filled " $branch_icon $branch"
        ((behind)) && write_filled " $behind_icon $behind"
        ((ahead)) && write_filled " $ahead_icon $ahead"
        ((stashes)) && write_filled " $stash_icon $stashes"
        ((conflicted)) && write_filled " $conflict_icon $conflicted"
        ((staged)) && write_filled " $staged_icon $staged"
        ((unstaged)) && write_filled " $unstaged_icon $unstaged"
        ((untracked)) && write_filled " $untracked_icon $untracked"
        write_filled ' '
    fi

    if [[ $cwd == "$HOME" || $cwd == "$HOME"/* ]]; then
        dir="~${cwd#"$HOME"}"
        name=${dir##*/}
    fi
    [[ $cwd == "$HOME" ]] && icon=$home_icon
    name=${name:-$dir}
    [[ $1 == full ]] && parents=${dir%"$name"}
    next_left
    write_plain "$place_color" " $icon $parents"
    write_accent "$place_color" "$name"

    if [[ -n $pr ]]; then
        case $pr_state in
            approved) state_icon=$approved_icon state_color=$clean_color ;;
            changes_requested) state_icon=$changes_icon state_color=$alert_color ;;
            pending) state_icon=$pending_icon ;;
            draft) state_icon=$draft_icon ;;
        esac
        next_left
        write_accent "$state_color" " $pr_icon"
        write_plain "$pr_color" " #$pr"
        [[ -n $state_icon ]] && write_accent "$state_color" " $state_icon"
    fi
    if [[ -n $session ]]; then
        cut_to "$session" "$name_width"
        next_left
        write_plain "$session_color" " $cut"
    fi
}

# A bar of $3 columns filled to $2 percent in the colour of role $1. It moves by
# half columns, and any use at all shows.
put_bar() {
    local halves=$((($2 * $3 * 2 + 99) / 100)) used='' unused=''
    ((halves > $3 * 2)) && halves=$(($3 * 2))
    printf -v used '%*s' $((halves / 2)) ''
    used=${used// /$bar_full}
    ((halves % 2)) && used+=$bar_half
    printf -v unused '%*s' $(($3 - ${#used})) ''
    [[ -n $used ]] && write_plain "$1" "$used"
    [[ -n $unused ]] && write_plain "$quiet_color" "${unused// /$bar_empty}"
}

# $1 colour, $2 name, $3 percent, $4 detail, left out when empty, $5 the columns
# of the bar, 0 for none.
put_usage() {
    local role=$1
    (($3 >= alert_percent)) && role=$alert_color
    ((width)) && write_plain "$quiet_color" " $divider"
    write_plain "$1" " $2 "
    if (($5)); then
        put_bar "$role" "$3" "$5"
        write_plain "$1" ' '
    fi
    write_accent "$role" "$3%"
    [[ -n $4 ]] && write_plain "$1" " used, $4"
}

# $1 is full or short: short leaves out the details after each percentage. $2 is
# the width of the bars.
build_usage() {
    local detail=''
    text='' width=0 background=''
    if ((capacity)); then
        [[ $1 == full ]] && detail="$(short_count "$tokens") of $(short_count "$capacity") tokens"
        put_usage "$context_color" context "${context:-$((tokens * 100 / capacity))}" "$detail" "$2"
    fi
    if [[ -n $five_hour ]]; then
        detail=''
        [[ $1 == full && -n $five_hour_reset ]] && detail="resets in $(time_left "$five_hour_reset")"
        put_usage "$five_hour_color" '5-hour limit' "$five_hour" "$detail" "$2"
    fi
    if [[ -n $seven_day ]]; then
        detail=''
        [[ $1 == full && -n $seven_day_reset ]] && detail="resets in $(time_left "$seven_day_reset")"
        put_usage "$week_color" 'weekly limit' "$seven_day" "$detail" "$2"
    fi
    if [[ -n $effort ]]; then
        write_edge "$effort_color" " $end_right"
        fill "$effort_color"
        write_filled " effort $effort "
        [[ $fast == true ]] && write_filled 'fast '
    fi
}

build_notes() {
    local entry role
    local -a entries
    text='' width=0 background=''
    IFS=$'\x1e' read -r -a entries <<<"$notes"
    for entry in "${entries[@]}"; do
        role=${entry%%$'\x1d'*}
        [[ $role == [1-68] ]] && write_plain "$role" "${entry#*$'\x1d'}"
    done
}

read_git
build_place full
((width > max_width)) && build_place short
place=$text
place_width=$width
# Shorter bars rather than a second line, and a second line rather than no details.
# On a line of its own, the details go before the bars.
build_usage full "$bar_width"
((place_width + width > max_width)) && build_usage full "$narrow_bar_width"
if ((place_width + width > max_width)); then
    for layout in "full $bar_width" "full $narrow_bar_width" "short $bar_width" \
        "short $narrow_bar_width" 'short 0'; do
        read -r details columns_each <<<"$layout"
        build_usage "$details" "$columns_each"
        ((width <= max_width)) && break
    done
fi

if ((place_width + width <= max_width)); then
    printf '%s\e[0m%*s%s\e[0m\n' "$place" $((max_width - place_width - width)) '' "$text"
else
    printf '%s\e[0m\n' "$place"
    ((width)) && printf '\e[0m%*s%s\e[0m\n' $((max_width > width ? max_width - width : 0)) '' "$text"
fi
if [[ -n $notes ]]; then
    build_notes
    printf '%s\e[0m\n' "$text"
fi
exit 0
