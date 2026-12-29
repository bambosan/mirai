#ifndef FORWARD_SHADING_INCLUDED
#define FORWARD_SHADING_INCLUDED

SAMPLER2DARRAY(s_ScatteringBuffer);

#include "shadow.glsl"
#include "froxel_utils.glsl"
#include "brdf.glsl"
#include "ibl.glsl"
#include "clouds.glsl"
#include "fog.glsl"

vec3 calcAmbientLightOverworld(
    vec4 albedo,
    vec3 blockAmbient,
    vec3 scatterColor,
    vec3 absorbColor,
    vec2 lightmap
) {
    blockAmbient /= OVERWORLD_PRE_EXPOSURE_MUL;

    float skyOcclusion = lightmap.g * lightmap.g
        * (linearstep(0.9, 1.0, lightmap.g) * 0.5 + 0.5);
    vec3 skyAmbient = saturation(scatterColor, 0.5) * skyOcclusion
        * SKY_AMBIENT_MULTIPLIER;

    vec3 ambientLight = albedo.rgb * max(
        skyAmbient * albedo.a * albedo.a,
        vec3(AmbientLightParams.a * albedo.a * albedo.a / OVERWORLD_PRE_EXPOSURE_MUL));
    ambientLight += albedo.rgb * blockAmbient * albedo.a;

    return ambientLight * AMBIENT_LIGHT_MULTIPLIER;
}

vec3 calcAmbientLightNether(vec4 albedo, vec3 blockAmbient) {
    vec3 ambientLight = albedo.rgb * vec3(AmbientLightParams.a * albedo.a * albedo.a * 0.1);
    ambientLight += albedo.rgb * blockAmbient * albedo.a;

    return ambientLight * AMBIENT_LIGHT_MULTIPLIER;
}

vec3 calcAmbientLightEnd(vec4 albedo, vec3 blockAmbient) {
    albedo.rgb = saturation(albedo.rgb, 0.5);
    vec3 ambientLight = albedo.rgb * vec3(AmbientLightParams.a * albedo.a * albedo.a * 0.25);
    ambientLight += albedo.rgb * blockAmbient * albedo.a;

    return ambientLight * AMBIENT_LIGHT_MULTIPLIER;
}

vec3 calcDirectionalLight(
    vec4 mers,
    vec4 albedo,
    vec3 f0,
    vec3 worldPos,
    vec3 worldDir,
    vec3 normal,
    vec3 absorbColor,
    float skyLightmap
) {
    float shadowDistFade = linearstep(
        ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y,
        max(0.0, ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y
            - min(ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y * 0.1,
        8.0)),
        length(worldPos)
    );

    mers.a *= shadowDistFade;

    vec3 shadowMap = calcShadowMap(worldPos, normal).rgr;
    shadowMap = mix(min(vec3(linearstep(0.9, 1.0, skyLightmap)), shadowMap),
        shadowMap, shadowDistFade);

#if CUMULUS_ENABLED
    float cloudShadow = calcCloudShadow(
        worldPos - WorldOrigin.xyz,
        DirectionalLightSourceWorldSpaceDirection.xyz,
        Time.x,
        SunColor.r
    );
    shadowMap = min(shadowMap, vec2(
        cloudShadow * CUMULUS_SHADOW_CONTRIBUTION + (1.0 - CUMULUS_SHADOW_CONTRIBUTION),
        cloudShadow * cloudShadow).rrg);
#endif

    vec3 specular = calcSpecular(normal,
        DirectionalLightSourceWorldSpaceDirection.xyz, -worldDir, f0, mers.b);
    specular *= shadowMap.b
        * smoothstep(0.0, 0.2, DirectionalLightSourceWorldSpaceDirection.y);

    vec3 diffuse = mix(
        diffuseLambert(normal, DirectionalLightSourceWorldSpaceDirection.xyz),
        diffuseWrap(normal, DirectionalLightSourceWorldSpaceDirection.xyz, 0.5),
        mers.a
    ) * albedo.rgb;

    vec3 tDiffuse = diffuseWrap(-normal,
        DirectionalLightSourceWorldSpaceDirection.xyz, 0.5) * albedo.rgb * mers.a;
    tDiffuse += tDiffuse
        * phase(dot(DirectionalLightSourceWorldSpaceDirection.xyz, worldDir), 0.8, 0.0);

    diffuse = (diffuse * shadowMap.r + tDiffuse * shadowMap.g);

    return absorbColor * (diffuse + specular) * SunColor.r * DIRECT_LIGHT_MULTIPLIER;
}

vec3 applyForwardShading(
    vec4 mers,
    vec3 f0,
    vec4 albedo,
    vec3 worldPos,
    vec3 projPos,
    vec3 normal,
    vec3 lightColor,
    vec3 alwaysLit,
    vec3 scatterColor,
    vec3 absorbColor,
    vec2 lightmap,
    float dither
) {
    vec3 blightCol = swLightColor(lightColor, lightmap.r) / 6.0;
    float blightLum = luminance(blightCol);
    vec3 blockAmbient = (blightCol + blightCol * blightLum * blightLum * 100.0)
        * BLOCK_AMBIENT_MULTIPLIER;

    vec3 worldDir = normalize(worldPos);
    albedo.rgb *= (1.0 - mers.r);

    vec3 outColor = vec3(0.0);

    float worldDist = length(worldPos);

    if (isOverworld(FogSkyBlend.g)) {
        vec3 ambientLight = calcAmbientLightOverworld(
            albedo,
            blockAmbient,
            scatterColor,
            absorbColor,
            lightmap
        );

        vec3 direcLight = calcDirectionalLight(
            mers,
            albedo,
            f0,
            worldPos,
            worldDir,
            normal,
            absorbColor,
            lightmap.g
        );

        outColor = ambientLight + direcLight + alwaysLit * 2.0 / OVERWORLD_PRE_EXPOSURE_MUL;

        float occluder = linearstep(0.7, 1.0, lightmap.g);
        outColor += indirectSpecular(
            IBLParameters,
            vec4(0.0),
            f0,
            worldDir,
            normal,
            ConvolutionType.r,
            LastSpecularIBLIdx.r,
            mers.b,
            occluder
        );

        if (CausticsParameters.a > 0.0) {
            float wFogModulator = luminance(absorbColor) * CameraLightIntensity.y;
            outColor = outColor * exp(-WATER_EXTINCTION_COEFFICIENTS * worldDist)
                + WATER_SCATTERING_COEFFICIENTS * wFogModulator * 0.01;
        } else {
            applyAirFog(
                outColor,
                scatterColor,
                absorbColor,
                worldPos,
                worldDist,
                SunColor.r,
                true
            );
        }

        if (VolumeScatteringEnabledAndPointLightVolumetricsEnabled.r > 0.0) {
            vec3 uvw = ndcToVolume(VolumeNearFar.xy, projPos, u_invProj);
            vec4 volumetricFog = sampleVolume(s_ScatteringBuffer, uvw, VolumeDimensions.z);
            outColor = outColor * volumetricFog.a + volumetricFog.rgb;
        }

        outColor *= OVERWORLD_PRE_EXPOSURE_MUL;

    } else if (isNetherworld(FogSkyBlend.g)) {
        vec3 ambientLight = calcAmbientLightNether(albedo, blockAmbient);
        outColor = ambientLight + alwaysLit * 8.0;

        float wDistNorm = worldDist / FogAndDistanceControl.z;
        float borderFog = clamp((wDistNorm + RenderChunkFogAlpha.x
            - FogAndDistanceControl.x) * FogAndDistanceControl.y, 0.0, 1.0);
        vec3 linFogColor = toLinear(FogColor.rgb) * 0.25;
        outColor = mix(outColor, linFogColor, borderFog);

        outColor *= NETHER_PRE_EXPOSURE_MUL;

    } else if (isEndworld(FogSkyBlend.g)) {
        vec3 ambientLight = calcAmbientLightEnd(albedo, blockAmbient);
        outColor = ambientLight + alwaysLit;

        applyEndClouds(
            outColor,
            vec3(1.0),
            worldDir,
            worldDist,
            dither,
            Time.r,
            true
        );

        outColor *= END_PRE_EXPOSURE_MUL;
    }

    return outColor;
}

#endif
