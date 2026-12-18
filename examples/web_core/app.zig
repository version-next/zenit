//! A single reactive view hosted as DOM or Canvas by the core package.
const core = @import("core");
const v = core.view;

pub const panic = core.web.panic;
pub const std_options_debug_io = core.web.io;
pub const zenit_web_glass = false;

comptime {
    core.web.exportApp(@This());
}

fn increment(count: u32) u32 {
    return count + 1;
}

pub fn mount(cx: *core.Cx, scope: *core.Scope) anyerror!*core.Node {
    const count = try scope.createSignal(u32, 0);
    const t = cx.tokens;
    return v.render(scope, cx, v.col(.{ .style = .{
        .width = core.Sizing.fill(),
        .height = core.Sizing.fill(),
        .padding = core.Padding.all(32),
        .gap = 16,
        .background = t.tokens.color.bg_primary,
    } }, .{
        v.text(.{ .style = .{ .font_size = core.arb.px(26), .color = t.tokens.color.fg_primary } }, "Core counter"),
        v.box(.{
            .test_id = "core-increment",
            .a11y = .{ .role = .button, .label = "Increment" },
            .focusable = true,
            .on_click = core.on.update(count, increment),
            .style = .{
                .width = .{ .px = 144 },
                .height = .{ .px = 44 },
                .justify = .center,
                .align_items = .center,
                .background = core.arb.hex(0x205F54),
                .corner_radius = 8,
                .cursor = .pointer,
            },
        }, .{v.text(.{ .style = .{ .font_size = t.tokens.font_size.xl, .color = core.Color.WHITE } }, "Increment")}),
        v.text(.{
            .test_id = "core-count",
            .style = .{ .font_size = core.arb.px(18), .color = t.tokens.color.fg_primary },
        }, v.fmt("Count: {d}", .{count})),
    }));
}
