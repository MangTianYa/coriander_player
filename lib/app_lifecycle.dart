import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/widgets.dart';

/// 应用当前是否处于前台可见状态。
///
/// 退到后台或锁屏熄屏时置为 `false`，用于立即暂停波浪进度条、播放指示器、
/// 间奏动画等基于 `Timer.periodic` 的 UI 动画，避免后台/锁屏持续唤醒 UI 线程耗电。
final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);

/// 应用生命周期监听：在退到后台、被系统回收或被从最近任务划掉之前，
/// 保存当前播放的乐曲、进度、播放列表与播放/暂停状态；
/// 同时在安卓端通知播放引擎进入/退出后台低功耗模式。
///
/// 安卓端直接划掉应用不会走 [exitApplication]，因此需要在这里落盘，
/// 下次启动时由 `restoreLastPlayed` 恢复。
class AppLifecycleSaver with WidgetsBindingObserver {
  DateTime? _lastSaveAt;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        appInForeground.value = false;
        if (Platform.isAndroid) {
          PlayService.instance.playbackService.setAppBackground(true);
        }
        savePlaybackState();
        break;
      case AppLifecycleState.resumed:
        appInForeground.value = true;
        if (Platform.isAndroid) {
          PlayService.instance.playbackService.setAppBackground(false);
          PlayService.instance.lyricService.findCurrLyricLine();
        }
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  /// 保存播放状态与偏好设置（短时间内的重复事件做去抖处理）。
  Future<void> savePlaybackState() async {
    final now = DateTime.now();
    if (_lastSaveAt != null &&
        now.difference(_lastSaveAt!) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastSaveAt = now;
    try {
      PlayService.instance.playbackService.saveLastPlayed();
      await Future.wait([
        AppPreference.instance.save(),
        savePlaylists(),
        saveLyricSources(),
      ]);
    } catch (err, trace) {
      LOGGER.e("[lifecycle save] $err", stackTrace: trace);
    }
  }
}
