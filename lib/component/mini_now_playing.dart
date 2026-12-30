import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/now_playing_sheet.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Mochi 浮动底部播放条：
/// - Android 手机端：58dp 悬浮胶囊（24dp G2 圆角 + 同心 16dp 封面 + 变形播放键 + 下一曲），
///   支持上滑跟手展开播放页；
/// - Windows 桌面端：76dp 浮动停靠条（26dp G2 圆角 + 48dp 同心封面 + 居中播控/进度 + 右侧音量与展开）。
class MiniNowPlaying extends StatefulWidget {
  const MiniNowPlaying({super.key});

  @override
  State<MiniNowPlaying> createState() => _MiniNowPlayingState();
}

class _MiniNowPlayingState extends State<MiniNowPlaying> {
  double _upDragDistance = 0.0;
  bool _trackingTopSwipe = false;

  double _androidOpenDragDistance = 0.0;
  bool _androidOpening = false;

  static const double _androidOpenExtentFactor = 0.62;
  static const double _androidOpenThreshold = 0.22;
  static const double _androidOpenVelocity = -550.0;

  final playbackService = PlayService.instance.playbackService;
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

  void _openNowPlaying() => context.push(app_paths.NOW_PLAYING_PAGE);

  void _onVerticalDragStart(DragStartDetails details) {
    _upDragDistance = 0.0;
    if (Platform.isAndroid) {
      _androidOpenDragDistance = 0.0;
      _androidOpening = true;
      NowPlayingSheetController.instance.beginOpenDrag(context);
      return;
    }
    _trackingTopSwipe = true;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (Platform.isAndroid) {
      if (!_androidOpening) return;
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
    if (distance > 24.0 || velocity < -250.0) _openNowPlaying();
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
    final isAndroid = Platform.isAndroid;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onVerticalDragStart,
      onVerticalDragUpdate: _onVerticalDragUpdate,
      onVerticalDragEnd: _onVerticalDragEnd,
      onVerticalDragCancel: _onVerticalDragCancel,
      child: RepaintBoundary(
        child: ListenableBuilder(
          listenable: ThemeProvider.instance,
          builder: (context, _) {
            final frosted = ThemeProvider.instance.mochiFrostedGlass;
            return LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                if (maxWidth < 600.0) {
                  if (isAndroid) {
                    return MochiFloatingSurface(
                      radius: 20.0,
                      height: 58.0,
                      frosted: frosted,
                      padding: const EdgeInsets.fromLTRB(9.0, 0.0, 8.0, 0.0),
                      child: const Row(
                        children: [
                          Expanded(
                            child: _NowPlayingInfoSection(compact: true),
                          ),
                          SizedBox(width: 6.0),
                          _PlayPauseButton(compact: true),
                          SizedBox(width: 2.0),
                          _NextButton(compact: true),
                        ],
                      ),
                    );
                  }
                  return MochiFloatingSurface(
                    radius: 24.0,
                    height: 74.0,
                    frosted: frosted,
                    child: const Column(
                      children: [
                        _MiniSeekBar(),
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10.0),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _NowPlayingInfoSection(compact: true),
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

                final showVolumeSlider = maxWidth >= 860;
                final compactWide = maxWidth < 700;
                return MochiFloatingSurface(
                  radius: MochiTokens.sectionCorner,
                  height: 76.0,
                  frosted: frosted,
                  padding: const EdgeInsets.symmetric(horizontal: 14.0),
                  child: Row(
                    children: [
                      const Expanded(
                        flex: 3,
                        child: _NowPlayingInfoSection(),
                      ),
                      Expanded(
                        flex: compactWide ? 5 : 4,
                        child: _NowPlayingCenterControls(compact: compactWide),
                      ),
                      if (showVolumeSlider)
                        const Expanded(
                          flex: 3,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _BottomBarRightControls(showSlider: true),
                          ),
                        )
                      else
                        const Padding(
                          padding: EdgeInsets.only(left: 4.0),
                          child: _BottomBarRightControls(showSlider: false),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _NowPlayingInfoSection extends StatelessWidget {
  const _NowPlayingInfoSection({this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final coverSize = compact ? 42.0 : 48.0;
    final coverRadius = compact ? 15.0 : 14.0;

    return InkWell(
      borderRadius: BorderRadius.circular(18.0),
      onTap: () => context.push(app_paths.NOW_PLAYING_PAGE),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: ListenableBuilder(
          listenable: playbackService,
          builder: (context, _) {
            final nowPlaying = playbackService.nowPlaying;
            final placeholder = Container(
              width: coverSize,
              height: coverSize,
              decoration: ShapeDecoration(
                color: scheme.secondaryContainer,
                shape: MochiTokens.continuousShape(coverRadius),
              ),
              child: Icon(
                Symbols.music_note,
                size: 20.0,
                color: scheme.onSecondaryContainer,
              ),
            );

            return Row(
              children: [
                nowPlaying != null
                    ? (nowPlaying.hasResolvedCover
                        ? (nowPlaying.cachedCover == null
                            ? placeholder
                            : ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(coverRadius),
                                child: Image(
                                  image: nowPlaying.cachedCover!,
                                  width: coverSize,
                                  height: coverSize,
                                  fit: BoxFit.cover,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) => placeholder,
                                ),
                              ))
                        : FutureBuilder(
                            future: nowPlaying.cover,
                            builder: (context, snapshot) =>
                                switch (snapshot.connectionState) {
                              ConnectionState.done => snapshot.data == null
                                  ? placeholder
                                  : ClipRRect(
                                      borderRadius:
                                          BorderRadius.circular(coverRadius),
                                      child: Image(
                                        image: snapshot.data!,
                                        width: coverSize,
                                        height: coverSize,
                                        fit: BoxFit.cover,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, __, ___) =>
                                            placeholder,
                                      ),
                                    ),
                              _ => placeholder,
                            },
                          ))
                    : placeholder,
                const SizedBox(width: 11.0),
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
                          fontSize: compact ? 14.0 : 14.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1.5),
                      Text(
                        nowPlaying != null
                            ? (compact
                                ? nowPlaying.artist
                                : "${nowPlaying.artist} · ${nowPlaying.album}")
                            : "轻点歌曲开始聆听",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11.5,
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
            const SizedBox(width: 4.0),
            _PlayPauseButton(compact: compact),
            const SizedBox(width: 4.0),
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
        constraints: const BoxConstraints.tightFor(width: 34.0, height: 34.0),
        iconSize: 19.0,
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
          PlayMode.forward => Symbols.playlist_play,
          PlayMode.loop => Symbols.repeat,
          PlayMode.singleLoop => Symbols.repeat_one,
        };
        return IconButton(
          tooltip: "播放模式；现在：${switch (playMode) {
            PlayMode.forward => "顺序播放",
            PlayMode.loop => "列表循环",
            PlayMode.singleLoop => "单曲循环",
          }}",
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 34.0, height: 34.0),
          iconSize: 19.0,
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
        constraints: const BoxConstraints.tightFor(width: 36.0, height: 36.0),
        iconSize: 22.0,
        onPressed: playbackService.nowPlaying == null
            ? null
            : playbackService.lastAudio,
        icon: const Icon(Symbols.skip_previous, fill: 1.0),
        color: scheme.onSurface,
      ),
    );
  }
}

class _NextButton extends StatelessWidget {
  const _NextButton({this.compact = false});

  final bool compact;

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
        constraints: BoxConstraints.tightFor(
          width: compact ? 36.0 : 36.0,
          height: compact ? 36.0 : 36.0,
        ),
        iconSize: 22.0,
        onPressed: playbackService.nowPlaying == null
            ? null
            : playbackService.nextAudio,
        icon: const Icon(Symbols.skip_next, fill: 1.0),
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

    return StreamBuilder(
      stream: playbackService.playerStateStream,
      initialData: playbackService.playerState,
      builder: (context, snapshot) {
        final playerState = snapshot.data!;
        final playing = playerState == PlayerState.playing;
        final VoidCallback onTap = switch (playerState) {
          PlayerState.playing => playbackService.pause,
          PlayerState.completed => playbackService.playAgain,
          _ => playbackService.start,
        };

        return MochiMorphPlayButton(
          playing: playing,
          onPressed: onTap,
          size: compact ? 38.0 : 40.0,
          iconSize: compact ? 20.0 : 22.0,
          tooltip: playing ? "暂停" : "播放",
        );
      },
    );
  }
}

class _QueueButton extends StatelessWidget {
  const _QueueButton();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: "播放列表",
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36.0, height: 36.0),
      iconSize: 21.0,
      onPressed: () {
        pendingNowPlayingView = NowPlayingViewMode.withPlaylist;
        context.push(app_paths.NOW_PLAYING_PAGE);
      },
      icon: const Icon(Symbols.format_list_bulleted),
      color: scheme.onSurface,
    );
  }
}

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
                        inactiveTrackColor: MochiTokens.fill(scheme),
                        thumbColor: scheme.primary,
                      ),
                      child: Slider(
                        min: 0.0,
                        max: hasTrack ? length : 1.0,
                        value: value,
                        onChanged: hasTrack
                            ? (v) {
                                setState(() => isDragging = true);
                                drag.value = v;
                              }
                            : null,
                        onChangeEnd: hasTrack
                            ? (v) {
                                final target = v.clamp(0.0, length).toDouble();
                                display.value = target;
                                _lastPos = target;
                                _lastUpdate = DateTime.now();
                                setState(() => isDragging = false);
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
    _positionSub = playbackService.positionStream.listen((pos) {
      if (isDragging) return;
      final now = DateTime.now();
      final jumped = _lastPos < 0 || (pos - _lastPos).abs() > 0.5;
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

  String _fmt(double seconds) {
    final s = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
    final m = s ~/ 60;
    final rem = s % 60;
    return "${m.toString().padLeft(2, '0')}:${rem.toString().padLeft(2, '0')}";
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
            valueListenable: displayPosition,
            builder: (context, rawPos, _) {
              final pos = hasTrack ? rawPos.clamp(0.0, length).toDouble() : 0.0;
              return ValueListenableBuilder<double>(
                valueListenable: dragPosition,
                builder: (context, drag, _) {
                  final value = isDragging && hasTrack
                      ? drag.clamp(0.0, length).toDouble()
                      : pos;
                  return Row(
                    children: [
                      SizedBox(
                        width: 38.0,
                        child: Text(
                          _fmt(value),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 11.0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      Expanded(
                        child: SizedBox(
                          height: 20.0,
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 4.0,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5.5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 11.0,
                              ),
                              activeTrackColor: scheme.primary,
                              inactiveTrackColor: MochiTokens.fill(scheme),
                              thumbColor: scheme.primary,
                            ),
                            child: Slider(
                              min: 0.0,
                              max: hasTrack ? length : 1.0,
                              value: value,
                              onChanged: hasTrack
                                  ? (v) {
                                      setState(() => isDragging = true);
                                      dragPosition.value = v;
                                    }
                                  : null,
                              onChangeEnd: hasTrack
                                  ? (v) {
                                      final target =
                                          v.clamp(0.0, length).toDouble();
                                      displayPosition.value = target;
                                      _lastPos = target;
                                      _lastUpdate = DateTime.now();
                                      setState(() => isDragging = false);
                                      playbackService.seek(target);
                                    }
                                  : null,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 38.0,
                        child: Text(
                          _fmt(hasTrack ? length : 0.0),
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 11.0,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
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

class _BottomBarRightControls extends StatefulWidget {
  const _BottomBarRightControls({required this.showSlider});

  final bool showSlider;

  @override
  State<_BottomBarRightControls> createState() =>
      _BottomBarRightControlsState();
}

class _BottomBarRightControlsState extends State<_BottomBarRightControls> {
  double _lastNonZero = 0.5;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<double>(
      valueListenable: playbackService.volumeDspNotifier,
      builder: (context, vol, _) {
        if (vol > 0.01) _lastNonZero = vol;
        final icon = vol <= 0.001
            ? Symbols.volume_off
            : vol < 0.5
                ? Symbols.volume_down
                : Symbols.volume_up;

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: vol <= 0.001 ? "取消静音" : "静音",
              iconSize: 19.0,
              constraints:
                  const BoxConstraints.tightFor(width: 34.0, height: 34.0),
              padding: EdgeInsets.zero,
              onPressed: () {
                playbackService.setVolumeDsp(
                  vol <= 0.001 ? _lastNonZero : 0.0,
                  save: true,
                );
              },
              icon: Icon(icon, color: scheme.onSurfaceVariant),
            ),
            if (widget.showSlider)
              SizedBox(
                width: 96.0,
                child: SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 4.0,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5.5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 10.0,
                    ),
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor: MochiTokens.fill(scheme),
                    thumbColor: scheme.primary,
                  ),
                  child: Slider(
                    value: vol.clamp(0.0, 1.0),
                    onChanged: (v) => playbackService.setVolumeDsp(v),
                    onChangeEnd: (v) =>
                        playbackService.setVolumeDsp(v, save: true),
                  ),
                ),
              ),
            const SizedBox(width: 4.0),
            const _QueueButton(),
            const SizedBox(width: 4.0),
            MochiIconButton(
              tooltip: "打开正在播放页",
              icon: Symbols.keyboard_arrow_up,
              active: true,
              size: 36.0,
              iconSize: 20.0,
              onPressed: () => context.push(app_paths.NOW_PLAYING_PAGE),
            ),
          ],
        );
      },
    );
  }
}
