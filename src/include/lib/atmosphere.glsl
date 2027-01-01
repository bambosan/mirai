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

#define BETA_RAYLEIGH vec3(5.802e-6, 11.558e-6, 33.100e-6)
#define BETA_MIE vec3(5.996e-6)
#define BETA_OZONE vec3(0.650e-6, 1.881e-6, 0.0)
#define MIE_RAIN_MULT 2.0
#define MIE_EXT_RATIO 1.11
#define RAYLEIGH_SCALE_HEIGHT 8000.0
#define MIE_SCALE_HEIGHT 1200.0
#define RM_SCALE_HEIGHTS vec2(RAYLEIGH_SCALE_HEIGHT, MIE_SCALE_HEIGHT)
#define OZONE_COLUMN_HEIGHT 15000.0
#define OZONE_LAYER_ALTITUDE 25000.0
#define OZONE_HALF_WIDTH 10000.0
#define OZONE_INNER_RADIUS (PLANET_RADIUS + OZONE_LAYER_ALTITUDE - OZONE_HALF_WIDTH)
#define OZONE_OUTER_RADIUS (PLANET_RADIUS + OZONE_LAYER_ALTITUDE + OZONE_HALF_WIDTH)
#define OZONE_SHELL_DENSITY (OZONE_COLUMN_HEIGHT / (2.0 * OZONE_HALF_WIDTH))
#define CHAPMAN_MAX_EXP 6.0

#define TWILIGHT_END_SIN 0.35
#define TWILIGHT_SHADOW_BLEND 0.03
#define TWILIGHT_MS_STRENGTH 0.0006
#define TWILIGHT_MS_FALLOFF 0.024
#define HORIZON_SOFT_WIDTH 0.06
#define GROUND_DUSK_START 0.14
#define GROUND_DUSK_END -0.06
#define GROUND_NADIR_END 0.85
#define GROUND_DUSK_DIM_SUN 0.35
#define GROUND_DUSK_DIM_ANTI 0.72
#define NIGHT_TINT vec3(0.25)
#define AMBIENT_SUN_MIN_Y 0.25
#define AMBIENT_MOON_MIN_Y 0.5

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

float camSphereFarHit(float rdY, float radius) {
    float b = CAM_RADIUS * rdY;
    float c = (CAM_RADIUS - radius) * (CAM_RADIUS + radius);
    return -b + sqrt(b * b - c);
}

bool hitsPlanet(float rdY) {
    if (rdY >= 0.0) return false;
    float b = CAM_RADIUS * rdY;
    return b * b >= ((CAM_RADIUS - PLANET_RADIUS) * (CAM_RADIUS + PLANET_RADIUS));
}

float chapmanUp(float x, float absCos) {
    float sin2 = max(0.0, 1.0 - absCos * absCos);
    float k = 2.0 / PI;
    float km = 1.0 - k;
    return 1.0 / (k * absCos + sqrt(km * km * absCos * absCos + (k / x) * sin2));
}

float chapmanAirmass(float x, float cosChi) {
    float chAbs = chapmanUp(x, abs(cosChi));
    if (cosChi >= 0.0) return chAbs;
    float sin2 = max(0.0, 1.0 - cosChi * cosChi);
    float sinChi = sqrt(sin2);
    float tangentLift = x * (cosChi * cosChi) / (1.0 + sinChi);
    float clampedLift = min(tangentLift, CHAPMAN_MAX_EXP);
    float chHorizon = sqrt(0.5 * PI * x * max(sinChi, EPS_4));
    return max(chAbs, 2.0 * exp(clampedLift) * chHorizon - chAbs);
}

vec2 columnLengthsAt(float r, float h, float cosChi, vec2 scaleHeights) {
    vec2 x = r / scaleHeights;
    float absCos = abs(cosChi);
    float k = 2.0 / PI;
    float km = 1.0 - k;
    float sinAbs2 = max(0.0, 1.0 - absCos * absCos);
    vec2 chAbs = 1.0 / (k * absCos + sqrt(km * km * absCos * absCos + (k / x) * sinAbs2));
    vec2 expHere = exp(-h / scaleHeights);
    if (cosChi >= 0.0) return scaleHeights * expHere * chAbs;
    float sinChi = sqrt(sinAbs2);
    float rMin = r * sinChi;
    float hMin = h - r * (cosChi * cosChi) / (1.0 + sinChi);
    vec2 rMinSafe = max(vec2(rMin), PLANET_RADIUS - CHAPMAN_MAX_EXP * scaleHeights);
    vec2 chHorizon = sqrt(0.5 * PI * (rMinSafe / scaleHeights));
    vec2 expMin = exp(-max(vec2(hMin), -CHAPMAN_MAX_EXP * scaleHeights) / scaleHeights);
    return scaleHeights * max(expHere * chAbs, 2.0 * expMin * chHorizon - expHere * chAbs);
}

float columnLengthAt(float r, float h, float cosChi, float scaleHeight) {
    return columnLengthsAt(r, h, cosChi, vec2(scaleHeight)).x;
}

float columnLength(float cosChi, float scaleHeight) {
    return columnLengthAt(CAM_RADIUS, CAM_ALTITUDE, cosChi, scaleHeight);
}

float sphereChordLength(float r, float cosChi, float radius, float maxDist) {
    float b = r * cosChi;
    float c = (r - radius) * (r + radius);
    float disc = b * b - c;
    if (disc <= 0.0) return 0.0;
    float s = sqrt(disc);
    float t0, t1;
    if (c < 0.0) {
        t0 = 0.0;
        t1 = (b >= 0.0) ? (-c) / (b + s) : (-b + s);
    } else {
        if (b >= 0.0) return 0.0;
        t0 = c / (-b + s);
        t1 = -b + s;
    }
    t0 = max(0.0, t0);
    t1 = min(maxDist, t1);
    return max(0.0, t1 - t0);
}

float ozonePathLength(float r, float cosChi, float maxDist) {
    float lenOuter = sphereChordLength(r, cosChi, OZONE_OUTER_RADIUS, maxDist);
    float lenInner = sphereChordLength(r, cosChi, OZONE_INNER_RADIUS, maxDist);
    return max(0.0, lenOuter - lenInner) * OZONE_SHELL_DENSITY;
}

float ozoneAirmass(float cosChi) {
    return ozonePathLength(CAM_RADIUS, max(cosChi, 0.0), ATM_MAX_RAY_LEN)
        / OZONE_COLUMN_HEIGHT;
}

float smoothHorizonY(float y) {
    float k = HORIZON_SOFT_WIDTH;
    float h = max(k - abs(y), 0.0) / k;
    return max(y, 0.0) + h * h * k * 0.25;
}

void calcLightOpticalDepthPartsAt(
    float r,
    float h,
    float lightY,
    vec3 cRayleigh,
    vec3 cMie,
    vec3 cOzone,
    out vec3 tauRM,
    out vec3 tauO
) {
    vec2 len = columnLengthsAt(r, h, lightY, RM_SCALE_HEIGHTS);
    tauRM = (cRayleigh * len.x + cMie * (MIE_EXT_RATIO * len.y)) * ATMOSPHERE_DENSITY;
    tauO = cOzone * (ozonePathLength(r, lightY, ATM_MAX_RAY_LEN) * ATMOSPHERE_DENSITY);
}

vec3 calcLightOpticalDepth(float lightY, vec3 cRayleigh, vec3 cMie, vec3 cOzone) {
    vec3 tauRM, tauO;
    calcLightOpticalDepthPartsAt(CAM_RADIUS, CAM_ALTITUDE, lightY, cRayleigh, cMie,
        cOzone, tauRM, tauO);
    return tauRM + tauO;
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
    float mu = smoothHorizonY(params.rayDir.y);
    vec2 len = columnLengthsAt(CAM_RADIUS, CAM_ALTITUDE, mu, RM_SCALE_HEIGHTS);
    float lenR = len.x;
    float lenM = len.y;

    float densR = exp(-CAM_ALTITUDE / RAYLEIGH_SCALE_HEIGHT);
    float densM = exp(-CAM_ALTITUDE / MIE_SCALE_HEIGHT);
    float reachR = 1.0 - exp(-dist * densR / lenR);
    float reachM = 1.0 - exp(-dist * densM / lenM);

    float odR = lenR * reachR * ATMOSPHERE_DENSITY;
    float odM = lenM * reachM * ATMOSPHERE_DENSITY;
    float odO = ozonePathLength(CAM_RADIUS, mu, dist) * ATMOSPHERE_DENSITY;

    AtmView v;
    v.scatterR = params.cRayleigh * odR;
    v.scatterM = params.cMie * odM;
    v.tau = v.scatterR + v.scatterM * MIE_EXT_RATIO + params.cOzone * odO;
    v.reach = reachR;
    return v;
}

vec3 calcSlabIntegral(vec3 tauA, vec3 tauB) {
    vec3 lo = min(tauA, tauB);
    vec3 u = abs(tauB - tauA);
    vec3 safeU = max(u, vec3(1e-3));
    vec3 exactRatio = (1.0 - exp(-safeU)) / safeU;
    vec3 taylorRatio = 1.0 - u * (0.5 - u * (1.0 / 6.0));
    return exp(-lo) * mix(exactRatio, taylorRatio, step(u, vec3(1e-3)));
}

vec3 calcAtmLight(AtmosphereParams params, AtmView v) {
    float yS = smoothHorizonY(params.rayDir.y);
    float cosTheta = clamp(dot(vec3(params.rayDir.x, yS, params.rayDir.z), params.lightDir),
        -1.0, 1.0);
    float phaseR = phase(cosTheta, 0.0, 1.0);
    float phaseM = phase(cosTheta, MIE_ANISOTROPY, 1.0);

    vec3 tauLight = calcLightOpticalDepth(params.lightDir.y,
        params.cRayleigh, params.cMie, params.cOzone);
    vec3 integral = calcSlabIntegral(tauLight, v.tau + tauLight * (1.0 - v.reach));

    vec3 single = integral * (v.scatterR * phaseR * params.occlusion
        + v.scatterM * phaseM * params.occlusion);
    vec3 multi = luminance(integral) * (v.scatterR + v.scatterM) * INV_PI * 0.05;
    return single + multi;
}

void rayStepState(
    float r0, float h0, float rdY, float t,
    out float r1, out float h1, out float mu1
) {
    float d2 = t * (t + 2.0 * r0 * rdY);
    r1 = sqrt(max(0.0, r0 * r0 + d2));
    h1 = max(0.0, h0 + d2 / max(r1 + r0, 1.0));
    mu1 = clamp((r0 * rdY + t) / max(r1, 1.0), -1.0, 1.0);
}

float segmentColumn(
    float r0, float h0, float mu0,
    float r1, float h1, float mu1,
    float segLen, float scaleHeight
) {
    if (segLen <= 0.0) return 0.0;
    if (segLen < 5000.0 && abs(h1 - h0) < 200.0)
        return segLen * exp(-0.5 * (h0 + h1) / scaleHeight);
    return max(0.0, columnLengthAt(r0, h0, mu0, scaleHeight)
        - columnLengthAt(r1, h1, mu1, scaleHeight));
}

float rayShadowExit(vec3 rd, vec3 lightDir) {
    if (lightDir.y >= 0.0) return 0.0;
    float bL = CAM_RADIUS * lightDir.y;
    float negC = bL * bL - CAM_ALTITUDE * (CAM_RADIUS + PLANET_RADIUS);
    if (negC <= 0.0) return 0.0;
    float muL = dot(rd, lightDir);
    float a = max(0.0, 1.0 - muL * muL);
    float b = CAM_RADIUS * (rd.y - lightDir.y * muL);
    float disc = max(0.0, b * b + a * negC);
    if (b >= 0.0) return negC / max(b + sqrt(disc), EPS_5);
    if (a < EPS_6) return ATM_MAX_RAY_LEN;
    return (-b + sqrt(disc)) / a;
}

vec3 calcAtmTwilightRay(
    AtmosphereParams params,
    vec3 rdGeom,
    float dist,
    float cosTheta
) {
    float tTop = camSphereFarHit(rdGeom.y, ATMOSPHERE_RADIUS);
    float tMax = min(dist, tTop);
    if (tMax <= 0.0) return vec3(0.0);

    float tShadow = rayShadowExit(rdGeom, params.lightDir);
    float tPre = min(tShadow, tMax);

    float rS, hS, muS;
    rayStepState(CAM_RADIUS, CAM_ALTITUDE, rdGeom.y, tPre, rS, hS, muS);

    vec3 tauPre = vec3(0.0);
    vec2 colS = vec2(0.0);
    bool hasColS = false;
    if (tPre > 0.0) {
        vec2 odPre;
        if (tPre < 5000.0 && abs(hS - CAM_ALTITUDE) < 200.0) {
            odPre = tPre * exp(-0.5 * (CAM_ALTITUDE + hS) / RM_SCALE_HEIGHTS);
        } else {
            colS = columnLengthsAt(rS, hS, muS, RM_SCALE_HEIGHTS);
            hasColS = true;
            odPre = max(vec2(0.0), columnLengthsAt(
                CAM_RADIUS, CAM_ALTITUDE, rdGeom.y, RM_SCALE_HEIGHTS) - colS);
        }
        float odOPre = ozonePathLength(CAM_RADIUS, rdGeom.y, tPre);
        tauPre = (params.cRayleigh * odPre.x
            + params.cMie * (MIE_EXT_RATIO * odPre.y)
            + params.cOzone * odOPre) * ATMOSPHERE_DENSITY;
    }

    vec3 total = vec3(0.0);
    if (tShadow < tMax) {
        float span = tMax - tShadow;
        float rE, hE, muE;
        rayStepState(CAM_RADIUS, CAM_ALTITUDE, rdGeom.y, tMax, rE, hE, muE);

        vec2 od;
        if (span < 5000.0 && abs(hE - hS) < 200.0) {
            od = span * exp(-0.5 * (hS + hE) / RM_SCALE_HEIGHTS);
        } else {
            if (!hasColS) colS = columnLengthsAt(rS, hS, muS, RM_SCALE_HEIGHTS);
            od = max(vec2(0.0), colS - columnLengthsAt(rE, hE, muE, RM_SCALE_HEIGHTS));
        }
        od *= ATMOSPHERE_DENSITY;
        float odO = ozonePathLength(rS, muS, span) * ATMOSPHERE_DENSITY;

        vec3 scatterR = params.cRayleigh * od.x;
        vec3 scatterM = params.cMie * od.y;
        vec3 tauLit = scatterR + scatterM * MIE_EXT_RATIO + params.cOzone * odO;

        float muLGeom = dot(rdGeom, params.lightDir);
        float muLs = clamp(
            (CAM_RADIUS * params.lightDir.y + tShadow * muLGeom) / max(rS, 1.0),
            -1.0, 1.0);
        vec3 tauSunRM, tauSunO;
        calcLightOpticalDepthPartsAt(
            rS, hS, muLs, params.cRayleigh, params.cMie, params.cOzone, tauSunRM, tauSunO);

        float ozConstW = smoothstep(0.0, 0.04, -params.lightDir.y);
        vec3 tauSunIn = tauSunRM + tauSunO * (1.0 - ozConstW);
        vec3 ozFilter = exp(-tauSunO * ozConstW);

        vec3 integral = exp(-tauPre) * ozFilter * calcSlabIntegral(tauSunIn, tauLit);

        float phaseR = phase(cosTheta, 0.0, 1.0);
        float phaseM = phase(cosTheta, MIE_ANISOTROPY, 1.0);

        vec3 single = integral * (scatterR * phaseR + scatterM * phaseM) * params.occlusion;
        vec3 multi = luminance(integral) * (scatterR + scatterM) * (INV_PI * 0.05);
        total += single + multi;
    }

    if (tPre > 0.0) {
        vec3 ext0 = max(params.cRayleigh + params.cMie * MIE_EXT_RATIO + params.cOzone,
            vec3(EPS_6));
        vec3 albedoR = params.cRayleigh / ext0;
        float twFade = exp(params.lightDir.y / TWILIGHT_MS_FALLOFF)
            * smoothstep(-TWILIGHT_END_SIN, -0.18, params.lightDir.y);
        total += (1.0 - exp(-tauPre)) * albedoR
            * (TWILIGHT_MS_STRENGTH * twFade * params.occlusion * ATMOSPHERE_DENSITY);
    }

    return total;
}

vec3 calcAtmTwilight(AtmosphereParams params) {
    float dist = params.rayLength * params.aerial * AERIAL_SCALE;
    if (dist <= 0.0) return vec3(0.0);

    float yS = smoothHorizonY(params.rayDir.y);
    float cosTheta = clamp(dot(vec3(params.rayDir.x, yS, params.rayDir.z), params.lightDir),
        -1.0, 1.0);

    if (params.rayDir.y >= HORIZON_SOFT_WIDTH)
        return calcAtmTwilightRay(params, params.rayDir, dist, cosTheta);

    float hLen = length(params.rayDir.xz);
    float hLenL = length(params.lightDir.xz);
    vec3 rdAnti = hLenL > EPS_5
        ? vec3(-params.lightDir.x / hLenL, 0.0, -params.lightDir.z / hLenL)
        : vec3(1.0, 0.0, 0.0);

    vec3 rdSoft;
    if (hLen > EPS_5) {
        float xzScale = sqrt(max(0.0, 1.0 - yS * yS));
        rdSoft = vec3((params.rayDir.x / hLen) * xzScale, yS, (params.rayDir.z / hLen) * xzScale);
    } else {
        rdSoft = rdAnti;
    }

    if (params.rayDir.y >= 0.0) return calcAtmTwilightRay(params, rdSoft, dist, cosTheta);

    float nadirW = smoothstep(0.0, GROUND_NADIR_END, -params.rayDir.y);
    vec3 horizCol = vec3(0.0);
    if (nadirW < 1.0) horizCol = calcAtmTwilightRay(params, rdSoft, dist, cosTheta);
    vec3 nadirCol = calcAtmTwilightRay(params, rdAnti, dist, cosTheta);
    return mix(horizCol, nadirCol, nadirW);
}

float groundShadowFactor(vec3 rayDir, vec3 lightDir) {
    float belowW = smoothstep(0.0, GROUND_NADIR_END, -rayDir.y);
    if (belowW <= 0.0) return 1.0;
    float hLenL = length(lightDir.xz);
    float horizDot = (hLenL > EPS_5)
        ? clamp(dot(rayDir.xz, lightDir.xz / hLenL), -1.0, 1.0)
        : 0.0;
    float antiSolar = 0.5 - 0.5 * horizDot;
    float duskW = smoothstep(-GROUND_DUSK_START, -GROUND_DUSK_END, -lightDir.y);
    float dimAmount = duskW * mix(GROUND_DUSK_DIM_SUN, GROUND_DUSK_DIM_ANTI, antiSolar);
    return 1.0 - dimAmount * belowW;
}

vec3 calcAtmosphereCore(AtmosphereParams params, AtmView v) {
    if (params.lightDir.y <= -TWILIGHT_END_SIN) return vec3(0.0);

    vec3 sky;
    if (params.lightDir.y >= 0.0) {
        sky = calcAtmLight(params, v);
    } else {
        float shadowW = smoothstep(0.0, TWILIGHT_SHADOW_BLEND, -params.lightDir.y);
        sky = calcAtmTwilight(params);
        if (shadowW < 1.0) {
            AtmosphereParams lightParams = params;
            float hLenL = length(params.lightDir.xz);
            lightParams.lightDir = hLenL > EPS_5
                ? vec3(params.lightDir.x / hLenL, 0.0, params.lightDir.z / hLenL)
                : vec3(1.0, 0.0, 0.0);
            sky = mix(calcAtmLight(lightParams, v), sky, shadowW);
        }
    }
    return sky * groundShadowFactor(params.rayDir, params.lightDir);
}

vec3 calcAtmosphere(AtmosphereParams params, out vec4 transmittance) {
    AtmView v = calcAtmView(params);
    transmittance.rgb = exp(-v.tau);
    transmittance.a = float(!hitsPlanet(params.rayDir.y));
    return calcAtmosphereCore(params, v);
}

vec3 calcAtmosphere(AtmosphereParams params) {
    AtmView v = calcAtmView(params);
    return calcAtmosphereCore(params, v);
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
    cRayleigh = BETA_RAYLEIGH;
    cOzone = BETA_OZONE;
    cMie = mix(BETA_MIE * MIE_RAIN_MULT, BETA_MIE, norain);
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

    AtmView v = calcAtmView(sunParams);
    vec3 scattering = calcAtmosphereCore(sunParams, v) * SUN_RADIANCE;
    scattering += calcAtmosphereCore(moonParams, v) * NIGHT_TINT * MOON_RADIANCE;

    return scattering;
}

vec3 ambientViewDir(vec3 lightDir, float minY) {
    float y = max(lightDir.y, minY);
    float xz = sqrt(max(0.0, 1.0 - y * y));
    float hLen = length(lightDir.xz);
    vec2 perp = (hLen > EPS_5) ? vec2(-lightDir.z, lightDir.x) / hLen : vec2(1.0, 0.0);
    return vec3(perp.x * xz, y, perp.y * xz);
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
    absorbColor += smoothstep(0.0, 0.1, moonDir.y) * MOON_RADIANCE;

    AtmosphereParams sunParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        ambientViewDir(sunDir, AMBIENT_SUN_MIN_Y),
        sunDir,
        ATM_MAX_RAY_LEN,
        1.0,
        1.0,
        norain
    );

    AtmosphereParams moonParams = sunParams;
    moonParams.rayDir = ambientViewDir(moonDir, AMBIENT_MOON_MIN_Y);
    moonParams.lightDir = moonDir;

    scatterColor = calcAtmosphere(sunParams) * SUN_RADIANCE;
    scatterColor += calcAtmosphere(moonParams) * NIGHT_TINT * MOON_RADIANCE;
}

#endif
