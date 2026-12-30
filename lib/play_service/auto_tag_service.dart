import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 自动为缺少 ReplayGain 标签的本地歌曲写入响度标签（使用内置的 rsgain）。
///
/// 仅处理本地文件（Jellyfin 远程音源不参与）。写入完成后刷新索引，
/// 并原地更新内存中的 [Audio]，使音量平衡立即使用标签增益。
class AutoTagService {
  AutoTagService._();

  static final AutoTagService instance = AutoTagService._();

  /// rsgain 支持写入标签的扩展名（仅本地文件）。
  static const Set<String> supportedExtensions = {
    "flac",
    "mp3",
    "m4a",
    "ogg",
    "oga",
    "spx",
    "opus",
    "ape",
    "wav",
    "wv",
    "aif",
    "aiff",
    "dsf",
    "tak",
    "mp2",
    "wma",
    "mka",
  };

  /// 测试用：覆盖 rsgain.exe 路径。
  @visibleForTesting
  String? rsgainPathOverride;

  /// 当前状态文本（null 表示空闲）。
  final ValueNotifier<String?> status = ValueNotifier(null);

  /// 是否正在写入标签。
  final ValueNotifier<bool> tagging = ValueNotifier(false);

  bool _running = false;
  bool _runRequested = false;
  bool _hasResolvedRsgainPath = false;
  String? _cachedRsgainPath;

  /// 该音频是否需要自动写入响度标签：本地、扩展名受支持、没有 ReplayGain 增益。
  static bool isCandidate(
    Audio audio, {
    bool Function(String path)? fileExists,
  }) {
    return isCandidatePath(
      path: audio.path,
      isRemote: audio.isRemote,
      trackGain: audio.replayGainTrackGain,
      albumGain: audio.replayGainAlbumGain,
      fileExists: fileExists,
    );
  }

  /// [isCandidate] 的纯逻辑版本，便于单元测试。
  static bool isCandidatePath({
    required String path,
    bool isRemote = false,
    double? trackGain,
    double? albumGain,
    bool Function(String path)? fileExists,
  }) {
    if (isRemote) return false;
    final ext = p.extension(path).replaceFirst(".", "").toLowerCase();
    if (!supportedExtensions.contains(ext)) return false;
    if (trackGain != null || albumGain != null) return false;
    if (fileExists != null && !fileExists(path)) return false;
    return true;
  }

  /// 将待处理文件按所在目录分组（同一目录即一张专辑，rsgain 据此计算专辑增益），
  /// 并按文件数量与命令行长度切分为批次。
  static List<List<String>> planBatches(
    List<String> paths, {
    int maxFilesPerBatch = 40,
    int maxCommandChars = 20000,
  }) {
    String parentDirOf(String file) {
      final slash = file.lastIndexOf('/');
      final backslash = file.lastIndexOf('\\');
      final idx = slash > backslash ? slash : backslash;
      return idx >= 0 ? file.substring(0, idx) : '.';
    }

    final groups = <String, List<String>>{};
    for (final file in paths) {
      groups.putIfAbsent(parentDirOf(file), () => []).add(file);
    }
    final dirs = groups.keys.toList()..sort();
    final batches = <List<String>>[];
    for (final dir in dirs) {
      final files = groups[dir]!..sort();
      var current = <String>[];
      var chars = 0;
      for (final file in files) {
        final cost = file.length + 3;
        if (current.isNotEmpty &&
            (current.length >= maxFilesPerBatch ||
                chars + cost > maxCommandChars)) {
          batches.add(current);
          current = [];
          chars = 0;
        }
        current.add(file);
        chars += cost;
      }
      if (current.isNotEmpty) batches.add(current);
    }
    return batches;
  }

  /// 当前平台是否存在可用的 rsgain 二进制。
  bool get isAvailable => !Platform.isAndroid && resolveRsgainPath() != null;

  /// 解析 rsgain 路径（纯逻辑辅助，便于单元测试）。
  @visibleForTesting
  static String? resolveRsgainPathForPlatform({
    required bool isWindows,
    required bool isLinux,
    required String executablePath,
    required String currentDir,
    String? pathEnv,
    String? overridePath,
    bool Function(String path)? fileExists,
  }) {
    final exists = fileExists ?? (String path) => File(path).existsSync();
    if (overridePath != null && exists(overridePath)) {
      return overridePath;
    }
    if (isWindows) {
      final ctx = p.windows;
      final exeDir = ctx.dirname(executablePath);
      final candidates = [
        ctx.join(exeDir, "rsgain", "rsgain.exe"),
        ctx.join(currentDir, "rsgain", "rsgain.exe"),
      ];
      for (final c in candidates) {
        if (exists(c)) return c;
      }
      return null;
    }
    if (isLinux) {
      final ctx = p.posix;
      final exeDir = ctx.dirname(executablePath);
      final candidates = <String>[
        ctx.join(exeDir, "rsgain", "rsgain"),
        ctx.join(exeDir, "rsgain"),
        ctx.join(currentDir, "rsgain", "rsgain"),
      ];
      if (pathEnv != null && pathEnv.isNotEmpty) {
        for (final dir in pathEnv.split(":")) {
          if (dir.trim().isEmpty) continue;
          candidates.add(ctx.join(dir.trim(), "rsgain"));
        }
      }
      for (final c in candidates) {
        if (exists(c)) return c;
      }
    }
    return null;
  }

  /// 解析内置或系统 PATH 中的 rsgain 路径（非测试覆盖路径时缓存结果，避免设置页重建期反复扫描 PATH）。
  String? resolveRsgainPath() {
    if (rsgainPathOverride == null && _hasResolvedRsgainPath) {
      return _cachedRsgainPath;
    }
    final resolved = resolveRsgainPathForPlatform(
      isWindows: Platform.isWindows,
      isLinux: Platform.isLinux,
      executablePath: Platform.resolvedExecutable,
      currentDir: Directory.current.path,
      pathEnv: Platform.environment["PATH"],
      overridePath: rsgainPathOverride,
    );
    if (rsgainPathOverride == null) {
      _cachedRsgainPath = resolved;
      _hasResolvedRsgainPath = true;
    }
    return resolved;
  }

  /// 扫描本地曲库并后台写入标签。会等待本轮完成（可 await）。
  Future<void> start() async {
    if (!AppPreference.instance.playbackPref.autoTagReplayGain) return;
    if (_running) {
      _runRequested = true;
      return;
    }
    _running = true;
    tagging.value = true;
    try {
      do {
        _runRequested = false;
        await _runOnce();
      } while (_runRequested &&
          AppPreference.instance.playbackPref.autoTagReplayGain);
    } finally {
      _running = false;
      tagging.value = false;
      status.value = null;
    }
  }

  Future<void> _runOnce() async {
    final rsgain = resolveRsgainPath();
    if (rsgain == null) {
      LOGGER.w("[auto tag] rsgain not found");
      status.value = Platform.isLinux
          ? "未检测到 rsgain，跳过自动写入标签"
          : "未找到内置 rsgain，无法自动写入标签";
      return;
    }

    final candidates = AudioLibrary.instance.audioCollection
        .where(
          (audio) => isCandidate(
            audio,
            fileExists: (path) => File(path).existsSync(),
          ),
        )
        .map((audio) => audio.path)
        .toList();
    if (candidates.isEmpty) return;

    final batches = planBatches(candidates);
    LOGGER.i(
      "[auto tag] ${candidates.length} files without tags, ${batches.length} batches",
    );
    final touched = <String>[];
    var processed = 0;
    for (final batch in batches) {
      status.value = "正在写入响度标签 $processed/${candidates.length}";
      final ok = await _runRsgain(rsgain, batch);
      processed += batch.length;
      // 即使 rsgain 返回非 0，也刷新索引：可能已写入部分文件。
      touched.addAll(batch);
      if (!ok) {
        LOGGER.e("[auto tag] batch failed: ${batch.first} 等 ${batch.length} 个文件");
      }
    }

    status.value = "正在更新索引…";
    await refreshAfterTagging(touched);
    LOGGER.i("[auto tag] done, processed ${touched.length} files");
  }

  Future<bool> _runRsgain(String rsgain, List<String> files) async {
    try {
      final result = await Process.run(
        rsgain,
        ["custom", "-a", "-s", "i", "-l", "-18", "-c", "p", "-q", ...files],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
        runInShell: false,
      );
      if (result.exitCode != 0) {
        LOGGER.e(
          "[auto tag] rsgain exit ${result.exitCode}: "
          "${result.stdout}\n${result.stderr}",
        );
        return false;
      }
      return true;
    } catch (err, trace) {
      LOGGER.e("[auto tag] rsgain failed: $err", stackTrace: trace);
      return false;
    }
  }

  /// rsgain 写入标签后刷新索引，并原地更新内存中的 [Audio]（避免界面持有的引用失效）。
  Future<void> refreshAfterTagging(List<String> paths) async {
    try {
      final dir = await getAppDataDir();
      await updateIndex(indexPath: dir.path).drain<void>();
      final indexFile = File(p.join(dir.path, "index.json"));
      if (!indexFile.existsSync()) return;
      final indexJson = json.decode(indexFile.readAsStringSync());
      final infoByPath = <String, Map>{};
      final folders = indexJson["folders"];
      if (folders is List) {
        for (final folder in folders) {
          final audios = folder["audios"];
          if (audios is! List) continue;
          for (final audio in audios) {
            if (audio is Map && audio["path"] is String) {
              infoByPath[audio["path"]] = audio;
            }
          }
        }
      }
      final changed = paths.where(infoByPath.containsKey).toSet();
      if (changed.isEmpty) return;

      void apply(Audio audio) {
        if (!changed.contains(audio.path)) return;
        final info = infoByPath[audio.path]!;
        audio.modified = (info["modified"] as num?)?.toInt() ?? audio.modified;
        audio.replayGainTrackGain =
            (info["replaygain_track_gain"] as num?)?.toDouble();
        audio.replayGainTrackPeak =
            (info["replaygain_track_peak"] as num?)?.toDouble();
        audio.replayGainAlbumGain =
            (info["replaygain_album_gain"] as num?)?.toDouble();
        audio.replayGainAlbumPeak =
            (info["replaygain_album_peak"] as num?)?.toDouble();
      }

      for (final audio in AudioLibrary.instance.audioCollection) {
        apply(audio);
      }
      for (final playlist in PLAYLISTS) {
        for (final audio in playlist.audios.values) {
          apply(audio);
        }
      }
      final playback = PlayService.instance.playbackService;
      for (final audio in playback.playlist.value) {
        apply(audio);
      }
      final nowPlaying = playback.nowPlaying;
      if (nowPlaying != null) apply(nowPlaying);

      playback.refreshVolumeBalance();
    } catch (err, trace) {
      LOGGER.e("[auto tag] refresh index failed: $err", stackTrace: trace);
    }
  }
}
