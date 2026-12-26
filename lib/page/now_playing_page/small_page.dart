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
          NowPlayingViewMode.onlyMain => _MochiNowPlayingMain(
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
    // 安卓竖屏 Mochi 顶部栏：下拉关闭圆钮 + 居中「封面 / 歌词 / 队列」分段胶囊 + 更多圆钮，
    // 下方在封面、歌词与播放列表之间支持点击或左右滑动切换。
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16.0, 2.0, 16.0, 6.0),
          child: Row(
            children: [
              MochiBackButton(
                icon: Symbols.keyboard_arrow_down,
                tooltip: "收起播放页",
                onTap: () {
                  if (context.canPop()) context.pop();
                },
              ),
              Expanded(
                child: Center(
                  child: MochiSegmentedPill<NowPlayingViewMode>(
                    selected: _androidView,
                    onSelected: changeView,
                    items: const [
                      (value: NowPlayingViewMode.withPlaylist, label: "队列"),
                      (value: NowPlayingViewMode.onlyMain, label: "封面"),
                      (value: NowPlayingViewMode.withLyric, label: "歌词"),
                    ],
                  ),
                ),
              ),
              const _NowPlayingMoreAction(),
            ],
          ),
        ),
        const _NowPlayingTitleBar(),
        const SizedBox(height: 2.0),
        Expanded(child: viewsStack),
      ],
    );
  }

  /// 安卓横屏：手机横屏可用高度很小（约 300dp），竖屏的「封面+进度条+控制」纵向排布
  /// 会把封面压没并让进度条压住标题。改为左右分栏：
  /// 左侧为当前视图（封面/歌词/播放列表）并占满高度，右侧为标题、信号路径胶囊、进度与居中播控。
  Widget _buildAndroidLandscape() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16.0, 4.0, 20.0, 6.0),
      child: Row(
        children: [
          Expanded(child: _buildAndroidView(coverOnly: true)),
          const SizedBox(width: 20.0),
          SizedBox(
            width: 344.0,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.0),
                    child: _NowPlayingTitleBar(
                      padding: EdgeInsets.zero,
                      lyricsActive:
                          _androidView == NowPlayingViewMode.withLyric,
                      onLyricsTap: () => changeView(
                        _androidView == NowPlayingViewMode.withLyric
                            ? NowPlayingViewMode.onlyMain
                            : NowPlayingViewMode.withLyric,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6.0),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6.0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _MochiSignalPathCapsule(),
                    ),
                  ),
                  const SizedBox(height: 8.0),
                  const _NowPlayingSlider(),
                  const SizedBox(height: 6.0),
                  const Center(child: _NowPlayingMainControls()),
                  const SizedBox(height: 10.0),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const _NowPlayingPlayModeSwitch(),
                        const _NowPlayingVolDspSlider(),
                        const _MochiBalanceButton(),
                        _NowPlayingPlaylistSwitch(
                          active:
                              _androidView == NowPlayingViewMode.withPlaylist,
                          onTap: () => changeView(
                            _androidView == NowPlayingViewMode.withPlaylist
                                ? NowPlayingViewMode.onlyMain
                                : NowPlayingViewMode.withPlaylist,
                          ),
                        ),
                        const _NowPlayingMoreAction(androidSize: 40.0),
                      ],
                    ),
                  ),
                ],
              ),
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
            // Mochi 底部功能行：带文字标签的统一播放模式胶囊 + 定时 / 音量平衡 / 独占 / 队列
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const _NowPlayingPlayModeSwitch(showLabel: true),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _SleepTimerButton(),
                      const SizedBox(width: 8.0),
                      const _MochiBalanceButton(),
                      const SizedBox(width: 8.0),
                      const _ExclusiveModeSwitch(),
                      const SizedBox(width: 8.0),
                      _NowPlayingPlaylistSwitch(
                        active: _androidView == NowPlayingViewMode.withPlaylist,
                        onTap: () => changeView(
                          _androidView == NowPlayingViewMode.withPlaylist
                              ? NowPlayingViewMode.onlyMain
                              : NowPlayingViewMode.withPlaylist,
                        ),
                      ),
                    ],
                  ),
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
    return MochiIconButton(
      tooltip: active ? "收起播放列表" : "播放列表",
      active: active,
      size: 40.0,
      iconSize: 19.0,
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
