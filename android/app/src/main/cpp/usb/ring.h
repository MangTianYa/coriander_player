/*
 * Single-producer / single-consumer lock-free byte ring for whole PCM frames.
 * Writer owns head, reader owns tail; ring_clear() is writer-only and drops
 * all buffered data by moving head back to tail.
 */
#ifndef CORIANDER_RING_H
#define CORIANDER_RING_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  uint8_t *buf;
  size_t capacity;    /* power-of-two frames * frame_bytes */
  size_t frame_bytes;
  _Atomic size_t head; /* monotonic frame counter written by producer */
  _Atomic size_t tail; /* monotonic frame counter written by consumer */
} ring_t;

int ring_init(ring_t *r, size_t capacity_bytes, size_t frame_bytes);
void ring_free(ring_t *r);
void ring_reset(ring_t *r);

size_t ring_frames_avail(ring_t *r);
size_t ring_frames_free(ring_t *r);
size_t ring_write(ring_t *r, const uint8_t *src, size_t frames);
size_t ring_read(ring_t *r, uint8_t *dst, size_t frames);
/* Consumer-only: discard all buffered frames (advance tail to head). */
void ring_drop_all(ring_t *r);

#ifdef __cplusplus
}
#endif

#endif /* CORIANDER_RING_H */
