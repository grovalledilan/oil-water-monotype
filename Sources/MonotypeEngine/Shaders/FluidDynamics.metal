// Multi-phase Oil-on-Water Monotype Fluid Dynamics (v3 — Museum-Grade Silk & Surge Physics)
// - `oil.r` tracks floating immiscible oil film thickness (0 = clear water void, 0.15 = gossamer silk veil, 1.0 = rich ink fold).
// - `mobileK.rgb` & `mobileS.rgb` store INTENSIVE Kubelka-Munk pigment color (never washes out during long surges!).
// - Realistic physical gravity surge speed (sweeps 300-600 px across Imperial/A1 sheets in ~0.8s on 60°-78° tilt!).
// - Isotropic 8-neighbor free-surface extrapolation + curl-noise fluid branching for authentic silk wings,
//   crisp petal contour rims, bubble voids, and pinpoint oil speckles.
// Expects Types.metal.h to be prepended by ShaderLibrary.

static inline float fdHash(float2 p, uint seed) {
    p = fract(p * float2(127.1, 311.7) + float(seed) * 0.00213);
    p += dot(p, p + 34.57);
    return fract(p.x * p.y);
}

static inline float fdNoise(float2 p, uint seed) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = fdHash(i, seed);
    float b = fdHash(i + float2(1.0, 0.0), seed);
    float c = fdHash(i + float2(0.0, 1.0), seed);
    float d = fdHash(i + float2(1.0, 1.0), seed);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static inline float fdFbm(float2 p, uint seed) {
    float sum = 0.0;
    float amp = 0.55;
    float2x2 rot = float2x2(0.8, -0.6, 0.6, 0.8);
    for (int i = 0; i < 4; ++i) {
        sum += amp * fdNoise(p, seed + uint(i) * 23u);
        p = rot * p * 2.05 + float2(11.3, 27.9);
        amp *= 0.5;
    }
    return sum;
}

/// Divergence-free 2D curl noise producing organic swirling silk filaments & pointed wave tongues.
static inline float2 curlNoise2D(float2 p, uint seed) {
    float e = 0.06;
    float nY1 = fdFbm(p + float2(0.0, e), seed);
    float nY0 = fdFbm(p - float2(0.0, e), seed);
    float nX1 = fdFbm(p + float2(e, 0.0), seed);
    float nX0 = fdFbm(p - float2(e, 0.0), seed);
    return float2((nY1 - nY0) / (2.0 * e), -(nX1 - nX0) / (2.0 * e));
}

static inline uint2 clampCoord(int2 c, uint2 size) {
    return uint2(
        uint(clamp(c.x, 0, int(size.x) - 1)),
        uint(clamp(c.y, 0, int(size.y) - 1))
    );
}

/// Isotropic 8-neighbor Sobel gradient (zero 90° cardinal artifacts).
static inline float2 isotropicGradR(texture2d<float, access::read> tex, int2 c, uint2 size) {
    float tl = tex.read(clampCoord(c + int2(-1, -1), size)).r;
    float t  = tex.read(clampCoord(c + int2( 0, -1), size)).r;
    float tr = tex.read(clampCoord(c + int2( 1, -1), size)).r;
    float l  = tex.read(clampCoord(c + int2(-1,  0), size)).r;
    float r  = tex.read(clampCoord(c + int2( 1,  0), size)).r;
    float bl = tex.read(clampCoord(c + int2(-1,  1), size)).r;
    float b  = tex.read(clampCoord(c + int2( 0,  1), size)).r;
    float br = tex.read(clampCoord(c + int2( 1,  1), size)).r;

    float gx = ((tr + 2.0 * r + br) - (tl + 2.0 * l + bl)) * 0.125;
    float gy = ((bl + 2.0 * b + br) - (tl + 2.0 * t + tr)) * 0.125;
    return float2(gx, gy);
}

/// Isotropic 8-neighbor velocity smoothing & wet-frontier extrapolation.
static inline void sampleIsotropicNeighborhood(
    texture2d<float, access::read> tex,
    int2 c,
    uint2 size,
    thread float &outMaxH,
    thread float2 &outWeightedVel,
    thread float2 &outAvgVel
) {
    const int2 offsets[8] = {
        int2(-1,  0), int2( 1,  0), int2( 0, -1), int2( 0,  1),
        int2(-1, -1), int2( 1, -1), int2(-1,  1), int2( 1,  1)
    };
    const float weights[8] = {
        1.0, 1.0, 1.0, 1.0,
        0.7071, 0.7071, 0.7071, 0.7071
    };

    float maxH = 0.0;
    float sumH = 0.0;
    float2 sumVelH = float2(0.0);
    float2 sumVel = float2(0.0);
    float sumW = 0.0;

    for (int i = 0; i < 8; ++i) {
        float4 s = tex.read(clampCoord(c + offsets[i], size));
        float w = weights[i];
        maxH = max(maxH, s.r);
        sumH += s.r * w;
        sumVelH += s.ba * (s.r * w);
        sumVel += s.ba * w;
        sumW += w;
    }

    outMaxH = maxH;
    outWeightedVel = (sumH > 1e-5) ? (sumVelH / sumH) : float2(0.0);
    outAvgVel = sumVel / sumW;
}

static inline void sampleMinMax4(
    texture2d<float, access::read> tex,
    float2 sampleCoordPx,
    uint2 gridSize,
    thread float4 &outMin,
    thread float4 &outMax
) {
    int2 base = int2(floor(sampleCoordPx - 0.5));
    float4 v00 = tex.read(clampCoord(base + int2(0, 0), gridSize));
    float4 v10 = tex.read(clampCoord(base + int2(1, 0), gridSize));
    float4 v01 = tex.read(clampCoord(base + int2(0, 1), gridSize));
    float4 v11 = tex.read(clampCoord(base + int2(1, 1), gridSize));
    outMin = min(min(v00, v10), min(v01, v11));
    outMax = max(max(v00, v10), max(v01, v11));
}

/// Continuous Press-and-Hold Emulsion Pour & Tissue Blot Kernel.
/// Pours clear carrier water + immiscible floating oil film (structured into sharp silk ribbons,
/// bubble voids & pinpoint speckles that do NOT average out during hold!).
kernel void applyContinuousPour(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterIn [[texture(1)]],
    texture2d<float, access::write> waterOut [[texture(2)]],
    texture2d<float, access::read> oilIn [[texture(3)]],
    texture2d<float, access::write> oilOut [[texture(4)]],
    texture2d<float, access::read> mobileKIn [[texture(5)]],
    texture2d<float, access::write> mobileKOut [[texture(6)]],
    texture2d<float, access::read> mobileSIn [[texture(7)]],
    texture2d<float, access::write> mobileSOut [[texture(8)]],
    constant PourUniforms &p [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= p.gridSize.x || gid.y >= p.gridSize.y) {
        return;
    }

    float4 water = waterIn.read(gid);
    float4 oil = oilIn.read(gid);
    float4 mK = mobileKIn.read(gid);
    float4 mS = mobileSIn.read(gid);

    float2 uv = (float2(gid) + 0.5) / float2(p.gridSize);
    float aspect = float(p.gridSize.x) / float(p.gridSize.y);
    float2 delta = (uv - p.centerUV) * float2(aspect, 1.0);
    float dist = length(delta);

    // Asymmetric multi-lobe organic shape (slow phase so ribs stay razor-sharp while holding!).
    float2 shapeCoord = delta * (1.8 / max(p.radiusUV, 0.01));
    float2 organicWarp = float2(
        fdFbm(shapeCoord + float2(1.7, 9.2), p.seed & 0xFFu) - 0.5,
        fdFbm(shapeCoord + float2(8.3, 2.8), (p.seed & 0xFFu) + 43u) - 0.5
    ) * (p.radiusUV * 0.95);
    float warpedDist = length(delta + organicWarp);

    float influenceRadius = p.radiusUV * 2.1;
    if (warpedDist > influenceRadius && dist > influenceRadius) {
        waterOut.write(water, gid);
        oilOut.write(oil, gid);
        mobileKOut.write(mK, gid);
        mobileSOut.write(mS, gid);
        return;
    }

    float4 paper = paperStaticTex.read(gid);
    float2 radialDir = (dist > 1e-5) ? (delta / dist) : float2(0.0);

    // Smooth dome of incoming liquid (grows outward organically under hydrostatic head + curl swirl!).
    float dome = smoothstep(p.radiusUV * 1.15, 0.0, warpedDist);
    float coreMask = dome * dome;

    float2 swirlVec = curlNoise2D(uv * 11.0, (p.seed & 0xFFu) + 71u);
    float outwardRing = smoothstep(p.radiusUV * 1.85, p.radiusUV * 0.08, warpedDist) * smoothstep(0.0, p.radiusUV * 0.25, dist);
    float2 pourVel = (radialDir * 1.0 + swirlVec * 0.65) * (p.radialPush * 1.45 * outwardRing)
                   + p.pointerVelocity * coreMask * 0.65;

    if (p.mode == 0u) {
        // MODE 0: Authentic Cup Emulsion Pour (Clear carrier water + immiscible floating oil membrane!)
        float waterDome = smoothstep(p.radiusUV * 1.42, 0.0, warpedDist);
        waterDome = waterDome * waterDome;

        float addedWater = p.waterFlux * waterDome * (0.90 + 0.20 * (1.0 - paper.r));
        water.r = min(water.r + addedWater, 3.2);
        // Keep front paper dry enough to imprint cleanly!
        water.g = min(water.g + addedWater * 0.04 * p.porosity, p.porosity * 0.45);
        water.ba += pourVel;

        // Coherent high-contrast floating oil-on-water membrane (NEVER saturates into a flat pancake!).
        // Where oilPattern == 0, pure clear water enters and keeps crisp white gaps & bubble pockets alive!
        uint baseSeed = (p.seed & 0x3Fu) + 17u;
        float2 pxPos = float2(gid) * 0.032;
        float wX = fdFbm(pxPos + float2(1.9, 4.3), baseSeed + 101u) - 0.5;
        float wY = fdFbm(pxPos + float2(-3.2, 7.1), baseSeed + 197u) - 0.5;
        float2 warped = pxPos + float2(wX, wY) * 3.8;

        float oilTarget = 0.0;
        float waterGapClear = 0.0;
        if (p.emulsionStyle == 0u) {
            // "Вуаль / Шёлк" (Oil -> Water): high-contrast dark velvet ribbons + gossamer wisps
            // + crisp pure-white water gaps + pinpoint mineral droplet speckles!
            float ringPhase = warped.x * 4.6 + warped.y * 3.4 - p.holdDuration * 0.45;
            float s1 = sin(ringPhase);
            float s2 = sin(ringPhase * 2.9 + wY * 5.8);
            float boldRibbon = smoothstep(0.42, 0.90, s1) * 1.95;
            float fineSilk = smoothstep(0.62, 0.95, s2) * 1.15;
            float wisp = smoothstep(0.54, 0.84, fdFbm(warped * 1.45, baseSeed + 311u)) * 0.22;
            // Pinpoint dark oil micro-speckles ("пыльца" from macro_1 & macro_2!)
            float speck = smoothstep(0.968, 0.994, fdHash(floor(float2(gid) * 0.60), p.seed + 419u)) * 2.35;
            oilTarget = clamp(boldRibbon + fineSilk + wisp + speck, 0.0, 2.35);
            // Clear water pockets between silk bands stay crisp snow-white!
            waterGapClear = smoothstep(0.18, -0.30, s1) * smoothstep(0.28, 0.0, oilTarget);
        } else {
            // "Пузырьки / Кружево" (Water -> Oil): crisp white water/air bubbles punched cleanly into dark oil!
            float2 cellP = warped * 2.5;
            float b1 = fdNoise(cellP, baseSeed + 251u);
            float b2 = fdNoise(cellP * 2.8, baseSeed + 389u);
            float skin = smoothstep(0.50, 0.66, b1) * smoothstep(0.32, 0.48, b2) * 1.75;
            float ringFoam = smoothstep(0.38, 0.45, b2) * smoothstep(0.56, 0.46, b2) * 1.35;
            float microDrops = smoothstep(0.948, 0.990, fdHash(floor(float2(gid) * 0.55), p.seed + 521u)) * 1.95;
            oilTarget = clamp(skin + ringFoam + microDrops, 0.0, 2.1);
            waterGapClear = smoothstep(0.46, 0.24, b1);
        }

        float concScale = mix(0.42, 1.45, clamp(p.oilConcentration, 0.0, 1.0));
        float desiredOil = oilTarget * concScale * (0.45 + 0.55 * coreMask);

        if (waterGapClear > 0.05 && coreMask > 0.05) {
            // Clear water portion of the cup emulsion gently parts floating oil into crisp marbled voids!
            oil.r *= exp(-waterGapClear * coreMask * p.waterFlux * 1.4);
        }

        if (desiredOil > 0.01 && coreMask > 0.01) {
            float prevOil = oil.r;
            // Approach marbled target film thickness smoothly instead of saturating to a flat solid slab!
            float injectRate = clamp(p.oilFlux * coreMask * 2.4, 0.0, 0.65);
            float nextOil = (desiredOil > prevOil)
                ? mix(prevOil, desiredOil, injectRate)
                : mix(prevOil, max(prevOil * 0.96, desiredOil), injectRate * 0.35);
            float addedWeight = max(nextOil - prevOil, 0.0) + injectRate * desiredOil * 0.25;
            float blend = clamp(addedWeight / max(nextOil + 0.05, 0.05), 0.0, 1.0);

            oil.r = min(nextOil, 2.4);
            oil.g = mix(oil.g, p.pigmentS.a, blend);
            oil.ba += pourVel * 0.95;

            mK.rgb = (prevOil > 1e-3) ? mix(mK.rgb, p.pigmentK.rgb, blend) : p.pigmentK.rgb;
            mS.rgb = (prevOil > 1e-3) ? mix(mS.rgb, p.pigmentS.rgb, blend) : p.pigmentS.rgb;
            mS.a = (prevOil > 1e-3) ? mix(mS.a, p.pigmentK.a, blend) : p.pigmentK.a;
        }
    } else if (p.mode == 1u) {
        // MODE 1: Additional clear water pour (swells pool & pushes floating oil ribbons into wispy arcs!)
        float addedWater = p.waterFlux * coreMask * (0.90 + 0.20 * (1.0 - paper.r));
        water.r = min(water.r + addedWater, 3.2);
        water.g = min(water.g + addedWater * 0.18 * p.porosity, p.porosity);
        water.ba += pourVel * 1.45;
        oil.ba += pourVel * 1.35 * smoothstep(0.01, 0.10, oil.r);
    } else if (p.mode == 2u) {
        // MODE 2: Soft Tissue Paper Blot / Roll ("Салфетка")
        float blotMask = smoothstep(p.radiusUV * 1.45, 0.0, dist);
        blotMask = blotMask * blotMask;
        float waterAbsorb = exp(-blotMask * 20.0 * max(p.waterFlux, 0.12));
        water.r *= waterAbsorb;
        water.ba *= (1.0 - blotMask * 0.92);
        oil.ba *= (1.0 - blotMask * 0.92);
        float oilLift = clamp(blotMask * 0.28 * max(p.waterFlux, 0.12), 0.0, 0.40);
        oil.r *= (1.0 - oilLift);
    }

    waterOut.write(water, gid);
    oilOut.write(oil, gid);
    mobileKOut.write(mK, gid);
    mobileSOut.write(mS, gid);
}

/// High-Energy Isotropic 8-Neighbor Velocity Solver:
/// Realistic rapid water surges on steep critical tilts (up to 78°), curving 3D paper bends/creases,
/// hydrostatic puddle growth while held, curl-noise silk branching, and oil-on-water aquaplaning.
kernel void stepWaterAndOilForces(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterIn [[texture(1)]],
    texture2d<float, access::write> waterOut [[texture(2)]],
    texture2d<float, access::read> oilIn [[texture(3)]],
    texture2d<float, access::write> oilOut [[texture(4)]],
    texture2d<float, access::read> depositKIn [[texture(5)]],
    constant FluidStepUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    int2 c = int2(gid);
    float4 paperC = paperStaticTex.read(gid);
    float2 gradGrain = isotropicGradR(paperStaticTex, c, u.gridSize);

    float4 wC = waterIn.read(gid);
    float4 oC = oilIn.read(gid);

    float maxNeighborW;
    float2 extrapVW, avgVW;
    sampleIsotropicNeighborhood(waterIn, c, u.gridSize, maxNeighborW, extrapVW, avgVW);

    float maxNeighborO;
    float2 extrapVO, avgVO;
    sampleIsotropicNeighborhood(oilIn, c, u.gridSize, maxNeighborO, extrapVO, avgVO);

    float2 gradWater = isotropicGradR(waterIn, c, u.gridSize);
    float2 gradOil = isotropicGradR(oilIn, c, u.gridSize);

    // Smooth analytic 3D sheet bend / light crease / corner-lift slope (-grad z_sheet).
    float2 uv = (float2(gid) + 0.5) / float2(u.gridSize);
    float eps = 0.008;
    float zL = evaluateSheetHeight(uv - float2(eps, 0.0), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zR = evaluateSheetHeight(uv + float2(eps, 0.0), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zD = evaluateSheetHeight(uv - float2(0.0, eps), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zU = evaluateSheetHeight(uv + float2(0.0, eps), u.creaseParams, u.cornerLift, u.buckleFactor);
    float2 sheetSlope = float2(zR - zL, zU - zD) / (2.0 * eps);

    float invScale = clamp(0.28 / max(u.mmPerTexel, 0.06), 0.45, 2.0);

    // REALISTIC PHYSICAL GRAVITY ACCELERATION:
    // On a steep 60°-78° lift, a water wave surges ~300-600 px across the sheet in ~0.8 seconds!
    float2 gravAccel = (u.gravity2D * 2250.0 + u.shakeImpulse * 3600.0 - sheetSlope * 920.0) * invScale;

    // Divergence-free curl turbulence bends rushing waves into authentic sweeping orchid wings & silk folds!
    float2 curlField = curlNoise2D(uv * 5.8 + float2(u.time * 0.06, -u.time * 0.04), u.seed + 613u);
    float2 fineCurl  = curlNoise2D(uv * 15.0 + float2(-u.time * 0.12, u.time * 0.09), u.seed + 827u);

    // --- 1. CARRIER WATER VELOCITY ---
    float2 vW = wC.ba;
    float hw = wC.r;
    float wint = wC.g;

    if (hw > 1e-4) {
        // Balanced thin-film hydraulics: thick centers surge ahead (~1.25x) into dramatic pointed wings
        // while thin margins flow briskly (~0.42x) and curl gracefully behind without stalling!
        float depthMobility = mix(0.42, 1.28, smoothstep(0.04, 0.58, hw));

        // Hydrostatic expansion head makes held puddles swell briskly & organically outward.
        float2 pressureAccel = -(gradWater * 1350.0 + gradOil * 220.0) * invScale;

        float2 grainAccel = -gradGrain * (95.0 * u.grainAmplitude) * smoothstep(0.85, 0.02, hw);

        // Divergence-free curl branching splits advancing waves into organic petals & silk swirls!
        float gravMag = length(gravAccel);
        float2 organicBranch = curlField * (240.0 + gravMag * 0.56) * (0.35 + 0.65 * smoothstep(0.05, 0.55, hw))
                             + fineCurl * (75.0 + length(vW) * 0.32);

        vW += (gravAccel * depthMobility + pressureAccel + grainAccel + organicBranch) * u.dt;

        float waterDrag = mix(0.55, 2.2, paperC.b) * mix(1.65, 0.26, smoothstep(0.04, 0.55, hw));
        vW *= exp(-waterDrag * u.dt);

        vW = mix(vW, avgVW, clamp(8.5 * u.dt, 0.0, 0.22));
    } else if (maxNeighborW > 1e-4) {
        float frontMobility = mix(0.45, 1.05, smoothstep(0.03, 0.45, maxNeighborW));
        float2 frontCurl = curlField * (180.0 + length(gravAccel) * 0.42) * frontMobility;
        vW = extrapVW * (0.86 + 0.12 * smoothstep(0.03, 0.45, maxNeighborW))
           + (gravAccel * 0.92 * frontMobility - gradWater * 1050.0 * invScale + frontCurl) * u.dt;
    } else {
        vW = float2(0.0);
    }

    // --- 2. FLOATING IMMISCIBLE OIL MEMBRANE VELOCITY ---
    float2 vO = oC.ba;
    float ho = oC.r;
    float looseness = oC.g;

    if (ho > 1e-4) {
        float waterRide = smoothstep(0.02, 0.20, hw);

        // Delicate Marangoni surface glide + cohesive oil-water segregation.
        float2 marangoni = -gradOil * (160.0 * u.marangoniStrength * u.surfaceTensionScale * looseness) * waterRide * invScale;
        float rimBand = smoothstep(0.02, 0.14, ho) * smoothstep(0.80, 0.18, ho);
        float2 cohesion = gradOil * (95.0 * u.cohesionStrength * (1.05 - 0.45 * looseness) * rimBand) * waterRide * invScale;

        // Fine silk-ribbon shear curls inside the floating oil skin!
        float2 silkShear = fineCurl * (65.0 + length(vW) * 0.32) * waterRide;

        float2 oilAccel = gravAccel * (0.14 + 0.86 * waterRide)
                        - gradWater * (280.0 * waterRide * invScale)
                        + marangoni
                        + cohesion
                        + silkShear;

        vO += oilAccel * u.dt;

        // Floating oil membrane surfs smoothly on top of the clear carrier water wave!
        vO = mix(vO, vW * (0.94 + 0.10 * looseness), clamp(waterRide * 22.0 * u.dt, 0.0, 0.88));

        // When water recedes, oil locks swiftly onto paper fibers.
        float dryStopDrag = mix(20.0, 0.75, waterRide) * (0.55 + 0.75 * paperC.b);
        vO *= exp(-(dryStopDrag + u.baseOilViscosity * 1.8) * u.dt);

        vO = mix(vO, avgVO, clamp(8.0 * u.dt, 0.0, 0.22));
    } else if (maxNeighborO > 1e-4) {
        float localWaterRide = smoothstep(0.02, 0.18, max(hw, maxNeighborW));
        vO = mix(extrapVO * 0.96, vW, 0.55 * localWaterRide);
    } else {
        vO = float2(0.0);
    }

    // Strictly below 1.0 texel/substep so the 1-pixel free-surface frontier NEVER clips waves into a flat wall!
    // Paired with 6 substeps/frame -> up to 5.7 texels/frame (~340-680 px/sec) with 100% organic pointed tongues!
    float maxSpeed = 0.95 / max(u.dt, 1e-4);
    float sW = length(vW);
    if (sW > maxSpeed) { vW *= (maxSpeed / sW); }
    float sO = length(vO);
    if (sO > maxSpeed) { vO *= (maxSpeed / sO); }

    waterOut.write(float4(wC.r, wC.g, vW.x, vW.y), gid);
    oilOut.write(float4(oC.r, oC.g, vO.x, vO.y), gid);
}

/// Pass 2A: Forward Semi-Lagrangian Prediction (phi_hat(x) = sample(x - v * dt)).
kernel void advectPredict(
    texture2d<float, access::sample> waterIn [[texture(0)]],
    texture2d<float, access::write> waterHat [[texture(1)]],
    texture2d<float, access::sample> oilIn [[texture(2)]],
    texture2d<float, access::write> oilHat [[texture(3)]],
    texture2d<float, access::sample> mobileKIn [[texture(4)]],
    texture2d<float, access::write> mobileKHat [[texture(5)]],
    texture2d<float, access::sample> mobileSIn [[texture(6)]],
    texture2d<float, access::write> mobileSHat [[texture(7)]],
    constant FluidStepUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    constexpr sampler linZero(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 invSize = 1.0 / float2(u.gridSize);
    float2 uv = (float2(gid) + 0.5) * invSize;

    float4 wC = waterIn.read(gid);
    float4 oC = oilIn.read(gid);

    float2 backUV_W = uv - wC.ba * u.dt * invSize;
    float4 wSample = waterIn.sample(linZero, backUV_W);
    waterHat.write(float4(max(0.0, wSample.r), wC.g, wSample.b, wSample.a), gid);

    float2 backUV_O = uv - oC.ba * u.dt * invSize;
    float4 oSample = oilIn.sample(linZero, backUV_O);
    float4 kSample = mobileKIn.sample(linZero, backUV_O);
    float4 sSample = mobileSIn.sample(linZero, backUV_O);

    oilHat.write(max(float4(0.0, 0.0, -1e5, -1e5), oSample), gid);
    mobileKHat.write(max(float4(0.0), kSample), gid);
    mobileSHat.write(max(float4(0.0), sSample), gid);
}

/// Pass 2B: Sharp Bounded MacCormack Correction + Intensive Pigment Transport (ZERO color wash-out!)
/// + Crisp Meniscus Petal Rim Contour + Layered Translucent Dry-Paper Imprinting.
kernel void advectCorrectAndDeposit(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterOrig [[texture(1)]],
    texture2d<float, access::sample> waterHat [[texture(2)]],
    texture2d<float, access::write> waterOut [[texture(3)]],
    texture2d<float, access::read> oilOrig [[texture(4)]],
    texture2d<float, access::sample> oilHat [[texture(5)]],
    texture2d<float, access::write> oilOut [[texture(6)]],
    texture2d<float, access::read> mobileKOrig [[texture(7)]],
    texture2d<float, access::sample> mobileKHat [[texture(8)]],
    texture2d<float, access::write> mobileKOut [[texture(9)]],
    texture2d<float, access::read> mobileSOrig [[texture(10)]],
    texture2d<float, access::sample> mobileSHat [[texture(11)]],
    texture2d<float, access::write> mobileSOut [[texture(12)]],
    texture2d<float, access::read> depositKIn [[texture(13)]],
    texture2d<float, access::write> depositKOut [[texture(14)]],
    texture2d<float, access::read> depositSIn [[texture(15)]],
    texture2d<float, access::write> depositSOut [[texture(16)]],
    constant FluidStepUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    constexpr sampler linZero(coord::normalized, address::clamp_to_zero, filter::linear);
    float2 invSize = 1.0 / float2(u.gridSize);
    float2 uv = (float2(gid) + 0.5) * invSize;
    int2 c = int2(gid);

    float4 paper = paperStaticTex.read(gid);

    // --- 1. SHARP MACCORMACK WATER ADVECTION ---
    float4 wOld = waterOrig.read(gid);
    float4 wHatC = waterHat.read(gid);
    float2 fwdUV_W = uv + wOld.ba * u.dt * invSize;
    float4 wRev = waterHat.sample(linZero, fwdUV_W);

    float4 wMin, wMax;
    float2 backPx_W = (float2(gid) + 0.5) - wOld.ba * u.dt;
    sampleMinMax4(waterOrig, backPx_W, u.gridSize, wMin, wMax);

    float nextHW = clamp(wHatC.r + 0.5 * (wOld.r - wRev.r), wMin.r, wMax.r);
    float2 nextVW = clamp(wHatC.ba + 0.5 * (wOld.ba - wRev.ba), wMin.ba, wMax.ba);

    // --- 2. RAZOR-SHARP MACCORMACK OIL FILM & INTENSIVE PIGMENT ADVECTION ---
    float4 oOld = oilOrig.read(gid);
    float4 oHatC = oilHat.read(gid);
    float4 kOld = mobileKOrig.read(gid);
    float4 kHatC = mobileKHat.read(gid);
    float4 sOld = mobileSOrig.read(gid);
    float4 sHatC = mobileSHat.read(gid);

    float2 fwdUV_O = uv + oOld.ba * u.dt * invSize;
    float4 oRev = oilHat.sample(linZero, fwdUV_O);
    float4 kRev = mobileKHat.sample(linZero, fwdUV_O);
    float4 sRev = mobileSHat.sample(linZero, fwdUV_O);

    float2 backPx_O = (float2(gid) + 0.5) - oOld.ba * u.dt;
    float4 oMin, oMax, kMin, kMax, sMin, sMax;
    sampleMinMax4(oilOrig, backPx_O, u.gridSize, oMin, oMax);
    sampleMinMax4(mobileKOrig, backPx_O, u.gridSize, kMin, kMax);
    sampleMinMax4(mobileSOrig, backPx_O, u.gridSize, sMin, sMax);

    // Gentle stretch thinning on oil film thickness ONLY (mobileK/S intensive color NEVER washes out!).
    float divO = 0.5 * ((oilOrig.read(clampCoord(c + int2(1, 0), u.gridSize)).b
                       - oilOrig.read(clampCoord(c + int2(-1, 0), u.gridSize)).b)
                      + (oilOrig.read(clampCoord(c + int2(0, 1), u.gridSize)).a
                       - oilOrig.read(clampCoord(c + int2(0, -1), u.gridSize)).a));
    float stretchThinO = clamp(1.0 - max(divO, 0.0) * u.dt * 0.08, 0.96, 1.0);

    float nextHO = clamp(oHatC.r + 0.5 * (oOld.r - oRev.r), oMin.r, oMax.r) * stretchThinO;
    float nextLoose = clamp(oHatC.g + 0.5 * (oOld.g - oRev.g), oMin.g, oMax.g);
    float2 nextVO = clamp(oHatC.ba + 0.5 * (oOld.ba - oRev.ba), oMin.ba, oMax.ba);

    // Pure intensive pigment color stays saturated & vivid across 500+ px of travel!
    float4 nextMK = clamp(kHatC + 0.5 * (kOld - kRev), kMin, kMax);
    float4 nextMS = clamp(sHatC + 0.5 * (sOld - sRev), sMin, sMax);
    nextMS.a = clamp(sHatC.a, 0.0, 1.0);

    // --- 3. CAPILLARY ABSORPTION, WATER DRAIN & EVAPORATION ---
    float edgeDist = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
    float edgeDryBoost = 1.0 + smoothstep(0.12, 0.0, edgeDist) * clamp(u.mmPerTexel * 1.2, 0.15, 0.75);

    float nextWInt = wOld.g;
    if (nextHW > 1e-4 && paper.g > 0.005) {
        float poreRoom = max(0.0, paper.g - nextWInt);
        float soak = min(nextHW, poreRoom) * (0.10 * paper.g) * u.dt;
        nextHW = max(0.0, nextHW - soak);
        nextWInt = min(paper.g, nextWInt + soak * 1.15);
    }

    if (u.drainFactor > 0.001) {
        nextHW *= exp(-u.drainFactor * 4.2 * u.dt);
    }

    float waterEvap = 0.006 * u.waterEvapRate * u.fastDryBoost * edgeDryBoost * u.dt;
    nextHW = max(0.0, nextHW - waterEvap);
    if (nextHW < 0.012) {
        nextWInt = max(0.0, nextWInt - waterEvap * 0.45);
    }

    if (nextHO > 1e-4) {
        float evap = 0.010 * u.solventEvapRate * u.fastDryBoost * edgeDryBoost * u.dt;
        nextLoose = max(0.12, nextLoose - evap);
    }

    // --- 4. CRISP SILK & PETAL-CONTOUR IMPRINTING ON DRY PAPER ("ОТПЕЧАТОК ПОТОКА") ---
    float4 depK = depositKIn.read(gid);
    float4 depS = depositSIn.read(gid);

    if (nextHO > 1e-4) {
        float frontReceptive = 1.0 - smoothstep(0.28, 0.78, nextWInt);

        // Strong meniscus contour boost right along every advancing wave edge & dark silk fold!
        float oilEdgeGrad = length(isotropicGradR(oilOrig, c, u.gridSize));
        float waterEdgeGrad = length(isotropicGradR(waterOrig, c, u.gridSize));
        float meniscusContour = 1.0 + clamp(oilEdgeGrad * 11.0 + waterEdgeGrad * 5.5, 0.0, 4.5);

        float speed = length(nextVO);
        float waveImprint = frontReceptive * (0.26 + 0.85 * paper.g)
                          * (0.20 + 0.80 * smoothstep(8.0, 130.0, speed))
                          * meniscusContour;

        float waterGone = 1.0 - smoothstep(0.015, 0.14, nextHW);
        float dryLock = waterGone * (0.95 + 1.85 * paper.g);

        float valleyTrap = 0.35 + 1.25 * (1.0 - paper.r) * (0.3 + u.grainAmplitude);
        float sediment = nextMS.a * valleyTrap * 0.15;

        float landing = (u.drainFactor > 0.01 || u.fastDryBoost > 1.5)
                      ? smoothstep(0.30, 0.01, nextHW) * (1.0 * u.drainFactor + 0.55 * (u.fastDryBoost - 1.0))
                      : 0.0;

        float depositFrac = clamp((waveImprint + dryLock + sediment + landing) * u.dt, 0.0, 0.32);

        if (depositFrac > 1e-5) {
            // Deposited optical depth preserves full rich velvet contrast on dark veins & airy wisps on thin wings!
            float depositedOil = nextHO * depositFrac * 0.92;
            depK.rgb = min(depK.rgb + nextMK.rgb * depositedOil, float3(5.6));
            depS.rgb = min(depS.rgb + nextMS.rgb * depositedOil, float3(5.6));

            float soakStrength = (1.0 - u.oilBarrier) * waterGone * depositedOil;
            depK.a = min(depK.a + soakStrength * 1.4, 1.0);

            nextHO *= (1.0 - depositFrac * 0.52);
        }
    }

    if (nextHO < 1e-4) {
        nextHO = 0.0;
        nextLoose = 0.0;
        nextVO = float2(0.0);
        nextMK = float4(0.0);
        nextMS = float4(0.0);
    }

    waterOut.write(float4(min(nextHW, 3.2), clamp(nextWInt, 0.0, 1.0), nextVW.x, nextVW.y), gid);
    oilOut.write(float4(min(nextHO, 2.4), nextLoose, nextVO.x, nextVO.y), gid);
    mobileKOut.write(nextMK, gid);
    mobileSOut.write(nextMS, gid);
    depositKOut.write(depK, gid);
    depositSOut.write(depS, gid);
}
