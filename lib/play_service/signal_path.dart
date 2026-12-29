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

/// 输出节点图标样式。
enum SignalPathOutputIconKind {
  directPcm,
  usbExclusive,
  dsd,
  waveform,
}

/// 完整 6 级音频信号路径快照：
/// 音源 → BASS CORE → 播放流 → 采样率转换 → 数字信号处理 (DSP) → 输出。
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
    required this.dspHeaderTitle,
    required this.dspHeaderSubtitle,
    required this.dspCardSubtitle,
    required this.outputAvailable,
    required this.outputName,
    required this.outputFormatLabel,
    required this.outputSampleRateLabel,
    required this.outputChannelsLabel,
    required this.outputCardSubtitle,
    required this.outputCardBadge,
    required this.outputIconKind,
    required this.isBitPerfect,
    required this.sourceFields,
    required this.engineFields,
    required this.streamFields,
    required this.resampleFields,
    required this.dspFields,
    required this.outputFields,
  });

  final bool hasSource;
  final String sourceCodec;
  final String sourcePath;
  final String sourceSampleRateLabel;
  final String sourceBitDepthLabel;
  final String sourceBitrateLabel;
  final String sourceChannelsLabel;
  final String sourceCardSubtitle;
  final String sourceCardBadge;
  final bool isLossless;
  final bool isDsd;

  final bool dspActive;
  final String dspHeaderTitle;
  final String dspHeaderSubtitle;
  final String dspCardSubtitle;

  final bool outputAvailable;
  final String outputName;
  final String outputFormatLabel;
  final String outputSampleRateLabel;
  final String outputChannelsLabel;
  final String outputCardSubtitle;
  final String outputCardBadge;
  final SignalPathOutputIconKind outputIconKind;
  final bool isBitPerfect;

  /// Stage 1: 音源
  final List<SignalPathField> sourceFields;

  /// Stage 2: BASS CORE（核心引擎信息）
  final List<SignalPathField> engineFields;

  /// Stage 3: 播放流
  final List<SignalPathField> streamFields;

  /// Stage 4: 采样率转换
  final List<SignalPathField> resampleFields;

  /// Stage 5: 数字信号处理 (DSP)
  final List<SignalPathField> dspFields;

  /// Stage 6: 输出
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
  if ((ctype & 0x40000) != 0) return "WAV";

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

/// 根据 BASS `ctype` 返回实际解码器名称。
String resolveDecoderLabel(int ctype, String codec) {
  if (ctype == bass_const.BASS_CTYPE_STREAM_DSD || codec == "DSD") {
    return "BASSDSD 解码器";
  }
  switch (ctype) {
    case 0x10900:
    case 0x10901:
      return "BASSFLAC 解码器";
    case 0x10700:
      return "BASSAPE 解码器";
    case 0x10500:
      return "BASSWV 解码器";
    case 0x10E00:
      return "BASSALAC 解码器";
    case 0x11200:
      return "BASSOPUS 解码器";
    case 0x10D00:
      return "BASSMIDI 解码器";
  }
  return "BASS 默认音频解码";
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

/// 声道数格式化（与截图一致：`2 声道` / `1 声道` / `—`）。
String formatChannelCount(int channels) {
  if (channels <= 0) return "—";
  return "$channels 声道";
}

/// DSD 比特率格式化（如 `2822400` → `2.8 MHz (DSD64)`）。
String formatDsdRateLabel(int dsdBitRate) {
  if (dsdBitRate < 2000000) return "—";
  final mult = dsdMultipleFromBitRate(dsdBitRate);
  final mhz = (dsdBitRate / 1000000.0).toStringAsFixed(1);
  return mult > 0 ? "$mhz MHz (DSD$mult)" : "$mhz MHz";
}

/// Direct PCM 编码中文描述（与截图 `32 位浮点 PCM` 风格一致）。
String _directPcmEncodingChinese(int encoding, int bits) {
  switch (encoding) {
    case kDirectPcmEncPcm16:
      return "16 位整型 PCM";
    case kDirectPcmEncPcm24:
      return "24 位整型 PCM";
    case kDirectPcmEncPcm32:
      return "32 位整型 PCM";
    case kDirectPcmEncPcmFloat:
      return "32 位浮点 PCM";
    default:
      return bits > 0 ? "$bits 位整型 PCM" : "—";
  }
}

/// WASAPI 硬件协商格式中文描述。
String _wasapiFormatChinese(int format) {
  switch (format) {
    case 0: // BASS_WASAPI_FORMAT_FLOAT
      return "32 位浮点 PCM";
    case 1: // BASS_WASAPI_FORMAT_8BIT
      return "8 位整型 PCM";
    case 2: // BASS_WASAPI_FORMAT_16BIT
      return "16 位整型 PCM";
    case 3: // BASS_WASAPI_FORMAT_24BIT
      return "24 位整型 PCM";
    case 4: // BASS_WASAPI_FORMAT_32BIT
      return "32 位整型 PCM";
    default:
      return "32 位浮点 PCM";
  }
}

/// 构建完整 6 级实时音频信号路径快照。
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
  String bassVersion = "",
  String appVersion = "",
  int usbBufferedMs = 0,
  UsbDsdMode usbDsdMode = UsbDsdMode.pcm,
  int windowsOutputRate = 0,
  int windowsOutputChannels = 0,
  int windowsWasapiFormat = -1,
  int windowsBufferMs = 0,
  String windowsDeviceName = "",
  bool isLinux = false,
  int linuxOutputRate = 0,
  int linuxOutputChannels = 0,
  int linuxBufferMs = 0,
  String linuxDeviceName = "",
  String linuxDriver = "",
  bool linuxAlsaExclusive = false,
  String linuxSoundServer = "",
}) {
  final versionText = [
    if (bassVersion.isNotEmpty) "BASS $bassVersion",
    if (appVersion.isNotEmpty) "v$appVersion",
  ].join(" · ");
  final resolvedVersion = versionText.isNotEmpty ? versionText : "BASS 2.4";
  final sysRateLabel = sharedMixRate > 0 ? usbRateLabel(sharedMixRate) : "—";

  if (nowPlaying == null) {
    return SignalPathSnapshot(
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
      dspHeaderTitle: "Coriander Audio DSP",
      dspHeaderSubtitle: "Original Sound",
      dspCardSubtitle: "—",
      outputAvailable: false,
      outputName: "输出不可用",
      outputFormatLabel: "—",
      outputSampleRateLabel: "—",
      outputChannelsLabel: "—",
      outputCardSubtitle: "—",
      outputCardBadge: "—",
      outputIconKind: SignalPathOutputIconKind.waveform,
      isBitPerfect: false,
      sourceFields: const [
        SignalPathField("路径", "—"),
        SignalPathField("编码", "—"),
        SignalPathField("采样率", "—"),
        SignalPathField("位深", "位深未知"),
        SignalPathField("比特率", "—"),
      ],
      engineFields: [
        SignalPathField("当前版本", resolvedVersion),
        const SignalPathField("解码器", "BASS 默认音频解码"),
        const SignalPathField("音频会话", "—"),
        const SignalPathField("解码格式", "32 位浮点 PCM"),
        const SignalPathField("DSP 浮点处理", "已禁用"),
        const SignalPathField("初始化采样率", "—"),
        SignalPathField("系统推荐输出采样率", sysRateLabel),
      ],
      streamFields: const [
        SignalPathField("采样率", "—"),
        SignalPathField("比特率", "—"),
        SignalPathField("通道数", "—"),
        SignalPathField("混音器输出格式", "—"),
      ],
      resampleFields: const [
        SignalPathField("混音器", "—"),
        SignalPathField("输出", "—"),
        SignalPathField("插值算法", "—"),
      ],
      dspFields: const [
        SignalPathField("音量平衡", "已禁用"),
        SignalPathField("音量控制", "—"),
        SignalPathField("播放速度", "1.0×"),
      ],
      outputFields: const [
        SignalPathField("音频输出模式", "输出不可用"),
        SignalPathField("缓冲区水位", "—"),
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
  final isDsd = (sourceFormat?.isDsd ?? false) ||
      codec == "DSD" ||
      isDsdFilePath(nowPlaying.path);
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
  final origFloat = sourceFormat?.origFloat ?? false;
  final String sourceBitDepthLabel;
  if (isDsd) {
    sourceBitDepthLabel = dsdMult > 0 ? "1 位 (DSD$dsdMult)" : "1 位 (DSD)";
  } else if (origBits > 0) {
    sourceBitDepthLabel = origFloat ? "$origBits 位浮点" : "$origBits 位";
  } else {
    sourceBitDepthLabel = "位深未知";
  }

  final fileBitrate = nowPlaying.bitrate;
  final sourceBitrateLabel =
      (fileBitrate != null && fileBitrate > 0) ? "$fileBitrate kbps" : "—";
  final liveStreamBitrate = (sourceFormat != null && sourceFormat.streamBitrateKbps > 0)
      ? sourceFormat.streamBitrateKbps
      : (fileBitrate ?? 0);
  final streamBitrateLabel =
      liveStreamBitrate > 0 ? "$liveStreamBitrate kbps" : "—";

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

  // ---------- 2. 输出与引擎参数推导 ----------
  bool outputAvailable = streamLoaded;
  String outputName = "输出不可用";
  String outputModeShort = "输出不可用";
  String outputFormatLabel = "—";
  String outputSampleRateLabel = "—";
  String requestedRateLabel =
      sourceRateHz > 0 ? usbRateLabel(sourceRateHz) : "—";
  String requestedFormatLabel = "自动";
  String requestedFlagLabel = "—";
  String actualFlagLabel = "—";
  String bufferLevelLabel = "—";
  String outputChannelsLabel = "—";
  String outputCardSubtitle = "—";
  String outputCardBadge = "—";
  String outputDeviceName = "";
  String audioSessionLabel = "系统托管";
  String initRateLabel = sourceRateHz > 0 ? usbRateLabel(sourceRateHz) : "—";
  String outputEngineLabel = "系统共享音频栈";
  SignalPathOutputIconKind outputIconKind = SignalPathOutputIconKind.waveform;
  bool isDsdPassthrough = false;
  bool isBitPerfect = false;
  bool hasResampling = false;
  String resampleAlgoLabel = "—";
  int mixerRateHz = sourceRateHz;
  int outputRateHz = sourceRateHz;

  if (!streamLoaded) {
    outputAvailable = false;
    outputName = "输出不可用";
    outputModeShort = "输出不可用";
    audioSessionLabel = "—";
  } else if (isAndroid && exclusiveMode) {
    final usb = usbStatus;
    final dacName =
        (usb != null && usb.dacName.isNotEmpty) ? usb.dacName : "USB DAC";
    outputDeviceName = dacName;
    outputModeShort = "USB 独占";
    outputEngineLabel = "USB 独占 (usbfs)";
    audioSessionLabel = "USB 独占直通";
    requestedFlagLabel = "EXCLUSIVE";
    requestedFormatLabel = isDsd ? usbDsdMode.label : "自动";
    outputIconKind = SignalPathOutputIconKind.usbExclusive;

    if (usbExclusiveOpened && usb != null && usb.rate > 0) {
      outputAvailable = true;
      outputName = "USB 独占 · $dacName";
      isDsdPassthrough = usb.isDsdPassthrough;
      outputRateHz = usb.rate;
      initRateLabel = usbRateLabel(usb.rate);
      if (usbBufferedMs > 0) {
        bufferLevelLabel = "$usbBufferedMs ms";
      }
      if (isDsdPassthrough) {
        outputIconKind = SignalPathOutputIconKind.dsd;
        outputFormatLabel =
            "DSD${usb.dsdMultiple} · ${usbDsdWireLabel(usb.dsdWireMode)}";
        requestedRateLabel = usbRateLabel(usb.rate);
        outputSampleRateLabel =
            "${usbRateLabel(usb.rate)} (${usbDsdWireLabel(usb.dsdWireMode)})";
        outputCardBadge = usbDsdWireLabel(usb.dsdWireMode);
        actualFlagLabel = usb.dsdWireMode == kUsbDsdWireNative
            ? "NATIVE DSD"
            : (usb.dsdWireMode == kUsbDsdWireDcs ? "dCS (0xAA)" : "DoP");
      } else {
        outputFormatLabel = "${usb.bitDepth} 位整型 PCM";
        outputSampleRateLabel = usbRateLabel(usb.rate);
        actualFlagLabel = "EXCLUSIVE";
      }
      outputChannelsLabel = formatChannelCount(usb.channels);
      outputCardSubtitle = "$dacName · ${usb.formatLabel}";
    } else {
      outputAvailable = true;
      outputName = "USB 独占（待播放）";
      outputCardSubtitle = "$dacName · 开始播放后协商";
      outputCardBadge = "USB";
      actualFlagLabel = "PENDING";
    }
  } else if (isAndroid && androidOutput == AndroidAudioOutput.direct) {
    outputModeShort = "Direct PCM";
    outputEngineLabel = "Direct PCM (AudioTrack)";
    requestedFormatLabel = "自动";
    requestedFlagLabel = "DIRECT";
    outputIconKind = SignalPathOutputIconKind.directPcm;

    if (directPcmStatus != null && directPcmStatus.rate > 0) {
      outputAvailable = true;
      outputDeviceName = directPcmStatus.deviceName;
      outputName = directPcmStatus.isDirect
          ? "Direct PCM（直出）"
          : "Direct PCM（系统托管）";
      outputFormatLabel = _directPcmEncodingChinese(
        directPcmStatus.encoding,
        directPcmStatus.bitDepth,
      );
      outputRateHz = directPcmStatus.rate;
      initRateLabel = directPcmStatus.rateLabel;
      requestedRateLabel = directPcmStatus.sourceRate > 0
          ? usbRateLabel(directPcmStatus.sourceRate)
          : directPcmStatus.rateLabel;
      outputSampleRateLabel = directPcmStatus.rateLabel;
      outputChannelsLabel = formatChannelCount(directPcmStatus.channels);
      if (directPcmStatus.sessionId > 0) {
        audioSessionLabel = "${directPcmStatus.sessionId}";
      }
      if (directPcmStatus.bufferMs > 0) {
        bufferLevelLabel = "${directPcmStatus.bufferMs} ms";
      }
      actualFlagLabel = directPcmStatus.isDirect ? "DIRECT" : "MIXED";
      // 未命中真直出（系统托管 MIXER）且源采样率与系统混音采样率不同时，
      // 如实标记系统重采样，避免把 AudioFlinger MIXER 误报为位完美。
      if (!directPcmStatus.isDirect &&
          sourceRateHz > 0 &&
          sharedMixRate > 0 &&
          sourceRateHz != sharedMixRate) {
        hasResampling = true;
        mixerRateHz = sharedMixRate;
        resampleAlgoLabel = "系统 AudioFlinger 重采样";
      }
      outputCardSubtitle = [
        directPcmStatus.isDirect ? "Direct PCM" : "系统托管",
        "${directPcmStatus.rateLabel} / ${directPcmStatus.encodingLabel}",
        if (outputDeviceName.isNotEmpty) outputDeviceName,
      ].join(" · ");
      outputCardBadge = directPcmStatus.isDirect ? "直出" : "PCM";
    } else if (directPcmTrackFallback) {
      outputAvailable = true;
      outputModeShort = "AAudio（Direct 回退）";
      outputName = "共享回退（AAudio）";
      outputEngineLabel = "AAudio (回退)";
      outputFormatLabel = "32 位浮点 PCM";
      outputRateHz = sharedMixRate > 0 ? sharedMixRate : sourceRateHz;
      initRateLabel =
          sharedMixRate > 0 ? usbRateLabel(sharedMixRate) : initRateLabel;
      outputSampleRateLabel =
          sharedMixRate > 0 ? "${usbRateLabel(sharedMixRate)} (系统)" : "—";
      outputChannelsLabel = formatChannelCount(srcChans);
      actualFlagLabel = "FALLBACK";
      outputCardSubtitle = "Direct PCM 回退 · 系统共享输出";
      outputCardBadge = "回退";
      hasResampling = sourceRateHz > 0 &&
          sharedMixRate > 0 &&
          sourceRateHz != sharedMixRate;
      if (hasResampling) resampleAlgoLabel = "系统音频栈重采样";
    } else {
      outputAvailable = true;
      outputName = "Direct PCM（待播放）";
      outputSampleRateLabel = sharedOutputRate > 0
          ? usbRateLabel(sharedOutputRate)
          : (sourceRateHz > 0 ? "${usbRateLabel(sourceRateHz)} (请求)" : "—");
      outputChannelsLabel = formatChannelCount(srcChans);
      actualFlagLabel = "PENDING";
      outputCardSubtitle = "高清直出 · 默认请求音源采样率";
      outputCardBadge = "直出";
    }
  } else if (isAndroid) {
    outputAvailable = true;
    outputModeShort = androidOutput.label;
    outputName = "${androidOutput.label}（系统混音）";
    outputEngineLabel = "${androidOutput.label} (共享)";
    outputDeviceName = sharedOutputDeviceName;
    outputFormatLabel = "32 位浮点 PCM";
    requestedFlagLabel = "SHARED";
    actualFlagLabel = "SHARED";
    final outHz = sharedMixRate > 0 ? sharedMixRate : sourceRateHz;
    outputRateHz = outHz;
    initRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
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
    if (hasResampling) resampleAlgoLabel = "系统 AudioFlinger 重采样";
  } else if (isLinux && (linuxAlsaExclusive || exclusiveMode)) {
    outputAvailable = true;
    outputModeShort = "ALSA 独占";
    outputName = "ALSA 硬件直通";
    outputEngineLabel = "ALSA Direct (Hardware)";
    audioSessionLabel =
        linuxDriver.isNotEmpty ? "ALSA $linuxDriver" : "ALSA 硬件直通";
    outputDeviceName = linuxDeviceName;
    requestedFlagLabel = "ALSA_DIRECT";
    actualFlagLabel = "ALSA_DIRECT";
    outputFormatLabel = "32 位浮点 PCM";
    final outHz = linuxOutputRate > 0 ? linuxOutputRate : sourceRateHz;
    final outCh = linuxOutputChannels > 0 ? linuxOutputChannels : srcChans;
    outputRateHz = outHz;
    initRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(outCh);
    if (linuxBufferMs > 0) {
      bufferLevelLabel = "$linuxBufferMs ms";
    }
    outputCardSubtitle = [
      "ALSA 独占",
      if (outputSampleRateLabel != "—") outputSampleRateLabel,
      if (outputDeviceName.isNotEmpty) outputDeviceName,
    ].join(" · ");
    outputCardBadge = "独占";
    hasResampling = sourceRateHz > 0 && outHz > 0 && sourceRateHz != outHz;
    if (hasResampling) resampleAlgoLabel = "ALSA / BASS 重采样";
  } else if (isLinux) {
    outputAvailable = true;
    final lowerName = linuxDeviceName.toLowerCase();
    final lowerDriver = linuxDriver.toLowerCase();
    final backendName = lowerName.contains("pipewire") ||
            lowerDriver.contains("pipewire")
        ? "PipeWire"
        : (lowerName.contains("pulse") || lowerDriver.contains("pulse"))
            ? "PulseAudio"
            : (linuxSoundServer.isNotEmpty ? linuxSoundServer : "ALSA");
    outputModeShort = "$backendName 共享";
    outputName = "Linux 共享输出 ($backendName)";
    outputEngineLabel = "Linux $backendName (共享)";
    audioSessionLabel = "$backendName 共享会话";
    outputDeviceName = (linuxDeviceName.isEmpty || lowerName == "default")
        ? "$backendName 默认设备"
        : linuxDeviceName;
    requestedFlagLabel = "SHARED";
    actualFlagLabel = "SHARED";
    outputFormatLabel = "32 位浮点 PCM";
    final outHz = linuxOutputRate > 0
        ? linuxOutputRate
        : (sharedMixRate > 0 ? sharedMixRate : sourceRateHz);
    final outCh = linuxOutputChannels > 0 ? linuxOutputChannels : srcChans;
    outputRateHz = outHz;
    initRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(outCh);
    if (linuxBufferMs > 0) {
      bufferLevelLabel = "$linuxBufferMs ms";
    }
    outputCardSubtitle = [
      "$backendName 共享",
      if (outputSampleRateLabel != "—") outputSampleRateLabel,
      if (outputDeviceName.isNotEmpty) outputDeviceName,
    ].join(" · ");
    outputCardBadge = backendName;
    hasResampling = sourceRateHz > 0 && outHz > 0 && sourceRateHz != outHz;
    if (hasResampling) resampleAlgoLabel = "$backendName 混音器重采样";
  } else if (exclusiveMode) {
    outputAvailable = true;
    outputModeShort = "WASAPI 独占";
    outputName = "WASAPI 独占";
    outputEngineLabel = "WASAPI Exclusive";
    audioSessionLabel = "WASAPI 独占会话";
    outputDeviceName = windowsDeviceName;
    requestedFlagLabel = "EXCLUSIVE";
    actualFlagLabel = "EXCLUSIVE";
    final outHz = windowsOutputRate > 0
        ? windowsOutputRate
        : (wasapiOutputRate > 0 ? wasapiOutputRate : sourceRateHz);
    final outCh = windowsOutputChannels > 0
        ? windowsOutputChannels
        : (wasapiOutputChannels > 0 ? wasapiOutputChannels : srcChans);
    outputRateHz = outHz;
    initRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputFormatLabel = _wasapiFormatChinese(windowsWasapiFormat);
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(outCh);
    if (windowsBufferMs > 0) {
      bufferLevelLabel = "$windowsBufferMs ms";
    }
    outputCardSubtitle = [
      "WASAPI 独占",
      if (outputSampleRateLabel != "—") outputSampleRateLabel,
      if (outputDeviceName.isNotEmpty) outputDeviceName,
    ].join(" · ");
    outputCardBadge = "独占";
    hasResampling = sourceRateHz > 0 && outHz > 0 && sourceRateHz != outHz;
    if (hasResampling) resampleAlgoLabel = "BASSMIX 线性重采样";
  } else {
    outputAvailable = true;
    outputModeShort = "WASAPI 共享";
    outputName = "Windows 共享输出";
    outputEngineLabel = "Windows WASAPI (共享)";
    outputDeviceName = windowsDeviceName;
    requestedFlagLabel = "SHARED";
    actualFlagLabel = "SHARED";
    outputFormatLabel = "32 位浮点 PCM";
    final outHz = windowsOutputRate > 0
        ? windowsOutputRate
        : (sharedMixRate > 0 ? sharedMixRate : sourceRateHz);
    final outCh = windowsOutputChannels > 0 ? windowsOutputChannels : srcChans;
    outputRateHz = outHz;
    initRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputSampleRateLabel = outHz > 0 ? usbRateLabel(outHz) : "—";
    outputChannelsLabel = formatChannelCount(outCh);
    if (windowsBufferMs > 0) {
      bufferLevelLabel = "$windowsBufferMs ms";
    }
    outputCardSubtitle = [
      "WASAPI 共享",
      if (outputSampleRateLabel != "—") outputSampleRateLabel,
      if (outputDeviceName.isNotEmpty) outputDeviceName,
    ].join(" · ");
    outputCardBadge = "共享";
    hasResampling = sourceRateHz > 0 && outHz > 0 && sourceRateHz != outHz;
    if (hasResampling) resampleAlgoLabel = "Windows 共享混音器重采样";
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
  if (isDsdToPcm && resampleAlgoLabel == "—") {
    resampleAlgoLabel = "BASSDSD 抽取滤波 (DSD → PCM)";
  }

  final String decodeFormatLabel =
      isDsdPassthrough ? "1 位原始 DSD" : "32 位浮点 PCM";

  final String balanceLabel;
  if (isDsdPassthrough) {
    balanceLabel = "已旁路（DSD 直通）";
  } else if (volumeBalanceBypassed) {
    balanceLabel = "已旁路（位完美）";
  } else if (hasBalance && gainDb != null) {
    final sign = gainDb >= 0 ? "+" : "";
    balanceLabel = "$sign${gainDb.toStringAsFixed(1)} dB";
  } else if (volumeBalanceEnabled) {
    balanceLabel = "已启用（0.0 dB）";
  } else {
    balanceLabel = "已禁用";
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

  final dspActiveItems = <String>[
    if (isDsdToPcm) "DSD → PCM",
    if (hasBalance) "音量平衡 $balanceLabel",
    if (digitalAttenuated) "数字音量 $volPct%",
    if (hasDuck) "焦点压低音量",
    if (hasResampling) "重采样",
  ];
  final dspActive = dspActiveItems.isNotEmpty;
  final dspFloatProcessing =
      !isDsdPassthrough && (hasBalance || digitalAttenuated || hasDuck);

  if (isAndroid && exclusiveMode && usbExclusiveOpened) {
    isBitPerfect = isDsdPassthrough || !dspActive;
    if (isBitPerfect && !isDsdPassthrough) {
      outputCardBadge = "位完美";
      actualFlagLabel = "BIT-PERFECT";
    }
  } else if (isAndroid &&
      !exclusiveMode &&
      androidOutput == AndroidAudioOutput.direct &&
      (directPcmStatus?.isDirect ?? false) &&
      !dspActive) {
    isBitPerfect = true;
  } else if (isLinux && (linuxAlsaExclusive || exclusiveMode) && !dspActive) {
    isBitPerfect = true;
    outputCardBadge = "位完美";
    actualFlagLabel = "BIT-PERFECT";
  }

  final String dspCardSubtitle;
  if (isDsdPassthrough) {
    dspCardSubtitle = "DSD 原生直通（无 PCM 处理）";
  } else if (dspActiveItems.isNotEmpty) {
    dspCardSubtitle = dspActiveItems.join(" · ");
  } else if (isBitPerfect) {
    dspCardSubtitle = "Original Sound（位完美）";
  } else {
    dspCardSubtitle = "Original Sound";
  }

  final dspHeaderTitle = "Coriander Audio DSP";
  final dspHeaderSubtitle =
      dspActive ? dspActiveItems.join(" · ") : "Original Sound";

  // ---------- 组装 6 级详情字段 ----------
  final engineFields = <SignalPathField>[
    SignalPathField("当前版本", resolvedVersion),
    SignalPathField("解码器", resolveDecoderLabel(ctype, codec)),
    SignalPathField("音频会话", audioSessionLabel),
    SignalPathField("解码格式", decodeFormatLabel),
    SignalPathField("DSP 浮点处理", dspFloatProcessing ? "已启用" : "已禁用"),
    SignalPathField("初始化采样率", initRateLabel),
    SignalPathField("系统推荐输出采样率", sysRateLabel),
    SignalPathField("输出后端引擎", outputEngineLabel),
  ];

  final streamRateLabel = isDsdPassthrough
      ? formatDsdRateLabel(dsdBitRate)
      : (mixerRateHz > 0 ? usbRateLabel(mixerRateHz) : "—");
  final streamFields = <SignalPathField>[
    SignalPathField("采样率", streamRateLabel),
    SignalPathField("比特率", streamBitrateLabel),
    SignalPathField("通道数", sourceChannelsLabel),
    SignalPathField("混音器输出格式", decodeFormatLabel),
  ];

  final resampleFields = <SignalPathField>[
    SignalPathField("混音器", streamRateLabel),
    SignalPathField(
      "输出",
      outputRateHz > 0 ? usbRateLabel(outputRateHz) : outputSampleRateLabel,
    ),
    SignalPathField("插值算法", resampleAlgoLabel),
  ];

  final dspFields = <SignalPathField>[
    SignalPathField("音量平衡", balanceLabel),
    SignalPathField("音量控制", volumeControlLabel),
    if (hasDuck) const SignalPathField("音频焦点衰减", "已启用 (-12 dB)"),
    const SignalPathField("播放速度", "1.0×"),
  ];

  final outputFields = <SignalPathField>[
    SignalPathField("音频输出模式", outputModeShort),
    SignalPathField("缓冲区水位", bufferLevelLabel),
    SignalPathField("请求采样率", requestedRateLabel),
    SignalPathField("请求格式", requestedFormatLabel),
    SignalPathField("请求输出标志", requestedFlagLabel),
    SignalPathField("设备实际输出", outputSampleRateLabel),
    SignalPathField("输出格式", outputFormatLabel),
    SignalPathField("通道数", outputChannelsLabel),
    SignalPathField("输出标志", actualFlagLabel),
    if (outputDeviceName.isNotEmpty) SignalPathField("输出设备", outputDeviceName),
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
    dspHeaderTitle: dspHeaderTitle,
    dspHeaderSubtitle: dspHeaderSubtitle,
    dspCardSubtitle: dspCardSubtitle,
    outputAvailable: outputAvailable,
    outputName: outputName,
    outputFormatLabel: outputFormatLabel,
    outputSampleRateLabel: outputSampleRateLabel,
    outputChannelsLabel: outputChannelsLabel,
    outputCardSubtitle: outputCardSubtitle,
    outputCardBadge: outputCardBadge,
    outputIconKind: outputIconKind,
    isBitPerfect: isBitPerfect,
    sourceFields: sourceFields,
    engineFields: engineFields,
    streamFields: streamFields,
    resampleFields: resampleFields,
    dspFields: dspFields,
    outputFields: outputFields,
  );
}
