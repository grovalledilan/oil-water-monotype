// Paper substrate & initial wetness compute kernels.
// Expects Types.metal.h to be prepended by ShaderLibrary.

static inline float hash21(float2 p, uint seed) {
    p = fract(p * float2(123.34, 456.21) + float(seed) * 0.00137);
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static inline float valueNoise(float2 p, uint seed) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);

    float a = hash21(i + float2(0.0, 0.0), seed);
    float b = hash21(i + float2(1.0, 0.0), seed);
    float c = hash21(i + float2(0.0, 1.0), seed);
    float d = hash21(i + float2(1.0, 1.0), seed);

    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fbmPaper(float2 p, uint seed) {
    float sum = 0.0;
    float amp = 0.52;
    float2x2 rot = float2x2(0.80, -0.60, 0.60, 0.80);
    for (int i = 0; i < 5; ++i) {
        sum += amp * valueNoise(p, seed + uint(i) * 19u);
        p = rot * p * 2.03 + float2(17.1, 31.7);
        amp *= 0.5;
    }
    return sum;
}

/// Generates realistic physical paper properties in physical millimeter space:
/// R: grain elevation [0..1]
/// G: local porosity / water absorption capacity [0..1]
/// B: sizing / flow friction [0..1]
/// A: fiber micro-anisotropy [0..1]
kernel void generatePaperSubstrate(
    texture2d<float, access::write> paperStaticTex [[texture(0)]],
    constant PaperGenUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    // Physical coordinates in millimeters ensure grain scales accurately from A5 to A1.
    float2 posMM = float2(gid) * u.mmPerTexel;
    float invFeature = 1.0 / max(u.featureSizeMM, 0.15);

    // Primary cold-press / rough felt tooth dimples.
    float primaryTooth = fbmPaper(posMM * invFeature * 1.15, u.seed);

    // Secondary pressed-cotton/cellulose fibers (slightly anisotropic weave).
    float2 fiberCoordA = float2(posMM.x * 2.6, posMM.y * 0.85) * invFeature;
    float2 fiberCoordB = float2(posMM.x * 0.9, posMM.y * 2.4) * invFeature;
    float fibers = 0.5 * valueNoise(fiberCoordA, u.seed + 101u)
                 + 0.5 * valueNoise(fiberCoordB, u.seed + 211u);

    // Fine micro-tooth for specular break-up.
    float microTooth = valueNoise(posMM * invFeature * 5.2, u.seed + 307u);

    // Large low-frequency paper sheet variation (subtle handmade feel).
    float macroSheet = fbmPaper(posMM * 0.035, u.seed + 409u);

    float rawHeight = 0.56 * primaryTooth + 0.24 * fibers + 0.12 * microTooth + 0.08 * macroSheet;
    float elevation = clamp(0.5 + (rawHeight - 0.5) * (0.45 + u.grainAmplitude * 1.15), 0.0, 1.0);

    // Valleys hold slightly higher capillary capacity than compressed fiber crests.
    float localPorosity = clamp(u.porosity * (0.85 + 0.30 * (1.0 - elevation)), 0.0, 1.0);

    // Friction combines base sizing, grain drag, and local peak height.
    float localFriction = clamp(
        u.surfaceFriction * u.dragMultiplier * (0.75 + 0.50 * elevation),
        0.02,
        1.0
    );

    paperStaticTex.write(float4(elevation, localPorosity, localFriction, fibers), gid);
}

/// Initializes the water field texture from the chosen sheet wetness preset.
/// R: free surface water film thickness
/// G: absorbed internal pore wetness (hydrophobic barrier)
/// B, A: water velocity (u, v)
kernel void initializeWaterField(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::write> waterFieldTex [[texture(1)]],
    constant PaperGenUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    float4 paper = paperStaticTex.read(gid);
    float2 posMM = float2(gid) * u.mmPerTexel;

    // Natural subtle variation so a wet sheet never looks artificially flat.
    float poolVar = 0.90 + 0.20 * fbmPaper(posMM * 0.045, u.seed + 613u);
    float valleyPool = 1.0 + (0.5 - paper.r) * 0.22 * u.grainAmplitude;

    float surfaceWater = clamp(u.initialSurfaceWater * poolVar * valleyPool, 0.0, 1.5);
    float internalWet = clamp(u.initialInternalWetness * (0.88 + 0.24 * paper.g), 0.0, 1.0);

    waterFieldTex.write(float4(surfaceWater, internalWet, 0.0, 0.0), gid);
}

/// Interactive Phase 1 brush to wet or mist localized channels on the sheet.
kernel void applyWaterBrush(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterIn [[texture(1)]],
    texture2d<float, access::write> waterOut [[texture(2)]],
    constant WaterBrushUniforms &b [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= b.gridSize.x || gid.y >= b.gridSize.y) {
        return;
    }

    float4 current = waterIn.read(gid);
    float2 uv = (float2(gid) + 0.5) / float2(b.gridSize);

    // Distance in aspect-corrected sheet coordinates.
    float aspect = float(b.gridSize.x) / float(b.gridSize.y);
    float2 delta = (uv - b.centerUV) * float2(aspect, 1.0);
    float dist = length(delta);

    if (dist > b.radiusUV) {
        waterOut.write(current, gid);
        return;
    }

    float falloff = smoothstep(b.radiusUV, 0.0, dist);
    falloff = falloff * falloff;

    if (b.isMist != 0u) {
        // Fine spray droplets pattern.
        float droplet = hash21(float2(gid) * 0.37, b.seed);
        falloff *= smoothstep(0.68, 0.96, droplet) * 1.4;
    }

    float4 paper = paperStaticTex.read(gid);
    float valleyBias = 0.85 + 0.30 * (1.0 - paper.r);

    float nextSurface = clamp(current.r + b.surfaceAmount * falloff * valleyBias, 0.0, 1.5);
    float nextInternal = clamp(
        current.g + b.internalAmount * falloff * max(b.porosity, 0.05),
        0.0,
        max(b.porosity, 0.0)
    );

    waterOut.write(float4(nextSurface, nextInternal, current.b, current.a), gid);
}
