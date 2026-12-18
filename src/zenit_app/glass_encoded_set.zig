//! Glass owners on screen, as the encoder has seen them (`Cx.glass_encoded_owners`).
//!
//! A glass family probe starts counting only once its glass has been drawn, and the
//! frame that draws a glass for the first time asks for one more frame so the probe
//! picks it up. "First time" must be judged against the glass still on screen, not
//! against the previous frame's encode: a damage-scissored frame only encodes the
//! glass its damage reaches, while the rest stays on screen from the retained copy.
//! Treating those as gone made every partial frame followed by a full one look like
//! a first draw, so an idle caret blink (full) after a damage frame (partial)
//! requested an extra frame on every blink.

const std = @import("std");

/// Record this frame's encoded glass owners into `set[0..count.*]` and return whether
/// any of them was not on screen before. `complete`: the frame encoded the whole
/// surface, so its owners are exactly the glass on screen; otherwise the glass it
/// did not encode keeps its pixels and stays in the set.
pub fn note(set: []u32, count: *usize, encoded: []const u32, complete: bool) bool {
    const previous = set[0..count.*];
    var newly = false;
    for (encoded) |id| {
        if (std.mem.indexOfScalar(u32, previous, id) == null) newly = true;
    }
    if (complete) {
        const n = @min(encoded.len, set.len);
        std.mem.copyForwards(u32, set[0..n], encoded[0..n]);
        count.* = n;
        return newly;
    }
    for (encoded) |id| {
        if (std.mem.indexOfScalar(u32, set[0..count.*], id) != null) continue;
        // Full: forget the oldest entry; the next complete frame rebuilds the set.
        if (count.* == set.len) {
            std.mem.copyForwards(u32, set[0 .. set.len - 1], set[1..]);
            count.* -= 1;
        }
        set[count.*] = id;
        count.* += 1;
    }
    return newly;
}

test "a partial frame keeps glass it did not reach, so the next full frame is not a first draw" {
    var set: [8]u32 = undefined;
    var count: usize = 0;
    // First full frame draws three glass: a first draw.
    try std.testing.expect(note(&set, &count, &.{ 1, 2, 3 }, true));
    // A caret damage frame reaches none of them; they stay on screen.
    try std.testing.expect(!note(&set, &count, &.{}, false));
    try std.testing.expectEqual(@as(usize, 3), count);
    // The next blink repaints in full: nothing is new, so no extra frame.
    try std.testing.expect(!note(&set, &count, &.{ 1, 2, 3 }, true));
}

test "glass first drawn by a partial frame is new; a full frame without it drops it" {
    var set: [8]u32 = undefined;
    var count: usize = 0;
    _ = note(&set, &count, &.{1}, true);
    try std.testing.expect(note(&set, &count, &.{4}, false));
    try std.testing.expectEqualSlices(u32, &.{ 1, 4 }, set[0..count]);
    // A complete frame is authoritative: glass 4 went away.
    try std.testing.expect(!note(&set, &count, &.{1}, true));
    try std.testing.expectEqualSlices(u32, &.{1}, set[0..count]);
    // It returns: a first draw again.
    try std.testing.expect(note(&set, &count, &.{ 1, 4 }, true));
}

test "a full set forgets its oldest entry instead of dropping the new one" {
    var set: [2]u32 = undefined;
    var count: usize = 0;
    _ = note(&set, &count, &.{ 1, 2 }, true);
    try std.testing.expect(note(&set, &count, &.{3}, false));
    try std.testing.expectEqualSlices(u32, &.{ 2, 3 }, set[0..count]);
}
