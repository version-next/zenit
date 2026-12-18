//! S6 negative test: overwriting Modal close_button's `on_click` through `.parts` is a compile error.
const ui = @import("ui");
fn noop() void {}
test {
    const element = ui.view.attrs(.{
        .parts = .{
            .close_button = .{ .on_click = ui.Cx.simpleHandler(struct {
                fn f(_: *anyopaque) void {
                    noop();
                }
            }.f, undefined) },
        },
    }, ui.widgets.Modal(.{ .title = "Guarded", .open = true }));
    _ = ui.view.render(undefined, undefined, element) catch {};
}
