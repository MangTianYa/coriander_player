import 'package:coriander_player/component/scroll_aware_future_builder.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/animated_playing_indicator.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 由[playlist]和[audioIndex]确定audio，而不是直接传入audio，
/// 这是为了实现点击列表项播放乐曲时指定该列表为播放列表。
/// 同时，播放乐曲时也是需要index和playlist来定位audio和设置播放列表。
class AudioTile extends StatelessWidget {
  const AudioTile({
    super.key,
    required this.audioIndex,
    required this.playlist,
    this.focus = false,
    this.leading,
    this.action,
    this.multiSelectController,
  });

  final int audioIndex;
  final List<Audio> playlist;
  final bool focus;
  final Widget? leading;
  final Widget? action;
  final MultiSelectController? multiSelectController;

  /// 安卓端：长按弹出操作底部表单（替代桌面端右键菜单）
  void _showActionsSheet(BuildContext context, Audio audio) {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // 不压暗弹层上方的页面：去掉模态遮罩的黑色半透明
      barrierColor: Colors.transparent,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24.0, 0.0, 24.0, 8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        audio.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 18.0,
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
                for (final artistName in audio.splitedArtists)
                  ListTile(
                    leading: const Icon(Symbols.artist),
                    title: Text(artistName),
                    subtitle: const Text("查看艺术家"),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      final artist =
                          AudioLibrary.instance.artistCollection[artistName];
                      if (artist == null) {
                        showTextOnSnackBar("本地音乐库中没有该艺术家");
                        return;
                      }
                      context.push(
                        app_paths.ARTIST_DETAIL_PAGE,
                        extra: artist,
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(Symbols.album),
                  title: Text(
                    audio.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: const Text("查看专辑"),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    final album =
                        AudioLibrary.instance.albumCollection[audio.album];
                    if (album == null) {
                      showTextOnSnackBar("本地音乐库中没有该专辑");
                      return;
                    }
                    context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
                  },
                ),
                ListTile(
                  leading: const Icon(Symbols.plus_one),
                  title: const Text("下一首播放"),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    PlayService.instance.playbackService.addToNext(audio);
                  },
                ),
                if (multiSelectController != null)
                  ListTile(
                    leading: const Icon(Symbols.select),
                    title: const Text("多选"),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      multiSelectController!.useMultiSelectView(true);
                      multiSelectController!.select(audio);
                    },
                  ),
                ListTile(
                  leading: const Icon(Symbols.queue_music),
                  title: const Text("添加到歌单"),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _showAddToPlaylistSheet(context, audio);
                  },
                ),
                ListTile(
                  leading: const Icon(Symbols.info),
                  title: const Text("详细信息"),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showAddToPlaylistSheet(BuildContext context, Audio audio) {
    final scheme = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      // 不压暗弹层上方的页面：去掉模态遮罩的黑色半透明
      barrierColor: Colors.transparent,
      builder: (sheetContext) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 12.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24.0, 0.0, 24.0, 8.0),
                  child: Text(
                    "添加到歌单",
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 18.0,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (PLAYLISTS.isEmpty)
                  const ListTile(title: Text("还没有歌单，请先在歌单页创建"))
                else
                  for (final playlist in PLAYLISTS)
                    ListTile(
                      leading: const Icon(Symbols.queue_music),
                      title: Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        if (playlist.audios.containsKey(audio.path)) {
                          showTextOnSnackBar("歌曲“${audio.title}”已存在");
                          return;
                        }
                        playlist.audios[audio.path] = audio;
                        showTextOnSnackBar(
                          "成功将“${audio.title}”添加到歌单“${playlist.name}”",
                        );
                      },
                    ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = playlist[audioIndex];
    final playbackService = PlayService.instance.playbackService;

    if (isPixelUi) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3.0),
        child: _buildTile(
          context,
          audio,
          playbackService,
          pixel: true,
          onLongPress: () => _showActionsSheet(context, audio),
        ),
      );
    }

    return MenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        /// artists
        SubmenuButton(
          menuChildren: List.generate(
            audio.splitedArtists.length,
            (i) => MenuItemButton(
              onPressed: () {
                final artist = AudioLibrary
                    .instance.artistCollection[audio.splitedArtists[i]];
                if (artist == null) {
                  showTextOnSnackBar("本地音乐库中没有该艺术家");
                  return;
                }
                context.push(
                  app_paths.ARTIST_DETAIL_PAGE,
                  extra: artist,
                );
              },
              leadingIcon: const Icon(Symbols.artist),
              child: Text(audio.splitedArtists[i]),
            ),
          ),
          child: const Text("艺术家"),
        ),

        /// album
        MenuItemButton(
          onPressed: () {
            final album = AudioLibrary.instance.albumCollection[audio.album];
            if (album == null) {
              showTextOnSnackBar("本地音乐库中没有该专辑");
              return;
            }
            context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
          },
          leadingIcon: const Icon(Symbols.album),
          child: Text(audio.album),
        ),

        /// 下一首播放
        MenuItemButton(
          onPressed: () {
            PlayService.instance.playbackService.addToNext(audio);
          },
          leadingIcon: const Icon(Symbols.plus_one),
          child: const Text("下一首播放"),
        ),

        /// 多选
        if (multiSelectController != null)
          MenuItemButton(
            onPressed: () {
              multiSelectController!.useMultiSelectView(true);
              multiSelectController!.select(audio);
            },
            leadingIcon: const Icon(Symbols.select),
            child: const Text("多选"),
          ),

        /// add to playlist
        SubmenuButton(
          menuChildren: List.generate(
            PLAYLISTS.length,
            (i) => MenuItemButton(
              onPressed: () {
                final added = PLAYLISTS[i].audios.containsKey(audio.path);
                if (added) {
                  showTextOnSnackBar("歌曲“${audio.title}”已存在");
                  return;
                }

                PLAYLISTS[i].audios[audio.path] = audio;
                showTextOnSnackBar(
                  "成功将“${audio.title}”添加到歌单“${PLAYLISTS[i].name}”",
                );
              },
              leadingIcon: const Icon(Symbols.queue_music),
              child: Text(PLAYLISTS[i].name),
            ),
          ),
          child: const Text("添加到歌单"),
        ),

        /// to detail page
        MenuItemButton(
          onPressed: () {
            context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
          },
          leadingIcon: const Icon(Symbols.info),
          child: const Text("详细信息"),
        ),
      ],
      builder: (context, controller, _) {
        return _buildTile(
          context,
          audio,
          playbackService,
          pixel: false,
          menuController: controller,
        );
      },
    );
  }

  Widget _buildTile(
    BuildContext context,
    Audio audio,
    PlaybackService playbackService, {
    required bool pixel,
    MenuController? menuController,
    VoidCallback? onLongPress,
  }) {
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        // 当前正在播放（或暂停在）的乐曲：高亮整行
        final isPlaying = playbackService.nowPlaying?.path == audio.path;
        final isSelected =
            multiSelectController?.selected.contains(audio) ?? false;
        final Color textColor;
        if (pixel && isSelected) {
          textColor = scheme.onSecondaryContainer;
        } else if (pixel && isPlaying) {
          textColor = scheme.onPrimaryContainer;
        } else {
          textColor = focus || isPlaying ? scheme.primary : scheme.onSurface;
        }
        final backgroundColor = isSelected
            ? scheme.secondaryContainer
            : isPlaying
                ? (pixel
                    ? scheme.primaryContainer
                    : scheme.primary.withValues(alpha: 0.10))
                : (pixel ? scheme.surfaceContainerLow : Colors.transparent);
        final radius = pixel ? SaltTokens.radiusMedium : SaltTokens.radiusSmall;
        final coverRadius =
            pixel ? SaltTokens.radiusSmall + 2 : SaltTokens.radiusSmall;
        final coverSize = pixel ? 48.0 : 40.0;
        final placeholder = Icon(
          Symbols.broken_image,
          size: coverSize,
          color: scheme.onSurfaceVariant,
        );
        final deferredPlaceholder = Container(
          width: coverSize,
          height: coverSize,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(coverRadius),
          ),
          child: Icon(
            Symbols.music_note,
            size: 20.0,
            color: scheme.onSurfaceVariant,
          ),
        );

        // 每个列表项自带 Material（而非使用外层共享的 Ink 层）：
        // 背景色与水波纹都在条目本地绘制，滚动时不会触发外层 Material 的
        // 墨迹层整表重绘，也能被 ListView 的逐项 RepaintBoundary 正确隔离。
        return SizedBox(
          height: pixel ? 60.0 : SaltTokens.twoLineItemHeight,
          child: Material(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(radius),
            clipBehavior: Clip.none,
            child: InkWell(
              focusColor: Colors.transparent,
              borderRadius: BorderRadius.circular(radius),
              onTap: () {
                if (menuController?.isOpen ?? false) {
                  menuController!.close();
                  return;
                }

                if (multiSelectController == null ||
                    !multiSelectController!.enableMultiSelectView) {
                  PlayService.instance.playbackService
                      .play(audioIndex, playlist);
                } else {
                  if (multiSelectController!.selected.contains(audio)) {
                    multiSelectController!.unselect(audio);
                  } else {
                    multiSelectController!.select(audio);
                  }
                }
              },
              onLongPress: onLongPress,
              onSecondaryTapDown: menuController == null
                  ? null
                  : (details) {
                      if (multiSelectController?.enableMultiSelectView ==
                          true) {
                        return;
                      }

                      menuController.open(
                          position: details.localPosition.translate(0, -240));
                    },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pixel ? 12.0 : 8.0),
                child: Row(children: [
                  if (leading != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 16.0),
                      child: leading!,
                    ),

                  /// cover
                  ScrollAwareFutureBuilder(
                    key: ValueKey(audio.path),
                    future: () => audio.cover,
                    placeholderBuilder: (_) => deferredPlaceholder,
                    builder: (context, snapshot) {
                      if (snapshot.data == null) {
                        return placeholder;
                      }

                      return ClipRRect(
                        borderRadius: BorderRadius.circular(coverRadius),
                        child: Image(
                          image: snapshot.data!,
                          width: coverSize,
                          height: coverSize,
                          errorBuilder: (_, __, ___) => placeholder,
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 16.0),

                  /// title, artist and album
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          audio.title,
                          style: TextStyle(
                            color: textColor,
                            fontSize: pixel ? 15.0 : 14.0,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          "${audio.artist} - ${audio.album}",
                          style: TextStyle(
                            color: focus || isPlaying
                                ? textColor.withValues(alpha: 0.72)
                                : scheme.onSurfaceVariant,
                            fontSize: 12.0,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (isPlaying) ...[
                    const SizedBox(width: 8.0),
                    StreamBuilder<PlayerState>(
                      stream: playbackService.playerStateStream,
                      initialData: playbackService.playerState,
                      builder: (context, snapshot) => AnimatedPlayingIndicator(
                        playing: snapshot.data == PlayerState.playing,
                        color: scheme.primary,
                        size: 20.0,
                      ),
                    ),
                  ],
                  const SizedBox(width: 8.0),
                  Text(
                    Duration(seconds: audio.duration).toStringHMMSS(),
                    style: TextStyle(
                      color: focus || isPlaying
                          ? textColor
                          : scheme.onSurfaceVariant,
                      fontSize: pixel ? 14.0 : 12.0,
                    ),
                  ),
                  if (action != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8.0),
                      child: action!,
                    ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}
