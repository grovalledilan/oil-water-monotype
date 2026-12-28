// Multi-phase oil-water-pigment fluid dynamics compute kernels.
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

static inline uint2 clampCoord(int2 c, uint2 size) {
    return uint2(
        uint(clamp(c.x, 0, int(size.x) - 1)),
        uint(clamp(c.y, 0, int(size.y) - 1))
    );
}

/// Continuous press-and-hold pouring kernel.
/// Runs every frame while pointer/finger is held down (even completely stationary!):
/// - Mode 0 (oilWaterMix): pours BOTH water + oil+solvent+pigment together with radial impingement
///   momentum and organic marbling lobes, causing the puddle to physically grow outward in real time.
/// - Mode 1 (pureWater): pours additional pure water puddle/channel.
/// - Mode 2 (waterMist): mists fine water droplets.
/// - Mode 3 (solventDrop): injects pure volatile solvent (Marangoni crater / lace bloom).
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

    // Affected radius slightly wider than nozzle core to impart smooth radial outflow ring.
    float influenceRadius = p.radiusUV * 2.1;
    if (dist > influenceRadius) {
        waterOut.write(water, gid);
        oilOut.write(oil, gid);
        mobileKOut.write(mK, gid);
        mobileSOut.write(mS, gid);
        return;
    }

    float4 paper = paperStaticTex.read(gid);
    float2 radialDir = (dist > 1e-5) ? (delta / dist) : float2(0.0);
    float angle = atan2(delta.y, delta.x);

    // Organic radial modulation breaks artificial geometric circles into real fluid lobes.
    float lobeNoise = fdNoise(float2(cos(angle) * 2.2, sin(angle) * 2.2) + float2(p.holdDuration * 0.7), p.seed + 13u);
    float fineNoise = fdNoise(float2(gid) * 0.09 + float2(p.holdDuration * 1.4, -p.holdDuration * 0.9), p.seed + 59u);
    float organicRadius = p.radiusUV * (0.82 + 0.36 * lobeNoise);

    float coreMask = smoothstep(organicRadius, 0.0, dist);
    coreMask = coreMask * coreMask;

    // Ring profile peaking near the nozzle edge to push newly poured fluid radially outward.
    float ringPos = dist / max(organicRadius, 1e-4);
    float ringPushMask = exp(-pow((ringPos - 0.65) * 1.85, 2.0)) * smoothstep(2.1, 0.25, ringPos);

    // Subtle swirl/irregularity in impingement velocity.
    float2 tangentDir = float2(-radialDir.y, radialDir.x);
    float swirl = (fineNoise - 0.5) * 0.38;
    float2 pourImpulse = (radialDir + tangentDir * swirl) * p.radialPush * ringPushMask
                       + p.pointerVelocity * coreMask * 0.45;

    if (p.mode == 0u) {
        // MODE 0: Primary Oil-in-Water Emulsion Pour (Water + Thinned Oil together!).
        // Water forms the expanding carrier puddle; oil film floats on top as silky veils OR discrete bubbles.
        float waterMask = smoothstep(organicRadius * 1.32, 0.0, dist);
        waterMask = waterMask * waterMask;

        float addedWater = p.waterFlux * waterMask * (0.86 + 0.28 * (1.0 - paper.r));
        water.r = min(water.r + addedWater, 3.5);
        // Very slow front pore soak under fresh emulsion so rolling oil still imprints crisply onto paper fibers!
        water.g = min(water.g + addedWater * 0.14 * p.porosity, p.porosity);
        water.ba += pourImpulse * (0.92 + 0.35 * waterMask);

        float oilPattern = 1.0;
        if (p.emulsionStyle == 0u) {
            // "Масло -> в воду": smooth silky floating veil with delicate organic striations & ribbons.
            float ribbonA = sin(angle * 3.0 + ringPos * 4.8 - p.holdDuration * 2.2 + fineNoise * 4.5);
            float ribbonB = fdNoise(float2(gid) * 0.045 + float2(p.holdDuration * 0.6), p.seed + 137u);
            oilPattern = mix(0.28, 1.35, clamp(0.5 + 0.35 * ribbonA + 0.35 * (ribbonB - 0.5), 0.0, 1.0));
        } else {
            // "Вода -> в масло": buoyant oil droplets, rings, and lace bubbles floating on the puddle!
            float cellScale = 0.13;
            float2 cellP = float2(gid) * cellScale + float2(cos(angle), sin(angle)) * (p.holdDuration * 0.8);
            float bubbleField = fdNoise(cellP, p.seed + 251u);
            float microBubble = fdNoise(cellP * 2.3, p.seed + 389u);
            float dropletCore = smoothstep(0.54, 0.82, bubbleField);
            float ringBubble = smoothstep(0.42, 0.52, microBubble) * smoothstep(0.68, 0.54, microBubble) * 1.4;
            oilPattern = clamp(dropletCore * 1.55 + ringBubble * 1.1, 0.0, 1.75);
        }

        float oilMask = coreMask * oilPattern;
        float addedOil = p.oilFlux * oilMask;

        if (addedOil > 1e-5) {
            float prevOil = oil.r;
            float nextOil = min(prevOil + addedOil, 3.2);
            float prevSolventMass = prevOil * oil.g;
            float addedSolventMass = addedOil * p.pigmentS.a;

            oil.r = nextOil;
            oil.g = clamp((prevSolventMass + addedSolventMass) / max(nextOil, 1e-5), 0.04, 0.99);
            oil.ba += pourImpulse * (0.78 + 0.42 * p.pigmentS.a);

            // Pigment concentration scales cleanly from delicate translucent veil to bold dark print.
            float concScale = mix(0.48, 1.85, clamp(p.oilConcentration, 0.0, 1.0));
            float pigmentStrength = addedOil * concScale;
            mK.rgb = min(mK.rgb + p.pigmentK.rgb * pigmentStrength, float3(15.0));
            mS.rgb = min(mS.rgb + p.pigmentS.rgb * pigmentStrength, float3(15.0));

            float totalMassBefore = mK.r + mK.g + mK.b + mS.r + mS.g + mS.b + 1e-4;
            float addedMass = (p.pigmentK.r + p.pigmentK.g + p.pigmentK.b
                             + p.pigmentS.r + p.pigmentS.g + p.pigmentS.b) * pigmentStrength;
            mS.a = clamp(
                (mS.a * max(totalMassBefore - addedMass, 0.0) + p.pigmentK.a * addedMass) / max(totalMassBefore, 1e-4),
                0.0,
                1.0
            );
        }
    } else if (p.mode == 1u) {
        // MODE 1: Additional pure water pour (creates glossy water pools/rivers that push oil).
        float addedWater = p.waterFlux * coreMask * (0.85 + 0.30 * (1.0 - paper.r));
        water.r = min(water.r + addedWater, 3.5);
        water.g = min(water.g + addedWater * 0.55 * p.porosity, p.porosity);
        water.ba += pourImpulse * 1.15;
        oil.ba += pourImpulse * 0.85 * smoothstep(0.01, 0.12, oil.r);
    } else if (p.mode == 2u) {
        // MODE 2: Soft Tissue Paper Blot ("Промакивание салфеткой"):
        // Rapidly wicks standing surface water, stops sliding, and gently lifts excess thick mobile oil blobs.
        float blotMask = smoothstep(p.radiusUV * 1.35, 0.0, dist);
        blotMask = blotMask * blotMask;
        float waterAbsorb = exp(-blotMask * 14.0 * max(p.waterFlux, 0.1));
        water.r *= waterAbsorb;
        water.ba *= (1.0 - blotMask * 0.85);
        oil.ba *= (1.0 - blotMask * 0.85);
        // Softly lifts a tiny fraction of thick mobile oil puddles (just like blotting unwanted spots).
        float oilLift = clamp(blotMask * 0.22 * max(p.waterFlux, 0.1), 0.0, 0.35);
        oil.r *= (1.0 - oilLift);
        mK.rgb *= (1.0 - oilLift);
        mS.rgb *= (1.0 - oilLift);
    } else if (p.mode == 3u) {
        // MODE 3: Pure volatile solvent drop (white spirit / turpentine).
        // Raises local solvent fraction -> strong radial Marangoni crater & lacy pigment rim!
        float addedSolvent = p.oilFlux * coreMask * 0.85;
        if (coreMask > 0.005) {
            float prevOil = oil.r;
            float nextOil = min(prevOil + addedSolvent * 0.35, 3.0);
            float prevSolventMass = prevOil * oil.g;
            oil.r = nextOil;
            oil.g = clamp((prevSolventMass + addedSolvent) / max(nextOil, 1e-4), 0.15, 0.99);
            // Explosive outward Marangoni push clearing pigment from the crater center to the rim!
            float craterPush = p.radialPush * 2.2 * ringPushMask;
            oil.ba += (radialDir + tangentDir * swirl * 1.5) * craterPush;
            mK.a = min(mK.a + coreMask * 0.35, 1.0); // surfactant/solvent crater marker
        }
    }

    waterOut.write(water, gid);
    oilOut.write(oil, gid);
    mobileKOut.write(mK, gid);
    mobileSOut.write(mS, gid);
}

/// Coupled multi-phase velocity solver:
/// - Water shallow-film pressure, tilt gravity, grain channels, macro buckle/hammock sag, hydrophobic resist
/// - Oil+solvent Marangoni spreading, cohesive dewetting (cells/lenses), dynamic viscosity(s),
///   hydrophobic aquaplaning on water vs dry-paper capillary grab, Saffman-Taylor interfacial perturbation.
kernel void stepWaterAndOilForces(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterIn [[texture(1)]],
    texture2d<float, access::write> waterOut [[texture(2)]],
    texture2d<float, access::read> oilIn [[texture(3)]],
    texture2d<float, access::write> oilOut [[texture(4)]],
    texture2d<float, access::read> mobileKIn [[texture(5)]],
    texture2d<float, access::read> depositKIn [[texture(6)]],
    constant FluidStepUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    int2 c = int2(gid);
    uint2 L = clampCoord(c + int2(-1,  0), u.gridSize);
    uint2 R = clampCoord(c + int2( 1,  0), u.gridSize);
    uint2 D = clampCoord(c + int2( 0, -1), u.gridSize);
    uint2 U = clampCoord(c + int2( 0,  1), u.gridSize);

    float4 paperC = paperStaticTex.read(gid);
    float hGrainL = paperStaticTex.read(L).r;
    float hGrainR = paperStaticTex.read(R).r;
    float hGrainD = paperStaticTex.read(D).r;
    float hGrainU = paperStaticTex.read(U).r;
    float2 gradGrain = float2(hGrainR - hGrainL, hGrainU - hGrainD) * 0.5;

    float4 wC = waterIn.read(gid);
    float4 wL = waterIn.read(L);
    float4 wR = waterIn.read(R);
    float4 wD = waterIn.read(D);
    float4 wU = waterIn.read(U);

    float4 oC = oilIn.read(gid);
    float4 oL = oilIn.read(L);
    float4 oR = oilIn.read(R);
    float4 oD = oilIn.read(D);
    float4 oU = oilIn.read(U);

    float surfC = mobileKIn.read(gid).a;
    float surfL = mobileKIn.read(L).a;
    float surfR = mobileKIn.read(R).a;
    float surfD = mobileKIn.read(D).a;
    float surfU = mobileKIn.read(U).a;

    float depHaloL = depositKIn.read(L).a;
    float depHaloR = depositKIn.read(R).a;
    float depHaloD = depositKIn.read(D).a;
    float depHaloU = depositKIn.read(U).a;

    // Physical scale factor: smaller formats (A5) have larger texels per mm -> faster visual flow across sheet.
    float invScale = clamp(0.22 / max(u.mmPerTexel, 0.05), 0.30, 1.85);

    // Optional macro sheet hammock/buckle slope when free-held without rigid backing board.
    float2 uv = (float2(gid) + 0.5) / float2(u.gridSize);
    float2 centered = uv - 0.5;
    float2 buckleAccel = float2(0.0);
    if (u.buckleFactor > 0.001) {
        // Hammock pulls liquid gently toward the sagging center + subtle paper waves.
        float2 hammock = -centered * 2.2;
        float2 ripples = float2(
            cos(uv.x * 12.566) * cos(uv.y * 6.283),
            -sin(uv.x * 6.283) * sin(uv.y * 12.566)
        ) * 0.65;
        buckleAccel = (hammock + ripples) * u.buckleFactor * 28.0;
    }

    // Effective planar gravity + shake impulse (in texels / s^2).
    float2 gravAccel = (u.gravity2D * 145.0 + u.shakeImpulse * 260.0) * invScale + buckleAccel;

    // --- 1. WATER VELOCITY UPDATE ---
    float2 vW = wC.ba;
    float hw = wC.r;
    float wint = wC.g;

    if (hw > 1e-4) {
        // Hydrostatic head pressure: total liquid height (water + floating oil weight).
        float2 gradWater = float2(wR.r - wL.r, wU.r - wD.r) * 0.5;
        float2 gradOil = float2(oR.r - oL.r, oU.r - oD.r) * 0.5;
        float2 pressureAccel = -(gradWater + 0.55 * gradOil) * 195.0 * invScale;

        // Micro-topography pulls shallow water into paper grain valleys.
        float2 grainAccel = -gradGrain * (34.0 * u.grainAmplitude) * smoothstep(1.2, 0.02, hw);

        // Hydrophobic resist: water deflects around already-deposited oil on dry paper.
        float2 gradResist = float2(depHaloR - depHaloL, depHaloU - depHaloD) * 0.5;
        float2 resistAccel = -gradResist * 55.0 * (1.0 - u.oilBarrier * 0.4);

        // Contact-line surface tension pinning on dry areas (crisp puddle rims).
        float wetEase = smoothstep(0.015, 0.14, hw + wint * 0.25);

        vW += (gravAccel * (0.55 + 0.45 * wetEase) + pressureAccel + grainAccel + resistAccel) * u.dt;

        // Water viscosity + paper surface friction damping.
        float waterDrag = mix(1.4, 5.8, paperC.b) * mix(1.5, 0.45, smoothstep(0.05, 0.65, hw));
        vW *= exp(-waterDrag * u.dt);

        // Smooth viscous diffusion of water velocity for coherent streams.
        float2 avgVW = 0.25 * (wL.ba + wR.ba + wD.ba + wU.ba);
        vW = mix(vW, avgVW, min(0.18, 6.0 * u.dt));
    } else {
        vW = float2(0.0);
    }

    // --- 2. OIL + SOLVENT INTERFACIAL VELOCITY UPDATE ---
    float2 vO = oC.ba;
    float ho = oC.r;
    float solv = oC.g;

    if (ho > 1e-4) {
        // Dynamic oil viscosity grows exponentially as volatile solvent evaporates!
        float effVisc = clamp(u.baseOilViscosity * 0.55 + (1.0 - solv) * 0.72, 0.05, 1.35);
        float mobility = exp(-2.35 * effVisc); // high for watery solvent, low for thick honey

        // Hydrophobic aquaplaning factor:
        // Free water underneath -> near-zero paper friction, oil surfs on water!
        // Damp pores -> smooth controlled glide. Dry pores -> strong capillary lock!
        float mirrorGlide = smoothstep(0.04, 0.30, hw);
        float poreBarrier = smoothstep(0.08, 0.42, wint);
        float aquaplane = max(mirrorGlide, poreBarrier * 0.65);

        // Hydrostatic self-leveling of oil layer.
        float2 gradOil = float2(oR.r - oL.r, oU.r - oD.r) * 0.5;
        float2 gradWater = float2(wR.r - wL.r, wU.r - wD.r) * 0.5;
        float2 oilPressure = -(gradOil * (95.0 + 90.0 * solv) + gradWater * 45.0 * mirrorGlide) * invScale;

        // MARANGONI SPREADING FORCE:
        // Thin solvent-rich oil film over water is pulled rapidly outward by water's high surface tension!
        float2 gradSolventHead = float2(
            oR.r * (0.25 + 1.65 * oR.g) - oL.r * (0.25 + 1.65 * oL.g),
            oU.r * (0.25 + 1.65 * oU.g) - oD.r * (0.25 + 1.65 * oD.g)
        ) * 0.5;
        float2 gradSurf = float2(surfR - surfL, surfU - surfD) * 0.5;
        float marangoniEnv = (0.20 + 0.80 * mirrorGlide) * u.marangoniStrength * u.surfaceTensionScale;
        float2 marangoniAccel = (-gradSolventHead * (115.0 * solv) - gradSurf * 220.0) * marangoniEnv * invScale;

        // COHESIVE DEWETTING / CELL-SHARPENING (Cahn-Hilliard inspired):
        // Higher viscosity + oil-water boundary pulls thin rims back into crisp lenses & marble veins.
        float lapOil = (oL.r + oR.r + oD.r + oU.r - 4.0 * ho);
        float rimBand = smoothstep(0.01, 0.10, ho) * smoothstep(0.65, 0.14, ho);
        float cohesionWeight = u.cohesionStrength * (1.0 - 0.68 * solv) * (0.35 + 0.65 * mirrorGlide) * rimBand;
        // Pulls rim gently uphill toward thicker oil ridges while curvature term prevents sharp noise spikes.
        float2 cohesionAccel = (gradOil * 82.0 + gradOil * clamp(-lapOil * 3.0, -1.5, 1.5) * 18.0)
                             * cohesionWeight * invScale;

        // SAFFMAN-TAYLOR INTERFACIAL PERTURBATION:
        // Subtle organic fingering when low-viscosity water/solvent shears against viscous oil rims.
        float2 shearNoise = float2(
            fdNoise(uv * 24.0 + float2(u.time * 0.18, 0.0), u.seed + 701u) - 0.5,
            fdNoise(uv * 24.0 + float2(0.0, u.time * 0.18), u.seed + 809u) - 0.5
        );
        float interfaceMask = smoothstep(0.02, 0.25, length(gradOil) * 6.0);
        float2 fingeringAccel = shearNoise * (32.0 * interfaceMask * (0.4 + 0.6 * mirrorGlide)) * invScale;

        // Grain topography drags oil around fiber crests.
        float2 grainOilAccel = -gradGrain * (24.0 * u.grainAmplitude) * (1.0 - 0.65 * mirrorGlide);

        float2 totalOilAccel = (gravAccel * (0.35 + 0.65 * aquaplane)
                              + oilPressure
                              + marangoniAccel
                              + cohesionAccel
                              + fingeringAccel
                              + grainOilAccel) * (0.28 + 0.72 * mobility);

        vO += totalOilAccel * u.dt;

        // Oil floats on moving water stream (hydrophobic coupling).
        float waterCoupling = mirrorGlide * (3.2 + 4.5 * mobility) * u.dt;
        vO = mix(vO, vW, clamp(waterCoupling, 0.0, 0.65));

        // Paper friction: tiny while aquaplaning on water, high when grabbing dry paper!
        float dryGrabDrag = mix(14.0, 1.2, aquaplane) * (0.45 + 0.85 * paperC.b);
        float internalViscDrag = 1.6 + 6.5 * effVisc;
        vO *= exp(-(dryGrabDrag + internalViscDrag) * u.dt);

        // Coherent viscous momentum blending.
        float2 avgVO = 0.25 * (oL.ba + oR.ba + oD.ba + oU.ba);
        vO = mix(vO, avgVO, clamp((3.5 + 8.0 * effVisc) * u.dt, 0.0, 0.35));
    } else {
        vO = float2(0.0);
    }

    // Strict CFL safety clamp: ensures |v| * dt <= 0.21 texels/substep -> guaranteed positivity & zero NaNs.
    float maxSpeed = 0.21 / max(u.dt, 1e-4);
    float speedW = length(vW);
    if (speedW > maxSpeed) { vW *= (maxSpeed / speedW); }
    float speedO = length(vO);
    if (speedO > maxSpeed) { vO *= (maxSpeed / speedO); }

    // Boundary no-outflow damping right at the sheet edge (or allow gentle drain when drainFactor > 0).
    if (u.drainFactor < 0.01) {
        if (gid.x <= 1u && vW.x < 0.0) { vW.x = 0.0; }
        if (gid.x >= u.gridSize.x - 2u && vW.x > 0.0) { vW.x = 0.0; }
        if (gid.y <= 1u && vW.y < 0.0) { vW.y = 0.0; }
        if (gid.y >= u.gridSize.y - 2u && vW.y > 0.0) { vW.y = 0.0; }

        if (gid.x <= 1u && vO.x < 0.0) { vO.x = 0.0; }
        if (gid.x >= u.gridSize.x - 2u && vO.x > 0.0) { vO.x = 0.0; }
        if (gid.y <= 1u && vO.y < 0.0) { vO.y = 0.0; }
        if (gid.y >= u.gridSize.y - 2u && vO.y > 0.0) { vO.y = 0.0; }
    }

    waterOut.write(float4(wC.r, wC.g, vW.x, vW.y), gid);
    oilOut.write(float4(oC.r, oC.g, vO.x, vO.y), gid);
}

/// Finite-volume mass-conserving advection + capillary absorption + differential evaporation
/// + mineral sedimentation + dry-paper/drain deposition ("посадка").
kernel void advectAndDeposit(
    texture2d<float, access::read> paperStaticTex [[texture(0)]],
    texture2d<float, access::read> waterIn [[texture(1)]],
    texture2d<float, access::write> waterOut [[texture(2)]],
    texture2d<float, access::read> oilIn [[texture(3)]],
    texture2d<float, access::write> oilOut [[texture(4)]],
    texture2d<float, access::read> mobileKIn [[texture(5)]],
    texture2d<float, access::write> mobileKOut [[texture(6)]],
    texture2d<float, access::read> mobileSIn [[texture(7)]],
    texture2d<float, access::write> mobileSOut [[texture(8)]],
    texture2d<float, access::read> depositKIn [[texture(9)]],
    texture2d<float, access::write> depositKOut [[texture(10)]],
    texture2d<float, access::read> depositSIn [[texture(11)]],
    texture2d<float, access::write> depositSOut [[texture(12)]],
    constant FluidStepUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= u.gridSize.x || gid.y >= u.gridSize.y) {
        return;
    }

    int2 c = int2(gid);
    uint2 L = clampCoord(c + int2(-1,  0), u.gridSize);
    uint2 R = clampCoord(c + int2( 1,  0), u.gridSize);
    uint2 D = clampCoord(c + int2( 0, -1), u.gridSize);
    uint2 U = clampCoord(c + int2( 0,  1), u.gridSize);

    float4 paper = paperStaticTex.read(gid);

    // --- 1. CONSERVATIVE FINITE-VOLUME WATER FLUX ---
    float4 wC = waterIn.read(gid);
    float4 wL = waterIn.read(L);
    float4 wR = waterIn.read(R);
    float4 wD = waterIn.read(D);
    float4 wU = waterIn.read(U);

    float uwR = 0.5 * (wC.b + wR.b) * u.dt;
    float uwL = 0.5 * (wC.b + wL.b) * u.dt;
    float vwU = 0.5 * (wC.a + wU.a) * u.dt;
    float vwD = 0.5 * (wC.a + wD.a) * u.dt;

    float outWR = max(uwR, 0.0);
    float outWL = max(-uwL, 0.0);
    float outWU = max(vwU, 0.0);
    float outWD = max(-vwD, 0.0);
    float sumOutW = outWR + outWL + outWU + outWD;
    float scaleOutW = (sumOutW > 0.85) ? (0.85 / sumOutW) : 1.0;

    float inWR = max(-uwR, 0.0) * wR.r;
    float inWL = max(uwL, 0.0) * wL.r;
    float inWU = max(-vwU, 0.0) * wU.r;
    float inWD = max(vwD, 0.0) * wD.r;

    float nextHW = max(0.0, wC.r * (1.0 - sumOutW * scaleOutW) + (inWR + inWL + inWU + inWD));

    // --- 2. CONSERVATIVE FINITE-VOLUME OIL + SOLVENT + PIGMENT FLUX ---
    float4 oC = oilIn.read(gid);
    float4 oL = oilIn.read(L);
    float4 oR = oilIn.read(R);
    float4 oD = oilIn.read(D);
    float4 oU = oilIn.read(U);

    float4 mKC = mobileKIn.read(gid);
    float4 mKL = mobileKIn.read(L);
    float4 mKR = mobileKIn.read(R);
    float4 mKD = mobileKIn.read(D);
    float4 mKU = mobileKIn.read(U);

    float4 mSC = mobileSIn.read(gid);
    float4 mSL = mobileSIn.read(L);
    float4 mSR = mobileSIn.read(R);
    float4 mSD = mobileSIn.read(D);
    float4 mSU = mobileSIn.read(U);

    float uoR = 0.5 * (oC.b + oR.b) * u.dt;
    float uoL = 0.5 * (oC.b + oL.b) * u.dt;
    float voU = 0.5 * (oC.a + oU.a) * u.dt;
    float voD = 0.5 * (oC.a + oD.a) * u.dt;

    float outOR = max(uoR, 0.0);
    float outOL = max(-uoL, 0.0);
    float outOU = max(voU, 0.0);
    float outOD = max(-voD, 0.0);
    float sumOutO = outOR + outOL + outOU + outOD;
    float scaleOutO = (sumOutO > 0.85) ? (0.85 / sumOutO) : 1.0;
    float keepO = 1.0 - sumOutO * scaleOutO;

    float fInR = max(-uoR, 0.0);
    float fInL = max(uoL, 0.0);
    float fInU = max(-voU, 0.0);
    float fInD = max(voD, 0.0);

    float nextHO = max(0.0, oC.r * keepO + fInR * oR.r + fInL * oL.r + fInU * oU.r + fInD * oD.r);

    // Conserve volatile solvent mass M_s = h_o * s
    float nextSolventMass = max(0.0,
        (oC.r * oC.g) * keepO
        + fInR * (oR.r * oR.g)
        + fInL * (oL.r * oL.g)
        + fInU * (oU.r * oU.g)
        + fInD * (oD.r * oD.g)
    );
    float nextSolv = (nextHO > 1e-5) ? clamp(nextSolventMass / nextHO, 0.02, 0.99) : 0.0;

    // Transport Kubelka-Munk optical depths (K*d, S*d) identically to oil mass!
    float4 nextMK = max(float4(0.0), mKC * keepO + fInR * mKR + fInL * mKL + fInU * mKU + fInD * mKD);
    float4 nextMS = max(float4(0.0), mSC * keepO + fInR * mSR + fInL * mSL + fInU * mSU + fInD * mSD);

    // Weighted average for heavy mineral fraction (stored in mS.a)
    float heavyMass = mSC.a * oC.r * keepO
                    + fInR * mSR.a * oR.r
                    + fInL * mSL.a * oL.r
                    + fInU * mSU.a * oU.r
                    + fInD * mSD.a * oD.r;
    nextMS.a = (nextHO > 1e-5) ? clamp(heavyMass / nextHO, 0.0, 1.0) : 0.0;

    // --- 3. CAPILLARY ABSORPTION & DIFFERENTIAL EVAPORATION ---
    // Large-format sheets dry slightly faster near physical margins.
    float2 uv = (float2(gid) + 0.5) / float2(u.gridSize);
    float edgeDist = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
    float edgeDryBoost = 1.0 + smoothstep(0.14, 0.0, edgeDist) * clamp(u.mmPerTexel * 1.4, 0.15, 0.85);

    // Water soaks into dry porous paper (high on cotton, 0 on Yupo).
    float nextWInt = wC.g;
    if (nextHW > 1e-4 && paper.g > 0.005) {
        float poreRoom = max(0.0, paper.g - nextWInt);
        float soak = min(nextHW, poreRoom) * (0.28 * paper.g) * u.dt;
        nextHW = max(0.0, nextHW - soak);
        nextWInt = min(paper.g, nextWInt + soak * 1.35);
    }

    // Optional active water drain ("Слить воду") gently pulls free surface water off the sheet.
    if (u.drainFactor > 0.001) {
        nextHW *= exp(-u.drainFactor * 3.8 * u.dt);
    }

    // Natural evaporation (boosted smoothly when user triggers "Подсушить").
    float waterEvap = 0.009 * u.waterEvapRate * u.fastDryBoost * edgeDryBoost * u.dt;
    nextHW = max(0.0, nextHW - waterEvap);
    if (nextHW < 0.015) {
        nextWInt = max(0.0, nextWInt - waterEvap * 0.45);
    }

    // Volatile solvent evaporates faster than water -> paint gradually thickens as it flows!
    if (nextHO > 1e-4) {
        float thinBoost = mix(1.8, 0.75, smoothstep(0.02, 0.45, nextHO));
        float solvEvap = 0.038 * u.solventEvapRate * u.fastDryBoost * thinBoost * edgeDryBoost * u.dt;
        float lostSolvent = min(nextSolv * 0.92, solvEvap);
        nextSolv = max(0.02, nextSolv - lostSolvent);
        // Tiny film shrinkage as solvent leaves.
        nextHO = max(0.0, nextHO * (1.0 - lostSolvent * 0.12));
    }

    // Decay surfactant/solvent crater impulse gradually.
    nextMK.a *= exp(-1.6 * u.dt);

    // --- 4. IMPRINTING, SEDIMENTATION & DEPOSITION ("ОТПЕЧАТОК ПОТОКА НА БУМАГЕ") ---
    float4 depK = depositKIn.read(gid);
    float4 depS = depositSIn.read(gid);

    if (nextHO > 1e-4) {
        // Paper receptivity: DRY front pores strongly accept oil imprinting (Arches masterclass!),
        // whereas pre-wetted front pores ("лицевая сторона мокрая") block oil from imprinting!
        float frontDryReceptivity = 1.0 - smoothstep(0.18, 0.68, nextWInt);

        // 1) Rolling-puddle monotype imprint: as floating oil sweeps across receptive dry fibers
        //    (especially at thin contact rims and moving flow fronts), it stamps crisp silky veils & bubbles!
        float flowSpeed = length(oC.ba);
        float thinFilmContact = smoothstep(0.85, 0.04, nextHW) * (0.35 + 0.65 * smoothstep(0.0, 22.0, flowSpeed));
        float imprintRate = frontDryReceptivity * (0.28 + 0.95 * paper.g) * thinFilmContact * (0.65 + 0.55 * nextSolv);

        // 2) Direct dry-paper grab when no standing water cushion remains.
        float directDryness = 1.0 - smoothstep(0.02, 0.22, nextHW + nextWInt * 0.9);
        float dryGrabRate = directDryness * (0.65 + 1.65 * paper.g) * (1.0 + 0.5 * nextSolv);

        // 3) Heavy mineral sedimentation into paper grain valleys (granulation!).
        float valleyTrap = 0.45 + 1.15 * (1.0 - paper.r) * (0.3 + u.grainAmplitude);
        float sedimentRate = nextMS.a * valleyTrap * 0.18 * (1.0 - smoothstep(0.18, 1.2, nextHW) * 0.60);

        // 4) Landing when water drains, is blotted by tissue, or user fast-dries the sheet.
        float landingRate = (u.drainFactor > 0.01 || u.fastDryBoost > 1.5)
                          ? smoothstep(0.24, 0.01, nextHW) * (0.85 * u.drainFactor + 0.48 * (u.fastDryBoost - 1.0))
                          : 0.0;

        float depositFrac = clamp((imprintRate + dryGrabRate + sedimentRate + landingRate) * u.dt, 0.0, 0.42);

        if (depositFrac > 1e-5) {
            depK.rgb = min(depK.rgb + nextMK.rgb * depositFrac, float3(16.0));
            depS.rgb = min(depS.rgb + nextMS.rgb * depositFrac, float3(16.0));

            // Realistic oil halo on unprimed cotton/cellulose (suppressed on Oil Paper & Yupo!).
            float soakStrength = (1.0 - u.oilBarrier) * directDryness * depositFrac * nextHO * (0.5 + nextSolv);
            depK.a = min(depK.a + soakStrength * 1.6, 1.0);

            // Binder-starvation ("меление") when ultra-high-solvent oil lands dry.
            float chalk = smoothstep(0.78, 0.96, nextSolv) * depositFrac * 1.4;
            depS.a = min(depS.a + chalk, 1.0);

            // Strict pigment conservation: imprinted pigment leaves the floating oil pool.
            float rem = 1.0 - depositFrac;
            nextMK.rgb *= rem;
            nextMS.rgb *= rem;
            nextHO *= (1.0 - depositFrac * 0.80);
        }
    }

    // Clamp tiny numerical dust cleanly to zero.
    if (nextHO < 1e-5) {
        nextHO = 0.0;
        nextSolv = 0.0;
        nextMK = float4(0.0);
        nextMS = float4(0.0);
    }

    waterOut.write(float4(min(nextHW, 3.5), clamp(nextWInt, 0.0, 1.0), wC.b, wC.a), gid);
    oilOut.write(float4(min(nextHO, 3.5), nextSolv, oC.b, oC.a), gid);
    mobileKOut.write(nextMK, gid);
    mobileSOut.write(nextMS, gid);
    depositKOut.write(depK, gid);
    depositSOut.write(depS, gid);
}
