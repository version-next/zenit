extern fn macos_caret_native_signature(*anyopaque) u64;
extern fn macos_caret_native_ready(*anyopaque) c_int;
extern fn macos_caret_handoff_begin(*anyopaque) void;
extern fn macos_caret_handoff_end(*anyopaque) void;
extern fn macos_caret_patch_show(*anyopaque, c_int) void;
extern fn metal_glass_clock_trace_enabled() bool;
extern fn metal_glass_clock_trace_host_time() f64;
extern fn metal_glass_clock_trace_line([*]const u8, usize) void;

/// Run-loop wait while a harness scroll stream runs. Default: until the next
/// event is due, like a real wheel event waking the loop. ZENIT_E2E_STREAM_WAKE
/// =fixed4 restores the old 4 ms poll, =vsync leaves waking to frames (events
/// coalesce per frame) for measuring how much the wake rate costs.
fn streamWakeMs(delay_ns: u64) u32 {
    const S = struct {
        var mode: ?u8 = null;
    };
    if (S.mode == null) {
        const v = @import("zenit_environment").getBorrowed("ZENIT_E2E_STREAM_WAKE") orelse "";
        S.mode = if (std.mem.eql(u8, v, "fixed4")) 1 else if (std.mem.eql(u8, v, "vsync")) 2 else 0;
    }
    return switch (S.mode.?) {
        1 => 4,
        2 => 16,
        else => @intCast(@max(1, (delay_ns + std.time.ns_per_ms - 1) / std.time.ns_per_ms)),
    };
}

/// The pump wait while a harness scroll stream may be due: never past the
/// stream's next event (null: no stream), and a non-blocking pump stays one.
fn pumpTimeoutWithStream(timeout_ms: u32, stream_delay_ns: ?u64) u32 {
    const delay = stream_delay_ns orelse return timeout_ms;
    if (timeout_ms == 0) return 0;
    return @min(timeout_ms, streamWakeMs(delay));
}

test "pump wait ends when the next harness stream event is due" {
    try std.testing.expectEqual(@as(u32, 16), pumpTimeoutWithStream(16, null));
    try std.testing.expectEqual(@as(u32, 4), pumpTimeoutWithStream(16, 3_200_000));
    try std.testing.expectEqual(@as(u32, 1), pumpTimeoutWithStream(16, 0));
    try std.testing.expectEqual(@as(u32, 9), pumpTimeoutWithStream(9, 40_000_000));
    try std.testing.expectEqual(@as(u32, 0), pumpTimeoutWithStream(0, 3_200_000));
}

/// Pacing traces: a natively flipped caret shows at its CA commit.
fn traceCaretFlip(visible: bool) void {
    if (comptime gpu.backend_kind != .metal) return;
    if (!metal_glass_clock_trace_enabled()) return;
    var line: [128]u8 = undefined;
    const text = std.fmt.bufPrint(&line, "{{\"kind\":\"caret\",\"visible\":{},\"path\":\"flip\",\"host_time\":{d:.9}}}", .{ visible, metal_glass_clock_trace_host_time() }) catch return;
    metal_glass_clock_trace_line(text.ptr, text.len);
}
extern fn macos_caret_patch_clear(*anyopaque) void;
extern fn macos_caret_patch_host_retain(*anyopaque) *anyopaque;
extern fn macos_caret_patch_host_release(*anyopaque) void;
extern fn macos_caret_patch_command_succeeded(*anyopaque) c_int;
extern fn macos_caret_patch_count(*anyopaque) c_uint;
extern fn macos_caret_test_environment(*anyopaque, c_int) void;
extern fn macos_caret_capture_window(*anyopaque, [*:0]const u8) c_int;
extern fn macos_caret_window_number(*anyopaque) c_int;
extern fn macos_caret_window_visible(*anyopaque) c_int;
extern fn macos_window_occlusion_generation(*anyopaque) c_ulong;
extern fn macos_should_render_window(*anyopaque) c_int;
const SharedGpu = @import("shared_gpu.zig").SharedGpu;
const chrome_backend = @import("chrome_backend.zig");
const chrome_controller = @import("chrome_controller.zig");
/// runtime, zenit app runtime (app helper)
///
/// Replaces ~110 lines of startup + main loop boilerplate with one line:
///
/// ```
/// pub fn main() !void {
///     var gpa = std.heap.DebugAllocator(.{}){};
///     defer _ = gpa.deinit();
///
///     var app = try App.init(gpa.allocator(), .{
///         .window = .{ .width = 800, .height = 600, .title = "My App" },
///     });
///     defer app.deinit();
///
///     try mountUI(app.cx);
///
///     try app.run();
/// }
/// ```
///
/// covers:
///   - platform init (NSApplication delegate / main menu)
///   - window creation
///   - GPU instance / device / queue / surface
///   - AppRenderer + FontManager + default font load
///   - SystemSdk
///   - UI Cx init + viewport setup + measure_fn wiring
///   - main loop (event pump + type conversion + dispatch + resize detect + frame)
///
/// does not cover (application layer, user writes):
///   - mountUI() building the UI tree
///   - devtools, hot reload, advanced IME paths, devtools deferred dispatch
///   - complex font config (Inter/Lora/JetBrains multi-family + multi-weight)
///
/// Multi-window apps use MultiWindowApp below; it keeps independent App/GPU/UI state per native
/// window plus unified event routing, close and exit handling. For a fully custom event loop,
/// App fields are still pub; processEvents / maybeReconfigureSurface / frame can be called
/// independently.
extern fn zenit_text_input_preedit_applied(window_id: u32, start_utf16: u64, end_utf16: u64, start_utf8: u32, end_utf8: u32) callconv(.c) c_int;
const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

const ui = @import("ui");
const platform = @import("platform");
const system_sdk = @import("system_sdk");
const gpu = @import("gpu");
const render = @import("render");

// macOS NSAccessibility push-side C ABI (window_bridge.m provides). Only App links it;
// runtime.App.init calls ui.a11y.macos_bridge.setPushHooks registered to macos_bridge.zig
// so tests don't require ObjC link.
extern fn zenit_a11y_push_children_changed(window_id: u32, element_raw: u64) callconv(.c) c_int;
extern fn zenit_a11y_push_property_changed(window_id: u32, element_raw: u64, flags: u16) callconv(.c) c_int;
extern fn zenit_a11y_push_focus_changed(window_id: u32, element_raw: u64) callconv(.c) c_int;
extern fn zenit_a11y_push_announce(window_id: u32, text_ptr: [*]const u8, text_len: c_int, priority: u8) callconv(.c) c_int;
extern fn zenit_a11y_push_active_descendant(window_id: u32, container_raw: u64, active_raw: u64) callconv(.c) c_int;
extern fn zenit_a11y_push_window_cleared(window_id: u32) callconv(.c) c_int;
extern fn zenit_a11y_push_element_destroyed(window_id: u32, element_raw: u64) callconv(.c) c_int;
extern fn zenit_a11y_push_flush_end(window_id: u32) callconv(.c) c_int;
extern fn zenit_a11y_display_options() callconv(.c) u32;
extern fn zenit_a11y_observe_display_options() callconv(.c) void;
extern fn zenit_glass_tint_amount() callconv(.c) f32;

const renderer_mod = @import("renderer.zig");
const window_lifecycle = @import("window_lifecycle.zig");
const text_hook_owners = @import("text_hook_owners.zig");
const selector_scale = @import("selector_scale.zig");
const render_pacing = @import("render_pacing.zig");
const quit_signal = @import("quit_signal.zig");
/// Quiet time after the last CPU patch before stale glass is recomposited
/// (ZENIT_GLASS_REFRESH_MS overrides, for tests comparing patched frames).
fn glassRefreshDelayNs() i128 {
    const S = struct {
        var cached: ?i128 = null;
    };
    if (S.cached == null) {
        const ms: i128 = if (@import("zenit_environment").getRaw("ZENIT_GLASS_REFRESH_MS")) |v| std.fmt.parseInt(i64, std.mem.span(v), 10) catch 250 else 250;
        S.cached = ms * std.time.ns_per_ms;
    }
    return S.cached.?;
}
const CaretExit = @import("caret_flip_lifecycle.zig").Exit;
const CaretHost = @import("caret_flip_lifecycle.zig").Host;

/// One autorelease pool per main loop iteration.
///
/// The main loop (pump + layout + encode + CoreText shaping + present) runs outside the AppKit
/// run loop with no outer pool, so ObjC-side autoreleased temporaries (NSAttributeDictionary /
/// NSNumber / MTLBuffer / CAMetalLayer refs...) would never be released. With
/// OBJC_DEBUG_MISSING_POOLS=YES, an 8s text_input run reports 735 "just leaking", an 8s
/// storybook run ~98k (mostly AGXG16XFamilyBuffer).
/// libobjc push/pop is the @autoreleasepool implementation; nesting overhead is negligible.
pub const AutoreleasePool = struct {
    token: ?*anyopaque,

    extern "c" fn objc_autoreleasePoolPush() ?*anyopaque;
    extern "c" fn objc_autoreleasePoolPop(token: ?*anyopaque) void;

    pub fn push() AutoreleasePool {
        if (comptime builtin.os.tag != .macos) return .{ .token = null };
        return .{ .token = objc_autoreleasePoolPush() };
    }

    pub fn pop(self: AutoreleasePool) void {
        if (comptime builtin.os.tag != .macos) return;
        objc_autoreleasePoolPop(self.token);
    }
};
pub const NativeMemoryStats = struct {
    header_updates: u64 = 0,
    header_work_updates: u64 = 0,
    main_thread_id: u64 = 0,
    missing_pools_main_thread: u64 = 0,
    live_wrappers: u64 = 0,
    live_windows: u64 = 0,
    live_metal_views: u64 = 0,
    last_loop_header_updates: u64 = 0,
    last_loop_header_work_updates: u64 = 0,
    max_loop_header_updates: u64 = 0,
    graphics_footprint_bytes: u64 = 0,
    graphics_compressed_bytes: u64 = 0,
    mapped_iosurface_resident_bytes: u64 = 0,
    mapped_ioaccelerator_resident_bytes: u64 = 0,
    mapped_malloc_small_resident_bytes: u64 = 0,
    live_body_metal_layers: u64 = 0,
    live_header_metal_layers: u64 = 0,
};
extern fn zenit_memory_loop_begin() callconv(.c) void;
extern fn zenit_memory_idle_relief() callconv(.c) void;
extern fn macos_capture_composited_key_window(path: [*:0]const u8) callconv(.c) c_int;
extern fn zenit_memory_native_stats(out: *[17]u64) callconv(.c) void;
pub fn nativeMemoryStats() NativeMemoryStats {
    var values: [17]u64 = @splat(0);
    if (comptime builtin.os.tag == .macos) zenit_memory_native_stats(&values);
    return .{ .header_updates = values[0], .header_work_updates = values[1], .main_thread_id = values[2], .missing_pools_main_thread = values[3], .live_wrappers = values[4], .live_windows = values[5], .live_metal_views = values[6], .last_loop_header_updates = values[7], .last_loop_header_work_updates = values[8], .max_loop_header_updates = values[9], .graphics_footprint_bytes = values[10], .graphics_compressed_bytes = values[11], .mapped_iosurface_resident_bytes = values[12], .mapped_ioaccelerator_resident_bytes = values[13], .mapped_malloc_small_resident_bytes = values[14], .live_body_metal_layers = values[15], .live_header_metal_layers = values[16] };
}

extern fn zenit_memory_malloc_stats(out: *[4]u64) callconv(.c) void;
pub fn mallocMemoryStats() [4]u64 {
    var values: [4]u64 = @splat(0);
    if (comptime builtin.os.tag == .macos) zenit_memory_malloc_stats(&values);
    return values;
}

const AppRenderer = renderer_mod.AppRenderer;
const ClearColor = renderer_mod.ClearColor;

const dev_control = @import("dev_control/mod.zig");
const test_harness = @import("test_harness");

const pointer_isolation = @import("pointer_isolation.zig");
/// ZENIT_E2E_ISOLATE_POINTER=1: in test-mode, ignore system mouse; accept only harness injection.
fn isolateOsPointer() bool {
    return pointer_isolation.enabled(false);
}

// E2E test harness global cx reference (single-window app; multi-window needs extension).
var g_harness_host: ?*MultiWindowApp = null;
var g_test_cx: ?*ui.Cx = null;
fn getTestCx() ?*ui.Cx {
    return g_test_cx;
}

// E2E test harness screenshot, global App reference (single-window). Callback only registers
// request; actual pixel read happens in renderer.frame() before present.
var g_screenshot_app: ?*App = null;
var g_recording_app: ?*App = null;

/// The window harness input lands in (g_screenshot_app follows g_test_cx), traced like platform
/// input so a background run can measure input latency (W4).
fn traceHarnessInput(kind: []const u8) void {
    const app = g_screenshot_app orelse return;
    if (app.cx != g_test_cx) return;
    app.renderer.traceInput(kind, app.cx.window_id);
}
var g_last_recording: test_harness.RecordingState = .{};
fn getFrameStats() test_harness.FrameStatsSnapshot {
    const app = g_screenshot_app orelse return .{};
    var stats: test_harness.FrameStatsSnapshot = .{
        .renderer_backend = @tagName(gpu.backend_kind),
        .gpu_validation_errors = if (comptime (gpu.backend_kind == .vulkan or gpu.backend_kind == .opengl)) (if (app.device.context) |context| context.device.validationErrors() else null) else null,
        .gpu_software = if (comptime (gpu.backend_kind == .vulkan or gpu.backend_kind == .opengl)) app.device.isSoftware() else null,
        .retained_hits = @intCast(app.renderer.total_retained_hits),
        .retained_misses = @intCast(app.renderer.total_retained_misses),
        .retained_partial_repaints = @intCast(app.renderer.total_retained_partial_repaints),
        .transition_texture_hits = render.opacity_layer.transition_surface_stats.hits,
        .transition_texture_rasters = render.opacity_layer.transition_surface_stats.rasters,
        .transition_texture_uncached = render.opacity_layer.transition_surface_stats.uncached,
        .genie_mesh_cells = render.genieMeshCells(),
        .offscreen_pool_exhausted = app.renderer.offscreen_pool.exhausted_count,
        .text_uniform_overflow = render.textUniformOverflowTotal(),
        .path_draw_calls = app.renderer.last_frame_stats.path_draw_calls,
        .frame_count = app.renderer.frame_count,
        .graphics_footprint_bytes = nativeMemoryStats().graphics_footprint_bytes,
        .caret_flipping = app.caret_flipping,
        .caret_visible = app.cx.caret_visible,
        .caret_rect_count = @intCast(app.cx.caret_rect_count),
        .caret_entries = app.caret_entries,
        .caret_attempts = app.caret_attempts,
        .caret_rejections = app.caret_rejections,
        .caret_gate_blocked = app.caret_gate_blocked,
        .caret_admission_failures = app.caret_admission.failures,
        .caret_admission_next_ns = app.caret_admission.next_ns,
        .caret_flips = app.caret_flips,
        .stale_drawable_discards = app.renderer.stale_drawable_discards,
        .caret_last_flip_ms = @intCast(@divTrunc(app.caret_last_flip_ns, std.time.ns_per_ms)),
        .backdrop_luminance = app.renderer.backdrop_luminance orelse -1,
        .paint_duplicate_fills = app.cx.paint_duplicate_fills,
        .paint_duplicate_node = app.cx.paint_duplicate_node,
        .incremental_verify_mismatches = app.cx.incremental_verify_mismatch_total,

        // Single-frame timing (noisy, log only).
        .gpu_execute_us = app.renderer.last_frame_stats.gpu_execute_us,
        .cpu_frame_us = app.renderer.last_frame_stats.cpu_frame_us,
        .layout_us = app.renderer.last_frame_stats.layout_us,
        .render_gen_us = app.renderer.last_frame_stats.render_gen_us,
        .gpu_encode_us = app.renderer.last_frame_stats.gpu_encode_us,
        .wait_for_frame_us = app.renderer.last_frame_stats.wait_for_frame_us,
        .acquire_texture_us = app.renderer.last_frame_stats.acquire_texture_us,
        .encode_us = app.renderer.last_frame_stats.encode_us,
        .flush_us = app.renderer.last_frame_stats.flush_us,
        .glass_count = app.renderer.last_frame_stats.glass_count,
        .glass_us = app.renderer.last_frame_stats.glass_us,
        .texture_creates = app.renderer.last_frame_stats.texture_creates,
        .render_passes = app.renderer.last_frame_stats.render_passes,
        .blit_passes = app.renderer.last_frame_stats.blit_passes,
        .compute_passes = app.renderer.last_frame_stats.compute_passes,
        .pass_native_us = app.renderer.last_frame_stats.pass_native_us,
        .total_frame_us = app.renderer.last_frame_stats.total_frame_us,
        .stage_totals = harnessStageTotals(app.renderer.stage_totals),
        .work = app.cx.work_counters.report(),

        // Cross-frame P95 (for gate assertions).
        .gpu_p95_us = app.renderer.timing_ring.gpuPercentile(95),
        .cpu_p95_us = app.renderer.timing_ring.cpuPercentile(95),
        .total_p95_us = app.renderer.timing_ring.totalPercentile(95),
        .timing_samples = @intCast(app.renderer.timing_ring.len),
    };
    if (comptime builtin.os.tag == .linux) {
        stats.clipboard_write_ready = app.win.clipboardWriteReady();
        if (app.win.nativeSurface()) |surface| {
            stats.window_logical_width = surface.logical_width;
            stats.window_logical_height = surface.logical_height;
            stats.window_pixel_width = surface.pixel_width;
            stats.window_pixel_height = surface.pixel_height;
        } else |_| {}
    }
    return stats;
}

/// Clear cross-frame timing ring. E2E perf gates switch to heavy scene, wait settle, then call
/// so subsequent P95 reflects only that scene (no prior story samples).
fn resetTiming() void {
    const app = g_screenshot_app orelse return;
    app.renderer.timing_ring.reset();
    app.renderer.stage_totals = .{};
    app.renderer.gpu_timing_ring.reset();
    app.cx.work_counters.reset();
}

fn wakeTestHarness() void {
    // The file-RPC producer runs off the main thread. Publishing a native
    // application event wakes AppKit without touching App/UI state there.
    if (builtin.target.os.tag == .macos) platform.Window.postEmptyEvent();
}

fn resolveFontFamilyForHarness(family_id: u16) ?[]const u8 {
    const app = g_screenshot_app orelse return null;
    const reg = app.font_registry orelse return null;
    return reg.nameOf(@fromBackingInt(@intCast(family_id)));
}

fn getUiJsonMetaForHarness() test_harness.UiJsonMeta {
    const app = g_screenshot_app orelse return .{};
    return .{
        .title = app.config.window.title,
        .default_font_family = app.resolved_font_family,
        .scale = app.scale,
        .resolve_font_family = resolveFontFamilyForHarness,
    };
}

fn quitForHarness() bool {
    const app = g_screenshot_app orelse return false;
    app.quit();
    return true;
}
fn windowCommandForHarness(command: test_harness.WindowCommand) ?test_harness.WindowSnapshot {
    if (comptime !test_harness.enabled) return null;
    const app = g_screenshot_app orelse return null;
    switch (command) {
        // Harness-forced occlusion: exercises the occluded-window resource
        // path in background E2E, where native occlusion is ignored.
        .occlude, .reveal => {
            app.occlusion_override = command == .occlude;
            platform.Window.postEmptyEvent();
            const size = app.win.getSize();
            return .{ .decoration_height = 0, .decorated = true, .maximized = false, .active = false, .suspended = command == .occlude, .width = size[0], .height = size[1] };
        },
        else => {},
    }
    if (comptime builtin.os.tag != .linux) return null;
    switch (command) {
        .status => {},
        .occlude, .reveal => unreachable,
        .maximize => app.win.setMaximized(true) catch return null,
        .restore => app.win.setMaximized(false) catch return null,
        .minimize => app.win.minimize() catch return null,
        .close => app.win.closeNative() catch return null,
    }
    const flags = app.win.native.windowState();
    const size = app.win.getSize();
    return .{ .decoration_height = app.win.native.decorationHeight(), .decorated = app.win.native.hasDecorations(), .maximized = flags & 2 != 0, .active = flags & 1 != 0, .suspended = flags & 128 != 0, .width = size[0], .height = size[1] };
}
fn resizeWindowForHarness(width: u32, height: u32) bool {
    const app = g_screenshot_app orelse return false;
    app.win.setSize(width, height);
    // Size changes reconfigure surface via maybeReconfigureSurface in later frame; here just
    // trigger.
    // Anchor: after reconfig, usage must retain test-mode CPU readback (surfaceConfigFor single
    // outlet),
    // else resize -> /screenshot all corrupt.
    app.cx.needs_redraw = true;
    return true;
}

/// e2e `/visual-quality`: the same tiers and sticky blur-failure injection as
/// the Windows runtime, so degraded glass is testable on macOS too.
fn visualQualityForHarness(command: test_harness.VisualQualityCommand) ?[]const u8 {
    const app = g_screenshot_app orelse return null;
    switch (command) {
        .status => {},
        .auto => app.setVisualQuality(.auto),
        .full => app.setVisualQuality(.full),
        .frosted => app.setVisualQuality(.frosted),
        .basic => app.setVisualQuality(.basic),
        .fail_blur => {
            app.renderer.persistent_gpu.blur_pipeline_failed = true;
            app.cx.needs_redraw = true;
            if (app.cx.root) |root| root.markRenderDirty();
        },
    }
    return @tagName(app.renderer.visual_quality);
}

fn screenshotWindowClosing(owner: *anyopaque) bool {
    const app: *App = @ptrCast(@alignCast(owner));
    return app.destroying or app.cx.close_requested or app.should_quit;
}
fn captureWindowScreenshot(owner: *anyopaque, path: []const u8) bool {
    const app: *App = @ptrCast(@alignCast(owner));
    app.cx.beginActiveUse();
    defer app.cx.endActiveUse();
    return app.capturePresentedToPng(path);
}

fn cpuPatchForHarness(mode: u8, out: *test_harness.CpuPatchStatus) bool {
    const app = g_screenshot_app orelse return false;
    if (!@import("cpu_patch.zig").supported) return false;
    const patcher = &app.renderer.cpu_patch;
    switch (mode) {
        1 => patcher.enabled = true,
        // The next frame goes to the GPU and removes every patch shown.
        2 => patcher.enabled = false,
        else => {},
    }
    if (mode != 0) patcher.previous_valid = false;
    out.* = .{ .enabled = patcher.enabled, .cpu_frames = patcher.cpu_frames, .gpu_frames = patcher.gpu_frames, .shown = patcher.shown, .unchanged_frames = patcher.unchanged_frames };
    const count = @min(patcher.rectCount(), out.rects.len);
    @memcpy(out.rects[0..count], patcher.shown_rects[0..count]);
    out.rect_count = count;
    return true;
}

fn captureScreenshot(path: []const u8) bool {
    const app = g_screenshot_app orelse return false;
    return app.capturePresentedToPng(path);
}

fn mapWindowRecordingState(native: platform.Window.WindowRecordingState) test_harness.RecordingState {
    var state: test_harness.RecordingState = .{
        .ok = native.ok != 0,
        .active = native.active != 0,
        .width = native.width,
        .height = native.height,
        .fps = native.fps,
        .duration_ms = native.duration_ms,
        .file_size = native.file_size,
        .frame_count = native.frame_count,
        .dropped_frames = native.dropped_frames,
    };
    state.setPath(native.pathText());
    state.setError(native.errorText());
    return state;
}

fn startWindowRecording(path: []const u8, fps: u32) test_harness.RecordingState {
    if (g_recording_app) |owner| {
        const active = mapWindowRecordingState(owner.win.windowRecordingStatus());
        if (active.active) {
            var state = active;
            state.ok = false;
            state.setError("a window recording is already active");
            return state;
        }
    }
    const app = g_screenshot_app orelse {
        var state: test_harness.RecordingState = .{};
        state.setError("no harness application window");
        return state;
    };
    const state = mapWindowRecordingState(app.win.startWindowRecording(path, fps));
    if (state.ok and state.active) {
        g_recording_app = app;
        app.renderer.setRecordingContextCallback(app, appendWindowRecordingFrame);
    }
    app.renderer.setRecordingActive(state.ok and state.active);
    return state;
}

fn appendWindowRecordingFrame(context: ?*anyopaque, texture: *const gpu.Backend.Texture) bool {
    const app: *App = @ptrCast(@alignCast(context orelse return false));
    if (g_recording_app != app) return false;
    const handle = texture.nativeHandleForRecording() orelse return false;
    return app.win.appendWindowRecordingFrame(handle);
}

fn windowRecordingStatus() test_harness.RecordingState {
    const app = g_recording_app orelse return g_last_recording;
    return mapWindowRecordingState(app.win.windowRecordingStatus());
}

fn stopWindowRecording() test_harness.RecordingState {
    const app = g_recording_app orelse return g_last_recording;
    app.renderer.setRecordingActive(false);
    return mapWindowRecordingState(app.win.stopWindowRecording());
}

const Window = platform.Window;
const FontManager = render.FontManager;
const FontSelector = render.FontSelector;
const Font = render.Font;

pub const WindowConfig = @import("window_config.zig").WindowConfig;

pub const FontConfig = @import("font_config.zig").FontConfig;

pub const FramePacing = enum { poll, display_link };

pub const Config = struct {
    /// Application-owned I/O implementation, valid until all windows are destroyed.
    io: std.Io,
    /// Linux Vulkan acceptance/debug options. Hardware is required by default.
    allow_software_gpu: bool = false,
    require_gpu_validation: bool = false,
    visual_quality: ?@import("render").visual_quality.Quality = null,
    window: WindowConfig = .{},
    /// Return false to cancel. Called for native and application close requests,
    /// including an application quit (Cmd+Q / menu Quit) of a single-window
    /// `App`. To confirm asynchronously, cancel and later call `quit()`.
    /// `MultiWindowApp` asks `MultiWindowConfig.on_quit_request` for quit instead.
    on_close_request: ?*const fn (*App) bool = null,
    /// The user reopened the running application (macOS: Dock icon click, launching it again)
    /// while none of its windows is visible, e.g. after `on_close_request` hid the only one.
    /// Typically shows a window again. Called at the event-dispatch boundary. Unset: the
    /// platform default applies (AppKit restores minimized windows).
    on_reopen: ?*const fn (*App) void = null,
    /// Called once before teardown, while every App resource is still usable.
    on_destroy: ?*const fn (*App) void = null,
    /// Application-level shortcuts: called for every native key event before
    /// UI dispatch; return true to consume it. Runs whether or not a node has
    /// focus, so commands such as "open global search" work from any state.
    /// Use `ui.events.primaryModifier` for the platform command key. Test
    /// harness key injection goes straight to the UI and does not pass here.
    on_key: ?*const fn (*App, @import("window_config.zig").KeyEvent) bool = null,
    /// Called after this window stops being the key / active window, at the
    /// event-dispatch boundary, with where focus went. Typically set on owned
    /// panels (`WindowConfig.owner`) that close when the user returns to
    /// another window of the application.
    on_focus_lost: ?*const fn (*App, platform.owned_window.FocusLoss) void = null,
    font: FontConfig = .{},
    /// Per-window diagnostic console sinks and bounded capture capacity.
    console: ui.console.Config = ui.console.defaultConfig(),
    /// Background color: the per-frame clear, the CAMetalLayer background shown
    /// before the first presented frame (applied at window creation, before the
    /// runloop turns), and the fill for resize-exposed strips not yet covered by a
    /// frame. Set it to the app's theme window ground so the window never flashes
    /// a foreign color when it opens or resizes. Default white.
    clear_color: ClearColor = .{ .r = 1.0, .g = 1.0, .b = 1.0, .a = 1.0 },
    /// sdk.pump timeout milliseconds. 16 ~= 60Hz idle wake. Only effective with .poll frame pacing.
    pump_timeout_ms: u32 = 16,
    /// Frame pacing source:
    /// - .display_link (default): CVDisplayLink wakes per vsync, pump uses a long timeout (pure
    ///   event
    ///   block); idle stops the link -> CPU silent. ProMotion auto 120Hz.
    /// - .poll: legacy, periodic pump(pump_timeout_ms). Rollback switch.
    /// Env ZENIT_FRAME_PACING=poll|display_link overrides (App.init reads).
    frame_pacing: FramePacing = .display_link,
    /// Longest a settled display-link window waits for events when no deadline is due
    /// Default: no limit (`maxInt` = wait for an event).
    /// Every producer must wake the loop itself: an NSEvent (`postEmptyEvent`), an Inbox, or a
    /// Cx deadline. A finite value restores a polling safety net; so does
    /// ZENIT_IDLE_WAIT_MS=<ms> (App.init reads), for chasing a producer that forgot to wake.
    idle_wait_ms: u32 = std.math.maxInt(u32),
    /// Idle skip entire GPU submit (tree clean + no animations + no deferred work).
    /// Escape: suspect missing redraw, set false for regression test.
    idle_skip_frames: bool = true,
    /// Start Zenit's file-RPC test harness for this window when the build has
    /// test-mode. An application that runs its own harness on the same RPC
    /// directory turns this off (two servers would race for each request).
    builtin_test_harness: bool = true,
};

/// App, one-stop app runtime.
///
/// Fields are pub so power users can bypass run() and write a custom main loop:
///   var app = try App.init(...);
///   defer app.deinit();
///   while (custom condition) {
///     _ = try app.sdk.pump(16);
///     app.processEvents();              // dispatch sdk events to cx
///     try app.maybeReconfigureSurface(); // resize detect
///     try app.frame();                   // render one frame
///   }
/// Why the pump's wait ended where it did (the smallest deadline computeIdleTimeoutMs found).
pub const WakeReason = enum { fallback, cx_deadline, maintenance, retry, caret, glass, harness, preview };

/// ZENIT_DEBUG_WAKES=1: one cumulative WakeStats line per second that had a wake (read by
/// tools/measure_wakes.ts). Shared by App.run and MultiWindowApp.tick.
fn printWakeLine(w: WakeStats, now: i128, last_printed_ns: *i128) void {
    if (now - last_printed_ns.* < std.time.ns_per_s) return;
    last_printed_ns.* = now;
    std.debug.print("[wakes] pumps={d} events={d} timeouts={d} attempts={d} frames={d} fallback={d} deadline={d} maintenance={d} fallback_work={d}\n", .{
        w.pumps, w.event_wakes, w.timeout_wakes, w.frame_attempts, w.frames, w.fallback_timeouts, w.deadline_timeouts, w.maintenance_timeouts, w.fallback_work,
    });
}

/// Whether a pump that delivered no native event still ended before its timeout: a producer
/// woke it (`postEmptyEvent`, an Inbox, a signal source). Counted as an event wake, not as a
/// timeout of whatever set the deadline. 1 ms of slack absorbs clock rounding.
fn pumpWokeEarly(started_ns: i128, ended_ns: i128, timeout_ms: u32) bool {
    if (timeout_ms == 0) return false;
    if (timeout_ms == std.math.maxInt(u32)) return true;
    const elapsed_ns = ended_ns - started_ns;
    return elapsed_ns + std.time.ns_per_ms < @as(i128, timeout_ms) * std.time.ns_per_ms;
}

/// Lower a pump timeout and remember why, only when the candidate actually wins.
const WakeClamp = struct {
    fn apply(t: *u64, r: *WakeReason, candidate_ms: u64, why: WakeReason) void {
        if (candidate_ms < t.*) {
            t.* = candidate_ms;
            r.* = why;
        }
    }
};

/// Host wake accounting: what woke the pump and what the
/// wake led to. A settled window should add nothing here while nobody touches it; the
/// `fallback_timeouts` bucket counts wakes caused only by the idle_wait_ms safety net.
/// Read with App.wakeStats(); ZENIT_DEBUG_WAKES=1 prints a line per second with activity.
pub const WakeStats = struct {
    pumps: u64 = 0,
    /// Returned with native events or a redraw request.
    event_wakes: u64 = 0,
    /// Returned at the timeout with nothing delivered.
    timeout_wakes: u64 = 0,
    /// Wakes that went on to render a frame, and frames actually submitted (a render attempt
    /// can still end without a submit: drawable timeout, size change).
    frame_attempts: u64 = 0,
    frames: u64 = 0,
    /// Timeout wakes that rendered nothing, by what set the timeout.
    fallback_timeouts: u64 = 0,
    deadline_timeouts: u64 = 0,
    maintenance_timeouts: u64 = 0,
    /// Timeout wakes set by the idle_wait_ms safety net that did find work (rendered): some
    /// producer changed state without waking the loop and was only noticed by this poll. Must
    /// stay 0 for the safety net to be removable.
    fallback_work: u64 = 0,

    /// Account one pump iteration: whether it delivered events, whether it tried to render,
    /// how many frames it submitted, and what set its timeout.
    pub fn note(self: *WakeStats, had_events: bool, attempted: bool, submitted: u64, reason: WakeReason) void {
        self.pumps += 1;
        if (had_events) self.event_wakes += 1 else self.timeout_wakes += 1;
        if (attempted) self.frame_attempts += 1;
        self.frames += submitted;
        if (!had_events and attempted and reason == .fallback) self.fallback_work += 1;
        if (had_events or attempted) return;
        switch (reason) {
            .fallback => self.fallback_timeouts += 1,
            .maintenance, .glass => self.maintenance_timeouts += 1,
            .cx_deadline, .retry, .caret, .harness, .preview => self.deadline_timeouts += 1,
        }
    }
};

pub const App = struct {
    allocator: Allocator,
    config: Config,

    win: Window,
    shared_gpu: ?*SharedGpu,
    /// Compatibility native-handle values. When shared, these are borrowed;
    /// pointer-sensitive GPU clients must use renderer.device / renderer.queue.
    instance: gpu.Backend.Instance,
    device: gpu.Backend.Device,
    queue: gpu.Backend.Queue,
    surface: gpu.Backend.Surface,
    renderer: *AppRenderer,
    font_manager: FontManager,
    /// Font family registry from host (optional). App borrows pointer, notify on scale change;
    /// see setFontRegistry.
    font_registry: ?*render.FontRegistry = null,
    fonts: [3]*Font, // small / medium / large
    /// Actual font family resolved from base font (reused when loading by weight).
    resolved_font_family: ?[]const u8 = null,
    font_selector: FontSelector,
    sdk: system_sdk.api.SystemSdk,
    cx: *ui.Cx,

    // Main loop state.
    current_drawable_w: u32,
    current_drawable_h: u32,
    viewport_w: f32,
    viewport_h: f32,
    scale: f32,
    chrome: chrome_controller.Controller,
    should_quit: bool = false,
    destroying: bool = false,
    /// Owner of this window when created through `WindowConfig.owner`.
    owner_window: ?system_sdk.events.WindowId = null,
    /// display-link pacing state (when frame_pacing == .display_link).
    display_link_running: bool = false,
    display_tick_gate: render_pacing.DisplayTickGate = .{},
    resize_frame_pending: bool = false,
    /// Frames skipped because no drawable arrived in time (diagnostics).
    surface_timeouts: u64 = 0,
    consecutive_surface_timeouts: u32 = 0,
    /// No frame attempt before this monotonic time after a drawable timeout
    /// (0 = none). Gates the frame decision itself: animations keep asking
    /// for frames and must not bypass the backoff.
    surface_retry_at_ns: i128 = 0,
    /// Consecutive idle (want=false) count; stop link when threshold hit (dampen clean/dirty
    /// jitter).
    idle_streak: u8 = 0,
    wake_stats: WakeStats = .{},
    wake_debug_printed_ns: i128 = 0,
    /// What set the last pump timeout (computeIdleTimeoutMs).
    last_wake_reason: WakeReason = .fallback,
    /// Deadline for shrinking frame-loop resources after the last frame
    /// (null once every stage ran). See `maybeTrimIdle`.
    idle_trim_due_ns: ?i128 = null,
    idle_trim_stage: u8 = 0,
    /// GPU frames seen by the idle trim clock; CPU patch frames do not delay it.
    idle_trim_gpu_frames: u64 = 0,
    /// GPU refresh of glass presented stale by CPU patches (cpu_patch.zig),
    /// due once patches stop.
    glass_refresh_due_ns: ?i128 = null,
    /// renderer.frame_count when the refresh delay last restarted.
    glass_refresh_cpu_frames: u64 = 0,
    /// Quiet time before trimming; matches the ~1s after which the Metal
    /// driver returns its own per-process render working set. 0 disables.
    idle_trim_delay_ns: u64 = std.time.ns_per_s,
    caret_flip_enabled: bool = false,
    caret_debug: bool = false,
    caret_idle_delay_ns: u64 = 2 * std.time.ns_per_s,
    caret_tick_only: bool = false,
    caret_test_replacement_fault: if (test_harness.enabled) u8 else void = if (test_harness.enabled) 0 else {},
    caret_test_hold: if (test_harness.enabled) bool else void = if (test_harness.enabled) false else {},
    caret_flipping: bool = false,
    /// The window is fully occluded, minimized or hidden: automatic frames
    /// are skipped and frame-loop GPU resources are released (see syncOcclusion).
    occluded: bool = false,
    /// Native occlusion notifications seen; state is re-read only on change.
    occlusion_generation: c_ulong = 0,
    /// Harness-only forced occlusion (`/window` occlude/reveal); null = native.
    occlusion_override: if (test_harness.enabled) ?bool else void = if (test_harness.enabled) null else {},
    /// Retained native host owns its patches until completed replacement/close.
    caret_patch_layer: ?*anyopaque = null,
    caret_exit: CaretExit = .{},
    caret_activity: @import("caret_flip_lifecycle.zig").Activity = .{},
    caret_admission: @import("caret_flip_lifecycle.zig").Admission = .{},
    resize_epoch: u64 = 0,
    caret_quiet_since_ns: ?i128 = null,
    caret_preparing: bool = false,
    caret_host: ?CaretHost = null,
    caret_entries: u64 = 0,
    caret_attempts: u64 = 0,
    caret_rejections: test_harness.CaretRejections = .{},
    caret_gate_blocked: u64 = 0,
    caret_flips: u64 = 0,
    caret_last_flip_ns: i128 = 0,

    /// live-resize sync render guard (setFrameSize callback may nest).
    in_live_resize_render: bool = false,
    /// Live-resize state last handed to the renderer (drawable depth pin).
    live_resize_active: bool = false,
    /// Clear color last mirrored into the native surface background.
    surface_background: ?ClearColor = null,
    /// One live-resize frame per display period across setFrameSize and the ticker.
    live_resize_tick_gate: render_pacing.LiveResizeTickGate = .{},
    /// ZENIT_DEBUG_JANK: time of last consecutive render frame (multi-window loop, see jankProbe).
    debug_jank_prev: ?@import("zenit_time").Instant = null,

    pub const chromeState = chrome_controller.chromeState;
    pub const windowCapabilities = chrome_controller.windowCapabilities;
    pub const requestClose = chrome_controller.requestClose;
    pub const minimize = chrome_controller.minimize;
    pub const setMaximized = chrome_controller.setMaximized;
    pub const toggleMaximize = chrome_controller.toggleMaximize;
    pub const setFullscreen = chrome_controller.setFullscreen;
    pub const performWindowAction = chrome_controller.performWindowAction;

    fn chromeAction(context: *anyopaque, action: chrome_backend.chrome.Action) anyerror!void {
        const self: *App = @ptrCast(@alignCast(context));
        try self.performWindowAction(action);
    }
    fn chromeHit(context: ?*anyopaque, x: f32, y: f32) callconv(.c) c_int {
        const self: *App = @ptrCast(@alignCast(context orelse return 1));
        return @intCast(@backingInt(self.cx.windowRegionAt(x, y)));
    }

    pub fn init(allocator: Allocator, config: Config) !*App {
        return initWithSharedGpu(allocator, config, null);
    }

    fn initWithSharedGpu(allocator: Allocator, config: Config, shared_slot: ?*?*SharedGpu) !*App {
        // Window / Metal device / font assembly similarly outside any run loop pool.
        const pool = AutoreleasePool.push();
        defer pool.pop();
        // App heap-allocated; else cx.measure_fn stub can't get stable pointer.
        var app = try allocator.create(App);
        errdefer allocator.destroy(app);

        app.allocator = allocator;
        app.config = config;
        app.shared_gpu = null;
        // allocator.create does not apply field defaults. A scale transition
        // may consult this borrowed registry before a host installs one.
        app.font_registry = null;
        // Win32 has no display-link callback yet; use the timed message pump.
        if (builtin.os.tag == .windows) app.config.frame_pacing = .poll;
        app.should_quit = false;
        app.destroying = false;
        app.owner_window = null;
        app.display_link_running = false;
        app.display_tick_gate = .{};
        app.resize_frame_pending = false;
        app.surface_timeouts = 0;
        app.consecutive_surface_timeouts = 0;
        app.surface_retry_at_ns = 0;
        app.idle_streak = 0;
        // Native idle patches stop full-size Metal submissions on each blink,
        // allowing the graphics working set to trim while the editor is active.
        // Admission still falls back to ordinary drawing for unsupported scenes;
        // an explicit 0 keeps the control path available for regression checks.
        app.caret_flip_enabled = false;
        if (comptime builtin.os.tag == .macos and gpu.backend_kind == .metal) {
            const caret_env = @import("zenit_environment").getBorrowed("ZENIT_CARET_FLIP");
            app.caret_flip_enabled = if (caret_env) |value| std.mem.eql(u8, value, "1") else true;
        }
        app.caret_debug = @import("zenit_environment").getBorrowed("ZENIT_CARET_FLIP_DEBUG") != null;
        const idle_env = @import("zenit_environment").getOwned(allocator, "ZENIT_CARET_FLIP_IDLE_MS") catch null;
        defer if (idle_env) |value| allocator.free(value);
        const idle_ms = if (idle_env) |value| std.fmt.parseInt(u32, value, 10) catch 2000 else 2000;
        app.caret_idle_delay_ns = @as(u64, std.math.clamp(idle_ms, 500, 60000)) * std.time.ns_per_ms;
        app.idle_trim_due_ns = null;
        app.idle_trim_stage = 0;
        app.idle_trim_gpu_frames = 0;
        app.occluded = false;
        app.occlusion_generation = 0;
        if (comptime test_harness.enabled) app.occlusion_override = null;
        app.glass_refresh_due_ns = null;
        app.glass_refresh_cpu_frames = 0;
        app.idle_trim_delay_ns = std.time.ns_per_s;
        const trim_env = @import("zenit_environment").getOwned(allocator, "ZENIT_IDLE_TRIM_MS") catch null;
        defer if (trim_env) |value| allocator.free(value);
        if (trim_env) |value| if (std.fmt.parseInt(u32, value, 10)) |ms| {
            app.idle_trim_delay_ns = @as(u64, ms) * std.time.ns_per_ms;
        } else |_| {};
        app.caret_tick_only = false;
        app.caret_test_hold = if (test_harness.enabled) false else {};
        app.caret_flipping = false;
        app.caret_patch_layer = null;
        app.caret_exit = .{};
        app.caret_activity = .{};
        app.caret_admission = .{};
        app.resize_epoch = 0;
        app.caret_test_replacement_fault = if (test_harness.enabled) 0 else {};
        app.caret_preparing = false;
        app.caret_host = null;
        app.caret_entries = 0;
        app.caret_attempts = 0;
        app.caret_rejections = .{};
        app.caret_gate_blocked = 0;
        app.caret_flips = 0;
        app.caret_last_flip_ns = 0;
        app.caret_quiet_since_ns = null;
        app.in_live_resize_render = false;
        app.debug_jank_prev = null;

        // Diagnosis: ZENIT_IDLE_WAIT_MS=500 brings back a polling safety net. If a missing
        // update shows up only without it, ZENIT_DEBUG_WAKES=1 counts the wakes it rescued
        // (fallback_work).
        const idle_wait_env = @import("zenit_environment").getOwned(allocator, "ZENIT_IDLE_WAIT_MS") catch null;
        defer if (idle_wait_env) |value| allocator.free(value);
        if (idle_wait_env) |val| {
            if (std.fmt.parseInt(u32, std.mem.trim(u8, val, " \t"), 10)) |ms| {
                app.config.idle_wait_ms = @max(ms, 1);
            } else |_| std.log.scoped(.zenit_runtime).warn("ZENIT_IDLE_WAIT_MS={s} is not a number of milliseconds; ignored", .{val});
        }

        // Rollback: ZENIT_FRAME_PACING=poll forces legacy polling pacing, one-line env rollback.
        const pacing_env = @import("zenit_environment").getOwned(allocator, "ZENIT_FRAME_PACING") catch null;
        defer if (pacing_env) |value| allocator.free(value);
        if (pacing_env) |val| {
            if (std.mem.eql(u8, val, "poll")) {
                app.config.frame_pacing = .poll;
            } else if (builtin.os.tag == .macos and std.mem.eql(u8, val, "display_link")) {
                app.config.frame_pacing = .display_link;
            } else {
                std.log.scoped(.zenit_runtime).warn("ZENIT_FRAME_PACING={s} 无效（poll|display_link），忽略", .{val});
            }
        }

        // Register macOS NSAccessibility push-side hooks (window_bridge.m zenit_a11y_push_*) to
        // ui.a11y.macos_bridge; cx.render() end flushToBridge pushes dirty events via these fn ptrs
        // to NSAccessibilityPostNotification.
        if (builtin.os.tag == .macos) {
            ui.a11y.macos_bridge.setPushHooks(.{
                .property_changed = zenit_a11y_push_property_changed,
                .focus_changed = zenit_a11y_push_focus_changed,
                .children_changed = zenit_a11y_push_children_changed,
                .announce = zenit_a11y_push_announce,
                .active_descendant_changed = zenit_a11y_push_active_descendant,
                .window_cleared = zenit_a11y_push_window_cleared,
                .element_destroyed = zenit_a11y_push_element_destroyed,
                .flush_end = zenit_a11y_push_flush_end,
            });
            ui.a11y.macos_bridge.setTextInputAppliedHook(zenit_text_input_preedit_applied);
        }

        // System accessibility preference: inject reader fn, read once, listen for changes.
        if (comptime builtin.os.tag == .macos) {
            ui.a11y.preferences.system_reader = zenit_a11y_display_options;
            ui.a11y.preferences.glass_tint_reader = zenit_glass_tint_amount;
            _ = ui.a11y.preferences.refresh();
            zenit_a11y_observe_display_options();
        }

        // Platform init.
        Window.initAppWithDelegate();
        app.win = if (config.window.panel and comptime @hasDecl(Window, "initPanel"))
            try Window.initPanel(config.window.width, config.window.height, config.window.title)
        else
            try Window.init(config.window.width, config.window.height, config.window.title);
        errdefer app.win.deinit();
        // Window.init already ordered the window front; the compositor would show
        // the MetalView's neutral white layer until the first frame is presented.
        // Give the window the configured ground immediately: no runloop turn passes
        // between orderFront and here, so CoreAnimation commits the configured
        // color before anything reaches the screen, and the pre-first-frame surface
        // matches the app theme (apps set `Config.clear_color` to their theme ground).
        // syncResizePresentation keeps the layer following clear_color afterwards;
        // priming surface_background skips its redundant first re-set.
        if (comptime @hasDecl(Window, "setSurfaceBackground")) {
            app.win.setSurfaceBackground(config.clear_color.r, config.clear_color.g, config.clear_color.b, config.clear_color.a);
            app.surface_background = config.clear_color;
        }
        if (test_harness.enabled and @hasDecl(Window, "setKeyboardIsolated"))
            app.win.setKeyboardIsolated(pointer_isolation.keyboardEnabled());
        if (config.on_focus_lost != null) app.win.armFocusLossReporting();

        app.chrome = .{ .initial = try chrome_backend.configure(&app.win, config.window.chrome) };
        if (app.chrome.initial.effective_mode == .native) try chrome_backend.useSystemTitlebar(&app.win);
        try chrome_backend.configureHeader(&app.win, app.chrome.initial, config.window.fullscreen_header, config.window.chrome);
        try chrome_backend.setMinimumSize(&app.win, config.window.min_width, config.window.min_height);
        try chrome_backend.setMaximizable(&app.win, config.window.maximizable);
        try chrome_backend.setRestorable(&app.win, config.window.restorable);

        if (if (@import("shared_gpu_policy.zig").enabled(builtin.os.tag, true)) shared_slot else null) |slot| {
            if (slot.* == null) slot.* = try SharedGpu.init(allocator, &app.win, config.allow_software_gpu, config.require_gpu_validation);
            app.shared_gpu = slot.*;
            // Legacy value fields retain the native handles; actual GPU consumers
            // always borrow the heap-stable pointers through devicePtr/queuePtr.
            app.instance = app.shared_gpu.?.instance;
            app.device = app.shared_gpu.?.device;
            app.queue = app.shared_gpu.?.queue;
        } else {
            // GPU
            app.instance = if (comptime (gpu.backend_kind == .vulkan or gpu.backend_kind == .opengl)) blk: {
                const native_surface = try app.win.nativeSurface();
                break :blk try gpu.Backend.Instance.initWithOptions(allocator, .{}, .{
                    .allow_software = config.allow_software_gpu,
                    .require_validation = config.require_gpu_validation,
                    .wayland_display = native_surface.display,
                    .wayland_surface = native_surface.surface,
                });
            } else try gpu.Backend.Instance.init(allocator, .{});
            errdefer app.instance.deinit();
            const adapters = try app.instance.enumerateAdapters();
            defer {
                for (adapters) |*adapter| adapter.deinit();
                allocator.free(adapters);
            }
            if (adapters.len == 0) return error.NoGPU;
            const device_and_queue = try adapters[0].requestDevice(allocator, .{});
            app.device = device_and_queue.device;
            app.queue = device_and_queue.queue;
            errdefer app.device.deinit();
            errdefer app.queue.deinit();
        }
        errdefer if (app.shared_gpu == null) {
            app.queue.deinit();
            app.device.deinit();
            app.instance.deinit();
        };

        // Surface. Handles passed to backend as *anyopaque, App runtime doesn't know CAMetalLayer
        // and shouldn't (see Surface.init comment).
        app.surface = gpu.Backend.Surface.init(app.win.getNativeSurfaceHandle());
        errdefer app.surface.deinit();
        const drawable = app.win.getDrawableSize();
        app.current_drawable_w = drawable[0];
        app.current_drawable_h = drawable[1];
        try app.surface.configure(allocator, app.devicePtr(), surfaceConfigFor(drawable[0], drawable[1]));

        // AppRenderer
        app.renderer = try allocator.create(AppRenderer);
        errdefer allocator.destroy(app.renderer);
        try app.renderer.init(allocator, config.io, app.devicePtr(), app.queuePtr(), &app.surface, .{
            .clear_color = config.clear_color,
            .visual_quality = config.visual_quality orelse .auto,
        });
        errdefer app.renderer.deinit();
        if (app.shared_gpu) |shared| try app.renderer.image_renderer.setSharedTextureStore(&shared.images);

        // Font
        app.font_manager = try FontManager.init(allocator, config.io);
        errdefer app.font_manager.deinit();
        app.scale = app.win.getScaleFactor();

        const sizes = [_]u32{ config.font.small_size, config.font.medium_size, config.font.large_size };
        var loaded_count: usize = 0;
        errdefer for (app.fonts[0..loaded_count]) |f| f.deinit();
        var resolved_family: ?[]const u8 = null;
        for (sizes, 0..) |sz, i| {
            const r = try findFontWithFallback(&app.font_manager, sz, config.font.fallback_families);
            r.font.setScaleFactor(app.scale);
            app.fonts[i] = r.font;
            if (resolved_family == null) resolved_family = r.family;
            loaded_count += 1;
        }
        // "system" family converges to rendering family (GlyphRun pipeline shapeText/visualLine and
        // FontSelector render must use same base font, else Latin kerning and emoji 🈶 fallback
        // parsing diverge: measurement != rendering).
        app.font_manager.setDefaultFamily(resolved_family);

        app.font_selector = .{
            .small = app.fonts[0],
            .medium = app.fonts[1],
            .large = app.fonts[2],
        };
        // Load by weight: same family, target weight (600/700...). Else all bold silently reverts
        // regular.
        app.resolved_font_family = resolved_family;
        app.font_selector.weight_loader = .{ .context = @ptrCast(app), .load = loadWeightedFont };
        if (comptime builtin.os.tag == .macos) app.font_selector.system_ui_loader = .{ .context = @ptrCast(app), .load = loadSystemUiFont };
        app.renderer.setFonts(&app.font_selector);
        app.renderer.initFontDerivedCache(allocator);

        // Real system window id for this window (macOS = NSWindow.windowNumber). Must not be a
        // constant: two Apps would route a11y/system API to the same id and clobber each other.
        // 0 means the layer has no window yet; fall back to a monotonic per-process synthetic id,
        // not
        // a shared constant (two Apps at 0 would register the same key, silently clobbering again).
        // Synthetic ids start high to avoid collision with real windowNumbers.
        const window_id: system_sdk.events.WindowId = blk: {
            const raw = app.win.getWindowId();
            if (raw != 0) break :blk raw;
            const S = struct {
                var next_synthetic: u32 = 0x7F00_0000;
            };
            S.next_synthetic += 1;
            std.log.warn("[App] window id unavailable, using synthetic {d}", .{S.next_synthetic});
            break :blk S.next_synthetic;
        };

        // SystemSdk
        app.sdk = try system_sdk.backends.initSystemSdk(allocator, &app.win, window_id);
        errdefer app.sdk.deinit();

        // UI Cx
        app.cx = try ui.Cx.init(allocator, config.io);
        app.cx.caret_flip_host = app.caret_flip_enabled;
        // Inbox.notify from any thread wakes this loop (only this window then wants a frame).
        app.cx.setWakeHandler(&platform.Window.postEmptyEvent);
        // Compositor sprites replace a node's GPU paint with a native layer, which
        // drawable readback (test screenshots) cannot see: off under the test
        // harness unless ZENIT_SPRITES=1; ZENIT_SPRITES=0 disables them anywhere.
        // CPU damage patches (cpu_patch.zig); off under the test harness,
        // whose drawable readback cannot see them (ZENIT_CPU_PATCH=1 forces).
        app.renderer.cpu_patch.enabled = @import("cpu_patch.zig").supported and blk: {
            const value = @import("zenit_environment").getBorrowed("ZENIT_CPU_PATCH") orelse break :blk !test_harness.enabled;
            break :blk !std.mem.eql(u8, value, "0");
        };
        app.cx.sprites.enabled = @import("sprite_host.zig").supported and blk: {
            const value = @import("zenit_environment").getBorrowed("ZENIT_SPRITES") orelse break :blk !test_harness.enabled;
            break :blk !std.mem.eql(u8, value, "0");
        };
        // Project the a11y tree only once an assistive client queries this process.
        app.cx.a11y_on_demand = true;
        app.cx.console().configure(app.config.console);
        errdefer app.cx.deinit();
        // Render reads background luminance per glass (except basic fidelity): declare before any
        // UI
        // mount (startup-mounted glass must also run first-frame detection).
        app.cx.backdrop_luminance_readback = app.renderer.visual_quality != .basic;
        app.cx.setWindowId(window_id);
        app.cx.setSystemSdk(&app.sdk);
        const win_size = app.win.getSize();
        app.viewport_w = @floatFromInt(win_size[0]);
        app.viewport_h = @floatFromInt(win_size[1]);
        app.cx.setWindowMetrics(app.viewport_w, app.viewport_h, app.scale);

        // Drag-region hit (downstream app): custom_inset title bar mouseDown true hit-test first;
        // if on interactive control, dispatch normal event, else empty space drags window.
        // Rect model (drag_right_inset) still applies as coarse pre-filter.
        const chrome_signal = try app.cx.windowChrome();
        chrome_signal.set(app.chromeState());
        app.cx.window_service = .{ .context = app, .perform = chromeAction };
        if (app.chrome.initial.effective_mode != .native) {
            chrome_backend.setHitCallback(&app.win, chromeHit, app);
        }

        errdefer {
            chrome_backend.setHitCallback(&app.win, null, null);
        }

        // Connect to measure_fn. Prefer version with context: it passes this App's own FontSelector
        // as context, each concurrent App measures its own fonts. Fallback pointer-global
        // no-context
        // remains for compat but no longer primary path; it was one of two non-World globals in
        // multi-window.
        app.cx.text.measure_ctx_fn = measureTextWithCtx;
        app.cx.text.measure_ctx = @ptrCast(&app.font_selector);
        app.cx.text.measure_fn = measureText;

        // GlyphRun pipeline takes over old measure path, injecting FontManager to cx so
        // cx.shapeText
        // finds Font + calls TextShaper. setSystemSdk style: one-way inject, cx holds ?*FontSystem
        // weak ref; cx.deinit before font_manager.deinit on App.deinit (lifespan backstop).
        app.cx.text.setFontSystem(&app.font_manager);

        // The runtime owns the complete text pipeline, so its default setup
        // must not leave rich-text layout on the legacy system-font fallback.
        // App and renderer are heap-stable here; the callbacks stay pointed at
        // this App's selector until a newer App takes the top of the owner
        // stack or deinit hands them back to the next live App.
        if (dev_control.enabled) try dev_control.attach(app);
        errdefer if (dev_control.enabled) dev_control.detach(app);
        installProcessTextHooks(try g_text_hook_owners.push(app, &app.font_selector));

        // live resize sync render: AppKit resize tracking loop blocks pump entirely; main loop
        // stops
        // during drag, MetalView.setFrameSize callback is only render chance. Missing it,
        // CoreAnimation
        // stretches old frame ("canvas warps like image").
        app.win.setRenderCallback(liveResizeRender, @ptrCast(app));
        if (comptime @hasDecl(Window, "setLiveResizeTickCallback")) app.win.setLiveResizeTickCallback(liveResizeTick, @ptrCast(app));
        // Bounds can move underneath a frame (programmatic resize from a
        // callback, AX size changes while nextDrawable spins the AX run loop).
        if (comptime builtin.os.tag == .macos) app.renderer.present_size_probe = .{ .ctx = @ptrCast(app), .live_pixels = livePixelSize };
        // A reopen with no visible window is this App's to handle, not AppKit's default.
        if (comptime builtin.os.tag == .macos) {
            if (config.on_reopen != null) Window.setAppReopenHandled(true);
        }

        return app;
    }

    /// Replace the runtime's built-in FontSelector (app.font_selector) with the App's own.
    ///
    /// == Why this API exists rather than just renderer.setFonts ==
    /// "How wide is text?" has four outlets in the runtime, all bound to built-in fonts at init():
    ///   1. renderer.fonts: draws glyphs
    ///   2. cx.measure_ctx, measure_ctx_fn context
    ///   3. g_font_selector_for_measure: measure_fn fallback (no context)
    ///   4. GlyphRun pipeline (shapeViaPipeline) self-resolved fonts, used for cursor position,
    ///      selection endpoints, hit test
    ///
    /// The first three use FontSelector; the fourth bypasses it completely. Swapping only the
    /// selector or only the renderer is insufficient: all four must be swapped together.
    ///
    /// The fourth cannot use font_manager.setDefaultFamily("Inter"): that only renames "system" and
    /// queries system-installed fonts. Inter/Lora loaded by the App from repo files are not in the
    /// system library, the query fails and the silent fallback widens text (1.442px -> 3.783px).
    /// Only passing FontSelector itself as the pipeline parser guarantees measurement and rendering
    /// read the same *Font.
    ///
    /// == If the fourth is missing ==
    /// measureTextWidthWithSpans is not pure: measureProportional tries g_shape_measure_fn first
    /// (GlyphRun pipeline, outlet 4); NaN falls back to measure_ctx_fn/measure_fn (outlets 1-3).
    /// Same text and params give different widths depending on whether the hook is wired:
    ///   fs=14 fw=450 "ssdf x<emoji>" (Inter layout, default_family still HelveticaNeue)
    ///     hook wired (GlyphRun/HelveticaNeue) = 57.906   <- computeCursorPos uses
    ///     hook unwired (FontSelector/Inter)  = 59.348   <- layout and draw use
    ///   Diff 1.442px; cursor/selection endpoints fall short of the glyph right edge, growing
    ///   toward
    ///   the line end. Per-char widths differ for Latin letters too (s 7.465->7.266, d
    ///   8.614->8.554,
    ///   f 5.247->4.410...), so it is not emoji-specific; a trailing emoji just exposes it.
    ///
    /// The selector is caller-held and its lifespan must cover the entire App; only a pointer is
    /// borrowed here.
    pub fn setFontSelector(self: *App, selector: *FontSelector) void {
        self.renderer.setFonts(selector);
        self.renderer.initFontDerivedCache(self.allocator);
        // Immediately align current backing scale: scale_changed only triggers on change; selector
        // already on 2x screen rasterizes 1x if never fires.
        selector.setScaleFactor(self.scale);
        self.cx.text.measure_ctx_fn = measureTextWithCtx;
        self.cx.text.measure_ctx = @ptrCast(selector);
        // Outlet 3 + 4: no-context fallback and GlyphRun pipeline font parser (process-global,
        // registered per ownership stack, see text_hook_owners.zig). self already registered at
        // init:
        // update existing owner no-realloc, won't fail.
        installProcessTextHooks(g_text_hook_owners.push(self, selector) catch
            @panic("text hook owner update must not allocate"));
    }

    /// Wire the font family parser (render.FontRegistry).
    ///
    /// Applies to the currently active FontSelector (built-in, or one installed via
    /// setFontSelector). Since resolveFonts is the single measurement/render entry point, wiring
    /// here covers all four outlets.
    ///
    /// The registry is caller-held, its lifespan must cover the entire App; only a pointer is
    /// borrowed.
    pub fn setFontRegistry(self: *App, registry: *render.FontRegistry) void {
        const sel = self.renderer.fonts orelse &self.font_selector;
        sel.family_resolve_fn = &resolveFamilyFont;
        sel.family_resolve_ctx = @ptrCast(registry);
        self.font_registry = registry;
        // Immediately align current scale; if already on 2x screen at load, waiting until next
        // scale change to sync means first screen is blurry.
        registry.setScaleFactor(self.scale);
    }

    fn devicePtr(self: *App) *gpu.Backend.Device {
        return if (self.shared_gpu) |shared| &shared.device else &self.device;
    }
    fn queuePtr(self: *App) *gpu.Backend.Queue {
        return if (self.shared_gpu) |shared| &shared.queue else &self.queue;
    }
    /// Install (or clear) a hook run before each drawable acquisition; see
    /// `AcquireFaultHook`. Not available on Windows, whose painter has no
    /// separate acquisition step.
    pub fn setAcquireFaultHook(self: *App, hook: ?@import("renderer.zig").AcquireFaultHook) void {
        self.renderer.acquire_fault_hook = hook;
    }

    /// Change this window's title after creation (Window menu / taskbar /
    /// accessibility name). WindowConfig.title only sets the initial one.
    pub fn setTitle(self: *App, title: [:0]const u8) void {
        self.win.setTitle(title);
    }

    /// The GPU renderer behind this window (also available on Windows builds
    /// that use the shared renderer; see the Windows runtime).
    pub fn appRenderer(self: *App) ?*AppRenderer {
        return self.renderer;
    }

    /// Window content size in logical units (same meaning on every runtime).
    pub fn viewportLogicalSize(self: *const App) [2]f32 {
        return .{ self.viewport_w, self.viewport_h };
    }

    pub fn sharedImageStore(self: *App) ?*render.ImageTextureStore {
        if (comptime builtin.os.tag == .linux) return null;
        return if (self.shared_gpu) |shared| &shared.images else null;
    }

    pub fn deinit(self: *App) void {
        if (self.cx.hasActiveCalls()) @panic("App.deinit during an active UI call; request window close instead");
        if (self.destroying) return;
        self.exitCaretFlip();
        self.clearCaretPatch();
        const pool = AutoreleasePool.push();
        defer pool.pop();
        self.caret_exit.close();
        self.destroying = true;
        if (dev_control.enabled) dev_control.beginTeardown();
        defer if (dev_control.enabled) dev_control.endTeardown();
        if (dev_control.enabled) dev_control.detach(self);
        if (self.config.on_destroy) |callback| callback(self);
        if (comptime builtin.os.tag == .macos) {
            if (self.config.on_reopen != null) Window.setAppReopenHandled(false);
        }
        // Invalidate every native->Zig edge before releasing Cx/render state.
        // A closing window can still be inside live resize, IME composition, or
        // a drag session, so teardown order is part of the public contract.
        chrome_backend.setHitCallback(&self.win, null, null);
        self.cx.window_service = null;
        self.win.setRenderCallback(null, null);
        if (comptime @hasDecl(Window, "setLiveResizeTickCallback")) self.win.setLiveResizeTickCallback(null, null);
        self.renderer.present_size_probe = null;
        if (self.display_link_running) {
            self.win.stopDisplayLink();
            self.display_link_running = false;
        }
        if (g_recording_app == self) {
            self.renderer.setRecordingActive(false);
            const recording = self.win.windowRecordingStatus();
            g_last_recording = mapWindowRecordingState(if (recording.active != 0) self.win.stopWindowRecording() else recording);
            g_recording_app = null;
        }
        test_harness.unregisterScreenshotWindow(self);
        if (g_test_cx == self.cx) g_test_cx = null;
        if (g_screenshot_app == self) g_screenshot_app = null;
        // Cx.deinit owns the atomic discard + disable transition. Calling the
        // backend here as well would reintroduce a second IME state writer.
        // These are legacy process-wide hooks. Hand them back to the next live
        // App (or clear them when none is left) before either the Cx or
        // selector can be released: never leave a dangling callback behind,
        // and never strip the hooks from another still-open window (closing
        // DevTools used to break measurement in the main window).
        installProcessTextHooks(g_text_hook_owners.remove(self));
        self.cx.deinit();
        self.sdk.deinit();
        // WARNING: remove the external selector first, then touch font-derived caches.
        //
        // After setFontSelector, renderer.fonts points to the host's own FontSelector, whose
        // lifespan the
        // App does not manage. Typical host pattern:
        //   var app = try App.init(...);   defer app.deinit();
        //   const font_set = try loadFonts(...);  defer font_set.deinit();
        // defer is LIFO, so font_set frees first and App.deinit runs later:
        // deinitFontDerivedCache() then iterates a freed selector (EXC_BAD_ACCESS in
        // runtime.App.deinit).
        //
        // So the App falls back to the built-in selector before tearing down. The external selector
        // is
        // the caller's responsibility; we neither free it nor read it again. Both defer orders are
        // safe;
        // the lifespan contract must not depend on declaration order.
        if (self.renderer.fonts != &self.font_selector) {
            self.renderer.setFonts(&self.font_selector);
        }
        self.renderer.deinitFontDerivedCache();
        // Renderer fallback faces borrow the FontSystem library/context. Release
        // them while the manager and primary fonts still exist.
        self.renderer.deinit();
        self.allocator.destroy(self.renderer);
        for (self.fonts) |f| f.deinit();
        self.font_manager.deinit();
        self.surface.deinit();
        if (self.shared_gpu == null) {
            self.queue.deinit();
            self.device.deinit();
            self.instance.deinit();
        }
        self.win.deinit();
        const allocator = self.allocator;
        // g_font_selector_for_measure already fell back via ownership stack to next live App
        // (or null). External selector may be shared by multiple windows; only assert built-in.
        std.debug.assert(g_font_selector_for_measure != &self.font_selector);
        allocator.destroy(self);
    }

    /// Mount fn signature; runWith / mount accept this callback. Scope created and held
    /// by App; returned root node mounts directly.
    pub const MountFn = *const fn (cx: *ui.Cx, scope: *ui.Scope) anyerror!*ui.Node;

    /// Create root_scope, call mount_fn to build the UI tree, attach root to cx.
    /// Replaces the 4-line boilerplate every mountUI() would write.
    /// test-mode: rebinds the file-RPC harness target to this App. mount() registration is
    /// "last one wins"; in a multi-window host (DevTools auxiliary windows also use App.mount)
    /// g_test_cx / g_screenshot_app would point to the auxiliary window and all RPC
    /// keys/screenshots
    /// go to the wrong window. After creating an auxiliary window, the host calls this to take the
    /// main window back. No-op outside test-mode.
    pub fn rebindTestHarness(self: *App) void {
        if (!test_harness.enabled) return;
        g_test_cx = self.cx;
        g_screenshot_app = self;
        test_harness.registerScreenshotWindow(self.config.io, self, self.windowId(), captureWindowScreenshot, screenshotWindowClosing);
        test_harness.bindScreenshotWindow(self);
    }

    /// Replace the mounted UI at a host safe boundary (outside UI callbacks).
    /// A failed builder leaves an empty wrapper and portal, ready for another remount.
    pub fn remount(self: *App, mount_fn: MountFn) !void {
        self.cx.beginActiveUse();
        defer self.cx.endActiveUse();
        self.cx.unmount();
        self.mount(mount_fn) catch |err| {
            // Also reset any builder state before beginning the fallback transaction.
            self.cx.unmount();
            try self.mount(emptyRoot);
            return err;
        };
        self.cx.requestRedraw();
    }

    fn emptyRoot(cx: *ui.Cx, _: *ui.Scope) anyerror!*ui.Node {
        return ui.box(cx, .{ .width = .{ .grow = .{} }, .height = .{ .grow = .{} } }, .{});
    }

    pub fn mount(self: *App, mount_fn: MountFn) !void {
        self.cx.beginActiveUse();
        defer self.cx.endActiveUse();
        if (self.cx.root != null) return error.AlreadyMounted;
        // Build-first / commit-last transaction: any step failure must return the App to the
        // "unmounted"
        // state with no dangling pointers to freed memory. User idiom: defer app.deinit(), and
        // cx.deinit() runs first, re-traversing root_scope / root.
        //
        // The assignment cannot simply move to the end: mount_fn's cx.provide() calls
        // ensureRootScope(); if cx.root_scope is still null it creates and attaches another scope,
        // so
        // provide's context lands on an orphaned scope (consumers cannot see it) and our root_scope
        // has
        // no refs left. So it must be visible during build and rolled back on failure.
        const allocator = self.cx.allocator;
        // The window-root portal must exist before mount_fn runs. Popover / Tooltip build their
        // tree
        // inside mount_fn; if cx.popover_portal_root were filled after mount_fn returns, they would
        // degrade to anchored siblings and never use the portal. The portal is the window-level
        // containing block: absolute floating content below behaves like CSS position:fixed,
        // positioned only in viewport coords, independent of the trigger's ancestors.
        const app_root = try ui.box(self.cx, .{
            .width = .{ .grow = .{} },
            .height = .{ .grow = .{} },
        }, .{});
        var app_root_orphan = true;
        errdefer if (app_root_orphan) self.cx.freeDetachedNodeAfterScopeDispose(app_root);

        const portal = try ui.box(self.cx, .{
            .position = .absolute,
            .width = .{ .grow = .{} },
            .height = .{ .grow = .{} },
        }, .{});
        var portal_orphan = true;
        errdefer if (portal_orphan) self.cx.freeDetachedNodeAfterScopeDispose(portal);
        portal.component_name = "WindowOverlayPortal";
        const portal_ext = try portal.style.ensureExtFallible(allocator);
        portal_ext.z_index = ui.Cx.window_portal_z_index;
        portal_ext.hit_behavior = .children_only;
        // WARNING: do not use setHitTestVisible(false); hit-test recurses and cuts the entire
        // subtree
        // at invisible nodes (hit_runtime.buildRecursive: !participates -> return), making every
        // Modal/Sheet in the portal unclickable (x cannot close, mask does not dismiss).
        // The portal is explicitly children-only for pointer and window-chrome
        // queries: its transparent viewport must not block Header drag while children
        // (barrier/dialog) participate normally. Scope is created after both nodes; errdefer
        // disposes
        // the scope first so portaled content cleanup can safely access the portal, then destroys
        // the
        // tree.
        const root_scope = try ui.Scope.init(allocator, null, self.cx.owner);
        var root_scope_owned = true;
        errdefer if (root_scope_owned) {
            @import("mount_rollback.zig").rollback(self.cx, portal, null);
            app_root_orphan = false;
            portal_orphan = false;
        };

        self.cx.root_scope = root_scope;
        self.cx.root = app_root;
        // Portal temporarily detached tree, but pointer stable during mount; floating nodes
        // attach directly. After tree complete, commit entire portal as last child of app_root,
        // ensuring it draws above user tree.
        self.cx.popover_portal_root = portal;
        if (dev_control.enabled) try self.cx.prepareStyleGeneration();

        // Components may start transitions/animations during mount: first bind this window's
        // clock (multi-window: clock is global).
        self.cx.bindEventClock();
        const user_root = try mount_fn(self.cx, root_scope);

        // Next two appends are last failing steps in transaction. On failure, dispose scope
        // first (removes floating content from detached portal), then destroy orphaned user_root
        // / app_root; don't rely on default errdefer reverse.
        app_root.appendChild(allocator, user_root) catch |err| {
            @import("mount_rollback.zig").rollback(self.cx, portal, user_root);
            root_scope_owned = false;
            app_root_orphan = false;
            portal_orphan = false;
            return err;
        };
        app_root.appendChild(allocator, portal) catch |err| {
            @import("mount_rollback.zig").rollback(self.cx, portal, null);
            root_scope_owned = false;
            app_root_orphan = false;
            portal_orphan = false;
            return err;
        };
        portal_orphan = false; // Ownership transferred to app_root.

        // -- COMMIT --
        // All failing steps done. Below: all non-failing field assignments committed at once;
        // app_root ownership goes to cx (cx.deinit destroys entire tree).
        root_scope_owned = false;
        app_root_orphan = false;
        self.cx.is_mounted = true;
        self.cx.content_root = user_root;

        // E2E test harness: register cx reference + screenshot callback + start file RPC
        // server (when test-mode=true and the application did not bring its own).
        if (test_harness.enabled and self.config.builtin_test_harness) {
            g_test_cx = self.cx;
            g_screenshot_app = self;
            test_harness.registerScreenshotWindow(self.config.io, self, self.windowId(), captureWindowScreenshot, screenshotWindowClosing);
            test_harness.bindScreenshotWindow(self);
            test_harness.setInputObserver(traceHarnessInput);
            // ZENIT_E2E_MEASURE: memory/CPU/pacing runs drive input through the
            // harness but never screenshot or gate on invariants; they skip the
            // harness' per-frame work to see the production frame loop.
            const measuring = @import("zenit_environment").flag("ZENIT_E2E_MEASURE");
            // Per-frame render invariant check (repeat emission count via /stats for e2e gate).
            self.cx.paint_invariant_check = !measuring;
            // Enable presented frame retained copy so /screenshot reads actual presentation, not
            // new render (a full-window texture plus a copy per frame).
            self.renderer.retain_present_copy = !measuring;
            self.renderer.setRecordingContextCallback(self, appendWindowRecordingFrame);
            test_harness.setScreenshotCallback(captureScreenshot);
            test_harness.setRecordingCallbacks(startWindowRecording, windowRecordingStatus, stopWindowRecording);
            test_harness.setFrameStatsCallback(getFrameStats);
            if (comptime builtin.os.tag == .macos) test_harness.setCompositedCaptureCallback(macos_capture_composited_key_window);
            test_harness.setCpuPatchCallback(cpuPatchForHarness);
            test_harness.setResetTimingCallback(resetTiming);
            test_harness.setWindowCommandCallback(windowCommandForHarness);
            test_harness.setResizeWindowCallback(resizeWindowForHarness);
            test_harness.setQuitCallback(quitForHarness);
            test_harness.setVisualQualityCallback(visualQualityForHarness);
            test_harness.setUiJsonMetaCallback(getUiJsonMetaForHarness);
            // A harness app is supervised: the E2E runner stops it with SIGTERM and requires a
            // clean exit. Installed before the file-RPC server claims its directory, so a claimed
            // directory (owner.json) tells the runner the app now quits gracefully on SIGTERM.
            quit_signal.install();
            test_harness.init(self.config.io, getTestCx, wakeTestHarness);
        }
    }

    /// Wake the run loop from any thread (device SDK callbacks, GPU layer
    /// streams) so pending work is handled without waiting for a pump timeout.
    pub fn wakeFromAnyThread() void {
        platform.Window.postEmptyEvent();
    }

    /// one-stop: mount + run main loop. recommended entry.
    /// ```
    /// try app.runWith(mountUI); // mountUI: fn(*ui.Cx, *ui.Scope) !*ui.Node
    /// ```
    pub fn runWith(self: *App, mount_fn: MountFn) !void {
        try self.mount(mount_fn);
        try self.run();
    }

    pub fn setMenuModel(self: *App, model: system_sdk.MenuModel) !void {
        try self.sdk.setMenuModel(model);
    }

    pub fn bindMenuCommand(self: *App, command_id: u64, action: ui.actions.Action) void {
        self.cx.bindCommandAction(command_id, action);
    }

    /// Test builds, macOS: a left-button press / release / drag as a native event through the
    /// real pump, so the window's title-bar policy (drag regions, double-click action) sees it
    /// like a physical click. The harness pointer commands inject below that layer.
    pub fn postNativeMouseForTesting(self: *App, kind: enum { down, up, dragged }, x: f32, y: f32, click_count: u8) !void {
        if (!@import("build_options").test_mode) return error.TestModeRequired;
        if (comptime builtin.os.tag != .macos) return error.UnsupportedNativePointer;
        if (!self.win.postMouseForTesting(switch (kind) {
            .down => .down,
            .up => .up,
            .dragged => .dragged,
        }, x, y, click_count)) return error.NativePointerUnavailable;
    }
    /// Test builds, macOS: presses claimed by the title-bar policy so far (drag or double-click action).
    pub fn titlebarPressesForTesting(self: *App) u64 {
        if (!@import("build_options").test_mode) return 0;
        if (comptime builtin.os.tag != .macos) return 0;
        return self.win.titlebarPressesForTesting();
    }
    /// Test builds, macOS: window frame in screen coordinates (origin bottom-left): x, y, w, h.
    pub fn windowFrameForTesting(self: *App) [4]f32 {
        if (!@import("build_options").test_mode) return @splat(0);
        if (comptime builtin.os.tag != .macos) return @splat(0);
        return self.win.frameForTesting();
    }
    pub fn postHeaderPointerForTesting(self: *App, x: f32, y: f32, right: bool) !void {
        if (!@import("build_options").test_mode) return error.TestModeRequired;
        try chrome_backend.postHeaderPointer(&self.win, x, y, right);
    }
    pub fn postHeaderSystemHoverForTesting(self: *App, edge: bool) !void {
        if (!@import("build_options").test_mode) return error.TestModeRequired;
        try chrome_backend.postHeaderSystemHover(&self.win, edge);
    }
    pub fn headerReadyForTesting(self: *App) bool {
        if (!@import("build_options").test_mode) return false;
        return chrome_backend.headerReadyForTesting(&self.win);
    }

    pub fn windowId(self: *const App) system_sdk.events.WindowId {
        return self.cx.window_id;
    }

    /// Programmatically make this window the active/key window. AppKit also
    /// establishes the window's Metal view as first responder for IME/Edit
    /// command routing.
    pub fn activate(self: *App) void {
        self.win.activate();
    }

    /// Run main loop until window closes. Call mount / runWith to set up UI first, or use
    /// older "manually write mountUI then app.run()" flow. Advanced: manual pump +
    /// processEvents + frame, control cadence yourself.
    pub fn run(self: *App) !void {
        // First frame always renders (needs_redraw defaults true as backup, belt-and-suspenders).
        var force_frame = true;
        const display_link_mode = self.config.frame_pacing == .display_link;
        // ZENIT_DEBUG_FRAMEPACE=1: frame pacing stats, one line per 120 consecutive render
        // frames with mean/min/max/stddev dt (ms). Verify vsync lock (60Hz should tight 16.67ms,
        // no 16/33ms beat pattern). Idle gaps (>100ms) excluded.
        const pace_debug = @import("zenit_environment").flag("ZENIT_DEBUG_FRAMEPACE");
        // ZENIT_DEBUG_JANK=1: per-frame probe, logs line when consecutive render dt > 20ms
        // (skip >100ms as idle gap). Pinpoint animation stutter.
        const jank_debug = @import("zenit_environment").flag("ZENIT_DEBUG_JANK");
        // ZENIT_DEBUG_WAKES=1: host wake accounting, one line per second with any wake.
        const wake_debug = @import("zenit_environment").flag("ZENIT_DEBUG_WAKES");
        var jank_prev: ?@import("zenit_time").Instant = null;
        var pace_prev: ?@import("zenit_time").Instant = null;
        var pace_dts: [120]f64 = undefined;
        var pace_n: usize = 0;
        while (!self.should_quit) {
            // SIGTERM/SIGINT after quit_signal.install(): leave through the normal shutdown.
            if (quit_signal.requested()) {
                self.should_quit = true;
                break;
            }
            const pool = AutoreleasePool.push();
            defer pool.pop();
            if (comptime builtin.os.tag == .macos) zenit_memory_loop_begin();
            // .poll: timed polling.
            // .display_link: pump uses a long timeout (pure block); the link wakes at each vsync
            // via an empty
            //   event; a stopped (idle) link is woken by input events, with timeout clamped to the
            //   nearest
            //   wake deadline (cursor blink scheduleRedrawAfterNs / deferred tasks), fallback
            //   idle_wait_ms.
            const base_timeout: u32 = if (display_link_mode) self.computeIdleTimeoutMs() else blk: {
                self.last_wake_reason = .fallback;
                break :blk self.config.pump_timeout_ms;
            };
            var pump_timeout = base_timeout;
            if (display_link_mode) if (test_harness.streamNextDelayNs()) |delay| {
                const stream_ms = streamWakeMs(delay);
                if (stream_ms < pump_timeout) {
                    pump_timeout = stream_ms;
                    self.last_wake_reason = .harness;
                }
            };
            if (dev_control.active() and 16 < pump_timeout) {
                pump_timeout = 16;
                self.last_wake_reason = .preview;
            }
            const pump_started = @import("zenit_time").monotonicTimestamp(self.config.io);
            const pump_result = self.sdk.pump(pump_timeout) catch |err| {
                std.log.scoped(.zenit_runtime).err("sdk.pump failed: {s}", .{@errorName(err)});
                return err;
            };
            const had_events = self.sdk.events().len > 0 or pump_result.requested_redraw;
            const woken = had_events or pumpWokeEarly(pump_started, @import("zenit_time").monotonicTimestamp(self.config.io), pump_timeout);
            // Accounted on every path out of this iteration (quit, surface reconfigure failure).
            var rendered_this_wake = false;
            const submitted_before = self.renderer.frame_count;
            defer {
                self.wake_stats.note(woken, rendered_this_wake, self.renderer.frame_count -| submitted_before, self.last_wake_reason);
                if (wake_debug) self.printWakeStats();
            }
            // Render at least one frame after any input event: hover/cursor paths don't guarantee
            // needs_redraw flip.
            if (pointer_isolation.requestsFrame(test_harness.enabled and isolateOsPointer(), test_harness.enabled and pointer_isolation.keyboardEnabled(), self.sdk.events()) or pump_result.requested_redraw) force_frame = true;
            self.processEvents();
            if (dev_control.enabled) dev_control.drain();
            // E2E test harness: consume command queue (when test-mode=true).
            if (test_harness.enabled) {
                if (test_harness.drainCommandsRequestFrame()) force_frame = true;
            }
            if (self.should_quit) break;
            try self.maybeReconfigureSurface();

            // Idle frame gate: skip the entire GPU acquire/encode/present when the tree is clean,
            // no
            // animations are running and no deferred work is pending.
            // needs_redraw is consumed by advanceFrameClock at the frame edge (cleared after the
            // clock
            // read); do not clear it early here, or this wakeup's clock freezes and time-driven
            // overlay
            // entry animations stick at 0.
            _ = self.renderer.pollBackdropLuminance(self.cx);
            if (!self.shouldRenderAutomaticFrame(force_frame)) {
                self.maybeTrimIdle();
            } else {
                rendered_this_wake = true;
                force_frame = false;
                const jank_t0 = if (jank_debug) @import("zenit_time").Instant.now(self.config.io) catch null else null;
                try self.frameAfterChromeSync();
                // CPU patch frames do not delay the trim; continuous typing
                // would otherwise never see a non-rendering wakeup.
                self.maybeTrimIdle();
                if (test_harness.enabled) test_harness.afterFrame();
                if (jank_debug) {
                    if (@import("zenit_time").Instant.now(self.config.io) catch null) |now| {
                        const cpu_ms = if (jank_t0) |t0| @as(f64, @floatFromInt(now.since(t0))) / 1e6 else 0;
                        if (jank_prev) |prev| {
                            const dt_ms = @as(f64, @floatFromInt(now.since(prev))) / 1e6;
                            if (dt_ms > 20.0 and dt_ms < 100.0) {
                                std.debug.print("[jank] dt={d:.1}ms frame_wall={d:.1}ms\n", .{ dt_ms, cpu_ms });
                            }
                        }
                        jank_prev = now;
                    }
                }
                if (pace_debug) {
                    if (@import("zenit_time").Instant.now(self.config.io) catch null) |now| {
                        if (pace_prev) |prev| {
                            const dt_ms = @as(f64, @floatFromInt(now.since(prev))) / 1e6;
                            if (dt_ms < 100.0) {
                                pace_dts[pace_n] = dt_ms;
                                pace_n += 1;
                                if (pace_n == pace_dts.len) {
                                    var sum: f64 = 0;
                                    var min: f64 = pace_dts[0];
                                    var max: f64 = pace_dts[0];
                                    for (pace_dts) |d| {
                                        sum += d;
                                        min = @min(min, d);
                                        max = @max(max, d);
                                    }
                                    const mean = sum / @as(f64, @floatFromInt(pace_dts.len));
                                    var var_sum: f64 = 0;
                                    for (pace_dts) |d| var_sum += (d - mean) * (d - mean);
                                    const stddev = @sqrt(var_sum / @as(f64, @floatFromInt(pace_dts.len)));
                                    std.log.scoped(.zenit_framepace).info(
                                        "{d} frames: mean={d:.2}ms min={d:.2}ms max={d:.2}ms stddev={d:.2}ms",
                                        .{ pace_dts.len, mean, min, max, stddev },
                                    );
                                    pace_n = 0;
                                }
                            }
                        }
                        pace_prev = now;
                    }
                }
            }
        }
        // Stop link on exit main loop (destroy_window also backstops stop+release).
        if (self.display_link_running) {
            self.win.stopDisplayLink();
            self.display_link_running = false;
        }
    }

    /// display-link mode pump timeout: min(idle_wait_ms, distance to nearest wake deadline).
    /// The built-in test harness clamps to 16ms: its e2e RPC commands live in
    /// files and a pure event block won't wake. An application that disables
    /// it (`builtin_test_harness = false`) serves its own harness and wakes the
    /// pump itself, so its test builds keep the production wait.
    fn builtinHarnessPolls(self: *const App) bool {
        return test_harness.enabled and self.config.builtin_test_harness;
    }

    /// Host wake accounting since the window opened (see WakeStats).
    pub fn wakeStats(self: *const App) WakeStats {
        return self.wake_stats;
    }

    fn printWakeStats(self: *App) void {
        printWakeLine(self.wake_stats, @import("zenit_time").monotonicTimestamp(self.config.io), &self.wake_debug_printed_ns);
    }

    fn computeIdleTimeoutMs(self: *App) u32 {
        var reason: WakeReason = .fallback;
        defer self.last_wake_reason = reason;
        var timeout_ms: u64 = self.config.idle_wait_ms;
        if (self.builtinHarnessPolls() and timeout_ms > 16) {
            timeout_ms = 16;
            reason = .harness;
        }
        const now = @import("zenit_time").monotonicTimestamp(self.cx.io);
        // Occluded: no frame will render, so animation/caret/redraw deadlines
        // must not keep waking the loop. Input and the occlusion notification
        // still wake the native pump; resource maintenance, application timers
        // and ready deferred work are scheduled.
        if (self.occluded) {
            if (self.cx.hasReadyWork() and 1 < timeout_ms) {
                timeout_ms = 1;
                reason = .cx_deadline;
            }
            if (self.cx.inboxDelayWhileUnrenderedNs()) |delay_ns| {
                WakeClamp.apply(&timeout_ms, &reason, @max(1, (delay_ns +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms), .cx_deadline);
            }
            if (self.cx.nextTimerDelayNs()) |delay_ns| {
                WakeClamp.apply(&timeout_ms, &reason, @max(1, (delay_ns +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms), .cx_deadline);
            }
            if (self.idle_trim_due_ns) |due| {
                const left: u64 = if (due > now) @intCast(due - now) else 0;
                WakeClamp.apply(&timeout_ms, &reason, @max(1, (left + std.time.ns_per_ms - 1) / std.time.ns_per_ms), .maintenance);
            }
            if (self.renderer.nextOffscreenMaintenanceDelayNs()) |delay_ns| {
                WakeClamp.apply(&timeout_ms, &reason, @max(1, (delay_ns +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms), .maintenance);
            }
            return @intCast(timeout_ms);
        }
        const retry_at = @max(self.surface_retry_at_ns, if (self.caret_exit.pending) self.caret_exit.retry_at_ns else 0);
        // Expired phase/timer deadlines cannot bypass a failed surface/GPU
        // attempt. Input still wakes the native pump and interrupts this wait.
        if (retry_at > now) {
            const left: u64 = @intCast(retry_at - now);
            WakeClamp.apply(&timeout_ms, &reason, @max(1, (left + std.time.ns_per_ms - 1) / std.time.ns_per_ms), .retry);
            return @intCast(timeout_ms);
        }
        if (self.caret_quiet_since_ns) |start| {
            if (!self.caret_flipping) {
                const caret_ms = self.caret_admission.wakeMs(
                    now,
                    start,
                    @max(self.caret_idle_delay_ns, self.cx.caret_half_ns),
                    if (self.cx.caret_phase_valid) self.cx.caret_next_ns else null,
                );
                if (caret_ms < timeout_ms) {
                    timeout_ms = caret_ms;
                    reason = .caret;
                }
            }
        }
        // A just-submitted backdrop measurement may finish after the last UI
        // frame. Poll it promptly without keeping GPU rendering awake.
        if (self.renderer.hasPendingBackdropLuminance()) WakeClamp.apply(&timeout_ms, &reason, 16, .glass);
        if (self.glass_refresh_due_ns) |due| {
            const left: u64 = if (due > now) @intCast(due - now) else 0;
            WakeClamp.apply(&timeout_ms, &reason, @max(1, (left + std.time.ns_per_ms - 1) / std.time.ns_per_ms), .glass);
        }
        if (self.idle_trim_due_ns) |due| {
            const left: u64 = if (due > now) @intCast(due - now) else 0;
            WakeClamp.apply(&timeout_ms, &reason, @max(1, (left + std.time.ns_per_ms - 1) / std.time.ns_per_ms), .maintenance);
        }
        if (self.renderer.nextOffscreenMaintenanceDelayNs()) |delay_ns| {
            WakeClamp.apply(&timeout_ms, &reason, @max(1, (delay_ns +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms), .maintenance);
        }
        if (self.cx.nextWakeDelayNs()) |delay_ns| {
            // Ceil + at least 1ms: premature wake idles one cycle then sleeps; late wake
            // perceptible
            // latency.
            const delay_ms = (delay_ns + std.time.ns_per_ms - 1) / std.time.ns_per_ms;
            WakeClamp.apply(&timeout_ms, &reason, @max(delay_ms, 1), .cx_deadline);
        }
        return @intCast(timeout_ms);
    }

    /// Each wake start/stop CVDisplayLink by want. Start immediate (next vsync guaranteed);
    /// stop debounced 2x, animation finish frames often jitter at clean/dirty boundary,
    /// immediate stop causes rapid link churn.
    fn syncDisplayLink(self: *App, want: bool) void {
        if (want) {
            self.idle_streak = 0;
            if (!self.display_link_running) {
                self.win.startDisplayLink();
                self.display_link_running = true;
            }
        } else if (self.display_link_running) {
            self.idle_streak +|= 1;
            if (self.idle_streak >= 2) {
                self.win.stopDisplayLink();
                self.display_link_running = false;
            }
        }
    }

    fn displayRenderTick(self: *const App) ?u64 {
        if (self.config.frame_pacing != .display_link) return null;
        if (comptime @hasDecl(Window, "getDisplayTick")) return self.win.getDisplayTick();
        return null;
    }

    fn displayPresentationSample(self: *const App) ?ui.Cx.PresentationSample {
        if (self.config.frame_pacing != .display_link) return null;
        if (comptime @hasDecl(Window, "getDisplayTiming")) {
            const timing = self.win.getDisplayTiming();
            return .{
                .tick = timing.tick,
                .target_time_ms = if (timing.target_time_seconds > timing.current_time_seconds and timing.current_time_seconds > 0)
                    timing.target_time_seconds * 1000
                else
                    null,
                .period_ms = 1000.0 / @as(f64, @floatCast(@max(1.0, self.cx.display_refresh_hz))),
            };
        }
        return null;
    }

    fn interruptCaretBackoff(self: *App) bool {
        return @import("caret_flip_lifecycle.zig").interruptBackoff(&self.caret_activity, self.cx.input_epoch, self.resize_epoch, self.resize_frame_pending, &self.caret_exit.retry_at_ns, &self.surface_retry_at_ns);
    }

    /// Native occlusion (or the harness override). Before the first native
    /// notification the window counts as visible, so startup frames render as
    /// before; background E2E and a pending fullscreen prewarm stay visible
    /// (macos_should_render_window).
    fn windowOccluded(self: *App) bool {
        if (comptime test_harness.enabled) if (self.occlusion_override) |forced| return forced;
        if (comptime builtin.os.tag != .macos or gpu.backend_kind != .metal) return false;
        const generation = macos_window_occlusion_generation(self.win.window_ptr);
        if (generation == self.occlusion_generation) return self.occluded;
        self.occlusion_generation = generation;
        return macos_should_render_window(self.win.window_ptr) == 0;
    }

    /// Track occlusion transitions. Becoming occluded stops the display link
    /// and runs the idle trim now (drawables purged; offscreen pool, retained
    /// copy, caret scratch, sprites and scratch storage released), repeating
    /// on the usual idle stages. Becoming visible again requests a frame; the
    /// released resources are recreated lazily and that frame redraws in full,
    /// exactly as the first frame after an idle trim. Returns true while
    /// occluded: automatic frames are skipped.
    fn syncOcclusion(self: *App) bool {
        const occluded = self.windowOccluded();
        if (occluded == self.occluded) return occluded;
        self.occluded = occluded;
        self.renderer.invalidatePresentedPaint();
        if (occluded) {
            if (self.display_link_running) {
                self.win.stopDisplayLink();
                self.display_link_running = false;
            }
            self.idle_streak = 0;
            if (self.idle_trim_delay_ns != 0) {
                self.idle_trim_stage = 0;
                self.idle_trim_due_ns = @import("zenit_time").monotonicTimestamp(self.cx.io);
            }
        } else {
            self.cx.needs_redraw = true;
        }
        return occluded;
    }

    fn shouldRenderAutomaticFrame(self: *App, forced: bool) bool {
        self.caret_tick_only = false;
        if (comptime test_harness.enabled) if (self.caret_test_hold) return false;
        if (self.syncOcclusion()) {
            // No frame renders while occluded, but the application keeps time: timers fire and
            // deferred work drains as when visible. What they mark dirty shows on the first
            // visible frame.
            self.cx.fireDueTimers();
            if (self.cx.inboxDelayWhileUnrenderedNs() == 0) _ = self.cx.deliverInboxes();
            if (self.cx.hasReadyWork()) _ = self.drainDeferredTimed();
            return false;
        }
        // Preparation can enqueue CPU cleanup (retired payloads/node frees). Drain it
        // before deciding to exit; a task that changes UI still sets needs_redraw/dirty.
        if (self.caret_flipping or self.caret_quiet_since_ns != null) _ = self.drainDeferredTimed();
        chrome_controller.syncChrome(self);
        self.caret_admission.observe(self.cx.input_epoch, self.cx.world.mutation_epoch);
        const urgent = self.interruptCaretBackoff();
        if (self.surface_retry_at_ns != 0) {
            const now = @import("zenit_time").monotonicTimestamp(self.config.io);
            if (now < self.surface_retry_at_ns) {
                self.cx.scheduleRedrawAfterNs(@intCast(self.surface_retry_at_ns - now));
                return false;
            }
            self.surface_retry_at_ns = 0;
        }
        if (self.caret_exit.pending) _ = self.cx.processScheduledRedraw();
        const retry_delay = self.caret_exit.retryDelay(@import("zenit_time").monotonicTimestamp(self.cx.io));
        if (self.caret_exit.pending and retry_delay > 0) {
            self.cx.scheduleRedrawAfterNs(retry_delay);
            self.syncDisplayLink(false);
            return false;
        }
        self.cx.caret_flip_host = self.caret_flip_enabled and !self.renderer.caret_flip_disabled;
        // Read before wantsFrame consumes an expired scheduled-redraw deadline.
        const deadline_due = if (self.cx.nextWakeDelayNs()) |delay| delay == 0 else false;
        const force_frame = urgent or forced or self.resize_frame_pending or !self.config.idle_skip_frames;
        // External frame sources (custom GPU layers) are polled unconditionally: a
        // forced/input frame short-circuits wantsFrame, and a continuous drag must
        // not starve a device stream of its latch.
        const sources = self.cx.pollFrameSources();
        var want = sources or force_frame or self.caret_exit.pending or self.cx.wantsFrame() or self.renderer.recording_active;
        if (self.caret_flip_enabled and !self.renderer.caret_flip_disabled) {
            var native_changed = false;
            const host = self.caretHostState();
            if (self.caret_host) |previous| native_changed = !std.meta.eql(previous, host);
            self.caret_host = host;
            // Reset the quiet interval on *every* transition tick, not only its
            // beginning/end generation. A long AppKit animation cannot admit,
            // and an active caret-flip still schedules its replacement frame,
            // but an ordinary idle window must not force a full GPU frame just
            // because native host state changed (e.g. window movement).
            if (native_changed) {
                if (self.caret_debug and self.caret_flipping) {
                    std.log.info("[caret-flip] exit forced={} needs={} ready={} scene={} native={} luma={}", .{
                        force_frame, self.cx.needs_redraw, self.cx.hasReadyWork(), self.cx.hasPendingSceneWork(), native_changed, self.renderer.hasPendingBackdropLuminance(),
                    });
                    if (self.cx.root) |root| std.log.info("[caret-flip] root dirty={any}", .{root.frame_state.state_bits.dirty});
                }
                self.exitCaretFlip();
                want = want or self.caret_exit.pending;
            }
            if (host.blocked) {
                self.caret_gate_blocked +%= 1;
                self.exitCaretFlip();
                want = want or self.caret_exit.pending;
            }
            const now = @import("zenit_time").monotonicTimestamp(self.cx.io);
            if (want) {
                if (self.caret_debug and self.caret_flipping) {
                    std.log.info("[caret-flip] exit forced={} needs={} ready={} scene={} native={} luma={}", .{
                        force_frame, self.cx.needs_redraw, self.cx.hasReadyWork(), self.cx.hasPendingSceneWork(), native_changed, self.renderer.hasPendingBackdropLuminance(),
                    });
                    if (self.cx.root) |root| std.log.info("[caret-flip] root dirty={any}", .{root.frame_state.state_bits.dirty});
                }
                self.exitCaretFlip();
            } else if (!host.blocked and self.cx.caret_phase_valid and self.cx.caret_rect_count > 0 and !self.cx.caret_rect_overflow and !self.renderer.has_external_encoder) {
                const phase_changed = self.updateCaretPhase(now);
                if (self.caret_flipping) {
                    if (comptime gpu.backend_kind == .metal) {
                        if (phase_changed) {
                            macos_caret_patch_show(self.win.getNativeSurfaceHandle(), @intFromBool(self.cx.caret_visible));
                            traceCaretFlip(self.cx.caret_visible);
                        }
                    }
                } else {
                    if (self.caret_quiet_since_ns == null) self.caret_quiet_since_ns = now;
                    if (now - self.caret_quiet_since_ns.? >= @max(self.caret_idle_delay_ns, self.cx.caret_half_ns) and self.caret_admission.ready(now)) {
                        self.enterCaretFlip() catch |err| {
                            std.log.warn("[caret-flip] entry failed: {s}", .{@errorName(err)});
                            self.exitCaretFlip();
                            self.cx.needs_redraw = true;
                            if (self.cx.root) |root| root.markSubtreeDirty();
                            self.caret_admission.painted(self.cx.world.mutation_epoch);
                            if (err == error.CaretTraceFailed) {
                                self.should_quit = true;
                                return false;
                            }
                            self.cx.needs_redraw = true;
                            want = true;
                        };
                    } else if (phase_changed) {
                        // Admission hysteresis must not freeze the visible caret. A
                        // caret-only normal frame preserves the content quiet clock.
                        self.caret_tick_only = true;
                        self.cx.needs_redraw = true;
                        want = true;
                    }
                }
            } else {
                self.exitCaretFlip();
                // Unsupported/fully clipped declarations must still blink normally.
                if (self.cx.caret_phase_valid and self.updateCaretPhase(now)) {
                    self.caret_tick_only = true;
                    self.cx.needs_redraw = true;
                    want = true;
                }
            }
        }
        // Denying a duplicate tick must keep an active display link running.
        if (self.config.frame_pacing == .display_link) self.syncDisplayLink(want);
        return self.display_tick_gate.shouldRender(self.displayRenderTick(), .{
            .wants_frame = want,
            .forced = force_frame,
            .deadline_due = deadline_due,
        });
    }

    pub fn caretWindowNumber(self: *App) i32 {
        if (comptime gpu.backend_kind != .metal) return 0;
        return macos_caret_window_number(self.win.window_ptr);
    }
    pub fn caretWindowVisible(self: *App) bool {
        if (comptime gpu.backend_kind != .metal) return false;
        return macos_caret_window_visible(self.win.window_ptr) != 0;
    }

    pub fn caretPatchCount(self: *App) u32 {
        if (comptime gpu.backend_kind != .metal) return 0;
        return macos_caret_patch_count(self.caret_patch_layer orelse self.win.getNativeSurfaceHandle());
    }

    /// Harness-only fault injection holds the failed exit until an explicit retry
    /// or close, so a later automatic frame cannot hide a lost-patch regression.
    pub fn testCaretFrameFailure(self: *App, kind: []const u8) !void {
        if (comptime !test_harness.enabled or gpu.backend_kind != .metal) return error.TestModeRequired;
        if (!self.caret_flipping) return error.NotFlipping;
        self.caret_test_hold = true;
        self.exitCaretFlip();
        if (std.mem.eql(u8, kind, "gpu") or std.mem.eql(u8, kind, "missing")) {
            self.caret_test_replacement_fault = if (std.mem.eql(u8, kind, "gpu")) 1 else 2;
            self.caret_test_hold = false;
            self.resize_frame_pending = true;
            self.resize_epoch +%= 1;
            self.consecutive_surface_timeouts = 5;
            try self.frame(); // real frame; injected completion error is caught above
            return;
        }
        if (std.mem.eql(u8, kind, "gate")) {
            const saved = self.display_tick_gate;
            defer self.display_tick_gate = saved;
            self.display_tick_gate.didRender(17);
            if (!self.display_tick_gate.shouldRender(17, .{ .wants_frame = true })) return error.FrameRejected;
            return error.GateDidNotReject;
        }
        if (std.mem.eql(u8, kind, "timeout") or std.mem.eql(u8, kind, "timeout20")) {
            const Fault = struct {
                fn fail(_: ?*anyopaque) bool {
                    return true;
                }
            };
            const saved = self.renderer.acquire_fault_hook;
            defer self.renderer.acquire_fault_hook = saved;
            self.renderer.acquire_fault_hook = .{ .ctx = self, .should_fail = Fault.fail };
            const attempts: usize = if (std.mem.eql(u8, kind, "timeout20")) 20 else 1;
            for (0..attempts) |_| try self.frame();
            return error.SurfaceTimeoutInjected;
        }
        if (std.mem.eql(u8, kind, "encode")) {
            self.renderer.fail_after_encode_for_testing = true;
            try self.frame();
            return error.EncodeFailureNotInjected;
        }
        return error.UnknownCaretFault;
    }

    pub fn testCaretRetry(self: *App) !void {
        if (comptime !test_harness.enabled) return error.TestModeRequired;
        self.caret_test_hold = false;
        self.caret_test_replacement_fault = 0;
        self.caret_exit.retry_at_ns = 0;
        self.surface_retry_at_ns = 0;
        try self.frame();
    }

    pub fn testCaretEnvironment(self: *App, kind: c_int) void {
        if (comptime !test_harness.enabled or gpu.backend_kind != .metal) return;
        macos_caret_test_environment(self.win.window_ptr, kind);
    }

    pub fn testCaretEnter(self: *App) !void {
        if (comptime !test_harness.enabled) return error.TestModeRequired;
        try self.enterCaretFlip();
    }

    pub fn testCaretScratchFailure(self: *App) !void {
        if (comptime !test_harness.enabled) return error.TestModeRequired;
        self.renderer.caret_test_scratch_oom = true;
        defer self.renderer.caret_test_scratch_oom = false;
        try self.enterCaretFlip();
    }

    pub fn testCaretIsolationFailure(self: *App, stage: u8) !void {
        if (comptime !test_harness.enabled) return error.TestModeRequired;
        self.renderer.caret_test_isolation_unavailable = stage;
        defer self.renderer.caret_test_isolation_unavailable = 0;
        try self.enterCaretFlip();
    }

    /// 0: unavailable/PM attended stage, 1: actual WindowServer image, -1: write error.
    /// This path deliberately does not exit flipping or read renderer textures.
    pub fn captureCompositedWindow(self: *App, path: []const u8) !bool {
        if (comptime gpu.backend_kind != .metal) return error.UnsupportedPlatform;
        const zero = try self.allocator.dupeSentinel(u8, path, 0);
        defer self.allocator.free(zero);
        const status = macos_caret_capture_window(self.win.window_ptr, zero);
        if (status < 0) return error.WindowCaptureWriteFailed;
        return status == 1;
    }

    fn updateCaretPhase(self: *App, now: i128) bool {
        if (now < self.cx.caret_next_ns) return false;
        const steps = @divTrunc(now - self.cx.caret_next_ns, self.cx.caret_half_ns) + 1;
        if (@mod(steps, 2) == 1) self.cx.caret_visible = !self.cx.caret_visible;
        if (self.caret_flipping) {
            self.caret_flips += @intCast(steps);
            self.caret_last_flip_ns = now;
        }
        self.cx.caret_next_ns += steps * self.cx.caret_half_ns;
        return true;
    }

    fn exitCaretFlip(self: *App) void {
        if (self.caret_flipping) self.renderer.traceCaretBoundary("caret-exit", self.cx.input_epoch);
        if (self.caret_flipping or self.caret_preparing or self.caret_exit.pending) {
            self.caret_exit.begin();
            // The handoff replaces the caret patch inside a GPU frame's native
            // transaction (completeCaretReplacement reads its command). A CPU
            // patch frame has no command: every retry fails and the caret flip
            // is abandoned for the window's lifetime.
            if (comptime @import("cpu_patch.zig").supported) self.renderer.cpu_patch.force_gpu = true;
            self.renderer.retained_valid = false;
            self.renderer.offscreen_pool.invalidateRetainedContents();
            if (self.cx.root) |root| root.markSubtreeDirty();
            self.cx.needs_redraw = true;
        }
        self.caret_flipping = false;
        self.caret_quiet_since_ns = null;
    }

    fn clearCaretPatch(self: *App) void {
        if (comptime gpu.backend_kind != .metal) return;
        if (self.caret_patch_layer) |layer| {
            macos_caret_patch_clear(layer);
            macos_caret_patch_host_release(layer);
            self.caret_patch_layer = null;
        }
    }

    fn repaintCaretPreparation(self: *App, visible: bool) !void {
        self.cx.caret_paint_override = visible;
        self.cx.needs_redraw = true;
        if (self.cx.root) |root| root.markSubtreeDirty();
        self.renderer.offscreen_pool.invalidateRetainedContents();
        self.renderer.frame_damage.invalidate();
        self.renderer.background_damage.invalidate();
        self.renderer.background_valid = false;
        try self.renderer.frame(self.cx, self.viewport_w, self.viewport_h, self.scale);
    }

    fn caretHostState(self: *App) CaretHost {
        const drawable = self.win.getDrawableSize();
        const size = self.win.getSize();
        const scale = self.win.getScaleFactor();
        return .{
            .signature = if (comptime gpu.backend_kind == .metal) macos_caret_native_signature(self.win.window_ptr) else 0,
            .surface = @intFromPtr(self.renderer.surface),
            .layer = @intFromPtr(self.win.getNativeSurfaceHandle()),
            .drawable = drawable,
            .viewport = .{ @floatFromInt(size[0]), @floatFromInt(size[1]) },
            .scale = scale,
            .blocked = (if (comptime gpu.backend_kind == .metal)
                macos_caret_native_ready(self.win.window_ptr) == 0 or
                    @intFromPtr(self.surface.layer) != @intFromPtr(self.win.getNativeSurfaceHandle()) or
                    self.surface.extent.width != drawable[0] or self.surface.extent.height != drawable[1]
            else
                true) or self.renderer.surface != &self.surface or
                self.resize_frame_pending or drawable[0] == 0 or drawable[1] == 0 or
                drawable[0] != self.current_drawable_w or drawable[1] != self.current_drawable_h or
                @as(f32, @floatFromInt(size[0])) != self.viewport_w or @as(f32, @floatFromInt(size[1])) != self.viewport_h or
                scale <= 0 or scale != self.scale,
        };
    }

    fn checkCaretHost(self: *App, prepared_for: CaretHost) !void {
        if (!prepared_for.accepts(self.caretHostState())) return error.CaretHostTransition;
    }

    fn enterCaretFlip(self: *App) !void {
        self.caret_attempts +%= 1;
        self.prepareCaretFlip() catch |err| {
            const counter = switch (err) {
                error.CaretOccluded => &self.caret_rejections.occluded,
                error.CaretPatchUnavailable => &self.caret_rejections.patch_unavailable,
                error.CaretPreparationGpuFailed => &self.caret_rejections.preparation_gpu_failed,
                error.CaretHostTransition => &self.caret_rejections.host_transition,
                error.CaretPreparationBusy => &self.caret_rejections.busy,
                error.CaretRendererDisabled => &self.caret_rejections.renderer_disabled,
                else => &self.caret_rejections.other,
            };
            counter.* +%= 1;
            switch (err) {
                error.CaretOccluded, error.CaretPatchUnavailable, error.CaretPreparationGpuFailed => self.caret_admission.failed(@import("zenit_time").monotonicTimestamp(self.cx.io), self.caret_idle_delay_ns),
                else => {},
            }
            self.caret_admission.painted(self.cx.world.mutation_epoch);
            return err;
        };
    }

    fn prepareCaretFlip(self: *App) !void {
        if (comptime gpu.backend_kind != .metal) return;
        if (self.renderer.caret_flip_disabled) return error.CaretRendererDisabled;
        const host = self.caretHostState();
        // Enforce the boundary here as well: direct entry must reject before
        // releasing command owners, allocating snapshots or touching CA.
        if (host.blocked or (if (self.caret_host) |previous| !previous.accepts(host) else false)) {
            self.exitCaretFlip();
            return error.CaretHostTransition;
        }
        if (self.caret_flipping or self.caret_preparing or self.caret_exit.pending) return error.CaretPreparationBusy;
        const layer = macos_caret_patch_host_retain(@ptrFromInt(host.layer));
        var transferred = false;
        defer if (!transferred) macos_caret_patch_host_release(layer);
        self.caret_preparing = true;
        defer self.caret_preparing = false;
        errdefer self.exitCaretFlip();
        // The last ordinary command retains its drawable even after completion.
        // Retire that owner before acquiring the one hidden presentation, rather
        // than forcing the layer to grow a third full-window buffer at handoff.
        if (self.renderer.prev_frame_cmd_buffer) |*command| {
            command.waitUntilCompleted();
            if (macos_caret_patch_command_succeeded(@ptrCast(command.raw)) == 0) return error.CaretPreparationGpuFailed;
            command.deinit();
            self.renderer.prev_frame_cmd_buffer = null;
        }
        macos_caret_handoff_begin(layer);
        defer macos_caret_handoff_end(layer);
        errdefer {
            macos_caret_patch_clear(layer);
            self.caret_patch_layer = null;
            transferred = false;
        }
        defer self.cx.caret_paint_override = null;
        defer self.renderer.caret_patch_capture = false;
        defer self.renderer.clearCaretPreparation();
        try self.checkCaretHost(host);
        var trace_prefix: ?[]u8 = null;
        defer if (trace_prefix) |prefix| self.allocator.free(prefix);
        if (test_harness.enabled and self.caret_entries < 8) {
            const trace_dir = @import("zenit_environment").getOwned(self.allocator, "ZENIT_CARET_FLIP_TRACE_DIR") catch null;
            defer if (trace_dir) |dir| self.allocator.free(dir);
            if (trace_dir) |dir| trace_prefix = try std.fmt.allocPrint(self.allocator, "{s}/window-{d}-entry-{d}", .{ dir, self.windowId(), self.caret_entries + 1 });
        }
        if (trace_prefix) |prefix| try self.captureCaretTrace(prefix, "before", false);
        self.renderer.caret_background_capture = true;
        try self.repaintCaretPreparation(false);
        self.renderer.caret_background_capture = false;
        if (self.renderer.prev_frame_cmd_buffer) |*command| {
            command.waitUntilCompleted();
            if (macos_caret_patch_command_succeeded(@ptrCast(command.raw)) == 0) return error.CaretPreparationGpuFailed;
        }
        try self.checkCaretHost(host);
        if (trace_prefix) |prefix| {
            try self.captureCaretTrace(prefix, "hidden", false);
            var path_buf: [512]u8 = undefined;
            const path = try std.fmt.bufPrint(&path_buf, "{s}.visible.png", .{prefix});
            if (!self.renderer.requestCapture(path)) return error.CaretTraceFailed;
        }
        self.renderer.caret_patch_capture = true;
        self.renderer.caret_patch_ready = false;
        try self.repaintCaretPreparation(true);
        try self.checkCaretHost(host);
        if (trace_prefix != null and !self.renderer.last_screenshot_ok) return error.CaretTraceFailed;
        if (!self.renderer.caret_patch_ready or !self.cx.caret_phase_valid or self.cx.caret_rect_overflow) return error.CaretPatchUnavailable;
        self.caret_patch_layer = layer;
        transferred = true;
        self.caret_flipping = true;
        self.caret_entries += 1;
        self.caret_admission.failures = 0;
        self.caret_admission.next_ns = 0;
        if (self.caret_debug) std.log.info("[caret-flip] prepared window={d} renderer=0x{x} layer=0x{x} needs={} ready={} scene={} luma={}", .{
            self.windowId(), @intFromPtr(self.renderer), host.layer, self.cx.needs_redraw, self.cx.hasReadyWork(), self.cx.hasPendingSceneWork(), self.renderer.hasPendingBackdropLuminance(),
        });
        _ = self.updateCaretPhase(@import("zenit_time").monotonicTimestamp(self.cx.io));
        macos_caret_patch_show(layer, @intFromBool(self.cx.caret_visible));
        if (trace_prefix) |prefix| try self.captureCaretTrace(prefix, if (self.cx.caret_visible) "after-on" else "after-off", true);
    }

    fn captureCaretTrace(self: *App, prefix: []const u8, stage: []const u8, composite: bool) !void {
        var path_buf: [512]u8 = undefined;
        const path = try std.fmt.bufPrint(&path_buf, "{s}.{s}.png", .{ prefix, stage });
        const ok = if (composite) self.renderer.captureCaretCompositeToPng(path, self.scale) else self.renderer.captureRetainedToPng(path);
        if (!ok) return error.CaretTraceFailed;
    }

    /// Dispatch sdk event queue to ui.Cx, handle quit / resize signals.
    pub fn processEvents(self: *App) void {
        // Traversing borrowed slice of event_queue: any handler reentrant pump() calls
        // clear() releasing payload mid-traverse. Flag + pump assert pin contract.
        self.sdk.dispatching = true;
        defer self.sdk.dispatching = false;
        for (self.sdk.events()) |evt| _ = self.processEvent(evt);
        self.dispatchFocusLoss();
    }

    /// Deliver a focus loss recorded by the native window to `on_focus_lost`.
    pub fn dispatchFocusLoss(self: *App) void {
        const loss = self.win.takeFocusLoss() orelse return;
        if (self.config.on_focus_lost) |callback| callback(self, loss);
    }

    /// Dispatch one event if it belongs to this window. This strict boundary
    /// makes `App` safe with a shared/multi-window backend while preserving the
    /// existing single-window `processEvents()` API.
    pub fn processEvent(self: *App, evt: system_sdk.events.Event) bool {
        self.cx.beginActiveUse();
        defer self.cx.endActiveUse();
        if (!self.sdk.imeEventCurrent(evt)) return false;
        defer self.cx.refreshTextInputSession();
        if (evt.targetWindowId()) |target| {
            if (target != self.windowId()) return false;
        }
        // e2e input isolation: the harness injects pointer events directly into Cx (bypassing
        // here).
        // Real mouse move/button/wheel/magnify from the machine, if also handled here, would
        // overwrite
        // the injected hover position and break clicks (e.g. zindex floater tests fail flakily
        // while a
        // dev uses the computer). Only dropped when built in test-mode AND explicitly enabled;
        // manual
        // operation of a test-mode app is unaffected.
        if (test_harness.enabled and isolateOsPointer() and pointer_isolation.isOsPointerEvent(evt)) return false;
        // Optional keyboard isolation for machines shared between an e2e run and a live user.
        if (test_harness.enabled and pointer_isolation.keyboardEnabled() and pointer_isolation.isOsKeyboardEvent(evt)) return false;
        // Input-to-present trace (W4), after the window/IME/isolation filters and on the entry
        // single- and multi-window loops share. Discrete input only: pointer moves would bury it.
        switch (evt) {
            .key, .text_input, .ime_commit, .mouse_button, .mouse_wheel, .magnify => self.renderer.traceInput(@tagName(evt), self.cx.window_id),
            else => {},
        }
        if (evt != .frame_requested) self.cx.input_epoch +%= 1;
        switch (evt) {
            .quit => self.requestApplicationQuit(),
            .app_reopen => if (self.config.on_reopen) |callback| callback(self),
            .window_close_requested => self.requestClose() catch {},
            .frame_requested, .window_resized, .system_theme_changed => {
                self.renderer.invalidatePresentedPaint();
                self.cx.needs_redraw = true;
            },
            .window_focused => |e| {
                self.renderer.invalidatePresentedPaint();
                self.cx.needs_redraw = true;
                // Background E2E apps reside unfocused: unless explicit real activation request
                // (for inactive appearance baseline), treat background E2E as active so baselines
                // do not land on inactive material. Attended test-mode sessions follow real focus.
                const background_e2e = @import("zenit_environment").flag("ZENIT_E2E_BACKGROUND");
                const appears_active = if (test_harness.enabled and background_e2e and @import("zenit_environment").getBorrowed("ZENIT_E2E_REAL_ACTIVATION") == null) true else e.appears_active;
                if (self.cx.window_active != appears_active) {
                    self.cx.window_active = appears_active;
                    // Inactive window glass material differs (Glass.tint desaturates): re-parse all
                    // GlassBox
                    // hooks.
                    if (self.cx.root) |root| root.markSubtreeBeforeRenderHook();
                }
                // Blur cancels in-flight pointer interactions (drag, etc.): blur from polling edge,
                // frame latency acceptable (docs/DRAG_INTERACTION_DESIGN.md section 11.2).
                // macOS preserves logical focus for routing while another app is active.
                // Native activity still ends a pointer interaction, even if that logical focus remains.
                if (!e.focused or !e.appears_active) self.cx.cancelPointerInteractions(.window_blur) else self.cx.replayCursor();
            },
            .mouse_move => |e| self.cx.handleMouseMoveEx(e.x, e.y, sdkModifiersToUi(e.modifiers)),
            .pointer_left => self.cx.handlePointerLeave(),
            .mouse_button => |e| {
                if (e.cancelled) {
                    self.cx.needs_redraw = true;
                    self.cx.cancelPointerInteractions(.pointer_cancel);
                    return true;
                }
                const ui_btn = sdkMouseButtonToUi(e.button) orelse return true;
                const ui_mods = sdkModifiersToUi(e.modifiers);
                if (e.pressed) {
                    self.cx.handleMouseDownEx(e.x, e.y, ui_btn, ui_mods);
                } else {
                    self.cx.handleMouseUpEx(e.x, e.y, ui_btn, ui_mods);
                }
            },
            .mouse_wheel => |e| self.cx.handleSdkWheel(e),
            .magnify => |e| self.cx.handleMagnify(e.magnification, e.x, e.y, @fromBackingInt(@intCast(e.phase))),
            .drag => |e| {
                // kind=4 = drag source completion receipt (cx.handleDrag defensive ignore). Debug
                // visibility: ZENIT_DEBUG_DRAG=1 logs actual operation (0=cancelled 1=copy 2=move
                // 4=link).
                if (e.kind == 4 and @import("zenit_environment").flag("ZENIT_DEBUG_DRAG")) {
                    std.debug.print("[DRAG] source-completed token={d} op={d}\n", .{ e.source_token, e.operation });
                }
                self.cx.handlePlatformDrag(e.x, e.y, e.kind, e.paths, e.payload_kind, e.payload_truncated, e.payload_is_untrusted);
            },
            .menu_command => |e| {
                if (@import("zenit_environment").flag("ZENIT_DEBUG_MENU")) {
                    std.debug.print("[MENU] command_id={d} window_id={d} (self={d})\n", .{ e.command_id, e.window_id, self.windowId() });
                }
                self.cx.handleCommand(e.command_id);
            },
            .key => |e| {
                const key = if (builtin.target.os.tag == .windows)
                    ui.events.KeyCode.fromWindowsVirtualKey(e.keycode)
                else if (builtin.target.os.tag == .linux)
                    ui.events.KeyCode.fromLinuxEvdev(e.keycode)
                else
                    ui.events.KeyCode.fromRawKeycode(e.keycode);
                const ui_mods = sdkModifiersToUi(e.modifiers);
                if (self.config.on_key) |filter| if (filter(self, .{ .key = key, .modifiers = ui_mods, .pressed = e.pressed })) return true;
                if (e.pressed) self.cx.handleKeyDown(key, ui_mods) else self.cx.handleKeyUp(key, ui_mods);
            },
            .text_input => |e| self.cx.handleTextInput(e.text),
            .ime_preedit => |e| self.cx.handleImePreeditEvent(.{ .text = e.text, .cursor_utf8_offset = e.cursor_utf8_offset, .cursor_visible = e.cursor_visible, .selection_end_utf8 = e.selection_end_utf8, .replace_start_utf8 = e.replace_start_utf8, .replace_end_utf8 = e.replace_end_utf8 }),
            .ime_commit => |e| self.cx.handleImeCommitReplace(e.text, e.replace_start_utf8, e.replace_end_utf8),
            .ime_delete_surrounding => |e| self.cx.handleImeDeleteSurrounding(e.before_bytes, e.after_bytes),
        }
        return true;
    }

    /// Single surface config outlet: init and resize reconfig must produce identical config.
    /// The drawable must be readable (framebufferOnly=false): glass blits the current target each
    /// frame to sample the backplate, and native blur groups also sample it directly; a
    /// framebufferOnly drawable is illegal for both (Metal validation: "sourceTexture must not be
    /// framebufferOnly texture", missing ShaderRead), and only happens to work with validation
    /// disabled. test-mode e2e screenshots also need CPU readback. Matches Windows render.
    fn surfaceConfigFor(width: u32, height: u32) gpu.Backend.SurfaceConfiguration {
        return .{
            // Not _sRGB: blend in sRGB-encoded values (matches AppKit, docs/SRGB_BLENDING_PLAN.md);
            // layer colorspace set explicitly to sRGB in window_bridge.
            .format = .bgra8_unorm,
            .width = width,
            .height = height,
            .usage = .color_target_and_read,
            .present_mode = .fifo,
            .alpha_mode = .fully_opaque,
            .maximum_frame_latency = 2,
        };
    }

    /// Every resize-path entry (setFrameSize, ticker, final flush, main loop)
    /// passes through here before reconfiguring or acquiring.
    fn syncResizePresentation(self: *App) void {
        const active = self.win.isInLiveResize();
        if (active != self.live_resize_active) {
            self.live_resize_active = active;
            self.live_resize_tick_gate.reset();
        }
        self.renderer.setLiveResize(active);
        if (comptime @hasDecl(Window, "setSurfaceBackground")) {
            const color = self.renderer.config.clear_color;
            if (self.surface_background == null or !std.meta.eql(self.surface_background.?, color)) {
                self.surface_background = color;
                self.win.setSurfaceBackground(color.r, color.g, color.b, color.a);
            }
        }
    }

    /// Exercise the exact AppKit final-resize callback path in test builds.
    pub fn testFinalResizeFrame(self: *App) void {
        if (!test_harness.enabled) return;
        if (comptime builtin.os.tag == .macos) liveResizeRender(@ptrCast(self));
    }

    /// Detect window size change, reconfigure surface and viewport as needed.
    pub fn maybeReconfigureSurface(self: *App) !void {
        // Before configure: it re-applies the surface's current depth, so the
        // pin must already be in place for the first resize step.
        self.syncResizePresentation();
        const new_drawable = self.win.getDrawableSize();
        if (new_drawable[0] != self.current_drawable_w or new_drawable[1] != self.current_drawable_h) {
            // Stop phase flips before changing the surface's pixel grid. Keep
            // native patches until the successful replacement frame completes.
            self.exitCaretFlip();
            self.current_drawable_w = new_drawable[0];
            self.current_drawable_h = new_drawable[1];
            try self.surface.configure(self.allocator, self.devicePtr(), surfaceConfigFor(self.current_drawable_w, self.current_drawable_h));
            // Drawable size/DPI change must redraw, else pure DPI switch only reconfigs surface,
            // screen corrupts.
            self.cx.needs_redraw = true;
            self.resize_frame_pending = true;
            self.resize_epoch +%= 1;
        }
        // HiDPI: a backing scale change (window dragged to a different DPI screen, or system
        // resolution
        // change) must flow through the whole chain: fonts rasterize at the new scale and
        // cx.window_scale (SVG raster size) must follow it.
        //
        // Per-frame polling rather than a windowDidChangeBackingProperties observer: this function
        // already runs every frame and already handles the drawable size change from the same
        // event;
        // polling one CGFloat is negligible, whereas an observer adds cross-ObjC->Zig event queue
        // coupling and a separate timing path (observer first, drawable later) that is harder to
        // keep
        // in sync within a frame. system_sdk polls getScaleFactor anyway.
        const new_scale = self.win.getScaleFactor();
        const scale_changed = new_scale > 0 and new_scale != self.scale;
        if (scale_changed) {
            self.exitCaretFlip();
            self.scale = new_scale;
            // Fonts must rasterize at the new scale. Font.scale_factor is mutable in place, the
            // pointer is
            // unchanged; glyph atlas GlyphKey contains scale_q, so a new scale naturally creates
            // new cache
            // entries and old entries are recycled by page age-based GC (EVICT_THRESHOLD); no
            // manual atlas
            // clear needed.
            //
            // Use font_selector, not just self.fonts: the latter only has small/medium/large base
            // fonts,
            // while non-standard sizes use FontSelector extension slots and lazily derived fonts;
            // missing
            // them gives "some sizes sharpened, others still blurry". The host's selector installed
            // via
            // setFontSelector (renderer.fonts) is what actually draws/measures and must be updated
            // too;
            // updating only the built-in one leaves host fonts at the old scale.
            selector_scale.syncSelectorScale(&self.font_selector, self.renderer.fonts, new_scale);
            // Font registry faces independently created, not in font_selector slot chain; must
            // scale separately, else custom fonts on canvas stay blurry after screen change.
            if (self.font_registry) |reg| reg.setScaleFactor(new_scale);
        }

        // Sync refresh rate to Cx: DevTools Performance panel target line / bar height baseline,
        // renderer frame interval clamping both read cx.display_refresh_hz. Like scale, per-
        // frame poll; dragging window between ProMotion<->60Hz mixed must keep up; CGFloat
        // read cost negligible.
        const refresh_hz = self.win.getDisplayRefreshRate();
        if (refresh_hz > 0 and refresh_hz != self.cx.display_refresh_hz) {
            self.cx.display_refresh_hz = refresh_hz;
        }

        const new_size = self.win.getSize();
        const new_w: f32 = @floatFromInt(new_size[0]);
        const new_h: f32 = @floatFromInt(new_size[1]);
        if (new_w != self.viewport_w or new_h != self.viewport_h or scale_changed) {
            self.exitCaretFlip();
            self.viewport_w = new_w;
            self.viewport_h = new_h;
            // Note: use setWindowMetrics not setViewport: latter hardcodes scale to 1.0; on Retina
            // every resize resets cx.window_scale to 1.0, SVG rasterizes at 1x
            // (resolveSvgRasterSize
            // reads it).
            self.cx.setWindowMetrics(self.viewport_w, self.viewport_h, self.scale);
            self.cx.needs_redraw = true;
            self.resize_frame_pending = true;
            self.resize_epoch +%= 1;
        }
    }

    fn drainDeferredTimed(self: *App) u64 {
        const start = @import("zenit_time").Instant.now(self.cx.io) catch null;
        _ = self.cx.drainDeferredWork(self.cx.deferredBudgetUs());
        const t0 = start orelse return 0;
        const t1 = @import("zenit_time").Instant.now(self.cx.io) catch return 0;
        return t1.since(t0) / 1000;
    }

    /// Render one frame.
    /// Capture the current presented scene, replacing native caret patches atomically first.
    /// Consumers with their own harness must use this instead of renderer-only readback.
    pub fn capturePresentedToPng(self: *App, path: []const u8) bool {
        if (self.caret_flipping) {
            const compare = @import("zenit_environment").getOwned(self.allocator, "ZENIT_CARET_FLIP_COMPARE") catch null;
            defer if (compare) |value| self.allocator.free(value);
            if (compare) |value| {
                if (std.mem.eql(u8, value, "1")) {
                    const composite_path = std.fmt.allocPrint(self.allocator, "{s}.composite.png", .{path}) catch return false;
                    defer self.allocator.free(composite_path);
                    if (!self.renderer.captureCaretCompositeToPng(composite_path, self.scale)) return false;
                }
            }
            self.exitCaretFlip();
            self.frame() catch return false;
        }
        // Preferred: read retained copy of last truly-presented frame (don't drive new frame). Driving
        // new frame runs pending layout/dirty, screenshot newer than screen. During render layer bug:
        // screen full ghosting, screenshot clean, e2e false-green for three days.
        if (self.renderer.captureRetainedToPng(path)) return true;
        // Fallback (early startup, no retained frame yet): old path, drive one frame then readback.
        if (!self.renderer.requestCapture(path)) return false;
        self.frame() catch return false;
        return self.renderer.last_screenshot_ok;
    }

    pub fn frame(self: *App) !void {
        self.cx.beginActiveUse();
        defer self.cx.endActiveUse();
        const pool = AutoreleasePool.push();
        defer pool.pop();
        chrome_controller.syncChrome(self);
        try self.frameAfterChromeSync();
    }

    // Automatic gating has already polled chrome, even for skipped frames.
    // Keep the independent public frame entry point self-contained.
    /// Once the window has been quiet for `idle_trim_delay_ns`, release
    /// resources only a running frame loop needs (offscreen pool, pooled
    /// drawables) and make scratch/atlas storage volatile. The next frame
    /// recreates or restores them; a still-executing last frame defers the
    /// trim. WindowServer may still hold recently presented drawables at the
    /// first stage and hand them back to the layer pool afterwards, so the
    /// (idempotent, frame-free) trim repeats at 3x and 10x the delay.
    /// After CPU patches reused stale glass: once the window rendered no
    /// frame at all for the refresh delay (animations included; an unchanged
    /// animation frame still counts), render one GPU frame.
    fn maybeRefreshGlass(self: *App) void {
        const patcher = &self.renderer.cpu_patch;
        if (!patcher.glass_stale) {
            self.glass_refresh_due_ns = null;
            return;
        }
        const now = @import("zenit_time").monotonicTimestamp(self.cx.io);
        const frames = self.renderer.frame_count;
        if (frames != self.glass_refresh_cpu_frames or self.glass_refresh_due_ns == null) {
            self.glass_refresh_cpu_frames = frames;
            self.glass_refresh_due_ns = now + glassRefreshDelayNs();
            return;
        }
        if (now < self.glass_refresh_due_ns.?) return;
        // A scheduled wake (an animation tail, a timer) is still activity.
        if (self.cx.nextWakeDelayNs()) |delay| if (delay < 4 * @as(u64, @intCast(glassRefreshDelayNs()))) {
            self.glass_refresh_due_ns = now + @as(i128, delay) + glassRefreshDelayNs();
            return;
        };
        self.glass_refresh_due_ns = null;
        patcher.force_gpu = true;
        // Re-present the same paint on the GPU; dirtying the tree would
        // restart sprite admission and produce another patch.
        self.cx.needs_redraw = true;
    }

    fn maybeTrimIdle(self: *App) void {
        self.maybeRefreshGlass();
        const debug_trim = @import("zenit_environment").flag("ZENIT_DEBUG_IDLE_TRIM");
        const due = self.idle_trim_due_ns orelse return;
        if (self.display_link_running and !self.renderer.last_frame_unchanged) {
            if (debug_trim) std.debug.print("[idle-trim] window={d} blocked by display link\n", .{self.windowId()});
            return;
        }
        const now = @import("zenit_time").monotonicTimestamp(self.cx.io);
        if (now < due) return;
        const trimmed = self.renderer.trimIdleResources();
        if (@import("zenit_environment").flag("ZENIT_DEBUG_IDLE_TRIM"))
            std.debug.print("[idle-trim] window={d} stage={d} trimmed={}\n", .{ self.windowId(), self.idle_trim_stage, trimmed });
        if (!trimmed) {
            self.idle_trim_due_ns = now + 50 * std.time.ns_per_ms;
            return;
        }
        if (comptime builtin.os.tag == .macos) zenit_memory_idle_relief();
        // Last stage: the driver keeps command buffer/encoder pools per queue.
        if (comptime gpu.backend_kind == .metal) if (self.idle_trim_stage == 2 and @import("zenit_environment").getRaw("ZENIT_IDLE_KEEP_QUEUE") == null) {
            _ = self.queuePtr().recreate(self.devicePtr().raw_device);
        };
        if (self.cx.allocation_probe_enabled) {
            const names = [_][]const u8{ "text", "world", "display_list", "property_tree", "frame_arena", "interaction", "render_cache", "text_blobs", "scene_runtime" };
            var total: usize = 0;
            for (self.cx.allocation_counters, names) |counter, name| {
                total += counter.live_bytes;
                std.debug.print("[cpu-alloc] {s}: live {d} KiB (peak {d} KiB)\n", .{ name, counter.live_bytes / 1024, counter.peak_bytes / 1024 });
            }
            std.debug.print("[cpu-alloc] main_paint capacity {d} KiB ({d} items) total counted {d} KiB\n", .{ self.cx.lowering.main_paint.capacity * @sizeOf(@TypeOf(self.cx.lowering.main_paint.items[0])) / 1024, self.cx.lowering.main_paint.items.len, total / 1024 });
        }
        const later = [_]u64{ 2, 7 };
        self.idle_trim_due_ns = if (self.idle_trim_stage < later.len) now + later[self.idle_trim_stage] * self.idle_trim_delay_ns else null;
        self.idle_trim_stage += 1;
    }

    fn noteFrameForIdleTrim(self: *App) void {
        if (self.idle_trim_delay_ns == 0) return;
        // Trimming releases GPU-side residency (drawables, scratch storage);
        // its clock follows GPU frames. CPU patches use none of it.
        if (self.renderer.gpu_submissions == self.idle_trim_gpu_frames) return;
        self.idle_trim_gpu_frames = self.renderer.gpu_submissions;
        self.idle_trim_stage = 0;
        self.idle_trim_due_ns = @import("zenit_time").monotonicTimestamp(self.cx.io) + self.idle_trim_delay_ns;
        if (@import("zenit_environment").flag("ZENIT_DEBUG_IDLE_TRIM")) std.debug.print("[idle-trim] window={d} scheduled\n", .{self.windowId()});
    }

    fn frameAfterChromeSync(self: *App) !void {
        defer self.noteFrameForIdleTrim();
        if (self.resize_frame_pending or self.in_live_resize_render or !self.config.idle_skip_frames)
            self.renderer.invalidatePresentedPaint();
        self.caret_admission.observe(self.cx.input_epoch, self.cx.world.mutation_epoch);
        if (!self.caret_preparing and !self.caret_tick_only) self.exitCaretFlip();
        defer self.caret_tick_only = false;
        const handoff = self.caret_exit.pending;
        self.renderer.caret_diag_handoff = handoff;
        _ = self.interruptCaretBackoff();
        const now = @import("zenit_time").monotonicTimestamp(self.cx.io);
        if (handoff and self.caret_exit.retryDelay(now) > 0) {
            self.cx.scheduleRedrawAfterNs(self.caret_exit.retryDelay(now));
            return;
        }
        var replacement_attempt: CaretExit.Attempt = .not_presented;
        if (comptime gpu.backend_kind == .metal) {
            if (handoff) macos_caret_handoff_begin(self.win.getNativeSurfaceHandle());
        }
        defer {
            if (handoff) switch (self.caret_exit.recordAttempt(@import("zenit_time").monotonicTimestamp(self.cx.io), replacement_attempt)) {
                .complete => self.clearCaretPatch(),
                .pending => {}, // SurfaceTimeout/unpresented: surface pacing owns the retry.
                .retry => |delay| {
                    self.cx.needs_redraw = true;
                    self.cx.caret_next_ns = @max(self.cx.caret_next_ns, self.caret_exit.retry_at_ns);
                    _ = self.cx.processScheduledRedraw();
                    self.cx.scheduleRedrawAfterNs(delay);
                },
                .abandon => {
                    self.clearCaretPatch();
                    self.renderer.caret_flip_disabled = true;
                    self.caret_quiet_since_ns = null;
                    @import("caret_flip_lifecycle.zig").resumeOrdinary(self.cx, @import("zenit_time").monotonicTimestamp(self.cx.io));
                    std.log.warn("[caret-flip] replacement exhausted; ordinary blinking until renderer rebuild", .{});
                },
            };
            if (comptime gpu.backend_kind == .metal) {
                if (handoff) {
                    macos_caret_handoff_end(self.win.getNativeSurfaceHandle());
                    self.renderer.traceCaretBoundary("caret-handoff-end", self.cx.input_epoch);
                }
            }
        }
        // Publish fresh window regions for the native titlebar hit callback
        // only when this frame did not render: Cx.render already rebuilt the
        // hit scene, and forcing freshness afterwards re-ran every
        // before_render hook outside the frame (state changed after paint,
        // e.g. a just-mounted toolbar revealed a frame before it was drawn).
        var rendered = false;
        defer if (!rendered) self.cx.publishWindowRegions();
        // Host writing custom main loop (pump + frame, control cadence) also needs pool;
        // outside run()/tick() is already one, nesting another harmless.
        const pool = AutoreleasePool.push();
        defer pool.pop();
        // Frame-first delivery (Inbox callbacks): before the clock, layout and render, so this
        // frame lays out what they write. Not in caret preparation captures (renderer.frame).
        _ = self.cx.deliverInboxes();
        // Run the Cx's deferred tasks (ui.Task work, deferred node frees)
        // before layout/render, as the Windows runtime does. Without it, work
        // an app schedules on the Cx never advances under App.
        var drain_us: u64 = self.drainDeferredTimed();
        const presentation_sample = self.displayPresentationSample();
        const render_tick = if (presentation_sample) |sample| sample.tick else self.displayRenderTick();
        const frame_count_before = self.renderer.frame_count;
        var frame_finished = false;
        defer if (frame_finished) {
            if (self.renderer.last_frame_unchanged) self.display_tick_gate.didRender(render_tick);
            if (self.renderer.last_frame_presented and self.renderer.frame_count != frame_count_before) {
                self.consecutive_surface_timeouts = 0;
                self.surface_retry_at_ns = 0;
                self.display_tick_gate.didRender(render_tick);
                self.resize_frame_pending = false;
            }
            // Again after submit: deferred frees may only run once encoding no
            // longer borrows this frame's node/blob text (never between render
            // and encode, which frameWithPresentation keeps together).
            drain_us += self.drainDeferredTimed();
            self.cx.perf.drain_us = drain_us;
            // e2e per-frame observation: after submit, locally record target node geometry
            // (mirrors Windows paint path), test reads once at leisure, sample timing no longer
            // depends on RPC roundtrip.
            if (test_harness.enabled) test_harness.observeSubmittedFrame(self.cx);
        };
        // frameWithPresentation starts with Cx.render, also when the drawable
        // later times out.
        rendered = true;
        self.renderer.frameWithPresentation(self.cx, self.viewport_w, self.viewport_h, self.scale, presentation_sample) catch |err| {
            self.caret_admission.painted(self.cx.world.mutation_epoch);
            switch (err) {
                // The compositor had no drawable in time (occluded or busy window).
                // Skip this frame and repaint on the next tick; ending the main
                // loop over a transient timeout would close the application.
                error.SurfaceTimeout => {
                    self.surface_timeouts +%= 1;
                    self.deferSurfaceRetry();
                    // Cx.render reset perf; keep the drain that already ran.
                    self.cx.perf.drain_us = drain_us;
                    return;
                },
                // The view changed size after this frame was laid out. No
                // backoff: the next attempt reconfigures to the live size and
                // must follow immediately (the size gate bounds repeats).
                error.DrawableSizeStale => {
                    self.cx.perf.drain_us = drain_us;
                    self.cx.needs_redraw = true;
                    self.resize_frame_pending = true;
                    self.cx.scheduleRedrawAfterNs(0);
                    return;
                },
                else => return err,
            }
        };
        if (dev_control.enabled and !self.in_live_resize_render) dev_control.afterLayout(self);
        // Snapshot paint invalidations before post-submit deferred tasks run:
        // their content changes still need to reset admission cooldown.
        self.caret_admission.painted(self.cx.world.mutation_epoch);

        frame_finished = true;
        if (handoff and self.renderer.last_frame_presented and self.renderer.frame_count != frame_count_before) {
            if (comptime gpu.backend_kind == .metal) {
                self.completeCaretReplacement() catch |err| switch (err) {
                    error.CaretReplacementGpuFailed, error.CaretReplacementMissingCommand => {
                        replacement_attempt = .gpu_failed;
                        std.log.warn("[caret-flip] replacement retry: {s}", .{@errorName(err)});
                        return; // defer retains/backoffs or abandons; main loop stays alive
                    },
                };
            }
            replacement_attempt = .completed;
            self.renderer.traceCaretBoundary("caret-replacement-complete", self.cx.input_epoch);
        }
        if (handoff and replacement_attempt == .not_presented) {
            self.deferSurfaceRetry();
            return;
        }
    }

    fn deferSurfaceRetry(self: *App) void {
        self.consecutive_surface_timeouts +|= 1;
        const shift: u6 = @intCast(@min(self.consecutive_surface_timeouts - 1, 4));
        const delay_ms: u64 = @min(@as(u64, 16) << shift, 250);
        const delay_ns = delay_ms * std.time.ns_per_ms;
        self.surface_retry_at_ns = @import("zenit_time").monotonicTimestamp(self.config.io) + delay_ns;
        self.cx.scheduleRedrawAfterNs(delay_ns);
    }

    fn completeCaretReplacement(self: *App) error{ CaretReplacementMissingCommand, CaretReplacementGpuFailed }!void {
        if (comptime test_harness.enabled) {
            if (self.caret_test_replacement_fault == 1) return error.CaretReplacementGpuFailed;
            if (self.caret_test_replacement_fault == 2) return error.CaretReplacementMissingCommand;
        }
        const command = if (self.renderer.prev_frame_cmd_buffer) |*cmd| cmd else return error.CaretReplacementMissingCommand;
        command.waitUntilCompleted();
        if (macos_caret_patch_command_succeeded(@ptrCast(command.raw)) == 0) return error.CaretReplacementGpuFailed;
    }

    /// Actively exit main loop (call from event handler).
    pub fn setVisualQuality(self: *App, quality: @import("render").visual_quality.Quality) void {
        self.renderer.setVisualQuality(quality);
        self.cx.renderer_reduced_motion = self.renderer.visual_quality == .basic;
        self.cx.backdrop_luminance_readback = self.renderer.visual_quality != .basic;
        self.cx.needs_redraw = true;
        if (self.cx.root) |root| root.markRenderDirty();
    }

    pub fn quit(self: *App) void {
        self.cx.close_requested = true;
        self.should_quit = true;
    }

    /// Application quit of a single-window App closes its only window, so it
    /// gets the same veto as the close button. The native request is consumed
    /// once, so a cancelled quit is not re-published by later pumps.
    fn requestApplicationQuit(self: *App) void {
        if (self.destroying or self.should_quit or self.chrome.checking_close) return;
        self.chrome.checking_close = true;
        defer self.chrome.checking_close = false;
        if (self.config.on_close_request) |allow| if (!allow(self)) return;
        self.should_quit = true;
    }
};

/// Application-level configuration for the public multi-window runtime.
pub const MultiWindowConfig = struct {
    /// Share one device, queue and image namespace until MultiWindowApp.deinit.
    /// Linux falls back to one GPU per window (one warning per application).
    /// App.sharedImageStore() returns null there; texture ids are window-local.
    shared_gpu: bool = false,
    /// Only the first window pump may block. Remaining registered windows are
    /// drained non-blockingly after AppKit has distributed the native events.
    pump_timeout_ms: u32 = 16,
    /// Called for a user quit request (Cmd+Q / application menu Quit) before
    /// any window is torn down. Return false to keep running, e.g. after
    /// reporting unsaved work. `quit()` itself is never vetoed. Embed the
    /// MultiWindowApp in the application state to reach it with
    /// `@fieldParentPtr`.
    on_quit_request: ?*const fn (*MultiWindowApp) bool = null,
    /// Sees every native event in queue order before it is routed to a
    /// window (input recording, diagnostics). Runs while windows are being
    /// iterated: observe only, do not create or close windows here.
    on_event: ?*const fn (*MultiWindowApp, system_sdk.events.Event) void = null,
    /// Application-level menu commands, offered before window routing.
    /// Return true to consume the command. Commands chosen with no key window
    /// (window_id 0, e.g. a process command with no window open) arrive here
    /// too; they used to be dropped. Commands captured for a window that has
    /// since closed are discarded with that window and are not offered.
    on_menu_command: ?*const fn (*MultiWindowApp, MenuCommand) bool = null,
};

/// A custom menu command as delivered to `MultiWindowConfig.on_menu_command`.
/// `window_id` is the window that was key when the command was chosen, or 0
/// when there was none.
pub const MenuCommand = struct {
    command_id: u64,
    window_id: system_sdk.events.WindowId,
};

/// A real multi-window application runtime.
///
/// Every returned `*App` owns an independent native window, Cx, font system,
/// Metal surface, renderer, device/queue, IME route, and accessibility route.
/// `MultiWindowApp` owns the application loop and routes native events/menu
/// commands by window id. Closing one window destroys only that window; closing
/// the last window terminates `run()`.
///
/// The existing single-window `App` API remains unchanged.
pub const MultiWindowApp = struct {
    /// Explicit public bound for the allocation-free lifecycle ledger.
    /// `createWindow*` returns `error.TooManyWindows` above this count.
    pub const max_windows: usize = window_lifecycle.MAX_WINDOWS;

    const ManagedWindow = struct {
        app: *App,
        force_frame: bool = true,
        // Private per-window ledger; other backends retain their exact layout.
        native_close: if (builtin.os.tag == .macos) enum { open, waiting, unavailable } else void =
            if (builtin.os.tag == .macos) .open else {},

        fn nativeClosing(self: *const ManagedWindow) bool {
            if (comptime builtin.os.tag != .macos) return false;
            return self.native_close != .open;
        }
    };

    allocator: Allocator,
    loop_iterations: u64 = 0,
    /// Host wake accounting across all windows (see WakeStats).
    wake_stats: WakeStats = .{},
    wake_debug: ?bool = null,
    wake_debug_printed_ns: i128 = 0,
    /// This tick's render attempts and submitted frames, summed per window as each renders (a
    /// window closing in the tick cannot cancel another's frames out).
    tick_attempted: bool = false,
    tick_submitted: u64 = 0,
    /// What set the last pump timeout (platformPumpTimeoutMs / automaticPumpTimeoutMs).
    last_wake_reason: WakeReason = .fallback,
    header_poll_opportunities: u64 = 0,
    /// Block the shared pump until the nearest window deadline instead of
    /// polling every `pump_timeout_ms` while all windows are idle (macOS;
    /// `ZENIT_MULTIWINDOW_POLL=1` restores fixed polling).
    deadline_idle_wait: bool = false,
    config: MultiWindowConfig,
    shared_gpu: ?*SharedGpu = null,
    shared_gpu_warned: bool = false,
    windows: std.ArrayList(ManagedWindow) = .empty,
    lifecycle: window_lifecycle.State = .{},
    execution_depth: usize = 0,
    tearing_down: bool = false,

    pub fn init(allocator: Allocator, config: MultiWindowConfig) MultiWindowApp {
        return .{
            .allocator = allocator,
            .config = config,
            .deadline_idle_wait = builtin.os.tag == .macos and !@import("zenit_environment").flag("ZENIT_MULTIWINDOW_POLL"),
        };
    }

    pub fn deinit(self: *MultiWindowApp) void {
        if (self.execution_depth != 0 or self.tearing_down or self.hasActiveCalls()) @panic("MultiWindowApp.deinit during an active callback");
        const pool = AutoreleasePool.push();
        defer pool.pop();
        self.execution_depth += 1;
        // Reverse creation order mirrors nested ownership and avoids activating
        // fallback windows while the whole application is shutting down.
        while (self.windows.items.len > 0) {
            const managed = self.windows.pop().?;
            self.detachOwner(managed.app);
            managed.app.deinit();
        }
        if (self.shared_gpu) |shared| shared.deinit();
        self.shared_gpu = null;
        self.windows.deinit(self.allocator);
        self.windows = .empty;
        self.lifecycle = .{};
        self.execution_depth -= 1;
    }

    pub fn windowCount(self: *const MultiWindowApp) usize {
        return self.windows.items.len;
    }

    /// Native registry count for lifecycle diagnostics and real-window smoke
    /// evidence. Application logic should normally use `windowCount()`.
    pub fn nativeWindowCount() u32 {
        return Window.liveWindowCount();
    }

    pub fn window(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) ?*App {
        const index = self.indexOf(window_id) orelse return null;
        return self.windows.items[index].app;
    }

    pub fn activeWindow(self: *MultiWindowApp) ?*App {
        return self.window(self.lifecycle.active_window_id orelse return null);
    }

    fn sharedGpuSlot(self: *MultiWindowApp) ?*?*SharedGpu {
        if (@import("shared_gpu_policy.zig").enabled(builtin.os.tag, self.config.shared_gpu)) return &self.shared_gpu;
        if (builtin.os.tag == .linux and self.config.shared_gpu and !self.shared_gpu_warned) {
            self.shared_gpu_warned = true;
            std.log.warn("shared_gpu is unavailable on Linux; using an independent GPU per window", .{});
        }
        return null;
    }

    /// Create an unmounted window. Call `App.mount` on the result before run,
    /// or use `createWindowWith` for transactional create+mount.
    pub fn createWindow(self: *MultiWindowApp, config: Config) !*App {
        try self.ensureWindowCapacity();
        const owner = try self.ownerFor(config);
        const app = try App.initWithSharedGpu(self.allocator, config, self.sharedGpuSlot());
        errdefer app.deinit();
        attachOwner(app, owner, config.window.placement, config.window.owner_modal);
        errdefer self.detachOwner(app);
        try self.adopt(app);
        return app;
    }

    /// Transactional create+mount: a mount failure tears down every native/GPU
    /// resource and does not leave a half-registered application window.
    pub fn createWindowWith(self: *MultiWindowApp, config: Config, mount_fn: App.MountFn) !*App {
        try self.ensureWindowCapacity();
        const owner = try self.ownerFor(config);
        const app = try App.initWithSharedGpu(self.allocator, config, self.sharedGpuSlot());
        errdefer app.deinit();
        attachOwner(app, owner, config.window.placement, config.window.owner_modal);
        errdefer self.detachOwner(app);
        try app.mount(mount_fn);
        try self.adopt(app);
        return app;
    }

    pub fn activateWindow(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) bool {
        const app = self.window(window_id) orelse return false;
        self.lifecycle.setFocused(window_id, true);
        app.activate();
        return true;
    }

    /// Close one window. Calls from an input/menu/render callback are queued and
    /// committed at the safe iteration boundary; calls outside the loop tear it
    /// down immediately.
    pub fn closeWindow(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) bool {
        if (!self.lifecycle.requestClose(window_id)) return false;
        self.markClosingTree(window_id);
        self.applyPendingCloses();
        return true;
    }

    /// Set the process-global macOS menu model. Custom command callbacks remain
    /// per-window because native invocation captures the key window id.
    pub fn setMenuModel(self: *MultiWindowApp, model: system_sdk.MenuModel) !void {
        const target = self.activeWindow() orelse return error.NoWindows;
        try target.setMenuModel(model);
    }

    pub fn bindMenuCommand(
        self: *MultiWindowApp,
        window_id: system_sdk.events.WindowId,
        command_id: u64,
        action: ui.actions.Action,
    ) !void {
        const target = self.window(window_id) orelse return error.UnknownWindow;
        target.bindMenuCommand(command_id, action);
    }

    /// Pump AppKit once and dispatch all per-window queues. Returns false after
    /// Cmd+Q, explicit `quit`, or teardown of the last window.
    pub fn pump(self: *MultiWindowApp, timeout_ms: u32) !bool {
        if (self.execution_depth != 0 or self.tearing_down or self.hasActiveCalls()) return error.ReentrantWindowLoop;
        const pool = AutoreleasePool.push();
        defer pool.pop();
        self.loop_iterations +%= 1;
        if (comptime builtin.os.tag == .macos) zenit_memory_loop_begin();
        // SIGTERM/SIGINT after quit_signal.install(): an explicit quit, no veto.
        if (quit_signal.requested() and !self.lifecycle.quit_requested) self.lifecycle.requestQuit();
        if (!self.shouldContinue()) return false;
        // Retire already accepted closes before any potentially blocking native wait.
        for (self.windows.items) |managed| {
            if (managed.app.should_quit) _ = self.lifecycle.requestClose(managed.app.windowId());
        }
        self.applyPendingCloses();
        if (!self.shouldContinue()) return false;
        var maintenance_timeout_ms = timeout_ms;
        for (self.windows.items) |managed| {
            if (managed.nativeClosing()) continue;
            if (managed.app.renderer.nextOffscreenMaintenanceDelayNs()) |delay_ns| {
                const ms = @max(1, (delay_ns +| (std.time.ns_per_ms - 1)) / std.time.ns_per_ms);
                maintenance_timeout_ms = @min(maintenance_timeout_ms, @as(u32, @intCast(@min(ms, std.math.maxInt(u32)))));
            }
        }
        {
            std.debug.assert(self.execution_depth == 0);
            self.execution_depth += 1;
            defer self.execution_depth -= 1;

            var index: usize = 0;
            while (index < self.windows.items.len) : (index += 1) {
                const managed = &self.windows.items[index];
                const result = try managed.app.sdk.pump(if (index == 0) maintenance_timeout_ms else 0);
                // A user quit arrives as a `.quit` event (dispatched below, where
                // it may be vetoed); only an unexplained stop quits directly.
                // A window already committed to its native macOS close must not
                // turn its own pump stop into an application-wide quit.
                if (!result.should_continue and !hasQuitEvent(managed.app.sdk.events()) and !managed.nativeClosing()) self.lifecycle.requestQuit();
                if (result.requested_redraw or pointer_isolation.requestsFrame(test_harness.enabled and isolateOsPointer(), test_harness.enabled and pointer_isolation.keyboardEnabled(), managed.app.sdk.events())) {
                    managed.force_frame = true;
                }
                managed.app.sdk.dispatching = true;
                defer managed.app.sdk.dispatching = false;
                for (managed.app.sdk.events()) |evt| self.dispatchEvent(managed.app.windowId(), evt);
                if (managed.app.should_quit) _ = self.lifecycle.requestClose(managed.app.windowId());
                if (self.lifecycle.quit_requested) break;
            }
            // Resign-key notifications arrive from the shared run loop during
            // any window's pump, so deliver them once every window has pumped.
            for (self.windows.items) |*managed| {
                if (!managed.nativeClosing()) managed.app.dispatchFocusLoss();
            }
        }
        self.applyPendingCloses();
        return self.shouldContinue();
    }

    /// Reconfigure and render every live window independently.
    pub fn frame(self: *MultiWindowApp) !void {
        if (self.execution_depth != 0 or self.tearing_down or self.hasActiveCalls()) return error.ReentrantWindowLoop;
        const pool = AutoreleasePool.push();
        defer pool.pop();
        if (!self.shouldContinue()) return;
        {
            std.debug.assert(self.execution_depth == 0);
            self.execution_depth += 1;
            defer self.execution_depth -= 1;

            const jank_debug = @import("zenit_environment").getBorrowed("ZENIT_DEBUG_JANK") != null;
            for (self.windows.items) |*managed| {
                // Never reconfigure or render a surface whose native window is
                // committed to closing; the App lives only until completion.
                if (managed.nativeClosing()) continue;
                const app = managed.app;
                try app.maybeReconfigureSurface();
                _ = app.renderer.pollBackdropLuminance(app.cx);
                self.header_poll_opportunities +%= 1;
                if (app.shouldRenderAutomaticFrame(managed.force_frame)) {
                    managed.force_frame = false;
                    const t0 = if (jank_debug) @import("zenit_time").Instant.now(app.config.io) catch null else null;
                    self.tick_attempted = true;
                    const submitted_before = app.renderer.frame_count;
                    defer self.tick_submitted += app.renderer.frame_count -| submitted_before;
                    try app.frameAfterChromeSync();
                    if (jank_debug) jankProbe(app.config.io, &app.debug_jank_prev, t0);
                }
                app.maybeTrimIdle();
            }
        }
        self.applyPendingCloses();
    }

    /// How long an application-owned loop (`pump` + `frame` instead of `run`)
    /// may block in `pump` before the next frame, timer, caret, retry, idle trim
    /// or display-link tick is due. Occluded windows contribute no ready work,
    /// and a window whose display link is running waits for its vsync instead
    /// of polling. Combine with the application's own deadlines with `@min`;
    /// never substitute 0 because some window "wants a frame" — that spins
    /// between vsyncs and while windows are hidden.
    pub fn pumpTimeoutMs(self: *MultiWindowApp) u32 {
        return self.automaticPumpTimeoutMs();
    }

    fn automaticPumpTimeoutMs(self: *MultiWindowApp) u32 {
        // A harness scroll stream is input the native queue never sees: wake
        // when its next event is due, as App.run does and as a real wheel
        // event would. Without it the events waited for the next vsync wake
        // (a frame late whenever one fell just after it) or, once the display
        // link stopped, for the 16 ms harness poll.
        const platform_ms = self.platformPumpTimeoutMs();
        const timeout = pumpTimeoutWithStream(platform_ms, test_harness.streamNextDelayNs());
        if (timeout < platform_ms) self.last_wake_reason = .harness;
        return timeout;
    }

    fn platformPumpTimeoutMs(self: *MultiWindowApp) u32 {
        if (!self.deadline_idle_wait) {
            const preview = dev_control.active() and 16 < self.config.pump_timeout_ms;
            self.last_wake_reason = if (preview) .preview else .fallback;
            return if (preview) 16 else self.config.pump_timeout_ms;
        }
        var best_ms: u32 = std.math.maxInt(u32);
        var best_reason: WakeReason = .fallback;
        var wait: render_pacing.MultiWindowIdleWait = .{ .poll_ms = self.config.pump_timeout_ms };
        // Poll for harness files only while some window runs the built-in harness.
        var harness_polls = false;
        for (self.windows.items) |managed| {
            harness_polls = harness_polls or managed.app.builtinHarnessPolls();
            if (managed.nativeClosing()) {
                wait.include(.{ .deadline_ms = self.config.pump_timeout_ms, .closing = true });
                continue;
            }
            const app = managed.app;
            const now = @import("zenit_time").monotonicTimestamp(app.cx.io);
            const retry_at = @max(app.surface_retry_at_ns, if (app.caret_exit.pending) app.caret_exit.retry_at_ns else 0);
            const deadline_ms = app.computeIdleTimeoutMs();
            if (deadline_ms < best_ms) {
                best_ms = deadline_ms;
                best_reason = app.last_wake_reason;
            }
            wait.include(.{
                .deadline_ms = deadline_ms,
                .display_link = app.config.frame_pacing == .display_link,
                .link_running = app.display_link_running,
                .retry_pending = retry_at > now,
                .ready_work = !app.occluded and (managed.force_frame or app.cx.needs_redraw or app.cx.inboxPending() or app.cx.hasReadyWork() or app.cx.hasPendingSceneWork()),
            });
        }
        const timeout = wait.timeout(harness_polls or dev_control.active());
        self.last_wake_reason = if (timeout == best_ms) best_reason else if (timeout >= self.config.pump_timeout_ms) .fallback else if (dev_control.active()) .preview else if (harness_polls) .harness else .cx_deadline;
        return timeout;
    }

    /// Host wake accounting since the loop started (see WakeStats).
    pub fn wakeStats(self: *const MultiWindowApp) WakeStats {
        return self.wake_stats;
    }

    pub fn tick(self: *MultiWindowApp) !bool {
        if (self.execution_depth != 0 or self.tearing_down or self.hasActiveCalls()) return error.ReentrantWindowLoop;
        const pool = AutoreleasePool.push();
        defer pool.pop();
        const timeout = self.automaticPumpTimeoutMs();
        // Accounted on every path out of this tick: a quit from the pump, a frame error.
        var had_events = false;
        self.tick_attempted = false;
        self.tick_submitted = 0;
        defer {
            self.wake_stats.note(had_events, self.tick_attempted, self.tick_submitted, self.last_wake_reason);
            const debug = self.wake_debug orelse blk: {
                const on = @import("zenit_environment").flag("ZENIT_DEBUG_WAKES");
                self.wake_debug = on;
                break :blk on;
            };
            if (debug and self.windows.items.len > 0) {
                printWakeLine(self.wake_stats, @import("zenit_time").monotonicTimestamp(self.windows.items[0].app.config.io), &self.wake_debug_printed_ns);
            }
        }
        const pump_started: ?i128 = if (self.windows.items.len > 0) @import("zenit_time").monotonicTimestamp(self.windows.items[0].app.config.io) else null;
        const keep_going = try self.pump(timeout);
        for (self.windows.items) |managed| had_events = had_events or managed.app.sdk.events().len > 0;
        if (pump_started) |started| if (self.windows.items.len > 0) {
            had_events = had_events or pumpWokeEarly(started, @import("zenit_time").monotonicTimestamp(self.windows.items[0].app.config.io), timeout);
        };
        if (!keep_going) return false;
        // MultiWindowApp owns the event loop just like App.run(). Drain the
        // process-global Harness queue exactly once after platform events so
        // DevTools and other auxiliary-window apps remain automatable.
        if (dev_control.enabled) dev_control.drain();
        if (test_harness.enabled) {
            g_harness_host = self;
            test_harness.setCommandBoundaryCallbacks(beginHarnessCommand, endHarnessCommand);
            defer {
                test_harness.setCommandBoundaryCallbacks(null, null);
                g_harness_host = null;
            }
            if (test_harness.drainCommandsRequestFrame()) {
                for (self.windows.items) |*managed| {
                    if (managed.app.cx == g_test_cx) managed.force_frame = true;
                }
            }
        }
        // App.quit() may come from a harness command or application callback,
        // without a native event to pass through dispatchToWindow. Retire such
        // windows before rendering instead of waiting for another input event.
        for (self.windows.items) |managed| {
            if (managed.app.should_quit) _ = self.lifecycle.requestClose(managed.app.windowId());
        }
        self.applyPendingCloses();
        if (!self.shouldContinue()) return false;
        try self.frame();
        if (test_harness.enabled) test_harness.afterFrame();
        return self.shouldContinue();
    }

    /// Run until the last window closes or an application-wide quit is
    /// requested. Quit stops pumping and returns; the owning caller's deferred
    /// `deinit()` then destroys every remaining native/GPU/UI window resource.
    pub fn run(self: *MultiWindowApp) !void {
        while (try self.tick()) {}
        for (self.windows.items) |*managed| {
            if (managed.app.display_link_running) {
                managed.app.win.stopDisplayLink();
                managed.app.display_link_running = false;
            }
        }
    }

    /// Render this window on the next `frame()` without waiting for a display
    /// tick. For work the application did outside event dispatch whose result
    /// must be on screen before more input is handled, such as a command from
    /// its own test harness (the built-in harness does this itself).
    pub fn requestFrame(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) void {
        const index = self.indexOf(window_id) orelse return;
        self.windows.items[index].force_frame = true;
    }

    /// Wake the application loop from any thread (a watcher, a language
    /// server reader, terminal output) so it handles new work without waiting
    /// for its pump timeout. Safe to call before or during a pump.
    pub fn wakeFromAnyThread() void {
        platform.Window.postEmptyEvent();
    }

    pub fn quit(self: *MultiWindowApp) void {
        self.lifecycle.requestQuit();
        Window.postEmptyEvent();
    }

    pub fn shouldContinue(self: *const MultiWindowApp) bool {
        return !self.lifecycle.quit_requested and self.windows.items.len > 0;
    }

    /// A user quit request: the application may veto it, which withdraws the
    /// native request so the next pump does not report it again.
    fn requestUserQuit(self: *MultiWindowApp) void {
        if (self.lifecycle.quit_requested) return;
        if (self.config.on_quit_request) |allow| if (!allow(self)) {
            Window.cancelAppQuit();
            return;
        };
        self.lifecycle.requestQuit();
    }

    fn hasQuitEvent(events: []const system_sdk.events.Event) bool {
        for (events) |evt| if (evt == .quit) return true;
        return false;
    }

    fn ownerFor(self: *MultiWindowApp, config: Config) !?*App {
        const owner_id = config.window.owner orelse return null;
        const owner = self.window(owner_id) orelse return error.UnknownOwnerWindow;
        if (owner.cx.close_requested or owner.destroying) return error.OwnerWindowClosing;
        return owner;
    }

    fn attachOwner(app: *App, owner: ?*App, placement: @import("window_config.zig").Placement, owner_modal: bool) void {
        const target = owner orelse return;
        app.owner_window = target.windowId();
        if (!app.win.setOwner(&target.win)) {
            std.log.scoped(.zenit_runtime).warn("owned windows are not supported by this window backend", .{});
        } else if (owner_modal) {
            if (comptime @hasDecl(Window, "setOwnerModal")) app.win.setOwnerModal(&target.win, true);
        }
        if (placement == .center_on_owner) _ = app.win.centerOnOwner(&target.win);
    }

    /// Cut the native owner relation while both windows are still alive.
    fn detachOwner(self: *MultiWindowApp, app: *App) void {
        const owner_id = app.owner_window orelse return;
        if (self.window(owner_id)) |owner| app.win.clearOwner(&owner.win);
        app.owner_window = null;
    }

    fn ensureWindowCapacity(self: *MultiWindowApp) !void {
        if (self.windows.items.len >= max_windows) return error.TooManyWindows;
        // Reserve the whole bound once: callbacks invoked while iterating the
        // list (events, focus loss, quit request) may create a window, and a
        // reallocation would leave the iteration reading freed memory.
        try self.windows.ensureTotalCapacity(self.allocator, max_windows);
    }

    fn adopt(self: *MultiWindowApp, app: *App) !void {
        try self.lifecycle.add(app.windowId());
        self.windows.appendAssumeCapacity(.{ .app = app });
    }

    fn dispatchEvent(
        self: *MultiWindowApp,
        pump_owner_window_id: system_sdk.events.WindowId,
        evt: system_sdk.events.Event,
    ) void {
        if (self.config.on_event) |observe| observe(self, evt);
        switch (evt) {
            .quit => {
                self.requestUserQuit();
                return;
            },
            .window_close_requested => |e| {
                self.dispatchToWindow(e.window_id, evt);
                return;
            },
            .window_focused => |e| {
                self.lifecycle.setFocused(e.window_id, e.focused);
                self.dispatchToWindow(e.window_id, evt);
                return;
            },
            .menu_command => |e| {
                if (self.config.on_menu_command) |handle| {
                    if (handle(self, .{ .command_id = e.command_id, .window_id = e.window_id })) return;
                }
                // The native menu queue is process-global, so A's SDK pump may
                // dequeue a command captured while B was key. Never infer the
                // target from the pump owner; route the captured id instead.
                const target = self.lifecycle.menuTargetFromPump(pump_owner_window_id, e.window_id) orelse return;
                self.dispatchToWindow(target, evt);
                return;
            },
            .app_reopen => {
                // Application-wide: every window's App may handle it (`Config.on_reopen`).
                for (self.windows.items) |*managed| {
                    if (managed.nativeClosing()) continue;
                    _ = managed.app.processEvent(evt);
                }
                return;
            },
            .frame_requested, .system_theme_changed => {
                for (self.windows.items) |*managed| {
                    if (managed.nativeClosing()) continue;
                    _ = managed.app.processEvent(evt);
                    managed.force_frame = true;
                }
                return;
            },
            else => {},
        }
        const target = evt.targetWindowId() orelse return;
        self.dispatchToWindow(target, evt);
    }

    fn dispatchToWindow(self: *MultiWindowApp, window_id: system_sdk.events.WindowId, evt: system_sdk.events.Event) void {
        const index = self.indexOf(window_id) orelse return;
        const managed = &self.windows.items[index];
        // A window committed to its native macOS close no longer receives
        // editing/input dispatch; its App/Cx stay alive only until AppKit
        // reports close completion.
        if (managed.nativeClosing()) return;
        if (managed.app.processEvent(evt) and pointer_isolation.eventForcesFrame(evt)) managed.force_frame = true;
        // `App.quit()` remains meaningful when a window is managed: it closes
        // that window, while `MultiWindowApp.quit()` exits the application.
        if (managed.app.should_quit) _ = self.lifecycle.requestClose(window_id);
    }

    fn hasActiveCalls(self: *const MultiWindowApp) bool {
        for (self.windows.items) |managed| if (managed.app.cx.hasActiveCalls()) return true;
        return false;
    }

    fn markClosingTree(self: *MultiWindowApp, id: system_sdk.events.WindowId) void {
        if (self.window(id)) |app| app.cx.close_requested = true;
        for (self.windows.items) |managed| {
            if (managed.app.owner_window == id) self.markClosingTree(managed.app.windowId());
        }
    }

    fn beginHarnessCommand() void {
        if (g_harness_host) |host| host.execution_depth += 1;
    }

    fn endHarnessCommand() void {
        if (g_harness_host) |host| {
            host.execution_depth -= 1;
            host.applyPendingCloses();
        }
    }

    fn applyPendingCloses(self: *MultiWindowApp) void {
        for (self.windows.items) |managed| {
            if (managed.app.should_quit) {
                _ = self.lifecycle.requestClose(managed.app.windowId());
                self.markClosingTree(managed.app.windowId());
            }
        }
        if (self.execution_depth != 0 or self.tearing_down or self.hasActiveCalls()) return;
        self.tearing_down = true;
        defer self.tearing_down = false;
        while (self.lifecycle.popPendingClose()) |window_id| {
            self.markClosingTree(window_id);
            if (comptime builtin.os.tag == .macos) {
                self.beginNativeCloseTree(window_id);
            } else {
                self.teardownWindowNow(window_id);
            }
        }
        if (comptime builtin.os.tag == .macos) self.finishNativeCloses();
    }

    /// Close children before their owner: AppKit can close attached children
    /// implicitly when the owner closes, so every child needs its own lifetime
    /// barrier established first. Ownership only points to an older live App.
    fn beginNativeCloseTree(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) void {
        if (comptime builtin.os.tag != .macos) return;
        const index = self.indexOf(window_id) orelse return;
        if (self.windows.items[index].nativeClosing()) return;
        self.windows.items[index].native_close = .waiting;
        const app = self.windows.items[index].app;
        app.exitCaretFlip();
        app.clearCaretPatch();
        if (app.display_link_running) {
            app.win.stopDisplayLink();
            app.display_link_running = false;
        }
        // No resource disposal occurs while initiating this tree; nevertheless
        // retain ids rather than ArrayList element pointers across native calls.
        var children: [max_windows]system_sdk.events.WindowId = undefined;
        var count: usize = 0;
        for (self.windows.items) |child| {
            if (child.app.owner_window == window_id) {
                children[count] = child.app.windowId();
                count += 1;
            }
        }
        for (children[0..count]) |child_id| self.beginNativeCloseTree(child_id);
        const current = self.indexOf(window_id) orelse return;
        if (!self.windows.items[current].app.win.beginClose()) {
            // A missing native handle has no lifetime left to await. Its live
            // children still finish normally before this App is disposed.
            self.windows.items[current].native_close = .unavailable;
        }
    }

    fn finishNativeCloses(self: *MultiWindowApp) void {
        if (comptime builtin.os.tag != .macos) return;
        var index: usize = 0;
        while (index < self.windows.items.len) {
            const managed = &self.windows.items[index];
            if (!managed.nativeClosing() or
                (managed.native_close == .waiting and !managed.app.win.closeCompleted()))
            {
                index += 1;
                continue;
            }
            const id = managed.app.windowId();
            var has_child = false;
            for (self.windows.items) |child| {
                if (child.app.owner_window == id) {
                    has_child = true;
                    break;
                }
            }
            // Even a completed child must be disposed first. This also covers
            // grandchildren: teardown below is always a leaf operation.
            if (has_child) {
                index += 1;
                continue;
            }
            self.teardownWindowNow(id);
            // on_destroy may register a replacement, and orderedRemove shifts
            // peers. Reacquire every pointer and preserve last-window semantics.
            index = 0;
        }
    }

    /// Immediate resource teardown for one window and its owned children.
    /// On macOS regular close calls this only for completed leaves. Explicit
    /// quit/deinit retains its documented forced-disposal behavior.
    /// Callers must hold the iteration guard.
    fn teardownWindowNow(self: *MultiWindowApp, window_id: system_sdk.events.WindowId) void {
        // Owned windows close with their owner, and go first so their native
        // relation is cut while the owner still exists.
        var child_index: usize = 0;
        while (child_index < self.windows.items.len) {
            const child = self.windows.items[child_index].app;
            if (child.owner_window == window_id) {
                self.teardownWindowNow(child.windowId());
                child_index = 0;
                continue;
            }
            child_index += 1;
        }
        const index = self.indexOf(window_id) orelse return;
        const owner_id = self.windows.items[index].app.owner_window;
        self.detachOwner(self.windows.items[index].app);
        const managed = self.windows.orderedRemove(index);
        // Native closes finish asynchronously, so by now another window may
        // already be active (e.g. a new panel opened while this one closed).
        // Only a window that still held focus hands it on.
        const handoff = self.lifecycle.removedFocusHandoff(window_id, owner_id);
        managed.app.deinit();
        // AppKit normally promotes a remaining window. Make the lifecycle
        // fallback explicit so first responder/IME/menu routing is never left
        // attached to the destroyed context.
        if (handoff != null) {
            var target = self.activeWindow();
            if (comptime builtin.os.tag == .macos) {
                if (target) |active| {
                    if (self.windows.items[self.indexOf(active.windowId()).?].nativeClosing()) {
                        target = null;
                        for (self.windows.items) |remaining| {
                            if (!remaining.nativeClosing()) target = remaining.app;
                        }
                        if (target) |remaining| self.lifecycle.setFocused(remaining.windowId(), true);
                    }
                }
            }
            if (target) |active| {
                if (comptime builtin.os.tag == .macos) active.win.restoreFocus() else active.activate();
            }
        }
    }

    fn indexOf(self: *const MultiWindowApp, window_id: system_sdk.events.WindowId) ?usize {
        for (self.windows.items, 0..) |managed, index| {
            if (managed.app.windowId() == window_id) return index;
        }
        return null;
    }
};

// ============================================================================
// private helpers
// ============================================================================

/// Synced from MetalView.setFrameSize during live resize: reconfigure surface/viewport
/// and render so content reflows frame-by-frame (native behavior), not CoreAnimation
/// stretch of old frame. Native code also calls this at the final resize boundary,
/// after live resize ends. Other programmatic setFrameSize calls use the main loop.
fn liveResizeRender(ctx: ?*anyopaque) callconv(.c) void {
    liveResizeStep(ctx, .resize);
}

/// Native refresh-rate ticker during live resize: renders only in display
/// periods that have not presented a setFrameSize frame (LiveResizeTickGate).
fn liveResizeTick(ctx: ?*anyopaque) callconv(.c) void {
    liveResizeStep(ctx, .ticker);
}

fn livePixelSize(ctx: *anyopaque) [2]u32 {
    const app: *App = @ptrCast(@alignCast(ctx));
    return app.win.getDrawableSize();
}

fn liveResizeStep(ctx: ?*anyopaque, source: enum { resize, ticker }) void {
    const pool = AutoreleasePool.push();
    defer pool.pop();
    const app: *App = @ptrCast(@alignCast(ctx orelse return));
    if (app.in_live_resize_render) return;
    app.in_live_resize_render = true;
    defer app.in_live_resize_render = false;
    // Native Header policy may change layout without changing the outer window.
    // Publish that state/layout before reading the drawable and testing dirtiness;
    // otherwise the final resize can be skipped or use the previous projection.
    chrome_controller.syncChrome(app);
    app.maybeReconfigureSurface() catch |err| {
        std.log.scoped(.zenit_runtime).warn("live-resize surface reconfigure failed: {s}", .{@errorName(err)});
        return;
    };
    if (source == .ticker and !app.live_resize_tick_gate.tickerShouldRender()) return;
    // The final callback runs after AppKit leaves tracking mode. The last
    // tracking frame may have consumed dirtiness before dependent views adopted
    // their committed bounds; final flush must not be gated by wantsFrame().
    if (comptime builtin.os.tag == .macos) {
        if (!app.win.isInLiveResize()) app.cx.needs_redraw = true;
    }
    // Called both by setFrameSize: (size changed -> maybeReconfigureSurface sets needs_redraw)
    // and by native live-resize ticker at refresh rate (drives animation during drag hold);
    // skips redraw when static and size unchanged.
    if (!app.cx.wantsFrame()) return;
    // A stale-size discard redraws once in place: inside AppKit's tracking
    // loop no main-loop iteration follows, and this step's CA transaction is
    // the one carrying the new bounds.
    var retried = false;
    while (true) {
        const frames_before = app.renderer.frame_count;
        const discards_before = app.renderer.stale_drawable_discards;
        app.frameAfterChromeSync() catch |err| {
            std.log.scoped(.zenit_runtime).warn("live-resize frame failed: {s}", .{@errorName(err)});
            return;
        };
        if (app.renderer.last_frame_presented and app.renderer.frame_count != frames_before) {
            if (source == .resize) app.live_resize_tick_gate.didPresentResizeFrame();
            return;
        }
        if (retried or app.renderer.stale_drawable_discards == discards_before) return;
        retried = true;
        app.maybeReconfigureSurface() catch return;
    }
}

/// ZENIT_DEBUG_JANK=1: logs line when consecutive render dt > 20ms (and < 100ms, longer is
/// idle gap): [jank] dt=... frame_wall=... : dt wall-clock vs prior frame, frame_wall
/// this frame's own cost.
fn jankProbe(io: std.Io, prev: *?@import("zenit_time").Instant, t0: ?@import("zenit_time").Instant) void {
    const now = @import("zenit_time").Instant.now(io) catch return;
    defer prev.* = now;
    const p = prev.* orelse return;
    const dt_ms = @as(f64, @floatFromInt(now.since(p))) / 1e6;
    const wall_ms = if (t0) |t| @as(f64, @floatFromInt(now.since(t))) / 1e6 else 0;
    if (dt_ms > 20.0 and dt_ms < 100.0) std.debug.print("[jank] dt={d:.1}ms frame_wall={d:.1}ms\n", .{ dt_ms, wall_ms });
}

/// Font fallback chain; return first usable. macOS also tries system font dir absolute
/// path as last backstop.
const ResolvedFont = struct { font: *Font, family: []const u8 };

fn loadWeightedFont(context: *anyopaque, font_size: f32, font_weight: u16) ?*Font {
    const app: *App = @ptrCast(@alignCast(context));
    const family = app.resolved_font_family orelse return null;
    const Desc = @import("zenit_reflection").params(@TypeOf(FontManager.findFont))[1].type.?;
    const weight: @FieldType(Desc, "weight") = if (font_weight <= 100) .thin else if (font_weight <= 300) .light else if (font_weight <= 400) .regular else if (font_weight <= 500) .medium else if (font_weight <= 600) .semibold else if (font_weight <= 700) .bold else if (font_weight <= 800) .heavy else .black;
    return app.font_manager.findFont(.{ .family = family, .size = font_size, .weight = weight, .style = .normal }) catch null;
}

/// The platform UI font (TextProps.font_family = system UI): CoreText's system font, whose
/// optical size and tracking follow the point size (native controls' labels).
fn loadSystemUiFont(context: *anyopaque, font_size: f32, font_weight: u16) ?*Font {
    const app: *App = @ptrCast(@alignCast(context));
    const Desc = @import("zenit_reflection").params(@TypeOf(FontManager.findFont))[1].type.?;
    const weight: @FieldType(Desc, "weight") = if (font_weight <= 100) .thin else if (font_weight <= 300) .light else if (font_weight <= 400) .regular else if (font_weight <= 500) .medium else if (font_weight <= 600) .semibold else if (font_weight <= 700) .bold else if (font_weight <= 800) .heavy else .black;
    return app.font_manager.findFont(.{ .family = "system-ui", .size = font_size, .weight = weight, .style = .normal }) catch null;
}

fn findFontWithFallback(fm: *FontManager, size: u32, families: []const []const u8) !ResolvedFont {
    for (families) |family| {
        if (fm.findFont(.{
            .family = family,
            .size = @floatFromInt(size),
            .weight = .regular,
            .style = .normal,
        }) catch null) |font| {
            return .{ .font = font, .family = family };
        }
    }
    if (comptime builtin.os.tag == .macos) {
        const paths = [_][:0]const u8{
            "/System/Library/Fonts/Helvetica.ttc",
            "/System/Library/Fonts/Menlo.ttc",
        };
        const path_families = [_][]const u8{ "Helvetica", "Menlo" };
        inline for (paths, path_families) |path, fam| {
            if (fm.loadFont(path, size) catch null) |font| {
                return .{ .font = font, .family = fam };
            }
        }
    }
    return error.FontLoadFailed;
}

// measure_fn signature (fn([*]const u8, usize, f32, u16, bool) f32) takes no context
// param, only global static pointer. Retained for compat reading old Cx.measure_fn;
// framework internals and layout main path use measure_ctx_fn / Cx.measureTextWidth
// to isolate multi-window font context.
var g_font_selector_for_measure: ?*FontSelector = null;

/// Process-level text hook ownership stack: hooks always point to top-of-stack App's
/// selector.
var g_text_hook_owners: text_hook_owners.OwnerStack(MultiWindowApp.max_windows) = .{};

/// Point three process-level text outlets (no-context measure fallback / GlyphRun font
/// parser / drawn-width measure) all to ctx (a *FontSelector), or null to unwind all.
fn installProcessTextHooks(ctx: ?*anyopaque) void {
    if (ctx) |c| {
        g_font_selector_for_measure = @ptrCast(@alignCast(c));
        ui.text_shaping.setShapeFontResolver(&resolveShapeFont, c);
        ui.text_shaping.setDrawnTextMeasure(&measureShapeTextAsDrawn, c);
    } else {
        g_font_selector_for_measure = null;
        ui.text_shaping.setShapeFontResolver(null, null);
        ui.text_shaping.setDrawnTextMeasure(null, null);
    }
}

/// Context-aware measure: context is this App's FontSelector, so concurrent Apps don't
/// clobber each other (contrast global static pointer measure below).
fn measureTextWithCtx(ctx: *anyopaque, text_ptr: [*]const u8, text_len: usize, font_size: f32, font_weight: u16, use_italic: bool) f32 {
    const fs: *FontSelector = @ptrCast(@alignCast(ctx));
    return fs.measureTextWidth(text_ptr[0..text_len], font_size, font_weight, use_italic);
}

/// GlyphRun pipeline font parser: shares FontSelector.resolveFonts with render, and passes
/// **content**, so it cuts to fallback for CJK/hiragana/Hangul exactly as render does.
///
/// == Why shapingFont(), not fallback orelse primary ==
/// Render (command_encoder.encodeText) passes primary to the shaper as the font for the entire
/// segment; fallback is only a per-glyph supplemental hint (CoreText picks per run attribute, see
/// text_renderer.getOrCreateGlyphFallbackFont). Preferring fallback in measure would shape the
/// whole segment with a font differing from render.
///
/// Italic is where the wrong path always bites: resolveContentFallback always returns the upright
/// regular_font for italic (fallback when the italic face lacks glyphs), so every italic segment
/// measures with the upright font but renders italic. Inter Italic is wider than upright, so a
/// .fit container tightens to upright width and italic glyphs clip at the right edge (long
/// filenames lose end chars in an italic preview file tab).
fn resolveFamilyFont(
    ctx: *anyopaque,
    family: u16,
    size: f32,
    weight: u16,
    italic: bool,
) ?*Font {
    const reg: *render.FontRegistry = @ptrCast(@alignCast(ctx));
    return reg.resolve(@fromBackingInt(@intCast(family)), size, weight, italic);
}

fn resolveShapeFont(
    ctx: *anyopaque,
    content: []const u8,
    font_size: f32,
    font_weight: u16,
    use_italic: bool,
    use_monospace: bool,
    font_family: u16,
) ?*Font {
    const fs: *FontSelector = @ptrCast(@alignCast(ctx));
    return fs.resolveFonts(content, .{
        .font_size = font_size,
        .font_weight = font_weight,
        // Must pass as-is; this is outlet 4. Skip it and measure uses default family, render
        // uses user choice, cursor/selection systematically offset.
        .font_family = font_family,
        .use_italic = use_italic,
        .use_monospace = use_monospace,
    }).shapingFont();
}

/// Authoritative rich-text measurement bridge. FontSelector is already bound
/// by AppRenderer.setFonts to this App's stable TextRenderer, so this executes
/// the same segmentation, fallback-stack selection and glyph-advance loop as
/// drawing instead of reshaping with an approximate local font.
fn measureShapeTextAsDrawn(
    ctx: *anyopaque,
    content: []const u8,
    font_size: f32,
    font_weight: u16,
    use_italic: bool,
    use_monospace: bool,
    font_family: u16,
    use_symbols: bool,
    monospace_char_width: f32,
) ?f32 {
    const fs: *FontSelector = @ptrCast(@alignCast(ctx));
    return fs.measureTextWidthWithProps(content, .{
        .font_size = font_size,
        .font_weight = font_weight,
        .font_family = font_family,
        .use_italic = use_italic,
        .use_monospace = use_monospace,
        .use_symbols = use_symbols,
        .monospace_char_width = monospace_char_width,
    });
}

fn measureText(text_ptr: [*]const u8, text_len: usize, font_size: f32, font_weight: u16, use_italic: bool) f32 {
    const fs = g_font_selector_for_measure orelse return @as(f32, @floatFromInt(text_len)) * font_size * 0.5;
    return fs.measureTextWidth(text_ptr[0..text_len], font_size, font_weight, use_italic);
}

fn sdkModifiersToUi(m: system_sdk.events.Modifiers) ui.events.Modifiers {
    return .{ .shift = m.shift, .ctrl = m.ctrl, .alt = m.alt, .super = m.super };
}

fn sdkMouseButtonToUi(btn: system_sdk.events.MouseButton) ?ui.events.MouseButton {
    return switch (btn) {
        .left => .left,
        .right => .right,
        .middle => .middle,
        .other => null,
    };
}

test "preview keeps the ordinary surface configuration" {
    // Executed with and without -Ddev-preview. These are the production
    // configure()/resize() values, not a second preview-specific implementation.
    const actual = App.surfaceConfigFor(801, 603);
    try std.testing.expectEqual(gpu.Backend.SurfaceConfiguration{
        .format = .bgra8_unorm,
        .width = 801,
        .height = 603,
        .usage = .color_target_and_read,
        .present_mode = .fifo,
        .alpha_mode = .fully_opaque,
        .maximum_frame_latency = 2,
    }, actual);
    // Frame testing/retained screenshots remain exclusively controlled by
    // test-mode. Any preview dependency in the renderer must be reviewed here.
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("renderer.zig"), "dev_preview") == null);
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("renderer.zig"), "dev_control") == null);
    const Fields = @import("zenit_reflection").fields(AppRenderer);
    inline for (Fields) |field| if (comptime std.mem.eql(u8, field.name, "retain_present_copy")) {
        const default: *const bool = @ptrCast(@alignCast(field.default_value_ptr.?));
        try std.testing.expect(!default.*);
    };
}

/// Field-by-field copy of the renderer's stage sums into the harness mirror.
pub fn harnessStageTotals(totals: anytype) test_harness.StageTotals {
    var out: test_harness.StageTotals = .{};
    inline for (@typeInfo(test_harness.StageTotals).@"struct".field_names) |name| @field(out, name) = @field(totals, name);
    return out;
}

test "single-window application quit asks on_close_request" {
    const Gate = struct {
        var allow = false;
        var calls: usize = 0;
        fn ask(app: *App) bool {
            calls += 1;
            // A reentrant quit from the callback is ignored, not recursed.
            app.requestApplicationQuit();
            return allow;
        }
    };
    var app: App = undefined;
    app.config = .{ .io = std.testing.io, .on_close_request = Gate.ask };
    app.should_quit = false;
    app.destroying = false;
    app.chrome = .{ .initial = undefined };
    app.requestApplicationQuit();
    try std.testing.expectEqual(@as(usize, 1), Gate.calls);
    try std.testing.expect(!app.should_quit and !app.chrome.checking_close);
    Gate.allow = true;
    app.requestApplicationQuit();
    try std.testing.expectEqual(@as(usize, 2), Gate.calls);
    try std.testing.expect(app.should_quit);
    // Already quitting or tearing down: no further confirmation.
    app.requestApplicationQuit();
    app.should_quit = false;
    app.destroying = true;
    app.requestApplicationQuit();
    try std.testing.expectEqual(@as(usize, 2), Gate.calls);
    try std.testing.expect(!app.should_quit);
    // Without a handler the quit stays unconditional.
    app.destroying = false;
    app.config.on_close_request = null;
    app.requestApplicationQuit();
    try std.testing.expect(app.should_quit);
}

test "WakeStats: a pump that delivered nothing and rendered nothing is counted by what set its timeout" {
    var w: WakeStats = .{};
    w.note(true, true, 1, .fallback); // input that rendered
    w.note(false, true, 1, .cx_deadline); // a deadline that rendered (caret flip, timer)
    w.note(false, true, 0, .cx_deadline); // tried to render, the drawable timed out
    w.note(false, false, 0, .fallback); // the idle_wait_ms safety net
    w.note(false, false, 0, .maintenance); // resource trim
    w.note(false, false, 0, .cx_deadline); // a deadline that turned out to have nothing to draw
    try std.testing.expectEqual(@as(u64, 6), w.pumps);
    try std.testing.expectEqual(@as(u64, 1), w.event_wakes);
    try std.testing.expectEqual(@as(u64, 5), w.timeout_wakes);
    try std.testing.expectEqual(@as(u64, 3), w.frame_attempts);
    try std.testing.expectEqual(@as(u64, 2), w.frames);
    try std.testing.expectEqual(@as(u64, 1), w.fallback_timeouts);
    try std.testing.expectEqual(@as(u64, 1), w.maintenance_timeouts);
    try std.testing.expectEqual(@as(u64, 1), w.deadline_timeouts);
    try std.testing.expectEqual(@as(u64, 0), w.fallback_work);
    // The safety net woke with work to do: a producer that did not wake the loop.
    w.note(false, true, 1, .fallback);
    try std.testing.expectEqual(@as(u64, 1), w.fallback_work);
    try std.testing.expectEqual(@as(u64, 1), w.fallback_timeouts);
}

test "a pump that ends before its timeout without a native event was woken, not timed out" {
    const ms = std.time.ns_per_ms;
    try std.testing.expect(pumpWokeEarly(0, 3 * ms, std.math.maxInt(u32)));
    try std.testing.expect(pumpWokeEarly(0, 100 * ms, 500));
    try std.testing.expect(!pumpWokeEarly(0, 500 * ms, 500));
    try std.testing.expect(!pumpWokeEarly(0, 499 * ms + ms / 2, 500));
    try std.testing.expect(!pumpWokeEarly(0, 0, 0));
}
