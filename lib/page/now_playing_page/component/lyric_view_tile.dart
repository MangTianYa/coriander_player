import 'dart:async';
import 'dart:math';

import 'package:coriander_player/app_lifecycle.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_controls.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 歌词行（含间奏圆点）主行切换时的透明度过渡时长
const kLyricTransitionDuration = Duration(milliseconds: 300);

class LyricViewTile extends StatelessWidget {
  const LyricViewTile(
      {super.key, required this.line, required this.opacity, this.onTap});

  final LyricLine line;
  final double opacity;
  final void Function()? onTap;

  @override
  Widget build(BuildContext context) {
    final lyricViewController = context.watch<LyricViewController>();
    return Align(
      alignment: switch (lyricViewController.lyricTextAlign) {
        LyricTextAlign.left => Alignment.centerLeft,
        LyricTextAlign.center => Alignment.center,
        LyricTextAlign.right => Alignment.centerRight,
      },
      child: AnimatedOpacity(
        opacity: opacity,
        duration: kLyricTransitionDuration,
        curve: Curves.fastOutSlowIn,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12.0),
          child: line is SyncLyricLine
              ? _SyncLineContent(
                  syncLine: line as SyncLyricLine,
                  isMainLine: opacity == 1.0,
                )
              : _LrcLineContent(
                  lrcLine: line as LrcLine,
                  isMainLine: opacity == 1.0,
                ),
        ),
      ),
    );
  }
}

class _SyncLineContent extends StatelessWidget {
  const _SyncLineContent({required this.syncLine, required this.isMainLine});

  final SyncLyricLine syncLine;
  final bool isMainLine;

  @override
  Widget build(BuildContext context) {
    if (syncLine.words.isEmpty) {
      if (syncLine.length > const Duration(seconds: 5)) {
        return LyricTransitionSlot(syncLine: syncLine, active: isMainLine);
      } else {
        return const SizedBox.shrink();
      }
    }

    final scheme = Theme.of(context).colorScheme;
    final lyricViewController = context.watch<LyricViewController>();

    final lyricFontSize = lyricViewController.lyricFontSize;
    final translationFontSize = lyricViewController.translationFontSize;
    final alignment = lyricViewController.lyricTextAlign;

    if (!isMainLine) {
      if (syncLine.words.isEmpty) {
        return const SizedBox.shrink();
      }

      final List<Text> contents = [
        buildPrimaryText(syncLine.content, scheme, alignment, lyricFontSize),
      ];
      if (syncLine.translation != null) {
        contents.add(buildSecondaryText(
          syncLine.translation!,
          scheme,
          alignment,
          translationFontSize,
        ));
      }

      return Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: switch (alignment) {
            LyricTextAlign.left => CrossAxisAlignment.start,
            LyricTextAlign.center => CrossAxisAlignment.center,
            LyricTextAlign.right => CrossAxisAlignment.end,
          },
          children: contents,
        ),
      );
    }

    final List<Widget> contents = [
      StreamBuilder(
        stream: PlayService.instance.playbackService.positionStream,
        builder: (context, snapshot) {
          final posInMs = (snapshot.data ?? 0) * 1000;
          // 逐词渲染使用 Wrap 排布：换行按词边界进行，避免 WidgetSpan 在
          // 窄屏上出现字距异常或与翻译行错位。
          return SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: switch (alignment) {
                LyricTextAlign.left => WrapAlignment.start,
                LyricTextAlign.center => WrapAlignment.center,
                LyricTextAlign.right => WrapAlignment.end,
              },
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final word in syncLine.words)
                  ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) {
                      final posFromWordStart = max(
                        posInMs - word.start.inMilliseconds,
                        0,
                      );
                      final progress = word.length.inMilliseconds <= 0
                          ? 1.0
                          : min(
                              posFromWordStart / word.length.inMilliseconds,
                              1.0,
                            );
                      return LinearGradient(
                        colors: [
                          scheme.primary,
                          scheme.primary,
                          scheme.primary.withOpacity(0.42),
                          scheme.primary.withOpacity(0.42),
                        ],
                        stops: [0, progress, progress, 1],
                      ).createShader(bounds);
                    },
                    child: Text(
                      word.content,
                      style: TextStyle(
                        color: scheme.primary,
                        fontSize: lyricFontSize,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      )
    ];
    if (syncLine.translation != null) {
      contents.add(buildSecondaryText(
        syncLine.translation!,
        scheme,
        alignment,
        translationFontSize,
      ));
    }
    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Column(
        crossAxisAlignment: switch (alignment) {
          LyricTextAlign.left => CrossAxisAlignment.start,
          LyricTextAlign.center => CrossAxisAlignment.center,
          LyricTextAlign.right => CrossAxisAlignment.end,
        },
        children: contents,
      ),
    );
  }

  Text buildPrimaryText(
    String text,
    ColorScheme scheme,
    LyricTextAlign align,
    double fontSize,
  ) {
    return Text(
      text,
      textAlign: switch (align) {
        LyricTextAlign.left => TextAlign.left,
        LyricTextAlign.center => TextAlign.center,
        LyricTextAlign.right => TextAlign.right,
      },
      style: TextStyle(
        color: isMainLine ? scheme.primary : scheme.onSurface,
        fontSize: fontSize,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Text buildSecondaryText(
    String text,
    ColorScheme scheme,
    LyricTextAlign align,
    double fontSize,
  ) {
    return Text(
      text,
      textAlign: switch (align) {
        LyricTextAlign.left => TextAlign.left,
        LyricTextAlign.center => TextAlign.center,
        LyricTextAlign.right => TextAlign.right,
      },
      style: TextStyle(
        color: isMainLine
            ? scheme.onSurface.withValues(alpha: 0.80)
            : scheme.onSurfaceVariant.withValues(alpha: 0.85),
        fontSize: fontSize,
      ),
    );
  }
}

class _LrcLineContent extends StatelessWidget {
  const _LrcLineContent({required this.lrcLine, required this.isMainLine});

  final LrcLine lrcLine;
  final bool isMainLine;

  @override
  Widget build(BuildContext context) {
    if (lrcLine.isBlank) {
      if (lrcLine.length > const Duration(seconds: 5)) {
        return LyricTransitionSlot(lrcLine: lrcLine, active: isMainLine);
      } else {
        return const SizedBox.shrink();
      }
    }

    final scheme = Theme.of(context).colorScheme;
    final lyricViewController = context.watch<LyricViewController>();

    final lyricFontSize = lyricViewController.lyricFontSize;
    final translationFontSize = lyricViewController.translationFontSize;
    final alignment = lyricViewController.lyricTextAlign;

    final splited = lrcLine.content.split("┃");
    final List<Text> contents = [
      buildPrimaryText(splited.first, scheme, alignment, lyricFontSize),
    ];
    for (var i = 1; i < splited.length; i++) {
      contents.add(buildSecondaryText(
        splited[i],
        scheme,
        alignment,
        translationFontSize,
      ));
    }

    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Column(
        crossAxisAlignment: switch (alignment) {
          LyricTextAlign.left => CrossAxisAlignment.start,
          LyricTextAlign.center => CrossAxisAlignment.center,
          LyricTextAlign.right => CrossAxisAlignment.end,
        },
        children: contents,
      ),
    );
  }

  Text buildPrimaryText(
    String text,
    ColorScheme scheme,
    LyricTextAlign align,
    double fontSize,
  ) {
    return Text(
      text,
      textAlign: switch (align) {
        LyricTextAlign.left => TextAlign.left,
        LyricTextAlign.center => TextAlign.center,
        LyricTextAlign.right => TextAlign.right,
      },
      style: TextStyle(
        color: isMainLine ? scheme.primary : scheme.onSurface,
        fontSize: fontSize,
        fontWeight: FontWeight.bold,
      ),
    );
  }

  Text buildSecondaryText(
    String text,
    ColorScheme scheme,
    LyricTextAlign align,
    double fontSize,
  ) {
    return Text(
      text,
      textAlign: switch (align) {
        LyricTextAlign.left => TextAlign.left,
        LyricTextAlign.center => TextAlign.center,
        LyricTextAlign.right => TextAlign.right,
      },
      style: TextStyle(
        color: isMainLine
            ? scheme.onSurface.withValues(alpha: 0.80)
            : scheme.onSurfaceVariant.withValues(alpha: 0.85),
        fontSize: fontSize,
      ),
    );
  }
}

/// 歌词间奏占位：当前行时三个圆点随播放进度依次点亮；切到下一句歌词后
/// 圆点保留为暗色的三个点（由外层透明度动画统一压暗），不会突然消失。
/// lrcLine 和 syncLine 必须有且只有一个不为空
class LyricTransitionSlot extends StatefulWidget {
  const LyricTransitionSlot({
    super.key,
    this.lrcLine,
    this.syncLine,
    required this.active,
  });

  final LrcLine? lrcLine;
  final SyncLyricLine? syncLine;
  final bool active;

  @override
  State<LyricTransitionSlot> createState() => _LyricTransitionSlotState();
}

class _LyricTransitionSlotState extends State<LyricTransitionSlot> {
  LyricTransitionTileController? _dotsController;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _startDots();
    }
  }

  void _startDots() {
    _dotsController?.dispose();
    _dotsController = LyricTransitionTileController(
      widget.lrcLine,
      widget.syncLine,
    );
  }

  @override
  void didUpdateWidget(covariant LyricTransitionSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      _startDots();
    } else {
      // 停止进度更新，圆点保留当前点亮状态作为暗色占位
      _dotsController?.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final dotsController = _dotsController;
    if (!widget.active || dotsController == null) {
      // 非当前行：保留静态的三个点（亮度由外层 AnimatedOpacity 统一压暗）
      return const LyricTransitionTile(progress: 1.0);
    }
    return ListenableBuilder(
      listenable: dotsController,
      builder: (context, _) => LyricTransitionTile(
        progress: dotsController.progress,
        sizeFactor: dotsController.sizeFactor,
      ),
    );
  }

  @override
  void dispose() {
    _dotsController?.dispose();
    super.dispose();
  }
}

/// 间奏三个圆点的画面，由 [LyricTransitionSlot] 控制进度与缩放动画
class LyricTransitionTile extends StatelessWidget {
  const LyricTransitionTile({
    super.key,
    required this.progress,
    this.sizeFactor = 0.0,
  });

  final double progress;
  final double sizeFactor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      height: 40.0,
      width: 80.0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
        child: CustomPaint(
          painter: LyricTransitionPainter(
            scheme,
            progress: progress,
            sizeFactor: sizeFactor,
          ),
        ),
      ),
    );
  }
}

class LyricTransitionPainter extends CustomPainter {
  final ColorScheme scheme;
  final double progress;
  final double sizeFactor;

  final Paint circlePaint1 = Paint();
  final Paint circlePaint2 = Paint();
  final Paint circlePaint3 = Paint();

  final double radius = 6;

  LyricTransitionPainter(
    this.scheme, {
    required this.progress,
    required this.sizeFactor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 起始亮度与暗色占位的 0.32 对齐，点亮过程连续不突兀
    circlePaint1.color = scheme.onSecondaryContainer.withOpacity(
      0.32 + min(progress * 3, 1) * 0.68,
    );
    circlePaint2.color = scheme.onSecondaryContainer.withOpacity(
      0.32 + min(max(progress - 1 / 3, 0) * 3, 1) * 0.68,
    );
    circlePaint3.color = scheme.onSecondaryContainer.withOpacity(
      0.32 + min(max(progress - 2 / 3, 0) * 3, 1) * 0.68,
    );

    final rWithFactor = radius + sizeFactor;
    final c1 = Offset(rWithFactor, 8);
    final c2 = Offset(4 * rWithFactor, 8);
    final c3 = Offset(7 * rWithFactor, 8);

    canvas.drawCircle(c1, rWithFactor, circlePaint1);
    canvas.drawCircle(c2, rWithFactor, circlePaint2);
    canvas.drawCircle(c3, rWithFactor, circlePaint3);
  }

  @override
  bool shouldRepaint(LyricTransitionPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.sizeFactor != sizeFactor ||
        oldDelegate.scheme != scheme;
  }

  @override
  bool shouldRebuildSemantics(LyricTransitionPainter oldDelegate) => false;
}

class LyricTransitionTileController extends ChangeNotifier {
  final LrcLine? lrcLine;
  final SyncLyricLine? syncLine;

  final playbackService = PlayService.instance.playbackService;

  double progress = 0;
  late final StreamSubscription positionStreamSub;

  double sizeFactor = 0;
  double k = 1;

  /// 圆点缩放动画的刷新间隔（约 20fps）：用低频定时器代替每帧触发的 Ticker，
  /// 避免以屏幕刷新率（60/120fps）持续调度整机渲染帧。
  static const _frameInterval = Duration(milliseconds: 50);
  static const _unfocusedFrameInterval = Duration(milliseconds: 150);

  /// 单程（0→1 或 1→0）时长 3 秒，与原来 180 帧 @60fps 的观感一致。
  static const _halfCycleSeconds = 3.0;

  Timer? _factorTimer;
  Duration? _activeFactorInterval;
  bool _stopped = false;

  LyricTransitionTileController([this.lrcLine, this.syncLine]) {
    positionStreamSub = playbackService.positionStream.listen(_updateProgress);
    appInForeground.addListener(_syncFactorTimer);
    appWindowFocused.addListener(_syncFactorTimer);
    _syncFactorTimer();
  }

  void _syncFactorTimer() {
    final shouldRun = !_stopped && appInForeground.value;
    if (!shouldRun) {
      _factorTimer?.cancel();
      _factorTimer = null;
      _activeFactorInterval = null;
      return;
    }
    final desired =
        appWindowFocused.value ? _frameInterval : _unfocusedFrameInterval;
    if (_factorTimer != null && _activeFactorInterval == desired) return;
    _factorTimer?.cancel();
    _activeFactorInterval = desired;
    _factorTimer = Timer.periodic(desired, (_) {
      sizeFactor +=
          k * (desired.inMilliseconds / 1000.0) / _halfCycleSeconds;
      if (sizeFactor > 1) {
        k = -1;
        sizeFactor = 1;
      } else if (sizeFactor < 0) {
        k = 1;
        sizeFactor = 0;
      }
      notifyListeners();
    });
  }

  void _updateProgress(double position) {
    late int startInMs;
    late int lengthInMs;
    if (lrcLine != null) {
      startInMs = lrcLine!.start.inMilliseconds;
      lengthInMs = lrcLine!.length.inMilliseconds;
    } else {
      startInMs = syncLine!.start.inMilliseconds;
      lengthInMs = syncLine!.length.inMilliseconds;
    }
    final sinceStart = position * 1000 - startInMs;
    progress = lengthInMs <= 0
        ? 1.0
        : min(max(sinceStart, 0) / lengthInMs, 1.0);
    notifyListeners();

    if (progress >= 1) {
      // 圆点全部点亮后停止推进，由外层收起动画结束后统一释放
      stop();
    }
  }

  /// 停止进度监听与缩放动画，但保留当前画面供淡出使用
  void stop() {
    _stopped = true;
    appInForeground.removeListener(_syncFactorTimer);
    appWindowFocused.removeListener(_syncFactorTimer);
    positionStreamSub.cancel();
    _factorTimer?.cancel();
    _factorTimer = null;
    _activeFactorInterval = null;
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
