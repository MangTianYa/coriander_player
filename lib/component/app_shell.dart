// ignore_for_file: camel_case_types

import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/mini_now_playing.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 主界面 Scaffold 的 key：返回键处理需要判断侧边抽屉是否处于打开状态。
final _shellScaffoldKey = GlobalKey<ScaffoldState>();

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final content = ResponsiveBuilder(
      builder: (context, screenType) {
        switch (screenType) {
          case ScreenType.small:
            return _AppShell_Small(page: page);
          case ScreenType.medium:
          case ScreenType.large:
            return _AppShell_Large(page: page);
        }
      },
    );
    if (!Platform.isAndroid) return content;
    // 安卓端在主界面（无页面可返回时）按返回键不结束 Activity，而是把任务切到后台，
    // 保持音乐后台播放与通知栏控制；否则 Activity 被销毁会清掉媒体会话导致失控。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // 抽屉打开时按返回键先关闭抽屉，而不是直接退到后台
        final scaffold = _shellScaffoldKey.currentState;
        if (scaffold != null && scaffold.isDrawerOpen) {
          scaffold.closeDrawer();
          return;
        }
        _platformChannel.invokeMethod("moveTaskToBack");
      },
      // ShellRoute 内嵌的 Navigator 会单独派发 NavigationNotification；停留在
      // 主界面时它总是携带 canHandlePop=false，冒泡到 WidgetsApp 后会禁用
      // FlutterFragment 的返回键回调，导致系统返回键直接 finish Activity、
      // 绕过上面的 PopScope 并销毁重建引擎。拦截内嵌 Navigator 的通知，
      // 只让外层 ShellRoute 路由（带 PopScope）的通知决定是否需要框架处理返回键。
      child: NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: content,
      ),
    );
  }
}

class _AppShell_Small extends StatefulWidget {
  const _AppShell_Small({required this.page});

  final Widget page;

  @override
  State<_AppShell_Small> createState() => _AppShell_SmallState();
}

class _AppShell_SmallState extends State<_AppShell_Small> {
  /// 主页面水平滑动累计距离（向右为正，用于从屏幕任意位置右滑打开侧边栏）。
  double _drawerSwipeDx = 0.0;

  /// 本次拖动是否被忽略（起手位置在系统返回手势边缘区域内，或系统预测性
  /// 返回手势正在处理中）。
  bool _drawerSwipeIgnored = false;

  void _onHorizontalDragStart(DragStartDetails details) {
    _drawerSwipeDx = 0.0;
    // 安卓手势导航下屏幕左右边缘属于系统返回手势区域：从这里起手的滑动
    // 交给系统返回手势处理，不触发侧边栏，避免侧栏滑入动画与页面返回动画
    // 同时播放。系统返回手势区域大小优先取 MediaQuery.systemGestureInsets，
    // 并保留至少 24dp + 16dp 的余量兼容未上报该值或边缘灵敏度调高的设备。
    final width = MediaQuery.sizeOf(context).width;
    final insets = MediaQuery.systemGestureInsetsOf(context);
    const edgeMargin = 16.0;
    final leftEdge = math.max(insets.left, 24.0) + edgeMargin;
    final rightEdge = math.max(insets.right, 24.0) + edgeMargin;
    final x = details.globalPosition.dx;
    _drawerSwipeIgnored = predictiveBackInProgress.value ||
        x <= leftEdge ||
        x >= width - rightEdge;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    // 系统预测性返回手势进行中（页面正在跟随手指退出），或本次滑动从返回
    // 手势边缘区域起手：不累计侧边栏手势。
    if (_drawerSwipeIgnored || predictiveBackInProgress.value) {
      // 拖拽途中系统预测性返回接管时同样锁存为忽略，避免松手时又凭速度
      // 触发侧边抽屉（与系统返回动画冲突）。
      _drawerSwipeIgnored = true;
      _drawerSwipeDx = 0.0;
      return;
    }
    final dx = details.delta.dx;
    if (dx > 0) {
      _drawerSwipeDx += dx;
    } else if (_drawerSwipeDx > 0) {
      _drawerSwipeDx = (_drawerSwipeDx + dx).clamp(0.0, double.infinity);
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    final distance = _drawerSwipeDx;
    _drawerSwipeDx = 0.0;
    if (_drawerSwipeIgnored || predictiveBackInProgress.value) return;
    // 仅响应水平向右滑动；起手点在左右边缘系统手势保护区内，或拖拽途中
    // 被预测性返回接管的，已在 _drawerSwipeIgnored 锁存并直接返回。
    // 速度判定同时要求最小正向位移，防止边缘误触的短促抖动打开抽屉。
    if (distance > 56.0 || (distance > 16.0 && velocity > 400.0)) {
      final scaffold = _shellScaffoldKey.currentState;
      if (scaffold != null && !scaffold.isDrawerOpen) {
        scaffold.openDrawer();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final scheme = Theme.of(context).colorScheme;
    final topPadding = MediaQuery.paddingOf(context).top;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final surfaceColor = backgroundAwareColor(scheme.surface);
        final isAndroid = Platform.isAndroid;
        final body = Column(
          children: [
            Expanded(child: page),
            if (isPixelUi)
              // Salt Player 风格安卓界面：底部为通栏迷你播放栏（无底部导航栏，
              // 导航通过页面左上角菜单按钮或页面左滑打开侧边抽屉）。
              // 不再包 SafeArea：迷你播放栏背景延伸到手势导航栏（小白条）下方，
              // 由 MiniNowPlaying 内部按底部安全区留白，实现沉浸式效果。
              const MiniNowPlaying()
            else
              const SafeArea(
                top: false,
                child: MiniNowPlaying(),
              ),
          ],
        );
        final Widget interactiveBody = isAndroid
            ? GestureDetector(
                behavior: HitTestBehavior.translucent,
                // 使用按下时的位置作为起手点，便于准确判断是否从系统返回手势
                // 边缘区域起手。
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: _onHorizontalDragStart,
                onHorizontalDragUpdate: _onHorizontalDragUpdate,
                onHorizontalDragEnd: _onHorizontalDragEnd,
                onHorizontalDragCancel: () => _drawerSwipeDx = 0.0,
                child: body,
              )
            : body;
        return Scaffold(
          key: _shellScaffoldKey,
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          // 安卓端移除桌面风格标题栏（抽屉按钮 / 返回按钮 / 应用名），
          // 页面自身标题上移到状态栏下方，界面更简洁。
          appBar: isAndroid
              ? null
              : PreferredSize(
                  preferredSize: Size.fromHeight(48.0 + topPadding),
                  child: ColoredBox(
                    color: bgActive ? surfaceColor : Colors.transparent,
                    child: SafeArea(
                      bottom: false,
                      child: const SizedBox(
                        height: 48.0,
                        child: TitleBar(),
                      ),
                    ),
                  ),
                ),
          drawer: const SideNav(),
          // 安卓端禁用左边缘拖拽打开抽屉：系统返回手势同样从屏幕边缘触发，
          // 两者会互相抢占导致误触返回；抽屉改由页面左上角菜单按钮或页面内
          // 水平向右滑动（见上方 GestureDetector）打开。
          drawerEnableOpenDragGesture: !isAndroid,
          // 抽屉使用独立高斯模糊，外层遮罩保持较轻，使抽屉内的磨砂效果可见
          drawerScrimColor: Colors.black.withValues(alpha: 0.18),
          body: isAndroid
              ? SafeArea(bottom: false, child: interactiveBody)
              : body,
        );
      },
    );
  }
}

class _AppShell_Large extends StatelessWidget {
  const _AppShell_Large({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topPadding = MediaQuery.paddingOf(context).top;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final surfaceColor = backgroundAwareColor(scheme.surface);
        final isAndroid = Platform.isAndroid;
        final body = Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  const SideNav(),
                  Expanded(child: ClipRect(child: page)),
                ],
              ),
            ),
            if (isPixelUi)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  8.0,
                  0.0,
                  8.0,
                  8.0 + MediaQuery.paddingOf(context).bottom,
                ),
                child: const ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(24.0)),
                  child: MiniNowPlaying(),
                ),
              )
            else
              const SafeArea(
                top: false,
                child: MiniNowPlaying(),
              ),
          ],
        );
        return Scaffold(
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          appBar: isAndroid
              ? null
              : PreferredSize(
                  preferredSize: Size.fromHeight(48.0 + topPadding),
                  child: ColoredBox(
                    color: bgActive ? surfaceColor : Colors.transparent,
                    child: SafeArea(
                      bottom: false,
                      child: const SizedBox(
                        height: 48.0,
                        child: TitleBar(),
                      ),
                    ),
                  ),
                ),
          body: isAndroid ? SafeArea(bottom: false, child: body) : body,
        );
      },
    );
  }
}
