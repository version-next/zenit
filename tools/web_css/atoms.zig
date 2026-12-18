//! Build-time generator: the Web DOM host's atomic stylesheet (zenit-atoms.css).
//! Zero runtime: every enumerable atom (layout keywords, spacing/type scales,
//! theme-token colours) is a class rule in this file; the host only writes class
//! names. Values first seen at runtime are inserted once by the host.
//! argv: <out.css>
const std = @import("std");
const core = @import("core");

const Ctx = struct {
    w: *std.Io.Writer,
    seen: *std.StringHashMap(void),
    a: std.mem.Allocator,
    fn rule(self: Ctx, prop: []const u8, value: []const u8) anyerror!void {
        var b: [96]u8 = undefined;
        const cls = core.web_atoms.atoms.className(&b, prop, value);
        if (self.seen.contains(cls)) return;
        try self.seen.put(try self.a.dupe(u8, cls), {});
        try core.web_atoms.writeRule(self.w, prop, value);
    }
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.Usage;
    const a = init.arena.allocator();
    var aw: std.Io.Writer.Allocating = .init(a);
    const w = &aw.writer;
    try w.writeAll("/* zenit-atoms.css — generated at build time by tools/web_css/atoms.zig. Do not edit.\n" ++
        " * Atomic classes for the Web DOM host (src/ui/web/style_atoms.zig). */\n");
    var seen = std.StringHashMap(void).init(a);
    try core.web_atoms.forEach(Ctx{ .w = w, .seen = &seen, .a = a }, Ctx.rule);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = aw.written() });
}
