import 'dart:async';
import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/jellyfin/jellyfin_source.dart';
import 'package:coriander_player/play_service/audio_output_bridge.dart';
import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:coriander_player/play_service/play_queue_logic.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/signal_path.dart';
import 'package:coriander_player/play_service/system_volume_bridge.dart';
import 'package:coriander_player/play_service/usb_exclusive_bridge.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:coriander_player/src/rust/api/smtc_flutter.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/foundation.dart';

export 'package:coriander_player/play_service/play_queue_logic.dart'
    show PlayMode, UnifiedPlayMode;

/// 只通知 now playing 变更
class PlaybackService extends ChangeNotifier {
  final PlayService playService;

  late StreamSubscription _playerStateStreamSub;
  late StreamSubscription _smtcEventStreamSub;
  StreamSubscription<UsbDeviceEvent>? _usbEventSub;
  StreamSubscription<double>? _systemVolumeSub;

  /// 独占 + 数字音量下是否已把系统媒体音量对齐到应用音量。
  bool _usbSystemVolumeSynced = false;

  PlaybackService(this.playService) {
    if (Platform.isAndroid) {
      _usbBridge.init();
      _usbEventSub = _usbBridge.events.listen(_onUsbEvent);
      SystemVolumeBridge.instance.init();
      _systemVolumeSub =
          SystemVolumeBridge.instance.changes.listen(_onSystemVolumeChanged);
      if (!_pref.androidUsbExclusive) {
        // 共享输出下系统媒体音量就是实际响度：启动时同步到应用音量滑块
        unawaited(_adoptSystemVolume());
      }
    }

    _playerStateStreamSub = playerStateStream.listen((event) {
      if (event == PlayerState.completed) {
        _autoNextAudio();
      }
    });

    _smtcEventStreamSub = _smtc.subscribeToControlEvents().listen((event) {
      switch (event) {
        case SMTCControlEvent.play:
          start();
          break;
        case SMTCControlEvent.pause:
          pause();
          break;
        case SMTCControlEvent.previous:
          lastAudio();
          break;
        case SMTCControlEvent.next:
          nextAudio();
          break;
        case SMTCControlEvent.unknown:
      }
    });

    positionStream.listen((progress) {
      _smtc.updateTimeProperties(progress: (progress * 1000).floor());
    });

    _loudness.onEntryUpdated = _onLoudnessUpdated;

    // 恢复上次的单曲循环设置：交给 BASS 原生循环标志，保证曲末无缝。
    _player.setLoopCurrent(_pref.playMode == PlayMode.singleLoop);
    // 恢复 USB 独占音量方式（数字音量 / DAC 硬件音量）与 DSD 输出设置。
    _player.setUsbDigitalVolume(_pref.androidUsbDigitalVolume);
    _syncUsbDsdConfig();
    if (Platform.isLinux) {
      unawaited(_player.setLinuxPreferredAlsaDriver(_pref.linuxAlsaDevice));
    }
    // 监听 Direct PCM 路由与协商状态变化
    _player.onDirectPcmStateChanged = _updateDirectPcmStatus;
  }

  final _player = BassPlayer();
  final _smtc = SmtcFlutter();
  PlaybackPreference get _pref => AppPreference.instance.playbackPref;
  final _loudness = LoudnessService.instance;
  final _usbBridge = UsbExclusiveBridge.instance;

  /// 当前 USB 独占输出状态（DAC 名称 / 采样率 / 位深 / 硬件音量）；未启用为 null。
  final ValueNotifier<UsbExclusiveStatus?> usbStatus = ValueNotifier(null);

  /// 当前安卓高清直出（Direct PCM）实时状态；未启用或未打开时为 null。
  final ValueNotifier<DirectPcmStatus?> directPcmStatus = ValueNotifier(null);

  void _updateDirectPcmStatus() {
    directPcmStatus.value = _player.directPcmStatus;
    _sharedOutputRate.value = _player.sharedOutputRate;
  }

  /// USB 设备接入 / 拔出时自增，供设置页刷新设备列表与状态。
  final ValueNotifier<int> usbDevicesRevision = ValueNotifier(0);

  /// 当前曲目实际应用的音量平衡增益（dB）；null 表示未应用（关闭/远程/分析中/无数据）。
  final ValueNotifier<double?> balanceGainDb = ValueNotifier(null);

  /// 当前曲目是否正在后台分析响度。
  final ValueNotifier<bool> balanceAnalyzing = ValueNotifier(false);

  bool get volumeBalanceEnabled => _pref.volumeBalance;

  /// 开关音量平衡：立即对当前曲目生效，并在开启时后台分析曲库中尚未分析的曲目。
  void setVolumeBalance(bool enabled) {
    if (_pref.volumeBalance == enabled) return;
    _pref.volumeBalance = enabled;
    if (enabled) {
      _applyVolumeBalance();
      startBalanceScan();
    } else {
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
    }
    notifyListeners();
  }

  /// 后台顺序分析音乐库中尚未分析的本地曲目（仅在开启音量平衡时执行）。
  void startBalanceScan() {
    if (!_pref.volumeBalance) return;
    _loudness.scanLibrary(
      AudioLibrary.instance.audioCollection,
      shouldContinue: () => _pref.volumeBalance,
    );
  }

  /// 曲目标签/响度数据更新后重新应用当前曲目的音量平衡增益。
  void refreshVolumeBalance() {
    _applyVolumeBalance();
    notifyListeners();
  }

  void _onLoudnessUpdated(String path) {
    if (nowPlaying?.path != path) return;
    if (!_pref.volumeBalance) return;
    balanceAnalyzing.value = false;
    _applyVolumeBalance();
  }

  /// 当前音量平衡是否因 USB 独占硬件音量（位完美）模式而被旁路。
  bool get volumeBalanceBypassedByExclusive =>
      Platform.isAndroid && _exclusiveMode.value && !_player.usbUsesDigitalVolume;

  /// 计算并应用当前曲目的音量平衡增益；若尚无数据则请求后台分析（当前曲目优先）。
  void _applyVolumeBalance() {
    // USB 独占硬件音量（位完美）期间旁路音量平衡；数字音量模式允许叠加平衡增益。
    if (volumeBalanceBypassedByExclusive) {
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      return;
    }
    final audio = nowPlaying;
    if (!_pref.volumeBalance || audio == null || audio.isRemote) {
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      return;
    }

    final gainDb = _loudness.gainDbFor(audio);
    if (gainDb != null) {
      balanceAnalyzing.value = false;
      _setBalanceGain(gainDb);
      return;
    }

    _setBalanceGain(null);
    if (!_loudness.needsAnalysis(audio)) return;

    balanceAnalyzing.value = true;
    _loudness.analyze(audio, priority: true).then((g) {
      if (!_pref.volumeBalance) return;
      if (nowPlaying?.path != audio.path) return;
      balanceAnalyzing.value = false;
      if (g != null) _setBalanceGain(g);
    }).catchError((err) {
      LOGGER.e("[volume balance] analyze error: $err");
      if (nowPlaying?.path == audio.path) {
        balanceAnalyzing.value = false;
      }
    });
  }

  void _setBalanceGain(double? gainDb) {
    if (gainDb == null) {
      _player.setBalanceGain(1.0);
      balanceGainDb.value = null;
      return;
    }
    _player.setBalanceGain(LoudnessService.linearFromDb(gainDb));
    balanceGainDb.value = gainDb;
    LOGGER.i("[volume balance] apply ${gainDb.toStringAsFixed(2)} dB");
  }

  late final _exclusiveMode = ValueNotifier(_player.exclusiveMode);
  ValueNotifier<bool> get exclusiveMode => _exclusiveMode;

  /// 独占模式（Windows：WASAPI 独占；Linux：ALSA 硬件直通；Android：USB 独占 · 位完美）
  Future<void> useExclusiveMode(bool exclusive) async {
    if (Platform.isAndroid) {
      await _useAndroidUsbExclusiveMode(exclusive);
      return;
    }
    await _player.useExclusiveMode(exclusive);
    // 若独占启动失败自动回退到共享模式，同步真实状态并通知订阅方刷新界面
    _exclusiveMode.value = _player.exclusiveMode;
    _updateDirectPcmStatus();
    notifyListeners();
  }

  /// 安卓 USB 独占开关：先通过 Kotlin 桥打开设备拿 fd，再交给 [BassPlayer]。
  Future<void> _useAndroidUsbExclusiveMode(bool exclusive) async {
    if (exclusive) {
      if (_player.exclusiveMode) {
        _exclusiveMode.value = true;
        return;
      }
      final r = await _usbBridge.ensureOpen();
      if (!r.ok) {
        showTextOnSnackBar(r.errorText);
        _exclusiveMode.value = _player.exclusiveMode;
        _updateDirectPcmStatus();
        return;
      }
      final ok = await _player.useExclusiveMode(true, usbFd: r.fd);
      _exclusiveMode.value = _player.exclusiveMode;
      _updateDirectPcmStatus();
      if (!ok) {
        // 启动失败（已回退共享输出）：释放设备并清除偏好
        await _usbBridge.release();
        _exclusiveMode.value = false;
        _pref.androidUsbExclusive = false;
        await AppPreference.instance.save();
        _updateUsbStatus();
        return;
      }
      _pref.androidUsbExclusive = true;
      await AppPreference.instance.save();
      _applyVolumeBalance();
      // 数字音量模式下硬件音量由 usb_open 放到最大（软件增益在解码端控制）；
      // 只有 DAC 硬件音量模式才把应用音量映射到 Feature Unit。
      if (_player.usbHwVolumeSupported && !_player.usbUsesDigitalVolume) {
        _player.setUsbHwVolume(_player.volumeDsp);
      }
      _updateUsbStatus();
      _updateDirectPcmStatus();
      return;
    }

    // 关闭 USB 独占：BassPlayer 先关闭 native 引擎并切回 alt 0，再通过
    // onUsbClosed 回调把 USB 设备交还系统（Kotlin 释放接口）并等待系统音频路由
    // 重新接管；只有完成之后才 BASS_Free / BASS_Init 共享输出并续播。
    // 旧流程先切回共享输出、后释放 Kotlin 连接，BASS 会在系统 USB 音频仍被
    // 独占占用时初始化 AAudio 流，导致切回共享后无声且只能重启应用恢复。
    await _player.useExclusiveMode(
      false,
      onUsbClosed: () async {
        await _usbBridge.release();
        await _waitUsbAudioRouteSettled();
      },
    );
    _exclusiveMode.value = _player.exclusiveMode;
    _updateDirectPcmStatus();
    if (_exclusiveMode.value) return; // 切换失败保持独占
    if (_usbBridge.isOpen) {
      // 兜底：极端情况下（BassPlayer 未进入退出流程）确保设备连接已释放
      await _usbBridge.release();
    }
    _pref.androidUsbExclusive = false;
    await AppPreference.instance.save();
    _applyVolumeBalance();
    // 切回共享输出后系统媒体音量重新成为响度控制：对齐到应用音量，
    // 避免独占期间（如硬件音量模式下按过音量键）系统音量与滑块不一致。
    _pushSystemVolume(_player.volumeDsp);
    _updateUsbStatus();
  }

  /// 退出 USB 独占后等待系统音频路由重新接管 USB 音频设备。
  ///
  /// Kotlin 侧 releaseInterface 后，内核 snd-usb-audio 需要重新绑定、系统
  /// AudioPolicy 需要重新挂载 USB 输出设备。若立刻初始化 BASS 共享输出，
  /// AAudio 输出流可能建立在尚未恢复 / 正在切换的 USB 输出上，表现为无声。
  /// 这里先留出最小切换窗口，再确认 USB 输出设备重新出现后返回。
  Future<void> _waitUsbAudioRouteSettled() async {
    if (!Platform.isAndroid) return;
    // 最小切换窗口：给内核重新绑定与音频服务更新留出时间
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final st = await _usbBridge.status();
    var usbOutputSeen = false;
    if (st.connected) {
      // USB 设备仍连接：若独占期间 USB 输出曾从 AudioManager 设备列表消失，
      // 轮询等待它重新出现（最多 800 ms）；若列表一直保留则直接进入稳定等待。
      final deadline = DateTime.now().add(const Duration(milliseconds: 800));
      while (DateTime.now().isBefore(deadline)) {
        final info = await AudioOutputBridge.instance.getInfo();
        if (info.usbConnected) {
          usbOutputSeen = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      // 输出设备重新出现后再留一小段路由稳定时间
      await Future<void>.delayed(
        Duration(milliseconds: usbOutputSeen ? 60 : 0),
      );
      // 刷新共享输出信息（USB DAC 支持采样率 / 主混音率），供 Direct 模式选率
      await _player.refreshSharedOutputInfo();
    }
  }

  /// 启动时恢复上次的 USB 独占偏好（静默：仅在已连接且已授权时打开，不弹权限框）。
  ///
  /// 必须在 `restoreLastPlayed()` 之前调用，使 `setSource` 以解码模式创建音源。
  Future<void> restoreUsbExclusiveMode() async {
    if (!Platform.isAndroid) return;
    if (!_pref.androidUsbExclusive) return;
    if (_player.exclusiveMode) return;
    final r = await _usbBridge.tryOpenSilently();
    if (!r.ok) {
      // 保持偏好：设置页显示「待连接 USB DAC」，用户插上后可直接开启
      LOGGER.i("[usb exclusive] startup restore skipped: ${r.error}");
      _updateUsbStatus();
      _updateDirectPcmStatus();
      return;
    }
    final ok = await _player.useExclusiveMode(true, usbFd: r.fd);
    _exclusiveMode.value = _player.exclusiveMode;
    _updateDirectPcmStatus();
    if (!ok) {
      await _usbBridge.release();
      _exclusiveMode.value = false;
      _pref.androidUsbExclusive = false;
      await AppPreference.instance.save();
    }
    _updateUsbStatus();
  }

  /// 当前 USB 独占 DSD 输出偏好。
  UsbDsdMode get usbDsdMode => _pref.androidUsbDsdMode;
  int get usbDsdTargetRate => _pref.androidUsbDsdTargetRate;
  int get usbDopMaxRate => _pref.androidUsbDopMaxRate;
  int get usbNativeDsdMaxRate => _pref.androidUsbNativeDsdMaxRate;
  int get usbDsdSilenceMs => _pref.androidUsbDsdSilenceMs;

  void _syncUsbDsdConfig() {
    _player.setUsbDsdConfig(
      mode: _pref.androidUsbDsdMode,
      targetRate: _pref.androidUsbDsdTargetRate,
      dopMaxRate: _pref.androidUsbDopMaxRate,
      nativeMaxRate: _pref.androidUsbNativeDsdMaxRate,
      silenceMs: _pref.androidUsbDsdSilenceMs,
    );
  }

  Future<void> setUsbDsdMode(UsbDsdMode mode) async {
    if (_pref.androidUsbDsdMode == mode) return;
    _pref.androidUsbDsdMode = mode;
    _syncUsbDsdConfig();
    notifyListeners();
    await AppPreference.instance.save();
  }

  Future<void> setUsbDsdTargetRate(int multiple) async {
    if (_pref.androidUsbDsdTargetRate == multiple) return;
    _pref.androidUsbDsdTargetRate = multiple;
    _syncUsbDsdConfig();
    notifyListeners();
    await AppPreference.instance.save();
  }

  Future<void> setUsbDopMaxRate(int multiple) async {
    if (_pref.androidUsbDopMaxRate == multiple) return;
    _pref.androidUsbDopMaxRate = multiple;
    _syncUsbDsdConfig();
    notifyListeners();
    await AppPreference.instance.save();
  }

  Future<void> setUsbNativeDsdMaxRate(int multiple) async {
    if (_pref.androidUsbNativeDsdMaxRate == multiple) return;
    _pref.androidUsbNativeDsdMaxRate = multiple;
    _syncUsbDsdConfig();
    notifyListeners();
    await AppPreference.instance.save();
  }

  Future<void> setUsbDsdSilenceMs(int ms) async {
    final clamped = ms.clamp(0, 2000);
    if (_pref.androidUsbDsdSilenceMs == clamped) return;
    _pref.androidUsbDsdSilenceMs = clamped;
    _syncUsbDsdConfig();
    notifyListeners();
    await AppPreference.instance.save();
  }

  /// Linux 首选 ALSA 硬件直通设备驱动名（空串 = 自动优先 USB DAC）。
  late final ValueNotifier<String> linuxAlsaDevice =
      ValueNotifier(_pref.linuxAlsaDevice);

  /// 枚举当前 Linux 系统上可用于 ALSA 硬件直通的输出设备。
  List<LinuxAudioDevice> listLinuxHardwareDevices() {
    if (!Platform.isLinux) return const [];
    return _player
        .listLinuxAudioDevices()
        .where((d) => d.isAlsaHardware)
        .toList();
  }

  /// 当前 Linux 输出设备遥测快照。
  LinuxOutputInfo get linuxOutputInfo => _player.linuxOutputInfo;

  /// 设置 Linux ALSA 独占首选硬件设备（若当前已开启独占则立即热切换）。
  Future<void> setLinuxAlsaDevice(String driver) async {
    final normalized = driver.trim();
    _pref.linuxAlsaDevice = normalized;
    linuxAlsaDevice.value = normalized;
    await _player.setLinuxPreferredAlsaDriver(normalized);
    _exclusiveMode.value = _player.exclusiveMode;
    notifyListeners();
    await AppPreference.instance.save();
  }

  /// 当前音频信号路径实时快照（音源 → BASS CORE → 播放流 → 采样率转换 → DSP → 输出）。
  SignalPathSnapshot get signalPathSnapshot {
    final np = nowPlaying;
    final usbStats = _player.usbTransportStats;
    final liveDpStatus = _player.directPcmStatus ?? directPcmStatus.value;
    final winOut = Platform.isWindows
        ? _player.windowsOutputInfo
        : const WindowsOutputInfo();
    final linuxOut = Platform.isLinux
        ? _player.linuxOutputInfo
        : const LinuxOutputInfo();
    final effectiveMixRate = Platform.isWindows && winOut.mixRate > 0
        ? winOut.mixRate
        : (Platform.isLinux && linuxOut.rate > 0
            ? linuxOut.rate
            : _player.sharedOutputMixRate);
    return buildSignalPathSnapshot(
      isAndroid: Platform.isAndroid,
      isLinux: Platform.isLinux,
      nowPlaying: np == null
          ? null
          : SignalPathTrackInfo(
              title: np.title,
              path: np.path,
              isRemote: np.isRemote,
              sampleRate: np.sampleRate,
              bitrate: np.bitrate,
            ),
      sourceFormat: _player.currentSourceFormat,
      streamLoaded: _player.isStreamLoaded,
      exclusiveMode: _player.exclusiveMode,
      androidOutput: _androidOutput.value,
      usbStatus: usbStatus.value,
      usbUsesDigitalVolume: _player.usbUsesDigitalVolume,
      usbExclusiveOpened: _player.usbExclusiveOpened,
      directPcmStatus: liveDpStatus,
      directPcmTrackFallback: _player.directPcmTrackFallback,
      sharedOutputRate: _player.sharedOutputRate,
      sharedMixRate: effectiveMixRate,
      sharedOutputDeviceName: _player.sharedOutputDeviceName,
      wasapiOutputRate: _player.wasapiOutputRate,
      wasapiOutputChannels: _player.wasapiOutputChannels,
      volumeBalanceEnabled: _pref.volumeBalance,
      volumeBalanceBypassed: volumeBalanceBypassedByExclusive,
      balanceGainDb: balanceGainDb.value,
      volumeDsp: _player.volumeDsp,
      duckGain: _player.duckGain,
      bassVersion: _player.bassVersionLabel,
      appVersion: AppSettings.version,
      usbBufferedMs: usbStats != null ? usbStats.bufferedMs.round() : 0,
      usbDsdMode: _pref.androidUsbDsdMode,
      windowsOutputRate: winOut.rate,
      windowsOutputChannels: winOut.channels,
      windowsWasapiFormat: winOut.wasapiFormat,
      windowsBufferMs: winOut.bufferMs,
      windowsDeviceName: winOut.deviceName,
      linuxOutputRate: linuxOut.rate,
      linuxOutputChannels: linuxOut.channels,
      linuxBufferMs: linuxOut.bufferMs,
      linuxDeviceName: linuxOut.deviceName,
      linuxDriver: linuxOut.driver,
      linuxAlsaExclusive: linuxOut.isAlsaExclusive,
      linuxSoundServer: linuxOut.soundServer,
    );
  }

  /// 根据播放器当前状态刷新 [usbStatus]。
  void _updateUsbStatus() {
    if (!Platform.isAndroid) return;
    _sharedOutputRate.value = _player.sharedOutputRate;
    if (!_player.exclusiveMode) {
      usbStatus.value = null;
      _usbSystemVolumeSynced = false;
      return;
    }
    final name = _usbBridge.name;
    final rate = _player.usbRate;
    if (rate > 0) {
      usbStatus.value = UsbExclusiveStatus(
        rate: rate,
        channels: _player.usbChannels,
        bitDepth: _player.usbBitDepth,
        dacName: name,
        hasHwVolume: _player.usbHwVolumeSupported,
        dsdWireMode: _player.usbDsdWireMode,
        dsdMultiple: _player.usbDsdMultiple,
      );
    } else {
      usbStatus.value = UsbExclusiveStatus(
        rate: 0,
        channels: 0,
        bitDepth: 0,
        dacName: name,
        hasHwVolume: false,
      );
    }
    _syncSystemVolumeFromApp();
  }

  /// 独占启动失败已回退共享时，释放设备并清除持久化偏好。
  void _handleStartResult({required bool wantedExclusive}) {
    if (!Platform.isAndroid) return;
    if (wantedExclusive && !_player.exclusiveMode) {
      _pref.androidUsbExclusive = false;
      AppPreference.instance.save();
      // 已回退共享输出：系统媒体音量重新生效，对齐到应用音量避免二次衰减
      _pushSystemVolume(_player.volumeDsp);
    }
    if (!_player.exclusiveMode && _usbBridge.isOpen) {
      _usbBridge.release();
    }
    _updateUsbStatus();
  }

  /// 系统媒体音量变化（音量键 / 系统面板 / 其它应用）→ 同步应用音量。
  ///
  /// 共享输出下系统媒体音量直接决定响度；独占数字音量下用它换算解码端增益。
  /// 两种模式都让应用音量跟随系统音量，保证音量键与滑块始终一致。
  /// 独占硬件音量模式的响度由 DAC Feature Unit 决定，系统音量不影响输出，故忽略。
  void _onSystemVolumeChanged(double fraction) {
    if (!Platform.isAndroid) return;
    if (_exclusiveMode.value && !_player.usbUsesDigitalVolume) return;
    if ((fraction - _player.volumeDsp).abs() < 0.005) return;
    _player.setVolumeDsp(fraction);
    _pref.volumeDsp = fraction;
    volumeDspNotifier.value = _player.volumeDsp;
    AppPreference.instance.save();
  }

  /// 把应用音量写回系统媒体音量（不弹系统音量条），保持音量键与滑块同步。
  void _pushSystemVolume(double fraction) {
    if (!Platform.isAndroid) return;
    SystemVolumeBridge.instance.setVolume(fraction);
  }

  /// 进入独占 + 数字音量时，把系统媒体音量对齐到当前应用音量，
  /// 让手机音量键从当前音量起步，而不是跳到系统上次的旧值。
  void _syncSystemVolumeFromApp() {
    if (!Platform.isAndroid) return;
    if (!(_exclusiveMode.value && _player.usbUsesDigitalVolume)) return;
    if (_usbSystemVolumeSynced) return;
    _usbSystemVolumeSynced = true;
    _pushSystemVolume(_player.volumeDsp);
  }

  Timer? _usbDirectRefreshTimer;

  /// USB 设备插拔后延迟刷新 Android AudioManager 输出设备信息，
  /// 确保运行中热插拔 USB DAC 时 Direct 模式能立即识别设备并更新采样率。
  void _scheduleRefreshSharedOutputInfo({int delayMs = 350}) {
    if (!Platform.isAndroid) return;
    _usbDirectRefreshTimer?.cancel();
    _usbDirectRefreshTimer = Timer(Duration(milliseconds: delayMs), () async {
      if (_closed) return;
      await _player.refreshSharedOutputInfo();
      if (_closed) return;
      if (!_exclusiveMode.value &&
          !_player.exclusiveMode &&
          _player.sharedDirectOutput) {
        _player.reapplySharedDirectOutput();
      }
      _updateDirectPcmStatus();
    });
  }

  void _onUsbEvent(UsbDeviceEvent event) {
    usbDevicesRevision.value++;
    if (!event.isDetached) {
      if (!_exclusiveMode.value && !_player.exclusiveMode) {
        _scheduleRefreshSharedOutputInfo(delayMs: 350);
      }
      return;
    }
    final wasExclusive = _exclusiveMode.value || _player.exclusiveMode;
    // 若当前处于独占模式但拔出的不是当前独占的设备（例如 USB Hub 上另接的麦克风），忽略之
    if (wasExclusive && !event.isActiveDevice) return;
    _player.onUsbDeviceDetached();
    _exclusiveMode.value = _player.exclusiveMode;
    _updateDirectPcmStatus();
    usbStatus.value = null;
    if (wasExclusive) {
      _pref.androidUsbExclusive = false;
      AppPreference.instance.save();
      _usbBridge.release();
      _applyVolumeBalance();
      // 已回退共享输出：系统媒体音量对齐到应用音量
      _pushSystemVolume(_player.volumeDsp);
      showTextOnSnackBar("USB DAC 已断开，已切换为共享输出播放");
    }
    _scheduleRefreshSharedOutputInfo(delayMs: 200);
  }

  late final _androidOutput = ValueNotifier(_player.androidOutput);
  ValueNotifier<AndroidAudioOutput> get androidOutput => _androidOutput;

  /// 非独占直通输出当前请求的输出采样率（0 = 设备原生采样率）。
  late final _sharedOutputRate = ValueNotifier(_player.sharedOutputRate);
  ValueNotifier<int> get sharedOutputRate => _sharedOutputRate;

  /// 预先读取系统输出设备信息（启动时在恢复播放前调用）。
  ///
  /// 若启动后处于共享输出（未恢复 USB 独占），系统媒体音量就是当前实际响度，
  /// 同步到应用音量滑块，保证滑块显示、音量键与真实响度一致。
  Future<void> prepareSharedDirectOutput() async {
    if (!Platform.isAndroid) return;
    await _player.refreshSharedOutputInfo();
    if (_player.exclusiveMode) return;
    await _adoptSystemVolume();
  }

  /// 共享输出下把系统媒体音量同步为应用音量：
  /// 系统媒体音量就是实际响度，让滑块显示与真实音量一致。
  Future<void> _adoptSystemVolume() async {
    final frac = await SystemVolumeBridge.instance.getVolume();
    if (frac == null) return;
    if (_player.exclusiveMode) return;
    if ((frac - _player.volumeDsp).abs() < 0.001) return;
    _player.setVolumeDsp(frac);
    _pref.volumeDsp = frac;
    volumeDspNotifier.value = _player.volumeDsp;
    AppPreference.instance.save();
  }

  /// 切换安卓音频输出后端（AAudio / OpenSL ES / AudioTrack）。
  /// 切换成功会保存到偏好设置；失败时播放器已自动回滚到原后端。
  Future<void> setAndroidOutput(AndroidAudioOutput mode) async {
    if (_androidOutput.value == mode) return;
    // USB 独占与共享输出后端互斥：先退出 USB 独占
    if (Platform.isAndroid && (_exclusiveMode.value || _player.exclusiveMode)) {
      await useExclusiveMode(false);
    }
    // 切换到 Direct 前重新读取一次系统输出设备信息，避免启动后新接入的 USB DAC 未被识别
    if (Platform.isAndroid && mode == AndroidAudioOutput.direct) {
      await _player.refreshSharedOutputInfo();
    }
    final ok = _player.setAndroidOutput(mode);
    _androidOutput.value = _player.androidOutput;
    _updateDirectPcmStatus();
    if (ok) {
      _pref.androidOutput = _player.androidOutput;
      await AppPreference.instance.save();
    }
  }

  Audio? _nowPlaying;

  /// 仅发布当前播放曲目路径变化，供列表项精确判断是否需要切换高亮，
  /// 避免切歌时整屏所有可见列表行全部重建。
  final ValueNotifier<String?> nowPlayingPath = ValueNotifier<String?>(null);

  Audio? get nowPlaying => _nowPlaying;
  set nowPlaying(Audio? value) {
    _nowPlaying = value;
    if (nowPlayingPath.value != value?.path) {
      nowPlayingPath.value = value?.path;
    }
  }

  int? _playlistIndex;
  int get playlistIndex => _playlistIndex ?? 0;

  final ValueNotifier<List<Audio>> playlist = ValueNotifier([]);
  List<Audio> _playlistBackup = [];

  late final _playMode = ValueNotifier(_pref.playMode);
  ValueNotifier<PlayMode> get playMode => _playMode;

  void setPlayMode(PlayMode playMode) {
    this.playMode.value = playMode;
    _pref.playMode = playMode;
    _player.setLoopCurrent(playMode == PlayMode.singleLoop);
    unawaited(AppPreference.instance.save());
  }

  /// 当前合并播放模式（用于安卓端统一展示列表循环 / 单曲循环 / 随机播放 / 顺序播放）。
  UnifiedPlayMode get unifiedPlayMode =>
      resolveUnifiedPlayMode(playMode.value, shuffle.value);

  /// 切换到指定的统一播放模式并同步持久化。
  void setUnifiedPlayMode(UnifiedPlayMode mode) {
    switch (mode) {
      case UnifiedPlayMode.loop:
        setPlayMode(PlayMode.loop);
        useShuffle(false);
        break;
      case UnifiedPlayMode.singleLoop:
        setPlayMode(PlayMode.singleLoop);
        useShuffle(false);
        break;
      case UnifiedPlayMode.shuffle:
        setPlayMode(PlayMode.loop);
        useShuffle(true);
        break;
      case UnifiedPlayMode.forward:
        setPlayMode(PlayMode.forward);
        useShuffle(false);
        break;
    }
  }

  /// 安卓端一键循环切换播放模式（列表循环 → 单曲循环 → 随机播放 → 顺序播放），返回切换后的模式。
  UnifiedPlayMode cycleUnifiedPlayMode() {
    final next = nextUnifiedPlayMode(unifiedPlayMode);
    setUnifiedPlayMode(next);
    return next;
  }

  late final _shuffle = ValueNotifier(false);
  ValueNotifier<bool> get shuffle => _shuffle;

  /// 音频总时长（秒）。
  ///
  /// 远程音源（Jellyfin）走 [BASS_StreamCreateURL]，BASS 的
  /// [BASS_ChannelGetLength] 只能得到「已下载字节」对应的长度，
  /// 无法反映歌曲真实时长（进度条会因此错乱、无法拖动）。
  /// 这里改用 Jellyfin 元数据里的真实时长（[Audio.duration]）。
  double get length {
    final np = nowPlaying;
    if (np != null && np.isRemote && np.duration > 0) {
      return np.duration.toDouble();
    }
    return _player.length;
  }

  double get position => _player.position;

  PlayerState get playerState => _player.playerState;

  /// 独立的音量通知器：底栏滑块、播放页滑块与系统音量键同步共用，
  /// 避免调音量时触发整个 PlaybackService 的 notifyListeners()（防止列表自动滚回）。
  late final ValueNotifier<double> volumeDspNotifier =
      ValueNotifier(_player.volumeDsp);

  double get volumeDsp => _player.volumeDsp;

  /// 设置音频焦点短暂 duck（USB 独占下收到导航/通知提示时压低输出音量）。
  void setAudioFocusDucking(bool ducked) {
    _player.setDucking(ducked);
  }

  /// 设置音量。
  ///
  /// - Windows：只改解码端软件音量（BASS_ATTRIB_VOLDSP），不影响系统音量；
  /// - Android 共享输出：写入系统媒体音量（STREAM_MUSIC）生效，解码端不再重复衰减，
  ///   与手机音量键双向同步；
  /// - 安卓 USB 独占：数字音量模式换算为解码端增益并同步系统媒体音量；
  ///   硬件音量模式映射到 DAC Feature Unit（位完美）。
  void setVolumeDsp(double volume, {bool save = false, bool pushSystem = true}) {
    final clamped = volume.isFinite ? volume.clamp(0.0, 1.0).toDouble() : 1.0;
    _player.setVolumeDsp(clamped);
    _pref.volumeDsp = _player.volumeDsp;
    volumeDspNotifier.value = _player.volumeDsp;
    if (save) {
      AppPreference.instance.save();
    }
    if (!Platform.isAndroid) return;
    if (_exclusiveMode.value && !_player.usbUsesDigitalVolume) {
      _player.setUsbHwVolume(_player.volumeDsp);
    } else if (pushSystem) {
      _pushSystemVolume(_player.volumeDsp);
    }
  }

  /// 安卓 USB 独占模式是否启用数字音量（解码端软件增益）。
  bool get usbDigitalVolumeEnabled => _pref.androidUsbDigitalVolume;

  /// USB 独占传输统计快照（未开启 / 未打开时为 null）。
  UsbTransportStats? get usbTransportStats => _player.usbTransportStats;

  /// 当前打开的 DAC 是否支持 Feature Unit 硬件音量。
  bool get usbHwVolumeSupported => _player.usbHwVolumeSupported;

  /// USB 独占当前是否实际使用数字（软件）音量（含 DAC 无硬件音量时的自动回退）。
  bool get usbUsesDigitalVolume => _player.usbUsesDigitalVolume;

  /// 切换 USB 独占音量方式：数字音量（兼容所有 DAC）或 DAC 硬件音量（位完美）。
  void setUsbDigitalVolumeEnabled(bool enabled) {
    if (_pref.androidUsbDigitalVolume == enabled) return;
    _pref.androidUsbDigitalVolume = enabled;
    _player.setUsbDigitalVolume(enabled);
    _usbSystemVolumeSynced = false;
    if (Platform.isAndroid && _exclusiveMode.value) {
      _applyVolumeBalance();
      if (_player.usbUsesDigitalVolume) {
        _syncSystemVolumeFromApp();
      } else {
        _player.setUsbHwVolume(_player.volumeDsp);
      }
      _updateUsbStatus();
    }
    notifyListeners();
  }

  Stream<double> get positionStream => _player.positionStream;

  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  /// 1. 更新 [_playlistIndex] 为 [audioIndex]
  /// 2. 更新 [nowPlaying] 为 playlist[_nowPlayingIndex]
  /// 3. _bassPlayer.setSource
  /// 4. 设置解码音量
  /// 4. 获取歌词 **将 [_nextLyricLine] 置为0**
  /// 5. 播放
  /// 6. 通知并更新主题色
  void _loadAndPlay(int audioIndex, List<Audio> playlist) {
    try {
      _playlistIndex = audioIndex;
      final audio = playlist[audioIndex];
      nowPlaying = audio;
      balanceAnalyzing.value = false;
      _setBalanceGain(null);

      // 先更新 now playing 与歌词，UI 立即响应，不等待音源加载。
      notifyListeners();
      playService.lyricService.updateLyric();
      ThemeProvider.instance.applyThemeFromAudio(audio);

      if (audio.isRemote) {
        // 网络流：在后台创建，避免阻塞 UI（切歌不卡顿）。
        _player.setSourceAsync(audio.playablePath, isUrl: true).then((_) {
          // 期间用户又切歌了，放弃本次播放。
          if (nowPlaying != audio) return;
          _afterSourceLoaded(audio);
        }).catchError((err) {
          LOGGER.e("[load and play async] $err");
          showTextOnSnackBar(err.toString());
        });
      } else {
        _player.setSource(audio.playablePath, isUrl: false);
        _afterSourceLoaded(audio);
      }
    } catch (err) {
      LOGGER.e("[load and play] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 音源加载完成后：设置音量、开始播放、更新 SMTC 显示。
  ///
  /// 传入 [resumePosition] 时用于恢复上一次播放：把播放位置定位到该进度；
  /// [resumePlay] 为 true 时按上次的播放状态自动继续播放，否则保持暂停
  /// 等待用户手动继续；为 null 时正常开始播放。
  void _afterSourceLoaded(
    Audio audio, {
    double? resumePosition,
    bool resumePlay = false,
  }) {
    try {
      setVolumeDsp(
        AppPreference.instance.playbackPref.volumeDsp,
        pushSystem: false,
      );
      _applyVolumeBalance();

      final restoring = resumePosition != null;
      if (restoring) {
        final total = length;
        var pos = resumePosition;
        // 进度超出时长或已接近结尾（例如上次在曲末关闭），从头开始
        if (total > 0 && (pos >= total || total - pos < 1.0)) {
          pos = 0.0;
        }
        if (pos > 0) {
          _player.seek(pos);
        }
        if (resumePlay) {
          final wantExclusive = _player.exclusiveMode;
          _player.start();
          _exclusiveMode.value = _player.exclusiveMode;
          _updateDirectPcmStatus();
          _handleStartResult(wantedExclusive: wantExclusive);
          _smtc.updateState(state: SMTCState.playing);
        } else {
          _smtc.updateState(state: SMTCState.paused);
        }
        _smtc.updateTimeProperties(progress: (pos * 1000).floor());
      } else {
        final wantExclusive = _player.exclusiveMode;
        _player.start();
        _exclusiveMode.value = _player.exclusiveMode;
        _updateDirectPcmStatus();
        _handleStartResult(wantedExclusive: wantExclusive);
        _smtc.updateState(state: SMTCState.playing);
      }
      if (Platform.isAndroid) {
        _updateUsbStatus();
        _updateDirectPcmStatus();
      }
      _sharedOutputRate.value = _player.sharedOutputRate;

      _smtc.updateDisplay(
        title: audio.title,
        artist: audio.artist,
        album: audio.album,
        duration: (length * 1000).floor(),
        // 远程音源没有本地文件路径，SMTC 封面读取交给本地路径逻辑，
        // 远程音源传空字符串（Rust 侧读取失败会优雅回退，不显示封面）。
        path: audio.isRemote ? "" : audio.path,
      );

      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService
            .sendPlayerStateMessage(playerState == PlayerState.playing);
        playService.desktopLyricService.sendNowPlayingMessage(audio);
      });
    } catch (err) {
      LOGGER.e("[after source loaded] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 恢复上一次关闭应用时正在播放的乐曲、进度与播放状态。
  ///
  /// 同时恢复当时的播放列表（顺序、当前曲目位置、随机播放状态），
  /// 这样重启后「上一曲 / 下一曲」以及播放列表视图都能正常工作。
  /// 乐曲按 [Audio.path] 在本地音乐库与 Jellyfin 歌曲缓存中查找；找不到时清除记录。
  ///
  /// 注意：启动恢复后保持**暂停**状态（仅恢复曲目与进度），不会自动播放，
  /// 避免打开应用就突然出声。
  void restoreLastPlayed() {
    final path = _pref.lastPlayedPath;
    if (path == null || path.isEmpty) return;

    // 建立 path -> Audio 索引，避免在长列表中反复线性查找
    final pathMap = <String, Audio>{};
    for (final item in AudioLibrary.instance.audioCollection) {
      pathMap.putIfAbsent(item.path, () => item);
    }
    for (final item in JellyfinSource.instance.songs) {
      pathMap.putIfAbsent(item.path, () => item);
    }

    final audio = pathMap[path];
    if (audio == null) {
      LOGGER.w("[restore last played] audio not found: $path");
      _clearLastPlayedRecord();
      return;
    }

    // 恢复保存的播放列表（跳过已不存在的乐曲）
    final restoredPlaylist = <Audio>[];
    final seen = <String>{};
    for (final p in _pref.lastPlayedPlaylistPaths) {
      final item = pathMap[p];
      if (item != null && seen.add(p)) restoredPlaylist.add(item);
    }

    // 旧版本偏好没有保存播放列表，或保存的列表里没有当前乐曲：
    // 回退为当前乐曲所属来源的完整列表，保证列表视图与切歌可用。
    if (!seen.contains(path)) {
      if (restoredPlaylist.isEmpty) {
        restoredPlaylist.addAll(
          audio.isRemote
              ? JellyfinSource.instance.songs
              : AudioLibrary.instance.audioCollection,
        );
      }
      if (!restoredPlaylist.any((a) => a.path == path)) {
        restoredPlaylist.insert(0, audio);
      }
    }

    var index = restoredPlaylist.indexWhere((a) => a.path == path);
    if (index < 0) {
      restoredPlaylist.insert(0, audio);
      index = 0;
    }

    final restoredBackup = <Audio>[];
    final backupSeen = <String>{};
    for (final p in _pref.lastPlayedPlaylistBackupPaths) {
      final item = pathMap[p];
      if (item != null && backupSeen.add(p)) restoredBackup.add(item);
    }
    if (restoredBackup.isEmpty) {
      restoredBackup.addAll(restoredPlaylist);
    }

    _restoreLastPlayedAudio(
      audio,
      _pref.lastPlayedPosition,
      restoredPlaylist,
      index,
      restoredBackup,
      _pref.lastPlayedShuffle,
    );
  }

  void _restoreLastPlayedAudio(
    Audio audio,
    double savedPosition,
    List<Audio> restoredPlaylist,
    int restoredIndex,
    List<Audio> restoredBackup,
    bool restoredShuffle,
  ) {
    _playlistIndex = restoredIndex;
    playlist.value = restoredPlaylist;
    _playlistBackup = restoredBackup;
    shuffle.value = restoredShuffle;
    nowPlaying = audio;
    balanceAnalyzing.value = false;
    _setBalanceGain(null);

    // 先更新 now playing 与歌词，UI 立即响应，不等待音源加载。
    notifyListeners();
    playService.lyricService.updateLyric();
    ThemeProvider.instance.applyThemeFromAudio(audio);

    try {
      if (audio.isRemote) {
        _player.setSourceAsync(audio.playablePath, isUrl: true).then((_) {
          if (nowPlaying != audio) return;
          _afterSourceLoaded(
            audio,
            resumePosition: savedPosition,
            // 启动时只恢复曲目与进度，保持暂停，不自动播放
            resumePlay: false,
          );
          playService.lyricService.findCurrLyricLine();
        }).catchError((err) {
          LOGGER.e("[restore last played async] $err");
        });
      } else {
        _player.setSource(audio.playablePath, isUrl: false);
        _afterSourceLoaded(
          audio,
          resumePosition: savedPosition,
          // 启动时只恢复曲目与进度，保持暂停，不自动播放
          resumePlay: false,
        );
        playService.lyricService.findCurrLyricLine();
      }
    } catch (err) {
      LOGGER.e("[restore last played] $err");
      // 音源无法加载（例如文件已被移动或删除）：清除该乐曲的记录，
      // 但保留播放列表与当前位置，用户仍可从列表中选择其它歌曲播放。
      nowPlaying = null;
      _pref.lastPlayedPath = null;
      _pref.lastPlayedPosition = 0.0;
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      notifyListeners();
    }
  }

  void _clearLastPlayedRecord() {
    _pref.lastPlayedPath = null;
    _pref.lastPlayedPosition = 0.0;
    _pref.lastPlayedPlaylistPaths = const [];
    _pref.lastPlayedPlaylistBackupPaths = const [];
    _pref.lastPlayedShuffle = false;
    _pref.lastPlayedPlaying = false;
  }

  /// 从当前播放队列（含随机备份队列）移除已隐藏或已删除的曲目；
  /// 若该曲目正在播放，则在更新后的队列中切换到下一首，队列为空时暂停。
  void removeAudioFromQueue(Audio audio) {
    final wasPlayingThis = nowPlaying?.path == audio.path;
    final wasPlaying = playerState == PlayerState.playing;
    final current = List<Audio>.from(playlist.value);
    final removedIdx = current.indexWhere((a) => a.path == audio.path);
    current.removeWhere((a) => a.path == audio.path);
    _playlistBackup.removeWhere((a) => a.path == audio.path);

    if (removedIdx < 0 && !wasPlayingThis) return;

    playlist.value = current;
    if (current.isEmpty) {
      _playlistIndex = 0;
      pause();
      nowPlaying = null;
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      notifyListeners();
      return;
    }

    if (wasPlayingThis) {
      final nextIdx =
          removedIdx >= 0 ? removedIdx % current.length : 0;
      _loadAndPlay(nextIdx, current);
      if (!wasPlaying) pause();
    } else if (removedIdx >= 0 && removedIdx < playlistIndex) {
      _playlistIndex = playlistIndex - 1;
      notifyListeners();
    } else {
      notifyListeners();
    }
  }

  /// 把当前播放的乐曲、进度、播放列表与播放状态记录到偏好设置中，
  /// 由 [AppPreference.save] 落盘。
  /// 必须在 [_player.free] 之前调用，否则无法再读取播放位置。
  void saveLastPlayed() {
    final np = nowPlaying;
    if (np == null) return;
    try {
      _pref.lastPlayedPath = np.path;
      _pref.lastPlayedPosition = position;
      _pref.lastPlayedPlaylistPaths =
          playlist.value.map((audio) => audio.path).toList();
      _pref.lastPlayedPlaylistBackupPaths =
          _playlistBackup.map((audio) => audio.path).toList();
      _pref.lastPlayedShuffle = shuffle.value;
      _pref.lastPlayedPlaying = playerState == PlayerState.playing;
      // 同步播放模式，保证退出时偏好文件里是最新值
      _pref.playMode = playMode.value;
    } catch (err) {
      LOGGER.e("[save last played] $err");
    }
  }

  /// 播放当前播放列表的第几项，只能用在播放列表界面
  void playIndexOfPlaylist(int audioIndex) {
    final list = playlist.value;
    if (list.isEmpty) return;
    final safeIdx = audioIndex.clamp(0, list.length - 1);
    _loadAndPlay(safeIdx, list);
  }

  /// 播放playlist[audioIndex]并设置播放列表为playlist
  void play(int audioIndex, List<Audio> playlist) {
    if (playlist.isEmpty) return;
    final built = buildQueueForPlay<Audio>(
      playlist,
      audioIndex,
      shuffle: shuffle.value,
    );
    _playlistBackup = built.backup;
    this.playlist.value = built.queue;
    _loadAndPlay(built.index, built.queue);
  }

  void shuffleAndPlay(List<Audio> audios) {
    if (audios.isEmpty) return;
    // 从列表点「随机播放」时若之前处于单曲循环，自动切回列表循环，
    // 否则播完第一首会一直原地单曲循环而不会随机切歌。
    if (playMode.value == PlayMode.singleLoop) {
      setPlayMode(PlayMode.loop);
    }
    final shuffled = List<Audio>.from(audios)..shuffle();
    _playlistBackup = List<Audio>.from(audios);
    playlist.value = shuffled;
    shuffle.value = true;
    _pref.lastPlayedShuffle = true;
    unawaited(AppPreference.instance.save());

    _loadAndPlay(0, shuffled);
  }

  /// 下一首播放
  void addToNext(Audio audio) {
    final current = List<Audio>.from(playlist.value);
    if (current.isEmpty || _playlistIndex == null) {
      final next = [audio];
      playlist.value = next;
      if (!shuffle.value) {
        _playlistBackup = List<Audio>.from(next);
      } else if (!_playlistBackup.any((a) => a.path == audio.path)) {
        _playlistBackup.add(audio);
      }
      return;
    }
    final insertAt = (_playlistIndex! + 1).clamp(0, current.length);
    current.insert(insertAt, audio);
    playlist.value = current;
    if (!shuffle.value) {
      // 顺序模式下保持备份与当前队列一致
      _playlistBackup = List<Audio>.from(current);
    } else if (!_playlistBackup.any((a) => a.path == audio.path)) {
      // 随机模式下绝不拿打乱后的队列覆盖原始备份，仅补充新加入的曲目
      _playlistBackup.add(audio);
    }
  }

  void useShuffle(bool flag) {
    if (flag == shuffle.value) return;

    // 开启随机播放时，若当前是单曲循环则切回列表循环，避免随机无效
    if (flag && playMode.value == PlayMode.singleLoop) {
      setPlayMode(PlayMode.loop);
    }

    if (playlist.value.isNotEmpty || _playlistBackup.isNotEmpty) {
      if (flag && _playlistBackup.isEmpty) {
        _playlistBackup = List<Audio>.from(playlist.value);
      }
      final toggled = toggleQueueShuffle<Audio>(
        currentQueue: playlist.value,
        backupQueue: _playlistBackup,
        currentItem: nowPlaying,
        keyOf: (a) => a.path,
        enableShuffle: flag,
      );
      playlist.value = toggled.queue;
      _playlistIndex = toggled.index;
    }

    shuffle.value = flag;
    _pref.lastPlayedShuffle = flag;
    unawaited(AppPreference.instance.save());
    notifyListeners();
  }

  void _nextAudio_forward() {
    if (_playlistIndex == null) return;
    final nextIdx = nextIndexOnAutoComplete(
      currentIndex: _playlistIndex!,
      length: playlist.value.length,
      playMode: PlayMode.forward,
    );
    if (nextIdx != null) {
      _loadAndPlay(nextIdx, playlist.value);
    }
  }

  void _nextAudio_loop() {
    if (_playlistIndex == null || playlist.value.isEmpty) return;
    final nextIdx = nextIndexOnAutoComplete(
      currentIndex: _playlistIndex!,
      length: playlist.value.length,
      playMode: PlayMode.loop,
    );
    if (nextIdx != null) {
      _loadAndPlay(nextIdx, playlist.value);
    }
  }

  void _nextAudio_singleLoop() {
    if (_playlistIndex == null || playlist.value.isEmpty) return;
    final safeIdx = _playlistIndex!.clamp(0, playlist.value.length - 1);
    _loadAndPlay(safeIdx, playlist.value);
  }

  DateTime _lastAutoNextAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _autoNextAudio() {
    // 去抖：防止重复的 completed 事件（例如异常残留的轮询定时器）
    // 导致「下一首刚响一下又切到再下一首」。
    final now = DateTime.now();
    if (now.difference(_lastAutoNextAt) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastAutoNextAt = now;

    switch (playMode.value) {
      case PlayMode.forward:
        _nextAudio_forward();
        break;
      case PlayMode.loop:
        _nextAudio_loop();
        break;
      case PlayMode.singleLoop:
        _nextAudio_singleLoop();
        break;
    }
  }

  /// 手动下一曲时默认循环播放列表
  void nextAudio() => _nextAudio_loop();

  /// 手动上一曲时默认循环播放列表
  void lastAudio() {
    if (_playlistIndex == null || playlist.value.isEmpty) return;

    int newIndex = _playlistIndex! - 1;
    if (newIndex < 0) {
      newIndex = playlist.value.length - 1;
    }

    _loadAndPlay(newIndex, playlist.value);
  }

  /// 暂停
  void pause() {
    try {
      _player.pause();
      _smtc.updateState(state: SMTCState.paused);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(false);
      });
    } catch (err) {
      LOGGER.e("[pause] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 恢复播放
  void start() {
    if (playerState == PlayerState.completed) {
      playAgain();
      return;
    }
    try {
      final wantExclusive = _player.exclusiveMode;
      _player.start();
      _exclusiveMode.value = _player.exclusiveMode;
      _updateDirectPcmStatus();
      _handleStartResult(wantedExclusive: wantExclusive);
      _smtc.updateState(state: SMTCState.playing);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(true);
      });
    } catch (err) {
      LOGGER.e("[start]: $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 再次播放。在顺序播放完最后一曲时再次按播放时使用。
  /// 与 [start] 的差别在于它会通知重绘组件
  void playAgain() => _nextAudio_singleLoop();

  /// 通知底层播放引擎应用进入或退出后台（安卓低功耗模式）。
  void setAppBackground(bool background) {
    _player.setAppBackground(background);
  }

  /// 通知底层播放引擎桌面端窗口失焦/获焦（失焦降频轮询以降低播放态 CPU 占用）。
  void setWindowFocused(bool focused) {
    _player.setWindowFocused(focused);
  }

  void seek(double position) {
    try {
      if (!position.isFinite) return;
      final total = length;
      var target = position;
      if (total.isFinite && total > 0) {
        target = target.clamp(0.0, total).toDouble();
      } else if (target < 0) {
        target = 0.0;
      }
      final ok = _player.seek(target);
      if (ok) {
        playService.lyricService.findCurrLyricLine();
      }
    } catch (err) {
      // 定位失败不能把异常抛给界面（会破坏 Slider 的内部状态）
      LOGGER.e("[seek] $err");
    }
  }

  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    saveLastPlayed();
    _loudness.saveSync();
    _playerStateStreamSub.cancel();
    _smtcEventStreamSub.cancel();
    _usbDirectRefreshTimer?.cancel();
    _usbDirectRefreshTimer = null;
    _usbEventSub?.cancel();
    _systemVolumeSub?.cancel();
    _player.free();
    if (Platform.isAndroid) {
      _usbBridge.release();
    }
    _smtc.close();
  }
}
