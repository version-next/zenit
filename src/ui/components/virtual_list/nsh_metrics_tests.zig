//! VirtualList baseline metrics for the planned NSH improvements (V1 keep-alive rows, V2 head
//! insertion anchoring, V3 aligned scrollToIndex / scroll-to-end).
//!
//! Every scenario prints `METRIC <name>=<value>` lines. Once an improvement has landed, its metrics
//! are also asserted (marked "(hard)"); the others assert nothing an improvement would change (the
//! only `try` failures there are fixture setup errors). Run:
//!
//!     zig build test-ui -Dtest-filter=vl_nsh_metrics
//!
//! One "frame" here is `advanceFrameClock + requestRedraw + layout + render` (the before_render
//! hook runs inside `render`). Row screen positions are read from the painted geometry
//! (`globalRect`, content translate included) relative to the list viewport's top; a row that is
//! not bound falls back to the ledger (`offsetOf - scroll_y`) and is flagged `*_bound=0`.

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

// ---------------------------------------------------------------------------------------------
// Shared helpers

fn metricI(comptime name: []const u8, value: anytype) void {
    std.debug.print("METRIC " ++ name ++ "={d}\n", .{value});
}

fn metricF(comptime name: []const u8, value: f32) void {
    std.debug.print("METRIC " ++ name ++ "={d:.2}\n", .{value});
}

fn frame(cx: *Cx) void {
    cx.advanceFrameClock();
    cx.requestRedraw();
    cx.layout();
    _ = cx.render();
}

fn frames(cx: *Cx, n: usize) void {
    for (0..n) |_| frame(cx);
}

fn slotOf(st: *const VirtualListState, index: usize) ?*Node {
    for (st.pool_bindings, st.pool_nodes) |binding, node| if (binding == index) return node;
    return null;
}

fn boundCount(st: *const VirtualListState) usize {
    var n: usize = 0;
    for (st.pool_bindings) |binding| n += @intFromBool(binding != null);
    return n;
}

/// Window y of the list viewport's top edge (content box) and its height.
fn viewportTop(st: *const VirtualListState) f32 {
    const viewport = st.content_node.parent orelse st.container_node;
    return viewport.globalRect().y + viewport.style.contentInsets().top;
}

const RowPos = struct { top: f32, h: f32, bound: bool };

/// Row `index` relative to the viewport top: painted rect when bound, ledger otherwise.
fn rowPos(st: *VirtualListState, index: usize) RowPos {
    if (slotOf(st, index)) |slot| {
        const r = slot.globalRect();
        if (r.h > 0) return .{ .top = r.y - viewportTop(st), .h = r.h, .bound = true };
    }
    return .{ .top = st.offsetOf(index) - st.scroll_state.scroll_y, .h = st.itemHeight(index), .bound = false };
}

/// Open, non-exiting, non-suspended overlay layers (safe: never touches a released node).
fn openLayers(cx: *Cx) usize {
    var n: usize = 0;
    for (cx.overlay_stack.layers.items) |*slot| {
        const layer = if (slot.*) |*l| l else continue;
        if (layer.suspended or layer.state == .exiting) continue;
        n += 1;
    }
    return n;
}

fn portalChildren(cx: *Cx) usize {
    const portal = cx.popover_portal_root orelse return 0;
    return portal.children.items.len;
}

// ---------------------------------------------------------------------------------------------
// V1: rows holding user state (focused Input + IME composition, an open Popover) scrolled out

const PopoverMode = enum { none, manual_no_scroll_dismiss, click_default };

const InputRig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,
    mode: PopoverMode,
    /// Rows rendered and not yet released (row scope cleanup).
    live: usize = 0,
    blur_within: usize = 0,
    /// Current incarnation of the tracked row (null while it is not rendered).
    tracked_input: ?*Node = null,
    tracked_row_id: u32 = 0,
    tracked_open: ?*core.Signal(bool) = null,

    const tracked_index: usize = 5;
    const row_h: f32 = 40;
    const view_h: f32 = 400;

    fn release(rig: *InputRig) void {
        rig.live -= 1;
    }

    fn releaseTracked(rig: *InputRig) void {
        rig.live -= 1;
        rig.tracked_input = null;
        rig.tracked_open = null;
    }

    fn onBlurWithin(raw: *anyopaque) void {
        const rig: *InputRig = @ptrCast(@alignCast(raw));
        rig.blur_within += 1;
    }

    fn renderRow(node: *Node, index: usize, list_scope: *Scope, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *InputRig = @ptrCast(@alignCast(raw.?));
        view.renderInto(list_scope, cx, node, row, rig, .{index}, "nsh metrics input row") catch {
            _ = vl.markPoolNodeRenderIncomplete(node);
        };
    }

    fn row(rig: *InputRig, i: usize, row_scope: *Scope, c: *Cx) !*Node {
        const n = try box(c, .{ .width = .{ .grow = .{} }, .height = .{ .px = row_h }, .flex_shrink = 0, .direction = .row }, .{});
        errdefer c.freeNode(n);
        const tracked = i == tracked_index;
        if (tracked) try row_scope.onCleanup(InputRig, rig, releaseTracked) else try row_scope.onCleanup(InputRig, rig, release);
        rig.live += 1;
        n.behavior.events.on_blur_within = .{ .callback = onBlurWithin, .context = rig };
        const im = try input_mod.Input(.{ .value = "row", .width = 160 }).mountResult(row_scope, c);
        n.appendChild(c.allocator, im.node) catch |err| {
            im.abandon(c);
            return err;
        };
        var open: ?*core.Signal(bool) = null;
        if (tracked and rig.mode != .none) {
            const pop = if (rig.mode == .manual_no_scroll_dismiss)
                try popover_mod.Popover(.{ .trigger = .manual, .close_on_anchor_scroll = false, .enter_transition = .none, .exit_transition = .none }).mount(row_scope, c)
            else
                try popover_mod.Popover(.{ .enter_transition = .none, .exit_transition = .none }).mount(row_scope, c);
            try n.appendChild(c.allocator, pop.wrapper);
            const body = try box(c, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 } }, .{});
            pop.content.appendChild(c.allocator, body) catch |err| {
                c.freeNode(body);
                return err;
            };
            open = pop.open;
        }
        if (tracked) {
            rig.tracked_input = im.input_container;
            rig.tracked_row_id = n.id;
            rig.tracked_open = open;
        }
        return n;
    }

    fn init(rig: *InputRig, count: usize, mode: PopoverMode) !void {
        rig.* = undefined;
        rig.live = 0;
        rig.blur_within = 0;
        rig.tracked_input = null;
        rig.tracked_row_id = 0;
        rig.tracked_open = null;
        rig.mode = mode;
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 500);
        try rig.cx.setTestFrameStep(16);
        rig.cx.caret_flip_host = true;
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 500 } }, .{});
        rig.cx.root = root;
        const result = try vl.VirtualList(.{ .item_count = count, .item_height = row_h, .width = 300, .height = view_h, .overscan = 5 }).mountScoped(rig.scope, rig.cx, rig, renderRow);
        try root.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        frames(rig.cx, 4);
    }

    fn deinit(rig: *InputRig) void {
        rig.scope.dispose();
        rig.cx.deinit();
    }

    const Peaks = struct { bound: usize = 0, live: usize = 0, pool: usize = 0 };

    /// Scroll in fixed steps (one frame per step) to `target`, then settle; tracks peaks.
    fn scrollStepwise(rig: *InputRig, target: f32, step: f32, peaks: *Peaks) void {
        const st = rig.state;
        var y = st.scroll_state.scroll_y;
        while (y != target) {
            y = if (target > y) @min(target, y + step) else @max(target, y - step);
            scroll_area.setScrollY(st.scroll_state, st.content_node, y);
            frame(rig.cx);
            peaks.bound = @max(peaks.bound, boundCount(st));
            peaks.live = @max(peaks.live, rig.live);
            peaks.pool = @max(peaks.pool, st.pool_size);
        }
        for (0..4) |_| {
            frame(rig.cx);
            peaks.bound = @max(peaks.bound, boundCount(st));
            peaks.live = @max(peaks.live, rig.live);
            peaks.pool = @max(peaks.pool, st.pool_size);
        }
    }

    fn trackedComposing(rig: *InputRig) bool {
        const input = rig.tracked_input orelse return false;
        const client = input.behavior.interaction.text_input_client orelse return false;
        const f = client.is_composing orelse return false;
        return f(client.context);
    }

    /// Whether the focused node (if any) is a text input with a composition in progress.
    fn anyComposing(rig: *InputRig) bool {
        const focused = rig.cx.focus_manager.current_focus orelse return false;
        const client = focused.behavior.interaction.text_input_client orelse return false;
        const f = client.is_composing orelse return false;
        return f(client.context);
    }
};

test "vl_nsh_metrics V1a: focused Input (with IME composition) scrolled out and back" {
    var rig: InputRig = undefined;
    try rig.init(1000, .none);
    defer rig.deinit();
    const cx = rig.cx;
    const st = rig.state;

    const input = rig.tracked_input orelse return error.TrackedRowNotRendered;
    const row_id_before = rig.tracked_row_id;
    cx.setFocus(input);
    if (!cx.isFocused(input)) return error.FocusNotTaken;
    cx.handleImePreedit("候", 3);
    frames(cx, 2);
    const composing_before = rig.trackedComposing();
    const slot = slotOf(st, InputRig.tracked_index) orelse return error.TrackedRowNotBound;
    metricI("V1a_ime_composing_before_scroll", @intFromBool(composing_before));
    metricI("V1a_isUserRelevant_slot_before_scroll", @intFromBool(cx.isUserRelevant(slot)));
    rig.blur_within = 0;

    var peaks: InputRig.Peaks = .{};
    rig.scrollStepwise(st.offsetOf(500), 400, &peaks);

    metricI("V1a_focus_present_after_scroll_out", @intFromBool(cx.focus_manager.current_focus != null));
    metricI("V1a_tracked_row_alive_after_scroll_out", @intFromBool(rig.tracked_input != null));
    metricI("V1a_ime_composing_after_scroll_out", @intFromBool(rig.anyComposing()));
    metricI("V1a_blur_events_on_scroll_out", rig.blur_within);
    metricI("V1a_peak_bound_slots", peaks.bound);
    metricI("V1a_peak_live_rows", peaks.live);
    metricI("V1a_peak_pool_size", peaks.pool);
    // V1 kept rows (hard): the focused row survives scrolling out.
    try testing.expect(composing_before);
    try testing.expect(cx.focus_manager.current_focus == input);
    try testing.expect(rig.tracked_input == input);
    try testing.expect(rig.anyComposing());
    try testing.expectEqual(@as(usize, 0), rig.blur_within);

    rig.scrollStepwise(0, 400, &peaks);
    const back = rig.tracked_input;
    metricI("V1a_focus_on_row_input_after_scroll_back", @intFromBool(back != null and cx.focus_manager.current_focus == back.?));
    metricI("V1a_row_identity_kept_after_scroll_back", @intFromBool(back != null and rig.tracked_row_id == row_id_before));
    metricI("V1a_ime_composing_after_scroll_back", @intFromBool(rig.trackedComposing()));
    metricI("V1a_blur_events_total", rig.blur_within);
    // ... and comes back as the same node, still focused and composing; the focused row and its
    // two neighbours are the only extra slots.
    try testing.expect(back == input);
    try testing.expect(cx.focus_manager.current_focus == input);
    try testing.expectEqual(row_id_before, rig.tracked_row_id);
    try testing.expect(rig.trackedComposing());
    try testing.expectEqual(@as(usize, 0), rig.blur_within);
    try testing.expect(peaks.bound <= 20 + 3);
    try testing.expect(peaks.live <= 20 + 3);
    try testing.expect(peaks.pool <= 22 + 3);
}

fn runPopoverScenario(comptime mode: PopoverMode, comptime label: []const u8) !void {
    var rig: InputRig = undefined;
    try rig.init(1000, mode);
    defer rig.deinit();
    const cx = rig.cx;
    const st = rig.state;

    const open = rig.tracked_open orelse return error.TrackedPopoverMissing;
    const layers_closed = openLayers(cx);
    open.set(true);
    frames(cx, 3);
    const slot = slotOf(st, InputRig.tracked_index) orelse return error.TrackedRowNotBound;
    metricI("V1b_" ++ label ++ "_open_layers_before_scroll", openLayers(cx) - layers_closed);
    metricI("V1b_" ++ label ++ "_isUserRelevant_slot_before_scroll", @intFromBool(cx.isUserRelevant(slot)));

    // A short scroll that keeps the row on screen: does the scroll alone close the panel?
    scroll_area.setScrollY(st.scroll_state, st.content_node, 20);
    frames(cx, 3);
    metricI("V1b_" ++ label ++ "_open_layers_after_small_scroll_row_visible", openLayers(cx) - layers_closed);

    var peaks: InputRig.Peaks = .{};
    rig.scrollStepwise(st.offsetOf(500), 400, &peaks);
    metricI("V1b_" ++ label ++ "_overlay_alive_after_scroll_out", @intFromBool(openLayers(cx) > layers_closed));
    metricI("V1b_" ++ label ++ "_portal_children_after_scroll_out", portalChildren(cx));
    metricI("V1b_" ++ label ++ "_tracked_row_alive_after_scroll_out", @intFromBool(rig.tracked_input != null));
    metricI("V1b_" ++ label ++ "_peak_bound_slots", peaks.bound);
    const alive_out = openLayers(cx) > layers_closed and portalChildren(cx) > 0 and rig.tracked_input != null;

    rig.scrollStepwise(0, 400, &peaks);
    const reopened = if (rig.tracked_open) |s| s.peek() else false;
    metricI("V1b_" ++ label ++ "_open_after_scroll_back", @intFromBool(reopened));

    // V1 kept rows (hard): an open layer that scrolling does not dismiss keeps its row (and the
    // layer) alive; the click popover closes on the first scroll by design.
    if (mode == .manual_no_scroll_dismiss) {
        try testing.expect(alive_out);
        try testing.expect(reopened);
        try testing.expect(peaks.bound <= 21 + 1);
    }
}

test "vl_nsh_metrics V1b: row with an open Popover scrolled out (manual, no anchor-scroll dismiss)" {
    try runPopoverScenario(.manual_no_scroll_dismiss, "manual");
}

test "vl_nsh_metrics V1b: row with an open Popover scrolled out (click trigger defaults)" {
    try runPopoverScenario(.click_default, "click");
}

// ---------------------------------------------------------------------------------------------
// V2 / V3: keyed plain rows, fixed or measured heights

const KeyedRig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,
    keys: std.ArrayList(vl.ItemKey) = .empty,
    measured: bool,

    const fixed_h: f32 = 28;
    const view_h: f32 = 400;

    /// Measured mode content height: 20 / 29 / 38 / 47 by key (follows the data, not the index).
    fn keyHeight(key: vl.ItemKey) f32 {
        return 20 + @as(f32, @floatFromInt(key % 4)) * 9;
    }

    fn keyFn(index: usize, raw: ?*anyopaque) vl.ItemKey {
        const rig: *KeyedRig = @ptrCast(@alignCast(raw.?));
        return rig.keys.items[index];
    }

    fn render(node: *Node, index: usize, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *KeyedRig = @ptrCast(@alignCast(raw.?));
        const h = if (rig.measured) keyHeight(rig.keys.items[index]) else fixed_h;
        const child = box(cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = h }, .flex_shrink = 0 }, .{}) catch {
            _ = vl.markPoolNodeRenderIncomplete(node);
            return;
        };
        node.appendChild(cx.allocator, child) catch {
            cx.freeNode(child);
            _ = vl.markPoolNodeRenderIncomplete(node);
        };
    }

    fn init(rig: *KeyedRig, count: usize, measured: bool) !void {
        rig.* = .{ .cx = undefined, .scope = undefined, .state = undefined, .container = undefined, .measured = measured };
        try rig.keys.ensureTotalCapacity(testing.allocator, count + 16);
        for (0..count) |i| rig.keys.appendAssumeCapacity(@intCast(i));
        errdefer rig.keys.deinit(testing.allocator);
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 500);
        try rig.cx.setTestFrameStep(16);
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 500 } }, .{});
        rig.cx.root = root;
        const result = if (measured)
            try vl.VirtualList(.{ .item_count = count, .measure_items = true, .estimate_item_height = 30, .width = 300, .height = view_h, .overscan = 2, .item_key_fn = keyFn, .item_key_context = rig }).mountWithContext(rig.scope, rig.cx, rig, null, render)
        else
            try vl.VirtualList(.{ .item_count = count, .item_height = fixed_h, .width = 300, .height = view_h, .overscan = 2, .item_key_fn = keyFn, .item_key_context = rig }).mountWithContext(rig.scope, rig.cx, rig, null, render);
        try root.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        frames(rig.cx, 6);
    }

    fn deinit(rig: *KeyedRig) void {
        rig.scope.dispose();
        rig.cx.deinit();
        rig.keys.deinit(testing.allocator);
    }

    /// First row whose bottom is below the viewport top.
    fn firstVisible(rig: *KeyedRig) ?usize {
        const st = rig.state;
        const range = st.visibleRange();
        var i = range.start;
        while (i < range.end) : (i += 1) {
            const p = rowPos(st, i);
            if (p.bound and p.top + p.h > 0.5) return i;
        }
        return null;
    }
};

fn runHeadInsert(measured: bool, use_persist_anchor: bool) !struct { drift: f32, bound: bool, scroll_delta: f32 } {
    var rig: KeyedRig = undefined;
    try rig.init(1000, measured);
    defer rig.deinit();
    const st = rig.state;
    const mid: f32 = if (measured) 12000 else 14000;
    scroll_area.setScrollY(st.scroll_state, st.content_node, mid);
    frames(rig.cx, 10);
    const first = rig.firstVisible() orelse return error.NothingVisible;
    const y0 = rowPos(st, first).top;
    const scroll0 = st.scroll_state.scroll_y;
    const anchor = vl.persistAnchor(rig.container);

    var head: [10]vl.ItemKey = undefined;
    for (&head, 0..) |*k, i| k.* = 1_000_000 + i;
    try rig.keys.insertSlice(testing.allocator, 0, &head);
    vl.updateItemCount(st, rig.keys.items.len);
    if (use_persist_anchor) {
        if (anchor) |a| _ = vl.restorePersistAnchor(rig.container, a) else return error.NoAnchor;
    }
    frames(rig.cx, 12);
    const p = rowPos(st, first + head.len);
    return .{ .drift = p.top - y0, .bound = p.bound, .scroll_delta = st.scroll_state.scroll_y - scroll0 };
}

test "vl_nsh_metrics V2a: head insertion of 10 rows, screen drift of the first visible row" {
    const measured = try runHeadInsert(true, false);
    metricF("V2a_measured_head_insert_drift_px", measured.drift);
    metricI("V2a_measured_anchor_row_bound", @intFromBool(measured.bound));
    metricF("V2a_measured_scroll_y_delta_px", measured.scroll_delta);
    const fixed = try runHeadInsert(false, false);
    metricF("V2a_fixed_head_insert_drift_px", fixed.drift);
    metricI("V2a_fixed_anchor_row_bound", @intFromBool(fixed.bound));
    metricF("V2a_fixed_scroll_y_delta_px", fixed.scroll_delta);
    // The dev-restart workaround (PersistAnchor, linear key lookup) applied by hand.
    const measured_pa = try runHeadInsert(true, true);
    metricF("V2a_measured_with_persist_anchor_drift_px", measured_pa.drift);
    const fixed_pa = try runHeadInsert(false, true);
    metricF("V2a_fixed_with_persist_anchor_drift_px", fixed_pa.drift);
    // V2 head-insert anchoring (hard): updateItemCount keeps the first visible row in place by
    // key, without the caller's persistAnchor / restorePersistAnchor; the workaround still holds.
    try testing.expect(measured.bound and fixed.bound);
    try testing.expect(@abs(measured.drift) <= 0.5);
    try testing.expect(@abs(fixed.drift) <= 0.5);
    try testing.expectApproxEqAbs(10 * KeyedRig.fixed_h, fixed.scroll_delta, 0.5);
    try testing.expect(@abs(measured_pa.drift) <= 0.5);
    try testing.expect(@abs(fixed_pa.drift) <= 0.5);
}

const Align = scroll_area.ScrollAlign;

fn alignError(st: *VirtualListState, index: usize, alignment: Align) RowPos {
    const p = rowPos(st, index);
    const vh = st.scroll_state.viewport_height;
    const err = switch (alignment) {
        .start => p.top,
        .end, .nearest => (p.top + p.h) - vh,
        .center => (p.top + p.h / 2) - vh / 2,
    };
    return .{ .top = err, .h = p.h, .bound = p.bound };
}

const Convergence = struct { final_error: f32, frames: usize, converged: bool, bound: bool };

/// Per frame error until three consecutive frames agree (within 0.01 px), at most 30 frames.
/// `frames` = the first frame of that stable run (1 = settled right after the first frame).
fn trackConvergence(cx: *Cx, sample: anytype, comptime trace_name: []const u8) Convergence {
    const max_frames = 30;
    var errs: [max_frames + 1]f32 = undefined;
    var bound: [max_frames + 1]bool = undefined;
    std.debug.print("TRACE " ++ trace_name ++ " =", .{});
    var f: usize = 1;
    while (f <= max_frames) : (f += 1) {
        frame(cx);
        const s = sample.get();
        errs[f] = s.top;
        bound[f] = s.bound;
        std.debug.print(" {d:.1}{s}", .{ s.top, if (s.bound) "" else "*" });
        if (f >= 3 and @abs(errs[f] - errs[f - 1]) < 0.01 and @abs(errs[f - 1] - errs[f - 2]) < 0.01) {
            std.debug.print("\n", .{});
            return .{ .final_error = errs[f], .frames = f - 2, .converged = true, .bound = bound[f] };
        }
    }
    std.debug.print("\n", .{});
    return .{ .final_error = errs[max_frames], .frames = max_frames, .converged = false, .bound = bound[max_frames] };
}

const AlignSample = struct {
    st: *VirtualListState,
    index: usize,
    alignment: Align,
    fn get(self: AlignSample) RowPos {
        return alignError(self.st, self.index, self.alignment);
    }
};

fn runAlign(comptime alignment: Align, comptime use_scroll_to_index: bool, comptime label: []const u8) !void {
    var rig: KeyedRig = undefined;
    try rig.init(1000, true);
    defer rig.deinit();
    const st = rig.state;
    const target: usize = 800;
    if (use_scroll_to_index) vl.scrollToIndex(st, target) else vl.scrollIndexIntoView(st, target, alignment);
    const c = trackConvergence(rig.cx, AlignSample{ .st = st, .index = target, .alignment = alignment }, "V3a_" ++ label);
    metricF("V3a_" ++ label ++ "_align_error_px", c.final_error);
    metricI("V3a_" ++ label ++ "_frames_to_converge", c.frames);
    metricI("V3a_" ++ label ++ "_converged", @intFromBool(c.converged));
    metricI("V3a_" ++ label ++ "_target_bound", @intFromBool(c.bound));
    // How many calls of the same API (each followed by 3 frames) until the error is < 0.5 px.
    var calls: usize = 1;
    var err = c.final_error;
    while (@abs(err) >= 0.5 and calls < max_repeat_calls) {
        calls += 1;
        if (use_scroll_to_index) vl.scrollToIndex(st, target) else vl.scrollIndexIntoView(st, target, alignment);
        frames(rig.cx, 3);
        err = alignError(st, target, alignment).top;
    }
    metricI("V3a_" ++ label ++ "_calls_to_align", if (@abs(err) < 0.5) calls else max_repeat_calls + 1);
    // V3: every alignment converges to <= 0.5 px in one call, and no slower than .start's 2 frames.
    try testing.expect(c.converged);
    try testing.expect(c.bound);
    try testing.expect(@abs(c.final_error) <= 0.5);
    try testing.expect(c.frames <= 2);
    try testing.expectEqual(@as(usize, 1), calls);
}

/// Cap for the repeated-call probes; reported as cap + 1 when never reached.
const max_repeat_calls: usize = 10;

test "vl_nsh_metrics V3a: measured scrollIndexIntoView 0 -> 800, alignment error and frames to converge" {
    try runAlign(.start, false, "start");
    try runAlign(.center, false, "center");
    try runAlign(.end, false, "end");
    try runAlign(.nearest, false, "nearest");
    try runAlign(.start, true, "scrollToIndex");
}

const EndSample = struct {
    st: *VirtualListState,
    /// Positive: blank space between the last row's bottom and the viewport bottom (or the last
    /// row is still below / not reached when negative).
    fn get(self: EndSample) RowPos {
        const last = self.st.item_count - 1;
        const p = rowPos(self.st, last);
        return .{ .top = self.st.scroll_state.viewport_height - (p.top + p.h), .h = p.h, .bound = p.bound };
    }
};

const EndMethod = enum { ensure_last_end, set_scroll_max, scroll_to_index_last, scroll_to_end };

/// `reaches_end_in_one_call`: the VirtualList API under test promises the last row ends flush with
/// the viewport bottom after one call (V3). Raw `setScrollY` on the ScrollArea makes no such promise.
fn runEnd(measured: bool, comptime method: EndMethod, comptime label: []const u8, reaches_end_in_one_call: bool) !void {
    var rig: KeyedRig = undefined;
    try rig.init(1000, measured);
    defer rig.deinit();
    const st = rig.state;
    const last = st.item_count - 1;
    switch (method) {
        .ensure_last_end => vl.scrollIndexIntoView(st, last, .end),
        .set_scroll_max => scroll_area.setScrollY(st.scroll_state, st.content_node, 1.0e9),
        .scroll_to_index_last => vl.scrollToIndex(st, last),
        .scroll_to_end => vl.scrollToEnd(st),
    }
    const c = trackConvergence(rig.cx, EndSample{ .st = st }, "V3b_" ++ label);
    metricF("V3b_" ++ label ++ "_last_row_bottom_gap_px", c.final_error);
    metricI("V3b_" ++ label ++ "_frames_to_converge", c.frames);
    metricI("V3b_" ++ label ++ "_last_row_bound", @intFromBool(c.bound));
    var calls: usize = 1;
    var gap = c.final_error;
    while (@abs(gap) >= 0.5 and calls < max_repeat_calls) {
        calls += 1;
        switch (method) {
            .ensure_last_end => vl.scrollIndexIntoView(st, last, .end),
            .set_scroll_max => scroll_area.setScrollY(st.scroll_state, st.content_node, 1.0e9),
            .scroll_to_index_last => vl.scrollToIndex(st, last),
            .scroll_to_end => vl.scrollToEnd(st),
        }
        frames(rig.cx, 3);
        gap = (EndSample{ .st = st }).get().top;
    }
    metricI("V3b_" ++ label ++ "_calls_to_reach_end", if (@abs(gap) < 0.5) calls else max_repeat_calls + 1);
    if (reaches_end_in_one_call) {
        try testing.expect(c.converged);
        try testing.expect(c.bound);
        try testing.expect(@abs(c.final_error) <= 0.5);
        try testing.expect(c.frames <= 2);
        try testing.expectEqual(@as(usize, 1), calls);
    }
}

test "vl_nsh_metrics V3b: scroll to the end, last row bottom vs viewport bottom" {
    try runEnd(true, .ensure_last_end, "measured_ensure_last_end", true);
    try runEnd(true, .set_scroll_max, "measured_set_scroll_max", false);
    try runEnd(true, .scroll_to_index_last, "measured_scrollToIndex_last", true);
    try runEnd(false, .set_scroll_max, "fixed_set_scroll_max", true);
    try runEnd(true, .scroll_to_end, "measured_scrollToEnd", true);
    try runEnd(false, .scroll_to_end, "fixed_scrollToEnd", true);
}
