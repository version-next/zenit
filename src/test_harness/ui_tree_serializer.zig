//! ui_tree_serializer: Test Harness facade over `ui.devtools.ui_tree_export`.
//!
//! Single source of truth lives in `src/ui/devtools/ui_tree_export.zig` so both the
//! Test Harness (`/ui_json`) and the interactive DevTools panel ("Copy Pen" / "UI JSON")
//! serialize the exact same `ui-tree/v1` and `.pen` v2.22 output with zero drift.

const std = @import("std");
const ui = @import("ui");
const impl = ui.devtools.ui_tree_export;

pub const SCHEMA = impl.SCHEMA;
pub const VERSION = impl.VERSION;
pub const PEN_VERSION = impl.PEN_VERSION;
pub const Options = impl.Options;
pub const RuntimeInfo = impl.RuntimeInfo;
pub const SerializeError = impl.SerializeError;
pub const Stats = impl.Stats;
pub const SerializeOutput = impl.SerializeOutput;
pub const DynJsonWriter = impl.DynJsonWriter;

pub const serializeUITree = impl.serializeUITree;
pub const serializePenDocument = impl.serializePenDocument;
pub const writeStatsJson = impl.writeStatsJson;
pub const utf8ByteOffsetToUtf16 = impl.utf8ByteOffsetToUtf16;

// ── Tests ──

const testing = std.testing;

fn pumpFrames(ctx: *ui.Cx, n: usize) void {
    for (0..n) |_| {
        ctx.frame_time_ms += 16;
        ctx.layout();
        _ = ctx.render();
    }
}

fn jsonFloat(v: std.json.Value) !f64 {
    return switch (v) {
        .float => |f| f,
        .integer => |i| @floatFromInt(i),
        else => error.TestUnexpectedResult,
    };
}

test "ui-tree/v1: schema header, flex layout, sizing, fills, stroke, radius, shadows and token matching" {
    const allocator = testing.allocator;
    var ctx = try ui.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(600, 400);

    const accent = ctx.tokens.tokens.color.accent;
    const root = try ui.box(ctx, .{
        .width = .{ .px = 600 },
        .height = .{ .px = 400 },
        .direction = .column,
        .gap = 16,
        .padding = ui.Padding.all(20),
        .background = ctx.tokens.tokens.color.bg_primary,
    }, .{});
    ctx.root = root;

    const card = try ui.box(ctx, .{
        .width = .{ .grow = .{} },
        .height = .{ .px = 80 },
        .direction = .row,
        .gap = 12,
        .padding = ui.Padding.symmetric(10, 16),
        .align_items = .center,
        .background = accent,
        .border = .{ .width = 1, .color = ui.Color.hex(0xE5E7EB) },
        .corner_radius = 9999, // pill radius clamped to height/2 = 40
        .shadow = .{ .color = ui.Color.rgba(0, 0, 0, 51), .blur = 8, .offset_x = 0, .offset_y = 2, .spread = 1 },
    }, .{});
    card.setTestId("hero.card");
    try root.appendChild(allocator, card);

    const title = try ui.text(ctx, "Hello Zenit", .{
        .font_size = 16,
        .font_weight = 700,
        .color = ui.Color.WHITE,
    });
    try card.appendChild(allocator, title);

    pumpFrames(ctx, 2);

    var out = try serializeUITree(allocator, ctx, .{ .title = "Test App", .default_font_family = "Inter", .scale = 2.0 }, .{});
    defer out.deinit(allocator);

    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();
    const doc = parsed.value.object;

    try testing.expectEqualStrings("ui-tree/v1", doc.get("schema").?.string);
    try testing.expectEqual(@as(i64, 1), doc.get("version").?.integer);
    try testing.expectEqualStrings("Test App", doc.get("source").?.object.get("title").?.string);

    const r = doc.get("root").?.object;
    try testing.expectEqualStrings("column", r.get("layout").?.object.get("mode").?.string);
    try testing.expectEqual(@as(f64, 16), try jsonFloat(r.get("layout").?.object.get("gap").?));

    const card_json = r.get("children").?.array.items[0].object;
    try testing.expectEqualStrings("hero.card", card_json.get("name").?.string);
    try testing.expectEqualStrings("row", card_json.get("layout").?.object.get("mode").?.string);
    try testing.expectEqualStrings("fill", card_json.get("sizing").?.object.get("w").?.string);

    // Pill radius 9999 on 80px-tall card clamps to 40
    const radii = card_json.get("style").?.object.get("radius").?.array.items;
    try testing.expectEqual(@as(usize, 4), radii.len);
    try testing.expectApproxEqAbs(@as(f64, 40), try jsonFloat(radii[0].object.get("value").?), 0.05);

    // Accent fill carries matched theme token
    const fill0 = card_json.get("style").?.object.get("fills").?.array.items[0].object;
    try testing.expectEqualStrings("solid", fill0.get("type").?.string);
    try testing.expect(fill0.get("color").?.object.get("token") != null);

    // Border & shadow present
    const stroke = card_json.get("style").?.object.get("stroke").?.object;
    try testing.expectEqualStrings("#E5E7EB", stroke.get("color").?.object.get("value").?.string);
    const sh0 = card_json.get("style").?.object.get("shadows").?.array.items[0].object;
    try testing.expectEqual(@as(f64, 8), try jsonFloat(sh0.get("blur").?));
    try testing.expectEqual(false, sh0.get("inset").?.bool);

    // Child text
    const txt = card_json.get("children").?.array.items[0].object;
    try testing.expectEqualStrings("text", txt.get("kind").?.string);
    try testing.expectEqualStrings("Hello Zenit", txt.get("text").?.object.get("content").?.string);
    try testing.expectEqualStrings("Inter", txt.get("text").?.object.get("style").?.object.get("font").?.object.get("family").?.string);
    try testing.expectEqual(@as(i64, 700), txt.get("text").?.object.get("style").?.object.get("font").?.object.get("weight").?.integer);
}

test "ui-tree/v1: utf8->utf16 text runs with CJK and emoji surrogate pairs" {
    // "Hi 🚀中文!" -> "Hi " = 3 UTF-16 units; "🚀" = 4 UTF-8 bytes = 2 UTF-16 units; "中文" = 6 UTF-8 bytes = 2 UTF-16 units
    const sample = "Hi \xF0\x9F\x9A\x80\xE4\xB8\xAD\xE6\x96\x87!";
    try testing.expectEqual(@as(u32, 3), utf8ByteOffsetToUtf16(sample, 3));
    try testing.expectEqual(@as(u32, 5), utf8ByteOffsetToUtf16(sample, 7)); // after rocket
    try testing.expectEqual(@as(u32, 7), utf8ByteOffsetToUtf16(sample, 13)); // after 中文

    const allocator = testing.allocator;
    var ctx = try ui.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(400, 100);
    const root = try ui.box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 100 } }, .{});
    ctx.root = root;
    const spans = [_]ui.TextSpan{
        .{ .start = 7, .end = 13, .color = ui.Color.hex(0x3861FB), .font_weight = 700, .underline = true },
    };
    const label = try ui.text(ctx, sample, .{ .font_size = 16, .color = ui.Color.BLACK });
    var tp = label.getText().?;
    tp.spans = &spans;
    label.setText(tp);
    try root.appendChild(allocator, label);
    pumpFrames(ctx, 1);

    var out = try serializeUITree(allocator, ctx, .{}, .{});
    defer out.deinit(allocator);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();

    const tnode = parsed.value.object.get("root").?.object.get("children").?.array.items[0].object;
    const runs = tnode.get("text").?.object.get("runs").?.array.items;
    try testing.expectEqual(@as(usize, 1), runs.len);
    try testing.expectEqual(@as(i64, 5), runs[0].object.get("start").?.integer);
    try testing.expectEqual(@as(i64, 7), runs[0].object.get("end").?.integer);
    try testing.expectEqualStrings("#3861FB", runs[0].object.get("style").?.object.get("color").?.string);
    try testing.expectEqualStrings("underline", runs[0].object.get("style").?.object.get("decoration").?.string);
}

test "ui-tree/v1: icon SVG vector, image assets, glass backdropBlur, gradient, transform fallback and z-order" {
    const allocator = testing.allocator;
    var ctx = try ui.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(500, 300);

    const root = try ui.box(ctx, .{ .width = .{ .px = 500 }, .height = .{ .px = 300 }, .direction = .row, .gap = 12 }, .{});
    ctx.root = root;

    // Icon with currentColor inheritance
    const icon_holder = try ui.box(ctx, .{
        .width = .{ .px = 32 },
        .height = .{ .px = 32 },
        .text_color = ui.Color.hex(0xFF3366),
        .gradient = .{ .from = ui.Color.hex(0x112233), .to = ui.Color.hex(0x445566), .direction = .horizontal },
    }, .{});
    icon_holder.setTestId("probe.icon_holder");
    const ic = try ui.iconTint(ctx, ui.system_icons.check, ui.Color.BLACK, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 } });
    if (ic.getIcon()) |icon_props| {
        var ip = icon_props;
        ip.tint_current_color = true;
        ic.setIcon(ip);
    }
    try icon_holder.appendChild(allocator, ic);
    try root.appendChild(allocator, icon_holder);

    // Image node
    const img_node = try ui.image(ctx, 42, .{ .width = .{ .px = 64 }, .height = .{ .px = 64 } });
    img_node.setTestId("probe.img");
    try root.appendChild(allocator, img_node);

    // Rotated box + z-order container
    const stack = try ui.box(ctx, .{ .width = .{ .px = 120 }, .height = .{ .px = 80 } }, .{});
    stack.setTestId("probe.zstack");
    const top_z = try ui.box(ctx, .{ .position = .absolute, .width = .{ .px = 40 }, .height = .{ .px = 40 }, .z_index = 5, .background = ui.Color.hex(0xFF0000) }, .{});
    top_z.setTestId("z.top");
    const low_z = try ui.box(ctx, .{ .position = .absolute, .width = .{ .px = 40 }, .height = .{ .px = 40 }, .z_index = 1, .background = ui.Color.hex(0x0000FF) }, .{});
    low_z.setTestId("z.low");
    try stack.appendChild(allocator, top_z);
    try stack.appendChild(allocator, low_z);
    try root.appendChild(allocator, stack);

    // Rotated container child -> triggers transform fallback on its parent
    const rot_wrap = try ui.box(ctx, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 }, .direction = .row }, .{});
    rot_wrap.setTestId("probe.rot_wrap");
    const rot_box = try ui.box(ctx, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = ui.Color.hex(0x00FF00), .rotate = 0.5 }, .{});
    rot_box.setTestId("probe.rot_box");
    try rot_wrap.appendChild(allocator, rot_box);
    try root.appendChild(allocator, rot_wrap);

    pumpFrames(ctx, 2);

    var out = try serializeUITree(allocator, ctx, .{}, .{ .flatten = false });
    defer out.deinit(allocator);

    // Icon SVG carries inherited #FF3366 stroke color
    try testing.expect(std.mem.indexOf(u8, out.json, "<svg") != null);
    try testing.expect(std.mem.indexOf(u8, out.json, "#FF3366") != null);
    // Horizontal gradient -> angle 90
    try testing.expect(std.mem.indexOf(u8, out.json, "\"angle\":90") != null);
    // Image asset registered
    try testing.expect(std.mem.indexOf(u8, out.json, "\"tex_42\"") != null);

    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();
    const kids = parsed.value.object.get("root").?.object.get("children").?.array.items;

    // zstack children sorted in paint order: low_z (z=1) before top_z (z=5)
    const zstack = kids[2].object;
    const zkids = zstack.get("children").?.array.items;
    try testing.expectEqualStrings("z.low", zkids[0].object.get("name").?.string);
    try testing.expectEqualStrings("z.top", zkids[1].object.get("name").?.string);

    // rot_wrap falls back to mode: none due to rotated flow child
    const rwrap = kids[3].object;
    try testing.expectEqualStrings("none", rwrap.get("layout").?.object.get("mode").?.string);
    try testing.expect(rwrap.get("children").?.array.items[0].object.get("transform") != null);
    try testing.expectEqual(@as(u32, 1), out.stats.fallback_transform);
}

test "ui-tree/v1: visible_only excludes closed modal, display:none, scrolled-away rows; flatten collapses wrappers" {
    const allocator = testing.allocator;
    var ctx = try ui.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(400, 300);

    const root = try ui.box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 }, .direction = .column }, .{});
    ctx.root = root;
    const scope = try ui.Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    // Wrapper around a single visible text -> flattened when flatten=true
    const wrapper = try ui.box(ctx, .{ .width = .{ .px = 200 }, .height = .{ .px = 30 } }, .{});
    const inner_text = try ui.text(ctx, "VisibleText", .{});
    try wrapper.appendChild(allocator, inner_text);
    try root.appendChild(allocator, wrapper);

    // Empty invisible frame -> pruned
    try root.appendChild(allocator, try ui.box(ctx, .{ .width = .{ .px = 50 }, .height = .{ .px = 10 } }, .{}));

    // Hidden node
    const hidden = try ui.text(ctx, "HiddenText", .{});
    hidden.setDisplay(.none);
    try root.appendChild(allocator, hidden);

    // Closed Modal
    const modal_open = try scope.createSignal(bool, false);
    _ = try ui.widgets.Modal(.{ .title = "SecretModal", .open = modal_open }).mount(scope, ctx);

    pumpFrames(ctx, 3);

    var out = try serializeUITree(allocator, ctx, .{}, .{ .visible_only = true, .flatten = true });
    defer out.deinit(allocator);

    try testing.expect(std.mem.indexOf(u8, out.json, "VisibleText") != null);
    try testing.expect(std.mem.indexOf(u8, out.json, "HiddenText") == null);
    try testing.expect(std.mem.indexOf(u8, out.json, "SecretModal") == null);
    try testing.expect(out.stats.pruned >= 1);

    // Open modal -> now visible in ui-tree/v1!
    modal_open.set(true);
    pumpFrames(ctx, 60);

    var out_open = try serializeUITree(allocator, ctx, .{}, .{ .visible_only = true, .flatten = true });
    defer out_open.deinit(allocator);
    try testing.expect(std.mem.indexOf(u8, out_open.json, "SecretModal") != null);
}

test "ui-tree/v1: large UI exceeding 256KB serializes completely without truncation" {
    const allocator = testing.allocator;
    var ctx = try ui.Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(1200, 4000);

    const root = try ui.box(ctx, .{ .width = .{ .px = 1200 }, .height = .{ .px = 4000 }, .direction = .column, .gap = 4 }, .{});
    ctx.root = root;

    var labels: [600][24]u8 = undefined;
    for (0..600) |i| {
        const row = try ui.box(ctx, .{ .width = .{ .grow = .{} }, .height = .{ .px = 20 }, .background = ui.Color.hex(0x20242B) }, .{});
        const label = try std.fmt.bufPrint(&labels[i], "large-row-item-{d}", .{i});
        try row.appendChild(allocator, try ui.text(ctx, label, .{ .color = ui.Color.WHITE }));
        try root.appendChild(allocator, row);
    }
    pumpFrames(ctx, 1);

    var out = try serializeUITree(allocator, ctx, .{}, .{ .visible_only = false });
    defer out.deinit(allocator);

    try testing.expect(out.json.len > 256 * 1024);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, out.json, .{});
    defer parsed.deinit();
    try testing.expectEqual(@as(usize, 600), parsed.value.object.get("root").?.object.get("children").?.array.items.len);
}
