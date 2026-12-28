#include <metal_stdlib>
using namespace metal;

struct PaperGenUniforms {
    uint2 gridSize;
    float mmPerTexel;
    uint seed;

    float grainAmplitude;
    float featureSizeMM;
    float porosity;
    float oilBarrier;

    float surfaceFriction;
    float dragMultiplier;
    float initialSurfaceWater;
    float initialInternalWetness;

    float buckleFactor;
    float pad0;
    float pad1;
    float pad2;
};

static_assert(sizeof(PaperGenUniforms) == 64, "PaperGenUniforms must be 64 bytes");

struct WaterBrushUniforms {
    uint2 gridSize;
    float2 centerUV;

    float radiusUV;
    float surfaceAmount;
    float internalAmount;
    float porosity;

    uint isMist;
    uint seed;
    float pad0;
    float pad1;
};

static_assert(sizeof(WaterBrushUniforms) == 48, "WaterBrushUniforms must be 48 bytes");

struct StudioRenderUniforms {
    float2 viewportSize;
    float sheetAspect;
    float time;

    float4 paperColor; // rgb = dry paper albedo, a = wetDarkening
    float2 tiltDegrees;
    float2 gravity2D;

    float grainAmplitude;
    float mmPerTexel;
    float buckleFactor;
    float isFrozen;

    float4 sheetRect; // x = minX, y = minY, z = width, w = height (normalized viewport coords)
};

static_assert(sizeof(StudioRenderUniforms) == 80, "StudioRenderUniforms must be 80 bytes");
