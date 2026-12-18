//! Recording cursor silhouettes in a 24×24 view box.
const ir = @import("icon_ir");

fn path(comptime xy: []const [2]f32, comptime closed: bool) ir.Contour {
    var points: [xy.len]ir.Point = undefined;
    for (xy, &points) |p, *out| out.* = .{ .x = p[0], .y = p[1] };
    const storage = points;
    return .{ .points = &storage, .closed = closed };
}

fn asset(comptime id: u16, comptime contours: []const ir.Contour) ir.Asset {
    return .{
        .svg_data = "",
        .icon_id = id,
        .reps = &.{.{ .size = 24, .shapes = &.{.{ .contours = contours, .stroke_width = 1.8 }} }},
    };
}

const arrow = path(&.{ .{ 3.4, 3.4 }, .{ 20, 13 }, .{ 13, 14 }, .{ 11, 21 } }, true);
const circle = path(&.{ .{ 12, 2 }, .{ 19, 5 }, .{ 22, 12 }, .{ 19, 19 }, .{ 12, 22 }, .{ 5, 19 }, .{ 2, 12 }, .{ 5, 5 } }, true);
pub const cursor_default = asset(65000, &.{arrow});
pub const cursor_click = asset(65001, &.{
    path(&.{ .{ 9, 9 }, .{ 22, 15 }, .{ 15, 16 }, .{ 14, 22 } }, true),
    path(&.{ .{ 4, 4 }, .{ 6, 6 } }, false),
    path(&.{ .{ 9, 2 }, .{ 9, 5 } }, false),
    path(&.{ .{ 2, 9 }, .{ 5, 9 } }, false),
});
pub const pointer = asset(65002, &.{path(&.{ .{ 8, 21 }, .{ 4, 13 }, .{ 7, 12 }, .{ 10, 15 }, .{ 10, 4 }, .{ 12, 2 }, .{ 14, 4 }, .{ 14, 10 }, .{ 19, 11 }, .{ 20, 16 }, .{ 17, 22 } }, true)});
pub const grab = asset(65003, &.{path(&.{ .{ 7, 21 }, .{ 3, 12 }, .{ 6, 11 }, .{ 8, 14 }, .{ 7, 5 }, .{ 10, 4 }, .{ 11, 10 }, .{ 11, 2 }, .{ 14, 2 }, .{ 14, 10 }, .{ 16, 4 }, .{ 19, 5 }, .{ 17, 12 }, .{ 21, 8 }, .{ 23, 10 }, .{ 20, 19 }, .{ 17, 22 } }, true)});
const horizontal = path(&.{ .{ 3, 12 }, .{ 21, 12 } }, false);
const vertical = path(&.{ .{ 12, 3 }, .{ 12, 21 } }, false);
const left = path(&.{ .{ 7, 8 }, .{ 3, 12 }, .{ 7, 16 } }, false);
const right = path(&.{ .{ 17, 8 }, .{ 21, 12 }, .{ 17, 16 } }, false);
const up = path(&.{ .{ 8, 7 }, .{ 12, 3 }, .{ 16, 7 } }, false);
const down = path(&.{ .{ 8, 17 }, .{ 12, 21 }, .{ 16, 17 } }, false);
pub const move = asset(65004, &.{ horizontal, vertical, up, down, left, right });
pub const not_allowed = asset(65005, &.{ circle, path(&.{ .{ 5, 5 }, .{ 19, 19 } }, false) });
pub const resize_horizontal = asset(65006, &.{ horizontal, left, right });
pub const resize_vertical = asset(65007, &.{ vertical, up, down });
pub const resize_diagonal = asset(65008, &.{
    path(&.{ .{ 5, 19 }, .{ 19, 5 } }, false),
    path(&.{ .{ 5, 13 }, .{ 5, 19 }, .{ 11, 19 } }, false),
    path(&.{ .{ 13, 5 }, .{ 19, 5 }, .{ 19, 11 } }, false),
});
pub const wait = asset(65009, &.{path(&.{ .{ 6, 3 }, .{ 18, 3 }, .{ 18, 7 }, .{ 6, 17 }, .{ 6, 21 }, .{ 18, 21 }, .{ 18, 17 }, .{ 6, 7 } }, true)});
pub const progress = asset(65010, &.{path(&.{ .{ 19, 5 }, .{ 22, 12 }, .{ 19, 19 }, .{ 12, 22 }, .{ 5, 19 }, .{ 2, 12 }, .{ 5, 5 }, .{ 12, 2 } }, false)});
pub const help = asset(65011, &.{
    circle,
    path(&.{ .{ 8, 8 }, .{ 10, 6 }, .{ 14, 6 }, .{ 16, 9 }, .{ 12, 13 }, .{ 12, 15 } }, false),
    path(&.{ .{ 11.5, 18 }, .{ 12.5, 18 } }, false),
});
