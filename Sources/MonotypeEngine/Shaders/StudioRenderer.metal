// Physically-based Kubelka-Munk optical studio renderer with 3D sheet bend/crease lighting,
// crystal-clear water puddle meniscus, floating silk oil ridges, and warm indie artist desk backdrop.
// Expects Types.metal.h to be prepended by ShaderLibrary.

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

static inline float kmChannel(float rg, float kd, float sd) {
    if (kd <= 1e-5 && sd <= 1e-5) {
        return rg;
    }
    if (sd < 1e-4) {
        return rg * exp(-2.0 * kd);
    }
    float a = 1.0 + kd / sd;
    float b = sqrt(max(a * a - 1.0, 0.0));
    float bs = min(b * sd, 12.0);
    float u;
    float v;
    if (bs < 1e-3) {
        u = sd * (1.0 + (bs * bs) / 6.0);
        v = 1.0 + 0.5 * bs * bs;
    } else {
        u = sinh(bs) / max(b, 1e-5);
        v = cosh(bs);
    }
    float num = u * (1.0 - a * rg) + v * rg;
    float den = u * (a - rg) + v;
    return clamp(num / max(den, 1e-5), 0.0, 1.0);
}

static inline float3 kubelkaMunkComposite(float3 bg, float3 kDepth, float3 sDepth) {
    return float3(
        kmChannel(bg.r, kDepth.r, sDepth.r),
        kmChannel(bg.g, kDepth.g, sDepth.g),
        kmChannel(bg.b, kDepth.b, sDepth.b)
    );
}

vertex VertexOut studioFullscreenVertex(uint vid [[vertex_id]]) {
    float2 pos[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 uvs[3] = {
        float2(0.0, 1.0),
        float2(2.0, 1.0),
        float2(0.0, -1.0)
    };

    VertexOut out;
    out.position = float4(pos[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    return out;
}

fragment float4 studioPaperFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> paperStaticTex [[texture(0)]],
    texture2d<float, access::sample> waterFieldTex [[texture(1)]],
    texture2d<float, access::sample> oilFieldTex [[texture(2)]],
    texture2d<float, access::sample> mobileKTex [[texture(3)]],
    texture2d<float, access::sample> mobileSTex [[texture(4)]],
    texture2d<float, access::sample> depositKTex [[texture(5)]],
    texture2d<float, access::sample> depositSTex [[texture(6)]],
    constant StudioRenderUniforms &u [[buffer(0)]]
) {
    constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);

    // Stronger tilt parallax visually conveys steep critical tilts (up to 78°)!
    float2 tiltRad = u.tiltDegrees * (3.14159265 / 180.0);
    float2 shadowShift = float2(sin(tiltRad.x), sin(tiltRad.y)) * 0.022;

    // Warm tactile indie artist workbench backdrop (oiled walnut + studio lamp vignette).
    float2 vpUV = in.uv;
    float deskRadial = length((vpUV - float2(0.52, 0.46)) * float2(1.15, 1.0));
    float woodGrain = sin(vpUV.y * 140.0 + sin(vpUV.x * 18.0) * 1.6) * 0.005;
    float3 deskCenter = float3(0.168, 0.146, 0.128) + woodGrain;
    float3 deskEdge = float3(0.080, 0.071, 0.064) + woodGrain * 0.5;
    float3 deskColor = mix(deskCenter, deskEdge, clamp(deskRadial, 0.0, 1.0));

    float2 sheetUV = (vpUV - u.sheetRect.xy) / max(u.sheetRect.zw, float2(1e-4));

    // Dynamic curved shadow under lifted corners & steep tilts!
    float2 clampedSheetUV = clamp(sheetUV, float2(0.0), float2(1.0));
    float liftAtEdge = evaluateSheetHeight(clampedSheetUV, u.creaseParams, u.cornerLift, u.buckleFactor);
    float2 cornerShadowExtra = float2(0.004, 0.012) * liftAtEdge;

    float2 shadowUV = (vpUV - (u.sheetRect.xy + shadowShift + cornerShadowExtra + float2(0.0, 0.006)))
                    / max(u.sheetRect.zw, float2(1e-4));
    float2 dOutside = max(abs(shadowUV - 0.5) - 0.5, float2(0.0));
    float shadowDist = length(dOutside * u.sheetRect.zw * u.viewportSize);
    float shadowSpread = mix(0.048, 0.024, clamp(liftAtEdge * 1.4, 0.0, 1.0));
    float shadowMask = exp(-shadowDist * shadowSpread) * mix(0.62, 0.42, clamp(liftAtEdge, 0.0, 1.0));

    if (sheetUV.x < 0.0 || sheetUV.x > 1.0 || sheetUV.y < 0.0 || sheetUV.y > 1.0) {
        return float4(deskColor * (1.0 - shadowMask), 1.0);
    }

    float4 paper = paperStaticTex.sample(linearClamp, sheetUV);
    float4 water = waterFieldTex.sample(linearClamp, sheetUV);
    float4 oil = oilFieldTex.sample(linearClamp, sheetUV);
    float4 mK = mobileKTex.sample(linearClamp, sheetUV);
    float4 mS = mobileSTex.sample(linearClamp, sheetUV);
    float4 dK = depositKTex.sample(linearClamp, sheetUV);
    float4 dS = depositSTex.sample(linearClamp, sheetUV);

    float2 texel = 1.0 / float2(paperStaticTex.get_width(), paperStaticTex.get_height());

    // Analytic 3D sheet bend / light paper crease normal (gives unmistakable tactile paper flex shading!).
    float eps = 0.005;
    float zL = evaluateSheetHeight(sheetUV - float2(eps, 0.0), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zR = evaluateSheetHeight(sheetUV + float2(eps, 0.0), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zD = evaluateSheetHeight(sheetUV - float2(0.0, eps), u.creaseParams, u.cornerLift, u.buckleFactor);
    float zU = evaluateSheetHeight(sheetUV + float2(0.0, eps), u.creaseParams, u.cornerLift, u.buckleFactor);
    float2 bendGrad = float2(zR - zL, zU - zD) / (2.0 * eps);
    float3 sheetBendNormal = normalize(float3(-bendGrad.x * 0.52, -bendGrad.y * 0.52, 1.0));

    // Paper grain micro-normal.
    float hL = paperStaticTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float hR = paperStaticTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float hD = paperStaticTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float hU = paperStaticTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float bumpStrength = 0.72 + u.grainAmplitude * 2.35;
    float3 paperNormal = normalize(float3((hL - hR) * bumpStrength, (hD - hU) * bumpStrength, 1.0) + float3(sheetBendNormal.xy * 0.85, 0.0));

    // Water meniscus & floating oil ridge normals.
    float wL = waterFieldTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float wR = waterFieldTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float wD = waterFieldTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float wU = waterFieldTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float oL = oilFieldTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float oR = oilFieldTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float oD = oilFieldTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float oU = oilFieldTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float waterDepth = water.r;
    float internalWet = water.g;
    float oilDepth = oil.r;

    // 1. Crisp Arches Huile snow-white substrate albedo + subtle wet darkening & optional unprimed oil halo.
    float3 dryAlbedo = u.paperColor.rgb;
    float wetDarken = u.paperColor.a * clamp(internalWet + waterDepth * 0.22, 0.0, 1.0);
    float3 paperAlbedo = dryAlbedo * (1.0 - wetDarken);

    float oilHalo = dK.a * (1.0 - u.oilBarrier);
    paperAlbedo = mix(paperAlbedo, paperAlbedo * float3(0.95, 0.91, 0.82), clamp(oilHalo * 0.65, 0.0, 0.55));

    // 2. Two-layer physically accurate Kubelka-Munk compositing:
    //    Layer A: Crisp imprinted translucent silk folds & contour rims anchored on paper fibers (`dK`, `dS`)
    //    Layer B: Floating high-contrast oil membrane (`mK * oilOptical`, `mS * oilOptical`) drifting atop clear water
    float grainPoolMod = 0.88 + 0.24 * (1.0 - paper.r) * (0.35 + u.grainAmplitude);
    float3 afterDeposit = kubelkaMunkComposite(paperAlbedo, dK.rgb * grainPoolMod * 1.15, dS.rgb * grainPoolMod * 1.15);
    float mobileFilmOptical = pow(max(oilDepth, 0.0), 1.22) * 1.05;
    float3 paintedColor = kubelkaMunkComposite(afterDeposit, mK.rgb * mobileFilmOptical, mS.rgb * mobileFilmOptical);

    // Subtle matte lift on dry areas vs deep glossy contrast on wet oil folds.
    float wetnessFactor = clamp(waterDepth * 1.6 + oilDepth * 2.0, 0.0, 1.0);
    float dryLift = (1.0 - wetnessFactor) * (0.02 + dS.a * 0.06);
    paintedColor = mix(paintedColor, paintedColor * 0.94 + float3(0.06), dryLift);

    // 3. Studio gallery softbox lighting + 3D crease shading + crystal-clear water meniscus highlight!
    float waterMirror = smoothstep(0.03, 0.35, waterDepth);
    float oilPresence = smoothstep(0.015, 0.22, oilDepth);

    // Natural glossy liquid meniscus normals (no artificial white wireframe edges!).
    float2 waterGrad = float2(wL - wR, wD - wU);

    float3 waterNormal = normalize(float3(waterGrad.x * 1.8, waterGrad.y * 1.8, 1.0) + float3(sheetBendNormal.xy * 0.95, 0.0));
    float3 oilRidgeNormal = normalize(float3((oL - oR) * 2.4, (oD - oU) * 2.4, 1.0) + float3(sheetBendNormal.xy * 0.95, 0.0));

    float3 liquidNormal = normalize(mix(waterNormal, oilRidgeNormal, oilPresence * 0.72));
    float liquidSmooth = max(waterMirror * 0.88, oilPresence * 0.92);
    float3 surfaceNormal = normalize(mix(paperNormal, liquidNormal, liquidSmooth));

    float3 viewDir = normalize(float3(-sin(tiltRad.x) * 0.75, -sin(tiltRad.y) * 0.75, 1.0));
    float3 lightDir = normalize(float3(-0.32 + sin(tiltRad.x) * 0.45, -0.38 + sin(tiltRad.y) * 0.45, 0.86));
    float3 halfVec = normalize(lightDir + viewDir);

    // Raking light reveals gentle paper creases & lifted corners cleanly!
    float bendDiffuse = clamp(dot(sheetBendNormal, lightDir), 0.0, 1.0);
    float microDiffuse = clamp(dot(paperNormal, lightDir), 0.0, 1.0);
    float diffuse = 0.78 + 0.14 * bendDiffuse + 0.08 * microDiffuse;

    // Soft ambient occlusion inside the V-crease valley so you immediately see the fold!
    float valleyShade = 1.0 - clamp(u.creaseParams.x * 0.08 * (1.0 - clamp(liftAtEdge * 2.0, 0.0, 1.0)), 0.0, 0.12);
    float grainAO = 1.0 - (1.0 - paper.r) * (0.04 + 0.055 * u.grainAmplitude) * (1.0 - oilPresence * 0.45);

    float3 color = paintedColor * diffuse * valleyShade * grainAO;

    // Glassy Fresnel sheen on clear carrier water (F0=0.02) and richer linseed oil sheen (F0=0.045).
    float glossMask = max(smoothstep(0.02, 0.18, waterDepth), oilPresence);
    if (glossMask > 0.001) {
        float nDotH = max(dot(surfaceNormal, halfVec), 0.0);
        float nDotV = max(dot(surfaceNormal, viewDir), 0.0);

        float f0 = mix(0.022, 0.045, oilPresence);
        float fresnel = f0 + (1.0 - f0) * pow(1.0 - nDotV, 5.0);
        float shininess = mix(mix(28.0, 145.0, waterMirror), 135.0, oilPresence);
        float specStrength = mix(mix(0.18, 0.48, waterMirror), 0.56, oilPresence);
        float spec = pow(nDotH, shininess) * specStrength;

        float3 refl = reflect(-viewDir, surfaceNormal);
        float softbox = smoothstep(0.55, 0.96, refl.z) * smoothstep(-0.35, 0.45, -refl.y);
        float3 envGlint = float3(1.0, 0.995, 0.985) * (spec + fresnel * 0.36 + softbox * 0.08 * liquidSmooth);

        color += envGlint * glossMask;
    }

    // Live pouring nozzle indicator ring while pressing & holding.
    if (u.pointerIndicator.w > 0.01) {
        float2 pDelta = (sheetUV - u.pointerIndicator.xy) * float2(u.sheetAspect, 1.0);
        float pDist = length(pDelta);
        float pulseR = u.pointerIndicator.z * (0.94 + 0.08 * sin(u.time * 10.0));
        float ring = exp(-pow((pDist - pulseR) * 180.0, 2.0));
        color = mix(color, float3(0.96, 0.78, 0.44), ring * 0.55 * u.pointerIndicator.w);
    }

    // Crisp Arches deckle/bevel paper edge.
    float2 edgeDistPx = min(sheetUV, 1.0 - sheetUV) * u.sheetRect.zw * u.viewportSize;
    float edgeBevel = smoothstep(2.0, 0.0, min(edgeDistPx.x, edgeDistPx.y));
    color = mix(color, color * 0.92, edgeBevel * 0.65);

    return float4(clamp(color, 0.0, 1.0), 1.0);
}
