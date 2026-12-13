#ifndef CLOUDS_INCLUDED
#define CLOUDS_INCLUDED

#define CUMULUS_HEIGHT 180.0
#define CUMULUS_THICKNESS 200.0
#define CUMULUS_VOLUME_MAX_STEP_COUNTS 200
#define CUMULUS_VOLUME_STEP_SPACE 20.0
#define CUMULUS_VOLUME_STEP_SPACE_MIN 10.0

#define CIRRUS_HEIGHT (CUMULUS_HEIGHT + CUMULUS_THICKNESS + 200.0)

//terrain
#define CUMULUS_SHADOW_CONTRIBUTION 0.8

#define CUMULUS_SHADOW_MAX_STEPS 20
#define CUMULUS_SHADOW_MIN_STEPS 5
#define CUMULUS_SHADOW_STEP_SPACE 20.0
#define CUMULUS_SHADOW_MAX_PATH 500.0

#define CLOUDS_END_HEIGHT -20.0
#define CLOUDS_END_THICKNESS 200.0
#define CLOUDS_END_VOLUME_MAX_STEP_COUNTS 200
#define CLOUDS_END_VOLUME_STEP_SPACE 20.0

#include "common.glsl"
#include "noises.glsl"
#include "atmosphere.glsl"

struct CloudSetup {
    float tMin;
    float tMax;
    float stepSpace;
    int stepCounts;
    bool isValidCloud;
};

CloudSetup calcCloudSetup(
    float direction,
    float camAltitude,
    int stepConts,
    float height,
    float thickness,
    float stepSpaceMin,
    float stepSpaceMax
) {
    CloudSetup setup;
    setup.tMin = 0.0;
    setup.tMax = 1e6;
    setup.stepCounts = stepConts;
    setup.stepSpace = stepSpaceMax;
    setup.isValidCloud = true;

    float cloudMaxY = height + thickness;
    float tBottomPlane = (height - camAltitude) / direction;
    float tTopPlane = (cloudMaxY - camAltitude) / direction;

    if (camAltitude > cloudMaxY) {
        //camera is above the clouds
        if (direction > 0.0) {
            setup.isValidCloud = false;
            return setup;
        }
        setup.tMin = tTopPlane;
        setup.tMax = tBottomPlane;
    } else if (camAltitude < height) {
        //camera is below the clouds
        if (direction < 0.0) {
            setup.isValidCloud = false;
            return setup;
        }
        setup.tMin = tBottomPlane;
        setup.tMax = tTopPlane;
    } else {
        //camera inside cloud layer
        setup.tMin = 0.0;
        setup.tMax = direction > 0.0 ? tTopPlane : tBottomPlane;
    }

    float span = setup.tMax - setup.tMin;

    float spanBlend = smoothstep(thickness, thickness * 8.0, span);
    setup.stepSpace = mix(stepSpaceMin, stepSpaceMax, spanBlend);
    setup.stepCounts = int(min(ceil(span / setup.stepSpace), float(setup.stepCounts)));

    return setup;
}

float calcCumulusModel(vec3 pos, float time, float norain) {
    float hFraction = (pos.y - CUMULUS_HEIGHT) / CUMULUS_THICKNESS;
    if (hFraction <= 0.0 || hFraction >= 1.0) return 0.0;

    vec2 windDir = vec2(0.0, time * 3.0);
    vec2 basePos = (pos.xz + windDir) * 0.05;

    //coverage with 2d value noise fbm
    float base = voronoi2d(basePos);
    base += voronoi2d(basePos * 2.0) * 0.5;
    base += voronoi2d(basePos * 4.0) * 0.25;
    base += voronoi2d(basePos * 8.0) * 0.125;
    base = linearstep(0.5 - norain * 0.28, 0.0, base * 0.533333) * 0.5;

    base *= smoothstep(1.0, 0.5, hFraction); //top sculpting
    base = linearstep(exp(-hFraction * 25.0), 1.0, base); //bottom sculpting
    if (base <= 0.0) return 0.0;

    //worley sculpting for billow shape
    float wsculpting = linearstep(0.0, 1.0 - norain * 0.3,
        worley3d(pos * 0.15 + windDir.xxy * 0.1));
    base = smoothstep(wsculpting * hFraction, 1.0, base);
    return base;
}

float calcDirectScattering(
    vec3 samplePos,
    vec3 lightDir,
    float extinction,
    float transmittance,
    float costh,
    float time,
    float norain
) {
    float shadow = 0.0;
    float stepSpace = CUMULUS_THICKNESS / max(lightDir.y, EPS_5) * 0.25;
    stepSpace = min(stepSpace, CUMULUS_THICKNESS);

    for (int i = 0; i < 4; i++) {
        samplePos += lightDir * stepSpace * 0.1;
        shadow += calcCumulusModel(samplePos, time, norain);
    }

    float lighting = 0.0;
    float modulator = max(lightDir.y, 0.0);
    float shadowM = modulator * 0.25 + 0.5;
    float g = 0.9; //anisotropy factor
    float b = 1.0 + modulator; //brightness
    float a = 1.0; //shadow

    for (int j = 0; j < 4; j++) {
        float dphase = phase(costh, g, 1.0);
        lighting += b * dphase * exp(-shadow * stepSpace * a);
        a *= shadowM * 0.4;
        g *= 0.1;
        b *= 0.8;
    }

    float powder = 1.0 - exp(-extinction * 60.0);
    float powder2 = powder * powder;
    powder = max(powder + powder2 * powder2 * powder * (0.5 + modulator),
        1.0 - transmittance);
    lighting *= mix(powder, 1.0, costh * 0.5 + 0.5);

    return lighting;
}

vec4 calcCloud(
    vec3 worldDir,
    vec3 lightDir,
    float worldDist,
    float dither,
    float time,
    float norain,
    bool isTerrain,
    CloudSetup setup
) {
    if (!setup.isValidCloud) return vec4(0.0, 0.0, 0.0, 1.0);

    vec3 rayOrigin = -WorldOrigin.xyz;
    vec3 rayDir = worldDir;

    float costh = dot(worldDir, lightDir);

    vec2 lighting = vec2(0.0);
    float wdepth = 0.0;
    float tweight = 0.0;
    float transmittance = 1.0;

    if (isTerrain) {
        setup.tMax = min(setup.tMax, worldDist);
        if (setup.tMin > setup.tMax) return vec4(0.0, 0.0, 0.0, 1.0);
    }

    for (int i = 0; i < setup.stepCounts; i++) {
        vec3 samplePos = rayOrigin + rayDir
            * (setup.tMin + dither * setup.stepSpace);
        float extinction = calcCumulusModel(samplePos, time, norain);
        if (isTerrain) extinction *= smoothstep(0.0, 40.0, worldDist - setup.tMin);

        if (extinction > 0.0) {
            float dscattering = calcDirectScattering(
                samplePos,
                lightDir,
                extinction,
                transmittance,
                costh,
                time,
                norain
            );
            float iscattering = clamp((samplePos.y - CUMULUS_HEIGHT)
                / CUMULUS_THICKNESS, 0.0, 1.0);
            vec2 tscattering = vec2(dscattering, iscattering) * extinction;

            float stepTransmittance = exp(-extinction * setup.stepSpace);

            //https://www.shadertoy.com/view/XlBSRz
            vec2 scatterInt = (tscattering - tscattering * stepTransmittance)
                / max(extinction, EPS_5);

            lighting += transmittance * scatterInt;
            wdepth += transmittance * setup.tMin;
            tweight += transmittance;
            transmittance *= stepTransmittance;
        }

        if (transmittance < EPS_4) break;

        setup.tMin += setup.stepSpace;
        if (setup.tMin > setup.tMax) break;
    }

    wdepth /= max(tweight, EPS_5);
    return vec4(lighting, wdepth, transmittance);
}

void applyCumulusClouds(
    inout vec3 outColor,
    vec3 absorbColor,
    vec3 scatterColor,
    vec3 worldDir,
    vec3 lightDir,
    vec3 sunDir,
    vec3 moonDir,
    float norain,
    float worldDist,
    float dither,
    float time,
    bool isTerrain
) {
    CloudSetup cloudSetup = calcCloudSetup(
        worldDir.y,
        -WorldOrigin.y,
        CUMULUS_VOLUME_MAX_STEP_COUNTS,
        CUMULUS_HEIGHT,
        CUMULUS_THICKNESS,
        CUMULUS_VOLUME_STEP_SPACE_MIN,
        CUMULUS_VOLUME_STEP_SPACE
    );

    vec4 clouds = calcCloud(
        worldDir,
        lightDir,
        worldDist,
        dither,
        time,
        norain,
        isTerrain,
        cloudSetup
    );

    if (clouds.a >= 1.0) return;

    vec3 cRayleigh, cMie, cOzone;
    atmConstant(norain, cRayleigh, cMie, cOzone);

    float aerialIntensity = smoothstep(CUMULUS_HEIGHT + CUMULUS_THICKNESS,
        CUMULUS_HEIGHT, -WorldOrigin.y) * 50.0 + 10.0;
    AtmosphereParams atmParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        worldDir,
        sunDir,
        clouds.b,
        aerialIntensity,
        1.0,
        norain
    );

    vec2 t1 = camSphereIntersect(worldDir.y, PLANET_RADIUS);
    vec2 t2 = camSphereIntersect(worldDir.y, ATMOSPHERE_RADIUS);

    AtmView atmView = calcAtmViewGeneric(atmParams, t2);
    vec3 atmScattering = calcAtmLight(atmParams, atmView, sunDir, calcMly(sunDir.y))
        * SUN_RADIANCE;
    atmScattering += calcAtmLight(atmParams, atmView, moonDir, calcMly(moonDir.y))
        * 0.25 * MOON_RADIANCE;
    vec3 atmTransmittance = calcAtmTransmittance(atmParams, atmView);

    if (t1.y > 0.0) {
        float morning = smoothstep(0.75, 0.0, sunDir.y) * smoothstep(0.0, 1.0, sunDir.x);
        vec3 groundTint = mix(vec3(0.3, 0.4, 0.5), vec3(1.0), max(1.0 - norain, morning));
        float planetOd = exp(-(t1.y - t1.x) * 1e-6);
        atmScattering *= mix(groundTint, vec3(1.0), planetOd);
    }

    clouds.rg *= mix(vec2(0.2, 0.0), vec2(1.0), smoothstep(0.0, 0.1, sunDir.y));

    vec3 cloudsColor = clouds.r * absorbColor * max(0.5, norain)
        + clouds.g * scatterColor * 2.0;
    cloudsColor *= atmTransmittance * luminance(atmTransmittance);
    cloudsColor += atmScattering * (1.0 - clouds.a);

    outColor = clouds.a * outColor + cloudsColor;
}

float calcCloudTransmittanceOnly(
    vec3 worldDir,
    float worldDist,
    float dither,
    float time,
    float norain,
    bool isTerrain,
    CloudSetup setup
) {
    if (!setup.isValidCloud) return 1.0;

    vec3 rayOrigin = -WorldOrigin.xyz;
    vec3 rayDir = worldDir;

    if (isTerrain) setup.tMax = min(setup.tMax, worldDist);

    float transmittance = 1.0;

    for (int i = 0; i < setup.stepCounts; i++) {
        vec3 samplePos = rayOrigin + rayDir * (setup.tMin + dither * setup.stepSpace);
        float extinction = calcCumulusModel(samplePos, time, norain);
        if (extinction > 0.0) transmittance *= exp(-extinction * setup.stepSpace);
        if (transmittance < EPS_4) break;

        setup.tMin += setup.stepSpace;
        if (setup.tMin > setup.tMax) break;
    }

    return transmittance;
}

float calcCloudShadow(vec3 position, vec3 lightDir, float time, float norain) {
    float cloudMaxY = CUMULUS_HEIGHT + CUMULUS_THICKNESS;
    if (lightDir.y <= 0.0 || position.y >= cloudMaxY) return 1.0;

    float tMin = max(CUMULUS_HEIGHT - position.y, 0.0) / lightDir.y;
    float tMax = min((cloudMaxY - position.y) / lightDir.y, tMin + CUMULUS_SHADOW_MAX_PATH);
    float pathLength = tMax - tMin;
    if (pathLength <= 0.0) return 1.0;

    float stepLen = pathLength / clamp(
        ceil(pathLength / CUMULUS_SHADOW_STEP_SPACE),
        float(CUMULUS_SHADOW_MIN_STEPS),
        float(CUMULUS_SHADOW_MAX_STEPS)
    );

    float transmittance = 1.0;

    for (int i = 0; i < CUMULUS_SHADOW_MAX_STEPS; i++) {
        vec3 samplePos = position + lightDir * tMin;
        float extinction = calcCumulusModel(samplePos, time, norain) * stepLen;
        if (extinction > 0.0) transmittance *= exp(-extinction);
        if (transmittance < EPS_4) break;

        tMin += stepLen;
        if (tMin > tMax) break;
    }

    return transmittance;
}

float calcCirrusModel(vec2 pos, float time) {
    float tdensity = 0.0;
    float amplitude = 1.0;
    const mat2 rot = mat2(0.8775825619, 0.4794255386, -0.4794255386, 0.8775825619);

    for (int i = 0; i < 4; i++) {
        pos = rot * pos;
        float dens = valueNoise(pos + vec2(0.0, time * 0.025)) * amplitude;
        tdensity += dens;
        pos *= 2.5;
        amplitude *= 0.5;
    }

    return smoothstep(0.2, 1.0, tdensity * 0.533333);
}

void applyCirrusClouds(
    inout vec3 outColor,
    vec3 worldDir,
    vec3 rayOrigin,
    vec3 sunDir,
    vec3 moonDir,
    vec3 absorbColor,
    vec3 scatterColor,
    float norain,
    float time
) {
    if (worldDir.y < 0.0 || rayOrigin.y > CIRRUS_HEIGHT) return;

    float tPlane = (CIRRUS_HEIGHT - rayOrigin.y) / worldDir.y;
    vec3 samplePos = rayOrigin + worldDir * tPlane;
    float distFade = smoothstep(0.0, 0.2, worldDir.y);
    float altFade = smoothstep(0.0, 180.0, CIRRUS_HEIGHT - rayOrigin.y);
    float extinction = calcCirrusModel(samplePos.xz * 0.002, time) * distFade * altFade;
    float transmittance = exp(-extinction);

    float sunCos = dot(worldDir, sunDir);
    float sunmod = smoothstep(0.0, 0.1, sunDir.y);
    float sphase = phase(sunCos, 0.1, 1.0);
    sphase += phase(sunCos, 0.85, 1.0) * 2.0;
    float mphase = phase(dot(worldDir, moonDir), 0.75, 0.0) * 0.1;

    vec3 scatterCol = absorbColor * (mphase + sphase * sunmod)
        + scatterColor * sunmod * 2.0;
    outColor = outColor * transmittance + scatterCol * norain * (1.0 - transmittance);
}

float calcEndCloudsModel(vec3 pos, float time) {
    float hFraction = (pos.y - CLOUDS_END_HEIGHT) / CLOUDS_END_THICKNESS;
    if (hFraction <= 0.0 || hFraction >= 1.0) return 0.0;

    vec2 windDir = vec2(0.0, time * 10.0);
    vec2 basePos = (pos.xz + windDir) * 0.0025;

    //base 2d value noise fbm
    float base = valueNoise(basePos);
    base += valueNoise(basePos * 2.0) * 0.5;
    base += valueNoise(basePos * 4.0) * 0.25;
    base += valueNoise(basePos * 8.0) * 0.125;
    base = clamp(base, 0.0, 1.0) * 0.5;

    base *= smoothstep(1.0, 0.5, hFraction);
    base = linearstep(exp(-hFraction * 20.0), 1.0, base); //bottom sculpting
    if (base <= 0.0) return 0.0;

    //worley sculpting for billow shape
    float wsculpting = worley3d(pos * 0.1 + windDir.xxy * 0.1);
    base = smoothstep(wsculpting * (hFraction * 0.7 + 0.3), 1.0, base);
    return base;
}

vec3 calcCloudEnd(
    vec3 worldDir,
    float worldDist,
    float dither,
    float time,
    bool isTerrain,
    CloudSetup setup
) {
    if (!setup.isValidCloud) return vec3(0.0, 0.0, 1.0);

    vec3 rayOrigin = -WorldOrigin.xyz;
    vec3 rayDir = worldDir;

    float lighting = 0.0;
    float wdepth = 0.0;
    float tweight = 0.0;
    float transmittance = 1.0;

    if (isTerrain) {
        setup.tMax = min(setup.tMax, worldDist);
        if (setup.tMin > setup.tMax) return vec3(0.0, 0.0, 1.0);
    }

    for (int i = 0; i < setup.stepCounts; i++) {
        vec3 samplePos = rayOrigin + rayDir * (setup.tMin + dither * setup.stepSpace);
        float extinction = calcEndCloudsModel(samplePos, time);
        if (isTerrain) extinction *= smoothstep(0.0, 50.0, worldDist - setup.tMin);

        if (extinction > 0.0) {
            float scattering = clamp((samplePos.y - CLOUDS_END_HEIGHT)
                / CLOUDS_END_THICKNESS, 0.0, 1.0) * extinction;
            float stepTransmittance = exp(-extinction * setup.stepSpace);

            //https://www.shadertoy.com/view/XlBSRz
            float scatterInt = (scattering - scattering * stepTransmittance)
                / max(extinction, EPS_5);

            lighting += transmittance * scatterInt;
            wdepth += transmittance * setup.tMin;
            tweight += transmittance;
            transmittance *= stepTransmittance;
        }

        if (transmittance < EPS_4) break;

        setup.tMin += CLOUDS_END_VOLUME_STEP_SPACE;
        if (setup.tMin > setup.tMax) break;
    }

    wdepth /= max(tweight, EPS_5);
    return vec3(lighting, wdepth, transmittance);
}

void applyEndClouds(
    inout vec3 outColor,
    vec3 scatterColor,
    vec3 worldDir,
    float worldDist,
    float dither,
    float time,
    bool isTerrain
) {
    CloudSetup cloudSetup = calcCloudSetup(
        worldDir.y,
        -WorldOrigin.y,
        CLOUDS_END_VOLUME_MAX_STEP_COUNTS,
        CLOUDS_END_HEIGHT,
        CLOUDS_END_THICKNESS,
        CLOUDS_END_VOLUME_STEP_SPACE,
        CLOUDS_END_VOLUME_STEP_SPACE
    );

    vec3 clouds = calcCloudEnd(
        worldDir,
        worldDist,
        dither,
        time,
        isTerrain,
        cloudSetup
    );

    if (clouds.b >= 1.0) return;

    vec3 cRayleigh, cMie, cOzone;
    atmConstant(0.0, cRayleigh, cMie, cOzone);

    AtmosphereParams endAtmParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        worldDir * vec3(1.0, -1.0, 1.0),
        vec3(0.0, -1.0, 0.0),
        clouds.g,
        10.0,
        1.0,
        0.0
    );

    vec4 transmittance;
    vec3 atmScattering = calcAtmosphereEnd(endAtmParams, transmittance);

    vec3 cloudsColor = (clouds.r * scatterColor * 0.05) * transmittance.rgb;
    cloudsColor += atmScattering * (1.0 - clouds.b);
    outColor = clouds.b * outColor + cloudsColor;
}

#endif
