import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/uni_page.dart' show MultiSelectController;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Mochi Material 3 Expressive 底部操作面板（替代旧版 SaltAudioActionsPage）：
/// 32dp 顶部 G2 连续圆角 + 26dp 分组动作卡片。
Future<void> showMochiAudioActions(
  BuildContext context,
  Audio audio, {
  MultiSelectController? multiSelectController,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => _MochiAudioActionsSheet(
      audio: audio,
      parentContext: context,
      multiSelectController: multiSelectController,
    ),
  );
}

/// 弹出「添加到歌单」Mochi 底部面板。
Future<Playlist?> showMochiAddToPlaylistSheet(
  BuildContext context,
  Audio audio,
) {
  return showModalBottomSheet<Playlist>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => _MochiAddToPlaylistSheet(audio: audio),
  );
}

class _MochiAudioActionsSheet extends StatelessWidget {
  const _MochiAudioActionsSheet({
    required this.audio,
    required this.parentContext,
    this.multiSelectController,
  });

  final Audio audio;
  final BuildContext parentContext;
  final MultiSelectController? multiSelectController;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final artists = audio.splitedArtists;

    return Container(
      decoration: ShapeDecoration(
        color: MochiTokens.sheetSurfaceColor(context),
        shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 10.0, bottom: 16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36.0,
                height: 4.0,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999.0),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20.0, 14.0, 20.0, 10.0),
                child: Row(
                  children: [
                    FutureBuilder(
                      future: audio.cover,
                      builder: (ctx, snap) => ClipPath(
                        clipper: ShapeBorderClipper(
                          shape: MochiTokens.continuousShape(14.0),
                        ),
                        child: snap.data != null
                            ? Image(
                                image: snap.data!,
                                width: 48.0,
                                height: 48.0,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                width: 48.0,
                                height: 48.0,
                                color: scheme.secondaryContainer,
                                child: Icon(
                                  Symbols.music_note,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 12.0),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            audio.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 16.0,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2.0),
                          Text(
                            "${audio.artist} · ${audio.album}",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              MochiSection(
                padding: EdgeInsets.zero,
                showDividers: true,
                dividerIndent: 56.0,
                children: [
                  _SheetActionRow(
                    icon: Symbols.playlist_add,
                    title: "下一首播放",
                    onTap: () {
                      Navigator.pop(context);
                      PlayService.instance.playbackService.addToNext(audio);
                      showQuickToast(parentContext, "已添加为下一首播放");
                    },
                  ),
                  _SheetActionRow(
                    icon: Symbols.queue_music,
                    title: "添加到歌单",
                    onTap: () async {
                      Navigator.pop(context);
                      if (!parentContext.mounted) return;
                      await showMochiAddToPlaylistSheet(parentContext, audio);
                    },
                  ),
                  _SheetActionRow(
                    icon: Symbols.album,
                    title: "查看专辑",
                    subtitle: audio.album,
                    onTap: () {
                      Navigator.pop(context);
                      final album =
                          AudioLibrary.instance.albumCollection[audio.album];
                      if (album == null) {
                        showTextOnSnackBar("本地音乐库中没有该专辑");
                        return;
                      }
                      if (parentContext.mounted) {
                        parentContext.push(
                          app_paths.ALBUM_DETAIL_PAGE,
                          extra: album,
                        );
                      }
                    },
                  ),
                  if (artists.isNotEmpty)
                    _SheetActionRow(
                      icon: Symbols.artist,
                      title: "查看艺术家",
                      subtitle: artists.join(" / "),
                      onTap: () {
                        Navigator.pop(context);
                        final artist = AudioLibrary
                            .instance.artistCollection[artists.first];
                        if (artist == null) {
                          showTextOnSnackBar("本地音乐库中没有该艺术家");
                          return;
                        }
                        if (parentContext.mounted) {
                          parentContext.push(
                            app_paths.ARTIST_DETAIL_PAGE,
                            extra: artist,
                          );
                        }
                      },
                    ),
                  if (multiSelectController != null)
                    _SheetActionRow(
                      icon: Symbols.checklist,
                      title: "多选模式",
                      onTap: () {
                        Navigator.pop(context);
                        multiSelectController!.useMultiSelectView(true);
                        multiSelectController!.select(audio);
                      },
                    ),
                  _SheetActionRow(
                    icon: Symbols.info,
                    title: "详细信息",
                    onTap: () {
                      Navigator.pop(context);
                      if (parentContext.mounted) {
                        parentContext.push(
                          app_paths.AUDIO_DETAIL_PAGE,
                          extra: audio,
                        );
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MochiAddToPlaylistSheet extends StatelessWidget {
  const _MochiAddToPlaylistSheet({required this.audio});

  final Audio audio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: ShapeDecoration(
        color: MochiTokens.sheetSurfaceColor(context),
        shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.only(top: 10.0, bottom: 20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36.0,
                height: 4.0,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999.0),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20.0, 14.0, 20.0, 8.0),
                child: Row(
                  children: [
                    Text(
                      "添加到歌单",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 18.0,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (PLAYLISTS.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Text(
                    "暂无自建歌单，请先在歌单页面创建",
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340.0),
                  child: SingleChildScrollView(
                    child: MochiSection(
                      padding: EdgeInsets.zero,
                      showDividers: true,
                      dividerIndent: 56.0,
                      children: [
                        for (final pl in PLAYLISTS)
                          _SheetActionRow(
                            icon: Symbols.queue_music,
                            title: pl.name,
                            subtitle: "${pl.audios.length} 首歌曲",
                            onTap: () {
                              if (pl.audios.containsKey(audio.path)) {
                                showTextOnSnackBar("歌曲“${audio.title}”已存在");
                                Navigator.pop(context);
                                return;
                              }
                              pl.audios[audio.path] = audio;
                              savePlaylists();
                              showTextOnSnackBar(
                                "已添加到歌单“${pl.name}”",
                              );
                              Navigator.pop(context, pl);
                            },
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetActionRow extends StatelessWidget {
  const _SheetActionRow({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 54.0),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
          child: Row(
            children: [
              Icon(icon, size: 22.0, color: scheme.primary),
              const SizedBox(width: 14.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 12.5,
                        ),
                      ),
                  ],
                ),
              ),
              Icon(
                Symbols.chevron_right,
                size: 18.0,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
