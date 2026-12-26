# shellcheck shell=bash
# Gives the roles of the status line colours the terminal has, so that each can be
# read on its background and told from the others in any theme. The rules are in
# docs/status-line-colors.md. Sourced by statusline-command.sh, which names the
# roles, never run.
# shellcheck disable=SC2154 # alert_color and quiet_color are set there
# shellcheck disable=SC2034 # color, filled, ink and alert_filled are read there

# Contrast ratios in hundredths: what a colour should have on the background
# (WCAG asks 4.5 of text), what it must have as text (close to 3, as of large
# text) and as a fill, which needs only to be seen.
good_contrast=450
least_contrast=290
fill_contrast=150
# How far apart two roles must look, as the square of a weighted RGB distance.
gap=6400

# For each role: the colour of its text, of its fill, and of text on that fill.
# 0 to 15 are the terminal's, 16 is plain text's and 17 the background's. This
# plain choice stands when the terminal's colours are unknown.
color=({0..15})
filled=({0..15})
ink=(15 15 0 0 15 0 15)
# Set when no colour is left that tells an alert from the rest.
alert_filled=

# The terminal's colours, in "palette": as kitty has them now
# (kitty/palette_watcher.py), else as they were when the tool started
# (shell/palette.sh).
read_palette() {
    local file=${XDG_RUNTIME_DIR:-/run/user/$UID}/terminal-palette
    palette=${TERMINAL_PALETTE:-}
    if [[ -r $file-${KITTY_PID:-}-${KITTY_WINDOW_ID:-} ]]; then
        read -r palette <"$file-$KITTY_PID-$KITTY_WINDOW_ID"
    elif [[ -z $palette && -r $file ]]; then
        read -r palette <"$file"
    fi
    [[ $palette =~ ^[0-9a-f]{6}(\ [0-9a-f]{6}){17}$ ]]
}

# The contrast ratio of luminances $1 and $2, in hundredths, in "contrast".
compare() {
    contrast=$(($1 > $2 ? ($1 + 3251) * 100 / ($2 + 3251) : ($2 + 3251) * 100 / ($1 + 3251)))
}

# How far colour $1 is from the closest one taken so far, in "apart".
separate() {
    local other mean r g b distance
    apart=1000000
    for other in "${taken[@]}"; do
        ((mean = (red[$1] + red[other]) / 2, r = red[$1] - red[other]))
        ((g = green[$1] - green[other], b = blue[$1] - blue[other]))
        ((distance = (512 + mean) * r * r / 256 + 4 * g * g + (767 - mean) * b * b / 256))
        ((distance < apart)) && apart=$distance
    done
}

# The first of colours $2... that has a contrast of $1 on the background and
# stands clear of every colour taken so far, in "found".
pick() {
    local slot
    for slot in "${@:2}"; do
        ((on_paper[slot] < $1)) && continue
        separate "$slot"
        ((apart < gap)) && continue
        found=$slot
        return 0
    done
    return 1
}

# The readable one of colours $@ that is farthest from those taken so far, or
# plain text's where that is farther and none of them stands even half clear.
pick_farthest() {
    local slot
    found=16
    separate 16
    local most=$((apart < gap / 4 ? apart : gap / 4))
    for slot in "$@"; do
        ((on_paper[slot] < least_contrast)) && continue
        separate "$slot"
        ((apart > most)) && most=$apart found=$slot
    done
    apart=$most
}

# The colour that shows up best on colour $1, in "best", and its contrast.
pick_ink() {
    local other most=0
    for other in 0 15 7 8 17; do
        compare "${light[other]}" "${light[$1]}"
        ((contrast > most)) && most=$contrast best=$other
    done
    # A fill in the text's colour is the text reversed.
    (($1 == 16)) && best=17
    contrast=$most
}

# Fills in color, filled and ink. Red, green and yellow mean something, so their
# roles choose first and never borrow, and no role borrows red.
assign_colors() {
    local -a colors red green blue light on_paper taken=() own rest
    local slot role value r g b found best apart
    read -r -a colors <<<"$palette"
    # Colours 0 to 15, then the text's and the background's.
    colors=("${colors[@]:2}" "${colors[1]}" "${colors[0]}")
    for slot in {0..17}; do
        value=$((16#${colors[slot]}))
        ((r = red[slot] = value >> 16, g = green[slot] = value >> 8 & 255, b = blue[slot] = value & 255))
        # Luminance, 0 to 65025: a mix of square and cube, a few percent off sRGB.
        ((r = (18360 + 28 * r) * r * r / 25500))
        ((g = (18360 + 28 * g) * g * g / 25500))
        ((b = (18360 + 28 * b) * b * b / 25500))
        light[slot]=$(((2126 * r + 7152 * g + 722 * b) / 10000))
    done
    for slot in {0..16}; do
        compare "${light[slot]}" "${light[17]}"
        on_paper[slot]=$contrast
    done

    for role in 1 2 3 4 5 6; do
        own=("$role" $((role + 8)))
        rest=()
        ((role > 3)) && rest=({10..14} {2..6})
        pick "$good_contrast" "${own[@]}" ||
            pick "$least_contrast" "${own[@]}" ||
            pick_farthest "${own[@]}" "${rest[@]}"
        ((role == alert_color && apart < gap)) && alert_filled=1

        # A colour too faint for text can still be a fill, with dark text on it.
        color[role]=$found
        if ((found == 16)) && pick "$fill_contrast" "${own[@]}"; then
            pick_ink "$found"
            ((contrast < least_contrast)) && found=16
        fi
        filled[role]=$found
        pick_ink "$found"
        ink[role]=$best
        taken+=("$found")
        ((color[role] == found)) || taken+=("${color[role]}")
    done

    # The quietest grey that can be read.
    color[quiet_color]=16
    for slot in 8 7 0 15; do
        ((on_paper[slot] >= least_contrast && on_paper[slot] < on_paper[color[quiet_color]])) &&
            color[quiet_color]=$slot
    done
}

if read_palette; then assign_colors; fi

# The SGR code of colour $1 as text, in "code"; 10 more is the background's.
code_of() {
    if (($1 >= 16)); then
        code=39
    elif (($1 >= 8)); then
        code=$(($1 + 82))
    else
        code=$(($1 + 30))
    fi
}
