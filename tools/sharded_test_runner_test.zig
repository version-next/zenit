//! The shard assignment of tools/sharded_test_runner.zig: N shards partition a
//! suite's tests by name. (The runner keeps declaration order within a shard by
//! filtering the list in order; see selectShardTests.)
const std = @import("std");
const Shard = @import("sharded_test_runner.zig").Shard;

fn testName(buf: []u8, i: usize) []const u8 {
    return std.fmt.bufPrint(buf, "suite.module_{d}.test.case {d}", .{ i % 37, i }) catch unreachable;
}

test "every test belongs to exactly one shard, for every shard count" {
    var buf: [64]u8 = undefined;
    var count: u32 = 1;
    while (count <= 17) : (count += 1) {
        for (0..500) |i| {
            const name = testName(&buf, i);
            var owners: u32 = 0;
            var index: u32 = 0;
            while (index < count) : (index += 1) {
                owners += @intFromBool((Shard{ .index = index, .count = count }).owns(name));
            }
            try std.testing.expectEqual(@as(u32, 1), owners);
        }
    }
    // One shard runs everything.
    try std.testing.expect((Shard{}).owns(""));
    try std.testing.expect((Shard{}).owns("any.test.name"));
}

test "a test's shard depends on its name only" {
    const s: Shard = .{ .index = 3, .count = 8 };
    var buf: [64]u8 = undefined;
    var again: [64]u8 = undefined;
    for (0..200) |i| {
        try std.testing.expectEqual(s.owns(testName(&buf, i)), s.owns(testName(&again, i)));
    }
}

test "shards split a suite's tests about evenly" {
    var buf: [64]u8 = undefined;
    const total = 4000;
    var count: u32 = 2;
    while (count <= 16) : (count += 1) {
        var index: u32 = 0;
        while (index < count) : (index += 1) {
            const s: Shard = .{ .index = index, .count = count };
            var mine: usize = 0;
            for (0..total) |i| mine += @intFromBool(s.owns(testName(&buf, i)));
            const mean = total / count;
            try std.testing.expect(mine * 4 >= mean * 3 and mine * 4 <= mean * 5);
        }
    }
}

test "shard argument parsing" {
    try std.testing.expectEqual(Shard{ .index = 0, .count = 1 }, Shard.parse("0/1").?);
    try std.testing.expectEqual(Shard{ .index = 7, .count = 8 }, Shard.parse("7/8").?);
    for ([_][]const u8{ "", "1", "8/8", "9/8", "0/0", "-1/4", "a/4", "1/b", "1/4/2", "1 /4" }) |bad| {
        try std.testing.expectEqual(@as(?Shard, null), Shard.parse(bad));
    }
}
