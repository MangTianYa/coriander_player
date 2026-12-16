// ignore_for_file: camel_case_types

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/responsive_builder.dart';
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
    final scheme = Theme.of(context).colorScheme;
    final location = GoRouterState.of(context).uri.toString();
    int selected = destinations.indexWhere(
      (desc) => location.startsWith(desc.desPath),
    );

    void onDestinationSelected(int value) {
      if (value == selected) return;

      final index = app_paths.START_PAGES.indexOf(destinations[value].desPath);
      if (index != -1) AppPreference.instance.startPage = index;

      context.push(destinations[value].desPath);

      var scaffold = Scaffold.of(context);
      if (scaffold.hasDrawer) scaffold.closeDrawer();
    }

    return ResponsiveBuilder(
      builder: (context, screenType) {
        return ListenableBuilder(
          listenable: BackgroundProvider.instance,
          builder: (context, _) {
            // 与音乐列表等页面内容区使用相同的表面色与透明度，
            // 并去掉导航栏自带的圆角，保持整体视觉风格一致。
            final navColor = backgroundAwareColor(scheme.surface);
            final navTheme = Theme.of(context).copyWith(
              drawerTheme: Theme.of(context).drawerTheme.copyWith(
                    backgroundColor: navColor,
                    surfaceTintColor: Colors.transparent,
                    shadowColor: Colors.transparent,
                    elevation: 0,
                    width: 210.0,
                    shape: const RoundedRectangleBorder(),
                  ),
              navigationDrawerTheme:
                  Theme.of(context).navigationDrawerTheme.copyWith(
                        backgroundColor: navColor,
                        surfaceTintColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        elevation: 0,
                        indicatorShape: const RoundedRectangleBorder(),
                        indicatorSize: const Size(186.0, 40.0),
                        tileHeight: 44.0,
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
                    // 选中项指示器同样取消圆角，与整体直角风格一致
                    indicatorShape: const RoundedRectangleBorder(),
                    selectedIndex: selected,
                    onDestinationSelected: onDestinationSelected,
                    children: List.generate(
                      destinations.length,
                      (i) => NavigationDrawerDestination(
                        icon: Icon(destinations[i].icon),
                        label: Text(destinations[i].label),
                      ),
                    ),
                  ),
                ScreenType.medium => NavigationRail(
                    backgroundColor: navColor,
                    minWidth: 72.0,
                    indicatorShape: const RoundedRectangleBorder(),
                    selectedIndex: selected,
                    onDestinationSelected: onDestinationSelected,
                    destinations: List.generate(
                      destinations.length,
                      (i) => NavigationRailDestination(
                        icon: Icon(destinations[i].icon),
                        label: Text(destinations[i].label),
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
