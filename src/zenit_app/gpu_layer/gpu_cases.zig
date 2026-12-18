//! Pixel cases of the point layer renderer, for any real GPU backend: they
//! render through `renderer.Renderer` into a small target and check what the
//! driver produced. layer_tests.zig runs them on the development machine,
//! tools/point_layer_probe.zig on Windows and Linux devices.
const std = @import("std");
const gpu = @import("gpu");
const types = @import("types.zig");
const mat4 = @import("mat4.zig");
const renderer_mod = @import("renderer.zig");
const PointStream = @import("point_stream.zig").PointStream;

const Point = types.Point;
const expect = std.testing.expect;

pub const W = 64;
pub const H = 64;
pub const Pixels = [W * H * 4]u8;

pub const Case = struct { name: []const u8, run: *const fn (*Fixture) anyerror!void };

pub const all = [_]Case{
    .{ .name = "depth", .run = depth },
    .{ .name = "depth is tested but not written by blended draws", .run = blendedDepth },
    .{ .name = "additive", .run = additive },
    .{ .name = "opacity", .run = opacity },
    .{ .name = "stride", .run = strideDraws },
    .{ .name = "point size", .run = pointSize },
    .{ .name = "round", .run = round },
    .{ .name = "arrow heading", .run = arrowHeading },
    .{ .name = "up is up", .run = orientation },
    .{ .name = "slots are read in place", .run = slots },
};

pub const DrawInput = struct {
    points: []const Point = &.{},
    style: types.DrawStyle = .{},
    /// Null = the built-in material of `style.shape`.
    material: ?renderer_mod.MaterialId = null,
};

pub const Fixture = struct {
    allocator: std.mem.Allocator,
    device: *gpu.Backend.Device,
    queue: *gpu.Backend.Queue,
    renderer: renderer_mod.Renderer,
    color: gpu.Backend.Texture,
    depth: gpu.Backend.Texture,

    pub fn init(self: *Fixture, allocator: std.mem.Allocator, device: *gpu.Backend.Device, queue: *gpu.Backend.Queue) !void {
        self.allocator = allocator;
        self.device = device;
        self.queue = queue;
        self.renderer = try .init(allocator, device);
        errdefer self.renderer.deinit();
        self.color = try device.createTexture(allocator, .{
            .size = .{ .width = W, .height = H },
            .format = gpu.color_format,
            .usage = .{ .render_attachment = true, .texture_binding = true, .copy_src = true },
            // Metal's readBgra8 needs host-visible storage; the others copy.
            .memory = if (gpu.backend_kind == .metal) .host_upload else .device_local,
        });
        errdefer self.color.destroy();
        self.depth = try device.createTexture(allocator, .{
            .size = .{ .width = W, .height = H },
            .format = renderer_mod.depth_format,
            .usage = .{ .render_attachment = true },
            .memory = .transient,
        });
    }

    pub fn deinit(self: *Fixture) void {
        self.color.destroy();
        self.depth.destroy();
        self.renderer.deinit();
    }

    /// BGRA pixels of one frame with `draws`.
    pub fn render(self: *Fixture, scale: f32, view: types.View, uniforms: []const u8, draws: []const DrawInput) !Pixels {
        var streams: [4]?*PointStream = @splat(null);
        defer for (streams) |s| if (s) |stream| stream.destroy();
        var inputs: [4]renderer_mod.DrawInput = undefined;
        for (draws, 0..) |d, i| {
            inputs[i] = .{ .material = d.material orelse .ofShape(d.style.shape), .count = @intCast(d.points.len), .style = d.style };
            if (d.points.len == 0) continue;
            const s = try PointStream.create(self.allocator, self.device, .{ .max_points = @intCast(d.points.len), .slots = 2 });
            streams[i] = s;
            const writer = s.acquireWrite().?;
            @memcpy(writer.points[0..d.points.len], d.points);
            writer.commit(@intCast(d.points.len), 1, 0);
            inputs[i].buffer = &s.buffers[(try s.take()).?];
        }
        return self.renderInputs(scale, view, uniforms, inputs[0..draws.len]);
    }

    fn renderInputs(self: *Fixture, scale: f32, view: types.View, uniforms: []const u8, inputs: []const renderer_mod.DrawInput) !Pixels {
        var encoder = try gpu.Backend.CommandEncoder.init(self.queue);
        _ = try self.renderer.render(&encoder, .{
            .color = self.color.binding(),
            .depth = self.depth.binding(),
            .width = W,
            .height = H,
            .scale = scale,
            .view = view,
            .uniforms = uniforms,
            .draws = inputs,
        });
        var cmd = try encoder.finish();
        defer cmd.deinit();
        cmd.submit();
        cmd.waitUntilCompleted();
        var px: Pixels = undefined;
        try self.color.readBgra8(W, H, &px, W * 4);
        return px;
    }
};

/// BGRA at pixel (x, y), y down.
pub fn at(px: *const Pixels, x: usize, y: usize) [4]u8 {
    return px[(y * W + x) * 4 ..][0..4].*;
}

pub const Blob = struct { x: f32, y: f32, count: u32 };

/// Centroid and size of the pixels whose `channel` (b, g, r, a) is lit.
pub fn blob(px: *const Pixels, channel: usize) Blob {
    var b: Blob = .{ .x = 0, .y = 0, .count = 0 };
    for (0..H) |y| for (0..W) |x| {
        if (at(px, x, y)[channel] <= 128) continue;
        b.x += @as(f32, @floatFromInt(x)) + 0.5;
        b.y += @as(f32, @floatFromInt(y)) + 0.5;
        b.count += 1;
    };
    const n: f32 = @floatFromInt(@max(1, b.count));
    b.x /= n;
    b.y /= n;
    return b;
}

// Identity view_proj: x/y in -1..1 are clip coordinates, z in 0..1 is depth.

fn depth(f: *Fixture) !void {
    // Far (z 0.8) drawn after near (z 0.2): the nearer point wins.
    const px = try f.render(1, .{}, &.{}, &.{.{ .points = &.{
        .{ .x = 0, .y = 0, .z = 0.2, .attr = Point.pack(0, 0, 0) },
        .{ .x = 0, .y = 0, .z = 0.8, .attr = Point.pack(0, 1, 0) },
    }, .style = .{ .size_px = 6, .color_mode = .category } }});
    const p = at(&px, W / 2, H / 2);
    // Category 0 = (0.40, 0.80, 1.00): blue dominant, red low.
    try expect(p[0] > 200 and p[2] < 140);
}

fn blendedDepth(f: *Fixture) !void {
    const red: types.DrawStyle = .{ .size_px = 8, .color = .{ 1, 0, 0, 1 }, .blend = .alpha };
    const green: types.DrawStyle = .{ .size_px = 4, .color = .{ 0, 1, 0, 1 } };
    const near = [_]Point{.{ .x = 0, .y = 0, .z = 0.2, .attr = 0 }};
    const far = [_]Point{.{ .x = 0, .y = 0, .z = 0.8, .attr = 0 }};
    // The near blended draw wrote no depth, so the far opaque one covers it.
    const over = try f.render(1, .{}, &.{}, &.{ .{ .points = &near, .style = red }, .{ .points = &far, .style = green } });
    try expect(at(&over, W / 2, H / 2)[1] > 200);
    // `alpha_depth` did write it.
    var writing = red;
    writing.blend = .alpha_depth;
    const under = try f.render(1, .{}, &.{}, &.{ .{ .points = &near, .style = writing }, .{ .points = &far, .style = green } });
    try expect(at(&under, W / 2, H / 2)[1] < 20);
    // A blended draw behind an opaque one is hidden.
    const hidden = try f.render(1, .{}, &.{}, &.{ .{ .points = &near, .style = green }, .{ .points = &far, .style = red } });
    try expect(at(&hidden, W / 2, H / 2)[2] < 20);
    try expect(at(&hidden, W / 2 - 3, H / 2)[2] > 200);
}

fn additive(f: *Fixture) !void {
    const pts: [4]Point = @splat(.{ .x = 0, .y = 0, .z = 0.5, .attr = 0 });
    const style: types.DrawStyle = .{ .size_px = 4, .color = .{ 1, 0, 0, 1 }, .alpha = 0.2, .blend = .additive };
    const one = try f.render(1, .{}, &.{}, &.{.{ .points = pts[0..1], .style = style }});
    const four = try f.render(1, .{}, &.{}, &.{.{ .points = &pts, .style = style }});
    const r1 = at(&one, W / 2, H / 2)[2];
    try expect(r1 > 40 and r1 < 70); // ~0.2 * 255
    try expect(at(&four, W / 2, H / 2)[2] > 190); // ~0.8 * 255
}

fn opacity(f: *Fixture) !void {
    // Style alpha and color alpha multiply, over an opaque blue background.
    const view: types.View = .{ .clear_color = .{ 0, 0, 1, 1 } };
    const plain = [_]Point{.{ .x = 0, .y = 0, .z = 0.5, .attr = 0 }};
    const alert = [_]Point{.{ .x = 0, .y = 0, .z = 0.5, .attr = Point.pack(0, 0, 1) }};
    const style: types.DrawStyle = .{ .size_px = 4, .color = .{ 1, 0, 0, 0.5 }, .highlight = .{ 0, 1, 0, 1 }, .blend = .alpha };
    for ([_]f32{ 1, 0.5 }, [_]f32{ 0.5, 0.25 }) |alpha, a| {
        var s = style;
        s.alpha = alpha;
        const px = try f.render(1, view, &.{}, &.{.{ .points = &plain, .style = s }});
        const p = at(&px, W / 2, H / 2);
        try std.testing.expectApproxEqAbs(a * 255, @as(f32, @floatFromInt(p[2])), 2);
        try std.testing.expectApproxEqAbs((1 - a) * 255, @as(f32, @floatFromInt(p[0])), 2);
    }
    // A highlighted record keeps at least the highlight's own opacity.
    const px = try f.render(1, view, &.{}, &.{.{ .points = &alert, .style = style }});
    try expect(at(&px, W / 2, H / 2)[1] > 250 and at(&px, W / 2, H / 2)[0] < 5);
}

fn strideDraws(f: *Fixture) !void {
    // Stride 2 draws records 0 and 2 of three.
    const px = try f.render(1, .{}, &.{}, &.{.{ .points = &.{
        .{ .x = -0.5, .y = 0, .z = 0.5, .attr = 0 },
        .{ .x = 0, .y = 0, .z = 0.5, .attr = 0 },
        .{ .x = 0.5, .y = 0, .z = 0.5, .attr = 0 },
    }, .style = .{ .size_px = 4, .stride = 2 } }});
    try expect(at(&px, W / 4, H / 2)[1] > 200);
    try expect(at(&px, W / 2, H / 2)[1] < 10);
    try expect(at(&px, 3 * W / 4, H / 2)[1] > 200);
}

fn pointSize(f: *Fixture) !void {
    // Logical pixels times the window scale (HiDPI): exactly 4x4, then 8x8.
    const pts = [_]Point{.{ .x = 0, .y = 0, .z = 0.5, .attr = 0 }};
    for ([_]f32{ 1, 2 }, [_]u32{ 16, 64 }) |scale, want| {
        const px = try f.render(scale, .{}, &.{}, &.{.{ .points = &pts, .style = .{ .size_px = 4 } }});
        const b = blob(&px, 1);
        try std.testing.expectEqual(want, b.count);
        try std.testing.expectApproxEqAbs(@as(f32, W / 2), b.x, 0.01);
        try std.testing.expectApproxEqAbs(@as(f32, H / 2), b.y, 0.01);
    }
}

fn round(f: *Fixture) !void {
    const pts = [_]Point{.{ .x = 0, .y = 0, .z = 0.5, .attr = 0 }};
    const px = try f.render(1, .{}, &.{}, &.{.{ .points = &pts, .style = .{ .shape = .round, .size_px = 32 } }});
    try expect(at(&px, W / 2, H / 2)[1] > 200);
    try expect(at(&px, W / 2 - 15, H / 2 - 15)[1] < 10); // the square's corner
    const area: f32 = @floatFromInt(blob(&px, 1).count);
    try std.testing.expectApproxEqRel(@as(f32, std.math.pi * 16 * 16), area, 0.05);
    // Glow fades towards the rim.
    const soft = try f.render(1, .{}, &.{}, &.{.{ .points = &pts, .style = .{ .shape = .round, .size_px = 32, .glow = 1, .blend = .additive } }});
    try expect(at(&soft, W / 2, H / 2)[1] > 200);
    const rim = at(&soft, W / 2 + 12, H / 2)[1];
    try expect(rim > 5 and rim < 100);
}

fn arrowHeading(f: *Fixture) !void {
    // The triangle is wider at its tail: its centroid lies behind the anchor
    // and its tip reaches `size` pixels ahead.
    const size = 20;
    const half = W / 2;
    for ([_]f32{ 0, 90, 180, 270 }, [_][2]i32{ .{ 0, -1 }, .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 } }) |heading, ahead| {
        const pts = [_]Point{.{ .x = 0, .y = 0, .z = 0.5, .attr = Point.pack(Point.headingValue(heading), 0, 0) }};
        const px = try f.render(1, .{}, &.{}, &.{.{ .points = &pts, .style = .{ .shape = .arrow, .size_px = size } }});
        for ([_]i32{ 17, -17 }, [_]bool{ true, false }) |distance, lit| {
            const x: usize = @intCast(half + ahead[0] * distance);
            const y: usize = @intCast(half + ahead[1] * distance);
            try expect((at(&px, x, y)[1] > 128) == lit);
        }
    }
}

fn orientation(f: *Fixture) !void {
    // A perspective camera: +y is up and +x is right on every backend.
    const view: types.View = .{ .view_proj = mat4.mul(mat4.perspective(0.8, 1, 0.1, 10), mat4.translation(0, 0, -3)) };
    const pts = [_]Point{.{ .x = 0.5, .y = 0.8, .z = 0, .attr = 0 }};
    const px = try f.render(1, view, &.{}, &.{.{ .points = &pts, .style = .{ .size_px = 4 } }});
    const clip = mat4.transformPoint(view.view_proj, .{ 0.5, 0.8, 0 });
    const b = blob(&px, 1);
    try expect(b.count >= 12);
    try std.testing.expectApproxEqAbs((clip[0] / clip[3] * 0.5 + 0.5) * W, b.x, 0.6);
    try std.testing.expectApproxEqAbs((0.5 - clip[1] / clip[3] * 0.5) * H, b.y, 0.6);
}

fn slots(f: *Fixture) !void {
    // One stream, four published frames through two slots: each draw reads the
    // slot it took, also when that slot is written a second time.
    const s = try PointStream.create(f.allocator, f.device, .{ .max_points = 3, .slots = 2 });
    defer s.destroy();
    var shown: ?u8 = null;
    for ([_]f32{ -0.75, -0.25, 0.25, 0.75 }) |x| {
        const writer = s.acquireWrite().?;
        writer.points[0] = .{ .x = x, .y = 0, .z = 0.5, .attr = 0 };
        writer.commit(1, 1, 0);
        const slot = (try s.take()).?;
        const px = try f.renderInputs(1, .{}, &.{}, &.{.{ .material = .square, .buffer = &s.buffers[slot], .count = 1, .style = .{ .size_px = 4 } }});
        const b = blob(&px, 1);
        try std.testing.expectEqual(@as(u32, 16), b.count);
        try std.testing.expectApproxEqAbs((x * 0.5 + 0.5) * W, b.x, 0.01);
        if (shown) |old| s.ring.release(old);
        shown = slot;
    }
}
