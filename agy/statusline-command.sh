#!/usr/bin/env bash
# Antigravity CLI (agy) status line: the Claude Code one, on agy's input. It
# rewrites agy's JSON as the JSON Claude Code sends, so both tools share
# ~/.claude/statusline-command.sh, and adds the mode line that Claude Code
# draws itself.

export LC_ALL=C.UTF-8

# Claude Code indents its status line by two columns; agy does not.
indent='  '

input=$(cat)
{
    read -r width
    read -r converted
} < <(jq -r '
    # agy names the effort twice: in the model name and in a field of its own.
    def model_name:
        (.effort // "") as $effort | (.display_name // "")
        | if $effort != "" and (ascii_downcase | endswith(" (\($effort | ascii_downcase))"))
          then .[:length - ($effort | length) - 3] else . end;
    # agy counts what is left of a limit, Claude Code what is used.
    def limit:
        if . == null or .disabled == true or .remaining_fraction == null then null
        else {used_percentage: ((1 - .remaining_fraction) * 100 | round),
              resets_at: ((.reset_time // "") | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // null)}
        end;
    # The mode line, in the colours Claude Code gives each mode.
    def mode_notes:
        {"accept-edits": [5, "⏵⏵ accept edits on"], auto: [3, "⏵⏵ auto mode on"], plan: [6, "⏸ plan mode on"]}[. // ""]
        | if . then [., [8, " (shift+tab to cycle)"]] else [] end;
    (if (.model.id // "" | startswith("gemini")) then "gemini" else "3p" end) as $group
    | (.terminal_width // 100),
      ({workspace, cwd,
        model: {display_name: (.model // {} | model_name)},
        effort: {level: .model.effort},
        # agy measures its percentage against the size at which it compacts.
        context_window: (.context_window | del(.used_percentage)),
        rate_limits: {five_hour: (.quota["\($group)-5h"] | limit),
                      seven_day: (.quota["\($group)-weekly"] | limit)},
        session_name: .conversation_title,
        notes: (.cycle_mode | mode_notes)} | tojson)' <<<"$input")
[[ -n $converted ]] || exit 1

line=$(COLUMNS=$width bash "$HOME/.claude/statusline-command.sh" <<<"$converted") || exit 1
printf '%s%s\n' "$indent" "${line//$'\n'/$'\n'"$indent"}"
