//! Baseline work metrics for three planned layout optimizations (L1 position-only dirtiness,
//! L2 implicit layout boundaries, L3 text re-measure debouncing).
//!
//! Every scenario prints `METRIC <name>=<value>` lines and asserts correctness (the incremental
//! result equals a full relayout) and determinism (a scenario run twice on fresh fixtures yields
//! identical counters). Once an optimization landed, its scenarios also assert an upper bound on
//! the work (`expectAtMost`), so a regression of the shortcut fails here instead of only showing
//! as a larger number.
//!
//! Run: zig build test-ui-core -Dtest-filter="nsh metrics"
const std = @import("std");
const ui = @import("../core.zig");
const layout = @import("layout_engine.zig");
const work = @import("trace").work_counters;

const Cx = ui.Cx;
const Node = ui.Node;
const box = ui.box;
const text = ui.text;

const Sample = struct {
    layout_calls: usize,
    flex_item_probes: usize,
    text_layouts: u64,
    text_layout_bytes: u64,
    text_shape_bytes: u64,
    layout_passes: u64,
};

/// One `cx.layout()` with the layout work counters zeroed before it.
fn measuredLayout(cx: *Cx) Sample {
    layout.test_layout_calls = 0;
    layout.test_flex_item_probes = 0;
    const before = work.snapshot();
    cx.layout();
    const d = work.snapshot().since(before);
    return .{
        .layout_calls = layout.test_layout_calls,
        .flex_item_probes = layout.test_flex_item_probes,
        .text_layouts = d.get(.text_layouts),
        .text_layout_bytes = d.get(.text_layout_bytes),
        .text_shape_bytes = d.get(.text_shape_bytes),
        .layout_passes = d.get(.layout_passes),
    };
}

fn report(name: []const u8, s: Sample, with_text: bool) void {
    std.debug.print("METRIC {s}.layout_calls={d}\n", .{ name, s.layout_calls });
    std.debug.print("METRIC {s}.flex_item_probes={d}\n", .{ name, s.flex_item_probes });
    if (with_text) {
        std.debug.print("METRIC {s}.text_layouts={d}\n", .{ name, s.text_layouts });
        std.debug.print("METRIC {s}.text_layout_bytes={d}\n", .{ name, s.text_layout_bytes });
        std.debug.print("METRIC {s}.text_shape_bytes={d}\n", .{ name, s.text_shape_bytes });
    }
    std.debug.print("METRIC {s}.layout_passes={d}\n", .{ name, s.layout_passes });
}

/// Runs `scenario` on two fresh fixtures: the counters must be identical (deterministic), and the
/// first run's numbers are reported.
fn runTwice(name: []const u8, with_text: bool, comptime scenario: fn () anyerror!Sample) !Sample {
    const first = try scenario();
    const second = try scenario();
    try std.testing.expectEqual(first, second);
    report(name, first, with_text);
    return first;
}

/// Work bound of a landed optimization.
fn expectAtMost(s: Sample, layout_calls: usize, flex_item_probes: usize) !void {
    errdefer std.debug.print("work bound exceeded: layout_calls {d} (max {d}), flex_item_probes {d} (max {d})\n", .{ s.layout_calls, layout_calls, s.flex_item_probes, flex_item_probes });
    try std.testing.expect(s.layout_calls <= layout_calls);
    try std.testing.expect(s.flex_item_probes <= flex_item_probes);
}

// ---------------------------------------------------------------------------------------------
// Correctness: incremental result == full relayout (same helper as core/tests.zig).

fn collectRects(node: *Node, out: *std.ArrayList(ui.ComputedRect)) !void {
    try out.append(std.testing.allocator, node.rectFromWorldOrFallback());
    for (node.children.items) |c| try collectRects(c, out);
}

fn markAllForLayout(node: *Node) void {
    node.markSizingDirty();
    for (node.children.items) |c| markAllForLayout(c);
}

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

/// Lays out until idle: the measured frame starts from a settled tree.
fn settle(cx: *Cx) !void {
    cx.layout();
    cx.layout();
    const d = cx.root.?.frame_state.state_bits.dirty.core;
    try std.testing.expect(!d.layout and !d.subtree_layout);
}

// ---------------------------------------------------------------------------------------------
// L1: position-only changes in a single-line flex column.
//
// root(column, fill) > list(column, width 400, fit height, no shrink) > 1000 x
//   row(direction row, fill width, fit height) > [cell 40x20] [cell 120x16] [cell 60x18]

const l1_rows = 1000;

fn l1Build() !*Cx {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    errdefer cx.deinit();
    cx.setViewport(400, 4000);
    const root = try box(cx, .{ .width = .fill(), .height = .fill(), .direction = .column }, .{});
    cx.root = root;
    const list = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .fit = .{} }, .direction = .column, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, list);
    for (0..l1_rows) |_| {
        const row = try box(cx, .{ .width = .fill(), .height = .{ .fit = .{} }, .direction = .row }, .{});
        try list.appendChild(cx.allocator, row);
        try row.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } }, .{}));
        try row.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 120 }, .height = .{ .px = 16 } }, .{}));
        try row.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 60 }, .height = .{ .px = 18 } }, .{}));
    }
    try settle(cx);
    return cx;
}

fn l1List(cx: *Cx) *Node {
    return cx.root.?.children.items[0];
}

fn l1GrowRow(comptime index: usize) fn () anyerror!Sample {
    return struct {
        fn run() anyerror!Sample {
            const cx = try l1Build();
            defer cx.deinit();
            const list = l1List(cx);
            const cell = list.children.items[index].children.items[0];
            const last_y = list.children.items[l1_rows - 1].rectFromWorldOrFallback().y;
            cell.style.height = .{ .px = 21 };
            cell.markLayoutDirty();
            const s = measuredLayout(cx);
            try std.testing.expectApproxEqAbs(@as(f32, 21), list.children.items[index].rectFromWorldOrFallback().h, 0.001);
            try std.testing.expectApproxEqAbs(last_y + 1, list.children.items[l1_rows - 1].rectFromWorldOrFallback().y, 0.001);
            try expectMatchesFullRelayout(cx);
            return s;
        }
    }.run;
}

fn l1ViewportOnly() anyerror!Sample {
    const cx = try l1Build();
    defer cx.deinit();
    cx.setViewport(400, 4001);
    const s = measuredLayout(cx);
    try expectMatchesFullRelayout(cx);
    return s;
}

test "nsh metrics L1a row 0 grows by 1px in a 1000-row fit column" {
    // L1: rows that only moved keep their cells' layout: root + list + 1000 rows + the grown row's
    // 3 cells (was 4002 / 4001 when every moved row re-laid out its cells).
    try expectAtMost(try runTwice("L1a_row0_grow_1k", false, l1GrowRow(0)), 1005, 1004);
}

test "nsh metrics L1b viewport height only (control)" {
    _ = try runTwice("L1b_viewport_only_1k", false, l1ViewportOnly);
}

test "nsh metrics L1c row 500 grows by 1px in a 1000-row fit column" {
    try expectAtMost(try runTwice("L1c_row500_grow_1k", false, l1GrowRow(500)), 1005, 1004);
}

// ---------------------------------------------------------------------------------------------
// L2: fixed-size, non-shrinking children under a fit parent; one deep leaf changes.
//
// root(column, fill) > parent(width 400, no shrink; see L2Parent) > 200 x
//   card(300x40 px, row, flex_shrink 0) > 20 x leaf(10x10 px)

const l2_cards = 200;
const l2_leaves = 20;

const L2Parent = enum {
    /// The L2 target: fit-height single-line column.
    fit_column,
    /// Row-wrap with fit height.
    fit_wrap,
    /// Row-wrap with a definite height: the LC3B shape (layout_engine.zig "LC3B large wrap").
    px_wrap,
    /// Single-line column with a definite height: no fit recompute at all.
    px_column,
};

fn l2Run(comptime kind: L2Parent) fn () anyerror!Sample {
    return struct {
        fn run() anyerror!Sample {
            const cx = try Cx.init(std.testing.allocator, std.testing.io);
            defer cx.deinit();
            cx.setViewport(400, 10000);
            const root = try box(cx, .{ .width = .fill(), .height = .fill(), .direction = .column }, .{});
            cx.root = root;
            const definite: ui.Sizing = .{ .px = 40 * l2_cards };
            const parent = switch (kind) {
                .fit_column => try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .fit = .{} }, .direction = .column, .flex_shrink = 0 }, .{}),
                .fit_wrap => try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .fit = .{} }, .direction = .row, .flex_wrap = .wrap, .align_items = .start, .align_content = .start, .flex_shrink = 0 }, .{}),
                .px_wrap => try box(cx, .{ .width = .{ .px = 400 }, .height = definite, .direction = .row, .flex_wrap = .wrap, .align_items = .start, .align_content = .start, .flex_shrink = 0 }, .{}),
                .px_column => try box(cx, .{ .width = .{ .px = 400 }, .height = definite, .direction = .column, .flex_shrink = 0 }, .{}),
            };
            try root.appendChild(cx.allocator, parent);
            for (0..l2_cards) |_| {
                const card = try box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 40 }, .direction = .row, .flex_shrink = 0 }, .{});
                try parent.appendChild(cx.allocator, card);
                for (0..l2_leaves) |_| try card.appendChild(cx.allocator, try box(cx, .{ .width = .{ .px = 10 }, .height = .{ .px = 10 } }, .{}));
            }
            try settle(cx);
            const card = parent.children.items[100];
            const leaf = card.children.items[7];
            const next_x = card.children.items[8].rectFromWorldOrFallback().x;
            leaf.style.width = .{ .px = 12 };
            leaf.markLayoutDirty();
            const s = measuredLayout(cx);
            try std.testing.expectApproxEqAbs(@as(f32, 12), leaf.rectFromWorldOrFallback().w, 0.001);
            try std.testing.expectApproxEqAbs(next_x + 2, card.children.items[8].rectFromWorldOrFallback().x, 0.001);
            try expectMatchesFullRelayout(cx);
            return s;
        }
    }.run;
}

test "nsh metrics L2a deep leaf change under fit column of fixed no-shrink cards" {
    try expectAtMost(try runTwice("L2a_fit_column_fixed_child_leaf", false, l2Run(.fit_column)), 23, 21);
}

test "nsh metrics L2b deep leaf change under fit row-wrap of fixed no-shrink cards (control)" {
    _ = try runTwice("L2b_fit_wrap_fixed_child_leaf", false, l2Run(.fit_wrap));
}

test "nsh metrics L2c deep leaf change under definite-height row-wrap (LC3B fast path, control)" {
    _ = try runTwice("L2c_px_wrap_fixed_child_leaf", false, l2Run(.px_wrap));
}

test "nsh metrics L2d deep leaf change under definite-height column (control)" {
    _ = try runTwice("L2d_px_column_fixed_child_leaf", false, l2Run(.px_column));
}

// ---------------------------------------------------------------------------------------------
// L3: text replaced by content that measures exactly the same.
//
// root(column, fill) > list(column, width W, fit height, no shrink) > 1000 x text

const l3_rows = 1000;
const l3_index = 500;

/// Single-line row text: digits only change between variants (tabular figures).
fn singleLine(buf: []u8, i: usize, digits: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "row {d:0>4} value {s}", .{ i, digits }) catch unreachable;
}

/// Multi-line paragraph that wraps at width 240.
fn paragraph(buf: []u8, i: usize, digits: []const u8) []const u8 {
    return std.fmt.bufPrint(buf, "Paragraph {d:0>4}: the quick brown fox jumps over the lazy dog and keeps running {s} until the end", .{ i, digits }) catch unreachable;
}

const base_digits = "123456";
const same_digits = "654321";
const wider_suffix = "123456 plus a much wider tail";

/// same_stretch: the same swap in a fixed-size column with the default alignment (stretch), the
/// usual shape of a label list; the rows' width is the column's, so the parent is not fit.
const L3Mode = enum { same_single, wider_single, same_wrapped, same_stretch };

/// Lays out `a` and `b` in the same text node configuration and returns both sizes.
fn measurePair(comptime wrapped: bool, a: []const u8, b: []const u8) ![2]ui.ComputedRect {
    const cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 400);
    const root = try box(cx, .{ .width = .fill(), .height = .fill(), .direction = .column, .align_items = if (wrapped) .stretch else .start }, .{});
    cx.root = root;
    const holder = try box(cx, .{ .width = .{ .px = if (wrapped) 240 else 400 }, .height = .{ .fit = .{} }, .direction = .column, .align_items = if (wrapped) .stretch else .start, .flex_shrink = 0 }, .{});
    try root.appendChild(cx.allocator, holder);
    const node = try text(cx, a, .{ .wrap = if (wrapped) .word else .none });
    try holder.appendChild(cx.allocator, node);
    cx.layout();
    const ra = node.rectFromWorldOrFallback();
    try node.setTextContent(cx.allocator, b);
    cx.layout();
    return .{ ra, node.rectFromWorldOrFallback() };
}

fn l3Run(comptime mode: L3Mode) fn () anyerror!Sample {
    return struct {
        fn run() anyerror!Sample {
            const wrapped = mode == .same_wrapped;
            const cx = try Cx.init(std.testing.allocator, std.testing.io);
            defer cx.deinit();
            cx.setViewport(400, 100000);
            const root = try box(cx, .{ .width = .fill(), .height = .fill(), .direction = .column }, .{});
            cx.root = root;
            // Single-line rows keep their content width (align start) so a same-size swap is
            // observable as an unchanged rect; wrapped paragraphs stretch to the fixed width.
            const list = if (mode == .same_stretch)
                try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 40000 }, .direction = .column, .flex_shrink = 0 }, .{})
            else
                try box(cx, .{ .width = .{ .px = if (wrapped) 240 else 400 }, .height = .{ .fit = .{} }, .direction = .column, .align_items = if (wrapped) .stretch else .start, .flex_shrink = 0 }, .{});
            try root.appendChild(cx.allocator, list);
            var buf: [256]u8 = undefined;
            for (0..l3_rows) |i| {
                const content = if (wrapped) paragraph(&buf, i, base_digits) else singleLine(&buf, i, base_digits);
                try list.appendChild(cx.allocator, try text(cx, content, .{ .wrap = if (wrapped) .word else .none }));
            }
            try settle(cx);
            const target = list.children.items[l3_index];
            const before = target.rectFromWorldOrFallback();
            if (wrapped) {
                // Wrapping really happens: several lines.
                try std.testing.expect(before.h > 2 * list.children.items[0].getText().?.font_size);
            }
            const replacement = switch (mode) {
                .same_single, .same_stretch => singleLine(&buf, l3_index, same_digits),
                .wider_single => singleLine(&buf, l3_index, wider_suffix),
                .same_wrapped => paragraph(&buf, l3_index, same_digits),
            };
            try target.setTextContent(cx.allocator, replacement);
            const s = measuredLayout(cx);
            const after = target.rectFromWorldOrFallback();
            switch (mode) {
                .same_single, .same_wrapped, .same_stretch => {
                    try std.testing.expectApproxEqAbs(before.w, after.w, 0.001);
                    try std.testing.expectApproxEqAbs(before.h, after.h, 0.001);
                },
                .wider_single => try std.testing.expect(after.w > before.w),
            }
            try expectMatchesFullRelayout(cx);
            return s;
        }
    }.run;
}

test "nsh metrics L3 swap strings measure identically" {
    var a: [256]u8 = undefined;
    var b: [256]u8 = undefined;
    const single = try measurePair(false, singleLine(&a, l3_index, base_digits), singleLine(&b, l3_index, same_digits));
    try std.testing.expectApproxEqAbs(single[0].w, single[1].w, 0.0001);
    try std.testing.expectApproxEqAbs(single[0].h, single[1].h, 0.0001);
    const wrapped = try measurePair(true, paragraph(&a, l3_index, base_digits), paragraph(&b, l3_index, same_digits));
    try std.testing.expectApproxEqAbs(wrapped[0].w, wrapped[1].w, 0.0001);
    try std.testing.expectApproxEqAbs(wrapped[0].h, wrapped[1].h, 0.0001);
    const wider = try measurePair(false, singleLine(&a, l3_index, base_digits), singleLine(&b, l3_index, wider_suffix));
    try std.testing.expect(wider[1].w > wider[0].w);
    std.debug.print("METRIC L3_probe_single_wh={d:.3}x{d:.3}\n", .{ single[0].w, single[0].h });
    std.debug.print("METRIC L3_probe_wrapped_wh={d:.3}x{d:.3}\n", .{ wrapped[0].w, wrapped[0].h });
}

test "nsh metrics L3a same-size text swap in a 1000-row fit column" {
    try expectAtMost(try runTwice("L3a_text_same_size_1k", true, l3Run(.same_single)), 3, 1);
}

test "nsh metrics L3b wider text swap in a 1000-row fit column (control)" {
    _ = try runTwice("L3b_text_wider_1k", true, l3Run(.wider_single));
}

test "nsh metrics L3d same-size text swap in a 1000-row fixed column with the default alignment" {
    try expectAtMost(try runTwice("L3d_text_same_size_stretch_1k", true, l3Run(.same_stretch)), 3, 0);
}

test "nsh metrics L3c same-size wrapped paragraph swap in a fixed-width column" {
    _ = try runTwice("L3c_wrapped_same_size_1k", true, l3Run(.same_wrapped));
}
