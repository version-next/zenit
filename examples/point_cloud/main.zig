//! 火山灰扩散 + 航空告警：zenit 自定义 GPU 图层（PointLayer）演示。
//!
//! Scenario: Eyjafjallajökull (Iceland, 2010) erupts; a simulated Lagrangian
//! dispersion model ("device" thread + workers) streams 100k-1.5M ash particles
//! per frame at 10-30 Hz, while a second feed streams ~9000 aircraft
//! positions (ADS-B style). Flights entering ash above a density threshold are
//! flagged. The globe morphs into a Murdoch III conic map on the GPU.
//!
//! Data path: device threads write 16-byte records straight into mapped GPU
//! slot buffers (PointStream); the UI thread only swaps slot indices and sets
//! uniforms. Point data never touches the node tree or display list.
const std = @import("std");
const builtin = @import("builtin");
const ui = @import("ui");
const zapp = @import("zenit_app");
const App = zapp.App;
const gl = zapp.gpu_layer;
const mat4 = gl.mat4;
const geo = @import("geo.zig");
const globe = @import("globe.zig");
const sim = @import("sim.zig");
const geodata = @import("geodata.zig");
const metrics = @import("metrics.zig");
const S = @import("styles.zig");

const v = ui.view;
const W = ui.widgets;

const Options = struct {
    particles: u32 = 500_000,
    hz: f32 = 20,
    flights: u32 = 6000,
    workers: u32 = 3,
    bench_s: ?u32 = null,
    spin: bool = false,
    map: bool = false,
    /// Simulated days to fast-forward at startup.
    warmup_days: f32 = 2.5,
    shot: ?[]const u8 = null,
    shot_after_s: f32 = 6,
    /// e2e: magenta layer + green probe above it; two captures (sidebar shown /
    /// hidden -> viewport resized) and a geometry line for the pixel checker.
    selftest: ?[]const u8 = null,
    half_res: bool = false,
    /// Linux: accept a software GPU, require the validation layers.
    allow_software: bool = false,
    validation: bool = false,
    window_w: u16 = 1480,
    window_h: u16 = 900,
};

const StatText = struct {
    sig: *ui.Signal([]const u8),
    fn set(self: StatText, comptime f: []const u8, args: anytype) void {
        var buf: [96]u8 = undefined;
        const s = std.fmt.bufPrint(&buf, f, args) catch return;
        self.sig.set(s);
    }
};

const stat_names = [_][]const u8{
    "火山灰粒子 / 帧",
    "航班",
    "穿越火山灰告警",
    "模拟时间",
    "设备帧率（火山灰）",
    "被覆盖 / 丢弃帧",
    "视口渲染帧率",
    "设备线程每帧耗时",
    "主线程每帧 CPU",
    "图层编码耗时",
    "GPU 每帧耗时",
    "进程 CPU",
    "内存（物理占用）",
    "GPU 点缓冲 / 渲染目标",
};

const Stat = enum(u8) { particles, flights, alerts, sim_time, device_fps, dropped, render_fps, device_tick, cpu_frame, layer_encode, gpu_frame, cpu, memory, gpu_mem };

const Demo = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    app: *App,
    opts: Options,

    layer: *gl.PointLayer = undefined,
    materials: globe.Materials = undefined,
    static: geodata.Static = undefined,
    grid: *sim.SharedGrid = undefined,
    sims: Sims = undefined,
    /// `start` completed: everything above exists.
    started: bool = false,

    d_globe: gl.DrawId = 0,
    d_grat: gl.DrawId = 0,
    d_coast: gl.DrawId = 0,
    d_ash: gl.DrawId = 0,
    d_air: gl.DrawId = 0,
    d_markers: gl.DrawId = 0,

    // Camera.
    center_lon: f32 = -8,
    center_lat: f32 = 54,
    dist: f32 = 3.0,
    morph: f32 = 0,
    morph_target: f32 = 0,
    spin: bool = false,
    render_scale: f32 = 1,
    /// Camera reset animation target (null = idle).
    reset_to: ?[3]f32 = null,
    static_stride: u32 = 0,
    dragging: bool = false,
    last_x: f32 = 0,
    last_y: f32 = 0,
    anim_timer: ?u64 = null,

    // UI state.
    viewport_ref: *v.Ref(*ui.Node) = undefined,
    frame_ref: *v.Ref(*ui.Node) = undefined,
    pause_label: *ui.Signal([]const u8) = undefined,
    stats: [stat_names.len]StatText = undefined,
    alert_rows: [sim.max_alerts]StatText = undefined,
    paused: bool = false,
    probe_visible: *ui.Signal(bool) = undefined,
    caption: *ui.Signal([]const u8) = undefined,
    caption_visible: *ui.Signal(bool) = undefined,
    sidebar_visible: *ui.Signal(bool) = undefined,
    selftest_phase: u8 = 0,

    // Metrics sampling.
    sample_t_ns: i128 = 0,
    sample_cpu_us: u64 = 0,
    sample_renders: u64 = 0,
    sample_ticks: u64 = 0,
    started_ns: i128 = 0,
    bench_acc: BenchAcc = .{},

    const BenchAcc = struct {
        phase: enum { warmup, active, idle } = .warmup,
        phase_start: i128 = 0,
        ready_count: u32 = 0,
        samples: u32 = 0,
        render_fps: f64 = 0,
        device_fps: f64 = 0,
        cpu_pct: f64 = 0,
        cpu_frame_us: f64 = 0,
        gpu_us: f64 = 0,
        layer_gpu_us: f64 = 0,
        tick_us: f64 = 0,
        footprint_max: u64 = 0,
        rss_max: u64 = 0,
        stream0: gl.slot_ring.Stats = .{},
        stream1: gl.slot_ring.Stats = .{},
        idle_samples: u32 = 0,
        idle_cpu_pct: f64 = 0,
        idle_render_fps: f64 = 0,
    };

    /// Windows reads its presented frame back through the harness only.
    fn capture(self: *Demo, path: []const u8) bool {
        if (comptime !@hasDecl(App, "capturePresentedToPng")) return false;
        return self.app.capturePresentedToPng(path);
    }

    fn now(self: *Demo) i128 {
        return std.Io.Clock.awake.now(self.io).nanoseconds;
    }

    fn start(self: *Demo) !void {
        const renderer = self.app.appRenderer() orelse return error.GpuLayerUnsupportedBackend;
        self.static = try geodata.build(self.allocator, renderer.device);
        errdefer self.static.destroy();
        self.grid = try self.allocator.create(sim.SharedGrid);
        errdefer self.allocator.destroy(self.grid);
        self.grid.* = .{};
        self.sims = try self.startSims(renderer.device, self.opts.particles);
        errdefer {
            self.sims.stop();
            self.sims.destroyStreams();
        }
        // Last, so that it lets go of the streams first when the rest fails.
        self.layer = try gl.PointLayer.create(self.app);
        errdefer self.layer.destroy();
        self.materials = try globe.Materials.add(self.layer);

        const m = self.materials;
        self.d_globe = try self.layer.addMaterialDraw(m.backdrop, null, .{ .blend = .alpha_depth, .visible = self.opts.selftest == null });
        self.d_grat = try self.layer.addMaterialDraw(m.points, self.static.graticule, .{ .size_px = 1, .color = .{ 0.35, 0.5, 0.75, 1 }, .alpha = 0.35, .blend = .alpha });
        self.d_coast = try self.layer.addMaterialDraw(m.points, self.static.coast, .{ .size_px = 1.6, .color = .{ 0.72, 0.86, 0.95, 1 } });
        self.d_ash = try self.layer.addMaterialDraw(m.round, self.sims.ash_stream, ashStyle(globe.ash, 2, 1, self.opts.particles));
        self.d_air = try self.layer.addMaterialDraw(m.arrows, self.sims.air_stream, .{ .size_px = 3.2, .color = .{ 0.92, 0.95, 1.0, 0.85 }, .highlight = .{ 1.0, 0.18, 0.25, 1 } });
        self.d_markers = try self.layer.addMaterialDraw(m.round, self.static.markers, .{ .size_px = 5, .color = .{ 0.4, 0.95, 0.6, 1 }, .highlight = .{ 1, 0.3, 0.1, 1 } });
        self.spin = self.opts.spin;
        if (self.opts.half_res) self.render_scale = 0.5;
        if (self.opts.map) {
            self.morph = 1;
            self.morph_target = 1;
        }
        self.updateView();
        self.started_ns = self.now();
        self.sample_t_ns = self.started_ns;
        self.sample_cpu_us = metrics.cpuTimeUs();
        self.started = true;
    }

    /// The simulated devices and the streams they write.
    const Sims = struct {
        ash_stream: *gl.PointStream,
        air_stream: *gl.PointStream,
        ash: *sim.AshSim,
        air: *sim.AirSim,

        fn stop(s: Sims) void {
            s.air.destroy();
            s.ash.destroy();
        }
        /// Once stopped, and drawn by no layer.
        fn destroyStreams(s: Sims) void {
            s.ash_stream.destroy();
            s.air_stream.destroy();
        }
    };

    fn startSims(self: *const Demo, device: anytype, particles: u32) !Sims {
        const ash_stream = try gl.PointStream.create(self.allocator, device, .{ .max_points = particles, .slots = 3, .label = "Demo.Ash" });
        errdefer ash_stream.destroy();
        const air_stream = try gl.PointStream.create(self.allocator, device, .{ .max_points = self.opts.flights, .label = "Demo.Air" });
        errdefer air_stream.destroy();
        const ash = try sim.AshSim.create(self.allocator, self.io, .{ .particles = particles, .hz = self.opts.hz, .workers = self.opts.workers, .warmup_s = self.opts.warmup_days * 86_400 }, ash_stream, self.grid);
        errdefer ash.destroy();
        const air = try sim.AirSim.create(self.allocator, self.io, .{ .flights = self.opts.flights }, air_stream, self.grid, ash);
        errdefer air.destroy();
        ash.paused.store(self.paused, .monotonic);
        try ash.start();
        try air.start();
        return .{ .ash_stream = ash_stream, .air_stream = air_stream, .ash = ash, .air = air };
    }

    fn setParticles(self: *Demo, n: u32) void {
        if (n == self.sims.ash.cfg.particles) return;
        const old = self.sims;
        self.sims = self.startSims(self.layer.device, n) catch |err| {
            std.log.err("restart failed: {s}", .{@errorName(err)});
            return; // the old tier keeps running
        };
        old.stop();
        self.sample_ticks = 0;
        for ([_]gl.DrawId{ self.d_ash, self.d_air }, [_]*gl.PointStream{ self.sims.ash_stream, self.sims.air_stream }) |draw, stream|
            self.layer.replaceStream(draw, stream) catch unreachable; // fresh streams
        var st = self.layer.drawStyle(self.d_ash);
        st.alpha = ashAlpha(st.color_mode, n, st.stride);
        self.layer.setStyle(self.d_ash, st);
        old.destroyStreams();
    }

    fn deinit(self: *Demo) void {
        if (!self.started) return;
        if (self.anim_timer) |id| self.app.cx.clearTimer(id);
        self.sims.stop();
        self.layer.destroy();
        self.sims.destroyStreams();
        self.static.destroy();
        self.allocator.destroy(self.grid);
    }

    // ---------------------------------------------------------------- view --

    fn updateView(self: *Demo) void {
        const node = self.viewport_ref.get();
        var aspect: f32 = 1.6;
        if (node) |n| {
            const r = n.rectFromWorldOrFallback();
            if (r.h > 1) aspect = r.w / r.h;
            if (r.h > 1) self.updateStaticLod(r.h * self.app.scale);
        }
        const t = self.morph * self.morph * (3 - 2 * self.morph); // smoothstep
        const deg = std.math.pi / 180.0;
        const murdoch = geo.Murdoch.init(40, 65, 52, -10);
        self.layer.setUniforms(std.mem.asBytes(&globe.uniforms(.{
            .center_lon = self.center_lon,
            .center_lat = self.center_lat,
            .distance = self.dist,
            .morph = t,
            .murdoch = murdoch,
            .alt_exaggeration = 40,
        }))) catch unreachable; // fixed size
        self.layer.setView(.{
            .view_proj = mat4.mul(mat4.perspective(35 * deg, aspect, 0.02, 20), mat4.translation(0, 0, -self.dist)),
            .aspect = aspect,
            .render_scale = self.render_scale,
            .clear_color = if (self.opts.selftest != null) .{ 1, 0, 1, 1 } else mix4(.{ 0.015, 0.02, 0.045, 1 }, .{ 0.04, 0.09, 0.16, 1 }, t),
        });
        if (self.opts.selftest != null) {
            for ([_]gl.DrawId{ self.d_grat, self.d_coast, self.d_ash, self.d_air, self.d_markers }) |id| {
                var st = self.layer.drawStyle(id);
                st.visible = false;
                self.layer.setStyle(id, st);
            }
        }
    }

    /// Static geography LOD: coastline/graticule records are ~4 km apart; when a
    /// degree covers only a few pixels most of them overlap, so draw every Nth.
    fn updateStaticLod(self: *Demo, view_h_px: f32) void {
        const deg_span = (self.dist - 1.0) * 2.0 * @tan(17.5 * std.math.pi / 180.0) * (180.0 / std.math.pi);
        const px_per_deg = view_h_px / @max(1e-3, deg_span);
        const stride: u32 = if (px_per_deg > 40) 1 else if (px_per_deg > 20) 2 else if (px_per_deg > 10) 4 else 8;
        if (stride == self.static_stride or self.opts.selftest != null) return;
        self.static_stride = stride;
        for ([_]gl.DrawId{ self.d_coast, self.d_grat }) |id| {
            var st = self.layer.drawStyle(id);
            st.stride = stride;
            self.layer.setStyle(id, st);
        }
    }

    fn mix4(a: [4]f32, b: [4]f32, t: f32) [4]f32 {
        return .{ a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t };
    }

    fn animating(self: *const Demo) bool {
        return self.spin or self.morph != self.morph_target or self.reset_to != null;
    }

    const home = [3]f32{ -8, 54, 3.0 }; // lon, lat, distance

    fn resetView(self: *Demo) void {
        self.reset_to = home;
        self.ensureAnim();
    }

    fn ensureAnim(self: *Demo) void {
        if (self.anim_timer != null or !self.animating()) return;
        self.anim_timer = self.app.cx.setTimer(16 * std.time.ns_per_ms, animTick, self) catch null;
    }

    fn animTick(ctx: ?*anyopaque) void {
        const self: *Demo = @ptrCast(@alignCast(ctx.?));
        self.anim_timer = null;
        if (self.morph < self.morph_target) self.morph = @min(self.morph_target, self.morph + 0.035);
        if (self.morph > self.morph_target) self.morph = @max(self.morph_target, self.morph - 0.035);
        if (self.spin) self.center_lon = wrapLon(self.center_lon + 0.12);
        if (self.reset_to) |r| {
            // Exponential ease toward home (~0.4 s), shortest way around in longitude.
            var dl = r[0] - self.center_lon;
            if (dl > 180) dl -= 360;
            if (dl < -180) dl += 360;
            const k: f32 = 0.16;
            self.center_lon = wrapLon(self.center_lon + dl * k);
            self.center_lat += (r[1] - self.center_lat) * k;
            self.dist += (r[2] - self.dist) * k;
            if (@abs(dl) < 0.05 and @abs(r[1] - self.center_lat) < 0.05 and @abs(r[2] - self.dist) < 0.002) {
                self.center_lon = r[0];
                self.center_lat = r[1];
                self.dist = r[2];
                self.reset_to = null;
            }
        }
        self.updateView();
        self.ensureAnim();
    }

    fn wrapLon(l: f32) f32 {
        return if (l > 180) l - 360 else if (l < -180) l + 360 else l;
    }

    // -------------------------------------------------------------- events --

    fn onDown(self: *Demo, e: v.Pointer) void {
        self.reset_to = null;
        self.dragging = true;
        self.last_x = e.x;
        self.last_y = e.y;
        e.consume();
    }

    fn onMove(self: *Demo, e: v.Pointer) void {
        if (!self.dragging) return;
        const dx = e.x - self.last_x;
        const dy = e.y - self.last_y;
        self.last_x = e.x;
        self.last_y = e.y;
        const node = self.viewport_ref.get() orelse return;
        const h = @max(1, node.rectFromWorldOrFallback().h);
        // Degrees of arc per logical pixel at the current zoom.
        const k = (self.dist - 1.0) * 2.0 * @tan(17.5 * std.math.pi / 180.0) / h * (180.0 / std.math.pi);
        self.center_lon = wrapLon(self.center_lon - dx * k / @max(0.2, @cos(self.center_lat * std.math.pi / 180.0) * (1 - self.morph) + self.morph));
        self.center_lat = std.math.clamp(self.center_lat + dy * k, -85, 85);
        self.updateView();
        e.consume();
    }

    fn onUp(self: *Demo, e: v.Pointer) void {
        self.dragging = false;
        e.consume();
    }

    fn onScroll(self: *Demo, e: v.Scroll) void {
        self.reset_to = null;
        self.dist = std.math.clamp(1.0 + (self.dist - 1.0) * @exp(e.dy * 0.004), 1.08, 8);
        self.updateView();
        e.consume();
    }

    fn togglePause(self: *Demo) void {
        self.paused = !self.paused;
        self.sims.ash.paused.store(self.paused, .monotonic);
        self.pause_label.set(if (self.paused) "继续" else "暂停");
    }

    fn onViewMode(self: *Demo, value: ?[]const u8) void {
        const map = if (value) |s| std.mem.eql(u8, s, "map") else false;
        self.morph_target = if (map) 1 else 0;
        self.ensureAnim();
    }

    fn onParticles(self: *Demo, value: ?[]const u8) void {
        const n = std.fmt.parseInt(u32, value orelse return, 10) catch return;
        self.setParticles(n);
    }

    fn onHz(self: *Demo, value: ?[]const u8) void {
        const hz = std.fmt.parseFloat(f32, value orelse return) catch return;
        self.opts.hz = hz;
        self.sims.ash.setHz(hz);
    }

    /// Additive plume brightness normalized by particle count (same look at 100k and 1.5M).
    fn ashAlpha(mode: gl.ColorMode, particles: u32, stride: u32) f32 {
        const base: f32 = if (mode == globe.ash) 0.22 else 0.3;
        const n = @as(f32, @floatFromInt(particles)) / @as(f32, @floatFromInt(@max(1, stride)));
        return std.math.clamp(base * @sqrt(500_000.0 / @max(1.0, n)), 0.04, 0.9);
    }

    fn ashStyle(mode: gl.ColorMode, size: f32, stride: u32, particles: u32) gl.DrawStyle {
        return .{
            .size_px = size,
            .color_mode = mode,
            .alpha = ashAlpha(mode, particles, stride),
            .glow = 1.2,
            .blend = .additive,
            .stride = stride,
            .z_range = .{ 0, 10000 },
        };
    }

    fn onColor(self: *Demo, value: ?[]const u8) void {
        const s = value orelse return;
        var st = self.layer.drawStyle(self.d_ash);
        st.color_mode = if (std.mem.eql(u8, s, "altitude")) .turbo_z else if (std.mem.eql(u8, s, "flat")) .flat else globe.ash;
        st.color = if (st.color_mode == .flat) .{ 0.95, 0.55, 0.2, 1 } else .{ 1, 1, 1, 1 };
        st.alpha = ashAlpha(st.color_mode, self.sims.ash.cfg.particles, st.stride);
        self.layer.setStyle(self.d_ash, st);
    }

    fn onStride(self: *Demo, value: ?[]const u8) void {
        const k = std.fmt.parseInt(u32, value orelse return, 10) catch return;
        var st = self.layer.drawStyle(self.d_ash);
        st.stride = k;
        st.alpha = ashAlpha(st.color_mode, self.sims.ash.cfg.particles, k);
        self.layer.setStyle(self.d_ash, st);
    }

    fn onRes(self: *Demo, value: ?[]const u8) void {
        self.render_scale = std.fmt.parseFloat(f32, value orelse return) catch return;
        self.updateView();
    }

    fn onSize(self: *Demo, size: f32) void {
        var st = self.layer.drawStyle(self.d_ash);
        st.size_px = size;
        self.layer.setStyle(self.d_ash, st);
    }

    fn onSpin(self: *Demo, on: bool) void {
        self.spin = on;
        self.ensureAnim();
    }

    fn onFlights(self: *Demo, on: bool) void {
        var st = self.layer.drawStyle(self.d_air);
        st.visible = on;
        self.layer.setStyle(self.d_air, st);
    }

    // ------------------------------------------------------------- metrics --

    fn statsTick(ctx: ?*anyopaque) void {
        const self: *Demo = @ptrCast(@alignCast(ctx.?));
        self.sampleStats();
        _ = self.app.cx.setTimer(500 * std.time.ns_per_ms, statsTick, self) catch {};
    }

    fn printGeometry(self: *Demo, phase: u8) void {
        // Frame = the rounded, overflow-clipped box that hosts the layer image.
        const vp = self.frame_ref.get() orelse return;
        const r = vp.globalRect();
        std.debug.print("SELFTEST_GEOMETRY phase={d} scale={d:.2} vx={d:.1} vy={d:.1} vw={d:.1} vh={d:.1} radius={d:.1} layer_w={d} layer_h={d}\n", .{
            phase, self.app.scale, r.x, r.y, r.w, r.h, vp.style.effectiveRadius(), self.layer.stats().target_width, self.layer.stats().target_height,
        });
    }

    fn selftestStep(self: *Demo, dir: []const u8, t: i128) void {
        const elapsed_s = @as(f64, @floatFromInt(t - self.started_ns)) / 1e9;
        var buf: [512]u8 = undefined;
        switch (self.selftest_phase) {
            0 => if (elapsed_s > 3) {
                const path = std.fmt.bufPrint(&buf, "{s}/phase1.png", .{dir}) catch return;
                const ok = self.capture(path);
                std.debug.print("SELFTEST_SHOT phase=1 ok={}\n", .{ok});
                self.printGeometry(1);
                // Phase 2: hide the sidebar -> viewport grows -> layer target must resize.
                self.sidebar_visible.set(false);
                self.selftest_phase = 1;
            },
            1 => if (elapsed_s > 5) {
                const path = std.fmt.bufPrint(&buf, "{s}/phase2.png", .{dir}) catch return;
                const ok = self.capture(path);
                std.debug.print("SELFTEST_SHOT phase=2 ok={}\n", .{ok});
                self.printGeometry(2);
                self.selftest_phase = 2;
                self.app.quit();
            },
            else => {},
        }
    }

    const BenchSample = struct {
        render_fps: f64,
        device_fps: f64,
        cpu_pct: f64,
        cpu_frame_us: u64,
        gpu_us: u64,
        layer_gpu_us: u64,
        mem: metrics.Memory,
        stream: gl.slot_ring.Stats,
        gpu_bytes: u64,
        tick_us: u32,
    };

    /// Bench timeline: warm-up (plume reaches the full count + 3 s), `limit`
    /// seconds of active measurement, then 6 s paused (idle gating check).
    fn benchStep(self: *Demo, limit: u32, t: i128, x: BenchSample) void {
        const b = &self.bench_acc;
        const full = self.layer.shownFrame(self.d_ash).count == self.sims.ash.cfg.particles;
        switch (b.phase) {
            .warmup => if (full) {
                b.ready_count += 1;
                if (b.ready_count >= 6) {
                    b.phase = .active;
                    b.phase_start = t;
                    b.stream0 = x.stream;
                }
            },
            .active => {
                b.samples += 1;
                b.render_fps += x.render_fps;
                b.device_fps += x.device_fps;
                b.cpu_pct += x.cpu_pct;
                b.cpu_frame_us += @floatFromInt(x.cpu_frame_us);
                b.gpu_us += @floatFromInt(x.gpu_us);
                b.layer_gpu_us += @floatFromInt(x.layer_gpu_us);
                b.tick_us += @floatFromInt(x.tick_us);
                b.footprint_max = @max(b.footprint_max, x.mem.footprint);
                b.rss_max = @max(b.rss_max, x.mem.rss);
                if (t - b.phase_start >= @as(i128, limit) * std.time.ns_per_s) {
                    b.stream1 = x.stream;
                    b.phase = .idle;
                    b.phase_start = t;
                    if (!self.paused) self.togglePause();
                    self.spin = false;
                }
            },
            .idle => {
                // Skip the first sample (the pause transition itself).
                if (t - b.phase_start > std.time.ns_per_s) {
                    b.idle_samples += 1;
                    b.idle_cpu_pct += x.cpu_pct;
                    b.idle_render_fps += x.render_fps;
                }
                if (t - b.phase_start >= 7 * std.time.ns_per_s) {
                    const k: f64 = @floatFromInt(@max(1, b.samples));
                    const ki: f64 = @floatFromInt(@max(1, b.idle_samples));
                    std.debug.print("BENCH particles={d} hz={d:.0} spin={} workers={d} samples={d} render_fps={d:.1} device_fps={d:.1} device_tick_ms={d:.2} cpu_pct={d:.1} cpu_frame_ms={d:.3} gpu_frame_ms={d:.2} layer_gpu_ms={d:.2} footprint_mb={d} rss_mb={d} gpu_buffers_mb={d} published={d} overwritten={d} dropped={d} idle_cpu_pct={d:.2} idle_render_fps={d:.2}\n", .{
                        self.sims.ash.cfg.particles,                   self.opts.hz,                          self.opts.spin,              self.opts.workers,
                        b.samples,                                     b.render_fps / k,                      b.device_fps / k,            b.tick_us / k / 1000,
                        b.cpu_pct / k,                                 b.cpu_frame_us / k / 1000,             b.gpu_us / k / 1000,         b.layer_gpu_us / k / 1000,
                        b.footprint_max / (1024 * 1024),               b.rss_max / (1024 * 1024),             x.gpu_bytes / (1024 * 1024), b.stream1.published - b.stream0.published,
                        b.stream1.overwritten - b.stream0.overwritten, b.stream1.dropped - b.stream0.dropped, b.idle_cpu_pct / ki,         b.idle_render_fps / ki,
                    });
                    self.app.quit();
                }
            },
        }
    }

    fn sampleStats(self: *Demo) void {
        const t = self.now();
        const dt_s = @as(f64, @floatFromInt(t - self.sample_t_ns)) / 1e9;
        if (dt_s <= 0) return;
        const cpu = metrics.cpuTimeUs();
        const ls = self.layer.stats();
        const ticks = self.sims.ash.ticks.load(.monotonic);
        const render_fps = @as(f64, @floatFromInt(ls.renders - self.sample_renders)) / dt_s;
        const device_fps = @as(f64, @floatFromInt(ticks -| self.sample_ticks)) / dt_s;
        const cpu_pct = @as(f64, @floatFromInt(cpu - self.sample_cpu_us)) / (dt_s * 1e6) * 100.0;
        self.sample_t_ns = t;
        self.sample_cpu_us = cpu;
        self.sample_renders = ls.renders;
        self.sample_ticks = ticks;

        const fs = self.app.appRenderer().?.getLastFrameStats();
        const mem = metrics.memory();
        const st = self.sims.ash_stream.stats();
        const shown = self.layer.shownFrame(self.d_ash);
        const sim_t = self.sims.ash.simTime();
        const day: u32 = @intFromFloat(sim_t / 86400);
        const hour: u32 = @intFromFloat(@mod(sim_t, 86400) / 3600);
        const minute: u32 = @intFromFloat(@mod(sim_t, 3600) / 60);
        const gpu_bytes = self.sims.ash_stream.memoryBytes() + self.sims.air_stream.memoryBytes() + self.static.bytes();

        const s = &self.stats;
        s[@backingInt(Stat.particles)].set("{d}", .{shown.count});
        s[@backingInt(Stat.flights)].set("{d}", .{self.opts.flights});
        s[@backingInt(Stat.alerts)].set("{d} 架", .{self.sims.air.alert_count.load(.monotonic)});
        s[@backingInt(Stat.sim_time)].set("第 {d} 天 {d:0>2}:{d:0>2} UTC", .{ day + 1, hour, minute });
        s[@backingInt(Stat.device_fps)].set("{d:.1} Hz（目标 {d:.0}）", .{ device_fps, self.opts.hz });
        s[@backingInt(Stat.dropped)].set("{d} / {d}", .{ st.overwritten, st.dropped });
        s[@backingInt(Stat.render_fps)].set("{d:.1} fps", .{render_fps});
        s[@backingInt(Stat.device_tick)].set("{d:.1} ms", .{@as(f64, @floatFromInt(self.sims.ash.tick_us.load(.monotonic))) / 1000});
        s[@backingInt(Stat.cpu_frame)].set("{d:.2} ms", .{@as(f64, @floatFromInt(fs.cpu_frame_us)) / 1000});
        s[@backingInt(Stat.layer_encode)].set("{d} µs", .{ls.encode_us});
        if (self.app.appRenderer().?.gpuPassUs(.gpu_layer)) |lu|
            s[@backingInt(Stat.gpu_frame)].set("{d:.2} ms（图层 {d:.2}）", .{ @as(f64, @floatFromInt(fs.gpu_execute_us)) / 1000, @as(f64, @floatFromInt(lu)) / 1000 })
        else
            s[@backingInt(Stat.gpu_frame)].set("{d:.2} ms", .{@as(f64, @floatFromInt(fs.gpu_execute_us)) / 1000});
        s[@backingInt(Stat.cpu)].set("{d:.0}%（{d} 核）", .{ cpu_pct, metrics.cpuCount() });
        s[@backingInt(Stat.memory)].set("{d} MB", .{mem.footprint / (1024 * 1024)});
        s[@backingInt(Stat.gpu_mem)].set("{d} MB / {d} MB", .{ gpu_bytes / (1024 * 1024), ls.target_bytes / (1024 * 1024) });

        var alerts: [sim.max_alerts]sim.Alert = undefined;
        const n = self.sims.air.copyAlerts(&alerts);
        for (&self.alert_rows, 0..) |row, i| {
            if (i < n) {
                const a = alerts[i];
                const cs = std.mem.trimEnd(u8, &a.callsign, " ");
                row.set("{s}  FL{d:0>3}  {d:.1}N {d:.1}E  浓度 {d:.0}", .{ cs, @as(u32, @intFromFloat(a.alt_m * 3.28084 / 100)), a.lat, a.lon, a.density });
            } else row.set("", .{});
        }

        if (self.opts.selftest) |dir| self.selftestStep(dir, t);
        if (self.opts.shot) |path| {
            const elapsed_s = @as(f64, @floatFromInt(t - self.started_ns)) / 1e9;
            if (elapsed_s >= self.opts.shot_after_s) {
                self.opts.shot = null;
                const ok = self.capture(path);
                std.debug.print("SHOT {s} ok={}\n", .{ path, ok });
                if (self.opts.bench_s == null) self.app.quit();
            }
        }
        if (self.opts.bench_s) |limit| self.benchStep(limit, t, .{
            .render_fps = render_fps,
            .device_fps = device_fps,
            .cpu_pct = cpu_pct,
            .cpu_frame_us = fs.cpu_frame_us,
            .gpu_us = fs.gpu_execute_us,
            .layer_gpu_us = self.app.appRenderer().?.gpuPassUs(.gpu_layer) orelse 0,
            .mem = mem,
            .stream = st,
            .gpu_bytes = gpu_bytes,
            .tick_us = self.sims.ash.tick_us.load(.monotonic),
        });
    }
};

var demo: Demo = undefined;

fn opt(comptime value: []const u8, comptime label: []const u8) W.SelectOption {
    return .{ .value = value, .label = label, .test_id = "pc.opt." ++ value };
}

const view_options = [_]W.SelectOption{ opt("globe", "3D 地球"), opt("map", "默多克投影") };
const particle_options = [_]W.SelectOption{ opt("100000", "10 万粒子"), opt("500000", "50 万粒子"), opt("1500000", "150 万粒子") };
const hz_options = [_]W.SelectOption{ opt("10", "10 Hz"), opt("20", "20 Hz"), opt("30", "30 Hz") };
const color_options = [_]W.SelectOption{ opt("ash", "按浓度/新鲜度"), opt("altitude", "按高度"), opt("flat", "单色") };
const res_options = [_]W.SelectOption{ opt("1", "原生分辨率"), opt("0.5", "半分辨率") };
const stride_options = [_]W.SelectOption{ opt("1", "不降采样"), opt("2", "1/2"), opt("4", "1/4"), opt("8", "1/8") };

fn particleValue(n: u32) []const u8 {
    return switch (n) {
        100_000 => "100000",
        1_500_000 => "1500000",
        else => "500000",
    };
}

fn hzValue(hz: f32) []const u8 {
    return if (hz <= 10) "10" else if (hz >= 30) "30" else "20";
}

const stat_row_props = .{ .style = S.statRow };
const stat_label_props = .{ .style = S.statLabel };
const stat_value_props = .{ .style = S.statValue };
const StatRowView = @TypeOf(v.row(stat_row_props, .{ v.text(stat_label_props, @as([]const u8, "")), v.text(stat_value_props, @as(*ui.Signal([]const u8), undefined)) }));

fn statRow(label: []const u8, value: *ui.Signal([]const u8)) StatRowView {
    return v.row(stat_row_props, .{ v.text(stat_label_props, label), v.text(stat_value_props, value) });
}

fn mountUI(cx: *ui.Cx, scope: *ui.Scope) anyerror!*ui.Node {
    const d = &demo;
    d.viewport_ref = try v.createRef(scope, *ui.Node);
    d.frame_ref = try v.createRef(scope, *ui.Node);
    d.pause_label = try scope.createText("暂停", .{});
    d.probe_visible = try scope.createSignal(bool, d.opts.selftest != null);
    d.caption = try scope.createText("", .{ .capacity = 160 });
    d.caption_visible = try scope.createSignal(bool, false);
    d.sidebar_visible = try scope.createSignal(bool, true);
    for (&d.stats) |*s| s.* = .{ .sig = try scope.createText("—", .{ .capacity = 96 }) };
    for (&d.alert_rows) |*s| s.* = .{ .sig = try scope.createText("", .{ .capacity = 96 }) };
    try d.start();

    const st = &d.stats;
    const root = try v.render(scope, cx, v.col(.{ .style = S.root }, .{
        v.row(.{ .style = S.toolbar }, .{
            v.col(.{}, .{
                v.text(.{ .style = S.title }, "火山灰扩散 · 航空告警"),
                v.text(.{ .style = S.subtitle }, "Eyjafjallajökull 2010 · zenit 自定义 GPU 图层"),
            }),
            v.box(.{ .style = S.spacer }, .{}),
            v.attrs(.{ .test_id = "pc.pause" }, W.Button(.{ .label = d.pause_label, .variant = .secondary, .size = .sm, .on_click = ui.on.call(d, Demo.togglePause) })),
            v.attrs(.{ .test_id = "pc.reset" }, W.Button(.{ .label = "复位视角", .variant = .secondary, .size = .sm, .on_click = ui.on.call(d, Demo.resetView) })),
            v.attrs(.{ .test_id = "pc.view" }, W.Select(.{ .options = &view_options, .value = if (d.opts.map) "map" else "globe", .width = 130, .size = .sm, .on_change = ui.on.call(d, Demo.onViewMode) })),
            v.attrs(.{ .test_id = "pc.particles" }, W.Select(.{ .options = &particle_options, .value = particleValue(d.opts.particles), .width = 120, .size = .sm, .on_change = ui.on.call(d, Demo.onParticles) })),
            v.attrs(.{ .test_id = "pc.hz" }, W.Select(.{ .options = &hz_options, .value = hzValue(d.opts.hz), .width = 90, .size = .sm, .on_change = ui.on.call(d, Demo.onHz) })),
            v.attrs(.{ .test_id = "pc.color" }, W.Select(.{ .options = &color_options, .value = "ash", .width = 140, .size = .sm, .on_change = ui.on.call(d, Demo.onColor) })),
            v.attrs(.{ .test_id = "pc.stride" }, W.Select(.{ .options = &stride_options, .value = "1", .width = 110, .size = .sm, .on_change = ui.on.call(d, Demo.onStride) })),
            v.attrs(.{ .test_id = "pc.res" }, W.Select(.{ .options = &res_options, .value = if (d.opts.half_res) "0.5" else "1", .width = 120, .size = .sm, .on_change = ui.on.call(d, Demo.onRes) })),
            v.text(.{ .style = S.toolLabel }, "点大小"),
            v.attrs(.{ .test_id = "pc.size" }, W.Slider(.{ .min = 1, .max = 6, .step = 0.5, .value = 2, .width = 110, .on_change = ui.on.call(d, Demo.onSize) })),
            v.attrs(.{ .test_id = "pc.spin" }, W.Switch(.{ .label = "自转", .checked = d.opts.spin, .on_change = ui.on.call(d, Demo.onSpin) })),
            v.attrs(.{ .test_id = "pc.flights" }, W.Switch(.{ .label = "航班", .checked = true, .on_change = ui.on.call(d, Demo.onFlights) })),
        }),
        v.row(.{ .style = S.body }, .{
            v.ref(d.frame_ref, v.box(.{
                .style = S.viewport,
                .test_id = "pc.viewport",
                .on_pointer_down = ui.on.call(d, Demo.onDown),
                .on_pointer_move = ui.on.call(d, Demo.onMove),
                .on_pointer_up = ui.on.call(d, Demo.onUp),
                .on_scroll = ui.on.call(d, Demo.onScroll),
            }, .{
                v.ref(d.viewport_ref, v.image(.{ .style = S.viewportImage }, d.layer.textureId())),
                v.box(.{ .style = S.captionWrap, .visible = d.caption_visible, .hit_test = false }, .{
                    v.box(.{ .style = S.caption, .test_id = "pc.caption" }, .{
                        v.text(.{ .style = S.captionText }, d.caption),
                    }),
                }),
                v.box(.{ .style = S.probeWrap, .visible = d.probe_visible, .hit_test = false }, .{
                    v.box(.{ .style = S.probe, .test_id = "pc.probe" }, .{}),
                }),
            })),
            v.col(.{ .style = S.sidebar, .test_id = "pc.sidebar", .visible = d.sidebar_visible }, .{
                v.text(.{ .style = S.sectionTitle }, "数据流"),
                statRow(stat_names[0], st[0].sig),
                statRow(stat_names[1], st[1].sig),
                statRow(stat_names[2], st[2].sig),
                statRow(stat_names[3], st[3].sig),
                statRow(stat_names[4], st[4].sig),
                statRow(stat_names[5], st[5].sig),
                v.box(.{ .style = S.divider }, .{}),
                v.text(.{ .style = S.sectionTitle }, "性能"),
                statRow(stat_names[6], st[6].sig),
                statRow(stat_names[7], st[7].sig),
                statRow(stat_names[8], st[8].sig),
                statRow(stat_names[9], st[9].sig),
                statRow(stat_names[10], st[10].sig),
                statRow(stat_names[11], st[11].sig),
                statRow(stat_names[12], st[12].sig),
                statRow(stat_names[13], st[13].sig),
                v.box(.{ .style = S.divider }, .{}),
                v.text(.{ .style = S.alertHead }, "火山灰中的航班（按浓度）"),
                v.text(.{ .style = S.alertRow }, d.alert_rows[0].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[1].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[2].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[3].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[4].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[5].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[6].sig),
                v.text(.{ .style = S.alertRow }, d.alert_rows[7].sig),
            }),
        }),
    }));
    try d.layer.bindNode(d.viewport_ref.get());
    d.updateView();
    d.ensureAnim();
    _ = try cx.setTimer(500 * std.time.ns_per_ms, Demo.statsTick, d);
    return root;
}

/// Harness route for the recorded tour: POST /demo/caption {"text": "..."}.
fn demoRoute(path: []const u8, body: []const u8, out: []u8) ?[]const u8 {
    if (!std.mem.eql(u8, path, "/demo/caption")) return null;
    var fba_buf: [1024]u8 = undefined;
    var fba = std.heap.FixedBufferAllocator.init(&fba_buf);
    const parsed = std.json.parseFromSliceLeaky(struct { text: []const u8 }, fba.allocator(), body, .{ .ignore_unknown_fields = true }) catch
        return std.fmt.bufPrint(out, "{{\"ok\":false}}", .{}) catch null;
    demo.caption.set(parsed.text);
    demo.caption_visible.set(parsed.text.len != 0);
    return std.fmt.bufPrint(out, "{{\"ok\":true}}", .{}) catch null;
}

fn parseArgs(args: []const []const u8) Options {
    var o = Options{};
    for (args[1..]) |a| {
        if (std.mem.startsWith(u8, a, "--particles=")) o.particles = std.fmt.parseInt(u32, a[12..], 10) catch o.particles;
        if (std.mem.startsWith(u8, a, "--hz=")) o.hz = std.fmt.parseFloat(f32, a[5..]) catch o.hz;
        if (std.mem.startsWith(u8, a, "--flights=")) o.flights = std.fmt.parseInt(u32, a[10..], 10) catch o.flights;
        if (std.mem.startsWith(u8, a, "--workers=")) o.workers = std.fmt.parseInt(u32, a[10..], 10) catch o.workers;
        if (std.mem.startsWith(u8, a, "--bench=")) o.bench_s = std.fmt.parseInt(u32, a[8..], 10) catch null;
        if (std.mem.eql(u8, a, "--spin")) o.spin = true;
        if (std.mem.eql(u8, a, "--map")) o.map = true;
        if (std.mem.eql(u8, a, "--allow-software")) o.allow_software = true;
        if (std.mem.eql(u8, a, "--validation")) o.validation = true;
        if (std.mem.eql(u8, a, "--half-res")) o.half_res = true;
        if (std.mem.startsWith(u8, a, "--width=")) o.window_w = std.fmt.parseInt(u16, a[8..], 10) catch o.window_w;
        if (std.mem.startsWith(u8, a, "--height=")) o.window_h = std.fmt.parseInt(u16, a[9..], 10) catch o.window_h;
        if (std.mem.startsWith(u8, a, "--warmup-days=")) o.warmup_days = std.fmt.parseFloat(f32, a[14..]) catch o.warmup_days;
        if (std.mem.startsWith(u8, a, "--shot=")) o.shot = a[7..];
        if (std.mem.startsWith(u8, a, "--selftest=")) o.selftest = a[11..];
        if (std.mem.startsWith(u8, a, "--shot-after=")) o.shot_after_s = std.fmt.parseFloat(f32, a[13..]) catch o.shot_after_s;
    }
    o.workers = std.math.clamp(o.workers, 1, 16);
    return o;
}

pub fn main(init: std.process.Init) !void {
    const allocator = std.heap.c_allocator;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const opts = parseArgs(args);

    const window: zapp.WindowConfig = .{ .width = opts.window_w, .height = opts.window_h, .title = "火山灰扩散 · 航空告警 — zenit GPU Layer" };
    const app = try App.init(allocator, if (comptime @import("builtin").os.tag == .linux) .{
        .io = init.io,
        .window = window,
        .allow_software_gpu = opts.allow_software,
        .require_gpu_validation = opts.validation,
    } else .{ .io = init.io, .window = window });
    defer app.deinit();
    demo = .{ .allocator = allocator, .io = init.io, .app = app, .opts = opts };
    defer demo.deinit();
    if (comptime zapp.test_harness.enabled) zapp.setTestRouteHandler(demoRoute);
    try app.runWith(mountUI);
}
