//! Teardown order of a barrier overlay's body (W.Modal, W.Sheet, W.ConfirmDialog) under a page
//! guard allocator, where a read of freed memory faults on every run instead of reading stale
//! bytes by luck.
//!
//! The caller's body content is released with the overlay: its event adapters (host
//! `on_key_down_capture` / `on_key_down`, see `view.zig` bindKeyCapture / bindTypedEventsAt)
//! unlink themselves from their node, so they have to go while the overlay's layer (which owns
//! those nodes) is still alive. Focus has to leave the overlay before that, while the body's blur
//! handlers and their state are still alive.
const std = @import("std");
const testing = std.testing;
const core = @import("core.zig");
const reactive = @import("reactive.zig");
const theme = @import("theme.zig");
const v = @import("view.zig");
const on = @import("on.zig");
const W = @import("components/mod.zig");
const page_guard = @import("testing/page_guard_allocator.zig");

const Node = core.Node;
const Cx = core.Cx;
const Scope = reactive.Scope;
const KeyPress = v.KeyPress;

const Rig = struct {
    guard: *page_guard.PageGuardAllocator,
    cx: *Cx,
    scope: *Scope,
    outside: *Node,

    fn init(guard: *page_guard.PageGuardAllocator) !Rig {
        const a = guard.allocator();
        const cx = try Cx.init(a, std.testing.io);
        errdefer cx.deinit();
        cx.tokens = &theme.light;
        cx.setViewport(800, 600);
        const root = try core.box(cx, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 } }, .{});
        cx.root = root;
        cx.content_root = root;
        const outside = try core.box(cx, .{ .width = .{ .px = 100 }, .height = .{ .px = 30 } }, .{});
        outside.behavior.interaction.focusable = true;
        try root.appendChild(a, outside);
        cx.focus_manager.setFocus(outside);
        return .{ .guard = guard, .cx = cx, .scope = try Scope.init(a, null, cx.owner), .outside = outside };
    }

    fn frame(self: Rig) void {
        self.cx.layout();
        _ = self.cx.render();
    }

    /// The step under test: releasing the scope that holds the overlay and its body.
    fn disposeScope(self: *Rig) void {
        self.scope.dispose();
    }

    fn deinit(self: *Rig) !void {
        self.cx.content_root = null;
        self.cx.deinit();
        try testing.expectEqual(@as(usize, 0), self.guard.live);
    }
};

fn findTestId(n: *Node, id: []const u8) ?*Node {
    if (n.testId()) |t| if (std.mem.eql(u8, t, id)) return n;
    for (n.children.items) |c| if (findTestId(c, id)) |r| return r;
    return null;
}

const KeyLog = struct {
    captured: u32 = 0,
    targeted: u32 = 0,
    fn capture(self: *KeyLog, _: KeyPress) void {
        self.captured += 1;
    }
    fn target(self: *KeyLog, _: KeyPress) void {
        self.targeted += 1;
    }
};

const Overlay = enum { modal, sheet, confirm };

/// Mounts the overlay with `children` as its body; returns the node the body went into.
fn mountOverlay(rig: *Rig, comptime which: Overlay, open: *reactive.Signal(bool), children: anytype) !*Node {
    const parent = rig.cx.root.?;
    switch (which) {
        .modal => {
            var result: W.ModalResult = undefined;
            try v.mountScoped(rig.scope, rig.cx, parent, v.capture(&result, v.with(W.Modal(.{
                .title = "Rename",
                .open = open,
                .enter_transition = .none,
                .exit_transition = .none,
            }), children)));
            return result.body;
        },
        .sheet => {
            var result: W.sheet.SheetResult = undefined;
            try v.mountScoped(rig.scope, rig.cx, parent, v.capture(&result, v.with(W.Sheet(.{
                .side = .right,
                .open = open,
            }), children)));
            return result.content;
        },
        .confirm => {
            var result: W.ConfirmDialogResult = undefined;
            try v.mountScoped(rig.scope, rig.cx, parent, v.capture(&result, v.with(W.ConfirmDialog(.{
                .title = "Delete host?",
                .message = "This cannot be undone.",
                .open = open,
            }), children)));
            return result.content;
        },
    }
}

/// Mounts the overlay closed or open with a body carrying both kinds of key adapters (a capture
/// handler on a container, a typed bubble handler on the focusable field inside it), checks the
/// adapters are live when open, then releases the scope.
fn expectKeyBodyTearsDown(comptime which: Overlay, initially_open: bool) !void {
    var guard: page_guard.PageGuardAllocator = .{};
    defer guard.deinit();
    var rig = try Rig.init(&guard);
    var log: KeyLog = .{};
    {
        errdefer rig.disposeScope();
        const open = try rig.scope.createSignal(bool, initially_open);
        const body = try mountOverlay(&rig, which, open, .{v.box(.{
            .test_id = "body.capture",
            .on_key_down_capture = core.Handler(KeyPress).from(KeyLog, &log, KeyLog.capture),
        }, .{v.box(.{
            .test_id = "body.field",
            .focusable = true,
            .on_key_down = core.Handler(KeyPress).from(KeyLog, &log, KeyLog.target),
            .style = .{ .width = .{ .px = 60 }, .height = .{ .px = 20 } },
        }, .{})})});
        const field = findTestId(body, "body.field").?;
        rig.frame();
        if (initially_open) {
            rig.cx.setFocus(field);
            try testing.expect(rig.cx.isFocused(field));
            rig.cx.handleKeyDown(.w, .{ .super = true });
            try testing.expectEqual(@as(u32, 1), log.captured);
            try testing.expectEqual(@as(u32, 1), log.targeted);
        } else {
            try testing.expect(!rig.cx.isFocused(field));
        }
    }
    rig.disposeScope();
    try rig.deinit();
}

test "overlay body teardown: Modal body key adapters are released before the dialog's layer (mounted closed)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.modal, false);
}

test "overlay body teardown: Modal body key adapters are released before the dialog's layer (mounted open)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.modal, true);
}

test "overlay body teardown: Sheet content key adapters are released before the sheet's layer (mounted closed)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.sheet, false);
}

test "overlay body teardown: Sheet content key adapters are released before the sheet's layer (mounted open)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.sheet, true);
}

test "overlay body teardown: ConfirmDialog content key adapters are released before the dialog's layer (mounted closed)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.confirm, false);
}

test "overlay body teardown: ConfirmDialog content key adapters are released before the dialog's layer (mounted open)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectKeyBodyTearsDown(.confirm, true);
}

/// A focusable body element whose blur handler state lives in the scope the body is mounted in
/// (a Yix `onBlur` closure does the same).
const BlurProbe = struct {
    blurs: *u32,

    const State = struct {
        blurs: *u32,
        seen: u32 = 0,
        fn blurred(self: *State) void {
            self.seen += 1;
            self.blurs.* = self.seen;
        }
    };

    pub fn mount(self: BlurProbe, scope: *Scope, cx: *Cx) !*Node {
        const state = try scope.createState(State, .{ .blurs = self.blurs });
        return v.render(scope, cx, v.box(.{
            .test_id = "body.probe",
            .focusable = true,
            .on_blur = on.call(state, State.blurred),
            .style = .{ .width = .{ .px = 60 }, .height = .{ .px = 20 } },
        }, .{}));
    }
};

fn expectFocusLeavesBeforeBody(comptime which: Overlay) !void {
    var guard: page_guard.PageGuardAllocator = .{};
    defer guard.deinit();
    var rig = try Rig.init(&guard);
    var blurs: u32 = 0;
    {
        errdefer rig.disposeScope();
        const open = try rig.scope.createSignal(bool, true);
        const body = try mountOverlay(&rig, which, open, .{BlurProbe{ .blurs = &blurs }});
        rig.frame();
        const probe = findTestId(body, "body.probe").?;
        rig.cx.setFocus(probe);
        try testing.expect(rig.cx.isFocused(probe));
        try testing.expectEqual(@as(u32, 0), blurs);
    }
    // Focus leaves the overlay (back to `outside`) while the probe's state is alive.
    rig.disposeScope();
    try testing.expectEqual(@as(u32, 1), blurs);
    try testing.expect(rig.cx.isFocused(rig.outside));
    try rig.deinit();
}

test "overlay body teardown: focus leaves an open Modal before its body is released (blur state alive)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectFocusLeavesBeforeBody(.modal);
}

test "overlay body teardown: focus leaves an open Sheet before its content is released (blur state alive)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectFocusLeavesBeforeBody(.sheet);
}

test "overlay body teardown: focus leaves an open ConfirmDialog before its content is released (blur state alive)" {
    if (!page_guard.supported) return error.SkipZigTest; // SKIP-REASON: the page-guard allocator needs POSIX mmap/mprotect (page_guard_allocator.zig)
    try expectFocusLeavesBeforeBody(.confirm);
}
