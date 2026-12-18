const std = @import("std");
const ui = @import("../core.zig");
test "text publication: imperative label update relayouts" {
    var cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const label = try ui.text(cx, "a", .{ .font_size = 14 });
    const root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 100 }, .align_items = .start }, .{label});
    cx.root = root;
    cx.layout();
    _ = cx.render();
    const before = label.rectFromWorldOrFallback().w;
    try label.setTextContent(cx.allocator, "a much longer label");
    cx.layout();
    _ = cx.render();
    try std.testing.expect(label.rectFromWorldOrFallback().w > before + 20);
}

test "text publication: NumberStepper resizes after digit count change" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    cx.root = root;
    const scope = try ui.Scope.init(cx.allocator, null, cx.owner);
    defer scope.dispose();
    const stepper = try @import("../components/number_stepper/mod.zig").NumberStepper(.{ .value = 9 }).mount(scope, cx);
    const value_node: *ui.Node = stepper.field.text_display_node.?;
    try root.appendChild(cx.allocator, stepper.wrapper);
    cx.layout();
    _ = cx.render();
    const before = value_node.rectFromWorldOrFallback().w;
    stepper.value.?.set(10000);
    cx.layout();
    _ = cx.render();
    try std.testing.expectEqualStrings("10000", value_node.getText().?.content);
    try std.testing.expect(value_node.rectFromWorldOrFallback().w > before + 10);
}

test "text publication: FormField error text updates measured width" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    cx.root = root;
    const scope = try ui.Scope.init(cx.allocator, null, cx.owner);
    defer scope.dispose();
    const fm = @import("../components/form/mod.zig");
    const Data = struct { name: []const u8 };
    const form = try fm.FormOf(Data).create(scope, .{ .name = "" }, .{});
    const field = try fm.FormFieldOf(Data).field(.name, .{ .helper = "ok" }, form, scope, cx);
    // Opt into intrinsic width; the default helper stretches to its parent.
    field.helper_node.setStyleInline(cx.allocator, .{ .width = .{ .fit = .{} } });
    field.wrapper.setStyleInline(cx.allocator, .{ .align_items = .start });
    try root.appendChild(cx.allocator, field.wrapper);
    cx.layout();
    _ = cx.render();
    const before = field.helper_node.rectFromWorldOrFallback().w;
    form.meta(.name).error_sig.set("first line\nsecond line\nthird line");
    cx.layout();
    _ = cx.render();
    try std.testing.expectEqualStrings("first line\nsecond line\nthird line", field.helper_node.getText().?.content);
    try std.testing.expect(field.helper_node.rectFromWorldOrFallback().w > before + 10);
}

test "text publication: borrowed same-buffer edits change metrics and settle" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    // Deterministic proportional backend: headless default measurement assigns
    // equal advances to i and W, so it cannot prove this geometry transition.
    cx.text.measure_fn = struct {
        fn measure(ptr: [*]const u8, len: usize, _: f32, _: u16, _: bool) f32 {
            var width: f32 = 0;
            for (ptr[0..len]) |byte| width += if (byte == 'W') @as(f32, 12) else 3;
            return width;
        }
    }.measure;
    defer @import("text_layout.zig").setMeasureFn(null);
    var bytes = @as([5]u8, @splat('i'));
    const label = try ui.text(cx, "", .{});
    label.setText(.{ .content = &bytes });
    cx.root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 100 }, .align_items = .start }, .{label});
    cx.layout();
    _ = cx.render();
    const before = label.rectFromWorldOrFallback().w;
    @memset(&bytes, 'W');
    label.setText(label.getText());
    try std.testing.expect(label.frame_state.state_bits.dirty.core.layout);
    cx.layout();
    _ = cx.render();
    try std.testing.expect(label.rectFromWorldOrFallback().w > before);
    label.setText(label.getText());
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.layout);
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.render);
}

test "text publication: colors repaint and span metrics remeasure" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const label = try ui.text(cx, "hello", .{});
    cx.root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 100 } }, .{label});
    var spans = [_]ui.TextSpan{.{ .start = 0, .end = 5 }};
    var t = label.getText().?;
    t.spans = &spans;
    label.setText(t);
    cx.layout();
    _ = cx.render();
    t = label.getText().?;
    t.color = ui.Color.rgb(1, 2, 3);
    spans[0].color = ui.Color.rgb(4, 5, 6);
    label.setText(t);
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.layout);
    try std.testing.expect(label.frame_state.state_bits.dirty.core.render);
    _ = cx.render();
    spans[0].font_weight = 700;
    label.setText(label.getText());
    try std.testing.expect(label.frame_state.state_bits.dirty.core.layout);
    cx.layout();
    _ = cx.render();
    t = label.getText().?;
    t.spans_affect_layout = false;
    label.setText(t);
    cx.layout();
    _ = cx.render();
    spans[0].font_weight = 400;
    label.setText(label.getText());
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.layout);
}

test "text publication: presence inline and owned replacements" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const label = try ui.text(cx, "hello", .{});
    cx.root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 100 } }, .{label});
    cx.layout();
    _ = cx.render();
    label.setText(null);
    try std.testing.expect(label.frame_state.state_bits.dirty.core.layout);
    cx.layout();
    _ = cx.render();
    var t: ui.TextProps = .{};
    try t.setInlineContent("short");
    label.setText(t);
    try std.testing.expect(label.frame_state.state_bits.dirty.core.layout);
    cx.layout();
    _ = cx.render();
    try label.setTextContent(cx.allocator, "short");
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.layout);
    try std.testing.expect(!label.frame_state.state_bits.dirty.core.render);
    try label.setTextContent(cx.allocator, "much longer owned content");
    try std.testing.expect(label.frame_state.state_bits.dirty.core.layout);
}

test "text publication: wrapped content remeasures height" {
    const cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    cx.setViewport(400, 300);
    const label = try ui.text(cx, "first", .{ .wrap = .newline_only });
    cx.root = try ui.box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{label});
    cx.layout();
    _ = cx.render();
    const before = label.rectFromWorldOrFallback().h;
    try label.setTextContent(cx.allocator, "first\nsecond\nthird");
    cx.layout();
    _ = cx.render();
    try std.testing.expect(label.rectFromWorldOrFallback().h > before + 10);
}

test "text publication: setContent 长文本经节点替换 / 销毁不泄漏、不截断" {
    const alloc = std.testing.allocator;
    const cx = try ui.Cx.init(alloc, std.testing.io);
    defer cx.deinit();
    const node = try ui.text(cx, "", .{});
    defer cx.freeNode(node);
    inline for (.{ "first value that is longer than inline", "short", "second long value, also beyond sixteen bytes" }) |s| {
        var t = node.getText().?;
        try t.setContent(cx.allocator, s);
        node.setText(t);
        try std.testing.expectEqualStrings(s, node.getText().?.content);
    }
}

test "getText lifetime: a write-back keeps the borrowed slice; the node's own text may feed setTextContent" {
    var cx = try ui.Cx.init(std.testing.allocator, std.testing.io);
    defer cx.deinit();
    const label = try ui.text(cx, "initial", .{ .font_size = 14 });
    cx.root = try ui.box(cx, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 } }, .{label});
    try label.setTextContent(cx.allocator, "owned label text");
    // Read -> change a style field -> write the same content back: the node keeps its (owned)
    // bytes, so the slice read before the write is still the node's text.
    const before = label.getText().?;
    var restyled = before;
    restyled.font_size = 18;
    label.setText(restyled);
    try std.testing.expect(label.getTextRaw().?.owned);
    try std.testing.expect(label.getText().?.content.ptr == before.content.ptr);
    try std.testing.expectEqualStrings("owned label text", before.content);
    // The node's own text as the input of a write that replaces it: copied before the write
    // releases the old bytes.
    try label.setTextContent(cx.allocator, label.getText().?.content[6..11]);
    try std.testing.expectEqualStrings("label", label.getText().?.content);
    try std.testing.expectEqual(@as(f32, 18), label.getText().?.font_size);
}
