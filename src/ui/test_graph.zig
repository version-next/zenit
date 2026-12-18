//! Source aliases for integration tests that exercise several UI packages.
pub const ui_core = @import("core.zig");
pub const internal = ui_core.internal;
pub const ui_widgets = @import("components/mod.zig");
pub const devtools_api = @import("devtools.zig");
