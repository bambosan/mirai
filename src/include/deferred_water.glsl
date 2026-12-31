#include "lib/bgfx_uniforms.glsl"

///////////////////////////////////////////////////////////
// VERTEX SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__VERTEX
#if FALLBACK_PASS
void main() {
    gl_Position = vec4(0.0);
}
#else
uniform vec4 SunDir;
uniform vec4 MoonDir;
uniform vec4 SunColor;

#include "lib/atmosphere.glsl"

in vec3 a_position;
in vec2 a_texcoord0;

layout(location = 0) flat out vec3 v_scatterColor;
layout(location = 1) flat out vec3 v_absorbColor;
layout(location = 2) out vec2 v_texcoord0;
layout(location = 3) out vec2 v_projPos;

void main() {
    v_texcoord0 = a_texcoord0;
    v_projPos = a_position.xy * 2.0 - 1.0;
    vec3 absorbColor, scatterColor;
    calcAtmLighting(SunDir.xyz, MoonDir.xyz, SunColor.r, absorbColor, scatterColor);
    v_absorbColor = absorbColor;
    v_scatterColor = scatterColor;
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
#else
uniform vec4 AmbientLightParams;
uniform vec4 FogColor;
uniform vec4 DirectionalLightSourceWorldSpaceDirection;
uniform vec4 FogAndDistanceControl;
uniform vec4 RenderChunkFogAlpha;
uniform vec4 CameraIsUnderwater;
uniform vec4 CameraLightIntensity;
uniform vec4 SunColor;
uniform vec4 SunDir;
uniform vec4 MoonDir;
uniform vec4 Time;
uniform vec4 WorldOrigin;
uniform vec4 FogSkyBlend;
uniform vec4 VolumeDimensions;
uniform vec4 VolumeNearFar;
uniform vec4 VolumeScatteringEnabledAndPointLightVolumetricsEnabled;

SAMPLER2D(s_Normal);
SAMPLER2D(s_SceneDepth);
SAMPLER2D(s_PreviousFrameAverageLuminance);
USAMPLER2D(s_EmissiveAmbientLinearRoughness);
SAMPLER2DARRAY(s_ScatteringBuffer);

#include "lib/froxel_utils.glsl"
#include "lib/space_transf.glsl"
#include "lib/materials.glsl"
#include "lib/shadow.glsl"
#include "lib/brdf.glsl"
#include "lib/clouds.glsl"
#include "lib/fog.glsl"

layout(location = 0) flat in vec3 v_scatterColor;
layout(location = 1) flat in vec3 v_absorbColor;
layout(location = 2) in vec2 v_texcoord0;
layout(location = 3) in vec2 v_projPos;

out vec4 fragColor;

void main() {
    float depth = sampleDepth(s_SceneDepth, v_texcoord0);
    vec3 projPos = vec3(v_projPos, depth);
    vec3 worldPos = projToWorld(projPos, u_invViewProj);
    vec3 worldDir = normalize(worldPos);
    float worldDist = length(worldPos);

    float dither = texelFetch(s_CausticsTexture, ivec3(ivec2(gl_FragCoord.xy) % 256, 1), 0).r;

    vec3 normal = octToNdirSnorm(texture(s_Normal, v_texcoord0).rg);

    fragColor.a = 0.0;
    bool isCameraUnderwater = CameraIsUnderwater.r > 0.0;
    if (isCameraUnderwater) {
        fragColor.a = smoothstep(0.5, 0.0, dot(normal, refract(worldDir, -normal, 1.333))
            * exp(-length(worldPos) * 0.15));
    }

    uvec4 data16 = texelFetch(s_EmissiveAmbientLinearRoughness,
        ivec2(gl_FragCoord.xy), 0) & 0xFFFFu;
    float vanillaAO = float(data16.a >> 8) / 255.0;
    vec4 rawBLightCol = vec4(data16.g >> 8, data16.g & 0xFFu,
        data16.b >> 8, data16.b & 0xFFu) / 255.0;

    vec3 blightCol = rawBLightCol.rgb * rawBLightCol.a;
    float blightLum = luminance(blightCol);
    vec3 blockAmbient = (blightCol + blightCol * blightLum * blightLum * 100.0)
         * BLOCK_AMBIENT_MULTIPLIER;

    vec3 albedo = isCameraUnderwater ? vec3(0.0) : WATER_SCATTERING_COEFFICIENTS * 0.25;

    vec3 outColor = vec3(0.0);

    if (isOverworld(FogSkyBlend.g)) {
        float skyLightmap = float(data16.a & 0xFFu) / 255.0;
        float skyOcclusion = skyLightmap * skyLightmap
            * (linearstep(0.9, 1.0, skyLightmap) * 0.5 + 0.5);
        vec3 skyAmbient = saturation(v_scatterColor, 0.0) * skyOcclusion
            * SKY_AMBIENT_MULTIPLIER;

        vec3 ambientLight = albedo * max(skyAmbient,
            vec3(AmbientLightParams.a / OVERWORLD_PRE_EXPOSURE_MUL));
        blockAmbient /= OVERWORLD_PRE_EXPOSURE_MUL;
        ambientLight += albedo * blockAmbient;

        vec3 diffuse = diffuseLambert(normal, DirectionalLightSourceWorldSpaceDirection.xyz)
            * albedo;

        vec3 specular = calcSpecular(normal,
            DirectionalLightSourceWorldSpaceDirection.xyz, -worldDir, WATER_F0, 0.0);
        specular *= smoothstep(0.0, 0.2, DirectionalLightSourceWorldSpaceDirection.y);

        float shadowMap = calcShadowMap(worldPos, normal).r;

    #if CUMULUS_ENABLED
        float cloudShadow = calcCloudShadow(
            worldPos - WorldOrigin.xyz,
            DirectionalLightSourceWorldSpaceDirection.xyz,
            Time.x,
            SunColor.r
        );
        shadowMap = min(shadowMap, cloudShadow * cloudShadow);
    #endif

        outColor = ambientLight;
        outColor += v_absorbColor * (diffuse + specular) * shadowMap
            * SunColor.r * DIRECT_LIGHT_MULTIPLIER;

        if (!isCameraUnderwater)
            applyAirFog(
                outColor,
                v_scatterColor,
                v_absorbColor,
                worldPos,
                worldDist,
                SunColor.r,
                true
            );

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
            true
        );
#endif

        if (VolumeScatteringEnabledAndPointLightVolumetricsEnabled.x > 0.0) {
            vec3 uvw = ndcToVolume(VolumeNearFar.xy, projPos, u_invProj);
            vec4 volumetricFog = sampleVolume(s_ScatteringBuffer, uvw, VolumeDimensions.z);
            outColor = outColor * volumetricFog.a + volumetricFog.rgb;
        }

        outColor *= OVERWORLD_PRE_EXPOSURE_MUL;

    } else if (isNetherworld(FogSkyBlend.g)) {
        outColor = albedo * vec3(AmbientLightParams.a * 0.1);

        float wDistNorm = worldDist / FogAndDistanceControl.z;
        float fogFactor = clamp((wDistNorm + RenderChunkFogAlpha.x - FogAndDistanceControl.x)
            * FogAndDistanceControl.y, 0.0, 1.0);
        vec3 linFogColor = toLinear(FogColor.rgb) * 0.25;
        outColor = mix(outColor, linFogColor, fogFactor);

        outColor *= NETHER_PRE_EXPOSURE_MUL;

    } else if (isEndworld(FogSkyBlend.g)) {
        albedo = saturation(albedo, 0.5);
        outColor = albedo * vec3(AmbientLightParams.a * 0.25);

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

    outColor = preExposeLighting(outColor,
        texture(s_PreviousFrameAverageLuminance, vec2(0.5)).r);

    fragColor.rgb = outColor;
}
#endif //WATER_SURFACE_PASS
#endif //SHADER_STAGE__FRAGMENT
