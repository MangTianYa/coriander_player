import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

/// 桌面端应用内快捷键管理（纯 Flutter [HardwareKeyboard] 实现）。
///
/// 跨 Windows、Linux X11 与 Linux Wayland 统一工作，无需依赖系统级热键插件
/// （如 Linux X11 专用的 `libkeybinder-3.0`）。
class HotkeysHelper {
  static bool _registered = false;

  /// 当前快捷键是否处于激活状态（供组件测试校验焦点暂停/恢复逻辑）。
  @visibleForTesting
  static bool get isRegistered => _registered;

  static bool _handleKeyEvent(KeyEvent event) {
    if (!_registered || event is! KeyDownEvent) return false;
    final key = event.physicalKey;
    final ctrl = HardwareKeyboard.instance.isControlPressed;
    final alt = HardwareKeyboard.instance.isAltPressed;
    final meta = HardwareKeyboard.instance.isMetaPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    if (key == PhysicalKeyboardKey.space && !ctrl && !alt && !meta && !shift) {
      final playbackService = PlayService.instance.playbackService;
      final state = playbackService.playerState;
      if (state == PlayerState.playing) {
        playbackService.pause();
      } else if (state == PlayerState.completed) {
        playbackService.playAgain();
      } else {
        playbackService.start();
      }
      return true;
    }

    if (key == PhysicalKeyboardKey.escape && !ctrl && !alt && !meta && !shift) {
      final routerContext = ROUTER_KEY.currentContext;
      if (routerContext == null) return false;

      // 先关闭弹窗，再返回上一级页面
      final navigator = Navigator.maybeOf(routerContext);
      if (navigator?.canPop() == true) {
        navigator?.pop();
        return true;
      } else if (ROUTER_KEY.currentContext?.canPop() == true) {
        ROUTER_KEY.currentContext?.pop();
        return true;
      }
      return false;
    }

    if (key == PhysicalKeyboardKey.arrowLeft && ctrl && !alt && !meta && !shift) {
      PlayService.instance.playbackService.lastAudio();
      return true;
    }

    if (key == PhysicalKeyboardKey.arrowRight && ctrl && !alt && !meta && !shift) {
      PlayService.instance.playbackService.nextAudio();
      return true;
    }

    return false;
  }

  static Future<void> registerHotKeys() async {
    // 应用内快捷键在 Windows / Linux 桌面端注册
    if (!isDesktop) return;
    if (_registered) return;
    _registered = true;
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
  }

  static Future<void> unregisterAll() async {
    if (!isDesktop) return;
    if (!_registered) return;
    _registered = false;
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
  }

  /// 注册/注销操作共用的串行队列，避免快速切换焦点时异步调用乱序，
  /// 导致最终热键停留在错误的状态（已注销或重复注册）。
  static Future<void> _queue = Future.value();

  static Future<void> _enqueue(Future<void> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.catchError((_) {});
    return next;
  }

  /// 恢复应用内快捷键，与 [onFocusChanges] 共用串行队列。
  static Future<void> resumeHotKeys() => _enqueue(registerHotKeys);

  /// 仅用于测试：重置串行队列，避免上一个测试遗留的未完成 Future 影响下一个测试。
  @visibleForTesting
  static void resetQueueForTest() {
    _queue = Future.value();
  }

  static Future<void> onFocusChanges(bool focus) {
    if (focus) {
      return _enqueue(unregisterAll);
    } else {
      return _enqueue(registerHotKeys);
    }
  }
}
