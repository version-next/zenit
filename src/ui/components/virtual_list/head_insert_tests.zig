//! VirtualList data changes above the reader: with `item_key_fn`, `updateItemCount` finds the rows
//! that were at the top of the viewport again (by key, near their old index) and moves the scroll
//! offset so they stay where they were on screen. Without keys an index is not an identity, and at
//! the very top the list keeps following its head: nothing is compensated there.

const std = @import("std");
const testing = std.testing;
const core = @import("core").ui_core;
const reactive = @import("core").internal.reactive;
const scroll_area = @import("../scroll_area/mod.zig");
const popover_mod = @import("../popover/mod.zig");
const vl = @import("mod.zig");

const Cx = core.Cx;
const Node = core.Node;
const box = core.box;
const Scope = reactive.Scope;
const VirtualListState = vl.VirtualListState;

const Rig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,
    owner: ?scroll_area.ScrollAreaResult = null,
    keys: std.ArrayList(vl.ItemKey) = .empty,
    measured: bool,
    key_calls: usize = 0,
    /// Extra height of the row with this key (a row whose content grows on its own).
    grow_key: ?vl.ItemKey = null,
    grow_by: f32 = 0,
    /// Embedded only: an open click Popover (scroll-dismissed) anchored in a footer after the list.
    footer_open: ?*core.Signal(bool) = null,

    const fixed_h: f32 = 28;
    const view_h: f32 = 400;
    const header_h: f32 = 60;

    const Options = struct { count: usize = 1000, measured: bool = false, keyed: bool = true, embedded: bool = false, observe_item_resize: bool = false, footer_popover: bool = false };

    fn keyHeight(key: vl.ItemKey) f32 {
        return 20 + @as(f32, @floatFromInt(key % 4)) * 9;
    }

    fn rowHeight(rig: *const Rig, key: vl.ItemKey) f32 {
        const extra = if (rig.grow_key == key) rig.grow_by else 0;
        return keyHeight(key) + extra;
    }

    fn keyFn(index: usize, raw: ?*anyopaque) vl.ItemKey {
        const rig: *Rig = @ptrCast(@alignCast(raw.?));
        rig.key_calls += 1;
        return rig.keys.items[index];
    }

    fn render(node: *Node, index: usize, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *Rig = @ptrCast(@alignCast(raw.?));
        const h = if (rig.measured) rig.rowHeight(rig.keys.items[index]) else fixed_h;
        const child = box(cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = h }, .flex_shrink = 0 }, .{}) catch {
            _ = vl.markPoolNodeRenderIncomplete(node);
            return;
        };
        node.appendChild(cx.allocator, child) catch {
            cx.freeNode(child);
            _ = vl.markPoolNodeRenderIncomplete(node);
        };
    }

    fn init(rig: *Rig, opts: Options) !void {
        rig.* = .{ .cx = undefined, .scope = undefined, .state = undefined, .container = undefined, .measured = opts.measured };
        try rig.keys.ensureTotalCapacity(testing.allocator, opts.count + 64);
        errdefer rig.keys.deinit(testing.allocator);
        for (0..opts.count) |i| rig.keys.appendAssumeCapacity(@intCast(i));
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 600);
        try rig.cx.setTestFrameStep(16);
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 600 }, .direction = .column }, .{});
        rig.cx.root = root;
        const key_fn: ?*const fn (usize, ?*anyopaque) vl.ItemKey = if (opts.keyed) keyFn else null;
        var parent = root;
        if (opts.embedded) {
            const owner = try scroll_area.ScrollArea(.{ .width = 300, .height = view_h, .rubber_band_y = false }).mount(rig.scope, rig.cx);
            try root.appendChild(testing.allocator, owner.container);
            const header = try box(rig.cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = header_h }, .flex_shrink = 0 }, .{});
            try owner.content.appendChild(testing.allocator, header);
            rig.owner = owner;
            parent = owner.content;
        }
        const result = if (opts.measured)
            try vl.VirtualList(.{ .item_count = opts.count, .measure_items = true, .estimate_item_height = 30, .observe_item_resize = opts.observe_item_resize, .width = 300, .height = view_h, .overscan = 2, .item_key_fn = key_fn, .item_key_context = rig, .scroll_owner = rig.owner }).mountWithContext(rig.scope, rig.cx, rig, null, render)
        else
            try vl.VirtualList(.{ .item_count = opts.count, .item_height = fixed_h, .width = 300, .height = view_h, .overscan = 2, .item_key_fn = key_fn, .item_key_context = rig, .scroll_owner = rig.owner }).mountWithContext(rig.scope, rig.cx, rig, null, render);
        try parent.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        if (opts.footer_popover) {
            const footer = try box(rig.cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = 80 }, .flex_shrink = 0 }, .{});
            try parent.appendChild(testing.allocator, footer);
            const pop = try popover_mod.Popover(.{ .trigger = .click, .enter_transition = .none, .exit_transition = .none }).mount(rig.scope, rig.cx);
            try footer.appendChild(testing.allocator, pop.wrapper);
            try pop.trigger.appendChild(testing.allocator, try box(rig.cx, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } }, .{}));
            try pop.content.appendChild(testing.allocator, try box(rig.cx, .{ .width = .{ .px = 60 }, .height = .{ .px = 30 } }, .{}));
            rig.footer_open = pop.open;
        }
        rig.frames(6);
    }

    fn deinit(rig: *Rig) void {
        rig.scope.dispose();
        rig.cx.deinit();
        rig.keys.deinit(testing.allocator);
    }

    fn frames(rig: *Rig, n: usize) void {
        for (0..n) |_| {
            rig.cx.advanceFrameClock();
            rig.cx.requestRedraw();
            rig.cx.layout();
            _ = rig.cx.render();
        }
    }

    fn scrollTo(rig: *Rig, y: f32) void {
        if (rig.owner) |o| scroll_area.setScrollY(o.state, o.content, y) else scroll_area.setScrollY(rig.state.scroll_state, rig.state.content_node, y);
        rig.frames(10);
    }

    fn scrollY(rig: *Rig) f32 {
        return if (rig.owner) |o| o.state.scroll_y else rig.state.scroll_state.scroll_y;
    }

    fn viewportTop(rig: *Rig) f32 {
        if (rig.owner) |o| {
            const viewport = o.content.parent orelse o.container;
            return viewport.globalRect().y + viewport.style.contentInsets().top;
        }
        const viewport = rig.state.content_node.parent orelse rig.state.container_node;
        return viewport.globalRect().y + viewport.style.contentInsets().top;
    }

    fn slotOf(rig: *Rig, index: usize) ?*Node {
        for (rig.state.pool_bindings, rig.state.pool_nodes) |b, node| if (b == index) return node;
        return null;
    }

    /// Screen y (relative to the viewport top) of the row with `key` (painted geometry).
    fn keyTop(rig: *Rig, key: vl.ItemKey) ?f32 {
        for (rig.state.pool_bindings, rig.state.pool_nodes) |b, node| {
            const idx = b orelse continue;
            if (rig.keys.items[idx] != key) continue;
            const r = node.globalRect();
            if (!(r.h > 0)) return null;
            return r.y - rig.viewportTop();
        }
        return null;
    }

    /// Key of the first row whose bottom is below the viewport top.
    fn firstVisibleKey(rig: *Rig) ?vl.ItemKey {
        const top = rig.viewportTop();
        var best: ?struct { key: vl.ItemKey, y: f32 } = null;
        for (rig.state.pool_bindings, rig.state.pool_nodes) |b, node| {
            const idx = b orelse continue;
            const r = node.globalRect();
            if (!(r.h > 0) or r.y + r.h <= top + 0.5) continue;
            if (best == null or r.y < best.?.y) best = .{ .key = rig.keys.items[idx], .y = r.y };
        }
        return if (best) |b| b.key else null;
    }

    fn insertHead(rig: *Rig, n: usize, base: vl.ItemKey) !void {
        var buf: [64]vl.ItemKey = undefined;
        for (buf[0..n], 0..) |*k, i| k.* = base + i;
        try rig.keys.insertSlice(testing.allocator, 0, buf[0..n]);
    }

    fn update(rig: *Rig) void {
        vl.updateItemCount(rig.state, rig.keys.items.len);
    }
};

/// Scroll to `y`, insert / delete with `edit`, settle 12 frames: screen drift of the first visible
/// row (by key).
fn driftAfter(rig: *Rig, y: f32, edit: *const fn (*Rig) anyerror!void) !f32 {
    rig.scrollTo(y);
    const key = rig.firstVisibleKey() orelse return error.NothingVisible;
    const before = rig.keyTop(key).?;
    try edit(rig);
    rig.update();
    rig.frames(12);
    const after = rig.keyTop(key) orelse return error.AnchorNotShown;
    return after - before;
}

fn insert10(rig: *Rig) anyerror!void {
    try rig.insertHead(10, 1_000_000);
}

test "VirtualList head insert: fixed rows, the first visible row stays where it was" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const scroll0 = blk: {
        rig.scrollTo(14000);
        break :blk rig.scrollY();
    };
    const drift = try driftAfter(&rig, 14000, insert10);
    try testing.expect(@abs(drift) <= 0.5);
    try testing.expectApproxEqAbs(scroll0 + 10 * Rig.fixed_h, rig.scrollY(), 0.5);
}

test "VirtualList head insert: measured rows, the first visible row stays where it was" {
    var rig: Rig = undefined;
    try rig.init(.{ .measured = true });
    defer rig.deinit();
    const drift = try driftAfter(&rig, 12000, insert10);
    try testing.expect(@abs(drift) <= 0.5);
}

test "VirtualList head insert: without item_key_fn nothing is compensated (an index is not an identity)" {
    var rig: Rig = undefined;
    try rig.init(.{ .keyed = false });
    defer rig.deinit();
    rig.scrollTo(14000);
    const scroll0 = rig.scrollY();
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(6);
    try testing.expectEqual(scroll0, rig.scrollY());
}

test "VirtualList head insert: at the very top the list keeps following its head" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    try testing.expectEqual(@as(f32, 0), rig.scrollY());
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(6);
    try testing.expectEqual(@as(f32, 0), rig.scrollY());
    // The new head is what is shown at the top.
    try testing.expectApproxEqAbs(@as(f32, 0), rig.keyTop(1_000_000).?, 0.5);
}

fn deleteAnchorAndBefore(rig: *Rig) anyerror!void {
    // Delete the first visible row and the 5 rows before it.
    const key = rig.firstVisibleKey().?;
    const idx = std.mem.indexOfScalar(vl.ItemKey, rig.keys.items, key).?;
    rig.keys.replaceRangeAssumeCapacity(idx - 5, 6, &.{});
}

test "VirtualList head insert: the anchor row deleted, the next visible row keeps its place" {
    for ([_]bool{ false, true }) |measured| {
        var rig: Rig = undefined;
        try rig.init(.{ .measured = measured });
        defer rig.deinit();
        rig.scrollTo(if (measured) 12000 else 14000);
        // Leave the first row partly scrolled off so the second visible row is a distinct anchor.
        rig.scrollTo(rig.scrollY() + 7);
        const first = rig.firstVisibleKey().?;
        const first_idx = std.mem.indexOfScalar(vl.ItemKey, rig.keys.items, first).?;
        const next = rig.keys.items[first_idx + 1];
        const before = rig.keyTop(next).?;
        try deleteAnchorAndBefore(&rig);
        rig.update();
        rig.frames(12);
        const after = rig.keyTop(next) orelse return error.AnchorNotShown;
        try testing.expect(@abs(after - before) <= 0.5);
    }
}

fn insertHeadAndTail(rig: *Rig) anyerror!void {
    try rig.insertHead(7, 2_000_000);
    for (0..9) |i| try rig.keys.append(testing.allocator, 3_000_000 + i);
}

fn deleteHead(rig: *Rig) anyerror!void {
    rig.keys.replaceRangeAssumeCapacity(0, 13, &.{});
}

test "VirtualList head insert: head and tail inserted at once, head deleted" {
    for ([_]bool{ false, true }) |measured| {
        var rig: Rig = undefined;
        try rig.init(.{ .measured = measured });
        defer rig.deinit();
        const y: f32 = if (measured) 12000 else 14000;
        try testing.expect(@abs(try driftAfter(&rig, y, insertHeadAndTail)) <= 0.5);
        try testing.expect(@abs(try driftAfter(&rig, y - 3000, deleteHead)) <= 0.5);
    }
}

test "VirtualList head insert: embedded (scroll_owner), the owner moves and the row stays" {
    for ([_]bool{ false, true }) |measured| {
        var rig: Rig = undefined;
        try rig.init(.{ .measured = measured, .embedded = true });
        defer rig.deinit();
        const y: f32 = if (measured) 12000 else 14000;
        const drift = try driftAfter(&rig, y, insert10);
        try testing.expect(@abs(drift) <= 0.5);
        try testing.expect(@abs(try driftAfter(&rig, y - 3000, deleteHead)) <= 0.5);
    }
}

test "VirtualList head insert: embedded at the list's top (header visible) is not compensated" {
    var rig: Rig = undefined;
    try rig.init(.{ .embedded = true });
    defer rig.deinit();
    rig.scrollTo(20); // header partly visible, the list starts below the viewport top
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(6);
    try testing.expectEqual(@as(f32, 20), rig.scrollY());
}

test "VirtualList head insert: during a scrollbar drag the row stays and the drag continues without a jump" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const st = rig.state;
    rig.scrollTo(14000);
    const ectx: *scroll_area.ScrollEventCtx = @ptrCast(@alignCast(rig.container.behavior.events.event_context.?));
    const sb = ectx.scrollbar.?;
    const sb_ctx = sb.behavior.events.event_context;
    const x = sb.globalRect().x + 2;
    var mouse_y: f32 = st.scroll_state.scrollbarY() + 5;
    _ = scroll_area.scrollbarEventHandler(.{ .mouse_down = .{ .x = x, .y = mouse_y, .button = .left, .modifiers = .{} } }, sb_ctx);
    mouse_y += 3;
    _ = scroll_area.scrollbarEventHandler(.{ .mouse_move = .{ .x = x, .y = mouse_y } }, sb_ctx);
    rig.frames(3);
    try testing.expect(st.scroll_state.scrollbar_dragging);
    const key = rig.firstVisibleKey().?;
    const before = rig.keyTop(key).?;
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(3);
    try testing.expect(@abs(rig.keyTop(key).? - before) <= 0.5);
    // The pointer has not moved: a move event at the same place changes nothing.
    try testing.expect(st.scroll_state.scrollbar_dragging);
    const settled = rig.scrollY();
    _ = scroll_area.scrollbarEventHandler(.{ .mouse_move = .{ .x = x, .y = mouse_y } }, sb_ctx);
    try testing.expectApproxEqAbs(settled, rig.scrollY(), 0.5);
    // And dragging on still scrolls.
    _ = scroll_area.scrollbarEventHandler(.{ .mouse_move = .{ .x = x, .y = mouse_y + 10 } }, sb_ctx);
    try testing.expect(rig.scrollY() > settled + 1);
    _ = scroll_area.scrollbarEventHandler(.{ .mouse_up = .{ .x = x, .y = mouse_y + 10, .button = .left, .modifiers = .{} } }, sb_ctx);
}

test "VirtualList head insert: during momentum the row stays and momentum keeps scrolling" {
    var rig: Rig = undefined;
    try rig.init(.{ .measured = true });
    defer rig.deinit();
    const st = rig.state;
    rig.scrollTo(12000);
    const ctx = rig.container.behavior.events.event_context;
    const ev = core.Event{ .scroll = .{ .x = 100, .y = 100, .dx = 0, .dy = -12, .momentum = .began } };
    _ = scroll_area.scrollEventHandler(ev, ctx);
    rig.frames(2);
    try testing.expect(st.scroll_state.momentum_active);
    const key = rig.firstVisibleKey().?;
    const before = rig.keyTop(key).?;
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(2);
    try testing.expect(@abs(rig.keyTop(key).? - before) <= 0.5);
    try testing.expect(st.scroll_state.momentum_active);
    const y0 = rig.scrollY();
    _ = scroll_area.scrollEventHandler(core.Event{ .scroll = .{ .x = 100, .y = 100, .dx = 0, .dy = -12, .momentum = .changed } }, ctx);
    try testing.expect(@abs(rig.scrollY() - y0) > 1);
}

test "VirtualList head insert: the key lookup is local, not a scan of the data" {
    var rig: Rig = undefined;
    try rig.init(.{ .count = 100_000 });
    defer rig.deinit();
    rig.scrollTo(1_000_000);
    rig.key_calls = 0;
    try rig.insertHead(10, 1_000_000_000);
    rig.update();
    // A head shift is found at the first probe of each candidate.
    try testing.expect(rig.key_calls <= 16);
    rig.frames(4);

    // Every key replaced: no candidate is found, the search stops at its bound.
    for (rig.keys.items, 0..) |*k, i| k.* = 5_000_000_000 + i;
    const before = rig.scrollY();
    rig.key_calls = 0;
    rig.update();
    try testing.expect(rig.key_calls <= vl.max_anchor_probes);
    try testing.expectEqual(before, rig.scrollY());
}

// -- Review follow-ups --

test "VirtualList head insert: two updateItemCount calls with no pass between both compensate" {
    for ([_]bool{ false, true }) |embedded| for ([_]bool{ false, true }) |measured| {
        var rig: Rig = undefined;
        try rig.init(.{ .measured = measured, .embedded = embedded });
        defer rig.deinit();
        rig.scrollTo(if (measured) 12000 else 14000);
        const key = rig.firstVisibleKey().?;
        const before = rig.keyTop(key).?;
        try rig.insertHead(10, 1_000_000);
        rig.update();
        try rig.insertHead(7, 2_000_000);
        rig.update();
        rig.frames(12);
        const after = rig.keyTop(key) orelse return error.AnchorNotShown;
        try testing.expect(@abs(after - before) <= 0.5);
        try testing.expectEqual(vl.AnchorResult.kept, rig.state.last_anchor);
    };
}

test "VirtualList head insert: a head insert beyond the search radius plus a tail delete is still found" {
    var rig: Rig = undefined;
    try rig.init(.{ .count = 3000 });
    defer rig.deinit();
    rig.scrollTo(40000);
    const key = rig.firstVisibleKey().?;
    const before = rig.keyTop(key).?;
    // 600 rows at the head (more than the 512-row radius around the old index) and 5 off the
    // tail: the anchor sits 5 rows from the shifted index, 600 from the old one.
    var head: [600]vl.ItemKey = undefined;
    for (&head, 0..) |*k, i| k.* = 7_000_000 + i;
    try rig.keys.insertSlice(testing.allocator, 0, &head);
    rig.keys.shrinkRetainingCapacity(rig.keys.items.len - 5);
    rig.update();
    rig.frames(12);
    const after = rig.keyTop(key) orelse return error.AnchorNotShown;
    try testing.expect(@abs(after - before) <= 0.5);
    try testing.expectEqual(vl.AnchorResult.kept, rig.state.last_anchor);
}

test "VirtualList head insert: an anchor that cannot be found is reported, not silent" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    rig.scrollTo(14000);
    for (rig.keys.items, 0..) |*k, i| k.* = 9_000_000 + i;
    rig.update();
    try testing.expectEqual(vl.AnchorResult.lost, rig.state.last_anchor);
    // Without keys or at the top there was nothing to keep.
    rig.scrollTo(0);
    try rig.insertHead(3, 1_000_000);
    rig.update();
    try testing.expectEqual(vl.AnchorResult.none, rig.state.last_anchor);
}

test "VirtualList head insert: the fallback rows follow a height change of the first visible row" {
    var rig: Rig = undefined;
    try rig.init(.{ .measured = true, .observe_item_resize = true });
    defer rig.deinit();
    const st = rig.state;
    // Measure the rows above too (scroll up and back): only the noted rows decide below.
    rig.scrollTo(11400);
    rig.scrollTo(12000);
    // First row partly scrolled off so the next one is a separate fallback candidate.
    rig.scrollTo(rig.scrollY() + 3);
    const first = rig.firstVisibleKey().?;
    const first_idx = std.mem.indexOfScalar(vl.ItemKey, rig.keys.items, first).?;
    const next = rig.keys.items[first_idx + 1];
    const h0 = st.itemHeight(first_idx);
    // The first visible row grows on its own; its top stays where it is.
    rig.grow_key = first;
    rig.grow_by = 9;
    const body = rig.slotOf(first_idx).?.children.items[0];
    body.style.height = .{ .px = rig.rowHeight(first) };
    body.markLayoutDirty();
    rig.frames(8);
    try testing.expectApproxEqAbs(h0 + 9, st.itemHeight(first_idx), 0.01);
    try testing.expectEqual(first, rig.firstVisibleKey().?);
    const before = rig.keyTop(next).?;
    // The first row goes away: the next noted row decides.
    rig.keys.replaceRangeAssumeCapacity(first_idx - 3, 4, &.{});
    rig.update();
    rig.frames(12);
    const after = rig.keyTop(next) orelse return error.AnchorNotShown;
    try testing.expect(@abs(after - before) <= 0.5);
}

test "VirtualList head insert: embedded, an open popover in the owner content outside the list stays open" {
    var rig: Rig = undefined;
    try rig.init(.{ .embedded = true, .footer_popover = true });
    defer rig.deinit();
    const o = rig.owner.?;
    // Scrolled to the end: the end of the list and the footer are on screen.
    rig.scrollTo(1.0e9);
    const open = rig.footer_open.?;
    open.set(true);
    rig.frames(6);
    try testing.expect(open.get());
    const y0 = o.state.scroll_y;
    try rig.insertHead(10, 1_000_000);
    rig.update();
    rig.frames(6);
    // Compensated (the footer did not move on screen)...
    try testing.expectApproxEqAbs(y0 + 10 * Rig.fixed_h, o.state.scroll_y, 0.5);
    // ...and that is not a scroll that dismisses the popover.
    try testing.expect(open.get());
    // A real scroll still does.
    rig.scrollTo(o.state.scroll_y - 50);
    try testing.expect(!open.get());
}
