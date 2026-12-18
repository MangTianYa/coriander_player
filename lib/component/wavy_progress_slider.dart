import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Google Pixel / Material 3 Expressive 风格的波浪进度条（可拖动跳转）：
/// - 已播放部分为加粗的流动正弦波浪线（圆头端点，两端平滑收窄为直线高度）；
/// - 未播放部分为同粗细的直线；
/// - 进度位置带圆形滑块，支持点击 / 水平拖动跳转；
/// - 拖动时波浪摊平为直线、滑块略微放大（与 Material 3 波浪进度指示器一致）。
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

  @override
  State<WavyProgressSlider> createState() => _WavyProgressSliderState();
}

class _WavyProgressSliderState extends State<WavyProgressSlider>
    with SingleTickerProviderStateMixin {
  static const double _height = 44.0;
  static const double _horizontalPadding = 10.0;
  static const double _trackThickness = 6.5;
  static const double _waveAmplitude = 4.2;
  static const double _waveLength = 24.0;
  static const double _thumbRadius = 8.0;

  late final AnimationController _waveController;
  bool _dragging = false;
  double _dragValue = 0.0;

  @override
  void initState() {
    super.initState();
    // 波浪相位匀速推进，形成流动效果
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat();
  }

  @override
  void dispose() {
    _waveController.dispose();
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
                return AnimatedBuilder(
                  animation: _waveController,
                  builder: (context, _) => CustomPaint(
                    painter: _WavyTrackPainter(
                      progress: progress,
                      phase: _waveController.value * math.pi * 2,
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
    required this.progress,
    required this.phase,
    required this.amplitude,
    required this.thickness,
    required this.wavelength,
    required this.thumbRadius,
    required this.horizontalPadding,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
  });

  final double progress;
  final double phase;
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
      const step = 1.5;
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
                math.sin((clamped / wavelength) * math.pi * 2.0 - phase);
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
    return oldDelegate.progress != progress ||
        oldDelegate.phase != phase ||
        oldDelegate.amplitude != amplitude ||
        oldDelegate.thickness != thickness ||
        oldDelegate.thumbRadius != thumbRadius ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.thumbColor != thumbColor;
  }
}
