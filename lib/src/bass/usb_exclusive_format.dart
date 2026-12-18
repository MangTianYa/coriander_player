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

/// 把应用音量（0.0–1.0）线性映射到 DAC Feature Unit 的硬件音量（1/256 dB 单位）。
///
/// 设备不支持硬件音量或范围非法时返回 null。
int? usbVolumeFromAppVolume(double volume, int min256db, int max256db) {
  if (max256db <= min256db) return null;
  final v = volume.isNaN ? 0.0 : volume.clamp(0.0, 1.0);
  final value = min256db + ((max256db - min256db) * v).round();
  return value.clamp(min256db, max256db);
}

/// 1/256 dB 单位的硬件音量 → dB（保留一位小数，便于调试/显示）。
double usbVolumeToDb(int vol256db) => vol256db / 256.0;

/// 采样率显示文案：48000 → "48 kHz"，44100 → "44.1 kHz"。
String usbRateLabel(int rate) {
  if (rate <= 0) return "";
  final khz = rate / 1000.0;
  if (khz == khz.roundToDouble()) return "${khz.round()} kHz";
  return "${khz.toStringAsFixed(1)} kHz";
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
  int get hashCode => Object.hash(rate, channels, bitDepth, dacName, hasHwVolume);

  @override
  String toString() =>
      "UsbExclusiveStatus($dacName, $rateLabel, ${bitDepth}bit, ${channels}ch, hwVol=$hasHwVolume)";
}
