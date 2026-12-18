// Demo 4 (labs/e2ee-unlock-flow.html): E2EE ASCII Sweep GPU Post-Process Shader (Metal MSL)
// Faithful port of ASCII_SWEEP_WGSL:
//   - 5x5 packed 25-bit glyph bitmaps (10 luminance levels, 7-px cell pitch)
//   - 5-tap contrast contentGate (glyphs grow strictly over text & icon ink pixels)
//   - 2-row turbulence + per-cell jitter + 12Hz horizontal slice displacement
//   - Directional RGB chromatic aberration + 18Hz density flicker + 15Hz glyph churn
//   - Auto blend: alpha-over on light paper, additive phosphor glow on dark mode
#include <metal_stdlib>
using namespace metal;

struct AsciiSweepUniforms {
    // xy: resolution (phys px), z: time (s), w: progress (0..1 eased)
    float4 p0;
    // xy: dir (cos, sin), z: vis (0..1 settle fade), w: glyphPx (scale * dpr)
    float4 p1;
    // x: band (0.28), y: softness (0.45), z: trail (0.75), w: turbulence (0.50)
    float4 p2;
    // xyz: bgColor, w: bgLum
    float4 bg;
    // xyz: inkColor (#4ade80 / #16a34a), w: dpr
    float4 ink;
};

struct AsciiSweepVSOut {
    float4 position [[position]];
};

static inline float hash11(float p) {
    float q = fract(p * 0.1031f);
    q *= q + 33.33f;
    q *= q + q;
    return fract(q);
}

static inline float hash21(float2 p) {
    float2 q = fract(p * float2(123.34f, 456.21f));
    q += dot(q, q + 45.32f);
    return fract(q.x * q.y);
}

static inline float luma(float3 c) {
    return dot(c, float3(0.299f, 0.587f, 0.114f));
}

static inline float sampleGlyph5x5(uint gIdx, uint2 p) {
    constexpr uint glyphs[10] = {
        0u, 128u, 131200u, 14336u, 459200u,
        469440u, 4357252u, 18157905u, 11512810u, 15724526u
    };
    uint bits = glyphs[min(gIdx, 9u)];
    uint bitIndex = (4u - p.x) + 5u * p.y;
    return float((bits >> bitIndex) & 1u);
}

vertex AsciiSweepVSOut asciiSweepVertex(uint idx [[vertex_id]]) {
    constexpr float2 pts[3] = {
        float2(-1.0f, -1.0f),
        float2( 3.0f, -1.0f),
        float2(-1.0f,  3.0f)
    };
    AsciiSweepVSOut out;
    out.position = float4(pts[idx], 0.0f, 1.0f);
    return out;
}

fragment float4 asciiSweepFragment(
    AsciiSweepVSOut inp [[stage_in]],
    constant AsciiSweepUniforms& u [[buffer(0)]],
    texture2d<float> texFrom [[texture(0)]],
    texture2d<float> texTo [[texture(1)]],
    sampler samp [[sampler(0)]]
) {
    float2 res = u.p0.xy;
    float t = u.p0.z;
    float prog = u.p0.w;
    float2 dir = u.p1.xy;
    float vis = u.p1.z;
    float glyphPx = u.p1.w;
    float band = u.p2.x;
    float softness = u.p2.y;
    float trail = u.p2.z;
    float turb = u.p2.w;
    float dpr = u.ink.w;

    float2 fragPx = inp.position.xy;
    float2 uv = fragPx / res;

    float spacing = 1.0f;
    float gridPitch = 5.0f + 2.0f * spacing;
    float cellPx = max(gridPitch * glyphPx, 1.0f);
    float2 cell = floor(fragPx / cellPx);
    float2 local = fract(fragPx / cellPx);
    float2 cellUv = (cell + 0.5f) * cellPx / res;

    float extent = max(0.5f * (abs(dir.x) + abs(dir.y)), 0.001f);
    float baseAxis = dot(cellUv - float2(0.5f), dir) / (2.0f * extent) + 0.5f;

    float rowSeed = hash11(floor(cell.y * 0.5f) * 19.19f + 3.7f);
    float cellSeed = hash21(cell);
    float axis = baseAxis + (rowSeed * 0.8f + cellSeed * 0.4f - 0.6f) * turb * band;

    float travel = 1.0f + band * (1.0f + trail) + turb * band;
    float head = prog * travel;
    float behind = head - axis;

    float feather = max(softness * band, 0.005f);
    float enter = smoothstep(0.0f, feather, behind);
    float leave = 1.0f - smoothstep(band, band + trail * band, behind);
    float asciiMask = enter * leave * vis;
    float swapT = smoothstep(band * 0.30f, band * 0.62f, behind);

    float glowSpan = band * (1.0f + trail) + feather;
    float aura = smoothstep(0.0f, feather, behind) * (1.0f - smoothstep(band * 0.65f, glowSpan, behind)) * vis;

    float sliceH = max(cellPx * 1.6f, 2.0f);
    float sliceIdx = floor(fragPx.y / sliceH);
    float sliceNoise = hash11(sliceIdx * 13.37f + floor(t * 12.0f) * 7.13f) * 2.0f - 1.0f;
    float displacePx = 11.0f * dpr;
    float2 dispUv = float2(sliceNoise * displacePx * asciiMask * 0.65f / res.x, 0.0f);

    float abPx = 4.5f * dpr * max(asciiMask, aura * 0.5f);
    float2 abUv = dir * (abPx / res);
    float2 sampleUv = clamp(uv + dispUv, float2(0.0f), float2(1.0f));

    float fR = texFrom.sample(samp, clamp(sampleUv + abUv, float2(0.0f), float2(1.0f)), level(0.0f)).r;
    float fG = texFrom.sample(samp, sampleUv, level(0.0f)).g;
    float fB = texFrom.sample(samp, clamp(sampleUv - abUv, float2(0.0f), float2(1.0f)), level(0.0f)).b;

    float tR = texTo.sample(samp, clamp(sampleUv + abUv, float2(0.0f), float2(1.0f)), level(0.0f)).r;
    float tG = texTo.sample(samp, sampleUv, level(0.0f)).g;
    float tB = texTo.sample(samp, clamp(sampleUv - abUv, float2(0.0f), float2(1.0f)), level(0.0f)).b;

    float3 baseCol = mix(float3(fR, fG, fB), float3(tR, tG, tB), swapT);

    float2 stepUv = (cellPx * 0.28f) / res;
    float3 c0 = mix(texFrom.sample(samp, cellUv, level(0.0f)).rgb, texTo.sample(samp, cellUv, level(0.0f)).rgb, swapT);
    float3 c1 = mix(texFrom.sample(samp, cellUv + float2(stepUv.x, 0.0f), level(0.0f)).rgb, texTo.sample(samp, cellUv + float2(stepUv.x, 0.0f), level(0.0f)).rgb, swapT);
    float3 c2 = mix(texFrom.sample(samp, cellUv - float2(stepUv.x, 0.0f), level(0.0f)).rgb, texTo.sample(samp, cellUv - float2(stepUv.x, 0.0f), level(0.0f)).rgb, swapT);
    float3 c3 = mix(texFrom.sample(samp, cellUv + float2(0.0f, stepUv.y), level(0.0f)).rgb, texTo.sample(samp, cellUv + float2(0.0f, stepUv.y), level(0.0f)).rgb, swapT);
    float3 c4 = mix(texFrom.sample(samp, cellUv - float2(0.0f, stepUv.y), level(0.0f)).rgb, texTo.sample(samp, cellUv - float2(0.0f, stepUv.y), level(0.0f)).rgb, swapT);

    float ink0 = abs(luma(c0) - u.bg.w);
    float inkPeak = max(ink0, max(max(abs(luma(c1) - u.bg.w), abs(luma(c2) - u.bg.w)), max(abs(luma(c3) - u.bg.w), abs(luma(c4) - u.bg.w))));
    float inkAmt = mix(ink0, inkPeak, 0.72f);
    float contentGate = smoothstep(0.055f, 0.14f, inkAmt);

    float flick = hash21(cell + float2(floor(t * 18.0f) * 1.31f, 0.0f));
    float densityGate = step(0.10f, flick + 0.25f * (1.0f - 0.35f));
    float churn = (hash21(cell + float2(0.0f, floor(t * 15.0f) * 2.17f)) - 0.5f) * 0.28f;

    float glyphNorm = clamp(inkAmt * 1.45f + churn, 0.0f, 0.999f);
    uint gIdx = uint(clamp(floor(glyphNorm * 9.0f) + 1.0f, 1.0f, 9.0f));

    float2 gCoord = local * gridPitch - float2(spacing);
    float onBit = 0.0f;
    if (gCoord.x >= 0.0f && gCoord.x < 5.0f && gCoord.y >= 0.0f && gCoord.y < 5.0f) {
        onBit = sampleGlyph5x5(gIdx, uint2(uint(floor(gCoord.x)), uint(floor(gCoord.y))));
    }

    float activeCell = asciiMask * contentGate * densityGate;
    float glyphMask = onBit * activeCell;

    float3 col = mix(baseCol, u.bg.rgb, 0.72f * activeCell * (1.0f - onBit));
    float cellBright = 0.74f + 0.26f * cellSeed;
    float3 glyphTint = mix(c0, u.ink.rgb, 0.80f) * cellBright;

    if (u.bg.w < 0.5f) {
        col = col + glyphTint * glyphMask * 1.15f;
        col = col + u.ink.rgb * contentGate * aura * 0.22f;
    } else {
        col = mix(col, glyphTint, clamp(glyphMask * 0.96f, 0.0f, 1.0f));
        col = mix(col, u.ink.rgb, clamp(contentGate * aura * 0.14f, 0.0f, 0.20f));
    }

    return float4(clamp(col, float3(0.0f), float3(1.0f)), 1.0f);
}
