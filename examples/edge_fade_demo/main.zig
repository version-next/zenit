//! Standalone Phase 1 verification window for Zenit `EdgeFade` (true alpha feather mask).
//!
//! Covers all 3 acceptance scenes in one compact window:
//!   1. Real widget geometry: GlassBox tab track over high-contrast stripes (Pinned sibling +
//!      masked ScrollArea viewport + trailing '+' sibling; Light/Dark x Active/Blurred;
//!      Strength-blend vs Width-ramp toggle) + Hovered Tab trailing close mask covering both
//!      title and sibling folder hint without layout shift.
//!   2. Pixel reference & edge cases: asymmetric edges + clear_right hold + rounded clip +
//!      non-normal blend_mode (.multiply) + opacity + narrow viewport (left + right > width).
//!   3. Uniform isolation: ordinary unmasked swatches drawn before and after masked layers.
const std = @import("std");
const ui = @import("ui");
const runtime = @import("zenit_app");
const W = ui.widgets;

const Color = ui.Color;
const EdgeFade = ui.types.EdgeFade;
const Padding = ui.Padding;

const DemoState = struct {
    cx: *ui.Cx,
    app: *runtime.App,
    dark: bool = false,
    window_active: bool = true,
    width_ramp_mode: bool = false,
    hover_tab: bool = true,
    close_clicks: u32 = 0,

    root: *ui.Node = undefined,
    scroll_area: W.ScrollAreaResult = undefined,
    scroll_viewport: *ui.Node = undefined,
    hover_title_group_glass: *ui.Node = undefined,
    hover_title_group_active: *ui.Node = undefined,
    hover_close_glass: *ui.Node = undefined,
    hover_close_active: *ui.Node = undefined,
    status_label: *ui.Node = undefined,

    theme_btn_label: *ui.Node = undefined,
    active_btn_label: *ui.Node = undefined,
    mode_btn_label: *ui.Node = undefined,
    hover_btn_label: *ui.Node = undefined,

    glass_track_mount: W.glass_box.GlassBoxMount = undefined,
    glass_tab_mount: W.glass_box.GlassBoxMount = undefined,
};

var g_state: DemoState = .{
    .cx = undefined,
    .app = undefined,
};

fn updateScrollFade(st: *DemoState) void {
    const s = st.scroll_area.state;
    const max_x = @max(@as(f32, 0), s.content_width - s.viewport_width);
    const sx = std.math.clamp(s.scroll_x, 0, max_x);
    const a_left = if (max_x <= 0.5) 0 else std.math.clamp(sx / 24.0, 0, 1);
    const a_right = if (max_x <= 0.5) 0 else std.math.clamp((max_x - sx) / 24.0, 0, 1);

    const fade: ?EdgeFade = if (a_left <= 0.001 and a_right <= 0.001)
        null
    else if (st.width_ramp_mode)
        EdgeFade.horizontal(28.0 * a_left, 48.0 * a_right)
    else
        EdgeFade.horizontalStrength(28.0, 48.0, a_left, a_right);

    st.scroll_viewport.setEdgeFade(st.cx.allocator, fade);
}

fn updateHoverTabs(st: *DemoState) void {
    const ef: ?EdgeFade = if (st.hover_tab) .{
        .right = 10,
        .clear_right = 14,
        .strength_right = 1,
    } else null;
    st.hover_title_group_glass.setEdgeFade(st.cx.allocator, ef);
    st.hover_title_group_active.setEdgeFade(st.cx.allocator, ef);
    st.hover_close_glass.setOpacity(if (st.hover_tab) 1.0 else 0.0);
    st.hover_close_active.setOpacity(if (st.hover_tab) 1.0 else 0.0);
}

fn syncLabels(st: *DemoState) void {
    setNodeText(st.theme_btn_label, if (st.dark) "Theme: Dark" else "Theme: Light");
    setNodeText(st.active_btn_label, if (st.window_active) "Window: Active" else "Window: Blurred");
    setNodeText(st.mode_btn_label, if (st.width_ramp_mode) "Ramp: Width Scale" else "Ramp: Strength Blend");
    setNodeText(st.hover_btn_label, if (st.hover_tab) "Tab Hover: ON" else "Tab Hover: OFF");

    var buf: [160]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "scroll_x={d:.0}  mode={s}  hover={}  close_clicks={d}", .{
        st.scroll_area.state.scroll_x,
        if (st.width_ramp_mode) "width-ramp" else "strength-blend",
        st.hover_tab,
        st.close_clicks,
    }) catch "status";
    setNodeText(st.status_label, msg);
}

fn setNodeText(node: *ui.Node, content: []const u8) void {
    node.setTextContent(g_state.cx.allocator, content) catch return;
}

fn applyThemeAndFocus(st: *DemoState) void {
    st.cx.setTheme(if (st.dark) &ui.theme.dark else &ui.theme.light);
    st.cx.window_active = st.window_active;
    st.root.setBackground(if (st.dark) ui.arb.hex(0x181A20) else ui.arb.hex(0xF3F4F8));
    // Re-sync glass boxes on theme/focus change.
    st.glass_track_mount.box.markRenderDirty();
    st.glass_tab_mount.box.markRenderDirty();
    syncLabels(st);
}

fn onToggleTheme(_: *anyopaque) void {
    g_state.dark = !g_state.dark;
    applyThemeAndFocus(&g_state);
}

fn onToggleWindowActive(_: *anyopaque) void {
    g_state.window_active = !g_state.window_active;
    applyThemeAndFocus(&g_state);
}

fn onToggleRampMode(_: *anyopaque) void {
    g_state.width_ramp_mode = !g_state.width_ramp_mode;
    updateScrollFade(&g_state);
    syncLabels(&g_state);
}

fn onToggleHover(_: *anyopaque) void {
    g_state.hover_tab = !g_state.hover_tab;
    updateHoverTabs(&g_state);
    syncLabels(&g_state);
}

fn setDemoScrollX(x: f32) void {
    const s = g_state.scroll_area.state;
    const max_x = @max(@as(f32, 0), s.content_width - s.viewport_width);
    s.scroll_x = std.math.clamp(x, 0, max_x);
    g_state.scroll_area.content.setTranslateX(-s.scroll_x);
    updateScrollFade(&g_state);
    syncLabels(&g_state);
}

fn onScrollStart(_: *anyopaque) void {
    setDemoScrollX(0);
}

fn onScrollMid(_: *anyopaque) void {
    const s = g_state.scroll_area.state;
    const max_x = @max(@as(f32, 0), s.content_width - s.viewport_width);
    setDemoScrollX(max_x * 0.5);
}

fn onScrollEnd(_: *anyopaque) void {
    const s = g_state.scroll_area.state;
    const max_x = @max(@as(f32, 0), s.content_width - s.viewport_width);
    setDemoScrollX(max_x);
}

fn onCloseClick(_: *anyopaque) void {
    g_state.close_clicks += 1;
    syncLabels(&g_state);
}

fn makeButton(cx: *ui.Cx, test_id: []const u8, label: []const u8, cb: *const fn (*anyopaque) void) !struct { btn: *ui.Node, lbl: *ui.Node } {
    const lbl = try ui.text(cx, label, .{
        .font_size = cx.tokens.tokens.font_size.sm,
        .font_weight = 500,
        .color = ui.arb.hex(0x1E222B),
    });
    const btn = try ui.box(cx, .{
        .padding = Padding.symmetric(5, 10),
        .corner_radius = 8,
        .background = ui.arb.hex(0xE6E9F2),
        .border_width = 1,
        .border_color = Color.rgba(0, 0, 0, 24),
        .cursor = .pointer,
        .align_items = .center,
        .justify = .center,
    }, .{lbl});
    btn.setTestId(test_id);
    btn.behavior.events.on_click = .{ .callback = cb, .context = &g_state };
    return .{ .btn = btn, .lbl = lbl };
}

fn makeStripeBackdrop(cx: *ui.Cx, h: f32) !*ui.Node {
    const colors = [_]Color{
        ui.arb.hex(0x3B82F6),
        ui.arb.hex(0xF8FAFC),
        ui.arb.hex(0x10B981),
        ui.arb.hex(0x1E293B),
        ui.arb.hex(0xF59E0B),
        ui.arb.hex(0xEC4899),
        ui.arb.hex(0x6366F1),
        ui.arb.hex(0xE2E8F0),
    };
    const row = try ui.box(cx, .{
        .position = .absolute,
        .inset = .{ .top = .{ .px = 0 }, .left = .{ .px = 0 } },
        .width = .{ .px = 800 },
        .height = .{ .px = h },
        .direction = .row,
        .overflow = .hidden,
        .corner_radius = 12,
    }, .{});
    var i: usize = 0;
    while (i < 24) : (i += 1) {
        const stripe = try ui.box(cx, .{
            .width = .{ .px = 34 },
            .height = .{ .px = h },
            .flex_shrink = 0,
            .background = colors[i % colors.len],
        }, .{});
        try row.appendChild(cx.allocator, stripe);
    }
    return row;
}

fn makeTabPill(cx: *ui.Cx, title: []const u8, active: bool) !*ui.Node {
    const lbl = try ui.text(cx, title, .{
        .font_size = ui.arb.px(12.5),
        .font_weight = if (active) 600 else 500,
        .color = if (active) Color.WHITE else ui.arb.hex(0x2B303B),
        .wrap = .none,
    });
    return ui.box(cx, .{
        .height = .{ .px = 28 },
        .padding = Padding.symmetric(0, 12),
        .corner_radius = 14,
        .background = if (active) ui.arb.hex(0x4F6EF7) else Color.rgba(0, 0, 0, 14),
        .align_items = .center,
        .justify = .center,
        .flex_shrink = 0,
    }, .{lbl});
}

fn makeHoverDemoTab(
    cx: *ui.Cx,
    bg: Color,
    fg: Color,
    hint_fg: Color,
    close_test_id: []const u8,
) !struct { tab: *ui.Node, title_group: *ui.Node, close_btn: *ui.Node } {
    const title = try ui.text(cx, "edge_fade_compositor_long.zig", .{
        .font_size = ui.arb.px(12.5),
        .font_weight = 500,
        .color = fg,
        .wrap = .none,
        .text_overflow = .ellipsis,
    });
    title.style.flex = 1;
    title.style.flex_shrink = 1;
    const hint = try ui.text(cx, "src/app", .{
        .font_size = cx.tokens.tokens.font_size.xs,
        .color = hint_fg,
        .wrap = .none,
    });
    hint.style.flex_shrink = 0;
    const title_group = try ui.box(cx, .{
        .direction = .row,
        .flex = 1,
        .min_width = 0,
        .height = .{ .px = 28 },
        .gap = 6,
        .align_items = .center,
        .overflow = .hidden,
    }, .{ title, hint });

    const x_txt = try ui.text(cx, "×", .{
        .font_size = cx.tokens.tokens.font_size.lg,
        .font_weight = 600,
        .color = fg,
    });
    const close_btn = try ui.box(cx, .{
        .position = .absolute,
        .inset = .{ .right = .{ .px = 6 }, .top = .{ .px = 4 } },
        .width = .{ .px = 20 },
        .height = .{ .px = 20 },
        .corner_radius = 10,
        .background = Color.rgba(0, 0, 0, 26),
        .align_items = .center,
        .justify = .center,
        .cursor = .pointer,
    }, .{x_txt});
    close_btn.setTestId(close_test_id);
    close_btn.behavior.events.on_click = .{ .callback = onCloseClick, .context = &g_state };

    const tab = try ui.box(cx, .{
        .width = .{ .px = 250 },
        .height = .{ .px = 28 },
        .padding = Padding.symmetric(0, 12),
        .corner_radius = 14,
        .background = bg,
        .position = .relative,
        .direction = .row,
        .align_items = .center,
    }, .{ title_group, close_btn });

    return .{ .tab = tab, .title_group = title_group, .close_btn = close_btn };
}

fn mountUI(cx: *ui.Cx, scope: *ui.Scope) anyerror!*ui.Node {
    g_state.cx = cx;
    cx.setTheme(&ui.theme.light);
    cx.window_active = true;

    const b_theme = try makeButton(cx, "btn-theme", "Theme: Light", onToggleTheme);
    const b_active = try makeButton(cx, "btn-window-active", "Window: Active", onToggleWindowActive);
    const b_mode = try makeButton(cx, "btn-ramp-mode", "Ramp: Strength Blend", onToggleRampMode);
    const b_s0 = try makeButton(cx, "btn-scroll-start", "Scroll: Start", onScrollStart);
    const b_s1 = try makeButton(cx, "btn-scroll-mid", "Scroll: Mid", onScrollMid);
    const b_s2 = try makeButton(cx, "btn-scroll-end", "Scroll: End", onScrollEnd);
    const b_hover = try makeButton(cx, "btn-hover-tab", "Tab Hover: ON", onToggleHover);
    g_state.theme_btn_label = b_theme.lbl;
    g_state.active_btn_label = b_active.lbl;
    g_state.mode_btn_label = b_mode.lbl;
    g_state.hover_btn_label = b_hover.lbl;

    const toolbar = try ui.box(cx, .{
        .direction = .row,
        .gap = 8,
        .align_items = .center,
        .flex_wrap = .wrap,
    }, .{ b_theme.btn, b_active.btn, b_mode.btn, b_s0.btn, b_s1.btn, b_s2.btn, b_hover.btn });

    const status = try ui.text(cx, "status", .{ .font_size = ui.arb.px(11.5), .color = ui.arb.hex(0x64748B) });
    g_state.status_label = status;

    // -------------------------------------------------------------------------
    // Scene 1: Liquid Glass Tab Track over high-contrast stripes
    // -------------------------------------------------------------------------
    const s1_title = try ui.text(cx, "Scene 1 — Liquid Glass Tab Track (Pinned sibling + Masked ScrollArea + '+' sibling over stripes)", .{
        .font_size = cx.tokens.tokens.font_size.md,
        .font_weight = 600,
        .color = ui.arb.hex(0x334155),
    });

    const pinned_pill = try makeTabPill(cx, "Pinned", false);
    const add_btn_lbl = try ui.text(cx, "+", .{ .font_size = cx.tokens.tokens.font_size.xl, .font_weight = 500, .color = ui.arb.hex(0x2B303B) });
    const add_btn = try ui.box(cx, .{
        .width = .{ .px = 28 },
        .height = .{ .px = 28 },
        .corner_radius = 14,
        .align_items = .center,
        .justify = .center,
        .flex_shrink = 0,
    }, .{add_btn_lbl});

    g_state.scroll_area = try W.ScrollArea(.{
        .width = 560,
        .height = 32,
        .direction = .horizontal,
    }).mount(scope, cx);
    g_state.scroll_viewport = g_state.scroll_area.container;
    g_state.scroll_viewport.setTestId("glass-scroll-viewport");
    g_state.scroll_area.content.style.direction = .row;
    g_state.scroll_area.content.style.gap = 6;
    g_state.scroll_area.content.style.align_items = .center;
    // Hide scrollbar tracks/thumbs just like TabBar & TabScroller.
    for (g_state.scroll_area.container.children.items) |child| {
        if (child != g_state.scroll_area.content) child.style.display = .none;
    }

    const tab_names = [_][]const u8{
        "workspace.md",
        "diff-patch.zig",
        "markdown-wysiwyg.ts",
        "long-scroll.md",
        "release-notes-v2.md",
        "edge_fade_compositor.zig",
        "liquid-glass-blur.metal",
        "tab_scroller.zig",
    };
    for (tab_names, 0..) |name, idx| {
        try g_state.scroll_area.content.appendChild(cx.allocator, try makeTabPill(cx, name, idx == 2));
    }

    g_state.glass_track_mount = try W.GlassBox(.{
        .corner_radius = 20,
        .width = 740,
        .height = 40,
        .padding = Padding.symmetric(4, 8),
    }).mountWithState(scope, cx);
    g_state.glass_track_mount.body.style.direction = .row;
    g_state.glass_track_mount.body.style.align_items = .center;
    g_state.glass_track_mount.body.style.gap = 8;
    try g_state.glass_track_mount.body.appendChild(cx.allocator, pinned_pill);
    try g_state.glass_track_mount.body.appendChild(cx.allocator, g_state.scroll_area.container);
    try g_state.glass_track_mount.body.appendChild(cx.allocator, add_btn);

    const s1_stage = try ui.box(cx, .{
        .width = .{ .px = 800 },
        .height = .{ .px = 76 },
        .position = .relative,
        .align_items = .center,
        .justify = .center,
        .corner_radius = 12,
        .overflow = .hidden,
    }, .{ try makeStripeBackdrop(cx, 76), g_state.glass_track_mount.box });

    // -------------------------------------------------------------------------
    // Scene 2: Hovered Tab Trailing Close/Unpin Mask (title + sibling hint)
    // -------------------------------------------------------------------------
    const s2_title = try ui.text(cx, "Scene 2 — Hovered Tab Trailing Mask (clear_right=14, right=10 over title + sibling folder hint)", .{
        .font_size = cx.tokens.tokens.font_size.md,
        .font_weight = 600,
        .color = ui.arb.hex(0x334155),
    });

    const hover_glass = try makeHoverDemoTab(cx, Color.TRANSPARENT, ui.arb.hex(0x1E222B), ui.arb.hex(0x64748B), "tab-close-glass");
    const hover_active = try makeHoverDemoTab(cx, ui.arb.hex(0x4F6EF7), Color.WHITE, Color.rgba(255, 255, 255, 180), "tab-close-active");
    g_state.hover_title_group_glass = hover_glass.title_group;
    g_state.hover_title_group_active = hover_active.title_group;
    g_state.hover_close_glass = hover_glass.close_btn;
    g_state.hover_close_active = hover_active.close_btn;

    g_state.glass_tab_mount = try W.GlassBox(.{
        .corner_radius = 18,
        .width = 560,
        .height = 40,
        .padding = Padding.symmetric(6, 10),
    }).mountWithState(scope, cx);
    g_state.glass_tab_mount.body.style.direction = .row;
    g_state.glass_tab_mount.body.style.align_items = .center;
    g_state.glass_tab_mount.body.style.gap = 12;
    try g_state.glass_tab_mount.body.appendChild(cx.allocator, hover_glass.tab);
    try g_state.glass_tab_mount.body.appendChild(cx.allocator, hover_active.tab);

    const s2_stage = try ui.box(cx, .{
        .width = .{ .px = 800 },
        .height = .{ .px = 70 },
        .position = .relative,
        .align_items = .center,
        .justify = .center,
        .corner_radius = 12,
        .overflow = .hidden,
    }, .{ try makeStripeBackdrop(cx, 70), g_state.glass_tab_mount.box });

    // -------------------------------------------------------------------------
    // Scene 3: Pixel Reference, Edge Cases & Uniform Isolation
    // -------------------------------------------------------------------------
    const s3_title = try ui.text(cx, "Scene 3 — Pixel Reference (Unmasked Before | Rounded+Asym+Clear | Multiply Blend | Opacity+Narrow | Unmasked After)", .{
        .font_size = cx.tokens.tokens.font_size.md,
        .font_weight = 600,
        .color = ui.arb.hex(0x334155),
    });

    // Unmasked swatch BEFORE masked composites (catches leaked uniforms).
    const before_box = try ui.box(cx, .{
        .width = .{ .px = 110 },
        .height = .{ .px = 96 },
        .corner_radius = 12,
        .background = ui.arb.hex(0xEF4444),
        .align_items = .center,
        .justify = .center,
    }, .{try ui.text(cx, "Unmasked\nBefore", .{ .font_size = ui.arb.px(11.5), .font_weight = 600, .color = Color.WHITE })});
    before_box.setTestId("swatch-before");

    // Asymmetric + clear_right + rounded clip + overlapping semi-transparent children.
    const asym_child_a = try ui.box(cx, .{
        .position = .absolute,
        .inset = .{ .left = .{ .px = 0 }, .top = .{ .px = 0 } },
        .width = .{ .px = 175 },
        .height = .{ .px = 96 },
        .background = Color.rgba(30, 64, 175, 220),
    }, .{});
    const asym_child_b = try ui.box(cx, .{
        .position = .absolute,
        .inset = .{ .left = .{ .px = 20 }, .top = .{ .px = 14 } },
        .width = .{ .px = 140 },
        .height = .{ .px = 68 },
        .corner_radius = 8,
        .background = Color.rgba(250, 204, 21, 185),
        .align_items = .center,
        .justify = .center,
    }, .{try ui.text(cx, "Asym+Clear\nRounded", .{ .font_size = cx.tokens.tokens.font_size.xs, .font_weight = 700, .color = ui.arb.hex(0x0F172A) })});
    const asym_box = try ui.box(cx, .{
        .width = .{ .px = 175 },
        .height = .{ .px = 96 },
        .corner_radius = 14,
        .overflow = .hidden,
        .position = .relative,
        .edge_fade = .{
            .top = 12,
            .right = 36,
            .clear_right = 16,
            .left = 24,
        },
    }, .{ asym_child_a, asym_child_b });
    asym_box.setTestId("pixel-ref-asym");

    // Non-normal blend (.multiply) + edge_fade (exercises composite.metal / BlendUniforms).
    const blend_box = try ui.box(cx, .{
        .width = .{ .px = 165 },
        .height = .{ .px = 96 },
        .corner_radius = 12,
        .background = ui.arb.hex(0x38BDF8),
        .blend_mode = .multiply,
        .align_items = .center,
        .justify = .center,
        .edge_fade = EdgeFade.horizontal(28, 36),
    }, .{try ui.text(cx, "Multiply +\nEdgeFade", .{ .font_size = ui.arb.px(11.5), .font_weight = 700, .color = ui.arb.hex(0x0F172A) })});
    blend_box.setTestId("pixel-ref-blend");

    // Opacity (0.75) + Narrow viewport (left=60 + right=60 > width=100 -> multiplicative smooth overlap).
    const narrow_box = try ui.box(cx, .{
        .width = .{ .px = 100 },
        .height = .{ .px = 96 },
        .corner_radius = 10,
        .background = ui.arb.hex(0x10B981),
        .opacity = 0.75,
        .align_items = .center,
        .justify = .center,
        .edge_fade = EdgeFade.horizontal(60, 60),
    }, .{try ui.text(cx, "Narrow\n60+60>100", .{ .font_size = ui.arb.px(10.5), .font_weight = 700, .color = Color.WHITE })});
    narrow_box.setTestId("pixel-ref-narrow");

    // Unmasked swatch AFTER masked composites (proves zero uniform leakage!).
    const after_box = try ui.box(cx, .{
        .width = .{ .px = 110 },
        .height = .{ .px = 96 },
        .corner_radius = 12,
        .background = ui.arb.hex(0x8B5CF6),
        .align_items = .center,
        .justify = .center,
    }, .{try ui.text(cx, "Unmasked\nAfter", .{ .font_size = ui.arb.px(11.5), .font_weight = 600, .color = Color.WHITE })});
    after_box.setTestId("swatch-after");

    const s3_cards = try ui.box(cx, .{
        .direction = .row,
        .gap = 14,
        .align_items = .center,
        .justify = .center,
        .padding = Padding.symmetric(14, 16),
    }, .{ before_box, asym_box, blend_box, narrow_box, after_box });

    const s3_stage = try ui.box(cx, .{
        .width = .{ .px = 800 },
        .height = .{ .px = 128 },
        .position = .relative,
        .align_items = .center,
        .justify = .center,
        .corner_radius = 12,
        .overflow = .hidden,
    }, .{ try makeStripeBackdrop(cx, 128), s3_cards });

    const root = try ui.box(cx, .{
        .direction = .column,
        .width = .fill(),
        .height = .fill(),
        .padding = Padding.all(20),
        .gap = 12,
        .background = ui.arb.hex(0xF3F4F8),
    }, .{
        toolbar,
        status,
        s1_title,
        s1_stage,
        s2_title,
        s2_stage,
        s3_title,
        s3_stage,
    });
    g_state.root = root;

    // Position the scroll area at Mid initially so both left & right fades are immediately visible.
    root.addBeforeRender(struct {
        var initialized = false;
        fn hook(_: *ui.Node) void {
            if (!initialized and g_state.scroll_area.state.content_width > g_state.scroll_area.state.viewport_width + 1) {
                initialized = true;
                const s = g_state.scroll_area.state;
                setDemoScrollX((s.content_width - s.viewport_width) * 0.45);
            }
            updateScrollFade(&g_state);
            updateHoverTabs(&g_state);
            syncLabels(&g_state);
        }
    }.hook);

    return root;
}

pub fn main(init: std.process.Init) !void {
    var gpa = std.heap.DebugAllocator(.{}){};
    defer _ = gpa.deinit();

    const app = try runtime.App.init(gpa.allocator(), .{
        .io = init.io,
        .window = .{ .width = 860, .height = 560, .title = "Zenit EdgeFade Demo" },
    });
    defer app.deinit();
    g_state.app = app;

    try app.runWith(mountUI);
}
