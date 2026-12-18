//! How long a built-in loop may wait for events before a Cx deadline is due
//!. Shared by the Windows loops; the macOS
//! runtime does the same rounding in computeIdleTimeoutMs.
const std = @import("std");

/// `cap_ms` lowered to the Cx deadline `delay_ns` away, rounded up to whole
/// milliseconds and at least 1: waking early only idles one more cycle, waking
/// late is visible latency, and 0 would spin the loop on a deadline that is
/// due but not yet run.
pub fn capMs(cap_ms: u32, delay_ns: ?u64) u32 {
    const delay = delay_ns orelse return cap_ms;
    const ms = @max(1, (delay +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms);
    return @min(cap_ms, @as(u32, @intCast(@min(ms, std.math.maxInt(u32)))));
}

test "wake deadline: no deadline keeps the cap, a nearer one lowers it" {
    try std.testing.expectEqual(@as(u32, 500), capMs(500, null));
    try std.testing.expectEqual(@as(u32, 120), capMs(500, 120 * std.time.ns_per_ms));
    try std.testing.expectEqual(@as(u32, 16), capMs(16, 900 * std.time.ns_per_ms));
}

test "wake deadline: rounds up, never 0, never overflows" {
    try std.testing.expectEqual(@as(u32, 2), capMs(500, std.time.ns_per_ms + 1));
    try std.testing.expectEqual(@as(u32, 1), capMs(500, 0));
    try std.testing.expectEqual(@as(u32, 1), capMs(500, 1));
    try std.testing.expectEqual(@as(u32, std.math.maxInt(u32)), capMs(std.math.maxInt(u32), std.math.maxInt(u64)));
}
