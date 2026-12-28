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
    float4 pigmentS;      // rgb = S coeffs, a = oil film looseness

    float radiusUV;
    float waterFlux;
    float oilFlux;
    float radialPush;

    float porosity;
    float holdDuration;
    uint mode;            // 0 = oilWaterMix, 1 = pureWater, 2 = tissueBlot
    uint seed;

    float2 pointerVelocity;
    uint emulsionStyle;   // 0 = silk veil (oil -> water), 1 = bubbles/speckles (water -> oil)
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

    float4 creaseParams;  // x=depth, y=cosA, z=sinA, w=mode
    float4 cornerLift;    // TL, TR, BL, BR

    float time;
    uint seed;
    float pad0;
    float pad1;
};

static_assert(sizeof(FluidStepUniforms) == 128, "FluidStepUniforms must be 128 bytes");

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

    float4 creaseParams;     // x=depth, y=cosA, z=sinA, w=mode
    float4 cornerLift;       // TL, TR, BL, BR
};

static_assert(sizeof(StudioRenderUniforms) == 128, "StudioRenderUniforms must be 128 bytes");

/// Shared analytic 3D paper heightfield z(uv) for light creases, V-gutters, waves, and corner lifts.
/// Identical math drives both physical gravity slope (-grad z) AND realistic studio fold shading!
static inline float evaluateSheetHeight(float2 uv, float4 creaseParams, float4 cornerLift, float buckleFactor) {
    float2 p = uv - 0.5;
    float z = 0.0;

    // 1. Light crease / V-gutter / supple wave
    float depth = creaseParams.x;
    if (depth > 0.001) {
        float2 axisDir = float2(creaseParams.y, creaseParams.z);
        float2 perpDir = float2(-axisDir.y, axisDir.x);
        float dPerp = dot(p, perpDir);
        float dAlong = dot(p, axisDir);

        if (creaseParams.w < 0.5) {
            // Graceful rounded V-bend matching stiff 300 gsm Arches paper (never a harsh knife-edge!).
            float softAbs = sqrt(dPerp * dPerp + 0.028) - sqrt(0.028);
            float alongCup = 0.16 * (dAlong * dAlong);
            z += depth * (softAbs * 0.85 + alongCup);
        } else {
            // Supple S-wave / back-wetted organic folds
            z += depth * (0.16 * sin(dPerp * 7.5) * cos(dAlong * 3.2) + 0.28 * (p.x * p.x + p.y * p.y));
        }
    }

    // 2. Individual corner lifts (TL, TR, BL, BR) with flexible sheet curve!
    float tl = max(0.0, 1.0 - uv.x) * max(0.0, 1.0 - uv.y);
    float tr = max(0.0, uv.x) * max(0.0, 1.0 - uv.y);
    float bl = max(0.0, 1.0 - uv.x) * max(0.0, uv.y);
    float br = max(0.0, uv.x) * max(0.0, uv.y);
    // Power 2.2 gives authentic bent-cardboard/Arches 300 gsm corner flex rather than flat tilting!
    z += cornerLift.x * pow(tl, 2.2) * 0.85
       + cornerLift.y * pow(tr, 2.2) * 0.85
       + cornerLift.z * pow(bl, 2.2) * 0.85
       + cornerLift.w * pow(br, 2.2) * 0.85;

    // 3. Natural back-wetted / free-sheet hammock sag & gentle ripples
    if (buckleFactor > 0.001) {
        float hammock = 0.38 * dot(p, p);
        float ripples = 0.045 * sin(uv.x * 12.566) * cos(uv.y * 6.283);
        z += buckleFactor * (hammock + ripples);
    }

    return z;
}
