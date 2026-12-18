//! Graceful quit on SIGTERM and SIGINT.
//!
//! A supervisor (the E2E runner, a process manager) stops an app with SIGTERM and expects it to
//! leave through its normal shutdown: deferred deinits run, the debug allocator reports leaks, and
//! the exit status is 0. Without a handler the signal kills the process outright, and the
//! supervisor cannot tell a clean stop from a crash.
//!
//! After `install`, either signal only records a quit request: `App.run` and `MultiWindowApp` end
//! their loop at the next iteration, and the event loop is woken so an idle app does not first
//! wait for input. Test-mode apps get it from the runtime, before the E2E harness claims its
//! file-RPC directory: once `owner.json` is there, SIGTERM ends the app cleanly. Other apps that
//! want it call `install` early in `main`. Before it runs (dyld, static initialisation, early
//! `main`) the signal still kills the process; a supervisor waits for readiness before judging.
//!
//! macOS and Linux. On Windows `install` does nothing (no POSIX signals) and `requested` stays
//! false.
const std = @import("std");
const builtin = @import("builtin");
const platform = @import("platform");

var quit_requested = std.atomic.Value(bool).init(false);
/// Main thread only (`install` runs from `main` or `App.mount`).
var installed = false;

fn onSignal(_: std.posix.SIG) callconv(.c) void {
    quit_requested.store(true, .release);
}

/// Route SIGTERM and SIGINT to a quit request. Later calls do nothing.
pub fn install() void {
    if (comptime builtin.os.tag == .windows) return;
    if (installed) return;
    installed = true;
    const action: std.posix.Sigaction = .{
        .handler = .{ .handler = onSignal },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(std.posix.SIG.TERM, &action, null);
    std.posix.sigaction(std.posix.SIG.INT, &action, null);
    // The handler only sets a flag and the loop has no idle poll: also end its native wait.
    platform.Window.wakeOnSignal(@intCast(@backingInt(std.posix.SIG.TERM)));
    platform.Window.wakeOnSignal(@intCast(@backingInt(std.posix.SIG.INT)));
}

/// Whether a quit signal arrived since `install`.
pub fn requested() bool {
    return quit_requested.load(.acquire);
}
