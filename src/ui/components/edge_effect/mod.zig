//! EdgeEffect -- AppKit's scroll edge effect under a toolbar (macOS 27 `NSScrollPocket`).
//!
//! Content scrolling under the band is rendered the way AppKit renders it under a unified
//! toolbar (`NSScrollEdgeEffectStyle.automatic` / `.soft`, the pocket's "ThinFilm" layer tree,
//! dumped and measured by scripts/glass_native_model/native_toolbar_pocket.swift; see
//! docs/GLASS_NATIVE_FIDELITY.md 'Title-bar scroll edge (ThinFilm)' and `core.ThinFilm`):
//!
//! - a light blur whose radius falls from the edge to the inner side (the pocket's variableBlur
//!   mask; read on 8 pt bars as a Gaussian of sigma 2.8 pt at the edge to 1.4 pt near the inner
//!   side),
//! - a wide fill blur (sigma 32.5 pt) blended in by lighten / darken (light: 0.4 darker + 0.6
//!   lighter of the two, then 25 % toward the fill; dark: 0.6 / 0.4, no fill),
//! - saturation 1.25 and +0.03,
//! - the background behind the content replayed over the band (light 51 %, dark 60 %), and
//! - a 0.5 pt separator just past the band (light black 10 %, dark white 7 %).
//!
//! The band is uniform across its height apart from that blur radius: the "soft" look is the fill
//! and the wash, there is no gradient fade at the inner side (the native band ends at the
//! separator). Place it in the positioned container that holds the scrolling content, after the
//! content and before the toolbar so the toolbar's glass samples it; it is hit-transparent and
//! has no a11y node:
//!
//!     v.box(.{ .style = S.editorStack }, .{          // position: relative
//!         editor_scroll,                              // content scrolls under the toolbar
//!         W.EdgeEffect(.{ .height = 52 }),            // the title-bar height
//!         toolbar,                                    // glass capsules on top
//!     })
//!
//! AppKit shows the pocket only once content scrolls under the edge. `amount` (0-1) is that
//! visibility; drive it from the scroll offset with `setAmount` (`amountForScroll` gives the
//! usual ramp). The band fades in the shader, not through node opacity: an opacity layer would
//! cut the band off from the content it blurs. At 0 it is paint-skipped (no capture, no blur).
//!
//! Backends without the ThinFilm composite (D3D12, OpenGL) draw the band's blur only.
const std = @import("std");
const core = @import("core").ui_core;
const Cx = core.Cx;
const Node = core.Node;
const Color = core.Color;
const reactive = @import("core").internal.reactive;
const Scope = reactive.Scope;
const glass_box = @import("../glass_box/mod.zig");

pub const Edge = glass_box.ScrollEdge;

pub const EdgeEffectProps = struct {
    edge: Edge = .top,
    /// Band thickness from the edge (pt): the toolbar it sits under. AppKit's pocket covers the
    /// title bar: 52 pt for a unified toolbar, 40 pt compact (same mask either way).
    height: f32 = 52,
    /// What is behind the scrolling content (the pocket replays it over the band); null = the
    /// theme background (`bg_primary`), following `Cx.setTheme`.
    background: ?Color = null,
    /// The 0.5 pt separator just past the band (`NSScrollPocket.allowsSeparator`).
    separator: bool = true,
    /// null = fill the parent along the edge.
    length: ?f32 = null,
    /// How much of the band shows (0-1); see `setAmount`.
    amount: f32 = 1,
    /// Content blur at the edge, Gaussian sigma (pt); null = the native pocket (`content_sigma`).
    /// A toolbar crowded with controls reads better over a stronger blur: text scrolled under it
    /// stops competing with the toolbar's own labels.
    blur_sigma: ?f32 = null,
    /// Blur profile from the edge (pos 0) to the inner side (pos 1), relative to `blur_sigma`;
    /// null = the native pocket mask (`content_profile`). At most 4 stops.
    blur_profile: ?[]const core.BlurGradient.Stop = null,
    test_id: ?[]const u8 = null,
};

/// Gaussian sigma (pt) of the pocket's content blur at the edge. CA's variableBlur samples a mip
/// pyramid (radius = inputRadius 2 pt x mask R; R falls 255 -> 63 down the band), which is not a
/// Gaussian: a step edge fits sigma 3.85 -> 1.15 pt, while 8 pt bars (text-stroke scale) keep
/// the contrast of sigma 2.75 -> 1.40 pt, row by row, light and dark alike (the window captures
/// of native_toolbar_pocket.swift through the full material model). The band uses the bar fit:
/// text under the toolbar is what it blurs.
pub const content_sigma: f32 = 2.8175;

/// The content blur profile from the edge (t = 0) to the inner side (t = 1), relative to
/// `content_sigma`, as the BlurGradient's four smoothstep stops (rms 0.015 pt against the
/// row-by-row fit).
pub const content_profile = [_]core.BlurGradient.Stop{
    .{ .pos = 0, .strength = 1 },
    .{ .pos = 0.1542, .strength = 0.9193 },
    .{ .pos = 0.8279, .strength = 0.529 },
    .{ .pos = 1, .strength = 0.374 },
};

/// Separator colours (`_UIScrollEdgeEffectLayerDelegate` "Separator" layer, 0.5 pt).
pub const separator_light = Color.rgba(0, 0, 0, 26);
pub const separator_dark = Color.rgba(255, 255, 255, 18);
pub const separator_thickness: f32 = 0.5;

/// Content blur profile along the band (progressive: the radius itself follows it).
pub fn blurGradient(props: EdgeEffectProps) core.BlurGradient {
    return (core.BlurGradient{
        .direction = switch (props.edge) {
            .top => .to_bottom,
            .bottom => .to_top,
            .left => .to_right,
            .right => .to_left,
        },
        .strength = 1,
        .progressive = true,
    }).withStops(props.blur_profile orelse &content_profile);
}

fn separatorColor(dark: bool, shown: f32) Color {
    const base = if (dark) separator_dark else separator_light;
    return base.withAlpha(@intFromFloat(@round(@as(f32, @floatFromInt(base.a)) * std.math.clamp(shown, 0, 1))));
}

fn clampAmount(v: f32) f32 {
    return if (std.math.isFinite(v)) std.math.clamp(v, 0, 1) else 0;
}

/// The usual pocket ramp: 0 with the content at rest, 1 once it has scrolled `ramp` (pt) under
/// the edge (pass the band height: the content that sat at the band's inner side has reached the
/// edge). `scroll` is how far the content has moved toward the edge (scrollY for `.top`).
pub fn amountForScroll(scroll: f32, ramp: f32) f32 {
    if (!std.math.isFinite(scroll) or scroll <= 0) return 0;
    return clampAmount(scroll / @max(ramp, 1));
}

fn glassState(root: *Node) ?*glass_box.AdaptiveGlassBoxState {
    const raw = root.meta.per_frame.hooks.slots.anim_state orelse return null;
    return @ptrCast(@alignCast(raw));
}

/// The band's current `amount`.
pub fn currentAmount(root: *Node) f32 {
    const st = glassState(root) orelse return 1;
    return st.pocket_amount;
}

/// Show `a` (0-1) of the band: the pocket material and its separator fade together. Cheap when
/// unchanged, so it can run every frame from the scroll offset.
pub fn setAmount(root: *Node, a: f32) void {
    const st = glassState(root) orelse return;
    const v = clampAmount(a);
    if (@abs(st.pocket_amount - v) < 1e-4 and (v > 0) == (root.getOpacity() > 0)) return;
    glass_box.glassSetPocketAmount(st, v);
    // 0 paint-skips the subtree (no backdrop capture); anything else draws at full node opacity.
    root.setOpacity(if (v > 0) 1 else 0);
    const kids = root.children.items;
    if (kids.len > 1) {
        kids[1].setBackground(separatorColor(st.theme_tokens.scheme == .dark, v));
        kids[1].markRenderDirty();
    }
    root.markRenderDirty();
    st.cx.needs_redraw = true;
}

/// The separator's slot: padding on the root's inner side, so the glass surface (which grows to
/// the content box) covers exactly `height` and the separator stays inside the root's bounds.
fn separatorPadding(edge: Edge, has_separator: bool) core.Padding {
    const s: f32 = if (has_separator) separator_thickness else 0;
    return switch (edge) {
        .top => .{ .bottom = s },
        .bottom => .{ .top = s },
        .left => .{ .right = s },
        .right => .{ .left = s },
    };
}

/// Mount the band. Returns its root: the pocket GlassBox itself (absolute, inset at the edge,
/// hit-transparent), children `[glass surface, separator?]`.
pub fn edgeEffect(scope: *Scope, cx: *Cx, props: EdgeEffectProps) !*Node {
    const a = cx.allocator;
    const along_x = props.edge == .top or props.edge == .bottom;
    const extent = props.height + if (props.separator) separator_thickness else 0;
    const fill: glass_box.GlassBoxFill = if (props.length != null) .none else if (along_x) .width else .height;

    // The pocket material: a borderless blur-only glass over the band.
    const root = try glass_box.GlassBox(.{
        .shape = .{ .rounded = 0 },
        .material = .blur_only,
        .blur_radius = @max(props.blur_sigma orelse content_sigma, 0),
        .drop_shadow = false,
        .padding = core.Padding.all(0),
        .body_gap = 0,
        .width = if (along_x) props.length else extent,
        .height = if (along_x) extent else props.length,
        .fill = fill,
        .blur_gradient = blurGradient(props),
        .scroll_pocket = .{ .background = props.background },
    }).mount(scope, cx);
    errdefer cx.freeNode(root);
    root.style.position = .absolute;
    root.style.padding = separatorPadding(props.edge, props.separator);
    const zero: core.InsetValue = .{ .px = 0 };
    {
        const ext = try root.style.ensureExtFallible(a);
        ext.inset = switch (props.edge) {
            .top => .{ .top = zero, .left = zero },
            .bottom => .{ .bottom = zero, .left = zero },
            .left => .{ .top = zero, .left = zero },
            .right => .{ .top = zero, .right = zero },
        };
        ext.hit_behavior = .pass_through;
    }
    root.behavior.interaction.a11y = null;
    root.component_name = "EdgeEffect";
    if (props.test_id) |id| root.setTestId(id);

    if (props.separator) {
        const line = try core.box(cx, .{
            .width = if (along_x) .{ .grow = .{} } else .{ .px = separator_thickness },
            .height = if (along_x) .{ .px = separator_thickness } else .{ .grow = .{} },
            .position = .absolute,
            .background = separatorColor(cx.tokens.scheme == .dark, props.amount),
        }, .{});
        {
            const ext = try line.style.ensureExtFallible(a);
            const at: core.InsetValue = .{ .px = props.height };
            ext.inset = switch (props.edge) {
                .top => .{ .top = at, .left = zero, .right = zero },
                .bottom => .{ .bottom = at, .left = zero, .right = zero },
                .left => .{ .left = at, .top = zero, .bottom = zero },
                .right => .{ .right = at, .top = zero, .bottom = zero },
            };
            ext.hit_behavior = .pass_through;
        }
        line.component_name = "EdgeEffect.Separator";
        line.meta.per_frame.hooks.on_theme = struct {
            fn hook(node: *Node, t: *const core.ThemeTokens, _: std.mem.Allocator) void {
                const v = if (node.parent) |band| currentAmount(band) else 1;
                node.setBackground(separatorColor(t.scheme == .dark, v));
                node.markRenderDirty();
            }
        }.hook;
        try root.appendChild(a, line);
    }
    if (props.amount < 1) {
        const v = clampAmount(props.amount);
        if (glassState(root)) |st| st.pocket_amount = v;
        if (v == 0) root.setOpacity(0);
    }
    return root;
}

/// Follow the toolbar the band sits under after it is laid out anew. `root` is what
/// `edgeEffect` returned, `edge` the edge it was mounted at.
pub fn setHeight(root: *Node, edge: Edge, height: f32) void {
    const kids = root.children.items;
    if (kids.len == 0) return;
    const along_x = edge == .top or edge == .bottom;
    const has_separator = kids.len > 1;
    const extent = height + if (has_separator) separator_thickness else 0;
    // The surface grows to the content box, which the separator padding keeps at `height`.
    if (along_x) {
        root.style.height = .{ .px = extent };
    } else {
        root.style.width = .{ .px = extent };
    }
    if (has_separator) {
        if (kids[1].style.ext) |ext| {
            const at: core.InsetValue = .{ .px = height };
            switch (edge) {
                .top => ext.inset.top = at,
                .bottom => ext.inset.bottom = at,
                .left => ext.inset.left = at,
                .right => ext.inset.right = at,
            }
        }
        kids[1].markLayoutDirty();
    }
    root.markSizingDirty();
}

/// `W.EdgeEffect(props)`: `edgeEffect` as a component (`.mount(scope, cx)` / `ui.view`).
pub fn EdgeEffect(props: anytype) EdgeEffectBuilder {
    return .{ .props = reactive.props.coerce(EdgeEffectProps, props) };
}

pub const EdgeEffectBuilder = struct {
    props: EdgeEffectProps,

    pub fn mount(self: EdgeEffectBuilder, scope: *Scope, cx: *Cx) !*Node {
        return edgeEffect(scope, cx, self.props);
    }
};

const testing = std.testing;

test "EdgeEffect: content blur follows the native pocket mask profile" {
    const g = blurGradient(.{});
    try testing.expectEqual(core.BlurGradient.BlurGradientDirection.to_bottom, g.direction);
    try testing.expect(g.progressive);
    try testing.expectEqual(@as(u8, 4), g.stop_count);
    try testing.expectEqual(@as(f32, 1), g.stops[0].strength);
    try testing.expectApproxEqAbs(@as(f32, 0.374), g.stops[3].strength, 1e-6);
    // 2.8 pt at the edge, 1.05 pt at the inner side
    try testing.expectApproxEqAbs(@as(f32, 1.05), content_sigma * g.stops[3].strength, 0.01);
    try testing.expectEqual(core.BlurGradient.BlurGradientDirection.to_top, blurGradient(.{ .edge = .bottom }).direction);
}

test "EdgeEffect: blur strength and profile overrides" {
    var ctx = try Cx.init(testing.allocator, std.testing.io);
    defer ctx.deinit();
    const scope = try Scope.init(testing.allocator, null, ctx.owner);
    defer scope.dispose();
    const flat = [_]core.BlurGradient.Stop{ .{ .pos = 0, .strength = 1 }, .{ .pos = 1, .strength = 0.8 } };
    const g = blurGradient(.{ .blur_profile = &flat });
    try testing.expectEqual(@as(u8, 2), g.stop_count);
    try testing.expectEqual(@as(f32, 0.8), g.stops[1].strength);
    const n = try edgeEffect(scope, ctx, .{ .blur_sigma = 9, .blur_profile = &flat });
    defer ctx.freeNode(n);
    const st: *glass_box.AdaptiveGlassBoxState = @ptrCast(@alignCast(n.meta.per_frame.hooks.slots.anim_state.?));
    try testing.expectEqual(@as(f32, 9), st.blur_radius);
    try testing.expectEqual(@as(f32, 0.8), st.static_blur_gradient.?.stops[1].strength);
    // default stays the native pocket
    const native = try edgeEffect(scope, ctx, .{});
    defer ctx.freeNode(native);
    const ns: *glass_box.AdaptiveGlassBoxState = @ptrCast(@alignCast(native.meta.per_frame.hooks.slots.anim_state.?));
    try testing.expectEqual(content_sigma, ns.blur_radius);
    try testing.expectEqual(@as(u8, 4), ns.static_blur_gradient.?.stop_count);
}

test "ThinFilm: light and dark uniforms carry the dumped pocket parameters" {
    const l = core.ThinFilm.dumped_light.uniforms();
    try testing.expectEqualSlices(f32, &.{ 0.4, 0.6, 0.25, 1.25 }, l[0..4]);
    try testing.expectEqual(@as(f32, 0.03), l[4]);
    try testing.expectEqual(@as(f32, 32.5), l[5]);
    try testing.expectEqual(@as(f32, 1), l[6]);
    // white background replayed at 50 %
    try testing.expectEqualSlices(f32, &.{ 1, 1, 1, 0.5 }, l[8..12]);
    // the window-fitted sets keep the dumped blend and only move replay opacity / offset
    try testing.expectEqualSlices(f32, l[0..4], core.ThinFilm.light.uniforms()[0..4]);
    try testing.expectEqual(@as(f32, 0.511), core.ThinFilm.light.uniforms()[11]);
    var d = core.ThinFilm.dumped_dark;
    d.background = Color.rgba(255, 0, 0, 255);
    const du = d.uniforms();
    try testing.expectEqualSlices(f32, &.{ 0.6, 0.4, 0, 1.25 }, du[0..4]);
    // replay matrix: saturation 0.8335 about Rec.709 luma
    const lum: f32 = 0.2126;
    try testing.expectApproxEqAbs(lum + (1 - lum) * 0.8335, du[8], 1e-5);
    try testing.expectApproxEqAbs(lum * (1 - 0.8335), du[9], 1e-5);
    try testing.expectEqual(@as(f32, 0.6), du[11]);
}

test "EdgeEffect: mounts a hit-transparent pocket band and its separator" {
    var ctx = try Cx.init(testing.allocator, std.testing.io);
    defer ctx.deinit();
    const scope = try Scope.init(testing.allocator, null, ctx.owner);
    defer scope.dispose();
    const n = try edgeEffect(scope, ctx, .{ .height = 52, .test_id = "edge" });
    defer ctx.freeNode(n);
    try testing.expectEqual(core.HitBehavior.pass_through, n.style.ext.?.hit_behavior);
    try testing.expectEqual(@as(usize, 2), n.children.items.len);
    const line = n.children.items[1];
    try testing.expectEqual(@as(f32, 52), line.style.ext.?.inset.top.px);
    const no_sep = try edgeEffect(scope, ctx, .{ .separator = false });
    defer ctx.freeNode(no_sep);
    try testing.expectEqual(@as(usize, 1), no_sep.children.items.len);
}

test "EdgeEffect: amount fades the pocket and its separator, 0 paint-skips the band" {
    var ctx = try Cx.init(testing.allocator, std.testing.io);
    defer ctx.deinit();
    const scope = try Scope.init(testing.allocator, null, ctx.owner);
    defer scope.dispose();
    const n = try edgeEffect(scope, ctx, .{ .height = 52, .amount = 0 });
    defer ctx.freeNode(n);
    try testing.expectEqual(@as(f32, 0), currentAmount(n));
    try testing.expect(n.isPaintSkipped());
    try testing.expectEqual(@as(u8, 0), n.children.items[1].getBackground().a);

    setAmount(n, 0.5);
    try testing.expectEqual(@as(f32, 0.5), currentAmount(n));
    try testing.expect(!n.isPaintSkipped());
    const base = if (ctx.tokens.scheme == .dark) separator_dark else separator_light;
    try testing.expectEqual(@as(u8, @intFromFloat(@round(@as(f32, @floatFromInt(base.a)) * 0.5))), n.children.items[1].getBackground().a);
    // the composite carries it in the ThinFilm uniforms ({offset, sigma, enabled, amount})
    var tf = core.ThinFilm.light;
    tf.amount = currentAmount(n);
    try testing.expectEqual(@as(f32, 0.5), tf.uniforms()[7]);

    setAmount(n, std.math.nan(f32));
    try testing.expectEqual(@as(f32, 0), currentAmount(n));
    try testing.expect(n.isPaintSkipped());
    setAmount(n, 3);
    try testing.expectEqual(@as(f32, 1), currentAmount(n));
    try testing.expectEqual(base.a, n.children.items[1].getBackground().a);

    // the default band is fully shown (existing callers unchanged)
    const full = try edgeEffect(scope, ctx, .{});
    defer ctx.freeNode(full);
    try testing.expectEqual(@as(f32, 1), currentAmount(full));
    try testing.expect(!full.isPaintSkipped());
}

test "EdgeEffect: amountForScroll ramps over the band from rest" {
    try testing.expectEqual(@as(f32, 0), amountForScroll(0, 52));
    try testing.expectEqual(@as(f32, 0), amountForScroll(-30, 52));
    try testing.expectApproxEqAbs(@as(f32, 0.5), amountForScroll(26, 52), 1e-6);
    try testing.expectEqual(@as(f32, 1), amountForScroll(52, 52));
    try testing.expectEqual(@as(f32, 1), amountForScroll(4000, 52));
    try testing.expectEqual(@as(f32, 0), amountForScroll(std.math.inf(f32), 52));
    try testing.expectEqual(@as(f32, 1), amountForScroll(5, 0));
}

fn expectBandLayout(n: *Node, height: f32, has_separator: bool) !void {
    const extent = height + if (has_separator) separator_thickness else 0;
    const r = n.rectFromWorldOrFallback();
    try testing.expectApproxEqAbs(extent, r.h, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 400), r.w, 0.01);
    // The glass covers exactly the band; the separator sits right past it, inside the root.
    const surface = n.children.items[0].rectFromWorldOrFallback();
    try testing.expectApproxEqAbs(r.y, surface.y, 0.01);
    try testing.expectApproxEqAbs(height, surface.h, 0.01);
    try testing.expectApproxEqAbs(r.w, surface.w, 0.01);
    if (has_separator) {
        const line = n.children.items[1].rectFromWorldOrFallback();
        try testing.expectApproxEqAbs(r.y + height, line.y, 0.01);
        try testing.expectApproxEqAbs(separator_thickness, line.h, 0.01);
        try testing.expectApproxEqAbs(r.w, line.w, 0.01);
    }
}

test "EdgeEffect: setHeight moves the band, its extent and the separator together" {
    var ctx = try Cx.init(testing.allocator, std.testing.io);
    defer ctx.deinit();
    const scope = try Scope.init(testing.allocator, null, ctx.owner);
    defer scope.dispose();
    const host = try core.box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 }, .position = .relative }, .{});
    ctx.root = host;
    const n = try edgeEffect(scope, ctx, .{ .height = 52 });
    try host.appendChild(testing.allocator, n);
    const no_sep = try edgeEffect(scope, ctx, .{ .separator = false });
    try host.appendChild(testing.allocator, no_sep);

    ctx.layout();
    try expectBandLayout(n, 52, true);
    try expectBandLayout(no_sep, 52, false);

    setHeight(n, .top, 60);
    setHeight(no_sep, .top, 44);
    try testing.expectEqual(@as(f32, 60), n.children.items[1].style.ext.?.inset.top.px);
    ctx.layout();
    try expectBandLayout(n, 60, true);
    try expectBandLayout(no_sep, 44, false);
}
