// Physically-inspired studio renderer for paper substrate, micro-relief, and live tilt wet sheen.
// Expects Types.metal.h to be prepended by ShaderLibrary.

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut studioFullscreenVertex(uint vid [[vertex_id]]) {
    // Full-screen triangle covering NDC [-1, 1] cleanly.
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
    constant StudioRenderUniforms &u [[buffer(0)]]
) {
    constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);

    // Subtle visual parallax of the sheet shadow when tilted.
    float2 tiltRad = u.tiltDegrees * (3.14159265 / 180.0);
    float2 shadowShift = float2(sin(tiltRad.x), sin(tiltRad.y)) * 0.012;

    // Warm dark studio desk surface outside the paper sheet.
    float2 vpUV = in.uv;
    float deskRadial = length((vpUV - float2(0.5, 0.48)) * float2(1.15, 1.0));
    float3 deskColor = mix(float3(0.145, 0.142, 0.138), float3(0.088, 0.086, 0.084), clamp(deskRadial, 0.0, 1.0));

    // Check if inside sheet rectangle.
    float2 sheetUV = (vpUV - u.sheetRect.xy) / max(u.sheetRect.zw, float2(1e-4));

    // Soft realistic contact + lift shadow around the paper.
    float2 shadowUV = (vpUV - (u.sheetRect.xy + shadowShift + float2(0.0, 0.006))) / max(u.sheetRect.zw, float2(1e-4));
    float2 dOutside = max(abs(shadowUV - 0.5) - 0.5, float2(0.0));
    float shadowDist = length(dOutside * u.sheetRect.zw * u.viewportSize);
    float shadowMask = exp(-shadowDist * 0.055) * 0.55;

    if (sheetUV.x < 0.0 || sheetUV.x > 1.0 || sheetUV.y < 0.0 || sheetUV.y > 1.0) {
        return float4(deskColor * (1.0 - shadowMask), 1.0);
    }

    // Sample static paper and water layers.
    float4 paper = paperStaticTex.sample(linearClamp, sheetUV);
    float4 water = waterFieldTex.sample(linearClamp, sheetUV);

    float2 texel = 1.0 / float2(paperStaticTex.get_width(), paperStaticTex.get_height());

    // Compute paper grain micro-normal via central differences.
    float hL = paperStaticTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float hR = paperStaticTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float hD = paperStaticTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float hU = paperStaticTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float bumpStrength = 0.75 + u.grainAmplitude * 2.4;
    float3 paperNormal = normalize(float3((hL - hR) * bumpStrength, (hD - hU) * bumpStrength, 1.0));

    // Compute free water surface meniscus normal (smooths over paper valleys as water deepens).
    float wL = waterFieldTex.sample(linearClamp, sheetUV - float2(texel.x, 0.0)).r;
    float wR = waterFieldTex.sample(linearClamp, sheetUV + float2(texel.x, 0.0)).r;
    float wD = waterFieldTex.sample(linearClamp, sheetUV - float2(0.0, texel.y)).r;
    float wU = waterFieldTex.sample(linearClamp, sheetUV + float2(0.0, texel.y)).r;

    float waterDepth = water.r;
    float internalWet = water.g;

    // Optional macro sheet buckle / hammock curvature when free-held.
    float2 centered = sheetUV - 0.5;
    float3 macroSlope = float3(0.0);
    if (u.buckleFactor > 0.001) {
        float buckleX = sin(sheetUV.x * 12.566) * cos(sheetUV.y * 6.283) * 0.08 + centered.x * 0.35;
        float buckleY = cos(sheetUV.x * 6.283) * sin(sheetUV.y * 12.566) * 0.08 + centered.y * 0.35;
        macroSlope = float3(buckleX, buckleY, 0.0) * u.buckleFactor * 0.55;
    }

    // Water surface flattens out the paper tooth as a reflective liquid mirror.
    float mirrorFactor = smoothstep(0.06, 0.55, waterDepth);
    float3 waterMeniscusNormal = normalize(float3((wL - wR) * 1.8, (wD - wU) * 1.8, 1.0));
    float3 surfaceNormal = normalize(mix(paperNormal, waterMeniscusNormal, mirrorFactor * 0.85) + macroSlope);

    // Overhead studio softbox light + tilt-responsive view direction.
    // Tilting the sheet rotates the effective light reflection across the water surface!
    float3 viewDir = normalize(float3(-sin(tiltRad.x) * 0.85, -sin(tiltRad.y) * 0.85, 1.0));
    float3 lightDir = normalize(float3(-0.28 + sin(tiltRad.x) * 0.45, -0.35 + sin(tiltRad.y) * 0.45, 0.90));
    float3 halfVec = normalize(lightDir + viewDir);

    // Diffuse paper lighting (subtle raking light reveals authentic grain tooth).
    float nDotL = clamp(dot(paperNormal, lightDir), 0.0, 1.0);
    float diffuse = 0.84 + 0.16 * nDotL;

    // Micro ambient occlusion in deep grain valleys.
    float valleyAO = 1.0 - (1.0 - paper.r) * (0.045 + 0.065 * u.grainAmplitude);

    // Wet paper optical darkening (absorbed water lowers diffuse scattering inside fibers).
    float3 dryAlbedo = u.paperColor.rgb;
    float wetDarken = u.paperColor.a * clamp(internalWet + waterDepth * 0.35, 0.0, 1.0);
    float3 wetAlbedo = dryAlbedo * (1.0 - wetDarken) * float3(0.985, 0.992, 1.005);

    float3 color = wetAlbedo * diffuse * valleyAO;

    // Schlick Fresnel specular sheen on surface water film (immediate visual feedback of tilt!).
    float wetSheenMask = smoothstep(0.02, 0.25, waterDepth);
    if (wetSheenMask > 0.001) {
        float nDotH = max(dot(surfaceNormal, halfVec), 0.0);
        float nDotV = max(dot(surfaceNormal, viewDir), 0.0);

        // Water refractive index ~1.333 => F0 = 0.02.
        float fresnel = 0.02 + 0.98 * pow(1.0 - nDotV, 5.0);
        float shininess = mix(24.0, 140.0, mirrorFactor);
        float spec = pow(nDotH, shininess) * mix(0.18, 0.58, mirrorFactor);

        // Soft studio skybox reflection gradient that sweeps visibly across the sheet as you tilt.
        float3 refl = reflect(-viewDir, surfaceNormal);
        float softbox = smoothstep(0.55, 0.96, refl.z) * smoothstep(-0.35, 0.45, -refl.y);
        float3 envGlint = float3(1.0, 0.995, 0.985) * (spec + fresnel * 0.42 + softbox * 0.09 * mirrorFactor);

        color += envGlint * wetSheenMask;
    }

    // Crisp subtle paper bevel at the very edge of the sheet.
    float2 edgeDistPx = min(sheetUV, 1.0 - sheetUV) * u.sheetRect.zw * u.viewportSize;
    float edgeHighlight = smoothstep(2.0, 0.0, min(edgeDistPx.x, edgeDistPx.y));
    color = mix(color, color * 0.93, edgeHighlight * 0.65);

    return float4(clamp(color, 0.0, 1.0), 1.0);
}
