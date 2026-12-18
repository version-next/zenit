//! Styles for the ash/aviation demo (tokens only, no literals except layout sizes).
const ui = @import("ui");
const T = ui.theme.refs;

pub const root = ui.css(.{
    .width = .fill,
    .height = .fill,
    .direction = .column,
    .background = T.color.bg_primary,
});

pub const toolbar = ui.css(.{
    .width = .fill,
    .gap = T.space.space200,
    .padding = .{ .x = T.space.space400, .y = T.space.space200 },
    .align_items = .center,
    .background = T.color.bg_secondary,
    .border = .{ .width = T.border_width.thin, .color = T.color.border },
});

pub const title = ui.css(.{ .font_size = T.font_size.lg, .font_weight = T.font_weight.semibold, .color = T.color.fg_primary });
pub const subtitle = ui.css(.{ .font_size = T.font_size.sm, .color = T.color.fg_secondary });
pub const toolLabel = ui.css(.{ .font_size = T.font_size.sm, .color = T.color.fg_secondary });
pub const spacer = ui.css(.{ .width = .{ .grow = .{ .min = 0 } } });

pub const body = ui.css(.{
    .width = .fill,
    .height = .{ .grow = .{ .min = 0 } },
    .gap = T.space.space300,
    .padding = T.space.space300,
});

/// Viewport frame: rounded + overflow clip, so the GPU layer is clipped by the UI.
pub const viewport = ui.css(.{
    .width = .{ .grow = .{ .min = 0 } },
    .height = .fill,
    .corner_radius = T.radius.lg,
    .overflow = .hidden,
    .border = .{ .width = T.border_width.thin, .color = T.color.border },
    .position = .relative,
});

pub const viewportImage = ui.css(.{ .width = .fill, .height = .fill });

pub const legend = ui.css(.{
    .position = .absolute,
    .direction = .column,
    .gap = T.space.space100,
    .padding = T.space.space300,
    .corner_radius = T.radius.md,
    .background = T.color.bg_secondary,
    .opacity = 0.92,
});

pub const sidebar = ui.css(.{
    .width = ui.arb.px(300),
    .height = .fill,
    .direction = .column,
    .gap = T.space.space300,
    .padding = T.space.space400,
    .corner_radius = T.radius.lg,
    .background = T.color.bg_secondary,
    .border = .{ .width = T.border_width.thin, .color = T.color.border },
});

pub const sectionTitle = ui.css(.{ .font_size = T.font_size.sm, .font_weight = T.font_weight.semibold, .color = T.color.fg_primary });
pub const statRow = ui.css(.{ .width = .fill, .justify = .space_between, .align_items = .center });
pub const statLabel = ui.css(.{ .font_size = T.font_size.sm, .color = T.color.fg_secondary });
pub const statValue = ui.css(.{ .font_size = T.font_size.sm, .font_weight = T.font_weight.semibold, .color = T.color.fg_primary });
pub const alertRow = ui.css(.{ .font_size = T.font_size.sm, .color = T.color.fg_primary });
pub const alertHead = ui.css(.{ .font_size = T.font_size.sm, .font_weight = T.font_weight.semibold, .color = T.color.danger });
pub const divider = ui.css(.{ .width = .fill, .height = ui.arb.px(1), .background = T.color.border });

/// e2e selftest probe: an opaque box painted above the GPU layer (z-order check).
pub const probeWrap = ui.css(.{
    .position = .absolute,
    .width = .fill,
    .height = .fill,
    .align_items = .center,
    .justify = .center,
});
pub const probe = ui.css(.{
    .width = ui.arb.px(160),
    .height = ui.arb.px(80),
    .background = ui.Color.rgb(0, 255, 0),
});

/// Demo-tour caption (driven by the harness route /demo/caption).
pub const captionWrap = ui.css(.{
    .position = .absolute,
    .width = .fill,
    .height = .fill,
    .direction = .column,
    .justify = .end,
    .align_items = .start,
    .padding = T.space.space500,
});
pub const caption = ui.css(.{
    .padding = .{ .x = T.space.space400, .y = T.space.space200 },
    .corner_radius = T.radius.md,
    .background = ui.Color.rgba(10, 14, 24, 220),
    .border = .{ .width = T.border_width.thin, .color = ui.Color.rgba(120, 160, 255, 120) },
});
pub const captionText = ui.css(.{ .font_size = T.font_size.lg, .font_weight = T.font_weight.semibold, .color = ui.Color.WHITE });
