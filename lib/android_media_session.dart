import 'dart:async';
import 'dart:io';

import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 安卓媒体会话 / 前台服务桥接：
/// - 把当前曲目元数据、播放状态与进度同步给原生 MediaSession 与通知栏；
/// - 接收原生媒体控制（通知栏、锁屏、蓝牙耳机等）的播放 / 暂停 / 切歌 / 拖动。
class AndroidMediaSession with WidgetsBindingObserver {
  AndroidMediaSession._();

  static final AndroidMediaSession instance = AndroidMediaSession._();

  static const _channel = MethodChannel("coriander_player/platform");

  bool _inited = false;
  String? _lastPath;
  bool? _lastPlaying;
  int _artworkRequestId = 0;
  DateTime _lastPositionSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastSentPositionMs = -1;
  StreamSubscription? _stateSub;
  StreamSubscription? _positionSub;

  void init() {
    if (!Platform.isAndroid || _inited) return;
    _inited = true;
    WidgetsBinding.instance.addObserver(this);
    _channel.setMethodCallHandler(_handleNativeCall);
    final ps = PlayService.instance.playbackService;
    ps.addListener(_onServiceChanged);
    ps.exclusiveMode.addListener(_syncRemoteVolumeMode);
    ps.usbStatus.addListener(_syncRemoteVolumeMode);
    ps.volumeDspNotifier.addListener(_syncRemoteVolumeMode);
    _stateSub = ps.playerStateStream.listen((_) {
      _pushState(force: true);
    });
    _positionSub = ps.positionStream.listen((_) {
      _pushState();
    });
    _onServiceChanged();
    _syncRemoteVolumeMode();
    _pushState(force: true);
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stateSub?.cancel();
    _positionSub?.cancel();
    final ps = PlayService.instance.playbackService;
    ps.removeListener(_onServiceChanged);
    ps.exclusiveMode.removeListener(_syncRemoteVolumeMode);
    ps.usbStatus.removeListener(_syncRemoteVolumeMode);
    ps.volumeDspNotifier.removeListener(_syncRemoteVolumeMode);
    _channel.setMethodCallHandler(null);
    _inited = false;
  }

  void _syncRemoteVolumeMode() {
    final ps = PlayService.instance.playbackService;
    final remote = ps.exclusiveMode.value && !ps.usbUsesDigitalVolume;
    _channel.invokeMethod("setRemoteVolumeMode", {
      "remote": remote,
      "fraction": ps.volumeDsp,
    }).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 回到前台时重新同步一次，防止原生侧通知 / 会话与播放状态不同步
      _lastPath = null;
      _onServiceChanged();
      _pushState(force: true);
    }
  }

  void _onServiceChanged() {
    final ps = PlayService.instance.playbackService;
    final path = ps.nowPlaying?.path;
    if (path != _lastPath) {
      _lastPath = path;
      _pushMetadata();
      _pushArtwork();
      _pushState(force: true);
    }
  }

  /// 把当前曲目的封面同步给原生侧（系统媒体卡片 / 锁屏 / 通知栏大图）。
  Future<void> _pushArtwork() async {
    final requestId = ++_artworkRequestId;
    final np = PlayService.instance.playbackService.nowPlaying;
    try {
      // 先清空旧封面，避免切歌后短暂显示上一首的图片
      await _channel.invokeMethod("updateMediaArtwork", {"bytes": null});
      if (np == null) return;
      final bytes = await np.getArtworkBytes(size: 512);
      if (requestId != _artworkRequestId) return;
      await _channel.invokeMethod("updateMediaArtwork", {"bytes": bytes});
    } catch (_) {
      // 原生侧不可用时忽略
    }
  }

  Future<void> _pushMetadata() async {
    final ps = PlayService.instance.playbackService;
    final np = ps.nowPlaying;
    try {
      await _channel.invokeMethod("updateMediaMetadata", {
        "title": np?.title ?? "",
        "artist": np?.artist ?? "",
        "album": np?.album ?? "",
        "durationMs": (ps.length * 1000).round(),
      });
    } catch (_) {
      // 原生侧不可用时忽略
    }
  }

  /// 播放状态变化、切歌、手动拖动（进度跳变 > 1.5s）或回到前台时立即同步；
  /// 正常连续播放期间依赖 Android MediaSession 原生 `speed = 1.0` 时间轴插值，
  /// 仅每 30 秒做一次低频防漂移校准，避免每秒跨进程 Binder IPC 唤醒系统服务耗电。
  Future<void> _pushState({bool force = false}) async {
    final ps = PlayService.instance.playbackService;
    final playing = ps.playerState == PlayerState.playing;
    final posMs = (ps.position * 1000).round();
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastPositionSentAt).inMilliseconds;
    final jumped = _lastSentPositionMs >= 0 &&
        ((posMs - (_lastSentPositionMs + (playing ? elapsedMs : 0))).abs() >
            1500);
    if (!force &&
        playing == _lastPlaying &&
        !jumped &&
        elapsedMs < 30000) {
      return;
    }
    _lastPlaying = playing;
    _lastPositionSentAt = now;
    _lastSentPositionMs = posMs;
    try {
      await _channel.invokeMethod("updateMediaState", {
        "playing": playing,
        "positionMs": posMs,
        "durationMs": (ps.length * 1000).round(),
      });
    } catch (_) {
      // 原生侧不可用时忽略
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method != "mediaAction") return null;
    final ps = PlayService.instance.playbackService;
    final args = call.arguments;
    String action;
    Map<Object?, Object?>? extra;
    if (args is String) {
      action = args;
    } else if (args is Map) {
      extra = args;
      action = (args["action"] as String?) ?? "";
    } else {
      return null;
    }

    switch (action) {
      case "play":
        if (ps.playerState == PlayerState.completed) {
          ps.playAgain();
        } else {
          ps.start();
        }
        break;
      case "pause":
        ps.pause();
        break;
      case "toggle":
        if (ps.playerState == PlayerState.playing) {
          ps.pause();
        } else if (ps.playerState == PlayerState.completed) {
          ps.playAgain();
        } else {
          ps.start();
        }
        break;
      case "next":
        ps.nextAudio();
        break;
      case "prev":
        ps.lastAudio();
        break;
      case "stop":
        ps.pause();
        break;
      case "seekTo":
        final position = (extra?["position"] as num?)?.toDouble();
        if (position != null && position >= 0) {
          ps.seek(position / 1000.0);
        }
        break;
      case "duck":
        ps.setAudioFocusDucking(true);
        break;
      case "unduck":
        ps.setAudioFocusDucking(false);
        break;
      case "setVolume":
        final frac = (extra?["fraction"] as num?)?.toDouble();
        if (frac != null) {
          ps.setVolumeDsp(frac, save: true, pushSystem: false);
        }
        break;
    }
    // 操作后同步状态，保证通知栏图标及时更新
    scheduleMicrotask(() => _pushState(force: true));
    return null;
  }
}
