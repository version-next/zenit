//! Generative dual-Cx layout comparison over a keyed list.
//! Each seed drives the same sequence of list edits (insert, remove, move, resize a row)
//! through a signal into two independent Cx: the tested one lays out incrementally, the
//! reference one marks its whole tree every frame. Every frame compares, node by node in tree
//! order, the test id, the depth and the rectangle; and checks both trees against the model
//! itself, which is what catches a bug that leaves both trees stale in the same way.
//!
//! Proven by mutation: a missed `subtree_layout` bubble must show as a tested/reference
//! difference, and rows reused although their data changed must fail the model check.
const std = @import("std");
const testing = std.testing;
const core = @import("../core.zig");
const reactive = @import("../reactive.zig");
const control_flow = @import("../control_flow.zig");

const Cx = core.Cx;
const Node = core.Node;
const Scope = reactive.Scope;
const Signal = reactive.Signal;
const box = core.box;
const cx_render = @import("cx_render.zig");
const layout_engine = @import("layout_engine.zig");

const Item = struct { id: u64, width: f32 };
const max_items = 24;

const Mutation = enum { none, missed_bubble, stale_rows, missed_paint };

var click_sink: u8 = 0;
fn ignoreClick(_: *anyopaque) void {}

fn keyOf(item: Item) u64 {
    return item.id;
}

fn renderRow(_: *Scope, c: *Cx, item: Item, _: usize) anyerror!*Node {
    // Every third row clips a cell wider than itself: rows that an edit above them only moves
    // keep their subtree layout (layout_engine.notePositionOnlyMove), and their cells, clip and
    // retained paint must still follow the move.
    const clips = item.id % 3 == 0;
    const row = try box(c, .{ .width = .{ .px = item.width }, .height = .{ .px = 12 }, .flex_shrink = 0, .direction = .row, .overflow = if (clips) .hidden else .visible, .background = core.Color.hex(0x203040) }, .{});
    errdefer c.freeNode(row);
    try row.setTestIdFmt(c.allocator, "row-{d}", .{item.id});
    // Hit-testable, so the comparison covers the hit index as well as geometry.
    row.behavior.events.on_click = .{ .callback = ignoreClick, .context = &click_sink };
    const cell = try box(c, .{ .width = .{ .px = if (clips) item.width + 30 else item.width / 2 }, .height = .{ .px = 8 }, .flex_shrink = 0, .direction = .row, .background = core.Color.hex(0xa0b0c0) }, .{});
    errdefer c.freeNode(cell);
    try cell.setTestIdFmt(c.allocator, "row-{d}-cell", .{item.id});
    cell.behavior.events.on_click = .{ .callback = ignoreClick, .context = &click_sink };
    try row.appendChild(c.allocator, cell);
    // Inside the fixed cell: grow > fit > text. Editing the text lays the cell and the grow box out
    // in place; a later resize of the cell reads the grow box's content minimum (which binds when
    // the cell becomes narrower than the text), so it must be measured from the current text
    // (layout_engine.forgetMemoOfInPlaceChild).
    const grow = try box(c, .{ .width = .fill(), .height = .{ .px = 6 }, .direction = .row }, .{});
    try cell.appendChild(c.allocator, grow);
    const fit = try box(c, .{ .width = .{ .fit = .{} }, .height = .{ .fit = .{} }, .direction = .row }, .{});
    try grow.appendChild(c.allocator, fit);
    try fit.appendChild(c.allocator, try core.text(c, "w", .{}));
    // A single-line label after the cell: in-row text edits re-measure it (L3).
    const label = try core.text(c, "v000", .{});
    errdefer c.freeNode(label);
    try row.appendChild(c.allocator, label);
    return row;
}

fn alwaysSame(_: Item, _: Item) bool {
    return true;
}

fn Tree(comptime stale: bool) type {
    return struct {
        const Self = @This();
        cx: *Cx,
        scope: *Scope,
        list: *Node,
        items: *Signal([]const Item),
        /// Two buffers; each publish writes the one the signal does not hold. (A set with equal
        /// content keeps the signal on its older slice, so plain alternation could overwrite
        /// the memory it still reads and make the next set look unchanged.)
        buffers: [2][max_items]Item = undefined,
        clean_layouts: u32 = 0,
        paint_flip: bool = false,

        fn create() !*Self {
            const a = testing.allocator;
            const self = try a.create(Self);
            errdefer a.destroy(self);
            const cx = try Cx.init(a, testing.io);
            errdefer cx.deinit();
            cx.setViewport(400, 600);
            const scope = try Scope.init(a, null, cx.owner);
            errdefer scope.dispose();
            const clean_leaf = try box(cx, .{ .width = .{ .px = 60 }, .height = .{ .px = 16 }, .flex_shrink = 0 }, .{});
            const clean = try box(cx, .{ .direction = .column, .padding = .all(4) }, .{clean_leaf});
            const list = try box(cx, .{ .direction = .column, .gap = 2, .padding = .all(6) }, .{});
            const branch = try box(cx, .{ .direction = .column, .padding = .all(8) }, .{list});
            cx.root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 600 }, .direction = .column }, .{ clean, branch });
            self.* = .{ .cx = cx, .scope = scope, .list = list, .items = try scope.createSignal([]const Item, &.{}) };
            try control_flow.For(Item, scope, list, self.items, cx, .{
                .key_fn = keyOf,
                .render_fn = renderRow,
                .eq_props_fn = if (stale) alwaysSame else null,
            });
            clean.setLayoutObserver(countClean, self);
            cx.layout();
            _ = cx.render();
            return self;
        }

        fn destroy(self: *Self) void {
            self.scope.dispose();
            self.cx.deinit();
            testing.allocator.destroy(self);
        }

        fn countClean(_: *Node, ctx: ?*anyopaque) void {
            const self: *Self = @ptrCast(@alignCast(ctx.?));
            self.clean_layouts += 1;
        }

        fn publish(self: *Self, model: []const Item) void {
            const held = self.items.peek().ptr;
            const buf = if (held == &self.buffers[0]) &self.buffers[1] else &self.buffers[0];
            @memcpy(buf[0..model.len], model);
            self.items.set(buf[0..model.len]);
        }

        fn frame(self: *Self, mutation: Mutation, full: bool) void {
            if (mutation == .missed_paint) {
                // A paint write that marks nothing: the retained paint must be caught stale.
                for (self.list.children.items) |row| if (row.testId() != null) {
                    self.paint_flip = !self.paint_flip;
                    row.setBackgroundRaw(if (self.paint_flip) core.Color.hex(0xff0000) else core.Color.hex(0x0000ff));
                    break;
                };
            }
            if (mutation == .missed_bubble) {
                var p = self.list.parent;
                while (p) |parent| : (p = parent.parent) parent.frame_state.state_bits.dirty.core.subtree_layout = false;
            }
            if (full) markAll(self.cx.root.?);
            self.cx.layout();
            _ = self.cx.render();
        }
    };
}

fn markAll(node: *Node) void {
    node.markSizingDirty();
    for (node.children.items) |child| markAll(child);
}

const Entry = struct { id: []const u8, depth: u32, rect: core.ComputedRect };

fn collect(node: *Node, depth: u32, out: *std.ArrayList(Entry)) !void {
    try out.append(testing.allocator, .{ .id = node.testId() orelse "", .depth = depth, .rect = node.rectFromWorldOrFallback() });
    for (node.children.items) |child| try collect(child, depth + 1, out);
}

fn sameRect(a: core.ComputedRect, b: core.ComputedRect) bool {
    return std.math.approxEqAbs(f32, a.x, b.x, 0.001) and std.math.approxEqAbs(f32, a.y, b.y, 0.001) and
        std.math.approxEqAbs(f32, a.w, b.w, 0.001) and std.math.approxEqAbs(f32, a.h, b.h, 0.001);
}

/// The rows the list shows, in order, against the model: ids and widths.
fn matchesModel(list: *Node, model: []const Item) bool {
    var buf: [32]u8 = undefined;
    var i: usize = 0;
    for (list.children.items) |child| {
        const id = child.testId() orelse continue; // For anchors carry no test id
        if (i >= model.len) return false;
        const want = std.fmt.bufPrint(&buf, "row-{d}", .{model[i].id}) catch return false;
        if (!std.mem.eql(u8, id, want)) return false;
        if (!std.math.approxEqAbs(f32, child.rectFromWorldOrFallback().w, model[i].width, 0.001)) return false;
        i += 1;
    }
    return i == model.len;
}

const Failure = enum { none, trees_differ, hits_differ, model_differs };

const Outcome = struct {
    failure: Failure = .none,
    seed: u64 = 0,
    frame: usize = 0,
    /// Frames with a list edit, and frames in which the tested tree laid its clean branch out.
    edits: u32 = 0,
    clean_relayouts: u32 = 0,
    /// Grid probes that hit a row (the hit comparison is not vacuous).
    row_hits: u32 = 0,
    /// Incremental paint that differed from a full repaint of the same frame (tested Cx).
    paint_mismatches: u64 = 0,
    /// Rows the tested layout only moved (kept their subtree layout): the shortcut is exercised.
    position_only_moves: usize = 0,
    /// Fixed-size rows the fit list laid out alone after a change inside them (L2 boundary).
    sealed_descents: usize = 0,
    /// Label edits the tested layout measured to the same box (laid out in place) or to a new
    /// one (row relaid out): both L3 outcomes are exercised.
    text_absorbed: usize = 0,
    text_escalated: usize = 0,
    /// Text edits inside the cells' grow boxes.
    inner_edits: usize = 0,
};

/// New label content in one row, in both trees alike: same length (the test measurer gives every
/// character the same advance, so the box is unchanged) or another length (a wider or narrower box).
fn setLabel(list: *Node, index: usize, content: []const u8) !void {
    var seen: usize = 0;
    for (list.children.items) |row| {
        if (row.testId() == null) continue;
        if (seen == index) return row.children.items[1].setTextContent(testing.allocator, content);
        seen += 1;
    }
}

/// The text inside the cell's grow box (see renderRow).
fn innerText(list: *Node, index: usize) ?*Node {
    var seen: usize = 0;
    for (list.children.items) |row| {
        if (row.testId() == null) continue;
        if (seen == index) return row.children.items[0].children.items[0].children.items[0].children.items[0];
        seen += 1;
    }
    return null;
}

/// Whether new inner content leaves the grow box where a full layout would put it: the old and the
/// new text both fit the cell, so the content minimum binds neither before nor after. (Where it
/// does bind, an in-place layout keeps the grow box at the size its old content forced: a separate,
/// older limit of laying a grow child out in place that this fuzz does not cover.)
fn innerFits(list: *Node, index: usize, content: []const u8) bool {
    const t = innerText(list, index) orelse return false;
    const cell = t.parent.?.parent.?.parent.?;
    const cell_w = switch (cell.style.width) {
        .px => |v| v,
        else => return false,
    };
    // The test measurer: 0.6 em per character.
    const font_size = t.getText().?.font_size;
    const old_w = @as(f32, @floatFromInt(t.getText().?.content.len)) * font_size * 0.6;
    const new_w = @as(f32, @floatFromInt(content.len)) * font_size * 0.6;
    return old_w <= cell_w and new_w <= cell_w;
}

/// A change inside one row that leaves the row itself clean: its cell is resized in place, in both
/// trees alike. The row is px x px and does not shrink, so the fit list can lay that row out alone.
fn resizeCell(list: *Node, index: usize, width: f32, height: f32) void {
    var seen: usize = 0;
    for (list.children.items) |row| {
        if (row.testId() == null) continue;
        if (seen == index) {
            const cell = row.children.items[0];
            cell.style.width = .{ .px = width };
            cell.style.height = .{ .px = height };
            cell.markLayoutDirty();
            return;
        }
        seen += 1;
    }
}

fn hitId(cx: *Cx, x: f32, y: f32) []const u8 {
    const node = cx.hitTest(x, y) orelse return "";
    return node.testId() orelse "?";
}

/// One random edit to the model.
fn mutate(rng: std.Random, model: *std.ArrayList(Item), next_id: *u64) !void {
    const len = model.items.len;
    const op = if (len == 0) 0 else rng.uintLessThan(u8, 4);
    switch (op) {
        0 => if (len < max_items) {
            const at = rng.uintAtMost(usize, len);
            try model.insert(testing.allocator, at, .{ .id = next_id.*, .width = @floatFromInt(20 + rng.uintLessThan(u32, 200)) });
            next_id.* += 1;
        },
        1 => _ = model.orderedRemove(rng.uintLessThan(usize, len)),
        2 => {
            const item = model.orderedRemove(rng.uintLessThan(usize, len));
            try model.insert(testing.allocator, rng.uintAtMost(usize, model.items.len), item);
        },
        else => model.items[rng.uintLessThan(usize, len)].width = @floatFromInt(20 + rng.uintLessThan(u32, 200)),
        // `else` covers 3: same key, new width (a payload change the row must show).
    }
}

fn runSeed(comptime stale: bool, mutation: Mutation, seed: u64, frames: usize) !Outcome {
    const T = Tree(stale);
    const tested = try T.create();
    defer tested.destroy();
    const reference = try T.create();
    defer reference.destroy();

    var prng = std.Random.DefaultPrng.init(seed);
    const rng = prng.random();
    // A separate stream for in-row edits keeps the list edits of every seed as they were.
    var cell_prng = std.Random.DefaultPrng.init(seed ^ 0x5eed_ce11);
    const cell_rng = cell_prng.random();
    var label_prng = std.Random.DefaultPrng.init(seed ^ 0x1abe_1ed1);
    const label_rng = label_prng.random();
    var inner_prng = std.Random.DefaultPrng.init(seed ^ 0x6e57_ed00);
    const inner_rng = inner_prng.random();
    var model: std.ArrayList(Item) = .empty;
    defer model.deinit(testing.allocator);
    var next_id: u64 = 1;
    var a: std.ArrayList(Entry) = .empty;
    defer a.deinit(testing.allocator);
    var b: std.ArrayList(Entry) = .empty;
    defer b.deinit(testing.allocator);

    var out: Outcome = .{ .seed = seed };
    for (0..frames) |f| {
        out.frame = f;
        const edit = rng.uintLessThan(u8, 4) != 0;
        if (edit) {
            for (0..1 + rng.uintLessThan(usize, 3)) |_| try mutate(rng, &model, &next_id);
            tested.publish(model.items);
            reference.publish(model.items);
            out.edits += 1;
        }
        if (!stale and mutation == .none and model.items.len > 0 and cell_rng.uintLessThan(u8, 3) == 0) {
            const index = cell_rng.uintLessThan(usize, model.items.len);
            const width: f32 = @floatFromInt(4 + cell_rng.uintLessThan(u32, 260));
            const height: f32 = @floatFromInt(2 + cell_rng.uintLessThan(u32, 10));
            resizeCell(tested.list, index, width, height);
            resizeCell(reference.list, index, width, height);
        }
        if (!stale and mutation == .none and model.items.len > 0 and label_rng.uintLessThan(u8, 2) == 0) {
            const index = label_rng.uintLessThan(usize, model.items.len);
            var buf: [8]u8 = undefined;
            const digits = if (label_rng.boolean()) 3 else 1 + label_rng.uintLessThan(usize, 5);
            buf[0] = 'v';
            for (buf[1..][0..digits]) |*d| d.* = '0' + label_rng.uintLessThan(u8, 10);
            try setLabel(tested.list, index, buf[0 .. 1 + digits]);
            try setLabel(reference.list, index, buf[0 .. 1 + digits]);
        }
        if (!stale and mutation == .none and model.items.len > 0 and inner_rng.uintLessThan(u8, 3) == 0) {
            const index = inner_rng.uintLessThan(usize, model.items.len);
            const words = [_][]const u8{ "w", "wide", "wider text", "a much wider inner text", "an inner text wider than most cells are" };
            const content = words[inner_rng.uintLessThan(usize, words.len)];
            if (innerFits(tested.list, index, content)) {
                try innerText(tested.list, index).?.setTextContent(testing.allocator, content);
                try innerText(reference.list, index).?.setTextContent(testing.allocator, content);
                out.inner_edits += 1;
            }
        }
        const clean_before = tested.clean_layouts;
        const moves_before = layout_engine.test_position_only_moves;
        const descents_before = layout_engine.test_sealed_child_descents;
        const absorbed_before = layout_engine.test_text_resizes_absorbed;
        const escalated_before = layout_engine.test_text_resizes_escalated;
        tested.frame(mutation, false);
        out.position_only_moves += layout_engine.test_position_only_moves - moves_before;
        out.sealed_descents += layout_engine.test_sealed_child_descents - descents_before;
        out.text_absorbed += layout_engine.test_text_resizes_absorbed - absorbed_before;
        out.text_escalated += layout_engine.test_text_resizes_escalated - escalated_before;
        reference.frame(.none, true);
        if (tested.clean_layouts != clean_before) out.clean_relayouts += 1;

        a.clearRetainingCapacity();
        b.clearRetainingCapacity();
        try collect(tested.cx.root.?, 0, &a);
        try collect(reference.cx.root.?, 0, &b);
        if (a.items.len != b.items.len) {
            out.failure = .trees_differ;
            return out;
        }
        for (a.items, b.items) |x, y| {
            if (x.depth != y.depth or !std.mem.eql(u8, x.id, y.id) or !sameRect(x.rect, y.rect)) {
                out.failure = .trees_differ;
                return out;
            }
        }
        if (!matchesModel(tested.list, model.items) or !matchesModel(reference.list, model.items)) {
            out.failure = .model_differs;
            return out;
        }
        // Hit index: the same row (or nothing) under each probe in both trees.
        var y: f32 = 40;
        while (y < 560) : (y += 7) {
            const a_id = hitId(tested.cx, 40, y);
            if (!std.mem.eql(u8, a_id, hitId(reference.cx, 40, y))) {
                out.failure = .hits_differ;
                return out;
            }
            if (std.mem.startsWith(u8, a_id, "row-")) out.row_hits += 1;
        }
        out.paint_mismatches = tested.cx.incremental_verify_mismatch_total;
    }
    return out;
}

const seeds = 30;
const frames_per_seed = 60;

test "layout model fuzz: keyed list edits lay out like a full relayout and match the model" {
    // Paint too: every tested frame is re-rendered in reference mode and compared.
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    var edits: u32 = 0;
    var row_hits: u64 = 0;
    var position_only_moves: usize = 0;
    var sealed_descents: usize = 0;
    var text_absorbed: usize = 0;
    var text_escalated: usize = 0;
    var inner_edits: usize = 0;
    for (0..seeds) |seed| {
        const out = try runSeed(false, .none, seed, frames_per_seed);
        position_only_moves += out.position_only_moves;
        sealed_descents += out.sealed_descents;
        text_absorbed += out.text_absorbed;
        text_escalated += out.text_escalated;
        inner_edits += out.inner_edits;
        if (out.failure != .none) std.debug.print("layout model fuzz: seed {d} frame {d}: {s}\n", .{ out.seed, out.frame, @tagName(out.failure) });
        try testing.expectEqual(Failure.none, out.failure);
        // Incremental: list edits never reach the clean branch above the list.
        try testing.expectEqual(@as(u32, 0), out.clean_relayouts);
        try testing.expectEqual(@as(u64, 0), out.paint_mismatches);
        edits += out.edits;
        row_hits += out.row_hits;
    }
    // Not vacuous.
    try testing.expect(edits > seeds * frames_per_seed / 2);
    try testing.expect(row_hits > 0);
    std.debug.print("METRIC fuzz_position_only_moves={d}\n", .{position_only_moves});
    try testing.expect(position_only_moves > 0);
    std.debug.print("METRIC fuzz_sealed_child_descents={d}\n", .{sealed_descents});
    try testing.expect(sealed_descents > 0);
    std.debug.print("METRIC fuzz_text_resizes_absorbed={d} escalated={d}\n", .{ text_absorbed, text_escalated });
    try testing.expect(text_absorbed > 0);
    try testing.expect(text_escalated > 0);
    std.debug.print("METRIC fuzz_inner_edits={d}\n", .{inner_edits});
    try testing.expect(inner_edits > 0);
}

test "layout model fuzz: a paint write that marks nothing is caught by the incremental paint check" {
    cx_render.setVerifyIncrementalForTest(true);
    defer cx_render.setVerifyIncrementalForTest(null);
    var caught: u32 = 0;
    for (0..8) |seed| {
        const out = try runSeed(false, .missed_paint, seed, 30);
        if (out.paint_mismatches > 0) caught += 1;
    }
    try testing.expect(caught >= 6);
}

test "layout model fuzz: a missed subtree_layout bubble is caught" {
    var caught: u32 = 0;
    for (0..seeds) |seed| {
        const out = try runSeed(false, .missed_bubble, seed, frames_per_seed);
        if (out.failure != .none) caught += 1;
    }
    try testing.expectEqual(@as(u32, seeds), caught);
}

test "layout model fuzz: rows reused although their data changed fail the model check" {
    // Both trees reuse the stale row the same way, so only the model check can see it.
    var model_failures: u32 = 0;
    var tree_failures: u32 = 0;
    for (0..seeds) |seed| {
        const out = try runSeed(true, .none, seed, frames_per_seed);
        switch (out.failure) {
            .none => {},
            .trees_differ, .hits_differ => tree_failures += 1,
            .model_differs => model_failures += 1,
        }
    }
    try testing.expectEqual(@as(u32, 0), tree_failures);
    try testing.expect(model_failures > seeds / 2);
}
