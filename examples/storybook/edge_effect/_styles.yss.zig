// GENERATED FILE, do not edit: generated from styles.yss; after editing the source run `zig build gen-yix` (yix-lsp regenerates it on save).
//! Edge effect story styles.
const ui = @import("ui");

pub const root = ui.previewCss("examples/storybook/edge_effect/styles.yss", "root", @embedFile("styles.yss"), .{ .direction = .column, .gap = ui.tokenRef(.space, "space400"), });
pub const heading = ui.previewCss("examples/storybook/edge_effect/styles.yss", "heading", @embedFile("styles.yss"), .{ .font_size = ui.tokenRef(.font_size, "lg"), .font_weight = 600, .color = ui.tokenRef(.color, "fg-primary"), });
pub const lede = ui.previewCss("examples/storybook/edge_effect/styles.yss", "lede", @embedFile("styles.yss"), .{ .font_size = ui.tokenRef(.font_size, "sm"), .line_height = 1.4, .color = ui.tokenRef(.color, "fg-secondary"), .width = 560, });
pub const caption = ui.previewCss("examples/storybook/edge_effect/styles.yss", "caption", @embedFile("styles.yss"), .{ .font_size = ui.tokenRef(.font_size, "xs"), .color = ui.tokenRef(.color, "fg-secondary"), });

/// The editor surface: content scrolls under the header and the band (positioned container).
pub const stage = ui.previewCss("examples/storybook/edge_effect/styles.yss", "stage", @embedFile("styles.yss"), .{ .width = 560, .height = 260, .position = .relative, .overflow = .hidden, .corner_radius = 12, .background = ui.tokenRef(.color, "bg-primary"), .flex_shrink = 0, });
/// The 32 pt glass top bar row (toolbar capsules are 36 pt; the row centres them in 52).
pub const topbar = ui.previewCss("examples/storybook/edge_effect/styles.yss", "topbar", @embedFile("styles.yss"), .{ .position = .absolute, .inset = ui.Inset{ .top = .{ .px = 8 }, .left = .{ .px = 12 }, .right = .{ .px = 12 } }, .height = 36, .direction = .row, });

pub const page = ui.previewCss("examples/storybook/edge_effect/styles.yss", "page", @embedFile("styles.yss"), .{ .direction = .column, .gap = ui.tokenRef(.space, "space300"), .padding = 16, });
pub const line = ui.previewCss("examples/storybook/edge_effect/styles.yss", "line", @embedFile("styles.yss"), .{ .font_size = ui.tokenRef(.font_size, "md"), .color = ui.tokenRef(.color, "fg-primary"), });
pub const stripes = ui.previewCss("examples/storybook/edge_effect/styles.yss", "stripes", @embedFile("styles.yss"), .{ .direction = .row, .gap = ui.tokenRef(.space, "space200"), });
pub const block = ui.previewCss("examples/storybook/edge_effect/styles.yss", "block", @embedFile("styles.yss"), .{ .width = 120, .height = 56, .corner_radius = 8, .padding = 8, });
pub const red = ui.previewCss("examples/storybook/edge_effect/styles.yss", "red", @embedFile("styles.yss"), .{ .background = ui.Color.hex(0xe5484d), });
pub const blue = ui.previewCss("examples/storybook/edge_effect/styles.yss", "blue", @embedFile("styles.yss"), .{ .background = ui.Color.hex(0x3e63dd), });
pub const green = ui.previewCss("examples/storybook/edge_effect/styles.yss", "green", @embedFile("styles.yss"), .{ .background = ui.Color.hex(0x30a46c), });
pub const amber = ui.previewCss("examples/storybook/edge_effect/styles.yss", "amber", @embedFile("styles.yss"), .{ .background = ui.Color.hex(0xffc53d), });
pub const block_label = ui.previewCss("examples/storybook/edge_effect/styles.yss", "block_label", @embedFile("styles.yss"), .{ .font_size = ui.tokenRef(.font_size, "sm"), .font_weight = 600, .color = ui.Color.hex(0xffffff), });

//# yix-map styles.yss
