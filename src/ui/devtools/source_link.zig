//! DevTools "goto source": resolve a node's `component_name` to a source
//! location and open it in an external editor.
//!
//! The name->location table is produced offline by `tools/gen_component_index.zig`
//! (AST scan of `component_name = "..."` assignments); see that file for why the
//! locations are scanned rather than captured with `@src()`.
//!
//! Two tables are consulted: zenit's own (compiled in) and, optionally, one
//! registered by the host app for its components. Paths in both are relative to
//! their respective source roots, which the app supplies at runtime via
//! `configure`, a built binary has no idea where its sources live.
const std = @import("std");
const builtin = @import("builtin");

const framework_index = @import("component_index_generated.zig");
const editor_launch_unsupported = builtin.os.tag == .wasi or builtin.target.cpu.arch == .wasm32;

pub const Entry = framework_index.Entry;

/// A generated index plus the absolute path its entries are relative to.
pub const IndexSource = struct {
    entries: []const Entry,
    /// Absolute path of the source root; entry `file`s are joined onto it.
    root: []const u8,
};

pub const Resolved = @import("core").ui_core.internal.inspection.SourceLocation;

/// Editor launch command. `{file}`, `{line}`, `{col}` are substituted.
pub const EditorCommand = []const []const u8;

/// VS Code / Cursor style: `code --goto path:line:col`.
pub const default_editor: EditorCommand = &.{ "code", "--goto", "{file}:{line}:{col}" };

pub const OpenHook = *const fn (loc: Resolved) void;

var g_framework_root: ?[]const u8 = null;
var g_app: ?IndexSource = null;
var g_editor: EditorCommand = default_editor;
var g_open_hook: ?OpenHook = null;

/// Test-only hook: intercept `open()` calls without spawning an external editor.
pub fn setOpenHookForTest(hook: ?OpenHook) void {
    g_open_hook = hook;
}

/// Point the resolver at on-disk sources. Call once at startup from an app that
/// wants goto-source; without it nothing resolves and DevTools shows no button.
///
/// `framework_root` is the absolute path of the zenit checkout (entries are
/// relative to it); pass null if zenit's sources are not available locally.
/// `app` is the host app's generated index, if it has one.
pub fn configure(opts: struct {
    framework_root: ?[]const u8 = null,
    app: ?IndexSource = null,
    editor: ?EditorCommand = null,
}) void {
    g_framework_root = opts.framework_root;
    g_app = opts.app;
    if (opts.editor) |e| g_editor = e;

    // findIn is binary search; if the app's supplied index is not sorted by name, it silently
    // MISSes (final eql check prevents mismatches, but lookup failure = goto button never shows,
    // extremely hard to debug). In Debug builds, enforce the contract at configure time.
    if (builtin.mode == .debug) {
        if (opts.app) |app| {
            var i: usize = 1;
            while (i < app.entries.len) : (i += 1) {
                std.debug.assert(!std.mem.lessThan(u8, app.entries[i].name, app.entries[i - 1].name));
            }
        }
    }
}

/// True if any index is usable, DevTools uses this to decide whether to render
/// the goto affordance at all.
pub fn isConfigured() bool {
    return g_framework_root != null or g_app != null;
}

/// True when DevTools Locator can resolve either Yix/index roots or DWARF addresses.
pub fn isLocatorAvailable() bool {
    return isConfigured() or addressResolutionAvailable();
}

/// Runtime-address goto-source requires executable debug info. This is a cheap
/// render-time gate; the actual DWARF lookup still happens lazily on click.
pub fn addressResolutionAvailable() bool {
    return !builtin.strip_debug_info;
}

/// Resolve a relative `.yix` / `.yss` / `.zig` source path to an absolute on-disk path.
/// Caller owns the returned slice.
pub fn resolveSourcePath(alloc: std.mem.Allocator, io: std.Io, raw: []const u8) ![]const u8 {
    if (raw.len == 0) return alloc.dupe(u8, "");
    if (std.fs.path.isAbsolute(raw)) {
        return std.fs.path.resolveAlloc(alloc, &.{raw}) catch alloc.dupe(u8, raw);
    }
    if (g_app) |app| {
        const candidate = try std.fs.path.join(alloc, &.{ app.root, raw });
        if (pathExists(io, candidate)) {
            const clean = std.fs.path.resolveAlloc(alloc, &.{candidate}) catch return candidate;
            alloc.free(candidate);
            return clean;
        }
        alloc.free(candidate);
    }
    if (g_framework_root) |root| {
        const candidate = try std.fs.path.join(alloc, &.{ root, raw });
        if (pathExists(io, candidate)) {
            const clean = std.fs.path.resolveAlloc(alloc, &.{candidate}) catch return candidate;
            alloc.free(candidate);
            return clean;
        }
        alloc.free(candidate);
    }
    if (pathExists(io, raw)) {
        return std.fs.path.resolveAlloc(alloc, &.{raw}) catch alloc.dupe(u8, raw);
    }
    // Deterministic fallback when file existence cannot be checked (e.g. virtual roots in tests).
    if (g_app) |app| {
        if (!std.mem.startsWith(u8, raw, "src/ui/")) {
            const candidate = try std.fs.path.join(alloc, &.{ app.root, raw });
            const clean = std.fs.path.resolveAlloc(alloc, &.{candidate}) catch return candidate;
            alloc.free(candidate);
            return clean;
        }
    }
    if (g_framework_root) |root| {
        const candidate = try std.fs.path.join(alloc, &.{ root, raw });
        const clean = std.fs.path.resolveAlloc(alloc, &.{candidate}) catch return candidate;
        alloc.free(candidate);
        return clean;
    }
    return alloc.dupe(u8, raw);
}

/// Remap a generated Yix/Yss twin path (`_foo.yix.zig` / `_foo.yss.zig`) back to its
/// original `.yix` / `.yss` source file and best matching 1-based line/col.
/// Returns null if `file_path` is not a twin file. Caller owns returned `.file`.
pub fn remapTwinLocation(
    alloc: std.mem.Allocator,
    io: std.Io,
    file_path: []const u8,
    line: u32,
    col: u32,
) !?Resolved {
    const base = std.fs.path.basename(file_path);
    if (base.len < 10 or base[0] != '_') return null;
    const is_yix = std.mem.endsWith(u8, base, ".yix.zig");
    const is_yss = std.mem.endsWith(u8, base, ".yss.zig");
    if (!is_yix and !is_yss) return null;

    const orig_base = base[1 .. base.len - ".zig".len];
    const dir = std.fs.path.dirname(file_path);
    const orig_path = if (dir) |d|
        try std.fs.path.join(alloc, &.{ d, orig_base })
    else
        try alloc.dupe(u8, orig_base);
    errdefer alloc.free(orig_path);

    var mapped_line: u32 = 1;
    var mapped_col: u32 = 1;

    // Best-effort read of the twin file to recover exact `.line`/`.col` or symbol name.
    if (std.Io.Dir.cwd().readFileAlloc(io, file_path, alloc, .limited(4 * 1024 * 1024))) |twin_src| {
        defer alloc.free(twin_src);
        if (is_yix) {
            if (extractTemplateSiteLineCol(twin_src, line)) |lc| {
                mapped_line = lc.line;
                mapped_col = lc.col;
            } else if (extractEnclosingYixFn(twin_src, line)) |fn_name| {
                if (findDeclLineInFile(alloc, io, orig_path, fn_name, false)) |l| {
                    mapped_line = l;
                    mapped_col = 1;
                }
            }
        } else if (is_yss) {
            if (extractYssDeclName(twin_src, line)) |style_name| {
                if (findDeclLineInFile(alloc, io, orig_path, style_name, true)) |l| {
                    mapped_line = l;
                    mapped_col = 1;
                }
            }
        }
    } else |_| {
        _ = col;
    }

    return .{
        .file = orig_path,
        .line = mapped_line,
        .col = mapped_col,
        .label = if (is_yix) "yix" else "yss",
    };
}

fn lineSliceAt(text: []const u8, target_line: u32) ?[]const u8 {
    if (target_line == 0) return null;
    var cur: u32 = 1;
    var start: usize = 0;
    while (start < text.len) {
        const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
        if (cur == target_line) return text[start..end];
        start = if (end < text.len) end + 1 else text.len;
        cur += 1;
    }
    return null;
}

fn parseUintPrefix(s: []const u8) ?u32 {
    var i: usize = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) i += 1;
    if (i == 0) return null;
    return std.fmt.parseInt(u32, s[0..i], 10) catch null;
}

fn extractTemplateSiteLineCol(twin_src: []const u8, target_line: u32) ?struct { line: u32, col: u32 } {
    // Check target line first, then walk back up to 6 lines for multi-line templateSite calls.
    var probe = target_line;
    var steps: u32 = 0;
    while (probe >= 1 and steps < 6) : (steps += 1) {
        if (lineSliceAt(twin_src, probe)) |l| {
            const line_tag = ".line = ";
            if (std.mem.indexOf(u8, l, line_tag)) |idx| {
                if (parseUintPrefix(l[idx + line_tag.len ..])) |parsed_line| {
                    if (parsed_line > 0) {
                        const col_tag = ".col = ";
                        const parsed_col = if (std.mem.indexOfPos(u8, l, idx, col_tag)) |ci|
                            parseUintPrefix(l[ci + col_tag.len ..]) orelse 1
                        else
                            1;
                        return .{ .line = parsed_line, .col = parsed_col };
                    }
                }
            }
        }
        if (probe == 1) break;
        probe -= 1;
    }
    return null;
}

fn extractEnclosingYixFn(twin_src: []const u8, target_line: u32) ?[]const u8 {
    var probe = target_line;
    while (probe >= 1) : (probe -= 1) {
        const l = lineSliceAt(twin_src, probe) orelse {
            if (probe == 1) break;
            continue;
        };
        const trimmed = std.mem.trimStart(u8, l, " \t");
        if (std.mem.startsWith(u8, trimmed, "fn __yix_")) {
            const rest = trimmed["fn __yix_".len..];
            const paren = std.mem.indexOfScalar(u8, rest, '(') orelse continue;
            if (paren > 0) return rest[0..paren];
        }
        if (std.mem.startsWith(u8, trimmed, "pub fn ")) {
            const rest = trimmed["pub fn ".len..];
            const paren = std.mem.indexOfScalar(u8, rest, '(') orelse continue;
            if (paren > 0) return rest[0..paren];
        }
        if (probe == 1) break;
    }
    return null;
}

fn extractYssDeclName(twin_src: []const u8, target_line: u32) ?[]const u8 {
    const l = lineSliceAt(twin_src, target_line) orelse return null;
    const trimmed = std.mem.trimStart(u8, l, " \t");
    if (!std.mem.startsWith(u8, trimmed, "pub const ")) return null;
    const rest = trimmed["pub const ".len..];
    const eq_i = std.mem.indexOfScalar(u8, rest, ' ') orelse return null;
    if (eq_i == 0) return null;
    return rest[0..eq_i];
}

fn findDeclLineInFile(alloc: std.mem.Allocator, io: std.Io, path: []const u8, name: []const u8, is_yss: bool) ?u32 {
    const content = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(4 * 1024 * 1024)) catch return null;
    defer alloc.free(content);
    var line_no: u32 = 1;
    var i: usize = 0;
    while (i < content.len) {
        const end = std.mem.indexOfScalarPos(u8, content, i, '\n') orelse content.len;
        const trimmed = std.mem.trimStart(u8, content[i..end], " \t\r");
        if (is_yss) {
            const rest = if (std.mem.startsWith(u8, trimmed, "style "))
                std.mem.trimStart(u8, trimmed["style ".len..], " \t")
            else if (std.mem.startsWith(u8, trimmed, "recipe "))
                std.mem.trimStart(u8, trimmed["recipe ".len..], " \t")
            else
                trimmed;
            if (std.mem.startsWith(u8, rest, name)) {
                const after = rest[name.len..];
                if (after.len == 0 or after[0] == ' ' or after[0] == '{' or after[0] == '(' or after[0] == ':') return line_no;
            }
        } else {
            const rest = if (std.mem.startsWith(u8, trimmed, "pub fn "))
                trimmed["pub fn ".len..]
            else if (std.mem.startsWith(u8, trimmed, "fn "))
                trimmed["fn ".len..]
            else
                "";
            if (rest.len > name.len and std.mem.startsWith(u8, rest, name) and rest[name.len] == '(') return line_no;
        }
        i = if (end < content.len) end + 1 else content.len;
        line_no += 1;
    }
    return null;
}

/// Look up `name`, preferring the app's own components over the framework's:
/// when an app names a component the same as a built-in, the app's is what the
/// developer means.
///
/// Returns a location whose `file` is owned by the caller.
pub fn resolve(alloc: std.mem.Allocator, name: []const u8) !?Resolved {
    if (g_app) |app| {
        if (findIn(app.entries, name)) |e| return try join(alloc, app.root, e);
    }
    if (g_framework_root) |root| {
        if (findIn(&framework_index.entries, name)) |e| return try join(alloc, root, e);
    }
    return null;
}

/// Like `resolve`, and remaps generated `_*.yix.zig` / `_*.yss.zig` twins back to `.yix` / `.yss`.
pub fn resolveWithIo(alloc: std.mem.Allocator, io: std.Io, name: []const u8) !?Resolved {
    const raw = (try resolve(alloc, name)) orelse return null;
    if (try remapTwinLocation(alloc, io, raw.file, raw.line, raw.col)) |remapped| {
        alloc.free(raw.file);
        return remapped;
    }
    return raw;
}

/// Return raw component index entry metadata without allocating (for live Locator hover HUD).
pub fn peekEntry(name: []const u8) ?Entry {
    if (g_app) |app| {
        if (findIn(app.entries, name)) |e| return e;
    }
    if (g_framework_root != null) {
        if (findIn(&framework_index.entries, name)) |e| return e;
    }
    return null;
}

/// Whether `name` resolves, without allocating. Used to decide if the
/// goto affordance is worth rendering at all.
pub fn has(name: []const u8) bool {
    if (g_app) |app| {
        if (findIn(app.entries, name) != null) return true;
    }
    if (g_framework_root != null) {
        if (findIn(&framework_index.entries, name) != null) return true;
    }
    return false;
}

/// Resolve runtime code address to source location. styled sources pass function entry address;
/// inline builder / setStyle pass return address, the latter minus 1 before lookup to avoid DWARF
/// attributing it to the statement after the call.
///
/// Resolution only happens when user clicks DevTools `->`. Does not enter render/style-write hot
/// path. Returns null if Release strips debug info, dSYM unavailable, or address from external
/// dynamic library.
pub fn resolveAddress(alloc: std.mem.Allocator, io: std.Io, address: usize, is_return_address: bool) !?Resolved {
    if (builtin.strip_debug_info or address == 0) return null;
    const lookup_address = if (is_return_address and address > 0) address - 1 else address;
    const debug_info = std.debug.getSelfDebugInfo() catch return null;
    // Symbol lookup holds the debug-info lock. A tracing allocator would re-enter
    // that lock while capturing allocation stacks; keep scratch storage untraced.
    var text_arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer text_arena.deinit();
    var symbols: std.ArrayList(std.debug.Symbol) = .empty;
    defer symbols.deinit(std.heap.page_allocator);
    debug_info.getSymbols(io, std.heap.page_allocator, text_arena.allocator(), lookup_address, false, &symbols) catch return null;
    const sl = for (symbols.items) |symbol| {
        if (symbol.source_location) |location| break location;
    } else return null;

    const file = try normalizeDebugPath(alloc, io, sl.file_name);
    const line_raw = std.math.cast(u32, sl.line) orelse std.math.maxInt(u32);
    const line: u32 = if (line_raw > 0) line_raw else 1;
    const col_raw = std.math.cast(u32, sl.column) orelse 1;
    const col: u32 = if (col_raw > 0) col_raw else 1;
    if (try remapTwinLocation(alloc, io, file, line, col)) |remapped| {
        alloc.free(file);
        return remapped;
    }
    return .{
        .file = file,
        .line = line,
        .col = col,
        .label = "debug-info",
    };
}

fn normalizeDebugPath(alloc: std.mem.Allocator, io: std.Io, raw: []const u8) ![]const u8 {
    if (std.fs.path.isAbsolute(raw)) return std.fs.path.resolveAlloc(alloc, &.{raw});

    // Resolve relative DWARF paths (including `../zenit/...`) against configured absolute roots
    // FIRST so the path passed to external editors (`code --goto`) is ALWAYS canonical and
    // absolute — never a relative `../` path that breaks when launched from Finder (cwd = /).
    if (g_app) |app| {
        if (std.fs.path.resolveAlloc(alloc, &.{ app.root, raw })) |candidate| {
            if (pathExists(io, candidate)) return candidate;
            alloc.free(candidate);
        } else |_| {}
    }
    if (g_framework_root) |root| {
        if (std.fs.path.resolveAlloc(alloc, &.{ root, raw })) |candidate| {
            if (pathExists(io, candidate)) return candidate;
            alloc.free(candidate);
        } else |_| {}
    }
    if (pathExists(io, raw)) {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, raw, alloc)) |abs| return abs else |_| {}
    }

    // Keep a diagnostic fallback; editor will handle it relative to its own cwd.
    return alloc.dupe(u8, raw);
}

fn pathExists(io: std.Io, path: []const u8) bool {
    std.Io.Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

fn join(alloc: std.mem.Allocator, root: []const u8, e: Entry) !Resolved {
    const raw = try std.fs.path.join(alloc, &.{ root, e.file });
    // A build-time root can be relative-ish ("…/app/../zenit/./src"),
    // which works but is what the user sees in their editor's title bar.
    const resolved = std.fs.path.resolveAlloc(alloc, &.{raw}) catch return .{
        .file = raw,
        .line = e.line,
        .col = e.col,
        .label = e.label,
    };
    alloc.free(raw);
    return .{
        .file = resolved,
        .line = e.line,
        .col = e.col,
        .label = e.label,
    };
}

/// Binary search over a name-sorted index.
fn findIn(entries: []const Entry, name: []const u8) ?Entry {
    var lo: usize = 0;
    var hi: usize = entries.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (std.mem.lessThan(u8, entries[mid].name, name)) lo = mid + 1 else hi = mid;
    }
    if (lo < entries.len and std.mem.eql(u8, entries[lo].name, name)) return entries[lo];
    return null;
}

/// Launch the configured editor on `loc`.
///
/// The launcher is *not* waited on: `code --goto` is a Node.js wrapper that
/// takes ~1.1s even when VS Code is already running, and this is called from a
/// click handler on the UI thread. Instead we double-fork, the intermediate
/// child is reaped immediately and the grandchild that execs the editor is
/// re-parented to init, so it neither blocks us nor lingers as a zombie.
pub fn open(alloc: std.mem.Allocator, io: std.Io, loc: Resolved) !void {
    if (comptime editor_launch_unsupported) return error.Unsupported;
    if (g_open_hook) |hook| {
        hook(loc);
        return;
    }
    var argv = @as(std.ArrayList([]const u8), .empty);
    defer {
        for (argv.items) |a| alloc.free(a);
        argv.deinit(alloc);
    }
    for (g_editor) |part| {
        try argv.ensureUnusedCapacity(alloc, 1);
        argv.appendAssumeCapacity(try expand(alloc, part, loc));
    }
    if (argv.items.len == 0) return error.EmptyEditorCommand;

    if (comptime builtin.os.tag == .windows) {
        const child = try std.process.spawn(io, .{
            .argv = argv.items,
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
        });
        // Windows process lifetime is independent of these launcher handles.
        std.os.windows.CloseHandle(child.thread_handle);
        std.os.windows.CloseHandle(child.id.?);
        return;
    }

    return PosixEditor.spawn(alloc, argv.items);
}

const PosixEditor = if (builtin.os.tag != .windows and !editor_launch_unsupported) struct {
    // Native POSIX calls: no allocator, runtime locks or Objective-C work after fork.
    extern "c" fn fork() c_int;
    extern "c" fn setsid() c_int;
    extern "c" fn execve(path: [*:0]const u8, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) c_int;

    fn spawn(alloc: std.mem.Allocator, argv: []const []const u8) !void {
        // Build argv and PATH candidates before forking. The child can only make
        // async-signal-safe calls in a multi-threaded GUI process.
        var argv_z_owned = @as(std.ArrayList([:0]const u8), .empty);
        defer {
            for (argv_z_owned.items) |s| alloc.free(s);
            argv_z_owned.deinit(alloc);
        }
        const argv_z = try alloc.allocSentinel(?[*:0]const u8, argv.len, null);
        defer alloc.free(argv_z);
        for (argv, 0..) |a, i| {
            try argv_z_owned.ensureUnusedCapacity(alloc, 1);
            const z = try alloc.dupeSentinel(u8, a, 0);
            argv_z_owned.appendAssumeCapacity(z);
            argv_z[i] = z.ptr;
        }
        const envp: [*:null]const ?[*:0]const u8 = @ptrCast(std.c.environ);
        // Resolve PATH candidates before fork. The forked child only makes native
        // async-signal-safe calls, and never allocates or enters the Io runtime.
        var candidates: std.ArrayList([:0]const u8) = .empty;
        defer {
            for (candidates.items) |path| alloc.free(path);
            candidates.deinit(alloc);
        }
        if (std.mem.indexOfScalar(u8, argv[0], '/') != null) {
            try candidates.ensureUnusedCapacity(alloc, 1);
            candidates.appendAssumeCapacity(try alloc.dupeSentinel(u8, argv[0], 0));
        } else {
            const env_path = @import("zenit_environment").getBorrowed("PATH") orelse "/usr/local/bin:/usr/bin:/bin";
            var directories = std.mem.splitScalar(u8, env_path, ':');
            while (directories.next()) |directory| {
                const candidate = try std.fs.path.join(alloc, &.{ if (directory.len == 0) "." else directory, argv[0] });
                defer alloc.free(candidate);
                try candidates.ensureUnusedCapacity(alloc, 1);
                candidates.appendAssumeCapacity(try alloc.dupeSentinel(u8, candidate, 0));
            }
            // GUI-launched macOS apps receive a minimal PATH without Homebrew / editor CLI dirs;
            // append common editor binary directories as fallbacks so click-to-open works from Finder.
            if (comptime builtin.os.tag == .macos) {
                const mac_fallbacks = [_][]const u8{
                    "/usr/local/bin",
                    "/opt/homebrew/bin",
                    "/Applications/Visual Studio Code.app/Contents/Resources/app/bin",
                    "/Applications/Cursor.app/Contents/Resources/app/bin",
                };
                for (mac_fallbacks) |dir| {
                    const candidate = try std.fs.path.join(alloc, &.{ dir, argv[0] });
                    defer alloc.free(candidate);
                    try candidates.ensureUnusedCapacity(alloc, 1);
                    candidates.appendAssumeCapacity(try alloc.dupeSentinel(u8, candidate, 0));
                }
            }
        }

        // Double-fork: middle child exits immediately (waitpid below returns at once), exec'd editor
        // grandchild adopted by init, neither blocking UI thread nor leaving zombies.
        const pid = fork();
        if (pid < 0) return error.ForkFailed;
        if (pid == 0) {
            const inner = fork();
            if (inner < 0) std.c._exit(1);
            if (inner == 0) {
                // Detach from GUI process session/process group; editor launcher's fate independent of
                // app.
                _ = setsid();
                for (candidates.items) |candidate| _ = execve(candidate.ptr, argv_z.ptr, envp);
                std.c._exit(1);
            }
            // _exit not exit: libc exit runs atexit/flush stdio, not async-signal-safe in forked child
            // either.
            std.c._exit(0);
        }
        while (true) {
            const waited = std.c.waitpid(pid, null, 0);
            if (waited == pid) break;
            if (std.posix.errno(waited) != .INTR) return error.WaitFailed;
        }
    }
} else struct {};

fn expand(alloc: std.mem.Allocator, template: []const u8, loc: Resolved) ![]const u8 {
    var out = std.Io.Writer.Allocating.init(alloc);
    errdefer out.deinit();
    var rest = template;
    while (rest.len > 0) {
        const open_i = std.mem.indexOfScalar(u8, rest, '{') orelse {
            try out.writer.writeAll(rest);
            break;
        };
        try out.writer.writeAll(rest[0..open_i]);
        const close_i = std.mem.indexOfScalarPos(u8, rest, open_i, '}') orelse {
            try out.writer.writeAll(rest[open_i..]);
            break;
        };
        const key = rest[open_i + 1 .. close_i];
        if (std.mem.eql(u8, key, "file")) {
            try out.writer.writeAll(loc.file);
        } else if (std.mem.eql(u8, key, "line")) {
            try out.writer.print("{d}", .{loc.line});
        } else if (std.mem.eql(u8, key, "col")) {
            try out.writer.print("{d}", .{loc.col});
        } else {
            // Unknown placeholder: emit verbatim so a literal brace survives.
            try out.writer.writeAll(rest[open_i .. close_i + 1]);
        }
        rest = rest[close_i + 1 ..];
    }
    return out.toOwnedSlice();
}

test "expand substitutes placeholders" {
    const loc: Resolved = .{ .file = "/a/b.zig", .line = 42, .col = 7, .label = "app" };
    const got = try expand(std.testing.allocator, "{file}:{line}:{col}", loc);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings("/a/b.zig:42:7", got);
}

test "expand leaves unknown placeholders alone" {
    const loc: Resolved = .{ .file = "/a/b.zig", .line = 1, .col = 1, .label = "app" };
    const got = try expand(std.testing.allocator, "x{nope}y{line}", loc);
    defer std.testing.allocator.free(got);
    try std.testing.expectEqualStrings("x{nope}y1", got);
}

noinline fn sourceAddressProbe() void {}

test "resolveAddress symbolizes a styled function entry" {
    if (!addressResolutionAvailable()) return;
    const loc = try resolveAddress(std.testing.allocator, std.testing.io, @intFromPtr(&sourceAddressProbe), false);
    const resolved = loc orelse return error.MissingDebugInfo;
    defer std.testing.allocator.free(resolved.file);
    try std.testing.expectEqualStrings("source_link.zig", std.fs.path.basename(resolved.file));
    try std.testing.expect(resolved.line > 0);
}

test "findIn locates entries and rejects misses" {
    const entries = [_]Entry{
        .{ .name = "Alpha", .file = "a.zig", .line = 1, .col = 1, .label = "t" },
        .{ .name = "Beta", .file = "b.zig", .line = 2, .col = 1, .label = "t" },
        .{ .name = "Gamma", .file = "c.zig", .line = 3, .col = 1, .label = "t" },
    };
    try std.testing.expectEqual(@as(u32, 2), findIn(&entries, "Beta").?.line);
    try std.testing.expectEqual(@as(u32, 1), findIn(&entries, "Alpha").?.line);
    try std.testing.expectEqual(@as(u32, 3), findIn(&entries, "Gamma").?.line);
    try std.testing.expect(findIn(&entries, "Delta") == null);
    try std.testing.expect(findIn(&entries, "Zzz") == null);
    try std.testing.expect(findIn(&.{}, "Alpha") == null);
}

test "framework index is sorted so binary search is valid" {
    for (framework_index.entries[1..], 0..) |e, i| {
        try std.testing.expect(!std.mem.lessThan(u8, e.name, framework_index.entries[i].name));
    }
}

test "extractTemplateSiteLineCol and remapTwinLocation map _x.yix.zig back to .yix" {
    const sample =
        \\// GENERATED FILE, do not edit
        \\fn __yix_Row() void {
        \\    ui.view.templateSite(.{ .module = "src/a/row.yix", .line = 42, .col = 9, .path = "Row", .receiver = "text" }, .{}, x);
        \\}
    ;
    const lc = extractTemplateSiteLineCol(sample, 3) orelse return error.ExpectedLocation;
    try std.testing.expectEqual(@as(u32, 42), lc.line);
    try std.testing.expectEqual(@as(u32, 9), lc.col);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "_row.yix.zig", .data = sample });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "row.yix", .data = "pub fn Row() View {}\n" });
    const tmp_abs = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(tmp_abs);
    const twin_abs = try std.fs.path.join(std.testing.allocator, &.{ tmp_abs, "_row.yix.zig" });
    defer std.testing.allocator.free(twin_abs);

    const remapped = (try remapTwinLocation(std.testing.allocator, std.testing.io, twin_abs, 3, 1)) orelse return error.ExpectedRemap;
    defer std.testing.allocator.free(remapped.file);
    try std.testing.expectEqualStrings("row.yix", std.fs.path.basename(remapped.file));
    try std.testing.expectEqual(@as(u32, 42), remapped.line);
    try std.testing.expectEqual(@as(u32, 9), remapped.col);
    try std.testing.expectEqualStrings("yix", remapped.label);
}
