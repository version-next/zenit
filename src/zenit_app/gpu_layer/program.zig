//! Shader programs of the point layer: the built-in shapes and the materials an
//! application brings. A program is Metal source, HLSL source or (Linux) a
//! manifest of shaders compiled at build time, whichever the active backend
//! consumes; `zenit.addPointShader` in build.zig produces the module that
//! carries it.
const gpu = @import("gpu");
const shader_sources = @import("render").shader_sources;

pub const is_linux = gpu.backend_kind == .vulkan or gpu.backend_kind == .opengl;

const Entries = if (is_linux) []const gpu.Backend.shaders.Entry else void;

pub const Program = struct {
    /// Complete shader source, or the built-in program's token on Linux.
    source: []const u8 = "",
    entries: Entries = if (is_linux) &.{} else {},

    pub const builtin: Program = .{ .source = shader_sources.point_layer };

    /// The program of a module made by `zenit.addPointShader`.
    pub fn of(comptime shader_module: type) Program {
        if (comptime is_linux) return .{ .entries = comptime gpu.Backend.shaders.adaptEntries(shader_module.entries) };
        return .{ .source = comptime shader_sources.point_layer_prelude ++ shader_module.source };
    }

    pub fn load(self: Program, device: *gpu.Backend.Device) !gpu.Backend.ShaderModule {
        if (comptime is_linux) {
            if (self.entries.len != 0) return gpu.Backend.ShaderModule.initFromEntries(device, self.entries);
        }
        return gpu.Backend.ShaderModule.initFromSource(device, self.source);
    }

    pub fn eql(a: Program, b: Program) bool {
        if (comptime is_linux) {
            if (a.entries.ptr != b.entries.ptr or a.entries.len != b.entries.len) return false;
        }
        return a.source.ptr == b.source.ptr and a.source.len == b.source.len;
    }
};

/// How a material's vertex shader turns records into triangles. Without point
/// sprites (every backend but Metal) sprites arrive as six vertices per record.
pub const Geometry = union(enum) {
    /// One screen-aligned square per record.
    sprite,
    /// `n` vertices per record: record = vertex id / n.
    vertices: u32,
    /// `n` vertices, no stream (a backdrop, a grid the shader generates).
    fixed: u32,
};

pub const Material = struct {
    program: Program,
    vertex: []const u8,
    fragment: []const u8,
    geometry: Geometry = .sprite,
    /// Bytes of `PointLayer.setUniforms` the shader reads (0 = none). Drawing
    /// before that many were set is an error instead of undefined shader input.
    uniform_size: u32 = 0,
};
