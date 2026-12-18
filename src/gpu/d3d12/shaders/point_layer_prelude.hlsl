// Prelude of every point layer program: the built-in shapes (point_layer.hlsl)
// and application materials (zenit.addPointShader). Metal twin:
// src/render/shaders/point_layer_prelude.metal. Compiled by D3DCompile and, for
// Vulkan/OpenGL, by glslc.
//
// Slots: t3 = records, b0 = L, b1 = D, b2 = the application's constants, all in
// space0. There are no point sprites here: a sprite is six vertices, record =
// vid / 6, corner = vid % 6. Draws start at vertex 0 of instance 0.
struct PlPoint {
    float x;
    float y;
    float z;
    uint attr;    // value u16 | aux u8 << 16 | flags u8 << 24
};

// Twins of LayerUniforms / DrawUniforms in gpu_layer/types.zig. Matrices are
// spelled as columns: no compiler's matrix layout rules are involved.
struct PlLayer {
    float4 view_proj[4];
    float4 inv_view_proj[4];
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

StructuredBuffer<PlPoint> pl_points : register(t3, space0);
cbuffer PlLayerBlock : register(b0, space0) { PlLayer L; };
cbuffer PlDrawBlock : register(b1, space0) { PlDraw D; };

// Outside the clip volume: the primitive is never rasterized.
static const float4 PL_CULLED = float4(2.0, 2.0, 2.0, 1.0);

float4 pl_mul(float4 columns[4], float4 v) {
    return columns[0] * v.x + columns[1] * v.y + columns[2] * v.z + columns[3] * v.w;
}

float4 pl_clip(float3 world) {
    float4 c = pl_mul(L.view_proj, float4(world, 1.0));
    c.x *= L.clip_fix_x;
    return c;
}

float pl_value(PlPoint p) { return float(p.attr & 0xffffu) / 65535.0; }
uint pl_aux(PlPoint p) { return (p.attr >> 16) & 0xffu; }
bool pl_highlighted(PlPoint p) { return ((p.attr >> 24) & 1u) != 0u; }

float pl_ramp(float v, float2 range) {
    return saturate((v - range.x) / max(range.y - range.x, 1e-6));
}

float3 pl_turbo(float t) {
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

float3 pl_category(uint k) {
    k &= 7u;
    if (k == 0u) return float3(0.40, 0.80, 1.00);
    if (k == 1u) return float3(0.55, 0.95, 0.55);
    if (k == 2u) return float3(1.00, 0.85, 0.35);
    if (k == 3u) return float3(0.95, 0.55, 1.00);
    if (k == 4u) return float3(1.00, 0.60, 0.40);
    if (k == 5u) return float3(0.60, 0.70, 1.00);
    if (k == 6u) return float3(0.85, 0.85, 0.85);
    return float3(0.50, 1.00, 0.90);
}

// Highlight, opacity and premultiplication on top of a material's own color.
float4 pl_finish(float3 rgb, float a, PlPoint p) {
    a *= D.color.a;
    if (pl_highlighted(p)) { rgb = D.highlight.rgb; a = max(a, D.highlight.a); }
    return saturate(float4(rgb * a, a));
}

// Premultiplied color of a record under the built-in color modes.
float4 pl_color(PlPoint p) {
    float3 rgb = D.color.rgb;
    if (D.color_mode == 1u) rgb = pl_turbo(pl_ramp(pl_value(p), D.value_range));
    else if (D.color_mode == 2u) rgb = pl_turbo(pl_ramp(p.z, D.z_range));
    else if (D.color_mode == 3u) rgb = pl_category(pl_aux(p));
    return pl_finish(rgb, D.alpha, p);
}

struct PlSprite {
    float4 pos : SV_Position;
    nointerpolation float4 color : TEXCOORD0; // premultiplied
    float2 uv : TEXCOORD1;                    // 0..1, y down (Metal's point_coord)
};

// `color` is premultiplied; fully transparent records are dropped. `corner` is
// the vertex within the sprite (0..5).
PlSprite pl_sprite(float4 clip, uint corner, float4 color) {
    float2 uv = float2((corner == 1u || corner == 4u || corner == 5u) ? 1.0 : 0.0,
                       (corner == 2u || corner == 3u || corner == 5u) ? 1.0 : 0.0);
    float size = max(1.0, D.size_px * L.px_scale);
    PlSprite o;
    o.pos = clip;
    o.pos.xy += float2(uv.x - 0.5, 0.5 - uv.y) * size / L.half_viewport_px * clip.w;
    if (clip.w <= 0.0 || color.a <= 0.0) o.pos = PL_CULLED;
    o.color = color;
    o.uv = uv;
    return o;
}

float4 pl_sprite_color(PlSprite input) { return input.color; }

// Round sprites: 0 outside the disc; inside 1, or a soft falloff for glow.
float pl_round_mask(float2 uv) {
    float2 q = uv * 2.0 - 1.0;
    float f = 1.0 - dot(q, q);
    if (f < 0.0) return 0.0;
    return D.glow > 0.0 ? f * f : 1.0;
}

struct PlArrow {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;                 // premultiplied
};

// Screen-space triangle around `clip`, pointing along `forward` (pixels).
PlArrow pl_arrow(float4 clip, float2 forward, uint corner, float4 color) {
    float len = length(forward);
    float2 fwd = len > 1e-12 ? forward / max(len, 1e-12) : float2(0.0, 1.0);
    float2 side = float2(fwd.y, -fwd.x);
    float2 shape = corner == 0u ? float2(0.0, 1.0) : (corner == 1u ? float2(-0.6, -0.8) : float2(0.6, -0.8));
    float2 v = shape * (D.size_px * L.px_scale);
    PlArrow o;
    o.pos = clip;
    o.pos.xy += (fwd * v.y + side * v.x) / L.half_viewport_px * clip.w;
    if (clip.w <= 0.0) o.pos = PL_CULLED;
    o.color = color;
    return o;
}
