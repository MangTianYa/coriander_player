import 'dart:async';
import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/library/library_refresh.dart'
    show libraryRefreshTick;
import 'package:coriander_player/component/folder_picker.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/media_scan_filter.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 「媒体来源 / 扫描音乐」二级设置页（参照 Salt Player 媒体来源与扫描弹窗）。
class MediaSourcesPage extends StatefulWidget {
  const MediaSourcesPage({super.key});

  @override
  State<MediaSourcesPage> createState() => _MediaSourcesPageState();
}

class _MediaSourcesPageState extends State<MediaSourcesPage> {
  MediaScanPreference get _pref => AppPreference.instance.mediaScanPref;

  @override
  void initState() {
    super.initState();
    // 兼容旧版本已扫描的目录：若自定义文件夹为空但曲库已有目录，自动同步展示（桌面端尤为有用）。
    if (_pref.customFolders.isEmpty &&
        AudioLibrary.instance.folders.isNotEmpty &&
        !Platform.isAndroid) {
      _pref.customFolders =
          AudioLibrary.instance.folders.map((f) => f.path).toList();
    }
  }

  Future<void> _savePref() async {
    await AppPreference.instance.save();
  }

  Future<bool> _ensureAndroidPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      final has =
          await _platformChannel.invokeMethod<bool>("hasAudioPermission");
      if (has == true) return true;
    } catch (_) {}
    if (!mounted) return false;

    final agreed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("权限授权说明"),
        content: const Text(
          "读取共享存储中的音频文件（不包含对照片、视频的读取，若见系统请求说明中包含，为 Android 12 及以下系统未细分权限故而统一描述），"
          "授权后才可获取 ANDROID MEDIA STORE 音频文件信息。"
          "若同意此对话后未见系统授权询问，可能是本软件的此权限曾被设定为“拒绝并不再提示”，请手动前往系统设置更改。",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("拒绝"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("同意"),
          ),
        ],
      ),
    );
    if (agreed != true) return false;

    try {
      final granted =
          await _platformChannel.invokeMethod<bool>("requestAudioPermission");
      if (granted == true) return true;
    } catch (err) {
      LOGGER.w("[media sources] requestAudioPermission failed: $err");
    }
    if (mounted) {
      showTextOnSnackBar("未获得音频读取权限，请在系统设置中授权后重试");
    }
    return false;
  }

  Future<void> _openManageStorage() async {
    if (!Platform.isAndroid) return;
    try {
      await _platformChannel.invokeMethod<void>("openManageStorageSettings");
    } catch (_) {
      try {
        await _platformChannel.invokeMethod<void>("openAppSettings");
      } catch (_) {}
    }
  }

  Future<void> _addCustomFolder() async {
    final folder = await pickMusicFolder(context);
    if (folder == null || folder.trim().isEmpty || !mounted) return;
    final norm = normalizeDirPath(folder);
    final exists = _pref.customFolders.any(
      (f) =>
          normalizeDirPath(f).toLowerCase() == norm.toLowerCase() ||
          normalizeDirPath(f) == norm,
    );
    if (!exists) {
      setState(() {
        _pref.customFolders.add(folder);
      });
      await _savePref();
    }
  }

  Future<void> _removeCustomFolder(int index) async {
    setState(() {
      _pref.customFolders.removeAt(index);
    });
    await _savePref();
  }

  Future<void> _editExcludedFolders() async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ExcludedFoldersSheet(
        folders: _pref.excludedFolders,
        onChanged: () async {
          if (mounted) setState(() {});
          await _savePref();
        },
      ),
    );
  }

  Future<void> _editFilenameKeywords() async {
    final controller = TextEditingController(
      text: _pref.excludedFilenameKeywords.join("\n"),
    );
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("文件名屏蔽词"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "每行输入一个屏蔽词，下次扫描忽略文件名包含任一屏蔽词的文件（不区分大小写）。",
              style: TextStyle(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(height: 12.0),
            TextField(
              controller: controller,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: "例如：\nringtone\ncall_rec\n提示音",
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("保存"),
          ),
        ],
      ),
    );
    if (saved == true) {
      final list = controller.text
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      setState(() {
        _pref.excludedFilenameKeywords = list;
      });
      await _savePref();
    }
    controller.dispose();
  }

  Future<void> _startScan() async {
    final ok = await _ensureAndroidPermission();
    if (!ok || !mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _ScanMusicBottomSheet(pref: _pref),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isAndroid = Platform.isAndroid;

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) => ColoredBox(
        color: backgroundAwareColor(scheme.surface),
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 4.0),
                child: Row(
                  children: [
                    const MochiBackButton(),
                    const SizedBox(width: 14.0),
                    Expanded(
                      child: Text(
                        "媒体来源",
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 22.0,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.only(
                    top: 4.0,
                    bottom: isAndroid
                        ? 168.0 + MediaQuery.paddingOf(context).bottom
                        : 48.0,
                  ),
                  children: [
                    // 顶部主操作卡：开始扫描 + 使用 Android 媒体库
                    MochiSection(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14.0,
                        vertical: 4.0,
                      ),
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(12.0),
                          onTap: _startScan,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 14.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Symbols.refresh,
                                  size: 22.0,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 14.0),
                                Text(
                                  "开始扫描",
                                  style: TextStyle(
                                    color: scheme.primary,
                                    fontSize: 16.0,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (isAndroid) ...[
                          Divider(
                            height: 1.0,
                            thickness: 0.6,
                            color:
                                scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 10.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "使用 Android 媒体库",
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 16.0,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                MochiSwitch(
                                  value: _pref.useAndroidMediaStore,
                                  onChanged: (v) async {
                                    setState(() {
                                      _pref.useAndroidMediaStore = v;
                                    });
                                    await _savePref();
                                  },
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),

                    const _GroupHeader("自定义文件夹"),
                    MochiSection(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14.0,
                        vertical: 4.0,
                      ),
                      children: [
                        for (var i = 0; i < _pref.customFolders.length; i++) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 8.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Symbols.folder,
                                  size: 20.0,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 12.0),
                                Expanded(
                                  child: Text(
                                    _pref.customFolders[i],
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 14.0,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: "移除文件夹",
                                  onPressed: () => _removeCustomFolder(i),
                                  icon: Icon(
                                    Symbols.close,
                                    size: 18.0,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Divider(
                            height: 1.0,
                            thickness: 0.6,
                            color:
                                scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ],
                        InkWell(
                          borderRadius: BorderRadius.circular(12.0),
                          onTap: _addCustomFolder,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 14.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Symbols.create_new_folder,
                                  size: 22.0,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 14.0),
                                Text(
                                  "添加自定义文件夹",
                                  style: TextStyle(
                                    color: scheme.primary,
                                    fontSize: 16.0,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    const _GroupHeader("设置"),
                    MochiSection(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14.0,
                        vertical: 4.0,
                      ),
                      children: [
                        if (isAndroid) ...[
                          InkWell(
                            borderRadius: BorderRadius.circular(12.0),
                            onTap: _openManageStorage,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 14.0,
                                horizontal: 4.0,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      "管理外部存储权限",
                                      style: TextStyle(
                                        color: scheme.onSurface,
                                        fontSize: 16.0,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Symbols.open_in_new,
                                    size: 20.0,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Divider(
                            height: 1.0,
                            thickness: 0.6,
                            color:
                                scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 10.0,
                            horizontal: 4.0,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  "不扫描 60 秒以下音频",
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 16.0,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              MochiSwitch(
                                value: _pref.skipShortAudio,
                                onChanged: (v) async {
                                  setState(() {
                                    _pref.skipShortAudio = v;
                                  });
                                  await _savePref();
                                },
                              ),
                            ],
                          ),
                        ),
                        Divider(
                          height: 1.0,
                          thickness: 0.6,
                          color: scheme.outlineVariant.withValues(alpha: 0.6),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12.0),
                          onTap: _editExcludedFolders,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 14.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "被屏蔽的文件夹",
                                    style: TextStyle(
                                      color: scheme.onSurface,
                                      fontSize: 16.0,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                if (_pref.excludedFolders.isNotEmpty) ...[
                                  Text(
                                    "${_pref.excludedFolders.length}",
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                  const SizedBox(width: 4.0),
                                ],
                                Icon(
                                  Symbols.chevron_right,
                                  size: 20.0,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Divider(
                          height: 1.0,
                          thickness: 0.6,
                          color: scheme.outlineVariant.withValues(alpha: 0.6),
                        ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12.0),
                          onTap: _editFilenameKeywords,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12.0,
                              horizontal: 4.0,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        "文件名屏蔽词",
                                        style: TextStyle(
                                          color: scheme.onSurface,
                                          fontSize: 16.0,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 3.0),
                                      Text(
                                        _pref.excludedFilenameKeywords.isEmpty
                                            ? "每行输入一个屏蔽词。下次扫描忽略文件名包含任一屏蔽词的文件，不区分大小写"
                                            : "已配置 ${_pref.excludedFilenameKeywords.length} 个屏蔽词：${_pref.excludedFilenameKeywords.take(3).join('、')}",
                                        style: TextStyle(
                                          color: scheme.onSurfaceVariant,
                                          fontSize: 12.5,
                                          height: 1.35,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8.0),
                                Icon(
                                  Symbols.chevron_right,
                                  size: 20.0,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),

                    if (isAndroid)
                      Padding(
                        padding:
                            const EdgeInsets.fromLTRB(22.0, 10.0, 22.0, 12.0),
                        child: Text(
                          "若使用自定义文件夹功能的同时开启了使用 Android 媒体库功能，那么最终扫描到的歌曲为二者并集。"
                          "如果仅想使用自定义文件夹请关闭使用 Android 媒体库功能。",
                          style: TextStyle(
                            color: scheme.onSurfaceVariant,
                            fontSize: 12.5,
                            height: 1.45,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(22.0, 12.0, 22.0, 2.0),
      child: Text(
        title,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// 底部弹窗：编辑「被屏蔽的文件夹」列表。
class _ExcludedFoldersSheet extends StatefulWidget {
  const _ExcludedFoldersSheet({
    required this.folders,
    required this.onChanged,
  });

  final List<String> folders;
  final Future<void> Function() onChanged;

  @override
  State<_ExcludedFoldersSheet> createState() => _ExcludedFoldersSheetState();
}

class _ExcludedFoldersSheetState extends State<_ExcludedFoldersSheet> {
  Future<void> _add() async {
    final picked = await pickMusicFolder(context);
    if (picked == null || picked.trim().isEmpty || !mounted) return;
    final norm = normalizeDirPath(picked);
    final exists = widget.folders.any(
      (f) =>
          normalizeDirPath(f).toLowerCase() == norm.toLowerCase() ||
          normalizeDirPath(f) == norm,
    );
    if (!exists) {
      setState(() => widget.folders.add(picked));
      await widget.onChanged();
    }
  }

  Future<void> _remove(int idx) async {
    setState(() => widget.folders.removeAt(idx));
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.72,
      ),
      decoration: ShapeDecoration(
        color: MochiTokens.sheetSurfaceColor(context),
        shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10.0),
            Center(
              child: Container(
                width: 36.0,
                height: 4.0,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999.0),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22.0, 12.0, 16.0, 10.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      "被屏蔽的文件夹",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 19.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: "添加屏蔽文件夹",
                    onPressed: _add,
                    icon: Icon(Symbols.create_new_folder, color: scheme.primary),
                  ),
                  IconButton(
                    tooltip: "关闭",
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Symbols.close, color: scheme.onSurface),
                  ),
                ],
              ),
            ),
            if (widget.folders.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24.0,
                  vertical: 32.0,
                ),
                child: Text(
                  "暂无被屏蔽的文件夹，点击右上角添加",
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: widget.folders.length,
                  itemBuilder: (ctx, i) => ListTile(
                    leading: Icon(
                      Symbols.folder_off,
                      color: scheme.onSurfaceVariant,
                    ),
                    title: Text(
                      widget.folders[i],
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: "移除",
                      onPressed: () => _remove(i),
                      icon: Icon(Symbols.delete, color: scheme.error),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12.0),
          ],
        ),
      ),
    );
  }
}

/// 底部弹窗：「扫描音乐」实时进度与扫描完成统计（对齐视频 00:08–00:10 样式）。
class _ScanMusicBottomSheet extends StatefulWidget {
  const _ScanMusicBottomSheet({required this.pref});

  final MediaScanPreference pref;

  @override
  State<_ScanMusicBottomSheet> createState() => _ScanMusicBottomSheetState();
}

class _ScanMusicBottomSheetState extends State<_ScanMusicBottomSheet> {
  bool _done = false;
  String? _error;
  String _currentPath = "准备扫描媒体来源…";
  double? _progress;
  int _scannedCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_runScan());
  }

  Future<void> _runScan() async {
    try {
      final mediaStoreFolders = <String>[];
      if (Platform.isAndroid && widget.pref.useAndroidMediaStore) {
        if (mounted) {
          setState(() => _currentPath = "正在读取 Android 媒体库目录…");
        }
        try {
          final raw = await _platformChannel
              .invokeListMethod<String>("scanMediaStoreFolders");
          if (raw != null) mediaStoreFolders.addAll(raw);
        } catch (err) {
          LOGGER.w("[scan music] scanMediaStoreFolders failed: $err");
        }
      }

      final folders = mergeScanFolders(
        mediaStoreFolders: mediaStoreFolders,
        customFolders: widget.pref.customFolders,
        excludedFolders: widget.pref.excludedFolders,
        useAndroidMediaStore:
            Platform.isAndroid && widget.pref.useAndroidMediaStore,
        caseInsensitivePaths: Platform.isWindows,
      );

      if (folders.isEmpty) {
        if (mounted) {
          setState(() {
            _error = Platform.isAndroid
                ? "未找到可扫描的音乐目录，请开启「使用 Android 媒体库」或添加自定义文件夹。"
                : "请先添加至少一个自定义音乐文件夹。";
            _done = true;
          });
        }
        return;
      }

      final appDir = await getAppDataDir();
      await for (final action in buildIndexFromFoldersRecursively(
        folders: folders,
        indexPath: appDir.path,
      )) {
        if (!mounted) return;
        setState(() {
          _progress = action.progress;
          if (action.message.isNotEmpty) {
            _currentPath = action.message;
          }
        });
      }

      await Future.wait([
        AudioLibrary.initFromIndex(),
        readPlaylists(),
        readLyricSources(),
      ]);
      PlayService.instance.playbackService.startBalanceScan();
      if (!Platform.isAndroid) {
        AutoTagService.instance.start();
      }
      libraryRefreshTick.value++;

      if (mounted) {
        setState(() {
          _scannedCount = AudioLibrary.instance.audioCollection.length;
          _progress = 1.0;
          _done = true;
        });
      }
    } catch (err, trace) {
      LOGGER.e("[scan music] $err", stackTrace: trace);
      if (mounted) {
        setState(() {
          _error = "扫描失败：$err";
          _done = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: ShapeDecoration(
        color: MochiTokens.sheetSurfaceColor(context),
        shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22.0, 18.0, 18.0, 24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      "扫描音乐",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 19.0,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Material(
                    color: scheme.onSurface.withValues(alpha: 0.08),
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _done ? () => Navigator.of(context).pop() : null,
                      child: SizedBox(
                        width: 38.0,
                        height: 38.0,
                        child: Icon(
                          Symbols.close,
                          size: 20.0,
                          color: _done
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant.withValues(alpha: 0.4),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28.0),
              if (!_done) ...[
                Icon(
                  Symbols.music_note,
                  size: 48.0,
                  color: scheme.primary,
                ),
                const SizedBox(height: 18.0),
                Text(
                  "正在扫描音乐",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 20.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10.0),
                Text(
                  _currentPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.0,
                  ),
                ),
                const SizedBox(height: 20.0),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4.0),
                  child: LinearProgressIndicator(
                    value: _progress,
                    minHeight: 4.0,
                  ),
                ),
                const SizedBox(height: 18.0),
              ] else if (_error != null) ...[
                Icon(
                  Symbols.error,
                  size: 48.0,
                  color: scheme.error,
                ),
                const SizedBox(height: 16.0),
                Text(
                  "扫描未完成",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 20.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8.0),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 24.0),
                SizedBox(
                  width: double.infinity,
                  height: 48.0,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14.0),
                      ),
                    ),
                    child: const Text("确定"),
                  ),
                ),
              ] else ...[
                const Icon(
                  Symbols.check_circle,
                  size: 48.0,
                  color: Color(0xFF4CAF50),
                ),
                const SizedBox(height: 16.0),
                Text(
                  "扫描完成",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 20.0,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8.0),
                Text(
                  "共扫描到 $_scannedCount 首歌曲",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 14.0,
                  ),
                ),
                const SizedBox(height: 26.0),
                SizedBox(
                  width: double.infinity,
                  height: 48.0,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14.0),
                      ),
                    ),
                    child: const Text("确定"),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
