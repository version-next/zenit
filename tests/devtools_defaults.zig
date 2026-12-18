//! Exercise the real named package graph and facade constructor.
const std = @import("std");
const core = @import("core");
const ui = @import("ui");

test "facade Cx keeps the shared type and installs inspector defaults" {
    try std.testing.expect(ui.Cx == core.Cx);
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    try std.testing.expect(cx.inspector.hooks != null);
    const shortcut: ui.events.Modifiers = .{ .ctrl = true, .shift = true };
    try std.testing.expect(cx.handleKeyDownConsumed(.i, shortcut));
    try std.testing.expect(cx.inspector.enabled);
}
