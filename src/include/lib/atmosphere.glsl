#ifndef ATMOSPHERE_INCLUDED
#define ATMOSPHERE_INCLUDED

#include "common.glsl"

// Fast atmosphere
// https://www.shadertoy.com/view/4XffzH

#define AERIAL_SCALE 1.0
#define ATMOSPHERE_HEIGHT 100000.0
#define ATMOSPHERE_DENSITY 1.0
#define PLANET_RADIUS 6371000.0
#define PLANET_CENTER vec3(0.0, -PLANET_RADIUS, 0.0)
#define RAYLEIGH_MAX_LUM 1.0
#define MIE_MAX_LUM 0.5
#define M_FAKE_MS 0.3
#define M_AERIAL 2.5
#define M_LIGHT_TRANSMITTANCE 1e6
#define M_DENSITY_HEIGHT_MOD 1e-12
#define M_MIE 2.0
#define M_OZONE 4.0
#define CAM_ALTITUDE 100.0

#define CAM_RADIUS (PLANET_RADIUS + CAM_ALTITUDE)
#define ATMOSPHERE_RADIUS (PLANET_RADIUS + ATMOSPHERE_HEIGHT)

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
    float opticalDepth;
    float hbias;
    float densityR;
    float densityM;
    vec3 R;
    vec3 M;
};

vec2 camSphereIntersect(float rdY, float radius) {
    float b = CAM_RADIUS * rdY;
    float c = (CAM_RADIUS - radius) * (CAM_RADIUS + radius);
    float h = b * b - c;
    if (h < 0.0) return vec2(-1.0);
    h = sqrt(h);
    return vec2(-b - h, -b + h);
}

float calcMly(float y) {
    return clamp(y + clamp(-y + 0.02, 0.0, 1.0) * clamp(y + 0.7, 0.0, 1.0), -1.0, 1.0);
}

vec3 calcLightTransmittanceExt(float lightY, vec3 cExt, float multiplier) {
    float t = clamp(1.0 - lightY, 0.0, 1.0);
    float lightExtinctionAmount = exp(-(clamp(lightY + 0.05, 0.0, 1.0) * 40.0))
        + exp(-(clamp(lightY + 0.35, 0.0, 1.0) * 5.0)) * 0.4
        + t * t * 0.02;
    return exp(-cExt * (lightExtinctionAmount * multiplier
        * (ATMOSPHERE_DENSITY * M_LIGHT_TRANSMITTANCE)));
}

vec3 calcLightTransmittance(
    vec3 lightDir,
    vec3 cRayleigh,
    vec3 cMie,
    vec3 cOzone,
    float multiplier
) {
    return calcLightTransmittanceExt(lightDir.y, cRayleigh + cMie + cOzone, multiplier);
}

AtmView calcAtmView(AtmosphereParams params, float opticalDepth, float t2y) {
    AtmView v;
    v.opticalDepth = opticalDepth;

    v.hbias = 1.0 - 1.0 / (2.0 + t2y * t2y * M_DENSITY_HEIGHT_MOD);
    float h2 = v.hbias * v.hbias;
    float h4 = h2 * h2;
    v.densityR = h4 * ATMOSPHERE_DENSITY;
    v.densityM = h4 * v.hbias * ATMOSPHERE_DENSITY;

    v.R = (1.0 - exp(-(opticalDepth * v.densityR / RAYLEIGH_MAX_LUM) * params.cRayleigh))
        * RAYLEIGH_MAX_LUM;
    v.M = (1.0 - exp(-(opticalDepth * v.densityM / MIE_MAX_LUM) * params.cMie))
        * MIE_MAX_LUM;
    return v;
}

AtmView calcAtmViewGeneric(AtmosphereParams params, vec2 t2) {
    t2.y -= max(0.0, t2.x);
    float od = min(params.rayLength, t2.y);
    od = min(od * params.aerial * M_AERIAL * AERIAL_SCALE, t2.y);
    return calcAtmView(params, od, t2.y);
}

vec3 calcAtmLight(AtmosphereParams params, AtmView v, vec3 lightDir, float mly) {
    vec3 cExt = params.cRayleigh + params.cMie + params.cOzone;
    vec3 lightColor = calcLightTransmittanceExt(mly, cExt, v.hbias);

    float costh = dot(params.rayDir, lightDir);
    float phaseR = phase(costh, 0.0, 1.0);
    float phaseM = phase(costh, 0.8, 0.0);

    float desaturate = smoothstep(0.0, 0.1, lightDir.y) * 0.7 + 0.3;

    vec3 rayleigh = (phaseR * (params.occlusion + M_FAKE_MS))
        * saturation(lightColor, desaturate);
    vec3 mie = (phaseM * params.occlusion * M_MIE + phaseR * M_FAKE_MS) * lightColor;
    return mie * v.M + rayleigh * v.R;
}

vec3 calcAtmTransmittance(AtmosphereParams params, AtmView v) {
    float dR = v.densityR * v.densityR;
    return exp(-v.opticalDepth * ((params.cRayleigh + params.cOzone) * dR
        + params.cMie * v.densityM));
}

vec3 calcAtmosphereImpl(AtmosphereParams params, float mly, out vec4 transmittance) {
    vec2 t1 = camSphereIntersect(params.rayDir.y, PLANET_RADIUS);
    vec2 t2 = camSphereIntersect(params.rayDir.y, ATMOSPHERE_RADIUS);
    AtmView v = calcAtmViewGeneric(params, t2);
    transmittance.rgb = calcAtmTransmittance(params, v);
    transmittance.a = step(t1.x, 0.0);
    return calcAtmLight(params, v, params.lightDir, mly);
}

vec3 calcAtmosphereImpl(AtmosphereParams params, float mly) {
    vec2 t2 = camSphereIntersect(params.rayDir.y, ATMOSPHERE_RADIUS);
    AtmView v = calcAtmViewGeneric(params, t2);
    return calcAtmLight(params, v, params.lightDir, mly);
}

vec3 calcAtmosphere(AtmosphereParams params, out vec4 transmittance) {
    return calcAtmosphereImpl(params, calcMly(params.lightDir.y), transmittance);
}

vec3 calcAtmosphere(AtmosphereParams params) {
    return calcAtmosphereImpl(params, calcMly(params.lightDir.y));
}

vec3 calcAtmosphereEnd(AtmosphereParams params, out vec4 transmittance) {
    return calcAtmosphereImpl(params, calcMly(abs(params.lightDir.y)), transmittance);
}

vec3 calcAtmosphereEnd(AtmosphereParams params) {
    return calcAtmosphereImpl(params, calcMly(abs(params.lightDir.y)));
}

void atmConstant(float norain, out vec3 cRayleigh, out vec3 cMie, out vec3 cOzone) {
    cRayleigh = mix(vec3(13.558e-6), vec3(5.802e-6, 11.558e-6, 33.100e-6), norain);
    cMie = mix(vec3(3.996e-6) * 10.0, vec3(3.996e-6), norain);
    cOzone = vec3(0.650e-6, 1.881e-6, 0.085e-6) * M_OZONE * norain;
}

vec3 calcAtmSky(vec3 worldDir, vec3 sunDir, vec3 moonDir, float norain) {
    vec3 cRayleigh, cMie, cOzone;
    atmConstant(norain, cRayleigh, cMie, cOzone);

    AtmosphereParams params = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        worldDir,
        sunDir,
        1e10,
        1.0,
        1.0,
        norain
    );

    vec2 t1 = camSphereIntersect(worldDir.y, PLANET_RADIUS);
    vec2 t2 = camSphereIntersect(worldDir.y, ATMOSPHERE_RADIUS);

    AtmView v = calcAtmView(params, t2.y, t2.y);

    vec3 scattering = calcAtmLight(params, v, sunDir, calcMly(sunDir.y)) * SUN_RADIANCE;
    scattering += calcAtmLight(params, v, moonDir, calcMly(moonDir.y)) * MOON_RADIANCE * 0.25;

    if (t1.y > 0.0) {
        float morning = smoothstep(0.75, 0.0, sunDir.y) * smoothstep(0.0, 1.0, sunDir.x);
        vec3 groundTint = mix(vec3(0.5), vec3(1.0), max(1.0 - norain, morning));
        float planetOd = exp(-(t1.y - t1.x) * 1e-6);
        scattering = mix(saturation(scattering, 0.25) * groundTint, scattering * vec3(1.0), planetOd);
    }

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
    vec3 cExt = cRayleigh + cMie + cOzone;

    absorbColor = calcLightTransmittanceExt(sunDir.y, cExt, 1.0)
        * smoothstep(0.0, 0.1, sunDir.y) * SUN_RADIANCE;
    absorbColor += calcLightTransmittanceExt(moonDir.y, cExt, 0.0)
        * smoothstep(0.0, 0.1, moonDir.y) * MOON_RADIANCE;

    AtmosphereParams sunAtmParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        vec3(0.0, max(sunDir.y, 0.5), 0.0),
        sunDir,
        1e10,
        1.0,
        1.0,
        norain
    );

    scatterColor = calcAtmosphere(sunAtmParams) * SUN_RADIANCE;
}

#endif
