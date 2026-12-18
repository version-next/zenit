//! Test-only allocator that turns any read or write of freed memory into a fault.
//!
//! A general purpose allocator usually keeps a freed slot mapped (and often hands it out again),
//! so a use after free reads stale or foreign bytes and the test passes by luck. Here every
//! allocation gets its own anonymous mapping. `free` replaces those pages with a fresh
//! `PROT_NONE` mapping at the same address: the physical pages are released, the range stays
//! reserved, and no later allocation can land there while the allocator lives. The first touch
//! of freed memory raises SIGSEGV / SIGBUS at the faulting instruction, every run.
//!
//! Costs one or two syscalls per allocation and at least a page per live allocation, so use it
//! for focused teardown regressions, not broad suites. POSIX hosts only (`supported`).
const std = @import("std");
const builtin = @import("builtin");

const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;
const posix = std.posix;
const page_size_min = std.heap.page_size_min;

pub const supported = switch (builtin.os.tag) {
    .macos, .linux, .freebsd, .netbsd, .openbsd => true,
    else => false,
};

pub const PageGuardAllocator = struct {
    lock: std.atomic.Mutex = .unlocked,
    /// Allocations not freed yet (a teardown test expects 0 after its Cx is gone).
    live: usize = 0,
    /// Freed ranges, kept reserved until `deinit` (bookkeeping lives in the page allocator).
    retired: std.ArrayList([]align(page_size_min) u8) = .empty,

    pub fn allocator(self: *PageGuardAllocator) Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    /// Unmaps the freed ranges. Live allocations (leaks) stay mapped.
    pub fn deinit(self: *PageGuardAllocator) void {
        for (self.retired.items) |range| posix.munmap(range);
        self.retired.deinit(std.heap.page_allocator);
        self.* = undefined;
    }

    const vtable: Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };

    fn mappedLen(len: usize) usize {
        return std.mem.alignForward(usize, len, std.heap.pageSize());
    }

    fn acquire(self: *PageGuardAllocator) void {
        while (!self.lock.tryLock()) std.atomic.spinLoopHint();
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: Alignment, ret_addr: usize) ?[*]u8 {
        _ = ret_addr;
        const self: *PageGuardAllocator = @ptrCast(@alignCast(ctx));
        // Mappings are page aligned; a larger alignment is not needed by the code under test.
        if (alignment.toByteUnits() > std.heap.pageSize()) return null;
        const memory = posix.mmap(null, mappedLen(len), .{ .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE, .ANONYMOUS = true }, -1, 0) catch return null;
        self.acquire();
        defer self.lock.unlock();
        self.live += 1;
        return memory.ptr;
    }

    /// In place only while the length keeps its page count: `free` derives the mapping's
    /// length from the slice it is given.
    fn resize(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ret_addr: usize) bool {
        _ = ctx;
        _ = alignment;
        _ = ret_addr;
        return mappedLen(new_len) == mappedLen(memory.len);
    }

    fn remap(ctx: *anyopaque, memory: []u8, alignment: Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        return if (resize(ctx, memory, alignment, new_len, ret_addr)) memory.ptr else null;
    }

    fn free(ctx: *anyopaque, memory: []u8, alignment: Alignment, ret_addr: usize) void {
        _ = alignment;
        _ = ret_addr;
        const self: *PageGuardAllocator = @ptrCast(@alignCast(ctx));
        const start: [*]align(page_size_min) u8 = @alignCast(memory.ptr);
        const len = mappedLen(memory.len);
        // MAP_FIXED over the range: same addresses, no access, fresh (unbacked) pages.
        const guard = posix.mmap(start, len, .{}, .{ .TYPE = .PRIVATE, .ANONYMOUS = true, .FIXED = true }, -1, 0) catch
            @panic("PageGuardAllocator: cannot protect a freed range");
        self.acquire();
        defer self.lock.unlock();
        self.live -= 1;
        // Without the record the range only stays reserved past deinit; it is never reused.
        self.retired.append(std.heap.page_allocator, guard) catch {};
    }
};

test "PageGuardAllocator: freed memory faults instead of being reused" {
    if (!supported) return error.SkipZigTest; // SKIP-REASON: needs POSIX mmap/mprotect
    var guard: PageGuardAllocator = .{};
    defer guard.deinit();
    const a = guard.allocator();

    const first = try a.create(u64);
    first.* = 7;
    const first_addr = @intFromPtr(first);
    a.destroy(first);
    try std.testing.expectEqual(@as(usize, 0), guard.live);

    // A later allocation of the same size never lands on the freed range.
    const second = try a.create(u64);
    defer a.destroy(second);
    try std.testing.expect(@intFromPtr(second) != first_addr);

    // Growth that keeps the page count stays in place; growth past it moves the bytes.
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(a);
    try list.appendSlice(a, "page guard");
    try list.appendNTimes(a, 'x', std.heap.pageSize() * 2);
    try std.testing.expectEqualStrings("page guard", list.items[0..10]);
    try std.testing.expectEqual(@as(usize, 2), guard.live);
}
