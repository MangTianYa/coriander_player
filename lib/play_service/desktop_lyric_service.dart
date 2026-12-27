import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import 'package:desktop_lyric/message.dart' as msg;

class DesktopLyricService extends ChangeNotifier {
  final PlayService playService;
  DesktopLyricService(this.playService);

  PlaybackService get _playbackService => playService.playbackService;

  Future<Process?> desktopLyric = Future.value(null);
  Process? _activeProcess;
  StreamSubscription? _desktopLyricSubscription;
  StreamSubscription? _desktopLyricErrSub;

  bool isLocked = false;

  /// 桌面歌词独立进程当前是否处于运行中。
  bool get isRunning => _activeProcess != null;

  Future<void> startDesktopLyric() async {
    // 桌面歌词仅 Windows 支持
    if (!Platform.isWindows) return;
    // 启动桌面歌词时恢复 50ms 进度轮询，保证逐字/逐行歌词流畅同步
    _playbackService.setAppBackground(false);
    // 先清理已有进程，避免重复启动泄漏孤儿进程
    if (_activeProcess != null) {
      killDesktopLyric();
    }
    final desktopLyricPath = path.join(
      path.dirname(Platform.resolvedExecutable),
      "desktop_lyric",
      'desktop_lyric.exe',
    );

    final nowPlaying = _playbackService.nowPlaying;
    final currScheme = ThemeProvider.instance.currScheme;
    final isDarkMode =
        ThemeProvider.instance.effectiveThemeMode == ThemeMode.dark;
    desktopLyric = Process.start(desktopLyricPath, [
      json.encode(msg.InitArgsMessage(
        _playbackService.playerState == PlayerState.playing,
        nowPlaying?.title ?? "无",
        nowPlaying?.artist ?? "无",
        nowPlaying?.album ?? "无",
        isDarkMode,
        currScheme.primary.value,
        currScheme.surfaceContainer.value,
        currScheme.onSurface.value,
      ).toJson())
    ]);

    final process = await desktopLyric;
    if (process == null) return;
    _activeProcess = process;

    _desktopLyricErrSub =
        process.stderr.transform(utf8.decoder).listen((event) {
      LOGGER.e("[desktop lyric] $event");
    });

    _desktopLyricSubscription = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (event) {
        if (event.trim().isEmpty) return;
        try {
          final Map messageMap = json.decode(event);
          final String messageType = messageMap["type"];
          final messageContent = messageMap["message"] as Map<String, dynamic>;
          if (messageType ==
              msg.getMessageTypeName<msg.ControlEventMessage>()) {
            final controlEvent =
                msg.ControlEventMessage.fromJson(messageContent);
            switch (controlEvent.event) {
              case msg.ControlEvent.pause:
                _playbackService.pause();
                break;
              case msg.ControlEvent.start:
                _playbackService.start();
                break;
              case msg.ControlEvent.previousAudio:
                _playbackService.lastAudio();
                break;
              case msg.ControlEvent.nextAudio:
                _playbackService.nextAudio();
                break;
              case msg.ControlEvent.lock:
                isLocked = true;
                notifyListeners();
                break;
              case msg.ControlEvent.close:
                killDesktopLyric();
                break;
            }
          }
        } catch (err) {
          LOGGER.e("[desktop lyric] $err");
        }
      },
    );

    // 监听子进程意外退出，避免后续向已关闭的 stdin 写入抛出管道异常
    process.exitCode.then((_) {
      if (_activeProcess != process) return;
      _activeProcess = null;
      desktopLyric = Future.value(null);
      _desktopLyricSubscription?.cancel();
      _desktopLyricSubscription = null;
      _desktopLyricErrSub?.cancel();
      _desktopLyricErrSub = null;
      isLocked = false;
      notifyListeners();
    });

    notifyListeners();
  }

  Future<bool> get canSendMessage => desktopLyric.then(
        (value) => value != null && _activeProcess == value,
      );

  void sendMessage(msg.Message message) {
    desktopLyric.then((value) {
      if (value == null || _activeProcess != value) return;
      try {
        value.stdin.write(message.buildMessageJson());
      } catch (err, trace) {
        LOGGER.w("[desktop lyric stdin] $err", stackTrace: trace);
      }
    }).catchError((err, trace) {
      LOGGER.e(err, stackTrace: trace);
    });
  }

  void killDesktopLyric() {
    final prev = _activeProcess;
    _activeProcess = null;
    desktopLyric.then((value) {
      (value ?? prev)?.kill();
      desktopLyric = Future.value(null);

      _desktopLyricSubscription?.cancel();
      _desktopLyricSubscription = null;
      _desktopLyricErrSub?.cancel();
      _desktopLyricErrSub = null;
      isLocked = false;

      notifyListeners();
    }).catchError((err, trace) {
      LOGGER.e(err, stackTrace: trace);
    });
  }

  void sendUnlockMessage() {
    sendMessage(const msg.UnlockMessage());
    isLocked = false;
    notifyListeners();
  }

  void sendThemeModeMessage(bool darkMode) {
    sendMessage(msg.ThemeModeChangedMessage(darkMode));
  }

  void sendThemeMessage(ColorScheme scheme) {
    sendMessage(msg.ThemeChangedMessage(
      scheme.primary.value,
      scheme.surfaceContainer.value,
      scheme.onSurface.value,
    ));
  }

  void sendPlayerStateMessage(bool isPlaying) {
    sendMessage(msg.PlayerStateChangedMessage(isPlaying));
  }

  void sendNowPlayingMessage(Audio nowPlaying) {
    sendMessage(msg.NowPlayingChangedMessage(
      nowPlaying.title,
      nowPlaying.artist,
      nowPlaying.album,
    ));
  }

  void sendLyricLineMessage(LyricLine line) {
    if (line is SyncLyricLine) {
      sendMessage(msg.LyricLineChangedMessage(
        line.content,
        line.length,
        line.translation,
      ));
    } else if (line is LrcLine) {
      final splitted = line.content.split("┃");
      final content = splitted.first;
      final translation = splitted.length > 1 ? splitted[1] : null;
      sendMessage(msg.LyricLineChangedMessage(
        content,
        line.length,
        translation,
      ));
    }
  }
}
