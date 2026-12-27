/*
 * Internal definitions shared by iso.c and usb_exclusive.c.
 */
#ifndef CORIANDER_USB_INTERNAL_H
#define CORIANDER_USB_INTERNAL_H

#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>

#include "ring.h"
#include "uac.h"
#include "usb_exclusive.h"

/* 64 URBs * 8 microframes = 64 ms of runway on the bus.  Under heavy CPU
 * contention (app launches, GC, ...) the I/O thread can be descheduled for
 * tens of milliseconds; with only 16 ms queued the xHC starves and the DAC
 * hears dropouts. */
#define USB_OUT_URB_COUNT 64
#define USB_FB_URB_COUNT 2
#define USB_URBS_PER_URB 8
#define USB_PREFILL_MS 120
#define USB_PRODUCER_CHUNK_MS 20
#define USB_DRAIN_GUARD_MS 90
/* Linear fade-out / fade-in applied at the URB output when pausing/resuming
 * (and at stream start) so hard cuts don't click. */
#define USB_FADE_MS 15.0
#define USB_BASS_DATA_FLOAT 0x40000000u
#define USB_BASS_POS_BYTE 0u

typedef struct {
  struct usbdevfs_urb *urb;
  uint8_t *data;
  int index;
  int is_feedback;
  int feedback_len;
  int submitted;
} usb_urb_t;

typedef enum {
  USB_CMD_NONE = 0,
  USB_CMD_SET_CHANNEL,
  USB_CMD_SEEK,
  USB_CMD_FLUSH,
  USB_CMD_STOP
} usb_cmd_type_t;

typedef struct {
  usb_cmd_type_t type;
  uint32_t channel;
  double seconds;
  int result;
} usb_cmd_t;

typedef struct usb_ctx {
  int fd;
  int opened;
  int alt_iface_valid;
  int speed_hs;
  uac_profile_t profile;
  int alt_index;
  uac_alt_t alt;
  uint32_t rate;
  uint8_t src_chans;
  uint8_t out_chans;
  uint8_t src_bits;
  uint8_t subslot;
  int64_t frame_bytes;
  int uframes_per_sec;
  int has_feedback;
  int max_frames_per_uframe;
  int max_frame_bytes;
  double frames_per_uframe;
  double feedback_value;
  int feedback_valid;
  int feedback_bad_count;
  double bres_acc;
  int hw_volume_256db;

  ring_t ring;
  size_t prefill_frames;

  _Atomic int state;
  _Atomic int started;
  _Atomic int paused;
  _Atomic int eof;
  _Atomic int error_code;
  _Atomic int64_t drain_deadline_ms;
  _Atomic uint32_t channel;
  _Atomic int running;
  _Atomic int io_running;
  _Atomic int flush;

  _Atomic uint64_t underruns;
  _Atomic uint64_t overruns;
  _Atomic uint64_t drop_frames;
  _Atomic uint64_t dup_frames;
  _Atomic uint64_t frames_consumed;

  /* Digital volume (0..1000000 ppm = 0.0..1.0) applied by the producer in
   * convert_frames with a per-chunk linear ramp (click-free).  Stored in
   * g_usb and read on usb_open, so it can be set before the engine opens. */
  _Atomic int gain_ppm;
  /* Fallback digital gain (ppm) applied immediately inside usb_open() if the
   * user prefers hardware volume but the DAC has no Feature Unit volume,
   * preventing 120 ms of full-scale prefill or flush-skipping track start. */
  _Atomic int fallback_gain_ppm;
  /* Optional initial hardware volume (0.0..1.0 normalized, <0 = unset) to
   * apply inside usb_open() before starting the isochronous stream. */
  _Atomic int init_hw_vol_milli;
  _Atomic int prefer_digital_vol;
  double cur_gain;

  /* Output-side fade gain (0..1) owned by the I/O thread: ramps to 0 on
   * pause/stop and to 1 on start/resume over USB_FADE_MS. */
  double out_gain;

  /* Pre-open DSD configuration (written before usb_open). */
  _Atomic int cfg_dsd_wire_mode;
  _Atomic int cfg_dsd_silence_ms;

  /* Active session DSD transport state (frozen at usb_open). */
  int dsd_wire_mode;       /* USB_DSD_WIRE_* */
  int dsd_silence_ms;      /* Leading DSD silence duration (ms) */
  size_t dsd_silence_rem;  /* Remaining leading silence frames in producer */
  uint8_t prod_dop_marker; /* Producer alternating DoP marker (0x05 / 0xFA) */
  uint8_t io_dop_marker;   /* I/O thread silence DoP marker (0x05 / 0xFA) */

  _Atomic int crc_enabled;
  uint32_t crc;
  uint64_t crc_bytes;

  pthread_t prod_thread;
  pthread_t io_thread;
  int prod_thread_started;
  int io_thread_started;

  pthread_mutex_t cmd_lock;
  pthread_mutex_t cmd_call_lock;
  pthread_cond_t prod_cond;
  pthread_cond_t ack_cond;
  usb_cmd_t cmd;
  int cmd_pending;
  int cmd_done;

  usb_urb_t urbs[USB_OUT_URB_COUNT + USB_FB_URB_COUNT];
  int urb_count;
  int out_urb_count;
  int packets_per_urb;

  void *bass_handle;
  uint32_t (*bass_get_data)(uint32_t, void *, uint32_t);
  int (*bass_set_position)(uint32_t, uint64_t, uint32_t);
  uint64_t (*bass_seconds2bytes)(uint32_t, double);
  int (*bass_is_active)(uint32_t);

  uint8_t *float_buf;
  uint8_t *pcm_buf;
  size_t float_buf_cap;
  size_t pcm_buf_cap;
  size_t pcm_buf_frames;
} usb_ctx_t;

extern usb_ctx_t g_usb;

int64_t usb_now_ms(void);
void usb_sleep_ms(int ms);
void usb_set_error(usb_ctx_t *c, int code);
int usb_bass_resolve(usb_ctx_t *c);

int usb_producer_start(usb_ctx_t *c);
void usb_producer_stop(usb_ctx_t *c);
int usb_producer_cmd(usb_ctx_t *c, usb_cmd_type_t type, uint32_t channel,
                     double seconds);

int iso_alloc(usb_ctx_t *c);
void iso_free(usb_ctx_t *c);
int iso_start_thread(usb_ctx_t *c);
void iso_stop_thread(usb_ctx_t *c);
int iso_submit_all(usb_ctx_t *c);
void iso_discard_all(usb_ctx_t *c);
uint32_t usb_crc32_update(uint32_t crc, const uint8_t *data, size_t len);

#endif /* CORIANDER_USB_INTERNAL_H */
