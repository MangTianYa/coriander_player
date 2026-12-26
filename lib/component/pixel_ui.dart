import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 是否为移动端触控界面布局。
bool get isPixelUi => Platform.isAndroid;

/// Mochi Material 3 Expressive 大圆角卡片半径。
const double kPixelCardRadius = MochiTokens.cardCorner;

/// Mochi 浮动胶囊底栏（`MochiTabBar`）：
/// 60dp 高度、4 等宽固定槽位 + 单胶囊横向平滑滑动指示器（零跳位）、支持毛玻璃与柔和投影。
class MochiTabBar extends StatefulWidget {
  const MochiTabBar({super.key});

  static const destinations = [
    (icon: Symbols.music_note, label: "歌曲", path: app_paths.AUDIOS_PAGE),
    (icon: Symbols.album, label: "专辑", path: app_paths.ALBUMS_PAGE),
    (icon: Symbols.queue_music, label: "歌单", path: app_paths.PLAYLISTS_PAGE),
    (icon: Symbols.settings, label: "设置", path: app_paths.SETTINGS_PAGE),
  ];

  @override
  State<MochiTabBar> createState() => _MochiTabBarState();
}

class _MochiTabBarState extends State<MochiTabBar> {
  /// 记录上一次有效的主 Tab 索引，以便从非主 Tab（如 Jellyfin）淡出或恢复时位置稳定不乱跳。
  int _lastValidIndex = 0;

  int _selectedIndex(String location) {
    for (int i = 0; i < MochiTabBar.destinations.length; i++) {
      final path = MochiTabBar.destinations[i].path;
      if (location == path || location.startsWith("$path/")) return i;
    }
    // 位于艺术家 / 文件夹 / Jellyfin / 搜索 / 已隐藏歌曲等子入口时，不高亮任何主 Tab
    return -1;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final location = GoRouterState.of(context).uri.path;
    final selected = _selectedIndex(location);
    if (selected >= 0) _lastValidIndex = selected;
    final activeIndex = selected >= 0 ? selected : _lastValidIndex;

    // 自定义背景开启时 secondaryContainer 会被半透明化，使用提亮后的主色胶囊保持清晰可辨
    final translucentBg = scheme.secondaryContainer.a < 0.7;
    final pillColor = translucentBg
        ? scheme.primary.withValues(alpha: dark ? 0.28 : 0.20)
        : scheme.secondaryContainer;
    final activeFg =
        translucentBg ? scheme.primary : scheme.onSecondaryContainer;
    final inactiveFg = scheme.onSurface.withValues(alpha: 0.68);

    return ListenableBuilder(
      listenable: Listenable.merge([
        ThemeProvider.instance,
        BackgroundProvider.instance,
      ]),
      builder: (context, _) {
        final frosted = ThemeProvider.instance.mochiFrostedGlass;
        final bg = BackgroundProvider.instance;
        final bgActive = bg.isActive;
        final sAlpha = bg.surfaceOpacity.clamp(0.15, 1.0);
        // 选中胶囊透明度同步贴合「界面不透明度」，同时保留足够底色确保选中态清晰可辨
        final pillAlpha = (0.20 + 0.36 * sAlpha).clamp(0.22, 0.56);
        final dynamicPillColor = bgActive
            ? scheme.primary.withValues(alpha: dark ? pillAlpha : pillAlpha * 0.78)
            : pillColor;
        return MochiFloatingSurface(
          radius: 20.0,
          height: 60.0,
          frosted: frosted,
          padding: const EdgeInsets.all(5.0),
          child: Stack(
            children: [
              // 120fps 纯位移圆角矩形指示器（TweenAnimationBuilder + FractionalTranslation，
              // 避免每帧触发 Stack/Layout 重排，锁定 8.33ms 帧预算）
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 140),
                    opacity: selected >= 0 ? 1.0 : 0.0,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 1.0 / MochiTabBar.destinations.length,
                        heightFactor: 1.0,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween<double>(end: activeIndex.toDouble()),
                          duration: const Duration(milliseconds: 210),
                          curve: Curves.easeOutCubic,
                          builder: (context, pos, child) =>
                              FractionalTranslation(
                            translation: Offset(pos, 0.0),
                            child: child,
                          ),
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: dynamicPillColor,
                              shape: MochiTokens.continuousShape(
                                MochiTokens.concentricInner(20.0, 5.0),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  for (int i = 0; i < MochiTabBar.destinations.length; i++)
                    Expanded(
                      child: _MochiTabSlot(
                        icon: MochiTabBar.destinations[i].icon,
                        label: MochiTabBar.destinations[i].label,
                        selected: i == selected,
                        activeFg: activeFg,
                        inactiveFg: inactiveFg,
                        onTap: () {
                          final target = MochiTabBar.destinations[i].path;
                          if (location == target) return;
                          final idx = app_paths.START_PAGES.indexOf(target);
                          if (idx != -1) {
                            AppPreference.instance.startPage = idx;
                          }
                          context.go(target);
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MochiTabSlot extends StatelessWidget {
  const _MochiTabSlot({
    required this.icon,
    required this.label,
    required this.selected,
    required this.activeFg,
    required this.inactiveFg,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color activeFg;
  final Color inactiveFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? activeFg : inactiveFg;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              scale: selected ? 1.06 : 1.0,
              child: Icon(
                icon,
                size: 21.0,
                color: fg,
                fill: selected ? 1.0 : 0.0,
              ),
            ),
            const SizedBox(height: 2.0),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              style: TextStyle(
                color: fg,
                fontSize: 11.0,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                height: 1.15,
              ),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 兼容旧引用名：统一指向 [MochiTabBar]。
typedef PixelBottomNavBar = MochiTabBar;
