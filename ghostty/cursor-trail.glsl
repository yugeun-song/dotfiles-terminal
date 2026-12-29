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

const float animationLength = 0.15;
const float startupWindow = 0.25;
const float shortAnimationLength = 0.04;
const float longJumpLength = 0.065;
const float longJumpCells = 24.0;
const float trailSize = 0.8;
const float tailExtension = 0.08;
const float settleTime = 3.0 * animationLength;
const int samplesPerAxis = 4;
const float wideCharAndSpace = 3.0;
const float cellAspect = 8.0 / 18.0;

// Two slots: one is read while the other is written, as all pixels of a frame
// run at the same time.
const int slotWords = 31;
const int slotCount = 2;
const uint slotMark = 0x73707231u;

struct Trail {
    int frame;
    float time;
    vec2 screen;
    vec4 cursor; // left, bottom, right, top
    vec2 corners[4];
    vec2 velocity[4];
    vec4 omega;
    float opacity;
    bool moving;
};

vec2 cornerOf(vec4 cursor, int i) {
    return vec2(i < 2 ? cursor.z : cursor.x, i == 1 || i == 2 ? cursor.y : cursor.w);
}

void snap(inout Trail trail, vec4 cursor) {
    for (int i = 0; i < 4; i++) {
        trail.corners[i] = cornerOf(cursor, i);
        trail.velocity[i] = vec2(0.0);
    }
    trail.omega = vec4(0.0);
    trail.cursor = cursor;
    trail.moving = false;
}

// The corners in front move faster than those behind, which stretches the trail.
void retarget(inout Trail trail, vec4 cursor, vec2 cell) {
    vec2 center = (cursor.xy + cursor.zw) * 0.5;
    vec2 travel = cursor.xy - trail.cursor.xy;
    float distanceCells = length(travel / cell);
    float durationScale = mix(animationLength, longJumpLength, smoothstep(2.0, longJumpCells, distanceCells));
    vec4 ahead;
    for (int i = 0; i < 4; i++) {
        vec2 corner = cornerOf(cursor, i);
        vec2 way = corner - cornerOf(trail.cursor, i);
        if (dot(trail.velocity[i], corner - trail.corners[i]) <= 0.0) trail.velocity[i] = vec2(0.0);
        ahead[i] = length(way) == 0.0 ? 0.0 : dot(normalize(way), normalize((corner - center) / cell));
    }
    float least = min(min(ahead.x, ahead.y), min(ahead.z, ahead.w));
    float most = max(max(ahead.x, ahead.y), max(ahead.z, ahead.w));
    vec4 alignment = most == least ? vec4(1.0) : (ahead - least) / (most - least);
    bool shortMove = cursor.y == trail.cursor.y && abs(cursor.x - trail.cursor.x) <= 2.0 * cell.x;
    vec4 duration = shortMove ? vec4(shortAnimationLength) : durationScale * (1.0 - trailSize * alignment);
    trail.omega = 4.0 / duration;
    trail.cursor = cursor;
    trail.moving = true;
}

void advance(inout Trail trail, float seconds) {
    if (!trail.moving) return;
    trail.moving = false;
    for (int i = 0; i < 4; i++) {
        vec2 goal = cornerOf(trail.cursor, i);
        vec2 offset = trail.corners[i] - goal;
        float w = trail.omega[i];
        float decay = exp(-w * seconds);
        vec2 slope = trail.velocity[i] + w * offset;
        offset = (offset + seconds * slope) * decay;
        trail.velocity[i] = (trail.velocity[i] - w * seconds * slope) * decay;
        trail.corners[i] = goal + offset;
        if (length(offset) >= 0.01 || length(trail.velocity[i]) >= 1.0) trail.moving = true;
    }
    if (!trail.moving) snap(trail, trail.cursor);
}

Trail load(int at) {
    Trail trail;
    trail.frame = int(words[at + 1]);
    trail.time = uintBitsToFloat(words[at + 2]);
    trail.screen = uintBitsToFloat(uvec2(words[at + 3], words[at + 4]));
    trail.cursor = uintBitsToFloat(uvec4(words[at + 5], words[at + 6], words[at + 7], words[at + 8]));
    for (int i = 0; i < 4; i++)
        trail.corners[i] = uintBitsToFloat(uvec2(words[at + 9 + 2 * i], words[at + 10 + 2 * i]));
    trail.opacity = uintBitsToFloat(words[at + 17]);
    trail.moving = words[at + 18] != 0u;
    for (int i = 0; i < 4; i++) {
        trail.velocity[i] = uintBitsToFloat(uvec2(words[at + 19 + 3 * i], words[at + 20 + 3 * i]));
        trail.omega[i] = uintBitsToFloat(words[at + 21 + 3 * i]);
    }
    return trail;
}

bool valid(int at, Trail trail) {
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
    for (int i = 0; i < 4; i++) {
        words[at + 19 + 3 * i] = floatBitsToUint(trail.velocity[i].x);
        words[at + 20 + 3 * i] = floatBitsToUint(trail.velocity[i].y);
        words[at + 21 + 3 * i] = floatBitsToUint(trail.omega[i]);
    }
}

vec4 edges(vec4 cursor) {
    return vec4(cursor.x, cursor.y - cursor.w, cursor.x + cursor.z, cursor.y);
}

bool inTriangle(vec2 p, vec2 a, vec2 b, vec2 c) {
    vec3 side = vec3(determinant(mat2(b - a, p - a)), determinant(mat2(c - b, p - b)), determinant(mat2(a - c, p - c)));
    return all(greaterThanEqual(side, vec3(0.0))) || all(lessThanEqual(side, vec3(0.0)));
}

vec3 linearColor(vec3 srgb) {
    return mix(pow((srgb + 0.055) / 1.055, vec3(2.4)), srgb / 12.92, lessThanEqual(srgb, vec3(0.04045)));
}

bool barDrawn(vec4 cursor, vec3 ink) {
    ivec2 pixel = ivec2(cursor.x, (cursor.y + cursor.w) * 0.5);
    vec3 actual = texelFetch(iChannel0, pixel, 0).rgb;
    return all(lessThanEqual(abs(actual - ink), vec3(2.0 / 255.0)));
}

void mainImage(out vec4 color, in vec2 p) {
    color = texelFetch(iChannel0, ivec2(p), 0);
    if (any(lessThanEqual(iCurrentCursor.zw, vec2(0.0)))) return;
    bool writer = ivec2(p) == ivec2(0);
    bool startup = iTimeCursorChange < startupWindow;
    float sinceMove = max(iTime - iTimeCursorChange, 0.0);
    if (!writer && (startup || iFocus == 0 || sinceMove > settleTime)) return;

    vec2 cell = iCurrentCursor.zw;
    if (iCurrentCursorStyle == CURSORSTYLE_BAR) cell.x = round(cell.y * cellAspect);
    if (iCurrentCursorStyle == CURSORSTYLE_UNDERLINE) cell.y = round(cell.x / cellAspect);
    vec4 cursor = edges(iCurrentCursor);
    bool hasPrevious = all(greaterThan(iPreviousCursor.zw, vec2(0.0)));
    vec4 previous = hasPrevious ? edges(iPreviousCursor) : cursor;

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
        trail = load(first);
        Trail other = load(first + slotWords);
        bool foundFirst = valid(first, trail);
        bool foundSecond = valid(first + slotWords, other);
        found = foundFirst || foundSecond;
        if (foundSecond && (!foundFirst || other.frame > trail.frame)) trail = other;
        else target = first + slotWords;
    }

    if (!writer) {
        vec2 lo = min(previous.xy, cursor.xy);
        vec2 hi = max(previous.zw, cursor.zw);
        if (found) {
            if (!trail.moving && trail.cursor == cursor) return;
            for (int i = 0; i < 4; i++) {
                vec2 reach = trail.velocity[i] / max(trail.omega[i], 1.0);
                lo = min(lo, trail.corners[i] + min(reach, vec2(0.0)));
                hi = max(hi, trail.corners[i] + max(reach, vec2(0.0)));
            }
        }
        if (any(lessThan(p, lo - 0.5)) || any(greaterThan(p, hi + 0.5))) return;
    }
    vec3 ink = linearColor(iCurrentCursorColor.rgb);
    if (startup) {
        snap(trail, cursor);
        trail.opacity = iCursorVisible != 0 ? 1.0 : 0.0;
    } else if (iCurrentCursorStyle == CURSORSTYLE_BAR && !barDrawn(cursor, ink)) {
        if (!writer) return;
        snap(trail, cursor);
        trail.opacity = 0.0;
    } else if ((found && trail.opacity == 0.0) ||
               (iCurrentCursorStyle == CURSORSTYLE_BAR && hasPrevious &&
                cursor.y == previous.y && cursor.x > previous.x &&
                cursor.x - previous.x <= wideCharAndSpace * cell.x)) {
        snap(trail, cursor);
        trail.opacity = iCursorVisible != 0 ? 1.0 : 0.0;
    } else if (found) {
        float seconds = iTime - trail.time;
        // Ghostty draws with three buffers in turn, each with a trail of its
        // own. Splitting the time at the move keeps the three together.
        if (trail.cursor != cursor) {
            float before = clamp(iTimeCursorChange - trail.time, 0.0, seconds);
            advance(trail, before);
            retarget(trail, cursor, cell);
            seconds -= before;
        }
        advance(trail, seconds);
        float fade = (iTime - trail.time) / animationLength;
        trail.opacity = clamp(trail.opacity + (iCursorVisible != 0 ? fade : -fade), 0.0, 1.0);
    } else {
        snap(trail, hasRoom ? cursor : previous);
        if (!hasRoom && previous != cursor) {
            retarget(trail, cursor, cell);
            advance(trail, sinceMove);
        }
        trail.opacity = iCursorVisible != 0 ? 1.0 : 0.0;
    }
    if (iFocus == 0 || trail.opacity <= 0.0) snap(trail, cursor);

    if (hasRoom && writer) {
        trail.frame = iFrame;
        trail.time = iTime;
        trail.screen = iResolution.xy;
        trail.cursor = cursor;
        store(target, trail);
    }

    if (!trail.moving) return;
    int lead = 0;
    for (int i = 1; i < 4; i++)
        if (trail.omega[i] > trail.omega[lead]) lead = i;
    vec2 leadOffset = trail.corners[lead] - cornerOf(cursor, lead);
    for (int i = 0; i < 4; i++) {
        vec2 offset = trail.corners[i] - cornerOf(cursor, i);
        vec2 room = cornerOf(previous, i) - trail.corners[i];
        trail.corners[i] += clamp((offset - leadOffset) * tailExtension, min(room, vec2(0.0)), max(room, vec2(0.0)));
    }
    vec2 lo = min(min(trail.corners[0], trail.corners[1]), min(trail.corners[2], trail.corners[3]));
    vec2 hi = max(max(trail.corners[0], trail.corners[1]), max(trail.corners[2], trail.corners[3]));
    if (any(lessThan(p, lo - 0.5)) || any(greaterThan(p, hi + 0.5))) return;
    if (all(greaterThanEqual(p, cursor.xy)) && all(lessThan(p, cursor.zw))) return;
    float coverage = 0.0;
    for (int y = 0; y < samplesPerAxis; y++) {
        for (int x = 0; x < samplesPerAxis; x++) {
            vec2 samplePos = p - 0.5 + (vec2(x, y) + 0.5) / float(samplesPerAxis);
            if (inTriangle(samplePos, trail.corners[0], trail.corners[1], trail.corners[2]) ||
                inTriangle(samplePos, trail.corners[0], trail.corners[2], trail.corners[3]))
                coverage += 1.0 / float(samplesPerAxis * samplesPerAxis);
        }
    }
    color = mix(color, vec4(ink, 1.0), trail.opacity * coverage);
}
