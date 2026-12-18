import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/page/uni_page.dart' show MultiSelectController;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 歌曲操作菜单项。
enum SaltAudioAction {
  nextPlay,
  addToPlaylist,
  viewAlbum,
  viewArtist,
  details,
  multiSelect,
}

/// 以全屏不透明二级页面覆盖主页面（自底部滑入 + 预测性返回）打开歌曲操作菜单，
/// 执行所选操作后回到主页面。
Future<void> showSaltAudioActions(
  BuildContext context,
  Audio audio, {
  MultiSelectController? multiSelectController,
}) async {
  final action = await _pushSaltPage<SaltAudioAction>(
    context,
    SaltAudioActionsPage(
      audio: audio,
      showMultiSelect: multiSelectController != null,
    ),
  );
  if (action == null || !context.mounted) return;

  switch (action) {
    case SaltAudioAction.nextPlay:
      PlayService.instance.playbackService.addToNext(audio);
      showTextOnSnackBar("已添加为下一首播放");
      break;
    case SaltAudioAction.addToPlaylist:
      final playlist = await _pushSaltPage<Playlist>(
        context,
        SaltAddToPlaylistPage(audio: audio),
      );
      if (playlist == null) return;
      if (playlist.audios.containsKey(audio.path)) {
        showTextOnSnackBar("歌曲“${audio.title}”已存在");
        return;
      }
      playlist.audios[audio.path] = audio;
      showTextOnSnackBar("成功将“${audio.title}”添加到歌单“${playlist.name}”");
      break;
    case SaltAudioAction.viewAlbum:
      final album = AudioLibrary.instance.albumCollection[audio.album];
      if (album == null) {
        showTextOnSnackBar("本地音乐库中没有该专辑");
        return;
      }
      context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
      break;
    case SaltAudioAction.viewArtist:
      final names = audio.splitedArtists;
      final artist = names.isEmpty
          ? null
          : AudioLibrary.instance.artistCollection[names.first];
      if (artist == null) {
        showTextOnSnackBar("本地音乐库中没有该艺术家");
        return;
      }
      context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist);
      break;
    case SaltAudioAction.details:
      context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
      break;
    case SaltAudioAction.multiSelect:
      multiSelectController?.useMultiSelectView(true);
      multiSelectController?.select(audio);
      break;
  }
}

Future<T?> _pushSaltPage<T>(BuildContext context, Widget page) {
  return Navigator.of(context, rootNavigator: true).push<T>(
    PageRouteBuilder<T>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (routeContext, animation, secondaryAnimation) => page,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final slide = Tween(
          begin: const Offset(0.0, 1.0),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        );
        // 接入 Android 预测性返回：返回手势进行时页面随手指下滑，可取消。
        return PredictiveBackTransition(
          child: SlideTransition(position: slide, child: child),
        );
      },
    ),
  );
}

/// 歌曲操作二级页面：全屏覆盖主页面，收纳下一首播放 / 添加到歌单 /
/// 查看专辑 / 查看艺术家 / 详细信息（可选多选）。
class SaltAudioActionsPage extends StatelessWidget {
  const SaltAudioActionsPage({
    super.key,
    required this.audio,
    this.showMultiSelect = false,
  });

  final Audio audio;
  final bool showMultiSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void select(SaltAudioAction action) => Navigator.of(context).pop(action);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 2.0),
              child: Row(
                children: [
                  _CircleButton(
                    icon: Symbols.arrow_back,
                    tooltip: "返回",
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14.0),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          audio.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 22.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          audio.artist,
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
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(top: 4.0, bottom: 32.0),
                children: [
                  const _SectionTitle("操作"),
                  SaltSection(
                    children: [
                      _ActionTile(
                        icon: Symbols.plus_one,
                        title: "下一首播放",
                        onTap: () => select(SaltAudioAction.nextPlay),
                      ),
                      _ActionTile(
                        icon: Symbols.queue_music,
                        title: "添加到歌单",
                        onTap: () => select(SaltAudioAction.addToPlaylist),
                      ),
                      if (showMultiSelect)
                        _ActionTile(
                          icon: Symbols.select,
                          title: "多选",
                          onTap: () => select(SaltAudioAction.multiSelect),
                        ),
                    ],
                  ),
                  const _SectionTitle("查看"),
                  SaltSection(
                    children: [
                      _ActionTile(
                        icon: Symbols.album,
                        title: "查看专辑",
                        onTap: () => select(SaltAudioAction.viewAlbum),
                      ),
                      _ActionTile(
                        icon: Symbols.artist,
                        title: "查看艺术家",
                        onTap: () => select(SaltAudioAction.viewArtist),
                      ),
                      _ActionTile(
                        icon: Symbols.info,
                        title: "详细信息",
                        onTap: () => select(SaltAudioAction.details),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「添加到歌单」二级页面：全屏覆盖主页面，点选歌单后返回所选歌单。
class SaltAddToPlaylistPage extends StatelessWidget {
  const SaltAddToPlaylistPage({super.key, required this.audio});

  final Audio audio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 2.0),
              child: Row(
                children: [
                  _CircleButton(
                    icon: Symbols.arrow_back,
                    tooltip: "返回",
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14.0),
                  Expanded(
                    child: Text(
                      "添加到歌单",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 22.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PLAYLISTS.isEmpty
                  ? Center(
                      child: Text(
                        "还没有歌单，请先在歌单页创建",
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    )
                  : ListView(
                      padding: const EdgeInsets.only(top: 4.0, bottom: 32.0),
                      children: [
                        const _SectionTitle("选择歌单"),
                        SaltSection(
                          children: [
                            for (final playlist in PLAYLISTS)
                              _ActionTile(
                                icon: Symbols.queue_music,
                                title: playlist.name,
                                onTap: () =>
                                    Navigator.of(context).pop(playlist),
                              ),
                          ],
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20.0, 12.0, 20.0, 0.0),
      child: Text(
        title,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.0,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52.0),
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
        child: Row(
          children: [
            Icon(icon, size: 22.0, color: scheme.onSurfaceVariant),
            const SizedBox(width: 14.0),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: SaltTokens.bodySize,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Icon(
              Symbols.chevron_right,
              size: 20.0,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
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
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 42.0,
            height: 42.0,
            child: Icon(icon, size: 22.0, color: scheme.onSurface),
          ),
        ),
      ),
    );
  }
}
