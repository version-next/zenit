const std = @import("std");
// Zig's build graph must invalidate native objects when included bridge files
// change, including incremental acceptance bundles that reuse the guest cache.
const linux_native_revision_flag = blk: {
    @setEvalBranchQuota(1000000);
    break :blk std.fmt.comptimePrint("-DZENIT_LINUX_NATIVE_REV=0x{x}ULL", .{std.hash.Wyhash.hash(0, @embedFile("native/linux/wayland/cursor.inc") ++ @embedFile("native/linux/wayland/keyboard.inc") ++ @embedFile("native/linux/wayland/pointer.inc") ++
        @embedFile("native/linux/wayland/clipboard.inc") ++ @embedFile("native/linux/wayland/text_input.inc") ++ @embedFile("native/linux/wayland/scaling.inc") ++ @embedFile("native/linux/wayland/window.h") ++ @embedFile("vendor/libdecor/libdecor.h") ++
        @embedFile("native/linux/vulkan_pipeline.inc") ++ @embedFile("native/linux/vulkan_resources.inc") ++
        @embedFile("native/linux/vulkan_device.h") ++ @embedFile("native/linux/png.inc") ++
        @embedFile("native/linux/text_layout.h") ++ @embedFile("native/linux/opengl_device.h") ++ @embedFile("native/linux/opengl_resources.inc") ++ @embedFile("native/linux/opengl_pipeline.inc"))});
};

/// Give the executable's Zig code Apple's synchronous unwind tables (Apple
/// clang's default, `-funwind-tables=1`) unless the module already chose.
///
/// Zig defaults to asynchronous tables. LLVM cannot express their epilogue CFI
/// as compact unwind, so every Zig function lands in `__unwind_info` as DWARF
/// mode. Debug builds capture a stack trace on every DebugAllocator alloc and
/// free, and std's unwinder then interprets DWARF CFI for each frame: a
/// Storybook switch from Controls to Button made ~10k allocator calls and spent
/// 97% of its time there. Synchronous tables yield compact FRAME entries, which
/// are exact at call sites (allocator traces, panics). Imported modules that
/// leave the setting unset inherit it from the root module.
fn useDarwinUnwindTables(exe: *std.Build.Step.Compile) void {
    if (!exe.rootModuleTarget().os.tag.isDarwin()) return;
    if (exe.root_module.unwind_tables == null) exe.root_module.unwind_tables = .sync;
}

// Hash local native include contents explicitly. Enumerate macOS includes and
// shared headers in native/, so newly added bridge includes cannot silently
// reuse an old native object. Stable path order avoids filesystem-order churn.
fn macosNativeFlags(owner: *std.Build, source: *std.Build) []const []const u8 {
    // Zig 0.17 caches configuration separately from compiler dependency
    // manifests. Register both file contents and directory entries: raw IO
    // alone would reuse stale flags, including when a new header is added.
    owner.dependOnDirectoryContents(source.path("native"));
    owner.dependOnDirectoryContents(source.path("native/macos"));
    var dir = source.root.openDir(owner.graph.io, "native", .{ .iterate = true }) catch @panic("open native includes");
    defer dir.close(owner.graph.io);
    var walker = dir.walk(owner.allocator) catch @panic("walk native includes");
    defer walker.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    while (walker.next(owner.graph.io) catch @panic("enumerate native includes")) |entry| {
        if (entry.kind == .directory and std.mem.startsWith(u8, entry.path, "macos/")) {
            owner.dependOnDirectoryContents(source.path(source.pathJoin(&.{ "native", entry.path })));
        }
        if (entry.kind != .file) continue;
        if (!std.mem.startsWith(u8, entry.path, "macos/") and std.mem.indexOfScalar(u8, entry.path, '/') != null) continue;
        if (!std.mem.endsWith(u8, entry.basename, ".inc") and !std.mem.endsWith(u8, entry.basename, ".h")) continue;
        paths.append(owner.allocator, owner.dupe(entry.path)) catch @panic("native include paths");
    }
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    var digest = std.hash.Wyhash.init(0);
    for (paths.items) |path| {
        owner.dependOnFileContents(source.path(source.pathJoin(&.{ "native", path })));
        const bytes = dir.readFileAlloc(owner.graph.io, path, owner.allocator, .limited(16 * 1024 * 1024)) catch @panic("read native include");
        digest.update(path);
        digest.update("\x00");
        digest.update(bytes);
        digest.update("\x00");
    }
    return owner.allocator.dupe([]const u8, &.{
        "-fobjc-arc",
        // native/macos/automation_environment.h: process-environment overrides
        // reach the bridges only in automation builds (see `automationBuild`).
        owner.fmt("-DZENIT_AUTOMATION_ENVIRONMENT={d}", .{@intFromBool(automationBuild(source))}),
        owner.fmt("-DZENIT_MACOS_RENDER_REV=0x{x}ULL", .{digest.final()}),
        // An API newer than the target's deployment version must sit behind
        // @available: unguarded it is a hard error, not a launch-time crash on
        // the oldest supported macOS (see `macosMinVersion`).
        "-Werror=unguarded-availability",
        "-Werror=unguarded-availability-new",
    }) catch @panic("macOS native flags");
}

/// The oldest macOS the native bridges support, per architecture (Apple
/// silicon starts at 11). Consumers may pin a higher `os_version_min`, not a
/// lower one; `check-macos-availability` compiles every bridge at exactly this
/// version, because a native build targets the host's macOS and so cannot
/// catch an unguarded newer API.
pub fn macosMinVersion(arch: std.Target.Cpu.Arch) std.SemanticVersion {
    return if (arch == .aarch64) .{ .major = 11, .minor = 0, .patch = 0 } else .{ .major = 10, .minor = 15, .patch = 0 };
}

const macos_bridge_sources = [_][]const u8{
    "native/macos/window_bridge.m",
    "native/macos/screen_recording_bridge.m",
    "native/macos/metal_bridge.m",
    "native/macos/coretext_bridge.m",
    "native/macos/image_bridge.m",
};

/// Compile every macOS bridge at `macosMinVersion` for both architectures with
/// the consumer flags, so an API used without @available fails the build here
/// rather than on the oldest supported macOS. Objects only: nothing links.
fn addMacosAvailabilityCheck(b: *std.Build) *std.Build.Step {
    const step = b.step("check-macos-availability", "Compile the macOS bridges at the oldest supported macOS; fail on an API used without @available");
    if (b.graph.host.result.os.tag != .macos) return step;
    const empty_root = b.addWriteFiles().add("macos_availability.zig", "");
    for ([_]std.Target.Cpu.Arch{ .x86_64, .aarch64 }) |arch| {
        const target = b.resolveTargetQuery(.{ .cpu_arch = arch, .os_tag = .macos, .os_version_min = .{ .semver = macosMinVersion(arch) } });
        const module = b.createModule(.{ .root_source_file = empty_root, .target = target, .optimize = .Debug, .link_libc = true });
        // A pinned minimum is a cross target: Zig adds no SDK search paths of its own.
        const sdk = std.zig.system.darwin.getSdk(b.allocator, b.graph.io, &target.result) orelse @panic("check-macos-availability needs the macOS SDK (xcrun)");
        module.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System/Library/Frameworks" }) });
        module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr/include" }) });
        for (macos_bridge_sources) |src| module.addCSourceFile(.{ .file = b.path(src), .flags = macosNativeFlags(b, b) });
        const objects = b.addLibrary(.{ .name = b.fmt("macos-availability-{t}", .{arch}), .linkage = .static, .root_module = module });
        step.dependOn(&objects.step);
    }
    return step;
}
const macos_bundle = @import("src/system_sdk/bundle/macos_app.zig");

// Zig's x86 PE linker defaults to a 2 GiB process address space. Produce a
// separate installation image with LAA; never modify the compilation cache.
/// Pixel cases of the point layer and of the point_cloud example's material, as
/// one executable (or test) root for `target`'s GPU backend.
fn pointLayerProbeRoot(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode, gpu_backend: []const u8, gpu: *std.Build.Module, app: *std.Build.Module) *std.Build.Module {
    const cases = b.createModule(.{ .root_source_file = b.path("examples/point_cloud/globe_cases.zig"), .target = target, .optimize = optimize });
    cases.addImport("zenit_app", app);
    cases.addImport("globe_shader", demoGlobeShader(b, target, gpu_backend));
    const root = b.createModule(.{ .root_source_file = b.path("tools/point_layer_probe.zig"), .target = target, .optimize = optimize });
    root.addImport("gpu", gpu);
    root.addImport("zenit_app", app);
    root.addImport("globe_cases", cases);
    return root;
}

/// Native bridges and system libraries of an application executable on Windows.
fn addWindowsNativeLibs(b: *std.Build, exe: *std.Build.Step.Compile) void {
    exe.stack_size = windowsStackReserve(exe.stack_size);
    const mod = exe.root_module;
    for ([_][]const u8{ "recording_bridge", "file_dialog", "drop_bridge", "drag_data", "drag_source", "accessibility_bridge", "dwrite_bridge" }) |name|
        mod.addCSourceFile(.{ .file = b.path(b.fmt("native/windows/{s}.cpp", .{name})), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    mod.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    mod.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    mod.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    for ([_][]const u8{ "mfuuid", "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| mod.linkSystemLibrary(lib, .{});
    mod.link_libc = true;
    mod.link_libcpp = true;
}

/// The point_cloud example's material (also its GPU tests').
fn demoGlobeShader(b: *std.Build, target: std.Build.ResolvedTarget, gpu_backend: []const u8) *std.Build.Module {
    return pointShaderModule(b, b, .{
        .name = "globe",
        .metal = b.path("examples/point_cloud/shaders/globe.metal"),
        .hlsl = b.path("examples/point_cloud/shaders/globe.hlsl"),
        .target = target,
        .linux_backend = if (std.mem.eql(u8, gpu_backend, "opengl")) .opengl else .vulkan,
    });
}

fn installWindowsExecutable(b: *std.Build, exe: *std.Build.Step.Compile) *std.Build.Step {
    if (exe.root_module.resolved_target.?.result.cpu.arch != .x86)
        return &b.addInstallArtifact(exe, .{}).step;
    const symbols = b.addInstallArtifact(exe, .{
        .dest_dir = .disabled,
        .pdb_dir = if (exe.producesPdbFile()) .{ .override = .bin } else .disabled,
    });
    const tool = b.addExecutable(.{ .name = "zenit-windows-large-address", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/windows_large_address.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    }) });
    const run = b.addRunArtifact(tool);
    run.addFileArg(exe.getEmittedBin());
    const output = run.addOutputFileArg(exe.out_filename);
    const install = b.addInstallFileWithDir(output, .bin, exe.out_filename);
    install.step.dependOn(&symbols.step);
    return &install.step;
}

// ============================================================================
// Public build API for consumers
//
// A downstream project's build.zig can reach these via
// `const zenit = @import("zenit");` (Zig ≥ 0.15, dep declared in build.zig.zon):
//
//     const zenit_dep = b.dependency("zenit", .{ .target = target, .optimize = optimize });
//     zenit.attach(zenit_dep, exe);                       // modules + native bridges
//     const bundled = zenit.bundleApp(b, .{ ... });       // optional .app packaging
// ============================================================================

// Runtime-compiled shader strings live in nested C++ headers. Include their
// content in compile flags so changing an optical/procedural shader cannot
// leave a stale executable in the cross-compilation cache.
fn windowsD2DFlags(owner: *std.Build, source: *std.Build) []const []const u8 {
    var digest = std.hash.Wyhash.init(0);
    for ([_][]const u8{ "d2d_composite.h", "conic_effect.h", "glass_effect.h", "glass_shader.h" }) |name| {
        const path = source.pathJoin(&.{ source.root.sub_path, "native/windows", name });
        const bytes = source.root.root_dir.handle.readFileAlloc(owner.graph.io, path, owner.allocator, .limited(1024 * 1024)) catch @panic("read Windows effect header");
        digest.update(bytes);
    }
    return owner.allocator.dupe([]const u8, &.{ nativeAutomationFlag(source), "-O2", "-std=c++17", "-fno-exceptions", "-fno-rtti", owner.fmt("-DZENIT_D2D_CONTENT=0x{x}", .{digest.final()}) }) catch @panic("Windows effect flags");
}

/// A complete externally owned icon provider.
pub const IconProvider = struct {
    /// Full provider catalog, exported publicly as `ui.icons`.
    icons: *std.Build.Module,
    /// Provider-neutral semantic subset used by Zenit's own components.
    system_icons: *std.Build.Module,
};

pub const AttachOptions = struct {
    /// Optional external provider. This is the migration path for keeping a
    /// licensed icon catalog in a private package instead of the Zenit package.
    /// The provider's `icons` module must import `icon_ir`; its `system_icons`
    /// module must import `zenit_icons`. `attachWithOptions` wires both imports
    /// to Zenit's canonical module instances so `icon_ir.Asset` stays type-safe.
    icon_provider: ?IconProvider = null,
    /// Generated by generateTheme; one provider per dependency UI instance.
    theme_provider: ?*std.Build.Module = null,
};

/// Generate a standalone theme provider using the host tool. The returned
/// module shares canonical value types with this dependency's UI.
/// UI provider selection is a separate integration step; this helper does
/// not silently replace the active theme of an existing ui module.
pub fn generateTheme(
    b: *std.Build,
    dep: *std.Build.Dependency,
    input: std.Build.LazyPath,
    options: struct { target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode = .debug },
) *std.Build.Module {
    return generateThemeLayers(b, dep, &.{input}, .{ .target = options.target, .optimize = options.optimize });
}

/// Generate a theme provider from an ordered stack of theme JSON layers: the base first, then
/// overlays (`zenit-tokens generate BASE OVERLAY... --out`). Overlays add tokens and modes;
/// replacing a lower layer's token needs `{"$override": true, "$value": ...}` (see
/// docs/DESIGN_SYSTEM_TOKENS.md "应用主题分层"). One layer is the same as `generateTheme`.
///
///     const theme = zenit.generateThemeLayers(b, dep, &.{
///         zenit.defaultThemePath(dep),
///         b.path("src/ui/theme/app.tokens.json"),
///     }, .{ .target = target, .optimize = optimize });
pub fn generateThemeLayers(
    b: *std.Build,
    dep: *std.Build.Dependency,
    layers: []const std.Build.LazyPath,
    options: struct { target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode = .debug },
) *std.Build.Module {
    if (layers.len == 0) @panic("generateThemeLayers: at least one layer");
    const run = b.addRunArtifact(dep.artifact("zenit-tokens"));
    run.addArg("generate");
    for (layers) |layer| run.addFileArg(layer);
    run.addArg("--out");
    const output = run.addOutputFileArg("theme.gen.zig");
    const module = b.createModule(.{ .root_source_file = output, .target = options.target, .optimize = options.optimize });
    module.addImport("zenit_style_values", dep.module("zenit_style_values"));
    return module;
}

/// Zenit's default theme JSON inside the dependency package, the usual base layer for
/// `generateThemeLayers`.
pub fn defaultThemePath(dep: *std.Build.Dependency) std.Build.LazyPath {
    return dep.path("src/tokens/default.json");
}

/// One provider per UI module. Repeating the same choice is safe; conflicting
/// choices must use separate dependency/module graphs.
pub fn wireThemeProvider(ui_module: *std.Build.Module, provider: *std.Build.Module) void {
    if (ui_module.import_table.get("zenit_selected_theme")) |selected| {
        if (selected != provider) @panic("one UI module cannot use two theme providers");
        return;
    }
    provider.addImport("zenit_style_values", ui_module.import_table.get("zenit_style_values").?);
    ui_module.addImport("zenit_selected_theme", provider);
    ui_module.addImport("zenit_theme_provider", provider);
    if (ui_module.import_table.get("core")) |core| core.addImport("zenit_theme_provider", provider);
}

fn cloneModule(b: *std.Build, source: *std.Build.Module) *std.Build.Module {
    const result = b.createModule(.{ .root_source_file = source.root_source_file, .target = source.resolved_target, .optimize = source.optimize });
    var it = source.import_table.iterator();
    while (it.next()) |entry| result.addImport(entry.key_ptr.*, entry.value_ptr.*);
    return result;
}

const TextPackages = struct {
    primitives: *std.Build.Module,
    piece_tree: *std.Build.Module,
    facade: *std.Build.Module,

    fn init(b: *std.Build, i18n: *std.Build.Module, export_modules: bool) TextPackages {
        const options: PackageOptions = .{ .target = i18n.resolved_target, .optimize = i18n.optimize };
        const primitives = packageModule(b, export_modules, "text_primitives", b.path("src/text_core/text_primitives.zig"), options);
        const piece_tree = packageModule(b, export_modules, "zenit_piece_tree", b.path("src/text_core/piece_tree_pkg.zig"), options);
        if (export_modules) b.modules.put(b.allocator, "piece_tree", piece_tree) catch @panic("OOM");
        piece_tree.addImport("text_primitives", primitives);
        piece_tree.addImport("i18n", i18n);
        const facade = packageModule(b, export_modules, "text_core", b.path("src/text_core/text_core.zig"), options);
        facade.addImport("text_primitives", primitives);
        facade.addImport("zenit_piece_tree", piece_tree);
        return .{ .primitives = primitives, .piece_tree = piece_tree, .facade = facade };
    }
};

const PackageOptions = struct {
    target: ?std.Build.ResolvedTarget,
    optimize: ?std.builtin.OptimizeMode,
};

fn packageModule(b: *std.Build, exported: bool, name: []const u8, path: std.Build.LazyPath, options: PackageOptions) *std.Build.Module {
    const config: std.Build.Module.CreateOptions = .{
        .root_source_file = path,
        .target = options.target,
        .optimize = options.optimize,
    };
    return if (exported) b.addModule(name, config) else b.createModule(config);
}

fn copyImports(dest: *std.Build.Module, source: *std.Build.Module, names: []const []const u8) void {
    for (names) |name| {
        if (source.import_table.get(name)) |dependency| dest.addImport(name, dependency);
    }
}

/// Assemble layers around a single runtime so Node, Cx and Scope keep their type identity.
fn wireUiPackages(b: *std.Build, ui: *std.Build.Module, text: TextPackages, export_modules: bool) void {
    const options: PackageOptions = .{ .target = ui.resolved_target, .optimize = ui.optimize };
    const core = packageModule(b, export_modules, "core", b.path("src/ui/core.zig"), options);
    copyImports(core, ui, &.{
        "build_options",      "system_sdk",           "icon_ir",            "trace",                "platform",          "i18n", "text", "svg_safety", "svg",
        "zenit_style_values", "zenit_theme_provider", "zenit_yss_compiler", "zenit_token_resolver", "zenit_token_model",
    });
    core.addImport("text_primitives", text.primitives);

    const icons = packageModule(b, export_modules, "icons", b.path("src/ui/icons_pkg.zig"), options);
    copyImports(icons, ui, &.{ "icon_ir", "zenit_icons", "zenit_system_icons" });

    const ui_libs = packageModule(b, export_modules, "ui_libs", b.path("src/ui/components/mod.zig"), options);
    ui_libs.addImport("core", core);
    ui_libs.addImport("icons", icons);
    ui_libs.addImport("zenit_piece_tree", text.piece_tree);
    ui_libs.addImport("text_core", text.facade);
    ui_libs.addImport("text_primitives", text.primitives);
    // Components see only the semantic icon set; the full provider catalog is
    // for applications (`ui.icons`).
    copyImports(ui_libs, ui, &.{ "build_options", "icon_ir", "system_sdk", "trace", "zenit_system_icons" });

    const devtools = packageModule(b, export_modules, "devtools", b.path("src/ui/devtools.zig"), options);
    devtools.addImport("core", core);
    devtools.addImport("ui_libs", ui_libs);
    devtools.addImport("icons", icons);
    devtools.addImport("text_primitives", text.primitives);
    copyImports(devtools, ui, &.{ "build_options", "icon_ir", "system_sdk", "trace", "text", "zenit_system_icons" });
    ui.addImport("core", core);
    ui.addImport("ui_libs", ui_libs);
    ui.addImport("icons", icons);
    ui.addImport("devtools", devtools);
    ui.addImport("zenit_piece_tree", text.piece_tree);
}

fn cloneUi(b: *std.Build, source: *std.Build.Module) *std.Build.Module {
    const ui = cloneModule(b, source);
    const core = cloneModule(b, source.import_table.get("core").?);
    const ui_libs = cloneModule(b, source.import_table.get("ui_libs").?);
    const devtools = cloneModule(b, source.import_table.get("devtools").?);
    ui_libs.addImport("core", core);
    devtools.addImport("core", core);
    devtools.addImport("ui_libs", ui_libs);
    ui.addImport("core", core);
    ui.addImport("ui_libs", ui_libs);
    ui.addImport("devtools", devtools);
    return ui;
}

/// Zig discovers tests only in the root module. Assemble the same files in an
/// integration module so mixed core/widget contracts keep their existing filters.
fn wireUiIntegrationTests(b: *std.Build, root: *std.Build.Module, text: TextPackages) void {
    root.addImport("core", root);
    root.addImport("ui_libs", root);
    root.addImport("devtools", root);
    root.addImport("text_primitives", text.primitives);
    root.addImport("zenit_piece_tree", text.piece_tree);
    const icons = b.createModule(.{ .root_source_file = b.path("src/ui/icons_pkg.zig"), .target = root.resolved_target, .optimize = root.optimize });
    copyImports(icons, root, &.{ "icon_ir", "zenit_icons", "zenit_system_icons" });
    root.addImport("icons", icons);
}

/// Test runner for suites run in shards: Zig's default runner plus
/// `--zenit-shard=K/N` (tools/sharded_test_runner.zig).
fn shardedTestRunner(b: *std.Build) std.Build.Step.Compile.TestRunner {
    return .{ .path = b.path("tools/sharded_test_runner.zig"), .mode = .server };
}

/// The runs of one suite compiled once and executed as parallel shards.
const ShardedTestRuns = struct {
    runs: []const *std.Build.Step.Run,

    fn addTo(self: ShardedTestRuns, step: *std.Build.Step) void {
        for (self.runs) |run| step.dependOn(&run.step);
    }
};

/// Runs `tests` (built with `shardedTestRunner`) as `shards` processes; each
/// test runs in the shard its name hashes to. The shards partition the list,
/// so the suite runs every test exactly once, in declaration order within a
/// shard; only the wall time of the longest serial chain changes. A test keeps
/// its shard however the suite around it changes.
fn addShardedTestRuns(b: *std.Build, tests: *std.Build.Step.Compile, shards: u32) ShardedTestRuns {
    std.debug.assert(tests.test_runner != null);
    const runs = b.allocator.alloc(*std.Build.Step.Run, shards) catch @panic("OOM");
    for (runs, 0..) |*run, index| {
        run.* = b.addRunArtifact(tests);
        run.*.addArg(b.fmt("--zenit-shard={d}/{d}", .{ index, shards }));
        run.*.setName(b.fmt("run test {s} {d}/{d}", .{ tests.name, index + 1, shards }));
    }
    return .{ .runs = runs };
}

/// Test binaries built from shared sources with different build options, which
/// test-headless runs on purpose: each is its own configuration, so its tests
/// may also run in a default-configured binary. Key: the binary's name.
const headless_test_variants = [_]struct { name: []const u8, options: []const u8 }{
    .{ .name = "environment-formal", .options = "formal-environment" },
};

/// The configuration a test binary's tests run in: optimize mode, target, and
/// a declared option variant (headless_test_variants), if any.
fn headlessTestConfig(b: *std.Build, tests: *std.Build.Step.Compile) []const u8 {
    const target = tests.rootModuleTarget();
    const optimize = tests.root_module.optimize orelse .debug;
    for (headless_test_variants) |variant| {
        if (std.mem.eql(u8, tests.name, variant.name))
            return b.fmt("{t}-{t}-{t}+{s}", .{ optimize, target.cpu.arch, target.os.tag, variant.options });
    }
    return b.fmt("{t}-{t}-{t}", .{ optimize, target.cpu.arch, target.os.tag });
}

fn collectTestRuns(
    b: *std.Build,
    step: *std.Build.Step,
    visited: *std.AutoHashMapUnmanaged(*std.Build.Step, void),
    tests: *std.ArrayList(*std.Build.Step.Compile),
) void {
    if ((visited.getOrPut(b.allocator, step) catch @panic("OOM")).found_existing) return;
    if (step.cast(std.Build.Step.Run)) |run| if (run.producer) |producer| if (producer.kind == .@"test") {
        // A sharded suite has one run per shard but is one binary.
        if (std.mem.indexOfScalar(*std.Build.Step.Compile, tests.items, producer) == null)
            tests.append(b.allocator, producer) catch @panic("OOM");
    };
    for (step.dependencies.items) |dependency| collectTestRuns(b, dependency, visited, tests);
}

/// A step that fails if two test binaries `step` runs in one configuration
/// share a test (scripts/check_test_overlap.py): a suite runs each test once
/// per configuration. Call after `step`'s graph is complete. The check lists
/// each binary's tests through the build runner protocol without running them,
/// writes them all to a manifest, and is cached until a binary or the script
/// changes.
fn testOverlapGate(b: *std.Build, step: *std.Build.Step) TestOverlapGate {
    var visited: std.AutoHashMapUnmanaged(*std.Build.Step, void) = .empty;
    var tests: std.ArrayList(*std.Build.Step.Compile) = .empty;
    collectTestRuns(b, step, &visited, &tests);
    const check = b.addSystemCommand(&.{ "python3", "scripts/check_test_overlap.py" });
    check.setName(b.fmt("check {s} test overlap", .{step.name}));
    const manifest = check.addPrefixedOutputFileArg("--manifest=", "tests.tsv");
    check.addFileInput(b.path("scripts/check_test_overlap.py"));
    for (tests.items) |compile| {
        const source = if (compile.root_module.root_source_file) |root| root.getDisplayName() else "?";
        check.addPrefixedArtifactArg(b.fmt("{s}|{s}:{s}|{s}|", .{ headlessTestConfig(b, compile), compile.name, source, source }), compile);
    }
    check.expectExitCode(0);
    const contract = b.addSystemCommand(&.{ "python3", "scripts/test_check_test_overlap.py" });
    contract.setName("test check_test_overlap.py");
    contract.addFileInput(b.path("scripts/check_test_overlap.py"));
    contract.addFileInput(b.path("scripts/test_check_test_overlap.py"));
    contract.expectExitCode(0);
    check.step.dependOn(&contract.step);
    return .{ .step = &check.step, .manifest = manifest };
}

const TestOverlapGate = struct {
    step: *std.Build.Step,
    /// Every test the inspected binaries hold: config, source file, name, binary.
    manifest: std.Build.LazyPath,
};

const PreviewTestUi = struct {
    root: *std.Build.Module,
    facade: *std.Build.Module,
};

fn previewTestUi(b: *std.Build, source: *std.Build.Module, text: TextPackages) PreviewTestUi {
    const root = cloneModule(b, source);
    root.root_source_file = b.path("src/ui/preview_tests_root.zig");
    wireUiIntegrationTests(b, root, text);
    const facade = cloneModule(b, source);
    copyImports(facade, root, &.{ "core", "ui_libs", "devtools", "icons" });
    root.addImport("ui", facade);
    return .{ .root = root, .facade = facade };
}

/// Wire an externally owned icon provider into a `ui` module.
///
/// This is the low-level companion to `attachWithOptions` for consumers that
/// construct Zenit's module graph themselves. Pass the exact `icon_ir` module
/// instance already imported by `ui`; creating another instance makes
/// `icon_ir.Asset` a different Zig type at the provider boundary.
pub fn wireIconProvider(
    ui_module: *std.Build.Module,
    icon_ir_module: *std.Build.Module,
    provider: IconProvider,
) void {
    provider.icons.addImport("icon_ir", icon_ir_module);
    provider.system_icons.addImport("zenit_icons", provider.icons);
    ui_module.addImport("zenit_icons", provider.icons);
    ui_module.addImport("zenit_system_icons", provider.system_icons);
    if (ui_module.import_table.get("icons")) |icons| {
        icons.addImport("zenit_icons", provider.icons);
        icons.addImport("zenit_system_icons", provider.system_icons);
    }
    if (ui_module.import_table.get("ui_libs")) |libs| libs.addImport("zenit_system_icons", provider.system_icons);
    if (ui_module.import_table.get("devtools")) |devtools| devtools.addImport("zenit_system_icons", provider.system_icons);
}

/// Wire zenit into a consumer executable in one call: adds the `ui` and
/// `zenit_app` module imports, compiles the target's native bridges out of the
/// zenit package, and links the required native libraries. On macOS it also
/// selects synchronous unwind tables when the root module has no explicit
/// choice (see `useDarwinUnwindTables`).
pub fn attach(zenit_dep: *std.Build.Dependency, exe: *std.Build.Step.Compile) void {
    attachWithOptions(zenit_dep, exe, .{});
}

/// `attach`, with optional icon and theme providers. One Zenit
/// dependency instance has one `ui` module, so all executables sharing that
/// instance must use the same provider. Separate applications naturally have
/// separate build graphs and may choose independently.
pub fn attachWithOptions(
    zenit_dep: *std.Build.Dependency,
    exe: *std.Build.Step.Compile,
    options: AttachOptions,
) void {
    const ui_module = zenit_dep.module("ui");
    if (options.theme_provider) |provider| wireThemeProvider(ui_module, provider);
    if (options.icon_provider) |provider| {
        wireIconProvider(ui_module, zenit_dep.module("icon_ir"), provider);
    }

    exe.root_module.addImport("ui", ui_module);
    exe.root_module.addImport("zenit_app", zenit_dep.module("zenit_app"));
    addNativeLibs(zenit_dep, exe);
}

pub const PointShaderOptions = struct {
    /// Program name (a Zig identifier), also the import name apps usually pick.
    name: []const u8,
    /// Metal and HLSL source of the same material, without the prelude
    /// (`src/render/shaders/point_layer_prelude.metal` and its HLSL twin).
    metal: std.Build.LazyPath,
    hlsl: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    /// Linux compiles the HLSL at build time for the renderer it runs on: pass
    /// the `gpu-backend` given to the zenit dependency.
    linux_backend: enum { vulkan, opengl } = .vulkan,
    glslc: []const u8 = "glslc",
    spirv_val: []const u8 = "spirv-val",
    spirv_cross: []const u8 = "spirv-cross",
};

/// Shader program of a custom point layer material as an importable module:
/// `gpu_layer.Program.of(@import("my_shader"))`.
pub fn addPointShader(b: *std.Build, zenit_dep: *std.Build.Dependency, options: PointShaderOptions) *std.Build.Module {
    return pointShaderModule(b, zenit_dep.builder, options);
}

fn pointShaderModule(b: *std.Build, zenit: *std.Build, options: PointShaderOptions) *std.Build.Module {
    if (options.target.result.os.tag != .linux) {
        const files = b.addWriteFiles();
        const windows = options.target.result.os.tag == .windows;
        _ = files.addCopyFile(if (windows) options.hlsl else options.metal, "source.txt");
        return b.createModule(.{ .root_source_file = files.add("shader.zig", "pub const source = @embedFile(\"source.txt\");\n"), .target = options.target });
    }
    // The program is named after its file.
    const named = b.addWriteFiles().addCopyFile(options.hlsl, b.fmt("{s}.hlsl", .{options.name}));
    const vulkan = b.addSystemCommand(&.{"python3"});
    vulkan.addFileArg(zenit.path("scripts/compile_vulkan_ui_shaders.py"));
    vulkan.addArgs(&.{ "--glslc", options.glslc, "--spirv-val", options.spirv_val, "--material", "--prelude" });
    vulkan.addFileArg(zenit.path("src/gpu/d3d12/shaders/point_layer_prelude.hlsl"));
    vulkan.addArg("--out");
    var dir = vulkan.addOutputDirectoryArg(b.fmt("{s}-vulkan", .{options.name}));
    vulkan.addFileArg(named);
    if (options.linux_backend == .opengl) {
        const opengl = b.addSystemCommand(&.{"python3"});
        opengl.addFileArg(zenit.path("scripts/compile_opengl_ui_shaders.py"));
        opengl.addArgs(&.{ "--app", "--spirv-cross", options.spirv_cross, "--input" });
        opengl.addDirectoryArg(dir);
        opengl.addArg("--out");
        dir = opengl.addOutputDirectoryArg(b.fmt("{s}-opengl", .{options.name}));
    }
    return b.createModule(.{ .root_source_file = dir.path(b, "shaders.zig"), .target = options.target });
}

/// Just the native side of `attach` (bridges + frameworks), for consumers who
/// wire module imports themselves. Safe to call on any target.
pub fn addNativeLibs(zenit_dep: *std.Build.Dependency, exe: *std.Build.Step.Compile) void {
    if (exe.rootModuleTarget().os.tag == .windows) {
        // Consumer apps use the same renderer initialization as the examples.
        // Preserve a larger caller reserve while ensuring enough stack in Debug.
        exe.stack_size = windowsStackReserve(exe.stack_size);
        const automation_flag = nativeAutomationFlag(zenit_dep.builder);
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/window_bridge.c"), .flags = &.{automation_flag} });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/recording_bridge.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.linkSystemLibrary("mfuuid", .{});
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/file_dialog.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/drop_bridge.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/drag_data.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/drag_source.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/d3d11_probe.c"), .flags = &.{ automation_flag, "-O2" } });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(exe.step.owner, zenit_dep.builder) });
        exe.root_module.addCSourceFile(.{ .file = zenit_dep.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ automation_flag, "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        exe.root_module.linkSystemLibrary("user32", .{});
        exe.root_module.linkSystemLibrary("dwmapi", .{});
        exe.root_module.linkSystemLibrary("gdi32", .{});
        exe.root_module.linkSystemLibrary("imm32", .{});
        exe.root_module.linkSystemLibrary("dwrite", .{});
        exe.root_module.linkSystemLibrary("d3d11", .{});
        exe.root_module.linkSystemLibrary("d2d1", .{});
        exe.root_module.linkSystemLibrary("dxgi", .{});
        exe.root_module.linkSystemLibrary("dxguid", .{});
        exe.root_module.linkSystemLibrary("ole32", .{});
        exe.root_module.linkSystemLibrary("shell32", .{});
        exe.root_module.linkSystemLibrary("uuid", .{});
        exe.root_module.linkSystemLibrary("uiautomationcore", .{});
        exe.root_module.linkSystemLibrary("oleaut32", .{});
        exe.root_module.linkSystemLibrary("windowscodecs", .{});
        exe.root_module.link_libc = true;
        exe.root_module.link_libcpp = true;
        return;
    }
    if (exe.rootModuleTarget().os.tag == .linux) {
        const mod = exe.root_module;
        for ([_][]const u8{ "vendor/vulkan-headers/include", "vendor/wayland/include", "vendor/xkbcommon-headers/include", "vendor/wayland/protocols" }) |path| mod.addIncludePath(zenit_dep.path(path));
        for ([_][]const u8{ "native/linux/vulkan_device.c", "native/linux/opengl_device.c", "native/linux/wayland/window.c", "native/linux/font_discovery.c", "native/linux/text_layout.c", "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }) |path| mod.addCSourceFile(.{ .file = zenit_dep.path(path), .flags = &.{ linux_native_revision_flag, nativeAutomationFlag(zenit_dep.builder), "-std=c11", "-D_POSIX_C_SOURCE=200809L" } });
        mod.linkSystemLibrary("dl", .{});
        mod.linkSystemLibrary("fontconfig", .{});
        addFreeTypeLibs(mod);
        mod.link_libc = true;
        return;
    }
    if (exe.rootModuleTarget().os.tag != .macos) return;
    const target = exe.rootModuleTarget();
    const supported = macosMinVersion(target.cpu.arch);
    if (target.os.version_range.semver.min.order(supported) == .lt) {
        std.debug.panic("zenit supports macOS {f} and later on {t}; the target's minimum is {f}", .{ supported, target.cpu.arch, target.os.version_range.semver.min });
    }
    useDarwinUnwindTables(exe);
    for (macos_bridge_sources) |src| exe.root_module.addCSourceFile(.{
        .file = zenit_dep.path(src),
        .flags = macosNativeFlags(exe.step.owner, zenit_dep.builder),
    });
    const frameworks = [_][]const u8{
        "Cocoa",        "Metal",                  "QuartzCore", "IOSurface",
        "CoreVideo",    "UniformTypeIdentifiers", "Foundation", "CoreText",
        "CoreGraphics", "CoreFoundation",         "ImageIO",    "AVFoundation",
        "CoreMedia",
    };
    // UniformTypeIdentifiers arrived in macOS 11: below that it is linked weak
    // so the app still loads (its only use is behind @available).
    const uti_weak = target.os.version_range.semver.min.order(.{ .major = 11, .minor = 0, .patch = 0 }) == .lt;
    for (frameworks) |fw| exe.root_module.linkFramework(fw, .{ .weak = uti_weak and std.mem.eql(u8, fw, "UniformTypeIdentifiers") });
    exe.root_module.link_libc = true;
}

/// Stable install location for the Bun/TypeScript automation client. The
/// dependency itself normally lives under Zig's opaque package cache, so
/// downstream scripts should import the installed copy instead of guessing
/// the cache path.
pub const harness_client_install_path = "share/zenit/harness/client.ts";

/// Install Zenit's typed Harness client below the consumer's install prefix
/// and attach it to the ordinary `zig build` install step.
///
/// A downstream `e2e/*.ts` file can then import:
///
///     import { health } from "../zig-out/share/zenit/harness/client.ts";
///
/// This only installs developer tooling; Harness RPC still has to be enabled
/// for the Zenit dependency with `.@"test-mode" = true`.
pub fn installHarnessClient(b: *std.Build, zenit_dep: *std.Build.Dependency) void {
    const install = b.addInstallFile(
        zenit_dep.path("e2e/client.ts"),
        harness_client_install_path,
    );
    b.getInstallStep().dependOn(&install.step);
}

/// Stable install location for Zenit's scenario UI automation toolkit (bun scripts + schema).
/// All .ts relative import, install same dir ready to use.
pub const scenario_tooling_install_dir = "share/zenit/scenario";

/// Install Zenit scenario automation toolkit to consumer zig-out/share/zenit/scenario/, enable
/// downstream `bun zig-out/share/zenit/scenario/scenario_runner.ts <scenario.yaml>`.
/// Like installHarnessClient: dev tools only; harness RPC still needs `.@"test-mode" = true`.
pub fn installScenarioTooling(b: *std.Build, zenit_dep: *std.Build.Dependency) void {
    const files = [_][]const u8{
        "client.ts",
        "png.ts",
        "design_diff.ts",
        "golden_compare.ts",
        "mock.ts",
        "pencil_export.ts",
        "scenario_runner.ts",
        "controller.ts",
        "watcher.ts",
        "scenario.schema.json",
        "report.schema.json",
    };
    for (files) |f| {
        const install = b.addInstallFile(
            zenit_dep.path(b.fmt("e2e/{s}", .{f})),
            b.fmt("share/zenit/scenario/{s}", .{f}),
        );
        b.getInstallStep().dependOn(&install.step);
    }
}

/// Package a consumer executable as a macOS `.app` bundle. Re-exported from
/// zenit's internal bundling module so `zenit.bundleApp(b, .{...})` works from
/// a consumer build.zig. See `BundleSpec` for options (icon, signing, etc.).
pub const bundleApp = macos_bundle.bundleApp;
pub const BundleSpec = macos_bundle.BundleSpec;
pub const BundleResult = macos_bundle.BundleResult;
pub const notarizeBundle = macos_bundle.notarizeBundle;
pub const NotarizeSpec = macos_bundle.NotarizeSpec;
/// Signing policy type. Consumer picks ad_hoc vs developer_id by condition (e.g.
/// -Drelease-sign present) needs explicit type name for function return.
pub const Signing = macos_bundle.Signing;
pub const DeveloperIdSigning = macos_bundle.DeveloperIdSigning;
pub const NotaryAuth = macos_bundle.NotaryAuth;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // Linux bootstrap is an independent graph: it must not pull in Cocoa,
    // Metal shaders, Windows SDK, FreeType or the UI until those are ported.
    const linux_arch = b.option(std.Target.Cpu.Arch, "linux-arch", "Linux Vulkan probe target: aarch64 (default) or x86_64") orelse .aarch64;
    if (linux_arch != .aarch64 and linux_arch != .x86_64) @panic("linux-arch must be aarch64 or x86_64");
    const linux_target = b.resolveTargetQuery(.{ .cpu_arch = linux_arch, .os_tag = .linux, .abi = .gnu });
    const glslc = b.option([]const u8, "glslc", "Host GLSL-to-SPIR-V compiler") orelse "glslc";
    const probe_vertex_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.0", "-Werror" });
    probe_vertex_compile.addFileArg(b.path("src/gpu/vulkan/shaders/probe.vert"));
    probe_vertex_compile.addArg("-o");
    const probe_vertex = probe_vertex_compile.addOutputFileArg("probe.vert.spv");
    const probe_fragment_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.0", "-Werror" });
    probe_fragment_compile.addFileArg(b.path("src/gpu/vulkan/shaders/probe.frag"));
    probe_fragment_compile.addArg("-o");
    const probe_fragment = probe_fragment_compile.addOutputFileArg("probe.frag.spv");
    const resource_fragment_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.1", "-Werror" });
    resource_fragment_compile.addFileArg(b.path("src/gpu/vulkan/shaders/resource.frag"));
    resource_fragment_compile.addArg("-o");
    const resource_fragment = resource_fragment_compile.addOutputFileArg("resource.frag.spv");
    const resource_indices_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.1", "-Werror", "-O" });
    resource_indices_compile.addFileArg(b.path("src/gpu/vulkan/shaders/resource_indices.vert"));
    resource_indices_compile.addArg("-o");
    const resource_indices = resource_indices_compile.addOutputFileArg("resource_indices.vert.spv");
    const resource_values_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.1", "-Werror" });
    resource_values_compile.addFileArg(b.path("src/gpu/vulkan/shaders/resource_values.frag"));
    resource_values_compile.addArg("-o");
    const resource_values = resource_values_compile.addOutputFileArg("resource_values.frag.spv");
    const blend_fragment_compile = b.addSystemCommand(&.{ glslc, "--target-env=vulkan1.1", "-Werror" });
    blend_fragment_compile.addFileArg(b.path("src/gpu/vulkan/shaders/blend_probe.frag"));
    blend_fragment_compile.addArg("-o");
    const blend_fragment = blend_fragment_compile.addOutputFileArg("blend_probe.frag.spv");
    const ui_shader_compile = b.addSystemCommand(&.{"python3"});
    ui_shader_compile.addFileArg(b.path("scripts/compile_vulkan_ui_shaders.py"));
    ui_shader_compile.addArgs(&.{ "--glslc", glslc, "--spirv-val", b.option([]const u8, "spirv-val", "Host SPIR-V validator") orelse "spirv-val", "--prelude" });
    ui_shader_compile.addFileArg(b.path("src/gpu/d3d12/shaders/point_layer_prelude.hlsl"));
    ui_shader_compile.addArg("--out");
    const ui_shader_dir = ui_shader_compile.addOutputDirectoryArg("vulkan-ui-shaders");
    for ([_][]const u8{ "blur", "composite", "path", "image", "damage_clear", "icon", "text", "sdf_primitives", "glass", "point_layer" }) |program| {
        ui_shader_compile.addFileArg(b.path(b.fmt("src/gpu/d3d12/shaders/{s}.hlsl", .{program})));
    }
    b.step("linux-vulkan-shaders", "Compile and validate all UI shader entries for Vulkan")
        .dependOn(&b.addInstallDirectory(.{ .source_dir = ui_shader_dir, .install_dir = .prefix, .install_subdir = "share/zenit/vulkan-shaders" }).step);
    const ui_shaders_module = b.createModule(.{ .root_source_file = ui_shader_dir.path(b, "shaders.zig"), .target = linux_target, .optimize = optimize });
    const vulkan_device = b.createModule(.{ .root_source_file = b.path("src/gpu/gpu.zig"), .target = linux_target, .optimize = optimize });
    vulkan_device.addImport("vulkan_ui_shaders", ui_shaders_module);
    // Compile the probes with the selected renderer backend too: shared GPU
    // descriptors and backend contract must resolve to the actual Vulkan types.
    const native_descriptor_opts = b.addOptions();
    native_descriptor_opts.addOption([]const u8, "gpu_backend", "vulkan");
    vulkan_device.addOptions("build_options", native_descriptor_opts);
    const vulkan_probe_root = b.createModule(.{ .root_source_file = b.path("tools/linux_vulkan_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    vulkan_probe_root.addImport("vulkan_device", vulkan_device);
    vulkan_probe_root.addAnonymousImport("probe_vertex", .{ .root_source_file = probe_vertex });
    vulkan_probe_root.addAnonymousImport("probe_fragment", .{ .root_source_file = probe_fragment });
    vulkan_probe_root.addIncludePath(b.path("vendor/vulkan-headers/include"));
    vulkan_probe_root.addCSourceFile(.{ .file = b.path("native/linux/vulkan_device.c"), .flags = &.{ linux_native_revision_flag, "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    vulkan_probe_root.linkSystemLibrary("dl", .{});
    const vulkan_probe = b.addExecutable(.{ .name = "zenit-linux-vulkan-probe", .root_module = vulkan_probe_root });
    b.step("linux-vulkan-probe", "Build Linux Vulkan graphics/readback probe (run on target)")
        .dependOn(&b.addInstallArtifact(vulkan_probe, .{}).step);
    const pipeline_probe_root = b.createModule(.{ .root_source_file = b.path("tools/linux_vulkan_pipeline_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    pipeline_probe_root.addImport("vulkan_device", vulkan_device);
    pipeline_probe_root.addAnonymousImport("resource_indices", .{ .root_source_file = resource_indices });
    pipeline_probe_root.addAnonymousImport("resource_values", .{ .root_source_file = resource_values });
    pipeline_probe_root.addAnonymousImport("resource_fragment", .{ .root_source_file = resource_fragment });
    pipeline_probe_root.addAnonymousImport("probe_vertex", .{ .root_source_file = probe_vertex });
    pipeline_probe_root.addAnonymousImport("probe_fragment", .{ .root_source_file = probe_fragment });
    pipeline_probe_root.addImport("vulkan_ui_shaders", ui_shaders_module);
    pipeline_probe_root.addAnonymousImport("blend_fragment", .{ .root_source_file = blend_fragment });
    pipeline_probe_root.addIncludePath(b.path("vendor/vulkan-headers/include"));
    pipeline_probe_root.addCSourceFile(.{ .file = b.path("native/linux/vulkan_device.c"), .flags = &.{ linux_native_revision_flag, "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    pipeline_probe_root.linkSystemLibrary("dl", .{});
    const pipeline_probe = b.addExecutable(.{ .name = "zenit-linux-vulkan-pipeline-probe", .root_module = pipeline_probe_root });
    b.step("linux-vulkan-pipeline-probe", "Build live Vulkan UI pipeline validation")
        .dependOn(&b.addInstallArtifact(pipeline_probe, .{}).step);
    const renderer_resource_probe_root = b.createModule(.{ .root_source_file = b.path("tools/linux_vulkan_renderer_resources_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    renderer_resource_probe_root.addImport("vulkan_device", vulkan_device);
    renderer_resource_probe_root.addIncludePath(b.path("vendor/vulkan-headers/include"));
    renderer_resource_probe_root.addCSourceFile(.{ .file = b.path("native/linux/vulkan_device.c"), .flags = &.{ linux_native_revision_flag, "-std=c11", "-Wall", "-Wextra", "-Werror" } });
    renderer_resource_probe_root.linkSystemLibrary("dl", .{});
    const linux_image_renderer = b.createModule(.{ .root_source_file = b.path("src/render/image_renderer.zig"), .target = linux_target, .optimize = optimize });
    linux_image_renderer.addImport("gpu", vulkan_device);
    renderer_resource_probe_root.addImport("image_renderer", linux_image_renderer);
    const renderer_resource_probe = b.addExecutable(.{ .name = "zenit-linux-vulkan-renderer-resources-probe", .root_module = renderer_resource_probe_root });
    b.step("linux-vulkan-renderer-resources-probe", "Validate renderer-owned Vulkan resource adapters on target")
        .dependOn(&b.addInstallArtifact(renderer_resource_probe, .{}).step);
    const opengl_probe_gpu = b.createModule(.{ .root_source_file = b.path("src/gpu/gpu.zig"), .target = linux_target, .optimize = optimize });
    const opengl_probe_options = b.addOptions();
    opengl_probe_options.addOption([]const u8, "gpu_backend", "opengl");
    opengl_probe_gpu.addOptions("build_options", opengl_probe_options);
    const opengl_resources_root = b.createModule(.{ .root_source_file = b.path("tools/linux_vulkan_renderer_resources_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    opengl_resources_root.addImport("vulkan_device", opengl_probe_gpu);
    // The alias keeps one contract suite for both production drivers.
    const opengl_image_renderer = b.createModule(.{ .root_source_file = b.path("src/render/image_renderer.zig"), .target = linux_target, .optimize = optimize });
    opengl_image_renderer.addImport("gpu", opengl_probe_gpu);
    opengl_resources_root.addImport("image_renderer", opengl_image_renderer);
    opengl_resources_root.addImport("linux_wayland", b.createModule(.{ .root_source_file = b.path("src/platform/linux/wayland/window.zig"), .target = linux_target, .optimize = optimize }));
    opengl_resources_root.addIncludePath(b.path("vendor/vulkan-headers/include"));
    opengl_resources_root.addIncludePath(b.path("vendor/wayland/include"));
    opengl_resources_root.addIncludePath(b.path("vendor/wayland/protocols"));
    opengl_resources_root.addIncludePath(b.path("vendor/xkbcommon-headers/include"));
    opengl_resources_root.addCSourceFiles(.{ .files = &.{ "native/linux/vulkan_device.c", "native/linux/opengl_device.c", "native/linux/wayland/window.c", "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-Wall", "-Wextra", "-Werror" } });
    opengl_resources_root.linkSystemLibrary("dl", .{});
    const opengl_resources_probe = b.addExecutable(.{ .name = "zenit-linux-opengl-renderer-resources-probe", .root_module = opengl_resources_root });
    b.step("linux-opengl-renderer-resources-probe", "Validate renderer-owned OpenGL resources and commands on hardware")
        .dependOn(&b.addInstallArtifact(opengl_resources_probe, .{}).step);
    const linux_probe_platform = b.createModule(.{ .root_source_file = b.path("src/platform.zig"), .target = linux_target, .optimize = optimize });
    const wayland_probe_root = b.createModule(.{ .root_source_file = b.path("tools/linux_wayland_vulkan_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    wayland_probe_root.addImport("vulkan_device", vulkan_device);
    wayland_probe_root.addImport("linux_platform", linux_probe_platform);
    wayland_probe_root.addAnonymousImport("probe_vertex", .{ .root_source_file = probe_vertex });
    wayland_probe_root.addAnonymousImport("probe_fragment", .{ .root_source_file = probe_fragment });
    wayland_probe_root.addIncludePath(b.path("vendor/vulkan-headers/include"));
    wayland_probe_root.addIncludePath(b.path("vendor/wayland/include"));
    wayland_probe_root.addIncludePath(b.path("vendor/xkbcommon-headers/include"));
    wayland_probe_root.addIncludePath(b.path("vendor/wayland/protocols"));
    wayland_probe_root.addCSourceFiles(.{ .files = &.{ "native/linux/vulkan_device.c", "native/linux/wayland/window.c" }, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-Wall", "-Wextra", "-Werror" } });
    // Generated protocol metadata is compiled as generated; no handwritten edits.
    wayland_probe_root.addCSourceFiles(.{ .files = &.{ "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{"-std=c11"} });
    wayland_probe_root.linkSystemLibrary("dl", .{});
    const wayland_probe = b.addExecutable(.{ .name = "zenit-linux-wayland-vulkan-probe", .root_module = wayland_probe_root });
    b.step("linux-wayland-vulkan-probe", "Build Linux Wayland/Vulkan presentation probe (run in desktop session)")
        .dependOn(&b.addInstallArtifact(wayland_probe, .{}).step);

    const clipboard_transport_root = b.createModule(.{ .root_source_file = b.path("tools/linux_wayland_clipboard_transport_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    clipboard_transport_root.addIncludePath(b.path("vendor/wayland/include"));
    clipboard_transport_root.addIncludePath(b.path("vendor/wayland/protocols"));
    clipboard_transport_root.addIncludePath(b.path("vendor/xkbcommon-headers/include"));
    clipboard_transport_root.addCSourceFiles(.{ .files = &.{"tools/linux_wayland_clipboard_transport_probe.c"}, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-UNDEBUG", "-Wall", "-Wextra", "-Werror" } });
    clipboard_transport_root.addCSourceFiles(.{ .files = &.{ "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{"-std=c11"} });
    clipboard_transport_root.linkSystemLibrary("dl", .{});
    const clipboard_transport = b.addExecutable(.{ .name = "zenit-linux-wayland-clipboard-transport-probe", .root_module = clipboard_transport_root });
    b.step("linux-wayland-clipboard-transport-probe", "Build native clipboard pipe, ownership and failure contracts")
        .dependOn(&b.addInstallArtifact(clipboard_transport, .{}).step);
    const ime_protocol_root = b.createModule(.{ .root_source_file = b.path("tools/linux_wayland_ime_protocol_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    ime_protocol_root.addImport("wayland_window", b.createModule(.{ .root_source_file = b.path("src/platform/linux/wayland/window.zig"), .target = linux_target, .optimize = optimize }));
    ime_protocol_root.addIncludePath(b.path("vendor/wayland/include"));
    ime_protocol_root.addIncludePath(b.path("vendor/wayland/protocols"));
    ime_protocol_root.addIncludePath(b.path("vendor/xkbcommon-headers/include"));
    ime_protocol_root.addCSourceFiles(.{ .files = &.{"tools/linux_wayland_ime_protocol_probe.c"}, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-UNDEBUG", "-Wall", "-Wextra", "-Werror" } });
    ime_protocol_root.addCSourceFiles(.{ .files = &.{ "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{"-std=c11"} });
    ime_protocol_root.linkSystemLibrary("dl", .{});
    const ime_protocol = b.addExecutable(.{ .name = "zenit-linux-wayland-ime-protocol-probe", .root_module = ime_protocol_root });
    b.step("linux-wayland-ime-protocol-probe", "Build native text-input-v3 batching and lifecycle contracts")
        .dependOn(&b.addInstallArtifact(ime_protocol, .{}).step);
    const scroll_protocol_root = b.createModule(.{ .root_source_file = b.path("tools/linux_wayland_scroll_probe.zig"), .target = linux_target, .optimize = optimize, .link_libc = true });
    scroll_protocol_root.addImport("wayland_window", b.createModule(.{ .root_source_file = b.path("src/platform/linux/wayland/window.zig"), .target = linux_target, .optimize = optimize }));
    scroll_protocol_root.addIncludePath(b.path("vendor/wayland/include"));
    scroll_protocol_root.addIncludePath(b.path("vendor/wayland/protocols"));
    scroll_protocol_root.addIncludePath(b.path("vendor/xkbcommon-headers/include"));
    scroll_protocol_root.addCSourceFiles(.{ .files = &.{"tools/linux_wayland_scroll_probe.c"}, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-UNDEBUG", "-Wall", "-Wextra", "-Werror" } });
    scroll_protocol_root.addCSourceFiles(.{ .files = &.{ "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{"-std=c11"} });
    scroll_protocol_root.linkSystemLibrary("dl", .{});
    const scroll_protocol = b.addExecutable(.{ .name = "zenit-linux-wayland-scroll-probe", .root_module = scroll_protocol_root });
    b.step("linux-wayland-scroll-probe", "Build Wayland scroll direction, frame and device contracts")
        .dependOn(&b.addInstallArtifact(scroll_protocol, .{}).step);
    if (b.graph.host.result.os.tag == .linux and b.graph.host.result.cpu.arch == linux_arch) {
        const run_vulkan_probe = b.addRunArtifact(vulkan_probe);
        run_vulkan_probe.addPassthruArgs();
        b.step("run-linux-vulkan-probe", "Run live Vulkan probe; software devices require --allow-software")
            .dependOn(&run_vulkan_probe.step);
        const run_wayland_probe = b.addRunArtifact(wayland_probe);
        run_wayland_probe.addPassthruArgs();
        b.step("run-linux-wayland-vulkan-probe", "Run Wayland/Vulkan probe in a desktop session")
            .dependOn(&run_wayland_probe.step);
    }

    const yix_compiler_module = b.createModule(.{ .root_source_file = b.path("src/yix/compiler.zig"), .target = b.graph.host });

    const yix_exe = b.addExecutable(.{ .name = "yix", .root_module = b.createModule(.{ .root_source_file = b.path("tools/yix.zig"), .target = b.graph.host }) });
    yix_exe.root_module.addImport("yix_compiler", yix_compiler_module);
    b.installArtifact(yix_exe);
    // The launcher supervises rebuilds itself; no app or nested build runs until
    // this host mapper has finished compiling. Python is the only runtime dependency.
    const preview = b.addSystemCommand(&.{if (b.graph.host.result.os.tag == .windows) "python" else "python3"});
    preview.addFileArg(b.path("tools/preview.py"));
    preview.addArgs(&.{ "--zig", b.graph.zig_exe, "--mapper" });
    preview.addArtifactArg(yix_exe);
    preview.setCwd(b.path("."));
    preview.addPassthruArgs();
    preview.has_side_effects = true;
    b.step("preview", "Watch, rebuild and restart a native example with preserved state").dependOn(&preview.step);
    const yix_run = b.addRunArtifact(yix_exe);
    yix_run.addPassthruArgs();
    const yix_step = b.step("yix", "Compile one .yix / .yss file: zig build yix -- INPUT OUTPUT.zig");
    yix_step.dependOn(&yix_run.step);
    // Each .yix / .yss paired with generated sibling `_<name>.zig` (card.yix -> _card.yix.zig)
    // in repo; hand-written imports directly; ui relative import, downstream build
    // doesn't need Yix compiler, ZLS / GitHub / any editor reads directly.
    // gen-yix regenerate; check-yix diff only, stale or hand-changed fail (join test-headless).
    // tests/yix_runtime: runtime-only Yix fixtures for tests/yix/runtime_tests.zig. Unlike tests/yix
    // they are not LP3 equivalence inputs (scripts/gen_template_manifest.py BASES), whose new
    // components need a reviewed golden regeneration.
    const yix_source_roots = [_][]const u8{ "src/ui", "examples", "tests/yix", "tests/yix_runtime" };
    // Explicit gen-yix / check-yix: always run
    const gen_yix_run = b.addRunArtifact(yix_exe);
    gen_yix_run.setCwd(b.path("."));
    gen_yix_run.addArg("gen");
    gen_yix_run.addArgs(&yix_source_roots);
    gen_yix_run.has_side_effects = true;
    b.step("gen-yix", "Regenerate the checked-in _<name>.yix.zig / _<name>.yss.zig next to each .yix / .yss").dependOn(&gen_yix_run.step);
    const check_yix_run = b.addRunArtifact(yix_exe);
    check_yix_run.setCwd(b.path("."));
    check_yix_run.addArg("check");
    check_yix_run.addArgs(&yix_source_roots);
    check_yix_run.has_side_effects = true;
    b.step("check-yix", "Fail when a checked-in _<name>.yix.zig / _<name>.yss.zig is stale or hand-edited").dependOn(&check_yix_run.step);
    // Pre-build sibling handling: write = regenerate if stale (write only changed, atomic),
    // check = fail if stale (CI), off = ignore. Default: dep build off (don't write to package),
    // CI check, local write. All .yix/.yss registered input; `--watch` changed trigger.
    const YixGen = enum { write, check, off };
    const yix_gen_default: YixGen = if (b.pkg_hash.len != 0) .off else if (b.graph.environ_map.get("CI") != null) .check else .write;
    const yix_gen = b.option(YixGen, "yix-gen", "Before compiling: write (regenerate stale _x.yix.zig twins), check (fail if stale; CI default) or off") orelse yix_gen_default;
    // Pre-compile cacheable: input all .yix/.yss + siblings, output marker. No change -> skip;
    // `--watch` per input. Sibling is input, write mode hand-changed restored (else cache hit =
    // cached
    // hand-edit); true regenerate reruns, next contents same skip file, stabilize. Mid-run new .yix
    // not in input, need zig build rerun.
    var twins: YixTwins = .{ .b = b, .step = switch (yix_gen) {
        .off => null,
        inline else => |mode| blk: {
            const run = b.addRunArtifact(yix_exe);
            run.setName(if (mode == .write) "yix gen (before compile)" else "yix check (before compile)");
            run.setCwd(b.path("."));
            run.addArg(if (mode == .write) "gen" else "check");
            run.addArg("--stamp");
            _ = run.addOutputFileArg("yix.stamp");
            run.addArgs(&yix_source_roots);
            for (yix_source_roots) |root| addYixInputs(b, run, root);
            break :blk &run.step;
        },
    } };

    const story_selection = b.option([]const u8, "stories", "Compile only these Storybook keys (comma-separated, e.g. button,card); default: all");
    const storybook_options = b.addOptions();
    storybook_options.addOption(?[]const u8, "stories", story_selection);

    const story_filter_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("examples/storybook/story_filter.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const test_story_filter = b.step("test-storybook-filter", "Verify Storybook preview key selection and validation");
    test_story_filter.dependOn(&b.addRunArtifact(story_filter_tests).step);

    // E2E test harness flags
    const test_mode = b.option(bool, "test-mode", "Enable e2e test harness (file RPC server)") orelse false;
    const dev_preview = b.option(bool, "dev-preview", "Enable independent live preview control and snapshots") orelse false;
    const e2e_port = b.option(u16, "e2e-port", "E2E server port (used in default RPC dir name)") orelse 19816;
    // Read back through `automationBuild`, which also serves bridge helpers
    // called with a dependency's builder.
    _ = b.option(bool, "automation-env", "Accept process-environment overrides (diagnostic switches, e2e RPC paths) in Zig and native code (default: -Dtest-mode, -Ddev-preview or Debug)");

    // GPU backend choice (C1). `metal` production; `null` no-device deterministic reference
    // implementation, prove `gpu.Backend.*` abstraction—only second impl compiles proves
    // signature backend-neutral not Metal-baked. Compile-time choice, no runtime branch.
    const gpu_backend = b.option(
        []const u8,
        "gpu-backend",
        "GPU backend: metal, null (reference), d3d12 or d3d11 (Windows), vulkan (Linux), opengl (Linux compatibility)",
    ) orelse if (target.result.os.tag == .linux) "vulkan" else "metal";
    if (!std.mem.eql(u8, gpu_backend, "metal") and !std.mem.eql(u8, gpu_backend, "null") and !std.mem.eql(u8, gpu_backend, "d3d12") and !std.mem.eql(u8, gpu_backend, "d3d11") and !std.mem.eql(u8, gpu_backend, "vulkan") and !std.mem.eql(u8, gpu_backend, "opengl")) {
        std.debug.print("invalid -Dgpu-backend={s} (expected 'metal', 'null', 'd3d12', 'd3d11', 'vulkan' or 'opengl')\n", .{gpu_backend});
        std.process.exit(1);
    }

    const build_opts = b.addOptions();
    build_opts.addOption(bool, "test_mode", test_mode);
    build_opts.addOption(bool, "dev_preview", dev_preview);
    build_opts.addOption(bool, "lp3b_template", b.option(bool, "lp3b-template", "Measure the comptime template release candidate") orelse false);
    build_opts.addOption(bool, "engine_diagnostics", b.option(bool, "engine-diagnostics", "Enable opt-in per-frame GPU engine diagnostics in development builds") orelse test_mode or optimize == .debug);
    build_opts.addOption(u16, "e2e_port", e2e_port);
    // Test knob: a small inline text line table sends every text test through the spilled
    // (heap) line table as well. 0 = 1024.
    build_opts.addOption(u16, "text_inline_lines", b.option(u16, "text-inline-lines", "Test knob: lines a TextLayout holds inline (0 = default 1024)") orelse 0);
    build_opts.addOption([]const u8, "gpu_backend", gpu_backend);
    const build_options_module = build_opts.createModule();

    // Modules (all 9 of zenit framework + icon_ir single file)

    const text_module = b.createModule(.{
        .root_source_file = b.path("src/text/text.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (target.result.os.tag != .macos and target.result.os.tag != .windows) {
        addFreeTypeLibs(text_module);
    }

    if (target.result.os.tag == .linux) {
        const font_root = b.createModule(.{ .root_source_file = b.path("tools/linux_font_smoke.zig"), .target = target, .optimize = optimize, .link_libc = true });
        font_root.addImport("text", text_module);
        const font_smoke = b.addExecutable(.{ .name = "zenit-linux-font-smoke", .root_module = font_root });
        addCoreTextBridge(b, font_smoke);
        b.step("linux-font-smoke", "Build Linux system-font discovery and scaling gate").dependOn(&b.addInstallArtifact(font_smoke, .{}).step);
    }

    const platform_module = b.createModule(.{
        .root_source_file = b.path("src/platform.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Cross-compile a real native Win32 window from any development host.
    // It paints only the bridge's diagnostic GDI frame, not the Zenit renderer.
    const default_windows_arch: std.Target.Cpu.Arch = if (b.graph.host.result.os.tag == .windows and b.graph.host.result.cpu.arch == .x86_64) .x86_64 else .aarch64;
    const windows_arch = b.option(std.Target.Cpu.Arch, "windows-arch", "Windows target: x86, x86_64 or aarch64 (native on Windows, otherwise aarch64)") orelse default_windows_arch;
    if (windows_arch != .aarch64 and windows_arch != .x86_64 and windows_arch != .x86) @panic("windows-arch must be aarch64, x86_64 or x86");
    // Keep the historical build-step names for existing VM automation.
    const windows_arm64 = b.resolveTargetQuery(.{
        .cpu_arch = windows_arch,
        .os_tag = .windows,
        .abi = .gnu,
    });
    const export_windows_modules = target.result.os.tag == .windows and
        target.result.cpu.arch == windows_arch and target.result.abi == .gnu;
    const windows_smoke_platform = b.createModule(.{
        .root_source_file = b.path("src/platform.zig"),
        .target = windows_arm64,
        .optimize = optimize,
    });
    const windows_smoke_root = b.createModule(.{
        .root_source_file = b.path("tools/windows_smoke.zig"),
        .target = windows_arm64,
        .optimize = optimize,
    });
    const windows_smoke_sdk = b.createModule(.{
        .root_source_file = b.path("src/system_sdk/system_sdk.zig"),
        .target = windows_arm64,
        .optimize = optimize,
    });
    windows_smoke_sdk.addImport("platform", windows_smoke_platform);
    windows_smoke_root.addImport("platform", windows_smoke_platform);
    windows_smoke_root.addImport("system_sdk", windows_smoke_sdk);
    const windows_recording_contract = b.addExecutable(.{ .name = "zenit-windows-recording-contract", .root_module = b.createModule(.{ .target = windows_arm64, .optimize = optimize }) });
    windows_recording_contract.root_module.addCSourceFiles(.{ .files = &.{ "native/windows/recording_bridge.cpp", "native/windows/recording_tests.cpp" }, .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti", "-DZENIT_RECORDING_CONTRACT_DELAY=1" } });
    windows_recording_contract.root_module.linkSystemLibrary("mfuuid", .{});
    windows_recording_contract.root_module.linkSystemLibrary("ole32", .{});
    windows_recording_contract.root_module.link_libc = true;
    windows_recording_contract.root_module.link_libcpp = true;
    b.step("windows-arm64-recording-contract", "Cross-compile the Windows Media Foundation recorder contract")
        .dependOn(&b.addInstallArtifact(windows_recording_contract, .{}).step);

    const windows_smoke = b.addExecutable(.{ .name = "zenit-windows-smoke", .root_module = windows_smoke_root });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{"-DZENIT_GDI_PROBE=1"} });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.linkSystemLibrary("mfuuid", .{});
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_smoke.root_module.linkSystemLibrary("user32", .{});
    windows_smoke.root_module.linkSystemLibrary("dwmapi", .{});
    windows_smoke.root_module.linkSystemLibrary("gdi32", .{});
    windows_smoke.root_module.linkSystemLibrary("imm32", .{});
    windows_smoke.root_module.linkSystemLibrary("d3d11", .{});
    windows_smoke.root_module.linkSystemLibrary("d2d1", .{});
    windows_smoke.root_module.linkSystemLibrary("dwrite", .{});
    windows_smoke.root_module.linkSystemLibrary("dxgi", .{});
    windows_smoke.root_module.linkSystemLibrary("dxguid", .{});
    windows_smoke.root_module.linkSystemLibrary("ole32", .{});
    windows_smoke.root_module.linkSystemLibrary("shell32", .{});
    windows_smoke.root_module.linkSystemLibrary("uuid", .{});
    windows_smoke.root_module.linkSystemLibrary("uiautomationcore", .{});
    windows_smoke.root_module.linkSystemLibrary("oleaut32", .{});
    windows_smoke.root_module.linkSystemLibrary("windowscodecs", .{});
    windows_smoke.root_module.link_libc = true;
    windows_smoke.root_module.link_libcpp = true;
    const install_windows_smoke = b.addInstallArtifact(windows_smoke, .{});
    b.step("windows-arm64-smoke", "Cross-compile Win32 ARM64 window with D3D11 clear and GDI fallback")
        .dependOn(&install_windows_smoke.step);
    const windows_font_smoke_root = b.createModule(.{
        .root_source_file = b.path("tools/windows_font_smoke.zig"),
        .target = windows_arm64,
        .optimize = optimize,
    });
    const windows_font_smoke = b.addExecutable(.{ .name = "zenit-windows-font-smoke", .root_module = windows_font_smoke_root });
    windows_font_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_font_smoke.root_module.linkSystemLibrary("dwrite", .{});
    windows_font_smoke.root_module.linkSystemLibrary("d2d1", .{});
    windows_font_smoke.root_module.linkSystemLibrary("ole32", .{});
    windows_font_smoke.root_module.linkSystemLibrary("windowscodecs", .{});
    windows_font_smoke.root_module.linkSystemLibrary("dxguid", .{});
    windows_font_smoke.root_module.linkSystemLibrary("user32", .{});
    windows_font_smoke.root_module.link_libc = true;
    b.step("windows-arm64-font-smoke", "Cross-compile DirectWrite discovery and measurement on ARM64")
        .dependOn(&b.addInstallArtifact(windows_font_smoke, .{}).step);
    const windows_drop_contract = b.addExecutable(.{ .name = "zenit-windows-drop-contract", .root_module = b.createModule(.{ .target = windows_arm64, .optimize = optimize }) });
    // Header-only contracts and their included implementation must invalidate
    // the cross-build even when the compiler reuses a cached translation unit.
    var a11y_contract_hash = std.hash.Wyhash.init(0);
    for ([_][]const u8{ "accessibility_bridge.cpp", "accessibility_bridge.h", "a11y_snapshot.h", "a11y_text_range.h", "a11y_snapshot_tests.h", "accessibility_provider_tests.h", "accessibility_demand_tests.h" }) |name| {
        const path = b.pathJoin(&.{ b.root.sub_path, "native/windows", name });
        const bytes = b.root.root_dir.handle.readFileAlloc(b.graph.io, path, b.allocator, .limited(4 * 1024 * 1024)) catch @panic("read UIA contract source");
        a11y_contract_hash.update(bytes);
    }
    windows_drop_contract.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge_tests.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti", b.fmt("-DZENIT_UIA_CONTRACT_CONTENT=0x{x}", .{a11y_contract_hash.final()}) } });
    for ([_][]const u8{ "ole32", "uuid", "user32", "shell32", "gdi32", "windowscodecs", "uiautomationcore", "oleaut32" }) |library| windows_drop_contract.root_module.linkSystemLibrary(library, .{});
    windows_drop_contract.root_module.link_libc = true;
    windows_drop_contract.root_module.link_libcpp = true;
    b.step("windows-arm64-drop-contract", "Cross-compile native OLE and accessibility snapshot robustness checks")
        .dependOn(&b.addInstallArtifact(windows_drop_contract, .{}).step);
    // Native Win32 hover reference for the acceptance batch (tools/windows_hover_probe.c): drives
    // the test machine's cursor and wheel, never run on a machine someone is using.
    const windows_hover_probe = b.addExecutable(.{ .name = "zenit-windows-hover-probe", .root_module = b.createModule(.{ .root_source_file = b.path("tools/windows_hover_probe.zig"), .target = windows_arm64, .optimize = optimize }) });
    windows_hover_probe.root_module.addCSourceFile(.{ .file = b.path("tools/windows_hover_probe.c"), .flags = &.{"-std=c11"} });
    for ([_][]const u8{ "user32", "gdi32", "comctl32", "uxtheme" }) |library| windows_hover_probe.root_module.linkSystemLibrary(library, .{});
    windows_hover_probe.root_module.link_libc = true;
    b.step("windows-hover-probe", "Cross-compile the native Win32 hover reference probe (acceptance batch)")
        .dependOn(&b.addInstallArtifact(windows_hover_probe, .{}).step);

    const d12_options = b.addOptions();
    d12_options.addOption([]const u8, "gpu_backend", "d3d12");
    d12_options.addOption(bool, "test_mode", false);
    const d12_gpu = b.createModule(.{ .root_source_file = b.path("src/gpu/gpu.zig"), .target = windows_arm64, .optimize = optimize });
    const d12_options_module = d12_options.createModule();
    d12_gpu.addImport("build_options", d12_options_module);
    const d12_contract_root = b.createModule(.{ .root_source_file = b.path("tools/windows_gpu_resources_contract.zig"), .target = windows_arm64, .optimize = optimize });
    d12_contract_root.addImport("gpu", d12_gpu);
    const gpu_contract_options = b.addOptions();
    const GpuContractScope = enum { all, sdf, other, app, resources, resources_core, resources_shared, bindings, buffer_arrays, atomic_probe_failure };
    gpu_contract_options.addOption(GpuContractScope, "scope", b.option(GpuContractScope, "windows-gpu-contract-scope", "Native GPU contracts: all, sdf, other, focused app, bindings, buffer_arrays, atomic_probe_failure, or resources (sdf + other cover all; resources_core + resources_shared = resources)") orelse .all);
    d12_contract_root.addOptions("contract_options", gpu_contract_options);
    const d12_text = b.createModule(.{ .root_source_file = b.path("src/text/text.zig"), .target = windows_arm64, .optimize = optimize });
    const d12_trace = b.createModule(.{ .root_source_file = b.path("src/trace/mod.zig"), .target = windows_arm64, .optimize = optimize });
    const d12_icon_ir = b.createModule(.{ .root_source_file = b.path("src/icon_ir.zig"), .target = windows_arm64, .optimize = optimize });
    const d12_svg_safety = b.createModule(.{ .root_source_file = b.path("src/svg_safety.zig"), .target = windows_arm64, .optimize = optimize });
    const d12_svg = b.createModule(.{ .root_source_file = b.path("src/render/svg.zig"), .target = windows_arm64, .optimize = optimize });
    d12_svg.addImport("icon_ir", d12_icon_ir);
    d12_svg.addImport("svg_safety", d12_svg_safety);
    const d12_render = b.createModule(.{ .root_source_file = b.path("src/render/render.zig"), .target = windows_arm64, .optimize = optimize });
    d12_render.addImport("gpu", d12_gpu);
    d12_render.addImport("text", d12_text);
    d12_render.addImport("trace", d12_trace);
    d12_render.addImport("icon_ir", d12_icon_ir);
    d12_render.addImport("svg_safety", d12_svg_safety);
    d12_render.addImport("svg", d12_svg);
    const d12_app_renderer = b.createModule(.{ .root_source_file = b.path("src/zenit_app/renderer.zig"), .target = windows_arm64, .optimize = optimize });
    d12_app_renderer.addImport("gpu", d12_gpu);
    d12_app_renderer.addImport("render", d12_render);
    d12_app_renderer.addImport("build_options", d12_options_module);
    d12_contract_root.addImport("app_renderer", d12_app_renderer);
    d12_contract_root.addImport("render", d12_render);
    d12_contract_root.addImport("text", d12_text);
    d12_contract_root.addImport("icon_ir", d12_icon_ir);
    const d12_contract = b.addExecutable(.{ .name = "zenit-windows-gpu-resources-contract", .root_module = d12_contract_root });
    // Its AppRenderer contracts construct whole renderers on the stack, like the apps.
    d12_contract.stack_size = windowsStackReserve(d12_contract.stack_size);
    d12_contract.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    d12_contract.root_module.linkSystemLibrary("dwrite", .{});
    d12_contract.root_module.linkSystemLibrary("d2d1", .{});
    for ([_][]const u8{ "native/windows/d3d12_resources.cpp", "native/windows/d3d12_shader.cpp", "native/windows/d3d12_pipeline.cpp", "native/windows/d3d12_png.cpp", "native/windows/d3d12_resources_tests.cpp", "native/windows/d3d12_views_tests.cpp", "native/windows/compositor_sprites.cpp" }) |source|
        d12_contract.root_module.addCSourceFile(.{ .file = b.path(source), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti", "-DZENIT_D12_TEST=1" } });
    for ([_][]const u8{ "d3d12", "dcomp", "dwmapi", "gdi32", "dxgi", "dxguid", "uuid", "d3dcompiler_47", "user32", "ole32", "windowscodecs" }) |library| d12_contract.root_module.linkSystemLibrary(library, .{});
    d12_contract.root_module.link_libc = true;
    d12_contract.root_module.link_libcpp = true;
    const windows_gpu_fixture_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tools/windows_gpu_device_fixture.zig"),
        .target = b.graph.host,
    }) });
    const run_windows_gpu_fixtures = b.addRunArtifact(windows_gpu_fixture_tests);
    b.step("test-windows-gpu-fixtures", "Verify Windows GPU contract upload fixtures").dependOn(&run_windows_gpu_fixtures.step);
    const windows_gpu_contract_step = b.step("windows-arm64-gpu-resources-contract", "Cross-compile real D3D12 buffer upload/copy/readback contracts");
    windows_gpu_contract_step.dependOn(&b.addInstallArtifact(d12_contract, .{}).step);
    windows_gpu_contract_step.dependOn(&run_windows_gpu_fixtures.step);

    const system_sdk_module = b.createModule(.{
        .root_source_file = b.path("src/system_sdk/system_sdk.zig"),
        .target = target,
        .optimize = optimize,
    });
    system_sdk_module.addImport("platform", platform_module);

    const trace_module = b.createModule(.{
        .root_source_file = b.path("src/trace/mod.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Public export (b.addModule), not private: consumers creating **custom business icons**
    // need a generated icon module to `@import("icon_ir")`, and it must be the exact same module
    // instance used inside ui, otherwise `icon_ir.Asset` becomes a distinct type at the boundary.
    // See tools/gen_svg_assets.zig for the custom icon pipeline; base_icon_id >= 2200 avoids
    // mask-cache key segments 0..16 and 1000..
    const icon_ir_module = b.addModule("icon_ir", .{
        .root_source_file = b.path("src/icon_ir.zig"),
        .target = target,
        .optimize = optimize,
    });
    const svg_safety_module = b.createModule(.{
        .root_source_file = b.path("src/svg_safety.zig"),
        .target = target,
        .optimize = optimize,
    });

    // Minimal SVG rasterization module (root=src/render/svg.zig, depends only on std +
    // icon_ir + svg_safety, no gpu/text/metal). Consumers: ui module (custom bitmap cursor
    // Cx.setCustomCursor) and ui_core test root (imports core/tests.zig -> core.zig).
    // gen_svg_assets builds the same (see gen steps below).
    // Public export (b.addModule), not private: offline generators for **custom business icons**
    // must reuse **the same** module instance. Creating their own puts src/render/ files in two
    // modules ("file exists in modules" compile error); same reason as icon_ir
    // (type/instance uniqueness).
    const svg_raster_module = b.addModule("svg", .{
        .root_source_file = b.path("src/render/svg.zig"),
        .target = target,
        .optimize = optimize,
    });
    svg_raster_module.addImport("icon_ir", icon_ir_module);
    svg_raster_module.addImport("svg_safety", svg_safety_module);

    // Icon selection is a build-graph concern, never a source-tree rewrite.
    // Public consumers get Lucide by default. Internal path dependencies may
    // opt into the licensed Untitled catalog with `-Dicon-set=untitled` or by
    // forwarding `.@"icon-set" = "untitled"` through `b.dependency`.
    const icon_set_name = b.option(
        []const u8,
        "icon-set",
        "Built-in icon provider: lucide (public default) or untitled (internal checkout only)",
    ) orelse "lucide";
    const is_lucide = std.mem.eql(u8, icon_set_name, "lucide");
    const is_untitled = std.mem.eql(u8, icon_set_name, "untitled");
    if (!is_lucide and !is_untitled) {
        std.debug.print("invalid -Dicon-set={s} (expected 'lucide' or 'untitled')\n", .{icon_set_name});
        std.process.exit(1);
    }

    const icons_module = b.createModule(.{
        .root_source_file = b.path(if (is_lucide)
            "src/ui/icons_lucide_generated.zig"
        else
            "private/zenit-icons-untitled/icons_generated.zig"),
        .target = target,
        .optimize = optimize,
    });
    icons_module.addImport("icon_ir", icon_ir_module);

    const system_icons_module = b.createModule(.{
        .root_source_file = b.path(if (is_lucide)
            "src/ui/system_icons_lucide.zig"
        else
            "private/zenit-icons-untitled/system_icons.zig"),
        .target = target,
        .optimize = optimize,
    });
    system_icons_module.addImport("zenit_icons", icons_module);

    // ── gen-icons: offline SVG → icon_ir.Asset codegen ──────────────────────
    // svg.zig only deps on std + icon_ir, so we build a minimal `svg` module
    // for the generator (no gpu/text/metal pull-in). Output is committed.
    {
        const gen_svg_module = b.createModule(.{
            .root_source_file = b.path("src/render/svg.zig"),
            .target = target,
            .optimize = optimize,
        });
        gen_svg_module.addImport("icon_ir", icon_ir_module);
        gen_svg_module.addImport("svg_safety", svg_safety_module);

        const gen_mod = b.createModule(.{
            .root_source_file = b.path("tools/gen_svg_assets.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        });
        gen_mod.addImport("icon_ir", icon_ir_module);
        gen_mod.addImport("svg", gen_svg_module);

        const gen_exe = b.addExecutable(.{ .name = "gen_svg_assets", .root_module = gen_mod });

        const run_lucide = b.addRunArtifact(gen_exe);
        run_lucide.addArgs(&.{
            "src/ui/icons_oss",
            "src/ui/icons_lucide_generated.zig",
            "icons_oss/",
            "1000",
        });
        const fmt_lucide = b.addSystemCommand(&.{
            b.graph.zig_exe,
            "fmt",
            "src/ui/icons_lucide_generated.zig",
        });
        fmt_lucide.step.dependOn(&run_lucide.step);
        const gen_lucide_step = b.step(
            "gen-icons-lucide",
            "Regenerate the public Lucide icon module",
        );
        gen_lucide_step.dependOn(&fmt_lucide.step);

        const run_common = b.addRunArtifact(gen_exe);
        run_common.addArgs(&.{
            "src/ui/icons_common",
            "src/ui/icons_common_generated.zig",
            "icons_common/",
            "0",
        });
        const fmt_common = b.addSystemCommand(&.{
            b.graph.zig_exe,
            "fmt",
            "src/ui/icons_common_generated.zig",
        });
        fmt_common.step.dependOn(&run_common.step);
        const gen_common_step = b.step(
            "gen-icons-common",
            "Regenerate the public provider-neutral common icon module",
        );
        gen_common_step.dependOn(&fmt_common.step);

        const run_untitled = b.addRunArtifact(gen_exe);
        run_untitled.addArgs(&.{
            "private/zenit-icons-untitled/icons",
            "private/zenit-icons-untitled/icons_generated.zig",
            "icons/",
            "1000",
        });
        const fmt_untitled = b.addSystemCommand(&.{
            b.graph.zig_exe,
            "fmt",
            "private/zenit-icons-untitled/icons_generated.zig",
        });
        fmt_untitled.step.dependOn(&run_untitled.step);
        const gen_untitled_step = b.step(
            "gen-icons-untitled",
            "Regenerate the internal Untitled icon module",
        );
        gen_untitled_step.dependOn(&fmt_untitled.step);

        const gen_step = b.step(
            "gen-icons",
            "Regenerate the module selected by -Dicon-set (lucide by default)",
        );
        gen_step.dependOn(if (is_lucide) &fmt_lucide.step else &fmt_untitled.step);

        const gen_all_step = b.step(
            "gen-icons-all",
            "Regenerate both icon modules (internal checkout only)",
        );
        gen_all_step.dependOn(&fmt_lucide.step);
        gen_all_step.dependOn(&fmt_common.step);
        gen_all_step.dependOn(&fmt_untitled.step);
    }

    // ── gen-component-index: AST scan → DevTools goto-source table ──────────
    // Maps component_name → definition site so the DevTools Elements tree can
    // open a component's source in an editor. std-only (uses std.zig.Ast), so
    // the generator needs no module wiring. Output is committed.
    {
        const gen_mod = b.createModule(.{
            .root_source_file = b.path("tools/gen_component_index.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        });
        const gen_exe = b.addExecutable(.{ .name = "gen_component_index", .root_module = gen_mod });
        const run_gen = b.addRunArtifact(gen_exe);
        run_gen.addArgs(&.{
            "src/ui/devtools/component_index_generated.zig",
            "src/ui:zenit:src/ui",
        });
        const gen_step = b.step(
            "gen-component-index",
            "Regenerate src/ui/devtools/component_index_generated.zig by AST-scanning src/ui",
        );
        gen_step.dependOn(&run_gen.step);
    }

    // Phase 5: i18n basics (bidi UAX #9 + linebreak UAX #14 simplified)
    const i18n_module = b.createModule(.{
        .root_source_file = b.path("src/i18n/mod.zig"),
        .target = target,
        .optimize = optimize,
    });

    // wrap_map precise break rules reuse i18n.linebreak (UAX #14 pair table +
    // isCJK); kept in sync with text_layout.findLineBreak.
    const text_packages = TextPackages.init(b, i18n_module, true);
    const text_core_module = text_packages.facade;

    // Bring the actual Zenit UI graph into Windows executables. All modules
    // share the selected Windows target (x86_64 or aarch64).
    // Exported graphs reuse text_packages, whose piece_tree imports i18n_module;
    // a second i18n module here would put src/i18n/mod.zig in two modules.
    const windows_i18n = if (export_windows_modules) i18n_module else b.createModule(.{ .root_source_file = b.path("src/i18n/mod.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_text_packages = if (export_windows_modules) text_packages else TextPackages.init(b, windows_i18n, false);
    const windows_text_core = windows_text_packages.facade;
    d12_render.addImport("text_primitives", windows_text_packages.primitives);
    const windows_text = b.createModule(.{ .root_source_file = b.path("src/text/text.zig"), .target = windows_arm64, .optimize = optimize });
    windows_font_smoke_root.addImport("text", windows_text);
    const windows_fallback_stack = b.createModule(.{
        .root_source_file = b.path("src/render/font_fallback_stack.zig"),
        .target = windows_arm64,
        .optimize = optimize,
    });
    windows_fallback_stack.addImport("text", windows_text);
    windows_font_smoke_root.addImport("font_fallback_stack", windows_fallback_stack);
    const windows_trace = b.createModule(.{ .root_source_file = b.path("src/trace/mod.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_icon_ir = if (export_windows_modules) icon_ir_module else b.createModule(.{ .root_source_file = b.path("src/icon_ir.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_svg_safety = b.createModule(.{ .root_source_file = b.path("src/svg_safety.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_svg = b.createModule(.{ .root_source_file = b.path("src/render/svg.zig"), .target = windows_arm64, .optimize = optimize });
    windows_svg.addImport("icon_ir", windows_icon_ir);
    windows_svg.addImport("svg_safety", windows_svg_safety);
    const windows_icons = b.createModule(.{ .root_source_file = b.path("src/ui/icons_lucide_generated.zig"), .target = windows_arm64, .optimize = optimize });
    windows_icons.addImport("icon_ir", windows_icon_ir);
    const windows_system_icons = b.createModule(.{ .root_source_file = b.path("src/ui/system_icons_lucide.zig"), .target = windows_arm64, .optimize = optimize });
    windows_system_icons.addImport("zenit_icons", windows_icons);
    const windows_ui = if (export_windows_modules)
        b.addModule("ui", .{ .root_source_file = b.path("src/ui/ui.zig"), .target = windows_arm64, .optimize = optimize })
    else
        b.createModule(.{ .root_source_file = b.path("src/ui/ui.zig"), .target = windows_arm64, .optimize = optimize });
    windows_ui.addImport("system_sdk", windows_smoke_sdk);
    windows_ui.addImport("icon_ir", windows_icon_ir);
    windows_ui.addImport("zenit_icons", windows_icons);
    windows_ui.addImport("zenit_system_icons", windows_system_icons);
    windows_ui.addImport("text_core", windows_text_core);
    windows_ui.addImport("trace", windows_trace);
    windows_ui.addImport("platform", windows_smoke_platform);
    windows_ui.addImport("i18n", windows_i18n);
    windows_ui.addImport("text", windows_text);
    windows_ui.addImport("svg_safety", windows_svg_safety);
    windows_ui.addImport("svg", windows_svg);
    // Shared UI and render commands must use identical text/icon module types.
    const d12_icons = b.createModule(.{ .root_source_file = b.path("src/ui/icons_lucide_generated.zig"), .target = windows_arm64, .optimize = optimize });
    d12_icons.addImport("icon_ir", d12_icon_ir);
    const d12_system_icons = b.createModule(.{ .root_source_file = b.path("src/ui/system_icons_lucide.zig"), .target = windows_arm64, .optimize = optimize });
    d12_system_icons.addImport("zenit_icons", d12_icons);
    const d12_ui = b.createModule(.{ .root_source_file = b.path("src/ui/ui.zig"), .target = windows_arm64, .optimize = optimize });
    d12_ui.addImport("system_sdk", windows_smoke_sdk);
    d12_ui.addImport("platform", windows_smoke_platform);
    d12_ui.addImport("text_core", windows_text_core);
    d12_ui.addImport("i18n", windows_i18n);
    d12_ui.addImport("text", d12_text);
    d12_ui.addImport("trace", d12_trace);
    d12_ui.addImport("icon_ir", d12_icon_ir);
    d12_ui.addImport("zenit_icons", d12_icons);
    d12_ui.addImport("zenit_system_icons", d12_system_icons);
    d12_ui.addImport("svg_safety", d12_svg_safety);
    d12_ui.addImport("svg", d12_svg);
    d12_contract_root.addImport("ui", d12_ui);
    windows_font_smoke_root.addImport("ui", windows_ui);
    const windows_ui_smoke_root = b.createModule(.{ .root_source_file = b.path("tools/windows_ui_smoke.zig"), .target = windows_arm64, .optimize = optimize });
    windows_ui_smoke_root.addImport("platform", windows_smoke_platform);
    windows_ui_smoke_root.addImport("system_sdk", windows_smoke_sdk);
    windows_ui_smoke_root.addImport("ui", windows_ui);
    windows_ui_smoke_root.addImport("text", windows_text);
    const windows_ui_smoke = b.addExecutable(.{ .name = "zenit-windows-ui-smoke", .root_module = windows_ui_smoke_root });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.linkSystemLibrary("mfuuid", .{});
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_ui_smoke.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dxguid", "dwrite", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_ui_smoke.root_module.linkSystemLibrary(lib, .{});
    windows_ui_smoke.root_module.link_libc = true;
    windows_ui_smoke.root_module.link_libcpp = true;
    b.step("windows-arm64-ui-probe", "Cross-compile the interactive Zenit UI probe on Windows ARM64")
        .dependOn(&b.addInstallArtifact(windows_ui_smoke, .{}).step);

    const d11_contract = b.addExecutable(.{ .name = "zenit-windows-d3d11-contract", .root_module = b.createModule(.{ .root_source_file = b.path("tools/windows_d3d11_contract.zig"), .target = windows_arm64, .optimize = optimize, .link_libc = true, .link_libcpp = true }) });
    for ([_][]const u8{ "native/windows/d3d11_backend.cpp", "native/windows/d3d11_renderer_tests.cpp" }) |source|
        d11_contract.root_module.addCSourceFile(.{ .file = b.path(source), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "d3d11", "dcomp", "dwmapi", "gdi32", "dxgi", "dxguid", "uuid", "d3dcompiler_47" }) |lib| d11_contract.root_module.linkSystemLibrary(lib, .{});
    b.step("windows-d3d11-contract", "Build native D3D11 hardware resource acceptance").dependOn(installWindowsExecutable(b, d11_contract));

    // The public Windows App uses the Direct2D paint-table subset. Other
    // legacy AppRenderer exports still compile against the Null GPU.
    const windows_app_opts = b.addOptions();
    windows_app_opts.addOption(bool, "test_mode", test_mode);
    windows_app_opts.addOption(bool, "dev_preview", dev_preview);
    windows_app_opts.addOption(u16, "e2e_port", e2e_port);
    windows_app_opts.addOption([]const u8, "gpu_backend", if (std.mem.eql(u8, gpu_backend, "d3d12") or std.mem.eql(u8, gpu_backend, "d3d11")) gpu_backend else "null");
    const windows_app_opts_module = windows_app_opts.createModule();
    const windows_gpu = b.createModule(.{ .root_source_file = b.path("src/gpu/gpu.zig"), .target = windows_arm64, .optimize = optimize });
    windows_gpu.addImport("build_options", windows_app_opts_module);
    const windows_render = b.createModule(.{ .root_source_file = b.path("src/render/render.zig"), .target = windows_arm64, .optimize = optimize });
    windows_render.addImport("gpu", windows_gpu);
    windows_render.addImport("text", windows_text);
    windows_render.addImport("text_primitives", windows_text_packages.primitives);
    windows_render.addImport("trace", windows_trace);
    windows_render.addImport("icon_ir", windows_icon_ir);
    windows_render.addImport("svg_safety", windows_svg_safety);
    windows_render.addImport("svg", windows_svg);
    const windows_test_harness = b.createModule(.{ .root_source_file = b.path("src/test_harness/mod.zig"), .target = windows_arm64, .optimize = optimize });
    windows_test_harness.addImport("ui", windows_ui);
    windows_test_harness.addImport("build_options", windows_app_opts_module);
    const windows_app = if (export_windows_modules)
        b.addModule("zenit_app", .{ .root_source_file = b.path("src/zenit_app/app.zig"), .target = windows_arm64, .optimize = optimize })
    else
        b.createModule(.{ .root_source_file = b.path("src/zenit_app/app.zig"), .target = windows_arm64, .optimize = optimize });
    windows_app.addImport("gpu", windows_gpu);
    windows_app.addImport("render", windows_render);
    windows_app.addImport("ui", windows_ui);
    windows_app.addImport("system_sdk", windows_smoke_sdk);
    windows_app.addImport("platform", windows_smoke_platform);
    windows_app.addImport("text", windows_text);
    windows_app.addImport("test_harness", windows_test_harness);
    windows_app.addImport("build_options", windows_app_opts_module);
    // Optimize native GPU command encoding independently of the app mode.
    // Use -Dnative-debug=true for unoptimized C++ with UBSan.
    const native_debug = b.option(bool, "native-debug", "Compile the Windows GPU backend C++ unoptimized, with UBSan (debugging it)") orelse false;
    const gpu_cpp_flags: []const []const u8 = if (native_debug)
        &.{ nativeAutomationFlag(b), "-std=c++17", "-fno-exceptions", "-fno-rtti" }
    else
        &.{ nativeAutomationFlag(b), "-std=c++17", "-fno-exceptions", "-fno-rtti", "-O2", "-fno-sanitize=undefined" };
    if (std.mem.eql(u8, gpu_backend, "d3d12")) {
        for ([_][]const u8{ "native/windows/d3d12_resources.cpp", "native/windows/d3d12_shader.cpp", "native/windows/d3d12_pipeline.cpp", "native/windows/d3d12_png.cpp", "native/windows/compositor_sprites.cpp" }) |source|
            windows_app.addCSourceFile(.{ .file = b.path(source), .flags = gpu_cpp_flags });
        for ([_][]const u8{ "d3d12", "dcomp", "dwmapi", "gdi32", "dxgi", "d3dcompiler_47", "windowscodecs" }) |lib| windows_app.linkSystemLibrary(lib, .{});
    }

    windows_ui_smoke_root.addImport("zenit_app", windows_app);
    if (std.mem.eql(u8, gpu_backend, "d3d11")) {
        for ([_][]const u8{ "native/windows/d3d11_backend.cpp", "native/windows/d3d12_png.cpp", "native/windows/compositor_sprites.cpp" }) |source|
            windows_app.addCSourceFile(.{ .file = b.path(source), .flags = gpu_cpp_flags });
        for ([_][]const u8{ "d3d11", "dcomp", "dxgi", "d3dcompiler_47", "windowscodecs" }) |lib| windows_app.linkSystemLibrary(lib, .{});
    }
    const windows_app_gate_root = b.createModule(.{ .root_source_file = b.path("tools/windows_app_gate.zig"), .target = windows_arm64, .optimize = optimize });
    windows_app_gate_root.addImport("zenit_app", windows_app);
    const windows_app_gate = b.addExecutable(.{ .name = "zenit-windows-app-gate", .root_module = windows_app_gate_root });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.linkSystemLibrary("mfuuid", .{});
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_app_gate.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_app_gate.root_module.linkSystemLibrary(lib, .{});
    windows_app_gate.root_module.link_libc = true;
    windows_app_gate.root_module.link_libcpp = true;
    b.step("windows-arm64-app-gate", "Cross-compile the pixel-producing public Zenit App entry point on Windows ARM64")
        .dependOn(&b.addInstallArtifact(windows_app_gate, .{}).step);

    const windows_input_example_root = b.createModule(.{ .root_source_file = b.path("examples/text_input/main.zig"), .target = windows_arm64, .optimize = optimize });
    windows_input_example_root.addImport("ui", windows_ui);
    windows_input_example_root.addImport("zenit_app", windows_app);
    const windows_input_example = b.addExecutable(.{ .name = "zenit-windows-text-input", .root_module = windows_input_example_root });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.linkSystemLibrary("mfuuid", .{});
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_input_example.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_input_example.root_module.linkSystemLibrary(lib, .{});
    windows_input_example.root_module.link_libc = true;
    windows_input_example.root_module.link_libcpp = true;
    if (target.result.os.tag == .windows)
        b.step("text-input-exe", "Build bare native Windows text input for preview").dependOn(installWindowsExecutable(b, windows_input_example));
    b.step("windows-arm64-text-input", "Cross-compile the Zenit text_input example as a Win32 ARM64 app")
        .dependOn(installWindowsExecutable(b, windows_input_example));

    const windows_render_gallery_root = b.createModule(.{ .root_source_file = b.path("tools/windows_render_gallery.zig"), .target = windows_arm64, .optimize = optimize });
    windows_render_gallery_root.addImport("ui", windows_ui);
    windows_render_gallery_root.addImport("render", windows_render);
    windows_render_gallery_root.addImport("text", windows_text);
    windows_render_gallery_root.addImport("zenit_app", windows_app);
    const windows_render_gallery = b.addExecutable(.{ .name = "zenit-windows-render-gallery", .root_module = windows_render_gallery_root });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{"-DZENIT_WINDOW_CONTRACT=1"} });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.linkSystemLibrary("mfuuid", .{});
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-DZENIT_WINDOW_CONTRACT=1", "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{ "-O2", "-DZENIT_PAINT_CONTRACT=1" } });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_render_gallery.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_render_gallery.root_module.linkSystemLibrary(lib, .{});
    windows_render_gallery.root_module.link_libc = true;
    windows_render_gallery.root_module.link_libcpp = true;
    b.step("windows-arm64-render-gallery", "Cross-compile the Windows image rendering regression fixture")
        .dependOn(installWindowsExecutable(b, windows_render_gallery));

    const windows_storybook_root = b.createModule(.{ .root_source_file = b.path("examples/storybook/main.zig"), .target = windows_arm64, .optimize = optimize });
    windows_storybook_root.addOptions("storybook_options", storybook_options);
    windows_storybook_root.addImport("ui", windows_ui);
    windows_storybook_root.addImport("zenit_app", windows_app);
    const windows_storybook = b.addExecutable(.{ .name = "zenit-windows-storybook", .root_module = windows_storybook_root });
    // Debug renderer initialization uses large value temporaries. Windows' default
    // executable stack is too small; reserve address space (not committed RAM).
    for ([_]*std.Build.Step.Compile{ windows_storybook, windows_input_example, windows_render_gallery }) |exe| {
        exe.stack_size = windowsStackReserve(exe.stack_size);
    }
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.linkSystemLibrary("mfuuid", .{});
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_storybook.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_storybook.root_module.linkSystemLibrary(lib, .{});
    windows_storybook.root_module.link_libc = true;
    windows_storybook.root_module.link_libcpp = true;
    if (target.result.os.tag == .windows)
        b.step("storybook-exe", "Build bare native Windows Storybook for preview").dependOn(installWindowsExecutable(b, windows_storybook));
    b.step("windows-arm64-storybook", "Cross-compile the shared Storybook and DevTools on Windows ARM64")
        .dependOn(installWindowsExecutable(b, windows_storybook));

    const windows_chrome_root = b.createModule(.{ .root_source_file = b.path("examples/window_chrome/main.zig"), .target = windows_arm64, .optimize = optimize });
    windows_chrome_root.addImport("ui", windows_ui);
    windows_chrome_root.addImport("zenit_app", windows_app);
    const windows_chrome = b.addExecutable(.{ .name = "zenit-windows-window-chrome", .root_module = windows_chrome_root });
    windows_chrome.stack_size = windowsStackReserve(windows_chrome.stack_size);
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.linkSystemLibrary("mfuuid", .{});
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_chrome.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_chrome.root_module.linkSystemLibrary(lib, .{});
    windows_chrome.root_module.link_libc = true;
    windows_chrome.root_module.link_libcpp = true;
    if (target.result.os.tag == .windows)
        b.step("window-chrome-exe", "Build bare native Windows chrome for preview").dependOn(installWindowsExecutable(b, windows_chrome));
    b.step("windows-window-chrome", "Cross-compile the shared Storybook and DevTools on Windows ARM64")
        .dependOn(&b.addInstallArtifact(windows_chrome, .{}).step);
    const windows_window_root = b.createModule(.{ .root_source_file = b.path("examples/adaptive_window/main.zig"), .target = windows_arm64, .optimize = optimize });
    windows_window_root.addImport("ui", windows_ui);
    windows_window_root.addImport("zenit_app", windows_app);
    const windows_window = b.addExecutable(.{ .name = "zenit-windows-adaptive-window", .root_module = windows_window_root });
    windows_window.stack_size = windowsStackReserve(windows_window.stack_size);
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/window_bridge.c"), .flags = &.{} });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/recording_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.linkSystemLibrary("mfuuid", .{});
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/file_dialog.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/drop_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_data.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/drag_source.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/accessibility_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/d3d11_probe.c"), .flags = &.{"-O2"} });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/d2d_composite.cpp"), .flags = windowsD2DFlags(b, b) });
    windows_window.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
    for ([_][]const u8{ "user32", "dwmapi", "gdi32", "imm32", "d3d11", "d2d1", "dxgi", "dwrite", "dxguid", "ole32", "shell32", "uuid", "windowscodecs", "uiautomationcore", "oleaut32" }) |lib| windows_window.root_module.linkSystemLibrary(lib, .{});
    windows_window.root_module.link_libc = true;
    windows_window.root_module.link_libcpp = true;
    if (target.result.os.tag == .windows)
        b.step("adaptive-window-exe", "Build bare native Windows adaptive window for preview").dependOn(installWindowsExecutable(b, windows_window));
    b.step("windows-adaptive-window", "Build the platform-adaptive window example")
        .dependOn(&b.addInstallArtifact(windows_window, .{}).step);

    const windows_point_cloud_root = b.createModule(.{ .root_source_file = b.path("examples/point_cloud/main.zig"), .target = windows_arm64, .optimize = optimize });
    windows_point_cloud_root.addImport("ui", windows_ui);
    windows_point_cloud_root.addImport("zenit_app", windows_app);
    windows_point_cloud_root.addImport("globe_shader", demoGlobeShader(b, windows_arm64, gpu_backend));
    const windows_point_cloud = b.addExecutable(.{ .name = "zenit-windows-point-cloud", .root_module = windows_point_cloud_root });
    addWindowsNativeLibs(b, windows_point_cloud);
    b.step("windows-point-cloud", "Cross-compile the point_cloud example (-Dgpu-backend=d3d12 or d3d11)")
        .dependOn(installWindowsExecutable(b, windows_point_cloud));
    const windows_point_probe = b.addExecutable(.{
        .name = "zenit-windows-point-layer-probe",
        .root_module = pointLayerProbeRoot(b, windows_arm64, optimize, gpu_backend, windows_gpu, windows_app),
    });
    addWindowsNativeLibs(b, windows_point_probe);
    b.step("windows-point-layer-probe", "Cross-compile the point layer pixel cases (-Dgpu-backend=d3d12 or d3d11)")
        .dependOn(installWindowsExecutable(b, windows_point_probe));

    // i18n unit tests
    const i18n_test_module = b.createModule(.{
        .root_source_file = b.path("src/i18n/mod.zig"),
        .target = target,
        .optimize = optimize,
    });
    const i18n_tests = b.addTest(.{ .root_module = i18n_test_module });
    const run_i18n_tests = b.addRunArtifact(i18n_tests);
    const i18n_test_step = b.step("test-i18n", "Run i18n module tests");
    i18n_test_step.dependOn(&run_i18n_tests.step);

    const bidi_conformance_module = b.createModule(.{
        .root_source_file = b.path("tools/bidi_conformance.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    const bidi_conformance_i18n_module = b.createModule(.{
        .root_source_file = b.path("src/i18n/mod.zig"),
        .target = b.graph.host,
        .optimize = .safe,
    });
    bidi_conformance_module.addImport("i18n", bidi_conformance_i18n_module);
    const bidi_conformance = b.addExecutable(.{
        .name = "bidi-conformance",
        .root_module = bidi_conformance_module,
    });
    const run_bidi_conformance = b.addRunArtifact(bidi_conformance);
    run_bidi_conformance.addFileArg(b.path("vendor/unicode/17.0.0/BidiTest.txt"));
    run_bidi_conformance.addFileArg(b.path("vendor/unicode/17.0.0/BidiCharacterTest.txt"));
    const bidi_conformance_step = b.step(
        "test-bidi-conformance",
        "Run complete Unicode 17.0.0 UAX #9 conformance data",
    );
    bidi_conformance_step.dependOn(&run_bidi_conformance.step);

    // Cross-platform tests (macOS / Linux / Windows)
    const system_sdk_test_module = b.createModule(.{
        .root_source_file = b.path("src/system_sdk/system_sdk.zig"),
        .target = target,
        .optimize = optimize,
    });
    system_sdk_test_module.addImport("platform", platform_module);
    const system_sdk_tests = b.addTest(.{
        .root_module = system_sdk_test_module,
    });
    const run_system_sdk_tests = b.addRunArtifact(system_sdk_tests);
    const system_sdk_test_step = b.step("test-system-sdk", "Run system SDK tests");
    system_sdk_test_step.dependOn(&run_system_sdk_tests.step);

    const windows_sdk_test_root = b.createModule(.{
        .root_source_file = b.path("src/system_sdk/windows_test.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    windows_sdk_test_root.addImport("platform", b.createModule(.{
        .root_source_file = b.path("src/platform.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }));
    const windows_sdk_tests = b.addTest(.{ .root_module = windows_sdk_test_root });
    const run_windows_sdk_tests = b.addRunArtifact(windows_sdk_tests);
    b.step("test-windows-sdk-unit", "Run Windows SDK mock event tests on the host")
        .dependOn(&run_windows_sdk_tests.step);

    if (target.result.os.tag == .macos) {
        const capability_matrix_module = b.createModule(.{
            .root_source_file = b.path("tools/macos_capability_matrix.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        });
        capability_matrix_module.addImport("system_sdk", system_sdk_module);
        const capability_matrix = b.addExecutable(.{
            .name = "macos-capability-matrix",
            .root_module = capability_matrix_module,
        });
        addMacOSWindowBridge(b, capability_matrix);
        addImageBridge(b, capability_matrix);
        const run_capability_matrix = b.addRunArtifact(capability_matrix);
        const capability_matrix_step = b.step("capability-matrix", "Print generated macOS capability truth matrix");
        capability_matrix_step.dependOn(&run_capability_matrix.step);
    }

    // System SDK cross-target compile verification (build only)
    const cross_check_step = b.step("check-system-sdk-cross", "Compile System SDK tests for Linux/Windows (no run)");
    inline for (.{
        .{ .arch = std.Target.Cpu.Arch.x86_64, .os = std.Target.Os.Tag.linux, .abi = std.Target.Abi.gnu },
        .{ .arch = std.Target.Cpu.Arch.x86_64, .os = std.Target.Os.Tag.windows, .abi = std.Target.Abi.gnu },
    }) |t| {
        const cross_target = b.resolveTargetQuery(.{
            .cpu_arch = t.arch,
            .os_tag = t.os,
            .abi = t.abi,
        });
        const cross_platform_module = b.createModule(.{
            .root_source_file = b.path("src/platform.zig"),
            .target = cross_target,
            .optimize = .debug,
        });
        const cross_test_module = b.createModule(.{
            .root_source_file = b.path("src/system_sdk/system_sdk.zig"),
            .target = cross_target,
            .optimize = .debug,
        });
        cross_test_module.addImport("platform", cross_platform_module);
        const cross_tests = b.addTest(.{
            .root_module = cross_test_module,
        });
        cross_check_step.dependOn(&cross_tests.step);
    }

    // Reactive system tests (platform-independent)
    const reactive_tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/reactive.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const run_reactive_tests = b.addRunArtifact(reactive_tests);
    const reactive_test_step = b.step("test-reactive", "Run reactive system tests");
    reactive_test_step.dependOn(&run_reactive_tests.step);

    const text_core_test_step = b.step("test-text-core", "Run text primitive, document storage and facade tests");
    for ([_]*std.Build.Module{ text_packages.primitives, text_packages.piece_tree, text_core_module }) |module| {
        text_core_test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
    }

    // text module test root. Tests without an addTest entry never run.
    // MUST point the root to font_catalog.zig, not text.zig: text.zig is a re-export, and Zig
    // does not recursively collect test blocks in imported files unless refAllDecls. Pointing
    // to text.zig finishes in ~3ms with no tests executed; a suspiciously fast run signals
    // incomplete coverage.
    const text_test_module = b.createModule(.{
        .root_source_file = b.path("src/text/font_catalog.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (target.result.os.tag != .macos and target.result.os.tag != .windows) addFreeTypeLibs(text_test_module);
    const text_tests = b.addTest(.{ .root_module = text_test_module });
    if (target.result.os.tag == .macos) {
        // font_catalog uses CoreText bridge; without linking it's undefined symbols.
        text_tests.root_module.addCSourceFile(.{
            .file = b.path("native/macos/coretext_bridge.m"),
            .flags = macosNativeFlags(b, b),
        });
        for ([_][]const u8{
            "Foundation", "CoreText", "CoreGraphics", "CoreFoundation", "AppKit",
        }) |fw| text_tests.root_module.linkFramework(fw, .{});
        text_tests.root_module.link_libc = true;
    }
    const run_text_tests = b.addRunArtifact(text_tests);
    const text_test_step = b.step("test-text", "Run text module tests (font catalog / weights)");
    text_test_step.dependOn(&run_text_tests.step);

    const text_oracle_module = b.createModule(.{
        .root_source_file = b.path("tools/text_coordinate_oracle.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    text_oracle_module.addImport("text_core", text_core_module);
    const text_oracle = b.addExecutable(.{
        .name = "text-coordinate-oracle",
        .root_module = text_oracle_module,
    });
    const run_text_oracle = b.addRunArtifact(text_oracle);
    const text_oracle_step = b.step("text-corpus-dump", "Print the committed T0 text coordinate corpus");
    text_oracle_step.dependOn(&run_text_oracle.step);

    const text_property_module = b.createModule(.{
        .root_source_file = b.path("tools/text_coordinate_property.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    text_property_module.addImport("text_core", text_core_module);
    const text_property = b.addExecutable(.{
        .name = "text-coordinate-property",
        .root_module = text_property_module,
    });
    const run_text_property = b.addRunArtifact(text_property);
    const text_property_step = b.step("test-text-properties", "Run deterministic seedable text coordinate property tests");
    text_property_step.dependOn(&run_text_property.step);

    // Canonical token values, shared by providers and the renderer.
    const style_values_module = b.addModule("zenit_style_values", .{
        .root_source_file = b.path("src/tokens/style_values.zig"),
        .target = target,
        .optimize = optimize,
    });
    const runtime_yss = b.createModule(.{ .root_source_file = b.path("src/yix/style_compiler.zig"), .target = target, .optimize = optimize });
    const runtime_token_model = b.createModule(.{ .root_source_file = b.path("src/tokens/model.zig"), .target = target, .optimize = optimize });
    runtime_token_model.addImport("zenit_style_values", style_values_module);
    const runtime_tokens = b.createModule(.{ .root_source_file = b.path("src/tokens/resolve.zig"), .target = target, .optimize = optimize });
    runtime_tokens.addImport("token_model", runtime_token_model);
    // Token tools run on the host, even when their generated provider targets
    // a different architecture. Keep a separate canonical host module graph.
    const token_values_host = b.createModule(.{ .root_source_file = b.path("src/tokens/style_values.zig"), .target = b.graph.host });
    const preset_fixture = b.createModule(.{ .root_source_file = b.path("tests/tokens/preset_fixture.zig"), .target = b.graph.host });
    preset_fixture.addImport("zenit_style_values", token_values_host);
    const token_model = b.createModule(.{ .root_source_file = b.path("src/tokens/model.zig"), .target = b.graph.host });
    token_model.addImport("zenit_style_values", token_values_host);
    const token_resolver = b.createModule(.{ .root_source_file = b.path("src/tokens/resolve.zig"), .target = b.graph.host });
    token_resolver.addImport("token_model", token_model);
    const token_emitter = b.createModule(.{ .root_source_file = b.path("src/tokens/emit.zig"), .target = b.graph.host });
    token_emitter.addImport("token_model", token_model);
    const token_cli = b.createModule(.{ .root_source_file = b.path("tools/tokens.zig"), .target = b.graph.host });
    token_cli.addImport("token_resolver", token_resolver);
    token_cli.addImport("token_emitter", token_emitter);
    token_cli.addImport("token_model", token_model);
    const token_exe = b.addExecutable(.{ .name = "zenit-tokens", .root_module = token_cli });
    b.installArtifact(token_exe);
    const token_run = b.addRunArtifact(token_exe);
    token_run.addPassthruArgs();
    b.step("tokens", "Check, generate or explain a Design System theme JSON").dependOn(&token_run.step);
    const default_theme_run = b.addRunArtifact(token_exe);
    default_theme_run.addArgs(&.{"generate"});
    default_theme_run.addFileArg(b.path("src/tokens/default.json"));
    default_theme_run.addArg("--out");
    const default_theme_src = default_theme_run.addOutputFileArg("theme.gen.zig");
    const default_theme = b.createModule(.{ .root_source_file = default_theme_src, .target = target, .optimize = optimize });
    default_theme.addImport("zenit_style_values", style_values_module);
    // The Windows UI module graphs (windows_ui / d12_ui) consume the same token
    // values and generated default theme, compiled for the Windows target.
    const windows_style_values = b.createModule(.{ .root_source_file = b.path("src/tokens/style_values.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_default_theme = b.createModule(.{ .root_source_file = default_theme_src, .target = windows_arm64, .optimize = optimize });
    windows_default_theme.addImport("zenit_style_values", windows_style_values);
    const windows_runtime_yss = b.createModule(.{ .root_source_file = b.path("src/yix/style_compiler.zig"), .target = windows_arm64, .optimize = optimize });
    const windows_runtime_token_model = b.createModule(.{ .root_source_file = b.path("src/tokens/model.zig"), .target = windows_arm64, .optimize = optimize });
    windows_runtime_token_model.addImport("zenit_style_values", windows_style_values);
    const windows_runtime_tokens = b.createModule(.{ .root_source_file = b.path("src/tokens/resolve.zig"), .target = windows_arm64, .optimize = optimize });
    windows_runtime_tokens.addImport("token_model", windows_runtime_token_model);
    for ([_]*std.Build.Module{ windows_ui, d12_ui }) |module| {
        module.addImport("build_options", windows_app_opts_module);
        if (dev_preview) {
            module.addImport("zenit_yss_compiler", windows_runtime_yss);
            module.addImport("zenit_token_resolver", windows_runtime_tokens);
            module.addImport("zenit_token_model", windows_runtime_token_model);
        }
        module.addImport("zenit_style_values", windows_style_values);
        module.addImport("zenit_theme_provider", windows_default_theme);
    }
    wireUiPackages(b, windows_ui, windows_text_packages, export_windows_modules);
    wireUiPackages(b, d12_ui, windows_text_packages, false);
    if (target.result.os.tag == .windows) _ = addWasmGate(b, windows_ui.import_table.get("core").?);
    const example_theme_run = b.addRunArtifact(token_exe);
    example_theme_run.addArgs(&.{"generate"});
    example_theme_run.addFileArg(b.path("examples/theme.json"));
    example_theme_run.addArg("--out");
    const example_theme = b.createModule(.{ .root_source_file = example_theme_run.addOutputFileArg("theme.gen.zig"), .target = target, .optimize = optimize });
    example_theme.addImport("zenit_style_values", style_values_module);
    const test_tokens = b.step("test-tokens", "Test token validation, generated providers, default material values and allocation failures");
    const token_tests_module = b.createModule(.{ .root_source_file = b.path("tests/tokens/resolve_tests.zig"), .target = b.graph.host });
    token_tests_module.addImport("token_resolver", token_resolver);
    token_tests_module.addImport("token_model", token_model);
    token_tests_module.addImport("token_emitter", token_emitter);
    const token_tests = b.addTest(.{ .root_module = token_tests_module });
    test_tokens.dependOn(&b.addRunArtifact(token_tests).step);
    const emitter_tests_module = b.createModule(.{ .root_source_file = b.path("tests/tokens/emit_tests.zig"), .target = b.graph.host });
    emitter_tests_module.addImport("token_model", token_model);
    emitter_tests_module.addImport("token_emitter", token_emitter);
    emitter_tests_module.addImport("token_resolver", token_resolver);
    test_tokens.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = emitter_tests_module })).step);
    const preset_tests = b.addTest(.{ .root_module = preset_fixture });
    test_tokens.dependOn(&b.addRunArtifact(preset_tests).step);
    const generated_tests_module = b.createModule(.{ .root_source_file = b.path("tests/tokens/provider_tests.zig"), .target = b.graph.host });
    generated_tests_module.addImport("zenit_style_values", token_values_host);
    generated_tests_module.addImport("preset_fixture", preset_fixture);
    generated_tests_module.addImport("token_resolver", token_resolver);
    for ([_][]const u8{ "example", "edge", "empty", "default" }) |fixture| {
        const run = b.addRunArtifact(token_exe);
        run.addArg("generate");
        run.addFileArg(b.path(if (std.mem.eql(u8, fixture, "example")) "docs/design-system/theme.example.json" else if (std.mem.eql(u8, fixture, "default")) "src/tokens/default.json" else b.fmt("tests/tokens/{s}.json", .{fixture})));
        run.addArg("--out");
        const out = run.addOutputFileArg("theme.gen.zig");
        const generated = b.createModule(.{ .root_source_file = out, .target = b.graph.host });
        generated.addImport("zenit_style_values", token_values_host);
        generated_tests_module.addImport(fixture, generated);
    }
    // Application theme layers: default.json + an app overlay (new tokens, a new mode, an override).
    const layered_theme_run = b.addRunArtifact(token_exe);
    layered_theme_run.addArg("generate");
    layered_theme_run.addFileArg(b.path("src/tokens/default.json"));
    layered_theme_run.addFileArg(b.path("tests/tokens/app_overlay.json"));
    layered_theme_run.addArg("--out");
    const layered_theme_src = layered_theme_run.addOutputFileArg("theme.gen.zig");
    const layered_theme_host = b.createModule(.{ .root_source_file = layered_theme_src, .target = b.graph.host });
    layered_theme_host.addImport("zenit_style_values", token_values_host);
    generated_tests_module.addImport("layered", layered_theme_host);
    test_tokens.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = generated_tests_module })).step);
    const token_type_error = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("tests/tokens/type_error.zig"), .target = b.graph.host }) });
    token_type_error.root_module.addImport("example", generated_tests_module.import_table.get("example").?);
    token_type_error.expect_errors = .{ .contains = "expected type 'theme.gen.spaceToken', found 'theme.gen.colorToken'" };
    test_tokens.dependOn(&token_type_error.step);

    // Keep the editor dependency's build graph isolated: ZLS is compiled only
    // when its explicit tooling step runs. Always use this build's Zig binary.
    const zls_name = if (b.graph.host.result.os.tag == .windows) "zenit-zls.exe" else "zenit-zls";
    const zls_build = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "-Doptimize=safe", "-Dversion-string=0.17.0-dev+zenit", "--prefix" });
    const zls_output = zls_build.addOutputDirectoryArg("zls");
    zls_build.setCwd(b.path("vendor/zls"));
    zls_build.has_side_effects = true;
    const zls_binary = zls_output.path(b, if (b.graph.host.result.os.tag == .windows) "bin/zls.exe" else "bin/zls");
    const zls_install = b.addInstallFileWithDir(zls_binary, .bin, zls_name);
    zls_install.step.dependOn(&zls_build.step);
    b.step("zls", "Build the pinned Zig 0.17 ZLS dependency").dependOn(&zls_install.step);
    const zls_tests = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "test", "test-build-system", "-Doptimize=debug", "-Dversion-string=0.17.0-dev+zenit", "--summary", "all" });
    zls_tests.setCwd(b.path("vendor/zls"));
    zls_tests.has_side_effects = true;
    b.step("test-zls", "Test pinned ZLS and real Zig 0.17 build protocol").dependOn(&zls_tests.step);

    // yix-lsp: .yix language server (delegates to ZLS; see docs/YIX_EDITOR.md)
    const yix_lsp_module = b.createModule(.{ .root_source_file = b.path("tools/yix_lsp.zig"), .target = b.graph.host, .optimize = optimize });
    yix_lsp_module.addImport("yix_compiler", yix_compiler_module);
    // .yss token completion/hover uses theme.json (shares token tool parser)
    yix_lsp_module.addImport("token_resolver", token_resolver);
    yix_lsp_module.addImport("token_model", token_model);
    const yix_lsp_exe = b.addExecutable(.{ .name = "yix-lsp", .root_module = yix_lsp_module });
    b.installArtifact(yix_lsp_exe);
    const install_yix_lsp = b.addInstallArtifact(yix_lsp_exe, .{});
    const yix_lsp_step = b.step("yix-lsp", "Build Yix language server and pinned ZLS");
    yix_lsp_step.dependOn(&install_yix_lsp.step);
    yix_lsp_step.dependOn(&zls_install.step);
    b.step("dev-tools", "Build development language servers").dependOn(yix_lsp_step);
    const yix_lsp_tests = b.addRunArtifact(b.addTest(.{ .root_module = yix_lsp_module }));
    // E2E: pinned ZLS + scripted client;
    // excludes test-headless
    const yix_lsp_smoke = b.addSystemCommand(&.{ "python3", "tests/yix/lsp/smoke.py" });
    yix_lsp_smoke.addArtifactArg(yix_lsp_exe);
    yix_lsp_smoke.setCwd(b.path("."));
    yix_lsp_smoke.has_side_effects = true;
    yix_lsp_smoke.step.dependOn(&zls_install.step);
    yix_lsp_smoke.addFileArg(zls_binary);
    yix_lsp_smoke.setEnvironmentVariable("PATH", b.fmt("{s}{s}{s}", .{ std.fs.path.dirname(b.graph.zig_exe).?, if (b.graph.host.result.os.tag == .windows) ";" else ":", b.graph.environ_map.get("PATH") orelse "" }));
    b.step("yix-lsp-smoke", "End-to-end yix-lsp check against a real ZLS (hover / definition / completion / diagnostics)").dependOn(&yix_lsp_smoke.step);
    const yix_test_module = b.createModule(.{ .root_source_file = b.path("tests/yix/compiler_tests.zig"), .target = b.graph.host });
    yix_test_module.addImport("yix_compiler", yix_compiler_module);
    const yix_compiler_tests = b.addTest(.{ .root_module = yix_test_module });
    const run_yix_compiler_tests = b.addRunArtifact(yix_compiler_tests);
    run_yix_compiler_tests.setCwd(b.path(".")); // consistency tests read src/ui/view.zig
    b.step("test-yix-compiler", "Test YIX/YSS compilation and diagnostics").dependOn(&run_yix_compiler_tests.step);
    const test_yix_step = b.step("test-yix", "Test Yix compilation, golden output and generated UI behavior");
    test_yix_step.dependOn(&run_yix_compiler_tests.step);
    test_yix_step.dependOn(&yix_lsp_tests.step);
    // Deterministic protocol regressions use a ZLS stub, so no installed ZLS is required.
    const yix_lsp_versions = b.addSystemCommand(&.{ "python3", "tests/yix/lsp/review_versions.py" });
    yix_lsp_versions.addArtifactArg(yix_lsp_exe);
    yix_lsp_versions.addArtifactArg(yix_exe);
    yix_lsp_versions.setCwd(b.path("."));
    yix_lsp_versions.has_side_effects = true;
    test_yix_step.dependOn(&yix_lsp_versions.step);
    const yix_lsp_exit = b.addSystemCommand(&.{ "python3", "tests/yix/lsp/exit_lifecycle.py" });
    yix_lsp_exit.addArtifactArg(yix_lsp_exe);
    yix_lsp_exit.setCwd(b.path("."));
    yix_lsp_exit.has_side_effects = true;
    test_yix_step.dependOn(&yix_lsp_exit.step);
    const yix_zls_selection = b.addSystemCommand(&.{ "python3", "tests/yix/lsp/zls_selection.py" });
    yix_zls_selection.addArtifactArg(yix_lsp_exe);
    yix_zls_selection.has_side_effects = true;
    test_yix_step.dependOn(&yix_zls_selection.step);
    const yix_cli_output = b.addSystemCommand(&.{ "python3", "tests/yix/cli_output.py" });
    yix_cli_output.addArtifactArg(yix_exe);
    yix_cli_output.setCwd(b.path("."));
    yix_cli_output.has_side_effects = true;
    test_yix_step.dependOn(&yix_cli_output.step);

    const yix_cli_tests = b.addRunArtifact(b.addTest(.{ .root_module = yix_exe.root_module }));
    yix_cli_tests.setCwd(b.path("."));
    test_yix_step.dependOn(&yix_cli_tests.step);

    const evidence_validator_module = b.createModule(.{
        .root_source_file = b.path("tools/evidence_manifest_validator.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    const evidence_validator = b.addExecutable(.{
        .name = "evidence-manifest-validator",
        .root_module = evidence_validator_module,
    });
    const run_evidence_validator = b.addRunArtifact(evidence_validator);
    run_evidence_validator.addPassthruArgs();
    const evidence_validator_step = b.step("evidence-validate", "Validate a gate evidence manifest and its status invariants");
    evidence_validator_step.dependOn(&run_evidence_validator.step);

    const release_candidate_validator_module = b.createModule(.{
        .root_source_file = b.path("tools/release_candidate_validator.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    });
    const release_candidate_validator = b.addExecutable(.{
        .name = "release-candidate-validator",
        .root_module = release_candidate_validator_module,
    });
    const run_release_candidate_validator = b.addRunArtifact(release_candidate_validator);
    run_release_candidate_validator.addPassthruArgs();
    const release_candidate_validator_step = b.step(
        "release-candidate-validate",
        "Fail closed unless the complete clean-revision macOS candidate matrix is present",
    );
    release_candidate_validator_step.dependOn(&run_release_candidate_validator.step);

    // Application graph shared by macOS Metal and Linux Vulkan.
    if (target.result.os.tag == .macos or target.result.os.tag == .linux) {
        const gpu_module = b.createModule(.{
            .root_source_file = b.path("src/gpu/gpu.zig"),
            .target = target,
            .optimize = optimize,
        });
        gpu_module.addImport("build_options", build_options_module);
        if (target.result.os.tag == .linux) gpu_module.addImport("vulkan_ui_shaders", ui_shaders_module);

        const render_module = b.createModule(.{
            .root_source_file = b.path("src/render/render.zig"),
            .target = target,
            .optimize = optimize,
        });
        render_module.addImport("gpu", gpu_module);
        render_module.addImport("text", text_module);
        render_module.addImport("text_primitives", text_packages.primitives);
        render_module.addImport("trace", trace_module);
        render_module.addImport("icon_ir", icon_ir_module);
        render_module.addImport("svg_safety", svg_safety_module);
        // svg: module dependency, not relative imports. svg.zig is independent
        // module root; relative imports cause "file exists in modules" error.
        // Downstream generators reuse this structure.
        render_module.addImport("svg", svg_raster_module);

        // Use addModule not createModule: allows downstream consumers to fetch via
        // dep.module("ui") / dep.module("zenit_app"). Other internal modules
        // (gpu / render / system_sdk / text) remain private.
        const ui_module = b.addModule("ui", .{
            .root_source_file = twins.path("src/ui/ui.zig"),
            .target = target,
            .optimize = optimize,
        });
        ui_module.addImport("zenit_style_values", style_values_module);
        ui_module.addImport("zenit_theme_provider", default_theme);
        ui_module.addImport("build_options", build_options_module);
        if (dev_preview) {
            ui_module.addImport("zenit_yss_compiler", runtime_yss);
            ui_module.addImport("zenit_token_resolver", runtime_tokens);
            ui_module.addImport("zenit_token_model", runtime_token_model);
        }
        ui_module.addImport("system_sdk", system_sdk_module);
        ui_module.addImport("icon_ir", icon_ir_module);
        ui_module.addImport("zenit_icons", icons_module);
        ui_module.addImport("zenit_system_icons", system_icons_module);
        ui_module.addImport("text_core", text_core_module);
        ui_module.addImport("trace", trace_module);
        ui_module.addImport("platform", platform_module);
        ui_module.addImport("i18n", i18n_module);
        // v0.5 §5: cx.shapeText calls text.TextShaper.shape() for GlyphRun;
        // ShapingCache replaces ASCII-first measure path. ui_module must expose
        // text module (CoreText/HarfBuzz bridge); all consumers (ui_test,
        // ui_core_tests, bench, app) link text + CoreText bridge.
        ui_module.addImport("text", text_module);
        ui_module.addImport("svg_safety", svg_safety_module);
        // Custom bitmap cursors: ui/core.zig rasterizes SVG to RGBA via
        // svg.rasterize, passes to system_sdk.
        ui_module.addImport("svg", svg_raster_module);

        wireUiPackages(b, ui_module, text_packages, true);
        const core_module = ui_module.import_table.get("core").?;
        const wasm_gate = addWasmGate(b, core_module);
        {
            const web_optimize: std.builtin.OptimizeMode = if (b.option(bool, "web-safe", "Build Web DOM host wasm with safety checks (ReleaseSafe)") orelse false) .ReleaseSafe else .ReleaseSmall;
            const install_web_runtime = b.addInstallDirectory(.{ .source_dir = b.path("web/runtime"), .install_dir = .prefix, .install_subdir = "web/runtime" });
            const install_web_atoms = b.addInstallFile(webAtomsCss(b, b, core_module, null), "web/runtime/zenit-atoms.css");
            const demo = addWebWasm(b, ui_module, "web-dom-demo", "examples/web_dom/app.zig", web_optimize);
            const gpu_demo = addWebWasm(b, ui_module, "web-gpu-demo", "examples/web_gpu/app.zig", web_optimize);
            const core_demo = webCoreExecutable(b, b, core_module, "web-core-demo", b.path("examples/web_core/app.zig"), web_optimize);
            const core_step = b.step("web-core-demo", "Build the core-only browser counter (DOM and Canvas)");
            core_step.dependOn(&b.addInstallArtifact(core_demo, .{ .dest_dir = .{ .override = .{ .custom = "web/web_core" } } }).step);
            core_step.dependOn(&b.addInstallFile(b.path("examples/web_core/index.html"), "web/web_core/index.html").step);
            core_step.dependOn(&install_web_runtime.step);
            core_step.dependOn(&install_web_atoms.step);

            addCoreGraphCheck(b, wasm_gate, core_demo.root_module);
            addWebGraphReport(b, wasm_gate, &.{ core_demo, demo, gpu_demo });
            const wasm_sizes = b.addSystemCommand(&.{"node"});
            wasm_sizes.addFileArg(b.path("scripts/measure_web_wasm.mjs"));
            for ([_]*std.Build.Step.Compile{ core_demo, demo, gpu_demo }) |binary| wasm_sizes.addFileArg(binary.getEmittedBin());
            wasm_gate.dependOn(&wasm_sizes.step);

            for ([_]*std.Build.Step.Compile{ demo, gpu_demo, core_demo }) |web_demo| {
                const check_demo_imports = b.addSystemCommand(&.{"node"});
                check_demo_imports.addFileArg(b.path("scripts/check_web_dom_imports.mjs"));
                check_demo_imports.addFileArg(web_demo.getEmittedBin());
                wasm_gate.dependOn(&check_demo_imports.step);
            }
            const replay_contract = b.addSystemCommand(&.{"node"});
            replay_contract.addFileArg(b.path("scripts/check_web_replay.test.mjs"));
            wasm_gate.dependOn(&replay_contract.step);
            const glass_reuse_contract = b.addSystemCommand(&.{"node"});
            glass_reuse_contract.addFileArg(b.path("scripts/check_web_glass_reuse.test.mjs"));
            wasm_gate.dependOn(&glass_reuse_contract.step);

            const step = b.step("web-dom-demo", "Build the Web DOM host demo (wasm + JS runtime) into zig-out/web/web_dom");
            step.dependOn(&b.addInstallArtifact(demo, .{ .dest_dir = .{ .override = .{ .custom = "web/web_dom" } } }).step);
            step.dependOn(&install_web_runtime.step);
            step.dependOn(&install_web_atoms.step);
            step.dependOn(&b.addInstallFile(b.path("examples/web_dom/index.html"), "web/web_dom/index.html").step);
            const demo_styles = b.createModule(.{ .root_source_file = b.path("examples/web_dom/styles.zig"), .target = target, .optimize = optimize });
            demo_styles.addImport("ui", ui_module);
            const demo_css = webCssImpl(b, b, ui_module, .{ .styles = demo_styles, .prefix = "S" }, null);
            step.dependOn(&b.addInstallFile(demo_css, "web/web_dom/styles.css").step);

            const gpu_step = b.step("web-gpu-demo", "Build the full-viewport Canvas demo into zig-out/web/web_gpu");
            gpu_step.dependOn(&b.addInstallArtifact(gpu_demo, .{ .dest_dir = .{ .override = .{ .custom = "web/web_gpu" } } }).step);
            gpu_step.dependOn(&b.addInstallFile(b.path("examples/web_gpu/index.html"), "web/web_gpu/index.html").step);
            gpu_step.dependOn(&install_web_runtime.step);
            gpu_step.dependOn(&install_web_atoms.step);

            const replay_probe = b.addSystemCommand(&.{"node"});
            replay_probe.addFileArg(b.path("scripts/check_web_replay.mjs"));
            replay_probe.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web" } });
            replay_probe.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web-replay" } });
            replay_probe.step.dependOn(step);
            replay_probe.step.dependOn(gpu_step);

            const gpu_smoke = b.addSystemCommand(&.{"node"});
            gpu_smoke.addFileArg(b.path("examples/web_gpu/e2e/smoke.mjs"));
            gpu_smoke.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web" } });
            gpu_smoke.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web-gpu-e2e" } });
            gpu_smoke.step.dependOn(&replay_probe.step);

            const dom_smoke = b.addSystemCommand(&.{"node"});
            dom_smoke.addFileArg(b.path("examples/web_dom/e2e/smoke.mjs"));
            dom_smoke.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web" } });
            dom_smoke.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web-e2e" } });
            dom_smoke.step.dependOn(&gpu_smoke.step);
            const core_smoke = b.addSystemCommand(&.{"node"});
            core_smoke.addFileArg(b.path("examples/web_core/e2e/smoke.mjs"));
            core_smoke.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web" } });
            core_smoke.addFileArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web-core-e2e" } });
            core_smoke.step.dependOn(core_step);
            b.step("test-web-core", "Verify the core-only DOM and Canvas demo in Chrome").dependOn(&core_smoke.step);
            const browser_smoke = b.step("test-web-gpu", "Verify Web DOM and Canvas replay, pixels, and input in Chrome");
            browser_smoke.dependOn(&dom_smoke.step);
            browser_smoke.dependOn(&core_smoke.step);

            // Storybook in the browser: same mountUI/stories as native (examples/storybook/web_main.zig).
            const sb_target = webTarget(b);
            const sb_ui = webUiModule(b, ui_module, sb_target, web_optimize);
            const sb_root = b.createModule(.{ .root_source_file = b.path("examples/storybook/web_main.zig"), .target = sb_target, .optimize = web_optimize });
            sb_root.addImport("ui", sb_ui);
            const sb_app = b.createModule(.{ .root_source_file = b.path("src/web_app/app.zig"), .target = sb_target, .optimize = web_optimize });
            sb_app.addImport("ui", sb_ui);
            if (sb_ui.import_table.get("system_sdk")) |sdk| sb_app.addImport("system_sdk", sdk);
            sb_root.addImport("zenit_app", sb_app);
            sb_root.addOptions("storybook_options", storybook_options);
            if (sb_ui.import_table.get("zenit_environment")) |env| sb_root.addImport("zenit_environment", env);
            const sb = webExecutable(b, "storybook", sb_root);
            const sb_step = b.step("web-storybook", "Build the zenit Storybook for the Web DOM host into zig-out/web/storybook");
            sb_step.dependOn(&b.addInstallArtifact(sb, .{ .dest_dir = .{ .override = .{ .custom = "web/storybook" } } }).step);
            sb_step.dependOn(&install_web_runtime.step);
            sb_step.dependOn(&install_web_atoms.step);
            sb_step.dependOn(&b.addInstallFile(b.path("examples/storybook/web_index.html"), "web/storybook/index.html").step);
            const sb_nav = b.addSystemCommand(&.{"node"});
            sb_nav.addFileArg(b.path("e2e/web-storybook-nav.smoke.mjs"));
            sb_nav.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = "web" } });
            sb_nav.step.dependOn(sb_step);
            b.step("test-web-storybook", "Mount every story of the Web Storybook in Chrome; fail on a page error or a deep wasm stack").dependOn(&sb_nav.step);
        }

        @import("tools/layout_css_conformance/build.zig").add(b, core_module, addCoreTextBridge);

        // .yss schema (properties / enum values / default theme tokens) generated
        // from ui style type reflection and committed. Shared with .yss compiler
        // and yix-lsp. gen-yss-schema regenerates; check-yss-schema verifies
        // (included in test-headless).
        const yss_schema_exe = b.addExecutable(.{ .name = "yss-schema", .root_module = b.createModule(.{ .root_source_file = b.path("tools/yss_schema.zig"), .target = target, .optimize = .debug }) });
        yss_schema_exe.root_module.addImport("ui", ui_module);
        const yss_schema_args = [_][]const u8{ "src/yix/style_schema_generated.zig", "src/ui/core/types.zig", "src/ui/core/builders.zig" };
        const gen_yss_schema_run = b.addRunArtifact(yss_schema_exe);
        gen_yss_schema_run.setCwd(b.path("."));
        gen_yss_schema_run.addArg("gen");
        gen_yss_schema_run.addArgs(&yss_schema_args);
        gen_yss_schema_run.has_side_effects = true;
        b.step("gen-yss-schema", "Regenerate src/yix/style_schema_generated.zig from the ui style types").dependOn(&gen_yss_schema_run.step);
        const check_yss_schema_run = b.addRunArtifact(yss_schema_exe);
        check_yss_schema_run.setCwd(b.path("."));
        check_yss_schema_run.addArg("check");
        check_yss_schema_run.addArgs(&yss_schema_args);
        check_yss_schema_run.has_side_effects = true;
        b.step("check-yss-schema", "Fail when src/yix/style_schema_generated.zig is stale relative to the ui style types").dependOn(&check_yss_schema_run.step);

        const example_ui = cloneUi(b, ui_module);
        wireThemeProvider(example_ui, example_theme);
        // Application theme layers, consumed: a ui wired to default.json + tests/tokens/app_overlay.json,
        // a .yss recipe that names the overlay's tokens (compiled by the yix CLI into the cache; the
        // fixture is `.yss.in` so repository-wide .yss gates, which use the default theme, skip it).
        const layered_theme = b.createModule(.{ .root_source_file = layered_theme_src, .target = target, .optimize = optimize });
        const layered_ui = cloneUi(b, ui_module);
        wireThemeProvider(layered_ui, layered_theme);
        const layer_probe_yss = b.addWriteFiles().addCopyFile(b.path("tests/tokens/layer_probe.yss.in"), "layer_probe.yss");
        const layer_probe_run = b.addRunArtifact(yix_exe);
        layer_probe_run.addFileArg(layer_probe_yss);
        const layer_probe = b.createModule(.{ .root_source_file = layer_probe_run.addOutputFileArg("layer_probe.zig"), .target = target, .optimize = optimize });
        layer_probe.addImport("ui", layered_ui);
        const layer_ui_tests = b.addTest(.{ .name = "theme-layer-ui", .root_module = b.createModule(.{ .root_source_file = b.path("tests/tokens/layer_ui_tests.zig"), .target = target, .optimize = optimize }) });
        layer_ui_tests.root_module.addImport("ui", layered_ui);
        layer_ui_tests.root_module.addImport("layer_probe", layer_probe);
        addCoreTextBridge(b, layer_ui_tests);
        test_tokens.dependOn(&b.addRunArtifact(layer_ui_tests).step);
        // LP2 has a separate dev graph so ordinary release tests still prove erasure.
        const lp2_options = b.addOptions();
        lp2_options.addOption(bool, "dev_preview", true);
        lp2_options.addOption(bool, "lp2_gate", true);
        lp2_options.addOption(bool, "test_mode", false);
        lp2_options.addOption(bool, "engine_diagnostics", false);
        lp2_options.addOption(u16, "e2e_port", e2e_port);
        lp2_options.addOption([]const u8, "gpu_backend", gpu_backend);
        const lp2_graph = previewTestUi(b, example_ui, text_packages);
        const lp2_ui = lp2_graph.root;
        lp2_ui.addImport("build_options", lp2_options.createModule());
        copyImports(lp2_graph.facade, lp2_ui, &.{"build_options"});
        lp2_ui.addImport("zenit_yss_compiler", runtime_yss);
        lp2_ui.addImport("zenit_token_resolver", runtime_tokens);
        lp2_ui.addImport("zenit_token_model", runtime_token_model);
        const lp2_sources = @import("tools/style_reload_sources.zig").sources;
        // Repository fixtures belong to the test adapter, never UI's import surface.
        const lp2_fixtures = b.createModule(.{ .root_source_file = b.path("tools/style_reload_fixtures.zig"), .target = target, .optimize = optimize });
        lp2_ui.addImport("lp2_fixtures", lp2_fixtures);
        for (lp2_sources, 0..) |path, i| {
            if (std.mem.startsWith(u8, path, "src/ui/")) continue;
            const parent = std.fs.path.dirname(path).?;
            const twin = b.fmt("{s}/_{s}.zig", .{ parent, std.fs.path.basename(path) });
            const fixture = b.createModule(.{ .root_source_file = twins.path(twin), .target = target, .optimize = optimize });
            fixture.addImport("ui", lp2_graph.facade);
            lp2_fixtures.addImport(b.fmt("lp2_fixture_{d}", .{i}), fixture);
            const source_options = b.addOptions();
            const bytes = b.root.root_dir.handle.readFileAlloc(b.graph.io, b.pathJoin(&.{ b.root.sub_path, path }), b.allocator, .limited(8 * 1024 * 1024)) catch @panic("read LP2 fixture");
            source_options.addOption([]const u8, "bytes", bytes);
            lp2_fixtures.addImport(b.fmt("lp2_source_{d}", .{i}), source_options.createModule());
        }
        const lp2_theme_source = b.addOptions();
        lp2_theme_source.addOption([]const u8, "bytes", b.root.root_dir.handle.readFileAlloc(b.graph.io, b.pathJoin(&.{ b.root.sub_path, "examples/theme.json" }), b.allocator, .limited(8 * 1024 * 1024)) catch @panic("read theme fixture"));
        lp2_fixtures.addImport("lp2_theme_source", lp2_theme_source.createModule());
        const lp2_tests = b.addTest(.{ .name = "style-reload-gate", .root_module = lp2_ui, .filters = &.{"LP2"} });
        addCoreTextBridge(b, lp2_tests);
        const lp2_step = b.step("test-style-reload", "L1 IR differential, rollback, lifecycle and mutation regressions");
        const lp2_controller = b.addSystemCommand(&.{ "python3", "scripts/run_style_reload_gate.py" });
        lp2_controller.setCwd(b.path("."));
        lp2_controller.addArtifactArg(lp2_tests);
        lp2_step.dependOn(&lp2_controller.step);
        const lp2_manifest = b.addSystemCommand(&.{ "python3", "scripts/gen_style_reload_manifest.py", "--check" });
        lp2_manifest.setCwd(b.path("."));
        lp2_manifest.has_side_effects = true;
        lp2_step.dependOn(&lp2_manifest.step);
        const lp4_options = b.addOptions();
        lp4_options.addOption(bool, "dev_preview", true);
        lp4_options.addOption(bool, "lp4_gate", true);
        lp4_options.addOption(bool, "test_mode", false);
        lp4_options.addOption(bool, "engine_diagnostics", false);
        const lp4_graph = previewTestUi(b, example_ui, text_packages);
        const lp4_ui = lp4_graph.root;
        lp4_ui.addImport("zenit_yss_compiler", runtime_yss);
        lp4_ui.addImport("zenit_token_resolver", runtime_tokens);
        lp4_ui.addImport("zenit_token_model", runtime_token_model);
        lp4_ui.addImport("build_options", lp4_options.createModule());
        copyImports(lp4_graph.facade, lp4_ui, &.{"build_options"});
        const lp4_fixture = b.createModule(.{ .root_source_file = twins.path("examples/template_probe/fixture.zig"), .target = target, .optimize = optimize });
        lp4_fixture.addImport("ui", lp4_graph.facade);
        lp4_ui.addImport("lp4_fixture", lp4_fixture);
        const lp4_tests = b.addTest(.{ .name = "template-reload-gate", .root_module = lp4_ui, .filters = &.{"LP4"} });
        addCoreTextBridge(b, lp4_tests);
        const lp4_controller = b.addSystemCommand(&.{ "python3", "scripts/run_template_reload_gate.py" });
        lp4_controller.setCwd(b.path("."));
        lp4_controller.addArtifactArg(lp4_tests);
        lp4_controller.has_side_effects = true;
        const lp4_step = b.step("test-template-reload", "Gate conservative template classification, atomic rollback and setup retention");
        lp4_step.dependOn(&lp4_controller.step);
        const lp4_contract = b.addSystemCommand(&.{ "python3", "scripts/test_template_reload_gate.py" });
        lp4_contract.setCwd(b.path("."));
        lp4_contract.has_side_effects = true;
        lp4_step.dependOn(&lp4_contract.step);
        const lp4_launcher = b.addSystemCommand(&.{ "python3", "scripts/test_template_reload_launcher.py" });
        lp4_launcher.setCwd(b.path("."));
        lp4_launcher.has_side_effects = true;
        lp4_step.dependOn(&lp4_launcher.step);
        const hit_translation_bench_root = b.createModule(.{ .root_source_file = b.path("tools/hit_translation_bench.zig"), .target = target, .optimize = optimize });
        hit_translation_bench_root.addImport("ui", ui_module);
        const hit_translation_bench = b.addExecutable(.{ .name = "hit-translation-bench", .root_module = hit_translation_bench_root });
        addCoreTextBridge(b, hit_translation_bench);
        b.step("hit-translation-bench", "Build headless S4 hit-index translate benchmark (use -Doptimize=ReleaseFast)").dependOn(&b.addInstallArtifact(hit_translation_bench, .{}).step);
        inline for (.{ .{ "s4-frame-bench", "tools/s4_frame_bench.zig" }, .{ "s1-list-bench", "tools/s1_list_bench.zig" } }) |bench| {
            const bench_root = b.createModule(.{ .root_source_file = b.path(bench[1]), .target = target, .optimize = optimize });
            bench_root.addImport("ui", ui_module);
            const bench_exe = b.addExecutable(.{ .name = bench[0], .root_module = bench_root });
            addCoreTextBridge(b, bench_exe);
            b.step(bench[0], "Headless frame benchmark (use -Doptimize=ReleaseFast)").dependOn(&b.addInstallArtifact(bench_exe, .{}).step);
        }
        const yix_counter_module = b.createModule(.{ .root_source_file = twins.path("examples/yix_counter/_counter.yix.zig"), .target = target, .optimize = optimize });
        yix_counter_module.addImport("ui", example_ui);
        const yix_runtime_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = twins.path("tests/yix/runtime_tests.zig"), .target = target, .optimize = optimize }) });
        yix_runtime_tests.root_module.addImport("ui", example_ui);
        // Example yix_counter outside test dir (uses named module); sibling
        // stories import twins directly.
        yix_runtime_tests.root_module.addImport("yix_counter", yix_counter_module);
        const yix_recipe_dims_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_recipe_dims.yix.zig"), .target = target, .optimize = optimize });
        yix_recipe_dims_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_recipe_dims", yix_recipe_dims_module);
        const yix_popups_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_popups.yix.zig"), .target = target, .optimize = optimize });
        yix_popups_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_popups", yix_popups_module);
        const yix_looks_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_looks.yix.zig"), .target = target, .optimize = optimize });
        yix_looks_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_looks", yix_looks_module);
        const yix_subtree_order_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_subtree_order.yix.zig"), .target = target, .optimize = optimize });
        yix_subtree_order_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_subtree_order", yix_subtree_order_module);
        const yix_parts_exprs_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_parts_exprs.yix.zig"), .target = target, .optimize = optimize });
        yix_parts_exprs_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_parts_exprs", yix_parts_exprs_module);
        const yix_builder_values_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_builder_values.yix.zig"), .target = target, .optimize = optimize });
        yix_builder_values_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_builder_values", yix_builder_values_module);
        const yix_chrome_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_chrome.yix.zig"), .target = target, .optimize = optimize });
        yix_chrome_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_chrome", yix_chrome_module);
        const yix_focus_within_module = b.createModule(.{ .root_source_file = twins.path("tests/yix_runtime/_focus_within.yix.zig"), .target = target, .optimize = optimize });
        yix_focus_within_module.addImport("ui", example_ui);
        yix_runtime_tests.root_module.addImport("yix_focus_within", yix_focus_within_module);
        addCoreTextBridge(b, yix_runtime_tests);
        const run_yix_runtime_tests = b.addRunArtifact(yix_runtime_tests);
        test_yix_step.dependOn(&run_yix_runtime_tests.step);
        // This is the initial ownership gate, not the LP3 equivalence gate.
        // Require completed named cases in addition to the test process status.
        const component_view_controller = b.addSystemCommand(&.{ "python3", "scripts/run_component_view_gate.py" });
        component_view_controller.setCwd(b.path("."));
        component_view_controller.has_side_effects = true;
        component_view_controller.addArtifactArg(yix_runtime_tests);
        const component_view_contract = b.addSystemCommand(&.{ "python3", "scripts/test_component_view_gate.py" });
        component_view_contract.setCwd(b.path("."));
        component_view_contract.has_side_effects = true;
        const component_view_step = b.step("test-component-view", "Gate Yix setup/view ownership, rollback and required regression coverage");
        component_view_step.dependOn(&component_view_controller.step);
        component_view_step.dependOn(&component_view_contract.step);
        const root_host_audit = b.addSystemCommand(&.{ "python3", "scripts/gen_template_manifest.py", "--check-hosts" });
        root_host_audit.setCwd(b.path("."));
        root_host_audit.has_side_effects = true;
        component_view_step.dependOn(&root_host_audit.step);

        const lp3_controller = b.addSystemCommand(&.{ "python3", "scripts/run_template_equivalence_gate.py" });
        lp3_controller.setCwd(b.path("."));
        lp3_controller.has_side_effects = true;
        const lp3_generation_controller = b.addSystemCommand(&.{ "python3", "scripts/run_template_equivalence_gate.py" });
        lp3_generation_controller.setCwd(b.path("."));
        lp3_generation_controller.has_side_effects = true;
        lp3_generation_controller.step.dependOn(&gen_yix_run.step);
        var previous_lp3_compile: ?*std.Build.Step = null;
        for ([_]bool{ false, true }) |lp3_preview| {
            const lp3_options = b.addOptions();
            lp3_options.addOption(bool, "dev_preview", lp3_preview);
            lp3_options.addOption(bool, "lp3_gate", true);
            lp3_options.addOption(bool, "test_mode", false);
            lp3_options.addOption(bool, "engine_diagnostics", false);
            lp3_options.addOption(u16, "e2e_port", e2e_port);
            lp3_options.addOption([]const u8, "gpu_backend", gpu_backend);
            const lp3_graph = previewTestUi(b, example_ui, text_packages);
            const lp3_ui = lp3_graph.root;
            lp3_ui.addImport("build_options", lp3_options.createModule());
            copyImports(lp3_graph.facade, lp3_ui, &.{"build_options"});
            if (lp3_preview) {
                lp3_ui.addImport("zenit_yss_compiler", runtime_yss);
                lp3_ui.addImport("zenit_token_resolver", runtime_tokens);
                lp3_ui.addImport("zenit_token_model", runtime_token_model);
            }
            const lp3_fixtures = b.createModule(.{ .root_source_file = b.path("tools/template_equivalence_sources.zig"), .target = target, .optimize = optimize });
            lp3_ui.addImport("lp3_fixtures", lp3_fixtures);
            const lp3_sources = @import("tools/template_equivalence_sources.zig").sources;
            for (lp3_sources, 0..) |source, index| {
                // This LSP fixture deliberately uses a relative ui import outside a
                // build graph. Rewire only that import for the shared test module;
                // do not instantiate a second copy of the retained UI runtime.
                const fixture_source = if (std.mem.eql(u8, source, "tests/yix/lsp/_fixture.yix.zig")) blk: {
                    // Read after generation, not while configuring the build:
                    // gen-yix and this gate may run in the same invocation.
                    const adapter_script =
                        \\import pathlib, sys
                        \\data = pathlib.Path(sys.argv[1]).read_bytes()
                        \\old = b'@import("../../../src/ui/ui.zig")'
                        \\assert data.count(old) == 1, 'unexpected LSP fixture import'
                        \\pathlib.Path(sys.argv[2]).write_bytes(data.replace(old, b'@import("ui")'))
                    ;
                    const adapter = b.addSystemCommand(&.{ "python3", "-c", adapter_script });
                    const translated = translateYix(b, yix_exe, b.path("tests/yix/lsp/fixture.yix"), "fixture.zig");
                    adapter.addFileArg(translated);
                    break :blk adapter.addOutputFileArg("lp3_lsp_fixture.zig");
                } else twins.path(source);
                const fixture = b.createModule(.{ .root_source_file = fixture_source, .target = target, .optimize = optimize });
                fixture.addImport("ui", lp3_graph.facade);
                lp3_fixtures.addImport(b.fmt("lp3_fixture_{d}", .{index}), fixture);
            }
            const lp3_tests = b.addTest(.{ .name = if (lp3_preview) "template-equivalence-preview" else "template-equivalence-release", .root_module = lp3_ui, .filters = &.{"LP3 template"} });
            addCoreTextBridge(b, lp3_tests);
            if (previous_lp3_compile) |previous| lp3_tests.step.dependOn(previous);
            previous_lp3_compile = &lp3_tests.step;
            lp3_controller.addArtifactArg(lp3_tests);
            lp3_generation_controller.addArtifactArg(lp3_tests);
        }
        const lp3_contract = b.addSystemCommand(&.{ "python3", "scripts/test_template_equivalence_gate.py" });
        lp3_contract.setCwd(b.path("."));
        lp3_contract.has_side_effects = true;
        const template_equivalence_step = b.step("test-template-equivalence", "Compare all Yix fixtures using nine semantic projections, layers and lifecycle");
        template_equivalence_step.dependOn(&lp3_controller.step);
        template_equivalence_step.dependOn(&lp3_contract.step);
        template_equivalence_step.dependOn(&check_yix_run.step);
        // Explicitly destructive regeneration acceptance is separate from the
        // ordinary read-only check. Its adapter consumes a declared generated
        // output, never a sibling path opened by the cache before generation.
        const generation_check = b.addRunArtifact(yix_exe);
        generation_check.setCwd(b.path("."));
        generation_check.addArg("check");
        generation_check.addArgs(&yix_source_roots);
        generation_check.has_side_effects = true;
        generation_check.step.dependOn(&gen_yix_run.step);
        const generation_step = b.step("test-template-generation", "Regenerate a missing twin and verify isolated cached fixtures");
        generation_step.dependOn(&lp3_generation_controller.step);
        generation_step.dependOn(&generation_check.step);
        generation_step.dependOn(&lp3_contract.step);

        // Executable/object compilation has builtin.is_test=false. Test builds
        // alone cannot prove the reconstruction API is erased from normal use.
        if (!dev_preview) {
            const release_rebuild = b.addObject(.{
                .name = "component-view-release-error",
                .root_module = b.createModule(.{ .root_source_file = b.path("tests/css_errors/component_view_rebuild_release.zig"), .target = target, .optimize = optimize }),
            });
            release_rebuild.root_module.addImport("ui", ui_module);
            release_rebuild.expect_errors = .{ .contains = "component view rebuilding is available only in tests or dev preview" };
            component_view_step.dependOn(&release_rebuild.step);
        }

        const css_errors_step = b.step("test-css-errors", "Check object recipe compile-time diagnostics");
        const css_error_cases = .{
            .{ "duplicate_color_alias", "ui.css: .color and .text_color name the same property; specify only one" },
            .{ "cva_unknown_compound", "ui.cva .compound: no variant .missing" },
            .{ "cva_nested_compound_condition", "ui.cva .compound: condition ._focus cannot be nested inside another condition" },
            .{ "recipe_text_condition", "ui.cva / ui.sva on text: conditions apply to boxes; use a variant for text state" },
            .{ "recipe_text_layout", "ui.css: a text style has no field .padding (layout fields such as .gap / .padding belong on a box)" },
            .{ "recipe_text_derived", "ui.sva on text: derived supplies box geometry; omit this text slot from derived" },
            .{ "token_wrong_category", "ui.css: expected space token, got color" },
            .{ "typography_on_box", "ui.css: a box style has no field .typography" },
            .{ "sva_unknown_slot", "ui.sva: undeclared slot .missing" },
            .{ "sva_unknown_default", "ui.sva .defaults: no variant .missing" },
            .{ "sva_unknown_compound", "ui.sva .compound: no variant .missing" },
            .{ "sva_duplicate_slot", "ui.sva: duplicate slot .root" },
            .{ "box_disabled_no_state", "ui.view: the style uses condition ._disabled (YSS :disabled), but this element gives it no state; set a11y.disabled or state={.{ .disabled = … }} (bool or a bool source) on the element" },
            .{ "template_attrs_shadow", "Yix template: the component also declares a parameter .style, but `style` on a component element is applied to its root node, so the parameter can never be set from a template. Rename the component parameter" },
            .{ "icon_color_and_tint", "ui.view.icon: the style sets icon-color and the element also has tint=; give the icon color in one place" },
            .{ "text_when_box_fields", "ui.view.text: v.when(…) on text can only switch text fields; put conditional box fields (padding, background …) in box=" },
            .{ "transition_unknown_word", "transition \"background quik ease-out\": `quik` is neither a duration (200ms, 0.2s, a duration token such as fast) nor an easing" },
            .{ "parts_missing_dimension", "ui.view.slotParts: missing dimension .size — give every dimension of the recipe (write the default explicitly)" },
            .{ "signal_mutable_slice", "a signal / Model of a mutable slice []u8 is not supported; use []const u8 (the signal keeps its own copy)" },
            .{ "text_child_reactive_label", "Yix: this component takes its text as the `label` parameter, which needs static text; use label={source} for reactive text" },
            .{ "event_prop_literal", "Yix: .on_click of this component is an event; give it a statement such as `{save()}` or `{n += 1}`, not a literal value" },
            .{ "value_prop_statement", "Yix: .block of this component takes a value, not an event; pass a value expression (statements like `x = 1` or `save()` only go to Handler parameters)" },
            .{ "button_children", "has no children slot; pass its content through its parameters (W.Button: label / iconAsset), or use a slotted component (W.Pressable: a look-less clickable row whose children are its content)" },
            .{ "props_source_to_value", "Props.count: the field is a plain i32 but receives a reactive source reactive.source.Source(i32) (a Yix attribute that reads a parameter or row variable); declare it ui.Source(i32) and read it with .peek() at mount or .get() in an effect" },
            .{ "props_plain_source_mismatch", "InputProps.width: this prop is a plain ?f32 (read once when the widget is built), but got a source of []const u8 (reactive.source.Source([]const u8))" },
            .{ "props_handler_to_value", ".on_pick: an event handler (Yix onX={…}) was passed, but the field is bool; declare it ?ui.Handler(T) (or ui.Handler(T) when required)" },
            .{ "props_camel_field", "has no field .field_id (it has .fieldId): a Yix attribute `fieldId` arrives as the snake_case field .field_id; name the Props field .field_id" },
            .{ "parts_source_not_string", "ui.view .parts.inner: expected a source of []const u8, got reactive.source.Source(i32)" },
            .{ "parts_test_id_not_string", "ui.view .test_id: expected a string or a source of []const u8, got reactive.source.Source(i32)" },
            .{ "parts_unexposed_part", "ui.view .parts.internal_only: parts_unexposed_part.Panel.Result does not expose public part .internal_only" },
            .{ "parts_disallowed_prop", "ui.view .parts.close_button: property .on_click is not permitted on part .close_button of modal.mod.ModalResult" },
            .{ "scroll_offset_not_f32", "ScrollAreaProps.scroll_y: expected a source of f32, got reactive.source.Source([]const u8) (value type []const u8)" },
            .{ "interp_reactive_field", "Yix {…}: the interpolated value is a reactive source (*reactive.signal.Signal([]const u8)), e.g. a signal field read through a parameter ({vm.title}); write {vm.title.get()} (tracked) or use a selector function" },
            .{ "look_transition", "declares a transition, which a look does not carry; put the transition in a style on the element (W.Button style=…)" },
            .{ "look_conditional_style", "ui.view.Look: a ConditionalStyle is too large to carry as a look; give the per-state values through the component's concrete style parameters (W.Button: baseStyle / hoverStyle / pressedStyle), or write the look as a YSS style or recipe" },
        };
        inline for (css_error_cases) |c| {
            const negative = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("tests/css_errors/" ++ c[0] ++ ".zig"), .target = target, .optimize = optimize }) });
            negative.root_module.addImport("ui", ui_module);
            negative.expect_errors = .{ .contains = c[1] };
            addCoreTextBridge(b, negative);
            css_errors_step.dependOn(&negative.step);
        }

        // E2E test harness module (linked into app when test_mode=true)
        const test_harness_module = b.createModule(.{
            .root_source_file = b.path("src/test_harness/mod.zig"),
            .target = target,
            .optimize = optimize,
        });
        test_harness_module.addImport("ui", ui_module);
        test_harness_module.addImport("build_options", build_options_module);

        const app_module = b.addModule("zenit_app", .{
            .root_source_file = b.path("src/zenit_app/app.zig"),
            .target = target,
            .optimize = optimize,
        });
        app_module.addImport("gpu", gpu_module);
        app_module.addImport("render", render_module);
        app_module.addImport("ui", ui_module);
        app_module.addImport("system_sdk", system_sdk_module);
        app_module.addImport("platform", platform_module);
        app_module.addImport("text", text_module);
        app_module.addImport("test_harness", test_harness_module);
        app_module.addImport("build_options", build_options_module);

        const example_harness = cloneModule(b, test_harness_module);
        example_harness.addImport("ui", example_ui);
        const example_app = cloneModule(b, app_module);
        example_app.addImport("ui", example_ui);
        example_app.addImport("test_harness", example_harness);

        // GPU abstraction tests
        const gpu_test_module = b.createModule(.{
            .root_source_file = b.path("src/gpu/gpu.zig"),
            .target = target,
            .optimize = optimize,
        });
        gpu_test_module.addImport("build_options", build_options_module);
        const gpu_tests = b.addTest(.{ .root_module = gpu_test_module });
        const run_gpu_tests = b.addRunArtifact(gpu_tests);
        const gpu_test_step = b.step("test-gpu", "Run GPU abstraction tests");
        gpu_test_step.dependOn(&run_gpu_tests.step);

        // render module tests (damage-rect prescan and CPU-only tests).
        // SEPARATE root module required: addCSourceFile/linkFramework forward to the root;
        // reusing render_module injects the bridge .m twice into storybook etc.
        // (duplicate symbol error).
        const test_filter = b.option([]const u8, "test-filter", "Only run tests whose name contains this substring");
        const test_filters = if (test_filter) |f| b.dupeStrings(&.{f}) else &.{};
        // The largest suites run as this many parallel shards (addShardedTestRuns).
        // Shard count changes only wall time: every test runs once either way.
        const test_shards = b.option(u32, "test-shards", "Parallel shards for the largest test suites (default 8; 1 = one process per suite)") orelse 8;
        if (test_shards == 0) std.debug.panic("-Dtest-shards must be at least 1", .{});
        const render_test_module = b.createModule(.{
            .root_source_file = b.path("src/render/render.zig"),
            .target = target,
            .optimize = optimize,
        });
        render_test_module.addImport("gpu", gpu_module);
        render_test_module.addImport("text", text_module);
        render_test_module.addImport("text_primitives", text_packages.primitives);
        render_test_module.addImport("trace", trace_module);
        render_test_module.addImport("icon_ir", icon_ir_module);
        render_test_module.addImport("svg_safety", svg_safety_module);
        // svg module dependency same as render_module (icon_renderer imports svg)
        render_test_module.addImport("svg", svg_raster_module);
        const render_tests = b.addTest(.{ .root_module = render_test_module, .filters = test_filters });
        addCoreTextBridge(b, render_tests);
        render_tests.root_module.addCSourceFile(.{
            .file = b.path("native/macos/metal_bridge.m"),
            .flags = macosNativeFlags(b, b),
        });
        render_tests.root_module.linkFramework("Metal", .{});
        render_tests.root_module.linkFramework("QuartzCore", .{});
        render_tests.root_module.linkFramework("IOSurface", .{});
        const run_render_tests = b.addRunArtifact(render_tests);
        const render_test_step = b.step("test-render", "Run render module tests");
        render_test_step.dependOn(&run_render_tests.step);

        // Debug allocation poisoning can hide stale true flags on the partial
        // allocation failure path. Run the device-free planner regressions in
        // the production optimization mode as part of every render gate.
        const frame_damage_fast_tests = b.addTest(.{
            .name = "frame-damage-fast",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/render/frame_damage.zig"),
                .target = b.graph.host,
                .optimize = .fast,
            }),
        });
        const run_frame_damage_fast_tests = b.addRunArtifact(frame_damage_fast_tests);
        const frame_damage_fast_step = b.step("test-frame-damage-fast", "Run device-free frame damage regressions in production mode");
        frame_damage_fast_step.dependOn(&run_frame_damage_fast_tests.step);
        if (test_filter == null) render_test_step.dependOn(frame_damage_fast_step);

        const lcd_validation = b.addExecutable(.{
            .name = "zenit-text-dual-source-validation",
            .root_module = b.createModule(.{ .root_source_file = b.path("tools/windows_dual_source_validation_test.zig"), .target = b.graph.host, .optimize = .debug, .link_libc = true, .link_libcpp = true }),
        });
        lcd_validation.root_module.addCSourceFile(.{ .file = b.path("tools/windows_dual_source_validation_test.cpp"), .flags = &.{ "-std=c++17", "-DZENIT_TEST_ZIG_ENTRY=1" } });
        const run_lcd_validation = b.addRunArtifact(lcd_validation);
        b.step("test-text-dual-source", "Validate LCD secondary shader signatures on the host").dependOn(&run_lcd_validation.step);
        if (test_filter == null) render_test_step.dependOn(&run_lcd_validation.step);

        // Live-device Metal integration tests are a separate infrastructure
        // contract. They must never be hidden as SkipZigTest/no-op cases inside
        // the deterministic developer suite.
        const metal_preflight_module = b.createModule(.{
            .root_source_file = b.path("tools/metal_preflight.zig"),
            .target = target,
            .optimize = optimize,
        });
        metal_preflight_module.addImport("gpu", gpu_module);
        const metal_preflight = b.addExecutable(.{
            .name = "metal-preflight",
            .root_module = metal_preflight_module,
        });
        metal_preflight.root_module.addCSourceFile(.{
            .file = b.path("native/macos/metal_bridge.m"),
            .flags = macosNativeFlags(b, b),
        });
        metal_preflight.root_module.linkFramework("Metal", .{});
        // metal_bridge.m tags CPU patch surfaces with the layer's color space.
        metal_preflight.root_module.linkFramework("CoreGraphics", .{});
        metal_preflight.root_module.linkFramework("QuartzCore", .{});
        metal_preflight.root_module.linkFramework("IOSurface", .{});
        metal_preflight.root_module.linkFramework("Foundation", .{});
        metal_preflight.root_module.linkFramework("CoreFoundation", .{});
        const run_metal_preflight = b.addRunArtifact(metal_preflight);

        const metal_integration_module = b.createModule(.{
            .root_source_file = b.path("src/render/metal_integration_tests.zig"),
            .target = target,
            .optimize = optimize,
        });
        metal_integration_module.addImport("gpu", gpu_module);
        metal_integration_module.addImport("text", text_module);
        metal_integration_module.addImport("text_primitives", text_packages.primitives);
        metal_integration_module.addImport("trace", trace_module);
        // text_ink_tests drive the encoder's own text arm (command_encoder.zig).
        metal_integration_module.addImport("icon_ir", icon_ir_module);
        metal_integration_module.addImport("svg_safety", svg_safety_module);
        metal_integration_module.addImport("svg", svg_raster_module);
        const metal_integration_tests = b.addTest(.{
            .name = "metal-integration-tests",
            .root_module = metal_integration_module,
            .filters = test_filters,
        });
        addCoreTextBridge(b, metal_integration_tests);
        metal_integration_tests.root_module.addCSourceFile(.{
            .file = b.path("native/macos/metal_bridge.m"),
            .flags = macosNativeFlags(b, b),
        });
        metal_integration_tests.root_module.addCSourceFile(.{
            .file = b.path("native/macos/tests/fractional_drawable.m"),
            .flags = &.{"-fobjc-arc"},
        });
        metal_integration_tests.root_module.linkFramework("Cocoa", .{});
        metal_integration_tests.root_module.linkFramework("Metal", .{});
        metal_integration_tests.root_module.linkFramework("QuartzCore", .{});
        metal_integration_tests.root_module.linkFramework("IOSurface", .{});
        const run_metal_integration_tests = b.addRunArtifact(metal_integration_tests);
        if (b.option([]const u8, "glass-evidence-dir", "Export offscreen glass material QA images during test-metal")) |dir| {
            run_metal_integration_tests.setEnvironmentVariable("ZENIT_GLASS_EVIDENCE_DIR", dir);
        }
        if (b.option([]const u8, "glass-reference-shader", "Saved glass Metal shader for before/after material QA")) |path| {
            run_metal_integration_tests.setEnvironmentVariable("ZENIT_GLASS_REFERENCE_SHADER", path);
        }
        run_metal_integration_tests.step.dependOn(&run_metal_preflight.step);
        const metal_integration_step = b.step("test-metal", "Run tests that require a live Metal device");
        metal_integration_step.dependOn(&run_metal_integration_tests.step);
        const caret_patch_native = b.addExecutable(.{
            .name = "caret-patch-native-test",
            .root_module = b.createModule(.{ .target = target, .optimize = optimize, .link_libc = true }),
        });
        caret_patch_native.root_module.addCSourceFile(.{
            .file = b.path("native/macos/tests/caret_patch_test.m"),
            .flags = b.dupeStrings(&.{ "-fobjc-arc", "-UNDEBUG" }),
        });
        for ([_][]const u8{ "AppKit", "QuartzCore", "Metal", "IOSurface", "ImageIO" }) |framework| {
            caret_patch_native.root_module.linkFramework(framework, .{});
        }
        const caret_patch_native_step = b.step("test-caret-patch-native", "Verify Metal caret patch textures, compositing and layer lifecycle");
        caret_patch_native_step.dependOn(&b.addRunArtifact(caret_patch_native).step);
        if (test_filter == null) metal_integration_step.dependOn(caret_patch_native_step);

        const lc3_story_module = b.createModule(.{
            .root_source_file = b.path("examples/storybook/lc3_layout_tests.zig"),
            .target = target,
            .optimize = optimize,
        });
        lc3_story_module.addImport("ui", ui_module);
        const lc3_story_tests = b.addTest(.{ .root_module = lc3_story_module, .filters = &.{"LC3 story"} });
        addCoreTextBridge(b, lc3_story_tests);
        const run_lc3_story_tests = b.addRunArtifact(lc3_story_tests);
        if (b.option(bool, "lc3-inventory", "Emit fresh Storybook layout and text-paint evidence") orelse false) {
            // A tracked build option selects evidence mode. Reading an inherited
            // env var alone can reuse a cached build configuration/test result.
            run_lc3_story_tests.setEnvironmentVariable("ZENIT_LC3_INVENTORY", "1");
            run_lc3_story_tests.has_side_effects = true;
        }
        b.step("test-lc3-stories", "Exercise LC3 Storybook layout regressions without a window").dependOn(&run_lc3_story_tests.step);

        // UI tests (with system_sdk + text_core + trace + icon_ir)
        const ui_test_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/ui_test_root.zig"),
            .target = target,
            .optimize = optimize,
        });
        ui_test_module.addImport("build_options", build_options_module);
        if (dev_preview) {
            ui_test_module.addImport("zenit_yss_compiler", runtime_yss);
            ui_test_module.addImport("zenit_token_resolver", runtime_tokens);
            ui_test_module.addImport("zenit_token_model", runtime_token_model);
        }
        ui_test_module.addImport("system_sdk", system_sdk_module);
        ui_test_module.addImport("icon_ir", icon_ir_module);
        ui_test_module.addImport("zenit_icons", icons_module);
        ui_test_module.addImport("zenit_system_icons", system_icons_module);
        ui_test_module.addImport("zenit_style_values", style_values_module);
        ui_test_module.addImport("zenit_theme_provider", default_theme);
        ui_test_module.addImport("text_core", text_core_module);
        wireUiIntegrationTests(b, ui_test_module, text_packages);
        ui_test_module.addImport("trace", trace_module);
        ui_test_module.addImport("i18n", i18n_module);
        ui_test_module.addImport("platform", platform_module);
        ui_test_module.addImport("text", text_module); // v0.5 §5 GlyphRun pipeline
        ui_test_module.addImport("svg_safety", svg_safety_module);
        ui_test_module.addImport("svg", svg_raster_module);
        // zig build test-ui -Dtest-filter=<substring> runs only matching tests;
        // Omit for all tests.
        const ui_tests = b.addTest(.{
            .name = "ui-tests",
            .root_module = ui_test_module,
            .filters = test_filters,
            .test_runner = shardedTestRunner(b),
        });
        // v0.5 §5: cx.shapeText calls TextShaper -> CoreText bridge; test
        // target links.
        addCoreTextBridge(b, ui_tests);
        useDarwinUnwindTables(ui_tests);
        const run_ui_tests = addShardedTestRuns(b, ui_tests, test_shards);
        const ui_test_step = b.step("test-ui", "Run UI system tests");
        run_ui_tests.addTo(ui_test_step);
        const locator_tests = b.addTest(.{
            .root_module = cloneModule(b, ui_test_module),
            .filters = &.{ "devtools locator", "inspector label", "pick_completed_seq" },
        });
        wireUiIntegrationTests(b, locator_tests.root_module, text_packages);
        addCoreTextBridge(b, locator_tests);
        const locator_gate = b.step("test-devtools-locator", "Verify DevTools locator input, source navigation and overlay");
        locator_gate.dependOn(&b.addRunArtifact(locator_tests).step);
        const facade_defaults = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tests/devtools_defaults.zig"),
            .target = target,
            .optimize = optimize,
        }) });
        facade_defaults.root_module.addImport("ui", ui_module);
        facade_defaults.root_module.addImport("core", core_module);
        addCoreTextBridge(b, facade_defaults);
        locator_gate.dependOn(&b.addRunArtifact(facade_defaults).step);
        // The shared `trace` module (work counters) has no
        // host of its own; its tests run with the UI suite that counts through it (test-ui and
        // test-headless).
        const trace_tests = b.addTest(.{
            .root_module = trace_module,
            .filters = test_filters,
        });
        const run_trace_tests = b.addRunArtifact(trace_tests);
        ui_test_step.dependOn(&run_trace_tests.step);

        // ui_core integration tests (src/ui/core/tests.zig), cx-mount tests.
        // Separate test target: root = src/ui/tests_root.zig (imports core/tests.zig); tests.zig
        // uses relative paths to core.zig + components/. The file must be imported from a root or
        // its tests never compile.
        const ui_core_tests_root = b.createModule(.{
            .root_source_file = twins.path("src/ui/tests_root.zig"),
            .target = target,
            .optimize = optimize,
        });
        ui_core_tests_root.addImport("build_options", build_options_module);
        if (dev_preview) {
            ui_core_tests_root.addImport("zenit_yss_compiler", runtime_yss);
            ui_core_tests_root.addImport("zenit_token_resolver", runtime_tokens);
            ui_core_tests_root.addImport("zenit_token_model", runtime_token_model);
        }
        ui_core_tests_root.addImport("system_sdk", system_sdk_module);
        ui_core_tests_root.addImport("icon_ir", icon_ir_module);
        ui_core_tests_root.addImport("zenit_icons", icons_module);
        ui_core_tests_root.addImport("zenit_system_icons", system_icons_module);
        ui_core_tests_root.addImport("zenit_style_values", style_values_module);
        ui_core_tests_root.addImport("zenit_theme_provider", default_theme);
        ui_core_tests_root.addImport("text_core", text_core_module);
        wireUiIntegrationTests(b, ui_core_tests_root, text_packages);
        ui_core_tests_root.addImport("trace", trace_module);
        ui_core_tests_root.addImport("i18n", i18n_module);
        ui_core_tests_root.addImport("platform", platform_module);
        ui_core_tests_root.addImport("text", text_module); // v0.5 §5 GlyphRun pipeline
        ui_core_tests_root.addImport("svg_safety", svg_safety_module);
        ui_core_tests_root.addImport("svg", svg_raster_module); // core.zig (via tests.zig) needs
        const ui_core_tests = b.addTest(.{
            .name = "ui-core-tests",
            .root_module = ui_core_tests_root,
            .filters = test_filters,
            .test_runner = shardedTestRunner(b),
        });
        // v0.5 §5: cx.shapeText calls TextShaper -> CoreText bridge; test
        // target links.
        addCoreTextBridge(b, ui_core_tests);
        // Without synchronous tables every DebugAllocator stack trace interprets DWARF CFI:
        // this suite's allocation-heavy tests ran about 4x slower than the same tests in test-ui.
        useDarwinUnwindTables(ui_core_tests);
        const run_ui_core_tests = addShardedTestRuns(b, ui_core_tests, test_shards);
        const ui_core_tests_step = b.step("test-ui-core", "Run ui_core integration tests (src/ui/core/tests.zig)");
        run_ui_core_tests.addTo(ui_core_tests_step);

        // test-headless runs both UI roots as one binary. ui_test_root.zig (test-ui) and
        // tests_root.zig (test-ui-core) share their sources and build configuration (the
        // same imports, options and target), and about 3000 tests are reachable from both:
        // as two binaries they compiled and ran twice. The union runs every test of either
        // root once, under the same names; test-ui and test-ui-core still build their root
        // alone (for -Dtest-filter).
        const ui_suite_root = cloneModule(b, ui_test_module);
        ui_suite_root.root_source_file = twins.path("src/ui/ui_suite_tests_root.zig");
        wireUiIntegrationTests(b, ui_suite_root, text_packages);
        const ui_suite_tests = b.addTest(.{
            .name = "ui-suite-tests",
            .root_module = ui_suite_root,
            .filters = test_filters,
            .test_runner = shardedTestRunner(b),
        });
        addCoreTextBridge(b, ui_suite_tests);
        useDarwinUnwindTables(ui_suite_tests);
        const run_ui_suite_tests = addShardedTestRuns(b, ui_suite_tests, test_shards);
        run_ui_suite_tests.addTo(b.step("test-ui-suite", "Run the test-ui and test-ui-core roots as one suite, each test once (part of test-headless)"));

        // OOM transaction campaign is a named gate instead of an accidental
        // side effect of the broad suite. Each target enumerates allocator
        // failure points and asserts rollback/commit invariants at a distinct
        // production boundary.
        const allocation_reactive_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/reactive.zig"),
            .target = target,
            .optimize = optimize,
        });
        const allocation_reactive_tests = b.addTest(.{
            .name = "allocation-campaign-reactive",
            .root_module = allocation_reactive_module,
            .filters = &.{"allocation campaign:"},
        });
        const run_allocation_reactive = b.addRunArtifact(allocation_reactive_tests);

        const allocation_ui_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/ui_test_root.zig"),
            .target = target,
            .optimize = optimize,
        });
        allocation_ui_module.addImport("build_options", build_options_module);
        if (dev_preview) {
            allocation_ui_module.addImport("zenit_yss_compiler", runtime_yss);
            allocation_ui_module.addImport("zenit_token_resolver", runtime_tokens);
            allocation_ui_module.addImport("zenit_token_model", runtime_token_model);
        }
        allocation_ui_module.addImport("system_sdk", system_sdk_module);
        allocation_ui_module.addImport("icon_ir", icon_ir_module);
        allocation_ui_module.addImport("zenit_icons", icons_module);
        allocation_ui_module.addImport("zenit_system_icons", system_icons_module);
        allocation_ui_module.addImport("zenit_style_values", style_values_module);
        allocation_ui_module.addImport("zenit_theme_provider", default_theme);
        allocation_ui_module.addImport("text_core", text_core_module);
        wireUiIntegrationTests(b, allocation_ui_module, text_packages);
        allocation_ui_module.addImport("trace", trace_module);
        allocation_ui_module.addImport("i18n", i18n_module);
        allocation_ui_module.addImport("platform", platform_module);
        allocation_ui_module.addImport("text", text_module);
        allocation_ui_module.addImport("svg_safety", svg_safety_module);
        allocation_ui_module.addImport("svg", svg_raster_module);
        const allocation_ui_tests = b.addTest(.{
            .name = "allocation-campaign-ui",
            .root_module = allocation_ui_module,
            .filters = &.{"allocation campaign:"},
        });
        addCoreTextBridge(b, allocation_ui_tests);
        const run_allocation_ui = b.addRunArtifact(allocation_ui_tests);

        const allocation_core_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/tests_root.zig"),
            .target = target,
            .optimize = optimize,
        });
        allocation_core_module.addImport("build_options", build_options_module);
        if (dev_preview) {
            allocation_core_module.addImport("zenit_yss_compiler", runtime_yss);
            allocation_core_module.addImport("zenit_token_resolver", runtime_tokens);
            allocation_core_module.addImport("zenit_token_model", runtime_token_model);
        }
        allocation_core_module.addImport("system_sdk", system_sdk_module);
        allocation_core_module.addImport("icon_ir", icon_ir_module);
        allocation_core_module.addImport("zenit_icons", icons_module);
        allocation_core_module.addImport("zenit_system_icons", system_icons_module);
        allocation_core_module.addImport("zenit_style_values", style_values_module);
        allocation_core_module.addImport("zenit_theme_provider", default_theme);
        allocation_core_module.addImport("text_core", text_core_module);
        wireUiIntegrationTests(b, allocation_core_module, text_packages);
        allocation_core_module.addImport("trace", trace_module);
        allocation_core_module.addImport("i18n", i18n_module);
        allocation_core_module.addImport("platform", platform_module);
        allocation_core_module.addImport("text", text_module);
        allocation_core_module.addImport("svg_safety", svg_safety_module);
        allocation_core_module.addImport("svg", svg_raster_module);
        const allocation_core_tests = b.addTest(.{
            .name = "allocation-campaign-core",
            .root_module = allocation_core_module,
            .filters = &.{"allocation campaign:"},
        });
        addCoreTextBridge(b, allocation_core_tests);
        const run_allocation_core = b.addRunArtifact(allocation_core_tests);

        const allocation_campaign_step = b.step(
            "test-allocation-campaign",
            "Sweep allocator failure points across transactional framework boundaries",
        );
        allocation_campaign_step.dependOn(&run_allocation_reactive.step);
        allocation_campaign_step.dependOn(&run_allocation_ui.step);
        allocation_campaign_step.dependOn(&run_allocation_core.step);

        // Timing ring: GPU perf gate stats. renderer.zig pulls Metal/ObjC
        // bridges (can't enter normal test target), so percentile logic isolated
        // in timing_ring.zig. Separate target ensures gate math is actually tested.
        const timing_ring_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/zenit_app/timing_ring.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const run_timing_ring_tests = b.addRunArtifact(timing_ring_tests);
        const timing_ring_test_step = b.step("test-timing-ring", "Run frame timing ring tests");
        timing_ring_test_step.dependOn(&run_timing_ring_tests.step);

        const window_lifecycle_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/zenit_app/window_lifecycle.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const run_window_lifecycle_tests = b.addRunArtifact(window_lifecycle_tests);
        const window_lifecycle_test_step = b.step(
            "test-window-lifecycle",
            "Run deterministic multi-window lifecycle and routing tests",
        );
        window_lifecycle_test_step.dependOn(&run_window_lifecycle_tests.step);
        // Owned-window placement is pure geometry shared by every backend.
        const owned_window_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("src/platform/owned_window.zig"),
            .target = target,
            .optimize = optimize,
        }) });
        const run_owned_window_tests = b.addRunArtifact(owned_window_tests);
        window_lifecycle_test_step.dependOn(&run_owned_window_tests.step);

        // Process-level text hook stack (multi-app: closing window doesn't
        // tear down other apps' measure hooks). runtime.zig pulls Metal/ObjC
        // bridges; logic isolated in separate file for testing.
        const text_hook_owner_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/zenit_app/text_hook_owners.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const run_text_hook_owner_tests = b.addRunArtifact(text_hook_owner_tests);
        const text_hook_owner_test_step = b.step(
            "test-text-hook-owners",
            "Run process-wide text hook ownership stack tests",
        );
        text_hook_owner_test_step.dependOn(&run_text_hook_owner_tests.step);

        const selector_scale_tests = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/zenit_app/selector_scale.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const run_selector_scale_tests = b.addRunArtifact(selector_scale_tests);
        const selector_scale_test_step = b.step(
            "test-selector-scale",
            "Run HiDPI FontSelector scale propagation tests",
        );
        selector_scale_test_step.dependOn(&run_selector_scale_tests.step);

        // The generic System SDK test root does not force analysis of the
        // macOS backend's private helpers/tests. Keep a dedicated root so
        // native input ordering regressions are part of the headless gate.
        const system_sdk_backend_test_module = b.createModule(.{
            .root_source_file = b.path("src/system_sdk/backends_tests.zig"),
            .target = target,
            .optimize = optimize,
        });
        system_sdk_backend_test_module.addImport("platform", platform_module);
        const system_sdk_backend_tests = b.addTest(.{
            .root_module = system_sdk_backend_test_module,
        });
        const run_system_sdk_backend_tests = b.addRunArtifact(system_sdk_backend_tests);
        const system_sdk_backend_test_step = b.step(
            "test-system-sdk-backends",
            "Run deterministic native backend tests",
        );
        system_sdk_backend_test_step.dependOn(&run_system_sdk_backend_tests.step);

        // Deterministic suite: must run without a live Metal device or WindowServer. `test` remains
        // a
        // convenient local alias; `test-all` adds the explicit live-device contract.
        // Covers test_harness (file-RPC owner lock etc.) and http_server tests.
        // WARNING: must be a **separate module**, cannot reuse test_harness_module:
        // addCoreTextBridge uses addCSourceFile, and C sources on modules **propagate to**
        // executables depending on it. zenit_app depends on test_harness_module, so hello_button
        // etc.
        // would link coretext_bridge.m twice (32 duplicate symbols). Create a separate module for
        // tests, with C sources only on this path.
        const harness_test_module = b.createModule(.{
            .root_source_file = b.path("src/test_harness/mod.zig"),
            .target = target,
            .optimize = optimize,
        });
        harness_test_module.addImport("ui", ui_module);
        harness_test_module.addImport("build_options", build_options_module);
        // svg.zig: 10 tests were orphan. Module imported by render/ui
        // (would show compile errors), but no addTest root => never executed.
        // 1840-line SVG parser handling external input without test coverage is
        // release risk.
        const svg_test_module = b.createModule(.{
            .root_source_file = b.path("src/render/svg.zig"),
            .target = target,
            .optimize = optimize,
        });
        svg_test_module.addImport("icon_ir", icon_ir_module);
        svg_test_module.addImport("svg_safety", svg_safety_module);
        const svg_tests = b.addTest(.{ .root_module = svg_test_module });
        const run_svg_tests = b.addRunArtifact(svg_tests);
        const svg_test_step = b.step("test-svg", "Run SVG parser/rasterizer tests");
        svg_test_step.dependOn(&run_svg_tests.step);

        const dev_tests_module = b.createModule(.{ .root_source_file = b.path("src/zenit_app/dev_control/tests.zig"), .target = target, .optimize = optimize, .link_libc = true });
        dev_tests_module.addImport("build_options", build_options_module);
        const dev_tests_exe = b.addTest(.{ .root_module = dev_tests_module });
        const dev_tests = b.addRunArtifact(dev_tests_exe);
        const dev_test_step = b.step("test-dev-control", "Run preview snapshot, session and deadline tests");
        dev_test_step.dependOn(&dev_tests.step);

        const harness_tests = b.addTest(.{ .root_module = harness_test_module });
        // command_executor.zig tests pull CoreText extern symbols via
        // ui -> text; missing link causes undefined symbols. Were orphan tests.
        addCoreTextBridge(b, harness_tests);
        const run_harness_tests = b.addRunArtifact(harness_tests);
        const harness_test_step = b.step("test-harness", "Run test_harness (file-RPC) tests");
        harness_test_step.dependOn(&run_harness_tests.step);
        const usage_contract = b.addSystemCommand(&.{ "python3", "scripts/test_measure_usage.py" });
        harness_test_step.dependOn(&usage_contract.step);
        const compositor_scroll_contract = b.addSystemCommand(&.{ "python3", "scripts/test_compositor_scroll.py" });
        harness_test_step.dependOn(&compositor_scroll_contract.step);
        const checkbox_pixels_contract = b.addSystemCommand(&.{ "bun", "test", "e2e/checkbox-pixels.test.ts" });
        harness_test_step.dependOn(&checkbox_pixels_contract.step);
        const notification_pixels_contract = b.addSystemCommand(&.{ "python3", "tools/windows_shared_notification_frame_audit_test.py" });
        harness_test_step.dependOn(&notification_pixels_contract.step);

        // Two tests found by orphan scan: bundle Info.plist rendering
        // (build-time code used only by build.zig), zenit_app module root
        // refAllDecls (no test target rooted it before).
        const info_plist_tests = b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("src/system_sdk/bundle/info_plist.zig"), .target = b.graph.host }) }));
        // -Dtest-filter applies here too: CI runs the dev-preview lifecycle cases by name,
        // which the default headless graph builds with
        // dev-preview off.
        const app_tests_exe = b.addTest(.{
            .root_module = cloneModule(b, app_module),
            .filters = test_filters,
        });
        addMacOSNativeLibs(b, app_tests_exe);
        const app_tests = b.addRunArtifact(app_tests_exe);
        const point_root = pointLayerProbeRoot(b, target, optimize, gpu_backend, gpu_module, app_module);
        if (target.result.os.tag == .linux) {
            point_root.addImport("platform", platform_module);
            const point_probe = b.addExecutable(.{ .name = "zenit-linux-point-layer-probe", .root_module = point_root });
            addLinuxNativeLibs(b, point_probe);
            b.step("linux-point-layer-probe", "Build the point layer pixel cases (run on the target; OpenGL needs a Wayland session)")
                .dependOn(&b.addInstallArtifact(point_probe, .{}).step);
        } else {
            const point_tests = b.addTest(.{ .root_module = point_root });
            addMacOSNativeLibs(b, point_tests);
            b.step("test-point-layer", "Run the point_cloud example's pixel and unit tests")
                .dependOn(&b.addRunArtifact(point_tests).step);
        }

        const app_test_step = b.step("test-app", "Run zenit_app module tests and the bundle Info.plist tests");
        app_test_step.dependOn(&info_plist_tests.step);
        app_test_step.dependOn(&app_tests.step);

        const test_headless_step = b.step("test-headless", "Run deterministic tests (no live Metal device required)");
        test_headless_step.dependOn(addMacosAvailabilityCheck(b));
        const support_step = b.step("test-support", "Run portable environment, clock, reflection, SVG safety and corner-radius tests");
        // Named-module references, even inside a root test, do not collect the
        // referenced module's tests. Each support file must be an actual test root.
        for ([_][]const u8{ "src/environment.zig", "src/time.zig", "src/reflection.zig", "src/svg_safety.zig", "src/corner_radii.zig", "src/genie_warp.zig" }) |path| {
            const support_root = b.createModule(.{ .root_source_file = b.path(path), .target = target, .optimize = optimize, .link_libc = true });
            if (buildPathEqual(path, "src/environment.zig")) support_root.addOptions("automation_options", automationOptions(b, automationBuild(b), false));
            const run_support = b.addRunArtifact(b.addTest(.{ .root_module = support_root }));
            support_step.dependOn(&run_support.step);
        }
        // Formal-build contract: tests normally accept the process environment,
        // so verify the disabled configuration in its own test graph.
        const formal_environment = b.createModule(.{ .root_source_file = b.path("src/environment.zig"), .target = target, .optimize = optimize, .link_libc = true });
        formal_environment.addOptions("automation_options", automationOptions(b, false, true));
        support_step.dependOn(&b.addRunArtifact(b.addTest(.{ .name = "environment-formal", .root_module = formal_environment })).step);
        test_headless_step.dependOn(support_step);
        // Release Apps compile out ZENIT_* environment overrides; fail on any
        // read that bypasses the boundary (the script self-tests its scanner).
        const automation_boundary = b.addSystemCommand(&.{ "python3", "scripts/check_automation_boundary.py" });
        automation_boundary.setCwd(b.path("."));
        automation_boundary.has_side_effects = true;
        b.step("check-automation-boundary", "Fail when a ZENIT_* environment read bypasses the automation boundary").dependOn(&automation_boundary.step);
        test_headless_step.dependOn(&automation_boundary.step);
        const pe_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tools/windows_large_address_test.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }) });
        test_headless_step.dependOn(&b.addRunArtifact(pe_tests).step);
        const shard_runner_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tools/sharded_test_runner_test.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
        }) });
        test_headless_step.dependOn(&b.addRunArtifact(shard_runner_tests).step);
        test_headless_step.dependOn(&run_lc3_story_tests.step);
        test_headless_step.dependOn(app_test_step);
        test_headless_step.dependOn(&run_owned_window_tests.step);
        test_headless_step.dependOn(test_tokens);
        test_headless_step.dependOn(&run_harness_tests.step);
        test_headless_step.dependOn(&usage_contract.step);
        test_headless_step.dependOn(&compositor_scroll_contract.step);
        // timing_ring.zig, window_lifecycle.zig, dev_control/tests.zig, system_sdk.zig
        // and reactive.zig also build as roots of their own (test-timing-ring,
        // test-window-lifecycle, test-dev-control, test-system-sdk, test-reactive):
        // here those roots only compile, proving the files stand alone, because
        // test-app, test-system-sdk-backends and the UI suite already run every one
        // of their tests in the same configuration (check_test_overlap.py).
        test_headless_step.dependOn(&dev_tests_exe.step);
        test_headless_step.dependOn(&timing_ring_tests.step);
        test_headless_step.dependOn(&window_lifecycle_tests.step);
        test_headless_step.dependOn(&run_text_hook_owner_tests.step);
        test_headless_step.dependOn(&run_selector_scale_tests.step);
        test_headless_step.dependOn(&run_system_sdk_backend_tests.step);
        test_headless_step.dependOn(&system_sdk_tests.step);
        test_headless_step.dependOn(text_core_test_step);
        test_headless_step.dependOn(&run_text_property.step);
        test_headless_step.dependOn(&reactive_tests.step);
        run_ui_suite_tests.addTo(test_headless_step);
        test_headless_step.dependOn(&run_trace_tests.step);
        test_headless_step.dependOn(&run_gpu_tests.step);
        test_headless_step.dependOn(&run_render_tests.step);
        test_headless_step.dependOn(frame_damage_fast_step);
        test_headless_step.dependOn(&run_i18n_tests.step);
        test_headless_step.dependOn(&run_svg_tests.step);
        test_headless_step.dependOn(&run_bidi_conformance.step);
        // test-text (src/text/font_catalog.zig) was standalone step; never
        // linked into test-headless or CI. 11 tests only ran locally. Incomplete
        // fix of original orphan-module problem.
        test_headless_step.dependOn(&run_text_tests.step);
        test_headless_step.dependOn(&run_yix_compiler_tests.step);
        test_headless_step.dependOn(&check_yix_run.step);
        test_headless_step.dependOn(&check_yss_schema_run.step);
        test_headless_step.dependOn(component_view_step);
        test_headless_step.dependOn(template_equivalence_step);
        test_headless_step.dependOn(lp4_step);
        test_headless_step.dependOn(css_errors_step);
        // Last: it inspects every test binary the steps above run.
        const overlap_gate = testOverlapGate(b, test_headless_step);
        test_headless_step.dependOn(overlap_gate.step);
        b.step("test-headless-manifest", "Install zig-out/test-headless.tsv: every test test-headless runs, by configuration and source file")
            .dependOn(&b.addInstallFile(overlap_gate.manifest, "test-headless.tsv").step);

        const test_step = b.step("test", "Alias for deterministic test-headless suite");
        test_step.dependOn(test_headless_step);

        // Native ObjC bridge tests (native/macos/tests/*_test.{m,zig}), run via
        // scripts/test_native_*.sh in separate processes: each *_test.m #imports the entire
        // window_bridge.m as one TU; attaching it to a module in the build graph would propagate
        // C/ObjC sources to dependent exes (duplicate symbols with bridges already in the platform
        // module). Scripts use zig test with -M to reference source files directly, bypassing
        // build.zig modules, so they are naturally isolated. Not in test-headless: requires a macOS
        // session + Metal device (drag tests create MetalView, input_pump needs a GUI session to
        // start NSApplication), semantically test-metal; test-headless additionally runs in a Null
        // backend subprocess.
        const test_native_step = b.step("test-native", "Run native macOS ObjC bridge tests (native/macos/tests)");
        // The subset a hosted CI runner gates. input_pump is left to test-native (and test-all) on
        // a real machine: its titlebar double-click section asserts the window server's own zoom of
        // a real window, which a GitHub macOS VM did not perform within the wait in three runs out
        // of three, with the application active and the tests serialized, and which no developer
        // machine reproduces. Its other sections need the same process, so the script stays whole.
        const test_native_hosted_step = b.step("test-native-hosted", "Native macOS bridge tests that do not assert window-server gestures (hosted CI)");
        const native_test_scripts = [_][]const u8{
            "scripts/test_native_clipboard.sh",
            "scripts/test_native_drag_events.sh",
            "scripts/test_native_global_events.sh",
            "scripts/test_native_menu_actions.sh",
            "scripts/test_native_fullscreen_header.sh",
            "scripts/test_native_memory.sh",
            "scripts/test_native_text_events.sh",
            "scripts/test_native_input_pump.sh",
            "scripts/test_native_pointer_presence.sh",
            "scripts/test_native_window_focus.sh",
            "scripts/test_native_resize_phase.sh",
            "scripts/test_native_window_capabilities.sh",
        };
        // Each of these is an application in the one GUI session. While it posts real events it
        // has to be the active application with its own key window, and several activate
        // themselves. Run side by side (independent steps are, by default) they take activation
        // from each other: AppKit then swallows a click and no window is key, which failed
        // input_pump on CI at a different assertion every run. They take a session-wide lock
        // instead of depending on each other, so one failure does not skip the rest.
        const gui_session_lock = b.fmt("{s}/zenit-native-gui-session.lock", .{b.graph.environ_map.get("TMPDIR") orelse "/tmp"});
        for (native_test_scripts) |script| {
            const run_native = b.addSystemCommand(&.{ "/usr/bin/lockf", "-k", gui_session_lock, "bash", script });
            run_native.setName(script);
            run_native.setCwd(b.path("."));
            // Scripts' zig test uses same zig (CI setup-zig not at /opt/zig).
            run_native.setEnvironmentVariable("ZIG_BIN", b.graph.zig_exe);
            run_native.has_side_effects = true;
            test_native_step.dependOn(&run_native.step);
            if (!std.mem.eql(u8, script, "scripts/test_native_input_pump.sh")) test_native_hosted_step.dependOn(&run_native.step);
            if (std.mem.eql(u8, script, "scripts/test_native_fullscreen_header.sh")) {
                b.step("test-fullscreen-header-native", "Verify hidden AppKit fullscreen header lifecycle and toolbar ownership")
                    .dependOn(&run_native.step);
            }
        }

        test_headless_step.dependOn(test_story_filter);

        const test_all_step = b.step("test-all", "Run deterministic, live-device Metal and native bridge tests");
        const windows_batch_contract = b.addSystemCommand(&.{ "python3", "tools/windows_batch_test.py" });
        const run_geometry_test = b.addSystemCommand(&.{ "bash", "scripts/test_windows_geometry.sh" });
        b.step("test-windows-window-geometry", "Verify shared window sizing at fractional DPI and menu wrap boundaries").dependOn(&run_geometry_test.step);
        test_all_step.dependOn(&run_geometry_test.step);
        b.step("test-windows-batch", "Verify offline Windows batch preparation and strict acceptance").dependOn(&windows_batch_contract.step);
        test_all_step.dependOn(&windows_batch_contract.step);
        const windows_upload_contract = b.addSystemCommand(&.{ "python3", "tools/windows_upload_parts_test.py" });
        b.step("test-windows-upload", "Verify authenticated resumable batch evidence transfer").dependOn(&windows_upload_contract.step);
        test_all_step.dependOn(&windows_upload_contract.step);
        const windows_optical_oracle = b.addSystemCommand(&.{ "bun", "test", "e2e/windows-optical-oracle.test.ts" });
        b.step("test-windows-optical-oracle", "Verify independent optical ray and color-space contracts").dependOn(&windows_optical_oracle.step);
        test_all_step.dependOn(&windows_optical_oracle.step);
        test_all_step.dependOn(&run_windows_gpu_fixtures.step);
        test_all_step.dependOn(test_headless_step);
        test_all_step.dependOn(metal_integration_step);
        test_all_step.dependOn(test_native_step);

        // RHI second backend gate (C1). Backend is global build option; cannot
        // instantiate both in one build, so subprocess reruns headless. Purpose:
        // continuous falsification of gpu.Backend abstraction. Any Metal-specific
        // rendering changes fail to compile here.
        const null_backend_check = b.addSystemCommand(&.{
            b.graph.zig_exe, "build", "-Dgpu-backend=null", "test-headless",
        });
        null_backend_check.setName("test-headless on null backend");
        const null_backend_step = b.step(
            "test-null-backend",
            "Compile and run deterministic tests against the Null GPU backend (proves the RHI abstraction)",
        );
        null_backend_step.dependOn(&null_backend_check.step);

        const package_consumer = b.addSystemCommand(&.{ "bash", "scripts/test_package_consumer.sh" });
        const package_consumer_step = b.step(
            "test-package-consumer",
            "Build and launch a downstream app against direct and Zig-filtered packages",
        );
        package_consumer_step.dependOn(&package_consumer.step);

        // Examples (6 zenit demos)

        const ExampleSpec = struct {
            name: []const u8,
            display_name: []const u8,
            step_name: []const u8,
            step_desc: []const u8,
        };
        const examples = [_]ExampleSpec{
            .{ .name = "template_probe", .display_name = "LP4 Template Probe", .step_name = "template-probe", .step_desc = "Build the native LP4 two-window acceptance fixture" },
            .{ .name = "adaptive_window", .display_name = "Adaptive Window", .step_name = "adaptive-window", .step_desc = "Build the platform-adaptive window example: custom/native chrome, shared Header, fullscreen Header host, one real window per desktop preset" },
            .{ .name = "window_chrome", .display_name = "Window Chrome", .step_name = "window-chrome", .step_desc = "Build the cross-platform custom Header example" },
            .{
                .name = "hello_button",
                .display_name = "Hello Button",
                .step_name = "hello-button",
                .step_desc = "Build hello_button example",
            },
            .{
                .name = "glass_showcase",
                .display_name = "Glass Showcase",
                .step_name = "glass-showcase",
                .step_desc = "Build the Liquid Glass showcase recorded for the website (1920 x 1080)",
            },
            .{
                .name = "component_gallery",
                .display_name = "Component Gallery",
                .step_name = "component-gallery",
                .step_desc = "Build the component gallery recorded for the website's component wall",
            },
            .{
                .name = "counter_reactive",
                .display_name = "Reactive Counter",
                .step_name = "counter-reactive",
                .step_desc = "Build counter_reactive example (Signal/Memo/Effect demo)",
            },
            .{
                .name = "zig_native",
                .display_name = "Zig-native Components",
                .step_name = "zig-native",
                .step_desc = "Build zig_native example (components written in Zig with ui.view, no Yix / YSS)",
            },
            .{
                .name = "yix_counter",
                .display_name = "Yix Counter",
                .step_name = "yix-counter",
                .step_desc = "Build the counter from Yix source (M0 compiler)",
            },
            .{
                .name = "point_cloud",
                .display_name = "Ash Tracker (GPU Layer)",
                .step_name = "point-cloud",
                .step_desc = "Build point_cloud example (custom GPU layer: 1.5M ash particles + aircraft, globe/Murdoch)",
            },
            .{
                .name = "virtual_list_perf",
                .display_name = "100k Virtual List",
                .step_name = "virtual-list-perf",
                .step_desc = "Build virtual_list_perf example (100k row VirtualList stress test)",
            },
            .{
                .name = "stream_perf",
                .display_name = "Stream Perf",
                .step_name = "stream-perf",
                .step_desc = "Build stream_perf example (growing document; work counters vs document length)",
            },
            .{
                .name = "text_input",
                .display_name = "Text Input Demo",
                .step_name = "text-input",
                .step_desc = "Build text_input example (Input/Textarea + text_core integration)",
            },
            .{
                .name = "multi_window",
                .display_name = "Multi Window",
                .step_name = "multi-window",
                .step_desc = "Build multi_window example (two native windows, per-window routing)",
            },
            .{
                .name = "storybook",
                .display_name = "zenit Storybook",
                .step_name = "storybook",
                .step_desc = "Build storybook example (all-component showcase + e2e target)",
            },
            .{
                .name = "devtools_probe",
                .display_name = "DevTools Probe",
                .step_name = "devtools-probe",
                .step_desc = "Build devtools_probe (DevTools performance panel real-window acceptance probe)",
            },
            .{
                .name = "interop_probe",
                .display_name = "zenit Interop Probe",
                .step_name = "interop-probe",
                .step_desc = "Build interop_probe (rich clipboard / drag-out real-system verification target)",
            },
            .{
                .name = "console_probe",
                .display_name = "Console Probe",
                .step_name = "console-probe",
                .step_desc = "Build Console + DevTools real-window verification target",
            },
            .{
                .name = "design_probe",
                .display_name = "Design Probe",
                .step_name = "design-probe",
                .step_desc = "Build design_probe (pencil 视觉稿还原比对靶场)",
            },
            .{
                .name = "edge_fade_demo",
                .display_name = "EdgeFade Demo",
                .step_name = "edge-fade-demo",
                .step_desc = "Build standalone Phase 1 EdgeFade alpha feather mask verification demo",
            },
        };
        for (examples) |spec| {
            const example_mod = b.createModule(.{
                .root_source_file = twins.path(b.fmt("examples/{s}/main.zig", .{spec.name})),
                .target = target,
                .optimize = optimize,
            });
            example_mod.addImport("ui", example_ui);
            example_mod.addImport("zenit_app", example_app);
            if (std.mem.eql(u8, spec.name, "storybook"))
                example_mod.addOptions("storybook_options", storybook_options);
            if (std.mem.eql(u8, spec.name, "point_cloud"))
                example_mod.addImport("globe_shader", demoGlobeShader(b, target, gpu_backend));

            const example_exe = b.addExecutable(.{
                .name = spec.name,
                .root_module = example_mod,
            });
            addMacOSNativeLibs(b, example_exe);

            // Compile and install the bare executable to zig-out/bin: no bundle, quarantine
            // clearing or codesign. The preview launcher and dev_control smoke start it from
            // there; run-<example> below executes the same artifact.
            const exe_step = b.step(b.fmt("{s}-exe", .{spec.step_name}), "Compile and install executable without bundling/signing");
            exe_step.dependOn(&b.addInstallArtifact(example_exe, .{}).step);
            const build_step = b.step(spec.step_name, spec.step_desc);
            if (target.result.os.tag == .macos) {
                const example_bundle = macos_bundle.bundleApp(b, .{
                    .exe = example_exe,
                    .display_name = spec.display_name,
                    .bundle_id = b.fmt("com.zenit.{s}", .{spec.step_name}),
                    .version = "0.1.0",
                    .signing = .ad_hoc,
                    .clear_quarantine = true,
                });
                build_step.dependOn(example_bundle.final_step);
            } else {
                build_step.dependOn(&b.addInstallArtifact(example_exe, .{}).step);
            }

            const run = b.addRunArtifact(example_exe);
            run.step.dependOn(&example_exe.step);
            const example_run_step_name = b.fmt("run-{s}", .{spec.step_name});
            const example_run_desc = b.fmt("Run {s} example", .{spec.name});
            const example_run_step = b.step(example_run_step_name, example_run_desc);
            example_run_step.dependOn(&run.step);
            if (std.mem.eql(u8, spec.name, "storybook") and target.result.os.tag == .macos) {
                // Foreground native acceptance of compositor sprites: drawable
                // readback (the e2e suite) cannot see native sprite layers.
                // Run with -Dtest-mode=true (the check drives the RPC harness).
                const sprites_check = b.addSystemCommand(&.{ "python3", "scripts/check_compositor_sprites.py" });
                sprites_check.addArtifactArg(example_exe);
                sprites_check.has_side_effects = true;
                const sprites_step = b.step("check-compositor-sprites", "Foreground: composited sprites match GPU paint and render no frames (-Dtest-mode=true)");
                if (test_mode) sprites_step.dependOn(&sprites_check.step) else sprites_step.dependOn(&b.addFail("check-compositor-sprites needs -Dtest-mode=true").step);
            }
        }

        // Bench (Phase 0) - perf baseline recording
        // Run: zig build bench [-- filter] [-- json=path]

        // Facade single module re-exports all bench types (Cx, reactive symbols, ui builders).
        // Must be in src/ui/ (Zig 0.15 strict module paths forbid cross-dir imports). A separate
        // reactive bench module with relative imports causes "file in two modules", so reactive is
        // re-exported via the facade and bench accesses it via `zenit.SignalOwner`.
        const zenit_facade_bench_module = b.createModule(.{
            .root_source_file = twins.path("src/ui/bench_facade.zig"),
            .target = target,
            .optimize = .fast,
        });
        // Cx re-export via facade needs sub-imports (same structure as ui_module)
        zenit_facade_bench_module.addImport("build_options", build_options_module);
        if (dev_preview) {
            zenit_facade_bench_module.addImport("zenit_yss_compiler", runtime_yss);
            zenit_facade_bench_module.addImport("zenit_token_resolver", runtime_tokens);
            zenit_facade_bench_module.addImport("zenit_token_model", runtime_token_model);
        }
        zenit_facade_bench_module.addImport("system_sdk", system_sdk_module);
        zenit_facade_bench_module.addImport("icon_ir", icon_ir_module);
        zenit_facade_bench_module.addImport("zenit_icons", icons_module);
        zenit_facade_bench_module.addImport("zenit_system_icons", system_icons_module);
        zenit_facade_bench_module.addImport("zenit_style_values", style_values_module);
        zenit_facade_bench_module.addImport("zenit_theme_provider", default_theme);
        zenit_facade_bench_module.addImport("text_core", text_core_module);
        wireUiIntegrationTests(b, zenit_facade_bench_module, text_packages);
        zenit_facade_bench_module.addImport("trace", trace_module);
        zenit_facade_bench_module.addImport("platform", platform_module);
        zenit_facade_bench_module.addImport("i18n", i18n_module);
        zenit_facade_bench_module.addImport("text", text_module); // v0.5 §5 GlyphRun pipeline
        zenit_facade_bench_module.addImport("svg_safety", svg_safety_module);
        const resource_pool_bench_module = b.createModule(.{
            .root_source_file = b.path("src/gpu/resource_pool.zig"),
            .target = target,
            .optimize = .fast,
        });

        const bench_module = b.createModule(.{
            .root_source_file = b.path("src/bench/main.zig"),
            .target = target,
            .optimize = .fast, // bench always uses ReleaseFast
        });
        bench_module.addImport("zenit", zenit_facade_bench_module);
        bench_module.addImport("resource_pool", resource_pool_bench_module);
        bench_module.addImport("i18n", i18n_module);

        const bench_exe = b.addExecutable(.{
            .name = "zenit_bench",
            .root_module = bench_module,
        });
        // v0.5-p3: text_layout gets char widths via CoreText bridge. ReleaseFast
        // dead-code elimination preserves bridge symbol refs => bench exe must
        // link CoreText bridge (same as ui_test).
        addCoreTextBridge(b, bench_exe);
        const bench_install = b.addInstallArtifact(bench_exe, .{});
        const bench_run = b.addRunArtifact(bench_exe);
        bench_run.step.dependOn(&bench_install.step);
        bench_run.addPassthruArgs();

        const bench_step = b.step("bench", "Run perf baselines (zig build bench [-- filter] [-- json=path])");
        bench_step.dependOn(&bench_run.step);
    }
    // Architecture-neutral names are the preferred entry points. Preserve the
    // old names as aliases for existing VM automation; both install one artifact.
    const historical_steps = b.allocator.dupe(*std.Build.Step.TopLevel, b.top_level_steps.values()) catch @panic("OOM");
    for (historical_steps) |top| {
        const prefix = "windows-arm64-";
        if (std.mem.startsWith(u8, top.step.name, prefix)) {
            const name = b.fmt("windows-{s}", .{top.step.name[prefix.len..]});
            b.step(name, "Build the Windows target selected by -Dwindows-arch").dependOn(&top.step);
        }
    }
    const build_config_tests = b.addTest(.{
        .root_module = b.createModule(.{ .root_source_file = b.path("build.zig"), .target = b.graph.host, .optimize = .debug }),
        .filters = &.{ "build paths match", "Windows stack reserve" },
    });
    b.step("test-build-config", "Verify build path matching and Windows stack reserve").dependOn(&b.addRunArtifact(build_config_tests).step);
    wireReflection(b);
    twins.attachDependencies();
}

// ============================================================================
// macOS native bridges
// ============================================================================

/// zenit required macOS native bridges: window + harness recording +
/// metal + coretext + image.
fn addLinuxNativeLibs(b: *std.Build, exe: *std.Build.Step.Compile) void {
    const mod = exe.root_module;
    for ([_][]const u8{ "vendor/vulkan-headers/include", "vendor/wayland/include", "vendor/xkbcommon-headers/include", "vendor/wayland/protocols" }) |path| mod.addIncludePath(b.path(path));
    mod.addCSourceFiles(.{ .files = &.{ "native/linux/vulkan_device.c", "native/linux/opengl_device.c", "native/linux/wayland/window.c", "native/linux/font_discovery.c", "native/linux/text_layout.c" }, .flags = &.{ linux_native_revision_flag, "-std=c11", "-D_POSIX_C_SOURCE=200809L", "-Wall", "-Wextra", "-Werror" } });
    mod.addCSourceFiles(.{ .files = &.{ "vendor/wayland/protocols/wayland-protocol.c", "vendor/wayland/protocols/xdg-shell-protocol.c", "vendor/wayland/protocols/fractional-scale-v1-protocol.c", "vendor/wayland/protocols/viewporter-protocol.c", "vendor/wayland/protocols/cursor-shape-v1-protocol.c", "vendor/wayland/protocols/tablet-v2-protocol.c", "vendor/wayland/protocols/text-input-unstable-v3-protocol.c" }, .flags = &.{"-std=c11"} });
    mod.linkSystemLibrary("dl", .{});
    mod.linkSystemLibrary("fontconfig", .{});
    addFreeTypeLibs(mod);
    mod.link_libc = true;
}

fn addMacOSNativeLibs(b: *std.Build, exe: *std.Build.Step.Compile) void {
    useDarwinUnwindTables(exe);
    if (exe.rootModuleTarget().os.tag == .linux) {
        addLinuxNativeLibs(b, exe);
        return;
    }
    addMacOSWindowBridge(b, exe);
    addMacOSScreenRecordingBridge(b, exe);
    addMacOSMetalBridge(b, exe);
    addCoreTextBridge(b, exe);
    addImageBridge(b, exe);
}

fn addMacOSScreenRecordingBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    exe.root_module.addCSourceFile(.{
        .file = b.path("native/macos/screen_recording_bridge.m"),
        .flags = macosNativeFlags(b, b),
    });
    exe.root_module.linkFramework("AVFoundation", .{});
    exe.root_module.linkFramework("CoreMedia", .{});
    exe.root_module.linkFramework("CoreVideo", .{});
    exe.root_module.linkFramework("Metal", .{});
    exe.root_module.linkFramework("CoreGraphics", .{});
    exe.root_module.linkFramework("Foundation", .{});
    exe.root_module.link_libc = true;
}

fn addMacOSWindowBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    exe.root_module.addCSourceFile(.{
        .file = b.path("native/macos/window_bridge.m"),
        .flags = macosNativeFlags(b, b),
    });
    exe.root_module.linkFramework("Cocoa", .{});
    exe.root_module.linkFramework("Metal", .{});
    exe.root_module.linkFramework("QuartzCore", .{});
    exe.root_module.linkFramework("IOSurface", .{});
    exe.root_module.linkFramework("CoreVideo", .{});
    exe.root_module.linkFramework("UniformTypeIdentifiers", .{});
    exe.root_module.link_libc = true;
}

fn addMacOSMetalBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    exe.root_module.addCSourceFile(.{
        .file = b.path("native/macos/metal_bridge.m"),
        .flags = macosNativeFlags(b, b),
    });
    exe.root_module.linkFramework("Metal", .{});
    exe.root_module.linkFramework("QuartzCore", .{});
    exe.root_module.linkFramework("Foundation", .{});
    exe.root_module.link_libc = true;
}

fn addCoreTextBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    if (exe.rootModuleTarget().os.tag == .linux) {
        exe.root_module.addCSourceFile(.{ .file = b.path("native/linux/font_discovery.c"), .flags = &.{"-std=c11"} });
        exe.root_module.addCSourceFile(.{ .file = b.path("native/linux/text_layout.c"), .flags = &.{"-std=c11"} });
        exe.root_module.linkSystemLibrary("fontconfig", .{});
        addFreeTypeLibs(exe.root_module);
        exe.root_module.link_libc = true;
        return;
    }
    exe.root_module.addCSourceFile(.{
        .file = b.path("native/macos/coretext_bridge.m"),
        .flags = macosNativeFlags(b, b),
    });
    exe.root_module.linkFramework("CoreText", .{});
    exe.root_module.linkFramework("CoreGraphics", .{});
    exe.root_module.linkFramework("CoreFoundation", .{});
    exe.root_module.linkFramework("Foundation", .{});
    exe.root_module.link_libc = true;
}

fn addImageBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    exe.root_module.addCSourceFile(.{
        .file = b.path("native/macos/image_bridge.m"),
        .flags = macosNativeFlags(b, b),
    });
    exe.root_module.linkFramework("ImageIO", .{});
    exe.root_module.linkFramework("CoreGraphics", .{});
    exe.root_module.linkFramework("CoreFoundation", .{});
    exe.root_module.linkFramework("Foundation", .{});
    exe.root_module.link_libc = true;
}

/// FreeType + HarfBuzz (Linux/Windows fallback; macOS uses CoreText)
fn addFreeTypeLibs(mod: *std.Build.Module) void {
    mod.linkSystemLibrary("freetype2", .{});
    mod.linkSystemLibrary("harfbuzz", .{});
    if (mod.resolved_target.?.result.os.tag == .linux) {
        mod.linkSystemLibrary("pangoft2", .{});
        mod.linkSystemLibrary("pangocairo", .{});
        mod.linkSystemLibrary("cairo", .{});
    }
}

/// Host translator output participates in Zig's cache and dependency graph.
/// Consumers can obtain the compiler via zenit_dependency.artifact("yix").
/// Import neighboring source files as named modules until directory mirroring and import
/// dependency files land in M2.
/// Repository-internal source file paths: when generating/checking twin files before build
/// (-Dyix-gen=write|check), include a dependency on that step so modules referencing the
/// output are automatically ordered after generation.
const YixTwins = struct {
    b: *std.Build,
    step: ?*std.Build.Step,

    paths: std.ArrayList([]const u8) = .empty,

    fn path(t: *YixTwins, sub: []const u8) std.Build.LazyPath {
        t.paths.append(t.b.allocator, sub) catch @panic("OOM");
        return t.b.path(sub);
    }

    fn attachDependencies(t: *YixTwins) void {
        const generation = t.step orelse return;
        var seen: std.AutoHashMap(*std.Build.Step, void) = .init(t.b.allocator);
        defer seen.deinit();
        for (t.b.top_level_steps.values()) |top| t.visit(&top.step, generation, &seen);
    }

    fn visit(t: *YixTwins, step: *std.Build.Step, generation: *std.Build.Step, seen: *std.AutoHashMap(*std.Build.Step, void)) void {
        const entry = seen.getOrPut(step) catch @panic("OOM");
        if (entry.found_existing) return;
        for (step.dependencies.items) |dep| t.visit(dep, generation, seen);
        const compile = step.cast(std.Build.Step.Compile) orelse return;
        for (compile.root_module.getGraph().modules) |mod| {
            const root = mod.root_source_file orelse continue;
            const source = switch (root) {
                .src_path => |sp| if (sp.owner == t.b) sp.sub_path else continue,
                else => continue,
            };
            for (t.paths.items) |path_| {
                if (buildPathEqual(source, path_)) {
                    step.dependOn(generation);
                    return;
                }
            }
        }
    }
};

/// .yix / .yss files and twins registered as step inputs; `zig build
/// --watch` reruns generation on source changes.
fn addYixInputs(b: *std.Build, run: *std.Build.Step.Run, root: []const u8) void {
    var dir = b.root.openDir(b.graph.io, root, .{ .iterate = true }) catch return;
    defer dir.close(b.graph.io);
    var walker = dir.walk(b.allocator) catch @panic("OOM");
    defer walker.deinit();
    while (walker.next(b.graph.io) catch null) |entry| {
        if (entry.kind != .file) continue;
        const source = std.mem.endsWith(u8, entry.basename, ".yix") or std.mem.endsWith(u8, entry.basename, ".yss");
        const twin = entry.basename[0] == '_' and (std.mem.endsWith(u8, entry.basename, ".yix.zig") or std.mem.endsWith(u8, entry.basename, ".yss.zig"));
        if (!source and !twin) continue;
        run.addFileInput(b.path(b.pathJoin(&.{ root, entry.path })));
    }
}

pub fn translateYix(b: *std.Build, compiler: *std.Build.Step.Compile, source: std.Build.LazyPath, output_name: []const u8) std.Build.LazyPath {
    const run = b.addRunArtifact(compiler);
    run.setCwd(b.path("."));
    run.addFileArg(source);
    return run.addOutputFileArg(output_name);
}

// UI options stay local to their graph. The shared native implementation has a
// distinct source root, so LP2/release configurations can coexist without giving
// the same Zig file to multiple modules in one compilation.
fn createUiEnvironment(b: *std.Build, source: *std.Build.Module, native: *std.Build.Module) *std.Build.Module {
    const environment = b.createModule(.{
        .root_source_file = b.path("src/ui_environment.zig"),
        .target = source.resolved_target,
        .optimize = source.optimize,
    });
    environment.addImport("zenit_native_environment", native);
    environment.addImport("build_options", source.import_table.get("build_options").?);
    for ([_][]const u8{ "zenit_yss_compiler", "zenit_token_resolver", "zenit_token_model", "lp2_fixtures", "lp3_fixtures", "lp4_fixture" }) |name| {
        if (source.import_table.get(name)) |dependency| environment.addImport(name, dependency);
    }
    return environment;
}

/// Whether process-environment overrides (diagnostic switches, e2e RPC paths)
/// reach src/environment.zig and the macOS bridges. Defaults to automation
/// (-Dtest-mode), dev-preview and Debug builds so formal release Apps use framework
/// defaults; -Dautomation-env=true/false overrides. build() declares the
/// options; this reads them back from the owning Zenit builder, so bridge
/// helpers given a dependency's builder see that dependency's arguments.
/// Explicit native automation boundary for consumer App sources; see
/// native/automation_environment.h.
fn nativeAutomationFlag(b: *std.Build) []const u8 {
    return if (automationBuild(b)) "-DZENIT_AUTOMATION_ENVIRONMENT=1" else "-DZENIT_AUTOMATION_ENVIRONMENT=0";
}

fn automationBuild(b: *std.Build) bool {
    if (userBoolOption(b, "automation-env")) |explicit| return explicit;
    if (userBoolOption(b, "test-mode") orelse false) return true;
    // Dev preview sessions are configured through ZENIT_DEV_* (dev_control).
    if (userBoolOption(b, "dev-preview") orelse false) return true;
    const mode: std.builtin.Optimize = if (b.user_input_options.get("optimize")) |value| switch (value) {
        .scalar => |text| std.builtin.Optimize.fromString(text) orelse .debug,
        else => .debug,
    } else if (b.graph.release_mode == .off) .debug else .fast;
    return mode == .debug;
}

fn userBoolOption(b: *std.Build, name: []const u8) ?bool {
    const value = b.user_input_options.get(name) orelse return null;
    return switch (value) {
        .flag => true,
        .scalar => |text| std.mem.eql(u8, text, "true"),
        else => null,
    };
}

fn automationOptions(b: *std.Build, enabled: bool, formal_probe: bool) *std.Build.Step.Options {
    const options = b.addOptions();
    options.addOption(bool, "enabled", enabled);
    // Lets the dedicated test graph observe the formal configuration, which
    // ordinary test builds otherwise override.
    options.addOption(bool, "formal_probe", formal_probe);
    return options;
}

fn isUiModule(mod: *std.Build.Module) bool {
    const root = mod.root_source_file orelse return false;
    return switch (root) {
        .src_path => |sp| std.mem.startsWith(u8, sp.sub_path, "src/ui/") or std.mem.startsWith(u8, sp.sub_path, "src\\ui\\"),
        else => false,
    };
}

fn isSelfContainedSupportModule(mod: *std.Build.Module) bool {
    const root = mod.root_source_file orelse return false;
    const source = switch (root) {
        .src_path => |sp| sp.sub_path,
        else => return false,
    };
    for ([_][]const u8{ "src/environment.zig", "src/time.zig", "src/reflection.zig", "src/svg_safety.zig", "src/corner_radii.zig", "src/genie_warp.zig" }) |path| {
        if (buildPathEqual(source, path)) return true;
    }
    return false;
}

fn wireReflection(b: *std.Build) void {
    const reflection = b.createModule(.{ .root_source_file = b.path("src/reflection.zig") });
    var seen: std.AutoHashMap(*std.Build.Module, void) = .init(b.allocator);
    defer seen.deinit();
    var headers: std.StringHashMap(*std.Build.Module) = .init(b.allocator);
    defer headers.deinit();
    const clock = b.createModule(.{ .root_source_file = b.path("src/time.zig") });
    const corner_radii = b.createModule(.{ .root_source_file = b.path("src/corner_radii.zig") });
    const genie_warp = b.createModule(.{ .root_source_file = b.path("src/genie_warp.zig") });
    const environment = b.createModule(.{ .root_source_file = b.path("src/environment.zig"), .link_libc = true });
    environment.addOptions("automation_options", automationOptions(b, automationBuild(b), false));
    var environments: std.AutoHashMap(*std.Build.Module, *std.Build.Module) = .init(b.allocator);
    defer environments.deinit();
    for (b.modules.values()) |mod| wireReflectionModule(b, mod, reflection, clock, environment, corner_radii, genie_warp, &environments, &headers, &seen);
    var steps: std.AutoHashMap(*std.Build.Step, void) = .init(b.allocator);
    defer steps.deinit();
    for (b.top_level_steps.values()) |top| wireReflectionStep(b, &top.step, reflection, clock, environment, corner_radii, genie_warp, &environments, &headers, &seen, &steps);
}

fn wireReflectionModule(b: *std.Build, root: *std.Build.Module, reflection: *std.Build.Module, clock: *std.Build.Module, environment: *std.Build.Module, corner_radii: *std.Build.Module, genie_warp: *std.Build.Module, environments: *std.AutoHashMap(*std.Build.Module, *std.Build.Module), headers: *std.StringHashMap(*std.Build.Module), seen: *std.AutoHashMap(*std.Build.Module, void)) void {
    const graph = root.getGraph();
    for (graph.modules) |mod| {
        const entry = seen.getOrPut(mod) catch @panic("OOM");
        if (entry.found_existing) continue;
        // Freestanding graphs supply their own target-specific support modules;
        // attaching the shared native environment would pull libc back in.
        if (mod.resolved_target) |t| {
            if (t.result.os.tag == .freestanding or t.result.cpu.arch.isWasm()) continue;
        }
        // These roots import only std/builtin. Injecting the shared environment
        // into an environment unit-test root gives one file to two modules.
        // C/C++-only contract executables have no Zig root. Injecting Zig
        // imports creates a source-less -Mroot rejected by Zig 0.17's startup.
        if (mod.root_source_file != null and mod.owner == b and mod != reflection and !isSelfContainedSupportModule(mod)) {
            mod.addImport("zenit_reflection", reflection);
            if (mod != clock) mod.addImport("zenit_time", clock);
            if (mod != corner_radii) mod.addImport("zenit_corner_radii", corner_radii);
            if (mod != genie_warp) mod.addImport("zenit_genie_warp", genie_warp);
            if (mod != environment) {
                var selected = environment;
                if (isUiModule(mod)) {
                    if (mod.import_table.get("build_options")) |options| {
                        const entry_ = environments.getOrPut(options) catch @panic("OOM");
                        if (!entry_.found_existing) entry_.value_ptr.* = createUiEnvironment(b, mod, environment);
                        selected = entry_.value_ptr.*;
                    }
                }
                mod.addImport("zenit_environment", selected);
            }
            wireCHeaders(b, mod, headers);
        }
        mod.cached_graph = .{ .modules = &.{}, .names = &.{} };
    }
}

fn wireReflectionStep(b: *std.Build, step: *std.Build.Step, reflection: *std.Build.Module, clock: *std.Build.Module, environment: *std.Build.Module, corner_radii: *std.Build.Module, genie_warp: *std.Build.Module, environments: *std.AutoHashMap(*std.Build.Module, *std.Build.Module), headers: *std.StringHashMap(*std.Build.Module), seen: *std.AutoHashMap(*std.Build.Module, void), steps: *std.AutoHashMap(*std.Build.Step, void)) void {
    const entry = steps.getOrPut(step) catch @panic("OOM");
    if (entry.found_existing) return;
    for (step.dependencies.items) |dep| wireReflectionStep(b, dep, reflection, clock, environment, corner_radii, genie_warp, environments, headers, seen, steps);
    if (step.cast(std.Build.Step.Compile)) |compile| wireReflectionModule(b, compile.root_module, reflection, clock, environment, corner_radii, genie_warp, environments, headers, seen);
}

fn windowsStackReserve(existing: ?u64) u64 {
    return @max(existing orelse 0, 32 * 1024 * 1024);
}

test "Windows stack reserve preserves larger consumer settings" {
    try std.testing.expectEqual(@as(u64, 32 * 1024 * 1024), windowsStackReserve(null));
    try std.testing.expectEqual(@as(u64, 32 * 1024 * 1024), windowsStackReserve(16 * 1024 * 1024));
    try std.testing.expectEqual(@as(u64, 64 * 1024 * 1024), windowsStackReserve(64 * 1024 * 1024));
}

// Build.Module duplicates LazyPath with host-native separators. Match registered
// repository paths independently of the build host, including mixed separators.
fn buildPathEqual(actual: []const u8, registered: []const u8) bool {
    if (actual.len != registered.len) return false;
    for (actual, registered) |a, r| {
        if (a == r) continue;
        if ((a == '/' or a == '\\') and (r == '/' or r == '\\')) continue;
        return false;
    }
    return true;
}

test "build paths match Windows and POSIX module roots" {
    try std.testing.expect(buildPathEqual("src/ui/ui.zig", "src/ui/ui.zig"));
    try std.testing.expect(buildPathEqual("src\\ui\\ui.zig", "src/ui/ui.zig"));
    try std.testing.expect(buildPathEqual("src/ui\\components\\calendar/mod.zig", "src/ui/components/calendar/mod.zig"));
    try std.testing.expect(buildPathEqual("src/text/text.zig", "src\\text\\text.zig"));
    try std.testing.expect(!buildPathEqual("src/ui/tests_root.zig", "src/ui/ui.zig"));
    try std.testing.expect(!buildPathEqual("src/ui/ui.zig.bak", "src/ui/ui.zig"));
}

fn wireCHeaders(b: *std.Build, mod: *std.Build.Module, cache: *std.StringHashMap(*std.Build.Module)) void {
    const root = mod.root_source_file orelse return;
    const source = switch (root) {
        .src_path => |sp| sp.sub_path,
        else => return,
    };
    const target = mod.resolved_target orelse b.graph.host;
    const triple = target.query.zigTriple(b.allocator) catch @panic("OOM");
    if (buildPathEqual(source, "src/ui/ui.zig") or
        buildPathEqual(source, "src/ui/components/mod.zig") or
        buildPathEqual(source, "src/ui/tests_root.zig") or
        buildPathEqual(source, "src/ui/ui_test_root.zig") or
        buildPathEqual(source, "src/ui/ui_suite_tests_root.zig") or
        buildPathEqual(source, "src/ui/preview_tests_root.zig") or
        buildPathEqual(source, "src/ui/bench_facade.zig") or
        buildPathEqual(source, "src/ui/components/calendar/mod.zig"))
    {
        // Browser builds read the date from the host (calendar/mod.zig is_wasm).
        if (target.result.cpu.arch.isWasm()) return;
        const key = b.fmt("calendar-{s}", .{triple});
        if (cache.get(key)) |cached| {
            mod.addImport("calendar_time", cached);
            return;
        }
        const translated = b.addTranslateC(.{
            .root_source_file = b.path("native/c_headers/calendar_time.h"),
            .target = target,
            .optimize = .debug,
        });
        const c_module = translated.createModule();
        cache.put(key, c_module) catch @panic("OOM");
        mod.addImport("calendar_time", c_module);
    }
    if (buildPathEqual(source, "src/text/text.zig") and target.result.os.tag != .macos and target.result.os.tag != .windows and target.result.os.tag != .freestanding and !target.result.cpu.arch.isWasm()) {
        const key = b.fmt("freetype-{s}", .{triple});
        if (cache.get(key)) |cached| {
            mod.addImport("text_freetype_c", cached);
            return;
        }
        const translated = b.addTranslateC(.{
            .root_source_file = b.path("native/c_headers/text_freetype.h"),
            .target = target,
            .optimize = .debug,
        });
        translated.linkSystemLibrary("freetype2", .{});
        translated.linkSystemLibrary("harfbuzz", .{});
        const c_module = translated.createModule();
        cache.put(key, c_module) catch @panic("OOM");
        mod.addImport("text_freetype_c", c_module);
    }
}

// Clone only Zig sources/imports: the freestanding closure must not inherit
// native C sources, frameworks, libc or include/link configuration.
fn wasmModule(b: *std.Build, source: *std.Build.Module, target: std.Build.ResolvedTarget, seen: *std.AutoHashMap(*std.Build.Module, *std.Build.Module)) *std.Build.Module {
    if (seen.get(source)) |module| return module;
    const module = b.createModule(.{ .root_source_file = source.root_source_file, .target = target, .optimize = .ReleaseSmall });
    seen.put(source, module) catch @panic("OOM");
    var it = source.import_table.iterator();
    while (it.next()) |entry| module.addImport(entry.key_ptr.*, wasmModule(b, entry.value_ptr.*, target, seen));
    return module;
}

fn webTarget(b: *std.Build) std.Build.ResolvedTarget {
    return b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .wasi,
        .cpu_model = .{ .explicit = &std.Target.wasm.cpu.generic },
        .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .reference_types, .bulk_memory }),
    });
}

/// wasm32 clone of the `ui` closure for the Web DOM host. `zb` is zenit's own
/// builder (paths resolve inside the zenit package, also when used as a dependency).
fn webUiModule(zb: *std.Build, ui: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    var seen: std.AutoHashMap(*std.Build.Module, *std.Build.Module) = .init(zb.allocator);
    defer seen.deinit();
    const ui_wasm = wasmModule(zb, ui, target, &seen);
    const core_wasm = ui_wasm.import_table.get("core") orelse ui_wasm;
    const native_environment = zb.createModule(.{ .root_source_file = zb.path("src/environment.zig"), .target = target, .optimize = optimize });
    // As the wasm smoke build: a target keeps wireReflection from attaching the libc environment.
    const wasm_automation = automationOptions(zb, automationBuild(zb), false).createModule();
    wasm_automation.resolved_target = target;
    native_environment.addImport("automation_options", wasm_automation);
    const environment = createUiEnvironment(zb, core_wasm, native_environment);
    const clock = zb.createModule(.{ .root_source_file = zb.path("src/time.zig"), .target = target, .optimize = optimize });
    const corner_radii = zb.createModule(.{ .root_source_file = zb.path("src/corner_radii.zig"), .target = target, .optimize = optimize });
    const genie_warp = zb.createModule(.{ .root_source_file = zb.path("src/genie_warp.zig"), .target = target, .optimize = optimize });
    const reflection = zb.createModule(.{ .root_source_file = zb.path("src/reflection.zig"), .target = target, .optimize = optimize });
    var modules = seen.valueIterator();
    while (modules.next()) |module| {
        module.*.optimize = optimize;
        module.*.addImport("zenit_environment", environment);
        module.*.addImport("zenit_time", clock);
        module.*.addImport("zenit_corner_radii", corner_radii);
        module.*.addImport("zenit_genie_warp", genie_warp);
        module.*.addImport("zenit_reflection", reflection);
    }
    // Glass (docs/WEB_GLASS_DESIGN.md §5): zenit's own renderer on the record GPU
    // backend; the browser replays the stream (web/runtime/zenit-glass.mjs).
    const gpu_options = zb.addOptions();
    gpu_options.addOption([]const u8, "gpu_backend", "record");
    const web_gpu = zb.createModule(.{ .root_source_file = zb.path("src/gpu/gpu.zig"), .target = target, .optimize = optimize });
    web_gpu.addOptions("build_options", gpu_options);
    const web_render = zb.createModule(.{ .root_source_file = zb.path("src/render/render.zig"), .target = target, .optimize = optimize });
    web_render.addImport("gpu", web_gpu);
    for ([_][]const u8{ "text", "text_primitives", "trace", "icon_ir", "svg_safety", "svg" }) |name| {
        web_render.addImport(name, core_wasm.import_table.get(name) orelse @panic("web render: core lacks module"));
    }
    for ([_]*std.Build.Module{ web_gpu, web_render }) |module| {
        // The renderer reads its debug switches from the native environment module.
        module.addImport("zenit_environment", native_environment);
        module.addImport("zenit_time", clock);
        module.addImport("zenit_corner_radii", corner_radii);
        module.addImport("zenit_genie_warp", genie_warp);
        module.addImport("zenit_reflection", reflection);
    }
    core_wasm.addImport("render", web_render);
    core_wasm.addImport("gpu", web_gpu);
    return ui_wasm;
}

fn addCoreGraphCheck(b: *std.Build, gate: *std.Build.Step, root: *std.Build.Module) void {
    const tool = b.addExecutable(.{ .name = "check-core-graph", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/check_core_graph.zig"),
        .target = b.graph.host,
    }) });
    const run = b.addRunArtifact(tool);
    for (root.getGraph().modules) |module| {
        if (module.root_source_file) |source| {
            run.addArg("--source");
            run.addFileArg(source);
        }
        for (module.import_table.keys()) |name| run.addArgs(&.{ "--import", name });
    }
    // Relative imports are read by the checker rather than declared as Run
    // input files, so rerun the checker even if all module roots are unchanged.
    run.has_side_effects = true;
    gate.dependOn(&run.step);
    const negative_cases = b.addSystemCommand(&.{"node"});
    negative_cases.addFileArg(b.path("scripts/check_core_graph.test.mjs"));
    negative_cases.addArtifactArg(tool);
    gate.dependOn(&negative_cases.step);
}

fn addWebGraphReport(b: *std.Build, gate: *std.Build.Step, demos: []const *std.Build.Step.Compile) void {
    var report = std.Io.Writer.Allocating.init(b.allocator);
    const out = &report.writer;
    out.writeAll("wasm\tmodule_id\tsource\timport_name\ttarget_module_id\n") catch @panic("OOM");
    for (demos) |demo| {
        const graph = demo.root_module.getGraph();
        for (graph.modules, 0..) |module, id| {
            const source = if (module.root_source_file) |file| switch (file) {
                .src_path => |path| path.sub_path,
                else => "<generated>",
            } else "<none>";
            out.print("{s}\t{d}\t{s}\t\t\n", .{ demo.name, id, source }) catch @panic("OOM");
            for (module.import_table.keys(), module.import_table.values()) |name, dependency| {
                const target_id = std.mem.indexOfScalar(*std.Build.Module, graph.modules, dependency).?;
                out.print("{s}\t{d}\t{s}\t{s}\t{d}\n", .{ demo.name, id, source, name, target_id }) catch @panic("OOM");
            }
        }
    }
    const file = b.addWriteFiles().add("web-wasm-module-graphs.tsv", report.written());
    gate.dependOn(&b.addInstallFile(file, "share/zenit/web-wasm-module-graphs.tsv").step);
}

fn webCoreExecutable(b: *std.Build, zb: *std.Build, core: *std.Build.Module, name: []const u8, source: std.Build.LazyPath, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const target = webTarget(b);
    const root = b.createModule(.{ .root_source_file = source, .target = target, .optimize = optimize });
    root.addImport("core", webUiModule(zb, core, target, optimize));
    return webExecutable(b, name, root);
}

pub const WebCoreAppOptions = struct {
    name: []const u8,
    root_source_file: std.Build.LazyPath,
    optimize: std.builtin.OptimizeMode = .ReleaseSmall,
};

/// Build a browser app whose root imports core. Use core.web.exportApp and
/// installWebRuntime to host the same binary with either DOM or Canvas.
pub fn addWebCoreApp(b: *std.Build, zenit_dep: *std.Build.Dependency, options: WebCoreAppOptions) *std.Build.Step.Compile {
    return webCoreExecutable(b, zenit_dep.builder, zenit_dep.module("core"), options.name, options.root_source_file, options.optimize);
}

/// Linear-memory stack of a Web host app: the reserve of the desktop main thread
/// (8 MiB on macOS and Linux), so a view that mounts on desktop also mounts in the
/// browser. A ui.view tree is a by-value comptime-typed struct, built and copied in
/// the frame of the function that declares it (megabytes for a large view); below
/// that frame an overflow traps as "memory access out of bounds" and leaves
/// __stack_pointer unwound, so every later call into the instance traps too.
/// A consumer may raise `stack_size` on the step addWebApp / addWebCoreApp returns.
/// Gate: `zig build test-web-storybook` mounts every story and bounds the peak.
const web_stack_size: u64 = 8 * 1024 * 1024;

fn webExecutable(b: *std.Build, name: []const u8, root: *std.Build.Module) *std.Build.Step.Compile {
    const wasm = b.addExecutable(.{ .name = name, .root_module = root });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    wasm.stack_size = web_stack_size;
    return wasm;
}

/// Web DOM host demo inside this repository.
fn addWebWasm(b: *std.Build, ui: *std.Build.Module, name: []const u8, root_path: []const u8, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const target = webTarget(b);
    const root = b.createModule(.{ .root_source_file = b.path(root_path), .target = target, .optimize = optimize });
    root.addImport("ui", webUiModule(b, ui, target, optimize));
    return webExecutable(b, name, root);
}

pub const WebAppOptions = struct {
    name: []const u8,
    root_source_file: std.Build.LazyPath,
    optimize: std.builtin.OptimizeMode = .ReleaseSmall,
    icon_provider: ?IconProvider = null,
    theme_provider: ?*std.Build.Module = null,
};

/// Consumer API: build an app's wasm for the Web DOM host. The root file imports
/// `ui` and declares `panic`, `std_options_debug_io` and `ui.web.exportApp(App)`
/// (see examples/web_dom/app.zig). Add further wasm-targeted imports to
/// `result.root_module` (use `webTargetFor(b)`). Pair with `installWebRuntime`.
pub fn addWebApp(b: *std.Build, zenit_dep: *std.Build.Dependency, options: WebAppOptions) *std.Build.Step.Compile {
    const ui_module = zenit_dep.module("ui");
    if (options.theme_provider) |provider| wireThemeProvider(ui_module, provider);
    if (options.icon_provider) |provider| wireIconProvider(ui_module, zenit_dep.module("icon_ir"), provider);
    const target = webTarget(b);
    const root = b.createModule(.{ .root_source_file = options.root_source_file, .target = target, .optimize = options.optimize });
    const ui_wasm = webUiModule(zenit_dep.builder, ui_module, target, options.optimize);
    root.addImport("ui", ui_wasm);
    // Same icon_ir instance as ui (app icon assets must share the Asset type).
    if (ui_wasm.import_table.get("icon_ir")) |icon_ir| root.addImport("icon_ir", icon_ir);
    // Browser zenit_app: same API names, browser-driven run loop.
    const web_app = b.createModule(.{ .root_source_file = zenit_dep.path("src/web_app/app.zig"), .target = target, .optimize = options.optimize });
    web_app.addImport("ui", ui_wasm);
    if (ui_wasm.import_table.get("system_sdk")) |sdk| web_app.addImport("system_sdk", sdk);
    root.addImport("zenit_app", web_app);
    return webExecutable(b, options.name, root);
}

pub const WebCssOptions = struct {
    /// Module whose pub decls are ui.css / ui.cva values (a styles.zig or YSS twin).
    styles: *std.Build.Module,
    /// Class prefix (`.<prefix>-<decl>`).
    prefix: []const u8,
    /// Output file name.
    name: []const u8 = "styles.css",
};

/// Consumer API: build-time CSS for the Web DOM host (zero runtime). Returns the
/// generated stylesheet; install it next to the wasm. `styles` must import `ui`
/// from this zenit dependency (host target).
pub fn addWebCss(b: *std.Build, zenit_dep: *std.Build.Dependency, options: WebCssOptions) std.Build.LazyPath {
    return webCssImpl(b, zenit_dep.builder, zenit_dep.module("ui"), options, zenit_dep);
}

fn webCssImpl(b: *std.Build, zb: *std.Build, ui: *std.Build.Module, options: WebCssOptions, zenit_dep: ?*std.Build.Dependency) std.Build.LazyPath {
    const opts = b.addOptions();
    opts.addOption([]const u8, "prefix", options.prefix);
    const root = b.createModule(.{ .root_source_file = zb.path("tools/web_css/main.zig"), .target = b.graph.host, .optimize = .Debug });
    root.addImport("ui", ui);
    root.addImport("styles", options.styles);
    root.addImport("web_css_options", opts.createModule());
    const exe = b.addExecutable(.{ .name = "zenit-web-css", .root_module = root });
    if (zenit_dep) |dep| addNativeLibs(dep, exe) else addCoreTextBridge(b, exe);
    const run = b.addRunArtifact(exe);
    const out = run.addOutputFileArg(options.name);
    run.addArg(options.prefix);
    return out;
}

pub fn webTargetFor(b: *std.Build) std.Build.ResolvedTarget {
    return webTarget(b);
}

/// Install zenit's JS runtime (zenit-dom.mjs) under `<prefix>/<subdir>`.
pub fn installWebRuntime(b: *std.Build, zenit_dep: *std.Build.Dependency, subdir: []const u8) *std.Build.Step {
    const step = b.step(b.fmt("zenit-web-runtime-{s}", .{subdir}), "Install zenit's Web DOM runtime + build-time atomic stylesheet");
    step.dependOn(&b.addInstallDirectory(.{ .source_dir = zenit_dep.path("web/runtime"), .install_dir = .prefix, .install_subdir = subdir }).step);
    const atoms = webAtomsCss(b, zenit_dep.builder, zenit_dep.module("core"), zenit_dep);
    step.dependOn(&b.addInstallFile(atoms, b.fmt("{s}/zenit-atoms.css", .{subdir})).step);
    return step;
}

/// Build-time atomic stylesheet for the Web DOM host (tools/web_css/atoms.zig):
/// every enumerable atom + theme-token colour as a class rule. Zero runtime.
fn webAtomsCss(b: *std.Build, zb: *std.Build, core: *std.Build.Module, zenit_dep: ?*std.Build.Dependency) std.Build.LazyPath {
    const root = b.createModule(.{ .root_source_file = zb.path("tools/web_css/atoms.zig"), .target = b.graph.host, .optimize = .Debug });
    root.addImport("core", core);
    const exe = b.addExecutable(.{ .name = "zenit-web-atoms", .root_module = root });
    if (zenit_dep) |dep| addNativeLibs(dep, exe) else addCoreTextBridge(b, exe);
    const run = b.addRunArtifact(exe);
    return run.addOutputFileArg("zenit-atoms.css");
}

fn addWasmGate(b: *std.Build, ui: *std.Build.Module) *std.Build.Step {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .wasm32,
        .os_tag = .freestanding,
        .cpu_model = .{ .explicit = &std.Target.wasm.cpu.generic },
        .cpu_features_add = std.Target.wasm.featureSet(&.{ .simd128, .reference_types }),
    });
    var seen: std.AutoHashMap(*std.Build.Module, *std.Build.Module) = .init(b.allocator);
    defer seen.deinit();
    const root = wasmModule(b, ui, target, &seen);
    root.root_source_file = b.path("src/ui/wasm_smoke.zig");
    const native_environment = b.createModule(.{ .root_source_file = b.path("src/environment.zig"), .target = target, .optimize = .ReleaseSmall });
    // A target keeps wireReflection from attaching the libc environment to it.
    const wasm_automation = automationOptions(b, automationBuild(b), false).createModule();
    wasm_automation.resolved_target = target;
    native_environment.addImport("automation_options", wasm_automation);
    const environment = createUiEnvironment(b, root, native_environment);
    const clock = b.createModule(.{ .root_source_file = b.path("src/time.zig"), .target = target, .optimize = .ReleaseSmall });
    const corner_radii = b.createModule(.{ .root_source_file = b.path("src/corner_radii.zig"), .target = target, .optimize = .ReleaseSmall });
    const genie_warp = b.createModule(.{ .root_source_file = b.path("src/genie_warp.zig"), .target = target, .optimize = .ReleaseSmall });
    const reflection = b.createModule(.{ .root_source_file = b.path("src/reflection.zig"), .target = target, .optimize = .ReleaseSmall });
    var modules = seen.valueIterator();
    while (modules.next()) |module| {
        module.*.addImport("zenit_environment", environment);
        module.*.addImport("zenit_time", clock);
        module.*.addImport("zenit_corner_radii", corner_radii);
        module.*.addImport("zenit_genie_warp", genie_warp);
        module.*.addImport("zenit_reflection", reflection);
    }
    const wasm = b.addExecutable(.{ .name = "zenit-smoke", .root_module = root });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    wasm.stack_size = 2 * 1024 * 1024;
    const install = b.addInstallArtifact(wasm, .{});

    const native = cloneModule(b, ui);
    native.root_source_file = b.path("src/ui/wasm_smoke.zig");
    const oracle_root = b.createModule(.{ .root_source_file = b.path("tools/wasm_native_oracle.zig"), .target = b.graph.host, .optimize = .debug });
    oracle_root.addImport("smoke", native);
    const oracle = b.addExecutable(.{ .name = "wasm-native-oracle", .root_module = oracle_root });
    addWasmOracleBridge(b, oracle);
    const run_oracle = b.addRunArtifact(oracle);
    const expected = run_oracle.captureStdOut(.{});
    const tests = b.addTest(.{ .root_module = cloneModule(b, native), .filters = &.{"wasm smoke native"} });
    addWasmOracleBridge(b, tests);
    const run_tests = b.addRunArtifact(tests);
    const run = b.addSystemCommand(&.{ "node", "scripts/check_wasm.mjs" });
    run.addFileArg(wasm.getEmittedBin());
    run.addFileArg(expected);
    // Native allocation leaks/test failures must fail before smoke execution.
    run.step.dependOn(&run_tests.step);
    run.step.dependOn(&install.step);
    run.step.dependOn(&b.addInstallFile(expected, "share/zenit/wasm-native-oracle.json").step);
    const gate = b.step("check-wasm", "Verify WebAssembly build and runtime contracts");
    gate.dependOn(&run.step);
    const controller_tests = b.addSystemCommand(&.{ "node", "scripts/check_wasm.test.mjs" });
    gate.dependOn(&controller_tests.step);
    return gate;
}

fn addWasmOracleBridge(b: *std.Build, exe: *std.Build.Step.Compile) void {
    if (exe.rootModuleTarget().os.tag == .windows) {
        exe.root_module.addCSourceFile(.{ .file = b.path("native/windows/dwrite_bridge.cpp"), .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-rtti" } });
        for ([_][]const u8{ "dwrite", "d2d1", "ole32", "windowscodecs", "dxguid", "user32" }) |library| exe.root_module.linkSystemLibrary(library, .{});
        exe.root_module.link_libc = true;
        exe.root_module.link_libcpp = true;
    } else {
        addCoreTextBridge(b, exe);
    }
}
