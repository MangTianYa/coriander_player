import 'dart:ui';

import 'package:flutter/material.dart';

/// 自定义背景图片层：铺满窗口（BoxFit.cover），可选模糊。
class CustomBackgroundImage extends StatelessWidget {
  const CustomBackgroundImage({
    super.key,
    required this.image,
    required this.blur,
  });

  final ImageProvider image;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget child = Image(
      image: image,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (context, _, __) => ColoredBox(color: scheme.surface),
    );

    if (blur > 0.01) {
      // 轻微放大以避免模糊后边缘透出空白
      final scale = 1.0 + (blur / 120.0).clamp(0.0, 0.25);
      child = ClipRect(
        child: Transform.scale(
          scale: scale,
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(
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
}
