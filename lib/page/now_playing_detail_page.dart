import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/audio_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// 播放页「详细信息」页面：沿用播放页的模糊封面背景与 Mochi 材质配色，
/// 从播放页进入 / 返回时背景保持连续，并与列表页「详细信息」完全统一设计语言。
class NowPlayingDetailPage extends StatelessWidget {
  const NowPlayingDetailPage({super.key, required this.audio});

  final Audio audio;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final scheme = theme.colorScheme;
    final isDark = brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : Colors.black;
    // 与播放页保持一致的高对比文字配色，同时为 Mochi 胶囊按钮与分组卡片提供清晰半透明容器色
    final pageTheme = theme.copyWith(
      colorScheme: scheme.copyWith(
        secondaryContainer: isDark
            ? Colors.white.withValues(alpha: 0.16)
            : Colors.black.withValues(alpha: 0.08),
        onSecondaryContainer: textColor,
        onSurface: textColor,
        onSurfaceVariant: textColor.withValues(alpha: isDark ? 0.76 : 0.68),
        outline: textColor.withValues(alpha: isDark ? 0.45 : 0.40),
      ),
    );
    final scrimColor = isDark
        ? Colors.black.withValues(alpha: 0.34)
        : Colors.white.withValues(alpha: 0.46);
    final topPadding = MediaQuery.paddingOf(context).top;
    // 桌面端复用播放页顶部栏高度，为返回按钮 / 标题 / 窗口控制按钮留出空间
    final isDesktop = !Platform.isAndroid;

    return Theme(
      data: pageTheme,
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: BackgroundProvider.instance,
          builder: (context, _) {
            final blur = math.max(BackgroundProvider.instance.glassBlur, 36.0);
            return Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: scheme.surface),
                Positioned.fill(
                  child: RepaintBoundary(
                    child: FutureBuilder(
                      future: audio.cover,
                      builder: (context, snapshot) {
                        final image = snapshot.data;
                        if (image == null) return const SizedBox.shrink();
                        return CustomBackgroundImage(image: image, blur: blur);
                      },
                    ),
                  ),
                ),
                Positioned.fill(child: ColoredBox(color: scrimColor)),
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.only(top: isDesktop ? 56.0 : 0.0),
                    child: AudioDetailPage(
                      audio: audio,
                      transparentBackground: true,
                    ),
                  ),
                ),
                if (isDesktop)
                  Positioned(
                    top: 0.0,
                    left: 0.0,
                    right: 0.0,
                    child: SizedBox(
                      height: 56.0 + topPadding,
                      child: SafeArea(
                        bottom: false,
                        child: SizedBox(
                          height: 56.0,
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8.0),
                            child: Row(
                              children: [
                                const NavBackBtn(),
                                const SizedBox(width: 6.0),
                                Text(
                                  "详细信息",
                                  style: TextStyle(
                                    color: textColor,
                                    fontSize: 16.0,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const Expanded(
                                  child: DragToMoveArea(
                                    child: SizedBox.expand(),
                                  ),
                                ),
                                const WindowControlls(),
                              ],
                            ),
                          ),
                        ),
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
