// ignore_for_file: camel_case_types

import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/mini_now_playing.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

final _shellScaffoldKey = GlobalKey<ScaffoldState>();

class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final content = ResponsiveBuilder(
      builder: (context, screenType) {
        if (Platform.isAndroid && MediaQuery.sizeOf(context).width < 680.0) {
          return _AppShell_AndroidMobile(page: page);
        }
        switch (screenType) {
          case ScreenType.small:
            return Platform.isAndroid
                ? _AppShell_AndroidMobile(page: page)
                : _AppShell_DesktopNarrow(page: page);
          case ScreenType.medium:
          case ScreenType.large:
            return _AppShell_DesktopWide(page: page);
        }
      },
    );
    if (!Platform.isAndroid) return content;

    // 安卓端返回键处理：
    // 1. 有抽屉先关抽屉；
    // 2. 当前路由栈可返回（例如从曲库面板进入的 Jellyfin / 艺术家 / 文件夹 / 二级详情页）则正常返回；
    // 3. 位于非 4 个主 Tab 的子入口时退回歌曲页；
    // 4. 仅在 4 个主 Tab 根页面按返回键时退至后台，保持音频播放与媒体会话运行。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        final scaffold = _shellScaffoldKey.currentState;
        if (scaffold != null && scaffold.isDrawerOpen) {
          scaffold.closeDrawer();
          return;
        }
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          if (router.canPop()) {
            router.pop();
            return;
          }
          final path = router.routerDelegate.currentConfiguration.uri.path;
          const rootTabs = {
            app_paths.AUDIOS_PAGE,
            app_paths.ALBUMS_PAGE,
            app_paths.PLAYLISTS_PAGE,
            app_paths.SETTINGS_PAGE,
          };
          if (!rootTabs.contains(path)) {
            router.go(app_paths.AUDIOS_PAGE);
            return;
          }
        }
        _platformChannel.invokeMethod("moveTaskToBack");
      },
      child: NotificationListener<NavigationNotification>(
        onNotification: (_) => true,
        child: content,
      ),
    );
  }
}

/// Android 手机端：内容全屏延展 + 底部悬浮迷你播放胶囊 + 浮动 MochiTabBar 胶囊底栏。
class _AppShell_AndroidMobile extends StatelessWidget {
  const _AppShell_AndroidMobile({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final bgActive = bg.isActive;
        final sAlpha = bg.surfaceOpacity.clamp(0.15, 1.0);
        return Scaffold(
          key: _shellScaffoldKey,
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          body: SafeArea(
            bottom: false,
            child: Stack(
              children: [
                Positioned.fill(child: page),
                // 底部渐隐遮罩：开启自定义背景时同步跟随界面不透明度，保持通透一体
                Positioned(
                  left: 0.0,
                  right: 0.0,
                  bottom: 0.0,
                  height: 156.0 + bottomInset,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            scheme.surface.withValues(alpha: 0.0),
                            scheme.surface.withValues(
                              alpha: bgActive ? 0.35 * sAlpha : 0.85,
                            ),
                            scheme.surface.withValues(
                              alpha: bgActive ? 0.55 * sAlpha : 0.99,
                            ),
                            scheme.surface.withValues(
                              alpha: bgActive ? 0.72 * sAlpha : 1.0,
                            ),
                          ],
                          stops: const [0.0, 0.45, 0.80, 1.0],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 12.0,
                  right: 12.0,
                  bottom: 10.0 + bottomInset,
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MiniNowPlaying(),
                      SizedBox(height: 8.0),
                      MochiTabBar(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 桌面端窄窗口（< 600px）：顶部 Mochi 顶栏 + 抽屉导航 + 浮动底部播放条。
class _AppShell_DesktopNarrow extends StatelessWidget {
  const _AppShell_DesktopNarrow({required this.page});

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
        return Scaffold(
          key: _shellScaffoldKey,
          backgroundColor: bgActive ? Colors.transparent : scheme.surface,
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(48.0 + topPadding),
            child: ColoredBox(
              color: bgActive ? surfaceColor : scheme.surface,
              child: SafeArea(
                bottom: false,
                child: const SizedBox(height: 48.0, child: TitleBar()),
              ),
            ),
          ),
          drawer: const SideNav(asDrawer: true),
          body: Column(
            children: [
              Expanded(child: page),
              const Padding(
                padding: EdgeInsets.fromLTRB(12.0, 4.0, 12.0, 12.0),
                child: MiniNowPlaying(),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Windows 桌面端（及 Android 平板/横屏）：
/// 一体式 MochiDesktopTopBar + 左侧 MochiNavigationRail + 正文画布 + 底部浮动播放条。
class _AppShell_DesktopWide extends StatelessWidget {
  const _AppShell_DesktopWide({required this.page});

  final Widget page;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topPadding = MediaQuery.paddingOf(context).top;
    final isAndroid = Platform.isAndroid;
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final surfaceColor = backgroundAwareColor(scheme.surface);
        final content = Row(
          children: [
            const SideNav(),
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  0.0,
                  0.0,
                  12.0,
                  12.0 + (isAndroid ? MediaQuery.paddingOf(context).bottom : 0.0),
                ),
                child: Column(
                  children: [
                    Expanded(child: ClipRect(child: page)),
                    const SizedBox(height: 8.0),
                    const MiniNowPlaying(),
                  ],
                ),
              ),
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
                    color: bgActive ? surfaceColor : scheme.surface,
                    child: SafeArea(
                      bottom: false,
                      child: const SizedBox(height: 48.0, child: TitleBar()),
                    ),
                  ),
                ),
          body: isAndroid ? SafeArea(bottom: false, child: content) : content,
        );
      },
    );
  }
}
