const ui = @import("ui");
const T = ui.theme.refs;
const Color = ui.Color;

pub const root = ui.css(.{
    .width = .fill,
    .height = .fill,
    .padding = 24,
    .align_items = .center,
    .background = ui.arb.hex(0xE7EFEF),
    .gradient = ui.Gradient{ .from = ui.arb.hex(0xE8F3F1), .to = ui.arb.hex(0xDAE5F2), .direction = .diagonal },
});
pub const workspace = ui.css(.{ .width = ui.Sizing.pct(100), .max_width = 620, .gap = 14 });
pub const hero = ui.css(.{
    .height = 112,
    .width = .fill,
    .padding = .{ .x = 24, .y = 18 },
    .gap = 16,
    .align_items = .center,
    .corner_radius = 18,
    .multi_gradient = ui.MultiGradient.fromSlice(&.{
        .{ .color = ui.arb.hex(0x142D3E), .position = 0 },
        .{ .color = ui.arb.hex(0x17575F), .position = 0.55 },
        .{ .color = ui.arb.hex(0x3C7F76), .position = 1 },
    }, .horizontal),
    .shadow = ui.Shadow{ .color = Color.rgba(20, 45, 62, 50), .blur = 14, .offset_y = 5 },
    .border_overlay = true,
    .border_color = Color.rgba(211, 255, 241, 98),
    .border_top_width = 2,
    .border_left_width = 1,
});
pub const emblem = ui.css(.{ .width = 48, .height = 48, .position = .relative, .align_items = .center, .justify = .center });
pub const ring = ui.css(.{ .width = 48, .height = 48, .position = .absolute, .opacity = 0.8 });
pub const icon = ui.css(.{ .width = 22, .height = 22, .color = ui.arb.hex(0xD9FFF4) });
pub const heading = ui.css(.{ .gap = 3 });
pub const title = ui.css(.{ .font_size = ui.arb.px(30), .font_weight = T.font_weight.semibold, .color = ui.arb.hex(0xF1FFFB) });
pub const subtitle = ui.css(.{ .font_size = T.font_size.md, .color = ui.arb.hex(0xB8E9E1) });

pub const panel = ui.css(.{
    .width = .fill,
    .gap = 9,
    .padding = 14,
    .corner_radius = 14,
    .background = T.color.bg_primary,
    .border = .{ .width = 1, .color = T.color.border, .overlay = true },
});
pub const toolbar = ui.css(.{ .width = .fill, .gap = 12, .align_items = .center });
pub const count = ui.css(.{ .font_size = T.font_size.lg, .font_weight = T.font_weight.semibold });
pub const muted = ui.css(.{ .font_size = T.font_size.sm, .color = T.color.fg_secondary });
pub const status = ui.css(.{ .font_size = T.font_size.sm, .font_weight = T.font_weight.semibold, .color = ui.arb.hex(0x17675D) });
pub const listHeading = ui.css(.{ .width = .fill, .justify = .space_between, .align_items = .center });
pub const queue = ui.css(.{ .width = .fill });
pub const queueRow = ui.css(.{
    .width = .fill,
    .padding = .{ .x = 8, .y = 6 },
    .font_size = T.font_size.sm,
    .use_monospace_font = true,
    .border_bottom_width = 1,
    .border_color = T.color.border,
});
