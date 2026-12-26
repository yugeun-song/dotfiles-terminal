#!/usr/bin/env python3
"""Says what is hard to read in a line of terminal output under a palette.

    contrast.py PALETTE [ALERT OTHER...] <line

PALETTE is the background, the foreground and colours 0 to 15 as RRGGBB, as in
$XDG_RUNTIME_DIR/terminal-palette. The text ALERT must not look like any OTHER.
Prints nothing when all is well. tests/kitty_themes.py uses the functions.
"""

import re
import sys

# The script estimates contrast and aims at 2.9.
LEAST = 2.75
SEPARATORS = " \r\n\ue0b0\ue0b1\ue0b2╱"


def luminance(color):
    parts = [int(color[i : i + 2], 16) / 255 for i in (0, 2, 4)]
    parts = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in parts]
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]


def contrast(a, b):
    low, high = sorted((luminance(a), luminance(b)))
    return (high + 0.05) / (low + 0.05)


def indexed(number, slots):
    """Colour NUMBER of the 256."""
    if number < 16:
        return slots[number]
    if number > 231:
        return f"{8 + 10 * (number - 232):02x}" * 3
    number -= 16
    steps = (number // 36, number // 6 % 6, number % 6)
    return "".join(f"{55 + 40 * step if step else 0:02x}" for step in steps)


def segments(line, palette):
    """Yields each run of text with its SGR codes, its ink and its fill."""
    back, front, *slots = palette
    line = re.sub(r"\x1b\][^\x07\x1b]*(\x07|\x1b\\)", "", line)
    ink, fill, reverse, look = front, back, False, ()
    for sgr, text in re.findall(r"\x1b\[([\d;:]*)m|([^\x1b]+)", line):
        if text:
            yield text, look, *((fill, ink) if reverse else (ink, fill))
            continue
        codes = [
            int(code or 0) for code in re.split("[;:]", re.sub(":2::", ":2:", sgr))
        ]
        look = tuple(codes) if codes[0] == 0 else (*look, *codes)
        while codes:
            code = codes.pop(0)
            if code == 0:
                ink, fill, reverse = front, back, False
            elif code in (7, 27):
                reverse = code == 7
            elif code in (38, 48):
                if codes.pop(0) == 2:
                    color = "".join(f"{part:02x}" for part in codes[:3])
                    del codes[:3]
                else:
                    color = indexed(codes.pop(0), slots)
                ink, fill = (color, fill) if code == 38 else (ink, color)
            elif code in (39, 49):
                ink, fill = (front, fill) if code == 39 else (ink, back)
            elif 30 <= code <= 37 or 90 <= code <= 97:
                ink = slots[code - (30 if code < 90 else 82)]
            elif 40 <= code <= 47 or 100 <= code <= 107:
                fill = slots[code - (40 if code < 100 else 92)]


def problems(line, palette, alert=None, others=()):
    # A theme whose own text is fainter than that sets the limit itself.
    least = min(LEAST, contrast(palette[0], palette[1]) * 0.99)
    looks = {}
    for text, look, ink, fill in segments(line, palette):
        if text := text.strip(SEPARATORS):
            looks[text.split()[0]] = look
            if (ratio := contrast(ink, fill)) < least:
                yield f"unreadable ({ratio:.1f}): {text}"
    if alert and alert not in looks:
        yield f"{alert} is missing"
    elif alert and looks[alert] in [looks.get(other) for other in others]:
        yield "the alert does not stand out"


if __name__ == "__main__":
    for problem in problems(
        sys.stdin.read(), sys.argv[1].split(), *sys.argv[2:3], others=sys.argv[3:]
    ):
        print(problem)
