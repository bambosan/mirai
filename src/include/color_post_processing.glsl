///////////////////////////////////////////////////////////
// VERTEX SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__VERTEX
in vec3 a_position;
in vec2 a_texcoord0;

out vec2 v_texcoord0;

void main() {
    v_texcoord0 = a_texcoord0;
    gl_Position = vec4(a_position.xy * 2.0 - 1.0, 0.0, 1.0);
}
#endif

///////////////////////////////////////////////////////////
// FRAGMENT SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__FRAGMENT
uniform vec4 ExposureCompensation;
uniform vec4 LuminanceMinMaxAndWhitePointAndMinWhitePoint;

SAMPLER2D(s_ColorTexture);
SAMPLER2D(s_PreExposureLuminance);
SAMPLER2D(s_AverageLuminance);
SAMPLER2D(s_CustomExposureCompensation);
SAMPLER2D(s_RasterizedColor);

#include "lib/common.glsl"

const float PURKINJE_LUM_MIN = -3.0;
const float PURKINJE_LUM_MAX = 4.0;
const float PURKINJE_FADE_END = -0.5;
const float PURKINJE_STRENGTH = 1.0;
const float PURKINJE_CURVE = 2.0;
const float PURKINJE_PIXEL_DARK_EV = -4.0;
const float PURKINJE_PIXEL_BRIGHT_EV = -0.5;

const vec3 SCOTOPIC_WEIGHTS = vec3(0.0, 0.62, 0.38);
const vec3 SCOTOPIC_TINT = vec3(0.55, 0.78, 1.0);

float purkinjeAdaptation(float adaptLuminance) {
    float ev = log2(max(adaptLuminance, EPS_5));
    float fadeEnd = min(PURKINJE_FADE_END, PURKINJE_LUM_MAX);
    float t = smoothstep(PURKINJE_LUM_MIN, fadeEnd, ev);
    return pow(1.0 - t, PURKINJE_CURVE);
}

float purkinjePixelMask(vec3 exposedColor) {
    float lum = max(dot(exposedColor, LUMA_REC709), EPS_5);
    float ev = log2(lum / MIDDLE_GRAY);
    return 1.0 - smoothstep(PURKINJE_PIXEL_DARK_EV, PURKINJE_PIXEL_BRIGHT_EV, ev);
}

vec3 applyPurkinje(vec3 color, float adaptation) {
    float amount = adaptation * purkinjePixelMask(color) * PURKINJE_STRENGTH;
    if (amount <= 0.0) return color;

    float scotopicLum = dot(color, SCOTOPIC_WEIGHTS);
    vec3 tint = SCOTOPIC_TINT / dot(SCOTOPIC_TINT, LUMA_REC709);
    vec3 rodColor = scotopicLum * tint;

    return mix(color, rodColor, amount);
}

// https://www.shadertoy.com/view/dtSGD1
const mat3 AGX_INSET = mat3(
    0.8817991968, 0.0317991968, 0.0317991968,
    0.0588226238, 0.9088226238, 0.0588226238,
    0.0593781794, 0.0593781794, 0.9093781794
);

const mat3 AGX_OUTSET = mat3(
    1.1390597685, -0.0374108197, -0.0374108197,
    -0.0692030869, 1.1072675014, -0.0692030869,
    -0.0698566816, -0.0698566816, 1.1066139066
);

vec3 openDomainToNormalizedLog2(vec3 openDomain) {
    vec3 l = clamp(log2(max(openDomain, vec3(EPS_5)) / MIDDLE_GRAY), -10.0, 6.5);
    return l * 0.0606060606 + 0.6060606061;
}

vec3 agxCurve3(vec3 v) {
    vec3 x = v - 0.6060606061;
    vec3 s = step(0.0, x);
    vec3 r = pow(1.0 + mix(vec3(18.69397673), vec3(128.87305367), s)
        * pow(abs(x), mix(vec3(1.9), vec3(3.1), s)),
        mix(vec3(-0.5263157895), vec3(-0.3225806452), s));
    return 0.5 + 2.5 * x * r;
}

// https://www.shadertoy.com/view/Nfs3Rr
vec3 ZenDynamic(vec3 x) {
    const mat3 M = mat3(
        0.68937, 0.24999, 0.20454,
        0.21798, 0.65832, 0.06249,
        0.09264, 0.09168, 0.73296
    );

    vec3 c = M * x;
    float L = luminance(c);
    L *= sqrt(L);
    L /= L + 0.42;
    x = x + (c - x) * L;
    x *= sqrt(x);
    x /= x + 0.42;
    return x;
}

in vec2 v_texcoord0;
out vec4 fragColor;

void main() {
    vec3 inputColor = texture(s_ColorTexture, v_texcoord0).rgb;
    inputColor = unExposeLighting(inputColor, texture(s_PreExposureLuminance, vec2(0.5)).r);

    float refLuminance = clamp(texture(s_AverageLuminance, vec2(0.5)).r,
        LuminanceMinMaxAndWhitePointAndMinWhitePoint.r,
        LuminanceMinMaxAndWhitePointAndMinWhitePoint.g);
    float exposure = (MIDDLE_GRAY / refLuminance) * ExposureCompensation.g;
    inputColor *= exposure;

    inputColor = applyPurkinje(inputColor, purkinjeAdaptation(refLuminance));

    vec4 overlayCol = texture(s_RasterizedColor, v_texcoord0);
    inputColor = mix(inputColor, overlayCol.rgb, overlayCol.a);

    vec3 outColor = AGX_INSET * inputColor;
    outColor = openDomainToNormalizedLog2(outColor);
    outColor = agxCurve3(outColor);
    outColor = AGX_OUTSET * outColor;

#if 0
    outColor = ZenDynamic(inputColor);
    outColor = fromLinear(outColor);
#endif

    outColor = clamp(outColor, 0.0, 1.0);

    fragColor = vec4(outColor, 1.0);
}
#endif //SHADER_STAGE__FRAGMENT
