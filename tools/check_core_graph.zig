//! Check named build dependencies and every literal Zig import in the source
//! closure. Linker dead-code elimination cannot hide an upward dependency.
const std = @import("std");

fn forbidden(path: []const u8) bool {
    if (std.mem.eql(u8, path, "ui") or std.mem.eql(u8, path, "text_core")) return true;
    var parts = std.mem.tokenizeAny(u8, path, "/\\");
    while (parts.next()) |part| {
        for ([_][]const u8{
            "components",                    "ui.zig",                  "ui_libs",
            "icons",                         "icons_pkg.zig",           "svg_assets.zig",
            "zenit_icons",                   "zenit_system_icons",      "icons_common_generated.zig",
            "icons_lucide_generated.zig",    "system_icons_lucide.zig", "text_core.zig",
            "piece_tree",                    "piece_tree.zig",          "piece_tree_pkg.zig",
            "zenit_piece_tree",              "sum_tree.zig",            "piece_table.zig",
            "undo_stack.zig",                "fenwick_tree.zig",        "wrap_map.zig",
            "prepared_wrap_line.zig",        "devtools",                "devtools.zig",
            "inspector.zig",                 "devtools_overlay.zig",    "source_link.zig",
            "component_index_generated.zig",
        }) |name| {
            if (std.mem.eql(u8, part, name)) return true;
        }
    }
    return false;
}

const Scan = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    seen: std.StringHashMap(void),

    fn visit(scan: *Scan, source: []const u8) !void {
        if (forbidden(source)) {
            std.debug.print("pure-core graph contains forbidden source {s}\n", .{source});
            return error.ForbiddenDependency;
        }
        const entry = try scan.seen.getOrPut(source);
        if (entry.found_existing) return;
        const cwd = std.Io.Dir.cwd();
        const bytes = try cwd.readFileAlloc(scan.io, source, scan.allocator, .limited(16 * 1024 * 1024));
        var lexer = std.zig.Tokenizer.init(try scan.allocator.dupeSentinel(u8, bytes, 0));
        while (true) {
            const token = lexer.next();
            if (token.tag == .eof) return;
            if (token.tag != .builtin or !std.mem.eql(u8, bytes[token.loc.start..token.loc.end], "@import")) continue;
            if (lexer.next().tag != .l_paren) return error.InvalidImport;
            const literal = lexer.next();
            if (literal.tag != .string_literal) return error.InvalidImport;
            const import = try std.zig.string_literal.parseAlloc(scan.allocator, bytes[literal.loc.start..literal.loc.end]);
            if (forbidden(import)) {
                std.debug.print("pure-core source {s} imports {s}\n", .{ source, import });
                return error.ForbiddenDependency;
            }
            if (std.mem.endsWith(u8, import, ".zig")) {
                const path = try std.fs.path.resolve(scan.allocator, &.{ std.fs.path.dirname(source) orelse ".", import });
                try scan.visit(path);
            }
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 4 or args.len % 2 != 1) return error.MissingGraph;
    var scan: Scan = .{ .allocator = allocator, .io = init.io, .seen = .init(allocator) };
    var roots: usize = 0;
    var imports: usize = 0;
    var i: usize = 1;
    while (i < args.len) : (i += 2) {
        const kind = args[i];
        const value = args[i + 1];
        if (std.mem.eql(u8, kind, "--source")) {
            roots += 1;
            try scan.visit(try std.fs.path.resolve(allocator, &.{value}));
        } else if (std.mem.eql(u8, kind, "--import")) {
            imports += 1;
            if (forbidden(value)) {
                std.debug.print("pure-core graph contains forbidden named import {s}\n", .{value});
                return error.ForbiddenDependency;
            }
        } else return error.InvalidArgument;
    }
    if (roots < 2 or imports == 0) return error.MissingGraph;
    std.debug.print("pure-core module graph PASS: {d} roots, {d} named edges, {d} Zig sources, zero forbidden dependencies\n", .{ roots, imports, scan.seen.count() });
}
