//! Reactive Graph: push-pull hybrid scheduler core.
//!
//! Fixes naive depth-first push (signal.notifyImpl synchronously driving
//! effect.runWithTracking):
//!   1. Diamond dependency: A->B(memo)->C, A->C, C may see stale memo before B recomputes
//!   2. Memo eager computation: runs even if unread
//!   3. batch flush hard limit 16 + insertion-order traversal: glitches in diamonds
//!
//! Design sources:
//!   - Solid v1: dirty/check two-phase marking + lazy memo (adopted)
//!   - Reactively: version stamp + pull-up comparison (adopted)
//!   - SwiftUI AttributeGraph: pure pull; we take lazy memo only, effects stay push, and
//!     provide dumpGraph + traceUpdate to avoid its black-box problem
//!   - React fiber priority queue: too heavy, not adopted
//!
//! Data model:
//!   HotNode {
//!     kind: signal | memo | effect
//!     version: u64                 (signal: write++; memo: recompute and value changed++)
//!     state: clean | check | dirty (Solid v1 style three-state)
//!     depth: u32                   (topological depth; dynamic deps: max(sources)+1)
//!     deps: edge links to sources  (I read from)
//!     subs: edge links to readers  (who reads me)
//!   }
//!
//! Algorithm:
//!   write(signal):
//!     signal.version += 1
//!     for obs in signal.observers: markCheck(obs)  // no recursive push effect
//!     enqueue dirty observers (effects only)
//!
//!   markCheck(node):
//!     if node.state == clean: node.state = check
//!     for obs: markCheck(obs)  // recurse only on clean->check transition (prevents dupes)
//!
//!   read(memo):
//!     updateIfNecessary(memo)
//!     return memo.value
//!
//!   updateIfNecessary(node):
//!     if node.state == clean: return
//!     if node.state == check: validate sources on the heap worklist
//!     if a source version changed or node.state == dirty: recompute(node)

const std = @import("std");
const testing = std.testing;
const eqlValue = @import("eq.zig").eqlValue;

// ============================================================================
// Node ID and type
// ============================================================================

pub const NodeKind = enum(u2) {
    signal = 0,
    memo = 1,
    effect = 2,
};

pub const NodeState = enum(u2) {
    clean = 0,
    check = 1,
    dirty = 2,
};

pub const NodeId = packed struct(u32) {
    index: u24,
    generation: u8,

    pub const NULL: NodeId = .{ .index = 0xFFFFFF, .generation = 0xFF };
    /// Probe reader (used by `scope.derive` to check if has dependencies): no edge created,
    /// only probe_reads counter. Not NULL, not alive node.
    pub const PROBE: NodeId = .{ .index = 0xFFFFFE, .generation = 0xFF };

    pub fn isNull(self: NodeId) bool {
        return self.index == 0xFFFFFF;
    }

    pub fn eq(a: NodeId, b: NodeId) bool {
        return a.index == b.index and a.generation == b.generation;
    }
};

// ============================================================================
// Node storage
// ============================================================================

pub const RecomputeFn = *const fn (ctx: *anyopaque) bool; // returns true if value changed

const RecoveryAttempt = enum(u2) { unvisited, attempted, blocked, cycle };

const NodeFlags = packed struct(u32) {
    generation: u8 = 0,
    kind: NodeKind = .signal,
    state: NodeState = .clean,
    alive: bool = true,
    is_running: bool = false,
    /// Failed dependency capture must never publish this run as clean.
    tracking_failed: bool = false,
    /// The owning scope has queued disposal. Skip the effect until destroyNode.
    retired: bool = false,
    recovery_attempt: RecoveryAttempt = .unvisited,
    in_check_stack: bool = false,
    /// Membership in the pending queue. Cleared before an effect enters the drain buffer.
    in_pending: bool = false,
    invalidated_while_running: bool = false,
    /// A memo can change its cache before the recompute is ready to publish.
    pending_version_bump: bool = false,
    durability: u2 = 1,
    /// Test provenance for an observer that replaces a release theme replay.
    test_preview_style_infrastructure: bool = false,
    /// Membership in the unconsumed drain buffer, even while the effect is clean.
    in_drain_buffer: bool = false,
    _reserved: u6 = 0,

    const live_mask: u32 = @as(u32, @bitCast(NodeFlags{ .generation = 0xFF, .alive = true })) &
        ~@as(u32, @bitCast(NodeFlags{ .generation = 0, .alive = false }));

    /// `alive and generation == expected`, as one masked compare: every liveness lookup on
    /// the read and recompute paths goes through it.
    inline fn isLive(self: NodeFlags, generation: u8) bool {
        const want: u32 = @bitCast(NodeFlags{ .generation = generation, .alive = true });
        return (@as(u32, @bitCast(self)) ^ want) & live_mask == 0;
    }
};

const HotNode = extern struct {
    /// Value version; incremented on signal write or memo recompute with value change
    version: u64 align(8) = 0,
    flags: NodeFlags = .{},
    subs_head: u32 = EDGE_NULL,
    subs_tail: u32 = EDGE_NULL,
    deps_head: u32 = EDGE_NULL,
    /// Last read edge during tracking, physical dependency tail at other times.
    deps_tail: u32 = EDGE_NULL,
    /// Topological depth. signal=0; memo/effect=max(sources.depth)+1
    depth: u32 = 0,
};

const ColdNode = struct {
    recompute: ?RecomputeFn = null,
    recompute_ctx: ?*anyopaque = null,
    /// Ownership depth of an effect's scope, used by drainPendingEffects.
    owner_depth: u32 = 0,
    deps_count: u32 = 0,
    subs_count: u32 = 0,
    last_notified_epoch: u32 = 0,
    /// Stack depth of the tracking frame that owns the cursor. Reentry shares it.
    capture_depth: u16 = 0,
    /// Pool slot for this reader's active table, including during nested callbacks.
    dedup_slot: u16 = DEDUP_NONE,
    _padding: u32 = 0,
};

// ============================================================================
// ReactiveGraph: global scheduler
// ============================================================================

/// Dependency tracking push failures (OOM/stack full). Each means one recompute skipped,
/// node keeps stale value; steady-state must stay 0.
pub var reactive_tracking_failures: u64 = 0;
/// Bound nested recompute callbacks before they can exhaust the process stack.
/// Traversing established `.check` dependencies does not use this budget.
pub const max_reactive_recursion_depth: usize = 128;
pub var reactive_depth_limit_hits: u64 = 0;
/// Test silent switch (Zig test runner treats std.log.err as test failure,
/// but 'error reported' is the behavior to assert).
pub var suppress_reactive_error_log: bool = false;

const EDGE_NULL = std.math.maxInt(u32);
const EDGE_VALIDATED: u32 = 0x8000_0000;
const EDGE_ID_MASK = EDGE_VALIDATED - 1;
const DEDUP_NONE = std.math.maxInt(u16);

/// One link in the reader's dependency list and the source's subscriber list.
const EdgeLink = extern struct {
    sub: u32,
    next_sub: u32,
    dep: u32,
    next_dep: u32,
    prev_sub: u32,
    prev_dep: u32,
};

fn assertStorageLayout() void {
    std.debug.assert(@sizeOf(NodeFlags) == 4);
    std.debug.assert(@sizeOf(HotNode) == 32);
    std.debug.assert(@alignOf(HotNode) == 8);
    std.debug.assert(@offsetOf(HotNode, "version") == 0);
    std.debug.assert(@offsetOf(HotNode, "flags") == 8);
    std.debug.assert(@offsetOf(HotNode, "subs_head") == 12);
    std.debug.assert(@offsetOf(HotNode, "subs_tail") == 16);
    std.debug.assert(@offsetOf(HotNode, "deps_head") == 20);
    std.debug.assert(@offsetOf(HotNode, "deps_tail") == 24);
    std.debug.assert(@offsetOf(HotNode, "depth") == 28);
    std.debug.assert(@sizeOf(EdgeLink) == 24);
    std.debug.assert(@alignOf(EdgeLink) == 4);
    switch (@sizeOf(usize)) {
        4 => {
            std.debug.assert(@sizeOf(ColdNode) == 32);
            std.debug.assert(@alignOf(ColdNode) == 4);
        },
        8 => {
            std.debug.assert(@sizeOf(ColdNode) == 40);
            std.debug.assert(@alignOf(ColdNode) == 8);
        },
        else => @compileError("unsupported pointer size for ReactiveGraph node storage"),
    }
}

comptime {
    assertStorageLayout();
}

const DedupTable = struct {
    const empty_key = std.math.maxInt(u32);

    keys: []u32 = &.{},
    vals: []u32 = &.{},
    len: usize = 0,

    fn deinit(self: *DedupTable, allocator: std.mem.Allocator) void {
        allocator.free(self.keys);
        allocator.free(self.vals);
    }

    fn clear(self: *DedupTable) void {
        @memset(self.keys, empty_key);
        self.len = 0;
    }

    fn home(key: u32, mask: usize) usize {
        return std.hash.int(key) & mask;
    }

    fn find(self: *const DedupTable, key: u32) usize {
        const mask = self.keys.len - 1;
        var i = home(key, mask);
        while (self.keys[i] != empty_key and self.keys[i] != key) i = (i + 1) & mask;
        return i;
    }

    fn get(self: *const DedupTable, key: u32) ?u32 {
        const i = self.find(key);
        return if (self.keys[i] == key) self.vals[i] else null;
    }

    fn putAssumeCapacity(self: *DedupTable, key: u32, value: u32) void {
        const i = self.find(key);
        std.debug.assert(key != empty_key and self.keys[i] == empty_key);
        std.debug.assert(self.len < self.keys.len / 2);
        self.keys[i] = key;
        self.vals[i] = value;
        self.len += 1;
    }

    fn markValidatedIfPresent(self: *DedupTable, key: u32, edge: u32) void {
        const i = self.find(key);
        if (self.keys[i] == key) {
            std.debug.assert(self.vals[i] & EDGE_ID_MASK == edge);
            self.vals[i] = edge | EDGE_VALIDATED;
        }
    }

    fn remove(self: *DedupTable, key: u32) void {
        var hole = self.find(key);
        if (self.keys[hole] != key) return;
        const mask = self.keys.len - 1;
        // Shift entries whose probe sequence crossed the deleted slot.
        var i = (hole + 1) & mask;
        while (self.keys[i] != empty_key) : (i = (i + 1) & mask) {
            const start = home(self.keys[i], mask);
            if (((hole -% start) & mask) < ((i -% start) & mask)) {
                self.keys[hole] = self.keys[i];
                self.vals[hole] = self.vals[i];
                hole = i;
            }
        }
        self.keys[hole] = empty_key;
        self.len -= 1;
    }

    fn ensureUnusedCapacity(self: *DedupTable, allocator: std.mem.Allocator, extra: usize) !void {
        const needed = self.len + extra;
        if (needed <= self.keys.len / 2) return;
        const doubled = std.math.mul(usize, needed, 2) catch return error.OutOfMemory;
        const capacity = std.math.ceilPowerOfTwo(usize, doubled) catch return error.OutOfMemory;
        const keys = try allocator.alloc(u32, capacity);
        errdefer allocator.free(keys);
        const vals = try allocator.alloc(u32, capacity);
        var grown: DedupTable = .{ .keys = keys, .vals = vals };
        @memset(keys, empty_key);
        for (self.keys, self.vals) |key, *val| {
            if (key != empty_key) grown.putAssumeCapacity(key, val.*);
        }
        self.deinit(allocator);
        self.* = grown;
    }
};

pub const ReactiveGraph = struct {
    const CheckOutcome = enum {
        clean,
        /// The root was dirty and recomputed successfully.
        dirty,
        blocked,
        cycle,
        /// An effect completed its callback and was invalidated during that run.
        rerun,
    };
    const max_drain_rounds = 1024;
    const CheckFrame = struct {
        node_id: NodeId,
        edge: u32,
        awaited_src: NodeId = NodeId.NULL,
        saved_write_epoch: u64 = 0,
        restarts_left: u8 = 16,
    };

    allocator: std.mem.Allocator,
    hot_nodes: std.ArrayListUnmanaged(HotNode) = .empty,
    cold_nodes: std.ArrayListUnmanaged(ColdNode) = .empty,
    kind_counts: [3]u32 = .{ 0, 0, 0 },
    /// Tracking reads when stack top is `NodeId.PROBE` (wrap counter, compare before/after
    /// equality)
    probe_reads: u32 = 0,
    free_list: std.ArrayListUnmanaged(u24),
    edges: std.ArrayListUnmanaged(EdgeLink) = .empty,
    seen_vers: std.ArrayListUnmanaged(u64) = .empty,
    free_edges: std.ArrayListUnmanaged(u32) = .empty,

    /// Node currently being recomputed (tracking stack top)
    tracking_stack: std.ArrayListUnmanaged(NodeId),
    active_dedup_frames: std.ArrayListUnmanaged(u16) = .empty,
    dedup_pool: std.ArrayListUnmanaged(DedupTable) = .empty,
    /// Promoted frames acquire and release pool slots in stack order.
    dedup_in_use: u16 = 0,
    /// Tracking enabled (disabled by untrack)
    tracking_enabled: bool,

    /// New work, with at most one entry per live effect plus the tombstones below.
    pending_effects: std.ArrayListUnmanaged(NodeId),
    pending_tombstones: usize = 0,
    /// Lower bound on queued keys. Stale entries can only make a resort happen early.
    min_pending_key: u64 = std.math.maxInt(u64),
    first_pending_key: u64 = 0,
    pending_needs_sort: bool = false,
    /// A failed effect run can leave it dirty and unqueued. Retry by scanning live effects.
    rescan_effects: bool = false,
    /// Temp buffer during drain (swap with pending_effects to avoid alloc)
    drain_buffer: std.ArrayListUnmanaged(NodeId),
    drain_buffer_needs_resort: bool = false,
    /// Reused DFS worklist for observer propagation. Capacity is reserved
    /// before any node state changes, so worklist OOM cannot half-dirty a graph.
    propagation_stack: std.ArrayListUnmanaged(NodeId),
    check_stack: std.ArrayListUnmanaged(CheckFrame) = .empty,
    check_stack_tombstones: usize = 0,
    write_epoch: u64 = 0,
    notify_epoch: u32 = 1,
    /// batch nesting depth (stack-style); write doesn't drain immediately when > 0
    batch_depth: u32,
    /// draining during flush to prevent re-entrance
    flushing: bool,
    /// Native call depth across reads from recompute callbacks.
    update_depth: usize,
    /// Unresolved reads in the active callback, isolated from nested callbacks.
    current_frame_outcome: CheckOutcome = .clean,

    pub fn init(allocator: std.mem.Allocator) ReactiveGraph {
        return .{
            .allocator = allocator,
            .free_list = .empty,
            .tracking_stack = .empty,
            .tracking_enabled = true,
            .pending_effects = .empty,
            .drain_buffer = .empty,
            .propagation_stack = .empty,
            .batch_depth = 0,
            .flushing = false,
            .update_depth = 0,
        };
    }

    pub fn deinit(self: *ReactiveGraph) void {
        for (self.dedup_pool.items) |*table| table.deinit(self.allocator);
        self.dedup_pool.deinit(self.allocator);
        self.free_edges.deinit(self.allocator);
        self.seen_vers.deinit(self.allocator);
        self.edges.deinit(self.allocator);
        self.hot_nodes.deinit(self.allocator);
        self.cold_nodes.deinit(self.allocator);
        self.free_list.deinit(self.allocator);
        self.tracking_stack.deinit(self.allocator);
        self.active_dedup_frames.deinit(self.allocator);
        self.pending_effects.deinit(self.allocator);
        self.drain_buffer.deinit(self.allocator);
        self.propagation_stack.deinit(self.allocator);
        self.check_stack.deinit(self.allocator);
        self.* = undefined;
    }

    // --------
    // Node lifecycle
    // --------

    pub fn createSignal(self: *ReactiveGraph) !NodeId {
        return self.createNode(.{ .version = 1 }, .{});
    }

    pub fn createMemo(
        self: *ReactiveGraph,
        recompute: RecomputeFn,
        ctx: *anyopaque,
    ) !NodeId {
        return self.createNode(.{
            .flags = .{ .kind = .memo, .state = .dirty }, // computed on first read
        }, .{
            .recompute = recompute,
            .recompute_ctx = ctx,
        });
    }

    pub fn createEffect(
        self: *ReactiveGraph,
        recompute: RecomputeFn,
        ctx: *anyopaque,
    ) !NodeId {
        const id = try self.createNode(.{
            .flags = .{ .kind = .effect, .state = .dirty },
        }, .{
            .recompute = recompute,
            .recompute_ctx = ctx,
        });
        // effect runs once immediately on creation (establish dependencies)
        if (self.recomputeNode(id) == .blocked and self.isPendingEffectRunnable(id))
            self.rescan_effects = true;
        return id;
    }

    /// Lazy-run: the facade first establishes the EffectBase <-> graph node backref, then triggers
    /// the first run itself. Otherwise the first graph.recomputeNode calls the callback before
    /// EffectBase.graph_node_raw is set, losing a frame of dependency tracking.
    ///
    /// CRITICAL: effect is created with state=clean (not dirty). The facade immediately runs
    /// EffectBase.runWithTracking to collect dependencies; signal propagate then correctly
    /// transitions clean->dirty and enqueues. If state started dirty, propagate would skip it
    /// ('if obs.state==dirty continue').
    pub fn createNodeRaw(
        self: *ReactiveGraph,
        kind: NodeKind,
        recompute: RecomputeFn,
        ctx: *anyopaque,
    ) !NodeId {
        return self.createNode(.{
            .version = if (kind == .signal) 1 else 0,
            .flags = .{ .kind = kind, .state = if (kind == .memo) .dirty else .clean },
        }, .{
            .recompute = recompute,
            .recompute_ctx = ctx,
        });
    }

    fn createNode(self: *ReactiveGraph, initial_hot: HotNode, cold: ColdNode) !NodeId {
        if (self.free_list.pop()) |idx| {
            errdefer self.free_list.appendAssumeCapacity(idx);
            try self.reserveForKind(initial_hot.flags.kind, 0);
            var hot = initial_hot;
            hot.flags.generation = self.hot_nodes.items[idx].flags.generation + 1;
            self.hot_nodes.items[idx] = hot;
            self.cold_nodes.items[idx] = cold;
            self.kind_counts[@backingInt(hot.flags.kind)] += 1;
            return .{ .index = idx, .generation = hot.flags.generation };
        }
        const idx = self.slotCount();
        if (idx >= 0xFFFFFF) return error.GraphFull;
        // Prepare all parallel storage before publishing a live slot. Reserve
        // reclamation too: destroying a node must not allocate or lose its slot.
        try self.hot_nodes.ensureTotalCapacity(self.allocator, idx + 1);
        try self.cold_nodes.ensureTotalCapacity(self.allocator, idx + 1);
        try self.free_list.ensureTotalCapacity(self.allocator, idx + 1);
        try self.reserveForKind(initial_hot.flags.kind, idx + 1);
        self.hot_nodes.appendAssumeCapacity(initial_hot);
        self.cold_nodes.appendAssumeCapacity(cold);
        self.kind_counts[@backingInt(initial_hot.flags.kind)] += 1;
        return .{ .index = @intCast(idx), .generation = 0 };
    }

    /// Destroying a queued or stacked node trades one live reservation for one
    /// tombstone. Creating a replacement reserves an additional entry first.
    fn reserveForKind(self: *ReactiveGraph, kind: NodeKind, min_slots: usize) !void {
        const slots = @max(self.slotCount(), min_slots);
        try self.propagation_stack.ensureTotalCapacity(self.allocator, slots);
        const effects: usize = self.kind_counts[@backingInt(NodeKind.effect)];
        if (kind != .signal) {
            const memos: usize = self.kind_counts[@backingInt(NodeKind.memo)];
            try self.check_stack.ensureTotalCapacity(self.allocator, memos + effects + 1 + self.check_stack_tombstones);
        }
        if (kind == .effect) try self.reserveEffectQueues(effects + 1 + self.pending_tombstones);
    }

    fn reserveEffectQueues(self: *ReactiveGraph, capacity: usize) !void {
        try self.pending_effects.ensureTotalCapacity(self.allocator, capacity);
        // The drain reads by index because a callback can grow either buffer.
        // Both buffers serve as the pending queue after a swap.
        try self.drain_buffer.ensureTotalCapacity(self.allocator, capacity);
    }

    pub fn destroyNode(self: *ReactiveGraph, id: NodeId) void {
        const n = self.getHot(id) orelse return;
        if (n.flags.in_pending) {
            n.flags.in_pending = false;
            self.pending_tombstones += 1;
        }
        n.flags.in_drain_buffer = false;
        if (n.flags.in_check_stack) {
            n.flags.in_check_stack = false;
            self.check_stack_tombstones += 1;
        }
        self.clearSources(n);
        while (n.subs_head != EDGE_NULL) self.unlinkEdge(n.subs_head);
        n.flags.alive = false;
        self.kind_counts[@backingInt(n.flags.kind)] -= 1;
        // Retire the slot here so a failed creation never mutates generations or
        // removes exhausted slots before rolling back a reuse.
        if (n.flags.generation == 0xFE) {
            n.flags.generation = 0xFF;
        } else {
            self.free_list.appendAssumeCapacity(id.index);
        }
    }

    /// Record the ownership depth of an effect's scope (drain order key, see drainPendingEffects).
    pub fn setOwnerDepth(self: *ReactiveGraph, id: NodeId, owner_depth: u32) void {
        const n = self.getCold(id) orelse return;
        if (n.owner_depth == owner_depth) return;
        n.owner_depth = owner_depth;
        self.effectDepthChanged(id.index);
    }

    /// The effect's scope is queued for disposal: drains skip it until destroyNode removes it.
    pub fn retire(self: *ReactiveGraph, id: NodeId) void {
        const n = self.getHot(id) orelse return;
        n.flags.retired = true;
    }

    pub fn isAlive(self: *const ReactiveGraph, id: NodeId) bool {
        return self.getHotConst(id) != null;
    }

    fn getHot(self: *ReactiveGraph, id: NodeId) ?*HotNode {
        if (id.index >= self.slotCount()) return null;
        const n = &self.hot_nodes.items[id.index];
        return if (n.flags.isLive(id.generation)) n else null;
    }

    fn getHotConst(self: *const ReactiveGraph, id: NodeId) ?*const HotNode {
        if (id.index >= self.slotCount()) return null;
        const n = &self.hot_nodes.items[id.index];
        return if (n.flags.isLive(id.generation)) n else null;
    }

    fn getCold(self: *ReactiveGraph, id: NodeId) ?*ColdNode {
        if (!self.isAlive(id)) return null;
        return &self.cold_nodes.items[id.index];
    }

    fn getColdConst(self: *const ReactiveGraph, id: NodeId) ?*const ColdNode {
        if (!self.isAlive(id)) return null;
        return &self.cold_nodes.items[id.index];
    }

    pub fn reserveStyleNotification(self: *ReactiveGraph) !void {
        const slots = self.slotCount();
        const memos: usize = self.kind_counts[@backingInt(NodeKind.memo)];
        const effects: usize = self.kind_counts[@backingInt(NodeKind.effect)];
        try self.propagation_stack.ensureTotalCapacity(self.allocator, slots);
        try self.check_stack.ensureTotalCapacity(self.allocator, memos + effects + self.check_stack_tombstones);
        try self.reserveEffectQueues(effects + self.pending_tombstones);
        try self.reserveTrackingCapacity(slots + self.tracking_stack.items.len + 1);
    }

    pub fn reserveTrackingCapacity(self: *ReactiveGraph, capacity: usize) !void {
        try self.tracking_stack.ensureTotalCapacity(self.allocator, capacity);
        try self.active_dedup_frames.ensureTotalCapacity(self.allocator, capacity);
    }

    pub fn slotCount(self: *const ReactiveGraph) usize {
        return self.hot_nodes.items.len;
    }

    pub fn totalEdgeCount(self: *const ReactiveGraph) usize {
        return self.edges.items.len - self.free_edges.items.len;
    }

    pub fn directedEdgeEndpointCount(self: *const ReactiveGraph) usize {
        return self.totalEdgeCount() * 2;
    }

    pub fn nodeKind(self: *const ReactiveGraph, id: NodeId) ?NodeKind {
        return (self.getHotConst(id) orelse return null).flags.kind;
    }

    pub fn nodeVersion(self: *const ReactiveGraph, id: NodeId) ?u64 {
        return (self.getHotConst(id) orelse return null).version;
    }

    pub fn nodeState(self: *const ReactiveGraph, id: NodeId) ?NodeState {
        return (self.getHotConst(id) orelse return null).flags.state;
    }

    pub fn isTrackingFailed(self: *const ReactiveGraph, id: NodeId) bool {
        return (self.getHotConst(id) orelse return false).flags.tracking_failed;
    }

    pub fn markTrackingFailedDirty(self: *ReactiveGraph, id: NodeId) void {
        const n = self.getHot(id) orelse return;
        n.flags.tracking_failed = true;
        n.flags.state = .dirty;
        if (n.flags.kind == .effect) self.rescan_effects = true;
    }

    pub fn nodeSourceCount(self: *const ReactiveGraph, id: NodeId) usize {
        return (self.getColdConst(id) orelse return 0).deps_count;
    }

    pub fn nodeObserverCount(self: *const ReactiveGraph, id: NodeId) usize {
        return (self.getColdConst(id) orelse return 0).subs_count;
    }

    pub fn nodeOwnerDepth(self: *const ReactiveGraph, id: NodeId) ?u32 {
        return (self.getColdConst(id) orelse return null).owner_depth;
    }

    pub fn isPreviewStyleInfrastructure(self: *const ReactiveGraph, id: NodeId) bool {
        if (comptime !@import("builtin").is_test) return false;
        return (self.getHotConst(id) orelse return false).flags.test_preview_style_infrastructure;
    }

    pub fn setPreviewStyleInfrastructure(self: *const ReactiveGraph, id: NodeId, value: bool) void {
        if (comptime !@import("builtin").is_test) return;
        if (self.isAlive(id)) self.hot_nodes.items[id.index].flags.test_preview_style_infrastructure = value;
    }

    pub const LiveNodeIterator = struct {
        graph: *const ReactiveGraph,
        index: usize = 0,

        pub fn next(it: *LiveNodeIterator) ?NodeId {
            while (it.index < it.graph.slotCount()) {
                const index = it.index;
                it.index += 1;
                if (it.graph.hot_nodes.items[index].flags.alive) return it.graph.idAt(index);
            }
            return null;
        }
    };

    pub fn liveNodeIds(self: *const ReactiveGraph) LiveNodeIterator {
        return .{ .graph = self };
    }

    /// Edge iterators borrow the graph and are invalidated by topology changes.
    pub const EdgeIterator = struct {
        graph: *const ReactiveGraph,
        edge: u32,
        direction: enum { sources, observers },

        pub fn next(it: *EdgeIterator) ?NodeId {
            if (it.edge == EDGE_NULL) return null;
            const edge = it.graph.edges.items[it.edge];
            return switch (it.direction) {
                .sources => blk: {
                    it.edge = edge.next_dep;
                    break :blk it.graph.idAt(edge.dep);
                },
                .observers => blk: {
                    it.edge = edge.next_sub;
                    break :blk it.graph.idAt(edge.sub);
                },
            };
        }
    };

    pub fn nodeSources(self: *const ReactiveGraph, id: NodeId) EdgeIterator {
        return .{
            .graph = self,
            .edge = if (self.getHotConst(id)) |n| n.deps_head else EDGE_NULL,
            .direction = .sources,
        };
    }

    pub fn nodeObservers(self: *const ReactiveGraph, id: NodeId) EdgeIterator {
        return .{
            .graph = self,
            .edge = if (self.getHotConst(id)) |n| n.subs_head else EDGE_NULL,
            .direction = .observers,
        };
    }

    fn idAt(self: *const ReactiveGraph, index: usize) NodeId {
        return .{ .index = @intCast(index), .generation = self.hot_nodes.items[index].flags.generation };
    }

    // --------
    // Dependency tracking
    // --------

    /// Called on signal/memo read to establish the reader's dependency.
    pub fn trackRead(self: *ReactiveGraph, source_id: NodeId) !void {
        if (!self.tracking_enabled) return;
        const reader_id = self.currentTrackingId();
        if (reader_id.isNull()) return;
        if (reader_id.eq(NodeId.PROBE)) {
            self.probe_reads +%= 1;
            return;
        }
        if (reader_id.eq(source_id)) return;
        self.addTrackedEdge(reader_id, source_id) catch |err| {
            if (self.getHot(reader_id)) |reader| {
                reader.flags.tracking_failed = true;
                reader.flags.state = .dirty;
            }
            reactive_tracking_failures +|= 1;
            return err;
        };
    }

    fn addEdge(self: *ReactiveGraph, reader: NodeId, source: NodeId) !void {
        const s = self.getHot(source) orelse return;
        if (!self.currentTrackingId().eq(reader)) {
            if (!self.isAlive(reader)) return;
            try self.addDirectEdge(reader.index, source, s.version);
            return;
        }
        try self.addTrackedEdge(reader, source);
    }

    /// Record a read by `reader`, which is the current tracking frame.
    fn addTrackedEdge(self: *ReactiveGraph, reader: NodeId, source: NodeId) !void {
        const r = self.getHot(reader) orelse return;
        const s = self.getHot(source) orelse return;
        const tail = r.deps_tail;
        // An adjacent reread is already in this run's prefix.
        if (tail != EDGE_NULL and self.edges.items[tail].dep == source.index) return;

        const cold = &self.cold_nodes.items[reader.index];
        const candidate = self.firstUnreadDependency(r);
        if (candidate != EDGE_NULL and self.edges.items[candidate].dep == source.index) {
            self.seen_vers.items[candidate] = s.version;
            r.deps_tail = candidate;
            if (self.frameDedup(cold)) |table| table.markValidatedIfPresent(@bitCast(source), candidate);
            return;
        }

        if (cold.dedup_slot == DEDUP_NONE and cold.deps_count < 8) {
            if (self.reuseExistingDepLinear(r, tail, source.index, s.version)) return;
            r.deps_tail = try self.allocAndLinkEdge(reader.index, source.index, tail, s.version);
            return;
        }

        const table = self.ensureFrameDedup(r, cold) catch {
            // Reuse existing edges even when a frame table cannot be allocated.
            if (self.reuseExistingDepLinear(r, tail, source.index, s.version)) return;
            r.deps_tail = try self.allocAndLinkEdge(reader.index, source.index, tail, s.version);
            return;
        };
        const key: u32 = @bitCast(source);
        if (table.get(key)) |value| {
            if (value & EDGE_VALIDATED == 0) {
                const edge = value & EDGE_ID_MASK;
                self.validateDependency(r, edge, s.version);
                table.markValidatedIfPresent(key, edge);
            }
            return;
        }

        // Reserve both the table and the edge pool before publishing the edge.
        try table.ensureUnusedCapacity(self.allocator, 1);
        const edge = try self.allocAndLinkEdge(reader.index, source.index, tail, s.version);
        table.putAssumeCapacity(key, edge | EDGE_VALIDATED);
        r.deps_tail = edge;
    }

    fn addDirectEdge(self: *ReactiveGraph, reader: u32, source: NodeId, version: u64) !void {
        const r = &self.hot_nodes.items[reader];
        var tail: u32 = EDGE_NULL;
        var edge = r.deps_head;
        while (edge != EDGE_NULL) : (edge = self.edges.items[edge].next_dep) {
            if (self.edges.items[edge].dep == source.index) return;
            tail = edge;
        }
        // A direct insertion to a suspended reader appends outside its validated prefix.
        const table = self.frameDedup(&self.cold_nodes.items[reader]);
        if (table) |dedup| try dedup.ensureUnusedCapacity(self.allocator, 1);
        const added = try self.allocAndLinkEdge(reader, source.index, tail, version);
        if (table) |dedup| dedup.putAssumeCapacity(@bitCast(source), added);
        const id = self.idAt(reader);
        for (self.tracking_stack.items) |active| {
            if (active.eq(id)) return;
        }
        r.deps_tail = added;
    }

    fn firstUnreadDependency(self: *const ReactiveGraph, n: *const HotNode) u32 {
        return if (n.deps_tail == EDGE_NULL) n.deps_head else self.edges.items[n.deps_tail].next_dep;
    }

    fn reuseExistingDepLinear(self: *ReactiveGraph, r: *HotNode, tail: u32, source_idx: u32, version: u64) bool {
        var in_prefix = tail != EDGE_NULL;
        var edge = r.deps_head;
        while (edge != EDGE_NULL) : (edge = self.edges.items[edge].next_dep) {
            if (self.edges.items[edge].dep == source_idx) {
                if (!in_prefix) self.validateDependency(r, edge, version);
                return true;
            }
            if (edge == tail) in_prefix = false;
        }
        return false;
    }

    fn validateDependency(self: *ReactiveGraph, n: *HotNode, edge: u32, version: u64) void {
        self.seen_vers.items[edge] = version;
        // The sequential hit is handled in addEdge. Here the edge needs to move.
        const after = n.deps_tail;
        self.detachDependency(n, self.edges.items[edge]);
        self.insertDependency(n, edge, after);
        n.deps_tail = edge;
        if (n.flags.in_check_stack) self.resetCheckCursor(self.edges.items[edge].sub);
    }

    fn insertDependency(self: *ReactiveGraph, n: *HotNode, edge_id: u32, after: u32) void {
        const e = &self.edges.items[edge_id];
        e.prev_dep = after;
        e.next_dep = if (after == EDGE_NULL) n.deps_head else self.edges.items[after].next_dep;
        if (e.prev_dep == EDGE_NULL) n.deps_head = edge_id else self.edges.items[e.prev_dep].next_dep = edge_id;
        if (e.next_dep != EDGE_NULL) self.edges.items[e.next_dep].prev_dep = edge_id;
    }

    fn detachDependency(self: *ReactiveGraph, n: *HotNode, e: EdgeLink) void {
        if (e.prev_dep == EDGE_NULL) n.deps_head = e.next_dep else self.edges.items[e.prev_dep].next_dep = e.next_dep;
        if (e.next_dep != EDGE_NULL) self.edges.items[e.next_dep].prev_dep = e.prev_dep;
    }

    fn allocAndLinkEdge(self: *ReactiveGraph, sub: u32, dep: u32, after: u32, version: u64) !u32 {
        const len = self.edges.items.len;
        const edge = self.free_edges.pop() orelse blk: {
            if (len >= EDGE_VALIDATED) return error.EdgePoolFull;
            try self.edges.ensureTotalCapacity(self.allocator, len + 1);
            try self.seen_vers.ensureTotalCapacity(self.allocator, len + 1);
            try self.free_edges.ensureTotalCapacity(self.allocator, len + 1);
            self.edges.appendAssumeCapacity(undefined);
            self.seen_vers.appendAssumeCapacity(undefined);
            break :blk @as(u32, @intCast(len));
        };

        const r = &self.hot_nodes.items[sub];
        const s = &self.hot_nodes.items[dep];
        self.edges.items[edge] = .{
            .sub = sub,
            .next_sub = EDGE_NULL,
            .dep = dep,
            .next_dep = EDGE_NULL,
            .prev_sub = s.subs_tail,
            .prev_dep = EDGE_NULL,
        };
        self.seen_vers.items[edge] = version;
        self.insertDependency(r, edge, after);

        if (s.subs_tail == EDGE_NULL) s.subs_head = edge else self.edges.items[s.subs_tail].next_sub = edge;
        s.subs_tail = edge;
        self.cold_nodes.items[dep].subs_count += 1;
        self.cold_nodes.items[sub].deps_count += 1;
        if (r.flags.in_check_stack) self.resetCheckCursor(sub);
        const depth = s.depth + 1;
        if (depth > r.depth) {
            r.depth = depth;
            self.effectDepthChanged(sub);
        }
        self.advanceNotifyEpoch();
        return edge;
    }

    fn unlinkEdge(self: *ReactiveGraph, edge: u32) void {
        const e = self.edges.items[edge];
        const r = &self.hot_nodes.items[e.sub];
        const s = &self.hot_nodes.items[e.dep];
        const reader = &self.cold_nodes.items[e.sub];
        self.detachDependency(r, e);
        if (r.deps_tail == edge) r.deps_tail = e.prev_dep;
        reader.deps_count -= 1;
        if (r.flags.in_check_stack) self.resetCheckCursor(e.sub);
        if (reader.dedup_slot != DEDUP_NONE) {
            self.dedup_pool.items[reader.dedup_slot].remove(@bitCast(self.idAt(e.dep)));
        }

        if (e.prev_sub == EDGE_NULL) s.subs_head = e.next_sub else self.edges.items[e.prev_sub].next_sub = e.next_sub;
        if (e.next_sub == EDGE_NULL) s.subs_tail = e.prev_sub else self.edges.items[e.next_sub].prev_sub = e.prev_sub;
        self.cold_nodes.items[e.dep].subs_count -= 1;
        self.free_edges.appendAssumeCapacity(edge);
    }

    fn clearSources(self: *ReactiveGraph, n: *HotNode) void {
        while (n.deps_head != EDGE_NULL) self.unlinkEdge(n.deps_head);
    }

    fn findPhysicalDepsTail(self: *const ReactiveGraph, n: *const HotNode) u32 {
        var tail = n.deps_tail;
        var edge = self.firstUnreadDependency(n);
        while (edge != EDGE_NULL) : (edge = self.edges.items[edge].next_dep) tail = edge;
        return tail;
    }

    fn ensureFrameDedup(self: *ReactiveGraph, n: *const HotNode, cold: *ColdNode) !*DedupTable {
        if (self.frameDedup(cold)) |table| return table;
        const slot = self.dedup_in_use;
        if (slot == DEDUP_NONE) return error.TrackingStackFull;
        const new_slot = slot == self.dedup_pool.items.len;
        var fresh: DedupTable = .{};
        if (new_slot) try self.dedup_pool.ensureUnusedCapacity(self.allocator, 1);
        const table = if (new_slot) &fresh else &self.dedup_pool.items[slot];
        try table.ensureUnusedCapacity(self.allocator, @as(usize, cold.deps_count) + 1);

        var in_prefix = n.deps_tail != EDGE_NULL;
        var edge = n.deps_head;
        while (edge != EDGE_NULL) : (edge = self.edges.items[edge].next_dep) {
            const dep = self.idAt(self.edges.items[edge].dep);
            table.putAssumeCapacity(@bitCast(dep), edge | (if (in_prefix) EDGE_VALIDATED else @as(u32, 0)));
            if (edge == n.deps_tail) in_prefix = false;
        }
        if (new_slot) self.dedup_pool.appendAssumeCapacity(fresh);
        self.dedup_in_use += 1;
        cold.dedup_slot = slot;
        self.active_dedup_frames.items[self.active_dedup_frames.items.len - 1] = slot;
        return &self.dedup_pool.items[slot];
    }

    /// Whether the current reader has already read this source in this run.
    pub fn currentReaderReads(self: *const ReactiveGraph, source_id: NodeId) bool {
        const reader = self.currentTrackingId();
        const r = self.getHotConst(reader) orelse return false;
        if (!self.isAlive(source_id)) return false;
        if (self.frameDedup(&self.cold_nodes.items[reader.index])) |table| {
            const value = table.get(@bitCast(source_id)) orelse return false;
            return value & EDGE_VALIDATED != 0;
        }

        if (r.deps_tail == EDGE_NULL) return false;
        var edge = r.deps_head;
        while (edge != EDGE_NULL) : (edge = self.edges.items[edge].next_dep) {
            if (self.edges.items[edge].dep == source_id.index) return true;
            if (edge == r.deps_tail) break;
        }
        return false;
    }

    fn currentTrackingId(self: *const ReactiveGraph) NodeId {
        if (self.tracking_stack.items.len == 0) return NodeId.NULL;
        return self.tracking_stack.items[self.tracking_stack.items.len - 1];
    }

    fn frameDedup(self: *const ReactiveGraph, n: *const ColdNode) ?*DedupTable {
        const slot = n.dedup_slot;
        return if (slot == DEDUP_NONE) null else &self.dedup_pool.items[slot];
    }

    pub fn pushTracking(self: *ReactiveGraph, id: NodeId) !void {
        // Every recompute pushes a frame and SignalOwner reserves the stack up front, so keep
        // the reservation call off that path.
        const len = self.tracking_stack.items.len;
        if (len >= self.tracking_stack.capacity or len >= self.active_dedup_frames.capacity)
            try self.reserveTrackingCapacity(len + 1);
        self.tracking_stack.appendAssumeCapacity(id);
        self.active_dedup_frames.appendAssumeCapacity(DEDUP_NONE);
    }

    fn popTrackingFrame(self: *ReactiveGraph) ?NodeId {
        const id = self.tracking_stack.pop() orelse return null;
        const slot = self.active_dedup_frames.pop().?;
        if (slot != DEDUP_NONE) {
            std.debug.assert(slot + 1 == self.dedup_in_use);
            self.dedup_in_use -= 1;
            self.dedup_pool.items[slot].clear();
            if (self.getCold(id)) |n| n.dedup_slot = DEDUP_NONE;
        }
        return id;
    }

    pub fn popTracking(self: *ReactiveGraph) void {
        const id = self.popTrackingFrame() orelse return;
        const n = self.getHot(id) orelse return;
        if (self.cold_nodes.items[id.index].capture_depth == 0) n.deps_tail = self.findPhysicalDepsTail(n);
    }

    pub fn beginTracking(self: *ReactiveGraph, id: NodeId) !void {
        const depth = self.tracking_stack.items.len + 1;
        if (depth > std.math.maxInt(u16)) return error.TrackingStackFull;
        try self.pushTracking(id);
        if (!id.isNull() and !id.eq(NodeId.PROBE)) self.advanceNotifyEpoch();
        const n = self.getHot(id) orelse return;
        self.openCapture(id.index, n, depth);
    }

    /// Start capturing `n`'s dependencies in the frame at `depth`. `n` is the live node at
    /// `index`; pushing a tracking frame never moves node storage.
    fn openCapture(self: *ReactiveGraph, index: u32, n: *HotNode, depth: usize) void {
        const cold = &self.cold_nodes.items[index];
        // An effect's initial callback can synchronously dispatch itself. Its
        // reentry guard requests a rerun while the original frame keeps tracking.
        if (cold.capture_depth != 0) return;
        cold.capture_depth = @intCast(depth);
        n.flags.tracking_failed = false;
        n.deps_tail = EDGE_NULL;
    }

    pub fn endTracking(self: *ReactiveGraph, id: NodeId, keep_deps_on_fail: bool) void {
        const depth = self.tracking_stack.items.len;
        const reader = self.popTrackingFrame().?;
        std.debug.assert(reader.eq(id));
        const n = self.getHot(id) orelse return;
        self.closeCapture(id.index, n, depth, keep_deps_on_fail);
    }

    /// Finish the capture opened by `openCapture` once its frame at `depth` is popped. `n` is
    /// the live node at `index`; pruning stale edges never moves node storage.
    fn closeCapture(self: *ReactiveGraph, index: u32, n: *HotNode, depth: usize, keep_deps_on_fail: bool) void {
        const cold = &self.cold_nodes.items[index];
        if (cold.capture_depth != depth) return;
        cold.capture_depth = 0;
        const tracking_failed = n.flags.tracking_failed;
        const unresolved = self.current_frame_outcome != .clean;
        if (tracking_failed and n.flags.kind == .effect) self.rescan_effects = true;
        if (keep_deps_on_fail and (tracking_failed or unresolved)) {
            n.deps_tail = self.findPhysicalDepsTail(n);
            return;
        }

        var stale = self.firstUnreadDependency(n);
        while (stale != EDGE_NULL) {
            const next = self.edges.items[stale].next_dep;
            self.unlinkEdge(stale);
            stale = next;
        }
        if (!tracking_failed and !unresolved) self.advanceNotifyEpoch();
    }

    pub fn untrack(self: *ReactiveGraph, comptime fnRef: anytype, args: anytype) @TypeOf(@call(.auto, fnRef, args)) {
        const prev = self.tracking_enabled;
        self.tracking_enabled = false;
        defer self.tracking_enabled = prev;
        return @call(.auto, fnRef, args);
    }

    // --------
    // Write path
    // --------

    fn advanceNotifyEpoch(self: *ReactiveGraph) void {
        const next = self.notify_epoch +% 1;
        if (next == 0) {
            for (self.cold_nodes.items) |*cold| cold.last_notified_epoch = 0;
            self.notify_epoch = 1;
        } else {
            self.notify_epoch = next;
        }
    }

    /// Mark signal written (caller wrote new value and confirmed inequality).
    pub fn markSignalWritten(self: *ReactiveGraph, id: NodeId) !void {
        const n = self.getHot(id) orelse return;
        std.debug.assert(n.flags.kind == .signal);
        n.version +%= 1;
        self.write_epoch +%= 1;
        if (n.subs_head != EDGE_NULL) {
            const cold = &self.cold_nodes.items[id.index];
            if (cold.last_notified_epoch != self.notify_epoch) {
                self.propagate(id);
                cold.last_notified_epoch = self.notify_epoch;
            }
        }
        if (self.batch_depth == 0) try self.drainPendingEffects();
    }

    fn propagate(self: *ReactiveGraph, source_id: NodeId) void {
        // The direct pass marks each observer once. The indirect pass pushes
        // only on a clean-to-check transition, so no node can be pushed twice.
        std.debug.assert(self.propagation_stack.capacity >= self.slotCount());
        self.propagation_stack.clearRetainingCapacity();

        // Propagation changes node states and queues. Callbacks run after the walk.
        var direct = self.nodeObservers(source_id);
        while (direct.next()) |obs_id| {
            const obs = &self.hot_nodes.items[obs_id.index];
            if (obs.flags.is_running) obs.flags.invalidated_while_running = true;
            if (obs.flags.kind == .effect and !obs.flags.in_pending and
                (obs.flags.state != .dirty or obs.flags.is_running)) self.enqueueEffectAssumeCapacity(obs_id);
            if (obs.flags.state == .dirty) continue;
            obs.flags.state = .dirty;
            if (obs.subs_head != EDGE_NULL) self.propagation_stack.appendAssumeCapacity(obs_id);
        }

        // A hostile/degenerated graph may contain tens of thousands of nodes.
        // Walk it on the pre-reserved heap stack instead of consuming one
        // native stack frame per edge.
        while (self.propagation_stack.pop()) |current_id| {
            var downstream = self.nodeObservers(current_id);
            while (downstream.next()) |obs_id| {
                const obs = &self.hot_nodes.items[obs_id.index];
                if (obs.flags.is_running) obs.flags.invalidated_while_running = true;
                if (obs.flags.kind == .effect and !obs.flags.in_pending and
                    (obs.flags.state == .clean or obs.flags.is_running)) self.enqueueEffectAssumeCapacity(obs_id);
                if (obs.flags.state != .clean) continue;
                obs.flags.state = .check;
                if (obs.subs_head != EDGE_NULL) self.propagation_stack.appendAssumeCapacity(obs_id);
            }
        }
    }

    // --------
    // Read path + pull recomputation
    // --------

    /// Before reading memo: pull to clean state, ensuring latest value.
    pub fn updateIfNecessary(self: *ReactiveGraph, id: NodeId) void {
        _ = self.updateIfNecessaryOutcome(id);
    }

    fn updateIfNecessaryOutcome(self: *ReactiveGraph, id: NodeId) CheckOutcome {
        const n = self.getHot(id) orelse return .clean;
        const outcome: CheckOutcome = pull: {
            if (n.flags.is_running or n.flags.in_check_stack) break :pull .cycle;
            // Reading an already-current value needs no additional callback.
            if (n.flags.state == .clean) return .clean;
            if (self.update_depth >= max_reactive_recursion_depth) {
                reactive_depth_limit_hits +|= 1;
                break :pull .blocked;
            }
            self.update_depth += 1;
            defer self.update_depth -= 1;
            break :pull if (n.flags.state == .dirty) self.recomputeNode(id) else self.driveCheck(id);
        };
        if (self.tracking_stack.items.len == 0) return outcome;
        switch (outcome) {
            .blocked, .rerun => self.current_frame_outcome = .blocked,
            .cycle => if (self.current_frame_outcome == .clean) {
                self.current_frame_outcome = .cycle;
            },
            .clean, .dirty => {},
        }
        return outcome;
    }

    pub fn beginReadScope(self: *ReactiveGraph) CheckOutcome {
        const previous = self.current_frame_outcome;
        self.current_frame_outcome = .clean;
        return previous;
    }

    pub fn finishInitialEffectRun(self: *ReactiveGraph, id: NodeId, previous: CheckOutcome) void {
        const outcome = self.current_frame_outcome;
        self.current_frame_outcome = previous;
        if (outcome == .clean) return;
        const node = self.getHot(id) orelse return;
        node.flags.state = .dirty;
        if (outcome == .blocked and !node.flags.retired) self.rescan_effects = true;
    }

    fn pushCheckFrame(self: *ReactiveGraph, id: NodeId, node: *HotNode) void {
        std.debug.assert(node.flags.kind != .signal and !node.flags.in_check_stack);
        self.check_stack.appendAssumeCapacity(.{
            .node_id = id,
            .edge = node.deps_head,
            .saved_write_epoch = self.write_epoch,
        });
        node.flags.in_check_stack = true;
    }

    fn popCheckFrame(self: *ReactiveGraph, node: ?*HotNode) void {
        _ = self.check_stack.pop().?;
        if (node) |live| {
            live.flags.in_check_stack = false;
        } else {
            self.check_stack_tombstones -= 1;
        }
    }

    fn unwindCheckStack(self: *ReactiveGraph, base_sp: usize) void {
        while (self.check_stack.items.len > base_sp) {
            self.popCheckFrame(self.getHot(self.check_stack.getLast().node_id));
        }
    }

    fn resetCheckCursor(self: *ReactiveGraph, index: u32) void {
        const id = self.idAt(index);
        for (self.check_stack.items) |*frame| {
            if (!frame.node_id.eq(id)) continue;
            frame.edge = self.hot_nodes.items[index].deps_head;
            frame.awaited_src = NodeId.NULL;
            return;
        }
    }

    fn driveCheck(self: *ReactiveGraph, id: NodeId) CheckOutcome {
        const base_sp = self.check_stack.items.len;
        defer self.unwindCheckStack(base_sp);
        self.pushCheckFrame(id, self.getHot(id) orelse return .blocked);

        while (self.check_stack.items.len > base_sp) {
            const frame = &self.check_stack.items[self.check_stack.items.len - 1];
            const current_id = frame.node_id;
            const node = self.getHot(current_id) orelse {
                self.popCheckFrame(null);
                continue;
            };
            switch (node.flags.state) {
                .clean => {
                    self.popCheckFrame(node);
                    continue;
                },
                .dirty => {
                    self.popCheckFrame(node);
                    if (self.recomputePoppedFrame(current_id, base_sp)) |outcome| return outcome;
                    continue;
                },
                .check => {},
            }

            if (!frame.awaited_src.isNull()) {
                if (self.getHot(frame.awaited_src)) |source| {
                    if (source.flags.state != .clean) return .blocked;
                }
                frame.awaited_src = NodeId.NULL;
            }
            if (self.write_epoch != frame.saved_write_epoch) {
                if (frame.restarts_left == 0) return .blocked;
                frame.restarts_left -= 1;
                frame.edge = node.deps_head;
                frame.saved_write_epoch = self.write_epoch;
                continue;
            }

            const edge_id = frame.edge;
            if (edge_id == EDGE_NULL) {
                node.flags.state = .clean;
                self.advanceNotifyEpoch();
                self.popCheckFrame(node);
                continue;
            }
            const edge = self.edges.items[edge_id];
            const source = &self.hot_nodes.items[edge.dep];
            if (source.flags.state != .clean) {
                if (source.flags.is_running or source.flags.in_check_stack) return .cycle;
                const source_id = self.idAt(edge.dep);
                frame.awaited_src = source_id;
                frame.saved_write_epoch = self.write_epoch;
                // A dirty source would be pushed only to be popped and recomputed by the
                // next iteration. Recompute it in place; `frame` is not used afterwards
                // because callbacks can grow the check stack.
                if (source.flags.state == .dirty) {
                    if (self.recomputePoppedFrame(source_id, base_sp)) |outcome| return outcome;
                    continue;
                }
                self.pushCheckFrame(source_id, source);
                continue;
            }
            if (source.version != self.seen_vers.items[edge_id]) {
                // Same as the `.dirty` arm on the next iteration, without re-dispatching.
                node.flags.state = .dirty;
                self.popCheckFrame(node);
                if (self.recomputePoppedFrame(current_id, base_sp)) |outcome| return outcome;
                continue;
            }
            frame.edge = edge.next_dep;
        }
        return if (self.isAlive(id)) .clean else .blocked;
    }

    /// Recompute a dirty node whose check frame is already off the stack. Returns the pass
    /// outcome when the pass must end, null when the parent frame continues.
    fn recomputePoppedFrame(self: *ReactiveGraph, id: NodeId, base_sp: usize) ?CheckOutcome {
        const outcome = self.recomputeNode(id);
        if (self.check_stack.items.len == base_sp) return outcome;
        if (self.isAlive(id)) {
            if (outcome == .cycle) return .cycle;
            // If topology edits cleared the awaited source or a write
            // promoted the parent to dirty, the check below won't see
            // the failed child. End the pass here in those cases.
            const parent = self.check_stack.items[self.check_stack.items.len - 1];
            if ((outcome == .blocked or outcome == .rerun) and
                (parent.awaited_src.isNull() or self.nodeState(parent.node_id) != .check)) return .blocked;
        }
        return null;
    }

    fn recomputeNode(self: *ReactiveGraph, id: NodeId) CheckOutcome {
        const n = self.getHot(id) orelse return .blocked;
        if (n.flags.is_running) return .cycle;
        if (self.tracking_stack.items.len >= max_reactive_recursion_depth) {
            reactive_depth_limit_hits +|= 1;
            return .blocked;
        }
        const cold = &self.cold_nodes.items[id.index];
        const recompute = cold.recompute orelse return .blocked;
        const ctx = cold.recompute_ctx orelse return .blocked;

        n.flags.is_running = true;
        n.flags.invalidated_while_running = false;
        // Cleared below once the callback has returned and the node is known to be live.
        var clear_running = true;
        defer if (clear_running) {
            if (self.getHot(id)) |node| node.flags.is_running = false;
        };

        var node: *HotNode = undefined;
        const read_outcome = capture: {
            const previous = self.beginReadScope();
            defer self.current_frame_outcome = previous;
            // beginTracking/endTracking inlined around a node already known to be live, which
            // drops their repeated liveness lookups from every recompute. The depth limit
            // above keeps the frame index within u16.
            const depth = self.tracking_stack.items.len + 1;
            self.pushTracking(id) catch |err| {
                reactive_tracking_failures +|= 1;
                self.markTrackingFailedDirty(id);
                if (!suppress_reactive_error_log) {
                    std.log.scoped(.zenit_reactive).err(
                        "beginTracking failed ({s}) for node {d}: recompute skipped, value stays stale",
                        .{ @errorName(err), id.index },
                    );
                }
                return .blocked;
            };
            self.advanceNotifyEpoch();
            self.openCapture(id.index, n, depth);

            const value_changed = recompute(ctx);
            const end_depth = self.tracking_stack.items.len;
            const reader = self.popTrackingFrame().?;
            std.debug.assert(reader.eq(id));
            // The callback may have destroyed the node. From here until the rerun drain
            // below no callback runs, so `node` stays valid.
            node = self.getHot(id) orelse return .blocked;
            if (node.flags.kind == .memo and value_changed) node.flags.pending_version_bump = true;
            self.closeCapture(id.index, node, end_depth, true);
            break :capture self.current_frame_outcome;
        };
        node.flags.is_running = false;
        clear_running = false;

        if (node.flags.tracking_failed or read_outcome != .clean) {
            node.flags.state = .dirty;
            return if (node.flags.tracking_failed) .blocked else read_outcome;
        }
        if (node.flags.pending_version_bump) {
            node.version +%= 1;
            node.flags.pending_version_bump = false;
        }
        if (node.flags.invalidated_while_running) {
            node.flags.invalidated_while_running = false;
            node.flags.state = .dirty;
            if (node.flags.kind == .effect and !node.flags.retired) {
                // A synchronous write outside a flush may have drained this ID
                // while it was still running. Restore its queue entry if needed.
                if (!node.flags.in_pending) self.enqueueEffectAssumeCapacity(id);
                if (!self.flushing and self.batch_depth == 0) {
                    self.drainPendingEffects() catch |err| {
                        if (!suppress_reactive_error_log) std.log.scoped(.zenit_reactive).err(
                            "effect rerun drain failed: {s}",
                            .{@errorName(err)},
                        );
                    };
                    return if (self.nodeState(id) == .clean) .dirty else .blocked;
                }
                return .rerun;
            }
            return .blocked;
        }
        node.flags.state = .clean;
        self.advanceNotifyEpoch();
        return .dirty;
    }

    // ------------------------------------------------------------------------
    // Batch / flush
    // ------------------------------------------------------------------------

    pub fn beginBatch(self: *ReactiveGraph) void {
        self.batch_depth += 1;
    }

    pub fn endBatch(self: *ReactiveGraph) !void {
        std.debug.assert(self.batch_depth > 0);
        self.batch_depth -= 1;
        if (self.batch_depth == 0) {
            try self.drainPendingEffects();
        }
    }

    fn enqueueEffectAssumeCapacity(self: *ReactiveGraph, id: NodeId) void {
        const hot = &self.hot_nodes.items[id.index];
        std.debug.assert(hot.flags.kind == .effect and !hot.flags.in_pending);
        std.debug.assert(self.pending_effects.items.len < self.pending_effects.capacity);
        hot.flags.in_pending = true;
        const key = self.drainKey(id.index);
        if (self.pending_effects.items.len == 0) {
            self.first_pending_key = key;
            self.min_pending_key = key;
            self.pending_needs_sort = false;
        } else {
            self.min_pending_key = @min(self.min_pending_key, key);
            if (!self.pending_needs_sort and key != self.first_pending_key) self.pending_needs_sort = true;
        }
        self.pending_effects.appendAssumeCapacity(id);
    }

    fn isEffectQueued(self: *const ReactiveGraph, id: NodeId) bool {
        return (self.getHotConst(id) orelse return false).flags.in_pending;
    }

    fn resetPendingQueueState(self: *ReactiveGraph) void {
        self.pending_tombstones = 0;
        self.min_pending_key = std.math.maxInt(u64);
        self.first_pending_key = 0;
        self.pending_needs_sort = false;
    }

    fn clearPendingQueue(self: *ReactiveGraph) void {
        for (self.pending_effects.items) |id| {
            if (self.getHot(id)) |hot| hot.flags.in_pending = false;
        }
        self.resetPendingQueueState();
        self.pending_effects.clearRetainingCapacity();
    }

    fn clearDrainBuffer(self: *ReactiveGraph) void {
        for (self.drain_buffer.items) |id| {
            if (self.getHot(id)) |hot| hot.flags.in_drain_buffer = false;
        }
        self.drain_buffer_needs_resort = false;
        self.drain_buffer.clearRetainingCapacity();
    }

    fn removePendingEffect(self: *ReactiveGraph, index: usize) void {
        const id = self.pending_effects.swapRemove(index);
        if (self.getHot(id)) |hot| {
            hot.flags.in_pending = false;
        } else {
            self.pending_tombstones -= 1;
        }
    }

    fn refreshMinPendingKey(self: *ReactiveGraph) void {
        self.min_pending_key = std.math.maxInt(u64);
        for (self.pending_effects.items) |id| {
            if (self.isPendingEffectRunnable(id))
                self.min_pending_key = @min(self.min_pending_key, self.drainKey(id.index));
        }
    }

    fn effectDepthChanged(self: *ReactiveGraph, index: usize) void {
        const flags = self.hot_nodes.items[index].flags;
        if (flags.in_pending) {
            self.pending_needs_sort = true;
            self.min_pending_key = @min(self.min_pending_key, self.drainKey(index));
        }
        if (flags.in_drain_buffer) {
            self.drain_buffer_needs_resort = true;
        }
    }

    fn isPendingEffectRunnable(self: *const ReactiveGraph, id: NodeId) bool {
        const n = self.getHotConst(id) orelse return false;
        return n.flags.kind == .effect and n.flags.state != .clean and !n.flags.retired;
    }

    fn shouldPreemptDrain(self: *const ReactiveGraph, tail: []const NodeId) bool {
        for (tail) |id| {
            if (!self.isPendingEffectRunnable(id)) continue;
            return self.drain_buffer_needs_resort or self.min_pending_key < self.drainKey(id.index);
        }
        return false;
    }

    fn mergeDrainTail(self: *ReactiveGraph, tail: []const NodeId) void {
        // A live effect already queued by a callback occupies its reserved entry.
        for (tail) |id| {
            if (self.isPendingEffectRunnable(id) and !self.isEffectQueued(id)) self.enqueueEffectAssumeCapacity(id);
        }
    }

    /// Drain sorted by ownership depth, then topological depth.
    ///
    /// Ownership first: a list / branch effect and an effect inside one of its rows / branches
    /// can depend on the same signal at the same topological depth (`{for (items(vm)) |row|
    /// <text>{name(vm, row.i)}</text>}` reads `vm.page` in both). Run by topological depth
    /// alone, the row's text could go first and evaluate the new page with an index that page
    /// does not have, although the reconcile about to run removes the row.
    /// Every effect a control-flow effect can dispose lives in a descendant scope, so running
    /// shallower owners first lets the structure settle before its contents; a removed row's
    /// effects are destroyed (or retired, when disposal is deferred) and skipped. Effects are
    /// leaves that pull memos on read, so their relative order is otherwise not observable
    /// beyond the order in which their writes happen.
    fn drainPendingEffects(self: *ReactiveGraph) !void {
        if (self.flushing) return;
        self.flushing = true;
        defer self.flushing = false;
        errdefer self.clearDrainBuffer();
        // Writes can start a drain inside a memo or effect callback. Scheduler
        // outcomes belong to the drain, not to that callback's reads.
        const previous = self.beginReadScope();
        defer self.current_frame_outcome = previous;

        if (self.rescan_effects) try self.drainUnqueuedEffects();

        // Prevent iteration runaway: dynamic deps may introduce new dirty effects after
        // effect runs. Legal; we run by tier until queue stabilizes.
        var rounds: u32 = 0;
        var preempts: usize = 0;
        const max_preempts = max_drain_rounds + self.slotCount() * 2;

        // Double-buffer swap replaces alloc + memcpy + clear. pending_effects and drain_buffer
        // swap; after drain, pending_effects clears. Saves ~8KB alloc/free/memcpy per loop at 1k
        // fanout.
        while (self.pending_effects.items.len > 0) {
            if (rounds >= max_drain_rounds) return error.ReactivePropagationDidNotConverge;

            if (self.pending_needs_sort and self.pending_effects.items.len > 1) {
                std.mem.sort(NodeId, self.pending_effects.items, self, sortByDepth);
            }

            std.mem.swap(std.ArrayListUnmanaged(NodeId), &self.pending_effects, &self.drain_buffer);
            for (self.drain_buffer.items) |id| {
                if (self.getHot(id)) |hot| {
                    hot.flags.in_pending = false;
                    hot.flags.in_drain_buffer = true;
                }
            }
            self.resetPendingQueueState();

            // Read by index and fetch the tail after the callback. Creating
            // graph nodes can move the buffer while an effect runs.
            var did_preempt = false;
            var drained: usize = 0;
            while (drained < self.drain_buffer.items.len) : (drained += 1) {
                const id = self.drain_buffer.items[drained];
                if (self.getHot(id)) |hot| hot.flags.in_drain_buffer = false;
                if (!self.isPendingEffectRunnable(id)) continue;
                const outcome = self.updateIfNecessaryOutcome(id);
                if (outcome == .blocked and self.isPendingEffectRunnable(id))
                    self.rescan_effects = true;

                if (drained + 1 < self.drain_buffer.items.len and
                    (self.drain_buffer_needs_resort or self.pending_effects.items.len != 0))
                {
                    const tail = self.drain_buffer.items[drained + 1 ..];
                    if (self.shouldPreemptDrain(tail)) {
                        self.mergeDrainTail(tail);
                        did_preempt = true;
                        break;
                    }
                }
            }
            self.clearDrainBuffer();
            if (did_preempt) {
                preempts += 1;
                if (preempts >= max_preempts) return error.ReactivePropagationDidNotConverge;
            } else {
                rounds += 1;
            }
            if (self.rescan_effects) try self.drainUnqueuedEffects();
        }
    }

    const DrainCandidate = struct {
        id: NodeId,
        key: u64,

        fn precedes(a: DrainCandidate, b: DrainCandidate) bool {
            return a.key < b.key or (a.key == b.key and a.id.index < b.id.index);
        }
    };

    /// Rare OOM recovery path. Per-node attempts let unvisited effects change
    /// depth freely while callbacks can queue additional runs in drain order.
    fn drainUnqueuedEffects(self: *ReactiveGraph) !void {
        self.rescan_effects = false;
        self.clearPendingQueue();
        self.drain_buffer_needs_resort = false;
        defer {
            self.drain_buffer_needs_resort = false;
            for (self.hot_nodes.items) |*node| node.flags.recovery_attempt = .unvisited;
        }
        var reruns: usize = 0;
        const max_reruns = max_drain_rounds + self.slotCount() * 2;
        while (true) {
            var best: ?DrainCandidate = null;
            for (self.hot_nodes.items, 0..) |node, index| {
                const flags = node.flags;
                if (flags.recovery_attempt != .unvisited or flags.is_running) continue;
                const id = self.idAt(index);
                if (!self.isPendingEffectRunnable(id)) continue;
                const candidate: DrainCandidate = .{ .id = id, .key = self.drainKey(index) };
                if (best == null or candidate.precedes(best.?)) best = candidate;
            }
            var queued_index: ?usize = null;
            var i: usize = 0;
            while (i < self.pending_effects.items.len) {
                const id = self.pending_effects.items[i];
                if (!self.isPendingEffectRunnable(id)) {
                    self.removePendingEffect(i);
                    continue;
                }
                const flags = self.getHot(id).?.flags;
                if (flags.is_running or flags.recovery_attempt == .blocked or flags.recovery_attempt == .cycle) {
                    self.removePendingEffect(i);
                    continue;
                }
                const candidate: DrainCandidate = .{ .id = id, .key = self.drainKey(id.index) };
                if (best == null or candidate.precedes(best.?) or id.eq(best.?.id)) {
                    best = candidate;
                    queued_index = i;
                }
                i += 1;
            }
            const id = (best orelse break).id;
            if (queued_index) |index| self.removePendingEffect(index);
            self.refreshMinPendingKey();
            if (self.getHot(id).?.flags.recovery_attempt != .unvisited) {
                reruns += 1;
                if (reruns >= max_reruns) {
                    self.rescan_effects = true;
                    return error.ReactivePropagationDidNotConverge;
                }
            }
            const outcome = self.updateIfNecessaryOutcome(id);
            if (self.getHot(id)) |node| {
                node.flags.recovery_attempt = switch (outcome) {
                    .clean, .dirty, .rerun => .attempted,
                    .blocked => .blocked,
                    .cycle => .cycle,
                };
            }
        }
        self.clearPendingQueue();
        for (self.hot_nodes.items, 0..) |node, index| {
            const flags = node.flags;
            if (flags.is_running or !self.isPendingEffectRunnable(self.idAt(index))) continue;
            if (flags.tracking_failed or flags.recovery_attempt == .blocked or
                (self.rescan_effects and flags.recovery_attempt != .cycle))
            {
                self.rescan_effects = true;
                return error.OutOfMemory;
            }
        }
        self.rescan_effects = false;
    }

    /// Drain order: ownership depth, then topological depth (see drainPendingEffects).
    fn drainKey(self: *const ReactiveGraph, index: usize) u64 {
        return (@as(u64, self.cold_nodes.items[index].owner_depth) << 32) | self.hot_nodes.items[index].depth;
    }

    fn sortByDepth(self: *ReactiveGraph, a: NodeId, b: NodeId) bool {
        const an = if (a.index < self.slotCount()) self.drainKey(a.index) else 0;
        const bn = if (b.index < self.slotCount()) self.drainKey(b.index) else 0;
        return an < bn;
    }

    // ------------------------------------------------------------------------
    // Devtools
    // ------------------------------------------------------------------------

    pub fn dumpGraph(self: *ReactiveGraph, w: anytype) !void {
        try w.print("== ReactiveGraph: {d} nodes, batch_depth={d} ==\n", .{ self.slotCount(), self.batch_depth });
        for (self.hot_nodes.items, 0..) |n, i| {
            if (!n.flags.alive) continue;
            const cold = &self.cold_nodes.items[i];
            try w.print("  [{d:>4}] kind={s:<6} state={s:<5} ver={d:<4} depth={d:<3} sources={d} observers={d}\n", .{
                i,
                @tagName(n.flags.kind),
                @tagName(n.flags.state),
                n.version,
                n.depth,
                cold.deps_count,
                cold.subs_count,
            });
        }
    }

    /// Count live nodes by kind (baseline measurement / debugging).
    pub fn countByKind(self: *const ReactiveGraph) std.EnumArray(NodeKind, usize) {
        var out: std.EnumArray(NodeKind, usize) = undefined;
        inline for (std.enums.values(NodeKind)) |kind| {
            out.set(kind, self.kind_counts[@backingInt(kind)]);
        }
        return out;
    }

    pub fn nodeCount(self: *const ReactiveGraph) usize {
        return @as(usize, self.kind_counts[0]) + self.kind_counts[1] + self.kind_counts[2];
    }
};

// ============================================================================
// Tests
// ============================================================================

test "ReactiveGraph: basic signal create + write" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const s = try g.createSignal();
    try testing.expectEqual(NodeKind.signal, g.nodeKind(s).?);
    try testing.expectEqual(NodeState.clean, g.nodeState(s).?);

    try g.markSignalWritten(s);
    try testing.expectEqual(@as(u64, 2), g.nodeVersion(s).?);
}

test "NodeId is exactly 4 bytes" {
    try testing.expectEqual(@as(usize, 4), @sizeOf(NodeId));
}

// ----- Diamond glitch test -----
//
//      A (signal)
//     / \
//    B   C
//   memo memo
//    \ /
//     D (effect)
//
// After writing A, D's recompute must read B and C both updated to
// latest values per new A.
const DiamondCtx = struct {
    g: *ReactiveGraph,
    a_id: NodeId,
    b_id: NodeId = .{ .index = 0, .generation = 0 },
    c_id: NodeId = .{ .index = 0, .generation = 0 },
    a_value: i32 = 0,
    b_value: i32 = 0,
    c_value: i32 = 0,
    d_observed: struct { b: i32, c: i32 } = .{ .b = 0, .c = 0 },
    d_run_count: u32 = 0,
};

fn computeB(ctx: *anyopaque) bool {
    const c: *DiamondCtx = @ptrCast(@alignCast(ctx));
    c.g.trackRead(c.a_id) catch {};
    const new_b = c.a_value * 10;
    const changed = c.b_value != new_b;
    c.b_value = new_b;
    return changed;
}

fn computeC(ctx: *anyopaque) bool {
    const c: *DiamondCtx = @ptrCast(@alignCast(ctx));
    c.g.trackRead(c.a_id) catch {};
    const new_c = c.a_value + 100;
    const changed = c.c_value != new_c;
    c.c_value = new_c;
    return changed;
}

fn observeD(ctx: *anyopaque) bool {
    const c: *DiamondCtx = @ptrCast(@alignCast(ctx));
    // Simulate Memo facade's get: updateIfNecessary, then trackRead, then read cache.
    c.g.updateIfNecessary(c.b_id);
    c.g.updateIfNecessary(c.c_id);
    c.g.trackRead(c.b_id) catch {};
    c.g.trackRead(c.c_id) catch {};
    c.d_observed = .{ .b = c.b_value, .c = c.c_value };
    c.d_run_count += 1;
    return false;
}

test "Diamond glitch freedom: D sees consistent B/C after A change" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    var ctx = DiamondCtx{
        .g = &g,
        .a_id = try g.createSignal(),
    };
    ctx.b_id = try g.createMemo(&computeB, &ctx);
    ctx.c_id = try g.createMemo(&computeC, &ctx);

    // First run: let D run once to establish dependency.
    _ = try g.createEffect(&observeD, &ctx);
    try testing.expectEqual(@as(u32, 1), ctx.d_run_count);
    try testing.expectEqual(@as(i32, 0), ctx.d_observed.b);
    try testing.expectEqual(@as(i32, 100), ctx.d_observed.c);

    // Write A: D should run once (not twice), seeing b=50, c=105.
    ctx.a_value = 5;
    try g.markSignalWritten(ctx.a_id);

    try testing.expectEqual(@as(u32, 2), ctx.d_run_count);
    try testing.expectEqual(@as(i32, 50), ctx.d_observed.b);
    try testing.expectEqual(@as(i32, 105), ctx.d_observed.c);
}

test "ReactiveGraph: memo lazy — not computed until read" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const a_id = try g.createSignal();
    const Ctx = struct {
        g: *ReactiveGraph,
        a_id: NodeId,
        compute_count: u32 = 0,
    };
    var ctx = Ctx{ .g = &g, .a_id = a_id };

    const computeM = struct {
        fn cb(opaque_ctx: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(opaque_ctx));
            c.g.trackRead(c.a_id) catch {};
            c.compute_count += 1;
            return false;
        }
    }.cb;

    const m_id = try g.createMemo(&computeM, &ctx);
    // Memo should not compute immediately after creation.
    try testing.expectEqual(@as(u32, 0), ctx.compute_count);

    // First updateIfNecessary triggers computation.
    g.updateIfNecessary(m_id);
    try testing.expectEqual(@as(u32, 1), ctx.compute_count);

    // Second update skips (state=clean).
    g.updateIfNecessary(m_id);
    try testing.expectEqual(@as(u32, 1), ctx.compute_count);

    // After write a, update recomputes.
    try g.markSignalWritten(a_id);
    g.updateIfNecessary(m_id);
    try testing.expectEqual(@as(u32, 2), ctx.compute_count);
}

test "ReactiveGraph: batch coalesces multiple writes" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const Ctx = struct {
        g: *ReactiveGraph,
        a_id: NodeId,
        b_id: NodeId,
        run_count: u32 = 0,
    };
    var ctx: Ctx = undefined;
    ctx.g = &g;
    ctx.a_id = try g.createSignal();
    ctx.b_id = try g.createSignal();
    ctx.run_count = 0;

    const eff = struct {
        fn cb(opaque_ctx: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(opaque_ctx));
            c.g.trackRead(c.a_id) catch {};
            c.g.trackRead(c.b_id) catch {};
            c.run_count += 1;
            return false;
        }
    }.cb;

    _ = try g.createEffect(&eff, &ctx);
    try testing.expectEqual(@as(u32, 1), ctx.run_count);

    // No batch: two sets -> two effects.
    try g.markSignalWritten(ctx.a_id);
    try g.markSignalWritten(ctx.b_id);
    try testing.expectEqual(@as(u32, 3), ctx.run_count);

    // Batch: two sets -> one effect.
    g.beginBatch();
    try g.markSignalWritten(ctx.a_id);
    try g.markSignalWritten(ctx.b_id);
    try g.endBatch();
    try testing.expectEqual(@as(u32, 4), ctx.run_count);
}

test "ReactiveGraph: destroy removes from graph" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const a = try g.createSignal();
    try testing.expect(g.isAlive(a));
    g.destroyNode(a);
    try testing.expect(!g.isAlive(a));
}

test "ReactiveGraph: dumpGraph produces output" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    _ = try g.createSignal();
    _ = try g.createSignal();

    var buf: [256]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buf);
    try g.dumpGraph(&writer);
    const out = writer.buffered();
    try testing.expect(std.mem.indexOf(u8, out, "ReactiveGraph") != null);
    try testing.expect(std.mem.indexOf(u8, out, "signal") != null);
}

// ----- compile-time hygiene -----
test "eqlValue is reachable from graph context" {
    try testing.expect(eqlValue(i32, 42, 42));
}

// ----- OOM self-healing -----
//
// std.testing.FailingAllocator fails permanently once fail_index is hit, so it cannot model
// 'transient OOM then recovery'. Use a one-shot allocator: armed mode fails exactly once.
const OneShotFailingAllocator = struct {
    backing: std.mem.Allocator,
    armed: bool = false,

    fn allocator(self: *OneShotFailingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    const vtable = std.mem.Allocator.VTable{
        .alloc = allocImpl,
        .resize = resizeImpl,
        .remap = remapImpl,
        .free = freeImpl,
    };

    fn allocImpl(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *OneShotFailingAllocator = @ptrCast(@alignCast(ctx));
        if (self.armed) {
            self.armed = false;
            return null;
        }
        return self.backing.rawAlloc(len, alignment, ret_addr);
    }
    fn resizeImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *OneShotFailingAllocator = @ptrCast(@alignCast(ctx));
        return self.backing.rawResize(memory, alignment, new_len, ret_addr);
    }
    fn remapImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *OneShotFailingAllocator = @ptrCast(@alignCast(ctx));
        if (self.armed) {
            self.armed = false;
            return null;
        }
        return self.backing.rawRemap(memory, alignment, new_len, ret_addr);
    }
    fn freeImpl(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *OneShotFailingAllocator = @ptrCast(@alignCast(ctx));
        self.backing.rawFree(memory, alignment, ret_addr);
    }
};

test "signal write notifies every observer without allocating, even when every allocation fails" {
    // Signal.set cannot report an error: a write used to allocate its propagation worklist
    // and effect queue entries, and on failure the committed value's observers only caught up
    // on some later write. Node creation now reserves that capacity.
    var failing = std.testing.FailingAllocator.init(testing.allocator, .{});
    var g = ReactiveGraph.init(failing.allocator());
    defer g.deinit();

    const source = try g.createSignal();
    const Ctx = struct { graph: *ReactiveGraph, source: NodeId, runs: usize = 0 };
    const callback = struct {
        fn run(raw: *anyopaque) bool {
            const ctx: *Ctx = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            ctx.graph.trackRead(ctx.source) catch {};
            return false;
        }
    }.run;
    var first = Ctx{ .graph = &g, .source = source };
    var tail = Ctx{ .graph = &g, .source = source };
    _ = try g.createEffect(&callback, &first);
    _ = try g.createEffect(&callback, &tail);
    const memo = try g.createMemo(&struct {
        fn recompute(_: *anyopaque) bool {
            return true;
        }
    }.recompute, &first);
    try g.addEdge(memo, source);

    failing.fail_index = failing.alloc_index;
    failing.resize_fail_index = failing.resize_index;
    for (0..3) |round| {
        try g.markSignalWritten(source);
        try testing.expectEqual(round + 2, first.runs);
        try testing.expectEqual(round + 2, tail.runs);
        try testing.expect(g.nodeState(memo).? != .clean);
    }
    try testing.expect(!failing.has_induced_failure);
    try testing.expect(!g.rescan_effects);
}

test "allocation campaign: node creation commits both tables only after all reservations succeed" {
    // Fail each reservation independently: the node tables, the free list,
    // and four notification and validation buffers.
    for (0..7) |step| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = step });
        var g = ReactiveGraph.init(failing.allocator());
        defer g.deinit();

        try testing.expectError(error.OutOfMemory, g.createNodeRaw(.effect, unchangedMemo, &g));
        try testing.expect(failing.has_induced_failure);
        try testing.expectEqual(0, g.slotCount());
        try testing.expectEqual(g.slotCount(), g.cold_nodes.items.len);
        try testing.expectEqual(0, g.free_list.items.len);
        try testing.expectEqual(0, g.nodeCount());
        try expectKindCounts(&g);

        failing.fail_index = std.math.maxInt(usize);
        const id = try g.createNodeRaw(.effect, unchangedMemo, &g);
        try testing.expectEqual(1, g.slotCount());
        try testing.expectEqual(g.slotCount(), g.cold_nodes.items.len);
        try testing.expect(g.free_list.capacity >= g.slotCount());
        try testing.expect(g.propagation_stack.capacity >= g.slotCount());
        try testing.expect(g.pending_effects.capacity >= g.slotCount());
        try testing.expect(g.drain_buffer.capacity >= g.slotCount());
        try testing.expect(g.check_stack.capacity >= g.slotCount());
        try testing.expectEqual(1, g.nodeCount());
        try expectKindCounts(&g);

        failing.fail_index = failing.alloc_index;
        failing.resize_fail_index = failing.resize_index;
        failing.has_induced_failure = false;
        g.destroyNode(id);
        try testing.expect(!failing.has_induced_failure);
        try testing.expectEqual(0, g.nodeCount());
        try testing.expectEqual(1, g.free_list.items.len);
        try expectKindCounts(&g);
    }
}

test "allocation campaign: signal slots reserve derived worklists only when reused by a computation" {
    for (0..3) |step| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        var g = ReactiveGraph.init(failing.allocator());
        defer g.deinit();

        const signal_count = 512;
        for (1..signal_count) |_| _ = try g.createSignal();
        const signal = try g.createSignal();
        try g.reserveStyleNotification();
        try testing.expectEqual(0, g.check_stack.capacity);
        try testing.expectEqual(0, g.pending_effects.capacity);
        try testing.expectEqual(0, g.drain_buffer.capacity);
        g.destroyNode(signal);

        failing.fail_index = failing.alloc_index + step;
        try testing.expectError(error.OutOfMemory, g.createNodeRaw(.effect, unchangedMemo, &g));
        try testing.expect(failing.has_induced_failure);
        try testing.expectEqual(signal_count, g.slotCount());
        try testing.expectEqualSlices(u24, &.{signal.index}, g.free_list.items);
        try testing.expectEqual(signal.generation, g.idAt(signal.index).generation);
        try testing.expect(!g.isAlive(signal));
        try expectKindCounts(&g);

        failing.fail_index = std.math.maxInt(usize);
        const effect = try g.createNodeRaw(.effect, unchangedMemo, &g);
        try testing.expectEqual(signal.index, effect.index);
        try testing.expectEqual(signal.generation + 1, effect.generation);
        try testing.expectEqual(0, g.free_list.items.len);
        try testing.expect(g.check_stack.capacity < g.slotCount());
        try testing.expect(g.pending_effects.capacity < g.slotCount());
        try testing.expect(g.drain_buffer.capacity < g.slotCount());
        try expectKindCounts(&g);
    }
}

test "allocation campaign: batch slot churn reserves a queue entry per tombstone" {
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    var g = ReactiveGraph.init(failing.allocator());
    defer g.deinit();
    const source = try g.createSignal();
    try g.reserveTrackingCapacity(1);
    try g.pending_effects.ensureTotalCapacityPrecise(g.allocator, 1);
    try g.drain_buffer.ensureTotalCapacityPrecise(g.allocator, 1);
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        runs: usize = 0,

        fn observe(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.source) catch unreachable;
            ctx.runs += 1;
            return false;
        }
    };
    var contexts: [32]Context = undefined;
    var id = NodeId.NULL;
    g.beginBatch();
    for (&contexts, 0..) |*ctx, i| {
        ctx.* = .{ .graph = &g, .source = source };
        const previous = id;
        id = try g.createNodeRaw(.effect, Context.observe, ctx);
        if (i != 0) {
            try testing.expectEqual(previous.index, id.index);
            try testing.expect(!g.isEffectQueued(previous));
        }
        try g.addEdge(id, source);
        try testing.expectEqual(i, g.pending_tombstones);
        try testing.expect(g.pending_effects.capacity >= i + 1);
        try testing.expect(g.drain_buffer.capacity >= i + 1);

        failing.fail_index = failing.alloc_index;
        failing.resize_fail_index = failing.resize_index;
        try g.markSignalWritten(source);
        try testing.expect(!failing.has_induced_failure);
        try testing.expectEqual(i + 1, g.pending_effects.items.len);
        try testing.expect(g.isEffectQueued(id));
        try testing.expectEqual(0, ctx.runs);
        if (i == contexts.len - 1) break;
        g.destroyNode(id);
        try testing.expectEqual(i + 1, g.pending_tombstones);
        failing.fail_index = std.math.maxInt(usize);
        failing.resize_fail_index = std.math.maxInt(usize);
    }
    try testing.expectEqual(2, g.slotCount());
    try testing.expectEqual(31, g.pending_tombstones);
    try g.endBatch();
    try testing.expect(!failing.has_induced_failure);
    for (contexts[0 .. contexts.len - 1]) |ctx| try testing.expectEqual(0, ctx.runs);
    try testing.expectEqual(1, contexts[contexts.len - 1].runs);
    try testing.expect(!g.isEffectQueued(id));
    try testing.expectEqual(0, g.pending_tombstones);
    try testing.expectEqual(0, g.pending_effects.items.len);
}

test "successive signal writes notify again after callbacks and batched memo pulls" {
    const Signal = @import("signal.zig").Signal(u8);
    const Memo = @import("memo.zig").Memo(u8);
    const owner = try @import("owner.zig").SignalOwner.init(testing.allocator);
    defer owner.deinit();
    const scope = try @import("scope.zig").Scope.init(testing.allocator, null, owner);
    defer scope.dispose();
    const g = &owner.graph;
    const Context = struct {
        input: *Signal,
        memo: ?*Memo = null,
        runs: usize = 0,
        seen: u8 = 0,

        fn observe(ctx: *@This()) void {
            ctx.runs += 1;
            ctx.seen = if (ctx.memo) |memo| memo.get() else ctx.input.get();
        }
    };
    const direct = try scope.createSignal(u8, 0);
    var direct_ctx: Context = .{ .input = direct };
    try scope.createEffect(&direct_ctx, Context.observe);
    for (1..4) |value| {
        direct.set(@intCast(value));
        try testing.expectEqual(value + 1, direct_ctx.runs);
        try testing.expectEqual(@as(u8, @intCast(value)), direct_ctx.seen);
    }

    const input = try scope.createSignal(u8, 0);
    const memo = try scope.createMemo(u8, input, Signal.get);
    var memo_ctx: Context = .{ .input = input, .memo = memo };
    try scope.createEffect(&memo_ctx, Context.observe);
    const source_id: NodeId = @bitCast(input.base.graph_node_raw);
    const memo_id: NodeId = @bitCast(memo.graph_node_raw);
    g.beginBatch();
    input.set(1);
    const first_epoch = g.notify_epoch;
    const first_version = g.nodeVersion(source_id).?;
    try testing.expectEqual(first_epoch, g.cold_nodes.items[source_id.index].last_notified_epoch);
    input.set(2);
    try testing.expectEqual(first_epoch, g.notify_epoch);
    try testing.expectEqual(first_version + 1, g.nodeVersion(source_id).?);
    try testing.expectEqual(1, g.pending_effects.items.len);
    try testing.expectEqual(2, memo.peek());
    try testing.expectEqual(.clean, g.nodeState(memo_id).?);
    try testing.expect(g.notify_epoch != first_epoch);
    input.set(3);
    try testing.expectEqual(.dirty, g.nodeState(memo_id).?);
    try testing.expectEqual(g.notify_epoch, g.cold_nodes.items[source_id.index].last_notified_epoch);
    try testing.expectEqual(1, g.pending_effects.items.len);
    try testing.expectEqual(1, memo_ctx.runs);
    try g.endBatch();
    try testing.expectEqual(2, memo_ctx.runs);
    try testing.expectEqual(3, memo_ctx.seen);
}

test "notification epoch wrap clears a dormant signal's old epoch-one stamp" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const dormant = try g.createSignal();
    const effect = try g.createNodeRaw(.effect, unchangedMemo, &g);
    try g.addEdge(effect, dormant);
    g.cold_nodes.items[dormant.index].last_notified_epoch = 1;
    g.notify_epoch = std.math.maxInt(u32);

    try g.beginTracking(effect);
    try testing.expectEqual(1, g.notify_epoch);
    try testing.expectEqual(0, g.cold_nodes.items[dormant.index].last_notified_epoch);
    g.beginBatch();
    try g.trackRead(dormant);
    try g.markSignalWritten(dormant);
    try testing.expectEqual(1, g.cold_nodes.items[dormant.index].last_notified_epoch);
    try testing.expectEqual(.dirty, g.nodeState(effect).?);
    try testing.expect(g.isEffectQueued(effect));
    g.endTracking(effect, true);
    try testing.expectEqual(2, g.notify_epoch);
    try g.endBatch();
}

test "new edges invalidate a signal notification before the next batched write" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const source = try g.createSignal();
    const first = try g.createNodeRaw(.effect, unchangedMemo, &g);
    try g.addEdge(first, source);
    g.beginBatch();
    try g.markSignalWritten(source);
    const stamped_epoch = g.notify_epoch;
    const added = try g.createNodeRaw(.effect, unchangedMemo, &g);
    try g.addEdge(added, source);
    try testing.expectEqual(stamped_epoch + 1, g.notify_epoch);
    try g.markSignalWritten(source);
    try testing.expect(g.isEffectQueued(first));
    try testing.expect(g.isEffectQueued(added));
    try g.endBatch();
}

test "a version check publishing clean state advances the notification epoch without a callback" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        input: NodeId,
        runs: usize = 0,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.input) catch unreachable;
            ctx.runs += 1;
            return false;
        }
    };
    var inner_ctx: Context = .{ .graph = &g, .input = try g.createSignal() };
    var outer_ctx: Context = .{ .graph = &g, .input = try g.createMemo(Context.compute, &inner_ctx) };
    const outer = try g.createMemo(Context.compute, &outer_ctx);
    g.updateIfNecessary(outer_ctx.input);
    g.updateIfNecessary(outer);
    g.beginBatch();
    try g.markSignalWritten(inner_ctx.input);
    g.updateIfNecessary(outer_ctx.input);
    try testing.expectEqual(.check, g.nodeState(outer).?);
    const before_check = g.notify_epoch;
    g.updateIfNecessary(outer);
    try testing.expectEqual(.clean, g.nodeState(outer).?);
    try testing.expectEqual(before_check + 1, g.notify_epoch);
    try testing.expectEqual(1, outer_ctx.runs);
    try g.endBatch();
}

test "homogeneous effect queues keep insertion order until a scope depth refresh" {
    const owner = try @import("owner.zig").SignalOwner.init(testing.allocator);
    defer owner.deinit();
    const root = try @import("scope.zig").Scope.init(testing.allocator, null, owner);
    defer root.dispose();
    const parent = try root.childScope();
    const left = try parent.childScope();
    const right = try parent.childScope();
    const source = try root.createSignal(u8, 0);
    var log: [2]u8 = undefined;
    var order = std.ArrayListUnmanaged(u8).initBuffer(&log);
    const Context = struct {
        source: *@TypeOf(source.*),
        order: *std.ArrayListUnmanaged(u8),
        tag: u8,

        fn observe(ctx: @This()) void {
            _ = ctx.source.get();
            ctx.order.appendAssumeCapacity(ctx.tag);
        }
    };
    try left.createEffect(Context{ .source = source, .order = &order, .tag = 'L' }, Context.observe);
    try right.createEffect(Context{ .source = source, .order = &order, .tag = 'R' }, Context.observe);
    const g = &owner.graph;
    order.clearRetainingCapacity();
    g.beginBatch();
    source.set(1);
    try testing.expectEqual(2, g.pending_effects.items.len);
    try testing.expect(!g.pending_needs_sort);
    try g.endBatch();
    try testing.expectEqualStrings("LR", order.items);

    order.clearRetainingCapacity();
    g.beginBatch();
    source.set(2);
    try testing.expect(!g.pending_needs_sort);
    try root.children.append(testing.allocator, right);
    _ = parent.children.orderedRemove(1);
    right.parent = root;
    right.refreshDepth();
    try testing.expect(g.pending_needs_sort);
    try g.endBatch();
    try testing.expectEqualStrings("RL", order.items);
    try testing.expect(!g.pending_needs_sort);
}

test "an effect creating many nodes during a drain does not disturb the batch being drained" {
    // The drain reads its batch by index: creating nodes may move the buffer it is reading.
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const source = try g.createSignal();
    const Ctx = struct { graph: *ReactiveGraph, source: NodeId, runs: usize = 0, spawn: bool };
    const callback = struct {
        fn run(raw: *anyopaque) bool {
            const ctx: *Ctx = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            ctx.graph.trackRead(ctx.source) catch @panic("trackRead");
            if (ctx.spawn and ctx.runs > 1) for (0..512) |_| {
                _ = ctx.graph.createEffect(unchangedMemo, ctx) catch @panic("createEffect");
            };
            return false;
        }
    }.run;
    var effects: [8]Ctx = undefined;
    for (&effects, 0..) |*e, i| {
        e.* = .{ .graph = &g, .source = source, .spawn = i == 0 };
        _ = try g.createEffect(&callback, e);
    }
    const capacity_before = g.drain_buffer.capacity;
    const hot_capacity_before = g.hot_nodes.capacity;
    const cold_capacity_before = g.cold_nodes.capacity;
    try g.markSignalWritten(source);
    try testing.expect(g.drain_buffer.capacity > capacity_before);
    try testing.expect(g.hot_nodes.capacity > hot_capacity_before);
    try testing.expect(g.cold_nodes.capacity > cold_capacity_before);
    for (effects) |e| try testing.expectEqual(@as(usize, 2), e.runs);
}

test "updateIfNecessary rescans when nested recompute removes an earlier sibling source" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const earlier = try g.createSignal();
    const victim = try g.createSignal();
    const trigger = try g.createSignal();

    const KillerCtx = struct {
        graph: *ReactiveGraph,
        trigger: NodeId,
        earlier: NodeId,
        victim: NodeId,
        destroy_victim: bool = false,
    };
    var killer_ctx = KillerCtx{ .graph = &g, .trigger = trigger, .earlier = earlier, .victim = victim };
    const killer_cb = struct {
        fn run(raw: *anyopaque) bool {
            const ctx: *KillerCtx = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.trigger) catch @panic("test trackRead failed");
            if (ctx.destroy_victim) {
                ctx.destroy_victim = false;
                ctx.graph.destroyNode(ctx.victim);
                // Adjust the already visited source without propagating a dirty mark.
                ctx.graph.getHot(ctx.earlier).?.version +%= 1;
            }
            // Keep this memo's version stable so only the restarted check sees the change.
            return false;
        }
    }.run;
    const killer = try g.createMemo(killer_cb, &killer_ctx);
    g.updateIfNecessary(killer);

    const ReaderCtx = struct {
        graph: *ReactiveGraph,
        earlier: NodeId,
        victim: NodeId,
        killer: NodeId,
        runs: usize = 0,
    };
    var reader_ctx = ReaderCtx{ .graph = &g, .earlier = earlier, .victim = victim, .killer = killer };
    const reader_cb = struct {
        fn run(raw: *anyopaque) bool {
            const ctx: *ReaderCtx = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            ctx.graph.trackRead(ctx.earlier) catch unreachable;
            ctx.graph.trackRead(ctx.victim) catch unreachable;
            ctx.graph.updateIfNecessary(ctx.killer);
            ctx.graph.trackRead(ctx.killer) catch @panic("test trackRead failed");
            return true;
        }
    }.run;
    const reader = try g.createMemo(reader_cb, &reader_ctx);
    g.updateIfNecessary(reader);
    try testing.expectEqual(@as(usize, 1), reader_ctx.runs);

    // The only propagation marks the reader .check through killer. The nested
    // callback removes an earlier sibling, so the reader must restart at its head.
    killer_ctx.destroy_victim = true;
    try g.markSignalWritten(trigger);
    g.updateIfNecessary(reader);

    try testing.expectEqual(@as(usize, 2), reader_ctx.runs);
}

test "propagation uses heap worklist for very deep observer chains" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const chain_len = 4096;
    const ids = try testing.allocator.alloc(NodeId, chain_len);
    defer testing.allocator.free(ids);
    for (ids) |*id| id.* = try g.createSignal();
    for (1..ids.len) |i| try g.addEdge(ids[i], ids[i - 1]);

    try g.markSignalWritten(ids[0]);
    try testing.expectEqual(NodeState.dirty, g.nodeState(ids[1]).?);
    try testing.expectEqual(NodeState.check, g.nodeState(ids[ids.len - 1]).?);
}

test "a write marks every observer at once even when the next allocation would fail" {
    var one_shot = OneShotFailingAllocator{ .backing = testing.allocator };
    var g = ReactiveGraph.init(one_shot.allocator());
    defer g.deinit();

    const source = try g.createSignal();
    const direct = try g.createSignal();
    const tail = try g.createSignal();
    try g.addEdge(direct, source);
    try g.addEdge(tail, direct);

    // The worklist capacity was reserved when the nodes were created: the write consumes no
    // allocation and leaves nothing for a later write to recover.
    one_shot.armed = true;
    try g.markSignalWritten(source);
    try testing.expect(one_shot.armed);
    one_shot.armed = false;
    try testing.expectEqual(NodeState.dirty, g.nodeState(direct).?);
    try testing.expectEqual(NodeState.check, g.nodeState(tail).?);
    try testing.expect(!g.rescan_effects);
}

test "reactive recompute chain stops at explicit recursion budget" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const chain_len = max_reactive_recursion_depth + 16;
    const Context = struct {
        graph: *ReactiveGraph,
        next: ?NodeId = null,
        runs: usize = 0,
    };
    const contexts = try testing.allocator.alloc(Context, chain_len);
    defer testing.allocator.free(contexts);
    const ids = try testing.allocator.alloc(NodeId, chain_len);
    defer testing.allocator.free(ids);
    const callback = struct {
        fn run(raw: *anyopaque) bool {
            const ctx: *Context = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            if (ctx.next) |next| {
                ctx.graph.updateIfNecessary(next);
                ctx.graph.trackRead(next) catch @panic("test trackRead failed");
            }
            return true;
        }
    }.run;

    var i = chain_len;
    while (i > 0) {
        i -= 1;
        contexts[i] = .{ .graph = &g, .next = if (i + 1 < chain_len) ids[i + 1] else null };
        ids[i] = try g.createMemo(&callback, &contexts[i]);
    }

    const hits_before = reactive_depth_limit_hits;
    g.updateIfNecessary(ids[0]);
    try testing.expect(reactive_depth_limit_hits > hits_before);
    try testing.expectEqual(@as(usize, 0), g.update_depth);
    try testing.expectEqual(@as(usize, 0), g.tracking_stack.items.len);
    try testing.expect(contexts[0].runs > 0);
    try testing.expectEqual(@as(usize, 0), contexts[chain_len - 1].runs);
}

const CheckChainMemo = struct {
    graph: *ReactiveGraph,
    source: NodeId = NodeId.NULL,
    source_value: *const u32,
    previous_id: NodeId = NodeId.NULL,
    previous: ?*CheckChainMemo = null,
    value: u32 = 0,
    runs: usize = 0,
    depth_at_entry: usize = 0,

    fn compute(raw: *anyopaque) bool {
        const ctx: *CheckChainMemo = @ptrCast(@alignCast(raw));
        ctx.runs += 1;
        ctx.depth_at_entry = ctx.graph.update_depth;
        var value: u32 = 0;
        if (!ctx.source.isNull()) {
            ctx.graph.trackRead(ctx.source) catch unreachable;
            value += ctx.source_value.*;
        }
        if (ctx.previous) |previous| {
            ctx.graph.updateIfNecessary(ctx.previous_id);
            ctx.graph.trackRead(ctx.previous_id) catch unreachable;
            value += previous.value;
        }
        const changed = ctx.value != value;
        ctx.value = value;
        return changed;
    }
};

test "established 4096-deep check chain validates and converges without allocating" {
    var allocator = OneShotFailingAllocator{ .backing = testing.allocator };
    var g = ReactiveGraph.init(allocator.allocator());
    defer g.deinit();
    const memos = try testing.allocator.alloc(CheckChainMemo, 4096);
    defer testing.allocator.free(memos);
    const source = try g.createSignal();
    var source_value: u32 = 1;
    var tail = NodeId.NULL;
    for (memos, 0..) |*memo, i| {
        memo.* = .{
            .graph = &g,
            .source_value = &source_value,
            .source = if (i == 0) source else NodeId.NULL,
            .previous_id = tail,
            .previous = if (i == 0) null else &memos[i - 1],
        };
        tail = try g.createMemo(CheckChainMemo.compute, memo);
        g.updateIfNecessary(tail);
    }

    const hits = reactive_depth_limit_hits;
    allocator.armed = true;
    for ([_]u32{ 1, 2 }) |value| {
        source_value = value;
        try g.markSignalWritten(source);
        try testing.expectEqual(.check, g.nodeState(tail).?);
        g.updateIfNecessary(tail);
        try testing.expectEqual(.clean, g.nodeState(tail).?);
        try testing.expectEqual(value, memos[memos.len - 1].value);
    }
    try testing.expect(allocator.armed);
    allocator.armed = false;
    try testing.expectEqual(3, memos[0].runs);
    for (memos[1..]) |memo| {
        try testing.expectEqual(2, memo.runs);
        try testing.expectEqual(1, memo.depth_at_entry);
    }
    try testing.expectEqual(hits, reactive_depth_limit_hits);
    try testing.expectEqual(0, g.update_depth);
    try testing.expectEqual(0, g.check_stack.items.len);
}

test "established direct dirty memo ladder stops at the native callback budget" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    var memos: [max_reactive_recursion_depth + 16]CheckChainMemo = undefined;
    var ids: [memos.len]NodeId = undefined;
    const source = try g.createSignal();
    var source_value: u32 = 1;
    var tail = NodeId.NULL;
    for (&memos, 0..) |*memo, i| {
        memo.* = .{
            .graph = &g,
            .source = source,
            .source_value = &source_value,
            .previous_id = tail,
            .previous = if (i == 0) null else &memos[i - 1],
        };
        tail = try g.createMemo(CheckChainMemo.compute, memo);
        ids[i] = tail;
        g.updateIfNecessary(tail);
    }

    source_value = 2;
    const hits = reactive_depth_limit_hits;
    try g.markSignalWritten(source);
    try testing.expectEqual(.dirty, g.nodeState(tail).?);
    try testing.expectEqual(.blocked, g.updateIfNecessaryOutcome(tail));
    try testing.expectEqual(hits + 1, reactive_depth_limit_hits);
    try testing.expectEqual(max_reactive_recursion_depth, memos[16].depth_at_entry);
    for (memos[0..16]) |memo| try testing.expectEqual(1, memo.runs);
    for (memos[16..], ids[16..]) |memo, id| {
        try testing.expectEqual(2, memo.runs);
        try testing.expectEqual(.dirty, g.nodeState(id).?);
        try testing.expectEqual(1, g.nodeVersion(id).?);
        try testing.expect(g.getHot(id).?.flags.pending_version_bump);
    }

    // A second tail read must run again even though the prefix is still stale.
    try testing.expectEqual(.blocked, g.updateIfNecessaryOutcome(tail));
    try testing.expectEqual(hits + 2, reactive_depth_limit_hits);
    for (ids[16..]) |id| try testing.expectEqual(.dirty, g.nodeState(id).?);
    try testing.expectEqual(3, memos[memos.len - 1].runs);

    g.updateIfNecessary(ids[15]);
    g.updateIfNecessary(tail);
    try testing.expectEqual(hits + 2, reactive_depth_limit_hits);
    try testing.expectEqual(288, memos[memos.len - 1].value);
    for (ids[16..]) |id| {
        try testing.expectEqual(.clean, g.nodeState(id).?);
        try testing.expectEqual(2, g.nodeVersion(id).?);
        try testing.expect(!g.getHot(id).?.flags.pending_version_bump);
    }
    try testing.expectEqual(0, g.update_depth);
    try testing.expectEqual(0, g.tracking_stack.items.len);
    try testing.expectEqual(0, g.check_stack.items.len);
}

fn unchangedMemo(_: *anyopaque) bool {
    return false;
}

test "check validation rejects two-node cycles without cleaning either node" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const a = try g.createMemo(unchangedMemo, &g);
    const b = try g.createMemo(unchangedMemo, &g);
    try g.addEdge(a, b);
    try g.addEdge(b, a);
    g.getHot(a).?.flags.state = .check;
    g.getHot(b).?.flags.state = .check;

    g.updateIfNecessary(a);
    try testing.expectEqual(.cycle, g.driveCheck(a));
    for ([_]NodeId{ a, b }) |id| {
        try testing.expectEqual(.check, g.nodeState(id).?);
        try testing.expect(!g.getHot(id).?.flags.in_check_stack);
    }
    try testing.expectEqual(0, g.update_depth);
    try testing.expectEqual(0, g.check_stack.items.len);
}

test "an unresolved cycle survives a later clean read without failing an effect drain" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        memo: NodeId = NodeId.NULL,
        signal: NodeId,

        fn read(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.updateIfNecessary(ctx.memo);
            ctx.graph.updateIfNecessary(ctx.signal);
            return true;
        }
    };
    var ctx: Context = .{ .graph = &g, .signal = try g.createSignal() };
    ctx.memo = try g.createMemo(Context.read, &ctx);
    const consumer = try g.createMemo(Context.read, &ctx);
    try testing.expectEqual(.cycle, g.updateIfNecessaryOutcome(consumer));
    try testing.expectEqual(.dirty, g.nodeState(consumer).?);
    try testing.expectEqual(0, g.nodeVersion(consumer).?);

    const effect = try g.createEffect(Context.read, &ctx);
    try testing.expectEqual(.dirty, g.nodeState(effect).?);
    g.enqueueEffectAssumeCapacity(effect);
    try g.drainPendingEffects();
    g.rescan_effects = true;
    try g.drainPendingEffects();
    try testing.expectEqual(.dirty, g.nodeState(effect).?);
    try testing.expect(!g.rescan_effects);
}

test "a facade effect with an unresolved initial memo read stays eligible for recovery" {
    const SignalOwner = @import("owner.zig").SignalOwner;
    const Signal = @import("signal.zig").Signal;
    const Memo = @import("memo.zig").Memo;
    var owner = try SignalOwner.init(testing.allocator);
    defer owner.deinit();
    const source = try Signal(u32).create(owner, 1);
    const memo = try @import("memo.zig").createMemo(owner, u32, source, struct {
        fn compute(input: *Signal(u32)) u32 {
            return input.get();
        }
    }.compute);
    try testing.expectEqual(1, memo.get());
    source.set(2);

    const Context = struct {
        memo: *Memo(u32),
        observed: *u32,

        fn observe(ctx: @This()) void {
            ctx.observed.* = ctx.memo.get();
        }
    };
    var observed: u32 = 0;
    const effect = create: {
        owner.graph.update_depth = max_reactive_recursion_depth;
        defer owner.graph.update_depth = 0;
        break :create try @import("effect.zig").Effect(Context, Context.observe).create(
            owner,
            .{ .memo = memo, .observed = &observed },
        );
    };
    const id: NodeId = @bitCast(effect.base.graph_node_raw);
    try testing.expectEqual(1, observed);
    try testing.expectEqual(.dirty, owner.graph.nodeState(id).?);
    try testing.expect(owner.graph.rescan_effects);

    owner.graph.beginBatch();
    try owner.graph.endBatch();
    try testing.expectEqual(2, observed);
    try testing.expectEqual(.clean, owner.graph.nodeState(id).?);
    try testing.expect(!owner.graph.rescan_effects);
}

test "allocation campaign: a blocked effect check retries after memory recovery without another write" {
    var allocator = testing.FailingAllocator.init(testing.allocator, .{});
    var g = ReactiveGraph.init(allocator.allocator());
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        extra: NodeId,
        memo: NodeId = NodeId.NULL,
        value: u32 = 1,
        cached: u32 = 0,
        observed: u32 = 0,
        memo_runs: usize = 0,
        effect_runs: usize = 0,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.memo_runs += 1;
            ctx.graph.trackRead(ctx.source) catch unreachable;
            if (ctx.value == 2) ctx.graph.trackRead(ctx.extra) catch {};
            const changed = ctx.cached != ctx.value;
            ctx.cached = ctx.value;
            return changed;
        }

        fn observe(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.effect_runs += 1;
            ctx.graph.updateIfNecessary(ctx.memo);
            ctx.graph.trackRead(ctx.memo) catch unreachable;
            ctx.observed = ctx.cached;
            return false;
        }
    };
    var ctx: Context = .{ .graph = &g, .source = try g.createSignal(), .extra = try g.createSignal() };
    ctx.memo = try g.createMemo(Context.compute, &ctx);
    const effect = try g.createEffect(Context.observe, &ctx);
    const version = g.nodeVersion(ctx.memo).?;
    try g.edges.shrinkAndFreePrecise(g.allocator, g.edges.items.len);

    g.beginBatch();
    ctx.value = 2;
    try g.markSignalWritten(ctx.source);
    try testing.expectEqual(.check, g.nodeState(effect).?);
    allocator.fail_index = allocator.alloc_index;
    allocator.resize_fail_index = allocator.resize_index;
    try testing.expectError(error.OutOfMemory, g.endBatch());
    try testing.expect(allocator.has_induced_failure);
    try testing.expect(g.rescan_effects);
    try testing.expectEqual(0, g.pending_effects.items.len);
    try testing.expectEqual(.dirty, g.nodeState(ctx.memo).?);
    try testing.expectEqual(.check, g.nodeState(effect).?);
    try testing.expectEqual(3, ctx.memo_runs);
    try testing.expectEqual(1, ctx.effect_runs);
    try testing.expectEqual(1, ctx.observed);
    try testing.expectEqual(version, g.nodeVersion(ctx.memo).?);
    try testing.expect(g.getHot(ctx.memo).?.flags.pending_version_bump);

    allocator.fail_index = std.math.maxInt(usize);
    allocator.resize_fail_index = std.math.maxInt(usize);
    g.beginBatch();
    try g.endBatch();
    try testing.expectEqual(4, ctx.memo_runs);
    try testing.expectEqual(2, ctx.effect_runs);
    try testing.expectEqual(2, ctx.observed);
    try testing.expectEqual(version + 1, g.nodeVersion(ctx.memo).?);
    try testing.expectEqual(.clean, g.nodeState(effect).?);
    try testing.expectEqual(.clean, g.nodeState(ctx.memo).?);
    try testing.expect(!g.rescan_effects);
    try expectEdgeTopology(&g);
}

test "allocation campaign: a check attempts a failing child once even if it writes a signal" {
    var allocator = testing.FailingAllocator.init(testing.allocator, .{});
    var g = ReactiveGraph.init(allocator.allocator());
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        unrelated: NodeId,
        extra: ?NodeId = null,
        runs: usize = 0,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            ctx.graph.trackRead(ctx.source) catch unreachable;
            if (ctx.extra) |extra| ctx.graph.trackRead(extra) catch {
                ctx.graph.markSignalWritten(ctx.unrelated) catch unreachable;
                return false;
            };
            return false;
        }
    };
    const unrelated = try g.createSignal();
    var ctx: Context = .{ .graph = &g, .source = try g.createSignal(), .unrelated = unrelated };
    const extra = try g.createSignal();
    const child = try g.createMemo(Context.compute, &ctx);
    g.updateIfNecessary(child);
    const parent = try g.createMemo(unchangedMemo, &g);
    g.getHot(parent).?.flags.state = .clean;
    try g.addEdge(parent, child);
    try g.edges.shrinkAndFreePrecise(g.allocator, g.edges.items.len);

    ctx.extra = extra;
    try g.markSignalWritten(ctx.source);
    const before = ctx.runs;
    const unrelated_version = g.nodeVersion(unrelated).?;
    allocator.fail_index = allocator.alloc_index;
    allocator.resize_fail_index = allocator.resize_index;
    try testing.expectEqual(.blocked, g.driveCheck(parent));
    try testing.expect(allocator.has_induced_failure);
    try testing.expectEqual(before + 1, ctx.runs);
    try testing.expectEqual(unrelated_version + 1, g.nodeVersion(unrelated).?);
    try testing.expect(g.isTrackingFailed(child));
    try testing.expectEqual(.dirty, g.nodeState(child).?);
    try testing.expectEqual(.check, g.nodeState(parent).?);
    try testing.expectEqual(0, g.check_stack.items.len);
    try testing.expect(!g.getHot(parent).?.flags.in_check_stack);

    allocator.fail_index = std.math.maxInt(usize);
    allocator.resize_fail_index = std.math.maxInt(usize);
    g.updateIfNecessary(parent);
    try testing.expectEqual(3, ctx.runs);
    try testing.expectEqual(.clean, g.nodeState(parent).?);
    try expectEdgeTopology(&g);
}

test "allocation campaign: nested checks handle full stacks of destroyed and reused ancestors" {
    const Context = struct {
        allocator: *testing.FailingAllocator,
        graph: *ReactiveGraph,
        trigger: NodeId,
        recomputed: NodeId = NodeId.NULL,
        old: [3]NodeId = undefined,
        replacements: [3]NodeId = undefined,
        armed: bool = false,
        block_outer: bool,
        nested_outcome: ?ReactiveGraph.CheckOutcome = null,
        stack_after_nested: usize = 0,
        tombstones_after_nested: usize = 0,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            const graph = ctx.graph;
            graph.trackRead(ctx.trigger) catch unreachable;
            if (!ctx.armed) return false;

            for (ctx.old) |id| graph.destroyNode(id);
            var dep = ctx.trigger;
            for (&ctx.replacements) |*id| {
                id.* = graph.createMemo(unchangedMemo, graph) catch unreachable;
                graph.addEdge(id.*, dep) catch unreachable;
                graph.getHot(id.*).?.flags.state = .check;
                dep = id.*;
            }
            ctx.allocator.fail_index = ctx.allocator.alloc_index;
            ctx.allocator.resize_fail_index = ctx.allocator.resize_index;
            ctx.nested_outcome = graph.driveCheck(dep);
            ctx.stack_after_nested = graph.check_stack.items.len;
            ctx.tombstones_after_nested = graph.check_stack_tombstones;
            if (ctx.block_outer) graph.markTrackingFailedDirty(ctx.recomputed);
            return false;
        }
    };
    for ([_]bool{ false, true }) |block_outer| {
        var allocator = testing.FailingAllocator.init(testing.allocator, .{});
        var g = ReactiveGraph.init(allocator.allocator());
        defer g.deinit();
        var ctx: Context = .{
            .allocator = &allocator,
            .graph = &g,
            .trigger = try g.createSignal(),
            .block_outer = block_outer,
        };
        ctx.recomputed = try g.createMemo(Context.compute, &ctx);
        var dep = ctx.recomputed;
        g.updateIfNecessary(dep);
        for (&ctx.old) |*id| {
            id.* = try g.createMemo(unchangedMemo, &g);
            try g.addEdge(id.*, dep);
            g.getHot(id.*).?.flags.state = .clean;
            dep = id.*;
        }
        g.check_stack.deinit(g.allocator);
        g.check_stack = .empty;
        try g.check_stack.ensureTotalCapacityPrecise(g.allocator, ctx.old.len + 1);

        ctx.armed = true;
        try g.markSignalWritten(ctx.trigger);
        g.updateIfNecessary(dep);
        try testing.expect(!allocator.has_induced_failure);
        try testing.expectEqual(.clean, ctx.nested_outcome.?);
        try testing.expectEqual(ctx.old.len, ctx.stack_after_nested);
        try testing.expectEqual(ctx.old.len, ctx.tombstones_after_nested);
        try testing.expectEqual(ctx.old.len + 2, g.slotCount());
        for (ctx.old, 0..) |id, i| {
            const replacement = ctx.replacements[ctx.replacements.len - 1 - i];
            try testing.expectEqual(id.index, replacement.index);
            try testing.expect(!g.isAlive(id));
            try testing.expectEqual(.clean, g.nodeState(replacement).?);
            try testing.expect(!g.getHot(replacement).?.flags.in_check_stack);
        }
        try testing.expectEqual(0, g.check_stack.items.len);
        try testing.expectEqual(0, g.check_stack_tombstones);
        try testing.expectEqual(0, g.update_depth);
        try expectEdgeTopology(&g);
    }
}

test "running effects rerun after direct and indirect self-writes, including on creation" {
    const Mode = enum { creation, direct, indirect, recovery_scan, sync_pull };
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        trigger: NodeId,
        memo: ?NodeId = null,
        value: u32 = 1,
        cached: u32 = 0,
        observed: u32 = 0,
        armed: bool,
        runs: usize = 0,
        invalidated: bool = false,
        saw_dirty_on_retry: bool = false,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.source) catch unreachable;
            const changed = ctx.cached != ctx.value;
            ctx.cached = ctx.value;
            return changed;
        }

        fn observe(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            const graph = ctx.graph;
            const id = graph.currentTrackingId();
            ctx.runs += 1;
            graph.trackRead(ctx.trigger) catch unreachable;
            if (ctx.memo) |memo| {
                graph.updateIfNecessary(memo);
                graph.trackRead(memo) catch unreachable;
                ctx.observed = ctx.cached;
            } else {
                graph.trackRead(ctx.source) catch unreachable;
                ctx.observed = ctx.value;
            }
            if (ctx.invalidated) ctx.saw_dirty_on_retry = graph.nodeState(id) == .dirty;
            if (ctx.armed) {
                ctx.armed = false;
                ctx.value = 2;
                graph.markSignalWritten(ctx.source) catch unreachable;
                ctx.invalidated = graph.getHot(id).?.flags.invalidated_while_running;
            }
            return false;
        }
    };

    for ([_]Mode{ .creation, .direct, .indirect, .recovery_scan, .sync_pull }) |mode| {
        var g = ReactiveGraph.init(testing.allocator);
        defer g.deinit();
        var ctx: Context = .{
            .graph = &g,
            .source = try g.createSignal(),
            .trigger = try g.createSignal(),
            .armed = mode == .creation,
        };
        if (mode == .indirect) ctx.memo = try g.createMemo(Context.compute, &ctx);
        const effect = try g.createEffect(Context.observe, &ctx);
        if (mode == .sync_pull) {
            ctx.armed = true;
            g.getHot(effect).?.flags.state = .dirty;
            try testing.expectEqual(.dirty, g.driveCheck(effect));
        } else if (mode != .creation) {
            ctx.armed = true;
            g.rescan_effects = mode == .recovery_scan;
            try g.markSignalWritten(ctx.trigger);
        }
        try testing.expect(ctx.invalidated);
        try testing.expect(ctx.saw_dirty_on_retry);
        try testing.expectEqual(2, ctx.observed);
        try testing.expectEqual(@as(usize, if (mode == .creation) 2 else 3), ctx.runs);
        try testing.expectEqual(.clean, g.nodeState(effect).?);
        try testing.expect(!g.getHot(effect).?.flags.invalidated_while_running);
        try testing.expectEqual(0, g.pending_effects.items.len);
    }
}

test "check validation restarts when an unchanged sibling writes upstream of a checked dependency" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const source = try g.createSignal();
    var value: u32 = 1;
    var first: CheckChainMemo = .{ .graph = &g, .source = source, .source_value = &value };
    const a = try g.createMemo(CheckChainMemo.compute, &first);

    const Context = struct {
        graph: *ReactiveGraph,
        first: *CheckChainMemo,
        value: *u32,
        trigger: NodeId,
        a: NodeId,
        b: NodeId = NodeId.NULL,
        observed: u32 = 0,
        armed: bool = false,

        fn computeB(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.trigger) catch unreachable;
            if (ctx.armed) {
                ctx.armed = false;
                ctx.value.* = 2;
                ctx.graph.markSignalWritten(ctx.first.source) catch unreachable;
            }
            return false;
        }

        fn computeReader(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            for ([_]NodeId{ ctx.a, ctx.b }) |id| {
                ctx.graph.updateIfNecessary(id);
                ctx.graph.trackRead(id) catch unreachable;
            }
            const changed = ctx.observed != ctx.first.value;
            ctx.observed = ctx.first.value;
            return changed;
        }
    };
    var ctx: Context = .{ .graph = &g, .first = &first, .value = &value, .trigger = try g.createSignal(), .a = a };
    ctx.b = try g.createMemo(Context.computeB, &ctx);
    const reader = try g.createMemo(Context.computeReader, &ctx);
    g.updateIfNecessary(reader);
    try testing.expectEqual(1, ctx.observed);
    const b_version = g.nodeVersion(ctx.b);

    ctx.armed = true;
    try g.markSignalWritten(ctx.trigger);
    try testing.expectEqual(.check, g.nodeState(reader).?);
    try testing.expectEqual(.clean, g.nodeState(a).?);
    try testing.expectEqual(.dirty, g.driveCheck(reader));
    try testing.expectEqual(b_version, g.nodeVersion(ctx.b));
    try testing.expectEqual(2, ctx.observed);
    try testing.expectEqual(.clean, g.nodeState(reader).?);
    try testing.expectEqual(0, g.check_stack.items.len);
}

test "check validation leaves a self-invalidated memo for the next pull" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        armed: bool = false,
        runs: usize = 0,

        fn compute(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.runs += 1;
            ctx.graph.trackRead(ctx.source) catch unreachable;
            if (ctx.armed) ctx.graph.markSignalWritten(ctx.source) catch unreachable;
            return false;
        }
    };
    var ctx: Context = .{ .graph = &g, .source = try g.createSignal() };
    const child = try g.createMemo(Context.compute, &ctx);
    g.updateIfNecessary(child);
    const parent = try g.createMemo(unchangedMemo, &g);
    try g.addEdge(parent, child);
    g.getHot(parent).?.flags.state = .clean;

    ctx.armed = true;
    try g.markSignalWritten(ctx.source);
    try testing.expectEqual(.blocked, g.driveCheck(parent));
    try testing.expectEqual(2, ctx.runs);
    try testing.expectEqual(.check, g.nodeState(parent).?);
    try testing.expectEqual(.dirty, g.nodeState(child).?);
    try testing.expectEqual(0, g.check_stack.items.len);

    ctx.armed = false;
    g.updateIfNecessary(parent);
    try testing.expectEqual(.clean, g.nodeState(parent).?);
}

test "allocation campaign: a mid-drain parent preempts or relocates ahead of its child" {
    const Mode = enum { enqueue, move_pending, move_buffered, grow_topo_depth, merge_queued, recovery_enqueue, recovery_relocate };
    const Context = struct {
        graph: *ReactiveGraph,
        allocator: *testing.FailingAllocator,
        mode: Mode,
        trigger: NodeId,
        parent_trigger: NodeId,
        child_source: NodeId,
        child_trigger: NodeId = NodeId.NULL,
        topo_sources: [2]NodeId,
        parent: NodeId = NodeId.NULL,
        child: NodeId = NodeId.NULL,
        log: std.ArrayListUnmanaged(u8) = .empty,
        armed: bool = false,

        fn write(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            const graph = ctx.graph;
            graph.trackRead(ctx.trigger) catch unreachable;
            if (!ctx.armed) return false;
            ctx.log.appendAssumeCapacity('W');
            switch (ctx.mode) {
                .enqueue, .move_pending => graph.markSignalWritten(ctx.parent_trigger) catch unreachable,
                .recovery_enqueue => {
                    const doomed = graph.createNodeRaw(.effect, unchangedMemo, graph) catch unreachable;
                    graph.addEdge(doomed, ctx.parent_trigger) catch unreachable;
                    graph.markSignalWritten(ctx.parent_trigger) catch unreachable;
                    std.debug.assert(graph.isEffectQueued(doomed));
                    graph.destroyNode(doomed);
                    std.debug.assert(graph.pending_tombstones == 1);
                },
                .merge_queued => {
                    std.debug.assert(graph.nodeState(ctx.child) == .check and !graph.isEffectQueued(ctx.child));
                    ctx.allocator.fail_index = ctx.allocator.alloc_index;
                    ctx.allocator.resize_fail_index = ctx.allocator.resize_index;
                    graph.markSignalWritten(ctx.child_trigger) catch unreachable;
                    graph.markSignalWritten(ctx.parent_trigger) catch unreachable;
                    std.debug.assert(graph.isEffectQueued(ctx.child));
                },
                .move_buffered, .recovery_relocate => graph.setOwnerDepth(ctx.parent, 1),
                .grow_topo_depth => graph.addEdge(ctx.child, ctx.topo_sources[1]) catch unreachable,
            }
            if (ctx.mode == .move_pending) graph.setOwnerDepth(ctx.parent, 1);
            return false;
        }

        fn runParent(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.parent_trigger) catch unreachable;
            if (ctx.mode == .grow_topo_depth) ctx.graph.trackRead(ctx.topo_sources[0]) catch unreachable;
            if (ctx.armed) {
                if (ctx.mode == .recovery_enqueue) {
                    std.debug.assert(!ctx.graph.isEffectQueued(ctx.parent));
                    std.debug.assert(ctx.graph.pending_tombstones == 0);
                }
                ctx.log.appendAssumeCapacity('P');
                ctx.graph.retire(ctx.child);
            }
            return false;
        }

        fn runChild(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.child_source) catch unreachable;
            if (!ctx.child_trigger.isNull()) ctx.graph.trackRead(ctx.child_trigger) catch unreachable;
            if (ctx.armed) ctx.log.appendAssumeCapacity('C');
            return false;
        }
    };

    for ([_]Mode{ .enqueue, .move_pending, .move_buffered, .grow_topo_depth, .merge_queued, .recovery_enqueue, .recovery_relocate }) |mode| {
        var allocator = testing.FailingAllocator.init(testing.allocator, .{});
        var g = ReactiveGraph.init(allocator.allocator());
        defer g.deinit();
        const trigger = try g.createSignal();
        const topo_source = try g.createSignal();
        const first = try g.createMemo(unchangedMemo, &g);
        const second = try g.createMemo(unchangedMemo, &g);
        try g.addEdge(first, topo_source);
        try g.addEdge(second, first);
        var log: [3]u8 = undefined;
        var ctx: Context = .{
            .graph = &g,
            .allocator = &allocator,
            .mode = mode,
            .trigger = trigger,
            .parent_trigger = if (mode == .move_buffered or mode == .grow_topo_depth or mode == .recovery_relocate)
                trigger
            else
                try g.createSignal(),
            .child_source = trigger,
            .topo_sources = .{ first, second },
            .log = .initBuffer(&log),
        };
        if (mode == .merge_queued) {
            ctx.child_trigger = try g.createSignal();
            ctx.child_source = try g.createMemo(unchangedMemo, &g);
            g.updateIfNecessary(ctx.child_source);
            try g.addEdge(ctx.child_source, trigger);
        }
        const writer = try g.createEffect(Context.write, &ctx);
        ctx.child = try g.createEffect(Context.runChild, &ctx);
        ctx.parent = try g.createEffect(Context.runParent, &ctx);
        const recovery = mode == .recovery_enqueue or mode == .recovery_relocate;
        if (recovery) g.setOwnerDepth(writer, 2);
        g.setOwnerDepth(ctx.child, if (recovery) 3 else if (mode == .grow_topo_depth) 1 else 2);
        g.setOwnerDepth(ctx.parent, switch (mode) {
            .move_pending, .move_buffered => 3,
            .recovery_relocate => 4,
            else => 1,
        });
        ctx.armed = true;
        g.beginBatch();
        try g.markSignalWritten(trigger);
        if (mode == .recovery_enqueue) try testing.expectEqual(.clean, g.nodeState(ctx.parent).?);
        if (recovery) g.rescan_effects = true;
        try g.endBatch();

        try testing.expect(!allocator.has_induced_failure);
        try testing.expectEqualStrings("WP", ctx.log.items);
        try testing.expect(g.getHot(ctx.child).?.flags.retired);
        try testing.expect(!g.isEffectQueued(ctx.child));
        try testing.expect(!g.isEffectQueued(ctx.parent));
        try testing.expectEqual(0, g.pending_effects.items.len);
        try testing.expectEqual(0, g.drain_buffer.items.len);
    }
}

test "drain preserves owner order when a buffered effect becomes clean, changes depth, and is requeued" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        trigger: NodeId,
        secondary: NodeId,
        buffered: NodeId = NodeId.NULL,
        log: std.ArrayListUnmanaged(u8),
        armed: bool = false,

        fn runWriter(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            const graph = ctx.graph;
            graph.trackRead(ctx.trigger) catch unreachable;
            if (ctx.armed) {
                ctx.log.appendAssumeCapacity('W');
                graph.updateIfNecessary(ctx.buffered);
                std.debug.assert(graph.nodeState(ctx.buffered) == .clean);
                graph.setOwnerDepth(ctx.buffered, 3);
                graph.markSignalWritten(ctx.secondary) catch unreachable;
            }
            return false;
        }

        fn runBuffered(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.trigger) catch unreachable;
            ctx.graph.trackRead(ctx.secondary) catch unreachable;
            if (ctx.armed) ctx.log.appendAssumeCapacity('B');
            return false;
        }

        fn runRetiring(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            ctx.graph.trackRead(ctx.trigger) catch unreachable;
            if (ctx.armed) {
                ctx.log.appendAssumeCapacity('C');
                ctx.graph.retire(ctx.buffered);
            }
            return false;
        }
    };
    var log: [4]u8 = undefined;
    var ctx: Context = .{
        .graph = &g,
        .trigger = try g.createSignal(),
        .secondary = try g.createSignal(),
        .log = .initBuffer(&log),
    };
    _ = try g.createEffect(Context.runWriter, &ctx);
    ctx.buffered = try g.createEffect(Context.runBuffered, &ctx);
    const retiring = try g.createEffect(Context.runRetiring, &ctx);
    g.setOwnerDepth(ctx.buffered, 1);
    g.setOwnerDepth(retiring, 2);
    ctx.armed = true;

    try g.markSignalWritten(ctx.trigger);

    try testing.expectEqualStrings("WBC", ctx.log.items);
    try testing.expectEqual(0, g.pending_effects.items.len);
    try testing.expectEqual(0, g.drain_buffer.items.len);
    for (g.hot_nodes.items) |hot| {
        try testing.expect(!hot.flags.in_pending);
        try testing.expect(!hot.flags.in_drain_buffer);
    }
}

test "independent effects changing drain order do not consume propagation rounds" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const Context = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        clean_source: NodeId,
        clean_effect: NodeId,
        id: NodeId = NodeId.NULL,
        runs: usize = 0,
        clean_edit_requested_resort: bool = false,

        fn run(raw: *anyopaque) bool {
            const ctx: *@This() = @ptrCast(@alignCast(raw));
            const graph = ctx.graph;
            ctx.runs += 1;
            graph.trackRead(ctx.source) catch unreachable;
            if (!ctx.id.isNull()) {
                graph.setOwnerDepth(ctx.clean_effect, graph.nodeOwnerDepth(ctx.clean_effect).? + 1);
                graph.addEdge(ctx.clean_effect, ctx.clean_source) catch unreachable;
                ctx.clean_edit_requested_resort = graph.drain_buffer_needs_resort;
                graph.setOwnerDepth(ctx.id, 1);
            }
            return false;
        }
    };
    const source = try g.createSignal();
    const clean_source = try g.createSignal();
    const clean_effect = try g.createNodeRaw(.effect, unchangedMemo, &g);
    var contexts: [1025]Context = undefined;
    for (&contexts) |*ctx| {
        ctx.* = .{ .graph = &g, .source = source, .clean_source = clean_source, .clean_effect = clean_effect };
        ctx.id = try g.createEffect(Context.run, ctx);
    }

    try g.markSignalWritten(source);
    for (&contexts) |*ctx| {
        try testing.expectEqual(2, ctx.runs);
        try testing.expectEqual(.clean, g.nodeState(ctx.id).?);
        try testing.expect(!ctx.clean_edit_requested_resort);
    }
    try testing.expectEqual(contexts.len, g.nodeOwnerDepth(clean_effect).?);
    try testing.expectEqual(0, g.pending_effects.items.len);
}

fn expectEdgeTopology(g: *const ReactiveGraph) !void {
    try testing.expectEqual(g.edges.items.len, g.seen_vers.items.len);
    const membership = try testing.allocator.alloc(u8, g.edges.items.len);
    defer testing.allocator.free(membership);
    @memset(membership, 0);

    var live = g.liveNodeIds();
    while (live.next()) |id| {
        const n = g.getHotConst(id).?;
        var count: usize = 0;
        var prev: u32 = EDGE_NULL;
        var edge = n.deps_head;
        while (edge != EDGE_NULL) {
            try testing.expect(membership[edge] & 1 == 0);
            membership[edge] |= 1;
            const link = g.edges.items[edge];
            try testing.expectEqual(@as(u32, id.index), link.sub);
            try testing.expectEqual(prev, link.prev_dep);
            prev = edge;
            edge = link.next_dep;
            count += 1;
        }
        try testing.expectEqual(g.nodeSourceCount(id), count);
        var tracking = false;
        for (g.tracking_stack.items) |reader| {
            if (reader.eq(id)) tracking = true;
        }
        if (!tracking) try testing.expectEqual(prev, n.deps_tail);

        count = 0;
        prev = EDGE_NULL;
        edge = n.subs_head;
        while (edge != EDGE_NULL) {
            try testing.expect(membership[edge] & 2 == 0);
            membership[edge] |= 2;
            const link = g.edges.items[edge];
            try testing.expectEqual(@as(u32, id.index), link.dep);
            try testing.expectEqual(prev, link.prev_sub);
            prev = edge;
            edge = link.next_sub;
            count += 1;
        }
        try testing.expectEqual(g.nodeObserverCount(id), count);
        try testing.expectEqual(prev, n.subs_tail);
    }

    for (g.free_edges.items) |edge| {
        try testing.expectEqual(@as(u8, 0), membership[edge]);
        membership[edge] = 4;
    }
    for (membership) |entry| try testing.expect(entry == 3 or entry == 4);
}

test "ReactiveGraph node and edge storage layout" {
    comptime assertStorageLayout();
}

test "ReactiveGraph reorders and deduplicates 1000 tracked dependencies" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();

    const reader = try g.createSignal();
    var sources: [1000]NodeId = undefined;
    for (&sources) |*source| source.* = try g.createSignal();

    try g.beginTracking(reader);
    for (0..3) |_| {
        for (sources) |source| try g.trackRead(source);
    }
    g.endTracking(reader, true);

    try g.beginTracking(reader);
    var i = sources.len;
    while (i > 0) {
        i -= 1;
        try testing.expect(!g.currentReaderReads(sources[i]));
        try g.trackRead(sources[i]);
        try testing.expect(g.currentReaderReads(sources[i]));
    }
    for (0..3) |_| {
        for (sources) |source| try g.trackRead(source);
    }
    g.endTracking(reader, true);

    try testing.expectEqual(sources.len, g.totalEdgeCount());
    try testing.expectEqual(sources.len * 2, g.directedEdgeEndpointCount());
    var deps = g.nodeSources(reader);
    i = sources.len;
    while (i > 0) {
        i -= 1;
        try testing.expectEqual(sources[i], deps.next().?);
        var observers = g.nodeObservers(sources[i]);
        try testing.expectEqual(reader, observers.next().?);
        try testing.expectEqual(null, observers.next());
    }
    try testing.expectEqual(null, deps.next());
    try expectEdgeTopology(&g);

    try g.beginTracking(reader);
    try g.trackRead(sources[0]); // Promote by moving the last dependency to the front.
    try testing.expect(g.frameDedup(g.getColdConst(reader).?) != null);
    const sequential = sources[sources.len - 1];
    try testing.expect(!g.currentReaderReads(sequential));
    try g.trackRead(sequential); // Hit the cursor with the table already active.
    try testing.expect(g.currentReaderReads(sequential));
    try g.trackRead(sources[0]); // A nonconsecutive duplicate must leave the cursor in place.
    g.endTracking(reader, true);
    try testing.expectEqual(@as(usize, 2), g.totalEdgeCount());
    try expectEdgeTopology(&g);
}

test "allocation campaign: ReactiveGraph dedup promotion at nine dependencies and later growth are atomic" {
    for ([_]usize{ 8, 16 }) |width| {
        var failed_before_success: usize = 0;
        for (0..12) |step| {
            var failing = testing.FailingAllocator.init(testing.allocator, .{});
            var g = ReactiveGraph.init(failing.allocator());
            defer g.deinit();
            const reader = try g.createSignal();
            var sources: [17]NodeId = undefined;
            for (sources[0 .. width + 1]) |*source| source.* = try g.createSignal();
            try g.beginTracking(reader);
            for (sources[0..width]) |source| try g.trackRead(source);

            // Make every edge pool reservation a possible failure as well.
            try g.edges.shrinkAndFreePrecise(g.allocator, width);
            try g.seen_vers.shrinkAndFreePrecise(g.allocator, width);
            if (width == 8) try testing.expectEqual(null, g.frameDedup(g.getColdConst(reader).?));
            if (width == 16) try testing.expectEqual(@as(usize, 32), g.frameDedup(g.getColdConst(reader).?).?.keys.len);

            failing.fail_index = failing.alloc_index + step;
            failing.resize_fail_index = failing.resize_index;
            const result = g.trackRead(sources[width]);
            failing.fail_index = std.math.maxInt(usize);
            failing.resize_fail_index = std.math.maxInt(usize);

            if (result) {
                g.endTracking(reader, true);
                try testing.expectEqual(width + 1, g.totalEdgeCount());
                try expectEdgeTopology(&g);
                break;
            } else |err| {
                try testing.expectEqual(error.OutOfMemory, err);
            }

            failed_before_success += 1;
            try testing.expect(failing.has_induced_failure);
            try testing.expect(g.isTrackingFailed(reader));
            try testing.expectEqual(width, g.totalEdgeCount());
            try testing.expectEqual(@as(usize, 0), g.nodeObserverCount(sources[width]));
            try testing.expect(!g.currentReaderReads(sources[width]));
            for (sources[0..width]) |source| try testing.expect(g.currentReaderReads(source));
            if (g.frameDedup(g.getColdConst(reader).?)) |table| {
                try testing.expectEqual(width, table.len);
                try testing.expectEqual(table.keys.len, table.vals.len);
                try testing.expect(table.len <= table.keys.len / 2);
                if (width == 16 and step < 2) try testing.expectEqual(@as(usize, 32), table.keys.len);
            } else {
                try testing.expectEqual(@as(usize, 8), width);
                try testing.expectEqual(@as(usize, 0), g.dedup_pool.items.len);
            }
            g.endTracking(reader, true);
            try expectEdgeTopology(&g);

            try g.beginTracking(reader);
            for (sources[0 .. width + 1]) |source| try g.trackRead(source);
            g.endTracking(reader, true);
            try testing.expect(!g.isTrackingFailed(reader));
            try testing.expectEqual(width + 1, g.totalEdgeCount());
            try expectEdgeTopology(&g);
        }
        // Two table arrays plus the forced edge and version array growth.
        try testing.expect(failed_before_success >= 4 and failed_before_success < 12);
    }
}

test "allocation campaign: tracking frame reservation leaves the cursor and both stacks unchanged on failure" {
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 1 });
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const reader = try g.createSignal();
    const source = try g.createSignal();
    try g.addEdge(reader, source);
    g.markTrackingFailedDirty(reader);
    const tail = g.getHotConst(reader).?.deps_tail;

    g.allocator = failing.allocator();
    defer g.allocator = testing.allocator;
    try testing.expectError(error.OutOfMemory, g.beginTracking(reader));
    try testing.expect(g.tracking_stack.capacity > 0);
    try testing.expectEqual(@as(usize, 0), g.tracking_stack.items.len);
    try testing.expectEqual(@as(usize, 0), g.active_dedup_frames.items.len);
    try testing.expect(g.isTrackingFailed(reader));
    try testing.expectEqual(tail, g.getHotConst(reader).?.deps_tail);
    try expectEdgeTopology(&g);
}

test "beginTracking rejects an unrepresentable capture depth without pushing a frame" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    const reader = try g.createSignal();
    const source = try g.createSignal();
    const depth_limit = std.math.maxInt(u16);
    for (0..depth_limit - 1) |_| try g.pushTracking(NodeId.NULL);

    try g.beginTracking(reader);
    try g.trackRead(source);
    try testing.expectEqual(depth_limit, g.getColdConst(reader).?.capture_depth);
    try testing.expectError(error.TrackingStackFull, g.beginTracking(reader));
    try testing.expectEqual(depth_limit, g.tracking_stack.items.len);
    try testing.expectEqual(depth_limit, g.active_dedup_frames.items.len);
    try testing.expect(g.currentTrackingId().eq(reader));
    try testing.expect(g.currentReaderReads(source));

    g.endTracking(reader, true);
    try testing.expectEqual(0, g.getColdConst(reader).?.capture_depth);
    try testing.expectEqual(1, g.nodeSourceCount(reader));
    for (0..depth_limit - 1) |_| g.popTracking();
    try testing.expectEqual(0, g.tracking_stack.items.len);
    try testing.expectEqual(0, g.active_dedup_frames.items.len);
}

test "ReactiveGraph drops destroyed dependencies from a suspended dedup frame before slot reuse" {
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    var g = ReactiveGraph.init(failing.allocator());
    defer g.deinit();
    const reader = try g.createSignal();
    const inner = try g.createSignal();
    var sources: [10]NodeId = undefined;
    for (&sources) |*source| source.* = try g.createSignal();

    try g.beginTracking(reader);
    for (sources[0..9]) |source| try g.trackRead(source);
    const victim = sources[8];
    const victim_edge = g.getHotConst(reader).?.deps_tail;
    try g.pushTracking(NodeId.NULL);
    try g.pushTracking(NodeId.PROBE);
    try g.trackRead(victim);
    try testing.expectEqual(@as(u32, 1), g.probe_reads);
    try g.beginTracking(inner);
    for (sources[0..9]) |source| try g.trackRead(source);
    const inner_edge = g.getHotConst(inner).?.deps_tail;
    try testing.expectEqual(@as(usize, 4), g.active_dedup_frames.items.len);

    failing.fail_index = failing.alloc_index;
    failing.resize_fail_index = failing.resize_index;
    g.destroyNode(victim); // Unlink both cursors while one frame is suspended.
    const replacement = try g.createSignal();
    try testing.expectEqual(victim.index, replacement.index);
    try testing.expect(!victim.eq(replacement));
    try testing.expect(!g.currentReaderReads(replacement));
    try testing.expect(g.frameDedup(g.getColdConst(inner).?).?.get(@bitCast(victim)) == null);
    try g.trackRead(replacement);
    try testing.expectEqual(inner_edge, g.getHotConst(inner).?.deps_tail);
    g.endTracking(inner, true);
    g.popTracking();
    g.popTracking();

    try testing.expect(g.frameDedup(g.getColdConst(reader).?).?.get(@bitCast(victim)) == null);
    for (sources[0..8]) |source| try testing.expect(g.currentReaderReads(source));
    try testing.expect(!g.currentReaderReads(replacement));
    try g.trackRead(replacement);
    try testing.expectEqual(victim_edge, g.getHotConst(reader).?.deps_tail);
    g.endTracking(reader, true);
    try testing.expectEqual(@as(usize, 2), g.nodeObserverCount(replacement));

    g.destroyNode(reader);
    g.destroyNode(inner);
    try testing.expectEqual(@as(usize, 0), g.totalEdgeCount());
    try testing.expect(!failing.has_induced_failure);
    try expectEdgeTopology(&g);
}

test "ReactiveGraph keeps the active dedup cursor when an initial effect dispatches itself" {
    const SignalOwner = @import("owner.zig").SignalOwner;
    const Scope = @import("scope.zig").Scope;
    const Signal = @import("signal.zig").Signal;
    const owner = try SignalOwner.init(testing.allocator);
    defer owner.deinit();
    const scope = try Scope.init(testing.allocator, null, owner);
    defer scope.dispose();

    const Context = struct {
        owner: *SignalOwner,
        sources: [9]*Signal(u32) = undefined,
        runs: usize = 0,
        first_capture_intact: bool = false,

        fn write(signal: *Signal(u32)) void {
            signal.set(1);
        }

        fn run(ctx: *@This()) void {
            ctx.runs += 1;
            for (ctx.sources) |source| _ = source.get();
            if (ctx.runs == 1) {
                ctx.owner.untrack(write, ctx.sources[0]);
                ctx.first_capture_intact = ctx.owner.graph.currentReaderReads(@bitCast(ctx.sources[0].base.graph_node_raw));
            }
        }
    };
    var ctx: Context = .{ .owner = owner };
    for (&ctx.sources) |*source| source.* = try scope.createSignal(u32, 0);
    try scope.createEffect(&ctx, Context.run);

    try testing.expect(ctx.first_capture_intact);
    try testing.expectEqual(@as(usize, 2), ctx.runs);
    ctx.sources[8].set(1);
    try testing.expectEqual(@as(usize, 3), ctx.runs);
    try testing.expectEqual(ctx.sources.len, owner.graph.totalEdgeCount());
    try expectEdgeTopology(&owner.graph);
}

test "allocation campaign: reordered existing 8-source memo capture succeeds without allocating after reserveStyleNotification" {
    const SignalOwner = @import("owner.zig").SignalOwner;
    const Scope = @import("scope.zig").Scope;
    const Signal = @import("signal.zig").Signal;
    const Memo = @import("memo.zig").Memo;
    const Context = struct {
        sources: []*Signal(u32),
        memo: *Memo(u32) = undefined,
        observed: u32 = 0,

        fn compute(ctx: *@This()) u32 {
            const first = ctx.sources[0].get();
            var sum = first;
            for (1..ctx.sources.len) |i| {
                const index = if (first == 0) i else ctx.sources.len - i;
                sum += ctx.sources[index].get();
            }
            return sum;
        }

        fn watch(ctx: *@This()) void {
            ctx.observed = ctx.memo.get();
        }
    };

    for ([_]usize{ 8, 9 }) |width| {
        var failing = testing.FailingAllocator.init(testing.allocator, .{});
        const owner = try SignalOwner.init(failing.allocator());
        defer owner.deinit();
        const scope = try Scope.init(failing.allocator(), null, owner);
        defer scope.dispose();
        var sources: [9]*Signal(u32) = undefined;
        var ctx: Context = .{ .sources = sources[0..width] };
        for (ctx.sources, 0..) |*source, i| source.* = try scope.createSignal(u32, if (i == 0) 0 else 1);
        ctx.memo = try scope.createMemo(u32, &ctx, Context.compute);
        try scope.createEffect(&ctx, Context.watch);

        const g = &owner.graph;
        const memo_id: NodeId = @bitCast(ctx.memo.graph_node_raw);
        const effect_id: NodeId = @bitCast(scope.effects.items[0].graph_node_raw);
        const version = g.nodeVersion(memo_id).?;
        try testing.expectEqual(width - 1, ctx.observed);
        try testing.expectEqual(width, g.nodeSourceCount(memo_id));
        try testing.expectEqual(DEDUP_NONE, g.getColdConst(memo_id).?.dedup_slot);
        // At nine sources the initial capture leaves a reusable table in the pool.
        try testing.expectEqual(width - 8, g.dedup_pool.items.len);

        try g.reserveStyleNotification();
        const tracking_failures = reactive_tracking_failures;
        failing.fail_index = failing.alloc_index;
        failing.resize_fail_index = failing.resize_index;
        sources[0].set(1);

        try testing.expect(!g.isTrackingFailed(memo_id));
        try testing.expect(!g.isTrackingFailed(effect_id));
        try testing.expectEqual(tracking_failures, reactive_tracking_failures);
        try testing.expectEqual(version + 1, g.nodeVersion(memo_id).?);
        try testing.expectEqual(width, ctx.observed);
        try testing.expectEqual(.clean, g.nodeState(memo_id).?);
        try testing.expectEqual(.clean, g.nodeState(effect_id).?);
        try testing.expectEqual(failing.fail_index, failing.alloc_index);
        try testing.expectEqual(failing.resize_fail_index, failing.resize_index);
        try testing.expectEqual(width == 8, failing.has_induced_failure);

        var deps = g.nodeSources(memo_id);
        for (0..width) |i| {
            const index = if (i == 0) 0 else width - i;
            const source_id: NodeId = @bitCast(sources[index].base.graph_node_raw);
            try testing.expectEqual(source_id, deps.next().?);
        }
        try testing.expectEqual(null, deps.next());
        try testing.expectEqual(width + 1, g.totalEdgeCount());
        try expectEdgeTopology(g);
    }
}

test "allocation campaign: a real memo publishes its version after recovering an equal cached value" {
    const SignalOwner = @import("owner.zig").SignalOwner;
    const Scope = @import("scope.zig").Scope;
    const Signal = @import("signal.zig").Signal;
    const Memo = @import("memo.zig").Memo;
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    const owner = try SignalOwner.init(failing.allocator());
    defer owner.deinit();
    const scope = try Scope.init(testing.allocator, null, owner);
    defer scope.dispose();
    const source = try scope.createSignal(i32, 10);
    const old = try scope.createSignal(i32, 0);
    const extra = try scope.createSignal(i32, 0);
    const Compute = struct {
        source: *Signal(i32),
        old: *Signal(i32),
        extra: *Signal(i32),
        runs: usize = 0,

        fn run(ctx: *@This()) i32 {
            ctx.runs += 1;
            const value = ctx.source.get();
            const dependency = if (value == 20) ctx.extra else ctx.old;
            _ = dependency.get();
            return value;
        }
    };
    const Watch = struct {
        memo: *Memo(i32),
        observed: i32 = 0,

        fn run(ctx: *@This()) void {
            ctx.observed = ctx.memo.get();
        }
    };

    const g = &owner.graph;
    var compute: Compute = .{ .source = source, .old = old, .extra = extra };
    const memo = try scope.createMemo(i32, &compute, Compute.run);
    var watch: Watch = .{ .memo = memo };
    try scope.createEffect(&watch, Watch.run);
    const memo_id: NodeId = @bitCast(memo.graph_node_raw);
    const effect_id: NodeId = @bitCast(scope.effects.items[0].graph_node_raw);
    const old_id: NodeId = @bitCast(old.base.graph_node_raw);
    const extra_id: NodeId = @bitCast(extra.base.graph_node_raw);
    const version = g.nodeVersion(memo_id).?;
    try testing.expectEqual(@as(i32, 10), watch.observed);
    try g.edges.shrinkAndFreePrecise(g.allocator, g.edges.items.len);
    owner.beginBatch();
    source.set(20);
    try testing.expectEqual(.check, g.nodeState(effect_id).?);

    failing.fail_index = failing.alloc_index;
    failing.resize_fail_index = failing.resize_index;
    try testing.expectEqual(@as(i32, 20), memo.peek());
    failing.fail_index = std.math.maxInt(usize);
    failing.resize_fail_index = std.math.maxInt(usize);

    try testing.expect(failing.has_induced_failure);
    try testing.expect(g.isTrackingFailed(memo_id));
    try testing.expectEqual(.dirty, g.nodeState(memo_id).?);
    try testing.expectEqual(@as(usize, 0), g.nodeObserverCount(extra_id));
    try testing.expectEqual(@as(usize, 1), g.nodeObserverCount(old_id));
    try testing.expectEqual(version, g.nodeVersion(memo_id).?);
    try testing.expectEqual(@as(i32, 10), watch.observed);
    try expectEdgeTopology(g);

    try testing.expectEqual(@as(i32, 20), memo.peek());
    try testing.expectEqual(@as(usize, 3), compute.runs);
    try testing.expectEqual(version + 1, g.nodeVersion(memo_id).?);
    try testing.expectEqual(.clean, g.nodeState(memo_id).?);
    try testing.expectEqual(@as(usize, 1), g.nodeObserverCount(extra_id));
    try testing.expectEqual(@as(usize, 0), g.nodeObserverCount(old_id));
    owner.endBatch();

    try testing.expectEqual(@as(i32, 20), watch.observed);
    try testing.expectEqual(version + 1, g.nodeVersion(memo_id).?);
    try expectEdgeTopology(g);
}

test "allocation campaign: ReactiveGraph dependency edge is fully committed or absent" {
    var saw_induced_failure = false;
    var saw_dropped_edge = false;

    // OOM will naturally trigger pushTracking failure logs; expected behavior, not test failure.
    suppress_reactive_error_log = true;
    defer suppress_reactive_error_log = false;

    var fail_index: usize = 0;
    while (fail_index < 256) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{
            .fail_index = fail_index,
        });
        var g = ReactiveGraph.init(failing.allocator());
        defer g.deinit();

        var signals: [8]NodeId = undefined;
        var made: usize = 0;
        while (made < signals.len) : (made += 1) {
            signals[made] = g.createSignal() catch break;
        }
        if (made == 0) continue;

        const Ctx = struct {
            g: *ReactiveGraph,
            signals: []const NodeId,
            read_count: usize,
            /// Count of trackRead failures, i.e., 'this loop has missing edges' signal.
            track_failures: usize = 0,
            /// Whether this loop's recompute callback actually ran.
            ran: bool = false,
        };
        // First loop reads 1 source; each loop adds more, forcing repeated addEdge allocations.
        var ctx = Ctx{ .g = &g, .signals = signals[0..made], .read_count = 1 };

        const computeM = struct {
            fn cb(opaque_ctx: *anyopaque) bool {
                const c: *Ctx = @ptrCast(@alignCast(opaque_ctx));
                c.ran = true;
                for (c.signals[0..c.read_count]) |sid| {
                    // Do not swallow: lost edges must be observable, or test validates thin air.
                    c.g.trackRead(sid) catch {
                        c.track_failures += 1;
                    };
                }
                return true;
            }
        }.cb;

        const m_id = g.createMemo(&computeM, &ctx) catch continue;
        g.updateIfNecessary(m_id);

        // Grow dependency set each loop, forcing repeated addEdge allocations.
        while (ctx.read_count < made) {
            ctx.read_count += 1;
            ctx.track_failures = 0;
            ctx.ran = false;
            g.markSignalWritten(signals[0]) catch break;
            g.updateIfNecessary(m_id);
            try expectEdgeTopology(&g);
            if (!ctx.ran) continue;
            // This run can keep earlier edges on failure, and every successful
            // read must have both endpoints.
            try testing.expect(g.nodeSourceCount(m_id) >= ctx.read_count - ctx.track_failures);
            if (ctx.track_failures > 0) saw_dropped_edge = true;
        }

        if (!failing.has_induced_failure) continue;
        saw_induced_failure = true;
    }

    // Verify this test actually triggered allocation failures, not false-green via continue.
    try testing.expect(saw_induced_failure);
    // And verify we saw 'edges were dropped' scenario (else core assert was never truly tested).
    try testing.expect(saw_dropped_edge);
}

fn expectKindCounts(g: *const ReactiveGraph) !void {
    var scanned = std.EnumArray(NodeKind, usize).initFill(0);
    var total: usize = 0;
    for (g.hot_nodes.items) |hot| {
        if (!hot.flags.alive) continue;
        scanned.getPtr(hot.flags.kind).* += 1;
        total += 1;
    }
    try testing.expectEqual(scanned.values, g.countByKind().values);
    try testing.expectEqual(total, g.nodeCount());
}

test "ReactiveGraph counts live nodes through cross-kind slot reuse and generation retirement" {
    var g = ReactiveGraph.init(testing.allocator);
    defer g.deinit();
    try expectKindCounts(&g);

    const noop = struct {
        fn run(_: *anyopaque) bool {
            return false;
        }
    }.run;
    var ctx: u8 = 0;
    const memo = try g.createMemo(noop, &ctx);
    try expectKindCounts(&g);
    const effect = try g.createEffect(noop, &ctx);
    try expectKindCounts(&g);

    const first = try g.createSignal();
    try expectKindCounts(&g);
    g.destroyNode(first);
    try expectKindCounts(&g);

    const kinds = std.enums.values(NodeKind);
    for (1..0xFF) |generation| {
        const kind = kinds[generation % kinds.len];
        const id = try g.createNodeRaw(kind, noop, &ctx);
        try testing.expectEqual(first.index, id.index);
        try testing.expectEqual(generation, id.generation);
        try testing.expect(!g.isAlive(first));
        try testing.expectEqual(kind, g.nodeKind(id).?);
        g.destroyNode(first); // A stale ID must not affect the replacement's count.
        try testing.expect(g.isAlive(id));
        try expectKindCounts(&g);
        g.destroyNode(id);
        try expectKindCounts(&g);
    }

    const replacement = try g.createSignal();
    try testing.expect(replacement.index != first.index);
    try testing.expectEqual(0, replacement.generation);
    const retired = g.idAt(first.index);
    try testing.expectEqual(0xFF, retired.generation);
    try testing.expect(!g.isAlive(first));
    try testing.expect(!g.isAlive(retired));
    try testing.expectEqual(0, g.free_list.items.len);
    try expectKindCounts(&g);

    g.destroyNode(replacement);
    g.destroyNode(effect);
    g.destroyNode(memo);
    try testing.expectEqual(0, g.nodeCount());
    try expectKindCounts(&g);
}

test "a batched write reaches nested memo effects at batch end without allocating or rerunning unrelated effects" {
    var failing = OneShotFailingAllocator{ .backing = testing.allocator };
    var graph = ReactiveGraph.init(failing.allocator());
    defer graph.deinit();
    const source = try graph.createSignal();
    const unrelated = try graph.createSignal();
    const Ctx = struct {
        graph: *ReactiveGraph,
        source: NodeId,
        memo: NodeId = NodeId.NULL,
        value: u32 = 0,
        cache: u32 = 0,
        observed: u32 = 0,
        runs: usize = 0,
    };
    var ctx = Ctx{ .graph = &graph, .source = source };
    const memo_cb = struct {
        fn run(raw: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(raw));
            c.graph.trackRead(c.source) catch unreachable;
            const changed = c.cache != c.value;
            c.cache = c.value;
            return changed;
        }
    }.run;
    ctx.memo = try graph.createMemo(memo_cb, &ctx);
    const effect_cb = struct {
        fn run(raw: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(raw));
            c.runs += 1;
            if (!c.memo.isNull()) {
                c.graph.updateIfNecessary(c.memo);
                c.graph.trackRead(c.memo) catch unreachable;
                c.observed = c.cache;
            } else c.graph.trackRead(c.source) catch unreachable;
            return false;
        }
    }.run;
    _ = try graph.createEffect(effect_cb, &ctx);
    var other = Ctx{ .graph = &graph, .source = unrelated };
    _ = try graph.createEffect(effect_cb, &other);
    graph.beginBatch();
    ctx.value = 42;
    failing.armed = true;
    try graph.markSignalWritten(source);
    try testing.expect(failing.armed);
    failing.armed = false;
    try testing.expectEqual(@as(usize, 1), ctx.runs);
    try graph.endBatch();
    try testing.expectEqual(@as(u32, 42), ctx.observed);
    try testing.expectEqual(@as(usize, 2), ctx.runs);
    try testing.expectEqual(@as(usize, 1), other.runs);
    try testing.expect(!graph.rescan_effects);
}

test "failed effect recompute remains scheduled until memory recovers without another write" {
    var graph = ReactiveGraph.init(testing.allocator);
    defer graph.deinit();
    const source = try graph.createSignal();
    const Ctx = struct { graph: *ReactiveGraph, source: NodeId, value: u32 = 0, observed: u32 = 0 };
    var ctx = Ctx{ .graph = &graph, .source = source };
    _ = try graph.createEffect(struct {
        fn run(raw: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(raw));
            c.graph.trackRead(c.source) catch unreachable;
            c.observed = c.value;
            return false;
        }
    }.run, &ctx);
    graph.tracking_stack.deinit(graph.allocator);
    graph.tracking_stack = .empty;
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    graph.allocator = failing.allocator();
    suppress_reactive_error_log = true;
    defer suppress_reactive_error_log = false;
    graph.beginBatch();
    ctx.value = 42;
    // The write itself never allocates (its capacity was reserved at creation); the effect's
    // own recompute fails at the batch end and stays scheduled.
    try graph.markSignalWritten(source);
    try testing.expectError(error.OutOfMemory, graph.endBatch());
    try testing.expect(graph.rescan_effects);
    try testing.expectEqual(@as(u32, 0), ctx.observed);
    graph.allocator = testing.allocator;
    graph.beginBatch();
    try graph.endBatch();
    try testing.expectEqual(@as(u32, 42), ctx.observed);
    try testing.expect(!graph.rescan_effects);
}

test "an effect whose run fails is retried by the next drain instead of going deaf" {
    // The failed effect stays dirty and leaves the queue; propagation skips dirty observers, so
    // without a rescan no later write would ever reach it.
    var graph = ReactiveGraph.init(testing.allocator);
    defer graph.deinit();
    const source = try graph.createSignal();
    const unrelated = try graph.createSignal();
    const Ctx = struct { graph: *ReactiveGraph, source: NodeId, value: u32 = 0, observed: u32 = 0 };
    const callback = struct {
        fn run(raw: *anyopaque) bool {
            const c: *Ctx = @ptrCast(@alignCast(raw));
            c.graph.trackRead(c.source) catch unreachable;
            c.observed = c.value;
            return false;
        }
    }.run;
    var ctx = Ctx{ .graph = &graph, .source = source };
    _ = try graph.createEffect(callback, &ctx);
    var other = Ctx{ .graph = &graph, .source = unrelated };
    _ = try graph.createEffect(callback, &other);

    // Make the effect's next run fail: its tracking stack has to grow and nothing can be had.
    graph.tracking_stack.deinit(graph.allocator);
    graph.tracking_stack = .empty;
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
    graph.allocator = failing.allocator();
    suppress_reactive_error_log = true;
    defer suppress_reactive_error_log = false;
    ctx.value = 42;
    try testing.expectError(error.OutOfMemory, graph.markSignalWritten(source));
    try testing.expectEqual(@as(u32, 0), ctx.observed);
    try testing.expect(graph.rescan_effects);

    // Memory is back; a write to an unrelated signal drains and the failed effect catches up
    // without its own source being written again.
    graph.allocator = testing.allocator;
    other.value = 7;
    try graph.markSignalWritten(unrelated);
    try testing.expectEqual(@as(u32, 7), other.observed);
    try testing.expectEqual(@as(u32, 42), ctx.observed);
    try testing.expect(!graph.rescan_effects);
}

test "a memo read sees a write made while the next allocation would fail" {
    var failing = OneShotFailingAllocator{ .backing = std.testing.allocator };
    var graph = ReactiveGraph.init(failing.allocator());
    defer graph.deinit();
    const signal = try graph.createSignal();
    const Context = struct { graph: *ReactiveGraph, signal: NodeId, source: u32 = 0, memo: u32 = 0 };
    var context = Context{ .graph = &graph, .signal = signal };
    const cb = struct {
        fn run(raw: *anyopaque) bool {
            const c: *Context = @ptrCast(@alignCast(raw));
            c.graph.trackRead(c.signal) catch unreachable;
            c.memo = c.source;
            return true;
        }
    }.run;
    const memo = try graph.createMemo(cb, &context);
    graph.updateIfNecessary(memo);
    context.source = 42;
    failing.armed = true;
    try graph.markSignalWritten(signal);
    try std.testing.expect(failing.armed);
    failing.armed = false;
    graph.updateIfNecessary(memo);
    try std.testing.expectEqual(@as(u32, 42), context.memo);
}

test "S8 regression: ReactiveGraph nested batches, topological flush order, and effects added mid-flush" {
    const owner = try @import("owner.zig").SignalOwner.init(std.testing.allocator);
    defer owner.deinit();
    const Scope = @import("scope.zig").Scope;
    const scope = try Scope.init(std.testing.allocator, null, owner);
    defer scope.dispose();

    const a = try scope.createSignal(i32, 1);
    const b = try scope.createSignal(i32, 10);
    const State = struct {
        a: *@TypeOf(a.*),
        b: *@TypeOf(b.*),
        scope: *Scope,
        log: [8]u8 = undefined,
        log_len: usize = 0,
        mid_added: bool = false,
        mid_runs: usize = 0,
        last_sum: i32 = 0,

        fn push(self: *@This(), tag: u8) void {
            if (self.log_len < self.log.len) {
                self.log[self.log_len] = tag;
                self.log_len += 1;
            }
        }

        fn sumMemo(self: *@This()) i32 {
            self.push('M');
            return self.a.get() + self.b.get();
        }

        fn midEffect(self: *@This()) void {
            _ = self.b.get();
            self.mid_runs += 1;
            self.push('N');
        }
    };

    var st = State{ .a = a, .b = b, .scope = scope };
    const memo = try scope.createMemo(i32, &st, State.sumMemo);
    const Outer = struct {
        st: *State,
        memo: *@TypeOf(memo.*),
        fn run(ctx: *@This()) void {
            ctx.st.last_sum = ctx.memo.get();
            ctx.st.push('E');
            if (!ctx.st.mid_added and ctx.st.last_sum == 22) {
                ctx.st.mid_added = true;
                // Effect created mid-flush runs its initial pass cleanly and tracks b for future writes.
                ctx.st.scope.createEffect(ctx.st, State.midEffect) catch unreachable;
            }
        }
    };
    var outer = Outer{ .st = &st, .memo = memo };
    try scope.createEffect(&outer, Outer.run);
    // Initial run: memo ('M') then effect ('E')
    try std.testing.expectEqualStrings("ME", st.log[0..st.log_len]);
    try std.testing.expectEqual(@as(i32, 11), st.last_sum);
    st.log_len = 0;

    // Nested batches: inner endBatch must NOT flush early; outermost endBatch flushes once in topological order.
    owner.beginBatch();
    a.set(2);
    owner.beginBatch();
    b.set(20);
    owner.endBatch();
    try std.testing.expectEqual(@as(usize, 0), st.log_len);
    owner.endBatch();

    // Outermost flush: memo recomputes once ('M'), then effect runs once ('E'), creates mid-flush effect ('N').
    try std.testing.expectEqualStrings("MEN", st.log[0..st.log_len]);
    try std.testing.expectEqual(@as(i32, 22), st.last_sum);
    try std.testing.expectEqual(@as(usize, 1), st.mid_runs);

    // Subsequent write to b triggers both memo/outer effect and the effect added mid-flush.
    st.log_len = 0;
    b.set(30);
    try std.testing.expectEqual(@as(i32, 32), st.last_sum);
    try std.testing.expectEqual(@as(usize, 2), st.mid_runs);
}
