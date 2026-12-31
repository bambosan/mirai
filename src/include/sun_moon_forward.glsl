#include "lib/bgfx_uniforms.glsl"

///////////////////////////////////////////////////////////
// VERTEX SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__VERTEX
#if FORWARD_PBR_TRANSPARENT_SKY_PROBE_PASS
void main() {
    gl_Position = vec4(0.0);
}
#else
#include "lib/gbuffer_utils.glsl"

in vec4 a_color0;
in vec3 a_position;
#if INSTANCING__ON
in vec4 i_data1;
in vec4 i_data2;
in vec4 i_data3;
#endif

layout(location = 0) out vec4 v_clipPos;
layout(location = 1) out vec3 v_worldPos;

void main() {
#if INSTANCING__ON
    vec3 worldPos = (instanceMatrix(i_data1, i_data2, i_data3) * vec4(a_position, 1.0)).xyz;
#else
    vec3 worldPos = (u_model[0] * vec4(a_position, 1.0)).xyz;
#endif
    vec4 clipPos = u_viewProj * vec4(worldPos, 1.0);
    v_clipPos = clipPos;
    v_worldPos = worldPos;
    gl_Position = clipPos;
}
#endif
#endif //SHADER_STAGE__VERTEX

///////////////////////////////////////////////////////////
// FRAGMENT SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__FRAGMENT
#if FORWARD_PBR_TRANSPARENT_SKY_PROBE_PASS
out vec4 fragColor;
void main() {
    fragColor = vec4(0.0);
}
#else
uniform vec4 Time;
uniform vec4 WorldOrigin;
uniform vec4 MoonDir;
uniform vec4 SunDir;
uniform vec4 SunMoonColor;
uniform vec4 VolumeDimensions;
uniform vec4 VolumeNearFar;
uniform vec4 VolumeScatteringEnabledAndPointLightVolumetricsEnabled;

SAMPLER2D(s_SunMoonTexture);
SAMPLER2D(s_PreviousFrameAverageLuminance);
SAMPLER2DARRAY(s_ScatteringBuffer);

#include "lib/clouds.glsl"
#include "lib/froxel_utils.glsl"

layout(location = 0) in vec4 v_clipPos;
layout(location = 1) in vec3 v_worldPos;

out vec4 fragColor;

void main() {
    vec3 worldDir = normalize(v_worldPos);

    vec3 cRayleigh, cMie, cOzone;
    atmConstant(SunMoonColor.r, cRayleigh, cMie, cOzone);

    AtmosphereParams atmParams = AtmosphereParams(
        cRayleigh,
        cMie,
        cOzone,
        worldDir,
        vec3(0.0),
        ATM_MAX_RAY_LEN,
        1.0,
        1.0,
        SunMoonColor.r
    );

    AtmView atmView = calcAtmView(atmParams);
    vec3 transmittance = exp(-atmView.tau);
    float planet = float(!hitsPlanet(atmParams.rayDir.y));

    float sunDisc = step(cos(0.00436 * 5.0), dot(worldDir, SunDir.xyz));
    float moonDisc = step(cos(0.00436 * 10.0), dot(worldDir, MoonDir.xyz));

    vec3 outColor = sunDisc * transmittance.rgb * planet * SUN_RADIANCE * 1000.0;
    outColor += moonDisc * saturation(transmittance.rgb, 0.5) * planet * MOON_RADIANCE * 10.0;

#if CUMULUS_ENABLED
    float dither = texelFetch(s_CausticsTexture, ivec3(ivec2(gl_FragCoord.xy) % 256, 1), 0).r;
    CloudSetup cloudSetup = calcCloudSetup(
        worldDir.y,
        -WorldOrigin.y,
        CUMULUS_VOLUME_MAX_STEP_COUNTS,
        CUMULUS_HEIGHT,
        CUMULUS_THICKNESS,
        CUMULUS_VOLUME_STEP_SPACE_MIN,
        CUMULUS_VOLUME_STEP_SPACE
    );
    float cloudTransmittance = calcCloudTransmittanceOnly(
        worldDir,
        0.0,
        dither,
        Time.x,
        SunMoonColor.r,
        false,
        cloudSetup
    );
    outColor *= cloudTransmittance * cloudTransmittance;
#endif

    if (VolumeScatteringEnabledAndPointLightVolumetricsEnabled.x > 0.0) {
        vec3 projPos = v_clipPos.xyz / v_clipPos.w;
        vec3 uvw = ndcToVolume(VolumeNearFar.xy, projPos, u_invProj);
        vec4 volumetricFog = sampleVolume(s_ScatteringBuffer, uvw, VolumeDimensions.z);
        outColor *= volumetricFog.a;
    }

    outColor *= SunMoonColor.r;

    outColor.rgb = preExposeLighting(outColor.rgb * OVERWORLD_PRE_EXPOSURE_MUL,
        texture(s_PreviousFrameAverageLuminance, vec2(0.5)).r);
    fragColor = vec4(outColor, 1.0);
}
#endif
#endif //SHADER_STAGE__FRAGMENT
