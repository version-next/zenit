const std = @import("std");

const events_mod = core.internal.events;
const types = core.internal.types;
const node_mod = core.internal.node;
const retained_scene = core.internal.retained_scene;
const display_list_mod = core.display_list;
const paint_table_mod = core.internal.paint_table;
const property_tree_mod = core.internal.property_tree;
const layout_engine = core.internal.layout_engine;
const source_link = @import("source_link.zig");
const core = @import("core").ui_core;
const Cx = core.Cx;
const inspection = core.internal.inspection;

const Color = types.Color;
const ComputedRect = types.ComputedRect;
const Size = types.Size;
const TextSpan = types.TextSpan;
const Transform2D = types.Transform2D;
const KeyCode = events_mod.KeyCode;
const Modifiers = events_mod.Modifiers;
const MouseButton = events_mod.MouseButton;
const Node = node_mod.Node;
const DisplayItem = display_list_mod.DisplayItem;
const ItemHeader = display_list_mod.ItemHeader;
const PaintItem = paint_table_mod.DisplayItem;
const PaintItemKind = paint_table_mod.DisplayItemKind;

/// Inspector overlay write to lowering.main (DisplayItem stream) header, INVALID placeholder.
const INSPECTOR_HEADER: ItemHeader = .{ .transform_id = property_tree_mod.INVALID_ID, .node_id = std.math.maxInt(u32) };

/// Write fill_rect as paint_table.DisplayItem, appended directly to main_paint
/// (encoder main path).
///
/// [OOM strategy] the appendInspector* helpers below use `catch {}` on purpose, all diagnostic:
/// the inspector overlay is **debug visualization layered over the real UI**, not part of
/// layout/hit/state. A failed append only skips a debug frame line; real UI correctness is
/// unaffected, and swallowing alloc failure beats crashing the app from a debug tool.
fn appendInspectorFillRect(cx: anytype, x: f32, y: f32, w: f32, h: f32, color: Color, radius: [4]f32) void {
    if (w <= 0 or h <= 0) return;
    const paint_color: paint_table_mod.RGBA = .{ .r = color.r, .g = color.g, .b = color.b, .a = color.a };
    _ = cx.lowering.main_paint.append(cx.allocator, .{
        .kind = .rect,
        .local_bounds = .{ .min_x = x, .min_y = y, .max_x = x + w, .max_y = y + h },
        .geom = .{ .x = x, .y = y, .w = w, .h = h },
        .color = paint_color,
        .radii = .{ .tl = radius[0], .tr = radius[1], .br = radius[2], .bl = radius[3] },
    }) catch {};
}

fn appendInspectorStrokeRect(cx: anytype, x: f32, y: f32, w: f32, h: f32, color: Color, radius: [4]f32, stroke_width: f32) void {
    if (w <= 0 or h <= 0) return;
    const paint_color: paint_table_mod.RGBA = .{ .r = color.r, .g = color.g, .b = color.b, .a = color.a };
    _ = cx.lowering.main_paint.append(cx.allocator, .{
        .kind = .rect,
        .local_bounds = .{ .min_x = x, .min_y = y, .max_x = x + w, .max_y = y + h },
        .geom = .{ .x = x, .y = y, .w = w, .h = h },
        .color = paint_color,
        .radii = .{ .tl = radius[0], .tr = radius[1], .br = radius[2], .bl = radius[3] },
        .stroke_width = stroke_width,
    }) catch {};
}

/// Draw a crisp 1px dashed rectangle outline using fill segments (zero shader changes).
fn appendInspectorDashedRect(cx: anytype, x: f32, y: f32, w: f32, h: f32, color: Color, dash: f32, gap: f32, thickness: f32) void {
    if (w <= 0 or h <= 0) return;
    const step = @max(@as(f32, 2), dash + gap);
    const max_segs: usize = 256;
    // Top & bottom horizontal edges
    var px: f32 = 0;
    var segs: usize = 0;
    while (px < w and segs < max_segs) : ({
        px += step;
        segs += 1;
    }) {
        const seg_w = @min(dash, w - px);
        if (seg_w > 0) {
            appendInspectorFillRect(cx, x + px, y, seg_w, thickness, color, .{ 0, 0, 0, 0 });
            if (h > thickness) {
                appendInspectorFillRect(cx, x + px, y + h - thickness, seg_w, thickness, color, .{ 0, 0, 0, 0 });
            }
        }
    }
    // Left & right vertical edges
    var py: f32 = 0;
    segs = 0;
    while (py < h and segs < max_segs) : ({
        py += step;
        segs += 1;
    }) {
        const seg_h = @min(dash, h - py);
        if (seg_h > 0) {
            appendInspectorFillRect(cx, x, y + py, thickness, seg_h, color, .{ 0, 0, 0, 0 });
            if (w > thickness) {
                appendInspectorFillRect(cx, x + w - thickness, y + py, thickness, seg_h, color, .{ 0, 0, 0, 0 });
            }
        }
    }
}

/// Fill the 4 rectangular ring bands between `outer` and `inner` (inner clamped inside outer).
fn appendInspectorFrameBands(cx: anytype, outer: ComputedRect, inner: ComputedRect, color: Color) void {
    if (outer.w <= 0 or outer.h <= 0) return;
    const ox2 = outer.x + outer.w;
    const oy2 = outer.y + outer.h;
    const ix1 = std.math.clamp(inner.x, outer.x, ox2);
    const iy1 = std.math.clamp(inner.y, outer.y, oy2);
    const ix2 = std.math.clamp(inner.x + inner.w, ix1, ox2);
    const iy2 = std.math.clamp(inner.y + inner.h, iy1, oy2);

    const top_h = iy1 - outer.y;
    const bot_h = oy2 - iy2;
    const left_w = ix1 - outer.x;
    const right_w = ox2 - ix2;
    const mid_h = iy2 - iy1;

    if (top_h > 0.25) appendInspectorFillRect(cx, outer.x, outer.y, outer.w, top_h, color, .{ 0, 0, 0, 0 });
    if (bot_h > 0.25) appendInspectorFillRect(cx, outer.x, iy2, outer.w, bot_h, color, .{ 0, 0, 0, 0 });
    if (mid_h > 0.25) {
        if (left_w > 0.25) appendInspectorFillRect(cx, outer.x, iy1, left_w, mid_h, color, .{ 0, 0, 0, 0 });
        if (right_w > 0.25) appendInspectorFillRect(cx, ix2, iy1, right_w, mid_h, color, .{ 0, 0, 0, 0 });
    }
}

fn measureInspectorTextWidth(cx: anytype, content: []const u8, font_size: f32, font_weight: u16) f32 {
    if (content.len == 0) return 0;
    const CxType = @TypeOf(cx.*);
    if (comptime @hasDecl(CxType, "measureTextWidthCallback")) {
        const w = CxType.measureTextWidthCallback(@ptrCast(cx), content.ptr, content.len, font_size, font_weight, false);
        if (std.math.isFinite(w) and w > 0) return w;
    }
    return estimateTextWidth(content.len, font_size);
}

fn inspectorLineBaselineOffset(content: []const u8, font_size: f32, font_weight: u16, line_height: f32) f32 {
    const tp = types.TextProps{
        .content = content,
        .font_size = font_size,
        .font_weight = font_weight,
        .line_height = line_height,
    };
    const b = layout_engine.firstTextBaseline(&tp);
    if (std.math.isFinite(b) and b > 0) return b;
    return font_size * 0.85;
}

/// Append an inspector text run where `top_y` is the **top edge** of the text line box (matching
/// all rect coordinates in this file). Converts `top_y` into the renderer's baseline-Y contract
/// (`text_item_render` expects `geom.y == baseline_y`) and populates conservative `local_bounds`.
fn appendInspectorTextRun(cx: anytype, x: f32, top_y: f32, content: []const u8, color: Color, font_size: f32, font_weight: u16, spans: ?[]const TextSpan) void {
    const paint_color: paint_table_mod.RGBA = .{ .r = color.r, .g = color.g, .b = color.b, .a = color.a };
    const line_height: f32 = 1.2;
    const baseline_y = @round(top_y + inspectorLineBaselineOffset(content, font_size, font_weight, line_height));
    const measured_w = measureInspectorTextWidth(cx, content, font_size, font_weight);
    _ = cx.lowering.main_paint.append(cx.allocator, .{
        .kind = .text,
        .local_bounds = .{
            .min_x = x,
            .min_y = baseline_y - font_size * 1.2,
            .max_x = x + @max(measured_w, 1),
            .max_y = baseline_y + font_size * 0.4,
        },
        .geom = .{ .x = x, .y = baseline_y, .w = measured_w, .h = font_size * line_height },
        .color = paint_color,
        .text_font_size = font_size,
        .text_font_weight = font_weight,
        .text_content = content,
        .text_spans = spans,
    }) catch {};
}

fn appendInspectorTextCentered(cx: anytype, x: f32, box_y: f32, box_h: f32, content: []const u8, color: Color, font_size: f32, font_weight: u16, spans: ?[]const TextSpan) void {
    const line_h = font_size * 1.2;
    const top_y = box_y + (box_h - line_h) * 0.5;
    appendInspectorTextRun(cx, x, top_y, content, color, font_size, font_weight, spans);
}

pub const Inspector = inspection.Inspector;
pub const DebugPaintMode = inspection.DebugPaintMode;
pub const LocatorCandidate = inspection.LocatorCandidate;
pub const SourceJumpKind = inspection.SourceJumpKind;
pub const isToggleShortcut = inspection.isToggleShortcut;
const max_locator_chain = inspection.max_locator_chain;
const max_pick_ancestors = 16;

const hooks: inspection.Hooks = .{
    .handleMouseMoveEx = handleMouseMoveEx,
    .handleMouseDownEx = handleMouseDownEx,
    .handleScroll = handleScroll,
    .handleKeyDown = handleKeyDown,
    .handleKeyUp = handleKeyUp,
    .openNodeSource = openNodeSource,
    .resolveCandidateForOpen = resolveCandidateForOpen,
    .collectLocatorChain = collectLocatorChain,
    .renderOverlay = renderOnCx,
};

/// Idempotent installation. The table lives for the lifetime of the executable.
pub fn attach(cx: *Cx) void {
    cx.inspector.hooks = &hooks;
}

fn renderOnCx(self: *Inspector, cx: *Cx) void {
    renderOverlay(self, cx);
}

pub fn handleMouseMoveEx(self: *Inspector, cx: *Cx, x: f32, y: f32, modifiers: Modifiers) void {
    self.last_mouse_x = x;
    self.last_mouse_y = y;
    self.pointer_inside = x >= 0 and y >= 0 and x <= cx.viewport.width and y <= cx.viewport.height;
    self.alt_down = modifiers.alt;

    if (!self.enabled) {
        self.hover_node_id = null;
        self.measure_hover_id = null;
        return;
    }

    if (self.pick_mode) {
        const prev_hover = self.hover_node_id;
        const hit = if (cx.root != null and self.pointer_inside) cx.hitTestInspect(x, y) else null;
        self.hover_node_id = if (hit) |node| node.id else null;
        if (self.hover_node_id != prev_hover) {
            self.pick_depth = 0;
            self.pick_scroll_accum = 0;
        }
        self.measure_hover_id = if (self.alt_down and self.selected_node_id != null) self.hover_node_id else null;
        return;
    }

    self.hover_node_id = null;
    if (self.alt_down and self.selected_node_id != null and cx.root != null and self.pointer_inside) {
        const hit = cx.hitTestInspect(x, y);
        self.measure_hover_id = if (hit) |node| node.id else null;
    } else {
        self.measure_hover_id = null;
    }
}

/// Return true to intercept input (no dispatch to UI; cx_input also swallows matching mouse_up).
pub fn handleMouseDownEx(self: *Inspector, cx: *Cx, x: f32, y: f32, button: MouseButton, modifiers: Modifiers) bool {
    if (!self.enabled or !self.pick_mode) return false;
    // coords outside viewport (e.g. user clicks DevTools window) -> ignore, don't consume mode
    if (x < 0 or y < 0 or x > cx.viewport.width or y > cx.viewport.height) return false;

    // Right-click exits pick mode while preserving current selection (ohvIt Pillar 02).
    if (button == .right) {
        self.pick_mode = false;
        self.hover_node_id = null;
        self.pick_depth = 0;
        self.pick_scroll_accum = 0;
        return true;
    }
    if (button != .left) return false;

    if (cx.root) |root| {
        const hit = cx.hitTestInspect(x, y);
        if (hit) |leaf| {
            if (self.hover_node_id != null and self.hover_node_id.? != leaf.id) {
                self.pick_depth = 0;
            }
            const picked = resolveSteppedPickTarget(self, root, leaf);
            self.selected_node_id = picked.id;
        } else {
            self.selected_node_id = null;
        }
    } else {
        self.selected_node_id = null;
    }

    self.pick_completed_seq +%= 1;

    // Shift+Click keeps picking so user can inspect/compare multiple nodes consecutively.
    // Normal Click exits pick mode immediately and signals host to open/focus DevTools!
    if (!modifiers.shift) {
        self.pick_mode = false;
        self.hover_node_id = null;
        self.pick_depth = 0;
        self.pick_scroll_accum = 0;
        self.focus_devtools_seq +%= 1;
    }
    return true; // intercept click, never triggers app business events
}

/// Intercept scroll wheel in `pick_mode` to step up/down the parent/ancestor chain
/// without scrolling the underlying page (ohvIt Step 3).
pub fn handleScroll(self: *Inspector, cx: *Cx, delta_y: f32) bool {
    if (!self.enabled or !self.pick_mode) return false;
    const root = cx.root orelse return true;
    const hid = self.hover_node_id orelse return true;
    const leaf = findNodeById(root, hid) orelse return true;

    self.pick_scroll_accum += delta_y;
    const threshold: f32 = 16;
    if (@abs(self.pick_scroll_accum) >= threshold) {
        var chain_buf: [max_pick_ancestors]*Node = undefined;
        const chain = collectPickAncestorChain(leaf, &chain_buf);
        if (chain.len > 1) {
            if (self.pick_scroll_accum > 0) {
                self.pick_depth = @min(self.pick_depth + 1, chain.len - 1);
            } else if (self.pick_depth > 0) {
                self.pick_depth -= 1;
            }
        }
        self.pick_scroll_accum = 0;
    }
    return true;
}

/// Handle ⌘⇧C pick toggle, Esc cancel, ↑/↓ ancestor stepping in pick mode, ⌥ measure toggle,
/// and ⌘↵ / ⌥⌘↵ source-jump shortcuts on selected node.
pub fn handleKeyDown(self: *Inspector, cx: *Cx, key: KeyCode, modifiers: Modifiers) bool {
    // Track Option/Alt state for ⌥ distance measurement even outside pick_mode.
    if (key == .left_alt or key == .right_alt or modifiers.alt != self.alt_down) {
        self.alt_down = modifiers.alt or key == .left_alt or key == .right_alt;
        refreshMeasureTarget(self, cx);
    }

    if (isPickToggleShortcut(key, modifiers)) {
        self.setPickMode(!self.pick_mode);
        return true;
    }

    if (!self.enabled) return false;

    if (self.pick_mode) {
        if (key == .escape) {
            self.pick_mode = false;
            self.hover_node_id = null;
            self.pick_depth = 0;
            self.pick_scroll_accum = 0;
            return true;
        }
        if (key == .up or key == .down) {
            const root = cx.root orelse return true;
            const hid = self.hover_node_id orelse return true;
            const leaf = findNodeById(root, hid) orelse return true;
            var chain_buf: [max_pick_ancestors]*Node = undefined;
            const chain = collectPickAncestorChain(leaf, &chain_buf);
            if (chain.len > 1) {
                if (key == .up) {
                    self.pick_depth = @min(self.pick_depth + 1, chain.len - 1);
                } else if (self.pick_depth > 0) {
                    self.pick_depth -= 1;
                }
            }
            return true;
        }
        return false;
    }

    // Source-jump shortcuts when a node is selected (ohvIt Entry 4):
    // ⌘↵ -> open primary (.yix / .zig); ⌥⌘↵ -> open .yss style.
    if (self.selected_node_id) |sid| {
        if (key == .@"return" and (modifiers.super or modifiers.ctrl) and !modifiers.shift) {
            if (cx.root) |root| {
                if (findNodeById(root, sid)) |node| {
                    const kind: SourceJumpKind = if (modifiers.alt) .style else .primary;
                    _ = openNodeSource(self, cx, node, kind);
                    return true;
                }
            }
        }
    }
    return false;
}

pub fn handleKeyUp(self: *Inspector, cx: *Cx, key: KeyCode, modifiers: Modifiers) void {
    if (key == .left_alt or key == .right_alt or self.alt_down != modifiers.alt) {
        self.alt_down = modifiers.alt and key != .left_alt and key != .right_alt;
        refreshMeasureTarget(self, cx);
    }
}

fn refreshMeasureTarget(self: *Inspector, cx: *Cx) void {
    if (self.enabled and self.alt_down and self.selected_node_id != null and self.pointer_inside and cx.root != null) {
        const hit = cx.hitTestInspect(self.last_mouse_x, self.last_mouse_y);
        self.measure_hover_id = if (hit) |node| node.id else null;
    } else {
        self.measure_hover_id = null;
    }
}

fn resolveSteppedPickTarget(self: *const Inspector, root: *Node, leaf: *Node) *Node {
    _ = root;
    if (self.pick_depth == 0) return leaf;
    var chain_buf: [max_pick_ancestors]*Node = undefined;
    const chain = collectPickAncestorChain(leaf, &chain_buf);
    if (chain.len == 0) return leaf;
    return chain[@min(self.pick_depth, chain.len - 1)];
}

/// Open `.yix` / `.yss` / `.zig` source for `node` using the 4-tier resolution chain and
/// record feedback in `source_feedback_buf`.
pub fn openNodeSource(self: *Inspector, cx: *Cx, node: *Node, kind: SourceJumpKind) bool {
    var chain_buf: [max_locator_chain]LocatorCandidate = undefined;
    const chain = collectLocatorChain(self, cx, node, &chain_buf);
    if (chain.len == 0) {
        recordSourceFeedback(self, false, "No source location for node", .{});
        return false;
    }
    const resolved = resolveForJump(self, cx, chain, kind) orelse {
        const msg = switch (kind) {
            .style => "No .yss style source",
            .zig => "No .zig source",
            .primary => "Source file unavailable",
        };
        recordSourceFeedback(self, false, "{s}", .{msg});
        return false;
    };
    defer cx.allocator.free(resolved.file);
    source_link.open(cx.allocator, cx.io, resolved) catch {
        recordSourceFeedback(self, false, "Failed to open editor", .{});
        return false;
    };
    const base = std.fs.path.basename(resolved.file);
    if (resolved.col > 1) {
        recordSourceFeedback(self, true, "Opened {s}:{d}:{d}", .{ base, resolved.line, resolved.col });
    } else {
        recordSourceFeedback(self, true, "Opened {s}:{d}", .{ base, resolved.line });
    }
    return true;
}

fn resolveForJump(self: *Inspector, cx: *Cx, chain: []const LocatorCandidate, kind: SourceJumpKind) ?source_link.Resolved {
    switch (kind) {
        .style => {
            for (chain) |cand| {
                if (cand.style_file.len > 0) {
                    const abs = source_link.resolveSourcePath(cx.allocator, cx.io, cand.style_file) catch continue;
                    return .{
                        .file = abs,
                        .line = if (cand.style_line > 0) cand.style_line else 1,
                        .col = 1,
                        .label = "yss",
                    };
                }
            }
            return null;
        },
        .zig => {
            for (chain) |cand| {
                const is_zig_cand = cand.kind == .zig or (cand.kind == .inherited and !std.mem.endsWith(u8, cand.file, ".yix"));
                if (is_zig_cand) {
                    if (resolveCandidateForOpen(self, cx, cand, false)) |r| return r;
                }
            }
            return null;
        },
        .primary => {
            for (chain) |cand| {
                if (resolveCandidateForOpen(self, cx, cand, false)) |r| return r;
            }
            return null;
        },
    }
}

pub fn resolveCandidateForOpen(self: *Inspector, cx: *Cx, cand: LocatorCandidate, prefer_style: bool) ?source_link.Resolved {
    _ = self;
    if (prefer_style and cand.style_file.len > 0) {
        const abs = source_link.resolveSourcePath(cx.allocator, cx.io, cand.style_file) catch return null;
        return .{
            .file = abs,
            .line = if (cand.style_line > 0) cand.style_line else 1,
            .col = 1,
            .label = "yss",
        };
    }
    if (cand.dwarf_address != 0 and source_link.addressResolutionAvailable()) {
        if (source_link.resolveAddress(cx.allocator, cx.io, cand.dwarf_address, cand.dwarf_is_return) catch null) |resolved| {
            return resolved;
        }
    }
    if (cand.file.len > 0 and cand.line > 0) {
        const abs = source_link.resolveSourcePath(cx.allocator, cx.io, cand.file) catch return null;
        if (source_link.remapTwinLocation(cx.allocator, cx.io, abs, cand.line, if (cand.col > 0) cand.col else 1) catch null) |remapped| {
            cx.allocator.free(abs);
            return remapped;
        }
        return .{
            .file = abs,
            .line = cand.line,
            .col = if (cand.col > 0) cand.col else 1,
            .label = if (cand.kind == .yix) "yix" else "zig",
        };
    }
    if (cand.component.len > 0) {
        if (source_link.resolveWithIo(cx.allocator, cx.io, cand.component) catch null) |resolved| {
            return resolved;
        }
    }
    return null;
}

fn recordSourceFeedback(self: *Inspector, ok: bool, comptime fmt: []const u8, args: anytype) void {
    const msg = std.fmt.bufPrint(&self.source_feedback_buf, fmt, args) catch "";
    self.source_feedback_len = msg.len;
    self.source_feedback_ok = ok;
    self.source_feedback_seq +%= 1;
}

/// Collect up to `max_locator_chain` ordered source locations from `leaf` upward.
/// Priority: Tier 1 Yix templateSite (definition + caller) -> Tier 3 component_index -> DWARF styleOrigin.
pub fn collectLocatorChain(self: *Inspector, cx: *Cx, leaf: *Node, out: *[max_locator_chain]LocatorCandidate) []LocatorCandidate {
    var len: usize = 0;
    var cur: ?*Node = leaf;
    var steps_up: usize = 0;
    while (cur) |node| : ({
        cur = node.parent;
        steps_up += 1;
    }) {
        if (len >= out.len) break;
        const tag_name = @tagName(node.tag);
        const comp_name = node.component_name orelse "";

        if (node.sourceSite()) |site| {
            if (site.hasPrimary()) {
                const inherited = steps_up > 0 and len == 0;
                const primary = LocatorCandidate{
                    .node = node,
                    .kind = if (inherited) .inherited else .yix,
                    .is_callsite = false,
                    .inherited = inherited,
                    .file = site.file,
                    .line = site.line,
                    .col = site.col,
                    .component = if (site.component.len > 0) site.component else comp_name,
                    .tag = if (site.receiver.len > 0) site.receiver else tag_name,
                    .style_file = site.style_file,
                    .style_name = site.style_name,
                    .style_line = site.style_line,
                };
                if (!isDuplicateCandidate(out[0..len], primary)) {
                    out[len] = primary;
                    len += 1;
                }
            }
            if (len < out.len and site.hasCaller()) {
                const inherited = steps_up > 0 and len == 0;
                const caller = LocatorCandidate{
                    .node = node,
                    .kind = if (inherited) .inherited else .yix,
                    .is_callsite = true,
                    .inherited = inherited,
                    .file = site.caller_file,
                    .line = site.caller_line,
                    .col = site.caller_col,
                    .component = if (site.caller_component.len > 0) site.caller_component else comp_name,
                    .tag = if (site.caller_receiver.len > 0) site.caller_receiver else tag_name,
                    .style_file = site.style_file,
                    .style_name = site.style_name,
                    .style_line = site.style_line,
                };
                if (!isDuplicateCandidate(out[0..len], caller)) {
                    out[len] = caller;
                    len += 1;
                }
            }
            continue;
        }

        if (comp_name.len > 0) {
            if (source_link.peekEntry(comp_name)) |entry| {
                const inherited = steps_up > 0 and len == 0;
                const is_yix_twin = std.mem.endsWith(u8, entry.file, ".yix.zig");
                const cand = LocatorCandidate{
                    .node = node,
                    .kind = if (inherited) .inherited else if (is_yix_twin) .yix else .zig,
                    .inherited = inherited,
                    .file = entry.file,
                    .line = entry.line,
                    .col = entry.col,
                    .component = comp_name,
                    .tag = tag_name,
                };
                if (!isDuplicateCandidate(out[0..len], cand)) {
                    out[len] = cand;
                    len += 1;
                }
                continue;
            }
        }

        if (len == 0 or comp_name.len > 0) {
            if (node.styleOrigin(null)) |origin| {
                if (origin.address != 0 and source_link.addressResolutionAvailable()) {
                    const is_ret = origin.kind != .styled;
                    populateDwarfCache(self, cx, origin.address, is_ret);
                    if (!self.dwarf_cache_is_plumbing and self.dwarf_cache_addr == origin.address and self.dwarf_cache_len > 0) {
                        const inherited = steps_up > 0 and len == 0;
                        const file_slice = self.dwarf_cache_file[0..self.dwarf_cache_len];
                        const cand = LocatorCandidate{
                            .node = node,
                            .kind = if (inherited) .inherited else if (self.dwarf_cache_is_yix) .yix else .zig,
                            .inherited = inherited,
                            .file = file_slice,
                            .line = self.dwarf_cache_line,
                            .col = self.dwarf_cache_col,
                            .component = comp_name,
                            .tag = tag_name,
                            .dwarf_address = origin.address,
                            .dwarf_is_return = is_ret,
                        };
                        if (!isDuplicateCandidate(out[0..len], cand)) {
                            out[len] = cand;
                            len += 1;
                        }
                    }
                }
            }
        }
    }
    return out[0..len];
}

fn populateDwarfCache(self: *Inspector, cx: *Cx, address: usize, is_return: bool) void {
    if (self.dwarf_cache_addr == address) return;
    if (!@hasField(@TypeOf(cx.*), "io")) return;
    self.dwarf_cache_addr = address;
    self.dwarf_cache_len = 0;
    self.dwarf_cache_line = 0;
    self.dwarf_cache_col = 0;
    self.dwarf_cache_is_yix = false;
    self.dwarf_cache_is_plumbing = false;
    const resolved = (source_link.resolveAddress(cx.allocator, cx.io, address, is_return) catch null) orelse return;
    defer cx.allocator.free(resolved.file);
    self.dwarf_cache_is_plumbing = isInternalPlumbingSource(resolved.file);
    const trimmed = shortenDisplayPath(resolved.file);
    const copy_len = @min(trimmed.len, self.dwarf_cache_file.len);
    @memcpy(self.dwarf_cache_file[0..copy_len], trimmed[0..copy_len]);
    self.dwarf_cache_len = copy_len;
    self.dwarf_cache_line = resolved.line;
    self.dwarf_cache_col = resolved.col;
    self.dwarf_cache_is_yix = std.mem.endsWith(u8, resolved.file, ".yix");
}

pub fn renderOverlay(self: *Inspector, cx: anytype) void {
    if (!self.enabled and !self.debug_paint.anyActive()) return;
    const root = cx.root orelse return;

    if (self.debug_paint.anyActive()) {
        renderDebugPaint(self, cx, root, Transform2D.identity());
    }
    if (!self.enabled) return;

    var selected_node: ?*Node = null;
    if (self.selected_node_id) |sid| {
        selected_node = findNodeById(root, sid);
        if (selected_node == null) self.selected_node_id = null;
    }

    // 1. Option/Alt (⌥) distance measurement between selected element and hovered target
    //    Works when hovering EITHER the target App window (`measure_hover_id`) OR the
    //    DevTools Elements/Components tree (`tree_hover_node_id`) while holding `⌥`.
    if ((self.alt_down or self.devtools_alt_down) and selected_node != null) {
        const target_id = self.measure_hover_id orelse self.tree_hover_node_id;
        if (target_id) |mid| {
            if (findNodeById(root, mid)) |target_node| {
                if (target_node != selected_node.?) {
                    const rect = computeRenderRect(selected_node.?);
                    appendInspectorStrokeRect(cx, rect.x, rect.y, rect.w, rect.h, self.selected_outline, .{ 0, 0, 0, 0 }, 2);
                    drawAnchorBadge(self, cx, selected_node.?, rect);
                    drawMeasureOverlay(self, cx, selected_node.?, target_node);
                    return;
                }
            }
        }
    }

    // 2. Transient hover overlay — shown ONLY when actively hovering:
    //    (a) in Pick Mode hovering an element in the App window (`hover_node_id`), or
    //    (b) hovering an element row in the DevTools Elements/Components tree (`tree_hover_node_id`).
    //    Selected elements are never persistently locked/highlighted on the App UI.
    var active_hover: ?*Node = null;
    if (self.pick_mode) {
        if (self.hover_node_id) |hid| {
            if (findNodeById(root, hid)) |leaf| {
                active_hover = resolveSteppedPickTarget(self, root, leaf);
                if (active_hover.? != leaf) {
                    const leaf_rect = computeRenderRect(leaf);
                    appendInspectorDashedRect(cx, leaf_rect.x, leaf_rect.y, leaf_rect.w, leaf_rect.h, Color.rgba(37, 99, 235, 140), 3, 3, 1);
                }
            }
        }
    }
    if (active_hover == null) {
        if (self.tree_hover_node_id) |tid| {
            if (findNodeById(root, tid)) |tree_node| {
                active_hover = tree_node;
            } else {
                self.tree_hover_node_id = null;
            }
        }
    }

    if (active_hover) |node| {
        drawBoxModelHoverOverlay(self, cx, node);
        drawLabel(self, cx, node);
    }
}

/// ohvIt Section 01 (Scenarios A & B):
/// - Orange `#D9A46B73`: merged margin + border outside content/padding
/// - Green `#8FA86A73`: padding ring
/// - Blue `#5C8DB866` + 1px dashed `#7C3AED`: content real size
/// - Container with children/gap: purple dashed child outlines + `#A855F72E` main-axis gap strips + axis arrow
fn drawBoxModelHoverOverlay(self: *const Inspector, cx: anytype, node: *Node) void {
    const rect = computeRenderRect(node);
    if (rect.w <= 0 or rect.h <= 0) return;

    const m = node.style.margin;
    const outer_rect = ComputedRect.init(
        rect.x - m.left,
        rect.y - m.top,
        rect.w + m.left + m.right,
        rect.h + m.top + m.bottom,
    );

    const bw = if (node.style.border.overlay) [4]f32{ 0, 0, 0, 0 } else node.style.border.resolvedWidths();
    const pad_outer = ComputedRect.init(
        rect.x + bw[3],
        rect.y + bw[0],
        @max(@as(f32, 0), rect.w - bw[1] - bw[3]),
        @max(@as(f32, 0), rect.h - bw[0] - bw[2]),
    );

    const p = node.style.padding;
    const content_rect = ComputedRect.init(
        pad_outer.x + p.left,
        pad_outer.y + p.top,
        @max(@as(f32, 0), pad_outer.w - p.left - p.right),
        @max(@as(f32, 0), pad_outer.h - p.top - p.bottom),
    );

    // Layer 1: Orange merged margin + border band
    appendInspectorFrameBands(cx, outer_rect, pad_outer, self.overlay_margin_border);
    // Layer 2: Green padding band
    appendInspectorFrameBands(cx, pad_outer, content_rect, self.overlay_padding);

    // Collect direct visible in-flow children to decide Scenario B (Container) vs A (Single Element).
    var vis_rects: [64]ComputedRect = undefined;
    var vis_count: usize = 0;
    for (node.children.items) |child| {
        if (child.style.display == .none or child.style.position == .absolute or child.getOpacity() <= 0) continue;
        const cr = computeRenderRect(child);
        if (cr.w <= 0.5 or cr.h <= 0.5) continue;
        if (vis_count < vis_rects.len) {
            vis_rects[vis_count] = cr;
            vis_count += 1;
        }
    }

    const is_container = vis_count >= 2 or (vis_count == 1 and node.style.gap > 0.5);
    if (is_container) {
        // Scenario B: container dashed outline + child dashed outlines + purple gap strips + axis arrow
        appendInspectorDashedRect(cx, content_rect.x, content_rect.y, content_rect.w, content_rect.h, self.overlay_dashed, 4, 3, 1);

        for (vis_rects[0..vis_count]) |cr| {
            appendInspectorFillRect(cx, cr.x, cr.y, cr.w, cr.h, self.overlay_child_content, .{ 0, 0, 0, 0 });
            appendInspectorDashedRect(cx, cr.x, cr.y, cr.w, cr.h, self.overlay_dashed, 4, 3, 1);
        }

        // Gap regions between consecutive visible children along main axis
        const is_row = node.style.direction == .row;
        if (vis_count >= 2) {
            for (0..vis_count - 1) |i| {
                const a = vis_rects[i];
                const b = vis_rects[i + 1];
                if (is_row) {
                    const gap_x = a.x + a.w;
                    const gap_w = b.x - gap_x;
                    const overlap_y1 = @max(a.y, b.y);
                    const overlap_y2 = @min(a.y + a.h, b.y + b.h);
                    if (gap_w > 0.5 and overlap_y2 > overlap_y1) {
                        const gy = @max(content_rect.y, @min(a.y, b.y));
                        const gh = @min(content_rect.y + content_rect.h, @max(a.y + a.h, b.y + b.h)) - gy;
                        if (gh > 0.5) appendInspectorFillRect(cx, gap_x, gy, gap_w, gh, self.overlay_gap, .{ 0, 0, 0, 0 });
                    }
                } else {
                    const gap_y = a.y + a.h;
                    const gap_h = b.y - gap_y;
                    const overlap_x1 = @max(a.x, b.x);
                    const overlap_x2 = @min(a.x + a.w, b.x + b.w);
                    if (gap_h > 0.5 and overlap_x2 > overlap_x1) {
                        const gx = @max(content_rect.x, @min(a.x, b.x));
                        const gw = @min(content_rect.x + content_rect.w, @max(a.x + a.w, b.x + b.w)) - gx;
                        if (gw > 0.5) appendInspectorFillRect(cx, gx, gap_y, gw, gap_h, self.overlay_gap, .{ 0, 0, 0, 0 });
                    }
                }
            }
        }

        // Subtle purple main-axis arrow in top-right of container
        if (content_rect.w >= 28 and content_rect.h >= 18) {
            const ax = content_rect.x + content_rect.w - 14;
            const ay = content_rect.y + 3;
            if (is_row) {
                // Horizontal right arrow (10px stem + 3px head)
                appendInspectorFillRect(cx, ax, ay + 4, 9, 1.5, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
                appendInspectorFillRect(cx, ax + 6, ay + 2, 2, 1.5, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
                appendInspectorFillRect(cx, ax + 6, ay + 6, 2, 1.5, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
            } else {
                // Vertical down arrow (9px stem + 3px head)
                appendInspectorFillRect(cx, ax + 4, ay, 1.5, 9, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
                appendInspectorFillRect(cx, ax + 2, ay + 6, 1.5, 2, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
                appendInspectorFillRect(cx, ax + 6, ay + 6, 1.5, 2, self.overlay_axis_arrow, .{ 0, 0, 0, 0 });
            }
        }
    } else {
        // Scenario A: single element sky-blue content fill + 1px purple dashed outline
        const real_rect = if (content_rect.w > 0.5 and content_rect.h > 0.5) content_rect else rect;
        appendInspectorFillRect(cx, real_rect.x, real_rect.y, real_rect.w, real_rect.h, self.overlay_content, .{ 0, 0, 0, 0 });
        appendInspectorDashedRect(cx, real_rect.x, real_rect.y, real_rect.w, real_rect.h, self.overlay_dashed, 4, 3, 1);
    }
}

/// Blue `Anchor · <name>` pill pinned above the anchored selected node during `⌥` measurement.
fn drawAnchorBadge(self: *Inspector, cx: anytype, anchor: *Node, rect: ComputedRect) void {
    const name = anchor.component_name orelse @tagName(anchor.tag);
    const txt = std.fmt.bufPrint(&self.anchor_badge_buf, "Anchor · <{s}>", .{name}) catch return;
    const font_size: f32 = 9.5;
    const pad_x: f32 = 6;
    const bw = @ceil(measureInspectorTextWidth(cx, txt, font_size, 600)) + pad_x * 2;
    const bh: f32 = 17;
    var bx = @round(rect.x);
    var by = @round(rect.y - bh - 4);
    if (by < 4) by = @round(rect.y + 4);
    bx = std.math.clamp(bx, 4, @max(@as(f32, 4), cx.viewport.width - bw - 4));
    by = std.math.clamp(by, 4, @max(@as(f32, 4), cx.viewport.height - bh - 4));
    appendInspectorFillRect(cx, bx, by, bw, bh, self.selected_outline, .{ 4, 4, 4, 4 });
    appendInspectorTextCentered(cx, bx + pad_x, by, bh, txt, Color.WHITE, font_size, 600, null);
}

/// ohvIt Scenario C: Hold `⌥` while a node is locked — draw crimson dashed outline on target
/// and 1px crimson distance lines + 13px end-caps + pixel badges between `anchor` and `target`.
fn drawMeasureOverlay(self: *Inspector, cx: anytype, anchor: *Node, target: *Node) void {
    const a = computeRenderRect(anchor);
    const b = computeRenderRect(target);
    if (a.w <= 0 or a.h <= 0 or b.w <= 0 or b.h <= 0) return;

    appendInspectorDashedRect(cx, b.x, b.y, b.w, b.h, self.measure_red, 4, 3, 1);

    var badge_idx: usize = 0;
    const ax2 = a.x + a.w;
    const ay2 = a.y + a.h;
    const bx2 = b.x + b.w;
    const by2 = b.y + b.h;

    // Check containment (b inside a, or a inside b): measure 4 inner edge distances.
    const b_in_a = b.x >= a.x - 0.5 and bx2 <= ax2 + 0.5 and b.y >= a.y - 0.5 and by2 <= ay2 + 0.5;
    const a_in_b = a.x >= b.x - 0.5 and ax2 <= bx2 + 0.5 and a.y >= b.y - 0.5 and ay2 <= by2 + 0.5;
    if (b_in_a or a_in_b) {
        const inner = if (b_in_a) b else a;
        const outer = if (b_in_a) a else b;
        const mid_x = inner.x + inner.w * 0.5;
        const mid_y = inner.y + inner.h * 0.5;
        drawVerticalDistance(self, cx, mid_x, outer.y, inner.y, &badge_idx);
        drawVerticalDistance(self, cx, mid_x, inner.y + inner.h, outer.y + outer.h, &badge_idx);
        drawHorizontalDistance(self, cx, outer.x, inner.x, mid_y, &badge_idx);
        drawHorizontalDistance(self, cx, inner.x + inner.w, outer.x + outer.w, mid_y, &badge_idx);
        return;
    }

    // Vertical separation
    if (b.y >= ay2) {
        const overlap_x1 = @max(a.x, b.x);
        const overlap_x2 = @min(ax2, bx2);
        const line_x = if (overlap_x2 > overlap_x1) (overlap_x1 + overlap_x2) * 0.5 else (a.x + a.w * 0.5);
        drawVerticalDistance(self, cx, line_x, ay2, b.y, &badge_idx);
    } else if (a.y >= by2) {
        const overlap_x1 = @max(a.x, b.x);
        const overlap_x2 = @min(ax2, bx2);
        const line_x = if (overlap_x2 > overlap_x1) (overlap_x1 + overlap_x2) * 0.5 else (a.x + a.w * 0.5);
        drawVerticalDistance(self, cx, line_x, by2, a.y, &badge_idx);
    }

    // Horizontal separation
    if (b.x >= ax2) {
        const overlap_y1 = @max(a.y, b.y);
        const overlap_y2 = @min(ay2, by2);
        const line_y = if (overlap_y2 > overlap_y1) (overlap_y1 + overlap_y2) * 0.5 else (a.y + a.h * 0.5);
        drawHorizontalDistance(self, cx, ax2, b.x, line_y, &badge_idx);
    } else if (a.x >= bx2) {
        const overlap_y1 = @max(a.y, b.y);
        const overlap_y2 = @min(ay2, by2);
        const line_y = if (overlap_y2 > overlap_y1) (overlap_y1 + overlap_y2) * 0.5 else (a.y + a.h * 0.5);
        drawHorizontalDistance(self, cx, bx2, a.x, line_y, &badge_idx);
    }
}

fn drawVerticalDistance(self: *Inspector, cx: anytype, x: f32, y1: f32, y2: f32, badge_idx: *usize) void {
    const dist = y2 - y1;
    if (dist <= 0.5) return;
    const rx = @round(x);
    appendInspectorFillRect(cx, rx, y1, 1, dist, self.measure_red, .{ 0, 0, 0, 0 });
    appendInspectorFillRect(cx, rx - 6, y1, 13, 1, self.measure_red, .{ 0, 0, 0, 0 });
    appendInspectorFillRect(cx, rx - 6, y2 - 1, 13, 1, self.measure_red, .{ 0, 0, 0, 0 });
    drawDistanceBadge(self, cx, rx + 8, (y1 + y2) * 0.5, dist, badge_idx);
}

fn drawHorizontalDistance(self: *Inspector, cx: anytype, x1: f32, x2: f32, y: f32, badge_idx: *usize) void {
    const dist = x2 - x1;
    if (dist <= 0.5) return;
    const ry = @round(y);
    appendInspectorFillRect(cx, x1, ry, dist, 1, self.measure_red, .{ 0, 0, 0, 0 });
    appendInspectorFillRect(cx, x1, ry - 6, 1, 13, self.measure_red, .{ 0, 0, 0, 0 });
    appendInspectorFillRect(cx, x2 - 1, ry - 6, 1, 13, self.measure_red, .{ 0, 0, 0, 0 });
    drawDistanceBadge(self, cx, (x1 + x2) * 0.5, ry - 12, dist, badge_idx);
}

fn drawDistanceBadge(self: *Inspector, cx: anytype, cx_pos: f32, cy_pos: f32, dist: f32, badge_idx: *usize) void {
    if (badge_idx.* >= self.measure_badge_bufs.len) return;
    const slot = &self.measure_badge_bufs[badge_idx.*];
    badge_idx.* += 1;
    const txt = std.fmt.bufPrint(slot, "{d:.0}px", .{@round(dist)}) catch return;
    const font_size: f32 = 9.5;
    const pad_x: f32 = 5;
    const bw = @ceil(measureInspectorTextWidth(cx, txt, font_size, 600)) + pad_x * 2;
    const bh: f32 = 16;
    var bx = @round(cx_pos - bw * 0.5);
    var by = @round(cy_pos - bh * 0.5);
    bx = std.math.clamp(bx, 4, @max(@as(f32, 4), cx.viewport.width - bw - 4));
    by = std.math.clamp(by, 4, @max(@as(f32, 4), cx.viewport.height - bh - 4));
    appendInspectorFillRect(cx, bx, by, bw, bh, self.measure_red, .{ 4, 4, 4, 4 });
    appendInspectorTextCentered(cx, bx + pad_x, by, bh, txt, Color.WHITE, font_size, 600, null);
}

fn drawLabel(self: *Inspector, cx: anytype, node: *Node) void {
    const rect = computeRenderRect(node);
    const tag_name = @tagName(node.tag);
    const primary_name = node.component_name orelse tag_name;

    // piecewise format to persistent buffer (lowering_buffer consumed frame-end, locals dangle)
    const tag_str = std.fmt.bufPrint(&self.tag_buf, "{s}", .{primary_name}) catch return;
    self.tag_len = tag_str.len;

    const id_str = std.fmt.bufPrint(&self.id_buf, " #{d}", .{node.id}) catch return;
    self.id_len = id_str.len;

    const dim_str = std.fmt.bufPrint(&self.dim_buf, "  {d:.0} × {d:.0}", .{ @max(@as(f32, 0), rect.w), @max(@as(f32, 0), rect.h) }) catch return;
    self.dim_len = dim_str.len;

    const label_str = std.fmt.bufPrint(&self.label_buf, "{s}{s}{s}", .{ tag_str, id_str, dim_str }) catch return;
    self.label_len = label_str.len;

    const tag_end: u32 = @intCast(tag_str.len);
    const id_end: u32 = @intCast(tag_str.len + id_str.len);
    const label_end: u32 = @intCast(label_str.len);
    self.label_spans[0] = .{ .start = 0, .end = tag_end, .color = self.label_tag_fg };
    self.label_spans[1] = .{ .start = tag_end, .end = id_end, .color = self.label_id_fg };
    self.label_spans[2] = .{ .start = id_end, .end = label_end, .color = self.label_dim_fg };

    const font_size = self.label_font_size;
    const padding_x: f32 = 8;
    const text_w = measureInspectorTextWidth(cx, label_str, font_size, 500);
    const bg_w = @ceil(text_w) + padding_x * 2;
    const bg_h: f32 = 22;

    const outside_gap: f32 = 6;
    const inside_inset: f32 = 8;

    // vertical: prefer 6px above node, flip below if near top, inset equally (8px top & left) if inside
    var inset_inside = false;
    var label_y = rect.y - bg_h - outside_gap;
    if (label_y < 8) {
        label_y = rect.y + rect.h + outside_gap;
    }
    if (label_y + bg_h > cx.viewport.height - 8) {
        inset_inside = true;
        label_y = @max(8, @min(rect.y + inside_inset, cx.viewport.height - bg_h - 8));
    }

    // horizontal: match equal top/left inset when placed inside the highlight box
    var label_x = if (inset_inside) rect.x + inside_inset else rect.x;
    if (label_x + bg_w > cx.viewport.width - 8) {
        label_x = cx.viewport.width - bg_w - 8;
    }
    if (label_x < 8) label_x = 8;

    appendInspectorFillRect(cx, label_x, label_y, bg_w, bg_h, self.label_bg, .{ 6, 6, 6, 6 });
    appendInspectorStrokeRect(cx, label_x, label_y, bg_w, bg_h, self.label_border, .{ 6, 6, 6, 6 }, 1);
    appendInspectorTextCentered(cx, label_x + padding_x, label_y, bg_h, label_str, self.label_tag_fg, font_size, 500, self.label_spans[0..]);
}

/// Debug Paint: recursively traverse visible nodes, render margin/padding/border overlay
fn renderDebugPaint(self: *Inspector, cx: anytype, node: *Node, parent_transform: Transform2D) void {
    const world_transform = retained_scene.buildNodeWorldTransform(node, parent_transform, .{ .include_rotation = true });
    const r = node.rectFromWorldOrFallback();
    const world_rect = world_transform.transformRect(ComputedRect.init(0, 0, r.w, r.h));
    const x = world_rect.x;
    const y = world_rect.y;
    const w = world_rect.w;
    const h = world_rect.h;

    if (w <= 0 or h <= 0) {
        for (node.children.items) |child| {
            if (child.getOpacity() == 0) continue;
            renderDebugPaint(self, cx, child, world_transform);
        }
        return;
    }

    const sx = @abs(world_transform.a);
    const sy = @abs(world_transform.d);

    const margin_color = Color.rgba(255, 155, 0, 50);
    const padding_color = Color.rgba(0, 200, 100, 40);
    const border_color = Color.rgba(60, 120, 255, 180);
    const clip_color = Color.rgba(255, 40, 40, 120);
    const island_color = Color.rgba(200, 0, 255, 60);

    if (self.debug_paint.show_margins) {
        const m = node.style.margin;
        const ml = m.left * sx;
        const mr = m.right * sx;
        const mt = m.top * sy;
        const mb = m.bottom * sy;
        if (mt > 0) appendInspectorFillRect(cx, x - ml, y - mt, w + ml + mr, mt, margin_color, .{ 0, 0, 0, 0 });
        if (mb > 0) appendInspectorFillRect(cx, x - ml, y + h, w + ml + mr, mb, margin_color, .{ 0, 0, 0, 0 });
        if (ml > 0) appendInspectorFillRect(cx, x - ml, y, ml, h, margin_color, .{ 0, 0, 0, 0 });
        if (mr > 0) appendInspectorFillRect(cx, x + w, y, mr, h, margin_color, .{ 0, 0, 0, 0 });
    }

    if (self.debug_paint.show_padding) {
        const p = node.style.padding;
        const edges = node.style.contentInsets();
        const bx = (edges.left - p.left) * sx;
        const by = (edges.top - p.top) * sy;
        const pw = @max(0, w - (edges.horizontal() - p.horizontal()) * sx);
        const ph = @max(0, h - (edges.vertical() - p.vertical()) * sy);
        const pl = p.left * sx;
        const pr = p.right * sx;
        const pt = p.top * sy;
        const pb = p.bottom * sy;
        if (pt > 0) appendInspectorFillRect(cx, x + bx, y + by, pw, pt, padding_color, .{ 0, 0, 0, 0 });
        if (pb > 0) appendInspectorFillRect(cx, x + bx, y + by + ph - pb, pw, pb, padding_color, .{ 0, 0, 0, 0 });
        if (pl > 0) appendInspectorFillRect(cx, x + bx, y + by + pt, pl, ph - pt - pb, padding_color, .{ 0, 0, 0, 0 });
        if (pr > 0) appendInspectorFillRect(cx, x + bx + pw - pr, y + by + pt, pr, ph - pt - pb, padding_color, .{ 0, 0, 0, 0 });
    }

    const bws = node.style.border.resolvedWidths();
    if (self.debug_paint.show_borders and
        (bws[0] > 0 or bws[1] > 0 or bws[2] > 0 or bws[3] > 0))
    {
        appendHighlight(cx, ComputedRect.init(x, y, w, h), Color.TRANSPARENT, border_color, 1);
    }

    if (self.debug_paint.show_overflow_clip and node.style.clipsOverflow()) {
        appendHighlight(cx, ComputedRect.init(x, y, w, h), Color.TRANSPARENT, clip_color, 2);
    }

    if (self.debug_paint.show_layout_islands and node.style.layout_isolation) {
        appendInspectorFillRect(cx, x, y, w, h, island_color, .{ 0, 0, 0, 0 });
    }

    for (node.children.items) |child| {
        if (child.getOpacity() == 0) continue;
        renderDebugPaint(self, cx, child, world_transform);
    }
}

fn collectPickAncestorChain(leaf: *Node, out: *[max_pick_ancestors]*Node) []*Node {
    var len: usize = 0;
    var cur: ?*Node = leaf;
    while (cur) |n| : (cur = n.parent) {
        if (len >= out.len) break;
        if (n.frame_state.state_bits.flags.inspectable) {
            out[len] = n;
            len += 1;
        }
    }
    return out[0..len];
}

fn appendHighlight(cx: anytype, rect: ComputedRect, fill_color: Color, outline: Color, border_width: f32) void {
    if (rect.w <= 0 or rect.h <= 0) return;
    appendInspectorFillRect(cx, rect.x, rect.y, rect.w, rect.h, fill_color, .{ 0, 0, 0, 0 });
    appendInspectorStrokeRect(cx, rect.x, rect.y, rect.w, rect.h, outline, .{ 0, 0, 0, 0 }, border_width);
}

fn isDuplicateCandidate(existing: []const LocatorCandidate, cand: LocatorCandidate) bool {
    if (existing.len == 0) return false;
    const prev = existing[existing.len - 1];
    if (prev.file.len > 0 and cand.file.len > 0) {
        return prev.line == cand.line and prev.col == cand.col and std.mem.eql(u8, prev.file, cand.file);
    }
    if (prev.dwarf_address != 0 and cand.dwarf_address != 0) {
        return prev.dwarf_address == cand.dwarf_address;
    }
    return false;
}

pub fn isInternalPlumbingSource(path: []const u8) bool {
    if (path.len == 0) return false;
    const suffixes = [_][]const u8{
        "src/ui/view.zig",
        "src/ui/template.zig",
        "src/ui/template_reload.zig",
        "src/ui/core/builders.zig",
        "src/ui/core/node.zig",
        "src/ui/core/world.zig",
        "src/ui/core.zig",
        "src/ui/components/control_shell/mod.zig",
    };
    for (suffixes) |s| {
        if (std.mem.endsWith(u8, path, s)) return true;
    }
    return false;
}

fn shortenDisplayPath(raw: []const u8) []const u8 {
    if (raw.len == 0) return raw;
    if (std.mem.indexOf(u8, raw, "/src/")) |idx| {
        return raw[idx + 1 ..];
    }
    return raw;
}

fn computeRenderRect(node: *Node) ComputedRect {
    return nodeWorldRect(node);
}

/// World rect including ancestor scale/rotate (same frame as renderDebugPaint).
/// Shared by inspector highlight and devtools_overlay.
pub fn nodeWorldRect(node: *Node) ComputedRect {
    const world = nodeWorldTransform(node);
    const r = node.rectFromWorldOrFallback();
    return world.transformRect(ComputedRect.init(0, 0, r.w, r.h));
}

fn nodeWorldTransform(node: *Node) Transform2D {
    const parent_t = if (node.parent) |p| nodeWorldTransform(p) else Transform2D.identity();
    return retained_scene.buildNodeWorldTransform(node, parent_t, .{ .include_rotation = true });
}

fn findNodeById(node: *Node, id: u32) ?*Node {
    if (node.id == id) return node;
    for (node.children.items) |child| {
        if (findNodeById(child, id)) |hit| return hit;
    }
    return null;
}

fn estimateTextWidth(chars: usize, font_size: f32) f32 {
    const c = @as(f32, @floatFromInt(chars));
    return c * font_size * 0.6;
}

/// Cmd+Shift+C (macOS) / Ctrl+Shift+C (Windows/Linux) toggles unified Pick mode (ohvIt).
pub fn isPickToggleShortcut(key: KeyCode, modifiers: Modifiers) bool {
    if (key != .c) return false;
    if (modifiers.super and modifiers.shift and !modifiers.alt and !modifiers.ctrl) return true;
    if (modifiers.ctrl and modifiers.shift and !modifiers.alt and !modifiers.super) return true;
    return false;
}

test "inspector label renders as one spanned text command" {
    const allocator = std.testing.allocator;

    const root = try Node.create(allocator, 1, .box, .{});
    defer root.destroy(allocator);
    root.setLayoutRect(ComputedRect.init(0, 0, 400, 300));

    const child = try Node.create(allocator, 2, .box, .{});
    child.setLayoutRect(ComputedRect.init(16, 24, 180, 48));
    try root.appendChild(allocator, child);

    const FakeLowering = struct {
        main_paint: std.ArrayList(PaintItem) = .empty,
    };
    const FakeCx = struct {
        allocator: std.mem.Allocator,
        viewport: Size,
        root: ?*Node,
        lowering: FakeLowering,
    };

    var cx = FakeCx{
        .allocator = allocator,
        .viewport = Size.init(400, 300),
        .root = root,
        .lowering = .{},
    };
    defer cx.lowering.main_paint.deinit(allocator);

    var inspector = Inspector{
        .enabled = true,
        .selected_node_id = child.id,
    };
    // Selected node alone must NOT lock/draw any overlay in the App UI.
    renderOverlay(&inspector, &cx);
    try std.testing.expectEqual(@as(usize, 0), cx.lowering.main_paint.items.len);

    // Hovering the node in DevTools Elements tree draws box-model overlay + one spanned label.
    inspector.tree_hover_node_id = child.id;
    renderOverlay(&inspector, &cx);
    try std.testing.expect(cx.lowering.main_paint.items.len >= 4);

    const txt = cx.lowering.main_paint.items[cx.lowering.main_paint.items.len - 1];
    try std.testing.expectEqual(PaintItemKind.text, txt.kind);
    try std.testing.expectEqualStrings("box #2  180 × 48", txt.text_content);
    try std.testing.expectEqual(@as(u16, 500), txt.text_font_weight);
    try std.testing.expect(txt.text_spans != null);

    const spans = txt.text_spans.?;
    try std.testing.expectEqual(@as(usize, 3), spans.len);
    try std.testing.expectEqual(@as(u32, 0), spans[0].start);
    try std.testing.expectEqual(@as(u32, 3), spans[0].end);
    try std.testing.expectEqual(inspector.label_tag_fg, spans[0].color.?);
    try std.testing.expectEqual(@as(u32, 3), spans[1].start);
    try std.testing.expectEqual(@as(u32, 6), spans[1].end);
    try std.testing.expectEqual(inspector.label_id_fg, spans[1].color.?);
    try std.testing.expectEqual(@as(u32, 6), spans[2].start);
    try std.testing.expectEqual(@as(u32, @intCast(txt.text_content.len)), spans[2].end);
    try std.testing.expectEqual(inspector.label_dim_fg, spans[2].color.?);

    // Leaving tree hover clears the App UI overlay immediately while preserving selection.
    cx.lowering.main_paint.clearRetainingCapacity();
    inspector.tree_hover_node_id = null;
    renderOverlay(&inspector, &cx);
    try std.testing.expectEqual(@as(usize, 0), cx.lowering.main_paint.items.len);
    try std.testing.expectEqual(@as(?u32, child.id), inspector.selected_node_id);

    // Active Pick Mode hover draws overlay + label, and exiting Pick Mode clears it.
    inspector.pick_mode = true;
    inspector.hover_node_id = child.id;
    renderOverlay(&inspector, &cx);
    try std.testing.expect(cx.lowering.main_paint.items.len >= 4);
    cx.lowering.main_paint.clearRetainingCapacity();
    inspector.setPickMode(false);
    renderOverlay(&inspector, &cx);
    try std.testing.expectEqual(@as(usize, 0), cx.lowering.main_paint.items.len);
}
