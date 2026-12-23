#ifndef CORIANDER_DIRECT_PCM_H
#define CORIANDER_DIRECT_PCM_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Direct PCM encoding codes shared between C, Kotlin, and Dart. */
#define DIRECT_PCM_ENC_UNKNOWN    0
#define DIRECT_PCM_ENC_PCM_16     1
#define DIRECT_PCM_ENC_PCM_24     2
#define DIRECT_PCM_ENC_PCM_32     3
#define DIRECT_PCM_ENC_PCM_FLOAT  4

/* Error codes (0 = OK, negative = error). */
#define DIRECT_PCM_OK                  0
#define DIRECT_PCM_ERR_UNAVAILABLE    -1
#define DIRECT_PCM_ERR_INVALID_FORMAT -2
#define DIRECT_PCM_ERR_OPEN_FAILED    -3
#define DIRECT_PCM_ERR_NOT_OPEN       -4
#define DIRECT_PCM_ERR_SEEK_FAILED    -5
#define DIRECT_PCM_ERR_JNI            -6

/* Lifecycle (synchronous FFI entrypoints for Dart) */
int direct_pcm_is_available(void);
int direct_pcm_open(int32_t src_rate, int32_t src_chans, int32_t src_bits,
                    uint32_t bass_channel);
int direct_pcm_start(void);
int direct_pcm_pause(void);
int direct_pcm_seek(double seconds);
int direct_pcm_set_channel(uint32_t bass_channel);
void direct_pcm_close(void);

/* Lock-free atomic state queries */
int direct_pcm_is_started(void);
int direct_pcm_is_drained(void);
int direct_pcm_get_rate(void);
int direct_pcm_get_source_rate(void);
int direct_pcm_get_channels(void);
int direct_pcm_get_bit_depth(void);
int direct_pcm_get_encoding(void);
int direct_pcm_is_direct(void);
int direct_pcm_get_routing_revision(void);
int direct_pcm_get_session_id(void);
int direct_pcm_get_buffer_ms(void);
const char *direct_pcm_get_device_name(void);

#ifdef __cplusplus
}
#endif

#endif /* CORIANDER_DIRECT_PCM_H */
