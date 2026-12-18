//! Value codec for dev_control.keepSignal.
//!
//! Deliberately narrow (v1): bool, integers and enums, the values a view keeps to come back
//! where it was (a selected tab, a toggle, a page index). Enums are written by tag name, so a
//! reordered enum still restores. Decoding validates the whole value before anything is
//! written: a value that no longer fits its type (a removed tag, an out-of-range number, a
//! changed type) decodes to null and the signal keeps the value its program made. This is
//! dev-time "come back where I was", not persistence: no schema, no migration.
const std = @import("std");

/// Compile error for a type the codec does not cover, at the call site that keeps it.
pub fn assertSupported(comptime T: type) void {
    switch (@typeInfo(T)) {
        .bool, .int, .@"enum" => {},
        else => @compileError("dev_control.keepSignal supports bool, integer and enum signals (v1); got " ++ @typeName(T)),
    }
}

pub fn encode(comptime T: type, value: T, a: std.mem.Allocator) ![]u8 {
    comptime assertSupported(T);
    return switch (@typeInfo(T)) {
        .bool => a.dupe(u8, if (value) "true" else "false"),
        .int => std.fmt.allocPrint(a, "{d}", .{value}),
        // A non-exhaustive enum's unnamed value has no name to travel by: that one binding is
        // left out of the snapshot (Registry.capture skips an encoder error).
        .@"enum" => std.json.Stringify.valueAlloc(a, std.enums.tagName(T, value) orelse return error.UnnamedEnumValue, .{}),
        else => unreachable,
    };
}

/// The value `bytes` encodes, or null when it does not fit `T` any more.
pub fn decode(comptime T: type, bytes: []const u8, a: std.mem.Allocator) ?T {
    comptime assertSupported(T);
    // Integers by their own text: JSON numbers decode through i64, which a u64 or i128 value
    // can exceed.
    if (@typeInfo(T) == .int) return std.fmt.parseInt(T, std.mem.trim(u8, bytes, " \t\r\n"), 10) catch null;
    const parsed = std.json.parseFromSlice(std.json.Value, a, bytes, .{}) catch return null;
    defer parsed.deinit();
    return switch (@typeInfo(T)) {
        .bool => switch (parsed.value) {
            .bool => |b| b,
            else => null,
        },
        .@"enum" => switch (parsed.value) {
            .string => |name| std.meta.stringToEnum(T, name),
            else => null,
        },
        else => unreachable,
    };
}

const testing = std.testing;

test "value codec: round trip, and values that no longer fit decode to nothing" {
    const a = testing.allocator;
    const Tab = enum { general, appearance, advanced };
    inline for (.{ .{ bool, true }, .{ u8, 200 }, .{ i32, -7 }, .{ Tab, Tab.advanced } }) |case| {
        const bytes = try encode(case[0], case[1], a);
        defer a.free(bytes);
        try testing.expectEqual(@as(?case[0], case[1]), decode(case[0], bytes, a));
    }
    // A tag removed by a code change, a number past the new range, a changed type, garbage.
    try testing.expectEqual(@as(?Tab, null), decode(Tab, "\"legacy\"", a));
    try testing.expectEqual(@as(?u8, null), decode(u8, "300", a));
    try testing.expectEqual(@as(?bool, null), decode(bool, "1", a));
    try testing.expectEqual(@as(?i32, null), decode(i32, "{\"x\":1}", a));
    try testing.expectEqual(@as(?i32, null), decode(i32, "not json", a));
    // Enums travel by name: reordering the declaration keeps the value.
    const Reordered = enum { advanced, general, appearance };
    const bytes = try encode(Tab, .general, a);
    defer a.free(bytes);
    try testing.expectEqual(@as(?Reordered, .general), decode(Reordered, bytes, a));
}

test "value codec: integers past i64 round trip; unnamed values of a non-exhaustive enum are not encoded" {
    const a = testing.allocator;
    const big = try encode(u64, std.math.maxInt(u64), a);
    defer a.free(big);
    try testing.expectEqual(@as(?u64, std.math.maxInt(u64)), decode(u64, big, a));
    const wide = try encode(i128, std.math.minInt(i128), a);
    defer a.free(wide);
    try testing.expectEqual(@as(?i128, std.math.minInt(i128)), decode(i128, wide, a));
    try testing.expectEqual(@as(?u8, null), decode(u8, "1.5", a));
    const Open = enum(u8) { a, b, _ };
    try testing.expectError(error.UnnamedEnumValue, encode(Open, @fromBackingInt(@intCast(9)), a));
    const named = try encode(Open, .b, a);
    defer a.free(named);
    try testing.expectEqual(@as(?Open, .b), decode(Open, named, a));
}
