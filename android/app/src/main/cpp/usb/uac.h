/*
 * UAC 1.0 / 2.0 descriptor parser and control-request helpers.
 * Pure descriptor parsing (uac_parse_config / uac_match_format) does not touch
 * any fd and can be unit-tested on device or host.
 */
#ifndef CORIANDER_UAC_H
#define CORIANDER_UAC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define UAC_MAX_ALTS 12
#define UAC_MAX_RATES 16

typedef struct {
  uint8_t alt_setting;
  uint8_t iface_num;
  uint8_t ep_out;          /* OUT endpoint address (0 = none) */
  uint8_t ep_feedback;     /* explicit feedback IN endpoint address (0 = none) */
  uint8_t sync_type;       /* 0=async 1=adaptive 2=sync */
  uint8_t subslot_bytes;   /* 2/3/4 */
  uint8_t bit_resolution;  /* 16/24/32 */
  uint8_t is_pcm;          /* 1 = supports PCM (UAC1 tag 1 / UAC2 bit 0) */
  uint8_t is_dsd_raw;      /* 1 = UAC2 RAW_DATA alt setting (Native DSD) */
  uint8_t channels;
  uint32_t max_packet_size; /* per transaction, <= 1024 */
  uint8_t txn_per_uframe;   /* HS high-bandwidth transactions 1..3 */
  uint8_t out_interval;     /* bInterval of OUT endpoint */
  uint8_t fb_interval;      /* bInterval of feedback endpoint */
  uint32_t rates[UAC_MAX_RATES];
  int rate_count;
} uac_alt_t;

typedef struct {
  uint16_t vid;
  uint16_t pid;
  char name[64];
  uint8_t uac_version;     /* 1 or 2 */
  uint8_t speed;           /* 0=Full-Speed, 1=High-Speed */
  uint8_t ac_iface;
  uint8_t ac_iface_set;
  uint8_t clock_id;
  uint8_t clock_can_set_rate;
  uint8_t fu_id;
  uint8_t has_mute;
  uint8_t has_volume;
  uint8_t vol_per_channel; /* 1 if volume uses L/R channels (1,2) instead of master (0) */
  uint8_t mute_per_channel;/* 1 if mute uses L/R channels (1,2) instead of master (0) */
  uint8_t vol_channels;    /* number of logical channels for per-channel control */
  int16_t vol_min_256db;
  int16_t vol_max_256db;
  int16_t vol_res_256db;
  uac_alt_t alts[UAC_MAX_ALTS];
  int alt_count;
  uint32_t clock_rates[UAC_MAX_RATES];
  int clock_rate_count;
  int cur_alt;
  uint32_t cur_rate;
  uint8_t cur_subslot;
  uint8_t cur_bits;
  uint8_t cur_channels;
} uac_profile_t;

/* Descriptor parsing (pure).  cfg points at the configuration descriptor
 * (wTotalLength bytes).  speed: 0 = Full-Speed, 1 = High-Speed.
 * Returns 0 (USB_OK) on success. */
int uac_parse_config(const uint8_t *cfg, size_t len, uint8_t speed,
                     uac_profile_t *out);

/* Select the alt setting that can carry the source format bit-perfectly.
 * Returns 0 and writes *alt_index / *subslot, or USB_ERR_UNSUPPORTED_FORMAT. */
int uac_match_format(const uac_profile_t *p, uint32_t rate, uint8_t channels,
                     uint8_t bits, int *alt_index, uint8_t *subslot);

/* Select a UAC2 RAW_DATA alt setting for Native DSD (32-bit BE packets). */
int uac_match_native_dsd(const uac_profile_t *p, uint32_t dsd_frame_rate,
                         uint8_t channels, int *alt_index, uint8_t *subslot);

/* ---- Device I/O (usbfs ioctls, needs an opened fd) ---- */

int uac_read_descriptors(int fd, uint16_t *vid, uint16_t *pid, uint8_t *buf,
                         size_t buf_cap, size_t *out_len);

/* Query device speed: 1 = High-Speed, 0 = Full-Speed, -1 on failure. */
int uac_get_speed(int fd, uint8_t *speed_hs);

int uac_set_interface_ioctl(int fd, uint8_t iface, uint8_t alt);

int uac_set_rate(int fd, const uac_profile_t *p, const uac_alt_t *alt,
                 uint32_t rate);

/* Query supported sample rates (UAC2 clock source RANGE) into profile. */
int uac_query_rates(int fd, uac_profile_t *p);

/* Query Feature Unit volume range (1/256 dB units). */
int uac_query_volume_range(int fd, uac_profile_t *p);

int uac_get_volume(int fd, const uac_profile_t *p, int16_t *vol_256db);
int uac_set_volume(int fd, const uac_profile_t *p, int16_t vol_256db);
int uac_set_mute(int fd, const uac_profile_t *p, int mute);

/* Endian helpers (also used by tests) */
static inline uint16_t uac_rd16(const uint8_t *p) {
  return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static inline uint32_t uac_rd24(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16);
}

static inline uint32_t uac_rd32(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) |
         ((uint32_t)p[3] << 24);
}

#ifdef __cplusplus
}
#endif

#endif /* CORIANDER_UAC_H */
