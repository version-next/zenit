//! UTF-8, grapheme boundaries and shared text coordinates.
const std = @import("std");

pub const utf8 = @import("utf8.zig");
pub const grapheme = @import("grapheme.zig");
pub const text_coordinates = @import("text_coordinates.zig");
pub const ByteOffset = text_coordinates.ByteOffset;
pub const GraphemeIndex = text_coordinates.GraphemeIndex;
pub const LineIndex = text_coordinates.LineIndex;
pub const TextPosition = text_coordinates.TextPosition;
pub const Affinity = text_coordinates.Affinity;
pub const BoundaryBias = text_coordinates.BoundaryBias;
pub const VisualLine = text_coordinates.VisualLine;
pub const OwnedVisualLine = text_coordinates.OwnedVisualLine;

/// ASCII editor word separators. Non-ASCII bytes are left to the caller.
pub fn isWordSeparator(c: u8) bool {
    return switch (c) {
        ' ', '\t', '\n', '\r', '.', ',', ';', ':', '!', '?', '(', ')', '[', ']', '{', '}', '<', '>', '"', '\'', '`', '/', '\\', '|', '@', '#', '$', '%', '^', '&', '*', '-', '+', '=', '~' => true,
        else => false,
    };
}

test {
    std.testing.refAllDecls(@This());
}
