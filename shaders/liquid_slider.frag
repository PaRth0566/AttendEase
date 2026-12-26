// The slider of lib/widgets/liquid_slider.dart: a track, and a white thumb that
// clears into a lens over it.
//
// The way the lens bends light is the "radial" model described at
// https://glass.rit3zh.dev/docs/optics. The code is this app's own, and its
// numbers were fitted to pictures of the slider on that site.

#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec4 uTrack; // left end, right end, middle, half its thickness
uniform vec4 uLens;  // its middle, then half its width and height
uniform vec4 uState; // where the fill ends, how clear the lens is, a pixel, dark
uniform vec4 uStops; // the first, the gap between them, how many, their radius
uniform vec4 uEmpty; // the empty part of the track
uniform vec4 uFull;  // the filled part
uniform vec4 uPage;  // what the slider lies on

out vec4 fragColor;

// The size of lens that the lengths below are for.
const float kHalfHeight = 18.5;

// Light bends most at the rim, and this much less a step further in.
const float kBend = 0.348;
const float kFalloff = 11.18;
const float kPower = 4.57;
// Red bends more than green, and blue less.
const float kSplit = 0.301;
// How far out of focus the rim is, and how soon that clears further in.
const float kHaze = 4.95;
const float kHazeFalloff = 5.9;

// A corner is a little squarer than a circle, and starts a little sooner.
const float kCorner = 2.2;
const float kShoulder = 1.08;

// From the edge of the lens. Under 0 inside.
float lensEdge(vec2 at, vec2 halfSize) {
    float radius = halfSize.y;
    float wide = min(radius * kShoulder, halfSize.x);
    vec2 arm = vec2((abs(at.x) - halfSize.x) / wide + 1.0, abs(at.y) / radius);
    arm = max(arm, vec2(0.0001));
    return radius
        * (pow(pow(arm.x, kCorner) + pow(arm.y, kCorner), 1.0 / kCorner) - 1.0);
}

// From the edge of a bar with round ends.
float barEdge(vec2 at, float left, float right, float thick) {
    float past = max(max(left + thick - at.x, at.x - (right - thick)), 0.0);
    return length(vec2(past, at.y)) - thick;
}

float rise(float t) {
    return 1.0 / (1.0 + exp(-clamp(1.7 * t, -30.0, 30.0)));
}

// How much of a bar covers a point, [blur] out of focus.
float barCover(vec2 at, float left, float right, float thick, float blur) {
    float sharp = clamp(
        0.5 - barEdge(at, left, right, thick) / uState.z, 0.0, 1.0);
    float b = max(blur, 0.05);
    float hazy = (rise((at.y + thick) / b) - rise((at.y - thick) / b))
        * rise((at.x - left) / b) * rise((right - at.x) / b);
    return mix(sharp, hazy, smoothstep(0.25, 0.9, blur));
}

vec4 over(vec4 top, vec4 below) {
    return top + below * (1.0 - top.a);
}

// The track at a point, [blur] out of focus.
vec4 track(vec2 at, float blur) {
    float thick = uTrack.w;
    float bar = barCover(at, uTrack.x, uTrack.y, thick, blur);
    vec4 color = vec4(uEmpty.rgb, 1.0) * uEmpty.a * bar;

    float end = max(uState.x, uTrack.x + 2.0 * thick);
    float fill = barCover(at, uTrack.x, end, thick, blur);
    fill *= smoothstep(0.0, 2.0 * thick, uState.x - uTrack.x);
    color = mix(color, vec4(uFull.rgb, 1.0), fill);

    if (uStops.z > 0.5) {
        float stop = floor((at.x - uStops.x) / uStops.y + 0.5);
        stop = clamp(stop, 0.0, uStops.z - 1.0);
        float away = length(at - vec2(uStops.x + stop * uStops.y, 0.0));
        float dot_ = clamp(0.5 - (away - uStops.w) / uState.z, 0.0, 1.0)
            * (1.0 - smoothstep(0.5, 2.0, blur));
        vec4 plain = uState.w > 0.5
            ? vec4(vec3(0.32), 0.32)
            : vec4(vec3(0.0), 0.32);
        color = over(mix(plain, vec4(0.7), fill) * dot_, color);
    }
    return color;
}

void main() {
    vec2 at = FlutterFragCoord().xy;
    vec2 from = at - uLens.xy;
    vec2 halfSize = uLens.zw;
    float unit = halfSize.y / kHalfHeight;
    float clear_ = clamp(uState.y, 0.0, 1.0);
    float pixel = uState.z;
    bool dark = uState.w > 0.5;

    float edge = lensEdge(from, halfSize);
    float cover = clamp(0.5 - edge / pixel, 0.0, 1.0);

    // Around the lens: the track, in its shadow.
    vec4 color = track(vec2(at.x, at.y - uTrack.z), 0.0);
    float drop = lensEdge(from - vec2(0.0, (dark ? 4.4 : 3.5) * unit), halfSize);
    float spread = (dark ? 19.4 : 13.0) * unit;
    float shade = (dark ? 0.197 : 0.125) * (1.0 - smoothstep(-spread, spread, drop));
    // A thin dark line lies close round the glass, mostly at its two ends.
    float side = clamp(abs(from.x) / halfSize.x, 0.0, 1.0);
    float line = (edge - 0.35) / 0.45;
    shade += (dark ? 0.09 + 0.2 * side * side : 0.05 + 0.11 * side * side)
        * exp(-line * line) * mix(0.1, 1.0, clear_);
    color = over(vec4(0.0, 0.0, 0.0, clamp(shade, 0.0, 1.0)), color);

    if (cover > 0.0) {
        float inside = max(-edge, 0.0);
        float bend = kBend * exp(-kFalloff * inside / halfSize.y) * clear_;
        // Frosted until it is all the way up.
        float blur = kHaze * unit * exp(-kHazeFalloff * inside / halfSize.y)
            * clear_ + 2.0 * (1.0 - clear_);
        vec3 nearer = pow(
            1.0 - min(bend * vec3(1.0 + kSplit, 1.0, 1.0 - kSplit), 1.0),
            vec3(kPower)
        );
        vec2 middle = vec2(uLens.x, uLens.y - uTrack.z);
        vec4 red = track(middle + from * nearer.r, blur);
        vec4 green = track(middle + from * nearer.g, blur);
        vec4 blue = track(middle + from * nearer.b, blur);
        // The three can cover the page by different amounts, and a pixel has only
        // one amount to give.
        float most = max(red.a, max(green.a, blue.a));
        vec4 glass = vec4(
            vec3(red.r, green.g, blue.b)
                + uPage.rgb * (most - vec3(red.a, green.a, blue.a)),
            most
        );

        glass = over(vec4(dark ? 0.099 : 0.04), glass);
        // A soft shade across the upper half.
        float lie = dark
            ? (from.y / unit + 7.14) / 4.11
            : (from.y / unit + 8.04) / 4.34;
        float band = (dark ? 0.178 : 0.078) * exp(-lie * lie)
            * (1.0 - smoothstep(14.0, 27.0, abs(from.x) / unit));
        glass = over(vec4(0.0, 0.0, 0.0, band), glass);
        // Light gathered along the rim.
        float rim = dark ? 0.087 * exp(-inside / 1.83) : 0.0;
        glass = over(vec4(rim), glass);

        // Solid white until it is touched.
        glass = mix(glass, vec4(1.0), pow(1.0 - clear_, 1.2));
        color = mix(color, glass, cover);
    }
    fragColor = color;
}
