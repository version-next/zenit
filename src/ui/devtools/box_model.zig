//! DevTools v2 Box Model visualization (txleV: classic pastel layered anatomy + conditional
//! outermost `position` box + centered `X / Y` coordinate strip).
//!
//! Layers (outside → inside):
//!   0. `position` — ONLY rendered when `node.style.position != .relative` (absolute / sticky / static).
//!   1. `margin`   — warm apricot `#FBEBD9` / `#D9A46B`
//!   2. `border`   — soft butter `#FBF3D2` / `#6B6B76` (solid hairline)
//!   3. `padding`  — sage green `#E7EFD9` / `#8FA86A`
//!   4. `content`  — sky blue `#DCE8F3` / `#5C8DB8` showing `W × H`
//! Followed by a quiet centered `X  <x>   Y  <y>` coordinate row.
const std = @import("std");
const core = @import("core").ui_core;
const dv_styles = @import("styles.zig");

const Cx = core.Cx;
const Node = core.Node;
const Color = core.Color;
const theme = core.theme;
const Padding = core.Padding;

pub const LayerColors = struct {
    bg: Color,
    border: Color,
    label_fg: Color,
};

pub const Colors = struct {
    position: LayerColors,
    margin: LayerColors,
    border: LayerColors,
    padding: LayerColors,
    content_bg: Color,
    content_border: Color,
    content_fg: Color,
    value_fg: Color,
    dash_fg: Color,
    coord_key_fg: Color,
    coord_val_fg: Color,
};

pub fn colors(t: *const theme.ThemeTokens) Colors {
    const c = t.tokens.color;
    const is_dark = t.scheme == .dark;
    if (is_dark) {
        return .{
            .position = .{
                .bg = c.surface_inset,
                .border = c.border_strong,
                .label_fg = c.fg_secondary,
            },
            .margin = .{
                .bg = Color.hex(0x33281E),
                .border = Color.hex(0x8C673E),
                .label_fg = Color.hex(0xE5B985),
            },
            .border = .{
                .bg = Color.hex(0x302C1E),
                .border = c.border_strong,
                .label_fg = c.warning,
            },
            .padding = .{
                .bg = Color.hex(0x232B1E),
                .border = Color.hex(0x687F4B),
                .label_fg = c.success,
            },
            .content_bg = c.accent_subtle,
            .content_border = c.accent_border,
            .content_fg = c.selection_fg,
            .value_fg = c.fg_primary,
            .dash_fg = c.fg_disabled,
            .coord_key_fg = c.fg_tertiary,
            .coord_val_fg = c.fg_primary,
        };
    }
    return .{
        .position = .{
            .bg = c.bg_primary,
            .border = c.border_strong,
            .label_fg = c.fg_secondary,
        },
        .margin = .{
            .bg = Color.hex(0xFBEBD9),
            .border = Color.hex(0xD9A46B),
            .label_fg = Color.hex(0x8A5A22),
        },
        .border = .{
            .bg = Color.hex(0xFBF3D2),
            .border = c.fg_secondary,
            .label_fg = c.warning,
        },
        .padding = .{
            .bg = Color.hex(0xE7EFD9),
            .border = Color.hex(0x8FA86A),
            .label_fg = c.success,
        },
        .content_bg = Color.hex(0xDCE8F3),
        .content_border = Color.hex(0x5C8DB8),
        .content_fg = Color.hex(0x1E3A5F),
        .value_fg = c.fg_primary,
        .dash_fg = c.fg_disabled,
        .coord_key_fg = c.fg_tertiary,
        .coord_val_fg = c.fg_primary,
    };
}

pub const EdgeValues = struct {
    top: ?f32 = null,
    right: ?f32 = null,
    bottom: ?f32 = null,
    left: ?f32 = null,
};

/// Whether the outermost `position` box should be rendered for `node`.
/// In Zenit `.relative` is the default flow position; only non-relative positions show it.
pub fn shouldShowPositionLayer(node: *const Node) bool {
    return node.style.position != .relative;
}

/// Resolve the 4 edge offsets displayed in the `position` box:
/// - `.absolute`: border-box distance to each edge of the nearest positioned ancestor's padding-box (may be negative).
/// - `.sticky`: configured sticky insets (`null` axes display `–`).
/// - `.static` / `.relative`: no offsets (`–` on all 4 sides).
pub fn computePositionOffsets(node: *const Node) EdgeValues {
    switch (node.style.position) {
        .relative, .static => return .{},
        .sticky => {
            const si = node.style.sticky_insets();
            return .{
                .top = si.top,
                .right = si.right,
                .bottom = si.bottom,
                .left = si.left,
            };
        },
        .absolute => {
            const rect = node.globalRect();
            var cb_opt: ?*Node = node.parent;
            while (cb_opt) |cb| {
                if (cb.style.position != .static) break;
                cb_opt = cb.parent orelse break;
            }
            const cb = cb_opt orelse return .{};
            const cb_rect = cb.globalRect();
            const cb_bw = if (cb.style.border.overlay) [4]f32{ 0, 0, 0, 0 } else cb.style.border.resolvedWidths();
            const pad_top = cb_rect.y + cb_bw[0];
            const pad_right = cb_rect.x + cb_rect.w - cb_bw[1];
            const pad_bottom = cb_rect.y + cb_rect.h - cb_bw[2];
            const pad_left = cb_rect.x + cb_bw[3];
            return .{
                .top = rect.y - pad_top,
                .right = pad_right - (rect.x + rect.w),
                .bottom = pad_bottom - (rect.y + rect.h),
                .left = rect.x - pad_left,
            };
        },
    }
}

fn nonZeroEdge(v: f32) ?f32 {
    return if (@abs(v) < 0.05) null else v;
}

/// Build the centered layered Box Model diagram + quiet inline `X / Y` coordinate row.
pub fn build(cx: *Cx, node: *Node, parent: *Node) !void {
    const t = cx.tokens;
    const c = colors(t);
    const alloc = cx.allocator;
    const p = node.style.padding;
    const m = node.style.margin;
    const bw = node.style.border.resolvedWidths();
    const insets = node.style.contentInsets();
    const rect = node.globalRect();
    const rect_w = @max(@as(f32, 0), rect.w);
    const rect_h = @max(@as(f32, 0), rect.h);
    const content_w = @max(@as(f32, 0), rect_w - insets.horizontal());
    const content_h = @max(@as(f32, 0), rect_h - insets.vertical());
    const show_pos = shouldShowPositionLayer(node);

    const wrapper = try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .gap = 6,
    }, .{});
    errdefer cx.freeNode(wrapper);

    // Transparent centered stage (txleV `W2ZndT`: no gray outer card box)
    const stage = try core.adoptChild(cx, alloc, wrapper, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .align_items = .center,
        .padding = Padding.symmetric(4, 0),
        .background = Color.TRANSPARENT,
    }, .{}));

    // Innermost Content box (`DpJ2K`: h=28, r=2, sky blue fill + stroke)
    var cw_buf: [24]u8 = undefined;
    var ch_buf: [24]u8 = undefined;
    var content_buf: [64]u8 = undefined;
    const content_str = std.fmt.bufPrint(&content_buf, "{s} × {s}", .{
        formatNum(&cw_buf, content_w),
        formatNum(&ch_buf, content_h),
    }) catch "0 × 0";
    var current = try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .height = .{ .px = 28 },
        .align_items = .center,
        .justify = .center,
        .background = c.content_bg,
        .border = .{ .overlay = true, .width = 1, .color = c.content_border, .radius = 2 },
        .overflow = .hidden,
    }, .{});
    var current_owned = true;
    errdefer if (current_owned) cx.freeNode(current);
    current.setTestId("devtools.box_model.content");
    _ = try core.adoptChild(cx, alloc, current, try textOwned(cx, content_str, 11, c.content_fg, 600));

    // Wrap inside-out: padding -> border -> margin -> (optional) position
    current = try wrapLayer(cx, .{
        .label = "padding",
        .test_id = "devtools.box_model.padding",
        .layer_colors = c.padding,
        .radius = 2,
        .values = .{
            .top = nonZeroEdge(p.top),
            .right = nonZeroEdge(p.right),
            .bottom = nonZeroEdge(p.bottom),
            .left = nonZeroEdge(p.left),
        },
        .value_fg = c.value_fg,
        .dash_fg = c.dash_fg,
        .fixed_width = null,
    }, current);

    current = try wrapLayer(cx, .{
        .label = "border",
        .test_id = "devtools.box_model.border",
        .layer_colors = c.border,
        .radius = 3,
        .values = .{
            .top = nonZeroEdge(bw[0]),
            .right = nonZeroEdge(bw[1]),
            .bottom = nonZeroEdge(bw[2]),
            .left = nonZeroEdge(bw[3]),
        },
        .value_fg = c.value_fg,
        .dash_fg = c.dash_fg,
        .fixed_width = null,
    }, current);

    current = try wrapLayer(cx, .{
        .label = "margin",
        .test_id = "devtools.box_model.margin",
        .layer_colors = c.margin,
        .radius = 4,
        .values = .{
            .top = nonZeroEdge(m.top),
            .right = nonZeroEdge(m.right),
            .bottom = nonZeroEdge(m.bottom),
            .left = nonZeroEdge(m.left),
        },
        .value_fg = c.value_fg,
        .dash_fg = c.dash_fg,
        .fixed_width = if (show_pos) null else 260,
    }, current);

    if (show_pos) {
        current = try wrapLayer(cx, .{
            .label = "position",
            .test_id = "devtools.box_model.position",
            .layer_colors = c.position,
            .radius = 6,
            .values = computePositionOffsets(node),
            .value_fg = c.value_fg,
            .dash_fg = c.dash_fg,
            .fixed_width = 300,
        }, current);
    }

    // `adoptChild` takes ownership (frees `current` if appendChild fails).
    current_owned = false;
    _ = try core.adoptChild(cx, alloc, stage, current);

    // Centered inline X / Y coordinate strip (txleV `gwHce`: gap 14, no boxed cards)
    const coords = try core.adoptChild(cx, alloc, wrapper, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .justify = .center,
        .align_items = .center,
        .gap = 14,
    }, .{}));
    try appendCoordPair(cx, coords, "X", rect.x, c);
    try appendCoordPair(cx, coords, "Y", rect.y, c);

    _ = try core.adoptChild(cx, alloc, parent, wrapper);
}

const LayerSpec = struct {
    label: []const u8,
    test_id: []const u8,
    layer_colors: LayerColors,
    radius: f32,
    values: EdgeValues,
    value_fg: Color,
    dash_fg: Color,
    fixed_width: ?f32,
};

/// Build one concentric Box Model layer wrapping `inner_child`.
/// Takes ownership of `inner_child` on success (caller's errdefer frees it on error).
fn wrapLayer(cx: *Cx, spec: LayerSpec, inner_child: *Node) !*Node {
    const alloc = cx.allocator;
    const width_sizing: core.Sizing = if (spec.fixed_width) |fw|
        .{ .px = fw }
    else
        .{ .grow = .{} };

    const layer = try core.box(cx, .{
        .direction = .column,
        .width = width_sizing,
        .align_self = if (spec.fixed_width != null) null else .stretch,
        .background = spec.layer_colors.bg,
        .border = .{
            .overlay = true,
            .width = 1,
            .color = spec.layer_colors.border,
            .radius = spec.radius,
        },
        .overflow = .hidden,
    }, .{});
    errdefer cx.freeNode(layer);
    layer.setTestId(spec.test_id);

    // Top band (h=18): [Label Cell (grow, flex_basis=0, pad-left 7)] [T (w=28, center)] [Pad (grow, flex_basis=0)]
    const top_row = try core.adoptChild(cx, alloc, layer, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .height = .{ .px = 18 },
        .align_items = .center,
    }, .{}));
    const label_cell = try core.adoptChild(cx, alloc, top_row, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .flex_basis = 0,
        .min_width = 0,
        .height = .{ .px = 18 },
        .padding = .{ .top = 0, .right = 0, .bottom = 0, .left = 7 },
        .align_items = .center,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, label_cell, try textOwned(cx, spec.label, 9.5, spec.layer_colors.label_fg, 400));

    const top_val_cell = try core.adoptChild(cx, alloc, top_row, try core.box(cx, .{
        .direction = .row,
        .width = .{ .px = 28 },
        .height = .{ .px = 18 },
        .justify = .center,
        .align_items = .center,
        .flex_shrink = 0,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, top_val_cell, try edgeNum(cx, spec.values.top, spec.value_fg, spec.dash_fg));

    _ = try core.adoptChild(cx, alloc, top_row, try core.box(cx, .{
        .width = .{ .grow = .{} },
        .flex_basis = 0,
        .min_width = 0,
        .height = .{ .px = 18 },
    }, .{}));

    // Middle band: [L (w=26, center)] [Inner (grow, flex_basis=0, min_width=0)] [R (w=26, center)]
    const mid_row = try core.adoptChild(cx, alloc, layer, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .align_items = .center,
    }, .{}));
    const left_cell = try core.adoptChild(cx, alloc, mid_row, try core.box(cx, .{
        .direction = .row,
        .width = .{ .px = 26 },
        .justify = .center,
        .align_items = .center,
        .flex_shrink = 0,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, left_cell, try edgeNum(cx, spec.values.left, spec.value_fg, spec.dash_fg));

    const inner_slot = try core.adoptChild(cx, alloc, mid_row, try core.box(cx, .{
        .direction = .column,
        .width = .{ .grow = .{} },
        .flex_basis = 0,
        .min_width = 0,
    }, .{}));

    const right_cell = try core.adoptChild(cx, alloc, mid_row, try core.box(cx, .{
        .direction = .row,
        .width = .{ .px = 26 },
        .justify = .center,
        .align_items = .center,
        .flex_shrink = 0,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, right_cell, try edgeNum(cx, spec.values.right, spec.value_fg, spec.dash_fg));

    // Bottom band (h=18): centered bottom edge value
    const bot_row = try core.adoptChild(cx, alloc, layer, try core.box(cx, .{
        .direction = .row,
        .width = .{ .grow = .{} },
        .height = .{ .px = 18 },
        .justify = .center,
        .align_items = .center,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, bot_row, try edgeNum(cx, spec.values.bottom, spec.value_fg, spec.dash_fg));

    // Adopt inner_child as the VERY LAST fallible call so errdefer never double-frees inner_child.
    try inner_slot.appendChild(alloc, inner_child);

    return layer;
}

fn appendCoordPair(cx: *Cx, row: *Node, key: []const u8, val: f32, c: Colors) !void {
    const alloc = cx.allocator;
    const cell = try core.adoptChild(cx, alloc, row, try core.box(cx, .{
        .direction = .row,
        .align_items = .center,
        .gap = 5,
    }, .{}));
    _ = try core.adoptChild(cx, alloc, cell, try textOwned(cx, key, 10, c.coord_key_fg, 600));
    var buf: [32]u8 = undefined;
    const str = formatNum(&buf, val);
    _ = try core.adoptChild(cx, alloc, cell, try textOwned(cx, str, 11, c.coord_val_fg, 600));
}

fn formatNum(buf: []u8, val: f32) []const u8 {
    if (!std.math.isFinite(val)) return "0";
    if (@abs(val) < 0.05) return "0";
    if (@abs(val - @round(val)) < 0.05) {
        return std.fmt.bufPrint(buf, "{d:.0}", .{val}) catch "0";
    }
    return std.fmt.bufPrint(buf, "{d:.1}", .{val}) catch "0";
}

fn edgeNum(cx: *Cx, val_opt: ?f32, value_fg: Color, dash_fg: Color) !*Node {
    if (val_opt) |val| {
        var buf: [32]u8 = undefined;
        return textOwned(cx, formatNum(&buf, val), 10.5, value_fg, 400);
    }
    return textOwned(cx, "–", 10.5, dash_fg, 400);
}

fn textOwned(cx: *Cx, s: []const u8, size: f32, color: Color, weight: u16) !*Node {
    const node = try core.text(cx, "", .{
        .font_size = size,
        .color = color,
        .font_weight = weight,
    });
    if (node.getText()) |old| {
        var tp = old;
        try tp.setContent(cx.allocator, s);
        node.setText(tp);
    }
    return node;
}

fn findByTestId(root: *Node, tid: []const u8) ?*Node {
    if (root.testId()) |cur| {
        if (std.mem.eql(u8, cur, tid)) return root;
    }
    for (root.children.items) |child| {
        if (findByTestId(child, tid)) |hit| return hit;
    }
    return null;
}

test "BoxModel: relative node omits position outer box; non-relative shows position box" {
    var cx = try Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);

    const target_root = try core.box(cx, .{
        .width = .{ .px = 300 },
        .height = .{ .px = 200 },
        .border = .{ .width = 2, .color = Color.BLACK },
    }, .{});
    const rel_child = try core.adoptChild(cx, std.testing.allocator, target_root, try core.box(cx, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 40 },
        .padding = Padding.symmetric(4, 8),
    }, .{}));
    const abs_child = try core.adoptChild(cx, std.testing.allocator, target_root, try core.box(cx, .{
        .position = .absolute,
        .width = .{ .px = 120 },
        .height = .{ .px = 50 },
        .inset = .{ .top = .{ .px = 12 }, .left = .{ .px = 20 } },
    }, .{}));
    const sticky_child = try core.adoptChild(cx, std.testing.allocator, target_root, try core.box(cx, .{
        .position = .sticky,
        .width = .{ .px = 80 },
        .height = .{ .px = 24 },
        .sticky_insets = .{ .top = 8 },
    }, .{}));
    cx.root = target_root;
    cx.layout();

    // 1. Relative node: NO position box, starts at margin -> border -> padding -> content,
    //    and every nested box lays out with full non-collapsed widths!
    const host_rel = try core.box(cx, .{ .direction = .column, .width = .{ .px = 360 }, .height = .{ .px = 260 } }, .{});
    defer cx.freeNode(host_rel);
    try build(cx, rel_child, host_rel);
    cx.root = host_rel;
    cx.layout();
    try std.testing.expect(findByTestId(host_rel, "devtools.box_model.position") == null);
    const rel_margin = findByTestId(host_rel, "devtools.box_model.margin") orelse return error.MissingMargin;
    const rel_border = findByTestId(host_rel, "devtools.box_model.border") orelse return error.MissingBorder;
    const rel_padding = findByTestId(host_rel, "devtools.box_model.padding") orelse return error.MissingPadding;
    const rel_content = findByTestId(host_rel, "devtools.box_model.content") orelse return error.MissingContent;
    try std.testing.expectApproxEqAbs(@as(f32, 260), rel_margin.globalRect().w, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 208), rel_border.globalRect().w, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 156), rel_padding.globalRect().w, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 104), rel_content.globalRect().w, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 28), rel_content.globalRect().h, 1.0);

    // 2. Absolute node: HAS position outer box (300px) + accurate containing-block offsets.
    cx.root = target_root;
    const host_abs = try core.box(cx, .{ .direction = .column, .width = .{ .px = 360 }, .height = .{ .px = 260 } }, .{});
    defer cx.freeNode(host_abs);
    try build(cx, abs_child, host_abs);
    cx.root = host_abs;
    cx.layout();
    const abs_pos = findByTestId(host_abs, "devtools.box_model.position") orelse return error.MissingPosition;
    const abs_content = findByTestId(host_abs, "devtools.box_model.content") orelse return error.MissingContent;
    try std.testing.expectApproxEqAbs(@as(f32, 300), abs_pos.globalRect().w, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 92), abs_content.globalRect().w, 1.0);
    cx.root = target_root;
    const abs_off = computePositionOffsets(abs_child);
    try std.testing.expectApproxEqAbs(@as(f32, 12), abs_off.top.?, 0.1);
    try std.testing.expectApproxEqAbs(@as(f32, 20), abs_off.left.?, 0.1);
    // Containing block padding-box width = 300 - 2 - 2 = 296; right = 296 - (20 + 120) = 156.
    try std.testing.expectApproxEqAbs(@as(f32, 156), abs_off.right.?, 0.1);
    // Containing block padding-box height = 200 - 2 - 2 = 196; bottom = 196 - (12 + 50) = 134.
    try std.testing.expectApproxEqAbs(@as(f32, 134), abs_off.bottom.?, 0.1);

    // 3. Sticky node: HAS position outer box with top=8 and null on unset axes.
    const host_sticky = try core.box(cx, .{ .direction = .column, .width = .{ .px = 360 } }, .{});
    defer cx.freeNode(host_sticky);
    try build(cx, sticky_child, host_sticky);
    try std.testing.expect(findByTestId(host_sticky, "devtools.box_model.position") != null);
    const sticky_off = computePositionOffsets(sticky_child);
    try std.testing.expectApproxEqAbs(@as(f32, 8), sticky_off.top.?, 0.1);
    try std.testing.expect(sticky_off.left == null);
    try std.testing.expect(sticky_off.right == null);
    try std.testing.expect(sticky_off.bottom == null);
}
