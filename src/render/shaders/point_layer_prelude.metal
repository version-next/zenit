// Prelude of every point layer program: the built-in shapes (point_layer.metal)
// and application materials (zenit.addPointShader). HLSL twin:
// src/gpu/d3d12/shaders/point_layer_prelude.hlsl.
//
// Buffer slots: 0 = records, 1 = PlLayer, 2 = PlDraw, 3 = the application's
// constants. Vertex stages start at vertex 0 of instance 0; record index =
// (vertex id / vertices per record) * draw.stride.
#include <metal_stdlib>
using namespace metal;

struct PlPoint {
    float x;
    float y;
    float z;
    uint attr;    // value u16 | aux u8 << 16 | flags u8 << 24
};

// Twins of LayerUniforms / DrawUniforms in gpu_layer/types.zig.
struct PlLayer {
    float4x4 view_proj;
    float4x4 inv_view_proj;
    float2 half_viewport_px;
    float clip_fix_x;      // clip-space x correction for the real target aspect
    float px_scale;        // device pixels per logical pixel
};

struct PlDraw {
    float4 color;
    float4 highlight;
    float2 value_range;
    float2 z_range;
    float size_px;
    uint shape;
    uint color_mode;       // 0 flat, 1 turbo, 2 turbo over z, 3 category, 16.. app
    uint stride;
    float alpha;
    float glow;
    uint2 pad;
};

// Outside the clip volume: the primitive is never rasterized.
constant float4 PL_CULLED = float4(2.0, 2.0, 2.0, 1.0);

static float4 pl_clip(float3 world, constant PlLayer& L) {
    float4 c = L.view_proj * float4(world, 1.0);
    c.x *= L.clip_fix_x;
    return c;
}

static float pl_value(PlPoint p) { return float(p.attr & 0xffffu) / 65535.0; }
static uint pl_aux(PlPoint p) { return (p.attr >> 16) & 0xffu; }
static bool pl_highlighted(PlPoint p) { return ((p.attr >> 24) & 1u) != 0u; }

static float pl_ramp(float v, float2 range) {
    return saturate((v - range.x) / max(range.y - range.x, 1e-6));
}

static float3 pl_turbo(float t) {
    t = saturate(t);
    const float4 kr = float4(0.13572138, 4.61539260, -42.66032258, 132.13108234);
    const float4 kg = float4(0.09140261, 2.19418839, 4.84296658, -14.18503333);
    const float4 kb = float4(0.10667330, 12.64194608, -60.58204836, 110.36276771);
    const float2 kr2 = float2(-152.94239396, 59.28637943);
    const float2 kg2 = float2(4.27729857, 2.82956604);
    const float2 kb2 = float2(-89.90310912, 27.34824973);
    float4 v4 = float4(1.0, t, t * t, t * t * t);
    float2 v2 = v4.zw * v4.z;
    return saturate(float3(dot(v4, kr) + dot(v2, kr2), dot(v4, kg) + dot(v2, kg2), dot(v4, kb) + dot(v2, kb2)));
}

static float3 pl_category(uint k) {
    switch (k & 7u) {
        case 0: return float3(0.40, 0.80, 1.00);
        case 1: return float3(0.55, 0.95, 0.55);
        case 2: return float3(1.00, 0.85, 0.35);
        case 3: return float3(0.95, 0.55, 1.00);
        case 4: return float3(1.00, 0.60, 0.40);
        case 5: return float3(0.60, 0.70, 1.00);
        case 6: return float3(0.85, 0.85, 0.85);
        default: return float3(0.50, 1.00, 0.90);
    }
}

// Highlight, opacity and premultiplication on top of a material's own color.
static float4 pl_finish(float3 rgb, float a, PlPoint p, constant PlDraw& D) {
    a *= D.color.a;
    if (pl_highlighted(p)) { rgb = D.highlight.rgb; a = max(a, D.highlight.a); }
    return saturate(float4(rgb * a, a));
}

// Premultiplied color of a record under the built-in color modes.
static float4 pl_color(PlPoint p, constant PlDraw& D) {
    float3 rgb;
    switch (D.color_mode) {
        case 1: rgb = pl_turbo(pl_ramp(pl_value(p), D.value_range)); break;
        case 2: rgb = pl_turbo(pl_ramp(p.z, D.z_range)); break;
        case 3: rgb = pl_category(pl_aux(p)); break;
        default: rgb = D.color.rgb; break;
    }
    return pl_finish(rgb, D.alpha, p, D);
}

// Kept minimal on purpose: on tile-based GPUs every point's vertex output is
// written to the parameter buffer and read back per tile, so with ~1M points
// per frame the varying size, not shader math, bounds throughput. Color is
// packed premultiplied RGBA8.
struct PlSprite {
    float4 pos [[position]];
    float size [[point_size]];
    uint rgba [[flat]];
};

// `color` is premultiplied; fully transparent records are dropped.
static PlSprite pl_sprite(float4 clip, float4 color, constant PlLayer& L, constant PlDraw& D) {
    PlSprite o;
    o.pos = color.a > 0.0 ? clip : PL_CULLED;
    o.size = max(1.0, D.size_px * L.px_scale);
    o.rgba = pack_float_to_unorm4x8(color);
    return o;
}

static float4 pl_sprite_color(PlSprite in) { return unpack_unorm4x8_to_float(in.rgba); }

// Round sprites: 0 outside the disc; inside 1, or a soft falloff for glow.
static float pl_round_mask(float2 uv, constant PlDraw& D) {
    float2 q = uv * 2.0 - 1.0;
    float f = 1.0 - dot(q, q);
    if (f < 0.0) return 0.0;
    return D.glow > 0.0 ? f * f : 1.0;
}

struct PlArrow {
    float4 pos [[position]];
    float4 color;          // premultiplied
};

// Screen-space triangle around `clip`, pointing along `forward` (pixels).
static PlArrow pl_arrow(float4 clip, float2 forward, uint corner, float4 color, constant PlLayer& L, constant PlDraw& D) {
    float len = length(forward);
    float2 fwd = len > 1e-12 ? forward / len : float2(0.0, 1.0);
    float2 side = float2(fwd.y, -fwd.x);
    const float2 shape[3] = { float2(0.0, 1.0), float2(-0.6, -0.8), float2(0.6, -0.8) };
    float2 v = shape[corner] * (D.size_px * L.px_scale);
    PlArrow o;
    o.pos = clip;
    o.pos.xy += (fwd * v.y + side * v.x) / L.half_viewport_px * clip.w;
    if (clip.w <= 0.0) o.pos = PL_CULLED;
    o.color = color;
    return o;
}
