#pragma once
#include "MicAudio.h"
#include <stdatomic.h>
#include <stdbool.h>
#include <string.h>
#include <math.h>

// One serialized producer, one real-time render thread. A large USB callback
// may be split across several PCM property writes with one ingress timestamp.
enum {
    Capacity = 65536,
    Mask = Capacity - 1,
    MaxRender = 16384,
    Prime = VM_RATE * 120 / 1000,
    MaxLag = VM_RATE * 240 / 1000,
    Reserve = VM_RATE * 10 / 1000
};
_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2 && ATOMIC_INT_LOCK_FREE == 2, "lock-free IO required");
_Static_assert((Capacity & Mask) == 0, "mask requires a power of two");
_Static_assert(MaxRender + 2 * VM_MAX_CAPTURE + Reserve <= Capacity, "burst headroom");

typedef struct {
    float pcm[Capacity];
    _Atomic uint64_t head, tail, discardBefore;
    _Atomic unsigned epoch, burst;
    // Producer only, total already published with this timestamp.
    uint64_t stamp;
    unsigned ingress;
    // Everything below belongs to the input IO thread.
    unsigned observedEpoch, waited;
    bool primed;
    double phase, error;
} VMQueue;

static inline void flush(VMQueue *q) {
    q->ingress = 0;
    atomic_store(&q->discardBefore, atomic_load(&q->head));
    atomic_store_explicit(&q->burst, 0, memory_order_relaxed);
    atomic_fetch_add(&q->epoch, 1);
}

static inline void push(VMQueue *q, const uint8_t *bytes, size_t count, uint64_t stamp, uint64_t maxGap) {
    // A partial prime can survive a pause shorter than the writer lease.
    // Compare monotonic ingress times, never callback count or IPC latency.
    if (q->ingress && stamp > q->stamp && stamp - q->stamp > maxGap) flush(q);
    uint64_t head = atomic_load_explicit(&q->head, memory_order_relaxed);
    uint64_t tail = atomic_load_explicit(&q->tail, memory_order_acquire);
    if (count > Capacity - (head - tail)) {
        flush(q);
        return;
    }
    for (size_t i = 0; i < count; ++i) {
        float value;
        memcpy(&value, bytes + i * sizeof(float), sizeof(float));
        if (!isfinite(value)) value = 0;
        q->pcm[(head + i) & Mask] = value < -1 ? -1 : (value > 1 ? 1 : value);
    }
    // Do not truncate a large burst just because a smaller one followed.
    // Decay the recent peak by one sample per 256 published samples.
    unsigned ingress = (q->stamp == stamp ? q->ingress : 0) + (unsigned)count;
    q->stamp = stamp;
    q->ingress = ingress > VM_MAX_CAPTURE ? VM_MAX_CAPTURE : ingress;
    unsigned peak = atomic_load_explicit(&q->burst, memory_order_relaxed);
    unsigned decay = (unsigned)((head + count) / 256 - head / 256);
    peak = peak > decay ? peak - decay : 0;
    atomic_store_explicit(&q->burst, q->ingress > peak ? q->ingress : peak, memory_order_relaxed);
    atomic_store_explicit(&q->head, head + count, memory_order_release);
}

static inline void pull(VMQueue *q, float *out, uint32_t n) {
    unsigned epoch = atomic_load_explicit(&q->epoch, memory_order_acquire);
    uint64_t pos = atomic_load_explicit(&q->tail, memory_order_relaxed);
    if (epoch != q->observedEpoch) {
        q->observedEpoch = epoch;
        q->primed = false;
        q->waited = 0;
        // A newer flush can race with a prior in-flight render. Never move
        // tail backwards into storage already released to the producer.
        uint64_t boundary = atomic_load(&q->discardBefore);
        if (pos < boundary) pos = boundary;
    }
    uint64_t end = atomic_load_explicit(&q->head, memory_order_acquire);
    uint64_t available = end - pos;
    unsigned burst = atomic_load_explicit(&q->burst, memory_order_relaxed);
    // Target the fill AFTER this render. A fixed midpoint of 1920 samples
    // implies a negative reserve for 4096-frame pulls. Leave one ingress
    // burst plus scheduling margin even if producer and reader phase-lock.
    double target = fmax(Prime - n * .5, burst + Reserve);
    unsigned limit = burst * 2 + Reserve;
    if (limit < MaxLag) limit = MaxLag;
    if (available > limit + n) {
        pos = end - (unsigned)target - n;
        available = end - pos;
        q->primed = false;
        q->waited = 0;
    }
    // A single large burst can arrive before the very first short IO cycle.
    // Count rendered sample time, not callbacks, when accumulating headroom.
    uint32_t i = 0;
    if (!q->primed && available >= Prime) {
        // Before the first read, either queued samples or time spent
        // waiting since the first burst must cover one render plus jitter.
        uint64_t lead = available > burst ? available - burst : 0;
        if (lead < q->waited) lead = q->waited;
        uint32_t wait = lead < n + Reserve ? n + Reserve - (uint32_t)lead : 0;
        i = wait < n ? wait : n;
        if (i < n && available >= n - i + Reserve) {
            q->primed = true;
            q->waited = 0;
            q->phase = 0;
            q->error = 0;
            if (i) memset(out, 0, i * sizeof(float));
        } else {
            if (q->waited < MaxRender + Reserve) q->waited += n;
            i = 0;
        }
    }
    if (q->primed) {
        // First-order low-pass, time constant 0.5 s regardless of block size.
        // Correct fill over 5 s and bound the rate change to +/- 2000 ppm.
        q->error += ((double)available - (n - i) - target - q->error) * (n / (VM_RATE * .5 + n));
        double step = 1.0 + fmax(-.002, fmin(.002, q->error / (VM_RATE * 5.0)));
        while (i < n && pos + 1 < end) {
            const float a = q->pcm[pos & Mask], b = q->pcm[(pos + 1) & Mask];
            out[i++] = a + (b - a) * (float)q->phase;
            q->phase += step;
            unsigned skip = (unsigned)q->phase;
            q->phase -= skip;
            pos += skip;
        }
        if (i < n) {
            // Never interpolate a stranded last sample with a later burst.
            pos = end;
            q->primed = false;
        }
    }
    if (i < n) memset(out + i, 0, (n - i) * sizeof(float));
    // A source switch can occur between sampling epoch and sampling head.
    // Suppress a mixed render and let the next pull start at the new boundary.
    if (epoch != atomic_load_explicit(&q->epoch, memory_order_acquire)) {
        memset(out, 0, n * sizeof(float));
        return;
    }
    atomic_store_explicit(&q->tail, pos, memory_order_release);
}
