//! Backend-neutral public types of the custom GPU layer. Nothing here names a
//! Metal/Vulkan/D3D type; the same API compiles against every backend.
const std = @import("std");
const mat4 = @import("mat4.zig");

/// One record, 16 bytes, as written by the producer into GPU memory.
///
/// `x`/`y`/`z` are world units: the built-in shapes transform them by
/// `View.view_proj` only, a custom material may read them any way it likes.
/// `attr` packs `value` (u16: color ramp input, or the heading of arrows),
/// `aux` (u8: category) and `flags` (u8: bit0 = highlight, the rest is free).
pub const Point = extern struct {
    x: f32,
    y: f32,
    z: f32,
    attr: u32,

    pub fn pack(value: u16, aux: u8, flags: u8) u32 {
        return @as(u32, value) | (@as(u32, aux) << 16) | (@as(u32, flags) << 24);
    }

    /// Heading in degrees for `.arrow`: 0 points to +y, 90 to +x.
    pub fn headingValue(deg: f32) u16 {
        const h = @mod(deg, 360.0);
        return @intFromFloat(@min(65535.0, h / 360.0 * 65535.0));
    }
};

comptime {
    std.debug.assert(@sizeOf(Point) == 16);
}

pub const Shape = enum(u32) { square = 0, round = 1, arrow = 2 };

pub const ColorMode = enum(u32) {
    flat = 0,
    /// Turbo ramp over `value_range`.
    turbo = 1,
    /// Turbo ramp over `z` in `z_range`.
    turbo_z = 2,
    /// 8-color palette by `aux`.
    category = 3,
    /// Values from `first_custom` on are the app's: a custom material's shader
    /// receives them unchanged. The built-in shapes draw them flat.
    _,

    pub const first_custom = 16;

    pub fn custom(n: u32) ColorMode {
        return @fromBackingInt(first_custom + n);
    }
};

pub const Blend = enum {
    /// Opaque, depth tested and written.
    opaque_depth,
    /// Premultiplied alpha, depth tested, not written.
    alpha,
    /// Additive glow, depth tested, not written (dense plumes, density reads as brightness).
    additive,
    /// Premultiplied alpha, depth tested and written (a soft-edged occluder).
    alpha_depth,
};

pub const DrawStyle = struct {
    shape: Shape = .square,
    /// Logical pixels; multiplied by the window scale.
    size_px: f32 = 2,
    color_mode: ColorMode = .flat,
    color: [4]f32 = .{ 1, 1, 1, 1 },
    /// Color for points with flags bit0 (alert/selected).
    highlight: [4]f32 = .{ 1, 0.2, 0.2, 1 },
    value_range: [2]f32 = .{ 0, 1 },
    z_range: [2]f32 = .{ 0, 1 },
    alpha: f32 = 1,
    /// Round sprites: above 0 the disc falls off softly towards its edge.
    glow: f32 = 0,
    blend: Blend = .opaque_depth,
    /// Draw every Nth record (1, 2, 4, 8...): LOD without touching the data.
    stride: u32 = 1,
    visible: bool = true,
};

/// Camera state. Comparing two Views decides whether the layer must re-render:
/// identical values never trigger GPU work.
pub const View = struct {
    /// World to clip space, depth 0..1 (`mat4.perspective`).
    view_proj: mat4.Mat4 = mat4.identity,
    /// Width/height the app assumed when it built `view_proj` (0 = trust it as
    /// is). The layer knows its real target size at render time and corrects
    /// clip-space x, so the first frame, resizes and HiDPI never distort.
    aspect: f32 = 0,
    /// Offscreen resolution relative to the window's physical pixels (0.25..1).
    /// < 1 trades sharpness for fill rate on weak GPUs; the UI upsamples it.
    render_scale: f32 = 1,
    clear_color: [4]f32 = .{ 0, 0, 0, 1 },
};

pub const LayerStats = struct {
    /// Offscreen re-renders (data, view, style or size changed).
    renders: u64 = 0,
    /// New data frames taken from streams (each one is an in-place GPU read, no copy).
    frames_taken: u64 = 0,
    /// Points drawn in the last render (after stride).
    points_drawn: u64 = 0,
    target_width: u32 = 0,
    target_height: u32 = 0,
    /// Layer-owned GPU memory (targets) in bytes.
    target_bytes: u64 = 0,
    /// CPU microseconds spent encoding the last render (bind + draw calls only).
    encode_us: u64 = 0,
};

// --------------------------------------------------------------------------
// Shader ABI (internal): byte-for-byte twins of the PlLayer / PlDraw structs in
// point_layer_prelude.metal and point_layer_prelude.hlsl.
// --------------------------------------------------------------------------

pub const LayerUniforms = extern struct {
    view_proj: [16]f32,
    inv_view_proj: [16]f32,
    /// Half the target size in device pixels: NDC units to pixels.
    half_viewport_px: [2]f32,
    /// Clip-space x correction (assumed aspect / real aspect).
    clip_fix_x: f32,
    /// Device pixels per logical pixel.
    px_scale: f32,
};

pub const DrawUniforms = extern struct {
    color: [4]f32,
    highlight: [4]f32,
    value_range: [2]f32,
    z_range: [2]f32,
    size_px: f32,
    shape: u32,
    color_mode: u32,
    stride: u32,
    alpha: f32,
    glow: f32,
    pad: [2]u32 = .{ 0, 0 },
};

comptime {
    std.debug.assert(@sizeOf(LayerUniforms) == 144);
    std.debug.assert(@offsetOf(LayerUniforms, "half_viewport_px") == 128);
    std.debug.assert(@sizeOf(DrawUniforms) == 80);
    std.debug.assert(@offsetOf(DrawUniforms, "size_px") == 48);
}

pub fn layerUniforms(view: View, viewport_px: [2]f32, px_scale: f32) LayerUniforms {
    return .{
        .view_proj = view.view_proj,
        .inv_view_proj = mat4.inverse(view.view_proj),
        .half_viewport_px = .{ viewport_px[0] * 0.5, viewport_px[1] * 0.5 },
        .clip_fix_x = if (view.aspect > 0 and viewport_px[1] > 0) view.aspect / (viewport_px[0] / viewport_px[1]) else 1,
        .px_scale = px_scale,
    };
}

pub fn drawUniforms(style: DrawStyle) DrawUniforms {
    return .{
        .color = style.color,
        .highlight = style.highlight,
        .value_range = style.value_range,
        .z_range = style.z_range,
        .size_px = style.size_px,
        .shape = @backingInt(style.shape),
        .color_mode = @backingInt(style.color_mode),
        .stride = @max(1, style.stride),
        .alpha = style.alpha,
        .glow = style.glow,
    };
}

test "point packing" {
    const a = Point.pack(0xabcd, 0x12, 0x01);
    try std.testing.expectEqual(@as(u32, 0x0112abcd), a);
    try std.testing.expectEqual(@as(u16, 0), Point.headingValue(360));
    try std.testing.expect(Point.headingValue(180) > 32000 and Point.headingValue(180) < 33000);
}

test "aspect correction scales clip x by assumed / real aspect" {
    const v = View{ .aspect = 1.6 };
    const u = layerUniforms(v, .{ 1400, 1000 }, 2);
    try std.testing.expectApproxEqAbs(@as(f32, 1.6 / 1.4), u.clip_fix_x, 1e-5);
    const plain = layerUniforms(.{}, .{ 1400, 1000 }, 2);
    try std.testing.expectEqual(@as(f32, 1), plain.clip_fix_x);
}
