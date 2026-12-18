//! The demo's custom point layer material: geographic records on a globe that
//! morphs into a Murdoch III map (shaders/globe.metal, shaders/globe.hlsl).
const std = @import("std");
const gl = @import("zenit_app").gpu_layer;
const geo = @import("geo.zig");
const mat4 = gl.mat4;

const program: gl.Program = .of(@import("globe_shader"));

/// Color ramp of the ash plume: dark brown to pale yellow, faint when low.
pub const ash: gl.ColorMode = .custom(0);

/// Twin of `Globe` in the shaders.
pub const Uniforms = extern struct {
    model: mat4.Mat4,
    murdoch: [4]f32,
    map_center: [2]f32,
    map_scale: f32,
    morph: f32,
    /// xyz = camera, w = altitude scale (globe radii per meter).
    eye: [4]f32,
    ocean_color: [4]f32,
    atmosphere_color: [4]f32,
};

comptime {
    std.debug.assert(@sizeOf(Uniforms) == 144);
}

pub const Camera = struct {
    /// Geographic point at the center of the view (degrees).
    center_lon: f32,
    center_lat: f32,
    /// Distance of the eye from the globe's center, in globe radii.
    distance: f32,
    /// 0 = globe, 1 = map.
    morph: f32 = 0,
    murdoch: geo.Murdoch,
    /// Vertical exaggeration (1 = true scale).
    alt_exaggeration: f32 = 1,
    ocean_color: [4]f32 = .{ 0.05, 0.13, 0.24, 1 },
    atmosphere_color: [4]f32 = .{ 0.35, 0.6, 1.0, 0.9 },
};

pub fn uniforms(c: Camera) Uniforms {
    const deg = std.math.pi / 180.0;
    const m = c.murdoch;
    return .{
        .model = mat4.mul(mat4.rotationX(c.center_lat * deg), mat4.rotationY(-c.center_lon * deg)),
        .murdoch = .{ m.n, m.rho_c, m.rho_0, m.lon0 },
        .map_center = m.forward(c.center_lon * deg, c.center_lat * deg),
        .map_scale = 1,
        .morph = std.math.clamp(c.morph, 0, 1),
        .eye = .{ 0, 0, c.distance, @floatCast(@as(f64, c.alt_exaggeration) / geo.earth_radius_m) },
        .ocean_color = c.ocean_color,
        .atmosphere_color = c.atmosphere_color,
    };
}

pub const Materials = struct {
    points: gl.MaterialId,
    round: gl.MaterialId,
    arrows: gl.MaterialId,
    /// The globe itself; draw it first, with `.blend = .alpha_depth`.
    backdrop: gl.MaterialId,

    /// `target` is a PointLayer or (in tests) its Renderer.
    pub fn add(target: anytype) !Materials {
        return .{
            .points = try target.addMaterial(material("globe_points_vs", "globe_points_fs", .sprite)),
            .round = try target.addMaterial(material("globe_points_vs", "globe_round_fs", .sprite)),
            .arrows = try target.addMaterial(material("globe_arrows_vs", "globe_arrows_fs", .{ .vertices = 3 })),
            .backdrop = try target.addMaterial(material("globe_backdrop_vs", "globe_backdrop_fs", .{ .fixed = 3 })),
        };
    }

    fn material(vertex: []const u8, fragment: []const u8, geometry: gl.Geometry) gl.Material {
        return .{ .program = program, .vertex = vertex, .fragment = fragment, .geometry = geometry, .uniform_size = @sizeOf(Uniforms) };
    }
};
