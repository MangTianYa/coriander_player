import 'dart:async';
import 'dart:math' as math;

import 'package:coriander_player/app_lifecycle.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 正在播放指示器：播放时 5 根竖条上下跳动，暂停/停止时停在当前状态。
///
/// 注意：这里使用低频定时器（约 16fps）而不是每帧触发的 Ticker，
/// 避免播放期间持续以屏幕刷新率（60/120fps）调度整机渲染帧，
/// 既节省电量，也减少 UI 线程与音频解码线程争抢 CPU 导致播放卡顿/杂音。
class AnimatedPlayingIndicator extends StatefulWidget {
  const AnimatedPlayingIndicator({
    super.key,
    required this.playing,
    required this.color,
    this.size = 20.0,
  });

  /// 当前是否正在播放。
  final bool playing;

  /// 竖条颜色。
  final Color color;

  /// 图标边长。
  final double size;

  @override
  State<AnimatedPlayingIndicator> createState() =>
      _AnimatedPlayingIndicatorState();
}

class _AnimatedPlayingIndicatorState extends State<AnimatedPlayingIndicator> {
  static const _focusedInterval = Duration(milliseconds: 100);
  static const _unfocusedInterval = Duration(milliseconds: 250);

  final ValueNotifier<double> _time = ValueNotifier(0.0);
  Timer? _timer;
  Duration? _activeInterval;
  double _elapsedSeconds = 0.0;
  bool _tickerEnabled = true;

  @override
  void initState() {
    super.initState();
    appInForeground.addListener(_syncTimer);
    appWindowFocused.addListener(_syncTimer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 页面被其它路由覆盖 / 不可见时 TickerMode 关闭，此时停止定时器，
    // 避免不可见的列表仍在后台请求渲染帧。
    _tickerEnabled = TickerMode.of(context);
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant AnimatedPlayingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    final shouldRun =
        widget.playing && _tickerEnabled && appInForeground.value;
    if (!shouldRun) {
      _timer?.cancel();
      _timer = null;
      _activeInterval = null;
      return;
    }
    final desiredInterval =
        appWindowFocused.value ? _focusedInterval : _unfocusedInterval;
    if (_timer != null && _activeInterval == desiredInterval) return;
    _timer?.cancel();
    _activeInterval = desiredInterval;
    _timer = Timer.periodic(desiredInterval, (_) {
      _elapsedSeconds += desiredInterval.inMilliseconds / 1000.0;
      _time.value = _elapsedSeconds;
    });
  }

  @override
  void dispose() {
    appInForeground.removeListener(_syncTimer);
    appWindowFocused.removeListener(_syncTimer);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _EqualizerPainter(
            time: _time,
            color: widget.color,
          ),
        ),
      ),
    );
  }
}

class _EqualizerPainter extends CustomPainter {
  _EqualizerPainter({required this.time, required this.color})
      : super(repaint: time);

  final ValueListenable<double> time;
  final Color color;

  /// 各竖条的基准相位（t=0 时呈现中间高两侧低的静止图案）。
  static const _phases = [0.869, 0.989, 0.25, 0.989, 0.869];

  /// 各竖条不同的摆动速度，让动画更自然。
  static const _speeds = [1.05, 1.4, 0.85, 1.25, 1.0];

  @override
  void paint(Canvas canvas, Size size) {
    const count = 5;
    final barWidth = size.width * 0.128;
    final gap = (size.width - barWidth * count) / (count - 1);
    final radius = Radius.circular(barWidth / 2);
    final paint = Paint()
      ..color = color
      ..isAntiAlias = true;
    final t = time.value;

    for (var i = 0; i < count; i++) {
      final wave =
          0.5 + 0.5 * math.sin(2 * math.pi * (t * _speeds[i] + _phases[i]));
      final factor = 0.25 + 0.75 * wave;
      final barHeight = size.height * factor;
      final left = i * (barWidth + gap);
      final rect = Rect.fromLTWH(
        left,
        (size.height - barHeight) / 2,
        barWidth,
        barHeight,
      );
      canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EqualizerPainter oldDelegate) =>
      oldDelegate.color != color;
}
