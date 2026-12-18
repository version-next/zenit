//! Simulated devices for the ash/aviation demo.
//!
//! AshSim: Lagrangian particle dispersion (FLEXPART/HYSPLIT style, heavily
//! simplified). A coordinator thread ticks at the "device" rate; worker
//! threads advect fixed chunks of particles through an analytic wind field
//! and write the 16-byte records straight into the PointStream's mapped GPU
//! slot. One write per particle per tick, no intermediate buffer, no allocation.
//!
//! AirSim: ADS-B-like feed of aircraft on great-circle routes, published at a
//! lower rate. Each aircraft is checked against the ash density grid the ash
//! simulation publishes; flights inside ash are flagged (alert).
const std = @import("std");
const gl = @import("zenit_app").gpu_layer;
const Point = gl.Point;

pub const Volcano = struct {
    name: []const u8,
    lon: f32,
    lat: f32,
    vent_m: f32,
    plume_top_m: f32,
};

/// Eyjafjallajökull, April 2010 (closed most European airspace for six days).
pub const eyjafjalla = Volcano{ .name = "Eyjafjallajokull", .lon = -19.62, .lat = 63.63, .vent_m = 1666, .plume_top_m = 9000 };

const deg = std.math.pi / 180.0;
const m_per_deg: f32 = 111_195.0;

// --------------------------------------------------------------------------
// Ash density grid (1 deg x 1 deg x 3 flight-level bands), shared ash -> air.
// --------------------------------------------------------------------------

pub const grid_w = 360;
pub const grid_h = 180;
pub const bands = 3;
pub const grid_cells = grid_w * grid_h * bands;

pub fn bandOf(alt_m: f32) usize {
    return if (alt_m < 6000) 0 else if (alt_m < 10000) 1 else 2;
}

pub fn cellOf(lon: f32, lat: f32, alt_m: f32) usize {
    const x: usize = @intFromFloat(std.math.clamp(@floor(lon + 180.0), 0, grid_w - 1));
    const y: usize = @intFromFloat(std.math.clamp(@floor(lat + 90.0), 0, grid_h - 1));
    return (bandOf(alt_m) * grid_h + y) * grid_w + x;
}

pub const SharedGrid = struct {
    mutex: std.Io.Mutex = .init,
    cells: [grid_cells]u16 = @splat(0),
    /// Particle weight so the alert threshold is independent of particle count.
    weight: f32 = 1,
};

// --------------------------------------------------------------------------
// Wind field
// --------------------------------------------------------------------------

/// Analytic mid-latitude circulation: trade easterlies, a westerly jet near
/// 48 deg with travelling Rossby-wave meanders, polar easterlies. m/s east/north.
/// Altitude enters the wind only through a linear factor s(alt), so the field
/// splits into u = u0 + s*u1, v = v0 + s*v1. WindTable caches (u0, u1, v0, v1)
/// on a 2-degree grid once per tick; particles then do one bilinear lookup and
/// no transcendental math (the per-particle cost that dominated the device thread).
pub fn windTerms(lon_deg: f32, lat_deg: f32, t_s: f32) [4]f32 {
    const phi = lat_deg * deg;
    const lam = lon_deg * deg;
    const a = @abs(phi);
    const jet_lat: f32 = 0.95 + 0.07 * @sin(lam * 2.0 + t_s * 1.2e-6);
    const jet = @exp(-std.math.pow(f32, (a - jet_lat) / 0.3, 2));
    const omega: f32 = 2.0 * std.math.pi / (6.0 * 86_400.0);
    const phase = 5.0 * lam - omega * t_s + 1.3;
    const wave = @exp(-std.math.pow(f32, (a - jet_lat) / 0.35, 2));
    return .{
        -7.0 * @cos(3.0 * phi),
        34.0 * jet + 7.0 * wave * @cos(phase),
        3.0 * @sin(2.0 * lam + 0.5 * phi - omega * 0.7 * t_s),
        15.0 * wave * @sin(phase) * std.math.sign(phi + 1e-6),
    };
}

pub inline fn altFactor(alt_m: f32) f32 {
    return 0.35 + 0.65 * std.math.clamp(alt_m / 10_000.0, 0, 1.3);
}

pub const WindTable = struct {
    pub const step: f32 = 2.0;
    pub const w = 181; // lon -180..180 inclusive
    pub const h = 91; // lat -90..90 inclusive
    cells: [w * h][4]f32 = undefined,
    /// 1 / (meters per degree of longitude) per table row (lat).
    inv_m_per_deg_lon: [h]f32 = undefined,

    pub fn build(self: *WindTable, t_s: f32) void {
        for (0..h) |y| {
            const lat = -90.0 + @as(f32, @floatFromInt(y)) * step;
            self.inv_m_per_deg_lon[y] = 1.0 / (m_per_deg * @max(0.05, @cos(lat * deg)));
            for (0..w) |x| {
                const lon = -180.0 + @as(f32, @floatFromInt(x)) * step;
                self.cells[y * w + x] = windTerms(lon, lat, t_s);
            }
        }
    }

    /// Bilinear (u0,u1,v0,v1) and 1/(m per deg lon) at lon/lat degrees.
    pub inline fn sample(self: *const WindTable, lon: f32, lat: f32) struct { t: [4]f32, inv_lon: f32 } {
        const fx = std.math.clamp((lon + 180.0) * (1.0 / step), 0, @as(f32, w - 1) - 0.001);
        const fy = std.math.clamp((lat + 90.0) * (1.0 / step), 0, @as(f32, h - 1) - 0.001);
        const x0: usize = @intFromFloat(fx);
        const y0: usize = @intFromFloat(fy);
        const ax = fx - @as(f32, @floatFromInt(x0));
        const ay = fy - @as(f32, @floatFromInt(y0));
        const c00: @Vector(4, f32) = self.cells[y0 * w + x0];
        const c10: @Vector(4, f32) = self.cells[y0 * w + x0 + 1];
        const c01: @Vector(4, f32) = self.cells[(y0 + 1) * w + x0];
        const c11: @Vector(4, f32) = self.cells[(y0 + 1) * w + x0 + 1];
        const vax: @Vector(4, f32) = @splat(ax);
        const vay: @Vector(4, f32) = @splat(ay);
        const top = c00 + (c10 - c00) * vax;
        const bot = c01 + (c11 - c01) * vax;
        const r = top + (bot - top) * vay;
        const il = self.inv_m_per_deg_lon[y0] + (self.inv_m_per_deg_lon[y0 + 1] - self.inv_m_per_deg_lon[y0]) * ay;
        return .{ .t = r, .inv_lon = il };
    }
};

/// Reference (unbatched) wind, m/s east/north. Same field as WindTable.
pub fn wind(lon_deg: f32, lat_deg: f32, alt_m: f32, t_s: f32) [2]f32 {
    const k = windTerms(lon_deg, lat_deg, t_s);
    const s = altFactor(alt_m);
    return .{ k[0] + s * k[1], k[2] + s * k[3] };
}

fn windOld(lon_deg: f32, lat_deg: f32, alt_m: f32, t_s: f32) [2]f32 {
    const phi = lat_deg * deg;
    const lam = lon_deg * deg;
    const s = 0.35 + 0.65 * std.math.clamp(alt_m / 10_000.0, 0, 1.3);
    const a = @abs(phi);
    const jet_lat: f32 = 0.95 + 0.07 * @sin(lam * 2.0 + t_s * 1.2e-6);
    const jet = @exp(-std.math.pow(f32, (a - jet_lat) / 0.3, 2));
    const omega: f32 = 2.0 * std.math.pi / (6.0 * 86_400.0);
    const phase = 5.0 * lam - omega * t_s + 1.3;
    const wave = @exp(-std.math.pow(f32, (a - jet_lat) / 0.35, 2));
    const u = -7.0 * @cos(3.0 * phi) + 34.0 * s * jet + 7.0 * s * wave * @cos(phase);
    const v = 15.0 * s * wave * @sin(phase) * std.math.sign(phi + 1e-6) + 3.0 * @sin(2.0 * lam + 0.5 * phi - omega * 0.7 * t_s);
    return .{ u, v };
}

inline fn rng(state: *u32) f32 {
    var x = state.*;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    state.* = x;
    // uniform in [-1, 1)
    return @as(f32, @floatFromInt(@as(i32, @bitCast(x)))) * (1.0 / 2147483648.0);
}

// --------------------------------------------------------------------------
// Ash simulation
// --------------------------------------------------------------------------

pub const AshConfig = struct {
    particles: u32,
    hz: f32 = 20,
    /// Simulated seconds per tick (time acceleration).
    sim_dt_s: f32 = 120,
    release_window_s: f32 = 3.0 * 86_400.0,
    lifetime_s: f32 = 7.0 * 86_400.0,
    workers: u32 = 3,
    /// Fast-forward this much simulated time at startup (ticks without sleeping),
    /// so the plume is already developed when the window appears.
    warmup_s: f32 = 0,
    /// Horizontal diffusion multiplier (experiments).
    spread: f32 = 1,
};

pub const AshSim = struct {
    allocator: std.mem.Allocator,
    /// The particle arrays.
    arena: std.heap.ArenaAllocator,
    io: std.Io,
    cfg: AshConfig,
    stream: *gl.PointStream,
    grid: *SharedGrid,
    volcano: Volcano = eyjafjalla,

    lon: []f32,
    lat: []f32,
    alt: []f32,
    born: []f32,
    seed: []u32,
    local_grids: [][grid_cells]u16,
    wind_table: *WindTable,

    sim_t: f32 = 0,
    seq: u64 = 0,
    /// Atomics read by the UI.
    sim_time_bits: std.atomic.Value(u32) = .init(0),
    active: std.atomic.Value(u32) = .init(0),
    tick_us: std.atomic.Value(u32) = .init(0),
    ticks: std.atomic.Value(u64) = .init(0),
    paused: std.atomic.Value(bool) = .init(false),
    hz_bits: std.atomic.Value(u32) = .init(0),
    /// Workers exit (set under `mutex`, once the coordinator is gone: until then
    /// every tick it hands out is finished).
    quit: bool = false,
    stop: std.atomic.Value(bool) = .init(false),

    // Worker fan-out.
    mutex: std.Io.Mutex = .init,
    go: std.Io.Condition = .init,
    done: std.Io.Condition = .init,
    generation: u64 = 0,
    remaining: u32 = 0,
    out: []Point = &.{},
    out_count: u32 = 0,

    coordinator: ?std.Thread = null,
    worker_storage: []std.Thread,
    /// The started ones.
    workers: []std.Thread = &.{},

    pub fn create(allocator: std.mem.Allocator, io: std.Io, cfg: AshConfig, stream: *gl.PointStream, grid: *SharedGrid) !*AshSim {
        const n = cfg.particles;
        const self = try allocator.create(AshSim);
        errdefer allocator.destroy(self);
        self.arena = .init(allocator);
        errdefer self.arena.deinit();
        const a = self.arena.allocator();
        const arrays = .{
            .lon = try a.alloc(f32, n),
            .lat = try a.alloc(f32, n),
            .alt = try a.alloc(f32, n),
            .born = try a.alloc(f32, n),
            .seed = try a.alloc(u32, n),
            .local_grids = try a.alloc([grid_cells]u16, cfg.workers),
            .wind_table = try a.create(WindTable),
            .worker_storage = try a.alloc(std.Thread, cfg.workers),
        };
        self.* = .{
            .allocator = allocator,
            .arena = self.arena,
            .io = io,
            .cfg = cfg,
            .stream = stream,
            .grid = grid,
            .lon = arrays.lon,
            .lat = arrays.lat,
            .alt = arrays.alt,
            .born = arrays.born,
            .seed = arrays.seed,
            .local_grids = arrays.local_grids,
            .wind_table = arrays.wind_table,
            .worker_storage = arrays.worker_storage,
        };
        self.hz_bits.store(@bitCast(cfg.hz), .monotonic);
        for (0..n) |i| {
            self.seed[i] = @as(u32, @truncate(i)) *% 2654435761 +% 0x9e3779b9;
            if (self.seed[i] == 0) self.seed[i] = 1;
            self.born[i] = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n)) * cfg.release_window_s;
            self.respawn(i);
        }
        return self;
    }

    fn respawn(self: *AshSim, i: usize) void {
        var s = self.seed[i];
        const v = self.volcano;
        // Umbrella-shaped column: most mass near the top.
        const h = 1.0 - (rng(&s) * 0.5 + 0.5) * (rng(&s) * 0.5 + 0.5);
        self.alt[i] = v.vent_m + (v.plume_top_m - v.vent_m) * h;
        self.lon[i] = v.lon + rng(&s) * 0.08;
        self.lat[i] = v.lat + rng(&s) * 0.04;
        self.seed[i] = s;
    }

    pub fn start(self: *AshSim) !void {
        // `destroy` joins what was started, also when a later spawn fails.
        for (self.worker_storage, 0..) |*t, w| {
            t.* = try std.Thread.spawn(.{}, workerMain, .{ self, @as(u32, @intCast(w)) });
            self.workers = self.worker_storage[0 .. w + 1];
        }
        self.coordinator = try std.Thread.spawn(.{}, coordinatorMain, .{self});
    }

    pub fn destroy(self: *AshSim) void {
        self.stop.store(true, .release);
        if (self.coordinator) |t| t.join();
        self.mutex.lockUncancelable(self.io);
        self.quit = true;
        self.generation +%= 1;
        self.go.broadcast(self.io);
        self.mutex.unlock(self.io);
        for (self.workers) |t| t.join();
        self.arena.deinit();
        self.allocator.destroy(self);
    }

    pub fn setHz(self: *AshSim, hz: f32) void {
        self.hz_bits.store(@bitCast(hz), .monotonic);
    }

    pub fn simTime(self: *const AshSim) f32 {
        return @bitCast(self.sim_time_bits.load(.monotonic));
    }

    fn coordinatorMain(self: *AshSim) void {
        const clock: std.Io.Clock = .awake;
        var next = clock.now(self.io).nanoseconds;
        while (!self.stop.load(.acquire) and self.sim_t < self.cfg.warmup_s) self.tick();
        next = clock.now(self.io).nanoseconds;
        while (!self.stop.load(.acquire)) {
            const hz: f32 = @bitCast(self.hz_bits.load(.monotonic));
            const period: i96 = @intFromFloat(1e9 / @max(1, hz));
            next += period;
            if (!self.paused.load(.monotonic)) self.tick();
            const now = clock.now(self.io).nanoseconds;
            if (next > now) {
                self.io.sleep(.fromNanoseconds(next - now), clock) catch {};
            } else next = now; // overrun: do not try to catch up
        }
    }

    fn tick(self: *AshSim) void {
        const t0 = std.Io.Clock.awake.now(self.io).nanoseconds;
        // All slots busy (UI behind): the device keeps simulating, the frame is dropped.
        const w = self.stream.acquireWrite();
        self.sim_t += self.cfg.sim_dt_s;
        const n = self.cfg.particles;
        const born_count: u32 = if (self.sim_t >= self.cfg.release_window_s) n else @intFromFloat(@as(f32, @floatFromInt(n)) * self.sim_t / self.cfg.release_window_s);

        // 16k-cell wind table, once per tick (all transcendental math lives here).
        self.wind_table.build(self.sim_t);
        self.mutex.lockUncancelable(self.io);
        self.out = if (w) |wr| wr.points else &.{};
        self.out_count = born_count;
        self.remaining = self.cfg.workers;
        self.generation +%= 1;
        self.go.broadcast(self.io);
        while (self.remaining != 0) self.done.waitUncancelable(self.io, &self.mutex);
        self.mutex.unlock(self.io);

        // Merge worker density grids into the shared grid (alerts).
        self.grid.mutex.lockUncancelable(self.io);
        const g = &self.grid.cells;
        @memcpy(g, &self.local_grids[0]);
        for (self.local_grids[1..]) |*lg| {
            for (g, lg) |*dst, src| dst.* +|= src;
        }
        self.grid.weight = 1_500_000.0 / @as(f32, @floatFromInt(@max(1, n)));
        self.grid.mutex.unlock(self.io);

        self.seq += 1;
        if (w) |wr| wr.commit(born_count, self.seq, @intCast(@max(0, t0)));
        self.sim_time_bits.store(@bitCast(self.sim_t), .monotonic);
        self.active.store(born_count, .monotonic);
        _ = self.ticks.fetchAdd(1, .monotonic);
        const t1 = std.Io.Clock.awake.now(self.io).nanoseconds;
        self.tick_us.store(@intCast(@divTrunc(t1 - t0, 1000)), .monotonic);
    }

    fn workerMain(self: *AshSim, index: u32) void {
        var seen: u64 = 0;
        while (true) {
            self.mutex.lockUncancelable(self.io);
            while (self.generation == seen) self.go.waitUncancelable(self.io, &self.mutex);
            seen = self.generation;
            const out = self.out;
            const count = self.out_count;
            const quit = self.quit;
            self.mutex.unlock(self.io);
            if (quit) return;

            const n = self.cfg.particles;
            const per = (n + self.cfg.workers - 1) / self.cfg.workers;
            const begin = @min(n, index * per);
            const end = @min(n, begin + per);
            self.advect(begin, @min(end, count), out, &self.local_grids[index]);

            self.mutex.lockUncancelable(self.io);
            self.remaining -= 1;
            if (self.remaining == 0) self.done.signal(self.io);
            self.mutex.unlock(self.io);
        }
    }

    fn advect(self: *AshSim, begin: u32, end: u32, out: []Point, grid: *[grid_cells]u16) void {
        @memset(grid, 0);
        if (end <= begin) return;
        const dt = self.cfg.sim_dt_s;
        const t = self.sim_t;
        const table = self.wind_table;
        const life = self.cfg.lifetime_s;
        const write = out.len != 0;
        const sigma_h = @sqrt(2.0 * 2.5e4 * dt) * 1.7 * self.cfg.spread; // m, uniform-noise equivalent
        const sigma_z = @sqrt(2.0 * 1.5 * dt) * 1.7;
        var i = begin;
        while (i < end) : (i += 1) {
            var s = self.seed[i];
            var age = t - self.born[i];
            if (age > life) {
                self.born[i] = t;
                self.seed[i] = s;
                self.respawn(i);
                s = self.seed[i];
                age = 0;
            }
            var lon = self.lon[i];
            var lat = self.lat[i];
            var alt = self.alt[i];
            const ws = table.sample(lon, lat);
            const sf = altFactor(alt);
            const u = ws.t[0] + sf * ws.t[1];
            const v = ws.t[2] + sf * ws.t[3];
            const dx = u * dt + rng(&s) * sigma_h;
            const dy = v * dt + rng(&s) * sigma_h;
            lon += dx * ws.inv_lon;
            lat += dy * (1.0 / m_per_deg);
            // Gravitational settling (fine ash ~2-8 cm/s) + vertical mixing.
            alt += -0.05 * dt + rng(&s) * sigma_z;
            if (lat > 89.5) lat = 179.0 - lat;
            if (lat < -89.5) lat = -179.0 - lat;
            if (lon > 180.0) lon -= 360.0;
            if (lon < -180.0) lon += 360.0;
            if (alt < 50.0) {
                // Deposited: re-emit (continuous eruption).
                self.born[i] = t;
                self.seed[i] = s;
                self.respawn(i);
                s = self.seed[i];
                lon = self.lon[i];
                lat = self.lat[i];
                alt = self.alt[i];
                age = 0;
            }
            self.lon[i] = lon;
            self.lat[i] = lat;
            self.alt[i] = alt;
            self.seed[i] = s;
            const fresh = 1.0 - std.math.clamp(age / life, 0, 1);
            if (write) out[i] = .{ .x = lon, .y = lat, .z = alt, .attr = Point.pack(@intFromFloat(fresh * 65535.0), 0, 0) };
            const c = cellOf(lon, lat, alt);
            grid[c] +|= 1;
        }
    }
};

// --------------------------------------------------------------------------
// Aircraft simulation
// --------------------------------------------------------------------------

pub const Airport = struct { code: []const u8, lon: f32, lat: f32 };

pub const airports = [_]Airport{
    .{ .code = "LHR", .lon = -0.46, .lat = 51.47 },   .{ .code = "CDG", .lon = 2.55, .lat = 49.01 },
    .{ .code = "FRA", .lon = 8.57, .lat = 50.03 },    .{ .code = "AMS", .lon = 4.76, .lat = 52.31 },
    .{ .code = "MAD", .lon = -3.57, .lat = 40.47 },   .{ .code = "BCN", .lon = 2.08, .lat = 41.30 },
    .{ .code = "FCO", .lon = 12.25, .lat = 41.80 },   .{ .code = "MUC", .lon = 11.79, .lat = 48.35 },
    .{ .code = "ZRH", .lon = 8.55, .lat = 47.46 },    .{ .code = "VIE", .lon = 16.57, .lat = 48.11 },
    .{ .code = "CPH", .lon = 12.65, .lat = 55.62 },   .{ .code = "OSL", .lon = 11.10, .lat = 60.19 },
    .{ .code = "ARN", .lon = 17.92, .lat = 59.65 },   .{ .code = "HEL", .lon = 24.96, .lat = 60.32 },
    .{ .code = "DUB", .lon = -6.27, .lat = 53.42 },   .{ .code = "KEF", .lon = -22.61, .lat = 63.98 },
    .{ .code = "IST", .lon = 28.75, .lat = 41.26 },   .{ .code = "WAW", .lon = 20.97, .lat = 52.17 },
    .{ .code = "LIS", .lon = -9.13, .lat = 38.77 },   .{ .code = "ATH", .lon = 23.94, .lat = 37.94 },
    .{ .code = "SVO", .lon = 37.41, .lat = 55.97 },   .{ .code = "EDI", .lon = -3.37, .lat = 55.95 },
    .{ .code = "MAN", .lon = -2.27, .lat = 53.35 },   .{ .code = "BRU", .lon = 4.48, .lat = 50.90 },
    .{ .code = "PRG", .lon = 14.26, .lat = 50.10 },   .{ .code = "BER", .lon = 13.50, .lat = 52.37 },
    .{ .code = "JFK", .lon = -73.78, .lat = 40.64 },  .{ .code = "BOS", .lon = -71.01, .lat = 42.37 },
    .{ .code = "ORD", .lon = -87.90, .lat = 41.98 },  .{ .code = "ATL", .lon = -84.43, .lat = 33.64 },
    .{ .code = "YYZ", .lon = -79.63, .lat = 43.68 },  .{ .code = "YUL", .lon = -73.74, .lat = 45.47 },
    .{ .code = "LAX", .lon = -118.41, .lat = 33.94 }, .{ .code = "SFO", .lon = -122.38, .lat = 37.62 },
    .{ .code = "SEA", .lon = -122.31, .lat = 47.45 }, .{ .code = "MIA", .lon = -80.29, .lat = 25.80 },
    .{ .code = "DXB", .lon = 55.36, .lat = 25.25 },   .{ .code = "DOH", .lon = 51.61, .lat = 25.27 },
    .{ .code = "DEL", .lon = 77.10, .lat = 28.56 },   .{ .code = "PEK", .lon = 116.60, .lat = 40.08 },
    .{ .code = "PVG", .lon = 121.81, .lat = 31.14 },  .{ .code = "HND", .lon = 139.78, .lat = 35.55 },
    .{ .code = "ICN", .lon = 126.45, .lat = 37.46 },  .{ .code = "HKG", .lon = 113.92, .lat = 22.31 },
    .{ .code = "SIN", .lon = 103.99, .lat = 1.36 },   .{ .code = "CAI", .lon = 31.41, .lat = 30.12 },
    .{ .code = "JNB", .lon = 28.24, .lat = -26.14 },  .{ .code = "GRU", .lon = -46.47, .lat = -23.43 },
    .{ .code = "SYD", .lon = 151.18, .lat = -33.95 }, .{ .code = "ANC", .lon = -149.99, .lat = 61.17 },
};

/// Flights cluster around Europe and the North Atlantic: first 26 airports.
const europe_count = 26;

pub const Alert = struct {
    callsign: [8]u8 = @splat(' '),
    alt_m: f32 = 0,
    density: f32 = 0,
    lon: f32 = 0,
    lat: f32 = 0,
};

pub const max_alerts = 10;

const Flight = struct {
    from: u16,
    to: u16,
    progress_m: f32,
    dist_m: f32,
    speed: f32,
    cruise_m: f32,
    callsign: [8]u8,
    exposure_s: f32 = 0,
};

pub const AirConfig = struct {
    flights: u32 = 6000,
    /// 0 = follow the ash device rate (shared simulation clock).
    hz: f32 = 0,
};

pub const AirSim = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    cfg: AirConfig,
    stream: *gl.PointStream,
    grid: *SharedGrid,
    ash: *AshSim,
    flights: []Flight,
    rng_state: u32 = 0x1234567,
    last_sim_t: f32 = 0,
    seq: u64 = 0,
    density_snapshot: [grid_cells]u16 = @splat(0),

    alerts_mutex: std.Io.Mutex = .init,
    alerts: [max_alerts]Alert = @splat(.{}),
    alert_len: u32 = 0,
    alert_count: std.atomic.Value(u32) = .init(0),
    ticks: std.atomic.Value(u64) = .init(0),
    stop: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
    threshold: f32 = 60,

    pub fn create(allocator: std.mem.Allocator, io: std.Io, cfg: AirConfig, stream: *gl.PointStream, grid: *SharedGrid, ash: *AshSim) !*AirSim {
        const self = try allocator.create(AirSim);
        errdefer allocator.destroy(self);
        self.* = .{ .allocator = allocator, .io = io, .cfg = cfg, .stream = stream, .grid = grid, .ash = ash, .flights = try allocator.alloc(Flight, cfg.flights) };
        for (self.flights, 0..) |*f, i| {
            self.newFlight(f, null);
            f.progress_m = f.dist_m * @as(f32, @floatFromInt(i % 97)) / 97.0;
        }
        return self;
    }

    pub fn start(self: *AirSim) !void {
        self.thread = try std.Thread.spawn(.{}, threadMain, .{self});
    }

    pub fn destroy(self: *AirSim) void {
        self.stop.store(true, .release);
        if (self.thread) |t| t.join();
        self.allocator.free(self.flights);
        self.allocator.destroy(self);
    }

    fn rand(self: *AirSim) f32 {
        return rng(&self.rng_state) * 0.5 + 0.5;
    }

    fn newFlight(self: *AirSim, f: *Flight, from: ?u16) void {
        const n_all: u32 = airports.len;
        const a: u16 = from orelse @intCast(if (self.rand() < 0.75) @as(u32, @intFromFloat(self.rand() * europe_count)) % europe_count else @as(u32, @intFromFloat(self.rand() * @as(f32, @floatFromInt(n_all)))) % n_all);
        var b: u16 = a;
        var tries: u32 = 0;
        while (tries < 16) : (tries += 1) {
            const pick_eu = self.rand() < 0.6;
            b = @intCast(if (pick_eu) @as(u32, @intFromFloat(self.rand() * europe_count)) % europe_count else @as(u32, @intFromFloat(self.rand() * @as(f32, @floatFromInt(n_all)))) % n_all);
            if (b != a and greatCircle(airports[a], airports[b]) > 500_000) break;
        }
        if (b == a) b = @intCast((a + 1) % n_all);
        const airlines = [_][]const u8{ "BAW", "AFR", "DLH", "KLM", "IBE", "SAS", "EIN", "ICE", "UAL", "DAL", "THY", "UAE", "CCA", "RYR", "EZY" };
        const al = airlines[@as(usize, @intFromFloat(self.rand() * airlines.len)) % airlines.len];
        var cs: [8]u8 = @splat(' ');
        _ = std.fmt.bufPrint(&cs, "{s}{d}", .{ al, @as(u32, @intFromFloat(self.rand() * 899)) + 100 }) catch {};
        f.* = .{
            .from = a,
            .to = b,
            .progress_m = 0,
            .dist_m = greatCircle(airports[a], airports[b]),
            .speed = 220 + self.rand() * 40,
            .cruise_m = 9500 + self.rand() * 2500,
            .callsign = cs,
        };
    }

    fn threadMain(self: *AirSim) void {
        const clock: std.Io.Clock = .awake;
        var next = clock.now(self.io).nanoseconds;
        while (!self.stop.load(.acquire)) {
            // Same cadence as the ash device: the shared simulation clock runs
            // thousands of times faster than real time, so a slower feed would make
            // every aircraft jump hundreds of km per update.
            const hz: f32 = if (self.cfg.hz > 0) self.cfg.hz else @bitCast(self.ash.hz_bits.load(.monotonic));
            const period: i96 = @intFromFloat(1e9 / @max(1, hz));
            next += period;
            if (!self.ash.paused.load(.monotonic)) self.tick();
            const now = clock.now(self.io).nanoseconds;
            if (next > now) self.io.sleep(.fromNanoseconds(next - now), clock) catch {} else next = now;
        }
    }

    fn tick(self: *AirSim) void {
        const sim_t = self.ash.simTime();
        const dt = @max(0, sim_t - self.last_sim_t);
        self.last_sim_t = sim_t;
        // Snapshot the density grid (short lock, 190 KB copy at 4 Hz).
        self.grid.mutex.lockUncancelable(self.io);
        @memcpy(&self.density_snapshot, &self.grid.cells);
        const weight = self.grid.weight;
        self.grid.mutex.unlock(self.io);

        const w = self.stream.acquireWrite() orelse return;
        var alerts: [max_alerts]Alert = @splat(.{});
        var alert_len: u32 = 0;
        var alert_count: u32 = 0;
        for (self.flights, 0..) |*f, i| {
            f.progress_m += f.speed * dt;
            if (f.progress_m >= f.dist_m) self.newFlight(f, f.to);
            const a = airports[f.from];
            const b = airports[f.to];
            const frac = std.math.clamp(f.progress_m / f.dist_m, 0, 1);
            const p = interpolate(a, b, frac);
            const ahead = interpolate(a, b, @min(1, frac + 0.002));
            const ramp = std.math.clamp(@min(f.progress_m, f.dist_m - f.progress_m) / 180_000.0, 0, 1);
            const alt = 300 + (f.cruise_m - 300) * ramp;
            const density = @as(f32, @floatFromInt(self.density_snapshot[cellOf(p[0], p[1], alt)])) * weight;
            const in_ash = density >= self.threshold;
            if (in_ash) {
                f.exposure_s += dt;
                alert_count += 1;
                // Keep the densest exposures.
                var slot: ?usize = null;
                if (alert_len < max_alerts) {
                    slot = alert_len;
                    alert_len += 1;
                } else {
                    var min_i: usize = 0;
                    for (alerts, 0..) |al, k| if (al.density < alerts[min_i].density) {
                        min_i = k;
                    };
                    if (alerts[min_i].density < density) slot = min_i;
                }
                if (slot) |k| alerts[k] = .{ .callsign = f.callsign, .alt_m = alt, .density = density, .lon = p[0], .lat = p[1] };
            }
            const hdg = bearing(p, ahead);
            w.points[i] = .{ .x = p[0], .y = p[1], .z = alt, .attr = Point.pack(Point.headingValue(hdg), @intCast(f.from % 8), @intFromBool(in_ash)) };
        }
        self.seq += 1;
        w.commit(@intCast(self.flights.len), self.seq, 0);
        std.mem.sort(Alert, alerts[0..alert_len], {}, struct {
            fn gt(_: void, x: Alert, y: Alert) bool {
                return x.density > y.density;
            }
        }.gt);
        self.alerts_mutex.lockUncancelable(self.io);
        self.alerts = alerts;
        self.alert_len = alert_len;
        self.alerts_mutex.unlock(self.io);
        self.alert_count.store(alert_count, .monotonic);
        _ = self.ticks.fetchAdd(1, .monotonic);
    }

    pub fn copyAlerts(self: *AirSim, out: *[max_alerts]Alert) u32 {
        self.alerts_mutex.lockUncancelable(self.io);
        defer self.alerts_mutex.unlock(self.io);
        out.* = self.alerts;
        return self.alert_len;
    }
};

pub fn greatCircle(a: Airport, b: Airport) f32 {
    const p1 = a.lat * deg;
    const p2 = b.lat * deg;
    const dl = (b.lon - a.lon) * deg;
    const c = std.math.clamp(@sin(p1) * @sin(p2) + @cos(p1) * @cos(p2) * @cos(dl), -1, 1);
    return std.math.acos(c) * 6_371_000.0;
}

/// Slerp along the great circle, returns lon/lat degrees.
pub fn interpolate(a: Airport, b: Airport, f: f32) [2]f32 {
    const pa = unit(a.lon, a.lat);
    const pb = unit(b.lon, b.lat);
    const d = std.math.clamp(pa[0] * pb[0] + pa[1] * pb[1] + pa[2] * pb[2], -1, 1);
    const omega = std.math.acos(d);
    if (omega < 1e-5) return .{ a.lon, a.lat };
    const so = @sin(omega);
    const ka = @sin((1 - f) * omega) / so;
    const kb = @sin(f * omega) / so;
    const p = [3]f32{ ka * pa[0] + kb * pb[0], ka * pa[1] + kb * pb[1], ka * pa[2] + kb * pb[2] };
    return .{ std.math.atan2(p[1], p[0]) / deg, std.math.asin(std.math.clamp(p[2], -1, 1)) / deg };
}

fn unit(lon: f32, lat: f32) [3]f32 {
    const cl = @cos(lat * deg);
    return .{ cl * @cos(lon * deg), cl * @sin(lon * deg), @sin(lat * deg) };
}

/// Initial bearing from p to q (degrees, 0 = north, clockwise).
pub fn bearing(p: [2]f32, q: [2]f32) f32 {
    const p1 = p[1] * deg;
    const p2 = q[1] * deg;
    const dl = (q[0] - p[0]) * deg;
    const y = @sin(dl) * @cos(p2);
    const x = @cos(p1) * @sin(p2) - @sin(p1) * @cos(p2) * @cos(dl);
    return @mod(std.math.atan2(y, x) / deg + 360.0, 360.0);
}

test "great circle and bearing sanity" {
    const lhr = airports[0];
    const jfk = airports[26];
    const d = greatCircle(lhr, jfk);
    try std.testing.expect(d > 5_500_000 and d < 5_600_000);
    const b = bearing(.{ lhr.lon, lhr.lat }, .{ jfk.lon, jfk.lat });
    try std.testing.expect(b > 280 and b < 295);
    const mid = interpolate(lhr, jfk, 0.5);
    try std.testing.expect(mid[1] > 51.5); // great circle bulges north
}

test "wind table matches the analytic field" {
    var tab: WindTable = undefined;
    tab.build(3600);
    var max_err: f32 = 0;
    var lon: f32 = -179;
    while (lon < 179) : (lon += 7.3) {
        var lat: f32 = -85;
        while (lat < 85) : (lat += 5.1) {
            const ref = wind(lon, lat, 9000, 3600);
            const k = tab.sample(lon, lat).t;
            const s = altFactor(9000);
            max_err = @max(max_err, @abs(ref[0] - (k[0] + s * k[1])));
            max_err = @max(max_err, @abs(ref[1] - (k[2] + s * k[3])));
        }
    }
    // 2-degree bilinear on a field with wavenumber-5 structure: < 2.5 m/s.
    try std.testing.expect(max_err < 2.5);
    // Split form is exact against the original formula.
    const a = wind(-20, 63, 7000, 1234);
    const b = windOld(-20, 63, 7000, 1234);
    try std.testing.expectApproxEqAbs(a[0], b[0], 1e-3);
    try std.testing.expectApproxEqAbs(a[1], b[1], 1e-3);
}
