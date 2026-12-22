part of 'page.dart';

class _NowPlayingPage_Small extends StatefulWidget {
  const _NowPlayingPage_Small();

  @override
  State<_NowPlayingPage_Small> createState() => _NowPlayingPage_SmallState();
}

class _NowPlayingPage_SmallState extends State<_NowPlayingPage_Small> {
  static const viewOnlyMain = [
    NowPlayingViewMode.withPlaylist,
    NowPlayingViewMode.onlyMain,
    NowPlayingViewMode.withLyric,
  ];
  static const viewWithLyric = [
    NowPlayingViewMode.onlyMain,
    NowPlayingViewMode.withLyric,
    NowPlayingViewMode.withPlaylist,
  ];
  static const viewWithPlaylist = [
    NowPlayingViewMode.withLyric,
    NowPlayingViewMode.withPlaylist,
    NowPlayingViewMode.onlyMain,
  ];
  late var views =
      switch (AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode) {
    NowPlayingViewMode.onlyMain => viewOnlyMain,
    NowPlayingViewMode.withLyric => viewWithLyric,
    NowPlayingViewMode.withPlaylist => viewWithPlaylist,
  };

  /// 安卓端进入播放页固定从封面页开始，左右滑动在封面 / 歌词 / 播放列表之间切换
  NowPlayingViewMode _androidView = NowPlayingViewMode.onlyMain;

  @override
  void initState() {
    super.initState();
    // 从主页播放栏的播放列表按钮进入时直接显示播放列表视图
    final pending = pendingNowPlayingView;
    if (pending != null) {
      pendingNowPlayingView = null;
      _androidView = pending;
      if (!Platform.isAndroid) {
        views = switch (pending) {
          NowPlayingViewMode.onlyMain => viewOnlyMain,
          NowPlayingViewMode.withLyric => viewWithLyric,
          NowPlayingViewMode.withPlaylist => viewWithPlaylist,
        };
      }
    }
  }

  /// 安卓端视图切换动画的滑动方向：+1 新页从右侧进入，-1 从左侧进入
  int _androidSlideDir = 1;

  /// 安卓端各视图的横向位置：播放列表在左、封面居中、歌词在右
  int _androidViewOrder(NowPlayingViewMode mode) {
    return switch (mode) {
      NowPlayingViewMode.withPlaylist => -1,
      NowPlayingViewMode.onlyMain => 0,
      NowPlayingViewMode.withLyric => 1,
    };
  }

  IconData viewSwitchIcon(NowPlayingViewMode viewMode) {
    return switch (viewMode) {
      NowPlayingViewMode.onlyMain => Symbols.music_note,
      NowPlayingViewMode.withLyric => Symbols.lyrics,
      NowPlayingViewMode.withPlaylist => Symbols.queue_music,
    };
  }

  void changeView(NowPlayingViewMode viewMode) {
    if (Platform.isAndroid) {
      final delta =
          _androidViewOrder(viewMode) - _androidViewOrder(_androidView);
      setState(() {
        if (delta != 0) _androidSlideDir = delta > 0 ? 1 : -1;
        _androidView = viewMode;
      });
    } else {
      late final List<NowPlayingViewMode> desView;
      switch (viewMode) {
        case NowPlayingViewMode.onlyMain:
          desView = viewOnlyMain;
          break;
        case NowPlayingViewMode.withLyric:
          desView = viewWithLyric;
          break;
        case NowPlayingViewMode.withPlaylist:
          desView = viewWithPlaylist;
          break;
      }
      setState(() {
        views = desView;
      });
    }
    NOW_PLAYING_VIEW_MODE.value = viewMode;
    AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode = viewMode;
  }

  double _horizontalDragDx = 0.0;

  /// 安卓端左右滑动切换视图：
  /// 页面顺序为 [播放列表] <- [封面] -> [歌词]，
  /// 即封面页左滑进入歌词页、右滑进入播放列表，反方向滑动返回封面页。
  /// 同时支持快速轻扫（速度）与慢速大幅拖动（位移 >= 22% 屏宽）。
  void _onHorizontalDragStart(DragStartDetails details) {
    _horizontalDragDx = 0.0;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    _horizontalDragDx += details.delta.dx;
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    final dx = _horizontalDragDx;
    _horizontalDragDx = 0.0;
    final width = MediaQuery.sizeOf(context).width;
    final bool swipeRight;
    final bool swipeLeft;
    if (velocity.abs() >= 200.0) {
      swipeRight = velocity > 0;
      swipeLeft = velocity < 0;
    } else if (dx.abs() >= width * 0.22) {
      swipeRight = dx > 0;
      swipeLeft = dx < 0;
    } else {
      return;
    }

    if (swipeRight) {
      // 手指向右滑：封面 -> 播放列表；歌词 -> 封面
      if (_androidView == NowPlayingViewMode.onlyMain) {
        changeView(NowPlayingViewMode.withPlaylist);
      } else if (_androidView == NowPlayingViewMode.withLyric) {
        changeView(NowPlayingViewMode.onlyMain);
      }
    } else if (swipeLeft) {
      // 手指向左滑：封面 -> 歌词；播放列表 -> 封面
      if (_androidView == NowPlayingViewMode.onlyMain) {
        changeView(NowPlayingViewMode.withLyric);
      } else if (_androidView == NowPlayingViewMode.withPlaylist) {
        changeView(NowPlayingViewMode.onlyMain);
      }
    }
  }

  Widget _buildAndroidView({bool coverOnly = false}) {
    final viewsStack = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onHorizontalDragStart,
      onHorizontalDragUpdate: _onHorizontalDragUpdate,
      onHorizontalDragEnd: _onHorizontalDragEnd,
      onHorizontalDragCancel: () => _horizontalDragDx = 0.0,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        transitionBuilder: (child, animation) {
          // 退场页面向相反方向滑出，与进入方向一致
          final outgoing = animation.status == AnimationStatus.reverse;
          final dir = outgoing ? -_androidSlideDir : _androidSlideDir;
          final slide = Tween(
            begin: Offset(0.05 * dir, 0.0),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: slide, child: child),
          );
        },
        child: switch (_androidView) {
          NowPlayingViewMode.onlyMain => _SaltNowPlayingMain(
              key: const ValueKey("cover"),
              coverOnly: coverOnly,
            ),
          NowPlayingViewMode.withLyric =>
            const VerticalLyricView(key: ValueKey("lyric")),
          NowPlayingViewMode.withPlaylist =>
            const CurrentPlaylistView(key: ValueKey("playlist")),
        },
      ),
    );
    if (coverOnly) return viewsStack;
    // 竖屏：顶部固定标题栏（歌名 / 艺术家 + 右上角歌词切换），
    // 下方视图区在封面、歌词与播放列表之间左右滑动切换。
    return Column(
      children: [
        _NowPlayingTitleBar(
          lyricsActive: _androidView == NowPlayingViewMode.withLyric,
          onLyricsTap: () => changeView(
            _androidView == NowPlayingViewMode.withLyric
                ? NowPlayingViewMode.onlyMain
                : NowPlayingViewMode.withLyric,
          ),
        ),
        const SizedBox(height: 2.0),
        Expanded(child: viewsStack),
      ],
    );
  }

  /// 安卓横屏：手机横屏可用高度很小（约 300dp），竖屏的「封面+进度条+控制」纵向排布
  /// 会把封面压没并让进度条压住标题。改为左右分栏：
  /// 左侧为当前视图（封面/歌词/播放列表）并占满高度，右侧为标题、进度与播放控制。
  Widget _buildAndroidLandscape() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 4.0, 16.0, 4.0),
      child: Row(
        children: [
          Expanded(child: _buildAndroidView(coverOnly: true)),
          const SizedBox(width: 16.0),
          SizedBox(
            width: 340.0,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _NowPlayingTitleBar(
                  lyricsActive: _androidView == NowPlayingViewMode.withLyric,
                  onLyricsTap: () => changeView(
                    _androidView == NowPlayingViewMode.withLyric
                        ? NowPlayingViewMode.onlyMain
                        : NowPlayingViewMode.withLyric,
                  ),
                ),
                const SizedBox(height: 2.0),
                const _NowPlayingMetaText(horizontalPadding: 0.0),
                const SizedBox(height: 4.0),
                const _NowPlayingSlider(),
                const SizedBox(height: 2.0),
                const _NowPlayingMainControls(),
                const SizedBox(height: 2.0),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    const _NowPlayingShuffleSwitch(),
                    const _NowPlayingPlayModeSwitch(),
                    const _NowPlayingVolDspSlider(),
                    const _VolumeBalanceSwitch(),
                    _NowPlayingPlaylistSwitch(
                      active: _androidView == NowPlayingViewMode.withPlaylist,
                      onTap: () => changeView(
                        _androidView == NowPlayingViewMode.withPlaylist
                            ? NowPlayingViewMode.onlyMain
                            : NowPlayingViewMode.withPlaylist,
                      ),
                    ),
                    const _NowPlayingMoreAction(),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = Platform.isAndroid;
    final screenSize = MediaQuery.sizeOf(context);
    if (isAndroid && screenSize.width > screenSize.height) {
      return _buildAndroidLandscape();
    }

    return Padding(
      padding: EdgeInsets.only(top: isAndroid ? 4.0 : 16.0, bottom: 12.0),
      child: Column(
        children: [
          Expanded(
            child: isAndroid
                ? _buildAndroidView()
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _NowPlayingSmallViewSwitch(
                        onTap: () => changeView(views[0]),
                        icon: viewSwitchIcon(views[0]),
                      ),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 150),
                          child: switch (views[1]) {
                            NowPlayingViewMode.onlyMain =>
                              const _NowPlayingInfo(),
                            NowPlayingViewMode.withLyric =>
                              const VerticalLyricView(),
                            NowPlayingViewMode.withPlaylist =>
                              const CurrentPlaylistView(),
                          },
                        ),
                      ),
                      _NowPlayingSmallViewSwitch(
                        onTap: () => changeView(views[2]),
                        icon: viewSwitchIcon(views[2]),
                      ),
                    ],
                  ),
          ),
          // 安卓端加大歌词 / 封面区域与进度条之间的间距
          SizedBox(height: isAndroid ? 20.0 : 8.0),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: _NowPlayingSlider(),
          ),
          SizedBox(height: isAndroid ? 10.0 : 8.0),
          const _NowPlayingMainControls(),
          SizedBox(height: isAndroid ? 16.0 : 8.0),
          if (isAndroid)
            // Salt Player 风格底部功能行：播放模式 / 定时 / 音量平衡(含 RG 标签) / 播放列表 / 更多
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const _NowPlayingPlayModeSwitch(),
                  const _SleepTimerButton(),
                  const _SaltBalanceButton(),
                  const _ExclusiveModeSwitch(),
                  _NowPlayingPlaylistSwitch(
                    active: _androidView == NowPlayingViewMode.withPlaylist,
                    onTap: () => changeView(
                      _androidView == NowPlayingViewMode.withPlaylist
                          ? NowPlayingViewMode.onlyMain
                          : NowPlayingViewMode.withPlaylist,
                    ),
                  ),
                  const _NowPlayingMoreAction(),
                ],
              ),
            )
          else
            const Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _NowPlayingShuffleSwitch(),
                _NowPlayingPlayModeSwitch(),
                _NowPlayingVolDspSlider(),
                _ExclusiveModeSwitch(),
                _VolumeBalanceSwitch(),
                _DesktopLyricSwitch(),
                _NowPlayingMoreAction(),
              ],
            )
        ],
      ),
    );
  }
}

/// 底部栏播放列表开关：切换到 / 收起当前播放列表视图
class _NowPlayingPlaylistSwitch extends StatelessWidget {
  const _NowPlayingPlaylistSwitch({required this.active, required this.onTap});

  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SaltIconButton(
      tooltip: active ? "收起播放列表" : "播放列表",
      active: active,
      icon: Platform.isAndroid
          ? Symbols.format_list_bulleted
          : Symbols.queue_music,
      iconFill: active ? 1.0 : 0.0,
      onPressed: onTap,
    );
  }
}

class _NowPlayingSmallViewSwitch extends StatefulWidget {
  const _NowPlayingSmallViewSwitch({required this.onTap, required this.icon});

  final void Function() onTap;
  final IconData icon;

  @override
  State<_NowPlayingSmallViewSwitch> createState() =>
      _NowPlayingSmallViewSwitchState();
}

class _NowPlayingSmallViewSwitchState
    extends State<_NowPlayingSmallViewSwitch> {
  bool visible = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8.0),
      child: SizedBox(
        width: 32,
        child: Material(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
          type: MaterialType.transparency,
          child: Opacity(
            opacity: visible ? 1.0 : 0.0,
            child: InkWell(
              borderRadius: BorderRadius.circular(16.0),
              hoverColor: scheme.onSecondaryContainer.withOpacity(0.08),
              highlightColor: scheme.onSecondaryContainer.withOpacity(0.12),
              splashColor: scheme.onSecondaryContainer.withOpacity(0.12),
              onTap: widget.onTap,
              onHover: (hasEntered) {
                setState(() {
                  visible = hasEntered;
                });
              },
              child: Center(
                child: Icon(
                  widget.icon,
                  color: scheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
