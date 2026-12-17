import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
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

    // 启用自定义背景时主题配色已替换为半透明版本，这里直接使用
    return ColoredBox(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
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
    );
  }
}

/// Pixel 风格「速览」微件（At a Glance）：
/// 展示日期、问候语、音乐库概况或当前播放信息。
class PixelAtAGlanceCard extends StatelessWidget {
  const PixelAtAGlanceCard({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final now = DateTime.now();
    const weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    final dateStr = "${now.month}月${now.day}日 ${weekdays[now.weekday - 1]}";
    final hour = now.hour;
    final greeting = hour < 6
        ? "夜深了"
        : hour < 12
            ? "早上好"
            : hour < 14
                ? "中午好"
                : hour < 18
                    ? "下午好"
                    : "晚上好";
    final library = AudioLibrary.instance;
    final totalAudios = library.audioCollection.length;
    final folderCount = library.folders.length;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        final nowPlaying = playbackService.nowPlaying;
        final title = nowPlaying?.title ?? "你的音乐，随时聆听";
        final subtitle = nowPlaying != null
            ? "正在播放 · ${nowPlaying.artist}"
            : "$greeting · $totalAudios 首歌曲 · $folderCount 个文件夹";

        return Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(kPixelCardRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: nowPlaying == null
                ? null
                : () => context.push(app_paths.NOW_PLAYING_PAGE),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20.0, 16.0, 16.0, 16.0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Symbols.calendar_today,
                              size: 15.0,
                              color: scheme.primary,
                              fill: 1,
                            ),
                            const SizedBox(width: 6.0),
                            Text(
                              dateStr,
                              style: TextStyle(
                                color: scheme.primary,
                                fontSize: 13.0,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.2,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8.0),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 20.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12.0),
                  Container(
                    width: 52.0,
                    height: 52.0,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      nowPlaying != null ? Symbols.graphic_eq : Symbols.music_note,
                      color: scheme.onPrimaryContainer,
                      size: 26.0,
                      fill: 1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
