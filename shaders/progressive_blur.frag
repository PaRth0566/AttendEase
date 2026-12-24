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

uniform sampler2D uPage;

out vec4 fragColor;

// Reads each side of the pixel.
const int kReads = 20;
// How far out they reach, in sigmas. Past this a Gaussian adds almost nothing.
const float kReach = 2.6;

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

void main() {
    vec2 here = FlutterFragCoord().xy;

    // The same curve as ProgressiveBlur.falloff.
    float down = (here.y - uTop) / uHeight;
    float t = clamp((down - uSolid) / max(1.0 - uSolid, 0.0001), 0.0, 1.0);
    float left = 1.0 - t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
    float sigma = uSigma * left;

    // Too little to see, and the page has to come through untouched.
    if (sigma < 0.25) {
        fragColor = page(here);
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
    float grey = dot(color.rgb, vec3(0.2126, 0.7152, 0.0722));
    float richer = mix(1.0, uSaturation, left);
    fragColor = vec4(clamp(mix(vec3(grey), color.rgb, richer), 0.0, color.a), color.a);
}
