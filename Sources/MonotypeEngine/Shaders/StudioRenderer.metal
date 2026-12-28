// Physically-based Kubelka-Munk optical studio renderer with wet Fresnel water+oil sheen,
// paper micro-relief, oil-ridge normals, granulation, and warm indie workshop table lighting.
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
        // Pure transparent glazing limit (Beer-Lambert).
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

    float2 tiltRad = u.tiltDegrees * (3.14159265 / 180.0);
    float2 shadowShift = float2(sin(tiltRad.x), sin(tiltRad.y)) * 0.012;

    // Warm tactile indie artist desk backdrop (dark oiled walnut + subtle warm lamp vignette).
    float2 vpUV = in.uv;
    float deskRadial = length((vpUV - float2(0.52, 0.45)) * float2(1.15, 1.0));
    float woodGrain = sin(vpUV.y * 140.0 + sin(vpUV.x * 18.0) * 1.6) * 0.005;
    float3 deskCenter = float3(0.165, 0.145, 0.128) + woodGrain;
    float3 deskEdge = float3(0.082, 0.073, 0.066) + woodGrain * 0.5;
    float3 deskColor = mix(deskCenter, deskEdge, clamp(deskRadial, 0.0, 1.0));

    float2 sheetUV = (vpUV - u.sheetRect.xy) / max(u.sheetRect.zw, float2(1e-4));

    // Soft warm drop shadow under the paper sheet.
    float2 shadowUV = (vpUV - (u.sheetRect.xy + shadowShift + float2(0.0, 0.007))) / max(u.sheetRect.zw, float2(1e-4));
    float2 dOutside = max(abs(shadowUV - 0.5) - 0.5, float2(0.0));
    float shadowDist = length(dOutside * u.sheetRect.zw * u.viewportSize);
    float shadowMask = exp(-shadowDist * 0.048) * 0.62;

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

    // Paper grain micro-normal.
    float hL = paperStaticTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float hR = paperStaticTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float hD = paperStaticTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float hU = paperStaticTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float bumpStrength = 0.72 + u.grainAmplitude * 2.35;
    float3 paperNormal = normalize(float3((hL - hR) * bumpStrength, (hD - hU) * bumpStrength, 1.0));

    // Water and oil meniscus normals (gives floating oil beads & streams subtle glossy 3D thickness!).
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
    float solvent = oil.g;

    // 1. Paper substrate albedo with wet darkening + realistic warm translucent oil halo on unprimed paper.
    float3 dryAlbedo = u.paperColor.rgb;
    float wetDarken = u.paperColor.a * clamp(internalWet + waterDepth * 0.35, 0.0, 1.0);
    float3 paperAlbedo = dryAlbedo * (1.0 - wetDarken);

    // Subtle warm translucent oil soak halo around dry-anchored spots on unprimed cotton/cellulose.
    float oilHalo = dK.a * (1.0 - u.oilBarrier);
    paperAlbedo = mix(paperAlbedo, paperAlbedo * float3(0.95, 0.91, 0.82), clamp(oilHalo * 0.65, 0.0, 0.55));

    // 2. Two-layer physically accurate Kubelka-Munk pigment compositing:
    //    Layer A: Deposited / granulated paint anchored on paper fibers
    //    Layer B: Mobile floating oil+pigment film drifting over water
    float grainPoolMod = 0.86 + 0.28 * (1.0 - paper.r) * (0.35 + u.grainAmplitude);
    float3 afterDeposit = kubelkaMunkComposite(paperAlbedo, dK.rgb * grainPoolMod, dS.rgb * grainPoolMod);
    float3 paintedColor = kubelkaMunkComposite(afterDeposit, mK.rgb, mS.rgb);

    // Wet-to-dry optical richness shift: wet paint has slightly deeper chroma & lower diffuse scatter,
    // while dry binder-starved ("меление") deposits lift subtly toward velvety matte.
    float wetnessFactor = clamp(waterDepth * 1.4 + oilDepth * 1.8, 0.0, 1.0);
    float dryLift = (1.0 - wetnessFactor) * (0.025 + dS.a * 0.075);
    paintedColor = mix(paintedColor, paintedColor * 0.92 + float3(0.08), dryLift);

    // 3. Studio lighting & multi-layer specular sheen
    float2 centered = sheetUV - 0.5;
    float3 macroSlope = float3(0.0);
    if (u.buckleFactor > 0.001) {
        float buckleX = sin(sheetUV.x * 12.566) * cos(sheetUV.y * 6.283) * 0.08 + centered.x * 0.35;
        float buckleY = cos(sheetUV.x * 6.283) * sin(sheetUV.y * 12.566) * 0.08 + centered.y * 0.35;
        macroSlope = float3(buckleX, buckleY, 0.0) * u.buckleFactor * 0.55;
    }

    float waterMirror = smoothstep(0.04, 0.50, waterDepth);
    float oilPresence = smoothstep(0.02, 0.28, oilDepth);

    float3 waterNormal = normalize(float3((wL - wR) * 2.2, (wD - wU) * 2.2, 1.0));
    float3 oilRidgeNormal = normalize(float3((oL - oR) * 3.8, (oD - oU) * 3.8, 1.0));

    float3 liquidNormal = normalize(mix(waterNormal, oilRidgeNormal, oilPresence * 0.78));
    float liquidSmooth = max(waterMirror * 0.85, oilPresence * 0.92);
    float3 surfaceNormal = normalize(mix(paperNormal, liquidNormal, liquidSmooth) + macroSlope);

    float3 viewDir = normalize(float3(-sin(tiltRad.x) * 0.85, -sin(tiltRad.y) * 0.85, 1.0));
    float3 lightDir = normalize(float3(-0.26 + sin(tiltRad.x) * 0.45, -0.34 + sin(tiltRad.y) * 0.45, 0.90));
    float3 halfVec = normalize(lightDir + viewDir);

    // Diffuse paper + subtle oil ridge shading.
    float3 diffuseNormal = normalize(mix(paperNormal, oilRidgeNormal, oilPresence * 0.45));
    float nDotL = clamp(dot(diffuseNormal, lightDir), 0.0, 1.0);
    float diffuse = 0.84 + 0.16 * nDotL;
    float valleyAO = 1.0 - (1.0 - paper.r) * (0.045 + 0.065 * u.grainAmplitude) * (1.0 - oilPresence * 0.45);

    float3 color = paintedColor * diffuse * valleyAO;

    // Fresnel specular reflection on water (F0=0.02) and glossier linseed oil film (F0=0.042).
    float glossMask = max(smoothstep(0.02, 0.22, waterDepth), oilPresence);
    if (glossMask > 0.001) {
        float nDotH = max(dot(surfaceNormal, halfVec), 0.0);
        float nDotV = max(dot(surfaceNormal, viewDir), 0.0);

        float f0 = mix(0.02, 0.042, oilPresence);
        float fresnel = f0 + (1.0 - f0) * pow(1.0 - nDotV, 5.0);
        float shininess = mix(mix(24.0, 130.0, waterMirror), mix(95.0, 180.0, 1.0 - solvent * 0.4), oilPresence);
        float specStrength = mix(mix(0.16, 0.50, waterMirror), 0.62, oilPresence);
        float spec = pow(nDotH, shininess) * specStrength;

        float3 refl = reflect(-viewDir, surfaceNormal);
        float softbox = smoothstep(0.55, 0.96, refl.z) * smoothstep(-0.35, 0.45, -refl.y);
        float3 envGlint = float3(1.0, 0.992, 0.975) * (spec + fresnel * 0.38 + softbox * 0.08 * liquidSmooth);

        color += envGlint * glossMask;
    }

    // Subtle live dropper ring when user holds pointer/finger down to pour!
    if (u.pointerIndicator.w > 0.01) {
        float2 pDelta = (sheetUV - u.pointerIndicator.xy) * float2(u.sheetAspect, 1.0);
        float pDist = length(pDelta);
        float pulseR = u.pointerIndicator.z * (0.95 + 0.08 * sin(u.time * 10.0));
        float ring = exp(-pow((pDist - pulseR) * 180.0, 2.0));
        color = mix(color, float3(0.96, 0.78, 0.44), ring * 0.55 * u.pointerIndicator.w);
    }

    // Tactile paper sheet edge bevel.
    float2 edgeDistPx = min(sheetUV, 1.0 - sheetUV) * u.sheetRect.zw * u.viewportSize;
    float edgeBevel = smoothstep(2.0, 0.0, min(edgeDistPx.x, edgeDistPx.y));
    color = mix(color, color * 0.92, edgeBevel * 0.65);

    return float4(clamp(color, 0.0, 1.0), 1.0);
}
