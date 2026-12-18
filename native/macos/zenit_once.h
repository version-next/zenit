/* One-time initialization for the macOS bridge without dispatch_once.
 *
 * dispatch_once's inline fast path in <dispatch/once.h> tells the compiler
 * `__builtin_assume(*predicate == ~0l)` after the slow path. Since macOS 27
 * libdispatch leaves a different completion value in the predicate, so the
 * assumption is false; Zig compiles this C with UBSan in Debug builds and
 * every first call aborts ("passing zero to clz()"), i.e. every Debug app
 * crashed at window creation. This helper has the same semantics (one call,
 * concurrent callers wait for it to finish) on a predicate it owns. */
#pragma once
#include <sched.h>
#include <stdatomic.h>

typedef _Atomic long zenit_once_t;

static inline void zenitOnce(zenit_once_t *state, void (^block)(void)) {
    if (atomic_load_explicit(state, memory_order_acquire) == 2) return;
    long expected = 0;
    if (atomic_compare_exchange_strong_explicit(state, &expected, 1, memory_order_acq_rel, memory_order_acquire)) {
        block();
        atomic_store_explicit(state, 2, memory_order_release);
        return;
    }
    while (atomic_load_explicit(state, memory_order_acquire) != 2) sched_yield();
}
