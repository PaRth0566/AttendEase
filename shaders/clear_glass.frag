#version 460 core
precision highp float;
#include <flutter/runtime_effect.glsl>

// A port of FinFlow's nav bar glass: `GlassMaterialShader` in its
// glass-menu-android module, vendored there from rit3zh/expo-glass-custom-menu
// (MIT, see clear_glass.LICENSE). Only the resting capsule is ported: no press
// light, and no shadow, which at rest is about 1% black. The drops that run
// together, and their shadow, are AttendEase's own.
uniform vec2 uSize;        // set by the engine: the page's texture, in pixels
uniform vec2 uCenter;      // the capsule, in pixels
uniform vec2 uHalf;
uniform float uRadius;
uniform float uDensity;
uniform vec4 uLens;        // inner height, inner amount, outer height, outer amount
uniform vec4 uFace;        // saturation, black, white, roll-off
uniform float uFill;
uniform vec4 uTint;
uniform vec2 uLight;       // key threshold, rim strength
uniform vec4 uDropA;       // drops to draw instead of the capsule: x, y, radius,
uniform vec4 uDropB;       // and how far each end is drawn out sideways
uniform vec4 uDropC;
uniform vec2 uJoin;        // reach of the necks between them (0: the capsule), shadow
uniform float uPair;       // 1: the capsule and a second one, in uDropA as x, y and half size
uniform sampler2D uPage;

out vec4 fragColor;

vec2 safeNormal(vec2 v) { return v / max(length(v), 0.000001); }

vec3 roundedField(vec2 point, vec2 halfExtent, float radius) {
    float expandedRadius = radius * 1.5286649465560913;
    vec2 curvature = clamp(2.8915570351735034 -
        1.4457785175867517 * (halfExtent * 2.0) / expandedRadius, 0.0, 1.0);
    float baseRadius = mix(expandedRadius, radius, max(curvature.x, curvature.y));
    vec2 edge = abs(point) - halfExtent;
    vec2 circle = edge + baseRadius;
    float interior = min(max(circle.x, circle.y), 0.0);
    vec2 z = max((edge + expandedRadius) / expandedRadius, 0.0);
    float largest = max(z.x, z.y);
    float t = largest > 0.0 ? clamp(min(z.x, z.y) / largest, 0.0, 1.0) : 0.0;
    float d = length(z);
    float polynomial = ((((-0.926054 * t + 3.15601) * t - 3.64122) * t +
        1.26803) * t + 0.268531) * t * t;
    float raw = d + 1.0 - 1.0 / (1.0 - polynomial * clamp(d, 0.0, 1.0));
    float alternate = 0.3458344340324402 +
        0.6541655659675598 * length(max(1.5286649465560913 * z - 0.528665, 0.0));
    float weight = clamp((z.y > z.x ? 1.0 : -1.0) * (t - 1.0) + 0.5, 0.0, 1.0);
    float corrected = mix(mix(raw, alternate, curvature.x), mix(raw, alternate, curvature.y), weight);
    float dist = interior + expandedRadius * (corrected - 1.0);
    vec2 positive = safeNormal(max(circle, 0.0));
    if (positive.x + positive.y <= 0.0)
        positive = circle.x > circle.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    vec2 normal = positive * vec2(point.x < 0.0 ? -1.0 : 1.0, point.y < 0.0 ? -1.0 : 1.0);
    vec2 oval = safeNormal(vec2(point.x, point.y * halfExtent.x / max(halfExtent.y, 0.000001)));
    return vec3(dist, safeNormal(mix(normal, oval, 0.5)));
}

vec3 drop(vec2 p, vec4 d) {
    vec2 v = p - d.xy;
    v.x -= clamp(v.x, -d.w, d.w);
    return vec3(length(v) - d.z, safeNormal(v));
}
// Two shapes as one, with a neck between them where they come close.
vec3 join(vec3 a, vec3 b) {
    float h = max(uJoin.x - abs(a.x - b.x), 0.0) / uJoin.x;
    vec3 near = a.x < b.x ? a : b;
    vec3 far = a.x < b.x ? b : a;
    return vec3(near.x - h * h * uJoin.x * 0.25, mix(near.yz, far.yz, h * 0.5));
}
vec3 shape(vec2 p) {
    if (uJoin.x <= 0.0) return roundedField(p - uCenter, uHalf, uRadius);
    vec3 field = uPair > 0.0
        ? join(roundedField(p - uCenter, uHalf, uRadius),
               roundedField(p - uDropA.xy, uDropA.zw, min(uDropA.z, uDropA.w)))
        : join(join(drop(p, uDropA), drop(p, uDropB)), drop(p, uDropC));
    // Down the middle of a neck its two sides pull opposite ways. Easing to
    // nothing there keeps a crease out of it.
    field.yz /= max(length(field.yz), 0.35);
    return field;
}

float gaussianTail(float value) {
    float x = clamp(value, -2.0, 2.0);
    float q = x * x;
    return (((0.00295448 * q - 0.03445430) * q + 0.168213) * q - 0.560546) * x + 0.5;
}
float strip(float depth, float height, float curvature, float aa) {
    float u = clamp(depth / max(height, 0.000001), 0.0, 1.0);
    float profile = mix(u < 1.0 ? 1.0 : 0.0, 1.0 - u, curvature);
    return profile * clamp(depth / aa + 0.5, 0.0, 1.0) * clamp((height - depth) / aa + 0.5, 0.0, 1.0);
}
float angular(float alignment, float threshold) {
    return clamp((alignment - threshold) / max(1.0 - threshold, 0.000001), 0.0, 1.0);
}
float bias(float coverage, float amount) {
    return coverage / max(1.0 + amount * (1.0 - coverage), 0.000001);
}
float antialias(vec3 field) { return max(abs(field.y) + abs(field.z), 0.0001); }

// The line of light just outside the edge.
float strokeKeyFill(vec3 field, float coverage) {
    float aa = antialias(field);
    float line = (1.0 - coverage) * clamp((0.5333333 * uDensity - field.x) / aa + 0.5, 0.0, 1.0);
    return bias(line * angular(field.y, uLight.x), 0.5) + bias(line * angular(-field.y, uLight.x), 0.5);
}
float ringCoverage(float shifted, float coverage) {
    float a = shifted / (5.0 * uDensity) * 0.70710678;
    float b = (shifted + 4.0 * uDensity) / (5.0 * uDensity) * 0.70710678;
    return clamp(gaussianTail(a) - gaussianTail(b), 0.0, 1.0) * 0.06 * coverage;
}
float highlight(vec3 field, float height) {
    float depth = -field.x;
    float aa = antialias(field);
    float alignment = -field.z; // light from straight above
    float direct = strip(depth, height, 0.75, aa);
    float diffuse = strip(depth, height * 8.0, 1.0, aa);
    float spread = 0.17364818;
    float wide = 0.61566148;
    return direct * angular(alignment, spread) + direct * angular(-alignment, spread)
        + bias(diffuse * angular(alignment, wide), 11.3333333)
        + bias(diffuse * angular(-alignment, wide), 11.3333333);
}
float displacement(float dist, float inverseHeight, float amount) {
    float u = clamp(-dist * inverseHeight, 0.0, 1.0);
    return amount * (1.0 - clamp(sqrt(u * (2.0 - u)), 0.0, 1.0));
}

vec3 fetch(vec2 pixel) {
    vec2 uv = pixel / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    return texture(uPage, uv).rgb;
}
// Impeller samples a backdrop with nearest neighbour, Android with linear.
vec3 page(vec2 coord) {
    vec2 px = clamp(coord, vec2(1.0), uSize - 1.0) - 0.5;
    vec2 f = fract(px);
    vec2 p = floor(px) + 0.5;
    return mix(mix(fetch(p), fetch(p + vec2(1.0, 0.0)), f.x),
               mix(fetch(p + vec2(0.0, 1.0)), fetch(p + vec2(1.0, 1.0)), f.x), f.y);
}
vec3 face(vec3 color) {
    vec3 weights = vec3(0.2126, 0.7152, 0.0722);
    float luminance = dot(color, weights);
    if (uFace.w > 0.0) {
        float gain = clamp(1.0 - luminance * uFace.w, 0.0, 1.0);
        color = mix(vec3(luminance * gain), color * gain, 1.0 + 0.3 * (1.0 - gain));
        luminance = dot(color, weights);
    }
    color = (luminance * (uFace.z - uFace.y) + uFace.y) + (color - luminance) * uFace.x;
    color = mix(color, vec3(1.0), uFill);
    return mix(color, uTint.rgb, uTint.a);
}
vec3 vibrant(vec3 c) {
    return vec3(dot(vec3(1.1201999, -0.1894, -0.019), c),
                dot(vec3(-0.0563, 0.9871, -0.0191), c),
                dot(vec3(-0.0563, -0.1893, 1.1574), c)) + 0.1471;
}

void main() {
    vec2 p = FlutterFragCoord().xy;
    vec3 field = shape(p);
    float depth = -field.x;
    float coverage = clamp(0.5 - field.x / antialias(field), 0.0, 1.0);
    float key = depth < 2.0 ? strokeKeyFill(field, coverage) : 0.0;
    float ring = 0.0;
    if (depth < 22.0 * uDensity) {
        float shifted = shape(p - vec2(0.0, 8.0 * uDensity)).x;
        ring = ringCoverage(shifted, coverage);
    }
    float shadow = uJoin.y <= 0.0 ? 0.0 : uJoin.y *
        (1.0 - smoothstep(-3.0 * uDensity, 6.0 * uDensity, shape(p - vec2(0.0, uDensity)).x));
    if (coverage <= 0.0 && key <= 0.000001) {
        fragColor = vec4(0.0, 0.0, 0.0, shadow);
        return;
    }

    vec3 original = page(p);
    vec3 filtered = original;
    if (coverage > 0.0) {
        if (depth < uLens.x)
            filtered = page(p + displacement(field.x, 1.0 / uLens.x, uLens.y) * field.yz);
        float weight = clamp((field.x + uDensity) / uDensity, 0.0, 1.0) * 0.6;
        if (weight > 0.0) {
            vec3 outer = page(p + displacement(field.x, 1.0 / uLens.z, uLens.w) * field.yz);
            filtered = mix(filtered, outer, weight);
        }
    }

    vec4 covered = vec4(face(filtered), 1.0) * coverage;
    covered.rgb *= 1.0 - ring;
    covered.a = covered.a * (1.0 - ring) + ring;

    if (key > 0.000001 && covered.a < 1.0) {
        vec3 corrected = min(face(original), original);
        covered.rgb += (1.0 - covered.a) * mix(original, corrected, key);
        covered.a = mix(covered.a, 1.0, key);
    }
    if (depth < 9.0 * uDensity && depth > -5.0) {
        float rim = strip(depth, uDensity, 0.75, antialias(field)) * uLight.y;
        float mask = clamp(max(highlight(field, uDensity), rim), 0.0, 1.0);
        // The rim takes its colour from what is behind it.
        vec3 actual = covered.rgb + (1.0 - covered.a) * original;
        vec3 light = clamp(vibrant(actual), vec3(-0.75), vec3(1.2));
        covered = vec4(light * mask + covered.rgb * (1.0 - mask), mask + covered.a * (1.0 - mask));
    }
    covered.a += (1.0 - covered.a) * shadow;
    fragColor = clamp(covered, 0.0, 1.0);
}
