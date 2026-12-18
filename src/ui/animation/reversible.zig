//! ReversibleAnimation — CSS-Transition-style reversible progress timeline (0..1).
//!
//! Drives a normalized timeline `progress ∈ [0, 1]` toward any `target ∈ [0, 1]`
//! (typically `1` for active/matched and `0` for inactive/unmatched).
//!
//! Key guarantees:
//! - **Reversible at any progress**: interrupting mid-play (e.g. `progress = 0.45`)
//!   reverses smoothly from `0.45 -> 0` with duration automatically scaled to the
//!   remaining progress (`0.45 * reverse_duration_s`), matching CSS Transitions
//!   Level 1 reversing shortening.
//! - **Re-interruptible mid-reverse**: re-activating at `0.20` immediately resumes
//!   forward `0.20 -> 1.0` from `0.20` without jumping or resetting to `0`.
//! - **Strict continuity**: evaluating easing over the single monotonic `progress`
//!   axis guarantees zero visual discontinuity on direction reversal, and lets
//!   multiple visual channels (extent, opacity, glow, scale) stay locked in phase.
const std = @import("std");
const Easing = @import("easing.zig").Easing;

pub const Direction = enum {
    idle,
    forward,
    reverse,
};

pub const ReversibleConfig = struct {
    /// Full 0 -> 1 playback duration in seconds.
    forward_duration_s: f32 = 0.24,
    /// Full 1 -> 0 reverse playback duration in seconds. `null` mirrors `forward_duration_s`.
    reverse_duration_s: ?f32 = null,
    /// Default easing curve evaluated along `progress`.
    easing: Easing = .ease_out_cubic,
};

pub const ReversibleAnimation = struct {
    config: ReversibleConfig = .{},
    /// Normalized linear timeline position in `[0, 1]`.
    progress: f32 = 0.0,
    /// Desired target position in `[0, 1]`.
    target: f32 = 0.0,

    pub fn init(config: ReversibleConfig) ReversibleAnimation {
        return .{ .config = config };
    }

    pub fn initAt(initial_progress: f32, config: ReversibleConfig) ReversibleAnimation {
        const p = std.math.clamp(initial_progress, 0.0, 1.0);
        return .{
            .config = config,
            .progress = p,
            .target = p,
        };
    }

    /// Play forward toward `1.0` from the current progress.
    pub fn play(self: *ReversibleAnimation) void {
        self.target = 1.0;
    }

    /// Play in reverse toward `0.0` from the current progress.
    pub fn reverse(self: *ReversibleAnimation) void {
        self.target = 0.0;
    }

    /// Toggle direction: `true` plays forward to `1.0`, `false` reverses to `0.0`.
    pub fn setActive(self: *ReversibleAnimation, active: bool) void {
        self.target = if (active) 1.0 else 0.0;
    }

    /// Retarget to any normalized progress in `[0, 1]`.
    pub fn setTarget(self: *ReversibleAnimation, target: f32) void {
        self.target = std.math.clamp(target, 0.0, 1.0);
    }

    /// Immediately jump both current progress and target (no animation).
    pub fn jumpTo(self: *ReversibleAnimation, p: f32) void {
        const clamped = std.math.clamp(p, 0.0, 1.0);
        self.progress = clamped;
        self.target = clamped;
    }

    /// Reset to rest (`progress = 0, target = 0`).
    pub fn reset(self: *ReversibleAnimation) void {
        self.progress = 0.0;
        self.target = 0.0;
    }

    /// Advance by `dt_s` seconds. Returns `true` while still moving toward `target`.
    pub fn step(self: *ReversibleAnimation, dt_s: f32) bool {
        if (!self.isRunning()) return false;
        if (!std.math.isFinite(dt_s) or dt_s <= 0.0) return self.isRunning();

        if (self.progress < self.target) {
            const dur = self.config.forward_duration_s;
            if (dur <= 0.0) {
                self.progress = self.target;
            } else {
                self.progress = @min(self.target, self.progress + dt_s / dur);
            }
        } else {
            const dur = self.config.reverse_duration_s orelse self.config.forward_duration_s;
            if (dur <= 0.0) {
                self.progress = self.target;
            } else {
                self.progress = @max(self.target, self.progress - dt_s / dur);
            }
        }
        if (@abs(self.progress - self.target) <= 1e-5) {
            self.progress = self.target;
        }
        return self.isRunning();
    }

    pub fn isRunning(self: *const ReversibleAnimation) bool {
        return @abs(self.progress - self.target) > 1e-5;
    }

    pub fn isVisible(self: *const ReversibleAnimation) bool {
        return self.progress > 1e-4 or self.target > 1e-4;
    }

    pub fn direction(self: *const ReversibleAnimation) Direction {
        if (!self.isRunning()) return .idle;
        return if (self.target > self.progress) .forward else .reverse;
    }

    /// Eased value in `[0, 1]` using `config.easing`.
    pub fn value(self: *const ReversibleAnimation) f32 {
        return self.config.easing.apply(self.progress);
    }

    /// Eased value in `[0, 1]` sampled with a custom curve on the same reversible timeline.
    pub fn valueWith(self: *const ReversibleAnimation, easing: Easing) f32 {
        return easing.apply(self.progress);
    }

    /// Interpolate `[from, to]` with the default easing.
    pub fn lerp(self: *const ReversibleAnimation, from: f32, to: f32) f32 {
        return from + (to - from) * self.value();
    }
};

// ========== tests ==========

test "ReversibleAnimation: play -> mid-interrupt reverse -> mid-reverse resume forward" {
    const t = std.testing;
    var anim = ReversibleAnimation.init(.{
        .forward_duration_s = 0.20,
        .reverse_duration_s = 0.20,
        .easing = .ease_out_cubic,
    });

    try t.expect(!anim.isRunning());
    try t.expectEqual(Direction.idle, anim.direction());
    try t.expectEqual(@as(f32, 0.0), anim.value());

    // 1. Play forward halfway (0.0 -> 0.50 in 100ms).
    anim.setActive(true);
    try t.expectEqual(Direction.forward, anim.direction());
    try t.expect(anim.step(0.10));
    try t.expectApproxEqAbs(@as(f32, 0.50), anim.progress, 1e-4);
    const val_at_reversal = anim.value();

    // 2. Break match mid-play: reverse immediately from 0.50 without jumping.
    anim.setActive(false);
    try t.expectEqual(Direction.reverse, anim.direction());
    try t.expectApproxEqAbs(val_at_reversal, anim.value(), 1e-6);

    // Reverse 50ms -> progress drops from 0.50 to 0.25 (proportional to remaining distance).
    try t.expect(anim.step(0.05));
    try t.expectApproxEqAbs(@as(f32, 0.25), anim.progress, 1e-4);
    const val_at_resume = anim.value();
    try t.expect(val_at_resume < val_at_reversal);

    // 3. Re-match mid-reverse: resume forward from 0.25 without resetting to 0.
    anim.setActive(true);
    try t.expectEqual(Direction.forward, anim.direction());
    try t.expectApproxEqAbs(val_at_resume, anim.value(), 1e-6);

    // Remaining distance 0.75 takes 0.75 * 0.20s = 0.15s to complete.
    try t.expect(anim.step(0.10));
    try t.expectApproxEqAbs(@as(f32, 0.75), anim.progress, 1e-4);
    try t.expect(!anim.step(0.05));
    try t.expectEqual(@as(f32, 1.0), anim.progress);
    try t.expectEqual(@as(f32, 1.0), anim.value());
    try t.expectEqual(Direction.idle, anim.direction());

    // 4. Reverse fully back to 0.0.
    anim.setActive(false);
    try t.expect(!anim.step(0.20));
    try t.expectEqual(@as(f32, 0.0), anim.progress);
    try t.expect(!anim.isVisible());
}

test "ReversibleAnimation: independent forward and reverse durations scale proportionally" {
    const t = std.testing;
    var anim = ReversibleAnimation.init(.{
        .forward_duration_s = 0.40,
        .reverse_duration_s = 0.20,
        .easing = .linear,
    });

    anim.play();
    try t.expect(anim.step(0.10)); // progress = 0.25
    try t.expectApproxEqAbs(@as(f32, 0.25), anim.progress, 1e-4);

    // Reverse from 0.25 with reverse_duration_s = 0.20 finishes in exactly 0.05s.
    anim.reverse();
    try t.expect(!anim.step(0.05));
    try t.expectEqual(@as(f32, 0.0), anim.progress);
}

test "ReversibleAnimation: zero duration completes immediately" {
    const t = std.testing;
    var anim = ReversibleAnimation.init(.{ .forward_duration_s = 0.0 });
    anim.play();
    try t.expect(!anim.step(0.016));
    try t.expectEqual(@as(f32, 1.0), anim.progress);
}
