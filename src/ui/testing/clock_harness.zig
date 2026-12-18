//! Deterministic clock harness for Cx-level tests (internal; not a public API yet).
//!
//! Every time source a Cx schedules by (timers, deferred work, caret phase, scheduled redraws
//! and the frame clock sample) reads `Cx.io`'s `.awake` clock. The harness hands the Cx an
//! `std.Io` whose clock is a manual value, so a test moves time forward explicitly and the
//! frames a host would run in that time run in order. `advance` mirrors mygo's
//! `Tester.Advance`: the next thing due is either the next refresh (while the Cx wants a
//! frame) or the earliest wake deadline the Cx reports.
//!
//! The Io keeps `std.testing.io`'s userdata and copies its vtable, replacing only the clock
//! callbacks, which read the single active `ManualClock` (tests run one at a time; two
//! harnesses alive at once share one clock, which is what a dual-Cx comparison wants).
const std = @import("std");
const core = @import("../core.zig");
const reactive = @import("../reactive.zig");
const theme = @import("../theme.zig");

const Cx = core.Cx;
const Node = core.Node;
const Scope = reactive.Scope;

pub const ManualClock = struct {
    /// Monotonic `.awake` / `.boot` value. Starts away from zero so "since epoch" math is
    /// never degenerate.
    awake_ns: i96 = 10 * std.time.ns_per_s,
    /// Wall clock `.real` value (gesture timestamps read it). Moves with `awake_ns`.
    real_ns: i96 = 1_800_000_000 * std.time.ns_per_s,
    /// `.cpu_*` clocks only feed perf counters; they advance with time but stay separate.
    cpu_ns: i96 = 0,
    /// false: every clock read fails (ClockUnavailable), for failure-path tests.
    available: bool = true,

    pub fn advance(self: *ManualClock, ns: u64) void {
        const d: i96 = @intCast(ns);
        self.awake_ns += d;
        self.real_ns += d;
        self.cpu_ns += d;
    }
};

/// The clock the calling thread's harness Io reads. Scoped: `acquire` returns the previous
/// binding, `release` restores it, so nested harnesses (and a harness on another clock inside
/// one) unwind in order.
threadlocal var active_clock: ?*ManualClock = null;
/// `std.testing.io`'s vtable with the two clock callbacks replaced; its other callbacks still
/// receive `std.testing.io`'s own userdata.
var clock_vtable: std.Io.VTable = undefined;
var clock_vtable_ready = false;

fn clockNow(_: ?*anyopaque, clock: std.Io.Clock) std.Io.Timestamp {
    const c = active_clock orelse @panic("clock_harness: no active ManualClock");
    // An unavailable clock cannot report failure through `now`; resolution() is what
    // zenit_time.Instant.now consults first, so failure tests go through it.
    return .{ .nanoseconds = switch (clock) {
        .awake, .boot => c.awake_ns,
        .real => c.real_ns,
        .cpu_process, .cpu_thread => c.cpu_ns,
    } };
}

fn clockResolution(_: ?*anyopaque, _: std.Io.Clock) std.Io.Clock.ResolutionError!std.Io.Duration {
    const c = active_clock orelse @panic("clock_harness: no active ManualClock");
    if (!c.available) return error.ClockUnavailable;
    return .{ .nanoseconds = 1 };
}

pub const Binding = struct {
    io: std.Io,
    previous: ?*ManualClock,
};

/// Bind `clock` for the calling thread; every harness Io reads it until `release`.
pub fn acquire(clock: *ManualClock) Binding {
    if (!clock_vtable_ready) {
        clock_vtable = std.testing.io.vtable.*;
        clock_vtable.now = clockNow;
        clock_vtable.clockResolution = clockResolution;
        clock_vtable_ready = true;
    }
    const previous = active_clock;
    active_clock = clock;
    return .{ .io = .{ .userdata = std.testing.io.userdata, .vtable = &clock_vtable }, .previous = previous };
}

pub fn release(binding: Binding) void {
    active_clock = binding.previous;
}

pub const Options = struct {
    width: f32 = 400,
    height: f32 = 300,
    /// Host refresh interval while the Cx keeps wanting frames.
    refresh_ns: u64 = std.time.ns_per_s / 60,
    /// `advance` fails when this many frames run without time moving (a frame loop that
    /// never lets the clock reach a deadline) or in total for one call.
    max_frames_per_instant: u32 = 8,
    max_frames_per_advance: u32 = 100_000,
};

pub const Harness = struct {
    allocator: std.mem.Allocator,
    clock: *ManualClock,
    binding: Binding,
    owns_clock: bool,
    cx: *Cx,
    scope: *Scope,
    root: *Node,
    options: Options,
    /// Frames run so far, and the clock value at the last one.
    frames: u64 = 0,
    last_frame_ns: ?i96 = null,

    /// A Cx with a root box of the given size, an owned scope, and its own manual clock.
    pub fn init(allocator: std.mem.Allocator, options: Options) !*Harness {
        const clock = try allocator.create(ManualClock);
        clock.* = .{};
        errdefer allocator.destroy(clock);
        return initShared(allocator, clock, true, options);
    }

    /// Same, reading a clock another harness already uses (dual-Cx comparisons).
    pub fn initWithClock(allocator: std.mem.Allocator, clock: *ManualClock, options: Options) !*Harness {
        return initShared(allocator, clock, false, options);
    }

    fn initShared(allocator: std.mem.Allocator, clock: *ManualClock, owns_clock: bool, options: Options) !*Harness {
        // One clock per thread at a time: harnesses alive together must share it, or one Cx
        // would silently read the other's time.
        std.debug.assert(active_clock == null or active_clock == clock);
        const self = try allocator.create(Harness);
        errdefer allocator.destroy(self);
        const binding = acquire(clock);
        errdefer release(binding);
        const cx = try Cx.init(allocator, binding.io);
        errdefer cx.deinit();
        cx.tokens = &theme.light;
        cx.setViewport(options.width, options.height);
        const root = try core.box(cx, .{ .width = .{ .px = options.width }, .height = .{ .px = options.height } }, .{});
        cx.root = root;
        const scope = try Scope.init(allocator, null, cx.owner);
        self.* = .{
            .allocator = allocator,
            .clock = clock,
            .binding = binding,
            .owns_clock = owns_clock,
            .cx = cx,
            .scope = scope,
            .root = root,
            .options = options,
        };
        return self;
    }

    pub fn deinit(self: *Harness) void {
        self.scope.dispose();
        // cx.deinit frees the node tree it still roots.
        self.cx.deinit();
        release(self.binding);
        if (self.owns_clock) self.allocator.destroy(self.clock);
        self.allocator.destroy(self);
    }

    pub fn nowNs(self: *const Harness) i96 {
        return self.clock.awake_ns;
    }

    /// Bind this Cx's frame clock, as a host does before delivering input to it.
    pub fn bind(self: *Harness) void {
        self.cx.bindFrameClock();
    }

    /// One frame in the order the macOS host runs it (zenit_app/runtime.zig renderFrame and
    /// renderer.frameWithPresentation): inboxes, deferred work, clock, layout, render (which
    /// fires due timers first), deferred work again.
    pub fn frame(self: *Harness) void {
        const cx = self.cx;
        cx.bindFrameClock();
        _ = cx.deliverInboxes();
        if (cx.hasReadyWork()) _ = cx.drainDeferredWork(cx.deferredBudgetUs());
        cx.advanceFrameClock();
        cx.layout();
        _ = cx.render();
        if (cx.hasReadyWork()) _ = cx.drainDeferredWork(cx.deferredBudgetUs());
        self.frames += 1;
        self.last_frame_ns = self.clock.awake_ns;
    }

    /// When the host would next run a frame, relative to now: 0 for work due now, the next
    /// refresh while the Cx wants frames (or a deadline before it), else its earliest wake
    /// deadline. null: nothing will ever wake it.
    ///
    /// Reads the deadline before `wantsFrame`, as the macOS host does: `wantsFrame` consumes
    /// an expired scheduled redraw, promotes deferred work and records idleness, so it is
    /// called exactly once per decision.
    pub fn nextDueNs(self: *Harness) ?u64 {
        const cx = self.cx;
        const deadline = cx.nextWakeDelayNs();
        if (cx.wantsFrame()) {
            const last = self.last_frame_ns orelse return 0;
            const next = last + @as(i96, @intCast(self.options.refresh_ns));
            const refresh: u64 = if (next <= self.clock.awake_ns) 0 else @intCast(next - self.clock.awake_ns);
            return if (deadline) |d| @min(d, refresh) else refresh;
        }
        return deadline;
    }

    pub const AdvanceResult = struct {
        /// Frames run inside the interval.
        frames: u32 = 0,
        /// Times the host woke: one per distinct instant it reached for a frame or a deadline,
        /// whether or not a frame then ran.
        wakeups: u32 = 0,
    };

    /// Move the clock forward by `ns`, running every frame due meanwhile at its time.
    ///
    /// Each step jumps to the next candidate instant first and then decides there, as a host
    /// woken by its display link or wait timeout does (zenit_app/runtime.zig
    /// shouldRenderAutomaticFrame): a deadline that has come due is seen by `wantsFrame` at its
    /// own instant, so the frame it asks for runs with the clock at that instant.
    pub fn advance(self: *Harness, ns: u64) !AdvanceResult {
        var result: AdvanceResult = .{};
        const end = self.clock.awake_ns + @as(i96, @intCast(ns));
        var frames_at_instant: u32 = 0;
        var idle_wakes_at_instant: u32 = 0;
        var last_instant: ?i96 = null;
        while (true) {
            const due = self.nextDueNs() orelse break;
            if (self.clock.awake_ns + @as(i96, @intCast(due)) > end) break;
            if (due > 0) self.clock.advance(due);
            if (last_instant == null or last_instant.? != self.clock.awake_ns) {
                result.wakeups += 1;
                frames_at_instant = 0;
                idle_wakes_at_instant = 0;
            }
            last_instant = self.clock.awake_ns;
            if (self.cx.wantsFrame()) {
                self.frame();
                result.frames += 1;
                frames_at_instant += 1;
                if (frames_at_instant > self.options.max_frames_per_instant) return error.FrameLoopWithoutTime;
                if (result.frames >= self.options.max_frames_per_advance) return error.TooManyFrames;
            } else {
                // Woken for a deadline that, now reached, gives the host nothing to do. Once is a
                // wakeup the gate counts; again at the same instant the deadline never clears.
                idle_wakes_at_instant += 1;
                if (idle_wakes_at_instant > self.options.max_frames_per_instant) return error.DeadlineWithoutWork;
            }
        }
        if (end > self.clock.awake_ns) self.clock.advance(@intCast(end - self.clock.awake_ns));
        return result;
    }

    /// True when the Cx neither wants a frame nor has any future wake deadline.
    pub fn settled(self: *Harness) bool {
        return self.nextDueNs() == null;
    }
};

// ---------------------------------------------------------------- tests

const testing = std.testing;

test "clock harness: an idle Cx settles and wakes nobody" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    _ = try h.advance(std.time.ns_per_s);
    try testing.expect(h.settled());
    const r = try h.advance(3600 * std.time.ns_per_s);
    try testing.expectEqual(@as(u32, 0), r.wakeups);
}

fn noteFired(raw: ?*anyopaque) void {
    const fired: *u32 = @ptrCast(@alignCast(raw.?));
    fired.* += 1;
}

test "clock harness: a timer fires at its deadline and not before" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    _ = try h.advance(std.time.ns_per_s);
    var fired: u32 = 0;
    _ = try h.cx.setTimer(250 * std.time.ns_per_ms, noteFired, &fired);
    try testing.expectEqual(@as(?u64, 250 * std.time.ns_per_ms), h.nextDueNs());
    _ = try h.advance(249 * std.time.ns_per_ms);
    try testing.expectEqual(@as(u32, 0), fired);
    const r = try h.advance(2 * std.time.ns_per_ms);
    try testing.expectEqual(@as(u32, 1), fired);
    try testing.expect(r.wakeups >= 1);
    _ = try h.advance(std.time.ns_per_s);
    try testing.expect(h.settled());
}

test "clock harness: a cleared timer never wakes the Cx" {
    const h = try Harness.init(testing.allocator, .{});
    defer h.deinit();
    _ = try h.advance(std.time.ns_per_s);
    var fired: u32 = 0;
    const id = try h.cx.setTimer(100 * std.time.ns_per_ms, noteFired, &fired);
    h.cx.clearTimer(id);
    const r = try h.advance(3600 * std.time.ns_per_s);
    try testing.expectEqual(@as(u32, 0), fired);
    try testing.expectEqual(@as(u32, 0), r.wakeups);
}

test "clock harness: a Cx that asks for a frame every frame is caught" {
    const h = try Harness.init(testing.allocator, .{ .max_frames_per_advance = 1000 });
    defer h.deinit();
    _ = try h.advance(std.time.ns_per_s);
    // Negative control for the settle gate: a source that re-requests forever must show up
    // as one wakeup per refresh, not as a settled Cx.
    var count: u32 = 0;
    var i: u32 = 0;
    while (i < 30) : (i += 1) {
        h.cx.needs_redraw = true;
        const r = try h.advance(h.options.refresh_ns);
        count += r.wakeups;
    }
    try testing.expect(count >= 30);
}

test "Cx.init releases everything when the clock is unavailable" {
    var clock: ManualClock = .{ .available = false };
    const binding = acquire(&clock);
    defer release(binding);
    try testing.expectError(error.ClockUnavailable, Cx.init(testing.allocator, binding.io));
}
