//! Custom GPU layer primitive: business code supplies vertex data (via a
//! thread-safe PointStream) and a camera (View); the framework draws it with
//! its own pipeline (depth buffer, sprites, per-record glyphs, or the app's own
//! shaders) inside a UI node and composites it in normal UI order (clip, z,
//! opacity, HiDPI, resize, frame damage, idle gating).
//!
//! Point data never enters the node tree or display list: the display list
//! holds one image item for the anchor node, nothing else.
//!
//! ```zig
//! const layer = try gpu_layer.PointLayer.create(app);
//! const stream = try gpu_layer.PointStream.create(app.allocator, layer.device, .{ .max_points = 1_500_000 });
//! _ = try layer.addDraw(stream, .{ .shape = .round, .color_mode = .turbo, .blend = .additive });
//! // view: v.ref(node_ref, v.image(.{ .style = S.viewport }, layer.textureId()))
//! try layer.bindNode(node_ref.get());
//! // device thread:
//! if (stream.acquireWrite()) |w| { fill(w.points); w.commit(n, seq, ts); }
//! ```
//!
//! A custom material brings its own vertex/fragment shader pair (Metal and HLSL
//! source, see `zenit.addPointShader`); examples/point_cloud draws its globe
//! that way.
pub const types = @import("types.zig");
pub const mat4 = @import("mat4.zig");
pub const slot_ring = @import("slot_ring.zig");
pub const program = @import("program.zig");
pub const PointStream = @import("point_stream.zig").PointStream;
pub const StreamOptions = @import("point_stream.zig").Options;
pub const point_layer = @import("point_layer.zig");
pub const PointLayer = point_layer.PointLayer;
pub const DrawId = point_layer.DrawId;
pub const MaterialId = point_layer.MaterialId;
/// Pixel cases for device probes (tools/point_layer_probe.zig) and app materials' tests.
pub const gpu_cases = @import("gpu_cases.zig");
pub const supported = point_layer.supported;

pub const Point = types.Point;
pub const Shape = types.Shape;
pub const ColorMode = types.ColorMode;
pub const Blend = types.Blend;
pub const DrawStyle = types.DrawStyle;
pub const View = types.View;
pub const LayerStats = types.LayerStats;
pub const Program = program.Program;
pub const Geometry = program.Geometry;
pub const Material = program.Material;

test {
    _ = types;
    _ = mat4;
    _ = slot_ring;
    _ = program;
}
