//! Test-mode fault injection for the real navigation signal and its consumers.
//!
//! ReactiveGraph reserves its propagation worklist and effect queues whenever it
//! creates a node, so committing a write cannot run out of memory: no graph
//! allocation happens between the write and its consumers' reruns. The fault
//! checks that in the real app. It removes every spare the graph could fall
//! back on (recycled node slots and edges are held aside, both pools trimmed to
//! their length), makes every graph allocation fail, and commits a navigation
//! to a story whose mount creates no reactive nodes. The write is set from the
//! RPC handler, inside the framework's batch, so its consumers run when that
//! batch drains after this handler returns. The status route restores the
//! allocator and the held spares and reports how many graph allocations were
//! attempted meanwhile: any is an allocation on the commit path.
const std = @import("std");
const ui = @import("ui");
var active: ?*ui.Signal(usize) = null;
var target_index: usize = 0;

pub fn install(signal: *ui.Signal(usize), index: usize) void {
    active = signal;
    target_index = index;
}

pub fn route(path: []const u8, out: []u8) ?[]const u8 {
    const result = if (std.mem.eql(u8, path, "/review/reactive-propagation-oom"))
        inject(out)
    else if (std.mem.eql(u8, path, "/review/reactive-propagation-oom/status"))
        status(out)
    else
        return null;
    return result catch |err| std.fmt.bufPrint(out, "{{\"error\":\"{s}\"}}", .{@errorName(err)}) catch null;
}

/// Fails every allocation and growth; frees and shrinks of earlier memory forward.
const Failing = struct {
    backing: std.mem.Allocator,
    attempts: u32 = 0,

    fn allocator(self: *Failing) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret: usize) ?[*]u8 {
        const self: *Failing = @ptrCast(@alignCast(ctx));
        _ = .{ len, alignment, ret };
        self.attempts += 1;
        return null;
    }
    fn resize(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) bool {
        const self: *Failing = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len) {
            self.attempts += 1;
            return false;
        }
        return self.backing.rawResize(memory, alignment, new_len, ret);
    }
    fn remap(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret: usize) ?[*]u8 {
        const self: *Failing = @ptrCast(@alignCast(ctx));
        if (new_len > memory.len) {
            self.attempts += 1;
            return null;
        }
        return self.backing.rawRemap(memory, alignment, new_len, ret);
    }
    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret: usize) void {
        const self: *Failing = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret);
    }
};

var failing: ?Failing = null;
var held_edges: []u32 = &.{};
var held_nodes: []u24 = &.{};

fn inject(out: []u8) ![]const u8 {
    const signal = active orelse return error.NoSignal;
    if (signal.peek() == target_index) return error.AlreadyAtTarget;
    if (failing != null) return error.AlreadyArmed;
    const graph = &signal.owner.graph;
    const backing = graph.allocator;

    // Only taking the copies can fail before the fault is armed. Once armed, the
    // held slices belong to the fault until status() restores them, so no error
    // path after this block may free them.
    held_nodes, held_edges = copies: {
        const nodes = try backing.dupe(u24, graph.free_list.items);
        errdefer backing.free(nodes);
        break :copies .{ nodes, try backing.dupe(u32, graph.free_edges.items) };
    };
    graph.free_list.clearRetainingCapacity();
    graph.free_edges.clearRetainingCapacity();
    graph.hot_nodes.shrinkAndFree(backing, graph.hot_nodes.items.len);
    graph.edges.shrinkAndFree(backing, graph.edges.items.len);

    failing = .{ .backing = backing };
    graph.allocator = failing.?.allocator();
    signal.set(target_index);
    return std.fmt.bufPrint(out, "{{\"armed\":true,\"source\":{d},\"target\":{d}}}", .{ signal.peek(), target_index });
}

fn status(out: []u8) ![]const u8 {
    const signal = active orelse return error.NoSignal;
    const fault = failing orelse return error.NotArmed;
    // Read the committed value before restoring anything, so the report and the
    // UI checks after it see the state the faulted commit left.
    const source = signal.peek();
    const graph = &signal.owner.graph;
    graph.allocator = fault.backing;
    failing = null;
    try graph.free_list.appendSlice(fault.backing, held_nodes);
    try graph.free_edges.appendSlice(fault.backing, held_edges);
    fault.backing.free(held_nodes);
    fault.backing.free(held_edges);
    held_nodes = &.{};
    held_edges = &.{};
    return std.fmt.bufPrint(out, "{{\"graph_allocations\":{d},\"source\":{d},\"target\":{d}}}", .{ fault.attempts, source, target_index });
}
