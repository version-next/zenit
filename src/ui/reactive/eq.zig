//! eqlValue: reactive equality check, replacing std.meta.eql, which is wrong for zenit:
//! - `[]const u8`: std.meta.eql compares (ptr, len), not content
//! - `f32/f64 NaN`: std.meta.eql uses ==, so NaN != NaN is always "different" -> set never consumed
//! - `0.0 == -0.0`: == is true, which is the correct result here
//!
//! Type dispatch:
//! - int / bool / enum / pointer / fn: ==
//! - float: custom (bytewise NaN equivalence)
//! - slice []T: length + elements recursive eqlValue
//! - array [N]T: elements recursive eqlValue
//! - struct (no union fields): all fields recursive eqlValue
//! - struct with union: std.meta.eql compatible path
//! - optional: null/null same; else recursive
//! - other: fallback std.meta.eql

const std = @import("std");
const testing = std.testing;

/// Key for "remember old value, compare later" scenarios. Slices record content hash not slice
/// itself: owned text (`scope.createText`) is double-buffered; next write or resize overwrites /
/// frees previous buffer, saved old slice dangles. Other types are values themselves.
pub fn EqKey(comptime T: type) type {
    // An optional slice (`?[]const u8`, e.g. a Select value derived from owned text) dangles the
    // same way: keep an optional hash.
    if (comptime isOptionalSlice(T)) return ?u64;
    return if (isSlice(T)) u64 else T;
}

pub fn eqKey(comptime T: type, v: T) EqKey(T) {
    if (comptime isOptionalSlice(T)) {
        const s = v orelse return null;
        return eqKey(@typeInfo(T).optional.child, s);
    }
    if (comptime isSlice(T)) {
        const Child = @typeInfo(T).pointer.child;
        var h = std.hash.Wyhash.init(0);
        h.update(std.mem.asBytes(&v.len));
        if (comptime std.meta.hasUniqueRepresentation(Child)) {
            h.update(std.mem.sliceAsBytes(v));
        } else {
            // Elements with padding (or padding bits): hash each element's bits by value
            // (pointers by address), padding excluded, so equal elements always key alike.
            for (v) |e| hashBits(Child, &h, e);
        }
        return h.final();
    }
    return v;
}

fn isOptionalSlice(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .optional => |o| isSlice(o.child),
        else => false,
    };
}

fn isSlice(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |p| p.size == .slice,
        else => false,
    };
}

pub fn eqlValue(comptime T: type, a: T, b: T) bool {
    const info = @typeInfo(T);
    return switch (info) {
        .bool, .int, .@"enum", .error_set, .void, .null, .undefined, .noreturn => a == b,
        .comptime_int, .comptime_float => a == b,
        .float => eqlFloat(T, a, b),
        .pointer => |p| switch (p.size) {
            .slice => eqlSlice(p.child, a, b),
            else => a == b, // single pointer / many / c: identity comparison
        },
        .array => |arr| eqlArray(arr.child, arr.len, a, b),
        .vector => |v| eqlArray(v.child, v.len, @as([v.len]v.child, a), @as([v.len]v.child, b)),
        .optional => |o| blk: {
            if (a == null and b == null) break :blk true;
            if (a == null or b == null) break :blk false;
            break :blk eqlValue(o.child, a.?, b.?);
        },
        .@"struct" => eqlStruct(T, a, b),
        .@"union" => |u| if (u.tag_type) |_| std.meta.eql(a, b) else false,
        else => std.meta.eql(a, b),
    };
}

fn eqlFloat(comptime T: type, a: T, b: T) bool {
    // NaN: bytewise same treated as equal (avoid NaN always dirty infinite loop)
    // -0.0 vs +0.0: treat as equal (== also treats as equal, matches expectation)
    if (std.math.isNan(a) and std.math.isNan(b)) return true;
    return a == b;
}

fn eqlSlice(comptime Child: type, a: anytype, b: anytype) bool {
    if (a.len != b.len) return false;
    if (a.ptr == b.ptr) return true; // alias fast path
    if (Child == u8) {
        return std.mem.eql(u8, a, b);
    }
    var i: usize = 0;
    while (i < a.len) : (i += 1) {
        if (!eqlValue(Child, a[i], b[i])) return false;
    }
    return true;
}

fn eqlArray(comptime Child: type, comptime len: usize, a: anytype, b: anytype) bool {
    var i: usize = 0;
    while (i < len) : (i += 1) {
        if (!eqlValue(Child, a[i], b[i])) return false;
    }
    return true;
}

fn eqlStruct(comptime T: type, a: T, b: T) bool {
    inline for (@import("zenit_reflection").fields(T)) |f| {
        if (!eqlValue(f.type, @field(a, f.name), @field(b, f.name))) return false;
    }
    return true;
}

/// Bit identity of two values as a shallow copy sees it: every field holds the same bits
/// (pointers and slices the same address and length, floats the same encoding). Unlike a byte
/// comparison of the whole value, padding never counts: it is undefined, and two equal
/// literals of a padded struct (say `struct { id: u32, text: []const u8 }`) generally differ
/// there. An untagged union has no knowable active field; its bytes decide, which can only
/// report a difference, never hide one.
pub fn sameBits(comptime T: type, a: T, b: T) bool {
    if (comptime std.meta.hasUniqueRepresentation(T)) return std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b));
    return switch (@typeInfo(T)) {
        .bool, .int, .@"enum", .error_set, .void, .null => a == b,
        .float => |f| @as(@Int(.unsigned, f.bits), @bitCast(a)) == @as(@Int(.unsigned, f.bits), @bitCast(b)),
        .pointer => |p| if (p.size == .slice) a.ptr == b.ptr and a.len == b.len else a == b,
        .optional => |o| if (a) |x| (if (b) |y| sameBits(o.child, x, y) else false) else b == null,
        .array => |arr| sameBitsSlice(arr.child, &a, &b),
        .error_union => |eu| if (a) |x| (if (b) |y| sameBits(eu.payload, x, y) else |_| false) else |ea| (if (b) |_| false else |eb| ea == eb),
        .@"struct" => |s| if (s.layout == .@"packed")
            @as(s.backing_integer.?, @bitCast(a)) == @as(s.backing_integer.?, @bitCast(b))
        else blk: {
            inline for (@import("zenit_reflection").fields(T)) |f| {
                if (!sameBits(f.type, @field(a, f.name), @field(b, f.name))) break :blk false;
            }
            break :blk true;
        },
        .@"union" => |u| if (u.tag_type) |Tag| blk: {
            if (@as(Tag, a) != @as(Tag, b)) break :blk false;
            switch (a) {
                inline else => |payload, tag| break :blk sameBits(@TypeOf(payload), payload, @field(b, @tagName(tag))),
            }
        } else std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b)),
        else => std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b)),
    };
}

/// `sameBits` element by element (lengths must match).
pub fn sameBitsSlice(comptime E: type, a: []const E, b: []const E) bool {
    if (a.len != b.len) return false;
    if (comptime std.meta.hasUniqueRepresentation(E)) return std.mem.eql(u8, std.mem.sliceAsBytes(a), std.mem.sliceAsBytes(b));
    for (a, b) |x, y| if (!sameBits(E, x, y)) return false;
    return true;
}

/// Feeds the bits `sameBits` compares, and nothing else, to `h`: values that are `sameBits`
/// hash alike whatever their padding holds.
fn hashBits(comptime T: type, h: *std.hash.Wyhash, v: T) void {
    if (comptime std.meta.hasUniqueRepresentation(T)) return h.update(std.mem.asBytes(&v));
    switch (@typeInfo(T)) {
        .bool => h.update(&.{@intFromBool(v)}),
        .int => |i| {
            const U = @Int(.unsigned, (i.bits + 7) / 8 * 8);
            const wide: U = @as(@Int(.unsigned, i.bits), @bitCast(v));
            h.update(std.mem.asBytes(&wide));
        },
        .@"enum" => |e| hashBits(e.tag_type, h, @backingInt(v)),
        .float => |f| hashBits(@Int(.unsigned, f.bits), h, @bitCast(v)),
        .pointer => |p| if (p.size == .slice) {
            hashBits(usize, h, @intFromPtr(v.ptr));
            hashBits(usize, h, v.len);
        } else hashBits(usize, h, @intFromPtr(v)),
        .optional => |o| if (v) |x| {
            h.update(&.{1});
            hashBits(o.child, h, x);
        } else h.update(&.{0}),
        .array => |arr| for (v) |x| hashBits(arr.child, h, x),
        .@"struct" => |s| if (s.layout == .@"packed") hashBits(s.backing_integer.?, h, @bitCast(v)) else {
            inline for (@import("zenit_reflection").fields(T)) |f| hashBits(f.type, h, @field(v, f.name));
        },
        .@"union" => |u| if (u.tag_type) |Tag| {
            hashBits(Tag, h, @as(Tag, v));
            switch (v) {
                inline else => |payload| hashBits(@TypeOf(payload), h, payload),
            }
        } else h.update(std.mem.asBytes(&v)),
        else => h.update(std.mem.asBytes(&v)),
    }
}

// ============================================================================
// Tests
// ============================================================================

test "eqlValue: integers" {
    try testing.expect(eqlValue(i32, 42, 42));
    try testing.expect(!eqlValue(i32, 42, 43));
    try testing.expect(eqlValue(u64, 0, 0));
}

test "eqlValue: bool" {
    try testing.expect(eqlValue(bool, true, true));
    try testing.expect(!eqlValue(bool, true, false));
}

test "eqlValue: float NaN bytewise equal (avoid renotify storm)" {
    const nan = std.math.nan(f32);
    try testing.expect(eqlValue(f32, nan, nan));
}

test "eqlValue: float 0.0 == -0.0 (silently equal, matches IEEE ==)" {
    try testing.expect(eqlValue(f32, 0.0, -0.0));
    try testing.expect(eqlValue(f64, 0.0, -0.0));
}

test "eqlValue: float regular equality" {
    try testing.expect(eqlValue(f32, 1.5, 1.5));
    try testing.expect(!eqlValue(f32, 1.5, 1.6));
}

test "eqlValue: []const u8 compares content not ptr" {
    var buf1: [5]u8 = .{ 'h', 'e', 'l', 'l', 'o' };
    var buf2: [5]u8 = .{ 'h', 'e', 'l', 'l', 'o' };
    const a: []const u8 = &buf1;
    const b: []const u8 = &buf2;
    try testing.expect(a.ptr != b.ptr);
    try testing.expect(eqlValue([]const u8, a, b)); // critical fix
}

test "eqlValue: []const u8 different content" {
    try testing.expect(!eqlValue([]const u8, "hello", "world"));
    try testing.expect(!eqlValue([]const u8, "abc", "abcd"));
}

test "eqlValue: optional" {
    const a: ?i32 = 42;
    const b: ?i32 = 42;
    const c: ?i32 = null;
    const d: ?i32 = null;
    try testing.expect(eqlValue(?i32, a, b));
    try testing.expect(eqlValue(?i32, c, d));
    try testing.expect(!eqlValue(?i32, a, c));
}

test "eqlValue: arrays" {
    const a: [3]i32 = .{ 1, 2, 3 };
    const b: [3]i32 = .{ 1, 2, 3 };
    const c: [3]i32 = .{ 1, 2, 4 };
    try testing.expect(eqlValue([3]i32, a, b));
    try testing.expect(!eqlValue([3]i32, a, c));
}

test "eqlValue: struct field-wise" {
    const S = struct { a: i32, b: f32, c: bool };
    try testing.expect(eqlValue(S, .{ .a = 1, .b = 2.0, .c = true }, .{ .a = 1, .b = 2.0, .c = true }));
    try testing.expect(!eqlValue(S, .{ .a = 1, .b = 2.0, .c = true }, .{ .a = 2, .b = 2.0, .c = true }));
}

test "eqlValue: nested struct with []const u8" {
    const Inner = struct { name: []const u8 };
    const Outer = struct { id: u32, inner: Inner };
    var n1: [4]u8 = .{ 'a', 'b', 'c', 'd' };
    var n2: [4]u8 = .{ 'a', 'b', 'c', 'd' };
    const a = Outer{ .id = 1, .inner = .{ .name = &n1 } };
    const b = Outer{ .id = 1, .inner = .{ .name = &n2 } };
    try testing.expect(n1[0..].ptr != n2[0..].ptr);
    try testing.expect(eqlValue(Outer, a, b));
}

test "eqlValue: enum" {
    const E = enum { a, b, c };
    try testing.expect(eqlValue(E, .a, .a));
    try testing.expect(!eqlValue(E, .a, .b));
}

test "eqlValue: alias slice fast path" {
    const buf = "hello";
    const a: []const u8 = buf;
    const b: []const u8 = buf;
    try testing.expect(a.ptr == b.ptr);
    try testing.expect(eqlValue([]const u8, a, b));
}

const Padded = struct { id: u32, text: []const u8 };

fn padded(id: u32, text: []const u8, fill: u8) Padded {
    var out: Padded = undefined;
    @memset(std.mem.asBytes(&out), fill);
    out.id = id;
    out.text = text;
    return out;
}

test "sameBits: padding never counts, field bits always do" {
    comptime std.debug.assert(@sizeOf(Padded) > @sizeOf(u32) + @sizeOf([]const u8));
    const text: []const u8 = "alpha";
    const a = padded(1, text, 0xAA);
    const b = padded(1, text, 0x55);
    try testing.expect(!std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b)));
    try testing.expect(sameBits(Padded, a, b));
    try testing.expect(!sameBits(Padded, a, padded(2, text, 0xAA)));
    // Same content elsewhere is different bits.
    var copy: [5]u8 = "alpha".*;
    try testing.expect(text.ptr != @as([]const u8, &copy).ptr);
    try testing.expect(!sameBits(Padded, a, padded(1, &copy, 0xAA)));
    try testing.expect(sameBitsSlice(Padded, &.{ a, a }, &.{ b, b }));
    try testing.expect(!sameBitsSlice(Padded, &.{a}, &.{ a, a }));
}

test "sameBits: floats by encoding, optionals, tagged unions, packed structs" {
    try testing.expect(!sameBits(f32, 0.0, -0.0));
    try testing.expect(sameBits(f32, std.math.nan(f32), std.math.nan(f32)));
    try testing.expect(sameBits(?f64, null, null));
    try testing.expect(!sameBits(?f64, null, 1.0));
    const U = union(enum) { none, x: f32, p: Padded };
    try testing.expect(sameBits(U, .none, .none));
    try testing.expect(!sameBits(U, .none, .{ .x = 0 }));
    try testing.expect(sameBits(U, .{ .p = padded(3, "t", 1) }, .{ .p = padded(3, "t", 2) }));
    const P = packed struct { a: u3, b: bool };
    try testing.expect(sameBits(P, .{ .a = 5, .b = true }, .{ .a = 5, .b = true }));
    try testing.expect(!sameBits(P, .{ .a = 5, .b = true }, .{ .a = 4, .b = true }));
    try testing.expect(sameBits(bool, true, true));
}

test "eqKey: slices of padded elements key alike whatever their padding holds" {
    const text: []const u8 = "alpha";
    const a = [_]Padded{ padded(1, text, 0xAA), padded(2, text, 0x11) };
    const b = [_]Padded{ padded(1, text, 0x55), padded(2, text, 0xEE) };
    try testing.expectEqual(eqKey([]const Padded, &a), eqKey([]const Padded, &b));
    const c = [_]Padded{ padded(1, text, 0xAA), padded(3, text, 0x11) };
    try testing.expect(eqKey([]const Padded, &a) != eqKey([]const Padded, &c));
}

test "eqKey: optional slice keys by content hash (old buffer overwritten in place)" {
    var buf = [_]u8{ 't', '2' };
    const old: ?[]const u8 = buf[0..];
    const k_old = eqKey(?[]const u8, old);
    buf[1] = '1'; // the double buffer is rewritten with the next value
    const k_new = eqKey(?[]const u8, @as(?[]const u8, "t1"));
    try testing.expect(!eqlValue(EqKey(?[]const u8), k_old, k_new));
    try testing.expect(eqlValue(EqKey(?[]const u8), eqKey(?[]const u8, null), eqKey(?[]const u8, null)));
}
