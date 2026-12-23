/*
 * Coriander Player - Android USB exclusive (bit-perfect) output.
 *
 * Public C API exported by libcoriander_usb.so.  Dart calls these functions
 * through dart:ffi; the Kotlin side only owns the UsbDeviceConnection/fd and
 * invokes nativeCloseUsb() on shutdown.
 */
#ifndef CORIANDER_USB_EXCLUSIVE_H
#define CORIANDER_USB_EXCLUSIVE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Error codes (negative). Keep in sync with Dart usb_exclusive_format.dart */
#define USB_OK 0
#define USB_ERR_NO_DEVICE (-2001)
#define USB_ERR_NO_PERMISSION (-2002)
#define USB_ERR_OPEN_FAILED (-2003)
#define USB_ERR_CLAIM_FAILED (-2004)
#define USB_ERR_UNSUPPORTED_DEVICE (-2005)
#define USB_ERR_UNSUPPORTED_FORMAT (-2006)
#define USB_ERR_SET_RATE_FAILED (-2007)
#define USB_ERR_ALT_SETTING_FAILED (-2008)
#define USB_ERR_URB_SUBMIT (-2009)
#define USB_ERR_DISCONNECTED (-2010)
#define USB_ERR_NO_MEMORY (-2011)
#define USB_ERR_BUSY (-2012)
#define USB_ERR_LIB_UNAVAILABLE (-2013)
#define USB_ERR_NO_FD (-2014)

/* Engine states */
#define USB_STATE_CLOSED 0
#define USB_STATE_READY 1
#define USB_STATE_RUNNING 2
#define USB_STATE_PAUSED 3
#define USB_STATE_ERROR 4

/* DSD wire transport modes (configured before usb_open) */
#define USB_DSD_WIRE_NONE 0   /* Normal PCM (including DSD->PCM) */
#define USB_DSD_WIRE_DOP 1    /* DoP v1.1 (0x05 / 0xFA alternating marker) */
#define USB_DSD_WIRE_DCS 2    /* dCS DoP (0xAA fixed marker) */
#define USB_DSD_WIRE_NATIVE 3 /* Native DSD (UAC2 RAW_DATA 32-bit BE) */

/* Lifecycle */
int usb_open(int fd, int32_t src_rate, int32_t src_chans, int32_t src_bits,
             uint32_t bass_channel);
int usb_start(void);
int usb_pause(void);
int usb_seek(double seconds);
int usb_flush(void);
int usb_set_channel(uint32_t bass_channel);
void usb_close(void);
void usb_close_keep_volume(void);

/* State & status */
int usb_is_started(void);
int usb_is_drained(void);
int usb_get_state(void);
int usb_get_rate(void);
int usb_get_channels(void);
int usb_get_bit_depth(void);
int usb_get_last_error(void);
int usb_get_underruns(void);
int usb_get_overruns(void);
int usb_get_drop_frames(void);
int usb_get_dup_frames(void);
/* 当前环形缓冲区中待发送的 PCM 帧数（用于设置页「缓冲区水位」展示）。 */
int usb_get_buffered_frames(void);

/* Digital volume (0.0..1.0) applied in native with click-free ramping. */
void usb_set_gain(double gain);
/* Configure pre-open volume preference so usb_open applies the right hardware
 * or fallback digital volume BEFORE prefilling the ring buffer. */
void usb_set_open_volume_hint(int prefer_digital, double digital_gain,
                              double app_volume);

/* Configure DSD wire transport mode (USB_DSD_WIRE_*) and leading DSD silence
 * duration (ms) applied on the next usb_open / DSD track switch. */
void usb_set_dsd_config(int wire_mode, int silence_ms);
int usb_get_dsd_wire_mode(void);

/* DAC hardware volume (Feature Unit) */
int usb_has_hw_volume(void);
int usb_get_volume(void);
int usb_get_volume_min(void);
int usb_get_volume_max(void);
int usb_set_volume(int vol_256db);
int usb_set_mute(int mute);

/* Bit-perfect self test */
void usb_enable_pcm_crc(int enable);
uint32_t usb_get_pcm_crc(void);
uint64_t usb_get_pcm_bytes(void);

/* Device info (after usb_open succeeds) */
uint16_t usb_get_vid(void);
uint16_t usb_get_pid(void);
const char *usb_get_name(void);

#ifdef __ANDROID__
void JNI_usb_native_close(void);
#endif

#ifdef __cplusplus
}
#endif

#endif /* CORIANDER_USB_EXCLUSIVE_H */
