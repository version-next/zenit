//! Process metrics for the status panel: CPU time (user+sys) and resident memory.
//! macOS: getrusage + task_info(MACH_TASK_BASIC_INFO). Linux: getrusage + /proc/self/statm.
//! Windows: GetProcessTimes + GetProcessMemoryInfo.
const std = @import("std");
const builtin = @import("builtin");

const Timeval = extern struct { sec: isize, usec: i32 align(@alignOf(isize)) };
const Rusage = extern struct {
    utime: Timeval,
    stime: Timeval,
    rest: [14]isize,
};
extern "c" fn getrusage(who: c_int, usage: *Rusage) c_int;

const win = struct {
    const Handle = *anyopaque;
    const FileTime = extern struct {
        low: u32,
        high: u32,
        fn us(t: FileTime) u64 {
            return ((@as(u64, t.high) << 32) | t.low) / 10;
        }
    };
    const MemoryCounters = extern struct {
        size: u32,
        page_faults: u32,
        peak_working_set: usize,
        working_set: usize,
        quota: [4]usize,
        pagefile: usize,
        peak_pagefile: usize,
        private: usize,
    };
    extern "kernel32" fn GetCurrentProcess() callconv(.winapi) Handle;
    extern "kernel32" fn GetProcessTimes(Handle, *FileTime, *FileTime, *FileTime, *FileTime) callconv(.winapi) i32;
    extern "kernel32" fn K32GetProcessMemoryInfo(Handle, *MemoryCounters, u32) callconv(.winapi) i32;
};

/// Total process CPU time in microseconds (all threads).
pub fn cpuTimeUs() u64 {
    if (comptime builtin.os.tag == .windows) {
        var t: [4]win.FileTime = undefined;
        if (win.GetProcessTimes(win.GetCurrentProcess(), &t[0], &t[1], &t[2], &t[3]) == 0) return 0;
        return t[2].us() + t[3].us();
    }
    var r: Rusage = undefined;
    if (getrusage(0, &r) != 0) return 0;
    const u: u64 = @intCast(@as(i64, r.utime.sec) * 1_000_000 + r.utime.usec);
    const s: u64 = @intCast(@as(i64, r.stime.sec) * 1_000_000 + r.stime.usec);
    return u + s;
}

const MachTaskBasicInfo = extern struct {
    virtual_size: u64,
    resident_size: u64,
    resident_size_max: u64,
    user_time: [2]i32,
    system_time: [2]i32,
    policy: i32,
    suspend_count: i32,
};
const TaskVmInfo = extern struct {
    virtual_size: u64,
    region_count: i32,
    page_size: i32,
    resident_size: u64,
    resident_size_peak: u64,
    device: u64,
    device_peak: u64,
    internal: u64,
    internal_peak: u64,
    external: u64,
    external_peak: u64,
    reusable: u64,
    reusable_peak: u64,
    purgeable_volatile_pmap: u64,
    purgeable_volatile_resident: u64,
    purgeable_volatile_virtual: u64,
    compressed: u64,
    compressed_peak: u64,
    compressed_lifetime: u64,
    phys_footprint: u64,
};
extern "c" var mach_task_self_: u32;
extern "c" fn task_info(task: u32, flavor: i32, info: *anyopaque, count: *u32) i32;

pub const Memory = struct {
    /// Resident set size (bytes).
    rss: u64 = 0,
    /// macOS physical footprint (what Activity Monitor shows); Linux = rss.
    footprint: u64 = 0,
};

pub fn memory() Memory {
    if (comptime builtin.os.tag == .macos) {
        var out = Memory{};
        var info: MachTaskBasicInfo = undefined;
        var count: u32 = @sizeOf(MachTaskBasicInfo) / 4;
        if (task_info(mach_task_self_, 20, &info, &count) == 0) out.rss = info.resident_size;
        var vm: TaskVmInfo = undefined;
        var vcount: u32 = @sizeOf(TaskVmInfo) / 4;
        if (task_info(mach_task_self_, 22, &vm, &vcount) == 0) out.footprint = vm.phys_footprint;
        return out;
    } else if (comptime builtin.os.tag == .linux) {
        var buf: [128]u8 = undefined;
        const fd = std.posix.openat(std.posix.AT.FDCWD, "/proc/self/statm", .{}, 0) catch return .{};
        defer _ = std.c.close(fd);
        const n = std.posix.read(fd, &buf) catch return .{};
        var it = std.mem.tokenizeScalar(u8, buf[0..n], ' ');
        _ = it.next();
        const pages = std.fmt.parseInt(u64, it.next() orelse "0", 10) catch 0;
        const rss = pages * std.heap.pageSize();
        return .{ .rss = rss, .footprint = rss };
    } else if (comptime builtin.os.tag == .windows) {
        var info = std.mem.zeroes(win.MemoryCounters);
        info.size = @sizeOf(win.MemoryCounters);
        if (win.K32GetProcessMemoryInfo(win.GetCurrentProcess(), &info, info.size) == 0) return .{};
        return .{ .rss = info.working_set, .footprint = info.private };
    } else return .{};
}

pub fn cpuCount() u32 {
    return @intCast(std.Thread.getCpuCount() catch 1);
}
