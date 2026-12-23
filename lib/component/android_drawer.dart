import 'dart:ui' as ui;

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 扫描音乐（重建索引）完成后递增，歌曲列表页监听后刷新列表。
final ValueNotifier<int> saltLibraryRefreshTick = ValueNotifier(0);

/// 扫描音乐：更新索引 → 重新载入曲库 → 通知列表刷新。
Future<void> scanMusicLibrary() async {
  try {
    final supportPath = (await getAppDataDir()).path;
    await for (final action in updateIndex(indexPath: supportPath)) {
      LOGGER.i("[update index] ${action.progress}: ${action.message}");
    }
    await AudioLibrary.initFromIndex();
    PlayService.instance.playbackService.startBalanceScan();
    saltLibraryRefreshTick.value++;
    showTextOnSnackBar(
      "音乐库已刷新：${AudioLibrary.instance.audioCollection.length} 首乐曲",
    );
  } catch (err, trace) {
    LOGGER.e("[scan library] $err", stackTrace: trace);
    showTextOnSnackBar("刷新失败：$err");
  }
}

/// Salt Player 风格安卓侧边抽屉：悬浮圆角分组卡片 + 彩色图标。
class SaltAndroidDrawer extends StatelessWidget {
  const SaltAndroidDrawer({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    // 抽屉使用独立的高斯模糊毛玻璃：不跟随全局模糊强度设置，
    // 直接对下方页面内容做 32px 模糊，再叠加较浅的半透明染色，
    // 让背后的页面内容透出柔和的磨砂色彩（深浅模式各一套染色）。
    return Drawer(
      width: 312.0,
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: ClipRect(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 32.0, sigmaY: 32.0),
          child: ColoredBox(
            color: dark
                ? const Color(0xFF141414).withValues(alpha: 0.46)
                : const Color(0xFFF3F3F3).withValues(alpha: 0.56),
            child: const _DrawerBody(inDrawer: true),
          ),
        ),
      ),
    );
  }
}

class _DrawerEntry {
  const _DrawerEntry({
    required this.icon,
    required this.color,
    required this.label,
    this.path,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final String? path;
  final VoidCallback? onTap;
}

class _DrawerGroup extends StatelessWidget {
  const _DrawerGroup({
    required this.items,
    required this.selectedPath,
    required this.onTap,
  });

  final List<_DrawerEntry> items;
  final String selectedPath;
  final void Function(String path) onTap;

  @override
  Widget build(BuildContext context) {
    // 直接铺在毛玻璃抽屉上，不再套深色卡片容器
    return Column(
      children: [
        for (final item in items)
          _DrawerTile(
            item: item,
            selected: item.path != null && selectedPath.startsWith(item.path!),
            onTap: () =>
                item.path != null ? onTap(item.path!) : item.onTap?.call(),
          ),
      ],
    );
  }
}

class _DrawerTile extends StatelessWidget {
  const _DrawerTile({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _DrawerEntry item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.onSurface.withValues(alpha: 0.06)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
      child: InkWell(
        borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
        onTap: onTap,
        child: SizedBox(
          height: 54.0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10.0),
            child: Row(
              children: [
                SizedBox(
                  width: 34.0,
                  height: 34.0,
                  child: Icon(item.icon, size: 22.0, color: item.color),
                ),
                const SizedBox(width: 14.0),
                Text(
                  item.label,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 16.0,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.color,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? "",
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 44.0,
            height: 44.0,
            child: Icon(icon, color: color, size: 22.0),
          ),
        ),
      ),
    );
  }
}

class _PillIcon extends StatelessWidget {
  const _PillIcon({
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? "",
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40.0,
          height: 44.0,
          child: Icon(icon, size: 22.0, color: scheme.primary),
        ),
      ),
    );
  }
}

/// 固定侧栏（安卓横屏 / 平板）：与抽屉相同的分组卡片，不含关闭按钮。
class SaltAndroidSidebar extends StatelessWidget {
  const SaltAndroidSidebar({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF141414) : const Color(0xFFF3F3F3);
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 32.0, sigmaY: 32.0),
        child: ColoredBox(
          color: bg.withValues(alpha: dark ? 0.50 : 0.60),
          child: const SizedBox(
            width: 240.0,
            child: _DrawerBody(inDrawer: false),
          ),
        ),
      ),
    );
  }
}

class _DrawerBody extends StatelessWidget {
  const _DrawerBody({required this.inDrawer});

  final bool inDrawer;

  /// 当前页面栈中紧邻顶部的上一页是否就是 [path] 对应的栏目根页面。
  ///
  /// 例如从「设置」进入「USB 独占模式」后页面栈为 [设置, USB 独占模式]，
  /// 此时上一页就是「设置」；而从「歌曲」直接打开「专辑详情」时栈为
  /// [歌曲, 专辑详情]，上一页并不是「专辑」。
  bool _isPreviousPagePath(GoRouter router, String path) {
    List<RouteMatchBase> matches =
        router.routerDelegate.currentConfiguration.matches;
    while (matches.isNotEmpty && matches.last is ShellRouteMatch) {
      matches = (matches.last as ShellRouteMatch).matches;
    }
    if (matches.length < 2) return false;
    final below = matches[matches.length - 2];
    // 通过 router.push 打开的栏目根页面在 ShellRoute 的 matches 中以
    // ImperativeRouteMatch 存储（其 matchedLocation 即目标 path），
    // 因此只排除匹配出错（matches.isError）的条目，不能一律排除
    // ImperativeRouteMatch，否则正常逐级进入后点抽屉会走 router.go 清空历史栈。
    return below is RouteMatch &&
        !(below is ImperativeRouteMatch && below.matches.isError) &&
        below.matchedLocation == path;
  }

  void _go(BuildContext context, String path) {
    final index = app_paths.START_PAGES.indexOf(path);
    if (index != -1) AppPreference.instance.startPage = index;
    final router = GoRouter.of(context);
    final location = GoRouterState.of(context).uri.path;
    // 先关闭抽屉（局部历史记录出栈，只播放抽屉关闭动画，不会弹出页面）
    if (inDrawer) Navigator.of(context).pop();
    if (location == path) {
      // 已在目标栏目根页面：只关闭抽屉，不再推入重复页面
      return;
    }
    if (location.startsWith("$path/")) {
      // 位于目标栏目下的二级页面：返回上一级栏目根页面，播放返回动画；
      // 若栏目根页面不在页面栈中（例如从其他栏目直接打开详情页），则回到栏目根页面。
      if (_isPreviousPagePath(router, path)) {
        router.pop();
      } else {
        router.go(path);
      }
      return;
    }
    router.push(path);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final selectedPath = GoRouterState.of(context).uri.toString();

    // 整个抽屉内容可上下滑动（矮屏 / 横屏 / 字体放大时也不会被截断）
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14.0, 8.0, 14.0, 12.0),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight:
                    (constraints.maxHeight - 20.0).clamp(0.0, double.infinity),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (inDrawer)
                          _RoundButton(
                            tooltip: "关闭导航栏",
                            icon: Symbols.logout,
                            color: const Color(0xFFFF6B6B),
                            onTap: () => Navigator.of(context).pop(),
                          )
                        else
                          _RoundButton(
                            tooltip: "返回",
                            icon: Symbols.navigate_before,
                            color: scheme.onSurface,
                            onTap: () {
                              if (context.canPop()) context.pop();
                            },
                          ),
                        const SizedBox(width: 12.0),
                        Container(
                          height: 44.0,
                          padding: const EdgeInsets.symmetric(horizontal: 4.0),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _PillIcon(
                                tooltip: dark ? "切换到浅色模式" : "切换到深色模式",
                                icon: dark
                                    ? Symbols.light_mode
                                    : Symbols.dark_mode,
                                onTap: () {
                                  final target =
                                      dark ? ThemeMode.light : ThemeMode.dark;
                                  ThemeProvider.instance.setThemeMode(target);
                                  AppSettings.instance.themeMode = target;
                                  AppSettings.instance.useSystemThemeMode =
                                      false;
                                  AppSettings.instance.saveSettings();
                                },
                              ),
                              _PillIcon(
                                tooltip: "正在播放",
                                icon: Symbols.graphic_eq,
                                onTap: () {
                                  if (inDrawer) Navigator.of(context).pop();
                                  context.push(app_paths.NOW_PLAYING_PAGE);
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14.0),
                    _DrawerGroup(
                      items: const [
                        _DrawerEntry(
                          icon: Symbols.album,
                          color: Color(0xFF2ECC71),
                          label: "歌曲",
                          path: app_paths.AUDIOS_PAGE,
                        ),
                        _DrawerEntry(
                          icon: Symbols.album,
                          color: Color(0xFFE74C3C),
                          label: "专辑",
                          path: app_paths.ALBUMS_PAGE,
                        ),
                        _DrawerEntry(
                          icon: Symbols.mic,
                          color: Color(0xFFF1C40F),
                          label: "艺术家",
                          path: app_paths.ARTISTS_PAGE,
                        ),
                        _DrawerEntry(
                          icon: Symbols.folder,
                          color: Color(0xFF5C6BC0),
                          label: "文件夹",
                          path: app_paths.FOLDERS_PAGE,
                        ),
                        _DrawerEntry(
                          icon: Symbols.queue_music,
                          color: Color(0xFF2196F3),
                          label: "歌单",
                          path: app_paths.PLAYLISTS_PAGE,
                        ),
                      ],
                      selectedPath: selectedPath,
                      onTap: (path) => _go(context, path),
                    ),
                    const SizedBox(height: 12.0),
                    _DrawerGroup(
                      items: [
                        _DrawerEntry(
                          icon: Symbols.dashboard,
                          color: const Color(0xFF7C4DFF),
                          label: "扫描音乐",
                          onTap: () {
                            if (inDrawer) Navigator.of(context).pop();
                            context.push(app_paths.SETTINGS_MEDIA_SOURCES_PAGE);
                          },
                        ),
                        const _DrawerEntry(
                          icon: Symbols.storefront,
                          color: Color(0xFFFF9800),
                          label: "Jellyfin",
                          path: app_paths.JELLYFIN_PAGE,
                        ),
                        const _DrawerEntry(
                          icon: Symbols.search,
                          color: Color(0xFF00BCD4),
                          label: "搜索",
                          path: app_paths.SEARCH_PAGE,
                        ),
                        const _DrawerEntry(
                          icon: Symbols.visibility_off,
                          color: Color(0xFF3DDC84),
                          label: "已隐藏音乐",
                          path: app_paths.HIDDEN_AUDIOS_PAGE,
                        ),
                        const _DrawerEntry(
                          icon: Symbols.settings,
                          color: Color(0xFF4CAF50),
                          label: "设置",
                          path: app_paths.SETTINGS_PAGE,
                        ),
                        _DrawerEntry(
                          icon: Symbols.info,
                          color: const Color(0xFF2196F3),
                          label: "关于",
                          onTap: () {
                            if (inDrawer) Navigator.of(context).pop();
                            showAboutDialog(
                              context: context,
                              applicationName: "Coriander Player",
                              applicationVersion: "v${AppSettings.version}",
                              applicationLegalese: AppSettings.projectUrl,
                            );
                          },
                        ),
                      ],
                      selectedPath: selectedPath,
                      onTap: (path) => _go(context, path),
                    ),
                    const Spacer(),
                    const SizedBox(height: 8.0),
                    Padding(
                      padding: const EdgeInsets.only(left: 8.0, bottom: 4.0),
                      child: Text(
                        inDrawer
                            ? "Coriander Player  v${AppSettings.version}"
                            : "v${AppSettings.version}",
                        style: TextStyle(
                          fontSize: inDrawer ? 12.0 : 11.0,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
