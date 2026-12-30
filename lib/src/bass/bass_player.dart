// ignore_for_file: constant_identifier_names

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/linux_media_session.dart';
import 'package:coriander_player/play_service/audio_output_bridge.dart';
import 'package:coriander_player/src/bass/bass_mix.dart' as BASS_MIX;
import 'package:coriander_player/src/bass/bass_wasapi.dart' as BASS;
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/exclusive_format.dart';
import 'package:coriander_player/src/bass/usb_exclusive.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:coriander_player/utils.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:path/path.dart' as path;
import 'package:coriander_player/src/bass/bass.dart' as BASS;
import 'dart:ffi' as ffi;

enum PlayerState {
  /// stop() has been called or the end of an audio has been reached
  stopped,

  /// start() has been called
  playing,

  /// pause() has been called
  paused,

  /// BASS_Pause() has been called or stopping unexpectedly (eg. a USB soundcard being disconnected).
  /// In either case, playback will be resumed by BASS_Start.
  pausedDevice,

  ///Playback of the stream has been stalled due to a lack of sample data.
  ///Playback will automatically resume once there is sufficient data to do so.
  stalled,

  /// the end of an audio has been reached
  completed,

  unknown,
}

/// 安卓音频输出后端（BASS_Init 选项）
enum AndroidAudioOutput {
  /// AAudio（Android 8.1+ 默认，低延迟 fastpath）
  aaudio,

  /// OpenSL ES
  opensles,

  /// Direct（高清直出 Direct PCM，仅安卓）：BASS 纯解码 + 原生 AudioTrack，
  /// 默认请求音源原始采样率与高精度位深，实际输出采样率与路由由系统决定。
  direct,

  /// AudioTrack
  audiotrack;

  static AndroidAudioOutput fromString(String? value) {
    for (final v in AndroidAudioOutput.values) {
      if (v.name == value) return v;
    }
    return AndroidAudioOutput.aaudio;
  }
}

extension AndroidAudioOutputLabel on AndroidAudioOutput {
  String get label {
    switch (this) {
      case AndroidAudioOutput.aaudio:
        return "AAudio";
      case AndroidAudioOutput.opensles:
        return "OpenSL ES";
      case AndroidAudioOutput.direct:
        return "Direct";
      case AndroidAudioOutput.audiotrack:
        return "AudioTrack";
    }
  }
}

const BASS_PLUGINS = [
  "BASS\\bassape.dll",
  "BASS\\bassdsd.dll",
  "BASS\\bassflac.dll",
  "BASS\\bassmidi.dll",
  "BASS\\bassopus.dll",
  "BASS\\basswv.dll"
];

/// 安卓上插件以短名加载（BASS 会自动补全 lib 前缀与 .so 后缀）
const BASS_PLUGINS_ANDROID = [
  "bassalac",
  "bassape",
  "bassdsd",
  "bassflac",
  "bassmidi",
  "bassopus",
  "basswv",
];

/// Linux 解码插件动态库文件名列表（优先在可执行文件旁 `lib/`、`BASS/` 目录查找）。
const BASS_PLUGINS_LINUX = [
  "libbassflac.so",
  "libbassape.so",
  "libbassdsd.so",
  "libbassmidi.so",
  "libbassopus.so",
  "libbasswv.so",
  "libbassalac.so",
  "libbass_aac.so",
];

/// 从 ALSA 硬件驱动名（如 `"hw:1,0"`、`"plughw:2,0"`）解析声卡编号；非硬件设备返回 null。
int? parseAlsaCardIndex(String driver) {
  final m = RegExp(r'^(?:plug)?hw:(\d+)(?:,\d+)?$', caseSensitive: false)
      .firstMatch(driver.trim());
  if (m == null) return null;
  return int.tryParse(m.group(1)!);
}

/// 按当前运行平台解析 BASS 核心动态库路径，供 [BassPlayer] 与 [LoudnessService] 共用。
String resolveBassLibraryPath() {
  if (Platform.isAndroid) return "libbass.so";
  final exeDir = path.dirname(Platform.resolvedExecutable);
  if (Platform.isLinux) {
    final bundledLib = path.join(exeDir, "lib", "libbass.so");
    if (File(bundledLib).existsSync()) return bundledLib;
    final bassSubdir = path.join(exeDir, "BASS", "libbass.so");
    if (File(bassSubdir).existsSync()) return bassSubdir;
    return "libbass.so";
  }
  return path.join(exeDir, "BASS", "bass.dll");
}

/// Linux 输出设备信息（来自 `BASS_GetDeviceInfo`）。
class LinuxAudioDevice {
  const LinuxAudioDevice({
    required this.index,
    required this.name,
    required this.driver,
    required this.isDefault,
    required this.isAlsaHardware,
  });

  final int index;
  final String name;
  final String driver;
  final bool isDefault;
  final bool isAlsaHardware;
}

/// Linux 端实时 BASS / ALSA 输出设备遥测快照（供「信号路径」展示）。
class LinuxOutputInfo {
  const LinuxOutputInfo({
    this.rate = 0,
    this.channels = 0,
    this.bufferMs = 0,
    this.deviceName = "",
    this.driver = "",
    this.isAlsaExclusive = false,
    this.deviceIndex = -1,
    this.soundServer = "",
  });

  final int rate;
  final int channels;
  final int bufferMs;
  final String deviceName;
  final String driver;
  final bool isAlsaExclusive;
  final int deviceIndex;

  /// 当前 Linux 共享音频服务类型（`"PipeWire"` / `"PulseAudio"` / `"ALSA"`）。
  final String soundServer;
}

/// 根据用户偏好与硬件类型从 Linux 设备列表中挑选目标 ALSA 硬件直通设备（纯逻辑，便于单测）。
///
/// 优先级：
/// 1. 用户在设置页明确指定的 `preferredDriver`（如 `"hw:2,0"`）；
/// 2. 自动模式优先 USB Audio DAC，其次非 HDMI/DP 的模拟硬件设备，最后回退首个硬件设备。
LinuxAudioDevice? selectLinuxAlsaDevice(
  List<LinuxAudioDevice> devices, {
  String preferredDriver = "",
}) {
  final hw = devices.where((d) => d.isAlsaHardware).toList();
  if (hw.isEmpty) return null;
  final pref = preferredDriver.trim().toLowerCase();
  if (pref.isNotEmpty) {
    for (final d in hw) {
      if (d.driver.toLowerCase() == pref) return d;
    }
  }
  for (final d in hw) {
    if (d.name.toLowerCase().contains("usb")) return d;
  }
  for (final d in hw) {
    final lower = d.name.toLowerCase();
    if (!lower.contains("hdmi") && !lower.contains("displayport")) {
      return d;
    }
  }
  return hw.first;
}

/// 检测 Linux 运行时音频服务（PipeWire / PulseAudio / ALSA）。
///
/// 通过 `$XDG_RUNTIME_DIR` 下的 Unix socket 存在性判断，零子进程开销。
String detectLinuxSoundServer({
  String? xdgRuntimeDir,
  bool Function(String path)? pathExists,
}) {
  final exists = pathExists ??
      (String p) =>
          FileSystemEntity.typeSync(p, followLinks: true) !=
          FileSystemEntityType.notFound;
  final runtimeDir =
      (xdgRuntimeDir ?? Platform.environment["XDG_RUNTIME_DIR"] ?? "").trim();
  if (runtimeDir.isNotEmpty) {
    if (exists("$runtimeDir/pipewire-0")) return "PipeWire";
    if (exists("$runtimeDir/pulse/native")) return "PulseAudio";
  }
  return "ALSA";
}

/// 当前解码通道的原始音频格式信息（供「信号路径」面板实时展示）。
class BassSourceFormat {
  const BassSourceFormat({
    required this.freq,
    required this.chans,
    required this.origBits,
    required this.ctype,
    this.origFloat = false,
    this.dsdBitRate = 0,
    this.isDsdRaw = false,
    this.streamBitrateKbps = 0,
  });

  /// 解码采样率（Hz）；DSD 原始流时为字节帧率，真实码率见 [dsdBitRate]。
  final int freq;

  /// 声道数。
  final int chans;

  /// 源文件原始位深（16/24/32；0 表示未知或有损压缩格式；已屏蔽 `BASS_ORIGRES_FLOAT` 高位）。
  final int origBits;

  /// 源文件原始格式是否为浮点（`BASS_ORIGRES_FLOAT`）。
  final bool origFloat;

  /// BASS `BASS_CHANNELINFO.ctype`。
  final int ctype;

  /// DSD 原始比特率（Hz，如 DSD64 = 2822400）；非 DSD 为 0。
  final int dsdBitRate;

  /// 当前流是否以 `BASS_DSD_RAW` 原始 1-bit 模式打开。
  final bool isDsdRaw;

  /// BASS 通道实时报告的流比特率（kbps；0 表示不可用）。
  final int streamBitrateKbps;

  bool get isDsd => ctype == BASS.BASS_CTYPE_STREAM_DSD || dsdBitRate >= 2000000;
}

/// Windows 端真实 BASS / WASAPI 输出设备遥测快照（供「信号路径」真实展示）。
class WindowsOutputInfo {
  const WindowsOutputInfo({
    this.rate = 0,
    this.channels = 0,
    this.wasapiFormat = -1,
    this.bufferMs = 0,
    this.mixRate = 0,
    this.deviceName = "",
  });

  /// 实际输出采样率（Hz）：共享模式来自 `BASS_GetInfo.freq`，独占模式来自 `BASS_WASAPI_GetInfo.freq`。
  final int rate;

  /// 实际输出通道数。
  final int channels;

  /// WASAPI 硬件协商格式（`BASS_WASAPI_FORMAT_*`，-1 表示共享模式/未知）。
  final int wasapiFormat;

  /// 实际延迟 / 缓冲区时长（ms）。
  final int bufferMs;

  /// Windows 默认输出设备系统混音器采样率（Hz）。
  final int mixRate;

  /// Windows 默认/当前音频输出设备名称。
  final String deviceName;
}

class BassPlayer {
  late final ffi.DynamicLibrary _bassLib;
  ffi.DynamicLibrary? _bassWasapiLib;
  late final BASS.Bass _bass;
  BASS.BassWasapi? _bassWasapi;

  /// BASSMIX 插件（可选）：独占模式下用于把源音频重采样到设备支持的格式。
  ffi.DynamicLibrary? _bassMixLib;
  BASS_MIX.BassMix? _bassMix;

  /// 安卓音频输出后端（AAudio / OpenSL ES / AudioTrack），Windows 下不使用。
  late AndroidAudioOutput androidOutput;

  /// 独占模式下接入 WASAPI 的混音流句柄（源解码通道 → 混音/重采样 → WASAPI）。
  int? _exclusiveMixer;
  int _wasapiOutputRate = 0;
  int _wasapiOutputChannels = 0;

  /// Linux ALSA 硬件直通设备索引（>0 表示选中了特定 `hw:` 设备；-1 表示默认共享输出）。
  int _linuxAlsaDeviceIndex = -1;
  int _linuxOutputRate = 0;

  /// 最近一次向 ALSA 硬件设备请求的采样率（避免定频 DAC 在切歌时反复无效重载）。
  int _linuxLastRequestedRate = 0;

  /// 用户指定的首选 ALSA 硬件驱动名（如 `"hw:2,0"`；空串表示自动优先 USB DAC）。
  String _linuxPreferredAlsaDriver = "";

  /// 检测到的 Linux 共享音频服务名（`"PipeWire"` / `"PulseAudio"` / `"ALSA"`）。
  late final String _linuxSoundServer =
      Platform.isLinux ? detectLinuxSoundServer() : "";

  /// 缓存的 Linux 输出设备遥测快照：仅在 `BASS_Init` / 独占切换 / 采样率切换时刷新，
  /// 避免在 UI 构建期（顶栏胶囊、设置页、信号路径面板）每次调用 `BASS_GetDeviceInfo` /
  /// `BASS_GetInfo` 触发约 18–21 ms 的同步 ALSA/PipeWire 查询阻塞主线程。
  LinuxOutputInfo? _cachedLinuxOutputInfo;

  /// 串行化 Linux 独占切换 / 设备热切换，防止并发开关导致 `BASS_Init(hw)` 与
  /// `ReleaseAudioDevice()` 竞争引发 WirePlumber EBUSY 将声卡 Profile 置为 off。
  Future<void>? _linuxExclusiveOp;
  bool _linuxExclusiveSwitching = false;

  late final int Function(int)? _bassSetDeviceFn = _lookupOptionalBassInt1('BASS_SetDevice');
  late final int Function()? _bassStopFn = _lookupOptionalBassVoid('BASS_Stop');

  int Function(int)? _lookupOptionalBassInt1(String symbol) {
    try {
      return _bassLib.lookupFunction<ffi.Int Function(ffi.Uint32), int Function(int)>(symbol);
    } catch (_) {
      return null;
    }
  }

  int Function()? _lookupOptionalBassVoid(String symbol) {
    try {
      return _bassLib.lookupFunction<ffi.Int Function(), int Function()>(symbol);
    } catch (_) {
      return null;
    }
  }

  /// 释放 Linux 上所有已初始化的 BASS 设备（含当前设备与其他残留设备索引），
  /// 确保 `/dev/snd/pcmC*D*` 与 `/dev/snd/controlC*` 在归还 ReserveDevice1 前彻底关闭。
  void _freeAllLinuxBassDevices() {
    if (!Platform.isLinux) return;
    _cachedLinuxOutputInfo = null;
    final setDev = _bassSetDeviceFn;
    final stopFn = _bassStopFn;
    final info = ffi.calloc<BASS.BASS_DEVICEINFO>();
    try {
      for (var i = 0; i < 64; i++) {
        if (_bass.BASS_GetDeviceInfo(i, info) == 0) break;
        if ((info.ref.flags & BASS.BASS_DEVICE_INIT) != 0) {
          if (setDev != null) {
            try {
              setDev(i);
            } catch (_) {}
          }
          if (stopFn != null) {
            try {
              stopFn();
            } catch (_) {}
          }
          try {
            _bass.BASS_Free();
          } catch (_) {}
        }
      }
    } catch (_) {
    } finally {
      ffi.calloc.free(info);
    }
    try {
      _bass.BASS_Free();
    } catch (_) {}
  }

  Future<T> _runLinuxExclusiveSerialized<T>(Future<T> Function() action) async {
    while (_linuxExclusiveOp != null) {
      await _linuxExclusiveOp;
    }
    final completer = Completer<void>();
    _linuxExclusiveOp = completer.future;
    _linuxExclusiveSwitching = true;
    try {
      return await action();
    } finally {
      _linuxExclusiveSwitching = false;
      _linuxExclusiveOp = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  String get linuxPreferredAlsaDriver => _linuxPreferredAlsaDriver;

  /// 安卓 USB 独占输出（位完美）的 native 封装；仅 Android 加载，缺失时为 null。
  AndroidUsbExclusiveOutput? _usbExclusive;

  /// 安卓高清直出（Direct PCM）原生 AudioTrack 封装；仅 Android 加载，缺失时为 null。
  AndroidDirectPcmOutput? _directPcm;

  /// Direct PCM 引擎是否已成功 `direct_pcm_open`（暂停时仍为 true）。
  bool _directPcmOpened = false;
  int _directPcmRate = 0;
  int _directPcmChannels = 0;
  int _directPcmBits = 0;
  int _directPcmRoutingRev = 0;
  DirectPcmStatus? _lastDirectPcmSnapshot;

  /// 当前曲目因系统拒绝该采样率的 AudioTrack 而临时回退到 BASS 共享输出时为 true；
  /// 切歌或切换输出后端时自动复位，下一曲继续尝试 Direct PCM。
  bool _directPcmTrackFallback = false;

  /// Direct PCM 路由或协商状态发生变化时通知上层刷新界面。
  void Function()? onDirectPcmStateChanged;

  /// USB 独占引擎是否已成功 `usb_open`（暂停时仍为 true）。
  bool _usbExclusiveOpened = false;

  /// USB 独占模式是否使用数字音量（BASS 解码端软件增益）。
  ///
  /// false 时优先走 DAC 硬件音量（Feature Unit，保持位完美）；
  /// DAC 不支持硬件音量时自动回退数字音量。
  bool _usbDigitalVolume = false;

  /// Kotlin 侧持有的 USB 设备文件描述符（native 只借用，不 close）。
  int? _usbFd;

  /// 最近一次 `usb_open` 协商出的输出格式（供信息行与 `playerState` 使用）。
  int _usbRate = 0;
  int _usbChannels = 0;
  int _usbBitDepth = 0;
  int _usbDsdWireMode = kUsbDsdWireNone;
  int _usbDsdMultiple = 0;

  /// USB 独占 DSD 用户配置（下次输出 DSD 时生效）。
  UsbDsdMode _usbDsdMode = UsbDsdMode.pcm;
  int _usbDsdTargetRate = 0;
  int _usbDopMaxRate = 0;
  int _usbNativeDsdMaxRate = 0;
  int _usbDsdSilenceMs = 80;

  /// 当前已加载流对应的 DSD 协商计划（非 DSD 或 DSD→PCM 时为 [UsbDsdPlan.pcmFallback]）。
  UsbDsdPlan _fDsdPlan = UsbDsdPlan.pcmFallback;
  int _fDsdBitRate = 0;

  String? _fPath;
  int? _fstream;

  /// 当前音源是否为网络流（URL）
  bool _fIsUrl = false;

  /// 单曲循环是否已通过 BASS_SAMPLE_LOOP 标志交给 BASS 原生循环。
  /// 新建解码流时会按该状态补设标志，避免曲末走 EOF→completed→重建通道。
  bool _loopCurrent = false;

  /// 加载代次。每次调用 [setSource]/[setSourceAsync] 自增，
  /// 用于识别异步创建网络流期间用户又切歌的情况（丢弃过期的流句柄）。
  int _loadGeneration = 0;

  /// 当前音源是否真正开始过播放。
  /// 网络流刚创建时可能瞬时报告 stopped（尚未缓冲/播放），
  /// 若此时误判为“播放完成”会触发自动切歌导致不停重播。
  /// 只有真正播放过（观察到 playing）之后，stopped 才视为播放结束。
  bool _hasStartedPlaying = false;

  /// 是否启用独占模式（Windows：WASAPI 独占；Android：USB 独占 · 位完美）。
  bool exclusiveMode = false;

  /// 当前是否处于非独占直通输出模式（仅安卓的 Direct 输出后端）。
  bool get sharedDirectOutput =>
      Platform.isAndroid && androidOutput == AndroidAudioOutput.direct;

  /// 当前是否实际走原生 AudioTrack Direct PCM 引擎（而非旧 BASS 共享回退）。
  bool get _useDirectPcmEngine =>
      Platform.isAndroid &&
      !exclusiveMode &&
      androidOutput == AndroidAudioOutput.direct &&
      !_directPcmTrackFallback &&
      (_directPcm?.isAvailable ?? false);

  /// 当前 BASS 通道是否以纯解码模式（BASS_STREAM_DECODE）创建。
  /// Linux 独占采用 ALSA 硬件设备直接 `BASS_Init`，仍使用常规播放通道，无需解码流。
  bool get _usesDecodeChannel =>
      (exclusiveMode && !Platform.isLinux) || _useDirectPcmEngine;

  /// 当前 Direct PCM 激活状态快照；未启用或未打开时为 null。
  DirectPcmStatus? get directPcmStatus =>
      (_useDirectPcmEngine && _directPcmOpened) ? _directPcm?.snapshot() : null;

  /// 当前共享输出请求的采样率（0 = 设备原生采样率）。
  int _sharedOutputRate = 0;

  /// 系统主混音器采样率（通常 48000）。
  int _sharedMixRate = 48000;

  /// 是否检测到 USB 音频输出设备。
  bool _sharedUsbConnected = false;

  /// USB 输出设备支持的采样率（升序）。
  List<int> _sharedUsbRates = const [];

  /// USB 输出设备名称。
  String _sharedUsbName = "";

  /// 用户音量（0~1，来自音量滑块），独立于音量平衡增益保存，
  /// 这样界面显示的是用户设置的音量而不是叠加平衡增益后的值。
  double _volumeDsp = AppPreference.instance.playbackPref.volumeDsp;

  /// 音量平衡增益（线性倍数，1.0 表示不调整）。
  double _balanceGain = 1.0;

  Timer? _positionUpdater;
  final _positionStreamController = StreamController<double>.broadcast();
  final _playerStateStreamController =
      StreamController<PlayerState>.broadcast();

  /// audio's length in seconds
  double get length => _fstream == null
      ? 1.0
      : _bass.BASS_ChannelBytes2Seconds(_fstream!,
          _bass.BASS_ChannelGetLength(_fstream!, BASS.BASS_POS_BYTE));

  /// current position in seconds
  double get position => _fstream == null
      ? 0.0
      : _bass.BASS_ChannelBytes2Seconds(_fstream!,
          _bass.BASS_ChannelGetPosition(_fstream!, BASS.BASS_POS_BYTE));

  PlayerState get playerState {
    if (_fstream == null) {
      return PlayerState.unknown;
    }

    if (Platform.isAndroid && exclusiveMode) {
      final active = _bass.BASS_ChannelIsActive(_fstream!);
      if (!_usbExclusiveOpened) {
        // 引擎尚未打开（刚 setSource / 切换曲目后）：解码通道会一直
        // 报告 PLAYING，不能作为界面状态依据，否则界面卡在「播放中」，
        // 点击按钮只会反复 pause() 而永远不会触发 start()。
        return active == BASS.BASS_ACTIVE_STOPPED
            ? PlayerState.stopped
            : PlayerState.paused;
      }
      final usb = _usbExclusive!;
      if (!usb.isStarted) return PlayerState.paused;
      if (active == BASS.BASS_ACTIVE_STOPPED) {
        // 解码已到 EOF，但环形缓冲 / 在途 URB 可能还有 1–2 秒数据：
        // 必须等引擎排空后才报告 stopped，否则自动切歌会提前 1–2 秒。
        return usb.isDrained ? PlayerState.stopped : PlayerState.playing;
      }
      return PlayerState.playing;
    }

    if (_useDirectPcmEngine) {
      final active = _bass.BASS_ChannelIsActive(_fstream!);
      if (!_directPcmOpened) {
        return active == BASS.BASS_ACTIVE_STOPPED
            ? PlayerState.stopped
            : PlayerState.paused;
      }
      final dp = _directPcm!;
      if (!dp.isStarted) return PlayerState.paused;
      if (active == BASS.BASS_ACTIVE_STOPPED) {
        return dp.isDrained ? PlayerState.stopped : PlayerState.playing;
      }
      return PlayerState.playing;
    }

    switch (_bass.BASS_ChannelIsActive(_fstream!)) {
      case BASS.BASS_ACTIVE_STOPPED:
        return PlayerState.stopped;
      case BASS.BASS_ACTIVE_PLAYING:
        if (exclusiveMode && Platform.isWindows && _bassWasapi != null) {
          /// wasapi exclusive's channel is a decoding channel,
          /// will be BASS_ACTIVE_PLAYING as long as there is still data to decode.
          /// So here we check BASS_WASAPI_IsStarted to
          /// judge between BASS_ACTIVE_PLAYING and BASS_ACTIVE_PAUSED
          return _bassWasapi!.BASS_WASAPI_IsStarted() == BASS.TRUE
              ? PlayerState.playing
              : PlayerState.paused;
        }
        return PlayerState.playing;
      case BASS.BASS_ACTIVE_PAUSED:
        return PlayerState.paused;
      case BASS.BASS_ACTIVE_PAUSED_DEVICE:
        return PlayerState.pausedDevice;
      case BASS.BASS_ACTIVE_STALLED:
        return PlayerState.stalled;
      default:
        return PlayerState.unknown;
    }
  }

  double get volumeDsp => _volumeDsp;

  /// update every 50ms（仅在播放中或进度/状态变化时推送）
  Stream<double> get positionStream => _positionStreamController.stream;

  Stream<PlayerState> get playerStateStream =>
      _playerStateStreamController.stream;

  bool _isBackground = false;
  bool _isWindowFocused = true;

  /// 切换安卓后台低功耗轮询模式：
  /// - 后台/锁屏时将轮询周期由 50ms 降为 250ms，且暂停向不可见 UI 推送高频进度流，
  ///   仅保留曲末自动切歌、状态变更与路由热插拔检测；
  /// - 回到前台时立即恢复 50ms 轮询并补推一次当前进度，界面进度与歌词无缝对齐。
  void setAppBackground(bool background) {
    if (_isBackground == background) return;
    _isBackground = background;
    if (Platform.isAndroid && !_usesDecodeChannel) {
      // 后台/息屏时适度放宽 BASS 内部更新周期（40ms -> 80ms，缓冲为 500ms 余量充足），
      // 显著降低 AAudio / OpenSL ES / AudioTrack 后台唤醒次数与耗电，同时保持零断流。
      try {
        _bass.BASS_SetConfig(
          BASS.BASS_CONFIG_UPDATEPERIOD,
          background ? 80 : 40,
        );
      } catch (_) {}
    }
    if (_positionUpdater != null) {
      _positionUpdater!.cancel();
      _positionUpdater = _getPositionUpdater();
    }
    if (!background) {
      _emitPosition();
    }
  }

  /// 桌面端窗口失焦/获焦切换：失焦时将进度轮询从 50ms 降频为 200ms，
  /// 保持分屏可见时的平滑进度显示，同时大幅减少后台播放的 GTK/EGL 唤醒与 CPU 占用。
  void setWindowFocused(bool focused) {
    if (_isWindowFocused == focused) return;
    _isWindowFocused = focused;
    if (!_isBackground && _positionUpdater != null) {
      _positionUpdater!.cancel();
      _positionUpdater = _getPositionUpdater();
    }
    if (focused && !_isBackground) {
      _emitPosition();
    }
  }

  /// 立即向进度流推送一次当前进度（若当前没有监听者则忽略）。
  ///
  /// 用于 seek / pause 等不会经过 50ms 轮询的场景：暂停时轮询定时器已取消，
  /// 若 seek 后不主动推送，界面进度条会一直停在旧位置（表现为拖动后回弹）。
  void _emitPosition() {
    if (_positionStreamController.isClosed) return;
    if (!_positionStreamController.hasListener) return;
    _positionStreamController.add(position);
  }

  Timer _getPositionUpdater() {
    PlayerState? lastState;
    double? lastPosition;
    final interval = _isBackground
        ? const Duration(milliseconds: 250)
        : (!_isWindowFocused
            ? const Duration(milliseconds: 200)
            : const Duration(milliseconds: 50));
    late final Timer timer;
    timer = Timer.periodic(
      interval,
      (timer) {
        if (_useDirectPcmEngine && _directPcmOpened) {
          final dp = _directPcm;
          if (dp != null) {
            final rev = dp.routingRevision;
            if (rev != _directPcmRoutingRev) {
              _directPcmRoutingRev = rev;
              reapplySharedDirectOutput();
            } else if (!_isBackground) {
              final snap = dp.snapshot();
              if (snap != _lastDirectPcmSnapshot) {
                _lastDirectPcmSnapshot = snap;
                onDirectPcmStateChanged?.call();
              }
            }
          }
        }

        final state = playerState;

        // 仅在前台且处于播放中、进度变化或状态变化时推送进度；
        // 后台/锁屏期间跳过向不可见界面推送高频进度，显著降低 Dart UI 线程 CPU 与耗电。
        if (!_isBackground && _positionStreamController.hasListener) {
          final pos = position;
          if (state == PlayerState.playing ||
              state != lastState ||
              pos != lastPosition) {
            lastPosition = pos;
            _positionStreamController.add(pos);
          }
        }

        if (state == PlayerState.stopped) {
          /// 只有真正播放过之后 stopped 才算播放完成，
          /// 避免网络流刚创建时的瞬时 stopped 被误判为完成而不停重播。
          if (_hasStartedPlaying) {
            // 只在本次停止时发送一次 completed，并停止轮询：
            // 否则每次 tick 都会重复发送 completed，触发多次自动切歌。
            _hasStartedPlaying = false;
            _playerStateStreamController.add(PlayerState.completed);
            timer.cancel();
            if (identical(_positionUpdater, timer)) {
              _positionUpdater = null;
            }
          }
        } else {
          if (state == PlayerState.playing) {
            _hasStartedPlaying = true;
          }

          /// 网络流（Jellyfin）从缓冲(stalled)转为实际播放(playing)时，
          /// BASS 不会主动通知，播放/暂停按钮会一直停在“播放”图标。
          /// 这里在轮询中监测状态变化并推送，保证控件与实际播放状态同步。
          if (state != lastState) {
            _playerStateStreamController.add(state);
          }
        }

        lastState = state;
      },
    );
    return timer;
  }

  void _bassInit({int? linuxDevice, int? linuxFreq, bool linuxForceFreq = false}) {
    if (Platform.isAndroid) {
      _initAndroidOutput();
      return;
    }
    if (Platform.isLinux) {
      final dev = linuxDevice ?? (exclusiveMode && _linuxAlsaDeviceIndex > 0 ? _linuxAlsaDeviceIndex : -1);
      final isHwExclusive = exclusiveMode && dev > 0;
      try {
        _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_DEFAULT, 1);
        if (!isHwExclusive) {
          // PipeWire / PulseAudio 经 ALSA 插件桥接时适当放宽设备与流缓冲，
          // 消除长时间播放、切歌及 Dart GC 期间的 PipeWire XRUN 欠载。
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_BUFFER, 60);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_PERIOD, 15);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_BUFFER, 500);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_UPDATEPERIOD, 25);
        } else {
          // ALSA 硬件直通独占：保持低延迟缓冲
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_BUFFER, 40);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_PERIOD, 10);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_BUFFER, 300);
          _bass.BASS_SetConfig(BASS.BASS_CONFIG_UPDATEPERIOD, 20);
        }
      } catch (_) {}
      final freq = (linuxFreq != null && linuxFreq > 0) ? linuxFreq : 48000;
      final flags = linuxForceFreq ? BASS.BASS_DEVICE_FREQ : 0;
      if (_bass.BASS_Init(dev, freq, flags, ffi.nullptr, ffi.nullptr) == 0) {
        final code = _bass.BASS_ErrorGetCode();
        // 设备已初始化时允许先释放后重连
        if (code == BASS.BASS_ERROR_ALREADY) {
          _bass.BASS_Free();
          if (_bass.BASS_Init(dev, freq, flags, ffi.nullptr, ffi.nullptr) != 0) {
            _refreshLinuxOutputInfo(fallbackFreq: freq);
            return;
          }
        }
        throw FormatException("Linux BASS_Init 失败（设备 $dev，错误码 ${_bass.BASS_ErrorGetCode()}）。");
      }
      _refreshLinuxOutputInfo(fallbackFreq: freq);
      return;
    }
    if (_bass.BASS_Init(
            1, 48000, BASS.BASS_DEVICE_REINIT, ffi.nullptr, ffi.nullptr) ==
        0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_DEVICE:
          throw const FormatException("device is invalid.");
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "The BASS_DEVICE_REINIT flag cannot be used when device is -1. Use the real device number instead.");
        case BASS.BASS_ERROR_ALREADY:
          throw const FormatException(
              "The device has already been initialized. The BASS_DEVICE_REINIT flag can be used to request reinitialization.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException("win is not a valid window handle.");
        case BASS.BASS_ERROR_DRIVER:
          throw const FormatException("There is no available device driver.");
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "Something else has exclusive use of the device.");
        case BASS.BASS_ERROR_FORMAT:
          throw const FormatException(
              "The specified format is not supported by the device. Try changing the freq parameter.");
        case BASS.BASS_ERROR_MEM:
          throw const FormatException("There is insufficient memory.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException(
              "Some other mystery problem! Maybe Something else has exclusive use of the device.");
      }
    }
  }

  void _startDevice() {
    if (_bass.BASS_Start() == BASS.FALSE) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_INIT:
          _bassInit();
          _startDevice();
          break;
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "The app's audio has been interrupted and cannot be resumed yet. (iOS only)");
        case BASS.BASS_ERROR_REINIT:
          throw const FormatException(
              "The device is currently being reinitialized or needs to be.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException(
              "Some other mystery problem! Maybe Something else has exclusive use of the device.");
      }
    }
  }

  /// 当前安卓输出后端对应的 BASS_Init flags。
  ///
  /// - AAudio：flags 0，由系统决定 fastpath；
  /// - OpenSL ES：BASS_DEVICE_OPENSLES；
  /// - Direct：底层使用 AAudio（flags 0），按源采样率请求系统 direct 输出；
  /// - AudioTrack：BASS_DEVICE_AUDIOTRACK。
  int _androidOutputFlags() {
    switch (androidOutput) {
      case AndroidAudioOutput.aaudio:
      case AndroidAudioOutput.direct:
        return 0;
      case AndroidAudioOutput.opensles:
        return BASS.BASS_DEVICE_OPENSLES;
      case AndroidAudioOutput.audiotrack:
        return BASS.BASS_DEVICE_AUDIOTRACK;
    }
  }

  bool get _useAndroidAaudio =>
      androidOutput == AndroidAudioOutput.aaudio ||
      androidOutput == AndroidAudioOutput.direct;

  /// 读取系统输出设备信息（主混音器采样率、USB DAC 支持的采样率）。
  Future<SharedOutputInfo> refreshSharedOutputInfo() async {
    final info = await AudioOutputBridge.instance.getInfo();
    _sharedMixRate = info.mixRate;
    _sharedUsbConnected = info.usbConnected;
    _sharedUsbRates = info.usbRates;
    _sharedUsbName = info.usbName;
    return info;
  }

  /// 当前共享输出请求的采样率（0 表示设备原生采样率）。
  int get sharedOutputRate =>
      (_useDirectPcmEngine && _directPcmOpened) ? _directPcmRate : _sharedOutputRate;

  /// 当前 USB 输出设备名称（未连接为空）。
  String get sharedOutputDeviceName => _sharedUsbName;

  /// 当前 USB 输出设备支持的采样率。
  List<int> get sharedOutputDeviceRates => _sharedUsbRates;

  /// 系统主混音器采样率。
  int get sharedOutputMixRate => _sharedMixRate;

  /// 计算某源采样率在 Direct 模式下应请求的输出采样率。
  ///
  /// 规则参见 [resolveDirectOutputRate]：支持空采样率列表（Android 规范中空数组表示
  /// 设备支持任意采样率），并在 BASS 初始化失败时自动回退设备原生采样率。
  int resolveSharedOutputRate(int sourceFreq) {
    if (!Platform.isAndroid) return 0;
    return resolveDirectOutputRate(
      directEnabled: sharedDirectOutput,
      usbConnected: _sharedUsbConnected,
      sourceFreq: sourceFreq,
      mixRate: _sharedMixRate,
      usbRates: _sharedUsbRates,
    );
  }

  /// 路由切换（插拔 USB DAC / 耳机 / 蓝牙）后重新评估 Direct 输出：
  /// - 原生 Direct PCM 模式：保留当前 BASS 解码通道与精确字节位置，重建 AudioTrack
  ///   让新路由设备重新协商 direct_pcm（本地与 Jellyfin 远程流均无缝生效）；
  /// - 旧 BASS 回退模式：按新设备信息重新评估输出采样率。
  void reapplySharedDirectOutput() {
    if (!Platform.isAndroid || exclusiveMode || !sharedDirectOutput) return;
    if (_useDirectPcmEngine) {
      if (!_directPcmOpened || _fstream == null) return;
      final prevState = playerState;
      final wasPlaying = prevState == PlayerState.playing ||
          prevState == PlayerState.stalled ||
          prevState == PlayerState.pausedDevice;
      _closeDirectPcmOutput();
      if (wasPlaying) {
        try {
          _startAndroidDirectPcm();
        } catch (err, trace) {
          LOGGER.w("[direct pcm] reapply failed: $err", stackTrace: trace);
          _fallbackDirectPcmTrack(reason: err);
        }
      } else {
        onDirectPcmStateChanged?.call();
      }
      return;
    }
    final h = _fstream;
    final lastPath = _fPath;
    if (h == null || lastPath == null || _fIsUrl) {
      if (!_sharedUsbConnected && _sharedOutputRate != 0) {
        _reinitSharedOutput(0);
      }
      return;
    }
    final freq = _channelFormat(h).freq;
    final target = resolveSharedOutputRate(freq);
    if (target == _sharedOutputRate) return;

    final lastPos = position;
    final prevState = playerState;
    final wasPlaying = prevState == PlayerState.playing ||
        prevState == PlayerState.stalled ||
        prevState == PlayerState.pausedDevice;

    try {
      setSource(lastPath, isUrl: false);
      if (lastPos > 0) seek(lastPos);
      if (wasPlaying) start();
    } catch (err, trace) {
      LOGGER.w("[shared direct] reapply failed: $err", stackTrace: trace);
    }
  }

  /// 针对 Android 共享输出后端（AAudio / OpenSL ES / AudioTrack）调优 BASS 缓冲与周期：
  /// 默认 40ms/10ms 周期偏激进，在高负载国产 App 切换与息屏小核降频时功耗偏高；
  /// 提升至 120ms 设备缓冲 + 30ms 周期 + 500ms 播放缓冲，同时降低 CPU 唤醒 2-3 倍并增强抗断流余量。
  void _configureAndroidBassBuffers() {
    _bass.BASS_SetConfig(BASS.BASS_CONFIG_BUFFER, 500);
    _bass.BASS_SetConfig(
      BASS.BASS_CONFIG_UPDATEPERIOD,
      _isBackground ? 80 : 40,
    );
    _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_BUFFER, 120);
    _bass.BASS_SetConfig(BASS.BASS_CONFIG_DEV_PERIOD, 30);
  }

  /// 按目标采样率重新初始化共享输出设备。
  ///
  /// 目标为 0 或 BASS 初始化失败时回退到设备原生采样率。
  /// 返回是否成功应用了目标采样率。
  bool _reinitSharedOutput(int targetRate) {
    _configureAndroidBassBuffers();
    _bass.BASS_SetConfig(
      BASS.BASS_CONFIG_ANDROID_AAUDIO,
      _useAndroidAaudio ? BASS.TRUE : BASS.FALSE,
    );
    final flags = _androidOutputFlags();
    try {
      _bass.BASS_Free();
    } catch (_) {}
    if (targetRate > 0) {
      if (_bass.BASS_Init(
            -1,
            targetRate,
            flags | BASS.BASS_DEVICE_FREQ,
            ffi.nullptr,
            ffi.nullptr,
          ) !=
          0) {
        _sharedOutputRate = targetRate;
        LOGGER.i("[shared direct] output rate -> $targetRate Hz");
        return true;
      }
      LOGGER.w(
        "[shared direct] BASS_Init($targetRate) failed: "
        "${_bass.BASS_ErrorGetCode()}, fallback to default",
      );
      try {
        _bass.BASS_Free();
      } catch (_) {}
    }
    _sharedOutputRate = 0;
    _initAndroidOutput();
    return false;
  }

  void _initAndroidOutput() {
    _sharedOutputRate = 0;
    if (_usesDecodeChannel) {
      // USB 独占 / 高清直出（Direct PCM）：BASS 只做纯解码，使用无声设备（device=0），
      // 避免占用多余的系统音频流；PCM 由 native 引擎直接输出。
      if (_bass.BASS_Init(0, 48000, 0, ffi.nullptr, ffi.nullptr) == 0) {
        var code = _bass.BASS_ErrorGetCode();
        if (code == BASS.BASS_ERROR_ALREADY) {
          LOGGER.w(
            "[bass android decode] output already initialized, freeing stale streams and retrying",
          );
          _bass.BASS_Free();
          if (_bass.BASS_Init(0, 48000, 0, ffi.nullptr, ffi.nullptr) != 0) {
            return;
          }
          code = _bass.BASS_ErrorGetCode();
        }
        throw FormatException("安卓音频解码设备初始化失败（无声设备，错误码 $code）。");
      }
      return;
    }
    // AAudio 开关与 Android 缓冲调优，改动在下次 BASS_Init 生效
    _configureAndroidBassBuffers();
    _bass.BASS_SetConfig(
      BASS.BASS_CONFIG_ANDROID_AAUDIO,
      _useAndroidAaudio ? BASS.TRUE : BASS.FALSE,
    );
    final flags = _androidOutputFlags();
    // Android 上 freq 仅在指定 BASS_DEVICE_FREQ 时生效，否则使用设备原生采样率
    if (_bass.BASS_Init(-1, 48000, flags, ffi.nullptr, ffi.nullptr) == 0) {
      var code = _bass.BASS_ErrorGetCode();
      if (code == BASS.BASS_ERROR_ALREADY) {
        // 进程内残留了上一次 Flutter 引擎遗留的 BASS 输出/流（例如热重启或
        // Activity 被系统销毁后保留进程）。直接复用会让旧流与新流同时混音，
        // 造成幽灵播放、暂停无效与双声，先彻底释放再重新初始化。
        LOGGER.w(
          "[bass android] output already initialized, freeing stale streams and retrying",
        );
        _bass.BASS_Free();
        _bass.BASS_SetConfig(
          BASS.BASS_CONFIG_ANDROID_AAUDIO,
          _useAndroidAaudio ? BASS.TRUE : BASS.FALSE,
        );
        if (_bass.BASS_Init(-1, 48000, flags, ffi.nullptr, ffi.nullptr) != 0) {
          return;
        }
        code = _bass.BASS_ErrorGetCode();
      }
      throw FormatException(
        "安卓音频输出初始化失败（${androidOutput.label}，错误码 $code）。",
      );
    }
  }

  /// 切换安卓音频输出后端（AAudio / OpenSL ES / Direct / AudioTrack）。
  ///
  /// 成功返回 true；失败会回滚到切换前的输出后端并提示。
  /// Windows 下无效，始终返回 false。
  bool setAndroidOutput(AndroidAudioOutput mode) {
    if (!Platform.isAndroid) return false;
    if (androidOutput == mode) return true;

    final prev = androidOutput;
    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    final prevState = playerState;
    final wasPlaying = prevState == PlayerState.playing ||
        prevState == PlayerState.stalled ||
        prevState == PlayerState.pausedDevice;

    void restoreSource() {
      if (lastPath == null) return;
      setSource(lastPath, isUrl: lastUrl);
      setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
      seek(lastPos);
      if (wasPlaying) start();
    }

    try {
      _closeDirectPcmOutput();
      _directPcmTrackFallback = false;
      if (_fstream != null) {
        _positionUpdater?.cancel();
        freeFStream();
        _fstream = null;
      }
      if (_bass.BASS_Free() == 0) {
        LOGGER
            .w("[bass android] BASS_Free failed: ${_bass.BASS_ErrorGetCode()}");
      }
      androidOutput = mode;
      _bassInit();
      restoreSource();
      return true;
    } catch (err, trace) {
      LOGGER.e(
        "[bass android] switch output to ${mode.name} failed: $err",
        stackTrace: trace,
      );
      androidOutput = prev;
      try {
        try {
          _bass.BASS_Free();
        } catch (_) {}
        _bassInit();
        restoreSource();
      } catch (e, t) {
        LOGGER.e("[bass android] restore output failed: $e", stackTrace: t);
      }
      showTextOnSnackBar(
        "无法切换到 ${mode.label} 输出：${err.toString().replaceFirst('FormatException: ', '')}",
      );
      return false;
    }
  }

  /// load bass.dll from the exe's path\\BASS
  /// ensure that there's bass.dll at path of .exe\\BASS
  /// leave the device's output freq as it is
  BassPlayer() {
    androidOutput = AppPreference.instance.playbackPref.androidOutput;

    if (Platform.isAndroid) {
      // 异步读取系统输出设备信息（主混音器采样率 / USB DAC 支持采样率），
      // 供非独占直通输出选择目标采样率；未完成时按默认设备采样率播放。
      unawaited(refreshSharedOutputInfo());
      // 安卓：libbass.so 与各插件 libbassxxx.so 由 jniLibs 打包
      _bassLib = ffi.DynamicLibrary.open("libbass.so");
      _bass = BASS.Bass(_bassLib);

      for (final plugin in BASS_PLUGINS_ANDROID) {
        final pluginPathP = plugin.toNativeUtf8().cast<ffi.Char>();
        final hplugin = _bass.BASS_PluginLoad(pluginPathP, 0);
        ffi.malloc.free(pluginPathP);
        if (hplugin == 0) {
          LOGGER.w(
            "[bass plugin] 加载 $plugin 失败：${_bass.BASS_ErrorGetCode()}",
          );
        }
      }

      // USB 独占与高清直出（Direct PCM）原生库（libcoriander_usb.so）
      _usbExclusive = AndroidUsbExclusiveOutput.load();
      if (_usbExclusive == null) {
        LOGGER.w("[usb exclusive] libcoriander_usb.so 不可用，USB 独占功能禁用");
      }
      _directPcm = AndroidDirectPcmOutput.load();
      if (_directPcm == null) {
        LOGGER.w("[direct pcm] libcoriander_usb.so 不可用，Direct PCM 将回退 BASS 共享输出");
      }
    } else if (Platform.isLinux) {
      final bassLibPath = resolveBassLibraryPath();
      _bassLib = ffi.DynamicLibrary.open(bassLibPath);
      _bass = BASS.Bass(_bassLib);

      final exeDir = path.dirname(Platform.resolvedExecutable);
      String resolveLinuxSo(String name) {
        final inLib = path.join(exeDir, "lib", name);
        if (File(inLib).existsSync()) return inLib;
        final inBass = path.join(exeDir, "BASS", name);
        if (File(inBass).existsSync()) return inBass;
        return name;
      }

      try {
        _bassMixLib = ffi.DynamicLibrary.open(resolveLinuxSo("libbassmix.so"));
        _bassMix = BASS_MIX.BassMix(_bassMixLib!);
      } catch (err) {
        LOGGER.w("[bass mix] 加载 libbassmix.so 失败（非必需）：$err");
        _bassMixLib = null;
        _bassMix = null;
      }

      for (final plugin in BASS_PLUGINS_LINUX) {
        final pluginPath = resolveLinuxSo(plugin);
        final pluginPathP = pluginPath.toNativeUtf8().cast<ffi.Char>();
        final hplugin = _bass.BASS_PluginLoad(pluginPathP, 0);
        ffi.malloc.free(pluginPathP);
        if (hplugin == 0) {
          LOGGER.w(
            "[bass plugin] Linux 加载 $plugin 失败（错误码 ${_bass.BASS_ErrorGetCode()}）",
          );
        }
      }
    } else {
      final bassLibPath = resolveBassLibraryPath();
      _bassLib = ffi.DynamicLibrary.open(bassLibPath);
      _bass = BASS.Bass(_bassLib);

      final bassWasapiLibPath = path.join(
        path.dirname(Platform.resolvedExecutable),
        "BASS",
        "basswasapi.dll",
      );
      _bassWasapiLib = ffi.DynamicLibrary.open(bassWasapiLibPath);
      _bassWasapi = BASS.BassWasapi(_bassWasapiLib!);

      // BASSMIX 可选加载：独占模式下设备不支持源采样率时用于重采样（如 44.1k → 48k）
      try {
        final bassMixLibPath = path.join(
          path.dirname(Platform.resolvedExecutable),
          "BASS",
          "bassmix.dll",
        );
        _bassMixLib = ffi.DynamicLibrary.open(bassMixLibPath);
        _bassMix = BASS_MIX.BassMix(_bassMixLib!);
      } catch (err) {
        LOGGER.w("[bass mix] 加载 bassmix.dll 失败，独占模式将不进行重采样：$err");
        _bassMixLib = null;
        _bassMix = null;
      }

      // load add-ons to avoid using os codec or support more format
      for (final plugin in BASS_PLUGINS) {
        final pluginPathP = plugin.toNativeUtf16() as ffi.Pointer<ffi.Char>;
        final int hplugin;
        try {
          hplugin = _bass.BASS_PluginLoad(pluginPathP, BASS.BASS_UNICODE);
        } finally {
          ffi.malloc.free(pluginPathP);
        }

        if (hplugin == 0) {
          switch (_bass.BASS_ErrorGetCode()) {
            case BASS.BASS_ERROR_FILEOPEN:
              throw const FormatException("The file could not be opened.");
            case BASS.BASS_ERROR_FILEFORM:
              throw const FormatException("The file is not a plugin.");
            case BASS.BASS_ERROR_VERSION:
              throw const FormatException(
                  "The plugin requires a different BASS version.");
            case BASS.BASS_ERROR_ALREADY:
              throw const FormatException("The plugin is already loaded.");
          }
        }
      }
    }

    try {
      _bassInit();
    } catch (err) {
      LOGGER.e("[bass init] $err");
    }

    /// 网络流相关配置（用于 Jellyfin 等远程音源）
    try {
      // 连接超时 15s
      _bass.BASS_SetConfig(BASS.BASS_CONFIG_NET_TIMEOUT, 15000);
      // 读取超时 15s
      _bass.BASS_SetConfig(BASS.BASS_CONFIG_NET_READTIMEOUT, 15000);
      // 预缓冲 25%，减少卡顿
      _bass.BASS_SetConfig(BASS.BASS_CONFIG_NET_PREBUF, 25);
    } catch (err) {
      LOGGER.e("[bass net config] $err");
    }
  }

  /// true: 切换成功；false: 切换失败（已回退/恢复原模式）
  ///
  /// [usbFd] 仅安卓 USB 独占使用：由 `PlaybackService` 通过 Kotlin 桥取得后传入。
  /// [onUsbClosed] 仅安卓退出 USB 独占时使用：在 native 引擎关闭（等时传输停止、
  /// 接口切回 alt 0）之后、BASS 重新初始化共享输出之前调用。上层应在这里释放
  /// Kotlin USB 连接并等待系统音频路由重新接管 USB 设备，避免 BASS 共享输出
  /// 初始化在系统 USB 音频仍被独占占用 / 正在切换时完成。
  Future<bool> useExclusiveMode(
    bool exclusive, {
    int? usbFd,
    Future<void> Function()? onUsbClosed,
  }) async {
    if (Platform.isAndroid) {
      return _useAndroidUsbExclusiveMode(
        exclusive,
        usbFd: usbFd,
        onUsbClosed: onUsbClosed,
      );
    }
    if (Platform.isLinux) {
      return _useLinuxAlsaExclusiveMode(exclusive);
    }
    // 独占模式支持 Windows（WASAPI 独占）、Android（USB 独占）与 Linux（ALSA 硬件直通）
    if (!Platform.isWindows) return false;
    final prevState = exclusiveMode;
    if (prevState == exclusive) return true;
    final lastPos = position;
    try {
      if (prevState) {
        _bassWasapi!.BASS_WASAPI_Free();
        _bassInit();
      }
      exclusiveMode = exclusive;
      if (_fstream != null && _fPath != null) {
        setSource(_fPath!, isUrl: _fIsUrl);
        setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
        seek(lastPos);
        start();
      }
      // 独占模式启动失败时 start() 会自动回退到共享模式
      if (exclusiveMode != exclusive) return false;
      return true;
    } catch (err, trace) {
      LOGGER.e("[use exclusive mode] $err", stackTrace: trace);
      exclusiveMode = prevState;
      // 恢复切换前的模式继续播放
      try {
        if (_fstream != null && _fPath != null) {
          setSource(_fPath!, isUrl: _fIsUrl);
          setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
          seek(lastPos);
          start();
        }
      } catch (e, t) {
        LOGGER.e("[use exclusive mode] restore failed: $e", stackTrace: t);
      }
      showTextOnSnackBar("无法切换独占模式：${_friendlyWasapiError(err)}");
    }
    return false;
  }

  /// 安卓 USB 独占模式切换（与 Windows WASAPI 切换逻辑同构）。
  ///
  /// 开启时要求已持有 Kotlin 桥打开的 USB 设备 fd（[usbFd] 或上次缓存的 `_usbFd`）；
  /// 退出时在关闭 native 引擎后通过 [onUsbClosed] 把 USB 设备交还系统，
  /// 等系统音频路由恢复（内核 snd-usb-audio 重新绑定）后才重新初始化 BASS 共享输出。
  Future<bool> _useAndroidUsbExclusiveMode(
    bool exclusive, {
    int? usbFd,
    Future<void> Function()? onUsbClosed,
  }) async {
    final prevExclusive = exclusiveMode;
    if (prevExclusive == exclusive) {
      if (exclusive && usbFd != null) _usbFd = usbFd;
      return true;
    }
    if (exclusive) {
      if (_usbExclusive == null) {
        showTextOnSnackBar(usbExclusiveErrorText(kUsbErrLibUnavailable));
        return false;
      }
      final fd = usbFd ?? _usbFd;
      if (fd == null || fd < 0) {
        showTextOnSnackBar(usbExclusiveErrorText(kUsbErrNoFd));
        return false;
      }
      _usbFd = fd;
    }

    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    final prevState = playerState;
    final wasPlaying = prevState == PlayerState.playing ||
        prevState == PlayerState.stalled ||
        prevState == PlayerState.pausedDevice;

    void restoreSource() {
      if (lastPath == null) return;
      setSource(lastPath, isUrl: lastUrl);
      setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
      if (lastPos > 0) seek(lastPos);
      if (wasPlaying) start();
    }

    var usbHandedBack = false;
    try {
      _positionUpdater?.cancel();
      _positionUpdater = null;
      _closeUsbOutput();
      _closeDirectPcmOutput();
      _directPcmTrackFallback = false;
      if (_fstream != null) {
        freeFStream();
        _fstream = null;
      }
      if (!exclusive && onUsbClosed != null) {
        // 退出独占：native 引擎已停、接口已切回 alt 0，此时先把 USB 设备交还系统
        // （释放 interface → 内核 snd-usb-audio 重新绑定 → AudioPolicy 恢复 USB 输出）。
        // 必须等系统重新接管后再 BASS_Free / BASS_Init 共享输出，否则 AAudio 输出流
        // 会创建在尚未恢复的 USB 音频输出上，切回共享后无声且只能重启应用恢复。
        usbHandedBack = true;
        try {
          await onUsbClosed();
        } catch (err, trace) {
          LOGGER.w("[usb exclusive] onUsbClosed failed: $err", stackTrace: trace);
        }
      }
      if (_bass.BASS_Free() == 0) {
        LOGGER.w(
          "[usb exclusive] BASS_Free failed: ${_bass.BASS_ErrorGetCode()}",
        );
      }
      exclusiveMode = exclusive;
      _bassInit();
      restoreSource();
      if (!exclusive) _usbFd = null;
      // 独占启动失败时 start() 会自动回退到共享输出
      return exclusiveMode == exclusive;
    } catch (err, trace) {
      LOGGER.e("[usb exclusive] switch failed: $err", stackTrace: trace);
      if (!exclusive && usbHandedBack) {
        // 已把 USB 设备交还系统：不再回退到独占，保持共享模式并交由上层清理状态
        exclusiveMode = false;
        _usbFd = null;
        showTextOnSnackBar(
          "已退出 USB 独占，但共享输出初始化失败：${err.toString().replaceFirst('FormatException: ', '')}",
        );
        return false;
      }
      exclusiveMode = prevExclusive;
      _closeUsbOutput();
      try {
        try {
          _bass.BASS_Free();
        } catch (_) {}
        _bassInit();
        restoreSource();
      } catch (e, t) {
        LOGGER.e("[usb exclusive] restore failed: $e", stackTrace: t);
      }
      showTextOnSnackBar(
        "无法切换 USB 独占模式：${err.toString().replaceFirst('FormatException: ', '')}",
      );
      return false;
    }
  }

  /// if setSource has been called once,
  /// it will pause current channel and free current stream.
  ///
  /// [isUrl] 为 true 时，[path] 被当作网络流地址（http/https），
  /// 使用 BASS_StreamCreateURL 创建流（用于 Jellyfin 等远程音源）。
  void setSource(String path, {bool isUrl = false}) {
    _loadGeneration++;
    _hasStartedPlaying = false;
    _fDsdPlan = UsbDsdPlan.pcmFallback;
    _fDsdBitRate = 0;
    if (_fstream != null) {
      _positionUpdater?.cancel();
      _positionUpdater = null;
      freeFStream();
      _fstream = null;
    }
    // 若上一曲临时回退了 BASS 共享输出，切新歌时恢复 Direct PCM 尝试
    if (Platform.isAndroid &&
        !exclusiveMode &&
        androidOutput == AndroidAudioOutput.direct &&
        _directPcmTrackFallback) {
      _directPcmTrackFallback = false;
      try {
        _bass.BASS_Free();
      } catch (_) {}
      _bassInit();
    }
    final bool useUnicode = Platform.isWindows;

    /// Windows 下设置 flags 为 BASS_UNICODE 才可以找到文件；
    /// 其他平台（安卓）使用 UTF-8 路径，不能带 BASS_UNICODE。
    final flags = BASS.BASS_SAMPLE_FLOAT |
        BASS.BASS_ASYNCFILE |
        (useUnicode ? BASS.BASS_UNICODE : 0);
    final decodeFlags = flags | BASS.BASS_STREAM_DECODE;
    final usedFlags = _usesDecodeChannel ? decodeFlags : flags;

    int createLocalStream() {
      final p = useUnicode
          ? path.toNativeUtf16().cast<ffi.Void>()
          : path.toNativeUtf8().cast<ffi.Void>();
      final h = _bass.BASS_StreamCreateFile(BASS.FALSE, p, 0, 0, usedFlags);
      ffi.malloc.free(p);
      return h;
    }

    int tryCreateDsdRawLocalStream() {
      if (!Platform.isAndroid ||
          !exclusiveMode ||
          _usbDsdMode == UsbDsdMode.pcm ||
          !isDsdFilePath(path)) {
        return 0;
      }
      final p = path.toNativeUtf8().cast<ffi.Void>();
      final rawFlags =
          BASS.BASS_DSD_RAW | BASS.BASS_STREAM_DECODE | BASS.BASS_ASYNCFILE;
      final h = _bass.BASS_StreamCreateFile(BASS.FALSE, p, 0, 0, rawFlags);
      ffi.malloc.free(p);
      if (h == 0) return 0;
      final dsdBitRate = _readDsdBitRate(h);
      final plan = resolveUsbDsdPlan(
        mode: _usbDsdMode,
        sourceDsdBitRate: dsdBitRate,
        targetMultiple: _usbDsdTargetRate,
        dopMaxMultiple: _usbDopMaxRate,
        nativeMaxMultiple: _usbNativeDsdMaxRate,
      );
      if (!plan.isPassthrough) {
        _bass.BASS_StreamFree(h);
        return 0;
      }
      _fDsdPlan = plan;
      _fDsdBitRate = dsdBitRate;
      return h;
    }

    int createUrlStream() {
      /// 网络流不使用 BASS_ASYNCFILE（那是本地文件异步读取标志）
      final pathPointer = useUnicode
          ? path.toNativeUtf16().cast<ffi.Void>()
          : path.toNativeUtf8().cast<ffi.Void>();
      final urlFlags =
          BASS.BASS_SAMPLE_FLOAT | (useUnicode ? BASS.BASS_UNICODE : 0);
      final urlDecodeFlags = urlFlags | BASS.BASS_STREAM_DECODE;
      final h = _bass.BASS_StreamCreateURL(
        pathPointer,
        0,
        _usesDecodeChannel ? urlDecodeFlags : urlFlags,
        ffi.nullptr,
        ffi.nullptr,
      );
      ffi.malloc.free(pathPointer);
      return h;
    }

    int handle;
    if (isUrl) {
      handle = createUrlStream();
    } else {
      handle = tryCreateDsdRawLocalStream();
      if (handle == 0) {
        handle = createLocalStream();
      }
    }

    // 仅当原生 Direct PCM 引擎不可用时，保留旧 BASS 共享采样率协商回退路径。
    if (handle != 0 &&
        Platform.isAndroid &&
        !exclusiveMode &&
        sharedDirectOutput &&
        !_useDirectPcmEngine) {
      final freq = _channelFormat(handle).freq;
      final target = resolveSharedOutputRate(freq);
      if (target != _sharedOutputRate) {
        _bass.BASS_StreamFree(handle);
        _reinitSharedOutput(target);
        handle = isUrl ? createUrlStream() : createLocalStream();
      }
    }

    // Linux ALSA 硬件直通：切歌时自动随动源曲目采样率（定频 DAC 自动去重不重复重载）。
    if (handle != 0 &&
        Platform.isLinux &&
        exclusiveMode &&
        _linuxAlsaDeviceIndex > 0) {
      final trackFreq = _channelFormat(handle).freq;
      if (trackFreq > 0 &&
          trackFreq != _linuxOutputRate &&
          trackFreq != _linuxLastRequestedRate) {
        _bass.BASS_StreamFree(handle);
        _reinitLinuxAlsaForRate(trackFreq);
        handle = isUrl ? createUrlStream() : createLocalStream();
      }
    }

    if (handle != 0) {
      _fstream = handle;
      _fPath = path;
      _fIsUrl = isUrl;
      _applyLoopFlag();
      _applyVolume();
      _attachUsbChannel(handle);
      _attachDirectPcmChannel(handle);
    } else {
      _fstream = null;
      _fPath = null;
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_INIT:
          if (Platform.isLinux && _linuxExclusiveSwitching) break;
          _bassInit();
          setSource(path, isUrl: isUrl);
          break;
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "The BASS_STREAM_AUTOFREE flag cannot be combined with the BASS_STREAM_DECODE flag.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException(
              "The length must be specified when streaming from memory.");
        case BASS.BASS_ERROR_FILEOPEN:
          throw const FormatException("The file could not be opened.");
        case BASS.BASS_ERROR_FILEFORM:
          throw const FormatException(
              "The file's format is not recognised/supported.");
        case BASS.BASS_ERROR_NOTAUDIO:
          throw const FormatException(
              "The file does not contain audio, or it also contains video and videos are disabled.");
        case BASS.BASS_ERROR_CODEC:
          throw const FormatException(
              "The file uses a codec that is not available/supported. This can apply to WAV and AIFF files.");
        case BASS.BASS_ERROR_FORMAT:
          throw const FormatException("The sample format is not supported.");
        case BASS.BASS_ERROR_SPEAKER:
          throw const FormatException(
              "The specified SPEAKER flags are invalid.");
        case BASS.BASS_ERROR_MEM:
          throw const FormatException("There is insufficient memory.");
        case BASS.BASS_ERROR_NO3D:
          throw const FormatException("Could not initialize 3D support.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException("Some other mystery problem!");
      }
    }
  }

  /// 异步设置音源，避免网络流创建阻塞 UI 线程。
  ///
  /// 本地文件依旧走同步的 [setSource]（本地读取很快，且 [BASS_ASYNCFILE]
  /// 已让实际解码异步进行）。网络流（[isUrl] 为 true）时，
  /// [BASS_StreamCreateURL] 会阻塞到连接建立并完成预缓冲，
  /// 放在后台 isolate 里执行，主线程（UI）保持流畅，切歌不再卡顿。
  ///
  /// 若在后台创建期间用户又切了歌（[_loadGeneration] 变化），
  /// 则丢弃这次创建出来的过期流句柄。
  Future<void> setSourceAsync(String path, {bool isUrl = false}) async {
    if (!isUrl) {
      setSource(path, isUrl: false);
      return;
    }

    final generation = ++_loadGeneration;
    _hasStartedPlaying = false;
    _fDsdPlan = UsbDsdPlan.pcmFallback;
    _fDsdBitRate = 0;

    if (_fstream != null) {
      _positionUpdater?.cancel();
      _positionUpdater = null;
      freeFStream();
      _fstream = null;
      _fPath = null;
    }
    if (Platform.isAndroid &&
        !exclusiveMode &&
        androidOutput == AndroidAudioOutput.direct &&
        _directPcmTrackFallback) {
      _directPcmTrackFallback = false;
      try {
        _bass.BASS_Free();
      } catch (_) {}
      _bassInit();
    }

    final bool useUnicode = Platform.isWindows;
    final urlFlags =
        BASS.BASS_SAMPLE_FLOAT | (useUnicode ? BASS.BASS_UNICODE : 0);
    final urlDecodeFlags = urlFlags | BASS.BASS_STREAM_DECODE;
    final usedFlags = _usesDecodeChannel ? urlDecodeFlags : urlFlags;

    final bassLibPath = _resolveBassLibPath();
    final url = path;

    // 在后台 isolate 里执行阻塞的网络流创建。
    // 返回 (handle, errorCode)。BASS 句柄是进程级全局的，可在主线程使用。
    Future<(int, int)> createUrlStreamAsync() => Isolate.run<(int, int)>(() {
          final lib = ffi.DynamicLibrary.open(bassLibPath);
          final bass = BASS.Bass(lib);
          final urlPointer = useUnicode
              ? url.toNativeUtf16().cast<ffi.Void>()
              : url.toNativeUtf8().cast<ffi.Void>();
          final h = bass.BASS_StreamCreateURL(
            urlPointer,
            0,
            usedFlags,
            ffi.nullptr,
            ffi.nullptr,
          );
          final e = h == 0 ? bass.BASS_ErrorGetCode() : 0;
          ffi.malloc.free(urlPointer);
          return (h, e);
        });

    var (handle, errorCode) = await createUrlStreamAsync();

    // 期间用户又切歌了：丢弃这次创建的流。
    if (generation != _loadGeneration) {
      if (handle != 0) {
        _bass.BASS_StreamFree(handle);
      }
      return;
    }

    // 仅当原生 Direct PCM 引擎不可用时，保留旧 BASS 共享采样率协商回退路径。
    if (handle != 0 &&
        Platform.isAndroid &&
        !exclusiveMode &&
        sharedDirectOutput &&
        !_useDirectPcmEngine) {
      final freq = _channelFormat(handle).freq;
      final target = resolveSharedOutputRate(freq);
      if (target != _sharedOutputRate) {
        _bass.BASS_StreamFree(handle);
        _reinitSharedOutput(target);
        final retry = await createUrlStreamAsync();
        handle = retry.$1;
        errorCode = retry.$2;
        if (generation != _loadGeneration) {
          if (handle != 0) {
            _bass.BASS_StreamFree(handle);
          }
          return;
        }
      }
    }

    // Linux ALSA 硬件直通：网络流切歌时同样自动随动源曲目采样率。
    if (handle != 0 &&
        Platform.isLinux &&
        exclusiveMode &&
        _linuxAlsaDeviceIndex > 0) {
      final trackFreq = _channelFormat(handle).freq;
      if (trackFreq > 0 &&
          trackFreq != _linuxOutputRate &&
          trackFreq != _linuxLastRequestedRate) {
        _bass.BASS_StreamFree(handle);
        _reinitLinuxAlsaForRate(trackFreq);
        final retry = await createUrlStreamAsync();
        handle = retry.$1;
        errorCode = retry.$2;
        if (generation != _loadGeneration) {
          if (handle != 0) {
            _bass.BASS_StreamFree(handle);
          }
          return;
        }
      }
    }

    if (handle != 0) {
      _fstream = handle;
      _fPath = path;
      _fIsUrl = true;
      _applyLoopFlag();
      _applyVolume();
      _attachUsbChannel(handle);
      _attachDirectPcmChannel(handle);
    } else {
      _fstream = null;
      _fPath = null;
      if (errorCode == BASS.BASS_ERROR_INIT) {
        if (Platform.isLinux && _linuxExclusiveSwitching) return;
        _bassInit();
        await setSourceAsync(path, isUrl: isUrl);
        return;
      }
      LOGGER.e("[set source url] BASS_StreamCreateURL failed: $errorCode");
      showTextOnSnackBar("网络音源加载失败（错误码 $errorCode）");
    }
  }

  String _resolveBassLibPath() => resolveBassLibraryPath();

  /// 单曲循环开关：直接给当前解码流设置/清除 [BASS.BASS_SAMPLE_LOOP]。
  ///
  /// 由 BASS 在曲末无缝回绕，不再走 EOF→completed→重建解码通道；
  /// 重建会清空 USB 独占的环形缓冲并产生 100~200ms 静音断流（96k 实测约 182ms）。
  void setLoopCurrent(bool loop) {
    if (_loopCurrent == loop) return;
    _loopCurrent = loop;
    _applyLoopFlag();
  }

  void _applyLoopFlag() {
    final ch = _fstream;
    if (ch == null) return;
    _bass.BASS_ChannelFlags(
      ch,
      _loopCurrent ? BASS.BASS_SAMPLE_LOOP : 0,
      BASS.BASS_SAMPLE_LOOP,
    );
  }

  /// [BASS_ATTRIB_VOLDSP] attribute does have direct effect on decoding/recording channels.
  ///
  /// - Windows：写入「用户音量 × 音量平衡增益」，支持大于 1 的放大（峰值已由调用方限制）；
  /// - Android 共享输出：只写音量平衡增益——用户音量已经由系统媒体音量（STREAM_MUSIC）
  ///   生效，解码端再乘一次用户音量会与系统音量叠加衰减（退出 USB 独占后声音明显偏小）；
  /// - 安卓 USB 独占：用户选择数字音量或 DAC 不支持硬件音量时写软件增益；
  ///   否则强制 1.0 保持位完美，音量改由 DAC 硬件 Feature Unit 控制。
  void _applyVolume() {
    if (_fstream == null) return;

    final usbExclusive = Platform.isAndroid && exclusiveMode;
    final double effective;
    if (usbExclusive) {
      // 独占模式：BASS 解码保持 1.0；数字音量由 native 生产者按 10ms 线性平滑
      // 施加到采样上（音量键/滑块连续调节无爆音、无电流音）；硬件音量模式下
      // 非 duck 时软件增益为 1.0（位完美），收到短暂语音提示 duck 时临时叠加衰减。
      effective = 1.0;
      final baseGain = usbUsesDigitalVolume
          ? (usbDigitalGainFromVolume(_volumeDsp) * _balanceGain)
              .clamp(0.0, 1.0)
              .toDouble()
          : 1.0;
      final gain = (baseGain * _duckGain).clamp(0.0, 1.0).toDouble();
      _usbExclusive?.setGain(gain);
    } else if (_useDirectPcmEngine) {
      // 高清直出（Direct PCM）：响度由系统媒体音量控制，解码端保持 1.0（关闭平衡且无 duck
      // 时位透明），开启音量平衡或短暂语音提示 duck 时施加对应增益。
      effective = (_balanceGain * _duckGain).clamp(0.0, 16.0).toDouble();
    } else if (Platform.isAndroid) {
      // 共享输出：响度由系统媒体音量控制，解码端只保留音量平衡增益，
      // 不再叠加用户音量，避免「应用音量 × 系统音量」双重衰减。
      effective = _balanceGain.clamp(0.0, 16.0).toDouble();
    } else {
      effective = (_volumeDsp * _balanceGain).clamp(0.0, 16.0).toDouble();
    }
    if (_bass.BASS_ChannelSetAttribute(
          _fstream!,
          BASS.BASS_ATTRIB_VOLDSP,
          effective,
        ) ==
        0) {
      // BASS_DSD_RAW 原始 1-bit DSD 流不支持 VOLDSP 属性，忽略 ILLTYPE
      final errCode = _bass.BASS_ErrorGetCode();
      if (_fDsdPlan.isPassthrough && errCode == BASS.BASS_ERROR_ILLTYPE) {
        return;
      }
      switch (errCode) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_ILLTYPE:
          throw const FormatException("attrib is not valid.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException("value is not valid.");
      }
    }
  }

  void setVolumeDsp(double volume) {
    _volumeDsp = volume.isFinite ? volume.clamp(0.0, 1.0).toDouble() : 1.0;
    _applyVolume();
  }

  double _duckGain = 1.0;

  /// 设置音频焦点短暂 duck（如导航/通知语音提示时压低 USB 独占输出音量）。
  void setDucking(bool ducked) {
    final target = ducked ? 0.25 : 1.0;
    if ((_duckGain - target).abs() < 1e-6) return;
    _duckGain = target;
    _applyVolume();
  }

  /// 设置音量平衡增益（线性倍数）。1.0 表示关闭平衡。
  void setBalanceGain(double gain) {
    _balanceGain = gain.isFinite ? gain.clamp(0.01, 8.0).toDouble() : 1.0;
    _applyVolume();
  }

  /// 读取通道的采样率、声道数与原始位深。
  ///
  /// `origres` 低 16 位为源文件原始位深（如 16/24/32；高位 `0x10000` 为浮点标志）；
  /// 无法获取时按 24 处理并夹紧到 16/24/32（USB 独占位完美匹配用）。
  ({int freq, int chans, int bits}) _channelFormat(int handle) {
    final info = ffi.calloc<BASS.BASS_CHANNELINFO>();
    try {
      if (_bass.BASS_ChannelGetInfo(handle, info) != 0) {
        var bits = info.ref.origres & 0xFFFF;
        if (bits != 16 && bits != 24 && bits != 32) bits = 24;
        return (freq: info.ref.freq, chans: info.ref.chans, bits: bits);
      }
    } catch (err) {
      LOGGER.w("[bass channel info] $err");
    } finally {
      ffi.calloc.free(info);
    }
    return (freq: 0, chans: 0, bits: 24);
  }

  /// 若通道为 BASSDSD 原始流，返回 DSD 原始码率（如 DSD64 = 2822400 Hz）；非 DSD 返回 0。
  int _readDsdBitRate(int handle) {
    final info = ffi.calloc<BASS.BASS_CHANNELINFO>();
    final ratePtr = ffi.calloc<ffi.Float>();
    try {
      if (_bass.BASS_ChannelGetInfo(handle, info) == 0) return 0;
      if (info.ref.ctype != BASS.BASS_CTYPE_STREAM_DSD) return 0;
      if (_bass.BASS_ChannelGetAttribute(
            handle,
            BASS.BASS_ATTRIB_DSD_RATE,
            ratePtr,
          ) !=
          0) {
        final r = ratePtr.value.round();
        if (r >= 2000000) return r;
      }
      final fallback = info.ref.freq * 8;
      return fallback >= 2000000 ? fallback : 0;
    } catch (err) {
      LOGGER.w("[bass dsd info] $err");
      return 0;
    } finally {
      ffi.calloc.free(info);
      ffi.calloc.free(ratePtr);
    }
  }

  /// 更新 USB 独占 DSD 配置（下次输出 DSD 时生效）。
  void setUsbDsdConfig({
    required UsbDsdMode mode,
    required int targetRate,
    required int dopMaxRate,
    required int nativeMaxRate,
    required int silenceMs,
  }) {
    _usbDsdMode = mode;
    _usbDsdTargetRate = targetRate;
    _usbDopMaxRate = dopMaxRate;
    _usbNativeDsdMaxRate = nativeMaxRate;
    _usbDsdSilenceMs = silenceMs.clamp(0, 2000);
  }

  /// 当前已打开 USB 引擎实际运行的 DSD 线协议（`kUsbDsdWire*`）。
  int get usbDsdWireMode => _usbDsdWireMode;

  /// 当前已打开 USB 引擎实际运行的 DSD 倍率（64/128/256/512；PCM 为 0）。
  int get usbDsdMultiple => _usbDsdMultiple;

  /// 当前是否已加载音源流。
  bool get isStreamLoaded => _fstream != null;

  /// 当前是否已打开原生 Direct PCM 引擎。
  bool get directPcmOpened => _directPcmOpened;

  /// 当前曲目是否因系统拒绝采样率而临时回退到 BASS 共享输出。
  bool get directPcmTrackFallback => _directPcmTrackFallback;

  /// 当前是否已打开 USB 独占引擎。
  bool get usbExclusiveOpened => _usbExclusiveOpened;

  /// 当前 Windows WASAPI 独占协商输出采样率（未激活为 0）。
  int get wasapiOutputRate => _wasapiOutputRate;

  /// 当前 Windows WASAPI 独占协商输出声道数（未激活为 0）。
  int get wasapiOutputChannels => _wasapiOutputChannels;

  /// 当前音量平衡线性增益（1.0 = 未调整）。
  double get balanceGain => _balanceGain;

  /// 当前音频焦点 duck 线性增益（1.0 = 未压低）。
  double get duckGain => _duckGain;

  /// BASS 原生库版本（如 `"2.4.17"`）；读取失败返回空串。
  String get bassVersionLabel {
    try {
      final fn = _bassLib
          .lookupFunction<ffi.Uint32 Function(), int Function()>(
              "BASS_GetVersion");
      final v = fn();
      final major = (v >> 24) & 0xFF;
      final minor = (v >> 16) & 0xFF;
      final rev = (v >> 8) & 0xFF;
      return "$major.$minor.$rev";
    } catch (_) {
      return "";
    }
  }

  /// 当前已加载解码通道的真实音频格式快照；无流时返回 null。
  BassSourceFormat? get currentSourceFormat {
    final handle = _fstream;
    if (handle == null) return null;
    final info = ffi.calloc<BASS.BASS_CHANNELINFO>();
    final brPtr = ffi.calloc<ffi.Float>();
    try {
      if (_bass.BASS_ChannelGetInfo(handle, info) == 0) return null;
      final ctype = info.ref.ctype;
      var dsdBitRate = _fDsdBitRate;
      if (dsdBitRate == 0 && ctype == BASS.BASS_CTYPE_STREAM_DSD) {
        dsdBitRate = _readDsdBitRate(handle);
      }
      var streamBitrate = 0;
      if (_bass.BASS_ChannelGetAttribute(
            handle,
            BASS.BASS_ATTRIB_BITRATE,
            brPtr,
          ) !=
          0) {
        final br = brPtr.value;
        if (br.isFinite && br > 0) streamBitrate = br.round();
      }
      return BassSourceFormat(
        freq: info.ref.freq,
        chans: info.ref.chans,
        origBits: info.ref.origres & 0xFFFF,
        origFloat: (info.ref.origres & BASS.BASS_ORIGRES_FLOAT) != 0,
        ctype: ctype,
        dsdBitRate: dsdBitRate,
        isDsdRaw: _fDsdPlan.isPassthrough,
        streamBitrateKbps: streamBitrate,
      );
    } catch (err) {
      LOGGER.w("[bass source format] $err");
      return null;
    } finally {
      ffi.calloc.free(info);
      ffi.calloc.free(brPtr);
    }
  }

  /// 读取 Windows 端实时 BASS / WASAPI 输出参数（实际采样率、通道、格式、延迟与设备名）。
  WindowsOutputInfo get windowsOutputInfo {
    if (!Platform.isWindows) return const WindowsOutputInfo();
    String deviceName = "";
    int mixRate = 0;
    int rate = 0;
    int chans = 0;
    int wasapiFormat = -1;
    int bufferMs = 0;

    final wasapi = _bassWasapi;
    if (wasapi != null) {
      final dinfo = ffi.calloc<BASS.BASS_WASAPI_DEVICEINFO>();
      try {
        // 先找当前 WASAPI 独占设备（若有），否则找系统默认输出设备
        int targetDev = exclusiveMode ? wasapi.BASS_WASAPI_GetDevice() : -1;
        if (targetDev >= 0 &&
            wasapi.BASS_WASAPI_GetDeviceInfo(targetDev, dinfo) != 0) {
          mixRate = dinfo.ref.mixfreq;
          deviceName = _safeNativeString(dinfo.ref.name);
        } else {
          for (var i = 0; i < 64; i++) {
            if (wasapi.BASS_WASAPI_GetDeviceInfo(i, dinfo) == 0) break;
            final flags = dinfo.ref.flags;
            if ((flags & BASS.BASS_DEVICE_DEFAULT) != 0 &&
                (flags & BASS.BASS_DEVICE_INPUT) == 0) {
              mixRate = dinfo.ref.mixfreq;
              deviceName = _safeNativeString(dinfo.ref.name);
              break;
            }
          }
        }
      } catch (_) {
      } finally {
        ffi.calloc.free(dinfo);
      }

      if (exclusiveMode) {
        final winfo = ffi.calloc<BASS.BASS_WASAPI_INFO>();
        try {
          if (wasapi.BASS_WASAPI_GetInfo(winfo) != 0) {
            rate = winfo.ref.freq;
            chans = winfo.ref.chans;
            wasapiFormat = winfo.ref.format;
            final bps = switch (wasapiFormat) {
              BASS.BASS_WASAPI_FORMAT_8BIT => 1,
              BASS.BASS_WASAPI_FORMAT_16BIT => 2,
              BASS.BASS_WASAPI_FORMAT_24BIT => 3,
              _ => 4,
            };
            final bytesPerSec = rate * chans * bps;
            if (bytesPerSec > 0 && winfo.ref.buflen > 0) {
              bufferMs = ((winfo.ref.buflen * 1000) / bytesPerSec).round();
            }
          }
        } catch (_) {
        } finally {
          ffi.calloc.free(winfo);
        }
      }
    }

    if (!exclusiveMode) {
      final binfo = ffi.calloc<BASS.BASS_INFO>();
      try {
        if (_bass.BASS_GetInfo(binfo) != 0) {
          rate = binfo.ref.freq;
          chans = binfo.ref.speakers;
          bufferMs = binfo.ref.latency;
          if (mixRate == 0) mixRate = binfo.ref.freq;
        }
      } catch (_) {
      } finally {
        ffi.calloc.free(binfo);
      }
    }

    return WindowsOutputInfo(
      rate: rate > 0 ? rate : _wasapiOutputRate,
      channels: chans > 0 ? chans : _wasapiOutputChannels,
      wasapiFormat: wasapiFormat,
      bufferMs: bufferMs,
      mixRate: mixRate,
      deviceName: deviceName,
    );
  }

  /// 枚举 Linux 下所有可用 BASS 输出设备（标记默认设备与 ALSA 硬件直通设备）。
  List<LinuxAudioDevice> listLinuxAudioDevices() {
    if (!Platform.isLinux) return const [];
    final devices = <LinuxAudioDevice>[];
    final info = ffi.calloc<BASS.BASS_DEVICEINFO>();
    try {
      // 设备 0 为 No sound，从 1 开始枚举真实输出设备
      for (var i = 1; i < 64; i++) {
        if (_bass.BASS_GetDeviceInfo(i, info) == 0) break;
        final flags = info.ref.flags;
        if ((flags & BASS.BASS_DEVICE_ENABLED) == 0) continue;
        final name = _safeNativeString(info.ref.name);
        final driver = _safeNativeString(info.ref.driver);
        final isDef = (flags & BASS.BASS_DEVICE_DEFAULT) != 0;
        final lowerDriver = driver.toLowerCase();
        // 仅将真实 ALSA 硬件设备（hw: / plughw:）识别为硬件直通候选，
        // 排除 lavrate / samplerate / speexrate / jack / oss / upmix 等虚拟插件。
        final isAlsaHw =
            lowerDriver.startsWith("hw:") || lowerDriver.startsWith("plughw:");
        devices.add(LinuxAudioDevice(
          index: i,
          name: name,
          driver: driver,
          isDefault: isDef,
          isAlsaHardware: isAlsaHw,
        ));
      }
    } catch (err) {
      LOGGER.w("[linux audio devices] $err");
    } finally {
      ffi.calloc.free(info);
    }
    return devices;
  }

  /// 刷新并缓存 Linux 端当前已初始化 BASS / ALSA 输出设备参数。
  LinuxOutputInfo _refreshLinuxOutputInfo({int fallbackFreq = 0}) {
    if (!Platform.isLinux) return const LinuxOutputInfo();
    String deviceName = "";
    String driver = "";
    int rate = 0;
    int chans = 0;
    int bufferMs = 0;
    int devIdx = -1;

    try {
      final rawDev = _bass.BASS_GetDevice();
      if (rawDev != 0xFFFFFFFF && rawDev > 0) {
        devIdx = rawDev;
        final dinfo = ffi.calloc<BASS.BASS_DEVICEINFO>();
        try {
          if (_bass.BASS_GetDeviceInfo(devIdx, dinfo) != 0) {
            deviceName = _safeNativeString(dinfo.ref.name);
            driver = _safeNativeString(dinfo.ref.driver);
          }
        } finally {
          ffi.calloc.free(dinfo);
        }
      }
      final binfo = ffi.calloc<BASS.BASS_INFO>();
      try {
        if (_bass.BASS_GetInfo(binfo) != 0) {
          rate = binfo.ref.freq;
          chans = binfo.ref.speakers;
          bufferMs = binfo.ref.latency;
        }
      } finally {
        ffi.calloc.free(binfo);
      }
    } catch (err) {
      LOGGER.w("[linux output info] $err");
    }

    final resolvedRate =
        rate > 0 ? rate : (fallbackFreq > 0 ? fallbackFreq : _linuxOutputRate);
    if (resolvedRate > 0) {
      _linuxOutputRate = resolvedRate;
    }
    final snapshot = LinuxOutputInfo(
      rate: resolvedRate,
      channels: chans,
      bufferMs: bufferMs,
      deviceName: deviceName,
      driver: driver,
      isAlsaExclusive: exclusiveMode && _linuxAlsaDeviceIndex > 0,
      deviceIndex: devIdx,
      soundServer: _linuxSoundServer,
    );
    _cachedLinuxOutputInfo = snapshot;
    return snapshot;
  }

  /// 读取 Linux 端 BASS / ALSA 输出设备参数（供「信号路径」面板与顶栏胶囊展示）。
  /// 命中初始化期缓存，避免每次 UI 重建触发约 20 ms 的同步 ALSA/PipeWire 设备查询。
  LinuxOutputInfo get linuxOutputInfo {
    if (!Platform.isLinux) return const LinuxOutputInfo();
    final cached = _cachedLinuxOutputInfo;
    if (cached != null) return cached;
    return _refreshLinuxOutputInfo(fallbackFreq: _linuxOutputRate);
  }

  /// 更新 Linux 首选 ALSA 硬件设备驱动名（空串 = 自动优先 USB DAC）。
  ///
  /// 若当前已处于 ALSA 独占模式，立即热切换到新设备并续播。
  Future<bool> setLinuxPreferredAlsaDriver(String driver) async {
    _linuxPreferredAlsaDriver = driver.trim();
    if (!Platform.isLinux || !exclusiveMode) return true;
    return _runLinuxExclusiveSerialized(_switchLinuxAlsaExclusiveDevice);
  }

  /// Linux ALSA 独占模式下按新曲目采样率重新初始化硬件设备。
  void _reinitLinuxAlsaForRate(int targetRate) {
    if (!Platform.isLinux || !exclusiveMode || _linuxAlsaDeviceIndex <= 0) {
      return;
    }
    _linuxLastRequestedRate = targetRate;
    _freeAllLinuxBassDevices();
    try {
      _bassInit(
        linuxDevice: _linuxAlsaDeviceIndex,
        linuxFreq: targetRate,
        linuxForceFreq: true,
      );
      LOGGER.i(
        "[linux alsa rate] requested=$targetRate Hz, actual=$_linuxOutputRate Hz (dev $_linuxAlsaDeviceIndex)",
      );
    } catch (err) {
      LOGGER.w(
          "[linux alsa rate] switch to $targetRate Hz failed: $err, falling back to 48kHz");
      try {
        _freeAllLinuxBassDevices();
        _bassInit(
          linuxDevice: _linuxAlsaDeviceIndex,
          linuxFreq: 48000,
          linuxForceFreq: false,
        );
      } catch (err2) {
        LOGGER.e(
            "[linux alsa rate] fallback failed: $err2, reverting to shared");
        _freeAllLinuxBassDevices();
        _linuxAlsaDeviceIndex = -1;
        _linuxLastRequestedRate = 0;
        exclusiveMode = false;
        // 必须归还 ReserveDevice1，避免声卡被永久占用导致其他应用无声
        unawaited(LinuxMediaSession.releaseAudioDevice().then((_) {
          if (!exclusiveMode) {
            try {
              _bassInit();
            } catch (_) {}
          }
        }));
      }
    }
  }

  /// 已在 ALSA 独占模式下热切换目标硬件设备（由 `_runLinuxExclusiveSerialized` 串行调用）。
  Future<bool> _switchLinuxAlsaExclusiveDevice() async {
    final target = selectLinuxAlsaDevice(
      listLinuxAudioDevices(),
      preferredDriver: _linuxPreferredAlsaDriver,
    );
    if (target == null) {
      showTextOnSnackBar("未检测到可用的 ALSA 硬件直通设备");
      return false;
    }
    if (target.index == _linuxAlsaDeviceIndex) return true;

    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    final wasPlaying = playerState == PlayerState.playing ||
        playerState == PlayerState.stalled;
    final srcRate = currentSourceFormat?.freq ?? 48000;
    final prevIdx = _linuxAlsaDeviceIndex;

    try {
      _positionUpdater?.cancel();
      _positionUpdater = null;
      if (_fstream != null) {
        freeFStream();
        _fstream = null;
      }
      _freeAllLinuxBassDevices();
      final targetCard = parseAlsaCardIndex(target.driver);
      if (targetCard != null) {
        final reserved = await LinuxMediaSession.reserveAudioDevice(targetCard);
        if (!reserved && _linuxSoundServer != "ALSA") {
          throw const FormatException("WirePlumber/PulseAudio 拒绝释放目标声卡");
        }
      }
      _linuxAlsaDeviceIndex = target.index;
      _linuxLastRequestedRate = srcRate > 0 ? srcRate : 48000;
      _bassInit(
        linuxDevice: target.index,
        linuxFreq: _linuxLastRequestedRate,
        linuxForceFreq: true,
      );
      if (lastPath != null) {
        setSource(lastPath, isUrl: lastUrl);
        setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
        if (lastPos > 0) seek(lastPos);
        if (wasPlaying) start();
      }
      showTextOnSnackBar("已切换 ALSA 硬件直通：${target.name}");
      return true;
    } catch (err, trace) {
      LOGGER.e("[linux alsa switch] failed: $err", stackTrace: trace);
      _freeAllLinuxBassDevices();
      _linuxAlsaDeviceIndex = prevIdx;
      var restored = false;
      try {
        if (prevIdx > 0) {
          LinuxAudioDevice? prevDev;
          for (final d in listLinuxAudioDevices()) {
            if (d.index == prevIdx) {
              prevDev = d;
              break;
            }
          }
          final prevCard =
              prevDev != null ? parseAlsaCardIndex(prevDev.driver) : null;
          final okReserve = prevCard == null
              ? true
              : await LinuxMediaSession.reserveAudioDevice(prevCard);
          if (okReserve || _linuxSoundServer == "ALSA") {
            _bassInit(
              linuxDevice: prevIdx,
              linuxFreq: srcRate,
              linuxForceFreq: true,
            );
            restored = true;
          }
        }
      } catch (_) {}
      if (!restored) {
        _freeAllLinuxBassDevices();
        _linuxAlsaDeviceIndex = -1;
        _linuxLastRequestedRate = 0;
        exclusiveMode = false;
        await LinuxMediaSession.releaseAudioDevice();
        try {
          _bassInit();
        } catch (_) {}
      }
      try {
        if (lastPath != null) {
          setSource(lastPath, isUrl: lastUrl);
          setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
          if (lastPos > 0) seek(lastPos);
          if (wasPlaying) start();
        }
      } catch (_) {}
      showTextOnSnackBar("无法切换到 ${target.name}（可能正被系统占用）");
      return false;
    }
  }

  /// Linux ALSA 硬件直通独占切换：
  /// 开启时先通过 WirePlumber D-Bus `ReserveDevice1` 请求释放目标声卡，
  /// 再按当前曲目采样率重新初始化 BASS；关闭或失败时先彻底关闭所有 ALSA 句柄，
  /// 再归还声卡并等待 WirePlumber 恢复 PipeWire Sink 后切回共享输出。
  Future<bool> _useLinuxAlsaExclusiveMode(bool exclusive) {
    return _runLinuxExclusiveSerialized(() async {
      final prevExclusive = exclusiveMode;
      if (prevExclusive == exclusive) return true;

      final lastPath = _fPath;
      final lastUrl = _fIsUrl;
      final lastPos = position;
      final wasPlaying = playerState == PlayerState.playing ||
          playerState == PlayerState.stalled;
      final srcRate = currentSourceFormat?.freq ?? 48000;

      if (exclusive) {
        final target = selectLinuxAlsaDevice(
          listLinuxAudioDevices(),
          preferredDriver: _linuxPreferredAlsaDriver,
        );
        if (target == null) {
          showTextOnSnackBar("未检测到可用的 ALSA 硬件直通设备，保持系统共享输出");
          return false;
        }
        try {
          _positionUpdater?.cancel();
          _positionUpdater = null;
          if (_fstream != null) {
            freeFStream();
            _fstream = null;
          }
          _freeAllLinuxBassDevices();
          // 先向 WirePlumber 请求释放声卡并接管 ReserveDevice1，避免 BASS_ERROR_BUSY
          final targetCard = parseAlsaCardIndex(target.driver);
          if (targetCard != null) {
            final reserved =
                await LinuxMediaSession.reserveAudioDevice(targetCard);
            if (!reserved && _linuxSoundServer != "ALSA") {
              throw const FormatException("未能通过 ReserveDevice1 取得声卡独占权");
            }
          }
          _linuxAlsaDeviceIndex = target.index;
          _linuxLastRequestedRate = srcRate > 0 ? srcRate : 48000;
          exclusiveMode = true;
          _bassInit(
            linuxDevice: target.index,
            linuxFreq: _linuxLastRequestedRate,
            linuxForceFreq: true,
          );
          if (lastPath != null) {
            setSource(lastPath, isUrl: lastUrl);
            setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
            if (lastPos > 0) seek(lastPos);
            if (wasPlaying) start();
          }
          showTextOnSnackBar("已切换 ALSA 硬件直通：${target.name}");
          return true;
        } catch (err, trace) {
          LOGGER.e("[linux alsa exclusive] failed: $err", stackTrace: trace);
          _freeAllLinuxBassDevices();
          _linuxAlsaDeviceIndex = -1;
          _linuxLastRequestedRate = 0;
          exclusiveMode = false;
          await LinuxMediaSession.releaseAudioDevice();
          try {
            _bassInit();
            if (lastPath != null) {
              setSource(lastPath, isUrl: lastUrl);
              setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
              if (lastPos > 0) seek(lastPos);
              if (wasPlaying) start();
            }
          } catch (_) {}
          showTextOnSnackBar("ALSA 硬件直通失败（设备可能正被系统占用），已回退共享输出");
          return false;
        }
      }

      // 退出 ALSA 硬件直通：无论中途是否异常，都确保先释放全部 ALSA 句柄再归还 ReserveDevice1，
      // 待 WirePlumber 重新接管声卡并恢复默认 Sink 后再重新初始化共享输出。
      try {
        _positionUpdater?.cancel();
        _positionUpdater = null;
        if (_fstream != null) {
          try {
            freeFStream();
          } catch (_) {}
          _fstream = null;
        }
      } finally {
        _freeAllLinuxBassDevices();
        _linuxAlsaDeviceIndex = -1;
        _linuxLastRequestedRate = 0;
        exclusiveMode = false;
        await LinuxMediaSession.releaseAudioDevice();
      }

      try {
        _bassInit();
        if (lastPath != null) {
          setSource(lastPath, isUrl: lastUrl);
          setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
          if (lastPos > 0) seek(lastPos);
          if (wasPlaying) start();
        }
        return true;
      } catch (err, trace) {
        LOGGER.e("[linux alsa exit] shared reinit failed: $err",
            stackTrace: trace);
        return false;
      }
    });
  }

  String _safeNativeString(ffi.Pointer<ffi.Char> ptr) {
    if (ptr == ffi.nullptr) return "";
    try {
      return ptr.cast<ffi.Utf8>().toDartString();
    } catch (_) {
      // Windows ANSI 设备名可能含非 UTF-8 字节，安全回退按 Latin-1/ASCII 解码
      final bytes = <int>[];
      final u8 = ptr.cast<ffi.Uint8>();
      for (var i = 0; i < 256; i++) {
        final b = u8[i];
        if (b == 0) break;
        bytes.add(b);
      }
      return String.fromCharCodes(bytes);
    }
  }

  // ---------------------------------------------------------------------
  // 安卓 USB 独占输出（位完美）
  // ---------------------------------------------------------------------

  /// 最近一次 USB 独占协商出的输出采样率（未打开时为 0）。
  int get usbRate => _usbRate;

  /// 最近一次 USB 独占协商出的输出声道数（未打开时为 0）。
  int get usbChannels => _usbChannels;

  /// 最近一次 USB 独占协商出的输出位深（未打开时为 0）。
  int get usbBitDepth => _usbBitDepth;

  /// USB 独占传输统计快照；未开启 / 未打开时返回 null。
  UsbTransportStats? get usbTransportStats {
    if (!Platform.isAndroid || !exclusiveMode || !_usbExclusiveOpened) {
      return null;
    }
    final usb = _usbExclusive;
    if (usb == null) return null;
    try {
      return UsbTransportStats(
        state: usb.state,
        underruns: usb.underruns,
        overruns: usb.overruns,
        dropFrames: usb.dropFrames,
        dupFrames: usb.dupFrames,
        bufferedFrames: usb.bufferedFrames,
        rate: _usbRate,
      );
    } catch (err) {
      LOGGER.w("[usb exclusive] read transport stats failed: $err");
      return null;
    }
  }

  /// USB 独占是否已打开且 DAC 支持硬件音量（Feature Unit）。
  bool get usbHwVolumeSupported =>
      Platform.isAndroid &&
      exclusiveMode &&
      _usbExclusiveOpened &&
      (_usbExclusive?.hasHwVolume ?? false);

  /// USB 独占当前是否实际使用数字（软件）音量：
  /// DSD 线协议直通期间无法做 PCM 数字音量缩放；其余情况按用户选择或回退规则决定。
  bool get usbUsesDigitalVolume =>
      Platform.isAndroid &&
      exclusiveMode &&
      _usbDsdWireMode == kUsbDsdWireNone &&
      (_usbDigitalVolume ||
          (_usbExclusiveOpened && !(_usbExclusive?.hasHwVolume ?? false)));

  /// 设置 USB 独占是否使用数字音量（用户偏好）。
  void setUsbDigitalVolume(bool digital) {
    if (_usbDigitalVolume == digital) return;
    _usbDigitalVolume = digital;
    _applyVolume();
    if (Platform.isAndroid && exclusiveMode && _usbExclusiveOpened) {
      final usb = _usbExclusive;
      if (usb != null && usb.hasHwVolume) {
        if (usbUsesDigitalVolume) {
          // 数字音量：DAC 硬件音量放到最大（0 dB）并解除静音，避免与软件增益双重衰减
          usb.setHwMute(false);
          usb.setHwVolume(usb.hwVolumeMax);
        } else {
          // 硬件音量：软件增益已在 _applyVolume 复位为 1.0（位完美）
          setUsbHwVolume(_volumeDsp);
        }
      }
    }
  }

  /// 把应用音量（0.0–1.0）映射到 DAC 硬件音量；0% 时同时触发硬件静音防止漏音。
  void setUsbHwVolume(double volume) {
    if (!Platform.isAndroid || !exclusiveMode || !_usbExclusiveOpened) return;
    final usb = _usbExclusive;
    if (usb == null || !usb.hasHwVolume) return;
    final v = volume.isFinite ? volume.clamp(0.0, 1.0).toDouble() : 1.0;
    final target = usbVolumeFromAppVolume(
      v,
      usb.hwVolumeMin,
      usb.hwVolumeMax,
    );
    if (target == null) return;
    final r = usb.setHwVolume(target);
    if (r != 0) {
      LOGGER.w("[usb exclusive] set hardware volume failed: $r");
    }
    usb.setHwMute(v <= 0.001);
  }

  /// 新解码通道创建后与 USB 引擎握手：
  /// - 引擎已打开且格式相同 → `setChannel` 切换（同步握手，生产者线程立即改读新句柄）；
  /// - 格式不同 → 关闭引擎（保留 Kotlin 设备占用与 DAC 硬件音量），由随后的 `start()` 重新 `usb_open`。
  void _attachUsbChannel(int handle) {
    if (!Platform.isAndroid || !exclusiveMode || !_usbExclusiveOpened) return;
    final usb = _usbExclusive;
    if (usb == null) return;
    final fmt = _channelFormat(handle);
    final wantWire = _fDsdPlan.wireMode;
    final wantRate =
        _fDsdPlan.isPassthrough ? _fDsdPlan.transportRate : fmt.freq;
    final wantBits = _fDsdPlan.isPassthrough
        ? (wantWire == kUsbDsdWireNative ? 32 : 24)
        : fmt.bits;
    if (wantWire == _usbDsdWireMode &&
        wantRate == _usbRate &&
        fmt.chans == _usbChannels &&
        (wantWire != kUsbDsdWireNone || wantBits == _usbBitDepth)) {
      final r = usb.setChannel(handle);
      if (r != 0) {
        LOGGER.w("[usb exclusive] setChannel failed: $r");
        _closeUsbOutput(handback: false);
      }
      return;
    }
    LOGGER.i(
      "[usb exclusive] source format changed "
      "(${wantRate}Hz/${fmt.chans}ch/${wantBits}bit/dsd=$wantWire vs "
      "${_usbRate}Hz/${_usbChannels}ch/${_usbBitDepth}bit/dsd=$_usbDsdWireMode), reopening engine",
    );
    _closeUsbOutput(handback: false);
  }

  // ---------------------------------------------------------------------
  // 安卓高清直出（Direct PCM · 原生 AudioTrack）
  // ---------------------------------------------------------------------

  void _attachDirectPcmChannel(int handle) {
    if (!_useDirectPcmEngine || !_directPcmOpened) return;
    final dp = _directPcm;
    if (dp == null) return;
    final fmt = _channelFormat(handle);
    final freq = fmt.freq > 0 ? fmt.freq : 48000;
    final chans = fmt.chans > 0 ? fmt.chans : 2;
    if (freq == _directPcmRate &&
        chans == _directPcmChannels &&
        fmt.bits == _directPcmBits) {
      final r = dp.setChannel(handle);
      if (r != 0) {
        LOGGER.w("[direct pcm] setChannel failed: $r");
        _closeDirectPcmOutput();
      }
      return;
    }
    LOGGER.i(
      "[direct pcm] source format changed "
      "(${freq}Hz/${chans}ch/${fmt.bits}bit vs "
      "${_directPcmRate}Hz/${_directPcmChannels}ch/${_directPcmBits}bit), reopening AudioTrack",
    );
    _closeDirectPcmOutput();
  }

  void _closeDirectPcmOutput() {
    if (_directPcmOpened) {
      final dp = _directPcm;
      if (dp != null) {
        try {
          dp.setChannel(0);
        } catch (err) {
          LOGGER.w("[direct pcm] detach channel failed: $err");
        }
        try {
          dp.close();
        } catch (err) {
          LOGGER.w("[direct pcm] close failed: $err");
        }
      }
    }
    _directPcmOpened = false;
    _directPcmRate = 0;
    _directPcmChannels = 0;
    _directPcmBits = 0;
    _lastDirectPcmSnapshot = null;
  }

  void _startAndroidDirectPcm() {
    final dp = _directPcm;
    if (dp == null || !dp.isAvailable) {
      throw const FormatException("Direct PCM 原生引擎不可用");
    }
    if (!_directPcmOpened) {
      final fmt = _channelFormat(_fstream!);
      final freq = fmt.freq > 0 ? fmt.freq : 48000;
      final chans = fmt.chans > 0 ? fmt.chans : 2;
      final code = dp.open(
        sourceRate: freq,
        sourceChannels: chans,
        sourceBits: fmt.bits,
        bassChannel: _fstream!,
      );
      if (code != 0) {
        throw FormatException("系统不支持该音源的 Direct PCM 输出（$freq Hz，错误码 $code）");
      }
      _directPcmOpened = true;
      _directPcmRate = dp.rate;
      _directPcmChannels = dp.channels;
      _directPcmBits = fmt.bits;
      _directPcmRoutingRev = dp.routingRevision;
      _lastDirectPcmSnapshot = dp.snapshot();
      LOGGER.i(
        "[direct pcm] opened ${_directPcmRate}Hz/${_directPcmChannels}ch/"
        "${dp.bitDepth}bit direct=${dp.isDirect} device=${dp.deviceName}",
      );
    }
    final r = dp.start();
    if (r != 0) {
      throw FormatException("Direct PCM 启动失败（错误码 $r）");
    }
    _lastDirectPcmSnapshot = dp.snapshot();
    onDirectPcmStateChanged?.call();
    _playerStateStreamController.add(playerState);
    _positionUpdater?.cancel();
    _positionUpdater = _getPositionUpdater();
  }

  void _pauseAndroidDirectPcm() {
    if (_directPcmOpened) {
      final r = _directPcm?.pause() ?? 0;
      if (r != 0) {
        LOGGER.w("[direct pcm] pause failed: $r");
      }
    }
    _positionUpdater?.cancel();
    _positionUpdater = null;
    _playerStateStreamController.add(playerState);
    _emitPosition();
  }

  /// 当前曲目无法以 Direct PCM 打开（如老旧 ROM 拒绝超高采样率）时，
  /// 临时回退到 BASS 共享输出无缝续播；下一曲自动重新尝试 Direct PCM。
  void _fallbackDirectPcmTrack({Object? reason}) {
    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    _closeDirectPcmOutput();
    if (_fstream != null) {
      freeFStream();
      _fstream = null;
    }
    _directPcmTrackFallback = true;
    try {
      try {
        _bass.BASS_Free();
      } catch (_) {}
      _bassInit();
      if (lastPath != null) {
        setSource(lastPath, isUrl: lastUrl);
        if (lastPos > 0) seek(lastPos);
        start();
      }
    } catch (err, trace) {
      LOGGER.e("[direct pcm fallback] restore failed: $err", stackTrace: trace);
    }
    onDirectPcmStateChanged?.call();
    if (reason != null) {
      LOGGER.w("[direct pcm] track fallback to BASS shared output: $reason");
    }
  }

  /// 关闭 USB 独占引擎（join native 线程、切 alt 0），但**不**释放 Kotlin 设备连接。
  /// [handback] 为 false 时（切歌重协商格式）保持 DAC 硬件音量不变，避免 0 dB 爆音风险。
  void _closeUsbOutput({bool handback = true}) {
    if (_usbExclusiveOpened) {
      final usb = _usbExclusive;
      if (usb != null) {
        try {
          usb.setChannel(0);
        } catch (err) {
          LOGGER.w("[usb exclusive] detach channel failed: $err");
        }
        try {
          if (handback) {
            usb.close();
          } else {
            usb.closeKeepVolume();
          }
        } catch (err) {
          LOGGER.w("[usb exclusive] close failed: $err");
        }
      }
    }
    _usbExclusiveOpened = false;
    _usbRate = 0;
    _usbChannels = 0;
    _usbBitDepth = 0;
    _usbDsdWireMode = kUsbDsdWireNone;
    _usbDsdMultiple = 0;
  }

  /// 首次打开 / 从暂停恢复 USB 独占输出；失败抛出 [FormatException]。
  void _startAndroidUsbExclusive() {
    final usb = _usbExclusive;
    if (usb == null) {
      throw FormatException(usbExclusiveErrorText(kUsbErrLibUnavailable));
    }
    if (!_usbExclusiveOpened) {
      final fd = _usbFd;
      if (fd == null || fd < 0) {
        throw FormatException(usbExclusiveErrorText(kUsbErrNoFd));
      }
      final fmt = _channelFormat(_fstream!);
      var freq = fmt.freq > 0 ? fmt.freq : 48000;
      final chans = fmt.chans > 0 ? fmt.chans : 2;
      var bits = fmt.bits;
      var activeWire = kUsbDsdWireNone;
      var activeMultiple = 0;

      final digitalGain =
          (usbDigitalGainFromVolume(_volumeDsp) * _balanceGain * _duckGain)
              .clamp(0.0, 1.0)
              .toDouble();
      usb.setOpenVolumeHint(
        preferDigital: _fDsdPlan.isPassthrough ? false : _usbDigitalVolume,
        digitalGain: digitalGain,
        appVolume: _volumeDsp,
      );
      if (_usbDigitalVolume && !_fDsdPlan.isPassthrough) {
        usb.setGain(digitalGain);
      }

      int code;
      if (_fDsdPlan.isPassthrough) {
        activeWire = _fDsdPlan.wireMode;
        activeMultiple = _fDsdPlan.dsdMultiple;
        freq = _fDsdPlan.transportRate;
        bits = activeWire == kUsbDsdWireNative ? 32 : 24;
        usb.setDsdConfig(wireMode: activeWire, silenceMs: _usbDsdSilenceMs);
        code = usb.open(
          fd: fd,
          sourceRate: freq,
          sourceChannels: chans,
          sourceBits: bits,
          bassChannel: _fstream!,
        );
        // 若 Native DSD 不被当前 DAC 支持，优先在 DoP 上限内自动降级为 DoP
        if (code != 0 &&
            activeWire == kUsbDsdWireNative &&
            (_usbDopMaxRate <= 0 || activeMultiple <= _usbDopMaxRate) &&
            _fDsdBitRate > 0) {
          LOGGER.w(
            "[usb dsd] Native DSD$activeMultiple unsupported ($code), trying DoP fallback",
          );
          activeWire = kUsbDsdWireDop;
          freq = _fDsdBitRate ~/ 16;
          bits = 24;
          usb.setDsdConfig(wireMode: activeWire, silenceMs: _usbDsdSilenceMs);
          code = usb.open(
            fd: fd,
            sourceRate: freq,
            sourceChannels: chans,
            sourceBits: bits,
            bassChannel: _fstream!,
          );
        }
        // 若 DoP / dCS 仍不被当前 DAC 支持，保持 USB 独占并重开为 DSD→PCM 解码流
        if (code != 0 && _fPath != null && !_fIsUrl) {
          LOGGER.w(
            "[usb dsd] DSD passthrough unsupported ($code), falling back to DSD->PCM",
          );
          final savedPath = _fPath!;
          final savedPos = position;
          _fDsdPlan = UsbDsdPlan.pcmFallback;
          _fDsdBitRate = 0;
          activeWire = kUsbDsdWireNone;
          activeMultiple = 0;
          freeFStream();
          _fstream = null;
          final p = savedPath.toNativeUtf8().cast<ffi.Void>();
          final pcmFlags = BASS.BASS_SAMPLE_FLOAT |
              BASS.BASS_ASYNCFILE |
              BASS.BASS_STREAM_DECODE;
          final pcmHandle =
              _bass.BASS_StreamCreateFile(BASS.FALSE, p, 0, 0, pcmFlags);
          ffi.malloc.free(p);
          if (pcmHandle != 0) {
            _fstream = pcmHandle;
            _applyLoopFlag();
            _applyVolume();
            if (savedPos > 0) {
              _bass.BASS_ChannelSetPosition(
                pcmHandle,
                _bass.BASS_ChannelSeconds2Bytes(pcmHandle, savedPos),
                BASS.BASS_POS_BYTE,
              );
            }
            final pcmFmt = _channelFormat(pcmHandle);
            freq = pcmFmt.freq > 0 ? pcmFmt.freq : 48000;
            bits = pcmFmt.bits;
            usb.setOpenVolumeHint(
              preferDigital: _usbDigitalVolume,
              digitalGain: digitalGain,
              appVolume: _volumeDsp,
            );
            if (_usbDigitalVolume) usb.setGain(digitalGain);
            usb.setDsdConfig(wireMode: kUsbDsdWireNone, silenceMs: 0);
            code = usb.open(
              fd: fd,
              sourceRate: freq,
              sourceChannels: pcmFmt.chans > 0 ? pcmFmt.chans : 2,
              sourceBits: bits,
              bassChannel: pcmHandle,
            );
          }
        }
      } else {
        usb.setDsdConfig(wireMode: kUsbDsdWireNone, silenceMs: 0);
        code = usb.open(
          fd: fd,
          sourceRate: freq,
          sourceChannels: chans,
          sourceBits: bits,
          bassChannel: _fstream!,
        );
      }

      if (code != 0) {
        throw FormatException(usbExclusiveErrorText(code));
      }
      _usbExclusiveOpened = true;
      _usbRate = usb.rate;
      _usbChannels = usb.channels;
      _usbBitDepth = usb.bitDepth;
      _usbDsdWireMode = activeWire;
      _usbDsdMultiple = activeMultiple;
      LOGGER.i(
        "[usb exclusive] opened ${usb.name} (${usb.vid.toRadixString(16)}:"
        "${usb.pid.toRadixString(16)}) ${_usbRate}Hz/${_usbChannels}ch/"
        "${_usbBitDepth}bit dsd=${usbDsdWireLabel(_usbDsdWireMode)} "
        "hwVol=${usb.hasHwVolume}",
      );
      // usb_open 内部已在预填充前按实际 DAC 能力应用好硬件音量或回退数字增益，
      // 这里再同步一次 Dart 状态，无需 flush（不丢弃曲首 120 ms）。
      _applyVolume();
      if (!usbUsesDigitalVolume) {
        setUsbHwVolume(_volumeDsp);
      }
      LOGGER.i(
        "[usb exclusive] volume: ${usbUsesDigitalVolume ? "digital" : "hardware"}",
      );
    }
    final r = usb.start();
    if (r != 0) {
      throw FormatException(usbExclusiveErrorText(r));
    }
    _playerStateStreamController.add(playerState);
    _positionUpdater?.cancel();
    _positionUpdater = _getPositionUpdater();
  }

  /// 暂停 USB 独占：URB 继续发静音保持 DAC 时钟锁定，恢复无 click。
  void _pauseAndroidUsbExclusive() {
    if (_usbExclusiveOpened) {
      final r = _usbExclusive?.pause() ?? 0;
      if (r != 0) {
        LOGGER.w("[usb exclusive] pause failed: $r");
      }
    }
    _positionUpdater?.cancel();
    _positionUpdater = null;
    _playerStateStreamController.add(playerState);
    _emitPosition();
  }

  /// USB DAC 被拔出：关闭引擎、释放 fd 引用并回退共享输出续播。
  void onUsbDeviceDetached() {
    if (!Platform.isAndroid) return;
    _usbFd = null;
    if (!exclusiveMode) return;
    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    final prevState = playerState;
    final wasPlaying = prevState == PlayerState.playing ||
        prevState == PlayerState.stalled ||
        prevState == PlayerState.pausedDevice;
    LOGGER.w("[usb exclusive] device detached, falling back to shared output");
    _positionUpdater?.cancel();
    _positionUpdater = null;
    _closeUsbOutput();
    if (_fstream != null) {
      freeFStream();
      _fstream = null;
    }
    exclusiveMode = false;
    try {
      try {
        _bass.BASS_Free();
      } catch (_) {}
      _bassInit();
      if (lastPath != null) {
        setSource(lastPath, isUrl: lastUrl);
        setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
        if (lastPos > 0) seek(lastPos);
        if (wasPlaying) start();
      }
    } catch (err, trace) {
      LOGGER.e("[usb exclusive] detach fallback failed: $err",
          stackTrace: trace);
    }
  }

  /// 用解码通道创建独占模式下的混音流（按 [format] 重采样/下混）。
  int _createExclusiveMixer(
    int source,
    ExclusiveFormat format,
    int sourceChans,
  ) {
    final mix = _bassMix;
    if (mix == null) return 0;
    final mixer = mix.BASS_Mixer_StreamCreate(
      format.freq,
      format.chans,
      BASS.BASS_STREAM_DECODE |
          BASS.BASS_SAMPLE_FLOAT |
          BASS_MIX.BASS_MIXER_NOSPEAKER,
    );
    if (mixer == 0) return 0;
    var flags = BASS_MIX.BASS_MIXER_CHAN_LIMIT;
    if (sourceChans != format.chans) {
      flags |= BASS_MIX.BASS_MIXER_CHAN_DOWNMIX;
    }
    if (mix.BASS_Mixer_StreamAddChannel(mixer, source, flags) == BASS.FALSE) {
      _bass.BASS_StreamFree(mixer);
      return 0;
    }
    return mixer;
  }

  void _freeExclusiveMixer({bool stopWasapi = true}) {
    final mixer = _exclusiveMixer;
    _wasapiOutputRate = 0;
    _wasapiOutputChannels = 0;
    if (mixer == null) return;
    _exclusiveMixer = null;
    _cachedLinuxOutputInfo = null;
    if (stopWasapi && exclusiveMode && Platform.isWindows) {
      try {
        _bassWasapi!.BASS_WASAPI_Stop(BASS.TRUE);
      } catch (err) {
        LOGGER.w("[wasapi exclusive] stop failed: $err");
      }
    }
    _bass.BASS_StreamFree(mixer);
  }

  /// 初始化 WASAPI 独占输出（传入供 WASAPIPROC_BASS 读取的通道句柄）。
  /// 返回 0 表示成功，否则返回 BASS 错误码。
  int _wasapiInit(int channelHandle) {
    final ok = _bassWasapi!.BASS_WASAPI_Init(
      -1,
      0,
      0,
      BASS.BASS_WASAPI_EXCLUSIVE |
          BASS.BASS_WASAPI_EVENT |
          BASS.BASS_WASAPI_AUTOFORMAT,
      0.05,
      0,
      ffi.Pointer<BASS.WASAPIPROC>.fromAddress(-1),
      ffi.Pointer<ffi.Void>.fromAddress(channelHandle),
    );
    if (ok != BASS.FALSE) return 0;
    final code = _bass.BASS_ErrorGetCode();
    if (code == BASS.BASS_ERROR_ALREADY) {
      _bassWasapi!.BASS_WASAPI_Free();
      return _wasapiInit(channelHandle);
    }
    if (code == BASS.BASS_ERROR_INIT) {
      _bassInit();
      return _wasapiInit(channelHandle);
    }
    return code;
  }

  /// 准备独占输出：为当前源选择设备支持的格式并初始化 WASAPI。
  ///
  /// 优先使用源采样率（不重采样）；若设备不支持（例如设备仅支持 48kHz 独占而
  /// 歌曲为 44.1kHz），则借助 BASSMIX 重采样到设备支持的采样率后重试。
  /// 全部失败时抛出 [FormatException]。
  void _prepareExclusiveOutput() {
    final source = _fstream!;

    // 同一音源恢复播放：复用已有混音流，只需重新初始化 WASAPI
    if (_exclusiveMixer != null) {
      final code = _wasapiInit(_exclusiveMixer!);
      if (code == 0) return;
      _freeExclusiveMixer(stopWasapi: false);
      if (code != BASS.BASS_ERROR_FORMAT) {
        throw _wasapiException(code);
      }
    }

    final format = _channelFormat(source);
    final sourceChans = format.chans <= 0 ? 2 : format.chans;

    if (_bassMix != null) {
      final candidates = buildExclusiveCandidates(format.freq, sourceChans);
      var lastCode = BASS.BASS_ERROR_FORMAT;
      for (final candidate in candidates) {
        final mixer = _createExclusiveMixer(source, candidate, sourceChans);
        if (mixer == 0) continue;
        final code = _wasapiInit(mixer);
        if (code == 0) {
          _exclusiveMixer = mixer;
          _wasapiOutputRate = candidate.freq;
          _wasapiOutputChannels = candidate.chans;
          LOGGER.i(
            "[wasapi exclusive] output ${candidate.freq}Hz/${candidate.chans}ch "
            "(source ${format.freq}Hz/${format.chans}ch)",
          );
          return;
        }
        _bass.BASS_StreamFree(mixer);
        lastCode = code;
        if (code != BASS.BASS_ERROR_FORMAT) break;
      }
      throw _wasapiException(lastCode);
    }

    // 未加载 bassmix：直接使用源解码通道（要求设备支持源格式）
    final code = _wasapiInit(source);
    if (code == 0) {
      _wasapiOutputRate = format.freq;
      _wasapiOutputChannels = sourceChans;
      return;
    }
    throw _wasapiException(code);
  }

  FormatException _wasapiException(int code) {
    switch (code) {
      case BASS.BASS_ERROR_WASAPI:
        return const FormatException("WASAPI is not available.");
      case BASS.BASS_ERROR_DEVICE:
        return const FormatException("device is invalid.");
      case BASS.BASS_ERROR_NOTAVAIL:
        return const FormatException(
            "Exclusive mode and/or event-driven buffering is unavailable on the device, or WASAPIPROC_PUSH is unavailable on input devices and when using event-driven buffering.");
      case BASS.BASS_ERROR_DRIVER:
        return const FormatException("The driver could not be initialized.");
      case BASS.BASS_ERROR_HANDLE:
        return const FormatException(
            "The BASS channel handle in user is invalid, or not of the required type.");
      case BASS.BASS_ERROR_FORMAT:
        return const FormatException(
            "The specified format (or that of the BASS channel) is not supported by the device. If the BASS_WASAPI_AUTOFORMAT flag was specified, no other format could be found either.");
      case BASS.BASS_ERROR_BUSY:
        return const FormatException(
            "The device is already in use, eg. another process may have initialized it in exclusive mode.");
      case BASS.BASS_ERROR_WASAPI_BUFFER:
        return const FormatException(
            "buffer is too large or small (exclusive mode only).");
      case BASS.BASS_ERROR_WASAPI_CATEGORY:
        return const FormatException("The category/raw mode could not be set.");
      case BASS.BASS_ERROR_WASAPI_DENIED:
        return const FormatException(
            "Access to the device is denied. This could be due to privacy settings.");
      case BASS.BASS_ERROR_UNKNOWN:
        return const FormatException("Some other mystery problem!");
      default:
        return FormatException("WASAPI 独占模式初始化失败（错误码 $code）。");
    }
  }

  String _friendlyWasapiError(Object err) {
    final text = err.toString();
    if (text.contains("not supported by the device") ||
        text.contains("AUTOFORMAT")) {
      return "设备不支持当前音频格式";
    }
    if (text.contains("already in use") || text.contains("exclusive use")) {
      return "音频设备已被其他程序独占";
    }
    if (text.contains("Access to the device is denied")) {
      return "系统禁止访问音频设备";
    }
    if (text.contains("unavailable on the device")) {
      return "设备不支持独占模式";
    }
    return text.replaceFirst("FormatException: ", "");
  }

  /// 独占模式启动失败时自动回退到共享模式继续播放，并提示用户。
  void _fallbackToSharedMode({Object? reason}) {
    final lastPath = _fPath;
    final lastUrl = _fIsUrl;
    final lastPos = position;
    final isAndroid = Platform.isAndroid;
    if (isAndroid) {
      _closeUsbOutput();
      _usbFd = null;
    }
    if (Platform.isWindows) {
      try {
        _bassWasapi!.BASS_WASAPI_Stop(BASS.TRUE);
      } catch (_) {}
      try {
        _bassWasapi!.BASS_WASAPI_Free();
      } catch (_) {}
    }
    _freeExclusiveMixer(stopWasapi: false);
    exclusiveMode = false;
    if (isAndroid) {
      // 安卓独占时 BASS 初始化的是无声设备，需先释放再按共享模式重新初始化
      try {
        _bass.BASS_Free();
      } catch (_) {}
    }
    try {
      _bassInit();
    } catch (err, trace) {
      LOGGER.e("[exclusive fallback] bass init failed: $err",
          stackTrace: trace);
    }
    try {
      if (lastPath != null) {
        setSource(lastPath, isUrl: lastUrl);
        setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
        if (lastPos > 0) seek(lastPos);
        start();
      }
    } catch (err, trace) {
      LOGGER.e("[exclusive fallback] restore failed: $err", stackTrace: trace);
    }
    if (isAndroid) {
      final detail = reason == null
          ? ""
          : "：${reason.toString().replaceFirst('FormatException: ', '')}";
      showTextOnSnackBar("USB 独占输出不可用$detail，已切换为共享输出播放");
    } else {
      showTextOnSnackBar("独占模式不可用（设备不支持当前音频格式或设备被占用），已切换为共享模式播放");
    }
  }

  void _start_wasapiExclusive() {
    _prepareExclusiveOutput();

    if (_bassWasapi!.BASS_WASAPI_Start() == BASS.FALSE) {
      var code = _bass.BASS_ErrorGetCode();
      if (code == BASS.BASS_ERROR_INIT) {
        _bassInit();
        _freeExclusiveMixer(stopWasapi: false);
        _prepareExclusiveOutput();
        if (_bassWasapi!.BASS_WASAPI_Start() == BASS.TRUE) {
          _playerStateStreamController.add(playerState);
          _positionUpdater = _getPositionUpdater();
          return;
        }
        code = _bass.BASS_ErrorGetCode();
      }
      throw _wasapiException(code);
    }
    _playerStateStreamController.add(playerState);
    _positionUpdater = _getPositionUpdater();
  }

  /// start/resume channel
  ///
  /// do nothing if [setSource] hasn't been called
  void start() {
    if (_fstream == null) return;

    if (exclusiveMode && !Platform.isLinux) {
      if (Platform.isAndroid) {
        try {
          return _startAndroidUsbExclusive();
        } catch (err, trace) {
          LOGGER.e("[usb exclusive] start failed: $err", stackTrace: trace);
          _fallbackToSharedMode(reason: err);
          return;
        }
      }
      try {
        return _start_wasapiExclusive();
      } catch (err, trace) {
        LOGGER.e("[wasapi exclusive] start failed: $err", stackTrace: trace);
        _fallbackToSharedMode();
        return;
      }
    }

    if (_useDirectPcmEngine) {
      try {
        return _startAndroidDirectPcm();
      } catch (err, trace) {
        LOGGER.e("[direct pcm] start failed: $err", stackTrace: trace);
        _fallbackDirectPcmTrack(reason: err);
        return;
      }
    }

    // 已经处于播放状态且轮询在运行时直接返回：
    // 重复 start() 会创建多个进度轮询定时器，未被取消的旧定时器会在曲目结束时
    // 重复发送 completed，导致「下一首刚响一下又切到再下一首」。
    if (playerState == PlayerState.playing && _positionUpdater != null) {
      return;
    }

    var started = _bass.BASS_ChannelStart(_fstream!) != 0;
    if (!started) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_DECODE:
          throw const FormatException(
              "handle is a decoding channel, so cannot be played.");
        case BASS.BASS_ERROR_START:
          _startDevice();
          started = _bass.BASS_ChannelStart(_fstream!) != 0;
          break;
      }
    }

    _playerStateStreamController.add(playerState);
    _positionUpdater?.cancel();
    _positionUpdater = _getPositionUpdater();
  }

  void _pause_wasapiExclusive() {
    if (_bassWasapi!.BASS_WASAPI_Stop(BASS.FALSE) == BASS.TRUE) {
      _playerStateStreamController.add(playerState);
      _positionUpdater?.cancel();
      _positionUpdater = null;
    }
  }

  /// pause channel, call [start] to resume channel
  ///
  /// do nothing if [setSource] hasn't been called
  void pause() {
    if (_fstream == null) return;

    if (exclusiveMode && !Platform.isLinux) {
      if (Platform.isAndroid) return _pauseAndroidUsbExclusive();
      return _pause_wasapiExclusive();
    }

    if (_useDirectPcmEngine) {
      return _pauseAndroidDirectPcm();
    }

    if (_bass.BASS_ChannelPause(_fstream!) == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_DECODE:
          throw const FormatException(
              "handle is a decoding channel, so cannot be played or paused.");
        case BASS.BASS_ERROR_NOPLAY:
          // 已经暂停 / 已停止：不是错误，仍同步一次状态给界面
          break;
      }
    }

    _positionUpdater?.cancel();
    _positionUpdater = null;
    _playerStateStreamController.add(playerState);
    _emitPosition();
  }

  /// set channel's position to given [position]
  ///
  /// 返回是否定位成功。定位失败（例如越界）不再抛异常：异常会中断界面
  /// 进度条的回调，导致 Slider 内部状态卡死（拖动后回弹、再也拖不动）。
  ///
  /// do nothing if [setSource] hasn't been called
  bool seek(double position) {
    if (_fstream == null) return false;
    if (!position.isFinite) return false;

    final total = length;
    var target = position;
    if (total > 0) {
      // 不允许定位到歌曲末尾：落在末尾会立即触发播放结束 / 自动切歌
      final maxPos = total > 0.25 ? total - 0.05 : total;
      target = target.clamp(0.0, maxPos).toDouble();
    } else if (target < 0) {
      target = 0.0;
    }

    // USB 独占：BASS_ChannelSetPosition 由 native 生产者线程代执行（同步握手）
    if (Platform.isAndroid && exclusiveMode && _usbExclusiveOpened) {
      final r = _usbExclusive!.seek(target);
      if (r != 0) {
        LOGGER.w(
            "[usb exclusive] seek to ${target.toStringAsFixed(3)}s failed: $r");
        return false;
      }
      _emitPosition();
      return true;
    }

    // 高清直出（Direct PCM）：由音频播放线程同步执行 seek + 清硬件缓冲
    if (_useDirectPcmEngine && _directPcmOpened) {
      final r = _directPcm!.seek(target);
      if (r != 0) {
        LOGGER.w(
            "[direct pcm] seek to ${target.toStringAsFixed(3)}s failed: $r");
        return false;
      }
      _emitPosition();
      return true;
    }

    var ok = _bass.BASS_ChannelSetPosition(
      _fstream!,
      _bass.BASS_ChannelSeconds2Bytes(_fstream!, target),
      BASS.BASS_POS_BYTE,
    );
    if (ok == 0) {
      final code = _bass.BASS_ErrorGetCode();
      // 某些格式定位到边界（如时长换算字节后略微越界）会返回
      // BASS_ERROR_POSITION：稍微往前退一点重试一次。
      if (code == BASS.BASS_ERROR_POSITION && target > 0.3) {
        final retry = (target - 0.25).clamp(0.0, target).toDouble();
        ok = _bass.BASS_ChannelSetPosition(
          _fstream!,
          _bass.BASS_ChannelSeconds2Bytes(_fstream!, retry),
          BASS.BASS_POS_BYTE,
        );
      }
      if (ok == 0) {
        LOGGER.w(
          "[bass seek] seek to ${target.toStringAsFixed(3)}s failed: "
          "${_bass.BASS_ErrorGetCode()}",
        );
        return false;
      }
    }

    // 立即推送新进度：暂停状态下轮询定时器已取消，若不主动推送界面会停在旧位置
    _emitPosition();
    return true;
  }

  /// It is not necessary to individually free the samples/streams/musics
  /// as these are all automatically freed after [setSource] or [free] is called.
  ///
  /// do nothing if [setSource] hasn't been called
  void freeFStream() {
    if (_fstream == null) return;

    // USB 独占：先同步摘除解码通道（阻塞至生产者线程不再触碰旧句柄），
    // 之后才能安全 BASS_StreamFree。
    if (_usbExclusiveOpened) {
      try {
        _usbExclusive?.setChannel(0);
      } catch (err) {
        LOGGER.w("[usb exclusive] detach channel failed: $err");
      }
    }

    if (_directPcmOpened) {
      try {
        _directPcm?.setChannel(0);
      } catch (err) {
        LOGGER.w("[direct pcm] detach channel failed: $err");
      }
    }

    if (_exclusiveMixer != null) {
      // 先停止并释放独占输出，避免 WASAPI 回调继续读取即将释放的混音流
      try {
        _bassWasapi!.BASS_WASAPI_Stop(BASS.TRUE);
        _bassWasapi!.BASS_WASAPI_Free();
      } catch (err) {
        LOGGER.w("[wasapi exclusive] free failed: $err");
      }
      _bass.BASS_StreamFree(_exclusiveMixer!);
      _exclusiveMixer = null;
    _cachedLinuxOutputInfo = null;
    }

    if (_bass.BASS_StreamFree(_fstream!) == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          LOGGER.w("StreamFree is called on a invalid handle.");
          break;
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "Device streams (STREAMPROC_DEVICE) cannot be freed.");
      }
    }
  }

  /// Frees all resources used by the output device,
  /// including all its samples, streams and MOD musics.
  ///
  /// Also free the bass.dll.
  void free() {
    if (Platform.isAndroid) {
      // 先停 USB 与 Direct PCM 原生线程（join），确保 BASS_Free 前没有线程在读 BASS 句柄
      _closeDirectPcmOutput();
      _closeUsbOutput();
      _usbFd = null;
    }
    if (Platform.isWindows && exclusiveMode) {
      _bassWasapi!.BASS_WASAPI_Stop(BASS.TRUE);
      _bassWasapi!.BASS_WASAPI_Free();
    }
    _exclusiveMixer = null;
    _cachedLinuxOutputInfo = null;

    if (Platform.isLinux) {
      _freeAllLinuxBassDevices();
      unawaited(LinuxMediaSession.releaseAudioDevice());
    } else if (_bass.BASS_Free() == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_INIT:
          LOGGER.w("BASS_Free is called before BASS_Init complete normally.");
          break;
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "The device is currently being reinitialized.");
      }
    }

    _bassWasapiLib?.close();
    _bassMixLib?.close();
    _bassLib.close();

    _positionUpdater?.cancel();
    _playerStateStreamController.close();
    _positionStreamController.close();
  }
}
