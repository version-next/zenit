//! PointLayer against a real Cx and GPU device, without a window: what it asks
//! of the frame loop, and what it survives.
const std = @import("std");
const builtin = @import("builtin");
const gpu = @import("gpu");
const ui = @import("ui");
const cases = @import("gpu_cases.zig");
const types = @import("types.zig");
const point_layer = @import("point_layer.zig");
const PointStream = @import("point_stream.zig").PointStream;
const GpuLayerHook = @import("../renderer.zig").GpuLayerHook;
const ImageRenderer = @import("render").ImageRenderer;

const testing = std.testing;

const Device = struct {
    instance: gpu.Backend.Instance,
    adapter: gpu.Backend.Adapter,
    device: gpu.Backend.Device,
    queue: gpu.Backend.Queue,

    fn init(self: *Device) !void {
        if (comptime gpu.backend_kind != .metal) return error.SkipZigTest; // SKIP-REASON: the point layer pixel cases render through Metal only
        self.instance = try gpu.Backend.Instance.init(testing.allocator, .{});
        errdefer self.instance.deinit();
        const adapters = try self.instance.enumerateAdapters();
        defer testing.allocator.free(adapters);
        if (adapters.len == 0) return error.SkipZigTest; // SKIP-REASON: no Metal device (headless runner)
        self.adapter = adapters[0];
        const made = try self.adapter.requestDevice(testing.allocator, .{});
        self.device = made.device;
        self.queue = made.queue;
    }

    fn deinit(self: *Device) void {
        self.queue.deinit();
        self.device.deinit();
        self.adapter.deinit();
        self.instance.deinit();
    }
};

test "pixel cases" {
    var d: Device = undefined;
    try d.init();
    defer d.deinit();
    var fixture: cases.Fixture = undefined;
    try fixture.init(testing.allocator, &d.device, &d.queue);
    defer fixture.deinit();
    for (cases.all) |case| case.run(&fixture) catch |err| {
        std.debug.print("point layer case failed: {s}\n", .{case.name});
        return err;
    };
}

var wakes: u32 = 0;
fn countWake() void {
    wakes += 1;
}

const Stage = struct {
    gpu: Device,
    cx: *ui.Cx,
    images: ImageRenderer,
    hooks: std.ArrayListUnmanaged(GpuLayerHook),
    layer: *point_layer.PointLayer,
    stream: *PointStream,
    second: ?*PointStream,
    root: *ui.Node,
    node: *ui.Node,

    fn init(self: *Stage) !void {
        try self.gpu.init();
        errdefer self.gpu.deinit();
        self.cx = try ui.Cx.init(testing.allocator, testing.io);
        errdefer self.cx.deinit();
        try self.images.init(testing.allocator, &self.gpu.device);
        errdefer self.images.deinit();
        self.hooks = .empty;
        self.layer = try point_layer.PointLayer.createOn(.{
            .allocator = testing.allocator,
            .cx = self.cx,
            .device = &self.gpu.device,
            .images = &self.images,
            .hooks = &self.hooks,
            .hooks_allocator = testing.allocator,
            .wake = countWake,
        });
        errdefer self.layer.destroy();
        self.stream = try PointStream.create(testing.allocator, &self.gpu.device, .{ .max_points = 4, .slots = 3 });
        self.second = null;
        self.root = try ui.box(self.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 80 } }, .{});
        self.node = try ui.box(self.cx, .{ .width = .{ .px = 40 }, .height = .{ .px = 30 } }, .{});
        try self.root.appendChild(testing.allocator, self.node);
        try self.cx.setRoot(self.root);
        self.cx.layout();
        _ = try self.layer.addDraw(self.stream, .{});
    }

    fn deinit(self: *Stage) void {
        self.layer.destroy();
        self.stream.destroy();
        if (self.second) |stream| stream.destroy();
        self.hooks.deinit(testing.allocator);
        self.images.deinit();
        self.cx.deinit();
        self.gpu.deinit();
    }

    fn publish(self: *Stage, seq: u64) void {
        const w = self.stream.acquireWrite() orelse return;
        w.points[0] = .{ .x = 0, .y = 0, .z = 0.5, .attr = 0 };
        w.commit(1, seq, 0);
    }

    /// One frame of the layer's share of AppRenderer.
    fn frame(self: *Stage, submit: bool) !void {
        var encoder = try gpu.Backend.CommandEncoder.init(&self.gpu.queue);
        for (self.hooks.items) |hook| hook.encode(hook.ctx, &encoder, 1);
        var cmd = try encoder.finish();
        defer cmd.deinit();
        if (!submit) return;
        cmd.submit();
        for (self.hooks.items) |hook| hook.submitted(hook.ctx, &cmd, true);
        cmd.waitUntilCompleted();
    }

    fn renders(self: *Stage) u64 {
        return self.layer.stats().renders;
    }
};

test "an idle layer asks for no frames, a new data frame for exactly one" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    try testing.expect(s.cx.pollFrameSources()); // first picture
    try s.frame(true);
    try testing.expectEqual(@as(u32, 40), s.layer.stats().target_width);
    try testing.expect(!s.cx.pollFrameSources());
    s.publish(7);
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 2), s.renders());
    try testing.expectEqual(@as(u64, 7), s.layer.shownFrame(0).seq);
    try testing.expect(!s.cx.pollFrameSources());
}

test "without a visible anchor node a stream costs no frames" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    // Never bound.
    for (0..5) |i| {
        s.publish(i + 1);
        try testing.expect(!s.cx.pollFrameSources());
    }
    try s.layer.bindNode(s.node);
    try testing.expect(s.cx.pollFrameSources());
    try testing.expectEqual(@as(u64, 5), s.layer.shownFrame(0).seq);
    try s.frame(true);
    // display: none, then a zero-sized box.
    s.node.setDisplay(.none);
    s.cx.layout();
    s.publish(6);
    try testing.expect(!s.cx.pollFrameSources());
    s.node.setDisplay(.flex);
    s.node.style.width = .{ .px = 0 };
    s.node.markLayoutDirty();
    s.cx.layout();
    try testing.expect(!s.cx.pollFrameSources());
    s.node.style.width = .{ .px = 25 };
    s.node.markLayoutDirty();
    s.cx.layout();
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 6), s.layer.shownFrame(0).seq);
    try testing.expectEqual(@as(u32, 25), s.layer.stats().target_width);
}

test "an unmounted anchor node is not touched again" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    s.root.removeChild(s.node);
    s.publish(1);
    try testing.expect(!s.cx.pollFrameSources());
    s.cx.freeNode(s.node);
    s.layer.setView(.{ .clear_color = .{ 1, 0, 0, 1 } }); // invalidates
    try s.frame(true);
    try testing.expectEqual(@as(u64, 1), s.renders());
    try testing.expect(!s.cx.pollFrameSources());
    // Mounted anew: bound again, it shows the newest data.
    s.node = try ui.box(s.cx, .{ .width = .{ .px = 20 }, .height = .{ .px = 30 } }, .{});
    try s.root.appendChild(testing.allocator, s.node);
    s.cx.layout();
    try s.layer.bindNode(s.node);
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 1), s.layer.shownFrame(0).seq);
}

test "a frame's changes always show a different image handle than the last one" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    _ = s.cx.pollFrameSources();
    try s.frame(true);
    // Two changes before a frame must not cancel out: frame damage compares
    // the handle with the one on screen.
    for (1..5) |changes| {
        const shown = s.node.getImage().?.texture_id;
        for (0..changes) |i| s.layer.setView(.{ .aspect = @floatFromInt(changes * 10 + i + 1) });
        try testing.expect(s.node.getImage().?.texture_id != shown);
        try s.frame(true);
    }
}

test "a resized node re-renders at its new size, an aborted frame is encoded again" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    _ = s.cx.pollFrameSources();
    try s.frame(false);
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 2), s.renders());
    s.node.style.width = .{ .px = 60 };
    s.node.markLayoutDirty();
    s.cx.layout();
    try s.frame(true);
    try testing.expectEqual(@as(u32, 60), s.layer.stats().target_width);
    try testing.expectEqual(@as(u64, 3), s.renders());
}

test "a resize whose frame was aborted asks for another one" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    _ = s.cx.pollFrameSources();
    try s.frame(true);
    s.node.style.width = .{ .px = 60 };
    s.node.markLayoutDirty();
    s.cx.layout();
    try s.frame(false);
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 3), s.renders());
    try testing.expect(!s.cx.pollFrameSources());
    // Frames that never get through do not spin the loop.
    s.layer.setView(.{ .aspect = 3 });
    var asked: u32 = 0;
    for (0..10) |_| if (s.cx.pollFrameSources()) {
        asked += 1;
        try s.frame(false);
    };
    try testing.expectEqual(@as(u32, 3), asked);
    // The next frame drawn for another reason brings the layer up to date.
    try s.frame(true);
    try testing.expectEqual(@as(u64, 7), s.renders());
}

test "a producer without a free slot wakes the UI loop, which gives slots back" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    var held: [3]PointStream.Writer = undefined;
    for (&held) |*w| w.* = s.stream.acquireWrite().?;
    const before = wakes;
    try testing.expect(s.stream.acquireWrite() == null);
    try testing.expectEqual(before + 1, wakes);
    for (held) |w| w.cancel();
    // Two frames: the first slot's fence completed, polling alone frees it.
    for (1..3) |i| {
        s.publish(i);
        _ = s.cx.pollFrameSources();
        try s.frame(true);
    }
    _ = s.cx.pollFrameSources();
    var free: [3]PointStream.Writer = undefined;
    var n: usize = 0;
    while (s.stream.acquireWrite()) |w| : (n += 1) free[n] = w;
    try testing.expectEqual(@as(usize, 2), n);
    for (free[0..n]) |w| w.cancel();
}

test "a failing encode is retried a few times, then waits for the next change" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    // A material whose constants were never set.
    const material = try s.layer.addMaterial(.{ .program = .builtin, .vertex = "pl_points_vs", .fragment = "pl_points_fs", .uniform_size = 16 });
    const other = try PointStream.create(testing.allocator, &s.gpu.device, .{ .max_points = 1, .slots = 2 });
    s.second = other;
    const w = other.acquireWrite().?;
    w.points[0] = .{ .x = 0, .y = 0, .z = 0.5, .attr = 0 };
    w.commit(1, 1, 0);
    _ = try s.layer.addMaterialDraw(material, other, .{});
    try s.layer.bindNode(s.node);
    var asked: u32 = 0;
    for (0..10) |_| if (s.cx.pollFrameSources()) {
        asked += 1;
        try s.frame(true);
    };
    try testing.expectEqual(@as(u32, 3), asked);
    try testing.expectEqual(@as(u64, 0), s.renders());
    try s.layer.setUniforms(&@as([16]u8, @splat(0)));
    try testing.expect(s.cx.pollFrameSources());
    try s.frame(true);
    try testing.expectEqual(@as(u64, 1), s.renders());
    try testing.expect(!s.cx.pollFrameSources());
}

test "letting go of a stream the GPU still reads neither waits nor frees the slot" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try s.layer.bindNode(s.node);
    s.publish(1);
    _ = s.cx.pollFrameSources();
    var encoder = try gpu.Backend.CommandEncoder.init(&s.gpu.queue);
    for (s.hooks.items) |hook| hook.encode(hook.ctx, &encoder, 1);
    var cmd = try encoder.finish();
    defer cmd.deinit();
    // Tracked but not committed: to the layer, a frame that never finishes.
    for (s.hooks.items) |hook| hook.submitted(hook.ctx, &cmd, true);
    const old = s.stream;
    s.stream = try PointStream.create(testing.allocator, &s.gpu.device, .{ .max_points = 4, .slots = 3 });
    s.second = old;
    try s.layer.replaceStream(0, s.stream);
    var held: [3]PointStream.Writer = undefined;
    var n: usize = 0;
    while (old.acquireWrite()) |w| : (n += 1) held[n] = w;
    try testing.expectEqual(@as(usize, 2), n);
    // Attached again, it gets the slot back when the frame completes.
    _ = try s.layer.addDraw(old, .{});
    cmd.submit();
    cmd.waitUntilCompleted();
    _ = s.cx.pollFrameSources();
    held[n] = old.acquireWrite() orelse return error.SlotLeaked;
    for (held) |w| w.cancel();
}

test "a stream has one draw, and replacing it hands every slot back" {
    var s: Stage = undefined;
    try s.init();
    defer s.deinit();
    try testing.expectError(error.PointStreamInUse, s.layer.addDraw(s.stream, .{}));
    try s.layer.bindNode(s.node);
    for (1..4) |i| {
        s.publish(i);
        _ = s.cx.pollFrameSources();
        try s.frame(true);
    }
    const next = try PointStream.create(testing.allocator, &s.gpu.device, .{ .max_points = 2, .slots = 2 });
    try s.layer.replaceStream(0, next);
    var writers: [3]PointStream.Writer = undefined;
    for (&writers) |*w| w.* = s.stream.acquireWrite() orelse return error.SlotLeaked;
    for (writers) |w| w.cancel();
    const old = s.stream;
    s.stream = next;
    old.destroy();
}
