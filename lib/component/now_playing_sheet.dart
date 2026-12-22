import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// 安卓播放页 sheet 转场协调器（仅 Android 使用）。
///
/// 统一协调主界面与播放页之间的手势驱动转场：
/// - 主页播放栏上滑：手指拖动实时驱动播放页从底部滑入（progress 0→1），
///   松手后按进度 / 速度完成展开或回弹收起；轻点播放栏仍走正常推入动画。
/// - 播放页下滑：手指拖动实时驱动播放页下滑露出主界面（1→0），
///   松手后完成关闭或回弹；与系统预测性返回手势共用 route 的同一套返回动画 API。
///
/// 转场映射约定：手势交互（含释放后的收尾动画）期间按 route.animation.value
/// 线性映射位移，保证页面严格跟手、松手瞬间不跳变；只有普通的推入 / 弹出
/// 动画才施加缓动曲线。
class NowPlayingSheetController {
  NowPlayingSheetController._();

  static final NowPlayingSheetController instance =
      NowPlayingSheetController._();

  NowPlayingSheetRoute? _route;
  BuildContext? _pushContext;
  bool _pushRequested = false;

  /// 是否处于手势驱动阶段（上滑展开 / 展开释放动画 / 下滑关闭及释放动画）。
  /// 为 true 时转场按 controller.value 线性映射，保证跟手与释放连续。
  bool _interactive = false;
  bool get interactive => _interactive;

  double _progress = 0.0;
  double get progress => _progress;

  /// 播放栏上滑拖拽是否进行中。
  bool _draggingOpen = false;
  bool get draggingOpen => _draggingOpen;

  /// 已松手但路由尚未挂载时暂存的开合动作（true=完成展开，false=回弹收起）。
  bool? _pendingOpenEnd;

  /// 当前播放页路由是否已挂载。
  bool get hasRoute => _route != null;

  /// 当前播放页展开进度（无路由时返回 1.0，表示默认完全展开）。
  double get activeProgress => _route?.currentValue ?? 1.0;

  /// 主页播放栏开始上滑：此时先不推入路由，真正产生上滑位移后再推入，
  /// 避免用户只向下拖动播放栏时也创建一条路由。
  void beginOpenDrag(BuildContext context) {
    if (_route != null || _draggingOpen) return;
    _pushContext = context;
    _draggingOpen = true;
    _interactive = true;
    _progress = 0.0;
    _pendingOpenEnd = null;
    _pushRequested = false;
  }

  /// 上滑拖动进度变化（0 = 完全收起，1 = 完全展开）。
  void updateOpenDrag(double progress) {
    if (!_draggingOpen) return;
    final p = progress.isFinite ? progress.clamp(0.0, 1.0).toDouble() : 0.0;
    _progress = p;
    if (!_pushRequested && p > 0.001) {
      _pushRequested = true;
      final ctx = _pushContext;
      if (ctx == null || !ctx.mounted) {
        reset();
        return;
      }
      try {
        GoRouter.of(ctx).push(app_paths.NOW_PLAYING_PAGE);
      } catch (_) {
        reset();
        return;
      }
    }
    _route?.applyInteractiveProgress(p);
  }

  /// 松手上滑：按 [shouldOpen] 完成展开或回弹收起。
  void endOpenDrag({required bool shouldOpen}) {
    if (!_draggingOpen) return;
    _draggingOpen = false;
    if (!_pushRequested) {
      reset();
      return;
    }
    final route = _route;
    if (route == null) {
      // 路由还没挂载（极快松手）：等 attachRoute 时执行
      _pendingOpenEnd = shouldOpen;
      return;
    }
    _applyOpenEnd(route, shouldOpen);
  }

  void _applyOpenEnd(NowPlayingSheetRoute route, bool shouldOpen) {
    _pendingOpenEnd = null;
    _interactive = true;
    if (shouldOpen) {
      route.settleInteractiveOpen();
    } else {
      route.settleInteractiveClose();
    }
  }

  /// 播放页路由挂载（didPush）时由路由调用，让路由接管进行中的上滑手势。
  void attachRoute(NowPlayingSheetRoute route) {
    _route = route;
    if (_draggingOpen || _pushRequested || _pendingOpenEnd != null) {
      // 手势推入：停止默认前进动画并立即同步到当前拖动进度
      route.takeOverOpenDrag(_progress);
      if (_pendingOpenEnd != null) {
        // didPush 发生在 Navigator 构建流程内，收尾动画（弹入 / 回弹 pop）
        // 必须推迟到当前帧结束后再执行，避免在构建期间触发导航变更。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (identical(_route, route)) {
            final end = _pendingOpenEnd;
            if (end != null) _applyOpenEnd(route, end);
          }
        });
      }
    }
  }

  /// 路由销毁时由路由调用，复位所有状态。
  void detachRoute(NowPlayingSheetRoute route) {
    if (!identical(_route, route)) return;
    _route = null;
    reset();
  }

  /// 路由动画到达终态（展开完成 / 回弹完成）时由路由状态监听调用。
  void onRouteAnimationDone(NowPlayingSheetRoute route) {
    if (!identical(_route, route)) return;
    // 上滑拖拽过程中到达 1.0 不结束交互态（仍在手指控制中）
    if (_draggingOpen || _pendingOpenEnd != null) return;
    _interactive = false;
    _pushRequested = false;
    _pushContext = null;
    _progress = 1.0;
  }

  /// 播放页下滑手势开始：接管路由返回动画（与系统预测性返回共用同一套 API）。
  bool beginCloseDrag() {
    final route = _route;
    if (route == null || _draggingOpen) return false;
    if (!route.beginCloseGesture()) return false;
    _interactive = true;
    return true;
  }

  /// 下滑拖动进度更新（1 = 完全展开，0 = 完全收起）。
  void updateCloseDrag(double progress) {
    final route = _route;
    if (route == null) return;
    final p = progress.isFinite ? progress.clamp(0.0, 1.0).toDouble() : 1.0;
    _progress = p;
    route.updateCloseGesture(p);
  }

  /// 松手下滑：按 [shouldClose] 完成关闭或回弹。
  void endCloseDrag({required bool shouldClose}) {
    final route = _route;
    if (route == null) return;
    _interactive = true; // 释放动画期间保持线性映射，避免曲线跳变
    route.endCloseGesture(shouldClose: shouldClose);
  }

  /// 复位全部手势状态。
  void reset() {
    _draggingOpen = false;
    _interactive = false;
    _progress = 0.0;
    _pendingOpenEnd = null;
    _pushRequested = false;
    _pushContext = null;
  }
}

/// 安卓播放页路由页面：使用 [NowPlayingSheetRoute] 自定义可交互转场。
class NowPlayingSheetPage extends Page<void> {
  const NowPlayingSheetPage({super.key, required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => NowPlayingSheetRoute(this);
}

/// 安卓播放页 sheet 路由：整页自底部滑入覆盖主界面，支持手指拖动跟手、
/// 松手缓动收尾，以及系统预测性返回手势。
class NowPlayingSheetRoute extends PageRoute<void> {
  NowPlayingSheetRoute(this.page) : super(settings: page);

  final NowPlayingSheetPage page;
  bool _backGestureActive = false;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  double get currentValue => controller?.value ?? 0.0;

  @override
  TickerFuture didPush() {
    final future = super.didPush();
    controller?.addStatusListener(_handleAnimationStatus);
    NowPlayingSheetController.instance.attachRoute(this);
    return future;
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      NowPlayingSheetController.instance.onRouteAnimationDone(this);
    }
  }

  @override
  void dispose() {
    controller?.removeStatusListener(_handleAnimationStatus);
    NowPlayingSheetController.instance.detachRoute(this);
    super.dispose();
  }

  /// 接管由主页播放栏上滑推入的转场：停止默认前进动画并同步到当前拖动进度。
  void takeOverOpenDrag(double progress) {
    final c = controller;
    if (c == null) return;
    c.stop();
    c.value = progress.clamp(0.0, 1.0).toDouble();
  }

  /// 手势拖动中实时更新转场进度（0 = 完全收起，1 = 完全展开）。
  void applyInteractiveProgress(double progress) {
    final c = controller;
    if (c == null) return;
    if (c.isAnimating) c.stop();
    final target = progress.clamp(0.0, 1.0).toDouble();
    if ((c.value - target).abs() > 0.0001) {
      c.value = target;
    }
  }

  /// 松手后完成展开：按剩余距离做缓出动画，动画结束后恢复默认曲线映射。
  void settleInteractiveOpen() {
    final c = controller;
    if (c == null) return;
    final value = c.value.clamp(0.0, 1.0).toDouble();
    final remaining = 1.0 - value;
    if (remaining <= 0.001) {
      c.value = 1.0;
      NowPlayingSheetController.instance.onRouteAnimationDone(this);
      return;
    }
    final ms = (90 + 170 * remaining).round();
    c.animateTo(
      1.0,
      duration: Duration(milliseconds: ms),
      curve: Curves.easeOutCubic,
    );
  }

  /// 松手后回弹收起：若当前处于预测性返回手势则提交 pop；若由底栏上滑展开取消
  /// （未调用 handleStartBackGesture），则平滑收起后直接移除路由，避免
  /// navigator._userGesturesInProgress 断言失败/下溢。
  void settleInteractiveClose() {
    if (_backGestureActive) {
      _backGestureActive = false;
      handleCommitBackGesture();
      return;
    }
    final c = controller;
    if (c == null) {
      if (isActive) navigator?.removeRoute(this);
      return;
    }
    final value = c.value.clamp(0.0, 1.0).toDouble();
    if (value <= 0.001) {
      c.value = 0.0;
      if (isActive) navigator?.removeRoute(this);
      return;
    }
    final ms = (90 + 170 * value).round();
    c
        .animateTo(
          0.0,
          duration: Duration(milliseconds: ms),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (isActive) navigator?.removeRoute(this);
        });
  }

  /// 播放页下滑手势：开始接管返回动画（与系统预测性返回共用同一套 API）。
  bool beginCloseGesture() {
    if (!isCurrent) return false;
    final c = controller;
    if (c == null || c.value < 0.999) return false;
    _backGestureActive = true;
    handleStartBackGesture(progress: c.value);
    return true;
  }

  void updateCloseGesture(double progress) {
    if (!_backGestureActive) return;
    handleUpdateBackGestureProgress(
      progress: progress.clamp(0.0, 1.0).toDouble(),
    );
  }

  void endCloseGesture({required bool shouldClose}) {
    if (!_backGestureActive) return;
    _backGestureActive = false;
    if (shouldClose) {
      handleCommitBackGesture();
    } else {
      handleCancelBackGesture();
    }
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return page.child;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final height = MediaQuery.sizeOf(context).height;
    final sheet = AnimatedBuilder(
      animation: animation,
      child: RepaintBoundary(child: child),
      builder: (context, child) {
        final raw = animation.value.clamp(0.0, 1.0).toDouble();
        final interacting = NowPlayingSheetController.instance.interactive ||
            (navigator?.userGestureInProgress ?? false);
        final double visible;
        if (interacting) {
          // 手势拖动 / 释放收尾：线性映射，页面严格跟手、松手不跳变
          visible = raw;
        } else if (animation.status == AnimationStatus.reverse) {
          visible = Curves.easeInOutCubic.transform(raw);
        } else {
          visible = Curves.easeOutCubic.transform(raw);
        }
        final offsetY = (1.0 - visible) * height;
        if (offsetY <= 0.01) return child!;
        return Transform.translate(
          offset: Offset(0.0, offsetY),
          child: child,
        );
      },
    );
    // 接入系统预测性返回手势：边缘返回时进度实时驱动 route.animation
    return PredictiveBackTransition(child: sheet);
  }
}
