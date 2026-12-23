/*
 * Android Direct PCM (AudioTrack) native JNI bridge & BASS decoder helper.
 *
 * Compiled into libcoriander_usb.so alongside the USB exclusive engine.
 * - Dart invokes direct_pcm_* synchronously via dart:ffi (mirroring usb_*).
 * - State queries (started / drained / negotiated rate / bit depth / direct)
 *   read lock-free C atomics updated by Kotlin's DirectPcmEngine so 50ms UI
 *   polling never crosses JNI.
 * - Kotlin's urgent-audio thread calls nativeBassDecode / nativeBassSeek to
 *   pull float PCM from BASS (BASS_STREAM_DECODE | BASS_SAMPLE_FLOAT) and pack
 *   directly into PCM_16 / PCM_24_PACKED / PCM_32 / PCM_FLOAT without extra
 *   heap allocations.
 */
#include "direct_pcm.h"

#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef __ANDROID__
#include <android/log.h>
#include <jni.h>
#define DP_LOG_TAG "CorianderDirectPcm"
#define DP_LOGW(...) __android_log_print(ANDROID_LOG_WARN, DP_LOG_TAG, __VA_ARGS__)
#define DP_LOGE(...) __android_log_print(ANDROID_LOG_ERROR, DP_LOG_TAG, __VA_ARGS__)
#else
#define DP_LOGW(...) ((void)0)
#define DP_LOGE(...) ((void)0)
#endif

/* BASS flags */
#define DP_BASS_DATA_FLOAT 0x40000000u
#define DP_BASS_POS_BYTE   0u

typedef uint32_t (*dp_bass_get_data_fn)(uint32_t, void *, uint32_t);
typedef int (*dp_bass_set_pos_fn)(uint32_t, uint64_t, uint32_t);
typedef uint64_t (*dp_bass_sec2bytes_fn)(uint32_t, double);
typedef int (*dp_bass_is_active_fn)(uint32_t);

static pthread_mutex_t g_dp_bass_lock = PTHREAD_MUTEX_INITIALIZER;
static dp_bass_get_data_fn g_dp_bass_get_data = NULL;
static dp_bass_set_pos_fn g_dp_bass_set_pos = NULL;
static dp_bass_sec2bytes_fn g_dp_bass_sec2bytes = NULL;
static dp_bass_is_active_fn g_dp_bass_is_active = NULL;

/* Reusable decode scratch buffer (owned solely by the DirectPcm audio thread). */
static float *g_dp_float_buf = NULL;
static size_t g_dp_float_cap = 0;

/* Lock-free state mirrors updated by Kotlin DirectPcmEngine. */
static _Atomic int g_dp_available = 0;
static _Atomic int g_dp_started = 0;
static _Atomic int g_dp_drained = 0;
static _Atomic int g_dp_rate = 0;
static _Atomic int g_dp_source_rate = 0;
static _Atomic int g_dp_channels = 0;
static _Atomic int g_dp_bits = 0;
static _Atomic int g_dp_encoding = DIRECT_PCM_ENC_UNKNOWN;
static _Atomic int g_dp_is_direct = 0;
static _Atomic int g_dp_routing_rev = 0;
static _Atomic int g_dp_session_id = 0;
static _Atomic int g_dp_buffer_ms = 0;

static pthread_mutex_t g_dp_name_lock = PTHREAD_MUTEX_INITIALIZER;
static char g_dp_device_name[128] = "";

#ifdef __ANDROID__
static pthread_mutex_t g_dp_jni_lock = PTHREAD_MUTEX_INITIALIZER;
static JavaVM *g_dp_jvm = NULL;
static jclass g_dp_cls = NULL;
static jmethodID g_mid_open = NULL;
static jmethodID g_mid_start = NULL;
static jmethodID g_mid_pause = NULL;
static jmethodID g_mid_seek = NULL;
static jmethodID g_mid_set_channel = NULL;
static jmethodID g_mid_close = NULL;

static JNIEnv *dp_attach_jni(int *did_attach) {
  *did_attach = 0;
  if (!g_dp_jvm) return NULL;
  JNIEnv *env = NULL;
  jint r = (*g_dp_jvm)->GetEnv(g_dp_jvm, (void **)&env, JNI_VERSION_1_6);
  if (r == JNI_OK) return env;
  if (r == JNI_EDETACHED) {
    if ((*g_dp_jvm)->AttachCurrentThread(g_dp_jvm, &env, NULL) == JNI_OK) {
      *did_attach = 1;
      return env;
    }
  }
  return NULL;
}

static void dp_detach_jni(int did_attach) {
  if (did_attach && g_dp_jvm) {
    (*g_dp_jvm)->DetachCurrentThread(g_dp_jvm);
  }
}

static int dp_clear_exception(JNIEnv *env) {
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return 1;
  }
  return 0;
}
#endif

static int dp_bass_resolve(void) {
  pthread_mutex_lock(&g_dp_bass_lock);
  if (g_dp_bass_get_data && g_dp_bass_set_pos && g_dp_bass_sec2bytes) {
    pthread_mutex_unlock(&g_dp_bass_lock);
    return 0;
  }
  void *h = dlopen("libbass.so", RTLD_NOW | RTLD_NOLOAD);
  if (!h) h = dlopen("libbass.so", RTLD_NOW);
  if (!h) {
    DP_LOGE("dlopen libbass.so failed: %s", dlerror());
    pthread_mutex_unlock(&g_dp_bass_lock);
    return -1;
  }
  g_dp_bass_get_data =
      (dp_bass_get_data_fn)dlsym(h, "BASS_ChannelGetData");
  g_dp_bass_set_pos =
      (dp_bass_set_pos_fn)dlsym(h, "BASS_ChannelSetPosition");
  g_dp_bass_sec2bytes =
      (dp_bass_sec2bytes_fn)dlsym(h, "BASS_ChannelSeconds2Bytes");
  g_dp_bass_is_active =
      (dp_bass_is_active_fn)dlsym(h, "BASS_ChannelIsActive");
  int ok = (g_dp_bass_get_data && g_dp_bass_set_pos && g_dp_bass_sec2bytes)
               ? 0
               : -1;
  if (ok != 0) {
    DP_LOGE("dlsym BASS functions failed");
  }
  pthread_mutex_unlock(&g_dp_bass_lock);
  return ok;
}

static inline void dp_pack_sample(uint8_t *dst, float f, int encoding) {
  if (encoding == DIRECT_PCM_ENC_PCM_FLOAT) {
    /* Clamp extreme out-of-range float peaks while preserving bit-transparent
     * values within [-1.0, 1.0]. */
    if (!(f == f)) f = 0.0f;
    memcpy(dst, &f, 4);
    return;
  }
  if (!(f == f)) f = 0.0f;
  if (f > 1.0f) f = 1.0f;
  else if (f < -1.0f) f = -1.0f;

  if (encoding == DIRECT_PCM_ENC_PCM_16) {
    int64_t v = llrint((double)f * 32768.0);
    if (v > 32767LL) v = 32767LL;
    if (v < -32768LL) v = -32768LL;
    uint16_t s = (uint16_t)(int16_t)v;
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
  } else if (encoding == DIRECT_PCM_ENC_PCM_24) {
    int64_t v = llrint((double)f * 8388608.0);
    if (v > 8388607LL) v = 8388607LL;
    if (v < -8388608LL) v = -8388608LL;
    uint32_t s = (uint32_t)(int32_t)v;
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
    dst[2] = (uint8_t)((s >> 16) & 0xFFu);
  } else {
    /* DIRECT_PCM_ENC_PCM_32 */
    int64_t v = llrint((double)f * 2147483648.0);
    if (v > 2147483647LL) v = 2147483647LL;
    if (v < -2147483648LL) v = -2147483648LL;
    uint32_t s = (uint32_t)(int32_t)v;
    dst[0] = (uint8_t)(s & 0xFFu);
    dst[1] = (uint8_t)((s >> 8) & 0xFFu);
    dst[2] = (uint8_t)((s >> 16) & 0xFFu);
    dst[3] = (uint8_t)((s >> 24) & 0xFFu);
  }
}

/* ------------------------------------------------------------------ */
/* Public C ABI (called by Dart via dart:ffi)                          */
/* ------------------------------------------------------------------ */

int direct_pcm_is_available(void) {
  return atomic_load(&g_dp_available);
}

int direct_pcm_open(int32_t src_rate, int32_t src_chans, int32_t src_bits,
                    uint32_t bass_channel) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return DIRECT_PCM_ERR_UNAVAILABLE;
  if (dp_bass_resolve() != 0) return DIRECT_PCM_ERR_UNAVAILABLE;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (!env || !g_dp_cls || !g_mid_open) {
    dp_detach_jni(did_attach);
    return DIRECT_PCM_ERR_JNI;
  }
  jint r = (*env)->CallStaticIntMethod(
      env, g_dp_cls, g_mid_open, (jint)src_rate, (jint)src_chans,
      (jint)src_bits, (jint)bass_channel);
  if (dp_clear_exception(env)) r = DIRECT_PCM_ERR_JNI;
  dp_detach_jni(did_attach);
  return (int)r;
#else
  (void)src_rate;
  (void)src_chans;
  (void)src_bits;
  (void)bass_channel;
  return DIRECT_PCM_ERR_UNAVAILABLE;
#endif
}

int direct_pcm_start(void) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return DIRECT_PCM_ERR_UNAVAILABLE;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (!env || !g_dp_cls || !g_mid_start) {
    dp_detach_jni(did_attach);
    return DIRECT_PCM_ERR_JNI;
  }
  jint r = (*env)->CallStaticIntMethod(env, g_dp_cls, g_mid_start);
  if (dp_clear_exception(env)) r = DIRECT_PCM_ERR_JNI;
  dp_detach_jni(did_attach);
  return (int)r;
#else
  return DIRECT_PCM_ERR_UNAVAILABLE;
#endif
}

int direct_pcm_pause(void) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return DIRECT_PCM_ERR_UNAVAILABLE;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (!env || !g_dp_cls || !g_mid_pause) {
    dp_detach_jni(did_attach);
    return DIRECT_PCM_ERR_JNI;
  }
  jint r = (*env)->CallStaticIntMethod(env, g_dp_cls, g_mid_pause);
  if (dp_clear_exception(env)) r = DIRECT_PCM_ERR_JNI;
  dp_detach_jni(did_attach);
  return (int)r;
#else
  return DIRECT_PCM_ERR_UNAVAILABLE;
#endif
}

int direct_pcm_seek(double seconds) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return DIRECT_PCM_ERR_UNAVAILABLE;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (!env || !g_dp_cls || !g_mid_seek) {
    dp_detach_jni(did_attach);
    return DIRECT_PCM_ERR_JNI;
  }
  jint r = (*env)->CallStaticIntMethod(env, g_dp_cls, g_mid_seek,
                                       (jdouble)seconds);
  if (dp_clear_exception(env)) r = DIRECT_PCM_ERR_JNI;
  dp_detach_jni(did_attach);
  return (int)r;
#else
  (void)seconds;
  return DIRECT_PCM_ERR_UNAVAILABLE;
#endif
}

int direct_pcm_set_channel(uint32_t bass_channel) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return DIRECT_PCM_ERR_UNAVAILABLE;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (!env || !g_dp_cls || !g_mid_set_channel) {
    dp_detach_jni(did_attach);
    return DIRECT_PCM_ERR_JNI;
  }
  jint r = (*env)->CallStaticIntMethod(env, g_dp_cls, g_mid_set_channel,
                                       (jint)bass_channel);
  if (dp_clear_exception(env)) r = DIRECT_PCM_ERR_JNI;
  dp_detach_jni(did_attach);
  return (int)r;
#else
  (void)bass_channel;
  return DIRECT_PCM_ERR_UNAVAILABLE;
#endif
}

void direct_pcm_close(void) {
#ifdef __ANDROID__
  if (!atomic_load(&g_dp_available)) return;
  int did_attach = 0;
  JNIEnv *env = dp_attach_jni(&did_attach);
  if (env && g_dp_cls && g_mid_close) {
    (*env)->CallStaticVoidMethod(env, g_dp_cls, g_mid_close);
    dp_clear_exception(env);
  }
  dp_detach_jni(did_attach);
#endif
}

int direct_pcm_is_started(void) { return atomic_load(&g_dp_started); }
int direct_pcm_is_drained(void) { return atomic_load(&g_dp_drained); }
int direct_pcm_get_rate(void) { return atomic_load(&g_dp_rate); }
int direct_pcm_get_source_rate(void) { return atomic_load(&g_dp_source_rate); }
int direct_pcm_get_channels(void) { return atomic_load(&g_dp_channels); }
int direct_pcm_get_bit_depth(void) { return atomic_load(&g_dp_bits); }
int direct_pcm_get_encoding(void) { return atomic_load(&g_dp_encoding); }
int direct_pcm_is_direct(void) { return atomic_load(&g_dp_is_direct); }
int direct_pcm_get_routing_revision(void) {
  return atomic_load(&g_dp_routing_rev);
}
int direct_pcm_get_session_id(void) { return atomic_load(&g_dp_session_id); }
int direct_pcm_get_buffer_ms(void) { return atomic_load(&g_dp_buffer_ms); }

const char *direct_pcm_get_device_name(void) {
  return g_dp_device_name;
}

/* ------------------------------------------------------------------ */
/* JNI entrypoints (called by Kotlin DirectPcmEngine)                  */
/* ------------------------------------------------------------------ */

#ifdef __ANDROID__
JNIEXPORT jint JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeRegisterClass(
    JNIEnv *env, jobject thiz) {
  pthread_mutex_lock(&g_dp_jni_lock);
  if ((*env)->GetJavaVM(env, &g_dp_jvm) != JNI_OK) {
    pthread_mutex_unlock(&g_dp_jni_lock);
    return -1;
  }
  jclass local_cls = (*env)->GetObjectClass(env, thiz);
  if (!local_cls) {
    pthread_mutex_unlock(&g_dp_jni_lock);
    return -1;
  }
  if (g_dp_cls) {
    (*env)->DeleteGlobalRef(env, g_dp_cls);
    g_dp_cls = NULL;
  }
  g_dp_cls = (jclass)(*env)->NewGlobalRef(env, local_cls);
  (*env)->DeleteLocalRef(env, local_cls);
  if (!g_dp_cls) {
    pthread_mutex_unlock(&g_dp_jni_lock);
    return -1;
  }
  g_mid_open = (*env)->GetStaticMethodID(env, g_dp_cls, "open", "(IIII)I");
  g_mid_start = (*env)->GetStaticMethodID(env, g_dp_cls, "start", "()I");
  g_mid_pause = (*env)->GetStaticMethodID(env, g_dp_cls, "pause", "()I");
  g_mid_seek = (*env)->GetStaticMethodID(env, g_dp_cls, "seek", "(D)I");
  g_mid_set_channel =
      (*env)->GetStaticMethodID(env, g_dp_cls, "setChannel", "(I)I");
  g_mid_close = (*env)->GetStaticMethodID(env, g_dp_cls, "close", "()V");
  if (dp_clear_exception(env) || !g_mid_open || !g_mid_start || !g_mid_pause ||
      !g_mid_seek || !g_mid_set_channel || !g_mid_close) {
    DP_LOGE("failed to resolve DirectPcmEngine static methods");
    (*env)->DeleteGlobalRef(env, g_dp_cls);
    g_dp_cls = NULL;
    atomic_store(&g_dp_available, 0);
    pthread_mutex_unlock(&g_dp_jni_lock);
    return -1;
  }
  atomic_store(&g_dp_available, 1);
  pthread_mutex_unlock(&g_dp_jni_lock);
  return 0;
}

JNIEXPORT void JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeUpdateState(
    JNIEnv *env, jobject thiz, jint started, jint drained, jint rate,
    jint sourceRate, jint channels, jint bits, jint encoding, jint isDirect,
    jint routingRev, jint sessionId, jint bufferMs, jstring deviceName) {
  (void)thiz;
  atomic_store(&g_dp_started, started ? 1 : 0);
  atomic_store(&g_dp_drained, drained ? 1 : 0);
  atomic_store(&g_dp_rate, (int)rate);
  atomic_store(&g_dp_source_rate, (int)sourceRate);
  atomic_store(&g_dp_channels, (int)channels);
  atomic_store(&g_dp_bits, (int)bits);
  atomic_store(&g_dp_encoding, (int)encoding);
  atomic_store(&g_dp_is_direct, isDirect ? 1 : 0);
  atomic_store(&g_dp_routing_rev, (int)routingRev);
  atomic_store(&g_dp_session_id, (int)sessionId);
  atomic_store(&g_dp_buffer_ms, (int)bufferMs);

  pthread_mutex_lock(&g_dp_name_lock);
  if (deviceName != NULL) {
    const char *utf = (*env)->GetStringUTFChars(env, deviceName, NULL);
    if (utf) {
      size_t n = strlen(utf);
      if (n >= sizeof(g_dp_device_name)) n = sizeof(g_dp_device_name) - 1;
      memcpy(g_dp_device_name, utf, n);
      g_dp_device_name[n] = '\0';
      (*env)->ReleaseStringUTFChars(env, deviceName, utf);
    }
  } else {
    g_dp_device_name[0] = '\0';
  }
  pthread_mutex_unlock(&g_dp_name_lock);
}

JNIEXPORT void JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeUpdateBufferMs(
    JNIEnv *env, jobject thiz, jint bufferMs) {
  (void)env;
  (void)thiz;
  atomic_store(&g_dp_buffer_ms, (int)bufferMs);
}

/*
 * Pulls up to `maxFrames` from BASS decoding channel (as float32) and packs
 * into `outBytes` using `encoding` (1=PCM16, 2=PCM24, 3=PCM32, 4=FLOAT).
 * Returns byte count written to `outBytes` (>0), 0 on momentary empty/stall,
 * or -1 on EOF / error.
 */
JNIEXPORT jint JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeBassDecode(
    JNIEnv *env, jobject thiz, jint channel, jbyteArray outBytes,
    jint encoding, jint channels, jint maxFrames) {
  (void)thiz;
  if (channel == 0 || !outBytes || channels <= 0 || maxFrames <= 0) return -1;
  if (dp_bass_resolve() != 0 || !g_dp_bass_get_data) return -1;

  int bytes_per_sample = 2;
  if (encoding == DIRECT_PCM_ENC_PCM_24) bytes_per_sample = 3;
  else if (encoding == DIRECT_PCM_ENC_PCM_32 ||
           encoding == DIRECT_PCM_ENC_PCM_FLOAT) {
    bytes_per_sample = 4;
  }

  size_t total_samples = (size_t)maxFrames * (size_t)channels;
  size_t float_bytes = total_samples * sizeof(float);
  size_t out_need = total_samples * (size_t)bytes_per_sample;
  jsize arr_len = (*env)->GetArrayLength(env, outBytes);
  if ((size_t)arr_len < out_need) {
    maxFrames = (int)((size_t)arr_len / ((size_t)channels * (size_t)bytes_per_sample));
    if (maxFrames <= 0) return -1;
    total_samples = (size_t)maxFrames * (size_t)channels;
    float_bytes = total_samples * sizeof(float);
  }

  if (total_samples > g_dp_float_cap) {
    float *nb = (float *)realloc(g_dp_float_buf, float_bytes);
    if (!nb) return -1;
    g_dp_float_buf = nb;
    g_dp_float_cap = total_samples;
  }

  uint32_t got = g_dp_bass_get_data(
      (uint32_t)channel, g_dp_float_buf,
      (uint32_t)float_bytes | DP_BASS_DATA_FLOAT);
  if (got == 0xFFFFFFFFu) {
    return -1;
  }
  if (got == 0) {
    if (g_dp_bass_is_active && g_dp_bass_is_active((uint32_t)channel) == 0) {
      return -1;
    }
    return 0;
  }

  size_t got_samples = got / sizeof(float);
  size_t got_frames = got_samples / (size_t)channels;
  if (got_frames == 0) return 0;
  got_samples = got_frames * (size_t)channels;
  size_t out_len = got_samples * (size_t)bytes_per_sample;

  jbyte *dst_ptr = (*env)->GetPrimitiveArrayCritical(env, outBytes, NULL);
  if (!dst_ptr) return -1;

  uint8_t *dst = (uint8_t *)dst_ptr;
  if (encoding == DIRECT_PCM_ENC_PCM_FLOAT) {
    memcpy(dst, g_dp_float_buf, out_len);
  } else {
    for (size_t i = 0; i < got_samples; i++) {
      dp_pack_sample(dst + i * (size_t)bytes_per_sample, g_dp_float_buf[i],
                     encoding);
    }
  }

  (*env)->ReleasePrimitiveArrayCritical(env, outBytes, dst_ptr, 0);
  return (jint)out_len;
}

/*
 * Pulls up to `maxFrames` from BASS decoding channel directly as 32-bit IEEE
 * float samples into `outFloats` (for AudioTrack.write(float[], ...) with
 * AudioFormat.ENCODING_PCM_FLOAT).
 * Returns float sample count written (>0), 0 on momentary empty/stall,
 * or -1 on EOF / error.
 */
JNIEXPORT jint JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeBassDecodeFloat(
    JNIEnv *env, jobject thiz, jint channel, jfloatArray outFloats,
    jint channels, jint maxFrames) {
  (void)thiz;
  if (channel == 0 || !outFloats || channels <= 0 || maxFrames <= 0) return -1;
  if (dp_bass_resolve() != 0 || !g_dp_bass_get_data) return -1;

  size_t total_samples = (size_t)maxFrames * (size_t)channels;
  jsize arr_len = (*env)->GetArrayLength(env, outFloats);
  if ((size_t)arr_len < total_samples) {
    maxFrames = (int)((size_t)arr_len / (size_t)channels);
    if (maxFrames <= 0) return -1;
    total_samples = (size_t)maxFrames * (size_t)channels;
  }
  size_t float_bytes = total_samples * sizeof(float);

  if (total_samples > g_dp_float_cap) {
    float *nb = (float *)realloc(g_dp_float_buf, float_bytes);
    if (!nb) return -1;
    g_dp_float_buf = nb;
    g_dp_float_cap = total_samples;
  }

  uint32_t got = g_dp_bass_get_data(
      (uint32_t)channel, g_dp_float_buf,
      (uint32_t)float_bytes | DP_BASS_DATA_FLOAT);
  if (got == 0xFFFFFFFFu) {
    return -1;
  }
  if (got == 0) {
    if (g_dp_bass_is_active && g_dp_bass_is_active((uint32_t)channel) == 0) {
      return -1;
    }
    return 0;
  }

  size_t got_samples = got / sizeof(float);
  size_t got_frames = got_samples / (size_t)channels;
  if (got_frames == 0) return 0;
  got_samples = got_frames * (size_t)channels;

  for (size_t i = 0; i < got_samples; i++) {
    float f = g_dp_float_buf[i];
    if (!(f == f)) g_dp_float_buf[i] = 0.0f;
  }

  jfloat *dst_ptr = (*env)->GetPrimitiveArrayCritical(env, outFloats, NULL);
  if (!dst_ptr) return -1;
  memcpy(dst_ptr, g_dp_float_buf, got_samples * sizeof(float));
  (*env)->ReleasePrimitiveArrayCritical(env, outFloats, dst_ptr, 0);
  return (jint)got_samples;
}

JNIEXPORT jint JNICALL
Java_com_mangtianya_coriander_1player_DirectPcmEngine_nativeBassSeek(
    JNIEnv *env, jobject thiz, jint channel, jdouble seconds) {
  (void)env;
  (void)thiz;
  if (channel == 0) return DIRECT_PCM_ERR_NOT_OPEN;
  if (dp_bass_resolve() != 0 || !g_dp_bass_set_pos || !g_dp_bass_sec2bytes) {
    return DIRECT_PCM_ERR_UNAVAILABLE;
  }
  double target = (seconds >= 0.0 && isfinite(seconds)) ? seconds : 0.0;
  uint64_t pos = g_dp_bass_sec2bytes((uint32_t)channel, target);
  if (g_dp_bass_set_pos((uint32_t)channel, pos, DP_BASS_POS_BYTE) != 0) {
    return DIRECT_PCM_OK;
  }
  if (target > 0.3) {
    double retry = target - 0.25;
    if (retry < 0.0) retry = 0.0;
    pos = g_dp_bass_sec2bytes((uint32_t)channel, retry);
    if (g_dp_bass_set_pos((uint32_t)channel, pos, DP_BASS_POS_BYTE) != 0) {
      return DIRECT_PCM_OK;
    }
  }
  return DIRECT_PCM_ERR_SEEK_FAILED;
}
#endif
