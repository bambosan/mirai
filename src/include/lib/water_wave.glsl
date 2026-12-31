#ifndef WATER_WAVE_INCLUDED
#define WATER_WAVE_INCLUDED

#ifdef MATERIAL_WATER_PREPASS
SAMPLER2D(s_VoronoiDistance);
float voronoi2d(vec2 uv) { return texture(s_VoronoiDistance, uv * 0.00390625).r; }
#else
#include "noises.glsl"
#endif

float waterWaves(vec2 pos, vec2 warpDir, float time) {
    pos *= vec2(0.05, 0.025) * 256.0;

    float amp = 1.0;
    float sum = 0.0;

    for (int i = 0; i < 3; i++) {
        float dist = voronoi2d(pos + vec2(time * 30.0 * amp, 0.0));
        sum += dist * amp;
        amp *= 0.5;
        pos += max(1.0 - dist, 0.0) * warpDir * 0.5;
        pos *= 2.0;
    }

    sum *= 0.57142857142;
    return clamp(sum, 0.0, 1.0);
}

vec3 calcWaterNormal(vec2 pos, vec2 warpDir, float time, float d) {
    float h = waterWaves(pos, warpDir, time);
    float hx = waterWaves(pos + vec2(d, 0.0), warpDir, time);
    float hy = waterWaves(pos + vec2(0.0, d), warpDir, time);
    return normalize(vec3(h - hx, h - hy, 1.0));
}

float calcCaustic(vec3 position, vec3 lightDir, float time) {
    vec3 rL = refract(-lightDir, vec3(0.0, 1.0, 0.0), 0.75);
    vec2 p = position.xz - rL.xz * position.y / rL.y;

    const float d = 0.1;
    float h  = waterWaves(p, vec2(1.0), time);
    float hl = waterWaves(p - vec2(d, 0.0), vec2(1.0), time);
    float hr = waterWaves(p + vec2(d, 0.0), vec2(1.0), time);
    float hd = waterWaves(p - vec2(0.0, d), vec2(1.0), time);
    float hu = waterWaves(p + vec2(0.0, d), vec2(1.0), time);

    float focus = smoothstep(0.0, 0.2, 4.0 * h - (hl + hr + hd + hu));
    return h * h * 3.0 + focus;
}

#endif
