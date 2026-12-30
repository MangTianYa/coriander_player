import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/animated_playing_indicator.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/scroll_aware_future_builder.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/audio_actions_sheet.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 桌面端按需弹出的歌曲右键菜单（仅在用户右键时构建，避免每行急切挂载重型 MenuAnchor 子树导致滚动掉帧）。
Future<void> _showAudioContextMenu(
  BuildContext context,
  Offset globalPosition,
  Audio audio,
  MultiSelectController<Audio>? multiSelectController,
) async {
  final overlay =
      Overlay.maybeOf(context)?.context.findRenderObject() as RenderBox?;
  final overlaySize = overlay?.size ?? MediaQuery.sizeOf(context);
  final position = RelativeRect.fromRect(
    Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
    Offset.zero & overlaySize,
  );

  final items = <PopupMenuEntry<String>>[
    if (audio.splitedArtists.length == 1)
      PopupMenuItem<String>(
        value: 'artist:0',
        child: Row(
          children: [
            const Icon(Symbols.artist, size: 18),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                "艺术家：${audio.splitedArtists.first}",
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      )
    else if (audio.splitedArtists.length > 1)
      const PopupMenuItem<String>(
        value: 'artists',
        child: Row(
          children: [
            Icon(Symbols.artist, size: 18),
            SizedBox(width: 10),
            Text("艺术家..."),
          ],
        ),
      ),
    PopupMenuItem<String>(
      value: 'album',
      child: Row(
        children: [
          const Icon(Symbols.album, size: 18),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              "专辑：${audio.album}",
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ),
    const PopupMenuItem<String>(
      value: 'add_next',
      child: Row(
        children: [
          Icon(Symbols.plus_one, size: 18),
          SizedBox(width: 10),
          Text("下一首播放"),
        ],
      ),
    ),
    if (multiSelectController != null)
      const PopupMenuItem<String>(
        value: 'multi_select',
        child: Row(
          children: [
            Icon(Symbols.select, size: 18),
            SizedBox(width: 10),
            Text("多选"),
          ],
        ),
      ),
    const PopupMenuItem<String>(
      value: 'add_playlist',
      child: Row(
        children: [
          Icon(Symbols.queue_music, size: 18),
          SizedBox(width: 10),
          Text("添加到歌单..."),
        ],
      ),
    ),
    const PopupMenuItem<String>(
      value: 'detail',
      child: Row(
        children: [
          Icon(Symbols.info, size: 18),
          SizedBox(width: 10),
          Text("详细信息"),
        ],
      ),
    ),
  ];

  final selected = await showMenu<String>(
    context: context,
    position: position,
    items: items,
  );
  if (selected == null || !context.mounted) return;

  if (selected == 'artist:0') {
    final artist =
        AudioLibrary.instance.artistCollection[audio.splitedArtists.first];
    if (artist == null) {
      showTextOnSnackBar("本地音乐库中没有该艺术家");
      return;
    }
    context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist);
    return;
  }
  if (selected == 'artists') {
    final chosen = await showMenu<int>(
      context: context,
      position: position,
      items: [
        for (int i = 0; i < audio.splitedArtists.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                const Icon(Symbols.artist, size: 18),
                const SizedBox(width: 10),
                Text(audio.splitedArtists[i]),
              ],
            ),
          ),
      ],
    );
    if (chosen == null || !context.mounted) return;
    final artist =
        AudioLibrary.instance.artistCollection[audio.splitedArtists[chosen]];
    if (artist == null) {
      showTextOnSnackBar("本地音乐库中没有该艺术家");
      return;
    }
    context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist);
    return;
  }
  if (selected == 'album') {
    final album = AudioLibrary.instance.albumCollection[audio.album];
    if (album == null) {
      showTextOnSnackBar("本地音乐库中没有该专辑");
      return;
    }
    context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
    return;
  }
  if (selected == 'add_next') {
    PlayService.instance.playbackService.addToNext(audio);
    return;
  }
  if (selected == 'multi_select' && multiSelectController != null) {
    multiSelectController.useMultiSelectView(true);
    multiSelectController.select(audio);
    return;
  }
  if (selected == 'add_playlist') {
    if (PLAYLISTS.isEmpty) {
      showTextOnSnackBar("当前没有歌单");
      return;
    }
    final chosen = await showMenu<int>(
      context: context,
      position: position,
      items: [
        for (int i = 0; i < PLAYLISTS.length; i++)
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                const Icon(Symbols.queue_music, size: 18),
                const SizedBox(width: 10),
                Text(PLAYLISTS[i].name),
              ],
            ),
          ),
      ],
    );
    if (chosen == null) return;
    final target = PLAYLISTS[chosen];
    if (target.audios.containsKey(audio.path)) {
      showTextOnSnackBar("歌曲“${audio.title}”已存在");
      return;
    }
    target.audios[audio.path] = audio;
    savePlaylists();
    showTextOnSnackBar("成功将“${audio.title}”添加到歌单“${target.name}”");
    return;
  }
  if (selected == 'detail') {
    context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
  }
}

/// 由[playlist]和[audioIndex]确定audio，而不是直接传入audio，
/// 这是为了实现点击列表项播放乐曲时指定该列表为播放列表。
/// 同时，播放乐曲时也是需要index和playlist来定位audio和设置播放列表。
class AudioTile extends StatefulWidget {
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
  final MultiSelectController<Audio>? multiSelectController;

  @override
  State<AudioTile> createState() => _AudioTileState();
}

class _AudioTileState extends State<AudioTile> {
  late final PlaybackService _playbackService =
      PlayService.instance.playbackService;
  bool _isPlaying = false;

  Audio get _audio => widget.playlist[widget.audioIndex];

  @override
  void initState() {
    super.initState();
    _isPlaying = _playbackService.nowPlayingPath.value == _audio.path;
    _playbackService.nowPlayingPath.addListener(_onNowPlayingChanged);
  }

  @override
  void didUpdateWidget(covariant AudioTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _isPlaying = _playbackService.nowPlayingPath.value == _audio.path;
  }

  @override
  void dispose() {
    _playbackService.nowPlayingPath.removeListener(_onNowPlayingChanged);
    super.dispose();
  }

  /// 仅当本行“是否正在播放”状态真正翻转时才触发重建，
  /// 切歌时全屏从重建 ~16 行降至仅重建 2 行（旧播放行 + 新播放行）。
  void _onNowPlayingChanged() {
    final nowPlaying = _playbackService.nowPlayingPath.value == _audio.path;
    if (nowPlaying != _isPlaying) {
      setState(() => _isPlaying = nowPlaying);
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = _audio;
    final pixel = isPixelUi;
    final tile = _buildTile(
      context,
      audio,
      pixel: pixel,
      onLongPress: pixel
          ? () => showMochiAudioActions(
                context,
                audio,
                multiSelectController: widget.multiSelectController,
              )
          : null,
    );

    if (pixel) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3.0),
        child: tile,
      );
    }
    return tile;
  }

  Widget _buildCover(
    Audio audio,
    ColorScheme scheme,
    double coverSize,
    double coverRadius,
  ) {
    final placeholder = Icon(
      Symbols.broken_image,
      size: coverSize,
      color: scheme.onSurfaceVariant,
    );

    // 同步快速路径：封面已解析缓存过时直接同步绘制，彻底消除滚动回收时的占位闪烁与 FutureBuilder 开销
    if (audio.hasResolvedCover) {
      final img = audio.cachedCover;
      if (img == null) return placeholder;
      return ClipRRect(
        borderRadius: BorderRadius.circular(coverRadius),
        child: Image(
          image: img,
          width: coverSize,
          height: coverSize,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => placeholder,
        ),
      );
    }

    final deferredPlaceholder = DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(coverRadius),
      ),
      child: SizedBox(
        width: coverSize,
        height: coverSize,
        child: Icon(
          Symbols.music_note,
          size: 20.0,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    return ScrollAwareFutureBuilder(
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
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => placeholder,
          ),
        );
      },
    );
  }

  Widget _buildTile(
    BuildContext context,
    Audio audio, {
    required bool pixel,
    VoidCallback? onLongPress,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isPlaying = _isPlaying;
    final isSelected =
        widget.multiSelectController?.selected.contains(audio) ?? false;
    final Color textColor;
    if (isSelected || isPlaying) {
      textColor = scheme.onSecondaryContainer;
    } else {
      textColor = widget.focus ? scheme.primary : scheme.onSurface;
    }
    final backgroundColor =
        isSelected || isPlaying ? scheme.secondaryContainer : Colors.transparent;
    final radius = pixel ? MochiTokens.radiusMedium : MochiTokens.radiusSmall;
    final coverRadius = MochiTokens.radiusSmall;
    final coverSize = pixel ? 46.0 : 42.0;

    return SizedBox(
      height: pixel ? 64.0 : MochiTokens.twoLineItemHeight,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.none,
        child: InkWell(
          focusColor: Colors.transparent,
          borderRadius: BorderRadius.circular(radius),
          onTap: () {
            if (widget.multiSelectController == null ||
                !widget.multiSelectController!.enableMultiSelectView) {
              _playbackService.play(widget.audioIndex, widget.playlist);
            } else {
              if (widget.multiSelectController!.selected.contains(audio)) {
                widget.multiSelectController!.unselect(audio);
              } else {
                widget.multiSelectController!.select(audio);
              }
            }
          },
          onLongPress: onLongPress,
          onSecondaryTapDown: pixel
              ? null
              : (details) {
                  if (widget.multiSelectController?.enableMultiSelectView ==
                      true) {
                    return;
                  }
                  _showAudioContextMenu(
                    context,
                    details.globalPosition,
                    audio,
                    widget.multiSelectController,
                  );
                },
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: pixel ? 12.0 : 8.0),
            child: Row(children: [
              if (widget.leading != null)
                Padding(
                  padding: const EdgeInsets.only(right: 16.0),
                  child: widget.leading!,
                ),

              /// cover
              _buildCover(audio, scheme, coverSize, coverRadius),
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
                        color: widget.focus || isPlaying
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
                  stream: _playbackService.playerStateStream,
                  initialData: _playbackService.playerState,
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
                  color: widget.focus || isPlaying
                      ? textColor
                      : scheme.onSurfaceVariant,
                  fontSize: pixel ? 14.0 : 12.0,
                ),
              ),
              if (widget.action != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: widget.action!,
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
