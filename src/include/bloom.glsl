///////////////////////////////////////////////////////////
// VERTEX SHADER
///////////////////////////////////////////////////////////
#if SHADER_STAGE__VERTEX
uniform vec4 ViewportScale;

in vec3 a_position;
in vec2 a_texcoord0;

out vec2 v_texcoord0;

void main() {
    v_texcoord0 = a_texcoord0 * ViewportScale.xy;
    gl_Position = vec4(a_position.xy * 2.0 - 1.0, 0.0, 1.0);
}
#endif

///////////////////////////////////////////////////////////
// FRAGMENT SHADER
// https://learnopengl.com/Guest-Articles/2022/Phys.-Based-Bloom
///////////////////////////////////////////////////////////
#if SHADER_STAGE__FRAGMENT
uniform vec4 ViewportScale;
uniform vec4 BloomParams;

#if BLOOM_BLEND_PASS
SAMPLER2D(s_HDRi);
#endif
SAMPLER2D(s_BlurPyramidTexture);

#include "lib/common.glsl"

float karisAverage(vec3 col) {
    col = max(col, vec3(0.0));
    col = pow(col, vec3(1.0 / 2.2));
    return 1.0 / (1.0 + max(luminance(col) - 4.0, 0.0));
}

in vec2 v_texcoord0;

out vec4 fragColor;

void main() {
    vec2 uv = (floor(ViewportScale.zw * ViewportScale.xy) - 0.5) / ViewportScale.zw;

#if BLOOM_BLEND_PASS || DF_UP_SAMPLE_PASS
    vec2 o = ViewportScale.xy / ViewportScale.zw;

    // Take 9 samples around current texel:
    // a - b - c
    // d - e - f
    // g - h - i
    // === ('e' is the current texel) ===
    vec3 a = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-o.x,  o.y), uv)).rgb;
    vec3 b = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2( 0.0,  o.y), uv)).rgb;
    vec3 c = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2( o.x,  o.y), uv)).rgb;

    vec3 d = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-o.x,  0.0), uv)).rgb;
    vec3 e = texture(s_BlurPyramidTexture, min(v_texcoord0, uv)).rgb;
    vec3 f = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2( o.x,  0.0), uv)).rgb;

    vec3 g = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-o.x, -o.y), uv)).rgb;
    vec3 h = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2( 0.0, -o.y), uv)).rgb;
    vec3 i = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2( o.x, -o.y), uv)).rgb;

    // Apply weighted distribution, by using a 3x3 tent filter:
    //  1   | 1 2 1 |
    // -- * | 2 4 2 |
    // 16   | 1 2 1 |
    vec3 bloom = e * 0.25 + (a + c + g + i) * 0.0625 + (b + d + f + h) * 0.125;

#if BLOOM_BLEND_PASS
    vec3 baseColor = texture(s_HDRi, v_texcoord0).rgb;
    fragColor = vec4(baseColor + bloom * BloomParams.r, 1.0);
#else
    fragColor = vec4(bloom, 1.0);
#endif
#endif

#if DF_DOWN_SAMPLE_PASS || THRESHOLDED_DOWN_SAMPLE_PASS
    vec2 o = 1.0 / ViewportScale.zw;

    // Take 13 samples around current texel:
    // a - b - c
    // - j - k -
    // d - e - f
    // - l - m -
    // g - h - i
    // === ('e' is the current texel) ===
    vec3 a = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-2.0 * o.x, 2.0 * o.y), uv)).rgb;
    vec3 b = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(0.0, 2.0 * o.y), uv)).rgb;
    vec3 c = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(2.0 * o.x, 2.0 * o.y), uv)).rgb;

    vec3 d = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-2.0 * o.x, 0.0), uv)).rgb;
    vec3 e = texture(s_BlurPyramidTexture, min(v_texcoord0, uv)).rgb;
    vec3 f = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(2.0 * o.x, 0.0), uv)).rgb;

    vec3 g = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-2.0 * o.x, -2.0 * o.y), uv)).rgb;
    vec3 h = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(0.0, -2.0 * o.y), uv)).rgb;
    vec3 i = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(2.0 * o.x, -2.0 * o.y), uv)).rgb;

    vec3 j = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-o.x, o.y), uv)).rgb;
    vec3 k = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(o.x, o.y), uv)).rgb;
    vec3 l = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(-o.x, -o.y), uv)).rgb;
    vec3 m = texture(s_BlurPyramidTexture, min(v_texcoord0 + vec2(o.x, -o.y), uv)).rgb;

    // yes, I apply karis average to every downscale pass
    // because there's no way to know which is the first pass is (THRESHOLDED_DOWN_SAMPLE_PASS is also unused meh..)
    // that why I change its luma weight
    vec3 groups[5];
    groups[0] = (a + b + d + e) * (0.125 / 4.0);
    groups[1] = (b + c + e + f) * (0.125 / 4.0);
    groups[2] = (d + e + g + h) * (0.125 / 4.0);
    groups[3] = (e + f + h + i) * (0.125 / 4.0);
    groups[4] = (j + k + l + m) * (0.5 / 4.0);
    groups[0] *= karisAverage(groups[0]);
    groups[1] *= karisAverage(groups[1]);
    groups[2] *= karisAverage(groups[2]);
    groups[3] *= karisAverage(groups[3]);
    groups[4] *= karisAverage(groups[4]);
    vec3 outColor = groups[0] + groups[1] + groups[2] + groups[3] + groups[4];

    outColor = max(outColor, vec3(EPS_4));
    fragColor = vec4(outColor, 1.0);
#endif
}
#endif
