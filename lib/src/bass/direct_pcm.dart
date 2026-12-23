import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:ffi/ffi.dart' show Utf8, Utf8Pointer;

/// Direct PCM 编码类型常量（与 `direct_pcm.h` / `DirectPcmEngine.kt` 一致）。
const int kDirectPcmEncUnknown = 0;
const int kDirectPcmEncPcm16 = 1;
const int kDirectPcmEncPcm24 = 2;
const int kDirectPcmEncPcm32 = 3;
const int kDirectPcmEncPcmFloat = 4;

/// Android 高清直出（Direct PCM）当前激活状态快照。
class DirectPcmStatus {
  /// 系统实际接受并运行的 AudioTrack 采样率（Hz）。
  final int rate;

  /// 音源原始请求的采样率（Hz）。
  final int sourceRate;

  /// 声道数。
  final int channels;

  /// 输出位深（16 / 24 / 32）。
  final int bitDepth;

  /// 编码常量（[kDirectPcmEncPcm16] 等）。
  final int encoding;

  /// 系统 AudioPolicy 是否报告该格式命中 Direct Playback（direct_pcm）。
  final bool isDirect;

  /// 当前路由到的音频输出设备名称（可能为空）。
  final String deviceName;

  /// Android AudioTrack 会话 ID（0 表示未知）。
  final int sessionId;

  /// 当前 AudioTrack 硬件缓冲区水位（毫秒，0 表示未知）。
  final int bufferMs;

  const DirectPcmStatus({
    required this.rate,
    required this.sourceRate,
    required this.channels,
    required this.bitDepth,
    required this.encoding,
    required this.isDirect,
    required this.deviceName,
    this.sessionId = 0,
    this.bufferMs = 0,
  });

  String get rateLabel => usbRateLabel(rate);

  String get encodingLabel {
    switch (encoding) {
      case kDirectPcmEncPcm16:
        return "16-bit PCM";
      case kDirectPcmEncPcm24:
        return "24-bit PCM";
      case kDirectPcmEncPcm32:
        return "32-bit PCM";
      case kDirectPcmEncPcmFloat:
        return "32-bit Float";
      default:
        return "$bitDepth-bit PCM";
    }
  }

  /// 生成设置页展示文案。
  String get summary {
    final pathLabel = isDirect ? "已命中 Direct PCM 直出" : "系统托管输出";
    final parts = <String>[
      pathLabel,
      "$rateLabel / $encodingLabel",
      if (deviceName.isNotEmpty) deviceName,
    ];
    return "高清直出 (Direct PCM)：${parts.join(' · ')}";
  }

  @override
  bool operator ==(Object other) {
    return other is DirectPcmStatus &&
        other.rate == rate &&
        other.sourceRate == sourceRate &&
        other.channels == channels &&
        other.bitDepth == bitDepth &&
        other.encoding == encoding &&
        other.isDirect == isDirect &&
        other.deviceName == deviceName &&
        other.sessionId == sessionId &&
        other.bufferMs == bufferMs;
  }

  @override
  int get hashCode => Object.hash(
        rate,
        sourceRate,
        channels,
        bitDepth,
        encoding,
        isDirect,
        deviceName,
        sessionId,
        bufferMs,
      );
}

/// Android 高清直出（Direct PCM）原生引擎 `dart:ffi` 绑定（`libcoriander_usb.so`）。
class AndroidDirectPcmOutput {
  AndroidDirectPcmOutput._(this._lib);

  final ffi.DynamicLibrary _lib;

  /// 加载原生库；非 Android 或符号缺失时返回 null。
  static AndroidDirectPcmOutput? load() {
    if (!Platform.isAndroid) return null;
    try {
      final lib = ffi.DynamicLibrary.open("libcoriander_usb.so");
      // 确认符号存在（兼容旧版 .so）
      lib.lookup<ffi.NativeFunction<ffi.Int32 Function()>>(
        "direct_pcm_is_available",
      );
      return AndroidDirectPcmOutput._(lib);
    } catch (_) {
      return null;
    }
  }

  bool get isAvailable => _isAvailable() != 0;

  late final _isAvailable =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_is_available");

  int open({
    required int sourceRate,
    required int sourceChannels,
    required int sourceBits,
    required int bassChannel,
  }) =>
      _open(sourceRate, sourceChannels, sourceBits, bassChannel);

  late final _open = _lib.lookupFunction<
      ffi.Int32 Function(ffi.Int32, ffi.Int32, ffi.Int32, ffi.Uint32),
      int Function(int, int, int, int)>("direct_pcm_open");

  int start() => _start();

  late final _start =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_start");

  int pause() => _pause();

  late final _pause =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_pause");

  int seek(double seconds) => _seek(seconds);

  late final _seek =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Double), int Function(double)>(
          "direct_pcm_seek");

  int setChannel(int bassChannel) => _setChannel(bassChannel);

  late final _setChannel =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Uint32), int Function(int)>(
          "direct_pcm_set_channel");

  void close() => _close();

  late final _close =
      _lib.lookupFunction<ffi.Void Function(), void Function()>(
          "direct_pcm_close");

  bool get isStarted => _isStarted() != 0;

  late final _isStarted =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_is_started");

  bool get isDrained => _isDrained() != 0;

  late final _isDrained =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_is_drained");

  int get rate => _getRate();

  late final _getRate =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_rate");

  int get sourceRate => _getSourceRate();

  late final _getSourceRate =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_source_rate");

  int get channels => _getChannels();

  late final _getChannels =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_channels");

  int get bitDepth => _getBitDepth();

  late final _getBitDepth =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_bit_depth");

  int get encoding => _getEncoding();

  late final _getEncoding =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_encoding");

  bool get isDirect => _isDirect() != 0;

  late final _isDirect =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_is_direct");

  int get routingRevision => _getRoutingRevision();

  late final _getRoutingRevision =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "direct_pcm_get_routing_revision");

  int get sessionId => _getSessionId?.call() ?? 0;

  late final int Function()? _getSessionId = _tryLookupInt(
    "direct_pcm_get_session_id",
  );

  int get bufferMs => _getBufferMs?.call() ?? 0;

  late final int Function()? _getBufferMs = _tryLookupInt(
    "direct_pcm_get_buffer_ms",
  );

  int Function()? _tryLookupInt(String symbol) {
    try {
      return _lib.lookupFunction<ffi.Int32 Function(), int Function()>(symbol);
    } catch (_) {
      return null;
    }
  }

  String get deviceName {
    final p = _getDeviceName();
    if (p == ffi.nullptr) return "";
    return p.toDartString();
  }

  late final _getDeviceName = _lib.lookupFunction<ffi.Pointer<Utf8> Function(),
      ffi.Pointer<Utf8> Function()>("direct_pcm_get_device_name");

  DirectPcmStatus? snapshot() {
    final r = rate;
    if (r <= 0) return null;
    return DirectPcmStatus(
      rate: r,
      sourceRate: sourceRate,
      channels: channels,
      bitDepth: bitDepth,
      encoding: encoding,
      isDirect: isDirect,
      deviceName: deviceName,
      sessionId: sessionId,
      bufferMs: bufferMs,
    );
  }
}
