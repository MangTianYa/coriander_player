// ignore_for_file: camel_case_types

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/now_playing_sheet.dart';
import 'package:coriander_player/component/signal_path_view.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/component/wavy_progress_slider.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/play_service/sleep_timer.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/page/now_playing_page/component/current_playlist_view.dart';
import 'package:coriander_player/page/now_playing_page/component/filled_icon_button_style.dart';
import 'package:coriander_player/page/now_playing_page/component/vertical_lyric_view.dart';
import 'package:coriander_player/page/now_playing_more_page.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/play_service/play_queue_logic.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

part 'small_page.dart';
part 'large_page.dart';

enum NowPlayingViewMode {
  onlyMain,
  withLyric,
  withPlaylist;

  static NowPlayingViewMode? fromString(String nowPlayingViewMode) {
    for (var value in NowPlayingViewMode.values) {
      if (value.name == nowPlayingViewMode) return value;
    }
    return null;
  }
}

final NOW_PLAYING_VIEW_MODE = ValueNotifier(
  AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode,
);

/// 下次打开正在播放页时预选的视图（例如从主页播放栏的播放列表按钮进入时
/// 直接显示播放列表）；进入页面后即清空。
NowPlayingViewMode? pendingNowPlayingView;

/// 播放页路由当前是否处于打开状态（用于主界面返回过渡动画）。
final ValueNotifier<bool> nowPlayingRouteActive = ValueNotifier(false);

class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  final playbackService = PlayService.instance.playbackService;
  ImageProvider<Object>? nowPlayingCover;
  Audio? _coverTrack;

  /// 安卓端下滑关闭播放页手势状态（延迟到明确向下滑动时再接管路由，避免向上滑误触关闭手势）
  bool _androidClosing = false;
  bool _androidDragArmed = false;
  double _androidCloseDy = 0.0;
  double _androidCloseStartValue = 1.0;

  void _onAndroidCloseDragStart(DragStartDetails details) {
    if (!Platform.isAndroid || _androidClosing) return;
    _androidDragArmed = true;
    _androidCloseDy = 0.0;
  }

  void _onAndroidCloseDragUpdate(DragUpdateDetails details) {
    if (!Platform.isAndroid) return;
    if (!_androidClosing) {
      if (!_androidDragArmed) return;
      _androidCloseDy += details.delta.dy;
      // 向上滑直接放弃本次关闭判定，避免劫持路由返回手势
      if (_androidCloseDy < -8.0) {
        _androidDragArmed = false;
        _androidCloseDy = 0.0;
        return;
      }
      if (_androidCloseDy <= 6.0) return;
      if (!NowPlayingSheetController.instance.beginCloseDrag()) {
        _androidDragArmed = false;
        return;
      }
      _androidClosing = true;
      _androidCloseStartValue = NowPlayingSheetController.instance.activeProgress;
    } else {
      _androidCloseDy += details.delta.dy;
    }
    final height = MediaQuery.sizeOf(context).height;
    final progress = (_androidCloseStartValue - _androidCloseDy / height)
        .clamp(0.0, 1.0)
        .toDouble();
    NowPlayingSheetController.instance.updateCloseDrag(progress);
  }

  void _onAndroidCloseDragEnd(DragEndDetails details) {
    _androidDragArmed = false;
    if (!_androidClosing) {
      _androidCloseDy = 0.0;
      return;
    }
    _androidClosing = false;
    final height = MediaQuery.sizeOf(context).height;
    final dy = _androidCloseDy;
    _androidCloseDy = 0.0;
    final velocity = details.primaryVelocity ?? 0.0;
    // 下滑超过屏幕高度 14% 或快速下滑即关闭，否则回弹
    final shouldClose = dy > height * 0.14 || velocity > 700.0;
    NowPlayingSheetController.instance.endCloseDrag(shouldClose: shouldClose);
  }

  void _onAndroidCloseDragCancel() {
    _androidDragArmed = false;
    if (!_androidClosing) {
      _androidCloseDy = 0.0;
      return;
    }
    _androidClosing = false;
    _androidCloseDy = 0.0;
    NowPlayingSheetController.instance.endCloseDrag(shouldClose: false);
  }

  void updateCover() {
    final np = playbackService.nowPlaying;
    // 仅曲目变化时刷新封面；音量等状态变化触发的 notifyListeners 不应重建封面
    if (identical(np, _coverTrack)) return;
    _coverTrack = np;
    if (np == null) {
      if (mounted) {
        setState(() {
          nowPlayingCover = null;
        });
      }
      return;
    }
    np.cover.then((cover) {
      if (mounted && identical(playbackService.nowPlaying, np)) {
        setState(() {
          nowPlayingCover = cover;
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) nowPlayingRouteActive.value = true;
    });
    playbackService.addListener(updateCover);
    updateCover();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      nowPlayingRouteActive.value = false;
    });
    playbackService.removeListener(updateCover);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final scheme = theme.colorScheme;

    final Widget page = ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final bgActive = bg.isActive;
        // 安卓端播放页与主页面保持同一套毛玻璃效果：
        // - 启用自定义背景时直接透出全局已模糊的背景层（与主页面完全一致）；
        // - 未启用自定义背景时以当前封面作为模糊背景；
        // - 配色沿用当前主题，不再强制浅色 / 白色遮罩。
        final ThemeData pageTheme;
        if (Platform.isAndroid) {
          // 安卓播放页：Salt Player 风格（深色白字 / 浅色黑字）叠在模糊背景上，
          // 文字与次要图标使用黑白单色；强调色（进度条、播放键、选中态、当前歌词）
          // 保留主题 scheme.primary，使全局莫奈取色在播放页同样生效。
          final isDark = brightness == Brightness.dark;
          final textColor = isDark ? Colors.white : Colors.black;
          pageTheme = theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(
              secondaryContainer: Colors.transparent,
              onSecondaryContainer: textColor,
              onSurface: textColor,
              onSurfaceVariant:
                  textColor.withValues(alpha: isDark ? 0.72 : 0.66),
              outline: textColor.withValues(alpha: isDark ? 0.45 : 0.40),
            ),
          );
        } else if (bgActive) {
          final pageSurface = backgroundAwareColor(scheme.surface);
          pageTheme = theme.copyWith(
            colorScheme: scheme.copyWith(
              secondaryContainer: pageSurface,
              onSecondaryContainer: scheme.onSurface,
            ),
          );
        } else {
          pageTheme = theme;
        }

        final topPadding = MediaQuery.paddingOf(context).top;
        return Theme(
          data: pageTheme,
          child: Scaffold(
            // 背景封面延伸到状态栏与顶部返回栏下方，避免顶部出现一条纯色横条
            extendBodyBehindAppBar: true,
            appBar: PreferredSize(
              preferredSize: Size.fromHeight(
                  (Platform.isAndroid ? 8.0 : 56.0) + topPadding),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: Platform.isAndroid ? 8.0 : 56.0,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                    child: Row(
                      children: [
                        if (!Platform.isAndroid) const NavBackBtn(),
                        Expanded(
                          child: Platform.isAndroid
                              ? const SizedBox.expand()
                              : const DragToMoveArea(child: SizedBox.expand()),
                        ),
                        if (!Platform.isAndroid) const WindowControlls(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            backgroundColor: Platform.isAndroid
                ? Colors.transparent
                : bgActive
                    ? backgroundAwareColor(scheme.surface)
                    : scheme.secondaryContainer,
            body: Stack(
              fit: StackFit.expand,
              alignment: AlignmentDirectional.center,
              children: [
                if (Platform.isAndroid)
                  // 安卓端播放页始终使用当前封面生成重度高斯模糊背景 + 半透明遮罩，
                  // 与 Salt Player 播放页观感一致（不受全局自定义背景 / 模糊设置影响）。
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: _NowPlayingBlurBackground(
                        image: nowPlayingCover,
                        blur: max(bg.glassBlur, 36.0),
                        opacity: 1.0,
                        surfaceColor: theme.colorScheme.surface,
                        scrimColor: brightness == Brightness.dark
                            ? Colors.black.withValues(alpha: 0.30)
                            : Colors.white.withValues(alpha: 0.42),
                      ),
                    ),
                  )
                else if (!bgActive && nowPlayingCover != null) ...[
                  Image(
                    key: ValueKey(playbackService.nowPlaying?.path ?? "bg"),
                    image: nowPlayingCover!,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                  switch (brightness) {
                    Brightness.dark => const ColoredBox(color: Colors.black45),
                    Brightness.light => const ColoredBox(color: Colors.white54),
                  },
                  BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 250, sigmaY: 250),
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ],
                ChangeNotifierProvider.value(
                  value: PlayService.instance.playbackService,
                  builder: (context, _) {
                    // 内容区让出状态栏与顶部返回栏（56）的高度
                    return SafeArea(
                      top: true,
                      bottom: true,
                      child: Padding(
                        padding: EdgeInsets.only(
                            top: Platform.isAndroid ? 10.0 : 56.0),
                        child:
                            ResponsiveBuilder2(builder: (context, screenType) {
                          switch (screenType) {
                            case ScreenType.small:
                              return const _NowPlayingPage_Small();
                            case ScreenType.medium:
                            case ScreenType.large:
                              return const _NowPlayingPage_Large();
                          }
                        }),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!Platform.isAndroid) return page;
    // 安卓端下滑关闭播放页：竖向拖动实时驱动播放页 sheet 下滑露出主界面
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: _onAndroidCloseDragStart,
      onVerticalDragUpdate: _onAndroidCloseDragUpdate,
      onVerticalDragEnd: _onAndroidCloseDragEnd,
      onVerticalDragCancel: _onAndroidCloseDragCancel,
      child: page,
    );
  }
}

/// 安卓端播放页（未启用自定义背景时）的全屏高斯模糊背景：
/// 底层为封面（BoxFit.cover），经高斯模糊与透明度处理后叠加主题表面遮罩，
/// 与主页面启用自定义背景时的模糊背景观感保持一致。
class _NowPlayingBlurBackground extends StatelessWidget {
  const _NowPlayingBlurBackground({
    required this.image,
    required this.blur,
    required this.surfaceColor,
    required this.scrimColor,
    this.opacity = 1.0,
  });

  final ImageProvider? image;
  final double blur;
  final Color surfaceColor;
  final Color scrimColor;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    Widget content = ColoredBox(color: surfaceColor);
    if (image != null) {
      // 使用与主页面相同的预模糊背景组件，避免逐帧实时高斯模糊。
      content = Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: CustomBackgroundImage(image: image!, blur: blur),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        // 与主页面一致的半透明表面遮罩
        ColoredBox(color: scrimColor),
      ],
    );
  }
}

/// 切换独占模式：Windows 为 WASAPI 独占，Android 为 USB 独占（位完美）。
/// 设备不支持独占输出时会自动回退到共享模式并提示。
class _ExclusiveModeSwitch extends StatelessWidget {
  const _ExclusiveModeSwitch();

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows && !Platform.isAndroid) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder(
      valueListenable: PlayService.instance.playbackService.exclusiveMode,
      builder: (context, exclusive, _) {
        final tooltip = Platform.isAndroid
            ? "独占模式（USB 独占 · 位完美）；现在：${exclusive ? "启用" : "禁用"}"
            : "独占模式（WASAPI 独占输出）；现在：${exclusive ? "启用" : "禁用"}";
        if (Platform.isAndroid) {
          // 与播放页其它功能按钮统一为 SaltIconButton 风格（圆角方形底 + 图标）
          return SaltIconButton(
            tooltip: tooltip,
            active: exclusive,
            icon: exclusive ? Symbols.usb : Symbols.usb_off,
            iconFill: exclusive ? 1.0 : 0.0,
            onPressed: () {
              PlayService.instance.playbackService.useExclusiveMode(!exclusive);
            },
          );
        }
        return IconButton(
          tooltip: tooltip,
          onPressed: () {
            PlayService.instance.playbackService.useExclusiveMode(!exclusive);
          },
          icon: Center(
            child: Text(
              exclusive ? "Excl" : "Shrd",
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
            ),
          ),
          color: exclusive ? scheme.primary : scheme.onSecondaryContainer,
        );
      },
    );
  }
}

/// 开关音量平衡（响度归一化）。
class _VolumeBalanceSwitch extends StatelessWidget {
  const _VolumeBalanceSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        final enabled = playbackService.volumeBalanceEnabled;
        return IconButton(
          tooltip: "音量平衡；现在：${enabled ? "启用" : "禁用"}",
          onPressed: () async {
            playbackService.setVolumeBalance(!enabled);
            await AppPreference.instance.save();
          },
          icon: Icon(
            Symbols.graphic_eq,
            fill: enabled ? 1 : 0,
          ),
          color: enabled ? scheme.primary : scheme.onSecondaryContainer,
        );
      },
    );
  }
}

/// 正在播放页显示的当前音量平衡增益/状态。
class _NowPlayingBalanceStatus extends StatelessWidget {
  const _NowPlayingBalanceStatus();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.balanceGainDb,
        playbackService.balanceAnalyzing,
      ]),
      builder: (context, _) {
        if (!playbackService.volumeBalanceEnabled) {
          return const SizedBox.shrink();
        }
        final gainDb = playbackService.balanceGainDb.value;
        final analyzing = playbackService.balanceAnalyzing.value;
        final String status;
        if (analyzing) {
          status = "音量平衡：分析中…";
        } else if (gainDb != null) {
          final sign = gainDb >= 0 ? "+" : "";
          status = "音量平衡：$sign${gainDb.toStringAsFixed(1)} dB";
        } else if (playbackService.nowPlaying?.isRemote == true) {
          status = "音量平衡：仅支持本地音乐";
        } else {
          status = "音量平衡：暂无数据";
        }
        return Padding(
          padding: const EdgeInsets.only(right: 8.0),
          child: Text(
            status,
            style: TextStyle(
              fontSize: 12.0,
              color: scheme.onSecondaryContainer.withValues(alpha: 0.75),
            ),
          ),
        );
      },
    );
  }
}

class _NowPlayingMoreAction extends StatelessWidget {
  const _NowPlayingMoreAction();

  @override
  Widget build(BuildContext context) {
    final playbackService = context.watch<PlaybackService>();
    final nowPlaying = playbackService.nowPlaying;

    final moreIcon =
        Platform.isAndroid ? Symbols.more_horiz : Symbols.more_vert;
    if (nowPlaying == null) {
      return Platform.isAndroid
          ? SaltIconButton(tooltip: "更多", onPressed: null, icon: moreIcon)
          : IconButton(
              tooltip: "更多",
              onPressed: null,
              icon: Icon(moreIcon),
              color: Theme.of(context).colorScheme.onSecondaryContainer,
            );
    }

    if (Platform.isAndroid) {
      // 安卓端：弹出 Salt Player 风格底部面板（添加到歌单 / 下一首播放 /
      // 分享 / 歌曲信息 / 隐藏歌曲 / 永久删除）
      return SaltIconButton(
        tooltip: "更多",
        onPressed: () => showNowPlayingMorePage(context, nowPlaying),
        icon: moreIcon,
      );
    }

    return MenuAnchor(
      menuChildren: [
        SubmenuButton(
          menuChildren: List.generate(
            nowPlaying.splitedArtists.length,
            (i) {
              final name = nowPlaying.splitedArtists[i];
              return MenuItemButton(
                onPressed: () {
                  final artist = AudioLibrary.instance.artistCollection[name];
                  if (artist == null) {
                    showTextOnSnackBar("本地音乐库中没有该艺术家");
                    return;
                  }
                  // 播放页位于 Shell 之外，直接 push 栏目子路由会重复构建 Shell；
                  // 使用 go 切换到艺术家详情页。
                  context.go(app_paths.ARTIST_DETAIL_PAGE, extra: artist);
                },
                leadingIcon: const Icon(Symbols.people),
                child: Text(name),
              );
            },
          ),
          child: const Text("艺术家"),
        ),
        MenuItemButton(
          onPressed: () {
            final album =
                AudioLibrary.instance.albumCollection[nowPlaying.album];
            if (album == null) {
              showTextOnSnackBar("本地音乐库中没有该专辑");
              return;
            }
            context.go(app_paths.ALBUM_DETAIL_PAGE, extra: album);
          },
          leadingIcon: const Icon(Symbols.album),
          child: Text(nowPlaying.album),
        ),
        MenuItemButton(
          onPressed: () {
            // 使用播放页自己的子路由展示歌曲信息，返回时回到播放页；
            // 不再 push 挂在主 Shell 下的 /audios/detail，避免重复 Shell 冲突。
            context.push(app_paths.NOW_PLAYING_DETAIL_PAGE, extra: nowPlaying);
          },
          leadingIcon: const Icon(Symbols.info),
          child: const Text("详细信息"),
        ),
      ],
      builder: (context, controller, _) {
        void onPressed() {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        }

        if (Platform.isAndroid) {
          return SaltIconButton(
            tooltip: "更多",
            onPressed: onPressed,
            icon: moreIcon,
          );
        }
        return IconButton(
          tooltip: "更多",
          onPressed: onPressed,
          icon: Icon(moreIcon),
          color: Theme.of(context).colorScheme.onSecondaryContainer,
        );
      },
    );
  }
}

class _DesktopLyricSwitch extends StatelessWidget {
  const _DesktopLyricSwitch();

  @override
  Widget build(BuildContext context) {
    // 桌面歌词仅 Windows 支持
    if (!Platform.isWindows) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: PlayService.instance.desktopLyricService,
      builder: (context, _) {
        final desktopLyricService = PlayService.instance.desktopLyricService;
        return FutureBuilder(
          future: desktopLyricService.desktopLyric,
          builder: (context, snapshot) => IconButton(
            tooltip: "桌面歌词；现在：${snapshot.data == null ? "禁用" : "启用"}",
            onPressed: snapshot.data == null
                ? desktopLyricService.startDesktopLyric
                : desktopLyricService.isLocked
                    ? desktopLyricService.sendUnlockMessage
                    : desktopLyricService.killDesktopLyric,
            icon: snapshot.connectionState == ConnectionState.done
                ? Icon(
                    desktopLyricService.isLocked ? Symbols.lock : Symbols.toast,
                    fill: snapshot.data == null ? 0 : 1,
                  )
                : const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(),
                  ),
            color: scheme.onSecondaryContainer,
          ),
        );
      },
    );
  }
}

class _NowPlayingVolDspSlider extends StatefulWidget {
  const _NowPlayingVolDspSlider();

  @override
  State<_NowPlayingVolDspSlider> createState() =>
      _NowPlayingVolDspSliderState();
}

class _NowPlayingVolDspSliderState extends State<_NowPlayingVolDspSlider> {
  final playbackService = PlayService.instance.playbackService;
  late final dragVolDsp = ValueNotifier(playbackService.volumeDsp);
  bool isDragging = false;

  @override
  void dispose() {
    dragVolDsp.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return MenuAnchor(
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
      ),
      menuChildren: [
        SizedBox(
          width: 240.0,
          child: SliderTheme(
            data: const SliderThemeData(
              showValueIndicator: ShowValueIndicator.always,
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                dragVolDsp,
                playbackService.volumeDspNotifier,
              ]),
              builder: (context, _) {
                final displayVol = (isDragging
                        ? dragVolDsp.value
                        : playbackService.volumeDspNotifier.value)
                    .clamp(0.0, 1.0);
                return Slider(
                  thumbColor: scheme.primary,
                  activeColor: scheme.primary,
                  inactiveColor: scheme.outline,
                  min: 0.0,
                  max: 1.0,
                  value: displayVol,
                  label: "${(displayVol * 100).round()}",
                  onChangeStart: (value) {
                    isDragging = true;
                    dragVolDsp.value = value;
                    playbackService.setVolumeDsp(value);
                  },
                  onChanged: (value) {
                    dragVolDsp.value = value;
                    playbackService.setVolumeDsp(value);
                  },
                  onChangeEnd: (value) {
                    isDragging = false;
                    dragVolDsp.value = value;
                    playbackService.setVolumeDsp(value, save: true);
                  },
                );
              },
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: "音量",
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        icon: const Icon(Symbols.volume_up),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

class _NowPlayingPlayModeSwitch extends StatelessWidget {
  const _NowPlayingPlayModeSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    if (Platform.isAndroid) {
      // 安卓端统一单按钮循环切换：列表循环 → 单曲循环 → 随机播放 → 顺序播放，
      // 解决竖屏播放页缺失随机入口、以及随机与单曲循环状态冲突的问题。
      return ListenableBuilder(
        listenable: Listenable.merge([
          playbackService.playMode,
          playbackService.shuffle,
        ]),
        builder: (context, _) {
          final mode = playbackService.unifiedPlayMode;
          final icon = switch (mode) {
            UnifiedPlayMode.loop => Symbols.repeat,
            UnifiedPlayMode.singleLoop => Symbols.repeat_one,
            UnifiedPlayMode.shuffle => Symbols.shuffle,
            UnifiedPlayMode.forward => Symbols.playlist_play,
          };
          final active = mode != UnifiedPlayMode.forward;
          return SaltIconButton(
            tooltip: "播放模式：${mode.label}",
            active: active,
            icon: icon,
            iconFill: active ? 1.0 : 0.0,
            onPressed: () {
              final next = playbackService.cycleUnifiedPlayMode();
              showQuickToast(context, "播放模式：${next.label}");
            },
          );
        },
      );
    }

    return ValueListenableBuilder(
      valueListenable: playbackService.playMode,
      builder: (context, playMode, _) {
        late IconData result;
        if (playMode == PlayMode.forward) {
          result = Symbols.repeat;
        } else if (playMode == PlayMode.loop) {
          result = Symbols.repeat_on;
        } else {
          result = Symbols.repeat_one_on;
        }

        void onPressed() {
          if (playMode == PlayMode.forward) {
            playbackService.setPlayMode(PlayMode.loop);
          } else if (playMode == PlayMode.loop) {
            playbackService.setPlayMode(PlayMode.singleLoop);
          } else {
            playbackService.setPlayMode(PlayMode.forward);
          }
        }

        final tooltip = "播放模式；现在：${switch (playMode) {
          PlayMode.forward => "顺序播放",
          PlayMode.loop => "列表循环",
          PlayMode.singleLoop => "单曲循环",
        }}";

        return IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(result),
          color: scheme.onSecondaryContainer,
        );
      },
    );
  }
}

class _NowPlayingShuffleSwitch extends StatelessWidget {
  const _NowPlayingShuffleSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder(
      valueListenable: playbackService.shuffle,
      builder: (context, shuffle, _) => IconButton(
        tooltip: "随机；现在：${shuffle ? "启用" : "禁用"}",
        onPressed: () {
          playbackService.useShuffle(!shuffle);
        },
        icon: Icon(shuffle ? Symbols.shuffle_on : Symbols.shuffle),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

/// previous audio, pause/resume, next audio
class _NowPlayingMainControls extends StatelessWidget {
  const _NowPlayingMainControls();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    final pixel = isPixelUi;

    if (Platform.isAndroid) {
      // Salt Player 风格：两侧上一曲/下一曲为精致圆形浅底按钮，
      // 中间播放键为高亮色实心圆 + 柔和光晕，层次更清晰。
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SaltIconButton(
            tooltip: "上一曲",
            onPressed: playbackService.lastAudio,
            icon: Symbols.skip_previous,
            iconSize: 26.0,
            iconFill: 1.0,
            size: 48.0,
            circle: true,
          ),
          const SizedBox(width: 32.0),
          StreamBuilder(
            stream: playbackService.playerStateStream,
            initialData: playbackService.playerState,
            builder: (context, snapshot) {
              final playerState = snapshot.data!;
              final onTap = switch (playerState) {
                PlayerState.playing => playbackService.pause,
                PlayerState.completed => playbackService.playAgain,
                _ => playbackService.start,
              };
              return Tooltip(
                message: playerState == PlayerState.playing ? "暂停" : "播放",
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: scheme.primary,
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.28),
                        blurRadius: 18.0,
                        offset: const Offset(0.0, 6.0),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: onTap,
                      child: SizedBox(
                        width: 68.0,
                        height: 68.0,
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            switchInCurve: Curves.easeOutBack,
                            switchOutCurve: Curves.easeIn,
                            transitionBuilder: (child, animation) =>
                                ScaleTransition(
                              scale: animation,
                              child: FadeTransition(
                                opacity: animation,
                                child: child,
                              ),
                            ),
                            child: Icon(
                              playerState == PlayerState.playing
                                  ? Symbols.pause
                                  : Symbols.play_arrow,
                              key: ValueKey(playerState == PlayerState.playing),
                              size: 38.0,
                              fill: 1,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(width: 32.0),
          SaltIconButton(
            tooltip: "下一曲",
            onPressed: playbackService.nextAudio,
            icon: Symbols.skip_next,
            iconSize: 26.0,
            iconFill: 1.0,
            size: 48.0,
            circle: true,
          ),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: "上一曲",
          onPressed: playbackService.lastAudio,
          icon: const Icon(Symbols.skip_previous),
          iconSize: pixel ? 32.0 : null,
          color: pixel ? scheme.onSecondaryContainer : null,
          style: pixel
              ? null
              : LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
        SizedBox(width: pixel ? 24.0 : 12.0),
        StreamBuilder(
          stream: playbackService.playerStateStream,
          initialData: playbackService.playerState,
          builder: (context, snapshot) {
            final playerState = snapshot.data!;
            late void Function() onTap;
            if (playerState == PlayerState.playing) {
              onTap = playbackService.pause;
            } else if (playerState == PlayerState.completed) {
              onTap = playbackService.playAgain;
            } else {
              onTap = playbackService.start;
            }

            return IconButton(
              tooltip: playerState == PlayerState.playing ? "暂停" : "播放",
              onPressed: onTap,
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  playerState == PlayerState.playing
                      ? Symbols.pause
                      : Symbols.play_arrow,
                  key: ValueKey(playerState == PlayerState.playing),
                  fill: 1,
                ),
              ),
              iconSize: pixel ? 46.0 : null,
              color: pixel ? scheme.primary : null,
              style: pixel
                  ? null
                  : LargeFilledIconButtonStyle(primary: true, scheme: scheme),
            );
          },
        ),
        SizedBox(width: pixel ? 24.0 : 12.0),
        IconButton(
          tooltip: "下一曲",
          onPressed: playbackService.nextAudio,
          icon: const Icon(Symbols.skip_next),
          iconSize: pixel ? 32.0 : null,
          color: pixel ? scheme.onSecondaryContainer : null,
          style: pixel
              ? null
              : LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
      ],
    );
  }
}

/// suiggly slider, position and length
class _NowPlayingSlider extends StatefulWidget {
  const _NowPlayingSlider();

  @override
  State<_NowPlayingSlider> createState() => _NowPlayingSliderState();
}

class _NowPlayingSliderState extends State<_NowPlayingSlider> {
  final dragPosition = ValueNotifier(0.0);
  final displayPosition = ValueNotifier(0.0);

  /// 是否正在播放：波浪进度条只在播放时流动，暂停时静止以节省渲染开销。
  final ValueNotifier<bool> _playing = ValueNotifier(false);
  bool isDragging = false;
  StreamSubscription<double>? _positionSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastPos = -1;

  @override
  void initState() {
    super.initState();
    final playbackService = PlayService.instance.playbackService;
    displayPosition.value = playbackService.position;
    _lastPos = displayPosition.value;
    _playing.value = playbackService.playerState == PlayerState.playing;
    _playerStateSub = playbackService.playerStateStream.listen((state) {
      final playing = state == PlayerState.playing;
      if (_playing.value != playing) _playing.value = playing;
    });
    // 进度条与时间文字只需约 4Hz 刷新（时间精确到秒、滑块视觉平滑），
    // 避免按播放器 20Hz 的进度流重建/重绘整个播放页。
    _positionSub = playbackService.positionStream.listen((pos) {
      final now = DateTime.now();
      final jumped = _lastPos < 0 || (pos - _lastPos).abs() > 0.5;
      if (jumped || now.difference(_lastUpdate).inMilliseconds >= 250) {
        _lastUpdate = now;
        _lastPos = pos;
        displayPosition.value = pos;
      }
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _playerStateSub?.cancel();
    _playing.dispose();
    dragPosition.dispose();
    displayPosition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: playbackService,
        builder: (context, _) {
          final nowPlayingLength = playbackService.length;
          final hasLength = nowPlayingLength.isFinite && nowPlayingLength > 0;
          final maxValue = hasLength ? nowPlayingLength : 1.0;
          void onChangeStart(double value) {
            isDragging = true;
            dragPosition.value = value;
          }

          void onChangeEnd(double value) {
            final target = value.clamp(0.0, maxValue).toDouble();
            // 立即刷新显示，避免松手后滑块回弹到旧位置
            displayPosition.value = target;
            _lastPos = target;
            _lastUpdate = DateTime.now();
            setState(() {
              isDragging = false;
            });
            playbackService.seek(target);
          }

          return Column(
            children: [
              if (Platform.isAndroid)
                // Google Pixel 风格波浪进度条：加粗的流动波浪轨道 + 圆形滑块
                ValueListenableBuilder<bool>(
                  valueListenable: _playing,
                  builder: (context, playing, _) =>
                      ValueListenableBuilder<double>(
                    valueListenable: displayPosition,
                    builder: (context, pos, _) =>
                        ValueListenableBuilder<double>(
                      valueListenable: dragPosition,
                      builder: (context, drag, _) {
                        final safePos = pos.clamp(0.0, maxValue).toDouble();
                        final dragValue = drag.clamp(0.0, maxValue).toDouble();
                        return WavyProgressSlider(
                          value: isDragging ? dragValue : safePos,
                          max: maxValue,
                          activeColor: scheme.primary,
                          inactiveColor: scheme.onSecondaryContainer
                              .withValues(alpha: 0.26),
                          thumbColor: scheme.primary,
                          animating: playing,
                          onChangeStart: onChangeStart,
                          onChanged: (value) => dragPosition.value = value,
                          onChangeEnd: onChangeEnd,
                        );
                      },
                    ),
                  ),
                )
              else
                SliderTheme(
                  data: const SliderThemeData(
                    showValueIndicator: ShowValueIndicator.always,
                  ),
                  child: ValueListenableBuilder<double>(
                    valueListenable: displayPosition,
                    builder: (context, pos, _) =>
                        ValueListenableBuilder<double>(
                      valueListenable: dragPosition,
                      builder: (context, drag, _) {
                        final safePos = pos.clamp(0.0, maxValue).toDouble();
                        final dragValue = drag.clamp(0.0, maxValue).toDouble();
                        return Slider(
                          thumbColor: scheme.primary,
                          activeColor: scheme.primary,
                          inactiveColor: scheme.outline,
                          min: 0.0,
                          max: maxValue,
                          value: isDragging ? dragValue : safePos,
                          label: Duration(
                            milliseconds: (dragValue * 1000).toInt(),
                          ).toStringHMMSS(),
                          onChangeStart: onChangeStart,
                          onChanged: (value) {
                            dragPosition.value = value;
                          },
                          onChangeEnd: onChangeEnd,
                        );
                      },
                    ),
                  ),
                ),
              SizedBox(height: Platform.isAndroid ? 4.0 : 0.0),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: Platform.isAndroid ? 10.0 : 24.0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: displayPosition,
                      builder: (context, pos, _) => Text(
                        Platform.isAndroid
                            ? _saltTimeText(pos)
                            : Duration(
                                milliseconds: (pos * 1000).toInt(),
                              ).toStringHMMSS(),
                        style: TextStyle(
                          color: scheme.onSecondaryContainer
                              .withValues(alpha: 0.86),
                          fontSize: Platform.isAndroid ? 12.0 : null,
                          fontWeight:
                              Platform.isAndroid ? FontWeight.w500 : null,
                        ),
                      ),
                    ),
                    Text(
                      Platform.isAndroid
                          ? _saltTimeText(hasLength ? nowPlayingLength : 0.0)
                          : Duration(
                              milliseconds:
                                  ((hasLength ? nowPlayingLength : 0.0) * 1000)
                                      .toInt(),
                            ).toStringHMMSS(),
                      style: TextStyle(
                        color:
                            scheme.onSecondaryContainer.withValues(alpha: 0.86),
                        fontSize: Platform.isAndroid ? 12.0 : null,
                        fontWeight: Platform.isAndroid ? FontWeight.w500 : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 正在播放页主视图：顶部歌名与艺术家、大圆角封面、底部音频信息。
class _NowPlayingInfo extends StatefulWidget {
  const _NowPlayingInfo();

  @override
  State<_NowPlayingInfo> createState() => __NowPlayingInfoState();
}

class __NowPlayingInfoState extends State<_NowPlayingInfo> {
  final playbackService = PlayService.instance.playbackService;
  Future<ImageProvider<Object>?>? nowPlayingCover;
  Audio? _coverTrack;

  void updateCover() {
    final np = playbackService.nowPlaying;
    // 仅切歌时更换封面 Future，避免音量等状态变化导致封面重新加载闪烁
    if (identical(np, _coverTrack)) return;
    _coverTrack = np;
    setState(() {
      nowPlayingCover = np?.largeCover;
    });
  }

  @override
  void initState() {
    super.initState();
    playbackService.addListener(updateCover);
    _coverTrack = playbackService.nowPlaying;
    nowPlayingCover = playbackService.nowPlaying?.largeCover;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final nowPlaying = playbackService.nowPlaying;

    final placeholder = Center(
      child: Icon(
        Symbols.broken_image,
        size: 96.0,
        color: scheme.onSecondaryContainer,
      ),
    );

    const loadingWidget = Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2.0),
      ),
    );

    final Widget cover = nowPlayingCover == null
        ? placeholder
        : FutureBuilder(
            future: nowPlayingCover,
            builder: (context, snapshot) {
              final Widget content = switch (snapshot.connectionState) {
                ConnectionState.done => snapshot.data == null
                    ? placeholder
                    : Image(
                        image: snapshot.data!,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => placeholder,
                      ),
                _ => loadingWidget,
              };
              // 切歌 / 封面加载完成时交叉淡入
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: KeyedSubtree(
                  key: ValueKey(
                    "${nowPlaying?.path ?? ''}-${snapshot.connectionState == ConnectionState.done ? (snapshot.data != null ? 'img' : 'none') : 'loading'}",
                  ),
                  child: content,
                ),
              );
            },
          );

    final Widget coverBox = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0),
      child: Center(
        child: AspectRatio(
          aspectRatio: 1.0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24.0),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 24.0,
                  offset: const Offset(0.0, 10.0),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24.0),
              child: RepaintBoundary(child: cover),
            ),
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _NowPlayingTitleBar(centered: true),
        const SizedBox(height: 8.0),
        Expanded(child: coverBox),
        const SizedBox(height: 10.0),
        const _NowPlayingMetaText(),
        const SizedBox(height: 2.0),
      ],
    );
  }

  @override
  void dispose() {
    playbackService.removeListener(updateCover);
    super.dispose();
  }
}

/// 安卓播放页时间格式：mm:ss（超过一小时为 h:mm:ss）。
String _saltTimeText(double seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds : 0.0;
  final d = Duration(milliseconds: (total * 1000).toInt());
  final m = d.inMinutes.remainder(60).toString().padLeft(2, "0");
  final s = d.inSeconds.remainder(60).toString().padLeft(2, "0");
  if (d.inHours > 0) return "${d.inHours}:$m:$s";
  return "$m:$s";
}

/// 封面下方展示的音频信息，如「AAudio  FLAC  44.1 kHz  830 kbps」
String _nowPlayingMetaText(Audio? nowPlaying) {
  if (nowPlaying == null) return "";
  final playbackService = PlayService.instance.playbackService;
  final parts = <String>[];
  if (Platform.isAndroid) {
    if (playbackService.exclusiveMode.value) {
      // USB 独占（位完美）：显示实际直通格式（兼容 PCM 与 DSD）
      parts.add("USB 独占");
      final st = playbackService.usbStatus.value;
      if (st != null && st.rate > 0) {
        if (st.isDsdPassthrough) {
          parts.add(st.formatLabel);
        } else {
          parts.add(st.rateLabel);
          parts.add("${st.bitDepth} bit");
        }
      }
    } else {
      // 显示当前安卓音频输出后端（共享/Direct PCM）
      final mode = playbackService.androidOutput.value;
      parts.add(mode == AndroidAudioOutput.direct ? "Direct PCM" : mode.label);
    }
  }
  if (!nowPlaying.isRemote) {
    final dot = nowPlaying.path.lastIndexOf('.');
    if (dot >= 0 && dot < nowPlaying.path.length - 1) {
      final ext = nowPlaying.path.substring(dot + 1).toUpperCase();
      if (ext.length <= 5) parts.add(ext);
    }
  }
  if (nowPlaying.sampleRate != null) {
    parts.add("${(nowPlaying.sampleRate! / 1000).toStringAsFixed(1)} kHz");
  }
  if (nowPlaying.bitrate != null) {
    parts.add("${nowPlaying.bitrate} kbps");
  }
  return parts.join("  ");
}

/// 正在播放页标题行：歌名、艺术家与可选的右上角歌词按钮。
class _NowPlayingTitleBar extends StatelessWidget {
  const _NowPlayingTitleBar({
    this.onLyricsTap,
    this.lyricsActive = false,
    this.centered = false,
  });

  final VoidCallback? onLyricsTap;

  /// 当前是否处于歌词视图（按钮高亮）
  final bool lyricsActive;

  /// 歌名与艺术家是否水平居中对齐（PC 端封面视图使用）
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return Padding(
      padding: centered
          ? const EdgeInsets.fromLTRB(24.0, 4.0, 24.0, 0.0)
          : const EdgeInsets.fromLTRB(20.0, 4.0, 16.0, 0.0),
      child: ListenableBuilder(
        listenable: playbackService,
        builder: (context, _) {
          final nowPlaying = playbackService.nowPlaying;
          return Row(
            children: [
              Expanded(
                child: Align(
                  alignment: centered ? Alignment.center : Alignment.centerLeft,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: Column(
                      key: ValueKey(nowPlaying?.path ?? "empty"),
                      crossAxisAlignment: centered
                          ? CrossAxisAlignment.center
                          : CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          nowPlaying == null
                              ? "Coriander Music"
                              : nowPlaying.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: centered ? TextAlign.center : null,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontSize: Platform.isAndroid ? 23.0 : 22.0,
                            fontWeight: Platform.isAndroid
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2.0),
                        Text(
                          nowPlaying == null
                              ? "Enjoy Music"
                              : Platform.isAndroid
                                  ? nowPlaying.artist
                                  : "${nowPlaying.artist} - ${nowPlaying.album}",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: centered ? TextAlign.center : null,
                          style: TextStyle(
                            color: scheme.onSurface.withValues(alpha: 0.66),
                            fontSize: Platform.isAndroid ? 13.5 : 13.0,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (onLyricsTap != null)
                SaltIconButton(
                  tooltip: "歌词",
                  onPressed: onLyricsTap,
                  active: lyricsActive,
                  size: 42.0,
                  iconSize: Platform.isAndroid ? 22.0 : 24.0,
                  icon: Platform.isAndroid ? Symbols.sensors : Symbols.lyrics,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 正在播放页的音频信息行（「AAudio  FLAC  44.1 kHz  830 kbps」），无信息时不占位。
class _NowPlayingMetaText extends StatelessWidget {
  const _NowPlayingMetaText({this.horizontalPadding = 24.0});

  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.exclusiveMode,
        playbackService.usbStatus,
        playbackService.directPcmStatus,
        playbackService.androidOutput,
      ]),
      builder: (context, _) {
        final meta = _nowPlayingMetaText(playbackService.nowPlaying);
        if (meta.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: InkWell(
            borderRadius: BorderRadius.circular(999.0),
            onTap: () => showSignalPathSheet(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 8.0,
                vertical: 3.0,
              ),
              child: Text(
                meta,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.86),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 安卓竖屏 Salt Player 风格播放页主视图：
/// 大圆角方形封面（居中、投影） + 下方两行当前歌词预览。
class _SaltNowPlayingMain extends StatefulWidget {
  const _SaltNowPlayingMain({super.key, this.coverOnly = false});

  /// 仅显示封面（横屏左栏使用）
  final bool coverOnly;

  @override
  State<_SaltNowPlayingMain> createState() => _SaltNowPlayingMainState();
}

class _SaltNowPlayingMainState extends State<_SaltNowPlayingMain> {
  final playbackService = PlayService.instance.playbackService;
  Future<ImageProvider<Object>?>? nowPlayingCover;
  Audio? _coverTrack;

  void updateCover() {
    final np = playbackService.nowPlaying;
    // 仅切歌时更换封面 Future：USB 独占下调节音量会频繁 notifyListeners，
    // 若无条件重建 largeCover Future，FutureBuilder 会短暂进入 loading，
    // AnimatedSwitcher 切到转圈再切回封面，表现为歌曲图片闪烁。
    if (identical(np, _coverTrack)) return;
    _coverTrack = np;
    setState(() {
      nowPlayingCover = np?.largeCover;
    });
  }

  @override
  void initState() {
    super.initState();
    playbackService.addListener(updateCover);
    _coverTrack = playbackService.nowPlaying;
    nowPlayingCover = playbackService.nowPlaying?.largeCover;
  }

  @override
  void dispose() {
    playbackService.removeListener(updateCover);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final nowPlaying = playbackService.nowPlaying;

    final placeholder = Center(
      child: Icon(
        Symbols.broken_image,
        size: 96.0,
        color: scheme.onSecondaryContainer.withValues(alpha: 0.5),
      ),
    );

    const loadingWidget = Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2.0),
      ),
    );

    final Widget cover = nowPlayingCover == null
        ? placeholder
        : FutureBuilder(
            future: nowPlayingCover,
            builder: (context, snapshot) {
              final Widget content = switch (snapshot.connectionState) {
                ConnectionState.done => snapshot.data == null
                    ? placeholder
                    : Image(
                        image: snapshot.data!,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => placeholder,
                      ),
                _ => loadingWidget,
              };
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: KeyedSubtree(
                  key: ValueKey(
                    "${nowPlaying?.path ?? ''}-${snapshot.connectionState == ConnectionState.done ? (snapshot.data != null ? 'img' : 'none') : 'loading'}",
                  ),
                  child: content,
                ),
              );
            },
          );

    final Widget coverBox = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28.0),
      child: Center(
        child: AspectRatio(
          aspectRatio: 1.0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14.0),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.26),
                  blurRadius: 28.0,
                  offset: const Offset(0.0, 12.0),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14.0),
              child: RepaintBoundary(child: cover),
            ),
          ),
        ),
      ),
    );

    if (widget.coverOnly) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: coverBox,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6.0),
        Expanded(child: coverBox),
        const SizedBox(height: 4.0),
        const _NowPlayingLyricPreview(),
        const SizedBox(height: 2.0),
      ],
    );
  }
}

/// 主视图封面下方的两行歌词预览：
/// 第一行为当前歌词（逐字歌词按播放进度高亮，已唱部分亮、未唱部分暗），
/// 第二行为下一句歌词（弱化显示）。无歌词时不占位。
class _NowPlayingLyricPreview extends StatelessWidget {
  const _NowPlayingLyricPreview();

  static String _plainText(LyricLine line) {
    if (line is SyncLyricLine) return line.content;
    if (line is LrcLine) {
      if (line.isBlank) return "";
      return line.content.split("┃").first;
    }
    return "";
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textColor = scheme.onSecondaryContainer;
    final lyricService = PlayService.instance.lyricService;
    final playbackService = PlayService.instance.playbackService;

    return SizedBox(
      height: 68.0,
      child: ListenableBuilder(
        listenable: lyricService,
        builder: (context, _) => FutureBuilder<Lyric?>(
          future: lyricService.currLyricFuture,
          builder: (context, snapshot) {
            final lyric = snapshot.data;
            if (snapshot.connectionState != ConnectionState.done ||
                lyric == null ||
                lyric.lines.isEmpty) {
              return const SizedBox.shrink();
            }
            return StreamBuilder<int>(
              stream: lyricService.lyricLineStream,
              builder: (context, _) {
                final posMs = playbackService.position * 1000;
                var idx = lyric.lines.lastIndexWhere(
                    (l) => l.start.inMilliseconds <= posMs + 30);
                if (idx < 0) idx = 0;
                var curr = lyric.lines[idx];
                if (_plainText(curr).trim().isEmpty) {
                  // 间奏 / 空白行：取下一句非空歌词作为当前行
                  for (var i = idx + 1; i < lyric.lines.length; i++) {
                    if (_plainText(lyric.lines[i]).trim().isNotEmpty) {
                      idx = i;
                      curr = lyric.lines[i];
                      break;
                    }
                  }
                }
                // 找下一句非空歌词
                LyricLine? next;
                for (var i = idx + 1; i < lyric.lines.length; i++) {
                  if (_plainText(lyric.lines[i]).trim().isNotEmpty) {
                    next = lyric.lines[i];
                    break;
                  }
                }

                final Widget currentLine =
                    curr is SyncLyricLine && curr.words.isNotEmpty
                        ? _buildKaraokeLine(curr, textColor, playbackService)
                        : Text(
                            _plainText(curr).isEmpty ? "♪" : _plainText(curr),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: textColor,
                              fontSize: 17.5,
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                            ),
                          );

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: SizedBox(
                        height: 46.0,
                        child: ClipRect(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 380),
                            reverseDuration: const Duration(milliseconds: 300),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            layoutBuilder: (currentChild, previousChildren) =>
                                Stack(
                              alignment: Alignment.bottomLeft,
                              children: [
                                ...previousChildren,
                                if (currentChild != null) currentChild,
                              ],
                            ),
                            transitionBuilder: _lyricSwitchTransition,
                            child: KeyedSubtree(
                              key: ValueKey(
                                "cur-${curr.start.inMilliseconds}-${_plainText(curr)}",
                              ),
                              child: currentLine,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: SizedBox(
                        height: 18.0,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          reverseDuration: const Duration(milliseconds: 240),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                            alignment: Alignment.centerLeft,
                            children: [
                              ...previousChildren,
                              if (currentChild != null) currentChild,
                            ],
                          ),
                          transitionBuilder: _lyricSwitchTransition,
                          child: next == null
                              ? const SizedBox.shrink(
                                  key: ValueKey("next-empty"),
                                )
                              : Align(
                                  key: ValueKey(
                                    "next-${next.start.inMilliseconds}-${_plainText(next)}",
                                  ),
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _plainText(next),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: textColor.withValues(alpha: 0.45),
                                      fontSize: 14.0,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// 歌词切换动画：新歌词从下方向上滑入并淡入，旧歌词向上滑出并淡出。
  static Widget _lyricSwitchTransition(
    Widget child,
    Animation<double> animation,
  ) {
    final outgoing = animation.status == AnimationStatus.reverse;
    final position = outgoing
        ? Tween(begin: const Offset(0.0, -0.55), end: Offset.zero)
            .animate(animation)
        : Tween(begin: const Offset(0.0, 0.55), end: Offset.zero)
            .animate(animation);
    return FadeTransition(
      opacity: animation,
      child: SlideTransition(position: position, child: child),
    );
  }

  Widget _buildKaraokeLine(
    SyncLyricLine line,
    Color textColor,
    PlaybackService playbackService,
  ) {
    return StreamBuilder<double>(
      stream: playbackService.positionStream,
      initialData: playbackService.position,
      builder: (context, snapshot) {
        final posInMs = (snapshot.data ?? 0) * 1000;
        return Wrap(
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final word in line.words)
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) {
                  final posFromWordStart =
                      max(posInMs - word.start.inMilliseconds, 0);
                  final progress = word.length.inMilliseconds <= 0
                      ? 1.0
                      : min(posFromWordStart / word.length.inMilliseconds, 1.0);
                  return LinearGradient(
                    colors: [
                      textColor,
                      textColor,
                      textColor.withValues(alpha: 0.42),
                      textColor.withValues(alpha: 0.42),
                    ],
                    stops: [0, progress, progress, 1],
                  ).createShader(bounds);
                },
                child: Text(
                  word.content,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 底部功能行的音量平衡按钮：图标 + 下方「RG -11.88 dB」响度增益标签。
class _SaltBalanceButton extends StatelessWidget {
  const _SaltBalanceButton();

  @override
  Widget build(BuildContext context) {
    final playbackService = PlayService.instance.playbackService;
    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.exclusiveMode,
        playbackService.usbStatus,
        playbackService.balanceGainDb,
        playbackService.balanceAnalyzing,
      ]),
      builder: (context, _) {
        final enabled = playbackService.volumeBalanceEnabled;
        final bypassed = playbackService.volumeBalanceBypassedByExclusive;
        final gain = playbackService.balanceGainDb.value;
        final analyzing = playbackService.balanceAnalyzing.value;
        String status = "禁用";
        if (enabled) {
          if (bypassed) {
            status = "已开启（USB 独占硬件音量/位完美期间旁路）";
          } else if (analyzing) {
            status = "启用（分析中…）";
          } else if (gain != null) {
            final sign = gain >= 0 ? "+" : "";
            status = "启用（RG $sign${gain.toStringAsFixed(2)} dB）";
          } else {
            status = "启用";
          }
        }
        return SaltIconButton(
          tooltip: "音量平衡；现在：$status",
          active: enabled && !bypassed,
          icon: Symbols.graphic_eq,
          iconFill: (enabled && !bypassed) ? 1.0 : 0.0,
          onPressed: () async {
            playbackService.setVolumeBalance(!enabled);
            await AppPreference.instance.save();
          },
        );
      },
    );
  }
}

/// 定时关闭（睡眠定时）按钮：菜单选择时长，倒计时结束自动暂停播放。
class _SleepTimerButton extends StatelessWidget {
  const _SleepTimerButton();

  @override
  Widget build(BuildContext context) {
    const options = <(String, int)>[
      ("关闭定时", 0),
      ("15 分钟", 15),
      ("30 分钟", 30),
      ("1 小时", 60),
      ("2 小时", 120),
    ];
    return ValueListenableBuilder<Duration?>(
      valueListenable: SleepTimer.instance.remaining,
      builder: (context, remaining, _) {
        final active = remaining != null;
        final mins = remaining == null ? 0 : (remaining.inSeconds / 60).ceil();
        return MenuAnchor(
          menuChildren: [
            for (final (label, value) in options)
              MenuItemButton(
                leadingIcon: Icon(
                  active && value == 0 ? Symbols.timer_off : Symbols.timer,
                ),
                onPressed: () => SleepTimer.instance
                    .set(value == 0 ? null : Duration(minutes: value)),
                child: Text(label),
              ),
          ],
          builder: (context, controller, _) => SaltIconButton(
            tooltip: active ? "定时关闭：剩余约 $mins 分钟" : "定时关闭",
            active: active,
            icon: Symbols.timer,
            iconFill: active ? 1.0 : 0.0,
            onPressed: () {
              if (controller.isOpen) {
                controller.close();
              } else {
                controller.open();
              }
            },
          ),
        );
      },
    );
  }
}
