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

struct PourUniforms {
    uint2 gridSize;
    float2 centerUV;

    float4 pigmentK;      // rgb = K coeffs, a = heavy mineral sedimentation weight
    float4 pigmentS;      // rgb = S coeffs, a = initial solvent fraction

    float radiusUV;
    float waterFlux;
    float oilFlux;
    float radialPush;

    float porosity;
    float holdDuration;
    uint mode;            // 0 = oilWaterMix, 1 = pureWater, 2 = tissueBlot, 3 = solventDrop
    uint seed;

    float2 pointerVelocity;
    uint emulsionStyle;   // 0 = veil (oil into water), 1 = bubbles (water into oil)
    float oilConcentration;
};

static_assert(sizeof(PourUniforms) == 96, "PourUniforms must be 96 bytes");

struct FluidStepUniforms {
    uint2 gridSize;
    float dt;
    float mmPerTexel;

    float2 gravity2D;
    float2 shakeImpulse;

    float marangoniStrength;
    float cohesionStrength;
    float baseOilViscosity;
    float surfaceTensionScale;

    float solventEvapRate;
    float waterEvapRate;
    float porosity;
    float oilBarrier;

    float grainAmplitude;
    float buckleFactor;
    float drainFactor;
    float fastDryBoost;

    float time;
    uint seed;
    float pad0;
    float pad1;
};

static_assert(sizeof(FluidStepUniforms) == 96, "FluidStepUniforms must be 96 bytes");

struct StudioRenderUniforms {
    float2 viewportSize;
    float sheetAspect;
    float time;

    float4 paperColor;       // rgb = dry paper albedo, a = wetDarkening
    float2 tiltDegrees;
    float2 gravity2D;

    float grainAmplitude;
    float mmPerTexel;
    float buckleFactor;
    float oilBarrier;

    float4 sheetRect;        // x = minX, y = minY, z = width, w = height
    float4 pointerIndicator; // xy = sheetUV, z = radiusUV, w = activeIntensity
};

static_assert(sizeof(StudioRenderUniforms) == 96, "StudioRenderUniforms must be 96 bytes");
