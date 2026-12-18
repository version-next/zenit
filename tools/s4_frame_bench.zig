//! Headless frame benchmark for the root before_render hook scenes of gpu-ui-bench (no GPU, no
//! window). Measures Cx.render thread CPU time per frame (cx.perf) and its stages.
//!
//!   S4: 500 `v.attrs(W.Card)` cards on one root; the root before_render hook rewrites every
//!       card's translate (plus three unchanged fields) through setStyleInline each frame, like
//!       apps/zenit/v4 S4.
//!   S1: a 10,000-row VirtualList (64 px rows: swatch, two text lines, tag) scrolled by the root
//!       hook at 2000 px/s through W.setScrollY, like apps/zenit/v4 S1 (rows are synthesized).
//!
//!   S2: the streaming chat of apps/zenit/v4 S2: 200 messages (role text + W.Markdown) in a
//!       ScrollArea kept at the bottom by a before_render hook on its container; the last
//!       message's Markdown text grows by one token per frame (the app's 25 ms timer at 40
//!       tokens/s). Data is read (read-only) from $GPU_UI_BENCH_DIR (default
//!       ~/work/gpu-ui-bench)/apps/zenit/v4/src/{chat.json,stream.txt}.
//!
//! Variants: hook scope `.subtree` (what the apps register) or `.dirty_marking`, moving or static
//! (the hook writes the frame-0 values every frame). Each frame also chains the lowered output
//! (geometry, color, kind of every main_paint item) into a hash, so variants / builds / env
//! switches can be compared for identical output.
//!
//!   zig build s4-frame-bench -Doptimize=ReleaseFast
//!   zig-out/bin/s4-frame-bench <variant-index> [runs]     (one variant, runs x 400 frames)
//!   zig-out/bin/s4-frame-bench                            (all variants, alternating rounds)
const std = @import("std");
const ui = @import("ui");
const v = ui.view;
const W = ui.widgets;
const C = ui.Color;

const card_count = 500;
const warmup_frames = 40;
const measured_frames = 400;
const rounds = 3;

const Scene = enum { s4, s1, overlay, s2 };

const Message = struct { role: []const u8, text: []const u8 };
var g_chat: []Message = &.{};
var g_stream: []const u8 = "";
var g_token_ends: std.ArrayList(usize) = .empty;
var g_last: ?*ui.Signal([]const u8) = null;
var g_chat_scroll: ?W.ScrollAreaResult = null;
var g_tokens: usize = 0;
var g_text_buf: std.ArrayList(u8) = .empty;

fn loadS2(a: std.mem.Allocator, io: std.Io) !void {
    if (g_chat.len != 0) return;
    const env_dir = std.c.getenv("GPU_UI_BENCH_DIR");
    const home = std.c.getenv("HOME") orelse return error.NoHome;
    const base = if (env_dir) |d| try a.dupe(u8, std.mem.span(d)) else try std.fmt.allocPrint(a, "{s}/work/gpu-ui-bench", .{std.mem.span(home)});
    const dir = try std.fmt.allocPrint(a, "{s}/apps/zenit/v4/src", .{base});
    const chat_src = try std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(a, "{s}/chat.json", .{dir}), a, .limited(16 * 1024 * 1024));
    g_stream = try std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(a, "{s}/stream.txt", .{dir}), a, .limited(16 * 1024 * 1024));
    const parsed = try std.json.parseFromSlice([]Message, a, chat_src, .{ .allocate = .alloc_always });
    g_chat = parsed.value;
    if (g_chat.len != 200) return error.BadFixture;
    for (g_chat) |*m| m.text = try std.mem.replaceOwned(u8, a, m.text, "\\n", "\n");
    var in_word = false;
    for (g_stream, 0..) |ch, i| {
        const space = std.ascii.isWhitespace(ch);
        if (!space and !in_word and i > 0) try g_token_ends.append(a, i);
        in_word = !space;
    }
    try g_token_ends.append(a, g_stream.len);
    if (g_token_ends.items.len != 2240) return error.BadTokenization;
}

fn stickBottom(_: *ui.Node) void {
    if (g_chat_scroll) |s| W.setScrollY(s.state, s.content, s.state.maxScrollY());
}

/// apps/zenit/v4 tick for S2: the last message's text = its fixture text + the first n tokens.
fn streamTokens(n_raw: usize) void {
    const n = @min(g_token_ends.items.len, n_raw);
    if (n == g_tokens) return;
    const suffix = if (n == 0) "" else g_stream[0..g_token_ends.items[n - 1]];
    g_text_buf.clearRetainingCapacity();
    g_text_buf.appendSlice(std.heap.smp_allocator, g_chat[199].text) catch @panic("stream");
    g_text_buf.appendSlice(std.heap.smp_allocator, suffix) catch @panic("stream");
    g_last.?.set(g_text_buf.items);
    g_tokens = n;
}

fn buildS2(scope: *ui.Scope, cx: *ui.Cx, root: *ui.Node) !void {
    const scroll = try W.ScrollArea(.{ .width = list_width, .height = list_height, .padding = ui.Padding.all(16) }).mount(scope, cx);
    g_chat_scroll = scroll;
    scroll.container.addBeforeRender(stickBottom);
    try root.appendChild(cx.allocator, scroll.container);
    g_tokens = 0;
    for (g_chat, 0..) |m, i| {
        const col = try v.mountOwned(scope, cx, scroll.content, v.col(.{ .style = .{ .width = .{ .grow = .{} }, .flex_shrink = 0, .padding = .{ .bottom = 12 } } }, .{
            v.text(.{ .style = .{ .font_size = 15, .font_weight = 700, .line_height = 24.0 / 15.0, .color = C.hex(0x111111), .wrap = .word } }, m.role),
        }));
        if (i == 199) {
            g_last = try scope.createText(m.text, .{});
            _ = try v.mountOwned(scope, cx, col, W.Markdown(.{ .text = g_last.?, .options = .{ .base_font_size = 15, .code_font_size = 15 } }));
        } else _ = try v.mountOwned(scope, cx, col, W.Markdown(.{ .text = m.text, .options = .{ .base_font_size = 15, .code_font_size = 15 } }));
    }
}

var g_cards: [card_count]*ui.Node = undefined;
var g_cx: *ui.Cx = undefined;
var g_scope: *ui.Scope = undefined;
var g_list: ?*W.VirtualListState = null;
var g_t: f64 = 0;
var g_static = false;
var g_scene: Scene = .s4;

fn rootStyle(_: *const ui.ThemeTokens) ui.BoxStyle {
    return .{ .width = .{ .grow = .{} }, .height = .{ .grow = .{} }, .background = C.hex(0xf6f5f2) };
}

fn cardStyle(i: usize) ui.BoxStyle {
    const x = @as(f32, @floatFromInt(i % 25)) * 50 + 16;
    const y = @as(f32, @floatFromInt(i / 25)) * 34 + 16;
    return .{
        .position = .absolute,
        .inset = .{ .left = .{ .px = x }, .top = .{ .px = y } },
        .width = .{ .px = 96 },
        .height = .{ .px = 64 },
        .flex_shrink = 0,
        .corner_radius = 12,
        .border_width = 0,
        .background = C.WHITE,
        .gradient = .{ .from = C.hex(0x4f7cff), .to = C.hex(0x8a5cff), .direction = .diagonal },
        .shadow = .{ .blur = 16, .offset_y = 4, .color = C.rgba(0, 0, 0, 64) },
    };
}

/// apps/zenit/v4 updateMotion for S4.
fn writeCards(t: f64) void {
    for (g_cards, 0..) |node, i| {
        const phase = 2 * std.math.pi * 0.25 * t + @as(f64, @floatFromInt(i)) * 0.1;
        node.setStyleInline(g_cx.allocator, .{
            .border_width = 0,
            .border_color = C.TRANSPARENT,
            .shadow = .{ .blur = 16, .offset_y = 4, .color = C.rgba(0, 0, 0, 64) },
            .translate_x = @as(f32, @floatCast(@sin(phase) * 12)),
            .translate_y = @as(f32, @floatCast(@cos(phase) * 12)),
        });
    }
}

const list_width: f32 = 1280;
const list_height: f32 = 720;
const row_count = 10_000;

/// apps/zenit/v4 updateMotion for S1.
fn scrollList(t: f64) void {
    const s = g_list.?;
    const max: f64 = @max(0, row_count * 64 - list_height);
    const d: f64 = @mod(t * 2000, 2 * max);
    W.setScrollY(s.scroll_state, s.content_node, @floatCast(if (d > max) 2 * max - d else d));
}

const words = [_][]const u8{ "native", "型面", "widget", "框无窗", "shader", "layout", "atlas", "内窗", "agent", "排版", "text", "存性" };
var g_title_buf: [row_count][48]u8 = undefined;
var g_sub_buf: [row_count][96]u8 = undefined;
var g_titles: [row_count][]const u8 = undefined;
var g_subs: [row_count][]const u8 = undefined;

fn synthRows() void {
    for (0..row_count) |i| {
        var fbs = std.Io.Writer.fixed(&g_title_buf[i]);
        fbs.print("{d} {s} {s} {s}", .{ i, words[i % words.len], words[(i * 7) % words.len], words[(i * 3 + 1) % words.len] }) catch {};
        g_titles[i] = fbs.buffered();
        var fs = std.Io.Writer.fixed(&g_sub_buf[i]);
        fs.print("{s} {s} {s} {s} {s}", .{ words[(i * 5) % words.len], words[(i + 2) % words.len], words[(i * 11) % words.len], words[(i + 9) % words.len], words[(i * 13) % words.len] }) catch {};
        g_subs[i] = fs.buffered();
    }
}

fn rowRender(node: *ui.Node, index: usize, cx: *ui.Cx) void {
    const color: u24 = @intCast((index * 0x2f1d3b) & 0xffffff);
    _ = v.mountOwned(g_scope, cx, node, v.row(.{ .style = .{ .width = .{ .grow = .{} }, .height = .{ .px = 64 }, .padding = .{ .left = 8, .right = 8 }, .align_items = .center, .gap = 16 } }, .{
        v.box(.{ .style = .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .background = C.hex(color), .corner_radius = 8 } }, .{}),
        v.col(.{ .style = .{ .width = .{ .grow = .{} } } }, .{
            v.text(.{ .style = .{ .font_size = 15, .font_weight = 600, .line_height = 24.0 / 15.0, .color = C.hex(0x111111), .wrap = .word } }, g_titles[index]),
            v.text(.{ .style = .{ .font_size = 13, .font_weight = 400, .line_height = 22.0 / 13.0, .color = C.hex(0x333333), .wrap = .word } }, g_subs[index]),
        }),
        v.attrs(.{ .style = .{ .corner_radius = 6 } }, W.Tag(.{ .label = if (index % 3 == 0) "GPU" else if (index % 3 == 1) "Web" else "Native" })),
    })) catch @panic("row mount");
}

fn beforeRender(_: *ui.Node) void {
    const t = if (g_static) 0 else g_t;
    switch (g_scene) {
        .s4 => writeCards(t),
        .s1 => scrollList(t),
        .overlay => g_overlay_sibling.?.setBackground(C.rgba(@intCast(@as(u32, @intFromFloat(t * 120)) % 250), 80, 80, 255)),
        // The app's root hook only counts frames in S2; the stream advances in its timer.
        .s2 => {},
    }
}

/// Popover-like overlay: a z_index > 0 panel whose own before_render hook repositions it every
/// frame (`.dirty_marking` like an audited overlay hook, or a component `main` hook), holding
/// clipped rows (legacy overflow cache candidates); a sibling outside changes every frame.
var g_overlay: ?*ui.Node = null;
var g_overlay_sibling: ?*ui.Node = null;
var g_overlay_main = false;
fn overlayHook(node: *ui.Node) void {
    node.setTranslateX(@floatFromInt(@as(u32, @intFromFloat(g_t * 120)) % 3));
}
fn buildOverlay(scope: *ui.Scope, cx: *ui.Cx, root: *ui.Node) !void {
    const o = try v.mountOwned(scope, cx, root, v.box(.{ .style = .{ .position = .absolute, .z_index = 5, .inset = .{ .left = .{ .px = 40 }, .top = .{ .px = 40 } }, .width = .{ .px = 320 }, .height = .{ .px = 420 }, .background = C.hex(0xeeeeee), .direction = .column } }, .{}));
    for (0..6) |r| {
        const row = try v.mountOwned(scope, cx, o, v.box(.{ .style = .{ .width = .{ .px = 300 }, .height = .{ .px = 64 }, .overflow = .hidden, .corner_radius = 8, .background = C.hex(0xdddddd), .direction = .row } }, .{}));
        for (0..3) |i| _ = try v.mountOwned(scope, cx, row, v.box(.{ .style = cardStyleAt(@floatFromInt(i * 100), @floatFromInt(r)) }, .{}));
    }
    g_overlay_sibling = try v.mountOwned(scope, cx, root, v.box(.{ .style = .{ .position = .absolute, .inset = .{ .left = .{ .px = 600 }, .top = .{ .px = 40 } }, .width = .{ .px = 96 }, .height = .{ .px = 64 } } }, .{}));
    if (g_overlay_main) o.meta.per_frame.hooks.before_render.main = overlayHook else o.addBeforeRenderScoped(overlayHook, .dirty_marking);
    g_overlay = o;
}
fn cardStyleAt(x: f32, r: f32) ui.BoxStyle {
    _ = r;
    return .{ .position = .absolute, .inset = .{ .left = .{ .px = x }, .top = .{ .px = 4 } }, .width = .{ .px = 96 }, .height = .{ .px = 56 }, .corner_radius = 6, .background = C.WHITE, .shadow = .{ .blur = 6, .offset_y = 2, .color = C.rgba(0, 0, 0, 40) } };
}

const Acc = struct {
    n: u64 = 0,
    render_cpu: u64 = 0,
    br_cpu: u64 = 0,
    br_tick: u64 = 0,
    br_index: u64 = 0,
    retained: u64 = 0,
    boundary: u64 = 0,
    prebuild: u64 = 0,
    paint: u64 = 0,
    lowering: u64 = 0,
    sync: u64 = 0,
    hook_verify_us: u64 = 0,
    paint_rebuilds: u64 = 0,
    own_hits: u64 = 0,
    splices: u64 = 0,
    memo_replays: u64 = 0,
    memo_self: u64 = 0,
    memo_nodes: u64 = 0,
    paint_nodes: u64 = 0,
    retained_nodes: u64 = 0,
    items: u64 = 0,
    cache_hits: u64 = 0,
    verify_nodes: u64 = 0,
    verify_diffs: u64 = 0,
    verify_unverifiable: u64 = 0,
    verify_mismatch: u64 = 0,
    geom_hash: u64 = 0,
    samples: std.ArrayList(u64) = .empty,
};

fn run(a: std.mem.Allocator, io: std.Io, scene: Scene, scope_kind: ui.BeforeRenderScope, static: bool, acc: *Acc) !void {
    const cx = try ui.Cx.init(a, io);
    defer cx.deinit();
    g_cx = cx;
    g_static = static;
    g_scene = scene;
    cx.tokens = &ui.theme.light;
    cx.setViewport(list_width, list_height);
    const scope = try ui.Scope.init(a, null, cx.owner);
    defer scope.dispose();
    g_scope = scope;
    const root = try v.render(scope, cx, v.box(.{ .style = rootStyle }, .{}));
    cx.root = root;
    switch (scene) {
        .s4 => for (&g_cards, 0..) |*card, i| {
            card.* = try v.mountOwned(scope, cx, root, v.attrs(.{ .style = cardStyle(i) }, W.Card(.{ .width = 96, .height = 64, .padded = false })));
        },
        .overlay => try buildOverlay(scope, cx, root),
        .s2 => {
            try loadS2(std.heap.smp_allocator, io);
            try buildS2(scope, cx, root);
        },
        .s1 => {
            const list = try W.VirtualList(.{ .item_count = row_count, .item_height = 64, .width = list_width, .height = list_height }).mount(scope, cx, rowRender);
            g_list = list.state;
            try root.appendChild(cx.allocator, list.container);
        },
    }
    cx.layout();
    _ = cx.render();
    cx.layout();
    root.addBeforeRenderScoped(beforeRender, scope_kind);
    var frame: usize = 0;
    while (frame < warmup_frames + measured_frames) : (frame += 1) {
        g_t = @as(f64, @floatFromInt(frame)) / 120.0;
        cx.frame_time_ms = g_t * 1000.0;
        // S2: one frame per 25 ms timer tick, one token per tick (the app's 40 tokens/s); the
        // static variant never streams.
        if (scene == .s2) {
            cx.frame_time_ms = @as(f64, @floatFromInt(frame)) * 25.0;
            if (!static) streamTokens(frame + 1);
        }
        const items = cx.render();
        const p = cx.perf;
        cx.layout();
        if (frame >= warmup_frames) {
            acc.n += 1;
            acc.render_cpu += p.render_cpu_us;
            try acc.samples.append(std.heap.smp_allocator, p.render_cpu_us);
            acc.br_cpu += p.before_render_cpu_us;
            acc.br_tick += p.br_tick_us;
            acc.br_index += p.br_index_us;
            acc.retained += p.rn_retained_us;
            acc.boundary += p.rn_boundary_index_us;
            acc.prebuild += p.rn_prebuild_us;
            acc.paint += p.rn_paint_us;
            acc.lowering += p.phase_prebuild_us;
            acc.sync += p.phase_sync_us;
            acc.paint_rebuilds += p.rn_paint_rebuilds;
            acc.own_hits += p.own_payload_cache_hit_count;
            acc.splices += p.subtree_payload_splice_count;
            acc.memo_replays += p.rn_memo_replays;
            if (@hasField(@TypeOf(p), "rn_memo_self_translation_replays")) acc.memo_self += p.rn_memo_self_translation_replays;
            acc.memo_nodes += p.rn_memo_replay_nodes;
            acc.paint_nodes += p.rn_paint_nodes;
            acc.retained_nodes += p.rn_retained_nodes;
            acc.verify_mismatch += p.incremental_verify_mismatch_count;
            if (@hasField(@TypeOf(p), "hook_verify_nodes")) {
                acc.verify_nodes += p.hook_verify_nodes;
                acc.verify_diffs += p.hook_verify_diffs;
                acc.verify_unverifiable += p.hook_verify_unverifiable;
                acc.hook_verify_us += p.hook_verify_us;
            }
            acc.items += items.len;
            acc.cache_hits += p.render_cache_hit;
            var hh = std.hash.Wyhash.init(acc.geom_hash);
            for (cx.lowering.main_paint.items) |it| {
                hh.update(std.mem.asBytes(&it.geom));
                hh.update(std.mem.asBytes(&it.color));
                hh.update(std.mem.asBytes(&it.kind));
                hh.update(it.text_content);
            }
            acc.geom_hash = hh.final();
        }
    }
}

fn median(xs: []u64) f64 {
    std.mem.sort(u64, xs, {}, std.sort.asc(u64));
    if (xs.len == 0) return 0;
    return @floatFromInt(xs[xs.len / 2]);
}

fn pr(w: *std.Io.Writer, name: []const u8, x: *Acc) !void {
    const n: f64 = @floatFromInt(x.n);
    const f = struct {
        fn d(v_: u64, n_: f64) f64 {
            return @as(f64, @floatFromInt(v_)) / n_;
        }
    }.d;
    try w.print("{s}: render_cpu mean {d:.1} median {d:.0} | br_cpu {d:.1} (tick {d:.1} index {d:.1} hook_verify {d:.1}) | retained {d:.1} boundary {d:.1} prebuild {d:.1} paint {d:.1} | lowering {d:.1} sync {d:.1} us\n", .{
        name,             f(x.render_cpu, n), median(x.samples.items), f(x.br_cpu, n), f(x.br_tick, n), f(x.br_index, n), f(x.hook_verify_us, n), f(x.retained, n), f(x.boundary, n), f(x.prebuild, n), f(x.paint, n),
        f(x.lowering, n), f(x.sync, n),
    });
    try w.print("   geom_hash {x} verify_mismatch {d}\n", .{ x.geom_hash, x.verify_mismatch });
    try w.print("   render_cache_hit/frame {d:.1}\n", .{f(x.cache_hits, n)});
    try w.print("   counters/frame: paint_nodes {d:.0} rebuilds {d:.1} own_hits {d:.1} splices {d:.1} retained_nodes {d:.0} memo_replays {d:.1} (self-moved {d:.1}) memo_nodes {d:.0} items {d:.0} | hook_verify nodes {d:.0} diffs {d:.1} unverifiable {d:.1}\n", .{ f(x.paint_nodes, n), f(x.paint_rebuilds, n), f(x.own_hits, n), f(x.splices, n), f(x.retained_nodes, n), f(x.memo_replays, n), f(x.memo_self, n), f(x.memo_nodes, n), f(x.items, n), f(x.verify_nodes, n), f(x.verify_diffs, n), f(x.verify_unverifiable, n) });
}

const Variant = struct { name: []const u8, scene: Scene, scope: ui.BeforeRenderScope, static: bool };
const variants = [_]Variant{
    .{ .name = "S4 subtree(app)  ", .scene = .s4, .scope = .subtree, .static = false },
    .{ .name = "S4 dirty_marking ", .scene = .s4, .scope = .dirty_marking, .static = false },
    .{ .name = "S4 subtree static", .scene = .s4, .scope = .subtree, .static = true },
    .{ .name = "S4 dm static     ", .scene = .s4, .scope = .dirty_marking, .static = true },
    .{ .name = "S1 subtree(app)  ", .scene = .s1, .scope = .subtree, .static = false },
    .{ .name = "S1 subtree static", .scene = .s1, .scope = .subtree, .static = true },
    .{ .name = "Overlay dm hook  ", .scene = .overlay, .scope = .subtree, .static = false },
    .{ .name = "Overlay main hook", .scene = .overlay, .scope = .subtree, .static = false },
    .{ .name = "S2 stream(app)   ", .scene = .s2, .scope = .subtree, .static = false },
    .{ .name = "S2 static        ", .scene = .s2, .scope = .subtree, .static = true },
};

pub fn main(init: std.process.Init) !void {
    const a = std.heap.smp_allocator;
    const io = init.io;
    var out_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    synthRows();
    var accs: [variants.len]Acc = @splat(.{});
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const nruns: usize = if (args.len > 2) try std.fmt.parseInt(usize, args[2], 10) else 3;
    if (args.len > 1) {
        const k = try std.fmt.parseInt(usize, args[1], 10);
        g_overlay_main = k == 7;
        for (0..nruns) |_| try run(a, io, variants[k].scene, variants[k].scope, variants[k].static, &accs[k]);
        try pr(w, variants[k].name, &accs[k]);
        try w.flush();
        return;
    }
    for (0..rounds) |r| {
        for (0..variants.len) |k0| {
            const k = if (r % 2 == 0) k0 else variants.len - 1 - k0;
            try run(a, io, variants[k].scene, variants[k].scope, variants[k].static, &accs[k]);
        }
    }
    for (variants, &accs) |vv, *x| try pr(w, vv.name, x);
    try w.flush();
}
