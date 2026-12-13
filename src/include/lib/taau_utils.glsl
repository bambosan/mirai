#ifndef TAAU_UTILS_INCLUDED
#define TAAU_UTILS_INCLUDED

vec4 jitterVertexPosition(vec4 subPixelOffset, vec3 worldPos, mat4 view, mat4 proj) {
    mat4 offsetProj = proj;
    offsetProj[2].x += subPixelOffset.x;
    offsetProj[2].y -= subPixelOffset.y;
    return offsetProj * view * vec4(worldPos, 1.0);
}

vec2 calculateMotionVector(vec3 worldPos, vec3 prevWorldPos, mat4 viewProj, mat4 prevViewProj) {
    vec4 screenPos = viewProj * vec4(worldPos, 1.0);
    screenPos /= screenPos.w;
    screenPos = screenPos * 0.5 + 0.5;

    vec4 prevScreenPos = prevViewProj * vec4(prevWorldPos, 1.0);
    prevScreenPos /= prevScreenPos.w;
    prevScreenPos = prevScreenPos * 0.5 + 0.5;

    return screenPos.xy - prevScreenPos.xy;
}

#endif
