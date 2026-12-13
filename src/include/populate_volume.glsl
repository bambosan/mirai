#if THREAD_LIMIT__LIMITED_AT128
layout(local_size_x = 8, local_size_y = 8, local_size_z = 2) in;
#endif
#if THREAD_LIMIT__LIMITED_AT256
layout(local_size_x = 8, local_size_y = 8, local_size_z = 4) in;
#endif
#if THREAD_LIMIT__NATIVE
layout(local_size_x = 8, local_size_y = 8, local_size_z = 8) in;
#endif

uniform vec4 CameraLightIntensity;
uniform vec4 CameraUnderwaterAndWaterSurfaceBiasAndFalloff;
uniform vec4 DirectionalLightSourceWorldSpaceDirection;
uniform vec4 FogSkyBlend;
uniform vec4 MoonDir;
uniform vec4 SunColor;
uniform vec4 SunDir;
uniform vec4 VolumeDimensions;
uniform vec4 VolumeNearFar;
uniform vec4 WorldOrigin;
uniform mat4 u_invViewProj;
uniform mat4 u_proj;

SAMPLER2D(s_ScreenSpaceWaterFrontFaceDepthAndNormal);
SAMPLER2D(s_ScreenSpaceWaterBackFaceDepthAndNormal);
IMAGE2D_ARRAY_RO(s_CascadedShadowBuffer, r32f);
IMAGE2D_ARRAY_WO(s_ScatteringBufferOut, rgba16f);

#include "lib/froxel_utils.glsl"
#include "lib/atmosphere.glsl"

void main() {
    if (!isOverworld(FogSkyBlend.g)) return;

    uvec3 xyz = gl_GlobalInvocationID;
    vec3 uvw = (vec3(xyz) + 0.5) / VolumeDimensions.xyz;
    vec3 worldPos = volumeToWorld(VolumeNearFar.xy, uvw, u_invViewProj, u_proj);
    vec3 worldDir = normalize(worldPos);

    float occlusion = imageLoad(s_CascadedShadowBuffer, ivec3(xyz)).r;
    float cost = dot(worldDir, DirectionalLightSourceWorldSpaceDirection.xyz);

    vec3 cRayleigh, cMie, cOzone;
    atmConstant(SunColor.r, cRayleigh, cMie, cOzone);

    vec3 absorbColor = calcLightTransmittance(SunDir.xyz, cRayleigh, cMie, cOzone, 1.0)
        * SUN_RADIANCE;
    absorbColor *= smoothstep(0.0, 0.2, DirectionalLightSourceWorldSpaceDirection.y);

    float airScatterMod = mix(0.0025, smoothstep(120.0, 62.0, worldPos.y - WorldOrigin.y)
        * smoothstep(1.0, 0.0, SunDir.y)
        * smoothstep(0.0, 1.0, SunDir.x) * 0.001, SunColor.r);
    float airPhase = phase(cost, 0.6, 0.0);
    vec3 airScattering = absorbColor * airPhase * occlusion * airScatterMod;

#if TRANSPILE_TARGET__GLSL
    ivec2 newCoord = ivec2(xyz.xy);
#else
    ivec2 newCoord = ivec2(xyz.x, VolumeDimensions.y - xyz.y);
#endif
    vec2 ffdn = texelFetch(s_ScreenSpaceWaterFrontFaceDepthAndNormal, newCoord, 0).rg;
    vec2 bfdn = texelFetch(s_ScreenSpaceWaterBackFaceDepthAndNormal, newCoord, 0).rg;

    float waterDdist = uvw.z - ffdn.r;
    float waterBody = smoothstep(-0.5, 0.5,
        (waterDdist * VolumeDimensions.z * ffdn.g
            - CameraUnderwaterAndWaterSurfaceBiasAndFalloff.y)
        / CameraUnderwaterAndWaterSurfaceBiasAndFalloff.z);
    if (waterBody >= 0.0 && waterDdist >= 0.0)
        waterBody = 0.0;
    if (CameraUnderwaterAndWaterSurfaceBiasAndFalloff.x > 0.0)
        waterBody = 1.0 - waterBody;

    float waterScatterMod = luminance(absorbColor) * exp(-length(worldPos) * 0.28) * 0.01;
    float waterPhase = phase(cost, 0.7, 0.0);
    vec3 waterScattering = WATER_SCATTERING_COEFFICIENTS * waterPhase
        * waterScatterMod * occlusion;

    vec4 totalScatter = mix(
        vec4(airScattering, luminance(airScattering)) * CameraLightIntensity.y,
        vec4(waterScattering, 0.0),
        waterBody
    );

    imageStore(s_ScatteringBufferOut, ivec3(xyz), totalScatter);
}
