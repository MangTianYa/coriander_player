#include "ring.h"

#include <stdlib.h>
#include <string.h>

static size_t next_pow2(size_t v) {
  size_t p = 1;
  while (p < v) p <<= 1;
  return p;
}

/* Capacity is always a power-of-two number of whole frames.  The indices are
 * frame counters (not byte counters) so that non-power-of-two frame sizes
 * (e.g. 6 bytes for 24-bit stereo) still wrap correctly with a mask. */
int ring_init(ring_t *r, size_t capacity_bytes, size_t frame_bytes) {
  if (!r || frame_bytes == 0) return -1;
  memset(r, 0, sizeof(*r));
  size_t want_frames = capacity_bytes / frame_bytes;
  if (want_frames < 16) want_frames = 16;
  size_t cap_frames = next_pow2(want_frames);
  r->buf = (uint8_t *)calloc(1, cap_frames * frame_bytes);
  if (!r->buf) return -1;
  r->capacity = cap_frames * frame_bytes;
  r->frame_bytes = frame_bytes;
  atomic_init(&r->head, 0);
  atomic_init(&r->tail, 0);
  return 0;
}

void ring_free(ring_t *r) {
  if (!r) return;
  free(r->buf);
  r->buf = NULL;
  r->capacity = 0;
  r->frame_bytes = 0;
  atomic_store(&r->head, 0);
  atomic_store(&r->tail, 0);
}

void ring_reset(ring_t *r) {
  if (!r) return;
  atomic_store(&r->head, 0);
  atomic_store(&r->tail, 0);
}

size_t ring_frames_avail(ring_t *r) {
  if (!r || r->frame_bytes == 0) return 0;
  size_t cap = r->capacity / r->frame_bytes;
  size_t head = atomic_load_explicit(&r->head, memory_order_acquire);
  size_t tail = atomic_load_explicit(&r->tail, memory_order_acquire);
  size_t used = head - tail;
  if (used > cap) used = cap;
  return used;
}

size_t ring_frames_free(ring_t *r) {
  if (!r || r->frame_bytes == 0) return 0;
  size_t cap = r->capacity / r->frame_bytes;
  size_t head = atomic_load_explicit(&r->head, memory_order_relaxed);
  size_t tail = atomic_load_explicit(&r->tail, memory_order_acquire);
  size_t used = head - tail;
  if (used > cap) used = cap;
  return cap - used;
}

size_t ring_write(ring_t *r, const uint8_t *src, size_t frames) {
  if (!r || !src || frames == 0 || r->frame_bytes == 0) return 0;
  size_t cap = r->capacity / r->frame_bytes;
  size_t head = atomic_load_explicit(&r->head, memory_order_relaxed);
  size_t tail = atomic_load_explicit(&r->tail, memory_order_acquire);
  size_t used = head - tail;
  if (used > cap) return 0;
  size_t space = cap - used;
  if (frames > space) frames = space;
  if (frames == 0) return 0;
  size_t fb = r->frame_bytes;
  size_t mask = cap - 1;
  size_t off = head & mask;
  size_t first = cap - off;
  if (first > frames) first = frames;
  memcpy(r->buf + off * fb, src, first * fb);
  if (frames > first) {
    memcpy(r->buf, src + first * fb, (frames - first) * fb);
  }
  atomic_store_explicit(&r->head, head + frames, memory_order_release);
  return frames;
}

size_t ring_read(ring_t *r, uint8_t *dst, size_t frames) {
  if (!r || !dst || frames == 0 || r->frame_bytes == 0) return 0;
  size_t cap = r->capacity / r->frame_bytes;
  size_t tail = atomic_load_explicit(&r->tail, memory_order_relaxed);
  size_t head = atomic_load_explicit(&r->head, memory_order_acquire);
  size_t used = head - tail;
  if (used > cap) used = cap;
  if (used == 0) return 0;
  if (frames > used) frames = used;
  size_t fb = r->frame_bytes;
  size_t mask = cap - 1;
  size_t off = tail & mask;
  size_t first = cap - off;
  if (first > frames) first = frames;
  memcpy(dst, r->buf + off * fb, first * fb);
  if (frames > first) {
    memcpy(dst + first * fb, r->buf, (frames - first) * fb);
  }
  atomic_store_explicit(&r->tail, tail + frames, memory_order_release);
  return frames;
}

void ring_drop_all(ring_t *r) {
  if (!r) return;
  size_t head = atomic_load_explicit(&r->head, memory_order_acquire);
  atomic_store_explicit(&r->tail, head, memory_order_release);
}
