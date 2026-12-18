//! VirtualList kept rows: a row the user is interacting with (`Cx.isUserRelevant`: keyboard focus
//! with its IME composition, a press, pointer capture, a drag, an open layer anchored in the row)
//! is not recycled when it leaves the visible range. It stays mounted at its data position outside
//! the viewport, so its identity, focus, composition and layers survive the scroll.

const std = @import("std");
const testing = std.testing;
const core = @import("core").ui_core;
const view = @import("core").internal.view;
const reactive = @import("core").internal.reactive;
const scroll_area = @import("../scroll_area/mod.zig");
const input_mod = @import("../input/mod.zig");
const popover_mod = @import("../popover/mod.zig");
const vl = @import("mod.zig");

const Cx = core.Cx;
const Node = core.Node;
const box = core.box;
const Scope = reactive.Scope;
const VirtualListState = vl.VirtualListState;

const tracked_rows = 64;

const KeepRig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,
    measured: bool,
    /// Rows (index < 64) that carry a manual Popover which scrolling does not dismiss.
    popover_rows: u64,
    /// Measured rows: the body is a wrapping paragraph under the Input (height from the text).
    wrap_text: bool = false,
    /// Rows rendered and not yet released.
    live: usize = 0,
    renders: [tracked_rows]u32 = @splat(0),
    rows: [tracked_rows]?*Node = @splat(null),
    inputs: [tracked_rows]?*Node = @splat(null),
    opens: [tracked_rows]?*core.Signal(bool) = @splat(null),
    bodies: [tracked_rows]?*Node = @splat(null),
    body_h: [tracked_rows]f32 = @splat(0),
    row_ctx: [tracked_rows]RowCtx = undefined,

    const row_h: f32 = 40;
    const view_h: f32 = 400;

    const RowCtx = struct { rig: *KeepRig, index: usize };

    fn release(rig: *KeepRig) void {
        rig.live -= 1;
    }

    fn releaseTracked(rc: *RowCtx) void {
        const rig = rc.rig;
        rig.live -= 1;
        rig.rows[rc.index] = null;
        rig.inputs[rc.index] = null;
        rig.opens[rc.index] = null;
        rig.bodies[rc.index] = null;
    }

    fn renderRow(node: *Node, index: usize, list_scope: *Scope, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *KeepRig = @ptrCast(@alignCast(raw.?));
        view.renderInto(list_scope, cx, node, row, rig, .{index}, "kept rows test row") catch {
            _ = vl.markPoolNodeRenderIncomplete(node);
        };
    }

    fn row(rig: *KeepRig, i: usize, row_scope: *Scope, c: *Cx) !*Node {
        const height: core.Sizing = if (rig.measured) .{ .fit = .{} } else .{ .px = row_h };
        const n = try box(c, .{ .width = .{ .grow = .{} }, .height = height, .flex_shrink = 0, .direction = if (rig.wrap_text) .column else .row }, .{});
        errdefer c.freeNode(n);
        const tracked = i < tracked_rows;
        if (tracked) try row_scope.onCleanup(RowCtx, &rig.row_ctx[i], releaseTracked) else try row_scope.onCleanup(KeepRig, rig, release);
        rig.live += 1;
        const im = try input_mod.Input(.{ .value = "row", .width = 120 }).mountResult(row_scope, c);
        n.appendChild(c.allocator, im.node) catch |err| {
            im.abandon(c);
            return err;
        };
        var body: ?*Node = null;
        if (rig.measured and rig.wrap_text) {
            const t = try core.text(c, paragraph, .{ .wrap = .word, .font_size = 14 });
            n.appendChild(c.allocator, t) catch |err| {
                c.freeNode(t);
                return err;
            };
            body = t;
        } else if (rig.measured) {
            const h = if (tracked) rig.body_h[i] else 40 + @as(f32, @floatFromInt(i % 3)) * 10;
            const b = try box(c, .{ .width = .{ .px = 50 }, .height = .{ .px = h }, .flex_shrink = 0 }, .{});
            n.appendChild(c.allocator, b) catch |err| {
                c.freeNode(b);
                return err;
            };
            body = b;
        }
        var open: ?*core.Signal(bool) = null;
        if (tracked and (rig.popover_rows >> @intCast(i)) & 1 == 1) {
            const pop = try popover_mod.Popover(.{ .trigger = .manual, .close_on_anchor_scroll = false, .enter_transition = .none, .exit_transition = .none }).mount(row_scope, c);
            try n.appendChild(c.allocator, pop.wrapper);
            const content = try box(c, .{ .width = .{ .px = 60 }, .height = .{ .px = 30 } }, .{});
            pop.content.appendChild(c.allocator, content) catch |err| {
                c.freeNode(content);
                return err;
            };
            open = pop.open;
        }
        if (tracked) {
            rig.renders[i] += 1;
            rig.rows[i] = n;
            rig.inputs[i] = im.input_container;
            rig.opens[i] = open;
            rig.bodies[i] = body;
        }
        return n;
    }

    const paragraph = "A row whose body is a paragraph long enough to wrap over several lines at the width of the list, so its height comes from the text layout.";

    const Options = struct { count: usize = 1000, measured: bool = false, popover_rows: u64 = 0, overscan: usize = 5, observe_item_resize: bool = false, wrap_text: bool = false };

    fn init(rig: *KeepRig, opts: Options) !void {
        rig.* = .{ .cx = undefined, .scope = undefined, .state = undefined, .container = undefined, .measured = opts.measured, .popover_rows = opts.popover_rows, .wrap_text = opts.wrap_text };
        for (&rig.row_ctx, 0..) |*rc, i| rc.* = .{ .rig = rig, .index = i };
        for (&rig.body_h, 0..) |*h, i| h.* = 40 + @as(f32, @floatFromInt(i % 3)) * 10;
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 500);
        try rig.cx.setTestFrameStep(16);
        rig.cx.caret_flip_host = true;
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 500 } }, .{});
        rig.cx.root = root;
        const result = if (opts.measured)
            try vl.VirtualList(.{ .item_count = opts.count, .measure_items = true, .estimate_item_height = 45, .observe_item_resize = opts.observe_item_resize, .width = 300, .height = view_h, .overscan = opts.overscan }).mountScoped(rig.scope, rig.cx, rig, renderRow)
        else
            try vl.VirtualList(.{ .item_count = opts.count, .item_height = row_h, .width = 300, .height = view_h, .overscan = opts.overscan }).mountScoped(rig.scope, rig.cx, rig, renderRow);
        try root.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        rig.frames(4);
    }

    fn deinit(rig: *KeepRig) void {
        rig.scope.dispose();
        rig.cx.deinit();
    }

    fn frames(rig: *KeepRig, n: usize) void {
        for (0..n) |_| {
            rig.cx.advanceFrameClock();
            rig.cx.requestRedraw();
            rig.cx.layout();
            _ = rig.cx.render();
        }
    }

    fn scrollTo(rig: *KeepRig, y: f32) void {
        scroll_area.setScrollY(rig.state.scroll_state, rig.state.content_node, y);
        rig.frames(3);
    }

    /// Scroll in fixed steps, one frame per step.
    fn scrollStepwise(rig: *KeepRig, target: f32, step: f32) void {
        const st = rig.state;
        var y = st.scroll_state.scroll_y;
        while (y != target) {
            y = if (target > y) @min(target, y + step) else @max(target, y - step);
            scroll_area.setScrollY(st.scroll_state, st.content_node, y);
            rig.frames(1);
        }
        rig.frames(3);
    }

    fn slotsBoundTo(rig: *KeepRig, index: usize) usize {
        var n: usize = 0;
        for (rig.state.pool_bindings) |b| n += @intFromBool(b == index);
        return n;
    }

    fn slotOf(rig: *KeepRig, index: usize) ?*Node {
        for (rig.state.pool_bindings, rig.state.pool_nodes) |b, node| if (b == index) return node;
        return null;
    }

    fn bound(rig: *KeepRig) usize {
        var n: usize = 0;
        for (rig.state.pool_bindings) |b| n += @intFromBool(b != null);
        return n;
    }

    /// Bound rows outside the visible range (the kept rows).
    fn keptCount(rig: *KeepRig) usize {
        const r = rig.state.visibleRange();
        var n: usize = 0;
        for (rig.state.pool_bindings) |b| if (b) |idx| {
            n += @intFromBool(idx < r.start or idx >= r.end);
        };
        return n;
    }

    fn keptIndex(rig: *KeepRig, index: usize) bool {
        const r = rig.state.visibleRange();
        return (index < r.start or index >= r.end) and rig.slotsBoundTo(index) == 1;
    }

    fn openLayers(rig: *KeepRig) usize {
        var n: usize = 0;
        for (rig.cx.overlay_stack.layers.items) |*slot| {
            const layer = if (slot.*) |*l| l else continue;
            if (layer.suspended or layer.state == .exiting) continue;
            n += 1;
        }
        return n;
    }

    /// Idle slots carry no row content and sit in the flow at zero height.
    fn expectIdleSlotsClean(rig: *KeepRig) !void {
        const st = rig.state;
        for (st.pool_bindings, st.pool_nodes) |b, node| {
            if (b != null) continue;
            try testing.expectEqual(@as(usize, 0), node.children.items.len);
            try testing.expect(node.style.position != .absolute);
            try testing.expectEqual(@as(f32, 0), node.style.margin.top);
        }
        try testing.expectEqual(rig.bound(), rig.live);
    }

    /// Content-local y of a bound row (layout, translate excluded).
    fn rowContentY(rig: *KeepRig, index: usize) ?f32 {
        const slot = rig.slotOf(index) orelse return null;
        return slot.globalRect().y - rig.state.content_node.globalRect().y;
    }

    fn viewportTop(rig: *KeepRig) f32 {
        const st = rig.state;
        const viewport = st.content_node.parent orelse st.container_node;
        return viewport.globalRect().y + viewport.style.contentInsets().top;
    }
};

fn isInside(node: *const Node, subtree: *const Node) bool {
    var cur: ?*const Node = node;
    while (cur) |n| : (cur = n.parent) if (n == subtree) return true;
    return false;
}

test "VirtualList kept rows: the focused row (IME composing) survives scrolling out and back, same node, no duplicate" {
    var rig: KeepRig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const cx = rig.cx;
    const st = rig.state;
    const input = rig.inputs[5] orelse return error.RowNotRendered;
    const row_node = rig.rows[5].?;
    const row_id = row_node.id;
    cx.setFocus(input);
    try testing.expect(cx.isFocused(input));
    cx.handleImePreedit("候", 3);
    rig.frames(2);
    const renders_before = rig.renders[5];

    rig.scrollStepwise(st.offsetOf(500), 400);
    // Same incarnation, still focused, still composing.
    try testing.expect(rig.inputs[5] == input);
    try testing.expect(rig.rows[5].?.id == row_id);
    try testing.expect(cx.isFocused(input));
    const client = input.behavior.interaction.text_input_client.?;
    try testing.expect(client.is_composing.?(client.context));
    // The focused row and its two neighbours (Tab / Shift+Tab targets) are the kept rows.
    try testing.expect(rig.keptIndex(5));
    try testing.expect(rig.keptIndex(4));
    try testing.expect(rig.keptIndex(6));
    try testing.expectEqual(@as(usize, 3), rig.keptCount());
    try testing.expectEqual(rig.bound(), rig.live);
    // At its data position, outside the viewport.
    try testing.expectApproxEqAbs(st.offsetOf(5), rig.rowContentY(5).?, 0.01);
    const r = rig.slotOf(5).?.globalRect();
    try testing.expect(r.y + r.h <= rig.viewportTop());
    // Nothing hit inside the viewport belongs to a kept row.
    var y: f32 = rig.viewportTop() + 5;
    while (y < rig.viewportTop() + KeepRig.view_h) : (y += 20) {
        if (cx.hitTest(50, y)) |hit| {
            for ([_]usize{ 4, 5, 6 }) |k| try testing.expect(!isInside(hit, rig.slotOf(k).?));
        }
    }

    rig.scrollStepwise(0, 400);
    try testing.expect(rig.inputs[5] == input);
    try testing.expect(rig.rows[5].?.id == row_id);
    try testing.expect(cx.isFocused(input));
    try testing.expectEqual(renders_before, rig.renders[5]);
    for (0..12) |i| try testing.expect(rig.slotsBoundTo(i) <= 1);
    try testing.expectEqual(@as(usize, 1), rig.slotsBoundTo(5));
    try testing.expectEqual(@as(usize, 0), rig.keptCount());
    // Back in the flow.
    try testing.expect(rig.slotOf(5).?.style.position != .absolute);
    try testing.expectApproxEqAbs(st.offsetOf(5), rig.rowContentY(5).?, 0.01);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: Tab from the kept focused row reaches the next row" {
    var rig: KeepRig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const cx = rig.cx;
    cx.setFocus(rig.inputs[5].?);
    rig.frames(1);
    rig.scrollTo(rig.state.offsetOf(500));
    try testing.expect(rig.keptIndex(6));
    const next = rig.inputs[6].?;
    cx.handleKeyDown(.tab, .{});
    rig.frames(1);
    try testing.expect(cx.isFocused(next));
}

test "VirtualList kept rows: once the row is no longer relevant the next pass recycles it" {
    var rig: KeepRig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const cx = rig.cx;
    cx.setFocus(rig.inputs[5].?);
    rig.frames(1);
    rig.scrollTo(rig.state.offsetOf(500));
    try testing.expectEqual(@as(usize, 3), rig.keptCount());
    const live_kept = rig.live;
    // Relevance ends without the range changing: the very next pass releases the kept rows.
    cx.clearFocus();
    rig.frames(1);
    try testing.expectEqual(@as(usize, 0), rig.keptCount());
    try testing.expect(rig.inputs[5] == null);
    try testing.expectEqual(live_kept - 3, rig.live);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: an open layer anchored in the row keeps it; closing it releases the row" {
    var rig: KeepRig = undefined;
    try rig.init(.{ .popover_rows = 1 << 5 });
    defer rig.deinit();
    const closed = rig.openLayers();
    rig.opens[5].?.set(true);
    rig.frames(3);
    try testing.expectEqual(closed + 1, rig.openLayers());
    rig.scrollStepwise(rig.state.offsetOf(500), 400);
    try testing.expectEqual(closed + 1, rig.openLayers());
    try testing.expect(rig.keptIndex(5));
    // No focus: only the row itself is kept.
    try testing.expectEqual(@as(usize, 1), rig.keptCount());
    rig.opens[5].?.set(false);
    rig.frames(3);
    try testing.expectEqual(@as(usize, 0), rig.keptCount());
    try testing.expect(rig.rows[5] == null);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: at most max_kept_rows; the oldest non-focus rows go first, the focused row stays" {
    var rig: KeepRig = undefined;
    // Rows 1..9 carry an open popover; row 0 holds focus: 10 relevant rows, cap 8.
    try rig.init(.{ .popover_rows = 0x3FE, .overscan = 0 });
    defer rig.deinit();
    const cx = rig.cx;
    for (1..10) |i| rig.opens[i].?.set(true);
    cx.setFocus(rig.inputs[0].?);
    rig.frames(3);
    // One row per pass: rows leave the range in index order, so row k became kept before row k+1.
    var peak: usize = 0;
    for (1..40) |step| {
        scroll_area.setScrollY(rig.state.scroll_state, rig.state.content_node, @as(f32, @floatFromInt(step)) * KeepRig.row_h);
        rig.frames(1);
        peak = @max(peak, rig.keptCount());
    }
    rig.frames(2);
    try testing.expectEqual(vl.max_kept_rows, peak);
    try testing.expectEqual(vl.max_kept_rows, rig.keptCount());
    // The focused row is kept whatever its age.
    try testing.expect(rig.keptIndex(0));
    try testing.expect(cx.isFocused(rig.inputs[0].?));
    // The rest are the newest: rows 9 down to 10 - (cap - 1); older ones were recycled.
    const others = vl.max_kept_rows - 1;
    for (1..10) |i| try testing.expectEqual(i + others >= 10, rig.keptIndex(i));
    try testing.expectEqual(rig.bound(), rig.live);
    // Recycled rows released their layers.
    try testing.expect(rig.openLayers() <= others);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: updateItemCount while rows are kept releases them; no row points at removed data" {
    var rig: KeepRig = undefined;
    try rig.init(.{ .popover_rows = 1 << 7 });
    defer rig.deinit();
    const cx = rig.cx;
    cx.setFocus(rig.inputs[5].?);
    rig.opens[7].?.set(true);
    rig.frames(2);
    rig.scrollTo(rig.state.offsetOf(500));
    try testing.expect(rig.keptIndex(5));
    try testing.expect(rig.keptIndex(7));
    // Rows 0..9 deleted: the data the kept rows were rendered from is gone.
    vl.updateItemCount(rig.state, 990);
    try testing.expectEqual(@as(usize, 0), rig.bound());
    rig.frames(3);
    try testing.expect(rig.rows[5] == null and rig.rows[7] == null);
    try testing.expectEqual(@as(usize, 0), rig.keptCount());
    for (rig.state.pool_bindings) |b| if (b) |idx| try testing.expect(idx < 990);
    try rig.expectIdleSlotsClean();

    // Shrinking below a kept row's index while it is kept.
    rig.scrollTo(0);
    cx.setFocus(rig.inputs[8].?);
    rig.frames(1);
    rig.scrollTo(rig.state.offsetOf(400));
    try testing.expect(rig.keptIndex(8));
    vl.updateItemCount(rig.state, 6);
    rig.frames(3);
    for (rig.state.pool_bindings) |b| if (b) |idx| try testing.expect(idx < 6);
    try testing.expect(rig.rows[8] == null);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: measure_items, a kept row that changes height updates the ledger and the reader stays put" {
    var rig: KeepRig = undefined;
    try rig.init(.{ .measured = true, .observe_item_resize = true });
    defer rig.deinit();
    const cx = rig.cx;
    const st = rig.state;
    cx.setFocus(rig.inputs[5].?);
    rig.frames(2);
    rig.scrollStepwise(9000, 400);
    try testing.expect(rig.keptIndex(5));
    // Measured while it was shown.
    try testing.expectApproxEqAbs(rig.body_h[5], st.measured.?.sizeOf(5), 0.01);
    const range = st.visibleRange();
    const reader = range.start + st.props.overscan + 1;
    const top_before = rig.slotOf(reader).?.globalRect().y;

    // The kept row grows by 30 px above the reader.
    const body = rig.bodies[5].?;
    body.style.height = .{ .px = rig.body_h[5] + 30 };
    body.markLayoutDirty();
    rig.frames(4);
    try testing.expectApproxEqAbs(rig.body_h[5] + 30, st.measured.?.sizeOf(5), 0.01);
    try testing.expectApproxEqAbs(top_before, rig.slotOf(reader).?.globalRect().y, 0.5);
    // Still at its (new) data position, still the same node.
    try testing.expect(rig.keptIndex(5));
    try testing.expectApproxEqAbs(st.offsetOf(5), rig.rowContentY(5).?, 0.01);
    try testing.expect(cx.isFocused(rig.inputs[5].?));

    rig.scrollStepwise(0, 400);
    try testing.expectEqual(@as(usize, 1), rig.slotsBoundTo(5));
    try testing.expectApproxEqAbs(st.offsetOf(5), rig.rowContentY(5).?, 0.01);
    try rig.expectIdleSlotsClean();
}

test "VirtualList kept rows: pool accounting stays consistent (growth bounded, slots reused)" {
    var rig: KeepRig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const cx = rig.cx;
    cx.setFocus(rig.inputs[5].?);
    rig.frames(1);
    var peak_pool: usize = 0;
    var peak_bound: usize = 0;
    for (0..3) |_| {
        var y: f32 = 0;
        while (y < 20000) : (y += 400) {
            scroll_area.setScrollY(rig.state.scroll_state, rig.state.content_node, y);
            rig.frames(1);
            peak_pool = @max(peak_pool, rig.state.pool_size);
            peak_bound = @max(peak_bound, rig.bound());
        }
        rig.scrollTo(0);
    }
    // 20 shown rows (10 + 2 x overscan 5) + 3 kept.
    try testing.expect(peak_bound <= 23);
    try testing.expect(peak_pool <= 25);
    try testing.expect(cx.isFocused(rig.inputs[5].?));
    try rig.expectIdleSlotsClean();
}

// -- Review follow-ups --

test "VirtualList kept rows: a kept row with wrapping text keeps its height and the ledger is not rewritten" {
    for ([_]bool{ false, true }) |observe| {
        var rig: KeepRig = undefined;
        try rig.init(.{ .measured = true, .wrap_text = true, .observe_item_resize = observe });
        defer rig.deinit();
        const st = rig.state;
        rig.frames(4);
        const slot_in = rig.slotOf(5) orelse return error.RowNotRendered;
        const h_in = slot_in.globalRect().h;
        const w_in = slot_in.globalRect().w;
        // The paragraph wraps: taller than the Input line alone.
        try testing.expect(h_in > 60);
        try testing.expectApproxEqAbs(h_in, st.itemHeight(5), 0.01);
        rig.cx.setFocus(rig.inputs[5].?);
        rig.frames(1);

        rig.scrollStepwise(st.offsetOf(300), 400);
        try testing.expect(rig.keptIndex(5));
        const kept = rig.slotOf(5).?.globalRect();
        try testing.expectApproxEqAbs(w_in, kept.w, 0.01);
        try testing.expectApproxEqAbs(h_in, kept.h, 0.01);
        try testing.expectApproxEqAbs(h_in, st.itemHeight(5), 0.01);
        // Kept for a while: still the same.
        rig.frames(6);
        try testing.expectApproxEqAbs(h_in, rig.slotOf(5).?.globalRect().h, 0.01);
        try testing.expectApproxEqAbs(h_in, st.itemHeight(5), 0.01);

        rig.scrollStepwise(0, 400);
        try testing.expect(!rig.keptIndex(5));
        try testing.expectApproxEqAbs(h_in, rig.slotOf(5).?.globalRect().h, 0.01);
        try testing.expectApproxEqAbs(h_in, st.itemHeight(5), 0.01);
    }
}
