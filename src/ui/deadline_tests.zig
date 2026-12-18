//! Deadlines for finite animations and timers: a logical end (a close that commits, a
//! notification that expires, a landing that completes) happens at its time whether or not a
//! frame runs. Driven by the manual clock harness. "Occluded" steps mirror the host loop of an
//! occluded window (src/zenit_app/runtime.zig): no frame, only `fireDueTimers`, the inboxes
//! and ready deferred work, woken only by `nextTimerDelayNs` (see
//! deadline_nsh_metrics_tests.zig for the full correspondence).
const std = @import("std");
const testing = std.testing;
const core = @import("core.zig");
const reactive = @import("reactive.zig");
const harness_mod = @import("testing/clock_harness.zig");
const overlay_stack_mod = @import("overlay_stack.zig");
const popover_mod = @import("components/popover/mod.zig");
const modal_mod = @import("components/modal/mod.zig");
const notification = @import("components/notification/mod.zig");
const scroll_area = @import("components/scroll_area/mod.zig");
const anchor_mod = @import("anchor_transition.zig");

const Harness = harness_mod.Harness;
const LayerHandle = overlay_stack_mod.LayerHandle;
const ms = std.time.ns_per_ms;
const s = std.time.ns_per_s;

// ---------------------------------------------------------------- occluded host

fn occludedBody(h: *Harness) void {
    const cx = h.cx;
    cx.fireDueTimers();
    if (cx.inboxDelayWhileUnrenderedNs() == 0) _ = cx.deliverInboxes();
    if (cx.hasReadyWork()) _ = cx.drainDeferredWork(cx.deferredBudgetUs());
}

/// An occluded host for `ns`: it sleeps until the next Cx timer (the only Cx deadline it
/// honours) and runs the occluded body there. Returns how many times it woke for one.
fn occlude(h: *Harness, ns: u64) u32 {
    const end = h.clock.awake_ns + @as(i96, @intCast(ns));
    var wakes: u32 = 0;
    var same_instant: u32 = 0;
    while (true) {
        const due = h.cx.nextTimerDelayNs() orelse break;
        if (h.clock.awake_ns + @as(i96, @intCast(due)) > end) break;
        if (due > 0) {
            h.clock.advance(due);
            same_instant = 0;
        } else {
            same_instant += 1;
            // A deadline that stays due after the body ran would spin the host.
            std.debug.assert(same_instant < 8);
        }
        wakes += 1;
        occludedBody(h);
    }
    if (end > h.clock.awake_ns) h.clock.advance(@intCast(end - h.clock.awake_ns));
    return wakes;
}

/// Becoming visible (runtime.zig syncOcclusion): one frame is requested, then the normal loop.
fn reveal(h: *Harness, ns: u64) !Harness.AdvanceResult {
    h.cx.needs_redraw = true;
    return h.advance(ns);
}

// ---------------------------------------------------------------- D1 overlay exit

const PopoverFx = struct {
    h: *Harness,
    open: *core.Signal(bool),
    content: *core.Node,
    handle: LayerHandle = undefined,

    fn init() !PopoverFx {
        const h = try Harness.init(testing.allocator, .{ .width = 800, .height = 600 });
        errdefer h.deinit();
        const pop = try popover_mod.Popover(.{ .enter_transition = .fade, .exit_transition = .fade }).mount(h.scope, h.cx);
        try h.root.appendChild(testing.allocator, pop.wrapper);
        try pop.trigger.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 32 } }, .{}));
        try pop.content.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 160 }, .height = .{ .px = 80 } }, .{}));
        var fx: PopoverFx = .{ .h = h, .open = pop.open.?, .content = pop.content };
        _ = try h.advance(s);
        try fx.setOpen(true);
        _ = try h.advance(s);
        try testing.expect(fx.shown());
        return fx;
    }

    fn deinit(self: *PopoverFx) void {
        self.h.deinit();
    }

    fn setOpen(self: *PopoverFx, v: bool) !void {
        self.h.bind();
        self.open.set(v);
    }

    /// Close and paint the close instant (a click on a visible window renders at once).
    fn close(self: *PopoverFx) !void {
        try self.setOpen(false);
        self.handle = exitingLayer(self.h) orelse return error.FixtureNoExitingLayer;
        self.h.frame();
    }

    fn layer(self: *PopoverFx) ?*overlay_stack_mod.OverlayLayer {
        return self.h.cx.overlay_stack.findLayer(self.handle);
    }

    fn committed(self: *PopoverFx) bool {
        const l = self.layer() orelse return true;
        return l.suspended;
    }

    fn exiting(self: *PopoverFx) bool {
        const l = self.layer() orelse return false;
        return !l.suspended and l.state == .exiting;
    }

    /// Open and settled: attached, on screen, fully opaque, layer live and not leaving.
    fn shown(self: *PopoverFx) bool {
        const l = exitingOrLiveLayer(self.h) orelse return false;
        return !l.suspended and l.state != .exiting and self.content.parent != null and self.content.getOpacity() > 0.98;
    }
};

fn exitingLayer(h: *Harness) ?LayerHandle {
    for (h.cx.overlay_stack.layers.items) |*slot| {
        if (slot.*) |*l| if (l.state == .exiting and !l.suspended) return l.handle;
    }
    return null;
}

fn exitingOrLiveLayer(h: *Harness) ?*overlay_stack_mod.OverlayLayer {
    for (h.cx.overlay_stack.layers.items) |*slot| {
        if (slot.*) |*l| if (!l.suspended) return l;
    }
    return null;
}

test "deadline D1: an occluded popover close commits at the exit's nominal end, waking the host once" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    try testing.expectEqual(@as(?u64, 110 * ms), fx.h.cx.nextTimerDelayNs());
    // Nothing commits early.
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 109 * ms));
    try testing.expect(fx.exiting());
    // At 110 ms the occluded host wakes once and the close commits without a frame.
    const frames_before = fx.h.frames;
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 1 * ms));
    try testing.expect(fx.committed());
    try testing.expectEqual(frames_before, fx.h.frames);
    // Nothing left to wake for while occluded.
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 10 * s));
    // Revealed: the content is released on the first frame, then the Cx rests.
    _ = try reveal(fx.h, 100 * ms);
    try testing.expect(fx.content.parent == null);
    const idle = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), idle.wakeups);
}

test "deadline D1: visible frames still finish the exit, and the deadline is gone with it" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    // The frame path: committed one frame ahead of the nominal end, as before.
    var t: u64 = 0;
    while (!fx.committed() and t < s) : (t += ms) _ = try fx.h.advance(ms);
    try testing.expectEqual(@as(u64, 100 * ms), t);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    // Reopen before the old deadline (110 ms): passing it must not close the new opening.
    try fx.setOpen(true);
    _ = try fx.h.advance(2 * s);
    try testing.expect(fx.shown());
    try testing.expect(fx.content.parent != null);
}

test "deadline D1: a timer-first commit is not repeated by the frame at the same instant" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    _ = occlude(fx.h, 110 * ms);
    try testing.expect(fx.committed());
    // The frame at the same instant (the host became visible right then) finds nothing to do
    // for the layer, and the next reopen opens normally.
    fx.h.frame();
    try testing.expect(fx.committed());
    _ = try fx.h.advance(s);
    try fx.setOpen(true);
    _ = try fx.h.advance(s);
    try testing.expect(fx.shown());
    // Close again: a fresh deadline, committed once more on time.
    try fx.close();
    try testing.expectEqual(@as(?u64, 110 * ms), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 200 * ms));
    try testing.expect(fx.committed());
}

test "deadline D1: reopening mid-exit revokes the deadline (occluded and visible)" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    _ = try fx.h.advance(50 * ms);
    try testing.expect(fx.exiting());
    try fx.setOpen(true);
    // Reversed: no deadline left to wake an occluded host, and none commits the open layer.
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 2 * s));
    _ = try reveal(fx.h, 2 * s);
    try testing.expect(fx.shown());
}

test "deadline D1: occluded, revealed for a few frames, occluded again: still commits on time" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    _ = occlude(fx.h, 30 * ms);
    // Two visible frames advance the exit; the deadline is unchanged by them.
    _ = try reveal(fx.h, 20 * ms);
    if (!fx.committed()) {
        try testing.expectEqual(@as(?u64, 60 * ms), fx.h.cx.nextTimerDelayNs());
        _ = occlude(fx.h, 59 * ms);
        try testing.expect(fx.exiting());
        _ = occlude(fx.h, 1 * ms);
    }
    try testing.expect(fx.committed());
}

test "deadline D1: a clock that steps back neither completes the exit early nor yields NaN" {
    var fx = try PopoverFx.init();
    defer fx.deinit();
    try fx.close();
    _ = try fx.h.advance(30 * ms);
    // The awake clock steps back 50 ms (a faulty source): the deadline moves out by as much,
    // nothing commits early and the frames that run see no negative time.
    fx.h.clock.awake_ns -= 50 * ms;
    try testing.expect(fx.exiting());
    try testing.expectEqual(@as(?u64, 130 * ms), fx.h.cx.nextTimerDelayNs());
    var t: u64 = 0;
    while (!fx.committed() and t < s) : (t += ms) {
        _ = try fx.h.advance(ms);
        try testing.expect(std.math.isFinite(fx.content.getOpacity()));
        try testing.expect(fx.content.getOpacity() >= 0 and fx.content.getOpacity() <= 1);
    }
    try testing.expect(fx.committed());
    // The frames had seen 30 ms before the step back; they finish the remaining 80 ms of the exit
    // (at most a frame early), never at the step itself.
    try testing.expect(t >= 60 * ms);
}

// Raw layers: the deadline path commits a set of due exits whose on_dismiss effects reshape the
// stack under it.

const RawFx = struct {
    h: *Harness,

    fn init() !RawFx {
        const h = try Harness.init(testing.allocator, .{});
        _ = try h.advance(s);
        return .{ .h = h };
    }

    fn deinit(self: *RawFx) void {
        self.h.deinit();
    }

    fn push(self: *RawFx, on_dismiss: ?*core.Signal(bool)) !LayerHandle {
        return self.h.cx.overlay_stack.push(.{
            .kind = .non_modal,
            .enter_transition = .none,
            .exit_transition = .fade,
            .on_dismiss = on_dismiss,
            .focus = .{ .restore = false, .auto_focus = false },
        });
    }

    fn layer(self: *RawFx, handle: LayerHandle) ?*overlay_stack_mod.OverlayLayer {
        return self.h.cx.overlay_stack.findLayer(handle);
    }
};

test "deadline D1: an occluded close hands focus back to the opener on time, without a frame" {
    var fx = try RawFx.init();
    defer fx.deinit();
    const h = fx.h;
    const opener = try core.box(h.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 32 } }, .{});
    opener.setFocusable(true);
    try h.root.appendChild(testing.allocator, opener);
    const inner = try core.box(h.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 32 } }, .{});
    inner.setFocusable(true);
    try h.root.appendChild(testing.allocator, inner);
    _ = try h.advance(s);
    h.bind();
    h.cx.focus_manager.setFocus(opener);
    const a = try h.cx.overlay_stack.push(.{ .kind = .non_modal, .enter_transition = .none, .exit_transition = .fade });
    const la = fx.layer(a).?;
    la.content_node = inner;
    la.previous_focus = h.cx.focus_manager.current_focus_handle;
    h.cx.focus_manager.setFocus(inner);
    h.cx.overlay_stack.beginExit(a);
    _ = occlude(h, 109 * ms);
    try testing.expectEqual(@as(?*core.Node, inner), h.cx.focus_manager.getFocused());
    const frames = h.frames;
    try testing.expectEqual(@as(u32, 1), occlude(h, 1 * ms));
    try testing.expectEqual(frames, h.frames);
    try testing.expectEqual(@as(?*core.Node, opener), h.cx.focus_manager.getFocused());
    // Nothing is left for the first visible frame to hand over again.
    try testing.expectEqual(@as(?core.NodeHandle, null), h.cx.overlay_stack.pending_focus_restore);
    h.cx.focus_manager.setFocus(inner);
    la.content_node = null;
    _ = try reveal(h, 100 * ms);
    try testing.expectEqual(@as(?*core.Node, inner), h.cx.focus_manager.getFocused());
}

test "deadline D1: a layer removed before its deadline is skipped safely" {
    var fx = try RawFx.init();
    defer fx.deinit();
    const a = try fx.push(null);
    fx.h.cx.overlay_stack.beginExit(a);
    try testing.expect(fx.h.cx.nextTimerDelayNs() != null);
    fx.h.cx.overlay_stack.removePermanently(a);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, s));
    // A new layer reusing the slot is not closed by the removed one's deadline.
    const b = try fx.push(null);
    _ = occlude(fx.h, s);
    const lb = fx.layer(b) orelse return error.TestUnexpectedResult;
    try testing.expect(!lb.suspended and lb.state == .visible);
}

const ReshapeCtx = struct {
    fx: *RawFx,
    calls: u32 = 0,
    reverse: LayerHandle = undefined,
    remove: LayerHandle = undefined,
    close_later: LayerHandle = undefined,
    pushed: [40]LayerHandle = undefined,

    fn onDismissed(self: *ReshapeCtx, now: bool, _: bool) void {
        if (now) return;
        self.calls += 1;
        const stack = &self.fx.h.cx.overlay_stack;
        // Grow the slot table (it reallocates), reverse and remove exits already snapshotted as
        // due, and start another exit.
        for (&self.pushed) |*p| p.* = self.fx.push(null) catch unreachable;
        stack.cancelExit(self.reverse, .visible);
        stack.removePermanently(self.remove);
        stack.beginExit(self.close_later);
    }
};

/// Through the host entry (Cx.fireDueTimers) effects run after the round: every exit due in it
/// commits, then on_dismiss effects reshape the stack. Called directly (no host batch) the
/// effects run inside commitExit, in the middle of the round: exits snapshotted as due but
/// reversed or removed by then must be skipped, and the slot table may have moved.
fn reshapeCase(direct: bool) !void {
    var fx = try RawFx.init();
    defer fx.deinit();
    const dismissed = try fx.h.scope.createSignal(bool, true);
    var ctx: ReshapeCtx = .{ .fx = &fx };
    try fx.h.scope.watch(dismissed, &ctx, ReshapeCtx.onDismissed);
    const a = try fx.push(dismissed);
    ctx.reverse = try fx.push(null);
    ctx.remove = try fx.push(null);
    ctx.close_later = try fx.push(null);
    const stack = &fx.h.cx.overlay_stack;
    stack.beginExit(a);
    stack.beginExit(ctx.reverse);
    stack.beginExit(ctx.remove);
    if (direct) {
        fx.h.clock.advance(110 * ms);
        // a (lowest slot) commits first; its effect runs before the other two are reached.
        try testing.expectEqual(@as(usize, 1), stack.commitDueExits());
    } else {
        try testing.expectEqual(@as(u32, 1), occlude(fx.h, 110 * ms));
    }
    try testing.expectEqual(@as(u32, 1), ctx.calls);
    try testing.expect(fx.layer(a).?.suspended);
    const reversed = fx.layer(ctx.reverse) orelse return error.TestUnexpectedResult;
    if (direct) {
        try testing.expect(!reversed.suspended and reversed.state == .visible);
    } else {
        // Committed in the same round, before the effect asked to reverse it.
        try testing.expect(reversed.suspended);
    }
    try testing.expect(fx.layer(ctx.remove) == null);
    // The exit started inside the effect has its own deadline, a full exit later.
    try testing.expectEqual(@as(?u64, 110 * ms), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 110 * ms));
    try testing.expect(fx.layer(ctx.close_later).?.suspended);
    for (ctx.pushed) |p| try testing.expect(!fx.layer(p).?.suspended);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 1), ctx.calls);
}

test "deadline D1: on_dismiss effects that open, reverse, remove and close layers after the round" {
    try reshapeCase(false);
}

test "deadline D1: on_dismiss effects that reshape the stack in the middle of the round" {
    try reshapeCase(true);
}

/// The armed-deadline count the wake checks trust, against a recount of the slots.
fn expectArmedExits(stack: *const overlay_stack_mod.OverlayStack, want: u32) !void {
    try testing.expectEqual(stack.recountExitDeadlinesForTest(), stack.exit_deadlines_armed);
    try testing.expectEqual(want, stack.exit_deadlines_armed);
}

test "deadline D1: with no exit in flight the wake checks neither scan the layers nor read the clock" {
    var fx = try RawFx.init();
    defer fx.deinit();
    const stack = &fx.h.cx.overlay_stack;
    var open: [200]LayerHandle = undefined;
    for (&open) |*o| o.* = try fx.push(null);
    _ = try fx.h.advance(100 * ms);
    stack.exit_scans = 0;
    for (0..1000) |_| {
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
        fx.h.cx.fireDueTimers();
        try testing.expectEqual(@as(usize, 0), stack.commitDueExits());
    }
    try testing.expectEqual(@as(u32, 0), stack.exit_scans);
    // One exit in flight: the scan runs again, and stops with the exit.
    stack.beginExit(open[7]);
    try expectArmedExits(stack, 1);
    try testing.expect(fx.h.cx.nextTimerDelayNs() != null);
    try testing.expect(stack.exit_scans > 0);
    _ = try fx.h.advance(s);
    try expectArmedExits(stack, 0);
    stack.exit_scans = 0;
    _ = fx.h.cx.nextTimerDelayNs();
    try testing.expectEqual(@as(u32, 0), stack.exit_scans);
}

test "deadline D1: the armed-deadline count returns to zero on every way out of an exit" {
    var fx = try RawFx.init();
    defer fx.deinit();
    const stack = &fx.h.cx.overlay_stack;
    try expectArmedExits(stack, 0);
    // commit by frames
    const a = try fx.push(null);
    stack.beginExit(a);
    stack.beginExit(a); // a second request while exiting arms nothing more
    try expectArmedExits(stack, 1);
    _ = try fx.h.advance(s);
    try testing.expect(fx.layer(a).?.suspended);
    try expectArmedExits(stack, 0);
    // commit by the deadline (no frame)
    stack.reactivateWith(a, .{ .animate = false });
    stack.beginExit(a);
    try expectArmedExits(stack, 1);
    _ = occlude(fx.h, s);
    try testing.expect(fx.layer(a).?.suspended);
    try expectArmedExits(stack, 0);
    // a direct commit mid-exit, then again on the committed layer
    stack.reactivateWith(a, .{ .animate = false });
    stack.beginExit(a);
    stack.commitExit(a);
    stack.commitExit(a);
    try expectArmedExits(stack, 0);
    // reversed: cancelExit to visible and to entering
    stack.reactivateWith(a, .{ .animate = false });
    stack.beginExit(a);
    stack.cancelExit(a, .visible);
    try expectArmedExits(stack, 0);
    stack.cancelExit(a, .visible); // not exiting: nothing to release
    stack.beginExit(a);
    stack.cancelExit(a, .entering);
    try expectArmedExits(stack, 0);
    _ = try fx.h.advance(s);
    // removed mid-exit, then the slot reused
    stack.beginExit(a);
    try expectArmedExits(stack, 1);
    stack.removePermanently(a);
    try expectArmedExits(stack, 0);
    stack.removePermanently(a);
    try expectArmedExits(stack, 0);
    const b = try fx.push(null);
    try expectArmedExits(stack, 0);
    // several at once, then clear()
    const c = try fx.push(null);
    const d = try fx.push(null);
    stack.beginExit(b);
    stack.beginExit(c);
    stack.beginExit(d);
    try expectArmedExits(stack, 3);
    stack.cancelExit(c, .visible);
    try expectArmedExits(stack, 2);
    stack.clear();
    try expectArmedExits(stack, 0);
    // a locked test clock arms none
    try fx.h.cx.setTestFrameStep(16);
    fx.h.frame();
    const e = try fx.push(null);
    stack.beginExit(e);
    try expectArmedExits(stack, 0);
}

test "deadline D1: a locked test clock keeps exits on frames alone" {
    var fx = try RawFx.init();
    defer fx.deinit();
    try fx.h.cx.setTestFrameStep(16);
    const a = try fx.push(null);
    fx.h.cx.overlay_stack.beginExit(a);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
}

/// A Modal (barrier layer, scale_fade) closed from outside a frame, as an app's worker callback
/// closes one before the window renders.
const ModalFx = struct {
    h: *Harness,
    open: *core.Signal(bool),
    dialog: *core.Node,
    handle: LayerHandle = undefined,

    fn init() !ModalFx {
        const h = try Harness.init(testing.allocator, .{ .width = 800, .height = 600 });
        errdefer h.deinit();
        const m = try modal_mod.Modal(.{ .title = "Dialog" }).mount(h.scope, h.cx);
        try m.body.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 80 } }, .{}));
        var fx: ModalFx = .{ .h = h, .open = m.open.?, .dialog = m.dialog };
        _ = try h.advance(s);
        h.bind();
        fx.open.set(true);
        _ = try h.advance(s);
        try testing.expect(fx.dialog.getOpacity() > 0.98);
        return fx;
    }

    fn deinit(self: *ModalFx) void {
        self.h.deinit();
    }

    fn close(self: *ModalFx) !void {
        self.h.bind();
        self.open.set(false);
        self.handle = exitingLayer(self.h) orelse return error.FixtureNoExitingLayer;
    }

    fn committed(self: *ModalFx) bool {
        const l = self.h.cx.overlay_stack.findLayer(self.handle) orelse return true;
        return l.suspended;
    }
};

/// What a Modal close leaves on the dialog when frames alone finish it.
fn modalClosedByFrames() !struct { opacity: f32, scale: f32 } {
    var fx = try ModalFx.init();
    defer fx.deinit();
    try fx.close();
    fx.h.frame();
    var t: u64 = 0;
    while (!fx.committed() and t < s) : (t += ms) _ = try fx.h.advance(ms);
    try testing.expect(fx.committed());
    return .{ .opacity = fx.dialog.getOpacity(), .scale = fx.dialog.style.scale_x() };
}

test "deadline D1: a Modal close the deadline commits ends where the frames end it (visible window)" {
    const by_frames = try modalClosedByFrames();
    try testing.expectEqual(@as(f32, 0), by_frames.opacity);
    var fx = try ModalFx.init();
    defer fx.deinit();
    // Closed between frames; the close instant and a few frames play part of the exit.
    try fx.close();
    fx.h.frame();
    _ = try fx.h.advance(50 * ms);
    try testing.expect(!fx.committed());
    try testing.expect(fx.dialog.getOpacity() > 0);
    // The next frame comes after the exit's nominal end (a busy host): its timers run first
    // and commit the close by deadline, before its tick could finish the transition.
    fx.h.clock.advance(150 * ms);
    fx.h.frame();
    try testing.expect(fx.committed());
    try testing.expectEqual(by_frames.opacity, fx.dialog.getOpacity());
    try testing.expectEqual(by_frames.scale, fx.dialog.style.scale_x());
    // And it stays closed: nothing asks for more frames.
    _ = try fx.h.advance(s);
    try testing.expectEqual(@as(f32, 0), fx.dialog.getOpacity());
    try testing.expect(fx.h.settled());
}

test "deadline D1: an occluded Modal close commits with the dialog at the exit's end" {
    const by_frames = try modalClosedByFrames();
    var fx = try ModalFx.init();
    defer fx.deinit();
    try fx.close();
    fx.h.frame();
    _ = try fx.h.advance(30 * ms);
    const frames = fx.h.frames;
    _ = occlude(fx.h, s);
    try testing.expect(fx.committed());
    try testing.expectEqual(frames, fx.h.frames);
    try testing.expectEqual(by_frames.opacity, fx.dialog.getOpacity());
    try testing.expectEqual(by_frames.scale, fx.dialog.style.scale_x());
    _ = try reveal(fx.h, s);
    try testing.expectEqual(by_frames.opacity, fx.dialog.getOpacity());
    // Reopened: the enter starts from the closed state and lands fully shown.
    fx.h.bind();
    fx.open.set(true);
    _ = try fx.h.advance(s);
    try testing.expect(fx.dialog.getOpacity() > 0.98);
    try testing.expectEqual(@as(f32, 1), fx.dialog.style.scale_x());
}

// ---------------------------------------------------------------- D2 notification expiry

const NoteFx = struct {
    h: *Harness,
    n: *notification.Notifier,
    expired: u32 = 0,
    expired_at_ns: ?i96 = null,
    last_expired_id: notification.Id = 0,

    fn init() !*NoteFx {
        const h = try Harness.init(testing.allocator, .{ .width = 1200, .height = 800 });
        errdefer h.deinit();
        const n = try notification.Notifier.init(h.scope, h.cx, .{ .position = .bottom_right });
        const fx = try testing.allocator.create(NoteFx);
        fx.* = .{ .h = h, .n = n };
        n.setListener(.{ .context = fx, .callback = onEvent });
        _ = try h.advance(s);
        return fx;
    }

    fn deinit(self: *NoteFx) void {
        self.h.deinit();
        testing.allocator.destroy(self);
    }

    fn onEvent(ctx: ?*anyopaque, _: *notification.Notifier, ev: notification.Event) void {
        const self: *NoteFx = @ptrCast(@alignCast(ctx.?));
        if (ev.kind != .expired) return;
        self.expired += 1;
        self.last_expired_id = ev.id;
        if (self.expired_at_ns == null) self.expired_at_ns = self.h.nowNs();
    }

    fn show(self: *NoteFx, note: notification.Notification) !notification.Id {
        self.h.bind();
        return self.n.show(note);
    }

    fn live(self: *NoteFx, id: notification.Id) bool {
        const c = self.n.cardForId(id) orelse return false;
        return !c.leaving;
    }

    fn gone(self: *NoteFx, id: notification.Id) bool {
        return self.n.cardForId(id) == null;
    }

    /// Pointer onto the card (a real move event), as a hovering user would.
    fn hover(self: *NoteFx, id: notification.Id) !void {
        const c = self.n.cardForId(id) orelse return error.NoCard;
        self.h.bind();
        self.h.cx.handleMouseMoveEx(c.rect_x + c.rect_w / 2, c.rect_y + c.rect_h / 2, .{});
    }

    fn unhover(self: *NoteFx) void {
        self.h.bind();
        self.h.cx.handleMouseMoveEx(5, 5, .{});
    }
};

test "deadline D2: a timed card whose life is not drawn runs no frames at rest and expires on time" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const shown_at = fx.h.nowNs();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(1500 * ms);
    try testing.expect(fx.live(id));
    // At rest after its entry: nothing to draw, nothing to run until the expiry.
    const rest = try fx.h.advance(1400 * ms);
    try testing.expectEqual(@as(u32, 0), rest.frames);
    var t: u64 = 0;
    while (fx.expired == 0 and t < 2 * s) : (t += ms) _ = try fx.h.advance(ms);
    try testing.expectEqual(@as(u32, 1), fx.expired);
    // Born on its first measured frame (at show here), then exactly 3000 ms: the deadline,
    // not the next frame after it (the frame path was one refresh late, 3016.7).
    const life_ms = @as(f64, @floatFromInt(fx.expired_at_ns.? - shown_at)) / ms;
    try testing.expectApproxEqAbs(@as(f64, 3000), life_ms, 1.0);
    _ = try fx.h.advance(2 * s);
    try testing.expect(fx.gone(id));
    try testing.expectEqual(@as(u32, 1), fx.expired);
    const idle = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), idle.wakeups);
}

test "deadline D2: a drawn life bar still expires on the frame that sees it, adding no wakeup" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000 });
    var t: u64 = 0;
    while (fx.expired == 0 and t < 4 * s) : (t += ms) _ = try fx.h.advance(ms);
    try testing.expectEqual(@as(u32, 1), fx.expired);
    // The frame path got there first: the trailing expiry timer is gone with the card's life.
    try testing.expect(!fx.live(id));
    try testing.expect(fx.n.expiry_timer == null);
}

test "deadline D2: hovering pauses an undrawn life (deadline withdrawn) and leaving resumes it" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(1000 * ms);
    try fx.hover(id);
    _ = try fx.h.advance(100 * ms);
    try testing.expect(fx.n.paused);
    try testing.expect(fx.n.expiry_timer == null);
    // Held far past the deadline: nothing expires, nothing wakes for it.
    _ = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), fx.expired);
    try testing.expect(fx.live(id));
    fx.unhover();
    _ = try fx.h.advance(100 * ms);
    try testing.expect(!fx.n.paused);
    try testing.expect(fx.n.expiry_timer != null);
    // About 2 s were left at the pause (born ~17 ms after show, hovered at ~1000 ms).
    _ = try fx.h.advance(1800 * ms);
    try testing.expectEqual(@as(u32, 0), fx.expired);
    _ = try fx.h.advance(300 * ms);
    try testing.expectEqual(@as(u32, 1), fx.expired);
}

test "deadline D2: the earliest of several cards drives the timer; each expires once, in order" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const a = try fx.show(.{ .title = "A", .duration_ms = 4000, .life_bar = false });
    const b = try fx.show(.{ .title = "B", .duration_ms = 2000, .life_bar = false });
    _ = try fx.h.advance(2100 * ms);
    try testing.expectEqual(@as(u32, 1), fx.expired);
    try testing.expectEqual(b, fx.last_expired_id);
    try testing.expect(fx.live(a));
    _ = try fx.h.advance(2000 * ms);
    try testing.expectEqual(@as(u32, 2), fx.expired);
    try testing.expectEqual(a, fx.last_expired_id);
    _ = try fx.h.advance(2 * s);
    try testing.expect(fx.gone(a) and fx.gone(b));
    try testing.expect(fx.n.expiry_timer == null);
}

test "deadline D2: a card dismissed before its deadline never expires and leaves no timer" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(1000 * ms);
    fx.h.bind();
    fx.n.dismiss(id);
    _ = try fx.h.advance(1000 * ms);
    try testing.expect(fx.gone(id));
    try testing.expect(fx.n.expiry_timer == null);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    _ = try fx.h.advance(5 * s);
    try testing.expectEqual(@as(u32, 0), fx.expired);
}

test "deadline D2: an occluded window expires the card on time and shows no stale exit when revealed" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000 });
    _ = try fx.h.advance(1000 * ms);
    const occluded_at = fx.h.nowNs();
    // 2000 ms of life left; a drawn life's timer trails it by the frame grace (20 ms).
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 2010 * ms));
    try testing.expectEqual(@as(u32, 0), fx.expired);
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 20 * ms));
    try testing.expectEqual(@as(u32, 1), fx.expired);
    const after_ms = @as(f64, @floatFromInt(fx.expired_at_ns.? - occluded_at)) / ms;
    try testing.expectApproxEqAbs(@as(f64, 2020), after_ms, 1.0);
    _ = occlude(fx.h, 5 * s);
    try testing.expectEqual(@as(u32, 1), fx.expired);
    // Revealed long after: the exit is already over, the card is reclaimed at once.
    const r = try reveal(fx.h, 50 * ms);
    try testing.expect(fx.gone(id));
    try testing.expect(r.frames <= 3);
    try testing.expectEqual(@as(u32, 1), fx.expired);
}

test "deadline D2: a sticky card wakes nobody at rest, and relabels its timestamp each minute" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Pinned", .sticky = true });
    _ = try fx.h.advance(2 * s);
    const idle = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), idle.wakeups);
    const c = fx.n.cardForId(id).?;
    try testing.expect(c.last_ts == .now);
    // The "now" label rolls over to "1 min ago" at one minute: one wake for it.
    const roll = try fx.h.advance(50 * s);
    try testing.expect(roll.wakeups <= 2);
    try testing.expectEqual(notification.model.RelativeTime{ .minutes = 1 }, c.last_ts);
    // No timer is armed for a sticky card.
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
}

const CloseOnExpiry = struct {
    h: *Harness,
    sub: *reactive.Scope,
    n: *notification.Notifier = undefined,
    expired: u32 = 0,
    disposed: bool = false,
    shown: ?notification.Id = null,

    fn onEvent(ctx: ?*anyopaque, n: *notification.Notifier, ev: notification.Event) void {
        const self: *CloseOnExpiry = @ptrCast(@alignCast(ctx.?));
        if (ev.kind != .expired) return;
        self.expired += 1;
        // Reentrancy: show another card, then close the whole stack from inside the callback.
        self.shown = n.show(.{ .title = "Follow-up", .duration_ms = 1000, .life_bar = false }) catch null;
        self.sub.dispose();
        self.disposed = true;
    }
};

test "deadline D2: a listener that closes the stack from the expiry timer leaves nothing behind" {
    const h = try Harness.init(testing.allocator, .{ .width = 1200, .height = 800 });
    defer h.deinit();
    const sub = try reactive.Scope.init(testing.allocator, h.scope, h.cx.owner);
    var ctx: CloseOnExpiry = .{ .h = h, .sub = sub };
    ctx.n = try notification.Notifier.init(sub, h.cx, .{ .position = .bottom_right });
    ctx.n.setListener(.{ .context = &ctx, .callback = CloseOnExpiry.onEvent });
    _ = try h.advance(s);
    h.bind();
    _ = try ctx.n.show(.{ .title = "Saved", .duration_ms = 1000, .life_bar = false });
    _ = try h.advance(500 * ms);
    // Expire through the timer alone (occluded), so the close runs inside the timer callback.
    _ = occlude(h, 1 * s);
    try testing.expectEqual(@as(u32, 1), ctx.expired);
    try testing.expect(ctx.disposed);
    try testing.expectEqual(@as(?u64, null), h.cx.nextTimerDelayNs());
    _ = try reveal(h, 2 * s);
    const idle = try h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), idle.wakeups);
}

test "deadline D2: a clock that steps back does not expire a card early" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(1000 * ms);
    fx.h.clock.awake_ns -= 500 * ms;
    _ = try fx.h.advance(2400 * ms);
    try testing.expectEqual(@as(u32, 0), fx.expired);
    try testing.expect(fx.live(id));
    _ = try fx.h.advance(200 * ms);
    try testing.expectEqual(@as(u32, 1), fx.expired);
}

test "deadline D2: after an occluded expiry, a hit-test before the first frame does not start a new card's life" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const a = try fx.show(.{ .title = "A", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(1000 * ms);
    // A expires by its timer while occluded: its exit waits for the next real frame.
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 4 * s));
    try testing.expectEqual(@as(u32, 1), fx.expired);
    // B is shown while still occluded.
    const b = try fx.show(.{ .title = "B", .duration_ms = 3000, .life_bar = false });
    _ = occlude(fx.h, 20 * s);
    // Revealed, the pointer moves before the first frame: the hit-test refresh runs the tick at
    // the frame clock of 20 s ago. Nothing may be stamped with it (B's life not started).
    for (0..5) |_| {
        fx.h.bind();
        fx.h.cx.handleMouseMoveEx(5, 5, .{});
    }
    try testing.expect(!fx.n.cardForId(b).?.measured);
    const revealed_at = fx.h.nowNs();
    _ = try reveal(fx.h, 200 * ms);
    try testing.expect(fx.gone(a));
    try testing.expect(fx.live(b));
    // B lives its full 3 s from its first frame.
    var t: u64 = 0;
    while (fx.expired == 1 and t < 5 * s) : (t += ms) _ = try fx.h.advance(ms);
    try testing.expectEqual(@as(u32, 2), fx.expired);
    const since = @as(f64, @floatFromInt(fx.h.nowNs() - revealed_at)) / ms;
    try testing.expect(since >= 3000 and since <= 3050);
    _ = try fx.h.advance(2 * s);
    const idle = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), idle.wakeups);
}

test "deadline D2: timers held while occluded (suppressed, focus in a card) hold the deadline too" {
    // Suppression says so when it starts: the life holds from there. Focus says nothing to the
    // stack: the expiry timer finds it, and holds what was left at the deadline (nothing).
    for ([_]enum { suppress, focus }{ .suppress, .focus }) |hold| {
        const fx = try NoteFx.init();
        defer fx.deinit();
        const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false, .actions = &.{.{ .label = "Undo" }} });
        _ = try fx.h.advance(1000 * ms);
        _ = occlude(fx.h, 100 * ms);
        // Held while no frame runs: the deadline comes due, the card must not expire.
        fx.h.bind();
        switch (hold) {
            .suppress => fx.n.setSuppressed(true),
            .focus => fx.h.cx.focus_manager.setFocus(fx.n.cardForId(id).?.positioner),
        }
        _ = occlude(fx.h, 5 * s);
        try testing.expectEqual(@as(u32, 0), fx.expired);
        try testing.expect(fx.live(id));
        try testing.expect(fx.n.paused);
        // Held: nothing left to wake the occluded host for.
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
        // Released and revealed: the rest of the life (about 1.9 s) runs from there.
        fx.h.bind();
        switch (hold) {
            .suppress => fx.n.setSuppressed(false),
            .focus => fx.h.cx.focus_manager.setFocus(null),
        }
        switch (hold) {
            .suppress => {
                _ = try reveal(fx.h, 1700 * ms);
                try testing.expectEqual(@as(u32, 0), fx.expired);
                _ = try fx.h.advance(400 * ms);
            },
            .focus => _ = try reveal(fx.h, 100 * ms),
        }
        try testing.expectEqual(@as(u32, 1), fx.expired);
    }
}

test "deadline D2: a locked test clock keeps expiry on the frame clock, drawn life or not" {
    inline for (.{ false, true }) |bar| {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.h.cx.setTestFrameStep(16);
        const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = bar });
        const t0 = fx.h.cx.frame_time_ms;
        for (0..30) |_| {
            fx.h.cx.requestRedraw();
            fx.h.frame();
        }
        // Frames are the only time: no deadline on the awake clock, no timer.
        try testing.expect(fx.n.cardForId(id).?.expire_at_ns == null);
        try testing.expect(fx.n.expiry_timer == null);
        // Seconds of real time between two frames (an e2e RPC pause) expire nothing.
        fx.h.clock.advance(5 * s);
        fx.h.cx.requestRedraw();
        fx.h.frame();
        try testing.expectEqual(@as(u32, 0), fx.expired);
        // The card keeps its frames coming (life drawn or not) and expires on the frame clock.
        var t: u64 = 0;
        while (fx.expired == 0 and t < 10 * s) : (t += ms) _ = try fx.h.advance(ms);
        try testing.expectEqual(@as(u32, 1), fx.expired);
        const life = fx.h.cx.frame_time_ms - t0;
        try testing.expect(life >= 3000 and life <= 3000 + 2 * 16);
    }
}

test "deadline D2: a clock locked after the deadline was armed does not expire by it; unlocked re-arms" {
    const fx = try NoteFx.init();
    defer fx.deinit();
    const id = try fx.show(.{ .title = "Saved", .duration_ms = 3000, .life_bar = false });
    _ = try fx.h.advance(500 * ms);
    try testing.expect(fx.n.expiry_timer != null);
    try fx.h.cx.setTestFrameStep(16);
    // The timer armed before the lock comes due on the awake clock: it must not expire the card.
    _ = occlude(fx.h, 5 * s);
    try testing.expectEqual(@as(u32, 0), fx.expired);
    // Nor does the next frame by the stale deadline; the frame clock moved one step.
    fx.h.cx.requestRedraw();
    fx.h.frame();
    try testing.expectEqual(@as(u32, 0), fx.expired);
    try testing.expect(fx.live(id));
    try testing.expect(fx.n.expiry_timer == null);
    // Unlocked: the remaining life (by the frame clock) is a deadline again.
    try fx.h.cx.setTestFrameStep(null);
    fx.h.cx.requestRedraw();
    fx.h.frame();
    try testing.expect(fx.n.expiry_timer != null);
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 3 * s));
    try testing.expectEqual(@as(u32, 1), fx.expired);
}

// ---------------------------------------------------------------- D3 scrollbar fade

const FadeFx = struct {
    h: *Harness,
    sa: scroll_area.ScrollAreaResult,

    fn init(refresh_ns: u64) !FadeFx {
        const h = try Harness.init(testing.allocator, .{ .refresh_ns = refresh_ns });
        errdefer h.deinit();
        const sa = try scroll_area.ScrollArea(.{ .width = 300, .height = 200, .content_height = 600 }).mount(h.scope, h.cx);
        try h.root.appendChild(testing.allocator, sa.container);
        _ = try h.advance(s);
        return .{ .h = h, .sa = sa };
    }

    fn deinit(self: *FadeFx) void {
        self.h.deinit();
    }

    /// One mouse-wheel notch down.
    fn wheel(self: *FadeFx) void {
        self.h.bind();
        _ = scroll_area.scrollEventHandler(.{ .scroll = .{ .x = 150, .y = 100, .dx = 0, .dy = -40 } }, self.sa.container.behavior.events.event_context);
    }

    fn opacity(self: *const FadeFx) f32 {
        return self.sa.state.scrollbar_fade.opacity;
    }

    /// Advance in 1 ms steps until the bar is out; ms taken (null: not within `limit_ms`).
    fn untilFaded(self: *FadeFx, limit_ms: u32) !?u32 {
        var t: u32 = 0;
        while (t < limit_ms) : (t += 1) {
            if (self.opacity() <= 0) return t;
            _ = try self.h.advance(ms);
        }
        return null;
    }
};

test "deadline D3: the scrollbar holds without frames and fades out on time, the same at 60 and 120 Hz" {
    for ([_]u64{ s / 60, s / 120 }) |refresh| {
        var fx = try FadeFx.init(refresh);
        defer fx.deinit();
        fx.wheel();
        try testing.expectEqual(@as(f32, 0.7), fx.opacity());
        _ = try fx.h.advance(300 * ms);
        // The hold: nothing changes on screen, nothing runs.
        const hold = try fx.h.advance(1100 * ms);
        try testing.expectEqual(@as(u32, 0), hold.frames);
        try testing.expectEqual(@as(u32, 0), hold.wakeups);
        try testing.expectEqual(@as(f32, 0.7), fx.opacity());
        // It names its end: the visible host sleeps until then.
        const wake = fx.h.cx.nextWakeDelayNs() orelse return error.NoWake;
        try testing.expect(wake > 50 * ms and wake <= 120 * ms);
        const left = (try fx.untilFaded(2000)) orelse return error.NeverFaded;
        // 1500 ms hold + 420 ms fade from the wheel's frame (each end on a refresh).
        try testing.expect(1400 + left >= 1920 and 1400 + left <= 1960);
        // The frame painting the bar out may trail by one refresh; then nothing at all.
        const tail = try fx.h.advance(50 * ms);
        try testing.expect(tail.frames <= 1);
        const rest = try fx.h.advance(10 * s);
        try testing.expectEqual(@as(u32, 0), rest.wakeups);
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextWakeDelayNs());
    }
}

test "deadline D3: a wheel mid-fade restores the bar and restarts the hold" {
    var fx = try FadeFx.init(s / 60);
    defer fx.deinit();
    fx.wheel();
    _ = try fx.h.advance(1700 * ms);
    try testing.expect(fx.opacity() > 0 and fx.opacity() < 0.7);
    fx.wheel();
    try testing.expectEqual(@as(f32, 0.7), fx.opacity());
    _ = try fx.h.advance(300 * ms);
    const hold = try fx.h.advance(1100 * ms);
    try testing.expectEqual(@as(u32, 0), hold.frames);
    try testing.expectEqual(@as(f32, 0.7), fx.opacity());
    const left = (try fx.untilFaded(2000)) orelse return error.NeverFaded;
    try testing.expect(1400 + left >= 1920 and 1400 + left <= 1960);
}

test "deadline D3: an occluded window is not woken for the fade, and comes back with the bar out" {
    var fx = try FadeFx.init(s / 60);
    defer fx.deinit();
    fx.wheel();
    fx.h.frame();
    // A visual deadline: no timer, the occluded host sleeps.
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 5 * s));
    // Revealed during the hold: the rest of the hold, then the fade.
    // Revealed after it: out on the first visible frame.
    const r = try reveal(fx.h, 20 * ms);
    try testing.expect(r.frames <= 2);
    try testing.expectEqual(@as(f32, 0), fx.opacity());
    // occlude -> reveal mid-hold -> occlude: the hold still ends on time.
    fx.wheel();
    fx.h.frame();
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 500 * ms));
    _ = try reveal(fx.h, 100 * ms);
    try testing.expectEqual(@as(f32, 0.7), fx.opacity());
    try testing.expectEqual(@as(u32, 0), occlude(fx.h, 2 * s));
    _ = try reveal(fx.h, 20 * ms);
    try testing.expectEqual(@as(f32, 0), fx.opacity());
}

test "deadline D3: a locked test clock keeps the hold on active frames (no wake asked)" {
    var fx = try FadeFx.init(s / 60);
    defer fx.deinit();
    try fx.h.cx.setTestFrameStep(16);
    fx.wheel();
    _ = try fx.h.advance(500 * ms);
    try testing.expectEqual(@as(f32, 0.7), fx.opacity());
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextWakeDelayNs());
}

// ---------------------------------------------------------------- D4 anchor transition landing

const AnchorFx = struct {
    h: *Harness,
    card: *core.Node,
    tab: *core.Node,
    t: ?*anchor_mod.AnchorTransition = null,
    completions: u32 = 0,
    last_phase: ?anchor_mod.Phase = null,
    landed_at_ns: ?i96 = null,
    /// Reentrancy probe: what the completion callback does.
    on_land: enum { nothing, destroy, reverse, open_layer } = .nothing,

    fn init() !*AnchorFx {
        const h = try Harness.init(testing.allocator, .{});
        errdefer h.deinit();
        const tab = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = core.Color.rgb(40, 40, 200) }, .{});
        tab.style.translate_x = 20;
        tab.style.translate_y = 10;
        try h.root.appendChild(testing.allocator, tab);
        const card = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 120 }, .height = .{ .px = 80 }, .background = core.Color.rgb(220, 70, 60) }, .{});
        card.style.translate_x = 200;
        card.style.translate_y = 150;
        try h.root.appendChild(testing.allocator, card);
        _ = try h.advance(s);
        const fx = try testing.allocator.create(AnchorFx);
        fx.* = .{ .h = h, .card = card, .tab = tab };
        fx.t = try anchor_mod.AnchorTransition.create(h.cx, card, .{ .tokens = anchor_mod.affine_tokens, .on_complete = onComplete, .on_complete_ctx = fx });
        return fx;
    }

    fn deinit(self: *AnchorFx) void {
        if (self.t) |t| t.destroy();
        self.h.deinit();
        testing.allocator.destroy(self);
    }

    fn onComplete(ctx: ?*anyopaque, phase: anchor_mod.Phase) void {
        const self: *AnchorFx = @ptrCast(@alignCast(ctx.?));
        self.completions += 1;
        self.last_phase = phase;
        if (self.landed_at_ns == null) self.landed_at_ns = self.h.nowNs();
        switch (self.on_land) {
            .nothing => {},
            .destroy => if (self.t) |t| {
                self.t = null;
                t.destroy();
            },
            .reverse => if (self.t) |t| t.expand(.{ .node = self.tab }),
            .open_layer => _ = self.h.cx.overlay_stack.push(.{ .kind = .non_modal, .enter_transition = .none, .exit_transition = .fade, .focus = .{ .restore = false, .auto_focus = false } }) catch {},
        }
    }

    fn collapse(self: *AnchorFx) void {
        self.h.bind();
        self.t.?.collapse(.{ .node = self.tab });
    }

    fn collapsed(self: *AnchorFx) bool {
        return self.t.?.phase() == .collapsed;
    }

    fn sinceMs(self: *const AnchorFx, from: i96) f64 {
        return @as(f64, @floatFromInt(self.landed_at_ns.? - from)) / ms;
    }
};

test "deadline D4: an occluded collapse lands at its end, hands the node back hidden, completes once" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    const t0 = fx.h.nowNs();
    fx.collapse();
    fx.h.frame();
    try testing.expect(fx.t.?.phase() == .collapsing);
    try testing.expectEqual(@as(u32, 1), occlude(fx.h, 2 * s));
    try testing.expectEqual(@as(u32, 1), fx.completions);
    try testing.expect(fx.last_phase.? == .collapsed);
    try testing.expectApproxEqAbs(@as(f64, 280), fx.sinceMs(t0), 1.0);
    try testing.expect(fx.collapsed());
    try testing.expect(fx.card.style.display == .none);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    // Back in view: nothing left to land.
    const r = try reveal(fx.h, 500 * ms);
    try testing.expect(r.frames <= 2);
    try testing.expectEqual(@as(u32, 1), fx.completions);
}

test "deadline D4: visible frames land first, as before, and the deadline leaves no wakeup" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    const t0 = fx.h.nowNs();
    fx.collapse();
    try testing.expect(fx.h.cx.nextTimerDelayNs() != null);
    var t: u32 = 0;
    while (fx.completions == 0 and t < 1000) : (t += 1) _ = try fx.h.advance(ms);
    try testing.expectEqual(@as(u32, 1), fx.completions);
    // The frame path credits a frame on the request: lands a frame before the nominal end.
    try testing.expectApproxEqAbs(@as(f64, 267), fx.sinceMs(t0), 1.0);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    const rest = try fx.h.advance(10 * s);
    try testing.expect(rest.wakeups <= 1);
    try testing.expectEqual(@as(u32, 1), fx.completions);
}

test "deadline D4: an expand mid-collapse withdraws the landing" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    _ = try fx.h.advance(100 * ms);
    fx.t.?.expand(.{ .node = fx.tab });
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    // Occluded: the expand has no deadline (it lands by a live handover after layout), and the
    // withdrawn collapse must not land.
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    _ = try reveal(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 1), fx.completions);
    try testing.expect(fx.last_phase.? == .expanded);
}

test "deadline D4: a collapse reversed back mid-expand is armed for what is left of it" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    _ = try fx.h.advance(1 * s);
    fx.completions = 0;
    fx.landed_at_ns = null;
    fx.t.?.expand(.{ .node = fx.tab });
    _ = try fx.h.advance(150 * ms);
    try testing.expect(fx.t.?.phase() == .expanding);
    const t0 = fx.h.nowNs();
    fx.collapse();
    const left = fx.h.cx.nextTimerDelayNs() orelse return error.NoLanding;
    try testing.expect(left > 20 * ms and left < 280 * ms);
    fx.h.frame();
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 1), fx.completions);
    try testing.expect(fx.last_phase.? == .collapsed);
    try testing.expectApproxEqAbs(@as(f64, @floatFromInt(left)) / ms, fx.sinceMs(t0), 1.0);
}

test "deadline D4: a transition destroyed before its landing leaves no timer and lands nothing" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    fx.h.frame();
    fx.t.?.destroy();
    fx.t = null;
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    // The node was given back, displayed.
    try testing.expect(fx.card.style.display != .none);
}

test "deadline D4: a node freed before its landing is dropped quietly" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    fx.h.frame();
    fx.h.bind();
    fx.h.cx.detachChild(fx.h.root, fx.card);
    fx.h.cx.freeNode(fx.card);
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    _ = try reveal(fx.h, 500 * ms);
}

test "deadline D4: a node freed under a visible flight: the frame that drops it withdraws the landing" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    fx.h.frame();
    try testing.expect(fx.t.?.land_timer != null);
    fx.h.bind();
    fx.h.cx.detachChild(fx.h.root, fx.card);
    fx.h.cx.freeNode(fx.card);
    fx.h.cx.requestRedraw();
    fx.h.frame();
    // Dropped by the frame: no landing left to wake the host for, nothing more to paint.
    try testing.expect(fx.t.?.land_timer == null);
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    const rest = try fx.h.advance(2 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
    try testing.expectEqual(@as(u32, 0), fx.completions);
}

test "deadline D4: the completion may destroy, reverse or open a layer from the landing timer" {
    for ([_]@TypeOf(@as(AnchorFx, undefined).on_land){ .destroy, .reverse, .open_layer }) |what| {
        const fx = try AnchorFx.init();
        defer fx.deinit();
        fx.on_land = what;
        fx.collapse();
        fx.h.frame();
        _ = occlude(fx.h, 2 * s);
        try testing.expectEqual(@as(u32, 1), fx.completions);
        _ = try reveal(fx.h, 2 * s);
        switch (what) {
            .destroy => try testing.expect(fx.t == null),
            // Reversed from the callback: an expand runs on frames and completes.
            .reverse => try testing.expectEqual(@as(u32, 2), fx.completions),
            else => try testing.expectEqual(@as(u32, 1), fx.completions),
        }
    }
}

test "deadline D4: a clock that steps back does not land early" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    fx.h.frame();
    fx.h.clock.awake_ns -= 100 * ms;
    _ = occlude(fx.h, 250 * ms);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    try testing.expect(fx.t.?.phase() == .collapsing);
    _ = occlude(fx.h, 200 * ms);
    try testing.expectEqual(@as(u32, 1), fx.completions);
}

test "deadline D4: occlude, reveal, occlude: lands once, on time" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    const t0 = fx.h.nowNs();
    fx.collapse();
    fx.h.frame();
    _ = occlude(fx.h, 80 * ms);
    _ = try reveal(fx.h, 60 * ms);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 1), fx.completions);
    // Frames in the middle advanced the motion, and the deadline did not move: lands at 280.
    try testing.expect(fx.sinceMs(t0) <= 281);
}

test "deadline D4: a locked test clock arms no landing" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    try fx.h.cx.setTestFrameStep(16);
    fx.collapse();
    try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
}

test "deadline D4: a clock locked mid-flight lands by frames, not by the landing armed before" {
    const fx = try AnchorFx.init();
    defer fx.deinit();
    fx.collapse();
    fx.h.frame();
    try testing.expect(fx.t.?.land_timer != null);
    try fx.h.cx.setTestFrameStep(16);
    // The landing armed on the awake clock comes due; the locked frame clock has not moved.
    _ = occlude(fx.h, 2 * s);
    try testing.expectEqual(@as(u32, 0), fx.completions);
    try testing.expect(fx.t.?.phase() == .collapsing);
    // Frames, the only time now, land it.
    _ = try reveal(fx.h, 1 * s);
    try testing.expectEqual(@as(u32, 1), fx.completions);
    try testing.expect(fx.collapsed());
}

test "deadline D4: a collapse whose allocations fail at any point lands once by frames, leaks nothing" {
    // Count what a collapse allocates, then fail each allocation in turn (and every one after
    // it): the landing timer is the last, so its failure leaves a collapse that lands by frames.
    var total: usize = 0;
    var timer_failed: u32 = 0;
    var k: usize = 0;
    while (true) : (k += 1) {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        const h = try Harness.init(failing.allocator(), .{});
        defer h.deinit();
        const tab = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = core.Color.rgb(40, 40, 200) }, .{});
        try h.root.appendChild(failing.allocator(), tab);
        const card = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 120 }, .height = .{ .px = 80 }, .background = core.Color.rgb(220, 70, 60) }, .{});
        card.style.translate_x = 200;
        card.style.translate_y = 150;
        try h.root.appendChild(failing.allocator(), card);
        _ = try h.advance(s);
        var completions: u32 = 0;
        const t = try anchor_mod.AnchorTransition.create(h.cx, card, .{ .tokens = anchor_mod.affine_tokens, .on_complete = struct {
            fn f(ctx: ?*anyopaque, _: anchor_mod.Phase) void {
                const c: *u32 = @ptrCast(@alignCast(ctx.?));
                c.* += 1;
            }
        }.f, .on_complete_ctx = &completions });
        defer t.destroy();
        h.cx.timers.shrinkAndFree(h.cx.allocator, h.cx.timers.items.len);
        const sweeping = k > 0;
        const before = failing.alloc_index;
        if (sweeping) {
            failing.fail_index = before + (k - 1);
            failing.resize_fail_index = failing.resize_index + (k - 1);
        }
        h.bind();
        t.collapse(.{ .node = tab });
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);
        if (!sweeping) total = failing.alloc_index - before;
        // The run is in flight but its landing could not be armed: frames land it.
        if (t.phase() == .collapsing and h.cx.nextTimerDelayNs() == null) timer_failed += 1;
        // Visible frames: it lands (or snapped already), exactly once, and leaves no timer.
        _ = try h.advance(1 * s);
        try testing.expectEqual(@as(u32, 1), completions);
        try testing.expect(t.phase() == .collapsed);
        try testing.expectEqual(@as(?u64, null), h.cx.nextTimerDelayNs());
        if (sweeping and k > total + 1) break;
    }
    try testing.expect(total > 0);
    // The sweep reached the timer's own allocation.
    try testing.expect(timer_failed >= 1);
}

/// Card-coloured fills at least card-wide in the frame's display list (the flying picture or
/// the live card).
fn cardFills(h: *Harness) u32 {
    var n: u32 = 0;
    for (h.cx.display_list.items.items) |it| switch (it) {
        .fill_rect => |f| if (f.color.r == 220 and f.color.g == 70 and f.w > 100) {
            n += 1;
        },
        else => {},
    };
    return n;
}

test "deadline D4: slow frames land on the deadline inside a frame, without showing the node at home" {
    // 10 Hz: the frame path would land at 300 ms; the deadline lands at 280 in the frame its
    // timer wakes (timers fire inside render, after layout). That frame must not paint the
    // card back at home for a frame.
    const h = try Harness.init(testing.allocator, .{ .refresh_ns = s / 10 });
    defer h.deinit();
    const tab = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = core.Color.rgb(40, 40, 200) }, .{});
    try h.root.appendChild(testing.allocator, tab);
    const card = try core.box(h.cx, .{ .position = .absolute, .width = .{ .px = 120 }, .height = .{ .px = 80 }, .background = core.Color.rgb(220, 70, 60) }, .{});
    card.style.translate_x = 200;
    card.style.translate_y = 150;
    try h.root.appendChild(testing.allocator, card);
    _ = try h.advance(s);
    const t = try anchor_mod.AnchorTransition.create(h.cx, card, .{ .tokens = anchor_mod.affine_tokens });
    defer t.destroy();
    try testing.expectEqual(@as(u32, 1), cardFills(h));
    const t0 = h.nowNs();
    h.bind();
    t.collapse(.{ .node = tab });
    var frames = h.frames;
    var landed_ms: ?f64 = null;
    var i: u32 = 0;
    while (i < 600) : (i += 1) {
        _ = try h.advance(ms);
        if (h.frames == frames) continue;
        frames = h.frames;
        if (t.phase() == .collapsed) {
            if (landed_ms == null) landed_ms = @as(f64, @floatFromInt(h.nowNs() - t0)) / ms;
            try testing.expectEqual(@as(u32, 0), cardFills(h));
        } else try testing.expectEqual(@as(u32, 1), cardFills(h));
    }
    try testing.expectApproxEqAbs(@as(f64, 281), landed_ms orelse return error.NeverLanded, 1.0);
}
