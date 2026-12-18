//! A full-viewport Canvas app. The browser hosts one canvas and bridges input
//! to the same Zenit widgets and display list used on desktop.
const std = @import("std");
const ui = @import("ui");
const v = ui.view;
const W = ui.widgets;
const S = @import("styles.zig");

pub const panic = ui.web.panic;
pub const std_options_debug_io = ui.web.io;
pub const zenit_web_surface = ui.web.Surface.canvas;
pub const zenit_web_glass = false;

comptime {
    ui.web.exportApp(@This());
}

const Row = struct { id: u32, label: []const u8 };
const rows = blk: {
    @setEvalBranchQuota(400_000);
    var items: [200]Row = undefined;
    for (&items, 0..) |*item, i| item.* = .{
        .id = i,
        .label = std.fmt.comptimePrint("Frame {d:0>3}", .{i + 1}),
    };
    break :blk items;
};

const row_props = .{ .style = S.queueRow };
fn rowView(row: Row) @TypeOf(v.text(row_props, @as([]const u8, ""))) {
    return v.text(row_props, row.label);
}

fn increment(n: u32) u32 {
    return n + 1;
}
fn isEven(n: u32) bool {
    return n % 2 == 0;
}

/// Two accent arcs around the emblem, including a solid sector.
fn drawEmblem(ctx: ui.DrawContext, _: void, _: v.Frame) !void {
    const list = ctx.display_list orelse return;
    const header = ctx.display_header orelse return;
    try list.append(.{ .arc = .{
        .header = header,
        .cx = 24,
        .cy = 24,
        .outer_radius = 22,
        .stroke_width = 1.5,
        .start_angle = -2.5,
        .end_angle = 2.5,
        .color = ui.Color.rgba(183, 247, 237, 160),
    } });
    try list.append(.{ .arc = .{
        .header = header,
        .cx = 40,
        .cy = 8,
        .outer_radius = 3,
        .stroke_width = 7,
        .start_angle = 0,
        .end_angle = 2 * std.math.pi,
        .color = ui.arb.hex(0xC9FFF0),
    } });
}

pub fn mount(cx: *ui.Cx, scope: *ui.Scope) anyerror!*ui.Node {
    const count = try scope.createSignal(u32, 0);
    const doubled = try scope.createMemo(u32, .{ .count = count }, struct {
        fn compute(ctx: anytype) u32 {
            return ctx.count.get() * 2;
        }
    }.compute);
    const even = ui.map(count, isEven);
    const note = try scope.createText("", .{});

    return v.render(scope, cx, v.col(.{ .style = S.root }, .{
        v.col(.{ .style = S.workspace }, .{
            v.row(.{ .style = S.hero }, .{
                v.box(.{ .style = S.emblem }, .{
                    v.canvas(.{ .style = S.ring }, v.paint(.{}, drawEmblem)),
                    v.icon(.{ .style = S.icon }, ui.icons.layers),
                }),
                v.col(.{ .style = S.heading }, .{
                    v.text(.{ .style = S.title }, "Canvas Studio"),
                    v.text(.{ .style = S.subtitle }, "Render queue"),
                }),
            }),
            v.col(.{ .style = S.panel }, .{
                v.row(.{ .style = S.toolbar }, .{
                    v.text(.{ .style = S.count }, v.fmt("Count {d}", .{count})),
                    v.text(.{ .style = S.muted }, v.fmt("Double {d}", .{doubled})),
                    v.show(even, .{v.text(.{ .style = S.status }, "Even")})
                        .fallback(.{v.text(.{ .style = S.status }, "Odd")}),
                    W.Button(.{ .label = "+1", .variant = .primary, .on_click = ui.on.update(count, increment) }),
                }),
                W.Input(.{ .placeholder = "Add a note · 输入中文", .value = note }),
                v.text(.{ .style = S.muted }, v.fmt("Note: {s}", .{note})),
            }),
            v.col(.{ .style = S.panel }, .{
                v.row(.{ .style = S.listHeading }, .{
                    v.text(.{ .style = S.count }, "Frames"),
                    v.text(.{ .style = S.muted }, "200 queued"),
                }),
                v.with(W.ScrollArea(.{ .height = 196, .scrollbars = .always }), .{
                    v.col(.{ .style = S.queue }, .{v.each(&rows, .id, rowView)}),
                }),
            }),
        }),
    }));
}
