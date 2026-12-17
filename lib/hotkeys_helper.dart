import 'dart:io';

import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:go_router/go_router.dart';

class HotkeysHelper {
  static final Map<HotKey, void Function(HotKey)> _hotKeys = {
    HotKey(key: PhysicalKeyboardKey.space, scope: HotKeyScope.inapp): (_) {
      final playbackService = PlayService.instance.playbackService;
      final state = playbackService.playerState;
      if (state == PlayerState.playing) {
        playbackService.pause();
      } else if (state == PlayerState.completed) {
        playbackService.playAgain();
      } else {
        playbackService.start();
      }
    },
    HotKey(key: PhysicalKeyboardKey.escape, scope: HotKeyScope.inapp): (_) {
      final routerContext = ROUTER_KEY.currentContext;
      if (routerContext == null) return;

      // 先关闭弹窗，再返回上一级页面
      final navigator = Navigator.maybeOf(routerContext);
      if (navigator?.canPop() == true) {
        navigator?.pop();
      } else if (ROUTER_KEY.currentContext?.canPop() == true) {
        ROUTER_KEY.currentContext?.pop();
      }
    },
    HotKey(
      key: PhysicalKeyboardKey.arrowLeft,
      modifiers: [HotKeyModifier.control],
      scope: HotKeyScope.inapp,
    ): (_) {
      PlayService.instance.playbackService.lastAudio();
    },
    HotKey(
      key: PhysicalKeyboardKey.arrowRight,
      modifiers: [HotKeyModifier.control],
      scope: HotKeyScope.inapp,
    ): (_) {
      PlayService.instance.playbackService.nextAudio();
    },
  };

  static Future<void> registerHotKeys() async {
    // 全局快捷键仅在 Windows 桌面端注册
    if (!Platform.isWindows) return;
    for (var item in _hotKeys.entries) {
      await hotKeyManager.register(
        item.key,
        keyDownHandler: item.value,
      );
    }
  }

  static Future<void> unregisterAll() async {
    if (!Platform.isWindows) return;
    await hotKeyManager.unregisterAll();
  }

  /// 注册/注销操作共用的串行队列，避免快速切换焦点时异步调用乱序，
  /// 导致最终热键停留在错误的状态（已注销或重复注册）。
  static Future<void> _queue = Future.value();

  static Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.catchError((_) {});
    return next;
  }

  /// 恢复全局快捷键，与 [onFocusChanges] 共用串行队列。
  static Future<void> resumeHotKeys() => _enqueue(registerHotKeys);

  /// 仅用于测试：重置串行队列，避免上一个测试遗留的未完成 Future 影响下一个测试。
  @visibleForTesting
  static void resetQueueForTest() {
    _queue = Future.value();
  }

  static Future<void> onFocusChanges(focus) {
    if (focus) {
      return _enqueue(unregisterAll);
    } else {
      return _enqueue(registerHotKeys);
    }
  }
}
