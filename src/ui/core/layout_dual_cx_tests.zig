//! Dual-Cx layout comparison (minimal experiment).
//!
//! Two independent Cx build the same tree and receive the same signal writes. The tested Cx
//! lays out incrementally, as an application does; the reference Cx marks its whole tree for
//! layout every frame. Comparing on two trees (not by forcing a full relayout on the tested one,
//! as `expectMatchesFullRelayout` does) keeps the tested tree's dirty history intact from one
//! frame to the next, which is what incremental bookkeeping bugs live in.
//!
//! The gate proves itself with two mutations: a missed `subtree_layout` bubble must make the
//! rectangles differ, and a forced full layout of the tested tree must trip the check that a
//! known clean branch was skipped.
const std = @import("std");
const testing = std.testing;
const core = @import("../core.zig");
const reactive = @import("../reactive.zig");

const Cx = core.Cx;
const Node = core.Node;
const Scope = reactive.Scope;
const Signal = reactive.Signal;
const box = core.box;

const Mutation = enum { none, missed_bubble, forced_full };

const Tree = struct {
    cx: *Cx,
    scope: *Scope,
    leaf: *Node,
    clean: *Node,
    width: *Signal(f32),
    /// Layout passes that reached the clean branch.
    clean_layouts: u32 = 0,

    fn create() !*Tree {
        const a = testing.allocator;
        const self = try a.create(Tree);
        errdefer a.destroy(self);
        const cx = try Cx.init(a, testing.io);
        errdefer cx.deinit();
        cx.setViewport(400, 300);
        const scope = try Scope.init(a, null, cx.owner);
        errdefer scope.dispose();

        // A clean branch first, so a width change further down moves nothing in it.
        const clean_leaf = try box(cx, .{ .width = .{ .px = 50 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{});
        const clean = try box(cx, .{ .direction = .column, .padding = .all(4) }, .{clean_leaf});
        // The changing leaf sits two levels deep, beside a sibling whose position follows it.
        const leaf = try box(cx, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{});
        const sibling = try box(cx, .{ .width = .{ .px = 30 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{});
        const row = try box(cx, .{ .direction = .row, .gap = 6 }, .{ leaf, sibling });
        const branch = try box(cx, .{ .direction = .column, .padding = .all(8) }, .{row});
        cx.root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 }, .direction = .column }, .{ clean, branch });

        self.* = .{ .cx = cx, .scope = scope, .leaf = leaf, .clean = clean, .width = try scope.createSignal(f32, 40) };
        try scope.createEffect(self, apply);
        clean.setLayoutObserver(countClean, self);
        self.frame(.none);
        return self;
    }

    fn destroy(self: *Tree) void {
        self.scope.dispose();
        self.cx.deinit();
        testing.allocator.destroy(self);
    }

    /// Data -> signal -> effect -> tree, as an application view updates.
    fn apply(self: *Tree) void {
        self.leaf.setWidth(self.width.get());
    }

    fn countClean(_: *Node, ctx: ?*anyopaque) void {
        const self: *Tree = @ptrCast(@alignCast(ctx.?));
        self.clean_layouts += 1;
    }

    fn frame(self: *Tree, mutation: Mutation) void {
        switch (mutation) {
            .none => {},
            // The leaf is dirty but no ancestor learns of it.
            .missed_bubble => {
                var p = self.leaf.parent;
                while (p) |parent| : (p = parent.parent) parent.frame_state.state_bits.dirty.core.subtree_layout = false;
            },
            .forced_full => markAll(self.cx.root.?),
        }
        self.cx.layout();
        _ = self.cx.render();
    }
};

fn markAll(node: *Node) void {
    node.markSizingDirty();
    for (node.children.items) |child| markAll(child);
}

fn collectRects(node: *Node, out: *std.ArrayList(core.ComputedRect)) !void {
    try out.append(testing.allocator, node.rectFromWorldOrFallback());
    for (node.children.items) |child| try collectRects(child, out);
}

const Outcome = struct {
    /// First frame whose rectangles differ from the reference (null: all matched).
    mismatch_frame: ?usize = null,
    /// Frames in which the tested tree laid out its clean branch again.
    clean_relayouts: u32 = 0,
    /// Frames in which the tested leaf actually moved (the sequence is not vacuous).
    leaf_changes: u32 = 0,
};

fn runSequence(mutation: Mutation) !Outcome {
    const tested = try Tree.create();
    defer tested.destroy();
    const reference = try Tree.create();
    defer reference.destroy();

    var out: Outcome = .{};
    const widths = [_]f32{ 80, 120, 40, 200, 64 };
    var a: std.ArrayList(core.ComputedRect) = .empty;
    defer a.deinit(testing.allocator);
    var b: std.ArrayList(core.ComputedRect) = .empty;
    defer b.deinit(testing.allocator);

    for (widths, 0..) |w, i| {
        const leaf_before = tested.leaf.rectFromWorldOrFallback().w;
        const clean_before = tested.clean_layouts;
        tested.width.set(w);
        reference.width.set(w);
        tested.frame(mutation);
        markAll(reference.cx.root.?);
        reference.frame(.none);

        if (tested.clean_layouts != clean_before) out.clean_relayouts += 1;
        if (tested.leaf.rectFromWorldOrFallback().w != leaf_before) out.leaf_changes += 1;

        a.clearRetainingCapacity();
        b.clearRetainingCapacity();
        try collectRects(tested.cx.root.?, &a);
        try collectRects(reference.cx.root.?, &b);
        try testing.expectEqual(b.items.len, a.items.len);
        for (a.items, b.items) |x, y| {
            const same = std.math.approxEqAbs(f32, x.x, y.x, 0.001) and std.math.approxEqAbs(f32, x.y, y.y, 0.001) and
                std.math.approxEqAbs(f32, x.w, y.w, 0.001) and std.math.approxEqAbs(f32, x.h, y.h, 0.001);
            if (!same) {
                if (out.mismatch_frame == null) out.mismatch_frame = i;
                break;
            }
        }
    }
    return out;
}

test "dual Cx layout: incremental layout matches a full relayout and skips the clean branch" {
    const out = try runSequence(.none);
    try testing.expectEqual(@as(?usize, null), out.mismatch_frame);
    // Not vacuous: the leaf changed every frame, and incremental layout left the clean branch be.
    try testing.expectEqual(@as(u32, 5), out.leaf_changes);
    try testing.expectEqual(@as(u32, 0), out.clean_relayouts);
}

test "dual Cx layout: a missed subtree_layout bubble is caught" {
    const out = try runSequence(.missed_bubble);
    try testing.expect(out.mismatch_frame != null);
}

test "dual Cx layout: laying out everything every frame is caught" {
    const out = try runSequence(.forced_full);
    // Same rectangles, but the clean branch was laid out again: the skip check is what fails.
    try testing.expectEqual(@as(?usize, null), out.mismatch_frame);
    try testing.expect(out.clean_relayouts > 0);
}
