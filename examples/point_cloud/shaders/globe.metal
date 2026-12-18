// The demo's globe / Murdoch III material for the point layer. Records are
// geographic: x = longitude deg, y = latitude deg, z = altitude in meters.
// Projection math mirrors geo.zig; HLSL twin: globe.hlsl.

constant float PI = 3.14159265358979;

// Twin of GlobeUniforms in globe.zig.
struct Globe {
    float4x4 model;        // globe orientation
    float4 murdoch;        // n, rho_c, rho_0, lon0 (radians)
    float2 map_center;
    float map_scale;
    float morph;           // 0 = globe, 1 = Murdoch map
    float4 eye;            // xyz camera (world), w = altitude scale (radii per meter)
    float4 ocean_color;
    float4 atmosphere_color;
};

static float3 globe_pos(float lon_deg, float lat_deg, float alt, constant Globe& G) {
    float lon = lon_deg * (PI / 180.0);
    float lat = lat_deg * (PI / 180.0);
    float h = alt * G.eye.w;
    float cl = cos(lat);
    float3 s = (G.model * float4(float3(cl * sin(lon), sin(lat), cl * cos(lon)) * (1.0 + h), 1.0)).xyz;
    if (G.morph <= 0.0) return s;
    float dl = lon - G.murdoch.w;
    dl -= 2.0 * PI * floor((dl + PI) / (2.0 * PI));
    float rho = G.murdoch.y - lat;
    float th = G.murdoch.x * dl;
    float2 m = float2(rho * sin(th), G.murdoch.z - rho * cos(th));
    return mix(s, float3((m - G.map_center) * G.map_scale, 1.0 + h), G.morph);
}

// Exact horizon test for globe points (conservative, so it never removes a
// visible point; the backdrop's depth still resolves the rest). A point at
// radius r >= 1 can be seen from an eye at distance d iff its angle to the eye
// direction is below acos(1/d) + acos(1/r) (the grazing ray over the limb).
static bool below_horizon(float3 w, constant Globe& G) {
    if (G.morph > 0.0) return false;
    float d = length(G.eye.xyz);
    float r = max(length(w), 1.0);
    float cd = 1.0 / max(d, 1.0001);
    float cr = 1.0 / r;
    float lim = cd * cr - sqrt(max(0.0, 1.0 - cd * cd)) * sqrt(max(0.0, 1.0 - cr * cr));
    return dot(w, G.eye.xyz) / (r * d) < lim - 0.01;
}

// Volcanic ash: dark brown -> red -> orange -> pale yellow.
static float3 ash_ramp(float t) {
    float3 a = float3(0.35, 0.18, 0.10);
    float3 b = float3(0.95, 0.30, 0.08);
    float3 c = float3(1.00, 0.70, 0.20);
    float3 d = float3(1.00, 0.97, 0.75);
    if (t < 0.33) return mix(a, b, t / 0.33);
    if (t < 0.66) return mix(b, c, (t - 0.33) / 0.33);
    return mix(c, d, (t - 0.66) / 0.34);
}

static float4 globe_color(PlPoint p, constant PlDraw& D) {
    if (D.color_mode != 16) return pl_color(p, D);
    float t = pl_ramp(pl_value(p), D.value_range);
    return pl_finish(ash_ramp(t), D.alpha * mix(0.25, 1.0, t), p, D);
}

vertex PlSprite globe_points_vs(uint vid [[vertex_id]],
                                const device PlPoint* pts [[buffer(3)]],
                                constant PlLayer& L [[buffer(0)]],
                                constant PlDraw& D [[buffer(1)]],
                                constant Globe& G [[buffer(2)]]) {
    PlPoint p = pts[vid * D.stride];
    float3 w = globe_pos(p.x, p.y, p.z, G);
    return pl_sprite(below_horizon(w, G) ? PL_CULLED : pl_clip(w, L), globe_color(p, D), L, D);
}

fragment float4 globe_points_fs(PlSprite in [[stage_in]]) {
    return pl_sprite_color(in);
}

fragment float4 globe_round_fs(PlSprite in [[stage_in]], float2 uv [[point_coord]], constant PlDraw& D [[buffer(1)]]) {
    float mask = pl_round_mask(uv, D);
    if (mask <= 0.0) discard_fragment();
    return pl_sprite_color(in) * mask;
}

// Aircraft: the value is a compass heading.
vertex PlArrow globe_arrows_vs(uint vid [[vertex_id]],
                               const device PlPoint* pts [[buffer(3)]],
                               constant PlLayer& L [[buffer(0)]],
                               constant PlDraw& D [[buffer(1)]],
                               constant Globe& G [[buffer(2)]]) {
    PlPoint p = pts[vid / 3 * D.stride];
    float3 w = globe_pos(p.x, p.y, p.z, G);
    float4 c0 = pl_clip(w, L);
    // Project a point a little ahead along the heading.
    float heading = pl_value(p) * 2.0 * PI;
    float ahead_lon = sin(heading) * 0.05 / max(cos(p.y * PI / 180.0), 0.05);
    float4 c1 = pl_clip(globe_pos(p.x + ahead_lon, p.y + cos(heading) * 0.05, p.z, G), L);
    float2 forward = (c1.xy / c1.w - c0.xy / c0.w) * L.half_viewport_px;
    return pl_arrow(below_horizon(w, G) ? PL_CULLED : c0, forward, vid % 3, globe_color(p, D), L, D);
}

fragment float4 globe_arrows_fs(PlArrow in [[stage_in]]) {
    return in.color;
}

// Globe body: one full-screen triangle, ray/sphere intersection per pixel.
// Writes ocean shading plus depth so points on the far hemisphere are occluded,
// and an atmosphere rim outside the disc.
struct BackdropOut {
    float4 pos [[position]];
    float2 ndc;
};

vertex BackdropOut globe_backdrop_vs(uint vid [[vertex_id]]) {
    float2 p = float2((vid == 1) ? 3.0 : -1.0, (vid == 2) ? 3.0 : -1.0);
    BackdropOut o;
    o.pos = float4(p, 0.0, 1.0);
    o.ndc = p;
    return o;
}

struct BackdropFrag {
    float4 color [[color(0)]];
    float depth [[depth(any)]];
};

fragment BackdropFrag globe_backdrop_fs(BackdropOut in [[stage_in]],
                                        constant PlLayer& L [[buffer(0)]],
                                        constant Globe& G [[buffer(2)]]) {
    float2 ndc = float2(in.ndc.x / L.clip_fix_x, in.ndc.y); // undo the aspect fix before unprojecting
    float4 n4 = L.inv_view_proj * float4(ndc, 0.0, 1.0);
    float4 f4 = L.inv_view_proj * float4(ndc, 1.0, 1.0);
    float3 ro = n4.xyz / n4.w;
    float3 rd = normalize(f4.xyz / f4.w - ro);
    float b = dot(ro, rd);
    float c = dot(ro, ro) - 1.0;
    float disc = b * b - c;
    float fade = 1.0 - saturate(G.morph);
    BackdropFrag o;
    o.depth = 0.999999;
    if (disc > 0.0 && -b - sqrt(disc) > 0.0) {
        float3 hit = ro + rd * (-b - sqrt(disc));
        float3 n = normalize(hit);
        float lambert = saturate(dot(n, normalize(-rd + float3(0.3, 0.4, 0.0))));
        float facing = 1.0 - saturate(dot(n, -rd));
        float3 col = G.ocean_color.rgb * (0.45 + 0.55 * lambert) + G.atmosphere_color.rgb * (facing * facing * facing * 0.8);
        // Bias the depth slightly *into* the sphere so surface points (alt 0) win.
        float4 clip = pl_clip(hit * 0.998, L);
        o.color = float4(col * fade, fade);
        if (G.morph <= 0.0) o.depth = clip.z / clip.w;
        return o;
    }
    // Atmosphere glow around the limb.
    float closest = sqrt(max(c - b * b + 1.0, 0.0)); // distance of ray to center
    float g = saturate(1.0 - (closest - 1.0) / 0.08);
    if (g <= 0.0 || b > 0.0) discard_fragment();
    g = g * g * fade * G.atmosphere_color.a;
    o.color = float4(G.atmosphere_color.rgb * g, g);
    return o;
}
