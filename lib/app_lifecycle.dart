import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

/// 应用当前是否处于前台可见状态。
///
/// 退到后台、窗口最小化或锁屏熄屏时置为 `false`，用于立即暂停波浪进度条、
/// 播放指示器、间奏动画等基于 `Timer.periodic` 的不可见 UI 动画，降低后台耗电与 CPU。
final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);

/// 桌面端窗口当前是否拥有焦点（失焦时仍可能分屏可见，故仅降频而不彻底冻结 UI）。
final ValueNotifier<bool> appWindowFocused = ValueNotifier<bool>(true);

/// 应用生命周期与桌面窗口最小化监听：
/// - 退到后台、被系统回收或被从最近任务划掉之前保存当前播放状态；
/// - 安卓端与 Windows 最小化（未开桌面歌词）时通知播放引擎进入低功耗轮询并暂停不可见 UI 动画。
class AppLifecycleSaver with WidgetsBindingObserver, WindowListener {
  DateTime? _lastSaveAt;

  void _enterBackground({required bool saveState}) {
    appInForeground.value = false;
    if (!PlayService.isInitialized) return;
    if (Platform.isAndroid) {
      PlayService.instance.playbackService.setAppBackground(true);
    } else if (isDesktop &&
        !PlayService.instance.desktopLyricService.isRunning) {
      PlayService.instance.playbackService.setAppBackground(true);
    }
    if (saveState) {
      savePlaybackState();
    }
  }

  void _enterForeground() {
    final wasBg = !appInForeground.value;
    appInForeground.value = true;
    if (!PlayService.isInitialized) return;
    PlayService.instance.playbackService.setAppBackground(false);
    if (wasBg) {
      PlayService.instance.lyricService.findCurrLyricLine();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _enterBackground(saveState: true);
        break;
      case AppLifecycleState.resumed:
        _enterForeground();
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void onWindowMinimize() {
    appWindowFocused.value = false;
    _enterBackground(saveState: false);
  }

  @override
  void onWindowRestore() {
    appWindowFocused.value = true;
    _enterForeground();
    if (PlayService.isInitialized) {
      PlayService.instance.playbackService.setWindowFocused(true);
    }
  }

  @override
  void onWindowBlur() {
    appWindowFocused.value = false;
    if (PlayService.isInitialized &&
        isDesktop &&
        !PlayService.instance.desktopLyricService.isRunning) {
      PlayService.instance.playbackService.setWindowFocused(false);
    }
  }

  @override
  void onWindowFocus() {
    appWindowFocused.value = true;
    if (PlayService.isInitialized) {
      PlayService.instance.playbackService.setWindowFocused(true);
    }
    if (!appInForeground.value) {
      _enterForeground();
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
