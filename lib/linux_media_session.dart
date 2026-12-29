import 'dart:async';
import 'dart:io';

import 'package:coriander_player/app_exit.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Linux 桌面媒体会话（MPRIS2）与 WirePlumber ReserveDevice1 D-Bus 桥接：
/// - 同步当前曲目元数据、封面、播放状态、进度与音量到
///   `org.mpris.MediaPlayer2.coriander_player`（支持 KDE/GNOME 媒体卡片、
///   锁屏控制、全局媒体快捷键及蓝牙 `mpris-proxy` 线控）；
/// - 接收来自桌面/蓝牙的播放、暂停、切歌、拖动、调音量与退出控制；
/// - 为 ALSA 独占模式提供 `ReserveDevice1` 抢占与归还封装。
class LinuxMediaSession {
  LinuxMediaSession._();

  static final LinuxMediaSession instance = LinuxMediaSession._();

  static const _channel = MethodChannel("coriander_player/platform");

  bool _inited = false;
  String? _lastPath;
  String? _lastStatus;
  double _lastVolume = -1;
  int _artworkRequestId = 0;
  DateTime _lastPositionSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastSentPositionMs = -1;
  StreamSubscription? _stateSub;
  StreamSubscription? _positionSub;

  /// 请求 WirePlumber 释放 ALSA 声卡（`org.freedesktop.ReserveDevice1.Audio{N}`）。
  static Future<bool> reserveAudioDevice(int cardIndex) async {
    if (!Platform.isLinux || cardIndex < 0) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        "reserveAudioDevice",
        {"cardIndex": cardIndex},
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// 归还 ALSA 声卡占用，让 PipeWire/WirePlumber 恢复接管。
  static Future<void> releaseAudioDevice() async {
    if (!Platform.isLinux) return;
    try {
      await _channel.invokeMethod<bool>("releaseAudioDevice");
    } catch (_) {}
  }

  /// 通过 GTK `g_application_quit` 干净退出 Linux 应用，避免隐藏窗口后 close 报错。
  static Future<void> quitApplication() async {
    if (!Platform.isLinux) return;
    await _channel.invokeMethod<void>("quitApplication");
  }

  void init() {
    if (!Platform.isLinux || _inited) return;
    _inited = true;
    _channel.setMethodCallHandler(_handleNativeCall);
    final ps = PlayService.instance.playbackService;
    ps.addListener(_onServiceChanged);
    ps.volumeDspNotifier.addListener(_onVolumeChanged);
    _stateSub = ps.playerStateStream.listen((_) {
      _pushState(force: true);
    });
    _positionSub = ps.positionStream.listen((_) {
      _pushState();
    });
    _onServiceChanged();
    _pushState(force: true);
  }

  void dispose() {
    if (!_inited) return;
    _stateSub?.cancel();
    _positionSub?.cancel();
    final ps = PlayService.instance.playbackService;
    ps.removeListener(_onServiceChanged);
    ps.volumeDspNotifier.removeListener(_onVolumeChanged);
    _channel.setMethodCallHandler(null);
    _inited = false;
  }

  void _onVolumeChanged() {
    _pushState(force: true);
  }

  void _onServiceChanged() {
    final ps = PlayService.instance.playbackService;
    final path = ps.nowPlaying?.path;
    if (path != _lastPath) {
      _lastPath = path;
      _pushMetadataAndArtwork();
      _pushState(force: true);
    }
  }

  Future<void> _pushMetadataAndArtwork() async {
    final requestId = ++_artworkRequestId;
    final ps = PlayService.instance.playbackService;
    final np = ps.nowPlaying;
    final title = np?.title ?? "";
    final artist = np?.artist ?? "";
    final album = np?.album ?? "";
    final durationMs =
        ps.length.isFinite && ps.length > 0 ? (ps.length * 1000).round() : 0;

    // 先立刻推送文字元数据，再异步落盘封面供 KDE/GNOME 媒体卡片加载 file:// URI
    try {
      await _channel.invokeMethod("updateMediaMetadata", {
        "title": title,
        "artist": artist,
        "album": album,
        "durationMs": durationMs,
        "artUrl": "",
      });
    } catch (_) {
      return;
    }

    if (np == null) return;
    try {
      final bytes = await np.getArtworkBytes(size: 512);
      if (requestId != _artworkRequestId || bytes == null || bytes.isEmpty) {
        return;
      }
      final dataDir = await getAppDataDir();
      final artFile = File(p.join(dataDir.path, "mpris_cover.img"));
      await artFile.writeAsBytes(bytes, flush: true);
      if (requestId != _artworkRequestId) return;
      final artUrl = Uri.file(artFile.path).toString();
      await _channel.invokeMethod("updateMediaMetadata", {
        "title": title,
        "artist": artist,
        "album": album,
        "durationMs": durationMs,
        "artUrl": artUrl,
      });
    } catch (_) {}
  }

  String _mprisStatusOf(PlayerState state, bool hasTrack) {
    if (!hasTrack) return "Stopped";
    switch (state) {
      case PlayerState.playing:
      case PlayerState.stalled:
        return "Playing";
      case PlayerState.paused:
      case PlayerState.pausedDevice:
        return "Paused";
      case PlayerState.stopped:
      case PlayerState.completed:
      case PlayerState.unknown:
        return "Stopped";
    }
  }

  Future<void> _pushState({bool force = false}) async {
    final ps = PlayService.instance.playbackService;
    final status = _mprisStatusOf(ps.playerState, ps.nowPlaying != null);
    final playing = status == "Playing";
    final posMs =
        ps.position.isFinite && ps.position >= 0 ? (ps.position * 1000).round() : 0;
    final durMs =
        ps.length.isFinite && ps.length > 0 ? (ps.length * 1000).round() : 0;
    final vol = ps.volumeDsp.clamp(0.0, 1.0).toDouble();

    final now = DateTime.now();
    final elapsedMs = now.difference(_lastPositionSentAt).inMilliseconds;
    final jumped = _lastSentPositionMs >= 0 &&
        ((posMs - (_lastSentPositionMs + (playing ? elapsedMs : 0))).abs() >
            1500);
    final volChanged = (_lastVolume - vol).abs() > 0.005;

    if (!force &&
        status == _lastStatus &&
        !volChanged &&
        !jumped &&
        elapsedMs < 30000) {
      return;
    }

    _lastStatus = status;
    _lastVolume = vol;
    _lastPositionSentAt = now;
    _lastSentPositionMs = posMs;

    try {
      await _channel.invokeMethod("updateMediaState", {
        "status": status,
        "positionMs": posMs,
        "durationMs": durMs,
        "volume": vol,
        "seeked": jumped,
      });
    } catch (_) {}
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
      case "stop":
        ps.pause();
        break;
      case "next":
        ps.nextAudio();
        break;
      case "prev":
        ps.lastAudio();
        break;
      case "seekTo":
        final position = (extra?["position"] as num?)?.toDouble();
        if (position != null && position >= 0) {
          ps.seek(position / 1000.0);
        }
        break;
      case "setVolume":
        final frac = (extra?["fraction"] as num?)?.toDouble();
        if (frac != null) {
          ps.setVolumeDsp(frac.clamp(0.0, 1.0).toDouble(), save: true);
        }
        break;
      case "quit":
        unawaited(exitApplication());
        return null;
    }
    scheduleMicrotask(() => _pushState(force: true));
    return null;
  }
}
