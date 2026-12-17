import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/build_index_state_view.dart';
import 'package:coriander_player/component/folder_picker.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class VolumeBalanceControl extends StatefulWidget {
  const VolumeBalanceControl({super.key});

  @override
  State<VolumeBalanceControl> createState() => _VolumeBalanceControlState();
}

class _VolumeBalanceControlState extends State<VolumeBalanceControl> {
  final playbackService = PlayService.instance.playbackService;

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      description: "音量平衡",
      subtitle: Platform.isAndroid
          ? "自动统一不同歌曲的响度，仅使用音乐文件中的 ReplayGain / R128 响度标签（不做本地分析）"
          : "自动统一不同歌曲的响度，本地音乐首次播放时后台分析（目标 -14 LUFS）",
      action: Switch(
        value: playbackService.volumeBalanceEnabled,
        onChanged: (value) async {
          setState(() {
            playbackService.setVolumeBalance(value);
          });
          await AppPreference.instance.save();
        },
      ),
    );
  }
}

/// 安卓音频输出模式（AAudio / OpenSL ES / AudioTrack）切换。
class AndroidOutputControl extends StatelessWidget {
  const AndroidOutputControl({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder<AndroidAudioOutput>(
      valueListenable: playbackService.androidOutput,
      builder: (context, mode, _) {
        return Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24.0),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20.0, 16.0, 20.0, 20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "音频输出模式",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 16.0,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2.0),
                Text(
                  "切换安卓音频输出后端，立即生效并自动保存；若出现无声或卡顿可尝试其它模式",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.0,
                  ),
                ),
                const SizedBox(height: 14.0),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<AndroidAudioOutput>(
                    showSelectedIcon: false,
                    expandedInsets: EdgeInsets.zero,
                    segments: [
                      for (final item in AndroidAudioOutput.values)
                        ButtonSegment<AndroidAudioOutput>(
                          value: item,
                          label: Text(item.label),
                        ),
                    ],
                    selected: {mode},
                    onSelectionChanged: (selection) async {
                      final target = selection.first;
                      if (target == mode) return;
                      await playbackService.setAndroidOutput(target);
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class ReplayGainTagControl extends StatefulWidget {
  const ReplayGainTagControl({super.key});

  @override
  State<ReplayGainTagControl> createState() => _ReplayGainTagControlState();
}

class _ReplayGainTagControlState extends State<ReplayGainTagControl> {
  @override
  Widget build(BuildContext context) {
    final pref = AppPreference.instance.playbackPref;
    return ValueListenableBuilder<String?>(
      valueListenable: AutoTagService.instance.status,
      builder: (context, status, _) {
        return SettingsTile(
          description: "自动写入响度标签",
          subtitle:
              status ?? "检测到缺少 ReplayGain 标签的本地歌曲时，使用内置 rsgain 自动写入（仅本地文件）",
          action: Switch(
            value: pref.autoTagReplayGain,
            onChanged: (value) async {
              setState(() {
                pref.autoTagReplayGain = value;
              });
              await AppPreference.instance.save();
              if (value) AutoTagService.instance.start();
            },
          ),
        );
      },
    );
  }
}

class DefaultLyricSourceControl extends StatefulWidget {
  const DefaultLyricSourceControl({super.key});

  @override
  State<DefaultLyricSourceControl> createState() =>
      _DefaultLyricSourceControlState();
}

class _DefaultLyricSourceControlState extends State<DefaultLyricSourceControl> {
  final settings = AppSettings.instance;

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      description: "首选歌词来源",
      action: SegmentedButton<bool>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment<bool>(
            value: true,
            icon: Icon(Symbols.cloud_off),
            label: Text("本地"),
          ),
          ButtonSegment<bool>(
            value: false,
            icon: Icon(Symbols.cloud),
            label: Text("在线"),
          ),
        ],
        selected: {settings.localLyricFirst},
        onSelectionChanged: (newSelection) async {
          if (newSelection.first == settings.localLyricFirst) return;

          setState(() {
            settings.localLyricFirst = newSelection.first;
          });
          await settings.saveSettings();
        },
      ),
    );
  }
}

class AudioLibraryEditor extends StatelessWidget {
  const AudioLibraryEditor({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsTile(
      description: "文件夹管理",
      action: FilledButton.icon(
        icon: const Icon(Symbols.folder),
        label: const Text("文件夹管理"),
        onPressed: () {
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (context) => const AudioLibraryEditorDialog(),
          );
        },
      ),
    );
  }
}

class AudioLibraryEditorDialog extends StatefulWidget {
  const AudioLibraryEditorDialog({super.key});

  @override
  State<AudioLibraryEditorDialog> createState() =>
      _AudioLibraryEditorDialogState();
}

class _AudioLibraryEditorDialogState extends State<AudioLibraryEditorDialog> {
  final folders = List.generate(
    AudioLibrary.instance.folders.length,
    (i) => AudioLibrary.instance.folders[i].path,
  );

  final applicationSupportDirectory = getAppDataDir();

  bool editing = true;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final screenSize = MediaQuery.sizeOf(context);
    final dialogWidth =
        (screenSize.width - 48.0).clamp(280.0, 450.0).toDouble();
    final dialogHeight =
        (screenSize.height * 0.75).clamp(280.0, 450.0).toDouble();

    return Dialog(
      insetPadding:
          const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: SizedBox(
        height: dialogHeight,
        width: dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16.0),
                child: Text(
                  "管理文件夹",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  child: editing
                      ? ListView.builder(
                          itemCount: folders.length,
                          itemBuilder: (context, i) => ListTile(
                            title: Text(folders[i], maxLines: 1),
                            trailing: IconButton(
                              tooltip: "移除",
                              color: scheme.error,
                              onPressed: () {
                                setState(() {
                                  folders.removeAt(i);
                                });
                              },
                              icon: const Icon(Symbols.delete),
                            ),
                          ),
                        )
                      : FutureBuilder(
                          future: applicationSupportDirectory,
                          builder: (context, snapshot) {
                            if (snapshot.data == null) {
                              return const Center(
                                child: Text("Fail to get app data dir."),
                              );
                            }

                            return Center(
                              child: BuildIndexStateView(
                                indexPath: snapshot.data!,
                                folders: folders,
                                whenIndexBuilt: () async {
                                  await Future.wait([
                                    AudioLibrary.initFromIndex(),
                                    readPlaylists(),
                                    readLyricSources(),
                                  ]);
                                  // 安卓端没有内置 rsgain，跳过自动写入标签
                                  if (!Platform.isAndroid) {
                                    AutoTagService.instance.start();
                                  }
                                  if (context.mounted) {
                                    Navigator.pop(context);
                                  }
                                },
                              ),
                            );
                          },
                        ),
                ),
              ),
              const SizedBox(height: 16.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () async {
                      final folder = await pickMusicFolder(context);
                      if (folder == null || !mounted) return;

                      setState(() {
                        folders.add(folder);
                      });
                    },
                    child: const Text("添加"),
                  ),
                  const SizedBox(width: 8.0),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("取消"),
                  ),
                  const SizedBox(width: 8.0),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        editing = false;
                      });
                    },
                    child: const Text("确定"),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}
