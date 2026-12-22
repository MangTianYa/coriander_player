import 'dart:math' as math;

/// 安卓 USB 独占输出（位完美）的错误码与纯逻辑工具。
///
/// 错误码与 native `usb_exclusive.h`、`usb_exclusive.c` 保持一致。
const int kUsbOk = 0;
const int kUsbErrNoDevice = -2001;
const int kUsbErrNoPermission = -2002;
const int kUsbErrOpenFailed = -2003;
const int kUsbErrClaimFailed = -2004;
const int kUsbErrUnsupportedDevice = -2005;
const int kUsbErrUnsupportedFormat = -2006;
const int kUsbErrSetRateFailed = -2007;
const int kUsbErrAltSettingFailed = -2008;
const int kUsbErrUrbSubmit = -2009;
const int kUsbErrDisconnected = -2010;
const int kUsbErrNoMemory = -2011;
const int kUsbErrBusy = -2012;
const int kUsbErrLibUnavailable = -2013;
const int kUsbErrNoFd = -2014;

/// 引擎状态（与 native `USB_STATE_*` 一致）。
const int kUsbStateClosed = 0;
const int kUsbStateReady = 1;
const int kUsbStateRunning = 2;
const int kUsbStatePaused = 3;
const int kUsbStateError = 4;

/// 把 native 错误码翻译为用户可读的中文提示（见方案 §4.9）。
String usbExclusiveErrorText(int code) {
  switch (code) {
    case kUsbOk:
      return "正常";
    case kUsbErrNoDevice:
      return "未检测到 USB DAC，请通过 OTG 连接";
    case kUsbErrNoPermission:
      return "未获得 USB 设备访问权限";
    case kUsbErrOpenFailed:
      return "无法打开 USB 设备（可能被其它应用占用）";
    case kUsbErrClaimFailed:
      return "无法接管 USB 音频接口（系统拒绝或驱动占用）";
    case kUsbErrUnsupportedDevice:
      return "该 USB 设备不是受支持的 USB Audio 设备（需 UAC 1.0/2.0）";
    case kUsbErrUnsupportedFormat:
      return "当前 DAC 不支持该采样率/位深，已切换为共享输出";
    case kUsbErrSetRateFailed:
      return "设置 DAC 采样率失败";
    case kUsbErrAltSettingFailed:
      return "切换 DAC 音频流格式失败";
    case kUsbErrUrbSubmit:
      return "USB 等时传输提交失败";
    case kUsbErrDisconnected:
      return "USB DAC 已断开";
    case kUsbErrNoMemory:
      return "内存不足，无法初始化 USB 独占输出";
    case kUsbErrBusy:
      return "USB DAC 正被其它应用或系统占用";
    case kUsbErrLibUnavailable:
      return "USB 独占原生库不可用";
    case kUsbErrNoFd:
      return "尚未取得 USB 设备（请重新开启独占）";
    default:
      return "USB 独占输出失败（错误码 $code）";
  }
}

/// 把 Kotlin 桥返回的字符串错误码翻译为中文提示。
String usbBridgeErrorText(String code) {
  switch (code) {
    case "no_device":
      return usbExclusiveErrorText(kUsbErrNoDevice);
    case "permission_denied":
    case "permission_timeout":
    case "permission_request_failed":
      return usbExclusiveErrorText(kUsbErrNoPermission);
    case "open_failed":
    case "no_fd":
      return usbExclusiveErrorText(kUsbErrOpenFailed);
    case "claim_failed":
    case "no_audio_interface":
      return usbExclusiveErrorText(kUsbErrClaimFailed);
    case "no_service":
    case "no_context":
    case "internal_error":
      return usbExclusiveErrorText(kUsbErrOpenFailed);
    default:
      return "无法打开 USB DAC（$code）";
  }
}

/// 把应用音量（0.0–1.0）映射到 DAC Feature Unit 的硬件音量（1/256 dB 单位）。
///
/// 许多 DAC 上报 -128..0 dB 的极宽区间，直接线性映射会使 0%~60% 滑块几乎无声。
/// 这里将有效控制窗口夹紧在顶部 60 dB（与 native `map_app_vol_to_hw_256db` 一致），
/// 0.0 时严格返回 `min256db` 并由调用方配合 `setHwMute(true)` 彻底静音。
/// 设备不支持硬件音量或范围非法时返回 null。
int? usbVolumeFromAppVolume(double volume, int min256db, int max256db) {
  if (max256db <= min256db) return null;
  final v = volume.isNaN ? 0.0 : volume.clamp(0.0, 1.0);
  if (v <= 0.0) return min256db;
  final floor60db = max256db - 60 * 256;
  final effMin = min256db < floor60db ? floor60db : min256db;
  final value = effMin + ((max256db - effMin) * v).round();
  return value.clamp(min256db, max256db);
}

/// 1/256 dB 单位的硬件音量 → dB（保留一位小数，便于调试/显示）。
double usbVolumeToDb(int vol256db) => vol256db / 256.0;

/// USB 独占数字音量曲线：把应用音量（0.0–1.0）映射为线性增益。
///
/// 采用感知对数衰减曲线（满音量 0 dB，最低档约 -54 dB，兼顾高敏入耳耳机夜间低音量聆听，
/// 并配合 C 层 ppm 高精度增益避免低音量阶梯感）；
/// 音量 1.0 时严格返回 1.0，保证满音量下仍走 native 单位增益（位完美）。
double usbDigitalGainFromVolume(double volume) {
  final v = volume.isNaN ? 0.0 : volume.clamp(0.0, 1.0).toDouble();
  if (v <= 0.0) return 0.0;
  if (v >= 1.0) return 1.0;
  const rangeDb = 54.0;
  return math.pow(10.0, -(1.0 - v) * rangeDb / 20.0).toDouble();
}

/// 采样率显示文案：48000 → "48 kHz"，44100 → "44.1 kHz"。
String usbRateLabel(int rate) {
  if (rate <= 0) return "";
  final khz = rate / 1000.0;
  if (khz == khz.roundToDouble()) return "${khz.round()} kHz";
  return "${khz.toStringAsFixed(1)} kHz";
}

/// 目标缓冲水位（毫秒），与 native `USB_PREFILL_MS` 保持一致。
const int kUsbPrefillMs = 120;

/// USB 独占传输统计快照（供设置页「传输状态」卡片展示）。
class UsbTransportStats {
  const UsbTransportStats({
    required this.state,
    required this.underruns,
    required this.overruns,
    required this.dropFrames,
    required this.dupFrames,
    required this.bufferedFrames,
    required this.rate,
  });

  /// native 引擎状态（kUsbState*）。
  final int state;
  final int underruns;
  final int overruns;
  final int dropFrames;
  final int dupFrames;

  /// 环形缓冲区中待发送的 PCM 帧数。
  final int bufferedFrames;

  /// 输出采样率（Hz）。
  final int rate;

  bool get isRunning => state == kUsbStateRunning;

  /// ISO 等时传输错误计数（欠载 + 溢出）。
  int get isoErrors => underruns + overruns;

  /// 当前缓冲区水位（毫秒）。
  double get bufferedMs => rate > 0 ? bufferedFrames * 1000.0 / rate : 0.0;

  @override
  bool operator ==(Object other) =>
      other is UsbTransportStats &&
      other.state == state &&
      other.underruns == underruns &&
      other.overruns == overruns &&
      other.dropFrames == dropFrames &&
      other.dupFrames == dupFrames &&
      other.bufferedFrames == bufferedFrames &&
      other.rate == rate;

  @override
  int get hashCode => Object.hash(
        state,
        underruns,
        overruns,
        dropFrames,
        dupFrames,
        bufferedFrames,
        rate,
      );
}

/// 当前 USB 独占输出状态（供播放页信息行与设置页副标题展示）。
class UsbExclusiveStatus {
  const UsbExclusiveStatus({
    required this.rate,
    required this.channels,
    required this.bitDepth,
    required this.dacName,
    required this.hasHwVolume,
  });

  /// 实际输出采样率（Hz）。
  final int rate;

  /// 实际输出声道数。
  final int channels;

  /// 实际输出位深（16/24/32）。
  final int bitDepth;

  /// DAC 名称（设备 productName，缺省 "USB DAC"）。
  final String dacName;

  /// DAC 是否提供 Feature Unit 硬件音量。
  final bool hasHwVolume;

  String get rateLabel => usbRateLabel(rate);

  /// 例如 "44.1 kHz / 24 bit"。
  String get formatLabel => "$rateLabel / $bitDepth bit";

  UsbExclusiveStatus copyWith({
    int? rate,
    int? channels,
    int? bitDepth,
    String? dacName,
    bool? hasHwVolume,
  }) {
    return UsbExclusiveStatus(
      rate: rate ?? this.rate,
      channels: channels ?? this.channels,
      bitDepth: bitDepth ?? this.bitDepth,
      dacName: dacName ?? this.dacName,
      hasHwVolume: hasHwVolume ?? this.hasHwVolume,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is UsbExclusiveStatus &&
      other.rate == rate &&
      other.channels == channels &&
      other.bitDepth == bitDepth &&
      other.dacName == dacName &&
      other.hasHwVolume == hasHwVolume;

  @override
  int get hashCode =>
      Object.hash(rate, channels, bitDepth, dacName, hasHwVolume);

  @override
  String toString() =>
      "UsbExclusiveStatus($dacName, $rateLabel, ${bitDepth}bit, ${channels}ch, hwVol=$hasHwVolume)";
}
