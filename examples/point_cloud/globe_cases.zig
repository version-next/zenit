//! Pixel cases of the globe material: GPU/CPU agreement of the Murdoch III
//! projection (the shader twins geo.zig), the globe hiding its far side, and its
//! roundness. Run by `zig build test-point-layer` and tools/point_layer_probe.zig.
const std = @import("std");
const gl = @import("zenit_app").gpu_layer;
const cases = gl.gpu_cases;
const globe = @import("globe.zig");
const geo = @import("geo.zig");
const mat4 = gl.mat4;

const expect = std.testing.expect;
const W = cases.W;
const H = cases.H;
const deg = std.math.pi / 180.0;

pub const all = [_]cases.Case{
    .{ .name = "globe: murdoch map matches the CPU", .run = map },
    .{ .name = "globe: far side hidden", .run = farSide },
    .{ .name = "globe: round under a wrong aspect", .run = roundness },
    .{ .name = "globe: compass headings", .run = headings },
    .{ .name = "globe: ash ramp", .run = ashRamp },
};

fn camera(morph: f32, lon: f32, lat: f32) globe.Camera {
    return .{
        .center_lon = lon,
        .center_lat = lat,
        .distance = 3,
        .morph = morph,
        .murdoch = .init(40, 65, 52, -10),
        .alt_exaggeration = 0,
        .ocean_color = .{ 0, 0, 1, 1 },
        .atmosphere_color = .{ 0, 0, 0, 0 },
    };
}

fn viewFor(aspect: f32) gl.View {
    return .{ .view_proj = mat4.mul(mat4.perspective(40 * deg, aspect, 0.05, 10), mat4.translation(0, 0, -3)), .aspect = aspect };
}

const Which = enum { points, arrows };

fn render(f: *cases.Fixture, c: globe.Camera, view: gl.View, which: Which, points: []const gl.Point, style: gl.DrawStyle) !cases.Pixels {
    // Materials accumulate in the fixture's renderer; cases add their own.
    const m = try globe.Materials.add(&f.renderer);
    const uniforms = globe.uniforms(c);
    return f.render(1, view, std.mem.asBytes(&uniforms), &.{
        .{ .material = m.backdrop, .style = .{ .blend = .alpha_depth } },
        .{ .material = if (which == .arrows) m.arrows else m.points, .points = points, .style = style },
    });
}

fn map(f: *cases.Fixture) !void {
    const c = camera(1, 0, 52);
    const view = viewFor(1);
    // Oslo-ish: off-center on both axes.
    const px = try render(f, c, view, .points, &.{.{ .x = 10, .y = 60, .z = 0, .attr = 0 }}, .{ .size_px = 3 });
    const p = c.murdoch.forward(10 * deg, 60 * deg);
    const center = c.murdoch.forward(0, 52 * deg);
    const clip = mat4.transformPoint(view.view_proj, .{ p[0] - center[0], p[1] - center[1], 1 });
    const b = cases.blob(&px, 1);
    try expect(b.count > 0);
    try std.testing.expectApproxEqAbs((clip[0] / clip[3] * 0.5 + 0.5) * W, b.x, 1.0);
    try std.testing.expectApproxEqAbs((0.5 - clip[1] / clip[3] * 0.5) * H, b.y, 1.0);
}

fn farSide(f: *cases.Fixture) !void {
    const c = camera(0, 0, 0);
    const style: gl.DrawStyle = .{ .size_px = 6, .color = .{ 0, 1, 0, 1 } };
    // The antipode of the view center sits behind the sphere at the screen center.
    const px = try render(f, c, viewFor(1), .points, &.{.{ .x = 180, .y = 0, .z = 0, .attr = 0 }}, style);
    const middle = cases.at(&px, W / 2, H / 2);
    try expect(middle[1] < 40); // no green: hidden
    try expect(middle[0] > 60); // ocean
    try expect(cases.at(&px, 1, 1)[0] < 10); // outside the disc: clear color
    const near = try render(f, c, viewFor(1), .points, &.{.{ .x = 0, .y = 0, .z = 0, .attr = 0 }}, style);
    try expect(cases.at(&near, W / 2, H / 2)[1] > 200);
}

fn roundness(f: *cases.Fixture) !void {
    // The app guessed 2:1 (layout not done yet); the real target is square.
    const px = try render(f, camera(0, 0, 0), viewFor(2), .points, &.{}, .{ .visible = false });
    var min: [2]usize = .{ W, H };
    var max: [2]usize = .{ 0, 0 };
    for (0..H) |y| for (0..W) |x| {
        if (cases.at(&px, x, y)[0] <= 60) continue;
        min = .{ @min(min[0], x), @min(min[1], y) };
        max = .{ @max(max[0], x), @max(max[1], y) };
    };
    const w: i32 = @intCast(max[0] -| min[0]);
    const h: i32 = @intCast(max[1] -| min[1]);
    try expect(w > 10);
    try expect(@abs(w - h) <= 1);
}

fn headings(f: *cases.Fixture) !void {
    for ([_]f32{ 0, 90, 180, 270 }, [_][2]i32{ .{ 0, -1 }, .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 } }) |heading, ahead| {
        const point: gl.Point = .{ .x = 0, .y = 0, .z = 0, .attr = gl.Point.pack(gl.Point.headingValue(heading), 0, 0) };
        const px = try render(f, camera(0, 0, 0), viewFor(1), .arrows, &.{point}, .{ .size_px = 16, .color = .{ 0, 1, 0, 1 } });
        for ([_]i32{ 13, -14 }, [_]bool{ true, false }) |distance, lit| {
            const x: usize = @intCast(W / 2 + ahead[0] * distance);
            const y: usize = @intCast(H / 2 + ahead[1] * distance);
            try expect((cases.at(&px, x, y)[1] > 128) == lit);
        }
    }
}

fn ashRamp(f: *cases.Fixture) !void {
    const style: gl.DrawStyle = .{ .size_px = 8, .color_mode = globe.ash };
    const full = try render(f, camera(0, 0, 0), viewFor(1), .points, &.{.{ .x = 0, .y = 0, .z = 0, .attr = gl.Point.pack(65535, 0, 0) }}, style);
    const p = cases.at(&full, W / 2, H / 2);
    try expect(p[2] > 240 and p[1] > 235 and p[0] > 170 and p[0] < 210); // (1.00, 0.97, 0.75)
}

test {
    _ = geo;
    _ = globe;
    _ = @import("sim.zig");
}
