//! Correctness contracts for the incremental layout shortcuts measured by
//! layout_nsh_metrics_tests.zig (L1 position-only moves, L2 fixed-size layout boundaries, L3 text
//! re-measure debouncing). Each scenario is a counterexample a naive shortcut gets wrong; each
//! also checks the incremental result against a full relayout and, where the shortcut is meant to
//! fire, that it really did (a probe counter), so a green run cannot come from an untaken branch.
//!
//! Run: zig build test-ui-core -Dtest-filter="nsh correctness"
const std = @import("std");
const ui = @import("../core.zig");
const layout = @import("layout_engine.zig");
const cx_render = @import("cx_render.zig");

const Cx = ui.Cx;
const Node = ui.Node;
const Color = ui.Color;
const box = ui.box;
const text = ui.text;

fn collectRects(node: *Node, out: *std.ArrayList(ui.ComputedRect)) !void {
    try out.append(std.testing.allocator, node.rectFromWorldOrFallback());
    for (node.children.items) |c| try collectRects(c, out);
}

fn markAllForLayout(node: *Node) void {
    node.markSizingDirty();
    for (node.children.items) |c| markAllForLayout(c);
}

/// The incremental result equals a full relayout of the whole tree.
fn expectMatchesFullRelayout(cx: *Cx) !void {
    const root = cx.root.?;
    var incremental: std.ArrayList(ui.ComputedRect) = .empty;
    defer incremental.deinit(std.testing.allocator);
    try collectRects(root, &incremental);
    markAllForLayout(root);
    cx.layout();
    var full: std.ArrayList(ui.ComputedRect) = .empty;
    defer full.deinit(std.testing.allocator);
    try collectRects(root, &full);
    try std.testing.expectEqual(full.items.len, incremental.items.len);
    for (full.items, incremental.items, 0..) |f, i, index| {
        errdefer std.debug.print("node #{d}: full {any} incremental {any}\n", .{ index, f, i });
        try std.testing.expectApproxEqAbs(f.x, i.x, 0.001);
        try std.testing.expectApproxEqAbs(f.y, i.y, 0.001);
        try std.testing.expectApproxEqAbs(f.w, i.w, 0.001);
        try std.testing.expectApproxEqAbs(f.h, i.h, 0.001);
    }
}

fn expectRectEq(want: ui.ComputedRect, got: ui.ComputedRect) !void {
    errdefer std.debug.print("want {any} got {any}\n", .{ want, got });
    try std.testing.expectApproxEqAbs(want.x, got.x, 0.001);
    try std.testing.expectApproxEqAbs(want.y, got.y, 0.001);
    try std.testing.expectApproxEqAbs(want.w, got.w, 0.001);
    try std.testing.expectApproxEqAbs(want.h, got.h, 0.001);
}

fn setH(node: *Node, h: f32) void {
    node.style.height = .{ .px = h };
    node.markLayoutDirty();
}

fn frame(cx: *Cx) void {
    cx.frame_time_ms += 16.0;
    _ = cx.render();
}

// ---------------------------------------------------------------------------------------------
// L1: a box whose parent only moved it keeps its subtree layout, but everything that follows the
// box's placement still has to see the move.
//
// root(400x800 column) > list(column, w 400, fit h) >
//   grower 400x20                         (resized: moves every later sibling down)
//   observed row > cell                   (layout observer on the moved row)
//   clipped row(overflow hidden) > wide   (clip + retained render cache of a moved box)
//   click row > button                    (hit index must follow the move)
//   static row(position static) > abs     (absolute child resolved against the list, two up)
//   relative row > abs                    (absolute child resolved against its own row)

var click_sink: u8 = 0;
fn ignoreClick(_: *anyopaque) void {}

const ObserverLog = struct {
    runs: u32 = 0,
    last_global_y: f32 = -1,

    fn run(node: *Node, ctx: ?*anyopaque) void {
        const self: *ObserverLog = @ptrCast(@alignCast(ctx.?));
        self.runs += 1;
        self.last_global_y = node.globalRect().y;
    }
};

const L1Fixture = struct {
    cx: *Cx,
    list: *Node,
    grower: *Node,
    observed: *Node,
    clipped: *Node,
    button: *Node,
    static_row: *Node,
    static_abs: *Node,
    rel_row: *Node,
    rel_abs: *Node,
    log: *ObserverLog,

    fn build(log: *ObserverLog) !L1Fixture {
        const cx = try Cx.init(std.testing.allocator, std.testing.io);
        errdefer cx.deinit();
        cx.setViewport(400, 800);
        const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 800 }, .direction = .column }, .{});
        cx.root = root;
        const list = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .fit = .{} }, .direction = .column, .flex_shrink = 0 }, .{});
        try root.appendChild(cx.allocator, list);

        const grower = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 20 }, .flex_shrink = 0, .background = Color.rgba(0, 128, 0, 255) }, .{});
        try list.appendChild(cx.allocator, grower);

        const observed = try box(cx, .{ .width = .fill(), .height = .{ .fit = .{} }, .direction = .row }, .{});
        try list.appendChild(cx.allocator, observed);
        try observed.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = Color.rgba(0, 0, 255, 255) }, .{}));
        observed.setLayoutObserver(ObserverLog.run, log);

        const clipped = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 30 }, .direction = .row, .overflow = .hidden, .flex_shrink = 0, .background = Color.rgba(255, 255, 0, 255) }, .{});
        try list.appendChild(cx.allocator, clipped);
        try clipped.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 30 }, .flex_shrink = 0, .background = Color.rgba(255, 0, 0, 255) }, .{}));

        const click_row = try box(cx, .{ .width = .fill(), .height = .{ .fit = .{} }, .direction = .row, .padding = .all(2) }, .{});
        try list.appendChild(cx.allocator, click_row);
        const button = try box(cx, .{ .width = .{ .px = 50 }, .height = .{ .px = 20 }, .background = Color.rgba(9, 9, 9, 255) }, .{});
        button.behavior.events.on_click = .{ .callback = ignoreClick, .context = &click_sink };
        try click_row.appendChild(cx.allocator, button);

        const static_row = try box(cx, .{ .width = .fill(), .height = .{ .px = 30 }, .direction = .row, .position = .static }, .{});
        try list.appendChild(cx.allocator, static_row);
        const static_abs = try box(cx, .{ .position = .absolute, .inset = .{ .left = .{ .px = 7 }, .top = .{ .px = 3 } }, .width = .{ .px = 10 }, .height = .{ .px = 10 } }, .{});
        try static_row.appendChild(cx.allocator, static_abs);

        const rel_row = try box(cx, .{ .width = .fill(), .height = .{ .px = 30 }, .direction = .row }, .{});
        try list.appendChild(cx.allocator, rel_row);
        const rel_abs = try box(cx, .{ .position = .absolute, .inset = .{ .left = .{ .px = 7 }, .top = .{ .px = 3 } }, .width = .{ .px = 10 }, .height = .{ .px = 10 } }, .{});
        try rel_row.appendChild(cx.allocator, rel_abs);

        cx.layout();
        frame(cx);
        frame(cx);
        return .{ .cx = cx, .list = list, .grower = grower, .observed = observed, .clipped = clipped, .button = button, .static_row = static_row, .static_abs = static_abs, .rel_row = rel_row, .rel_abs = rel_abs, .log = log };
    }
};

test "nsh correctness L1 moved boxes keep their subtree but observers, clip caches, hit index and absolute children follow" {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    var log: ObserverLog = .{};
    const fx = try L1Fixture.build(&log);
    defer fx.cx.deinit();
    const cx = fx.cx;
    try std.testing.expect(log.runs > 0);
    const runs_before = log.runs;
    const observed_y = fx.observed.globalRect().y;
    const button_before = fx.button.globalRect();
    const clipped_before = fx.clipped.globalRect();
    try std.testing.expectEqual(fx.button, cx.hitTest(button_before.x + 5, button_before.y + 2).?);
    cx.incremental_verify_mismatch_total = 0;

    const moves_before = layout.test_position_only_moves;
    setH(fx.grower, 25);
    frame(cx);

    // The shortcut did fire (otherwise the rest of this test proves nothing about it).
    try std.testing.expect(layout.test_position_only_moves > moves_before);

    // Layout observer of a box that only moved runs and reads its final placement.
    try std.testing.expect(log.runs > runs_before);
    try std.testing.expectApproxEqAbs(observed_y + 5, log.last_global_y, 0.001);

    // Hit index follows: the button's new band hits, the band it left does not.
    const button_after = fx.button.globalRect();
    try std.testing.expectApproxEqAbs(button_before.y + 5, button_after.y, 0.001);
    try std.testing.expectEqual(fx.button, cx.hitTest(button_after.x + 5, button_after.y + 18).?);
    if (cx.hitTest(button_before.x + 5, button_before.y + 2)) |hit| try std.testing.expect(hit != fx.button);

    // Clip box moved, content and clip both follow.
    try std.testing.expectApproxEqAbs(clipped_before.y + 5, fx.clipped.globalRect().y, 0.001);

    // An absolute child of a static box resolves against the list: it must stay at list + (7, 3)
    // although its parent moved. One under a relative box keeps its local placement.
    const list_g = fx.list.globalRect();
    const static_abs_g = fx.static_abs.globalRect();
    try std.testing.expectApproxEqAbs(list_g.x + 7, static_abs_g.x, 0.001);
    try std.testing.expectApproxEqAbs(list_g.y + 3, static_abs_g.y, 0.001);
    const rel_g = fx.rel_row.globalRect();
    try std.testing.expectApproxEqAbs(rel_g.y + 3, fx.rel_abs.globalRect().y, 0.001);

    // Paint of the moved boxes equals a full repaint (retained caches, clip rects).
    try std.testing.expectEqual(@as(u64, 0), cx.incremental_verify_mismatch_total);

    // Move back and forth a few times: still no stale paint or rect.
    for ([_]f32{ 21, 40, 20, 33 }) |h| {
        setH(fx.grower, h);
        frame(cx);
        try std.testing.expectEqual(fx.button, cx.hitTest(fx.button.globalRect().x + 5, fx.button.globalRect().y + 10).?);
    }
    try std.testing.expectEqual(@as(u64, 0), cx.incremental_verify_mismatch_total);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L1 sticky header in a section moved by layout sticks like a fresh layout" {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    const Sticky = struct {
        cx: *Cx,
        content: *Node,
        lead: *Node,
        header: *Node,

        fn build(lead_h: f32) !@This() {
            const cx = try Cx.init(std.testing.allocator, std.testing.io);
            errdefer cx.deinit();
            cx.setViewport(200, 200);
            const viewport = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 200 }, .direction = .column, .overflow = .hidden }, .{});
            const content = try box(cx, .{ .width = .{ .px = 200 }, .direction = .column }, .{});
            const lead = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = lead_h } }, .{});
            const section = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 300 }, .direction = .column }, .{});
            const header = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 }, .position = .sticky, .background = Color.rgba(0, 0, 255, 255) }, .{});
            (try header.style.ensureExtFallible(cx.allocator)).sticky_insets = .{ .top = 0 };
            try section.appendChild(cx.allocator, header);
            try content.appendChild(cx.allocator, lead);
            try content.appendChild(cx.allocator, section);
            try viewport.appendChild(cx.allocator, content);
            cx.root = viewport;
            cx.layout();
            content.setStyleInline(cx.allocator, .{ .translate_y = -600 });
            frame(cx);
            frame(cx);
            return .{ .cx = cx, .content = content, .lead = lead, .header = header };
        }
    };
    const tested = try Sticky.build(500);
    defer tested.cx.deinit();
    tested.cx.incremental_verify_mismatch_total = 0;
    const moves_before = layout.test_position_only_moves;
    setH(tested.lead, 530);
    frame(tested.cx);
    frame(tested.cx);
    try std.testing.expect(layout.test_position_only_moves > moves_before);

    const reference = try Sticky.build(530);
    defer reference.cx.deinit();
    try std.testing.expectApproxEqAbs(reference.header.frame_state.frame_local.runtime.sticky.y, tested.header.frame_state.frame_local.runtime.sticky.y, 0.001);
    try expectRectEq(reference.header.globalRect(), tested.header.globalRect());
    try std.testing.expectEqual(@as(u64, 0), tested.cx.incremental_verify_mismatch_total);
    try expectMatchesFullRelayout(tested.cx);
}

// ---------------------------------------------------------------------------------------------
// L2: a child whose contribution to its parent cannot depend on its subtree (px on both axes,
// auto basis, no shrink, no aspect ratio, no baseline participation) is a layout boundary: a
// change inside it re-lays out only that child, even under a fit parent. Every scenario changes
// something deep inside a fixed-size card and compares against a full relayout; the ones the
// shortcut must not take are the counterexamples a naive "the card is px, skip" check gets wrong.

const CardShape = enum {
    /// px x px, shrink 0: the boundary (shortcut taken).
    sealed,
    /// As sealed, plus min/max clamps that bind: still a boundary (clamps are style, not content).
    sealed_min_max,
    /// px main, fit cross: the cross size follows the content (no shortcut).
    fit_cross,
    /// px x px but shrink 1 in an overflowing fit parent: the automatic minimum (min-content)
    /// decides how far it shrinks (no shortcut).
    shrinks,
    /// px x px, baseline-aligned: its first baseline moves with its content (no shortcut).
    baseline,
    /// px width, fit height derived from an aspect ratio (no shortcut).
    aspect,
    /// px x px with a zero flex basis: the min-content floor decides its size (no shortcut).
    zero_basis,
};

/// px_row: a definite row aligning its children at the start, so a child with a fit cross size
/// reaches the parent as a subtree-only change (the parent itself never resizes).
const ParentShape = enum { fit_row, fit_column, fit_wrap, grid, px_row };

const L2Probe = struct { descents: usize, layout_calls: usize };

/// root(column) > parent(shape) > [card, sibling card] ; card > [spacer, text, leaf]
/// The change grows `leaf` and the spacer (which moves the text's baseline down).
fn l2Scenario(comptime parent_shape: ParentShape, comptime card_shape: CardShape) !L2Probe {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const root = try box(cx, .{ .width = .{ .px = 600 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const parent = switch (parent_shape) {
        .fit_row => try box(cx, .{
            .width = if (card_shape == .shrinks) .{ .fit = .{ .max = 150 } } else .{ .fit = .{} },
            .height = .{ .fit = .{} },
            .direction = .row,
            .align_items = if (card_shape == .baseline) .baseline else .start,
            .gap = 4,
            .flex_shrink = 0,
        }, .{}),
        .fit_column => try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .align_items = .start, .gap = 4, .flex_shrink = 0 }, .{}),
        .fit_wrap => try box(cx, .{ .width = .{ .px = 260 }, .height = .{ .fit = .{} }, .direction = .row, .flex_wrap = .wrap, .align_items = if (card_shape == .baseline) .baseline else .start, .align_content = .start, .gap = 4, .flex_shrink = 0 }, .{}),
        .grid => try ui.grid(cx, .{ .columns = &.{ .auto, .auto }, .width = .{ .px = 400 }, .height = .{ .fit = .{} }, .row_gap = 2, .column_gap = 2, .align_items = .start }, .{}),
        .px_row => try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 200 }, .direction = .row, .align_items = if (card_shape == .baseline) .baseline else .start, .gap = 4, .flex_shrink = 0 }, .{}),
    };
    try root.appendChild(cx.allocator, parent);

    var card_style: ui.BoxStyle = .{ .width = .{ .px = 100 }, .height = .{ .px = 60 }, .direction = .column, .flex_shrink = 0, .align_items = .start };
    switch (card_shape) {
        .sealed, .baseline => {},
        .sealed_min_max => {
            card_style.min_height = 70;
            card_style.max_width = 90;
        },
        .fit_cross => if (parent_shape == .fit_column) {
            card_style.width = .{ .fit = .{} };
        } else {
            card_style.height = .{ .fit = .{} };
        },
        .shrinks => card_style.flex_shrink = 1,
        .aspect => {
            card_style.height = .{ .fit = .{} };
            card_style.aspect_ratio = 2;
        },
        .zero_basis => card_style.flex_basis = 0,
    }
    const card = try box(cx, card_style, .{});
    try parent.appendChild(cx.allocator, card);
    const spacer = try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 4 }, .flex_shrink = 0 }, .{});
    try card.appendChild(cx.allocator, spacer);
    try card.appendChild(cx.allocator, try text(cx, "Ag", .{}));
    const leaf = try box(cx, .{ .width = .{ .px = 60 }, .height = .{ .px = 10 }, .flex_shrink = 0 }, .{});
    try card.appendChild(cx.allocator, leaf);
    var sibling_style = card_style;
    sibling_style.flex_shrink = if (card_shape == .shrinks) 1 else 0;
    const sibling = try box(cx, sibling_style, .{});
    try parent.appendChild(cx.allocator, sibling);
    if (card_shape == .baseline) {
        // Same first baseline as the card, so the first alignment moves nothing; a pass that
        // moves a child on the cross axis leaves it layout-dirty, which would hide the case.
        try sibling.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 4 }, .flex_shrink = 0 }, .{}));
        try sibling.appendChild(cx.allocator, try text(cx, "Ag", .{}));
    } else try sibling.appendChild(cx.allocator, try text(cx, "sibling", .{}));
    cx.layout();
    cx.layout();

    const descents_before = layout.test_sealed_child_descents;
    layout.test_layout_calls = 0;
    // Deep change: the leaf widens past the card and grows taller; the spacer pushes the text
    // (and so the card's first baseline) down.
    leaf.style.width = .{ .px = 130 };
    leaf.style.height = .{ .px = 50 };
    leaf.markLayoutDirty();
    spacer.style.height = .{ .px = 14 };
    spacer.markLayoutDirty();
    cx.layout();
    const probe: L2Probe = .{ .descents = layout.test_sealed_child_descents - descents_before, .layout_calls = layout.test_layout_calls };
    try expectMatchesFullRelayout(cx);
    return probe;
}

fn expectL2(comptime parent_shape: ParentShape, comptime card_shape: CardShape, comptime shortcut: bool) !void {
    const probe = try l2Scenario(parent_shape, card_shape);
    errdefer std.debug.print("{s}/{s}: descents {d}, layout_calls {d}\n", .{ @tagName(parent_shape), @tagName(card_shape), probe.descents, probe.layout_calls });
    if (shortcut) try std.testing.expect(probe.descents > 0) else try std.testing.expectEqual(@as(usize, 0), probe.descents);
}

test "nsh correctness L2 sealed fixed-size child is a layout boundary under fit row, column and wrap parents" {
    try expectL2(.fit_row, .sealed, true);
    try expectL2(.fit_column, .sealed, true);
    try expectL2(.fit_wrap, .sealed, true);
}

test "nsh correctness L2 binding clamps on a fixed child stay correct" {
    // The clamps are style, so the card is still a boundary; but an intrinsic probe reads a px
    // child's px size without its clamps (calcChildIntrinsicSize), so the fit parent is resized
    // from 100 to 90 wide on every pass that reaches it and is relaid out in full anyway. Only
    // the result is checked.
    _ = try l2Scenario(.fit_row, .sealed_min_max);
    _ = try l2Scenario(.fit_column, .sealed_min_max);
    _ = try l2Scenario(.fit_wrap, .sealed_min_max);
}

test "nsh correctness L2 content-dependent fixed children and grid parents are not skipped" {
    inline for (.{ ParentShape.fit_row, ParentShape.fit_column, ParentShape.fit_wrap }) |p| {
        try expectL2(p, .fit_cross, false);
        try expectL2(p, .aspect, false);
        try expectL2(p, .zero_basis, false);
    }
    try expectL2(.fit_row, .shrinks, false);
    try expectL2(.fit_row, .baseline, false);
    try expectL2(.fit_wrap, .baseline, false);
    // A definite parent: only the child's own cross size or baseline can depend on its content.
    try expectL2(.px_row, .fit_cross, false);
    try expectL2(.px_row, .aspect, false);
    try expectL2(.px_row, .baseline, false);
    try expectL2(.grid, .sealed, false);
}

test "nsh correctness L2 absolute and hidden dirty children keep their own resolution" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 400);
    const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 400 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const parent = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, parent);
    const card = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .flex_shrink = 0 }, .{});
    try parent.appendChild(cx.allocator, card);
    const card_leaf = try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 10 } }, .{});
    try card.appendChild(cx.allocator, card_leaf);
    // Absolute, fit-sized: its size follows its content and must be re-resolved.
    const pop = try box(cx, .{ .position = .absolute, .inset = .{ .left = .{ .px = 5 }, .top = .{ .px = 5 } }, .width = .{ .fit = .{} }, .height = .{ .fit = .{} } }, .{});
    try parent.appendChild(cx.allocator, pop);
    const pop_leaf = try box(cx, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 } }, .{});
    try pop.appendChild(cx.allocator, pop_leaf);
    cx.layout();
    cx.layout();
    card_leaf.style.width = .{ .px = 30 };
    card_leaf.markLayoutDirty();
    pop_leaf.style.width = .{ .px = 70 };
    pop_leaf.markLayoutDirty();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 70), pop.rectFromWorldOrFallback().w, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 30), card_leaf.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
}

const StaleMinVia = enum {
    /// Only the card's subtree changed: the fit parent takes the L2 boundary.
    boundary,
    /// A sibling changed too: the parent relays every child out and skips measuring the rigid
    /// card's automatic minimum.
    skipped_probe,
};

/// root > parent(fit width max 150, row) > [card(100 px, no shrink) > leaf, other(100 px, shrink)]
/// The leaf widens from 30 to 80 while the card cannot shrink, so nothing measures the card's
/// min-content. Then the card is allowed to shrink by a write that only marks the parent (the
/// card's own content version does not move): its automatic minimum must be the leaf's 80, not a
/// memo of the old 30.
fn staleMinScenario(comptime via: StaleMinVia) !void {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 400);
    const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 400 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const parent = try box(cx, .{ .width = .{ .fit = .{ .max = 150 } }, .height = .{ .fit = .{} }, .direction = .row, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, parent);
    const card = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .direction = .row, .flex_shrink = 0 }, .{});
    try parent.appendChild(cx.allocator, card);
    const leaf = try box(cx, .{ .width = .{ .px = 30 }, .height = .{ .px = 10 }, .flex_shrink = 0 }, .{});
    try card.appendChild(cx.allocator, leaf);
    const other = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .flex_shrink = 1 }, .{});
    try parent.appendChild(cx.allocator, other);
    // Give the card a min-content memo at its current content version: let it shrink once, then
    // freeze it with writes that only mark the parent (the card's version does not move, so the
    // memo stays valid for the content it was measured from).
    card.style.flex_shrink = 1;
    parent.markLayoutDirty();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 75), card.rectFromWorldOrFallback().w, 0.001);
    card.style.flex_shrink = 0;
    parent.markLayoutDirty();
    cx.layout();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 100), card.rectFromWorldOrFallback().w, 0.001);

    const descents_before = layout.test_sealed_child_descents;
    const skipped_before = layout.test_skipped_min_content_probes;
    leaf.style.width = .{ .px = 80 };
    leaf.markLayoutDirty();
    if (via == .skipped_probe) {
        other.style.height = .{ .px = 42 };
        other.markLayoutDirty();
    }
    cx.layout();
    switch (via) {
        .boundary => try std.testing.expect(layout.test_sealed_child_descents > descents_before),
        .skipped_probe => {
            try std.testing.expectEqual(descents_before, layout.test_sealed_child_descents);
            try std.testing.expect(layout.test_skipped_min_content_probes > skipped_before);
        },
    }
    card.style.flex_shrink = 1;
    parent.markLayoutDirty();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 80), card.rectFromWorldOrFallback().w, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 70), other.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L2 a rigid child that later shrinks is measured from its current content" {
    try staleMinScenario(.boundary);
    try staleMinScenario(.skipped_probe);
}

test "nsh correctness L2 a boundary child moving the parent's baseline relays out a baseline-aligning ancestor" {
    // root > row(align baseline) > [label text, fit column > card(px, sealed) > [spacer, text]]
    // The spacer grows: the card's first baseline moves, so does the fit column's exported
    // baseline, and the row must realign it although the card itself is a boundary. The column
    // starts with the larger baseline, so it sits at the top of the row (the label is aligned
    // to it) and only the label moves.
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 400);
    const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 400 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const row = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row, .align_items = .baseline, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, row);
    try row.appendChild(cx.allocator, try text(cx, "label", .{}));
    const column = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .align_items = .start, .flex_shrink = 0 }, .{});
    try row.appendChild(cx.allocator, column);
    const card = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 80 }, .direction = .column, .flex_shrink = 0, .align_items = .start }, .{});
    try column.appendChild(cx.allocator, card);
    const spacer = try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{});
    try card.appendChild(cx.allocator, spacer);
    try card.appendChild(cx.allocator, try text(cx, "Ag", .{}));
    cx.layout();
    cx.layout();
    const label = row.children.items[0];
    const label_y = label.rectFromWorldOrFallback().y;
    const descents_before = layout.test_sealed_child_descents;
    const column_y = column.rectFromWorldOrFallback().y;
    spacer.style.height = .{ .px = 40 };
    spacer.markLayoutDirty();
    cx.layout();
    try std.testing.expect(layout.test_sealed_child_descents > descents_before);
    try std.testing.expectApproxEqAbs(column_y, column.rectFromWorldOrFallback().y, 0.001);
    // The column's baseline dropped by the spacer growth; the label follows it down.
    try std.testing.expectApproxEqAbs(label_y + 20, label.rectFromWorldOrFallback().y, 0.001);
    try expectMatchesFullRelayout(cx);
}

// ---------------------------------------------------------------------------------------------
// L3: new content in a single-line text is measured by the pass before its parent is relaid out.
// The parent is skipped only when the text's box (max-content width and height) is exactly what
// it was. Each scenario checks the probe counters and a full relayout.

const L3Probe = struct { absorbed: usize, escalated: usize };

fn l3Counters() L3Probe {
    return .{ .absorbed = layout.test_text_resizes_absorbed, .escalated = layout.test_text_resizes_escalated };
}

fn l3Delta(before: L3Probe) L3Probe {
    const now = l3Counters();
    return .{ .absorbed = now.absorbed - before.absorbed, .escalated = now.escalated - before.escalated };
}

const L3Parent = enum { fit_column, px_row_with_grow, px_column_stretch, fit_wrap, grid, baseline_row };

/// root > parent(shape) > [a, b(target), c] texts (+ a grow box in the row shape).
fn l3Tree(cx: *Cx, comptime shape: L3Parent) !*Node {
    const root = try box(cx, .{ .width = .{ .px = 600 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const parent = switch (shape) {
        .fit_column => try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .align_items = .start, .flex_shrink = 0 }, .{}),
        .px_row_with_grow => try box(cx, .{ .width = .{ .px = 500 }, .height = .{ .px = 40 }, .direction = .row, .align_items = .start, .flex_shrink = 0 }, .{}),
        // The default alignment (stretch): the texts take the column's width.
        .px_column_stretch => try box(cx, .{ .width = .{ .px = 500 }, .height = .{ .px = 400 }, .direction = .column, .flex_shrink = 0 }, .{}),
        .fit_wrap => try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .fit = .{} }, .direction = .row, .flex_wrap = .wrap, .align_items = .start, .align_content = .start, .flex_shrink = 0 }, .{}),
        .grid => try ui.grid(cx, .{ .columns = &.{ .auto, .auto, .auto }, .width = .{ .px = 500 }, .height = .{ .fit = .{} }, .column_gap = 2, .align_items = .start }, .{}),
        .baseline_row => try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row, .align_items = .baseline, .flex_shrink = 0 }, .{}),
    };
    try root.appendChild(cx.allocator, parent);
    try parent.appendChild(cx.allocator, try text(cx, "alpha", .{}));
    try parent.appendChild(cx.allocator, try text(cx, "value 1234", .{}));
    try parent.appendChild(cx.allocator, try text(cx, "gamma", .{}));
    if (shape == .px_row_with_grow) try parent.appendChild(cx.allocator, try box(cx, .{ .width = .fill(), .height = .{ .px = 10 } }, .{}));
    return parent;
}

fn l3Swap(comptime shape: L3Parent, replacement: []const u8, comptime absorbed: bool) !void {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, shape);
    frame(cx);
    frame(cx);
    const target = parent.children.items[1];
    const before = l3Counters();
    layout.test_layout_calls = 0;
    try target.setTextContent(cx.allocator, replacement);
    frame(cx);
    const d = l3Delta(before);
    errdefer std.debug.print("{s} '{s}': absorbed {d} escalated {d} layout_calls {d}\n", .{ @tagName(shape), replacement, d.absorbed, d.escalated, layout.test_layout_calls });
    if (absorbed) {
        try std.testing.expectEqual(@as(usize, 1), d.absorbed);
        // root, parent and the text itself.
        try std.testing.expect(layout.test_layout_calls <= 3);
    } else try std.testing.expectEqual(@as(usize, 0), d.absorbed);
    try std.testing.expectEqualStrings(replacement, target.getText().?.content);
    try std.testing.expectEqual(@as(u64, 0), cx.incremental_verify_mismatch_total);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L3 same-size content is laid out in place under fit, fixed and wrapping parents" {
    // Digits swap: same character count, and the test measurer (0.6 em per character) gives
    // every digit the same advance, as tabular figures do.
    try l3Swap(.fit_column, "value 4321", true);
    try l3Swap(.px_row_with_grow, "value 4321", true);
    try l3Swap(.px_column_stretch, "value 4321", true);
    try l3Swap(.fit_wrap, "value 4321", true);
}

test "nsh correctness L3 content that changes the box relays the parent out" {
    try l3Swap(.fit_column, "value 1234 and more", false);
    try l3Swap(.px_row_with_grow, "value 1234 and more", false);
    try l3Swap(.px_column_stretch, "value 1234 and more", false);
    try l3Swap(.fit_wrap, "value 1234 and more words", false);
    try l3Swap(.fit_column, "v", false);
}

test "nsh correctness L3 grid tracks and baseline alignment are never skipped" {
    try l3Swap(.grid, "value 4321", false);
    try l3Swap(.grid, "value 1234 and more", false);
    try l3Swap(.baseline_row, "value 4321", false);
}

test "nsh correctness L3 a same-width change of line height is a different box" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    const target = parent.children.items[1];
    const h = target.rectFromWorldOrFallback().h;
    var t = target.getText().?;
    t.line_height *= 2;
    const before = l3Counters();
    target.setText(t);
    frame(cx);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).escalated);
    try std.testing.expectApproxEqAbs(2 * h, target.rectFromWorldOrFallback().h, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L3 several writes before a layout compare with what was laid out" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    const target = parent.children.items[1];
    const w = parent.rectFromWorldOrFallback().w;
    // Wider, then back to the laid-out size: nothing to do for the parent.
    var before = l3Counters();
    try target.setTextContent(cx.allocator, "value 1234 and a much wider tail");
    try target.setTextContent(cx.allocator, "value 9876");
    frame(cx);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).absorbed);
    try std.testing.expectApproxEqAbs(w, parent.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
    // Same size, then wider: the parent grows.
    before = l3Counters();
    try target.setTextContent(cx.allocator, "value 1111");
    try target.setTextContent(cx.allocator, "value 1234 and a much wider tail");
    frame(cx);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).escalated);
    try std.testing.expect(parent.rectFromWorldOrFallback().w > w);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L3 another layout change on a deferred text gives the parent its mark" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    const target = parent.children.items[1];
    const w = parent.rectFromWorldOrFallback().w;
    const before = l3Counters();
    try target.setTextContent(cx.allocator, "value 4321");
    // A fixed width the text content does not show (its measured box is unchanged); the write
    // marks only the text, which is already layout-dirty.
    target.style.width = .{ .px = w + 50 };
    target.markLayoutDirty();
    frame(cx);
    try std.testing.expectEqual(@as(usize, 0), l3Delta(before).absorbed);
    try std.testing.expectApproxEqAbs(w + 50, parent.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
    // Padding: the box comparison itself sees it.
    try target.setTextContent(cx.allocator, "value 1234");
    target.style.width = .{ .fit = .{} };
    target.style.padding = .all(10);
    target.markLayoutDirty();
    frame(cx);
    try std.testing.expectApproxEqAbs(w + 20, parent.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L3 a wider text in a fit cell widens its grid track" {
    // root > grid(auto, auto) > [cell(fit) > text, other]. The text's parent (the cell) gets its
    // mark before the grid decides how to lay the cell out, as markSizingDirty's would.
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const root = try box(cx, .{ .width = .{ .px = 600 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const grid = try ui.grid(cx, .{ .columns = &.{ .auto, .auto }, .width = .{ .px = 500 }, .height = .{ .fit = .{} }, .column_gap = 2, .align_items = .start }, .{});
    try root.appendChild(cx.allocator, grid);
    const cell = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row }, .{});
    try grid.appendChild(cx.allocator, cell);
    const target = try text(cx, "value 1234", .{});
    try cell.appendChild(cx.allocator, target);
    const other = try box(cx, .{ .width = .{ .px = 30 }, .height = .{ .px = 10 } }, .{});
    try grid.appendChild(cx.allocator, other);
    frame(cx);
    frame(cx);
    const other_x = other.rectFromWorldOrFallback().x;
    var before = l3Counters();
    try target.setTextContent(cx.allocator, "value 1234 and more");
    frame(cx);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).escalated);
    try std.testing.expect(other.rectFromWorldOrFallback().x > other_x);
    try expectMatchesFullRelayout(cx);
    // And a same-size swap there is absorbed.
    before = l3Counters();
    try target.setTextContent(cx.allocator, "value 4321 and more");
    frame(cx);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).absorbed);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness L3 wrapping and fixed-bounds texts keep their own invalidation" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const root = try box(cx, .{ .width = .{ .px = 600 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const holder = try box(cx, .{ .width = .{ .px = 120 }, .height = .{ .fit = .{} }, .direction = .column, .align_items = .stretch, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, holder);
    const para = try text(cx, "one two three four five six", .{ .wrap = .word });
    try holder.appendChild(cx.allocator, para);
    frame(cx);
    const h = para.rectFromWorldOrFallback().h;
    const before = l3Counters();
    try para.setTextContent(cx.allocator, "one two three four five six seven eight nine ten eleven");
    frame(cx);
    const d = l3Delta(before);
    try std.testing.expectEqual(@as(usize, 0), d.absorbed + d.escalated);
    try std.testing.expect(para.rectFromWorldOrFallback().h > h);
    try expectMatchesFullRelayout(cx);
}

// ---------------------------------------------------------------------------------------------
// Review follow-ups.
//
// A min/max-content memo is only refreshed when someone measures the node while it is dirty. A
// child laid out in place (relayoutFlexChild, the grid's in-place branch) is not measured by its
// parent, so a change below it must not leave its memo describing the old content: the parent's
// next full layout (here: after the sealed box itself is resized) reads it.
//
// root > outer(shape) > p(300x40 px row, no shrink) > [x(grow width, 20 px) > y(fit) > t, z(100 px)]

const MemoOuter = enum { fit_row, px_row, grid };

fn staleMemoBelowInPlaceChild(comptime outer_shape: MemoOuter) !void {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(800, 600);
    const root = try box(cx, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const outer = switch (outer_shape) {
        .fit_row => try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row, .align_items = .start, .flex_shrink = 0 }, .{}),
        .px_row => try box(cx, .{ .width = .{ .px = 700 }, .height = .{ .px = 60 }, .direction = .row, .align_items = .start, .flex_shrink = 0 }, .{}),
        .grid => try ui.grid(cx, .{ .columns = &.{.auto}, .width = .{ .px = 700 }, .height = .{ .px = 60 }, .align_items = .start }, .{}),
    };
    try root.appendChild(cx.allocator, outer);
    const p = try box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 40 }, .direction = .row, .flex_shrink = 0 }, .{});
    try outer.appendChild(cx.allocator, p);
    const x = try box(cx, .{ .width = .fill(), .height = .{ .px = 20 }, .direction = .row }, .{});
    try p.appendChild(cx.allocator, x);
    const y = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row }, .{});
    try x.appendChild(cx.allocator, y);
    const t = try text(cx, "ab", .{});
    try y.appendChild(cx.allocator, t);
    try p.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{}));
    frame(cx);
    frame(cx);
    try t.setTextContent(cx.allocator, "a much longer label x");
    frame(cx);
    // (No full relayout here: it would measure every box again and refresh the memo.)
    // Narrow p below x's content: x's automatic minimum (its content) now binds.
    const tw = t.rectFromWorldOrFallback().w;
    p.style.width = .{ .px = 100 + tw - 30 };
    p.markSizingDirty();
    frame(cx);
    errdefer std.debug.print("{s}: text {d:.2} x {d:.2}\n", .{ @tagName(outer_shape), tw, x.rectFromWorldOrFallback().w });
    try std.testing.expectApproxEqAbs(tw, x.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness review a sealed child of a fit parent is measured from its current content" {
    try staleMemoBelowInPlaceChild(.fit_row);
}

test "nsh correctness review a child laid out in place by a fixed parent is measured from its current content" {
    try staleMemoBelowInPlaceChild(.px_row);
}

test "nsh correctness review a grid item laid out in place is measured from its current content" {
    try staleMemoBelowInPlaceChild(.grid);
}

// The count of parents holding a deferred text decides whether a layout pass looks for deferred
// texts at all, so it must stay exact: per window, given back by a parent destroyed before its
// next layout, and untouched by other windows.

fn deferredParents(cx: *Cx) usize {
    return layout.deferredTextParentsForTest(&cx.world);
}

test "nsh correctness review a parent destroyed with a deferred text gives its count back" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    frame(cx);
    try std.testing.expectEqual(@as(usize, 0), deferredParents(cx));
    try parent.children.items[1].setTextContent(cx.allocator, "value 4321");
    try std.testing.expectEqual(@as(usize, 1), deferredParents(cx));
    cx.root.?.removeChild(parent);
    cx.freeNode(parent);
    frame(cx);
    frame(cx);
    try std.testing.expectEqual(@as(usize, 0), deferredParents(cx));
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness review windows count their deferred texts apart" {
    const a = try Cx.init(std.testing.allocator, std.testing.io);
    defer a.deinit();
    a.setViewport(600, 600);
    const pa = try l3Tree(a, .fit_column);
    frame(a);
    frame(a);
    const b = try Cx.init(std.testing.allocator, std.testing.io);
    var b_alive = true;
    defer if (b_alive) b.deinit();
    b.setViewport(600, 600);
    const pb = try l3Tree(b, .fit_column);
    frame(b);
    frame(b);
    try pb.children.items[1].setTextContent(b.allocator, "value 4321");
    try std.testing.expectEqual(@as(usize, 1), deferredParents(b));
    try std.testing.expectEqual(@as(usize, 0), deferredParents(a));
    // B goes away with its deferral pending; A is unaffected and keeps working.
    b_alive = false;
    b.deinit();
    try std.testing.expectEqual(@as(usize, 0), deferredParents(a));
    const before = l3Counters();
    try pa.children.items[1].setTextContent(a.allocator, "value 4321");
    try std.testing.expectEqual(@as(usize, 1), deferredParents(a));
    frame(a);
    try std.testing.expectEqual(@as(usize, 1), l3Delta(before).absorbed);
    try std.testing.expectEqual(@as(usize, 0), deferredParents(a));
    try expectMatchesFullRelayout(a);
}

test "nsh correctness review a hidden parent keeps its deferred text until it is shown" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    const root = cx.root.?;
    // root > holder > parent: hide the holder.
    root.removeChild(parent);
    const holder = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .align_items = .start }, .{});
    try root.appendChild(cx.allocator, holder);
    try holder.appendChild(cx.allocator, parent);
    frame(cx);
    frame(cx);
    const w0 = parent.rectFromWorldOrFallback().w;
    holder.setDisplay(.none);
    frame(cx);
    try parent.children.items[1].setTextContent(cx.allocator, "value 4321 and much more text");
    frame(cx);
    frame(cx);
    holder.setDisplay(.flex);
    frame(cx);
    try std.testing.expect(parent.rectFromWorldOrFallback().w > w0);
    try std.testing.expectEqual(@as(usize, 0), deferredParents(cx));
    try expectMatchesFullRelayout(cx);
}

// A text verified (L3) is laid out in place by the layout that verified it. If its parent is hidden,
// that layout never comes: what the verification recorded must not outlive the text's next layout
// change (it would tell the parent the text needs no relayout).
test "nsh correctness review a text verified under a hidden parent does not hide a later layout change" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    frame(cx);
    const target = parent.children.items[1];
    const after = parent.children.items[2];
    parent.setDisplay(.none);
    frame(cx);
    const before = l3Counters();
    try target.setTextContent(cx.allocator, "value 4321");
    frame(cx);
    // Nothing lays the text out while its parent is hidden, so it is not verified either (a flag
    // left behind would outlive the layout it was meant for).
    try std.testing.expect(!target.frame_state.frame_local.runtime.text_resize.verified);
    errdefer std.debug.print("absorbed {d} verified {}\n", .{ l3Delta(before).absorbed, target.frame_state.frame_local.runtime.text_resize.verified });
    // Hidden: a fixed height the content does not show, then shown again.
    target.style.height = .{ .px = 40 };
    target.markLayoutDirty();
    frame(cx);
    parent.setDisplay(.flex);
    frame(cx);
    try std.testing.expectApproxEqAbs(@as(f32, 40), target.rectFromWorldOrFallback().h, 0.001);
    try std.testing.expectApproxEqAbs(target.rectFromWorldOrFallback().y + 40, after.rectFromWorldOrFallback().y, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness review a text verified under a hidden parent and changed after it is shown" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    frame(cx);
    const target = parent.children.items[1];
    const after = parent.children.items[2];
    parent.setDisplay(.none);
    frame(cx);
    try target.setTextContent(cx.allocator, "value 4321");
    frame(cx);
    parent.setDisplay(.flex);
    target.style.height = .{ .px = 40 };
    target.markLayoutDirty();
    frame(cx);
    try std.testing.expectApproxEqAbs(target.rectFromWorldOrFallback().y + 40, after.rectFromWorldOrFallback().y, 0.001);
    try expectMatchesFullRelayout(cx);
}

test "nsh correctness review a hidden text verified and shown again is placed by its parent" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const parent = try l3Tree(cx, .fit_column);
    frame(cx);
    frame(cx);
    const target = parent.children.items[1];
    target.setDisplay(.none);
    frame(cx);
    const before = l3Counters();
    try target.setTextContent(cx.allocator, "value 4321");
    frame(cx);
    try std.testing.expect(!target.frame_state.frame_local.runtime.text_resize.verified);
    _ = before;
    target.setDisplay(.flex);
    frame(cx);
    try expectMatchesFullRelayout(cx);
}

// A text that grows (L3 escalation) pushes its siblings. The write marked only the text, so the hit
// index is rebuilt from the text alone (collectPartialInteractionRoots picks layout-dirty roots
// before the pass); the pushed button reaches the index through its placement write
// (setLayoutRect -> markLayoutPlacementDirty -> commitPendingTranslations).
fn hitFollowsPushedSibling(comptime fit_parent: bool) !void {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(600, 600);
    const root = try box(cx, .{ .width = .{ .px = 600 }, .height = .{ .px = 600 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const row = try box(cx, .{ .width = if (fit_parent) .{ .fit = .{} } else .{ .px = 500 }, .height = .{ .px = 40 }, .direction = .row, .align_items = .start, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, row);
    const label = try text(cx, "ab", .{});
    try row.appendChild(cx.allocator, label);
    const button = try box(cx, .{ .width = .{ .px = 30 }, .height = .{ .px = 20 }, .flex_shrink = 0, .background = Color.rgba(9, 9, 9, 255) }, .{});
    button.behavior.events.on_click = .{ .callback = ignoreClick, .context = &click_sink };
    try row.appendChild(cx.allocator, button);
    frame(cx);
    frame(cx);
    const before = button.globalRect();
    try std.testing.expect(cx.hitTest(before.x + 5, before.y + 5) == button);
    const escalated = layout.test_text_resizes_escalated;
    try label.setTextContent(cx.allocator, "ab and a lot more text here");
    frame(cx);
    try std.testing.expect(layout.test_text_resizes_escalated > escalated);
    const after = button.globalRect();
    try std.testing.expect(after.x > before.x + 30);
    errdefer std.debug.print("fit_parent={}: button {any} -> {any}\n", .{ fit_parent, before, after });
    try std.testing.expect(cx.hitTest(after.x + 5, after.y + 5) == button);
    try std.testing.expect(cx.hitTest(before.x + 5, before.y + 5) != button);
}

test "nsh correctness review a button pushed by a growing text in a fit row is hit where it is drawn" {
    try hitFollowsPushedSibling(true);
}

test "nsh correctness review a button pushed by a growing text in a fixed row is hit where it is drawn" {
    try hitFollowsPushedSibling(false);
}

// A box the layout only moved keeps its retained paint (L1): the clip boxes of these shapes (plain,
// one level below a moved wrapper, rounded with a border, a rounded clip inside a clip) are replayed
// from their caches at their new places, and the paint equals a full repaint. The control below
// shows the same verification sees a stale position inside a replayed cache.

const MovedClipShapes = struct { fx: L1Fixture, deep_clip: *Node, rounded: *Node, inner_clip: *Node };

fn buildMovedClipShapes(log: *ObserverLog) !MovedClipShapes {
    const fx = try L1Fixture.build(log);
    errdefer fx.cx.deinit();
    const cx = fx.cx;
    const wrapper = try box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 30 }, .direction = .row, .flex_shrink = 0 }, .{});
    try fx.list.appendChild(cx.allocator, wrapper);
    const deep_clip = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 30 }, .direction = .row, .overflow = .hidden, .flex_shrink = 0, .background = Color.rgba(0, 255, 255, 255) }, .{});
    try wrapper.appendChild(cx.allocator, deep_clip);
    try deep_clip.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 30 }, .flex_shrink = 0, .background = Color.rgba(255, 0, 255, 255) }, .{}));
    const rounded = try box(cx, .{ .width = .{ .px = 120 }, .height = .{ .px = 30 }, .direction = .row, .overflow = .hidden, .corner_radius = 12, .flex_shrink = 0, .background = Color.rgba(10, 200, 10, 255), .border_width = 2, .border_color = Color.rgba(1, 2, 3, 255) }, .{});
    try fx.list.appendChild(cx.allocator, rounded);
    const inner_clip = try box(cx, .{ .width = .{ .px = 80 }, .height = .{ .px = 40 }, .direction = .row, .overflow = .hidden, .corner_radius = 6, .flex_shrink = 0, .background = Color.rgba(200, 10, 10, 255) }, .{});
    try rounded.appendChild(cx.allocator, inner_clip);
    try inner_clip.appendChild(cx.allocator, try text(cx, "a long clipped label that overflows", .{}));
    frame(cx);
    frame(cx);
    frame(cx);
    return .{ .fx = fx, .deep_clip = deep_clip, .rounded = rounded, .inner_clip = inner_clip };
}

test "nsh correctness review moved clip boxes replay their retained paint at their new places" {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    var log: ObserverLog = .{};
    const z = try buildMovedClipShapes(&log);
    defer z.fx.cx.deinit();
    const cx = z.fx.cx;
    for ([_]*Node{ z.fx.clipped, z.deep_clip, z.rounded, z.inner_clip }) |clip| try std.testing.expect(clip.meta.per_frame.caches.commands.own != null);
    cx.incremental_verify_mismatch_total = 0;
    const moves_before = layout.test_position_only_moves;
    for ([_]f32{ 25, 21, 40, 20, 33 }) |h| {
        const y = z.rounded.globalRect().y;
        setH(z.fx.grower, h);
        cx.perf.render_cache_hit = 0;
        frame(cx);
        try std.testing.expect(z.rounded.globalRect().y != y);
        // The moved clip boxes are replayed, not repainted.
        try std.testing.expect(cx.perf.render_cache_hit >= 3);
    }
    try std.testing.expect(layout.test_position_only_moves > moves_before);
    try std.testing.expectEqual(@as(u64, 0), cx.incremental_verify_mismatch_total);
}

test "nsh correctness review incremental paint verification sees a stale position in a replayed clip cache" {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    var log: ObserverLog = .{};
    const z = try buildMovedClipShapes(&log);
    defer z.fx.cx.deinit();
    const cx = z.fx.cx;
    cx.incremental_verify_mismatch_total = 0;
    // Move a child inside the cached clip box without any mark: the cache replays it where it was.
    const inner = z.fx.clipped.children.items[0];
    inner.setLayoutX(inner.rectFromWorldOrFallback().x - 20);
    cx.perf.render_cache_hit = 0;
    frame(cx);
    try std.testing.expect(cx.perf.render_cache_hit > 0);
    try std.testing.expect(cx.incremental_verify_mismatch_total > 0);
}

// ---------------------------------------------------------------------------------------------
// Component placements: Node.setLayoutRect / setLayoutX / setLayoutY outside a layout pass write
// rects the engine did not derive. A list that slides a row ahead of layout may write the shift
// into every stored rect of the row's subtree (an editor's line list does, so that hit tests follow
// before the next frame; since rects are parent-local, the subtree ends up shifted once per level)
// and relies on the next layout to place those boxes again. The position-only (L1) and sealed
// boundary (L2) shortcuts trust a subtree's stored rects, which only holds for rects the engine
// wrote: a box whose position a component wrote is placed again by the engine, and its subtree with
// it, as before the shortcuts.

/// What the line list does: move every stored rect of `node`'s subtree by `dy`, outside layout.
fn shiftSubtreeOutsideLayout(node: *Node, dy: f32) void {
    node.setLayoutY(node.rectFromWorldOrFallback().y + dy);
    for (node.children.items) |c| shiftSubtreeOutsideLayout(c, dy);
}

// root(400x800) > content(400x800 column) > slot(absolute, margin-top 100, fit h, clips) >
//   body(column, fit) > [para 400x30, media 200x100 (sealed) > bar 50x20]
// The list slides the slot down by 40 (margin and stored rects). body is placed back at the slot's
// origin by the engine, a move alone: its children must not keep the shifted rects. Then the same
// slide with a bar mounted deep inside in the same frame (the bar widens), so the sealed media box
// is dirty too (L2 below body).
test "nsh correctness L1 a subtree a component slid ahead of layout is placed again by the engine" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 800);
    const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 800 }, .direction = .column }, .{});
    cx.root = root;
    const content = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 800 }, .direction = .column, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, content);
    const slot = try box(cx, .{
        .position = .absolute,
        .inset = .{ .top = .{ .px = 0 }, .left = .{ .px = 0 } },
        .margin = .{ .top = 100 },
        .width = .{ .px = 400 },
        .height = .{ .fit = .{} },
        .overflow = .hidden,
        .direction = .column,
    }, .{});
    try content.appendChild(cx.allocator, slot);
    const body = try box(cx, .{ .width = .fill(), .height = .{ .fit = .{} }, .direction = .column }, .{});
    try slot.appendChild(cx.allocator, body);
    const para = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 30 }, .flex_shrink = 0 }, .{});
    try body.appendChild(cx.allocator, para);
    const media = try box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 100 }, .flex_shrink = 0, .direction = .column }, .{});
    try body.appendChild(cx.allocator, media);
    const bar = try box(cx, .{ .width = .{ .px = 50 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{});
    try media.appendChild(cx.allocator, bar);
    cx.layout();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 130), media.globalRect().y, 0.001);

    // A slide alone: only the slot is marked (its margin), body is a position-only move.
    slot.setMargin(.{ .top = 140 });
    shiftSubtreeOutsideLayout(slot, 40);
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 140), slot.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 140), body.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 170), media.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 170), bar.globalRect().y, 0.001);
    try expectMatchesFullRelayout(cx);

    // A slide and a change deep inside in the same frame.
    slot.setMargin(.{ .top = 180 });
    shiftSubtreeOutsideLayout(slot, 40);
    bar.style.width = .{ .px = 60 };
    bar.markLayoutDirty();
    cx.layout();
    try std.testing.expectApproxEqAbs(@as(f32, 180), slot.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 180), body.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 210), media.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 210), bar.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 60), bar.rectFromWorldOrFallback().w, 0.001);
    try expectMatchesFullRelayout(cx);

    // Placed by the engine again, the same boxes take the position-only shortcut on the next move.
    const moves_before = layout.test_position_only_moves;
    para.style.height = .{ .px = 35 };
    para.markLayoutDirty();
    cx.layout();
    try std.testing.expect(layout.test_position_only_moves > moves_before);
    try std.testing.expectApproxEqAbs(@as(f32, 215), bar.globalRect().y, 0.001);
    try expectMatchesFullRelayout(cx);
}

// root > parent(fit, column) > [spacer 100x20, card 100x40 (sealed) > inner(fit) > leaf 10x10]
// A component shifts the card's subtree by 15 and the leaf changes: the fit parent may not keep the
// card in its current (component-written) box.
test "nsh correctness L2 a sealed child a component moved is placed again by its fit parent" {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 400);
    const root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 400 }, .direction = .column, .align_items = .start }, .{});
    cx.root = root;
    const parent = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, parent);
    try parent.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 20 }, .flex_shrink = 0 }, .{}));
    const card = try box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .flex_shrink = 0 }, .{});
    try parent.appendChild(cx.allocator, card);
    const inner = try box(cx, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .column }, .{});
    try card.appendChild(cx.allocator, inner);
    const leaf = try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 10 } }, .{});
    try inner.appendChild(cx.allocator, leaf);
    cx.layout();
    cx.layout();

    shiftSubtreeOutsideLayout(card, 15);
    leaf.style.width = .{ .px = 30 };
    leaf.markLayoutDirty();
    cx.layout();

    try std.testing.expectApproxEqAbs(@as(f32, 20), card.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 20), inner.globalRect().y, 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 20), leaf.globalRect().y, 0.001);
    try expectMatchesFullRelayout(cx);

    // Placed by the engine again, the card is a boundary again.
    const descents_before = layout.test_sealed_child_descents;
    leaf.style.width = .{ .px = 40 };
    leaf.markLayoutDirty();
    cx.layout();
    try std.testing.expect(layout.test_sealed_child_descents > descents_before);
    try expectMatchesFullRelayout(cx);
}
