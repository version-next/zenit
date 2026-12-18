//! Text motion fixture (Regressions): text that a transform animation moves or scales must move
//! as one picture of its settled raster. Four lanes, each started by its button:
//!
//!   magnify   own scale 1 -> 1.0625 (animateNode): a magnified capture surface; 17/16 keeps the
//!             rest raster scale on the 1/64 grid, so the settled frame is the texture texel for
//!             pixel and the model has no resampling of its own
//!   overshoot own scale 0.7 -> 1 on ease_out_back: passes above 1 before it settles
//!   slide     declarative translate-x transition on a group-opacity panel (a capture surface
//!             before, during and after the flight)
//!   direct    the same transition on a node that opens no surface at rest (drawn directly; the
//!             flight captures its text, animation_checks.promotesForTextMotion)
//!
//! Fractional font sizes and a fractional lead-in put every glyph and the rest origin off the
//! device grid. Lanes have no background, border or shadow of their own: the only ink in a lane
//! is its text. e2e/text-motion-surface.test.ts captures every frame on a locked clock and scores
//! what a static texture of the settled picture, resampled through a fitted scale + offset,
//! cannot explain.
const ui = @import("ui");
const v = ui.view;
const W = ui.widgets;

const slide_distance: f32 = 37.3;
const body_text = "Settled glyphs move as one picture 0123";

const Lane = enum { magnify, overshoot, slide, direct };

const Story = struct {
    cx: *ui.Cx,
    nodes: [4]?*ui.Node = .{ null, null, null, null },

    fn node(self: *Story, lane: Lane) ?*ui.Node {
        return self.nodes[@backingInt(lane)];
    }

    fn scaleTo(self: *Story, lane: Lane, from: f32, to: f32, duration: f32, comptime easing: anytype) void {
        const n = self.node(lane) orelse return;
        inline for (.{ .scale_x, .scale_y }) |prop| ui.animateNode(n, self.cx.allocator, .{
            .prop = prop,
            .from = from,
            .to = to,
            .duration = duration,
            .easing = easing,
            .restart = true,
        });
    }

    fn slide(self: *Story, lane: Lane) void {
        const n = self.node(lane) orelse return;
        n.setTranslateX(if (n.style.translate_x > slide_distance * 0.5) 0 else slide_distance);
    }

    fn runMagnify(self: *Story) void {
        self.scaleTo(.magnify, 1, 1.0625, 0.3, .ease_out_cubic);
    }
    fn runOvershoot(self: *Story) void {
        self.scaleTo(.overshoot, 0.7, 1, 0.4, .ease_out_back);
    }
    fn runSlide(self: *Story) void {
        self.slide(.slide);
    }
    fn runDirect(self: *Story) void {
        self.slide(.direct);
    }

    /// Back to the starting pose without animating (the e2e resets before each run).
    fn reset(self: *Story) void {
        if (self.node(.magnify)) |n| n.setScale(self.cx.allocator, 1, 1);
        if (self.node(.overshoot)) |n| n.setScale(self.cx.allocator, 1, 1);
    }
};

const Styles = struct {
    fn root(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .gap = 10, .padding = ui.Padding.all(16) };
    }
    fn buttons(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .direction = .row, .gap = 8 };
    }
    /// One lane: tall enough that a magnified or overshooting panel never reaches the next lane.
    fn lane(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .direction = .row, .height = .{ .px = 84 }, .align_items = .center };
    }
    /// Fractional lead-in: puts the panel's rest origin off the device grid.
    fn lead(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .width = .{ .px = 40.3 }, .height = .{ .px = 1 }, .flex_shrink = 0 };
    }
    fn panel(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .width = .{ .px = 300 }, .padding = ui.Padding.all(9.7), .gap = 4.3 };
    }
    /// Group opacity opens a capture surface; no fill, so only the text inks the lane.
    fn groupPanel(_: *const ui.theme.Values) ui.BoxStyle {
        return .{ .width = .{ .px = 300 }, .padding = ui.Padding.all(9.7), .gap = 4.3, .opacity = 0.85 };
    }
    fn heading(t: *const ui.theme.Values) ui.TextStyle {
        return .{ .font_size = 15.3, .font_weight = 600, .color = t.tokens.color.fg_primary };
    }
    fn body(t: *const ui.theme.Values) ui.TextStyle {
        return .{ .font_size = 13.7, .color = t.tokens.color.fg_primary };
    }
};

fn bind(comptime lane: Lane) fn (*Story, *ui.Node) void {
    return struct {
        fn f(state: *Story, n: *ui.Node) void {
            state.nodes[@backingInt(lane)] = n;
            if (lane == .slide or lane == .direct) n.applyTransition(state.cx.allocator, &comptime ui.recipe.transition("translate-x 400ms ease-out-cubic")) catch {};
        }
    }.f;
}

pub fn build(scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    const state = try scope.createState(Story, .{ .cx = cx });
    return v.render(scope, cx, v.col(.{ .style = Styles.root }, .{
        v.row(.{ .style = Styles.buttons }, .{
            v.box(.{ .test_id = "story.textmotion.magnify.run" }, .{W.Button(.{ .label = "Magnify", .variant = .secondary, .on_click = ui.on.call(state, Story.runMagnify) })}),
            v.box(.{ .test_id = "story.textmotion.overshoot.run" }, .{W.Button(.{ .label = "Overshoot", .variant = .secondary, .on_click = ui.on.call(state, Story.runOvershoot) })}),
            v.box(.{ .test_id = "story.textmotion.slide.run" }, .{W.Button(.{ .label = "Slide (group)", .variant = .secondary, .on_click = ui.on.call(state, Story.runSlide) })}),
            v.box(.{ .test_id = "story.textmotion.direct.run" }, .{W.Button(.{ .label = "Slide (direct)", .variant = .secondary, .on_click = ui.on.call(state, Story.runDirect) })}),
            v.box(.{ .test_id = "story.textmotion.reset" }, .{W.Button(.{ .label = "Reset", .variant = .secondary, .on_click = ui.on.call(state, Story.reset) })}),
        }),
        v.row(.{ .style = Styles.lane, .test_id = "story.textmotion.magnify.lane" }, .{
            v.box(.{ .style = Styles.lead }, {}),
            v.setup(v.col(.{ .style = Styles.panel }, .{
                v.text(.{ .style = Styles.heading }, "Magnify 1 to 1.0625"),
                v.text(.{ .style = Styles.body }, body_text),
            }), state, bind(.magnify)),
        }),
        v.row(.{ .style = Styles.lane, .test_id = "story.textmotion.overshoot.lane" }, .{
            v.box(.{ .style = Styles.lead }, {}),
            v.setup(v.col(.{ .style = Styles.panel }, .{
                v.text(.{ .style = Styles.heading }, "Overshoot 0.7 to 1"),
                v.text(.{ .style = Styles.body }, body_text),
            }), state, bind(.overshoot)),
        }),
        v.row(.{ .style = Styles.lane, .test_id = "story.textmotion.slide.lane" }, .{
            v.box(.{ .style = Styles.lead }, {}),
            v.setup(v.col(.{ .style = Styles.groupPanel }, .{
                v.text(.{ .style = Styles.heading }, "Slide, group opacity"),
                v.text(.{ .style = Styles.body }, body_text),
            }), state, bind(.slide)),
        }),
        v.row(.{ .style = Styles.lane, .test_id = "story.textmotion.direct.lane" }, .{
            v.box(.{ .style = Styles.lead }, {}),
            v.setup(v.col(.{ .style = Styles.panel }, .{
                v.text(.{ .style = Styles.heading }, "Slide, direct draw"),
                v.text(.{ .style = Styles.body }, body_text),
            }), state, bind(.direct)),
        }),
    }));
}
