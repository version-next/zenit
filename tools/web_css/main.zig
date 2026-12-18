//! Build-time generator: styles module (ui.css / ui.cva / YSS twin) -> CSS file.
//! Zero runtime: the browser loads the emitted stylesheet; nothing here ships.
//! argv: <out.css> <prefix>
const std = @import("std");
const ui = @import("ui");
const styles = @import("styles");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 3) return error.Usage;
    var aw: std.Io.Writer.Allocating = .init(init.gpa);
    defer aw.deinit();
    const w = &aw.writer;
    try ui.web_css.emitTokens(w, ":root,[data-zenit-host]", &ui.theme.light);
    try ui.web_css.emitTokens(w, "[data-theme=\"dark\"],[data-zenit-host][data-theme=\"dark\"]", &ui.theme.dark);
    try ui.web_css.emitModule(styles, w, .{ .prefix = prefix }, &ui.theme.light);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = aw.written() });
}

const prefix = @import("web_css_options").prefix;
