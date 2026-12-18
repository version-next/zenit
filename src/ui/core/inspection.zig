//! Optional window diagnostics dispatch. The public state remains available for
//! hosts that read or drive Cx.inspector directly. The implementation is installed
//! per window and owns no callbacks or heap storage in an unattached Cx.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Cx = @import("../core.zig").Cx;
const types = @import("types.zig");
const Node = @import("node.zig").Node;
const MouseButton = @import("../events.zig").MouseButton;
const Modifiers = types.Modifiers;
const KeyCode = types.KeyCode;
const Color = types.Color;
const TextSpan = types.TextSpan;
const debug_trace = @import("trace").ui_diagnostics;

/// Absolute editor source location.
pub const SourceLocation = struct {
    file: []const u8,
    line: u32,
    col: u32,
    label: []const u8,
};

/// Debug Paint mode bitfield
pub const DebugPaintMode = struct {
    show_margins: bool = false,
    show_padding: bool = false,
    show_borders: bool = false,
    show_overflow_clip: bool = false,
    show_layout_islands: bool = false,

    pub fn anyActive(self: DebugPaintMode) bool {
        return self.show_margins or self.show_padding or self.show_borders or
            self.show_overflow_clip or self.show_layout_islands;
    }
};

/// One source candidate in the hovered/selected node's ancestor source chain.
pub const LocatorCandidate = struct {
    pub const Kind = enum { yix, zig, inherited, none };

    node: *Node,
    kind: Kind = .none,
    is_callsite: bool = false,
    inherited: bool = false,
    file: []const u8 = "",
    line: u32 = 0,
    col: u32 = 0,
    component: []const u8 = "",
    tag: []const u8 = "",
    style_file: []const u8 = "",
    style_name: []const u8 = "",
    style_line: u32 = 0,
    dwarf_address: usize = 0,
    dwarf_is_return: bool = false,
};

pub const SourceJumpKind = enum { primary, style, zig };

pub const max_locator_chain: usize = 8;

pub const Inspector = struct {
    hooks: ?*const Hooks = null,

    enabled: bool = false,
    /// Single unified pick mode (ohvIt): hover shows layered box-model overlay (orange margin+border,
    /// green padding, blue content + purple dashed real-size / container gap), click selects node
    /// and auto-exits pick mode (Shift+Click keeps picking).
    pick_mode: bool = false,
    show_selected: bool = true,

    /// Debug Paint layout debug visualization
    debug_paint: DebugPaintMode = .{},

    hover_node_id: ?u32 = null,
    /// Node currently hovered in the DevTools Elements/Components tree. Transient highlight
    /// only while hovered; cleared immediately when mouse leaves tree rows or DevTools window.
    tree_hover_node_id: ?u32 = null,
    selected_node_id: ?u32 = null,
    /// Incremented on every left-click pick (including Shift+Click) so DevTools switches to
    /// Elements tab and scrolls the picked node to the vertical center of the tree.
    pick_completed_seq: u64 = 0,
    /// Incremented on non-Shift left-click pick (one-shot exit) so the host opens / raises the
    /// DevTools window to the front.
    focus_devtools_seq: u64 = 0,

    /// Ancestor step depth while hovering in `pick_mode` (0 = deepest leaf hit, +1 = parent).
    /// Stepped via scroll wheel or ↑/↓ without scrolling the underlying page.
    pick_depth: usize = 0,
    pick_scroll_accum: f32 = 0,

    /// Hold Option/Alt (`⌥`) measurement state (ohvIt Scenario C): measures pixel distance
    /// between `selected_node_id` and `measure_hover_id` (or `tree_hover_node_id` when hovering
    /// the DevTools Elements/Components tree while holding `⌥`).
    alt_down: bool = false,
    devtools_alt_down: bool = false,
    measure_hover_id: ?u32 = null,
    last_mouse_x: f32 = 0,
    last_mouse_y: f32 = 0,
    pointer_inside: bool = false,

    /// Last source-jump feedback (mirrored in DevTools header status pill).
    source_feedback_buf: [192]u8 = undefined,
    source_feedback_len: usize = 0,
    source_feedback_ok: bool = true,
    source_feedback_seq: u64 = 0,

    /// Single-entry cache for DWARF symbolization on pure Zig nodes without `SourceSite` or
    /// `component_index` entry.
    dwarf_cache_addr: usize = 0,
    dwarf_cache_file: [220]u8 = undefined,
    dwarf_cache_len: usize = 0,
    dwarf_cache_line: u32 = 0,
    dwarf_cache_col: u32 = 0,
    dwarf_cache_is_yix: bool = false,
    dwarf_cache_is_plumbing: bool = false,

    // Visual palette (ohvIt Section 01 — Chrome-family box model overlay + Inspect Blue #2563EB + Red #EF4444 measure)
    overlay_margin_border: Color = Color.rgba(217, 164, 107, 115), // #D9A46B73
    overlay_padding: Color = Color.rgba(143, 168, 106, 115), // #8FA86A73
    overlay_content: Color = Color.rgba(92, 141, 184, 102), // #5C8DB866
    overlay_child_content: Color = Color.rgba(92, 141, 184, 72), // #5C8DB848
    overlay_dashed: Color = Color.hex(0x7C3AED), // 1px dashed real-size / child box
    overlay_gap: Color = Color.rgba(168, 85, 247, 46), // #A855F72E (18% purple)
    overlay_axis_arrow: Color = Color.hex(0x9333EA),
    selected_outline: Color = Color.hex(0x2563EB), // 2px solid Inspect Blue
    measure_red: Color = Color.hex(0xE11D48), // 1px dashed crimson target + measure lines + badges
    label_bg: Color = Color.rgba(24, 24, 27, 242),
    label_border: Color = Color.rgba(255, 255, 255, 28),
    label_tag_fg: Color = Color.rgba(244, 244, 246, 255),
    label_id_fg: Color = Color.rgba(161, 161, 170, 255),
    label_dim_fg: Color = Color.rgba(147, 197, 253, 255),
    label_font_size: f32 = 11,

    label_buf: [160]u8 = undefined,
    label_len: usize = 0,
    tag_buf: [80]u8 = undefined,
    tag_len: usize = 0,
    id_buf: [20]u8 = undefined,
    id_len: usize = 0,
    dim_buf: [64]u8 = undefined,
    dim_len: usize = 0,
    label_spans: [3]TextSpan = undefined,

    /// Persistent stack-free formatting buffers for up to 4 concurrent `⌥` distance badges + anchor pill.
    measure_badge_bufs: [4][24]u8 = undefined,
    anchor_badge_buf: [96]u8 = undefined,

    /// Debug trace store (heap-alloc on demand, null when DevTools closed)
    trace_store: ?*debug_trace.DebugTraceStore = null,

    pub fn isPointerPicking(self: *const Inspector) bool {
        return self.pick_mode;
    }

    pub fn setPickMode(self: *Inspector, active: bool) void {
        self.pick_mode = active;
        self.pick_depth = 0;
        self.pick_scroll_accum = 0;
        if (active) {
            self.enabled = true;
        } else {
            self.hover_node_id = null;
        }
    }

    pub fn sourceFeedback(self: *const Inspector) []const u8 {
        return self.source_feedback_buf[0..self.source_feedback_len];
    }

    pub fn ensureTraceStore(self: *Inspector, allocator: Allocator) ?*debug_trace.DebugTraceStore {
        if (self.trace_store) |store| return store;
        const store = allocator.create(debug_trace.DebugTraceStore) catch return null;
        store.* = .{};
        self.trace_store = store;
        return store;
    }

    pub fn deinitTraceStore(self: *Inspector, allocator: Allocator) void {
        if (self.trace_store) |store| {
            allocator.destroy(store);
            self.trace_store = null;
            debug_trace.clearGlobalTraceTarget();
        }
    }

    pub fn clearSelection(self: *Inspector) void {
        self.selected_node_id = null;
        self.measure_hover_id = null;
        self.tree_hover_node_id = null;
    }

    pub fn handleMouseMoveEx(self: *Inspector, cx: *Cx, x: f32, y: f32, modifiers: Modifiers) void {
        const hooks = self.hooks orelse return;
        return hooks.handleMouseMoveEx(self, cx, x, y, modifiers);
    }

    pub fn handleMouseDownEx(self: *Inspector, cx: *Cx, x: f32, y: f32, button: MouseButton, modifiers: Modifiers) bool {
        const hooks = self.hooks orelse return false;
        return hooks.handleMouseDownEx(self, cx, x, y, button, modifiers);
    }

    pub fn handleScroll(self: *Inspector, cx: *Cx, delta_y: f32) bool {
        const hooks = self.hooks orelse return false;
        return hooks.handleScroll(self, cx, delta_y);
    }

    pub fn handleKeyDown(self: *Inspector, cx: *Cx, key: KeyCode, modifiers: Modifiers) bool {
        const hooks = self.hooks orelse return false;
        return hooks.handleKeyDown(self, cx, key, modifiers);
    }

    pub fn handleKeyUp(self: *Inspector, cx: *Cx, key: KeyCode, modifiers: Modifiers) void {
        const hooks = self.hooks orelse return;
        return hooks.handleKeyUp(self, cx, key, modifiers);
    }

    pub fn openNodeSource(self: *Inspector, cx: *Cx, node: *Node, kind: SourceJumpKind) bool {
        const hooks = self.hooks orelse return false;
        return hooks.openNodeSource(self, cx, node, kind);
    }

    pub fn resolveCandidateForOpen(self: *Inspector, cx: *Cx, cand: LocatorCandidate, prefer_style: bool) ?SourceLocation {
        const hooks = self.hooks orelse return null;
        return hooks.resolveCandidateForOpen(self, cx, cand, prefer_style);
    }

    pub fn collectLocatorChain(self: *Inspector, cx: *Cx, leaf: *Node, out: *[max_locator_chain]LocatorCandidate) []LocatorCandidate {
        const hooks = self.hooks orelse return out[0..0];
        return hooks.collectLocatorChain(self, cx, leaf, out);
    }

    pub fn renderOverlay(self: *Inspector, cx: *Cx) void {
        const hooks = self.hooks orelse return;
        return hooks.renderOverlay(self, cx);
    }
};

pub const Hooks = struct {
    handleMouseMoveEx: *const fn (*Inspector, *Cx, x: f32, y: f32, modifiers: Modifiers) void,
    handleMouseDownEx: *const fn (*Inspector, *Cx, x: f32, y: f32, button: MouseButton, modifiers: Modifiers) bool,
    handleScroll: *const fn (*Inspector, *Cx, delta_y: f32) bool,
    handleKeyDown: *const fn (*Inspector, *Cx, key: KeyCode, modifiers: Modifiers) bool,
    handleKeyUp: *const fn (*Inspector, *Cx, key: KeyCode, modifiers: Modifiers) void,
    openNodeSource: *const fn (*Inspector, *Cx, node: *Node, kind: SourceJumpKind) bool,
    resolveCandidateForOpen: *const fn (*Inspector, *Cx, cand: LocatorCandidate, prefer_style: bool) ?SourceLocation,
    collectLocatorChain: *const fn (*Inspector, *Cx, leaf: *Node, out: *[max_locator_chain]LocatorCandidate) []LocatorCandidate,
    renderOverlay: *const fn (*Inspector, *Cx) void,
};

pub fn isToggleShortcut(key: KeyCode, modifiers: Modifiers) bool {
    if (key != .i) return false;
    // macOS Chrome: Cmd + Option + I
    if (modifiers.super and modifiers.alt) return true;
    // Windows/Linux Chrome: Ctrl + Shift + I
    if (modifiers.ctrl and modifiers.shift) return true;
    return false;
}

// The facade can supply context defaults without changing Cx's type or adding
// a package dependency. Pure-core builds resolve this hidden, weak symbol to
// the empty implementation. The hook runs once after Cx initialization.
const defaults_symbol = "zenit_cx_install_defaults";
const install_defaults = @extern(*const fn (*anyopaque) callconv(.c) void, .{
    .name = defaults_symbol,
    .visibility = .hidden,
});

fn emptyDefaults(_: *anyopaque) callconv(.c) void {}

comptime {
    @export(&emptyDefaults, .{ .name = defaults_symbol, .visibility = .hidden, .linkage = .weak });
}

pub fn installContextDefaults(cx: *Cx) void {
    install_defaults(cx);
}

pub fn exportContextDefaults(comptime configure: *const fn (*Cx) void) void {
    const Adapter = struct {
        fn install(raw: *anyopaque) callconv(.c) void {
            configure(@ptrCast(@alignCast(raw)));
        }
    };
    @export(&Adapter.install, .{ .name = defaults_symbol, .visibility = .hidden });
}
