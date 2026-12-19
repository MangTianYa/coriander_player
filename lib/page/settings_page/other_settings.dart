import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/build_index_state_view.dart';
import 'package:coriander_player/component/folder_picker.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/usb_exclusive_bridge.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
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
      action: SaltSwitcher(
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
        return ValueListenableBuilder<bool>(
          valueListenable: playbackService.exclusiveMode,
          builder: (context, exclusive, _) {
            return ValueListenableBuilder<int>(
              valueListenable: playbackService.sharedOutputRate,
              builder: (context, rate, _) {
                final String subtitle;
                if (exclusive) {
                  subtitle = "USB 独占期间不可切换共享输出后端";
                } else if (mode == AndroidAudioOutput.direct) {
                  subtitle = rate > 0
                      ? "直通输出：当前请求 $rate Hz（按源采样率请求系统 direct 输出）"
                      : "直通输出（仅安卓）：按源采样率请求系统 direct 输出；需连接 USB DAC，源采样率与混音器一致或设备不支持时自动回退系统混音";
                } else {
                  subtitle = "切换安卓音频输出后端，立即生效并自动保存";
                }
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "音频输出模式",
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: SaltTokens.bodySize,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: SaltTokens.subTextSize,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 10.0),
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
                          onSelectionChanged: exclusive
                              ? null
                              : (selection) async {
                                  final target = selection.first;
                                  if (target == mode) return;
                                  await playbackService.setAndroidOutput(target);
                                },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

/// 安卓 USB 独占输出（位完美）：接管 USB DAC，按源采样率/位深直通。
///
/// 副标题动态显示设备连接状态 / 直通格式 / 硬件音量能力；
/// 首次开启弹出确认框说明占用行为与软件音量旁路。
class AndroidUsbExclusiveControl extends StatefulWidget {
  const AndroidUsbExclusiveControl({super.key});

  @override
  State<AndroidUsbExclusiveControl> createState() =>
      _AndroidUsbExclusiveControlState();
}

class _AndroidUsbExclusiveControlState
    extends State<AndroidUsbExclusiveControl> {
  final playbackService = PlayService.instance.playbackService;
  final bridge = UsbExclusiveBridge.instance;

  bool _busy = false;
  UsbBridgeStatus _status = UsbBridgeStatus.empty;

  @override
  void initState() {
    super.initState();
    _refresh();
    playbackService.usbDevicesRevision.addListener(_refresh);
    playbackService.exclusiveMode.addListener(_refresh);
  }

  @override
  void dispose() {
    playbackService.usbDevicesRevision.removeListener(_refresh);
    playbackService.exclusiveMode.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final st = await bridge.status();
    if (!mounted) return;
    setState(() => _status = st);
  }

  String _subtitle(bool exclusive) {
    final usb = playbackService.usbStatus.value;
    if (exclusive) {
      final name = (usb != null && usb.dacName.isNotEmpty)
          ? usb.dacName
          : (_status.name.isNotEmpty ? _status.name : "USB DAC");
      if (usb != null && usb.rate > 0) {
        final volMode = playbackService.usbDigitalVolumeEnabled
            ? "数字音量"
            : (usb.hasHwVolume ? "硬件音量" : "数字音量（DAC 无硬件音量）");
        return "正在使用 $name · ${usb.rateLabel} / ${usb.bitDepth} bit · $volMode";
      }
      return "已开启（$name）· 开始播放时按源采样率/位深直通";
    }
    if (!_status.connected) {
      return "未检测到 USB DAC，请通过 OTG 连接";
    }
    return "接管 USB DAC，绕过系统音频栈，按源采样率/位深直通（不重混、不重采样）";
  }

  Future<bool?> _confirmEnable() {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("开启 USB 独占输出"),
        content: const SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("• 独占期间本应用会接管 USB DAC，系统提示音与其它 App 的声音将从手机扬声器发出。"),
              SizedBox(height: 8.0),
              Text("• 音量默认使用数字音量（解码端软件增益，兼容所有 DAC）；可在下方「独占模式数字音量」关闭，改用 DAC 硬件音量（保持位完美）。"),
              SizedBox(height: 8.0),
              Text("• 暂停时保持 DAC 占用并输出静音；曲末切歌会自动按新格式重新协商；拔出 DAC 时自动切回共享输出继续播放。"),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("开启"),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(bool value) async {
    if (_busy) return;
    if (value) {
      final confirmed = await _confirmEnable();
      if (confirmed != true) return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await playbackService.useExclusiveMode(value);
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: playbackService.exclusiveMode,
      builder: (context, exclusive, _) {
        return ValueListenableBuilder<UsbExclusiveStatus?>(
          valueListenable: playbackService.usbStatus,
          builder: (context, usb, _) {
            return SettingsTile(
              description: "USB 独占输出（位完美）",
              subtitle: _subtitle(exclusive),
              action: SaltSwitcher(
                value: exclusive,
                onChanged: _busy ? null : (v) => _toggle(v),
              ),
            );
          },
        );
      },
    );
  }
}

/// 安卓 USB 独占音量方式：数字音量（解码端软件增益）或 DAC 硬件音量（位完美）。
class UsbDigitalVolumeControl extends StatelessWidget {
  const UsbDigitalVolumeControl({super.key});

  @override
  Widget build(BuildContext context) {
    final playbackService = PlayService.instance.playbackService;
    return ListenableBuilder(
      listenable: playbackService,
      builder: (context, _) {
        final exclusive = playbackService.exclusiveMode.value;
        final usb = playbackService.usbStatus.value;
        final digital = playbackService.usbDigitalVolumeEnabled;
        final opened = usb != null && usb.rate > 0;
        final hw = usb?.hasHwVolume ?? false;
        final String subtitle;
        if (!exclusive) {
          subtitle = "开启 USB 独占后生效：数字音量在解码端做软件增益，兼容所有 DAC，手机音量键同步调节；关闭后改用 DAC 硬件音量";
        } else if (digital) {
          if (!opened) {
            subtitle = "当前：数字音量（解码端软件增益，手机音量键同步调节；音量 < 100% 时非位完美）";
          } else if (hw) {
            subtitle = "当前：数字音量（解码端软件增益，手机音量键同步调节；DAC 硬件音量已放到最大，音量 < 100% 时非位完美）";
          } else {
            subtitle = "当前：数字音量（该 DAC 无硬件音量，由解码端软件增益与手机音量键控制）";
          }
        } else if (opened && !hw) {
          subtitle = "该 DAC 不支持硬件音量，已自动回退为数字音量";
        } else {
          subtitle = "当前：DAC 硬件音量（Feature Unit，软件增益 1.0，保持位完美）";
        }
        return SettingsTile(
          description: "独占模式数字音量",
          subtitle: subtitle,
          action: SaltSwitcher(
            value: digital,
            onChanged: (value) async {
              playbackService.setUsbDigitalVolumeEnabled(value);
              await AppPreference.instance.save();
            },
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
          action: SaltSwitcher(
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
