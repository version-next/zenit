//! Backend half of the point layer: material pipelines plus one offscreen pass.
//! Usable without an App (the GPU integration tests render through it).
const std = @import("std");
const gpu = @import("gpu");
const types = @import("types.zig");
const program_mod = @import("program.zig");

const Program = program_mod.Program;
const Material = program_mod.Material;
const Backend = gpu.Backend;

pub const depth_format: gpu.TextureFormat = .depth32_float;
/// Bytes `PointLayer.setUniforms` accepts.
pub const max_uniform_bytes = 1024;

const blend_count = std.enums.values(types.Blend).len;

/// Buffer slots shared by every material's shaders. The constants come first:
/// Direct3D 11 has three constant buffer registers per binding group.
const slot = struct {
    const layer = 0;
    const draw = 1;
    const app = 2;
    const points = 3;
};

pub const MaterialId = enum(u8) {
    square = 0,
    round = 1,
    arrow = 2,
    _,

    pub fn ofShape(shape: types.Shape) MaterialId {
        return switch (shape) {
            .square => .square,
            .round => .round,
            .arrow => .arrow,
        };
    }
};

const builtin_materials = [_]Material{
    .{ .program = .builtin, .vertex = "pl_points_vs", .fragment = "pl_points_fs" },
    .{ .program = .builtin, .vertex = "pl_points_vs", .fragment = "pl_points_round_fs" },
    .{ .program = .builtin, .vertex = "pl_arrows_vs", .fragment = "pl_arrows_fs", .geometry = .{ .vertices = 3 } },
};

const Module = struct { program: Program, module: Backend.ShaderModule };

const Compiled = struct {
    desc: Material,
    vertex: Backend.ShaderFunction,
    fragment: Backend.ShaderFunction,
    /// One per blend, built when a draw first needs it.
    pipelines: [blend_count]?Backend.RenderPipeline = @splat(null),
};

pub const DrawInput = struct {
    material: MaterialId,
    /// Null for a `.fixed` material.
    buffer: ?*const Backend.Buffer = null,
    count: u32 = 0,
    style: types.DrawStyle = .{},
};

pub const Pass = struct {
    color: Backend.TextureBinding,
    depth: Backend.TextureBinding,
    /// Target size in pixels and device pixels per logical pixel.
    width: u32,
    height: u32,
    scale: f32,
    view: types.View,
    /// Application bytes for custom materials (slot 2).
    uniforms: []const u8 = &.{},
    draws: []const DrawInput,
};

pub const Renderer = struct {
    allocator: std.mem.Allocator,
    device: *Backend.Device,
    modules: std.ArrayListUnmanaged(Module) = .empty,
    materials: std.ArrayListUnmanaged(Compiled) = .empty,

    pub fn init(allocator: std.mem.Allocator, device: *Backend.Device) !Renderer {
        var self: Renderer = .{ .allocator = allocator, .device = device };
        errdefer self.deinit();
        for (builtin_materials) |material| _ = try self.addMaterial(material);
        return self;
    }

    pub fn deinit(self: *Renderer) void {
        for (self.materials.items) |*m| {
            for (&m.pipelines) |*p| if (p.*) |*pipeline| pipeline.deinit();
            m.vertex.deinit();
            m.fragment.deinit();
        }
        self.materials.deinit(self.allocator);
        for (self.modules.items) |*m| m.module.deinit();
        self.modules.deinit(self.allocator);
    }

    /// Entry names in `desc` must outlive the renderer (string literals).
    pub fn addMaterial(self: *Renderer, desc: Material) !MaterialId {
        if (self.materials.items.len > std.math.maxInt(u8)) return error.TooManyMaterials;
        if (desc.uniform_size > max_uniform_bytes) return error.UniformsTooLarge;
        switch (desc.geometry) {
            .sprite => {},
            .vertices, .fixed => |n| if (n == 0) return error.InvalidGeometry,
        }
        const module = try self.moduleFor(desc.program);
        var vertex = try module.getFunction(desc.vertex);
        errdefer vertex.deinit();
        var fragment = try module.getFunction(desc.fragment);
        errdefer fragment.deinit();
        const id: MaterialId = @fromBackingInt(@as(u8, @intCast(self.materials.items.len)));
        try self.materials.append(self.allocator, .{ .desc = desc, .vertex = vertex, .fragment = fragment });
        return id;
    }

    /// A program's entries share one compiled module.
    fn moduleFor(self: *Renderer, program: Program) !*Backend.ShaderModule {
        for (self.modules.items) |*m| if (m.program.eql(program)) return &m.module;
        try self.modules.ensureUnusedCapacity(self.allocator, 1);
        self.modules.appendAssumeCapacity(.{ .program = program, .module = try program.load(self.device) });
        return &self.modules.items[self.modules.items.len - 1].module;
    }

    fn pipelineFor(self: *Renderer, m: *Compiled, blend: types.Blend) !*const Backend.RenderPipeline {
        const entry = &m.pipelines[@backingInt(blend)];
        if (entry.* == null) {
            const premultiplied: Backend.BlendState = .{ .source_rgb = .one, .destination_rgb = .one_minus_src_alpha, .source_alpha = .one, .destination_alpha = .one_minus_src_alpha };
            entry.* = try Backend.createRenderPipeline(self.device, .{
                .vertex_function = &m.vertex,
                .fragment_function = &m.fragment,
                .color_attachment_formats = &.{gpu.color_format},
                .depth_attachment_format = depth_format,
                .depth_state = .{
                    .compare = .less,
                    .write_enabled = blend == .opaque_depth or blend == .alpha_depth,
                },
                .blend_state = switch (blend) {
                    .opaque_depth => null,
                    .alpha, .alpha_depth => premultiplied,
                    .additive => .{ .source_rgb = .one, .destination_rgb = .one, .source_alpha = .zero, .destination_alpha = .one },
                },
            });
        }
        return &entry.*.?;
    }

    /// Encode one pass: clear, then every visible draw in order. Returns the
    /// number of records drawn.
    pub fn render(self: *Renderer, encoder: *Backend.CommandEncoder, p: Pass) !u64 {
        // Everything that can fail comes before the pass opens.
        for (p.draws) |d| {
            if (!d.style.visible) continue;
            const m = &self.materials.items[@backingInt(d.material)];
            if (p.uniforms.len < m.desc.uniform_size) return error.MaterialUniformsMissing;
            if (m.desc.geometry != .fixed and d.buffer == null) return error.MaterialNeedsStream;
            _ = try self.pipelineFor(m, d.style.blend);
        }

        var color_view = p.color.createView();
        defer color_view.destroy();
        var depth_view = p.depth.createView();
        defer depth_view.destroy();
        const cc = p.view.clear_color;
        gpu.setPassTag(.gpu_layer);
        defer gpu.setPassTag(.other);
        var pass = try encoder.beginRenderPass(.{
            .label = "Zenit.PointLayer",
            .color_attachments = &.{.{
                .view = color_view,
                .load_op = .clear,
                .store_op = .store,
                .clear_value = .{ .r = cc[0], .g = cc[1], .b = cc[2], .a = cc[3] },
            }},
            .depth_stencil_attachment = .{
                .view = depth_view,
                .depth_load_op = .clear,
                .depth_store_op = .discard,
                .depth_clear_value = 1.0,
            },
        });
        defer pass.end();
        pass.setViewport(0, 0, @floatFromInt(p.width), @floatFromInt(p.height), 0, 1);

        const lu = types.layerUniforms(p.view, .{ @floatFromInt(p.width), @floatFromInt(p.height) }, p.scale);
        setBytes(&pass, slot.layer, std.mem.asBytes(&lu));
        if (p.uniforms.len != 0) setBytes(&pass, slot.app, p.uniforms);

        var drawn: u64 = 0;
        for (p.draws) |d| {
            if (!d.style.visible) continue;
            const m = &self.materials.items[@backingInt(d.material)];
            const stride = @max(1, d.style.stride);
            const n = d.count / stride + @intFromBool(d.count % stride != 0);
            if (n == 0 and m.desc.geometry != .fixed) continue;
            pass.setPipeline(&m.pipelines[@backingInt(d.style.blend)].?);
            const du = types.drawUniforms(d.style);
            setBytes(&pass, slot.draw, std.mem.asBytes(&du));
            switch (m.desc.geometry) {
                .sprite => {
                    pass.setVertexBuffer(slot.points, d.buffer.?, 0);
                    if (comptime gpu.has_point_sprites) pass.drawPoints(n, 0) else pass.draw(6 * n, 1, 0, 0);
                    drawn += n;
                },
                .vertices => |k| {
                    pass.setVertexBuffer(slot.points, d.buffer.?, 0);
                    pass.draw(k * n, 1, 0, 0);
                    drawn += n;
                },
                .fixed => |k| pass.draw(k, 1, 0, 0),
            }
        }
        return drawn;
    }

    /// Both stages: the Vulkan and OpenGL encoders bind one buffer per slot.
    fn setBytes(pass: *Backend.RenderPass, index: u32, bytes: []const u8) void {
        pass.setVertexBytes(index, bytes);
        pass.setFragmentBytes(index, bytes);
    }
};
