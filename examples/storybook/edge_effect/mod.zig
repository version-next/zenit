//! Edge effect story (progressive blur + veil under a glass header): view in edge_effect.yix,
//! styles in styles.yss.
const ui = @import("ui");
const view = @import("_edge_effect.yix.zig");

pub fn build(scope: *ui.Scope, cx: *ui.Cx) anyerror!*ui.Node {
    return ui.view.render(scope, cx, view.EdgeEffectStory(.{}));
}
