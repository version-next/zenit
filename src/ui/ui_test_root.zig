//! UI and component integration cases share one test module for Zig discovery.
const graph = @import("test_graph.zig");
pub const ui_core = graph.ui_core;
pub const internal = graph.internal;
pub const ui_widgets = graph.ui_widgets;
pub const devtools_api = graph.devtools_api;

test "isUserRelevant: focus, press, pointer capture inside / outside the subtree; a released node never matches" {
    const std = @import("std");
    const core = ui_core;
    const cx = try core.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(300, 200);
    const root = try core.box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 200 }, .direction = .column }, .{});
    cx.root = root;
    const row = try core.box(cx, .{ .width = .{ .px = 300 }, .height = .{ .px = 60 } }, .{});
    try root.appendChild(cx.allocator, row);
    const inner = try core.box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 } }, .{});
    inner.setFocusable(true);
    // A hit target (the press lands on it).
    inner.behavior.events.on_event = struct {
        fn on(_: core.Event, _: ?*anyopaque) core.EventResult {
            return .ignored;
        }
    }.on;
    try row.appendChild(cx.allocator, inner);
    const other = try core.box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 } }, .{});
    other.setFocusable(true);
    try root.appendChild(cx.allocator, other);
    cx.layout();
    _ = cx.render();

    try std.testing.expect(!cx.isUserRelevant(row));
    cx.setFocus(inner);
    try std.testing.expect(cx.isUserRelevant(row));
    try std.testing.expect(cx.isUserRelevant(inner));
    try std.testing.expect(!cx.isUserRelevant(other));
    cx.setFocus(other);
    try std.testing.expect(!cx.isUserRelevant(row));

    // A press on the row's child (mouse button held).
    const r = inner.globalRect();
    cx.handleMouseDown(r.x + 5, r.y + 5, .{});
    try std.testing.expect(cx.isUserRelevant(row));
    cx.handleMouseUpEx(r.x + 5, r.y + 5, .left, .{});
    // The click focused it; move focus away to see the press itself is over.
    cx.setFocus(other);
    try std.testing.expect(!cx.isUserRelevant(row));

    cx.setPointerCapture(inner);
    try std.testing.expect(cx.isUserRelevant(row));
    cx.releasePointerCapture();
    try std.testing.expect(!cx.isUserRelevant(row));

    // An open layer whose trigger is in the row: focus and pointer are in the portal, the row is
    // still what the layer hangs off. Asking changes no focus.
    const scope = try core.Scope.init(std.testing.allocator, null, cx.owner);
    defer scope.dispose();
    const open = try scope.createSignal(bool, false);
    const popup = try @import("components/popover/mod.zig").Popover(.{ .open = open, .trigger = .manual, .width = @as(f32, 120), .enter_transition = .none, .exit_transition = .none }).mount(scope, cx);
    popup.trigger.setStyleInline(cx.allocator, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } });
    try row.appendChild(cx.allocator, popup.wrapper);
    cx.setFocus(other);
    for (0..3) |_| _ = cx.render();
    try std.testing.expect(!cx.isUserRelevant(row));
    open.set(true);
    for (0..3) |_| _ = cx.render();
    const focused_before = cx.focus_manager.current_focus_handle;
    try std.testing.expect(cx.isUserRelevant(row));
    try std.testing.expect(std.meta.eql(focused_before, cx.focus_manager.current_focus_handle));
    open.set(false);
    for (0..3) |_| _ = cx.render();
    try std.testing.expect(!cx.isUserRelevant(row));

    // Focused, then released: the stale focus cannot point into a subtree any more.
    cx.setFocus(inner);
    row.removeChild(inner);
    cx.freeNode(inner);
    try std.testing.expect(!cx.isUserRelevant(row));
}

// Load internal contract tests independently of the unnamed API smoke test.
// A narrow --test-filter can exclude that smoke test before these modules are
// reached through public functions, otherwise returning success with no cases.
comptime {
    if (@import("builtin").is_test) {
        _ = @import("devtools.zig");
        _ = @import("devtools/inspector.zig");
        _ = @import("core/cx_a11y.zig");
        _ = @import("core/a11y_projection.zig");
        _ = @import("core/a11y_geometry.zig");
        _ = @import("components/input/textarea.zig");
        _ = @import("components/input/render.zig");
        _ = @import("testing/clock_harness.zig");
        _ = @import("testing/page_guard_allocator.zig");
        _ = @import("overlay_body_teardown_tests.zig");
        _ = @import("settle_gate_tests.zig");
        _ = @import("deadline_nsh_metrics_tests.zig");
        _ = @import("deadline_tests.zig");
        _ = @import("components/virtual_list/nsh_metrics_tests.zig");
    }
}

test {
    _ = @import("ui.zig");
    _ = @import("hooks_test.zig");
    _ = @import("view_tests.zig");
    _ = @import("anchor_transition_view_tests.zig");
    _ = @import("core/window_chrome_tests.zig");
    _ = @import("core/text_update_tests.zig");
    _ = @import("bind.zig");
    // refAllDecls doesn't collect test blocks in subfiles; new modules need explicit
    // import (see docs/STYLING.md).
    _ = @import("view.zig");
    _ = @import("on.zig");
    _ = @import("style_decl.zig");
    @import("std").testing.refAllDecls(@import("ui.zig"));
}
