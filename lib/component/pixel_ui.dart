import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 是否为 Android 端 Material You / Pixel 风格界面。
bool get isPixelUi => Platform.isAndroid;

/// Material You 大圆角卡片半径
const double kPixelCardRadius = 28.0;

/// Pixel 风格底部胶囊导航栏（Material 3 NavigationBar）。
///
/// 仅展示主要入口，文件夹 / Jellyfin / 搜索仍可从抽屉进入。
class PixelBottomNavBar extends StatelessWidget {
  const PixelBottomNavBar({super.key});

  static const destinations = [
    (icon: Symbols.library_music, label: "音乐", path: app_paths.AUDIOS_PAGE),
    (icon: Symbols.artist, label: "艺术家", path: app_paths.ARTISTS_PAGE),
    (icon: Symbols.album, label: "专辑", path: app_paths.ALBUMS_PAGE),
    (icon: Symbols.list, label: "歌单", path: app_paths.PLAYLISTS_PAGE),
    (icon: Symbols.settings, label: "设置", path: app_paths.SETTINGS_PAGE),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final location = GoRouterState.of(context).uri.toString();
    int selected = destinations.indexWhere((d) => location.startsWith(d.path));
    if (selected < 0) selected = 0;

    // 启用自定义背景时主题配色已替换为半透明版本，这里直接使用。
    // 与上方迷你播放栏保持一致：左右 8px 留白、圆角 24 的悬浮卡片，
    // 底部安全区留给系统手势条，让背景图透出。
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8.0, 0.0, 8.0, 4.0),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24.0),
          child: ColoredBox(
            color: scheme.surfaceContainer,
            child: NavigationBar(
              height: 72.0,
              selectedIndex: selected,
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              elevation: 0.0,
              indicatorColor: scheme.secondaryContainer,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (value) {
                if (value == selected) return;
                final index =
                    app_paths.START_PAGES.indexOf(destinations[value].path);
                if (index != -1) AppPreference.instance.startPage = index;
                context.go(destinations[value].path);
              },
              destinations: [
                for (final d in destinations)
                  NavigationDestination(
                    // 主题色图标：选中时填充，未选中为线性
                    icon: Icon(d.icon, fill: 0),
                    selectedIcon: Icon(d.icon, fill: 1),
                    label: d.label,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
