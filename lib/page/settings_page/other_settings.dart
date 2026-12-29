import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/build_index_state_view.dart';
import 'package:coriander_player/component/folder_picker.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/usb_exclusive_bridge.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/direct_pcm.dart';
import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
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
    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.exclusiveMode,
        playbackService.usbStatus,
      ]),
      builder: (context, _) {
        final bypassed = playbackService.volumeBalanceBypassedByExclusive;
        final String subtitle;
        if (bypassed) {
          subtitle = "当前处于 USB 独占硬件音量（位完美）模式，音量平衡暂不生效；开启「独占模式数字音量」或退回共享输出后自动恢复";
        } else if (Platform.isAndroid) {
          subtitle = "自动统一不同歌曲的响度，仅使用音乐文件中的 ReplayGain / R128 响度标签（不做本地分析）";
        } else {
          subtitle = "自动统一不同歌曲的响度，本地音乐首次播放时后台分析（目标 -14 LUFS）";
        }
        return SettingsTile(
          description: "音量平衡",
          subtitle: subtitle,
          action: MochiSwitch(
            value: playbackService.volumeBalanceEnabled,
            onChanged: (value) async {
              playbackService.setVolumeBalance(value);
              await AppPreference.instance.save();
            },
          ),
        );
      },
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

    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService.androidOutput,
        playbackService.exclusiveMode,
        playbackService.sharedOutputRate,
        playbackService.directPcmStatus,
      ]),
      builder: (context, _) {
        final mode = playbackService.androidOutput.value;
        final exclusive = playbackService.exclusiveMode.value;
        final rate = playbackService.sharedOutputRate.value;
        final DirectPcmStatus? dpStatus =
            playbackService.directPcmStatus.value;
        final String subtitle;
        if (exclusive) {
          subtitle = "USB 独占期间不可切换共享输出后端";
        } else if (mode == AndroidAudioOutput.direct) {
          if (dpStatus != null) {
            subtitle = dpStatus.summary;
          } else if (rate > 0) {
            subtitle = "高清直出 (Direct PCM)：当前请求 $rate Hz，实际输出采样率由系统决定";
          } else {
            subtitle = "高清直出 (Direct PCM)：默认请求音源采样率，实际输出采样率由系统决定";
          }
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
                  fontSize: MochiTokens.bodySize,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 2.0),
              Text(
                subtitle,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: MochiTokens.subTextSize,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10.0),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<AndroidAudioOutput>(
                  showSelectedIcon: false,
                  expandedInsets: EdgeInsets.zero,
                  style: const ButtonStyle(
                    padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 6.0),
                    ),
                  ),
                  segments: [
                    for (final item in AndroidAudioOutput.values)
                      ButtonSegment<AndroidAudioOutput>(
                        value: item,
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            item.label,
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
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
  }
}

/// 安卓 USB 独占设置入口：展示当前设备 / 直通状态，点击进入二级页面
/// （开关、设备与传输状态、输出格式、信号路径等统一收纳在二级页面中）。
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: playbackService.exclusiveMode,
      builder: (context, exclusive, _) {
        return ValueListenableBuilder<UsbExclusiveStatus?>(
          valueListenable: playbackService.usbStatus,
          builder: (context, usb, _) {
            return InkWell(
              onTap: () => context.push(app_paths.SETTINGS_USB_EXCLUSIVE_PAGE),
              child: SettingsTile(
                description: "USB 独占输出（位完美）",
                subtitle: _subtitle(exclusive),
                action: Icon(
                  Symbols.chevron_right,
                  size: 22.0,
                  color: scheme.onSurfaceVariant,
                ),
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
          subtitle =
              "开启 USB 独占后生效：数字音量在解码端做软件增益，兼容所有 DAC，手机音量键同步调节；关闭后改用 DAC 硬件音量";
        } else if (digital) {
          if (!opened) {
            subtitle = "当前：数字音量（解码端软件增益，手机音量键同步调节；音量 < 100% 时非位完美）";
          } else if (hw) {
            subtitle =
                "当前：数字音量（解码端软件增益，手机音量键同步调节；DAC 硬件音量已放到最大，音量 < 100% 时非位完美）";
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
          action: MochiSwitch(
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

/// Linux ALSA 硬件直通独占输出与硬件设备选择器（支持 USB DAC / 模拟声卡 / HDMI）。
class LinuxAudioOutputControl extends StatefulWidget {
  const LinuxAudioOutputControl({super.key});

  @override
  State<LinuxAudioOutputControl> createState() =>
      _LinuxAudioOutputControlState();
}

class _LinuxAudioOutputControlState extends State<LinuxAudioOutputControl> {
  final playbackService = PlayService.instance.playbackService;
  late List<LinuxAudioDevice> _devices;

  @override
  void initState() {
    super.initState();
    _devices = playbackService.listLinuxHardwareDevices();
  }

  void _refreshDevices() {
    setState(() {
      _devices = playbackService.listLinuxHardwareDevices();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([
        playbackService,
        playbackService.exclusiveMode,
        playbackService.linuxAlsaDevice,
      ]),
      builder: (context, _) {
        final exclusive = playbackService.exclusiveMode.value;
        final selected = playbackService.linuxAlsaDevice.value;
        final info = playbackService.linuxOutputInfo;
        final validSelected = selected.isEmpty ||
                _devices.any((d) => d.driver == selected)
            ? selected
            : "";

        final exclusiveSubtitle = exclusive
            ? "当前直通：${info.deviceName.isNotEmpty ? info.deviceName : info.driver}"
                "${info.rate > 0 ? " · ${(info.rate / 1000).toStringAsFixed(info.rate % 1000 == 0 ? 0 : 1)} kHz" : ""}"
                "（切歌自动随动硬件采样率）"
            : "绕过 ${info.soundServer.isNotEmpty ? info.soundServer : "系统"} 混音器直连 ALSA 硬件设备（降低延迟与 CPU）";

        return Column(
          children: [
            SettingsTile(
              description: "ALSA 硬件直通独占",
              subtitle: exclusiveSubtitle,
              action: MochiSwitch(
                value: exclusive,
                onChanged: (value) async {
                  await playbackService.useExclusiveMode(value);
                  if (mounted) _refreshDevices();
                },
              ),
            ),
            Divider(
              height: 1.0,
              thickness: 1.0,
              indent: 16.0,
              endIndent: 16.0,
              color: MochiTokens.dividerColor(scheme),
            ),
            SettingsTile(
              description: "ALSA 独占输出设备",
              subtitle: _devices.isEmpty
                  ? "未检测到可用的 ALSA 硬件设备"
                  : "自动模式优先外接 USB DAC，可手动指定声卡或 HDMI 音频输出",
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: "刷新设备列表",
                    onPressed: _refreshDevices,
                    icon: const Icon(Symbols.refresh, size: 19.0),
                  ),
                  const SizedBox(width: 4.0),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 260.0),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: validSelected,
                        borderRadius: BorderRadius.circular(14.0),
                        items: [
                          const DropdownMenuItem<String>(
                            value: "",
                            child: Text(
                              "自动（优先 USB DAC）",
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          for (final d in _devices)
                            DropdownMenuItem<String>(
                              value: d.driver,
                              child: Text(
                                "${d.name} (${d.driver})",
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: _devices.isEmpty
                            ? null
                            : (val) async {
                                if (val == null) return;
                                await playbackService.setLinuxAlsaDevice(val);
                              },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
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
    final available = AutoTagService.instance.isAvailable;
    return ValueListenableBuilder<String?>(
      valueListenable: AutoTagService.instance.status,
      builder: (context, status, _) {
        final subtitle = !available && Platform.isLinux
            ? "未检测到系统 rsgain（本地响度分析仍通过内置 BASS EBU R128 自动运行）；如需自动写入文件标签，请安装 rsgain"
            : (status ?? "检测到缺少 ReplayGain 标签的本地歌曲时，使用内置 rsgain 自动写入（仅本地文件）");
        return SettingsTile(
          description: "自动写入响度标签",
          subtitle: subtitle,
          action: MochiSwitch(
            value: available ? pref.autoTagReplayGain : false,
            onChanged: available
                ? (value) async {
                    setState(() {
                      pref.autoTagReplayGain = value;
                    });
                    await AppPreference.instance.save();
                    if (value) AutoTagService.instance.start();
                  }
                : null,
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
    final scheme = Theme.of(context).colorScheme;
    if (Platform.isAndroid) {
      return InkWell(
        onTap: () => context.push(app_paths.SETTINGS_MEDIA_SOURCES_PAGE),
        child: SettingsTile(
          description: "媒体来源与扫描音乐",
          subtitle: "管理 Android 媒体库、自定义文件夹、屏蔽目录与 60 秒短音频过滤",
          action: Icon(
            Symbols.chevron_right,
            size: 22.0,
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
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
      shape: MochiTokens.continuousShape(MochiTokens.cardCorner),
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
                                  // 仅在存在内置/系统 rsgain 时自动写入标签
                                  if (AutoTagService.instance.isAvailable) {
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
