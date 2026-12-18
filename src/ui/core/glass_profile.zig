//! Platform glass profiles. Apple ships two Liquid Glass renderings: macOS (AppKit /
//! SwiftUI on the Mac) and iOS (UIKit / SwiftUI on iPhone and iPad). They differ in measured
//! optics (blur, coating, tint response, rim, dispersion) and in adaptive / motion behaviour,
//! so every measured value lives in a profile selected by `GlassIdiom`, the way
//! `UIUserInterfaceIdiom` selects platform behaviour.
//!
//! A profile is a set of resolver functions plus scalar parameter groups: the macOS material is
//! a fitted function with its own functional form (size tables, family interpolation), and a
//! platform measured later need not share that form. Each profile records where its baseline
//! came from (`baseline`).
const std = @import("std");
const core_types = @import("types.zig");
const theme = @import("../theme.zig");
const Color = core_types.Color;
const a11y_preferences = @import("../a11y/preferences.zig");

pub const GlassIdiom = core_types.GlassIdiom;

/// Where a profile's numbers come from.
pub const Baseline = enum {
    /// Fitted to native captures (see docs/GLASS_NATIVE_FIDELITY.md).
    measured,
    /// Some groups fitted to native captures, the rest inherited from another profile; each
    /// field documents which (see `ios`).
    partial,
    /// Not yet captured: values are copied from another profile and must not be cited as native.
    placeholder,
};

/// Regular glass coating in sRGB-encoded space (after the chroma boost):
///   light family: out = veil * a + brightness * in * (1 - a)
///   dark family:  out = offset + gain * in            (a = 1 - gain, veil = offset / a)
/// Each pair is {small, large}, interpolated over the shorter side in `ramp` (logical px).
pub const CoatingModel = struct {
    ramp: [2]f32,
    light_alpha: [2]f32,
    /// Light veil gray (0-255).
    light_veil: [2]f32,
    /// Backdrop gain before the light veil (1 = none).
    light_brightness: f32 = 1.0,
    dark_gain: [2]f32,
    /// Dark output over black (0-255).
    dark_offset: [2]f32,
    /// Chroma gain after the veil, light and dark families.
    light_chroma: [2]f32,
    dark_chroma: [2]f32,
    /// Drop shadow alpha (regular only; clear has none), light and dark families.
    light_shadow: [2]f32 = .{ 0.095, 0.095 },
    dark_shadow: [2]f32 = .{ 0.039, 0.039 },
    /// Shorter-side range the shadow pair is interpolated over; null = `ramp`. (macOS 27: the
    /// coating settles by 96 px, the shadow keeps deepening to ~160.)
    shadow_ramp: ?[2]f32 = null,
    /// Measured non-affine coating at the ramp's {small, large} ends: backdrop-gray transfer
    /// curves (0-255 output at input 0, 16, ..., 256), interpolated over `ramp` like the affine
    /// pairs, which stay the best lines for paths that need an affine coating. null = affine.
    light_curve: ?[2][17]f32 = null,
    dark_curve: ?[2][17]f32 = null,
    /// Measured inactive-window backdrop-gray transfer curves (0-255 at 0, 16, ..., 256;
    /// size-independent on macOS 27). null = use `InactiveParams` affine veils (macOS 26.4 / iOS).
    inactive_light_curve: ?[17]f32 = null,
    inactive_dark_curve: ?[17]f32 = null,
    /// Clear glass coating (both appearances): out = offset + gain * in in sRGB.
    clear: ClearCoating = .{},
    /// Rim target of untinted regular glass; null = the macOS 26.4 fit (GlassBox nativeRim).
    rim: ?RimTarget = null,
    /// Compact elements (shorter side <= `compact.max_dim`, the ones that flip family) use
    /// their own coating; null = the ramp's small end for every size. Between max_dim and
    /// ramp[0] the ramp's small end applies (constant below the ramp).
    compact: ?CompactCoating = null,
};

/// Clear glass: out = offset + gain * in (sRGB, every appearance). macOS 26.4: 19 + 1.04 in.
pub const ClearCoating = struct {
    offset: f32 = 19,
    /// 26.4 default: written so the shader brightness gain / (1 - 19/255) is exactly the
    /// calibrated 1.124.
    gain: f32 = 1.124 * (236.0 / 255.0),
};

/// Untinted regular rim: the 1.25 pt rim mixes toward offset + luma * body (0-255, body luma),
/// per family at the {small, large} ends of `ramp` (shorter side). Alpha, chroma and the profile
/// ratio stay the 26.4 fit.
pub const RimTarget = struct {
    ramp: [2]f32,
    light_offset: [2]f32,
    light_luma: [2]f32,
    dark_offset: [2]f32,
    dark_luma: [2]f32,
    /// Hairline outside the shape and bright-rim orientation (core_types.EdgeLine) per appearance;
    /// null = none (the macOS 26.4 rim).
    edge_light: ?core_types.EdgeLine = null,
    edge_dark: ?core_types.EdgeLine = null,
};

/// Coating that follows the system Liquid Glass tint amount (macOS 27 System Settings >
/// Appearance; `a11y_preferences.glassTintAmount()`): the coating measured at each setting in
/// `amounts` (ascending, 0..1), interpolated linearly between neighbours. AppKit applies the
/// setting to regular glass only (clear is unchanged), so it only replaces `coating`.
pub const TintAmountCoating = struct {
    amounts: []const f32,
    coatings: []const CoatingModel,

    /// Coating at `amount` (clamped to the measured range).
    pub fn at(self: *const TintAmountCoating, amount: f32) CoatingModel {
        const a = self.amounts;
        std.debug.assert(a.len == self.coatings.len and a.len > 0);
        if (amount <= a[0]) return self.coatings[0];
        for (1..a.len) |i| {
            if (amount <= a[i]) return lerpCoating(&self.coatings[i - 1], &self.coatings[i], (amount - a[i - 1]) / (a[i] - a[i - 1]));
        }
        return self.coatings[a.len - 1];
    }
};

fn lerpPair(a: [2]f32, b: [2]f32, t: f32) [2]f32 {
    return .{ a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t };
}

/// Field-wise linear blend of two coatings measured at neighbouring tint amounts. Both must
/// share `ramp` and the presence of `compact` (they describe one material at two settings).
pub fn lerpCoating(a: *const CoatingModel, b: *const CoatingModel, t: f32) CoatingModel {
    std.debug.assert(a.ramp[0] == b.ramp[0] and a.ramp[1] == b.ramp[1]);
    std.debug.assert((a.compact == null) == (b.compact == null));
    var out = a.*;
    inline for (.{ "light_alpha", "light_veil", "dark_gain", "dark_offset", "light_chroma", "dark_chroma", "light_shadow", "dark_shadow" }) |f| {
        @field(out, f) = lerpPair(@field(a, f), @field(b, f), t);
    }
    out.light_brightness = a.light_brightness + (b.light_brightness - a.light_brightness) * t;
    std.debug.assert(std.meta.eql(a.shadow_ramp, b.shadow_ramp));
    // The rim target is a function of the body, which already carries the setting.
    std.debug.assert(std.meta.eql(a.rim, b.rim));
    out.clear = .{ .offset = a.clear.offset + (b.clear.offset - a.clear.offset) * t, .gain = a.clear.gain + (b.clear.gain - a.clear.gain) * t };
    inline for (.{ "light_curve", "dark_curve" }) |f| {
        std.debug.assert((@field(a, f) == null) == (@field(b, f) == null));
        if (@field(a, f)) |ca| {
            const cb = @field(b, f).?;
            var c: [2][17]f32 = undefined;
            for (0..2) |e| for (0..17) |k| {
                c[e][k] = ca[e][k] + (cb[e][k] - ca[e][k]) * t;
            };
            @field(out, f) = c;
        }
    }
    inline for (.{ "inactive_light_curve", "inactive_dark_curve" }) |f| {
        std.debug.assert((@field(a, f) == null) == (@field(b, f) == null));
        if (@field(a, f)) |ca| {
            const cb = @field(b, f).?;
            var c: [17]f32 = undefined;
            for (0..17) |k| c[k] = ca[k] + (cb[k] - ca[k]) * t;
            @field(out, f) = c;
        }
    }
    if (a.compact) |ca| {
        const cb = b.compact.?;
        var c = ca;
        inline for (.{ "max_dim", "light_alpha", "light_veil", "light_brightness", "dark_gain", "dark_offset", "light_chroma", "dark_chroma", "light_shadow", "dark_shadow", "blur_dim" }) |f| {
            @field(c, f) = @field(ca, f) + (@field(cb, f) - @field(ca, f)) * t;
        }
        std.debug.assert(ca.light_curve == null and ca.dark_curve == null);
        out.compact = c;
    }
    return out;
}

/// Coating of compact elements. Every field is required, so a profile cannot enable the compact
/// coating with an unfilled (zero) coefficient.
pub const CompactCoating = struct {
    max_dim: f32,
    light_alpha: f32,
    light_veil: f32,
    light_brightness: f32,
    dark_gain: f32,
    dark_offset: f32,
    light_chroma: f32,
    dark_chroma: f32,
    light_shadow: f32,
    dark_shadow: f32,
    /// Blur bank lookup size (shorter side, logical px).
    blur_dim: f32,
    /// Measured non-affine coating as a backdrop-luma transfer curve (0-255 output at input
    /// 0, 16, ..., 256); null = the affine coefficients above. With a curve the light backdrop
    /// gain is part of the curve.
    light_curve: ?[17]f32,
    dark_curve: ?[17]f32,
};

/// Which material family to resolve. Adaptive glass (regular, untinted) renders an explicit
/// family, which can differ from the appearance (a compact element over a bright backdrop in
/// dark appearance is light); clear and tinted glass follow the appearance.
pub const MaterialFamily = enum { appearance, light, dark };

/// Material resolver: style + tint + laid-out size + material family -> resolved material.
pub const MaterialFn = *const fn (
    profile: *const GlassProfile,
    tokens: *const theme.ThemeTokens,
    readability: GlassBoxReadability,
    emphasis: GlassBoxEmphasis,
    style: GlassEffectStyle,
    tint: ?Color,
    width: f32,
    height: f32,
    radius: f32,
    live_luminance: ?f32,
    family: MaterialFamily,
) ResolvedGlassBoxStyle;

/// Adaptive light/dark family switch of small regular glass (see adaptiveFamilyStep).
pub const FamilyParams = struct {
    /// Elements whose shorter side exceeds this (logical px) never flip.
    flip_max_dim: f32,
    /// Whether tinted (Glass.tint) regular glass flips family too. iOS: yes (a fresh 120 x 60
    /// red-tinted glass over black reads 255,47,47 in the light appearance, the dark-appearance
    /// value); macOS: no (244,40,40 light vs 255,47,47 dark).
    tinted_adapts: bool,
    /// Light appearance: enter the dark family below / leave it above this sRGB backdrop luma.
    enter_dark_luma: f32,
    exit_dark_luma: f32,
    /// Dark appearance: enter the light family above / leave it below this luma.
    dark_appearance_enter_light_luma: f32,
    dark_appearance_exit_light_luma: f32,
    /// Material crossfade: critically damped spring response (s) and onset delay (s).
    to_dark_response_s: f32,
    to_light_response_s: f32,
    to_dark_delay_s: f32,
    to_light_delay_s: f32,
    /// Content ink (vibrancy) crossfade, measured separately from the material.
    ink_to_dark_response_s: f32,
    ink_to_light_response_s: f32,
    ink_to_dark_delay_s: f32,
    ink_to_light_delay_s: f32,
    /// A fresh effect is drawn in the appearance family from its first frame and switches to its
    /// backdrop's family this long after it first appears (native_family_fresh.swift).
    fresh_to_dark_delay_s: f32,
    fresh_to_light_delay_s: f32,
};

/// `glassEffectTransition(.materialize)` durations.
pub const MaterializeParams = struct {
    appear_ms: f64,
    disappear_ms: f64,
};

/// System `.glass` button press: constant sRGB offset of the body on the pressed frame.
pub const PressParams = struct {
    glass_button_light: f32,
    glass_button_dark: f32,
};

/// Window not key: tint dropped, coating flattened (rim and shadow removed).
pub const InactiveParams = struct {
    /// Gray coating replacing Glass.tint, and its chroma gain.
    tint_veil: Color,
    tint_saturation: f32,
    /// Untinted regular, light and dark families.
    plain_veil: Color,
    dark_veil: Color,
    /// Outer hairline kept on inactive untinted regular glass (macOS 27: crisp 0.5 pt
    /// hairline all around the flattened capsule); null = none (macOS 26.4 / iOS).
    edge_line: ?core_types.EdgeLine = null,
};

pub const GlassProfile = struct {
    /// The coating to render with under the system tint amount `amount` (null = the platform
    /// reports no setting).
    pub fn coatingFor(self: *const GlassProfile, amount: ?f32) CoatingModel {
        const table = self.tint_amount orelse return self.coating;
        return table.at(amount orelse return self.coating);
    }

    idiom: GlassIdiom,
    baseline: Baseline,
    /// Default `cornerRadius` of the platform glass view.
    default_corner_radius: f32,
    material: MaterialFn,
    /// Coating when the system reports no tint amount (or `tint_amount` is null).
    coating: CoatingModel,
    /// Coating per system Liquid Glass tint amount; null = the setting does not apply.
    tint_amount: ?TintAmountCoating = null,
    family: FamilyParams,
    materialize: MaterializeParams,
    press: PressParams,
    inactive: InactiveParams,
};

/// macOS 26.4 (AppKit NSGlassEffectView / SwiftUI glassEffect), see
/// docs/GLASS_NATIVE_FIDELITY.md and scripts/glass_native_model.
pub const macos: GlassProfile = .{
    .idiom = .macos,
    .baseline = .measured,
    // NSGlassEffectView().cornerRadius == 8
    .default_corner_radius = 8,
    .material = fittedMaterial,
    // Native regular on gray 128: light 213 + 0.137 in at every size; dark capsule 20 + 0.21 in,
    // large panel 14 + 0.30 in (gray, blue and red backdrops). Chroma gain light 0.39 -> 0.73,
    // dark 0.78 -> 0.93.
    .coating = .{
        .ramp = .{ 64, 160 },
        .light_alpha = .{ 0.863, 0.863 },
        .light_veil = .{ 247, 247 },
        .dark_gain = .{ 0.21, 0.30 },
        .dark_offset = .{ 20, 14 },
        .light_chroma = .{ 0.39, 0.73 },
        .dark_chroma = .{ 0.78, 0.93 },
    },
    .family = .{
        // native_family_flip.swift: small regular elements (<= 64 px) flip on their own
        // backdrop; >= 96 px never flip.
        .flip_max_dim = 64,
        .tinted_adapts = false,
        .enter_dark_luma = 48.0 / 255.0,
        .exit_dark_luma = 120.0 / 255.0,
        .dark_appearance_enter_light_luma = 232.0 / 255.0,
        .dark_appearance_exit_light_luma = 164.0 / 255.0,
        // native_family_transition.swift
        .to_dark_response_s = 0.37,
        .to_light_response_s = 0.50,
        .to_dark_delay_s = 0.045,
        .to_light_delay_s = 0.050,
        .ink_to_dark_response_s = 0.51,
        .ink_to_light_response_s = 0.355,
        .ink_to_dark_delay_s = 0.055,
        .ink_to_light_delay_s = 0.025,
        .fresh_to_dark_delay_s = 0.150,
        .fresh_to_light_delay_s = 0.207,
    },
    // native_materialize.swift: smoothstep-shaped, not an alpha fade
    .materialize = .{ .appear_ms = 420, .disappear_ms = 270 },
    // Native .glass button (gray 128 / white / dark 40 agree)
    .press = .{ .glass_button_light = -19.8 / 255.0, .glass_button_dark = 17.7 / 255.0 },
    .inactive = .{
        // native_tint_backdrop.swift inactive: every tint reads the same gray
        .tint_veil = Color.rgba(213, 213, 213, 229),
        .tint_saturation = 0.2 / (1.0 - 0.898),
        // white 249 -> 242, black 210 -> 217
        .plain_veil = Color.rgba(241, 241, 241, 230),
        // native_dark_inactive.swift: out = 41 + 0.125 * in
        .dark_veil = Color.rgba(47, 47, 47, 223),
    },
};

/// macOS 27 (27.2.1, 26B131; AppKit NSGlassEffectView / SwiftUI glassEffect), selected when the
/// platform reports the system Liquid Glass tint amount (`GlassIdiom.profile`). Measured in
/// background mode (scripts/glass_native_model: native_diag.swift with NATIVE_DIAG_BACKGROUND=1
/// and `-NSGlassTintAmount x` over make_tint_fixtures.py; fit_tint_amount_coating.py), against the
/// same scenes through glass_reference_probe. What changed from 26.4:
/// - the regular coating follows the system setting (System Settings > Appearance, global float
///   default NSGlassTintAmount): over black a 36 pt capsule reads 101 at 0, 132 at 0.5, 177 at 1
///   (26.4: 213); chroma gain 1.0 at 0 down to 0.5-0.57 at 1. Not API: NSGlassEffectView and
///   SwiftUI Glass gained no transparency parameter in the 27.2 SDK;
/// - the dark coating saturates (non-affine: knots, ~85 over white at 1 for large glass);
/// - no adaptive light / dark family flip: persistent 44 pt glass scrolled from white onto black
///   keeps the light coating (native_family_flip.swift, both ends of the setting);
/// - the drop shadow deepens with size up to ~160 (compact capsules barely cast one) and does
///   not depend on the setting;
/// - clear is 35 + 0.913 in (26.4: 19 + 1.04 in), still without a shadow, independent of the
///   setting.
/// Everything else (lens, blur, rim, tint mixing, motion) is inherited from 26.4.
pub const macos27: GlassProfile = blk: {
    var p = macos;
    p.tint_amount = .{ .amounts = &macos27_tint_amounts, .coatings = &macos27_tint_coatings };
    // Only reached if the setting disappears at run time: the clear end.
    p.coating = macos27_tint_coatings[0];
    p.family.flip_max_dim = 0;
    p.inactive.edge_line = core_types.EdgeLine.inactive;
    break :blk p;
};

const macos27_clear: ClearCoating = .{ .offset = 35, .gain = 0.913 };
/// fit_tint_amount_rim.py (differential against the 26.4 rim on the same scenes, tint 0 and 1,
/// gray >= 64): light 77.9 + 0.753 body (<= 64) / 77.0 + 0.754 (>= 128), dark 71.0 + 1.041 /
/// 71.8 + 0.835; rms 3.2-7.1 levels of target.
const macos27_rim: RimTarget = .{
    .ramp = .{ 64, 128 },
    .light_offset = .{ 77.9, 77.0 },
    .light_luma = .{ 0.753, 0.754 },
    .dark_offset = .{ 71.0, 71.8 },
    .dark_luma = .{ 1.041, 0.835 },
    .edge_light = core_types.EdgeLine.light,
    .edge_dark = core_types.EdgeLine.dark,
};
const macos27_tint_amounts = [_]f32{ 0, 0.5, 1 };
const macos27_tint_coatings = [_]CoatingModel{
    // NSGlassTintAmount 0: knot error mean 0.83 max 3.77 levels
    .{
        .ramp = .{ 64, 102 },
        .light_alpha = .{ 0.4082, 0.3993 },
        .light_veil = .{ 253.3, 268 },
        .dark_gain = .{ 0.6001, 0.4574 },
        .dark_offset = .{ 46.55, 49.42 },
        .light_chroma = .{ 1.166, 1.174 },
        .dark_chroma = .{ 1.081, 0.9845 },
        .light_shadow = .{ 0.01545, 0.122 },
        .dark_shadow = .{ 0.01702, 0.2022 },
        .shadow_ramp = .{ 64, 160 },
        .clear = macos27_clear,
        .rim = macos27_rim,
        .light_curve = .{ .{ 102.0, 112.0, 122.0, 131.9, 141.8, 151.4, 160.9, 170.5, 180.0, 189.4, 198.9, 208.1, 217.2, 226.5, 235.8, 244.6, 253.5 }, .{ 103.7, 114.2, 124.7, 135.2, 145.7, 156.0, 166.3, 176.7, 187.0, 197.0, 207.0, 216.0, 225.0, 233.2, 241.3, 247.9, 254.4 } },
        .dark_curve = .{ .{ 32.0, 47.0, 62.0, 75.5, 89.0, 101.0, 113.0, 123.5, 134.0, 142.9, 151.9, 158.9, 165.9, 171.5, 177.0, 181.1, 185.2 }, .{ 32.0, 44.8, 57.7, 70.2, 82.7, 93.8, 104.9, 113.6, 122.3, 128.8, 135.3, 139.3, 143.3, 145.2, 147.0, 146.5, 146.0 } },
        .inactive_light_curve = .{ 102.0, 111.0, 120.0, 128.0, 137.0, 146.0, 155.0, 163.0, 171.0, 180.0, 188.0, 196.0, 204.0, 213.0, 221.0, 229.0, 236.5 },
        .inactive_dark_curve = .{ 20.0, 37.0, 52.0, 67.0, 81.0, 94.0, 106.0, 117.0, 127.0, 137.0, 146.0, 154.0, 160.0, 167.0, 172.0, 177.0, 180.2 },
    },
    // NSGlassTintAmount 0.5: knot error mean 0.85 max 3.50 levels
    .{
        .ramp = .{ 64, 102 },
        .light_alpha = .{ 0.5265, 0.5308 },
        .light_veil = .{ 254, 262.4 },
        .dark_gain = .{ 0.6001, 0.3593 },
        .dark_offset = .{ 46.55, 53.06 },
        .light_chroma = .{ 0.9328, 0.9889 },
        .dark_chroma = .{ 1.081, 0.9434 },
        .light_shadow = .{ 0.01545, 0.122 },
        .dark_shadow = .{ 0.01702, 0.2022 },
        .shadow_ramp = .{ 64, 160 },
        .clear = macos27_clear,
        .rim = macos27_rim,
        .light_curve = .{ .{ 132.8, 140.8, 148.8, 156.4, 164.0, 171.9, 179.9, 187.4, 194.9, 202.4, 209.9, 217.4, 224.9, 232.3, 239.7, 246.8, 253.9 }, .{ 135.7, 144.5, 153.3, 161.4, 169.5, 177.9, 186.3, 194.3, 202.3, 209.8, 217.3, 224.3, 231.3, 237.5, 243.7, 249.0, 254.3 } },
        .dark_curve = .{ .{ 32.0, 47.0, 62.0, 75.5, 89.0, 101.0, 113.0, 123.5, 134.0, 142.9, 151.9, 158.9, 165.9, 171.5, 177.0, 181.1, 185.2 }, .{ 32.0, 44.7, 57.3, 69.3, 81.3, 91.3, 101.3, 108.7, 116.0, 120.6, 125.1, 127.1, 129.0, 128.2, 127.3, 124.4, 121.5 } },
        .inactive_light_curve = .{ 133.0, 140.0, 147.0, 154.0, 161.0, 168.0, 175.0, 182.0, 188.0, 195.0, 202.0, 208.0, 215.0, 221.0, 228.0, 234.0, 240.4 },
        .inactive_dark_curve = .{ 20.0, 37.0, 52.0, 67.0, 81.0, 94.0, 106.0, 117.0, 127.0, 137.0, 146.0, 154.0, 160.0, 167.0, 172.0, 177.0, 180.2 },
    },
    // NSGlassTintAmount 1: knot error mean 0.79 max 3.63 levels
    .{
        .ramp = .{ 64, 102 },
        .light_alpha = .{ 0.7054, 0.7226 },
        .light_veil = .{ 254.2, 257.8 },
        .dark_gain = .{ 0.2989, 0.2074 },
        .dark_offset = .{ 39.5, 42 },
        .light_chroma = .{ 0.5813, 0.7603 },
        .dark_chroma = .{ 0.5515, 0.591 },
        .light_shadow = .{ 0.01545, 0.122 },
        .dark_shadow = .{ 0.01702, 0.2022 },
        .shadow_ramp = .{ 64, 160 },
        .clear = macos27_clear,
        .rim = macos27_rim,
        .light_curve = .{ .{ 178.8, 183.8, 188.8, 193.4, 198.0, 203.0, 207.9, 212.9, 217.8, 222.4, 226.9, 231.4, 235.9, 240.4, 244.9, 249.6, 254.2 }, .{ 184.3, 189.3, 194.3, 199.3, 204.3, 209.3, 214.3, 218.8, 223.3, 227.8, 232.3, 236.3, 240.3, 244.0, 247.7, 251.3, 254.9 } },
        .dark_curve = .{ .{ 32.0, 39.5, 47.0, 54.0, 60.9, 66.9, 73.0, 78.0, 83.0, 87.5, 92.0, 95.5, 99.0, 101.9, 104.8, 106.4, 108.1 }, .{ 32.0, 39.0, 46.0, 52.0, 58.0, 63.0, 68.0, 72.0, 76.0, 78.8, 81.7, 83.2, 84.7, 85.0, 85.3, 85.2, 85.0 } },
        .inactive_light_curve = .{ 179.0, 183.0, 187.0, 192.0, 196.0, 200.0, 205.0, 209.0, 213.0, 218.0, 222.0, 226.0, 230.0, 234.0, 238.0, 242.0, 246.3 },
        .inactive_dark_curve = .{ 26.0, 34.0, 42.0, 49.0, 56.0, 63.0, 69.0, 74.0, 80.0, 84.0, 89.0, 93.0, 96.0, 99.0, 102.0, 104.0, 106.1 },
    },
};

/// iOS 26.5 (UIKit UIGlassEffect / SwiftUI glassEffect; identical within 2 levels), measured on
/// the iOS Simulator (iPhone 17 Pro, 3x): scripts/glass_native_model/baselines/
/// ios-26-5-simulator-iphone-17-pro.
/// Measured: regular coating, chroma gain and drop shadow vs size (`size`, `chroma` sets), the
/// compact blur (`compare` grating), family flip size and thresholds (fresh effect), clear
/// (identical to macOS: 18.7 + 1.041 in), Glass.tint and its alpha (identical mixing law), no
/// edge dispersion on static glass.
/// Inherited from macOS, checked: lens and rim (grating edge RMS 4-6 levels against iOS, vs
/// 11-16 between the two natives); blur bank above the compact size (grating interior 2-3).
/// Inherited, not measured on iOS: family hysteresis exits and crossfade springs, materialize /
/// press timings, inactive state.
pub const ios: GlassProfile = blk: {
    var p = macos;
    p.idiom = .ios;
    p.baseline = .partial;
    // The iOS baseline was captured without a tint-amount setting (iOS 26.5 Simulator).
    p.tint_amount = null;
    // Regular, 2d x d capsules, gray 0..240: affine per size (rmse <= 1.7 levels for d >= 72).
    p.coating = .{
        .ramp = .{ 72, 160 },
        .light_alpha = .{ 0.6945, 0.7153 },
        .light_veil = .{ 250.5, 253.1 },
        .dark_gain = .{ 0.2410, 0.3084 },
        .dark_offset = .{ 28.5, 18.8 },
        // `chroma` set (colour bars, 2d x d, d 52..200): interior chroma within 2 levels.
        .light_chroma = .{ 0.575, 0.90 },
        .dark_chroma = .{ 0.625, 0.64 },
        // Shadow below the glass on uniform gray (`size` set): within 1.1 levels. Unlike macOS
        // the dark-family shadow deepens with size and compact light glass casts a stronger one.
        .light_shadow = .{ 0.102, 0.088 },
        .dark_shadow = .{ 0.055, 0.150 },
        // d <= 60 flips family and uses its own coating: measured transfer curves (dark is a
        // knee 19..106, light 174..250); the affine fields are their best lines (light
        // 146.7 + 0.4546 in, dark 18.0 + 0.4728 in) for paths that need an affine coating.
        .compact = .{
            // The pressed tab bar platter (62 -> 65.2 pt) still reads compact (216 over gray
            // 128, interaction/tabbar_hold_t9.png); 72 is regular (`size` set).
            .max_dim = 68,
            .light_alpha = 146.7 / 255.0,
            .light_veil = 255,
            .light_brightness = 0.4546 / (1.0 - 146.7 / 255.0),
            .dark_gain = 0.4728,
            .dark_offset = 18.0,
            .light_chroma = 0.511,
            .dark_chroma = 0.78,
            .light_shadow = 0.174,
            .dark_shadow = 0.035,
            // Compact glass is blurrier than macOS glass of the same size: a 16 pt grating keeps
            // the native modulation (55 levels) with the bank looked up at 84 pt.
            .blur_dim = 84,
            // `size` set, d 44..60 (identical), gray step 16, same in both appearances. Dark is
            // measured over 0..208 and light over 64..240; the ends beyond (only reached while a
            // family crossfades) continue the end slopes.
            .dark_curve = .{ 19, 23, 28, 34, 42, 57, 70, 82, 89, 93, 96, 98, 103, 106.3, 110.5, 114.6, 118.8 },
            .light_curve = .{ 142, 150, 158, 166, 174, 182, 188, 196, 205, 216.7, 223, 230, 236, 242, 247, 250, 253 },
        },
    };
    // Flip only for the shorter side <= 60 (72 never flips): between 60 and 72, like macOS 64.
    // Fresh effect, light appearance: gray 48 flips dark, 64 stays light; dark appearance: 208
    // stays dark, 224 flips light. Exit (hysteresis) thresholds are inherited from macOS.
    p.family.enter_dark_luma = 56.0 / 255.0;
    // Tinted glass flips family too (`tint` set: light g0 / dark g255 match the other appearance).
    p.family.tinted_adapts = true;
    p.family.dark_appearance_enter_light_luma = 216.0 / 255.0;
    break :blk p;
};

test "GlassIdiom: host idiom and profile lookup" {
    const saved = a11y_preferences.glassTintAmount();
    defer a11y_preferences.setGlassTintAmount(saved);
    a11y_preferences.setGlassTintAmount(null);
    try std.testing.expectEqual(GlassIdiom.macos, GlassIdiom.host());
    try std.testing.expect(GlassIdiom.macos.profile() == &macos);
    try std.testing.expect(GlassIdiom.ios.profile() == &ios);
    try std.testing.expectEqual(GlassIdiom.ios, ios.idiom);
    try std.testing.expectEqual(Baseline.measured, macos.baseline);
    try std.testing.expectEqual(Baseline.partial, ios.baseline);
}

test "GlassIdiom.macos: the macOS 27 profile follows a reported system tint amount, 26.4 otherwise" {
    const saved = a11y_preferences.glassTintAmount();
    defer a11y_preferences.setGlassTintAmount(saved);
    a11y_preferences.setGlassTintAmount(null);
    try std.testing.expect(GlassIdiom.macos.profile() == &macos);
    try std.testing.expect(std.meta.eql(macos.coatingFor(null), macos.coating));
    a11y_preferences.setGlassTintAmount(0.5);
    try std.testing.expect(GlassIdiom.macos.profile() == &macos27);
    // iOS has no such setting.
    try std.testing.expect(GlassIdiom.ios.profile() == &ios);
    try std.testing.expect(ios.tint_amount == null);
    // macOS 27 never flips small glass to the other family (native_family_flip.swift).
    try std.testing.expectEqual(@as(f32, 0), macos27.family.flip_max_dim);
}

test "glass profile: the reduce transparency dark body is the dark capsule coating made opaque" {
    // The light body (242) was measured on the regular capsule of this profile, whose light veil
    // is 247. The dark body is the same capsule's dark veil at full alpha: offset / (1 - gain).
    const c = macos.coating;
    const dark_veil = @round(c.dark_offset[0] / (1.0 - c.dark_gain[0]));
    try std.testing.expectEqual(@as(f32, 25), dark_veil);
    try std.testing.expectEqual(dark_veil / 255.0, core_types.GlassParams.reduce_transparency_body[1]);
    try std.testing.expectEqual(@as(f32, 242.0 / 255.0), core_types.GlassParams.reduce_transparency_body[0]);
    try std.testing.expect(c.light_veil[0] - 242 <= 5);
}

test "TintAmountCoating: measured ends exact, piecewise linear between, clamped outside" {
    const t = macos27.tint_amount.?;
    const first = t.coatings[0];
    const last = t.coatings[t.coatings.len - 1];
    try std.testing.expect(std.meta.eql(t.at(0), first));
    try std.testing.expect(std.meta.eql(t.at(-1), first));
    try std.testing.expect(std.meta.eql(t.at(1), last));
    try std.testing.expect(std.meta.eql(t.at(2), last));
    // between two knots every field (curves included) is the linear blend
    const a = t.amounts[t.amounts.len - 2];
    const b = t.amounts[t.amounts.len - 1];
    const mid = t.at((a + b) / 2);
    const lo = t.coatings[t.coatings.len - 2];
    try std.testing.expectApproxEqAbs((lo.light_alpha[0] + last.light_alpha[0]) / 2, mid.light_alpha[0], 1e-5);
    try std.testing.expectApproxEqAbs((lo.dark_curve.?[1][16] + last.dark_curve.?[1][16]) / 2, mid.dark_curve.?[1][16], 1e-4);
    // more tint = a denser light coating over black (native 101 -> 177 for a 36 pt capsule)
    try std.testing.expect(first.light_curve.?[0][0] < last.light_curve.?[0][0]);
    try std.testing.expect(first.light_curve.?[0][0] < 110 and last.light_curve.?[0][0] > 170);
}

test "ClearCoating: the 26.4 default keeps the calibrated 1.124 backdrop gain" {
    const c = ClearCoating{};
    try std.testing.expectApproxEqAbs(@as(f32, 1.124), c.gain / (1.0 - c.offset / 255.0), 1e-5);
}

pub const GlassBoxReadability = enum {
    balanced,
    preferred,
    maximum,
};

pub const GlassEffectStyle = enum {
    regular,
    clear,
    /// SwiftUI `Glass.identity` / `glassEffect(isEnabled: false)`: draws no material,
    /// keeps only layout and content (morphing to/from it gives appear/disappear transitions).
    identity,
};

pub const GlassBoxEmphasis = enum {
    subtle,
    regular,
    prominent,
};

pub const ResolvedGlassBoxStyle = struct {
    background: Color,
    border_color: Color,
    shadow: core_types.Shadow,
    glass: core_types.GlassParams,
};

fn lerpKnots(a: [17]f32, b: [17]f32, t: f32) [17]f32 {
    var out: [17]f32 = undefined;
    for (0..17) |k| out[k] = lerp(a[k], b[k], t);
    return out;
}

/// Fitted native material: the measured functional form shared by the macOS and iOS profiles,
/// with the profile's coating coefficients.
pub fn fittedMaterial(
    glass_profile: *const GlassProfile,
    tokens: *const theme.ThemeTokens,
    readability: GlassBoxReadability,
    emphasis: GlassBoxEmphasis,
    variant: GlassEffectStyle,
    tint_override: ?Color,
    width: f32,
    height: f32,
    radius: f32,
    live_luminance: ?f32,
    family: MaterialFamily,
) ResolvedGlassBoxStyle {
    // The system Liquid Glass tint amount (macOS 27 Appearance setting) selects the regular coating.
    const coating = glass_profile.coatingFor(a11y_preferences.glassTintAmount());
    const tint = tint_override orelse
        return resolvedGlassBoxStyleOpaque(&coating, tokens, readability, emphasis, variant, null, width, height, radius, live_luminance, family);
    if (tint.a == 255 or variant == .identity)
        return resolvedGlassBoxStyleOpaque(&coating, tokens, readability, emphasis, variant, tint, width, height, radius, live_luminance, family);
    const plain = resolvedGlassBoxStyleOpaque(&coating, tokens, readability, emphasis, variant, null, width, height, radius, live_luminance, family);
    if (tint.a == 0) return plain;
    const amount = @as(f32, @floatFromInt(tint.a)) / 255.0;
    var out = resolvedGlassBoxStyleOpaque(&coating, tokens, readability, emphasis, variant, tint.withAlpha(255), width, height, radius, live_luminance, family);
    const pg = plain.glass;
    var g = &out.glass;
    g.tint_amount = amount;
    g.base_veil = pg.glass_tint;
    g.veil_curve = pg.veil_curve;
    // Transmission transforms before the material are the untinted ones: the tinted branch
    // reads the transmission without them (shader e_nochroma / tint_source).
    g.backdrop_saturation = pg.backdrop_saturation;
    g.backdrop_brightness = pg.backdrop_brightness;
    g.native_chroma_enabled = pg.native_chroma_enabled;
    g.specular_opacity = lerp(pg.specular_opacity, g.specular_opacity, amount);
    g.native_rim_offset = lerp(pg.native_rim_offset, g.native_rim_offset, amount);
    g.native_rim_luma = lerp(pg.native_rim_luma, g.native_rim_luma, amount);
    g.native_rim_chroma = lerp(pg.native_rim_chroma, g.native_rim_chroma, amount);
    g.native_rim_ratio = lerp(pg.native_rim_ratio, g.native_rim_ratio, amount);
    out.shadow = plain.shadow;
    return out;
}

fn resolvedGlassBoxStyleOpaque(
    coating: *const CoatingModel,
    tokens: *const theme.ThemeTokens,
    readability: GlassBoxReadability,
    emphasis: GlassBoxEmphasis,
    variant: GlassEffectStyle,
    tint_override: ?Color,
    width: f32,
    height: f32,
    radius: f32,
    live_luminance: ?f32,
    family: MaterialFamily,
) ResolvedGlassBoxStyle {
    _ = radius;
    const w = @max(width, 8);
    const h = @max(height, 8);
    const min_dim = @min(w, h);
    const is_clear = variant == .clear;
    if (variant == .identity) {
        // No material: zero blur radius skips the backdrop pass entirely.
        return .{
            .background = Color.rgba(255, 255, 255, 0),
            .border_color = Color.rgba(255, 255, 255, 0),
            .shadow = .{ .color = Color.rgba(0, 0, 0, 0), .blur = 37, .offset_x = 0, .offset_y = 8 },
            .glass = .{
                .backdrop_blur = 0,
                .glass_tint = Color.rgba(255, 255, 255, 0),
                .tint_mode = .surface,
                .glass_intensity = 0,
                .specular_opacity = 0,
                .refraction_level = 0,
                .blur_level = 0,
                .surface = .convex_plate,
                .bottom_surface = .flat,
                .lens_bezel_px = 0,
            },
        };
    }

    // The appearance selects the light/dark material family; the measured
    // backdrop only nudges the drop shadow. Native regular glass flips family
    // on extreme backdrops, which GlassBox deliberately does not emulate.
    // Measured backdrop luminance is kept for the adaptive family flip (M5);
    // the static material and shadow do not depend on it.
    _ = live_luminance;
    // Adaptive family (small regular elements over dark backdrops) overrides
    // the appearance-selected family; both use the measured dark material.
    const dark_factor: f32 = switch (family) {
        .dark => 1.0,
        .light => 0.0,
        .appearance => norm01(0.5 - relativeLuminance(tokens.tokens.color.bg_primary), 0.0, 0.35),
    };
    const is_dark_theme = dark_factor > 0.5;

    // Size responses measured on native: chroma gain and dark luma gain ramp
    // between 64 and 160 logical px; the rim brightens above ~180 px.
    const size_t = norm01(min_dim - 64, 0, 96);

    const readability_bias: f32 = switch (readability) {
        .balanced => -0.06,
        .preferred => 0.0,
        .maximum => 0.04,
    };
    const emphasis_bias: f32 = switch (emphasis) {
        .subtle => -0.08,
        .regular => 0.0,
        .prominent => 0.06,
    };

    // Veil (sRGB blend after the chroma boost). Native regular on gray 128:
    // light 213 + 0.137·in, dark 20 + 0.21·in (0.25 on large panels).
    // Chroma gain after the veil: light 0.39 → 0.73, dark 0.78 → 0.93.
    // Coefficients per idiom profile (CoatingModel).
    const c = coating;
    const coat_t = norm01(min_dim - c.ramp[0], 0, c.ramp[1] - c.ramp[0]);
    const compact: ?CompactCoating = if (c.compact) |k| (if (min_dim <= k.max_dim) k else null) else null;
    // Lower bound 0.2: the macOS 27 clear end of the system tint amount coats at a = 0.41.
    const light_alpha = clampf((if (compact) |k| k.light_alpha else lerp(c.light_alpha[0], c.light_alpha[1], coat_t)) + readability_bias, 0.2, 0.95);
    const light_veil_value = if (compact) |k| k.light_veil else lerp(c.light_veil[0], c.light_veil[1], coat_t);
    const light_brightness = if (compact) |k| k.light_brightness else c.light_brightness;
    // Dark: capsule 20 + 0.21·Y, large panel 14 + 0.30·Y on macOS (measured on gray,
    // blue and red backdrops).
    const dark_luma_gain = if (compact) |k| k.dark_gain else lerp(c.dark_gain[0], c.dark_gain[1], coat_t);
    const dark_offset = if (compact) |k| k.dark_offset else lerp(c.dark_offset[0], c.dark_offset[1], coat_t);
    const dark_alpha = clampf(1.0 - dark_luma_gain + readability_bias, 0.2, 0.95);
    const veil_alpha = lerp(light_alpha, dark_alpha, dark_factor);
    const light_chroma = if (compact) |k| k.light_chroma else lerp(c.light_chroma[0], c.light_chroma[1], coat_t);
    const dark_chroma = if (compact) |k| k.dark_chroma else lerp(c.dark_chroma[0], c.dark_chroma[1], coat_t);
    const chroma_gain = lerp(light_chroma, dark_chroma, dark_factor);
    const saturation = chroma_gain / @max(1.0 - veil_alpha, 0.05);
    const light_veil_u8 = alphaU8(light_veil_value);
    const light_veil = Color.rgba(light_veil_u8, light_veil_u8, light_veil_u8, alphaU8(veil_alpha * 255.0));
    // Measured non-affine coating (compact elements): a transfer curve per family, interpolated
    // like the affine coefficients; a family without a curve contributes its affine line.
    // Compact elements take their own curves; larger ones the ramp-interpolated curves (macOS 27).
    const curve_light: ?[17]f32, const curve_dark: ?[17]f32 = if (compact) |k| .{ k.light_curve, k.dark_curve } else .{
        if (c.light_curve) |lc| lerpKnots(lc[0], lc[1], coat_t) else null,
        if (c.dark_curve) |dc| lerpKnots(dc[0], dc[1], coat_t) else null,
    };
    const veil_curve: ?[17]f32 = if (curve_light != null or curve_dark != null) curve: {
        var out: [17]f32 = undefined;
        for (0..17) |i| {
            const x: f32 = @as(f32, @floatFromInt(i)) * 16.0;
            const lc = if (curve_light) |lcv| lcv[i] else light_veil_value * light_alpha + light_brightness * x * (1.0 - light_alpha);
            const dc = if (curve_dark) |dcv| dcv[i] else dark_offset + x * dark_luma_gain;
            out[i] = lerp(lc, dc, dark_factor) / 255.0;
        }
        break :curve out;
    } else null;
    const dark_veil_value: u8 = alphaU8(dark_offset / @max(dark_alpha, 0.05));
    const dark_veil = Color.rgba(dark_veil_value, dark_veil_value, dark_veil_value, alphaU8(veil_alpha * 255.0));
    // Glass.tint: multiplicative transmission through the tint color after a
    // dense white lift (measured 0.93 light / 0.98 dark / 0.63 clear).
    const tinted = tint_override != null;
    const regular_tint = if (tint_override) |override|
        Color.rgba(override.r, override.g, override.b, alphaU8(lerp(0.93, 0.98, dark_factor) * 255.0))
    else
        lerpColor(light_veil, dark_veil, dark_factor);
    // Clear: offset + gain·in in both appearances (macOS 26.4 19 + 1.04·in) = a white veil of
    // alpha offset/255 over the backdrop scaled by gain / (1 - alpha).
    const clear_veil_alpha = clampf(c.clear.offset / 255.0, 0.0, 0.9);
    const clear_brightness = c.clear.gain / (1.0 - clear_veil_alpha);
    const clear_tint = if (tint_override) |override|
        Color.rgba(override.r, override.g, override.b, alphaU8(0.63 * 255.0))
    else
        Color.rgba(255, 255, 255, alphaU8(c.clear.offset));

    var rim = nativeRim(is_clear, tinted, min_dim, dark_factor);
    if (!is_clear and !tinted) if (c.rim) |rt| {
        const rt_t = norm01(min_dim - rt.ramp[0], 0, rt.ramp[1] - rt.ramp[0]);
        rim.offset = lerp(lerp(rt.light_offset[0], rt.light_offset[1], rt_t), lerp(rt.dark_offset[0], rt.dark_offset[1], rt_t), dark_factor);
        rim.luma = lerp(lerp(rt.light_luma[0], rt.light_luma[1], rt_t), lerp(rt.dark_luma[0], rt.dark_luma[1], rt_t), dark_factor);
    };
    // macOS 27: the hairline outside the shape and the top / bottom-only bright rim.
    var edge_line: ?core_types.EdgeLine = null;
    if (!is_clear and !tinted) if (c.rim) |rt| if (rt.edge_light) |el| {
        const ed = rt.edge_dark orelse el;
        edge_line = .{
            .a = lerp(el.a, ed.a, dark_factor),
            .b = lerp(el.b, ed.b, dark_factor),
            .cap_weight = lerp(el.cap_weight, ed.cap_weight, dark_factor),
            .rim_side_cut = lerp(el.rim_side_cut, ed.rim_side_cut, dark_factor),
        };
    };

    // Drop shadow (regular only), measured on white and gray 128
    // (native_tint_backdrop.swift capsule 120×44): a fixed multiplicative
    // darkening, identical over text and solid colour and unchanged while
    // content scrolls; no colour bleed. The GlassBox shadow is a black
    // overlay composited in sRGB-encoded space (docs/SRGB_BLENDING_PLAN.md),
    // which is exactly that multiplicative model. Fitted to the below / above /
    // side profiles with Zenit's smoothstep(blur, -blur, sdf) falloff:
    // alpha 0.095, blur 37, offset 8 (RMS 0.5 levels). The dark family keeps the
    // previous light:dark ratio (0.245 : 0.10, fitted under linear blending).
    const shadow_t = if (c.shadow_ramp) |sr| norm01(min_dim - sr[0], 0, sr[1] - sr[0]) else coat_t;
    const light_shadow = if (compact) |k| k.light_shadow else lerp(c.light_shadow[0], c.light_shadow[1], shadow_t);
    const dark_shadow = if (compact) |k| k.dark_shadow else lerp(c.dark_shadow[0], c.dark_shadow[1], shadow_t);
    const shadow_alpha: f32 = if (is_clear) 0.0 else lerp(light_shadow, dark_shadow, dark_factor) * 255.0;

    const k_lens = nativeLensScale(is_clear, min_dim);
    const blur_dim = if (compact) |k| (if (is_clear) min_dim else k.blur_dim) else min_dim;
    const blur = nativeBlurFamily(is_clear, blur_dim, dark_factor > 0.5);
    // Gray and color modulation share kernel widths but have different
    // transfer coefficients. These local ratios and source curves come from
    // held-out equal-luma red/green and blue/green four-phase captures.
    const chroma_fine_ratio = if (is_dark_theme) lerp(1.0, 1.177, size_t) else lerp(0.8984, 0.4400, size_t);
    const chroma_main_ratio = if (is_dark_theme) lerp(0.949, 1.461, size_t) else lerp(0.9100, 0.4896, size_t);
    const chroma_fine = blur.sharp_mix * chroma_fine_ratio;
    const chroma_coarse = 1.0 - chroma_fine - (1.0 - blur.sharp_mix - blur.coarse_weight) * chroma_main_ratio;
    const chroma_profile: [4]f32 = if (is_dark_theme) .{
        lerp(blur.fine_slope, -0.47398679, size_t),  lerp(blur.fine_curve, 0.05129214, size_t),
        lerp(blur.coarse_slope, 0.13904008, size_t), lerp(blur.coarse_curve, -0.06298607, size_t),
    } else .{
        lerp(-0.57244797, -0.26844589, size_t), lerp(0.16761576, -0.03094569, size_t),
        lerp(-0.05940911, 0.13296813, size_t),  lerp(0.03113592, -0.12629294, size_t),
    };
    const background = Color.rgba(255, 255, 255, if (is_clear) 0 else 1);
    const border_color = Color.rgba(255, 255, 255, 1);

    return .{
        .background = background,
        .border_color = border_color,
        .shadow = .{
            .color = Color.rgba(0, 0, 0, alphaU8(shadow_alpha)),
            .blur = 37,
            .offset_x = 0,
            .offset_y = 8,
        },
        .glass = .{
            .backdrop_blur = blur.radius,
            .glass_tint = if (is_clear) clear_tint else regular_tint,
            .tint_mode = if (tinted) .absorption else .surface,
            .backdrop_brightness = if (is_clear) clear_brightness else if (veil_curve != null and !tinted) 1.0 else lerp(light_brightness, 1.0, dark_factor),
            .veil_curve = if (is_clear or tinted) null else veil_curve,
            // A tinted material transmits the same color over gray and colored
            // backdrops (native): no chroma boost before the tint.
            .backdrop_saturation = if (is_clear or tinted) 1.0 else saturation,
            .glass_intensity = 1.0,
            .specular_opacity = clampf(rim.alpha + emphasis_bias, 0.0, 1.0),
            .native_rim_offset = rim.offset / 255.0,
            .native_rim_luma = rim.luma,
            .native_rim_chroma = rim.chroma,
            .native_rim_ratio = rim.ratio,
            .edge_line = edge_line,
            .native_chroma_enabled = if (!is_clear and !tinted) 1 else 0,
            .native_chroma_fine = chroma_fine,
            .native_chroma_coarse = chroma_coarse,
            .native_chroma_fine_slope = chroma_profile[0],
            .native_chroma_fine_curve = chroma_profile[1],
            .native_chroma_coarse_slope = chroma_profile[2],
            .native_chroma_coarse_curve = chroma_profile[3],
            .native_tint_mode = if (tinted) (if (is_clear) 2 else 1) else 0,
            .native_tint_dark = dark_factor,
            // A single boost/clip/recenter pipeline is shared by all neutral
            // tint families; appearance changes only its continuous gain.
            // Coefficients use three controlled backgrounds, with seven held
            // out. Clear independently identifies the common source boost.
            .native_tint_chroma_base = if (is_clear) 0.923383797 else lerp(0.139988433, 0.851218159, dark_factor),
            .native_tint_chroma_slope = if (is_clear) 0 else lerp(0.280662395, -0.546423593, dark_factor),
            .specular_saturation = 1.0,
            .refraction_level = 1.0,
            .blur_level = 1.0 - blur.sharp_mix,
            .warp_gain = 1.0,
            .center_thickness = 0.0,
            .native_fine_sigma = blur.fine_sigma,
            .native_main_grid_mix = blur.main_grid_mix,
            .native_coarse_sigma = blur.coarse_sigma,
            .native_fine_weight = blur.sharp_mix,
            .native_coarse_weight = blur.coarse_weight,
            .native_fine_slope = blur.fine_slope,
            .native_fine_curve = blur.fine_curve,
            .native_coarse_slope = blur.coarse_slope,
            .native_coarse_curve = blur.coarse_curve,
            .surface = .convex_plate,
            .bezel_width = 0.5,
            .bottom_surface = .flat,
            .bottom_bezel_width = 0.08,
            .specular_angle = if (is_dark_theme) -std.math.pi / 2.7 else -std.math.pi / 3.1,
            .magnification = 0.0,
            .scale_ratio = 1.0,
            .edge_field_strength = 1.0,
            .center_zoom_radius = 0.58,
            .center_zoom_falloff = 2.2,
            .backdrop_distance = 0.0,
            .lens_bezel_px = 19.75 * k_lens,
            .lens_height_px = 27.0 * k_lens,
            .lens_base_px = 37.5 * k_lens,
            // Rim transmits more sharp detail than the center (native amplitude
            // ratio ≈ 1.9 for clear, similar for regular).
            // Light regular transmits noticeably more detail through the rim
            // of large panels (text edges); dark regular transmits less.
            .lens_edge_blur = if (is_clear) 0.72 else lerp(lerp(0.75, 0.70, size_t), 1.0, dark_factor),
        },
    };
}

fn autoTint(is_dark_theme: bool, tint_override: ?Color, alpha: u8) Color {
    if (tint_override) |override| {
        return .{
            .r = override.r,
            .g = override.g,
            .b = override.b,
            .a = @max(override.a, alpha),
        };
    }

    return if (is_dark_theme)
        Color.rgba(44, 52, 66, alpha)
    else
        Color.rgba(244, 247, 252, alpha);
}

fn norm01(value: f32, min: f32, max: f32) f32 {
    if (max <= min) return 0;
    return clampf((value - min) / (max - min), 0, 1);
}

fn lerp(from: f32, to: f32, t: f32) f32 {
    return from + (to - from) * clampf(t, 0, 1);
}

fn clampf(value: f32, min: f32, max: f32) f32 {
    return std.math.clamp(value, min, max);
}

fn alphaU8(value: f32) u8 {
    return @intFromFloat(clampf(value, 0, 255));
}

fn channelToLinear(c: u8) f32 {
    const v = @as(f32, @floatFromInt(c)) / 255.0;
    if (v <= 0.04045) return v / 12.92;
    return std.math.pow(f32, (v + 0.055) / 1.055, 2.4);
}

fn relativeLuminance(c: Color) f32 {
    const r = channelToLinear(c.r);
    const g = channelToLinear(c.g);
    const b = channelToLinear(c.b);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

pub fn lerpColor(a: Color, b: Color, t: f32) Color {
    return .{
        .r = @intFromFloat(lerp(@floatFromInt(a.r), @floatFromInt(b.r), t)),
        .g = @intFromFloat(lerp(@floatFromInt(a.g), @floatFromInt(b.g), t)),
        .b = @intFromFloat(lerp(@floatFromInt(a.b), @floatFromInt(b.b), t)),
        .a = @intFromFloat(lerp(@floatFromInt(a.a), @floatFromInt(b.a), t)),
    };
}

/// Signed Gaussian mixture measured with gray DC and four-phase frequencies.
/// Sigma is in logical pixels, weights sum to one including the main kernel.
/// The wide component explains broad contrast; compact controls have a small
/// negative wide weight (native local contrast enhancement).
pub const NativeBlur = struct {
    radius: f32,
    sharp_mix: f32,
    fine_sigma: f32 = 0,
    main_grid_mix: f32 = 0,
    coarse_sigma: f32 = 0,
    coarse_weight: f32 = 0,
    fine_slope: f32 = 0,
    fine_curve: f32 = 0,
    coarse_slope: f32 = 0,
    coarse_curve: f32 = 0,
};
pub fn nativeBlur(is_clear: bool, min_dim: f32) NativeBlur {
    return nativeBlurFamily(is_clear, min_dim, false);
}
pub fn nativeBlurFamily(is_clear: bool, min_dim: f32, dark: bool) NativeBlur {
    if (is_clear) return .{ .radius = 2.149, .sharp_mix = 0.11298 };
    const table = [_]struct { dim: f32, sigma: f32, fine_sigma: f32, fine: f32, coarse: f32, fine_slope: f32, fine_curve: f32, coarse_slope: f32, coarse_curve: f32 }{
        .{ .dim = 32, .sigma = 4.496000, .fine_sigma = 1.000000, .fine = 0.44187369, .coarse = -0.10634060, .fine_slope = -0.58007467, .fine_curve = 0.19408245, .coarse_slope = -0.04772887, .coarse_curve = 0.03427527 },
        .{ .dim = 48, .sigma = 4.524000, .fine_sigma = 1.000000, .fine = 0.43988596, .coarse = -0.10654877, .fine_slope = -0.55630535, .fine_curve = 0.17975651, .coarse_slope = -0.06276999, .coarse_curve = 0.04571329 },
        .{ .dim = 64, .sigma = 4.463463, .fine_sigma = 1.000000, .fine = 0.27497810, .coarse = -0.11051825, .fine_slope = -0.48621559, .fine_curve = 0.09839720, .coarse_slope = 0.01850038, .coarse_curve = -0.01521667 },
        .{ .dim = 96, .sigma = 4.414000, .fine_sigma = 1.000000, .fine = 0.00009766, .coarse = 0.02002460, .fine_slope = -0.54120691, .fine_curve = 0.09908004, .coarse_slope = 0.05941081, .coarse_curve = -0.04337703 },
        .{ .dim = 104, .sigma = 5.84, .fine_sigma = 3.8, .fine = 0.53549905, .coarse = 0.06743336, .fine_slope = -0.55106, .fine_curve = 0.04923, .coarse_slope = -0.1276, .coarse_curve = 0.03370 },
        .{ .dim = 128, .sigma = 8.922000, .fine_sigma = 4.500000, .fine = 0.53338668, .coarse = 0.15189589, .fine_slope = -0.57303269, .fine_curve = -0.10084536, .coarse_slope = -0.24985305, .coarse_curve = 0.14564667 },
        .{ .dim = 160, .sigma = 8.862000, .fine_sigma = 4.000000, .fine = 0.17082834, .coarse = 0.28185299, .fine_slope = -0.82032039, .fine_curve = 0.16609869, .coarse_slope = 0.00427626, .coarse_curve = 0.02280313 },
        .{ .dim = 200, .sigma = 8.956000, .fine_sigma = 4.000000, .fine = 0.18317229, .coarse = 0.27740166, .fine_slope = -0.70110064, .fine_curve = 0.07415678, .coarse_slope = -0.07928387, .coarse_curve = 0.08006954 },
        .{ .dim = 240, .sigma = 9.060000, .fine_sigma = 4.000000, .fine = 0.17446625, .coarse = 0.28093857, .fine_slope = -0.70110064, .fine_curve = 0.07415678, .coarse_slope = -0.07928387, .coarse_curve = 0.08006954 },
        .{ .dim = 320, .sigma = 11.000000, .fine_sigma = 4.000000, .fine = 0.19651271, .coarse = 0.20131523, .fine_slope = -0.43148690, .fine_curve = -0.13330020, .coarse_slope = -0.13562423, .coarse_curve = 0.06946584 },
    };
    var hi: usize = 0;
    while (hi + 1 < table.len and min_dim > table[hi].dim) : (hi += 1) {}
    const lo = hi -| 1;
    const t = if (hi == lo) 0 else norm01(min_dim - table[lo].dim, 0, table[hi].dim - table[lo].dim);
    var result = NativeBlur{
        .radius = lerp(table[lo].sigma, table[hi].sigma, t),
        // Grid4 at64 and grid8 at96/104/128 are separately measured. The
        // transition is continuous; beyond128 the old large bank is retained
        // pending independent large-size alias identification.
        .main_grid_mix = norm01(min_dim - 64, 0, 32) * (1.0 - norm01(min_dim - 128, 0, 32)),
        .sharp_mix = lerp(table[lo].fine, table[hi].fine, t),
        .fine_sigma = lerp(table[lo].fine_sigma, table[hi].fine_sigma, t),
        // Off-panel gray/color surrounds, with local/DC gains frozen from
        // independent MTF, identify this radius at 128.5 logical px. All
        // other surrounds and an 80px margin are held out (RMSE .65 RGB).
        .coarse_sigma = lerp(192, 128.5, norm01(min_dim - 64, 0, 96)),
        .coarse_weight = lerp(table[lo].coarse, table[hi].coarse, t),
    };
    // Source-space aperture profiles, measured independently of the lens.
    // Anchor each polynomial at rho=1 to the nine-frequency center fit.
    const size_t = norm01(min_dim - 64, 0, 96);
    if (dark) {
        const gain = lerp(0.21, 0.30, size_t);
        result.radius = lerp(4.502, 8.012, size_t);
        result.fine_sigma = lerp(1, 3.5, size_t);
        result.sharp_mix = lerp(0.0544294185, 0.0182902624, size_t) / gain;
        result.coarse_weight = lerp(-0.0057280019, 0.1873908347, size_t) / gain;
        result.fine_slope = lerp(-0.06774951, -0.10969245, size_t) / gain;
        result.fine_curve = lerp(-0.00017697, 0.01995505, size_t) / gain;
        result.coarse_slope = lerp(-0.00058243, 0.00977234, size_t) / gain;
        result.coarse_curve = lerp(-0.00138261, 0.00421494, size_t) / gain;
    } else {
        result.fine_slope = lerp(table[lo].fine_slope, table[hi].fine_slope, t);
        result.fine_curve = lerp(table[lo].fine_curve, table[hi].fine_curve, t);
        result.coarse_slope = lerp(table[lo].coarse_slope, table[hi].coarse_slope, t);
        result.coarse_curve = lerp(table[lo].coarse_curve, table[hi].coarse_curve, t);
    }
    return result;
}

const NativeRim = struct { alpha: f32, offset: f32, luma: f32, chroma: f32, ratio: f32 };
fn mixNativeRim(a: NativeRim, b: NativeRim, t: f32) NativeRim {
    var out = a;
    inline for (@import("zenit_reflection").fields(NativeRim)) |field| @field(out, field.name) = lerp(@field(a, field.name), @field(b, field.name), t);
    return out;
}
/// Colored rim transfer measured on uniform gray and held-out solid colors.
/// The shader applies this to the body color, then interpolates the measured
/// first/second-pixel profile; it is not a white line or a physical BRDF.
fn nativeRim(is_clear: bool, tinted: bool, min_dim: f32, dark: f32) NativeRim {
    const t = norm01(min_dim - 64, 0, 136);
    const light: NativeRim = if (tinted)
        (if (is_clear) .{ .alpha = 0.58506, .offset = 229.1793, .luma = 0.10892, .chroma = 1.50906, .ratio = 0.5753 } else mixNativeRim(.{ .alpha = 0.58785, .offset = 226.3272, .luma = 0.14991, .chroma = 1.53565, .ratio = 0.5783 }, .{ .alpha = 0.79147, .offset = 228.9464, .luma = 0.12524, .chroma = 1.52181, .ratio = 0.5766 }, t))
    else if (is_clear) mixNativeRim(.{ .alpha = 0.60126, .offset = 221.9192, .luma = 0.15849, .chroma = 1.54074, .ratio = 0.5824 }, .{ .alpha = 0.77577, .offset = 233.7914, .luma = 0.10015, .chroma = 1.54074, .ratio = 0.5774 }, t) else mixNativeRim(.{ .alpha = 1.0, .offset = 139.7192, .luma = 0.46486, .chroma = 1.27602, .ratio = 0.5909 }, .{ .alpha = 0.93583, .offset = 194.0645, .luma = 0.25010, .chroma = 1.41712, .ratio = 0.6111 }, t);
    const dim: NativeRim = if (tinted and !is_clear)
        .{ .alpha = 0.8343, .offset = 27.90, .luma = 1.2314, .chroma = 2.3902, .ratio = 0.574 }
    else if (is_clear)
        .{ .alpha = 0.66723, .offset = 32.271, .luma = 1.36928, .chroma = 1.0, .ratio = 0.5814 }
    else
        mixNativeRim(.{ .alpha = 0.59601, .offset = 35.6706, .luma = 1.45029, .chroma = 2.97113, .ratio = 0.5769 }, .{ .alpha = 0.80322, .offset = 38.47, .luma = 1.38372, .chroma = 3.09, .ratio = 0.5745 }, t);
    return mixNativeRim(light, dim, dark);
}

/// Native lens scale: the measured bevel profile shrinks with the smaller
/// dimension of the shape (clear reaches full size at ~58 logical px, regular
/// at ~80) and is otherwise independent of corner radius.
pub fn nativeLensScale(is_clear: bool, min_dim: f32) f32 {
    return @min(1.0, min_dim / (if (is_clear) @as(f32, 57.5) else 78.0));
}
