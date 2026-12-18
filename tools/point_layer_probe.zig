//! Runs the point layer's pixel cases, and those of the point_cloud example's
//! material, on this machine's GPU backend without a window (OpenGL on Wayland
//! needs one). Prints one line per case; exits nonzero when any failed.
const std = @import("std");
const gpu = @import("gpu");
const layer_cases = @import("zenit_app").gpu_layer.gpu_cases;
const globe_cases = @import("globe_cases");

// The native window bridge calls exports of the runtime.
comptime {
    if (@import("builtin").is_test) _ = &@import("zenit_app").App.init;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    var software = false;
    for ((try init.minimal.args.toSlice(init.arena.allocator()))[1..]) |arg| {
        if (std.mem.eql(u8, arg, "--allow-software")) software = true else return error.InvalidArgument;
    }

    var window: if (gpu.backend_kind == .opengl) @import("platform").Window else void = undefined;
    if (comptime gpu.backend_kind == .opengl) window = try .init(64, 64, "Zenit point layer probe");
    defer if (comptime gpu.backend_kind == .opengl) window.deinit();

    var instance = switch (comptime gpu.backend_kind) {
        .vulkan => try gpu.Backend.Instance.initWithOptions(allocator, .{}, .{ .allow_software = software, .require_validation = true }),
        .opengl => blk: {
            const surface = window.surface;
            break :blk try gpu.Backend.Instance.initWithOptions(allocator, .{}, .{
                .allow_software = software,
                .require_validation = true,
                .wayland_display = surface.display,
                .wayland_surface = surface.surface,
            });
        },
        else => try gpu.Backend.Instance.init(allocator, .{}),
    };
    defer instance.deinit();
    const adapters = try instance.enumerateAdapters();
    defer allocator.free(adapters);
    if (adapters.len == 0) return error.NoAdapter;
    defer adapters[0].deinit();
    var made = try adapters[0].requestDevice(allocator, .{});
    defer made.device.deinit();
    defer made.queue.deinit();

    var fixture: layer_cases.Fixture = undefined;
    try fixture.init(allocator, &made.device, &made.queue);
    defer fixture.deinit();
    var failed: u32 = 0;
    for (layer_cases.all ++ globe_cases.all) |case| {
        if (case.run(&fixture)) |_| {
            std.debug.print("PASS {s}\n", .{case.name});
        } else |err| {
            failed += 1;
            std.debug.print("FAIL {s}: {s}\n", .{ case.name, @errorName(err) });
        }
    }
    std.debug.print("POINT_LAYER_PROBE backend={s} cases={d} failed={d}\n", .{ @tagName(gpu.backend_kind), layer_cases.all.len + globe_cases.all.len, failed });
    if (failed != 0) return error.CasesFailed;
}

test "cases pass on this machine" {
    if (comptime gpu.backend_kind != .metal) return error.SkipZigTest; // SKIP-REASON: the point layer pixel cases render through Metal only
    const a = std.testing.allocator;
    var instance = try gpu.Backend.Instance.init(a, .{});
    defer instance.deinit();
    const adapters = try instance.enumerateAdapters();
    defer a.free(adapters);
    if (adapters.len == 0) return error.SkipZigTest; // SKIP-REASON: no Metal device (headless runner)
    defer adapters[0].deinit();
    var made = try adapters[0].requestDevice(a, .{});
    defer made.device.deinit();
    defer made.queue.deinit();
    var fixture: layer_cases.Fixture = undefined;
    try fixture.init(a, &made.device, &made.queue);
    defer fixture.deinit();
    for (globe_cases.all) |case| try case.run(&fixture);
}

test {
    _ = globe_cases;
}
