import 'dart:io';

import 'package:flutter/services.dart';

/// 安卓当前共享输出设备信息（供「非独占直通输出」选择目标采样率）。
class SharedOutputInfo {
  /// 系统主混音器采样率（PROPERTY_OUTPUT_SAMPLE_RATE），通常为 48000。
  final int mixRate;

  /// 是否检测到 USB 音频输出设备（DAC）。
  final bool usbConnected;

  /// USB 设备名称（仅用于界面展示）。
  final String usbName;

  /// USB 输出设备支持的采样率（升序）。
  final List<int> usbRates;

  const SharedOutputInfo({
    required this.mixRate,
    required this.usbConnected,
    required this.usbName,
    required this.usbRates,
  });

  static const fallback = SharedOutputInfo(
    mixRate: 48000,
    usbConnected: false,
    usbName: "",
    usbRates: [],
  );
}

/// 计算 Android 非独占 Direct 模式下应请求的 BASS 输出采样率（0 表示设备原生采样率）。
///
/// 规则：
/// - 未开启 Direct / 未连接 USB DAC / 源采样率非法 → 0；
/// - 源采样率等于系统主混音器采样率（通常 48 kHz）→ 0（本来不会被重采样）；
/// - 按 Android `AudioDeviceInfo.getSampleRates()` 规范，空列表表示设备支持任意采样率，
///   此时对 <= 192 kHz 的源采样率按原采样率请求直通；
/// - 非空列表时，若在支持列表内或 <= 192 kHz（兼容部分未完整上报 profile 的 USB DAC），
///   按源采样率请求直通，BASS 初始化失败时由播放器自动回退设备原生采样率。
int resolveDirectOutputRate({
  required bool directEnabled,
  required bool usbConnected,
  required int sourceFreq,
  required int mixRate,
  required List<int> usbRates,
}) {
  if (!directEnabled || !usbConnected || sourceFreq <= 0) return 0;
  if (mixRate > 0 && sourceFreq == mixRate) return 0;
  if (usbRates.isEmpty) {
    return sourceFreq <= 192000 ? sourceFreq : 0;
  }
  if (usbRates.contains(sourceFreq) || sourceFreq <= 192000) {
    return sourceFreq;
  }
  return 0;
}

/// 安卓音频输出设备信息桥接。
///
/// Kotlin 侧读取 `AudioManager` 的当前主输出采样率与 USB 输出设备支持的采样率，
/// Dart 侧据此在非独占模式下按源采样率请求系统 direct 输出（避免 AudioFlinger 重采样）。
class AudioOutputBridge {
  AudioOutputBridge._();

  static final AudioOutputBridge instance = AudioOutputBridge._();

  static const _channel = MethodChannel("coriander_player/audio_output");

  Future<SharedOutputInfo> getInfo() async {
    if (!Platform.isAndroid) return SharedOutputInfo.fallback;
    try {
      final res = await _channel.invokeMethod("getInfo");
      if (res is Map) {
        final mix = (res["mixRate"] as num?)?.toInt() ?? 48000;
        final usb = res["usbConnected"] == true;
        final name = res["usbName"] as String? ?? "";
        final rates = <int>[];
        final rawRates = res["usbRates"];
        if (rawRates is List) {
          for (final r in rawRates) {
            if (r is num) rates.add(r.toInt());
          }
        }
        rates.sort();
        return SharedOutputInfo(
          mixRate: mix > 0 ? mix : 48000,
          usbConnected: usb,
          usbName: name,
          usbRates: rates,
        );
      }
    } catch (_) {}
    return SharedOutputInfo.fallback;
  }
}
