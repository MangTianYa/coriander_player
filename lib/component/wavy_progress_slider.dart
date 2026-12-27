import 'dart:async';
import 'dart:math' as math;

import 'package:coriander_player/app_lifecycle.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Google Pixel / Material 3 Expressive 风格的波浪进度条（可拖动跳转）：
/// - 已播放部分为加粗的流动正弦波浪线（圆头端点，两端平滑收窄为直线高度）；
/// - 未播放部分为同粗细的直线；
/// - 进度位置带圆形滑块，支持点击 / 水平拖动跳转；
/// - 拖动时波浪摊平为直线、滑块略微放大（与 Material 3 波浪进度指示器一致）。
///
/// 性能注意：波浪流动不使用随屏幕刷新率（60/120Hz）每帧触发的
/// AnimationController / Ticker，而是用约 30fps 的低频定时器推进相位，
/// 并通过 [CustomPainter] 的 `repaint` 监听只重绘画布本身（不重建组件树），
/// 且仅在 [animating] 为 true 且组件可见（TickerMode 开启）时运行：
/// 暂停播放 / 页面被覆盖时不再持续调度渲染帧，避免 UI 与 raster 线程空转。
class WavyProgressSlider extends StatefulWidget {
  const WavyProgressSlider({
    super.key,
    required this.value,
    required this.max,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
    this.animating = true,
  });

  /// 当前进度（与 [max] 同单位）。
  final double value;

  /// 最大进度值（时长）。
  final double max;

  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;

  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool enabled;

  /// 是否让波浪流动（通常绑定播放状态）。为 false 时波浪停在当前相位，
  /// 不产生任何动画帧。
  final bool animating;

  @override
  State<WavyProgressSlider> createState() => _WavyProgressSliderState();
}

class _WavyProgressSliderState extends State<WavyProgressSlider> {
  static const double _height = 44.0;
  static const double _horizontalPadding = 10.0;
  static const double _trackThickness = 6.5;
  static const double _waveAmplitude = 4.2;
  static const double _waveLength = 24.0;
  static const double _thumbRadius = 8.0;

  /// 波浪相位推进周期：与原先 1600ms 走完一个完整波长保持一致。
  static const _wavePeriodMs = 1600;

  /// 波浪相位刷新间隔（约 30fps）：视觉上依然顺滑，渲染开销只有 120Hz 的 1/4。
  static const _frameInterval = Duration(milliseconds: 33);

  /// 当前波浪相位（弧度），由 [_waveTimer] 推进。
  /// 作为 [CustomPainter] 的 repaint 监听，相位变化时只重绘画布、不触发 build。
  final ValueNotifier<double> _phase = ValueNotifier<double>(0.0);
  Timer? _waveTimer;
  bool _tickerEnabled = true;
  bool _dragging = false;
  double _dragValue = 0.0;

  bool get _shouldAnimate =>
      widget.animating &&
      _tickerEnabled &&
      !_dragging &&
      appInForeground.value;

  @override
  void initState() {
    super.initState();
    appInForeground.addListener(_syncWaveTimer);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // TickerMode 在页面被其它路由覆盖 / 不可见时关闭，此时停止波浪动画。
    _tickerEnabled = TickerMode.of(context);
    _syncWaveTimer();
  }

  @override
  void didUpdateWidget(covariant WavyProgressSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animating != widget.animating) {
      _syncWaveTimer();
    }
  }

  void _syncWaveTimer() {
    if (_shouldAnimate) {
      _waveTimer ??= Timer.periodic(_frameInterval, (_) {
        final step = math.pi * 2 * _frameInterval.inMilliseconds / _wavePeriodMs;
        var next = _phase.value + step;
        if (next >= math.pi * 2) next -= math.pi * 2;
        _phase.value = next;
      });
    } else {
      _waveTimer?.cancel();
      _waveTimer = null;
    }
  }

  @override
  void dispose() {
    appInForeground.removeListener(_syncWaveTimer);
    _waveTimer?.cancel();
    _waveTimer = null;
    _phase.dispose();
    super.dispose();
  }

  double _valueFromDx(double dx, double width) {
    final trackWidth = width - _horizontalPadding * 2;
    if (trackWidth <= 0) return 0.0;
    final t = ((dx - _horizontalPadding) / trackWidth).clamp(0.0, 1.0);
    return t * widget.max;
  }

  void _start(double dx, double width) {
    if (!widget.enabled) return;
    final v = _valueFromDx(dx, width);
    _dragValue = v;
    widget.onChangeStart?.call(v);
    widget.onChanged?.call(v);
    setState(() => _dragging = true);
    _syncWaveTimer();
  }

  void _move(double dx, double width) {
    if (!widget.enabled) return;
    final v = _valueFromDx(dx, width);
    _dragValue = v;
    widget.onChanged?.call(v);
  }

  void _end() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _syncWaveTimer();
    widget.onChangeEnd?.call(_dragValue);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => _start(details.localPosition.dx, width),
          onTapUp: (_) => _end(),
          onTapCancel: _end,
          onHorizontalDragStart: (details) =>
              _start(details.localPosition.dx, width),
          onHorizontalDragUpdate: (details) =>
              _move(details.localPosition.dx, width),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          child: SizedBox(
            height: _height,
            width: double.infinity,
            child: TweenAnimationBuilder<double>(
              // 拖动时波浪摊平（amplitude 渐变为 0），松手后恢复波浪
              tween: Tween(begin: 0.0, end: _dragging ? 0.0 : 1.0),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              builder: (context, waveFactor, _) {
                final maxValue = widget.max <= 0 ? 1.0 : widget.max;
                final progress = (widget.value / maxValue).clamp(0.0, 1.0);
                // RepaintBoundary 隔离波浪重绘，相位推进时不影响时间文字等兄弟节点
                return RepaintBoundary(
                  child: CustomPaint(
                    painter: _WavyTrackPainter(
                      phase: _phase,
                      progress: progress,
                      amplitude: _waveAmplitude * waveFactor,
                      thickness: _trackThickness,
                      wavelength: _waveLength,
                      thumbRadius:
                          _dragging ? _thumbRadius + 2.0 : _thumbRadius,
                      horizontalPadding: _horizontalPadding,
                      activeColor: widget.activeColor,
                      inactiveColor: widget.inactiveColor,
                      thumbColor: widget.thumbColor,
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _WavyTrackPainter extends CustomPainter {
  _WavyTrackPainter({
    required this.phase,
    required this.progress,
    required this.amplitude,
    required this.thickness,
    required this.wavelength,
    required this.thumbRadius,
    required this.horizontalPadding,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
  }) : super(repaint: phase);

  /// 波浪相位监听：相位变化时直接触发重绘（不重建 widget）。
  final ValueListenable<double> phase;
  final double progress;
  final double amplitude;
  final double thickness;
  final double wavelength;
  final double thumbRadius;
  final double horizontalPadding;
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2.0;
    final startX = horizontalPadding;
    final endX = size.width - horizontalPadding;
    final trackWidth = endX - startX;
    if (trackWidth <= 0) return;
    final progressX = startX + trackWidth * progress;

    // 未播放部分：同粗细直线
    final inactivePaint = Paint()
      ..color = inactiveColor
      ..strokeWidth = thickness
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    if (progressX < endX - 0.5) {
      canvas.drawLine(Offset(progressX, cy), Offset(endX, cy), inactivePaint);
    }

    // 已播放部分：流动的正弦波浪，两端平滑收窄到直线高度
    if (progressX > startX + 0.5) {
      final activePaint = Paint()
        ..color = activeColor
        ..strokeWidth = thickness
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final length = progressX - startX;
      final taper = math.min(wavelength * 0.75, length / 2.0);
      // 采样步长 2px（一个波长 24px 约 12 个采样点），在 3x 屏幕上曲线依然平滑，
      // 同时把每帧路径点数减少约 25%。
      const step = 2.0;
      final currentPhase = phase.value;
      final path = Path();
      var first = true;
      var x = 0.0;
      while (true) {
        final clamped = math.min(x, length);
        double env = 1.0;
        if (taper > 0) {
          final t = math.min(
            math.min(clamped / taper, (length - clamped) / taper),
            1.0,
          );
          env = t * t * (3.0 - 2.0 * t); // smoothstep
        }
        final y = cy +
            amplitude *
                env *
                math.sin((clamped / wavelength) * math.pi * 2.0 - currentPhase);
        final px = startX + clamped;
        if (first) {
          path.moveTo(px, y);
          first = false;
        } else {
          path.lineTo(px, y);
        }
        if (clamped >= length) break;
        x += step;
      }
      canvas.drawPath(path, activePaint);
    }

    // 进度滑块圆点
    canvas.drawCircle(
      Offset(progressX, cy),
      thumbRadius,
      Paint()..color = thumbColor,
    );
  }

  @override
  bool shouldRepaint(covariant _WavyTrackPainter oldDelegate) {
    // 相位变化由 repaint 监听直接触发重绘，这里只比较需要重建画笔的属性
    return oldDelegate.progress != progress ||
        oldDelegate.amplitude != amplitude ||
        oldDelegate.thickness != thickness ||
        oldDelegate.wavelength != wavelength ||
        oldDelegate.thumbRadius != thumbRadius ||
        oldDelegate.horizontalPadding != horizontalPadding ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.thumbColor != thumbColor;
  }
}
