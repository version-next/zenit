//! VirtualList aligned programmatic scrolling in `measure_items` mode: `scrollIndexIntoView` /
//! `scrollToIndex` / `scrollToEnd` pin their target (row + alignment) and keep correcting the
//! offset as the rows around it are measured, until everything shown is measured and the target
//! holds (or a pass cap is reached). Any scroll from elsewhere, a new programmatic scroll or a data
//! change releases the pin.

const std = @import("std");
const testing = std.testing;
const core = @import("core").ui_core;
const reactive = @import("core").internal.reactive;
const scroll_area = @import("../scroll_area/mod.zig");
const vl = @import("mod.zig");

const Cx = core.Cx;
const Node = core.Node;
const box = core.box;
const Scope = reactive.Scope;
const VirtualListState = vl.VirtualListState;
const Align = scroll_area.ScrollAlign;

const Rig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,
    measured: bool,
    /// Extra height per row index (tests that make a row change height on its own).
    bump_index: usize = std.math.maxInt(usize),
    bump: f32 = 0,
    bodies: [8]?*Node = @splat(null),

    const fixed_h: f32 = 28;
    const view_h: f32 = 400;

    fn rowHeight(rig: *const Rig, index: usize) f32 {
        const base = 20 + @as(f32, @floatFromInt(index % 4)) * 9;
        return if (index == rig.bump_index) base + rig.bump else base;
    }

    fn render(node: *Node, index: usize, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *Rig = @ptrCast(@alignCast(raw.?));
        const h = if (rig.measured) rig.rowHeight(index) else fixed_h;
        const child = box(cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = h }, .flex_shrink = 0 }, .{}) catch {
            _ = vl.markPoolNodeRenderIncomplete(node);
            return;
        };
        node.appendChild(cx.allocator, child) catch {
            cx.freeNode(child);
            _ = vl.markPoolNodeRenderIncomplete(node);
            return;
        };
        if (index == rig.bump_index) rig.bodies[0] = child;
    }

    const Options = struct {
        count: usize = 1000,
        measured: bool = true,
        observe_item_resize: bool = false,
        bump_index: usize = std.math.maxInt(usize),
        /// null: the list takes its height from the root (500 px column), unknown until layout.
        height: ?f32 = view_h,
        /// Frames run before `init` returns (0: nothing laid out yet).
        settle_frames: usize = 6,
    };

    fn init(rig: *Rig, opts: Options) !void {
        rig.* = .{ .cx = undefined, .scope = undefined, .state = undefined, .container = undefined, .measured = opts.measured, .bump_index = opts.bump_index };
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 500);
        try rig.cx.setTestFrameStep(16);
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 500 }, .direction = .column }, .{});
        rig.cx.root = root;
        const result = if (opts.measured)
            try vl.VirtualList(.{ .item_count = opts.count, .measure_items = true, .estimate_item_height = 30, .observe_item_resize = opts.observe_item_resize, .width = 300, .height = opts.height, .overscan = 2 }).mountWithContext(rig.scope, rig.cx, rig, null, render)
        else
            try vl.VirtualList(.{ .item_count = opts.count, .item_height = fixed_h, .width = 300, .height = opts.height, .overscan = 2 }).mountWithContext(rig.scope, rig.cx, rig, null, render);
        try root.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        rig.frames(opts.settle_frames);
    }

    fn deinit(rig: *Rig) void {
        rig.scope.dispose();
        rig.cx.deinit();
    }

    fn frame(rig: *Rig) void {
        rig.cx.advanceFrameClock();
        rig.cx.requestRedraw();
        rig.cx.layout();
        _ = rig.cx.render();
    }

    fn frames(rig: *Rig, n: usize) void {
        for (0..n) |_| rig.frame();
    }

    fn viewportTop(rig: *Rig) f32 {
        const viewport = rig.state.content_node.parent orelse rig.state.container_node;
        return viewport.globalRect().y + viewport.style.contentInsets().top;
    }

    /// Painted alignment error of row `index` (null: not bound).
    fn alignError(rig: *Rig, index: usize, alignment: Align) ?f32 {
        for (rig.state.pool_bindings, rig.state.pool_nodes) |b, node| {
            if (b != index) continue;
            const r = node.globalRect();
            if (!(r.h > 0)) return null;
            const top = r.y - rig.viewportTop();
            const vh = rig.state.scroll_state.viewport_height;
            return switch (alignment) {
                .start => top,
                .end, .nearest => top + r.h - vh,
                .center => top + r.h / 2 - vh / 2,
            };
        }
        return null;
    }

    /// Frames until the error is < 0.5 px and stays so for 3 more frames (null: not within `cap`).
    fn framesToAlign(rig: *Rig, index: usize, alignment: Align, cap: usize) ?usize {
        var f: usize = 1;
        while (f <= cap) : (f += 1) {
            rig.frame();
            const err = rig.alignError(index, alignment) orelse continue;
            if (@abs(err) >= 0.5) continue;
            for (0..3) |_| {
                rig.frame();
                const again = rig.alignError(index, alignment) orelse return null;
                if (@abs(again) >= 0.5) return null;
            }
            return f;
        }
        return null;
    }

    fn endGap(rig: *Rig) ?f32 {
        const last = rig.state.item_count - 1;
        const err = rig.alignError(last, .end) orelse return null;
        return -err;
    }
};

test "VirtualList aligned scroll: measured .center / .end / .nearest / .start reach the row in one call" {
    inline for (.{ Align.center, Align.end, Align.nearest, Align.start }) |alignment| {
        var rig: Rig = undefined;
        try rig.init(.{});
        defer rig.deinit();
        vl.scrollIndexIntoView(rig.state, 800, alignment);
        const f = rig.framesToAlign(800, alignment, 12) orelse return error.NotAligned;
        // .start keeps its two-frame convergence; the others are bounded by the pin cap.
        if (alignment == .start) try testing.expect(f <= 2) else try testing.expect(f <= vl.max_pin_passes);
        try testing.expect(rig.state.scroll_pin == null);
    }
}

test "VirtualList aligned scroll: scrollToIndex keeps its frames; scrollToEnd reaches the end in one call" {
    {
        var rig: Rig = undefined;
        try rig.init(.{});
        defer rig.deinit();
        vl.scrollToIndex(rig.state, 800);
        try testing.expect((rig.framesToAlign(800, .start, 12) orelse 99) <= 2);
    }
    for ([_]bool{ true, false }) |measured| {
        var rig: Rig = undefined;
        try rig.init(.{ .measured = measured });
        defer rig.deinit();
        vl.scrollToEnd(rig.state);
        try testing.expect(rig.framesToAlign(rig.state.item_count - 1, .end, 12) != null);
        try testing.expect(@abs(rig.endGap().?) < 0.5);
    }
}

test "VirtualList aligned scroll: fixed rows take no pin and land in the call itself" {
    var rig: Rig = undefined;
    try rig.init(.{ .measured = false });
    defer rig.deinit();
    vl.scrollIndexIntoView(rig.state, 800, .center);
    try testing.expect(rig.state.scroll_pin == null);
    const want = 800 * Rig.fixed_h + Rig.fixed_h / 2 - Rig.view_h / 2;
    try testing.expectEqual(want, rig.state.scroll_state.scroll_y);
    rig.frame();
    try testing.expect(@abs(rig.alignError(800, .center).?) < 0.5);
}

test "VirtualList aligned scroll: a wheel scroll releases the pin at once" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const st = rig.state;
    vl.scrollIndexIntoView(st, 800, .center);
    rig.frame();
    try testing.expect(st.scroll_pin != null);
    const ctx = rig.container.behavior.events.event_context;
    _ = scroll_area.scrollEventHandler(core.Event{ .scroll = .{ .x = 100, .y = 100, .dx = 0, .dy = -60 } }, ctx);
    const after_wheel = st.scroll_state.scroll_y;
    rig.frame();
    try testing.expect(st.scroll_pin == null);
    rig.frames(6);
    // Not pulled back to the target: only measurement compensation of rows above may move it.
    try testing.expect(@abs(st.scroll_state.scroll_y - after_wheel) < 60);
    const err = rig.alignError(800, .center) orelse 1000;
    try testing.expect(@abs(err) > 20);
}

test "VirtualList aligned scroll: a programmatic scroll from elsewhere releases the pin; a new one replaces it" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const st = rig.state;
    vl.scrollIndexIntoView(st, 800, .end);
    rig.frame();
    try testing.expect(st.scroll_pin != null);
    scroll_area.setScrollY(st.scroll_state, st.content_node, 5000);
    rig.frame();
    try testing.expect(st.scroll_pin == null);

    vl.scrollIndexIntoView(st, 800, .end);
    rig.frame();
    vl.scrollIndexIntoView(st, 300, .center);
    try testing.expectEqual(@as(usize, 300), st.scroll_pin.?.index);
    try testing.expect(rig.framesToAlign(300, .center, 12) != null);
}

test "VirtualList aligned scroll: a data change releases the pin" {
    var rig: Rig = undefined;
    try rig.init(.{});
    defer rig.deinit();
    const st = rig.state;
    vl.scrollIndexIntoView(st, 800, .center);
    rig.frame();
    try testing.expect(st.scroll_pin != null);
    vl.updateItemCount(st, 500);
    try testing.expect(st.scroll_pin == null);
    rig.frames(4);
    try testing.expect(st.scroll_pin == null);
}

test "VirtualList aligned scroll: a target that never settles is released after max_pin_passes" {
    var rig: Rig = undefined;
    try rig.init(.{ .observe_item_resize = true, .bump_index = 800 });
    defer rig.deinit();
    const st = rig.state;
    vl.scrollIndexIntoView(st, 800, .center);
    var passes: usize = 0;
    while (st.scroll_pin != null and passes < 3 * vl.max_pin_passes) : (passes += 1) {
        // The target row changes height every frame (content that keeps re-wrapping).
        if (rig.bodies[0]) |b| {
            rig.bump = if (rig.bump == 0) 40 else 0;
            b.style.height = .{ .px = rig.rowHeight(800) };
            b.markLayoutDirty();
        }
        rig.frame();
    }
    try testing.expect(st.scroll_pin == null);
    try testing.expect(passes <= vl.max_pin_passes + 1);
}

// -- Review follow-ups --

test "VirtualList aligned scroll: scrollToEnd / .center right after mount (no layout yet) still land" {
    for ([_]?f32{ null, Rig.view_h }) |height| {
        {
            var rig: Rig = undefined;
            try rig.init(.{ .height = height, .settle_frames = 0 });
            defer rig.deinit();
            if (height == null) try testing.expectEqual(@as(f32, 0), rig.state.scroll_state.viewport_height);
            vl.scrollToEnd(rig.state);
            rig.frames(12);
            try testing.expect(rig.state.scroll_pin == null);
            const gap = rig.endGap() orelse return error.LastRowNotShown;
            try testing.expect(@abs(gap) <= 0.5);
        }
        {
            var rig: Rig = undefined;
            try rig.init(.{ .height = height, .settle_frames = 0 });
            defer rig.deinit();
            vl.scrollIndexIntoView(rig.state, 800, .center);
            rig.frames(12);
            const err = rig.alignError(800, .center) orelse return error.TargetNotShown;
            try testing.expect(@abs(err) <= 0.5);
        }
    }
}

test "VirtualList aligned scroll: the viewport resized while the end is pinned still ends at the end" {
    var rig: Rig = undefined;
    try rig.init(.{ .height = null });
    defer rig.deinit();
    vl.scrollToEnd(rig.state);
    rig.frame();
    // The window shrinks before the pin settled.
    const root = rig.cx.root.?;
    root.style.height = .{ .px = 300 };
    root.markLayoutDirty();
    rig.frames(12);
    try testing.expectApproxEqAbs(@as(f32, 300), rig.state.scroll_state.viewport_height, 0.5);
    const gap = rig.endGap() orelse return error.LastRowNotShown;
    try testing.expect(@abs(gap) <= 0.5);
}

test "VirtualList aligned scroll: scrollToEnd while the list has no height yet lands once it gets one" {
    var rig: Rig = undefined;
    try rig.init(.{ .height = null });
    defer rig.deinit();
    const root = rig.cx.root.?;
    // Collapsed (a hidden panel): the call comes while the list has no height on screen.
    root.style.height = .{ .px = 0 };
    root.markLayoutDirty();
    rig.frames(3);
    try testing.expectEqual(@as(f32, 0), rig.container.globalRect().h);
    vl.scrollToEnd(rig.state);
    rig.frames(4);
    root.style.height = .{ .px = 500 };
    root.markLayoutDirty();
    rig.frames(12);
    const gap = rig.endGap() orelse return error.LastRowNotShown;
    try testing.expect(@abs(gap) <= 0.5);
}
