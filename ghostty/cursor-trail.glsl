// Adapted from kitty/cursor_trail.c of https://github.com/kovidgoyal/kitty
// License: GPLv3
// Modified 2026-12-29: rewritten in GLSL as a Ghostty custom shader.
//
// The trail's corners must live from one frame to the next, so that a move
// during a trail stretches it further. Ghostty gives a shader no such memory.
// Its cell background buffer is still bound here, though, and is allocated at
// twice the size the grid needs, so the corners are kept in its last words.
// This relies on Ghostty 1.4's OpenGL renderer. Without room to spare, each
// move starts a trail of its own from the previous cursor.
layout(std430, binding = 1) buffer CellBackgrounds {
    uint words[];
};

// Seconds until a corner has covered all but 1/1024 of its way.
const float fastDecay = 0.1;
const float slowDecay = 0.4;
const float startCells = 2.0;
const float beamWidth = 1.5;
const float cellAspect = 8.0 / 18.0;

// Two slots: one is read while the other is written, as all pixels of a frame
// run at the same time.
const int slotWords = 20;
const int slotCount = 2;
const uint slotMark = 0x7472616cu;

struct Trail {
    int frame;
    float time;
    vec2 screen;
    vec4 cursor; // left, bottom, right, top
    vec2 corners[4];
    float opacity;
    bool moving;
};

vec2 cornerOf(vec4 cursor, int i) {
    return vec2(i < 2 ? cursor.z : cursor.x, i == 1 || i == 2 ? cursor.y : cursor.w);
}

void snap(inout Trail trail, vec4 cursor) {
    for (int i = 0; i < 4; i++) trail.corners[i] = cornerOf(cursor, i);
    trail.moving = false;
}

// The corners in front move faster than those behind, which stretches the trail.
void advance(inout Trail trail, vec4 cursor, vec2 cell, float seconds) {
    vec2 cells = round((trail.corners[0] - cursor.zw) / cell);
    if (!trail.moving && all(lessThanEqual(abs(cells), vec2(startCells)))) {
        snap(trail, cursor);
        return;
    }
    vec2 center = (cursor.xy + cursor.zw) * 0.5;
    float ahead[4];
    float least = 1e9;
    float most = -1e9;
    for (int i = 0; i < 4; i++) {
        vec2 corner = cornerOf(cursor, i);
        vec2 way = corner - trail.corners[i];
        // kitty measures directions in shares of the window's width and height.
        ahead[i] = length(way) < 1e-3
            ? 0.0
            : dot(normalize(way / iResolution.xy), normalize((corner - center) / iResolution.xy));
        least = min(least, ahead[i]);
        most = max(most, ahead[i]);
    }
    trail.moving = false;
    for (int i = 0; i < 4; i++) {
        float decay = most == least ? slowDecay : mix(slowDecay, fastDecay, (ahead[i] - least) / (most - least));
        vec2 corner = cornerOf(cursor, i);
        trail.corners[i] = mix(corner, trail.corners[i], exp2(-10.0 * max(seconds, 0.0) / decay));
        if (any(greaterThanEqual(abs(corner - trail.corners[i]), vec2(0.5)))) trail.moving = true;
    }
}

bool load(int at, out Trail trail) {
    trail.frame = int(words[at + 1]);
    trail.time = uintBitsToFloat(words[at + 2]);
    trail.screen = uintBitsToFloat(uvec2(words[at + 3], words[at + 4]));
    trail.cursor = uintBitsToFloat(uvec4(words[at + 5], words[at + 6], words[at + 7], words[at + 8]));
    for (int i = 0; i < 4; i++)
        trail.corners[i] = uintBitsToFloat(uvec2(words[at + 9 + 2 * i], words[at + 10 + 2 * i]));
    trail.opacity = uintBitsToFloat(words[at + 17]);
    trail.moving = words[at + 18] != 0u;
    return words[at] == slotMark && trail.frame < iFrame && trail.time <= iTime && trail.screen == iResolution.xy;
}

void store(int at, Trail trail) {
    words[at] = slotMark;
    words[at + 1] = uint(trail.frame);
    words[at + 2] = floatBitsToUint(trail.time);
    words[at + 3] = floatBitsToUint(trail.screen.x);
    words[at + 4] = floatBitsToUint(trail.screen.y);
    for (int i = 0; i < 4; i++) {
        words[at + 5 + i] = floatBitsToUint(trail.cursor[i]);
        words[at + 9 + 2 * i] = floatBitsToUint(trail.corners[i].x);
        words[at + 10 + 2 * i] = floatBitsToUint(trail.corners[i].y);
    }
    words[at + 17] = floatBitsToUint(trail.opacity);
    words[at + 18] = trail.moving ? 1u : 0u;
}

vec4 edges(vec4 cursor, int style) {
    vec2 size = vec2(style == CURSORSTYLE_BAR ? beamWidth : cursor.z, cursor.w);
    return vec4(cursor.x, cursor.y - size.y, cursor.x + size.x, cursor.y);
}

bool inTriangle(vec2 p, vec2 a, vec2 b, vec2 c) {
    vec3 side = vec3(determinant(mat2(b - a, p - a)), determinant(mat2(c - b, p - b)), determinant(mat2(a - c, p - c)));
    return all(greaterThan(side, vec3(0.0))) || all(lessThan(side, vec3(0.0)));
}

void mainImage(out vec4 color, in vec2 p) {
    color = texture(iChannel0, p / iResolution.xy);
    if (any(lessThanEqual(iCurrentCursor.zw, vec2(0.0)))) return;

    vec2 cell = iCurrentCursor.zw;
    if (iCurrentCursorStyle == CURSORSTYLE_BAR) cell.x = round(cell.y * cellAspect);
    if (iCurrentCursorStyle == CURSORSTYLE_UNDERLINE) cell.y = round(cell.x / cellAspect);
    vec4 cursor = edges(iCurrentCursor, iCurrentCursorStyle);
    bool hasPrevious = all(greaterThan(iPreviousCursor.zw, vec2(0.0)));
    vec4 previous = hasPrevious ? edges(iPreviousCursor, iPreviousCursorStyle) : cursor;
    float sinceMove = iTime - iTimeCursorChange;

    // The cursor can be a pixel taller than its cell. The margin keeps the
    // estimate above the grid's real size.
    vec2 grid = ceil(iResolution.xy / (cell * 0.94));
    int first = words.length() - slotWords * slotCount;
    bool hasRoom = float(first) > grid.x * grid.y;

    Trail trail;
    trail.opacity = 1.0;
    bool found = false;
    int target = first;
    if (hasRoom) {
        Trail other;
        bool foundFirst = load(first, trail);
        bool foundSecond = load(first + slotWords, other);
        found = foundFirst || foundSecond;
        if (foundSecond && (!foundFirst || other.frame > trail.frame)) trail = other;
        else target = first + slotWords;
    }

    if (found) {
        float seconds = iTime - trail.time;
        // Ghostty draws with three buffers in turn, each with a trail of its
        // own. Splitting the time at the move keeps the three together.
        if (trail.cursor != cursor) {
            float before = clamp(iTimeCursorChange - trail.time, 0.0, seconds);
            if (trail.moving) advance(trail, previous, cell, before);
            seconds -= before;
        }
        advance(trail, cursor, cell, seconds);
        float fade = (iTime - trail.time) / slowDecay;
        trail.opacity = clamp(trail.opacity + (iCursorVisible != 0 ? fade : -fade), 0.0, 1.0);
    } else {
        snap(trail, hasRoom ? cursor : previous);
        if (!hasRoom) advance(trail, cursor, cell, sinceMove);
        trail.opacity = iCursorVisible != 0 ? 1.0 : 0.0;
    }
    if (iFocus == 0 || trail.opacity <= 0.0) snap(trail, cursor);

    if (hasRoom && ivec2(p) == ivec2(0)) {
        trail.frame = iFrame;
        trail.time = iTime;
        trail.screen = iResolution.xy;
        trail.cursor = cursor;
        store(target, trail);
    }

    if (!trail.moving) return;
    // A pixel whose centre lies on the right edge is outside, as in OpenGL.
    p.x += 0.01;
    bool onCursor = all(greaterThan(p, cursor.xy)) && all(lessThan(p, cursor.zw));
    if (!onCursor && (inTriangle(p, trail.corners[0], trail.corners[1], trail.corners[2]) ||
                      inTriangle(p, trail.corners[0], trail.corners[2], trail.corners[3])))
        color = mix(color, vec4(iCurrentCursorColor.rgb, 1.0), trail.opacity);
}
