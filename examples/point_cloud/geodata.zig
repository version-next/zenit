//! Static geography for the globe/map: Natural Earth 1:50m coastline (public
//! domain, see data/README) densified into points, plus a 10-degree graticule,
//! plus airport/volcano markers. Each is published once into its own
//! PointStream; the GPU keeps reading the same slot forever (no re-upload).
const std = @import("std");
const gl = @import("zenit_app").gpu_layer;
const sim = @import("sim.zig");
const Point = gl.Point;

const coast_bin = @embedFile("data/ne_50m_coastline.bin");

/// Densification step (degrees of arc) for coastline and graticule lines.
const coast_step: f32 = 0.04;
const grid_step: f32 = 0.08;

fn readF32(bytes: []const u8, off: usize) f32 {
    return @bitCast(std.mem.readInt(u32, bytes[off..][0..4], .little));
}

fn readU32(bytes: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, bytes[off..][0..4], .little);
}

/// Iterate densified coastline points; `sink` is called for every point.
fn walkCoast(ctx: anytype, comptime sink: fn (@TypeOf(ctx), f32, f32) void) void {
    var off: usize = 4;
    const lines = readU32(coast_bin, 0);
    var l: u32 = 0;
    while (l < lines) : (l += 1) {
        const n = readU32(coast_bin, off);
        off += 4;
        var prev: ?[2]f32 = null;
        var k: u32 = 0;
        while (k < n) : (k += 1) {
            const p = [2]f32{ readF32(coast_bin, off), readF32(coast_bin, off + 4) };
            off += 8;
            if (prev) |q| {
                const dx = p[0] - q[0];
                const dy = p[1] - q[1];
                const len = @sqrt(dx * dx + dy * dy);
                const steps: u32 = @max(1, @as(u32, @intFromFloat(@ceil(len / coast_step))));
                var s: u32 = 1;
                while (s <= steps) : (s += 1) {
                    const t = @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(steps));
                    sink(ctx, q[0] + dx * t, q[1] + dy * t);
                }
            } else sink(ctx, p[0], p[1]);
            prev = p;
        }
    }
}

fn walkGraticule(ctx: anytype, comptime sink: fn (@TypeOf(ctx), f32, f32) void) void {
    var lon: f32 = -180;
    while (lon < 180) : (lon += 10) {
        var lat: f32 = -80;
        while (lat <= 80) : (lat += grid_step) sink(ctx, lon, lat);
    }
    var lat: f32 = -80;
    while (lat <= 80) : (lat += 10) {
        var lo: f32 = -180;
        while (lo < 180) : (lo += grid_step) sink(ctx, lo, lat);
    }
}

const Counter = struct {
    n: u32 = 0,
    fn add(self: *Counter, _: f32, _: f32) void {
        self.n += 1;
    }
};

const Filler = struct {
    out: []Point,
    i: u32 = 0,
    attr: u32,
    fn add(self: *Filler, lon: f32, lat: f32) void {
        self.out[self.i] = .{ .x = lon, .y = lat, .z = 0, .attr = self.attr };
        self.i += 1;
    }
};

pub const Static = struct {
    coast: *gl.PointStream,
    graticule: *gl.PointStream,
    markers: *gl.PointStream,

    pub fn destroy(self: *Static) void {
        self.coast.destroy();
        self.graticule.destroy();
        self.markers.destroy();
    }

    pub fn bytes(self: *const Static) u64 {
        return self.coast.memoryBytes() + self.graticule.memoryBytes() + self.markers.memoryBytes();
    }

    pub fn points(self: *const Static) u64 {
        return self.coast.capacity + self.graticule.capacity + self.markers.capacity;
    }
};

pub fn build(allocator: std.mem.Allocator, device: anytype) !Static {
    var cc = Counter{};
    walkCoast(&cc, Counter.add);
    var gc = Counter{};
    walkGraticule(&gc, Counter.add);

    const coast = try gl.PointStream.create(allocator, device, .{ .max_points = cc.n, .slots = 2, .label = "Demo.Coast" });
    errdefer coast.destroy();
    const graticule = try gl.PointStream.create(allocator, device, .{ .max_points = gc.n, .slots = 2, .label = "Demo.Graticule" });
    errdefer graticule.destroy();
    const markers = try gl.PointStream.create(allocator, device, .{ .max_points = sim.airports.len + 1, .slots = 2, .label = "Demo.Markers" });
    errdefer markers.destroy();

    {
        const w = coast.acquireWrite().?;
        var f = Filler{ .out = w.points, .attr = 0 };
        walkCoast(&f, Filler.add);
        w.commit(f.i, 1, 0);
    }
    {
        const w = graticule.acquireWrite().?;
        var f = Filler{ .out = w.points, .attr = 0 };
        walkGraticule(&f, Filler.add);
        w.commit(f.i, 1, 0);
    }
    {
        const w = markers.acquireWrite().?;
        for (sim.airports, 0..) |a, i| w.points[i] = .{ .x = a.lon, .y = a.lat, .z = 0, .attr = Point.pack(0, 0, 0) };
        const v = sim.eyjafjalla;
        w.points[sim.airports.len] = .{ .x = v.lon, .y = v.lat, .z = v.vent_m, .attr = Point.pack(0, 0, 1) };
        w.commit(sim.airports.len + 1, 1, 0);
    }
    return .{ .coast = coast, .graticule = graticule, .markers = markers };
}
