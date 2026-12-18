// Built-in point layer shapes (after the prelude below). Hand port of
// src/render/shaders/point_layer_prelude.metal + point_layer.metal.
// zenit-prelude: point_layer_prelude.hlsl
// ported-from-metal-sha256: 7eb9529ae34fdd50fc18b714c249ebd8eb8fad306622b5c167d501525a8fa6b4
// zenit-entry: vertex pl_points_vs
// zenit-entry: fragment pl_points_fs
// zenit-entry: fragment pl_points_round_fs
// zenit-entry: vertex pl_arrows_vs
// zenit-entry: fragment pl_arrows_fs

PlSprite pl_points_vs(uint vid : SV_VertexID) {
    PlPoint p = pl_points[vid / 6 * D.stride];
    return pl_sprite(pl_clip(float3(p.x, p.y, p.z)), vid % 6, pl_color(p));
}

float4 pl_points_fs(PlSprite input) : SV_Target0 {
    return pl_sprite_color(input);
}

// Round sprites (optional soft falloff for glow).
float4 pl_points_round_fs(PlSprite input) : SV_Target0 {
    float mask = pl_round_mask(input.uv);
    if (mask <= 0.0) discard;
    return pl_sprite_color(input) * mask;
}

// Arrows: the value is a heading in the xy plane, clockwise from +y.
PlArrow pl_arrows_vs(uint vid : SV_VertexID) {
    PlPoint p = pl_points[vid / 3 * D.stride];
    float heading = pl_value(p) * 6.28318530717959;
    float4 c = pl_clip(float3(p.x, p.y, p.z));
    // Derivative of the projected position along the heading, times w^2 > 0.
    float4 d = pl_mul(L.view_proj, float4(sin(heading), cos(heading), 0.0, 0.0));
    d.x *= L.clip_fix_x;
    float2 forward = (d.xy * c.w - c.xy * d.w) * L.half_viewport_px;
    return pl_arrow(c, forward, vid % 3, pl_color(p));
}

float4 pl_arrows_fs(PlArrow input) : SV_Target0 {
    return input.color;
}
