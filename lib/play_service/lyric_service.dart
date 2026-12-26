import 'dart:async';
import 'dart:math';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/jellyfin/jellyfin_source.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/music_matcher.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/foundation.dart';

/// 只通知 lyric 变更
class LyricService extends ChangeNotifier {
  final PlayService playService;

  late StreamSubscription _positionStreamSubscription;
  double _lastPosition = 0.0;

  LyricService(this.playService) {
    _positionStreamSubscription =
        playService.playbackService.positionStream.listen((pos) {
      // 直接使用已缓存的歌词对象，避免每 50ms 创建一次 Future.then 链
      final value = _currLyric;
      if (value == null) {
        _lastPosition = pos;
        return;
      }

      // 单曲循环（BASS_SAMPLE_LOOP）在曲末无缝回绕到 00:00 时不会触发
      // completed / updateLyric；检测到进度明显回跳时立即重新定位歌词行。
      if (pos + 1.0 < _lastPosition) {
        _lastPosition = pos;
        _locateCurrLyricLine(value);
        return;
      }
      _lastPosition = pos;

      if (_nextLyricLine >= value.lines.length) return;

      if ((pos * 1000) > value.lines[_nextLyricLine].start.inMilliseconds) {
        _nextLyricLine += 1;

        final currLineIndex = _nextLyricLine - 1;
        _lyricLineStreamController.add(currLineIndex);

        playService.desktopLyricService.canSendMessage.then((canSend) {
          if (!canSend) return;

          final currLine = value.lines[currLineIndex];
          playService.desktopLyricService.sendLyricLineMessage(currLine);
        });
      }
    });
  }

  /// 当前已加载完成的歌词（避免高频回调中重复 Future.then）
  Lyric? _currLyric;

  Audio? _getNowPlaying() => playService.playbackService.nowPlaying;

  /// 供 widget 使用
  Future<Lyric?> currLyricFuture = Future.value(null);

  /// 下一行歌词
  int _nextLyricLine = 0;

  late final StreamController<int> _lyricLineStreamController =
      StreamController.broadcast(onListen: () {
    final lyric = _currLyric;
    if (lyric == null || lyric.lines.isEmpty) return;
    final currentIdx = max(_nextLyricLine - 1, 0).clamp(0, lyric.lines.length - 1);
    _lyricLineStreamController.add(currentIdx);
  });

  Stream<int> get lyricLineStream => _lyricLineStreamController.stream;

  /// 重新计算歌词进行到第几行
  void findCurrLyricLine() {
    currLyricFuture.then((value) {
      if (value == null) return;
      _locateCurrLyricLine(value);
    });
  }

  void _locateCurrLyricLine(Lyric value) {
    final next = value.lines.indexWhere(
      (element) =>
          element.start.inMilliseconds / 1000 >
          playService.playbackService.position,
    );
    _nextLyricLine = next == -1 ? value.lines.length : next;
    _lyricLineStreamController.add(max(_nextLyricLine - 1, 0));
  }

  /// 歌词切换代数：旧歌词 Future 晚于新歌词完成时丢弃，避免覆盖当前歌词。
  int _lyricGeneration = 0;

  void _assignLyricFuture(
    Future<Lyric?> future, {
    bool resetLine = false,
    bool locateLine = false,
  }) {
    currLyricFuture.ignore();
    final gen = ++_lyricGeneration;
    _currLyric = null;
    currLyricFuture = future;
    future.then((value) {
      if (gen != _lyricGeneration) return;
      _currLyric = value;
      if (resetLine) {
        _nextLyricLine = 0;
        _lastPosition = 0.0;
      }
      if (value != null && value.lines.isNotEmpty) {
        if (locateLine || playService.playbackService.position > 0.2) {
          _locateCurrLyricLine(value);
        }
      }
    });
  }

  Future<Lyric?> _getLyricDefault(bool localFirst) async {
    final nowPlaying = _getNowPlaying();
    if (nowPlaying == null) return Future.value(null);

    // Jellyfin 音源：优先使用服务器自带歌词，取不到再回退在线匹配。
    if (nowPlaying.source == AudioSourceType.jellyfin) {
      return (await JellyfinSource.instance.getLyric(nowPlaying)) ??
          (await getMostMatchedLyric(nowPlaying));
    }

    if (localFirst) {
      return (await Lrc.fromAudioPath(nowPlaying)) ??
          (await getMostMatchedLyric(nowPlaying));
    }
    return (await getMostMatchedLyric(nowPlaying)) ??
        (await Lrc.fromAudioPath(nowPlaying));
  }

  /// 根据默认歌词来源获取歌词：
  /// 1. 如果没有指定来源，按照现在的方式寻找歌词（本地优先或在线优先）
  /// 2. 如果指定来源，按照指定的来源获取
  void updateLyric() {
    final nowPlaying = _getNowPlaying();
    if (nowPlaying == null) return;

    final lyricSource = LYRIC_SOURCES[nowPlaying.path];
    if (lyricSource == null) {
      _assignLyricFuture(
        _getLyricDefault(AppSettings.instance.localLyricFirst),
        resetLine: true,
      );
    } else {
      if (lyricSource.source == LyricSourceType.local) {
        _assignLyricFuture(Lrc.fromAudioPath(nowPlaying), resetLine: true);
      } else {
        _assignLyricFuture(
          getOnlineLyric(
            qqSongId: lyricSource.qqSongId,
            kugouSongHash: lyricSource.kugouSongHash,
            neteaseSongId: lyricSource.neteaseSongId,
          ),
          resetLine: true,
        );
      }
    }

    notifyListeners();
  }

  void useLocalLyric() {
    final nowPlaying = _getNowPlaying();
    if (nowPlaying == null) return;

    _assignLyricFuture(Lrc.fromAudioPath(nowPlaying), locateLine: true);

    notifyListeners();
  }

  void useOnlineLyric() {
    final nowPlaying = _getNowPlaying();
    if (nowPlaying == null) return;

    _assignLyricFuture(getMostMatchedLyric(nowPlaying), locateLine: true);

    notifyListeners();
  }

  void useSpecificLyric(Lyric lyric) {
    _assignLyricFuture(Future.value(lyric), locateLine: true);

    notifyListeners();
  }

  @override
  void dispose() {
    _lyricLineStreamController.close();
    _positionStreamSubscription.cancel();
    super.dispose();
  }
}
