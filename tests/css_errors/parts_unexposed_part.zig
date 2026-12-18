//! S6 negative test: requesting a part not declared in `Result.public_parts` is a compile error.
const ui = @import("ui");
const Panel = struct {
    const Result = struct {
        outer: *ui.Node,
        internal_only: *ui.Node,
        pub const public_parts = .{
            .outer = ui.PartAccess{ .test_id = true, .style = true },
        };
        pub fn viewParts(self: Result) ui.ViewParts {
            return .{ .root = self.outer };
        }
    };
    pub fn mount(_: Panel, _: *ui.Scope, _: *ui.Cx) !Result {
        unreachable;
    }
};
test {
    const element = ui.view.attrs(.{ .parts = .{ .internal_only = "leak" } }, Panel{});
    _ = ui.view.render(undefined, undefined, element) catch {};
}
