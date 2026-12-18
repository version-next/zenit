//! A visible preparation may only insert local caret draws into an unchanged
//! hidden scene. Never put a draw over an occluder or flatten an effect group.
const std = @import("std");
pub const Item = struct {
    label: []const u8 = "",
    digest: u64,
    bounds: [4]f32,
    paint_bounds: ?[4]f32 = null,
    unbounded: bool = false,
    clip: bool = false,
    clip_delta: i8 = 0,
    effect_delta: i8 = 0,
    /// An effect begin whose children reach the screen only inside its own envelope
    /// (opacity layer: composited from its own target; rounded clip: clipped to its shape),
    /// with clips of their own: pops past its start and clips left open at its end do not
    /// carry across it. A backdrop blur begin is not one: it composites the blurred backdrop,
    /// then its children draw in place, anywhere, on the shared clip stack.
    encloses: bool = false,
    drawable: bool = true,
    local_caret: bool = false,
};
fn overlaps(a: [4]f32, b: [4]f32) bool {
    return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3];
}
pub const Plan = struct {
    selected: []bool,
    /// Later bounded, effect-free draws that reach a patch over an added caret draw.
    /// Non-zero: the patch must be the visible scene's own pixels in its order
    /// (caret below them), never the caret alone composited over hidden pixels.
    occluders: usize = 0,
    pub fn deinit(self: Plan, allocator: std.mem.Allocator) void {
        allocator.free(self.selected);
    }
};
/// `selected`: the caret draws, every later draw reaching a patch above them, and
/// their balanced clip ancestry, in the visible order.
pub fn plan(allocator: std.mem.Allocator, hidden: []const Item, visible: []const Item, rects: []const [4]f32, patches: []const [4]f32) !Plan {
    const selected = try allocator.alloc(bool, visible.len);
    errdefer allocator.free(selected);
    @memset(selected, false);
    var next: usize = 0;
    var depth: i32 = 0;
    var additions: usize = 0;
    var occluders: usize = 0;
    var clips: [64]usize = undefined;
    var clip_depth: usize = 0;
    // Open enclosing effect groups whose own envelope was checked and misses every patch.
    // Their children reach the screen only inside that envelope, so inside such groups
    // nothing (bounded or not) can paint over a caret.
    var sealed: i32 = 0;
    // Per open effect group: the clip depth at its begin if it encloses its children.
    var clip_bases: [64]?usize = undefined;
    for (visible, 0..) |item, i| {
        const matches = next < hidden.len and item.digest == hidden[next].digest;
        if (matches) {
            next += 1;
            // A later paint could obscure a caret. Copying its hidden pixels
            // first and drawing the caret last would reverse this ordering, so
            // it is replayed above the caret, in order. The opaque native patch
            // replaces its *whole crop*: a later draw touching only its
            // AA/alignment fringe counts too.
            const inside_sealed = depth > 0 and sealed == depth;
            if (item.drawable and !inside_sealed) occlusion: for (visible[0..i], selected[0..i]) |earlier, added| {
                if (!added or !earlier.drawable) continue;
                for (patches) |patch| {
                    if (!overlaps(earlier.bounds, patch) or
                        !(item.unbounded or overlaps(item.paint_bounds orelse item.bounds, patch))) continue;
                    // Replay needs a trusted local envelope and plain source-over
                    // painting: no unknown extent, no composited effect group.
                    if (item.unbounded or depth != 0 or item.effect_delta != 0) {
                        std.log.debug("[caret-replay] occluder label={s} unbounded={} depth={d} effect={d} bounds={any} patch={any}", .{ item.label, item.unbounded, depth, item.effect_delta, item.paint_bounds orelse item.bounds, patch });
                        return error.CaretOccluded;
                    }
                    selected[i] = true;
                    for (clips[0..clip_depth]) |begin| selected[begin] = true;
                    occluders += 1;
                    break :occlusion;
                }
            };
            // One clip stack, as the encoder keeps it: a clip may open outside a backdrop blur
            // group and close inside it. A group with its own clip stack is not modelled
            // beyond balance: crossing its boundary rejects.
            if (item.clip) {
                if (item.clip_delta == 1) {
                    if (clip_depth == clips.len) return error.InvalidCaretStructure;
                    clips[clip_depth] = i;
                    clip_depth += 1;
                } else {
                    if (clip_depth == 0) return error.InvalidCaretStructure;
                    const isolated_base = for (0..@intCast(depth)) |k| {
                        if (clip_bases[@as(usize, @intCast(depth)) - 1 - k]) |base| break base;
                    } else null;
                    if (isolated_base) |base| if (clip_depth == base) return error.InvalidCaretStructure;
                    clip_depth -= 1;
                    selected[i] = selected[clips[clip_depth]];
                }
            }
        } else {
            if (depth != 0 or !item.local_caret) {
                std.log.warn("[caret-replay] mismatch visible={d}/{s} hidden={d}/{s} depth={d} bounds={any} expected={any}", .{ i, item.label, next, if (next < hidden.len) hidden[next].label else "end", depth, item.bounds, if (next < hidden.len) hidden[next].bounds else [4]f32{ 0, 0, 0, 0 } });
                return error.NonLocalCaretChange;
            }
            var contained = false;
            for (rects) |r| {
                if (item.bounds[0] >= r[0] - 0.01 and item.bounds[1] >= r[1] - 0.01 and
                    item.bounds[0] + item.bounds[2] <= r[0] + r[2] + 0.01 and
                    item.bounds[1] + item.bounds[3] <= r[1] + r[3] + 0.01) contained = true;
            }
            if (!contained) return error.UndeclaredCaretChange;
            selected[i] = true;
            for (clips[0..clip_depth]) |begin| selected[begin] = true;
            additions += 1;
        }
        // Only an enclosing group opened where every outer group is sealed, whose begin is
        // a bounded drawable that passed the occlusion check above, seals.
        if (item.effect_delta > 0 and sealed == depth and matches and item.drawable and !item.unbounded and item.encloses) sealed += 1;
        if (item.effect_delta < 0 and sealed == depth) sealed -= 1;
        if (item.effect_delta > 0) {
            if (depth >= clip_bases.len) return error.InvalidCaretStructure;
            clip_bases[@intCast(depth)] = if (item.encloses) clip_depth else null;
        } else if (item.effect_delta < 0 and depth > 0) {
            if (clip_bases[@intCast(depth - 1)]) |base| if (clip_depth != base) return error.InvalidCaretStructure;
        }
        depth += item.effect_delta;
        if (depth < 0 or sealed < 0) return error.InvalidCaretStructure;
    }
    // A declared caret may be entirely clipped or suppressed after preedit.
    // Identical scenes need no added draw; flipping the copied background is
    // equivalent to both ordinary phases, and still avoids idle GPU frames.
    if (next != hidden.len or depth != 0 or clip_depth != 0) {
        std.log.warn("[caret-replay] incomplete hidden={d}/{d} effects={d} clips={d} additions={d}", .{ next, hidden.len, depth, clip_depth, additions });
        return error.NonLocalCaretChange;
    }
    return .{ .selected = selected, .occluders = occluders };
}
test "caret patch rejects content changes and effects, and replays later occlusion" {
    const bg: Item = .{ .digest = 1, .bounds = .{ 0, 0, 100, 100 } };
    const caret: Item = .{ .digest = 2, .bounds = .{ 20, 20, 2, 18 }, .local_caret = true };
    const rects = [_][4]f32{caret.bounds};
    const accepted = try plan(std.testing.allocator, &.{bg}, &.{ bg, caret }, &rects, &rects);
    defer accepted.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(bool, &.{ false, true }, accepted.selected);
    try std.testing.expectEqual(@as(usize, 0), accepted.occluders);
    // Painted over the caret: never the caret alone over hidden pixels.
    const covered = try plan(std.testing.allocator, &.{bg}, &.{ caret, bg }, &rects, &rects);
    defer covered.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), covered.occluders);
    try std.testing.expectEqualSlices(bool, &.{ true, true }, covered.selected);
    try std.testing.expectError(error.NonLocalCaretChange, plan(std.testing.allocator, &.{bg}, &.{caret}, &rects, &rects));
    const begin: Item = .{ .digest = 3, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = 1, .drawable = false };
    const end: Item = .{ .digest = 4, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = -1, .drawable = false };
    try std.testing.expectError(error.NonLocalCaretChange, plan(std.testing.allocator, &.{ begin, end }, &.{ begin, caret, end }, &rects, &rects));
    try std.testing.expectError(error.UndeclaredCaretChange, plan(std.testing.allocator, &.{bg}, &.{ bg, caret }, &.{.{ 0, 0, 2, 18 }}, &rects));
}

test "caret replay selects only its balanced clip ancestry" {
    const begin: Item = .{ .digest = 1, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = 1, .drawable = false };
    const end: Item = .{ .digest = 2, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = -1, .drawable = false };
    const caret: Item = .{ .digest = 3, .bounds = .{ 20, 20, 2, 18 }, .local_caret = true };
    const replay = try plan(std.testing.allocator, &.{ begin, end, begin, end }, &.{ begin, end, begin, caret, end }, &.{caret.bounds}, &.{caret.bounds});
    defer replay.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(bool, &.{ false, false, true, true, true }, replay.selected);
}
test "identical clipped caret scenes keep their background without replay" {
    const bg: Item = .{ .digest = 1, .bounds = .{ 0, 0, 100, 100 } };
    const replay = try plan(std.testing.allocator, &.{bg}, &.{bg}, &.{.{ 20, 20, 2, 18 }}, &.{.{ 19, 19, 4, 20 }});
    defer replay.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(bool, &.{false}, replay.selected);
    try std.testing.expectEqual(@as(usize, 0), replay.occluders);
}

test "later selection or highlight touching only the aligned patch fringe is an occluder" {
    const caret: Item = .{ .digest = 1, .bounds = .{ 20.25, 20.25, 1, 18 }, .local_caret = true };
    // Native 2x crop: floor(40.5)-2 -> 38, ceil(42.5)+3 -> 46.
    // Includes 2px outset, quad alignment and the actual surface clipping.
    const patch = [4]f32{ 19, 19, 4, 21 };
    for ([_][4]f32{ .{ 19, 22, 0.5, 2 }, .{ 22, 22, 0.5, 2 } }) |edge| {
        const overlay: Item = .{ .label = "selection/highlight", .digest = 2, .bounds = edge };
        try std.testing.expect(!overlaps(caret.bounds, edge));
        const fringe = try plan(std.testing.allocator, &.{overlay}, &.{ caret, overlay }, &.{caret.bounds}, &.{patch});
        defer fringe.deinit(std.testing.allocator);
        try std.testing.expectEqual(@as(usize, 1), fringe.occluders);
    }
    // Clear of the crop by a hair: no occluder.
    const outside: Item = .{ .digest = 4, .bounds = .{ 23, 22, 0.5, 2 } };
    const clear = try plan(std.testing.allocator, &.{outside}, &.{ caret, outside }, &.{caret.bounds}, &.{patch});
    defer clear.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), clear.occluders);
    const unknown: Item = .{ .digest = 3, .bounds = .{ 500, 500, 1, 1 }, .unbounded = true };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{unknown}, &.{ caret, unknown }, &.{caret.bounds}, &.{patch}));
}

test "later bounded draws over the patch replay above the caret in their own order" {
    // An editor: a caret on the first document line, then the title bar's glass capsule
    // shadow (blur 28 -> 84 px envelope) reaching down over its native patch.
    const bg: Item = .{ .digest = 1, .bounds = .{ 0, 0, 800, 600 } };
    const caret: Item = .{ .digest = 2, .bounds = .{ 311, 76, 2, 40 }, .local_caret = true };
    const shadow: Item = .{ .label = "shadow", .digest = 3, .bounds = .{ 204, -76, 236, 204 } };
    const capsule: Item = .{ .digest = 4, .bounds = .{ 288, 8, 68, 36 } };
    const patch = [_][4]f32{.{ 311, 75, 4, 42 }};
    const rects = [_][4]f32{caret.bounds};
    const p = try plan(std.testing.allocator, &.{ bg, shadow, capsule }, &.{ bg, caret, shadow, capsule }, &rects, &patch);
    defer p.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), p.occluders);
    // The capsule itself misses the patch: it is neither an occluder nor replayed.
    try std.testing.expectEqualSlices(bool, &.{ false, true, true, false }, p.selected);
    // A caret in the middle of the document, clear of every later draw: plain replay.
    const mid: Item = .{ .digest = 5, .bounds = .{ 311, 300, 2, 18 }, .local_caret = true };
    const mid_patch = [_][4]f32{.{ 310, 299, 4, 20 }};
    const q = try plan(std.testing.allocator, &.{ bg, shadow, capsule }, &.{ bg, mid, shadow, capsule }, &.{mid.bounds}, &mid_patch);
    defer q.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), q.occluders);
    try std.testing.expectEqualSlices(bool, &.{ false, true, false, false }, q.selected);
}

test "occluders keep their clip ancestry balanced in the replay" {
    const caret: Item = .{ .digest = 1, .bounds = .{ 20, 20, 2, 18 }, .local_caret = true };
    const push: Item = .{ .digest = 2, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = 1, .drawable = false };
    const pop: Item = .{ .digest = 3, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = -1, .drawable = false };
    const shade: Item = .{ .digest = 4, .bounds = .{ 0, 0, 100, 30 } };
    const p = try plan(std.testing.allocator, &.{ push, shade, pop }, &.{ caret, push, shade, pop }, &.{caret.bounds}, &.{.{ 19, 19, 4, 20 }});
    defer p.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), p.occluders);
    try std.testing.expectEqualSlices(bool, &.{ true, true, true, true }, p.selected);
}

test "unbounded and effect occluders still reject" {
    const caret: Item = .{ .digest = 1, .bounds = .{ 20, 20, 2, 18 }, .local_caret = true };
    const patch = [_][4]f32{.{ 19, 19, 4, 20 }};
    const unknown: Item = .{ .digest = 2, .bounds = .{ 500, 500, 1, 1 }, .unbounded = true };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{unknown}, &.{ caret, unknown }, &.{caret.bounds}, &patch));
    // An effect group (opacity / blur / rounded clip) whose composite reaches the patch.
    const begin: Item = .{ .label = "begin_blur_layer", .digest = 3, .bounds = .{ 0, 0, 100, 30 }, .effect_delta = 1 };
    const inner: Item = .{ .digest = 4, .bounds = .{ 60, 0, 10, 10 } };
    const end: Item = .{ .digest = 5, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = -1, .drawable = false };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{ begin, inner, end }, &.{ caret, begin, inner, end }, &.{caret.bounds}, &patch));
    // A draw inside an effect group reaching the patch, even if the group's own
    // envelope were trusted to miss it: its pixels are composited, not drawn.
    const far_begin: Item = .{ .digest = 6, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = 1, .drawable = false };
    const reaching: Item = .{ .digest = 7, .bounds = .{ 0, 0, 100, 30 } };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{ far_begin, reaching, end }, &.{ caret, far_begin, reaching, end }, &.{caret.bounds}, &patch));
}

test "an enclosing group whose envelope misses the patch seals its children, even unbounded ones" {
    // An opacity layer holds a draw without a trusted envelope (a transformed primitive).
    // The layer's composite never reaches a caret patch below it, so neither can that draw.
    const caret: Item = .{ .digest = 1, .bounds = .{ 311, 76, 2, 40 }, .local_caret = true };
    const patch = [_][4]f32{.{ 311, 75, 4, 42 }};
    const begin: Item = .{ .label = "begin_opacity_layer", .digest = 2, .bounds = .{ 284, 4, 76, 44 }, .effect_delta = 1, .encloses = true };
    const icon: Item = .{ .label = "rect", .digest = 3, .bounds = .{ 295, 15, 22, 22 }, .unbounded = true };
    const end: Item = .{ .digest = 4, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = -1, .drawable = false };
    const p = try plan(std.testing.allocator, &.{ begin, icon, end }, &.{ caret, begin, icon, end }, &.{caret.bounds}, &patch);
    defer p.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), p.occluders);
    try std.testing.expectEqualSlices(bool, &.{ true, false, false, false }, p.selected);
    // Nested: a sealed group inside a sealed group stays sealed; after both close, an
    // unbounded draw at depth 0 rejects again.
    const p2 = try plan(std.testing.allocator, &.{ begin, begin, icon, end, end }, &.{ caret, begin, begin, icon, end, end }, &.{caret.bounds}, &patch);
    defer p2.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), p2.occluders);
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{ begin, end, icon }, &.{ caret, begin, end, icon }, &.{caret.bounds}, &patch));
    // A group without a trusted envelope does not seal.
    const loose: Item = .{ .digest = 5, .bounds = .{ 284, 4, 76, 44 }, .effect_delta = 1, .unbounded = true, .encloses = true };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{ loose, icon, end }, &.{ caret, loose, icon, end }, &.{caret.bounds}, &patch));
    // A backdrop blur group (an editor's title-bar glass capsules) does not enclose: its
    // children draw in place after the blur, wherever they reach.
    const glass: Item = .{ .label = "begin_blur_layer", .digest = 6, .bounds = .{ 284, 4, 76, 44 }, .effect_delta = 1 };
    try std.testing.expectError(error.CaretOccluded, plan(std.testing.allocator, &.{ glass, icon, end }, &.{ caret, glass, icon, end }, &.{caret.bounds}, &patch));
    // Its bounded children that miss the patch are fine on their own.
    const label: Item = .{ .label = "text", .digest = 7, .bounds = .{ 295, 15, 40, 22 } };
    const g = try plan(std.testing.allocator, &.{ glass, label, end }, &.{ caret, glass, label, end }, &.{caret.bounds}, &patch);
    defer g.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), g.occluders);
}

test "a clip opened before an effect group and closed inside it stays balanced" {
    // An editor: the title bar's glass capsules close their row's clip inside the blur group
    // (push_clip; begin_blur_layer; push_clip; pop_clip; pop_clip; end_blur_layer). The
    // encoder keeps one clip stack across effect groups; so must the plan.
    const caret: Item = .{ .digest = 1, .bounds = .{ 400, 76, 2, 40 }, .local_caret = true };
    const patch = [_][4]f32{.{ 400, 75, 4, 42 }};
    const push: Item = .{ .label = "push_clip", .digest = 2, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = 1, .drawable = false };
    const pop: Item = .{ .label = "pop_clip", .digest = 3, .bounds = .{ 0, 0, 0, 0 }, .clip = true, .clip_delta = -1, .drawable = false };
    const begin: Item = .{ .label = "begin_blur_layer", .digest = 4, .bounds = .{ 284, 4, 76, 44 }, .effect_delta = 1 };
    const end: Item = .{ .label = "end_blur_layer", .digest = 5, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = -1, .drawable = false };
    const scene = [_]Item{ push, begin, push, pop, pop, end };
    const p = try plan(std.testing.allocator, &scene, &([_]Item{caret} ++ scene), &.{caret.bounds}, &patch);
    defer p.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), p.occluders);
    try std.testing.expectEqualSlices(bool, &.{ true, false, false, false, false, false, false }, p.selected);
    // The caret inside the outer clip: that clip (and its pop, inside the group) frame it.
    const inside = [_]Item{ push, caret, begin, push, pop, pop, end };
    const q = try plan(std.testing.allocator, &scene, &inside, &.{caret.bounds}, &patch);
    defer q.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(bool, &.{ true, true, false, false, false, true, false }, q.selected);
    // An isolating group (opacity layer) does not share the stack: crossing it rejects.
    const iso: Item = .{ .label = "begin_opacity_layer", .digest = 6, .bounds = .{ 284, 4, 76, 44 }, .effect_delta = 1, .encloses = true };
    const iso_end: Item = .{ .label = "end_opacity_layer", .digest = 7, .bounds = .{ 0, 0, 0, 0 }, .effect_delta = -1, .drawable = false };
    try std.testing.expectError(error.InvalidCaretStructure, plan(std.testing.allocator, &.{ push, iso, pop, iso_end }, &.{ caret, push, iso, pop, iso_end }, &.{caret.bounds}, &patch));
    try std.testing.expectError(error.InvalidCaretStructure, plan(std.testing.allocator, &.{ iso, push, iso_end, pop }, &.{ caret, iso, push, iso_end, pop }, &.{caret.bounds}, &patch));
    // Closing the outer clip and opening another inside it balances by count, but the
    // encoder ignores that pop and drops the inner clip: the stacks would disagree.
    try std.testing.expectError(error.InvalidCaretStructure, plan(std.testing.allocator, &.{ push, iso, pop, push, iso_end, pop }, &.{ caret, push, iso, pop, push, iso_end, pop }, &.{caret.bounds}, &patch));
    const balanced = try plan(std.testing.allocator, &.{ push, iso, push, pop, iso_end, pop }, &.{ caret, push, iso, push, pop, iso_end, pop }, &.{caret.bounds}, &patch);
    defer balanced.deinit(std.testing.allocator);
    // Still unbalanced overall: rejected.
    try std.testing.expectError(error.NonLocalCaretChange, plan(std.testing.allocator, &.{ push, begin, end }, &.{ caret, push, begin, end }, &.{caret.bounds}, &patch));
}
