#ifndef ATMOSPHERE_INCLUDED
#define ATMOSPHERE_INCLUDED

#include "common.glsl"

#define PLANET_RADIUS 6371000.0
#define ATMOSPHERE_HEIGHT 100000.0
#define CAM_ALTITUDE 1.0
#define CAM_RADIUS (PLANET_RADIUS + CAM_ALTITUDE)
#define ATMOSPHERE_RADIUS (PLANET_RADIUS + ATMOSPHERE_HEIGHT)
#define PLANET_CENTER vec3(0.0, -PLANET_RADIUS, 0.0)
#define ATM_MAX_RAY_LEN 1e10
#define ATMOSPHERE_DENSITY 1.0
#define AERIAL_SCALE 1.0
#define MIE_ANISOTROPY 0.8

#define BETA_RAYLEIGH_CLEAR vec3(5.802e-6, 11.558e-6, 33.100e-6)
#define BETA_RAYLEIGH_RAIN vec3(13.558e-6)
#define BETA_MIE_CLEAR vec3(3.996e-6)
#define BETA_OZONE_CLEAR vec3(0.650e-6, 1.881e-6, 0.085e-6)
#define MIE_RAIN_MULT 10.0
#define MIE_EXT_RATIO 1.11
#define RAYLEIGH_SCALE_HEIGHT 8000.0
#define MIE_SCALE_HEIGHT 1200.0
#define OZONE_COLUMN_HEIGHT 15000.0
#define OZONE_LAYER_ALTITUDE 25000.0
#define CHAPMAN_MAX_EXP 6.0

#define NIGHT_TINT vec3(0.25)
#define AMBIENT_SUN_MIN_Y 0.25
#define AMBIENT_MOON_Y 0.5

struct AtmosphereParams {
    vec3 cRayleigh;
    vec3 cMie;
    vec3 cOzone;
    vec3 rayDir;
    vec3 lightDir;
    float rayLength;
    float aerial;
    float occlusion;
    float norain;
};

struct AtmView {
    vec3 scatterR;
    vec3 scatterM;
    vec3 tau;
    float reach;
};

vec2 camSphereIntersect(float rdY, float radius) {
    float b = CAM_RADIUS * rdY;
    float c = (CAM_RADIUS - radius) * (CAM_RADIUS + radius);
    float h = b * b - c;
    if (h < 0.0) return vec2(-1.0);
    h = sqrt(h);
    return vec2(-b - h, -b + h);
}

bool hitsPlanet(float rdY) {
    if (rdY >= 0.0) return false;
    float b = CAM_RADIUS * rdY;
    float c = (CAM_RADIUS - PLANET_RADIUS) * (CAM_RADIUS + PLANET_RADIUS);
    return (c > 0.0) && (b * b >= c);
}

float chapmanAirmass(float x, float cosChi) {
    float sin2 = max(0.0, 1.0 - cosChi * cosChi);
    float absY = abs(cosChi);
    float invScale = 2.0 / (PI * x);
    float chAbs = 1.0 / (0.5 * absY + sqrt(0.25 * absY * absY + invScale * sin2));
    if (cosChi >= 0.0) return chAbs;
    float sinChi = sqrt(sin2);
    float tangentLift = x * (1.0 - sinChi);
    float chHorizonMax = sqrt(0.5 * PI * x);
    if (tangentLift > CHAPMAN_MAX_EXP)
        return 2.0 * exp(CHAPMAN_MAX_EXP) * chHorizonMax;
    float chHorizon = chHorizonMax * sqrt(sinChi);
    return max(chAbs, 2.0 * exp(tangentLift) * chHorizon - chAbs);
}

float ozoneAirmass(float cosChi) {
    float k = CAM_RADIUS / (PLANET_RADIUS + OZONE_LAYER_ALTITUDE);
    return 1.0 / sqrt(1.0 - k * k * (1.0 - cosChi * cosChi));
}

float columnLength(float cosChi, float scaleHeight) {
    return scaleHeight * exp(-CAM_ALTITUDE / scaleHeight)
        * chapmanAirmass(CAM_RADIUS / scaleHeight, cosChi);
}

vec3 calcLightOpticalDepth(float lightY, vec3 cRayleigh, vec3 cMie, vec3 cOzone) {
    return (cRayleigh * columnLength(lightY, RAYLEIGH_SCALE_HEIGHT)
        + cMie * (MIE_EXT_RATIO * columnLength(lightY, MIE_SCALE_HEIGHT))
        + cOzone * (OZONE_COLUMN_HEIGHT * ozoneAirmass(max(lightY, 0.0))))
        * ATMOSPHERE_DENSITY;
}

vec3 calcLightTransmittance(
    vec3 lightDir,
    vec3 cRayleigh,
    vec3 cMie,
    vec3 cOzone,
    float multiplier
) {
    return exp(-calcLightOpticalDepth(lightDir.y, cRayleigh, cMie, cOzone) * multiplier);
}

AtmView calcAtmView(AtmosphereParams params) {
    float dist = params.rayLength * params.aerial * AERIAL_SCALE;
    float mu = max(params.rayDir.y, 0.0);
    float lenR = columnLength(mu, RAYLEIGH_SCALE_HEIGHT);
    float lenM = columnLength(mu, MIE_SCALE_HEIGHT);

    float densR = exp(-CAM_ALTITUDE / RAYLEIGH_SCALE_HEIGHT);
    float densM = exp(-CAM_ALTITUDE / MIE_SCALE_HEIGHT);
    float reachR = 1.0 - exp(-dist * densR / lenR);
    float reachM = 1.0 - exp(-dist * densM / lenM);

    float odR = lenR * reachR * ATMOSPHERE_DENSITY;
    float odM = lenM * reachM * ATMOSPHERE_DENSITY;
    float reach2 = reachR * reachR;
    float odO = OZONE_COLUMN_HEIGHT * ozoneAirmass(mu) * reach2 * reach2 * ATMOSPHERE_DENSITY;

    AtmView v;
    v.scatterR = params.cRayleigh * odR;
    v.scatterM = params.cMie * odM;
    v.tau = v.scatterR + v.scatterM * MIE_EXT_RATIO + params.cOzone * odO;
    v.reach = reachR;
    return v;
}

vec3 calcAtmLight(AtmosphereParams params, AtmView v) {
    float cosTheta = dot(params.rayDir, params.lightDir);
    float phaseR = phase(cosTheta, 0.0, 1.0);
    float phaseM = phase(cosTheta, MIE_ANISOTROPY, 1.0);

    vec3 tauLight = calcLightOpticalDepth(params.lightDir.y,
        params.cRayleigh, params.cMie, params.cOzone);
    vec3 d = v.tau - tauLight * v.reach;
    d += step(abs(d), vec3(1e-3)) * 2e-3;
    vec3 integral = (exp(-tauLight) - exp(-tauLight - d)) / d;
    vec3 single = integral * (v.scatterR * phaseR * params.occlusion
        + v.scatterM * phaseM * params.occlusion);
    vec3 multi = luminance(integral) * (v.scatterR + v.scatterM) * INV_PI * 0.075;
    return single + multi;
}

vec3 calcAtmosphere(AtmosphereParams params, out vec4 transmittance) {
    AtmView v = calcAtmView(params);
    transmittance.rgb = exp(-v.tau);
    transmittance.a = float(!hitsPlanet(params.rayDir.y));
    return calcAtmLight(params, v);
}

vec3 calcAtmosphere(AtmosphereParams params) {
    AtmView v = calcAtmView(params);
    return calcAtmLight(params, v);
}

vec3 calcAtmosphereEnd(AtmosphereParams params, out vec4 transmittance) {
    params.lightDir.y = abs(params.lightDir.y);
    return calcAtmosphere(params, transmittance);
}

vec3 calcAtmosphereEnd(AtmosphereParams params) {
    params.lightDir.y = abs(params.lightDir.y);
    return calcAtmosphere(params);
}

void atmConstant(float norain, out vec3 cRayleigh, out vec3 cMie, out vec3 cOzone) {
    cRayleigh = mix(BETA_RAYLEIGH_RAIN, BETA_RAYLEIGH_CLEAR, norain);
    cMie = mix(BETA_MIE_CLEAR * MIE_RAIN_MULT, BETA_MIE_CLEAR, norain);
    cOzone = BETA_OZONE_CLEAR * norain;
}

vec3 calcAtmSky(vec3 worldDir, vec3 sunDir, vec3 moonDir, float norain) {
    vec3 cRayleigh, cMie, cOzone;
    atmConstant(norain, cRayleigh, cMie, cOzone);

    AtmosphereParams sunParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        worldDir,
        sunDir,
        ATM_MAX_RAY_LEN,
        1.0,
        1.0,
        norain
    );

    AtmosphereParams moonParams = sunParams;
    moonParams.lightDir = moonDir;

    vec3 scattering = calcAtmosphere(sunParams) * SUN_RADIANCE;
    scattering += calcAtmosphere(moonParams) * NIGHT_TINT * MOON_RADIANCE;

    return scattering;
}

void calcAtmLighting(
    vec3 sunDir,
    vec3 moonDir,
    float norain,
    out vec3 absorbColor,
    out vec3 scatterColor
) {
    vec3 cRayleigh, cMie, cOzone;
    atmConstant(norain, cRayleigh, cMie, cOzone);

    absorbColor = calcLightTransmittance(sunDir, cRayleigh, cMie, cOzone, 1.0)
        * smoothstep(0.0, 0.1, sunDir.y) * SUN_RADIANCE;
    absorbColor += smoothstep(0.0, 0.1, moonDir.y) * NIGHT_TINT * MOON_RADIANCE;

    AtmosphereParams sunParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        vec3(0.0, max(sunDir.y, AMBIENT_SUN_MIN_Y), 0.0),
        sunDir,
        ATM_MAX_RAY_LEN,
        1.0,
        1.0,
        norain
    );

    AtmosphereParams moonParams = sunParams;
    moonParams.rayDir = vec3(0.0, AMBIENT_MOON_Y, 0.0);
    moonParams.lightDir = moonDir;

    scatterColor = calcAtmosphere(sunParams) * SUN_RADIANCE;
    scatterColor += calcAtmosphere(moonParams) * NIGHT_TINT * MOON_RADIANCE;
}

#endif
