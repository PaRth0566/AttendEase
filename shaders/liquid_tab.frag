// The row of tabs of lib/widgets/liquid_tab_bar.dart: a bar, its words, and the
// pill on the chosen one, which clears into a lens.
//
// The lens turns the words round under its rim. Inside it the bar is drawn a
// little smaller, so its edge shows as a line within the glass.

#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec4 uBar;    // its middle, then half its width and height
uniform vec4 uLens;   // its middle, then half its width and height
uniform vec4 uState;  // how clear the lens is, a pixel, dark, a unit of length
uniform vec4 uWords;  // where the picture of the words lies: left, top, size
uniform vec4 uFill;   // the bar
uniform vec4 uEdge;   // the line round it
uniform vec4 uPill;   // the pill at rest
uniform vec4 uPlain;  // the words
uniform vec4 uChosen; // the words under the pill

// The words in red, and as they are under the pill in green.
uniform sampler2D uInk;

out vec4 fragColor;

// At the rim the lens shows what lies this much further in, and less and less up
// to this depth. So a word turns round as it passes under the rim, and one in the
// middle is left alone.
const float kReach = 15.0;
const float kDepth = 9.0;
// Red bends a hair more than green, and blue less.
const float kSplit = 0.05;
// How far out of focus the rim is, and how soon that clears further in.
const float kHaze = 1.4;
const float kHazeDepth = 3.0;
// How much smaller the bar is inside the lens, on every side. Its edge curves
// out to meet the bar's own at the rim, this far in, and parts into colours there.
const float kInset = 3.0;
const float kMeet = 2.4;
const float kFringe = 0.35;

// A corner is a little squarer than a circle, and starts a little sooner.
const float kCorner = 2.2;
const float kShoulder = 1.08;

// From the edge of a pill. Under 0 inside.
float pillEdge(vec2 at, vec2 halfSize) {
    float radius = min(halfSize.y, halfSize.x);
    float wide = min(radius * kShoulder, halfSize.x);
    vec2 arm = vec2((abs(at.x) - halfSize.x) / wide + 1.0,
        (abs(at.y) - halfSize.y) / radius + 1.0);
    arm = max(arm, vec2(0.0001));
    return radius
        * (pow(pow(arm.x, kCorner) + pow(arm.y, kCorner), 1.0 / kCorner) - 1.0);
}

vec4 over(vec4 top, vec4 below) {
    return top + below * (1.0 - top.a);
}

vec4 ink(vec4 color, float cover) {
    return vec4(color.rgb, 1.0) * color.a * cover;
}

vec2 wordsAt(vec2 at) {
    vec2 uv = (at - uWords.xy) / uWords.zw;
    vec2 inside = step(vec2(0.0), uv) * step(uv, vec2(1.0));
    return texture(uInk, clamp(uv, 0.0, 1.0)).rg * inside.x * inside.y;
}

vec4 bar(vec2 at, float inset) {
    float edge = pillEdge(at - uBar.xy, uBar.zw - inset);
    float soft = uState.y;
    float cover = clamp(0.5 - edge / soft, 0.0, 1.0);
    float inward = max(-edge, 0.0);
    // A hairline, and a little of its light just inside.
    float line = clamp(1.0 - abs(edge + uState.y * 0.6) / (soft * 1.1), 0.0, 1.0);
    float glow = 0.2 * exp(-inward / (1.9 * uState.w)) * uState.z;
    vec4 color = ink(uFill, cover);
    return over(ink(uEdge, max(line, glow) * cover), color);
}

// The words as they are under the pill, [blur] out of focus.
float chosenAt(vec2 at, float blur) {
    float words = wordsAt(at).g;
    if (blur < 0.3) return words;
    vec2 off = vec2(blur * 0.6);
    return 0.2 * (words + wordsAt(at + off).g + wordsAt(at - off).g
        + wordsAt(at + vec2(off.x, -off.y)).g
        + wordsAt(at + vec2(-off.x, off.y)).g);
}

void main() {
    vec2 at = FlutterFragCoord().xy;
    vec2 from = at - uLens.xy;
    vec2 halfSize = uLens.zw;
    float clear_ = clamp(uState.x, 0.0, 1.0);
    float pixel = uState.y;
    bool dark = uState.z > 0.5;
    float unit = uState.w;

    float edge = pillEdge(from, halfSize);
    float cover = clamp(0.5 - edge / pixel, 0.0, 1.0);

    vec4 color = vec4(0.0);
    if (cover < 1.0) {
        color = over(ink(uPlain, wordsAt(at).r), bar(at, 0.0));
        // The shadow of the lens, and a thin dark line close round it, mostly at
        // its two ends.
        float drop = pillEdge(from - vec2(0.0, 4.0 * unit), halfSize);
        float spread = (dark ? 14.0 : 11.0) * unit;
        float shade = (dark ? 0.2 : 0.1)
            * (1.0 - smoothstep(-spread, spread, drop));
        float side = clamp(abs(from.x) / halfSize.x, 0.0, 1.0);
        float line = (edge - 0.35) / 0.45;
        shade += (dark ? 0.12 + 0.3 * side * side : 0.1 + 0.16 * side * side)
            * exp(-line * line);
        color = over(vec4(0.0, 0.0, 0.0, clamp(shade * clear_, 0.0, 1.0)), color);
    }

    if (cover > 0.0) {
        float inside = max(-edge, 0.0);
        // The bar keeps its place, and only the words bend.
        float meet = exp(-inside / (kMeet * unit));
        float inset = kInset * unit * clear_ * (1.0 - meet);
        vec4 glass = bar(at, inset);
        if (meet > 0.02 && clear_ > 0.0) {
            float fringe = kInset * unit * clear_ * meet * kFringe;
            glass.r = bar(at, inset + fringe).r;
            glass.b = bar(at, max(inset - fringe, 0.0)).b;
            glass.a = max(glass.a, max(glass.r, glass.b));
        }
        // Coloured until it is touched.
        glass = over(ink(uPill, pow(1.0 - clear_, 1.6)), glass);

        float turn = max(1.0 - inside / (kDepth * unit), 0.0);
        vec3 words;
        if (turn * clear_ < 0.01) {
            words = vec3(chosenAt(at, 0.0));
        } else {
            // Straight in from the nearest point of the rim.
            vec2 arm = max(
                abs(from) - (halfSize - min(halfSize.x, halfSize.y)), 0.0);
            vec2 inward = -sign(from) * arm / max(length(arm), 0.001);
            vec2 shift = inward * kReach * unit * turn * turn * clear_;
            float blur = kHaze * unit * clear_
                * exp(-inside / (kHazeDepth * unit));
            words = vec3(
                chosenAt(at + shift * (1.0 + kSplit), blur),
                chosenAt(at + shift, blur),
                chosenAt(at + shift * (1.0 - kSplit), blur)
            );
        }
        words *= uChosen.a;
        glass = vec4(uChosen.rgb * words + glass.rgb * (1.0 - words),
            max(words.r, max(words.g, words.b)) * (1.0 - glass.a) + glass.a);

        // Light gathered along the rim, brightest above and below, and a soft
        // shade across the upper half.
        float up = abs(from.y) / halfSize.y;
        float near_ = exp(-inside / (0.7 * unit));
        float wide = exp(-inside / (4.0 * unit));
        if (dark) {
            float light = (0.27 * near_ + 0.08 * wide)
                * mix(0.6, 1.0, up * up);
            glass = over(vec4(light * clear_), glass);
        } else {
            float lie = (from.y / halfSize.y + 0.5) / 0.32;
            glass = over(
                vec4(0.0, 0.0, 0.0, 0.028 * exp(-lie * lie) * clear_), glass);
            glass = over(vec4(0.09, 0.11, 0.18, 1.0)
                * 0.24 * near_ * clear_, glass);
        }
        color = mix(color, glass, cover);
    }
    fragColor = color;
}
