// ignore_for_file: camel_case_types

import 'dart:io';

import 'package:coriander_player/app_exit.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/component/signal_path_view.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/audios_page.dart'
    show requestAudiosInlineSearch;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:window_manager/window_manager.dart';

bool get _useCustomWindowChrome =>
    isDesktop &&
    !(Platform.isLinux &&
        Platform.environment["CORIANDER_NATIVE_TITLEBAR"] == "1");

/// 桌面端用 [DragToMoveArea] 支持拖动窗口，安卓端及启用 Linux 原生标题栏时直接返回子组件。
Widget dragArea({required Widget child}) {
  if (!_useCustomWindowChrome) return child;
  return DragToMoveArea(child: child);
}

String _breadcrumbLabelFor(String location) {
  if (location.startsWith(app_paths.AUDIOS_PAGE)) return "歌曲";
  if (location.startsWith(app_paths.ALBUMS_PAGE)) return "专辑";
  if (location.startsWith(app_paths.ARTISTS_PAGE)) return "艺术家";
  if (location.startsWith(app_paths.PLAYLISTS_PAGE)) return "歌单";
  if (location.startsWith(app_paths.FOLDERS_PAGE)) return "文件夹";
  if (location.startsWith(app_paths.JELLYFIN_PAGE)) return "Jellyfin";
  if (location.startsWith(app_paths.SETTINGS_PAGE)) return "设置";
  if (location.startsWith(app_paths.HIDDEN_AUDIOS_PAGE)) return "已隐藏歌曲";
  if (location.startsWith(app_paths.NOW_PLAYING_PAGE)) return "正在播放";
  return "音乐库";
}

/// Mochi 一体式桌面顶栏（`MochiDesktopTopBar`）：
/// 左侧品牌图标 + 返回 + 层级面包屑；中间可拖动留白；右侧快捷搜索胶囊 + 实时音质输出胶囊 + 窗口控制按钮。
class TitleBar extends StatelessWidget {
  const TitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final location = GoRouterState.of(context).uri.path;
    final sectionLabel = _breadcrumbLabelFor(location);
    final isNowPlaying = location.startsWith(app_paths.NOW_PLAYING_PAGE);

    return ResponsiveBuilder(
      builder: (context, screenType) {
        final narrow = screenType == ScreenType.small;
        return DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(color: MochiTokens.dividerColor(scheme)),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            child: Row(
              children: [
                if (narrow && !isNowPlaying) ...[
                  const _OpenDrawerBtn(),
                  const SizedBox(width: 4.0),
                ],
                if (context.canPop()) ...[
                  const NavBackBtn(),
                  const SizedBox(width: 6.0),
                ],
                // 品牌标志与面包屑（支持拖动窗口）
                Expanded(
                  child: dragArea(
                    child: Row(
                      children: [
                        Container(
                          width: 26.0,
                          height: 26.0,
                          decoration: ShapeDecoration(
                            color: scheme.primary,
                            shape: MochiTokens.continuousShape(8.0),
                          ),
                          child: Icon(
                            Symbols.music_note,
                            size: 16.0,
                            fill: 1.0,
                            color: scheme.onPrimary,
                          ),
                        ),
                        const SizedBox(width: 10.0),
                        Text(
                          "Coriander Player",
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 13.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6.0),
                          child: Text(
                            "›",
                            style: TextStyle(
                              color: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.55),
                              fontSize: 14.0,
                            ),
                          ),
                        ),
                        Flexible(
                          child: Text(
                            sectionLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: scheme.onSurface,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // 快捷搜索胶囊（桌面宽窗）：不跳转独立搜索页，直接在歌曲页激活内联搜索并展示结果
                if (!narrow && !isNowPlaying) ...[
                  const SizedBox(width: 8.0),
                  _QuickSearchPill(
                    onTap: () {
                      if (!location.startsWith(app_paths.AUDIOS_PAGE)) {
                        context.go(app_paths.AUDIOS_PAGE);
                      }
                      requestAudiosInlineSearch();
                    },
                  ),
                  const SizedBox(width: 8.0),
                  const _LiveAudioOutputPill(),
                  const SizedBox(width: 8.0),
                ],
                const WindowControlls(),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _QuickSearchPill extends StatelessWidget {
  const _QuickSearchPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: MochiTokens.fill(scheme),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 30.0,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.search,
                  size: 15.0,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6.0),
                Text(
                  "搜索曲库…",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 12.0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveAudioOutputPill extends StatelessWidget {
  const _LiveAudioOutputPill();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;
    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.exclusiveMode,
      ]),
      builder: (context, _) {
        final snap = playbackService.signalPathSnapshot;
        final exclusiveFallback =
            Platform.isLinux ? "ALSA 独占" : "WASAPI 独占";
        final label = snap.outputCardBadge.isNotEmpty
            ? snap.outputCardBadge
            : (playbackService.exclusiveMode.value
                ? exclusiveFallback
                : "共享输出");
        final active = snap.isBitPerfect || playbackService.exclusiveMode.value;
        return Tooltip(
          message: "点击查看实时信号路径",
          child: Material(
            color: active
                ? scheme.secondaryContainer
                : MochiTokens.fill(scheme),
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => showSignalPathSheet(context),
              child: SizedBox(
                height: 30.0,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 11.0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6.0,
                        height: 6.0,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: active
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 6.0),
                      Text(
                        label,
                        style: TextStyle(
                          color: active
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _OpenDrawerBtn extends StatelessWidget {
  const _OpenDrawerBtn();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: "打开导航栏",
      onPressed: Scaffold.of(context).openDrawer,
      icon: const Icon(Symbols.side_navigation, size: 20.0),
    );
  }
}

class NavBackBtn extends StatelessWidget {
  const NavBackBtn({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: "返回",
      onPressed: () {
        if (context.canPop()) {
          context.pop();
        }
      },
      icon: const Icon(Symbols.arrow_back, size: 19.0),
    );
  }
}

/// 全局退出标记由 [exitApplication] 统一维护（见 lib/app_exit.dart）。
class WindowControlls extends StatefulWidget {
  const WindowControlls({super.key});

  @override
  State<WindowControlls> createState() => _WindowControllsState();
}

class _WindowControllsState extends State<WindowControlls> with WindowListener {
  bool _isFullScreen = false;
  bool _isMaximized = false;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    if (!isDesktop) return;
    windowManager.addListener(this);
    windowManager.setPreventClose(true);
    _updateWindowStates();
  }

  @override
  void onWindowClose() async {
    if (await windowManager.isPreventClose()) {
      await exitApplication();
    }
  }

  Future<void> _updateWindowStates() async {
    final isFullScreen = await windowManager.isFullScreen();
    final isMaximized = await windowManager.isMaximized();
    if (mounted) {
      setState(() {
        _isFullScreen = isFullScreen;
        _isMaximized = isMaximized;
        _isProcessing = false;
      });
    }
  }

  Future<void> _toggleFullScreen() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      await windowManager.setFullScreen(!_isFullScreen);
    } finally {
      if (mounted) await _updateWindowStates();
    }
  }

  Future<void> _toggleMaximized() async {
    if (_isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      if (_isMaximized) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
    } finally {
      if (mounted) await _updateWindowStates();
    }
  }

  @override
  void dispose() {
    if (isDesktop) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    _updateWindowStates();
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowUnmaximize() {
    _updateWindowStates();
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowRestore() {
    _updateWindowStates();
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowEnterFullScreen() {
    super.onWindowEnterFullScreen();
    _updateWindowStates();
    AppSettings.instance.saveSettings();
  }

  @override
  void onWindowLeaveFullScreen() {
    super.onWindowLeaveFullScreen();
    _updateWindowStates();
    AppSettings.instance.saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    if (!_useCustomWindowChrome) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: _isFullScreen ? "退出全屏" : "全屏",
          iconSize: 17.0,
          onPressed: _isProcessing ? null : _toggleFullScreen,
          icon: Icon(
            _isFullScreen ? Symbols.close_fullscreen : Symbols.open_in_full,
          ),
        ),
        IconButton(
          tooltip: "最小化",
          iconSize: 18.0,
          onPressed: windowManager.minimize,
          icon: const Icon(Symbols.remove),
        ),
        IconButton(
          tooltip:
              _isFullScreen ? "全屏模式下不可用" : (_isMaximized ? "还原" : "最大化"),
          iconSize: 17.0,
          onPressed: _isFullScreen || _isProcessing ? null : _toggleMaximized,
          icon: Icon(
            _isMaximized ? Symbols.fullscreen_exit : Symbols.fullscreen,
          ),
        ),
        IconButton(
          tooltip: "退出",
          iconSize: 18.0,
          style: IconButton.styleFrom(
            hoverColor: scheme.errorContainer,
            foregroundColor: scheme.onSurface,
          ),
          onPressed: exitApplication,
          icon: const Icon(Symbols.close),
        ),
      ],
    );
  }
}
