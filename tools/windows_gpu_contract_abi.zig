//! Compile-time layout checks between a contract's own uniform/instance structs and the
//! production structs the renderers upload.
//!
//! Contracts keep local structs so their cases can use short names and test defaults, but the
//! bytes they bind must have the production layout: when a renderer grows a field (and its HLSL
//! cbuffer grows with it), a stale local struct binds fewer bytes than the shader reflects and the
//! contract only fails at run time, on Windows hardware. Comparing here makes that a build error.
const std = @import("std");

const Leaf = struct { offset: usize, type: type };

/// Byte-carrying fields of `T`, with nested extern structs expanded, at absolute offsets.
/// Zero-sized fields (backend-specific members that vanish on D3D12) carry no bytes and are skipped.
fn leaves(comptime T: type, comptime base: usize) []const Leaf {
    comptime {
        var out: []const Leaf = &.{};
        const info = @typeInfo(T).@"struct";
        for (info.field_names, info.field_types) |name, Field| {
            if (@sizeOf(Field) == 0) continue;
            const offset = base + @offsetOf(T, name);
            const nested = @typeInfo(Field) == .@"struct" and @typeInfo(Field).@"struct".layout == .@"extern";
            out = out ++ if (nested) leaves(Field, offset) else &[_]Leaf{.{ .offset = offset, .type = Field }};
        }
        return out;
    }
}

/// `Local` must have `Production`'s size and the same field types at the same offsets, in order.
/// Field names are not compared: contracts may name fields differently or group a shared header.
pub fn expectSameLayout(comptime Local: type, comptime Production: type) void {
    comptime {
        const label = @typeName(Local) ++ " vs production " ++ @typeName(Production);
        if (@sizeOf(Local) != @sizeOf(Production))
            @compileError(std.fmt.comptimePrint("{s}: size {d} != {d}", .{ label, @sizeOf(Local), @sizeOf(Production) }));
        const local = leaves(Local, 0);
        const production = leaves(Production, 0);
        if (local.len != production.len)
            @compileError(std.fmt.comptimePrint("{s}: {d} fields != {d}", .{ label, local.len, production.len }));
        for (local, production, 0..) |l, p, i| {
            if (l.offset != p.offset or l.type != p.type)
                @compileError(std.fmt.comptimePrint("{s}: field {d} is {s} at {d}, production has {s} at {d}", .{ label, i, @typeName(l.type), l.offset, @typeName(p.type), p.offset }));
        }
    }
}
