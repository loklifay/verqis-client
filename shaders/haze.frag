#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

// The theme's background, three colours from the accent or in shades, and how
// the haze moves: time already carries the speed.
uniform vec2 uSize;
uniform float uTime;
uniform float uSwirl;
uniform float uVivid;
uniform float uGlow;
uniform float uSeed;
uniform vec3 uBackground;
uniform vec3 uColor0;
uniform vec3 uColor1;
uniform vec3 uColor2;

out vec4 fragColor;

float hash(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float permute(float x) {
    return mod((34.0 * x + 1.0) * x, 289.0);
}

// Exact in 32-bit floats: a fract-based hash amplifies the rounding a mobile
// compiler's reordering leaves, so two cells disagree on the corner they
// share and the cell borders show as straight streaks.
float cellHash(vec2 cell) {
    return permute(permute(cell.x) + cell.y) / 289.0;
}

// A quintic fade: under the warping a cubic one shows the cell borders.
float noise(vec2 p) {
    vec2 floored = floor(p);
    vec2 f = p - floored;
    vec2 cell = mod(floored, 289.0);
    vec2 next = mod(cell + 1.0, 289.0);
    vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    return mix(
        mix(cellHash(cell), cellHash(vec2(next.x, cell.y)), u.x),
        mix(cellHash(vec2(cell.x, next.y)), cellHash(next), u.x),
        u.y
    );
}

float fbm(vec2 p) {
    float value = 0.0;
    float amplitude = 0.5;
    mat2 turn = mat2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < 4; i++) {
        value += amplitude * noise(p);
        p = turn * p * 2.03;
        amplitude *= 0.5;
    }
    return value;
}

// A smoothstep with the same slope at its middle that never levels off: a
// clamped ramp leaves flat patches whose straight borders read as facets.
float soft(float low, float high, float x) {
    return 1.0 / (1.0 + exp(-3.0 * (2.0 * x - low - high) / (high - low)));
}

void main() {
    vec2 coord = FlutterFragCoord().xy;
    vec2 uv = coord / uSize;
    float aspect = uSize.x / uSize.y;
    vec2 p = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);
    float t = uTime;
    vec2 seed = vec2(uSeed * 7.31, uSeed * 3.17);

    vec2 q = vec2(
        fbm(p * 1.4 + seed + vec2(0.0, t)),
        fbm(p * 1.4 + seed + vec2(5.2, -0.8 * t))
    );
    vec2 r = vec2(
        fbm(p * 1.8 + 3.0 * uSwirl * q + vec2(1.7 + 0.6 * t, 9.2)),
        fbm(p * 1.8 + 3.0 * uSwirl * q + vec2(8.3, 2.8 - 0.5 * t))
    );
    float layer = fbm(p * 1.2 + 2.0 * r + seed);

    vec3 colour = mix(uColor0, uColor1, soft(0.25, 0.75, r.x));
    colour = mix(colour, uColor2, soft(0.35, 0.85, layer));
    float luminance = dot(colour, vec3(0.299, 0.587, 0.114));
    colour = luminance + (colour - luminance) * (0.5 + 1.5 * uVivid);

    // Clouds with clear sky between them, or the haze is a flat wash.
    float density = soft(0.3, 0.72, fbm(p * 0.9 + uSwirl * q + vec2(0.3 * t)));
    float amount = (0.45 + 0.55 * uVivid) * density;
    amount *= (1.0 - 0.3 * dot(p, p)) * (1.0 + 0.6 * uGlow);

    vec3 result = mix(uBackground, clamp(colour, 0.0, 1.0), clamp(amount, 0.0, 1.0));
    // A slow gradient over a whole screen bands in 8 bits.
    result += (hash(coord) - 0.5) / 255.0;
    fragColor = vec4(result, 1.0);
}
