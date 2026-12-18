//! Demo 4 (`labs/e2ee-unlock-flow.html` · 14U / M4WI5T):
//!
//! GPU-batched E2EE ASCII Sweep overlay pass inside Zenit's `cx_render` pipeline:
//!   - Bidirectional sweep: `unlock_ltr` (0 rad left→right) & `lock_rtl` (π rad right→left)
//!   - Exact 5×5 packed 25-bit glyph bitmaps from `ASCII_SWEEP_WGSL` (`sampleGlyph5x5`)
//!   - Content-locked mask: reads live `.text` / `.icon` bounds in `lowering.main_paint`
//!     so glowing ASCII glyphs materialize strictly over real text & icon pixels!
//!   - 2-row turbulence, 18Hz density flicker, 15Hz glyph churn, cubic ease-out
//!     (`duration = 1450ms`, `fadeOut = 260ms`), light (`#22c55e`) & dark (`#4ade80`) palette.
const std = @import("std");
const types = @import("types.zig");
const paint_table_mod = @import("paint_table.zig");

const Color = types.Color;
const ComputedRect = types.ComputedRect;

pub const Direction = enum {
    unlock_ltr,
    lock_rtl,
};

const GLYPHS_5X5 = [10]u32{
    0,      128,     131200,   14336,    459200,
    469440, 4357252, 18157905, 11512810, 15724526,
};

pub const AsciiSweep = struct {
    active: bool = false,
    direction: Direction = .unlock_ltr,
    bounds: ComputedRect = .{ .x = 0, .y = 0, .w = 0, .h = 0 },
    is_dark: bool = false,
    start_time_ms: f64 = 0,
    duration_ms: f64 = 1450.0,
    fade_out_ms: f64 = 260.0,

    pub fn trigger(self: *AsciiSweep, bounds: ComputedRect, direction: Direction, is_dark: bool, now_ms: f64) void {
        if (bounds.w <= 4 or bounds.h <= 4) return;
        self.active = true;
        self.bounds = bounds;
        self.direction = direction;
        self.is_dark = is_dark;
        self.start_time_ms = now_ms;
    }

    pub fn cancel(self: *AsciiSweep) void {
        self.active = false;
    }

    pub fn isActive(self: *const AsciiSweep) bool {
        return self.active;
    }

    /// Emit GPU-batched 5×5 ASCII sweep rects into `cx.lowering.main_paint`.
    /// Returns `true` while the sweep is still animating (caller sets `cx.needs_redraw = true`).
    pub fn renderOverlay(self: *AsciiSweep, cx: anytype, now_ms: f64) bool {
        if (!self.active) return false;
        const elapsed = @max(@as(f64, 0.0), now_ms - self.start_time_ms);
        const total = self.duration_ms + self.fade_out_ms;
        if (elapsed >= total) {
            self.active = false;
            return false;
        }

        const raw_p: f32 = @floatCast(std.math.clamp(elapsed / self.duration_ms, 0.0, 1.0));
        const inv = 1.0 - raw_p;
        const prog: f32 = 1.0 - inv * inv * inv; // cubic ease-out
        const vis: f32 = if (elapsed <= self.duration_ms)
            1.0
        else
            @floatCast(1.0 - std.math.clamp((elapsed - self.duration_ms) / self.fade_out_ms, 0.0, 1.0));
        const t_s: f32 = @floatCast(elapsed * 0.001);

        const b = self.bounds;
        const band: f32 = 0.28;
        const softness: f32 = 0.45;
        const trail: f32 = 0.75;
        const turb: f32 = 0.50;
        const travel: f32 = 1.0 + band * (1.0 + trail) + turb * band;
        const head: f32 = prog * travel;
        const feather: f32 = @max(softness * band, 0.005);

        const cell_px: f32 = 7.0; // exact 5x5 + 1px spacing = 7pt cell pitch matching ASCII_SWEEP_WGSL
        const dot_px: f32 = 1.0;
        const pad_px: f32 = 1.0;

        // Snapshot existing paint item count so we inspect real text/icon content rects
        // without iterating our own newly appended overlay rects.
        const item_count = cx.lowering.main_paint.items.len;
        const ink_r: f32 = if (self.is_dark) 74.0 else 22.0;
        const ink_g: f32 = if (self.is_dark) 222.0 else 163.0;
        const ink_b: f32 = if (self.is_dark) 128.0 else 74.0;
        const bg_col: paint_table_mod.RGBA = if (self.is_dark)
            .{ .r = 24, .g = 24, .b = 27, .a = 120 }
        else
            .{ .r = 255, .g = 255, .b = 255, .a = 110 };

        // Subtle sweeping phosphor beam aura along the frontier
        const frontier_u = if (self.direction == .unlock_ltr)
            std.math.clamp(head - band * 0.5, 0.0, 1.0)
        else
            std.math.clamp(1.0 - (head - band * 0.5), 0.0, 1.0);
        const beam_w = b.w * band * 0.45;
        const beam_x = std.math.clamp(b.x + b.w * frontier_u - beam_w * 0.5, b.x, b.x + b.w);
        const beam_end = @min(b.x + b.w, beam_x + beam_w);
        if (beam_end > beam_x + 1.0) {
            const aura_a: u8 = @intFromFloat(@round((if (self.is_dark) @as(f32, 22.0) else @as(f32, 16.0)) * vis));
            appendSweepRect(cx, beam_x, b.y, beam_end - beam_x, b.h, .{
                .r = @intFromFloat(ink_r),
                .g = @intFromFloat(ink_g),
                .b = @intFromFloat(ink_b),
                .a = aura_a,
            });
        }

        // Emit 5x5 ASCII glyphs strictly over real text & icon content items inside the active band!
        var emitted_dots: usize = 0;
        const max_dots: usize = 6500;
        var idx: usize = 0;
        while (idx < item_count and emitted_dots < max_dots) : (idx += 1) {
            const item = cx.lowering.main_paint.items[idx];
            if (item.kind != .text and item.kind != .image and item.kind != .path) continue;
            const lb = item.local_bounds;
            const ix0 = @max(b.x, lb.min_x);
            const iy0 = @max(b.y, lb.min_y);
            const ix1 = @min(b.x + b.w, lb.max_x);
            const iy1 = @min(b.y + b.h, lb.max_y);
            if (ix1 <= ix0 + 1.0 or iy1 <= iy0 + 1.0) continue;

            const c0: i32 = @intFromFloat(@floor((ix0 - b.x) / cell_px));
            const c1: i32 = @intFromFloat(@floor((ix1 - b.x) / cell_px));
            const r0: i32 = @intFromFloat(@floor((iy0 - b.y) / cell_px));
            const r1: i32 = @intFromFloat(@floor((iy1 - b.y) / cell_px));

            var ry: i32 = r0;
            while (ry <= r1 and emitted_dots < max_dots) : (ry += 1) {
                const row_f: f32 = @floatFromInt(ry);
                const row_seed = hash11(@floor(row_f * 0.5) * 19.19 + 3.7);
                const cy = b.y + row_f * cell_px;

                var cx_i: i32 = c0;
                while (cx_i <= c1 and emitted_dots < max_dots) : (cx_i += 1) {
                    const col_f: f32 = @floatFromInt(cx_i);
                    const cell_x = b.x + col_f * cell_px;
                    const u_x = std.math.clamp(((col_f + 0.5) * cell_px) / @max(@as(f32, 1.0), b.w), 0.0, 1.0);
                    const base_axis = if (self.direction == .unlock_ltr) u_x else (1.0 - u_x);

                    const cell_seed = hash21(col_f, row_f);
                    const axis = base_axis + (row_seed * 0.8 + cell_seed * 0.4 - 0.6) * turb * band;
                    const behind = head - axis;
                    if (behind <= 0.0 or behind >= band + trail * band) continue;

                    const enter = smoothstep(0.0, feather, behind);
                    const leave = 1.0 - smoothstep(band, band + trail * band, behind);
                    const ascii_mask = enter * leave * vis;
                    if (ascii_mask < 0.08) continue;

                    // 18Hz density flicker & 15Hz glyph churn
                    const flick = hash21(col_f + @floor(t_s * 18.0) * 1.31, row_f);
                    if (flick + 0.1625 < 0.10) continue;
                    const churn = (hash21(col_f, row_f + @floor(t_s * 15.0) * 2.17) - 0.5) * 0.45;
                    const g_norm = std.math.clamp(0.45 + cell_seed * 0.45 + churn, 0.0, 0.999);
                    const g_idx: usize = @min(@as(usize, 9), @max(@as(usize, 1), @as(usize, @intFromFloat(@floor(g_norm * 9.0) + 1.0))));
                    const bits = GLYPHS_5X5[g_idx];

                    // Soft scrim over underlying ink inside active sweep band
                    var scrim = bg_col;
                    scrim.a = @intFromFloat(@round(175.0 * ascii_mask));
                    appendSweepRect(cx, cell_x, cy, cell_px, cell_px, scrim);

                    // 12Hz subtle horizontal slice displacement
                    const slice_idx = @floor(row_f / 1.6);
                    const slice_n = hash11(slice_idx * 13.37 + @floor(t_s * 12.0) * 7.13) * 2.0 - 1.0;
                    const dx = slice_n * 3.5 * ascii_mask;

                    const bright = 0.74 + 0.26 * cell_seed;
                    const dot_col: paint_table_mod.RGBA = .{
                        .r = @intFromFloat(std.math.clamp(ink_r * bright, 0.0, 255.0)),
                        .g = @intFromFloat(std.math.clamp(ink_g * bright, 0.0, 255.0)),
                        .b = @intFromFloat(std.math.clamp(ink_b * bright, 0.0, 255.0)),
                        .a = @intFromFloat(@round(std.math.clamp(245.0 * ascii_mask, 0.0, 255.0))),
                    };

                    var gy: u5 = 0;
                    while (gy < 5) : (gy += 1) {
                        var gx: u5 = 0;
                        while (gx < 5) : (gx += 1) {
                            const bit_idx: u5 = (4 - gx) + 5 * gy;
                            if (((bits >> bit_idx) & 1) == 1) {
                                const px = cell_x + pad_px + @as(f32, @floatFromInt(gx)) * dot_px + dx;
                                const py = cy + pad_px + @as(f32, @floatFromInt(gy)) * dot_px;
                                appendSweepRect(cx, px, py, dot_px, dot_px, dot_col);
                                emitted_dots += 1;
                                if (emitted_dots >= max_dots) break;
                            }
                        }
                        if (emitted_dots >= max_dots) break;
                    }
                }
            }
        }
        return true;
    }
};

fn appendSweepRect(cx: anytype, x: f32, y: f32, w: f32, h: f32, color: paint_table_mod.RGBA) void {
    if (w <= 0 or h <= 0 or color.a == 0) return;
    _ = cx.lowering.main_paint.append(cx.allocator, .{
        .kind = .rect,
        .local_bounds = .{ .min_x = x, .min_y = y, .max_x = x + w, .max_y = y + h },
        .geom = .{ .x = x, .y = y, .w = w, .h = h },
        .color = color,
    }) catch {};
}

fn fract(v: f32) f32 {
    return v - @floor(v);
}

fn hash11(p: f32) f32 {
    var q = fract(p * 0.1031);
    q *= q + 33.33;
    q *= q + q;
    return fract(q);
}

fn hash21(px: f32, py: f32) f32 {
    var qx = fract(px * 123.34);
    var qy = fract(py * 456.21);
    const d = qx * (qx + 45.32) + qy * (qy + 45.32);
    qx += d;
    qy += d;
    return fract(qx * qy);
}

fn smoothstep(edge0: f32, edge1: f32, x: f32) f32 {
    const t = std.math.clamp((x - edge0) / @max(@as(f32, 0.0001), edge1 - edge0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}
