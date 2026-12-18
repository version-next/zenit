/// DevTools surface, two complementary tools:
///
///   1. `panel` (this file), full DevTools window: elements / components /
///      performance tabs. Mount in a second native window via
///      `devtools.mountPanel(cx, target_cx, .{ .on_close = close_handler })`.
///
///   2. `overlay` (sub-module), in-window inspector: dashed-rect hover
///      highlight + dimension/component label. Add via
///      `try ui.devtools.overlay.attach(cx, scope, root, .{})`.
///
/// Features:
/// P0: Complete Style property panel / component name / child count / text preview
/// P1: search filter / tab switch (Layout/Style/State/Events) / render dirty mark
/// P2: Signal/Effect viewer / render stats / tree stats / Events panel
///
/// OOM strategy of this file: `catch {}` on all diagnostic paths, intentionally swallowing alloc
/// failure. DevTools is a **tool observing the debugged app** and holds no authoritative app
/// state: every panel line is a fresh snapshot of target_cx each frame (rebuildFlatRows /
/// *BeforeRender / build*Tab). Worst case an alloc failure shows one fewer line / less text / a
/// tree one level unexpanded, self-healing next frame; layout/hit/state/render correctness of the
/// debugged app is unaffected. Panicking or propagating would let opening the debug panel crash
/// the debugged app, which is explicitly unwanted.
///
/// Categories (not repeated per line below):
///   - panel UI build (appendChild / build*Tab): less panel content.
///   - collection buffers (flat_rows / scoped_state_ptrs / signal list append): one fewer entry;
///     all are per-frame temp tables.
///   - text format (writer print / writeAll / writeByte): stack buffer or frame arena, fail =
///     truncated display.
///   - UI pref expand/collapse (explicitly_expanded / collapsed put): a miss loses one line's
///     remembered expand state, pure UX.
///   - Scope resource cleanup (onDestroy): see the explanation at each place.
const std = @import("std");
const dv_fmt = @import("devtools/format.zig");
const core = @import("core").ui_core;
const inspector_mod = @import("devtools/inspector.zig");
pub const Inspector = inspector_mod.Inspector;
const cursor_assets: @import("core").internal.virtual_cursor.CursorAssets = .{
    .cursor_default = system_icons.cursor_default,
    .cursor_click = system_icons.cursor_click,
    .pointer = system_icons.pointer,
    .move = system_icons.move,
    .not_allowed = system_icons.not_allowed,
    .grab = system_icons.grab,
    .resize_horizontal = system_icons.resize_horizontal,
    .resize_vertical = system_icons.resize_vertical,
    .resize_diagonal = system_icons.resize_diagonal,
    .wait = system_icons.wait,
    .progress = system_icons.progress,
    .help = system_icons.help,
};

/// Enable inspection for a context created by a custom host.
pub fn attach(cx: *Cx) void {
    inspector_mod.attach(cx);
    cx.virtual_cursor.assets = &cursor_assets;
}
const box_model = @import("devtools/box_model.zig");
const console_mod = @import("core").internal.console;
const StyleField = @import("core").internal.types.StyleField;

/// In-window inspector overlay. See `devtools/overlay.zig`.
pub const overlay = @import("devtools/overlay.zig");
pub const source_link = @import("devtools/source_link.zig");
/// Live UI tree serialization to `ui-tree/v1` JSON and Pencil `.pen` v2.25 structure.
pub const ui_tree_export = @import("devtools/ui_tree_export.zig");

/// Render reason / event trace storage; data source of the DevTools Render / Trace panels.
///
/// A host app building a custom inspector panel needs it: `setGlobalTraceTarget(store, frame)`
/// starts collecting, `clearGlobalTraceTarget()` stops, then `DebugTraceStore` methods
/// `getRenderForNode` / `getRecentEvents` read back. Public capability, paired with devtools.
pub const trace = core.debug_trace;

/// Deterministic work counters (text layout / hashing / shaping bytes, painted text lines, node
/// churn, layout passes, after-layout rounds, Markdown scanning): process totals, a `Sampler`
/// per `Cx` (`cx.work_counters`) committed by the host once per presented frame, reported by the
/// test harness under `/stats` `work`.
pub const work_counters = @import("trace").work_counters;
const hooks = @import("core").internal.hooks;
const devtools_styles = @import("devtools/styles.zig");
const scroll_area_mod = @import("ui_libs").ui_widgets.scroll_area;
const virtual_list_mod = @import("ui_libs").ui_widgets.virtual_list;
const widget_state = @import("core").internal.widget_state;
const reactive = @import("core").internal.reactive;
const debug_trace = core.debug_trace;
const button_mod = @import("ui_libs").ui_widgets.button;
const window_chrome_mod = @import("ui_libs").ui_widgets.window_chrome;
const svg_assets = @import("icons").assets;
const system_icons = @import("zenit_system_icons");
const input_mod = @import("ui_libs").ui_widgets.input;
const tabs_mod = @import("ui_libs").ui_widgets.tabs;
const tag_mod = @import("ui_libs").ui_widgets.tag;
const divider_mod = @import("ui_libs").ui_widgets.divider;
const empty_mod = @import("ui_libs").ui_widgets.empty;
const Button = button_mod.Button;
const Input = input_mod.Input;
const Tabs = tabs_mod.Tabs;
const Tag = tag_mod.Tag;
const Divider = divider_mod.Divider;
const Empty = empty_mod.Empty;
const Signal = core.Signal;

const Cx = core.Cx;
const Node = core.Node;
const Padding = core.Padding;
const Color = core.Color;
const theme = core.theme;
const Sizing = core.Sizing;
const ComputedRect = core.ComputedRect;
const Transform2D = core.Transform2D;
const HandlerRef = core.HandlerRef;
const Event = core.Event;
const EventResult = core.EventResult;

const ScrollArea = scroll_area_mod.ScrollArea;
const Scope = reactive.Scope;

/// DevTools secondary info color (ID/count), more readable than fg_disabled in light mode
fn devtoolsMuted(t: *const theme.ThemeTokens) Color {
    return devtools_styles.palette(t).muted;
}
const DebugStateEntry = widget_state.DebugStateEntry;
const ScopedStateRef = struct {
    ptr: *anyopaque,
    source_node_id: u32,
};
const ScopedStateEntry = struct {
    entry: DebugStateEntry,
    source_node_id: u32,
};
const DEVTOOLS_STATE_ID: u64 = 0xD3F70000;

/// Elements tree row slot test_id. hoveredTreeRow walks up from hovered node to find row (pointer
/// usually lands on row's text/glyph child), e2e uses it to locate row; centralize to avoid
/// two-place string drift.
const tree_row_test_id = "devtools.tree.row";
const perf_chart_sample_count: usize = 64;
/// DevTools window keepalive poll period. DevTools observes another window's Cx, no cross-window
/// "target rendered -> DevTools redraw" push chain (MultiWindowApp each window independent
/// wantsFrame), so DevTools **must** self-poll unconditionally; early version only when target
/// idle, once target active some frame skips schedule, keepalive chain breaks forever, panel only
/// moves on mouse hover.
const devtools_keepalive_ns: u64 = 250_000_000;
/// Performance page poll period (10Hz): FPS/histograms real-time monitor, 250ms too sluggish; 100ms
/// only self-redraws at 10fps, no target observation disturbance.
const perf_keepalive_ns: u64 = 100_000_000;
/// Console page revision poll period, new logs visible in ~100ms.
const console_keepalive_ns: u64 = 50_000_000;
/// Transient status feedback duration in header after Copy Pen / Export UI JSON.
const export_status_ttl_ns: u64 = 2_500_000_000;
/// Scroll monitor time bucket width: 64 buckets * 100ms ~= 6.4s visible window.
const perf_bucket_ns: u64 = 100_000_000;
/// target.frame_count no advance over this time => FPS row shows (idle).
/// idle frame-gating is power-save behavior, panel must distinguish "not rendering" from "steady
/// 60fps", else frozen frame leaves FPS text at last value pretending healthy.
const perf_idle_indicator_ns: u64 = 700_000_000;

fn allocScopeResource(scope: *Scope, comptime T: type) !*T {
    const value = try scope.allocator.create(T);
    errdefer scope.allocator.destroy(value);
    try scope.registerResource(@ptrCast(value), struct {
        fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
            const typed: *T = @ptrCast(@alignCast(ptr));
            alloc.destroy(typed);
        }
    }.destroy);
    return value;
}

// ========== Panel config ==========

pub const ThemeToggleCallback = struct {
    ctx: ?*anyopaque = null,
    call: *const fn (ctx: ?*anyopaque, want_dark: bool) void,
};

pub const PanelOptions = struct {
    on_close: ?HandlerRef = null,
    /// Optional host callback invoked when the DevTools header theme toggle is clicked.
    /// Receives `want_dark` so the host can switch the entire app's appearance (all windows
    /// together). When null, DevTools toggles both `target` and `cx` via `light_theme`/`dark_theme`.
    on_theme_toggle: ?ThemeToggleCallback = null,
    /// Title shown in the devtools panel header. Defaults to "DevTools";
    /// applications that want their product name (e.g. "Zenit DevTools",
    /// "MyApp Inspector") should pass it here.
    title: []const u8 = "DevTools",
    /// Header theme toggle switches between two themes when `on_theme_toggle` is null.
    light_theme: *const theme.ThemeTokens = &theme.light,
    dark_theme: *const theme.ThemeTokens = &theme.dark,
    /// Space reserved above the panel header for the window's titlebar (the
    /// macOS traffic lights over full-size content). Pass 0 when the host
    /// already draws its own window header above the panel or uses `use_window_header`.
    titlebar_safe_top: f32 = 28,
    /// When true, the unified DevTools titlebar registers as the native `WindowHeader`
    /// (automatic macOS traffic-lights left inset + native window drag region, no duplicate titlebar).
    use_window_header: bool = false,
};

// ========== View mode ==========

const ViewMode = enum {
    elements,
    components,
    console,
    performance,

    fn label(self: ViewMode) []const u8 {
        return switch (self) {
            .elements => "Elements",
            .components => "Components",
            .console => "Console",
            .performance => "Profiler",
        };
    }
};

// ========== Tab enum ==========

const DetailsTab = enum(u8) {
    layout = 0,
    style = 1,
    state = 2,
    events = 3,
    render = 4,
    trace = 5,

    fn label(self: DetailsTab) []const u8 {
        return switch (self) {
            .layout => "Layout",
            .style => "Style",
            .state => "State",
            .events => "Events",
            .render => "Render",
            .trace => "Trace",
        };
    }

    fn idStr(self: DetailsTab) []const u8 {
        return switch (self) {
            .layout => "layout",
            .style => "style",
            .state => "state",
            .events => "events",
            .render => "render",
            .trace => "trace",
        };
    }
};

// ========== Style real-time edit ==========

const EditableField = enum(u8) {
    gap,
    flex,
    flex_shrink,
    opacity,
    translate_x,
    translate_y,
    border_width,
    border_radius,

    fn label(self: EditableField) []const u8 {
        return switch (self) {
            .gap => "gap",
            .flex => "flex",
            .flex_shrink => "flex_shrink",
            .opacity => "opacity",
            .translate_x => "translate_x",
            .translate_y => "translate_y",
            .border_width => "border.width",
            .border_radius => "border.radius",
        };
    }

    /// Read current value from target node
    fn readValue(self: EditableField, node: *Node) f32 {
        return switch (self) {
            .gap => node.style.gap,
            .flex => node.style.flex,
            .flex_shrink => node.style.flex_shrink,
            .opacity => node.getOpacity(),
            .translate_x => node.style.translate_x,
            .translate_y => node.style.translate_y,
            .border_width => node.style.border.width,
            .border_radius => node.style.border.radius,
        };
    }

    fn sourceField(self: EditableField) StyleField {
        return switch (self) {
            .gap => .gap,
            .flex => .flex,
            .flex_shrink => .flex_shrink,
            .opacity => .opacity,
            .translate_x => .translate_x,
            .translate_y => .translate_y,
            // DevTool currently treats border.width/radius as Border aggregate edit.
            .border_width, .border_radius => .border,
        };
    }

    /// Write value to target node and trigger layout/render dirty
    fn writeValue(self: EditableField, node: *Node, val: f32) void {
        switch (self) {
            .gap => node.style.gap = val,
            .flex => node.style.flex = val,
            .flex_shrink => node.style.flex_shrink = val,
            .opacity => {
                node.setOpacity(val);
                return; // setOpacity already marked dirty
            },
            .translate_x => node.style.translate_x = val,
            .translate_y => node.style.translate_y = val,
            .border_width => node.style.border.width = val,
            .border_radius => node.style.border.radius = val,
        }
        node.markLayoutDirty();
        node.markRenderDirty();
    }
};

/// Editable property value row click context
const EditFieldCtx = struct {
    state: *DevToolsState,
    node_id: u32,
    field: EditableField,
};

/// Edit commit context
const EditCommitCtx = struct {
    state: *DevToolsState,
    node_id: u32,
    field: EditableField,
};

const StyleSourceCtx = struct {
    cx: *Cx,
    state: ?*DevToolsState = null,
    origin: core.world.StyleOrigin,
};

fn styleSourceEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *StyleSourceCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const is_return_address = ctx.origin.kind != .styled;
    const loc = source_link.resolveAddress(ctx.cx.allocator, ctx.cx.io, ctx.origin.address, is_return_address) catch {
        if (ctx.state) |st| setFeedbackStatus(st, false, "Source file unavailable");
        return .stop;
    };
    if (loc) |resolved| {
        defer ctx.cx.allocator.free(resolved.file);
        if (ctx.state) |st| {
            openResolvedWithFeedback(st, ctx.cx, resolved);
        } else {
            source_link.open(ctx.cx.allocator, ctx.cx.io, resolved) catch {};
        }
    } else if (ctx.state) |st| {
        setFeedbackStatus(st, false, "Source file unavailable");
    }
    return .stop;
}

fn appendStyleSourceLink(cx: *Cx, state: *DevToolsState, inspected: *Node, field: ?StyleField, row: *Node) !void {
    try appendStyleSourceLinkEx(cx, state, inspected, field, row, false);
}

fn appendStyleSourceLinkEx(cx: *Cx, state: *DevToolsState, inspected: *Node, field: ?StyleField, row: *Node, reserve_empty_slot: bool) !void {
    const origin = if (source_link.addressResolutionAvailable()) inspected.styleOrigin(field) else null;
    if (origin == null) {
        if (reserve_empty_slot) {
            _ = try core.adoptChild(cx, cx.allocator, row, try cx.createNode(.spacer, .{
                .width = .{ .px = 20 },
                .height = .{ .px = 18 },
                .flex_shrink = 0,
            }));
        }
        return;
    }
    const details_scope = state.details_scope orelse state.scope.?;
    const p = devtools_styles.palette(cx.tokens);
    const ctx = try allocScopeResource(details_scope, StyleSourceCtx);
    ctx.* = .{ .cx = cx, .origin = origin.? };

    const btn = try cx.createNode(.box, .{
        .padding = .{ .left = 4, .right = 4 },
        .cursor = .pointer,
        .width = if (reserve_empty_slot) .{ .px = 20 } else .{ .fit = .{} },
        .height = .{ .px = 18 },
        .align_items = .center,
        .justify = .center,
        .flex_shrink = 0,
    });
    btn.setTestId("devtools.style.goto_source");
    var lbl_buf: [24]u8 = undefined;
    const lbl: []const u8 = if (inspected.sourceSite()) |site|
        if (site.hasStyle())
            std.fmt.bufPrint(&lbl_buf, "L{d} ↗", .{site.style_line}) catch "↗"
        else
            "↗"
    else
        "↗";
    try btn.appendChild(cx.allocator, try inlineText(cx, lbl, p.fg_muted, 10));
    btn.behavior.events.event_context = ctx;
    btn.behavior.events.on_event = styleSourceEvent;
    try row.appendChild(cx.allocator, btn);
}

/// Build aligned 2-column editable property row (GQaOt Property Grid style).
fn editableKvRow(cx: *Cx, state: *DevToolsState, node: *Node, field: EditableField, parent: *Node) !void {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const details_scope = state.details_scope orelse state.scope.?;
    const val = field.readValue(node);
    const is_editing = state.editing_field != null and
        state.editing_field.? == field and
        state.editing_node_id != null and
        state.editing_node_id.? == node.id;

    if (is_editing) {
        const row = try cx.createNode(.box, .{
            .direction = .row,
            .gap = 10,
            .align_items = .center,
            .height = .{ .px = 26 },
            .width = .{ .grow = .{} },
        });
        const lbl = try core.text(cx, field.label(), .{
            .font_size = 11,
            .color = p.fg_secondary,
        });
        lbl.style.width = .{ .px = 116 };
        lbl.style.flex_shrink = 0;
        try row.appendChild(cx.allocator, lbl);

        var val_buf: [12]u8 = undefined;
        const val_str = dv_fmt.fmtFloat(&val_buf, val);

        const commit_ctx = details_scope.allocator.create(EditCommitCtx) catch return;
        commit_ctx.* = .{
            .state = state,
            .node_id = node.id,
            .field = field,
        };
        details_scope.registerResource(@ptrCast(commit_ctx), struct {
            fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
                const c: *EditCommitCtx = @ptrCast(@alignCast(ptr));
                alloc.destroy(c);
            }
        }.destroy) catch {};

        const mounted_input = try Input(.{
            .value = val_str,
            .size = .sm,
            .width = 120,
            .on_change = cx.on(EditCommitCtx, commit_ctx, editFieldChanged),
            .on_submit = cx.on(EditCommitCtx, commit_ctx, editFieldSubmitted),
        }).mountResult(details_scope, cx);
        mounted_input.node.style.width = .{ .grow = .{} };
        mounted_input.input_container.style.border = .{
            .width = 1,
            .color = p.accent,
            .radius = 5,
        };
        mounted_input.input_container.setTestId(switch (field) {
            .gap => "devtools.style.gap.input",
            .flex => "devtools.style.flex.input",
            .flex_shrink => "devtools.style.flex_shrink.input",
            .opacity => "devtools.getOpacity().input",
            .translate_x => "devtools.style.translate_x.input",
            .translate_y => "devtools.style.translate_y.input",
            .border_width => "devtools.style.border_width.input",
            .border_radius => "devtools.style.border_radius.input",
        });
        try row.appendChild(cx.allocator, mounted_input.node);
        try appendStyleSourceLinkEx(cx, state, node, field.sourceField(), row, true);

        cx.setFocus(mounted_input.input_container);
        try parent.appendChild(cx.allocator, row);
    } else {
        const row = try cx.createNode(.box, .{
            .direction = .row,
            .gap = 10,
            .align_items = .center,
            .height = .{ .px = 26 },
            .width = .{ .grow = .{} },
        });
        const lbl = try core.text(cx, field.label(), .{
            .font_size = 11,
            .color = p.fg_secondary,
        });
        lbl.style.width = .{ .px = 116 };
        lbl.style.flex_shrink = 0;
        try row.appendChild(cx.allocator, lbl);

        // Bordered inline-editable value field (quiet monochrome pill, accent on focus)
        const val_box = try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .width = .{ .grow = .{} },
            .height = .{ .px = 24 },
            .padding = Padding.symmetric(0, 8),
            .background = p.input_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 5 },
            .cursor = .pointer,
        }, .{});
        var val_buf2: [12]u8 = undefined;
        const val_text = try inlineText(cx, dv_fmt.fmtFloat(&val_buf2, val), p.fg_primary, 11);
        val_text.style.cursor = .pointer;
        val_text.setTestId(switch (field) {
            .gap => "devtools.style.gap.value",
            .flex => "devtools.style.flex.value",
            .flex_shrink => "devtools.style.flex_shrink.value",
            .opacity => "devtools.getOpacity().value",
            .translate_x => "devtools.style.translate_x.value",
            .translate_y => "devtools.style.translate_y.value",
            .border_width => "devtools.style.border_width.value",
            .border_radius => "devtools.style.border_radius.value",
        });

        const edit_ctx = try details_scope.allocator.create(EditFieldCtx);
        edit_ctx.* = .{ .state = state, .node_id = node.id, .field = field };
        details_scope.adoptResource(@ptrCast(edit_ctx), struct {
            fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
                const c: *EditFieldCtx = @ptrCast(@alignCast(ptr));
                alloc.destroy(c);
            }
        }.destroy) catch {};
        val_box.behavior.events.on_event = editFieldClickEvent;
        val_box.behavior.events.event_context = edit_ctx;
        val_text.behavior.events.on_event = editFieldClickEvent;
        val_text.behavior.events.event_context = edit_ctx;

        try val_box.appendChild(cx.allocator, val_text);
        try row.appendChild(cx.allocator, val_box);
        try appendStyleSourceLinkEx(cx, state, node, field.sourceField(), row, true);
        try parent.appendChild(cx.allocator, row);
    }
}

fn editFieldClickEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *EditFieldCtx = @ptrCast(@alignCast(context.?));
    ctx.state.export_menu_open = false;
    ctx.state.editing_field = ctx.field;
    ctx.state.editing_node_id = ctx.node_id;
    ctx.state.details_dirty = true;
    if (ctx.state.cx) |c| c.needs_redraw = true;
    return .handled;
}

fn clearEditingState(state: *DevToolsState) void {
    state.editing_field = null;
    state.editing_node_id = null;
}

fn editFieldChanged(ctx: *EditCommitCtx, new_value: []const u8) void {
    const target = ctx.state.liveTarget() orelse return;
    const root = target.root orelse return;
    const node = findNodeById(root, ctx.node_id) orelse return;

    // Parse number (intermediate states like "-"/"1." parse fail, silent wait next key)
    const val = std.fmt.parseFloat(f32, new_value) catch return;
    ctx.field.writeValue(node, val);

    // Real-time effect but **don't** exit edit: on_change fires every keystroke; doing
    // clearEditingState + details_dirty here = first key destroys Input, multi-digit (like "12")
    // never enters.
    // Exit via Enter (editFieldSubmitted), Escape (devtoolsRootKeyEvent), selection change, or tab switch.
    target.needs_redraw = true;
}

fn editFieldSubmitted(ctx: *EditCommitCtx, new_value: []const u8) void {
    if (ctx.state.liveTarget()) |target| {
        if (target.root) |root| {
            if (findNodeById(root, ctx.node_id)) |node| {
                if (std.fmt.parseFloat(f32, new_value)) |val| {
                    ctx.field.writeValue(node, val);
                    target.needs_redraw = true;
                } else |_| {}
            }
        }
    }
    clearEditingState(ctx.state);
    ctx.state.details_dirty = true;
    if (ctx.state.cx) |c| {
        c.clearFocus();
        c.needs_redraw = true;
    }
}

// ========== Retain mode entry ==========

/// Retain mode mount (call once first frame)
pub fn mountPanel(cx: *Cx, target: *Cx, opts: PanelOptions) !*Node {
    const t = cx.tokens;
    const state = try getState(cx);
    // Any step fail: root freed below via errdefer, state pointers all zero (no dangling)
    errdefer state.clearMountedNodeRefs();
    state.setTarget(target);
    state.cx = cx;
    state.title = opts.title;
    state.panel_opts = opts;
    state.last_mounted_scheme = cx.tokens.scheme;
    state.tree_dirty = true;
    state.details_dirty = true;
    state.stats_dirty = true;
    state.last_seen_target_frame_count = target.frame_count;

    // Initial flattening
    rebuildFlatRows(state, target);

    const root = try core.box(cx, .{
        .direction = .column,
        .background = t.tokens.color.bg_primary,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .overflow = .hidden,
    }, .{});
    errdefer cx.freeNode(root);

    // Content scope hangs under root scope: fail path reclaimed with Cx.root_scope.
    state.scope = try Scope.init(cx.allocator, state.root_scope.?, cx.owner);
    try buildPanelContent(cx, target, state, root);

    try core.bindScopeToNode(state.root_scope.?, root);

    // Root node hooks on_before_render to drive retain mode updates
    root.meta.per_frame.hooks.slots.anim_state = @ptrCast(state);
    root.meta.per_frame.hooks.before_render.main = devtoolsBeforeRender;
    root.behavior.events.on_event = devtoolsRootKeyEvent;
    root.behavior.events.event_context = state;
    root.meta.ownership.hooks.on_cleanup = Cx.simpleHandler(struct {
        fn cleanup(ctx_ptr: *anyopaque) void {
            const cleanup_cx: *Cx = @ptrCast(@alignCast(ctx_ptr));
            cleanup_cx.state_store.remove(DEVTOOLS_STATE_ID);
        }
    }.cleanup, @ptrCast(cx));

    return root;
}

const header_bar_height: f32 = 44;

/// Build all panel content under root:
/// - Optional `titlebar_safe_top` spacer (for legacy hosts)
/// - `stage` (`position: .relative`) with:
///   1. Content shells (`inspect_shell` with floating Liquid Glass left sidebar + right Inspector,
///      `console_shell` with full-width sub-header, `perf_shell` scrolling under progressive blur)
///   2. Progressive-blur frosted backdrop band (`applyProgressiveHeaderBlur`, `NSScrollPocket`)
///   3. Unified floating titlebar header (`padding: 8px 12px`, `space_between`, floating Liquid Glass
///      pills: single Pick button + sliding white Tabs + Export/Theme)
///   4. Floating popovers (Export dropdown + Elements tree right-click context menu)
fn buildPanelContent(cx: *Cx, target: *Cx, state: *DevToolsState, root: *Node) !void {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;

    const titlebar_safe_top = state.panel_opts.titlebar_safe_top;
    if (titlebar_safe_top > 0) {
        const titlebar_spacer = try core.adoptChild(cx, a, root, try core.box(cx, .{
            .height = .{ .px = titlebar_safe_top },
            .background = t.tokens.color.bg_primary,
        }, .{}));
        titlebar_spacer.behavior.interaction.window_region = .drag;
    }

    const stage = try core.adoptChild(cx, a, root, try core.box(cx, .{
        .position = .relative,
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .background = p.canvas_bg,
        .overflow = .hidden,
    }, .{}));

    const top_inset: f32 = header_bar_height;

    // ── Layer 1: Content shells (painted first so progressive blur samples scrolling content) ──

    // Inspect shell (Elements / Components — GQaOt: no sub-header, floating Liquid Glass left sidebar + right Inspector)
    const inspect_shell = try core.adoptChild(cx, a, stage, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .padding = .{ .top = top_inset, .right = 0, .bottom = 0, .left = 8 },
        .background = p.canvas_bg,
        .overflow = .hidden,
    }, .{}));
    inspect_shell.setTestId("devtools.inspect.shell");

    // Sidebar Slot (inset 8px from bottom so floating glass card breathes cleanly; overflow_hidden clamps glass capture height to viewport!)
    const sidebar_slot = try core.adoptChild(cx, a, inspect_shell, try core.box(cx, .{
        .direction = .column,
        .width = .{ .px = state.left_panel_width },
        .height = .{ .grow = .{} },
        .min_height = 0,
        .padding = .{ .top = 0, .right = 0, .bottom = 8, .left = 0 },
        .flex_shrink = 0,
        .overflow = .hidden,
    }, .{}));

    // Left floating Liquid Glass Elements Tree card (r=12)
    const left_panel = try core.adoptChild(cx, a, sidebar_slot, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .min_height = 0,
        .overflow = .hidden,
    }, .{}));
    try devtools_styles.applyLiquidGlassPanel(left_panel, a, t);
    left_panel.setTestId("devtools.left.panel");
    const left_panel_ext = try left_panel.style.ensureExtFallible(a);
    left_panel_ext.hit_roles = .{ .pointer = true, .scroll = true, .inspect = false };
    left_panel_ext.hit_behavior = .@"opaque";
    _ = try core.adoptChild(cx, a, left_panel, try buildSearchBar(cx, state));
    _ = try core.adoptChild(cx, a, left_panel, try mountTreeArea(cx, target, state));
    _ = try core.adoptChild(cx, a, left_panel, try mountStatsBar(cx, state, target));

    // Quiet splitter (8px breathing gap at rest, subtle hairline on hover/drag)
    _ = try core.adoptChild(cx, a, inspect_shell, try mountDevtoolsSplitter(cx, state));

    // Right panel: pinned Identity Bar + underline Sub-Tabs + scrollable Inspector body
    _ = try core.adoptChild(cx, a, inspect_shell, try mountDetails(cx, target, state));

    // Console shell (full-width sub-header + quiet log list + footer)
    const console_shell = try core.adoptChild(cx, a, stage, try mountConsoleShell(cx, target, state));
    console_shell.style.padding = .{ .top = top_inset, .right = 0, .bottom = 0, .left = 0 };
    console_shell.setTestId("devtools.console.shell");

    // Performance / Frame Profiler shell (scrolls smoothly under the progressive-blur header!)
    const perf_shell = try core.adoptChild(cx, a, stage, try mountPerformanceShell(cx, state));
    perf_shell.setTestId("devtools.performance.shell");

    // ── Layer 2: Progressive-blur frosted glass header backdrop (NSScrollPocket) ──
    const header_blur = try core.adoptChild(cx, a, stage, try core.box(cx, .{
        .position = .absolute,
        .width = .{ .grow = .{} },
        .height = .{ .px = top_inset },
    }, .{}));
    {
        const blur_ext = try header_blur.style.ensureExtFallible(a);
        blur_ext.inset = .{ .top = .{ .px = 0 }, .left = .{ .px = 0 }, .right = .{ .px = 0 } };
        try devtools_styles.applyProgressiveHeaderBlur(header_blur, a, t);
    }

    // ── Layer 3: Unified Floating Titlebar Header ──
    const header_overlay = try core.adoptChild(cx, a, stage, try core.box(cx, .{
        .position = .absolute,
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .fit = .{} },
    }, .{}));
    {
        const hov_ext = try header_overlay.style.ensureExtFallible(a);
        hov_ext.inset = .{ .top = .{ .px = 0 }, .left = .{ .px = 0 }, .right = .{ .px = 0 } };
    }
    _ = try core.adoptChild(cx, a, header_overlay, try buildHeader(cx, target, state.panel_opts, state));

    // ── Layer 4: Export Floating Popover + Tree Right-Click Context Menu ──
    const export_menu = try core.adoptChild(cx, a, stage, try buildExportMenu(cx, state));
    const ctx_menu = try core.adoptChild(cx, a, stage, try buildTreeContextMenuShell(cx, state));

    // Publish node pointers only after assembly success (fail: root freed, no dangling state pointers)
    state.sidebar_slot_node = sidebar_slot;
    state.left_panel_node = left_panel;
    state.inspect_shell_node = inspect_shell;
    state.perf_shell_node = perf_shell;
    state.console_shell_node = console_shell;
    state.header_blur_node = header_blur;
    state.export_menu_node = export_menu;
    state.ctx_menu_node = ctx_menu;
    state.last_pick_completed_seq = target.inspector.pick_completed_seq;
    state.last_source_feedback_seq = target.inspector.source_feedback_seq;
    if (target.inspector.selected_node_id != null) {
        state.tree_auto_scroll_center = true;
        state.last_target_selected_id = null;
    }
    syncShellVisibility(state);
    syncViewModeTabs(state);
}

/// Header theme toggle click: just set flag, actual switch next frame in root hook.
fn themeToggleEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = false;
    state.theme_toggle_pending = true;
    if (state.cx) |c| c.needs_redraw = true;
    return .handled;
}

fn setExportStatus(state: *DevToolsState, msg: []const u8) void {
    const dev_cx = state.cx orelse return;
    if (state.export_status_text) |node| {
        updateTextNode(state.allocator, node, "{s}", .{msg});
    }
    if (state.export_status_pill) |pill| {
        const want: core.Display = if (msg.len > 0) .flex else .none;
        if (pill.style.display != want) {
            pill.style.display = want;
            pill.markLayoutDirty();
        }
    }
    state.export_status_since = if (msg.len > 0)
        @import("zenit_time").Instant.now(dev_cx.io) catch null
    else
        null;
    dev_cx.needs_redraw = true;
}

fn clearExpiredExportStatus(state: *DevToolsState, dev_cx: *Cx) void {
    const since = state.export_status_since orelse return;
    const now = @import("zenit_time").Instant.now(dev_cx.io) catch return;
    if (now.since(since) >= export_status_ttl_ns) {
        state.export_status_since = null;
        if (state.export_status_text) |node| {
            updateTextNode(state.allocator, node, "", .{});
        }
        if (state.export_status_pill) |pill| {
            if (pill.style.display != .none) {
                pill.style.display = .none;
                pill.markLayoutDirty();
            }
        }
        dev_cx.needs_redraw = true;
    }
}

fn exportRootNodeId(target: *Cx) ?u32 {
    const root = target.root orelse return null;
    const sid = target.inspector.selected_node_id orelse return null;
    return if (findNodeById(root, sid) != null) sid else null;
}

fn copyPenAction(state: *DevToolsState) bool {
    const target = state.liveTarget() orelse return false;
    const dev_cx = state.cx orelse return false;
    const root_node_id = exportRootNodeId(target);

    var out = ui_tree_export.serializePenDocument(
        dev_cx.allocator,
        target,
        .{ .title = state.title },
        .{
            .root_node_id = root_node_id,
            .visible_only = true,
            .flatten = true,
        },
    ) catch {
        setExportStatus(state, "Copy failed");
        return false;
    };
    defer out.deinit(dev_cx.allocator);

    const sdk = dev_cx.system_sdk orelse target.system_sdk;
    if (core.platform_services.clipboardSetText(sdk, out.json)) {
        setExportStatus(state, if (root_node_id != null) "Pen node copied" else "Pen copied");
        return true;
    }
    setExportStatus(state, "Copy failed");
    return false;
}

fn exportUiJsonAction(state: *DevToolsState) bool {
    const target = state.liveTarget() orelse return false;
    const dev_cx = state.cx orelse return false;
    const root_node_id = exportRootNodeId(target);

    var out = ui_tree_export.serializeUITree(
        dev_cx.allocator,
        target,
        .{ .title = state.title },
        .{
            .root_node_id = root_node_id,
            .visible_only = true,
            .flatten = true,
        },
    ) catch {
        setExportStatus(state, "Export failed");
        return false;
    };
    defer out.deinit(dev_cx.allocator);

    const sdk = dev_cx.system_sdk orelse target.system_sdk;
    if (comptime !@import("zenit_environment").web_host) {
        if (core.platform_services.fileDialogAvailable(sdk)) {
            var name_buf: [64]u8 = undefined;
            const suggested = if (root_node_id) |sid|
                std.fmt.bufPrint(&name_buf, "zenit-node-{d}.ui.json", .{sid}) catch "zenit-ui.json"
            else
                "zenit-ui.json";
            var path_buf: [4096]u8 = undefined;
            const picked = core.platform_services.saveFilePanel(sdk, suggested, "", &path_buf) orelse {
                // User cancelled save dialog — keep header quiet.
                return false;
            };
            std.Io.Dir.cwd().writeFile(dev_cx.io, .{
                .sub_path = picked,
                .data = out.json,
            }) catch {
                setExportStatus(state, "Export failed");
                return false;
            };
            setExportStatus(state, "JSON exported");
            return true;
        }
    }

    // Fallback when native file dialog is unavailable (headless / web host).
    if (core.platform_services.clipboardSetText(sdk, out.json)) {
        setExportStatus(state, "JSON copied");
        return true;
    }
    setExportStatus(state, "Export failed");
    return false;
}

fn copyPenEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    _ = copyPenAction(state);
    return .handled;
}

fn exportUiJsonEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    _ = exportUiJsonAction(state);
    return .handled;
}

fn freePanelChildren(cx: *Cx, parent: *Node) void {
    while (parent.children.items.len > 0) {
        const child = parent.children.items[parent.children.items.len - 1];
        parent.removeChildRetained(child);
        cx.freeNode(child);
    }
}

/// Rebuild DevTools panel content for `next` theme tokens.
///
/// Panel most colors baked at build from cx.tokens (raw box/text no theme hook), cx.setTheme alone
/// refreshes components, so full rebuild: routine like detailsBeforeRender, break interaction refs,
/// unwire hook/scope pointers, dispose content scope, then detach/free children sequentially. Must call
/// from root before_render (tick runs root hook pre-recursion, child replace safe).
fn applyThemeRebuild(state: *DevToolsState, cx: *Cx, target: *Cx, root: *Node, next: *const theme.ThemeTokens) void {
    // Update `last_mounted_scheme` BEFORE `cx.setTheme(next)`: `setTheme` synchronously drains
    // theme effects / replay hooks and must never re-enter `applyThemeRebuild`.
    state.last_mounted_scheme = next.scheme;
    for (root.children.items) |child| cx.invalidateReferencesTo(child);
    for (root.children.items) |child| {
        hooks.invalidateSubtreeHookState(child);
        core.clearNodeScopes(child);
    }
    // details_scope is content scope's child, disposed together.
    state.details_scope = null;
    if (state.scope) |s| s.dispose();
    state.scope = null;
    state.clearMountedNodeRefs();
    freePanelChildren(cx, root);
    _ = state.arena.reset(.retain_capacity);
    // Edit-state Input already freed with old details, exit edit, avoid post-rebuild focus steal.
    clearEditingState(state);

    cx.setTheme(next);
    root.setBackground(next.tokens.color.bg_primary);

    // Diagnostic: rebuild fail worst case: "this frame panel empty"; root, hook still there, user
    // re-toggle or close/reopen DevTools recovers.
    state.scope = Scope.init(cx.allocator, state.root_scope.?, cx.owner) catch return;
    buildPanelContent(cx, target, state, root) catch {
        state.clearMountedNodeRefs();
        freePanelChildren(cx, root);
    };

    state.tree_dirty = true;
    state.tree_force_rebuild = true;
    state.last_tree_fingerprint = 0;
    state.details_dirty = true;
    state.stats_dirty = true;
    state.last_hovered_row = null;
    root.markLayoutDirty();
    root.markRenderDirty();
    root.markInteractionDirty();
}

/// Retain mode main update hook (runs pre-layout each frame)
fn devtoolsBeforeRender(root_node: *Node) void {
    const state: *DevToolsState = @ptrCast(@alignCast(root_node.meta.per_frame.hooks.slots.anim_state orelse return));
    const target = state.liveTarget() orelse return;
    if (state.cx) |dev_cx| {
        if (state.theme_toggle_pending) {
            state.theme_toggle_pending = false;
            const opts = state.panel_opts;
            const want_dark = dev_cx.tokens.scheme != .dark;
            if (opts.on_theme_toggle) |cb| {
                cb.call(cb.ctx, want_dark);
                if (dev_cx.tokens.scheme != state.last_mounted_scheme) {
                    applyThemeRebuild(state, dev_cx, target, root_node, dev_cx.tokens);
                }
            } else {
                const next = if (want_dark) opts.dark_theme else opts.light_theme;
                target.setTheme(next);
                target.needs_redraw = true;
                applyThemeRebuild(state, dev_cx, target, root_node, next);
            }
        } else if (dev_cx.tokens.scheme != state.last_mounted_scheme) {
            // Host changed appearance externally (e.g. Preferences or system dark mode).
            applyThemeRebuild(state, dev_cx, target, root_node, dev_cx.tokens);
        }
    }
    syncShellVisibility(state);
    const cx = state.cx;

    // Unconditional keepalive: DevTools passive observer, target render doesn't push wake (see
    // devtools_keepalive_ns note).
    // scheduleRedrawAfterNs internally merges by soonest deadline, re-schedule harmless;
    // Performance page overrides via perfBeforeRender higher frequency.
    if (cx) |dev_cx| {
        clearExpiredExportStatus(state, dev_cx);
        const poll_ns = switch (state.view_mode) {
            .console => console_keepalive_ns,
            .performance => perf_keepalive_ns,
            else => devtools_keepalive_ns,
        };
        dev_cx.scheduleRedrawAfterNs(poll_ns);
    }

    if (state.view_mode == .console) syncConsole(state, target);

    // Detect target window change
    var target_frame_changed = false;
    if (target.frame_count != state.last_seen_target_frame_count) {
        state.last_seen_target_frame_count = target.frame_count;
        state.stats_dirty = true;
        target_frame_changed = true;
        // details updates only on Render/Trace tabs each frame (real-time),
        // Layout/Style/State/Events only on selected node change (see syncTreeSelection)
        if (state.active_tab == .render or state.active_tab == .trace) {
            state.details_dirty = true;
        }
    }

    // Detect a freshly completed pick from the target window:
    // immediately switch to Elements tab, expand ancestors, and center the picked element in the tree!
    if (target.inspector.pick_completed_seq != state.last_pick_completed_seq) {
        state.last_pick_completed_seq = target.inspector.pick_completed_seq;
        state.export_menu_open = false;
        state.ctx_menu_open = false;
        if (state.view_mode != .elements) {
            applyViewMode(state, .elements);
            syncViewModeTabs(state);
        }
        state.tree_auto_scroll_center = true;
        state.last_target_selected_id = null;
        state.tree_dirty = true;
        state.tree_force_rebuild = true;
        state.details_dirty = true;
    }

    // Selected node change: expand ancestors + mark scroll needed
    if (state.view_mode == .elements or state.view_mode == .components) syncTreeSelection(state, target);

    // Hovered row change marks dirty: row slot content rebuilds on tree_dirty, hover changes render
    // result (goto button at row tail). No dirty = button appears only on next rebuild from other
    // cause, seems "click shows up".
    if (state.view_mode != .performance) {
        if (cx) |dev_cx| {
            const hovered_row = hoveredTreeRow(dev_cx);
            if (hovered_row != state.last_hovered_row) {
                state.last_hovered_row = hovered_row;
                state.tree_dirty = true;
                state.tree_force_rebuild = true;
            }
        }
    }

    // When only target.frame_count ticked (e.g. editor caret blink), refresh flat_rows and check
    // structural fingerprint so identical trees do NOT destroy/recreate VirtualList row slots
    // mid-hover or mid-click!
    const in_tree_view = state.view_mode == .elements or state.view_mode == .components;
    if (in_tree_view and (state.tree_dirty or target_frame_changed)) {
        rebuildFlatRows(state, target);
        const fp = computeTreeFingerprint(state, target);
        const changed = state.tree_force_rebuild or fp != state.last_tree_fingerprint;
        if (changed) {
            state.last_tree_fingerprint = fp;
            state.tree_force_rebuild = false;
            // Promote cx.hovered_node to the stable slot node BEFORE VirtualList.updateItemCount
            // calls clearSlotNode (which frees slot children). Otherwise hovering a row or clicking
            // its hover `yix ↗` chip drops cx.hovered_node to null and flickers off!
            if (cx) |dev_cx| {
                if (hoveredTreeRow(dev_cx)) |slot_node| {
                    dev_cx.hovered_node = slot_node;
                }
            }
            if (state.vl_state) |vl| {
                virtual_list_mod.updateItemCount(vl, state.flat_rows.items.len);
            }
            root_node.markInteractionDirty();
            root_node.markRenderDirty();
        }
        // auto-scroll to selected node (execute after rebuildFlatRows)
        if (state.tree_auto_scroll_pending) {
            applyTreeAutoScroll(state);
            root_node.markInteractionDirty();
        }
        syncViewModeTabs(state);
        state.tree_dirty = false;
    } else if (state.tree_dirty) {
        syncViewModeTabs(state);
        state.tree_dirty = false;
        state.tree_force_rebuild = false;
    }

    // Sync transient Elements/Components tree row hover to the target window highlight.
    // The App UI only highlights while actively hovering in Pick Mode or hovering a tree row;
    // selecting a row updates DevTools details without locking any highlight in the App UI.
    const next_tree_hover: ?u32 = if (in_tree_view and cx != null and !state.ctx_menu_open and !state.export_menu_open)
        hoveredTreeTargetNodeId(cx.?)
    else
        null;
    if (target.inspector.tree_hover_node_id != next_tree_hover) {
        target.inspector.tree_hover_node_id = next_tree_hover;
        if (next_tree_hover != null) target.inspector.enabled = true;
        target.needs_redraw = true;
    }

    // sync pick button active state via Button variant signal (ghost -> primary when pick_mode active)
    if (state.pick_btn_variant) |sig| {
        const want: button_mod.ButtonVariant = if (target.inspector.pick_mode) .primary else .ghost;
        if (sig.peek() != want) sig.set(want);
    }

    // sync Profiler contextual Recording pill in header right
    if (state.perf_rec_pill) |pill| {
        const want: core.Display = if (state.view_mode == .performance) .flex else .none;
        if (pill.style.display != want) {
            pill.style.display = want;
            pill.markLayoutDirty();
        }
    }

    // sync Export floating popover visibility
    if (state.export_menu_node) |menu| {
        const want: core.Display = if (state.export_menu_open) .flex else .none;
        if (menu.style.display != want) {
            menu.style.display = want;
            menu.markLayoutDirty();
        }
    }

    // sync Elements tree right-click context menu
    if (cx) |dev_cx| syncTreeContextMenu(dev_cx, target, state);

    // sync Console error badge in top segmented nav
    syncConsoleNavBadge(state, target);

    // mirror post-jump source feedback from target window shortcuts (⌘↵ / ⌥⌘↵) into header status pill
    if (target.inspector.source_feedback_seq != state.last_source_feedback_seq) {
        state.last_source_feedback_seq = target.inspector.source_feedback_seq;
        const fb = target.inspector.sourceFeedback();
        if (fb.len > 0) {
            setFeedbackStatus(state, target.inspector.source_feedback_ok, fb);
        }
    }

    // update stats bar
    if (state.stats_dirty) {
        updateStatsBarContent(state, target);
        // in performance mode stats_dirty cleared by perfBeforeRender
        // in non-performance mode clear here
        if (state.view_mode != .performance) {
            state.stats_dirty = false;
        }
    }

    // detail content updated in detailsBeforeRender
}

fn syncConsoleNavBadge(state: *DevToolsState, target: *Cx) void {
    const items_sig = state.view_mode_items_sig orelse return;
    if (target.console().revision() != state.console_revision) {
        syncConsole(state, target);
    }
    var err_count: usize = 0;
    for (state.console_events.items) |ev| {
        if (ev.level == .err) err_count += 1;
    }
    const next_badge: ?u32 = if (err_count > 0) @intCast(@min(err_count, 999)) else null;
    if (next_badge == state.console_nav_err_count) return;
    state.console_nav_err_count = next_badge;
    const next_slot: u1 = 1 - state.view_mode_items_slot;
    state.view_mode_items_bufs[next_slot] = makeViewModeTabItems(next_badge);
    state.view_mode_items_slot = next_slot;
    items_sig.set(&state.view_mode_items_bufs[next_slot]);
}

/// rebuild flattened tree row data (on persistent allocator)
fn rebuildFlatRows(state: *DevToolsState, target: *Cx) void {
    state.flat_rows.clearRetainingCapacity();
    const root = target.root orelse return;
    const filter = if (state.filter_len > 0) state.filter_buf[0..state.filter_len] else "";
    switch (state.view_mode) {
        .elements => flattenTreeElements(state, root, 0, filter),
        .components => flattenTreeComponents(state, root, 0, filter),
        .console => {},
        .performance => {}, // performance mode doesn't need tree rows
    }
}

/// Lightweight structural + interaction fingerprint of the visible tree so steady-state target
/// ticks (e.g. cursor blink) never needlessly destroy VirtualList slots mid-hover or mid-click.
fn computeTreeFingerprint(state: *const DevToolsState, target: *const Cx) u64 {
    var h: u64 = 0xcbf29ce484222325;
    const mix = struct {
        fn step(acc: *u64, v: u64) void {
            acc.* ^= v;
            acc.* *%= 0x100000001b3;
        }
    }.step;
    mix(&h, @backingInt(state.view_mode));
    mix(&h, state.flat_rows.items.len);
    mix(&h, target.inspector.selected_node_id orelse 0xFFFF_FFFF);
    mix(&h, target.inspector.hover_node_id orelse 0xFFFF_FFFE);
    mix(&h, if (state.last_hovered_row) |r| @intFromPtr(r) else 0);
    for (state.flat_rows.items) |entry| {
        mix(&h, entry.node.id);
        mix(&h, entry.depth);
        const flags: u64 = (@as(u64, @intFromBool(entry.has_children))) |
            (@as(u64, @intFromBool(entry.collapsed)) << 1) |
            (@as(u64, @intFromBool(entry.node.frame_state.state_bits.flags.inspect_pick_disabled)) << 2);
        mix(&h, flags);
        if (entry.node.getText()) |tp| {
            mix(&h, tp.content.len);
            if (tp.content.len > 0) mix(&h, tp.content[0]);
            if (tp.content.len > 1) mix(&h, tp.content[tp.content.len - 1]);
        }
    }
    return h;
}

/// update stats bar text content
fn updateStatsBarContent(state: *DevToolsState, target: *Cx) void {
    var stats = TreeStats{};
    if (target.root) |r| collectTreeStats(r, 0, &stats);
    const render_cmd_count = target.display_list.items.items.len;
    const signal_count = target.owner.signals.items.len;
    const effect_count = target.owner.effects.items.len;

    if (state.stats_nodes_text) |n| updateTextNode(state.allocator, n, "{d} nodes", .{stats.total_nodes});
    if (state.stats_depth_text) |n| updateTextNode(state.allocator, n, "· depth {d}", .{stats.max_depth});
    if (state.stats_cmds_text) |n| updateTextNode(state.allocator, n, "· {d} cmds", .{render_cmd_count});
    if (state.stats_se_text) |n| updateTextNode(state.allocator, n, "S:{d} E:{d}", .{ signal_count, effect_count });
    if (state.stats_frame_text) |n| updateTextNode(state.allocator, n, "F:{d}", .{target.frame_count});
}

fn updateTextNodeIfChanged(allocator: std.mem.Allocator, node: *Node, comptime fmt: []const u8, args: anytype) bool {
    if (node.getText()) |old| {
        var buf: [256]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, fmt, args) catch return false;
        if (std.mem.eql(u8, old.content, s)) return false;
        var tp = old;
        // Node.setText owns replacement of the old content and frees an old
        // owned allocation when the pointer changes. Do not pre-free here.
        setTextContent(allocator, &tp, s) catch return false;
        node.setText(tp);
        node.markLayoutDirty();
        return true;
    }
    return false;
}

fn updateTextNode(allocator: std.mem.Allocator, node: *Node, comptime fmt: []const u8, args: anytype) void {
    _ = updateTextNodeIfChanged(allocator, node, fmt, args);
}

fn replaceTextContent(allocator: std.mem.Allocator, t: *core.TextProps, src: []const u8) !void {
    if (t.owned and t.content.len > 0) {
        allocator.free(t.content);
    }
    try setTextContent(allocator, t, src);
}

/// Retain mode: mount inspect tree region (VirtualList, transparent over Liquid Glass sidebar)
fn mountTreeArea(cx: *Cx, target: *Cx, state: *DevToolsState) !*Node {
    _ = target;

    const wrapper = try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .min_height = 0,
        .overflow = .hidden,
    }, .{});
    errdefer cx.freeNode(wrapper);

    const vl = try virtual_list_mod.VirtualList(.{
        .item_count = state.flat_rows.items.len,
        .item_height = tree_row_height,
        .overscan = 8,
        .padding = Padding.symmetric(2, 6),
        .background = Color.TRANSPARENT,
    }).mountWithContext(state.scope.?, cx, @ptrCast(state), null, renderTreeRowRetained);

    vl.container.style.height = .{ .grow = .{} };
    vl.container.style.width = .{ .grow = .{} };
    _ = try core.adoptChild(cx, cx.allocator, wrapper, vl.container);
    (try vl.container.style.ensureExtFallible(cx.allocator)).min_height = 0;
    state.vl_state = vl.state;

    return wrapper;
}

fn mountPerformanceShell(cx: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const shell = try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .px = 0 },
        .background = p.canvas_bg,
    }, .{});
    errdefer cx.freeNode(shell);
    var perf_scroll = try ScrollArea(.{
        .padding = .{ .top = header_bar_height, .right = 0, .bottom = 20, .left = 0 },
        .background = p.canvas_bg,
    }).mount(state.scope.?, cx);
    _ = try core.adoptChild(cx, cx.allocator, shell, perf_scroll.container);
    perf_scroll.container.style.width = .{ .grow = .{} };
    perf_scroll.container.style.height = .{ .grow = .{} };
    perf_scroll.content.meta.per_frame.hooks.slots.anim_state = @ptrCast(state);
    perf_scroll.content.meta.per_frame.hooks.before_render.main = perfBeforeRender;
    state.perf_scroll_content = perf_scroll.content;
    try mountPerformancePanel(cx, perf_scroll.content, t, state);
    return shell;
}

const ConsoleFilterCtx = struct { state: *DevToolsState };
const ConsoleLevelCtx = struct { state: *DevToolsState, level: console_mod.Level };
const ConsoleSourceCtx = struct {
    cx: *Cx,
    source: ?console_mod.SourceLocation = null,
};

fn consoleSourceEvent(event: Event, context: ?*anyopaque) EventResult {
    const source_ctx: *ConsoleSourceCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const source = source_ctx.source orelse return .ignored;
    source_link.open(source_ctx.cx.allocator, source_ctx.cx.io, .{
        .file = source.file,
        .line = source.line,
        .col = source.column,
        .label = "console",
    }) catch {};
    return .stop;
}

fn mountConsoleShell(cx: *Cx, target: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const scope = state.scope.?;
    const a = cx.allocator;
    const shell = try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .px = 0 },
        .background = p.canvas_bg,
    }, .{});
    errdefer cx.freeNode(shell);

    // Full-width Console Sub-Header (0px top, 8px bottom, 12px horizontal, 1px bottom border — c3Br9y)
    const toolbar = try core.adoptChild(cx, a, shell, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 8,
        .width = .{ .grow = .{} },
        .height = .{ .fit = .{} },
        .flex_shrink = 0,
        .padding = .{ .top = 0, .right = 12, .bottom = 8, .left = 12 },
        .background = p.canvas_bg,
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
    }, .{}));
    toolbar.setTestId("devtools.console.toolbar");

    const clear_btn = try core.adoptChild(cx, a, toolbar, try Button(.{
        .label = "Clear",
        .icon_asset = system_icons.trash,
        .icon_size = 11,
        .variant = .ghost,
        .size = .xs,
        .on_click = Cx.handlerFrom(DevToolsState, state, clearConsolePanel),
        .base_style = .{
            .height = .{ .px = 24 },
            .padding = Padding.symmetric(0, 8),
            .background = p.input_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 6 },
            .text_color = p.fg_secondary,
            .font_size = 11,
            .font_weight = 500,
        },
        .hover_style = .{
            .background = p.pill_bg,
            .border_color = p.border_strong,
            .text_color = p.fg_primary,
        },
    }).mount(scope, cx));
    clear_btn.setTestId("devtools.console.clear");

    const filter_ctx = try allocScopeResource(scope, ConsoleFilterCtx);
    filter_ctx.* = .{ .state = state };
    const filter = try core.adoptChild(cx, a, toolbar, try Input(.{
        .placeholder = "Filter by message, scope, or file…",
        .value = state.console_filter_buf[0..state.console_filter_len],
        .size = .sm,
        .leading_icon_asset = svg_assets.common.search,
        .width = 320,
        .on_change = cx.on(ConsoleFilterCtx, filter_ctx, consoleFilterChanged),
    }).mount(scope, cx));
    filter.setTestId("devtools.console.filter");
    filter.style.width = .{ .grow = .{ .min = 120 } };
    filter.style.flex_shrink = 1;

    // Segmented level pills (quiet monochrome, subtle crimson text only on Error)
    const level_group = try core.adoptChild(cx, a, toolbar, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 2,
        .padding = Padding.all(2),
        .background = p.border_subtle,
        .border = .{ .radius = 6 },
    }, .{}));

    const levels = [_]struct { level: console_mod.Level, label: []const u8 }{
        .{ .level = .debug, .label = "Debug" },
        .{ .level = .log, .label = "Log" },
        .{ .level = .info, .label = "Info" },
        .{ .level = .warn, .label = "Warn" },
        .{ .level = .err, .label = "Error" },
    };
    var level_enabled: [state.console_level_enabled.len]?*Signal(bool) = @splat(null);
    inline for (levels) |item| {
        const ctx = try allocScopeResource(scope, ConsoleLevelCtx);
        ctx.* = .{ .state = state, .level = item.level };
        const bit: u8 = @as(u8, 1) << @intCast(@backingInt(item.level));
        const enabled = try scope.createSignal(bool, (state.console_level_mask & bit) != 0);
        const look = try scope.createMemo(core.BoxStyle, .{
            .enabled = enabled,
            .color = if (item.level == .err) p.err_fg else p.fg_secondary,
            .active_bg = p.canvas_bg,
            .hover_bg = p.pill_bg,
        }, struct {
            fn compute(c: anytype) core.BoxStyle {
                const on = c.enabled.get();
                return .{
                    .height = .{ .px = 20 },
                    .padding = Padding.symmetric(0, 7),
                    .border = .{ .radius = 4 },
                    .background = if (on) c.active_bg else Color.TRANSPARENT,
                    .opacity = if (on) 1.0 else 0.45,
                    .text_color = c.color,
                    .font_size = 10,
                    .font_weight = 500,
                };
            }
        }.compute);
        const button = try core.adoptChild(cx, a, level_group, try Button(.{
            .label = item.label,
            .variant = .ghost,
            .size = .xs,
            .on_click = Cx.handlerFrom(ConsoleLevelCtx, ctx, toggleConsoleLevel),
            .base_style = look,
            .hover_style = .{
                .background = p.pill_bg,
            },
        }).mount(scope, cx));
        button.setTestId("devtools.console.level");
        level_enabled[@backingInt(item.level)] = enabled;
    }

    const vl = try virtual_list_mod.VirtualList(.{
        .item_count = 0,
        .item_height = 32,
        .overscan = 12,
        .padding = Padding.ZERO,
        .background = p.canvas_bg,
    }).mountWithContext(scope, cx, @ptrCast(state), null, renderConsoleRow);
    _ = try core.adoptChild(cx, a, shell, vl.container);
    vl.container.style.width = .{ .grow = .{} };
    vl.container.style.height = .{ .grow = .{} };
    vl.container.setTestId("devtools.console.list");

    // Compact 24px Console Footer (c3Br9y)
    const status = try core.adoptChild(cx, a, shell, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .space_between,
        .width = .{ .grow = .{} },
        .height = .{ .px = 24 },
        .padding = Padding.symmetric(0, 12),
        .background = p.canvas_bg,
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 1, 0, 0, 0 },
        },
    }, .{}));
    const status_text = try core.adoptChild(cx, a, status, try core.text(cx, "0 messages", .{ .font_size = 10, .color = p.fg_secondary }));
    status_text.setTestId("devtools.console.status");
    _ = try core.adoptChild(cx, a, status, try core.text(cx, "Click any source link to open in editor", .{ .font_size = 10, .color = p.fg_muted }));

    state.console_filter_node = filter;
    state.console_toolbar_node = toolbar;
    for (level_enabled, 0..) |sig, i| state.console_level_enabled[i] = sig;
    state.console_vl_state = vl.state;
    state.console_status_text = status_text;
    _ = target;
    return shell;
}

fn clearConsolePanel(state: *DevToolsState) void {
    const target = state.liveTarget() orelse return;
    target.console().clear();
    clearConsoleMirror(state);
    state.console_cursor = 0;
    state.console_clear_generation +%= 1;
    rebuildConsoleFilter(state);
    if (state.cx) |cx| cx.needs_redraw = true;
}

fn consoleFilterChanged(ctx: *ConsoleFilterCtx, value: []const u8) void {
    const len = @min(value.len, ctx.state.console_filter_buf.len);
    @memcpy(ctx.state.console_filter_buf[0..len], value[0..len]);
    ctx.state.console_filter_len = @intCast(len);
    rebuildConsoleFilter(ctx.state);
    if (ctx.state.cx) |cx| cx.needs_redraw = true;
}

fn toggleConsoleLevel(ctx: *ConsoleLevelCtx) void {
    const bit: u8 = @as(u8, 1) << @intCast(@backingInt(ctx.level));
    ctx.state.console_level_mask ^= bit;
    syncConsoleLevelButtons(ctx.state);
    rebuildConsoleFilter(ctx.state);
    if (ctx.state.cx) |cx| cx.needs_redraw = true;
}

fn consoleLevelColor(t: *const theme.ThemeTokens, level: console_mod.Level) Color {
    const p = devtools_styles.palette(t);
    return switch (level) {
        .debug => p.fg_muted,
        .log => p.fg_muted,
        .info => p.fg_muted,
        .warn => p.warn_fg,
        .err => p.err_fg,
    };
}

fn syncConsoleLevelButtons(state: *DevToolsState) void {
    for (state.console_level_enabled, 0..) |maybe, index| {
        const enabled = maybe orelse continue;
        const bit: u8 = @as(u8, 1) << @intCast(index);
        enabled.set((state.console_level_mask & bit) != 0);
    }
}

fn syncConsole(state: *DevToolsState, target: *Cx) void {
    const console = target.console();
    const revision = console.revision();
    if (revision == state.console_revision) return;
    var evicted_total: u64 = 0;
    var dropped_total: u64 = 0;
    while (true) {
        var snapshot = console.snapshotSince(state.allocator, state.console_cursor, 1024) catch return;
        defer state.allocator.free(snapshot.events);
        if (snapshot.clear_generation != state.console_clear_generation or snapshot.gap) {
            clearConsoleMirror(state);
            state.console_clear_generation = snapshot.clear_generation;
        }

        var moved: usize = 0;
        for (snapshot.events) |event| {
            state.console_events.append(state.allocator, event) catch break;
            moved += 1;
            state.console_cursor = event.seq;
        }
        for (snapshot.events[moved..]) |*event| event.deinit(state.allocator);
        if (moved != snapshot.events.len) return;

        if (snapshot.oldest_seq != 0) {
            var remove_count: usize = 0;
            while (remove_count < state.console_events.items.len and state.console_events.items[remove_count].seq < snapshot.oldest_seq) : (remove_count += 1) {
                state.console_events.items[remove_count].deinit(state.allocator);
            }
            if (remove_count > 0) {
                const remain = state.console_events.items.len - remove_count;
                std.mem.copyForwards(console_mod.Event, state.console_events.items[0..remain], state.console_events.items[remove_count..]);
                state.console_events.items.len = remain;
            }
        }
        evicted_total = snapshot.evicted_total;
        dropped_total = snapshot.dropped_oom + snapshot.dropped_oversize;
        if (!snapshot.has_more) break;
    }
    state.console_revision = revision;
    rebuildConsoleFilter(state);
    updateConsoleStatus(state, evicted_total, dropped_total);
}

fn clearConsoleMirror(state: *DevToolsState) void {
    for (state.console_events.items) |*event| event.deinit(state.allocator);
    state.console_events.clearRetainingCapacity();
    state.console_filtered_indices.clearRetainingCapacity();
}

fn rebuildConsoleFilter(state: *DevToolsState) void {
    state.console_filtered_indices.clearRetainingCapacity();
    const filter = state.console_filter_buf[0..state.console_filter_len];
    for (state.console_events.items, 0..) |event, index| {
        const bit: u8 = @as(u8, 1) << @intCast(@backingInt(event.level));
        if ((state.console_level_mask & bit) == 0) continue;
        if (filter.len != 0 and !consoleContainsIgnoreCase(event.message, filter) and !consoleContainsIgnoreCase(event.scope, filter)) continue;
        state.console_filtered_indices.append(state.allocator, index) catch break;
    }
    if (state.console_vl_state) |vl| {
        const old_total = @as(f32, @floatFromInt(vl.item_count)) * vl.props.item_height;
        const old_max_scroll = @max(@as(f32, 0), old_total - vl.scroll_state.viewport_height);
        const was_following_tail = vl.item_count == 0 or
            vl.scroll_state.scroll_y >= old_max_scroll - vl.props.item_height * 1.5;
        virtual_list_mod.updateItemCount(vl, state.console_filtered_indices.items.len);
        if (was_following_tail and state.console_filtered_indices.items.len > 0) {
            virtual_list_mod.scrollToIndex(vl, state.console_filtered_indices.items.len - 1);
        }
    }
}

fn consoleContainsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        var equal = true;
        for (needle, 0..) |c, j| {
            if (std.ascii.toLower(haystack[i + j]) != std.ascii.toLower(c)) {
                equal = false;
                break;
            }
        }
        if (equal) return true;
    }
    return false;
}

fn updateConsoleStatus(state: *DevToolsState, evicted: u64, dropped: u64) void {
    const node = state.console_status_text orelse return;
    var warn_count: usize = 0;
    var err_count: usize = 0;
    for (state.console_events.items) |ev| {
        if (ev.level == .warn) warn_count += 1 else if (ev.level == .err) err_count += 1;
    }
    if (evicted > 0 or dropped > 0) {
        updateTextNode(state.allocator, node, "{d} / {d} messages · {d} warnings · {d} errors · evicted {d} · dropped {d}", .{
            state.console_filtered_indices.items.len,
            state.console_events.items.len,
            warn_count,
            err_count,
            evicted,
            dropped,
        });
    } else {
        updateTextNode(state.allocator, node, "{d} messages · {d} warnings · {d} errors", .{
            state.console_filtered_indices.items.len,
            warn_count,
            err_count,
        });
    }
}

fn renderConsoleRow(slot: *Node, filtered_index: usize, cx: *Cx, user_context: ?*anyopaque) void {
    const state: *DevToolsState = @ptrCast(@alignCast(user_context orelse return));
    if (filtered_index >= state.console_filtered_indices.items.len) return;
    const event_index = state.console_filtered_indices.items[filtered_index];
    if (event_index >= state.console_events.items.len) return;
    const event = &state.console_events.items[event_index];
    const t = cx.tokens;
    const p = devtools_styles.palette(t);

    const source_ctx: *ConsoleSourceCtx = if (slot.behavior.events.event_context) |ptr|
        @ptrCast(@alignCast(ptr))
    else blk: {
        const ctx = allocScopeResource(state.scope orelse return, ConsoleSourceCtx) catch return;
        slot.behavior.events.event_context = ctx;
        slot.behavior.events.on_event = consoleSourceEvent;
        break :blk ctx;
    };
    source_ctx.* = .{ .cx = cx, .source = event.source };
    slot.setCursor(if (event.source != null) .pointer else .default);

    slot.setTestId("devtools.console.row");
    slot.style.direction = .row;
    slot.style.align_items = .center;
    slot.style.width = .{ .grow = .{} };
    slot.style.gap = 8;
    slot.style.padding = .{
        .top = 0,
        .right = 12,
        .bottom = 0,
        .left = @as(f32, @floatFromInt(event.group_depth)) * 14,
    };
    slot.style.border = .{
        .width = 0,
        .color = p.border_subtle,
        .side_widths = .{ 0, 0, 1, 0 },
    };
    // Quiet monochrome: ONLY Error gets soft crimson wash; Warn gets 2px left accent only; Info/Log pure canvas!
    slot.setBackground(if (event.level == .err) p.err_bg else p.canvas_bg);

    // 2px semantic left edge bar (transparent for Info/Log/Debug, muted amber for Warn, crimson for Err)
    const edge_color = switch (event.level) {
        .warn => p.warn_edge,
        .err => p.err_edge,
        else => Color.TRANSPARENT,
    };
    const edge = core.box(cx, .{
        .width = .{ .px = 2 },
        .height = .{ .grow = .{} },
        .flex_shrink = 0,
        .background = edge_color,
    }, .{}) catch return;
    slot.appendChild(cx.allocator, edge) catch return;

    // Sequence / timestamp column
    var seq_buf: [20]u8 = undefined;
    const seq_str = std.fmt.bufPrint(&seq_buf, "#{d:0>4}", .{event.seq}) catch "#0000";
    const seq_node = inlineText(cx, seq_str, p.fg_muted, 9.5) catch return;
    seq_node.style.width = .{ .px = 42 };
    seq_node.style.flex_shrink = 0;
    slot.appendChild(cx.allocator, seq_node) catch return;

    // Compact level tag
    const level_color = consoleLevelColor(t, event.level);
    const level = core.text(cx, event.level.label(), .{
        .font_size = 9.5,
        .font_weight = 600,
        .color = level_color,
    }) catch return;
    level.style.width = .{ .px = 36 };
    level.style.flex_shrink = 0;
    slot.appendChild(cx.allocator, level) catch return;

    if (event.scope.len > 0) {
        const scope_text = core.text(cx, event.scope, .{
            .font_size = 9.5,
            .font_weight = 500,
            .color = p.fg_secondary,
        }) catch return;
        const scope_badge = core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .height = .{ .px = 18 },
            .padding = Padding.symmetric(0, 6),
            .background = p.pill_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 4 },
            .flex_shrink = 0,
        }, .{scope_text}) catch return;
        slot.appendChild(cx.allocator, scope_badge) catch return;
    }

    const message = core.text(cx, event.message, .{
        .font_size = 11.5,
        .color = if (event.level == .err) p.err_fg else p.fg_primary,
    }) catch return;
    message.setTestId("devtools.console.message");
    message.style.width = .{ .grow = .{} };
    message.style.overflow = .hidden;
    slot.appendChild(cx.allocator, message) catch return;

    if (event.source) |source| {
        const basename = std.fs.path.basename(source.file);
        var buf: [160]u8 = undefined;
        const label = std.fmt.bufPrint(&buf, "{s}:{d} ↗", .{ basename, source.line }) catch basename;
        const source_node = inlineText(cx, label, p.fg_muted, 10) catch return;
        source_node.style.flex_shrink = 0;
        slot.appendChild(cx.allocator, source_node) catch return;
    }
}

fn syncShellVisibility(state: *DevToolsState) void {
    const show_perf = state.view_mode == .performance;
    const show_console = state.view_mode == .console;
    const show_inspect = !show_perf and !show_console;
    // Per-hook timing only on performance panel open, normal frames skip double clock read per hook
    @import("core").internal.tick.g_profile_hooks = show_perf;
    if (state.inspect_shell_node) |node| {
        setShellVisible(node, show_inspect);
    }
    if (state.console_shell_node) |node| {
        setShellVisible(node, show_console);
    }
    if (state.perf_shell_node) |node| {
        setShellVisible(node, show_perf);
    }
}

fn setShellVisible(node: *Node, visible: bool) void {
    const want_display: core.Display = if (visible) .flex else .none;
    if (node.style.display != want_display) {
        node.style.display = want_display;
        node.markLayoutDirty();
    }
    if (visible) {
        if (!isGrowHeight(node)) {
            node.style.height = .{ .grow = .{} };
            node.markSizingDirty();
        }
        node.setHitTestVisible(true);
        node.setOpacity(1);
    } else {
        if (!isZeroHeight(node)) {
            node.style.height = .{ .px = 0 };
            node.markSizingDirty();
        }
        node.setHitTestVisible(false);
        node.setOpacity(0);
    }
}

fn isGrowHeight(node: *Node) bool {
    return switch (node.style.height) {
        .grow => true,
        else => false,
    };
}

fn isZeroHeight(node: *Node) bool {
    return switch (node.style.height) {
        .px => |v| @abs(v) <= 0.01,
        else => false,
    };
}

/// Frame Profiler v2 (dhARl): 4-col borderless KPI strip, full-width 64-bucket slate + amber-spike
/// timeline, and 2-col Phase Breakdown + Engine Work Counters.
fn mountPerformancePanel(cx: *Cx, container: *Node, t: *const theme.ThemeTokens, state: *DevToolsState) !void {
    const a = cx.allocator;
    const p = devtools_styles.palette(t);

    // ── 1. 4-Column Borderless KPI Strip ──
    const kpi_strip = try core.adoptChild(cx, a, container, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .padding = Padding.symmetric(12, 8),
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
    }, .{}));

    const kpi1 = try mountKpiColumn(cx, kpi_strip, "LIVE FPS", "0", "Target 60 Hz", p, true);
    kpi1.val.setTestId("devtools.perf.fps");
    state.perf_fps_text = kpi1.val;
    state.perf_kpi_fps_sub = kpi1.sub;

    const kpi2 = try mountKpiColumn(cx, kpi_strip, "FRAME TIME", "0.00 ms", "Layout 0 us · Render 0 us", p, true);
    kpi2.val.setTestId("devtools.perf.timing");
    state.perf_timing_text = kpi2.val;
    state.perf_kpi_time_sub = kpi2.sub;

    const kpi3 = try mountKpiColumn(cx, kpi_strip, "RETAINED CACHE", "100.0%", "0 hits · 0 misses", p, true);
    kpi3.val.setTestId("devtools.perf.cache");
    state.perf_cache_text = kpi3.val;
    state.perf_kpi_cache_sub = kpi3.sub;

    const kpi4 = try mountKpiColumn(cx, kpi_strip, "SCENE BUDGET", "0", "0 cmds · 0 redraws", p, false);
    kpi4.val.setTestId("devtools.perf.summary");
    state.perf_summary_text = kpi4.val;
    state.perf_kpi_scene_sub = kpi4.sub;

    // ── 2. Page Content Body ──
    const body = try core.adoptChild(cx, a, container, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .padding = .{ .top = 0, .right = 20, .bottom = 20, .left = 20 },
    }, .{}));

    // Full-Width 64-Bucket Frame Timeline Section
    const timeline_sec = try core.adoptChild(cx, a, body, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .gap = 8,
        .padding = Padding.symmetric(16, 0),
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
    }, .{}));

    const tl_head = try core.adoptChild(cx, a, timeline_sec, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .justify = .space_between,
        .align_items = .center,
    }, .{}));
    _ = try core.adoptChild(cx, a, tl_head, try core.text(cx, "Frame Duration Timeline (Last 6.4s · 64 Buckets)", .{
        .font_size = 11.5,
        .font_weight = 600,
        .color = p.fg_primary,
    }));

    const tl_legend = try core.adoptChild(cx, a, tl_head, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 10,
    }, .{}));
    try appendLegendDot(cx, tl_legend, p.bar_gpu, "Healthy", p.fg_muted);
    try appendLegendDot(cx, tl_legend, p.spike_amber, "Over budget", p.fg_muted);
    const target_line = try core.adoptChild(cx, a, tl_legend, try core.text(cx, "16.7ms budget (60 Hz)", .{
        .font_size = 10,
        .color = p.fg_muted,
    }));
    state.perf_target_text = target_line;

    // Full-width 64-bucket bar chart stage
    const bar_container = try core.adoptChild(cx, a, timeline_sec, try core.box(cx, .{
        .width = .{ .grow = .{} },
        .height = .{ .px = 124 },
        .direction = .row,
        .align_items = .end,
        .gap = 3,
        .background = p.surface_subtle,
        .padding = Padding.symmetric(8, 10),
        .border = .{ .width = 1, .color = p.border, .radius = 8 },
    }, .{}));
    state.perf_bar_container = bar_container;

    var i: u32 = 0;
    while (i < perf_chart_sample_count) : (i += 1) {
        const bar = try core.adoptChild(cx, a, bar_container, try core.box(cx, .{
            .width = .{ .grow = .{} },
            .height = .{ .px = 3 },
            .background = p.bar_idle,
            .border = .{ .radius = 2 },
        }, .{}));
        state.perf_bars[i] = bar;
    }

    // ── 3. Bottom 2-Column Split (Phase Breakdown + Engine Work Counters) ──
    const bottom_split = try core.adoptChild(cx, a, body, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .gap = 32,
        .padding = .{ .top = 16, .right = 0, .bottom = 0, .left = 0 },
    }, .{}));

    // Left: Frame Phase Breakdown
    const phase_col = try core.adoptChild(cx, a, bottom_split, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .gap = 10,
    }, .{}));
    _ = try core.adoptChild(cx, a, phase_col, try core.text(cx, "Frame Phase Breakdown", .{
        .font_size = 11.5,
        .font_weight = 600,
        .color = p.fg_primary,
    }));
    const phase_names = [_][]const u8{
        "Render & DisplayList",
        "Flexbox Layout Pass",
        "Total CPU Frame",
    };
    const phase_colors = [_]Color{ p.fg_primary, p.bar_gpu, p.bar_render };
    for (phase_names, 0..) |pname, pi| {
        const prow = try core.adoptChild(cx, a, phase_col, try core.box(cx, .{
            .direction = .column,
            .width = .{ .grow = .{} },
            .gap = 4,
        }, .{}));
        const phead = try core.adoptChild(cx, a, prow, try core.box(cx, .{
            .direction = .row,
            .width = .{ .grow = .{} },
            .justify = .space_between,
            .align_items = .center,
        }, .{}));
        _ = try core.adoptChild(cx, a, phead, try core.text(cx, pname, .{ .font_size = 11, .color = p.fg_secondary }));
        const pval = try core.adoptChild(cx, a, phead, try core.text(cx, "0 us", .{ .font_size = 11, .font_weight = 600, .color = p.fg_primary }));
        const track = try core.adoptChild(cx, a, prow, try core.box(cx, .{
            .direction = .row,
            .width = .{ .grow = .{} },
            .height = .{ .px = 5 },
            .background = p.border_subtle,
            .border = .{ .radius = 3 },
            .overflow = .hidden,
        }, .{}));
        const fill = try core.adoptChild(cx, a, track, try core.box(cx, .{
            .width = .{ .px = 4 },
            .height = .{ .grow = .{} },
            .background = phase_colors[pi],
            .border = .{ .radius = 3 },
        }, .{}));
        state.perf_phase_vals[pi] = pval;
        state.perf_phase_fills[pi] = fill;
    }

    // Right: Interaction & Engine Work Counters
    const counter_col = try core.adoptChild(cx, a, bottom_split, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .gap = 2,
    }, .{}));
    const counter_head = try core.adoptChild(cx, a, counter_col, try core.text(cx, "Interaction & Engine Work Counters", .{
        .font_size = 11.5,
        .font_weight = 600,
        .color = p.fg_primary,
    }));
    counter_head.setMargin(.{ .bottom = 6 });
    counter_head.setTestId("devtools.perf.interaction");
    state.perf_interaction_text = counter_head;

    const counter_labels = [_][]const u8{
        "Hit Tests",
        "Mouse Move Hit Tests",
        "Registry Resolves",
        "Focus Rebuilds",
        "Interaction Full / Partial",
    };
    for (counter_labels, 0..) |clbl, ci| {
        const crow = try core.adoptChild(cx, a, counter_col, try core.box(cx, .{
            .direction = .row,
            .width = .{ .grow = .{} },
            .height = .{ .px = 26 },
            .justify = .space_between,
            .align_items = .center,
            .border = .{
                .width = 0,
                .color = p.border_subtle,
                .side_widths = .{ 0, 0, 1, 0 },
            },
        }, .{}));
        _ = try core.adoptChild(cx, a, crow, try core.text(cx, clbl, .{ .font_size = 11, .color = p.fg_secondary }));
        const cval = try core.adoptChild(cx, a, crow, try core.text(cx, "0", .{ .font_size = 11, .font_weight = 600, .color = p.fg_primary }));
        state.perf_counter_vals[ci] = cval;
    }

    state.perf_mounted = true;
}

const KpiColumnRefs = struct {
    val: *Node,
    sub: *Node,
};

fn mountKpiColumn(
    cx: *Cx,
    row: *Node,
    title: []const u8,
    initial_val: []const u8,
    initial_sub: []const u8,
    p: devtools_styles.Palette,
    right_divider: bool,
) !KpiColumnRefs {
    const a = cx.allocator;
    const col = try core.adoptChild(cx, a, row, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .flex_basis = 0,
        .min_width = 0,
        .overflow = .hidden,
        .gap = 3,
        .padding = Padding.symmetric(2, 12),
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, if (right_divider) 1 else 0, 0, 0 },
        },
    }, .{}));
    _ = try core.adoptChild(cx, a, col, try core.text(cx, title, .{
        .font_size = 9.5,
        .font_weight = 600,
        .color = p.fg_muted,
    }));
    const val = try core.adoptChild(cx, a, col, try core.text(cx, initial_val, .{
        .font_size = 20,
        .font_weight = 700,
        .color = p.fg_primary,
    }));
    const sub = try core.adoptChild(cx, a, col, try core.text(cx, initial_sub, .{
        .font_size = 10,
        .color = p.fg_muted,
    }));
    return .{ .val = val, .sub = sub };
}

fn appendLegendDot(cx: *Cx, row: *Node, swatch_color: Color, label: []const u8, fg: Color) !void {
    const a = cx.allocator;
    const item = try core.adoptChild(cx, a, row, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 4,
    }, .{}));
    _ = try core.adoptChild(cx, a, item, try core.box(cx, .{
        .width = .{ .px = 7 },
        .height = .{ .px = 7 },
        .background = swatch_color,
        .border = .{ .radius = 2 },
    }, .{}));
    _ = try core.adoptChild(cx, a, item, try core.text(cx, label, .{
        .font_size = 10,
        .color = fg,
    }));
}

fn perfTogglePauseEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.perf_paused = !state.perf_paused;
    if (state.cx) |c| c.needs_redraw = true;
    return .handled;
}

fn perfResetEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.perf_live_fps = @splat(-1.0);
    state.perf_live_head = 0;
    state.perf_bucket_start = null;
    if (state.cx) |c| c.needs_redraw = true;
    return .handled;
}

/// Performance panel on_before_render, incremental update (don't destroy/rebuild nodes)
fn perfBeforeRender(content_node: *Node) void {
    const state: *DevToolsState = @ptrCast(@alignCast(content_node.meta.per_frame.hooks.slots.anim_state orelse return));
    if (state.view_mode != .performance) return;
    if (!state.perf_mounted) return;
    const target = state.liveTarget() orelse return;
    const cx = state.cx orelse return;
    const t = cx.tokens;
    const p = devtools_styles.palette(t);

    // Sync contextual Recording pill visual state
    if (state.perf_rec_dot) |dot| {
        dot.setBackground(if (state.perf_paused) p.fg_muted else p.err_edge);
    }
    if (state.perf_rec_label) |lbl| {
        _ = updateTextNodeIfChanged(cx.allocator, lbl, "{s}", .{if (state.perf_paused) "Paused" else "Recording"});
    }

    if (state.perf_paused) return;

    cx.scheduleRedrawAfterNs(perf_keepalive_ns);

    const now_inst: ?@import("zenit_time").Instant = @import("zenit_time").Instant.now(cx.io) catch null;
    if (target.frame_count != state.perf_seen_frame_count or state.perf_last_frame_change == null) {
        state.perf_seen_frame_count = target.frame_count;
        state.perf_last_frame_change = now_inst;
    }
    const target_idle = blk: {
        const last = state.perf_last_frame_change orelse break :blk false;
        const now = now_inst orelse break :blk false;
        break :blk now.since(last) > perf_idle_indicator_ns;
    };

    if (now_inst) |now| {
        if (state.perf_bucket_start) |bucket_start| {
            const dt_ns = now.since(bucket_start);
            if (dt_ns >= perf_bucket_ns) {
                const frames = target.frame_count -% state.perf_bucket_frames;
                const fps_val: f32 = if (frames == 0)
                    0.0
                else
                    @as(f32, @floatFromInt(frames)) * 1.0e9 / @as(f32, @floatFromInt(dt_ns));
                state.perf_live_fps[state.perf_live_head] = fps_val;
                state.perf_live_head = (state.perf_live_head + 1) % perf_chart_sample_count;
                state.perf_bucket_start = now;
                state.perf_bucket_frames = target.frame_count;
            }
        } else {
            state.perf_bucket_start = now;
            state.perf_bucket_frames = target.frame_count;
        }
    }

    const current_fps = liveCurrentFps(state);
    const refresh_hz = @max(1.0, target.display_refresh_hz);
    const target_ms: f32 = @floatCast(1000.0 / @as(f64, @floatCast(refresh_hz)));

    // KPI 1: LIVE FPS (always crisp primary ink for healthy; muted on idle)
    if (state.perf_fps_text) |n| {
        if (target_idle) {
            _ = updateTextNodeIfChanged(cx.allocator, n, "Idle", .{});
        } else {
            _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{current_fps});
        }
        if (n.getText()) |old| {
            const next_color = if (target_idle) p.fg_muted else p.fg_primary;
            if (!Color.eql(old.color, next_color)) {
                var tp = old;
                tp.color = next_color;
                n.setText(tp);
                n.markRenderDirty();
            }
        }
    }
    if (state.perf_kpi_fps_sub) |n| {
        if (target_idle) {
            _ = updateTextNodeIfChanged(cx.allocator, n, "Power-save idle · {d:.0} Hz display", .{refresh_hz});
        } else {
            _ = updateTextNodeIfChanged(cx.allocator, n, "{d:.0} Hz target · steady", .{refresh_hz});
        }
    }

    // KPI 2: FRAME TIME
    const perf = target.perf;
    const cpu_total_us = perf.layout_us + perf.render_us;
    const cpu_ms = @as(f32, @floatFromInt(cpu_total_us)) / 1000.0;
    if (state.perf_timing_text) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d:.2} ms", .{cpu_ms});
    }
    if (state.perf_kpi_time_sub) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "Budget {d:.1}ms · L {d}us / R {d}us", .{
            target_ms, perf.layout_us, perf.render_us,
        });
    }

    // KPI 3: RETAINED CACHE
    const total_cache = perf.render_cache_hit + perf.render_cache_miss;
    const hit_pct: f32 = if (total_cache > 0)
        @as(f32, @floatFromInt(perf.render_cache_hit)) * 100.0 / @as(f32, @floatFromInt(total_cache))
    else
        100.0;
    if (state.perf_cache_text) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d:.1}%", .{hit_pct});
    }
    if (state.perf_kpi_cache_sub) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d} hits · {d} misses", .{
            perf.render_cache_hit, perf.render_cache_miss,
        });
    }

    // KPI 4: SCENE BUDGET
    var stats = TreeStats{};
    if (target.root) |r| collectTreeStats(r, 0, &stats);
    const cmds = target.display_list.items.items.len;
    if (state.perf_summary_text) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{stats.total_nodes});
    }
    if (state.perf_kpi_scene_sub) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d} cmds · {d} streak", .{ cmds, perf.continuous_redraw_frames });
    }

    if (state.perf_target_text) |n| {
        _ = updateTextNodeIfChanged(cx.allocator, n, "{d:.1}ms budget ({d:.0} Hz)", .{ target_ms, refresh_hz });
    }

    // Full-width 64-bucket timeline: calm monochrome slate for healthy frames, warm Amber ONLY for spikes!
    var i: u32 = 0;
    while (i < perf_chart_sample_count) : (i += 1) {
        if (state.perf_bars[i]) |bar| {
            const val = state.perf_live_fps[(state.perf_live_head + @as(usize, i)) % perf_chart_sample_count];
            var bar_h: f32 = 3.0;
            var bar_color = p.bar_idle;
            if (val > 0) {
                const frame_ms = 1000.0 / val;
                bar_h = @max(6.0, @min(104.0, (frame_ms / target_ms) * 44.0));
                bar_color = if (frame_ms > target_ms * 1.15) p.spike_amber else p.bar_gpu;
            }
            const old_h = switch (bar.style.height) {
                .px => |v| v,
                else => 0,
            };
            if (@abs(old_h - bar_h) > 0.01) {
                bar.style.height = .{ .px = bar_h };
                bar.markSizingDirty();
            }
            bar.setBackground(bar_color);
        }
    }

    // Phase Breakdown bars (charcoal gradient proportional to max phase)
    const phase_us = [_]u64{ perf.render_us, perf.layout_us, cpu_total_us };
    const max_us: f32 = @floatFromInt(@max(@as(u64, 1), @max(cpu_total_us, 1000)));
    for (phase_us, 0..) |us, pi| {
        if (state.perf_phase_vals[pi]) |vn| {
            _ = updateTextNodeIfChanged(cx.allocator, vn, "{d} us", .{us});
        }
        if (state.perf_phase_fills[pi]) |fn_bar| {
            const ratio = std.math.clamp(@as(f32, @floatFromInt(us)) / max_us, 0.02, 1.0);
            const px_w = @max(@as(f32, 4.0), ratio * 260.0);
            fn_bar.style.width = .{ .px = px_w };
            fn_bar.markSizingDirty();
        }
    }

    // Engine Work Counters table
    if (state.perf_counter_vals[0]) |n| _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{perf.hit_test_count});
    if (state.perf_counter_vals[1]) |n| _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{perf.mouse_move_hit_test_count});
    if (state.perf_counter_vals[2]) |n| _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{perf.registry_resolve_count});
    if (state.perf_counter_vals[3]) |n| _ = updateTextNodeIfChanged(cx.allocator, n, "{d}", .{perf.focus_rebuild_count});
    if (state.perf_counter_vals[4]) |n| _ = updateTextNodeIfChanged(cx.allocator, n, "{d} / {d}", .{
        perf.interaction_full_rebuild_count, perf.interaction_partial_rebuild_count,
    });

    state.stats_dirty = false;
}

/// VirtualList render callback (retain mode, VirtualList manages slot lifetime)
/// The tree-row slot mouse is over, or null. Walks up from hovered node (pointer usually lands on
/// row text/glyph child).
fn hoveredTreeRow(cx: *Cx) ?*Node {
    var cur: ?*Node = cx.hovered_node;
    var guard: usize = 0;
    while (cur) |n| {
        if (n.testId()) |tid| {
            if (std.mem.eql(u8, tid, tree_row_test_id)) return n;
        }
        if (guard >= 64) return null; // Guard vs abnormal deep/cycle parent chain
        guard += 1;
        cur = n.parent;
    }
    return null;
}

/// Target node id of the Elements/Components tree row currently under the pointer, or null.
fn hoveredTreeTargetNodeId(cx: *Cx) ?u32 {
    const slot = hoveredTreeRow(cx) orelse return null;
    const ptr = slot.behavior.events.event_context orelse return null;
    const row_ctx: *const RowCtx = @ptrCast(@alignCast(ptr));
    return row_ctx.node_id;
}

/// Whether `candidate` is `root` or sits inside it, hovering a row's text or
/// glyph should count as hovering the row.
fn isSelfOrAncestor(root: *Node, candidate: *Node) bool {
    var cur: ?*Node = candidate;
    var guard: usize = 0;
    while (cur) |n| {
        if (n == root) return true;
        if (guard >= 64) return false; // Guard vs abnormal deep/cycle parent chain
        guard += 1;
        cur = n.parent;
    }
    return false;
}

/// Each slot child was create then append, append fail orphaned child; changed all to adoptChild
/// (append fail it self-frees).
fn renderTreeRowRetained(node: *Node, index: usize, cx: *Cx, user_context: ?*anyopaque) void {
    const state: *DevToolsState = @ptrCast(@alignCast(user_context orelse return));
    if (index >= state.flat_rows.items.len) return;
    const entry = state.flat_rows.items[index];
    const target = state.liveTarget() orelse return;

    const t = cx.tokens;
    const s = devtools_styles.palette(t);
    const tree_node = entry.node;

    const is_selected = target.inspector.selected_node_id != null and target.inspector.selected_node_id.? == tree_node.id;
    const is_target_hovered = target.inspector.hover_node_id != null and target.inspector.hover_node_id.? == tree_node.id;
    const was_hovered_child = if (cx.hovered_node) |h| isSelfOrAncestor(node, h) else false;
    const row_hovered = was_hovered_child or state.last_hovered_row == node;

    // Preserve hover on the stable slot node BEFORE freeing its child nodes so hovering never flickers
    // and clicking the hover `yix ↗` chip never drops out mid-click!
    if (was_hovered_child) {
        cx.hovered_node = node;
    }

    const row_bg = if (is_selected)
        s.row_selected_bg
    else if (row_hovered or is_target_hovered)
        s.row_hover_bg
    else
        Color.TRANSPARENT;

    // Progressive compact indent: 11px/level up to depth 8, then 5px/level capped at depth 20,
    // keeping deeply nested app trees readable inside the 328px floating glass sidebar.
    const d_primary: f32 = @floatFromInt(@min(entry.depth, 8));
    const d_extra: f32 = if (entry.depth > 8) @floatFromInt(@min(entry.depth - 8, 12)) else 0;
    const left_indent: f32 = 6.0 + d_primary * 11.0 + d_extra * 5.0;

    node.style.position = .relative;
    node.style.direction = .row;
    node.style.justify = .start;
    node.style.align_items = .center;
    node.style.gap = 5;
    node.style.padding = .{ .left = left_indent, .right = 6, .top = 0, .bottom = 0 };
    // Clean rounded pill fill with ZERO border thickness -> no curved crescent, ZERO rightward shift!
    node.style.border = .{ .width = 0, .color = Color.TRANSPARENT, .radius = 6 };
    node.style.overflow = .hidden;
    node.setBackgroundRaw(row_bg);
    node.style.width = .{ .grow = .{} };
    node.style.cursor = .pointer;
    node.setTestId(tree_row_test_id);
    freePanelChildren(cx, node);

    // Expander: crisp Lucide chevron (14x20 hit area, no shift on select or panel resize)
    if (entry.has_children) {
        const exp_box = core.box(cx, .{
            .width = .{ .px = 14 },
            .height = .{ .px = 20 },
            .align_items = .center,
            .justify = .center,
            .flex_shrink = 0,
            .cursor = .pointer,
        }, .{}) catch return;
        const chev_asset = if (entry.collapsed) svg_assets.common.chevron_right else svg_assets.common.chevron_down;
        const chev = core.icon(cx, chev_asset, .{
            .width = .{ .px = 11 },
            .height = .{ .px = 11 },
        }) catch {
            cx.freeNode(exp_box);
            return;
        };
        _ = chev.setTint(if (is_selected) s.row_selected_accent else s.fg_muted);
        _ = core.adoptChild(cx, cx.allocator, exp_box, chev) catch {
            cx.freeNode(exp_box);
            return;
        };
        _ = core.adoptChild(cx, cx.allocator, node, exp_box) catch return;
    } else {
        _ = core.adoptChild(cx, cx.allocator, node, cx.createNode(.spacer, .{
            .width = .{ .px = 14 },
            .height = .{ .px = 12 },
            .flex_shrink = 0,
        }) catch return) catch return;
    }

    // Quiet monochrome <tag> + subtle neutral CompPill (NO bold jump on selection, NO shrink on panel resize!)
    if (state.view_mode == .components) {
        if (tree_node.component_name) |comp_name| {
            const comp_node = core.text(cx, comp_name, .{
                .font_size = 11,
                .color = if (is_selected) s.row_selected_fg else s.fg_primary,
                .font_weight = 500,
            }) catch return;
            comp_node.style.flex_shrink = 0;
            _ = core.adoptChild(cx, cx.allocator, node, comp_node) catch return;
        }
    } else {
        var tag_buf: [32]u8 = undefined;
        const tag_label = std.fmt.bufPrint(&tag_buf, "<{s}>", .{@tagName(tree_node.tag)}) catch @tagName(tree_node.tag);
        const tag_node = inlineText(cx, tag_label, if (is_selected) s.fg_primary else s.fg_primary, 11) catch return;
        tag_node.style.flex_shrink = 0;
        _ = core.adoptChild(cx, cx.allocator, node, tag_node) catch return;

        if (tree_node.component_name) |comp_name| {
            const pill = core.box(cx, .{
                .direction = .row,
                .align_items = .center,
                .gap = 4,
                .height = .{ .px = 16 },
                .padding = Padding.symmetric(0, 5),
                .background = s.component_pill_bg,
                .border = .{ .width = 1, .color = s.component_pill_border, .radius = 3 },
                .flex_shrink = 0,
            }, .{}) catch return;
            const comp_txt = core.text(cx, comp_name, .{
                .font_size = 10,
                .color = s.component_label,
                .font_weight = 500,
            }) catch {
                cx.freeNode(pill);
                return;
            };
            comp_txt.style.flex_shrink = 0;
            _ = core.adoptChild(cx, cx.allocator, pill, comp_txt) catch {
                cx.freeNode(pill);
                return;
            };
            _ = core.adoptChild(cx, cx.allocator, node, pill) catch return;
        }
    }

    // Text preview (muted monochrome normally; subtle accent on selected row)
    if (tree_node.getText()) |tp| {
        if (tp.content.len > 0) {
            const preview = tp.content[0..@min(tp.content.len, 24)];
            var preview_buf: [32]u8 = undefined;
            const preview_str = std.fmt.bufPrint(&preview_buf, "\"{s}\"", .{preview}) catch "";
            const preview_node = inlineText(
                cx,
                preview_str,
                if (is_selected) s.row_selected_fg else s.text_preview,
                10.5,
            ) catch return;
            preview_node.style.flex_shrink = 0;
            _ = core.adoptChild(cx, cx.allocator, node, preview_node) catch return;
        }
    }

    // ID (quiet muted mono)
    var id_buf: [16]u8 = undefined;
    const id_str = std.fmt.bufPrint(&id_buf, "#{d}", .{tree_node.id}) catch "";
    const id_node = inlineText(cx, id_str, s.fg_muted, 9.5) catch return;
    id_node.style.flex_shrink = 0;
    _ = core.adoptChild(cx, cx.allocator, node, id_node) catch return;

    if (tree_node.frame_state.state_bits.flags.inspect_pick_disabled) {
        const pick_off_node = inlineText(cx, "pick-off", s.warn_fg, 9) catch return;
        pick_off_node.style.flex_shrink = 0;
        _ = core.adoptChild(cx, cx.allocator, node, pick_off_node) catch return;
    }

    // Right-pinned hover quick actions (copy component, goto-source).
    // Positioned `absolute` on the right edge so they occupy zero flow space,
    // never reflow or shift tree node indentation, and stay visible on narrow panels.
    const has_site = if (tree_node.sourceSite()) |site| site.hasPrimary() else false;
    const comp_name_opt = tree_node.component_name;
    const has_comp_src = if (comp_name_opt) |name| (source_link.isConfigured() and source_link.has(name)) else false;
    const has_any_src = has_site or has_comp_src or nodeHasAnySourceHint(tree_node);
    if (row_hovered and (comp_name_opt != null or has_any_src)) resolve_actions: {
        const chip_bg = if (t.scheme == .dark) t.tokens.color.bg_tertiary else t.tokens.color.bg_primary;
        const actions_bar = core.box(cx, .{
            .position = .absolute,
            .direction = .row,
            .align_items = .center,
            .gap = 4,
            .height = .{ .px = tree_row_height },
        }, .{}) catch break :resolve_actions;
        var actions_owned = true;
        defer if (actions_owned) cx.freeNode(actions_bar);
        const actions_ext = actions_bar.style.ensureExtFallible(cx.allocator) catch break :resolve_actions;
        actions_ext.inset = .{ .top = .{ .px = 0 }, .right = .{ .px = 4 } };

        if (comp_name_opt) |comp_name| {
            const cbtn = buildTreeCopyComponentButton(cx, state, tree_node.id, comp_name, s, chip_bg) catch break :resolve_actions;
            _ = core.adoptChild(cx, cx.allocator, actions_bar, cbtn) catch break :resolve_actions;
        }

        if (has_any_src) {
            const btn = core.box(cx, .{
                .direction = .row,
                .align_items = .center,
                .gap = 3,
                .height = .{ .px = 18 },
                .padding = Padding.symmetric(0, 6),
                .background = chip_bg,
                .border = .{ .width = 1, .color = s.border_strong, .radius = 4 },
                .cursor = .pointer,
                .flex_shrink = 0,
            }, .{}) catch break :resolve_actions;
            var btn_owned = true;
            defer if (btn_owned) cx.freeNode(btn);
            btn.setTestId("devtools.tree.goto_source");
            const btn_lbl = inlineText(cx, if (has_site) "yix ↗" else "src ↗", s.fg_secondary, 9.5) catch break :resolve_actions;
            btn_lbl.style.flex_shrink = 0;
            _ = core.adoptChild(cx, cx.allocator, btn, btn_lbl) catch break :resolve_actions;

            state.goto_ctx = .{
                .state = state,
                .node_id = tree_node.id,
                .action = .goto_source,
                .component_name = comp_name_opt,
            };
            btn.behavior.events.event_context = &state.goto_ctx;
            btn.behavior.events.on_event = rowEvent;
            btn_owned = false;
            _ = core.adoptChild(cx, cx.allocator, actions_bar, btn) catch break :resolve_actions;
        }

        actions_owned = false;
        _ = core.adoptChild(cx, cx.allocator, node, actions_bar) catch break :resolve_actions;
    }

    // Click event, reuse slot node's existing event_context, avoid per-rebuild alloc leak
    if (node.behavior.events.event_context) |old_ptr| {
        const old: *RowCtx = @ptrCast(@alignCast(old_ptr));
        old.* = .{ .state = state, .node_id = tree_node.id, .action = .select };
    } else {
        const scope = state.scope orelse return;
        const row_ctx = allocScopeResource(scope, RowCtx) catch return;
        row_ctx.* = .{ .state = state, .node_id = tree_node.id, .action = .select };
        node.behavior.events.event_context = row_ctx;
    }
    node.behavior.events.on_event = rowEvent;

    if (entry.has_children and node.children.items.len > 0) {
        const expander_node = node.children.items[0];
        if (node.meta.per_frame.hooks.slots.focus_ring_anim) |old_ptr| {
            const old: *RowCtx = @ptrCast(@alignCast(old_ptr));
            old.* = .{ .state = state, .node_id = tree_node.id, .action = .toggle, .is_currently_collapsed = entry.collapsed };
            expander_node.behavior.events.event_context = old_ptr;
        } else {
            const scope = state.scope orelse return;
            const toggle_ctx = allocScopeResource(scope, RowCtx) catch return;
            toggle_ctx.* = .{ .state = state, .node_id = tree_node.id, .action = .toggle, .is_currently_collapsed = entry.collapsed };
            node.meta.per_frame.hooks.slots.focus_ring_anim = toggle_ctx;
            expander_node.behavior.events.event_context = toggle_ctx;
        }
        expander_node.behavior.events.on_event = rowEvent;
    }
}

/// Compact 28px footer stats inside the floating Liquid Glass sidebar (GQaOt)
fn mountStatsBar(cx: *Cx, state: *DevToolsState, target: *Cx) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const bar = try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .space_between,
        .width = .{ .grow = .{} },
        .height = .{ .px = 28 },
        .padding = Padding.symmetric(0, 12),
        .background = Color.TRANSPARENT,
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 1, 0, 0, 0 },
        },
        .flex_shrink = 0,
    }, .{});
    errdefer cx.freeNode(bar);
    const a = cx.allocator;

    const left_grp = try core.adoptChild(cx, a, bar, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 5,
    }, .{}));
    const nodes_text = try core.adoptChild(cx, a, left_grp, try core.text(cx, "0 nodes", .{ .font_size = 10, .color = p.fg_muted, .use_monospace_font = true }));
    const depth_text = try core.adoptChild(cx, a, left_grp, try core.text(cx, "· depth 0", .{ .font_size = 10, .color = p.fg_muted, .use_monospace_font = true }));
    const cmds_text = try core.adoptChild(cx, a, left_grp, try core.text(cx, "· 0 cmds", .{ .font_size = 10, .color = p.fg_muted, .use_monospace_font = true }));

    const right_grp = try core.adoptChild(cx, a, bar, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .flex_shrink = 0,
    }, .{}));
    const se_text = try core.adoptChild(cx, a, right_grp, try core.text(cx, "S:0 E:0", .{ .font_size = 10, .color = p.fg_muted, .use_monospace_font = true }));
    const frame_slot = try core.adoptChild(cx, a, right_grp, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .end,
        .min_width = 48,
        .flex_shrink = 0,
    }, .{}));
    const frame_text = try core.adoptChild(cx, a, frame_slot, try core.text(cx, "F:0", .{ .font_size = 10, .color = p.fg_muted, .use_monospace_font = true }));

    state.stats_nodes_text = nodes_text;
    state.stats_depth_text = depth_text;
    state.stats_cmds_text = cmds_text;
    state.stats_se_text = se_text;
    state.stats_frame_text = frame_text;

    updateStatsBarContent(state, target);
    return bar;
}

/// Right Inspector Body (GQaOt): pinned Node Identity Bar (40px) + underline Sub-Tabs (34px) + scrollable body
fn mountDetails(cx: *Cx, target: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    _ = target;

    const wrapper = try core.box(cx, .{
        .position = .relative,
        .direction = .column,
        .width = .{ .grow = .{} },
        .height = .{ .grow = .{} },
        .background = p.canvas_bg,
        .overflow = .hidden,
    }, .{});
    errdefer cx.freeNode(wrapper);
    wrapper.setTestId("devtools.details.panel");

    // Pinned 40px Selected Node Identity Bar (<Component> › tag #id + [YIX Lxx:xx ↗] [YSS Lxx ↗])
    const id_bar = try core.adoptChild(cx, a, wrapper, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .space_between,
        .width = .{ .grow = .{} },
        .height = .{ .px = 40 },
        .gap = 12,
        .padding = Padding.symmetric(0, 12),
        .background = p.canvas_bg,
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
        .flex_shrink = 0,
    }, .{}));
    id_bar.setTestId("devtools.details.identity");
    _ = try core.adoptChild(cx, a, id_bar, try core.text(cx, "No selection", .{
        .font_size = 12,
        .font_weight = 500,
        .color = p.fg_muted,
    }));

    _ = try core.adoptChild(cx, a, wrapper, try buildTabBar(cx, state));

    var content_scroll = try ScrollArea(.{
        .padding = Padding.ZERO,
        .background = p.canvas_bg,
    }).mount(state.scope.?, cx);
    _ = try core.adoptChild(cx, a, wrapper, content_scroll.container);
    content_scroll.container.style.height = .{ .grow = .{} };
    content_scroll.container.style.width = .{ .grow = .{} };

    state.details_identity_bar = id_bar;
    state.details_content = content_scroll.content;
    content_scroll.content.meta.per_frame.hooks.slots.anim_state = @ptrCast(state);
    content_scroll.content.meta.per_frame.hooks.before_render.main = detailsBeforeRender;
    return wrapper;
}

const DirectSourceJumpCtx = struct {
    cx: *Cx,
    state: *DevToolsState,
    file: []const u8,
    line: u32,
    col: u32,
    label: []const u8,
};

fn setFeedbackStatus(state: *DevToolsState, ok: bool, msg: []const u8) void {
    if (state.export_status_text) |status_node| {
        if (status_node.getText()) |old| {
            if (state.cx) |dev_cx| {
                const pal = devtools_styles.palette(dev_cx.tokens);
                var tp = old;
                tp.color = if (ok) pal.fg_secondary else pal.warn_fg;
                status_node.setText(tp);
            }
        }
    }
    setExportStatus(state, msg);
}

fn openResolvedWithFeedback(state: *DevToolsState, cx: *Cx, resolved: source_link.Resolved) void {
    source_link.open(cx.allocator, cx.io, resolved) catch {
        setFeedbackStatus(state, false, "Failed to open editor");
        return;
    };
    var buf: [160]u8 = undefined;
    const base = std.fs.path.basename(resolved.file);
    const msg = if (resolved.col > 1)
        std.fmt.bufPrint(&buf, "Opened {s}:{d}:{d}", .{ base, resolved.line, resolved.col }) catch "Opened"
    else
        std.fmt.bufPrint(&buf, "Opened {s}:{d}", .{ base, resolved.line }) catch "Opened";
    setFeedbackStatus(state, true, msg);
}

fn directSourceJumpEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *DirectSourceJumpCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const alloc = ctx.cx.allocator;
    if (source_link.resolveSourcePath(alloc, ctx.cx.io, ctx.file)) |abs| {
        defer alloc.free(abs);
        openResolvedWithFeedback(ctx.state, ctx.cx, .{
            .file = abs,
            .line = ctx.line,
            .col = if (ctx.col > 0) ctx.col else 1,
            .label = ctx.label,
        });
    } else |_| {
        setFeedbackStatus(ctx.state, false, "Source file not found under the configured source roots");
    }
    return .stop;
}

const ComponentSourceJumpCtx = struct {
    cx: *Cx,
    state: *DevToolsState,
    component_name: []const u8,
};

fn componentSourceJumpEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *ComponentSourceJumpCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const alloc = ctx.cx.allocator;
    const loc = source_link.resolveWithIo(alloc, ctx.cx.io, ctx.component_name) catch {
        setFeedbackStatus(ctx.state, false, "Source file unavailable");
        return .stop;
    };
    if (loc) |resolved| {
        defer alloc.free(resolved.file);
        openResolvedWithFeedback(ctx.state, ctx.cx, resolved);
    } else {
        setFeedbackStatus(ctx.state, false, "Source file unavailable");
    }
    return .stop;
}

fn syncDetailsQuickActions(_: *Cx, state: *DevToolsState, selected: ?*Node) void {
    const excluded = if (selected) |n| n.frame_state.state_bits.flags.inspect_pick_disabled else false;
    if (state.details_pick_exclude_variant) |sig| {
        const want: button_mod.ButtonVariant = if (excluded) .danger else .secondary;
        if (sig.peek() != want) sig.set(want);
    }
    if (state.details_pick_exclude_disabled) |sig| {
        const want = selected == null;
        if (sig.peek() != want) sig.set(want);
    }
}

fn buildTreeCopyComponentButton(
    cx: *Cx,
    state: *DevToolsState,
    node_id: u32,
    comp_name: []const u8,
    s: devtools_styles.Palette,
    chip_bg: Color,
) !*Node {
    const btn = try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .center,
        .width = .{ .px = 18 },
        .height = .{ .px = 18 },
        .background = chip_bg,
        .border = .{ .width = 1, .color = s.border_strong, .radius = 4 },
        .cursor = .pointer,
        .flex_shrink = 0,
    }, .{});
    errdefer cx.freeNode(btn);
    btn.setTestId("devtools.tree.copy_component");
    const icon = try core.icon(cx, system_icons.copy, .{
        .width = .{ .px = 10 },
        .height = .{ .px = 10 },
    });
    _ = icon.setTint(s.fg_secondary);
    _ = try core.adoptChild(cx, cx.allocator, btn, icon);
    state.copy_comp_ctx = .{
        .state = state,
        .node_id = node_id,
        .action = .copy_component,
        .component_name = comp_name,
    };
    btn.behavior.events.event_context = &state.copy_comp_ctx;
    btn.behavior.events.on_event = rowEvent;
    return btn;
}

fn copyTextWithFeedback(state: *DevToolsState, cx: *Cx, text: []const u8) void {
    if (text.len == 0) return;
    _ = core.platform_services.clipboardSetText(cx.system_sdk, text);
    var msg_buf: [160]u8 = undefined;
    const preview = if (text.len > 48) text[0..48] else text;
    const suffix: []const u8 = if (text.len > 48) "…" else "";
    const msg = std.fmt.bufPrint(&msg_buf, "Copied {s}{s}", .{ preview, suffix }) catch "Copied";
    setFeedbackStatus(state, true, msg);
    cx.needs_redraw = true;
}

const HoverCopyRevealCtx = struct {
    cx: *Cx,
    wrap: *Node,
    copy_btn: *Node,
    rest_bg: Color,
    hover_bg: Color,
    /// Optional click-to-copy payload when clicking anywhere on the wrapper copies its text.
    copy_state: ?*DevToolsState = null,
    copy_text: []const u8 = "",
};

fn hoverCopyRevealEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *HoverCopyRevealCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_enter => {
            ctx.wrap.setBackgroundRaw(ctx.hover_bg);
            ctx.wrap.markRenderDirty();
            if (ctx.copy_btn.style.display != .flex) {
                ctx.copy_btn.style.display = .flex;
                ctx.copy_btn.markSizingDirty();
            }
            ctx.cx.needs_redraw = true;
            return .ignored;
        },
        .mouse_leave => {
            ctx.wrap.setBackgroundRaw(ctx.rest_bg);
            ctx.wrap.markRenderDirty();
            if (ctx.copy_btn.style.display != .none) {
                ctx.copy_btn.style.display = .none;
                ctx.copy_btn.markSizingDirty();
            }
            ctx.cx.needs_redraw = true;
            return .ignored;
        },
        .mouse_down => |md| {
            if (md.button != .left) return .ignored;
            if (ctx.copy_state) |st| {
                if (ctx.copy_text.len > 0) {
                    copyTextWithFeedback(st, ctx.cx, ctx.copy_text);
                    return .stop;
                }
            }
            return .ignored;
        },
        else => return .ignored,
    }
}

const CopyDetailsTextCtx = struct {
    cx: *Cx,
    state: *DevToolsState,
    text: []const u8,
};

fn copyDetailsTextEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *CopyDetailsTextCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => |md| {
            if (md.button != .left) return .ignored;
            copyTextWithFeedback(ctx.state, ctx.cx, ctx.text);
            return .stop;
        },
        else => return .ignored,
    }
}

fn attachHoverCopyToValue(
    cx: *Cx,
    wrap: *Node,
    rest_bg: Color,
    value: []const u8,
    test_id: []const u8,
) !void {
    if (value.len == 0) return;
    const state = getState(cx) catch return;
    const scope = state.details_scope orelse state.scope orelse return;
    const p = devtools_styles.palette(cx.tokens);

    const copy_btn = try core.adoptChild(cx, cx.allocator, wrap, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .center,
        .width = .{ .px = 16 },
        .height = .{ .px = 16 },
        .border = .{ .radius = 3 },
        .cursor = .pointer,
        .flex_shrink = 0,
        .display = .none,
    }, .{}));
    copy_btn.setTestId(test_id);
    const icon = try core.icon(cx, system_icons.copy, .{
        .width = .{ .px = 10 },
        .height = .{ .px = 10 },
    });
    _ = icon.setTint(p.fg_muted);
    _ = try core.adoptChild(cx, cx.allocator, copy_btn, icon);

    const owned = scopeOwnedText(scope, value);
    const hover_ctx = try allocScopeResource(scope, HoverCopyRevealCtx);
    hover_ctx.* = .{
        .cx = cx,
        .wrap = wrap,
        .copy_btn = copy_btn,
        .rest_bg = rest_bg,
        .hover_bg = p.row_hover_bg,
        .copy_state = state,
        .copy_text = owned,
    };
    wrap.style.cursor = .pointer;
    wrap.behavior.events.on_event = hoverCopyRevealEvent;
    wrap.behavior.events.event_context = hover_ctx;

    const copy_ctx = try allocScopeResource(scope, CopyDetailsTextCtx);
    copy_ctx.* = .{ .cx = cx, .state = state, .text = owned };
    copy_btn.behavior.events.on_event = copyDetailsTextEvent;
    copy_btn.behavior.events.event_context = copy_ctx;
}

fn rebuildIdentityBar(cx: *Cx, state: *DevToolsState, selected: ?*Node) !void {
    syncDetailsQuickActions(cx, state, selected);
    const bar = state.details_identity_bar orelse return;
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;

    for (bar.children.items) |child| cx.invalidateReferencesTo(child);
    freePanelChildren(cx, bar);

    const node = selected orelse {
        _ = try core.adoptChild(cx, a, bar, try core.text(cx, "Select an element to inspect", .{
            .font_size = 12,
            .color = p.fg_muted,
        }));
        bar.markLayoutDirty();
        return;
    };

    // Left: <ComponentName> › tag #id (clips safely so right source pills never overflow off-screen)
    const left = try core.adoptChild(cx, a, bar, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .width = .{ .grow = .{} },
        .flex_shrink = 1,
        .overflow = .hidden,
    }, .{}));
    const details_scope = state.details_scope orelse state.scope.?;
    if (node.component_name) |comp_name| {
        const comp_wrap = try core.adoptChild(cx, a, left, try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .gap = 4,
            .height = .{ .px = 22 },
            .padding = .{ .top = 0, .bottom = 0, .left = 4, .right = 4 },
            .border = .{ .radius = 4 },
            .flex_shrink = 0,
        }, .{}));
        comp_wrap.setTestId("devtools.identity.component");

        var cbuf: [80]u8 = undefined;
        const cstr = std.fmt.bufPrint(&cbuf, "<{s}>", .{comp_name}) catch comp_name;
        const ct = try inlineText(cx, cstr, p.fg_primary, 12);
        if (ct.getText()) |old| {
            var tp = old;
            tp.font_weight = 600;
            ct.setText(tp);
        }
        ct.style.flex_shrink = 0;
        _ = try core.adoptChild(cx, a, comp_wrap, ct);

        const copy_btn = try core.adoptChild(cx, a, comp_wrap, try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .justify = .center,
            .width = .{ .px = 18 },
            .height = .{ .px = 18 },
            .background = p.pill_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 4 },
            .cursor = .pointer,
            .flex_shrink = 0,
            .display = .none,
        }, .{}));
        copy_btn.setTestId("devtools.identity.copy_component");
        const copy_icon = try core.icon(cx, system_icons.copy, .{
            .width = .{ .px = 11 },
            .height = .{ .px = 11 },
        });
        _ = copy_icon.setTint(p.fg_secondary);
        _ = try core.adoptChild(cx, a, copy_btn, copy_icon);

        const owned_name = scopeOwnedText(details_scope, comp_name);
        const hover_ctx = try allocScopeResource(details_scope, HoverCopyRevealCtx);
        hover_ctx.* = .{
            .cx = cx,
            .wrap = comp_wrap,
            .copy_btn = copy_btn,
            .rest_bg = Color.TRANSPARENT,
            .hover_bg = p.row_hover_bg,
        };
        comp_wrap.behavior.events.on_event = hoverCopyRevealEvent;
        comp_wrap.behavior.events.event_context = hover_ctx;

        const copy_ctx = try allocScopeResource(details_scope, CopyDetailsTextCtx);
        copy_ctx.* = .{ .cx = cx, .state = state, .text = owned_name };
        copy_btn.behavior.events.on_event = copyDetailsTextEvent;
        copy_btn.behavior.events.event_context = copy_ctx;

        _ = try core.adoptChild(cx, a, left, try core.text(cx, "›", .{ .font_size = 11, .color = p.fg_muted }));
    }
    const tag_t = try inlineText(cx, @tagName(node.tag), p.fg_primary, 12);
    if (tag_t.getText()) |old| {
        var tp = old;
        tp.font_weight = 600;
        tag_t.setText(tp);
    }
    tag_t.style.flex_shrink = 0;
    _ = try core.adoptChild(cx, a, left, tag_t);

    var id_buf: [20]u8 = undefined;
    const id_str = std.fmt.bufPrint(&id_buf, "#{d}", .{node.id}) catch "#0";
    const id_owned = state.frameAlloc().dupe(u8, id_str) catch "#0";
    const id_tag = try core.adoptChild(cx, a, left, try Tag(.{
        .label = id_owned,
        .color = .neutral,
        .size = .sm,
    }).mount(details_scope, cx));
    id_tag.style.flex_shrink = 0;

    // Right: clickable [YIX L29:13 ↗] · [YSS L68 ↗] · [ZIG L214 ↗] source jump pills (ohvIt Entry 1)
    const right = try core.adoptChild(cx, a, bar, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .flex_shrink = 0,
    }, .{}));
    var has_yix_pill = false;
    var has_yss_pill = false;
    var has_zig_pill = false;

    // 1) Own YIX + YSS chips from node.sourceSite()
    if (node.sourceSite()) |site| {
        if (site.hasPrimary()) {
            has_yix_pill = true;
            var yix_buf: [48]u8 = undefined;
            const yix_loc = if (site.col > 0)
                std.fmt.bufPrint(&yix_buf, "L{d}:{d} ↗", .{ site.line, site.col }) catch "↗"
            else
                std.fmt.bufPrint(&yix_buf, "L{d} ↗", .{site.line}) catch "↗";
            const chip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                .direction = .row,
                .align_items = .center,
                .gap = 4,
                .height = .{ .px = 22 },
                .padding = Padding.symmetric(0, 7),
                .background = p.pill_bg,
                .border = .{ .width = 1, .color = p.border, .radius = 5 },
                .cursor = .pointer,
            }, .{}));
            chip.setTestId("devtools.source.yix");
            const k = try inlineText(cx, "YIX", p.locator_prefix, 9.5);
            if (k.getText()) |old| {
                var tp = old;
                tp.font_weight = 700;
                k.setText(tp);
            }
            _ = try core.adoptChild(cx, a, chip, k);
            _ = try core.adoptChild(cx, a, chip, try inlineText(cx, yix_loc, p.fg_primary, 10));
            const jctx = try allocScopeResource(details_scope, DirectSourceJumpCtx);
            jctx.* = .{ .cx = cx, .state = state, .file = site.file, .line = site.line, .col = site.col, .label = "yix" };
            chip.behavior.events.on_event = directSourceJumpEvent;
            chip.behavior.events.event_context = jctx;
        }
        if (site.hasStyle()) {
            has_yss_pill = true;
            var yss_buf: [32]u8 = undefined;
            const yss_loc = std.fmt.bufPrint(&yss_buf, "L{d} ↗", .{site.style_line}) catch "↗";
            const chip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                .direction = .row,
                .align_items = .center,
                .gap = 4,
                .height = .{ .px = 22 },
                .padding = Padding.symmetric(0, 7),
                .background = p.pill_bg,
                .border = .{ .width = 1, .color = p.border, .radius = 5 },
                .cursor = .pointer,
            }, .{}));
            chip.setTestId("devtools.source.yss");
            const k = try inlineText(cx, "YSS", p.fg_secondary, 9.5);
            if (k.getText()) |old| {
                var tp = old;
                tp.font_weight = 700;
                k.setText(tp);
            }
            _ = try core.adoptChild(cx, a, chip, k);
            _ = try core.adoptChild(cx, a, chip, try inlineText(cx, yss_loc, p.fg_secondary, 10));
            const jctx = try allocScopeResource(details_scope, DirectSourceJumpCtx);
            jctx.* = .{ .cx = cx, .state = state, .file = site.style_file, .line = site.style_line, .col = 1, .label = "yss" };
            chip.behavior.events.on_event = directSourceJumpEvent;
            chip.behavior.events.event_context = jctx;
        }
    }

    // 2) Ancestor YIX / YSS fallback when node itself has no SourceSite
    if (!has_yix_pill) {
        var cur_anc: ?*Node = node.parent;
        while (cur_anc) |anc| : (cur_anc = anc.parent) {
            if (anc.sourceSite()) |anc_site| {
                if (anc_site.hasPrimary()) {
                    has_yix_pill = true;
                    var anc_buf: [48]u8 = undefined;
                    const anc_loc = if (anc_site.col > 0)
                        std.fmt.bufPrint(&anc_buf, "L{d}:{d} ↗", .{ anc_site.line, anc_site.col }) catch "↗"
                    else
                        std.fmt.bufPrint(&anc_buf, "L{d} ↗", .{anc_site.line}) catch "↗";
                    const chip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                        .direction = .row,
                        .align_items = .center,
                        .gap = 4,
                        .height = .{ .px = 22 },
                        .padding = Padding.symmetric(0, 7),
                        .background = p.pill_bg,
                        .border = .{ .width = 1, .color = p.border, .radius = 5 },
                        .cursor = .pointer,
                    }, .{}));
                    chip.setTestId("devtools.source.yix");
                    const k = try inlineText(cx, "YIX", p.fg_muted, 9.5);
                    if (k.getText()) |old| {
                        var tp = old;
                        tp.font_weight = 700;
                        k.setText(tp);
                    }
                    _ = try core.adoptChild(cx, a, chip, k);
                    _ = try core.adoptChild(cx, a, chip, try inlineText(cx, anc_loc, p.fg_secondary, 10));
                    const jctx = try allocScopeResource(details_scope, DirectSourceJumpCtx);
                    jctx.* = .{ .cx = cx, .state = state, .file = anc_site.file, .line = anc_site.line, .col = anc_site.col, .label = "yix" };
                    chip.behavior.events.on_event = directSourceJumpEvent;
                    chip.behavior.events.event_context = jctx;
                    if (!has_yss_pill and anc_site.hasStyle()) {
                        has_yss_pill = true;
                        var yss_buf: [32]u8 = undefined;
                        const yss_loc = std.fmt.bufPrint(&yss_buf, "L{d} ↗", .{anc_site.style_line}) catch "↗";
                        const schip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                            .direction = .row,
                            .align_items = .center,
                            .gap = 4,
                            .height = .{ .px = 22 },
                            .padding = Padding.symmetric(0, 7),
                            .background = p.pill_bg,
                            .border = .{ .width = 1, .color = p.border, .radius = 5 },
                            .cursor = .pointer,
                        }, .{}));
                        schip.setTestId("devtools.source.yss");
                        _ = try core.adoptChild(cx, a, schip, try inlineText(cx, "YSS", p.fg_muted, 9.5));
                        _ = try core.adoptChild(cx, a, schip, try inlineText(cx, yss_loc, p.fg_secondary, 10));
                        const sctx = try allocScopeResource(details_scope, DirectSourceJumpCtx);
                        sctx.* = .{ .cx = cx, .state = state, .file = anc_site.style_file, .line = anc_site.style_line, .col = 1, .label = "yss" };
                        schip.behavior.events.on_event = directSourceJumpEvent;
                        schip.behavior.events.event_context = sctx;
                    }
                    break;
                }
            }
        }
    }

    // 3) ZIG chip (ohvIt Entry 1: shown alongside YIX/YSS when component_index or non-plumbing DWARF Zig site exists!)
    {
        var cur_anc: ?*Node = node;
        while (cur_anc) |anc| : (cur_anc = anc.parent) {
            if (anc.component_name) |cn| {
                if (source_link.isConfigured()) {
                    if (source_link.peekEntry(cn)) |entry| {
                        if (!std.mem.endsWith(u8, entry.file, ".yix.zig")) {
                            has_zig_pill = true;
                            var zig_buf: [32]u8 = undefined;
                            const zig_loc = std.fmt.bufPrint(&zig_buf, "L{d} ↗", .{entry.line}) catch "↗";
                            const chip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                                .direction = .row,
                                .align_items = .center,
                                .gap = 4,
                                .height = .{ .px = 22 },
                                .padding = Padding.symmetric(0, 7),
                                .background = p.pill_bg,
                                .border = .{ .width = 1, .color = p.border, .radius = 5 },
                                .cursor = .pointer,
                            }, .{}));
                            chip.setTestId("devtools.source.zig");
                            const k = try inlineText(cx, "ZIG", p.fg_secondary, 9.5);
                            if (k.getText()) |old| {
                                var tp = old;
                                tp.font_weight = 700;
                                k.setText(tp);
                            }
                            _ = try core.adoptChild(cx, a, chip, k);
                            _ = try core.adoptChild(cx, a, chip, try inlineText(cx, zig_loc, p.fg_secondary, 10));
                            const cctx = try allocScopeResource(details_scope, ComponentSourceJumpCtx);
                            cctx.* = .{ .cx = cx, .state = state, .component_name = cn };
                            chip.behavior.events.on_event = componentSourceJumpEvent;
                            chip.behavior.events.event_context = cctx;
                            break;
                        }
                    }
                }
            }
        }
        if (!has_zig_pill and source_link.addressResolutionAvailable()) {
            var cur_origin_anc: ?*Node = node;
            while (cur_origin_anc) |anc| : (cur_origin_anc = anc.parent) {
                const origin = anc.styleOrigin(null) orelse continue;
                const is_ret = origin.kind != .styled;
                const resolved_opt = source_link.resolveAddress(cx.allocator, cx.io, origin.address, is_ret) catch null;
                if (resolved_opt) |res| {
                    defer cx.allocator.free(res.file);
                    if (!inspector_mod.isInternalPlumbingSource(res.file) and !std.mem.endsWith(u8, res.file, ".yix")) {
                        var zig_buf: [32]u8 = undefined;
                        const zig_loc = std.fmt.bufPrint(&zig_buf, "L{d} ↗", .{res.line}) catch "↗";
                        const chip = try core.adoptChild(cx, a, right, try core.box(cx, .{
                            .direction = .row,
                            .align_items = .center,
                            .gap = 4,
                            .height = .{ .px = 22 },
                            .padding = Padding.symmetric(0, 7),
                            .background = p.pill_bg,
                            .border = .{ .width = 1, .color = p.border, .radius = 5 },
                            .cursor = .pointer,
                        }, .{}));
                        chip.setTestId("devtools.source.zig");
                        const k = try inlineText(cx, "ZIG", if (anc == node) p.fg_secondary else p.fg_muted, 9.5);
                        if (k.getText()) |old| {
                            var tp = old;
                            tp.font_weight = 700;
                            k.setText(tp);
                        }
                        _ = try core.adoptChild(cx, a, chip, k);
                        _ = try core.adoptChild(cx, a, chip, try inlineText(cx, zig_loc, p.fg_secondary, 10));
                        const sctx = try allocScopeResource(details_scope, StyleSourceCtx);
                        sctx.* = .{ .cx = cx, .state = state, .origin = origin };
                        chip.behavior.events.on_event = styleSourceEvent;
                        chip.behavior.events.event_context = sctx;
                        break;
                    }
                }
            }
        }
    }
    bar.markLayoutDirty();
}

/// Details panel on_before_render: detect dirty then local rebuild content + pinned Identity Bar
fn detailsBeforeRender(content_node: *Node) void {
    const state: *DevToolsState = @ptrCast(@alignCast(content_node.meta.per_frame.hooks.slots.anim_state orelse return));
    if (state.view_mode == .performance) return;
    if (!state.details_dirty) return;
    state.details_dirty = false;

    const cx = state.cx orelse return;
    const target = state.liveTarget() orelse return;

    for (content_node.children.items) |child| {
        cx.invalidateReferencesTo(child);
    }
    for (content_node.children.items) |child| {
        hooks.invalidateSubtreeHookState(child);
        core.clearNodeScopes(child);
    }
    if (state.details_identity_bar) |bar| {
        for (bar.children.items) |child| cx.invalidateReferencesTo(child);
        for (bar.children.items) |child| {
            hooks.invalidateSubtreeHookState(child);
            core.clearNodeScopes(child);
        }
    }
    if (state.details_scope) |ds| ds.dispose();
    state.details_scope = null;

    freePanelChildren(cx, content_node);
    if (state.details_identity_bar) |bar| freePanelChildren(cx, bar);
    _ = state.arena.reset(.retain_capacity);

    state.details_scope = Scope.init(cx.allocator, state.scope, cx.owner) catch null;

    const selected_id = target.inspector.selected_node_id orelse target.inspector.hover_node_id;
    const selected_node: ?*Node = if (selected_id) |sid|
        if (target.root) |r| findNodeById(r, sid) else null
    else
        null;

    rebuildIdentityBar(cx, state, selected_node) catch {};

    if (state.active_tab == .trace) {
        buildTraceTab(cx, target, state, content_node) catch {};
    } else if (selected_id == null or target.root == null) {
        if (state.details_scope orelse state.scope) |ds| {
            if (Empty(.{
                .title = "No selection",
                .description = "Click an element in the tree or press ⌘⇧C to pick.",
            }).mount(ds, cx)) |empty_node| {
                empty_node.style.padding = Padding.symmetric(32, 16);
                _ = core.adoptChild(cx, cx.allocator, content_node, empty_node) catch {};
            } else |_| {}
        }
    } else if (selected_node) |n| {
        switch (state.active_tab) {
            .layout => buildLayoutTab(cx, state, n, content_node) catch {},
            .style => buildStyleTab(cx, state, n, content_node) catch {},
            .state => buildStateTab(cx, target, state, n, content_node) catch {},
            .events => buildEventsTab(cx, target, n, content_node) catch {},
            .render => buildRenderTab(cx, target, n, content_node) catch {},
            .trace => unreachable,
        }
    } else {
        if (state.details_scope orelse state.scope) |ds| {
            if (Empty(.{
                .title = "Node not found",
                .description = "The selected node was unmounted from the target tree.",
            }).mount(ds, cx)) |empty_node| {
                empty_node.style.padding = Padding.symmetric(32, 16);
                _ = core.adoptChild(cx, cx.allocator, content_node, empty_node) catch {};
            } else |_| {}
        }
    }
    content_node.markLayoutDirty();
}

// ========== Unified Floating Titlebar Header (c7L4Kz / GQaOt) ==========

fn makeViewModeTabItems(console_err_badge: ?u32) [4]tabs_mod.TabItem {
    return .{
        .{ .id = "elements", .label = "Elements", .icon_asset = system_icons.layers },
        .{ .id = "components", .label = "Components", .icon_asset = system_icons.component_box },
        .{
            .id = "console",
            .label = "Console",
            .icon_asset = system_icons.terminal,
            .badge = console_err_badge,
            .badge_tone = .danger,
        },
        .{ .id = "performance", .label = "Profiler", .icon_asset = system_icons.activity },
    };
}

fn onViewModeTabChange(state: *DevToolsState, id: []const u8) void {
    const mode: ViewMode = if (std.mem.eql(u8, id, "elements"))
        .elements
    else if (std.mem.eql(u8, id, "components"))
        .components
    else if (std.mem.eql(u8, id, "console"))
        .console
    else if (std.mem.eql(u8, id, "performance"))
        .performance
    else
        return;
    state.export_menu_open = false;
    applyViewMode(state, mode);
    syncViewModeTabs(state);
}

fn exportMenuToggleEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = !state.export_menu_open;
    if (state.cx) |c| c.needs_redraw = true;
    return .stop;
}

fn exportMenuCopyPenEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = false;
    _ = copyPenAction(state);
    return .stop;
}

fn exportMenuJsonEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = false;
    _ = exportUiJsonAction(state);
    return .stop;
}

fn yixFilterToggleEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = false;
    state.yix_only_filter = !state.yix_only_filter;
    state.tree_dirty = true;
    state.tree_force_rebuild = true;
    if (state.yix_filter_variant) |sig| {
        sig.set(if (state.yix_only_filter) .primary else .secondary);
    }
    if (state.cx) |c| c.needs_redraw = true;
    return .stop;
}

fn buildHeader(cx: *Cx, target: *Cx, opts: PanelOptions, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    const scope = state.scope.?;

    // Unified 44px titlebar row: space-between, 8px top/bottom padding, 12px horizontal padding.
    // When `use_window_header` is true, WindowHeader integrates native macOS traffic lights inset + drag!
    const header = if (opts.use_window_header)
        try window_chrome_mod.WindowHeader(.{
            .style = core.BoxStyle{
                .width = .fill(),
                .height = .{ .px = header_bar_height },
                .align_items = .center,
                .justify = .space_between,
                .padding = Padding.symmetric(8, 12),
                .background = Color.TRANSPARENT,
            },
        }, .{}).mount(scope, cx)
    else
        try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .justify = .space_between,
            .width = .{ .grow = .{} },
            .height = .{ .px = header_bar_height },
            .padding = Padding.symmetric(8, 12),
            .background = Color.TRANSPARENT,
        }, .{});
    errdefer cx.freeNode(header);
    header.setTestId("devtools.header.shell");
    const header_ext = try header.style.ensureExtFallible(a);
    header_ext.hit_roles = .{ .pointer = true, .scroll = true, .inspect = false };
    header_ext.hit_behavior = .@"opaque";

    // ── Left Cluster: Single Circular Floating Liquid Glass Pick Button + Sliding White Tabs (RnzAw) ──
    const left = try core.adoptChild(cx, a, header, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 8,
    }, .{}));
    left.setTestId("devtools.header.left");
    left.behavior.interaction.window_region = .client;

    // Single circular Liquid Glass Pick button (RnzAw `x6MaOS`: 30x28, 15px scan icon, Inspect Blue when active)
    const tool_cluster = try core.adoptChild(cx, a, left, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .height = .{ .px = 28 },
        .padding = Padding.ZERO,
        .gap = 0,
    }, .{}));
    try devtools_styles.applyLiquidGlassPill(tool_cluster, a, t, 14);
    tool_cluster.setTestId("devtools.header.tools");

    // Pick / Inspect button (Zenit Button component, single unified pointer-picking entry, ⌘⇧C)
    {
        const pick_ctx = try allocScopeResource(scope, PickModeCtx);
        pick_ctx.* = .{ .state = state };
        state.pick_btn_variant = try scope.createSignal(
            button_mod.ButtonVariant,
            if (target.inspector.pick_mode) .primary else .ghost,
        );

        const pick_btn = try core.adoptChild(cx, a, tool_cluster, try Button(.{
            .icon_asset = svg_assets.common.scan,
            .icon_only = true,
            .icon_size = 15,
            .variant = state.pick_btn_variant.?,
            .size = .xs,
            .pill = true,
            .on_event = pickModeEvent,
            .event_context = pick_ctx,
            .a11y_label = "Pick element",
            .base_style = .{
                .width = .{ .px = 30 },
                .height = .{ .px = 28 },
                .padding = Padding.ZERO,
            },
        }).mount(scope, cx));
        pick_btn.setTestId("devtools.pick.toggle");
        state.pick_btn_node = pick_btn;
    }

    // Floating Segmented Primary View Nav via reusable Tabs(.floating_pill) with sliding white highlight capsule
    state.view_mode_tab = try scope.createSignal(?[]const u8, viewModeId(state.view_mode));
    state.view_mode_items_slot = 0;
    state.view_mode_items_bufs[0] = makeViewModeTabItems(state.console_nav_err_count);
    state.view_mode_items_sig = try scope.createSignal([]const tabs_mod.TabItem, &state.view_mode_items_bufs[0]);
    const nav_tabs = try core.adoptChild(cx, a, left, try Tabs(.{
        .items = state.view_mode_items_sig.?,
        .active = state.view_mode_tab.?,
        .variant = .floating_pill,
        .size = .sm,
        .on_change = cx.on(DevToolsState, state, onViewModeTabChange),
    }).mount(scope, cx));
    nav_tabs.setTestId("devtools.view-mode.tabs");
    state.view_mode_tabs_node = nav_tabs;

    // ── Right Cluster: Feedback Pill + Contextual Profiler Recording Glass Pill + [Export ▾ | Theme] Glass Pill ──
    const right = try core.adoptChild(cx, a, header, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 8,
    }, .{}));
    right.setTestId("devtools.header.right");
    right.behavior.interaction.window_region = .client;

    // Transient feedback pill (e.g. "Opened controls.yix:29:13", "Pen copied") — hidden when empty
    {
        const status_pill = try core.adoptChild(cx, a, right, try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .height = .{ .px = 24 },
            .padding = Padding.symmetric(0, 8),
            .background = p.pill_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 12 },
        }, .{}));
        status_pill.style.display = .none;
        const status_node = try core.adoptChild(cx, a, status_pill, try core.text(cx, "", .{
            .font_size = 10.5,
            .color = p.fg_secondary,
        }));
        status_node.setTestId("devtools.export.status");
        state.export_status_pill = status_pill;
        state.export_status_text = status_node;
    }

    // Contextual Profiler Floating Liquid Glass Pill: [● Recording | Pause | Reset] (dhARl)
    {
        const rec_pill = try core.adoptChild(cx, a, right, try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .height = .{ .px = 28 },
            .gap = 4,
            .padding = Padding.symmetric(0, 8),
        }, .{}));
        try devtools_styles.applyLiquidGlassPill(rec_pill, a, t, 14);
        rec_pill.style.display = if (state.view_mode == .performance) .flex else .none;

        const rec_toggle = try core.adoptChild(cx, a, rec_pill, try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .gap = 5,
            .height = .{ .px = 24 },
            .padding = Padding.symmetric(0, 4),
            .cursor = .pointer,
        }, .{}));
        rec_toggle.behavior.events.on_event = perfTogglePauseEvent;
        rec_toggle.behavior.events.event_context = state;

        const rec_dot = try core.adoptChild(cx, a, rec_toggle, try core.box(cx, .{
            .width = .{ .px = 7 },
            .height = .{ .px = 7 },
            .background = if (state.perf_paused) p.fg_muted else p.err_edge,
            .border = .{ .radius = 4 },
        }, .{}));
        const rec_lbl = try core.adoptChild(cx, a, rec_toggle, try core.text(cx, if (state.perf_paused) "Paused" else "Recording", .{
            .font_size = 11,
            .font_weight = 500,
            .color = p.fg_primary,
        }));

        _ = try core.adoptChild(cx, a, rec_pill, try Button(.{
            .icon_asset = system_icons.pause,
            .icon_only = true,
            .icon_size = 12,
            .variant = .ghost,
            .size = .xs,
            .pill = true,
            .on_event = perfTogglePauseEvent,
            .event_context = state,
            .a11y_label = "Pause profiler",
            .base_style = .{
                .width = .{ .px = 22 },
                .height = .{ .px = 22 },
                .padding = Padding.ZERO,
            },
        }).mount(scope, cx));

        _ = try core.adoptChild(cx, a, rec_pill, try Button(.{
            .icon_asset = system_icons.refresh_ccw,
            .icon_only = true,
            .icon_size = 12,
            .variant = .ghost,
            .size = .xs,
            .pill = true,
            .on_event = perfResetEvent,
            .event_context = state,
            .a11y_label = "Reset profiler",
            .base_style = .{
                .width = .{ .px = 22 },
                .height = .{ .px = 22 },
                .padding = Padding.ZERO,
            },
        }).mount(scope, cx));

        state.perf_rec_pill = rec_pill;
        state.perf_rec_dot = rec_dot;
        state.perf_rec_label = rec_lbl;
    }

    // Floating Liquid Glass Pill: [Export ▾ | Theme Toggle] (nw2zC `DA8mS`: h=28, 0 pad, NO vertical divider)
    const action_pill = try core.adoptChild(cx, a, right, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .height = .{ .px = 28 },
        .padding = Padding.ZERO,
        .gap = 0,
    }, .{}));
    try devtools_styles.applyLiquidGlassPill(action_pill, a, t, 14);

    // Export ▾ trigger (Zenit Button component with leading upload icon + trailing chevron)
    {
        const exp_btn = try core.adoptChild(cx, a, action_pill, try Button(.{
            .label = "Export",
            .icon_asset = system_icons.upload,
            .icon_size = 14,
            .chevron = true,
            .variant = .ghost,
            .size = .xs,
            .pill = true,
            .on_event = exportMenuToggleEvent,
            .event_context = state,
            .base_style = .{
                .height = .{ .px = 28 },
                .padding = .{ .top = 0, .right = 8, .bottom = 0, .left = 10 },
                .font_size = 12,
                .font_weight = 500,
            },
        }).mount(scope, cx));
        exp_btn.setTestId("devtools.export.menu-toggle");
    }

    // Theme toggle button (Zenit Button component, toggles App + DevTools appearance together)
    {
        const theme_btn = try core.adoptChild(cx, a, action_pill, try Button(.{
            .icon_asset = if (t.scheme == .dark) system_icons.sun else system_icons.moon,
            .icon_only = true,
            .icon_size = 15,
            .variant = .ghost,
            .size = .xs,
            .pill = true,
            .on_event = themeToggleEvent,
            .event_context = state,
            .a11y_label = "Toggle theme",
            .base_style = .{
                .width = .{ .px = 32 },
                .height = .{ .px = 28 },
                .padding = Padding.ZERO,
            },
        }).mount(scope, cx));
        theme_btn.setTestId("devtools.theme.toggle");
    }

    // Only mount inline close button for non-native-header hosts (macOS traffic lights own close!)
    if (!opts.use_window_header) {
        if (opts.on_close) |h| {
            const close_ctx = try allocScopeResource(scope, CloseCtx);
            close_ctx.* = .{ .handler = h };
            const close_btn = try core.adoptChild(cx, a, right, try Button(.{
                .icon_only = true,
                .icon_asset = svg_assets.common.x_close,
                .variant = .ghost,
                .size = .xs,
                .icon_size = 12,
                .on_event = closeEvent,
                .event_context = close_ctx,
            }).mount(scope, cx));
            close_btn.setTestId("devtools.close");
        }
    }

    return header;
}

const TreeCtxMenuAction = enum {
    open_yix,
    open_yss,
    open_zig,
    copy_file_line,
};

const TreeCtxMenuItemCtx = struct {
    state: *DevToolsState,
    node_id: u32,
    action: TreeCtxMenuAction,
};

fn buildTreeContextMenuShell(cx: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;

    const menu = try core.box(cx, .{
        .position = .absolute,
        .direction = .column,
        .width = .{ .px = 210 },
        .padding = Padding.all(4),
        .gap = 1,
        .background = t.tokens.color.bg_primary,
        .border = .{ .overlay = true, .width = 1, .color = p.border, .radius = 8 },
    }, .{});
    errdefer cx.freeNode(menu);
    const mext = try menu.style.ensureExtFallible(a);
    mext.inset = .{ .top = .{ .px = 60 }, .left = .{ .px = 40 } };
    mext.setShadow(t.tokens.shadow.md);
    mext.z_index = 40;
    menu.setTestId("devtools.tree.context_menu");
    menu.style.display = if (state.ctx_menu_open) .flex else .none;
    return menu;
}

fn formatBestFileLine(cx: *Cx, target: *Cx, node: *Node, buf: []u8) ?[]const u8 {
    var chain_buf: [8]inspector_mod.LocatorCandidate = undefined;
    const chain = target.inspector.collectLocatorChain(target, node, &chain_buf);
    for (chain) |cand| {
        if (target.inspector.resolveCandidateForOpen(cx, cand, false)) |resolved| {
            defer cx.allocator.free(resolved.file);
            if (resolved.col > 1) {
                return std.fmt.bufPrint(buf, "{s}:{d}:{d}", .{ resolved.file, resolved.line, resolved.col }) catch null;
            }
            return std.fmt.bufPrint(buf, "{s}:{d}", .{ resolved.file, resolved.line }) catch null;
        }
    }
    return null;
}

fn treeCtxMenuActionEvent(event: Event, context: ?*anyopaque) EventResult {
    const ctx: *TreeCtxMenuItemCtx = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const state = ctx.state;
    state.ctx_menu_open = false;
    state.ctx_menu_dirty = true;
    const cx = state.cx orelse return .stop;
    const target = state.liveTarget() orelse return .stop;
    const root = target.root orelse return .stop;
    const node = findNodeById(root, ctx.node_id) orelse return .stop;

    switch (ctx.action) {
        .open_yix => {
            _ = target.inspector.openNodeSource(target, node, .primary);
            if (target.inspector.sourceFeedback().len > 0) {
                setFeedbackStatus(state, target.inspector.source_feedback_ok, target.inspector.sourceFeedback());
                state.last_source_feedback_seq = target.inspector.source_feedback_seq;
            }
        },
        .open_yss => {
            _ = target.inspector.openNodeSource(target, node, .style);
            if (target.inspector.sourceFeedback().len > 0) {
                setFeedbackStatus(state, target.inspector.source_feedback_ok, target.inspector.sourceFeedback());
                state.last_source_feedback_seq = target.inspector.source_feedback_seq;
            }
        },
        .open_zig => {
            _ = target.inspector.openNodeSource(target, node, .zig);
            if (target.inspector.sourceFeedback().len > 0) {
                setFeedbackStatus(state, target.inspector.source_feedback_ok, target.inspector.sourceFeedback());
                state.last_source_feedback_seq = target.inspector.source_feedback_seq;
            }
        },
        .copy_file_line => {
            var buf: [320]u8 = undefined;
            if (formatBestFileLine(cx, target, node, &buf)) |text| {
                if (cx.system_sdk != null) {
                    _ = core.platform_services.clipboardSetText(cx.system_sdk, text);
                }
                var msg_buf: [160]u8 = undefined;
                const base = std.fs.path.basename(text);
                const msg = std.fmt.bufPrint(&msg_buf, "Copied {s}", .{base}) catch "Copied file:line";
                setFeedbackStatus(state, true, msg);
            } else {
                setFeedbackStatus(state, false, "No source location to copy");
            }
        },
    }
    cx.needs_redraw = true;
    return .stop;
}

fn appendCtxMenuRow(
    cx: *Cx,
    menu_scope: *Scope,
    menu: *Node,
    state: *DevToolsState,
    node_id: u32,
    label: []const u8,
    shortcut: []const u8,
    action: TreeCtxMenuAction,
    primary_accent: bool,
    p: devtools_styles.Palette,
) !void {
    const a = cx.allocator;
    const item_ctx = try allocScopeResource(menu_scope, TreeCtxMenuItemCtx);
    item_ctx.* = .{ .state = state, .node_id = node_id, .action = action };

    const row = try core.adoptChild(cx, a, menu, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .height = .{ .px = 26 },
        .padding = Padding.symmetric(0, 10),
        .justify = .space_between,
        .align_items = .center,
        .background = if (primary_accent) p.accent else Color.TRANSPARENT,
        .border = .{ .radius = 5 },
        .cursor = .pointer,
    }, .{}));
    row.behavior.events.on_event = treeCtxMenuActionEvent;
    row.behavior.events.event_context = item_ctx;

    const fg = if (primary_accent) cx.tokens.tokens.color.button_primary_fg else p.fg_primary;
    const kfg = if (primary_accent) cx.tokens.tokens.color.button_primary_fg.withAlpha(190) else p.fg_muted;
    _ = try core.adoptChild(cx, a, row, try inlineText(cx, label, fg, 11.5));
    if (shortcut.len > 0) {
        _ = try core.adoptChild(cx, a, row, try inlineText(cx, shortcut, kfg, 10));
    }
}

fn syncTreeContextMenu(cx: *Cx, target: *Cx, state: *DevToolsState) void {
    const menu = state.ctx_menu_node orelse return;
    const want: core.Display = if (state.ctx_menu_open) .flex else .none;
    if (menu.style.display != want) {
        menu.style.display = want;
        menu.markLayoutDirty();
    }
    if (!state.ctx_menu_open or !state.ctx_menu_dirty) return;
    state.ctx_menu_dirty = false;

    for (menu.children.items) |child| {
        cx.invalidateReferencesTo(child);
    }
    for (menu.children.items) |child| {
        hooks.invalidateSubtreeHookState(child);
        core.clearNodeScopes(child);
    }
    if (state.ctx_menu_scope) |sc| {
        sc.dispose();
        state.ctx_menu_scope = null;
    }
    freePanelChildren(cx, menu);

    const node_id = state.ctx_menu_node_id orelse {
        state.ctx_menu_open = false;
        menu.style.display = .none;
        return;
    };
    const root = target.root orelse return;
    const node = findNodeById(root, node_id) orelse return;

    const parent_scope = state.scope orelse return;
    const menu_scope = parent_scope.childScope() catch return;
    state.ctx_menu_scope = menu_scope;

    // Position clamped safely inside DevTools viewport
    const menu_w: f32 = 210;
    const est_h: f32 = 152;
    const mx = std.math.clamp(state.ctx_menu_x, 8, @max(@as(f32, 8), cx.viewport.width - menu_w - 8));
    const my = std.math.clamp(state.ctx_menu_y, header_bar_height + 4, @max(header_bar_height + 4, cx.viewport.height - est_h - 8));
    if (menu.style.ensureExtFallible(cx.allocator)) |ext| {
        ext.inset = .{ .top = .{ .px = my }, .left = .{ .px = mx } };
    } else |_| {}

    const p = devtools_styles.palette(cx.tokens);
    var chain_buf: [8]inspector_mod.LocatorCandidate = undefined;
    const chain = target.inspector.collectLocatorChain(target, node, &chain_buf);
    var has_yix = false;
    var has_yss = false;
    var has_zig = false;
    for (chain) |cand| {
        if (cand.kind == .yix or (cand.kind == .inherited and std.mem.endsWith(u8, cand.file, ".yix"))) has_yix = true;
        if (cand.style_file.len > 0) has_yss = true;
        if (cand.kind == .zig or (cand.kind == .inherited and !std.mem.endsWith(u8, cand.file, ".yix"))) has_zig = true;
    }

    var added_primary = false;
    if (has_yix) {
        appendCtxMenuRow(cx, menu_scope, menu, state, node_id, "在编辑器打开 .yix", "⌘↵", .open_yix, !added_primary, p) catch {};
        added_primary = true;
    }
    if (has_yss) {
        appendCtxMenuRow(cx, menu_scope, menu, state, node_id, "打开样式 .yss", "⌥⌘↵", .open_yss, !added_primary, p) catch {};
        added_primary = true;
    }
    if (has_zig) {
        appendCtxMenuRow(cx, menu_scope, menu, state, node_id, "打开 Zig 实现", "", .open_zig, !added_primary, p) catch {};
        added_primary = true;
    }
    if (added_primary) {
        if (Divider(.{ .orientation = .horizontal, .spacing = .none }).mount(menu_scope, cx)) |div| {
            div.setStyleInline(cx.allocator, .{ .margin = Padding.symmetric(2, 4) });
            _ = core.adoptChild(cx, cx.allocator, menu, div) catch {};
        } else |_| {}
    }
    appendCtxMenuRow(cx, menu_scope, menu, state, node_id, "复制 file:line", "⇧⌘C", .copy_file_line, false, p) catch {};
    menu.markLayoutDirty();
    menu.markRenderDirty();
}

/// Floating Liquid Glass Export Popover Dropdown (Copy Pen / Export UI JSON)
fn buildExportMenu(cx: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    const scope = state.scope.?;

    const menu = try core.box(cx, .{
        .position = .absolute,
        .direction = .column,
        .width = .{ .px = 172 },
        .padding = Padding.all(4),
        .gap = 2,
    }, .{});
    errdefer cx.freeNode(menu);
    const mext = try menu.style.ensureExtFallible(a);
    mext.inset = .{ .top = .{ .px = 42 }, .right = .{ .px = 12 } };
    try devtools_styles.applyLiquidGlassPill(menu, a, t, 10);
    menu.style.display = if (state.export_menu_open) .flex else .none;

    // Copy Pen item (Button with crisp hover feedback)
    const pen_row = try core.adoptChild(cx, a, menu, try Button(.{
        .label = "Copy Pen (.pen)",
        .icon_asset = system_icons.copy,
        .icon_size = 12.5,
        .variant = .ghost,
        .size = .xs,
        .on_event = exportMenuCopyPenEvent,
        .event_context = state,
        .base_style = .{
            .width = .{ .grow = .{} },
            .height = .{ .px = 28 },
            .justify = .start,
            .padding = Padding.symmetric(0, 8),
            .background = Color.TRANSPARENT,
            .border = .{ .radius = 6 },
            .text_color = p.fg_primary,
            .font_size = 11.5,
            .font_weight = 400,
        },
        .hover_style = .{
            .background = p.pill_bg,
            .text_color = p.fg_primary,
        },
    }).mount(scope, cx));
    pen_row.setTestId("devtools.copy-pen");

    // Export UI JSON item
    const json_row = try core.adoptChild(cx, a, menu, try Button(.{
        .label = "Export UI JSON",
        .icon_asset = system_icons.download,
        .icon_size = 12.5,
        .variant = .ghost,
        .size = .xs,
        .on_event = exportMenuJsonEvent,
        .event_context = state,
        .base_style = .{
            .width = .{ .grow = .{} },
            .height = .{ .px = 28 },
            .justify = .start,
            .padding = Padding.symmetric(0, 8),
            .background = Color.TRANSPARENT,
            .border = .{ .radius = 6 },
            .text_color = p.fg_primary,
            .font_size = 11.5,
            .font_weight = 400,
        },
        .hover_style = .{
            .background = p.pill_bg,
            .text_color = p.fg_primary,
        },
    }).mount(scope, cx));
    json_row.setTestId("devtools.export-ui-json");

    return menu;
}

// ========== Search bar (inside Liquid Glass Elements Sidebar — GQaOt) ==========

fn buildSearchBar(cx: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const scope = state.scope.?;
    const a = cx.allocator;

    const filter_ctx = try scope.allocator.create(FilterChangeCtx);
    filter_ctx.* = .{ .state = state };
    scope.adoptResource(@ptrCast(filter_ctx), struct {
        fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
            const c: *FilterChangeCtx = @ptrCast(@alignCast(ptr));
            alloc.destroy(c);
        }
    }.destroy) catch {};

    const shell = try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .width = .{ .grow = .{} },
        .height = .{ .px = 42 },
        .flex_shrink = 0,
        .padding = Padding.all(8),
        .background = Color.TRANSPARENT,
    }, .{});
    errdefer cx.freeNode(shell);
    const mounted_input = try Input(.{
        .placeholder = "Filter tag, component, #id…",
        .value = state.filter_buf[0..state.filter_len],
        .size = .sm,
        .leading_icon_asset = svg_assets.common.search,
        .field_style = .{
            .height = .{ .px = 26 },
            .background = p.input_bg,
            .border_overlay = true,
            .border_width = 1,
            .border_color = p.border,
            .corner_radius = 7,
        },
        .on_change = cx.on(FilterChangeCtx, filter_ctx, filterInputChanged),
    }).mountResult(scope, cx);
    const input_node = try core.adoptChild(cx, a, shell, mounted_input.node);
    input_node.style.width = .{ .grow = .{} };
    (try input_node.style.ensureExtFallible(a)).min_width = 0;
    input_node.setTestId("devtools.search.input");
    mounted_input.input_container.setTestId("devtools.search.input.control");
    shell.setTestId("devtools.search.shell");

    // YIX-only filter toggle button (Zenit Button component, exact 26px height matching Search input)
    state.yix_filter_variant = try scope.createSignal(
        button_mod.ButtonVariant,
        if (state.yix_only_filter) .primary else .secondary,
    );
    const yix_btn = try core.adoptChild(cx, a, shell, try Button(.{
        .label = "YIX",
        .variant = state.yix_filter_variant.?,
        .size = .xs,
        .on_event = yixFilterToggleEvent,
        .event_context = state,
        .base_style = .{
            .height = .{ .px = 26 },
            .padding = Padding.symmetric(0, 8),
            .border = .{ .radius = 7 },
            .font_size = 10,
            .font_weight = 600,
        },
    }).mount(scope, cx));
    yix_btn.style.flex_shrink = 0;
    yix_btn.setTestId("devtools.search.yix_only");
    state.yix_filter_btn = yix_btn;

    const shell_ext = try shell.style.ensureExtFallible(a);
    shell_ext.hit_roles = .{ .pointer = true, .scroll = true, .inspect = false };
    shell_ext.hit_behavior = .@"opaque";
    return shell;
}

/// Tree max render rows limit, prevent hang
const max_visible_rows: u32 = 2000;
const tree_row_height: f32 = 24;
const tree_reveal_margin_top: f32 = 8;
const tree_reveal_margin_bottom: f32 = 12;

/// Cheap hover-time check (no DWARF symbolization): true if `node` or any ancestor carries a
/// Yix `sourceSite`, a registered `component_name`, or a DWARF `styleOrigin`.
fn nodeHasAnySourceHint(node: *const Node) bool {
    const has_index = source_link.isConfigured();
    const has_dwarf = source_link.addressResolutionAvailable();
    var cur: ?*const Node = node;
    while (cur) |n| : (cur = n.parent) {
        if (n.sourceSite()) |site| {
            if (site.hasPrimary()) return true;
        }
        if (has_index) {
            if (n.component_name) |cn| {
                if (source_link.has(cn)) return true;
            }
        }
        if (has_dwarf) {
            if (n.styleOrigin(null)) |origin| {
                if (origin.address != 0) return true;
            }
        }
    }
    return false;
}

// ========== Flat tree entries (VirtualList data source) ==========

const FlatTreeEntry = struct {
    node: *Node,
    depth: u32,
    has_children: bool,
    collapsed: bool,
};

fn nodeHasYixSite(node: *Node) bool {
    if (node.sourceSite()) |site| return site.hasPrimary();
    return false;
}

fn subtreeHasYixSite(node: *Node, depth: u32) bool {
    if (depth >= 256) return false;
    if (nodeHasYixSite(node)) return true;
    for (node.children.items) |child| {
        if (subtreeHasYixSite(child, depth + 1)) return true;
    }
    return false;
}

/// Recursively flatten UI tree to index array (Elements view)
fn flattenTreeElements(state: *DevToolsState, node: *Node, depth: u32, filter: []const u8) void {
    if (state.flat_rows.items.len >= max_visible_rows) return;

    if (!node.frame_state.state_bits.flags.inspectable) {
        for (node.children.items) |child| {
            flattenTreeElements(state, child, depth, filter);
            if (state.flat_rows.items.len >= max_visible_rows) return;
        }
        return;
    }

    // YIX-only filter check
    if (state.yix_only_filter and !nodeHasYixSite(node) and !subtreeHasYixSite(node, 0)) return;

    // Filter check
    if (filter.len > 0) {
        if (!nodeMatchesFilter(node, filter)) {
            var any_child_match = false;
            for (node.children.items) |child| {
                if (subtreeMatchesFilter(child, filter, 0)) {
                    any_child_match = true;
                    break;
                }
            }
            if (!any_child_match) return;
        }
    }

    const has_children = node.children.items.len > 0;
    // By default, expand only the root node (depth == 0) so the user immediately sees top-level
    // children while deeper subtrees start collapsed until manually expanded or revealed via Pick.
    const default_collapsed = depth > 0 and has_children and !state.isExplicitlyExpanded(node.id);
    // Active search expands matching branches; YIX filter keeps manual collapse while showing YIX paths.
    const collapsed = if (filter.len > 0) false else if (state.yix_only_filter) state.isCollapsed(node.id) else (state.isCollapsed(node.id) or default_collapsed);

    // Diagnostic: flat_rows is elements tree panel display buffer, clear then full rebuild each
    // rebuildFlatRows. append fail = tree misses line this frame, next rebuild heals.
    _ = state.flat_rows.append(state.allocator, FlatTreeEntry{
        .node = node,
        .depth = depth,
        .has_children = has_children,
        .collapsed = collapsed,
    }) catch {};

    if (has_children and !collapsed) {
        for (node.children.items) |child| {
            flattenTreeElements(state, child, depth + 1, filter);
            if (state.flat_rows.items.len >= max_visible_rows) return;
        }
    }
}

/// Recursively flatten UI tree (Components view)
fn flattenTreeComponents(state: *DevToolsState, node: *Node, depth: u32, filter: []const u8) void {
    if (state.flat_rows.items.len >= max_visible_rows) return;

    if (!node.frame_state.state_bits.flags.inspectable) {
        for (node.children.items) |child| {
            flattenTreeComponents(state, child, depth, filter);
            if (state.flat_rows.items.len >= max_visible_rows) return;
        }
        return;
    }

    const is_component = node.component_name != null;
    if (is_component) {
        if (state.yix_only_filter and !nodeHasYixSite(node) and !subtreeHasYixSite(node, 0)) return;
        if (filter.len > 0) {
            if (!componentMatchesFilter(node, filter) and !subtreeHasMatchingComponent(node, filter)) return;
        }
        const has_component_kids = hasComponentChildren(node);
        const collapsed = if (filter.len > 0) false else state.isCollapsed(node.id);

        // Diagnostic: like flattenTreeElements, per-frame rebuild display buffer.
        _ = state.flat_rows.append(state.allocator, FlatTreeEntry{
            .node = node,
            .depth = depth,
            .has_children = has_component_kids,
            .collapsed = collapsed,
        }) catch {};

        if (has_component_kids and !collapsed) {
            flattenComponentChildren(state, node, depth + 1, filter);
        }
    } else {
        for (node.children.items) |child| {
            flattenTreeComponents(state, child, depth, filter);
            if (state.flat_rows.items.len >= max_visible_rows) return;
        }
    }
}

fn flattenComponentChildren(state: *DevToolsState, node: *Node, depth: u32, filter: []const u8) void {
    for (node.children.items) |child| {
        if (state.flat_rows.items.len >= max_visible_rows) return;
        if (child.component_name != null) {
            flattenTreeComponents(state, child, depth, filter);
        } else {
            flattenComponentChildren(state, child, depth, filter);
        }
    }
}

/// Check subtree has any component children
fn hasComponentChildren(node: *Node) bool {
    for (node.children.items) |child| {
        if (child.component_name != null) return true;
        if (hasComponentChildren(child)) return true;
    }
    return false;
}

/// Find first text content in node subtree
fn findFirstText(node: *Node) ?[]const u8 {
    if (node.getText()) |t| {
        if (t.content.len > 0) return t.content;
    }
    for (node.children.items) |child| {
        if (findFirstText(child)) |txt| return txt;
    }
    return null;
}

/// Components view filter match
fn componentMatchesFilter(node: *Node, filter: []const u8) bool {
    if (filter.len == 0) return true;

    // #id filter
    if (filter[0] == '#') {
        if (filter.len > 1) {
            const id_num = std.fmt.parseInt(u32, filter[1..], 10) catch return false;
            return node.id == id_num;
        }
        return false;
    }

    // component_name match
    if (node.component_name) |name| {
        if (containsIgnoreCase(name, filter)) return true;
    }

    // Text content match
    const txt = findFirstText(node);
    if (txt) |t| {
        if (containsIgnoreCase(t, filter)) return true;
    }

    return false;
}

/// Subtree has filter-matching component
fn subtreeHasMatchingComponent(node: *Node, filter: []const u8) bool {
    for (node.children.items) |child| {
        if (child.component_name != null and componentMatchesFilter(child, filter)) return true;
        if (subtreeHasMatchingComponent(child, filter)) return true;
    }
    return false;
}

fn tagColor(tag: core.ElementTag, t: *const theme.ThemeTokens) Color {
    const is_dark = t.scheme == .dark;
    return switch (tag) {
        // Dark mode brighter value, light mode darker for white bg readability
        .box => if (is_dark) Color.hex(0x5a9fd4) else Color.hex(0x2E6FA0),
        .text => if (is_dark) Color.hex(0x7a9a70) else Color.hex(0x4A6F40),
        .image => if (is_dark) Color.hex(0x5aa0a0) else Color.hex(0x3A7575),
        .button => if (is_dark) Color.hex(0xc0a060) else Color.hex(0x8A7030),
        .input => if (is_dark) Color.hex(0xb080c0) else Color.hex(0x7A5090),
        .scroll => if (is_dark) Color.hex(0x80b0c0) else Color.hex(0x507888),
        .list => if (is_dark) Color.hex(0xa0a0c0) else Color.hex(0x606088),
        .spacer, .anchor => if (is_dark) Color.hex(0x505050) else Color.hex(0xAAAAAA),
        .custom => if (is_dark) Color.hex(0xd08050) else Color.hex(0x9A5530),
    };
}

// ========== Details panel ==========

fn detailsQuickPickExcludeEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    state.export_menu_open = false;
    const target = state.liveTarget() orelse return .stop;
    const root = target.root orelse return .stop;
    const sid = target.inspector.selected_node_id orelse return .stop;
    const node = findNodeById(root, sid) orelse return .stop;
    node.setInspectPickDisabled(!node.frame_state.state_bits.flags.inspect_pick_disabled);
    if (target.inspector.hover_node_id == node.id and node.frame_state.state_bits.flags.inspect_pick_disabled) {
        target.inspector.hover_node_id = null;
    }
    target.needs_redraw = true;
    state.details_dirty = true;
    state.tree_dirty = true;
    state.tree_force_rebuild = true;
    if (state.cx) |c| c.needs_redraw = true;
    return .stop;
}

const details_tab_items = [_]tabs_mod.TabItem{
    .{ .id = "layout", .label = "Layout" },
    .{ .id = "style", .label = "Style" },
    .{ .id = "state", .label = "State" },
    .{ .id = "events", .label = "Events" },
    .{ .id = "render", .label = "Render" },
    .{ .id = "trace", .label = "Trace" },
};

fn buildTabBar(cx: *Cx, state: *DevToolsState) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    const scope = state.scope.?;

    const shell = try core.box(cx, .{
        .direction = .row,
        .align_items = .stretch,
        .justify = .space_between,
        .width = .{ .grow = .{} },
        .height = .{ .px = 34 },
        .padding = Padding.symmetric(0, 12),
        .background = p.canvas_bg,
        .border = .{
            .overlay = true,
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
        .overflow = .hidden,
        .flex_shrink = 0,
    }, .{});
    errdefer cx.freeNode(shell);

    state.details_tab = try scope.createSignal(?[]const u8, state.active_tab.idStr());

    // Left: Zenit Tabs(.underline, .sm) stretched to full 34px bar height so labels stay
    // vertically centered while the 2px active underline sits flush on the bottom hairline (hagAg).
    const tabs_node = try core.adoptChild(cx, a, shell, try Tabs(.{
        .items = &details_tab_items,
        .active = state.details_tab.?,
        .variant = .underline,
        .size = .sm,
        .height = 34,
        .show_separator = false,
        .on_change = cx.on(DevToolsState, state, onDetailsTabChange),
    }).mount(scope, cx));
    tabs_node.style.flex_shrink = 1;
    state.details_tabs_node = tabs_node;

    // Right quick actions: vertically centered inside the same 34px bar (hagAg)
    const qa = try core.adoptChild(cx, a, shell, try core.box(cx, .{
        .direction = .row,
        .height = .{ .grow = .{} },
        .align_items = .center,
        .gap = 6,
        .flex_shrink = 0,
    }, .{}));

    state.details_pick_exclude_variant = try scope.createSignal(button_mod.ButtonVariant, .secondary);
    state.details_pick_exclude_disabled = try scope.createSignal(bool, true);
    const exclude_btn = try core.adoptChild(cx, a, qa, try Button(.{
        .icon_asset = system_icons.not_allowed,
        .icon_only = true,
        .icon_size = 12,
        .variant = state.details_pick_exclude_variant.?,
        .disabled = state.details_pick_exclude_disabled.?,
        .size = .xs,
        .on_event = detailsQuickPickExcludeEvent,
        .event_context = state,
        .a11y_label = "Exclude from pick",
        .base_style = .{
            .width = .{ .px = 24 },
            .height = .{ .px = 24 },
            .padding = Padding.ZERO,
        },
    }).mount(scope, cx));
    exclude_btn.setTestId("devtools.details.pick_exclude");
    state.details_pick_exclude_btn = exclude_btn;

    const copy_btn = try core.adoptChild(cx, a, qa, try Button(.{
        .icon_asset = system_icons.copy,
        .icon_only = true,
        .icon_size = 12,
        .variant = .secondary,
        .size = .xs,
        .on_event = copyPenEvent,
        .event_context = state,
        .a11y_label = "Copy Pen",
        .base_style = .{
            .width = .{ .px = 24 },
            .height = .{ .px = 24 },
            .padding = Padding.ZERO,
        },
    }).mount(scope, cx));
    copy_btn.setTestId("devtools.details.copy_pen");

    shell.setTestId("devtools.details.tabs");
    const shell_ext = try shell.style.ensureExtFallible(a);
    shell_ext.hit_roles = .{ .pointer = true, .scroll = true, .inspect = false };
    shell_ext.hit_behavior = .@"opaque";
    return shell;
}

fn beginInspectorSection(cx: *Cx, parent: *Node, title: []const u8, meta_hint: ?[]const u8) !*Node {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const sec = try core.adoptChild(cx, a, parent, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .gap = 6,
        .padding = Padding.symmetric(10, 12),
        .border = .{
            .width = 0,
            .color = p.border,
            .side_widths = .{ 0, 0, 1, 0 },
        },
    }, .{}));
    const head = try core.adoptChild(cx, a, sec, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .justify = .space_between,
        .align_items = .center,
        .gap = 8,
    }, .{}));
    const title_grp = try core.adoptChild(cx, a, head, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 5,
    }, .{}));
    const chev = try core.adoptChild(cx, a, title_grp, try core.icon(cx, system_icons.chevron_down, .{
        .width = .{ .px = 11 },
        .height = .{ .px = 11 },
    }));
    _ = chev.setTint(p.fg_muted);
    _ = try core.adoptChild(cx, a, title_grp, try core.text(cx, title, .{
        .font_size = 9.5,
        .font_weight = 700,
        .color = p.fg_secondary,
    }));
    if (meta_hint) |hint| {
        if (hint.len > 0) {
            _ = try core.adoptChild(cx, a, head, try inlineText(cx, hint, p.fg_muted, 9.5));
        }
    }
    return sec;
}

fn appendFlagPill(cx: *Cx, row: *Node, label: []const u8, active: bool) !void {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const pill = try core.adoptChild(cx, a, row, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .height = .{ .px = 20 },
        .padding = Padding.symmetric(0, 7),
        .background = if (active) p.pill_bg else p.surface_subtle,
        .border = .{ .width = 1, .color = if (active) p.border_strong else p.border, .radius = 4 },
    }, .{}));
    _ = try core.adoptChild(cx, a, pill, try inlineText(cx, label, if (active) p.fg_primary else p.fg_muted, 10));
}

// ========== Layout Tab (GQaOt) ==========

fn buildLayoutTab(cx: *Cx, state: *DevToolsState, node: *Node, parent: *Node) !void {
    const a = cx.allocator;

    // Section 1: BOX MODEL & GEOMETRY
    var bm_hint_buf: [48]u8 = undefined;
    const bm_hint = if (node.style.position == .relative)
        "border-box"
    else
        std.fmt.bufPrint(&bm_hint_buf, "border-box · {s}", .{@tagName(node.style.position)}) catch "border-box";
    const bm_sec = try beginInspectorSection(cx, parent, "BOX MODEL & GEOMETRY", bm_hint);
    try box_model.build(cx, node, bm_sec);

    // Section 2: FLEXBOX & SIZING
    var w_buf: [20]u8 = undefined;
    var h_buf: [20]u8 = undefined;
    const w_str = dv_fmt.formatSizing(&w_buf, node.style.width);
    const h_str = dv_fmt.formatSizing(&h_buf, node.style.height);
    var flex_hint_buf: [64]u8 = undefined;
    const flex_hint = std.fmt.bufPrint(&flex_hint_buf, "{s} · {s} × {s}", .{ @tagName(node.style.direction), w_str, h_str }) catch "";
    const flex_sec = try beginInspectorSection(cx, parent, "FLEXBOX & SIZING", flex_hint);

    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .width, "Width", w_str));
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .height, "Height", h_str));
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .direction, "Direction", @tagName(node.style.direction)));
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .justify, "Justify", @tagName(node.style.justify)));
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .align_items, "Align Items", @tagName(node.style.align_items)));
    try editableKvRow(cx, state, node, .gap, flex_sec);
    try editableKvRow(cx, state, node, .flex, flex_sec);
    try editableKvRow(cx, state, node, .flex_shrink, flex_sec);
    if (node.style.align_self()) |as_val| {
        try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .align_self, "Align Self", @tagName(as_val)));
    }

    var pad_buf: [48]u8 = undefined;
    var margin_buf: [64]u8 = undefined;
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .padding, "Padding", dv_fmt.fmtPadding(&pad_buf, node.style.padding)));
    try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .margin, "Margin", dv_fmt.fmtMargin(&margin_buf, node.style.marginSpec())));

    if (node.style.position != .relative or node.style.z_index() != 0) {
        try flex_sec.appendChild(a, try styleKvRow(cx, state, node, .position, "Position", @tagName(node.style.position)));
        try flex_sec.appendChild(a, try styleKvRowInt(cx, state, node, .z_index, "Z-Index", node.style.z_index()));
    }

    // Section 3: TRANSFORM & FLAGS
    const tf_sec = try beginInspectorSection(cx, parent, "TRANSFORM & FLAGS", @tagName(node.tag));
    try editableKvRow(cx, state, node, .translate_x, tf_sec);
    try editableKvRow(cx, state, node, .translate_y, tf_sec);
    if (node.getText()) |tp| {
        if (tp.content.len > 0) {
            const preview = tp.content[0..@min(tp.content.len, 60)];
            try tf_sec.appendChild(a, try kvRow(cx, "Text", preview));
        }
    }
    try appendInspectPickToggle(cx, state, node, tf_sec);

    const flags_row = try core.adoptChild(cx, a, tf_sec, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .padding = .{ .top = 4, .bottom = 0, .left = 0, .right = 0 },
    }, .{}));
    try appendFlagPill(cx, flags_row, if (node.frame_state.state_bits.dirty.core.layout) "layout_dirty: true" else "layout_dirty: false", node.frame_state.state_bits.dirty.core.layout);
    try appendFlagPill(cx, flags_row, if (node.frame_state.state_bits.dirty.core.render) "render_dirty: true" else "render_dirty: false", node.frame_state.state_bits.dirty.core.render);
    try appendFlagPill(cx, flags_row, switch (node.style.overflow) {
        .visible => "overflow: visible",
        .hidden => "overflow: hidden",
        .scroll => "overflow: scroll",
        .auto => "overflow: auto",
    }, node.style.clipsOverflow());
}

const InspectPickToggleCtx = struct {
    state: *DevToolsState,
    node_id: u32,
};

fn appendInspectPickToggle(cx: *Cx, state: *DevToolsState, node: *Node, parent: *Node) !void {
    const details_scope = state.details_scope orelse state.scope.?;
    const p = devtools_styles.palette(cx.tokens);
    _ = state.liveTarget() orelse return;
    const ctx = try allocScopeResource(details_scope, InspectPickToggleCtx);
    ctx.* = .{
        .state = state,
        .node_id = node.id,
    };

    const row = try cx.createNode(.box, .{
        .direction = .row,
        .gap = 10,
        .align_items = .center,
        .height = .{ .px = 26 },
        .width = .{ .grow = .{} },
    });
    const lbl = try core.text(cx, "Mouse Pick", .{
        .font_size = 11,
        .color = p.fg_secondary,
    });
    lbl.style.width = .{ .px = 116 };
    lbl.style.flex_shrink = 0;
    try row.appendChild(cx.allocator, lbl);

    const btn = try Button(.{
        .label = if (node.frame_state.state_bits.flags.inspect_pick_disabled) "Excluded (Allow)" else "Included (Exclude)",
        .variant = .ghost,
        .size = .xs,
        .on_event = inspectPickToggleEvent,
        .event_context = ctx,
        .base_style = .{
            .height = .{ .px = 22 },
            .padding = Padding.symmetric(0, 8),
            .background = p.pill_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 5 },
            .text_color = p.fg_secondary,
            .font_size = 10.5,
        },
    }).mount(details_scope, cx);
    try row.appendChild(cx.allocator, btn);
    try parent.appendChild(cx.allocator, row);
}

fn inspectPickToggleEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *InspectPickToggleCtx = @ptrCast(@alignCast(context.?));
    const target = ctx.state.liveTarget() orelse return .handled;
    const root = target.root orelse return .handled;
    const node = findNodeById(root, ctx.node_id) orelse return .handled;
    node.setInspectPickDisabled(!node.frame_state.state_bits.flags.inspect_pick_disabled);
    if (target.inspector.hover_node_id == node.id and node.frame_state.state_bits.flags.inspect_pick_disabled) {
        target.inspector.hover_node_id = null;
    }
    target.needs_redraw = true;
    ctx.state.details_dirty = true;
    ctx.state.tree_dirty = true;
    if (ctx.state.cx) |c| c.needs_redraw = true;
    return .handled;
}

// ========== Style Tab (ByLHY / GQaOt) ==========

fn buildStyleTab(cx: *Cx, state: *DevToolsState, node: *Node, parent: *Node) !void {
    const a = cx.allocator;
    const style_rule = if (node.sourceSite()) |site| (if (site.hasStyle()) site.style_name else null) else null;

    // Section 1: FILL & SURFACE
    const fill_sec = try beginInspectorSection(cx, parent, "FILL & SURFACE", style_rule);
    try fill_sec.appendChild(a, try styleColorRow(cx, state, node, .background, "Background", node.getBackground()));
    try editableKvRow(cx, state, node, .opacity, fill_sec);

    // Section 2: BORDER & RADIUS
    const border_sec = try beginInspectorSection(cx, parent, "BORDER & RADIUS", null);
    try border_sec.appendChild(a, try styleColorRow(cx, state, node, .border, "Border Color", node.style.border.color));
    try editableKvRow(cx, state, node, .border_width, border_sec);
    try editableKvRow(cx, state, node, .border_radius, border_sec);

    if (node.style.corner_radius()) |cr| {
        switch (cr) {
            .all => |v| {
                var cr_buf: [12]u8 = undefined;
                try border_sec.appendChild(a, try styleKvRow(cx, state, node, .corner_radius, "Corner Radius", dv_fmt.fmtFloat(&cr_buf, v)));
            },
            .each => |vals| {
                var cr_buf: [48]u8 = undefined;
                const s = std.fmt.bufPrint(&cr_buf, "{d:.0} {d:.0} {d:.0} {d:.0}", .{
                    vals[0], vals[1], vals[2], vals[3],
                }) catch "";
                try border_sec.appendChild(a, try styleKvRow(cx, state, node, .corner_radius, "Corner Radius", s));
            },
        }
    }

    // Section 3: TYPOGRAPHY (when text node)
    if (node.getText()) |tp| {
        const typo_sec = try beginInspectorSection(cx, parent, "TYPOGRAPHY", null);
        try typo_sec.appendChild(a, try styleColorRow(cx, state, node, .text_color, "Color", tp.color));
        var fs_buf: [12]u8 = undefined;
        try typo_sec.appendChild(a, try styleKvRow(cx, state, node, .text_font_size, "Font Size", dv_fmt.fmtFloat(&fs_buf, tp.font_size)));
        try typo_sec.appendChild(a, try styleKvRowInt(cx, state, node, .text_font_weight, "Font Weight", @intCast(tp.font_weight)));
        var lh_buf: [12]u8 = undefined;
        try typo_sec.appendChild(a, try styleKvRow(cx, state, node, null, "Line Height", dv_fmt.fmtFloat(&lh_buf, tp.line_height)));
        try typo_sec.appendChild(a, try kvRow(cx, "Selectable", if (tp.selectable) "true" else "false"));
    }

    // Section 4: SHADOW & ELEVATION
    if (node.style.shadow()) |shadow| {
        const sh_sec = try beginInspectorSection(cx, parent, "SHADOW & ELEVATION", null);
        try sh_sec.appendChild(a, try styleColorRow(cx, state, node, .shadow, "Color", shadow.color));
        var blur_buf: [12]u8 = undefined;
        try sh_sec.appendChild(a, try styleKvRow(cx, state, node, .shadow, "Blur", dv_fmt.fmtFloat(&blur_buf, shadow.blur)));
        var sox_buf: [12]u8 = undefined;
        var soy_buf: [12]u8 = undefined;
        try sh_sec.appendChild(a, try styleKvRow(cx, state, node, .shadow, "Offset X", dv_fmt.fmtFloat(&sox_buf, shadow.offset_x)));
        try sh_sec.appendChild(a, try styleKvRow(cx, state, node, .shadow, "Offset Y", dv_fmt.fmtFloat(&soy_buf, shadow.offset_y)));
    }

    // Section 5: GRADIENT
    if (node.style.gradient()) |grad| {
        const gr_sec = try beginInspectorSection(cx, parent, "GRADIENT", null);
        try gr_sec.appendChild(a, try styleColorRow(cx, state, node, .gradient, "From", grad.from));
        try gr_sec.appendChild(a, try styleColorRow(cx, state, node, .gradient, "To", grad.to));
        try gr_sec.appendChild(a, try styleKvRow(cx, state, node, .gradient, "Direction", @tagName(grad.direction)));
    }
}

// ========== State Tab ==========

fn buildStateTab(cx: *Cx, target: *Cx, state: *DevToolsState, node: *Node, parent: *Node) !void {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    const details_scope = state.details_scope orelse state.scope.?;
    const component_root = findOwningComponent(node);
    const component_name = component_root.component_name orelse @tagName(component_root.tag);
    const subject_name = node.component_name orelse @tagName(node.tag);

    var scoped_state_refs = std.ArrayList(ScopedStateRef).empty;
    defer scoped_state_refs.deinit(state.frameAlloc());
    var scoped_signals = std.ArrayList(core.DebugSignalRef).empty;
    defer scoped_signals.deinit(state.frameAlloc());
    collectNodeDebugRefs(node, &scoped_state_refs, &scoped_signals, state.frameAlloc());

    var scoped_state_ptrs = std.ArrayList(*anyopaque).empty;
    defer scoped_state_ptrs.deinit(state.frameAlloc());
    var source_by_ptr = std.AutoHashMap(usize, u32).init(state.frameAlloc());
    defer source_by_ptr.deinit();
    for (scoped_state_refs.items) |r| {
        _ = scoped_state_ptrs.append(state.frameAlloc(), r.ptr) catch {};
        _ = source_by_ptr.put(@intFromPtr(r.ptr), r.source_node_id) catch {};
    }

    const entries = target.state_store.debugEntriesByPtrs(state.frameAlloc(), scoped_state_ptrs.items);

    var scoped_entries = std.ArrayList(ScopedStateEntry).empty;
    defer scoped_entries.deinit(state.frameAlloc());
    for (entries) |e| {
        const source_node_id = source_by_ptr.get(@intFromPtr(e.ptr)) orelse continue;
        _ = scoped_entries.append(state.frameAlloc(), .{
            .entry = e,
            .source_node_id = source_node_id,
        }) catch {};
    }

    // Section 1: NODE CONTEXT + COPY ALL
    const summary_sec = try beginInspectorSection(cx, parent, "NODE CONTEXT", null);
    const state_head = try core.adoptChild(cx, a, summary_sec, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .justify = .space_between,
        .width = .{ .grow = .{} },
        .height = .{ .px = 24 },
    }, .{}));

    var title_buf: [96]u8 = undefined;
    const title = std.fmt.bufPrint(&title_buf, "{s} #{d}", .{ subject_name, node.id }) catch "Node";
    const title_text = scopeOwnedText(details_scope, title);
    const title_node = try core.adoptChild(cx, a, state_head, try core.text(cx, title_text, .{
        .font_size = 11,
        .color = p.fg_primary,
        .font_weight = 600,
    }));
    title_node.setTestId("devtools.state.subject");

    var all_buf: [12288]u8 = undefined;
    var all_writer = std.Io.Writer.fixed(&all_buf);
    const all_w = &all_writer;
    _ = all_w.print("node={s}#{d}\n", .{ subject_name, node.id }) catch {};
    _ = all_w.print("owning_component={s}#{d}\n", .{ component_name, component_root.id }) catch {};
    if (scoped_signals.items.len > 0) {
        _ = all_w.writeAll("\n[signals]\n") catch {};
        for (scoped_signals.items) |sig| {
            _ = all_w.print("{s}={s}\n", .{ sig.label, signalValueText(sig) }) catch {};
        }
    }
    if (scoped_entries.items.len > 0) {
        _ = all_w.writeAll("\n[state]\n") catch {};
        for (scoped_entries.items) |e| {
            _ = all_w.print("id=0x{x}\nsource_node={d}\ntype={s}\nvalue:\n{s}\n---\n", .{
                e.entry.id,
                e.source_node_id,
                e.entry.type_name,
                e.entry.valueSlice(),
            }) catch {};
        }
    }
    const all_copy_text = scopeOwnedText(details_scope, all_writer.buffered());

    const copy_all_ctx = scopeAllocCopyStateCtx(details_scope, cx, all_copy_text) orelse
        scopeAllocCopyStateCtx(details_scope, cx, "");
    const copy_all_ctx_ptr = copy_all_ctx orelse return;
    const copy_all_btn = try core.adoptChild(cx, a, state_head, try Button(.{
        .label = "Copy all",
        .variant = .ghost,
        .size = .xs,
        .base_style = .{
            .height = .{ .px = 22 },
            .padding = Padding.symmetric(0, 8),
            .background = p.pill_bg,
            .border = .{ .width = 1, .color = p.border, .radius = 5 },
            .text_color = p.fg_secondary,
            .font_size = 10,
        },
        .hover_style = .{
            .background = p.surface_subtle,
            .border_color = p.border_strong,
            .text_color = p.fg_primary,
        },
    }).mount(details_scope, cx));
    copy_all_btn.behavior.events.on_click = core.Cx.simpleHandler(copyStateClick, @ptrCast(copy_all_ctx_ptr));

    var meta_buf: [160]u8 = undefined;
    const meta_text = std.fmt.bufPrint(&meta_buf, "node#{d} local signals: {d}  local state: {d}", .{
        node.id,
        scoped_signals.items.len,
        scoped_entries.items.len,
    }) catch "";
    const meta_node = try core.adoptChild(cx, a, summary_sec, try inlineText(cx, scopeOwnedText(details_scope, meta_text), p.fg_muted, 10.5));
    meta_node.setTestId("devtools.state.meta");

    if (component_root != node) {
        var owner_buf: [96]u8 = undefined;
        const owner_text = std.fmt.bufPrint(&owner_buf, "owning component: {s} #{d}", .{ component_name, component_root.id }) catch "";
        const owner_node = try core.adoptChild(cx, a, summary_sec, try inlineText(cx, scopeOwnedText(details_scope, owner_text), p.fg_muted, 10.5));
        owner_node.setTestId("devtools.state.owner");
    }

    // Section 2: SIGNALS
    var sig_cnt_buf: [24]u8 = undefined;
    const sig_hint = std.fmt.bufPrint(&sig_cnt_buf, "{d}", .{scoped_signals.items.len}) catch "";
    const sig_sec = try beginInspectorSection(cx, parent, "SIGNALS", sig_hint);
    if (scoped_signals.items.len == 0) {
        const empty_signals = try core.adoptChild(cx, a, sig_sec, try core.text(cx, "No local signals", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
        empty_signals.setTestId("devtools.state.signals.empty");
    } else {
        for (scoped_signals.items) |sig| {
            try sig_sec.appendChild(a, try kvRow(cx, sig.label, signalValueText(sig)));
        }
    }

    // Section 3: STATE
    var st_cnt_buf: [24]u8 = undefined;
    const st_hint = std.fmt.bufPrint(&st_cnt_buf, "{d}", .{scoped_entries.items.len}) catch "";
    const st_sec = try beginInspectorSection(cx, parent, "STATE", st_hint);
    if (scoped_entries.items.len == 0) {
        const empty_state = try core.adoptChild(cx, a, st_sec, try core.text(cx, "No local state", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
        empty_state.setTestId("devtools.state.entries.empty");
    } else {
        for (scoped_entries.items) |e| {
            try st_sec.appendChild(a, try stateRow(cx, state, e));
        }
    }
}

// ========== Events Tab ==========

fn buildEventsTab(cx: *Cx, target: *Cx, node: *Node, parent: *Node) !void {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    _ = target;

    const ev_sec = try beginInspectorSection(cx, parent, "EVENT HANDLERS", null);

    var has_any = false;
    if (node.behavior.events.on_click != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_click", "HandlerRef"));
        has_any = true;
    }
    if (node.behavior.events.on_hover != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_hover", "HandlerRef"));
        has_any = true;
    }
    if (node.behavior.events.on_leave != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_leave", "HandlerRef"));
        has_any = true;
    }
    if (node.behavior.events.on_focus != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_focus", "HandlerRef"));
        has_any = true;
    }
    if (node.behavior.events.on_blur != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_blur", "HandlerRef"));
        has_any = true;
    }
    if (node.behavior.events.on_event != null) {
        try ev_sec.appendChild(a, try eventRow(cx, "on_event", "GenericEventCallback"));
        has_any = true;
    }

    if (!has_any) {
        _ = try core.adoptChild(cx, a, ev_sec, try core.text(cx, "No event handlers attached", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
    }

    const int_sec = try beginInspectorSection(cx, parent, "INTERACTION", null);
    try int_sec.appendChild(a, try kvRow(cx, "Cursor", @tagName(node.style.cursor)));
    try int_sec.appendChild(a, try kvRowBool(cx, "Focusable", node.behavior.interaction.focusable));
    try int_sec.appendChild(a, try kvRow(cx, "Window Region", @tagName(node.behavior.interaction.window_region)));

    const lc_sec = try beginInspectorSection(cx, parent, "LIFECYCLE", null);
    if (node.meta.ownership.hooks.on_mount != null) {
        try lc_sec.appendChild(a, try eventRow(cx, "on_mount", "HandlerRef"));
    }
    if (node.meta.ownership.hooks.on_cleanup != null) {
        try lc_sec.appendChild(a, try eventRow(cx, "on_cleanup", "HandlerRef"));
    }
    if (node.meta.per_frame.hooks.before_render.main != null) {
        try lc_sec.appendChild(a, try eventRow(cx, "on_before_render", "fn(*Node)"));
    }
    try lc_sec.appendChild(a, try kvRowBool(cx, "is_mounted", node.frame_state.state_bits.flags.is_mounted));
}

fn eventRow(cx: *Cx, name: []const u8, type_info: []const u8) !*Node {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const row = try cx.createNode(.box, .{
        .direction = .row,
        .gap = 10,
        .align_items = .center,
        .height = .{ .px = 24 },
        .width = .{ .grow = .{} },
    });
    const name_n = try core.text(cx, name, .{
        .font_size = 11,
        .font_weight = 500,
        .color = p.fg_primary,
    });
    name_n.style.width = .{ .px = 116 };
    name_n.style.flex_shrink = 0;
    try row.appendChild(a, name_n);
    try row.appendChild(a, try inlineText(cx, type_info, p.fg_muted, 10.5));
    return row;
}

// ========== Render Tab (Why Did This Render) ==========

const RenderAnimationSubjectInfo = struct {
    node: *Node,
    source: []const u8,
};

const RenderFinalDrawInfo = struct {
    source: []const u8,
    effect_kind: []const u8,
    requires_offscreen: bool,
    has_plan_layer: bool,
    draw_opacity: f32,
    draw_bounds: ComputedRect,
    use_draw_transform: bool,
    rotate: f32,
    draw_transform: Transform2D,
};

fn resolveRenderAnimationSubject(target: *Cx, node: *Node) RenderAnimationSubjectInfo {
    if (target.overlay_stack.findLayerForNode(node)) |layer| {
        if (layer.content_node) |content| {
            return .{ .node = content, .source = "overlay_content" };
        }
    }
    return .{ .node = node, .source = "node" };
}

fn resolveRenderFinalDraw(target: *Cx, subject: *Node) ?RenderFinalDrawInfo {
    const runtime = target.scene_runtime.get(subject.id) orelse return null;
    if (runtime.effect_id == core.SceneRuntimeInvalidId or runtime.effect_id >= target.property_tree.effects.items.len) {
        return null;
    }

    const effect = target.property_tree.effects.items[runtime.effect_id];
    const effect_state = target.layer_tree.planQueryEffect(runtime.effect_id);
    const has_surface_transform =
        (@abs(subject.style.rotate()) > 0.0001) or
        (@abs(subject.style.scale_x() - 1.0) > 0.0001) or
        (@abs(subject.style.scale_y() - 1.0) > 0.0001);
    const draw_bounds = if (has_surface_transform)
        runtime.world_bounds
    else
        (effect_state.begin_bounds orelse runtime.world_bounds);
    const draw_opacity = if (effect.kind == .opacity or effect.kind == .composited_group)
        (if (effect_state.draw_opacity) |opacity| opacity else effect.opacity)
    else
        1.0;
    const draw_transform = if (runtime.transform_id < target.property_tree.transforms.items.len)
        target.property_tree.transforms.items[runtime.transform_id].world
    else
        Transform2D.identity();

    return .{
        .source = if (has_surface_transform) "custom_surface_transform" else "plan_bridge",
        .effect_kind = @tagName(effect.kind),
        .requires_offscreen = effect.requires_offscreen,
        .has_plan_layer = effect_state.has_plan_layer,
        .draw_opacity = draw_opacity,
        .draw_bounds = draw_bounds,
        .use_draw_transform = has_surface_transform,
        .rotate = if (has_surface_transform) subject.style.rotate() else 0,
        .draw_transform = if (has_surface_transform) draw_transform else Transform2D.identity(),
    };
}

fn kvRowBool(cx: *Cx, label: []const u8, value: bool) !*Node {
    return kvRow(cx, label, if (value) "true" else "false");
}

fn kvRowFloat(cx: *Cx, label: []const u8, value: f32) !*Node {
    var buf: [12]u8 = undefined;
    return kvRow(cx, label, dv_fmt.fmtFloat(&buf, value));
}

fn kvRowRect(cx: *Cx, label: []const u8, rect: ComputedRect) !*Node {
    var buf: [64]u8 = undefined;
    const text = std.fmt.bufPrint(&buf, "{d:.1}, {d:.1}, {d:.1}, {d:.1}", .{ rect.x, rect.y, rect.w, rect.h }) catch "";
    return kvRow(cx, label, text);
}

fn buildRenderTab(cx: *Cx, target: *Cx, node: *Node, parent: *Node) !void {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const subject = resolveRenderAnimationSubject(target, node);
    const final_draw = resolveRenderFinalDraw(target, subject.node);

    // Section 1: RENDER REASONS (never early-return so Animation Subject & Final Draw remain visible!)
    const reason_sec = try beginInspectorSection(cx, parent, "RENDER REASONS", null);
    if (target.inspector.trace_store) |store| {
        var records: [50]debug_trace.RenderReasonRecord = undefined;
        const count = store.getRenderForNode(node.id, &records);
        if (count == 0) {
            _ = try core.adoptChild(cx, a, reason_sec, try core.text(cx, "No render reasons recorded yet. Interact with the target window.", .{
                .font_size = 10.5,
                .color = p.fg_muted,
            }));
        } else {
            var i: u32 = 0;
            while (i < count) : (i += 1) {
                const rec = records[i];
                var buf: [96]u8 = undefined;
                const line = std.fmt.bufPrint(&buf, "[F#{d}] {s} · {s}", .{
                    rec.frame,
                    @tagName(rec.reason),
                    rec.getSource(),
                }) catch "";

                const reason_color = switch (rec.reason) {
                    .layout_triggered, .sizing_triggered => p.warn_fg,
                    .explicit, .mount => p.fg_primary,
                    .transition_tick => p.fg_muted,
                    else => p.fg_secondary,
                };
                _ = try core.adoptChild(cx, a, reason_sec, try inlineText(cx, line, reason_color, 10.5));
            }
        }
    } else {
        _ = try core.adoptChild(cx, a, reason_sec, try core.text(cx, "No trace store active. Interact with the target window.", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
    }

    // Section 2: ANIMATION SUBJECT
    const anim_sec = try beginInspectorSection(cx, parent, "ANIMATION SUBJECT", subject.source);
    try anim_sec.appendChild(a, try kvRow(cx, "source", subject.source));
    try anim_sec.appendChild(a, try kvRowInt(cx, "node_id", @intCast(subject.node.id)));
    try anim_sec.appendChild(a, try kvRow(cx, "tag", @tagName(subject.node.tag)));
    if (subject.node.component_name) |cn| {
        try anim_sec.appendChild(a, try kvRow(cx, "component", cn));
    }
    if (subject.node.testId()) |tid| {
        try anim_sec.appendChild(a, try kvRow(cx, "test_id", tid));
    }
    try anim_sec.appendChild(a, try kvRowFloat(cx, "style.opacity", subject.node.getOpacity()));
    try anim_sec.appendChild(a, try kvRowFloat(cx, "style.translate_x", subject.node.style.translate_x));
    try anim_sec.appendChild(a, try kvRowFloat(cx, "style.translate_y", subject.node.style.translate_y));
    try anim_sec.appendChild(a, try kvRowFloat(cx, "style.scale_x", subject.node.style.scale_x()));
    try anim_sec.appendChild(a, try kvRowFloat(cx, "style.scale_y", subject.node.style.scale_y()));

    if (target.scene_runtime.get(subject.node.id)) |runtime| {
        try anim_sec.appendChild(a, try kvRowBool(cx, "runtime.composite_anim", runtime.has_active_composite_animation));
        try anim_sec.appendChild(a, try kvRowBool(cx, "runtime.transform_anim", runtime.has_active_transform_animation));
        try anim_sec.appendChild(a, try kvRowBool(cx, "runtime.opacity_anim", runtime.has_active_opacity_animation));
        try anim_sec.appendChild(a, try kvRowRect(cx, "runtime.world_bounds", runtime.world_bounds));
        if (runtime.transform_id < target.property_tree.transforms.items.len) {
            const transform = target.property_tree.transforms.items[runtime.transform_id].world.decompose();
            try anim_sec.appendChild(a, try kvRowFloat(cx, "world.translate_x", transform.translate[0]));
            try anim_sec.appendChild(a, try kvRowFloat(cx, "world.translate_y", transform.translate[1]));
            try anim_sec.appendChild(a, try kvRowFloat(cx, "world.scale_x", transform.scale[0]));
            try anim_sec.appendChild(a, try kvRowFloat(cx, "world.scale_y", transform.scale[1]));
            try anim_sec.appendChild(a, try kvRowFloat(cx, "world.rotate", transform.rotate));
        }
    }

    // Section 3: FINAL DRAW
    const draw_sec = try beginInspectorSection(cx, parent, "FINAL DRAW", if (final_draw) |fd| fd.effect_kind else null);
    if (final_draw) |fd| {
        try draw_sec.appendChild(a, try kvRow(cx, "source", fd.source));
        try draw_sec.appendChild(a, try kvRow(cx, "effect_kind", fd.effect_kind));
        try draw_sec.appendChild(a, try kvRowBool(cx, "requires_offscreen", fd.requires_offscreen));
        try draw_sec.appendChild(a, try kvRowBool(cx, "has_plan_layer", fd.has_plan_layer));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw_opacity", fd.draw_opacity));
        try draw_sec.appendChild(a, try kvRowRect(cx, "draw_bounds", fd.draw_bounds));
        try draw_sec.appendChild(a, try kvRowBool(cx, "use_draw_transform", fd.use_draw_transform));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "rotate", fd.rotate));
        const parts = fd.draw_transform.decompose();
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.translate_x", parts.translate[0]));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.translate_y", parts.translate[1]));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.scale_x", parts.scale[0]));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.scale_y", parts.scale[1]));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.rotate", parts.rotate));
        try draw_sec.appendChild(a, try kvRowFloat(cx, "draw.skew_x", parts.skew_x));
    } else {
        _ = try core.adoptChild(cx, a, draw_sec, try core.text(cx, "No active final draw surface state for this node.", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
    }
}

// ========== Trace Tab (Event Trace Timeline) ==========

fn buildTraceTab(cx: *Cx, target: *Cx, state: *DevToolsState, parent: *Node) !void {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const store = target.inspector.trace_store;
    const trace_sec = try beginInspectorSection(cx, parent, "EVENT TRACE", if (store) |s| (if (s.paused) "Paused" else "Live") else null);

    // Controls: Pause/Resume + Clear (quiet monochrome buttons)
    const toolbar = try core.adoptChild(cx, a, trace_sec, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 6,
        .height = .{ .px = 26 },
    }, .{}));

    {
        const is_paused = if (store) |s| s.paused else false;
        const pause_ctx = try state.frameAlloc().create(TracePauseCtx);
        pause_ctx.* = .{ .state = state };
        const details_scope = state.details_scope orelse state.scope.?;
        const pause_btn = try core.adoptChild(cx, a, toolbar, try Button(.{
            .label = if (is_paused) "Resume" else "Pause",
            .variant = .ghost,
            .size = .xs,
            .on_event = tracePauseEvent,
            .event_context = pause_ctx,
            .base_style = .{
                .height = .{ .px = 22 },
                .padding = Padding.symmetric(0, 8),
                .background = if (is_paused) p.accent_soft_bg else p.pill_bg,
                .border = .{ .width = 1, .color = if (is_paused) p.accent_border else p.border, .radius = 5 },
                .text_color = if (is_paused) p.accent else p.fg_secondary,
                .font_size = 10.5,
            },
            .hover_style = .{
                .background = p.surface_subtle,
                .border_color = p.border_strong,
                .text_color = p.fg_primary,
            },
        }).mount(details_scope, cx));
        _ = pause_btn;
    }

    {
        const clear_ctx = try state.frameAlloc().create(TraceClearCtx);
        clear_ctx.* = .{ .state = state };
        const details_scope = state.details_scope orelse state.scope.?;
        const clear_btn = try core.adoptChild(cx, a, toolbar, try Button(.{
            .label = "Clear",
            .variant = .ghost,
            .size = .xs,
            .on_event = traceClearEvent,
            .event_context = clear_ctx,
            .base_style = .{
                .height = .{ .px = 22 },
                .padding = Padding.symmetric(0, 8),
                .background = p.pill_bg,
                .border = .{ .width = 1, .color = p.border, .radius = 5 },
                .text_color = p.fg_secondary,
                .font_size = 10.5,
            },
            .hover_style = .{
                .background = p.surface_subtle,
                .border_color = p.border_strong,
                .text_color = p.fg_primary,
            },
        }).mount(details_scope, cx));
        _ = clear_btn;
    }

    if (store == null) {
        _ = try core.adoptChild(cx, a, trace_sec, try core.text(cx, "No trace store active.", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
        return;
    }

    var events_buf: [100]debug_trace.EventTraceRecord = undefined;
    const count = store.?.getRecentEvents(&events_buf);

    if (count == 0) {
        _ = try core.adoptChild(cx, a, trace_sec, try core.text(cx, "No events recorded yet. Interact with the target window.", .{
            .font_size = 10.5,
            .color = p.fg_muted,
        }));
        return;
    }

    const selected_id = target.inspector.selected_node_id;

    var i: u32 = 0;
    while (i < count) : (i += 1) {
        const rec = events_buf[i];
        var buf: [96]u8 = undefined;
        const line = std.fmt.bufPrint(&buf, "[F#{d}] {s} · {s} #{d} → {s}", .{
            rec.frame,
            @tagName(rec.event_kind),
            @tagName(rec.phase),
            rec.handler_node_id,
            @tagName(rec.result),
        }) catch "";

        const line_color = if (rec.result == .stop)
            p.err_fg
        else switch (rec.phase) {
            .capture => p.fg_muted,
            .target => p.fg_primary,
            .bubble => p.fg_secondary,
        };

        const is_related = selected_id != null and
            (rec.target_node_id == selected_id.? or rec.handler_node_id == selected_id.?);

        const row = try core.box(cx, .{
            .direction = .row,
            .align_items = .center,
            .width = .{ .grow = .{} },
            .height = .{ .px = 22 },
            .padding = Padding.symmetric(0, 6),
            .background = if (is_related) p.row_selected_bg else Color.TRANSPARENT,
            .border = .{ .radius = 4 },
            .cursor = .pointer,
            .overflow = .hidden,
        }, .{
            try inlineText(cx, line, line_color, 10.5),
        });
        var row_owned = true;
        errdefer if (row_owned) cx.freeNode(row);

        const trace_click_ctx = try state.frameAlloc().create(TraceClickCtx);
        trace_click_ctx.* = .{ .state = state, .node_id = rec.handler_node_id };
        row.behavior.events.on_event = traceClickEvent;
        row.behavior.events.event_context = trace_click_ctx;

        row_owned = false;
        _ = try core.adoptChild(cx, a, trace_sec, row);
    }
}

const TracePauseCtx = struct {
    state: *DevToolsState,
};

/// Trace toolbar button click in DevTools window, doesn't advance target frame_count, but Trace
/// content rebuilds only on target frame (not here explicit dirty), Pause text won't flip, Clear
/// leaves list residue, waits target chance frame.
fn markTraceDetailsDirty(state: *DevToolsState) void {
    state.details_dirty = true;
    if (state.cx) |c| c.needs_redraw = true;
}

fn tracePauseEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *TracePauseCtx = @ptrCast(@alignCast(context.?));
    if (ctx.state.liveTarget()) |target| if (target.inspector.trace_store) |store| {
        store.paused = !store.paused;
    };
    markTraceDetailsDirty(ctx.state);
    return .handled;
}

const TraceClearCtx = struct {
    state: *DevToolsState,
};

fn traceClearEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *TraceClearCtx = @ptrCast(@alignCast(context.?));
    if (ctx.state.liveTarget()) |target| if (target.inspector.trace_store) |store| {
        store.clear();
    };
    markTraceDetailsDirty(ctx.state);
    return .handled;
}

const TraceClickCtx = struct {
    state: *DevToolsState,
    node_id: u32,
};

fn traceClickEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *TraceClickCtx = @ptrCast(@alignCast(context.?));
    const target = ctx.state.liveTarget() orelse return .handled;
    target.inspector.selected_node_id = ctx.node_id;
    target.inspector.enabled = true;
    target.needs_redraw = true;
    return .handled;
}

// ========== UI helper functions ==========

fn stateRow(cx: *Cx, state: *DevToolsState, scoped: ScopedStateEntry) !*Node {
    const t = cx.tokens;
    const s = devtools_styles.palette(t);
    const details_scope = state.details_scope orelse state.scope.?;
    var row = try cx.createNode(.box, .{
        .direction = .column,
        .gap = 2,
        .height = .{ .fit = .{} },
        .padding = Padding{ .top = 4, .bottom = 4, .left = 6, .right = 6 },
        .width = .{ .grow = .{} },
        .border = .{ .radius = 4, .width = 1, .color = t.tokens.color.border },
    });
    cx.linkNodeToWorld(row);
    row.setBackgroundRaw(s.state_card_bg);

    // ID + type name same line
    var id_buf: [20]u8 = undefined;
    const id_str = std.fmt.bufPrint(&id_buf, "0x{x}", .{scoped.entry.id}) catch "0x0";
    const owned_id_str = scopeOwnedText(details_scope, id_str);
    const instance_id: u32 = @truncate(scoped.entry.id);
    var inst_buf: [20]u8 = undefined;
    const inst_str = std.fmt.bufPrint(&inst_buf, "#{d}", .{instance_id}) catch "#0";
    const owned_inst_str = scopeOwnedText(details_scope, inst_str);
    var source_buf: [24]u8 = undefined;
    const source_str = std.fmt.bufPrint(&source_buf, "node#{d}", .{scoped.source_node_id}) catch "node#0";
    const owned_source_str = scopeOwnedText(details_scope, source_str);

    const head_row = try cx.createNode(.box, .{
        .direction = .row,
        .gap = 4,
        .height = .{ .fit = .{} },
        .align_items = .center,
        .width = .{ .grow = .{} },
    });
    try head_row.appendChild(cx.allocator, try core.text(cx, scoped.entry.type_name, .{
        .font_size = 10,
        .color = t.tokens.color.fg_primary,
    }));
    try head_row.appendChild(cx.allocator, try inlineText(cx, owned_id_str, devtoolsMuted(t), 9));
    try head_row.appendChild(cx.allocator, try inlineText(cx, owned_inst_str, devtoolsMuted(t), 9));
    try head_row.appendChild(cx.allocator, try inlineText(cx, owned_source_str, devtoolsMuted(t), 9));

    var pretty_buf: [1024]u8 = undefined;
    const pretty = prettyStateValueInto(&pretty_buf, scoped.entry.valueSlice());
    var copy_buf: [1536]u8 = undefined;
    const copy_payload = std.fmt.bufPrint(&copy_buf, "id={s}\ninstance={d}\nsource_node={d}\ntype={s}\nvalue:\n{s}", .{
        id_str,
        instance_id,
        scoped.source_node_id,
        scoped.entry.type_name,
        pretty,
    }) catch pretty;
    const copy_text = scopeOwnedText(details_scope, copy_payload);
    const copy_ctx = scopeAllocCopyStateCtx(details_scope, cx, copy_text) orelse
        scopeAllocCopyStateCtx(details_scope, cx, "");
    const copy_ctx_ptr = copy_ctx orelse return row;
    const copy_btn = try Button(.{
        .label = "Copy",
        .variant = .ghost,
        .size = .xs,
        .base_style = .{
            .height = .{ .px = 20 },
            .padding = Padding.symmetric(0, 6),
            .background = s.pill_bg,
            .border = .{ .width = 1, .color = s.border, .radius = 4 },
            .text_color = s.fg_secondary,
            .font_size = 9.5,
        },
        .hover_style = .{
            .background = s.surface_subtle,
            .border_color = s.border_strong,
            .text_color = s.fg_primary,
        },
    }).mount(details_scope, cx);
    copy_btn.behavior.events.on_click = core.Cx.simpleHandler(copyStateClick, @ptrCast(copy_ctx_ptr));
    try head_row.appendChild(cx.allocator, copy_btn);

    try row.appendChild(cx.allocator, head_row);

    const wrap_cols: usize = 82;
    var it = std.mem.splitScalar(u8, pretty, '\n');
    while (it.next()) |line| {
        const trimmed = std.mem.trimEnd(u8, line, " \t\r");
        if (trimmed.len == 0) continue;
        var start: usize = 0;
        while (start < trimmed.len) {
            const end = @min(start + wrap_cols, trimmed.len);
            const seg = trimmed[start..end];
            try row.appendChild(cx.allocator, try core.text(cx, scopeOwnedText(details_scope, seg), .{
                .font_size = 10,
                .color = t.tokens.color.fg_secondary,
            }));
            start = end;
        }
    }

    return row;
}

fn findOwningComponent(node: *Node) *Node {
    var cur: ?*Node = node;
    while (cur) |n| : (cur = n.parent) {
        if (n.component_name != null) return n;
    }
    return node;
}

fn collectNodeDebugRefs(node: *Node, state_refs: *std.ArrayList(ScopedStateRef), signal_refs: *std.ArrayList(core.DebugSignalRef), alloc: std.mem.Allocator) void {
    for (node.meta.ownership.debug_slots.state_ptrs[0..node.meta.ownership.debug_slots.state_count]) |slot| {
        if (slot) |ptr| appendUniqueStateRef(state_refs, alloc, ptr, node.id);
    }
    for (node.meta.ownership.debug_slots.signals[0..node.meta.ownership.debug_slots.signal_count]) |slot| {
        if (slot) |sig| appendUniqueSignal(signal_refs, alloc, sig);
    }
}

/// Diagnostic: this function + appendUniqueSignal both append frame arena dedup collection for
/// State panel list. fail = show one fewer state/signal, no debugged app impact.
fn appendUniqueStateRef(list: *std.ArrayList(ScopedStateRef), alloc: std.mem.Allocator, ptr: *anyopaque, source_node_id: u32) void {
    for (list.items) |e| {
        if (e.ptr == ptr) return;
    }
    _ = list.append(alloc, .{
        .ptr = ptr,
        .source_node_id = source_node_id,
    }) catch {};
}

fn appendUniqueSignal(list: *std.ArrayList(core.DebugSignalRef), alloc: std.mem.Allocator, sig: core.DebugSignalRef) void {
    for (list.items) |e| {
        if (e.ptr == sig.ptr) return;
    }
    _ = list.append(alloc, sig) catch {};
}

fn signalValueText(sig: core.DebugSignalRef) []const u8 {
    if (sig.kind == .bool) {
        const s: *reactive.Signal(bool) = @ptrCast(@alignCast(sig.ptr));
        return if (s.peek()) "true" else "false";
    }
    return "<opaque>";
}

/// Diagnostic: pretty-print state raw value into multi-line indented text, write into caller
/// **fixed** buffer `out`.
/// All catch {} inside swallow NoSpaceLeft: buffer full stop, return written part, panel shows
/// truncated value, exactly wanted fallback.
fn prettyStateValueInto(out: []u8, raw: []const u8) []const u8 {
    if (raw.len == 0) return raw;
    if (out.len == 0) return out[0..0];
    var writer = std.Io.Writer.fixed(out);
    const w = &writer;

    var depth: usize = 0;
    var in_string = false;
    var escaped = false;
    var i: usize = 0;
    while (i < raw.len) : (i += 1) {
        const ch = raw[i];
        if (in_string) {
            _ = w.writeByte(ch) catch {};
            if (escaped) {
                escaped = false;
            } else if (ch == '\\') {
                escaped = true;
            } else if (ch == '"') {
                in_string = false;
            }
            continue;
        }

        switch (ch) {
            '"' => {
                in_string = true;
                _ = w.writeByte(ch) catch {};
            },
            '{', '[' => {
                _ = w.writeByte(ch) catch {};
                depth += 1;
                _ = w.writeByte('\n') catch {};
                writeIndent(w, depth);
            },
            '}', ']' => {
                if (depth > 0) depth -= 1;
                _ = w.writeByte('\n') catch {};
                writeIndent(w, depth);
                _ = w.writeByte(ch) catch {};
            },
            ',' => {
                _ = w.writeAll(",\n") catch {};
                writeIndent(w, depth);
            },
            '=' => {
                _ = w.writeAll(": ") catch {};
            },
            else => {
                _ = w.writeByte(ch) catch {};
            },
        }
    }

    return writer.buffered();
}

/// Diagnostic: only write indent spaces for prettyStateValueInto, fixed buffer writer, swallow
/// NoSpaceLeft, buffer full skip indent, show truncated OK.
fn writeIndent(writer: anytype, depth: usize) void {
    var i: usize = 0;
    while (i < depth) : (i += 1) {
        _ = writer.writeAll("  ") catch {};
    }
}

const CopyStateCtx = struct {
    cx: *Cx,
    text: []const u8,
};

const OwnedScopeText = struct {
    buf: []u8,
};

fn scopeOwnedText(scope: *Scope, text: []const u8) []const u8 {
    if (text.len == 0) return text;
    const dup = scope.allocator.dupe(u8, text) catch return text;
    const holder = scope.allocator.create(OwnedScopeText) catch {
        scope.allocator.free(dup);
        return text;
    };
    holder.* = .{ .buf = dup };
    scope.registerResource(@ptrCast(holder), struct {
        fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
            const owned: *OwnedScopeText = @ptrCast(@alignCast(ptr));
            alloc.free(owned.buf);
            alloc.destroy(owned);
        }
    }.destroy) catch {
        scope.allocator.free(dup);
        scope.allocator.destroy(holder);
        return text;
    };
    return holder.buf;
}

fn scopeAllocCopyStateCtx(scope: *Scope, cx: *Cx, text: []const u8) ?*CopyStateCtx {
    const ctx = scope.allocator.create(CopyStateCtx) catch return null;
    ctx.* = .{
        .cx = cx,
        .text = text,
    };
    scope.registerResource(@ptrCast(ctx), struct {
        fn destroy(ptr: *anyopaque, alloc: std.mem.Allocator) void {
            const c: *CopyStateCtx = @ptrCast(@alignCast(ptr));
            alloc.destroy(c);
        }
    }.destroy) catch {
        scope.allocator.destroy(ctx);
        return null;
    };
    return ctx;
}

fn copyStateClick(ctx_ptr: *anyopaque) void {
    const ctx: *CopyStateCtx = @ptrCast(@alignCast(ctx_ptr));
    if (ctx.text.len == 0) return;
    _ = core.platform_services.clipboardSetText(ctx.cx.system_sdk, ctx.text);
}

fn colorRow(cx: *Cx, label: []const u8, color: Color) !*Node {
    const t = cx.tokens;
    const p = devtools_styles.palette(t);
    const a = cx.allocator;
    const row = try cx.createNode(.box, .{
        .direction = .row,
        .gap = 10,
        .align_items = .center,
        .height = .{ .px = 26 },
        .width = .{ .grow = .{} },
    });

    const lbl = try core.text(cx, label, .{
        .font_size = 11,
        .color = p.fg_secondary,
    });
    lbl.style.width = .{ .px = 116 };
    lbl.style.flex_shrink = 0;
    try row.appendChild(a, lbl);

    const val_pill = try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 7,
        .width = .{ .grow = .{} },
        .height = .{ .px = 24 },
        .padding = Padding.symmetric(0, 8),
        .background = p.input_bg,
        .border = .{ .width = 1, .color = p.border, .radius = 5 },
    }, .{});

    const swatch = try cx.createNode(.box, .{
        .width = .{ .px = 12 },
        .height = .{ .px = 12 },
        .border = .{ .radius = 3, .width = 1, .color = p.border_strong },
        .flex_shrink = 0,
    });
    cx.linkNodeToWorld(swatch);
    swatch.setBackgroundRaw(color);
    try val_pill.appendChild(a, swatch);

    var color_buf: [32]u8 = undefined;
    const color_str = if (color.a == 255)
        std.fmt.bufPrint(&color_buf, "#{X:0>2}{X:0>2}{X:0>2}", .{ color.r, color.g, color.b }) catch ""
    else if (color.a == 0)
        "transparent"
    else
        std.fmt.bufPrint(&color_buf, "rgba({d},{d},{d},{d})", .{ color.r, color.g, color.b, color.a }) catch "";
    const color_lbl = try inlineText(cx, color_str, p.fg_primary, 11);
    color_lbl.style.width = .{ .grow = .{} };
    color_lbl.style.overflow = .hidden;
    try val_pill.appendChild(a, color_lbl);
    try attachHoverCopyToValue(cx, val_pill, p.input_bg, color_str, "devtools.details.copy_value");
    try row.appendChild(a, val_pill);

    return row;
}

fn styleColorRow(cx: *Cx, state: *DevToolsState, inspected: *Node, field: ?StyleField, label: []const u8, color: Color) !*Node {
    const row = try colorRow(cx, label, color);
    try appendStyleSourceLink(cx, state, inspected, field, row);
    return row;
}

fn kvRow(cx: *Cx, label: []const u8, value: []const u8) !*Node {
    const p = devtools_styles.palette(cx.tokens);
    const a = cx.allocator;
    const row = try cx.createNode(.box, .{
        .direction = .row,
        .gap = 10,
        .align_items = .center,
        .height = .{ .px = 24 },
        .width = .{ .grow = .{} },
    });
    const lbl = try core.text(cx, label, .{
        .font_size = 11,
        .color = p.fg_secondary,
    });
    lbl.style.width = .{ .px = 116 };
    lbl.style.flex_shrink = 0;
    try row.appendChild(a, lbl);
    const val_wrap = try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 4,
        .width = .{ .grow = .{} },
        .height = .{ .px = 22 },
        .padding = .{ .top = 0, .bottom = 0, .left = 4, .right = 4 },
        .border = .{ .radius = 4 },
        .overflow = .hidden,
    }, .{});
    const val = try inlineText(cx, value, p.fg_primary, 11);
    val.style.width = .{ .grow = .{} };
    val.style.overflow = .hidden;
    try val_wrap.appendChild(a, val);
    try attachHoverCopyToValue(cx, val_wrap, Color.TRANSPARENT, value, "devtools.details.copy_value");
    try row.appendChild(a, val_wrap);
    return row;
}

fn styleKvRow(cx: *Cx, state: *DevToolsState, inspected: *Node, field: ?StyleField, label: []const u8, value: []const u8) !*Node {
    const row = try kvRow(cx, label, value);
    try appendStyleSourceLink(cx, state, inspected, field, row);
    return row;
}

fn kvRowInt(cx: *Cx, label: []const u8, value: i64) !*Node {
    var buf: [16]u8 = undefined;
    const str = std.fmt.bufPrint(&buf, "{d}", .{value}) catch "0";
    return kvRow(cx, label, str);
}

fn styleKvRowInt(cx: *Cx, state: *DevToolsState, inspected: *Node, field: ?StyleField, label: []const u8, value: i64) !*Node {
    var buf: [16]u8 = undefined;
    const str = std.fmt.bufPrint(&buf, "{d}", .{value}) catch "0";
    return styleKvRow(cx, state, inspected, field, label, str);
}

fn inlineText(cx: *Cx, text_content: []const u8, color: Color, size: f32) !*Node {
    const node = try core.text(cx, "", .{
        .font_size = size,
        .color = color,
    });
    if (node.getText()) |old| {
        var t = old;
        try setTextContent(cx.allocator, &t, text_content);
        node.setText(t);
    }
    return node;
}

fn setTextContent(allocator: std.mem.Allocator, t: *core.TextProps, src: []const u8) !void {
    try t.setContent(allocator, src);
}

// ========== Search / filter ==========

fn nodeMatchesFilter(node: *Node, filter: []const u8) bool {
    if (filter.len == 0) return true;

    // #id filter
    if (filter[0] == '#') {
        if (filter.len > 1) {
            const id_num = std.fmt.parseInt(u32, filter[1..], 10) catch return false;
            return node.id == id_num;
        }
        return false;
    }

    // tag name match
    const tag_name = @tagName(node.tag);
    if (containsIgnoreCase(tag_name, filter)) return true;

    // component_name match
    if (node.component_name) |name| {
        if (containsIgnoreCase(name, filter)) return true;
    }

    // text content match
    if (node.getText()) |t| {
        if (t.content.len > 0 and containsIgnoreCase(t.content, filter)) return true;
    }

    return false;
}

fn subtreeMatchesFilter(node: *Node, filter: []const u8, depth: u32) bool {
    // Limit search depth, avoid deep recursion in large subtree
    const max_filter_depth = 512;
    if (depth >= max_filter_depth) return false;
    if (nodeMatchesFilter(node, filter)) return true;
    for (node.children.items) |child| {
        if (subtreeMatchesFilter(child, filter, depth + 1)) return true;
    }
    return false;
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len > haystack.len) return false;
    const end = haystack.len - needle.len + 1;
    var i: usize = 0;
    while (i < end) : (i += 1) {
        var match = true;
        for (0..needle.len) |j| {
            if (toLower(haystack[i + j]) != toLower(needle[j])) {
                match = false;
                break;
            }
        }
        if (match) return true;
    }
    return false;
}

fn toLower(c: u8) u8 {
    return if (c >= 'A' and c <= 'Z') c + 32 else c;
}

// ========== Tree stats ==========

const TreeStats = struct {
    total_nodes: u32 = 0,
    max_depth: u32 = 0,
    text_nodes: u32 = 0,
    box_nodes: u32 = 0,
};

fn collectTreeStats(node: *Node, depth: u32, stats: *TreeStats) void {
    const max_depth_limit = 512;
    const max_stats_nodes = 200_000;
    if (depth > max_depth_limit) return;
    if (stats.total_nodes >= max_stats_nodes) return;
    stats.total_nodes += 1;
    if (depth > stats.max_depth) stats.max_depth = depth;
    switch (node.tag) {
        .text => stats.text_nodes += 1,
        .box => stats.box_nodes += 1,
        else => {},
    }
    for (node.children.items) |child| {
        collectTreeStats(child, depth + 1, stats);
        if (stats.total_nodes >= max_stats_nodes) return;
    }
}

// ========== Node selection sync (retain mode) ==========

/// Retain mode: detect selected_node_id change, expand ancestors mark tree_dirty + scroll pending
fn syncTreeSelection(state: *DevToolsState, target: *Cx) void {
    const selected = target.inspector.selected_node_id;
    if (state.last_target_selected_id == selected) return;
    state.last_target_selected_id = selected;
    clearEditingState(state);

    if (state.view_mode == .performance) return;

    state.tree_auto_scroll_pending = false;
    state.tree_auto_scroll_id = null;

    const selected_id = selected orelse return;

    // Expand ancestor chain (ensure selected visible in flat_rows)
    if (target.root) |root| {
        if (findNodeById(root, selected_id)) |node| {
            revealInspectableAncestors(state, node);
        }
    }

    state.tree_auto_scroll_pending = true;
    state.tree_auto_scroll_id = selected_id;
    state.tree_dirty = true;
    state.details_dirty = true;
}

/// Retain mode: after rebuildFlatRows, scroll VirtualList to target row (centered after pick!).
fn applyTreeAutoScroll(state: *DevToolsState) void {
    if (!state.tree_auto_scroll_pending) return;
    const target_id = state.tree_auto_scroll_id orelse {
        state.tree_auto_scroll_pending = false;
        state.tree_auto_scroll_center = false;
        return;
    };

    const vl = state.vl_state orelse {
        state.tree_auto_scroll_pending = false;
        state.tree_auto_scroll_center = false;
        return;
    };

    // If we just switched from Console/Profiler back to Elements, viewport_height may still be 0
    // until layout finishes this frame: defer centering by 1 frame so we center accurately!
    if (state.tree_auto_scroll_center and vl.scroll_state.viewport_height <= 1.0) {
        if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
        return;
    }

    for (state.flat_rows.items, 0..) |entry, idx| {
        if (entry.node.id == target_id) {
            if (state.tree_auto_scroll_center) {
                virtual_list_mod.scrollIndexIntoView(vl, idx, .center);
            } else {
                virtual_list_mod.ensureVisible(vl, idx);
            }
            break;
        }
    }

    state.tree_auto_scroll_pending = false;
    state.tree_auto_scroll_center = false;
    state.tree_auto_scroll_id = null;
}

/// Diagnostic: mark selected node ancestors "expand" so visible in tree.
/// put fail = one level didn't auto-expand, user manual click works, pure UX.
fn revealInspectableAncestors(state: *DevToolsState, node: *Node) void {
    var cur = node.parent;
    while (cur) |n| : (cur = n.parent) {
        if (!n.frame_state.state_bits.flags.inspectable) continue;
        _ = state.collapsed.remove(n.id);
        _ = state.explicitly_expanded.put(n.id, true) catch {};
    }
}

fn computeRenderRect(node: *Node) ComputedRect {
    return node.globalRect();
}

fn findNodeById(node: *Node, id: u32) ?*Node {
    if (node.id == id) return node;
    for (node.children.items) |child| {
        if (findNodeById(child, id)) |hit| return hit;
    }
    return null;
}

// ========== Behavior / state ==========

// ========== Splitter vertical divider ==========

const SPLITTER_HIT_WIDTH: f32 = 8;
const SPLITTER_GUIDE_THICKNESS: f32 = 2;
const SPLITTER_GUIDE_FADE_LEN: f32 = 20;
const MIN_LEFT_PANEL: f32 = 220;
const MAX_LEFT_PANEL: f32 = 560;

fn mountDevtoolsSplitter(cx: *Cx, state: *DevToolsState) !*Node {
    const allocator = cx.allocator;
    const p = devtools_styles.palette(cx.tokens);
    const guide_color = p.accent;
    const guide_transparent = Color.rgba(guide_color.r, guide_color.g, guide_color.b, 0);

    const splitter = try core.box(cx, .{
        .width = .{ .px = SPLITTER_HIT_WIDTH },
        .height = .{ .grow = .{} },
        .align_items = .center,
        .justify = .center,
        .cursor = .ew_resize,
        .flex_shrink = 0,
    }, .{});
    splitter.style.cursor = .ew_resize;
    errdefer cx.freeNode(splitter);

    // Quiet at rest (opacity 0.0 -> clean 8px breathing gap beside Liquid Glass sidebar); reveals on drag!
    const line = try core.box(cx, .{
        .width = .{ .px = SPLITTER_GUIDE_THICKNESS },
        .height = .{ .grow = .{} },
        .direction = .column,
        .opacity = 0.0,
    }, .{});
    var line_owned = true;
    errdefer if (line_owned) cx.freeNode(line);
    const top_fade = try core.adoptChild(cx, allocator, line, try core.box(cx, .{
        .width = .{ .px = SPLITTER_GUIDE_THICKNESS },
        .height = .{ .px = SPLITTER_GUIDE_FADE_LEN },
    }, .{}));
    (try top_fade.style.ensureExtFallible(allocator)).gradient = core.Gradient{
        .from = guide_transparent,
        .to = guide_color,
        .direction = .vertical,
    };
    _ = try core.adoptChild(cx, allocator, line, try core.box(cx, .{
        .width = .{ .px = SPLITTER_GUIDE_THICKNESS },
        .height = .{ .grow = .{} },
        .background = guide_color,
    }, .{}));
    const bottom_fade = try core.adoptChild(cx, allocator, line, try core.box(cx, .{
        .width = .{ .px = SPLITTER_GUIDE_THICKNESS },
        .height = .{ .px = SPLITTER_GUIDE_FADE_LEN },
    }, .{}));
    (try bottom_fade.style.ensureExtFallible(allocator)).gradient = core.Gradient{
        .from = guide_color,
        .to = guide_transparent,
        .direction = .vertical,
    };
    line_owned = false;
    _ = try core.adoptChild(cx, allocator, splitter, line);
    state.splitter_node = splitter;
    state.splitter_line_node = line;

    splitter.behavior.events.on_event = devtoolsSplitterEvent;
    splitter.behavior.events.event_context = @ptrCast(state);

    return splitter;
}

fn devtoolsSplitterEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    const state: *DevToolsState = @ptrCast(@alignCast(context.?));
    const cx = state.cx orelse return .ignored;

    switch (event) {
        .mouse_down => |e| {
            state.splitter_dragging = true;
            state.splitter_drag_start_x = e.x;
            state.splitter_drag_start_w = state.left_panel_width;
            if (state.splitter_node) |sn| {
                sn.on_capture_lost = struct {
                    fn lost(node: *Node) void {
                        const s: *DevToolsState = @ptrCast(@alignCast(node.behavior.events.event_context.?));
                        s.splitter_dragging = false;
                    }
                }.lost;
                cx.setPointerCapture(sn);
                _ = cx.acquireCursor(sn, .ew_resize) catch {};
            }
            updateSplitterVisual(state, true);
            return .stop;
        },
        .mouse_move => |e| {
            if (state.splitter_dragging) {
                const delta = e.x - state.splitter_drag_start_x;
                const new_w = std.math.clamp(state.splitter_drag_start_w + delta, MIN_LEFT_PANEL, MAX_LEFT_PANEL);
                state.left_panel_width = new_w;
                if (state.sidebar_slot_node) |slot| {
                    slot.style.width = .{ .px = new_w };
                    slot.markSizingDirty();
                } else if (state.left_panel_node) |lp| {
                    lp.style.width = .{ .px = new_w };
                    lp.markSizingDirty();
                }
                return .stop;
            }
            return .ignored;
        },
        .mouse_up => {
            if (state.splitter_dragging) {
                state.splitter_dragging = false;
                cx.releasePointerCapture();
                cx.refreshCursor();
                updateSplitterVisual(state, false);
                return .stop;
            }
            return .ignored;
        },
        else => return .ignored,
    }
}

fn updateSplitterVisual(state: *DevToolsState, active: bool) void {
    const line = state.splitter_line_node orelse return;
    const opacity: f32 = if (active) 0.85 else 0.0;
    if (@abs(line.getOpacity() - opacity) <= 0.001) return;
    line.setOpacity(opacity);
    for (line.children.items) |seg| {
        seg.setOpacity(opacity);
    }
    if (state.cx) |c| c.needs_redraw = true;
}

const RowAction = enum { select, toggle, goto_source, copy_component };

const RowCtx = struct {
    state: *DevToolsState,
    node_id: u32,
    action: RowAction,
    is_currently_collapsed: bool = false,
    /// For .goto_source: the component_name to look up. Points into the target
    /// tree's node meta, which outlives the click.
    component_name: ?[]const u8 = null,
};

fn rowEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    const ctx: *RowCtx = @ptrCast(@alignCast(context.?));
    const md = switch (event) {
        .mouse_down => |m| m,
        else => return .ignored,
    };
    ctx.state.export_menu_open = false;

    // Right-click on any tree row opens the source-jump context menu (ohvIt Entry 3).
    if (md.button == .right and ctx.action == .select) {
        ctx.state.ctx_menu_open = true;
        ctx.state.ctx_menu_dirty = true;
        ctx.state.ctx_menu_node_id = ctx.node_id;
        ctx.state.ctx_menu_x = md.x;
        ctx.state.ctx_menu_y = md.y;
        if (ctx.state.cx) |c| c.needs_redraw = true;
        return .stop;
    }

    if (md.button != .left) return .ignored;
    ctx.state.ctx_menu_open = false;

    switch (ctx.action) {
        .select => {
            const target = ctx.state.liveTarget() orelse return .handled;
            target.inspector.selected_node_id = ctx.node_id;
            target.inspector.enabled = true;
            ctx.state.details_dirty = true;
            ctx.state.last_target_selected_id = null;
            ctx.state.tree_dirty = true;
            ctx.state.tree_force_rebuild = true;
            if (ctx.state.cx) |c| c.needs_redraw = true;
            return .handled;
        },
        .toggle => {
            ctx.state.toggle(ctx.node_id, ctx.is_currently_collapsed);
            ctx.state.tree_dirty = true;
            ctx.state.tree_force_rebuild = true;
            if (ctx.state.cx) |c| c.needs_redraw = true;
            return .stop;
        },
        .copy_component => {
            const target = ctx.state.liveTarget() orelse return .stop;
            const cx = ctx.state.cx orelse return .stop;
            if (target.root) |root| {
                if (findNodeById(root, ctx.node_id)) |node| {
                    if (node.component_name) |cname| {
                        copyTextWithFeedback(ctx.state, cx, cname);
                        return .stop;
                    }
                }
            }
            setFeedbackStatus(ctx.state, false, "Component name unavailable");
            return .stop;
        },
        .goto_source => {
            // component_name is borrowed from the target tree; validate the
            // target token before reading it.
            const target = ctx.state.liveTarget() orelse return .stop;
            const cx = ctx.state.cx orelse return .stop;
            const alloc = cx.allocator;
            // Walk node -> ancestors across all 3 tiers: Yix templateSite -> component_index -> DWARF styleOrigin.
            if (target.root) |root| {
                if (findNodeById(root, ctx.node_id)) |clicked_node| {
                    var cur: ?*Node = clicked_node;
                    while (cur) |node| : (cur = node.parent) {
                        if (node.sourceSite()) |site| {
                            if (site.hasPrimary()) {
                                if (source_link.resolveSourcePath(alloc, cx.io, site.file)) |abs| {
                                    defer alloc.free(abs);
                                    openResolvedWithFeedback(ctx.state, cx, .{
                                        .file = abs,
                                        .line = site.line,
                                        .col = if (site.col > 0) site.col else 1,
                                        .label = "yix",
                                    });
                                    return .stop;
                                } else |_| {}
                            }
                        }
                        if (node.component_name) |cname| {
                            if (source_link.resolveWithIo(alloc, cx.io, cname) catch null) |l| {
                                defer alloc.free(l.file);
                                openResolvedWithFeedback(ctx.state, cx, l);
                                return .stop;
                            }
                        }
                        if (source_link.addressResolutionAvailable()) {
                            if (node.styleOrigin(null)) |origin| {
                                const is_ret = origin.kind != .styled;
                                if (source_link.resolveAddress(alloc, cx.io, origin.address, is_ret) catch null) |res| {
                                    defer alloc.free(res.file);
                                    if (!inspector_mod.isInternalPlumbingSource(res.file)) {
                                        openResolvedWithFeedback(ctx.state, cx, res);
                                        return .stop;
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if (ctx.component_name) |name| {
                if (source_link.resolveWithIo(alloc, cx.io, name) catch null) |l| {
                    defer alloc.free(l.file);
                    openResolvedWithFeedback(ctx.state, cx, l);
                    return .stop;
                }
            }
            setFeedbackStatus(ctx.state, false, "Source file unavailable");
            return .stop;
        },
    }
}

fn onDetailsTabChange(state: *DevToolsState, tab_id: []const u8) void {
    const tab: ?DetailsTab = inline for (@import("zenit_reflection").fields(DetailsTab)) |f| {
        if (std.mem.eql(u8, tab_id, f.name)) break @fromBackingInt(@intCast(f.value));
    } else null;
    if (tab) |t| {
        state.export_menu_open = false;
        state.active_tab = t;
        // Exit Style/Layout tab edit mode on tab switch.
        clearEditingState(state);
        state.details_dirty = true;
        syncDetailsTabs(state);
        if (state.cx) |c| c.needs_redraw = true;
    }
}

/// Sync state.active_tab back to the Zenit Tabs(.underline) signal.
fn syncDetailsTabs(state: *DevToolsState) void {
    if (state.details_tab) |sig| sig.set(state.active_tab.idStr());
}

const PickModeCtx = struct {
    state: *DevToolsState,
};

fn pickModeEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *PickModeCtx = @ptrCast(@alignCast(context.?));
    ctx.state.export_menu_open = false;
    ctx.state.ctx_menu_open = false;
    const target = ctx.state.liveTarget() orelse return .handled;
    target.inspector.setPickMode(!target.inspector.pick_mode);
    target.needs_redraw = true;
    if (ctx.state.cx) |dev_cx| dev_cx.needs_redraw = true;
    return .handled;
}

fn devtoolsRootKeyEvent(event: Event, context: ?*anyopaque) EventResult {
    const state: *DevToolsState = @ptrCast(@alignCast(context orelse return .ignored));
    // Mirror Option/Alt (`⌥`) state from DevTools window to target Inspector so hovering
    // the Elements/Components tree while holding `⌥` renders live crimson distance rulers.
    if (state.liveTarget()) |target| {
        const next_alt: ?bool = switch (event) {
            .key_down => |k| (k.modifiers.alt or k.key == .left_alt or k.key == .right_alt),
            .key_up => |k| (k.modifiers.alt and k.key != .left_alt and k.key != .right_alt),
            .mouse_move => |m| m.modifiers.alt,
            else => null,
        };
        if (next_alt) |alt_on| {
            if (target.inspector.devtools_alt_down != alt_on) {
                target.inspector.devtools_alt_down = alt_on;
                if (alt_on) target.inspector.enabled = true;
                target.needs_redraw = true;
            }
        }
    }
    const kd = switch (event) {
        .mouse_down => {
            if (state.ctx_menu_open or state.export_menu_open) {
                state.ctx_menu_open = false;
                state.export_menu_open = false;
                if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
            }
            return .ignored;
        },
        .key_down => |k| k,
        else => return .ignored,
    };
    const target = state.liveTarget() orelse return .ignored;

    // ⌘⇧C (or Ctrl+Shift+C) toggles unified Pick mode (ohvIt Step 1 & Rule 4)
    if (inspector_mod.isPickToggleShortcut(kd.key, kd.modifiers)) {
        state.export_menu_open = false;
        state.ctx_menu_open = false;
        target.inspector.setPickMode(!target.inspector.pick_mode);
        target.needs_redraw = true;
        if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
        return .stop;
    }

    // ⌘↵ opens .yix/.zig source; ⌥⌘↵ opens .yss style source for selected node (ohvIt Entry 4)
    if (kd.key == .@"return" and (kd.modifiers.super or kd.modifiers.ctrl) and !kd.modifiers.shift and state.editing_field == null) {
        if (target.inspector.selected_node_id) |sid| {
            if (target.root) |root| {
                if (findNodeById(root, sid)) |node| {
                    const kind: inspector_mod.SourceJumpKind = if (kd.modifiers.alt) .style else .primary;
                    _ = target.inspector.openNodeSource(target, node, kind);
                    if (target.inspector.sourceFeedback().len > 0) {
                        setFeedbackStatus(state, target.inspector.source_feedback_ok, target.inspector.sourceFeedback());
                        state.last_source_feedback_seq = target.inspector.source_feedback_seq;
                    }
                    if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
                    return .stop;
                }
            }
        }
    }

    if (kd.key == .escape) {
        if (state.ctx_menu_open) {
            state.ctx_menu_open = false;
            if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
            return .stop;
        }
        if (state.export_menu_open) {
            state.export_menu_open = false;
            if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
            return .stop;
        }
        if (state.editing_field != null) {
            clearEditingState(state);
            state.details_dirty = true;
            if (state.cx) |dev_cx| {
                dev_cx.clearFocus();
                dev_cx.needs_redraw = true;
            }
            return .stop;
        }
        if (target.inspector.isPointerPicking()) {
            target.inspector.setPickMode(false);
            target.needs_redraw = true;
            if (state.cx) |dev_cx| dev_cx.needs_redraw = true;
            return .stop;
        }
    }
    // Keyboard navigation for Elements / Components tree (Up/Down select, Left/Right collapse/expand)
    if ((state.view_mode == .elements or state.view_mode == .components) and
        state.editing_field == null and
        !kd.modifiers.super and !kd.modifiers.ctrl and !kd.modifiers.alt)
    {
        const text_focused = if (state.cx) |dev_cx|
            if (dev_cx.focus_manager.getFocused()) |f| input_mod.editStateOf(f) != null else false
        else
            false;
        if (!text_focused and state.flat_rows.items.len > 0) {
            switch (kd.key) {
                .down, .up, .left, .right => {
                    const rows = state.flat_rows.items;
                    var cur_idx: ?usize = null;
                    if (target.inspector.selected_node_id) |sid| {
                        for (rows, 0..) |entry, idx| {
                            if (entry.node.id == sid) {
                                cur_idx = idx;
                                break;
                            }
                        }
                    }
                    switch (kd.key) {
                        .down => {
                            const next = if (cur_idx) |i| @min(i + 1, rows.len - 1) else 0;
                            selectTreeRowByIndex(state, target, next);
                            return .stop;
                        },
                        .up => {
                            const prev = if (cur_idx) |i| (if (i > 0) i - 1 else 0) else 0;
                            selectTreeRowByIndex(state, target, prev);
                            return .stop;
                        },
                        .right => {
                            const i = cur_idx orelse 0;
                            const entry = rows[i];
                            if (entry.has_children and entry.collapsed) {
                                state.toggle(entry.node.id, true);
                                state.tree_dirty = true;
                                state.tree_force_rebuild = true;
                                if (state.cx) |c| c.needs_redraw = true;
                            } else if (i + 1 < rows.len) {
                                selectTreeRowByIndex(state, target, i + 1);
                            }
                            return .stop;
                        },
                        .left => {
                            const i = cur_idx orelse 0;
                            const entry = rows[i];
                            if (entry.has_children and !entry.collapsed) {
                                state.toggle(entry.node.id, false);
                                state.tree_dirty = true;
                                state.tree_force_rebuild = true;
                                if (state.cx) |c| c.needs_redraw = true;
                            } else if (i > 0) {
                                var p = i;
                                while (p > 0) {
                                    p -= 1;
                                    if (rows[p].depth < entry.depth) {
                                        selectTreeRowByIndex(state, target, p);
                                        break;
                                    }
                                }
                            }
                            return .stop;
                        },
                        else => {},
                    }
                },
                else => {},
            }
        }
    }
    return .ignored;
}

fn selectTreeRowByIndex(state: *DevToolsState, target: *Cx, idx: usize) void {
    if (idx >= state.flat_rows.items.len) return;
    const node_id = state.flat_rows.items[idx].node.id;
    target.inspector.selected_node_id = node_id;
    target.inspector.enabled = true;
    target.needs_redraw = true;
    state.last_target_selected_id = null;
    state.tree_dirty = true;
    state.tree_force_rebuild = true;
    state.details_dirty = true;
    if (state.cx) |c| c.needs_redraw = true;
}

fn applyViewModeById(state: *DevToolsState, mode_id: []const u8) void {
    const mode: ?ViewMode = inline for (@import("zenit_reflection").fields(ViewMode)) |f| {
        if (std.mem.eql(u8, mode_id, f.name)) break @fromBackingInt(@intCast(f.value));
    } else null;
    if (mode) |m| {
        applyViewMode(state, m);
    }
}

fn applyViewMode(state: *DevToolsState, mode: ViewMode) void {
    if (state.view_mode == mode) return;
    state.view_mode = mode;
    state.tree_dirty = true;
    state.tree_force_rebuild = true;
    state.details_dirty = true;
    state.stats_dirty = true;
    if (state.cx) |c| c.needs_redraw = true;
}

fn viewModeId(mode: ViewMode) []const u8 {
    return switch (mode) {
        .elements => "elements",
        .components => "components",
        .console => "console",
        .performance => "performance",
    };
}

fn syncViewModeTabs(state: *DevToolsState) void {
    if (state.view_mode_tab) |sig| sig.set(viewModeId(state.view_mode));
}

const FilterChangeCtx = struct {
    state: *DevToolsState,
};

fn filterInputChanged(ctx: *FilterChangeCtx, new_value: []const u8) void {
    const len = @min(new_value.len, ctx.state.filter_buf.len);
    @memcpy(ctx.state.filter_buf[0..len], new_value[0..len]);
    ctx.state.filter_len = @intCast(len);
    ctx.state.tree_dirty = true;
    if (ctx.state.cx) |c| c.needs_redraw = true;
}

const CloseCtx = struct {
    handler: HandlerRef,
};

fn closeEvent(event: Event, context: ?*anyopaque) EventResult {
    if (context == null) return .ignored;
    switch (event) {
        .mouse_down => {},
        else => return .ignored,
    }
    const ctx: *CloseCtx = @ptrCast(@alignCast(context.?));
    ctx.handler.invoke();
    return .stop;
}

// ========== DevTools persistent state ==========

const DevToolsState = struct {
    initialized: bool = false,
    allocator: std.mem.Allocator = undefined,
    arena: std.heap.ArenaAllocator = undefined,
    collapsed: std.AutoHashMap(u32, bool) = undefined,
    /// User-expanded nodes (large subtrees collapsed by default, recorded here when expanded)
    explicitly_expanded: std.AutoHashMap(u32, bool) = undefined,
    /// Panel content scope: owns all components/resources under root.
    /// Disposed when theme toggles for full rebuild; root node (Cx.root) and hooks unchanged.
    scope: ?*Scope = null,
    /// Cx.root_scope (see ensureInit). Root node bound to it.
    root_scope: ?*Scope = null,
    /// Title shown in panel header, supplied by PanelOptions. Borrowed.
    title: []const u8 = "DevTools",
    /// Original mountPanel options; reused when header rebuilt on theme change.
    panel_opts: PanelOptions = .{},
    /// Header theme toggle clicked; devtoolsBeforeRender switches theme and rebuilds panel at safe
    /// point.
    theme_toggle_pending: bool = false,
    /// Scheme currently baked into the mounted DevTools panel tree; lets DevTools auto-rebuild
    /// when the host changes the app appearance externally.
    last_mounted_scheme: theme.ColorScheme = .light,

    // View mode
    view_mode: ViewMode = .elements,

    // Tab
    active_tab: DetailsTab = .layout,

    // Style real-time edit state
    editing_field: ?EditableField = null,
    editing_node_id: ?u32 = null,

    // Left/right split: left panel width + splitter drag state
    left_panel_width: f32 = 328,
    splitter_dragging: bool = false,
    splitter_drag_start_x: f32 = 0,
    splitter_drag_start_w: f32 = 0,
    sidebar_slot_node: ?*Node = null,
    left_panel_node: ?*Node = null,
    splitter_node: ?*Node = null,
    splitter_line_node: ?*Node = null,

    // Search filter
    filter_buf: [64]u8 = undefined,
    filter_len: u8 = 0,
    yix_only_filter: bool = false,
    yix_filter_btn: ?*Node = null,
    yix_filter_variant: ?*Signal(button_mod.ButtonVariant) = null,
    last_target_selected_id: ?u32 = null,
    tree_auto_scroll_pending: bool = false,
    tree_auto_scroll_id: ?u32 = null,

    /// Goto-source & copy-component button click contexts. Single hover row per panel; reused
    /// instances to avoid accumulation.
    goto_ctx: RowCtx = undefined,
    copy_comp_ctx: RowCtx = undefined,

    // VirtualList data source: flattened tree rows (persistent allocator)
    flat_rows: std.ArrayList(FlatTreeEntry) = .empty,

    // === Retained-mode fields ===
    target_cx: ?*Cx = null,
    target_lifetime: ?*Cx.LifetimeToken = null,
    cx: ?*Cx = null,
    last_seen_target_frame_count: u64 = 0,
    /// Previous frame mouse hover tree row slot. Row content rebuilt only when tree_dirty; hover
    /// changes render (goto button).
    last_hovered_row: ?*Node = null,
    tree_dirty: bool = true,
    tree_force_rebuild: bool = true,
    last_tree_fingerprint: u64 = 0,
    details_dirty: bool = true,
    stats_dirty: bool = true,
    vl_state: ?*virtual_list_mod.VirtualListState = null,
    details_identity_bar: ?*Node = null,
    details_content: ?*Node = null,
    stats_nodes_text: ?*Node = null,
    stats_depth_text: ?*Node = null,
    stats_cmds_text: ?*Node = null,
    stats_se_text: ?*Node = null,
    stats_frame_text: ?*Node = null,
    inspect_shell_node: ?*Node = null,
    console_shell_node: ?*Node = null,
    perf_shell_node: ?*Node = null,
    header_blur_node: ?*Node = null,
    // Console panel mirror. Events are deep copies, so target ring eviction is
    // safe while DevTools renders a frame.
    console_events: std.ArrayList(console_mod.Event) = .empty,
    console_filtered_indices: std.ArrayList(usize) = .empty,
    console_cursor: u64 = 0,
    console_revision: u64 = 0,
    console_clear_generation: u64 = 0,
    console_filter_buf: [128]u8 = undefined,
    console_filter_len: u8 = 0,
    console_level_mask: u8 = 0x1f,
    console_vl_state: ?*virtual_list_mod.VirtualListState = null,
    console_status_text: ?*Node = null,
    console_toolbar_node: ?*Node = null,
    console_filter_node: ?*Node = null,
    console_nav_err_count: ?u32 = null,
    /// Per-log-level toggle states of the Console filter buttons (button appearance is derived from
    /// them); released with the scope on panel rebuild.
    console_level_enabled: [5]?*Signal(bool) = @splat(null),
    // Performance / Frame Profiler retained node references
    perf_scroll_content: ?*Node = null,
    perf_rec_pill: ?*Node = null,
    perf_rec_dot: ?*Node = null,
    perf_rec_label: ?*Node = null,
    perf_paused: bool = false,
    perf_fps_text: ?*Node = null,
    perf_kpi_fps_sub: ?*Node = null,
    perf_bar_container: ?*Node = null,
    perf_bars: [perf_chart_sample_count]?*Node = @splat(null),
    perf_target_text: ?*Node = null,
    perf_timing_text: ?*Node = null,
    perf_kpi_time_sub: ?*Node = null,
    perf_summary_text: ?*Node = null,
    perf_kpi_scene_sub: ?*Node = null,
    perf_interaction_text: ?*Node = null,
    perf_cache_text: ?*Node = null,
    perf_kpi_cache_sub: ?*Node = null,
    perf_phase_vals: [3]?*Node = @splat(null),
    perf_phase_fills: [3]?*Node = @splat(null),
    perf_counter_vals: [5]?*Node = @splat(null),
    perf_mounted: bool = false,
    /// Frame count seen in perfBeforeRender (idle detection only; distinct from
    /// last_seen_target_frame_count for time-since-change detection).
    perf_seen_frame_count: u64 = 0,
    perf_last_frame_change: ?@import("zenit_time").Instant = null,
    /// Time buckets for scroll monitoring (100ms/bucket, 64 buckets ~= 6.4s window).
    /// Advances by wall clock while target idles; values: <0 = unfilled, 0 = idle, >0 = avg FPS.
    perf_live_fps: [perf_chart_sample_count]f32 = @splat(-1.0),
    /// Next bucket to write (ring cursor; render reads forward = oldest->newest)
    perf_live_head: usize = 0,
    perf_bucket_start: ?@import("zenit_time").Instant = null,
    perf_bucket_frames: u64 = 0,
    // Unified Floating Liquid Glass Header references (RnzAw: single Pick button + Tabs + Export/Theme)
    pick_btn_node: ?*Node = null,
    pick_btn_variant: ?*Signal(button_mod.ButtonVariant) = null,
    last_pick_completed_seq: u64 = 0,
    last_source_feedback_seq: u64 = 0,
    tree_auto_scroll_center: bool = false,
    export_menu_open: bool = false,
    export_menu_node: ?*Node = null,
    ctx_menu_open: bool = false,
    ctx_menu_dirty: bool = false,
    ctx_menu_node_id: ?u32 = null,
    ctx_menu_x: f32 = 0,
    ctx_menu_y: f32 = 0,
    ctx_menu_node: ?*Node = null,
    ctx_menu_scope: ?*Scope = null,
    export_status_pill: ?*Node = null,
    export_status_text: ?*Node = null,
    export_status_since: ?@import("zenit_time").Instant = null,
    view_mode_tabs_node: ?*Node = null,
    /// View-mode Tabs active page signal (set for programmatic switch)
    view_mode_tab: ?*Signal(?[]const u8) = null,
    /// View-mode Tabs items signal + 2-slot ping-pong buffer for zero-alloc badge updates
    view_mode_items_sig: ?*Signal([]const tabs_mod.TabItem) = null,
    view_mode_items_bufs: [2][4]tabs_mod.TabItem = undefined,
    view_mode_items_slot: u1 = 0,
    // Details tab bar reference (Zenit Tabs(.underline) driven by signal)
    details_tabs_node: ?*Node = null,
    details_tab: ?*Signal(?[]const u8) = null,
    details_pick_exclude_btn: ?*Node = null,
    details_pick_exclude_variant: ?*Signal(button_mod.ButtonVariant) = null,
    details_pick_exclude_disabled: ?*Signal(bool) = null,
    // Details area component scope (dispose + rebuild each time)
    details_scope: ?*Scope = null,

    fn ensureInit(self: *DevToolsState, cx: *Cx) !void {
        if (self.initialized) return;
        self.allocator = cx.allocator;
        self.arena = std.heap.ArenaAllocator.init(cx.allocator);
        self.collapsed = std.AutoHashMap(u32, bool).init(cx.allocator);
        self.explicitly_expanded = std.AutoHashMap(u32, bool).init(cx.allocator);

        if (cx.root_scope) |root_scope| {
            self.scope = root_scope;
        } else {
            const root_scope = try Scope.init(cx.allocator, null, cx.owner);
            cx.root_scope = root_scope;
            self.scope = root_scope;
        }
        self.root_scope = self.scope;
        self.initialized = true;
    }

    pub fn clearMountedNodeRefs(self: *DevToolsState) void {
        self.sidebar_slot_node = null;
        self.left_panel_node = null;
        self.splitter_node = null;
        self.splitter_line_node = null;
        self.yix_filter_btn = null;
        self.yix_filter_variant = null;
        self.last_hovered_row = null;
        self.vl_state = null;
        self.details_identity_bar = null;
        self.details_content = null;
        self.stats_nodes_text = null;
        self.stats_depth_text = null;
        self.stats_cmds_text = null;
        self.stats_se_text = null;
        self.stats_frame_text = null;
        self.inspect_shell_node = null;
        self.console_shell_node = null;
        self.perf_shell_node = null;
        self.header_blur_node = null;
        self.console_vl_state = null;
        self.console_status_text = null;
        self.console_toolbar_node = null;
        self.console_filter_node = null;
        self.console_nav_err_count = null;
        self.console_level_enabled = @splat(null);
        self.perf_scroll_content = null;
        self.perf_rec_pill = null;
        self.perf_rec_dot = null;
        self.perf_rec_label = null;
        self.perf_fps_text = null;
        self.perf_kpi_fps_sub = null;
        self.perf_bar_container = null;
        self.perf_bars = @splat(null);
        self.perf_target_text = null;
        self.perf_timing_text = null;
        self.perf_kpi_time_sub = null;
        self.perf_summary_text = null;
        self.perf_kpi_scene_sub = null;
        self.perf_interaction_text = null;
        self.perf_cache_text = null;
        self.perf_kpi_cache_sub = null;
        self.perf_phase_vals = @splat(null);
        self.perf_phase_fills = @splat(null);
        self.perf_counter_vals = @splat(null);
        self.perf_mounted = false;
        self.pick_btn_node = null;
        self.pick_btn_variant = null;
        self.export_menu_node = null;
        self.ctx_menu_open = false;
        self.ctx_menu_dirty = false;
        self.ctx_menu_node_id = null;
        self.ctx_menu_node = null;
        self.ctx_menu_scope = null;
        self.tree_auto_scroll_center = false;
        self.export_status_pill = null;
        self.export_status_text = null;
        self.export_status_since = null;
        self.view_mode_tabs_node = null;
        self.view_mode_tab = null;
        self.view_mode_items_sig = null;
        self.view_mode_items_slot = 0;
        self.details_tabs_node = null;
        self.details_tab = null;
        self.details_pick_exclude_btn = null;
        self.details_pick_exclude_variant = null;
        self.details_pick_exclude_disabled = null;
        self.last_tree_fingerprint = 0;
        self.tree_force_rebuild = true;
    }

    pub fn deinit(self: *DevToolsState) void {
        if (!self.initialized) return;
        // Note: do not dispose scope/details_scope here.
        // DevTools scope registered as Cx.root_scope; Cx.deinit unmounts and disposes before
        // freeing nodes.
        // This clears only DevToolsState containers, not scopes.
        self.details_scope = null;
        self.ctx_menu_scope = null;
        self.arena.deinit();
        self.collapsed.deinit();
        self.explicitly_expanded.deinit();
        self.flat_rows.deinit(self.allocator);
        for (self.console_events.items) |*event| event.deinit(self.allocator);
        self.console_events.deinit(self.allocator);
        self.console_filtered_indices.deinit(self.allocator);
        self.clearTarget();
        self.initialized = false;
    }

    fn setTarget(self: *DevToolsState, target: *Cx) void {
        attach(target);
        // Retain before releasing the previous marker so re-binding the same Cx
        // cannot transiently drop its token to zero.
        const next_lifetime = target.retainLifetimeToken();
        if (self.target_lifetime) |previous| previous.release();
        self.target_cx = target;
        self.target_lifetime = next_lifetime;
    }

    fn clearTarget(self: *DevToolsState) void {
        if (self.liveTarget()) |target| {
            if (target.inspector.tree_hover_node_id != null) {
                target.inspector.tree_hover_node_id = null;
                target.needs_redraw = true;
            }
        }
        if (self.target_lifetime) |token| token.release();
        self.target_lifetime = null;
        self.target_cx = null;
    }

    fn liveTarget(self: *const DevToolsState) ?*Cx {
        const token = self.target_lifetime orelse return null;
        if (!token.isAlive()) return null;
        return self.target_cx;
    }

    fn frameAlloc(self: *DevToolsState) std.mem.Allocator {
        return self.arena.allocator();
    }

    fn isCollapsed(self: *DevToolsState, id: u32) bool {
        return self.collapsed.get(id) != null;
    }

    /// Whether user manually expanded
    fn isExplicitlyExpanded(self: *DevToolsState, id: u32) bool {
        return self.explicitly_expanded.get(id) != null;
    }

    /// is_currently_collapsed: whether node displays as collapsed in UI (includes auto-collapse).
    /// Collapse/expand are display preference only. Put failure = this click not recorded; next
    /// frame follows default; no correctness impact.
    fn toggle(self: *DevToolsState, id: u32, is_currently_collapsed: bool) void {
        if (is_currently_collapsed) {
            // Current collapsed -> expand
            _ = self.collapsed.remove(id);
            _ = self.explicitly_expanded.put(id, true) catch {};
        } else {
            // Current expanded -> collapse
            _ = self.explicitly_expanded.remove(id);
            _ = self.collapsed.put(id, true) catch {};
        }
    }
};

fn getState(cx: *Cx) !*DevToolsState {
    const state_ptr = try cx.state(DevToolsState, DEVTOOLS_STATE_ID, DevToolsState{});
    try state_ptr.ensureInit(cx);
    return state_ptr;
}

test "DevTools root scope is owned by its Cx" {
    var cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();

    const state = try getState(cx);
    try std.testing.expect(state.scope != null);
    try std.testing.expect(cx.root_scope != null);
    try std.testing.expect(state.scope.? == cx.root_scope.?);
}

test "DevTools stops observing a target Cx that has been destroyed" {
    var target = try Cx.init(std.testing.allocator, std.testing.io);
    target.root = try core.box(target, .{}, .{});

    var dev = try Cx.init(std.testing.allocator, std.testing.io);
    defer dev.deinit();
    const panel = try mountPanel(dev, target, .{});
    dev.root = panel;

    target.deinit();

    // The retained liveness token is safe to read after `target` itself is
    // gone. Per-frame hooks and event helpers must stop at that boundary.
    devtoolsBeforeRender(panel);
    const state = try getState(dev);
    try std.testing.expect(state.liveTarget() == null);
    try std.testing.expect(!refreshConsole(dev));
}

test "DevTools header theme toggle flips scheme and rebuilds panel content" {
    var target = try Cx.init(std.testing.allocator, std.testing.io);
    defer target.deinit();
    target.root = try core.box(target, .{}, .{});

    var dev = try Cx.init(std.testing.allocator, std.testing.io);
    defer dev.deinit();
    dev.setTheme(&theme.light);
    const panel = try mountPanel(dev, target, .{});
    dev.root = panel;

    const state = try getState(dev);
    const old_header = state.pick_btn_node.?;
    const child_count = panel.children.items.len;
    try std.testing.expect(state.scope.? != state.root_scope.?);

    // Toggle only sets flag; do not mutate tree in event callback.
    try std.testing.expectEqual(EventResult.handled, themeToggleEvent(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, state));
    try std.testing.expect(dev.tokens == &theme.light);

    devtoolsBeforeRender(panel);
    try std.testing.expect(dev.tokens == &theme.dark);
    try std.testing.expect(target.tokens == &theme.dark);
    try std.testing.expect(!state.theme_toggle_pending);
    try std.testing.expectEqual(child_count, panel.children.items.len);
    try std.testing.expect(state.pick_btn_node != null and state.pick_btn_node.? != old_header);
    try std.testing.expectEqual(theme.dark.tokens.color.bg_primary, panel.getBackground());

    state.theme_toggle_pending = true;
    devtoolsBeforeRender(panel);
    try std.testing.expect(dev.tokens == &theme.light);
    try std.testing.expect(target.tokens == &theme.light);
    try std.testing.expectEqual(child_count, panel.children.items.len);
}

// Kept beside the private rebuild hooks so the regression reaches the real
// event, details and partial-panel failure paths rather than a synthetic tree.
test "renderer host DevTools theme details rows and failed panel rebuilds" {
    const a = std.testing.allocator;
    var host: @import("core").internal.recording_host.RecordingHost = undefined;
    host.init(a);
    defer host.deinit();
    const target = try Cx.init(a, std.testing.io);
    defer target.deinit();
    target.root = try core.box(target, .{}, .{});

    var failing = std.testing.FailingAllocator.init(a, .{});
    const dev = try Cx.init(failing.allocator(), std.testing.io);
    defer dev.deinit();
    const panel = try mountPanel(dev, target, .{});
    dev.root = panel;
    const state = try getState(dev);
    try host.expectForest(&.{ target.root.?, panel });

    target.inspector.selected_node_id = target.root.?.id;
    for (0..2) |_| {
        state.details_dirty = true;
        detailsBeforeRender(state.details_content.?);
        try host.expectForest(&.{ target.root.?, panel });
    }
    // Reuse a virtual tree row that already owns children.
    const row = try core.box(dev, .{}, .{});
    for (0..2) |_| {
        renderTreeRowRetained(row, 0, dev, state);
        try host.expectForest(&.{ target.root.?, panel, row });
    }
    dev.freeNode(row);

    _ = themeToggleEvent(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, state);
    devtoolsBeforeRender(panel);
    try host.expectForest(&.{ target.root.?, panel });

    // Offset zero fails the new scope; later offsets fail after panel assembly
    // has started. Recovery also exercises repeated owner subtree replacement.
    var partial_failures: usize = 0;
    for ([_]usize{ 0, 8, 32 }) |offset| {
        failing.fail_index = failing.alloc_index + offset;
        state.theme_toggle_pending = true;
        devtoolsBeforeRender(panel);
        const induced = failing.has_induced_failure;
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);
        try std.testing.expect(induced);
        try std.testing.expectEqual(@as(usize, 0), panel.children.items.len);
        if (state.scope != null) partial_failures += 1;
        try host.expectForest(&.{ target.root.?, panel });
        state.theme_toggle_pending = true;
        devtoolsBeforeRender(panel);
        try std.testing.expect(panel.children.items.len > 0);
        try host.expectForest(&.{ target.root.?, panel });
    }
    try std.testing.expect(partial_failures > 0);
}

test "DevTools titlebar_safe_top = 0 drops the titlebar spacer for hosts with their own header" {
    var target = try Cx.init(std.testing.allocator, std.testing.io);
    defer target.deinit();
    target.root = try core.box(target, .{}, .{});

    var with_spacer = try Cx.init(std.testing.allocator, std.testing.io);
    defer with_spacer.deinit();
    const a = try mountPanel(with_spacer, target, .{});
    with_spacer.root = a;

    var without = try Cx.init(std.testing.allocator, std.testing.io);
    defer without.deinit();
    const b = try mountPanel(without, target, .{ .titlebar_safe_top = 0 });
    without.root = b;

    try std.testing.expectEqual(a.children.items.len - 1, b.children.items.len);
    try std.testing.expectEqual(@as(f32, 28), a.children.items[0].style.height.px);
    try std.testing.expect(b.children.items[0].style.height != .px or b.children.items[0].style.height.px != 28);
}

test "DevTools float formatting accepts non-finite and extreme rect values" {
    var buf: [12]u8 = undefined;
    try std.testing.expectEqualStrings("nan", dv_fmt.fmtFloat(&buf, std.math.nan(f32)));
    try std.testing.expectEqualStrings("inf", dv_fmt.fmtFloat(&buf, std.math.inf(f32)));
    try std.testing.expectEqualStrings("-inf", dv_fmt.fmtFloat(&buf, -std.math.inf(f32)));

    const extreme = dv_fmt.fmtFloat(&buf, 1.0e30);
    try std.testing.expect(extreme.len > 0);
    try std.testing.expect(!std.mem.eql(u8, extreme, "0"));
}

test "setTextContent keeps full long text via owned storage" {
    var t = core.TextProps{};
    defer if (t.owned and t.content.len > 0) std.testing.allocator.free(t.content);

    const s = "1234567890abcdefg"; // 17 bytes
    try setTextContent(std.testing.allocator, &t, s);
    try std.testing.expect(t.owned);
    try std.testing.expectEqualStrings(s, t.content);
}

test "setTextContent keeps short text inline" {
    var t = core.TextProps{};
    const s = "short";
    try setTextContent(std.testing.allocator, &t, s);
    try std.testing.expect(!t.owned);
    try std.testing.expectEqualStrings(s, t.content);
}

fn testFindByTestId(node: *Node, test_id: []const u8) ?*Node {
    if (node.testId()) |own| {
        if (std.mem.eql(u8, own, test_id)) return node;
    }
    for (node.children.items) |child| {
        if (testFindByTestId(child, test_id)) |found| return found;
    }
    return null;
}

test "Style tab adds goto-source only for properties with tracked origins" {
    var target = try Cx.init(std.testing.allocator, std.testing.io);
    defer target.deinit();
    const inspected = try core.box(target, .{ .background = Color.BLACK }, .{});
    target.root = inspected;

    var dev = try Cx.init(std.testing.allocator, std.testing.io);
    defer dev.deinit();
    const state = try getState(dev);
    state.setTarget(target);
    const panel = try core.box(dev, .{}, .{});
    dev.root = panel;

    try buildStyleTab(dev, state, inspected, panel);
    const source_btn = testFindByTestId(panel, "devtools.style.goto_source") orelse
        return error.StyleSourceButtonMissing;
    try std.testing.expect(source_btn.behavior.events.on_event != null);
    try std.testing.expect(source_btn.behavior.events.event_context != null);

    // Gap not declared in this BoxStyle; cannot use background base.
    try std.testing.expect(inspected.styleOrigin(.gap) == null);
}

test "replaceTextContent upgrades long text to owned storage" {
    var t = core.TextProps{};
    defer if (t.owned and t.content.len > 0) std.testing.allocator.free(t.content);

    try setTextContent(std.testing.allocator, &t, "short");
    try replaceTextContent(std.testing.allocator, &t, "Timing(us): layout 1 | render 2 | encode 3 | flush 4 | total 5");

    try std.testing.expect(t.owned);
    try std.testing.expectEqualStrings("Timing(us): layout 1 | render 2 | encode 3 | flush 4 | total 5", t.content);
}

test "DevTools Console mirrors pre-mount history, pagination, filtering and clear" {
    var target = try Cx.init(std.testing.allocator, std.testing.io);
    defer target.deinit();
    target.console().configure(.{ .terminal_level = null, .max_entries = 2_000 });
    target.root = try core.box(target, .{ .width = .{ .px = 320 }, .height = .{ .px = 200 } }, .{});

    // More than one mirror page proves that a quiet target cannot strand the
    // second page after DevTools acknowledges the first revision.
    for (0..1_500) |i| target.console().debug("history-{d}", .{i});
    target.console().writeAt(.err, @src(), "needle-error", .{});

    var dev = try Cx.init(std.testing.allocator, std.testing.io);
    defer dev.deinit();
    const panel = try mountPanel(dev, target, .{});
    dev.root = panel;
    dev.setViewport(1_000, 700);
    try std.testing.expect(setViewMode(dev, "console"));
    try std.testing.expect(refreshConsole(dev));
    const console_state = try getState(dev);
    try std.testing.expect(switch (console_state.console_toolbar_node.?.style.width) {
        .grow => true,
        else => false,
    });
    try std.testing.expect(switch (console_state.console_filter_node.?.style.width) {
        .grow => true,
        else => false,
    });
    try std.testing.expectEqual(@as(usize, 1_501), consoleVisibleEventCount(dev));
    try std.testing.expect(consoleContainsText(dev, "history-1499"));
    try std.testing.expect(consoleContainsText(dev, "needle-error"));

    try std.testing.expect(setConsoleFilter(dev, "needle"));
    try std.testing.expectEqual(@as(usize, 1), consoleVisibleEventCount(dev));
    try std.testing.expect(setConsoleFilter(dev, ""));

    target.console().clear();
    try std.testing.expect(refreshConsole(dev));
    try std.testing.expectEqual(@as(usize, 0), consoleVisibleEventCount(dev));
    target.console().writeAt(.warn, @src(), "after-clear", .{});
    try std.testing.expect(refreshConsole(dev));
    try std.testing.expectEqual(@as(usize, 1), consoleVisibleEventCount(dev));
    try std.testing.expect(consoleContainsText(dev, "after-clear"));

    const source_slot = try core.box(dev, .{}, .{});
    defer dev.freeNode(source_slot);
    renderConsoleRow(source_slot, 0, dev, @ptrCast(try getState(dev)));
    try std.testing.expect(source_slot.behavior.events.event_context != null);
    try std.testing.expect(source_slot.behavior.events.on_event != null);
    try std.testing.expectEqual(core.CursorShape.pointer, source_slot.style.cursor);

    // Render the mounted Console tree once so the test covers the retained UI
    // hooks and virtualized row path in addition to the public mirror API.
    _ = dev.render();
}

// Make sure tests in `overlay` (and any other nested imports) get discovered
// when this file is reached via `ui.devtools`.
test {
    std.testing.refAllDecls(@This());
    _ = box_model;
}

pub fn wantsTraceCapture(cx: *Cx) bool {
    const state = getState(cx) catch return false;
    return state.active_tab == .render or state.active_tab == .trace;
}

pub fn syncTargetCx(cx: *Cx, target: *Cx) void {
    const state = getState(cx) catch return;
    state.setTarget(target);
}

pub fn setActiveTab(cx: *Cx, tab_id: []const u8) bool {
    const state = getState(cx) catch return false;
    onDetailsTabChange(state, tab_id);
    return std.mem.eql(u8, state.active_tab.idStr(), tab_id);
}

/// Current FPS: average of last ~1s (10 buckets) filled buckets. Buckets advance by wall clock;
/// target idle drops to 0.
fn liveCurrentFps(state: *const DevToolsState) u32 {
    var sum: f32 = 0;
    var n_buckets: usize = 0;
    var back: usize = 0;
    while (back < 10) : (back += 1) {
        const idx = (state.perf_live_head + perf_chart_sample_count - 1 - back) % perf_chart_sample_count;
        const val = state.perf_live_fps[idx];
        if (val < 0) continue;
        sum += val;
        n_buckets += 1;
    }
    if (n_buckets == 0) return 0;
    return @intFromFloat(@min(@as(f32, 999), @round(sum / @as(f32, @floatFromInt(n_buckets)))));
}

/// Performance panel scroll monitor current FPS (same source as panel FPS row). Real window probe
/// asserts "scroll advances after frame pause; FPS drops to 0".
pub fn perfCurrentFps(cx: *Cx) ?u32 {
    const state = getState(cx) catch return null;
    return liveCurrentFps(state);
}

pub fn setViewMode(cx: *Cx, mode_id: []const u8) bool {
    const state = getState(cx) catch return false;
    applyViewModeById(state, mode_id);
    return std.mem.eql(u8, viewModeId(state.view_mode), mode_id);
}

/// Programmatically toggle unified Pick mode on the target window observed by this DevTools panel.
pub fn setPickMode(cx: *Cx, active: bool) bool {
    const state = getState(cx) catch return false;
    const target = state.liveTarget() orelse return false;
    target.inspector.setPickMode(active);
    target.needs_redraw = true;
    cx.needs_redraw = true;
    return true;
}

/// Set the Elements-tree filter programmatically (same effect as typing in the
/// filter box). Matching rows are revealed regardless of collapse state, which
/// makes it the reliable way for a test to reach a deeply nested component.
pub fn setTreeFilter(cx: *Cx, filter: []const u8) bool {
    const state = getState(cx) catch return false;
    const len = @min(filter.len, state.filter_buf.len);
    @memcpy(state.filter_buf[0..len], filter[0..len]);
    state.filter_len = @intCast(len);
    state.tree_dirty = true;
    if (state.cx) |c| c.needs_redraw = true;
    return true;
}

/// Programmatic Console controls used by real-window probes and E2E fixtures.
pub fn refreshConsole(cx: *Cx) bool {
    const state = getState(cx) catch return false;
    const target = state.liveTarget() orelse return false;
    syncConsole(state, target);
    return true;
}

pub fn consoleVisibleEventCount(cx: *Cx) usize {
    const state = getState(cx) catch return 0;
    return state.console_filtered_indices.items.len;
}

pub fn consoleContainsText(cx: *Cx, text: []const u8) bool {
    const state = getState(cx) catch return false;
    for (state.console_filtered_indices.items) |index| {
        if (index < state.console_events.items.len and consoleContainsIgnoreCase(state.console_events.items[index].message, text)) return true;
    }
    return false;
}

pub fn setConsoleFilter(cx: *Cx, filter: []const u8) bool {
    const state = getState(cx) catch return false;
    const len = @min(filter.len, state.console_filter_buf.len);
    @memcpy(state.console_filter_buf[0..len], filter[0..len]);
    state.console_filter_len = @intCast(len);
    rebuildConsoleFilter(state);
    cx.needs_redraw = true;
    return true;
}

/// Copy the currently selected target subtree (or full target tree) as Pencil `.pen` v2.25 JSON
/// into the system clipboard. Same path as clicking the header "Copy Pen" button.
pub fn copyPen(cx: *Cx) bool {
    const state = getState(cx) catch return false;
    return copyPenAction(state);
}

/// Export the currently selected target subtree (or full target tree) as `ui-tree/v1` JSON via
/// native Save File dialog (or clipboard fallback when file dialogs are unavailable). Same path as
/// clicking the header "UI JSON" button.
pub fn exportUiJson(cx: *Cx) bool {
    const state = getState(cx) catch return false;
    return exportUiJsonAction(state);
}

// Full DevTools panel mount allocation-point OOM sweep (per-case GPA check leak; induced > 0
// prevents empty-spin).
// mountPanel needs target Cx; MountFn(scope, cx) form insufficient; custom here.
test "mountPanel 在任意分配点失败时不泄漏" {
    const t = std.testing;
    const total_allocs = blk: {
        var arena = std.heap.ArenaAllocator.init(t.allocator);
        defer arena.deinit();
        var counting = t.FailingAllocator.init(arena.allocator(), .{});
        const target = try Cx.init(t.allocator, std.testing.io);
        defer target.deinit();
        target.root = try core.box(target, .{}, .{});
        const dev = try Cx.init(counting.allocator(), std.testing.io);
        defer dev.deinit();
        const before = counting.alloc_index;
        dev.root = try mountPanel(dev, target, .{});
        break :blk counting.alloc_index - before;
    };
    try t.expect(total_allocs > 0);

    var induced: usize = 0;
    var leaked: usize = 0;
    var first_leak: ?usize = null;
    for (0..total_allocs) |failure_index| {
        var gpa = std.heap.DebugAllocator(.{ .safety = true }){};
        {
            var failing = t.FailingAllocator.init(gpa.allocator(), .{});
            const target = try Cx.init(t.allocator, std.testing.io);
            defer target.deinit();
            target.root = try core.box(target, .{}, .{});
            const dev = Cx.init(failing.allocator(), std.testing.io) catch {
                _ = gpa.deinit();
                continue;
            };
            failing.fail_index = failing.alloc_index + failure_index;
            failing.resize_fail_index = failing.resize_index + failure_index;
            const result = mountPanel(dev, target, .{});
            failing.fail_index = std.math.maxInt(usize);
            failing.resize_fail_index = std.math.maxInt(usize);
            if (result) |panel| {
                dev.root = panel;
            } else |_| {
                induced += 1;
                // State cannot hold dangling pointers to freed nodes after failure.
                const st = getState(dev) catch unreachable;
                try t.expect(st.splitter_node == null);
                try t.expect(st.splitter_line_node == null);
                try t.expect(st.vl_state == null);
                try t.expect(st.details_content == null);
                try t.expect(st.perf_fps_text == null);
                try t.expect(st.console_status_text == null);
                try t.expect(st.stats_nodes_text == null);
                try t.expect(st.view_mode_tabs_node == null);
                try t.expect(st.details_tabs_node == null);
                try t.expect(st.export_status_text == null);
            }
            dev.deinit();
        }
        if (gpa.deinit() == .leak) {
            leaked += 1;
            if (first_leak == null) first_leak = failure_index;
        }
    }
    // Empty-spin guard by ratio not absolute minimum (same meter as oom_sweep.zig): induced > 0
    // threshold lower than measured by three orders of magnitude; cannot block mount early-return
    // collapse.
    const min_induced = total_allocs / 2;
    if (induced < min_induced) {
        std.debug.print(
            "\n[{s}] sweep 覆盖坍塌: induced={d} / total_allocs={d}（要求 >= {d}）\n",
            .{ "devtools.mountPanel", induced, total_allocs, min_induced },
        );
    }
    try t.expect(induced >= min_induced);
    if (leaked > 0) std.debug.print("\n[devtools.mountPanel] LEAK at {d}/{d} failure points; induced={d}; first={?d}\n", .{ leaked, total_allocs, induced, first_leak });
    try t.expectEqual(@as(usize, 0), leaked);
}

test "devtools Copy Pen and Export UI JSON: clipboard, save dialog, fallback, selection, destroyed target" {
    const system_sdk_mod = @import("system_sdk");
    const MockBackend = struct {
        clipboard: std.ArrayList(u8) = .empty,
        save_path: ?[]const u8 = null,
        save_dialog_calls: usize = 0,
        last_suggested_name: [64]u8 = undefined,
        last_suggested_len: usize = 0,
        alloc: std.mem.Allocator,

        fn deinitFn(_: *anyopaque, _: std.mem.Allocator) void {}
        fn pumpFn(_: *anyopaque, _: *system_sdk_mod.EventQueue, _: u32) system_sdk_mod.SdkError!system_sdk_mod.PumpResult {
            return .{};
        }
        fn setTextFn(raw: *anyopaque, txt: []const u8) system_sdk_mod.SdkError!void {
            const self: *@This() = @ptrCast(@alignCast(raw));
            self.clipboard.clearRetainingCapacity();
            self.clipboard.appendSlice(self.alloc, txt) catch return system_sdk_mod.SdkError.OutOfMemory;
        }
        fn getTextFn(raw: *anyopaque, buf: []u8) system_sdk_mod.SdkError![]const u8 {
            const self: *@This() = @ptrCast(@alignCast(raw));
            if (self.clipboard.items.len > buf.len) return system_sdk_mod.SdkError.BufferTooSmall;
            @memcpy(buf[0..self.clipboard.items.len], self.clipboard.items);
            return buf[0..self.clipboard.items.len];
        }
        fn runDialogFn(raw: *anyopaque, req: system_sdk_mod.vtable.DialogRequest, buf: []u8) system_sdk_mod.SdkError!?[]const u8 {
            const self: *@This() = @ptrCast(@alignCast(raw));
            self.save_dialog_calls += 1;
            const n = @min(req.title.len, self.last_suggested_name.len);
            @memcpy(self.last_suggested_name[0..n], req.title[0..n]);
            self.last_suggested_len = n;
            const p = self.save_path orelse return null;
            if (p.len > buf.len) return system_sdk_mod.SdkError.BufferTooSmall;
            @memcpy(buf[0..p.len], p);
            return buf[0..p.len];
        }
    };

    const alloc = std.testing.allocator;
    var backend = MockBackend{ .alloc = alloc };
    defer backend.clipboard.deinit(alloc);

    const vtable_full = system_sdk_mod.BackendVTable{
        .name = "mock-devtools-export",
        .deinit = MockBackend.deinitFn,
        .pump_events = MockBackend.pumpFn,
        .clipboard = .{
            .set_text = MockBackend.setTextFn,
            .get_text = MockBackend.getTextFn,
        },
        .dialog = .{
            .run = MockBackend.runDialogFn,
        },
    };
    const caps_full = system_sdk_mod.Capabilities{
        .clipboard = true,
        .file_dialog = true,
    };

    var sdk_full = system_sdk_mod.SystemSdk.init(alloc, &backend, &vtable_full, caps_full);
    defer sdk_full.deinit();

    // Build a target UI tree with a nested card + text so we can test both full tree and selected subtree.
    const target = try Cx.init(alloc, std.testing.io);
    var target_alive = true;
    defer if (target_alive) target.deinit();
    target.setViewport(480, 320);

    const troot = try core.box(target, .{
        .direction = .column,
        .width = .{ .px = 480 },
        .height = .{ .px = 320 },
        .padding = Padding.all(16),
        .gap = 8,
        .background = Color.hex(0xFFFFFF),
    }, .{});
    const card = try core.box(target, .{
        .direction = .row,
        .width = .{ .px = 240 },
        .height = .{ .px = 64 },
        .padding = Padding.all(12),
        .background = Color.hex(0xF5F5F7),
        .border = .{ .width = 1, .radius = 10, .color = Color.hex(0xE0E0E5) },
    }, .{});
    card.setTestId("demo.card");
    const card_label = try core.text(target, "Hello Pen", .{
        .font_size = 14,
        .color = Color.hex(0x111111),
    });
    try card.appendChild(alloc, card_label);
    try troot.appendChild(alloc, card);
    target.root = troot;
    _ = target.render();

    // Mount DevTools panel with mock SDK attached.
    const dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.system_sdk = &sdk_full;
    dev.root = try mountPanel(dev, target, .{ .title = "Zenit App" });

    // Header exposes both buttons + status badge.
    const state = try getState(dev);
    try std.testing.expect(state.export_status_text != null);

    // 1. Copy Pen (full tree) via button click event.
    try std.testing.expectEqual(
        EventResult.handled,
        copyPenEvent(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, state),
    );
    try std.testing.expect(std.mem.indexOf(u8, backend.clipboard.items, "\"version\":\"2.25\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, backend.clipboard.items, "\"Hello Pen\"") != null);
    try std.testing.expectEqualStrings("Pen copied", state.export_status_text.?.getText().?.content);

    // 2. Copy Pen with selected subtree exports only that subtree.
    target.inspector.selected_node_id = card.id;
    try std.testing.expect(copyPen(dev));
    try std.testing.expect(std.mem.indexOf(u8, backend.clipboard.items, "\"demo.card\"") != null);
    try std.testing.expectEqualStrings("Pen node copied", state.export_status_text.?.getText().?.content);

    // 3. Export UI JSON via native Save dialog -> writes valid ui-tree/v1 file on disk.
    var tmp_dir = std.testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const tmp_abs = try tmp_dir.dir.realPathFileAlloc(std.testing.io, ".", alloc);
    defer alloc.free(tmp_abs);
    const out_path = try std.fs.path.join(alloc, &.{ tmp_abs, "exported-ui.json" });
    defer alloc.free(out_path);
    backend.save_path = out_path;

    try std.testing.expectEqual(
        EventResult.handled,
        exportUiJsonEvent(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, state),
    );
    try std.testing.expectEqual(@as(usize, 1), backend.save_dialog_calls);
    try std.testing.expect(std.mem.startsWith(u8, backend.last_suggested_name[0..backend.last_suggested_len], "zenit-node-"));
    try std.testing.expectEqualStrings("JSON exported", state.export_status_text.?.getText().?.content);

    const written = try tmp_dir.dir.readFileAlloc(std.testing.io, "exported-ui.json", alloc, .limited(256 * 1024));
    defer alloc.free(written);
    try std.testing.expect(std.mem.indexOf(u8, written, "\"schema\":\"ui-tree/v1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, written, "\"Hello Pen\"") != null);

    // 4. Cancelled Save dialog returns false quietly without overwriting status with error.
    backend.save_path = null;
    try std.testing.expect(!exportUiJson(dev));
    try std.testing.expectEqual(@as(usize, 2), backend.save_dialog_calls);

    // 5. Fallback to clipboard when file_dialog capability is absent.
    const caps_clip_only = system_sdk_mod.Capabilities{
        .clipboard = true,
    };
    var sdk_clip_only = system_sdk_mod.SystemSdk.init(alloc, &backend, &vtable_full, caps_clip_only);
    defer sdk_clip_only.deinit();
    dev.system_sdk = &sdk_clip_only;
    target.inspector.selected_node_id = null;

    try std.testing.expect(exportUiJson(dev));
    try std.testing.expect(std.mem.indexOf(u8, backend.clipboard.items, "\"schema\":\"ui-tree/v1\"") != null);
    try std.testing.expectEqualStrings("JSON copied", state.export_status_text.?.getText().?.content);

    // 6. Destroyed target Cx: both actions become safe no-ops without UAF.
    target.deinit();
    target_alive = false;
    try std.testing.expect(!copyPen(dev));
    try std.testing.expect(!exportUiJson(dev));
}

test "devtools locator mode: yix/yss hover, callsite stepping, click-to-open, shift-keep and cancel" {
    const Capture = struct {
        var file_buf: [512]u8 = undefined;
        var file_len: usize = 0;
        var line: u32 = 0;
        var col: u32 = 0;
        var calls: usize = 0;

        fn reset() void {
            file_len = 0;
            line = 0;
            col = 0;
            calls = 0;
        }

        fn hook(loc: source_link.Resolved) void {
            const n = @min(loc.file.len, file_buf.len);
            @memcpy(file_buf[0..n], loc.file[0..n]);
            file_len = n;
            line = loc.line;
            col = loc.col;
            calls += 1;
        }
    };

    const alloc = std.testing.allocator;
    source_link.configure(.{
        .framework_root = "/fake/zenit",
        .app = .{ .entries = &.{}, .root = "/fake/app" },
    });
    source_link.setOpenHookForTest(Capture.hook);
    defer source_link.setOpenHookForTest(null);
    Capture.reset();

    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const root = try core.box(target, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column }, .{});
    const row = try core.box(target, .{ .width = .{ .px = 400 }, .height = .{ .px = 60 }, .direction = .row }, .{});
    row.component_name = "SettingRow";
    // Simulate Yix definition + outer caller callsite on SettingRow root.
    row.recordSourceSite("src/app/preferences/controls.yix", 27, 12, "SettingRow", "row");
    row.recordSourceSite("src/app/preferences/window.yix", 118, 9, "GeneralPage", "SettingRow");

    const title = try core.text(target, "Auto-save interval", .{ .font_size = 13 });
    title.recordSourceSite("src/app/preferences/controls.yix", 29, 13, "SettingRow", "text");
    title.recordStyleSource("src/app/preferences/styles.yss", "setting_title", 68);

    const zig_box = try core.box(target, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } }, .{});
    const anon = try target.createNode(.box, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } });
    try row.appendChild(alloc, title);
    try row.appendChild(alloc, zig_box);
    try row.appendChild(alloc, anon);
    try root.appendChild(alloc, row);
    target.root = root;
    target.layout();
    _ = target.render();

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 900, .height = 500 };
    dev.root = try mountPanel(dev, target, .{ .title = "DevTools" });
    const state = try getState(dev);

    // 1. Toggle unified Pick button (single entry, no Locator button): activates pick_mode.
    const pick_btn = state.pick_btn_node orelse return error.MissingPickButton;
    try std.testing.expectEqual(
        EventResult.handled,
        pick_btn.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, pick_btn.behavior.events.event_context),
    );
    try std.testing.expect(target.inspector.pick_mode);

    // Switch DevTools to Console before picking so we verify picking auto-switches back to Elements!
    try std.testing.expect(setViewMode(dev, "console"));
    dev.layout();
    _ = dev.render();

    // 2. Hover title node in target window: box-model hover overlay renders & cursor is crosshair.
    const title_rect = inspector_mod.nodeWorldRect(title);
    const tx = title_rect.x + title_rect.w * 0.5;
    const ty = title_rect.y + title_rect.h * 0.5;
    target.handleMouseMoveEx(tx, ty, .{});
    try std.testing.expectEqual(@as(?u32, title.id), target.inspector.hover_node_id);
    try std.testing.expectEqual(core.CursorShape.crosshair, target.current_cursor);
    _ = target.render();

    // 3. Left click selects title node, exits pick_mode, increments focus_devtools_seq, does NOT open editor!
    const focus_seq0 = target.inspector.focus_devtools_seq;
    target.handleMouseDownEx(tx, ty, .left, .{});
    try std.testing.expectEqual(@as(usize, 0), Capture.calls);
    try std.testing.expectEqual(@as(?u32, title.id), target.inspector.selected_node_id);
    try std.testing.expect(!target.inspector.pick_mode);
    try std.testing.expectEqual(focus_seq0 + 1, target.inspector.focus_devtools_seq);

    // DevTools switches back to Elements tab and reveals selected node.
    dev.layout();
    _ = dev.render();
    try std.testing.expectEqual(ViewMode.elements, state.view_mode);

    // 4. Jump to source inside DevTools via ⌘↵ (.yix) and ⌥⌘↵ (.yss)!
    _ = devtoolsRootKeyEvent(.{ .key_down = .{ .key = .@"return", .modifiers = .{ .super = true } } }, state);
    try std.testing.expectEqual(@as(usize, 1), Capture.calls);
    try std.testing.expectEqualStrings("/fake/app/src/app/preferences/controls.yix", Capture.file_buf[0..Capture.file_len]);
    try std.testing.expectEqual(@as(u32, 29), Capture.line);
    try std.testing.expectEqual(@as(u32, 13), Capture.col);
    try std.testing.expectEqualStrings("Opened controls.yix:29:13", state.export_status_text.?.getText().?.content);

    _ = devtoolsRootKeyEvent(.{ .key_down = .{ .key = .@"return", .modifiers = .{ .super = true, .alt = true } } }, state);
    try std.testing.expectEqual(@as(usize, 2), Capture.calls);
    try std.testing.expectEqualStrings("/fake/app/src/app/preferences/styles.yss", Capture.file_buf[0..Capture.file_len]);
    try std.testing.expectEqual(@as(u32, 68), Capture.line);

    // 5. Shift+Click keeps pick_mode active (no focus_devtools_seq bump) + ArrowUp steps to parent!
    try std.testing.expect(setPickMode(dev, true));
    target.handleMouseMoveEx(tx, ty, .{});
    target.handleKeyDown(.up, .{});
    const focus_seq1 = target.inspector.focus_devtools_seq;
    target.handleMouseDownEx(tx, ty, .left, .{ .shift = true });
    try std.testing.expect(target.inspector.pick_mode); // stayed active because Shift was held!
    try std.testing.expectEqual(focus_seq1, target.inspector.focus_devtools_seq);
    try std.testing.expectEqual(@as(?u32, row.id), target.inspector.selected_node_id);

    // 6. Option (⌥) distance measurement overlay between locked selection and another node renders cleanly.
    const zb_rect = inspector_mod.nodeWorldRect(zig_box);
    target.handleMouseMoveEx(zb_rect.x + 5, zb_rect.y + 5, .{ .alt = true });
    try std.testing.expect(target.inspector.alt_down);
    try std.testing.expectEqual(@as(?u32, zig_box.id), target.inspector.measure_hover_id);
    _ = target.render();

    // 7. Escape and Right-Click cancel pick_mode cleanly while preserving selection.
    target.handleKeyDown(.escape, .{});
    try std.testing.expect(!target.inspector.pick_mode);
    try std.testing.expectEqual(@as(?u32, row.id), target.inspector.selected_node_id);

    try std.testing.expect(setPickMode(dev, true));
    target.handleMouseDownEx(tx, ty, .right, .{});
    try std.testing.expect(!target.inspector.pick_mode);
    try std.testing.expectEqual(@as(?u32, row.id), target.inspector.selected_node_id);
}

test "DevTools Elements E2E: zero bottom void, borderless non-bold selection, hover stability, YIX filter, tabs, edit Enter/Esc, keyboard nav" {
    const alloc = std.testing.allocator;

    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{
        .direction = .column,
        .width = .{ .px = 800 },
        .height = .{ .px = 600 },
        .gap = 8,
    }, .{});
    const yix_box = try core.box(target, .{
        .direction = .row,
        .width = .{ .px = 200 },
        .height = .{ .px = 40 },
        .gap = 12,
    }, .{});
    yix_box.component_name = "SidebarItem";
    yix_box.recordSourceSite("src/sidebar.yix", 14, 5, "SidebarItem", "box");
    const plain_box = try core.box(target, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 24 },
    }, .{});
    try troot.appendChild(alloc, yix_box);
    try troot.appendChild(alloc, plain_box);
    target.root = troot;
    target.layout();
    _ = target.render();

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.setTheme(&theme.light);
    dev.viewport = .{ .width = 1000, .height = 640 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    dev.layout();
    _ = dev.render();

    // 1. Hidden shells use display=.none so Elements fills 100% of viewport height (no 44px bottom void!)
    try std.testing.expectEqual(core.Display.flex, state.inspect_shell_node.?.style.display);
    try std.testing.expectEqual(core.Display.none, state.console_shell_node.?.style.display);
    try std.testing.expectEqual(core.Display.none, state.perf_shell_node.?.style.display);
    try std.testing.expectApproxEqAbs(@as(f32, 640), state.inspect_shell_node.?.globalRect().h, 1.0);

    // 2. Selected tree row has ZERO border width (no crescent / rightward shift) and non-bold <tag>
    target.inspector.selected_node_id = yix_box.id;
    dev.layout();
    _ = dev.render();
    const row_slot = try core.box(dev, .{}, .{});
    defer dev.freeNode(row_slot);
    renderTreeRowRetained(row_slot, 1, dev, state);
    try std.testing.expectEqual(@as(f32, 0), row_slot.style.border.width);
    try std.testing.expectEqual(@as(f32, 6), row_slot.style.border.radius);
    try std.testing.expectEqual(@as(u16, 400), row_slot.children.items[1].getText().?.font_weight);

    // 3. YIX filter chip is directly hit-testable (not hijacked by search input) and filters non-YIX nodes out
    try std.testing.expectEqual(@as(usize, 3), state.flat_rows.items.len);
    const yix_btn = state.yix_filter_btn orelse return error.MissingYixBtn;
    const yix_rect = yix_btn.globalRect();
    dev.handleMouseDownEx(yix_rect.x + yix_rect.w * 0.5, yix_rect.y + yix_rect.h * 0.5, .left, .{});
    dev.handleMouseUpEx(yix_rect.x + yix_rect.w * 0.5, yix_rect.y + yix_rect.h * 0.5, .left, .{});
    try std.testing.expect(state.yix_only_filter);
    _ = dev.render();
    try std.testing.expectEqual(@as(usize, 2), state.flat_rows.items.len); // troot (ancestor) + yix_box only
    // Toggle YIX off via real coordinate click
    dev.handleMouseDownEx(yix_rect.x + yix_rect.w * 0.5, yix_rect.y + yix_rect.h * 0.5, .left, .{});
    dev.handleMouseUpEx(yix_rect.x + yix_rect.w * 0.5, yix_rect.y + yix_rect.h * 0.5, .left, .{});
    try std.testing.expect(!state.yix_only_filter);
    _ = dev.render();
    try std.testing.expectEqual(@as(usize, 3), state.flat_rows.items.len);

    // 4. Hover stability across target frame tick + transient tree_hover_node_id sync
    const first_vl_slot = state.vl_state.?.pool_nodes[0];
    const slot_rect = first_vl_slot.globalRect();
    dev.handleMouseMoveEx(slot_rect.x + 20, slot_rect.y + slot_rect.h * 0.5, .{});
    dev.needs_redraw = true;
    _ = dev.render();
    try std.testing.expectEqual(@as(?u32, troot.id), target.inspector.tree_hover_node_id);
    target.frame_count += 1;
    dev.needs_redraw = true;
    _ = dev.render();
    try std.testing.expectEqual(first_vl_slot, hoveredTreeRow(dev).?);
    try std.testing.expectEqual(@as(?u32, troot.id), target.inspector.tree_hover_node_id);
    // Leaving tree row hover immediately clears App UI highlight while preserving DevTools selection.
    dev.handlePointerLeave();
    _ = dev.render();
    try std.testing.expectEqual(@as(?u32, null), target.inspector.tree_hover_node_id);
    try std.testing.expectEqual(@as(?u32, yix_box.id), target.inspector.selected_node_id);

    // 5. Details sub-tabs (all 6) switch cleanly & Render tab renders Animation Subject even with 0 trace reasons
    for ([_][]const u8{ "layout", "style", "state", "events", "render", "trace" }) |tid| {
        try std.testing.expect(setActiveTab(dev, tid));
        _ = dev.render();
    }
    try std.testing.expect(setActiveTab(dev, "render"));
    _ = dev.render();
    // Render tab always has 3 sections (Render Reasons, Animation Subject, Final Draw)
    try std.testing.expectEqual(@as(usize, 3), state.details_content.?.children.items.len);

    // 6. Editable property field opens on click, exits cleanly on Escape, and commits/exits on Enter
    try std.testing.expect(setActiveTab(dev, "layout"));
    _ = dev.render();
    const gap_val = testFindByTestId(state.details_content.?, "devtools.style.gap.value") orelse return error.MissingGapValue;
    _ = gap_val.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, gap_val.behavior.events.event_context);
    try std.testing.expectEqual(@as(?EditableField, .gap), state.editing_field);
    _ = dev.render();
    // Escape exits edit mode
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .escape, .modifiers = .{} } }, state));
    try std.testing.expect(state.editing_field == null);

    // 7. Quick-action Exclude from pick toggles selected node flag & Export popover closes on Escape
    const pick_ex = state.details_pick_exclude_btn orelse return error.MissingPickExclude;
    try std.testing.expect(!yix_box.frame_state.state_bits.flags.inspect_pick_disabled);
    try std.testing.expectEqual(EventResult.stop, pick_ex.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, pick_ex.behavior.events.event_context));
    try std.testing.expect(yix_box.frame_state.state_bits.flags.inspect_pick_disabled);

    state.export_menu_open = true;
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .escape, .modifiers = .{} } }, state));
    try std.testing.expect(!state.export_menu_open);

    // 8. ArrowDown / ArrowUp tree keyboard navigation
    target.inspector.selected_node_id = troot.id;
    _ = dev.render();
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .down, .modifiers = .{} } }, state));
    try std.testing.expectEqual(@as(?u32, yix_box.id), target.inspector.selected_node_id);
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .down, .modifiers = .{} } }, state));
    try std.testing.expectEqual(@as(?u32, plain_box.id), target.inspector.selected_node_id);
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .up, .modifiers = .{} } }, state));
    try std.testing.expectEqual(@as(?u32, yix_box.id), target.inspector.selected_node_id);
}

test "DevTools Elements: default expanded root (>500 nodes), Locate height clamp, Portal/Notification pass-through inspect, pick_completed_seq" {
    const alloc = std.testing.allocator;

    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    attach(target);
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{
        .direction = .column,
        .width = .{ .px = 800 },
        .height = .{ .px = 600 },
    }, .{});
    const under_btn = try core.box(target, .{
        .width = .{ .px = 120 },
        .height = .{ .px = 36 },
    }, .{});
    under_btn.component_name = "RealTargetButton";
    try troot.appendChild(alloc, under_btn);

    // Add 520 siblings so total_nodes > auto_collapse_threshold (500)
    for (0..520) |_| {
        const item = try core.box(target, .{ .width = .{ .px = 10 }, .height = .{ .px = 1 } }, .{});
        try troot.appendChild(alloc, item);
    }

    // Mount full-window Portal + NotificationViewport (.children_only) with one visible toast card
    const portal = try core.box(target, .{
        .position = .absolute,
        .width = .{ .px = 800 },
        .height = .{ .px = 600 },
    }, .{});
    portal.component_name = "WindowOverlayPortal";
    (try portal.style.ensureExtFallible(alloc)).z_index = 1000;
    (try portal.style.ensureExtFallible(alloc)).hit_behavior = .children_only;

    const notif_vp = try core.box(target, .{
        .position = .absolute,
        .width = .{ .px = 800 },
        .height = .{ .px = 600 },
    }, .{});
    notif_vp.component_name = "NotificationViewport";
    (try notif_vp.style.ensureExtFallible(alloc)).hit_behavior = .children_only;

    const toast_card = try core.box(target, .{
        .position = .absolute,
        .width = .{ .px = 180 },
        .height = .{ .px = 40 },
    }, .{});
    (try toast_card.style.ensureExtFallible(alloc)).inset = .{ .top = .{ .px = 500 }, .left = .{ .px = 580 } };
    toast_card.component_name = "ToastCard";
    try notif_vp.appendChild(alloc, toast_card);
    try portal.appendChild(alloc, notif_vp);
    try troot.appendChild(alloc, portal);

    target.root = troot;
    target.layout();
    _ = target.render();

    // 1. Portal & NotificationViewport are transparent to .inspect:
    //    clicking over under_btn (20, 18) picks under_btn, NOT portal or NotificationViewport!
    const picked_under = target.hitTestInspect(20, 18) orelse return error.ExpectedUnderHit;
    try std.testing.expectEqual(under_btn.id, picked_under.id);
    //    clicking directly on the visible toast card (620, 520) picks toast_card!
    const picked_toast = target.hitTestInspect(620, 520) orelse return error.ExpectedToastHit;
    try std.testing.expectEqual(toast_card.id, picked_toast.id);

    // 2. pick_completed_seq increments ONLY on left-click pick, NOT on Esc cancel
    const seq0 = target.inspector.pick_completed_seq;
    target.inspector.setPickMode(true);
    target.handleKeyDown(.escape, .{});
    try std.testing.expectEqual(seq0, target.inspector.pick_completed_seq);
    target.inspector.setPickMode(true);
    target.handleMouseDownEx(20, 18, .left, .{});
    try std.testing.expectEqual(seq0 + 1, target.inspector.pick_completed_seq);
    try std.testing.expectEqual(@as(?u32, under_btn.id), target.inspector.selected_node_id);

    // 3. Root div is expanded by default even with >500 nodes!
    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 900, .height = 680 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    dev.layout();
    _ = dev.render();
    try std.testing.expect(state.flat_rows.items.len > 10);
    try std.testing.expect(!state.flat_rows.items[0].collapsed);

    // 4. Activating Pick with 520+ expanded rows keeps left_panel & header_blur strictly <= viewport height!
    target.inspector.setPickMode(true);
    dev.layout();
    _ = dev.render();
    try std.testing.expect(state.left_panel_node.?.globalRect().h <= 680.0);
    try std.testing.expect(state.left_panel_node.?.globalRect().h > 400.0);
    try std.testing.expectApproxEqAbs(@as(f32, 44.0), state.header_blur_node.?.globalRect().h, 1.0);

    // 5. Internal framework plumbing paths are filtered out of Locator DWARF fallback
    try std.testing.expect(inspector_mod.isInternalPlumbingSource("/Users/user/src/zenit/src/ui/view.zig"));
    try std.testing.expect(!inspector_mod.isInternalPlumbingSource("/Users/user/src/app/src/app/app_shell.zig"));
}

test "DevTools tree context menu repeated right-click teardown is crash-free" {
    const alloc = std.testing.allocator;
    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column }, .{});
    const yix_box = try core.box(target, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 } }, .{});
    yix_box.recordSourceSite("examples/storybook/controls/controls.yix", 12, 5, "ControlsDemo", "box");
    const plain_box = try core.box(target, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 } }, .{});
    try troot.appendChild(alloc, yix_box);
    try troot.appendChild(alloc, plain_box);
    target.root = troot;
    target.layout();

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 900, .height = 680 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    dev.layout();
    _ = dev.render();

    // Repeated right-clicks across rows (mounts Divider inside ctx_menu_scope, then tears down and rebuilds).
    for ([_]u32{ yix_box.id, plain_box.id, yix_box.id, troot.id, yix_box.id }) |nid| {
        state.ctx_menu_open = true;
        state.ctx_menu_dirty = true;
        state.ctx_menu_node_id = nid;
        state.ctx_menu_x = 80;
        state.ctx_menu_y = 140;
        dev.needs_redraw = true;
        dev.layout();
        _ = dev.render();
        try std.testing.expect(state.ctx_menu_node.?.children.items.len >= 1);
    }

    // Dismiss via Escape and reopen cleanly.
    try std.testing.expectEqual(EventResult.stop, devtoolsRootKeyEvent(.{ .key_down = .{ .key = .escape, .modifiers = .{} } }, state));
    try std.testing.expect(!state.ctx_menu_open);
    dev.needs_redraw = true;
    _ = dev.render();
    try std.testing.expectEqual(core.Display.none, state.ctx_menu_node.?.style.display);
}

test "DevTools Elements expands only root by default and links anonymous box/text to source" {
    const alloc = std.testing.allocator;
    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column }, .{});
    const empty_box = try core.box(target, .{}, .{});
    const text_child = try core.text(target, "hello", .{});
    const nested_leaf = try core.box(target, .{}, .{});
    try empty_box.appendChild(alloc, text_child);
    try empty_box.appendChild(alloc, nested_leaf);
    const sibling = try core.box(target, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 } }, .{});
    const sibling_child = try core.text(target, "sib", .{});
    try sibling.appendChild(alloc, sibling_child);
    try troot.appendChild(alloc, empty_box);
    try troot.appendChild(alloc, sibling);
    target.root = troot;
    target.layout();

    // Empty-style box still records its node-level creation origin, while unset per-field queries remain null.
    try std.testing.expect(empty_box.styleOrigin(null) != null);
    try std.testing.expect(empty_box.styleOrigin(.padding) == null);
    try std.testing.expect(text_child.styleOrigin(null) != null);
    try std.testing.expect(nodeHasAnySourceHint(empty_box));
    try std.testing.expect(nodeHasAnySourceHint(text_child));

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 900, .height = 680 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    dev.layout();
    _ = dev.render();

    // 1. Only root (depth 0) is expanded by default; depth 1 containers start collapsed.
    try std.testing.expectEqual(@as(usize, 3), state.flat_rows.items.len);
    try std.testing.expectEqual(troot.id, state.flat_rows.items[0].node.id);
    try std.testing.expect(!state.flat_rows.items[0].collapsed);
    try std.testing.expectEqual(empty_box.id, state.flat_rows.items[1].node.id);
    try std.testing.expect(state.flat_rows.items[1].collapsed);
    try std.testing.expectEqual(sibling.id, state.flat_rows.items[2].node.id);
    try std.testing.expect(state.flat_rows.items[2].collapsed);

    // 2. Selecting a deep child expands only its ancestor chain, keeping sibling collapsed.
    target.inspector.selected_node_id = text_child.id;
    dev.needs_redraw = true;
    dev.layout();
    _ = dev.render();
    try std.testing.expectEqual(@as(usize, 5), state.flat_rows.items.len);
    try std.testing.expect(!state.flat_rows.items[1].collapsed);
    try std.testing.expect(state.flat_rows.items[4].collapsed);

    // 3. Tree row goto_source resolves both anonymous <text> and empty-style <box> to their Zig creation sites via DWARF and opens editor directly.
    const Capture = struct {
        var file_buf: [512]u8 = undefined;
        var file_len: usize = 0;
        var line: u32 = 0;
        fn onOpen(loc: source_link.Resolved) void {
            const n = @min(loc.file.len, file_buf.len);
            @memcpy(file_buf[0..n], loc.file[0..n]);
            file_len = n;
            line = loc.line;
        }
    };
    source_link.setOpenHookForTest(Capture.onOpen);
    defer source_link.setOpenHookForTest(null);
    for ([_]u32{ text_child.id, empty_box.id }) |nid| {
        Capture.file_len = 0;
        Capture.line = 0;
        var goto_ctx: RowCtx = .{
            .state = state,
            .node_id = nid,
            .action = .goto_source,
            .component_name = null,
        };
        try std.testing.expectEqual(EventResult.stop, rowEvent(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, &goto_ctx));
        try std.testing.expect(std.mem.endsWith(u8, Capture.file_buf[0..Capture.file_len], "devtools.zig"));
        try std.testing.expect(Capture.line > 0);
    }

    // 4. Details Identity Bar shows the ZIG source pill for anonymous <text>.
    try std.testing.expect(testFindByTestId(state.details_identity_bar.?, "devtools.source.zig") != null);
}

test "DevTools component name hover copy button and Details value click-to-copy" {
    const alloc = std.testing.allocator;
    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column }, .{});
    const named = try core.box(target, .{ .width = .{ .px = 180 }, .height = .{ .px = 30 }, .direction = .row }, .{});
    named.component_name = "EditorIsland.TabBar.PinnedListButton";
    try troot.appendChild(alloc, named);
    target.root = troot;
    target.layout();

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 960, .height = 680 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    target.inspector.selected_node_id = named.id;
    dev.layout();
    _ = dev.render();

    // 1. Identity Bar component name reveals copy button on hover and copies component name on click.
    const comp_wrap = testFindByTestId(state.details_identity_bar.?, "devtools.identity.component") orelse return error.MissingCompWrap;
    const copy_btn = testFindByTestId(comp_wrap, "devtools.identity.copy_component") orelse return error.MissingCopyBtn;
    try std.testing.expectEqual(core.Display.none, copy_btn.style.display);
    _ = comp_wrap.behavior.events.on_event.?(.mouse_enter, comp_wrap.behavior.events.event_context);
    try std.testing.expectEqual(core.Display.flex, copy_btn.style.display);
    try std.testing.expectEqual(EventResult.stop, copy_btn.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, copy_btn.behavior.events.event_context));
    try std.testing.expectEqualStrings("Copied EditorIsland.TabBar.PinnedListButton", state.export_status_text.?.getText().?.content);
    _ = comp_wrap.behavior.events.on_event.?(.mouse_leave, comp_wrap.behavior.events.event_context);
    try std.testing.expectEqual(core.Display.none, copy_btn.style.display);

    // 2. Elements tree row renders right-pinned copy button on hover and copies on click.
    const vl = state.vl_state orelse return error.MissingVirtualList;
    const row_slot = vl.pool_nodes[1];
    const row_rect = row_slot.globalRect();
    dev.handleMouseMoveEx(row_rect.x + 24, row_rect.y + row_rect.h * 0.5, .{});
    dev.needs_redraw = true;
    dev.layout();
    _ = dev.render();
    const tree_copy_btn = testFindByTestId(row_slot, "devtools.tree.copy_component") orelse return error.MissingTreeCopyBtn;
    try std.testing.expectEqual(EventResult.stop, tree_copy_btn.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, tree_copy_btn.behavior.events.event_context));
    try std.testing.expectEqualStrings("Copied EditorIsland.TabBar.PinnedListButton", state.export_status_text.?.getText().?.content);

    // 3. Details panel kvRow values reveal copy icon on hover and copy value on click.
    const val_copy_btn = testFindByTestId(state.details_content.?, "devtools.details.copy_value") orelse return error.MissingDetailsCopyBtn;
    const val_wrap = val_copy_btn.parent orelse return error.MissingValWrap;
    try std.testing.expectEqual(core.Display.none, val_copy_btn.style.display);
    _ = val_wrap.behavior.events.on_event.?(.mouse_enter, val_wrap.behavior.events.event_context);
    try std.testing.expectEqual(core.Display.flex, val_copy_btn.style.display);
    try std.testing.expectEqual(EventResult.stop, val_wrap.behavior.events.on_event.?(.{ .mouse_down = .{ .x = 0, .y = 0, .button = .left } }, val_wrap.behavior.events.event_context));
    try std.testing.expect(std.mem.startsWith(u8, state.export_status_text.?.getText().?.content, "Copied "));
    _ = val_wrap.behavior.events.on_event.?(.mouse_leave, val_wrap.behavior.events.event_context);
    try std.testing.expectEqual(core.Display.none, val_copy_btn.style.display);
}

test "DevTools Elements tree indent is depth-fixed across panel widths and quick buttons are absolute right-pinned" {
    const alloc = std.testing.allocator;
    var target = try Cx.init(alloc, std.testing.io);
    defer target.deinit();
    target.viewport = .{ .width = 800, .height = 600 };

    const troot = try core.box(target, .{ .width = .{ .px = 800 }, .height = .{ .px = 600 }, .direction = .column }, .{});
    const branch = try core.box(target, .{ .width = .{ .px = 200 }, .height = .{ .px = 30 }, .direction = .row }, .{});
    branch.component_name = "BranchContainer";
    const nested = try core.box(target, .{ .width = .{ .px = 100 }, .height = .{ .px = 20 } }, .{});
    try branch.appendChild(alloc, nested);
    try troot.appendChild(alloc, branch);

    // Sibling leaf at the exact same depth (depth 1) with long component name + long text preview
    // that overflows a 220px tree panel.
    const leaf = try core.text(target, "Very long leaf text preview that overflows narrow panels", .{ .font_size = 12 });
    leaf.component_name = "EditorIsland.TabBar.VeryLongComponentNameLeaf";
    leaf.recordSourceSite("src/demo.yix", 42, 3, "Demo", "text");
    try troot.appendChild(alloc, leaf);

    target.root = troot;
    target.layout();

    var dev = try Cx.init(alloc, std.testing.io);
    defer dev.deinit();
    dev.viewport = .{ .width = 960, .height = 680 };
    dev.root = try mountPanel(dev, target, .{ .titlebar_safe_top = 0 });
    const state = try getState(dev);
    dev.layout();
    _ = dev.render();

    const vl = state.vl_state orelse return error.MissingVirtualList;
    const branch_row = vl.pool_nodes[1];
    const leaf_row = vl.pool_nodes[2];

    const baseline_branch_tag_x = branch_row.children.items[1].globalRect().x;
    const baseline_leaf_tag_x = leaf_row.children.items[1].globalRect().x;
    const baseline_leaf_pill_x = leaf_row.children.items[2].globalRect().x;
    const baseline_leaf_preview_x = leaf_row.children.items[3].globalRect().x;
    const baseline_leaf_id_x = leaf_row.children.items[4].globalRect().x;

    // Sibling branch and leaf nodes at the same depth must align their <tag> at the exact same x.
    try std.testing.expectApproxEqAbs(baseline_branch_tag_x, baseline_leaf_tag_x, 0.01);

    // Resizing the tree panel narrow (220px) and wide (520px) must NOT shift any flow node's x.
    for ([_]f32{ 220, 520, 220 }) |panel_w| {
        state.left_panel_width = panel_w;
        state.sidebar_slot_node.?.style.width = .{ .px = panel_w };
        state.sidebar_slot_node.?.markSizingDirty();
        dev.layout();
        _ = dev.render();

        try std.testing.expectApproxEqAbs(baseline_branch_tag_x, branch_row.children.items[1].globalRect().x, 0.01);
        try std.testing.expectApproxEqAbs(baseline_leaf_tag_x, leaf_row.children.items[1].globalRect().x, 0.01);
        try std.testing.expectApproxEqAbs(baseline_leaf_pill_x, leaf_row.children.items[2].globalRect().x, 0.01);
        try std.testing.expectApproxEqAbs(baseline_leaf_preview_x, leaf_row.children.items[3].globalRect().x, 0.01);
        try std.testing.expectApproxEqAbs(baseline_leaf_id_x, leaf_row.children.items[4].globalRect().x, 0.01);
    }

    // Hovering the overflowing narrow (220px) leaf row reveals absolute right-pinned quick buttons
    // without moving any in-flow node by even a fraction of a pixel.
    const narrow_rect = leaf_row.globalRect();
    dev.handleMouseMoveEx(narrow_rect.x + 24, narrow_rect.y + narrow_rect.h * 0.5, .{});
    dev.needs_redraw = true;
    dev.layout();
    _ = dev.render();

    try std.testing.expectApproxEqAbs(baseline_leaf_tag_x, leaf_row.children.items[1].globalRect().x, 0.01);
    try std.testing.expectApproxEqAbs(baseline_leaf_pill_x, leaf_row.children.items[2].globalRect().x, 0.01);
    try std.testing.expectApproxEqAbs(baseline_leaf_preview_x, leaf_row.children.items[3].globalRect().x, 0.01);
    try std.testing.expectApproxEqAbs(baseline_leaf_id_x, leaf_row.children.items[4].globalRect().x, 0.01);

    const copy_btn = testFindByTestId(leaf_row, "devtools.tree.copy_component") orelse return error.MissingCopyBtn;
    const goto_btn = testFindByTestId(leaf_row, "devtools.tree.goto_source") orelse return error.MissingGotoBtn;
    const actions_bar = goto_btn.parent orelse return error.MissingActionsBar;
    try std.testing.expectEqual(core.Position.absolute, actions_bar.style.position);
    try std.testing.expectEqual(actions_bar, copy_btn.parent);

    // Quick buttons remain pinned inside the right edge of the narrow 220px row.
    const narrow_row_right = leaf_row.globalRect().x + leaf_row.globalRect().w;
    const goto_rect = goto_btn.globalRect();
    try std.testing.expect(goto_rect.x >= leaf_row.globalRect().x);
    try std.testing.expect(goto_rect.x + goto_rect.w <= narrow_row_right + 0.01);
    try std.testing.expectApproxEqAbs(narrow_row_right - 4.0, goto_rect.x + goto_rect.w, 0.5);

    // Widening the panel to 520px while hovered keeps flow nodes stationary while quick buttons
    // track the right edge.
    state.left_panel_width = 520;
    state.sidebar_slot_node.?.style.width = .{ .px = 520 };
    state.sidebar_slot_node.?.markSizingDirty();
    dev.layout();
    _ = dev.render();

    try std.testing.expectApproxEqAbs(baseline_leaf_tag_x, leaf_row.children.items[1].globalRect().x, 0.01);
    const wide_row_right = leaf_row.globalRect().x + leaf_row.globalRect().w;
    const wide_goto_rect = (testFindByTestId(leaf_row, "devtools.tree.goto_source") orelse return error.MissingGotoBtn).globalRect();
    try std.testing.expectApproxEqAbs(wide_row_right - 4.0, wide_goto_rect.x + wide_goto_rect.w, 0.5);
}

/// Stable-address requested allocation ledger for opt-in subsystem diagnostics.
pub const CountingAllocator = @import("core").internal.counting_allocator.CountingAllocator;

pub const intrinsicCacheMemoryStats = @import("core").internal.layout_engine.intrinsicCacheMemoryStats;

pub const devtools_api = @This();

test "devtools locator hooks are scoped to their window across closure and recreation" {
    const a = std.testing.allocator;
    const first = try Cx.init(a, std.testing.io);
    defer first.deinit();
    const shortcut: core.Modifiers = .{ .ctrl = true, .shift = true };
    try std.testing.expect(!first.handleKeyDownConsumed(.i, shortcut));

    {
        const second = try Cx.init(a, std.testing.io);
        defer second.deinit();
        attach(first);
        attach(second);
        try std.testing.expect(first.handleKeyDownConsumed(.i, shortcut));
        try std.testing.expect(second.handleKeyDownConsumed(.i, shortcut));
        try std.testing.expect(first.inspector.enabled and second.inspector.enabled);
    }

    const recreated = try Cx.init(a, std.testing.io);
    defer recreated.deinit();
    try std.testing.expect(!recreated.handleKeyDownConsumed(.i, shortcut));
    try std.testing.expect(first.handleKeyDownConsumed(.i, shortcut));
    try std.testing.expect(!first.inspector.enabled);
}
