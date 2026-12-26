// A glass menu while it grows out of its button, while it is open and touched,
// and while it is drawn back in: the glass, its shadow and what is written on it,
// all in one go.
//
// It works from pictures taken once, of the page behind and of the words, each
// with a blurred copy. Blurring the screen again for every frame is what made the
// first version of this slow.
//
// The outline, the glass and the springs that move them are ported from
// rit3zh/expo-glass-custom-menu (MIT, see clear_glass.LICENSE), like
// clear_glass.frag. The pill under the finger is AttendEase's own.

#version 460 core
precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec4 uDrop;        // the menu: middle, then half its width and height
uniform vec4 uButton;      // what is left of the button (the same)
uniform vec3 uBlend;       // corner of the menu, of the button, reach of the neck
uniform float uPixel;      // the size of a pixel
uniform vec4 uPageAt;      // where the pictures lie: left, top, width, height
uniform vec4 uRowsAt;
uniform vec4 uWordsAt;
uniform vec4 uInk;         // rows: how solid, how soft; the button's words: same
uniform vec4 uLens;        // page: depth and strength of the bend, softness; rows: depth
uniform vec4 uFace;        // saturation, black, white, roll-off
uniform vec4 uTint;
uniform vec3 uLight;       // fill, key threshold, rim strength
uniform vec4 uShadow;      // softness, strength, drop; how solid all of it is
uniform vec4 uPill;        // the pill under the finger: middle, half its size
uniform vec4 uPillLook;    // how much of it there is, its shade: white, strength; bend
uniform vec4 uTouch;       // the light under the finger: x, y, reach, strength
uniform vec2 uClear;       // from frosted, 0, to clear, 1; and 1 in dark mode

uniform sampler2D uPage;
uniform sampler2D uPageSoft;
uniform sampler2D uRows;
uniform sampler2D uRowsSoft;
uniform sampler2D uWords;
uniform sampler2D uWordsSoft;

out vec4 fragColor;

vec2 safeNormal(vec2 v) { return v / max(length(v), 0.000001); }

// Pictures drawn a moment ago are upside down in OpenGLES.
vec2 within(vec2 p, vec4 rect) {
    vec2 uv = (p - rect.xy) / rect.zw;
#ifdef IMPELLER_TARGET_OPENGLES
    uv.y = 1.0 - uv.y;
#endif
    return uv;
}
float inside(vec2 uv) {
    vec2 s = step(vec2(0.0), uv) * step(uv, vec2(1.0));
    return s.x * s.y;
}

// Distance to a rounded box, below 0 inside, and the way out of it.
vec3 roundedField(vec2 point, vec2 halfExtent, float radius) {
    float expandedRadius = max(radius, 0.001) * 1.5286649465560913;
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
float displacement(float dist, float inverseHeight, float amount) {
    float u = clamp(-dist * inverseHeight, 0.0, 1.0);
    return amount * (1.0 - clamp(sqrt(u * (2.0 - u)), 0.0, 1.0));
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
    color = mix(color, vec3(1.0), uLight.x);
    return mix(color, uTint.rgb, uTint.a);
}
vec3 vibrant(vec3 c) {
    return vec3(dot(vec3(1.1201999, -0.1894, -0.019), c),
                dot(vec3(-0.0563, 0.9871, -0.0191), c),
                dot(vec3(-0.0563, -0.1893, 1.1574), c)) + 0.1471;
}


// The menu and the button as one shape, with a neck between them.
vec3 outline(vec2 p) {
    float reach = uBlend.z;
    vec3 a = roundedField(p - uDrop.xy, uDrop.zw, uBlend.x + reach * 0.7);
    if (uButton.z <= 0.0) return a;
    vec3 b = roundedField(p - uButton.xy, uButton.zw, uBlend.y);
    // Less where the two face the same way: there is no gap there to bridge, only
    // a shoulder to round off.
    float k = reach * mix(1.9, 3.6, smoothstep(-0.95, 0.5, -dot(a.yz, b.yz)));
    vec3 near = a.x < b.x ? a : b;
    if (k <= 0.01) return near;
    vec3 far = a.x < b.x ? b : a;
    float h = max(k - abs(a.x - b.x), 0.0) / k;
    vec3 field = vec3(near.x - h * h * h * k / 6.0, mix(near.yz, far.yz, h * 0.5));
    // Down the middle of a neck its two sides pull opposite ways. Easing to
    // nothing there keeps a crease out of it.
    field.yz /= max(length(field.yz), 0.35);
    return field;
}

vec3 page(vec2 at, float depth) {
    vec2 uv = clamp(within(at, uPageAt), vec2(0.001), vec2(0.999));
    vec3 soft = texture(uPageSoft, uv).rgb;
    // Clear glass is in focus at the rim, where it bends the page.
    float blur = uLens.z * mix(1.0, smoothstep(3.0, 17.0, depth), uClear.x);
    return blur >= 0.99 ? soft : mix(texture(uPage, uv).rgb, soft, blur);
}

vec4 ink(vec2 at) {
    vec4 color = vec4(0.0);
    if (uInk.x > 0.002) {
        vec2 uv = within(at, uRowsAt);
        vec4 rows = uInk.y <= 0.002 ? texture(uRows, uv)
            : mix(texture(uRows, uv), texture(uRowsSoft, uv), uInk.y);
        color = rows * (uInk.x * inside(uv));
    }
    if (uInk.z > 0.002) {
        vec2 uv = within(at, uWordsAt);
        vec4 words = mix(texture(uWords, uv), texture(uWordsSoft, uv), uInk.w);
        color += words * (uInk.z * inside(uv)) * (1.0 - color.a);
    }
    return color;
}

// The edge of clear glass: a thin line that the light from the top left runs
// along, and a finer one just inside, which is how thick the glass is.
vec3 litRim(vec3 color, float depth, vec2 n, float pool) {
    float facing = dot(n, vec2(-0.6, -0.8));
    float lamp = mix(0.3, 1.0, smoothstep(0.1, 1.0, abs(facing)))
        * (facing < 0.0 ? 0.62 : 1.0);
    float u = (depth - 0.55) / 0.62;
    float hair = exp(-u * u);
    float within_ = max(depth, 0.0);
    if (uClear.y > 0.5) {
        float v = (depth - 3.3) / 0.8;
        color += exp(-within_ / 1.9) * 0.2 * lamp + exp(-v * v) * 0.15 * lamp * lamp;
        return color + hair * (0.16 + 0.62 * lamp + 0.25 * pool);
    }
    vec3 shade = vec3(0.106, 0.137, 0.2);
    float v = (depth - 2.5) / 0.9;
    color = mix(color, shade, exp(-within_ / 2.8) * 0.13 * (1.0 - 0.6 * lamp));
    color = mix(color, vec3(1.0), exp(-v * v) * 0.9 * lamp);
    return mix(color, shade, hair * (0.16 + 0.14 * (1.0 - lamp)));
}

void main() {
    vec2 p = FlutterFragCoord().xy;
    vec3 field = outline(p);
    float dist = field.x;
    vec2 n = field.yz;
    float depth = -dist;
    float coverage = clamp(0.5 - dist / uPixel, 0.0, 1.0);

    // A step down is worth as much distance as the edge faces that way, which
    // saves working the whole outline out again for the shadow.
    float shade = coverage >= 1.0 ? 0.0
        : gaussianTail((dist - uShadow.z * n.y) / uShadow.x) * uShadow.y;
    if (coverage <= 0.0 && dist > 1.0) {
        fragColor = vec4(0.0, 0.0, 0.0, shade * uShadow.w);
        return;
    }

    float bend = depth < uLens.x ? displacement(dist, 1.0 / uLens.x, uLens.y) : 0.0;
    vec3 behind = page(p + bend * n, depth);
    if (bend < -1.5) {
        // Glass bends blue more than red. Close to the edge that just shows.
        behind.r = page(p + bend * 0.975 * n, depth).r;
        behind.b = page(p + bend * 1.025 * n, depth).b;
    }
    vec3 color = face(behind);
    color = mix(color, behind,
        uClear.x * 0.55 * (1.0 - smoothstep(0.0, 11.0, depth)) * uTint.a);
    // It is thicker toward the edge, and catches more of the light from above.
    float thick = clamp(1.0 - depth / 16.0, 0.0, 1.0);
    thick *= thick;
    color += (1.0 - uClear.x) * thick * (0.055 * max(-n.y, 0.0) + 0.02);
    color *= 1.0 - thick * 0.07 * max(n.y, 0.0);

    // A little shade under the top edge.
    float shifted = dist - 8.0 * n.y;
    float ring = clamp(gaussianTail(shifted * 0.1414) -
        gaussianTail((shifted + 4.0) * 0.1414), 0.0, 1.0) * 0.06;
    color *= 1.0 - ring;

    // The light the finger brings with it.
    float pool = 0.0;
    if (uTouch.w > 0.001) {
        vec2 v = (p - uTouch.xy) / uTouch.z;
        pool = exp(-0.5 * dot(v, v)) * uTouch.w;
        color += uTouch.w * 0.02 + pool * 0.09;
    }

    // What is written bends with the edge of the menu, and again with the pill.
    vec2 at = p;
    if (uLens.w > 0.01) {
        float u = clamp(depth / uLens.w, 0.0, 1.0);
        at -= uLens.w * (1.0 - sqrt(max(u * (2.0 - u), 0.0))) * n;
    }
    float pillRim = 0.0;
    vec2 split = vec2(0.0);
    if (uPillLook.x > 0.002) {
        vec2 v = p - uPill.xy;
        float r = min(uPill.z, uPill.w);
        vec2 core = v - vec2(clamp(v.x, r - uPill.z, uPill.z - r), clamp(v.y, r - uPill.w, uPill.w - r));
        float d = length(core) - r;
        float on = clamp(0.5 - d / uPixel, 0.0, 1.0) * uPillLook.x;
        if (on > 0.0) {
            vec2 away = safeNormal(core);
            float e = clamp(-d / 11.0, 0.0, 1.0);
            float edge = 1.0 - sqrt(e * (2.0 - e));
            // A bead of glass: a little larger in the middle, and at the edge it
            // shows what lies further in.
            float pull = uPillLook.w * on;
            at -= (v * 0.06 + away * edge * 11.0) * pull;
            split = away * edge * edge * 0.9 * pull;
            // Lit from above, and darker where it turns away underneath.
            float lit = 1.0 + 0.45 * edge - 0.25 * v.y / max(uPill.w, 1.0);
            color = mix(color, vec3(uPillLook.y), uPillLook.z * lit * on);
            float line = clamp(1.0 + d / 1.1, 0.0, 1.0);
            float below = smoothstep(0.2, 1.0, away.y);
            color *= 1.0 - edge * below * 0.16 * on;
            pillRim = on * (line * (0.4 + 0.6 * abs(away.y)) +
                edge * edge * 0.45 * max(-away.y, 0.0));
        }
    }
    vec4 written = ink(at);
    if (dot(split, split) > 0.02) {
        // The same with the words, only where the pill bends them most.
        vec4 red = ink(at + split);
        vec4 blue = ink(at - split);
        written = vec4(red.r, written.g, blue.b, max(written.a, max(red.a, blue.a)));
    }
    color = written.rgb + color * (1.0 - written.a);
    color = mix(color, vec3(1.0), clamp(pillRim * uPillLook.w * 0.5, 0.0, 1.0));

    // The bright line round frosted glass takes its colour from what is behind it.
    vec3 clearly = uClear.x > 0.0 ? litRim(color, depth, n, pool) : color;
    if (depth < 9.0) {
        float rim = strip(depth, 1.0, 0.75, uPixel) * uLight.z;
        float alignment = -n.y;
        float direct = strip(depth, 1.0, 0.75, uPixel);
        float diffuse = strip(depth, 8.0, 1.0, uPixel);
        float light = direct * angular(abs(alignment), 0.17364818)
            + bias(diffuse * angular(abs(alignment), 0.61566148), 11.3333333);
        float mask = clamp(max(light, rim), 0.0, 1.0);
        color = mix(color, clamp(vibrant(color), vec3(0.0), vec3(1.2)), mask);
        color += direct * (0.10 * uTouch.w + 0.30 * pool);
    }
    color = mix(color, clearly, uClear.x);

    vec4 covered = vec4(clamp(color, 0.0, 1.0), 1.0) * coverage;
    covered.a += (1.0 - coverage) * shade;
    fragColor = covered * uShadow.w;
}
