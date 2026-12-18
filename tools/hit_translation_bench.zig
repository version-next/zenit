//! Headless S4 hit-index micro benchmark (no GPU, no window): 500 `v.attrs(W.Card)` cards on one
//! root, every frame each card's translate is rewritten through setStyleInline exactly like
//! gpu-ui-bench apps/zenit/v4 S4. Measures the index update of that frame, new path
//! (translate-only moves committed in place) against the old one (Cx.setHitTranslationPathForTest
//! false: every card interaction-dirty, 64 partial roots overflow, full rebuild), in alternating
//! rounds, and checks the rebuild counters of each.
//!
//!   index:   frame-end commit alone (Cx.layout after the writes; no layout is dirty, so this is
//!            the interaction index update), ns per frame.
//!   br:      the app's frame shape (writes in the root before-render hook, Cx.render + Cx.layout),
//!            perf.br_index_us / br_tick_us of each frame.
//!
//! zig build hit-translation-bench -Doptimize=ReleaseFast && zig-out/bin/hit-translation-bench
const std = @import("std");
const ui = @import("ui");
const v = ui.view;
const W = ui.widgets;
const C = ui.Color;

const card_count = 500;
const warmup_frames = 40;
const measured_frames = 400;
const rounds = 5;

var g_cards: [card_count]*ui.Node = undefined;
var g_cx: *ui.Cx = undefined;
var g_t: f64 = 0;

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
fn writeFrame(t: f64) void {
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

fn beforeRender(_: *ui.Node) void {
    writeFrame(g_t);
}

const Counters = struct {
    full: u64,
    partial: u64,
    built: u64,
    moves: u64,
    refits: u64,
    fallbacks: u64,

    fn read(cx: *ui.Cx) Counters {
        return .{
            .full = cx.input_perf.in_hit_full_rebuilds,
            .partial = cx.input_perf.in_hit_partial_rebuilds,
            .built = cx.interaction_index.stat_build_nodes,
            .moves = cx.interaction_index.stat_translation_moves,
            .refits = cx.interaction_index.stat_translation_refits,
            .fallbacks = cx.interaction_index.stat_translation_fallbacks,
        };
    }

    fn since(now: Counters, then: Counters) Counters {
        return .{ .full = now.full - then.full, .partial = now.partial - then.partial, .built = now.built -% then.built, .moves = now.moves -% then.moves, .refits = now.refits -% then.refits, .fallbacks = now.fallbacks -% then.fallbacks };
    }
};

const Result = struct {
    index_ns_p50: u64,
    index_ns_mean: u64,
    br_index_us_mean: f64,
    br_tick_us_mean: f64,
    index_counters: Counters,
    br_counters: Counters,
};

fn median(samples: []u64) u64 {
    std.mem.sort(u64, samples, {}, std.sort.asc(u64));
    return samples[samples.len / 2];
}

fn runOnce(a: std.mem.Allocator, io: std.Io, new_path: bool, with_hook: bool, samples: []u64, out: *Result) !void {
    ui.Cx.setHitTranslationPathForTest(new_path);
    defer ui.Cx.setHitTranslationPathForTest(true);
    const cx = try ui.Cx.init(a, io);
    defer cx.deinit();
    g_cx = cx;
    cx.tokens = &ui.theme.light;
    cx.setViewport(1280, 720);
    const scope = try ui.Scope.init(a, null, cx.owner);
    defer scope.dispose();
    const root = try v.render(scope, cx, v.box(.{ .style = rootStyle }, .{}));
    cx.root = root;
    for (&g_cards, 0..) |*card, i| {
        card.* = try v.mountOwned(scope, cx, root, v.attrs(.{ .style = cardStyle(i) }, W.Card(.{ .width = 96, .height = 64, .padded = false })));
    }
    cx.layout();
    _ = cx.render();
    cx.layout();

    if (!with_hook) {
        var frame: usize = 0;
        var before: Counters = undefined;
        var sum: u64 = 0;
        while (frame < warmup_frames + measured_frames) : (frame += 1) {
            if (frame == warmup_frames) before = Counters.read(cx);
            writeFrame(@as(f64, @floatFromInt(frame)) / 120.0);
            const t0 = std.Io.Clock.awake.now(io).nanoseconds;
            cx.layout();
            const dt: u64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds - t0);
            if (frame >= warmup_frames) {
                samples[frame - warmup_frames] = dt;
                sum += dt;
            }
        }
        out.index_counters = Counters.since(Counters.read(cx), before);
        out.index_ns_mean = sum / measured_frames;
        out.index_ns_p50 = median(samples);
        return;
    }

    root.addBeforeRender(beforeRender);
    var frame: usize = 0;
    var before: Counters = undefined;
    var index_us: u64 = 0;
    var tick_us: u64 = 0;
    while (frame < warmup_frames + measured_frames) : (frame += 1) {
        if (frame == warmup_frames) before = Counters.read(cx);
        g_t = @as(f64, @floatFromInt(frame)) / 120.0;
        cx.frame_time_ms = g_t * 1000.0;
        _ = cx.render();
        if (frame >= warmup_frames) {
            index_us += cx.perf.br_index_us;
            tick_us += cx.perf.br_tick_us;
        }
        cx.layout();
    }
    out.br_counters = Counters.since(Counters.read(cx), before);
    out.br_index_us_mean = @as(f64, @floatFromInt(index_us)) / measured_frames;
    out.br_tick_us_mean = @as(f64, @floatFromInt(tick_us)) / measured_frames;
}

pub fn main(init: std.process.Init) !void {
    const a = std.heap.smp_allocator;
    const io = init.io;
    var samples: [measured_frames]u64 = undefined;
    var new_p50: [rounds]u64 = undefined;
    var old_p50: [rounds]u64 = undefined;
    var new_br: [rounds]f64 = undefined;
    var old_br: [rounds]f64 = undefined;
    var new_res: Result = undefined;
    var old_res: Result = undefined;
    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    for (0..rounds) |r| {
        // Alternate the order each round (AB / BA).
        const order = if (r % 2 == 0) [_]bool{ true, false } else [_]bool{ false, true };
        for (order) |new_path| {
            const res = if (new_path) &new_res else &old_res;
            try runOnce(a, io, new_path, false, &samples, res);
            try runOnce(a, io, new_path, true, &samples, res);
            if (new_path) {
                new_p50[r] = res.index_ns_p50;
                new_br[r] = res.br_index_us_mean;
            } else {
                old_p50[r] = res.index_ns_p50;
                old_br[r] = res.br_index_us_mean;
            }
            try w.print("round {d} {s}: index p50 {d} ns mean {d} ns | br_index {d:.1} us br_tick {d:.1} us | index-mode full={d} partial={d} built={d} moves={d} refits={d} fallbacks={d} | br-mode full={d} partial={d} built={d} moves={d}\n", .{
                r,                         if (new_path) "new" else "old",
                res.index_ns_p50,          res.index_ns_mean,
                res.br_index_us_mean,      res.br_tick_us_mean,
                res.index_counters.full,   res.index_counters.partial,
                res.index_counters.built,  res.index_counters.moves,
                res.index_counters.refits, res.index_counters.fallbacks,
                res.br_counters.full,      res.br_counters.partial,
                res.br_counters.built,     res.br_counters.moves,
            });
            try w.flush();
            // The new path never rebuilds; the old one rebuilds the whole index every frame.
            if (new_path) {
                if (res.index_counters.full != 0 or res.index_counters.partial != 0 or res.index_counters.built != 0 or res.index_counters.fallbacks != 0) return error.NewPathRebuilt;
                if (res.br_counters.full != 0 or res.br_counters.partial != 0 or res.br_counters.built != 0) return error.NewPathRebuilt;
                if (res.index_counters.moves < measured_frames * card_count) return error.NewPathMissedMoves;
            } else {
                if (res.index_counters.full != measured_frames or res.br_counters.full != measured_frames) return error.OldPathDidNotRebuild;
            }
        }
    }
    const np = median(&new_p50);
    const op = median(&old_p50);
    std.mem.sort(f64, &new_br, {}, std.sort.asc(f64));
    std.mem.sort(f64, &old_br, {}, std.sort.asc(f64));
    try w.print("median over {d} rounds: index old {d} ns -> new {d} ns ({d:.1}%) | br_index old {d:.1} us -> new {d:.1} us\n", .{
        rounds,                                                                op,                 np,
        (@as(f64, @floatFromInt(np)) / @as(f64, @floatFromInt(op)) - 1) * 100, old_br[rounds / 2], new_br[rounds / 2],
    });
    try w.flush();
}
