//! Lock-free "latest wins" slot ring between one producer thread (a device SDK
//! callback) and the UI thread that renders from GPU-visible slot storage.
//!
//! Ownership moves only through two atomic operations, so there is no ABA and no
//! lock on either side:
//!
//!   producer: acquire()  -> CAS a free slot to `owned`          (never blocks)
//!             publish(s) -> latest.swap(s); a returned unread slot is freed
//!   consumer: take()     -> latest.swap(none); the slot is now consumer-owned
//!             release(s) -> slot back to `free` (after the GPU finished it)
//!
//! A slot is therefore owned by exactly one party at a time: the producer while
//! writing, the `latest` mailbox while published, the consumer while displayed or
//! retiring. The consumer decides when GPU work that read a slot completed; this
//! module does not know about GPUs and is fully testable on the CPU.
const std = @import("std");

pub const max_slots = 8;
const none: u8 = 0xff;

pub const Meta = struct {
    count: u32 = 0,
    seq: u64 = 0,
    timestamp_ns: u64 = 0,
};

pub const Stats = struct {
    /// Frames published by the producer.
    published: u64 = 0,
    /// Frames the consumer took (= GPU uploads; each taken frame is drawn).
    consumed: u64 = 0,
    /// Published frames replaced before the consumer took them (consumer slower).
    overwritten: u64 = 0,
    /// acquire() found no free slot (every slot displayed/retiring/published).
    dropped: u64 = 0,
};

pub const SlotRing = struct {
    slot_count: u8,
    /// 0 = free, 1 = owned (by producer, mailbox or consumer).
    state: [max_slots]std.atomic.Value(u8) = @splat(.init(0)),
    meta: [max_slots]Meta = @splat(.{}),
    latest: std.atomic.Value(u8) = .init(none),

    published: std.atomic.Value(u64) = .init(0),
    consumed: std.atomic.Value(u64) = .init(0),
    overwritten: std.atomic.Value(u64) = .init(0),
    dropped: std.atomic.Value(u64) = .init(0),

    pub fn init(slot_count: u8) SlotRing {
        std.debug.assert(slot_count >= 2 and slot_count <= max_slots);
        return .{ .slot_count = slot_count };
    }

    /// Producer: claim a free slot for writing. Null when all slots are in use.
    pub fn acquire(self: *SlotRing) ?u8 {
        var i: u8 = 0;
        while (i < self.slot_count) : (i += 1) {
            if (self.state[i].cmpxchgStrong(0, 1, .acquire, .monotonic) == null) return i;
        }
        _ = self.dropped.fetchAdd(1, .monotonic);
        return null;
    }

    /// Producer: give back a claimed slot without publishing it.
    pub fn cancel(self: *SlotRing, slot: u8) void {
        self.state[slot].store(0, .release);
    }

    /// Producer: publish a written slot as the newest frame. The meta write
    /// happens-before the consumer's take() through the swap's acq_rel order.
    pub fn publish(self: *SlotRing, slot: u8, meta: Meta) void {
        self.meta[slot] = meta;
        const prev = self.latest.swap(slot, .acq_rel);
        _ = self.published.fetchAdd(1, .monotonic);
        if (prev != none) {
            // The consumer never saw it: the producer owns it again; free it.
            self.state[prev].store(0, .release);
            _ = self.overwritten.fetchAdd(1, .monotonic);
        }
    }

    /// Consumer: whether a newer frame is waiting (cheap poll, no ownership change).
    pub fn hasNew(self: *const SlotRing) bool {
        return self.latest.load(.acquire) != none;
    }

    /// Consumer: take ownership of the newest published slot.
    pub fn take(self: *SlotRing) ?u8 {
        const slot = self.latest.swap(none, .acq_rel);
        if (slot == none) return null;
        _ = self.consumed.fetchAdd(1, .monotonic);
        return slot;
    }

    pub fn metaOf(self: *const SlotRing, slot: u8) Meta {
        return self.meta[slot];
    }

    /// Consumer: the GPU no longer reads this slot; the producer may reuse it.
    pub fn release(self: *SlotRing, slot: u8) void {
        self.state[slot].store(0, .release);
    }

    pub fn stats(self: *const SlotRing) Stats {
        return .{
            .published = self.published.load(.monotonic),
            .consumed = self.consumed.load(.monotonic),
            .overwritten = self.overwritten.load(.monotonic),
            .dropped = self.dropped.load(.monotonic),
        };
    }
};

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

test "latest wins: an unread frame is recycled, the consumer gets the newest" {
    var r = SlotRing.init(3);
    const a = r.acquire().?;
    r.publish(a, .{ .seq = 1, .count = 10 });
    const b = r.acquire().?;
    try std.testing.expect(a != b);
    r.publish(b, .{ .seq = 2, .count = 20 });
    // a was overwritten and freed: acquirable again.
    const s = r.take().?;
    try std.testing.expectEqual(b, s);
    try std.testing.expectEqual(@as(u64, 2), r.metaOf(s).seq);
    try std.testing.expect(r.take() == null);
    const st = r.stats();
    try std.testing.expectEqual(@as(u64, 1), st.overwritten);
    try std.testing.expectEqual(@as(u64, 1), st.consumed);
}

test "a consumer-owned slot is never handed to the producer until released" {
    var r = SlotRing.init(2);
    const a = r.acquire().?;
    r.publish(a, .{ .seq = 1 });
    const shown = r.take().?; // displayed (GPU may read it)
    const b = r.acquire().?;
    try std.testing.expect(b != shown);
    // Both slots owned: the producer must drop, not steal the displayed one.
    try std.testing.expect(r.acquire() == null);
    try std.testing.expectEqual(@as(u64, 1), r.stats().dropped);
    r.publish(b, .{ .seq = 2 });
    try std.testing.expect(r.acquire() == null); // b in mailbox, a displayed
    r.release(shown);
    try std.testing.expectEqual(shown, r.acquire().?);
}

test "cancel returns the slot" {
    var r = SlotRing.init(2);
    const a = r.acquire().?;
    r.cancel(a);
    try std.testing.expectEqual(a, r.acquire().?);
}

test "threaded stress: producer never blocks, consumer sees monotonically newer frames, no slot shared" {
    const Ctx = struct {
        ring: SlotRing = SlotRing.init(4),
        /// Simulated slot storage: producer writes seq into every word, consumer
        /// verifies the whole slot is consistent (a torn read = shared ownership).
        storage: [max_slots][64]u64 = undefined,
        done: std.atomic.Value(bool) = .init(false),

        fn producer(c: *@This()) void {
            var seq: u64 = 1;
            while (seq <= 200_000) : (seq += 1) {
                const s = c.ring.acquire() orelse continue;
                for (&c.storage[s]) |*w| w.* = seq;
                c.ring.publish(s, .{ .seq = seq, .count = 64 });
            }
            c.done.store(true, .release);
        }
    };
    var c = Ctx{};
    const t = try std.Thread.spawn(.{}, Ctx.producer, .{&c});
    var last_seq: u64 = 0;
    var shown: ?u8 = null;
    var retiring: ?u8 = null;
    var frames: u64 = 0;
    while (true) {
        const finished = c.done.load(.acquire);
        if (c.ring.take()) |s| {
            const m = c.ring.metaOf(s);
            try std.testing.expect(m.seq > last_seq);
            last_seq = m.seq;
            for (c.storage[s]) |w| try std.testing.expectEqual(m.seq, w);
            // Retire with one frame of latency, like a GPU fence.
            if (retiring) |r| c.ring.release(r);
            retiring = shown;
            shown = s;
            frames += 1;
        } else if (finished) break;
    }
    t.join();
    try std.testing.expect(frames > 0);
    const st = c.ring.stats();
    try std.testing.expectEqual(st.published, st.consumed + st.overwritten);
}
