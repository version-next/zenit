/// TextareaDocument, lightweight document type
///
/// Satisfies comptime duck typing for DocCursor(Doc) + WrapMap(Doc).
/// Uses contiguous u8 array + line_starts index, suitable for Textarea's mid-size text.
const std = @import("std");
const Allocator = std.mem.Allocator;
const core_mod = @import("zenit_piece_tree");
pub const LineCol = core_mod.cursor.LineCol;

pub const TextareaDocument = struct {
    allocator: Allocator,
    text: std.ArrayListUnmanaged(u8) = .empty,
    /// Start byte offset of each line (line_starts[0] == 0 always holds)
    line_starts: std.ArrayListUnmanaged(usize) = .empty,

    pub fn init(allocator: Allocator) TextareaDocument {
        return initFallible(allocator) catch @panic("OOM: TextareaDocument.init 无法建立 line_starts[0]=0 不变式");
    }

    /// Fallible builders must establish the first-line invariant before
    /// publishing the document, and propagate allocation failure to callers.
    pub fn initFallible(allocator: Allocator) !TextareaDocument {
        var doc = TextareaDocument{ .allocator = allocator };
        try doc.line_starts.append(allocator, 0);
        return doc;
    }

    pub fn deinit(self: *TextareaDocument) void {
        self.text.deinit(self.allocator);
        self.line_starts.deinit(self.allocator);
    }

    /// Prepare text and every line start without changing the live document.
    /// The caller can still allocate its undo snapshot before publishing.
    pub const PreparedReplace = struct {
        owner: *TextareaDocument,
        candidate: TextareaDocument,
        active: bool = true,

        pub fn deinit(self: *PreparedReplace) void {
            if (self.active) self.candidate.deinit();
            self.active = false;
        }

        pub fn commit(self: *PreparedReplace) void {
            std.debug.assert(self.active);
            std.mem.swap(TextareaDocument, self.owner, &self.candidate);
            self.deinit();
        }
    };

    pub fn prepareReplace(self: *TextareaDocument, start: usize, end: usize, input: []const u8) !PreparedReplace {
        if (start > end or end > self.text.items.len) return error.InvalidRange;
        var candidate: TextareaDocument = .{ .allocator = self.allocator };
        errdefer candidate.deinit();
        const total = try std.math.add(usize, self.text.items.len - (end - start), input.len);
        try candidate.text.ensureTotalCapacity(self.allocator, total);
        candidate.text.appendSliceAssumeCapacity(self.text.items[0..start]);
        candidate.text.appendSliceAssumeCapacity(input);
        candidate.text.appendSliceAssumeCapacity(self.text.items[end..]);
        // Existing starts at or before start stay valid. Starts after end
        // come from untouched newlines and only need an offset adjustment.
        // A first setText may populate a zero-initialized display document.
        const prefix: []const usize = if (start == 0) &.{0} else self.line_starts.items[0 .. self.offsetToLineCol(start).line + 1];
        const suffix: []const usize = if (end == self.totalLength()) &.{} else self.line_starts.items[self.offsetToLineCol(end).line + 1 ..];
        try candidate.line_starts.ensureTotalCapacityPrecise(self.allocator, prefix.len + std.mem.count(u8, input, "\n") + suffix.len);
        candidate.line_starts.appendSliceAssumeCapacity(prefix);
        for (input, 0..) |byte, i| {
            if (byte == '\n') candidate.line_starts.appendAssumeCapacity(start + i + 1);
        }
        for (suffix) |offset| candidate.line_starts.appendAssumeCapacity(start + input.len + (offset - end));
        return .{ .owner = self, .candidate = candidate };
    }

    // ===== DocCursor interface (8 items) =====

    pub fn totalLength(self: *const TextareaDocument) usize {
        return self.text.items.len;
    }

    pub fn lineCount(self: *const TextareaDocument) usize {
        return self.line_starts.items.len;
    }

    pub fn offsetToLineCol(self: *const TextareaDocument, offset: usize) LineCol {
        const off = @min(offset, self.text.items.len);
        const starts = self.line_starts.items;
        // Binary search: find max line such that line_starts[line] <= off
        var lo: usize = 0;
        var hi: usize = starts.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (starts[mid] <= off) {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        const line = if (lo > 0) lo - 1 else 0;
        return .{ .line = line, .col = off - starts[line] };
    }

    pub fn lineColToOffset(self: *const TextareaDocument, line: usize, col: usize) usize {
        const starts = self.line_starts.items;
        if (line >= starts.len) return self.text.items.len;
        const line_start = starts[line];
        const line_end = self.getLineEnd(line);
        return line_start + @min(col, line_end - line_start);
    }

    pub fn getLineStart(self: *const TextareaDocument, line: usize) usize {
        if (line >= self.line_starts.items.len) return self.text.items.len;
        return self.line_starts.items[line];
    }

    pub fn getLineEnd(self: *const TextareaDocument, line: usize) usize {
        const starts = self.line_starts.items;
        if (line >= starts.len) return self.text.items.len;
        if (line + 1 < starts.len) {
            // Line end = next line start - 1 (skip \n)
            return starts[line + 1] - 1;
        }
        return self.text.items.len;
    }

    pub fn getByteAt(self: *const TextareaDocument, offset: usize) ?u8 {
        if (offset >= self.text.items.len) return null;
        return self.text.items[offset];
    }

    pub fn deleteRange(self: *TextareaDocument, start: usize, len: usize) !void {
        if (len == 0) return;
        const actual_start = @min(start, self.text.items.len);
        const actual_end = actual_start + @min(len, self.text.items.len - actual_start);
        const actual_len = actual_end - actual_start;
        if (actual_len == 0) return;

        // Delete text
        const items = self.text.items;
        if (actual_end < items.len) {
            std.mem.copyForwards(u8, items[actual_start .. items.len - actual_len], items[actual_end..items.len]);
        }
        self.text.shrinkRetainingCapacity(items.len - actual_len);

        // Deletion cannot add lines, so the existing index capacity suffices.
        self.line_starts.clearRetainingCapacity();
        self.line_starts.appendAssumeCapacity(0);
        for (self.text.items, 0..) |byte, i| {
            if (byte == '\n') self.line_starts.appendAssumeCapacity(i + 1);
        }
    }

    // ===== WrapMap additional interface (3 items) =====

    pub fn getLineLength(self: *const TextareaDocument, line: usize) usize {
        return self.getLineEnd(line) - self.getLineStart(line);
    }

    pub fn getTextBuf(self: *const TextareaDocument, start: usize, len: usize, buf: []u8) ![]const u8 {
        const actual_start = @min(start, self.text.items.len);
        const actual_end = actual_start + @min(len, self.text.items.len - actual_start);
        const actual_len = actual_end - actual_start;
        if (actual_len == 0) return buf[0..0];
        const copy_len = @min(actual_len, buf.len);
        @memcpy(buf[0..copy_len], self.text.items[actual_start .. actual_start + copy_len]);
        return buf[0..copy_len];
    }

    pub fn getTextAlloc(self: *const TextareaDocument, alloc: Allocator, start: usize, len: usize) ![]const u8 {
        const actual_start = @min(start, self.text.items.len);
        const actual_end = actual_start + @min(len, self.text.items.len - actual_start);
        const actual_len = actual_end - actual_start;
        if (actual_len == 0) {
            const empty = try alloc.alloc(u8, 0);
            return empty;
        }
        const result = try alloc.alloc(u8, actual_len);
        @memcpy(result, self.text.items[actual_start..actual_end]);
        return result;
    }

    // ===== Own methods =====

    /// Replace the entire document content and rebuild line/UTF-16 indexes atomically.
    /// On allocation failure, the old document and its indexes remain intact.
    pub fn setText(self: *TextareaDocument, content: []const u8) !void {
        var prepared = try self.prepareReplace(0, self.totalLength(), content);
        defer prepared.deinit();
        prepared.commit();
    }

    /// Prepare both text and indexes; content may borrow the current document.
    pub fn insertAt(self: *TextareaDocument, offset: usize, content: []const u8) !void {
        if (content.len == 0) return;
        const pos = @min(offset, self.text.items.len);
        var prepared = try self.prepareReplace(pos, pos, content);
        defer prepared.deinit();
        prepared.commit();
    }

    /// Get all text
    pub fn getText(self: *const TextareaDocument) []const u8 {
        return self.text.items;
    }
};

// ============================================================================
// Tests
// ============================================================================

test "TextareaDocument: init and basic ops" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try std.testing.expectEqual(@as(usize, 0), doc.totalLength());
    try std.testing.expectEqual(@as(usize, 1), doc.lineCount());
}

test "TextareaDocument: setText and lineCount" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello\nworld\nfoo");
    try std.testing.expectEqual(@as(usize, 15), doc.totalLength());
    try std.testing.expectEqual(@as(usize, 3), doc.lineCount());

    try std.testing.expectEqual(@as(usize, 0), doc.getLineStart(0));
    try std.testing.expectEqual(@as(usize, 5), doc.getLineEnd(0));
    try std.testing.expectEqual(@as(usize, 6), doc.getLineStart(1));
    try std.testing.expectEqual(@as(usize, 11), doc.getLineEnd(1));
    try std.testing.expectEqual(@as(usize, 12), doc.getLineStart(2));
    try std.testing.expectEqual(@as(usize, 15), doc.getLineEnd(2));
}

test "TextareaDocument: offsetToLineCol" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello\nworld");
    const lc0 = doc.offsetToLineCol(0);
    try std.testing.expectEqual(@as(usize, 0), lc0.line);
    try std.testing.expectEqual(@as(usize, 0), lc0.col);

    const lc5 = doc.offsetToLineCol(5);
    try std.testing.expectEqual(@as(usize, 0), lc5.line);
    try std.testing.expectEqual(@as(usize, 5), lc5.col);

    const lc6 = doc.offsetToLineCol(6);
    try std.testing.expectEqual(@as(usize, 1), lc6.line);
    try std.testing.expectEqual(@as(usize, 0), lc6.col);

    const lc8 = doc.offsetToLineCol(8);
    try std.testing.expectEqual(@as(usize, 1), lc8.line);
    try std.testing.expectEqual(@as(usize, 2), lc8.col);
}

test "TextareaDocument: lineColToOffset" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello\nworld");
    try std.testing.expectEqual(@as(usize, 0), doc.lineColToOffset(0, 0));
    try std.testing.expectEqual(@as(usize, 3), doc.lineColToOffset(0, 3));
    try std.testing.expectEqual(@as(usize, 5), doc.lineColToOffset(0, 100)); // clamp
    try std.testing.expectEqual(@as(usize, 6), doc.lineColToOffset(1, 0));
    try std.testing.expectEqual(@as(usize, 9), doc.lineColToOffset(1, 3));
}

test "TextareaDocument: insertAt" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("helo");
    try doc.insertAt(3, "l");
    try std.testing.expectEqualStrings("hello", doc.getText());

    try doc.insertAt(5, "\nworld");
    try std.testing.expectEqualStrings("hello\nworld", doc.getText());
    try std.testing.expectEqual(@as(usize, 2), doc.lineCount());
}

test "TextareaDocument: deleteRange" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello\nworld");
    try doc.deleteRange(5, 1); // delete \n
    try std.testing.expectEqualStrings("helloworld", doc.getText());
    try std.testing.expectEqual(@as(usize, 1), doc.lineCount());

    try doc.deleteRange(0, 5); // delete "hello"
    try std.testing.expectEqualStrings("world", doc.getText());
}

test "TextareaDocument: getByteAt" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("abc");
    try std.testing.expectEqual(@as(?u8, 'a'), doc.getByteAt(0));
    try std.testing.expectEqual(@as(?u8, 'c'), doc.getByteAt(2));
    try std.testing.expectEqual(@as(?u8, null), doc.getByteAt(3));
}

test "TextareaDocument: getTextBuf and getTextAlloc" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello world");
    var buf: [5]u8 = undefined;
    const slice = try doc.getTextBuf(6, 5, &buf);
    try std.testing.expectEqualStrings("world", slice);

    const heap = try doc.getTextAlloc(alloc, 0, 5);
    defer alloc.free(heap);
    try std.testing.expectEqualStrings("hello", heap);
}

test "TextareaDocument: getLineLength" {
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("abc\nde\nfghij");
    try std.testing.expectEqual(@as(usize, 3), doc.getLineLength(0));
    try std.testing.expectEqual(@as(usize, 2), doc.getLineLength(1));
    try std.testing.expectEqual(@as(usize, 5), doc.getLineLength(2));
}

test "TextareaDocument: DocCursor compatibility" {
    const DocCursor = core_mod.cursor.DocCursor;
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("hello\nworld");
    var cursor = DocCursor(TextareaDocument){};

    // moveRight
    cursor.moveRight(&doc, false);
    try std.testing.expectEqual(@as(usize, 1), cursor.offset);

    // moveTo end of first line
    cursor.moveTo(5);
    try std.testing.expectEqual(@as(usize, 5), cursor.offset);

    // moveDown
    cursor.moveDown(&doc, false);
    try std.testing.expectEqual(@as(usize, 11), cursor.offset); // "world" end (col 5 clamped)

    // moveUp
    cursor.moveUp(&doc, false);
    try std.testing.expectEqual(@as(usize, 5), cursor.offset);
}

test "TextareaDocument: WrapMap compatibility" {
    const WrapMap = core_mod.wrap_map.WrapMap;
    const alloc = std.testing.allocator;
    var doc = TextareaDocument.init(alloc);
    defer doc.deinit();

    try doc.setText("short\nthis is a longer line that might wrap");

    var wm = WrapMap(TextareaDocument).init(alloc, @import("std").testing.io);
    defer wm.deinit();
    wm.char_width = 8.0;
    wm.setWrapWidth(100, &doc);
    wm.setEnabled(true, &doc);
    _ = wm.rewrapInterpolatedAll(&doc);

    // At least 2 display lines (second line will be wrapped)
    try std.testing.expect(wm.total_display_lines >= 2);

    // bufferToDisplay should work normally
    const dp = wm.bufferToDisplay(0, 3);
    try std.testing.expectEqual(@as(u32, 0), dp.display_line);
    try std.testing.expectEqual(@as(usize, 3), dp.display_col);
}

test "TextareaDocument allocation failure keeps replacement text and line index" {
    const t = std.testing;
    for ([_]bool{ false, true }) |insertion| {
        var failing = t.FailingAllocator.init(t.allocator, .{});
        var doc = TextareaDocument.init(failing.allocator());
        defer doc.deinit();
        try doc.setText("keep\ntail");
        const before_text = doc.text.items.ptr;
        const before_lines = doc.line_starts.items.ptr;
        failing.fail_index = failing.alloc_index;
        failing.resize_fail_index = failing.resize_index;
        if (insertion) {
            // Fits the existing text allocation, but exceeds line index capacity.
            try t.expectError(error.OutOfMemory, doc.insertAt(0, (@as([("\n").len * (12)]u8, @bitCast(@as([12][("\n").len]u8, @splat(("\n").*)))) ++ "")));
        } else {
            try t.expectError(error.OutOfMemory, doc.setText((@as([("new\n").len * (300)]u8, @bitCast(@as([300][("new\n").len]u8, @splat(("new\n").*)))) ++ "")));
        }
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);
        try t.expect(failing.has_induced_failure);
        try t.expectEqualStrings("keep\ntail", doc.getText());
        try t.expectEqualSlices(usize, &.{ 0, 5 }, doc.line_starts.items);
        try t.expectEqual(@as(usize, 0), doc.offsetToLineCol(0).line);
        try t.expectEqual(@as(usize, 1), doc.offsetToLineCol(5).line);
        try t.expectEqual(@as(usize, 4), doc.offsetToLineCol(9).col);
        try t.expectEqual(before_text, doc.text.items.ptr);
        try t.expectEqual(before_lines, doc.line_starts.items.ptr);
    }
}

test "TextareaDocument replacement and aliased insertion fail atomically at every allocation" {
    const t = std.testing;
    for ([_]bool{ false, true }) |insertion| {
        var succeeded = false;
        for (0..100) |failure| {
            var failing = t.FailingAllocator.init(t.allocator, .{});
            var doc = TextareaDocument.init(failing.allocator());
            defer doc.deinit();
            const initial = (@as([("a\n").len * (100)]u8, @bitCast(@as([100][("a\n").len]u8, @splat(("a\n").*)))) ++ "");
            try doc.setText(initial);
            const old_text = doc.text.items.ptr;
            const old_lines = doc.line_starts.items.ptr;
            failing.fail_index = failing.alloc_index + failure;
            failing.resize_fail_index = failing.resize_index;
            const result = if (insertion) doc.insertAt(1, doc.getText()) else doc.setText((@as([("b\n").len * (300)]u8, @bitCast(@as([300][("b\n").len]u8, @splat(("b\n").*)))) ++ ""));
            failing.fail_index = std.math.maxInt(usize);
            failing.resize_fail_index = std.math.maxInt(usize);
            if (result) |_| {
                succeeded = true;
            } else |_| {
                try t.expect(failing.has_induced_failure);
                try t.expectEqualStrings(initial, doc.getText());
                try t.expectEqual(old_text, doc.text.items.ptr);
                try t.expectEqual(old_lines, doc.line_starts.items.ptr);
                try t.expectEqual(@as(usize, 101), doc.lineCount());
                for (doc.line_starts.items, 0..) |offset, line| try t.expectEqual(line * 2, offset);
                if (insertion) try doc.insertAt(1, doc.getText()) else try doc.setText((@as([("b\n").len * (300)]u8, @bitCast(@as([300][("b\n").len]u8, @splat(("b\n").*)))) ++ ""));
            }
            const expected = if (insertion) "a" ++ initial ++ initial[1..] else (@as([("b\n").len * (300)]u8, @bitCast(@as([300][("b\n").len]u8, @splat(("b\n").*)))) ++ "");
            try t.expectEqualStrings(expected, doc.getText());
            var line: usize = 1;
            for (expected, 0..) |byte, i| {
                if (byte == '\n') {
                    try t.expectEqual(i + 1, doc.getLineStart(line));
                    line += 1;
                }
            }
            try t.expectEqual(line, doc.lineCount());
            if (succeeded) break;
        }
        try t.expect(succeeded);
    }
}

test "TextareaDocument deletion allocates nothing and public ranges saturate" {
    const t = std.testing;
    var failing = t.FailingAllocator.init(t.allocator, .{});
    var doc = TextareaDocument.init(failing.allocator());
    defer doc.deinit();
    try doc.setText("ab\ncd\nef");
    const max = std.math.maxInt(usize);
    var buffer: [20]u8 = undefined;
    try t.expectEqualStrings("d\nef", try doc.getTextBuf(4, max, &buffer));
    const suffix = try doc.getTextAlloc(t.allocator, 4, max);
    defer t.allocator.free(suffix);
    try t.expectEqualStrings("d\nef", suffix);
    try t.expectEqualStrings("", try doc.getTextBuf(max, max, &buffer));
    try t.expectEqual(@as(usize, 5), doc.lineColToOffset(1, max));
    const allocations = failing.alloc_index;
    failing.fail_index = allocations;
    failing.resize_fail_index = failing.resize_index;
    try doc.deleteRange(2, 3);
    try t.expectEqualStrings("ab\nef", doc.getText());
    try t.expectEqualSlices(usize, &.{ 0, 3 }, doc.line_starts.items);
    try doc.deleteRange(max, max);
    try doc.deleteRange(3, max);
    try t.expectEqualStrings("ab\n", doc.getText());
    try t.expectEqualSlices(usize, &.{ 0, 3 }, doc.line_starts.items);
    try doc.deleteRange(0, max);
    try t.expectEqualStrings("", doc.getText());
    try t.expectEqualSlices(usize, &.{0}, doc.line_starts.items);
    try t.expectEqual(allocations, failing.alloc_index);
}

/// Current canonical display rows, including hard-newline bytes in the final
/// segment of each buffer line. No estimated/interpolated rows are published.
pub fn displayLineBoundaries(allocator: std.mem.Allocator, doc: *const TextareaDocument, map: anytype) ![]u32 {
    if (map.enabled and (map.needs_rebuild or map.has_interpolated_lines)) return error.AccessibilityLayoutPending;
    const length = doc.totalLength();
    if (length > std.math.maxInt(u32)) return error.AccessibilityTextTooLarge;
    var result: std.ArrayList(u32) = .empty;
    defer result.deinit(allocator);
    try result.append(allocator, 0);
    for (0..doc.lineCount()) |line| {
        const start = doc.getLineStart(line);
        if (start > length) return error.AccessibilityInvalidLine;
        if (start > result.items[result.items.len - 1]) try result.append(allocator, @intCast(start));
        for (map.breaksForBuffer(line)) |relative| {
            const position = start + relative;
            if (position > length or position <= result.items[result.items.len - 1]) return error.AccessibilityInvalidLine;
            try result.append(allocator, @intCast(position));
        }
    }
    if (result.items[result.items.len - 1] != length) try result.append(allocator, @intCast(length));
    return result.toOwnedSlice(allocator);
}

test "TextareaDocument: replacement line index matches a fresh scan at every boundary" {
    const original = "ab\n\n中\ncd\n";
    const insertions = [_][]const u8{ "", "x", "\n", "ab\n中\n" };
    var doc = TextareaDocument{ .allocator = std.testing.allocator };
    defer doc.deinit();
    try doc.setText(original);
    for (0..original.len + 1) |start| {
        for (start..original.len + 1) |end| {
            for (insertions) |input| {
                var prepared = try doc.prepareReplace(start, end, input);
                defer prepared.deinit();
                const result = prepared.candidate.getText();
                try std.testing.expectEqualSlices(u8, original[0..start], result[0..start]);
                try std.testing.expectEqualSlices(u8, input, result[start..][0..input.len]);
                try std.testing.expectEqualSlices(u8, original[end..], result[start + input.len ..]);
                const starts = prepared.candidate.line_starts.items;
                try std.testing.expectEqual(@as(usize, 0), starts[0]);
                var line: usize = 1;
                for (result, 0..) |byte, i| if (byte == '\n') {
                    try std.testing.expect(line < starts.len);
                    try std.testing.expectEqual(i + 1, starts[line]);
                    line += 1;
                };
                try std.testing.expectEqual(line, starts.len);
            }
        }
    }
}
