import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/now_playing_sheet.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 底部播放栏：歌曲信息、切歌、播放/暂停、播放模式、进度与音量。
class MiniNowPlaying extends StatefulWidget {
  const MiniNowPlaying({super.key});

  @override
  State<MiniNowPlaying> createState() => _MiniNowPlayingState();
}

class _MiniNowPlayingState extends State<MiniNowPlaying> {
  /// 本次竖向拖拽向上累计的距离（像素），用于判断上滑手势（桌面端）
  double _upDragDistance = 0.0;

  /// 上滑是否有效（桌面端整条播放栏均可上滑）
  bool _trackingTopSwipe = false;

  /// 安卓端上滑手势累计位移（向上为正）与拖动状态
  double _androidOpenDragDistance = 0.0;
  bool _androidOpening = false;

  /// 安卓端：拖动多远（占屏幕高度比例）时播放页完全展开
  static const double _androidOpenExtentFactor = 0.62;

  /// 安卓端：只有从播放栏顶部该高度范围内起手的上滑才进入播放页，
  /// 避免在播放按钮 / 歌曲信息等区域竖向滑动时误触发。
  static const double _androidTopSwipeZone = 44.0;

  /// 安卓端：松手时达到该进度（或上滑速度超过 [_androidOpenVelocity]）即展开播放页
  static const double _androidOpenThreshold = 0.24;
  static const double _androidOpenVelocity = -600.0;

  final playbackService = PlayService.instance.playbackService;

  /// 已预热模糊背景的曲目，避免同一首歌重复生成
  Object? _prewarmedTrack;

  @override
  void initState() {
    super.initState();
    playbackService.addListener(_prewarmNowPlayingBackground);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _prewarmNowPlayingBackground());
  }

  @override
  void dispose() {
    playbackService.removeListener(_prewarmNowPlayingBackground);
    super.dispose();
  }

  /// 在主页提前生成播放页的模糊背景纹理，避免上滑进入播放页时
  /// 首帧退回实时全屏高斯模糊造成转场掉帧。
  void _prewarmNowPlayingBackground() {
    if (!mounted || !Platform.isAndroid) return;
    final nowPlaying = playbackService.nowPlaying;
    if (nowPlaying == null || identical(nowPlaying, _prewarmedTrack)) return;
    _prewarmedTrack = nowPlaying;
    nowPlaying.cover.then((provider) {
      if (!mounted || provider == null) return;
      final size = MediaQuery.sizeOf(context);
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final bg = BackgroundProvider.instance;
      CustomBackgroundImage.prewarm(
        image: provider,
        blur: math.max(bg.glassBlur, 36.0),
        size: size,
        dpr: dpr,
      );
    }, onError: (_) {});
  }

  void _openNowPlaying() {
    context.push(app_paths.NOW_PLAYING_PAGE);
  }

  void _onVerticalDragStart(DragStartDetails details) {
    _upDragDistance = 0.0;
    if (Platform.isAndroid) {
      // 安卓：仅播放栏顶部区域起手的上滑才用于拖动展开播放页（跟手 sheet 转场）
      _androidOpenDragDistance = 0.0;
      _androidOpening = details.localPosition.dy <= _androidTopSwipeZone;
      if (_androidOpening) {
        NowPlayingSheetController.instance.beginOpenDrag(context);
      }
      return;
    }
    _trackingTopSwipe = true;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (Platform.isAndroid) {
      if (!_androidOpening) return;
      // 向上滑动时 delta.dy 为负
      _androidOpenDragDistance += -details.delta.dy;
      final extent =
          MediaQuery.sizeOf(context).height * _androidOpenExtentFactor;
      final progress =
          (_androidOpenDragDistance / extent).clamp(0.0, 1.0).toDouble();
      NowPlayingSheetController.instance.updateOpenDrag(progress);
      return;
    }
    if (!_trackingTopSwipe) return;
    _upDragDistance += -details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    if (Platform.isAndroid) {
      if (!_androidOpening) return;
      _androidOpening = false;
      final extent =
          MediaQuery.sizeOf(context).height * _androidOpenExtentFactor;
      final distance = _androidOpenDragDistance;
      _androidOpenDragDistance = 0.0;
      final progress = (distance / extent).clamp(0.0, 1.0).toDouble();
      // 慢速拖过阈值或快速上滑都完成展开，否则回弹收起
      final shouldOpen = distance > 0.0 &&
          (progress >= _androidOpenThreshold ||
              velocity <= _androidOpenVelocity);
      NowPlayingSheetController.instance.endOpenDrag(shouldOpen: shouldOpen);
      return;
    }
    if (!_trackingTopSwipe) return;
    _trackingTopSwipe = false;
    final distance = _upDragDistance;
    _upDragDistance = 0.0;
    // 慢速上滑超过 24 像素，或快速上滑（速度超过阈值）都进入播放页
    final shouldOpen = distance > 24.0 || velocity < -250.0;
    if (shouldOpen) _openNowPlaying();
  }

  void _onVerticalDragCancel() {
    if (Platform.isAndroid) {
      if (_androidOpening) {
        _androidOpening = false;
        _androidOpenDragDistance = 0.0;
        NowPlayingSheetController.instance.endOpenDrag(shouldOpen: false);
      }
      return;
    }
    _trackingTopSwipe = false;
    _upDragDistance = 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isAndroid = Platform.isAndroid;
    // 安卓端手势导航小白条沉浸：播放栏背景延伸到系统导航栏下方，
    // 内部再用底部安全区留白，避免按钮被小白条遮挡。
    final bottomInset = isAndroid ? MediaQuery.paddingOf(context).bottom : 0.0;
    // 启用自定义背景时，主题配色已替换为半透明版本（见 BackgroundProvider）
    // RepaintBoundary 隔离迷你播放栏，进度条每 50ms 刷新时不会连带重绘整页背景
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onVerticalDragStart,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      onVerticalDragEnd: _onVerticalDragEnd,
      onVerticalDragCancel: _onVerticalDragCancel,
      // 播放栏背景保持透明：直接透出页面底色 / 自定义背景图，
      // 不再叠加黑色半透明底色（旧版浅/深色下会显得发黑）
      child: RepaintBoundary(
        child: Material(
          color: Colors.transparent,
          child: DecoratedBox(
            decoration: BoxDecoration(
              // Pixel / 安卓 Salt 风格下迷你播放栏无顶部分割线
              border: isPixelUi
                  ? null
                  : Border(
                      top: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                // 手机竖屏极简播放栏（参考 Salt Player 主页播放控件）：
                // 圆角封面 + 歌名/副标题 + 播放/暂停 + 播放列表按钮
                if (maxWidth < 600.0) {
                  if (!isAndroid) {
                    // 桌面端窄窗口保持原布局：顶部细进度条 +
                    // 封面信息 + 上一曲 / 播放 / 下一曲 / 播放列表
                    return SizedBox(
                      height: 84.0,
                      child: Column(
                        children: [
                          const _MiniSeekBar(),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                  10.0, 0.0, 4.0, 0.0),
                              child: Row(
                                children: const [
                                  Expanded(
                                    child:
                                        _NowPlayingInfoSection(compact: true),
                                  ),
                                  _PreviousButton(),
                                  _PlayPauseButton(compact: true),
                                  _NextButton(),
                                  _QueueButton(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        height: 68.0,
                        child: Padding(
                          padding:
                              const EdgeInsets.fromLTRB(12.0, 0.0, 6.0, 0.0),
                          child: Row(
                            children: const [
                              Expanded(
                                child: _NowPlayingInfoSection(compact: true),
                              ),
                              _PlayPauseButton(compact: true),
                              _QueueButton(),
                            ],
                          ),
                        ),
                      ),
                      // 系统手势导航栏安全区（背景色继续延伸，保持沉浸）
                      SizedBox(height: bottomInset),
                    ],
                  );
                }
                final showVolumeSlider = maxWidth >= 860;
                final compactWide = maxWidth < 700;
                return SizedBox(
                  height: 84.0,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12.0),
                    child: Row(
                      children: [
                        const Expanded(
                          flex: 3,
                          child: _NowPlayingInfoSection(),
                        ),
                        Expanded(
                          flex: compactWide ? 5 : 4,
                          child: _NowPlayingCenterControls(
                            compact: compactWide,
                          ),
                        ),
                        if (showVolumeSlider)
                          const Expanded(
                            flex: 3,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: _BottomBarVolume(showSlider: true),
                            ),
                          )
                        else
                          const Padding(
                            padding: EdgeInsets.only(left: 4.0),
                            child: _BottomBarVolume(showSlider: false),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 左侧：封面、歌曲名、艺术家，点击打开正在播放页。
class _NowPlayingInfoSection extends StatelessWidget {
  const _NowPlayingInfoSection({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final coverSize = 52.0;

    return InkWell(
      borderRadius: BorderRadius.circular(10.0),
      onTap: () => context.push(app_paths.NOW_PLAYING_PAGE),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: 4.0,
          vertical: compact ? 0.0 : 6.0,
        ),
        child: ListenableBuilder(
          listenable: playbackService,
          builder: (context, _) {
            final nowPlaying = playbackService.nowPlaying;
            final placeholder = Icon(
              Symbols.broken_image,
              size: coverSize,
              color: scheme.onSurfaceVariant,
            );

            return Row(
              children: [
                nowPlaying != null
                    ? FutureBuilder(
                        future: nowPlaying.cover,
                        builder: (context, snapshot) =>
                            switch (snapshot.connectionState) {
                          ConnectionState.done => snapshot.data == null
                              ? placeholder
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(10.0),
                                  child: Image(
                                    image: snapshot.data!,
                                    width: coverSize,
                                    height: coverSize,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => placeholder,
                                  ),
                                ),
                          _ => SizedBox(
                              width: coverSize,
                              height: coverSize,
                              child: const Center(
                                child: SizedBox(
                                  width: 20.0,
                                  height: 20.0,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.0,
                                  ),
                                ),
                              ),
                            ),
                        },
                      )
                    : placeholder,
                const SizedBox(width: 12.0),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nowPlaying != null
                            ? nowPlaying.title
                            : "Coriander Player",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: compact ? 16.5 : 15.0,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        nowPlaying != null
                            ? "${nowPlaying.artist} - ${nowPlaying.album}"
                            : "Enjoy music",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: compact ? 12.5 : 12.0,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 中间：播放控制按钮 + 进度条。
class _NowPlayingCenterControls extends StatelessWidget {
  const _NowPlayingCenterControls({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _ShuffleSwitch(),
            const _PreviousButton(),
            _PlayPauseButton(compact: compact),
            const _NextButton(),
            const _PlayModeSwitch(),
          ],
        ),
        const SizedBox(height: 2.0),
        const _BottomBarProgress(),
      ],
    );
  }
}

class _ShuffleSwitch extends StatelessWidget {
  const _ShuffleSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<bool>(
      valueListenable: playbackService.shuffle,
      builder: (context, shuffle, _) => IconButton(
        tooltip: "随机播放；现在：${shuffle ? "启用" : "禁用"}",
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 38.0, height: 38.0),
        iconSize: 20.0,
        onPressed: () => playbackService.useShuffle(!shuffle),
        icon: Icon(shuffle ? Symbols.shuffle_on : Symbols.shuffle),
        color: shuffle ? scheme.primary : scheme.onSurfaceVariant,
      ),
    );
  }
}

class _PlayModeSwitch extends StatelessWidget {
  const _PlayModeSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<PlayMode>(
      valueListenable: playbackService.playMode,
      builder: (context, playMode, _) {
        final icon = switch (playMode) {
          PlayMode.forward => Symbols.repeat,
          PlayMode.loop => Symbols.repeat_on,
          PlayMode.singleLoop => Symbols.repeat_one_on,
        };
        return IconButton(
          tooltip: "播放模式；现在：${switch (playMode) {
            PlayMode.forward => "顺序播放",
            PlayMode.loop => "列表循环",
            PlayMode.singleLoop => "单曲循环",
          }}",
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 38.0, height: 38.0),
          iconSize: 20.0,
          onPressed: () {
            switch (playMode) {
              case PlayMode.forward:
                playbackService.setPlayMode(PlayMode.loop);
                break;
              case PlayMode.loop:
                playbackService.setPlayMode(PlayMode.singleLoop);
                break;
              case PlayMode.singleLoop:
                playbackService.setPlayMode(PlayMode.forward);
                break;
            }
          },
          icon: Icon(icon),
          color: playMode == PlayMode.forward
              ? scheme.onSurfaceVariant
              : scheme.primary,
        );
      },
    );
  }
}

class _PreviousButton extends StatelessWidget {
  const _PreviousButton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) => IconButton(
        tooltip: "上一曲",
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 40.0, height: 40.0),
        iconSize: 24.0,
        onPressed: playbackService.nowPlaying == null
            ? null
            : playbackService.lastAudio,
        icon: const Icon(Symbols.skip_previous),
        color: scheme.onSurface,
      ),
    );
  }
}

class _NextButton extends StatelessWidget {
  const _NextButton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) => IconButton(
        tooltip: "下一曲",
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 40.0, height: 40.0),
        iconSize: 24.0,
        onPressed: playbackService.nowPlaying == null
            ? null
            : playbackService.nextAudio,
        icon: const Icon(Symbols.skip_next),
        color: scheme.onSurface,
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final playbackService = PlayService.instance.playbackService;
    final size = compact ? 40.0 : 44.0;

    return StreamBuilder(
      stream: playbackService.playerStateStream,
      initialData: playbackService.playerState,
      builder: (context, snapshot) {
        final playerState = snapshot.data!;
        late void Function() onTap;
        if (playerState == PlayerState.playing) {
          onTap = playbackService.pause;
        } else if (playerState == PlayerState.completed) {
          onTap = playbackService.playAgain;
        } else {
          onTap = playbackService.start;
        }

        final icon = AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          switchInCurve: Curves.easeOutBack,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: animation,
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: Icon(
            playerState == PlayerState.playing
                ? Symbols.pause
                : Symbols.play_arrow,
            key: ValueKey(playerState == PlayerState.playing),
            fill: 1,
          ),
        );
        if (compact) {
          // Salt Player 极简底栏：纯图标播放键（无圆形底色）
          return IconButton(
            tooltip: playerState == PlayerState.playing ? "暂停" : "播放",
            onPressed: onTap,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(
              width: 46.0,
              height: 46.0,
            ),
            iconSize: 32.0,
            color: Theme.of(context).colorScheme.onSurface,
            icon: icon,
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.0),
          child: IconButton.filled(
            tooltip: playerState == PlayerState.playing ? "暂停" : "播放",
            onPressed: onTap,
            iconSize: 26.0,
            constraints: BoxConstraints.tightFor(width: size, height: size),
            padding: EdgeInsets.zero,
            // PC 端保持圆形播放键；安卓端沿用 SaltUI 的圆角矩形
            style: isPixelUi
                ? null
                : IconButton.styleFrom(shape: const CircleBorder()),
            icon: icon,
          ),
        );
      },
    );
  }
}

/// 播放列表按钮：打开正在播放页的播放列表视图（Salt Player 底栏样式）。
class _QueueButton extends StatelessWidget {
  const _QueueButton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: "播放列表",
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 46.0, height: 46.0),
      iconSize: 25.0,
      onPressed: () {
        // 直接进入正在播放页的播放列表视图
        pendingNowPlayingView = NowPlayingViewMode.withPlaylist;
        context.push(app_paths.NOW_PLAYING_PAGE);
      },
      icon: const Icon(Symbols.format_list_bulleted),
      color: scheme.onSurface,
    );
  }
}

/// 底栏顶部细进度条：无时间文字，可拖动跳转（保持原进度条拖动能力）。
class _MiniSeekBar extends StatefulWidget {
  const _MiniSeekBar();

  @override
  State<_MiniSeekBar> createState() => _MiniSeekBarState();
}

class _MiniSeekBarState extends State<_MiniSeekBar> {
  final display = ValueNotifier<double>(0.0);
  final drag = ValueNotifier<double>(0.0);
  bool isDragging = false;
  StreamSubscription<double>? _positionSub;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastPos = -1;

  @override
  void initState() {
    super.initState();
    final playbackService = PlayService.instance.playbackService;
    display.value = playbackService.position;
    _lastPos = display.value;
    _positionSub = playbackService.positionStream.listen((pos) {
      if (isDragging) return;
      final now = DateTime.now();
      final jumped = _lastPos < 0 || (pos - _lastPos).abs() > 0.5;
      if (jumped || now.difference(_lastUpdate).inMilliseconds >= 250) {
        _lastUpdate = now;
        _lastPos = pos;
        display.value = pos;
      }
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    display.dispose();
    drag.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: playbackService,
        builder: (context, _) {
          final length = playbackService.length;
          final hasTrack = playbackService.nowPlaying != null &&
              length.isFinite &&
              length > 0;
          return ValueListenableBuilder<double>(
            valueListenable: display,
            builder: (context, rawPos, _) {
              final pos = hasTrack ? rawPos.clamp(0.0, length).toDouble() : 0.0;
              return ValueListenableBuilder<double>(
                valueListenable: drag,
                builder: (context, dragValue, _) {
                  final value = isDragging && hasTrack
                      ? dragValue.clamp(0.0, length).toDouble()
                      : pos;
                  return SizedBox(
                    height: 10.0,
                    child: SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 3.0,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 4.0,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 8.0,
                        ),
                        activeTrackColor: scheme.primary,
                        inactiveTrackColor:
                            scheme.onSurfaceVariant.withValues(alpha: 0.24),
                        thumbColor: scheme.primary,
                        overlayColor: scheme.primary.withValues(alpha: 0.12),
                        disabledActiveTrackColor:
                            scheme.onSurfaceVariant.withValues(alpha: 0.35),
                        disabledInactiveTrackColor:
                            scheme.onSurfaceVariant.withValues(alpha: 0.16),
                        disabledThumbColor:
                            scheme.onSurfaceVariant.withValues(alpha: 0.4),
                      ),
                      child: Slider(
                        min: 0.0,
                        max: hasTrack ? length : 1.0,
                        value: value,
                        onChanged: hasTrack
                            ? (v) {
                                setState(() {
                                  isDragging = true;
                                });
                                drag.value = v;
                              }
                            : null,
                        onChangeEnd: hasTrack
                            ? (v) {
                                final target = v.clamp(0.0, length).toDouble();
                                display.value = target;
                                _lastPos = target;
                                _lastUpdate = DateTime.now();
                                setState(() {
                                  isDragging = false;
                                });
                                playbackService.seek(target);
                              }
                            : null,
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

/// 中间下方的进度条与时间。
class _BottomBarProgress extends StatefulWidget {
  const _BottomBarProgress();

  @override
  State<_BottomBarProgress> createState() => _BottomBarProgressState();
}

class _BottomBarProgressState extends State<_BottomBarProgress> {
  final dragPosition = ValueNotifier<double>(0.0);
  final displayPosition = ValueNotifier<double>(0.0);
  bool isDragging = false;
  StreamSubscription<double>? _positionSub;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastPos = -1;

  @override
  void initState() {
    super.initState();
    final playbackService = PlayService.instance.playbackService;
    displayPosition.value = playbackService.position;
    _lastPos = displayPosition.value;
    // 进度条只需约 4Hz 刷新（时间显示精确到秒、滑块视觉平滑）；
    // 避免按播放器 20Hz 的进度流重建界面，持续以 20fps 调度整机渲染帧。
    _positionSub = playbackService.positionStream.listen((pos) {
      final now = DateTime.now();
      final jumped = _lastPos < 0 || (pos - _lastPos).abs() > 1.0;
      if (jumped || now.difference(_lastUpdate).inMilliseconds >= 250) {
        _lastUpdate = now;
        _lastPos = pos;
        displayPosition.value = pos;
      }
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    dragPosition.dispose();
    displayPosition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: playbackService,
        builder: (context, _) {
          return ValueListenableBuilder<double>(
            valueListenable: displayPosition,
            builder: (context, rawPos, _) {
              // 每次重建时重新读取时长，避免切歌后进度条 max 停留在旧值。
              final length = playbackService.length;
              final hasTrack = playbackService.nowPlaying != null &&
                  length.isFinite &&
                  length > 0;
              final pos = hasTrack ? rawPos.clamp(0.0, length).toDouble() : 0.0;
              return ValueListenableBuilder<double>(
                valueListenable: dragPosition,
                builder: (context, drag, _) {
                  final dragClamped = drag.clamp(0.0, length).toDouble();
                  final value = isDragging && hasTrack ? dragClamped : pos;
                  final shown = isDragging && hasTrack ? value : pos;
                  final timeStyle = TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11.0,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  );
                  return SizedBox(
                    height: 22.0,
                    child: Row(
                      children: [
                        Text(
                          Duration(milliseconds: (shown * 1000).toInt())
                              .toStringHMMSS(),
                          style: timeStyle,
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 2.5,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 4.5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 9.0,
                              ),
                              activeTrackColor: scheme.primary,
                              inactiveTrackColor: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.22),
                              thumbColor: scheme.primary,
                              disabledActiveTrackColor: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.4),
                              disabledInactiveTrackColor: scheme
                                  .onSurfaceVariant
                                  .withValues(alpha: 0.16),
                              disabledThumbColor: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.5),
                              overlayColor:
                                  scheme.primary.withValues(alpha: 0.12),
                            ),
                            child: Slider(
                              min: 0.0,
                              max: hasTrack ? length : 1.0,
                              value: value,
                              onChanged: hasTrack
                                  ? (v) {
                                      isDragging = true;
                                      dragPosition.value = v;
                                    }
                                  : null,
                              onChangeEnd: hasTrack
                                  ? (v) {
                                      final target =
                                          v.clamp(0.0, length).toDouble();
                                      // 立即用目标位置刷新显示，避免松手后
                                      // 等待下一帧进度事件期间滑块回弹到旧位置
                                      displayPosition.value = target;
                                      _lastPos = target;
                                      _lastUpdate = DateTime.now();
                                      setState(() {
                                        isDragging = false;
                                      });
                                      playbackService.seek(target);
                                    }
                                  : null,
                            ),
                          ),
                        ),
                        Text(
                          Duration(milliseconds: (length * 1000).toInt())
                              .toStringHMMSS(),
                          style: timeStyle,
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

/// 右侧：音量图标（可静音）+ 音量滑块。
class _BottomBarVolume extends StatefulWidget {
  const _BottomBarVolume({required this.showSlider});

  final bool showSlider;

  @override
  State<_BottomBarVolume> createState() => _BottomBarVolumeState();
}

class _BottomBarVolumeState extends State<_BottomBarVolume> {
  double? _dragValue;
  double _lastNonZero = 1.0;

  @override
  void initState() {
    super.initState();
    final v = PlayService.instance.playbackService.volumeDsp;
    if (v > 0.001) _lastNonZero = v;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<double>(
      valueListenable: playbackService.volumeDspNotifier,
      builder: (context, currentVol, _) {
        final value = (_dragValue ?? currentVol).clamp(0.0, 1.0);
        final icon = value <= 0.001
            ? Symbols.volume_off
            : value < 0.5
                ? Symbols.volume_down
                : Symbols.volume_up;

        final iconButton = IconButton(
          tooltip: value <= 0.001 ? "取消静音" : "静音",
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 36.0, height: 36.0),
          iconSize: 20.0,
          color: scheme.onSurface,
          icon: Icon(icon),
          onPressed: () {
            if (playbackService.volumeDsp > 0.001) {
              _lastNonZero = playbackService.volumeDsp;
              playbackService.setVolumeDsp(0.0, save: true);
            } else {
              playbackService.setVolumeDsp(
                _lastNonZero > 0.001 ? _lastNonZero : 1.0,
                save: true,
              );
            }
            setState(() {
              _dragValue = null;
            });
          },
        );

        if (!widget.showSlider) return iconButton;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconButton,
            SizedBox(
              width: 130.0,
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3.0,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 5.0),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 10.0),
                  activeTrackColor: scheme.primary,
                  inactiveTrackColor:
                      scheme.onSurfaceVariant.withValues(alpha: 0.22),
                  thumbColor: scheme.primary,
                  overlayColor: scheme.primary.withValues(alpha: 0.12),
                ),
                child: Slider(
                  min: 0.0,
                  max: 1.0,
                  value: value,
                  onChanged: (v) {
                    if (v > 0.001) _lastNonZero = v;
                    setState(() {
                      _dragValue = v;
                    });
                    playbackService.setVolumeDsp(v);
                  },
                  onChangeEnd: (v) {
                    if (v > 0.001) _lastNonZero = v;
                    setState(() {
                      _dragValue = null;
                    });
                    playbackService.setVolumeDsp(v, save: true);
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
