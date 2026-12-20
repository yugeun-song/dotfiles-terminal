#!/usr/bin/env bash
# Claude Code status line, laid out as Neovim's lualine: the model and the
# reasoning effort at the two ends, the place at the left, the usage at the
# right. Only the two ends and the git state, coloured as in the p10k prompt,
# have a background; elsewhere the icons and the main values carry the colour. It uses only the terminal's 16 colours,
# so the terminal repaints the line when its theme changes.

# The width of a name is counted in characters, not bytes.
export LC_ALL=C.UTF-8

# Claude Code keeps four columns of the terminal for its own spacing.
max_width=$((${COLUMNS:-100} - 4))
alert_percent=80
session_width=40
short_session_width=20
# Shorter than refreshInterval in settings.json: Claude Code cancels a run that
# is still going when the next one starts.
git_timeout=1

# Colours: 30 more is the SGR code for text, 40 more for a background. The git
# ones are the prompt's.
model_color=6
clean_color=2
changed_color=3
conflict_color=1
place_color=4
pr_color=3
session_color=5
context_color=4
five_hour_color=2
week_color=3
effort_color=5
alert_color=1
# SGR codes for text. Claude Code draws the default one in its theme's grey.
black=30
white=97
quiet=39
divider=90

# Nerd Font glyphs, as UTF-8 bytes so that any locale prints them.
end_left=$'\xee\x82\xb0'           # U+E0B0
thin_left=$'\xee\x82\xb1'          # U+E0B1
end_right=$'\xee\x82\xb2'          # U+E0B2
thin_right=$'\xee\x82\xb3'         # U+E0B3
model_icon=$'\xf3\xb0\x9a\xa9'     # U+F06A9
home_icon=$'\xf3\xb0\x8b\x9c'      # U+F02DC
folder_icon=$'\xf3\xb0\x89\x8b'    # U+F024B
branch_icon=$'\xee\x82\xa0'        # U+E0A0
behind_icon=$'\xef\x81\xa3'        # U+F063
ahead_icon=$'\xef\x81\xa2'         # U+F062
stash_icon=$'\xef\x80\x9c'         # U+F01C
conflict_icon=$'\xef\x81\xb1'      # U+F071
staged_icon=$'\xef\x83\xbe'        # U+F0FE
unstaged_icon=$'\xef\x85\x8b'      # U+F14B
untracked_icon=$'\xef\x81\x99'     # U+F059
pr_icon=$'\xef\x90\x87'            # U+F407
approved_icon=$'\xf3\xb0\x97\xa0'  # U+F05E0
changes_icon=$'\xf3\xb0\x85\x99'   # U+F0159
pending_icon=$'\xf3\xb0\x85\x90'   # U+F0150
draft_icon=$'\xf3\xb0\xb2\xb6'     # U+F0CB6
session_icon=$'\xf3\xb0\x8d\xa9'   # U+F0369
context_icon=$'\xee\xbf\x85'       # U+EFC5
five_hour_icon=$'\xf3\xb0\x85\x90' # U+F0150
week_icon=$'\xf3\xb0\xa8\xb3'      # U+F0A33
slow_icon=$'\xf3\xb0\xbe\x86'      # U+F0F86
medium_icon=$'\xf3\xb0\xbe\x85'    # U+F0F85
high_icon=$'\xf3\xb0\x93\x85'      # U+F04C5
fast_icon=$'\xf3\xb0\x89\x81'      # U+F0241
# A circle that fills in eighths: U+F0766, then U+F0A9E to U+F0AA5.
gauge_icons=(
    $'\xf3\xb0\x9d\xa6'
    $'\xf3\xb0\xaa\x9e'
    $'\xf3\xb0\xaa\x9f'
    $'\xf3\xb0\xaa\xa0'
    $'\xf3\xb0\xaa\xa1'
    $'\xf3\xb0\xaa\xa2'
    $'\xf3\xb0\xaa\xa3'
    $'\xf3\xb0\xaa\xa4'
    $'\xf3\xb0\xaa\xa5'
)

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
      (.rate_limits.five_hour.used_percentage | whole),
      (.rate_limits.five_hour.resets_at | whole),
      (.rate_limits.seven_day.used_percentage | whole),
      (.rate_limits.seven_day.resets_at | whole),
      .pr.number // "",
      .pr.review_state // "",
      .session_name // ""
    ] | map(tostring | gsub("[[:cntrl:]]"; "")) | join("\u001f")') || exit 1
IFS=$'\x1f' read -r cwd model effort fast tokens capacity \
    five_hour five_hour_reset seven_day seven_day_reset pr pr_state session <<<"$fields"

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
ink=
put() {
    text+=$'\e[0;'"$1m$2"
    count_columns "$2"
    ((width += columns))
}
write_filled() { put "1;$((background + 40));$ink" "$1"; }
write_accent() { put "1;$(($1 + 30))" "$2"; }
write_quiet() { put "$quiet" "$1"; }

# Starts a part filled with colour $1. Text is black on the light colours and
# white on the dark ones.
fill() {
    local last=$background
    background=$1
    case $background in
        2 | 3 | 5) ink=$black ;;
        *) ink=$white ;;
    esac
    [[ -n $last ]] && put "$((background + 40));$((last + 30))" "$end_left"
}

# Starts a part without a background: an arrow ends a filled part before it,
# and a thin one divides two plain parts.
next_left() {
    if [[ -n $background ]]; then
        put "$((background + 30))" "$end_left"
        background=
    elif ((width)); then
        put "$divider" " $thin_left"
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
    write_accent "$place_color" " $icon"
    write_quiet " $parents"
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
        write_quiet " #$pr"
        [[ -n $state_icon ]] && write_accent "$state_color" " $state_icon"
    fi
    if [[ -n $session ]]; then
        cut_to "$session" "$name_width"
        next_left
        write_accent "$session_color" " $session_icon"
        write_quiet " $cut"
    fi
}

# $1 colour, $2 icon, $3 name, $4 percent, $5 detail, left out when empty.
put_usage() {
    local color=$1 gauge='' step=$((($4 * 8 + 99) / 100))
    ((step > 8)) && step=8
    (($4 >= alert_percent)) && color=$alert_color
    [[ -n $5 ]] && gauge="${gauge_icons[step]} "
    ((width)) && put "$divider" " $thin_right"
    write_accent "$color" " $2"
    write_quiet " $3 "
    write_accent "$color" "$gauge$4%"
    [[ -n $5 ]] && write_quiet " used, $5"
}

# $1 is full or short: short leaves out the details after each percentage.
build_usage() {
    local icon=$medium_icon detail=''
    text='' width=0 background=''
    if ((capacity)); then
        [[ $1 == full ]] && detail="$(short_count "$tokens") of $(short_count "$capacity") tokens"
        put_usage "$context_color" "$context_icon" context $((tokens * 100 / capacity)) "$detail"
    fi
    if [[ -n $five_hour ]]; then
        detail=''
        [[ $1 == full && -n $five_hour_reset ]] && detail="resets in $(time_left "$five_hour_reset")"
        put_usage "$five_hour_color" "$five_hour_icon" '5-hour limit' "$five_hour" "$detail"
    fi
    if [[ -n $seven_day ]]; then
        detail=''
        [[ $1 == full && -n $seven_day_reset ]] && detail="resets in $(time_left "$seven_day_reset")"
        put_usage "$week_color" "$week_icon" 'weekly limit' "$seven_day" "$detail"
    fi
    if [[ -n $effort ]]; then
        case $effort in
            low) icon=$slow_icon ;;
            xhigh | max) icon=$high_icon ;;
        esac
        put "$((effort_color + 30))" " $end_right"
        fill "$effort_color"
        write_filled " $icon effort $effort "
        [[ $fast == true ]] && write_filled "$fast_icon "
    fi
}

read_git
build_place full
((width > max_width)) && build_place short
place=$text
place_width=$width
build_usage full
((width > max_width)) && build_usage short

if ((place_width + width <= max_width)); then
    printf '%s\e[0m%*s%s\e[0m\n' "$place" $((max_width - place_width - width)) '' "$text"
else
    printf '%s\e[0m\n' "$place"
    ((width)) && printf '\e[0m%*s%s\e[0m\n' $((max_width > width ? max_width - width : 0)) '' "$text"
fi
exit 0
