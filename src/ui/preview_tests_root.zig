//! Preview fixtures use the public facade over the integration test runtime.
const graph = @import("test_graph.zig");
pub const ui_core = graph.ui_core;
pub const internal = graph.internal;
pub const ui_widgets = graph.ui_widgets;
pub const devtools_api = graph.devtools_api;

comptime {
    const environment = @import("zenit_environment");
    if (environment.lp3_gate) {
        _ = @import("template.zig");
        _ = @import("template_equivalence_tests.zig");
    }
    if (environment.lp4_gate) _ = @import("template_reload_tests.zig");
    if (environment.lp2_gate) {
        _ = @import("style_reload_tests.zig");
        _ = @import("style_reload_manifest.zig");
    }
}
