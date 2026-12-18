//! Geographic projection math of the demo, shared by its globe shader and the
//! CPU (picking, labels, tests). Every formula here has a 1:1 twin in
//! shaders/globe.metal and shaders/globe.hlsl; keep them in sync.
//!
//! Units: the sphere has radius 1 (one Earth radius). Projected map
//! coordinates are in the same unit (radians of arc), so globe and map share a
//! scale and can be morphed into each other.
const std = @import("std");

pub const earth_radius_m: f64 = 6_371_008.8;

/// Murdoch III conic projection (spherical, PROJ `+proj=murd3`).
///
/// Equidistant along meridians (rho = rho_c - phi) with the cone constant chosen
/// so the zone between the two standard parallels keeps its true total area.
pub const Murdoch = struct {
    n: f32,
    rho_c: f32,
    rho_0: f32,
    lon0: f32,

    /// Standard parallels `lat1`/`lat2`, origin latitude `lat0`, central meridian
    /// `lon0` (degrees). lat1 != lat2, same hemisphere, not symmetric about the equator.
    pub fn init(lat1_deg: f32, lat2_deg: f32, lat0_deg: f32, lon0_deg: f32) Murdoch {
        const p1: f64 = std.math.degreesToRadians(@as(f64, lat1_deg));
        const p2: f64 = std.math.degreesToRadians(@as(f64, lat2_deg));
        const sig = 0.5 * (p1 + p2);
        const del = 0.5 * (p2 - p1);
        const rho_c = del / (@tan(sig) * @tan(del)) + sig;
        const n = @sin(sig) * @sin(del) * @tan(del) / (del * del);
        return .{
            .n = @floatCast(n),
            .rho_c = @floatCast(rho_c),
            .rho_0 = @floatCast(rho_c - std.math.degreesToRadians(@as(f64, lat0_deg))),
            .lon0 = std.math.degreesToRadians(lon0_deg),
        };
    }

    /// Forward projection: lon/lat in radians -> map x/y (unit sphere).
    pub fn forward(self: Murdoch, lon: f32, lat: f32) [2]f32 {
        var dl = lon - self.lon0;
        // Wrap to (-pi, pi] so the cut sits opposite the central meridian.
        if (dl > std.math.pi) dl -= 2 * std.math.pi;
        if (dl < -std.math.pi) dl += 2 * std.math.pi;
        const rho = self.rho_c - lat;
        const theta = self.n * dl;
        return .{ rho * @sin(theta), self.rho_0 - rho * @cos(theta) };
    }

    /// Inverse projection (map x/y -> lon/lat radians). Used for picking.
    pub fn inverse(self: Murdoch, x: f32, y: f32) [2]f32 {
        const dy = self.rho_0 - y;
        var rho = @sqrt(x * x + dy * dy);
        var xx = x;
        var yy = dy;
        if (self.n < 0) {
            rho = -rho;
            xx = -xx;
            yy = -yy;
        }
        const theta = std.math.atan2(xx, yy);
        return .{ theta / self.n + self.lon0, self.rho_c - rho };
    }
};

/// Unit-sphere position (y up, lon 0 / lat 0 at +z) for lon/lat radians, radius r.
pub fn spherePoint(lon: f32, lat: f32, r: f32) [3]f32 {
    const cl = @cos(lat);
    return .{ r * cl * @sin(lon), r * @sin(lat), r * cl * @cos(lon) };
}

// --------------------------------------------------------------------------
// Tests
// --------------------------------------------------------------------------

const testing = std.testing;
const deg = std.math.degreesToRadians;

test "murdoch III: meridians are true length (equidistant)" {
    const m = Murdoch.init(25, 55, 40, 105);
    // Distance along the central meridian between lat 30 and 50 = 20 degrees of arc.
    const a = m.forward(deg(@as(f32, 105)), deg(@as(f32, 30)));
    const b = m.forward(deg(@as(f32, 105)), deg(@as(f32, 50)));
    const d = @sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]));
    try testing.expectApproxEqAbs(deg(@as(f32, 20)), d, 1e-5);
    // Origin latitude on the central meridian maps to y = 0, x = 0.
    const o = m.forward(deg(@as(f32, 105)), deg(@as(f32, 40)));
    try testing.expectApproxEqAbs(@as(f32, 0), o[0], 1e-6);
    try testing.expectApproxEqAbs(@as(f32, 0), o[1], 1e-6);
}

test "murdoch III: zone between the standard parallels keeps its true area" {
    const lat1: f64 = 25;
    const lat2: f64 = 55;
    const m = Murdoch.init(@floatCast(lat1), @floatCast(lat2), 40, 0);
    const p1 = deg(lat1);
    const p2 = deg(lat2);
    const r1: f64 = m.rho_c - @as(f32, @floatCast(p1));
    const r2: f64 = m.rho_c - @as(f32, @floatCast(p2));
    // Annular sector of angle 2*pi*n.
    const map_area = std.math.pi * @as(f64, m.n) * (r1 * r1 - r2 * r2);
    const true_area = 2 * std.math.pi * (@sin(p2) - @sin(p1));
    try testing.expectApproxEqRel(true_area, map_area, 1e-5);
}

test "murdoch III: inverse undoes forward" {
    const m = Murdoch.init(20, 60, 40, 100);
    for ([_][2]f32{ .{ 80, 30 }, .{ 120, 45 }, .{ 100, 10 }, .{ 140, 65 }, .{ -170, 50 } }) |ll| {
        const xy = m.forward(deg(ll[0]), deg(ll[1]));
        const back = m.inverse(xy[0], xy[1]);
        var lon = std.math.radiansToDegrees(back[0]);
        if (lon > 180) lon -= 360;
        if (lon < -180) lon += 360;
        try testing.expectApproxEqAbs(ll[0], lon, 1e-2);
        try testing.expectApproxEqAbs(ll[1], std.math.radiansToDegrees(back[1]), 1e-2);
    }
}
