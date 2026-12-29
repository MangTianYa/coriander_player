import 'dart:async';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';

class RectangleProgressIndicator extends StatefulWidget {
  const RectangleProgressIndicator({
    super.key,
    required this.size,
    required this.child,
  });

  final Size size;
  final Widget child;

  @override
  State<RectangleProgressIndicator> createState() =>
      _RectangleProgressIndicatorState();
}

class _RectangleProgressIndicatorState
    extends State<RectangleProgressIndicator> {
  /// [positionStream] 的订阅，在dispose取消订阅
  late StreamSubscription<double> subscription;

  /// position / length, [0, 1]
  final progress = ValueNotifier<double>(0);
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastPos = -1;

  @override
  void initState() {
    super.initState();
    final playbackService = PlayService.instance.playbackService;
    // 恢复上一次播放进度时播放器处于未开始状态，不会有 positionStream 事件，
    // 因此先用当前位置初始化，保证进度条直接显示在恢复的进度上。
    final length = playbackService.length;
    if (length > 0) {
      _lastPos = playbackService.position;
      progress.value = (_lastPos / length).clamp(0.0, 1.0);
    }
    subscription = playbackService.positionStream.listen((event) {
      final now = DateTime.now();
      final jumped = _lastPos < 0 || (event - _lastPos).abs() > 0.5;
      if (jumped || now.difference(_lastUpdate).inMilliseconds >= 250) {
        _lastUpdate = now;
        _lastPos = event;
        final len = playbackService.length;
        progress.value = len > 0 ? (event / len).clamp(0.0, 1.0) : 0.0;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: CustomPaint(
        size: widget.size,
        painter: RectangleProgressPainter(progress: progress, scheme: scheme),
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    subscription.cancel();
    progress.dispose();
    super.dispose();
  }
}

class RectangleProgressPainter extends CustomPainter {
  /// position / length, [0, 1]
  final ValueNotifier<double> progress;

  final ColorScheme scheme;

  RectangleProgressPainter({required this.progress, required this.scheme})
      : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final progressPainter = Paint();
    progressPainter.color = scheme.secondaryContainer;

    final trackPainter = Paint();
    trackPainter.color = scheme.surfaceContainer;

    /// 进度条背景
    canvas.drawRect(
      Rect.fromLTWH(0.0, 0.0, size.width, size.height),
      trackPainter,
    );

    /// 进度
    canvas.drawRect(
      Rect.fromLTWH(0.0, 0.0, size.width * progress.value, size.height),
      progressPainter,
    );
  }

  @override
  bool shouldRepaint(RectangleProgressPainter oldDelegate) => false;

  @override
  bool shouldRebuildSemantics(RectangleProgressPainter oldDelegate) => false;
}
