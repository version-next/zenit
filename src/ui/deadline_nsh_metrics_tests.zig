//! Metrics for the "animation deadline" consolidation (NSH lessons). Every scenario prints
//! `METRIC <name>=<value>` lines (value -1 means "never happened within the limit", or "no
//! deadline" for a wake). Items whose deadline landed are also hard-asserted (marked `kept:`
//! below), so a regression fails the build instead of only changing a number; the others assert
//! only fixture preconditions, so a broken fixture cannot pass for a number.
//!
//! Run: zig build test-ui -Dtest-filter="DLNSH"
//!
//! Two conditions per scenario:
//!
//!   * normal: `Harness.advance` in 1 ms slices; frames run whenever the Cx wants one, at the
//!     harness refresh (60 Hz unless a metric says otherwise), exactly as clock_harness.zig models
//!     the host loop. `frames` / `wakeups` are AdvanceResult sums.
//!
//!   * occluded: mirrors src/zenit_app/runtime.zig while `App.occluded` is true:
//!       - shouldRenderAutomaticFrame (syncOcclusion() == true branch, ~L1906): no frame is ever
//!         rendered; the loop only runs `cx.fireDueTimers()`, `cx.deliverInboxes()` when
//!         `inboxDelayWhileUnrenderedNs() == 0`, and `drainDeferredWork` when `hasReadyWork()`.
//!         `occludedStep` below calls exactly these three, in that order, and never `frame()`.
//!       - computeIdleTimeoutMs (occluded branch, ~L1751): the wait timeout is derived only from
//!         hasReadyWork, inboxDelayWhileUnrenderedNs, `nextTimerDelayNs` (Cx timers ONLY - not
//!         nextWakeDelayNs), idle trim and offscreen maintenance. So a deadline reported only via
//!         nextWakeDelayNs (scheduled redraw, caret, deferred delay, overlay enter delay, long
//!         press) does not wake an occluded window. We step the clock in 1 ms slices and run the
//!         occluded body every slice; that is a superset of the host's wakes (the host also wakes
//!         on its idle_wait fallback and runs the same body), so "never converged" here means
//!         the host cannot converge either. `occ_cx_wakes` counts slices at which one of the
//!         host's occluded wake sources was due (what would actually have woken the host).
//!       - Becoming visible again (syncOcclusion, ~L1895) sets `cx.needs_redraw = true` and frames
//!         resume; `reveal_*` metrics count frames / ms after that until convergence.
//!     Input events would still be processed while occluded; these scenarios send none.
//!
//! `wake_*` metrics read `cx.nextWakeDelayNs()` (what a visible idle host sleeps until) and
//! `cx.nextTimerDelayNs()` (the only Cx deadline the occluded host honours) at the moment the
//! occlusion starts; -1 = null (no wake point at all).
const std = @import("std");
const testing = std.testing;
const core = @import("core.zig");
const harness_mod = @import("testing/clock_harness.zig");
const overlay_stack_mod = @import("overlay_stack.zig");
const popover_mod = @import("components/popover/mod.zig");
const modal_mod = @import("components/modal/mod.zig");
const notification = @import("components/notification/mod.zig");
const scroll_area = @import("components/scroll_area/mod.zig");
const anchor_mod = @import("anchor_transition.zig");

const Harness = harness_mod.Harness;
const ms = std.time.ns_per_ms;
const s = std.time.ns_per_s;

const occlusion_limit_ns: u64 = 10 * s;
const run_limit_ns: u64 = 10 * s;

// ---------------------------------------------------------------- reporting

fn metric(comptime scenario: []const u8, comptime name: []const u8, value: anytype) void {
    std.debug.print("METRIC " ++ scenario ++ "." ++ name ++ "={d}\n", .{value});
}

fn metricMs(comptime scenario: []const u8, comptime name: []const u8, value: ?f64) void {
    if (value) |v| {
        std.debug.print("METRIC " ++ scenario ++ "." ++ name ++ "={d:.1}\n", .{v});
    } else {
        std.debug.print("METRIC " ++ scenario ++ "." ++ name ++ "=-1\n", .{});
    }
}

fn optNsToMs(v: ?u64) ?f64 {
    const x = v orelse return null;
    return @as(f64, @floatFromInt(x)) / ms;
}

/// A ms value as the metric prints it (one decimal), for asserting against the printed number.
fn roundTenth(v: ?f64) ?f64 {
    const x = v orelse return null;
    return @round(x * 10) / 10;
}

fn nsToMs(v: i96) f64 {
    return @as(f64, @floatFromInt(v)) / ms;
}

fn reportWake(comptime scenario: []const u8, h: *Harness) void {
    metricMs(scenario, "wake_next_wake_delay_ms", optNsToMs(h.cx.nextWakeDelayNs()));
    metricMs(scenario, "wake_next_timer_delay_ms", optNsToMs(h.cx.nextTimerDelayNs()));
}

// ---------------------------------------------------------------- drivers

const RunResult = struct {
    /// Clock time from the start of the run to the 1 ms slice in which `done` first held; null:
    /// never within the limit.
    ms: ?f64 = null,
    frames: u32 = 0,
    wakeups: u32 = 0,
};

/// Normal (visible) condition: run the host loop in 1 ms slices until `done` holds.
fn runUntil(h: *Harness, ctx: anytype, comptime done: fn (@TypeOf(ctx)) bool, limit_ns: u64) !RunResult {
    var r: RunResult = .{};
    const start = h.nowNs();
    if (done(ctx)) {
        r.ms = 0;
        return r;
    }
    var elapsed: u64 = 0;
    while (elapsed < limit_ns) : (elapsed += ms) {
        const a = try h.advance(ms);
        r.frames += a.frames;
        r.wakeups += a.wakeups;
        if (done(ctx)) {
            r.ms = nsToMs(h.nowNs() - start);
            return r;
        }
    }
    return r;
}

/// Normal condition with something else keeping the host rendering every refresh (another
/// animation on screen): `needs_redraw` is raised before every slice; with `dirty` the node is
/// also marked render-dirty, as an animating sibling under the same subtree would.
fn runUntilKeptAwake(h: *Harness, ctx: anytype, comptime done: fn (@TypeOf(ctx)) bool, dirty: ?*core.Node, limit_ns: u64) !RunResult {
    var r: RunResult = .{};
    const start = h.nowNs();
    var elapsed: u64 = 0;
    while (elapsed < limit_ns) : (elapsed += ms) {
        if (done(ctx)) {
            r.ms = nsToMs(h.nowNs() - start);
            return r;
        }
        h.cx.needs_redraw = true;
        if (dirty) |n| n.markRenderDirty();
        const a = try h.advance(ms);
        r.frames += a.frames;
        r.wakeups += a.wakeups;
    }
    return r;
}

/// Becoming visible after an occlusion: syncOcclusion requests a frame, then the normal loop.
fn revealUntil(h: *Harness, ctx: anytype, comptime done: fn (@TypeOf(ctx)) bool, limit_ns: u64) !RunResult {
    h.cx.needs_redraw = true;
    return runUntil(h, ctx, done, limit_ns);
}

const OccludedResult = struct {
    /// Clock time from occlusion start to the slice where `done` first held; null: never.
    ms: ?f64 = null,
    /// Slices at which one of the occluded host's wake sources was due.
    cx_wakes: u32 = 0,
};

/// The occluded host body (runtime.zig shouldRenderAutomaticFrame, occluded branch).
fn occludedBody(h: *Harness) void {
    const cx = h.cx;
    cx.fireDueTimers();
    if (cx.inboxDelayWhileUnrenderedNs() == 0) _ = cx.deliverInboxes();
    if (cx.hasReadyWork()) _ = cx.drainDeferredWork(cx.deferredBudgetUs());
}

fn occludedWakeDue(h: *Harness) bool {
    const cx = h.cx;
    if (cx.hasReadyWork()) return true;
    if (cx.inboxDelayWhileUnrenderedNs()) |d| if (d == 0) return true;
    if (cx.nextTimerDelayNs()) |d| if (d == 0) return true;
    return false;
}

/// Occluded condition: move the clock in 1 ms slices running only the occluded body, never a frame.
fn occludeUntil(h: *Harness, ctx: anytype, comptime done: fn (@TypeOf(ctx)) bool, limit_ns: u64) OccludedResult {
    var r: OccludedResult = .{};
    const start = h.nowNs();
    if (done(ctx)) {
        r.ms = 0;
        return r;
    }
    var elapsed: u64 = 0;
    while (elapsed < limit_ns) : (elapsed += ms) {
        h.clock.advance(ms);
        if (occludedWakeDue(h)) r.cx_wakes += 1;
        occludedBody(h);
        if (done(ctx)) {
            r.ms = nsToMs(h.nowNs() - start);
            return r;
        }
    }
    return r;
}

fn exitingLayer(h: *Harness) ?overlay_stack_mod.LayerHandle {
    for (h.cx.overlay_stack.layers.items) |*slot| {
        if (slot.*) |*l| if (l.state == .exiting) return l.handle;
    }
    return null;
}

// ---------------------------------------------------------------- D1a overlay exit

const OverlayFx = struct {
    h: *Harness,
    open: *core.Signal(bool),
    /// Popover content (detaches from the portal once the close has committed); null for Modal.
    content: ?*core.Node = null,
    handle: overlay_stack_mod.LayerHandle = undefined,

    const Kind = enum { popover, modal };

    fn init(kind: Kind) !OverlayFx {
        const h = try Harness.init(testing.allocator, .{ .width = 800, .height = 600 });
        errdefer h.deinit();
        var fx: OverlayFx = undefined;
        switch (kind) {
            .popover => {
                const pop = try popover_mod.Popover(.{ .enter_transition = .fade, .exit_transition = .fade }).mount(h.scope, h.cx);
                try h.root.appendChild(testing.allocator, pop.wrapper);
                try pop.trigger.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 32 } }, .{}));
                try pop.content.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 160 }, .height = .{ .px = 80 } }, .{}));
                fx = .{ .h = h, .open = pop.open.?, .content = pop.content };
            },
            .modal => {
                const m = try modal_mod.Modal(.{ .title = "Dialog" }).mount(h.scope, h.cx);
                try m.body.appendChild(testing.allocator, try core.box(h.cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 80 } }, .{}));
                fx = .{ .h = h, .open = m.open.? };
            },
        }
        _ = try h.advance(s);
        h.bind();
        fx.open.set(true);
        _ = try h.advance(s);
        return fx;
    }

    fn deinit(self: *OverlayFx) void {
        self.h.deinit();
    }

    /// Close and run the frame of the close instant (a click on a visible window paints at once).
    fn close(self: *OverlayFx) !void {
        self.h.bind();
        self.open.set(false);
        self.handle = exitingLayer(self.h) orelse return error.FixtureNoExitingLayer;
        self.h.frame();
    }

    fn committed(self: *OverlayFx) bool {
        const layer = self.h.cx.overlay_stack.findLayer(self.handle) orelse return true;
        return layer.suspended;
    }

    fn detached(self: *OverlayFx) bool {
        const c = self.content orelse return self.committed();
        return c.parent == null;
    }
};

/// Expected values for the kept D1 deadline (overlay exit commits on its own time).
const OverlayExpect = struct {
    /// Nominal exit duration: the occluded commit lands exactly here.
    exit_ms: f64,
    /// Visible frames, unchanged from the frame-driven baseline (the frame path still finishes
    /// first, a frame ahead of the nominal end).
    normal_commit_ms: f64,
    normal_commit_frames: u32,
};

fn measureOverlayExit(comptime scenario: []const u8, kind: OverlayFx.Kind, expect: OverlayExpect) !void {
    // normal
    {
        var fx = try OverlayFx.init(kind);
        defer fx.deinit();
        try fx.close();
        const r = try runUntil(fx.h, &fx, OverlayFx.committed, run_limit_ns);
        metricMs(scenario ++ ".normal", "commit_exit_ms", r.ms);
        metric(scenario ++ ".normal", "commit_exit_frames", r.frames + 1);
        const d = try runUntil(fx.h, &fx, OverlayFx.detached, run_limit_ns);
        metricMs(scenario ++ ".normal", "detach_after_commit_ms", d.ms);
        // Once committed and detached the Cx must rest: frames afterwards are leftovers.
        const rest = try fx.h.advance(10 * s);
        metric(scenario ++ ".normal", "idle10s_wakeups_after_close", rest.wakeups);
        // kept: the deadline adds no frame and no wakeup to a visible close.
        try testing.expectEqual(@as(?f64, expect.normal_commit_ms), r.ms);
        try testing.expectEqual(expect.normal_commit_frames, r.frames + 1);
        try testing.expect(rest.wakeups <= 1);
    }
    // occluded right after the close frame
    {
        var fx = try OverlayFx.init(kind);
        defer fx.deinit();
        try fx.close();
        metric(scenario ++ ".occluded", "exiting_at_occlusion", @intFromBool(fx.h.cx.overlay_stack.anyExiting()));
        reportWake(scenario ++ ".occluded", fx.h);
        const o = occludeUntil(fx.h, &fx, OverlayFx.committed, occlusion_limit_ns);
        metricMs(scenario ++ ".occluded", "commit_exit_ms", o.ms);
        metric(scenario ++ ".occluded", "occ_cx_wakes", o.cx_wakes);
        const r = try revealUntil(fx.h, &fx, OverlayFx.committed, run_limit_ns);
        metric(scenario ++ ".occluded", "reveal_frames_to_commit", r.frames);
        metricMs(scenario ++ ".occluded", "reveal_ms_to_commit", r.ms);
        const d = try runUntil(fx.h, &fx, OverlayFx.detached, run_limit_ns);
        metricMs(scenario ++ ".occluded", "reveal_detach_after_commit_ms", d.ms);
        // kept: an occluded close commits at the nominal end, waking the host exactly once,
        // and is already committed when the window comes back.
        try testing.expectEqual(@as(?f64, expect.exit_ms), o.ms);
        try testing.expectEqual(@as(u32, 1), o.cx_wakes);
        try testing.expectEqual(@as(u32, 0), r.frames);
    }
}

test "DLNSH D1a: overlay exit (Popover fade 110ms, Modal scale_fade 140ms) commits on its deadline" {
    try measureOverlayExit("d1a.popover", .popover, .{ .exit_ms = 110, .normal_commit_ms = 100, .normal_commit_frames = 7 });
    try measureOverlayExit("d1a.modal", .modal, .{ .exit_ms = 140, .normal_commit_ms = 134, .normal_commit_frames = 9 });
}

// ---------------------------------------------------------------- D1b notification expiry

const NoteFx = struct {
    h: *Harness,
    n: *notification.Notifier,
    id: notification.Id = 0,
    shown_at_ns: i96 = 0,
    expired_at_ns: ?i96 = null,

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
        if (ev.kind == .expired and ev.id == self.id and self.expired_at_ns == null) self.expired_at_ns = self.h.nowNs();
    }

    fn show(self: *NoteFx, note: notification.Notification) !void {
        self.h.bind();
        self.id = try self.n.show(note);
        self.shown_at_ns = self.h.nowNs();
    }

    fn expired(self: *NoteFx) bool {
        return self.expired_at_ns != null;
    }

    fn removed(self: *NoteFx) bool {
        return self.n.cardForId(self.id) == null;
    }

    fn expiredSinceShowMs(self: *const NoteFx) ?f64 {
        const t = self.expired_at_ns orelse return null;
        return nsToMs(t - self.shown_at_ns);
    }
};

test "DLNSH D1b: notification expiry runs on its deadline, idle stacks run no frames" {
    const duration_ms: u32 = 3000;
    // normal: expiry time against the requested duration, then removal.
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Saved", .duration_ms = duration_ms });
        const r = try runUntil(fx.h, fx, NoteFx.expired, run_limit_ns);
        const expired_ms = fx.expiredSinceShowMs();
        metricMs("d1b.normal", "expired_ms_since_show", expired_ms);
        metricMs("d1b.normal", "expiry_deviation_ms", if (expired_ms) |e| e - @as(f64, @floatFromInt(duration_ms)) else null);
        metric("d1b.normal", "show_to_expiry_frames", r.frames);
        metric("d1b.normal", "show_to_expiry_wakeups", r.wakeups);
        const rm = try runUntil(fx.h, fx, NoteFx.removed, run_limit_ns);
        metricMs("d1b.normal", "expiry_to_removed_ms", rm.ms);
        metric("d1b.normal", "expiry_to_removed_frames", rm.frames);
        const rest = try fx.h.advance(10 * s);
        metric("d1b.normal", "idle10s_wakeups_after_removed", rest.wakeups);
        // kept (no energy regression): a drawn life bar expires on its frame as before, and
        // its trailing expiry timer adds no wakeup.
        try testing.expectEqual(@as(?f64, 3016.7), roundTenth(expired_ms));
        try testing.expectEqual(@as(u32, 182), r.frames);
        try testing.expectEqual(@as(u32, 182), r.wakeups);
        try testing.expectEqual(@as(u32, 13), rm.frames);
        try testing.expect(rest.wakeups <= 1);
    }
    // normal: a sticky card at rest, 10 s of idle.
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Pinned", .sticky = true });
        _ = try fx.h.advance(2 * s);
        reportWake("d1b.sticky_idle", fx.h);
        const idle = try fx.h.advance(10 * s);
        metric("d1b.sticky_idle", "idle10s_wakeups", idle.wakeups);
        metric("d1b.sticky_idle", "idle10s_frames", idle.frames);
        // kept: no 1 s poll; the next wake is the timestamp label's minute, no timer.
        try testing.expectEqual(@as(u32, 0), idle.wakeups);
        try testing.expectEqual(@as(u32, 0), idle.frames);
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    }
    // normal: a 30 s card at rest (entry done), 10 s of idle before it is due.
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Long", .duration_ms = 30_000 });
        _ = try fx.h.advance(2 * s);
        const idle = try fx.h.advance(10 * s);
        metric("d1b.timed_idle", "idle10s_wakeups", idle.wakeups);
        metric("d1b.timed_idle", "idle10s_frames", idle.frames);
        // kept: a drawn life bar is an animation, one frame per refresh (unchanged).
        try testing.expectEqual(@as(u32, 600), idle.frames);
    }
    // normal, no life bar: the card is still once its entry ends, so expiry rides the 1 s poll.
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Saved", .duration_ms = duration_ms, .life_bar = false });
        const r = try runUntil(fx.h, fx, NoteFx.expired, run_limit_ns);
        const expired_ms = fx.expiredSinceShowMs();
        metricMs("d1b.nobar", "expired_ms_since_show", expired_ms);
        metricMs("d1b.nobar", "expiry_deviation_ms", if (expired_ms) |e| e - @as(f64, @floatFromInt(duration_ms)) else null);
        metric("d1b.nobar", "show_to_expiry_frames", r.frames);
        metric("d1b.nobar", "show_to_expiry_wakeups", r.wakeups);
        // kept: an undrawn life runs only its entry's frames, then one wake at the deadline.
        try testing.expectEqual(@as(?f64, 3000.0), roundTenth(expired_ms));
        try testing.expect(r.frames <= 30);
        try testing.expect(r.wakeups <= 30);
    }
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Long", .duration_ms = 30_000, .life_bar = false });
        _ = try fx.h.advance(2 * s);
        const idle = try fx.h.advance(10 * s);
        metric("d1b.nobar_idle", "idle10s_wakeups", idle.wakeups);
        metric("d1b.nobar_idle", "idle10s_frames", idle.frames);
        try testing.expectEqual(@as(u32, 0), idle.wakeups);
        try testing.expectEqual(@as(u32, 0), idle.frames);
    }
    // occluded 1 s after show (entry finished, life running).
    {
        const fx = try NoteFx.init();
        defer fx.deinit();
        try fx.show(.{ .title = "Saved", .duration_ms = duration_ms });
        _ = try fx.h.advance(s);
        reportWake("d1b.occluded", fx.h);
        const o = occludeUntil(fx.h, fx, NoteFx.expired, occlusion_limit_ns);
        metricMs("d1b.occluded", "expired_ms_since_occlusion", o.ms);
        metric("d1b.occluded", "occ_cx_wakes", o.cx_wakes);
        const r = try revealUntil(fx.h, fx, NoteFx.expired, run_limit_ns);
        metric("d1b.occluded", "reveal_frames_to_expiry", r.frames);
        const rm = try runUntil(fx.h, fx, NoteFx.removed, run_limit_ns);
        metric("d1b.occluded", "reveal_expiry_to_removed_frames", rm.frames);
        metricMs("d1b.occluded", "reveal_expiry_to_removed_ms", rm.ms);
        // kept: an occluded window expires the card at its deadline (2000 ms left, + the
        // 20 ms grace a drawn life's timer trails its frames by), one wake, and the window
        // that comes back finds it expired. (This scenario reveals at the expiry itself, so
        // the exit then plays in view: 217 ms.)
        try testing.expectEqual(@as(?f64, 2020.0), roundTenth(o.ms));
        try testing.expectEqual(@as(u32, 1), o.cx_wakes);
        try testing.expectEqual(@as(u32, 0), r.frames);
    }
}

// ---------------------------------------------------------------- D1c / D1e scroll area

const ScrollFx = struct {
    h: *Harness,
    sa: scroll_area.ScrollAreaResult,

    fn init(refresh_ns: u64) !ScrollFx {
        const h = try Harness.init(testing.allocator, .{ .refresh_ns = refresh_ns });
        errdefer h.deinit();
        const sa = try scroll_area.ScrollArea(.{ .width = 300, .height = 200, .content_height = 600 }).mount(h.scope, h.cx);
        try h.root.appendChild(testing.allocator, sa.container);
        _ = try h.advance(s);
        return .{ .h = h, .sa = sa };
    }

    fn deinit(self: *ScrollFx) void {
        self.h.deinit();
    }

    fn send(self: *ScrollFx, ev: @import("events.zig").ScrollEvent) void {
        self.h.bind();
        _ = scroll_area.scrollEventHandler(.{ .scroll = ev }, self.sa.container.behavior.events.event_context);
    }

    /// One mouse-wheel notch down.
    fn wheel(self: *ScrollFx) void {
        self.send(.{ .x = 150, .y = 100, .dx = 0, .dy = -40 });
    }

    /// A trackpad drag past the bottom edge, then the finger lifts (no momentum).
    fn overscrollAndLift(self: *ScrollFx) void {
        self.sa.state.scroll_y = self.sa.state.maxScrollY();
        self.send(.{ .x = 150, .y = 100, .dx = 0, .dy = 0, .phase = .began });
        self.send(.{ .x = 150, .y = 100, .dx = 0, .dy = -30, .phase = .changed });
        self.send(.{ .x = 150, .y = 100, .dx = 0, .dy = 0, .phase = .ended });
    }

    fn faded(self: *ScrollFx) bool {
        return self.sa.state.scrollbar_fade.opacity <= 0;
    }

    fn bounced(self: *ScrollFx) bool {
        const st = self.sa.state;
        return st.bonus_y == 0 and !st.bounce_active_y;
    }
};

/// kept: the hold (1500 ms) and the fade (0.7 at 1/600 per ms = 420 ms) run on time, with no
/// other frame source; `fade_frames` = the wheel's frame, one at the hold's end, then the fade's.
const FadeExpect = struct { min_ms: f64, max_ms: f64, max_frames: u32 };

fn measureFade(comptime scenario: []const u8, refresh_ns: u64, expect: FadeExpect) !void {
    var fx = try ScrollFx.init(refresh_ns);
    defer fx.deinit();
    fx.wheel();
    metric(scenario, "opacity_after_scroll_x1000", @as(i32, @intFromFloat(fx.sa.state.scrollbar_fade.opacity * 1000)));
    const r = try runUntil(fx.h, &fx, ScrollFx.faded, run_limit_ns);
    metricMs(scenario, "fade_done_ms", r.ms);
    metric(scenario, "fade_frames", r.frames);
    metric(scenario, "fade_wakeups", r.wakeups);
    metric(scenario, "idle_frames_counter", fx.sa.state.scrollbar_fade.idle_frames);
    const done = r.ms orelse return error.NeverFaded;
    try testing.expect(done >= expect.min_ms and done <= expect.max_ms);
    try testing.expect(r.frames <= expect.max_frames);
    try testing.expect(r.wakeups <= expect.max_frames);
    // Back to idle: at most the frame painting the bar out, one refresh later, then nothing.
    const tail = try fx.h.advance(50 * ms);
    try testing.expect(tail.frames <= 1);
    const rest = try fx.h.advance(10 * s);
    try testing.expectEqual(@as(u32, 0), rest.wakeups);
}

/// The fade as designed (90 held frames + 0.7/(1/36) fade frames) only plays when something else
/// keeps frames coming: measured with the host kept awake by an unrelated redraw, and by a redraw
/// that also dirties the scroll container.
fn measureFadeKeptAwake(comptime scenario: []const u8, refresh_ns: u64, dirty_container: bool) !void {
    var fx = try ScrollFx.init(refresh_ns);
    defer fx.deinit();
    fx.wheel();
    const r = try runUntilKeptAwake(fx.h, &fx, ScrollFx.faded, if (dirty_container) fx.sa.container else null, run_limit_ns);
    metricMs(scenario, "fade_done_ms", r.ms);
    metric(scenario, "fade_frames", r.frames);
    metric(scenario, "idle_frames_counter", fx.sa.state.scrollbar_fade.idle_frames);
    // kept: other frames do not speed it up (it no longer counts them): same time at 120 Hz.
    const done = r.ms orelse return error.NeverFaded;
    try testing.expect(done >= 1920 and done <= 1940);
}

test "DLNSH D1c: scrollbar fade-out runs on time, at any refresh rate, frame source or not" {
    try measureFade("d1c.normal60", std.time.ns_per_s / 60, .{ .min_ms = 1920, .max_ms = 1940, .max_frames = 30 });
    try measureFade("d1c.normal120", std.time.ns_per_s / 120, .{ .min_ms = 1920, .max_ms = 1940, .max_frames = 55 });
    try measureFadeKeptAwake("d1c.awake60_redraw", std.time.ns_per_s / 60, false);
    try measureFadeKeptAwake("d1c.awake60_dirty", std.time.ns_per_s / 60, true);
    try measureFadeKeptAwake("d1c.awake120_dirty", std.time.ns_per_s / 120, true);
    // occluded right after the scroll frame
    {
        var fx = try ScrollFx.init(std.time.ns_per_s / 60);
        defer fx.deinit();
        fx.wheel();
        fx.h.frame();
        reportWake("d1c.occluded", fx.h);
        const o = occludeUntil(fx.h, &fx, ScrollFx.faded, occlusion_limit_ns);
        metricMs("d1c.occluded", "fade_done_ms", o.ms);
        metric("d1c.occluded", "occ_cx_wakes", o.cx_wakes);
        metric("d1c.occluded", "opacity_after_occlusion_x1000", @as(i32, @intFromFloat(fx.sa.state.scrollbar_fade.opacity * 1000)));
        const r = try revealUntil(fx.h, &fx, ScrollFx.faded, run_limit_ns);
        metric("d1c.occluded", "reveal_frames_to_faded", r.frames);
        metricMs("d1c.occluded", "reveal_ms_to_faded", r.ms);
        // kept: a visual deadline. The occluded window is not woken for an opacity nobody
        // sees (no timer); its first visible frame computes the fade from time: already out.
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
        try testing.expectEqual(@as(u32, 0), o.cx_wakes);
        try testing.expect(r.frames <= 1);
        try testing.expect((r.ms orelse return error.NeverFaded) <= 17);
    }
}

test "DLNSH D1e: scroll area overscroll bounce" {
    // normal
    {
        var fx = try ScrollFx.init(std.time.ns_per_s / 60);
        defer fx.deinit();
        fx.overscrollAndLift();
        metric("d1e.normal", "bonus_at_lift_x100", @as(i32, @intFromFloat(fx.sa.state.bonus_y * 100)));
        const r = try runUntil(fx.h, &fx, ScrollFx.bounced, run_limit_ns);
        metricMs("d1e.normal", "bounce_done_ms", r.ms);
        metric("d1e.normal", "bounce_frames", r.frames);
    }
    // occluded right after the lift frame
    {
        var fx = try ScrollFx.init(std.time.ns_per_s / 60);
        defer fx.deinit();
        fx.overscrollAndLift();
        fx.h.frame();
        metric("d1e.occluded", "bounce_active_at_occlusion", @intFromBool(fx.sa.state.bounce_active_y));
        reportWake("d1e.occluded", fx.h);
        const o = occludeUntil(fx.h, &fx, ScrollFx.bounced, occlusion_limit_ns);
        metricMs("d1e.occluded", "bounce_done_ms", o.ms);
        metric("d1e.occluded", "occ_cx_wakes", o.cx_wakes);
        metric("d1e.occluded", "bonus_after_occlusion_x100", @as(i32, @intFromFloat(fx.sa.state.bonus_y * 100)));
        const r = try revealUntil(fx.h, &fx, ScrollFx.bounced, run_limit_ns);
        metric("d1e.occluded", "reveal_frames_to_settled", r.frames);
        metricMs("d1e.occluded", "reveal_ms_to_settled", r.ms);
    }
}

// ---------------------------------------------------------------- D1d anchor transition

const AnchorFx = struct {
    h: *Harness,
    card: *core.Node,
    tab: *core.Node,
    t: *anchor_mod.AnchorTransition = undefined,

    fn init() !AnchorFx {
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
        var fx: AnchorFx = .{ .h = h, .card = card, .tab = tab };
        fx.t = try anchor_mod.AnchorTransition.create(h.cx, card, .{ .tokens = anchor_mod.affine_tokens });
        return fx;
    }

    fn deinit(self: *AnchorFx) void {
        self.t.destroy();
        self.h.deinit();
    }

    fn collapse(self: *AnchorFx) void {
        self.h.bind();
        self.t.collapse(.{ .node = self.tab });
    }

    fn landed(self: *AnchorFx) bool {
        return self.t.phase() == .collapsed;
    }
};

test "DLNSH D1d: anchor transition collapse lands on its deadline (affine collapse 280ms)" {
    // normal
    {
        var fx = try AnchorFx.init();
        defer fx.deinit();
        fx.collapse();
        const r = try runUntil(fx.h, &fx, AnchorFx.landed, run_limit_ns);
        metricMs("d1d.normal", "land_ms", r.ms);
        metric("d1d.normal", "land_frames", r.frames);
        // kept: visible frames land as before (a frame ahead of the nominal end) and clear
        // the deadline; it adds no frame and no wakeup.
        try testing.expectEqual(@as(?f64, 267.0), roundTenth(r.ms));
        try testing.expectEqual(@as(u32, 17), r.frames);
        try testing.expectEqual(@as(?u64, null), fx.h.cx.nextTimerDelayNs());
    }
    // occluded right after the collapse frame
    {
        var fx = try AnchorFx.init();
        defer fx.deinit();
        fx.collapse();
        fx.h.frame();
        metric("d1d.occluded", "animating_at_occlusion", @intFromBool(fx.t.phase().isAnimating()));
        reportWake("d1d.occluded", fx.h);
        const o = occludeUntil(fx.h, &fx, AnchorFx.landed, occlusion_limit_ns);
        metricMs("d1d.occluded", "land_ms", o.ms);
        metric("d1d.occluded", "occ_cx_wakes", o.cx_wakes);
        const r = try revealUntil(fx.h, &fx, AnchorFx.landed, run_limit_ns);
        metric("d1d.occluded", "reveal_frames_to_land", r.frames);
        metricMs("d1d.occluded", "reveal_ms_to_land", r.ms);
        // kept: an occluded collapse lands at the nominal end (the 1 ms slice it falls in),
        // waking the host once, and is landed when the window comes back.
        const landed_ms = o.ms orelse return error.NeverLanded;
        try testing.expect(landed_ms >= 280 and landed_ms <= 281);
        try testing.expectEqual(@as(u32, 1), o.cx_wakes);
        try testing.expectEqual(@as(u32, 0), r.frames);
    }
}
