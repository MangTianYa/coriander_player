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

  /// 预先在后台生成并缓存模糊纹理（例如主页封面加载后预热播放页背景），
  /// 使播放页首次打开时直接命中缓存，避免转场首帧退回实时模糊而掉帧。
  static Future<void> prewarm({
    required ImageProvider image,
    required double blur,
    required Size size,
    required double dpr,
  }) async {
    if (size.width <= 0 || size.height <= 0 || blur <= 0.01) return;
    final key = _BlurKey(image, blur, size, dpr);
    if (_blurCache.containsKey(key)) return;
    try {
      final img = await _renderBlurredTexture(
        provider: image,
        blur: blur,
        size: size,
      );
      if (_blurCache.containsKey(key)) {
        img.dispose();
        return;
      }
      _blurCachePut(key, img);
    } catch (_) {
      // 预热失败时保留实时模糊兜底渲染
    }
  }

  @override
  State<CustomBackgroundImage> createState() => _CustomBackgroundImageState();
}

/// 预模糊背景纹理的缓存键（同一封面 + 模糊参数 + 尺寸 + DPR 可复用）。
class _BlurKey {
  const _BlurKey(this.provider, this.blur, this.size, this.dpr);

  final ImageProvider provider;
  final double blur;
  final Size size;
  final double dpr;

  @override
  bool operator ==(Object other) =>
      other is _BlurKey &&
      other.provider == provider &&
      other.blur == blur &&
      other.size == size &&
      other.dpr == dpr;

  @override
  int get hashCode => Object.hash(provider, blur, size, dpr);
}

/// 全局预模糊纹理缓存：播放页每次打开都会重建组件，缓存后可立即复用，
/// 避免首帧退回实时 ImageFiltered 模糊造成转场掉帧。
final Map<_BlurKey, ui.Image> _blurCache = <_BlurKey, ui.Image>{};
const int _maxBlurCacheEntries = 4;

void _blurCachePut(_BlurKey key, ui.Image image) {
  final old = _blurCache[key];
  _blurCache[key] = image;
  if (old != null) {
    Timer(const Duration(seconds: 1), old.dispose);
  }
  if (_blurCache.length > _maxBlurCacheEntries) {
    final firstKey = _blurCache.keys.first;
    if (firstKey != key) {
      final removed = _blurCache.remove(firstKey);
      if (removed != null) {
        Timer(const Duration(seconds: 1), removed.dispose);
      }
    }
  }
}

Future<ui.Image> _resolveProviderImage(ImageProvider provider) {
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
  return completer.future;
}

/// 生成低分辨率预模糊背景纹理。
Future<ui.Image> _renderBlurredTexture({
  required ImageProvider provider,
  required double blur,
  required Size size,
}) async {
  final src = await _resolveProviderImage(provider);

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
  return image;
}

class _CustomBackgroundImageState extends State<CustomBackgroundImage> {
  /// 预先模糊好的低分辨率背景纹理。
  ui.Image? _blurred;

  /// 生成 [_blurred] 时的参数，用于判断是否需要重新生成。
  double? _builtBlur;
  Size? _builtSize;
  double? _builtDpr;
  ImageProvider? _builtProvider;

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

  void _scheduleGenerate(_BlurKey key, double blur, Size size, double dpr) {
    _debounce?.cancel();
    final token = ++_token;
    // 拖动模糊滑块时做短暂防抖，避免每个刻度都生成一次。
    _debounce = Timer(const Duration(milliseconds: 60), () {
      _generate(token, key, blur, size, dpr);
    });
  }

  Future<void> _generate(
    int token,
    _BlurKey key,
    double blur,
    Size size,
    double dpr,
  ) async {
    if (!mounted || size.width <= 0 || size.height <= 0) return;
    try {
      final image = await _renderBlurredTexture(
        provider: widget.image,
        blur: blur,
        size: size,
      );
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
      try {
        _blurCachePut(key, image.clone());
      } catch (_) {
        // 缓存失败不影响当前显示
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
        final key = _BlurKey(widget.image, blur, size, dpr);
        var outdated = _blurred == null ||
            _builtBlur != blur ||
            _builtProvider != widget.image ||
            _builtDpr != dpr ||
            _builtSize != size;
        if (outdated && size.width > 0 && size.height > 0) {
          final cached = _blurCache[key];
          if (cached != null) {
            try {
              final old = _blurred;
              _blurred = cached.clone();
              _builtBlur = blur;
              _builtSize = size;
              _builtDpr = dpr;
              _builtProvider = widget.image;
              outdated = false;
              if (old != null) {
                Timer(const Duration(seconds: 1), old.dispose);
              }
            } catch (_) {
              // 缓存纹理已失效，重新生成
            }
          }
        }
        if (outdated && size.width > 0 && size.height > 0) {
          _scheduleGenerate(key, blur, size, dpr);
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
