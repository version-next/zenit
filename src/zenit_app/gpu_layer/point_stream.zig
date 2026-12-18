//! PointStream: device thread -> GPU-visible slot buffers, zero copies on the UI
//! thread.
//!
//! Every slot is a persistently mapped GPU buffer sized for `max_points`. The
//! producer (any thread, typically an SDK callback) writes records straight into
//! the mapping and publishes; the UI thread only swaps a slot index (see
//! slot_ring.zig) and binds the buffer. Nothing is allocated after `create`, and
//! unchanged data is never re-uploaded: a slot is GPU-readable in place.
//!
//! Backend notes: Metal, D3D12 and Vulkan draw from the memory the producer
//! wrote (host-visible storage). D3D11 and OpenGL have no such storage: there
//! the producer writes a CPU mirror and the UI thread uploads a slot once, when
//! it takes it.
const std = @import("std");
const gpu = @import("gpu");
const slot_ring = @import("slot_ring.zig");
const types = @import("types.zig");

pub const Point = types.Point;
pub const Stats = slot_ring.Stats;

pub const Options = struct {
    /// Capacity per frame. Slots are allocated up front: memory = slots * max_points * 16 B.
    max_points: u32,
    /// Slot count (2..8). 3 covers "displayed + publishing + writing"; add one for
    /// each GPU frame that may still read a retired slot. Default 4.
    slots: u8 = 4,
    label: []const u8 = "Zenit.PointStream",
};

/// Largest slot. D3D12 guarantees 128 MiB per storage buffer and OpenGL 4.3 as
/// little as 16 MiB; the device's own limit applies on top of this one.
pub const max_slot_bytes: u64 = 128 << 20;

pub const PointStream = struct {
    allocator: std.mem.Allocator,
    ring: slot_ring.SlotRing,
    buffers: [slot_ring.max_slots]gpu.Backend.Buffer = undefined,
    mapped: [slot_ring.max_slots][*]Point = undefined,
    capacity: u32,
    /// A layer draws this stream (UI thread). One draw per stream: a slot has one
    /// consumer. Destroy only when false.
    attached: bool = false,
    /// Slots no longer shown that a submitted frame may still read (UI thread).
    retiring: [slot_ring.max_slots]Retiring = undefined,
    retiring_len: u8 = 0,
    /// Wakes the UI loop: after each commit, and when the producer found every
    /// slot busy (the UI thread may be asleep with retired slots to give back).
    /// Set by the layer, read by the producer.
    wake: std.atomic.Value(?*const fn () void) = .init(null),

    const Retiring = struct {
        slot: u8,
        /// Newest frame that read the slot.
        fence: gpu.Backend.CommandBuffer,
    };

    pub const Writer = struct {
        stream: *PointStream,
        slot: u8,
        /// Write records here: this is the GPU buffer's mapping (write-combined:
        /// write sequentially, never read back).
        points: []Point,

        /// Publish `count` records as the newest frame. Never blocks.
        pub fn commit(self: Writer, count: u32, seq: u64, timestamp_ns: u64) void {
            const n = @min(count, self.stream.capacity);
            self.stream.ring.publish(self.slot, .{ .count = n, .seq = seq, .timestamp_ns = timestamp_ns });
            self.stream.wakeUi();
        }

        pub fn cancel(self: Writer) void {
            self.stream.ring.cancel(self.slot);
        }
    };

    pub fn create(allocator: std.mem.Allocator, device: *gpu.Backend.Device, opts: Options) !*PointStream {
        if (opts.max_points == 0) return error.InvalidCapacity;
        const size: u64 = @as(u64, opts.max_points) * @sizeOf(Point);
        if (size > max_slot_bytes) return error.PointStreamTooLarge;
        const self = try allocator.create(PointStream);
        errdefer allocator.destroy(self);
        self.* = .{
            .allocator = allocator,
            .ring = slot_ring.SlotRing.init(@max(2, @min(opts.slots, slot_ring.max_slots))),
            .capacity = opts.max_points,
        };
        var made: usize = 0;
        errdefer for (self.buffers[0..made]) |*b| b.destroy();
        while (made < self.ring.slot_count) : (made += 1) {
            self.buffers[made] = try device.createBuffer(allocator, .{
                .label = opts.label,
                .size = size,
                .usage = .{ .storage = true, .map_write = true },
                .in_place_stride = @sizeOf(Point),
            });
            const bytes = try self.buffers[made].getMappedRange(0, size);
            self.mapped[made] = @ptrCast(@alignCast(bytes.ptr));
        }
        return self;
    }

    /// Release the GPU storage, on the UI thread and after its producer stopped.
    /// Submitted frames keep the buffers they read alive.
    /// Detach it from its layer first (`PointLayer.destroy` / `replaceStream`).
    pub fn destroy(self: *PointStream) void {
        std.debug.assert(!self.attached);
        for (self.retiring[0..self.retiring_len]) |*r| r.fence.deinit();
        for (self.buffers[0..self.ring.slot_count]) |*b| b.destroy();
        self.allocator.destroy(self);
    }

    /// Any thread. Null when every slot is busy (counted as dropped).
    pub fn acquireWrite(self: *PointStream) ?Writer {
        const slot = self.ring.acquire() orelse {
            self.wakeUi();
            return null;
        };
        return .{ .stream = self, .slot = slot, .points = self.mapped[slot][0..self.capacity] };
    }

    fn wakeUi(self: *const PointStream) void {
        if (self.wake.load(.acquire)) |w| w();
    }

    /// Consumer (UI thread): own the newest published frame, readable by draws.
    pub fn take(self: *PointStream) !?u8 {
        const slot = self.ring.take() orelse return null;
        errdefer self.ring.release(slot);
        try self.buffers[slot].didWrite(@as(u64, self.ring.metaOf(slot).count) * @sizeOf(Point));
        return slot;
    }

    /// Consumer: stop showing a slot. The producer gets it back once `fence`
    /// (owned here from now on; null = no frame read it) completed.
    pub fn retire(self: *PointStream, slot: u8, fence: ?gpu.Backend.CommandBuffer) void {
        self.retiring[self.retiring_len] = .{ .slot = slot, .fence = fence orelse return self.ring.release(slot) };
        self.retiring_len += 1;
    }

    /// Consumer: give completed slots back to the producer.
    pub fn reclaim(self: *PointStream) void {
        var i: u8 = 0;
        while (i < self.retiring_len) {
            const r = &self.retiring[i];
            if (!r.fence.isCompleted()) {
                i += 1;
                continue;
            }
            r.fence.deinit();
            self.ring.release(r.slot);
            self.retiring_len -= 1;
            self.retiring[i] = self.retiring[self.retiring_len];
        }
    }

    pub fn stats(self: *const PointStream) Stats {
        return self.ring.stats();
    }

    pub fn memoryBytes(self: *const PointStream) u64 {
        return @as(u64, self.ring.slot_count) * self.capacity * @sizeOf(Point);
    }
};
