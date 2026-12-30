import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/play_service/signal_path.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 合并信号路径依赖的全部状态监听源。
Listenable _signalPathListenable(PlaybackService ps) => Listenable.merge([
      ps,
      ps.exclusiveMode,
      ps.linuxAlsaDevice,
      ps.usbStatus,
      ps.directPcmStatus,
      ps.androidOutput,
      ps.sharedOutputRate,
      ps.balanceGainDb,
      ps.volumeDspNotifier,
    ]);

/// 弹出「信号路径」详情底部面板（完整 6 级音频链路）。
Future<void> showSignalPathSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => const _SignalPathBottomSheet(),
  );
}

/// 设置页顶部「信号路径」概览卡片（音源 · DSP · 输出三节点虚线串联），点击弹出详情面板。
class SignalPathCard extends StatelessWidget {
  const SignalPathCard({super.key});

  @override
  Widget build(BuildContext context) {
    final playbackService = PlayService.instance.playbackService;
    return ListenableBuilder(
      listenable: _signalPathListenable(playbackService),
      builder: (context, _) {
        final snap = playbackService.signalPathSnapshot;
        return MochiSection(
          padding: EdgeInsets.zero,
          children: [
            InkWell(
              onTap: () => showSignalPathSheet(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 14.0, 16.0, 14.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _OverviewNodeRow(
                      leading: _SourceFormatBadge(
                        codec: snap.sourceCodec,
                        hasSource: snap.hasSource,
                        isLossless: snap.isLossless,
                        isDsd: snap.isDsd,
                      ),
                      title: snap.sourceCodec,
                      subtitle: snap.sourceCardSubtitle,
                      trailingText: snap.sourceCardBadge,
                      showBottomConnector: true,
                      showDivider: true,
                    ),
                    _OverviewNodeRow(
                      leading: _DspInfinityMark(active: snap.dspActive),
                      title: "DSP",
                      subtitle: snap.dspCardSubtitle,
                      showBottomConnector: true,
                      showDivider: true,
                    ),
                    _OverviewNodeRow(
                      leading: _OutputWaveIcon(
                        size: 24.0,
                        color: snap.isBitPerfect
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurface.withValues(
                                  alpha: snap.outputAvailable ? 0.85 : 0.45,
                                ),
                      ),
                      title: "输出",
                      subtitle: snap.outputCardSubtitle,
                      trailingText: snap.outputCardBadge,
                      highlightTrailing: snap.isBitPerfect,
                      showBottomConnector: false,
                      showDivider: false,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _OverviewNodeRow extends StatelessWidget {
  const _OverviewNodeRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    this.trailingText,
    this.highlightTrailing = false,
    required this.showBottomConnector,
    required this.showDivider,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final String? trailingText;
  final bool highlightTrailing;
  final bool showBottomConnector;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasTrailing = trailingText != null && trailingText!.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 56.0,
              child: Center(child: leading),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3.0),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: 12.5,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
            if (hasTrailing) ...[
              const SizedBox(width: 10.0),
              if (highlightTrailing && trailingText != "—")
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8.0,
                    vertical: 3.0,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999.0),
                  ),
                  child: Text(
                    trailingText!,
                    style: TextStyle(
                      color: scheme.primary,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                Text(
                  trailingText!,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ],
        ),
        if (showBottomConnector || showDivider)
          SizedBox(
            height: 22.0,
            child: Row(
              children: [
                if (showBottomConnector)
                  SizedBox(
                    width: 56.0,
                    child: Center(
                      child: _DottedVerticalLine(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
                      ),
                    ),
                  )
                else
                  const SizedBox(width: 56.0),
                const SizedBox(width: 12.0),
                if (showDivider)
                  Expanded(
                    child: Divider(
                      height: 1.0,
                      thickness: 0.6,
                      color: scheme.outlineVariant.withValues(alpha: 0.7),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 底部弹窗：完整 6 级信号路径明细
/// （音源 → BASS CORE → 播放流 → 采样率转换 → 数字信号处理 (DSP) → 输出）。
class _SignalPathBottomSheet extends StatefulWidget {
  const _SignalPathBottomSheet();

  @override
  State<_SignalPathBottomSheet> createState() => _SignalPathBottomSheetState();
}

class _SignalPathBottomSheetState extends State<_SignalPathBottomSheet> {
  Timer? _liveTicker;

  @override
  void initState() {
    super.initState();
    // 仅在 Android 端（USB 独占实时缓冲区水位）启用 500 ms 轻量刷新；
    // 桌面端全部状态已由 _signalPathListenable 精确驱动，无需定时重建面板。
    if (Platform.isAndroid) {
      _liveTicker = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _liveTicker?.cancel();
    super.dispose();
  }

  Widget _buildOutputCircleIcon(
    SignalPathSnapshot snap,
    ColorScheme scheme,
  ) {
    final fg = snap.isBitPerfect
        ? scheme.primary
        : (snap.outputAvailable ? scheme.onSurface : scheme.onSurfaceVariant);
    switch (snap.outputIconKind) {
      case SignalPathOutputIconKind.directPcm:
        return _StackedBadgeIcon(top: "DIRECT", bottom: "PCM", color: fg);
      case SignalPathOutputIconKind.usbExclusive:
        return _StackedBadgeIcon(top: "USB", bottom: "DAC", color: fg);
      case SignalPathOutputIconKind.dsd:
        return _StackedBadgeIcon(
          top: "NATIVE",
          bottom: "DSD",
          color: const Color(0xFFFFB020),
        );
      case SignalPathOutputIconKind.waveform:
        return _OutputWaveIcon(size: 22.0, color: fg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;

    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: ShapeDecoration(
        color: MochiTokens.sheetSurfaceColor(context),
        shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
      ),
      child: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: _signalPathListenable(playbackService),
          builder: (context, _) {
            final snap = playbackService.signalPathSnapshot;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10.0),
                Center(
                  child: Container(
                    width: 36.0,
                    height: 4.0,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(999.0),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22.0, 12.0, 16.0, 10.0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          "信号路径",
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: 20.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Material(
                        color: scheme.onSurface.withValues(alpha: 0.08),
                        shape: const CircleBorder(),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(),
                          child: SizedBox(
                            width: 40.0,
                            height: 40.0,
                            child: Icon(
                              Symbols.close,
                              size: 20.0,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12.0, 6.0, 20.0, 28.0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 1. 音源
                        _TimelineStageRow(
                          stageLabel: "音源",
                          icon: Icon(
                            Symbols.audio_file,
                            size: 22.0,
                            color: snap.hasSource
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          ),
                          fields: snap.sourceFields,
                          connectTop: false,
                          connectBottom: true,
                        ),
                        // 2. BASS CORE
                        _TimelineStageRow(
                          stageLabel: "BASS CORE",
                          icon: _CoreTargetIcon(
                            size: 23.0,
                            color: scheme.onSurface.withValues(alpha: 0.9),
                          ),
                          fields: snap.engineFields,
                          connectTop: true,
                          connectBottom: true,
                        ),
                        // 3. 播放流
                        _TimelineStageRow(
                          stageLabel: "播放流",
                          icon: _OutputWaveIcon(
                            size: 22.0,
                            color: snap.hasSource
                                ? scheme.onSurface
                                : scheme.onSurfaceVariant,
                          ),
                          fields: snap.streamFields,
                          connectTop: true,
                          connectBottom: true,
                        ),
                        // 4. 采样率转换
                        _TimelineStageRow(
                          stageLabel: "采样率转换",
                          icon: _ResampleWaveIcon(
                            size: 22.0,
                            color: scheme.onSurface.withValues(alpha: 0.88),
                          ),
                          fields: snap.resampleFields,
                          connectTop: true,
                          connectBottom: true,
                        ),
                        // 5. 数字信号处理 (DSP)
                        _TimelineStageRow(
                          stageLabel: "数字信号处理\n(DSP)",
                          icon: _DspInfinityMark(
                            active: snap.dspActive,
                            size: 24.0,
                          ),
                          headerWidget: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                snap.dspHeaderTitle,
                                style: TextStyle(
                                  color: scheme.onSurface,
                                  fontSize: 14.0,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                              ),
                              Text(
                                snap.dspHeaderSubtitle,
                                style: TextStyle(
                                  color: snap.dspActive
                                      ? scheme.primary
                                      : scheme.onSurface.withValues(alpha: 0.85),
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 6.0),
                            ],
                          ),
                          fields: snap.dspFields,
                          connectTop: true,
                          connectBottom: true,
                        ),
                        // 6. 输出
                        _TimelineStageRow(
                          stageLabel: "输出",
                          icon: _buildOutputCircleIcon(snap, scheme),
                          fields: snap.outputFields,
                          connectTop: true,
                          connectBottom: false,
                        ),
                      ],
                    ),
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

class _TimelineStageRow extends StatelessWidget {
  const _TimelineStageRow({
    required this.stageLabel,
    required this.icon,
    required this.fields,
    required this.connectTop,
    required this.connectBottom,
    this.headerWidget,
  });

  final String stageLabel;
  final Widget icon;
  final List<SignalPathField> fields;
  final bool connectTop;
  final bool connectBottom;
  final Widget? headerWidget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final lineColor = scheme.onSurfaceVariant.withValues(alpha: 0.30);

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 左侧阶段名（支持单行 / 双行右对齐，与圆形节点垂直居中对齐）
          SizedBox(
            width: 88.0,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                stageLabel,
                textAlign: TextAlign.right,
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12.0),
          // 中间圆形节点 + 上下竖向连线
          SizedBox(
            width: 46.0,
            child: Column(
              children: [
                Expanded(
                  child: connectTop
                      ? Center(
                          child: Container(width: 1.2, color: lineColor),
                        )
                      : const SizedBox.shrink(),
                ),
                Container(
                  width: 44.0,
                  height: 44.0,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.onSurface.withValues(alpha: 0.06),
                    border: Border.all(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      width: 1.0,
                    ),
                  ),
                  child: Center(child: icon),
                ),
                Expanded(
                  child: connectBottom
                      ? Center(
                          child: Container(width: 1.2, color: lineColor),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14.0),
          // 右侧键值明细
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                top: 10.0,
                bottom: connectBottom ? 22.0 : 10.0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (headerWidget != null) headerWidget!,
                  for (var i = 0; i < fields.length; i++) ...[
                    if (i > 0) const SizedBox(height: 5.0),
                    _FieldLine(field: fields[i]),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FieldLine extends StatelessWidget {
  const _FieldLine({required this.field});

  final SignalPathField field;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isMultiline = field.label == "路径" && field.value.length > 20;
    if (isMultiline) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            field.label,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13.0,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 1.0),
          Text(
            field.value,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ],
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: "${field.label} ",
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13.0,
              fontWeight: FontWeight.w500,
              height: 1.4,
            ),
          ),
          TextSpan(
            text: field.value,
            style: TextStyle(
              color: scheme.onSurface,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// 音源编码小徽标（无损格式带经典三色小柱状指示条 + 粗体编码名）。
class _SourceFormatBadge extends StatelessWidget {
  const _SourceFormatBadge({
    required this.codec,
    required this.hasSource,
    required this.isLossless,
    required this.isDsd,
  });

  final String codec;
  final bool hasSource;
  final bool isLossless;
  final bool isDsd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!hasSource) {
      return Icon(
        Symbols.audio_file,
        size: 24.0,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.65),
      );
    }

    final shortLabel = isDsd
        ? "DSD"
        : (codec.length > 4 ? codec.substring(0, 4) : codec);

    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (isLossless || isDsd) ...[
            _MiniSpectrumBars(isDsd: isDsd),
            const SizedBox(width: 3.0),
          ],
          Text(
            shortLabel,
            style: TextStyle(
              color: isDsd ? const Color(0xFFFFB020) : scheme.onSurface,
              fontSize: 13.0,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniSpectrumBars extends StatelessWidget {
  const _MiniSpectrumBars({required this.isDsd});

  final bool isDsd;

  @override
  Widget build(BuildContext context) {
    final c1 = isDsd ? const Color(0xFFFFD54F) : const Color(0xFF34C759);
    final c2 = isDsd ? const Color(0xFFFFB300) : const Color(0xFFFF9500);
    final c3 = isDsd ? const Color(0xFFFF6F00) : const Color(0xFFFF3B30);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Container(
          width: 2.2,
          height: 6.0,
          decoration: BoxDecoration(
            color: c1,
            borderRadius: BorderRadius.circular(1.0),
          ),
        ),
        const SizedBox(width: 1.5),
        Container(
          width: 2.2,
          height: 10.0,
          decoration: BoxDecoration(
            color: c2,
            borderRadius: BorderRadius.circular(1.0),
          ),
        ),
        const SizedBox(width: 1.5),
        Container(
          width: 2.2,
          height: 13.0,
          decoration: BoxDecoration(
            color: c3,
            borderRadius: BorderRadius.circular(1.0),
          ),
        ),
      ],
    );
  }
}

/// 输出节点双行徽标（如 `DIRECT / PCM`、`USB / DAC`、`NATIVE / DSD`）。
class _StackedBadgeIcon extends StatelessWidget {
  const _StackedBadgeIcon({
    required this.top,
    required this.bottom,
    required this.color,
  });

  final String top;
  final String bottom;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              top,
              style: TextStyle(
                color: color.withValues(alpha: 0.82),
                fontSize: 6.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                height: 1.0,
              ),
            ),
            const SizedBox(height: 1.0),
            Text(
              bottom,
              style: TextStyle(
                color: color,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 核心引擎同心环图标（对应 BASS CORE 节点）。
class _CoreTargetIcon extends StatelessWidget {
  const _CoreTargetIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _CoreTargetPainter(color),
    );
  }
}

class _CoreTargetPainter extends CustomPainter {
  const _CoreTargetPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawCircle(center, r * 0.88, stroke);
    canvas.drawCircle(center, r * 0.56, stroke..strokeWidth = 1.6);
    canvas.drawCircle(
      center,
      r * 0.24,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_CoreTargetPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 采样率转换正弦波图标。
class _ResampleWaveIcon extends StatelessWidget {
  const _ResampleWaveIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _ResampleWavePainter(color),
    );
  }
}

class _ResampleWavePainter extends CustomPainter {
  const _ResampleWavePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path();
    const steps = 28;
    final cy = size.height / 2.0;
    final amp = size.height * 0.26;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = size.width * (0.08 + 0.84 * t);
      final y = cy - math.sin(t * math.pi * 2.0) * amp;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_ResampleWavePainter oldDelegate) =>
      oldDelegate.color != color;
}

/// DSP 无限符号图标（蓝紫渐变）。
class _DspInfinityMark extends StatelessWidget {
  const _DspInfinityMark({required this.active, this.size = 28.0});

  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    final gradient = LinearGradient(
      colors: active
          ? const [Color(0xFF00B4FF), Color(0xFF5B6BFF), Color(0xFF9C4DFF)]
          : const [Color(0xFF2B8EDB), Color(0xFF5A56C8)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    );
    return ShaderMask(
      shaderCallback: (bounds) => gradient.createShader(bounds),
      blendMode: BlendMode.srcIn,
      child: Icon(
        Symbols.all_inclusive,
        size: size,
        weight: 600,
        color: Colors.white,
      ),
    );
  }
}

/// 竖向四点虚线连接符（对齐概览卡片左侧图标列）。
class _DottedVerticalLine extends StatelessWidget {
  const _DottedVerticalLine({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(height: 3.0),
          Container(
            width: 2.2,
            height: 2.2,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ],
    );
  }
}

/// 输出声波五柱图标。
class _OutputWaveIcon extends StatelessWidget {
  const _OutputWaveIcon({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: _OutputWavePainter(color),
    );
  }
}

class _OutputWavePainter extends CustomPainter {
  const _OutputWavePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = size.width * 0.11;

    const heights = [0.28, 0.72, 0.44, 0.84, 0.34];
    final count = heights.length;
    final step = size.width / (count + 1);
    final cy = size.height / 2.0;

    for (var i = 0; i < count; i++) {
      final x = step * (i + 1);
      final half = size.height * heights[i] * 0.45;
      canvas.drawLine(Offset(x, cy - half), Offset(x, cy + half), paint);
    }
  }

  @override
  bool shouldRepaint(_OutputWavePainter oldDelegate) =>
      oldDelegate.color != color;
}
