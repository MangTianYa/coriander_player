import 'dart:io';

import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';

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
            padding: const EdgeInsets.fromLTRB(20.0, 14.0, 64.0, 6.0),
            child: Text(
              "播放列表",
              style: TextStyle(
                color: scheme.onSecondaryContainer,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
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
            : scheme.onSecondaryContainer
                .withValues(alpha: Platform.isAndroid ? 0.78 : 1.0);
        return InkWell(
          borderRadius: BorderRadius.circular(8.0),
          onTap: () {
            playbackService.playIndexOfPlaylist(index);
          },
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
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
                      fontSize: 15,
                      fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                  Text(
                    "${item.artist} - ${item.album}",
                    style: TextStyle(
                      color: isCurrent
                          ? scheme.primary.withValues(alpha: 0.82)
                          : scheme.onSecondaryContainer.withValues(alpha: 0.72),
                      fontSize: 13,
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
