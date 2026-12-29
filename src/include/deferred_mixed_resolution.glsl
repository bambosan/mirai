#include "lib/bgfx_uniforms.glsl"

///////////////////////////////////////////////////////////
// VERTEX SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__VERTEX
#if FALLBACK_PASS
void main() {
    gl_Position = vec4(0.0);
}
#elif CAUSTICS_MULTIPLIER_PASS
in vec3 a_position;
void main() {
    gl_Position = vec4(a_position.xy * 2.0 - 1.0, a_position.z, 1.0);
}
#else
uniform vec4 SunDir;
uniform vec4 MoonDir;
uniform vec4 SunColor;

#include "lib/atmosphere.glsl"

in vec3 a_position;
in vec2 a_texcoord0;

layout(location = 0) out vec2 v_texcoord0;
#if !DIRECTIONAL_LIGHTING_PASS
layout(location = 1) flat out vec3 v_scatterColor;
#endif
#if !DISCRETE_INDIRECT_COMBINED_LIGHTING_PASS
layout(location = 2) flat out vec3 v_absorbColor;
layout(location = 3) out vec2 v_projPos;
#endif

void main() {
    v_texcoord0 = a_texcoord0;
    vec3 absorbColor, scatterColor;
    calcAtmLighting(SunDir.xyz, MoonDir.xyz, SunColor.r, absorbColor, scatterColor);
#if !DISCRETE_INDIRECT_COMBINED_LIGHTING_PASS
    v_absorbColor = absorbColor;
    v_projPos = a_position.xy * 2.0 - 1.0;
#endif
#if !DIRECTIONAL_LIGHTING_PASS
    v_scatterColor = scatterColor;
#endif
    gl_Position = vec4(a_position.xy * 2.0 - 1.0, a_position.z, 1.0);
}
#endif
#endif //SHADER_STAGE__VERTEX

///////////////////////////////////////////////////////////
// FRAGMENT SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__FRAGMENT
#if FALLBACK_PASS
out vec4 fragColor;
void main() {
    fragColor = vec4(0.0);
}
#endif //FALLBACK_PASS

#if CAUSTICS_MULTIPLIER_PASS
out vec4 fragData0;
void main() {
    fragData0 = vec4(0.0, 1.0, 1.0, 1.0);
}
#endif //CAUSTICS_MULTIPLIER_PASS

#if DIRECTIONAL_LIGHTING_PASS
uniform vec4 DirectionalLightSourceWorldSpaceDirection;
uniform vec4 Time;
uniform vec4 WorldOrigin;
uniform vec4 FogAndDistanceControl;
uniform vec4 SunColor;
uniform vec4 FogSkyBlend;

SAMPLER2D(s_ColorMetalnessSubsurface);
SAMPLER2D(s_Normal);
SAMPLER2D(s_SceneDepth);
SAMPLER2D(s_CausticsMultiplier);
USAMPLER2D(s_EmissiveAmbientLinearRoughness);

#include "lib/materials.glsl"
#include "lib/space_transf.glsl"
#include "lib/shadow.glsl"
#include "lib/clouds.glsl"
#include "lib/brdf.glsl"
#include "lib/water_wave.glsl"

layout(location = 2) flat in vec3 v_absorbColor;
layout(location = 3) in vec2 v_projPos;
layout(location = 0) in vec2 v_texcoord0;

layout(location = 0) out vec4 fragData0;
layout(location = 1) out vec4 fragData1;

void main() {
    float depth = sampleDepth(s_SceneDepth, v_texcoord0);
    vec3 worldPos = projToWorld(vec3(v_projPos, depth), u_invViewProj);
    vec3 worldDir = normalize(worldPos);
    vec3 position = worldPos - WorldOrigin.xyz;
    float waterBodyMask = texture(s_CausticsMultiplier, v_texcoord0).r;

    uvec4 data16 = texelFetch(s_EmissiveAmbientLinearRoughness,
        ivec2(gl_FragCoord.xy), 0) & 0xFFFFu;
    float roughness = float(data16.r >> 8) / 255.0;
    float emissive = float(data16.r & 0xFFu) / 255.0;
    float skyLightmap = float(data16.a & 0xFFu) / 255.0;

    vec4 data = texture(s_ColorMetalnessSubsurface, v_texcoord0);
    vec3 albedo = toLinear(data.rgb);
    float metalness = unpackMetalness(data.a);
    vec3 f0 = mix(DEFAULT_F0, albedo, metalness);

    vec3 normal = octToNdirSnorm(texture(s_Normal, v_texcoord0).rg);

    vec3 alwaysLit = albedo * emissive * EMISSIVE_MATERIAL_INTENSITY;

    fragData0 = vec4(0.0);
    fragData1 = vec4(waterBodyMask, 0.0, 0.0, 1.0);

    if (depth < 1.0) {
        if (isOverworld(FogSkyBlend.g)) {
            float shadowDistFade = linearstep(
                ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y,
                max(0.0, ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y
                    - min(ShadowFilterOffsetAndRangeFarAndMapSizeAndNormalOffsetStrength.y * 0.1,
                8.0)),
                length(worldPos)
            );

            float subsurface = unpackSubsurface(data.a) * shadowDistFade;

            vec3 shadowMap = calcShadowMap(worldPos, normal).rgr;
            shadowMap = mix(min(vec3(linearstep(0.9, 1.0, skyLightmap)), shadowMap),
                shadowMap, shadowDistFade);

#if CUMULUS_ENABLED
            float cloudShadow = calcCloudShadow(
                position,
                DirectionalLightSourceWorldSpaceDirection.xyz,
                Time.x,
                SunColor.r
            );
            shadowMap = min(shadowMap, vec2(
                cloudShadow * CUMULUS_SHADOW_CONTRIBUTION + (1.0 - CUMULUS_SHADOW_CONTRIBUTION),
                cloudShadow * cloudShadow).rrg);
#endif

            if (waterBodyMask < 1.0) {
                float caustic = calcCaustic(position,
                    DirectionalLightSourceWorldSpaceDirection.xyz, Time.x) * PI;
                shadowMap = (FogAndDistanceControl.r < EPS_4)
                    ? shadowMap * (caustic + 0.1)
                    : shadowMap * (caustic + 1.0);
            }

            vec3 specular = calcSpecular(normal,
                DirectionalLightSourceWorldSpaceDirection.xyz, -worldDir, f0, roughness);
            specular *= shadowMap.b
                * smoothstep(0.0, 0.2, DirectionalLightSourceWorldSpaceDirection.y);

            vec3 diffuse = mix(
                diffuseLambert(normal, DirectionalLightSourceWorldSpaceDirection.xyz),
                diffuseWrap(normal, DirectionalLightSourceWorldSpaceDirection.xyz, 0.5),
                subsurface
            ) * albedo;

            vec3 tDiffuse = diffuseWrap(-normal,
                DirectionalLightSourceWorldSpaceDirection.xyz, 0.5) * albedo * subsurface;
            tDiffuse += tDiffuse
                * phase(dot(DirectionalLightSourceWorldSpaceDirection.xyz, worldDir), 0.8, 0.0);

            diffuse = (diffuse * shadowMap.r + tDiffuse * shadowMap.g) * (1.0 - metalness);

            fragData0 = vec4(v_absorbColor * (diffuse + specular) * SunColor.r
                * DIRECT_LIGHT_MULTIPLIER
                + alwaysLit * 2.0 / OVERWORLD_PRE_EXPOSURE_MUL, 1.0);

        } else if (isNetherworld(FogSkyBlend.g)) {
            fragData0 = vec4(alwaysLit * 8.0, 1.0);
        } else if (isEndworld(FogSkyBlend.g)) {
            fragData0 = vec4(alwaysLit, 1.0);
        }
    }
}
#endif //DIRECTIONAL_LIGHTING_PASS

#if DISCRETE_INDIRECT_COMBINED_LIGHTING_PASS
uniform vec4 CameraLightIntensity;
uniform vec4 AmbientLightParams;
uniform vec4 DirectionalLightSourceWorldSpaceDirection;
uniform vec4 FogSkyBlend;

SAMPLER2D(s_ColorMetalnessSubsurface);
USAMPLER2D(s_EmissiveAmbientLinearRoughness);

#include "lib/common.glsl"
#include "lib/materials.glsl"

layout(location = 1) flat in vec3 v_scatterColor;
layout(location = 0) in vec2 v_texcoord0;

layout(location = 0) out vec4 fragData0;
layout(location = 1) out vec4 fragData1;
layout(location = 2) out vec4 fragData2;

void main() {
    uvec4 data16 = texelFetch(s_EmissiveAmbientLinearRoughness,
        ivec2(gl_FragCoord.xy), 0) & 0xFFFFu;
    float skyLightmap = float(data16.a & 0xFFu) / 255.0;
    float vanillaAO = float(data16.a >> 8) / 255.0;
    vec4 rawBLightCol = vec4(data16.g >> 8, data16.g & 0xFFu,
        data16.b >> 8, data16.b & 0xFFu) / 255.0;

    vec3 blightCol = rawBLightCol.rgb * rawBLightCol.a;
    float blightLum = luminance(blightCol);
    vec3 blockAmbient = (blightCol + blightCol * blightLum * blightLum * 100.0)
         * BLOCK_AMBIENT_MULTIPLIER;

    vec4 data = texture(s_ColorMetalnessSubsurface, v_texcoord0);
    float metalness = unpackMetalness(data.a);
    vec3 albedo = toLinear(data.rgb) * (1.0 - metalness);

    vec3 ambientLight = vec3(0.0);

    if (isOverworld(FogSkyBlend.g)) {
        float skyOcclusion = skyLightmap * skyLightmap
            * (linearstep(0.9, 1.0, skyLightmap) * 0.5 + 0.5);
        vec3 skyAmbient = saturation(v_scatterColor, 0.5) * skyOcclusion
            * SKY_AMBIENT_MULTIPLIER;

        ambientLight = albedo * max(
            skyAmbient * vanillaAO * vanillaAO,
            vec3(AmbientLightParams.a * vanillaAO * vanillaAO / OVERWORLD_PRE_EXPOSURE_MUL)
        );
        blockAmbient /= OVERWORLD_PRE_EXPOSURE_MUL;

    } else if (isNetherworld(FogSkyBlend.g)) {
        ambientLight = albedo * vec3(AmbientLightParams.a * vanillaAO * vanillaAO * 0.1);
    } else if (isEndworld(FogSkyBlend.g)) {
        albedo = saturation(albedo, 0.5);
        ambientLight = albedo * vec3(AmbientLightParams.a * vanillaAO * vanillaAO * 0.25);
    }

    ambientLight += albedo * blockAmbient * vanillaAO;

    fragData0 = vec4(0.0);
    fragData1 = vec4(ambientLight * AMBIENT_LIGHT_MULTIPLIER, 1.0);
    fragData2 = vec4(0.0);
}
#endif //DISCRETE_INDIRECT_COMBINED_LIGHTING_PASS

#if SURFACE_RADIANCE_UPSCALE_PASS
uniform vec4 CameraLightIntensity;
uniform vec4 FogColor;
uniform vec4 SunDir;
uniform vec4 MoonDir;
uniform vec4 DirectionalLightSourceWorldSpaceDirection;
uniform vec4 Time;
uniform vec4 FogAndDistanceControl;
uniform vec4 RenderChunkFogAlpha;
uniform vec4 WorldOrigin;
uniform vec4 SunColor;
uniform vec4 FogSkyBlend;
uniform vec4 VolumeDimensions;
uniform vec4 VolumeNearFar;
uniform vec4 VolumeScatteringEnabledAndPointLightVolumetricsEnabled;

SAMPLER2D(s_SceneDepth);
SAMPLER2D(s_DiffuseLighting);
SAMPLER2D(s_SpecularLighting);
SAMPLER2D(s_PreviousFrameAverageLuminance);
SAMPLER2DARRAY(s_ScatteringBuffer);

#include "lib/materials.glsl"
#include "lib/froxel_utils.glsl"
#include "lib/space_transf.glsl"
#include "lib/clouds.glsl"
#include "lib/fog.glsl"

layout(location = 2) flat in vec3 v_absorbColor;
layout(location = 1) flat in vec3 v_scatterColor;
layout(location = 3) in vec2 v_projPos;
layout(location = 0) in vec2 v_texcoord0;

out vec4 fragData0;

void main() {
    float depth = sampleDepth(s_SceneDepth, v_texcoord0);
    vec3 projPos = vec3(v_projPos, depth);
    vec3 worldPos = projToWorld(projPos, u_invViewProj);
    vec3 worldDir = normalize(worldPos);
    float worldDist = length(worldPos);

    bool isWaterbody = texture(s_SpecularLighting, v_texcoord0).r < 1.0;
    bool isUndewater = FogAndDistanceControl.r < EPS_4;
    bool isTerrain = depth < 1.0;

    float dither = texelFetch(s_CausticsTexture, ivec3(ivec2(gl_FragCoord.xy) % 256, 1), 0).r;

    vec3 outColor = vec3(0.0);
    if (isTerrain) outColor = texture(s_DiffuseLighting, v_texcoord0).rgb;

    if (isOverworld(FogSkyBlend.g)) {
        if (!isTerrain) {
            outColor = calcAtmSky(worldDir, SunDir.xyz, MoonDir.xyz, SunColor.r);
#if CIRRUS_ENABLED
            applyCirrusClouds(
                outColor,
                worldDir,
                -WorldOrigin.xyz,
                SunDir.xyz,
                MoonDir.xyz,
                v_absorbColor,
                v_scatterColor,
                SunColor.r,
                Time.x
            );
#endif
        }

#if CUMULUS_ENABLED
        applyCumulusClouds(
            outColor,
            v_absorbColor,
            v_scatterColor,
            worldDir,
            DirectionalLightSourceWorldSpaceDirection.xyz,
            SunDir.xyz,
            MoonDir.xyz,
            SunColor.r,
            worldDist,
            dither,
            Time.r,
            isTerrain
        );
#endif

        if (isWaterbody && isUndewater) {
            float wFogModulator = luminance(v_absorbColor) * CameraLightIntensity.y;
            outColor = outColor * exp(-WATER_EXTINCTION_COEFFICIENTS * worldDist)
                + WATER_SCATTERING_COEFFICIENTS * wFogModulator * 0.01;
        }

        if (!isWaterbody) {
            applyAirFog(
                outColor,
                v_scatterColor,
                v_absorbColor,
                worldPos,
                worldDist,
                SunColor.r,
                isTerrain
            );
        }

        if (VolumeScatteringEnabledAndPointLightVolumetricsEnabled.x > 0.0
            && (!isWaterbody ^^ isUndewater)) {
            vec3 uvw = ndcToVolume(VolumeNearFar.xy, projPos, u_invProj);
            vec4 volumetricFog = sampleVolume(s_ScatteringBuffer, uvw, VolumeDimensions.z);
            outColor = outColor * volumetricFog.a + volumetricFog.rgb;
        }

        outColor *= OVERWORLD_PRE_EXPOSURE_MUL;

    } else if (isNetherworld(FogSkyBlend.g)) {

        float wDistNorm = worldDist / FogAndDistanceControl.z;
        float fogFactor = clamp((wDistNorm + RenderChunkFogAlpha.x - FogAndDistanceControl.x)
            * FogAndDistanceControl.y, 0.0, 1.0);
        vec3 linFogColor = toLinear(FogColor.rgb) * 0.25;
        outColor = mix(outColor, linFogColor, fogFactor);

        outColor *= NETHER_PRE_EXPOSURE_MUL;

    } else if (isEndworld(FogSkyBlend.g)) {
        if (!isTerrain) {
            vec3 cRayleigh, cMie, cOzone;
            atmConstant(0.0, cRayleigh, cMie, cOzone);
            AtmosphereParams endAtmParams = AtmosphereParams(
                cRayleigh,
                cMie,
                cOzone,
                worldDir * vec3(1.0, -1.0, 1.0),
                vec3(0.0, -1.0, 0.0),
                1e10,
                1.0,
                1.0,
                0.0
            );
            outColor = calcAtmosphereEnd(endAtmParams);
        }

        applyEndClouds(
            outColor,
            vec3(1.0),
            worldDir,
            worldDist,
            dither,
            Time.r,
            isTerrain
        );

        outColor *= END_PRE_EXPOSURE_MUL;
    }

    outColor = preExposeLighting(outColor,
        texture(s_PreviousFrameAverageLuminance, vec2(0.5)).r);

    fragData0 = vec4(outColor, 1.0);
}
#endif //SURFACE_RADIANCE_UPSCALE_PASS
#endif //SHADER_STAGE__FRAGMENT
