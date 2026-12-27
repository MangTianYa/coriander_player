/*
 * USB exclusive (bit-perfect) output engine.
 *
 * Ownership:
 *  - fd is borrowed from Kotlin's UsbDeviceConnection; never closed here.
 *  - BASS decoding channel is owned by Dart; BASS_ChannelGetData /
 *    BASS_ChannelSetPosition are only ever called from the producer thread.
 *  - usb_set_channel / usb_seek block until the producer thread acknowledges,
 *    so Dart may free the old BASS channel after usb_set_channel(0) returns.
 */
#include "usb_internal.h"

#include <dlfcn.h>
#include <errno.h>
#include <linux/usbdevice_fs.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <time.h>

#ifdef __ANDROID__
#include <android/log.h>
#include <jni.h>
#define USB_LOG_TAG "CorianderUsb"
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, USB_LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, USB_LOG_TAG, __VA_ARGS__)
#else
#define LOGW(...) ((void)0)
#define LOGE(...) ((void)0)
#endif

static pthread_mutex_t g_lifecycle_lock = PTHREAD_MUTEX_INITIALIZER;

usb_ctx_t g_usb = {
    .fd = -1,
    .cmd_lock = PTHREAD_MUTEX_INITIALIZER,
    .cmd_call_lock = PTHREAD_MUTEX_INITIALIZER,
    .prod_cond = PTHREAD_COND_INITIALIZER,
    .ack_cond = PTHREAD_COND_INITIALIZER,
    .gain_ppm = 1000000,
    .fallback_gain_ppm = 1000000,
    .init_hw_vol_milli = -1,
    .prefer_digital_vol = 1,
    .cur_gain = 1.0,
    .out_gain = 0.0,
    .cfg_dsd_wire_mode = USB_DSD_WIRE_NONE,
    .cfg_dsd_silence_ms = 80,
    .prod_dop_marker = 0x05u,
    .io_dop_marker = 0x05u,
};

void usb_set_gain(double gain) {
  if (!(gain >= 0.0)) gain = 0.0;
  if (gain > 1.0) gain = 1.0;
  atomic_store(&g_usb.gain_ppm, (int)llrint(gain * 1000000.0));
}

void usb_set_open_volume_hint(int prefer_digital, double digital_gain,
                              double app_volume) {
  if (!(digital_gain >= 0.0)) digital_gain = 0.0;
  if (digital_gain > 1.0) digital_gain = 1.0;
  if (!(app_volume >= 0.0)) app_volume = 0.0;
  if (app_volume > 1.0) app_volume = 1.0;
  atomic_store(&g_usb.prefer_digital_vol, prefer_digital ? 1 : 0);
  atomic_store(&g_usb.fallback_gain_ppm, (int)llrint(digital_gain * 1000000.0));
  atomic_store(&g_usb.init_hw_vol_milli, (int)llrint(app_volume * 1000.0));
}

void usb_set_dsd_config(int wire_mode, int silence_ms) {
  if (wire_mode < USB_DSD_WIRE_NONE || wire_mode > USB_DSD_WIRE_NATIVE) {
    wire_mode = USB_DSD_WIRE_NONE;
  }
  if (silence_ms < 0) silence_ms = 0;
  if (silence_ms > 2000) silence_ms = 2000;
  atomic_store(&g_usb.cfg_dsd_wire_mode, wire_mode);
  atomic_store(&g_usb.cfg_dsd_silence_ms, silence_ms);
}

int usb_get_dsd_wire_mode(void) {
  if (pthread_mutex_trylock(&g_lifecycle_lock) != 0) return USB_DSD_WIRE_NONE;
  int m = g_usb.opened ? g_usb.dsd_wire_mode : USB_DSD_WIRE_NONE;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return m;
}

int64_t usb_now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + (int64_t)ts.tv_nsec / 1000000;
}

void usb_sleep_ms(int ms) {
  struct timespec ts;
  ts.tv_sec = ms / 1000;
  ts.tv_nsec = (long)(ms % 1000) * 1000000L;
  nanosleep(&ts, NULL);
}

void usb_set_error(usb_ctx_t *c, int code) {
  if (code == 0) code = USB_ERR_DISCONNECTED;
  atomic_store(&c->error_code, code);
  atomic_store(&c->state, USB_STATE_ERROR);
  atomic_store(&c->running, 0);
  pthread_mutex_lock(&c->cmd_lock);
  pthread_cond_broadcast(&c->prod_cond);
  pthread_cond_broadcast(&c->ack_cond);
  pthread_mutex_unlock(&c->cmd_lock);
}

int usb_bass_resolve(usb_ctx_t *c) {
  if (c->bass_get_data && c->bass_set_position && c->bass_seconds2bytes) {
    return 0;
  }
  void *h = dlopen("libbass.so", RTLD_NOW | RTLD_NOLOAD);
  if (!h) h = dlopen("libbass.so", RTLD_NOW);
  if (!h) {
    LOGE("dlopen libbass.so failed: %s", dlerror());
    return -1;
  }
  c->bass_handle = h;
  c->bass_get_data = (uint32_t (*)(uint32_t, void *, uint32_t))dlsym(
      h, "BASS_ChannelGetData");
  c->bass_set_position =
      (int (*)(uint32_t, uint64_t, uint32_t))dlsym(h, "BASS_ChannelSetPosition");
  c->bass_seconds2bytes =
      (uint64_t (*)(uint32_t, double))dlsym(h, "BASS_ChannelSeconds2Bytes");
  c->bass_is_active = (int (*)(uint32_t))dlsym(h, "BASS_ChannelIsActive");
  if (!c->bass_get_data || !c->bass_set_position || !c->bass_seconds2bytes) {
    LOGE("dlsym BASS functions failed");
    return -1;
  }
  return 0;
}

/* ------------------------------------------------------------------ */
/* Producer thread                                                     */
/* ------------------------------------------------------------------ */

static inline void write_sample(uint8_t *dst, float f, int sub, int bit_res) {
  if (f > 1.0f) f = 1.0f;
  else if (f < -1.0f) f = -1.0f;
  if (sub == 2) {
    int64_t v = llrint((double)f * 32768.0);
    if (v > 32767LL) v = 32767LL;
    if (v < -32768LL) v = -32768LL;
    uint16_t s = (uint16_t)(int16_t)v;
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
  } else if (sub == 3) {
    int64_t v = llrint((double)f * 8388608.0);
    if (v > 8388607LL) v = 8388607LL;
    if (v < -8388608LL) v = -8388608LL;
    uint32_t s = (uint32_t)(int32_t)v;
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
    dst[2] = (uint8_t)((s >> 16) & 0xFFu);
  } else {
    uint32_t s;
    if (bit_res > 0 && bit_res <= 24) {
      /* 24-in-32: MSB-aligned with zero low byte per UAC2 Type I spec. */
      int64_t v = llrint((double)f * 8388608.0);
      if (v > 8388607LL) v = 8388607LL;
      if (v < -8388608LL) v = -8388608LL;
      s = ((uint32_t)(int32_t)v) << 8;
    } else {
      int64_t v = llrint((double)f * 2147483648.0);
      if (v > 2147483647LL) v = 2147483647LL;
      if (v < -2147483648LL) v = -2147483648LL;
      s = (uint32_t)(int32_t)v;
    }
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
    dst[2] = (uint8_t)((s >> 16) & 0xFFu);
    dst[3] = (uint8_t)((s >> 24) & 0xFFu);
  }
}

static size_t convert_frames(usb_ctx_t *c, size_t src_frames) {
  const float *in = (const float *)c->float_buf;
  uint8_t *out = c->pcm_buf;
  int sch = c->src_chans;
  int och = c->out_chans;
  int sub = c->subslot;
  int bit_res = c->alt.bit_resolution;
  size_t frames = src_frames;
  if (frames > c->pcm_buf_frames) frames = c->pcm_buf_frames;
  if (frames == 0) return 0;

  /* Digital volume: ramp linearly from the previous gain to the target over
   * this chunk (~10 ms) so rapid volume-key / slider changes don't click or
   * produce zipper noise.  At unity gain the multiply is skipped (bit-perfect). */
  double target = (double)atomic_load(&c->gain_ppm) / 1000000.0;
  double g = c->cur_gain;
  double step = (target - g) / (double)frames;
  const int unity = (target == 1.0 && g == 1.0);
  for (size_t i = 0; i < frames; i++) {
    if (!unity) g += step;
    float gain = unity ? 1.0f : (float)g;
    if (sch == 1 && och == 2) {
      float f = in[i] * gain;
      write_sample(out, f, sub, bit_res);
      out += sub;
      write_sample(out, f, sub, bit_res);
      out += sub;
    } else {
      for (int ch = 0; ch < och; ch++) {
        float f = ((ch < sch) ? in[i * (size_t)sch + (size_t)ch] : 0.0f) * gain;
        write_sample(out, f, sub, bit_res);
        out += sub;
      }
    }
  }
  c->cur_gain = target;
  return frames;
}

/* Pack raw interleaved DSD bytes from BASS_DSD_RAW (1 byte = 8 DSD bits per
 * channel, MSB first: L0, R0, L1, R1, ...) into USB wire frames:
 * - DoP (0x05/0xFA) / dCS (0xAA): 2 raw bytes per channel per 24/32-bit frame
 * - Native DSD (UAC2 RAW_DATA U32_BE): 4 raw bytes per channel per 32-bit frame */
static size_t pack_dsd_frames(usb_ctx_t *c, size_t frames) {
  const uint8_t *in = c->float_buf;
  uint8_t *out = c->pcm_buf;
  int sch = c->src_chans;
  int och = c->out_chans;
  int sub = c->subslot;
  int mode = c->dsd_wire_mode;
  if (frames > c->pcm_buf_frames) frames = c->pcm_buf_frames;
  if (frames == 0) return 0;

  if (mode == USB_DSD_WIRE_NATIVE) {
    /* 4 raw bytes per channel per frame (DSD_U32_BE: earliest byte at p[0]) */
    for (size_t i = 0; i < frames; i++) {
      const uint8_t *src_f = in + i * 4u * (size_t)sch;
      for (int ch = 0; ch < och; ch++) {
        int s = (ch < sch) ? ch : 0;
        uint8_t *p = out + (i * (size_t)och + (size_t)ch) * (size_t)sub;
        p[0] = src_f[0 * sch + s];
        p[1] = src_f[1 * sch + s];
        p[2] = src_f[2 * sch + s];
        p[3] = src_f[3 * sch + s];
      }
    }
    return frames;
  }

  /* DoP or dCS: 2 raw bytes per channel per frame (24-bit or 24-in-32 LE) */
  for (size_t i = 0; i < frames; i++) {
    const uint8_t *src_f = in + i * 2u * (size_t)sch;
    uint8_t marker;
    if (mode == USB_DSD_WIRE_DOP) {
      marker = c->prod_dop_marker;
      c->prod_dop_marker = (c->prod_dop_marker == 0x05u) ? 0xFAu : 0x05u;
    } else {
      marker = 0xAAu;
    }
    for (int ch = 0; ch < och; ch++) {
      int s = (ch < sch) ? ch : 0;
      uint8_t b0 = src_f[0 * sch + s]; /* older 8 bits -> middle byte */
      uint8_t b1 = src_f[1 * sch + s]; /* newer 8 bits -> LSB byte */
      uint8_t *p = out + (i * (size_t)och + (size_t)ch) * (size_t)sub;
      if (sub == 3) {
        p[0] = b1;
        p[1] = b0;
        p[2] = marker;
      } else {
        /* 4-byte subslot: MSB-aligned 24-in-32 */
        p[0] = 0x00u;
        p[1] = b1;
        p[2] = b0;
        p[3] = marker;
      }
    }
  }
  return frames;
}

static size_t pack_dsd_silence_chunk(usb_ctx_t *c, size_t frames) {
  uint8_t *out = c->pcm_buf;
  int och = c->out_chans;
  int sub = c->subslot;
  int mode = c->dsd_wire_mode;
  if (frames > c->pcm_buf_frames) frames = c->pcm_buf_frames;
  for (size_t i = 0; i < frames; i++) {
    uint8_t marker = 0x69u;
    if (mode == USB_DSD_WIRE_DOP) {
      marker = c->prod_dop_marker;
      c->prod_dop_marker = (c->prod_dop_marker == 0x05u) ? 0xFAu : 0x05u;
    } else if (mode == USB_DSD_WIRE_DCS) {
      marker = 0xAAu;
    }
    for (int ch = 0; ch < och; ch++) {
      uint8_t *p = out + (i * (size_t)och + (size_t)ch) * (size_t)sub;
      if (mode == USB_DSD_WIRE_NATIVE) {
        memset(p, 0x69, (size_t)sub);
      } else if (sub == 3) {
        p[0] = 0x69u;
        p[1] = 0x69u;
        p[2] = marker;
      } else {
        p[0] = 0x00u;
        p[1] = 0x69u;
        p[2] = 0x69u;
        p[3] = marker;
      }
    }
  }
  return frames;
}

static void producer_pull(usb_ctx_t *c) {
  if (!c->opened) return;
  if (atomic_load(&c->paused)) return;
  uint32_t ch = atomic_load(&c->channel);
  if (ch == 0) return;
  if (atomic_load(&c->eof)) return;
  if (!c->bass_get_data) return;

  size_t want_frames =
      (size_t)((uint64_t)c->rate * (uint64_t)USB_PRODUCER_CHUNK_MS / 1000u);
  if (want_frames < 64) want_frames = 64;
  if (want_frames > c->pcm_buf_frames) want_frames = c->pcm_buf_frames;

  size_t free_frames = ring_frames_free(&c->ring);
  if (free_frames < want_frames) {
    if (free_frames < want_frames / 2) return;
    want_frames = free_frames;
  }
  if (want_frames == 0) return;

  if (c->dsd_wire_mode != USB_DSD_WIRE_NONE) {
    /* Inject leading DSD silence frames so DAC finishes DSD lock cleanly. */
    if (c->dsd_silence_rem > 0) {
      size_t n = c->dsd_silence_rem < want_frames ? c->dsd_silence_rem : want_frames;
      size_t produced = pack_dsd_silence_chunk(c, n);
      size_t written = ring_write(&c->ring, c->pcm_buf, produced);
      c->dsd_silence_rem -= written;
      return;
    }

    size_t raw_bytes_per_frame =
        ((c->dsd_wire_mode == USB_DSD_WIRE_NATIVE) ? 4u : 2u) *
        (size_t)c->src_chans;
    uint32_t want_bytes = (uint32_t)(want_frames * raw_bytes_per_frame);
    uint32_t got = c->bass_get_data(ch, c->float_buf, want_bytes);
    if (got == 0 || got == 0xFFFFFFFFu) {
      int stopped = (got == 0xFFFFFFFFu);
      if (!stopped && c->bass_is_active) {
        stopped = (c->bass_is_active(ch) == 0);
      } else if (!stopped) {
        stopped = 1;
      }
      if (stopped) {
        atomic_store(&c->eof, 1);
        atomic_store(&c->drain_deadline_ms, 0);
      }
      return;
    }
    size_t src_frames = (size_t)got / raw_bytes_per_frame;
    if (src_frames == 0) return;
    size_t produced = pack_dsd_frames(c, src_frames);
    size_t written = ring_write(&c->ring, c->pcm_buf, produced);
    if (written < produced) {
      atomic_fetch_add(&c->overruns, 1);
      atomic_fetch_add(&c->drop_frames, (uint64_t)(produced - written));
    }
    if (written > 0 && atomic_load(&c->drain_deadline_ms) != 0) {
      atomic_store(&c->drain_deadline_ms, 0);
    }
    return;
  }

  uint32_t want_bytes = (uint32_t)(want_frames * (size_t)c->src_chans * 4u);
  uint32_t got =
      c->bass_get_data(ch, c->float_buf, want_bytes | USB_BASS_DATA_FLOAT);
  if (got == 0 || got == 0xFFFFFFFFu) {
    /* 0 is a normal EOF only when the decoding channel really stopped;
     * network streams may briefly return 0 while stalled. */
    int stopped = (got == 0xFFFFFFFFu);
    if (!stopped && c->bass_is_active) {
      stopped = (c->bass_is_active(ch) == 0);
    } else if (!stopped) {
      stopped = 1;
    }
    if (stopped) {
      atomic_store(&c->eof, 1);
      atomic_store(&c->drain_deadline_ms, 0);
    }
    return;
  }
  size_t src_frames = (size_t)got / (4u * (size_t)c->src_chans);
  if (src_frames == 0) return;
  size_t produced = convert_frames(c, src_frames);
  size_t written = ring_write(&c->ring, c->pcm_buf, produced);
  if (written < produced) {
    atomic_fetch_add(&c->overruns, 1);
    atomic_fetch_add(&c->drop_frames, (uint64_t)(produced - written));
  }
  if (written > 0) {
    if (atomic_load(&c->drain_deadline_ms) != 0) {
      atomic_store(&c->drain_deadline_ms, 0);
    }
  }
}

static void producer_handle_cmd(usb_ctx_t *c, usb_cmd_t *cmd) {
  cmd->result = 0;
  switch (cmd->type) {
    case USB_CMD_SET_CHANNEL: {
      atomic_store(&c->channel, cmd->channel);
      atomic_store(&c->eof, 0);
      atomic_store(&c->drain_deadline_ms, 0);
      atomic_store(&c->flush, 1);
      c->bres_acc = 0.0;
      if (c->dsd_wire_mode != USB_DSD_WIRE_NONE && cmd->channel != 0) {
        c->dsd_silence_rem =
            (size_t)((uint64_t)c->rate * (uint64_t)c->dsd_silence_ms / 1000u);
      }
      break;
    }
    case USB_CMD_SEEK: {
      uint32_t ch = atomic_load(&c->channel);
      int ok = 0;
      if (ch != 0 && c->bass_set_position && c->bass_seconds2bytes) {
        uint64_t pos = c->bass_seconds2bytes(ch, cmd->seconds);
        ok = c->bass_set_position(ch, pos, USB_BASS_POS_BYTE) != 0;
      }
      atomic_store(&c->eof, 0);
      atomic_store(&c->drain_deadline_ms, 0);
      atomic_store(&c->flush, 1);
      c->bres_acc = 0.0;
      c->crc = 0;
      c->crc_bytes = 0;
      cmd->result = ok ? 0 : -1;
      break;
    }
    case USB_CMD_FLUSH: {
      /* Drop the buffered PCM without touching the decode position.  Used
       * when the volume path changes (e.g. falling back from hardware to
       * digital volume right after usb_open prefilled the ring). */
      atomic_store(&c->flush, 1);
      c->bres_acc = 0.0;
      break;
    }
    case USB_CMD_STOP:
    default:
      break;
  }
}

static void *prod_thread_main(void *arg) {
  usb_ctx_t *c = (usb_ctx_t *)arg;
  /* Refill the ring promptly even when background apps are competing. */
  setpriority(PRIO_PROCESS, 0, -16);
  for (;;) {
    if (!atomic_load(&c->running)) break;
    int handled = 0;
    pthread_mutex_lock(&c->cmd_lock);
    if (c->cmd_pending) {
      usb_cmd_t cmd = c->cmd;
      c->cmd_pending = 0;
      pthread_mutex_unlock(&c->cmd_lock);
      producer_handle_cmd(c, &cmd);
      pthread_mutex_lock(&c->cmd_lock);
      c->cmd.result = cmd.result;
      c->cmd_done = 1;
      pthread_cond_broadcast(&c->ack_cond);
      pthread_mutex_unlock(&c->cmd_lock);
      handled = 1;
    } else {
      pthread_mutex_unlock(&c->cmd_lock);
    }
    if (handled) continue;
    producer_pull(c);
    usb_sleep_ms(USB_PRODUCER_CHUNK_MS / 2);
  }
  return NULL;
}

int usb_producer_start(usb_ctx_t *c) {
  if (c->prod_thread_started) return 0;
  int r = pthread_create(&c->prod_thread, NULL, prod_thread_main, c);
  if (r != 0) return -r;
  c->prod_thread_started = 1;
  return 0;
}

void usb_producer_stop(usb_ctx_t *c) {
  if (!c->prod_thread_started) return;
  pthread_join(c->prod_thread, NULL);
  c->prod_thread_started = 0;
}

int usb_producer_cmd(usb_ctx_t *c, usb_cmd_type_t type, uint32_t channel,
                     double seconds) {
  if (!c->opened || !c->prod_thread_started) return USB_ERR_NO_FD;
  pthread_mutex_lock(&c->cmd_call_lock);
  pthread_mutex_lock(&c->cmd_lock);
  while (c->cmd_pending && atomic_load(&c->running)) {
    pthread_cond_wait(&c->ack_cond, &c->cmd_lock);
  }
  c->cmd.type = type;
  c->cmd.channel = channel;
  c->cmd.seconds = seconds;
  c->cmd.result = 0;
  c->cmd_pending = 1;
  c->cmd_done = 0;
  pthread_cond_broadcast(&c->prod_cond);
  while (!c->cmd_done && atomic_load(&c->running)) {
    pthread_cond_wait(&c->ack_cond, &c->cmd_lock);
  }
  int r = c->cmd_done ? c->cmd.result : USB_ERR_NO_FD;
  pthread_mutex_unlock(&c->cmd_lock);
  pthread_mutex_unlock(&c->cmd_call_lock);
  return r;
}

/* ------------------------------------------------------------------ */
/* Public API                                                          */
/* ------------------------------------------------------------------ */

static void usb_close_locked(int reset_hw_vol) {
  usb_ctx_t *c = &g_usb;
  if (!c->opened) return;

  atomic_store(&c->running, 0);
  atomic_store(&c->started, 0);
  pthread_mutex_lock(&c->cmd_lock);
  c->cmd_pending = 0;
  pthread_cond_broadcast(&c->prod_cond);
  pthread_cond_broadcast(&c->ack_cond);
  pthread_mutex_unlock(&c->cmd_lock);

  iso_stop_thread(c);
  usb_producer_stop(c);

  if (c->fd >= 0 && c->alt_iface_valid) {
    uac_set_interface_ioctl(c->fd, c->alt.iface_num, 0);
  }

  /* Only restore DAC Feature Unit volume to max when explicitly handing the
   * device back to Android shared audio (never during track format switches,
   * where resetting to 0 dB could cause a full-volume blast on reopen). */
  if (reset_hw_vol && c->fd >= 0 && c->profile.fu_id && c->profile.has_volume) {
    if (c->profile.has_mute) {
      uac_set_mute(c->fd, &c->profile, 0);
    }
    uac_set_volume(c->fd, &c->profile, c->profile.vol_max_256db);
  }

  iso_free(c);
  ring_free(&c->ring);
  free(c->float_buf);
  free(c->pcm_buf);
  c->float_buf = NULL;
  c->pcm_buf = NULL;
  c->float_buf_cap = 0;
  c->pcm_buf_cap = 0;
  c->pcm_buf_frames = 0;

  c->opened = 0;
  c->alt_iface_valid = 0;
  c->fd = -1;
  c->dsd_wire_mode = USB_DSD_WIRE_NONE;
  c->dsd_silence_rem = 0;
  atomic_store(&c->channel, 0);
  atomic_store(&c->paused, 0);
  atomic_store(&c->eof, 0);
  atomic_store(&c->flush, 0);
  atomic_store(&c->state, USB_STATE_CLOSED);
}

void usb_close(void) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_close_locked(1);
  pthread_mutex_unlock(&g_lifecycle_lock);
}

void usb_close_keep_volume(void) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_close_locked(0);
  pthread_mutex_unlock(&g_lifecycle_lock);
}

static int16_t map_app_vol_to_hw_256db(double v, int16_t min_v, int16_t max_v) {
  if (v < 0.0) v = 0.0;
  if (v > 1.0) v = 1.0;
  /* Clamp effective control window to top 60 dB so DACs reporting -128..0 dB
   * don't turn the bottom 60% of the slider into dead silence. */
  int32_t eff_min = min_v;
  int32_t floor_60db = (int32_t)max_v - 60 * 256;
  if (eff_min < floor_60db) eff_min = floor_60db;
  if (v <= 0.0) return min_v;
  int32_t val = eff_min + (int32_t)llrint((double)((int32_t)max_v - eff_min) * v);
  if (val < min_v) val = min_v;
  if (val > max_v) val = max_v;
  return (int16_t)val;
}

int usb_open(int fd, int32_t src_rate, int32_t src_chans, int32_t src_bits,
             uint32_t bass_channel) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (fd < 0) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  if (c->opened) usb_close_locked(0);
  if (src_rate <= 0 || src_chans <= 0 || src_chans > 2) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_UNSUPPORTED_FORMAT;
  }
  if (src_bits <= 16) src_bits = 16;
  else if (src_bits <= 24) src_bits = 24;
  else src_bits = 32;

  if (usb_bass_resolve(c) != 0) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_LIB_UNAVAILABLE;
  }

  uint8_t *desc = (uint8_t *)malloc(16384);
  if (!desc) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_MEMORY;
  }
  size_t desc_len = 0;
  uint16_t vid = 0, pid = 0;
  int r = uac_read_descriptors(fd, &vid, &pid, desc, 16384, &desc_len);
  if (r != 0) {
    LOGW("read descriptors failed: %d", r);
    free(desc);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_UNSUPPORTED_DEVICE;
  }

  uint8_t hs = 0;
  int speed_ok = (uac_get_speed(fd, &hs) == 0);
  if (!speed_ok) hs = 0;
  memset(&c->profile, 0, sizeof(c->profile));
  r = uac_parse_config(desc, desc_len, hs, &c->profile);
  if (r == USB_OK && !speed_ok && c->profile.uac_version >= 2) {
    hs = 1;
    r = uac_parse_config(desc, desc_len, hs, &c->profile);
  }
  if (r != USB_OK) {
    LOGW("parse config failed: %d (len=%zu cfg0=%u cfg1=0x%02x total=%u "
         "speed_ok=%d hs=%u)",
         r, desc_len, desc_len > 0 ? desc[0] : 0, desc_len > 1 ? desc[1] : 0,
         desc_len >= 4 ? (unsigned)(desc[2] | (desc[3] << 8)) : 0, speed_ok,
         hs);
    free(desc);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return r;
  }
  free(desc);
  c->profile.vid = vid;
  c->profile.pid = pid;
  snprintf(c->profile.name, sizeof(c->profile.name), "USB DAC %04X:%04X", vid,
           pid);
  c->speed_hs = hs;

  if (c->profile.uac_version >= 2 && c->profile.clock_can_set_rate &&
      c->profile.clock_id) {
    if (uac_query_rates(fd, &c->profile) != 0) {
      LOGW("clock rate range query failed; will try SET_CUR directly");
    }
  }

  int wire_mode = atomic_load(&c->cfg_dsd_wire_mode);
  int silence_ms = atomic_load(&c->cfg_dsd_silence_ms);

  int alt_index = -1;
  uint8_t subslot = 0;
  if (wire_mode == USB_DSD_WIRE_NATIVE) {
    r = uac_match_native_dsd(&c->profile, (uint32_t)src_rate,
                             (uint8_t)src_chans, &alt_index, &subslot);
  } else {
    /* DoP / dCS require >= 24-bit PCM container (3 or 4 byte subslot). */
    uint8_t req_bits = (wire_mode == USB_DSD_WIRE_DOP || wire_mode == USB_DSD_WIRE_DCS)
                           ? 24
                           : (uint8_t)src_bits;
    r = uac_match_format(&c->profile, (uint32_t)src_rate, (uint8_t)src_chans,
                         req_bits, &alt_index, &subslot);
  }
  if (r != USB_OK) {
    LOGW("no matching alt for %dHz/%dch/%dbit dsdWire=%d",
         src_rate, src_chans, src_bits, wire_mode);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return r;
  }
  c->dsd_wire_mode = wire_mode;
  c->dsd_silence_ms = silence_ms;
  c->dsd_silence_rem =
      (wire_mode != USB_DSD_WIRE_NONE)
          ? (size_t)((uint64_t)src_rate * (uint64_t)silence_ms / 1000u)
          : 0;
  c->prod_dop_marker = 0x05u;
  c->io_dop_marker = 0x05u;
  c->alt_index = alt_index;
  c->alt = c->profile.alts[alt_index];

  int rate_known = 0;
  for (int i = 0; i < c->profile.clock_rate_count; i++) {
    if (c->profile.clock_rates[i] == (uint32_t)src_rate) rate_known = 1;
  }

  /* Switch order: alt 0 -> sample rate -> target alt. */
  uac_set_interface_ioctl(fd, c->alt.iface_num, 0);
  int can_set_rate = (c->profile.uac_version >= 2)
                         ? c->profile.clock_can_set_rate
                         : 1;
  if (can_set_rate) {
    int sr = uac_set_rate(fd, &c->profile, &c->alt, (uint32_t)src_rate);
    if (sr != 0) {
      LOGW("set rate %d failed: %d", src_rate, sr);
      if (!rate_known) {
        pthread_mutex_unlock(&g_lifecycle_lock);
        return USB_ERR_SET_RATE_FAILED;
      }
    }
  }
  if (uac_set_interface_ioctl(fd, c->alt.iface_num, c->alt.alt_setting) != 0) {
    LOGW("set alt %u/%u failed", c->alt.iface_num, c->alt.alt_setting);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_ALT_SETTING_FAILED;
  }
  c->alt_iface_valid = 1;

  /* Feature Unit hardware volume: probe and apply initial volume BEFORE
   * prefilling or submitting any ISO URBs so there is zero full-volume blast
   * and zero 120 ms flush skip on hardware->digital fallback. */
  c->hw_volume_256db = 0;
  if (c->profile.fu_id && c->profile.has_volume) {
    if (uac_query_volume_range(fd, &c->profile) == 0 &&
        c->profile.vol_max_256db > c->profile.vol_min_256db) {
      int16_t v = 0;
      if (uac_get_volume(fd, &c->profile, &v) == 0) c->hw_volume_256db = v;
      else c->hw_volume_256db = c->profile.vol_max_256db;
    } else {
      c->profile.has_volume = 0;
    }
  }

  int prefer_digital = atomic_load(&c->prefer_digital_vol);
  /* DSD wire formats (DoP/dCS/Native DSD) cannot be digitally scaled in PCM;
   * always use DAC hardware volume if available, else unity passthrough. */
  if (c->dsd_wire_mode != USB_DSD_WIRE_NONE) {
    prefer_digital = 0;
  }
  int init_vol_milli = atomic_load(&c->init_hw_vol_milli);
  if (prefer_digital || !c->profile.has_volume) {
    /* Digital volume active (explicit or fallback): ensure gain_ppm is set
     * BEFORE prefill starts; raise DAC hardware volume to 0 dB if present. */
    if (!prefer_digital && !c->profile.has_volume) {
      atomic_store(&c->gain_ppm, atomic_load(&c->fallback_gain_ppm));
    }
    if (c->profile.fu_id && c->profile.has_volume) {
      if (c->profile.has_mute) uac_set_mute(fd, &c->profile, 0);
      if (uac_set_volume(fd, &c->profile, c->profile.vol_max_256db) == 0) {
        c->hw_volume_256db = c->profile.vol_max_256db;
      }
    }
  } else {
    /* Hardware volume mode: unity software gain + set DAC volume immediately. */
    atomic_store(&c->gain_ppm, 1000000);
    if (init_vol_milli >= 0) {
      double app_v = (double)init_vol_milli / 1000.0;
      int16_t target_hw = map_app_vol_to_hw_256db(
          app_v, c->profile.vol_min_256db, c->profile.vol_max_256db);
      if (uac_set_volume(fd, &c->profile, target_hw) == 0) {
        c->hw_volume_256db = target_hw;
      }
      if (c->profile.has_mute) {
        uac_set_mute(fd, &c->profile, init_vol_milli == 0 ? 1 : 0);
      }
    }
  }

  c->profile.cur_alt = c->alt.alt_setting;
  c->profile.cur_rate = (uint32_t)src_rate;
  c->profile.cur_subslot = subslot;
  c->profile.cur_bits = c->alt.bit_resolution;
  c->profile.cur_channels = c->alt.channels;

  c->fd = fd;
  c->rate = (uint32_t)src_rate;
  c->src_chans = (uint8_t)src_chans;
  c->out_chans = c->alt.channels;
  c->src_bits = (uint8_t)src_bits;
  c->subslot = subslot;
  c->frame_bytes = (int64_t)c->out_chans * subslot;
  uint8_t iv = c->alt.out_interval > 0 ? c->alt.out_interval : 1;
  int iv_shift = (int)iv - 1;
  if (hs) {
    if (iv_shift > 12) iv_shift = 12;
    c->uframes_per_sec = 8000 >> iv_shift;
  } else {
    if (iv_shift > 9) iv_shift = 9;
    c->uframes_per_sec = 1000 >> iv_shift;
  }
  if (c->uframes_per_sec < 1) c->uframes_per_sec = 1;
  c->frames_per_uframe = (double)src_rate / (double)c->uframes_per_sec;
  c->has_feedback = (c->alt.ep_feedback != 0);
  c->feedback_valid = 0;
  c->feedback_value = c->frames_per_uframe;
  c->feedback_bad_count = 0;
  c->bres_acc = 0.0;

  int max_frame_bytes =
      (int)(c->alt.max_packet_size * (uint32_t)c->alt.txn_per_uframe);
  if (max_frame_bytes < (int)c->frame_bytes * 2) {
    max_frame_bytes = (int)c->frame_bytes * 2;
  }
  c->max_frame_bytes = max_frame_bytes;
  c->max_frames_per_uframe = (int)((size_t)max_frame_bytes / (size_t)c->frame_bytes);
  if (c->max_frames_per_uframe < 1) c->max_frames_per_uframe = 1;

  /* Keep the ring short (~200 ms) so reported position stays close to what
   * the DAC is actually playing; producer runs at 2x realtime and refills it
   * every ~5 ms, so this is still plenty of scheduling headroom. */
  size_t ring_frames = (size_t)src_rate / 8;
  if (ring_frames < 4096) ring_frames = 4096;
  if (ring_init(&c->ring, ring_frames * (size_t)c->frame_bytes,
                (size_t)c->frame_bytes) != 0) {
    c->alt_iface_valid = 0;
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_MEMORY;
  }
  c->opened = 1;
  c->prefill_frames = (size_t)((uint64_t)src_rate * USB_PREFILL_MS / 1000);
  if (c->prefill_frames > ring_frames) c->prefill_frames = ring_frames;

  c->pcm_buf_frames = (size_t)((uint64_t)src_rate * (uint64_t)USB_PRODUCER_CHUNK_MS / 1000u) + 64;
  c->float_buf_cap = c->pcm_buf_frames * (size_t)src_chans * 4u;
  c->pcm_buf_cap = c->pcm_buf_frames * (size_t)c->frame_bytes;
  c->float_buf = (uint8_t *)malloc(c->float_buf_cap);
  c->pcm_buf = (uint8_t *)malloc(c->pcm_buf_cap);
  if (!c->float_buf || !c->pcm_buf || iso_alloc(c) != USB_OK) {
    usb_close_locked(0);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_MEMORY;
  }

  c->crc = 0;
  c->crc_bytes = 0;
  atomic_store(&c->crc_enabled, 0);
  atomic_store(&c->underruns, 0);
  atomic_store(&c->overruns, 0);
  atomic_store(&c->drop_frames, 0);
  atomic_store(&c->dup_frames, 0);
  atomic_store(&c->frames_consumed, 0);
  /* Start from the current digital-volume target so the prefill is already
   * at the right level (no fade-in at track start). */
  c->cur_gain = (double)atomic_load(&c->gain_ppm) / 1000000.0;
  /* Output fade always starts silent and fades in on usb_start(). */
  c->out_gain = 0.0;
  atomic_store(&c->eof, 0);
  atomic_store(&c->paused, 0);
  atomic_store(&c->started, 0);
  atomic_store(&c->flush, 0);
  atomic_store(&c->drain_deadline_ms, 0);
  atomic_store(&c->error_code, 0);
  atomic_store(&c->channel, bass_channel);
  c->cmd_pending = 0;
  c->cmd_done = 0;
  c->opened = 1;
  atomic_store(&c->state, USB_STATE_READY);
  atomic_store(&c->running, 1);

  if (usb_producer_start(c) != 0) {
    usb_close_locked(0);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_MEMORY;
  }
  if (iso_start_thread(c) != 0) {
    usb_close_locked(0);
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_MEMORY;
  }

  /* Wait for the initial prefill (120 ms) so the first URBs carry audio. */
  int64_t deadline = usb_now_ms() + 300;
  while (usb_now_ms() < deadline) {
    if (ring_frames_avail(&c->ring) >= c->prefill_frames) break;
    if (atomic_load(&c->eof)) break;
    if (!atomic_load(&c->running)) break;
    usb_sleep_ms(1);
  }

  pthread_mutex_unlock(&g_lifecycle_lock);
  return USB_OK;
}

int usb_start(void) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  int err = atomic_load(&c->error_code);
  if (err != 0) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return err;
  }
  atomic_store(&c->paused, 0);
  atomic_store(&c->started, 1);
  if (atomic_load(&c->state) != USB_STATE_ERROR) {
    atomic_store(&c->state, USB_STATE_RUNNING);
  }
  pthread_mutex_lock(&c->cmd_lock);
  pthread_cond_broadcast(&c->prod_cond);
  pthread_mutex_unlock(&c->cmd_lock);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return 0;
}

int usb_pause(void) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  atomic_store(&c->paused, 1);
  if (atomic_load(&c->state) != USB_STATE_ERROR) {
    atomic_store(&c->state, USB_STATE_PAUSED);
  }
  pthread_mutex_lock(&c->cmd_lock);
  pthread_cond_broadcast(&c->prod_cond);
  pthread_mutex_unlock(&c->cmd_lock);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return 0;
}

int usb_seek(double seconds) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  if (!(seconds >= 0.0) || !isfinite(seconds)) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return -1;
  }
  int r = usb_producer_cmd(c, USB_CMD_SEEK, 0, seconds);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

int usb_flush(void) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  int r = usb_producer_cmd(c, USB_CMD_FLUSH, 0, 0.0);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

int usb_set_channel(uint32_t bass_channel) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return USB_ERR_NO_FD;
  }
  int r = usb_producer_cmd(c, USB_CMD_SET_CHANNEL, bass_channel, 0.0);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

int usb_is_started(void) {
  if (pthread_mutex_trylock(&g_lifecycle_lock) != 0) return 0;
  usb_ctx_t *c = &g_usb;
  int r = 0;
  if (c->opened && atomic_load(&c->started) && !atomic_load(&c->paused)) r = 1;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

int usb_is_drained(void) {
  if (pthread_mutex_trylock(&g_lifecycle_lock) != 0) return 0;
  usb_ctx_t *c = &g_usb;
  if (!c->opened || !atomic_load(&c->eof) || ring_frames_avail(&c->ring) > 0) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return 0;
  }
  int64_t now = usb_now_ms();
  int64_t dl = atomic_load(&c->drain_deadline_ms);
  if (dl == 0) {
    dl = now + USB_DRAIN_GUARD_MS;
    atomic_store(&c->drain_deadline_ms, dl);
  }
  int done = now >= dl ? 1 : 0;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return done;
}

int usb_get_state(void) {
  return atomic_load(&g_usb.state);
}

int usb_get_rate(void) {
  return g_usb.opened ? (int)g_usb.rate : 0;
}

int usb_get_channels(void) {
  return g_usb.opened ? (int)g_usb.out_chans : 0;
}

int usb_get_bit_depth(void) {
  return g_usb.opened ? (int)g_usb.alt.bit_resolution : 0;
}

int usb_get_last_error(void) {
  return atomic_load(&g_usb.error_code);
}

int usb_get_underruns(void) {
  return (int)atomic_load(&g_usb.underruns);
}

int usb_get_overruns(void) {
  return (int)atomic_load(&g_usb.overruns);
}

int usb_get_drop_frames(void) {
  return (int)atomic_load(&g_usb.drop_frames);
}

int usb_get_dup_frames(void) {
  return (int)atomic_load(&g_usb.dup_frames);
}

int usb_get_buffered_frames(void) {
  if (pthread_mutex_trylock(&g_lifecycle_lock) != 0) return 0;
  usb_ctx_t *c = &g_usb;
  int frames = c->opened ? (int)ring_frames_avail(&c->ring) : 0;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return frames;
}

int usb_has_hw_volume(void) {
  if (pthread_mutex_trylock(&g_lifecycle_lock) != 0) return 0;
  usb_ctx_t *c = &g_usb;
  int has = (c->opened && c->profile.fu_id && c->profile.has_volume) ? 1 : 0;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return has;
}

int usb_get_volume(void) {
  return g_usb.hw_volume_256db;
}

int usb_get_volume_min(void) {
  return g_usb.profile.vol_min_256db;
}

int usb_get_volume_max(void) {
  return g_usb.profile.vol_max_256db;
}

int usb_set_volume(int vol_256db) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened || !c->profile.fu_id || !c->profile.has_volume) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return -1;
  }
  if (vol_256db < c->profile.vol_min_256db) vol_256db = c->profile.vol_min_256db;
  if (vol_256db > c->profile.vol_max_256db) vol_256db = c->profile.vol_max_256db;
  int r = uac_set_volume(c->fd, &c->profile, (int16_t)vol_256db);
  if (r == 0) c->hw_volume_256db = vol_256db;
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

int usb_set_mute(int mute) {
  pthread_mutex_lock(&g_lifecycle_lock);
  usb_ctx_t *c = &g_usb;
  if (!c->opened || !c->profile.fu_id || !c->profile.has_mute) {
    pthread_mutex_unlock(&g_lifecycle_lock);
    return -1;
  }
  int r = uac_set_mute(c->fd, &c->profile, mute);
  pthread_mutex_unlock(&g_lifecycle_lock);
  return r;
}

void usb_enable_pcm_crc(int enable) {
  usb_ctx_t *c = &g_usb;
  if (enable) {
    c->crc = 0;
    c->crc_bytes = 0;
  }
  atomic_store(&c->crc_enabled, enable ? 1 : 0);
}

uint32_t usb_get_pcm_crc(void) {
  return g_usb.crc;
}

uint64_t usb_get_pcm_bytes(void) {
  return g_usb.crc_bytes;
}

uint16_t usb_get_vid(void) {
  return g_usb.profile.vid;
}

uint16_t usb_get_pid(void) {
  return g_usb.profile.pid;
}

const char *usb_get_name(void) {
  return g_usb.profile.name;
}

#ifdef __ANDROID__
JNIEXPORT void JNICALL
Java_com_mangtianya_coriander_1player_UsbExclusiveBridge_nativeCloseUsb(
    JNIEnv *env, jobject thiz) {
  (void)env;
  (void)thiz;
  usb_close();
}

/* Re-bind the Linux kernel snd-usb-audio driver after Android's
 * UsbDeviceConnection.releaseInterface().
 *
 * Subtlety on Android / Qualcomm kernels:
 *  - Some kernels do NOT rebind snd-usb-audio on releaseInterface(), leaving
 *    /proc/asound/cardX/stream0 missing until replug.
 *  - Other kernels synchronously rebind during releaseInterface(iface); if AC
 *    was probed while any AS interface was still held (or vice versa),
 *    snd-usb-audio registers only controlC1 WITHOUT pcmC1D0p / stream0,
 *    causing Android PAL/AHAL to fail with "No usb sound card present (-38) /
 *    write error -22" (silent playback).
 *
 * Strategy (all interfaces are already released from usbfs):
 *  1. Check current driver bindings on all audio interfaces (ids[0] = AC,
 *     ids[1..n-1] = AS).
 *  2. If ANY interface is unbound — or to clear any half-bound state —
 *     issue USBDEVFS_DISCONNECT on all audio interfaces, sleep briefly, and
 *     issue USBDEVFS_CONNECT starting from AC (ids[0]) so usb_audio_probe()
 *     atomically claims AC + every AS interface and creates both controlCX
 *     and pcmCXD0p + /proc/asound/cardX/stream0.
 *  3. Verify ALL audio interfaces have a kernel driver attached; otherwise
 *     fall back to USBDEVFS_RESET.
 *
 * Returns:
 *   1 = kernel driver reattached cleanly on all audio interfaces
 *   2 = fallback USBDEVFS_RESET issued (triggers kernel re-enumeration)
 *   0 = reattach could not be confirmed
 */
static int check_all_ifaces_bound(int fd, const jint *ids, jsize count,
                                  int log_each) {
  int bound_count = 0;
  for (jsize i = 0; i < count; i++) {
    struct usbdevfs_getdriver gd;
    memset(&gd, 0, sizeof(gd));
    gd.interface = (unsigned int)ids[i];
    if (ioctl(fd, USBDEVFS_GETDRIVER, &gd) == 0 && gd.driver[0] != '\0') {
      if (log_each) {
        LOGW("iface=%d driver=%s", (int)ids[i], gd.driver);
      }
      bound_count++;
    } else if (log_each) {
      LOGW("iface=%d driver=<none> (errno=%d)", (int)ids[i], errno);
    }
  }
  return bound_count;
}

JNIEXPORT jint JNICALL
Java_com_mangtianya_coriander_1player_UsbExclusiveBridge_nativeReattachKernelDriver(
    JNIEnv *env, jobject thiz, jint fd, jintArray ifaceIds) {
  (void)thiz;
  if (fd < 0 || ifaceIds == NULL) return 0;
  jsize count = (*env)->GetArrayLength(env, ifaceIds);
  if (count <= 0) return 0;
  jint *ids = (*env)->GetIntArrayElements(env, ifaceIds, NULL);
  if (!ids) return 0;

  int pre_bound = check_all_ifaces_bound((int)fd, ids, count, 1);

  /* When reverse-order releaseInterface() (AS first, AC last) has already
   * cleanly rebound ALL audio interfaces (both AC and AS), snd-usb-audio has
   * created both controlCX and pcmCXD0p; return immediately without tearing
   * down the healthy card (avoids a 160ms transient blip on UI sounds). */
  if (pre_bound == (int)count) {
    LOGW("all %d audio interfaces already bound cleanly after release",
         (int)count);
    (*env)->ReleaseIntArrayElements(env, ifaceIds, ids, JNI_ABORT);
    return 1;
  }

  /* If only a subset of interfaces bound (half-bound zombie state where AC
   * probed while AS was still claimed, creating controlCX without pcmCXD0p),
   * disconnect them first so USBDEVFS_CONNECT on AC performs a clean, atomic
   * full-card probe. */
  if (pre_bound > 0) {
    for (jsize i = count - 1; i >= 0; i--) {
      struct usbdevfs_ioctl cmd;
      memset(&cmd, 0, sizeof(cmd));
      cmd.ifno = (int)ids[i];
      cmd.ioctl_code = USBDEVFS_DISCONNECT;
      cmd.data = NULL;
      int r = ioctl((int)fd, USBDEVFS_IOCTL, &cmd);
      LOGW("pre-reattach USBDEVFS_DISCONNECT iface=%d ret=%d errno=%d",
           (int)ids[i], r, r < 0 ? errno : 0);
    }
    usb_sleep_ms(30);
  }

  /* Connect AC first (ids[0]); snd-usb-audio's probe on AC will automatically
   * claim its associated AS interfaces and register pcmCXD0p.  Then try any
   * remaining unbound interfaces as a fallback. */
  for (jsize i = 0; i < count; i++) {
    int ifno = (int)ids[i];
    struct usbdevfs_getdriver gd;
    memset(&gd, 0, sizeof(gd));
    gd.interface = (unsigned int)ifno;
    if (ioctl((int)fd, USBDEVFS_GETDRIVER, &gd) == 0 && gd.driver[0] != '\0') {
      LOGW("iface=%d already claimed by %s after AC probe", ifno, gd.driver);
      continue;
    }
    struct usbdevfs_ioctl cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.ifno = ifno;
    cmd.ioctl_code = USBDEVFS_CONNECT;
    cmd.data = NULL;
    int r = ioctl((int)fd, USBDEVFS_IOCTL, &cmd);
    if (r < 0) {
      LOGW("USBDEVFS_CONNECT iface=%d errno=%d", ifno, errno);
    } else {
      LOGW("USBDEVFS_CONNECT iface=%d ok", ifno);
    }
  }

  int post_bound = check_all_ifaces_bound((int)fd, ids, count, 1);
  (*env)->ReleaseIntArrayElements(env, ifaceIds, ids, JNI_ABORT);

  if (post_bound == (int)count) return 1;

  /* Fallback: if some audio interfaces still didn't bind, reset the USB device
   * so the host controller re-enumerates the DAC and binds snd-usb-audio. */
  int rr = ioctl((int)fd, USBDEVFS_RESET, 0);
  if (rr == 0) {
    LOGW("USBDEVFS_RESET fallback succeeded");
    return 2;
  }
  LOGW("USBDEVFS_RESET fallback failed errno=%d", errno);
  return (post_bound > 0) ? 1 : 0;
}
#endif
