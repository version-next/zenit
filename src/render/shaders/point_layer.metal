// Built-in point layer shapes (after point_layer_prelude.metal).
// HLSL twin: src/gpu/d3d12/shaders/point_layer.hlsl.

vertex PlSprite pl_points_vs(uint vid [[vertex_id]],
                             const device PlPoint* pts [[buffer(3)]],
                             constant PlLayer& L [[buffer(0)]],
                             constant PlDraw& D [[buffer(1)]]) {
    PlPoint p = pts[vid * D.stride];
    return pl_sprite(pl_clip(float3(p.x, p.y, p.z), L), pl_color(p, D), L, D);
}

// Square sprites: no discard in the shader, so opaque draws keep hidden-surface
// removal / early depth on tile-based GPUs.
fragment float4 pl_points_fs(PlSprite in [[stage_in]]) {
    return pl_sprite_color(in);
}

// Round sprites (optional soft falloff for glow).
fragment float4 pl_points_round_fs(PlSprite in [[stage_in]],
                                   float2 uv [[point_coord]],
                                   constant PlDraw& D [[buffer(1)]]) {
    float mask = pl_round_mask(uv, D);
    if (mask <= 0.0) discard_fragment();
    return pl_sprite_color(in) * mask;
}

// Arrows: the value is a heading in the xy plane, clockwise from +y.
vertex PlArrow pl_arrows_vs(uint vid [[vertex_id]],
                            const device PlPoint* pts [[buffer(3)]],
                            constant PlLayer& L [[buffer(0)]],
                            constant PlDraw& D [[buffer(1)]]) {
    PlPoint p = pts[vid / 3 * D.stride];
    float heading = pl_value(p) * 6.28318530717959;
    float4 c = pl_clip(float3(p.x, p.y, p.z), L);
    // Derivative of the projected position along the heading, times w^2 > 0.
    float4 d = L.view_proj * float4(sin(heading), cos(heading), 0.0, 0.0);
    d.x *= L.clip_fix_x;
    float2 forward = (d.xy * c.w - c.xy * d.w) * L.half_viewport_px;
    return pl_arrow(c, forward, vid % 3, pl_color(p, D), L, D);
}

fragment float4 pl_arrows_fs(PlArrow in [[stage_in]]) {
    return in.color;
}
