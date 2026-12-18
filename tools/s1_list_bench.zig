//! Headless S1 list benchmark (no GPU, no window): gpu-ui-bench apps/zenit/v4 S1 — a 10k-row
//! VirtualList (64px rows: swatch, two texts, Tag), scrolled 2000px/s from the root
//! before-render hook. Reports Cx.render thread CPU per frame (cx.perf).
//!
//!   s1-list-bench <rows.json> [runs]
const std = @import("std");
const ui = @import("ui");
const v = ui.view;
const W = ui.widgets;
const C = ui.Color;

const Row = struct { id: usize, title: []const u8, sub: []const u8, tag: []const u8, color: []const u8 };
const width: f32 = 1440;
const height: f32 = 900;
const warmup_frames = 40;
const measured_frames = 400;

var g_rows: []Row = &.{};
var g_scope: *ui.Scope = undefined;
var g_list: *W.VirtualListState = undefined;
var g_t: f64 = 0;

fn rootStyle(_: *const ui.ThemeTokens) ui.BoxStyle {
    return .{ .width = .{ .grow = .{} }, .height = .{ .grow = .{} }, .background = C.hex(0xf6f5f2) };
}
fn text(size: f32, weight: u16, line: f32, color: u24) ui.TextStyle {
    return .{ .font_size = size, .font_weight = weight, .line_height = line / size, .color = C.hex(color), .wrap = .word };
}
fn rowRender(node: *ui.Node, index: usize, cx: *ui.Cx) void {
    const r = g_rows[index];
    const c = std.fmt.parseInt(u24, r.color[1..], 16) catch @panic("color");
    _ = v.mountOwned(g_scope, cx, node, v.row(.{ .style = .{ .width = .{ .grow = .{} }, .height = .{ .px = 64 }, .padding = .{ .left = 8, .right = 8 }, .align_items = .center, .gap = 16 } }, .{
        v.box(.{ .style = .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .background = C.hex(c), .corner_radius = 8 } }, .{}),
        v.col(.{ .style = .{ .width = .{ .grow = .{} } } }, .{
            v.text(.{ .style = text(15, 600, 24, 0x111111) }, r.title),
            v.text(.{ .style = text(13, 400, 22, 0x333333) }, r.sub),
        }),
        v.attrs(.{ .style = .{ .corner_radius = 6 } }, W.Tag(.{ .label = r.tag })),
    })) catch @panic("row mount");
}
fn beforeRender(_: *ui.Node) void {
    const max: f64 = @max(0, 10000 * 64 - height);
    const d = @mod(g_t * 2000, 2 * max);
    W.setScrollY(g_list.scroll_state, g_list.content_node, @floatCast(if (d > max) 2 * max - d else d));
}

const Acc = struct { n: u64 = 0, render_cpu: u64 = 0, retained: u64 = 0, paint: u64 = 0, br_cpu: u64 = 0, lowering: u64 = 0, items: u64 = 0, geom_hash: u64 = 0 };

fn run(a: std.mem.Allocator, io: std.Io, acc: *Acc) !void {
    const cx = try ui.Cx.init(a, io);
    defer cx.deinit();
    cx.tokens = &ui.theme.light;
    cx.setViewport(width, height);
    const scope = try ui.Scope.init(a, null, cx.owner);
    defer scope.dispose();
    g_scope = scope;
    const root = try v.render(scope, cx, v.box(.{ .style = rootStyle }, .{}));
    cx.root = root;
    const list = try W.VirtualList(.{ .item_count = g_rows.len, .item_height = 64, .width = width, .height = height }).mount(scope, cx, rowRender);
    g_list = list.state;
    try root.appendChild(cx.allocator, list.container);
    root.addBeforeRender(beforeRender);
    cx.layout();
    _ = cx.render();
    cx.layout();
    var frame: usize = 0;
    while (frame < warmup_frames + measured_frames) : (frame += 1) {
        g_t = @as(f64, @floatFromInt(frame)) / 120.0;
        cx.frame_time_ms = g_t * 1000.0;
        const items = cx.render();
        const p = cx.perf;
        cx.layout();
        if (frame >= warmup_frames) {
            acc.n += 1;
            acc.render_cpu += p.render_cpu_us;
            acc.retained += p.rn_retained_us;
            acc.paint += p.rn_paint_us;
            acc.br_cpu += p.before_render_cpu_us;
            acc.lowering += p.phase_prebuild_us;
            acc.items += items.len;
            var hh = std.hash.Wyhash.init(acc.geom_hash);
            for (cx.lowering.main_paint.items) |it| {
                hh.update(std.mem.asBytes(&it.geom));
                hh.update(std.mem.asBytes(&it.color));
                hh.update(std.mem.asBytes(&it.kind));
            }
            acc.geom_hash = hh.final();
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const a = std.heap.smp_allocator;
    const io = init.io;
    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.MissingRowsJson;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, args[1], a, .limited(16 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice([]Row, a, bytes, .{ .allocate = .alloc_always });
    g_rows = parsed.value;
    const nruns: usize = if (args.len > 2) try std.fmt.parseInt(usize, args[2], 10) else 5;
    var acc: Acc = .{};
    for (0..nruns) |_| try run(a, io, &acc);
    const n: f64 = @floatFromInt(acc.n);
    const f = struct {
        fn d(x: u64, n_: f64) f64 {
            return @as(f64, @floatFromInt(x)) / n_;
        }
    }.d;
    try w.print("S1: render_cpu {d:.1} | br_cpu {d:.1} | retained {d:.1} paint {d:.1} | lowering {d:.1} | items {d:.0} us\n", .{ f(acc.render_cpu, n), f(acc.br_cpu, n), f(acc.retained, n), f(acc.paint, n), f(acc.lowering, n), f(acc.items, n) });
    try w.print("   geom_hash {x}\n", .{acc.geom_hash});
    try w.flush();
}
