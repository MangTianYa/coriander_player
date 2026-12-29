import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/linux_media_session.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:window_manager/window_manager.dart';

/// 全局退出标记：页面上可能存在多个关闭入口（标题栏、正在播放页、更新安装），
/// 用全局标记保证退出流程只执行一次（例如 Alt+F4 时多个监听器会同时收到关闭事件）。
bool _exitingApp = false;

/// 统一的退出流程：立即隐藏窗口，再保存上次播放的乐曲、进度、播放列表、
/// 歌单、设置等，最后释放播放器并正常关闭窗口。
Future<void> exitApplication() async {
  if (_exitingApp) return;
  _exitingApp = true;

  // 先隐藏窗口，避免等待保存与释放音频资源期间窗口滞留造成退出卡顿。
  // Linux 下避免先 hide 再 windowManager.close 触发 Flutter GTK 引擎
  // `FlutterEngineRemoveView: kInvalidArguments` / `g_object_weak_unref` 警告，
  // 改为在保存与释放资源后走原生 `g_application_quit`。
  if (isDesktop && !Platform.isLinux) {
    try {
      await windowManager.hide();
    } catch (err, trace) {
      LOGGER.e("[exit app] hide window failed: $err", stackTrace: trace);
    }
  }

  try {
    // 必须在释放播放器之前记录当前播放的乐曲、进度与播放列表
    PlayService.instance.playbackService.saveLastPlayed();
    await Future.wait([
      savePlaylists(),
      saveLyricSources(),
      AppSettings.instance.saveSettings(),
      AppPreference.instance.save(),
      HotkeysHelper.unregisterAll(),
    ]);
  } catch (err, trace) {
    LOGGER.e("[exit app] $err", stackTrace: trace);
  }

  if (!isDesktop) {
    // 安卓端没有窗口可关闭，保存与释放资源后直接返回
    PlayService.instance.close();
    return;
  }

  if (Platform.isLinux) {
    try {
      LinuxMediaSession.instance.dispose();
      PlayService.instance.close();
      await LinuxMediaSession.releaseAudioDevice();
      await windowManager.setPreventClose(false);
      await LinuxMediaSession.quitApplication();
      return;
    } catch (err, trace) {
      LOGGER.e("[exit app] linux quit failed: $err", stackTrace: trace);
    }
  }

  try {
    // 释放音频资源、关闭桌面歌词
    PlayService.instance.close();
    // 取消关闭拦截后走系统正常的关闭流程（WM_CLOSE -> DestroyWindow），
    // 避免直接 PostQuitMessage 导致引擎析构时退出卡顿或崩溃。
    await windowManager.setPreventClose(false);
    await windowManager.close();
  } catch (err, trace) {
    LOGGER.e("[exit app] close window failed: $err", stackTrace: trace);
    try {
      await windowManager.destroy();
    } catch (err, trace) {
      LOGGER.e("[exit app] destroy window failed: $err", stackTrace: trace);
    }
  }
}
