//! Paint-item admission for CPU damage patches (src/zenit_app/cpu_patch.zig).
//! Backend-neutral: it only reads paint items, so the app consults it on every
//! backend. The raster that executes admitted batches is backend code
//! (gpu.Backend.cpu_flat; Metal: src/gpu/metal/cpu_flat.zig).
const std = @import("std");

/// Paint-item level admission for items a patch must draw. Icons are admitted
/// here when snapped and unrotated; the raster still rejects a mask that does
/// not land 1:1 on the pixel grid. Clips may be rect
/// or rounded rect; single outer box shadows are drawn; effects, images,
/// paths, dual/inset shadows and noise are rejected.
pub fn supportedItem(item: anytype) bool {
    if (item.use_draw_transform or item.blend_mode != 0) return false;
    return switch (item.kind) {
        .none => true,
        .rect, .gradient => blk: {
            if (!std.math.isFinite(item.stroke_width) or item.stroke_width < 0 or item.noise_intensity != 0 or
                item.shadow_blur != 0 or item.shape_kind != 0) break :blk false;
            var bordered = item.stroke_width > 0;
            for (item.border_widths) |width| {
                if (!std.math.isFinite(width) or width < 0) break :blk false;
                bordered = bordered or width > 0;
            }
            if (bordered and item.kind == .gradient) break :blk false;
            if (item.kind == .gradient and (item.gradient_direction > 2 or item.gradient_extend_mode != 0 or item.mg_stop_count > 16)) break :blk false;
            break :blk true;
        },
        .image => item.icon_rep_ptr != null and item.icon_snap and item.rotate == 0 and item.icon_corner_clip_radius == 0 and
            item.image_opacity >= 0 and item.image_opacity <= 1,
        .shadow => item.shadow_blur > 0 and std.math.isFinite(item.shadow_blur) and item.shape_kind == 0 and
            item.shadow2_color.a == 0 and item.shadow_secondary_color.a == 0 and item.noise_mode == 0 and item.stroke_width == 0,
        .text => std.math.isFinite(item.text_fade_dx0) and std.math.isFinite(item.text_fade_dx1) and
            item.text_raster_policy == 0,
        .control => switch (item.control_kind) {
            .push_clip => item.clip_shape_kind <= 1,
            .pop_clip => true,
            else => false,
        },
        else => false,
    };
}
