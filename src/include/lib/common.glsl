#ifndef COMMON_INCLUDED
#define COMMON_INCLUDED

#define EPS_4 1e-4
#define EPS_5 1e-5
#define EPS_6 1e-6

#define PI 3.14159265359
#define HALF_PI 1.57079632679
#define INV_PI 0.31830988618

#define LUMA_REC709 vec3(0.2126, 0.7152, 0.0722)
#define MIDDLE_GRAY 0.18

#define OVERWORLD_PRE_EXPOSURE_MUL 100.0
#define NETHER_PRE_EXPOSURE_MUL 100.0
#define END_PRE_EXPOSURE_MUL 1.0

#define DIRECT_LIGHT_MULTIPLIER 1.0
#define AMBIENT_LIGHT_MULTIPLIER 1.0
#define SKY_AMBIENT_MULTIPLIER 1.0
#define BLOCK_AMBIENT_MULTIPLIER 1.0
#define EMISSIVE_MATERIAL_INTENSITY 1.0

#define DISTANT_FOG_INTENSITY 1.0
#define MORNING_FOG_INTENSITY 1.0
#define RAIN_FOG_INTENSITY 1.0

#define SUN_RADIANCE 1.0
#define MOON_RADIANCE 0.0015

#define DEFAULT_F0 vec3(0.04)
#define WATER_F0 vec3(0.02)
#define GLASS_F0 vec3(0.07)

#define WATER_EXTINCTION_COEFFICIENTS vec3(0.85, 0.28, 0.2)
#define WATER_SCATTERING_COEFFICIENTS vec3(0.000203, 0.060810, 0.135335)

float linearstep(float edge0, float edge1, float x) {
    return clamp((x - edge0) / (edge1 - edge0), 0.0, 1.0);
}

float luminance(vec3 color) {
    return dot(color, LUMA_REC709);
}

float colorAvg(vec3 color) {
    return (color.r + color.g + color.b) / 3.0;
}

vec3 saturation(vec3 color, float val) {
	float lum = luminance(color);
    return mix(vec3(lum), color, val);
}

vec3 fromLinear(vec3 color) {
    color = max(color, vec3(0.0));
    return mix(
        12.92 * color,
        pow(color, vec3(1.0 / 2.4)) * 1.055 - 0.055,
        step(0.0031308, color)
    );
}

vec3 toLinear(vec3 color) {
    color = max(color, vec3(0.0));
    return mix(
        color * 0.07739938080495356,
        pow((color + 0.055) * 0.9478672985781990521327, vec3(2.4)),
        step(0.040449936, color)
    );
}

// https://research.nvidia.com/labs/rtr/approximate-mie/assets/draine.hlsl
float phase(float u, float g, float a) {
    float x = 1.0 + g * g - 2.0 * g * u;
    return ((1.0 - g * g) * (1.0 + a * u * u))
        / (4.0 * (1.0 + (a * (1.0 + 2.0 * g * g)) / 3.0) * PI * (x * sqrt(x)));
}

vec3 preExposeLighting(vec3 color, float luminance) {
    return color * (MIDDLE_GRAY / (luminance + EPS_5));
}

vec3 unExposeLighting(vec3 color, float luminance) {
    return color / (MIDDLE_GRAY / (luminance + EPS_5));
}

float sampleDepth(sampler2D depthtex, vec2 uv) {
#if TRANSPILE_TARGET__GLSL
    return textureLod(depthtex, uv, 0.0).r * 2.0 - 1.0;
#else
    return textureLod(depthtex, uv, 0.0).r;
#endif
}

bool isOverworld(float val) { return val > 0.0 && val < 0.2; }
bool isNetherworld(float val) { return val > 0.1 && val < 0.3; }
bool isEndworld(float val) { return val > 0.2 && val < 0.4; }

#endif
