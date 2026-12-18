const std = @import("std");

/// EffectBase: type-erased Effect base class
///
/// Why base class?
/// - SignalOwner needs unified Effect management
/// - Polymorphism via virtual function table
///
/// ReactiveGraph owns all dependency edges.
pub const EffectBase = struct {
    /// Virtual function table
    vtable: *const VTable,

    /// For effect self-allocation (Scope path: scope.allocator; Arena path: fallback)
    scope_allocator: ?std.mem.Allocator = null,

    /// Effect running (prevent recursive execute)
    is_running: bool = false,
    /// Marked needs re-run when re-triggered mid-execution
    needs_rerun: bool = false,

    /// Corresponding NodeId raw in ReactiveGraph (0xFFFFFFFF = unregistered).
    /// Register on effect create; run arrives via graph topological order.
    graph_node_raw: u32 = 0xFFFFFFFF,

    pub const VTable = struct {
        /// Run Effect
        run: *const fn (*EffectBase) void,

        /// Clean up Effect
        cleanup: *const fn (*EffectBase) void,

        /// Free concrete type memory (Scope dispose uses this);
        /// null means Arena-managed (old path)
        destroy: ?*const fn (*EffectBase, std.mem.Allocator) void = null,
    };

    /// Initialize EffectBase
    pub fn init(allocator: std.mem.Allocator, vtable: *const VTable) EffectBase {
        _ = allocator;
        return .{
            .vtable = vtable,
        };
    }

    /// Run Effect
    pub fn run(self: *EffectBase) void {
        self.vtable.run(self);
    }

    /// Clean Effect
    pub fn cleanup(self: *EffectBase) void {
        self.vtable.cleanup(self);
    }

    /// Free concrete type memory (Scope dispose calls)
    pub fn destroy(self: *EffectBase, allocator: std.mem.Allocator) void {
        if (self.vtable.destroy) |destroyFn| {
            destroyFn(self, allocator);
        }
    }

    /// Run Effect and re-collect dependencies, with reentry guard
    ///
    /// Called by graphRecomputeCb with a tracking frame already open.
    pub fn runWithTrackingFast(self: *EffectBase, owner: anytype) void {
        if (self.is_running) {
            self.needs_rerun = true;
            return;
        }

        const has_deferred_disposal = comptime @hasDecl(@TypeOf(owner.*), "beginReactiveCallback");
        if (has_deferred_disposal) owner.beginReactiveCallback();
        defer if (has_deferred_disposal) owner.endReactiveCallback();

        self.is_running = true;
        defer self.is_running = false;

        var rerun_count: u32 = 0;
        const max_reruns: u32 = 128;

        while (true) {
            self.needs_rerun = false;

            const prev_effect = owner.current_effect;
            owner.current_effect = self;
            defer owner.current_effect = prev_effect;

            self.run();

            if (!self.needs_rerun) break;

            rerun_count += 1;
            if (rerun_count >= max_reruns) {
                if (std.debug.runtime_safety) {
                    std.debug.panic("Effect re-run limit exceeded ({d})", .{max_reruns});
                } else {
                    std.log.err("Effect re-run limit exceeded ({d}); skipping further runs", .{max_reruns});
                }
                break;
            }
        }
    }

    /// Collect dependencies for the initial run and any immediate reruns.
    pub fn runWithTracking(self: *EffectBase, owner: anytype, allocator: std.mem.Allocator) void {
        if (self.is_running) {
            self.needs_rerun = true;
            return;
        }

        const has_deferred_disposal = comptime @hasDecl(@TypeOf(owner.*), "beginReactiveCallback");
        if (has_deferred_disposal) owner.beginReactiveCallback();
        defer if (has_deferred_disposal) owner.endReactiveCallback();

        self.is_running = true;
        defer self.is_running = false;

        _ = allocator;
        var rerun_count: u32 = 0;
        const max_reruns: u32 = 128;
        const has_graph = comptime @hasField(@TypeOf(owner.*), "graph");
        const nid: @import("graph.zig").NodeId = @bitCast(self.graph_node_raw);
        const has_node = has_graph and !nid.isNull();
        const previous = if (has_node) owner.graph.beginReadScope() else undefined;
        defer if (has_node) owner.graph.finishInitialEffectRun(nid, previous);

        while (true) {
            self.needs_rerun = false;

            // Set current Effect (compatible with untrack detection; signal.get still needs
            // owner.current_effect)
            const prev_effect = owner.current_effect;
            owner.current_effect = self;
            defer owner.current_effect = prev_effect;

            if (has_node) {
                if (rerun_count != 0) _ = owner.graph.beginReadScope();
                owner.graph.beginTracking(nid) catch {
                    owner.graph.markTrackingFailedDirty(nid);
                    return;
                };
            }
            defer if (has_node) owner.graph.endTracking(nid, true);

            // Execute Effect
            self.run();

            if (!self.needs_rerun) break;

            rerun_count += 1;
            if (rerun_count >= max_reruns) {
                if (std.debug.runtime_safety) {
                    std.debug.panic("Effect re-run limit exceeded ({d})", .{max_reruns});
                } else {
                    std.log.err("Effect re-run limit exceeded ({d}); skipping further runs", .{max_reruns});
                }
                break;
            }
        }
    }
};
