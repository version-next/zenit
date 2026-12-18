//! Settle gate: after each interaction a Cx comes to rest and wakes nobody until something
//! changes. Driven by the manual clock harness, so time
//! only moves when a test says so and every frame a host would run in that time runs.
const std = @import("std");
const testing = std.testing;
const core = @import("core.zig");
const reactive = @import("reactive.zig");
const harness_mod = @import("testing/clock_harness.zig");
const tooltip_mod = @import("components/tooltip/mod.zig");

const Harness = harness_mod.Harness;
const ms = std.time.ns_per_ms;
const s = std.time.ns_per_s;

const TooltipFixture = struct {
    h: *Harness,
    result: tooltip_mod.TooltipResult,

    fn init(delay_ms: f32) !TooltipFixture {
        const h = try Harness.init(testing.allocator, .{});
        errdefer h.deinit();
        const result = try tooltip_mod.Tooltip(.{
            .text = "Count up",
            .position = .bottom,
            .open_delay_ms = delay_ms,
        }).mount(h.scope, h.cx);
        try h.root.appendChild(testing.allocator, result.wrapper);
        const button = try core.box(h.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 32 } }, .{});
        try result.trigger.appendChild(testing.allocator, button);
        // Mounted and laid out, then at rest.
        _ = try h.advance(s);
        return .{ .h = h, .result = result };
    }

    fn deinit(self: TooltipFixture) void {
        self.h.deinit();
    }

    fn hover(self: TooltipFixture) void {
        self.h.bind();
        self.result.wrapper.behavior.events.on_hover.?.invoke();
    }

    fn leave(self: TooltipFixture) void {
        self.h.bind();
        self.result.wrapper.behavior.events.on_leave.?.invoke();
    }

    /// Fully faded in.
    fn visible(self: TooltipFixture) bool {
        return self.result.content.parent != null and self.result.content.getOpacity() > 0.98;
    }

    /// Not drawn at all (detached, or at the hidden enter state; geometry holds use 0.001).
    fn hidden(self: TooltipFixture) bool {
        return self.result.content.parent == null or self.result.content.getOpacity() <= 0.0011;
    }
};

test "settle gate: a tooltip waiting out its open delay runs no frames" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    f.hover();
    // The hover commits in frames at its own instant (mount of the layer, first geometry).
    _ = try f.h.advance(20 * ms);
    try testing.expect(f.hidden());
    // Waiting for the delay is a deadline, not an animation: nothing until it comes due.
    const waiting = try f.h.advance(470 * ms);
    try testing.expectEqual(@as(u32, 0), waiting.wakeups);
    try testing.expect(f.hidden());
}

test "settle gate: a tooltip shows when its open delay ends, then the Cx rests" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(490 * ms);
    try testing.expect(f.hidden());
    // Due at 500 ms; the enter transition then plays out.
    _ = try f.h.advance(400 * ms);
    try testing.expect(f.visible());
    _ = try f.h.advance(60 * s);
    const rest = try f.h.advance(3600 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
    try testing.expect(f.visible());
}

test "settle gate: leaving before the open delay ends shows nothing and wakes nobody" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(200 * ms);
    f.leave();
    // The leave commits in frames at its own instant; from then on, across the original 500 ms
    // deadline, nothing wakes and nothing shows.
    _ = try f.h.advance(20 * ms);
    const across = try f.h.advance(2 * s);
    try testing.expectEqual(@as(u32, 0), across.wakeups);
    try testing.expect(f.hidden());
    const rest = try f.h.advance(3600 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
}

test "settle gate: hovering again after leaving early restarts the open delay" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(300 * ms);
    f.leave();
    _ = try f.h.advance(100 * ms);
    f.hover();
    // 300 ms into the second hover: had the first wait carried over it would be showing.
    _ = try f.h.advance(300 * ms);
    try testing.expect(f.hidden());
    _ = try f.h.advance(600 * ms);
    try testing.expect(f.visible());
}

test "settle gate: a zero open delay shows on the next frames" {
    const f = try TooltipFixture.init(0);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(400 * ms);
    try testing.expect(f.visible());
    _ = try f.h.advance(60 * s);
    const rest = try f.h.advance(3600 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
}

test "settle gate: an armed timer that is cleared wakes nobody across its deadline" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    _ = try h.advance(s);
    const Count = struct {
        fn hit(raw: ?*anyopaque) void {
            const n: *u32 = @ptrCast(@alignCast(raw.?));
            n.* += 1;
        }
    };
    var fired: u32 = 0;
    const id = try h.cx.setTimer(s, Count.hit, &fired);
    h.cx.clearTimer(id);
    // Counted from the cancel, across the original deadline (not only after a long settle).
    const r = try h.advance(2 * s);
    try testing.expectEqual(@as(u32, 0), fired);
    try testing.expectEqual(@as(u32, 0), r.wakeups);
}

test "settle gate: a Cx re-requesting a frame after every render is caught" {
    const h = try Harness.init(testing.allocator, .{ .max_frames_per_advance = 200 });
    defer h.deinit();
    _ = try h.advance(s);
    // Mutation stand-in for "something sets needs_redraw every frame": the gate must report it
    // as continuous frames, not as rest.
    var rendered: u32 = 0;
    while (rendered < 120) : (rendered += 1) {
        h.cx.needs_redraw = true;
        const r = try h.advance(h.options.refresh_ns);
        try testing.expect(r.wakeups >= 1);
    }
}

const checkbox_mod = @import("components/checkbox/mod.zig");
const input_mod = @import("components/input/mod.zig");
const theme = @import("theme.zig");

/// Settles and then stays asleep for an hour of clock time.
fn expectRests(h: *Harness, what: []const u8) !void {
    _ = try h.advance(60 * s);
    const r = try h.advance(3600 * s);
    if (r.wakeups != 0) std.debug.print("settle gate: after '{s}': {d} wakeups in an hour\n", .{ what, r.wakeups });
    try testing.expectEqual(@as(u32, 0), r.wakeups);
}

test "settle gate: every step of an interaction sequence comes to rest" {
    const h = try Harness.init(testing.allocator, .{ .width = 400, .height = 300 });
    defer h.deinit();
    const a = testing.allocator;

    const tip = try tooltip_mod.Tooltip(.{ .text = "Count up", .position = .bottom }).mount(h.scope, h.cx);
    try h.root.appendChild(a, tip.wrapper);
    try tip.trigger.appendChild(a, try core.box(h.cx, .{ .width = .{ .px = 44 }, .height = .{ .px = 28 } }, .{}));
    const cb = try checkbox_mod.Checkbox(.{ .checked = false }).mount(h.scope, h.cx);
    try h.root.appendChild(a, cb);
    const field = try input_mod.Input(.{ .placeholder = "Name" }).mountResult(h.scope, h.cx);
    try h.root.appendChild(a, field.node);

    try expectRests(h, "opened");

    // Pointed at a button with a tooltip: it shows after its delay, then everything rests.
    h.bind();
    tip.wrapper.behavior.events.on_hover.?.invoke();
    _ = try h.advance(2 * s);
    try testing.expect(tip.content.parent != null and tip.content.getOpacity() > 0.5);
    try expectRests(h, "tooltip shown");
    h.bind();
    tip.wrapper.behavior.events.on_leave.?.invoke();
    try expectRests(h, "tooltip left");

    // Toggled a checkbox with the keyboard.
    h.bind();
    h.cx.focus_manager.setFocus(cb);
    h.cx.handleKeyDown(.space, .{});
    _ = try h.advance(s);
    try testing.expect(cb.behavior.interaction.a11y.?.checked.?);
    try expectRests(h, "checkbox toggled");

    // Focused, then blurred: the Cx rests either way. (A focused field's blink belongs to the
    // compositor sprite when the host admits it; see the caret test below for the fallback.)
    h.bind();
    h.cx.focus_manager.setFocus(field.input_container);
    try testing.expect(field.state.focused);
    _ = try h.advance(s);
    h.bind();
    h.cx.focus_manager.setFocus(null);
    try testing.expect(!field.state.focused);
    _ = try h.advance(s);
    try testing.expect(!h.cx.sprites.anyActive());
    try expectRests(h, "field blurred");

    // Resized, then switched to dark.
    h.cx.setViewport(420, 320);
    h.root.setWidth(420);
    try expectRests(h, "resized");
    h.cx.setTheme(&theme.dark);
    try expectRests(h, "dark theme");
}

test "settle gate: a focused field keeps blinking its caret without a compositor sprite, and stops on blur" {
    // With no host admitting the compositor sprite, the field schedules each phase flip itself
    // (input/render.zig inputBeforeRender): one frame per flip, at its deadline.
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    const field = try input_mod.Input(.{ .placeholder = "Name" }).mountResult(h.scope, h.cx);
    try h.root.appendChild(testing.allocator, field.node);
    _ = try h.advance(s);
    h.bind();
    h.cx.focus_manager.setFocus(field.input_container);
    _ = try h.advance(s);
    // Fixture precondition: no host admits the compositor sprite here, so the fallback runs.
    try testing.expect(!h.cx.sprites.anyActive());
    // 500 ms half period: 20 flips in 10 s.
    const blinking = try h.advance(10 * s);
    try testing.expect(blinking.wakeups >= 19);
    try testing.expect(blinking.wakeups <= 21);
    try testing.expect(blinking.frames <= 21);
    h.bind();
    h.cx.focus_manager.setFocus(null);
    _ = try h.advance(s);
    const rest = try h.advance(3600 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
}

test "settle gate: a quick re-hover within one refresh after leaving still waits the delay" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(300 * ms);
    // Leave and come back before any frame runs.
    f.leave();
    f.hover();
    _ = try f.h.advance(300 * ms);
    try testing.expect(f.hidden());
    _ = try f.h.advance(600 * ms);
    try testing.expect(f.visible());
}

test "settle gate: keyboard focus after a hover skips what remains of the delay" {
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    const trigger = f.result.trigger.children.items[0];
    trigger.setFocusable(true);
    f.hover();
    _ = try f.h.advance(100 * ms);
    try testing.expect(f.hidden());
    f.h.bind();
    f.h.cx.focus_manager.setFocusWithReason(trigger, .tab);
    // Well before the hover's 500 ms: the hint is up within its enter transition.
    _ = try f.h.advance(300 * ms);
    try testing.expect(f.visible());
    try expectRests(f.h, "focus shown");
}

test "settle gate: a locked test clock runs delay and enter within one granted budget" {
    // E2E /clock/advance grants frame-clock time only (no wall time passes): the wait must count
    // on frames so one grant covers the delay and the whole enter.
    const f = try TooltipFixture.init(500);
    defer f.deinit();
    try f.h.cx.setTestFrameStep(16);
    f.h.cx.test_clock_budget_ms = 0;
    _ = try f.h.advance(100 * ms);
    f.hover();
    f.h.cx.test_clock_budget_ms = 900;
    var i: u32 = 0;
    while (i < 200 and (f.h.cx.test_clock_budget_ms orelse 0) > 0) : (i += 1) f.h.frame();
    try testing.expect(f.visible());
}

const Spin = struct {
    fn hook(node: *core.Node) void {
        node.markRenderDirty();
    }
};

test "settle gate: a before-render hook that repaints every frame fails the gate" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    const n = try core.box(h.cx, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 } }, .{});
    try h.root.appendChild(testing.allocator, n);
    n.meta.per_frame.hooks.before_render.main = Spin.hook;
    _ = try h.advance(100 * ms);
    // The same check every other test passes must report this one.
    if (expectRests(h, "repainting hook")) |_| return error.GateDidNotFire else |_| {}
}

test "settle gate: a huge finite open delay is clamped, not overflowed" {
    const f = try TooltipFixture.init(3.0e38);
    defer f.deinit();
    f.hover();
    _ = try f.h.advance(20 * ms);
    // Clamped to an hour: the Cx sleeps until then and the hint is not up before it.
    const wait = f.h.cx.nextWakeDelayNs() orelse return error.NoDeadline;
    try testing.expect(wait <= 3600 * s);
    _ = try f.h.advance(3599 * s);
    try testing.expect(f.hidden());
}

const GestureCount = struct {
    began: u32 = 0,
    ended: u32 = 0,
    fn cb(event: @import("input/gesture_recognizer.zig").GestureEvent, ctx: *anyopaque) void {
        const self: *GestureCount = @ptrCast(@alignCast(ctx));
        switch (event.state) {
            .began => self.began += 1,
            .ended => self.ended += 1,
            else => {},
        }
    }
};

test "settle gate: a press held still begins its long press at the threshold with no other event" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    _ = try h.advance(s);
    var count: GestureCount = .{};
    _ = try h.cx.registerGesture(h.root, .long_press, .{ .long_press_min_duration_ms = 500 }, GestureCount.cb, &count);
    h.bind();
    h.cx.handleMouseDown(50, 50, .{});
    _ = try h.advance(100 * ms);
    try testing.expectEqual(@as(u32, 0), count.began);
    // Nothing else happens: the threshold itself must wake the Cx.
    const held = try h.advance(500 * ms);
    try testing.expectEqual(@as(u32, 1), count.began);
    try testing.expect(held.wakeups >= 1 and held.wakeups <= 2);
    h.bind();
    h.cx.handleMouseUpEx(50, 50, .left, .{});
    try testing.expectEqual(@as(u32, 1), count.ended);
    try expectRests(h, "long press released");
}

const Registrar = struct {
    cx: *core.Cx,
    target: *core.Node,
    began: u32 = 0,
    /// Cx frame of each `began`: both must come from the same tick.
    began_frames: [2]u64 = .{ 0, 0 },
    extra: GestureCount = .{},
    fn cb(event: @import("input/gesture_recognizer.zig").GestureEvent, ctx: *anyopaque) void {
        const self: *Registrar = @ptrCast(@alignCast(ctx));
        if (event.state != .began) return;
        if (self.began < 2) self.began_frames[self.began] = self.cx.frame_count;
        self.began += 1;
        if (self.began != 1) return;
        // Grow the recognizer array from inside the tick that emitted this.
        for (0..64) |_| _ = self.cx.registerGesture(self.target, .tap, .{}, GestureCount.cb, &self.extra) catch return;
    }
};

/// Every growth moves (no in-place resize) and freed memory is poisoned, so code that keeps an
/// element pointer or a slice across a growth reads garbage deterministically instead of the
/// still-intact old bytes.
const MovingAllocator = struct {
    backing: std.mem.Allocator,
    fn allocator(self: *MovingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *MovingAllocator = @ptrCast(@alignCast(ctx));
        return self.backing.rawAlloc(len, alignment, ret);
    }
    fn resize(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) bool {
        return false;
    }
    fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
        return null;
    }
    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *MovingAllocator = @ptrCast(@alignCast(ctx));
        @memset(memory, 0xAA);
        self.backing.rawFree(memory, alignment, ret);
    }
};

test "settle gate: a long-press callback that registers gestures does not derail the tick that called it" {
    var moving: MovingAllocator = .{ .backing = testing.allocator };
    const h = try Harness.init(moving.allocator(), .{});
    defer h.deinit();
    _ = try h.advance(s);
    var reg: Registrar = .{ .cx = h.cx, .target = h.root };
    _ = try h.cx.registerGesture(h.root, .long_press, .{ .long_press_min_duration_ms = 300 }, Registrar.cb, &reg);
    _ = try h.cx.registerGesture(h.root, .long_press, .{ .long_press_min_duration_ms = 300 }, Registrar.cb, &reg);
    h.bind();
    h.cx.handleMouseDown(40, 40, .{});
    _ = try h.advance(400 * ms);
    // Both recognizers began in the same tick, the second after the array moved (a tick that
    // walked a stale slice skips it and leaves it to a later frame).
    try testing.expectEqual(@as(u32, 2), reg.began);
    try testing.expectEqual(reg.began_frames[0], reg.began_frames[1]);
    h.bind();
    h.cx.handleMouseUpEx(40, 40, .left, .{});
}

test "settle gate: a caret flip that coincides with a relayout of the field paints both and keeps blinking" {
    // Text edits restart the blink phase, so they never meet a scheduled flip; a size change
    // does: the frame at the flip deadline both flips the caret and lays the field out again.
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    const field = try input_mod.Input(.{ .placeholder = "Name" }).mountResult(h.scope, h.cx);
    try h.root.appendChild(testing.allocator, field.node);
    _ = try h.advance(s);
    h.bind();
    h.cx.focus_manager.setFocus(field.input_container);
    _ = try h.advance(s);
    try testing.expect(!h.cx.sprites.anyActive());
    const to_flip = h.cx.nextWakeDelayNs() orelse return error.NoCaretDeadline;
    // Move the clock to the flip without running frames, then resize: the one frame that runs
    // is both the flip and the relayout (one inputBeforeRender call doing both).
    h.clock.advance(to_flip);
    const visible_before = field.state.last_blink_visible;
    h.bind();
    field.node.setWidth(260);
    h.frame();
    try testing.expect(field.state.last_blink_visible != visible_before);
    try testing.expectApproxEqAbs(@as(f32, 260), field.node.rectFromWorldOrFallback().w, 0.5);
    // Still one wake per flip afterwards.
    const after = try h.advance(5 * s);
    try testing.expect(after.wakeups >= 9 and after.wakeups <= 11);
}
