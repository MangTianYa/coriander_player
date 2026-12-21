// ignore_for_file: camel_case_types

import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/android_drawer.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class DestinationDesc {
  final IconData icon;
  final String label;
  final String desPath;
  DestinationDesc(this.icon, this.label, this.desPath);
}

final destinations = <DestinationDesc>[
  DestinationDesc(Symbols.library_music, "音乐", app_paths.AUDIOS_PAGE),
  DestinationDesc(Symbols.artist, "艺术家", app_paths.ARTISTS_PAGE),
  DestinationDesc(Symbols.album, "专辑", app_paths.ALBUMS_PAGE),
  DestinationDesc(Symbols.folder, "文件夹", app_paths.FOLDERS_PAGE),
  DestinationDesc(Symbols.list, "歌单", app_paths.PLAYLISTS_PAGE),
  DestinationDesc(Symbols.cloud, "Jellyfin", app_paths.JELLYFIN_PAGE),
  DestinationDesc(Symbols.search, "搜索", app_paths.SEARCH_PAGE),
  DestinationDesc(Symbols.settings, "设置", app_paths.SETTINGS_PAGE),
];

class SideNav extends StatelessWidget {
  const SideNav({super.key});

  @override
  Widget build(BuildContext context) {
    // 安卓端：竖屏使用 Salt Player 风格悬浮卡片抽屉；
    // 横屏 / 平板使用同风格的固定侧栏
    if (Platform.isAndroid) {
      if (MediaQuery.sizeOf(context).width <= 640.0) {
        return const SaltAndroidDrawer();
      }
      return const SaltAndroidSidebar();
    }
    final scheme = Theme.of(context).colorScheme;
    final location = GoRouterState.of(context).uri.path;
    int selected = destinations.indexWhere(
      (desc) =>
          location == desc.desPath || location.startsWith("${desc.desPath}/"),
    );

    /// 当前页面栈顶的下层页面是否就是 [path] 对应的栏目根页面。
    /// 用于从栏目二级页面点击该栏目时优先返回根页面而不是重复入栈。
    bool isPreviousPagePath(GoRouter router, String path) {
      List<RouteMatchBase> matches =
          router.routerDelegate.currentConfiguration.matches;
      while (matches.isNotEmpty && matches.last is ShellRouteMatch) {
        matches = (matches.last as ShellRouteMatch).matches;
      }
      if (matches.length < 2) return false;
      final below = matches[matches.length - 2];
      return below is RouteMatch &&
          !(below is ImperativeRouteMatch && below.matches.isError) &&
          below.matchedLocation == path;
    }

    void onDestinationSelected(int value) {
      final dest = destinations[value];
      final router = GoRouter.of(context);
      final currentPath = GoRouterState.of(context).uri.path;
      final index = app_paths.START_PAGES.indexOf(dest.desPath);
      if (index != -1) AppPreference.instance.startPage = index;

      // 先关闭抽屉（若当前布局使用抽屉），再执行页面导航。
      final scaffold = Scaffold.maybeOf(context);
      if (scaffold?.hasDrawer ?? false) scaffold!.closeDrawer();

      if (currentPath == dest.desPath) {
        // 已在目标栏目根页面，无需重复入栈。
        return;
      }
      if (currentPath.startsWith("${dest.desPath}/")) {
        // 位于目标栏目的二级页面：返回该栏目根页面（如歌曲信息 -> 音乐列表），
        // 避免因与当前高亮栏目相同而直接 return 导致点击无响应。
        if (isPreviousPagePath(router, dest.desPath)) {
          router.pop();
        } else {
          router.go(dest.desPath);
        }
        return;
      }
      router.push(dest.desPath);
    }

    return ResponsiveBuilder(
      builder: (context, screenType) {
        return ListenableBuilder(
          listenable: BackgroundProvider.instance,
          builder: (context, _) {
            // 与音乐列表等页面内容区使用相同的表面色与透明度，
            // 并去掉导航栏自带的圆角，保持整体视觉风格一致。
            // 启用自定义背景时（Pixel 风格）使用半透明表面色，形成毛玻璃侧栏。
            final bgActive = BackgroundProvider.instance.isActive;
            final pixel = isPixelUi;
            // SaltUI：侧边栏使用 subBackground，与页面背景形成层次；启用自定义背景时透出背景
            final navColor = bgActive
                ? (pixel ? scheme.surfaceContainerLow : Colors.transparent)
                : scheme.surfaceContainerLow;
            final baseDrawerTheme = Theme.of(context).drawerTheme;
            final baseNavDrawerTheme = Theme.of(context).navigationDrawerTheme;
            final navTheme = Theme.of(context).copyWith(
              drawerTheme: baseDrawerTheme.copyWith(
                backgroundColor: navColor,
                surfaceTintColor: Colors.transparent,
                shadowColor: Colors.transparent,
                elevation: 0,
                width: pixel ? 240.0 : 220.0,
                shape: pixel
                    ? const RoundedRectangleBorder(
                        borderRadius: BorderRadius.horizontal(
                          right: Radius.circular(24.0),
                        ),
                      )
                    : const RoundedRectangleBorder(),
              ),
              navigationDrawerTheme: pixel
                  ? baseNavDrawerTheme.copyWith(
                      backgroundColor: navColor,
                      surfaceTintColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      tileHeight: 52.0,
                      indicatorShape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(SaltTokens.radiusSmall),
                      ),
                    )
                  : baseNavDrawerTheme.copyWith(
                      backgroundColor: navColor,
                      surfaceTintColor: Colors.transparent,
                      shadowColor: Colors.transparent,
                      elevation: 0,
                      indicatorShape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(SaltTokens.radiusSmall),
                      ),
                      indicatorSize: const Size(186.0, 36.0),
                      tileHeight: 40.0,
                    ),
            );
            // 不再额外包裹同色 ColoredBox，避免与 Drawer/Rail 自身的
            // backgroundColor 叠加导致侧栏颜色比内容区更深。
            return Theme(
              data: navTheme,
              child: switch (screenType) {
                ScreenType.small || ScreenType.large => NavigationDrawer(
                    backgroundColor: navColor,
                    surfaceTintColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    elevation: 0,
                    // 选中项指示器：SaltUI 小圆角高亮底色
                    indicatorShape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
                    ),
                    selectedIndex: selected,
                    onDestinationSelected: onDestinationSelected,
                    children: [
                      if (pixel)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(28.0, 20.0, 16.0, 12.0),
                          child: Text(
                            "Coriander Player",
                            style: TextStyle(
                              fontSize: 22.0,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ...List.generate(
                        destinations.length,
                        (i) => NavigationDrawerDestination(
                          icon: Icon(
                            destinations[i].icon,
                            fill: 0,
                          ),
                          selectedIcon: Icon(
                            destinations[i].icon,
                            fill: pixel ? 1 : 0,
                          ),
                          label: Text(destinations[i].label),
                        ),
                      ),
                    ],
                  ),
                ScreenType.medium => Container(
                    width: 72.0,
                    color: navColor,
                    // 手机横屏等高度较小的场景下可滚动，避免 NavigationRail 溢出
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 8.0),
                      child: Column(
                        children: List.generate(destinations.length, (i) {
                          final isSelected = i == selected;
                          final color = isSelected
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant;
                          final icon = Icon(
                            destinations[i].icon,
                            color: color,
                            fill: isSelected ? 1 : 0,
                            size: pixel ? 24.0 : null,
                          );
                          return InkWell(
                            onTap: () => onDestinationSelected(i),
                            child: SizedBox(
                              height: 56.0,
                              width: 72.0,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (pixel)
                                    Container(
                                      width: 56.0,
                                      height: 32.0,
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? scheme.secondaryContainer
                                            : Colors.transparent,
                                        borderRadius:
                                            BorderRadius.circular(16.0),
                                      ),
                                      alignment: Alignment.center,
                                      child: icon,
                                    )
                                  else
                                    icon,
                                  const SizedBox(height: 2.0),
                                  Text(
                                    destinations[i].label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.0,
                                      color: color,
                                      fontWeight: isSelected
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),
              },
            );
          },
        );
      },
    );
  }
}
