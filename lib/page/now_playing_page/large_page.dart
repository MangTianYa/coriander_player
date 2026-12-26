part of 'page.dart';

/// Windows 桌面端 Mochi Material 3 Expressive 分栏播放页：
/// 左侧为 28dp G2 封面 + 信号路径胶囊 + 进度与 M3 Expressive 播控；
/// 右侧直接通透承载「同步歌词 / 播放队列」，顶部采用 Mochi 分段胶囊切换并支持一键查看信号路径。
class _NowPlayingPage_Large extends StatelessWidget {
  const _NowPlayingPage_Large();

  @override
  Widget build(BuildContext context) {
    const spacer = SizedBox(width: 8.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28.0, 4.0, 28.0, 24.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 左侧：封面 + 元信息 + 进度条 + 播控
          Expanded(
            flex: 5,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Expanded(child: _NowPlayingInfo(showMetaText: false)),
                const SizedBox(height: 12.0),
                const _MochiSignalPathCapsule(),
                const SizedBox(height: 14.0),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12.0),
                  child: _NowPlayingSlider(),
                ),
                const SizedBox(height: 8.0),
                const _NowPlayingMainControls(),
                const SizedBox(height: 14.0),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: const [
                      _NowPlayingShuffleSwitch(),
                      SizedBox(width: 4.0),
                      _NowPlayingPlayModeSwitch(),
                      SizedBox(width: 4.0),
                      _NowPlayingVolDspSlider(),
                      SizedBox(width: 4.0),
                      _ExclusiveModeSwitch(),
                      SizedBox(width: 4.0),
                      _VolumeBalanceSwitch(),
                      SizedBox(width: 4.0),
                      _DesktopLyricSwitch(),
                      SizedBox(width: 4.0),
                      _NowPlayingMoreAction(),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 24.0),
          // 右侧：无底色通透面板（歌词 / 队列分段切换）
          Expanded(
            flex: 6,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12.0, 8.0, 12.0, 10.0),
                  child: ValueListenableBuilder<NowPlayingViewMode>(
                    valueListenable: NOW_PLAYING_VIEW_MODE,
                    builder: (context, value, _) {
                      final selected =
                          value == NowPlayingViewMode.withPlaylist
                              ? NowPlayingViewMode.withPlaylist
                              : NowPlayingViewMode.withLyric;
                      return Row(
                        children: [
                          MochiSegmentedPill<NowPlayingViewMode>(
                            selected: selected,
                            useSecondaryHighlight: true,
                            onSelected: (next) {
                              NOW_PLAYING_VIEW_MODE.value = next;
                              AppPreference.instance.nowPlayingPagePref
                                  .nowPlayingViewMode = next;
                            },
                            items: const [
                              (
                                value: NowPlayingViewMode.withLyric,
                                label: "同步歌词"
                              ),
                              (
                                value: NowPlayingViewMode.withPlaylist,
                                label: "播放队列"
                              ),
                            ],
                          ),
                          const Spacer(),
                          const _NowPlayingBalanceStatus(),
                          spacer,
                          MochiIconButton(
                            tooltip: "查看信号路径",
                            icon: Symbols.graphic_eq,
                            size: 36.0,
                            iconSize: 18.0,
                            onPressed: () => showSignalPathSheet(context),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                Expanded(
                  child: ValueListenableBuilder(
                    valueListenable: NOW_PLAYING_VIEW_MODE,
                    builder: (context, value, _) => AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: switch (value) {
                        NowPlayingViewMode.onlyMain =>
                          const VerticalLyricView(key: ValueKey("lyric")),
                        NowPlayingViewMode.withLyric =>
                          const VerticalLyricView(key: ValueKey("lyric")),
                        NowPlayingViewMode.withPlaylist =>
                          const CurrentPlaylistView(key: ValueKey("queue")),
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
