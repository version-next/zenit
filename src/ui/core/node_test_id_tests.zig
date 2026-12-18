//! Node test identifier ownership: an owned id keeps its allocator at the head of
//! its own block (node.zig `TestId`). These cases run under std.testing.allocator,
//! which fails the test on any leak, double free or size/alignment mismatch.
const std = @import("std");
const testing = std.testing;
const core = @import("../core.zig");
const node_mod = @import("node.zig");
const Node = node_mod.Node;
const TestId = node_mod.TestId;

test "test id: borrowed, owned, borrowed again releases the owned block" {
    var id: TestId = .{};
    defer id.clear();
    const literal = "story.borrowed";
    id.setBorrowed(literal);
    try testing.expect(!id.isOwned());
    try testing.expect(id.slice().?.ptr == literal.ptr);

    try id.setOwnedFmt(testing.allocator, "row-{d}.{s}", .{ 42, "cell" });
    try testing.expect(id.isOwned());
    try testing.expectEqualStrings("row-42.cell", id.slice().?);

    id.setBorrowed(literal);
    try testing.expect(!id.isOwned());
    try testing.expectEqualStrings(literal, id.slice().?);

    // Re-borrowing the owned bytes themselves keeps them owned (no use after free).
    try id.setOwned(testing.allocator, "self");
    id.setBorrowed(id.slice().?);
    try testing.expect(id.isOwned());
    try testing.expectEqualStrings("self", id.slice().?);
}

test "test id: clear and owned-over-owned replacement free every block" {
    var id: TestId = .{};
    try id.setOwned(testing.allocator, "first");
    try id.setOwned(testing.allocator, "second, longer than the first");
    try id.setOwnedFmt(testing.allocator, "{s}", .{""}); // empty identifier still owns a block
    try testing.expect(id.isOwned());
    try testing.expectEqualStrings("", id.slice().?);
    id.clear();
    try testing.expect(id.slice() == null);
    id.clear();
}

test "test id: each owned block is freed with the allocator that made it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var id: TestId = .{};
    try id.setOwned(arena.allocator(), "arena-owned");
    // Replacing it frees through the arena (a no-op there), then owns a testing block.
    try id.setOwned(testing.allocator, "testing-owned");
    try testing.expectEqualStrings("testing-owned", id.slice().?);
    id.clear();
}

test "test id: a failed allocation keeps the previous identifier" {
    var id: TestId = .{};
    defer id.clear();
    try id.setOwned(testing.allocator, "kept");
    const before = id.slice().?;

    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    try testing.expectError(error.OutOfMemory, id.setOwned(failing.allocator(), "lost"));
    try testing.expectError(error.OutOfMemory, id.setOwnedFmt(failing.allocator(), "{s}.lost", .{"x"}));
    try testing.expect(id.isOwned() and id.slice().?.ptr == before.ptr);
    try testing.expectEqualStrings("kept", id.slice().?);

    // Adoption failure leaves the caller owning its slice.
    const bytes = try testing.allocator.dupe(u8, "adopted");
    try testing.expectError(error.OutOfMemory, id.adoptOwned(failing.allocator(), bytes));
    try testing.expectEqualStrings("kept", id.slice().?);
    testing.allocator.free(bytes);

    // A successful adoption moves the bytes into an owned block and frees the original.
    const adopted = try testing.allocator.dupe(u8, "adopted");
    try id.adoptOwned(testing.allocator, adopted);
    try testing.expectEqualStrings("adopted", id.slice().?);
}

test "test id: owned blocks are aligned for their allocator header" {
    var ids: [8]TestId = @splat(.{});
    defer for (&ids) |*id| id.clear();
    for (&ids, 0..) |*id, i| {
        try id.setOwnedFmt(testing.allocator, "{d}", .{i * 1000});
        const header = @intFromPtr(id.slice().?.ptr) - @sizeOf(std.mem.Allocator);
        try testing.expect(header % @alignOf(std.mem.Allocator) == 0);
    }
}

test "test id: destroying a node releases its owned identifier" {
    // Standalone node destroyed with an explicit allocator.
    const standalone = try Node.create(testing.allocator, 1, .box, .{});
    try standalone.setTestIdFmt(testing.allocator, "standalone.{d}", .{7});
    standalone.destroy(testing.allocator);

    // Cx-owned nodes, freed by Cx (the path every component takes).
    var cx = try core.Cx.init(testing.allocator, testing.io);
    defer cx.deinit();
    const root = try core.box(cx, .{}, .{});
    cx.root = root;
    const row = try core.box(cx, .{}, .{});
    try row.setTestIdOwned(cx.allocator, "row.owned");
    try row.setTestIdFmt(cx.allocator, "row.{d}", .{3});
    try root.appendChild(cx.allocator, row);
    const detached = try core.box(cx, .{}, .{});
    try detached.setTestIdFmt(cx.allocator, "detached.{s}", .{"node"});
    cx.freeNode(detached);
}

test "test id storage no longer carries an allocator per node" {
    // The union holds at most one slice plus its tag.
    try testing.expect(@sizeOf(TestId) <= @sizeOf([]const u8) + @sizeOf(usize));
}
