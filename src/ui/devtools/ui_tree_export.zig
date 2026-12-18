//! ui_tree_export: Zenit live UI node tree -> `ui-tree/v1` JSON & `.pen` v2.25 structure export.
//!
//! Shared single source of truth used by both DevTools ("Copy Pen" / "Export UI JSON") and
//! the Automation Harness (`GET/POST /ui_json`). Operates purely on `core.Cx` / `core.Node`
//! with zero dependency on `test_harness`.

const std = @import("std");
const builtin = @import("builtin");
const core = @import("core").ui_core;
const input_mod = @import("ui_libs").ui_widgets.input;
const reflection = @import("zenit_reflection");

const Allocator = std.mem.Allocator;
const Node = core.Node;
const ComputedRect = core.ComputedRect;
const Color = core.Color;
const OverlayStack = core.OverlayStack;

pub const SCHEMA = "ui-tree/v1";
pub const VERSION: u32 = 1;
pub const PEN_VERSION = "2.25";
const MAX_DEPTH: usize = 64;
const SOLVE_TOL: f32 = 1.0;

pub const Options = struct {
    /// Start at the node with this runtime node.id (takes precedence over `root_test_id`).
    root_node_id: ?u32 = null,
    /// Start at the first node matching this test_id (preferring visible when `visible_only`).
    root_test_id: ?[]const u8 = null,
    /// Exclude invisible, transparent, suspended-overlay, collapsed-clip and off-clip subtrees.
    visible_only: bool = true,
    /// Prune empty non-painting frames and flatten single-child pass-through wrapper frames.
    flatten: bool = true,
};

pub const RuntimeInfo = struct {
    title: ?[]const u8 = null,
    default_font_family: ?[]const u8 = null,
    monospace_font_family: ?[]const u8 = null,
    scale: f32 = 1.0,
    resolve_font_family: ?*const fn (family_id: u16) ?[]const u8 = null,
    resolve_image_asset: ?*const fn (texture_id: u32, buf: []u8) ?[]const u8 = null,
};

pub const SerializeError = Allocator.Error || error{
    NoRoot,
    NotFound,
    EmptyTree,
};

pub const Stats = struct {
    nodes: u32 = 0,
    frames: u32 = 0,
    texts: u32 = 0,
    images: u32 = 0,
    vectors: u32 = 0,
    inputs: u32 = 0,
    auto_layout: u32 = 0,
    pruned: u32 = 0,
    flattened: u32 = 0,
    fallback_grid: u32 = 0,
    fallback_overlap: u32 = 0,
    fallback_transform: u32 = 0,
    fallback_wrap: u32 = 0,
    fallback_geometry: u32 = 0,
    fallback_zorder: u32 = 0,
};

pub const SerializeOutput = struct {
    json: []u8,
    stats: Stats,

    pub fn deinit(self: *SerializeOutput, allocator: Allocator) void {
        allocator.free(self.json);
        self.* = undefined;
    }
};

// ── Public Entry Points ──

pub fn serializeUITree(
    allocator: Allocator,
    ctx: *core.Cx,
    runtime: RuntimeInfo,
    options: Options,
) SerializeError!SerializeOutput {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const build = try buildNormalizedTree(arena.allocator(), ctx, runtime, options);

    var jw = DynJsonWriter.init(allocator);
    errdefer jw.deinit();

    try jw.beginObject();
    try jw.key("schema");
    try jw.stringValue(SCHEMA);
    try jw.key("version");
    try jw.intValue(VERSION);

    try jw.key("source");
    try jw.beginObject();
    try jw.key("url");
    try jw.stringValue("zenit://window");
    try jw.key("title");
    const title = runtime.title orelse build.root_ir.name;
    try jw.stringValue(title);
    try jw.key("viewport");
    try jw.beginObject();
    try jw.key("w");
    try jw.numValue(if (ctx.viewport.width > 0) ctx.viewport.width else build.root_ir.box.w);
    try jw.key("h");
    try jw.numValue(if (ctx.viewport.height > 0) ctx.viewport.height else build.root_ir.box.h);
    try jw.endObject();
    try jw.key("scroll");
    try jw.beginObject();
    try jw.key("x");
    try jw.intValue(0);
    try jw.key("y");
    try jw.intValue(0);
    try jw.endObject();
    try jw.key("mode");
    try jw.stringValue(@tagName(ctx.tokens.scheme));
    try jw.key("theme");
    try jw.stringValue(ctx.tokens.name);
    try jw.key("scale");
    try jw.numValue(if (runtime.scale > 0) runtime.scale else 1.0);
    try jw.endObject();

    try jw.key("root");
    try writeNodeJson(&jw, build.root_ir);

    try jw.key("assets");
    try jw.beginObject();
    for (build.assets.items) |asset| {
        try jw.key(asset.id);
        try jw.beginObject();
        try jw.key("url");
        try jw.stringValue(asset.url);
        try jw.endObject();
    }
    try jw.endObject();

    try jw.key("fonts");
    try jw.beginArray();
    for (build.fonts.items) |font| {
        try jw.beginObject();
        try jw.key("family");
        try jw.stringValue(font.family);
        try jw.key("weights");
        try jw.beginArray();
        for (font.weights.items) |w| try jw.intValue(w);
        try jw.endArray();
        try jw.key("source");
        try jw.stringValue("system");
        try jw.endObject();
    }
    try jw.endArray();

    try jw.key("stats");
    try writeStatsJson(&jw, build.stats);
    try jw.endObject();

    return .{
        .json = try jw.toOwnedSlice(),
        .stats = build.stats,
    };
}

/// Serialize the live UI (or selected subtree) directly to `.pen` v2.25 JSON structure,
/// strictly adhering to the Pencil `.pen` schema (frame/text/path, horizontal/vertical/none
/// layout, fill_container/fit_content sizing, hex colors `#RRGGBB[AA]`, no unsupported
/// margin / alignItems:stretch / percentage size).
pub fn serializePenDocument(
    allocator: Allocator,
    ctx: *core.Cx,
    runtime: RuntimeInfo,
    options: Options,
) SerializeError!SerializeOutput {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();

    const build = try buildNormalizedTree(arena.allocator(), ctx, runtime, options);

    var jw = DynJsonWriter.init(allocator);
    errdefer jw.deinit();

    try jw.beginObject();
    try jw.key("version");
    try jw.stringValue(PEN_VERSION);
    try jw.key("children");
    try jw.beginArray();

    // `.pen` document root should only contain top-level screen/container frames with clip:true.
    if (build.root_ir.kind == .frame or build.root_ir.kind == .input or build.root_ir.kind == .image) {
        try writePenNode(&jw, build.root_ir, null, false, .{}, true);
    } else {
        try jw.beginObject();
        try jw.key("id");
        try jw.stringValue("z-screen");
        try jw.key("type");
        try jw.stringValue("frame");
        try jw.key("name");
        try jw.stringValue(runtime.title orelse build.root_ir.name);
        try jw.key("x");
        try jw.intValue(0);
        try jw.key("y");
        try jw.intValue(0);
        try jw.key("width");
        try jw.numValue(@max(1, build.root_ir.box.w));
        try jw.key("height");
        try jw.numValue(@max(1, build.root_ir.box.h));
        try jw.key("layout");
        try jw.stringValue("none");
        try jw.key("clip");
        try jw.boolValue(true);
        try jw.key("children");
        try jw.beginArray();
        try writePenNode(&jw, build.root_ir, null, false, .{}, false);
        try jw.endArray();
        try jw.endObject();
    }

    try jw.endArray();
    try jw.endObject();

    return .{
        .json = try jw.toOwnedSlice(),
        .stats = build.stats,
    };
}

pub fn writeStatsJson(jw: anytype, stats: Stats) !void {
    try jw.beginObject();
    try jw.key("nodes");
    try jw.intValue(stats.nodes);
    try jw.key("frames");
    try jw.intValue(stats.frames);
    try jw.key("texts");
    try jw.intValue(stats.texts);
    try jw.key("images");
    try jw.intValue(stats.images);
    try jw.key("vectors");
    try jw.intValue(stats.vectors);
    try jw.key("inputs");
    try jw.intValue(stats.inputs);
    try jw.key("autoLayout");
    try jw.intValue(stats.auto_layout);
    try jw.key("pruned");
    try jw.intValue(stats.pruned);
    try jw.key("flattened");
    try jw.intValue(stats.flattened);
    try jw.key("fallback");
    try jw.beginObject();
    if (stats.fallback_grid > 0) {
        try jw.key("grid");
        try jw.intValue(stats.fallback_grid);
    }
    if (stats.fallback_overlap > 0) {
        try jw.key("overlap");
        try jw.intValue(stats.fallback_overlap);
    }
    if (stats.fallback_transform > 0) {
        try jw.key("transform");
        try jw.intValue(stats.fallback_transform);
    }
    if (stats.fallback_wrap > 0) {
        try jw.key("wrap");
        try jw.intValue(stats.fallback_wrap);
    }
    if (stats.fallback_geometry > 0) {
        try jw.key("geometry");
        try jw.intValue(stats.fallback_geometry);
    }
    if (stats.fallback_zorder > 0) {
        try jw.key("zorder");
        try jw.intValue(stats.fallback_zorder);
    }
    try jw.endObject();
    try jw.endObject();
}

// ── Shared Tree Normalization Driver ──

fn buildNormalizedTree(
    aa: Allocator,
    ctx: *core.Cx,
    runtime: RuntimeInfo,
    options: Options,
) SerializeError!BuildContext {
    const tree_root = ctx.root orelse return error.NoRoot;
    const overlays: *const OverlayStack = &ctx.overlay_stack;
    const start = if (options.root_node_id) |nid|
        findByNodeId(tree_root, nid, 0) orelse return error.NotFound
    else if (options.root_test_id) |tid|
        findQueryRoot(tree_root, overlays, tid, options.visible_only) orelse return error.NotFound
    else
        tree_root;

    var build = BuildContext{
        .aa = aa,
        .ctx = ctx,
        .overlays = overlays,
        .runtime = runtime,
        .options = options,
        .active_tokens = ctx.tokens,
    };

    const start_world = worldBox(start);
    const origin_x = start_world.x;
    const origin_y = start_world.y;
    const init_clip: ?Clip = if (options.visible_only)
        narrowClip(start, ancestorClip(tree_root, start))
    else
        null;

    var root_ir = (try build.convertNode(start, origin_x, origin_y, init_clip, ctx.tokens, 0)) orelse return error.EmptyTree;

    if (options.flatten) {
        build.prune(root_ir, true);
        root_ir = build.flattenNode(root_ir, true);
    }
    root_ir.position = .flow;
    try build.finalize(root_ir, null);
    build.root_ir = root_ir;
    return build;
}

// ── IR Types ──

const Box = struct { x: f32, y: f32, w: f32, h: f32 };
const Kind = enum { frame, text, image, vector, input };
const Position = enum { flow, absolute, sticky };
const LayoutMode = enum { row, column, none };
const SizingMode = enum { fixed, fill, hug };

const Justify = enum {
    start,
    center,
    end,
    space_between,
    space_around,
    space_evenly,

    fn asStr(self: Justify) []const u8 {
        return switch (self) {
            .start => "start",
            .center => "center",
            .end => "end",
            .space_between => "space-between",
            .space_around => "space-around",
            .space_evenly => "space-evenly",
        };
    }

    fn asPenStr(self: Justify) []const u8 {
        return switch (self) {
            .start => "start",
            .center => "center",
            .end => "end",
            .space_between => "space_between",
            .space_around => "space_around",
            .space_evenly => "space_around",
        };
    }
};

const Align = enum {
    start,
    center,
    end,
    stretch,
    baseline,

    fn asStr(self: Align) []const u8 {
        return switch (self) {
            .start => "start",
            .center => "center",
            .end => "end",
            .stretch => "stretch",
            .baseline => "baseline",
        };
    }
};

const ColorVal = struct {
    raw: Color,
    css: []const u8,
    hex: []const u8, // #RRGGBB or #RRGGBBAA for `.pen`
    token: ?[]const u8 = null,
};

const NumVal = struct {
    value: f32,
    token: ?[]const u8 = null,
};

const GradientStopIR = struct {
    position: f32,
    color: ColorVal,
};

const GradientIR = struct {
    kind: enum { linear, radial, conic } = .linear,
    angle: f32 = 180,
    center: ?[2]f32 = null,
    radius: ?[2]f32 = null,
    stops: []const GradientStopIR,
};

const FillIR = union(enum) {
    solid: ColorVal,
    gradient: GradientIR,
};

const StrokeIR = struct {
    color: ColorVal,
    widths: [4]f32,
    side_colors: ?[4]ColorVal = null,
};

const ShadowIR = struct {
    x: f32,
    y: f32,
    blur: f32,
    spread: f32,
    color: ColorVal,
    inset: bool,
};

const StyleIR = struct {
    fills: []const FillIR = &.{},
    stroke: ?StrokeIR = null,
    radius: ?[4]NumVal = null,
    shadows: []const ShadowIR = &.{},
    opacity: ?f32 = null,
    backdrop_blur: ?f32 = null,
    blend: ?[]const u8 = null,
};

const TransformIR = struct {
    a: f32,
    b: f32,
    c: f32,
    d: f32,
    e: f32,
    f: f32,
    ox: f32,
    oy: f32,
    w: f32,
    h: f32,
    rotate_rad: f32 = 0,
};

const ScrollIR = struct {
    x: f32,
    y: f32,
    content_w: f32,
    content_h: f32,
};

const LayoutIR = struct {
    mode: LayoutMode = .none,
    gap: f32 = 0,
    cross_gap: f32 = 0,
    padding: [4]f32 = .{ 0, 0, 0, 0 },
    justify: Justify = .start,
    align_items: Align = .start,
    wrap: bool = false,
    reverse: bool = false,
    clip_x: bool = false,
    clip_y: bool = false,
    scroll: ?ScrollIR = null,
    hug_ok_w: bool = false,
    hug_ok_h: bool = false,
    has_hug_ok: bool = false,
    gap_token: ?[]const u8 = null,
    padding_tokens: [4]?[]const u8 = .{ null, null, null, null },
};

const SizingIR = struct {
    w: SizingMode = .fixed,
    h: SizingMode = .fixed,
    min_w: ?f32 = null,
    min_h: ?f32 = null,
    max_w: ?f32 = null,
    max_h: ?f32 = null,
};

const TextRunIR = struct {
    start: u32,
    end: u32,
    family: ?[]const u8 = null,
    weight: ?u16 = null,
    italic: ?bool = null,
    color: ?[]const u8 = null,
    decoration: ?[]const u8 = null,
    bg_color: ?[]const u8 = null,
};

const TextIR = struct {
    content: []const u8,
    font_family: []const u8,
    font_weight: u16,
    font_italic: bool,
    font_size: NumVal,
    line_height: f32,
    line_height_mult: f32 = 1.4,
    letter_spacing: f32 = 0,
    color: ColorVal,
    decoration: []const u8 = "none",
    transform: []const u8 = "none",
    runs: []const TextRunIR = &.{},
    align_str: []const u8 = "left",
    truncate_lines: ?u32 = null,
    lines: u32 = 1,
    ink_x: ?f32 = null,
    ink_w: ?f32 = null,
    no_wrap: bool = false,
};

const ImageIR = struct {
    asset_id: []const u8,
    fit: []const u8 = "cover",
};

const PenPathShape = struct {
    geometry: []const u8,
    fill_hex: ?[]const u8 = null,
    stroke_hex: ?[]const u8 = null,
    stroke_width: f32 = 0,
    fill_rule_evenodd: bool = false,
    round_caps: bool = false,
};

const VectorIR = struct {
    svg: []const u8,
    view_box: [4]f32 = .{ 0, 0, 24, 24 },
    pen_shapes: []const PenPathShape = &.{},
};

const InputIR = struct {
    input_type: []const u8,
    value: ?[]const u8 = null,
    placeholder: bool = false,
};

const SourceMeta = struct {
    tag: []const u8,
    test_id: ?[]const u8 = null,
    component: ?[]const u8 = null,
    role: ?[]const u8 = null,
    src_id: u32 = 0,
};

const IRNode = struct {
    id: []const u8,
    pen_id: []const u8,
    kind: Kind,
    name: []const u8,
    source: SourceMeta,
    box: Box,
    layout: ?LayoutIR = null,
    sizing: SizingIR = .{},
    position: Position = .flow,
    grow: bool = false,
    margin: [4]f32 = .{ 0, 0, 0, 0 },
    tail: f32 = 0,
    z_index: i16 = 0,
    transform: ?TransformIR = null,
    style: StyleIR = .{},
    text: ?TextIR = null,
    image: ?ImageIR = null,
    vector: ?VectorIR = null,
    input: ?InputIR = null,
    children: std.ArrayListUnmanaged(*IRNode) = .empty,

    src_node: ?*const Node = null,
    border_widths: [4]f32 = .{ 0, 0, 0, 0 },
    content_insets: [4]f32 = .{ 0, 0, 0, 0 },
    has_clip_x: bool = false,
    has_clip_y: bool = false,
    scroll: ?ScrollIR = null,
    has_grid: bool = false,
    flex_direction: core.Direction = .column,
    flex_justify: core.JustifyContent = .start,
    flex_align: core.AlignItems = .stretch,
    flex_wrap: core.FlexWrap = .no_wrap,
    flex_gap: f32 = 0,
    declared_w: core.Sizing = .{ .fit = .{} },
    declared_h: core.Sizing = .{ .fit = .{} },
    declared_flex: f32 = 1,
    declared_align_self: ?core.AlignItems = null,
    no_cross_stretch: bool = false,
    declared_min_w: f32 = -1,
    declared_max_w: f32 = std.math.inf(f32),
    declared_min_h: f32 = -1,
    declared_max_h: f32 = std.math.inf(f32),
    paint_band: u2 = 0,
    paint_z: i16 = 0,
    dom_ord: u32 = 0,
    fill_cross: bool = false,
    is_synthetic: bool = false,
    is_ellipse: bool = false,
    tokens: *const core.theme.ThemeTokens = &core.theme.dark,
};

const AssetEntry = struct {
    texture_id: u32,
    id: []const u8,
    url: []const u8,
};

const FontEntry = struct {
    family: []const u8,
    weights: std.ArrayListUnmanaged(u16) = .empty,
};

// ── Visibility & Lookup Helpers ──

const Clip = struct {
    x: f32,
    y: f32,
    w: f32,
    h: f32,

    fn of(r: ComputedRect) Clip {
        return .{ .x = r.x, .y = r.y, .w = @max(0, r.w), .h = @max(0, r.h) };
    }
    fn intersect(a: Clip, b: Clip) Clip {
        const x0 = @max(a.x, b.x);
        const y0 = @max(a.y, b.y);
        const x1 = @min(a.x + a.w, b.x + b.w);
        const y1 = @min(a.y + a.h, b.y + b.h);
        return .{ .x = x0, .y = y0, .w = @max(0, x1 - x0), .h = @max(0, y1 - y0) };
    }
    fn overlaps(a: Clip, r: ComputedRect) bool {
        return r.x < a.x + a.w and r.x + r.w > a.x and r.y < a.y + a.h and r.y + r.h > a.y;
    }
};

fn worldBox(node: *const Node) ComputedRect {
    const local = node.rectFromWorldOrFallback();
    const xf = node.worldTransform();
    return xf.transformRectAABB(.{ .x = 0, .y = 0, .w = local.w, .h = local.h });
}

fn ancestorClip(root: *Node, node: *Node) Clip {
    var clip = Clip.of(worldBox(root));
    var chain: [MAX_DEPTH + 2]*Node = undefined;
    var n: usize = 0;
    var cur = node.parent;
    while (cur) |p| : (cur = p.parent) {
        if (n == chain.len) break;
        chain[n] = p;
        n += 1;
    }
    while (n > 0) {
        n -= 1;
        clip = narrowClip(chain[n], clip);
    }
    return clip;
}

fn narrowClip(node: *const Node, clip: Clip) Clip {
    if (!node.style.clipsOverflow()) return clip;
    return clip.intersect(Clip.of(worldBox(node)));
}

fn effectiveOpacity(node: *Node, overlays: ?*const OverlayStack) f32 {
    if (overlays) |stack| {
        if (stack.isNodeInSuspendedLayer(node)) return 0;
    }
    var o: f32 = 1;
    var cur: ?*const Node = node;
    while (cur) |n| : (cur = n.parent) {
        if (n.style.display == .none) return 0;
        if (n.style.clipsOverflow()) {
            const r = n.rectFromWorldOrFallback();
            if (r.w <= 0.1 or r.h <= 0.1) return 0;
        }
        o *= n.getOpacity();
    }
    return o;
}

fn childShown(node: *Node, overlays: ?*const OverlayStack, clip: Clip) bool {
    if (node.tag == .anchor) return false;
    if (node.style.display == .none) return false;
    if (node.getOpacity() <= 0) return false;
    if (overlays) |stack| if (stack.isNodeInSuspendedLayer(node)) return false;
    const r = worldBox(node);
    const empty = r.w <= 0.1 or r.h <= 0.1;
    const clips = node.style.clipsOverflow();
    if (clips and empty) return false;
    if (empty and node.children.items.len == 0) return false;
    if (!empty and clip.overlaps(r)) return true;
    if (clips) return false;
    return reachesClip(node, overlays, clip, 0);
}

fn reachesClip(node: *Node, overlays: ?*const OverlayStack, clip: Clip, depth: usize) bool {
    if (depth > MAX_DEPTH) return false;
    for (node.children.items) |child| {
        if (child.tag == .anchor or child.style.display == .none or child.getOpacity() <= 0) continue;
        if (overlays) |stack| if (stack.isNodeInSuspendedLayer(child)) continue;
        const r = worldBox(child);
        const empty = r.w <= 0.1 or r.h <= 0.1;
        if (!empty and clip.overlaps(r)) return true;
        if (child.style.clipsOverflow()) continue;
        if (reachesClip(child, overlays, clip, depth + 1)) return true;
    }
    return false;
}

fn findByNodeId(node: *Node, id: u32, depth: usize) ?*Node {
    if (depth > MAX_DEPTH) return null;
    if (node.id == id) return node;
    for (node.children.items) |child| {
        if (findByNodeId(child, id, depth + 1)) |found| return found;
    }
    return null;
}

fn findByTestId(node: *Node, test_id: []const u8, depth: usize) ?*Node {
    if (depth > MAX_DEPTH) return null;
    if (node.testId()) |tid| {
        if (std.mem.eql(u8, tid, test_id)) return node;
    }
    for (node.children.items) |child| {
        if (findByTestId(child, test_id, depth + 1)) |found| return found;
    }
    return null;
}

fn findQueryRoot(root: *Node, overlays: ?*const OverlayStack, test_id: []const u8, visible_only: bool) ?*Node {
    const first = findByTestId(root, test_id, 0) orelse return null;
    if (!visible_only or effectiveOpacity(first, overlays) > 0) return first;
    return findShownByTestId(root, overlays, test_id, 0) orelse first;
}

fn findShownByTestId(node: *Node, overlays: ?*const OverlayStack, test_id: []const u8, depth: usize) ?*Node {
    if (depth > MAX_DEPTH) return null;
    if (node.testId()) |tid| {
        if (std.mem.eql(u8, tid, test_id) and effectiveOpacity(node, overlays) > 0) return node;
    }
    for (node.children.items) |child| if (findShownByTestId(child, overlays, test_id, depth + 1)) |found| return found;
    return null;
}

// ── Build Context ──

const BuildContext = struct {
    aa: Allocator,
    ctx: *core.Cx,
    overlays: *const OverlayStack,
    runtime: RuntimeInfo,
    options: Options,
    active_tokens: *const core.theme.ThemeTokens,
    root_ir: *IRNode = undefined,
    stats: Stats = .{},
    assets: std.ArrayListUnmanaged(AssetEntry) = .empty,
    fonts: std.ArrayListUnmanaged(FontEntry) = .empty,
    next_ord: u32 = 0,

    fn resolveTokens(self: *const BuildContext, node: *const Node, inherited: *const core.theme.ThemeTokens) *const core.theme.ThemeTokens {
        if (node.meta.ownership.color_scheme) |scheme| {
            return switch (scheme) {
                .light => self.ctx.scheme_tokens[0] orelse &core.theme.light,
                .dark => self.ctx.scheme_tokens[1] orelse &core.theme.dark,
            };
        }
        return inherited;
    }

    fn registerAsset(self: *BuildContext, texture_id: u32) ![]const u8 {
        for (self.assets.items) |a| {
            if (a.texture_id == texture_id) return a.id;
        }
        const id = try std.fmt.allocPrint(self.aa, "tex_{d}", .{texture_id});
        var url_buf: [512]u8 = undefined;
        const url = if (self.runtime.resolve_image_asset) |resolver| blk: {
            if (resolver(texture_id, &url_buf)) |resolved| {
                break :blk try self.aa.dupe(u8, resolved);
            }
            break :blk try std.fmt.allocPrint(self.aa, "zenit-texture://{d}", .{texture_id});
        } else try std.fmt.allocPrint(self.aa, "zenit-texture://{d}", .{texture_id});
        try self.assets.append(self.aa, .{ .texture_id = texture_id, .id = id, .url = url });
        return id;
    }

    fn recordFont(self: *BuildContext, family: []const u8, weight: u16) !void {
        for (self.fonts.items) |*f| {
            if (std.mem.eql(u8, f.family, family)) {
                for (f.weights.items) |w| if (w == weight) return;
                try f.weights.append(self.aa, weight);
                std.mem.sort(u16, f.weights.items, {}, std.sort.asc(u16));
                return;
            }
        }
        var entry = FontEntry{ .family = try self.aa.dupe(u8, family) };
        try entry.weights.append(self.aa, weight);
        try self.fonts.append(self.aa, entry);
    }

    /// The family the text is actually drawn with. Hosts that register a shape-font resolver
    /// (`setShapeFontResolver`) pick faces by size/weight slot, not only by `font_family` id
    /// (for example Inter body, Lora 23/700 titles, JetBrains Mono), so ask that resolver first; the
    /// id/runtime chain below is only the fallback when no host resolver is installed.
    fn resolveFontFamily(self: *const BuildContext, t: core.TextProps) Allocator.Error![]const u8 {
        if (core.layout_engine.resolveTextFont(t.content, t.font_size, t.font_weight, t.use_italic_font, t.use_monospace_font, t.font_family)) |font| {
            if (try font.familyName(self.aa)) |name| {
                // Private system faces (".AppleSystemUIFont", ".SF NS") have no public name.
                if (name.len > 0 and name[0] != '.') return name;
                if (name.len > 0) return systemUiFamily();
            }
        }
        return self.fallbackFontFamily(t);
    }

    fn systemUiFamily() []const u8 {
        return switch (builtin.os.tag) {
            .macos => "SF Pro",
            .windows => "Segoe UI",
            else => "system-ui",
        };
    }

    fn fallbackFontFamily(self: *const BuildContext, t: core.TextProps) []const u8 {
        if (t.use_monospace_font) {
            if (self.runtime.monospace_font_family) |mf| if (mf.len > 0) return mf;
            return switch (builtin.os.tag) {
                .macos => "Menlo",
                .windows => "Consolas",
                else => "monospace",
            };
        }
        if (t.font_family == @import("core").internal.types.font_family_system_ui) return systemUiFamily();
        if (t.font_family != 0) {
            if (self.runtime.resolve_font_family) |resolver| {
                if (resolver(t.font_family)) |name| if (name.len > 0) return name;
            }
        }
        if (self.runtime.default_font_family) |df| if (df.len > 0) return df;
        return switch (builtin.os.tag) {
            .macos => "SF Pro",
            .windows => "Segoe UI",
            else => "Inter",
        };
    }

    fn colorVal(self: *BuildContext, c: Color, tokens: *const core.theme.ThemeTokens) !ColorVal {
        return .{
            .raw = c,
            .css = try formatColorCss(self.aa, c),
            .hex = try formatColorHex(self.aa, c),
            .token = matchColorToken(c, tokens),
        };
    }

    fn convertNode(
        self: *BuildContext,
        node: *Node,
        origin_x: f32,
        origin_y: f32,
        clip: ?Clip,
        inherited_tokens: *const core.theme.ThemeTokens,
        depth: usize,
    ) Allocator.Error!?*IRNode {
        if (depth > MAX_DEPTH) return null;
        if (node.tag == .anchor) return null;
        if (self.options.visible_only) {
            if (node.style.display == .none) return null;
            if (node.getOpacity() <= 0) return null;
            if (self.overlays.isNodeInSuspendedLayer(node)) return null;
        }

        const tokens = self.resolveTokens(node, inherited_tokens);
        const local = node.rectFromWorldOrFallback();
        const wb = worldBox(node);
        const rel_box = Box{
            .x = rd2(wb.x - origin_x),
            .y = rd2(wb.y - origin_y),
            .w = rd2(@max(0, wb.w)),
            .h = rd2(@max(0, wb.h)),
        };

        const ord = self.next_ord;
        self.next_ord += 1;

        const ir = try self.aa.create(IRNode);
        const insets = node.style.contentInsets();
        const bwidths = node.style.border.resolvedWidths();
        const clips = node.style.clipsOverflow();

        ir.* = .{
            .id = try std.fmt.allocPrint(self.aa, "z:{d}", .{node.id}),
            .pen_id = try std.fmt.allocPrint(self.aa, "z-{d}", .{node.id}),
            .kind = .frame,
            .name = try self.deriveNodeName(node),
            .source = .{
                .tag = @tagName(node.tag),
                .test_id = node.testId(),
                .component = node.component_name,
                .role = if (node.behavior.interaction.a11y) |a| @tagName(a.role) else null,
                .src_id = node.id,
            },
            .box = rel_box,
            .position = switch (node.style.position) {
                .absolute => .absolute,
                .sticky => .sticky,
                .relative, .static => .flow,
            },
            .z_index = node.style.z_index(),
            .transform = extractTransform(node, local),
            .style = try self.extractBoxStyle(node, local.w, local.h, tokens),
            .src_node = node,
            .border_widths = bwidths,
            .content_insets = .{ insets.top, insets.right, insets.bottom, insets.left },
            .has_clip_x = clips,
            .has_clip_y = clips,
            .scroll = detectScroll(node),
            .has_grid = node.style.grid() != null,
            .flex_direction = node.style.direction,
            .flex_justify = node.style.justify,
            .flex_align = node.style.align_items,
            .flex_wrap = node.style.flex_wrap(),
            .flex_gap = node.style.gap,
            .declared_w = node.style.width,
            .declared_h = node.style.height,
            .declared_flex = node.style.flex,
            .declared_align_self = node.style.align_self(),
            .no_cross_stretch = node.style.no_cross_stretch(),
            .declared_min_w = effectiveMin(node.style.width, node.style.min_width()),
            .declared_max_w = effectiveMax(node.style.width, node.style.max_width()),
            .declared_min_h = effectiveMin(node.style.height, node.style.min_height()),
            .declared_max_h = effectiveMax(node.style.height, node.style.max_height()),
            .paint_band = paintBandOf(node),
            .paint_z = @max(node.style.z_index(), 0),
            .dom_ord = ord,
            .is_ellipse = node.style.shape() == .ellipse,
            .tokens = tokens,
        };

        if (extractInputMeta(self.aa, node)) |inp| {
            ir.kind = .input;
            ir.input = inp;
        }

        for (node.children.items) |child| {
            if (clip) |c| {
                if (!childShown(child, self.overlays, c)) continue;
                const next_clip = narrowClip(child, c);
                if (try self.convertNode(child, origin_x, origin_y, next_clip, tokens, depth + 1)) |child_ir| {
                    try ir.children.append(self.aa, child_ir);
                }
            } else {
                if (try self.convertNode(child, origin_x, origin_y, null, tokens, depth + 1)) |child_ir| {
                    try ir.children.append(self.aa, child_ir);
                }
            }
        }

        if (node.getImage()) |img| {
            const asset_id = try self.registerAsset(img.texture_id);
            ir.kind = .image;
            ir.image = .{ .asset_id = asset_id, .fit = "cover" };
        }

        if (try self.extractVectorIR(node)) |vec_ir| {
            const can_be_direct = ir.children.items.len == 0 and !hasOwnBoxVisuals(ir) and ir.input == null and ir.image == null;
            if (can_be_direct) {
                ir.kind = .vector;
                ir.vector = vec_ir;
                ir.style = .{};
            } else {
                const v_child = try self.aa.create(IRNode);
                const cbox = contentBoxOf(ir);
                v_child.* = .{
                    .id = try std.fmt.allocPrint(self.aa, "z:{d}:v", .{node.id}),
                    .pen_id = try std.fmt.allocPrint(self.aa, "z-{d}-v", .{node.id}),
                    .kind = .vector,
                    .name = ir.name,
                    .source = .{ .tag = "svg", .src_id = node.id },
                    .box = cbox,
                    .position = .flow,
                    .vector = vec_ir,
                    .dom_ord = ord,
                    .is_synthetic = true,
                    .tokens = tokens,
                };
                try ir.children.insert(self.aa, 0, v_child);
            }
        }

        if (node.resolveTextProps()) |tprops| {
            if (tprops.content.len > 0) {
                const text_ir = try self.extractTextIR(node, tprops, rel_box, tokens);
                const has_padding = insets.top > 0 or insets.right > 0 or insets.bottom > 0 or insets.left > 0;
                const can_be_direct = ir.children.items.len == 0 and
                    !hasOwnBoxVisuals(ir) and
                    !has_padding and
                    ir.input == null and
                    ir.image == null and
                    ir.vector == null and
                    ir.transform == null;
                if (can_be_direct) {
                    ir.kind = .text;
                    ir.text = text_ir;
                    if (ir.source.test_id == null and ir.source.component == null) {
                        ir.name = try truncateTextName(self.aa, tprops.content);
                    }
                } else {
                    const cbox = contentBoxOf(ir);
                    const t_ir = try self.extractTextIR(node, tprops, cbox, tokens);
                    const t_child = try self.aa.create(IRNode);
                    t_child.* = .{
                        .id = try std.fmt.allocPrint(self.aa, "z:{d}:t", .{node.id}),
                        .pen_id = try std.fmt.allocPrint(self.aa, "z-{d}-t", .{node.id}),
                        .kind = .text,
                        .name = try truncateTextName(self.aa, tprops.content),
                        .source = .{ .tag = "text", .src_id = node.id },
                        .box = cbox,
                        .position = .flow,
                        .text = t_ir,
                        .dom_ord = ord,
                        .is_synthetic = true,
                        .tokens = tokens,
                    };
                    try ir.children.insert(self.aa, 0, t_child);
                }
            }
        }

        return ir;
    }

    fn deriveNodeName(self: *BuildContext, node: *const Node) ![]const u8 {
        if (node.testId()) |tid| if (tid.len > 0) return tid;
        if (node.component_name) |cn| if (cn.len > 0) return cn;
        if (node.behavior.interaction.a11y) |a| {
            if (a.label) |lbl| if (lbl.len > 0) return try truncateTextName(self.aa, lbl);
        }
        if (node.getText()) |t| {
            if (t.content.len > 0) return try truncateTextName(self.aa, t.content);
        }
        return @tagName(node.tag);
    }

    fn extractBoxStyle(self: *BuildContext, node: *const Node, local_w: f32, local_h: f32, tokens: *const core.theme.ThemeTokens) !StyleIR {
        var st = StyleIR{};
        var fills: std.ArrayListUnmanaged(FillIR) = .empty;

        const has_vector_fill = node.getLayoutOutput().vector.fill.path != null;

        if (!has_vector_fill) {
            if (node.style.multi_gradient()) |mg| {
                if (mg.stop_count >= 2) {
                    const stops = try self.aa.alloc(GradientStopIR, mg.stop_count);
                    for (0..mg.stop_count) |i| {
                        stops[i] = .{
                            .position = rd3(std.math.clamp(mg.stops[i].position, 0, 1)),
                            .color = try self.colorVal(mg.stops[i].color, tokens),
                        };
                    }
                    try fills.append(self.aa, .{
                        .gradient = .{
                            .kind = switch (mg.direction) {
                                .radial => .radial,
                                .conic => .conic,
                                else => .linear,
                            },
                            .angle = gradientDirectionAngle(mg.direction),
                            .center = if (mg.direction == .radial) .{ rd3(mg.radial_center[0]), rd3(mg.radial_center[1]) } else null,
                            .radius = if (mg.direction == .radial) .{ rd3(mg.radial_radius[0]), rd3(mg.radial_radius[1]) } else null,
                            .stops = stops,
                        },
                    });
                }
            } else if (node.style.gradient()) |grad| {
                const stops = try self.aa.alloc(GradientStopIR, 2);
                stops[0] = .{ .position = 0, .color = try self.colorVal(grad.from, tokens) };
                stops[1] = .{ .position = 1, .color = try self.colorVal(grad.to, tokens) };
                try fills.append(self.aa, .{
                    .gradient = .{
                        .kind = switch (grad.direction) {
                            .radial => .radial,
                            .conic => .conic,
                            else => .linear,
                        },
                        .angle = gradientDirectionAngle(grad.direction),
                        .stops = stops,
                    },
                });
            } else {
                const bg = computeEffectiveBg(node);
                if (bg.a > 0) {
                    try fills.append(self.aa, .{ .solid = try self.colorVal(bg, tokens) });
                }
            }
        }
        st.fills = fills.items;

        const bw = node.style.border.resolvedWidths();
        const bcolors = if (node.style.border_side_colors()) |sc|
            sc.resolved(node.style.border.color)
        else
            [4]Color{ node.style.border.color, node.style.border.color, node.style.border.color, node.style.border.color };

        var best_w: f32 = 0;
        var best_color: Color = Color.TRANSPARENT;
        var effective_widths: [4]f32 = .{ 0, 0, 0, 0 };
        var effective_colors: [4]Color = undefined;
        var colors_differ = false;
        var first_vis_color: ?Color = null;

        for (0..4) |i| {
            const ec = computeEffectiveBorderColor(node, bcolors[i]);
            effective_colors[i] = ec;
            if (bw[i] > 0 and ec.a > 0) {
                effective_widths[i] = rd2(bw[i]);
                if (first_vis_color) |fc| {
                    if (!Color.eql(fc, ec)) colors_differ = true;
                } else {
                    first_vis_color = ec;
                }
                if (bw[i] > best_w) {
                    best_w = bw[i];
                    best_color = ec;
                }
            }
        }
        if (best_w > 0 and best_color.a > 0) {
            var side_vals: ?[4]ColorVal = null;
            if (colors_differ) {
                side_vals = .{
                    try self.colorVal(effective_colors[0], tokens),
                    try self.colorVal(effective_colors[1], tokens),
                    try self.colorVal(effective_colors[2], tokens),
                    try self.colorVal(effective_colors[3], tokens),
                };
            }
            st.stroke = .{
                .color = try self.colorVal(best_color, tokens),
                .widths = effective_widths,
                .side_colors = side_vals,
            };
        }

        const raw_radii: [4]f32 = if (node.style.shape() == .ellipse)
            .{ @min(local_w, local_h) / 2.0, @min(local_w, local_h) / 2.0, @min(local_w, local_h) / 2.0, @min(local_w, local_h) / 2.0 }
        else
            node.style.effectiveRadii();
        const clamped_radii = clampCornerRadii(raw_radii, local_w, local_h);
        if (clamped_radii[0] > 0 or clamped_radii[1] > 0 or clamped_radii[2] > 0 or clamped_radii[3] > 0) {
            st.radius = .{
                .{ .value = clamped_radii[0], .token = matchRadiusToken(clamped_radii[0], tokens) },
                .{ .value = clamped_radii[1], .token = matchRadiusToken(clamped_radii[1], tokens) },
                .{ .value = clamped_radii[2], .token = matchRadiusToken(clamped_radii[2], tokens) },
                .{ .value = clamped_radii[3], .token = matchRadiusToken(clamped_radii[3], tokens) },
            };
        }

        var shadows: std.ArrayListUnmanaged(ShadowIR) = .empty;
        for (node.style.shadowSlice()) |sh| {
            if (sh.color.a == 0) continue;
            try shadows.append(self.aa, .{
                .x = rd2(sh.offset_x),
                .y = rd2(sh.offset_y),
                .blur = rd2(sh.blur),
                .spread = rd2(sh.spread),
                .color = try self.colorVal(sh.color, tokens),
                .inset = false,
            });
        }
        if (node.style.inset_shadow()) |first_in| {
            if (first_in.color.a > 0) {
                try shadows.append(self.aa, .{
                    .x = rd2(first_in.offset_x),
                    .y = rd2(first_in.offset_y),
                    .blur = rd2(first_in.blur),
                    .spread = 0,
                    .color = try self.colorVal(first_in.color, tokens),
                    .inset = true,
                });
            }
            for (node.style.extraInsetShadows()) |extra| {
                if (extra.color.a == 0) continue;
                try shadows.append(self.aa, .{
                    .x = rd2(extra.offset_x),
                    .y = rd2(extra.offset_y),
                    .blur = rd2(extra.blur),
                    .spread = 0,
                    .color = try self.colorVal(extra.color, tokens),
                    .inset = true,
                });
            }
        }
        if (node.style.outline()) |outline| {
            if (outline.width > 0 and outline.color.a > 0) {
                try shadows.append(self.aa, .{
                    .x = 0,
                    .y = 0,
                    .blur = 0,
                    .spread = rd2(outline.width),
                    .color = try self.colorVal(outline.color, tokens),
                    .inset = false,
                });
            }
        }
        st.shadows = shadows.items;

        const op = node.getOpacity();
        if (op < 0.9995) st.opacity = rd3(@max(0, op));

        const bblur = node.style.backdrop_blur();
        if (bblur > 0.01) st.backdrop_blur = rd2(bblur);

        const bm = node.style.blendMode();
        if (bm != .normal) st.blend = blendModeCss(bm);

        return st;
    }

    fn extractTextIR(
        self: *BuildContext,
        node: *const Node,
        t: core.TextProps,
        box: Box,
        tokens: *const core.theme.ThemeTokens,
    ) !TextIR {
        const family = try self.resolveFontFamily(t);
        try self.recordFont(family, t.font_weight);

        const lh_mult = if (t.line_height > 0) t.line_height else 1.4;
        const lh = rd2(t.font_size * lh_mult);
        const color = try self.colorVal(t.color, tokens);
        const decoration: []const u8 = if (t.strikethrough) "line-through" else "none";
        const align_str: []const u8 = switch (t.text_align) {
            .start => "left",
            .center => "center",
            .end => "right",
        };

        var runs: std.ArrayListUnmanaged(TextRunIR) = .empty;
        for (t.spans) |span| {
            const s_byte = @min(@as(usize, span.start), t.content.len);
            const e_byte = @min(@as(usize, span.end), t.content.len);
            if (e_byte <= s_byte) continue;

            var run = TextRunIR{
                .start = utf8ByteOffsetToUtf16(t.content, s_byte),
                .end = utf8ByteOffsetToUtf16(t.content, e_byte),
            };
            var has_diff = false;
            if (span.use_monospace_font and !t.use_monospace_font) {
                var mono_props = t;
                mono_props.use_monospace_font = true;
                const mf = try self.resolveFontFamily(mono_props);
                run.family = mf;
                try self.recordFont(mf, span.font_weight orelse t.font_weight);
                has_diff = true;
            }
            if (span.font_weight) |fw| if (fw != t.font_weight) {
                run.weight = fw;
                try self.recordFont(run.family orelse family, fw);
                has_diff = true;
            };
            if (span.use_italic_font != t.use_italic_font and span.use_italic_font) {
                run.italic = true;
                has_diff = true;
            }
            if (span.color) |sc| if (!Color.eql(sc, t.color)) {
                run.color = try formatColorCss(self.aa, sc);
                has_diff = true;
            };
            if (span.underline) {
                run.decoration = "underline";
                has_diff = true;
            } else if (span.strikethrough and !t.strikethrough) {
                run.decoration = "line-through";
                has_diff = true;
            }
            if (span.bg_color) |bg| if (bg.a > 0) {
                run.bg_color = try formatColorCss(self.aa, bg);
                has_diff = true;
            };
            if (has_diff) try runs.append(self.aa, run);
        }

        var line_count: u32 = 1;
        var truncate_lines: ?u32 = null;
        var ink_x: ?f32 = null;
        var ink_w: ?f32 = null;
        const lo = node.getLayoutOutput();
        if (lo.artifacts.text_layout) |tl| {
            if (tl.line_count > 0) line_count = tl.line_count;
            if (t.text_overflow != .clip and (tl.lines_truncated or (t.wrap == .none and tl.max_line_width > box.w + 0.5))) {
                truncate_lines = if (t.max_lines > 0) @as(u32, t.max_lines) else 1;
            }
            if (tl.max_line_width > 0 and tl.max_line_width < box.w - 1.0) {
                const iw = rd2(tl.max_line_width);
                const ix = switch (t.text_align) {
                    .start => box.x,
                    .center => rd2(box.x + (box.w - iw) / 2.0),
                    .end => rd2(box.x + box.w - iw),
                };
                ink_x = ix;
                ink_w = iw;
            }
        } else {
            if (lh > 0 and box.h > lh * 1.4) {
                line_count = @max(1, @as(u32, @intFromFloat(@round(box.h / lh))));
            }
            if (t.text_overflow != .clip and t.max_lines > 0) {
                truncate_lines = @as(u32, t.max_lines);
            }
        }

        return .{
            .content = t.content,
            .font_family = family,
            .font_weight = t.font_weight,
            .font_italic = t.use_italic_font,
            .font_size = .{ .value = rd2(t.font_size), .token = matchFontSizeToken(t.font_size, tokens) },
            .line_height = lh,
            .line_height_mult = rd2(lh_mult),
            .color = color,
            .decoration = decoration,
            .runs = runs.items,
            .align_str = align_str,
            .truncate_lines = truncate_lines,
            .lines = line_count,
            .ink_x = ink_x,
            .ink_w = ink_w,
            .no_wrap = t.wrap == .none or t.wrap == .newline_only,
        };
    }

    fn extractVectorIR(self: *BuildContext, node: *Node) !?VectorIR {
        if (node.getIcon()) |icon| {
            const tint = icon.paintTint(node.resolveTextColor());
            return try iconRepToVectorIR(self.aa, icon.rep, tint, node.rectFromWorldOrFallback());
        }
        if (node.layoutOutputPtr()) |lo| {
            if (lo.vector.shape) |shape| {
                return try pathGeometryToVectorIR(
                    self.aa,
                    &shape.fill,
                    if (shape.border) |*b| b else if (lo.vector.stroke.geometry) |*sg| sg else null,
                    node.getBackground(),
                    node.style.multi_gradient(),
                    if (shape.border != null) node.style.border.color else lo.vector.stroke.color,
                    if (shape.border != null) node.style.border.resolvedWidths()[0] else lo.vector.stroke.width,
                    lo.vector.stroke.line_join,
                    node.rectFromWorldOrFallback(),
                );
            }
            if (lo.vector.fill.path != null or lo.vector.stroke.geometry != null) {
                return try pathGeometryToVectorIR(
                    self.aa,
                    if (lo.vector.fill.path) |*g| g else null,
                    if (lo.vector.stroke.geometry) |*g| g else null,
                    node.getBackground(),
                    node.style.multi_gradient(),
                    lo.vector.stroke.color,
                    lo.vector.stroke.width,
                    lo.vector.stroke.line_join,
                    node.rectFromWorldOrFallback(),
                );
            }
        }
        return null;
    }

    // ── Normalization: Prune & Flatten ──

    fn prune(self: *BuildContext, node: *IRNode, is_root: bool) void {
        var write_idx: usize = 0;
        for (node.children.items) |child| {
            self.prune(child, false);
            const is_empty_frame = child.kind == .frame and
                child.children.items.len == 0 and
                !hasOwnPaint(child.style) and
                child.input == null and
                child.image == null and
                child.vector == null and
                child.text == null;
            if (is_empty_frame) {
                self.stats.pruned += 1;
                continue;
            }
            node.children.items[write_idx] = child;
            write_idx += 1;
        }
        node.children.items.len = write_idx;
        _ = is_root;
    }

    fn flattenNode(self: *BuildContext, node: *IRNode, is_root: bool) *IRNode {
        for (node.children.items) |*slot| {
            slot.* = self.flattenNode(slot.*, false);
        }
        if (is_root) return node;
        if (node.kind != .frame or node.children.items.len != 1 or node.input != null or node.scroll != null) return node;
        const c = node.children.items[0];
        if (hasOwnBoxVisuals(node)) return node;
        if (node.border_widths[0] > 0 or node.border_widths[1] > 0 or node.border_widths[2] > 0 or node.border_widths[3] > 0) return node;
        if (!near(c.box.x, node.box.x) or !near(c.box.y, node.box.y) or !near(c.box.w, node.box.w) or !near(c.box.h, node.box.h)) return node;
        if (c.position != .flow and node.position == .flow) return node;

        c.id = node.id;
        c.pen_id = node.pen_id;
        c.position = node.position;
        if (c.source.test_id == null) c.source.test_id = node.source.test_id;
        if (c.source.component == null) c.source.component = node.source.component;
        if (c.kind != .text and node.source.test_id != null) c.name = node.name;
        if (node.declared_w == .px or node.declared_w == .grow) c.declared_w = node.declared_w;
        if (node.declared_h == .px or node.declared_h == .grow) c.declared_h = node.declared_h;
        if (node.declared_align_self != null and c.declared_align_self == null) c.declared_align_self = node.declared_align_self;
        self.stats.flattened += 1;
        return c;
    }

    // ── Layout, Sizing, Solver Verification, Paint Order ──

    fn finalize(self: *BuildContext, node: *IRNode, parent: ?*IRNode) !void {
        self.stats.nodes += 1;
        switch (node.kind) {
            .frame => self.stats.frames += 1,
            .text => self.stats.texts += 1,
            .image => {
                self.stats.images += 1;
                self.stats.frames += 1;
            },
            .vector => self.stats.vectors += 1,
            .input => {
                self.stats.inputs += 1;
                self.stats.frames += 1;
            },
        }

        for (node.children.items) |child| {
            try self.finalize(child, node);
        }

        if (node.kind == .frame or node.kind == .image or node.kind == .input) {
            if (node.children.items.len > 0) {
                try self.computeContainerLayout(node);
            } else if (node.has_clip_x or node.has_clip_y or node.scroll != null) {
                node.layout = .{
                    .mode = .none,
                    .clip_x = node.has_clip_x,
                    .clip_y = node.has_clip_y,
                    .scroll = node.scroll,
                };
            }
        }

        if (parent == null) {
            node.sizing = .{ .w = .fixed, .h = .fixed };
        } else {
            const p = parent.?;
            const p_mode: LayoutMode = if (p.layout) |l| l.mode else .none;
            if (p_mode == .none or node.position == .absolute) {
                node.sizing = computeFreeSizing(node);
            }
        }
    }

    fn computeContainerLayout(self: *BuildContext, node: *IRNode) !void {
        var flow_kids: std.ArrayListUnmanaged(*IRNode) = .empty;
        for (node.children.items) |c| {
            if (c.position == .flow or c.position == .sticky) {
                try flow_kids.append(self.aa, c);
            }
        }

        if (flow_kids.items.len == 0) {
            node.layout = noneLayout(node);
            sortPaintOrder(node.children.items, false);
            return;
        }

        if (node.has_grid) {
            self.stats.fallback_grid += 1;
            node.layout = noneLayout(node);
            sortPaintOrder(node.children.items, false);
            return;
        }

        for (flow_kids.items) |k| {
            if (k.transform != null) {
                self.stats.fallback_transform += 1;
                node.layout = noneLayout(node);
                sortPaintOrder(node.children.items, false);
                return;
            }
        }

        const mode: LayoutMode = if (node.flex_direction.isRow()) .row else .column;
        const reverse = node.flex_direction.isReverse();
        const wrap = node.flex_wrap != .no_wrap;

        const order = try self.aa.alloc(*IRNode, flow_kids.items.len);
        if (reverse) {
            for (flow_kids.items, 0..) |k, i| order[flow_kids.items.len - 1 - i] = k;
        } else {
            @memcpy(order, flow_kids.items);
        }

        const is_row = mode == .row;
        const pad = node.content_insets;
        const p_start: usize = if (is_row) 3 else 0;
        const p_end: usize = if (is_row) 1 else 2;
        const c_start: usize = if (is_row) 0 else 3;
        const c_end: usize = if (is_row) 2 else 1;

        const inner_s = boxStart(node.box, is_row) + pad[p_start];
        const inner_e = boxStart(node.box, is_row) + boxSize(node.box, is_row) - pad[p_end];
        const cin_s = boxStart(node.box, !is_row) + pad[c_start];
        const cin_e = boxStart(node.box, !is_row) + boxSize(node.box, !is_row) - pad[c_end];

        var line_starts: std.ArrayListUnmanaged(usize) = .empty;
        try line_starts.append(self.aa, 0);
        for (order, 0..) |k, i| {
            if (i == 0) continue;
            const prev = order[i - 1];
            if (boxStart(k.box, is_row) < boxStart(prev.box, is_row) + boxSize(prev.box, is_row) - SOLVE_TOL) {
                if (!wrap) {
                    self.stats.fallback_overlap += 1;
                    node.layout = noneLayout(node);
                    sortPaintOrder(node.children.items, false);
                    return;
                }
                try line_starts.append(self.aa, i);
            }
        }
        const num_lines = line_starts.items.len;
        if (num_lines > 1 and !is_row) {
            self.stats.fallback_wrap += 1;
            node.layout = noneLayout(node);
            sortPaintOrder(node.children.items, false);
            return;
        }

        var justify = mapJustify(node.flex_justify);
        if (reverse) {
            justify = switch (justify) {
                .start => .end,
                .end => .start,
                else => justify,
            };
        }
        if (num_lines > 1 or (isSpaceJustify(justify) and order.len < 2)) {
            justify = .start;
        }
        const raw_align = mapAlign(node.flex_align);
        const cross_align: Align = if (raw_align == .stretch or raw_align == .baseline) .start else raw_align;

        const first_end = if (num_lines > 1) line_starts.items[1] else order.len;
        const first = order[0..first_end];
        var min_spacing: f32 = std.math.inf(f32);
        for (1..first.len) |i| {
            const sp = boxStart(first[i].box, is_row) - (boxStart(first[i - 1].box, is_row) + boxSize(first[i - 1].box, is_row));
            if (sp < -SOLVE_TOL) {
                self.stats.fallback_overlap += 1;
                node.layout = noneLayout(node);
                sortPaintOrder(node.children.items, false);
                return;
            }
            if (sp < min_spacing) min_spacing = sp;
        }

        var gap: f32 = if (isSpaceJustify(justify))
            0
        else if (first.len < 2)
            @max(0, node.flex_gap)
        else
            @max(0, min_spacing);
        if (node.flex_gap > 0 and first.len >= 2 and min_spacing >= node.flex_gap - SOLVE_TOL) {
            gap = @min(gap, node.flex_gap);
        }
        gap = rd2(gap);

        for (order) |k| {
            k.margin = .{ 0, 0, 0, 0 };
            k.tail = 0;
            const main_decl = if (is_row) k.declared_w else k.declared_h;
            k.grow = (main_decl == .grow) and k.declared_flex > 0;
        }

        if (justify == .start and num_lines == 1) {
            for (first, 0..) |k, i| {
                const before = if (i == 0)
                    boxStart(k.box, is_row) - inner_s
                else
                    (boxStart(k.box, is_row) - (boxStart(first[i - 1].box, is_row) + boxSize(first[i - 1].box, is_row))) - gap;
                if (before > SOLVE_TOL) k.margin[p_start] = rd2(before);
            }
        }

        const inner_cross = cin_e - cin_s;
        for (order) |k| {
            const off = boxStart(k.box, !is_row) - cin_s;
            const rem = cin_e - (boxStart(k.box, !is_row) + boxSize(k.box, !is_row));
            const over = rem < -0.5 and near(off, 0);
            k.fill_cross = near(off, 0) and near(rem, 0) and !over and inner_cross > 0;
            if (num_lines > 1) continue;
            if (k.fill_cross) continue;
            const eff_al: Align = if (k.declared_align_self) |as| blk: {
                const ma = mapAlign(as);
                break :blk if (ma == .stretch or ma == .baseline) cross_align else ma;
            } else cross_align;
            if (eff_al == .start and off > SOLVE_TOL) {
                k.margin[c_start] = rd2(off);
            } else if (eff_al == .end and rem > SOLVE_TOL) {
                k.margin[c_end] = rd2(rem);
            } else if (eff_al == .center and !near(off, rem)) {
                if (cross_align == .start and off > SOLVE_TOL) k.margin[c_start] = rd2(off);
            }
        }

        if (justify == .start and num_lines == 1 and first.len > 0) {
            const last = first[first.len - 1];
            const tail = inner_e - (boxStart(last.box, is_row) + boxSize(last.box, is_row));
            if (tail > SOLVE_TOL) last.tail = rd2(tail);
        }

        for (order) |k| {
            k.sizing = computeFlowChildSizing(k, mode);
        }

        var lay = LayoutIR{
            .mode = mode,
            .gap = gap,
            .cross_gap = 0,
            .padding = .{ rd2(pad[0]), rd2(pad[1]), rd2(pad[2]), rd2(pad[3]) },
            .justify = justify,
            .align_items = cross_align,
            .wrap = num_lines > 1 or wrap,
            .reverse = reverse,
            .clip_x = node.has_clip_x,
            .clip_y = node.has_clip_y,
            .scroll = node.scroll,
            .gap_token = if (gap > 0) matchSpaceToken(gap, node.tokens) else null,
            .padding_tokens = .{
                if (pad[0] > 0) matchSpaceToken(pad[0], node.tokens) else null,
                if (pad[1] > 0) matchSpaceToken(pad[1], node.tokens) else null,
                if (pad[2] > 0) matchSpaceToken(pad[2], node.tokens) else null,
                if (pad[3] > 0) matchSpaceToken(pad[3], node.tokens) else null,
            },
        };

        if (!solveLayout(node, &lay, order, line_starts.items)) {
            self.stats.fallback_geometry += 1;
            clearFlowProps(node.children.items);
            node.layout = noneLayout(node);
            for (node.children.items) |c| c.sizing = computeFreeSizing(c);
            sortPaintOrder(node.children.items, false);
            return;
        }

        self.stats.auto_layout += 1;
        node.layout = lay;
        sortPaintOrder(node.children.items, true);
    }
};

fn noneLayout(node: *const IRNode) LayoutIR {
    return .{
        .mode = .none,
        .clip_x = node.has_clip_x,
        .clip_y = node.has_clip_y,
        .scroll = node.scroll,
    };
}

fn clearFlowProps(children: []*IRNode) void {
    for (children) |c| {
        c.margin = .{ 0, 0, 0, 0 };
        c.tail = 0;
        c.grow = false;
    }
}

fn computeFreeSizing(node: *const IRNode) SizingIR {
    var sz = SizingIR{ .w = .fixed, .h = .fixed };
    if (node.kind == .text) {
        const t = node.text.?;
        sz.w = if (t.lines > 1 and !t.no_wrap) .fixed else .hug;
        sz.h = .hug;
    }
    attachMinMax(node, &sz);
    return sz;
}

fn computeFlowChildSizing(k: *const IRNode, parent_mode: LayoutMode) SizingIR {
    const is_row = parent_mode == .row;
    var sz = SizingIR{ .w = .fixed, .h = .fixed };
    const has_flow_kids = hasFlowChildren(k);
    sz.w = resolveAxisSizing(k, true, is_row, has_flow_kids);
    sz.h = resolveAxisSizing(k, false, !is_row, has_flow_kids);
    if (k.kind == .text and sz.h != .fixed) sz.h = .hug;
    attachMinMax(k, &sz);
    return sz;
}

fn resolveAxisSizing(k: *const IRNode, is_w: bool, is_main: bool, has_flow_kids: bool) SizingMode {
    const decl = if (is_w) k.declared_w else k.declared_h;
    switch (decl) {
        .px, .percent => return .fixed,
        .grow => {
            if (is_main and k.grow) return .fill;
            if (!is_main and k.fill_cross) return .fill;
            return autoAxisSizing(k, is_w, has_flow_kids);
        },
        .fit => {
            if (!is_main and k.fill_cross and !k.no_cross_stretch) {
                if (k.declared_align_self == null or k.declared_align_self.? == .stretch) return .fill;
            }
            return autoAxisSizing(k, is_w, has_flow_kids);
        },
    }
}

fn autoAxisSizing(k: *const IRNode, is_w: bool, has_flow_kids: bool) SizingMode {
    if (k.kind == .text) {
        const t = k.text.?;
        if (is_w and t.lines > 1 and !t.no_wrap) return .fixed;
        return .hug;
    }
    if (k.layout) |l| {
        if (l.mode != .none and has_flow_kids and l.has_hug_ok) {
            if (if (is_w) l.hug_ok_w else l.hug_ok_h) return .hug;
        }
    }
    return .fixed;
}

fn attachMinMax(node: *const IRNode, sz: *SizingIR) void {
    if (node.declared_min_w > 0 and std.math.isFinite(node.declared_min_w)) sz.min_w = rd2(node.declared_min_w);
    if (node.declared_max_w > 0 and std.math.isFinite(node.declared_max_w)) sz.max_w = rd2(node.declared_max_w);
    if (node.declared_min_h > 0 and std.math.isFinite(node.declared_min_h)) sz.min_h = rd2(node.declared_min_h);
    if (node.declared_max_h > 0 and std.math.isFinite(node.declared_max_h)) sz.max_h = rd2(node.declared_max_h);
}

fn hasFlowChildren(node: *const IRNode) bool {
    for (node.children.items) |c| {
        if (c.position == .flow or c.position == .sticky) return true;
    }
    return false;
}

// ── Flex Solver Verification ──

fn solveMain(line: []*IRNode, is_row: bool, inner_s: f32, inner_main: f32, gap: f32, justify: Justify) ?f32 {
    const p_start: usize = if (is_row) 3 else 0;
    const p_end: usize = if (is_row) 1 else 2;

    var fill_count: usize = 0;
    var fixed_sum: f32 = 0;
    var margin_sum: f32 = 0;
    for (line) |k| {
        const sz_main = if (is_row) k.sizing.w else k.sizing.h;
        if (sz_main == .fill) fill_count += 1 else fixed_sum += boxSize(k.box, is_row);
        margin_sum += k.margin[p_start] + k.margin[p_end];
    }
    const gaps = gap * @as(f32, @floatFromInt(if (line.len > 1) line.len - 1 else 0));
    const room = inner_main - fixed_sum - margin_sum - gaps;

    var total: f32 = margin_sum + gaps;
    for (line) |k| {
        const sz_main = if (is_row) k.sizing.w else k.sizing.h;
        const solved = if (sz_main == .fill and fill_count > 0) blk: {
            const raw = room / @as(f32, @floatFromInt(fill_count));
            const min_v = (if (is_row) k.sizing.min_w else k.sizing.min_h) orelse 0;
            const max_v = (if (is_row) k.sizing.max_w else k.sizing.max_h) orelse std.math.inf(f32);
            break :blk @min(max_v, @max(min_v, raw));
        } else boxSize(k.box, is_row);
        if (sz_main == .fill and !near(solved, boxSize(k.box, is_row))) return null;
        total += solved;
    }

    const free = inner_main - total;
    var cursor = inner_s;
    var step = gap;
    const n_f: f32 = @floatFromInt(line.len);
    switch (justify) {
        .center => cursor += free / 2.0,
        .end => cursor += free,
        .space_between => if (line.len > 1) {
            step = gap + free / @as(f32, @floatFromInt(line.len - 1));
        },
        .space_around => if (line.len > 0) {
            cursor += free / n_f / 2.0;
            step = gap + free / n_f;
        },
        .space_evenly => if (line.len > 0) {
            cursor += free / (n_f + 1.0);
            step = gap + free / (n_f + 1.0);
        },
        .start => {},
    }

    for (line) |k| {
        cursor += k.margin[p_start];
        if (!near(boxStart(k.box, is_row), cursor)) return null;
        cursor += boxSize(k.box, is_row) + k.margin[p_end] + step;
    }
    return total;
}

fn solveCross(line: []*IRNode, is_row: bool, cin_s: f32, inner_cross: f32, align_items: Align) ?f32 {
    const c_start: usize = if (is_row) 0 else 3;
    const c_end: usize = if (is_row) 2 else 1;
    var max_c: f32 = 0;

    for (line) |k| {
        const ms = k.margin[c_start];
        const me = k.margin[c_end];
        const size = boxSize(k.box, !is_row);
        const sz_cross = if (is_row) k.sizing.h else k.sizing.w;
        if (sz_cross == .fill) {
            const max_v = (if (is_row) k.sizing.max_h else k.sizing.max_w) orelse std.math.inf(f32);
            const want = @min(max_v, inner_cross - ms - me);
            if (!near(size, want) or !near(boxStart(k.box, !is_row), cin_s + ms)) return null;
            continue;
        }
        const pos = switch (align_items) {
            .center => cin_s + ms + (inner_cross - ms - me - size) / 2.0,
            .end => cin_s + inner_cross - me - size,
            else => cin_s + ms,
        };
        if (!near(boxStart(k.box, !is_row), pos)) return null;
        max_c = @max(max_c, size + ms + me);
    }
    return max_c;
}

fn solveLayout(node: *const IRNode, lay: *LayoutIR, order: []*IRNode, line_starts: []const usize) bool {
    const is_row = lay.mode == .row;
    const pad = lay.padding;
    const p_start: usize = if (is_row) 3 else 0;
    const p_end: usize = if (is_row) 1 else 2;
    const c_start: usize = if (is_row) 0 else 3;
    const c_end: usize = if (is_row) 2 else 1;

    const inner_s = boxStart(node.box, is_row) + pad[p_start];
    const inner_main = boxSize(node.box, is_row) - pad[p_start] - pad[p_end];
    const cin_s = boxStart(node.box, !is_row) + pad[c_start];
    const inner_cross = boxSize(node.box, !is_row) - pad[c_start] - pad[c_end];
    if (inner_main < -SOLVE_TOL or inner_cross < -SOLVE_TOL) return false;

    var main_content: f32 = 0;
    var cross_content: f32 = 0;

    if (line_starts.len == 1) {
        const mc = solveMain(order, is_row, inner_s, inner_main, lay.gap, lay.justify) orelse return false;
        const cc = solveCross(order, is_row, cin_s, inner_cross, lay.align_items) orelse return false;
        const tail = if (order.len > 0) order[order.len - 1].tail else 0;
        main_content = mc + tail;
        cross_content = cc;
    } else {
        var prev_bot: f32 = 0;
        var first_top: f32 = 0;
        var last_bot: f32 = 0;
        var ref_gap: ?f32 = null;

        for (line_starts, 0..) |start_i, li| {
            const end_i = if (li + 1 < line_starts.len) line_starts[li + 1] else order.len;
            const line = order[start_i..end_i];
            if (line.len == 0) continue;

            var top: f32 = std.math.inf(f32);
            var bot: f32 = -std.math.inf(f32);
            for (line) |k| {
                top = @min(top, boxStart(k.box, !is_row));
                bot = @max(bot, boxStart(k.box, !is_row) + boxSize(k.box, !is_row));
            }
            if (li == 0) {
                if (!near(top, cin_s)) return false;
                first_top = top;
            } else {
                const lg = top - prev_bot;
                if (lg < -SOLVE_TOL) return false;
                if (ref_gap) |rg| {
                    if (@abs(lg - rg) > 0.75) return false;
                } else ref_gap = lg;
            }
            for (line) |k| if (!near(boxStart(k.box, !is_row), top)) return false;
            if (solveMain(line, is_row, inner_s, inner_main, lay.gap, .start) == null) return false;
            prev_bot = bot;
            last_bot = bot;
        }
        lay.cross_gap = rd2(ref_gap orelse 0);
        cross_content = last_bot - first_top;
        main_content = std.math.inf(f32);
    }

    lay.has_hug_ok = true;
    const hug_main = near(main_content, inner_main);
    const hug_cross = near(cross_content, inner_cross);
    if (is_row) {
        lay.hug_ok_w = hug_main;
        lay.hug_ok_h = hug_cross;
    } else {
        lay.hug_ok_w = hug_cross;
        lay.hug_ok_h = hug_main;
    }
    return true;
}

// ── Paint Order ──

fn paintBandOf(node: *const Node) u2 {
    if (node.style.z_index() > 0) return 2;
    return if (node.style.position == .sticky) 1 else 0;
}

fn sortPaintOrder(children: []*IRNode, keep_flow: bool) void {
    if (children.len < 2) return;
    for (1..children.len) |i| {
        const cur = children[i];
        var j = i;
        while (j > 0 and paintLess(cur, children[j - 1])) : (j -= 1) {
            children[j] = children[j - 1];
        }
        children[j] = cur;
    }
    if (!keep_flow) return;
    for (0..children.len) |i| {
        if (!isFlowPos(children[i].position)) continue;
        var min_idx = i;
        for (i + 1..children.len) |j| {
            if (!isFlowPos(children[j].position)) continue;
            if (children[j].dom_ord < children[min_idx].dom_ord) min_idx = j;
        }
        if (min_idx != i) {
            const tmp = children[i];
            children[i] = children[min_idx];
            children[min_idx] = tmp;
        }
    }
}

fn paintLess(a: *const IRNode, b: *const IRNode) bool {
    if (a.paint_band != b.paint_band) return a.paint_band < b.paint_band;
    if (a.paint_z != b.paint_z) return a.paint_z < b.paint_z;
    return a.dom_ord < b.dom_ord;
}

fn isFlowPos(p: Position) bool {
    return p == .flow or p == .sticky;
}

// ── Style / Geometry / Vector / Input Helpers ──

fn computeEffectiveBg(node: *const Node) Color {
    var bg = node.getBackground();
    if (bg.a == 0) return bg;
    if (node.style.glass_params()) |gp| {
        if (gp.backdrop_blur >= 0.5 and gp.glass_tint != null and gp.glass_intensity > 0.01) {
            const alpha_scale: f32 = if (gp.glass_intensity >= 1.25) 0.18 else if (gp.glass_intensity >= 1.0) 0.24 else 0.32;
            bg.a = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(bg.a)) * alpha_scale, 0.0, 255.0)));
        }
    }
    return bg;
}

fn computeEffectiveBorderColor(node: *const Node, color: Color) Color {
    var res = color;
    if (res.a == 0) return res;
    if (node.style.glass_params()) |gp| {
        if (gp.backdrop_blur >= 0.5 and gp.glass_tint != null and gp.glass_intensity > 0.01) {
            const alpha_scale: f32 = if (gp.glass_intensity >= 1.25) 0.48 else if (gp.glass_intensity >= 1.0) 0.58 else 0.7;
            res.a = @intFromFloat(@round(std.math.clamp(@as(f32, @floatFromInt(res.a)) * alpha_scale, 0.0, 255.0)));
        }
    }
    return res;
}

fn clampCornerRadii(raw: [4]f32, w: f32, h: f32) [4]f32 {
    const tl = @max(0, raw[0]);
    const tr = @max(0, raw[1]);
    const br = @max(0, raw[2]);
    const bl = @max(0, raw[3]);
    if (w <= 0 or h <= 0) return .{ 0, 0, 0, 0 };
    var f: f32 = 1.0;
    if (tl + tr > 0) f = @min(f, w / (tl + tr));
    if (bl + br > 0) f = @min(f, w / (bl + br));
    if (tl + bl > 0) f = @min(f, h / (tl + bl));
    if (tr + br > 0) f = @min(f, h / (tr + br));
    return .{ rd2(tl * f), rd2(tr * f), rd2(br * f), rd2(bl * f) };
}

fn gradientDirectionAngle(dir: core.GradientDirection) f32 {
    return switch (dir) {
        .horizontal => 90,
        .vertical => 180,
        .diagonal => 135,
        .radial => 180,
        .conic => 0,
    };
}

fn blendModeCss(bm: core.BlendMode) []const u8 {
    return switch (bm) {
        .normal => "normal",
        .multiply => "multiply",
        .screen => "screen",
        .overlay => "overlay",
        .darken => "darken",
        .lighten => "lighten",
        .color_dodge => "color-dodge",
        .color_burn => "color-burn",
        .hard_light => "hard-light",
        .soft_light => "soft-light",
        .difference => "difference",
        .exclusion => "exclusion",
    };
}

fn extractTransform(node: *const Node, local: ComputedRect) ?TransformIR {
    const sx = node.style.scale_x();
    const sy = node.style.scale_y();
    const rot = node.style.rotate();
    if (@abs(sx - 1.0) <= 0.0001 and @abs(sy - 1.0) <= 0.0001 and @abs(rot) <= 0.0001) return null;

    const origin = node.style.transform_origin().resolve(local.w, local.h);
    const cos_r = @cos(rot);
    const sin_r = @sin(rot);
    return .{
        .a = rd4(sx * cos_r),
        .b = rd4(sy * sin_r),
        .c = rd4(-sx * sin_r),
        .d = rd4(sy * cos_r),
        .e = 0,
        .f = 0,
        .ox = rd2(origin.x),
        .oy = rd2(origin.y),
        .w = rd2(local.w),
        .h = rd2(local.h),
        .rotate_rad = rot,
    };
}

fn detectScroll(node: *const Node) ?ScrollIR {
    if (!node.style.clipsOverflow()) return null;
    if (node.children.items.len == 0) return null;
    const nr = node.rectFromWorldOrFallback();
    for (node.children.items) |child| {
        if (child.style.position == .absolute) continue;
        const cr = child.rectFromWorldOrFallback();
        const sx = -child.style.translate_x;
        const sy = -child.style.translate_y;
        const overflows = cr.w > nr.w + 1.0 or cr.h > nr.h + 1.0;
        if (@abs(sx) > 0.5 or @abs(sy) > 0.5 or (node.tag == .scroll and overflows)) {
            return .{
                .x = rd2(@max(0, sx)),
                .y = rd2(@max(0, sy)),
                .content_w = rd2(@max(nr.w, cr.w)),
                .content_h = rd2(@max(nr.h, cr.h)),
            };
        }
    }
    return null;
}

fn extractInputMeta(aa: Allocator, node: *const Node) ?InputIR {
    if (input_mod.editStateOf(node)) |edit| {
        return switch (edit) {
            .input => |st| .{
                .input_type = if (st.multiline) "textarea" else @tagName(st.input_type),
                .value = aa.dupe(u8, st.getText()) catch null,
                .placeholder = st.getText().len == 0,
            },
            .textarea => |st| .{
                .input_type = "textarea",
                .value = aa.dupe(u8, st.getText()) catch null,
                .placeholder = st.getText().len == 0,
            },
        };
    }
    if (node.tag == .input) return .{ .input_type = "text" };
    return null;
}

fn contentBoxOf(ir: *const IRNode) Box {
    const pad = ir.content_insets;
    return .{
        .x = rd2(ir.box.x + pad[3]),
        .y = rd2(ir.box.y + pad[0]),
        .w = rd2(@max(0, ir.box.w - pad[1] - pad[3])),
        .h = rd2(@max(0, ir.box.h - pad[0] - pad[2])),
    };
}

fn hasOwnPaint(style: StyleIR) bool {
    return style.fills.len > 0 or style.stroke != null or style.shadows.len > 0 or style.backdrop_blur != null;
}

fn hasOwnBoxVisuals(ir: *const IRNode) bool {
    return hasOwnPaint(ir.style) or
        ir.style.opacity != null or
        ir.style.blend != null or
        ir.has_clip_x or
        ir.has_clip_y or
        ir.transform != null or
        ir.z_index != 0;
}

fn iconRepToVectorIR(aa: Allocator, rep: anytype, tint: Color, local_rect: ComputedRect) !VectorIR {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var pen_shapes: std.ArrayListUnmanaged(PenPathShape) = .empty;
    const color_css = try formatColorCss(aa, tint);
    const color_hex = try formatColorHex(aa, tint);
    const w = if (local_rect.w > 0) local_rect.w else rep.view_width;
    const h = if (local_rect.h > 0) local_rect.h else rep.view_height;

    try out.print(aa, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"{d} {d} {d} {d}\" width=\"{d}\" height=\"{d}\">", .{
        rd2(rep.view_min_x), rd2(rep.view_min_y), rd2(rep.view_width), rd2(rep.view_height), rd2(w), rd2(h),
    });

    for (rep.shapes) |shape| {
        if (shape.contours.len == 0) continue;
        var d_buf: std.ArrayListUnmanaged(u8) = .empty;
        var first_cmd = true;
        for (shape.contours) |contour| {
            if (contour.points.len == 0) continue;
            for (contour.points, 0..) |pt, pi| {
                if (!first_cmd) try d_buf.append(aa, ' ');
                first_cmd = false;
                if (pi == 0) {
                    try d_buf.print(aa, "M{d} {d}", .{ rd2(pt.x), rd2(pt.y) });
                } else {
                    try d_buf.print(aa, "L{d} {d}", .{ rd2(pt.x), rd2(pt.y) });
                }
            }
            if (contour.closed) try d_buf.appendSlice(aa, " Z");
        }
        if (d_buf.items.len == 0) continue;

        try out.print(aa, "<path d=\"{s}\"", .{d_buf.items});
        if (shape.fill) {
            try out.print(aa, " fill=\"{s}\"", .{color_css});
            if (shape.fill_rule == .evenodd) try out.appendSlice(aa, " fill-rule=\"evenodd\"");
        } else {
            try out.appendSlice(aa, " fill=\"none\"");
        }
        if (shape.stroke_width > 0) {
            try out.print(aa, " stroke=\"{s}\" stroke-width=\"{d}\" stroke-linecap=\"round\" stroke-linejoin=\"round\"", .{
                color_css, rd2(shape.stroke_width),
            });
        }
        try out.appendSlice(aa, "/>");

        try pen_shapes.append(aa, .{
            .geometry = d_buf.items,
            .fill_hex = if (shape.fill) color_hex else null,
            .stroke_hex = if (shape.stroke_width > 0) color_hex else null,
            .stroke_width = rd2(shape.stroke_width),
            .fill_rule_evenodd = shape.fill_rule == .evenodd,
            .round_caps = shape.stroke_width > 0,
        });
    }

    try out.appendSlice(aa, "</svg>");
    return .{
        .svg = out.items,
        .view_box = .{ rd2(rep.view_min_x), rd2(rep.view_min_y), rd2(rep.view_width), rd2(rep.view_height) },
        .pen_shapes = pen_shapes.items,
    };
}

fn pathGeometryToVectorIR(
    aa: Allocator,
    fill_geom: ?*const core.PathGeometry,
    stroke_geom: ?*const core.PathGeometry,
    fill_color: Color,
    multi_grad: ?core.MultiGradient,
    stroke_color: Color,
    stroke_width: f32,
    line_join: core.LineJoin,
    local_rect: ComputedRect,
) !VectorIR {
    var out: std.ArrayListUnmanaged(u8) = .empty;
    var pen_shapes: std.ArrayListUnmanaged(PenPathShape) = .empty;
    const w = if (local_rect.w > 0) local_rect.w else if (fill_geom) |g| g.bounds.w else if (stroke_geom) |g| g.bounds.w else 24;
    const h = if (local_rect.h > 0) local_rect.h else if (fill_geom) |g| g.bounds.h else if (stroke_geom) |g| g.bounds.h else 24;

    try out.print(aa, "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {d} {d}\" width=\"{d}\" height=\"{d}\">", .{
        rd2(w), rd2(h), rd2(w), rd2(h),
    });

    const has_grad = multi_grad != null and multi_grad.?.stop_count >= 2;
    if (has_grad) {
        const mg = multi_grad.?;
        const coords = switch (mg.direction) {
            .horizontal => "x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"0%\"",
            .diagonal => "x1=\"0%\" y1=\"0%\" x2=\"100%\" y2=\"100%\"",
            else => "x1=\"0%\" y1=\"0%\" x2=\"0%\" y2=\"100%\"",
        };
        try out.print(aa, "<defs><linearGradient id=\"g0\" {s}>", .{coords});
        for (0..mg.stop_count) |i| {
            const sc = try formatColorCss(aa, mg.stops[i].color);
            try out.print(aa, "<stop offset=\"{d}%\" stop-color=\"{s}\"/>", .{
                rd2(std.math.clamp(mg.stops[i].position, 0, 1) * 100.0), sc,
            });
        }
        try out.appendSlice(aa, "</linearGradient></defs>");
    }

    if (fill_geom) |fg| {
        if (fg.commands.len > 0 and (has_grad or fill_color.a > 0)) {
            var d_buf: std.ArrayListUnmanaged(u8) = .empty;
            try appendPathCommands(aa, &d_buf, fg.commands);
            try out.print(aa, "<path d=\"{s}\"", .{d_buf.items});
            if (has_grad) {
                try out.appendSlice(aa, " fill=\"url(#g0)\"");
            } else {
                const fc = try formatColorCss(aa, fill_color);
                try out.print(aa, " fill=\"{s}\"", .{fc});
            }
            if (fg.fill_rule == .evenodd) try out.appendSlice(aa, " fill-rule=\"evenodd\"");
            try out.appendSlice(aa, "/>");

            const fhex = try formatColorHex(aa, if (has_grad) multi_grad.?.stops[0].color else fill_color);
            try pen_shapes.append(aa, .{
                .geometry = d_buf.items,
                .fill_hex = fhex,
                .fill_rule_evenodd = fg.fill_rule == .evenodd,
            });
        }
    }

    if (stroke_geom) |sg| {
        if (sg.commands.len > 0 and stroke_width > 0 and stroke_color.a > 0) {
            var d_buf: std.ArrayListUnmanaged(u8) = .empty;
            try appendPathCommands(aa, &d_buf, sg.commands);
            const sc = try formatColorCss(aa, stroke_color);
            const shex = try formatColorHex(aa, stroke_color);
            try out.print(aa, "<path d=\"{s}\" fill=\"none\" stroke=\"{s}\" stroke-width=\"{d}\" stroke-linejoin=\"{s}\"/>", .{
                d_buf.items, sc, rd2(stroke_width), @tagName(line_join),
            });
            try pen_shapes.append(aa, .{
                .geometry = d_buf.items,
                .stroke_hex = shex,
                .stroke_width = rd2(stroke_width),
                .round_caps = line_join == .round,
            });
        }
    }

    try out.appendSlice(aa, "</svg>");
    return .{
        .svg = out.items,
        .view_box = .{ 0, 0, rd2(w), rd2(h) },
        .pen_shapes = pen_shapes.items,
    };
}

fn appendPathCommands(aa: Allocator, out: *std.ArrayListUnmanaged(u8), cmds: []const core.PathCommand) !void {
    for (cmds, 0..) |cmd, i| {
        if (i > 0) try out.append(aa, ' ');
        switch (cmd) {
            .move_to => |p| try out.print(aa, "M{d} {d}", .{ rd2(p.x), rd2(p.y) }),
            .line_to => |p| try out.print(aa, "L{d} {d}", .{ rd2(p.x), rd2(p.y) }),
            .quad_to => |q| try out.print(aa, "Q{d} {d} {d} {d}", .{ rd2(q.ctrl.x), rd2(q.ctrl.y), rd2(q.end.x), rd2(q.end.y) }),
            .cubic_to => |c| try out.print(aa, "C{d} {d} {d} {d} {d} {d}", .{
                rd2(c.ctrl1.x), rd2(c.ctrl1.y),
                rd2(c.ctrl2.x), rd2(c.ctrl2.y),
                rd2(c.end.x),   rd2(c.end.y),
            }),
            .close => try out.append(aa, 'Z'),
        }
    }
}

// ── Theme Token Reverse Matching ──

fn matchColorToken(c: Color, tokens: *const core.theme.ThemeTokens) ?[]const u8 {
    const ColorTok = core.theme.Token(.color);
    inline for (reflection.fields(ColorTok)) |f| {
        const tok_val = core.theme.resolve(.color, @field(ColorTok, f.name), tokens);
        if (Color.eql(tok_val, c)) return "color." ++ f.name;
    }
    return null;
}

fn matchRadiusToken(val: f32, tokens: *const core.theme.ThemeTokens) ?[]const u8 {
    const Tok = core.theme.Token(.radius);
    inline for (reflection.fields(Tok)) |f| {
        const tok_val = core.theme.resolve(.radius, @field(Tok, f.name), tokens);
        if (@abs(tok_val - val) <= 0.05) return "radius." ++ f.name;
    }
    return null;
}

fn matchFontSizeToken(val: f32, tokens: *const core.theme.ThemeTokens) ?[]const u8 {
    const Tok = core.theme.Token(.font_size);
    inline for (reflection.fields(Tok)) |f| {
        const tok_val = core.theme.resolve(.font_size, @field(Tok, f.name), tokens);
        if (@abs(tok_val - val) <= 0.05) return "font_size." ++ f.name;
    }
    return null;
}

fn matchSpaceToken(val: f32, tokens: *const core.theme.ThemeTokens) ?[]const u8 {
    const Tok = core.theme.Token(.space);
    inline for (reflection.fields(Tok)) |f| {
        const tok_val = core.theme.resolve(.space, @field(Tok, f.name), tokens);
        if (@abs(tok_val - val) <= 0.05) return "space." ++ f.name;
    }
    return null;
}

// ── Formatting & Math Helpers ──

fn formatColorCss(aa: Allocator, c: Color) ![]const u8 {
    if (c.a == 255) return try std.fmt.allocPrint(aa, "#{X:0>2}{X:0>2}{X:0>2}", .{ c.r, c.g, c.b });
    const alpha = rd3(@as(f32, @floatFromInt(c.a)) / 255.0);
    return try std.fmt.allocPrint(aa, "rgba({d}, {d}, {d}, {d})", .{ c.r, c.g, c.b, alpha });
}

fn formatColorHex(aa: Allocator, c: Color) ![]const u8 {
    if (c.a == 255) return try std.fmt.allocPrint(aa, "#{X:0>2}{X:0>2}{X:0>2}", .{ c.r, c.g, c.b });
    return try std.fmt.allocPrint(aa, "#{X:0>2}{X:0>2}{X:0>2}{X:0>2}", .{ c.r, c.g, c.b, c.a });
}

fn truncateTextName(aa: Allocator, content: []const u8) ![]const u8 {
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    var prev_space = false;
    var chars: usize = 0;
    var it = std.unicode.Utf8Iterator{ .bytes = content, .i = 0 };
    while (it.nextCodepointSlice()) |cp_slice| {
        if (chars >= 40) break;
        const is_ws = cp_slice.len == 1 and (cp_slice[0] == ' ' or cp_slice[0] == '\n' or cp_slice[0] == '\r' or cp_slice[0] == '\t');
        if (is_ws) {
            if (!prev_space and buf.items.len > 0) {
                try buf.append(aa, ' ');
                chars += 1;
            }
            prev_space = true;
        } else {
            try buf.appendSlice(aa, cp_slice);
            chars += 1;
            prev_space = false;
        }
    }
    while (buf.items.len > 0 and buf.items[buf.items.len - 1] == ' ') buf.items.len -= 1;
    if (buf.items.len == 0) return "Text";
    return buf.items;
}

pub fn utf8ByteOffsetToUtf16(s: []const u8, byte_offset: usize) u32 {
    const limit = @min(byte_offset, s.len);
    var i: usize = 0;
    var u16_pos: u32 = 0;
    while (i < limit) {
        const len = std.unicode.utf8ByteSequenceLength(s[i]) catch {
            i += 1;
            u16_pos += 1;
            continue;
        };
        if (i + len > s.len) {
            u16_pos += 1;
            break;
        }
        const cp = std.unicode.utf8Decode(s[i .. i + len]) catch {
            i += 1;
            u16_pos += 1;
            continue;
        };
        u16_pos += if (cp > 0xFFFF) 2 else 1;
        i += len;
    }
    return u16_pos;
}

fn effectiveMin(sizing: core.Sizing, style_min: f32) f32 {
    const from_sizing: f32 = switch (sizing) {
        .grow => |mm| mm.min,
        .fit => |mm| mm.min,
        else => -1,
    };
    return @max(from_sizing, style_min);
}

fn effectiveMax(sizing: core.Sizing, style_max: f32) f32 {
    const from_sizing: f32 = switch (sizing) {
        .grow => |mm| mm.max,
        .fit => |mm| mm.max,
        else => std.math.inf(f32),
    };
    return @min(from_sizing, style_max);
}

fn mapJustify(j: core.JustifyContent) Justify {
    return switch (j) {
        .start => .start,
        .center => .center,
        .end => .end,
        .space_between => .space_between,
        .space_around => .space_around,
        .space_evenly => .space_evenly,
    };
}

fn isSpaceJustify(j: Justify) bool {
    return j == .space_between or j == .space_around or j == .space_evenly;
}

fn mapAlign(a: core.AlignItems) Align {
    return switch (a) {
        .start => .start,
        .center => .center,
        .end => .end,
        .stretch => .stretch,
        .baseline, .first_baseline => .baseline,
    };
}

inline fn boxStart(b: Box, is_row: bool) f32 {
    return if (is_row) b.x else b.y;
}
inline fn boxSize(b: Box, is_row: bool) f32 {
    return if (is_row) b.w else b.h;
}
inline fn near(a: f32, b: f32) bool {
    return @abs(a - b) <= SOLVE_TOL;
}
inline fn rd2(v: f32) f32 {
    if (!std.math.isFinite(v)) return 0;
    const r = @round(v * 100.0) / 100.0;
    return if (r == 0) 0 else r;
}
inline fn rd3(v: f32) f32 {
    if (!std.math.isFinite(v)) return 0;
    const r = @round(v * 1000.0) / 1000.0;
    return if (r == 0) 0 else r;
}
inline fn rd4(v: f32) f32 {
    if (!std.math.isFinite(v)) return 0;
    const r = @round(v * 10000.0) / 10000.0;
    return if (r == 0) 0 else r;
}

// ── `.pen` v2.25 JSON Emission ──

fn canUsePenFlexLayout(node: *const IRNode) bool {
    const lay = node.layout orelse return false;
    if (lay.mode == .none) return false;
    if (lay.wrap or lay.reverse or lay.justify == .space_evenly) return false;
    // `.pen` does not support margin; if any flow child needs non-zero margin, use layout:"none"
    // with exact relative x/y for 100% pixel fidelity.
    for (node.children.items) |c| {
        if (c.position == .absolute) continue;
        if (c.margin[0] != 0 or c.margin[1] != 0 or c.margin[2] != 0 or c.margin[3] != 0) return false;
    }
    return true;
}

fn hasFlowTail(node: *const IRNode) bool {
    for (node.children.items) |c| {
        if (c.position != .absolute and c.tail > 0) return true;
    }
    return false;
}

fn writePenFills(jw: *DynJsonWriter, fills: []const FillIR) Allocator.Error!void {
    if (fills.len == 0) return;
    try jw.key("fill");
    if (fills.len == 1) {
        try writePenSingleFill(jw, fills[0]);
    } else {
        try jw.beginArray();
        for (fills) |f| try writePenSingleFill(jw, f);
        try jw.endArray();
    }
}

fn writePenSingleFill(jw: *DynJsonWriter, fill: FillIR) Allocator.Error!void {
    switch (fill) {
        .solid => |cv| try jw.stringValue(cv.hex),
        .gradient => |g| {
            try jw.beginObject();
            try jw.key("type");
            try jw.stringValue("gradient");
            try jw.key("gradientType");
            try jw.stringValue(switch (g.kind) {
                .linear => "linear",
                .radial => "radial",
                .conic => "angular",
            });
            // CSS deg CW from up -> .pen deg CCW from up
            const pen_rot = @mod(360.0 - g.angle, 360.0);
            if (@abs(pen_rot) > 0.01) {
                try jw.key("rotation");
                try jw.numValue(rd2(pen_rot));
            }
            if (g.center) |c| {
                try jw.key("center");
                try jw.beginObject();
                try jw.key("x");
                try jw.numValue(c[0]);
                try jw.key("y");
                try jw.numValue(c[1]);
                try jw.endObject();
            }
            if (g.radius) |r| {
                try jw.key("size");
                try jw.beginObject();
                try jw.key("width");
                try jw.numValue(rd3(r[0] * 2.0));
                try jw.key("height");
                try jw.numValue(rd3(r[1] * 2.0));
                try jw.endObject();
            }
            try jw.key("colors");
            try jw.beginArray();
            for (g.stops) |s| {
                try jw.beginObject();
                try jw.key("color");
                try jw.stringValue(s.color.hex);
                try jw.key("position");
                try jw.numValue(s.position);
                try jw.endObject();
            }
            try jw.endArray();
            try jw.endObject();
        },
    }
}

fn writePenStroke(jw: *DynJsonWriter, stroke: StrokeIR) Allocator.Error!void {
    try jw.key("stroke");
    try jw.stringValue(stroke.color.hex);
    try jw.key("strokeWidth");
    const w = stroke.widths;
    if (w[0] == w[1] and w[0] == w[2] and w[0] == w[3]) {
        try jw.numValue(w[0]);
    } else {
        try jw.beginObject();
        if (w[0] > 0) {
            try jw.key("top");
            try jw.numValue(w[0]);
        }
        if (w[1] > 0) {
            try jw.key("right");
            try jw.numValue(w[1]);
        }
        if (w[2] > 0) {
            try jw.key("bottom");
            try jw.numValue(w[2]);
        }
        if (w[3] > 0) {
            try jw.key("left");
            try jw.numValue(w[3]);
        }
        try jw.endObject();
    }
    try jw.key("strokeAlignment");
    try jw.stringValue("inner");
}

fn writePenEffects(jw: *DynJsonWriter, style: StyleIR) Allocator.Error!void {
    const count = style.shadows.len + @as(usize, if (style.backdrop_blur != null) 1 else 0);
    if (count == 0) return;
    try jw.key("effect");
    try jw.beginArray();
    for (style.shadows) |sh| {
        try jw.beginObject();
        try jw.key("type");
        try jw.stringValue("shadow");
        try jw.key("shadowType");
        try jw.stringValue(if (sh.inset) "inner" else "outer");
        try jw.key("offset");
        try jw.beginObject();
        try jw.key("x");
        try jw.numValue(sh.x);
        try jw.key("y");
        try jw.numValue(sh.y);
        try jw.endObject();
        try jw.key("blur");
        try jw.numValue(sh.blur);
        try jw.key("color");
        try jw.stringValue(sh.color.hex);
        try jw.endObject();
    }
    if (style.backdrop_blur) |bb| {
        try jw.beginObject();
        try jw.key("type");
        try jw.stringValue("background_blur");
        try jw.key("radius");
        try jw.numValue(bb);
        try jw.endObject();
    }
    try jw.endArray();
}

fn writePenCornerRadius(jw: *DynJsonWriter, rad: [4]NumVal) Allocator.Error!void {
    const a = rad[0].value;
    const b = rad[1].value;
    const c = rad[2].value;
    const d = rad[3].value;
    if (a == 0 and b == 0 and c == 0 and d == 0) return;
    try jw.key("cornerRadius");
    if (a == b and a == c and a == d) {
        try jw.numValue(a);
    } else {
        try jw.beginArray();
        try jw.numValue(a);
        try jw.numValue(b);
        try jw.numValue(c);
        try jw.numValue(d);
        try jw.endArray();
    }
}

fn writePenPosition(
    jw: *DynJsonWriter,
    node: *const IRNode,
    parent: ?*const IRNode,
    parent_uses_flex: bool,
    is_top_level: bool,
) Allocator.Error!void {
    const is_abs_in_flex = parent_uses_flex and node.position == .absolute;
    if (is_top_level) {
        try jw.key("x");
        try jw.intValue(0);
        try jw.key("y");
        try jw.intValue(0);
    } else if (!parent_uses_flex or is_abs_in_flex) {
        if (is_abs_in_flex) {
            try jw.key("layoutPosition");
            try jw.stringValue("absolute");
        }
        const px = if (parent) |p| p.box.x else 0;
        const py = if (parent) |p| p.box.y else 0;
        try jw.key("x");
        try jw.numValue(rd2(node.box.x - px));
        try jw.key("y");
        try jw.numValue(rd2(node.box.y - py));
    }
}

/// Axes on which a written `.pen` frame sizes to its content (`fit_content`). A child must not
/// `fill_container` such an axis: pen.dev reads parent-fits-child / child-fills-parent as a cycle
/// and collapses both, so on that axis the child is written with its laid-out size instead.
/// (Zenit resolves the same tree because a hug parent takes the size of its other children.)
const PenFit = struct { w: bool = false, h: bool = false };

/// `.pen` text has no layout, so `fit_content` is invalid on it; its box comes from
/// `textGrowth`: `auto` derives both axes from the content, `fixed-width` takes only a width,
/// `fixed-width-height` takes both.
fn writePenTextPlacementAndSize(
    jw: *DynJsonWriter,
    node: *const IRNode,
    parent: ?*const IRNode,
    parent_uses_flex: bool,
    parent_fit: PenFit,
    is_top_level: bool,
    growth: []const u8,
) Allocator.Error!void {
    try writePenPosition(jw, node, parent, parent_uses_flex, is_top_level);
    if (std.mem.eql(u8, growth, "auto")) return;
    const in_flow_flex = parent_uses_flex and node.position != .absolute;
    try jw.key("width");
    if (in_flow_flex and node.sizing.w == .fill and !parent_fit.w) {
        try jw.stringValue("fill_container");
    } else {
        try jw.numValue(node.box.w);
    }
    if (!std.mem.eql(u8, growth, "fixed-width-height")) return;
    try jw.key("height");
    if (in_flow_flex and node.sizing.h == .fill and !parent_fit.h) {
        try jw.stringValue("fill_container");
    } else {
        try jw.numValue(node.box.h);
    }
}

/// `.pen` strokes are in node pixels while path geometry lives in `viewBox` units (lucide icons:
/// a 24-unit box drawn at 14–20 px), so the IR's viewBox-space width is scaled to the box.
fn penStrokeWidth(node: *const IRNode, view_box: [4]f32, stroke_width: f32) f32 {
    if (view_box[2] <= 0 or view_box[3] <= 0) return stroke_width;
    const sx = node.box.w / view_box[2];
    const sy = node.box.h / view_box[3];
    return rd2(stroke_width * @sqrt(sx * sy));
}

fn writePenPlacementAndSize(
    jw: *DynJsonWriter,
    node: *const IRNode,
    parent: ?*const IRNode,
    parent_uses_flex: bool,
    parent_fit: PenFit,
    is_top_level: bool,
    self_uses_flex: bool,
) Allocator.Error!PenFit {
    const is_abs_in_flex = parent_uses_flex and node.position == .absolute;
    try writePenPosition(jw, node, parent, parent_uses_flex, is_top_level);

    const in_flow_flex = parent_uses_flex and !is_abs_in_flex;
    const self_has_tail = self_uses_flex and hasFlowTail(node);
    const self_is_row = if (node.layout) |l| l.mode == .row else false;
    var fit: PenFit = .{};
    // Width
    try jw.key("width");
    if (in_flow_flex and node.sizing.w == .fill and !parent_fit.w) {
        try jw.stringValue("fill_container");
    } else if (in_flow_flex and node.sizing.w == .hug and (self_uses_flex or node.kind == .text) and !(self_has_tail and self_is_row)) {
        try jw.stringValue("fit_content");
        fit.w = true;
    } else {
        try jw.numValue(node.box.w);
    }

    // Height
    try jw.key("height");
    if (in_flow_flex and node.sizing.h == .fill and !parent_fit.h) {
        try jw.stringValue("fill_container");
    } else if (in_flow_flex and node.sizing.h == .hug and (self_uses_flex or node.kind == .text) and !(self_has_tail and !self_is_row)) {
        try jw.stringValue("fit_content");
        fit.h = true;
    } else {
        try jw.numValue(node.box.h);
    }
    return fit;
}

fn writePenNode(
    jw: *DynJsonWriter,
    node: *const IRNode,
    parent: ?*const IRNode,
    parent_uses_flex: bool,
    parent_fit: PenFit,
    is_top_level: bool,
) Allocator.Error!void {
    // Text node -> `.pen` Text
    if (node.kind == .text) {
        const t = node.text.?;
        try jw.beginObject();
        try jw.key("id");
        try jw.stringValue(node.pen_id);
        try jw.key("type");
        try jw.stringValue("text");
        try jw.key("name");
        try jw.stringValue(node.name);
        const growth: []const u8 = if (t.truncate_lines != null)
            "fixed-width-height"
        else if (t.lines > 1 or node.sizing.w == .fill or node.sizing.w == .fixed)
            "fixed-width"
        else
            "auto";
        try writePenTextPlacementAndSize(jw, node, parent, parent_uses_flex, parent_fit, is_top_level, growth);
        try jw.key("content");
        try jw.stringValue(t.content);
        try jw.key("fill");
        try jw.stringValue(t.color.hex);
        try jw.key("fontFamily");
        try jw.stringValue(t.font_family);
        try jw.key("fontSize");
        try jw.numValue(t.font_size.value);
        if (t.font_weight != 400) {
            var wbuf: [12]u8 = undefined;
            const wstr = std.fmt.bufPrint(&wbuf, "{d}", .{t.font_weight}) catch "400";
            try jw.key("fontWeight");
            try jw.stringValue(wstr);
        }
        if (t.font_italic) {
            try jw.key("fontStyle");
            try jw.stringValue("italic");
        }
        try jw.key("lineHeight");
        try jw.numValue(t.line_height_mult);
        if (!std.mem.eql(u8, t.align_str, "left")) {
            try jw.key("textAlign");
            try jw.stringValue(t.align_str);
        }
        if (std.mem.eql(u8, t.decoration, "line-through")) {
            try jw.key("strikethrough");
            try jw.boolValue(true);
        } else if (std.mem.eql(u8, t.decoration, "underline")) {
            try jw.key("underline");
            try jw.boolValue(true);
        }
        try jw.key("textGrowth");
        try jw.stringValue(growth);
        if (node.style.opacity) |op| {
            try jw.key("opacity");
            try jw.numValue(op);
        }
        try jw.endObject();
        return;
    }

    // Vector node -> single `.pen` Path or Frame containing Paths
    if (node.kind == .vector) {
        const v = node.vector.?;
        if (v.pen_shapes.len == 1) {
            const sh = v.pen_shapes[0];
            try jw.beginObject();
            try jw.key("id");
            try jw.stringValue(node.pen_id);
            try jw.key("type");
            try jw.stringValue("path");
            try jw.key("name");
            try jw.stringValue(node.name);
            _ = try writePenPlacementAndSize(jw, node, parent, parent_uses_flex, parent_fit, is_top_level, false);
            try jw.key("geometry");
            try jw.stringValue(sh.geometry);
            try jw.key("viewBox");
            try jw.beginArray();
            for (v.view_box) |vb| try jw.numValue(vb);
            try jw.endArray();
            if (sh.fill_rule_evenodd) {
                try jw.key("fillRule");
                try jw.stringValue("evenodd");
            }
            if (sh.fill_hex) |fh| {
                try jw.key("fill");
                try jw.stringValue(fh);
            }
            if (sh.stroke_hex) |shx| {
                try jw.key("stroke");
                try jw.stringValue(shx);
                try jw.key("strokeWidth");
                try jw.numValue(penStrokeWidth(node, v.view_box, sh.stroke_width));
                if (sh.round_caps) {
                    try jw.key("strokeLinecap");
                    try jw.stringValue("round");
                    try jw.key("strokeLinejoin");
                    try jw.stringValue("round");
                }
            }
            if (node.style.opacity) |op| {
                try jw.key("opacity");
                try jw.numValue(op);
            }
            try jw.endObject();
            return;
        }
        try jw.beginObject();
        try jw.key("id");
        try jw.stringValue(node.pen_id);
        try jw.key("type");
        try jw.stringValue("frame");
        try jw.key("name");
        try jw.stringValue(node.name);
        _ = try writePenPlacementAndSize(jw, node, parent, parent_uses_flex, parent_fit, is_top_level, false);
        try jw.key("layout");
        try jw.stringValue("none");
        if (node.style.opacity) |op| {
            try jw.key("opacity");
            try jw.numValue(op);
        }
        try jw.key("children");
        try jw.beginArray();
        for (v.pen_shapes, 0..) |sh, idx| {
            var id_buf: [64]u8 = undefined;
            const child_id = std.fmt.bufPrint(&id_buf, "{s}-p{d}", .{ node.pen_id, idx }) catch node.pen_id;
            try jw.beginObject();
            try jw.key("id");
            try jw.stringValue(child_id);
            try jw.key("type");
            try jw.stringValue("path");
            try jw.key("name");
            try jw.stringValue("Path");
            try jw.key("x");
            try jw.intValue(0);
            try jw.key("y");
            try jw.intValue(0);
            try jw.key("width");
            try jw.numValue(node.box.w);
            try jw.key("height");
            try jw.numValue(node.box.h);
            try jw.key("geometry");
            try jw.stringValue(sh.geometry);
            try jw.key("viewBox");
            try jw.beginArray();
            for (v.view_box) |vb| try jw.numValue(vb);
            try jw.endArray();
            if (sh.fill_rule_evenodd) {
                try jw.key("fillRule");
                try jw.stringValue("evenodd");
            }
            if (sh.fill_hex) |fh| {
                try jw.key("fill");
                try jw.stringValue(fh);
            }
            if (sh.stroke_hex) |shx| {
                try jw.key("stroke");
                try jw.stringValue(shx);
                try jw.key("strokeWidth");
                try jw.numValue(penStrokeWidth(node, v.view_box, sh.stroke_width));
                if (sh.round_caps) {
                    try jw.key("strokeLinecap");
                    try jw.stringValue("round");
                    try jw.key("strokeLinejoin");
                    try jw.stringValue("round");
                }
            }
            try jw.endObject();
        }
        try jw.endArray();
        try jw.endObject();
        return;
    }

    // Leaf ellipse -> `.pen` Ellipse
    if (node.is_ellipse and node.children.items.len == 0 and !is_top_level) {
        try jw.beginObject();
        try jw.key("id");
        try jw.stringValue(node.pen_id);
        try jw.key("type");
        try jw.stringValue("ellipse");
        try jw.key("name");
        try jw.stringValue(node.name);
        _ = try writePenPlacementAndSize(jw, node, parent, parent_uses_flex, parent_fit, false, false);
        try writePenFills(jw, node.style.fills);
        if (node.style.stroke) |st| try writePenStroke(jw, st);
        try writePenEffects(jw, node.style);
        if (node.style.opacity) |op| {
            try jw.key("opacity");
            try jw.numValue(op);
        }
        try jw.endObject();
        return;
    }

    // Container / Frame / Image / Input -> `.pen` Frame
    const use_flex = canUsePenFlexLayout(node);
    try jw.beginObject();
    try jw.key("id");
    try jw.stringValue(node.pen_id);
    try jw.key("type");
    try jw.stringValue("frame");
    try jw.key("name");
    try jw.stringValue(node.name);
    const self_fit = try writePenPlacementAndSize(jw, node, parent, parent_uses_flex, parent_fit, is_top_level, use_flex);

    if (use_flex) {
        const lay = node.layout.?;
        try jw.key("layout");
        try jw.stringValue(if (lay.mode == .row) "horizontal" else "vertical");
        if (lay.gap > 0) {
            try jw.key("gap");
            try jw.numValue(lay.gap);
        }
        if (node.style.stroke != null) {
            try jw.key("layoutIncludeStroke");
            try jw.boolValue(true);
        }
        const p = lay.padding;
        if (p[0] > 0 or p[1] > 0 or p[2] > 0 or p[3] > 0) {
            try jw.key("padding");
            if (p[0] == p[1] and p[0] == p[2] and p[0] == p[3]) {
                try jw.numValue(p[0]);
            } else if (p[0] == p[2] and p[1] == p[3]) {
                try jw.beginArray();
                try jw.numValue(p[0]);
                try jw.numValue(p[1]);
                try jw.endArray();
            } else {
                try jw.beginArray();
                for (p) |v| try jw.numValue(v);
                try jw.endArray();
            }
        }
        if (lay.justify != .start) {
            try jw.key("justifyContent");
            try jw.stringValue(lay.justify.asPenStr());
        }
        if (lay.align_items == .center or lay.align_items == .end) {
            try jw.key("alignItems");
            try jw.stringValue(lay.align_items.asStr());
        }
    } else if (node.children.items.len > 0 or is_top_level) {
        try jw.key("layout");
        try jw.stringValue("none");
    }

    if (is_top_level or node.has_clip_x or node.has_clip_y) {
        try jw.key("clip");
        try jw.boolValue(true);
    }

    try writePenFills(jw, node.style.fills);
    if (node.style.stroke) |st| try writePenStroke(jw, st);
    if (node.style.radius) |rad| try writePenCornerRadius(jw, rad);
    try writePenEffects(jw, node.style);
    if (node.style.opacity) |op| {
        try jw.key("opacity");
        try jw.numValue(op);
    }
    if (node.transform) |xf| {
        if (@abs(xf.rotate_rad) > 0.0001) {
            const deg_ccw = rd2(-xf.rotate_rad * 180.0 / std.math.pi);
            try jw.key("rotation");
            try jw.numValue(deg_ccw);
        }
    }

    if (node.children.items.len > 0) {
        try jw.key("children");
        try jw.beginArray();
        for (node.children.items) |child| {
            try writePenNode(jw, child, node, use_flex, self_fit, false);
        }
        try jw.endArray();
    }

    try jw.endObject();
}

// ── `ui-tree/v1` JSON Emission ──

fn writeColorVal(jw: *DynJsonWriter, cv: ColorVal) !void {
    try jw.beginObject();
    try jw.key("value");
    try jw.stringValue(cv.css);
    if (cv.token) |tok| {
        try jw.key("token");
        try jw.stringValue(tok);
        try jw.key("confidence");
        try jw.stringValue("matched");
    }
    try jw.endObject();
}

fn writeNumVal(jw: *DynJsonWriter, nv: NumVal) !void {
    try jw.beginObject();
    try jw.key("value");
    try jw.numValue(nv.value);
    if (nv.token) |tok| {
        try jw.key("token");
        try jw.stringValue(tok);
        try jw.key("confidence");
        try jw.stringValue("matched");
    }
    try jw.endObject();
}

fn writeNodeJson(jw: *DynJsonWriter, node: *const IRNode) Allocator.Error!void {
    try jw.beginObject();
    try jw.key("id");
    try jw.stringValue(node.id);
    try jw.key("kind");
    try jw.stringValue(@tagName(node.kind));
    try jw.key("name");
    try jw.stringValue(node.name);

    try jw.key("source");
    try jw.beginObject();
    try jw.key("tag");
    try jw.stringValue(node.source.tag);
    if (node.source.test_id) |tid| {
        try jw.key("testid");
        try jw.stringValue(tid);
    }
    if (node.source.component) |comp| {
        try jw.key("component");
        try jw.stringValue(comp);
    }
    if (node.source.role) |role| {
        try jw.key("role");
        try jw.stringValue(role);
    }
    try jw.key("srcId");
    try jw.intValue(node.source.src_id);
    try jw.endObject();

    try jw.key("box");
    try jw.beginObject();
    try jw.key("x");
    try jw.numValue(node.box.x);
    try jw.key("y");
    try jw.numValue(node.box.y);
    try jw.key("w");
    try jw.numValue(node.box.w);
    try jw.key("h");
    try jw.numValue(node.box.h);
    try jw.endObject();

    if (node.layout) |lay| {
        try jw.key("layout");
        try jw.beginObject();
        try jw.key("mode");
        try jw.stringValue(@tagName(lay.mode));
        if (lay.mode != .none) {
            try jw.key("gap");
            try jw.numValue(lay.gap);
            try jw.key("crossGap");
            try jw.numValue(lay.cross_gap);
            try jw.key("padding");
            try jw.beginArray();
            for (lay.padding) |p| try jw.numValue(p);
            try jw.endArray();
            try jw.key("justify");
            try jw.stringValue(lay.justify.asStr());
            try jw.key("align");
            try jw.stringValue(lay.align_items.asStr());
            try jw.key("wrap");
            try jw.boolValue(lay.wrap);
            try jw.key("reverse");
            try jw.boolValue(lay.reverse);
        }
        try jw.key("clip");
        try jw.beginObject();
        try jw.key("x");
        try jw.boolValue(lay.clip_x);
        try jw.key("y");
        try jw.boolValue(lay.clip_y);
        try jw.endObject();
        if (lay.scroll) |sc| {
            try jw.key("scroll");
            try jw.beginObject();
            try jw.key("x");
            try jw.numValue(sc.x);
            try jw.key("y");
            try jw.numValue(sc.y);
            try jw.key("contentW");
            try jw.numValue(sc.content_w);
            try jw.key("contentH");
            try jw.numValue(sc.content_h);
            try jw.endObject();
        }
        if (lay.has_hug_ok) {
            try jw.key("hugOk");
            try jw.beginObject();
            try jw.key("w");
            try jw.boolValue(lay.hug_ok_w);
            try jw.key("h");
            try jw.boolValue(lay.hug_ok_h);
            try jw.endObject();
        }
        const has_pad_tok = lay.padding_tokens[0] != null or lay.padding_tokens[1] != null or
            lay.padding_tokens[2] != null or lay.padding_tokens[3] != null;
        if (lay.mode != .none and (lay.gap_token != null or has_pad_tok)) {
            try jw.key("tokens");
            try jw.beginObject();
            if (lay.gap_token) |gt| {
                try jw.key("gap");
                try jw.beginObject();
                try jw.key("token");
                try jw.stringValue(gt);
                try jw.key("confidence");
                try jw.stringValue("matched");
                try jw.endObject();
            }
            if (has_pad_tok) {
                try jw.key("padding");
                try jw.beginArray();
                for (lay.padding_tokens) |pt| {
                    if (pt) |tok| {
                        try jw.beginObject();
                        try jw.key("token");
                        try jw.stringValue(tok);
                        try jw.key("confidence");
                        try jw.stringValue("matched");
                        try jw.endObject();
                    } else try jw.nullValue();
                }
                try jw.endArray();
            }
            try jw.endObject();
        }
        try jw.endObject();
    }

    try jw.key("sizing");
    try jw.beginObject();
    try jw.key("w");
    try jw.stringValue(@tagName(node.sizing.w));
    try jw.key("h");
    try jw.stringValue(@tagName(node.sizing.h));
    if (node.sizing.min_w != null or node.sizing.min_h != null) {
        try jw.key("min");
        try jw.beginObject();
        if (node.sizing.min_w) |v| {
            try jw.key("w");
            try jw.numValue(v);
        }
        if (node.sizing.min_h) |v| {
            try jw.key("h");
            try jw.numValue(v);
        }
        try jw.endObject();
    }
    if (node.sizing.max_w != null or node.sizing.max_h != null) {
        try jw.key("max");
        try jw.beginObject();
        if (node.sizing.max_w) |v| {
            try jw.key("w");
            try jw.numValue(v);
        }
        if (node.sizing.max_h) |v| {
            try jw.key("h");
            try jw.numValue(v);
        }
        try jw.endObject();
    }
    try jw.endObject();

    try jw.key("position");
    try jw.stringValue(@tagName(node.position));
    if (node.grow) {
        try jw.key("grow");
        try jw.intValue(1);
    }
    if (node.margin[0] != 0 or node.margin[1] != 0 or node.margin[2] != 0 or node.margin[3] != 0) {
        try jw.key("margin");
        try jw.beginArray();
        for (node.margin) |m| try jw.numValue(m);
        try jw.endArray();
    }
    if (node.tail > 0) {
        try jw.key("tail");
        try jw.numValue(node.tail);
    }
    if (node.z_index != 0) {
        try jw.key("z");
        try jw.intValue(node.z_index);
    }

    if (node.transform) |xf| {
        try jw.key("transform");
        try jw.beginObject();
        try jw.key("a");
        try jw.numValue(xf.a);
        try jw.key("b");
        try jw.numValue(xf.b);
        try jw.key("c");
        try jw.numValue(xf.c);
        try jw.key("d");
        try jw.numValue(xf.d);
        try jw.key("e");
        try jw.numValue(xf.e);
        try jw.key("f");
        try jw.numValue(xf.f);
        try jw.key("ox");
        try jw.numValue(xf.ox);
        try jw.key("oy");
        try jw.numValue(xf.oy);
        try jw.key("w");
        try jw.numValue(xf.w);
        try jw.key("h");
        try jw.numValue(xf.h);
        try jw.endObject();
    }

    if (node.kind != .text and node.kind != .vector or hasOwnPaint(node.style) or node.style.opacity != null or node.style.blend != null) {
        try jw.key("style");
        try jw.beginObject();
        try jw.key("fills");
        try jw.beginArray();
        for (node.style.fills) |fill| {
            try jw.beginObject();
            switch (fill) {
                .solid => |cv| {
                    try jw.key("type");
                    try jw.stringValue("solid");
                    try jw.key("color");
                    try writeColorVal(jw, cv);
                },
                .gradient => |g| {
                    try jw.key("type");
                    try jw.stringValue("gradient");
                    try jw.key("gradient");
                    try jw.beginObject();
                    try jw.key("type");
                    try jw.stringValue(@tagName(g.kind));
                    try jw.key("angle");
                    try jw.numValue(g.angle);
                    if (g.center) |c| {
                        try jw.key("center");
                        try jw.beginArray();
                        try jw.numValue(c[0]);
                        try jw.numValue(c[1]);
                        try jw.endArray();
                    }
                    if (g.radius) |r| {
                        try jw.key("radius");
                        try jw.beginArray();
                        try jw.numValue(r[0]);
                        try jw.numValue(r[1]);
                        try jw.endArray();
                    }
                    try jw.key("stops");
                    try jw.beginArray();
                    for (g.stops) |st| {
                        try jw.beginObject();
                        try jw.key("position");
                        try jw.numValue(st.position);
                        try jw.key("color");
                        try writeColorVal(jw, st.color);
                        try jw.endObject();
                    }
                    try jw.endArray();
                    try jw.endObject();
                },
            }
            try jw.endObject();
        }
        try jw.endArray();

        if (node.style.stroke) |st| {
            try jw.key("stroke");
            try jw.beginObject();
            try jw.key("color");
            try writeColorVal(jw, st.color);
            try jw.key("widths");
            try jw.beginArray();
            for (st.widths) |w| try jw.numValue(w);
            try jw.endArray();
            try jw.key("dash");
            try jw.nullValue();
            if (st.side_colors) |sc| {
                try jw.key("sideColors");
                try jw.beginArray();
                for (sc) |c| try writeColorVal(jw, c);
                try jw.endArray();
            }
            try jw.endObject();
        }

        if (node.style.radius) |rad| {
            try jw.key("radius");
            try jw.beginArray();
            for (rad) |r| try writeNumVal(jw, r);
            try jw.endArray();
        }

        if (node.style.shadows.len > 0) {
            try jw.key("shadows");
            try jw.beginArray();
            for (node.style.shadows) |sh| {
                try jw.beginObject();
                try jw.key("x");
                try jw.numValue(sh.x);
                try jw.key("y");
                try jw.numValue(sh.y);
                try jw.key("blur");
                try jw.numValue(sh.blur);
                try jw.key("spread");
                try jw.numValue(sh.spread);
                try jw.key("color");
                try writeColorVal(jw, sh.color);
                try jw.key("inset");
                try jw.boolValue(sh.inset);
                try jw.endObject();
            }
            try jw.endArray();
        }

        if (node.style.opacity) |op| {
            try jw.key("opacity");
            try jw.numValue(op);
        }
        if (node.style.backdrop_blur) |bb| {
            try jw.key("backdropBlur");
            try jw.numValue(bb);
        }
        if (node.style.blend) |bl| {
            try jw.key("blend");
            try jw.stringValue(bl);
        }
        try jw.endObject();
    }

    if (node.text) |t| {
        try jw.key("text");
        try jw.beginObject();
        try jw.key("content");
        try jw.stringValue(t.content);
        try jw.key("style");
        try jw.beginObject();
        try jw.key("font");
        try jw.beginObject();
        try jw.key("family");
        try jw.stringValue(t.font_family);
        try jw.key("weight");
        try jw.intValue(t.font_weight);
        try jw.key("italic");
        try jw.boolValue(t.font_italic);
        try jw.endObject();
        try jw.key("size");
        try writeNumVal(jw, t.font_size);
        try jw.key("lineHeight");
        try jw.numValue(t.line_height);
        try jw.key("letterSpacing");
        try jw.numValue(t.letter_spacing);
        try jw.key("color");
        try writeColorVal(jw, t.color);
        try jw.key("decoration");
        try jw.stringValue(t.decoration);
        try jw.key("transform");
        try jw.stringValue(t.transform);
        try jw.endObject();

        try jw.key("runs");
        try jw.beginArray();
        for (t.runs) |r| {
            try jw.beginObject();
            try jw.key("start");
            try jw.intValue(r.start);
            try jw.key("end");
            try jw.intValue(r.end);
            try jw.key("style");
            try jw.beginObject();
            if (r.family) |f| {
                try jw.key("family");
                try jw.stringValue(f);
            }
            if (r.weight) |w| {
                try jw.key("weight");
                try jw.intValue(w);
            }
            if (r.italic) |it| {
                try jw.key("italic");
                try jw.boolValue(it);
            }
            if (r.color) |c| {
                try jw.key("color");
                try jw.stringValue(c);
            }
            if (r.decoration) |d| {
                try jw.key("decoration");
                try jw.stringValue(d);
            }
            if (r.bg_color) |bg| {
                try jw.key("backgroundColor");
                try jw.stringValue(bg);
            }
            try jw.endObject();
            try jw.endObject();
        }
        try jw.endArray();

        try jw.key("align");
        try jw.stringValue(t.align_str);
        try jw.key("truncate");
        if (t.truncate_lines) |tl| {
            try jw.beginObject();
            try jw.key("lines");
            try jw.intValue(tl);
            try jw.endObject();
        } else try jw.nullValue();
        try jw.key("lines");
        try jw.intValue(t.lines);
        if (t.ink_x != null and t.ink_w != null) {
            try jw.key("ink");
            try jw.beginObject();
            try jw.key("x");
            try jw.numValue(t.ink_x.?);
            try jw.key("w");
            try jw.numValue(t.ink_w.?);
            try jw.endObject();
        }
        try jw.endObject();
    }

    if (node.image) |img| {
        try jw.key("image");
        try jw.beginObject();
        try jw.key("assetId");
        try jw.stringValue(img.asset_id);
        try jw.key("fit");
        try jw.stringValue(img.fit);
        try jw.endObject();
    }

    if (node.vector) |vec| {
        try jw.key("vector");
        try jw.beginObject();
        try jw.key("svg");
        try jw.stringValue(vec.svg);
        try jw.endObject();
    }

    if (node.input) |inp| {
        try jw.key("input");
        try jw.beginObject();
        try jw.key("type");
        try jw.stringValue(inp.input_type);
        if (inp.value) |v| {
            try jw.key("value");
            try jw.stringValue(v);
        }
        if (inp.placeholder) {
            try jw.key("placeholder");
            try jw.boolValue(true);
        }
        try jw.endObject();
    }

    if (node.children.items.len > 0) {
        try jw.key("children");
        try jw.beginArray();
        for (node.children.items) |child| try writeNodeJson(jw, child);
        try jw.endArray();
    }

    try jw.endObject();
}

// ── Dynamic JSON Writer ──

pub const DynJsonWriter = struct {
    allocator: Allocator,
    buf: std.ArrayListUnmanaged(u8) = .empty,
    depth: usize = 0,
    needs_comma: [256]bool = @as([256]bool, @splat(false)),
    after_key: bool = false,

    pub fn init(allocator: Allocator) DynJsonWriter {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DynJsonWriter) void {
        self.buf.deinit(self.allocator);
    }

    pub fn toOwnedSlice(self: *DynJsonWriter) Allocator.Error![]u8 {
        return self.buf.toOwnedSlice(self.allocator);
    }

    fn commaBeforeValue(self: *DynJsonWriter) Allocator.Error!void {
        if (self.after_key) {
            self.after_key = false;
            return;
        }
        if (self.depth > 0 and self.depth < self.needs_comma.len) {
            if (self.needs_comma[self.depth]) try self.buf.append(self.allocator, ',');
            self.needs_comma[self.depth] = true;
        }
    }

    pub fn beginObject(self: *DynJsonWriter) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.append(self.allocator, '{');
        self.depth += 1;
        if (self.depth < self.needs_comma.len) self.needs_comma[self.depth] = false;
    }

    pub fn endObject(self: *DynJsonWriter) Allocator.Error!void {
        try self.buf.append(self.allocator, '}');
        if (self.depth > 0) self.depth -= 1;
    }

    pub fn beginArray(self: *DynJsonWriter) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.append(self.allocator, '[');
        self.depth += 1;
        if (self.depth < self.needs_comma.len) self.needs_comma[self.depth] = false;
    }

    pub fn endArray(self: *DynJsonWriter) Allocator.Error!void {
        try self.buf.append(self.allocator, ']');
        if (self.depth > 0) self.depth -= 1;
    }

    pub fn key(self: *DynJsonWriter, k: []const u8) Allocator.Error!void {
        if (self.depth > 0 and self.depth < self.needs_comma.len) {
            if (self.needs_comma[self.depth]) try self.buf.append(self.allocator, ',');
            self.needs_comma[self.depth] = true;
        }
        try self.buf.append(self.allocator, '"');
        try self.writeEscaped(k);
        try self.buf.appendSlice(self.allocator, "\":");
        self.after_key = true;
    }

    pub fn stringValue(self: *DynJsonWriter, s: []const u8) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.append(self.allocator, '"');
        try self.writeEscaped(s);
        try self.buf.append(self.allocator, '"');
    }

    pub fn intValue(self: *DynJsonWriter, n: anytype) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.print(self.allocator, "{d}", .{n});
    }

    pub fn numValue(self: *DynJsonWriter, f: f32) Allocator.Error!void {
        try self.commaBeforeValue();
        if (!std.math.isFinite(f)) {
            try self.buf.appendSlice(self.allocator, "null");
            return;
        }
        const v = if (f == 0) @as(f32, 0) else f;
        if (v >= -1e15 and v <= 1e15) {
            const i: i64 = @intFromFloat(v);
            if (v - @as(f32, @floatFromInt(i)) == 0) {
                try self.buf.print(self.allocator, "{d}", .{i});
                return;
            }
        }
        try self.buf.print(self.allocator, "{d}", .{v});
    }

    pub fn boolValue(self: *DynJsonWriter, b: bool) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.appendSlice(self.allocator, if (b) "true" else "false");
    }

    pub fn nullValue(self: *DynJsonWriter) Allocator.Error!void {
        try self.commaBeforeValue();
        try self.buf.appendSlice(self.allocator, "null");
    }

    fn writeEscaped(self: *DynJsonWriter, s: []const u8) Allocator.Error!void {
        for (s) |c| {
            switch (c) {
                '"' => try self.buf.appendSlice(self.allocator, "\\\""),
                '\\' => try self.buf.appendSlice(self.allocator, "\\\\"),
                '\n' => try self.buf.appendSlice(self.allocator, "\\n"),
                '\r' => try self.buf.appendSlice(self.allocator, "\\r"),
                '\t' => try self.buf.appendSlice(self.allocator, "\\t"),
                else => {
                    if (c < 0x20) {
                        const hex = "0123456789abcdef";
                        try self.buf.appendSlice(self.allocator, "\\u00");
                        try self.buf.append(self.allocator, hex[c >> 4]);
                        try self.buf.append(self.allocator, hex[c & 0xf]);
                    } else try self.buf.append(self.allocator, c);
                },
            }
        }
    }
};

// ── Tests ──

const testing = std.testing;

test "pen export: produces valid .pen v2.25 structure with hex colors, flex layout, text and icon paths" {
    const allocator = testing.allocator;
    var ctx = try core.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(480, 240);

    const root = try core.box(ctx, .{
        .width = .{ .px = 480 },
        .height = .{ .px = 240 },
        .direction = .column,
        .gap = 12,
        .padding = core.Padding.all(16),
        .background = core.Color.hex(0xFFFFFF),
    }, .{});
    ctx.root = root;

    const pill = try core.box(ctx, .{
        .width = .{ .grow = .{} },
        .height = .{ .px = 44 },
        .direction = .row,
        .gap = 8,
        .align_items = .center,
        .padding = core.Padding.symmetric(8, 12),
        .background = core.Color.rgba(56, 97, 251, 204),
        .border = .{ .width = 1, .color = core.Color.hex(0x2563EB) },
        .corner_radius = 12,
    }, .{});
    pill.setTestId("demo.pill");
    try root.appendChild(allocator, pill);

    const lbl = try core.text(ctx, "Action", .{ .font_size = 14, .font_weight = 600, .color = core.Color.WHITE });
    try pill.appendChild(allocator, lbl);

    ctx.layout();
    _ = ctx.render();

    var out = try serializePenDocument(allocator, ctx, .{ .title = "Demo", .default_font_family = "Inter" }, .{});
    defer out.deinit(allocator);

    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();
    const doc = parsed.value.object;

    try testing.expectEqualStrings(PEN_VERSION, doc.get("version").?.string);
    const screen = doc.get("children").?.array.items[0].object;
    try testing.expectEqualStrings("frame", screen.get("type").?.string);
    try testing.expectEqualStrings("vertical", screen.get("layout").?.string);
    try testing.expectEqual(true, screen.get("clip").?.bool);
    try testing.expectEqualStrings("#FFFFFF", screen.get("fill").?.string);

    const pill_pen = screen.get("children").?.array.items[0].object;
    try testing.expectEqualStrings("demo.pill", pill_pen.get("name").?.string);
    try testing.expectEqualStrings("horizontal", pill_pen.get("layout").?.string);
    try testing.expectEqualStrings("fill_container", pill_pen.get("width").?.string);
    // Semi-transparent fill uses #RRGGBBAA hex (never rgba(...))
    try testing.expectEqualStrings("#3861FBCC", pill_pen.get("fill").?.string);
    try testing.expectEqualStrings("#2563EB", pill_pen.get("stroke").?.string);
    try testing.expectEqualStrings("inner", pill_pen.get("strokeAlignment").?.string);

    const txt_pen = pill_pen.get("children").?.array.items[0].object;
    try testing.expectEqualStrings("text", txt_pen.get("type").?.string);
    try testing.expectEqualStrings("Action", txt_pen.get("content").?.string);
    try testing.expectEqualStrings("600", txt_pen.get("fontWeight").?.string);
    try testing.expectEqualStrings("#FFFFFF", txt_pen.get("fill").?.string);

    // Scoped export by root_node_id
    var sub = try serializePenDocument(allocator, ctx, .{}, .{ .root_node_id = pill.id });
    defer sub.deinit(allocator);
    try testing.expect(std.mem.indexOf(u8, sub.json, "\"name\":\"demo.pill\"") != null);
}

fn penFindByName(v: std.json.Value, name: []const u8) ?std.json.ObjectMap {
    if (v != .object) return null;
    if (v.object.get("name")) |n| if (n == .string and std.mem.eql(u8, n.string, name)) return v.object;
    const kids = v.object.get("children") orelse return null;
    for (kids.array.items) |k| if (penFindByName(k, name)) |hit| return hit;
    return null;
}

/// Every text node in the subtree: pen.dev rejects `fit_content` on text (text has no layout).
fn penExpectNoTextFitContent(v: std.json.Value) !void {
    if (v != .object) return;
    const o = v.object;
    if (o.get("type")) |ty| if (std.mem.eql(u8, ty.string, "text")) {
        for ([_][]const u8{ "width", "height" }) |k| if (o.get(k)) |s| {
            if (s == .string) try testing.expect(!std.mem.eql(u8, s.string, "fit_content"));
        };
    };
    if (o.get("children")) |kids| for (kids.array.items) |k| try penExpectNoTextFitContent(k);
}

test "pen export: text box follows textGrowth and icon strokes are in node pixels" {
    const allocator = testing.allocator;
    var ctx = try core.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(240, 200);

    const root = try core.box(ctx, .{
        .width = .{ .px = 240 },
        .height = .{ .px = 200 },
        .direction = .column,
        .gap = 8,
        .background = core.Color.hex(0xFFFFFF),
    }, .{});
    ctx.root = root;
    const row = try core.box(ctx, .{ .direction = .row, .gap = 6, .align_items = .center }, .{});
    try root.appendChild(allocator, row);
    const ico = try core.iconTint(ctx, @import("zenit_system_icons").copy, core.Color.hex(0x5C5C64), .{ .width = .{ .px = 14 }, .height = .{ .px = 14 } });
    ico.setTestId("t.icon");
    try row.appendChild(allocator, ico);
    const label = try core.text(ctx, "Label", .{ .font_size = 13 });
    label.setTestId("t.label");
    try row.appendChild(allocator, label);
    const para = try core.text(ctx, "A paragraph long enough to wrap onto more than one line here", .{ .font_size = 13, .wrap = .word });
    para.setTestId("t.para");
    try root.appendChild(allocator, para);

    ctx.layout();
    _ = ctx.render();

    var out = try serializePenDocument(allocator, ctx, .{ .default_font_family = "Inter" }, .{});
    defer out.deinit(allocator);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();

    try penExpectNoTextFitContent(parsed.value);

    // auto: both axes come from the content, so neither is written.
    const lbl = penFindByName(parsed.value, "t.label") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("auto", lbl.get("textGrowth").?.string);
    try testing.expect(lbl.get("width") == null and lbl.get("height") == null);

    // fixed-width (wrapped): width only; height grows from the content.
    const p = penFindByName(parsed.value, "t.para") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("fixed-width", p.get("textGrowth").?.string);
    try testing.expect(p.get("width") != null and p.get("height") == null);

    // Lucide's 2-unit stroke in a 24-unit viewBox drawn at 14 px is 14/24*2 px on the canvas.
    // A multi-shape icon is a frame of paths sharing the icon's box and viewBox.
    const icon_wrapper = penFindByName(parsed.value, "t.icon") orelse return error.TestUnexpectedResult;
    const icon_node = if (icon_wrapper.get("children")) |kids| kids.array.items[0].object else icon_wrapper;
    try testing.expectEqualStrings("path", icon_node.get("type").?.string);
    const vb = icon_node.get("viewBox").?.array.items;
    const vb_w: f64 = switch (vb[2]) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => return error.TestUnexpectedResult,
    };
    const sw: f64 = switch (icon_node.get("strokeWidth").?) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => return error.TestUnexpectedResult,
    };
    try testing.expectApproxEqAbs(2.0 * 14.0 / vb_w, sw, 0.01);
}

test "pen export: font family is the face the host shape-font resolver draws with" {
    if (builtin.os.tag != .macos) return error.SkipZigTest; // SKIP-REASON: needs a named system face via CoreText
    const allocator = testing.allocator;
    const text_module = @import("text");
    var ctx = try core.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(200, 60);
    const root = try core.box(ctx, .{ .width = .{ .px = 200 }, .height = .{ .px = 60 }, .direction = .column }, .{});
    ctx.root = root;
    const title = try core.text(ctx, "Title", .{ .font_size = 23, .font_weight = 700 });
    title.setTestId("t.title");
    try root.appendChild(allocator, title);
    ctx.layout();
    _ = ctx.render();

    // Without a host resolver the runtime default is the only information.
    {
        var out = try serializePenDocument(allocator, ctx, .{ .default_font_family = "Inter" }, .{});
        defer out.deinit(allocator);
        const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
        defer parsed.deinit();
        try testing.expectEqualStrings("Inter", (penFindByName(parsed.value, "t.title") orelse return error.TestUnexpectedResult).get("fontFamily").?.string);
    }

    var fonts = try text_module.FontSystem.init(allocator, std.testing.io);
    defer fonts.deinit();
    const face = try fonts.findFont(.{ .family = "Helvetica Neue", .size = 23 });
    defer face.deinit();
    const Bridge = struct {
        var font: ?*text_module.Font = null;
        fn resolve(_: *anyopaque, _: []const u8, _: f32, _: u16, _: bool, _: bool, _: u16) ?*text_module.Font {
            return font;
        }
    };
    Bridge.font = face;
    var dummy: u8 = 0;
    core.layout_engine.setShapeFontResolver(&Bridge.resolve, @ptrCast(&dummy));
    defer core.layout_engine.setShapeFontResolver(null, null);

    // The host's face wins over the runtime default (for example Lora for 23/700, not the body face).
    var out = try serializePenDocument(allocator, ctx, .{ .default_font_family = "Inter" }, .{});
    defer out.deinit(allocator);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();
    try testing.expectEqualStrings("Helvetica Neue", (penFindByName(parsed.value, "t.title") orelse return error.TestUnexpectedResult).get("fontFamily").?.string);
}

/// No frame may size an axis to its content while a child fills that same axis (pen.dev cycle).
fn penExpectNoFitFillCycle(v: std.json.Value) !void {
    if (v != .object) return;
    const o = v.object;
    const kids = o.get("children") orelse return;
    for ([_][]const u8{ "width", "height" }) |axis| {
        const fits = if (o.get(axis)) |s| s == .string and std.mem.eql(u8, s.string, "fit_content") else false;
        if (!fits) continue;
        for (kids.array.items) |k| if (k.object.get(axis)) |s| {
            if (s == .string and std.mem.eql(u8, s.string, "fill_container")) {
                std.debug.print("fit/fill cycle on {s}: parent {s} child {s}\n", .{ axis, o.get("name").?.string, k.object.get("name").?.string });
                return error.TestUnexpectedResult;
            }
        };
    }
    for (kids.array.items) |k| try penExpectNoFitFillCycle(k);
}

test "pen export: a child never fills an axis its parent sizes to content" {
    const allocator = testing.allocator;
    var ctx = try core.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(240, 120);

    const root = try core.box(ctx, .{ .width = .{ .px = 240 }, .height = .{ .px = 120 }, .direction = .column, .align_items = .start }, .{});
    ctx.root = root;
    // A button-like hug row whose icon slot stretches to the row height (the Updates "Check now").
    const row = try core.box(ctx, .{ .direction = .row, .gap = 6, .align_items = .center, .padding = core.Padding.symmetric(4, 10) }, .{});
    row.setTestId("t.row");
    try root.appendChild(allocator, row);
    const slot = try core.box(ctx, .{ .direction = .column, .justify = .center, .align_items = .center, .align_self = .stretch, .background = core.Color.hex(0xEFEFF1) }, .{});
    slot.setTestId("t.slot");
    try row.appendChild(allocator, slot);
    try slot.appendChild(allocator, try core.box(ctx, .{ .width = .{ .px = 14 }, .height = .{ .px = 14 }, .background = core.Color.hex(0x18181B) }, .{}));
    try row.appendChild(allocator, try core.text(ctx, "Check now", .{ .font_size = 13 }));

    ctx.layout();
    _ = ctx.render();

    var out = try serializePenDocument(allocator, ctx, .{ .default_font_family = "Inter" }, .{});
    defer out.deinit(allocator);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();

    const r = penFindByName(parsed.value, "t.row") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("fit_content", r.get("height").?.string);
    // The slot keeps the height zenit laid out (the row's content height), as a number.
    const s = penFindByName(parsed.value, "t.slot") orelse return error.TestUnexpectedResult;
    try testing.expect(s.get("height").? != .string);
    try penExpectNoFitFillCycle(parsed.value);
}
