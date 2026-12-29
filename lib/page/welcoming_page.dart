import 'dart:async';
import 'dart:io';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/build_index_state_view.dart';
import 'package:coriander_player/component/folder_picker.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:window_manager/window_manager.dart';

class WelcomingPage extends StatelessWidget {
  const WelcomingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topPadding = MediaQuery.paddingOf(context).top;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => Scaffold(
        backgroundColor: backgroundAwareColor(scheme.surface),
        appBar: PreferredSize(
          preferredSize: Size.fromHeight(48.0 + topPadding),
          child: const _TitleBar(),
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxHeight < 520;
              final selectorHeight =
                  (constraints.maxHeight - (compact ? 120.0 : 160.0))
                      .clamp(160.0, 400.0)
                      .toDouble();

              return SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: 24.0,
                  vertical: compact ? 8.0 : 16.0,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight:
                        (constraints.maxHeight - (compact ? 16.0 : 32.0))
                            .clamp(0.0, double.infinity)
                            .toDouble(),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          "你的音乐放在哪些文件夹呢？",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.bold,
                            fontSize: compact ? 20 : 22,
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        Text(
                          "软件会扫描这些文件夹（包括所有子文件夹）下的音乐并建立索引。",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurface),
                        ),
                        SizedBox(height: compact ? 12.0 : 16.0),
                        FolderSelectorView(height: selectorHeight),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class FolderSelectorView extends StatefulWidget {
  const FolderSelectorView({super.key, this.height = 400.0});

  final double height;

  @override
  State<FolderSelectorView> createState() => _FolderSelectorViewState();
}

class _FolderSelectorViewState extends State<FolderSelectorView> {
  bool selecting = true;
  final List<String> folders = [];
  final applicationSupportDirectory = getAppDataDir();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 400.0),
      child: SizedBox(
        width: 400,
        height: widget.height,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          child: selecting
              ? folderSelector(scheme)
              : FutureBuilder(
                  future: applicationSupportDirectory,
                  builder: (context, snapshot) {
                    if (snapshot.data == null) {
                      return const Center(
                        child: Text("Fail to get app data dir."),
                      );
                    }

                    return BuildIndexStateView(
                      indexPath: snapshot.data!,
                      folders: folders,
                      onBack: () {
                        if (mounted) {
                          setState(() {
                            selecting = true;
                          });
                        }
                      },
                      whenIndexBuilt: () async {
                        await Future.wait([
                          AppSettings.instance.saveSettings(),
                          AudioLibrary.initFromIndex(),
                        ]);
                        if (!AutoTagService.instance.isAvailable) {
                          PlayService.instance.playbackService
                              .startBalanceScan();
                        } else {
                          AutoTagService.instance.start().whenComplete(() {
                            PlayService.instance.playbackService
                                .startBalanceScan();
                          });
                        }
                        if (context.mounted) {
                          context.go(app_paths.AUDIOS_PAGE);
                        }
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }

  Widget folderSelector(ColorScheme scheme) {
    return Column(
      key: const ValueKey("folder-selector"),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            FilledButton(
              onPressed: () async {
                final folder = await pickMusicFolder(context);
                if (folder == null || !mounted) return;
                if (folders.contains(folder)) return;

                setState(() {
                  folders.add(folder);
                });
              },
              child: const Text("添加文件夹"),
            ),
            FilledButton(
              onPressed: folders.isEmpty
                  ? null
                  : () {
                      setState(() {
                        selecting = false;
                      });
                    },
              child: const Text("扫描"),
            ),
          ],
        ),
        const SizedBox(height: 16.0),
        Expanded(
          child: folders.isEmpty
              ? Center(
                  child: Text(
                    "还没有添加文件夹",
                    style: TextStyle(
                      color: scheme.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                )
              : ListView.builder(
                  itemCount: folders.length,
                  itemBuilder: (context, i) => ListTile(
                    title: Text(folders[i], maxLines: 2),
                    trailing: IconButton(
                      tooltip: "移除",
                      onPressed: () {
                        setState(() {
                          folders.removeAt(i);
                        });
                      },
                      color: scheme.error,
                      icon: const Icon(Symbols.delete),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _TitleBar extends StatelessWidget {
  const _TitleBar();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 48.0,
        child: dragArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        child:
                            Image.asset("app_icon.ico", width: 24, height: 24),
                      ),
                      Text(
                        "Coriander Player",
                        style: TextStyle(color: scheme.onSurface, fontSize: 16),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8.0),
                const _WindowControlls(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowControlls extends StatefulWidget {
  const _WindowControlls();

  @override
  State<_WindowControlls> createState() => __WindowControllsState();
}

class __WindowControllsState extends State<_WindowControlls>
    with WindowListener {
  @override
  void initState() {
    super.initState();
    if (!isDesktop) return;
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    if (isDesktop) windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() {
    setState(() {});
  }

  @override
  void onWindowUnmaximize() {
    setState(() {});
  }

  @override
  void onWindowRestore() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final useNativeTitleBar = Platform.isLinux &&
        Platform.environment["CORIANDER_NATIVE_TITLEBAR"] == "1";
    if (!isDesktop || useNativeTitleBar) return const SizedBox.shrink();
    return Wrap(
      spacing: 8.0,
      children: [
        IconButton(
          tooltip: "最小化",
          onPressed: windowManager.minimize,
          icon: const Icon(Symbols.remove),
        ),
        FutureBuilder(
          future: windowManager.isMaximized(),
          builder: (context, snapshot) {
            final isMaximized = snapshot.data ?? false;
            return IconButton(
              tooltip: isMaximized ? "还原" : "最大化",
              onPressed: isMaximized
                  ? windowManager.unmaximize
                  : windowManager.maximize,
              icon: Icon(
                isMaximized ? Symbols.fullscreen_exit : Symbols.fullscreen,
              ),
            );
          },
        ),
        IconButton(
          tooltip: "退出",
          onPressed: windowManager.close,
          icon: const Icon(Symbols.close),
        ),
      ],
    );
  }
}
