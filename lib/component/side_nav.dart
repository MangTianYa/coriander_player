// ignore_for_file: camel_case_types

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class DestinationDesc {
  final IconData icon;
  final String label;
  final String desPath;
  const DestinationDesc(this.icon, this.label, this.desPath);
}

const destinations = <DestinationDesc>[
  DestinationDesc(Symbols.music_note, "歌曲", app_paths.AUDIOS_PAGE),
  DestinationDesc(Symbols.album, "专辑", app_paths.ALBUMS_PAGE),
  DestinationDesc(Symbols.artist, "艺术家", app_paths.ARTISTS_PAGE),
  DestinationDesc(Symbols.queue_music, "歌单", app_paths.PLAYLISTS_PAGE),
  DestinationDesc(Symbols.folder, "文件夹", app_paths.FOLDERS_PAGE),
  DestinationDesc(Symbols.cloud, "Jellyfin", app_paths.JELLYFIN_PAGE),
  DestinationDesc(Symbols.settings, "设置", app_paths.SETTINGS_PAGE),
];

/// Mochi 常驻导航侧栏（`MochiNavigationRail`）：
/// 宽屏采用同心 `secondaryContainer` 胶囊选中指示块，零硬边框、零重阴影；
/// 窄窗口自动退化为 Mochi 抽屉。
class SideNav extends StatelessWidget {
  const SideNav({super.key, this.asDrawer = false});

  final bool asDrawer;

  bool _isPreviousPagePath(GoRouter router, String path) {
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

  void _navigateTo(BuildContext context, DestinationDesc dest) {
    final router = GoRouter.of(context);
    final currentPath = GoRouterState.of(context).uri.path;
    final index = app_paths.START_PAGES.indexOf(dest.desPath);
    if (index != -1) AppPreference.instance.startPage = index;

    final scaffold = Scaffold.maybeOf(context);
    if (scaffold?.hasDrawer ?? false) scaffold!.closeDrawer();

    if (currentPath == dest.desPath) return;
    if (currentPath.startsWith("${dest.desPath}/")) {
      if (_isPreviousPagePath(router, dest.desPath)) {
        router.pop();
      } else {
        router.go(dest.desPath);
      }
      return;
    }
    router.go(dest.desPath);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final location = GoRouterState.of(context).uri.path;
    final selected = destinations.indexWhere(
      (desc) =>
          location == desc.desPath || location.startsWith("${desc.desPath}/"),
    );

    if (asDrawer) {
      return NavigationDrawer(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        selectedIndex: selected < 0 ? 0 : selected,
        onDestinationSelected: (i) => _navigateTo(context, destinations[i]),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24.0, 20.0, 16.0, 12.0),
            child: Text(
              "Coriander Player",
              style: TextStyle(
                color: scheme.onSurface,
                fontSize: 20.0,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final d in destinations)
            NavigationDrawerDestination(
              icon: Icon(d.icon, fill: 0),
              selectedIcon: Icon(d.icon, fill: 1),
              label: Text(d.label),
            ),
        ],
      );
    }

    // 主入口（前 7 项）+ 底置「设置」入口，对齐 Mochi NavigationRail
    final topItems = destinations.sublist(0, destinations.length - 1);
    final settingsItem = destinations.last;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        return Container(
          width: 88.0,
          color: bgActive ? Colors.transparent : scheme.surface,
          padding: const EdgeInsets.symmetric(vertical: 10.0, horizontal: 6.0),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      for (int i = 0; i < topItems.length; i++)
                        _MochiRailItem(
                          icon: topItems[i].icon,
                          label: topItems[i].label,
                          selected: i == selected,
                          onTap: () => _navigateTo(context, topItems[i]),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6.0),
              _MochiRailItem(
                icon: settingsItem.icon,
                label: settingsItem.label,
                selected: selected == destinations.length - 1,
                onTap: () => _navigateTo(context, settingsItem),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MochiRailItem extends StatelessWidget {
  const _MochiRailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // 自定义背景开启时 secondaryContainer 会被半透明化，此时提升选中胶囊显色度保持清晰可辨
    final pillColor = selected
        ? (scheme.secondaryContainer.a < 0.7
            ? scheme.primary.withValues(alpha: dark ? 0.32 : 0.22)
            : scheme.secondaryContainer)
        : Colors.transparent;
    final fg = selected
        ? (scheme.secondaryContainer.a < 0.7
            ? scheme.primary
            : scheme.onSecondaryContainer)
        : scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(18.0),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 4.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 56.0,
                height: 32.0,
                decoration: BoxDecoration(
                  color: pillColor,
                  borderRadius: BorderRadius.circular(999.0),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 20.0,
                  color: fg,
                  fill: selected ? 1.0 : 0.0,
                ),
              ),
              const SizedBox(height: 3.0),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.0,
                  color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
