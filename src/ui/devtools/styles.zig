//! DevTools v2 presentation palette & Liquid Glass helpers (Quiet Monochrome + Single Focal Signal).
//!
//! 95% neutral ink & surface hierarchy; saturated color is reserved exclusively for
//! high-signal focal points: selected row, active Locator mode, over-budget frame spikes,
//! and console errors.
const std = @import("std");
const core = @import("core").ui_core;
const Color = core.Color;
const Node = core.Node;

pub const Palette = struct {
    // Surfaces
    canvas_bg: Color,
    sidebar_bg: Color,
    surface_subtle: Color,
    pill_bg: Color,
    nav_track_bg: Color,
    nav_track_border: Color,
    nav_active_bg: Color,
    nav_active_border: Color,
    nav_active_icon: Color,
    nav_inactive_icon: Color,
    nav_inactive_fg: Color,
    input_bg: Color,
    state_card_bg: Color,

    // Borders (1px hairlines)
    border: Color,
    border_strong: Color,
    border_subtle: Color,

    // Text hierarchy
    fg_primary: Color,
    fg_secondary: Color,
    fg_muted: Color,

    // Elements tree
    row_selected_bg: Color,
    row_selected_accent: Color,
    row_selected_fg: Color,
    row_hover_bg: Color,
    component_label: Color,
    component_pill_bg: Color,
    component_pill_border: Color,
    text_preview: Color,
    muted: Color,

    // Focal accents
    accent: Color,
    accent_soft_bg: Color,
    accent_border: Color,

    // Locator (Teal active beacon)
    locator_bg: Color,
    locator_fg: Color,
    locator_banner_bg: Color,
    locator_banner_border: Color,
    locator_dot: Color,
    locator_prefix: Color,

    // Semantic (used sparingly: errors, warnings, spikes)
    err_bg: Color,
    err_drawer_bg: Color,
    err_fg: Color,
    err_edge: Color,
    err_badge_bg: Color,
    warn_edge: Color,
    warn_fg: Color,
    spike_amber: Color,
    spike_amber_mid: Color,
    spike_amber_light: Color,

    // Profiler slate ramp (healthy frames)
    bar_gpu: Color,
    bar_render: Color,
    bar_layout: Color,
    bar_idle: Color,

    // Legacy alias kept for sub-panels
    event_name: Color,
};

pub fn palette(tokens: *const core.theme.ThemeTokens) Palette {
    const c = tokens.tokens.color;
    const is_dark = tokens.scheme == .dark;
    return .{
        // Surfaces derived directly from Zenit ThemeTokens
        .canvas_bg = c.bg_primary,
        .sidebar_bg = c.bg_secondary,
        .surface_subtle = c.surface_inset,
        .pill_bg = if (is_dark) c.bg_active else c.bg_secondary,
        .nav_track_bg = c.surface_inset,
        .nav_track_border = c.border,
        .nav_active_bg = c.bg_primary,
        .nav_active_border = c.border_strong,
        .nav_active_icon = c.accent,
        .nav_inactive_icon = c.fg_tertiary,
        .nav_inactive_fg = c.fg_secondary,
        .input_bg = c.input_bg,
        .state_card_bg = c.surface_inset,

        // Borders (1px hairlines)
        .border = c.border,
        .border_strong = c.border_strong,
        .border_subtle = c.separator,

        // Text hierarchy
        .fg_primary = c.fg_primary,
        .fg_secondary = c.fg_secondary,
        .fg_muted = c.fg_tertiary,

        // Elements tree
        .row_selected_bg = c.list_selection_bg,
        .row_selected_accent = c.accent,
        .row_selected_fg = c.selection_fg,
        .row_hover_bg = c.list_hover_bg,
        .component_label = c.fg_secondary,
        .component_pill_bg = if (is_dark) c.bg_active else c.bg_secondary,
        .component_pill_border = c.border,
        .text_preview = c.fg_tertiary,
        .muted = c.fg_tertiary,

        // Focal accents
        .accent = c.accent,
        .accent_soft_bg = c.accent_subtle,
        .accent_border = c.accent_border,

        // Source-tag accent (semantic success/info tone from theme)
        .locator_bg = c.accent,
        .locator_fg = c.button_primary_fg,
        .locator_banner_bg = c.accent_subtle,
        .locator_banner_border = c.accent_border,
        .locator_dot = c.success,
        .locator_prefix = c.success,

        // Semantic (errors, warnings, spikes)
        .err_bg = c.danger_subtle,
        .err_drawer_bg = c.surface_danger,
        .err_fg = c.danger,
        .err_edge = c.danger,
        .err_badge_bg = c.danger_tag_bg,
        .warn_edge = c.warning_border,
        .warn_fg = c.warning,
        .spike_amber = c.warning,
        .spike_amber_mid = c.warning,
        .spike_amber_light = c.warning_border,

        // Profiler monochrome ramp derived from theme ink/border hierarchy
        .bar_gpu = c.fg_secondary,
        .bar_render = c.fg_tertiary,
        .bar_layout = c.border_strong,
        .bar_idle = c.border,

        .event_name = c.fg_primary,
    };
}

/// Apply floating Liquid Glass pill material (nw2zC / uhD4W titlebar capsules).
pub fn applyLiquidGlassPill(node: *Node, allocator: std.mem.Allocator, t: *const core.theme.ThemeTokens, radius: f32) !void {
    const is_dark = t.scheme == .dark;
    const c = t.tokens.color;
    const base_bg = c.bg_primary;
    node.setBackground(Color.rgba(base_bg.r, base_bg.g, base_bg.b, if (is_dark) 196 else 218));
    node.style.border = .{
        .overlay = true,
        .width = 1,
        .color = if (is_dark) c.border_strong else c.border,
        .radius = radius,
    };
    const ext = try node.style.ensureExtFallible(allocator);
    ext.glass = .{
        .backdrop_blur = 14,
        .glass_tint = Color.rgba(base_bg.r, base_bg.g, base_bg.b, if (is_dark) 168 else 136),
        .glass_intensity = 0.72,
        .specular_opacity = if (is_dark) 0.08 else 0.14,
        .specular_saturation = 3.5,
        .warp_gain = 0.28,
        .center_thickness = 0.8,
        .edge_field_strength = 0.26,
        .bezel_width = 0.12,
    };
    ext.setShadow(.{
        .color = t.tokens.shadow.sm.color,
        .blur = 12,
        .offset_x = 0,
        .offset_y = 3,
    });
}

/// Apply floating Liquid Glass sidebar panel material (Elements left tree floating card, r=12).
pub fn applyLiquidGlassPanel(node: *Node, allocator: std.mem.Allocator, t: *const core.theme.ThemeTokens) !void {
    const is_dark = t.scheme == .dark;
    const c = t.tokens.color;
    const base_bg = c.bg_secondary;
    node.setBackground(Color.rgba(base_bg.r, base_bg.g, base_bg.b, if (is_dark) 224 else 230));
    node.style.border = .{
        .overlay = true,
        .width = 1,
        .color = c.border,
        .radius = 12,
    };
    const ext = try node.style.ensureExtFallible(allocator);
    ext.glass = .{
        .backdrop_blur = 20,
        .glass_tint = Color.rgba(base_bg.r, base_bg.g, base_bg.b, if (is_dark) 184 else 168),
        .glass_intensity = 0.85,
        .specular_opacity = if (is_dark) 0.08 else 0.16,
        .specular_saturation = 4.0,
        .warp_gain = 0.45,
        .center_thickness = 1.6,
        .edge_field_strength = 0.45,
        .bezel_width = 0.14,
    };
    ext.setShadow(.{
        .color = t.tokens.shadow.sm.color,
        .blur = 18,
        .offset_x = 0,
        .offset_y = 6,
    });
}

/// Apply native macOS 27 `NSScrollPocket` progressive blur (ThinFilm + progressive BlurGradient)
/// onto a hit-transparent header backdrop band. Zero extra component overhead and OOM-safe.
pub fn applyProgressiveHeaderBlur(node: *Node, allocator: std.mem.Allocator, t: *const core.theme.ThemeTokens) !void {
    const p = palette(t);
    const is_dark = t.scheme == .dark;
    const ext = try node.style.ensureExtFallible(allocator);
    ext.hit_behavior = .pass_through;
    var tf = if (is_dark) core.ThinFilm.dark else core.ThinFilm.light;
    tf.background = p.canvas_bg;
    const profile = [_]core.BlurGradient.Stop{
        .{ .pos = 0, .strength = 1 },
        .{ .pos = 0.1542, .strength = 0.9193 },
        .{ .pos = 0.8279, .strength = 0.529 },
        .{ .pos = 1, .strength = 0.374 },
    };
    ext.glass = .{
        .backdrop_blur = 2.8175,
        .glass_intensity = 0,
        .backdrop_brightness = 1,
        .backdrop_saturation = 1,
        .tint_mode = .surface,
        .native_tint_mode = 0,
        .glass_tint = Color.rgba(255, 255, 255, 0),
        .specular_opacity = 0,
        .native_rim_luma = 0,
        .refraction_level = 0,
        .lens_bezel_px = 0,
        .lens_edge_blur = 1,
        .capture_clamp = true,
        .a11y_exempt = true,
        .blur_gradient = (core.BlurGradient{
            .direction = .to_bottom,
            .strength = 1,
            .progressive = true,
        }).withStops(&profile),
        .thin_film = tf,
    };
}
