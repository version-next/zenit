/// Physics primitives, reusable by any component (extracted from ScrollArea).
///
/// Modules:
/// - RubberBand: Apple UIScrollView-class rubber band damping
/// - FadeIndicator: auto fade in/out indicator (e.g., scrollbar)
const std = @import("std");

/// Apple UIScrollView-level rubber band damping
///
/// Rational function: f(x) = x*d*c / (d + c*x)
/// - Small displacement near-linear (responsive feel)
/// - Large displacement approaches d (smooth decay)
///
/// Usage:
/// ```zig
/// const rb = RubberBand{};
/// const visual = rb.clamp(raw_overscroll, viewport_size);
/// ```
pub const RubberBand = struct {
    /// Damping coefficient (Apple standard = 0.55).
    coefficient: f32 = 0.55,

    /// Map raw input distance to visual distance (damped).
    pub fn clamp(self: RubberBand, input: f32, dimension: f32) f32 {
        const c = self.coefficient;
        const d = @max(dimension, 1.0);
        const abs_x = @abs(input);
        const clamped = (abs_x * d * c) / (d + c * abs_x);
        return if (input < 0) -clamped else clamped;
    }

    /// Precise inverse of clamp: recover raw distance from visual value.
    pub fn unclamp(self: RubberBand, visual: f32, dimension: f32) f32 {
        const c = self.coefficient;
        const d = @max(dimension, 1.0);
        const abs_v = @abs(visual);
        if (abs_v == 0) return 0;
        // Rational function asymptotes to d; clamp to d*0.999 to avoid division by
        // zero.
        const max_visual = d * 0.999;
        const safe = @min(abs_v, max_visual);
        const denom = c * d - c * safe;
        // Small denominator returns reasonable large value relative to dimension.
        const saturated = d * 100;
        if (denom < 1e-6) return if (visual < 0) -saturated else saturated;
        const raw = safe * d / denom;
        return if (visual < 0) -raw else raw;
    }

    /// iOS-style incremental update: inverse recovers raw -> add delta -> remap.
    pub fn applyDelta(self: RubberBand, current_bonus: f32, raw_delta: f32, dimension: f32) f32 {
        const raw = self.unclamp(current_bonus, dimension) + raw_delta;
        return self.clamp(raw, dimension);
    }
};

/// Auto fade-in/fade-out indicator
///
/// Shows when active, auto-fades after idle time. Stays visible on hover.
///
/// Two clocks: `tick()` counts frames (one call = one 60 Hz frame); `tickAt(now_ms)` runs on
/// time, so the hold and the fade take the same time at any refresh rate, and a caller that
/// asks for no frame during the hold (`holdRemainingMs`) can wake once when it ends.
///
/// Usage:
/// ```zig
/// var indicator = FadeIndicator{};
/// indicator.onActivity();       // call on scroll
/// indicator.tickAt(now_ms);     // call each frame
/// if (indicator.holdRemainingMs(now_ms)) |ms| scheduleRedrawAfter(ms);
/// const alpha = indicator.opacity;
/// ```
pub const FadeIndicator = struct {
    /// Current opacity [0, 1].
    opacity: f32 = 0,
    /// Idle frame count (ticks since the last activity / hover; `tickAt` counts them too).
    idle_frames: u32 = 0,
    /// `tickAt`: when the current hold began (the first tick after activity / hover), and the
    /// opacity it holds. null: not idle above rest (reset by activity and hover).
    idle_since_ms: ?f64 = null,
    hold_opacity: f32 = 0,
    /// Whether hovered (no fade on hover).
    hovered: bool = false,
    /// Delay frames before fade (default 90 frames ~ 1.5s at 60fps).
    fade_delay: u32 = 90,
    /// Fade per frame (default 1/36 ~ 0.6s to fully fade).
    fade_speed: f32 = 1.0 / 36.0,
    /// Initial opacity when active.
    active_opacity: f32 = 0.7,
    /// Persistent indicator: at rest it stays at `active_opacity` (fades back to it after hover /
    /// activity instead of out). The floor is read live, so a later `active_opacity` change keeps
    /// rest and active looks equal.
    persistent: bool = false,

    /// Opacity the fade settles at when idle: `active_opacity` when persistent, else 0.
    pub fn restOpacity(self: *const FadeIndicator) f32 {
        return if (self.persistent) self.active_opacity else 0;
    }

    /// Mark active (call on scroll/interaction).
    pub fn onActivity(self: *FadeIndicator) void {
        self.idle_frames = 0;
        self.idle_since_ms = null;
        if (self.opacity < self.active_opacity) {
            self.opacity = self.active_opacity;
        }
    }

    /// Per-frame tick: handle fade logic.
    pub fn tick(self: *FadeIndicator) void {
        // Stay 100% opaque on hover.
        if (self.hovered) {
            self.opacity = 1.0;
            self.idle_frames = 0;
            return;
        }

        const rest = self.restOpacity();
        if (self.opacity < rest) self.opacity = rest;
        if (self.opacity <= rest) return;

        self.idle_frames +|= 1; // Saturating add prevents overflow.
        if (self.idle_frames > self.fade_delay) {
            self.opacity -= self.fade_speed;
            if (self.opacity < rest) self.opacity = rest;
        }
    }

    /// Hold before the fade, in ms (`fade_delay` frames at 60 Hz).
    pub fn delayMs(self: *const FadeIndicator) f64 {
        return @as(f64, @floatFromInt(self.fade_delay)) * frame_ms;
    }

    /// Fade per ms (`fade_speed` per 60 Hz frame).
    pub fn speedPerMs(self: *const FadeIndicator) f64 {
        return @as(f64, self.fade_speed) / frame_ms;
    }

    const frame_ms: f64 = 1000.0 / 60.0;

    /// Tick on time (`now_ms` on a clock that keeps running while no frame is drawn): hold for
    /// `delayMs` from the first tick after the last activity / hover, then fade at
    /// `speedPerMs` to rest. Hovered: fully opaque, no fade. A clock that steps back restarts
    /// the hold (no NaN, no early fade).
    pub fn tickAt(self: *FadeIndicator, now_ms: f64) void {
        if (self.hovered) {
            self.opacity = 1.0;
            self.idle_frames = 0;
            self.idle_since_ms = null;
            return;
        }
        const rest = self.restOpacity();
        if (self.opacity < rest) self.opacity = rest;
        if (self.opacity <= rest) {
            self.idle_since_ms = null;
            return;
        }
        if (!std.math.isFinite(now_ms)) return;
        self.idle_frames +|= 1;
        const since = self.idle_since_ms orelse blk: {
            self.idle_since_ms = now_ms;
            self.hold_opacity = self.opacity;
            break :blk now_ms;
        };
        if (now_ms < since) {
            self.idle_since_ms = now_ms;
            self.opacity = self.hold_opacity;
            return;
        }
        const past = (now_ms - since) - self.delayMs();
        if (past <= 0) {
            self.opacity = self.hold_opacity;
            return;
        }
        const faded: f64 = @as(f64, self.hold_opacity) - past * self.speedPerMs();
        self.opacity = if (faded <= rest) rest else @floatCast(faded);
    }

    /// While holding (`tickAt` seen, not yet fading): ms left until the fade starts. null when
    /// not holding (at rest, hovered, already fading, or not ticked since the last activity).
    pub fn holdRemainingMs(self: *const FadeIndicator, now_ms: f64) ?f64 {
        if (self.hovered or self.opacity <= self.restOpacity()) return null;
        const since = self.idle_since_ms orelse return null;
        if (!std.math.isFinite(now_ms)) return null;
        const left = self.delayMs() - @max(now_ms - since, 0);
        return if (left > 0) left else null;
    }

    /// Fading (past the hold, above rest): the next frame changes the opacity.
    pub fn isFading(self: *const FadeIndicator, now_ms: f64) bool {
        if (self.hovered or self.opacity <= self.restOpacity()) return false;
        if (self.idle_since_ms == null) return false;
        return self.holdRemainingMs(now_ms) == null;
    }

    /// Whether visible.
    pub fn isVisible(self: *const FadeIndicator) bool {
        return self.opacity > 0;
    }
};

// ========== Tests ==========

test "RubberBand: clamp/unclamp round-trip" {
    const rb = RubberBand{};
    const dim: f32 = 200;
    const inputs = [_]f32{ 5, 20, 50, 100, -10, -80 };
    for (inputs) |input| {
        const clamped = rb.clamp(input, dim);
        const recovered = rb.unclamp(clamped, dim);
        try std.testing.expectApproxEqAbs(input, recovered, 0.1);
    }
}

test "RubberBand: asymptotic behavior" {
    const rb = RubberBand{};
    const dim: f32 = 200;

    // Small input: damped but close to input.
    const small = rb.clamp(10, dim);
    try std.testing.expect(small > 0);
    try std.testing.expect(small <= 10.0);

    // Large input: asymptotes to dim.
    const large = rb.clamp(10000, dim);
    try std.testing.expect(large > 0);
    try std.testing.expect(large <= dim);

    // Monotone increasing.
    try std.testing.expect(large > small);

    // Negative input symmetric.
    const neg = rb.clamp(-50, dim);
    try std.testing.expect(neg < 0);
}

test "RubberBand: applyDelta cumulative" {
    const rb = RubberBand{};
    const dim: f32 = 200;

    // Continuous overshoot: accumulated damping.
    const first = rb.applyDelta(0, -5, dim);
    try std.testing.expect(first < 0);

    const second = rb.applyDelta(first, -5, dim);
    const second_increment = @abs(second - first);
    const first_increment = @abs(first);
    try std.testing.expect(second_increment < first_increment);
}

test "RubberBand: custom coefficient" {
    const rb = RubberBand{ .coefficient = 0.3 };
    const rb_standard = RubberBand{};
    const dim: f32 = 200;

    // Lower coefficient = stronger damping.
    const custom = rb.clamp(50, dim);
    const standard = rb_standard.clamp(50, dim);
    try std.testing.expect(custom < standard);
}

test "FadeIndicator: activity triggers visibility" {
    var fi = FadeIndicator{};
    try std.testing.expect(!fi.isVisible());

    fi.onActivity();
    try std.testing.expect(fi.isVisible());
    try std.testing.expectEqual(@as(f32, 0.7), fi.opacity);
}

test "FadeIndicator: fade after delay" {
    var fi = FadeIndicator{};
    fi.onActivity();

    // Within delay: no fade.
    for (0..90) |_| fi.tick();
    try std.testing.expectEqual(@as(f32, 0.7), fi.opacity);

    // After delay: start fade.
    fi.tick();
    try std.testing.expect(fi.opacity < 0.7);

    // Run enough frames: fully fade.
    for (0..40) |_| fi.tick();
    try std.testing.expectEqual(@as(f32, 0), fi.opacity);
    try std.testing.expect(!fi.isVisible());
}

test "FadeIndicator: a persistent indicator rests at the active look and fades back to it after hover" {
    var fi = FadeIndicator{ .persistent = true };
    fi.tick();
    try std.testing.expect(fi.isVisible());
    try std.testing.expectEqual(fi.active_opacity, fi.opacity);
    for (0..300) |_| fi.tick();
    try std.testing.expectEqual(fi.active_opacity, fi.opacity);
    fi.hovered = true;
    fi.tick();
    try std.testing.expectEqual(@as(f32, 1.0), fi.opacity);
    fi.hovered = false;
    for (0..300) |_| fi.tick();
    // Back at the active look, not out.
    try std.testing.expectEqual(fi.active_opacity, fi.opacity);
    // The floor follows a later active_opacity change.
    fi.active_opacity = 0.5;
    for (0..300) |_| fi.tick();
    try std.testing.expectEqual(@as(f32, 0.5), fi.opacity);
}

test "FadeIndicator: hover suppresses fade" {
    var fi = FadeIndicator{};
    fi.onActivity();

    fi.hovered = true;
    fi.tick();
    try std.testing.expectEqual(@as(f32, 1.0), fi.opacity);

    // Never fade even past delay on hover.
    for (0..200) |_| fi.tick();
    try std.testing.expectEqual(@as(f32, 1.0), fi.opacity);
}

test "FadeIndicator: activity resets fade" {
    var fi = FadeIndicator{};
    fi.onActivity();

    // Wait until fade starts.
    for (0..95) |_| fi.tick();
    try std.testing.expect(fi.opacity < 0.7);

    // Become active again.
    fi.onActivity();
    try std.testing.expectEqual(@as(f32, 0.7), fi.opacity);

    // Delay timer restarts.
    for (0..90) |_| fi.tick();
    try std.testing.expectEqual(@as(f32, 0.7), fi.opacity);
}
