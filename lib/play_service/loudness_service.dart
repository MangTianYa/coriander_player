import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/src/bass/bass_loudness.dart';
import 'package:coriander_player/utils.dart';
import 'package:path/path.dart' as path;

/// 单曲响度缓存项。[lufs] 与 [peak] 为 null 表示分析失败（跳过重试）。
class LoudnessEntry {
  final int modified;
  final double? lufs;
  final double? peak;
  final bool failed;

  const LoudnessEntry({
    required this.modified,
    this.lufs,
    this.peak,
    this.failed = false,
  });

  Map toMap() => {
        "modified": modified,
        if (lufs != null) "lufs": lufs,
        if (peak != null) "peak": peak,
        if (failed) "failed": true,
      };

  factory LoudnessEntry.fromMap(Map map) => LoudnessEntry(
        modified: (map["modified"] as num?)?.toInt() ?? 0,
        lufs: (map["lufs"] as num?)?.toDouble(),
        peak: (map["peak"] as num?)?.toDouble(),
        failed: map["failed"] == true,
      );
}

class _AnalysisTask {
  final String path;
  final int modified;
  final Completer<double?> completer;

  _AnalysisTask(this.path, this.modified, this.completer);
}

/// 音量平衡（响度归一化）服务。
///
/// 增益来源优先级：
/// 1. 文件标签中的 ReplayGain / R128 增益（索引时由 Rust/Lofty 读取）；
/// 2. 本地自动分析（仅桌面端）：用 BASS 解码 + EBU R128 计算积分响度与采样峰值，
///    结果按 路径+修改时间 缓存到 `loudness_cache.json`，后台 isolate 中执行。
///
/// 安卓端不进行本地分析（避免解码整曲带来的 CPU / 内存与耗电开销），
/// 仅使用文件标签中的 ReplayGain / R128 增益；没有标签的曲目不做平衡。
///
/// 所有增益最终换算到目标响度 [targetLufs]，并受峰值上限 [peakCeilingDb]
/// 约束（避免正增益导致削波）。远程音源（Jellyfin）暂不参与平衡。
class LoudnessService {
  LoudnessService._();

  static final LoudnessService instance = LoudnessService._();

  /// 是否支持本地响度分析（解码整曲计算 LUFS）。安卓端禁用，仅使用标签。
  static bool get localAnalysisSupported => !Platform.isAndroid;

  /// 目标响度（LUFS）。取流媒体常用的 -14 LUFS，避免整体音量明显变小。
  static const double targetLufs = -14.0;

  /// ReplayGain 标签（及已换算的 R128 标签）的参考响度：89 dB SPL ≈ -18 LUFS。
  static const double replayGainReferenceLufs = -18.0;

  /// 允许的峰值上限（dBFS），留 1 dB 余量防止削波。
  static const double peakCeilingDb = -1.0;

  /// 最大提升 / 衰减范围（dB）。
  static const double maxGainDb = 12.0;
  static const double minGainDb = -24.0;

  final Map<String, LoudnessEntry> _entries = {};
  final Map<String, Completer<double?>> _inflight = {};
  final List<_AnalysisTask> _queue = [];
  bool _running = false;
  bool _loaded = false;
  bool _scanning = false;
  bool _scanRequested = false;
  String? _cachePath;

  /// 某一曲目的分析结果写入缓存后回调（主 isolate）。
  void Function(String path)? onEntryUpdated;

  /// 根据分析得到的响度与峰值计算增益（dB）。
  static double? computeGainDb({required double? lufs, double? peak}) {
    if (lufs == null || !lufs.isFinite) return null;
    return _clampGain(targetLufs - lufs, peak);
  }

  /// 根据 ReplayGain 标签增益（参考 -18 LUFS）换算到本应用目标响度的增益（dB）。
  static double? computeTagGainDb({required double? tagGainDb, double? peak}) {
    if (tagGainDb == null || !tagGainDb.isFinite) return null;
    final gain = tagGainDb + (targetLufs - replayGainReferenceLufs);
    return _clampGain(gain, peak);
  }

  static double _clampGain(double gainDb, double? peak) {
    var g = gainDb;
    if (peak != null && peak.isFinite && peak > 0) {
      final maxByPeak = peakCeilingDb - 20 * math.log(peak) / math.ln10;
      if (g > maxByPeak) g = maxByPeak;
    }
    return g.clamp(minGainDb, maxGainDb).toDouble();
  }

  static double linearFromDb(double db) => math.pow(10, db / 20).toDouble();

  /// 该曲目是否带有任意 ReplayGain / R128 响度标签信息。
  static bool hasReplayGainTag(Audio audio) =>
      audio.replayGainTrackGain != null ||
      audio.replayGainTrackPeak != null ||
      audio.replayGainAlbumGain != null ||
      audio.replayGainAlbumPeak != null;

  /// 格式化增益标签值（dB），例如 "-9.91 dB"、"+1.20 dB"。
  static String formatGainDb(double? gainDb) {
    if (gainDb == null) return "无";
    final sign = gainDb > 0 ? "+" : "";
    return "$sign${gainDb.toStringAsFixed(2)} dB";
  }

  /// 格式化峰值标签值（线性，1.0 对应 0 dBFS）。
  static String formatPeak(double? peak) {
    if (peak == null) return "无";
    return peak.toStringAsFixed(4);
  }

  Future<String?> _ensureCachePath() async {
    if (_cachePath != null) return _cachePath;
    try {
      final dir = await getAppDataDir();
      _cachePath = path.join(dir.path, "loudness_cache.json");
    } catch (err, trace) {
      LOGGER.e("[loudness] resolve cache path failed: $err", stackTrace: trace);
    }
    return _cachePath;
  }

  /// 读取本地缓存文件（幂等）。应在播放恢复前调用。
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    // 安卓端仅使用标签，不读取/写入本地分析缓存。
    if (!localAnalysisSupported) return;
    try {
      final cachePath = await _ensureCachePath();
      if (cachePath == null) return;
      final file = File(cachePath);
      if (!await file.exists()) return;
      final map = json.decode(await file.readAsString());
      final entries = map["entries"];
      if (entries is Map) {
        entries.forEach((key, value) {
          if (key is String && value is Map) {
            _entries[key] = LoudnessEntry.fromMap(value);
          }
        });
      }
      LOGGER.i("[loudness] loaded ${_entries.length} cached entries");
    } catch (err, trace) {
      LOGGER.e("[loudness] load cache failed: $err", stackTrace: trace);
    }
  }

  String _resolveBassLibPath() {
    if (Platform.isAndroid) return "libbass.so";
    return path.join(
      path.dirname(Platform.resolvedExecutable),
      "BASS",
      "bass.dll",
    );
  }

  /// 该曲目是否还需要自动分析（远程音源、带 ReplayGain 标签、已缓存均不需要；
  /// 安卓端不支持本地分析，始终返回 false）。
  bool needsAnalysis(Audio audio) {
    if (!localAnalysisSupported) return false;
    if (audio.isRemote) return false;
    if (audio.replayGainTrackGain != null ||
        audio.replayGainAlbumGain != null) {
      return false;
    }
    final entry = _entries[audio.path];
    if (entry != null && entry.modified == audio.modified) return false;
    return true;
  }

  /// 当前可用的增益（dB）；没有标签也没有缓存时返回 null。
  double? gainDbFor(Audio audio) {
    if (audio.isRemote) return null;

    final tagGain = audio.replayGainTrackGain ?? audio.replayGainAlbumGain;
    if (tagGain != null) {
      final peak = audio.replayGainTrackGain != null
          ? (audio.replayGainTrackPeak ?? audio.replayGainAlbumPeak)
          : (audio.replayGainAlbumPeak ?? audio.replayGainTrackPeak);
      return computeTagGainDb(tagGainDb: tagGain, peak: peak);
    }

    // 安卓端仅使用标签，忽略本地分析缓存。
    if (!localAnalysisSupported) return null;

    final entry = _entries[audio.path];
    if (entry == null || entry.modified != audio.modified || entry.failed) {
      return null;
    }
    return computeGainDb(lufs: entry.lufs, peak: entry.peak);
  }

  /// 请求分析某一曲目并返回增益（dB）。已有缓存/标签时立即返回。
  /// [priority] 为 true 时插入队列头部（当前播放曲目优先）。
  Future<double?> analyze(Audio audio, {bool priority = false}) {
    if (!localAnalysisSupported) return Future.value(gainDbFor(audio));
    if (!needsAnalysis(audio)) return Future.value(gainDbFor(audio));

    final existing = _inflight[audio.path];
    if (existing != null) return existing.future;

    final completer = Completer<double?>();
    _inflight[audio.path] = completer;
    final task = _AnalysisTask(audio.path, audio.modified, completer);
    if (priority) {
      _queue.insert(0, task);
    } else {
      _queue.add(task);
    }
    unawaited(_runQueue());
    return completer.future;
  }

  Future<void> _runQueue() async {
    if (_running) return;
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final task = _queue.removeAt(0);
        try {
          // 只捕获可跨 isolate 传递的基本值（不能捕获含 Completer 的 task 对象）
          final analysisPath = task.path;
          final bassLib = _resolveBassLibPath();
          final result = await Isolate.run(
            () => analyzeLoudnessInIsolate(analysisPath, bassLib),
          );
          double? gain;
          if (result == null) {
            _entries[task.path] = LoudnessEntry(
              modified: task.modified,
              failed: true,
            );
          } else {
            final entry = LoudnessEntry(
              modified: task.modified,
              lufs: result.lufs,
              peak: result.peak,
            );
            _entries[task.path] = entry;
            gain = computeGainDb(lufs: entry.lufs, peak: entry.peak);
            LOGGER.i(
              "[loudness] ${task.path}: ${result.lufs.toStringAsFixed(2)} LUFS, "
              "peak ${result.peak.toStringAsFixed(3)}, "
              "gain ${gain?.toStringAsFixed(2)} dB",
            );
          }
          await _save();
          _inflight.remove(task.path);
          if (!task.completer.isCompleted) task.completer.complete(gain);
          onEntryUpdated?.call(task.path);
        } catch (err, trace) {
          LOGGER.e("[loudness] analyze failed: ${task.path}: $err",
              stackTrace: trace);
          _entries[task.path] = LoudnessEntry(
            modified: task.modified,
            failed: true,
          );
          _inflight.remove(task.path);
          await _save();
          if (!task.completer.isCompleted) task.completer.complete(null);
          onEntryUpdated?.call(task.path);
        }
      }
    } finally {
      _running = false;
    }
  }

  /// 后台顺序扫描整个音乐库中尚未分析的本地曲目。
  /// [shouldContinue] 返回 false 时在完成当前曲目后停止。
  Future<void> scanLibrary(
    List<Audio> audios, {
    bool Function()? shouldContinue,
  }) async {
    if (!localAnalysisSupported) return;
    if (_scanning) {
      _scanRequested = true;
      return;
    }
    _scanning = true;
    try {
      do {
        _scanRequested = false;
        for (final audio in audios) {
          if (shouldContinue != null && !shouldContinue()) return;
          if (!needsAnalysis(audio)) continue;
          await analyze(audio);
        }
      } while (_scanRequested && (shouldContinue?.call() ?? true));
    } finally {
      _scanning = false;
    }
  }

  Future<void> _save() async {
    final cachePath = _cachePath ?? await _ensureCachePath();
    if (cachePath == null) return;
    try {
      final file = File(cachePath);
      await file.writeAsString(_encodeCache());
    } catch (err, trace) {
      LOGGER.e("[loudness] save cache failed: $err", stackTrace: trace);
    }
  }

  /// 同步写入缓存（用于退出应用时确保落盘）。
  void saveSync() {
    if (!localAnalysisSupported) return;
    final cachePath = _cachePath;
    if (cachePath == null) return;
    try {
      File(cachePath).writeAsStringSync(_encodeCache());
    } catch (err, trace) {
      LOGGER.e("[loudness] save cache sync failed: $err", stackTrace: trace);
    }
  }

  String _encodeCache() => json.encode({
        "version": 1,
        "entries": {
          for (final entry in _entries.entries) entry.key: entry.value.toMap(),
        },
      });
}
