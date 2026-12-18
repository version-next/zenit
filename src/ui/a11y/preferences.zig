//! System a11y display preferences (process-level). Design in docs/A11Y_ARCHITECTURE.md 7.7.
//!
//! macOS preferences are user/process-level (NSWorkspace accessibilityDisplay*), not
//! window-specific, so this is process state, same class as render_engine.current_frame_dt_ms. Each
//! Cx checks version() at render start to decide if full-tree invalidation is needed and updates
//! its own Signal (core.zig `syncA11yPreferences`).
//!
//! Consumers (all are central choke points, so components need no changes):
//!   * reduce_motion: displacement transitions (translate / scale / rotate / width) complete
//!     instantly; color and opacity gradients preserved (Apple HIG: reduced motion doesn't mean no
//!     animation; dissolve transitions are safe for vestibular-sensitive users). Overlay
//!     slides/scales zeroed, only fade in/out remains;
//!   * reduce_transparency: glass no longer blurs/refracts background; node's own semi-transparent
//!     background lifted to near opaque (Apple system materials behavior under this setting).
//!
//! Platform injects reader via `system_reader`; native side calls exported
//! `zenit_a11y_preferences_changed` when system settings change. Tests and manual QA use
//! `ZENIT_A11Y_PREFS=reduce_motion,reduce_transparency,...` env var to stack (without changing
//! user's system settings). A leading `none` drops the system value instead of stacking on it
//! (`ZENIT_A11Y_PREFS=none` = every preference off, `none,reduce_motion` = only reduce_motion), so
//! a test run can pin the preferences both ways; the E2E runner pins `none` by default.

const std = @import("std");

pub const Preferences = packed struct(u8) {
    reduce_motion: bool = false,
    reduce_transparency: bool = false,
    increase_contrast: bool = false,
    differentiate_without_color: bool = false,
    invert_colors: bool = false,
    _pad: u3 = 0,

    pub fn fromBits(raw: u32) Preferences {
        return @bitCast(@as(u8, @truncate(raw & 0x1F)));
    }

    pub fn bits(self: Preferences) u8 {
        return @bitCast(self);
    }

    pub fn merge(a: Preferences, b: Preferences) Preferences {
        return @bitCast(a.bits() | b.bits());
    }
};

var g_current: Preferences = .{};
var g_version: u32 = 0;
/// macOS 27 system Liquid Glass slider (System Settings > Appearance; the global float default
/// `NSGlassTintAmount`, 0 = clearest, 1 = most tinted). It is a user display preference like the
/// accessibility ones above, not API: AppKit applies it to every regular glass, so Zenit follows it
/// the same way (see `profile.zig` `CoatingModel.tint_amount`). null = no such setting on this
/// platform / OS version; the glass profile then uses its fixed coating.
var g_glass_tint_amount: ?f32 = null;

/// Platform injection: read system's current value (bit layout same as Preferences). null =
/// platform unsupported.
pub var system_reader: ?*const fn () callconv(.c) u32 = null;

/// Platform injection: the system glass tint amount in [0, 1], or a negative value when the OS
/// has no such setting.
pub var glass_tint_reader: ?*const fn () callconv(.c) f32 = null;

pub fn current() Preferences {
    return g_current;
}

/// Incremented each time preference actually changes; Cx notes its seen version, syncs if mismatch.
pub fn version() u32 {
    return g_version;
}

pub fn reduceMotion() bool {
    return g_current.reduce_motion;
}

pub fn reduceTransparency() bool {
    return g_current.reduce_transparency;
}

pub fn increaseContrast() bool {
    return g_current.increase_contrast;
}

/// The system Liquid Glass tint amount (null = not supported here). Changes bump `version()`,
/// so every Cx invalidates and re-resolves its glass at the next render, like the a11y prefs.
pub fn glassTintAmount() ?f32 {
    return g_glass_tint_amount;
}

/// Direct set (tests, or the platform already read it). Values clamp to [0, 1]; version not
/// incremented if the value is unchanged.
pub fn setGlassTintAmount(v: ?f32) void {
    const next: ?f32 = if (v) |x| std.math.clamp(x, 0, 1) else null;
    if (std.meta.eql(next, g_glass_tint_amount)) return;
    g_glass_tint_amount = next;
    g_version +%= 1;
}

/// Parse `ZENIT_GLASS_TINT_AMOUNT` (a number; anything else = no override).
pub fn parseGlassTintOverride(text: []const u8) ?f32 {
    const v = std.fmt.parseFloat(f32, std.mem.trim(u8, text, " \t")) catch return null;
    if (!std.math.isFinite(v)) return null;
    return std.math.clamp(v, 0, 1);
}

fn glassTintEnvOverride() ?f32 {
    var buf: [64]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const text = @import("zenit_environment").getOwned(fba.allocator(), "ZENIT_GLASS_TINT_AMOUNT") catch return null;
    return parseGlassTintOverride(text);
}

/// Direct set (tests, or platform already calculated). Version not incremented if value unchanged.
pub fn set(p: Preferences) void {
    if (p.bits() == g_current.bits()) return;
    g_current = p;
    g_version +%= 1;
}

/// A parsed `ZENIT_A11Y_PREFS`: the preferences it turns on, and whether they stack on the
/// system's (the default) or replace them (the list names `none`).
pub const Override = struct {
    prefs: Preferences = .{},
    replaces_system: bool = false,

    /// The effective preferences given the system's.
    pub fn apply(self: Override, system: Preferences) Preferences {
        return if (self.replaces_system) self.prefs else system.merge(self.prefs);
    }
};

/// Parse `ZENIT_A11Y_PREFS`: comma-separated pref names, unknown names ignored; `none` makes the
/// list replace the system preferences instead of stacking on them.
pub fn parseOverride(text: []const u8) Override {
    var o = Override{};
    var it = std.mem.tokenizeAny(u8, text, ", ");
    while (it.next()) |name| {
        if (std.mem.eql(u8, name, "none")) o.replaces_system = true;
        inline for (@import("zenit_reflection").fields(Preferences)) |field| {
            if (field.type == bool and std.mem.eql(u8, name, field.name)) @field(o.prefs, field.name) = true;
        }
    }
    return o;
}

fn envOverride() Override {
    // getEnvVarOwned not posix.getenv: Windows env block is WTF-16, posix.getenv unavailable there.
    // Value is just comma-separated names, fixed stack buffer sufficient; overlength treated as no
    // override.
    var buf: [256]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&buf);
    const text = @import("zenit_environment").getOwned(fba.allocator(), "ZENIT_A11Y_PREFS") catch return .{};
    return parseOverride(text);
}

/// Re-read system value and stack env var overrides. Return whether preference changed.
pub fn refresh() bool {
    const before = g_version;
    const system: Preferences = if (system_reader) |read| Preferences.fromBits(read()) else .{};
    set(envOverride().apply(system));
    // Tests and captures pin the glass tint amount with ZENIT_GLASS_TINT_AMOUNT (macOS also
    // honours the process argument `-NSGlassTintAmount x`, read through NSUserDefaults).
    const system_tint: ?f32 = if (glass_tint_reader) |read| blk: {
        const v = read();
        break :blk if (v >= 0) v else null;
    } else null;
    setGlassTintAmount(glassTintEnvOverride() orelse system_tint);
    return g_version != before;
}

/// Native side called on NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification.
export fn zenit_a11y_preferences_changed() void {
    _ = refresh();
}

test "Preferences: 位布局与平台约定一致，parseOverride 只认已知名字" {
    try std.testing.expectEqual(@as(u8, 1), (Preferences{ .reduce_motion = true }).bits());
    try std.testing.expectEqual(@as(u8, 2), (Preferences{ .reduce_transparency = true }).bits());
    try std.testing.expectEqual(@as(u8, 4), (Preferences{ .increase_contrast = true }).bits());
    try std.testing.expectEqual(@as(u8, 8), (Preferences{ .differentiate_without_color = true }).bits());
    try std.testing.expectEqual(@as(u8, 16), (Preferences{ .invert_colors = true }).bits());
    const o = parseOverride("reduce_motion, bogus,reduce_transparency");
    try std.testing.expect(o.prefs.reduce_motion and o.prefs.reduce_transparency and !o.prefs.increase_contrast);
    try std.testing.expect(!o.replaces_system);
    // High bits cannot leak into padding.
    try std.testing.expectEqual(@as(u8, 0x1F), Preferences.fromBits(0xFFFF_FFFF).bits());
}

test "ZENIT_A11Y_PREFS: names stack on the system preferences, none replaces them" {
    const system = Preferences{ .reduce_transparency = true, .increase_contrast = true };
    // Stacking can only turn preferences on.
    try std.testing.expectEqual((Preferences{ .reduce_motion = true, .reduce_transparency = true, .increase_contrast = true }).bits(), parseOverride("reduce_motion").apply(system).bits());
    try std.testing.expectEqual(system.bits(), parseOverride("").apply(system).bits());
    // `none` pins: every preference off, or exactly the ones named, whatever the system says.
    try std.testing.expectEqual(@as(u8, 0), parseOverride("none").apply(system).bits());
    try std.testing.expectEqual((Preferences{ .reduce_motion = true }).bits(), parseOverride("none,reduce_motion").apply(system).bits());
    try std.testing.expectEqual((Preferences{ .reduce_motion = true }).bits(), parseOverride("reduce_motion, none").apply(system).bits());
}

test "glass tint amount: clamps, bumps the version only on change, env text parses as a number" {
    const saved = glassTintAmount();
    defer setGlassTintAmount(saved);
    setGlassTintAmount(null);
    const v0 = version();
    setGlassTintAmount(null);
    try std.testing.expectEqual(v0, version());
    setGlassTintAmount(1.7);
    try std.testing.expectEqual(@as(?f32, 1), glassTintAmount());
    try std.testing.expect(version() != v0);
    const v1 = version();
    setGlassTintAmount(1);
    try std.testing.expectEqual(v1, version());
    try std.testing.expectEqual(@as(?f32, 0.25), parseGlassTintOverride(" 0.25 "));
    try std.testing.expectEqual(@as(?f32, null), parseGlassTintOverride("tinted"));
    try std.testing.expectEqual(@as(?f32, 0), parseGlassTintOverride("-3"));
}

test "set: 值不变不递增版本" {
    const saved = g_current;
    defer set(saved);
    set(.{});
    const v0 = version();
    set(.{});
    try std.testing.expectEqual(v0, version());
    set(.{ .reduce_motion = true });
    try std.testing.expect(version() != v0);
    try std.testing.expect(reduceMotion());
}
