// ignore_for_file: camel_case_types

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/pixel_ui.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/page/now_playing_page/component/current_playlist_view.dart';
import 'package:coriander_player/page/now_playing_page/component/filled_icon_button_style.dart';
import 'package:coriander_player/page/now_playing_page/component/vertical_lyric_view.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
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

class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  final playbackService = PlayService.instance.playbackService;
  ImageProvider<Object>? nowPlayingCover;

  void updateCover() {
    playbackService.nowPlaying?.cover.then((cover) {
      if (mounted) {
        setState(() {
          nowPlayingCover = cover;
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    playbackService.addListener(updateCover);
    updateCover();
  }

  @override
  void dispose() {
    playbackService.removeListener(updateCover);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final scheme = theme.colorScheme;

    return ListenableBuilder(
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
          // 播放页字体按模式取色：浅色模式黑色字体、深色模式白色字体；
          // 当前歌词 / 当前播放项 / 播放键 / 进度条等强调色同样跟随模式取色。
          final isDark = brightness == Brightness.dark;
          final textColor = isDark ? Colors.white : Colors.black;
          pageTheme = theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(
              secondaryContainer: Colors.transparent,
              onSecondaryContainer: textColor,
              onSurface: textColor,
              onSurfaceVariant:
                  textColor.withValues(alpha: isDark ? 0.76 : 0.70),
              primary: textColor,
              onPrimary: isDark ? Colors.black : Colors.white,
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
              preferredSize: Size.fromHeight(56.0 + topPadding),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 56.0,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                    child: Row(
                      children: [
                        const NavBackBtn(),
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
                if (Platform.isAndroid && !bgActive)
                  // 未启用自定义背景：使用封面做与主页面一致的高斯模糊 + 表面遮罩
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: _NowPlayingBlurBackground(
                        image: nowPlayingCover,
                        blur: bg.glassBlur,
                        opacity: 1.0,
                        surfaceColor: theme.colorScheme.surface,
                        scrimColor: theme.colorScheme.surface
                            .withValues(alpha: bg.scrimOpacity),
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
                        padding: const EdgeInsets.only(top: 56.0),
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

class _ExclusiveModeSwitch extends StatelessWidget {
  const _ExclusiveModeSwitch();

  @override
  Widget build(BuildContext context) {
    // 安卓没有 WASAPI 独占模式，改为选择音频输出后端（AAudio / OpenSL ES / AudioTrack）
    if (Platform.isAndroid) return const _AndroidOutputModeSwitch();

    return ValueListenableBuilder(
      valueListenable: PlayService.instance.playbackService.wasapiExclusive,
      builder: (context, exclusive, _) => IconButton(
        tooltip: "独占模式；现在：${exclusive ? "启用" : "禁用"}",
        onPressed: () {
          PlayService.instance.playbackService.useExclusiveMode(!exclusive);
        },
        icon: Center(
          child: Text(
            exclusive ? "Excl" : "Shrd",
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }
}

/// 安卓音频输出后端选择按钮（AAudio / OpenSL ES / AudioTrack）。
class _AndroidOutputModeSwitch extends StatelessWidget {
  const _AndroidOutputModeSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<AndroidAudioOutput>(
      valueListenable: playbackService.androidOutput,
      builder: (context, mode, _) {
        final String shortLabel;
        switch (mode) {
          case AndroidAudioOutput.aaudio:
            shortLabel = "AAudio";
            break;
          case AndroidAudioOutput.opensles:
            shortLabel = "OpenSL";
            break;
          case AndroidAudioOutput.audiotrack:
            shortLabel = "Track";
            break;
        }
        return PopupMenuButton<AndroidAudioOutput>(
          tooltip: "音频输出模式；现在：${mode.label}",
          initialValue: mode,
          onSelected: (value) {
            playbackService.setAndroidOutput(value);
          },
          itemBuilder: (context) => [
            for (final item in AndroidAudioOutput.values)
              PopupMenuItem<AndroidAudioOutput>(
                value: item,
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: item == mode
                          ? Icon(Symbols.check, size: 18, color: scheme.primary)
                          : null,
                    ),
                    Text(item.label),
                  ],
                ),
              ),
          ],
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 8.0, vertical: 10.0),
            child: Text(
              shortLabel,
              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
            ),
          ),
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
    final scheme = Theme.of(context).colorScheme;

    if (nowPlaying == null) {
      return IconButton(
        tooltip: "更多",
        onPressed: null,
        icon: const Icon(Symbols.more_vert),
        color: scheme.onSecondaryContainer,
      );
    }

    return MenuAnchor(
      menuChildren: [
        SubmenuButton(
          menuChildren: List.generate(
            nowPlaying.splitedArtists.length,
            (i) => MenuItemButton(
              onPressed: () {
                final Artist artist = AudioLibrary
                    .instance.artistCollection[nowPlaying.splitedArtists[i]]!;
                context.pushReplacement(
                  app_paths.ARTIST_DETAIL_PAGE,
                  extra: artist,
                );
              },
              leadingIcon: const Icon(Symbols.people),
              child: Text(nowPlaying.splitedArtists[i]),
            ),
          ),
          child: const Text("艺术家"),
        ),
        MenuItemButton(
          onPressed: () {
            final Album album =
                AudioLibrary.instance.albumCollection[nowPlaying.album]!;
            context.pushReplacement(app_paths.ALBUM_DETAIL_PAGE, extra: album);
          },
          leadingIcon: const Icon(Symbols.album),
          child: Text(nowPlaying.album),
        ),
        MenuItemButton(
          onPressed: () {
            context.pushReplacement(app_paths.AUDIO_DETAIL_PAGE,
                extra: nowPlaying);
          },
          leadingIcon: const Icon(Symbols.info),
          child: const Text("详细信息"),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: "更多",
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        icon: const Icon(Symbols.more_vert),
        color: scheme.onSecondaryContainer,
      ),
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
  final dragVolDsp = ValueNotifier(
    AppPreference.instance.playbackPref.volumeDsp,
  );
  bool isDragging = false;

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
            child: ValueListenableBuilder(
              valueListenable: dragVolDsp,
              builder: (context, dragVolDspValue, _) => Slider(
                thumbColor: scheme.primary,
                activeColor: scheme.primary,
                inactiveColor: scheme.outline,
                min: 0.0,
                max: 1.0,
                value: isDragging ? dragVolDspValue : playbackService.volumeDsp,
                label: "${(dragVolDspValue * 100).toInt()}",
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
                  playbackService.setVolumeDsp(value);
                },
              ),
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

        return IconButton(
          tooltip: "播放模式；现在：${switch (playMode) {
            PlayMode.forward => "顺序播放",
            PlayMode.loop => "列表循环",
            PlayMode.singleLoop => "单曲循环",
          }}",
          onPressed: () {
            if (playMode == PlayMode.forward) {
              playbackService.setPlayMode(PlayMode.loop);
            } else if (playMode == PlayMode.loop) {
              playbackService.setPlayMode(PlayMode.singleLoop);
            } else {
              playbackService.setPlayMode(PlayMode.forward);
            }
          },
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
        SizedBox(width: pixel ? 24.0 : 16.0),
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
        SizedBox(width: pixel ? 24.0 : 16.0),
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
  bool isDragging = false;
  StreamSubscription<double>? _positionSub;
  DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  double _lastPos = -1;

  @override
  void initState() {
    super.initState();
    final playbackService = PlayService.instance.playbackService;
    displayPosition.value = playbackService.position;
    _lastPos = displayPosition.value;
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
          return Column(
            children: [
              SliderTheme(
                data: const SliderThemeData(
                  showValueIndicator: ShowValueIndicator.always,
                ),
                child: ValueListenableBuilder<double>(
                  valueListenable: displayPosition,
                  builder: (context, pos, _) => ValueListenableBuilder<double>(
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
                        onChangeStart: (value) {
                          isDragging = true;
                          dragPosition.value = value;
                        },
                        onChanged: (value) {
                          dragPosition.value = value;
                        },
                        onChangeEnd: (value) {
                          final target = value.clamp(0.0, maxValue).toDouble();
                          // 立即刷新显示，避免松手后滑块回弹到旧位置
                          displayPosition.value = target;
                          _lastPos = target;
                          _lastUpdate = DateTime.now();
                          setState(() {
                            isDragging = false;
                          });
                          playbackService.seek(target);
                        },
                      );
                    },
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: displayPosition,
                      builder: (context, pos, _) => Text(
                        Duration(
                          milliseconds: (pos * 1000).toInt(),
                        ).toStringHMMSS(),
                        style: TextStyle(color: scheme.onSecondaryContainer),
                      ),
                    ),
                    Text(
                      Duration(
                        milliseconds:
                            ((hasLength ? nowPlayingLength : 0.0) * 1000)
                                .toInt(),
                      ).toStringHMMSS(),
                      style: TextStyle(color: scheme.onSecondaryContainer),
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
  const _NowPlayingInfo({
    super.key,
    this.onLyricsTap,
    this.coverOnly = false,
  });

  /// 点击右上角歌词按钮时切换歌词页（仅小屏封面页传入）
  final VoidCallback? onLyricsTap;

  /// 仅显示封面：安卓横屏左栏使用，标题与音频信息改由右侧控制面板显示
  final bool coverOnly;

  @override
  State<_NowPlayingInfo> createState() => __NowPlayingInfoState();
}

class __NowPlayingInfoState extends State<_NowPlayingInfo> {
  final playbackService = PlayService.instance.playbackService;
  Future<ImageProvider<Object>?>? nowPlayingCover;

  void updateCover() {
    setState(() {
      nowPlayingCover = playbackService.nowPlaying?.largeCover;
    });
  }

  @override
  void initState() {
    super.initState();
    playbackService.addListener(updateCover);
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
                        errorBuilder: (_, __, ___) => placeholder,
                      ),
                _ => loadingWidget,
              };
              // 切歌 / 封面加载完成时交叉淡入
              return AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: KeyedSubtree(
                  key: ValueKey(
                    "${nowPlaying?.path ?? ''}-${snapshot.connectionState}-${snapshot.data != null}",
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

    if (widget.coverOnly) {
      // 安卓横屏左栏：只显示封面，标题与音频信息由右侧控制面板显示
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: coverBox,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _NowPlayingTitleBar(onLyricsTap: widget.onLyricsTap),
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

/// 封面下方展示的音频信息，如「AAudio  FLAC  44.1 kHz  830 kbps」
String _nowPlayingMetaText(Audio? nowPlaying) {
  if (nowPlaying == null) return "";
  final playbackService = PlayService.instance.playbackService;
  final parts = <String>[];
  if (Platform.isAndroid) {
    parts.add(playbackService.androidOutput.value.label);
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
  const _NowPlayingTitleBar({this.onLyricsTap});

  final VoidCallback? onLyricsTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20.0, 4.0, 8.0, 0.0),
      child: ListenableBuilder(
        listenable: playbackService,
        builder: (context, _) {
          final nowPlaying = playbackService.nowPlaying;
          return Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 220),
                  child: Column(
                    key: ValueKey(nowPlaying?.path ?? "empty"),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        nowPlaying == null
                            ? "Coriander Music"
                            : nowPlaying.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 22.0,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        nowPlaying == null
                            ? "Enjoy Music"
                            : "${nowPlaying.artist} - ${nowPlaying.album}",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.82),
                          fontSize: 13.0,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (onLyricsTap != null)
                IconButton(
                  tooltip: "歌词",
                  onPressed: onLyricsTap,
                  icon: const Icon(Symbols.lyrics),
                  color: scheme.onSurface.withValues(alpha: 0.85),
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
      listenable: playbackService,
      builder: (context, _) {
        final meta = _nowPlayingMetaText(playbackService.nowPlaying);
        if (meta.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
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
        );
      },
    );
  }
}
