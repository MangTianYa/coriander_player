/*
 * usbfs isochronous engine.
 *
 * A single I/O thread is the only caller of USBDEVFS_REAPURB (the kernel
 * returns whichever URB of the fd completed first, so OUT and feedback URBs
 * must be reaped by one thread).  All URB memory is pre-allocated; the hot
 * path performs no dynamic allocation.
 */
#include "usb_internal.h"

#include <errno.h>
#include <linux/usbdevice_fs.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <time.h>

/* ------------------------------------------------------------------ */
/* CRC32 (IEEE 802.3) for bit-perfect self test                        */
/* ------------------------------------------------------------------ */

static uint32_t crc_table[256];
static pthread_once_t crc_once = PTHREAD_ONCE_INIT;

static void crc_init_table(void) {
  for (uint32_t i = 0; i < 256; i++) {
    uint32_t c = i;
    for (int k = 0; k < 8; k++) {
      c = (c & 1u) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
    }
    crc_table[i] = c;
  }
}

uint32_t usb_crc32_update(uint32_t crc, const uint8_t *data, size_t len) {
  pthread_once(&crc_once, crc_init_table);
  crc = ~crc;
  for (size_t i = 0; i < len; i++) {
    crc = crc_table[(crc ^ data[i]) & 0xFFu] ^ (crc >> 8);
  }
  return ~crc;
}

/* ------------------------------------------------------------------ */
/* URB allocation                                                      */
/* ------------------------------------------------------------------ */

int iso_alloc(usb_ctx_t *c) {
  /* Target ~4 ms per OUT URB on High-Speed (32 microframes @ 8 kHz, 16 @ 4 kHz,
   * 8 @ 2 kHz) and 8 ms @ 1 kHz Full-Speed, preserving 64 ms of bus runway.
   * Benchmarked on Qualcomm xHCI (Nothing Phone 4a + Fosi DS1 V2): 32x16
   * outperforms both 8x64 (1 ms) and 64x8 (8 ms) in both screen-off CPU
   * (11.8% vs 18.25% / 14.12%) and minimum buffer watermark (70 ms vs 60 ms). */
  int npackets;
  int out_urbs;
  if (c->uframes_per_sec >= 8000) {
    npackets = 32;
    out_urbs = 16;
  } else if (c->uframes_per_sec >= 4000) {
    npackets = 16;
    out_urbs = 16;
  } else if (c->uframes_per_sec >= 2000) {
    npackets = 8;
    out_urbs = 16;
  } else {
    npackets = 8;
    out_urbs = 8;
  }
  /* Keep each URB buffer <= 32 KiB for broad Android xHCI / usbfs safety. */
  if (c->max_frame_bytes > 0) {
    while (npackets > 8 &&
           (size_t)c->max_frame_bytes * (size_t)npackets > 32768u) {
      npackets /= 2;
      if (out_urbs * 2 <= USB_OUT_URB_COUNT) out_urbs *= 2;
    }
  }
  if (out_urbs > USB_OUT_URB_COUNT) out_urbs = USB_OUT_URB_COUNT;
  c->out_urb_count = out_urbs;
  c->packets_per_urb = npackets;

  int total = out_urbs + (c->has_feedback ? USB_FB_URB_COUNT : 0);
  c->urb_count = 0;
  size_t max_bytes = (size_t)c->max_frame_bytes * (size_t)npackets;
  if (max_bytes == 0) max_bytes = 4096;

  for (int i = 0; i < total; i++) {
    usb_urb_t *u = &c->urbs[i];
    memset(u, 0, sizeof(*u));
    u->index = i;
    u->is_feedback = (i >= out_urbs);
    int pkt_count = u->is_feedback ? 1 : npackets;
    size_t urb_size = sizeof(struct usbdevfs_urb) +
                      (size_t)pkt_count * sizeof(struct usbdevfs_iso_packet_desc);
    struct usbdevfs_urb *urb = (struct usbdevfs_urb *)calloc(1, urb_size);
    if (!urb) {
      iso_free(c);
      return USB_ERR_NO_MEMORY;
    }
    size_t buf_size = u->is_feedback ? 16 : max_bytes;
    void *data = NULL;
    if (posix_memalign(&data, 4096, buf_size) != 0) {
      free(urb);
      iso_free(c);
      return USB_ERR_NO_MEMORY;
    }
    memset(data, 0, buf_size);

    urb->type = USBDEVFS_URB_TYPE_ISO;
    urb->endpoint = u->is_feedback ? c->alt.ep_feedback : c->alt.ep_out;
    urb->flags = USBDEVFS_URB_ISO_ASAP;
    urb->buffer = data;
    urb->buffer_length = (int)buf_size;
    urb->number_of_packets = pkt_count;
    urb->usercontext = (void *)(intptr_t)i;
    if (u->is_feedback) {
      u->feedback_len = c->speed_hs ? 4 : 3;
      urb->iso_frame_desc[0].length = (uint32_t)u->feedback_len;
    }
    u->urb = urb;
    u->data = (uint8_t *)data;
    c->urb_count++;
  }
  return USB_OK;
}

void iso_free(usb_ctx_t *c) {
  int total = USB_OUT_URB_COUNT + USB_FB_URB_COUNT;
  for (int i = 0; i < total; i++) {
    usb_urb_t *u = &c->urbs[i];
    free(u->data);
    u->data = NULL;
    free(u->urb);
    u->urb = NULL;
    u->submitted = 0;
  }
  c->urb_count = 0;
}

static int submit_urb(usb_ctx_t *c, usb_urb_t *u) {
  struct usbdevfs_urb *urb = u->urb;
  urb->status = 0;
  urb->actual_length = 0;
  urb->error_count = 0;
  urb->start_frame = 0;
  int r = ioctl(c->fd, USBDEVFS_SUBMITURB, urb);
  if (r < 0) return -errno;
  u->submitted = 1;
  return 0;
}

void iso_discard_all(usb_ctx_t *c) {
  if (!c->opened || c->fd < 0) return;
  for (int i = 0; i < c->urb_count; i++) {
    usb_urb_t *u = &c->urbs[i];
    if (!u->urb || !u->submitted) continue;
    /* The kernel completes discarded URBs asynchronously; keep
     * u->submitted set so iso_stop_thread() can reap them before the
     * URB memory is freed. */
    ioctl(c->fd, USBDEVFS_DISCARDURB, u->urb);
  }
}

/* ------------------------------------------------------------------ */
/* URB filling                                                         */
/* ------------------------------------------------------------------ */

/* Apply a per-frame linear gain ramp to packed PCM (subslot 2/3/4 bytes).
 * Used for pause/resume fade so cutting to silence doesn't click.  At
 * gain == target == 1.0 this is a no-op (bit-perfect). */
static void fade_pcm(uint8_t *buf, size_t frames, int chans, int subslot,
                     double *gain, double target, double step) {
  if (*gain == target) {
    if (target == 1.0) return;
    memset(buf, 0, frames * (size_t)chans * (size_t)subslot);
    return;
  }
  for (size_t i = 0; i < frames; i++) {
    double g = *gain;
    if (g < target) {
      g += step;
      if (g > target) g = target;
    } else {
      g -= step;
      if (g < target) g = target;
    }
    *gain = g;
    for (int ch = 0; ch < chans; ch++) {
      uint8_t *p = buf + (i * (size_t)chans + (size_t)ch) * (size_t)subslot;
      if (subslot == 2) {
        int16_t v;
        memcpy(&v, p, 2);
        int32_t o = (int32_t)lrint((double)v * g);
        if (o > 32767) o = 32767;
        if (o < -32768) o = -32768;
        v = (int16_t)o;
        memcpy(p, &v, 2);
      } else if (subslot == 3) {
        int32_t v = (int32_t)((uint32_t)p[0] | ((uint32_t)p[1] << 8) |
                              ((uint32_t)p[2] << 16));
        v = (v << 8) >> 8; /* sign-extend 24-bit */
        int32_t o = (int32_t)llrint((double)v * g);
        if (o > 8388607) o = 8388607;
        if (o < -8388608) o = -8388608;
        p[0] = (uint8_t)(o & 0xFF);
        p[1] = (uint8_t)((o >> 8) & 0xFF);
        p[2] = (uint8_t)((o >> 16) & 0xFF);
      } else if (subslot == 4) {
        int32_t v;
        memcpy(&v, p, 4);
        int64_t o64 = llrint((double)v * g);
        if (o64 > 2147483647LL) o64 = 2147483647LL;
        if (o64 < -2147483648LL) o64 = -2147483648LL;
        int32_t o = (int32_t)o64;
        memcpy(p, &o, 4);
      }
    }
  }
}

static void fill_dsd_silence(usb_ctx_t *c, uint8_t *dst, size_t frames) {
  int och = c->out_chans;
  int sub = c->subslot;
  int mode = c->dsd_wire_mode;
  for (size_t i = 0; i < frames; i++) {
    uint8_t marker = 0x69u;
    if (mode == USB_DSD_WIRE_DOP) {
      marker = c->io_dop_marker;
      c->io_dop_marker = (c->io_dop_marker == 0x05u) ? 0xFAu : 0x05u;
    } else if (mode == USB_DSD_WIRE_DCS) {
      marker = 0xAAu;
    }
    for (int ch = 0; ch < och; ch++) {
      uint8_t *p = dst + (i * (size_t)och + (size_t)ch) * (size_t)sub;
      if (mode == USB_DSD_WIRE_NATIVE) {
        memset(p, 0x69, (size_t)sub);
      } else if (sub == 3) {
        p[0] = 0x69u;
        p[1] = 0x69u;
        p[2] = marker;
      } else if (sub == 4) {
        p[0] = 0x00u;
        p[1] = 0x69u;
        p[2] = 0x69u;
        p[3] = marker;
      } else {
        memset(p, 0x69, (size_t)sub);
      }
    }
  }
}

static void fill_out_urb(usb_ctx_t *c, usb_urb_t *u, int paused) {
  struct usbdevfs_urb *urb = u->urb;
  double f = c->feedback_valid ? c->feedback_value : c->frames_per_uframe;
  int64_t fb = c->frame_bytes;
  int maxn = c->max_frames_per_uframe;
  if (maxn < 1) maxn = 1;
  int running = !paused && atomic_load(&c->started);
  int is_dsd = (c->dsd_wire_mode != USB_DSD_WIRE_NONE);
  double fade_target = running ? 1.0 : 0.0;
  double fade_step = 1.0 / (USB_FADE_MS / 1000.0 * (double)c->rate);

  if (atomic_exchange(&c->flush, 0)) {
    ring_drop_all(&c->ring);
    c->bres_acc = 0;
  }

  size_t off = 0;
  int npackets = c->packets_per_urb > 0 ? c->packets_per_urb : USB_URBS_PER_URB;
  for (int i = 0; i < npackets; i++) {
    int n = (int)(f + c->bres_acc);
    c->bres_acc += f - (double)n;
    if (c->bres_acc < 0.0) c->bres_acc = 0.0;
    if (n < 1) n = 1;
    if (n > maxn) n = maxn;
    uint32_t bytes = (uint32_t)((int64_t)n * fb);
    /* usbfs packs isochronous packet payloads back-to-back in the URB
     * buffer (each packet starts at the sum of the previous lengths);
     * using a fixed max-packet stride would feed the DAC mostly padding
     * bytes, which sounds like static. */
    uint8_t *dst = u->data + off;
    off += bytes;
    struct usbdevfs_iso_packet_desc *d = &urb->iso_frame_desc[i];
    d->length = bytes;
    d->actual_length = 0;
    d->status = 0;

    if (is_dsd) {
      if (!running) {
        fill_dsd_silence(c, dst, (size_t)n);
        continue;
      }
      size_t got = ring_read(&c->ring, dst, (size_t)n);
      if (got > 0) {
        atomic_fetch_add(&c->frames_consumed, got);
        /* Keep DoP alternating marker phase continuous if an underrun follows. */
        if (c->dsd_wire_mode == USB_DSD_WIRE_DOP &&
            (c->subslot == 3 || c->subslot == 4)) {
          size_t last_frame_off = (got - 1) * (size_t)fb;
          uint8_t last_marker = dst[last_frame_off + (size_t)(c->subslot - 1)];
          c->io_dop_marker = (last_marker == 0x05u) ? 0xFAu : 0x05u;
        }
        if (atomic_load(&c->crc_enabled)) {
          c->crc = usb_crc32_update(c->crc, dst, got * (size_t)fb);
          c->crc_bytes += got * (size_t)fb;
        }
      }
      if (got < (size_t)n) {
        fill_dsd_silence(c, dst + got * (size_t)fb, (size_t)n - got);
        atomic_fetch_add(&c->underruns, 1);
      }
      continue;
    }

    if (!running && c->out_gain <= 0.0) {
      memset(dst, 0, bytes);
      continue;
    }
    size_t got = ring_read(&c->ring, dst, (size_t)n);
    if (got < (size_t)n) {
      memset(dst + got * (size_t)fb, 0, ((size_t)n - got) * (size_t)fb);
      /* 暂停淡出期间 ring 仍有余量，不算欠载；只在播放/淡入时统计 */
      if (running) atomic_fetch_add(&c->underruns, 1);
    }
    if (got > 0) {
      atomic_fetch_add(&c->frames_consumed, got);
      fade_pcm(dst, got, c->out_chans, c->subslot, &c->out_gain,
               fade_target, fade_step);
      if (atomic_load(&c->crc_enabled)) {
        c->crc = usb_crc32_update(c->crc, dst, got * (size_t)fb);
        c->crc_bytes += got * (size_t)fb;
      }
    }
  }
}

static void parse_feedback(usb_ctx_t *c, usb_urb_t *u) {
  const uint8_t *d = u->data;
  double v = 0.0;
  if (u->feedback_len == 4) {
    uint32_t raw = (uint32_t)d[0] | ((uint32_t)d[1] << 8) |
                   ((uint32_t)d[2] << 16) | ((uint32_t)d[3] << 24);
    v = (double)raw / 65536.0;
  } else if (u->feedback_len == 3) {
    uint32_t raw = (uint32_t)d[0] | ((uint32_t)d[1] << 8) |
                   ((uint32_t)d[2] << 16);
    v = (double)raw / 16384.0;
  }
  double target = c->frames_per_uframe;
  if (v <= 0.0 || v < target * 0.5 || v > target * 2.0) {
    c->feedback_bad_count++;
    if (c->feedback_bad_count >= 20) c->feedback_valid = 0;
    return;
  }
  c->feedback_bad_count = 0;
  if (!c->feedback_valid) {
    c->feedback_value = v;
    c->feedback_valid = 1;
  } else {
    c->feedback_value = c->feedback_value * 0.875 + v * 0.125;
  }
}

int iso_submit_all(usb_ctx_t *c) {
  for (int i = 0; i < c->urb_count; i++) {
    usb_urb_t *u = &c->urbs[i];
    if (u->is_feedback) {
      if (!c->has_feedback || c->alt.ep_feedback == 0) continue;
      u->urb->iso_frame_desc[0].length = (uint32_t)u->feedback_len;
      u->urb->iso_frame_desc[0].actual_length = 0;
      u->urb->iso_frame_desc[0].status = 0;
    } else {
      fill_out_urb(c, u, 0);
    }
    int r = submit_urb(c, u);
    if (r != 0) {
      return r;
    }
  }
  return 0;
}

/* ------------------------------------------------------------------ */
/* I/O thread                                                          */
/* ------------------------------------------------------------------ */

static usb_urb_t *find_urb(usb_ctx_t *c, struct usbdevfs_urb *urb) {
  if (!urb) return NULL;
  int idx = (int)(intptr_t)urb->usercontext;
  if (idx < 0 || idx >= c->urb_count) return NULL;
  if (c->urbs[idx].urb != urb) return NULL;
  return &c->urbs[idx];
}

static void *io_thread_main(void *arg) {
  usb_ctx_t *c = (usb_ctx_t *)arg;
  /* Keep the isochronous queue fed even while other apps are starting. */
  setpriority(PRIO_PROCESS, 0, -19);
  while (atomic_load(&c->running) && !atomic_load(&c->started)) {
    usb_sleep_ms(1);
  }
  if (!atomic_load(&c->running)) {
    atomic_store(&c->io_running, 0);
    return NULL;
  }
  if (iso_submit_all(c) != 0) {
    if (atomic_load(&c->running)) usb_set_error(c, USB_ERR_URB_SUBMIT);
    iso_discard_all(c);
    atomic_store(&c->io_running, 0);
    return NULL;
  }

  while (atomic_load(&c->running)) {
    struct usbdevfs_urb *urb = NULL;
    int r = ioctl(c->fd, USBDEVFS_REAPURB, &urb);
    if (r < 0) {
      int e = errno;
      if (e == EINTR) continue;
      if (!atomic_load(&c->running)) break;
      if (e == ENOENT) continue;
      usb_set_error(c, USB_ERR_DISCONNECTED);
      break;
    }
    usb_urb_t *u = find_urb(c, urb);
    if (!u) continue;
    u->submitted = 0;

    int status = urb->status;
    if (status == -ENODEV || status == -ESHUTDOWN) {
      usb_set_error(c, USB_ERR_DISCONNECTED);
      break;
    }
    if (!atomic_load(&c->running)) break;

    if (u->is_feedback) {
      if (status == 0 && urb->actual_length >= u->feedback_len) {
        parse_feedback(c, u);
      } else {
        c->feedback_bad_count++;
        if (c->feedback_bad_count >= 20) c->feedback_valid = 0;
      }
      if (submit_urb(c, u) != 0 && atomic_load(&c->running)) {
        usb_set_error(c, USB_ERR_DISCONNECTED);
        break;
      }
    } else {
      int paused = atomic_load(&c->paused) || !atomic_load(&c->started);
      fill_out_urb(c, u, paused);
      if (submit_urb(c, u) != 0 && atomic_load(&c->running)) {
        usb_set_error(c, USB_ERR_DISCONNECTED);
        break;
      }
    }
  }

  iso_discard_all(c);
  atomic_store(&c->io_running, 0);
  return NULL;
}

int iso_start_thread(usb_ctx_t *c) {
  if (c->io_thread_started) return 0;
  atomic_store(&c->io_running, 1);
  int r = pthread_create(&c->io_thread, NULL, io_thread_main, c);
  if (r != 0) {
    atomic_store(&c->io_running, 0);
    return -r;
  }
  c->io_thread_started = 1;
  return 0;
}

void iso_stop_thread(usb_ctx_t *c) {
  if (!c->io_thread_started) return;
  iso_discard_all(c);
  pthread_join(c->io_thread, NULL);
  c->io_thread_started = 0;
  atomic_store(&c->io_running, 0);

  /* Drain the completions of discarded URBs.  The fd is borrowed from
   * Kotlin's UsbDeviceConnection and stays open, so usbfs still owns the
   * URB memory until each cancelled URB has been reaped.  Freeing it while
   * a completion is pending would corrupt memory and can leave stale
   * completions for the next usb_open() on the same fd. */
  if (c->fd < 0) return;
  int pending = 0;
  for (int i = 0; i < c->urb_count; i++) {
    if (c->urbs[i].submitted) pending++;
  }
  int64_t deadline = usb_now_ms() + 500;
  while (pending > 0 && usb_now_ms() < deadline) {
    struct usbdevfs_urb *urb = NULL;
    int r = ioctl(c->fd, USBDEVFS_REAPURB, &urb);
    if (r < 0) {
      if (errno == EINTR) continue;
      break;
    }
    usb_urb_t *u = find_urb(c, urb);
    if (u && u->submitted) {
      u->submitted = 0;
      pending--;
    }
  }
}
