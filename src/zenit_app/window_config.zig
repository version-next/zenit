const builtin = @import("builtin");

pub const WindowChrome = @import("system_sdk").window_chrome.Config;

/// A native key event offered to `Config.on_key` before UI dispatch.
pub const KeyEvent = struct {
    key: @import("ui").events.KeyCode,
    modifiers: @import("ui").events.Modifiers,
    pressed: bool,
};

/// Initial position of a window.
pub const Placement = enum {
    /// Platform default (AppKit centres on screen, Win32 cascades).
    default,
    /// Centre on `WindowConfig.owner`, slightly above the middle and clamped to
    /// the owner's screen work area. Palette / find panel convention.
    center_on_owner,
};

pub const WindowConfig = struct {
    /// Stable logical identity for restart snapshots; null uses creation order.
    persist_key: ?[]const u8 = null,
    min_width: u32 = 0,
    min_height: u32 = 0,
    /// Zoom/maximize affordance (green button, title-bar double-click,
    /// performZoom:). macOS honors this today; other backends reject `false`
    /// with error.UnsupportedWindowCapability rather than silently maximizing.
    maximizable: bool = true,
    /// Window state restoration. Transient windows (panels, dashboards) opt
    /// out so they never join the platform restore pass. Only macOS has a
    /// restore pass; elsewhere `false` is trivially true.
    restorable: bool = true,
    width: if (builtin.os.tag == .windows) u32 else u16 = 800,
    height: if (builtin.os.tag == .windows) u32 else u16 = 600,
    title: [:0]const u8 = if (builtin.os.tag == .windows) "Zenit" else "zenit",
    /// Create a native non-main NSPanel on macOS. Other platforms use a normal window.
    panel: bool = false,
    /// Window chrome mode: `.native`, `.{ .custom = .{ .height = ... } }`, or `.{ .frameless = .{} }`.
    /// Custom and frameless windows declare drag/client areas with `DragRegion` / `ClientRegion`
    /// (or node `window_region`). Platform degradation is reported via `cx.windowChrome()`.
    chrome: WindowChrome = .native,
    /// Experimental AppKit host prototype; other backends reject visible policies.
    /// Final host preference/fallback contract is not frozen yet.
    fullscreen_header: @import("system_sdk").window_chrome.HeaderVisibility = .hidden,
    /// Owner window (MultiWindowApp only). An owned window stays above its
    /// owner, comes forward with it, never floats over other applications, and
    /// is closed with it. Use with `chrome = .frameless` for panels. Linux
    /// keeps an independent window for now.
    owner: ?@import("system_sdk").events.WindowId = null,
    /// When true with `owner != null`, the owner window ignores pointer/scroll/key
    /// input and keeps this child window in front and key until this window closes.
    owner_modal: bool = false,
    placement: Placement = .default,
};
