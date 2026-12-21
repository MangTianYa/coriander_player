import 'dart:io';
import 'dart:math' as math;

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/audio_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

/// 播放页「歌曲信息」页面：沿用播放页的模糊封面背景与文字配色，
/// 从播放页进入 / 返回时背景保持连续，不再在转场结束时突然透出全局背景图。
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
    // 与播放页保持一致的黑白文字配色，保证在模糊封面背景上的可读性
    final pageTheme = theme.copyWith(
      colorScheme: scheme.copyWith(
        secondaryContainer: Colors.transparent,
        onSecondaryContainer: textColor,
        onSurface: textColor,
        onSurfaceVariant: textColor.withValues(alpha: isDark ? 0.72 : 0.66),
        outline: textColor.withValues(alpha: isDark ? 0.45 : 0.40),
      ),
    );
    final scrimColor = isDark
        ? Colors.black.withValues(alpha: 0.30)
        : Colors.white.withValues(alpha: 0.42);
    final topPadding = MediaQuery.paddingOf(context).top;
    // 桌面端复用播放页顶部栏高度，为返回按钮 / 窗口控制按钮留出空间，
    // 避免歌曲信息内容与顶部栏重叠。
    final isDesktop = !Platform.isAndroid;

    return Theme(
      data: pageTheme,
      // 顶部栏包含返回 / 窗口控制按钮（IconButton），需要 Material 祖先承载水波纹。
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
                      // 与播放页背景使用同一份封面缓存，模糊纹理可直接命中缓存，
                      // 进入时背景与播放页完全一致。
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
                                Expanded(
                                  child: DragToMoveArea(
                                    child: const SizedBox.expand(),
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
