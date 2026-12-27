# Colours of the status lines

The status lines of Claude Code, Antigravity CLI and Codex use only the colours
the terminal has. They name no colour value and know no theme. This page explains
how `claude/statusline-colors.sh` chooses among those colours, so that a change
keeps what makes the line readable.

## The principle

A part of the line has a **role**, not a colour. A role is written as the number of
the terminal's colour that plays it by default:

| Role | Default colour | Parts |
| --- | --- | --- |
| 1 | red | conflicts, a percentage of 80 or more |
| 2 | green | a clean repository, the 5-hour limit |
| 3 | yellow | a changed repository, the pull request, the weekly limit |
| 4 | blue | the model, the context |
| 5 | magenta | the directory, the reasoning effort |
| 6 | cyan | the session's name |
| 8 | grey | dividers, hints, the unused part of a bar |

A theme may put any colour in these places: spaceduck has purple for yellow, and
solarized hides its grey in the background. So the script looks at the 16 colours,
the background and the text colour, and assigns them in this order:

1. **Readable.** A colour counts for text only with enough contrast on the
   background: 4.5 if it can, about 3 at least (the ratio WCAG defines).
2. **Distinct.** It must also be far enough from every colour already given to
   another role. Any two parts can then stand side by side.
3. **Familiar.** A role takes its own colour if that passes, or else its bright
   twin (red 1, bright red 9).
4. **Borrowed.** Blue, magenta and cyan carry no meaning here, so those roles may
   take whichever free colour is farthest from the ones in use. Red, green and
   yellow say something about the state: they choose first, never borrow, and
   nothing borrows red.
5. **Plain.** With no colour left, a role gets the terminal's text colour. An alert
   that cannot be told from the rest by its colour alone gets a fill.

A **fill** needs less: it only has to be seen, so a colour too pale for text can
still be one. Its text is whichever of black, white, the greys and the background
shows up best on it. The quiet role takes the faintest grey that can still be
read.

When the terminal's colours are unknown, every role keeps its default colour.

## Where the colours come from

| Terminal | Source | A new theme shows |
| --- | --- | --- |
| kitty | `kitty/palette_watcher.py` writes each window's colours to `$XDG_RUNTIME_DIR` | at the next refresh |
| others | `shell/palette.sh` asks the terminal when `claude`, `codex` or `agy` starts | at the tool's next start |
| none of these | nothing is known | never: the default colours stay |

The watcher runs inside kitty, so kitty needs no remote control. The terminal is
not asked while a tool runs, because its answer would land in the tool's input.
Claude Code runs the script every 2 seconds and Codex about once a second.
Antigravity CLI runs it only when something changes, so the watcher also tells the
programs in a window with new colours that its size changed, which makes them
redraw.

Codex belongs to no window. It uses the colours of the window used last.

## Changing a colour

- To give a part another colour, change its role at the top of
  `claude/statusline-command.sh` (`context_color=4`). Give parts that can touch
  different roles; the script takes care of the rest in every theme.
- Never write a colour value or a check for a theme. If a theme looks wrong, a rule
  above is wrong for it, or one of the limits is.
- The limits in `claude/statusline-colors.sh` are `good_contrast`, `least_contrast` and `fill_contrast`, in
  hundredths, and `gap`, the distance between two roles. A higher `gap` keeps
  colours further apart but sends more roles to the text colour.
- `tests/statusline.sh` checks readability on random palettes and on some made to
  break the rules, such as beige on beige or no hue at all.
- `tests/kitty_themes.py` does so on every theme of kitty's collection, and
  `tests/kitty_themes.py --show NAME` prints the line in the themes of that name.
- `tests/kitty.sh claude agy codex` changes the theme under the real tools.
