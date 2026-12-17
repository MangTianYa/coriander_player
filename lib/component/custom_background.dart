import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 自定义背景图片层：铺满窗口（BoxFit.cover），可选模糊。
///
/// 模糊背景预先在离屏低分辨率纹理上生成一次（[ui.Image]），之后每帧只作为
/// 普通纹理绘制：避免使用 [ImageFiltered] 时每帧重新计算全屏高斯模糊
/// （在 120Hz 高分辨率屏幕上每帧可达十几毫秒），滚动 / 动画时明显掉帧。
/// 低分辨率纹理经放大后与实时模糊观感一致，同时大幅减少内存与 GPU 开销。
class CustomBackgroundImage extends StatefulWidget {
  const CustomBackgroundImage({
    super.key,
    required this.image,
    required this.blur,
  });

  final ImageProvider image;
  final double blur;

  @override
  State<CustomBackgroundImage> createState() => _CustomBackgroundImageState();
}

class _CustomBackgroundImageState extends State<CustomBackgroundImage> {
  /// 预先模糊好的低分辨率背景纹理。
  ui.Image? _blurred;

  /// 生成 [_blurred] 时的参数，用于判断是否需要重新生成。
  double? _builtBlur;
  Size? _builtSize;
  double? _builtDpr;
  ImageProvider? _builtProvider;

  /// 待加载的源图缓存（按 ImageProvider 复用）。
  ImageProvider? _sourceProvider;
  ui.Image? _source;

  Timer? _debounce;
  int _token = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _token++;
    final img = _blurred;
    _blurred = null;
    if (img != null) {
      // 延迟释放，避免引擎/raster 线程仍在使用上一帧的纹理。
      Timer(const Duration(seconds: 1), img.dispose);
    }
    super.dispose();
  }

  Future<ui.Image> _resolveSource(ImageProvider provider) async {
    if (_source != null && _sourceProvider == provider) return _source!;
    final completer = Completer<ui.Image>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info.image);
      },
      onError: (error, stackTrace) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.completeError(error, stackTrace);
      },
    );
    stream.addListener(listener);
    final image = await completer.future;
    _sourceProvider = provider;
    _source = image;
    return image;
  }

  void _scheduleGenerate(double blur, Size size, double dpr) {
    _debounce?.cancel();
    final token = ++_token;
    // 拖动模糊滑块时做短暂防抖，避免每个刻度都生成一次。
    _debounce = Timer(const Duration(milliseconds: 60), () {
      _generate(token, blur, size, dpr);
    });
  }

  Future<void> _generate(
    int token,
    double blur,
    Size size,
    double dpr,
  ) async {
    if (!mounted || size.width <= 0 || size.height <= 0) return;
    try {
      final src = await _resolveSource(widget.image);
      if (!mounted || token != _token) return;

      // 低分辨率目标纹理：宽度固定 360px，足够承载模糊后的低频信息。
      const targetWidth = 360;
      final ratio = size.height / size.width;
      final dstW = targetWidth;
      final dstH = (targetWidth * ratio).round().clamp(1, 2400);

      // BoxFit.cover 的源裁剪区域。
      final srcAspect = src.width / src.height;
      final dstAspect = dstW / dstH;
      final Rect srcRect;
      if (srcAspect > dstAspect) {
        final w = src.height * dstAspect;
        srcRect = Rect.fromLTWH(
          (src.width - w) / 2.0,
          0.0,
          w,
          src.height.toDouble(),
        );
      } else {
        final h = src.width / dstAspect;
        srcRect = Rect.fromLTWH(
          0.0,
          (src.height - h) / 2.0,
          src.width.toDouble(),
          h,
        );
      }
      final dstRect = Rect.fromLTWH(0.0, 0.0, dstW.toDouble(), dstH.toDouble());
      // 逻辑像素模糊半径换算到目标纹理像素。
      final sigma = blur * dstW / size.width;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder, dstRect);
      canvas.saveLayer(
        dstRect,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: ui.TileMode.clamp,
          ),
      );
      canvas.drawImageRect(
        src,
        srcRect,
        dstRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
      canvas.restore();
      final picture = recorder.endRecording();
      final image = await picture.toImage(dstW, dstH);
      picture.dispose();
      if (!mounted || token != _token) {
        image.dispose();
        return;
      }

      final old = _blurred;
      setState(() {
        _blurred = image;
        _builtBlur = blur;
        _builtSize = size;
        _builtDpr = dpr;
        _builtProvider = widget.image;
      });
      if (old != null) {
        Timer(const Duration(seconds: 1), old.dispose);
      }
    } catch (err) {
      // 生成失败时保留实时 ImageFiltered 兜底渲染。
      debugPrint("[background] pre-blur failed: $err");
    }
  }

  /// 兜底：实时模糊（首次生成完成前或生成失败时使用）。
  Widget _buildLiveBlurred(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget child = Image(
      image: widget.image,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (context, _, __) => ColoredBox(color: scheme.surface),
    );
    final blur = widget.blur;
    if (blur > 0.01) {
      final scale = 1.0 + (blur / 120.0).clamp(0.0, 0.25);
      child = ClipRect(
        child: Transform.scale(
          scale: scale,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.clamp,
            ),
            child: child,
          ),
        ),
      );
    }
    return child;
  }

  @override
  Widget build(BuildContext context) {
    final blur = widget.blur;
    if (blur <= 0.01) {
      return _buildLiveBlurred(context);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
        final outdated = _blurred == null ||
            _builtBlur != blur ||
            _builtProvider != widget.image ||
            _builtDpr != dpr ||
            _builtSize != size;
        if (outdated && size.width > 0 && size.height > 0) {
          _scheduleGenerate(blur, size, dpr);
        }

        final blurred = _blurred;
        if (blurred == null) {
          return _buildLiveBlurred(context);
        }
        return SizedBox.expand(
          child: RawImage(
            image: blurred,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
          ),
        );
      },
    );
  }
}
