//! PointLayer: a custom GPU layer that draws point streams with its own
//! pipelines (depth buffer, sprites, per-record glyphs, custom materials) inside
//! a UI node's rectangle, composited in normal UI paint order.
//!
//! Frame flow (UI thread only; device threads touch PointStream only):
//!   1. poll (inside the run loop's frame gate): take newest stream slots,
//!      retire slots whose last reader completed on the GPU. New content flips
//!      the anchor node's image handle, so the node is render-dirty and frame
//!      damage covers exactly the layer rectangle.
//!   2. encode (AppRenderer, before the main pass): if dirty, render into the
//!      layer's own color+depth target at physical-pixel size.
//!   3. main pass: the node's image item samples the target with the UI's own
//!      clip / rounded clip / opacity / z order. Overlays paint above it.
//!   4. submitted: the content is on its way to the screen; remember the frame's
//!      command buffer as the fence for the slots it read.
//!
//! Idle: no new data, no view/style/size change, or no visible anchor node ->
//! no frame, no GPU work.
const std = @import("std");
const gpu = @import("gpu");
const ui = @import("ui");
const types = @import("types.zig");
const renderer_mod = @import("renderer.zig");
const Material = @import("program.zig").Material;
const PointStream = @import("point_stream.zig").PointStream;
const App = @import("../app.zig").App;
const GpuLayerHook = @import("../renderer.zig").GpuLayerHook;
const ImageRenderer = @import("render").ImageRenderer;

pub const Renderer = renderer_mod.Renderer;
pub const MaterialId = renderer_mod.MaterialId;
pub const DrawId = u8;
pub const max_draws = 8;

/// The active GPU backend can render point layers (all real ones do).
pub const supported = switch (gpu.backend_kind) {
    .metal, .d3d12, .d3d11, .vulkan, .opengl => true,
    .null_backend, .record => false,
};

/// Frames a failing encode asks for again before it waits for the next change.
const max_encode_attempts = 3;

const Draw = struct {
    material: MaterialId,
    /// Null for a `.fixed` material.
    stream: ?*PointStream,
    style: types.DrawStyle,
    shown: ?u8 = null,
    shown_count: u32 = 0,
    shown_seq: u64 = 0,
    /// Newest submitted command buffer that read `shown` (queue order makes it
    /// a fence for every earlier read too).
    shown_fence: ?gpu.Backend.CommandBuffer = null,
    frozen: bool = false,

    /// Show the newest published frame. False when there is none.
    fn latch(d: *Draw) !bool {
        const stream = d.stream orelse return false;
        const slot = (try stream.take()) orelse return false;
        d.retireShown(stream);
        const meta = stream.ring.metaOf(slot);
        d.shown = slot;
        d.shown_count = meta.count;
        d.shown_seq = meta.seq;
        return true;
    }

    fn retireShown(d: *Draw, stream: *PointStream) void {
        if (d.shown) |slot| stream.retire(slot, d.shown_fence);
        d.shown = null;
        d.shown_fence = null;
    }

    /// Let go of the stream, without waiting for the GPU.
    fn detach(d: *Draw) void {
        const stream = d.stream orelse return;
        d.retireShown(stream);
        stream.reclaim();
        stream.attached = false;
        d.stream = null;
        d.shown_count = 0;
    }
};

/// What a layer needs from the window it lives in.
pub const Host = struct {
    allocator: std.mem.Allocator,
    cx: *ui.Cx,
    device: *gpu.Backend.Device,
    images: *ImageRenderer,
    hooks: *std.ArrayListUnmanaged(GpuLayerHook),
    hooks_allocator: std.mem.Allocator,
    /// Wakes the window's run loop from a device thread.
    wake: *const fn () void,
};

pub const PointLayer = struct {
    allocator: std.mem.Allocator,
    host: Host,
    /// The device to create this layer's streams on.
    device: *gpu.Backend.Device,
    renderer: Renderer,

    draws: [max_draws]Draw = undefined,
    draw_count: u8 = 0,
    view: types.View = .{},
    uniforms: [renderer_mod.max_uniform_bytes]u8 = undefined,
    uniforms_len: u16 = 0,

    /// Anchor node; resolved on every use, so an unmounted node is just absent.
    node: ?ui.hit.NodeHandle = null,
    /// Two persistent image handles onto the same target: flipping between them
    /// is the content generation the frame-damage fingerprint sees.
    tex_ids: [2]u32 = .{ 0, 0 },
    flip: u1 = 0,
    /// `flip` already differs from the last submitted frame. Flipping again
    /// would return to the handle on screen and hide the change.
    flipped: bool = false,

    color: ?gpu.Backend.Texture = null,
    depth: ?gpu.Backend.Texture = null,
    target_w: u32 = 0,
    target_h: u32 = 0,

    needs_encode: bool = true,
    /// Encodes that failed, and frames tried, since the last change.
    encode_failures: u8 = 0,
    attempts: u8 = 0,
    /// This frame's command buffer renders the layer (cleared on submission).
    encoded: bool = false,
    stats_: types.LayerStats = .{},

    /// Destroy the layer before its app.
    pub fn create(app: *App) !*PointLayer {
        if (comptime !supported) return error.GpuLayerUnsupportedBackend;
        const renderer = app.appRenderer() orelse return error.GpuLayerUnsupportedBackend;
        return createOn(.{
            .allocator = app.allocator,
            .cx = app.cx,
            .device = renderer.device,
            .images = &renderer.image_renderer,
            .hooks = &renderer.gpu_layers,
            .hooks_allocator = renderer.allocator,
            .wake = App.wakeFromAnyThread,
        });
    }

    pub fn createOn(host: Host) !*PointLayer {
        const allocator = host.allocator;
        const self = try allocator.create(PointLayer);
        errdefer allocator.destroy(self);
        self.* = .{
            .allocator = allocator,
            .host = host,
            .device = host.device,
            .renderer = try Renderer.init(allocator, host.device),
        };
        errdefer self.renderer.deinit();
        try self.ensureTargets(1, 1);
        errdefer self.destroyTargets();
        const images = host.images;
        const binding = self.color.?.binding();
        self.tex_ids[0] = try images.registerBorrowedTexture(binding, 1, 1);
        errdefer images.unloadTexture(self.tex_ids[0]);
        self.tex_ids[1] = try images.registerBorrowedTexture(binding, 1, 1);
        errdefer images.unloadTexture(self.tex_ids[1]);
        try host.hooks.append(host.hooks_allocator, .{ .ctx = self, .encode = encodeHook, .submitted = submittedHook });
        errdefer _ = host.hooks.pop();
        try host.cx.addFrameSource(.{ .ctx = self, .poll = pollHook });
        return self;
    }

    /// Detach from the app and free GPU resources. Streams stay alive (the
    /// caller owns them).
    pub fn destroy(self: *PointLayer) void {
        self.host.cx.removeFrameSource(self);
        const hooks = self.host.hooks;
        for (hooks.items, 0..) |h, i| if (h.ctx == @as(*anyopaque, self)) {
            _ = hooks.orderedRemove(i);
            break;
        };
        for (self.draws[0..self.draw_count]) |*d| d.detach();
        if (self.anchor()) |n| if (self.ownsImage(n)) n.setImage(null);
        for (self.tex_ids) |id| self.host.images.unloadTexture(id);
        self.destroyTargets();
        self.renderer.deinit();
        self.allocator.destroy(self);
    }

    // ------------------------------------------------------------------ API --

    /// Image handle to show this layer: put it on a node (`v.image(.., id)`) and
    /// call `bindNode` with that node after mount.
    pub fn textureId(self: *const PointLayer) u32 {
        return self.tex_ids[self.flip];
    }

    /// Anchor node whose content box the layer fills. Bind again after the node
    /// was mounted anew; while it is gone the layer does no work.
    pub fn bindNode(self: *PointLayer, node: ?*ui.Node) !void {
        self.node = if (node) |n|
            .{ .id = n.id, .generation = try self.host.cx.node_registry.trackGeneration(n) }
        else
            null;
        self.showOn(node);
        self.invalidate();
    }

    fn anchor(self: *const PointLayer) ?*ui.Node {
        return self.host.cx.node_registry.resolveTracked(self.node orelse return null);
    }

    fn ownsImage(self: *const PointLayer, node: *ui.Node) bool {
        const image = node.getImage() orelse return false;
        return image.texture_id == self.tex_ids[0] or image.texture_id == self.tex_ids[1];
    }

    /// Point the node at the current handle, keeping its other image properties.
    fn showOn(self: *const PointLayer, node: ?*ui.Node) void {
        const n = node orelse return;
        var image = n.getImage() orelse ui.ImageProps{ .texture_id = undefined };
        image.texture_id = self.textureId();
        n.setImage(image);
    }

    /// Draw `stream` with a built-in shape.
    pub fn addDraw(self: *PointLayer, stream: *PointStream, style: types.DrawStyle) !DrawId {
        return self.addDrawInner(null, stream, style);
    }

    /// Compile a custom material for this layer. Its entry names must outlive
    /// the layer (string literals).
    pub fn addMaterial(self: *PointLayer, material: Material) !MaterialId {
        return self.renderer.addMaterial(material);
    }

    /// Draw with a custom material; `stream` is null for `.fixed` geometry.
    /// `style.shape` is ignored, everything else reaches the shader.
    pub fn addMaterialDraw(self: *PointLayer, material: MaterialId, stream: ?*PointStream, style: types.DrawStyle) !DrawId {
        const fixed = self.renderer.materials.items[@backingInt(material)].desc.geometry == .fixed;
        if (fixed != (stream == null)) return error.MaterialStreamMismatch;
        return self.addDrawInner(material, stream, style);
    }

    fn addDrawInner(self: *PointLayer, material: ?MaterialId, stream: ?*PointStream, style: types.DrawStyle) !DrawId {
        if (self.draw_count == max_draws) return error.TooManyDraws;
        if (stream) |s| try self.attach(s);
        const id = self.draw_count;
        self.draws[id] = .{ .material = material orelse .ofShape(style.shape), .stream = stream, .style = style };
        self.draw_count += 1;
        self.invalidate();
        return id;
    }

    fn attach(self: *PointLayer, stream: *PointStream) !void {
        if (stream.attached) return error.PointStreamInUse;
        stream.attached = true;
        // The producer may be running already.
        stream.wake.store(self.host.wake, .release);
    }

    /// Point a draw at another stream (e.g. a different capacity tier). The
    /// caller may destroy the old one; frames in flight keep its storage alive.
    pub fn replaceStream(self: *PointLayer, id: DrawId, stream: *PointStream) !void {
        const d = &self.draws[id];
        if (d.stream == null) return error.MaterialStreamMismatch;
        try self.attach(stream);
        d.detach();
        d.* = .{ .material = d.material, .stream = stream, .style = d.style, .frozen = d.frozen };
        self.invalidate();
    }

    pub fn setStyle(self: *PointLayer, id: DrawId, style: types.DrawStyle) void {
        const d = &self.draws[id];
        if (std.meta.eql(d.style, style)) return;
        if (d.material == MaterialId.ofShape(d.style.shape)) d.material = .ofShape(style.shape);
        d.style = style;
        self.invalidate();
    }

    pub fn drawStyle(self: *const PointLayer, id: DrawId) types.DrawStyle {
        return self.draws[id].style;
    }

    /// Freeze a draw on its current frame (pause). The device keeps publishing;
    /// the frozen slot stays pinned, the view stays interactive.
    pub fn setFrozen(self: *PointLayer, id: DrawId, frozen: bool) void {
        self.draws[id].frozen = frozen;
        if (!frozen) self.host.cx.needs_redraw = true;
    }

    pub fn setView(self: *PointLayer, view: types.View) void {
        if (std.meta.eql(self.view, view)) return;
        self.view = view;
        self.invalidate();
    }

    pub fn getView(self: *const PointLayer) types.View {
        return self.view;
    }

    /// Constants for custom materials (buffer slot 2 of both stages): the bytes
    /// of an `extern struct` laid out in 16-byte rows.
    pub fn setUniforms(self: *PointLayer, bytes: []const u8) !void {
        if (bytes.len > self.uniforms.len) return error.UniformsTooLarge;
        if (bytes.len % 16 != 0) return error.UniformsNotPadded;
        if (std.mem.eql(u8, self.uniforms[0..self.uniforms_len], bytes)) return;
        @memcpy(self.uniforms[0..bytes.len], bytes);
        self.uniforms_len = @intCast(bytes.len);
        self.invalidate();
    }

    /// Count/seq of the frame currently displayed by a draw.
    pub fn shownFrame(self: *const PointLayer, id: DrawId) struct { count: u32, seq: u64 } {
        return .{ .count = self.draws[id].shown_count, .seq = self.draws[id].shown_seq };
    }

    pub fn stats(self: *const PointLayer) types.LayerStats {
        return self.stats_;
    }

    /// Mark the layer for re-render and the anchor node render-dirty (new
    /// image generation -> frame damage = layer rect).
    pub fn invalidate(self: *PointLayer) void {
        self.needs_encode = true;
        self.encode_failures = 0;
        self.attempts = 0;
        if (!self.flipped) {
            self.flip +%= 1;
            self.flipped = true;
        }
        self.showOn(self.anchor());
        self.host.cx.needs_redraw = true;
    }

    // ---------------------------------------------------------------- hooks --

    /// Logical size of the anchor's content box; null while nothing is visible.
    fn visibleSize(self: *const PointLayer) ?[2]f32 {
        const node = self.anchor() orelse return null;
        // Displayed and under the window root (a detached node may be kept alive).
        if (!node.isDisplayedInTree()) return null;
        var top: *const ui.Node = node;
        while (top.parent) |parent| top = parent;
        if (top != self.host.cx.root) return null;
        const r = node.rectFromWorldOrFallback();
        const ins = node.style.contentInsets();
        const w = r.w - ins.left - ins.right;
        const h = r.h - ins.top - ins.bottom;
        return if (w >= 1 and h >= 1) .{ w, h } else null;
    }

    fn pollHook(ctx: *anyopaque) bool {
        const self: *PointLayer = @ptrCast(@alignCast(ctx));
        return self.poll();
    }

    fn poll(self: *PointLayer) bool {
        for (self.draws[0..self.draw_count]) |*d| if (d.stream) |stream| stream.reclaim();
        // Nothing to show on: leave new frames in the mailbox (the newest wins)
        // and ask for none. Layout making the node visible is itself a frame,
        // and the poll after it picks the stream up.
        if (self.visibleSize() == null) return false;
        var changed = false;
        for (self.draws[0..self.draw_count]) |*d| {
            if (d.frozen) continue;
            const latched = d.latch() catch |err| {
                std.log.scoped(.gpu_layer).warn("point stream upload failed: {s}", .{@errorName(err)});
                continue;
            };
            if (!latched) continue;
            self.stats_.frames_taken += 1;
            changed = true;
        }
        if (changed) self.invalidate();
        return self.needs_encode and self.attempts < max_encode_attempts;
    }

    fn submittedHook(ctx: *anyopaque, cmd: *const gpu.Backend.CommandBuffer, accepted: bool) void {
        const self: *PointLayer = @ptrCast(@alignCast(ctx));
        if (!self.encoded) return;
        self.encoded = false;
        if (accepted) {
            self.needs_encode = false;
            self.flipped = false;
            self.attempts = 0;
        }
        for (self.draws[0..self.draw_count]) |*d| {
            if (d.shown == null) continue;
            if (d.shown_fence) |*f| f.deinit();
            d.shown_fence = cmd.retained();
        }
    }

    fn encodeHook(ctx: *anyopaque, encoder: *gpu.Backend.CommandEncoder, scale: f32) void {
        const self: *PointLayer = @ptrCast(@alignCast(ctx));
        // An earlier frame that was encoded but never submitted is encoded anew.
        self.encoded = false;
        self.encode(encoder, scale) catch |err| {
            self.needs_encode = true;
            self.encode_failures +|= 1;
            std.log.scoped(.gpu_layer).warn("point layer encode failed: {s}", .{@errorName(err)});
        };
    }

    fn encode(self: *PointLayer, encoder: *gpu.Backend.CommandEncoder, scale: f32) !void {
        const size = self.visibleSize() orelse return;
        const px_scale = scale * std.math.clamp(self.view.render_scale, 0.25, 1);
        const pw: u32 = @intFromFloat(@ceil(size[0] * px_scale));
        const ph: u32 = @intFromFloat(@ceil(size[1] * px_scale));
        const resized = pw != self.target_w or ph != self.target_h;
        if (!self.needs_encode and !resized) return;
        if (self.encode_failures >= max_encode_attempts) return;
        // Pending until a frame with this picture was submitted.
        self.needs_encode = true;
        self.attempts +|= 1;
        const io = self.host.cx.io;
        const t0 = @import("zenit_time").monotonicTimestamp(io);
        if (resized) {
            try self.ensureTargets(pw, ph);
            const binding = self.color.?.binding();
            for (self.tex_ids) |id| try self.host.images.rebindBorrowedTexture(id, binding, pw, ph);
        }

        var inputs: [max_draws]renderer_mod.DrawInput = undefined;
        var n_inputs: usize = 0;
        for (self.draws[0..self.draw_count]) |*d| {
            inputs[n_inputs] = .{ .material = d.material, .count = d.shown_count, .style = d.style };
            if (d.stream) |stream| inputs[n_inputs].buffer = &stream.buffers[d.shown orelse continue];
            n_inputs += 1;
        }
        const drawn = try self.renderer.render(encoder, .{
            .color = self.color.?.binding(),
            .depth = self.depth.?.binding(),
            .width = pw,
            .height = ph,
            .scale = px_scale,
            .view = self.view,
            .uniforms = self.uniforms[0..self.uniforms_len],
            .draws = inputs[0..n_inputs],
        });

        self.encoded = true;
        self.encode_failures = 0;
        self.stats_.renders += 1;
        self.stats_.points_drawn = drawn;
        self.stats_.encode_us = @intCast(@max(0, @divTrunc(@import("zenit_time").monotonicTimestamp(io) - t0, 1000)));
    }

    // -------------------------------------------------------------- targets --

    fn ensureTargets(self: *PointLayer, w: u32, h: u32) !void {
        // New textures first: on failure the old (still registered) ones stay valid.
        var color = try self.device.createTexture(self.allocator, .{
            .label = "Zenit.PointLayer.Color",
            .size = .{ .width = w, .height = h },
            .format = gpu.color_format,
            .usage = .{ .render_attachment = true, .texture_binding = true },
        });
        errdefer color.destroy();
        const depth = try self.device.createTexture(self.allocator, .{
            .label = "Zenit.PointLayer.Depth",
            .size = .{ .width = w, .height = h },
            .format = renderer_mod.depth_format,
            .usage = .{ .render_attachment = true },
            // Cleared and discarded inside the pass: on-chip only where supported.
            .memory = .transient,
        });
        self.destroyTargets();
        self.color = color;
        self.depth = depth;
        self.target_w = w;
        self.target_h = h;
        self.stats_.target_width = w;
        self.stats_.target_height = h;
        // The transient depth buffer is memoryless on Apple GPUs.
        const bytes_per_pixel: u64 = if (gpu.backend_kind == .metal) 4 else 8;
        self.stats_.target_bytes = @as(u64, w) * h * bytes_per_pixel;
    }

    fn destroyTargets(self: *PointLayer) void {
        if (self.color) |*t| t.destroy();
        if (self.depth) |*t| t.destroy();
        self.color = null;
        self.depth = null;
    }
};
