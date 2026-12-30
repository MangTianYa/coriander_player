import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/app_shell.dart';
import 'package:coriander_player/component/now_playing_sheet.dart';
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/page/album_detail_page.dart';
import 'package:coriander_player/page/albums_page.dart';
import 'package:coriander_player/page/artist_detail_page.dart';
import 'package:coriander_player/page/artists_page.dart';
import 'package:coriander_player/page/audio_detail_page.dart';
import 'package:coriander_player/page/audios_page.dart';
import 'package:coriander_player/page/folder_detail_page.dart';
import 'package:coriander_player/page/folders_page.dart';
import 'package:coriander_player/page/hidden_audios_page.dart';
import 'package:coriander_player/page/jellyfin_page.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/now_playing_detail_page.dart';
import 'package:coriander_player/page/now_playing_more_page.dart';
import 'package:coriander_player/page/playlist_detail_page.dart';
import 'package:coriander_player/page/playlists_page.dart';
import 'package:coriander_player/page/settings_page/page.dart';
import 'package:coriander_player/page/settings_page/media_sources_page.dart';
import 'package:coriander_player/page/settings_page/usb_exclusive_settings.dart';
import 'package:coriander_player/page/updating_page.dart';
import 'package:coriander_player/page/welcoming_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

/// 安卓页面横向切换进度：0 表示上层页面完全覆盖，1 表示上层页面完全滑出屏幕右侧。
///
/// - 预测性返回手势进行中按手指进度线性跟随，页面不会滞后于手指；
/// - 正常进入 / 正常返回共用同一条曲线 [Curves.easeInCubic]（作用于剩余位移）：
///   返回就是进入的时间反演，曲线只由 [animation.value] 决定，不按
///   [AnimationStatus] 切换。这样进入动画中途被返回（或手势）打断时偏移量
///   保持连续，不会从 easeInCubic 瞬间跳到 easeInOutCubic。
double _androidPageOffsetFraction(
  Animation<double> animation,
  bool backGesture,
) {
  final raw = (1.0 - animation.value).clamp(0.0, 1.0);
  if (backGesture) return raw;
  return Curves.easeInCubic.transform(raw);
}

/// 只保留上层页面滑开后露出的左侧区域，避免自定义背景下半透明页面互相重叠
/// 产生重影。
class _RevealClipper extends CustomClipper<Rect> {
  const _RevealClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0.0, 0.0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_RevealClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

/// 安卓页面转场：上层页面整页横向滑入/滑出，下层页面随上层滑开从左侧裁剪
/// 揭开并带轻微视差。
///
/// 自定义背景启用时页面底色透明，如果两层页面同时完整绘制会互相透出重影；
/// 旧实现直接隐藏下层页面，返回时上层页面淡出到壁纸后下层页面才突然出现。
/// 这里用「上层整页滑出 + 下层按未遮挡区域裁剪揭开」：
/// - 进入：新页面从右侧滑入，下层页面只绘制左侧未遮挡区域并轻微左移；
/// - 返回：上层页面向右滑出屏幕，下层页面从左侧同步揭开并滑回原位；
/// - 预测性返回手势：页面与下层揭开进度都直接跟随手指，可中途取消。
/// 关闭自定义背景时页面本身不透明，直接由上层页面覆盖/揭开即可。
Widget _androidTransitionsBuilder(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  final navigator = Navigator.maybeOf(context);
  final transition = AnimatedBuilder(
    animation: Listenable.merge([
      animation,
      secondaryAnimation,
      if (navigator != null) navigator.userGestureInProgressNotifier,
      BackgroundProvider.instance,
    ]),
    child: child,
    builder: (context, child) {
      final backGesture = navigator?.userGestureInProgress ?? false;
      Widget result = child!;
      if (BackgroundProvider.instance.isActive) {
        final covered =
            _androidPageOffsetFraction(secondaryAnimation, backGesture);
        if (covered < 0.999) {
          // 下层页面：只绘制上层页面未覆盖的左侧区域，并随揭开进度轻微右移
          result = ClipRect(
            clipper: _RevealClipper(covered),
            child: FractionalTranslation(
              translation: Offset(-(1.0 - covered) * 0.06, 0.0),
              child: result,
            ),
          );
        }
      }
      final offset = _androidPageOffsetFraction(animation, backGesture);
      if (offset > 0.0001) {
        result = FractionalTranslation(
          translation: Offset(offset, 0.0),
          child: result,
        );
      }
      return result;
    },
  );
  return PredictiveBackTransition(child: transition);
}

/// 安卓歌曲信息页进入 / 退出转场：轻微上浮 + 缩放 + 淡入 / 淡出。
///
/// 替代原先仅 10% 宽度的横滑（进入时几乎瞬间覆盖、返回时滑到 10% 就突然消失的生硬感）：
/// 歌曲信息页与播放页共用同一张模糊封面背景，缩放淡入淡出时背景自然衔接。
Widget _androidDetailTransitionsBuilder(
  BuildContext context,
  Animation<double> animation,
  Animation<double> secondaryAnimation,
  Widget child,
) {
  final curved = CurvedAnimation(
    parent: animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  final fade = CurvedAnimation(
    parent: animation,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeIn,
  );
  final slide = Tween(
    begin: const Offset(0.0, 0.045),
    end: Offset.zero,
  ).animate(curved);
  final scale = Tween(begin: 0.94, end: 1.0).animate(curved);
  return PredictiveBackTransition(
    child: FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: slide,
        child: ScaleTransition(
          scale: scale,
          child: RepaintBoundary(child: child),
        ),
      ),
    ),
  );
}

/// 安卓顶级底栏 Tab 切换转场（Material 3 Fade-Through）：
/// 旧页先在前半程（0.0 → 0.35）平滑淡出至完全透明，新页再在后半程（0.30 → 1.0）
/// 伴随极轻缩放与上浮淡入，即使在自定义透明壁纸背景下也绝不产生双页重影或标题重叠。
class TabTransitionPage<T> extends CustomTransitionPage<T> {
  TabTransitionPage({
    required super.child,
    super.name,
    super.arguments,
    super.restorationId,
    super.key,
  }) : super(
          transitionsBuilder: _transitionsBuilder,
          transitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 240)
              : const Duration(milliseconds: 150),
          reverseTransitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 180)
              : const Duration(milliseconds: 150),
        );

  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!Platform.isAndroid) {
      return SlideTransitionPage._legacyTransitionsBuilder(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    final fadeIn = CurvedAnimation(
      parent: animation,
      curve: const Interval(0.30, 1.0, curve: Curves.easeOutCubic),
    );
    final fadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: secondaryAnimation,
        curve: const Interval(0.0, 0.35, curve: Curves.easeInCubic),
      ),
    );
    final scaleIn = Tween<double>(begin: 0.985, end: 1.0).animate(
      CurvedAnimation(
        parent: animation,
        curve: const Interval(0.30, 1.0, curve: Curves.easeOutCubic),
      ),
    );
    return FadeTransition(
      opacity: fadeOut,
      child: FadeTransition(
        opacity: fadeIn,
        child: ScaleTransition(
          scale: scaleIn,
          child: child,
        ),
      ),
    );
  }
}

/// 120fps 懒加载常驻标签栈（带方向感轻滑 + 丝滑淡入淡出）：
/// 首次访问某导航分支时才挂载（不影响冷启动），之后常驻内存并用 [RepaintBoundary]
/// 缓存每个页面的 GPU 图层；切换底栏时跳过重新排序与列表重建，仅对已缓存图层执行
/// 200ms 轻盈同向微滑与无重影淡切（旧页前 35% 柔和淡出、新页后 80% 同向滑入淡入），
/// 兼顾 120Hz 满帧流畅度与自然细腻的切换手感。
class _MochiLazyTabStack extends StatefulWidget {
  const _MochiLazyTabStack({
    required this.currentIndex,
    required this.children,
  });

  final int currentIndex;
  final List<Widget> children;

  @override
  State<_MochiLazyTabStack> createState() => _MochiLazyTabStackState();
}

class _MochiLazyTabStackState extends State<_MochiLazyTabStack>
    with SingleTickerProviderStateMixin {
  final Set<int> _activated = <int>{};
  late final AnimationController _controller;
  int? _outgoingIndex;
  double _direction = 1.0;

  @override
  void initState() {
    super.initState();
    _activated.add(widget.currentIndex);
    _controller = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: Platform.isAndroid ? 210 : 140),
      value: 1.0,
    );
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && _outgoingIndex != null) {
        if (mounted) {
          setState(() => _outgoingIndex = null);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant _MochiLazyTabStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    _activated.add(widget.currentIndex);
    if (oldWidget.currentIndex != widget.currentIndex) {
      _outgoingIndex = oldWidget.currentIndex;
      _direction = widget.currentIndex > oldWidget.currentIndex ? 1.0 : -1.0;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fadeIn = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.18, 1.0, curve: Curves.easeOutCubic),
    );
    final fadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.34, curve: Curves.easeInCubic),
      ),
    );
    final slideIn = Tween<Offset>(
      begin: Platform.isAndroid
          ? Offset(0.032 * _direction, 0.0)
          : Offset.zero,
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.12, 1.0, curve: Curves.easeOutCubic),
      ),
    );
    final slideOut = Tween<Offset>(
      begin: Offset.zero,
      end: Platform.isAndroid
          ? Offset(-0.018 * _direction, 0.0)
          : Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.34, curve: Curves.easeInCubic),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        for (int i = 0; i < widget.children.length; i++)
          if (_activated.contains(i))
            _buildBranch(
              i,
              fadeIn: fadeIn,
              fadeOut: fadeOut,
              slideIn: slideIn,
              slideOut: slideOut,
            )
          else
            const SizedBox.shrink(),
      ],
    );
  }

  Widget _buildBranch(
    int index, {
    required Animation<double> fadeIn,
    required Animation<double> fadeOut,
    required Animation<Offset> slideIn,
    required Animation<Offset> slideOut,
  }) {
    final isCurrent = index == widget.currentIndex;
    final isOutgoing = index == _outgoingIndex && !isCurrent;
    final visible = isCurrent || isOutgoing;
    Widget child = RepaintBoundary(child: widget.children[index]);

    if (isCurrent && _outgoingIndex != null) {
      child = FadeTransition(
        opacity: fadeIn,
        child: SlideTransition(position: slideIn, child: child),
      );
    } else if (isOutgoing) {
      child = IgnorePointer(
        child: FadeTransition(
          opacity: fadeOut,
          child: SlideTransition(position: slideOut, child: child),
        ),
      );
    }

    return Offstage(
      offstage: !visible,
      child: TickerMode(
        enabled: isCurrent,
        child: child,
      ),
    );
  }
}

class SlideTransitionPage<T> extends CustomTransitionPage<T> {
  SlideTransitionPage({
    required super.child,
    super.name,
    super.arguments,
    super.restorationId,
    super.key,
  }) : super(
          transitionsBuilder: _transitionsBuilder,
          transitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 220)
              : const Duration(milliseconds: 150),
          reverseTransitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 220)
              : const Duration(milliseconds: 150),
        );

  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (Platform.isAndroid) {
      return _androidTransitionsBuilder(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return _legacyTransitionsBuilder(
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }

  /// 桌面端原有滑动动画；自定义背景启用时页面底色透明（由全局背景层统一着色），
  /// 切换期间隐藏被覆盖的旧页面，避免新旧内容重叠产生重影。
  ///
  /// 外层包裹 [PredictiveBackTransition]：安卓预测性返回手势进行时，
  /// 路由动画进度会随手指实时变化，页面过渡跟随手势滑动/淡出，可中途取消。
  static Widget _legacyTransitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final navigator = Navigator.maybeOf(context);
    final tween = Tween(
      begin: const Offset(0, 0.03),
      end: Offset.zero,
    );
    final slide = tween.animate(
      CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
    );
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    final transition = AnimatedBuilder(
      animation: Listenable.merge([
        slide,
        secondaryAnimation,
        if (navigator != null) navigator.userGestureInProgressNotifier,
      ]),
      child: child,
      builder: (context, child) {
        // 预测性返回手势进行中：保留底层旧页面可见，让上层页面随手指退出时
        // 露出上一页，而不是露出空白背景。
        final backGesture = navigator?.userGestureInProgress ?? false;
        // 每帧动态判断背景状态，兼容「先打开页面再启用背景」的情况。
        final hideOldPage = BackgroundProvider.instance.isActive &&
            secondaryAnimation.value > 0.0 &&
            !backGesture;
        return Opacity(
          opacity: hideOldPage ? 0.0 : 1.0,
          child: FadeTransition(
            opacity: fade,
            child: SlideTransition(position: slide, child: child),
          ),
        );
      },
    );
    return PredictiveBackTransition(child: transition);
  }
}

/// 二级页面统一转场：从右侧滑入（260ms），返回时向右滑出（260ms）。
///
/// 用于所有详情页、设置子页面等二级界面；外层包裹 [PredictiveBackTransition]，
/// 安卓预测性返回手势进行时页面随手指实时退出，可中途取消。
class SecondaryTransitionPage<T> extends CustomTransitionPage<T> {
  SecondaryTransitionPage({
    required super.child,
    super.name,
    super.arguments,
    super.restorationId,
    super.key,
  }) : super(
          transitionsBuilder: _transitionsBuilder,
          // 仅安卓使用新的二级页面转场；Windows 保持原有 150ms 转场
          transitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 260)
              : const Duration(milliseconds: 150),
          reverseTransitionDuration: Platform.isAndroid
              ? const Duration(milliseconds: 260)
              : const Duration(milliseconds: 150),
        );

  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!Platform.isAndroid) {
      // Windows 端保持原有二级页面转场（轻微上滑 + 淡入）
      return SlideTransitionPage._legacyTransitionsBuilder(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    return _androidTransitionsBuilder(
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

class Entry extends StatelessWidget {
  Entry({super.key, required this.welcome});
  final bool welcome;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: ThemeProvider.instance,
      builder: (context, _) {
        final theme = Provider.of<ThemeProvider>(context);
        return MaterialApp.router(
          scaffoldMessengerKey: SCAFFOLD_MESSAGER,
          debugShowCheckedModeBanner: false,
          // 桌面端高刷屏（120/144Hz）上 420ms 的 AnimatedTheme 会导致切歌动态取色时
          // 连续 ~60 帧对整棵 Widget 树执行 ThemeData.lerp 全量重建从而造成点击掉帧；
          // 桌面端立即切换色板（Duration.zero）消除切歌风暴，移动端保留柔和过渡。
          themeAnimationDuration: Platform.isAndroid
              ? const Duration(milliseconds: 300)
              : Duration.zero,
          themeAnimationCurve: Curves.easeOutCubic,
          theme: theme.cachedThemeData(Brightness.light),
          darkTheme: theme.cachedThemeData(Brightness.dark),
          themeMode:
              theme.useSystemThemeMode ? ThemeMode.system : theme.themeMode,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: supportedLocales,
          routerConfig: config,
          builder: (context, child) {
            final baseTheme = Theme.of(context);
            final baseScheme = baseTheme.colorScheme;
            // 状态栏 / 导航栏图标随深浅色自动反色（透明底，内容延伸到系统栏下方）
            final isDark = baseTheme.brightness == Brightness.dark;
            final overlayStyle = SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness:
                  isDark ? Brightness.light : Brightness.dark,
              statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness:
                  isDark ? Brightness.light : Brightness.dark,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
            );
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: ListenableBuilder(
                listenable: BackgroundProvider.instance,
                builder: (context, _) {
                  final bg = BackgroundProvider.instance;
                  final image = bg.image;
                  if (!bg.isActive || image == null) {
                    return child ?? const SizedBox.shrink();
                  }
                  // 启用自定义背景：界面主题切换为半透明毛玻璃配色，
                  // 卡片 / 面板 / 导航栏 / 弹窗等自动透出背景图片。
                  final bgTheme = bg.buildTheme(baseTheme);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: baseScheme.surface),
                      // 背景图（不透明度 + 高斯模糊）与表面遮罩全部合并进同一个
                      // RepaintBoundary 缓存层：内容滚动 / 重绘时只需合成一张
                      // 已缓存的静态纹理，不再逐帧叠加多层全屏半透明图层，
                      // 也避免模糊结果被反复重新合成。
                      RepaintBoundary(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Opacity(
                              opacity: bg.opacity,
                              child: CustomBackgroundImage(
                                image: image,
                                blur: bg.glassBlur,
                              ),
                            ),
                            // 统一叠加半透明表面色（随界面不透明度变化）：页面自身
                            // 不再绘制底色，切换页面时底色保持稳定，不会因半透明页面
                            // 叠加变暗。
                            ColoredBox(
                              // 桌面端在界面透明度较低时使用柔光面纱提升可读性
                              // （浅色加白纱 / 深色加深纱）；安卓端保持原遮罩。
                              color: baseScheme.surface.withValues(
                                alpha: Platform.isAndroid
                                    ? bg.scrimOpacity
                                    : bg.desktopScrimAlpha(
                                        baseTheme.brightness),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (child != null) Theme(data: bgTheme, child: child),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  late final GoRouter config = GoRouter(
    navigatorKey: ROUTER_KEY,
    initialLocation: welcome
        ? app_paths.WELCOMING_PAGE
        // 两端均已在 main 中完成启动初始化，直接进入起始页，不再显示启动加载页
        : app_paths.START_PAGES[AppPreference.instance.startPage
            .clamp(0, app_paths.START_PAGES.length - 1)],
    routes: [
      StatefulShellRoute(
        navigatorContainerBuilder: (context, navigationShell, children) =>
            _MochiLazyTabStack(
          currentIndex: navigationShell.currentIndex,
          children: children,
        ),
        pageBuilder: (context, state, navigationShell) => CustomTransitionPage(
          key: state.pageKey,
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final navigator = Navigator.maybeOf(context);
            final fade =
                CurvedAnimation(parent: animation, curve: Curves.easeOut);
            final slide = Tween(
              begin: const Offset(0.0, 0.035),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            );
            final animatedChild = FadeTransition(
              opacity: fade,
              child: SlideTransition(position: slide, child: child),
            );
            if (Platform.isAndroid) return animatedChild;
            return AnimatedBuilder(
              animation: Listenable.merge([
                secondaryAnimation,
                if (navigator != null) navigator.userGestureInProgressNotifier,
              ]),
              child: animatedChild,
              builder: (context, child) {
                final backGesture = navigator?.userGestureInProgress ?? false;
                if (!BackgroundProvider.instance.isActive) return child!;
                if (backGesture) return child!;
                final s = secondaryAnimation.value;
                final opacity = s <= 0.0
                    ? 1.0
                    : s < 0.25
                        ? (1.0 - s / 0.25).clamp(0.0, 1.0)
                        : 0.0;
                return Opacity(opacity: opacity, child: child);
              },
            );
          },
          child: AppShell(page: navigationShell),
        ),
        branches: [
          /// 0: audios page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.AUDIOS_PAGE,
                pageBuilder: (context, state) {
                  if (state.extra != null) {
                    return TabTransitionPage(
                        key: state.pageKey,
                        child: AudiosPage(locateTo: state.extra as Audio));
                  }
                  return TabTransitionPage(
                      key: state.pageKey, child: const AudiosPage());
                },
                routes: [
                  GoRoute(
                    path: "detail",
                    pageBuilder: (context, state) {
                      final extra = state.extra;
                      if (extra is! Audio) {
                        return SecondaryTransitionPage(
                          key: state.pageKey,
                          child: const AudiosPage(),
                        );
                      }
                      return SecondaryTransitionPage(
                        key: state.pageKey,
                        child: AudioDetailPage(audio: extra),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),

          /// 1: albums page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.ALBUMS_PAGE,
                pageBuilder: (context, state) => TabTransitionPage(
                  key: state.pageKey,
                  child: const AlbumsPage(),
                ),
                routes: [
                  GoRoute(
                    path: "detail",
                    pageBuilder: (context, state) {
                      final extra = state.extra;
                      if (extra is! Album) {
                        return SecondaryTransitionPage(
                          key: state.pageKey,
                          child: const AlbumsPage(),
                        );
                      }
                      return SecondaryTransitionPage(
                        key: state.pageKey,
                        child: AlbumDetailPage(album: extra),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),

          /// 2: playlists page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.PLAYLISTS_PAGE,
                pageBuilder: (context, state) => TabTransitionPage(
                  key: state.pageKey,
                  child: const PlaylistsPage(),
                ),
                routes: [
                  GoRoute(
                    path: "detail",
                    pageBuilder: (context, state) {
                      final playlist = state.extra;
                      if (playlist is! Playlist) {
                        return SecondaryTransitionPage(
                          key: state.pageKey,
                          child: const PlaylistsPage(),
                        );
                      }
                      return SecondaryTransitionPage(
                        key: state.pageKey,
                        child: PlaylistDetailPage(playlist: playlist),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),

          /// 3: settings page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.SETTINGS_PAGE,
                pageBuilder: (context, state) => TabTransitionPage(
                  key: state.pageKey,
                  child: const SettingsPage(),
                ),
                routes: [
                  GoRoute(
                    path: "usb_exclusive",
                    pageBuilder: (context, state) => SecondaryTransitionPage(
                      key: state.pageKey,
                      child: const UsbExclusiveSettingsPage(),
                    ),
                  ),
                  GoRoute(
                    path: "media_sources",
                    pageBuilder: (context, state) => SecondaryTransitionPage(
                      key: state.pageKey,
                      child: const MediaSourcesPage(),
                    ),
                  ),
                ],
              ),
            ],
          ),

          /// 4: artists page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.ARTISTS_PAGE,
                pageBuilder: (context, state) => Platform.isAndroid
                    ? SecondaryTransitionPage(
                        key: state.pageKey,
                        child: const ArtistsPage(),
                      )
                    : SlideTransitionPage(
                        key: state.pageKey,
                        child: const ArtistsPage(),
                      ),
                routes: [
                  GoRoute(
                    path: "detail",
                    pageBuilder: (context, state) {
                      final extra = state.extra;
                      if (extra is! Artist) {
                        return SecondaryTransitionPage(
                          key: state.pageKey,
                          child: const ArtistsPage(),
                        );
                      }
                      return SecondaryTransitionPage(
                        key: state.pageKey,
                        child: ArtistDetailPage(artist: extra),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),

          /// 5: folders page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.FOLDERS_PAGE,
                pageBuilder: (context, state) => Platform.isAndroid
                    ? SecondaryTransitionPage(
                        key: state.pageKey,
                        child: const FoldersPage(),
                      )
                    : SlideTransitionPage(
                        key: state.pageKey,
                        child: const FoldersPage(),
                      ),
                routes: [
                  GoRoute(
                    path: "detail",
                    pageBuilder: (context, state) {
                      final folder = state.extra;
                      if (folder is! AudioFolder) {
                        return SecondaryTransitionPage(
                          key: state.pageKey,
                          child: const FoldersPage(),
                        );
                      }
                      return SecondaryTransitionPage(
                        key: state.pageKey,
                        child: FolderDetailPage(folder: folder),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),

          /// 6: jellyfin page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.JELLYFIN_PAGE,
                pageBuilder: (context, state) => Platform.isAndroid
                    ? SecondaryTransitionPage(
                        key: state.pageKey,
                        child: const JellyfinPage(),
                      )
                    : SlideTransitionPage(
                        key: state.pageKey,
                        child: const JellyfinPage(),
                      ),
              ),
            ],
          ),

          /// 7: hidden audios page
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: app_paths.HIDDEN_AUDIOS_PAGE,
                pageBuilder: (context, state) => Platform.isAndroid
                    ? SecondaryTransitionPage(
                        key: state.pageKey,
                        child: const HiddenAudiosPage(),
                      )
                    : SlideTransitionPage(
                        key: state.pageKey,
                        child: const HiddenAudiosPage(),
                      ),
              ),
            ],
          ),
        ],
      ),

      /// now playing page
      GoRoute(
        path: app_paths.NOW_PLAYING_PAGE,
        pageBuilder: (context, state) {
          if (Platform.isAndroid) {
            // 安卓：自定义可交互 sheet 路由——整页自底部滑入覆盖主界面，
            // 支持主页播放栏上滑跟手展开、播放页下滑跟手关闭（见 NowPlayingSheetRoute）。
            return NowPlayingSheetPage(
              key: state.pageKey,
              child: const NowPlayingPage(),
            );
          }
          // Windows 保持原有自底向上滑入转场
          return CustomTransitionPage(
            maintainState: true,
            transitionDuration: const Duration(milliseconds: 300),
            reverseTransitionDuration: const Duration(milliseconds: 300),
            transitionsBuilder: (context, animation, _, child) {
              final tween = Tween(
                begin: const Offset(0, 1),
                end: const Offset(0, 0),
              );
              return PredictiveBackTransition(
                child: SlideTransition(
                  position: tween.animate(
                    CurvedAnimation(
                      parent: animation,
                      curve: Curves.fastOutSlowIn,
                    ),
                  ),
                  child: child,
                ),
              );
            },
            child: const NowPlayingPage(),
          );
        },
        routes: [
          GoRoute(
            path: "more",
            pageBuilder: (context, state) => CustomTransitionPage<void>(
              key: state.pageKey,
              opaque: false,
              barrierDismissible: true,
              barrierColor: Colors.black.withValues(alpha: 0.42),
              barrierLabel: "关闭",
              transitionDuration: const Duration(milliseconds: 300),
              reverseTransitionDuration: const Duration(milliseconds: 240),
              transitionsBuilder:
                  (context, animation, secondaryAnimation, child) {
                final curved = CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeInCubic,
                );
                final slide = Tween(
                  begin: const Offset(0, 0.10),
                  end: Offset.zero,
                ).animate(curved);
                return FadeTransition(
                  opacity: curved,
                  child: SlideTransition(position: slide, child: child),
                );
              },
              child: state.extra is Audio
                  ? NowPlayingMorePage(audio: state.extra as Audio)
                  : const SizedBox.shrink(),
            ),
          ),
          GoRoute(
            path: "detail",
            pageBuilder: (context, state) {
              final extra = state.extra;
              final Widget page = extra is Audio
                  ? NowPlayingDetailPage(audio: extra)
                  : const SizedBox.shrink();
              if (Platform.isAndroid) {
                // 安卓：歌曲信息页改为「轻微上浮 + 缩放 + 淡入」过渡，
                // 消除原先 10% 横滑导致的生硬跳变；返回时反向淡出缩小。
                return CustomTransitionPage(
                  key: state.pageKey,
                  transitionDuration: const Duration(milliseconds: 280),
                  reverseTransitionDuration: const Duration(milliseconds: 220),
                  transitionsBuilder: _androidDetailTransitionsBuilder,
                  child: page,
                );
              }
              // Windows 保持原有整页横向滑入/滑出转场
              return CustomTransitionPage(
                key: state.pageKey,
                transitionDuration: const Duration(milliseconds: 280),
                reverseTransitionDuration: const Duration(milliseconds: 240),
                transitionsBuilder:
                    (context, animation, secondaryAnimation, child) {
                  // 歌曲信息页自带与播放页一致的模糊封面背景（不透明），
                  // 因此只做整页横向滑入/滑出，不做整页淡入，避免转场期间
                  // 透过半透明页面看到下方正在关闭的面板或播放页内容。
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                    reverseCurve: Curves.easeInOutCubic,
                  );
                  final slide = Tween(
                    begin: const Offset(0.10, 0),
                    end: Offset.zero,
                  ).animate(curved);
                  return PredictiveBackTransition(
                    child: SlideTransition(
                      position: slide,
                      child: RepaintBoundary(child: child),
                    ),
                  );
                },
                child: page,
              );
            },
          ),
        ],
      ),

      /// welcoming page
      GoRoute(
        path: app_paths.WELCOMING_PAGE,
        pageBuilder: (context, state) => SlideTransitionPage(
          key: state.pageKey,
          child: const WelcomingPage(),
        ),
      ),

      /// updating dialog
      GoRoute(
        path: app_paths.UPDATING_DIALOG,
        pageBuilder: (context, state) => SlideTransitionPage(
          key: state.pageKey,
          child: const UpdatingPage(),
        ),
      ),
    ],
  );

  final supportedLocales = const [
    Locale.fromSubtags(languageCode: 'zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK'),
    Locale("en", "US"),
  ];
}
