//! Test root for src/ui/core/tests.zig (integration test bundle).
//!
//! The root assembles core and widget sources in one module for Zig test discovery.

test {
    _ = @import("core/counting_allocator.zig");
    _ = @import("web/css_export.zig");
    _ = @import("web/image.zig"); // Web: image header sizes
    _ = @import("web/png_decode.zig"); // Web: PNG -> RGBA // Web: build-time ui.css/cva -> CSS exporter
    _ = @import("web/style_atoms.zig"); // Web: atomic class naming + build-time atom set
    _ = @import("web/vfs.zig"); // Web: in-memory std.Io filesystem (IndexedDB-backed in the browser)
    _ = @import("web/dom_host.zig"); // Web: DOM host CSS mapping (pure writers; the host itself runs in wasm)
    _ = @import("core/shaping_cache.zig");
    _ = @import("core/layout_engine.zig"); // Required LC3 flex/OOM contracts, including filtered runs.
    _ = @import("core/layout_output_table.zig"); // Explicitly discover sparse storage/OOM tests.
    _ = @import("core/tests.zig");
    _ = @import("core/node_test_id_tests.zig"); // owned test id blocks and node teardown
    _ = @import("core/layout_dual_cx_tests.zig"); // W3 dual-Cx layout comparison
    _ = @import("core/layout_nsh_metrics_tests.zig"); // L1/L2/L3 layout work baselines (METRIC lines)
    _ = @import("core/layout_nsh_correctness_tests.zig"); // L1/L2/L3 shortcut counterexamples
    _ = @import("core/layout_model_fuzz_tests.zig"); // W3 generative keyed-list comparison
    _ = ui_core.display_list; // Retained content fingerprint/replay contracts, including filtered runs.
    _ = @import("core/compositor_sprite.zig"); // compositor sprite admission/filter unit tests
    _ = @import("core/bulk_quad_layer.zig"); // Cx split: BulkQuad layer unit test (refAllDecls won't auto-discover)
    _ = @import("core/render_engine/gpu_draw_shadow.zig");
    _ = @import("core/render_engine/text_item_render.zig");
    _ = @import("core/text_shaper_adapter.zig"); // v0.5 §5 GlyphRun pipeline
    _ = @import("core/a11y_projection.zig"); // a11y projection rules unit test (no longer driven via cx.render)
}

// Named entry keeps the chrome suite discoverable with -Dtest-filter='window chrome'.
test "window chrome imports" {
    _ = @import("core/window_chrome_tests.zig");
}

// A filtered job that accidentally imports only the empty root tests must not
// masquerade as the LC3 gate. Narrow individual tests can still use their names.
test "LC3 flex gate requires its regression cases" {
    const std = @import("std");
    const required = [_][]const u8{
        "LC3 flex wide scratch OOM degrades safely and recovers",
        "LC3 automatic minimum respects paint-only text spans",
        "LC3 fit parent honors zero basis only on the main axis",
        "LC3 min-content cache separates kinds axes worlds and invalidation",
        "LC3 min-content depth is independent counted and never caches truncation",
        "LC3 flex scratch OOM reuses measured targets",
    };
    for (required) |name| {
        var found = false;
        for (@import("builtin").test_functions) |function| {
            if (std.mem.endsWith(u8, function.name, name)) found = true;
        }
        if (!found) std.debug.print("missing required flex regression: {s}\n", .{name});
        try std.testing.expect(found);
    }
}

test "LC3B gate requires wrap OOM and paint baseline regressions" {
    const std = @import("std");
    for ([_][]const u8{
        "LC3B wrap scratch OOM publishes clamped bases and recovers",
        "LC3B baseline layout and painted first line share the same origin",
        "LC3B wrap first frame OOM retries every scratch failure without zero geometry",
        "LC3B large wrap incremental layout skips independent siblings and redundant passes",
        "LC3B baseline export reuses collected first line without intrinsic reprobes",
    }) |name| {
        var found = false;
        for (@import("builtin").test_functions) |function| {
            if (std.mem.endsWith(u8, function.name, name)) found = true;
        }
        if (!found) std.debug.print("missing required LC3B regression: {s}\n", .{name});
        try std.testing.expect(found);
    }
}

test "LC3C gate requires lifetime and grid allocation regressions" {
    const std = @import("std");
    for ([_][]const u8{
        "LC3C mount publication skips settled trees and retains deferred new mounts",
        "LC3C mount callback reparents a sibling into another subtree",
        "LC3C aspect percentage suggestions require a definite containing axis",
        "LC3C sticky clamp includes non overlay border and padding",
        "LC3C VirtualList accessibility viewport includes layout border",
        "LC3C Grid external row window subtracts layout border",
        "LC3C ScrollArea border viewport maxScroll and resize use content insets",
        "LC3C nowrap mount destruction and reentry never retain child borrows",
        "LC3C mount publication permits direct ancestor destruction",
        "LC3C release during publication preserves remaining mount retries",
        "LC3C deferred outer probes do not mount display none descendants",
        "LC3C grid scratch OOM is atomic and implicit rows exceed old limits",
    }) |name| {
        var found = false;
        for (@import("builtin").test_functions) |function| {
            if (std.mem.endsWith(u8, function.name, name)) found = true;
        }
        if (!found) std.debug.print("missing required LC3C regression: {s}\n", .{name});
        try std.testing.expect(found);
    }
}

test "textUnitBoundaries agrees with editor word navigation" {
    const testing = @import("std").testing;
    const wordBoundaries = @import("a11y/tree.zig").wordBoundaries;
    const Doc = struct {
        bytes: []const u8,
        pub fn totalLength(self: *const @This()) usize {
            return self.bytes.len;
        }
        pub fn getByteAt(self: *const @This(), offset: usize) ?u8 {
            return if (offset < self.bytes.len) self.bytes[offset] else null;
        }
    };
    const Cursor = @import("zenit_piece_tree").cursor.DocCursor(Doc);
    for ([_][]const u8{ "  alpha_beta, γδ! 中字 👩‍💻🇨🇳", "a\u{0301}b x", "\r\n\tfoo/bar", "", "😀😀😀" }) |value| {
        const words = try wordBoundaries(testing.allocator, value);
        defer testing.allocator.free(words);
        const doc = Doc{ .bytes = value };
        for (words[0 .. words.len - 1], words[1..]) |first, last| {
            try testing.expectEqual(@as(usize, last), Cursor.nextWordBoundary(&doc, first));
        }
    }
}

test "DomHost text CSS: a tooltip label clamped at three lines stays multi-line with the clamp and its ellipsis" {
    const std = @import("std");
    const DomHost = @import("web/dom_host.zig").DomHost;
    const types = @import("core/types.zig");
    const core = @import("core.zig");
    const tooltip_styles = @import("components/tooltip/styles.zig");
    var props: types.TextProps = .{ .content = "A long description that needs more than three lines in a tooltip" };
    _ = tooltip_styles.tooltipLabelStyle(12, &core.theme.dark).applyTo(&props);
    var buf: [1024]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try DomHost.writeText(&w, props);
    const css = w.buffered();
    try std.testing.expect(std.mem.indexOf(u8, css, "white-space:pre-wrap;") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "-webkit-line-clamp:3;") != null);
    try std.testing.expect(std.mem.indexOf(u8, css, "text-overflow:ellipsis;") != null);
    try std.testing.expectEqual(@as(u16, 3), DomHost.lineClamp(props));
}

test "AnchorTransition: an expand's picture places scroll bars from the final layout" {
    const anchor_transition = @import("anchor_transition.zig");
    const Rig = anchor_transition.TestRig;
    const AnchorTransition = anchor_transition.AnchorTransition;
    const std = @import("std");
    const testing = std.testing;
    const core = @import("core.zig");
    const Scope = core.Scope;
    const Node = core.Node;
    const scroll_area = @import("components/scroll_area/mod.zig");
    var rig = try Rig.init();
    defer rig.deinit();
    const scope = try Scope.init(testing.allocator, null, rig.cx.owner);
    defer scope.dispose();
    const sa = try scroll_area.ScrollArea(.{ .height = 60, .content_height = 300 }).mount(scope, rig.cx);
    sa.container.setStyleInline(rig.cx.allocator, .{ .width = .fill() });
    try rig.card.appendChild(rig.cx.allocator, sa.container);
    // A persistent bar (as an app that keeps it visible while content overflows).
    sa.state.scrollbar_fade.persistent = true;
    rig.card.markLayoutDirty();
    rig.advance(16);
    rig.advance(16);
    const t = try AnchorTransition.create(rig.cx, rig.card, .{});
    defer t.destroy();
    t.snapTo(true);
    rig.advance(16);
    // The card comes back wider, resized by an after-layout hook of the frame (after the
    // before-render hooks placed the bars): its bar must sit at the new right edge in the picture.
    const Resize = struct {
        card: *Node,
        done: bool = false,
        fn run(ctx: *anyopaque, _: u8, _: bool) core.AfterLayoutResult {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            if (self.done) return .done;
            self.done = true;
            self.card.setWidth(200);
            return .needs_layout;
        }
    };
    var resize: Resize = .{ .card = rig.card };
    try rig.cx.addAfterLayoutHook(@ptrCast(&resize), Resize.run);
    defer rig.cx.removeAfterLayoutHook(@ptrCast(&resize));
    t.expand(.{ .node = rig.tab });
    rig.advance(16);
    const snap = t.snapshot orelse return error.NoSnapshot;
    var thumb_right: ?f32 = null;
    for (snap.commands.commands) |c| switch (c) {
        .fill_rect => |r| if (r.w <= 6 and r.h >= 10) {
            thumb_right = r.x + r.w - snap.node_offset.x;
        },
        else => {},
    };
    const right = thumb_right orelse return error.NoThumb;
    try testing.expectApproxEqAbs(@as(f32, 200 - 2), right, 0.5);
}

const graph = @import("test_graph.zig");
pub const ui_core = graph.ui_core;
pub const internal = graph.internal;
pub const ui_widgets = graph.ui_widgets;
pub const devtools_api = graph.devtools_api;
