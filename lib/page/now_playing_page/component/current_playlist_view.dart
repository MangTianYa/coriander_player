import 'dart:io';

import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/play_service/play_queue_logic.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class CurrentPlaylistView extends StatefulWidget {
  const CurrentPlaylistView({super.key});

  @override
  State<CurrentPlaylistView> createState() => _CurrentPlaylistViewState();
}

class _CurrentPlaylistViewState extends State<CurrentPlaylistView> {
  final playbackService = PlayService.instance.playbackService;
  late final ScrollController scrollController;
  String? _lastNowPlayingPath;
  int _lastPlaylistIndex = -1;

  void _scrollToCurrent({bool force = false}) {
    final path = playbackService.nowPlaying?.path;
    final idx = playbackService.playlistIndex;
    if (!force && path == _lastNowPlayingPath && idx == _lastPlaylistIndex) {
      return;
    }
    _lastNowPlayingPath = path;
    _lastPlaylistIndex = idx;
    if (scrollController.hasClients) {
      final maxExtent = scrollController.position.maxScrollExtent;
      final target = (idx * 56.0).clamp(0.0, maxExtent).toDouble();
      scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.fastOutSlowIn,
      );
    }
  }

  void _onPlaybackChanged() => _scrollToCurrent();
  void _onPlaylistChanged() => _scrollToCurrent(force: true);

  @override
  void initState() {
    super.initState();
    _lastNowPlayingPath = playbackService.nowPlaying?.path;
    _lastPlaylistIndex = playbackService.playlistIndex;
    scrollController = ScrollController(
      initialScrollOffset: playbackService.playlistIndex * 56.0,
    );
    playbackService.addListener(_onPlaybackChanged);
    playbackService.playlist.addListener(_onPlaylistChanged);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20.0, 14.0, 20.0, 8.0),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                playbackService.playlist,
                playbackService.playMode,
                playbackService.shuffle,
              ]),
              builder: (context, _) {
                final count = playbackService.playlist.value.length;
                final mode = playbackService.unifiedPlayMode;
                final icon = switch (mode) {
                  UnifiedPlayMode.loop => Symbols.repeat,
                  UnifiedPlayMode.singleLoop => Symbols.repeat_one,
                  UnifiedPlayMode.shuffle => Symbols.shuffle,
                  UnifiedPlayMode.forward => Symbols.playlist_play,
                };
                return Row(
                  children: [
                    Text(
                      "播放列表",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8.0),
                    Text(
                      "$count",
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      borderRadius: BorderRadius.circular(999.0),
                      onTap: () {
                        final next = playbackService.cycleUnifiedPlayMode();
                        showQuickToast(context, "播放模式：${next.label}");
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10.0,
                          vertical: 5.0,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(999.0),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              icon,
                              size: 16.0,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 5.0),
                            Text(
                              mode.label,
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                playbackService.playlist,
                playbackService.shuffle,
              ]),
              builder: (context, _) {
                return ListView.builder(
                  controller: scrollController,
                  itemCount: playbackService.playlist.value.length,
                  itemExtent: 56.0,
                  itemBuilder: (context, index) {
                    return _PlaylistViewItem(index: index);
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    playbackService.removeListener(_onPlaybackChanged);
    playbackService.playlist.removeListener(_onPlaylistChanged);
    scrollController.dispose();
    super.dispose();
  }
}

class _PlaylistViewItem extends StatelessWidget {
  const _PlaylistViewItem({required this.index});

  final int index;

  @override
  Widget build(BuildContext context) {
    final playbackService = PlayService.instance.playbackService;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        final list = playbackService.playlist.value;
        if (index < 0 || index >= list.length) {
          return const SizedBox.shrink();
        }
        final item = list[index];
        final isCurrent = playbackService.playlistIndex == index;
        final primaryColor = isCurrent
            ? scheme.primary
            : scheme.onSurface.withValues(alpha: Platform.isAndroid ? 0.90 : 0.96);
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 2.0),
          child: Material(
            color: isCurrent
                ? scheme.secondaryContainer.withValues(alpha: 0.55)
                : Colors.transparent,
            shape: MochiTokens.continuousShape(14.0),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                playbackService.playIndexOfPlaylist(index);
              },
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12.0, vertical: 4.0),
                child: DefaultTextStyle(
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: primaryColor, fontSize: 14),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        style: TextStyle(
                          color: primaryColor,
                          fontSize: 14.5,
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      Text(
                        "${item.artist} - ${item.album}",
                        style: TextStyle(
                          color: isCurrent
                              ? scheme.primary.withValues(alpha: 0.85)
                              : scheme.onSurfaceVariant,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
