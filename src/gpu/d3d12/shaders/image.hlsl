// Windows counterpart of src/render/shaders/image.metal.
// zenit-entry: vertex image_vertex_main
// zenit-entry: fragment image_fragment_main
// zenit-entry: fragment image_unmasked_fragment_main
struct Uniforms {
    float2 viewport_size; float scale_factor; uint clip_shape_kind;
    float4 clip_rect;
    float4 clip_radii; // TL, TR, BR, BL (logical px)
    uint clip_fill_rule; uint clip_point_count; uint clip_contour_count; uint clip_pad;
    uint4 clip_polygon_end_points[2]; float4 clip_polygon_points[16];
    float4 edge_fade_rect;
    float4 edge_fade_width;
    float4 edge_fade_clear;
    float4 edge_fade_strength;
    float4 edge_fade_uv_map;
};
cbuffer ImageParams : register(b0, space0) { Uniforms uniforms; };
cbuffer ZenitDrawInfo : register(b0, space4) { uint first_vertex; uint first_instance; uint2 reserved; };
struct ImageInstanceData {
    float4 rect; float4 uv_rect; float4 tint_color; float4 transform_linear;
    float4 corner_radii; // TL, TR, BR, BL (logical px; a rounded layer's mask)
    float2 transform_translation; float opacity; float source_premultiplied;
    float4 sampling; // xy = max sampled UV (unused here), zw = padding
    float4 rect_clip;
};
StructuredBuffer<ImageInstanceData> instances : register(t1, space0);
Texture2D<float4> image_texture : register(t0, space1);
SamplerState image_sampler : register(s0, space2);
struct ImageVertexOutput {
    float4 position : SV_Position; float2 uv : TEXCOORD0; float2 local_pos : TEXCOORD1;
    float2 size : TEXCOORD2; float2 screen_pos : TEXCOORD3; float4 rect_clip : TEXCOORD4;
    nointerpolation float4 tint_color : TEXCOORD5;
    nointerpolation float2 material : TEXCOORD6; // opacity, premultiplied source
    nointerpolation float4 corner_radii : TEXCOORD7; // TL, TR, BR, BL (logical px)
};
uint get_clip_end(Uniforms data, uint i) { return data.clip_polygon_end_points[i / 4][i % 4]; }
float2 get_clip_point(Uniforms data, uint i) { float4 pair = data.clip_polygon_points[i / 2]; return i % 2 == 0 ? pair.xy : pair.zw; }
float sdf_rounded_rect_image(float2 p, float2 size, float radius) {
    float2 d = abs(p) - size + radius;
    return min(max(d.x, d.y), 0.0) + length(max(d, float2(0,0))) - radius;
}

/// Overflow clip with per-corner radii (TL, TR, BR, BL): the quadrant picks the corner, so a
/// uniform radius evaluates exactly as the single-radius distance.
float sdf_rounded_rect_corners_image(float2 p, float2 size, float4 radii) {
    const float r = (p.x < 0.0) ? ((p.y < 0.0) ? radii.x : radii.w) : ((p.y < 0.0) ? radii.y : radii.z);
    return sdf_rounded_rect_image(p, size, r);
}

float sdf_ellipse_image(float2 p, float2 radius_xy) {
    float2 q = p / max(radius_xy, float2(0.001,0.001));
    return length(q) - 1.0;
}

float point_segment_distance_image(float2 p, float2 a, float2 b) {
    const float2 ab = b - a;
    const float denom = max(dot(ab, ab), 0.0001);
    const float t = clamp(dot(p - a, ab) / denom, 0.0, 1.0);
    return length(p - (a + ab * t));
}

bool polygon_contains_image(float2 p, Uniforms uniforms, uint count, uint contour_count) {
    if (uniforms.clip_fill_rule == 0u) {
        bool inside = false;
        uint contour_start = 0u;
        for (uint contour = 0u; contour < contour_count; contour++) {
            const uint contour_end = min(get_clip_end(uniforms, contour), count);
            if (contour_end <= contour_start + 1u) {
                contour_start = contour_end;
                continue;
            }
            for (uint i = contour_start; i < contour_end; i++) {
                const uint next = (i + 1u < contour_end) ? (i + 1u) : contour_start;
                const float2 a = get_clip_point(uniforms, i) * uniforms.scale_factor;
                const float2 b = get_clip_point(uniforms, next) * uniforms.scale_factor;
                const float dy = b.y - a.y;
                const float denom = abs(dy) < 0.0001 ? (dy < 0.0 ? -0.0001 : 0.0001) : dy;
                const bool intersects = ((a.y > p.y) != (b.y > p.y)) &&
                    (p.x < (b.x - a.x) * (p.y - a.y) / denom + a.x);
                if (intersects) inside = !inside;
            }
            contour_start = contour_end;
        }
        return inside;
    }
    int winding = 0;
    uint contour_start = 0u;
    for (uint contour = 0u; contour < contour_count; contour++) {
        const uint contour_end = min(get_clip_end(uniforms, contour), count);
        if (contour_end <= contour_start + 1u) {
            contour_start = contour_end;
            continue;
        }
        for (uint i = contour_start; i < contour_end; i++) {
            const uint next = (i + 1u < contour_end) ? (i + 1u) : contour_start;
            const float2 a = get_clip_point(uniforms, i) * uniforms.scale_factor;
            const float2 b = get_clip_point(uniforms, next) * uniforms.scale_factor;
            if (a.y <= p.y) {
                if (b.y > p.y) {
                    const float cross = (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y);
                    if (cross > 0.0) winding += 1;
                }
            } else if (b.y <= p.y) {
                const float cross = (b.x - a.x) * (p.y - a.y) - (p.x - a.x) * (b.y - a.y);
                if (cross < 0.0) winding -= 1;
            }
        }
        contour_start = contour_end;
    }
    return winding != 0;
}

float rect_clip_alpha(float2 screen_pos, float4 rect_clip, float scale_factor) {
    if (rect_clip.z < 0.0 || rect_clip.w < 0.0) {
        return 1.0;
    }

    const float2 clip_center = (rect_clip.xy + rect_clip.zw * 0.5) * scale_factor;
    const float2 clip_size = rect_clip.zw * scale_factor * 0.5;
    const float clip_sdf = sdf_rounded_rect_image(screen_pos - clip_center, clip_size, 0.0);
    const float clip_aa = max((abs(ddx_fine(clip_sdf)) + abs(ddy_fine(clip_sdf))) * 0.5, 0.5);
    return smoothstep(clip_aa, -clip_aa, clip_sdf);
}

float shape_clip_alpha(float2 screen_pos, Uniforms uniforms) {
    if (uniforms.clip_shape_kind == 0u) {
        return 1.0;
    }

    const float2 clip_center = (uniforms.clip_rect.xy + uniforms.clip_rect.zw * 0.5) * uniforms.scale_factor;
    const float2 clip_size = uniforms.clip_rect.zw * uniforms.scale_factor * 0.5;
    float clip_sdf = 1.0;
    if (uniforms.clip_shape_kind == 1u) {
        const float4 clip_radii = uniforms.clip_radii * uniforms.scale_factor;
        clip_sdf = sdf_rounded_rect_corners_image(screen_pos - clip_center, clip_size, clip_radii);
    } else if (uniforms.clip_shape_kind == 2u) {
        clip_sdf = sdf_ellipse_image(screen_pos - clip_center, clip_size);
    } else if (uniforms.clip_shape_kind == 3u) {
        const uint count = min(uniforms.clip_point_count, 32u);
        const uint contour_count = min(uniforms.clip_contour_count, 8u);
        if (count < 3u || contour_count == 0u) {
            return 1.0;
        }
        const float2 polygon_pos = screen_pos - uniforms.clip_rect.xy * uniforms.scale_factor;
        const bool inside = polygon_contains_image(polygon_pos, uniforms, count, contour_count);
        float min_dist = asfloat(0x7f800000u);
        uint contour_start = 0u;
        for (uint contour = 0u; contour < contour_count; contour++) {
            const uint contour_end = min(get_clip_end(uniforms, contour), count);
            if (contour_end <= contour_start + 1u) {
                contour_start = contour_end;
                continue;
            }
            for (uint i = contour_start; i < contour_end; i++) {
                const uint next = (i + 1u < contour_end) ? (i + 1u) : contour_start;
                const float2 a = get_clip_point(uniforms, i) * uniforms.scale_factor;
                const float2 b = get_clip_point(uniforms, next) * uniforms.scale_factor;
                min_dist = min(min_dist, point_segment_distance_image(polygon_pos, a, b));
            }
            contour_start = contour_end;
        }
        const float clip_aa = max(length(float2(ddx_fine(screen_pos.x), ddy_fine(screen_pos.y))) * 0.5, 0.75);
        const float signed_dist = inside ? -min_dist : min_dist;
        return smoothstep(clip_aa, -clip_aa, signed_dist);
    }
    const float clip_aa = max((abs(ddx_fine(clip_sdf)) + abs(ddy_fine(clip_sdf))) * 0.5, 0.5);
    return smoothstep(clip_aa, -clip_aa, clip_sdf);
}

float clip_alpha(float2 screen_pos, float4 rect_clip, Uniforms uniforms) {
    return rect_clip_alpha(screen_pos, rect_clip, uniforms.scale_factor) * shape_clip_alpha(screen_pos, uniforms);
}

float edge_fade_ramp(float d, float clear_px, float fade_px, float strength) {
    if (strength <= 0.0 || (fade_px <= 0.0 && clear_px <= 0.0)) return 1.0;
    float ramp;
    if (d <= clear_px) {
        ramp = 0.0;
    } else if (fade_px <= 0.0) {
        ramp = 1.0;
    } else {
        float t = clamp((d - clear_px) / max(fade_px, 1e-4), 0.0, 1.0);
        ramp = t * t * (3.0 - 2.0 * t);
    }
    return 1.0 - strength * (1.0 - ramp);
}

float edge_fade_coverage(float2 quad_local_pos, Uniforms u) {
    if (u.edge_fade_rect.z <= 0.0 || u.edge_fade_rect.w <= 0.0) return 1.0;
    float d_top    = quad_local_pos.y - u.edge_fade_rect.y;
    float d_right  = (u.edge_fade_rect.x + u.edge_fade_rect.z) - quad_local_pos.x;
    float d_bottom = (u.edge_fade_rect.y + u.edge_fade_rect.w) - quad_local_pos.y;
    float d_left   = quad_local_pos.x - u.edge_fade_rect.x;
    return edge_fade_ramp(d_top,    u.edge_fade_clear.x, u.edge_fade_width.x, u.edge_fade_strength.x)
         * edge_fade_ramp(d_right,  u.edge_fade_clear.y, u.edge_fade_width.y, u.edge_fade_strength.y)
         * edge_fade_ramp(d_bottom, u.edge_fade_clear.z, u.edge_fade_width.z, u.edge_fade_strength.z)
         * edge_fade_ramp(d_left,   u.edge_fade_clear.w, u.edge_fade_width.w, u.edge_fade_strength.w);
}

// ============================================================================
// Vertex shader
// ============================================================================

ImageVertexOutput image_vertex_main(uint vertex_id : SV_VertexID, uint instance_id : SV_InstanceID) {
    ImageVertexOutput result;

    ImageInstanceData inst = instances[instance_id + first_instance];

    float2 corners[4] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 1.0)
    };

    uint indices[6] = {0, 1, 2, 1, 3, 2};
    uint corner_index = indices[vertex_id + first_vertex];
    float2 corner = corners[corner_index];

    float s = uniforms.scale_factor;
    float2 local_pos = inst.rect.xy + corner * inst.rect.zw;
    float2 logical_pos = float2(
        inst.transform_linear.x * local_pos.x + inst.transform_linear.z * local_pos.y + inst.transform_translation.x,
        inst.transform_linear.y * local_pos.x + inst.transform_linear.w * local_pos.y + inst.transform_translation.y
    );
    float2 pixel_pos = logical_pos * s;
    float2 center_local = inst.rect.xy + inst.rect.zw * 0.5;

    float2 ndc = (pixel_pos / uniforms.viewport_size) * 2.0 - 1.0;
    ndc.y = -ndc.y;

    result.position = float4(ndc, 0.0, 1.0);

    // Texture coordinate interpolation
    result.uv = lerp(inst.uv_rect.xy, inst.uv_rect.zw, corner);

    // SDF clip local coords stay in untransformed space, corners follow content not
    // screen AABB.
    result.local_pos = (local_pos - center_local) * s;
    result.size = inst.rect.zw * s * 0.5;
    result.screen_pos = pixel_pos;
    result.rect_clip = inst.rect_clip;

    // Per-instance properties are constant across the quad. Fetch once per
    // vertex instead of re-reading structured storage for every sampled pixel.
    result.tint_color = inst.tint_color;
    result.material = float2(inst.opacity, inst.source_premultiplied);
    result.corner_radii = inst.corner_radii;

    return result;
}

// ============================================================================
// Fragment shader
// ============================================================================

float4 image_fragment_impl(ImageVertexOutput input, bool unmasked) {
    Uniforms clip_uniforms = uniforms;
    if (unmasked) clip_uniforms.clip_shape_kind = 0u;
    const float4 corner_radii = input.corner_radii * uniforms.scale_factor;

    // Sample texture
    float4 color = image_texture.Sample(image_sampler, input.uv);

    // Tint
    color *= input.tint_color;

    float coverage = 1.0;

    // Corner clip
    if (any(corner_radii > 0.0)) {
        float sdf = sdf_rounded_rect_corners_image(input.local_pos, input.size, corner_radii);
        float aa = (abs(ddx_fine(sdf)) + abs(ddy_fine(sdf))) * 0.5;
        coverage *= smoothstep(aa, -aa, sdf);
    }

    coverage *= clip_alpha(input.screen_pos, input.rect_clip, clip_uniforms);
    if (uniforms.edge_fade_rect.z > 0.0 && uniforms.edge_fade_rect.w > 0.0) {
        float2 quad_local_pos = (input.local_pos + input.size) / max(uniforms.scale_factor, 1e-4);
        coverage *= edge_fade_coverage(quad_local_pos, uniforms);
    }
    coverage *= input.material.x;

    if (input.material.y > 0.5) {
        color *= coverage;
    } else {
        color.a *= coverage;
        color.rgb *= color.a;
    }

    if (color.a < 0.001) {
        discard;
    }
    return color;
}

float4 image_fragment_main(ImageVertexOutput input) : SV_Target {
    return image_fragment_impl(input, false);
}
float4 image_unmasked_fragment_main(ImageVertexOutput input) : SV_Target {
    return image_fragment_impl(input, true);
}
