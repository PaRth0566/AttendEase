// A blur that is strongest at the top of a strip and fades to nothing at its
// foot. Used by lib/widgets/progressive_blur.dart, which runs it twice: once
// across and once down, which together make a round blur for far fewer reads.

#version 460 core
precision highp float; // mediump bands on phones

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;       // the page behind, in physical pixels; the engine sets it
uniform vec2 uDirection;  // (1, 0) across, (0, 1) down
uniform float uTop;       // the strip's top edge on the screen, physical pixels
uniform float uHeight;    // the strip's height, physical pixels
uniform float uSigma;     // the blur at the top, physical pixels
uniform float uSolid;     // how far down it stays at full strength, 0 to 1
uniform float uSaturation; // how much richer colours are at the top; 1 leaves them
uniform vec4 uTint;       // laid over the blur: its colour, and its opacity at the top
uniform vec2 uTintFade;   // how far down it holds, 0 to 1, and its opacity at the foot

uniform sampler2D uPage;

out vec4 fragColor;

// Reads each side of the pixel.
const int kReads = 20;
// How far out they reach, in sigmas. Past this a Gaussian adds almost nothing.
const float kReach = 2.6;
// How fast the blur falls away. The same as ProgressiveBlur._blurDecay.
const float kDecay = 4.0;

vec4 page(vec2 position) {
    // Reflected at the edges of the screen, so they do not smear. The outermost
    // row of the first pass comes back empty, so reads stop one pixel short.
    vec2 inside = uSize - abs(uSize - abs(position));
    vec2 uv = clamp(inside, vec2(1.5), uSize - 1.5) / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    return texture(uPage, uv);
}

// How much is left at [down] of something that holds until [solid].
float falloff(float down, float solid) {
    float t = clamp((down - solid) / max(1.0 - solid, 0.0001), 0.0, 1.0);
    return 1.0 - t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
}

// How far a colour is from the grey that looks as bright.
vec3 colourfulness(vec3 color) {
    return color - dot(color, vec3(0.2126, 0.7152, 0.0722));
}

// The tint is mixed in here and not drawn on top. A see-through gradient over
// its own colour is rounded a shade up or down on each row, and on a plain page
// that shows as hairlines from side to side. Mixed, it comes out exact.
vec4 tinted(vec4 color, float down) {
    float opacity = mix(uTintFade.y, uTint.a, falloff(down, uTintFade.x));
    return vec4(mix(color.rgb, uTint.rgb * color.a, opacity), color.a);
}

// A screen has 256 shades of each colour, and the fade over a white card crosses
// about fifteen of them. Rounded alike, a whole row changes shade at once, and
// each change is a line from side to side that stays put while the page scrolls.
// This rounds neighbouring pixels differently, so that no row changes together.
// It is under half a shade, so a colour that needs no rounding is left alone.
vec4 dithered(vec4 color, vec2 here) {
    // Each colour gets its own pattern, and so does each pass.
    vec2 at = floor(here) + uDirection * 37.0;
    vec3 noise = vec3(
        fract(52.9829189 * fract(dot(at, vec2(0.06711056, 0.00583715)))),
        fract(52.9829189 * fract(dot(at + 11.0, vec2(0.00583715, 0.06711056)))),
        fract(52.9829189 * fract(dot(at + 23.0, vec2(0.06711056, 0.00583715))))
    );
    vec3 nudged = color.rgb + (noise - 0.5) * (0.96 / 255.0);
    return vec4(clamp(nudged, 0.0, color.a), color.a);
}

void main() {
    vec2 here = FlutterFragCoord().xy;

    // The same curves as ProgressiveBlur.falloff and blurFalloff.
    float down = (here.y - uTop) / uHeight;
    float t = clamp((down - uSolid) / max(1.0 - uSolid, 0.0001), 0.0, 1.0);
    float left = falloff(down, uSolid);
    float end = exp(-kDecay);
    float sigma = uSigma * (exp(-kDecay * t) - end) / (1.0 - end);

    // Too little to see, and the page has to come through untouched.
    if (sigma < 0.25) {
        fragColor = dithered(tinted(page(here), down), here);
        return;
    }

    // A wide blur skips pixels between reads, and at the same spots everywhere
    // that weaves a grid into the picture. Each line starts from a different
    // spot instead, and the other pass evens the lines out.
    float stride = max(sigma * kReach / float(kReads), 1.0);
    float line = floor(dot(here, uDirection.yx));
    float start = (fract(line * 0.61803399) - 0.5) * (stride - 1.0);

    float falloff = -0.5 / (sigma * sigma);
    vec4 sum = vec4(0.0);
    float total = 0.0;
    for (int i = -kReads; i <= kReads; i++) {
        float away = start + float(i) * stride;
        float weight = exp(falloff * away * away);
        sum += weight * page(here + uDirection * away);
        total += weight;
    }
    vec4 color = sum / total;
    // A blur mixes colours toward grey. This gives them back.
    // The tint is the page's own colour, and rarely a pure grey. What it would
    // gain is taken off again, or bare page would change shade along a line.
    float richer = mix(1.0, uSaturation, left) - 1.0;
    vec3 gain = colourfulness(color.rgb) - colourfulness(uTint.rgb) * color.a;
    vec3 rich = clamp(color.rgb + gain * richer, 0.0, color.a);
    fragColor = dithered(tinted(vec4(rich, color.a), down), here);
}
