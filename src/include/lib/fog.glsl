#ifndef FOG_INCLUDED
#define FOG_INCLUDED

void applyAirFog(
    inout vec3 outColor,
    vec3 scatterColor,
    vec3 absorbColor,
    vec3 worldPos,
    float worldDist,
    float norain,
    bool isTerrain
) {
    float fwDistNorm2 = worldDist / 32.0;
    float fwDistNorm6 = worldDist / 96.0;
    float fwDistNorm8 = worldDist / 128.0;

    float altitude = worldPos.y - WorldOrigin.y;
    float relAlt = smoothstep(100.0, -64.0, -WorldOrigin.y);

    float dFogMod = CameraLightIntensity.y
        * smoothstep(0.0, 0.2, DirectionalLightSourceWorldSpaceDirection.y);
    float mFogMod = smoothstep(0.75, 0.0, SunDir.y)
        * smoothstep(0.0, 1.0, SunDir.x)
        * CameraLightIntensity.y * norain;
    float rFogMod = smoothstep(0.0, 0.2, SunDir.y)
        * CameraLightIntensity.y * max(1.0 - norain, 0.0);

    vec3 mFogExt = fwDistNorm6 * fwDistNorm6 * mFogMod * absorbColor
        * vec3(0.8, 0.9, 1.0) * MORNING_FOG_INTENSITY;
    vec3 mFogTsm = exp(-mFogExt
        * max(smoothstep(100.0, -64.0, altitude) * 0.05, relAlt * 0.01));
    vec3 mfFogTsm = exp(-mFogExt * relAlt * 0.00001);

    vec3 dFogExt = fwDistNorm8 * fwDistNorm8 * dFogMod * scatterColor
        * DISTANT_FOG_INTENSITY;
    vec3 dFogTsm = exp(-dFogExt * smoothstep(192.0, -64.0, altitude) * 10.0);

    vec3 rFogExt = fwDistNorm2 * fwDistNorm2 * rFogMod * scatterColor
        * RAIN_FOG_INTENSITY;
    vec3 rFogTsm = exp(-rFogExt);
    vec3 rfFogTsm = exp(-rFogExt * 0.0001);

    if (isTerrain) {
        outColor = outColor * luminance(dFogTsm) + (1.0 - dFogTsm) * 0.05;
        outColor = outColor * mFogTsm + (1.0 - mFogTsm) * 0.1;
        outColor = outColor * rFogTsm + (1.0 - rFogTsm) * 0.05;
    } else {
        outColor = outColor * mfFogTsm + (1.0 - mfFogTsm);
        outColor = outColor * rfFogTsm + (1.0 - rfFogTsm);
    }
}

#endif
