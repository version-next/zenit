const std = @import("std");
const Color = @import("core/types.zig").Color;

/// Arbitrary size/font size (px).
pub inline fn px(v: f32) f32 {
    return v;
}
/// Arbitrary color (0xRRGGBB).
pub inline fn hex(rgb: u24) Color {
    return Color.hex(rgb);
}
/// Arbitrary color (0xRRGGBB + alpha 0..1).
pub inline fn hexA(rgb: u24, alpha: f32) Color {
    const a: u8 = @intFromFloat(@round(std.math.clamp(alpha, 0.0, 1.0) * 255.0));
    return Color.hex(rgb).withAlpha(a);
}
