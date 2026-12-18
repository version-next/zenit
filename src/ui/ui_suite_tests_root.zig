//! test-headless's UI suite: the test-ui root (ui_test_root.zig) and the test-ui-core root
//! (tests_root.zig) in one test binary. Both roots are built with the same module imports and
//! options; tests reachable from both compile and run once here, under their usual names.
//! Sources reach the graph as `@import("core")` (this root), so it exports what both roots do.
const graph = @import("test_graph.zig");
pub const ui_core = graph.ui_core;
pub const internal = graph.internal;
pub const ui_widgets = graph.ui_widgets;
pub const devtools_api = graph.devtools_api;

test {
    _ = @import("ui_test_root.zig");
    _ = @import("tests_root.zig");
}
