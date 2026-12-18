/// VirtualList Component
///
/// Virtual scroll list: only renders visible item nodes (+ overscan buffer), so 30k+ data
/// rows need only N actual nodes.
///
/// Design (react-window / Flutter ListView.builder / floating-ui):
/// 1. Fixed-height mode: O(1) locate, peak performance
/// 2. Node pool reuse: items scrolled out are recycled to the pool, new ones updated from it
/// 3. Integrated with ScrollArea: reuses Apple scroll physics (rubberband/spring/momentum)
/// 4. Retained mount() API: Scope manages all lifetimes
///
/// Usage:
/// ```zig
/// const vl = try VirtualList(.{
///     .item_count = 30000,
///     .item_height = 32,
///     .width = 300,
///     .height = 400,
/// }).mount(scope, cx, struct {
///     fn render(node: *Node, index: usize, cx_ptr: *Cx) void {
///         node.text = .{ .content = "..." };
///     }
/// }.render);
/// try parent.appendChild(cx.allocator, vl.container);
///
/// // dynamic item count:
/// virtual_list.updateItemCount(vl.state, 50000);
///
/// // scroll to position:
/// virtual_list.scrollToIndex(vl.state, 500);
/// ```
const std = @import("std");
const Allocator = std.mem.Allocator;
const core = @import("core").ui_core;
const view = @import("core").internal.view;
const Cx = core.Cx;
const Node = core.Node;
const box = core.box;
const Color = core.Color;
const Padding = core.Padding;
const scroll_area = @import("../scroll_area/mod.zig");
const a11y_collection = @import("core").internal.a11y_collection;
const ScrollState = scroll_area.ScrollState;
const ScrollDirection = scroll_area.ScrollDirection;
const reactive = @import("core").internal.reactive;
const Scope = reactive.Scope;
const Source = reactive.Source;
pub const measurements = @import("measurements.zig");
pub const Measurements = measurements.Measurements;
pub const ItemKey = measurements.ItemKey;

/// VirtualList properties
pub const VirtualListProps = struct {
    /// total item count (can pass signal/derived: on change update row
    /// count redraw visible)
    item_count: Source(usize) = .{ .value = 0 },
    /// data version: row count same but content changed swap value (or
    /// derive from data signal), redraw visible rows
    data_version: Source(u64) = .{ .value = 0 },
    /// Fixed height of each item (px)
    item_height: f32 = 32,
    /// Container width
    width: ?f32 = null,
    /// Container height
    height: ?f32 = null,
    /// Additional rows rendered outside viewport (overscan top and bottom)
    overscan: usize = 5,
    /// Padding
    padding: Padding = Padding.ZERO,
    /// Container background color
    background: Color = Color.TRANSPARENT,
    /// Scroll speed multiplier
    scroll_speed: f32 = 1,
    /// Scroll direction (default vertical)
    scroll_direction: ScrollDirection = .vertical,
    /// Nested scrolling at the edges, thumb visibility and the scroller gutter, as on the list's ScrollArea
    /// (`ScrollAreaProps.overscroll_y` / `overscroll_x` / `scrollbars` / `scrollbar_gutter`).
    overscroll_y: scroll_area.OverscrollBehavior = .auto,
    overscroll_x: scroll_area.OverscrollBehavior = .auto,
    scrollbars: scroll_area.ScrollbarVisibility = .auto,
    scrollbar_gutter: scroll_area.ScrollbarGutter = .none,
    /// Content width (for horizontal scrolling, null = determined by layout)
    content_width: ?f32 = null,
    /// Optional: returns height (px) per item. When set, enters **variable-height mode**.
    ///
    /// null (default) -> all items use `item_height`.
    /// non-null -> total height, visible range, spacer, ensureVisible all use prefix sums.
    /// Callback must be pure and stable per index: it is called multiple times per frame,
    /// and values varying within one frame make scroll geometry inconsistent.
    item_height_fn: ?*const fn (index: usize, user_context: ?*anyopaque) f32 = null,
    /// Context passed to `item_height_fn` (usually same as render's user_context).
    item_height_context: ?*anyopaque = null,

    /// **Dynamic measurement mode**: item heights are content-determined, measured and
    /// recorded by the component.
    ///
    /// Three height modes:
    /// - default (none set) -> uniform `item_height`, O(1) positioning, fastest.
    /// - `item_height_fn` -> variable height but **pre-calculable** (e.g., diff rows:
    ///   code lines 20, hunk header 28). No measurement needed, geometry resolved at once.
    /// - `measure_items = true` -> variable height and **unknown upfront** (e.g.,
    ///   auto-wrapped comments, chat bubbles). Items are initially sized via
    ///   `estimate_item_height`; after layout the actual height is read back and
    ///   recorded, and scroll position is compensated.
    ///
    /// If `item_height_fn` is also set, it takes precedence (cheaper and exact).
    measure_items: bool = false,
    /// Placeholder height for unmeasured items. More accurate = smoother scrollbar.
    estimate_item_height: f32 = 32,
    /// Optional: index -> stable key. When set, measured heights follow **data**
    /// rather than position, so inserting a row at the head keeps subsequent rows'
    /// measurements valid.
    /// null = use index itself (head insertions/deletions require re-measure).
    item_key_fn: ?*const fn (index: usize, user_context: ?*anyopaque) measurements.ItemKey = null,
    /// Context passed to `item_key_fn` (null = reuse render's user_context).
    item_key_context: ?*anyopaque = null,
    /// Optional: text for assistive tech on item index; write to buf and return the slice.
    ///
    /// The list exposes **all** data rows to VoiceOver (not just the dozen or so rendered).
    /// Rendered rows are read directly; unrendered (off-screen) rows are read here, defaulting
    /// to "Row N" if unset. Invoked when AT queries: must be read-only, cheap, non-allocating,
    /// and preserve UI state.
    item_label_fn: ?*const fn (index: usize, buf: []u8, user_context: ?*anyopaque) []const u8 = null,
    /// Context passed to `item_label_fn` (null = reuse render's user_context).
    item_label_context: ?*anyopaque = null,
    /// Move the content node by the scroll offset (`translate_y`). false: the list never writes the
    /// content node's `translate_y` (updateVisibleItems and the programmatic scroll entries
    /// alike) because an outer scroll owner (e.g. an enclosing ScrollArea) moves the rows; the
    /// list still computes the visible range from `scroll_state.scroll_y`.
    translate_content: bool = true,
    /// **Embedded mode**: the list lives inside `scroll_owner`'s content (an enclosing ScrollArea,
    /// usually next to other content: a header, a live tail) and that ScrollArea is the only
    /// scroll / clip owner. The list then builds no ScrollArea of its own: its container is a plain
    /// box as tall as the whole list, and each pass derives the visible window from where the
    /// container sits in the owner's viewport. Everything that would move the list's own scroll
    /// offset moves the owner's instead: measurement compensation (the owner's `scroll_y` and
    /// `content_height` are corrected in the same pass, so rows measured above the reader do not
    /// shift what is on screen), `scrollToIndex` / `scrollIndexIntoView` / `ensureVisible`, and the
    /// assistive-technology scroll. `width` / `padding` / `background` apply to the container;
    /// `height`, `scroll_speed`, `scroll_direction`, `content_width` and `translate_content` have
    /// no effect (the content never carries a scroll translate).
    ///
    /// Ownership: the container must be mounted (at any depth) inside `scroll_owner.content`, so
    /// the owner outlives the list. The list never touches the owner's nodes, hooks or events; it
    /// only reads the owner's rects and calls `scroll_area.setScrollY` on it.
    scroll_owner: ?scroll_area.ScrollAreaResult = null,
    /// `measure_items` mode: keep measuring the rows that are shown. By default a row is measured
    /// once and its slot is then locked to that height until `invalidateMeasurement` /
    /// `refreshRange` -- right for rows whose height only changes when the caller re-renders
    /// them. true: shown rows are never locked; every pass reads their laid-out height again and
    /// the geometry (and the scroll position, by the re-measure anchoring rule) follows in the
    /// same frame. For rows that change height on their own: a disclosure inside the row, text
    /// that re-wraps when the list gets a new width, content that streams in.
    observe_item_resize: bool = false,
    /// `measure_items` mode: called from the per-frame pass whenever layout records a row's height
    /// for the first time or with a new value. For a caller that keeps measured heights across
    /// mounts of the same data (see `seedItemEstimate`). Must be cheap and must not change the
    /// list.
    on_item_measured: ?*const fn (index: usize, height: f32, user_context: ?*anyopaque) void = null,
    /// Context passed to `on_item_measured` (null = reuse render's user_context).
    on_item_measured_context: ?*anyopaque = null,
};

/// Item render callback: user populates item node content via this function.
/// - node: pre-allocated item container (sized), user sets text/background/children
/// - index: item index in data source [0, item_count)
/// - cx: UI context
pub const RenderItemFn = *const fn (node: *Node, index: usize, cx: *Cx) void;
pub const RenderItemWithContextFn = *const fn (node: *Node, index: usize, cx: *Cx, user_context: ?*anyopaque) void;
/// Item render callback that also receives the list's own scope (`mountScoped`). That scope owns
/// the pool slots and is retired with the list container, so content mounted under it (e.g. via
/// `ui.view.renderInto`) is released with its slot on recycle *and* with the list when the list
/// itself is freed -- never left behind in a longer-lived caller scope.
pub const RenderItemScopedFn = *const fn (node: *Node, index: usize, scope: *Scope, cx: *Cx, user_context: ?*anyopaque) void;

/// How the list populates a slot (exactly one callback form per list).
const RenderCallback = union(enum) {
    plain: RenderItemFn,
    with_context: RenderItemWithContextFn,
    scoped: RenderItemScopedFn,
};

/// VirtualList internal state (lifecycle managed via Scope)
pub const VirtualListState = struct {
    /// item_count / data_version as dynamic source effect: update row count and
    /// redraw visible rows when changed
    fn sourceEffect(self: *VirtualListState) void {
        const count = self.props.item_count.read(true);
        const version = self.props.data_version.read(true);
        if (count == self.item_count and version == self.shown_version) return;
        self.shown_version = version;
        updateItemCount(self, count);
    }

    props: VirtualListProps,
    /// Current row count (props.item_count is data source, this is applied value)
    item_count: usize,
    /// Applied data version
    shown_version: u64 = 0,
    render: RenderCallback,
    render_user_context: ?*anyopaque = null,
    /// The list's own scope (bound to the container): owner of the pool slots and of everything
    /// the scoped render callback mounts into them.
    scope: *Scope,
    cx: *Cx,

    /// ScrollArea's scroll state pointer. Embedded mode (`scroll_owner`): the list's own record of
    /// its window (`scroll_y` = how far the list's top is above the owner's viewport top,
    /// `viewport_height` = the owner's), refreshed by every pass; no node or event reads it.
    scroll_state: *ScrollState,

    /// ScrollArea's outer container (viewport)
    container_node: *Node,
    /// Content container (ScrollArea's content node). Also a11y semantic collection
    /// table node.
    content_node: *Node,
    /// a11y semantic collection data era: advanced when dataset changes
    /// (updateItemCount). Rows created by AT in prior era destroyed/rebuilt on new
    /// era. Scrolling, rebinding, height changes do not count.
    a11y_generation: u64 = 1,
    /// Spacer node for height (top spacer, positions visible items correctly)
    top_spacer: *Node,
    /// Bottom spacer (fills remaining height, scrollbar accuracy)
    bottom_spacer: *Node,

    /// Node pool: fixed-size item nodes
    pool_nodes: []*Node,
    pool_size: usize,
    /// Data index bound to each pool node (null = idle/hidden)
    pool_bindings: []?usize,
    /// Kept rows: a bound slot whose row left the visible range while the user was interacting
    /// with it (`Cx.isUserRelevant`, or a neighbour of the focused row) is not recycled; it stays
    /// mounted out of the flow at its data position (outside the viewport, so clipped and never
    /// hit). Per slot: 0 = not kept, else the order in which it became kept (eviction picks the
    /// oldest non-focus row first). Indexed like `pool_nodes` (slot indices survive `growPool`).
    pool_kept: [max_pool_size]u32 = @splat(0),
    /// Number of kept slots (<= max_kept_rows); 0 keeps the kept-row work off every pass.
    kept_count: usize = 0,
    kept_seq: u32 = 0,

    /// `item_key_fn` lists: the rows at the top of the viewport as of the last pass, by key, so
    /// `updateItemCount` can find them in the new data and keep them where they are on screen
    /// (the keys must be read before the data changes, which is before the caller calls it).
    anchor_rows: [anchor_candidates]AnchorRow = undefined,
    anchor_len: usize = 0,
    /// Total content height as of the last pass (the geometry `anchor_rows` were taken from).
    anchor_total: f32 = 0,
    /// Embedded mode: how far the owner's viewport top was below the list's top in the last pass
    /// (0: the list starts at or below the viewport top).
    owner_relative: f32 = 0,

    /// Pending aligned programmatic scroll (`measure_items` mode, standalone): see `ScrollPin`.
    scroll_pin: ?ScrollPin = null,

    /// What the last `updateItemCount` did about the rows at the viewport top (see
    /// `AnchorResult`).
    last_anchor: AnchorResult = .none,

    /// Previous frame's visible range
    prev_start: usize = 0,
    prev_end: usize = 0,
    /// Whether first render initialized
    initialized: bool = false,
    /// Whether the prior complete rebind finished. growPool failure, slot exhaustion and
    /// reorderPoolNodes failure all mean "degrade this frame, retry next", but the
    /// updateVisibleItems early return only checks prev_start/prev_end, so an unchanged range
    /// never retries; missing rows and wrong order persist until the user scrolls.
    /// Set this flag to force a complete pass next frame.
    rebind_incomplete: bool = false,
    /// The render callback returns void, so failure is only `catch return` and leaves an
    /// incomplete row undrawn. The callback calls `markPoolNodeRenderIncomplete(node)` at the
    /// failure point: the slot unbinds immediately (subtree cleared) and is marked incomplete;
    /// next frame updateVisibleItems re-slots and re-calls for the same data index.
    /// Separate from rebind_incomplete because the end of updateVisibleItems overwrites it.
    render_retry_pending: bool = false,
    /// Persistent callback failure backoff: no ceiling, intervals
    /// grow. Otherwise continuous OOM on one row makes VL drop range each frame,
    /// full pass + markLayoutDirty every frame, frame loop never stops. streak =
    /// consecutive failure passes, wait = frames to skip before retry (1,3,7,15,31,60).
    render_retry_streak: u8 = 0,
    render_retry_wait: u16 = 0,

    /// Dynamic measurement ledger (null when measure_items = false).
    measured: ?*Measurements = null,
    /// Prior frame scroll_y, used for scroll direction detection, fed to re-measure
    /// anchor criteria.
    prev_scroll_y: f32 = 0,
    scroll_direction: measurements.ScrollDirection = .idle,

    allocator: Allocator,

    /// In dynamic measurement mode.
    /// Have geometry ledger (prefix sums + binary search).
    /// Both `measure_items` and `item_height_fn` variable modes hold ledger.
    pub inline fn hasLedger(self: *const VirtualListState) bool {
        return self.measured != null;
    }

    /// In **re-measurement mode**: heights are unknown upfront; layout measures then records.
    ///
    /// Distinct from `hasLedger`: `item_height_fn` also has a ledger, but its heights are
    /// caller-provided authority, never measured/re-measured. Conflating them would let
    /// measurement overwrite `item_height_fn` rows and break the caller's geometry contract.
    pub inline fn isMeasured(self: *const VirtualListState) bool {
        return self.measured != null and self.props.measure_items and
            self.props.item_height_fn == null;
    }

    /// Height of item at index. Uniform mode always `item_height`.
    pub fn itemHeight(self: *const VirtualListState, index: usize) f32 {
        if (self.measured) |m| {
            // sizeOf read-only on sizes/estimate, no prefix-sum mutation, so usable in
            // const context.
            return m.sizeOf(index);
        }
        const f = self.props.item_height_fn orelse return self.props.item_height;
        const h = f(index, self.props.item_height_context);
        // Height must be positive and finite: 0 or NaN make "which item" division
        // infinite-loop.
        return if (std.math.isFinite(h) and h > 0) h else self.props.item_height;
    }

    /// Sum of heights [0, index), i.e., top y of item at index.
    pub fn offsetOf(self: *const VirtualListState, index: usize) f32 {
        if (self.measured) |m| {
            // Prefix sum is cached, reading requires mutable ref; const here is
            // "logically read-only".
            return @constCast(m).offsetOf(index);
        }
        // No ledger = uniform height mode.
        return @as(f32, @floatFromInt(index)) * self.props.item_height;
    }

    pub fn totalContentHeight(self: *const VirtualListState) f32 {
        if (self.measured) |m| {
            return @constCast(m).totalHeight();
        }
        return @as(f32, @floatFromInt(self.item_count)) * self.props.item_height;
    }

    fn normalizedViewportHeight(self: *const VirtualListState) f32 {
        var vh = self.scroll_state.viewport_height;
        if (!std.math.isFinite(vh) or vh < 0) vh = 0;
        return vh;
    }

    /// Logical scroll position (no rubber-band bonus), used for virtualization
    /// index math. Avoids overscroll animation pushing visible range to wrong
    /// indices, causing "list blank".
    fn normalizedLogicalScrollY(self: *const VirtualListState) f32 {
        const count = self.item_count;
        const ih = self.props.item_height;
        if (count == 0 or ih <= 0) return 0;

        const vh = self.normalizedViewportHeight();
        const total_h = self.totalContentHeight();
        const max_scroll = @max(@as(f32, 0), total_h - vh);

        var scroll_y = self.scroll_state.scroll_y;
        if (!std.math.isFinite(scroll_y) or scroll_y < 0) scroll_y = 0;
        if (scroll_y > max_scroll) scroll_y = max_scroll;
        return scroll_y;
    }

    /// Compute visible item range [start, end) from scroll_y
    pub fn visibleRange(self: *const VirtualListState) struct { start: usize, end: usize } {
        const scroll_y = self.normalizedLogicalScrollY();
        const vh = self.normalizedViewportHeight();
        const ih = self.props.item_height;
        const count = self.item_count;
        const overscan = self.props.overscan;

        if (count == 0 or ih <= 0) return .{ .start = 0, .end = 0 };
        if (vh <= 0) {
            return .{ .start = 0, .end = @min(count, overscan + 1) };
        }

        // Dynamic measurement: prefix sum cached, binary-search first item, forward
        // scan to end (O(log n + visible row count)).
        if (self.measured) |m| {
            const r = @constCast(m).range(scroll_y, vh);
            return .{
                .start = r.start -| overscan,
                .end = @min(count, r.end + overscan),
            };
        }

        // Only uniform mode remains: both variable modes hold ledger, returned above.

        // Viewport start item (floor)
        const raw_start_unclamped: usize = if (scroll_y <= 0) 0 else @intFromFloat(@floor(scroll_y / ih));
        const raw_start: usize = @min(raw_start_unclamped, count - 1);
        const start = if (raw_start > overscan) raw_start - overscan else 0;

        // Viewport end item (ceil + overscan)
        const raw_end_f = (scroll_y + vh) / ih;
        const raw_end: usize = if (raw_end_f <= 0) 0 else @min(count, @as(usize, @intFromFloat(@ceil(raw_end_f))));
        var end = @min(count, raw_end + overscan);
        if (end <= start) end = @min(count, start + 1);

        return .{ .start = start, .end = end };
    }

    /// `translate_content = false`: the content translate an outer scroll owner wrote, to put
    /// back after a scroll_area programmatic entry (which writes it) moved only `scroll_y`.
    fn keepContentTranslate(self: *const VirtualListState) ?f32 {
        return if (self.props.translate_content) null else self.content_node.style.translate_y;
    }

    /// Embedded mode: the owner's viewport (container less padding) in window coordinates.
    fn ownerViewport(owner: scroll_area.ScrollAreaResult) a11y_collection.Rect {
        const viewport = owner.content.parent orelse owner.container;
        const r = viewport.globalRect();
        const pad = viewport.style.contentInsets();
        return .{ .x = r.x + pad.left, .y = r.y + pad.top, .w = @max(0, r.w - pad.horizontal()), .h = @max(0, r.h - pad.vertical()) };
    }

    /// Embedded mode: the list's top in the owner's content coordinates (the owner `scroll_y`
    /// that puts the list's first row at the top of the owner's viewport).
    fn ownerOffset(self: *const VirtualListState, owner: scroll_area.ScrollAreaResult) f32 {
        return self.container_node.globalRect().y - owner.content.globalRect().y;
    }

    /// What a pass needs to hand the list's scroll corrections to the owner afterwards.
    const OwnerWindow = struct {
        owner: scroll_area.ScrollAreaResult,
        /// Distance of the list's top above the owner's viewport top (>= 0), before the pass.
        relative: f32,
        total_before: f32,
        /// `scroll_y` the pass started from (`relative` clamped to the list's own range).
        before: f32,
    };

    /// Embedded mode: read the window from the owner (null: not embedded, or the owner has no
    /// laid-out viewport yet -- the pass then keeps the previous window).
    fn readOwnerWindow(self: *VirtualListState) ?OwnerWindow {
        const owner = self.props.scroll_owner orelse return null;
        const viewport = ownerViewport(owner);
        if (!(viewport.h > 0)) return null;
        const relative = @max(@as(f32, 0), viewport.y - self.container_node.globalRect().y);
        const total_before = self.totalContentHeight();
        const before = std.math.clamp(relative, 0, @max(@as(f32, 0), total_before - viewport.h));
        self.scroll_state.viewport_height = viewport.h;
        self.scroll_state.scroll_y = before;
        self.scroll_state.bonus_y = 0;
        self.scroll_state.bonus_velocity = 0;
        self.owner_relative = relative;
        return .{ .owner = owner, .relative = relative, .total_before = total_before, .before = before };
    }

    /// Embedded mode: the pass changed the list's geometry above the reader (measurement
    /// compensation, or the list's end moved while the reader is at / below it): move the owner by
    /// the same amount, in the same pass, so what is on screen stays where it is.
    fn writeOwnerWindow(self: *VirtualListState, window: OwnerWindow) void {
        const total = self.totalContentHeight();
        // Reader below the whole list (in content that follows it): the list's entire height
        // change is above the reader. Otherwise the list's own anchoring decided (`scroll_y`).
        const adjustment = if (window.relative >= window.total_before)
            total - window.total_before
        else
            self.scroll_state.scroll_y - window.before;
        if (!(@abs(adjustment) > 0.1)) return;
        const owner = window.owner;
        // The owner re-reads its content height from layout after this pass; clamp against the
        // new height now so a correction at the end of the content is not lost.
        owner.state.content_height = @max(@as(f32, 0), owner.state.content_height + total - window.total_before);
        scroll_area.setScrollY(owner.state, owner.content, @max(@as(f32, 0), owner.state.scroll_y + adjustment));
    }

    fn restoreContentTranslate(self: *VirtualListState, keep: ?f32) void {
        if (keep) |y| self.content_node.style.translate_y = y;
    }

    /// Core: update visible items each frame
    pub fn updateVisibleItems(self: *VirtualListState) void {
        const window = self.readOwnerWindow();
        self.updateWindow();
        if (window) |w| self.writeOwnerWindow(w);
    }

    fn updateWindow(self: *VirtualListState) void {
        // Dynamic measurement: backfill true item heights from **prior layout** into
        // ledger, then compute geometry. Order is critical—must precede totalContentHeight()
        // or this frame still uses stale heights, spacer and content mismatch, scroll
        // drifts.
        self.releasePinIfMoved();
        self.collectMeasurements();

        // VirtualList self-manages content height to prevent ScrollArea overwrite
        // causing index/offset mismatch.
        const total_h = self.totalContentHeight();
        self.scroll_state.external_content_height = true;
        if (self.scroll_state.content_height != total_h) {
            self.scroll_state.content_height = total_h;
        }
        const height_needs_update = switch (self.content_node.style.height) {
            .px => |v| v != total_h,
            else => true,
        };
        if (height_needs_update) {
            self.content_node.style.height = .{ .px = total_h };
            self.content_node.markLayoutDirty();
        }

        // Clamp logical scroll_y first, prevent out-of-bounds index after content
        // height changes.
        const normalized_scroll_y = self.normalizedLogicalScrollY();
        if (normalized_scroll_y != self.scroll_state.scroll_y) {
            self.scroll_state.scroll_y = normalized_scroll_y;
            self.scroll_state.bonus_y = 0;
            self.scroll_state.bonus_velocity = 0;
        }
        // A pinned programmatic scroll re-aligns with the heights measured so far.
        self.applyScrollPin();

        // Preserve rubber-band animation but cap VirtualList overshoot, prevent
        // full-screen blank.
        const vh = self.normalizedViewportHeight();
        if (vh > 0 and std.math.isFinite(self.scroll_state.bonus_y)) {
            const max_bonus = vh * 0.45;
            if (self.scroll_state.bonus_y > max_bonus) {
                self.scroll_state.bonus_y = max_bonus;
                self.scroll_state.bonus_velocity = 0;
            } else if (self.scroll_state.bonus_y < -max_bonus) {
                self.scroll_state.bonus_y = -max_bonus;
                self.scroll_state.bonus_velocity = 0;
            }
        }

        // Force-sync content offset (with finite-check fallback), ensure virtualization
        // index matches visual position.
        var effective_y = self.scroll_state.effectiveScrollY();
        if (!std.math.isFinite(effective_y)) {
            self.scroll_state.bonus_y = 0;
            self.scroll_state.bonus_velocity = 0;
            effective_y = self.scroll_state.scroll_y;
        }
        // Quantize to physical pixel grid like scroll event layer, else per-frame
        // sub-pixel translate causes text jitter/blur on Retina.
        const desired_translate_y = -self.scroll_state.snapToPixel(effective_y);
        if (self.props.translate_content and self.props.scroll_owner == null and self.content_node.style.translate_y != desired_translate_y) {
            self.content_node.style.translate_y = desired_translate_y;
            self.content_node.markHitLayerMotionPropDirty();
        }

        const range = self.visibleRange();
        self.recordAnchorRows();
        const start = range.start;
        const end = range.end;
        const ih = self.props.item_height;

        // Update spacer heights. Variable/measurement mode uses prefix sum, else spacer
        // height and actual content height mismatch, scroll position drifts.
        const variable_geometry = self.hasLedger();
        const top_h = if (variable_geometry)
            self.offsetOf(start)
        else
            @as(f32, @floatFromInt(start)) * ih;
        const bottom_h = if (variable_geometry)
            @max(@as(f32, 0), self.totalContentHeight() - self.offsetOf(end))
        else
            @as(f32, @floatFromInt(self.item_count -| end)) * ih;
        const spacers_changed = !styleHeightEq(self.top_spacer, top_h) or
            !styleHeightEq(self.bottom_spacer, bottom_h);
        self.top_spacer.style.height = .{ .px = top_h };
        self.bottom_spacer.style.height = .{ .px = bottom_h };

        // Callback retry backoff: skip full pass if in wait window (range unchanged),
        // full pass on range change (includes retry).
        const retry_waiting = self.rebind_incomplete and self.render_retry_wait > 0 and
            start == self.prev_start and end == self.prev_end and self.initialized;
        if (retry_waiting) self.render_retry_wait -= 1;
        if (start == self.prev_start and end == self.prev_end and self.initialized and (!self.rebind_incomplete or retry_waiting)) {
            // Visible range unchanged, uniform/pre-known mode done here. But
            // **measurement mode** has one more task: newly-measured rows must lock .fit to
            // px, and if spacer changed, re-layout. Skip this, rows stay .fit, ledger and
            // actual render diverge, scroll drifts.
            if (self.pinMeasuredHeights() or spacers_changed) self.content_node.markLayoutDirty();
            // Kept rows are re-judged every pass (relevance can end without the range changing:
            // a blur, a closed popover) and follow their data position (measured heights).
            if (self.kept_count > 0 and self.reclaimOutOfRange(start, end)) self.content_node.markLayoutDirty();
            return;
        }

        // Full pass reached: "pending retry" mark from refreshRange (via rebind_incomplete)
        // now honored, clear it. Callback failure this pass re-sets it, merged into
        // rebind_incomplete at pass end.
        self.render_retry_pending = false;

        // Reclaim no-longer-visible nodes; rows the user is interacting with are kept.
        _ = self.reclaimOutOfRange(start, end);

        // Dynamic pool expansion: viewport may be larger after grow layout than at
        // mount estimate; kept rows hold slots too.
        var needed = (end - start) + self.kept_count;
        var incomplete = false;
        if (needed > self.pool_size) {
            // Safe to degrade: growPool is transactional (inner errdefer rolls back half-built
            // allocations; pool_size / pool_nodes / pool_bindings stay self-consistent). Failing to
            // expand just means fewer visible rows this frame; `findFreeSlot() orelse continue`
            // below
            // handles a missing slot. **Retry next frame** via rebind_incomplete: if the pool can
            // grow
            // (under max_pool_size) but did not grow enough, mark the pass incomplete.
            self.growPool(needed) catch {};
            // Shown rows come before kept ones: a pool that cannot grow gives up its kept rows
            // (the focused row last) rather than leave visible rows unbound.
            if (needed > self.pool_size and self.kept_count > 0) {
                self.evictKeptForRoom(needed - self.pool_size);
                needed = (end - start) + self.kept_count;
            }
            if (needed > self.pool_size and self.pool_size < max_pool_size) incomplete = true;
        }

        // Render items newly in visible range
        var item_idx = start;
        while (item_idx < end) : (item_idx += 1) {
            // Check node already bound to this index
            if (self.isBound(item_idx)) continue;

            // Take free slot from pool; missing means pool short, retry next frame (see
            // rebind_incomplete).
            const slot = self.findFreeSlot() orelse {
                if (self.pool_size < max_pool_size) incomplete = true;
                continue;
            };
            self.pool_bindings[slot] = item_idx;
            const node = self.pool_nodes[slot];
            // Variable height: each slot gets that item's height; uniform gets ih.
            // Measurement mode unmeasured rows get .fit, content expands them.
            self.applySlotHeight(node, item_idx);
            node.style.overflow = .visible;
            self.clearSlotNode(node);
            // Tell a11y layer this pool node carries item item_idx: node not in tree,
            // content under that item's cell. Row identity is data, not pool node, rebind
            // doesn't affect VoiceOver cursor (docs/A11Y_ARCHITECTURE.md 12).
            node.behavior.interaction.a11y = .{
                .collection_item = @intCast(@min(item_idx, std.math.maxInt(u32))),
            };
            // Call user render function to populate content
            self.renderSlot(node, item_idx);
            // The row callback may write the slot with any entry (raw or not): invalidate it
            // so no cross-frame cache replays its previous binding.
            node.markRenderDirty();
        }

        // Bound rows must also lock height: rebind_incomplete spans several frames of
        // full passes, lock can't defer (cross-review noted "stalled incomplete delays
        // locking indefinitely").
        _ = self.pinMeasuredHeights();

        // Reorder pool nodes in content by data index. Failure (OOM) leaves order old:
        // new slots after bottom_spacer, visible rows misaligned, must re-do next frame.
        if (!self.reorderPoolNodes()) incomplete = true;

        self.prev_start = start;
        self.prev_end = end;
        self.initialized = true;
        // Callback incomplete this pass -> force full pass next frame (index now unbound,
        // re-slot and re-call). Interval backoff per failure streak: 1,3,7,15,31,60 frames
        self.rebind_incomplete = incomplete or self.render_retry_pending;
        if (self.render_retry_pending) {
            self.render_retry_streak = @min(self.render_retry_streak + 1, 6);
            const wait: u16 = (@as(u16, 1) << @intCast(self.render_retry_streak)) - 1;
            self.render_retry_wait = @min(wait, 60);
        } else {
            self.render_retry_streak = 0;
            self.render_retry_wait = 0;
        }
        self.render_retry_pending = false;

        self.content_node.markLayoutDirty();
    }

    // -- a11y semantic collection (a11y/collection.zig Provider) --

    fn a11yProvider(self: *VirtualListState) a11y_collection.Provider {
        return .{ .ctx = self, .vtable = &a11y_vtable };
    }

    const a11y_vtable = a11y_collection.Provider.VTable{
        .count = a11yCount,
        .data_generation = a11yGeneration,
        .viewport = a11yViewport,
        .content_size = a11yContentSize,
        .item_rect = a11yItemRect,
        .index_at = a11yIndexAt,
        .scroll_offset = a11yScrollOffset,
        .apply_scroll = a11yApplyScroll,
        .label = a11yLabel,
    };

    fn fromCtx(ctx: *anyopaque) *VirtualListState {
        return @ptrCast(@alignCast(ctx));
    }

    fn a11yCount(ctx: *anyopaque) u32 {
        return @intCast(@min(fromCtx(ctx).item_count, std.math.maxInt(u32)));
    }

    fn a11yGeneration(ctx: *anyopaque) u64 {
        return fromCtx(ctx).a11y_generation;
    }

    /// Viewport = container minus padding. Content starts at (0,0) in viewport,
    /// shifted up by scroll_y.
    fn a11yViewport(ctx: *anyopaque) a11y_collection.Rect {
        const self = fromCtx(ctx);
        const viewport = if (self.props.scroll_owner != null) self.container_node else self.content_node.parent orelse self.container_node;
        const r = viewport.globalRect();
        const pad = viewport.style.contentInsets();
        if (self.props.scroll_owner != null) {
            // Embedded: the rows are laid out from the container's top and the owner scrolls
            // them, so "the viewport at offset 0" is the container's top plus the list's offset.
            return .{
                .x = r.x + pad.left,
                .y = r.y + pad.top + self.scroll_state.scroll_y,
                .w = @max(0, r.w - pad.horizontal()),
                .h = self.normalizedViewportHeight(),
            };
        }
        return .{
            .x = r.x + pad.left,
            .y = r.y + pad.top,
            .w = @max(0, r.w - pad.horizontal()),
            .h = self.normalizedViewportHeight(),
        };
    }

    fn a11yContentSize(ctx: *anyopaque) a11y_collection.Size {
        const self = fromCtx(ctx);
        return .{ .w = a11yViewport(ctx).w, .h = self.totalContentHeight() };
    }

    fn a11yItemRect(ctx: *anyopaque, index: u32) a11y_collection.Rect {
        const self = fromCtx(ctx);
        return .{
            .x = 0,
            .y = self.offsetOf(index),
            .w = a11yViewport(ctx).w,
            .h = self.itemHeight(index),
        };
    }

    fn a11yIndexAt(ctx: *anyopaque, y: f32) ?u32 {
        const self = fromCtx(ctx);
        const count = self.item_count;
        if (count == 0 or !std.math.isFinite(y) or y < 0) return null;
        if (y >= self.totalContentHeight()) return null;
        // Binary search prefix sum: first item whose bottom exceeds y. Uniform mode
        // offsetOf is multiply, same applies.
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.offsetOf(mid + 1) <= y) lo = mid + 1 else hi = mid;
        }
        return @intCast(@min(lo, count - 1));
    }

    fn a11yScrollOffset(ctx: *anyopaque) f32 {
        return fromCtx(ctx).scroll_state.scroll_y;
    }

    /// Pump-safe call: snap to offset (native scrollRowToVisible has no animation).
    fn a11yApplyScroll(ctx: *anyopaque, offset: f32) void {
        const self = fromCtx(ctx);
        if (self.props.scroll_owner) |owner| {
            scroll_area.setScrollY(owner.state, owner.content, @max(@as(f32, 0), self.ownerOffset(owner) + offset));
            self.content_node.markLayoutDirty();
            self.cx.requestRedraw();
            return;
        }
        const keep = self.keepContentTranslate();
        scroll_area.setScrollY(self.scroll_state, self.content_node, offset);
        self.restoreContentTranslate(keep);
        self.content_node.markLayoutDirty();
    }

    fn a11yLabel(ctx: *anyopaque, index: u32, buf: []u8) []const u8 {
        const self = fromCtx(ctx);
        const f = self.props.item_label_fn orelse return "";
        const user = self.props.item_label_context orelse self.render_user_context;
        return f(index, buf, user);
    }

    /// Unbind a slot: hide, clear subtree, exit a11y tree. Shared path for scroll-
    /// out and render-failure reclaim.
    fn recycleSlot(self: *VirtualListState, slot: usize) void {
        const node = self.pool_nodes[slot];
        self.unkeepSlot(slot);
        node.style.height = .{ .px = 0 };
        node.style.overflow = .hidden;
        // Slot-level container reused, but item-level subtree and identity must clear
        // on unbind, else hidden slot continues exposing stale children/test_id.
        self.clearSlotNode(node);
        node.clearTestId();
        // Slot must exit a11y tree post-unbind (a11y=null + unfocusable when projection
        // layer drops). Else reclaimed hidden rows linger in tree as listitems, AT sees
        // bunch of stale offscreen content.
        node.behavior.interaction.a11y = null;
        self.pool_bindings[slot] = null;
    }

    // -- Pinned programmatic scroll (see `ScrollPin`) --

    /// Pin `index` / `alignment` after a programmatic scroll wrote its estimated target.
    fn pinScrollTarget(self: *VirtualListState, index: usize, alignment: scroll_area.ScrollAlign) void {
        if (!self.isMeasured() or self.props.scroll_owner != null or index >= self.item_count) return;
        self.scroll_pin = .{
            .index = index,
            .alignment = alignment,
            .passes_left = max_pin_passes,
            .expected_y = self.scroll_state.scroll_y,
            .input_serial = self.scroll_state.input_serial,
        };
        self.cx.requestRedraw();
    }

    /// Start of a pass: the pin goes as soon as anything but the list moved the offset (wheel,
    /// gesture, momentum, scrollbar drag -- `input_serial` -- or another programmatic scroll).
    /// The ScrollArea clamping the offset into its current range (the first layout of a list
    /// whose viewport was still 0 high, a resize) is not a move.
    fn releasePinIfMoved(self: *VirtualListState) void {
        const pin = self.scroll_pin orelse return;
        const ss = self.scroll_state;
        if (ss.input_serial != pin.input_serial) {
            self.scroll_pin = null;
            return;
        }
        const clamped = std.math.clamp(pin.expected_y, 0, @max(@as(f32, 0), ss.maxScrollY()));
        const kept = @abs(ss.scroll_y - pin.expected_y) <= 0.5 or @abs(ss.scroll_y - clamped) <= 0.5;
        if (!kept) self.scroll_pin = null;
    }

    /// After this pass's measurements: put the pinned row where it was asked to be with the heights
    /// known now. Released once a pass needs no correction and every row in the viewport is
    /// measured, after `max_pin_passes` passes, or when the row is gone.
    fn applyScrollPin(self: *VirtualListState) void {
        var p = self.scroll_pin orelse return;
        if (p.index >= self.item_count) {
            self.scroll_pin = null;
            return;
        }
        const ss = self.scroll_state;
        const vh = self.normalizedViewportHeight();
        const top = self.offsetOf(p.index);
        const h = self.itemHeight(p.index);
        const raw: f32 = switch (p.alignment) {
            .start, .nearest => top,
            .end => top + h - vh,
            .center => top + (h - vh) / 2,
        };
        const target = std.math.clamp(raw, 0, @max(@as(f32, 0), self.totalContentHeight() - vh));
        const corrected = @abs(target - ss.scroll_y) > 0.01;
        if (corrected) {
            ss.scroll_y = target;
            ss.bonus_y = 0;
            ss.bonus_velocity = 0;
            self.prev_scroll_y = target;
        }
        p.passes_left -= 1;
        if ((!corrected and self.viewportMeasured()) or p.passes_left == 0) {
            self.scroll_pin = null;
            return;
        }
        p.expected_y = ss.scroll_y;
        self.scroll_pin = p;
        // Measurement of the rows bound now happens in the next frame: ask for it.
        self.cx.requestRedraw();
    }

    /// Every row intersecting the viewport has a measured height.
    fn viewportMeasured(self: *VirtualListState) bool {
        const m = self.measured orelse return true;
        const r = m.range(self.scroll_state.scroll_y, self.normalizedViewportHeight());
        var i = r.start;
        while (i < r.end) : (i += 1) if (!m.hasMeasurement(i)) return false;
        return true;
    }

    // -- Anchoring across data changes (see `anchor_rows`) --

    /// First row whose bottom lies below `y` (O(log n) on the prefix sums; O(1) uniform).
    fn firstRowAt(self: *const VirtualListState, y: f32) usize {
        const count = self.item_count;
        if (count == 0) return 0;
        if (!self.hasLedger()) {
            const ih = self.props.item_height;
            if (!(ih > 0) or !(y > 0)) return 0;
            const f = @floor(y / ih);
            return if (f >= @as(f32, @floatFromInt(count - 1))) count - 1 else @intFromFloat(f);
        }
        var lo: usize = 0;
        var hi: usize = count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.offsetOf(mid) + self.itemHeight(mid) <= y) lo = mid + 1 else hi = mid;
        }
        return @min(lo, count - 1);
    }

    /// Note the rows at the viewport top (keyed lists only). Keys are read again only when the
    /// first row changed (data changes reset the notes, see `updateItemCount`), so a resting or
    /// slowly scrolling list pays one search; the tops are taken every time (a row above or among
    /// the noted ones may have been re-measured).
    fn recordAnchorRows(self: *VirtualListState) void {
        if (self.props.item_key_fn == null) return;
        const count = self.item_count;
        self.anchor_total = self.totalContentHeight();
        if (count == 0) {
            self.anchor_len = 0;
            return;
        }
        const first = self.firstRowAt(self.normalizedLogicalScrollY());
        if (self.anchor_len > 0 and self.anchor_rows[0].index == first) {
            for (self.anchor_rows[0..self.anchor_len]) |*a| a.top = self.offsetOf(a.index);
            return;
        }
        var n: usize = 0;
        var i = first;
        while (i < count and n < anchor_candidates) : (i += 1) {
            self.anchor_rows[n] = .{ .index = i, .key = keyAt(self, i).?, .top = self.offsetOf(i) };
            n += 1;
        }
        self.anchor_len = n;
    }

    /// Index of `key` in the current data, looked up near where it was: the index shifted by the
    /// count change first (a pure head insert / delete), then the old index, then outwards from
    /// both (the change was mostly above the row / mostly below it) up to `anchor_search_radius`
    /// rows each. Never a scan of the data.
    fn findKeyNear(self: *const VirtualListState, key: ItemKey, old_index: usize, old_count: usize) ?usize {
        const count = self.item_count;
        if (count == 0) return null;
        const icount: isize = @intCast(count);
        const old: isize = @intCast(old_index);
        const shifted: isize = old + icount - @as(isize, @intCast(old_count));
        const centres = [2]isize{ shifted, old };
        const n_centres: usize = if (shifted == old) 1 else 2;
        for (centres[0..n_centres]) |c| {
            if (c >= 0 and c < icount and keyAt(self, @intCast(c)).? == key) return @intCast(c);
        }
        var r: isize = 1;
        while (r <= anchor_search_radius) : (r += 1) {
            var any_in_range = false;
            for (centres[0..n_centres]) |c| {
                for ([2]isize{ c - r, c + r }) |i| {
                    if (i < 0 or i >= icount) continue;
                    any_in_range = true;
                    if (keyAt(self, @intCast(i)).? == key) return @intCast(i);
                }
            }
            if (!any_in_range) break;
        }
        return null;
    }

    const AnchorShift = union(AnchorResult) { none, kept: f32, lost };

    /// After the data changed (ledger already at the new count): how far the noted rows moved in
    /// content coordinates -- the first one still present decides. `.none`: nothing to
    /// compensate (no keys, at the very top, nothing noted); `.lost`: none of the noted rows is
    /// found nearby.
    fn anchorShift(self: *const VirtualListState, old_count: usize, old_scroll_y: f32) AnchorShift {
        if (self.props.item_key_fn == null or self.anchor_len == 0) return .none;
        if (self.props.scroll_owner != null) {
            // The list starts at or below the viewport top: it follows its head.
            if (!(self.owner_relative > 0)) return .none;
            // The reader is in content after the list: the list's whole change is above it.
            if (self.owner_relative >= self.anchor_total) return .{ .kept = self.totalContentHeight() - self.anchor_total };
        } else if (!(old_scroll_y > 0)) return .none;
        for (self.anchor_rows[0..self.anchor_len]) |a| {
            const index = self.findKeyNear(a.key, a.index, old_count) orelse continue;
            return .{ .kept = self.offsetOf(index) - a.top };
        }
        return .lost;
    }

    /// Move the scroll offset by `delta` as a correction, not a scroll: momentum, a rubber band
    /// and a scrollbar drag in progress go on from the new offset (the drag's grab point is
    /// rebased so the thumb stays under the pointer). `old_content_height` is the extent the
    /// drag mapping was made with.
    /// Returns the offset change applied (after clamping).
    fn shiftScroll(ss: *ScrollState, content: *Node, delta: f32, old_content_height: f32, write_translate: bool) f32 {
        const pointer = if (ss.scrollbar_dragging) dragPointerOffset(ss, old_content_height) else null;
        const from = ss.scroll_y;
        ss.scroll_y = std.math.clamp(ss.scroll_y + delta, 0, ss.maxScrollY());
        // Content moved with the offset: not a scroll (scroll-dismissed popovers read this).
        ss.content_shift_y += @as(f64, ss.scroll_y) - @as(f64, from);
        if (pointer) |dy| {
            const track_h = ss.scrollbarTrackSpan() - ss.scrollbarHeight() - 4;
            const max = ss.maxScrollY();
            if (track_h > 0) ss.scrollbar_grab_scroll_y = ss.scroll_y - dy / track_h * max;
        }
        if (write_translate) {
            content.style.translate_y = ss.contentTranslateY();
            content.markHitLayerMotionPropDirty();
        }
        return ss.scroll_y - from;
    }

    /// Pointer travel since the thumb was grabbed, recovered from the drag mapping
    /// (`scroll_y = grab + dy / track * max`) as it was with `content_height`.
    fn dragPointerOffset(ss: *ScrollState, content_height: f32) ?f32 {
        const now = ss.content_height;
        ss.content_height = content_height;
        defer ss.content_height = now;
        const track_h = ss.scrollbarTrackSpan() - ss.scrollbarHeight() - 4;
        const max = ss.maxScrollY();
        if (!(track_h > 0) or !(max > 0)) return null;
        return (ss.scroll_y - ss.scrollbar_grab_scroll_y) / max * track_h;
    }

    // -- Kept rows (see `pool_kept`) --

    const KeepReason = enum { focus, neighbour, relevant };

    /// Data index of the bound row that holds keyboard focus (null: focus is elsewhere). The
    /// focus handle is resolved through the registry, like `Cx.isUserRelevant` (a released node
    /// never matches).
    fn focusedRowIndex(self: *const VirtualListState) ?usize {
        const focused = self.cx.node_registry.resolve(self.cx.focus_manager.current_focus_handle, null) orelse return null;
        var cur: *const Node = focused;
        while (cur.parent) |parent| : (cur = parent) {
            if (parent != self.content_node) continue;
            for (self.pool_nodes, self.pool_bindings) |node, binding| if (node == cur) return binding;
            return null;
        }
        return null;
    }

    fn keepReason(self: *VirtualListState, slot: usize, index: usize, focus_index: ?usize) ?KeepReason {
        if (focus_index) |f| {
            if (index == f) return .focus;
            // Tab / Shift+Tab out of the focused row land in a mounted row.
            if (index + 1 == f or index == f + 1) return .neighbour;
        }
        return if (self.cx.isUserRelevant(self.pool_nodes[slot])) .relevant else null;
    }

    /// Unbind the rows outside [start, end), except the ones the user is interacting with (at
    /// most `max_kept_rows`; over the cap the oldest non-focus kept rows are recycled first). A
    /// kept row that is back inside the range returns to the flow. Only rows outside the range
    /// are judged, so the cost follows the rows leaving the range plus the kept ones, not the
    /// list. Returns whether any slot changed.
    fn reclaimOutOfRange(self: *VirtualListState, start: usize, end: usize) bool {
        var changed = false;
        var focus_index: ?usize = null;
        var focus_known = false;
        var kept: [max_pool_size]u16 = undefined;
        var kept_n: usize = 0;
        for (self.pool_bindings, 0..) |binding, slot| {
            const idx = binding orelse continue;
            if (idx >= start and idx < end) {
                if (self.pool_kept[slot] != 0) {
                    self.unkeepSlot(slot);
                    changed = true;
                }
                continue;
            }
            if (!focus_known) {
                focus_index = self.focusedRowIndex();
                focus_known = true;
            }
            if (self.keepReason(slot, idx, focus_index) == null) {
                self.recycleSlot(slot);
                changed = true;
                continue;
            }
            if (self.pool_kept[slot] == 0) {
                self.kept_seq +%= 1;
                if (self.kept_seq == 0) self.kept_seq = 1;
                self.pool_kept[slot] = self.kept_seq;
                self.kept_count += 1;
            }
            kept[kept_n] = @intCast(slot);
            kept_n += 1;
        }
        while (kept_n > max_kept_rows) {
            const victim = self.oldestKept(kept[0..kept_n], focus_index) orelse break;
            self.recycleSlot(kept[victim]);
            kept[victim] = kept[kept_n - 1];
            kept_n -= 1;
            changed = true;
        }
        for (kept[0..kept_n]) |slot| {
            if (self.placeKeptSlot(slot)) changed = true;
        }
        return changed;
    }

    /// Position in `slots` of the oldest kept row other than the focused one; the focused row
    /// only when `focus_index` is null (no focus to protect) or it is the last one left.
    fn oldestKept(self: *const VirtualListState, slots: []const u16, focus_index: ?usize) ?usize {
        var best: ?usize = null;
        for (slots, 0..) |slot, i| {
            if (focus_index) |f| if (self.pool_bindings[slot] == f) continue;
            if (best == null or self.pool_kept[slot] < self.pool_kept[slots[best.?]]) best = i;
        }
        if (best == null and slots.len > 0) return 0;
        return best;
    }

    /// The pool cannot hold the shown rows and the kept ones: recycle kept rows (oldest
    /// non-focus first, the focused row last) until `room` slots are free or none is kept.
    fn evictKeptForRoom(self: *VirtualListState, room: usize) void {
        var kept: [max_pool_size]u16 = undefined;
        var kept_n: usize = 0;
        for (self.pool_kept[0..self.pool_size], 0..) |seq, slot| if (seq != 0) {
            kept[kept_n] = @intCast(slot);
            kept_n += 1;
        };
        const focus_index = self.focusedRowIndex();
        var freed: usize = 0;
        while (freed < room and kept_n > 0) : (freed += 1) {
            const victim = self.oldestKept(kept[0..kept_n], focus_index) orelse break;
            self.recycleSlot(kept[victim]);
            kept[victim] = kept[kept_n - 1];
            kept_n -= 1;
        }
    }

    /// Take a kept slot out of the flow at its row's data position (content coordinates). The
    /// absolute box sits at the content's top edge plus its top margin: no inset (that would
    /// allocate the style extension on every kept row).
    fn placeKeptSlot(self: *VirtualListState, slot: usize) bool {
        const node = self.pool_nodes[slot];
        const y = self.offsetOf(self.pool_bindings[slot].?);
        if (node.style.position == .absolute and node.style.margin.top == y) return false;
        node.style.position = .absolute;
        node.style.margin.top = y;
        node.markLayoutDirty();
        return true;
    }

    /// Back in the flow (shown again, or recycled).
    fn unkeepSlot(self: *VirtualListState, slot: usize) void {
        if (self.pool_kept[slot] == 0) return;
        self.pool_kept[slot] = 0;
        self.kept_count -= 1;
        const node = self.pool_nodes[slot];
        node.style.position = .relative;
        node.style.margin.top = 0;
        node.markLayoutDirty();
    }

    /// Mark render failure: accept only current bound pool node; post-unbind this
    /// pass marks incomplete.
    fn markSlotRenderIncomplete(self: *VirtualListState, node: *Node) bool {
        for (self.pool_nodes, 0..) |pn, slot| {
            if (pn != node) continue;
            if (self.pool_bindings[slot] == null) return false;
            self.recycleSlot(slot);
            self.render_retry_pending = true;
            self.rebind_incomplete = true;
            self.content_node.markLayoutDirty();
            return true;
        }
        return false;
    }

    /// Measurement mode: lock already-measured bound rows from .fit to px. Return
    /// whether any locked.
    fn pinMeasuredHeights(self: *VirtualListState) bool {
        if (!self.isMeasured() or self.props.observe_item_resize) return false;
        var pinned_any = false;
        for (self.pool_bindings, 0..) |binding, slot| {
            const idx = binding orelse continue;
            const node = self.pool_nodes[slot];
            const want = self.measured.?.sizeOf(idx);
            if (self.measured.?.hasMeasurement(idx) and !styleHeightEq(node, want)) {
                node.style.height = .{ .px = want };
                pinned_any = true;
            }
        }
        return pinned_any;
    }

    /// Dynamic measurement: backfill true heights from the prior layout into the ledger.
    ///
    /// Timing (premise of the feature): frame flow is `layout -> tick (before_render hooks) ->
    /// re-layout if a hook marked dirty`. This runs in the hook, so rect comes from the **first**
    /// layout of the frame, i.e. true content height after .fit expansion. Backfill then marks
    /// dirty and the second layout in the same frame uses corrected geometry, with no
    /// "wrong for one frame then jump" flicker.
    fn collectMeasurements(self: *VirtualListState) void {
        // `item_height_fn` mode also holds ledger (for prefix cache + binary search),
        // but its heights are **caller-provided authority**, can't be overwritten by
        // layout measurement.
        if (!self.isMeasured()) return;
        const m = self.measured orelse return;

        // Scroll direction: re-measure anchor needs it (suppress compensation when
        // scrolling up, avoid cascading shift).
        const cur_y = self.scroll_state.scroll_y;
        if (cur_y > self.prev_scroll_y + 0.01) {
            self.scroll_direction = .forward;
        } else if (cur_y < self.prev_scroll_y - 0.01) {
            self.scroll_direction = .backward;
        }
        self.prev_scroll_y = cur_y;

        var total_adjust: f32 = 0;
        for (self.pool_bindings, 0..) |binding, slot| {
            const idx = binding orelse continue;
            const node = self.pool_nodes[slot];
            const h = node.rectFromWorldOrFallback().h;
            // h <= 0 = row not yet laid out (bound this frame). Don't treat as "measured
            // to 0" in ledger, or row locks to 0 height permanently and never re-measures.
            if (!(h > 0)) continue;

            const known = m.hasMeasurement(idx);
            const out = m.applyMeasurement(idx, h, cur_y, self.scroll_direction);
            total_adjust += out.scroll_adjustment;
            if (self.props.on_item_measured) |report| if (out.changed or (!known and m.hasMeasurement(idx))) {
                report(idx, h, self.props.on_item_measured_context orelse self.render_user_context);
            };
        }

        if (total_adjust != 0) {
            // Compensation must happen **atomically** with this frame's geometry rebuild:
            // scroll_y and prefix sum update together in frame, user sees one consistent
            // frame.
            const max_scroll = @max(@as(f32, 0), m.totalHeight() - self.normalizedViewportHeight());
            const adjusted = std.math.clamp(cur_y + total_adjust, 0, max_scroll);
            self.scroll_state.scroll_y = adjusted;
            self.prev_scroll_y = adjusted;
            // Compensation is "correction" not "scroll": don't leave momentum/bounce, else
            // inertia amplifies it.
            self.scroll_state.bonus_y = 0;
            self.scroll_state.bonus_velocity = 0;
        }
        m.consumeAdjustment();
    }

    /// Slot height: measurement mode lets content expand (.fit), then locks to the measured value.
    ///
    /// Lock to px after measuring rather than keep .fit: the locked height is determinate for
    /// layout and strictly matches the ledger; a perpetual .fit makes the ledger and the actual
    /// render compute separately, so spacer and content height mismatch and scroll drifts.
    fn applySlotHeight(self: *VirtualListState, node: *Node, index: usize) void {
        // Criterion must be isMeasured, not `measured != null`: `item_height_fn` mode also holds a
        // ledger (for prefix sum + binary search) but never writes sizes, so hasMeasurement() is
        // always false. Using `measured != null` would make **every row** .fit, height set by
        // content while the ledger reserves space per callback (e.g. 40px reserved, 10px rendered).
        if (self.isMeasured()) {
            const m = self.measured.?;
            if (m.hasMeasurement(index) and !self.props.observe_item_resize) {
                node.style.height = .{ .px = m.sizeOf(index) };
            } else {
                // Never measured: let content set height, read true value post-layout.
                node.style.height = .{ .fit = .{} };
            }
            return;
        }
        // Uniform + item_height_fn: height is known authority, lock directly.
        node.style.height = .{ .px = self.itemHeight(index) };
    }

    /// Reclaim slot must destroy old subtree, prevent user render only resetting
    /// children.len from leaking.
    /// Populate a (cleared) pool slot through the list's render callback.
    fn renderSlot(self: *VirtualListState, node: *Node, index: usize) void {
        switch (self.render) {
            .plain => |f| f(node, index, self.cx),
            .with_context => |f| f(node, index, self.cx, self.render_user_context),
            .scoped => |f| f(node, index, self.scope, self.cx, self.render_user_context),
        }
    }

    fn clearSlotNode(self: *VirtualListState, node: *Node) void {
        while (node.children.items.len > 0) {
            const child = node.children.items[node.children.items.len - 1];
            self.cx.detachChild(node, child);
            self.cx.freeNode(child);
        }
        node.markRuntimeIndexDirty();
    }

    /// Expand pool to new_size (triggered when actual viewport exceeds mount estimate)
    fn growPool(self: *VirtualListState, new_size: usize) !void {
        const target = @min(max_pool_size, new_size + 2); // margin of 2
        if (target <= self.pool_size) return;
        const old_size = self.pool_size;

        const new_nodes = try self.allocator.alloc(*Node, target);
        errdefer self.allocator.free(new_nodes);
        const new_bindings = try self.allocator.alloc(?usize, target);
        errdefer self.allocator.free(new_bindings);

        // Copy old pool
        @memcpy(new_nodes[0..old_size], self.pool_nodes);
        @memcpy(new_bindings[0..old_size], self.pool_bindings);
        @memset(new_bindings[old_size..target], null);

        var created_count: usize = 0;
        errdefer {
            for (0..created_count) |offset| {
                const node = new_nodes[old_size + offset];
                if (node.parent == self.content_node) {
                    self.content_node.removeChildIncremental(node);
                }
                self.cx.invalidateReferencesTo(node);
                node.destroy(self.allocator);
            }
        }

        // Initialize new slots as idle/hidden nodes
        for (old_size..target) |i| {
            const item_node = try box(self.cx, .{
                .width = .{ .grow = .{} },
                .height = .{ .px = 0 },
                .flex_shrink = 0,
                .overflow = .hidden,
            }, .{});
            new_nodes[i] = item_node;
            created_count += 1;
            try self.content_node.appendChild(self.allocator, item_node);
        }

        // Free old array
        self.allocator.free(self.pool_nodes);
        self.allocator.free(self.pool_bindings);

        self.pool_nodes = new_nodes;
        self.pool_bindings = new_bindings;
        self.pool_size = target;
    }

    fn isBound(self: *const VirtualListState, data_idx: usize) bool {
        for (self.pool_bindings) |binding| {
            if (binding) |idx| {
                if (idx == data_idx) return true;
            }
        }
        return false;
    }

    fn findFreeSlot(self: *const VirtualListState) ?usize {
        for (self.pool_bindings, 0..) |binding, i| {
            if (binding == null) return i;
        }
        return null;
    }

    /// Reorder pool nodes in content.children by data index. All pool nodes (hidden ones
    /// included) always stay in children so destroy does not leak. Fails (OOM) -> order
    /// stale: new slots after bottom_spacer, visible rows misaligned, must re-do
    /// next frame. False = order unsettled (allocation failed), caller arranges
    /// retry.
    fn reorderPoolNodes(self: *VirtualListState) bool {
        const content = self.content_node;

        // Collect valid bound (data_index, pool_slot) pairs
        var active_count: usize = 0;
        var active_pairs: [max_pool_size]IndexSlotPair = undefined;
        for (self.pool_bindings, 0..) |binding, i| {
            if (binding) |idx| {
                if (active_count < max_pool_size) {
                    active_pairs[active_count] = .{ .data_idx = idx, .pool_slot = i };
                    active_count += 1;
                }
            }
        }

        // Sort by data_index (insertion sort, small count)
        const pairs = active_pairs[0..active_count];
        if (pairs.len > 1) {
            for (1..pairs.len) |i| {
                const key = pairs[i];
                var j: usize = i;
                while (j > 0 and pairs[j - 1].data_idx > key.data_idx) {
                    pairs[j] = pairs[j - 1];
                    j -= 1;
                }
                pairs[j] = key;
            }
        }

        // Rebuild children: [top_spacer, active_items_sorted, inactive_items, bottom_spacer].
        // All pool nodes always in children so content.destroy() recursively destroys them.
        var ordered_nodes = @as(std.ArrayList(*Node), .empty);
        defer ordered_nodes.deinit(self.allocator);
        ordered_nodes.ensureTotalCapacity(self.allocator, self.pool_size + 2) catch return false;
        ordered_nodes.appendAssumeCapacity(self.top_spacer);

        // Add active nodes first (sorted by data index)
        var active_set: [max_pool_size]bool = @as([max_pool_size]bool, @splat(false));
        for (pairs) |pair| {
            ordered_nodes.appendAssumeCapacity(self.pool_nodes[pair.pool_slot]);
            if (pair.pool_slot < max_pool_size) active_set[pair.pool_slot] = true;
        }
        // Then add inactive nodes (height 0, no layout impact)
        for (0..self.pool_size) |i| {
            if (!active_set[i]) {
                ordered_nodes.appendAssumeCapacity(self.pool_nodes[i]);
            }
        }
        ordered_nodes.appendAssumeCapacity(self.bottom_spacer);
        content.replaceChildOrder(self.allocator, ordered_nodes.items) catch return false;
        return true;
    }
};

const IndexSlotPair = struct {
    data_idx: usize,
    pool_slot: usize,
};

/// Whether node's current style height is already `want` pixels.
/// .fit / .grow treated as "not equal", they haven't locked to a value yet.
fn styleHeightEq(node: *const Node, want: f32) bool {
    return switch (node.style.height) {
        .px => |v| v == want,
        else => false,
    };
}

pub const max_pool_size = 256;

/// Upper bound on kept rows (see `VirtualListState.pool_kept`).
pub const max_kept_rows: usize = 8;

/// Pending aligned scroll (`measure_items` mode, standalone list): `scrollIndexIntoView` /
/// `scrollToIndex` / `scrollToEnd` write a target computed from estimated heights; the rows around
/// it are measured over the next frames and each pass re-aligns the offset with the real heights.
/// Released when a pass needs no correction and the viewport is fully measured, after
/// `max_pin_passes` passes (estimates that never settle cannot re-layout forever), when anything
/// else moves the offset (user scroll input of any kind, another programmatic scroll), or when the
/// data changes (`updateItemCount`: the index may name another row now).
pub const ScrollPin = struct {
    index: usize,
    /// Resolved (never `.nearest`).
    alignment: scroll_area.ScrollAlign,
    passes_left: u8,
    /// Offset the list left after its last write; anything else moved it.
    expected_y: f32,
    input_serial: u64,
};
/// Upper bound on the passes one pin may correct.
pub const max_pin_passes: u8 = 8;

/// Outcome of `updateItemCount` anchoring.
pub const AnchorResult = enum {
    /// Nothing to keep: no `item_key_fn`, at the very top, or no row noted yet.
    none,
    /// A noted row was found again; the offset keeps it where it was on screen.
    kept,
    /// Rows were noted but none of them was found near where it was (all deleted or moved
    /// farther than the bounded search): the offset was left as it was.
    lost,
};

/// A row noted at the viewport top for `updateItemCount` anchoring (content coordinates).
const AnchorRow = struct { index: usize, key: ItemKey, top: f32 };
/// Rows noted per pass: the first visible one, then fallbacks when it was deleted.
const anchor_candidates = 3;
/// How far a noted row is looked for around its shifted and its old index (each side of each).
const anchor_search_radius = 512;
/// Upper bound on `item_key_fn` calls one `updateItemCount` spends: looking for the noted rows,
/// then noting the rows at the (new) top again.
pub const max_anchor_probes: usize = anchor_candidates * (3 + 4 * anchor_search_radius);

/// Result of `VirtualListBuilder.rows`: integrated via `viewMount` into ui.view.
pub fn VirtualListRows(comptime Ctx: type, comptime row_fn: anytype) type {
    const what = "VirtualList.rows";
    _ = view.callbackIsComponent(@TypeOf(row_fn), if (Ctx == void) 1 else 2, what);
    return struct {
        builder: VirtualListBuilder,
        ctx: Ctx,

        const Self = @This();
        const State = view.CallbackState(Ctx);

        pub fn viewMount(self: Self, scope: *Scope, cx: *Cx) !core.ViewParts {
            const st = try State.create(scope, self.ctx);
            const r = try self.builder.mountScoped(scope, cx, @ptrCast(st), render);
            return .{ .root = r.container };
        }

        /// Row scopes open under the list's own scope (`list_scope`), not the caller's: freeing
        /// the list container retires every bound row with it.
        fn render(node: *Node, index: usize, list_scope: *Scope, cx: *Cx, user: ?*anyopaque) void {
            const st: *State = @ptrCast(@alignCast(user.?));
            view.renderInto(list_scope, cx, node, row_fn, st.ctx, .{index}, what) catch {
                _ = markPoolNodeRenderIncomplete(node);
            };
        }
    };
}

/// Create VirtualList: `W.VirtualList(.{ .item_count = rows_len, .item_height = 28 }).mount(scope,
/// cx, render)`
pub fn VirtualList(props: anytype) VirtualListBuilder {
    return .{ .props = reactive.props.coerce(VirtualListProps, props) };
}

pub const VirtualListBuilder = struct {
    props: VirtualListProps,

    /// ui.view integration: the row function returns a view element, usable directly as a ui.view
    /// child: `W.VirtualList(.{ .item_count = n, .item_height = 32 }).rows(ctx, row)`.
    /// Row function: `fn (Ctx, usize) E` / `fn (usize) E` (ctx = `{}`), or component form
    /// `fn (Ctx, usize, *Scope, *Cx) !*Node`. Each row gets its own subscope bound to the row
    /// root: when the row scrolls out (freeNode), the subscope's effects are destroyed with it.
    pub fn rows(self: VirtualListBuilder, ctx: anytype, comptime row_fn: anytype) VirtualListRows(@TypeOf(ctx), row_fn) {
        return .{ .builder = self, .ctx = ctx };
    }

    const MountResult = struct { container: *Node, state: *VirtualListState };

    /// Retained-mode mount: create VirtualList and return container node + state handle
    ///
    /// render_fn: user-provided item render callback, invoked each time item enters visible range
    pub fn mount(
        self: VirtualListBuilder,
        scope: *Scope,
        cx: *Cx,
        render_fn: RenderItemFn,
    ) !MountResult {
        return self.mountWithContext(scope, cx, null, render_fn, null);
    }

    /// Mount with context: for render function needing external state access
    pub fn mountWithContext(
        self: VirtualListBuilder,
        scope: *Scope,
        cx: *Cx,
        user_context: ?*anyopaque,
        render_fn: ?RenderItemFn,
        render_with_context_fn: ?RenderItemWithContextFn,
    ) !MountResult {
        const render: RenderCallback = if (render_with_context_fn) |f| .{ .with_context = f } else .{ .plain = render_fn orelse noopRenderItem };
        return self.mountImpl(scope, cx, user_context, render);
    }

    /// Mount with a scoped render callback: the callback receives the list's own scope, which
    /// owns the slots. Use it whenever slot content carries scope-owned state (effects, signal
    /// subscriptions, resources), so that state is retired with the list as well as with the slot.
    pub fn mountScoped(
        self: VirtualListBuilder,
        scope: *Scope,
        cx: *Cx,
        user_context: ?*anyopaque,
        render_fn: RenderItemScopedFn,
    ) !MountResult {
        return self.mountImpl(scope, cx, user_context, .{ .scoped = render_fn });
    }

    fn mountImpl(
        self: VirtualListBuilder,
        scope: *Scope,
        cx: *Cx,
        user_context: ?*anyopaque,
        render: RenderCallback,
    ) !MountResult {
        const my_scope = try scope.childScope();
        errdefer my_scope.dispose();
        var resources_owned = false;
        const allocator = cx.allocator;
        const p = self.props;
        reactive.checkBorrow(scope, p.item_count);
        reactive.checkBorrow(scope, p.data_version);
        const count0 = p.item_count.peek();

        // Ledger is built for both variable-height modes:
        //   measure_items -> estimate + backfill after layout
        //   item_height_fn -> height known, used directly as estimate_fn, never backfilled
        // The latter is not for "measurement" but to get Measurements' **prefix cache + binary
        // search**; a per-frame O(n) linear scan would time out on 5000+ row diffs scrolled deep.
        const use_measured = p.measure_items or p.item_height_fn != null;
        const measured: ?*Measurements = if (use_measured) blk: {
            const m = try my_scope.allocator.create(Measurements);
            m.* = Measurements.init(allocator, .{
                .count = count0,
                .estimate = p.estimate_item_height,
                .estimate_fn = p.item_height_fn,
                .estimate_ctx = p.item_height_context,
                .key_fn = p.item_key_fn,
                // key_ctx defaults to render's user_context if unset, saves caller passing same
                // context twice.
                .key_ctx = p.item_key_context orelse user_context,
            });
            break :blk m;
        } else null;
        errdefer if (!resources_owned) {
            if (measured) |m| {
                m.deinit();
                my_scope.allocator.destroy(m);
            }
        };

        // Compute total content height. Measurement mode initially placeholders with
        // estimates, converges as true values measured.
        const total_h = if (measured) |m|
            m.totalHeight()
        else
            @as(f32, @floatFromInt(count0)) * p.item_height;

        // Standalone: ScrollArea as outer container (reuse scroll physics). Embedded
        // (`scroll_owner`): a plain box as tall as the list; the owner scrolls and clips.
        const sa: Shell = if (p.scroll_owner != null)
            try mountEmbeddedShell(my_scope, cx, p, total_h)
        else
            try mountScrollShell(my_scope, cx, p, total_h);

        errdefer cx.freeNode(sa.container);

        sa.container.component_name = "VirtualList";
        // a11y: container inferred as AXScrollArea from scroll container; content node
        // after state setup declared as table (semantic collection, see content a11y below).

        const scroll_state_ptr = sa.state;
        scroll_state_ptr.external_content_height = true;
        sa.content.style.height = .{ .px = total_h };
        sa.content.style.flex_shrink = 0;
        if (p.scroll_owner == null) if (p.content_width) |cw| {
            scroll_state_ptr.external_content_width = true;
            sa.content.style.width = .{ .px = cw };
        };

        // Create top/bottom spacer (pool nodes appended after them, see pre-create below)
        var top_spacer: *Node = undefined;
        var bottom_spacer: *Node = undefined;
        try view.mountScoped(my_scope, cx, sa.content, .{
            view.capture(&top_spacer, view.box(.{ .style = core.BoxStyle{
                .width = .{ .grow = .{} },
                .height = .{ .px = 0 },
                .flex_shrink = 0,
            } }, {})),
            view.capture(&bottom_spacer, view.box(.{ .style = core.BoxStyle{
                .width = .{ .grow = .{} },
                .height = .{ .px = total_h },
                .flex_shrink = 0,
            } }, {})),
        });
        top_spacer.frame_state.state_bits.flags.inspectable = false;
        bottom_spacer.frame_state.state_bits.flags.inspectable = false;

        // Compute pool size: how many rows fit in viewport + 2*overscan + buffer.
        // Measurement mode uses estimate, true heights often smaller so pool might grow, but
        // growPool expands to actual need on first frame, this just a reasonable start.
        const viewport_h = p.height orelse 400;
        // item_height = 0 / negative / NaN -> division gives inf, @intFromFloat panics directly:
        // both branches clamp to >= 1.
        const row_h_guess = if (use_measured)
            @max(@as(f32, 1), p.estimate_item_height)
        else
            @max(@as(f32, 1), p.item_height);
        const rows_f = @ceil(viewport_h / row_h_guess);
        const rows_in_viewport: usize = if (std.math.isFinite(rows_f) and rows_f > 0)
            @intFromFloat(@min(rows_f, @as(f32, @floatFromInt(max_pool_size))))
        else
            1;
        const pool_size = @min(max_pool_size, rows_in_viewport + 2 * p.overscan + 2);

        // Allocate node pool
        const pool_nodes = try allocator.alloc(*Node, pool_size);
        errdefer if (!resources_owned) allocator.free(pool_nodes);
        const pool_bindings = try allocator.alloc(?usize, pool_size);
        errdefer if (!resources_owned) allocator.free(pool_bindings);
        @memset(pool_bindings, null);

        // Pre-create item nodes in pool (initially hidden, added to content for correct
        // parent + no leak on destroy)
        for (0..pool_size) |i| {
            const item_node = try box(cx, .{
                .width = .{ .grow = .{} },
                .height = .{ .px = 0 },
                .flex_shrink = 0,
                .overflow = .hidden,
            }, .{});
            pool_nodes[i] = item_node;
            sa.content.appendChild(allocator, item_node) catch |err| {
                cx.freeNode(item_node);
                return err;
            };
        }

        // Allocate VirtualListState (lifecycle managed via Scope)
        const state = try my_scope.allocator.create(VirtualListState);
        errdefer if (!resources_owned) my_scope.allocator.destroy(state);
        state.* = .{
            .props = p,
            .item_count = count0,
            .shown_version = p.data_version.peek(),
            .render = render,
            .render_user_context = user_context,
            .scope = my_scope,
            .cx = cx,
            .scroll_state = scroll_state_ptr,
            .container_node = sa.container,
            .content_node = sa.content,
            .top_spacer = top_spacer,
            .bottom_spacer = bottom_spacer,
            .pool_nodes = pool_nodes,
            .pool_size = pool_size,
            .pool_bindings = pool_bindings,
            .measured = measured,
            .allocator = allocator,
        };
        try my_scope.registerResource(@ptrCast(state), struct {
            fn destroy(ptr: *anyopaque, alloc: Allocator) void {
                const s: *VirtualListState = @ptrCast(@alignCast(ptr));
                // Measurement ledger holds its own HashMap and prefix array, must deinit before
                // destroy or leak (they use cx.allocator, not scope-tracked).
                if (s.measured) |m| {
                    m.deinit();
                    alloc.destroy(m);
                }
                s.allocator.free(s.pool_nodes);
                s.allocator.free(s.pool_bindings);
                alloc.destroy(s);
            }
        }.destroy);

        resources_owned = true;

        // Row count / data_version when dynamic source: effect-driven (first run same as
        // snapshot, no-op). Must build before scope binding below: no failing steps after binding.
        if (!p.item_count.isStatic() or !p.data_version.isStatic()) {
            try my_scope.createEffect(state, VirtualListState.sourceEffect);
        }

        // Retire the whole list scope when its container is freed, including
        // the nested ScrollArea scope. No fallible work follows this binding.
        try core.bindScopeToNode(my_scope, sa.container);

        // Store VirtualListState pointer in content.hooks.slots.anim_state (content node
        // doesn't use animation, field safe). Must attach **before** initial render, callback
        // may call markPoolNodeRenderIncomplete(node) within first pass to backtrack parent for
        // state.
        sa.content.meta.per_frame.hooks.slots.anim_state = @ptrCast(state);
        // Update visible items each frame in content's on_before_render (hook only runs in
        // frame tick, attach early is no-op; markPoolNodeRenderIncomplete uses it for identity
        // check).
        sa.content.meta.per_frame.hooks.before_render.main = vlBeforeRender;
        // The hook only moves `content` (translate), resizes spacers/slots (layout-dirty) and
        // rebinds pool slots, and every rebound slot is marked render-dirty after the row callback
        // ran (updateVisibleItems / refreshRange), so whatever the callback wrote is never replayed stale. Rows
        // that stay bound are untouched and reusable across frames while scrolling.
        sa.content.frame_state.state_bits.flags.before_render_hook_descendants_cache_safe = true;

        // Semantic collection: content node as table exposes all data rows to assistive tech
        // (AXTable > AXRow > AXCell), decoupled from pool rendering. Collection bound to content,
        // unregistered by framework on node release; state released same scope, outlives content.
        sa.content.behavior.interaction.a11y = .{
            .role = .grid,
            .collection = state.a11yProvider(),
        };

        // Initial render of visible items
        state.updateVisibleItems();

        return .{ .container = sa.container, .state = state };
    }
};

fn noopRenderItem(_: *Node, _: usize, _: *Cx) void {}

/// The list's node frame: container (what the caller places), content (spacers + pool slots,
/// carries the per-frame hook and the semantic collection) and the scroll record.
const Shell = struct { container: *Node, content: *Node, state: *ScrollState };

fn mountScrollShell(my_scope: *Scope, cx: *Cx, p: VirtualListProps, total_h: f32) !Shell {
    const sa = try scroll_area.ScrollArea(.{
        .width = p.width,
        .height = p.height,
        .direction = p.scroll_direction,
        .content_height = total_h,
        .content_width = p.content_width,
        .scroll_speed = p.scroll_speed,
        .padding = p.padding,
        .background = p.background,
        .overscroll_y = p.overscroll_y,
        .overscroll_x = p.overscroll_x,
        .scrollbars = p.scrollbars,
        .scrollbar_gutter = p.scrollbar_gutter,
    }).mount(my_scope, cx);
    // Extract ScrollState from ScrollArea's event_context
    const scroll_event_ctx: *scroll_area.ScrollEventCtx = @ptrCast(@alignCast(
        sa.container.behavior.events.event_context.?,
    ));
    return .{ .container = sa.container, .content = sa.content, .state = scroll_event_ctx.state };
}

/// Embedded mode (`scroll_owner`): no ScrollArea, no scrollbars, no wheel handler -- a box as
/// tall as its content, and a scroll record nothing but the list reads.
fn mountEmbeddedShell(my_scope: *Scope, cx: *Cx, p: VirtualListProps, total_h: f32) !Shell {
    const state = try my_scope.createState(ScrollState, .{ .content_height = total_h });
    var content: *Node = undefined;
    const container = try view.render(my_scope, cx, view.box(.{ .style = core.BoxStyle{
        .direction = .column,
        .width = if (p.width) |w| .{ .px = w } else .{ .grow = .{} },
        .height = .{ .fit = .{} },
        .flex_shrink = 0,
        .background = p.background,
        .padding = p.padding,
    } }, .{
        view.capture(&content, view.box(.{ .style = core.BoxStyle{
            .direction = .column,
            .width = .{ .grow = .{} },
            .height = .{ .px = total_h },
            .flex_shrink = 0,
        } }, {})),
    }));
    return .{ .container = container, .content = content, .state = state };
}

/// content node's on_before_render callback
fn vlBeforeRender(content_node: *Node) void {
    if (content_node.meta.per_frame.hooks.slots.anim_state) |ptr| {
        const state: *VirtualListState = @ptrCast(@alignCast(ptr));
        state.updateVisibleItems();
    }
}

/// Update item_count (call when data source changes)
///
/// With `item_key_fn`, rows inserted or deleted above the reader do not move what is on screen:
/// the rows that were at the viewport top in the last pass are looked up by key near their old
/// index (bounded, see `max_anchor_probes`), the first one still present keeps its screen
/// position and the scroll offset absorbs the difference (embedded: the owner's). The offset is
/// corrected without stopping momentum or a scrollbar drag, and it is recorded as content moving
/// with the offset (`ScrollState.content_shift_y`), so popovers that close when their anchor
/// scrolls stay open. Not at the very top (scroll offset 0; embedded: the list starts at or below
/// the viewport top), where the list keeps showing its head; never without `item_key_fn`, where an
/// index is not an identity. The rows are noted again right away, so several calls before the
/// next frame are each anchored. `state.last_anchor` tells what happened (`.lost`: rows were
/// noted but none was found within the bounded search; the offset was left alone).
pub fn updateItemCount(state: *VirtualListState, new_count: usize) void {
    const old_count = state.item_count;
    const old_scroll_y = state.scroll_state.scroll_y;
    const old_content_height = state.scroll_state.content_height;
    state.item_count = new_count;
    // The index a pinned scroll names may be another row now.
    state.scroll_pin = null;
    // Contract is "call when data source changes": AT side row identity advances era.
    state.a11y_generation +%= 1;
    // Sync ledger row count. Note setCount **doesn't clear measurements**, they key-
    // domain, changing row count keeps old key heights valid (especially important with
    // item_key_fn: head insert won't re-measure tail).
    if (state.measured) |m| {
        m.setCount(new_count);
        // setCount exits early if count is unchanged, leaving pending_min and the prefix cache
        // stale.
        // But the contract is "call when data changes", and same-count data changes are common
        // (switch to same-row file, toggle side-by-side/inline), where item_height_fn return values
        // likely change too. Skipping the unconditional mark-dirty makes itemHeight() read the live
        // callback while offsetOf() reads the stale cache, so geometry self-contradicts
        // (e.g. itemHeight=100 but offsetOf(1)=40: rows overlap, scrollbar 2.5x short).
        m.markAllDirty();
    }
    // Ledger at the new count (key_fn now reads the new data): where did the noted rows go?
    const shift = state.anchorShift(old_count, old_scroll_y);
    state.last_anchor = shift;
    const old_total = state.anchor_total;
    syncContentHeight(state);
    if (shift == .kept) {
        const delta = shift.kept;
        if (state.props.scroll_owner) |owner| {
            const os = owner.state;
            const owner_old_height = os.content_height;
            // The owner re-reads its extent from layout later; move its end with the list's now
            // so the correction is not clamped away.
            os.content_height = @max(@as(f32, 0), os.content_height + state.totalContentHeight() - old_total);
            const applied = VirtualListState.shiftScroll(os, owner.content, delta, owner_old_height, true);
            // Where the owner's viewport top is on the list now (no pass until the next frame).
            state.owner_relative += applied;
            const vh = state.normalizedViewportHeight();
            state.scroll_state.scroll_y = std.math.clamp(state.owner_relative, 0, @max(@as(f32, 0), state.totalContentHeight() - vh));
            state.cx.requestRedraw();
        } else {
            state.scroll_state.scroll_y = old_scroll_y;
            _ = VirtualListState.shiftScroll(state.scroll_state, state.content_node, delta, old_content_height, false);
            state.prev_scroll_y = state.scroll_state.scroll_y;
        }
    }
    // Note the rows at the top again, from the new data and offset: another change before the
    // next pass is anchored too.
    state.anchor_len = 0;
    state.recordAnchorRows();
    // Reset: force recalc next frame
    state.prev_start = 0;
    state.prev_end = 0;
    state.initialized = false;
    // Reclaim all nodes, critical: **also clear children**, else caller-external item
    // state (e.g., item.label string in completion popup) changed/freed, old children's
    // text.content dangles -> crash on next layout/hit test.
    // Kept rows go too: they were rendered from the old data (by index), which may be gone.
    for (state.pool_bindings, 0..) |_, i| {
        state.unkeepSlot(i);
        state.pool_bindings[i] = null;
        state.clearSlotNode(state.pool_nodes[i]);
        state.pool_nodes[i].style.height = .{ .px = 0 };
        state.pool_nodes[i].style.overflow = .hidden;
    }
    state.content_node.markLayoutDirty();
}

/// Scroll to index (item top aligns viewport top)
pub fn scrollToIndex(state: *VirtualListState, index: usize) void {
    state.scroll_pin = null;
    const target_y = state.offsetOf(index);
    if (state.props.scroll_owner) |owner| {
        scroll_area.setScrollY(owner.state, owner.content, @max(@as(f32, 0), state.ownerOffset(owner) + target_y));
        return;
    }
    // Unified via scroll_area's programmatic scroll entry: clamp + momentum/bounce
    // reset + pixel snap (previously hand-written here, missed snapToPixel + bounce cancel).
    const keep = state.keepContentTranslate();
    scroll_area.setScrollY(state.scroll_state, state.content_node, target_y);
    state.restoreContentTranslate(keep);
    state.pinScrollTarget(index, .start);
}

/// Scroll item at index into view per alignment mode (scroll_area.ScrollAlign semantics).
///
/// `measure_items` mode (standalone list): the target is pinned until it holds -- rows around it
/// are measured over the next frames and every pass re-aligns the offset with their real heights,
/// so one call ends exactly aligned (see `ScrollPin`). Fixed and `item_height_fn` heights are
/// exact at the call: nothing is pinned.
pub fn scrollIndexIntoView(
    state: *VirtualListState,
    index: usize,
    alignment: scroll_area.ScrollAlign,
) void {
    state.scroll_pin = null;
    const top = state.offsetOf(index);
    const ih = state.itemHeight(index);
    if (state.props.scroll_owner) |owner| {
        scroll_area.scrollRectIntoView(owner.state, owner.content, state.ownerOffset(owner) + top, ih, alignment);
        return;
    }
    // .nearest decides its side now, from where the list is.
    const cur = state.scroll_state.scroll_y;
    const vh = state.scroll_state.viewport_height;
    const resolved: ?scroll_area.ScrollAlign = switch (alignment) {
        .nearest => if (top < cur) .start else if (top + ih > cur + vh) .end else null,
        else => alignment,
    };
    const keep = state.keepContentTranslate();
    scroll_area.scrollRectIntoView(state.scroll_state, state.content_node, top, ih, alignment);
    state.restoreContentTranslate(keep);
    if (resolved) |a| state.pinScrollTarget(index, a);
}

/// Scroll to the end: the last row's bottom at the viewport bottom. `measure_items` mode keeps the
/// end pinned while the rows shown there are measured (see `scrollIndexIntoView`).
pub fn scrollToEnd(state: *VirtualListState) void {
    if (state.item_count == 0) {
        state.scroll_pin = null;
        return;
    }
    scrollIndexIntoView(state, state.item_count - 1, .end);
}

/// Call after `item_height_fn` return values change so geometry catches up.
///
/// Why explicit: the ledger **caches** prefix sums, the callback doesn't. When the caller
/// changes return values (expand/collapse blocks, toggle side-by-side/inline, resize font),
/// the ledger cannot know. Without the call itemHeight() reads the live callback while
/// offsetOf() / totalContentHeight() read the stale cache, so geometry self-contradicts
/// (holes or overlaps between rows).
///
/// Only invalidates derived prefix sums, not measurements, so it is safe in `measure_items`
/// mode too (usually unneeded there, backfill marks dirty itself).
pub fn invalidateHeights(state: *VirtualListState) void {
    const m = state.measured orelse return;
    m.markAllDirty();
    // Bound slots previously locked to **old** height, must update together, else ledger
    // changed but rows still draw old height. Uniform mode unaffected (doesn't lock px).
    for (state.pool_bindings, 0..) |binding, slot| {
        const idx = binding orelse continue;
        state.applySlotHeight(state.pool_nodes[slot], idx);
        state.pool_nodes[slot].markLayoutDirty();
    }
    // **No need** to reset prev_start/prev_end/initialized here. visibleRange() recalculates each
    // frame from the ledger and the updateVisibleItems early exit compares the new range with prev,
    // so a truly changed range never hits the early exit (100px->40px, 100 rows: without reset
    // [0,2) still expands to [0,5) and binds 5). A reset would be dead code that misleads about
    // what state must be maintained.
    syncContentHeight(state);
}

/// Three things must sync after total height changes: ScrollState content_height, the content
/// node style height, and clamping of out-of-bounds scroll_y.
///
/// Extracted because **omitting it is irreversible**: scrollToIndex / ensureVisible call the
/// scroll_area clamp, which uses maxScrollY() derived from content_height. If height grew but
/// content_height is stale, the target is clamped to the old max; next frame
/// updateVisibleItems fixes content_height but the **request is already lost**, so the list
/// stays on the wrong row (wanted row 90, landed row 38).
///
/// updateItemCount and invalidateHeights both change total height and share this logic.
fn syncContentHeight(state: *VirtualListState) void {
    const total_h = state.totalContentHeight();
    state.scroll_state.content_height = total_h;
    state.content_node.style.height = .{ .px = total_h };
    const max_scroll = state.scroll_state.maxScrollY();
    if (state.scroll_state.scroll_y > max_scroll) {
        state.scroll_state.scroll_y = max_scroll;
    }
    state.content_node.markLayoutDirty();
}

/// `measure_items` mode: give the row at `index` its own estimate -- a height kept by the caller
/// from an earlier mount of the same data (see `on_item_measured`) -- so the list starts from
/// that geometry instead of the common `estimate_item_height`. It is an estimate only: layout
/// measures the row when it is shown and corrects the geometry (with scroll compensation) if the
/// height differs, so a stale value is harmless. Not reported through `on_item_measured`. Call it
/// right after mount, before the first frame. No-op outside `measure_items` mode, for a row
/// that is already measured, an out-of-range index or a non-positive height.
pub fn seedItemEstimate(state: *VirtualListState, index: usize, height: f32) void {
    if (!state.isMeasured()) return;
    const m = state.measured orelse return;
    if (m.hint(index, height)) syncContentHeight(state);
}

/// `measure_items` mode: all rows may have changed height at once (the list got a new width, a
/// font setting changed). Every row keeps its current height as its estimate, so nothing moves
/// now, and is measured again when it is next laid out -- the shown rows in the next frame --
/// with scroll compensation for what changes above the reader. Unlike
/// `invalidateAllMeasurements`, the geometry does not fall back to the common estimate.
pub fn remeasureAll(state: *VirtualListState) void {
    if (!state.isMeasured()) return;
    const m = state.measured orelse return;
    m.demoteAll();
    for (state.pool_bindings, 0..) |binding, slot| {
        if (binding == null) continue;
        state.pool_nodes[slot].style.height = .{ .fit = .{} };
        state.pool_nodes[slot].markLayoutDirty();
    }
    syncContentHeight(state);
}

/// Invalidate the measured height of the row at index; it is re-measured next frame.
///
/// When content gets taller/shorter (text changed, detail expanded) this must be called, or the
/// row reuses the old measurement forever, ledger and content diverge, and all following rows
/// are offset. `refreshRange` already calls it; call manually only when modifying content
/// directly, bypassing refreshRange.
pub fn invalidateMeasurement(state: *VirtualListState, index: usize) void {
    // Criteria must be isMeasured not `measured != null`: `item_height_fn` mode also
    // holds ledger, but its row heights are caller-authority. Resetting those to .fit lets
    // content decide height, and no path in that mode re-locks them, row stays perpetually at
    // content height, vs ledger allocation (measured: ledger 40px, actual render 10px).
    if (!state.isMeasured()) return;
    const m = state.measured orelse return;
    m.invalidate(index);
    // Row back to estimate mode, slot height also back to .fit to be re-expanded by
    // content.
    for (state.pool_bindings, 0..) |binding, slot| {
        if (binding == index) {
            state.pool_nodes[slot].style.height = .{ .fit = .{} };
            state.pool_nodes[slot].markLayoutDirty();
        }
    }
    state.content_node.markLayoutDirty();
}

/// Discard all measurements, whole table back to estimate (when data source fully
/// replaces).
pub fn invalidateAllMeasurements(state: *VirtualListState) void {
    // Same as invalidateMeasurement: only backfill-measurement mode should reset to .fit.
    // item_height_fn mode wanting geometry to track callback's new value uses
    // invalidateHeights().
    if (!state.isMeasured()) return;
    const m = state.measured orelse return;
    m.resetMeasurements();
    for (state.pool_bindings, 0..) |binding, slot| {
        if (binding != null) {
            state.pool_nodes[slot].style.height = .{ .fit = .{} };
        }
    }
    state.content_node.markLayoutDirty();
}

/// Call when the render callback fails: `fn render(node, index, cx, ctx) void` cannot reach
/// state, so backtrack via the pool node's parent (content node). Returns false = not this
/// VL's current bound pool node. Effect: the slot unbinds immediately (half subtree cleared,
/// leaves a11y tree); next frame re-slots and re-calls for the same index. Continuous failure
/// means continuous retry (once per frame, no ceiling; a ceiling would freeze a half row).
pub fn markPoolNodeRenderIncomplete(node: *Node) bool {
    const content = node.parent orelse return false;
    // Identity check before type cast: only nodes with vlBeforeRender attached have
    // anim_state as *VirtualListState
    const hook = content.meta.per_frame.hooks.before_render.main orelse return false;
    if (hook != vlBeforeRender) return false;
    const ptr = content.meta.per_frame.hooks.slots.anim_state orelse return false;
    const state: *VirtualListState = @ptrCast(@alignCast(ptr));
    if (state.content_node != content) return false;
    return state.markSlotRenderIncomplete(node);
}

/// The list a standalone VirtualList's ScrollArea container belongs to, validated the same way
/// as `markPoolNodeRenderIncomplete` (hook identity first, then the state's own back pointer).
fn stateOfContainer(container: *Node) ?*VirtualListState {
    for (container.children.items) |child| {
        if (stateOfContent(child, container)) |st| return st;
        for (child.children.items) |grandchild| if (stateOfContent(grandchild, container)) |st| return st;
    }
    return null;
}

fn stateOfContent(content: *Node, container: *Node) ?*VirtualListState {
    const hook = content.meta.per_frame.hooks.before_render.main orelse return null;
    if (hook != vlBeforeRender) return null;
    const ptr = content.meta.per_frame.hooks.slots.anim_state orelse return null;
    const state: *VirtualListState = @ptrCast(@alignCast(ptr));
    if (state.content_node != content or state.container_node != container) return null;
    return state;
}

/// Where a list is scrolled to, by data rather than pixels: the first visible item's key and
/// how far into that item the viewport starts. A restart (dev preview, docs/LIVE_PREVIEW_DESIGN.md
/// L3) comes back to the same row even when heights were re-estimated or rows were inserted
/// above it. null: not a standalone list, no `item_key_fn` (index keys are positions), or empty.
pub const PersistAnchor = struct { item_key: ItemKey, item_offset: f32 };

fn keyAt(state: *const VirtualListState, index: usize) ?ItemKey {
    const f = state.props.item_key_fn orelse return null;
    return f(index, state.props.item_key_context orelse state.render_user_context);
}

pub fn persistAnchor(container: *Node) ?PersistAnchor {
    const state = stateOfContainer(container) orelse return null;
    if (state.props.scroll_owner != null or state.props.item_key_fn == null) return null;
    const count = state.item_count;
    if (count == 0) return null;
    const scroll_y = state.normalizedLogicalScrollY();
    // First item whose bottom lies below the viewport top (O(log n) on the prefix sums).
    var lo: usize = 0;
    var hi: usize = count;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (state.offsetOf(mid) + state.itemHeight(mid) <= scroll_y) lo = mid + 1 else hi = mid;
    }
    const index = @min(lo, count - 1);
    return .{ .item_key = keyAt(state, index) orelse return null, .item_offset = @max(0, scroll_y - state.offsetOf(index)) };
}

pub const AnchorRestore = enum {
    /// Not a standalone keyed list: nothing to restore into.
    no_list,
    /// No row has the key (yet): rows may still be loading.
    missing,
    /// The row is there but the list cannot scroll that far yet (extent still growing).
    clamped,
    /// The anchored row is back at the top with its offset.
    met,
};

/// Scroll the list back to `anchor`. The key is looked up linearly (a dev restart path, not a
/// per-frame one).
pub fn restorePersistAnchor(container: *Node, anchor: PersistAnchor) AnchorRestore {
    const state = stateOfContainer(container) orelse return .no_list;
    if (state.props.scroll_owner != null or state.props.item_key_fn == null) return .no_list;
    if (!std.math.isFinite(anchor.item_offset)) return .no_list;
    var index: usize = 0;
    while (index < state.item_count) : (index += 1) {
        if ((keyAt(state, index) orelse return .no_list) != anchor.item_key) continue;
        // Short of the row's end: at its end the next row would be the first visible one.
        const within = std.math.clamp(anchor.item_offset, 0, @max(0, state.itemHeight(index) - 0.5));
        const target = state.offsetOf(index) + within;
        const reachable = @min(target, @max(0, state.totalContentHeight() - state.normalizedViewportHeight()));
        const clamped = reachable + 0.01 < target;
        // Already as far as the list allows: writing again would only repaint, and a retry that
        // repaints drives frames by itself.
        if (clamped and @abs(state.scroll_state.scroll_y - reachable) < 0.5) return .clamped;
        const keep = state.keepContentTranslate();
        scroll_area.setScrollY(state.scroll_state, state.content_node, target);
        state.restoreContentTranslate(keep);
        return if (clamped) .clamped else .met;
    }
    return .missing;
}

/// Whether `node` is a VirtualList's content node: its children (spacers and pool slots) are the
/// per-frame projection of the visible rows, re-derived by every pass. A row that failed to
/// render (OOM in the callback, pool growth or reordering) is unbound and retried by a later
/// pass rather than failing the mount (see `markPoolNodeRenderIncomplete`); test support
/// comparing mounts (oom_sweep) treats this subtree accordingly.
pub fn isVirtualContent(node: *const Node) bool {
    const hook = node.meta.per_frame.hooks.before_render.main orelse return false;
    return hook == vlBeforeRender;
}

/// Refresh bound items in range (row count unchanged, content may change)
pub fn refreshRange(state: *VirtualListState, start: usize, end: usize) void {
    for (state.pool_bindings, 0..) |binding, slot| {
        if (binding) |idx| {
            if (idx >= start and idx < end) {
                // Content to re-render -> old measurements no longer trusted, back to .fit
                // re-measure.
                // Backfill-measurement mode only: `item_height_fn` mode rows have caller-provided
                // heights,
                // resetting to .fit lets content decide height, and that mode's collectMeasurements
                // returns
                // directly, no one re-locks them.
                if (state.isMeasured()) {
                    state.measured.?.invalidate(idx);
                    state.pool_nodes[slot].style.height = .{ .fit = .{} };
                }
                state.clearSlotNode(state.pool_nodes[slot]);
                state.renderSlot(state.pool_nodes[slot], idx);
                // Content changed -> rect often unchanged: skip mark-dirty -> damage-tracking
                // renderer
                // won't redraw, IME input shows no text but cursor advances (cursor/selection
                // self-dirty
                // each frame).
                state.pool_nodes[slot].markLayoutDirty();
                state.pool_nodes[slot].markRenderDirty();
            }
        }
    }
}

/// Ensure index visible (no scroll if already in range)
pub fn ensureVisible(state: *VirtualListState, index: usize) void {
    scrollIndexIntoView(state, index, .nearest);
}

// ========== Testing ==========

const testing = std.testing;

test {
    // Zig won't collect submodule tests from `@import` alone, must reference explicitly.
    // Miss this, measurements.zig geometry tests won't run in `zig build test`, output looks
    // green (repo hit this pit).
    testing.refAllDecls(@This());
    _ = measurements;
    _ = @import("kept_rows_tests.zig");
    _ = @import("head_insert_tests.zig");
    _ = @import("align_scroll_tests.zig");
}

test "VirtualList: overscroll_y / overscroll_x / scrollbars reach the list's ScrollArea" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();
    const result = try VirtualList(.{ .item_count = 100, .item_height = 20, .width = 300, .height = 100, .overscroll_y = .contain, .scrollbars = .always }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);
    const ev: *const scroll_area.ScrollEventCtx = @ptrCast(@alignCast(result.container.behavior.events.event_context.?));
    try testing.expectEqual(scroll_area.OverscrollBehavior.contain, ev.overscroll_y);
    try testing.expectEqual(scroll_area.OverscrollBehavior.auto, ev.overscroll_x);
    try testing.expect(ev.state.scrollbar_fade.persistent);
}

test "VirtualList: item_height = 0 / 负数时 mount 不 panic" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    inline for (.{ @as(f32, 0), @as(f32, -5) }) |ih| {
        const result = try VirtualList(.{
            .item_count = 10,
            .item_height = ih,
            .width = 300,
            .height = 100,
        }).mount(scope, ctx, struct {
            fn render(_: *Node, _: usize, _: *Cx) void {}
        }.render);
        try root.appendChild(allocator, result.container);
        const r = result.state.visibleRange();
        try testing.expectEqual(r.start, r.end);
    }
}

test "VirtualList: variable item heights drive offsets and visible range" {
    // Variable-height mode: item i has height (10 + i*10), i.e., 10/20/30/40/50...
    // Assertion here is "geometry self-consistent": total height, prefix sums, visible range
    // must come from same heights, else spacer height != content actual height, scroll drifts.
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const heights = struct {
        fn f(index: usize, _: ?*anyopaque) f32 {
            return 10.0 + @as(f32, @floatFromInt(index)) * 10.0;
        }
    }.f;

    const result = try VirtualList(.{
        .item_count = 5,
        .item_height = 32, // shouldn't be used in variable-height mode
        .width = 300,
        .height = 100,
        .overscan = 0,
        .item_height_fn = heights,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    const st = result.state;
    // 10+20+30+40+50 = 150, not 5*32=160.
    try testing.expectEqual(@as(f32, 150), st.totalContentHeight());
    try testing.expectEqual(@as(f32, 0), st.offsetOf(0));
    try testing.expectEqual(@as(f32, 10), st.offsetOf(1));
    try testing.expectEqual(@as(f32, 60), st.offsetOf(3)); // 10+20+30
    try testing.expectEqual(@as(f32, 30), st.itemHeight(2));

    // Viewport 100px, scroll 0: should cover items up to cumulative height >= 100.
    st.scroll_state.viewport_height = 100;
    st.scroll_state.scroll_y = 0;
    const r0 = st.visibleRange();
    try testing.expectEqual(@as(usize, 0), r0.start);
    try testing.expect(r0.end >= 4); // 10+20+30+40=100

    // Scroll to item 2 top (30): start item must be exactly 2. Uniform calc (32) would give
    // 0, this is what variable path fixes. Note viewport 100 / total 150 -> max_scroll=50,
    // taking 30 not clamped.
    st.scroll_state.scroll_y = 30;
    const r1 = st.visibleRange();
    try testing.expectEqual(@as(usize, 2), r1.start);

    // Out-of-bounds scroll_y clamped to max_scroll(=50), lands in item 2's [30,60).
    st.scroll_state.scroll_y = 9999;
    try testing.expectEqual(@as(usize, 2), st.visibleRange().start);
}

/// Measurement mode integration fixture: each row renders **fixed-height** child,
/// height by index (simulates "content decides height"). Component doesn't know upfront,
/// must measure via layout.
const MeasuredFixture = struct {
    /// Row i's true content height: 10 / 60 / 10 / 60 ...
    fn realHeight(index: usize) f32 {
        return if (index % 2 == 0) 10 else 60;
    }
    fn render(node: *Node, index: usize, c: *Cx) void {
        const child = box(c, .{
            .width = .{ .grow = .{} },
            .height = .{ .px = realHeight(index) },
        }, .{}) catch return;
        node.appendChild(c.allocator, child) catch {};
    }
};

test "VirtualList measured: heights start as estimates then converge to measured values" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 100,
        .measure_items = true,
        .estimate_item_height = 20, // deliberately mis-estimate: true is 10/60 alternating
        .width = 300,
        .height = 200,
        .overscan = 1,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;

    // No frame run yet: all estimate -> 100 * 20 = 2000.
    try testing.expect(st.isMeasured());
    try testing.expectEqual(@as(f32, 2000), st.totalContentHeight());

    // Run frames: layout expands .fit -> hook reads true height -> mark dirty -> re-layout.
    st.scroll_state.viewport_height = 200;
    var frame: usize = 0;
    while (frame < 5) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    // Visible rows must already measure to true value (not estimate 20).
    try testing.expect(st.measured.?.hasMeasurement(0));
    try testing.expectApproxEqAbs(@as(f32, 10), st.itemHeight(0), 0.5);
    try testing.expectApproxEqAbs(@as(f32, 60), st.itemHeight(1), 0.5);

    // Total = measured rows' true + unmeasured rows' estimate, must be < "all 20 estimate"
    // 2000? Not necessarily, true avg 35 > estimate 20, total should **grow**. Key is it's not
    // pure-estimate, and measured part exact.
    try testing.expect(st.totalContentHeight() != 2000);
    try testing.expectApproxEqAbs(@as(f32, 0), st.offsetOf(0), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10), st.offsetOf(1), 0.5);
    try testing.expectApproxEqAbs(@as(f32, 70), st.offsetOf(2), 0.5);
}

test "VirtualList measured: measured rows pin their slot height to px" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 50,
        .measure_items = true,
        .estimate_item_height = 20,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 5) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    // After measuring, slot must lock .fit to px, perpetual .fit means ledger and actual
    // diverge, spacer height != content height.
    var checked: usize = 0;
    for (st.pool_bindings, 0..) |binding, slot| {
        const idx = binding orelse continue;
        if (!st.measured.?.hasMeasurement(idx)) continue;
        switch (st.pool_nodes[slot].style.height) {
            .px => |v| {
                try testing.expectApproxEqAbs(MeasuredFixture.realHeight(idx), v, 0.5);
                checked += 1;
            },
            else => return error.SlotHeightNotPinned,
        }
    }
    try expectSlotsChecked(checked, st);
}

test "VirtualList measured: spacers match the prefix sums exactly" {
    // Spacer is virtualization foundation: top_spacer must equal sum of [0,start),
    // bottom_spacer equal sum of [end,count). Off by 1 pixel, scroll drifts by 1.
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 80,
        .measure_items = true,
        .estimate_item_height = 20,
        .width = 300,
        .height = 200,
        .overscan = 2,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 4) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }
    // Scroll to mid then run frames.
    st.scroll_state.scroll_y = 300;
    frame = 0;
    while (frame < 4) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    const range = st.visibleRange();
    const expect_top = st.offsetOf(range.start);
    const expect_bottom = st.totalContentHeight() - st.offsetOf(range.end);

    switch (st.top_spacer.style.height) {
        .px => |v| try testing.expectApproxEqAbs(expect_top, v, 0.01),
        else => return error.TopSpacerNotPx,
    }
    switch (st.bottom_spacer.style.height) {
        .px => |v| try testing.expectApproxEqAbs(expect_bottom, v, 0.01),
        else => return error.BottomSpacerNotPx,
    }
}

test "VirtualList measured: scroll anchoring keeps the visible row stable" {
    // This is where dynamic height easiest to fail + most impacts feel: when rows above
    // change from estimate to true height, scroll_y not compensated -> user's viewed content
    // bounces around.
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 200,
        .measure_items = true,
        .estimate_item_height = 20,
        .width = 300,
        .height = 200,
        .overscan = 1,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    // Jump directly to mid (above is all estimate height).
    st.scroll_state.scroll_y = 1000;
    ctx.layout();
    st.updateVisibleItems();

    // Note which row is at viewport top, record its offset from top.
    const anchor_index = st.visibleRange().start + 1;
    const before_delta = st.offsetOf(anchor_index) - st.scroll_state.scroll_y;

    // Keep running frames, let visible rows measure one by one (height 20 -> 10/60).
    var frame: usize = 0;
    while (frame < 6) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    // Anchor works if that row's position relative to viewport top **unchanged**.
    //
    // Tolerance must tighten to 1px, measured (compensation off as control) drift was 10px,
    // loose tolerance (e.g., 40px) passes "compensation didn't work at all", test becomes useless.
    const after_delta = st.offsetOf(anchor_index) - st.scroll_state.scroll_y;
    try testing.expectApproxEqAbs(before_delta, after_delta, 1.0);

    // Compensation direction also matters: rows above grow overall (estimate 20 ->
    // true avg 35), scroll_y must **increase too**, else "position didn't move" might just be
    // nothing happened.
    try testing.expect(st.scroll_state.scroll_y > 1000);
}

test "VirtualList measured: refreshRange invalidates stale measurements" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 20,
        .measure_items = true,
        .estimate_item_height = 20,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 4) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }
    try testing.expect(st.measured.?.hasMeasurement(1));

    // Content changed -> old measurement must invalidate, row height reused forever.
    refreshRange(st, 0, 5);
    try testing.expect(!st.measured.?.hasMeasurement(1));

    // Next frame run should re-measure back.
    frame = 0;
    while (frame < 4) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }
    try testing.expect(st.measured.?.hasMeasurement(1));
}

test "VirtualList measured: updateItemCount keeps measurements and is leak-free" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 30,
        .measure_items = true,
        .estimate_item_height = 20,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 4) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }
    const h1 = st.itemHeight(1);
    try testing.expect(st.measured.?.hasMeasurement(1));

    // Row count change shouldn't clear measurements (they key-domain).
    updateItemCount(st, 60);
    try testing.expectEqual(@as(usize, 60), st.measured.?.opts.count);
    try testing.expectApproxEqAbs(h1, st.itemHeight(1), 0.01);

    // Shrink equally safe (prefix table rebuilds, can't read stale tail).
    updateItemCount(st, 5);
    try testing.expectEqual(@as(usize, 5), st.measured.?.opts.count);
    _ = st.totalContentHeight();
}

test "VirtualList: item_height_fn uses the ledger (prefix sums + binary search)" {
    // item_height_fn also holds ledger, for O(log n) locate not O(n) linear scan per
    // frame. Diffs 5000+ rows scrolled deep, linear scan hits RPC timeout.
    //
    // Asserts "ledger exists and geometry from it", not timing directly: time asserts
    // flaky in CI, ledger existence binary, reliably turns red.
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 1000,
        .item_height = 32, // shouldn't be used
        .item_height_fn = struct {
            fn f(index: usize, _: ?*anyopaque) f32 {
                return if (index % 2 == 0) 20 else 28;
            }
        }.f,
        .width = 300,
        .height = 200,
        .overscan = 0,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    const st = result.state;
    // Has ledger, but not backfill-measurement mode.
    try testing.expect(st.hasLedger());
    try testing.expect(!st.isMeasured());

    // Geometry from item_height_fn: 500 pairs (20+28) = 24000.
    try testing.expectApproxEqAbs(@as(f32, 24000), st.totalContentHeight(), 0.5);
    try testing.expectApproxEqAbs(@as(f32, 48), st.offsetOf(2), 0.01);
    try testing.expectEqual(@as(f32, 20), st.itemHeight(0));
    try testing.expectEqual(@as(f32, 28), st.itemHeight(1));

    // Positioning deep must be accurate (this is where linear scan drags, binary search
    // guarantees).
    st.scroll_state.viewport_height = 200;
    st.scroll_state.scroll_y = 12000; // exactly item 500 top
    try testing.expectEqual(@as(usize, 500), st.visibleRange().start);
}

/// `checked > 0` unified assertion: zero loop iterations = all assertions skipped =
/// false positive. Solo `expect(checked > 0)` loses context on CI flakes, can't tell
/// true bug catch vs quiet degradation (growPool `catch {}`, `box` `orelse continue`,
/// both degrade silent). With binding count + pool size, one glance distinguishes.
fn expectSlotsChecked(checked: usize, state: *const VirtualListState) !void {
    if (checked > 0) return;
    var bound: usize = 0;
    for (state.pool_bindings) |b| {
        if (b != null) bound += 1;
    }
    std.debug.print(
        "\n[VirtualList test] 断言循环零次执行：checked=0 bound={d} pool_size={d} " ++
            "range=[{d},{d}) —— bound=0 多半是池分配失败（环境问题），" ++
            "bound>0 才是筛选条件写错了\n",
        .{ bound, state.pool_size, state.prev_start, state.prev_end },
    );
    return error.NoSlotsChecked;
}

/// Regression fixture: row height via a **switchable** callback, row content fixed at 10px.
/// The mismatch is deliberate so "which decides height" is observable.
///
/// `tall` is shared mutable state across tests (item_height_fn has no context, so only a
/// container-level var works). Every test using it must `begin()`, which resets on entry and
/// `defer`s teardown. **Don't use tail assignment for teardown**: an assert failure early-
/// returns, skips it, and leaks tall=true into the next test (declaration order is fragile).
const AuthoritativeHeight = struct {
    var tall: bool = false;
    /// Usage: `defer AuthoritativeHeight.begin();`, see explanation above.
    fn begin() void {
        tall = false;
    }
    fn heightFn(_: usize, _: ?*anyopaque) f32 {
        return if (tall) 100 else 40;
    }
    /// Content only 10px: if row height set by content, collapses to 10.
    fn render(node: *Node, _: usize, c: *Cx) void {
        const child = box(c, .{
            .width = .{ .grow = .{} },
            .height = .{ .px = 10 },
        }, .{}) catch return;
        node.appendChild(c.allocator, child) catch {};
    }
};

fn mountAuthoritative(scope: *Scope, ctx: *Cx, count: usize) !VirtualListBuilder.MountResult {
    return VirtualList(.{
        .item_count = count,
        .item_height_fn = AuthoritativeHeight.heightFn,
        .width = 300,
        .height = 200,
        .overscan = 0,
    }).mount(scope, ctx, AuthoritativeHeight.render);
}

test "VirtualList item_height_fn: rows keep the caller's height, not the content's" {
    // Regression: after item_height_fn also holds ledger, if applySlotHeight guard
    // written as `measured != null`, hasMeasurement() always false causes **every row**
    // .fit, height by content (10px), ledger allocates per callback (40px), each row 30px
    // short. Default path, no extra call needed to hit bug.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 50);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 5) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    var checked: usize = 0;
    for (st.pool_bindings, 0..) |binding, slot| {
        const idx = binding orelse continue;
        _ = idx;
        const node = st.pool_nodes[slot];
        // Authority height must lock to px (not .fit).
        switch (node.style.height) {
            .px => |v| try testing.expectApproxEqAbs(@as(f32, 40), v, 0.01),
            else => return error.AuthoritativeRowLeftAsFit,
        }
        // And truly render as 40, not collapse to content 10.
        try testing.expectApproxEqAbs(@as(f32, 40), node.rectFromWorldOrFallback().h, 0.5);
        checked += 1;
    }
    try expectSlotsChecked(checked, st);
}

test "VirtualList item_height_fn: refreshRange does not collapse rows to content height" {
    // Regression: if refreshRange guard written `measured != null`, authority-height
    // rows reset to .fit; that mode's collectMeasurements returns directly, no one re-
    // locks, row stays perpetually at content height, never self-heals no matter frames.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 50);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;

    var frame: usize = 0;
    while (frame < 3) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    refreshRange(st, 0, 3);
    // Run frames more, give self-heal time.
    frame = 0;
    while (frame < 8) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    var checked: usize = 0;
    for (st.pool_bindings, 0..) |binding, slot| {
        const idx = binding orelse continue;
        if (idx >= 3) continue;
        const node = st.pool_nodes[slot];
        switch (node.style.height) {
            .px => |v| try testing.expectApproxEqAbs(@as(f32, 40), v, 0.01),
            else => return error.RefreshRangeCollapsedAuthoritativeRow,
        }
        try testing.expectApproxEqAbs(@as(f32, 40), node.rectFromWorldOrFallback().h, 0.5);
        checked += 1;
    }
    // Same: without this, loop zero iterations -> all asserts skipped -> false positive.
    try expectSlotsChecked(checked, st);
}

test "VirtualList item_height_fn: invalidateHeights rebuilds the cached prefix sums" {
    // Regression: ledger caches prefix sums, callback doesn't. When caller changes
    // return values (expand/collapse blocks, toggle side-by-side), ledger can't know.
    // Without invalidation entry: itemHeight() live callback, offsetOf()/totalContentHeight()
    // stale cache, geometry self-contradicts.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 100);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;
    ctx.layout();
    st.updateVisibleItems();

    try testing.expectApproxEqAbs(@as(f32, 4000), st.totalContentHeight(), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 40), st.offsetOf(1), 0.01);

    // Caller changed row height (40 -> 100).
    AuthoritativeHeight.tall = true;
    invalidateHeights(st);

    // All three must update **together**, else self-contradicting geometry.
    try testing.expectEqual(@as(f32, 100), st.itemHeight(0));
    try testing.expectApproxEqAbs(@as(f32, 100), st.offsetOf(1), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10000), st.totalContentHeight(), 0.01);

    // Bound rows must also re-lock to new height, not stay at old 40.
    ctx.layout();
    st.updateVisibleItems();
    var checked: usize = 0;
    for (st.pool_bindings, 0..) |binding, slot| {
        if (binding == null) continue;
        switch (st.pool_nodes[slot].style.height) {
            .px => |v| try testing.expectApproxEqAbs(@as(f32, 100), v, 0.01),
            else => return error.SlotNotRepinnedAfterInvalidateHeights,
        }
        checked += 1;
    }
    // Without this, if pool has no bound rows, entire loop skipped, assertions all
    // unexecuted, test fake-green (can fool by stuffing null into pool_bindings).
    try expectSlotsChecked(checked, st);
}

test "VirtualList item_height_fn: invalidate* APIs do not collapse authoritative rows" {
    // Regression: if the invalidateMeasurement / invalidateAllMeasurements guards are written
    // `measured != null`, authority-height rows reset to .fit and never self-heal.
    //
    // These two guards had **zero test coverage**: changing both to `if (false) return;` left the
    // suite all green.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 50);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;
    var frame: usize = 0;
    while (frame < 3) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    // Call both APIs, missing guard on either makes rows collapse to content height.
    invalidateMeasurement(st, 0);
    invalidateAllMeasurements(st);
    frame = 0;
    while (frame < 5) : (frame += 1) {
        ctx.layout();
        st.updateVisibleItems();
    }

    var checked: usize = 0;
    for (st.pool_bindings, 0..) |binding, slot| {
        if (binding == null) continue;
        const node = st.pool_nodes[slot];
        switch (node.style.height) {
            .px => |v| try testing.expectApproxEqAbs(@as(f32, 40), v, 0.01),
            else => return error.InvalidateCollapsedAuthoritativeRow,
        }
        try testing.expectApproxEqAbs(@as(f32, 40), node.rectFromWorldOrFallback().h, 0.5);
        checked += 1;
    }
    try expectSlotsChecked(checked, st);
}

test "VirtualList item_height_fn: invalidateHeights resyncs scroll bounds" {
    // Regression D2: if invalidateHeights doesn't sync scroll_state.content_height, a
    // scrollToIndex / ensureVisible right after is clamped to the **stale** maxScrollY.
    // The clamp is irreversible: next frame fixes content_height but the request is lost and
    // the list is stuck on the wrong row (wanted row 90, landed row 38).
    //
    // Scenario from invalidateHeights docs: expand/collapse a block, then ensureVisible to the
    // expanded row.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 100);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;
    ctx.layout();
    st.updateVisibleItems();
    try testing.expectApproxEqAbs(@as(f32, 4000), st.scroll_state.content_height, 0.01);

    // Row height 40 -> 100, total 4000 -> 10000.
    AuthoritativeHeight.tall = true;
    invalidateHeights(st);

    // Scroll bound must sync **immediately**, can't wait next frame.
    try testing.expectApproxEqAbs(@as(f32, 10000), st.scroll_state.content_height, 0.01);
    try testing.expectApproxEqAbs(@as(f32, 9800), st.scroll_state.maxScrollY(), 0.01);

    // So scrollToIndex reaches target, not clamped to stale max(3800).
    scrollToIndex(st, 90);
    try testing.expectApproxEqAbs(@as(f32, 9000), st.scroll_state.scroll_y, 1.0);
}

test "VirtualList item_height_fn: updateItemCount refreshes geometry even when count is unchanged" {
    // Regression D1: setCount exits early if count is unchanged, so pending_min and the prefix
    // cache go stale. But "data changed, row count same" is common (diff switches to a same-row
    // file, toggle inline/side-by-side) and item_height_fn return values likely change too.
    // Symptom: itemHeight() says 100, offsetOf() still says 40, rows overlap + scrollbar 2.5x
    // short.
    AuthoritativeHeight.begin();
    defer AuthoritativeHeight.begin();
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try mountAuthoritative(scope, ctx, 100);
    try root.appendChild(allocator, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 200;
    ctx.layout();
    st.updateVisibleItems();
    try testing.expectApproxEqAbs(@as(f32, 4000), st.totalContentHeight(), 0.01);

    // Data changed, row count **unchanged**, row heights changed.
    AuthoritativeHeight.tall = true;
    updateItemCount(st, 100);

    // All three must match, else self-contradicting geometry.
    try testing.expectEqual(@as(f32, 100), st.itemHeight(0));
    try testing.expectApproxEqAbs(@as(f32, 100), st.offsetOf(1), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10000), st.totalContentHeight(), 0.01);
    try testing.expectApproxEqAbs(@as(f32, 10000), st.scroll_state.content_height, 0.01);
}

test "VirtualList measured: item_height_fn wins over measure_items" {
    // When both set, item_height_fn wins, cheaper and exact, no measure roundtrip.
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 10,
        .measure_items = true,
        .estimate_item_height = 99,
        .item_height_fn = struct {
            fn f(_: usize, _: ?*anyopaque) f32 {
                return 15;
            }
        }.f,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, MeasuredFixture.render);
    try root.appendChild(allocator, result.container);

    try testing.expect(!result.state.isMeasured());
    try testing.expectEqual(@as(f32, 150), result.state.totalContentHeight());
}

test "VirtualList: equal-height path is unchanged when no height fn is given" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 10,
        .item_height = 20,
        .width = 300,
        .height = 100,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    try testing.expectEqual(@as(f32, 200), result.state.totalContentHeight());
    try testing.expectEqual(@as(f32, 40), result.state.offsetOf(2));
    try testing.expectEqual(@as(f32, 20), result.state.itemHeight(7));
}

test "VirtualList: basic mount and visible range" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 1000,
        .item_height = 32,
        .width = 300,
        .height = 200,
        .overscan = 2,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);

    try root.appendChild(allocator, result.container);

    // Verify is ScrollArea (overflow_hidden)
    try testing.expect(result.container.style.clipsOverflow());
    try testing.expectEqualStrings("VirtualList", result.container.component_name.?);

    // Pool size > 0
    try testing.expect(result.state.pool_size > 0);
    try testing.expect(result.state.pool_size <= max_pool_size);

    // Initial visible range starts from 0
    const range = result.state.visibleRange();
    try testing.expectEqual(@as(usize, 0), range.start);
    try testing.expect(range.end > 0);
    try testing.expect(range.end <= 1000);
}

test "VirtualList: visible range changes with scroll" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 30000,
        .item_height = 32,
        .width = 300,
        .height = 200,
        .overscan = 3,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    // Simulate scroll to index 100
    result.state.scroll_state.scroll_y = 100 * 32;
    result.state.scroll_state.viewport_height = 200;
    result.state.scroll_state.content_height = 30000 * 32;

    const range = result.state.visibleRange();
    // start = 100 - 3 = 97
    try testing.expectEqual(@as(usize, 97), range.start);
    // end = 100 + ceil(200/32) + 3 = 100 + 7 + 3 = 110
    try testing.expectEqual(@as(usize, 110), range.end);
}

test "VirtualList: empty list" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 0,
        .item_height = 32,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    const range = result.state.visibleRange();
    try testing.expectEqual(@as(usize, 0), range.start);
    try testing.expectEqual(@as(usize, 0), range.end);
}

test "VirtualList: updateItemCount" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 100,
        .item_height = 32,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    updateItemCount(result.state, 50000);
    try testing.expectEqual(@as(usize, 50000), result.state.item_count);
    try testing.expectEqual(@as(f32, 50000 * 32), result.state.scroll_state.content_height);
}

test "VirtualList: item_count / data_version 来自 signal —— 行数跟随，版本变化重画可见行" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const Probe = struct {
        var renders: usize = 0;
        fn render(_: *Node, _: usize, _: *Cx) void {
            renders += 1;
        }
    };
    Probe.renders = 0;
    const count = try scope.createSignal(usize, 100);
    const version = try scope.createSignal(u64, 0);
    const result = try VirtualList(.{ .item_count = count, .data_version = version, .item_height = 32, .width = 300, .height = 200 }).mount(scope, ctx, Probe.render);
    try root.appendChild(allocator, result.container);
    const first = Probe.renders;
    try testing.expect(first > 0);

    count.set(5000);
    try testing.expectEqual(@as(usize, 5000), result.state.item_count);
    try testing.expectEqual(@as(f32, 5000 * 32), result.state.scroll_state.content_height);

    // Row count unchanged, version changed: redraw visible rows
    result.state.updateVisibleItems();
    const before = Probe.renders;
    version.set(1);
    result.state.updateVisibleItems();
    try testing.expect(Probe.renders > before);
    // Nothing changed: no redraw
    const settled = Probe.renders;
    result.state.updateVisibleItems();
    try testing.expectEqual(settled, Probe.renders);

    // Caller manually updateItemCount, data source then written same count: already
    // applied, no redraw
    updateItemCount(result.state, 7000);
    result.state.updateVisibleItems();
    const synced = Probe.renders;
    count.set(7000);
    result.state.updateVisibleItems();
    try testing.expectEqual(synced, Probe.renders);
}

test "VirtualList: 只有 data_version 是动态源（行数静态）也会重画" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();
    const Probe = struct {
        var renders: usize = 0;
        fn render(_: *Node, _: usize, _: *Cx) void {
            renders += 1;
        }
    };
    Probe.renders = 0;
    const version = try scope.createSignal(u64, 0);
    const result = try VirtualList(.{ .item_count = 100, .data_version = version, .item_height = 32, .width = 300, .height = 200 }).mount(scope, ctx, Probe.render);
    try root.appendChild(allocator, result.container);
    result.state.updateVisibleItems();
    const before = Probe.renders;
    version.set(1);
    result.state.updateVisibleItems();
    try testing.expect(Probe.renders > before);
}

test "virtual_list(dynamic): mount 在任意分配点失败时不泄漏（sweep）" {
    try @import("../oom_sweep.zig").sweepMount("virtual_list(dynamic)", struct {
        fn m(s: *Scope, c: *Cx) anyerror!?*Node {
            const count = try s.createSignal(usize, 50);
            const r = try VirtualList(.{ .item_count = count, .item_height = 20, .width = 200, .height = 100 }).mount(s, c, struct {
                fn render(_: *Node, _: usize, _: *Cx) void {}
            }.render);
            return r.container;
        }
    }.m);
}

test "VirtualList: scrollToIndex" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 1000,
        .item_height = 32,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    // Set content_height so maxScrollY > 0
    result.state.scroll_state.content_height = 1000 * 32;
    result.state.scroll_state.viewport_height = 200;

    scrollToIndex(result.state, 500);
    try testing.expectEqual(@as(f32, 500 * 32), result.state.scroll_state.scroll_y);
}

test "VirtualList: node pool reuse" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 100,
        .item_height = 40,
        .width = 300,
        .height = 200,
        .overscan = 1,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    // Initial binding count
    var bound_count: usize = 0;
    for (result.state.pool_bindings) |binding| {
        if (binding != null) bound_count += 1;
    }
    try testing.expect(bound_count > 0);
    const initial_bound = bound_count;

    // Simulate scroll
    result.state.scroll_state.scroll_y = 200;
    result.state.scroll_state.viewport_height = 200;
    result.state.scroll_state.content_height = 100 * 40;
    result.state.updateVisibleItems();

    // Verify binding count (node pool reused, total not exceed pool size)
    bound_count = 0;
    for (result.state.pool_bindings) |binding| {
        if (binding != null) bound_count += 1;
    }
    try testing.expect(bound_count > 0);
    try testing.expect(bound_count <= result.state.pool_size);
    // Before/after binding count similar (viewport size unchanged)
    try testing.expect(bound_count >= initial_bound -| 2);
}

test "VirtualList: ensureVisible" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 1000,
        .item_height = 32,
        .width = 300,
        .height = 200,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    result.state.scroll_state.content_height = 1000 * 32;
    result.state.scroll_state.viewport_height = 200;

    // Item 50 not in viewport -> should scroll
    ensureVisible(result.state, 50);
    const scroll_y = result.state.scroll_state.scroll_y;
    const item_top = 50 * 32;
    const item_bottom = item_top + 32;
    // Ensure item fully in viewport
    try testing.expect(scroll_y <= @as(f32, @floatFromInt(item_top)));
    try testing.expect(scroll_y + 200 >= @as(f32, @floatFromInt(item_bottom)));
}

test "VirtualList: spacer heights correct" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{
        .item_count = 100,
        .item_height = 40,
        .width = 300,
        .height = 200,
        .overscan = 0,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(allocator, result.container);

    // Initial: top_spacer = 0 (start from index 0)
    try testing.expectEqual(@as(f32, 0), result.state.top_spacer.style.height.px);

    // Update after scroll
    result.state.scroll_state.scroll_y = 400; // index 10 start
    result.state.scroll_state.viewport_height = 200;
    result.state.scroll_state.content_height = 100 * 40;
    result.state.updateVisibleItems();

    // top_spacer = 10 * 40 = 400
    const range = result.state.visibleRange();
    try testing.expectEqual(@as(f32, @floatFromInt(range.start * 40)), result.state.top_spacer.style.height.px);
    // bottom_spacer = (100 - end) * 40
    try testing.expectEqual(
        @as(f32, @floatFromInt((100 - range.end) * 40)),
        result.state.bottom_spacer.style.height.px,
    );
}

test "allocation campaign: VirtualList growPool failure does not partially commit" {
    const allocator = testing.allocator;
    var fail_index: usize = 0;
    var saw_induced_failure = false;
    var induced_failure_count: usize = 0;
    var saw_success_after_failures = false;

    while (fail_index < 64) : (fail_index += 1) {
        var ctx = try Cx.init(allocator, std.testing.io);
        defer ctx.deinit();

        const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
        ctx.root = root;

        const scope = try Scope.init(allocator, null, ctx.owner);
        defer scope.dispose();

        const result = try VirtualList(.{
            .item_count = 200,
            .item_height = 40,
            .width = 300,
            .height = 80,
            .overscan = 0,
        }).mount(scope, ctx, struct {
            fn render(_: *Node, _: usize, _: *Cx) void {}
        }.render);
        try root.appendChild(allocator, result.container);

        const old_pool_size = result.state.pool_size;
        const old_pool_nodes_ptr = result.state.pool_nodes.ptr;
        const old_pool_bindings_ptr = result.state.pool_bindings.ptr;
        const old_children_count = result.state.content_node.children.items.len;

        var failing_allocator = std.testing.FailingAllocator.init(allocator, .{
            .fail_index = fail_index,
        });
        const fail_alloc = failing_allocator.allocator();
        ctx.allocator = fail_alloc;
        result.state.allocator = fail_alloc;

        // Force visible window larger than mount estimate, need slot > current pool,
        // first growPool allocation fails this frame.
        result.state.scroll_state.viewport_height = 520;
        result.state.scroll_state.content_height = result.state.totalContentHeight();
        result.state.updateVisibleItems();

        if (!failing_allocator.has_induced_failure) {
            if (saw_induced_failure and result.state.pool_size > old_pool_size) {
                saw_success_after_failures = true;
            }
            continue;
        }
        saw_induced_failure = true;
        induced_failure_count += 1;

        try testing.expect(result.state.pool_size >= old_pool_size);
        if (result.state.pool_size == old_pool_size) {
            try testing.expectEqual(old_pool_nodes_ptr, result.state.pool_nodes.ptr);
            try testing.expectEqual(old_pool_bindings_ptr, result.state.pool_bindings.ptr);
            try testing.expectEqual(old_children_count, result.state.content_node.children.items.len);
        }
    }

    try testing.expect(saw_induced_failure);
    try testing.expect(induced_failure_count >= 3);
    try testing.expect(saw_success_after_failures);
}

// Downstream app layers ghost re-render: slot row "absolute + translate_x" action
// track icon, post-mount **runtime** setOpacity toggle show/hide (hover direct-write
// path), projection x must stay translate'd position, not revert to layout slot (row
// left). Real symptom: key drawn x~16 (row left pad), real position ~182.
test "VirtualList: runtime setOpacity keeps absolute+translate child at translated x" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setViewport(400, 300);

    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;

    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();

    const ICON_BG = Color.rgba(250, 60, 60, 255);
    const TRACK_X: f32 = 170;

    const render_row = struct {
        fn render(item_node: *Node, idx: usize, cx_ptr: *Cx) void {
            _ = idx;
            const a = cx_ptr.allocator;
            const row = box(cx_ptr, .{
                .width = .{ .grow = .{} },
                .height = .{ .px = 24 },
                .direction = .row,
                .align_items = .center,
                .padding = .{ .left = 6, .right = 6 },
            }, .{}) catch return;
            const track = box(cx_ptr, .{
                .position = .absolute,
                .width = .{ .px = 48 },
                .height = .{ .px = 24 },
                .direction = .row,
                .align_items = .center,
                .gap = 4,
            }, .{}) catch return;
            track.setStyleInline(a, .{ .translate_x = 170, .translate_y = 0 });
            const icon = box(cx_ptr, .{
                .width = .{ .px = 13 },
                .height = .{ .px = 13 },
                .background = Color.rgba(250, 60, 60, 255),
            }, .{}) catch return;
            icon.setOpacity(0.0);
            track.appendChild(a, icon) catch return;
            row.appendChild(a, track) catch return;
            item_node.appendChild(a, row) catch return;
        }
    }.render;

    const result = try VirtualList(.{
        .item_count = 40,
        .item_height = 24,
        .width = 228,
        .height = 240,
        .overscan = 1,
    }).mount(scope, ctx, render_row);
    try root.appendChild(allocator, result.container);

    // Frame 1: initial mount. Icon opacity=0, should not appear in command stream.
    ctx.layout();
    _ = ctx.render();
    {
        const commands = ctx.lowerForEncoderPaintTable();
        for (commands) |cmd| {
            if (cmd.isFillRect() and Color.eql(cmd.color.toColor(), ICON_BG)) {
                try testing.expect(false); // opacity 0 shouldn't draw
            }
        }
    }

    // Simulate scroll (content translate_y non-zero, includes sub-row offset path).
    scroll_area.setScrollY(result.state.scroll_state, result.state.content_node, 36);
    ctx.layout();
    _ = ctx.render();
    _ = ctx.lowerForEncoderPaintTable();

    // Find icon node of bound slot (structure: slot > row > track > icon). Pick bound
    // data index mid-row (avoid clip edges), select by data index not world rect.
    var icon_node: ?*Node = null;
    var expect_x: f32 = 0;
    var best_slot: ?usize = null;
    var best_idx: usize = 0;
    for (result.state.pool_bindings, 0..) |binding, slot| {
        const idx = binding orelse continue;
        if (result.state.pool_nodes[slot].children.items.len == 0) continue;
        if (best_slot == null or (idx > best_idx + 1 and idx < 8)) {
            best_slot = slot;
            best_idx = idx;
        }
    }
    if (best_slot) |slot| {
        const row = result.state.pool_nodes[slot].children.items[0];
        if (row.children.items.len > 0) {
            const track = row.children.items[0];
            if (track.children.items.len > 0) {
                icon_node = track.children.items[0];
                expect_x = track.rectFromWorldOrFallback().x + TRACK_X;
            }
        }
    }
    try testing.expect(icon_node != null);

    // Hover direct-write: runtime setOpacity 0->1 (downstream app setTrackInk direct-
    // write path).
    icon_node.?.setOpacity(1.0);
    ctx.layout();
    _ = ctx.render();
    {
        const commands = ctx.lowerForEncoderPaintTable();
        var found = false;
        for (commands) |cmd| {
            if (cmd.isFillRect() and Color.eql(cmd.color.toColor(), ICON_BG)) {
                found = true;
                try testing.expectApproxEqAbs(expect_x, cmd.geom.x, 1.0);
            }
        }
        try testing.expect(found);
    }

    // Toggle back 0 -> toggle to 1 again (re-hover path, ghost is where it resurrects).
    // At 0 frame: icon must not appear in stream (ghost = cached splice passes stale entry).
    icon_node.?.setOpacity(0.0);
    ctx.layout();
    _ = ctx.render();
    {
        const commands = ctx.lowerForEncoderPaintTable();
        for (commands) |cmd| {
            if (cmd.isFillRect() and Color.eql(cmd.color.toColor(), ICON_BG)) {
                try testing.expect(false); // opacity 0 after icon lingers = ghost
            }
        }
    }
    // Continuous second frame still 0 (cached splice hits non-record frame), ghost
    // resurrects on "non-record frame".
    _ = ctx.render();
    {
        const commands = ctx.lowerForEncoderPaintTable();
        for (commands) |cmd| {
            if (cmd.isFillRect() and Color.eql(cmd.color.toColor(), ICON_BG)) {
                try testing.expect(false);
            }
        }
    }
    icon_node.?.setOpacity(1.0);
    ctx.layout();
    _ = ctx.render();
    {
        const commands = ctx.lowerForEncoderPaintTable();
        var found = false;
        for (commands) |cmd| {
            if (cmd.isFillRect() and Color.eql(cmd.color.toColor(), ICON_BG)) {
                found = true;
                try testing.expectApproxEqAbs(expect_x, cmd.geom.x, 1.0);
            }
        }
        try testing.expect(found);
    }
}

// downgrade must self-heal. growPool / slot take / reorderPoolNodes under OOM all mean
// "skip render this frame" but updateVisibleItems early-return only checks if visible range
// changed. If range unchanged, never retry; missing rows + wrong order stuck until user scroll.

fn expectRangeFullyBound(st: *const VirtualListState) !void {
    const range = st.visibleRange();
    var idx = range.start;
    while (idx < range.end) : (idx += 1) {
        if (!st.isBound(idx)) {
            std.debug.print("\n[VirtualList test] 行 {d} 未绑定：range=[{d},{d}) pool_size={d}\n", .{ idx, range.start, range.end, st.pool_size });
            return error.RowNotBound;
        }
    }
}

fn expectPoolOrderSane(st: *const VirtualListState) !void {
    // children = [top_spacer, active rows sorted by index, idle slot, bottom_spacer]
    const kids = st.content_node.children.items;
    try testing.expect(kids.len >= 2);
    try testing.expect(kids[0] == st.top_spacer);
    try testing.expect(kids[kids.len - 1] == st.bottom_spacer);
    var last_idx: ?usize = null;
    var seen_free = false;
    for (kids[1 .. kids.len - 1]) |k| {
        var bound: ?usize = null;
        for (st.pool_bindings, 0..) |b, slot| {
            if (st.pool_nodes[slot] == k) bound = b;
        }
        if (bound) |idx| {
            try testing.expect(!seen_free); // active rows must precede idle slot
            if (last_idx) |l| try testing.expect(idx > l);
            last_idx = idx;
        } else {
            seen_free = true;
        }
    }
}

test "VirtualList: growPool 失败后可见范围不变也会在下一帧重试扩池并绑满" {
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    const a = failing.allocator();
    var ctx = try Cx.init(a, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 600 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(a, null, ctx.owner);
    defer scope.dispose();

    const result = try VirtualList(.{ .item_count = 200, .item_height = 20, .width = 300, .height = 100, .overscan = 0 })
        .mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(a, result.container);
    const st = result.state;
    st.scroll_state.viewport_height = 100;
    st.updateVisibleItems();
    try expectRangeFullyBound(st);
    const small_pool = st.pool_size;

    // Viewport 4x larger: needed slot > pool, first growPool alloc fails this frame.
    st.scroll_state.viewport_height = 400;
    failing.fail_index = failing.alloc_index;
    st.updateVisibleItems();
    failing.fail_index = std.math.maxInt(usize);
    try testing.expectEqual(small_pool, st.pool_size); // grow really failed
    try testing.expect(st.rebind_incomplete);

    // Range unchanged. Pre-fix: early return, pool never grows, half visible rows
    // missing until user scrolls.
    st.updateVisibleItems();
    try testing.expect(st.pool_size > small_pool);
    try expectRangeFullyBound(st);
    try expectPoolOrderSane(st);
    try testing.expect(!st.rebind_incomplete);
}

test "VirtualList: reorderPoolNodes 失败后下一帧重排（新 slot 不能留在 bottom_spacer 之后）" {
    // First measure on clean fixture how many allocs "viewport 4x" pass uses, then on
    // another fixture fail last alloc, last lands in reorderPoolNodes (ensureTotalCapacity /
    // replaceChildOrder), pool growth and binding succeeded before.
    const Fixture = struct {
        fn run(a: std.mem.Allocator, fail_at_from_end: ?usize, failing: *testing.FailingAllocator) !void {
            var ctx = try Cx.init(a, std.testing.io);
            defer ctx.deinit();
            const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 600 } }, .{});
            ctx.root = root;
            const scope = try Scope.init(a, null, ctx.owner);
            defer scope.dispose();
            const result = try VirtualList(.{ .item_count = 200, .item_height = 20, .width = 300, .height = 100, .overscan = 0 })
                .mount(scope, ctx, struct {
                fn render(_: *Node, _: usize, _: *Cx) void {}
            }.render);
            try root.appendChild(a, result.container);
            const st = result.state;
            st.scroll_state.viewport_height = 100;
            st.updateVisibleItems();
            st.scroll_state.viewport_height = 400;
            if (fail_at_from_end) |from_end| {
                failing.fail_index = failing.alloc_index + @This().pass_allocs - 1 - from_end;
                st.updateVisibleItems();
                failing.fail_index = std.math.maxInt(usize);
                try testing.expect(failing.has_induced_failure);
                try testing.expect(st.rebind_incomplete);
                // Pre-fix: early return, order forever wrong.
                st.updateVisibleItems();
                try expectRangeFullyBound(st);
                try expectPoolOrderSane(st);
                try testing.expect(!st.rebind_incomplete);
            } else {
                const before = failing.alloc_index;
                st.updateVisibleItems();
                @This().pass_allocs = failing.alloc_index - before;
                try expectPoolOrderSane(st);
            }
        }
        var pass_allocs: usize = 0;
    };
    var counting = testing.FailingAllocator.init(testing.allocator, .{ .resize_fail_index = 0 });
    try Fixture.run(counting.allocator(), null, &counting);
    try testing.expect(Fixture.pass_allocs > 0);
    var failing = testing.FailingAllocator.init(testing.allocator, .{ .resize_fail_index = 0 });
    try Fixture.run(failing.allocator(), 0, &failing);
}

test "VirtualList: 回调报 markPoolNodeRenderIncomplete 后该行解绑并在下一趟重画" {
    const Probe = struct {
        var calls: usize = 0;
        var fail_left: usize = 2;
        fn render(node: *Node, index: usize, cx: *Cx) void {
            calls += 1;
            if (index == 1 and fail_left > 0) {
                fail_left -= 1;
                // Simulate callback mid-failure: half subtree built, then report incomplete
                const half = core.adoptChild(cx, cx.allocator, node, box(cx, .{}, .{}) catch return) catch return;
                _ = half;
                std.testing.expect(markPoolNodeRenderIncomplete(node)) catch unreachable;
                return;
            }
            node.setTestId("rendered");
        }
    };
    Probe.calls = 0;
    Probe.fail_left = 2;
    const a = testing.allocator;
    var ctx = try Cx.init(a, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 600 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(a, null, ctx.owner);
    defer scope.dispose();
    const result = try VirtualList(.{ .item_count = 5, .item_height = 20, .width = 300, .height = 100, .overscan = 0 })
        .mount(scope, ctx, Probe.render);
    try root.appendChild(a, result.container);
    const st = result.state;
    // Mount's first pass rendered 5 rows: index 1 fails once (fail_left 2->1) reports
    // incomplete
    try testing.expect(st.rebind_incomplete);
    try testing.expect(!st.isBound(1));
    try testing.expectEqual(@as(usize, 5), Probe.calls);
    st.scroll_state.viewport_height = 100;
    // Backoff: consecutive fail 1 pass -> wait 1. This pass wait only (range unchanged),
    // callback not called
    try testing.expectEqual(@as(u16, 1), st.render_retry_wait);
    st.updateVisibleItems();
    try testing.expectEqual(@as(usize, 5), Probe.calls);
    try testing.expect(st.rebind_incomplete);
    // Second real retry (visible range unchanged): pre-fix early return, index 1
    // forever empty; now re-call callback, fail again (1->0)
    st.updateVisibleItems();
    try testing.expectEqual(@as(usize, 6), Probe.calls);
    try testing.expect(st.rebind_incomplete);
    try testing.expect(!st.isBound(1));
    // Consecutive fail 2 passes -> wait 3
    try testing.expectEqual(@as(u16, 3), st.render_retry_wait);
    // Failed slot reclaimed: subtree cleared, exited a11y tree
    for (st.pool_nodes, 0..) |pn, slot| {
        if (st.pool_bindings[slot] == null) {
            try testing.expectEqual(@as(usize, 0), pn.children.items.len);
            try testing.expect(pn.behavior.interaction.a11y == null);
        }
    }
    // Wait 3 passes (callback not called), pass 4 retry succeeds -> bind, no longer
    // incomplete, backoff zeroed
    for (0..3) |_| st.updateVisibleItems();
    try testing.expectEqual(@as(usize, 6), Probe.calls);
    try testing.expect(!st.isBound(1));
    st.updateVisibleItems();
    try testing.expect(st.isBound(1));
    try testing.expect(!st.rebind_incomplete);
    try testing.expectEqual(@as(u16, 0), st.render_retry_wait);
    try testing.expectEqual(@as(u8, 0), st.render_retry_streak);
    var rendered: usize = 0;
    for (st.pool_bindings, 0..) |b, slot| {
        if (b != null and st.pool_nodes[slot].testId() != null) rendered += 1;
    }
    try testing.expectEqual(@as(usize, 5), rendered);
    // 4 other rows once each + index 1 three times
    try testing.expectEqual(@as(usize, 7), Probe.calls);
    // Not this VL's current bound pool node -> false (root not pool node)
    try testing.expect(!markPoolNodeRenderIncomplete(root));
}

test "review regression 3: generic default row geometry stays 32" {
    const p: VirtualListProps = .{};
    try std.testing.expectEqual(@as(f32, 32), p.item_height);
    try std.testing.expectEqual(@as(f32, 32), p.estimate_item_height);
}

test "LC3C VirtualList accessibility viewport includes layout border" {
    var cx = try Cx.init(testing.allocator, std.testing.io);
    defer cx.deinit();
    const scope = try Scope.init(testing.allocator, null, cx.owner);
    defer scope.dispose();
    const result = try VirtualList(.{ .item_count = 20, .item_height = 20, .width = 300, .height = 200 }).mount(scope, cx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    cx.root = result.container;
    result.container.style.padding = core.Padding.all(10);
    result.container.style.border = .{ .width = 5 };
    cx.layout();
    scroll_area.scrollbarBeforeRender(result.container);
    const viewport = VirtualListState.a11yViewport(result.state);
    try testing.expectEqual(@as(f32, 15), viewport.x);
    try testing.expectEqual(@as(f32, 15), viewport.y);
    try testing.expectEqual(@as(f32, 270), viewport.w);
    try testing.expectEqual(@as(f32, 170), viewport.h);
    result.container.style.border.overlay = true;
    result.container.markLayoutDirty();
    cx.layout();
    scroll_area.scrollbarBeforeRender(result.container);
    const overlay = VirtualListState.a11yViewport(result.state);
    try testing.expectEqual(@as(f32, 10), overlay.x);
    try testing.expectEqual(@as(f32, 10), overlay.y);
    try testing.expectEqual(@as(f32, 280), overlay.w);
    try testing.expectEqual(@as(f32, 180), overlay.h);
}

// ---- Hit index under scrolling (core/hit_runtime.zig HitBlock): each pool slot is a block ----

const VlHitRig = struct {
    cx: *Cx,
    scope: *Scope,
    state: *VirtualListState,
    container: *Node,

    /// Data index of the last clicked row (row click handlers carry their index).
    var clicked: ?usize = null;
    /// Bumped to make every row render differently (data change).
    var generation: usize = 0;

    const row_h: f32 = 28;
    const view_h: f32 = 280;

    fn rowHeight(index: usize, measured: bool) f32 {
        return if (measured) 20 + @as(f32, @floatFromInt(index % 4)) * 9 else row_h;
    }

    fn renderRow(node: *Node, index: usize, cx: *Cx, measured: bool) void {
        const row = box(cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = rowHeight(index, measured) } }, .{}) catch return;
        row.behavior.events.on_click = .{ .callback = onClick, .context = @ptrFromInt(index + 1 + generation * 100_000) };
        node.appendChild(cx.allocator, row) catch cx.freeNode(row);
    }

    fn onClick(ctx: *anyopaque) void {
        clicked = (@intFromPtr(ctx) - 1) % 100_000;
    }

    fn init(rig: *VlHitRig, count: usize, comptime measured: bool) !void {
        clicked = null;
        generation = 0;
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 300);
        try rig.cx.setTestFrameStep(16);
        rig.cx.caret_flip_host = true;
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
        rig.cx.root = root;
        const render = if (measured) struct {
            fn f(node: *Node, index: usize, cx: *Cx) void {
                renderRow(node, index, cx, true);
            }
        }.f else struct {
            fn f(node: *Node, index: usize, cx: *Cx) void {
                renderRow(node, index, cx, false);
            }
        }.f;
        const result = if (measured)
            try VirtualList(.{ .item_count = count, .measure_items = true, .estimate_item_height = 30, .width = 300, .height = view_h, .overscan = 2 }).mount(rig.scope, rig.cx, render)
        else
            try VirtualList(.{ .item_count = count, .item_height = row_h, .width = 300, .height = view_h, .overscan = 2 }).mount(rig.scope, rig.cx, render);
        try root.appendChild(testing.allocator, result.container);
        rig.state = result.state;
        rig.container = result.container;
        try rig.settle();
    }

    fn deinit(rig: *VlHitRig) void {
        rig.scope.dispose();
        rig.cx.deinit();
    }

    fn settle(rig: *VlHitRig) !void {
        var frames: usize = 0;
        while (rig.cx.wantsFrame() and frames < 600) : (frames += 1) {
            rig.cx.advanceFrameClock();
            rig.cx.layout();
            _ = rig.cx.render();
        }
        try testing.expect(!rig.cx.wantsFrame());
    }

    /// Data index of the row painted at content-space y (what the user sees there).
    fn expectedIndex(rig: *VlHitRig, y: f32) ?usize {
        const content_y = y - rig.container.rectFromWorldOrFallback().y - rig.state.content_node.style.translate_y;
        if (content_y < 0 or content_y >= rig.state.totalContentHeight()) return null;
        var lo: usize = 0;
        var hi: usize = rig.state.item_count;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (rig.state.offsetOf(mid + 1) <= content_y) lo = mid + 1 else hi = mid;
        }
        // Only rows rendered at their full measured height are unambiguous.
        const top = rig.state.offsetOf(lo);
        if (content_y - top < 2 or top + rig.state.itemHeight(lo) - content_y < 2) return null;
        return lo;
    }

    /// Data index of the row the hit index resolves at (x, y), through the pool slot it hit.
    fn hitIndex(rig: *VlHitRig, x: f32, y: f32) ?usize {
        var node = rig.cx.hitTest(x, y);
        while (node) |n| : (node = n.parent) {
            for (rig.state.pool_nodes, 0..) |slot, i| {
                if (slot == n) return rig.state.pool_bindings[i];
            }
        }
        return null;
    }

    fn click(rig: *VlHitRig, x: f32, y: f32) ?usize {
        clicked = null;
        rig.cx.handleMouseDown(x, y, .{});
        rig.cx.handleMouseUpEx(x, y, .left, .{});
        return clicked;
    }

    /// Every probed point resolves (hit test and click) to the row painted there.
    fn expectHitsMatchPaint(rig: *VlHitRig) !void {
        var y: f32 = 3;
        while (y < view_h) : (y += 11) {
            const want = rig.expectedIndex(y) orelse continue;
            try testing.expectEqual(@as(?usize, want), rig.hitIndex(100, y));
        }
        const probe_y: f32 = 137;
        if (rig.expectedIndex(probe_y)) |want| try testing.expectEqual(@as(?usize, want), rig.click(100, probe_y));
    }

    fn scroll(rig: *VlHitRig, dy: f32) void {
        rig.cx.handleScroll(.{ .x = 100, .y = 137, .dx = 0, .dy = dy });
    }
};

test "VirtualList hit: rows rebound by scrolling are hit at once, only they are rebuilt" {
    var rig: VlHitRig = undefined;
    try rig.init(1000, false);
    defer rig.deinit();
    const cx = rig.cx;
    const deltas = [_]f32{ -28, -7, -50, -28, -90, 13, -28, -28, 40, -200, -3 };
    for (0..4) |round| {
        for (deltas) |dy| {
            var bindings_before: [max_pool_size]?usize = undefined;
            @memcpy(bindings_before[0..rig.state.pool_size], rig.state.pool_bindings);
            const blocks_before = cx.interaction_index.stat_build_blocks;
            cx.input_perf = .{};
            // Event time, no frame in between: the hit scene commits the rebind first.
            rig.scroll(dy);
            try rig.expectHitsMatchPaint();
            try testing.expectEqual(@as(u32, 0), cx.input_perf.in_hit_full_rebuilds);
            var rebound: u32 = 0;
            for (rig.state.pool_bindings, 0..) |b, i| {
                if (!std.meta.eql(b, bindings_before[i])) rebound += 1;
            }
            // Rebuilt hit blocks: the rebound slots, plus the two spacers that resized.
            try testing.expect(cx.interaction_index.stat_build_blocks - blocks_before <= rebound + 2);
            if (round % 2 == 1) try rig.settle();
        }
    }
    try rig.settle();
    try rig.expectHitsMatchPaint();
}

test "VirtualList hit: fast scroll and both ends hit the painted rows" {
    var rig: VlHitRig = undefined;
    try rig.init(1000, false);
    defer rig.deinit();
    rig.scroll(-5000);
    try rig.expectHitsMatchPaint();
    try rig.settle();
    try rig.expectHitsMatchPaint();
    // Past the end: the last row is at the bottom.
    rig.scroll(-1_000_000);
    try rig.settle();
    try rig.expectHitsMatchPaint();
    try testing.expectEqual(@as(?usize, 999), rig.hitIndex(100, VlHitRig.view_h - 5));
    try testing.expectEqual(@as(?usize, 999), rig.click(100, VlHitRig.view_h - 5));
    // Back to the top in one event.
    rig.scroll(1_000_000);
    try rig.expectHitsMatchPaint();
    try rig.settle();
    try testing.expectEqual(@as(?usize, 0), rig.hitIndex(100, 5));
    try testing.expectEqual(@as(?usize, 0), rig.click(100, 5));
}

test "VirtualList hit: measured variable-height rows hit where they are painted" {
    var rig: VlHitRig = undefined;
    try rig.init(400, true);
    defer rig.deinit();
    const deltas = [_]f32{ -30, -61, -200, 45, -17, -900, 300, -2 };
    for (deltas) |dy| {
        rig.cx.input_perf = .{};
        rig.scroll(dy);
        try rig.settle();
        try rig.expectHitsMatchPaint();
        try testing.expectEqual(@as(u32, 0), rig.cx.input_perf.in_hit_full_rebuilds);
    }
}

test "VirtualList hit: data change rebinds visible rows and the hit index follows" {
    var rig: VlHitRig = undefined;
    try rig.init(1000, false);
    defer rig.deinit();
    rig.scroll(-300);
    try rig.settle();
    const old_row = rig.cx.hitTest(100, 137).?;
    VlHitRig.generation = 1;
    updateItemCount(rig.state, 600);
    // Event-time query straight after the data change: new row nodes, same painted indices.
    try rig.expectHitsMatchPaint();
    try testing.expect(rig.cx.hitTest(100, 137).? != old_row);
    try rig.settle();
    try rig.expectHitsMatchPaint();
    // Shrink below the scroll position: the list clamps and the hits follow.
    updateItemCount(rig.state, 5);
    try rig.settle();
    try rig.expectHitsMatchPaint();
    try testing.expectEqual(@as(?usize, 4), rig.hitIndex(100, 4 * VlHitRig.row_h + 10));
    try testing.expectEqual(@as(?usize, null), rig.hitIndex(100, 5 * VlHitRig.row_h + 10));
}

fn mountTranslateRig(ctx: *Cx, scope: *Scope, root: *Node, translate: bool) !VirtualListBuilder.MountResult {
    const result = try VirtualList(.{
        .item_count = 1000,
        .item_height = 32,
        .width = 300,
        .height = 200,
        .overscan = 2,
        .translate_content = translate,
    }).mount(scope, ctx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(ctx.allocator, result.container);
    result.state.scroll_state.viewport_height = 200;
    return result;
}

test "VirtualList: translate_content (default) moves the content node with the scroll offset" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();
    const result = try mountTranslateRig(ctx, scope, root, true);
    const st = result.state;
    st.scroll_state.scroll_y = 100 * 32;
    st.updateVisibleItems();
    try testing.expectEqual(@as(f32, -3200), st.content_node.style.translate_y);
    try testing.expectEqual(@as(usize, 98), st.visibleRange().start);
    scrollToIndex(st, 10);
    try testing.expectEqual(@as(f32, -320), st.content_node.style.translate_y);
}

test "VirtualList: the content translate follows the window's physical pixel grid, also across a scale change" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    ctx.setWindowMetrics(400, 300, 1.5);
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();
    const result = try mountTranslateRig(ctx, scope, root, true);
    const st = result.state;
    const content = st.content_node;
    const Grid = struct {
        fn expectOn(node: *const Node, scale: f32, scroll_y: f32) !void {
            const pixels = node.style.translate_y * scale;
            try testing.expect(@abs(pixels - @round(pixels)) < 0.001);
            try testing.expectApproxEqAbs(-scroll_y, node.style.translate_y, 0.5 / scale);
        }
    };

    // 10.4pt is 15.6 physical pixels at 1.5x: a fixed 2x grid would leave it on 15.75.
    st.scroll_state.scroll_y = 10.4;
    st.updateVisibleItems();
    try Grid.expectOn(content, 1.5, 10.4);

    ctx.setWindowMetrics(400, 300, 1);
    for (0..3) |_| {
        ctx.frame_count += 1;
        ctx.frame_time_ms += 16;
        ctx.layout();
        _ = ctx.render();
    }
    try testing.expectEqual(@as(f32, 10.4), st.scroll_state.scroll_y);
    try Grid.expectOn(content, 1, 10.4);
}

test "VirtualList: translate_content=false leaves the content translate to the outer scroll owner" {
    const allocator = testing.allocator;
    var ctx = try Cx.init(allocator, std.testing.io);
    defer ctx.deinit();
    const root = try box(ctx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    ctx.root = root;
    const scope = try Scope.init(allocator, null, ctx.owner);
    defer scope.dispose();
    const result = try mountTranslateRig(ctx, scope, root, false);
    const st = result.state;
    const content = st.content_node;
    try testing.expectEqual(@as(f32, 0), content.style.translate_y);
    // The outer owner's translate (here 7) survives every internal path; the range still follows
    // scroll_y.
    content.style.translate_y = 7;
    st.scroll_state.scroll_y = 100 * 32;
    st.updateVisibleItems();
    try testing.expectEqual(@as(f32, 7), content.style.translate_y);
    try testing.expectEqual(@as(usize, 98), st.visibleRange().start);
    vlBeforeRender(content);
    updateItemCount(st, 900);
    try testing.expectEqual(@as(f32, 7), content.style.translate_y);
    scrollToIndex(st, 10);
    try testing.expectEqual(@as(f32, 320), st.scroll_state.scroll_y);
    try testing.expectEqual(@as(f32, 7), content.style.translate_y);
    scrollIndexIntoView(st, 500, .start);
    try testing.expectEqual(@as(f32, 500 * 32), st.scroll_state.scroll_y);
    try testing.expectEqual(@as(f32, 7), content.style.translate_y);
    for (0..4) |_| {
        ctx.frame_count += 1;
        ctx.frame_time_ms += 16;
        _ = ctx.render();
    }
    try testing.expectEqual(@as(usize, 498), st.visibleRange().start);
    try testing.expectEqual(@as(f32, 7), content.style.translate_y);
}

/// Embedded-mode rig: an owner ScrollArea (300 x 200 at the window origin) whose content is a
/// 50pt header, the list (measured rows, estimate 30, real 20 / 29 / 38 / 47) and a tail.
const VlEmbeddedRig = struct {
    cx: *Cx,
    scope: *Scope,
    owner: scroll_area.ScrollAreaResult,
    list: VirtualListBuilder.MountResult,
    tail: *Node,
    live: usize = 0,

    const header_h: f32 = 50;
    const view_h: f32 = 200;

    fn release(rig: *VlEmbeddedRig) void {
        rig.live -= 1;
    }

    fn renderRow(node: *Node, index: usize, list_scope: *Scope, cx: *Cx, raw: ?*anyopaque) void {
        const rig: *VlEmbeddedRig = @ptrCast(@alignCast(raw.?));
        view.renderInto(list_scope, cx, node, struct {
            fn row(r: *VlEmbeddedRig, i: usize, row_scope: *Scope, c: *Cx) !*Node {
                const n = try box(c, .{ .width = .{ .grow = .{} }, .height = .{ .px = VlHitRig.rowHeight(i, true) + vl_rig_extra } }, .{});
                errdefer c.freeNode(n);
                try row_scope.onCleanup(VlEmbeddedRig, r, release);
                r.live += 1;
                return n;
            }
        }.row, rig, .{index}, "embedded row") catch {
            _ = markPoolNodeRenderIncomplete(node);
        };
    }

    fn init(rig: *VlEmbeddedRig, count: usize, tail_h: f32) !void {
        return rig.initWith(count, tail_h, false);
    }

    fn initWith(rig: *VlEmbeddedRig, count: usize, tail_h: f32, observe: bool) !void {
        rig.live = 0;
        rig.cx = try Cx.init(testing.allocator, testing.io);
        errdefer rig.cx.deinit();
        rig.cx.setViewport(400, 300);
        try rig.cx.setTestFrameStep(16);
        rig.scope = try Scope.init(testing.allocator, null, rig.cx.owner);
        errdefer rig.scope.dispose();
        const root = try box(rig.cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 }, .direction = .column }, .{});
        rig.cx.root = root;
        rig.owner = try scroll_area.ScrollArea(.{ .width = 300, .height = view_h, .rubber_band_y = false }).mount(rig.scope, rig.cx);
        try root.appendChild(testing.allocator, rig.owner.container);
        const header = try box(rig.cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = header_h }, .flex_shrink = 0 }, .{});
        try rig.owner.content.appendChild(testing.allocator, header);
        rig.list = try VirtualList(.{ .item_count = count, .measure_items = true, .estimate_item_height = 30, .overscan = 2, .scroll_owner = rig.owner, .observe_item_resize = observe }).mountScoped(rig.scope, rig.cx, rig, renderRow);
        try rig.owner.content.appendChild(testing.allocator, rig.list.container);
        rig.tail = try box(rig.cx, .{ .width = .{ .grow = .{} }, .height = .{ .px = tail_h }, .flex_shrink = 0 }, .{});
        try rig.owner.content.appendChild(testing.allocator, rig.tail);
        rig.frames(8);
    }

    fn deinit(rig: *VlEmbeddedRig) void {
        rig.scope.dispose();
        rig.cx.deinit();
    }

    fn frames(rig: *VlEmbeddedRig, count: usize) void {
        for (0..count) |_| {
            rig.cx.advanceFrameClock();
            rig.cx.layout();
            _ = rig.cx.render();
        }
    }

    fn scrollTo(rig: *VlEmbeddedRig, y: f32) void {
        scroll_area.setScrollY(rig.owner.state, rig.owner.content, y);
        rig.cx.requestRedraw();
        rig.frames(8);
    }

    /// Window y of the bound row `index` (null: not bound).
    fn rowTop(rig: *VlEmbeddedRig, index: usize) ?f32 {
        const st = rig.list.state;
        for (st.pool_bindings, st.pool_nodes) |binding, node| if (binding == index) return node.globalRect().y;
        return null;
    }

    fn bound(rig: *VlEmbeddedRig) usize {
        var n: usize = 0;
        for (rig.list.state.pool_bindings) |binding| n += @intFromBool(binding != null);
        return n;
    }
};

test "VirtualList scroll_owner: no ScrollArea of its own; the window follows the owner's scroll" {
    var rig: VlEmbeddedRig = undefined;
    try rig.init(1000, 100);
    defer rig.deinit();
    const st = rig.list.state;
    const container = rig.list.container;
    // A plain box: only the content node, no scrollbars, no wheel handler, no clip.
    try testing.expectEqual(@as(usize, 1), container.children.items.len);
    try testing.expectEqual(st.content_node, container.children.items[0]);
    try testing.expect(container.behavior.events.on_event == null);
    try testing.expect(!container.style.clipsOverflow());
    // As tall as the whole list, inside the owner's content after the header.
    try testing.expectApproxEqAbs(st.totalContentHeight(), container.globalRect().h, 0.01);
    try testing.expectApproxEqAbs(VlEmbeddedRig.header_h, container.globalRect().y, 0.01);
    try testing.expectEqual(@as(usize, 0), st.visibleRange().start);
    try testing.expect(rig.bound() < 20);
    try testing.expectEqual(rig.bound(), rig.live);

    rig.scrollTo(12000);
    try testing.expectEqual(@as(f32, 0), st.content_node.style.translate_y);
    const range = st.visibleRange();
    try testing.expect(range.start > 300);
    try testing.expect(range.end - range.start < 20);
    try testing.expectEqual(rig.bound(), rig.live);
    // A bound row is really in the owner's viewport.
    var seen = false;
    for (range.start..range.end) |i| if (rig.rowTop(i)) |y| {
        if (y >= 0 and y < VlEmbeddedRig.view_h) seen = true;
    };
    try testing.expect(seen);
    // The list's own record mirrors the owner: offset = owner scroll less the header.
    try testing.expectApproxEqAbs(rig.owner.state.scroll_y - VlEmbeddedRig.header_h, st.scroll_state.scroll_y, 0.6);
    try testing.expectEqual(VlEmbeddedRig.view_h, st.scroll_state.viewport_height);
}

test "VirtualList scroll_owner: rows measured above the reader move the owner, not the screen" {
    var rig: VlEmbeddedRig = undefined;
    try rig.init(1000, 100);
    defer rig.deinit();
    const st = rig.list.state;
    rig.scrollTo(12000);
    // A row inside the viewport; scroll up in steps so unmeasured rows (estimate 30, real
    // 20..47) enter above it. Each step must move it by exactly the step.
    var tracked: usize = st.visibleRange().start;
    while (tracked < st.visibleRange().end) : (tracked += 1) {
        if (rig.rowTop(tracked)) |y| if (y >= 60) break;
    }
    var moved: f32 = 0;
    for (0..6) |_| {
        const before = rig.rowTop(tracked).?;
        const from = rig.owner.state.scroll_y;
        rig.scrollTo(from - 25);
        moved += 25;
        if (rig.rowTop(tracked)) |after| try testing.expectApproxEqAbs(before + 25, after, 0.6) else break;
    }
    try testing.expect(moved >= 50);
}

test "VirtualList scroll_owner: a reader in the content after the list keeps its place when the list's height settles" {
    var rig: VlEmbeddedRig = undefined;
    // Tail taller than the viewport: at the end the viewport is entirely below the list.
    try rig.init(1000, 400);
    defer rig.deinit();
    const st = rig.list.state;
    const estimated = st.totalContentHeight();
    scroll_area.setScrollY(rig.owner.state, rig.owner.content, rig.owner.state.maxScrollY());
    rig.cx.requestRedraw();
    rig.frames(1);
    const tail_y = rig.tail.globalRect().y;
    // Whether or not the frame runs the hook of a list that is entirely outside the owner's clip,
    // a pass there binds and measures the list's last rows.
    for (0..4) |_| {
        st.updateVisibleItems();
        rig.frames(2);
    }
    try testing.expect(st.visibleRange().end == 1000);
    // The last rows were measured (the list's height changed) ...
    try testing.expect(@abs(st.totalContentHeight() - estimated) > 1);
    // ... and the tail did not move on screen: the owner took the whole change.
    try testing.expectApproxEqAbs(tail_y, rig.tail.globalRect().y, 0.6);
    try testing.expectApproxEqAbs(VlEmbeddedRig.view_h, rig.tail.globalRect().y + 400, 0.6);
}

test "VirtualList scroll_owner: programmatic and assistive scrolling move the owner" {
    var rig: VlEmbeddedRig = undefined;
    try rig.init(1000, 100);
    defer rig.deinit();
    const st = rig.list.state;
    scrollToIndex(st, 500);
    rig.cx.requestRedraw();
    rig.frames(8);
    try testing.expectEqual(@as(f32, 0), st.content_node.style.translate_y);
    try testing.expectApproxEqAbs(@as(f32, 0), rig.rowTop(500).?, 0.6);
    // Already visible: `.nearest` does not move.
    const at = rig.owner.state.scroll_y;
    ensureVisible(st, 501);
    try testing.expectEqual(at, rig.owner.state.scroll_y);
    scrollIndexIntoView(st, 520, .start);
    rig.cx.requestRedraw();
    rig.frames(8);
    try testing.expectApproxEqAbs(@as(f32, 0), rig.rowTop(520).?, 0.6);

    // Semantic collection: item rects resolve to where the rows are, and its scroll goes to the
    // owner.
    const provider = st.content_node.behavior.interaction.a11y.?.collection.?;
    const viewport = provider.vtable.viewport(provider.ctx);
    const offset = provider.vtable.scroll_offset(provider.ctx);
    const item = provider.vtable.item_rect(provider.ctx, 520);
    try testing.expectApproxEqAbs(rig.rowTop(520).?, viewport.y + item.y - offset, 0.6);
    try testing.expectEqual(VlEmbeddedRig.view_h, viewport.h);
    provider.vtable.apply_scroll(provider.ctx, st.offsetOf(40));
    rig.frames(8);
    try testing.expectApproxEqAbs(@as(f32, 0), rig.rowTop(40).?, 0.6);
}

test "VirtualList scroll_owner: the list freed alone releases its rows and leaves the owner intact" {
    var rig: VlEmbeddedRig = undefined;
    try rig.init(1000, 100);
    defer rig.deinit();
    try testing.expect(rig.live > 0);
    const owner_hook = rig.owner.container.meta.per_frame.hooks.before_render.main;
    const owner_events = rig.owner.container.behavior.events.on_event;
    try testing.expect(owner_events != null);
    rig.scrollTo(3000);
    const container = rig.list.container;
    rig.cx.detachChild(rig.owner.content, container);
    rig.cx.freeNode(container);
    try testing.expectEqual(@as(usize, 0), rig.live);
    // The owner is untouched: its hook, its wheel handler, its other content.
    try testing.expectEqual(owner_hook, rig.owner.container.meta.per_frame.hooks.before_render.main);
    try testing.expectEqual(owner_events, rig.owner.container.behavior.events.on_event);
    try testing.expectEqual(@as(usize, 2), rig.owner.content.children.items.len);
    rig.frames(4);
}

test "VirtualList scroll_owner: disposing the scope the list was mounted in releases its rows" {
    var rig: VlEmbeddedRig = undefined;
    try rig.init(10, 100);
    defer rig.deinit();
    const owned = try rig.scope.childScope();
    var second: VlEmbeddedRig = rig;
    second.live = 0;
    const list = try VirtualList(.{ .item_count = 500, .measure_items = true, .estimate_item_height = 30, .overscan = 2, .scroll_owner = rig.owner }).mountScoped(owned, rig.cx, &second, VlEmbeddedRig.renderRow);
    try rig.owner.content.appendChild(testing.allocator, list.container);
    rig.frames(8);
    try testing.expect(second.live > 0);
    owned.dispose();
    try testing.expectEqual(@as(usize, 0), second.live);
    rig.cx.detachChild(rig.owner.content, list.container);
    rig.cx.destroyDetached(list.container);
    rig.frames(4);
    try testing.expect(rig.live > 0);
}

/// Rows of the embedded rig read their extra height from here (a "width change" for all rows).
var vl_rig_extra: f32 = 0;

test "VirtualList: seedItemEstimate starts from known heights; on_item_measured reports what layout records" {
    const Report = struct {
        var count: usize = 0;
        var last: [64]f32 = @splat(0);
        fn measured(index: usize, height: f32, raw: ?*anyopaque) void {
            testing.expect(raw != null) catch unreachable;
            count += 1;
            if (index < last.len) last[index] = height;
        }
    };
    Report.count = 0;
    Report.last = @splat(0);
    var rig: VlEmbeddedRig = undefined;
    try rig.init(4, 100);
    defer rig.deinit();
    const list = try VirtualList(.{ .item_count = 60, .measure_items = true, .estimate_item_height = 30, .overscan = 2, .height = 200, .width = 300, .on_item_measured = Report.measured }).mountScoped(rig.scope, rig.cx, &rig, VlEmbeddedRig.renderRow);
    const st = list.state;
    try testing.expectEqual(@as(f32, 60 * 30), st.totalContentHeight());
    // Row 50 is known to be 38 (index % 4 == 2 in the rig); row 51 (really 47) is seeded stale.
    seedItemEstimate(st, 50, 38);
    seedItemEstimate(st, 51, 100);
    seedItemEstimate(st, 60, 10);
    seedItemEstimate(st, 5, 0);
    try testing.expectEqual(@as(f32, 60 * 30 + 8 + 70), st.totalContentHeight());
    try testing.expectEqual(@as(f32, 60 * 30 + 8 + 70), st.scroll_state.content_height);
    try testing.expectEqual(@as(f32, 38), st.itemHeight(50));
    try testing.expect(!st.measured.?.hasMeasurement(50));
    try testing.expectEqual(@as(usize, 0), Report.count);
    try rig.cx.root.?.appendChild(testing.allocator, list.container);
    rig.frames(6);
    // The rows on screen were measured and reported once each (real heights 20 / 29 / 38 / 47).
    const first = Report.count;
    try testing.expect(first >= 5);
    try testing.expectEqual(@as(f32, 20), Report.last[0]);
    try testing.expectEqual(@as(f32, 29), Report.last[1]);
    try testing.expectEqual(@as(f32, 47), Report.last[3]);
    rig.frames(6);
    try testing.expectEqual(first, Report.count);
    // Shown: a seed is only an estimate. Both rows are measured and reported; the stale one is
    // corrected.
    scrollToIndex(st, 48);
    rig.cx.requestRedraw();
    rig.frames(6);
    try testing.expectEqual(@as(f32, 38), Report.last[50]);
    try testing.expectEqual(@as(f32, 47), Report.last[51]);
    try testing.expectEqual(@as(f32, 47), st.itemHeight(51));
    try testing.expect(st.measured.?.hasMeasurement(51));
}

test "VirtualList observe_item_resize: a shown row that changes height on its own is followed in the next frame" {
    vl_rig_extra = 0;
    var rig: VlEmbeddedRig = undefined;
    try rig.initWith(200, 100, true);
    defer rig.deinit();
    const st = rig.list.state;
    rig.scrollTo(900);
    const range = st.visibleRange();
    // A row inside the viewport and the one after it.
    var index = range.start;
    while (index < range.end) : (index += 1) if (rig.rowTop(index)) |y| {
        if (y >= 40) break;
    };
    const top = rig.rowTop(index).?;
    const next = rig.rowTop(index + 1).?;
    const total = st.totalContentHeight();
    const before = st.itemHeight(index);
    // Its content grows by 60 without the list being told.
    const slot = for (st.pool_bindings, st.pool_nodes) |binding, node| {
        if (binding == index) break node;
    } else unreachable;
    const row = slot.children.items[0];
    row.style.height = .{ .px = before + 60 };
    row.markLayoutDirty();
    rig.cx.requestRedraw();
    rig.frames(3);
    try testing.expectEqual(before + 60, st.itemHeight(index));
    try testing.expectApproxEqAbs(total + 60, st.totalContentHeight(), 0.01);
    // The row stays, what follows it moves down by the growth: no overlap, no stale slot.
    try testing.expectApproxEqAbs(top, rig.rowTop(index).?, 0.6);
    try testing.expectApproxEqAbs(next + 60, rig.rowTop(index + 1).?, 0.6);
    try testing.expectApproxEqAbs(st.totalContentHeight(), rig.list.container.globalRect().h, 0.01);
}

test "VirtualList: without observe_item_resize a measured row stays locked until it is invalidated" {
    var rig: VlEmbeddedRig = undefined;
    try rig.initWith(200, 100, false);
    defer rig.deinit();
    const st = rig.list.state;
    const before = st.itemHeight(1);
    const slot = for (st.pool_bindings, st.pool_nodes) |binding, node| {
        if (binding == 1) break node;
    } else unreachable;
    slot.children.items[0].style.height = .{ .px = before + 60 };
    slot.children.items[0].markLayoutDirty();
    rig.cx.requestRedraw();
    rig.frames(3);
    try testing.expectEqual(before, st.itemHeight(1));
    invalidateMeasurement(st, 1);
    rig.cx.requestRedraw();
    rig.frames(3);
    try testing.expectEqual(before + 60, st.itemHeight(1));
}

test "VirtualList remeasureAll: nothing moves at the call; rows are measured again and the reader keeps its place" {
    vl_rig_extra = 0;
    defer vl_rig_extra = 0;
    var rig: VlEmbeddedRig = undefined;
    try rig.initWith(400, 100, true);
    defer rig.deinit();
    const st = rig.list.state;
    rig.scrollTo(4000);
    // Scroll up a little so rows above the reader are measured too.
    rig.scrollTo(3800);
    const range = st.visibleRange();
    // The first row that starts inside the viewport: everything before it is "above the reader".
    var tracked = range.start;
    while (tracked < range.end) : (tracked += 1) if (rig.rowTop(tracked)) |y| {
        if (y >= 0) break;
    };
    try testing.expect(tracked >= range.start + 2);
    const top = rig.rowTop(tracked).?;
    const total = st.totalContentHeight();
    const measured_before = st.itemHeight(tracked);
    // "New width": every row is 12 taller from now on.
    vl_rig_extra = 12;
    remeasureAll(st);
    // Same geometry at the call; no row counts as measured.
    try testing.expectEqual(total, st.totalContentHeight());
    try testing.expectEqual(measured_before, st.itemHeight(tracked));
    try testing.expect(!st.measured.?.hasMeasurement(tracked));
    // The shown rows are rendered again by the caller's own change (here: refreshRange).
    refreshRange(st, range.start, range.end);
    rig.cx.requestRedraw();
    rig.frames(6);
    try testing.expectEqual(measured_before + 12, st.itemHeight(tracked));
    // Rows above the reader grew, the owner was moved by the same amount: the tracked row stays.
    try testing.expectApproxEqAbs(top, rig.rowTop(tracked).?, 0.6);
    // Scrolling up into rows measured before the change: each is measured again as it comes in,
    // and each step still moves the tracked row by exactly the step.
    for (0..5) |_| {
        const before = rig.rowTop(tracked) orelse break;
        rig.scrollTo(rig.owner.state.scroll_y - 25);
        const after = rig.rowTop(tracked) orelse break;
        try testing.expectApproxEqAbs(before + 25, after, 0.6);
    }
}

const AnchorKeys = struct {
    keys: []const ItemKey,
    fn key(index: usize, ctx: ?*anyopaque) ItemKey {
        const self: *const AnchorKeys = @ptrCast(@alignCast(ctx.?));
        return self.keys[index];
    }
};

fn mountAnchorList(scope: *Scope, cx: *Cx, root: *Node, keys: *AnchorKeys) !VirtualListBuilder.MountResult {
    const result = try VirtualList(.{
        .item_count = keys.keys.len,
        .item_height = 20,
        .width = 200,
        .height = 100,
        .item_key_fn = AnchorKeys.key,
        .item_key_context = keys,
    }).mount(scope, cx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try root.appendChild(testing.allocator, result.container);
    cx.layout();
    _ = cx.render();
    return result;
}

test "VirtualList: persist anchor names the first visible row by key and comes back to it after rows were inserted above" {
    const a = testing.allocator;
    var first_keys: [100]ItemKey = undefined;
    for (&first_keys, 0..) |*k, i| k.* = 1000 + i;
    var anchor: PersistAnchor = undefined;
    {
        var cx = try Cx.init(a, std.testing.io);
        defer cx.deinit();
        cx.root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
        const scope = try Scope.init(a, null, cx.owner);
        defer scope.dispose();
        var keys: AnchorKeys = .{ .keys = &first_keys };
        const list = try mountAnchorList(scope, cx, cx.root.?, &keys);
        scrollToIndex(list.state, 40);
        scroll_area.setScrollY(list.state.scroll_state, list.state.content_node, list.state.scroll_state.scroll_y + 7);
        anchor = persistAnchor(list.container) orelse return error.NoAnchor;
        try testing.expectEqual(@as(ItemKey, 1040), anchor.item_key);
        try testing.expectApproxEqAbs(@as(f32, 7), anchor.item_offset, 0.5);
    }
    // The next run: ten rows were inserted at the head meanwhile.
    var second_keys: [110]ItemKey = undefined;
    for (second_keys[0..10], 0..) |*k, i| k.* = 1 + i;
    for (second_keys[10..], 0..) |*k, i| k.* = 1000 + i;
    var cx = try Cx.init(a, std.testing.io);
    defer cx.deinit();
    cx.root = try box(cx, .{ .width = .{ .px = 400 }, .height = .{ .px = 300 } }, .{});
    const scope = try Scope.init(a, null, cx.owner);
    defer scope.dispose();
    var keys: AnchorKeys = .{ .keys = &second_keys };
    const list = try mountAnchorList(scope, cx, cx.root.?, &keys);
    try testing.expectEqual(AnchorRestore.met, restorePersistAnchor(list.container, anchor));
    // Row 1040 is now index 50: 50 * 20 + 7.
    try testing.expectApproxEqAbs(@as(f32, 1007), list.state.scroll_state.scroll_y, 0.5);
    // A key no row has any more restores nothing.
    try testing.expectEqual(AnchorRestore.missing, restorePersistAnchor(list.container, .{ .item_key = 99_999, .item_offset = 0 }));
    // The last row cannot reach the top of a 100 px viewport: found, but clamped.
    try testing.expectEqual(AnchorRestore.clamped, restorePersistAnchor(list.container, .{ .item_key = 1099, .item_offset = 0 }));
    // Retrying while still clamped writes nothing (no repaint that would drive frames).
    cx.layout();
    _ = cx.render();
    cx.needs_redraw = false;
    const dirty_before = list.state.content_node.frame_state.state_bits.dirty.core.render;
    try testing.expectEqual(AnchorRestore.clamped, restorePersistAnchor(list.container, .{ .item_key = 1099, .item_offset = 0 }));
    try testing.expect(!cx.needs_redraw);
    try testing.expectEqual(dirty_before, list.state.content_node.frame_state.state_bits.dirty.core.render);
    // An offset at the row's end stays within the row.
    try testing.expectEqual(AnchorRestore.met, restorePersistAnchor(list.container, .{ .item_key = 1040, .item_offset = 20 }));
    try testing.expect(persistAnchor(list.container).?.item_key == 1040);
    // Index keys are positions, not data: no anchor without item_key_fn.
    const plain = try VirtualList(.{ .item_count = 10, .item_height = 20, .width = 200, .height = 100 }).mount(scope, cx, struct {
        fn render(_: *Node, _: usize, _: *Cx) void {}
    }.render);
    try cx.root.?.appendChild(a, plain.container);
    try testing.expect(persistAnchor(plain.container) == null);
}
