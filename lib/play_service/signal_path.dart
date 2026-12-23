import 'package:coriander_player/src/bass/bass.dart' as bass_const;
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';

/// 信号路径所需的曲目元信息快照（与 `Audio`/`AppSettings` 解耦，便于无依赖单测）。
class SignalPathTrackInfo {
  const SignalPathTrackInfo({
    required this.title,
    required this.path,
    this.isRemote = false,
    this.sampleRate,
    this.bitrate,
  });

  final String title;
  final String path;
  final bool isRemote;
  final int? sampleRate;
  final int? bitrate;
}

/// 信号路径详情中的单项键值行。
class SignalPathField {
  const SignalPathField(this.label, this.value);

  final String label;
  final String value;

  @override
  bool operator ==(Object other) =>
      other is SignalPathField &&
      other.label == label &&
      other.value == value;

  @override
  int get hashCode => Object.hash(label, value);
}

/// 音频信号路径完整快照（音源 → DSP → 输出）。
///
/// 由纯函数 [buildSignalPathSnapshot] 构建，既服务于设置页概览卡片与
/// 「信号路径」底部弹窗，也可在无设备环境下进行全覆盖单元测试。
class SignalPathSnapshot {
  const SignalPathSnapshot({
    required this.hasSource,
    required this.sourceCodec,
    required this.sourcePath,
    required this.sourceSampleRateLabel,
    required this.sourceBitDepthLabel,
    required this.sourceBitrateLabel,
    required this.sourceChannelsLabel,
    required this.sourceCardSubtitle,
    required this.sourceCardBadge,
    required this.isLossless,
    required this.isDsd,
    required this.dspActive,
    required this.dspCardSubtitle,
    required this.dspFields,
    required this.outputAvailable,
    required this.outputName,
    required this.outputFormatLabel,
    required this.outputSampleRateLabel,
    required this.outputChannelsLabel,
    required this.outputCardSubtitle,
    required this.outputCardBadge,
    required this.isBitPerfect,
    required this.sourceFields,
    required this.outputFields,
  });

  /// 是否有当前曲目。
  final bool hasSource;

  /// 编码名称（如 `FLAC`、`DSD`、`MP3`；无音源时为 `未播放`）。
  final String sourceCodec;

  /// 音源路径（本地绝对路径或远程来源描述）。
  final String sourcePath;

  /// 音源采样率文案（如 `96 kHz`、`2.8 MHz (DSD64)` 或 `—`）。
  final String sourceSampleRateLabel;

  /// 音源位深文案（如 `24 bit`、`1 bit` 或 `位深未知`）。
  final String sourceBitDepthLabel;

  /// 音源比特率文案（如 `2948 kbps` 或 `—`）。
  final String sourceBitrateLabel;

  /// 音源通道数文案（如 `2 声道` 或 `—`）。
  final String sourceChannelsLabel;

  /// 概览卡片音源副标题。
  final String sourceCardSubtitle;

  /// 概览卡片音源右侧标签。
  final String sourceCardBadge;

  /// 是否为无损 / 高解析音源（用于图标高亮配色）。
  final bool isLossless;

  /// 是否为 DSD 音源。
  final bool isDsd;

  /// 是否有激活中的 DSP / 音量增益 / 格式转换处理。
  final bool dspActive;

  /// 概览卡片 DSP 副标题。
  final String dspCardSubtitle;

  /// 底部弹窗 DSP 详情项。
  final List<SignalPathField> dspFields;

  /// 输出后端当前是否可用 / 已建立。
  final bool outputAvailable;

  /// 输出后端名称（如 `USB 独占 · Fiio KA13`、`Direct PCM`、`输出不可用`）。
  final String outputName;

  /// 输出格式文案（如 `24-bit PCM`、`DSD128 · Native DSD` 或 `—`）。
  final String outputFormatLabel;

  /// 输出实际采样率文案（如 `96 kHz`、`176.4 kHz` 或 `—`）。
  final String outputSampleRateLabel;

  /// 输出通道数文案（如 `2 声道` 或 `—`）。
  final String outputChannelsLabel;

  /// 概览卡片输出副标题。
  final String outputCardSubtitle;

  /// 概览卡片输出右侧标签（如 `位完美`、`直出`、`DSD` 或 `—`）。
  final String outputCardBadge;

  /// 当前整条链路是否处于位完美 / 直通状态。
  final bool isBitPerfect;

  /// 底部弹窗「音源」详情列表。
  final List<SignalPathField> sourceFields;

  /// 底部弹窗「输出」详情列表。
  final List<SignalPathField> outputFields;
}

/// 根据 BASS `ctype` 与文件路径/后缀推导标准编码名称。
String resolveAudioCodecLabel({
  int ctype = 0,
  String? path,
  bool isRemote = false,
}) {
  if (ctype == bass_const.BASS_CTYPE_STREAM_DSD) return "DSD";
  switch (ctype) {
    case 0x10900: // BASS_CTYPE_STREAM_FLAC
    case 0x10901: // BASS_CTYPE_STREAM_FLAC_OGG
      return "FLAC";
    case 0x10700: // BASS_CTYPE_STREAM_APE
      return "APE";
    case 0x10500: // BASS_CTYPE_STREAM_WV
      return "WV";
    case 0x10E00: // BASS_CTYPE_STREAM_ALAC
      return "ALAC";
    case 0x11200: // BASS_CTYPE_STREAM_OPUS
      return "OPUS";
    case 0x10D00: // BASS_CTYPE_STREAM_MIDI
      return "MIDI";
    case 0x10002: // BASS_CTYPE_STREAM_OGG
      return "OGG";
    case 0x10003: // MP1
      return "MP1";
    case 0x10004: // MP2
      return "MP2";
    case 0x10005: // MP3
      return "MP3";
    case 0x10006: // AIFF
      return "AIFF";
  }
  if ((ctype & 0x40000) != 0) return "WAV"; // BASS_CTYPE_STREAM_WAV

  if (path != null && path.isNotEmpty && !isRemote) {
    final clean = path.split("?").first;
    final dot = clean.lastIndexOf('.');
    if (dot >= 0 && dot < clean.length - 1) {
      final ext = clean.substring(dot + 1).toUpperCase();
      if (ext == "DSF" || ext == "DFF" || ext == "DSD") return "DSD";
      if (ext.length <= 5) return ext;
    }
  }
  if (isRemote) return "网络流";
  return "未知";
}

/// 是否为无损音频编码。
bool isLosslessCodec(String codec) {
  switch (codec.toUpperCase()) {
    case "FLAC":
    case "DSD":
    case "DSF":
    case "DFF":
    case "WAV":
    case "ALAC":
    case "APE":
    case "WV":
    case "AIFF":
    case "AIF":
    case "PCM":
      return true;
    default:
      return false;
  }
}

/// 声道数格式化（1 → `单声道 (1)`，2 → `立体声 (2)`，其他 → `N 声道`）。
String formatChannelCount(int channels) {
  if (channels <= 0) return "—";
  if (channels == 1) return "1 (单声道)";
  if (channels == 2) return "2 (立体声)";
  return "$channels 声道";
}

/// DSD 比特率格式化（如 `2822400` → `2.8 MHz (DSD64)`）。
String formatDsdRateLabel(int dsdBitRate) {
  if (dsdBitRate < 2000000) return "—";
  final mult = dsdMultipleFromBitRate(dsdBitRate);
  final mhz = (dsdBitRate / 1000000.0).toStringAsFixed(1);
  return mult > 0 ? "$mhz MHz (DSD$mult)" : "$mhz MHz";
}

/// 构建实时音频信号路径快照。
SignalPathSnapshot buildSignalPathSnapshot({
  required bool isAndroid,
  required SignalPathTrackInfo? nowPlaying,
  required BassSourceFormat? sourceFormat,
  required bool streamLoaded,
  required bool exclusiveMode,
  required AndroidAudioOutput androidOutput,
  required UsbExclusiveStatus? usbStatus,
  required bool usbUsesDigitalVolume,
  required bool usbExclusiveOpened,
  required DirectPcmStatus? directPcmStatus,
  required bool directPcmTrackFallback,
  required int sharedOutputRate,
  required int sharedMixRate,
  required String sharedOutputDeviceName,
  required int wasapiOutputRate,
  required int wasapiOutputChannels,
  required bool volumeBalanceEnabled,
  required bool volumeBalanceBypassed,
  required double? balanceGainDb,
  required double volumeDsp,
  required double duckGain,
}) {
  if (nowPlaying == null) {
    return const SignalPathSnapshot(
      hasSource: false,
      sourceCodec: "未播放",
      sourcePath: "—",
      sourceSampleRateLabel: "—",
      sourceBitDepthLabel: "位深未知",
      sourceBitrateLabel: "—",
      sourceChannelsLabel: "—",
      sourceCardSubtitle: "—",
      sourceCardBadge: "—",
      isLossless: false,
      isDsd: false,
      dspActive: false,
      dspCardSubtitle: "—",
      dspFields: [
        SignalPathField("解码", "—"),
        SignalPathField("音量平衡", "—"),
      ],
      outputAvailable: false,
      outputName: "输出不可用",
      outputFormatLabel: "—",
      outputSampleRateLabel: "—",
      outputChannelsLabel: "—",
      outputCardSubtitle: "—",
      outputCardBadge: "—",
      isBitPerfect: false,
      sourceFields: [
        SignalPathField("路径", "—"),
        SignalPathField("编码", "—"),
        SignalPathField("采样率", "—"),
        SignalPathField("位深", "位深未知"),
        SignalPathField("比特率", "—"),
      ],
      outputFields: [
        SignalPathField("输出", "输出不可用"),
        SignalPathField("采样率", "—"),
        SignalPathField("通道数", "—"),
      ],
    );
  }

  // ---------- 1. 音源 ----------
  final ctype = sourceFormat?.ctype ?? 0;
  final codec = resolveAudioCodecLabel(
    ctype: ctype,
    path: nowPlaying.path,
    isRemote: nowPlaying.isRemote,
  );
  final isDsd =
      (sourceFormat?.isDsd ?? false) || codec == "DSD" || isDsdFilePath(nowPlaying.path);
  final dsdBitRate = sourceFormat?.dsdBitRate ?? 0;
  final dsdMult = dsdMultipleFromBitRate(dsdBitRate);
  final lossless = isLosslessCodec(codec);

  final sourceRateHz = (sourceFormat != null && sourceFormat.freq > 0)
      ? sourceFormat.freq
      : (nowPlaying.sampleRate ?? 0);
  final String sourceSampleRateLabel;
  if (isDsd && dsdBitRate >= 2000000) {
    sourceSampleRateLabel = formatDsdRateLabel(dsdBitRate);
  } else if (sourceRateHz > 0) {
    sourceSampleRateLabel = usbRateLabel(sourceRateHz);
  } else {
    sourceSampleRateLabel = "—";
  }

  final origBits = sourceFormat?.origBits ?? 0;
  final String sourceBitDepthLabel;
  if (isDsd) {
    sourceBitDepthLabel = dsdMult > 0 ? "1 bit (DSD$dsdMult)" : "1 bit (DSD)";
  } else if (origBits > 0) {
    sourceBitDepthLabel = "$origBits bit";
  } else {
    sourceBitDepthLabel = "位深未知";
  }

  final bitrate = nowPlaying.bitrate;
  final sourceBitrateLabel =
      (bitrate != null && bitrate > 0) ? "$bitrate kbps" : "—";

  final srcChans = sourceFormat?.chans ?? 0;
  final sourceChannelsLabel = formatChannelCount(srcChans);

  final displayPath = nowPlaying.isRemote
      ? "Jellyfin · ${nowPlaying.title}"
      : nowPlaying.path;

  final sourceSubParts = <String>[
    if (sourceSampleRateLabel != "—") sourceSampleRateLabel,
    if (sourceBitDepthLabel != "位深未知") sourceBitDepthLabel,
  ];
  final sourceCardSubtitle =
      sourceSubParts.isEmpty ? "—" : sourceSubParts.join(" · ");
  final sourceCardBadge = isDsd && dsdMult > 0
      ? "DSD$dsdMult"
      : (sourceBitrateLabel != "—" ? sourceBitrateLabel : "—");

  final sourceFields = <SignalPathField>[
    SignalPathField("路径", displayPath),
    SignalPathField("编码", isDsd && dsdMult > 0 ? "DSD (DSD$dsdMult)" : codec),
    SignalPathField("采样率", sourceSampleRateLabel),
    SignalPathField("位深", sourceBitDepthLabel),
    SignalPathField("比特率", sourceBitrateLabel),
  ];

  // ---------- 2. 输出 ----------
  bool outputAvailable = streamLoaded;
  String outputName = "输出不可用";
  String outputFormatLabel = "—";
  String outputSampleRateLabel = "—";
  String outputChannelsLabel = "—";
  String outputCardSubtitle = "—";
  String outputCardBadge = "—";
  String outputDeviceName = "";
  bool isDsdPassthrough = false;
  bool isBitPerfect = false;
  bool hasResampling = false;

  if (!streamLoaded) {
    outputAvailable = false;
    outputName = "输出不可用";
  } else if (isAndroid && exclusiveMode) {
    final usb = usbStatus;
    final dacName = (usb != null && usb.dacName.isNotEmpty)
        ? usb.dacName
        : "USB DAC";
    outputDeviceName = dacName;
    if (usbExclusiveOpened && usb != null && usb.rate > 0) {
      outputAvailable = true;
      outputName = "USB 独占 · $dacName";
      isDsdPassthrough = usb.isDsdPassthrough;
      if (isDsdPassthrough) {
        outputFormatLabel =
            "DSD${usb.dsdMultiple} · ${usbDsdWireLabel(usb.dsdWireMode)}";
        outputSampleRateLabel =
            "${usbRateLabel(usb.rate)} (${usbDsdWireLabel(usb.dsdWireMode)})";
        outputCardBadge = usbDsdWireLabel(usb.dsdWireMode);
      } else {
        outputFormatLabel = "${usb.bitDepth}-bit PCM";
        outputSampleRateLabel = usbRateLabel(usb.rate);
      }
      outputChannelsLabel = formatChannelCount(usb.channels);
      outputCardSubtitle = "$dacName · ${usb.formatLabel}";
    } else {
      outputAvailable = true;
      outputName = "USB 独占（待播放）";
      outputCardSubtitle = "$dacName · 开始播放后协商";
      outputCardBadge = "USB";
    }
  } else if (isAndroid && androidOutput == AndroidAudioOutput.direct) {
    if (directPcmStatus != null && directPcmStatus.rate > 0) {
      outputAvailable = true;
      outputDeviceName = directPcmStatus.deviceName;
      outputName = directPcmStatus.isDirect
          ? "Direct PCM（直出）"
          : "Direct PCM（系统托管）";
      outputFormatLabel = directPcmStatus.encodingLabel;
      outputSampleRateLabel = directPcmStatus.rateLabel;
      outputChannelsLabel = formatChannelCount(directPcmStatus.channels);
      outputCardSubtitle = [
        directPcmStatus.isDirect ? "Direct PCM" : "系统托管",
        "${directPcmStatus.rateLabel} / ${directPcmStatus.encodingLabel}",
        if (outputDeviceName.isNotEmpty) outputDeviceName,
      ].join(" · ");
      outputCardBadge = directPcmStatus.isDirect ? "直出" : "PCM";
    } else if (directPcmTrackFallback) {
      outputAvailable = true;
      outputName = "共享回退（AAudio）";
      outputFormatLabel = "32-bit Float / 系统混音";
      outputSampleRateLabel =
          sharedMixRate > 0 ? "${usbRateLabel(sharedMixRate)} (系统)" : "—";
      outputChannelsLabel = formatChannelCount(srcChans);
      outputCardSubtitle = "Direct PCM 回退 · 系统共享输出";
      outputCardBadge = "回退";
      hasResampling = sourceRateHz > 0 &&
          sharedMixRate > 0 &&
          sourceRateHz != sharedMixRate;
    } else {
      outputAvailable = true;
      outputName = "Direct PCM（待播放）";
      outputSampleRateLabel = sharedOutputRate > 0
          ? usbRateLabel(sharedOutputRate)
          : (sourceRateHz > 0 ? "${usbRateLabel(sourceRateHz)} (请求)" : "—");
      outputChannelsLabel = formatChannelCount(srcChans);
      outputCardSubtitle = "高清直出 · 默认请求音源采样率";
      outputCardBadge = "直出";
    }
  } else if (isAndroid) {
    outputAvailable = true;
    outputName = "${androidOutput.label}（系统混音）";
    outputDeviceName = sharedOutputDeviceName;
    outputFormatLabel = "PCM（系统音频栈）";
    final outHz = sharedMixRate > 0 ? sharedMixRate : sourceRateHz;
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(srcChans);
    outputCardSubtitle = [
      androidOutput.label,
      if (outputSampleRateLabel != "—") outputSampleRateLabel,
      if (outputDeviceName.isNotEmpty) outputDeviceName,
    ].join(" · ");
    outputCardBadge = androidOutput.label;
    hasResampling =
        sourceRateHz > 0 && sharedMixRate > 0 && sourceRateHz != sharedMixRate;
  } else if (exclusiveMode) {
    // Windows WASAPI 独占
    outputAvailable = true;
    outputName = "WASAPI 独占";
    final outHz = wasapiOutputRate > 0 ? wasapiOutputRate : sourceRateHz;
    final outCh = wasapiOutputChannels > 0 ? wasapiOutputChannels : srcChans;
    outputFormatLabel = "32-bit Float / WASAPI";
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(outCh);
    outputCardSubtitle = outputSampleRateLabel != "—"
        ? "WASAPI 独占 · $outputSampleRateLabel"
        : "WASAPI 独占";
    outputCardBadge = "独占";
    hasResampling = sourceRateHz > 0 &&
        wasapiOutputRate > 0 &&
        sourceRateHz != wasapiOutputRate;
  } else {
    // Windows WASAPI 共享
    outputAvailable = true;
    outputName = "Windows 共享输出";
    outputFormatLabel = "32-bit Float / 系统混音";
    outputSampleRateLabel =
        sourceRateHz > 0 ? "${usbRateLabel(sourceRateHz)} (源)" : "—";
    outputChannelsLabel = formatChannelCount(srcChans);
    outputCardSubtitle = "BASS 共享输出";
    outputCardBadge = "共享";
  }

  // ---------- 3. DSP ----------
  final volPct = (volumeDsp.clamp(0.0, 1.0) * 100).round();
  final gainDb = balanceGainDb;
  final hasBalance = volumeBalanceEnabled &&
      !volumeBalanceBypassed &&
      gainDb != null &&
      gainDb.abs() >= 0.05;
  final hasDuck = duckGain < 0.99;
  final isDsdToPcm = isDsd && !isDsdPassthrough;

  final String decodeLabel;
  if (isDsdPassthrough) {
    decodeLabel = "BASSDSD 1-bit 原始直通";
  } else if (isDsdToPcm) {
    decodeLabel = "BASSDSD → 32-bit Float PCM";
  } else {
    decodeLabel = "BASS 32-bit Float 解码";
  }

  final String balanceLabel;
  if (isDsdPassthrough) {
    balanceLabel = "已旁路（DSD 直通）";
  } else if (volumeBalanceBypassed) {
    balanceLabel = "已旁路（位完美）";
  } else if (hasBalance && gainDb != null) {
    final sign = gainDb >= 0 ? "+" : "";
    balanceLabel = "$sign${gainDb.toStringAsFixed(1)} dB";
  } else if (volumeBalanceEnabled) {
    balanceLabel = "开启（0.0 dB）";
  } else {
    balanceLabel = "关闭";
  }

  final String volumeControlLabel;
  bool digitalAttenuated = false;
  if (isAndroid && exclusiveMode) {
    if (isDsdPassthrough) {
      volumeControlLabel = (usbStatus?.hasHwVolume ?? false)
          ? "DAC 硬件音量"
          : "DSD 直通（固定音量）";
    } else if (usbUsesDigitalVolume) {
      digitalAttenuated = volumeDsp < 0.995;
      volumeControlLabel =
          digitalAttenuated ? "数字音量 ($volPct%)" : "数字音量 (100% 单位增益)";
    } else {
      volumeControlLabel = "DAC 硬件音量（位完美）";
    }
  } else if (isAndroid) {
    volumeControlLabel = "系统媒体音量";
  } else {
    digitalAttenuated = volumeDsp < 0.995;
    volumeControlLabel = "软件音量 ($volPct%)";
  }

  final String conversionLabel;
  if (isDsdPassthrough) {
    final wire = usbStatus?.dsdWireMode ?? kUsbDsdWireNone;
    conversionLabel = "无（${usbDsdWireLabel(wire)} 直通）";
  } else if (isDsdToPcm) {
    conversionLabel = "DSD → PCM";
  } else if (hasResampling) {
    conversionLabel = isAndroid
        ? "${usbRateLabel(sourceRateHz)} → ${usbRateLabel(sharedMixRate)}"
        : "${usbRateLabel(sourceRateHz)} → ${usbRateLabel(wasapiOutputRate)}";
  } else {
    conversionLabel = "无（原采样率）";
  }

  final dspActiveItems = <String>[
    if (isDsdToPcm) "DSD → PCM",
    if (hasBalance) "音量平衡 $balanceLabel",
    if (digitalAttenuated) "数字音量 $volPct%",
    if (hasDuck) "焦点压低音量",
    if (hasResampling) "重采样",
  ];
  final dspActive = dspActiveItems.isNotEmpty;

  // 判定整条链路是否位完美
  if (isAndroid && exclusiveMode && usbExclusiveOpened) {
    isBitPerfect = isDsdPassthrough || !dspActive;
    if (isBitPerfect && !isDsdPassthrough) {
      outputCardBadge = "位完美";
    }
  } else if (isAndroid &&
      !exclusiveMode &&
      androidOutput == AndroidAudioOutput.direct &&
      (directPcmStatus?.isDirect ?? false) &&
      !dspActive) {
    isBitPerfect = true;
  }

  final String dspCardSubtitle;
  if (isDsdPassthrough) {
    dspCardSubtitle = "DSD 原生直通（无 PCM 处理）";
  } else if (dspActiveItems.isNotEmpty) {
    dspCardSubtitle = dspActiveItems.join(" · ");
  } else if (isBitPerfect) {
    dspCardSubtitle = "无处理（位完美）";
  } else {
    dspCardSubtitle = "无处理（位透明）";
  }

  final dspFields = <SignalPathField>[
    SignalPathField("解码", decodeLabel),
    SignalPathField("音量平衡", balanceLabel),
    SignalPathField("音量控制", volumeControlLabel),
    SignalPathField("采样转换", conversionLabel),
  ];

  final outputFields = <SignalPathField>[
    SignalPathField("输出", outputName),
    if (outputFormatLabel != "—") SignalPathField("格式", outputFormatLabel),
    SignalPathField("采样率", outputSampleRateLabel),
    SignalPathField("通道数", outputChannelsLabel),
    if (outputDeviceName.isNotEmpty) SignalPathField("设备", outputDeviceName),
  ];

  return SignalPathSnapshot(
    hasSource: true,
    sourceCodec: isDsd && dsdMult > 0 ? "DSD$dsdMult" : codec,
    sourcePath: displayPath,
    sourceSampleRateLabel: sourceSampleRateLabel,
    sourceBitDepthLabel: sourceBitDepthLabel,
    sourceBitrateLabel: sourceBitrateLabel,
    sourceChannelsLabel: sourceChannelsLabel,
    sourceCardSubtitle: sourceCardSubtitle,
    sourceCardBadge: sourceCardBadge,
    isLossless: lossless,
    isDsd: isDsd,
    dspActive: dspActive,
    dspCardSubtitle: dspCardSubtitle,
    dspFields: dspFields,
    outputAvailable: outputAvailable,
    outputName: outputName,
    outputFormatLabel: outputFormatLabel,
    outputSampleRateLabel: outputSampleRateLabel,
    outputChannelsLabel: outputChannelsLabel,
    outputCardSubtitle: outputCardSubtitle,
    outputCardBadge: outputCardBadge,
    isBitPerfect: isBitPerfect,
    sourceFields: sourceFields,
    outputFields: outputFields,
  );
}
