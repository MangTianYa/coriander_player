#include "uac.h"
#include "usb_exclusive.h"

#include <errno.h>
#include <string.h>
#include <sys/ioctl.h>
#include <linux/usbdevice_fs.h>

#define USB_DT_DEVICE 0x01
#define USB_DT_CONFIG 0x02
#define USB_DT_INTERFACE 0x04
#define USB_DT_ENDPOINT 0x05
#define USB_DT_CS_INTERFACE 0x24

#define USB_CLASS_AUDIO 0x01
#define USB_SUBCLASS_AUDIOCONTROL 0x01
#define USB_SUBCLASS_AUDIOSTREAMING 0x02

#define UAC_AC_HEADER 0x01
#define UAC_AC_FEATURE_UNIT 0x06
#define UAC_AC_CLOCK_SOURCE 0x0A
#define UAC_AC_CLOCK_SELECTOR 0x0B

#define UAC_AS_GENERAL 0x01
#define UAC_AS_FORMAT_TYPE 0x02

/* ------------------------------------------------------------------ */
/* helpers                                                             */
/* ------------------------------------------------------------------ */

static int usb_ctrl(int fd, uint8_t req_type, uint8_t req, uint16_t value,
                    uint16_t index, void *data, uint16_t len,
                    uint32_t timeout_ms) {
  struct usbdevfs_ctrltransfer ctrl;
  memset(&ctrl, 0, sizeof(ctrl));
  ctrl.bRequestType = req_type;
  ctrl.bRequest = req;
  ctrl.wValue = value;
  ctrl.wIndex = index;
  ctrl.wLength = len;
  ctrl.timeout = timeout_ms;
  ctrl.data = data;
  int r = ioctl(fd, USBDEVFS_CONTROL, &ctrl);
  if (r < 0) return -errno;
  return r;
}

static void add_rate(uac_alt_t *alt, uint32_t rate) {
  if (rate < 1000 || rate > 1536000) return;
  for (int i = 0; i < alt->rate_count; i++) {
    if (alt->rates[i] == rate) return;
  }
  if (alt->rate_count < UAC_MAX_RATES) {
    alt->rates[alt->rate_count++] = rate;
  }
}

/* ------------------------------------------------------------------ */
/* descriptor parsing                                                  */
/* ------------------------------------------------------------------ */

int uac_parse_config(const uint8_t *cfg, size_t len, uint8_t speed,
                     uac_profile_t *out) {
  if (!cfg || !out || len < 9) return USB_ERR_UNSUPPORTED_DEVICE;
  if (cfg[0] < 9 || cfg[1] != USB_DT_CONFIG) return USB_ERR_UNSUPPORTED_DEVICE;

  memset(out, 0, sizeof(*out));
  out->speed = speed;
  out->uac_version = 1;
  out->vol_res_256db = 1;

  size_t total = uac_rd16(cfg + 2);
  if (total < 9 || total > len) total = len;

  uint8_t cur_iface = 0xFF;
  uint8_t cur_alt = 0;
  uint8_t cur_class = 0;
  uint8_t cur_subclass = 0;

  uac_alt_t pending;
  int pending_active = 0;
  int pending_pcm = 0;
  int pending_dsd_raw = 0;
  int in_ac = 0;
  int in_as = 0;

  /* Clock topology (UAC2): a clock selector may point at a clock source. */
  struct {
    uint8_t id;
    uint8_t can_set_rate;
  } clocks[4];
  int clock_count = 0;
  uint8_t selector_id = 0;
  uint8_t selector_first_source = 0;
  int have_selector = 0;

  memset(&pending, 0, sizeof(pending));

#define COMMIT_PENDING()                                                       \
  do {                                                                         \
    if (pending_active && pending.ep_out != 0 && pending.channels > 0 &&       \
        pending.subslot_bytes > 0 && (pending_pcm || pending_dsd_raw) &&       \
        (pending.bit_resolution > 0 || pending_dsd_raw) &&                     \
        out->alt_count < UAC_MAX_ALTS) {                                       \
      pending.is_pcm = pending_pcm ? 1 : 0;                                    \
      pending.is_dsd_raw = pending_dsd_raw ? 1 : 0;                            \
      if (pending_dsd_raw && pending.bit_resolution == 0) {                    \
        pending.bit_resolution = 32;                                           \
      }                                                                        \
      out->alts[out->alt_count++] = pending;                                   \
    }                                                                          \
    memset(&pending, 0, sizeof(pending));                                      \
    pending_active = 0;                                                        \
    pending_pcm = 0;                                                           \
    pending_dsd_raw = 0;                                                       \
  } while (0)

  size_t pos = 0;
  while (pos + 2 <= total) {
    uint8_t blen = cfg[pos];
    uint8_t btype = cfg[pos + 1];
    if (blen < 2 || pos + blen > total) break;

    if (btype == USB_DT_INTERFACE && blen >= 9) {
      COMMIT_PENDING();
      cur_iface = cfg[pos + 2];
      cur_alt = cfg[pos + 3];
      cur_class = cfg[pos + 5];
      cur_subclass = cfg[pos + 6];
      in_ac = (cur_class == USB_CLASS_AUDIO &&
               cur_subclass == USB_SUBCLASS_AUDIOCONTROL);
      in_as = (cur_class == USB_CLASS_AUDIO &&
               cur_subclass == USB_SUBCLASS_AUDIOSTREAMING);
      if (in_ac && !out->ac_iface_set) {
        out->ac_iface = cur_iface;
        out->ac_iface_set = 1;
      }
      if (in_as) {
        pending_active = 1;
        pending.iface_num = cur_iface;
        pending.alt_setting = cur_alt;
        pending.txn_per_uframe = 1;
      }
    } else if (btype == USB_DT_CS_INTERFACE && blen >= 3) {
      uint8_t subtype = cfg[pos + 2];
      if (in_ac) {
        if (subtype == UAC_AC_HEADER && blen >= 5) {
          uint16_t bcd = uac_rd16(cfg + pos + 3);
          if (bcd >= 0x0200) out->uac_version = 2;
          else if (bcd >= 0x0100) out->uac_version = 1;
        } else if (subtype == UAC_AC_CLOCK_SOURCE && blen >= 8) {
          if (out->uac_version >= 2 && clock_count < 4) {
            clocks[clock_count].id = cfg[pos + 3];
            clocks[clock_count].can_set_rate = (cfg[pos + 5] & 0x01) ? 1 : 0;
            clock_count++;
          }
        } else if (subtype == UAC_AC_CLOCK_SELECTOR && blen >= 5) {
          if (out->uac_version >= 2 && !have_selector) {
            selector_id = cfg[pos + 3];
            uint8_t n = cfg[pos + 4];
            if (n >= 1 && blen >= (uint8_t)(5 + n)) {
              selector_first_source = cfg[pos + 5];
              have_selector = 1;
            }
          }
        } else if (subtype == UAC_AC_FEATURE_UNIT && blen >= 6) {
          uint8_t unit_id = cfg[pos + 3];
          uint8_t has_mute = 0, has_volume = 0;
          uint8_t vol_per_ch = 0, mute_per_ch = 0, vol_ch = 2;
          if (out->uac_version >= 2) {
            /* UAC2 Feature Unit: bmaControls[] are 4 bytes each, starting at
             * offset 5 (master = [0], ch1 = [1], ch2 = [2], ...).
             * D1..D0 = Mute (0x03 = RW), D3..D2 = Volume (0x0C = RW). */
            int num_ctrl = (blen >= 6) ? (int)((blen - 6) / 4) : 0;
            if (num_ctrl >= 1 && pos + 5 + 4 <= total) {
              uint32_t master = uac_rd32(cfg + pos + 5);
              if ((master & 0x03u) == 0x03u) has_mute = 1;
              if ((master & 0x0Cu) == 0x0Cu) has_volume = 1;
            }
            if ((!has_volume || !has_mute) && num_ctrl >= 2) {
              int ch_count = num_ctrl - 1;
              if (ch_count > 2) ch_count = 2;
              uint8_t ch_vol = 0, ch_mute = 0;
              for (int ch = 1; ch <= ch_count; ch++) {
                size_t off = pos + 5 + (size_t)ch * 4;
                if (off + 4 <= total) {
                  uint32_t ctrl = uac_rd32(cfg + off);
                  if ((ctrl & 0x0Cu) == 0x0Cu) ch_vol = 1;
                  if ((ctrl & 0x03u) == 0x03u) ch_mute = 1;
                }
              }
              if (!has_volume && ch_vol) {
                has_volume = 1;
                vol_per_ch = 1;
                vol_ch = (uint8_t)ch_count;
              }
              if (!has_mute && ch_mute) {
                has_mute = 1;
                mute_per_ch = 1;
              }
            }
          } else {
            uint8_t csize = cfg[pos + 5];
            if (csize >= 1 && blen >= (uint8_t)(6 + csize)) {
              uint8_t master = cfg[pos + 6];
              has_mute = (master & 0x01u) ? 1 : 0;
              has_volume = (master & 0x02u) ? 1 : 0;
              int num_ctrl = (int)((blen - 7) / csize);
              if ((!has_volume || !has_mute) && num_ctrl >= 2) {
                int ch_count = num_ctrl - 1;
                if (ch_count > 2) ch_count = 2;
                uint8_t ch_vol = 0, ch_mute = 0;
                for (int ch = 1; ch <= ch_count; ch++) {
                  size_t off = pos + 6 + (size_t)ch * csize;
                  if (off < pos + blen) {
                    uint8_t ctrl = cfg[off];
                    if (ctrl & 0x02u) ch_vol = 1;
                    if (ctrl & 0x01u) ch_mute = 1;
                  }
                }
                if (!has_volume && ch_vol) {
                  has_volume = 1;
                  vol_per_ch = 1;
                  vol_ch = (uint8_t)ch_count;
                }
                if (!has_mute && ch_mute) {
                  has_mute = 1;
                  mute_per_ch = 1;
                }
              }
            }
          }
          /* Prefer the first feature unit that exposes volume control. */
          if (has_volume && !out->has_volume) {
            out->fu_id = unit_id;
            out->has_volume = 1;
            out->has_mute = has_mute;
            out->vol_per_channel = vol_per_ch;
            out->mute_per_channel = mute_per_ch;
            out->vol_channels = vol_ch;
          } else if (out->fu_id == 0) {
            out->fu_id = unit_id;
            out->has_mute = has_mute;
            out->mute_per_channel = mute_per_ch;
            out->vol_channels = vol_ch;
          }
        }
      } else if (in_as) {
        if (subtype == UAC_AS_GENERAL && blen >= 7) {
          if (out->uac_version >= 2) {
            /* bTerminalLink, bmControls, bFormatType, bmFormats(4),
             * bNrChannels, bmChannelConfig(4) */
            uint8_t format_type = cfg[pos + 5];
            uint32_t formats = blen >= 10 ? uac_rd32(cfg + pos + 6) : 0x01;
            if (format_type == 1 && (formats & 0x00000001u)) pending_pcm = 1;
            if (format_type == 1 && (formats & 0x80000000u)) {
              /* UAC2 FORMAT_TYPE_I + RAW_DATA (bit 31): Native DSD alt setting */
              pending_dsd_raw = 1;
            }
            if (blen >= 11) pending.channels = cfg[pos + 10];
          } else {
            /* bTerminalLink, bDelay, wFormatTag */
            uint16_t tag = blen >= 7 ? uac_rd16(cfg + pos + 5) : 0;
            if (tag == 1) pending_pcm = 1;
          }
        } else if (subtype == UAC_AS_FORMAT_TYPE && blen >= 6) {
          /* UAC2 Type I format descriptor is only 6 bytes
           * (bLength, type, subtype, bFormatType, bSubslotSize, bBitResolution);
           * UAC1 version additionally carries channels + sample rates (>= 8). */
          if (out->uac_version >= 2) {
            /* bFormatType, bSubslotSize, bBitResolution */
            if (cfg[pos + 3] == 1 && blen >= 6) {
              pending.subslot_bytes = cfg[pos + 4];
              pending.bit_resolution = cfg[pos + 5];
            }
          } else {
            /* bFormatType, bNrChannels, bSubframeSize, bBitResolution,
             * bSamFreqType, tSamFreq[] */
            if (cfg[pos + 3] == 1 && blen >= 8) {
              pending.channels = cfg[pos + 4];
              pending.subslot_bytes = cfg[pos + 5];
              pending.bit_resolution = cfg[pos + 6];
              uint8_t n = cfg[pos + 7];
              if (n == 0 && blen >= 14) {
                uint32_t lo = uac_rd24(cfg + pos + 8);
                uint32_t hi = uac_rd24(cfg + pos + 11);
                add_rate(&pending, lo);
                add_rate(&pending, hi);
                static const uint32_t common[] = {32000, 44100, 48000, 88200,
                                                  96000, 176400, 192000};
                for (size_t k = 0; k < sizeof(common) / sizeof(common[0]);
                     k++) {
                  if (common[k] >= lo && common[k] <= hi) {
                    add_rate(&pending, common[k]);
                  }
                }
              } else if (n > 0 && blen >= (uint8_t)(8 + 3 * n)) {
                for (int i = 0; i < n && i < UAC_MAX_RATES; i++) {
                  add_rate(&pending, uac_rd24(cfg + pos + 8 + 3 * i));
                }
              }
            }
          }
        }
      }
    } else if (btype == USB_DT_ENDPOINT && blen >= 7) {
      uint8_t addr = cfg[pos + 2];
      uint8_t attrs = cfg[pos + 3];
      uint16_t maxp = uac_rd16(cfg + pos + 4);
      if (in_as && pending_active && ((attrs & 0x03) == 0x01)) {
        uint8_t sync = (attrs >> 2) & 0x03;
        uint8_t usage = (attrs >> 4) & 0x03;
        int dir_in = (addr & 0x80) != 0;
        if (usage == 0 && !dir_in) {
          pending.ep_out = addr;
          /* UAC sync type: 1=async 2=adaptive 3=synchronous -> 0/1/2 */
          pending.sync_type = (sync == 1) ? 0 : (sync == 2 ? 1 : 2);
          pending.max_packet_size = (uint32_t)(maxp & 0x07FF);
          pending.txn_per_uframe = 1;
          pending.out_interval = cfg[pos + 6];
          if (out->speed && maxp > 0) {
            uint8_t txn = (uint8_t)(((maxp >> 11) & 0x03) + 1);
            if (txn >= 1 && txn <= 3) pending.txn_per_uframe = txn;
          }
        } else if (usage == 1 && dir_in) {
          pending.ep_feedback = addr;
          pending.fb_interval = cfg[pos + 6];
        }
      }
    }

    pos += blen;
  }
  COMMIT_PENDING();
#undef COMMIT_PENDING

  /* Resolve the clock source that actually accepts SET_CUR frequency. */
  if (out->uac_version >= 2) {
    int resolved = -1;
    if (have_selector) {
      for (int i = 0; i < clock_count; i++) {
        if (clocks[i].id == selector_first_source) {
          resolved = i;
          break;
        }
      }
    }
    if (resolved < 0 && clock_count > 0) resolved = 0;
    if (resolved >= 0) {
      out->clock_id = clocks[resolved].id;
      out->clock_can_set_rate = clocks[resolved].can_set_rate;
    } else if (have_selector) {
      out->clock_id = selector_id;
      out->clock_can_set_rate = 0;
    }
  }

  if (out->alt_count == 0) return USB_ERR_UNSUPPORTED_DEVICE;
  return USB_OK;
}

int uac_match_format(const uac_profile_t *p, uint32_t rate, uint8_t channels,
                     uint8_t bits, int *alt_index, uint8_t *subslot) {
  if (!p || !alt_index || !subslot) return USB_ERR_UNSUPPORTED_FORMAT;
  if (rate == 0 || channels == 0 || channels > 2) {
    return USB_ERR_UNSUPPORTED_FORMAT;
  }
  if (bits <= 16) bits = 16;
  else if (bits <= 24) bits = 24;
  else bits = 32;

  int best = -1;
  int best_score = 0x7fffffff;
  uint8_t best_subslot = 0;

  for (int i = 0; i < p->alt_count; i++) {
    const uac_alt_t *a = &p->alts[i];
    if (a->ep_out == 0 || a->channels == 0 || !a->is_pcm) continue;
    int ch_ok = (a->channels == channels) ||
                (channels == 1 && a->channels == 2);
    if (!ch_ok) continue;
    if (a->bit_resolution < bits) continue;
    if (a->subslot_bytes != 2 && a->subslot_bytes != 3 &&
        a->subslot_bytes != 4) {
      continue;
    }
    int rate_ok = (a->rate_count == 0);
    for (int j = 0; j < a->rate_count; j++) {
      if (a->rates[j] == rate) {
        rate_ok = 1;
        break;
      }
    }
    if (!rate_ok) continue;

    /* Verify endpoint max packet bandwidth can carry this sample rate. */
    if (a->max_packet_size > 0) {
      uint8_t iv = a->out_interval > 0 ? a->out_interval : 1;
      int shift = iv - 1;
      uint32_t pkts_per_sec;
      if (p->speed) {
        if (shift > 12) shift = 12;
        pkts_per_sec = 8000u >> shift;
      } else {
        if (shift > 9) shift = 9;
        pkts_per_sec = 1000u >> shift;
      }
      if (pkts_per_sec < 1) pkts_per_sec = 1;
      uint64_t min_frames = ((uint64_t)rate + pkts_per_sec - 1u) / pkts_per_sec;
      uint64_t needed_bytes =
          min_frames * (uint64_t)a->channels * (uint64_t)a->subslot_bytes;
      uint64_t cap_bytes = (uint64_t)a->max_packet_size *
                           (uint64_t)(a->txn_per_uframe > 0 ? a->txn_per_uframe : 1);
      if (needed_bytes > cap_bytes) continue;
    }

    int score = (int)a->bit_resolution * 100 + (int)a->subslot_bytes * 10 +
                (a->channels != channels ? 1 : 0);
    if (score < best_score) {
      best_score = score;
      best = i;
      best_subslot = a->subslot_bytes;
    }
  }
  if (best < 0) return USB_ERR_UNSUPPORTED_FORMAT;
  *alt_index = best;
  *subslot = best_subslot;
  return USB_OK;
}

int uac_match_native_dsd(const uac_profile_t *p, uint32_t dsd_frame_rate,
                         uint8_t channels, int *alt_index, uint8_t *subslot) {
  if (!p || !alt_index || !subslot) return USB_ERR_UNSUPPORTED_FORMAT;
  if (dsd_frame_rate == 0 || channels == 0 || channels > 2) {
    return USB_ERR_UNSUPPORTED_FORMAT;
  }
  int best = -1;
  for (int i = 0; i < p->alt_count; i++) {
    const uac_alt_t *a = &p->alts[i];
    if (!a->is_dsd_raw || a->ep_out == 0 || a->channels == 0) continue;
    if (a->subslot_bytes != 4) continue;
    int ch_ok = (a->channels == channels) ||
                (channels == 1 && a->channels == 2);
    if (!ch_ok) continue;

    /* Check clock/alt rates if reported; UAC2 DACs expose clock_rates at
     * dsd_bit_rate / 32 (88.2k / 176.4k / 352.8k / 705.6k). */
    int rate_ok = 1;
    if (a->rate_count > 0) {
      rate_ok = 0;
      for (int j = 0; j < a->rate_count; j++) {
        if (a->rates[j] == dsd_frame_rate) {
          rate_ok = 1;
          break;
        }
      }
    } else if (p->clock_rate_count > 0) {
      rate_ok = 0;
      for (int j = 0; j < p->clock_rate_count; j++) {
        if (p->clock_rates[j] == dsd_frame_rate) {
          rate_ok = 1;
          break;
        }
      }
    }
    if (!rate_ok) continue;

    if (a->max_packet_size > 0) {
      uint8_t iv = a->out_interval > 0 ? a->out_interval : 1;
      int shift = iv - 1;
      uint32_t pkts_per_sec;
      if (p->speed) {
        if (shift > 12) shift = 12;
        pkts_per_sec = 8000u >> shift;
      } else {
        if (shift > 9) shift = 9;
        pkts_per_sec = 1000u >> shift;
      }
      if (pkts_per_sec < 1) pkts_per_sec = 1;
      uint64_t min_frames =
          ((uint64_t)dsd_frame_rate + pkts_per_sec - 1u) / pkts_per_sec;
      uint64_t needed_bytes = min_frames * (uint64_t)a->channels * 4u;
      uint64_t cap_bytes =
          (uint64_t)a->max_packet_size *
          (uint64_t)(a->txn_per_uframe > 0 ? a->txn_per_uframe : 1);
      if (needed_bytes > cap_bytes) continue;
    }

    best = i;
    break;
  }
  if (best < 0) return USB_ERR_UNSUPPORTED_FORMAT;
  *alt_index = best;
  *subslot = p->alts[best].subslot_bytes;
  return USB_OK;
}

/* ------------------------------------------------------------------ */
/* device I/O                                                          */
/* ------------------------------------------------------------------ */

int uac_read_descriptors(int fd, uint16_t *vid, uint16_t *pid, uint8_t *buf,
                         size_t buf_cap, size_t *out_len) {
  if (fd < 0 || !buf || !out_len || buf_cap < 9) return -1;

  uint8_t dev[18];
  memset(dev, 0, sizeof(dev));
  int r = usb_ctrl(fd, 0x80, 0x06, 0x0100, 0, dev, sizeof(dev), 1000);
  if (r < 0) return r;
  if (vid) *vid = uac_rd16(dev + 8);
  if (pid) *pid = uac_rd16(dev + 10);
  uint8_t num_cfgs = (r >= 18 && dev[17] > 0) ? dev[17] : 1;
  if (num_cfgs > 8) num_cfgs = 8;

  /* Scan configurations to find one containing a USB Audio interface (falls
   * back to config 0 if none matched or only 1 configuration exists). */
  int last_err = -1;
  for (uint8_t cfg_idx = 0; cfg_idx < num_cfgs; cfg_idx++) {
    uint16_t wval = (uint16_t)(0x0200u | cfg_idx);
    uint8_t hdr[9];
    memset(hdr, 0, sizeof(hdr));
    r = usb_ctrl(fd, 0x80, 0x06, wval, 0, hdr, sizeof(hdr), 1000);
    if (r < 9 || hdr[1] != USB_DT_CONFIG) {
      last_err = r < 0 ? r : -1;
      continue;
    }
    size_t total = uac_rd16(hdr + 2);
    if (total < 9) continue;
    if (total > buf_cap) total = buf_cap;

    memset(buf, 0, total);
    r = usb_ctrl(fd, 0x80, 0x06, wval, 0, buf, (uint16_t)total, 2000);
    if (r < 9) {
      last_err = r < 0 ? r : -1;
      continue;
    }
    *out_len = (size_t)r;
    if (num_cfgs == 1) return 0;

    /* Check if this configuration contains any Audio class interface. */
    size_t pos = 0;
    size_t len = (size_t)r;
    int has_audio = 0;
    while (pos + 2 <= len) {
      uint8_t blen = buf[pos];
      uint8_t btype = buf[pos + 1];
      if (blen < 2 || pos + blen > len) break;
      if (btype == USB_DT_INTERFACE && blen >= 9 &&
          buf[pos + 5] == USB_CLASS_AUDIO) {
        has_audio = 1;
        break;
      }
      pos += blen;
    }
    if (has_audio || cfg_idx == num_cfgs - 1) return 0;
  }
  return last_err;
}

int uac_get_speed(int fd, uint8_t *speed_hs) {
  if (!speed_hs) return -1;
  *speed_hs = 0;
  int r = ioctl(fd, USBDEVFS_GET_SPEED, 0);
  if (r < 0) return -1;
  /* enum usb_device_speed: 2=FULL, 3=HIGH, 5=SUPER, 6=SUPER_PLUS */
  if (r == 3 || r >= 5) {
    *speed_hs = 1;
  } else {
    *speed_hs = 0;
  }
  return 0;
}

int uac_set_interface_ioctl(int fd, uint8_t iface, uint8_t alt) {
  struct usbdevfs_setinterface si;
  si.interface = iface;
  si.altsetting = alt;
  int r = ioctl(fd, USBDEVFS_SETINTERFACE, &si);
  if (r < 0) return -errno;
  return 0;
}

int uac_set_rate(int fd, const uac_profile_t *p, const uac_alt_t *alt,
                 uint32_t rate) {
  if (!p || !alt) return -1;
  if (p->uac_version >= 2) {
    uint8_t data[4];
    data[0] = (uint8_t)(rate & 0xFF);
    data[1] = (uint8_t)((rate >> 8) & 0xFF);
    data[2] = (uint8_t)((rate >> 16) & 0xFF);
    data[3] = (uint8_t)((rate >> 24) & 0xFF);
    uint16_t index = (uint16_t)(((uint16_t)p->clock_id << 8) | p->ac_iface);
    int r = usb_ctrl(fd, 0x21, 0x01, 0x0100, index, data, sizeof(data), 1000);
    if (r < 0) return r;
    return 0;
  }
  uint8_t data[3];
  data[0] = (uint8_t)(rate & 0xFF);
  data[1] = (uint8_t)((rate >> 8) & 0xFF);
  data[2] = (uint8_t)((rate >> 16) & 0xFF);
  uint16_t index =
      (uint16_t)(((uint16_t)alt->ep_out << 8) | alt->iface_num);
  int r = usb_ctrl(fd, 0x22, 0x01, 0x0100, index, data, sizeof(data), 1000);
  if (r < 0) return r;
  return 0;
}

int uac_query_rates(int fd, uac_profile_t *p) {
  if (!p || p->uac_version < 2 || p->clock_id == 0) return -1;
  uint8_t buf[2 + UAC_MAX_RATES * 12];
  memset(buf, 0, sizeof(buf));
  uint16_t index = (uint16_t)(((uint16_t)p->clock_id << 8) | p->ac_iface);
  int r = usb_ctrl(fd, 0xA1, 0x02, 0x0100, index, buf, sizeof(buf), 1000);
  if (r < 2) return -1;
  int n = uac_rd16(buf);
  if (n <= 0) return -1;
  if (n > UAC_MAX_RATES) n = UAC_MAX_RATES;
  int count = 0;
  for (int i = 0; i < n; i++) {
    const uint8_t *q = buf + 2 + i * 12;
    if ((size_t)(q - buf + 12) > (size_t)r) break;
    uint32_t lo = uac_rd32(q);
    uint32_t hi = uac_rd32(q + 4);
    uint32_t res = uac_rd32(q + 8);
    if (res == 0) res = 1;
    if (hi < lo) continue;
    if (lo < 1000) lo = 1000;
    if (hi > 1536000) hi = 1536000;
    if ((uint64_t)(hi - lo) / res > 64) {
      /* Wide continuous range: expand to common audio sample rates. */
      static const uint32_t common[] = {8000,   11025,  16000,  22050,
                                        32000,  44100,  48000,  88200,
                                        96000,  176400, 192000, 352800,
                                        384000, 705600, 768000};
      for (size_t k = 0; k < sizeof(common) / sizeof(common[0]); k++) {
        if (common[k] >= lo && common[k] <= hi && count < UAC_MAX_RATES) {
          p->clock_rates[count++] = common[k];
        }
      }
    } else {
      for (uint64_t v = lo; v <= hi && count < UAC_MAX_RATES; v += res) {
        p->clock_rates[count++] = (uint32_t)v;
      }
    }
  }
  p->clock_rate_count = count;
  if (count == 0) return -1;
  for (int i = 0; i < p->alt_count; i++) {
    p->alts[i].rate_count = count;
    for (int j = 0; j < count; j++) {
      p->alts[i].rates[j] = p->clock_rates[j];
    }
  }
  return 0;
}

static int uac_query_volume_range_ch(int fd, uac_profile_t *p, uint8_t ch) {
  uint16_t index = (uint16_t)(((uint16_t)p->fu_id << 8) | p->ac_iface);
  uint16_t wval = (uint16_t)(0x0200u | ch);
  if (p->uac_version >= 2) {
    uint8_t buf[2 + 16 * 6];
    memset(buf, 0, sizeof(buf));
    int r = usb_ctrl(fd, 0xA1, 0x02, wval, index, buf, sizeof(buf), 1000);
    if (r < 8) return -1;
    int n = uac_rd16(buf);
    if (n <= 0) return -1;
    p->vol_min_256db = (int16_t)uac_rd16(buf + 2);
    p->vol_max_256db = (int16_t)uac_rd16(buf + 4);
    int16_t res = (int16_t)uac_rd16(buf + 6);
    p->vol_res_256db = res > 0 ? res : 1;
    return 0;
  }
  uint8_t v[2];
  memset(v, 0, sizeof(v));
  int r = usb_ctrl(fd, 0xA1, 0x82, wval, index, v, 2, 1000);
  if (r < 2) return -1;
  p->vol_min_256db = (int16_t)uac_rd16(v);
  r = usb_ctrl(fd, 0xA1, 0x83, wval, index, v, 2, 1000);
  if (r >= 2) p->vol_max_256db = (int16_t)uac_rd16(v);
  r = usb_ctrl(fd, 0xA1, 0x84, wval, index, v, 2, 1000);
  if (r >= 2) {
    int16_t res = (int16_t)uac_rd16(v);
    p->vol_res_256db = res > 0 ? res : 1;
  }
  return 0;
}

int uac_query_volume_range(int fd, uac_profile_t *p) {
  if (!p || p->fu_id == 0) return -1;
  p->vol_min_256db = 0;
  p->vol_max_256db = 0;
  p->vol_res_256db = 1;
  if (p->vol_per_channel) {
    return uac_query_volume_range_ch(fd, p, 1);
  }
  if (uac_query_volume_range_ch(fd, p, 0) == 0) return 0;
  /* Fallback: some DACs only expose per-channel (L/R) volume controls even
   * when descriptor parsing flagged master. */
  if (uac_query_volume_range_ch(fd, p, 1) == 0) {
    p->vol_per_channel = 1;
    if (p->vol_channels == 0) p->vol_channels = 2;
    return 0;
  }
  return -1;
}

int uac_get_volume(int fd, const uac_profile_t *p, int16_t *vol_256db) {
  if (!p || !vol_256db || p->fu_id == 0) return -1;
  uint16_t index = (uint16_t)(((uint16_t)p->fu_id << 8) | p->ac_iface);
  uint16_t wval = (uint16_t)(0x0200u | (p->vol_per_channel ? 1u : 0u));
  uint8_t v[2];
  memset(v, 0, sizeof(v));
  int r = usb_ctrl(fd, 0xA1, 0x01, wval, index, v, 2, 1000);
  if (r < 2) return -1;
  *vol_256db = (int16_t)uac_rd16(v);
  return 0;
}

int uac_set_volume(int fd, const uac_profile_t *p, int16_t vol_256db) {
  if (!p || p->fu_id == 0) return -1;
  uint16_t index = (uint16_t)(((uint16_t)p->fu_id << 8) | p->ac_iface);
  uint8_t v[2];
  v[0] = (uint8_t)((uint16_t)vol_256db & 0xFF);
  v[1] = (uint8_t)(((uint16_t)vol_256db >> 8) & 0xFF);
  if (p->vol_per_channel) {
    uint8_t chs = p->vol_channels > 0 ? p->vol_channels : 2;
    int last_err = 0;
    for (uint8_t ch = 1; ch <= chs; ch++) {
      int r = usb_ctrl(fd, 0x21, 0x01, (uint16_t)(0x0200u | ch), index, v, 2, 1000);
      if (r < 0) last_err = r;
    }
    return last_err;
  }
  int r = usb_ctrl(fd, 0x21, 0x01, 0x0200, index, v, 2, 1000);
  return r < 0 ? r : 0;
}

int uac_set_mute(int fd, const uac_profile_t *p, int mute) {
  if (!p || p->fu_id == 0) return -1;
  uint16_t index = (uint16_t)(((uint16_t)p->fu_id << 8) | p->ac_iface);
  uint8_t v = mute ? 1 : 0;
  if (p->mute_per_channel) {
    uint8_t chs = p->vol_channels > 0 ? p->vol_channels : 2;
    int last_err = 0;
    for (uint8_t ch = 1; ch <= chs; ch++) {
      int r = usb_ctrl(fd, 0x21, 0x01, (uint16_t)(0x0100u | ch), index, &v, 1, 1000);
      if (r < 0) last_err = r;
    }
    return last_err;
  }
  int r = usb_ctrl(fd, 0x21, 0x01, 0x0100, index, &v, 1, 1000);
  return r < 0 ? r : 0;
}
