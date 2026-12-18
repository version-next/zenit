// GENERATED FILE, do not edit: generated from edge_effect.yix; after editing the source run `zig build gen-yix` (yix-lsp regenerates it on save).
//! Edge effect story: content scrolls under a glass toolbar and the `W.EdgeEffect` band renders
//! it the way AppKit's title-bar scroll edge does on macOS 27 (NSScrollPocket ThinFilm, measured
//! by scripts/glass_native_model/native_toolbar_pocket.swift).
const ui = @import("ui");
const W = ui.widgets;
const S = @import("_styles.yss.zig");
const TB = W.glass_toolbar;

const tb_groups = [_]TB.ToolbarGroup{
    .{ .buttons = &[_]TB.ToolbarButton{.{ .icon = ui.icons.panel_left, .label = "Sidebar" }} },
    .flexible_space,
    .{ .buttons = &[_]TB.ToolbarButton{
        .{ .icon = ui.icons.square_pen, .label = "New" },
        .{ .icon = ui.icons.share, .label = "Share" },
    } },
};

const Line_ = struct { id: u8, text: []const u8 };
const lines: []const Line_ = &.{
    .{ .id = 0, .text = "The editor scrolls under the header; the band above blurs it progressively." },
    .{ .id = 1, .text = "Blur radius grows continuously toward the top edge, no stacked layers." },
    .{ .id = 2, .text = "A veil of the window background fades in over the same band." },
    .{ .id = 3, .text = "The lower edge of the band has no line: both profiles leave it flat." },
    .{ .id = 4, .text = "Sphinx of black quartz, judge my vow. 0123456789" },
    .{ .id = 5, .text = "Pack my box with five dozen liquor jugs. ABCDEFGHIJKLM" },
};

pub fn Line(args: anytype) ui.view.ComponentOf(__yix_Line) {
    return ui.view.component(__yix_Line, ui.reactive.props.coerce(LineProps, args));
}
pub const LineProps = struct {
    text: ui.Source([]const u8) = .{ .value = "" },
    pub const __yix_preview_setup = true;
    pub const __yix_preview_builder = Line;
    pub const __yix_preview_mount = __yix_Line;
};
fn __yix_Line(__yix_props: LineProps, scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    const text = __yix_props.text;
    try ui.view.previewCheckSetup(scope, true);
    const __yix_view = try ui.view.renderComponentView(scope, cx, .{ .text = text, }, struct { fn __yix_render(__yix_view_ctx: anytype, __yix_view_scope: *ui.Scope, __yix_view_cx: *ui.Cx, __yix_sink: ui.view.Sink) anyerror!*ui.Node {
    try ui.view.previewCheckSetup(__yix_view_scope, true);
    try ui.view.emit(__yix_view_scope, __yix_view_cx, __yix_sink, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 29, .col = 13, .path = "Line", .receiver = "text", .tokens = "text style = @static; text  @interpolation ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = "S . line ", .kind = .style, .literal = null }, }, .source = __yix_preview_source, .catalog = __YixStyleCatalog }, .{ .text = __yix_view_ctx.text, }, ui.view.text(.{ .style = S.line, }, ui.view.fmt(ui.view.yixFormat(@TypeOf(__yix_view_ctx.text), ""), .{ __yix_view_ctx.text, }))));
    const __yix_root = __yix_sink.root.?.* orelse return error.ViewEmptyRoot;
    __yix_root.component_name = "Line";
    return __yix_root;
    } }.__yix_render);
    return __yix_view;

}

pub fn ColorRow(args: anytype) ui.view.ComponentOf(__yix_ColorRow) {
    return ui.view.component(__yix_ColorRow, ui.reactive.props.coerce(ColorRowProps, args));
}
pub const ColorRowProps = struct {
    pub const __yix_preview_setup = true;
    pub const __yix_preview_builder = ColorRow;
    pub const __yix_preview_mount = __yix_ColorRow;
};
fn __yix_ColorRow(__yix_props: ColorRowProps, scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    _ = __yix_props;
    try ui.view.previewCheckSetup(scope, true);
    const __yix_view = try ui.view.renderComponentView(scope, cx, .{ }, struct { fn __yix_render(__yix_view_ctx: anytype, __yix_view_scope: *ui.Scope, __yix_view_cx: *ui.Cx, __yix_sink: ui.view.Sink) anyerror!*ui.Node {
    _ = __yix_view_ctx;
    try ui.view.previewCheckSetup(__yix_view_scope, true);
    try ui.view.emit(__yix_view_scope, __yix_view_cx, __yix_sink, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 34, .col = 9, .path = "ColorRow", .receiver = "row", .tokens = "row style = @static; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = "S . stripes ", .kind = .style, .literal = null }, }, .source = __yix_preview_source, .catalog = __YixStyleCatalog }, .{ }, ui.view.row(.{ .style = S.stripes, }, .{
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 35, .col = 13, .path = "ColorRow", .receiver = "box", .tokens = "box style = . { S . block , S . red } ; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = ". { S . block , S . red } ", .kind = .style, .literal = null }, } }, .{ }, ui.view.box(.{ .style = .{ S.block, S.red }, }, .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 35, .col = 46, .path = "ColorRow", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Red block", .attributes = &.{ .{ .name = "style", .tokens = "S . block_label ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.block_label, }, ui.view.fmt("Red block", .{ }))),
            })),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 36, .col = 13, .path = "ColorRow", .receiver = "box", .tokens = "box style = . { S . block , S . blue } ; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = ". { S . block , S . blue } ", .kind = .style, .literal = null }, } }, .{ }, ui.view.box(.{ .style = .{ S.block, S.blue }, }, .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 36, .col = 47, .path = "ColorRow", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Blue block", .attributes = &.{ .{ .name = "style", .tokens = "S . block_label ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.block_label, }, ui.view.fmt("Blue block", .{ }))),
            })),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 37, .col = 13, .path = "ColorRow", .receiver = "box", .tokens = "box style = . { S . block , S . green } ; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = ". { S . block , S . green } ", .kind = .style, .literal = null }, } }, .{ }, ui.view.box(.{ .style = .{ S.block, S.green }, }, .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 37, .col = 48, .path = "ColorRow", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Green block", .attributes = &.{ .{ .name = "style", .tokens = "S . block_label ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.block_label, }, ui.view.fmt("Green block", .{ }))),
            })),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 38, .col = 13, .path = "ColorRow", .receiver = "box", .tokens = "box style = . { S . block , S . amber } ; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = ". { S . block , S . amber } ", .kind = .style, .literal = null }, } }, .{ }, ui.view.box(.{ .style = .{ S.block, S.amber }, }, .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 38, .col = 48, .path = "ColorRow", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Amber block", .attributes = &.{ .{ .name = "style", .tokens = "S . block_label ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.block_label, }, ui.view.fmt("Amber block", .{ }))),
            })),
        })));
    const __yix_root = __yix_sink.root.?.* orelse return error.ViewEmptyRoot;
    __yix_root.component_name = "ColorRow";
    return __yix_root;
    } }.__yix_render);
    return __yix_view;

}

pub fn Page(args: anytype) ui.view.ComponentOf(__yix_Page) {
    return ui.view.component(__yix_Page, ui.reactive.props.coerce(PageProps, args));
}
pub const PageProps = struct {
    pub const __yix_preview_setup = true;
    pub const __yix_preview_builder = Page;
    pub const __yix_preview_mount = __yix_Page;
};
fn __yix_Page(__yix_props: PageProps, scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    _ = __yix_props;
    try ui.view.previewCheckSetup(scope, true);
    const __yix_view = try ui.view.renderComponentView(scope, cx, .{ }, struct { fn __yix_render(__yix_view_ctx: anytype, __yix_view_scope: *ui.Scope, __yix_view_cx: *ui.Cx, __yix_sink: ui.view.Sink) anyerror!*ui.Node {
    _ = __yix_view_ctx;
    try ui.view.previewCheckSetup(__yix_view_scope, true);
    try ui.view.emit(__yix_view_scope, __yix_view_cx, __yix_sink, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 45, .col = 9, .path = "Page", .receiver = "col", .tokens = "col style = @static; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = "S . page ", .kind = .style, .literal = null }, }, .source = __yix_preview_source, .catalog = __YixStyleCatalog }, .{ }, ui.view.col(.{ .style = S.page, }, .{
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 46, .col = 14, .path = "Page", .receiver = "control", .tokens = "for ( lines ) | line | < Line text = { line . text } / > " }, .{ }, __yix_e1: { const __yix_items_1 = lines; break :__yix_e1 ui.view.eachWith(.{ }, __yix_items_1, .id, struct { fn __yix_row(__yix_row_1: anytype, line: ui.Source(ui.view.yixItem(@TypeOf(__yix_items_1))), __yix_scope_1: *ui.Scope, __yix_cx_1: *ui.Cx) anyerror!*ui.Node { _ = __yix_row_1; return ui.view.render(__yix_scope_1, __yix_cx_1, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 46, .col = 33, .path = "Page/keyword_for:1", .receiver = "Line", .tokens = "< Line text = { line . text } / > ", .literal_text = null, .attributes = &.{ .{ .name = "text", .tokens = "line . text ", .kind = .property, .literal = null }, } }, .{ .line = line, }, __yix_builder_19: { try ui.view.previewCheckBuilder(__yix_scope_1, Line); break :__yix_builder_19 Line(.{ .text = __yix_d1: {
        const __yix_T = if (ui.view.attrType(Line, "text")) |__yix_A| __yix_A else @TypeOf(line.peek().text);
        break :__yix_d1 try __yix_scope_1.derive(__yix_T, .{ .line = line, }, struct { fn __yix_compute(__yix_ctx: anytype) __yix_T {
            return __yix_ctx.line.get().text;
        } }.__yix_compute);
    }, }); })); } }.__yix_row); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 47, .col = 13, .path = "Page", .receiver = "ColorRow", .tokens = "< ColorRow / > ", .literal_text = null, .attributes = &.{ } }, .{ }, __yix_builder_2050: { try ui.view.previewCheckBuilder(__yix_view_scope, ColorRow); break :__yix_builder_2050 ColorRow(.{ }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 48, .col = 14, .path = "Page", .receiver = "control", .tokens = "for ( lines ) | line | < Line text = { line . text } / > " }, .{ }, __yix_e2: { const __yix_items_2 = lines; break :__yix_e2 ui.view.eachWith(.{ }, __yix_items_2, .id, struct { fn __yix_row(__yix_row_1: anytype, line: ui.Source(ui.view.yixItem(@TypeOf(__yix_items_2))), __yix_scope_1: *ui.Scope, __yix_cx_1: *ui.Cx) anyerror!*ui.Node { _ = __yix_row_1; return ui.view.render(__yix_scope_1, __yix_cx_1, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 48, .col = 33, .path = "Page/keyword_for:2", .receiver = "Line", .tokens = "< Line text = { line . text } / > ", .literal_text = null, .attributes = &.{ .{ .name = "text", .tokens = "line . text ", .kind = .property, .literal = null }, } }, .{ .line = line, }, __yix_builder_19: { try ui.view.previewCheckBuilder(__yix_scope_1, Line); break :__yix_builder_19 Line(.{ .text = __yix_d1: {
        const __yix_T = if (ui.view.attrType(Line, "text")) |__yix_A| __yix_A else @TypeOf(line.peek().text);
        break :__yix_d1 try __yix_scope_1.derive(__yix_T, .{ .line = line, }, struct { fn __yix_compute(__yix_ctx: anytype) __yix_T {
            return __yix_ctx.line.get().text;
        } }.__yix_compute);
    }, }); })); } }.__yix_row); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 49, .col = 13, .path = "Page", .receiver = "ColorRow", .tokens = "< ColorRow / > ", .literal_text = null, .attributes = &.{ } }, .{ }, __yix_builder_2134: { try ui.view.previewCheckBuilder(__yix_view_scope, ColorRow); break :__yix_builder_2134 ColorRow(.{ }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 50, .col = 14, .path = "Page", .receiver = "control", .tokens = "for ( lines ) | line | < Line text = { line . text } / > " }, .{ }, __yix_e3: { const __yix_items_3 = lines; break :__yix_e3 ui.view.eachWith(.{ }, __yix_items_3, .id, struct { fn __yix_row(__yix_row_1: anytype, line: ui.Source(ui.view.yixItem(@TypeOf(__yix_items_3))), __yix_scope_1: *ui.Scope, __yix_cx_1: *ui.Cx) anyerror!*ui.Node { _ = __yix_row_1; return ui.view.render(__yix_scope_1, __yix_cx_1, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 50, .col = 33, .path = "Page/keyword_for:3", .receiver = "Line", .tokens = "< Line text = { line . text } / > ", .literal_text = null, .attributes = &.{ .{ .name = "text", .tokens = "line . text ", .kind = .property, .literal = null }, } }, .{ .line = line, }, __yix_builder_19: { try ui.view.previewCheckBuilder(__yix_scope_1, Line); break :__yix_builder_19 Line(.{ .text = __yix_d1: {
        const __yix_T = if (ui.view.attrType(Line, "text")) |__yix_A| __yix_A else @TypeOf(line.peek().text);
        break :__yix_d1 try __yix_scope_1.derive(__yix_T, .{ .line = line, }, struct { fn __yix_compute(__yix_ctx: anytype) __yix_T {
            return __yix_ctx.line.get().text;
        } }.__yix_compute);
    }, }); })); } }.__yix_row); }),
        })));
    const __yix_root = __yix_sink.root.?.* orelse return error.ViewEmptyRoot;
    __yix_root.component_name = "Page";
    return __yix_root;
    } }.__yix_render);
    return __yix_view;

}

pub fn Stage(args: anytype) ui.view.ComponentOf(__yix_Stage) {
    return ui.view.component(__yix_Stage, ui.reactive.props.coerce(StageProps, args));
}
pub const StageProps = struct {
    id: ui.Source([]const u8) = .{ .value = "" },
    scroll: ui.Source(f32) = .{ .value = 96 },
    separator: ui.Source(bool) = .{ .value = true },
    pub const __yix_preview_setup = true;
    pub const __yix_preview_builder = Stage;
    pub const __yix_preview_mount = __yix_Stage;
};
fn __yix_Stage(__yix_props: StageProps, scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    const id = __yix_props.id;
    const scroll = __yix_props.scroll;
    const separator = __yix_props.separator;
    try ui.view.previewCheckSetup(scope, true);
    const __yix_view = try ui.view.renderComponentView(scope, cx, .{ .id = id, .scroll = scroll, .separator = separator, }, struct { fn __yix_render(__yix_view_ctx: anytype, __yix_view_scope: *ui.Scope, __yix_view_cx: *ui.Cx, __yix_sink: ui.view.Sink) anyerror!*ui.Node {
    try ui.view.previewCheckSetup(__yix_view_scope, true);
    try ui.view.emit(__yix_view_scope, __yix_view_cx, __yix_sink, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 57, .col = 9, .path = "Stage", .receiver = "box", .tokens = "box testId = id ; style = @static; ", .literal_text = null, .attributes = &.{ .{ .name = "test_id", .tokens = "id ", .kind = .property, .literal = null }, .{ .name = "style", .tokens = "S . stage ", .kind = .style, .literal = null }, }, .source = __yix_preview_source, .catalog = __YixStyleCatalog }, .{ .id = __yix_view_ctx.id, .scroll = __yix_view_ctx.scroll, .separator = __yix_view_ctx.separator, }, ui.view.box(.{ .test_id = __yix_view_ctx.id, .style = S.stage, }, .{
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 58, .col = 13, .path = "Stage", .receiver = "W.ScrollArea", .tokens = "< W . ScrollArea width = { 560 } height = { 260 } direction = { . vertical } scrollY = { scroll } padding = { . { . top = 52 } } > < Page / > < / W . ScrollArea > ", .literal_text = null, .attributes = &.{ .{ .name = "width", .tokens = "560 ", .kind = .property, .literal = .{ .number = 560 } }, .{ .name = "height", .tokens = "260 ", .kind = .property, .literal = .{ .number = 260 } }, .{ .name = "direction", .tokens = ". vertical ", .kind = .property, .literal = .{ .enum_name = "vertical" } }, .{ .name = "scroll_y", .tokens = "scroll ", .kind = .property, .literal = null }, .{ .name = "padding", .tokens = ". { . top = 52 } ", .kind = .property, .literal = null }, } }, .{ .scroll = __yix_view_ctx.scroll, }, __yix_builder_2381: { try ui.view.previewCheckBuilder(__yix_view_scope, W.ScrollArea); break :__yix_builder_2381 ui.view.with(W.ScrollArea(.{ .width = 560, .height = 260, .direction = .vertical, .scroll_y = __yix_view_ctx.scroll, .padding = .{ .top = 52 }, }), .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 59, .col = 17, .path = "Stage", .receiver = "Page", .tokens = "< Page / > ", .literal_text = null, .attributes = &.{ } }, .{ }, __yix_builder_2501: { try ui.view.previewCheckBuilder(__yix_view_scope, Page); break :__yix_builder_2501 Page(.{ }); }),
            }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 61, .col = 13, .path = "Stage", .receiver = "W.EdgeEffect", .tokens = "< W . EdgeEffect height = { 52 } separator = { separator } / > ", .literal_text = null, .attributes = &.{ .{ .name = "height", .tokens = "52 ", .kind = .property, .literal = .{ .number = 52 } }, .{ .name = "separator", .tokens = "separator ", .kind = .property, .literal = null }, } }, .{ .separator = __yix_view_ctx.separator, }, __yix_builder_2550: { try ui.view.previewCheckBuilder(__yix_view_scope, W.EdgeEffect); break :__yix_builder_2550 W.EdgeEffect(.{ .height = 52, .separator = __yix_view_ctx.separator, }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 62, .col = 13, .path = "Stage", .receiver = "row", .tokens = "row style = @static; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = "S . topbar ", .kind = .style, .literal = null }, } }, .{ }, ui.view.row(.{ .style = S.topbar, }, .{
                ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 63, .col = 17, .path = "Stage", .receiver = "W.GlassToolbar", .tokens = "< W . GlassToolbar groups = { & tb_groups } / > ", .literal_text = null, .attributes = &.{ .{ .name = "groups", .tokens = "& tb_groups ", .kind = .property, .literal = null }, } }, .{ }, __yix_builder_2652: { try ui.view.previewCheckBuilder(__yix_view_scope, W.GlassToolbar); break :__yix_builder_2652 W.GlassToolbar(.{ .groups = &tb_groups, }); }),
            })),
        })));
    const __yix_root = __yix_sink.root.?.* orelse return error.ViewEmptyRoot;
    __yix_root.component_name = "Stage";
    return __yix_root;
    } }.__yix_render);
    return __yix_view;

}

pub fn EdgeEffectStory(args: anytype) ui.view.ComponentOf(__yix_EdgeEffectStory) {
    return ui.view.component(__yix_EdgeEffectStory, ui.reactive.props.coerce(EdgeEffectStoryProps, args));
}
pub const EdgeEffectStoryProps = struct {
    pub const __yix_preview_setup = true;
    pub const __yix_preview_builder = EdgeEffectStory;
    pub const __yix_preview_mount = __yix_EdgeEffectStory;
};
fn __yix_EdgeEffectStory(__yix_props: EdgeEffectStoryProps, scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    _ = __yix_props;
    try ui.view.previewCheckSetup(scope, true);
    const __yix_view = try ui.view.renderComponentView(scope, cx, .{ }, struct { fn __yix_render(__yix_view_ctx: anytype, __yix_view_scope: *ui.Scope, __yix_view_cx: *ui.Cx, __yix_sink: ui.view.Sink) anyerror!*ui.Node {
    _ = __yix_view_ctx;
    try ui.view.previewCheckSetup(__yix_view_scope, false);
    try ui.view.emit(__yix_view_scope, __yix_view_cx, __yix_sink, ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 71, .col = 9, .path = "EdgeEffectStory", .receiver = "col", .tokens = "col style = @static; ", .literal_text = null, .attributes = &.{ .{ .name = "style", .tokens = "S . root ", .kind = .style, .literal = null }, }, .source = __yix_preview_source, .catalog = __YixStyleCatalog }, .{ }, ui.view.col(.{ .style = S.root, }, .{
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 72, .col = 13, .path = "EdgeEffectStory", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Edge effect", .attributes = &.{ .{ .name = "style", .tokens = "S . heading ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.heading, }, ui.view.fmt("Edge effect", .{ }))),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 73, .col = 13, .path = "EdgeEffectStory", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "W.EdgeEffect under a glass toolbar: AppKit's title-bar scroll edge (macOS 27 NSScrollPocket ThinFilm): light blur toward the edge, lighten / darken fill, saturation 1.25, the background replayed over a 52 pt band, 0.5 pt separator.", .attributes = &.{ .{ .name = "style", .tokens = "S . lede ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.lede, }, ui.view.fmt("W.EdgeEffect under a glass toolbar: AppKit's title-bar scroll edge (macOS 27 NSScrollPocket ThinFilm): light blur toward the edge, lighten / darken fill, saturation 1.25, the background replayed over a 52 pt band, 0.5 pt separator.", .{ }))),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 74, .col = 13, .path = "EdgeEffectStory", .receiver = "Stage", .tokens = "< Stage id = \"story.edgeeffect.text\" / > ", .literal_text = null, .attributes = &.{ .{ .name = "id", .tokens = "\"story.edgeeffect.text\" ", .kind = .property, .literal = .{ .text = "story.edgeeffect.text" } }, } }, .{ }, __yix_builder_3148: { try ui.view.previewCheckBuilder(__yix_view_scope, Stage); break :__yix_builder_3148 Stage(.{ .id = "story.edgeeffect.text", }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 75, .col = 13, .path = "EdgeEffectStory", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Colour blocks under the band", .attributes = &.{ .{ .name = "style", .tokens = "S . caption ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.caption, }, ui.view.fmt("Colour blocks under the band", .{ }))),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 76, .col = 13, .path = "EdgeEffectStory", .receiver = "Stage", .tokens = "< Stage id = \"story.edgeeffect.blocks\" scroll = { 250 } / > ", .literal_text = null, .attributes = &.{ .{ .name = "id", .tokens = "\"story.edgeeffect.blocks\" ", .kind = .property, .literal = .{ .text = "story.edgeeffect.blocks" } }, .{ .name = "scroll", .tokens = "250 ", .kind = .property, .literal = .{ .number = 250 } }, } }, .{ }, __yix_builder_3269: { try ui.view.previewCheckBuilder(__yix_view_scope, Stage); break :__yix_builder_3269 Stage(.{ .id = "story.edgeeffect.blocks", .scroll = 250, }); }),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 77, .col = 13, .path = "EdgeEffectStory", .receiver = "text", .tokens = "text style = @static; ", .literal_text = "Without the separator (separator = false)", .attributes = &.{ .{ .name = "style", .tokens = "S . caption ", .kind = .style, .literal = null }, } }, .{ }, ui.view.text(.{ .style = S.caption, }, ui.view.fmt("Without the separator (separator = false)", .{ }))),
            ui.view.templateSite(.{ .module = "examples/storybook/edge_effect/edge_effect.yix", .line = 78, .col = 13, .path = "EdgeEffectStory", .receiver = "Stage", .tokens = "< Stage id = \"story.edgeeffect.noseparator\" separator = { false } / > ", .literal_text = null, .attributes = &.{ .{ .name = "id", .tokens = "\"story.edgeeffect.noseparator\" ", .kind = .property, .literal = .{ .text = "story.edgeeffect.noseparator" } }, .{ .name = "separator", .tokens = "false ", .kind = .property, .literal = .{ .boolean = false } }, } }, .{ }, __yix_builder_3418: { try ui.view.previewCheckBuilder(__yix_view_scope, Stage); break :__yix_builder_3418 Stage(.{ .id = "story.edgeeffect.noseparator", .separator = false, }); }),
        })));
    const __yix_root = __yix_sink.root.?.* orelse return error.ViewEmptyRoot;
    __yix_root.component_name = "EdgeEffectStory";
    return __yix_root;
    } }.__yix_render);
    return __yix_view;

}

const __yix_preview_source: ?[]const u8 = if (ui.view.template.preview_enabled) "\x2f\x2f\x21\x20\x45\x64\x67\x65\x20\x65\x66\x66\x65\x63\x74\x20\x73\x74\x6f\x72\x79\x3a\x20\x63\x6f\x6e\x74\x65\x6e\x74\x20\x73\x63\x72\x6f\x6c\x6c\x73\x20\x75\x6e\x64\x65\x72\x20\x61\x20\x67\x6c\x61\x73\x73\x20\x74\x6f\x6f\x6c\x62\x61\x72\x20\x61\x6e\x64\x20\x74\x68\x65\x20\x60\x57\x2e\x45\x64\x67\x65\x45\x66\x66\x65\x63\x74\x60\x20\x62\x61\x6e\x64\x20\x72\x65\x6e\x64\x65\x72\x73\x0a\x2f\x2f\x21\x20\x69\x74\x20\x74\x68\x65\x20\x77\x61\x79\x20\x41\x70\x70\x4b\x69\x74\x27\x73\x20\x74\x69\x74\x6c\x65\x2d\x62\x61\x72\x20\x73\x63\x72\x6f\x6c\x6c\x20\x65\x64\x67\x65\x20\x64\x6f\x65\x73\x20\x6f\x6e\x20\x6d\x61\x63\x4f\x53\x20\x32\x37\x20\x28\x4e\x53\x53\x63\x72\x6f\x6c\x6c\x50\x6f\x63\x6b\x65\x74\x20\x54\x68\x69\x6e\x46\x69\x6c\x6d\x2c\x20\x6d\x65\x61\x73\x75\x72\x65\x64\x0a\x2f\x2f\x21\x20\x62\x79\x20\x73\x63\x72\x69\x70\x74\x73\x2f\x67\x6c\x61\x73\x73\x5f\x6e\x61\x74\x69\x76\x65\x5f\x6d\x6f\x64\x65\x6c\x2f\x6e\x61\x74\x69\x76\x65\x5f\x74\x6f\x6f\x6c\x62\x61\x72\x5f\x70\x6f\x63\x6b\x65\x74\x2e\x73\x77\x69\x66\x74\x29\x2e\x0a\x63\x6f\x6e\x73\x74\x20\x75\x69\x20\x3d\x20\x40\x69\x6d\x70\x6f\x72\x74\x28\x22\x75\x69\x22\x29\x3b\x0a\x63\x6f\x6e\x73\x74\x20\x57\x20\x3d\x20\x75\x69\x2e\x77\x69\x64\x67\x65\x74\x73\x3b\x0a\x63\x6f\x6e\x73\x74\x20\x53\x20\x3d\x20\x40\x69\x6d\x70\x6f\x72\x74\x28\x22\x73\x74\x79\x6c\x65\x73\x2e\x79\x73\x73\x22\x29\x3b\x0a\x63\x6f\x6e\x73\x74\x20\x54\x42\x20\x3d\x20\x57\x2e\x67\x6c\x61\x73\x73\x5f\x74\x6f\x6f\x6c\x62\x61\x72\x3b\x0a\x0a\x63\x6f\x6e\x73\x74\x20\x74\x62\x5f\x67\x72\x6f\x75\x70\x73\x20\x3d\x20\x5b\x5f\x5d\x54\x42\x2e\x54\x6f\x6f\x6c\x62\x61\x72\x47\x72\x6f\x75\x70\x7b\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x62\x75\x74\x74\x6f\x6e\x73\x20\x3d\x20\x26\x5b\x5f\x5d\x54\x42\x2e\x54\x6f\x6f\x6c\x62\x61\x72\x42\x75\x74\x74\x6f\x6e\x7b\x2e\x7b\x20\x2e\x69\x63\x6f\x6e\x20\x3d\x20\x75\x69\x2e\x69\x63\x6f\x6e\x73\x2e\x70\x61\x6e\x65\x6c\x5f\x6c\x65\x66\x74\x2c\x20\x2e\x6c\x61\x62\x65\x6c\x20\x3d\x20\x22\x53\x69\x64\x65\x62\x61\x72\x22\x20\x7d\x7d\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x66\x6c\x65\x78\x69\x62\x6c\x65\x5f\x73\x70\x61\x63\x65\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x62\x75\x74\x74\x6f\x6e\x73\x20\x3d\x20\x26\x5b\x5f\x5d\x54\x42\x2e\x54\x6f\x6f\x6c\x62\x61\x72\x42\x75\x74\x74\x6f\x6e\x7b\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x63\x6f\x6e\x20\x3d\x20\x75\x69\x2e\x69\x63\x6f\x6e\x73\x2e\x73\x71\x75\x61\x72\x65\x5f\x70\x65\x6e\x2c\x20\x2e\x6c\x61\x62\x65\x6c\x20\x3d\x20\x22\x4e\x65\x77\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x63\x6f\x6e\x20\x3d\x20\x75\x69\x2e\x69\x63\x6f\x6e\x73\x2e\x73\x68\x61\x72\x65\x2c\x20\x2e\x6c\x61\x62\x65\x6c\x20\x3d\x20\x22\x53\x68\x61\x72\x65\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x7d\x20\x7d\x2c\x0a\x7d\x3b\x0a\x0a\x63\x6f\x6e\x73\x74\x20\x4c\x69\x6e\x65\x5f\x20\x3d\x20\x73\x74\x72\x75\x63\x74\x20\x7b\x20\x69\x64\x3a\x20\x75\x38\x2c\x20\x74\x65\x78\x74\x3a\x20\x5b\x5d\x63\x6f\x6e\x73\x74\x20\x75\x38\x20\x7d\x3b\x0a\x63\x6f\x6e\x73\x74\x20\x6c\x69\x6e\x65\x73\x3a\x20\x5b\x5d\x63\x6f\x6e\x73\x74\x20\x4c\x69\x6e\x65\x5f\x20\x3d\x20\x26\x2e\x7b\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x30\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x54\x68\x65\x20\x65\x64\x69\x74\x6f\x72\x20\x73\x63\x72\x6f\x6c\x6c\x73\x20\x75\x6e\x64\x65\x72\x20\x74\x68\x65\x20\x68\x65\x61\x64\x65\x72\x3b\x20\x74\x68\x65\x20\x62\x61\x6e\x64\x20\x61\x62\x6f\x76\x65\x20\x62\x6c\x75\x72\x73\x20\x69\x74\x20\x70\x72\x6f\x67\x72\x65\x73\x73\x69\x76\x65\x6c\x79\x2e\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x31\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x42\x6c\x75\x72\x20\x72\x61\x64\x69\x75\x73\x20\x67\x72\x6f\x77\x73\x20\x63\x6f\x6e\x74\x69\x6e\x75\x6f\x75\x73\x6c\x79\x20\x74\x6f\x77\x61\x72\x64\x20\x74\x68\x65\x20\x74\x6f\x70\x20\x65\x64\x67\x65\x2c\x20\x6e\x6f\x20\x73\x74\x61\x63\x6b\x65\x64\x20\x6c\x61\x79\x65\x72\x73\x2e\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x32\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x41\x20\x76\x65\x69\x6c\x20\x6f\x66\x20\x74\x68\x65\x20\x77\x69\x6e\x64\x6f\x77\x20\x62\x61\x63\x6b\x67\x72\x6f\x75\x6e\x64\x20\x66\x61\x64\x65\x73\x20\x69\x6e\x20\x6f\x76\x65\x72\x20\x74\x68\x65\x20\x73\x61\x6d\x65\x20\x62\x61\x6e\x64\x2e\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x33\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x54\x68\x65\x20\x6c\x6f\x77\x65\x72\x20\x65\x64\x67\x65\x20\x6f\x66\x20\x74\x68\x65\x20\x62\x61\x6e\x64\x20\x68\x61\x73\x20\x6e\x6f\x20\x6c\x69\x6e\x65\x3a\x20\x62\x6f\x74\x68\x20\x70\x72\x6f\x66\x69\x6c\x65\x73\x20\x6c\x65\x61\x76\x65\x20\x69\x74\x20\x66\x6c\x61\x74\x2e\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x34\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x53\x70\x68\x69\x6e\x78\x20\x6f\x66\x20\x62\x6c\x61\x63\x6b\x20\x71\x75\x61\x72\x74\x7a\x2c\x20\x6a\x75\x64\x67\x65\x20\x6d\x79\x20\x76\x6f\x77\x2e\x20\x30\x31\x32\x33\x34\x35\x36\x37\x38\x39\x22\x20\x7d\x2c\x0a\x20\x20\x20\x20\x2e\x7b\x20\x2e\x69\x64\x20\x3d\x20\x35\x2c\x20\x2e\x74\x65\x78\x74\x20\x3d\x20\x22\x50\x61\x63\x6b\x20\x6d\x79\x20\x62\x6f\x78\x20\x77\x69\x74\x68\x20\x66\x69\x76\x65\x20\x64\x6f\x7a\x65\x6e\x20\x6c\x69\x71\x75\x6f\x72\x20\x6a\x75\x67\x73\x2e\x20\x41\x42\x43\x44\x45\x46\x47\x48\x49\x4a\x4b\x4c\x4d\x22\x20\x7d\x2c\x0a\x7d\x3b\x0a\x0a\x70\x75\x62\x20\x66\x6e\x20\x4c\x69\x6e\x65\x28\x74\x65\x78\x74\x3a\x20\x5b\x5d\x63\x6f\x6e\x73\x74\x20\x75\x38\x20\x3d\x20\x22\x22\x29\x20\x56\x69\x65\x77\x20\x7b\x0a\x20\x20\x20\x20\x72\x65\x74\x75\x72\x6e\x20\x28\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x6c\x69\x6e\x65\x7d\x3e\x7b\x74\x65\x78\x74\x7d\x3c\x2f\x74\x65\x78\x74\x3e\x29\x3b\x0a\x7d\x0a\x0a\x70\x75\x62\x20\x66\x6e\x20\x43\x6f\x6c\x6f\x72\x52\x6f\x77\x28\x29\x20\x56\x69\x65\x77\x20\x7b\x0a\x20\x20\x20\x20\x72\x65\x74\x75\x72\x6e\x20\x28\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x72\x6f\x77\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x73\x74\x72\x69\x70\x65\x73\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x62\x6f\x78\x20\x73\x74\x79\x6c\x65\x3d\x7b\x2e\x7b\x20\x53\x2e\x62\x6c\x6f\x63\x6b\x2c\x20\x53\x2e\x72\x65\x64\x20\x7d\x7d\x3e\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x62\x6c\x6f\x63\x6b\x5f\x6c\x61\x62\x65\x6c\x7d\x3e\x52\x65\x64\x20\x62\x6c\x6f\x63\x6b\x3c\x2f\x74\x65\x78\x74\x3e\x3c\x2f\x62\x6f\x78\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x62\x6f\x78\x20\x73\x74\x79\x6c\x65\x3d\x7b\x2e\x7b\x20\x53\x2e\x62\x6c\x6f\x63\x6b\x2c\x20\x53\x2e\x62\x6c\x75\x65\x20\x7d\x7d\x3e\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x62\x6c\x6f\x63\x6b\x5f\x6c\x61\x62\x65\x6c\x7d\x3e\x42\x6c\x75\x65\x20\x62\x6c\x6f\x63\x6b\x3c\x2f\x74\x65\x78\x74\x3e\x3c\x2f\x62\x6f\x78\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x62\x6f\x78\x20\x73\x74\x79\x6c\x65\x3d\x7b\x2e\x7b\x20\x53\x2e\x62\x6c\x6f\x63\x6b\x2c\x20\x53\x2e\x67\x72\x65\x65\x6e\x20\x7d\x7d\x3e\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x62\x6c\x6f\x63\x6b\x5f\x6c\x61\x62\x65\x6c\x7d\x3e\x47\x72\x65\x65\x6e\x20\x62\x6c\x6f\x63\x6b\x3c\x2f\x74\x65\x78\x74\x3e\x3c\x2f\x62\x6f\x78\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x62\x6f\x78\x20\x73\x74\x79\x6c\x65\x3d\x7b\x2e\x7b\x20\x53\x2e\x62\x6c\x6f\x63\x6b\x2c\x20\x53\x2e\x61\x6d\x62\x65\x72\x20\x7d\x7d\x3e\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x62\x6c\x6f\x63\x6b\x5f\x6c\x61\x62\x65\x6c\x7d\x3e\x41\x6d\x62\x65\x72\x20\x62\x6c\x6f\x63\x6b\x3c\x2f\x74\x65\x78\x74\x3e\x3c\x2f\x62\x6f\x78\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x72\x6f\x77\x3e\x0a\x20\x20\x20\x20\x29\x3b\x0a\x7d\x0a\x0a\x70\x75\x62\x20\x66\x6e\x20\x50\x61\x67\x65\x28\x29\x20\x56\x69\x65\x77\x20\x7b\x0a\x20\x20\x20\x20\x72\x65\x74\x75\x72\x6e\x20\x28\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x63\x6f\x6c\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x70\x61\x67\x65\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x7b\x66\x6f\x72\x20\x28\x6c\x69\x6e\x65\x73\x29\x20\x7c\x6c\x69\x6e\x65\x7c\x20\x3c\x4c\x69\x6e\x65\x20\x74\x65\x78\x74\x3d\x7b\x6c\x69\x6e\x65\x2e\x74\x65\x78\x74\x7d\x20\x2f\x3e\x7d\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x43\x6f\x6c\x6f\x72\x52\x6f\x77\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x7b\x66\x6f\x72\x20\x28\x6c\x69\x6e\x65\x73\x29\x20\x7c\x6c\x69\x6e\x65\x7c\x20\x3c\x4c\x69\x6e\x65\x20\x74\x65\x78\x74\x3d\x7b\x6c\x69\x6e\x65\x2e\x74\x65\x78\x74\x7d\x20\x2f\x3e\x7d\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x43\x6f\x6c\x6f\x72\x52\x6f\x77\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x7b\x66\x6f\x72\x20\x28\x6c\x69\x6e\x65\x73\x29\x20\x7c\x6c\x69\x6e\x65\x7c\x20\x3c\x4c\x69\x6e\x65\x20\x74\x65\x78\x74\x3d\x7b\x6c\x69\x6e\x65\x2e\x74\x65\x78\x74\x7d\x20\x2f\x3e\x7d\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x63\x6f\x6c\x3e\x0a\x20\x20\x20\x20\x29\x3b\x0a\x7d\x0a\x0a\x70\x75\x62\x20\x66\x6e\x20\x53\x74\x61\x67\x65\x28\x69\x64\x3a\x20\x5b\x5d\x63\x6f\x6e\x73\x74\x20\x75\x38\x20\x3d\x20\x22\x22\x2c\x20\x73\x63\x72\x6f\x6c\x6c\x3a\x20\x66\x33\x32\x20\x3d\x20\x39\x36\x2c\x20\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x3a\x20\x62\x6f\x6f\x6c\x20\x3d\x20\x74\x72\x75\x65\x29\x20\x56\x69\x65\x77\x20\x7b\x0a\x20\x20\x20\x20\x72\x65\x74\x75\x72\x6e\x20\x28\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x62\x6f\x78\x20\x74\x65\x73\x74\x49\x64\x3d\x7b\x69\x64\x7d\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x73\x74\x61\x67\x65\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x57\x2e\x53\x63\x72\x6f\x6c\x6c\x41\x72\x65\x61\x20\x77\x69\x64\x74\x68\x3d\x7b\x35\x36\x30\x7d\x20\x68\x65\x69\x67\x68\x74\x3d\x7b\x32\x36\x30\x7d\x20\x64\x69\x72\x65\x63\x74\x69\x6f\x6e\x3d\x7b\x2e\x76\x65\x72\x74\x69\x63\x61\x6c\x7d\x20\x73\x63\x72\x6f\x6c\x6c\x59\x3d\x7b\x73\x63\x72\x6f\x6c\x6c\x7d\x20\x70\x61\x64\x64\x69\x6e\x67\x3d\x7b\x2e\x7b\x20\x2e\x74\x6f\x70\x20\x3d\x20\x35\x32\x20\x7d\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x50\x61\x67\x65\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x57\x2e\x53\x63\x72\x6f\x6c\x6c\x41\x72\x65\x61\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x57\x2e\x45\x64\x67\x65\x45\x66\x66\x65\x63\x74\x20\x68\x65\x69\x67\x68\x74\x3d\x7b\x35\x32\x7d\x20\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x3d\x7b\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x7d\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x72\x6f\x77\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x74\x6f\x70\x62\x61\x72\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x57\x2e\x47\x6c\x61\x73\x73\x54\x6f\x6f\x6c\x62\x61\x72\x20\x67\x72\x6f\x75\x70\x73\x3d\x7b\x26\x74\x62\x5f\x67\x72\x6f\x75\x70\x73\x7d\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x72\x6f\x77\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x62\x6f\x78\x3e\x0a\x20\x20\x20\x20\x29\x3b\x0a\x7d\x0a\x0a\x70\x75\x62\x20\x66\x6e\x20\x45\x64\x67\x65\x45\x66\x66\x65\x63\x74\x53\x74\x6f\x72\x79\x28\x29\x20\x56\x69\x65\x77\x20\x7b\x0a\x20\x20\x20\x20\x72\x65\x74\x75\x72\x6e\x20\x28\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x63\x6f\x6c\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x72\x6f\x6f\x74\x7d\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x68\x65\x61\x64\x69\x6e\x67\x7d\x3e\x45\x64\x67\x65\x20\x65\x66\x66\x65\x63\x74\x3c\x2f\x74\x65\x78\x74\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x6c\x65\x64\x65\x7d\x3e\x57\x2e\x45\x64\x67\x65\x45\x66\x66\x65\x63\x74\x20\x75\x6e\x64\x65\x72\x20\x61\x20\x67\x6c\x61\x73\x73\x20\x74\x6f\x6f\x6c\x62\x61\x72\x3a\x20\x41\x70\x70\x4b\x69\x74\x27\x73\x20\x74\x69\x74\x6c\x65\x2d\x62\x61\x72\x20\x73\x63\x72\x6f\x6c\x6c\x20\x65\x64\x67\x65\x20\x28\x6d\x61\x63\x4f\x53\x20\x32\x37\x20\x4e\x53\x53\x63\x72\x6f\x6c\x6c\x50\x6f\x63\x6b\x65\x74\x20\x54\x68\x69\x6e\x46\x69\x6c\x6d\x29\x3a\x20\x6c\x69\x67\x68\x74\x20\x62\x6c\x75\x72\x20\x74\x6f\x77\x61\x72\x64\x20\x74\x68\x65\x20\x65\x64\x67\x65\x2c\x20\x6c\x69\x67\x68\x74\x65\x6e\x20\x2f\x20\x64\x61\x72\x6b\x65\x6e\x20\x66\x69\x6c\x6c\x2c\x20\x73\x61\x74\x75\x72\x61\x74\x69\x6f\x6e\x20\x31\x2e\x32\x35\x2c\x20\x74\x68\x65\x20\x62\x61\x63\x6b\x67\x72\x6f\x75\x6e\x64\x20\x72\x65\x70\x6c\x61\x79\x65\x64\x20\x6f\x76\x65\x72\x20\x61\x20\x35\x32\x20\x70\x74\x20\x62\x61\x6e\x64\x2c\x20\x30\x2e\x35\x20\x70\x74\x20\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x2e\x3c\x2f\x74\x65\x78\x74\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x53\x74\x61\x67\x65\x20\x69\x64\x3d\x22\x73\x74\x6f\x72\x79\x2e\x65\x64\x67\x65\x65\x66\x66\x65\x63\x74\x2e\x74\x65\x78\x74\x22\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x63\x61\x70\x74\x69\x6f\x6e\x7d\x3e\x43\x6f\x6c\x6f\x75\x72\x20\x62\x6c\x6f\x63\x6b\x73\x20\x75\x6e\x64\x65\x72\x20\x74\x68\x65\x20\x62\x61\x6e\x64\x3c\x2f\x74\x65\x78\x74\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x53\x74\x61\x67\x65\x20\x69\x64\x3d\x22\x73\x74\x6f\x72\x79\x2e\x65\x64\x67\x65\x65\x66\x66\x65\x63\x74\x2e\x62\x6c\x6f\x63\x6b\x73\x22\x20\x73\x63\x72\x6f\x6c\x6c\x3d\x7b\x32\x35\x30\x7d\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x74\x65\x78\x74\x20\x73\x74\x79\x6c\x65\x3d\x7b\x53\x2e\x63\x61\x70\x74\x69\x6f\x6e\x7d\x3e\x57\x69\x74\x68\x6f\x75\x74\x20\x74\x68\x65\x20\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x20\x28\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x20\x3d\x20\x66\x61\x6c\x73\x65\x29\x3c\x2f\x74\x65\x78\x74\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x53\x74\x61\x67\x65\x20\x69\x64\x3d\x22\x73\x74\x6f\x72\x79\x2e\x65\x64\x67\x65\x65\x66\x66\x65\x63\x74\x2e\x6e\x6f\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x22\x20\x73\x65\x70\x61\x72\x61\x74\x6f\x72\x3d\x7b\x66\x61\x6c\x73\x65\x7d\x20\x2f\x3e\x0a\x20\x20\x20\x20\x20\x20\x20\x20\x3c\x2f\x63\x6f\x6c\x3e\x0a\x20\x20\x20\x20\x29\x3b\x0a\x7d\x0a" else null;
const __YixStyleCatalog = if (ui.view.template.preview_enabled) ui.view.template.styleCatalog(.{ .@"S " = S, .@"TB " = TB, .@"tb_groups " = tb_groups, .@"lines " = lines, }) else void;

//# yix-map-data [[1342,1337],[2983,1431],[7890,1920],[14290,2235],[19381,2739]]

//# yix-map edge_effect.yix
