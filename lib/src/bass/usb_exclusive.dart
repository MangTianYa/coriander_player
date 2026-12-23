import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart' show Utf8, Utf8Pointer;
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';

/// 安卓 USB 独占输出（位完美）的 native 封装：`libcoriander_usb.so`。
///
/// 只做 dart:ffi 符号绑定与薄封装，不含业务逻辑；
/// 所有状态查询/生命周期由 `BassPlayer` 编排（见方案 §3.4）。
class AndroidUsbExclusiveOutput {
  AndroidUsbExclusiveOutput._(this._lib);

  final ffi.DynamicLibrary _lib;

  /// 加载原生库；非 Android 或库缺失时返回 null（不影响共享输出）。
  static AndroidUsbExclusiveOutput? load() {
    if (!Platform.isAndroid) return null;
    try {
      return AndroidUsbExclusiveOutput._(
        ffi.DynamicLibrary.open("libcoriander_usb.so"),
      );
    } catch (_) {
      return null;
    }
  }

  bool get isSupported => true;

  // ---------------------------------------------------------------------
  // 生命周期
  // ---------------------------------------------------------------------

  /// 解析描述符 + 位完美匹配 + 设采样率 + 切 alt + 启动线程；0 = 成功，负 = 错误码。
  int open({
    required int fd,
    required int sourceRate,
    required int sourceChannels,
    required int sourceBits,
    required int bassChannel,
  }) {
    return _open(fd, sourceRate, sourceChannels, sourceBits, bassChannel);
  }

  late final _open = _lib.lookupFunction<
      ffi.Int32 Function(
          ffi.Int32, ffi.Int32, ffi.Int32, ffi.Int32, ffi.Uint32),
      int Function(int, int, int, int, int)>("usb_open");

  /// 首次提交 URB / 从暂停恢复；0 = 成功。
  int start() => _start();

  late final _start =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>("usb_start");

  /// 停止取数，URB 继续发静音（保持 DAC 时钟锁定）；0 = 成功。
  int pause() => _pause();

  late final _pause =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>("usb_pause");

  /// 数字音量（0.0–1.0）：native 生产者按 10 ms 线性平滑施加到采样上。
  /// 可在 usb_open 之前调用（目标值保存于全局上下文，打开时按此增益预填充）。
  void setGain(double gain) => _setGain(gain);

  late final _setGain =
      _lib.lookupFunction<ffi.Void Function(ffi.Double), void Function(double)>(
          "usb_set_gain");

  /// 打开前提示目标音量策略，使 native 在 usb_open 预填充之前就应用正确的
  /// DAC 硬件音量或回退数字增益（避免首段满音爆音或 flush 吃掉开头 120 ms）。
  void setOpenVolumeHint({
    required bool preferDigital,
    required double digitalGain,
    required double appVolume,
  }) =>
      _setOpenVolumeHint(preferDigital ? 1 : 0, digitalGain, appVolume);

  late final _setOpenVolumeHint = _lib.lookupFunction<
      ffi.Void Function(ffi.Int32, ffi.Double, ffi.Double),
      void Function(int, double, double)>("usb_set_open_volume_hint");

  /// 设置下次 `usb_open` 生效的 DSD 线协议与起始静音时长（毫秒）。
  void setDsdConfig({required int wireMode, required int silenceMs}) =>
      _setDsdConfig(wireMode, silenceMs);

  late final _setDsdConfig = _lib.lookupFunction<
      ffi.Void Function(ffi.Int32, ffi.Int32),
      void Function(int, int)>("usb_set_dsd_config");

  /// 当前已打开 USB 引擎实际运行的 DSD 线协议（`kUsbDsdWire*`）。
  int get dsdWireMode => _getDsdWireMode();

  late final _getDsdWireMode =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_dsd_wire_mode");

  /// 入队：生产者线程执行 `BASS_ChannelSetPosition` + 清缓冲/prefill。
  int seek(double seconds) => _seek(seconds);

  late final _seek =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Double), int Function(double)>(
          "usb_seek");

  /// 清空环形缓冲但不改变解码位置（音量路径切换后重新预填充用）。
  int flush() => _flush();

  late final _flush =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>("usb_flush");

  /// 0 = 摘除（阻塞至生产者不再触碰旧句柄）；非 0 = 切换 + flush。
  int setChannel(int bassChannel) => _setChannel(bassChannel);

  late final _setChannel =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Uint32), int Function(int)>(
          "usb_set_channel");

  /// 停 I/O 与生产者线程并 join，切 alt 0 并交还设备（恢复 DAC 硬件音量）。
  void close() => _close();

  late final _close =
      _lib.lookupFunction<ffi.Void Function(), void Function()>("usb_close");

  /// 停 I/O 与生产者线程并 join，切 alt 0，但保留当前 DAC 硬件音量（切歌重协商格式用）。
  void closeKeepVolume() => _closeKeepVolume();

  late final _closeKeepVolume =
      _lib.lookupFunction<ffi.Void Function(), void Function()>(
          "usb_close_keep_volume");

  // ---------------------------------------------------------------------
  // 状态
  // ---------------------------------------------------------------------

  bool get isStarted => _isStarted() != 0;

  late final _isStarted = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_is_started");

  /// 解码 EOF 且环形缓冲 + 在途 URB 已排空。
  bool get isDrained => _isDrained() != 0;

  late final _isDrained = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_is_drained");

  /// 0 closed / 1 ready / 2 running / 3 paused / 4 error。
  int get state => _state();

  late final _state = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_get_state");

  bool get isOpened => state != kUsbStateClosed;

  int get rate => _rate();

  late final _rate =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>("usb_get_rate");

  int get channels => _channels();

  late final _channels = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_get_channels");

  int get bitDepth => _bitDepth();

  late final _bitDepth =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_bit_depth");

  int get lastError => _lastError();

  late final _lastError =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_last_error");

  int get underruns => _underruns();

  late final _underruns =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_underruns");

  int get overruns => _overruns();

  late final _overruns = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_get_overruns");

  int get dropFrames => _dropFrames();

  late final _dropFrames =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_drop_frames");

  int get dupFrames => _dupFrames();

  late final _dupFrames =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_dup_frames");

  /// 当前环形缓冲区中待发送的 PCM 帧数。
  int get bufferedFrames => _bufferedFrames();

  late final _bufferedFrames =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_buffered_frames");

  // ---------------------------------------------------------------------
  // DAC 硬件音量（Feature Unit）
  // ---------------------------------------------------------------------

  bool get hasHwVolume => _hasHwVolume() != 0;

  late final _hasHwVolume =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_has_hw_volume");

  /// 当前硬件音量（1/256 dB 单位）。
  int get hwVolume => _getHwVolume();

  late final _getHwVolume = _lib
      .lookupFunction<ffi.Int32 Function(), int Function()>("usb_get_volume");

  /// 硬件音量下限（1/256 dB 单位）。
  int get hwVolumeMin => _getHwVolumeMin();

  late final _getHwVolumeMin =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_volume_min");

  /// 硬件音量上限（1/256 dB 单位）。
  int get hwVolumeMax => _getHwVolumeMax();

  late final _getHwVolumeMax =
      _lib.lookupFunction<ffi.Int32 Function(), int Function()>(
          "usb_get_volume_max");

  int setHwVolume(int vol256db) => _setHwVolume(vol256db);

  late final _setHwVolume =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
          "usb_set_volume");

  int setHwMute(bool mute) => _setHwMute(mute ? 1 : 0);

  late final _setHwMute =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Int32), int Function(int)>(
          "usb_set_mute");

  // ---------------------------------------------------------------------
  // 位完美自检（CRC32，仅计有效消费帧）
  // ---------------------------------------------------------------------

  void enablePcmCrc(bool enable) => _enablePcmCrc(enable ? 1 : 0);

  late final _enablePcmCrc =
      _lib.lookupFunction<ffi.Void Function(ffi.Int32), void Function(int)>(
          "usb_enable_pcm_crc");

  int get pcmCrc => _pcmCrc();

  late final _pcmCrc = _lib
      .lookupFunction<ffi.Uint32 Function(), int Function()>("usb_get_pcm_crc");

  int get pcmBytes => _pcmBytes();

  late final _pcmBytes =
      _lib.lookupFunction<ffi.Uint64 Function(), int Function()>(
          "usb_get_pcm_bytes");

  // ---------------------------------------------------------------------
  // 设备信息（usb_open 成功后有效）
  // ---------------------------------------------------------------------

  int get vid => _vid();

  late final _vid =
      _lib.lookupFunction<ffi.Uint16 Function(), int Function()>("usb_get_vid");

  int get pid => _pid();

  late final _pid =
      _lib.lookupFunction<ffi.Uint16 Function(), int Function()>("usb_get_pid");

  String get name {
    final ptr = _name();
    if (ptr == ffi.nullptr) return "";
    try {
      return ptr.toDartString();
    } catch (_) {
      return "";
    }
  }

  late final _name = _lib.lookupFunction<ffi.Pointer<Utf8> Function(),
      ffi.Pointer<Utf8> Function()>("usb_get_name");
}
