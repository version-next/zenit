/// Animation and transition state check utils
/// Check whether node has active composite / opacity / transform animation or transition
const types = @import("../types.zig");
const node_mod = @import("../node.zig");

const Node = node_mod.Node;

// ─────────────────────────────────────────────────────────────────────────────
// Transition property classification
// ─────────────────────────────────────────────────────────────────────────────

pub fn transitionPropIsComposite(prop: types.TransitionProp) bool {
    return switch (prop) {
        .opacity, .translate_x, .translate_y, .scale_x, .scale_y, .rotate => true,
        else => false,
    };
}

pub fn transitionPropIsOpacity(prop: types.TransitionProp) bool {
    return prop == .opacity;
}

pub fn transitionPropIsTransform(prop: types.TransitionProp) bool {
    return switch (prop) {
        .translate_x, .translate_y, .scale_x, .scale_y, .rotate => true,
        else => false,
    };
}

// ─────────────────────────────────────────────────────────────────────────────
// Active Transition checking
// ─────────────────────────────────────────────────────────────────────────────

pub fn hasActiveCompositeTransition(node: *Node) bool {
    const slots = node.frame_state.frame_local.runtime.transitions orelse return false;
    for (slots.slots[0..slots.count]) |slot| {
        if (slot.active and transitionPropIsComposite(slot.prop)) return true;
    }
    return false;
}

pub fn hasActiveOpacityTransition(node: *Node) bool {
    const slots = node.frame_state.frame_local.runtime.transitions orelse return false;
    for (slots.slots[0..slots.count]) |slot| {
        if (slot.active and transitionPropIsOpacity(slot.prop)) return true;
    }
    return false;
}

pub fn hasActiveTransformTransition(node: *Node) bool {
    const slots = node.frame_state.frame_local.runtime.transitions orelse return false;
    for (slots.slots[0..slots.count]) |slot| {
        if (slot.active and transitionPropIsTransform(slot.prop)) return true;
    }
    return false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Active NodeAnimation checking
// ─────────────────────────────────────────────────────────────────────────────

pub fn hasActiveOpacityNodeAnimation(node: *Node) bool {
    const anims = node.frame_state.frame_local.runtime.commands orelse return false;
    for (anims.entries[0..anims.count]) |entry| {
        if (entry.prop == .opacity) return true;
    }
    return false;
}

pub fn hasActiveTransformNodeAnimation(node: *Node) bool {
    const anims = node.frame_state.frame_local.runtime.commands orelse return false;
    for (anims.entries[0..anims.count]) |entry| {
        switch (entry.prop) {
            .translate_x, .translate_y, .scale_x, .scale_y, .rotate => return true,
            else => {},
        }
    }
    return false;
}

// ─────────────────────────────────────────────────────────────────────────────
// Combined checking (transition + node_animation + manual)
// ─────────────────────────────────────────────────────────────────────────────

pub fn hasActiveCompositeAnimation(node: *Node) bool {
    if (node.frame_state.frame_local.runtime.linger.composite > 0) return true;
    if (node.frame_state.state_bits.flags.manual_transform_animation_active or node.frame_state.state_bits.flags.manual_opacity_animation_active) return true;
    if (hasActiveCompositeTransition(node)) return true;
    const anims = node.frame_state.frame_local.runtime.commands orelse return false;
    for (anims.entries[0..anims.count]) |entry| {
        switch (entry.prop) {
            .opacity, .translate_x, .translate_y, .scale_x, .scale_y, .rotate => return true,
            else => {},
        }
    }
    return false;
}

pub fn hasActiveOpacityAnimation(node: *Node) bool {
    if (node.frame_state.frame_local.runtime.linger.opacity > 0) return true;
    return node.frame_state.state_bits.flags.manual_opacity_animation_active or hasActiveOpacityTransition(node) or hasActiveOpacityNodeAnimation(node);
}

/// How far the node's running translate animations have carried its translate from where they
/// come to rest (current minus rest value, parent-local units): the transient part of its content
/// frame, which a composited surface takes out of its rest origin (scene_runtime content_motion),
/// like an overlay's StyleExt.motion_offset. null: a running translate animation repeats, so its
/// rest value is unknown.
pub fn transientTranslate(node: *Node) ?[2]f32 {
    var out = [2]f32{ 0, 0 };
    if (node.frame_state.frame_local.runtime.transitions) |slots| {
        for (slots.slots[0..slots.count]) |slot| {
            if (!slot.active) continue;
            const axis: usize = switch (slot.prop) {
                .translate_x => 0,
                .translate_y => 1,
                else => continue,
            };
            const current = if (axis == 0) node.style.translate_x else node.style.translate_y;
            out[axis] = current - slot.to_value;
        }
    }
    if (node.frame_state.frame_local.runtime.commands) |anims| {
        for (anims.entries[0..anims.count]) |*entry| {
            const axis: usize = switch (entry.prop) {
                .translate_x => 0,
                .translate_y => 1,
                else => continue,
            };
            // A node animation drives the style value; it wins over a transition on the axis.
            const rest = entry.controller.restValue() orelse return null;
            const current = if (axis == 0) node.style.translate_x else node.style.translate_y;
            out[axis] = current - rest;
        }
    }
    return out;
}

/// The node's own scale (per axis) where its running scale animations come to rest: a
/// transition's target, a single-run node animation's rest value, 1 for overlay enter/exit
/// motion (it scales about the owner towards 1), else the current scale. A magnified capture
/// surface rasterizes at this scale for the whole animation (layer_tree
/// CompositedLayer.surface_rest_scale), so the texture keeps one pixel grid and the
/// composite only resamples it. null: a running scale animation repeats (rest unknown).
pub fn restScale(node: *Node) ?[2]f32 {
    var out = [2]f32{ node.style.scale_x(), node.style.scale_y() };
    if (node.frame_state.state_bits.flags.manual_transform_animation_active) out = .{ 1, 1 };
    if (node.frame_state.frame_local.runtime.transitions) |slots| {
        for (slots.slots[0..slots.count]) |slot| {
            if (!slot.active) continue;
            switch (slot.prop) {
                .scale_x => out[0] = slot.to_value,
                .scale_y => out[1] = slot.to_value,
                else => {},
            }
        }
    }
    if (node.frame_state.frame_local.runtime.commands) |anims| {
        for (anims.entries[0..anims.count]) |*entry| {
            const axis: usize = switch (entry.prop) {
                .scale_x => 0,
                .scale_y => 1,
                else => continue,
            };
            out[axis] = entry.controller.restValue() orelse return null;
        }
    }
    return out;
}

fn hasActiveTranslateAnimation(node: *Node) bool {
    if (node.frame_state.frame_local.runtime.transitions) |slots| {
        for (slots.slots[0..slots.count]) |slot| {
            if (slot.active and (slot.prop == .translate_x or slot.prop == .translate_y)) return true;
        }
    }
    if (node.frame_state.frame_local.runtime.commands) |anims| {
        for (anims.entries[0..anims.count]) |entry| {
            if (entry.prop == .translate_x or entry.prop == .translate_y) return true;
        }
    }
    return false;
}

/// A translate animation carries the node's content away from its rest value this frame (any
/// running one whose rest is unknown counts).
pub fn translateAnimationMoves(node: *Node) bool {
    if (!hasActiveTranslateAnimation(node)) return false;
    const t = transientTranslate(node) orelse return true;
    return @abs(t[0]) > 1e-3 or @abs(t[1]) > 1e-3;
}

/// Text that a single-run translate animation moves is captured into a surface for the flight
/// (computeUseOpacityLayer's prepromote): the surface's pixel grid is anchored at the rest pose
/// (content_motion), so the text keeps its exact rest raster and the composite moves one picture,
/// the way Core Animation moves a layer. Drawn directly it needed the animated raster (unsnapped,
/// linear), whose glyphs breathe and differ from the rest raster the frame it settles. A
/// repeating translate (rest unknown) stays direct on the animated raster.
///
/// Not a subtree the capture would change: glass or backdrop blur inside it would sample the
/// window instead of the subtree's own paint (backdrop_blur samples the main target from inside a
/// surface), and a scaled, rotated or transform-animated descendant can paint outside the
/// capture's extent (layout children_bbox follows child rects and translates only). The caller
/// also leaves it direct when the capture would nest too deep (render_engine
/// captureAncestorCount).
pub fn promotesForTextMotion(node: *Node) bool {
    if (!node.frame_state.state_bits.flags.has_text_subtree) return false;
    const t = transientTranslate(node) orelse return false;
    if (!(@abs(t[0]) > 1e-3 or @abs(t[1]) > 1e-3)) return false;
    if (node.style.glass_params() != null) return false;
    for (node.children.items) |child| if (!capturesUnchanged(child)) return false;
    return true;
}

/// A descendant subtree paints the same into a motion capture as directly (promotesForTextMotion).
fn capturesUnchanged(node: *Node) bool {
    if (node.style.glass_params() != null) return false;
    if (@abs(node.style.scale_x() - 1.0) > 1e-4 or @abs(node.style.scale_y() - 1.0) > 1e-4) return false;
    if (@abs(node.style.rotate()) > 1e-4) return false;
    if (hasActiveTransformAnimation(node)) return false;
    for (node.children.items) |child| if (!capturesUnchanged(child)) return false;
    return true;
}

/// A transform animation whose rest pose the renderer cannot know: a repeating translate or scale
/// animation (transientTranslate / restScale is null). A capture surface renders its content
/// without the owner's scale and rotation and takes a single run's translate out of its rest
/// origin, so the texture holds one picture for the whole animation; with a repeating translate
/// its grid follows the moving matrix, with a repeating scale above 1 its raster scale does
/// (opacity_layer.rasterMagnification), and snapped glyphs would re-round one by one.
pub fn hasUnanchoredTransformAnimation(node: *Node) bool {
    return transientTranslate(node) == null or restScale(node) == null;
}

/// A transform animation that moves an uncomposited node's content this frame: a translate in
/// flight (an own scale or rotation away from 1 / 0 opens a capture surface, so without one they
/// move nothing). A translate run on its last frame, at its rest value, does not: the frame it
/// settles on drew the animated raster once (measured: a 0.3 px jump with a weight change the
/// frame an ease_out_back scale reached 1). The composite
/// linger after an animation ends does not (the content sits at rest), nor does overlay enter/exit
/// motion that is down to its last sliver of scale: an own scale opens a capture surface
/// (computeUseOpacityLayer), so without one that motion is only the StyleExt.motion_offset slide.
/// Text layout is identical under both rasters (FontSelector.resolveFonts), but the rasters still
/// differ (device-pixel snap vs. unsnapped linear placement), so content at rest keeps the static
/// one instead of a needless round trip through the animated raster.
pub fn hasMovingTransformAnimation(node: *Node) bool {
    if (translateAnimationMoves(node)) return true;
    if (!node.frame_state.state_bits.flags.manual_transform_animation_active) return false;
    const ext = node.style.ext orelse return false;
    return @abs(ext.motion_offset[0]) > 0.01 or @abs(ext.motion_offset[1]) > 0.01;
}

pub fn hasActiveTransformAnimation(node: *Node) bool {
    if (node.frame_state.frame_local.runtime.linger.transform > 0) return true;
    return node.frame_state.state_bits.flags.manual_transform_animation_active or hasActiveTransformTransition(node) or hasActiveTransformNodeAnimation(node);
}
