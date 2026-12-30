import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/media_scan_filter.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/painting.dart';

/// 音乐来源
enum AudioSourceType {
  /// 本地文件
  local,

  /// Jellyfin 媒体服务器
  jellyfin;

  static AudioSourceType fromName(String? name) {
    for (var value in AudioSourceType.values) {
      if (value.name == name) return value;
    }
    return AudioSourceType.local;
  }
}

/// 由 Jellyfin 模块注册：根据 item id 实时生成带鉴权的流地址。
///
/// 采用「运行时解析」而非「存储完整 URL」，避免把 AccessToken（api_key）
/// 随 [Audio.toMap] 写入 playlists.json 等文件（那会绕过 DPAPI 加密），
/// 同时保证重新登录、token 轮换后地址依然有效。
String? Function(String sourceId)? jellyfinStreamUrlResolver;

/// 由 Jellyfin 模块注册：根据封面所在 item id 实时生成带鉴权的图片地址。
String? Function(String coverItemId)? jellyfinCoverUrlResolver;

Future<Directory>? _coverCacheDirFuture;
bool _coverCachePruned = false;

/// 有界 LRU 封面 Future 缓存：避免每首播放过的曲目把 200/400px 高清 `MemoryImage`
/// 永久钉死在 `Audio` 实例中导致长时间播放后内存持续增长。
class _BoundedCoverCache {
  _BoundedCoverCache(this.maxEntries);

  final int maxEntries;
  final Map<String, Future<ImageProvider?>> _map = {};

  Future<ImageProvider?> getOrLoad(
    String key,
    Future<ImageProvider?> Function() loader,
  ) {
    final existing = _map.remove(key);
    if (existing != null) {
      _map[key] = existing;
      return existing;
    }
    final future = loader().catchError((_) => null);
    _map[key] = future;
    while (_map.length > maxEntries) {
      _map.remove(_map.keys.first);
    }
    return future;
  }
}

final _mediumCoverLru = _BoundedCoverCache(32);
final _largeCoverLru = _BoundedCoverCache(8);

/// 封面缩略图磁盘缓存目录（应用数据目录下的 cover_cache）。
Future<Directory> _getCoverCacheDir() async {
  final future = _coverCacheDirFuture ??= () async {
    final base = await getAppDataDir();
    final dir = Directory("${base.path}${Platform.pathSeparator}cover_cache");
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (!_coverCachePruned) {
      _coverCachePruned = true;
      // 后台清理过期缓存，不阻塞封面加载
      _pruneCoverCache(dir);
    }
    return dir;
  }();
  try {
    return await future;
  } catch (_) {
    _coverCacheDirFuture = null;
    rethrow;
  }
}

/// 清理封面缓存：删除 30 天未访问的文件；若文件数仍超过 2000，
/// 按最近访问时间从旧到新删除多余部分。
Future<void> _pruneCoverCache(Directory dir) async {
  try {
    const maxAge = Duration(days: 30);
    const maxFiles = 2000;
    final now = DateTime.now();
    final entries = <MapEntry<File, DateTime>>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith(".img")) continue;
      try {
        final stat = await entity.stat();
        if (now.difference(stat.modified) > maxAge) {
          await entity.delete();
        } else {
          entries.add(MapEntry(entity, stat.modified));
        }
      } catch (_) {}
    }
    if (entries.length > maxFiles) {
      entries.sort((a, b) => a.value.compareTo(b.value));
      final removeCount = entries.length - maxFiles;
      for (var i = 0; i < removeCount; i++) {
        try {
          await entries[i].key.delete();
        } catch (_) {}
      }
    }
  } catch (_) {
    // 清理失败不影响正常使用
  }
}

/// 稳定的 32 位 FNV-1a 哈希，用于生成缓存文件名（不依赖运行时随机种子）。
String _coverCacheKey(String input) {
  var hash = 0x811c9dc5;
  for (final code in input.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return "${input.length.toRadixString(16)}_${hash.toRadixString(16).padLeft(8, '0')}";
}

Future<void> _writeCoverCache(File file, Uint8List bytes) async {
  try {
    final tmp = File(
      "${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp",
    );
    await tmp.writeAsBytes(bytes, flush: false);
    await tmp.rename(file.path);
  } catch (_) {
    // 缓存写入失败不影响正常显示
  }
}

/// from index.json
class AudioLibrary {
  List<AudioFolder> folders;

  AudioLibrary._(this.folders);

  /// 所有音乐
  List<Audio> audioCollection = [];

  Map<String, Artist> artistCollection = {};

  Map<String, Album> albumCollection = {};

  /// must call [initFromIndex]
  static AudioLibrary get instance {
    _instance ??= AudioLibrary._([]);
    return _instance!;
  }

  static AudioLibrary? _instance;

  /// 目前 index 结构：
  /// ```json
  /// {
  ///     "folders": [
  ///         {
  ///             "audios": [
  ///                 {...},
  ///                 ...
  ///             ],
  ///             ...
  ///         },
  ///         ...
  ///     ],
  ///     "version": 110
  /// }
  /// ```
  /// 被用户隐藏或永久删除的歌曲路径（持久化到 hidden_audios.json），
  /// 载入索引时自动过滤，避免重新扫描后再次出现。
  final Set<String> hiddenAudioPaths = {};

  /// 已隐藏的歌曲（保留完整元数据，供「已隐藏音乐」页面展示与取消隐藏）。
  final List<Audio> hiddenAudios = [];

  /// 已隐藏歌曲原本所属的文件夹路径（取消隐藏时恢复到原文件夹）。
  final Map<String, String> _hiddenAudioFolderPaths = {};

  static const _hiddenFileName = "hidden_audios.json";

  static Future<void> initFromIndex() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final indexPath = "$supportPath${Platform.pathSeparator}index.json";

      final hiddenPaths = <String>{};
      try {
        final hiddenFile =
            File("$supportPath${Platform.pathSeparator}$_hiddenFileName");
        if (hiddenFile.existsSync()) {
          final decoded = json.decode(hiddenFile.readAsStringSync());
          if (decoded is List) {
            hiddenPaths.addAll(decoded.map((e) => e.toString()));
          }
        }
      } catch (_) {
        // 隐藏记录损坏时忽略，不影响音乐库载入
      }

      final indexStr = File(indexPath).readAsStringSync();
      final Map indexJson = json.decode(indexStr);
      final List foldersJson = indexJson["folders"];
      final List<AudioFolder> folders = [];
      final List<Audio> hiddenAudios = [];
      final Map<String, String> hiddenFolderPaths = {};

      final scanPref = AppPreference.instance.mediaScanPref;
      final caseInsensitive = Platform.isWindows;
      final seenAudioPaths = <String>{};

      for (Map folderMap in foldersJson) {
        final folderPath = folderMap["path"] as String? ?? "";
        final List audiosJson = folderMap["audios"];
        final List<Audio> audios = [];
        for (Map audioMap in audiosJson) {
          final audio = Audio.fromMap(audioMap);
          if (hiddenPaths.contains(audio.path)) {
            hiddenAudios.add(audio);
            hiddenFolderPaths[audio.path] = folderPath;
            continue;
          }
          if (!audio.isRemote &&
              shouldExcludeAudio(
                path: audio.path,
                durationSecs: audio.duration,
                skipShortAudio: scanPref.skipShortAudio,
                excludedFolders: scanPref.excludedFolders,
                excludedFilenameKeywords: scanPref.excludedFilenameKeywords,
                caseInsensitivePaths: caseInsensitive,
              )) {
            continue;
          }
          final dedupKey =
              caseInsensitive ? audio.path.toLowerCase() : audio.path;
          if (!seenAudioPaths.add(dedupKey)) continue;
          audios.add(audio);
        }
        if (audios.isNotEmpty) {
          folders.add(AudioFolder.fromMap(folderMap, audios));
        }
      }

      _instance = AudioLibrary._(folders)
        ..hiddenAudioPaths.addAll(hiddenPaths)
        ..hiddenAudios.addAll(hiddenAudios)
        .._hiddenAudioFolderPaths.addAll(hiddenFolderPaths);

      instance.artistCollection.clear();
      instance.albumCollection.clear();
      instance._buildCollections();
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  void _buildCollections() {
    audioCollection.clear();
    artistCollection.clear();
    albumCollection.clear();
    for (var f in folders) {
      audioCollection.addAll(f.audios);
    }

    for (Audio audio in audioCollection) {
      for (String artistName in audio.splitedArtists) {
        /// 如果artistCollection中有artistName指向的artist，putIfAbsent会返回该artist。
        /// 随后往这个artist里添加该audio。
        ///
        /// 如果没有，创建一个名字为artistName的空艺术家，并将artistName与之相连。
        /// 随后往这个artist里添加该audio。
        artistCollection
            .putIfAbsent(artistName, () => Artist(name: artistName))
            .works
            .add(audio);
      }

      /// 如果albumCollection中有audio.album指向的album，putIfAbsent会返回该album。
      /// 随后往这个album里添加该audio。
      ///
      /// 如果没有，创建一个名字为audio.album的空艺术家，并将audio.album与之相连。
      /// 随后往这个album里添加该audio。
      albumCollection
          .putIfAbsent(audio.album, () => Album(name: audio.album))
          .works
          .add(audio);
    }

    /// 将艺术家和专辑链接起来
    for (Artist artist in artistCollection.values) {
      for (Audio audio in artist.works) {
        artist.albumsMap.putIfAbsent(
          audio.album,
          () => albumCollection[audio.album]!,
        );
      }
    }

    /// 将专辑和艺术家链接起来
    for (Album album in albumCollection.values) {
      for (Audio audio in album.works) {
        for (String artistName in audio.splitedArtists) {
          album.artistsMap.putIfAbsent(
            artistName,
            () => artistCollection[artistName]!,
          );
        }
      }
    }
  }

  Future<void> _saveHiddenAudios() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final file =
          File("$supportPath${Platform.pathSeparator}$_hiddenFileName");
      await file.writeAsString(json.encode(hiddenAudioPaths.toList()));
    } catch (err, trace) {
      LOGGER.e("[hidden audios] $err", stackTrace: trace);
    }
  }

  /// 隐藏歌曲：从曲库集合中移除并持久化，重启或重新扫描后仍保持隐藏。
  Future<void> hideAudio(Audio audio) async {
    hiddenAudioPaths.add(audio.path);
    if (!hiddenAudios.any((a) => a.path == audio.path)) {
      hiddenAudios.add(audio);
    }
    for (final folder in folders) {
      if (folder.audios.any((a) => a.path == audio.path)) {
        _hiddenAudioFolderPaths[audio.path] = folder.path;
        folder.audios.removeWhere((a) => a.path == audio.path);
      }
    }
    _buildCollections();
    await _saveHiddenAudios();
  }

  /// 取消隐藏歌曲：从隐藏集合移除并恢复到原文件夹，重新加入曲库。
  Future<void> unhideAudio(Audio audio) async {
    if (!hiddenAudioPaths.remove(audio.path)) return;
    hiddenAudios.removeWhere((a) => a.path == audio.path);
    final folderPath = _hiddenAudioFolderPaths.remove(audio.path);
    AudioFolder? target;
    if (folderPath != null) {
      for (final folder in folders) {
        if (folder.path == folderPath) {
          target = folder;
          break;
        }
      }
    }
    if (target == null) {
      // 没有原文件夹记录时按文件所在目录匹配已有文件夹
      final dir = File(audio.path).parent.path;
      for (final folder in folders) {
        if (folder.path == dir) {
          target = folder;
          break;
        }
      }
    }
    if (target == null && !audio.isRemote) {
      target = AudioFolder([], File(audio.path).parent.path, 0, 0);
      folders.add(target);
    }
    if (target != null && !target.audios.any((a) => a.path == audio.path)) {
      target.audios.add(audio);
    }
    _buildCollections();
    await _saveHiddenAudios();
  }

  /// 永久删除歌曲后调用：记录隐藏路径防止旧索引重新载入，但不再保留在
  /// 「已隐藏音乐」列表中（文件已不存在，无法恢复）。
  Future<void> hideDeletedAudio(Audio audio) async {
    hiddenAudioPaths.add(audio.path);
    hiddenAudios.removeWhere((a) => a.path == audio.path);
    _hiddenAudioFolderPaths.remove(audio.path);
    for (final folder in folders) {
      folder.audios.removeWhere((a) => a.path == audio.path);
    }
    _buildCollections();
    await _saveHiddenAudios();
  }

  /// 永久删除本地歌曲文件并从曲库移除；远程音源仅从曲库隐藏。
  Future<bool> deleteAudioPermanently(Audio audio) async {
    if (!audio.isRemote) {
      try {
        final file = File(audio.path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (err, trace) {
        LOGGER.e("[delete audio] $err", stackTrace: trace);
        return false;
      }
    }
    await hideDeletedAudio(audio);
    return true;
  }

  @override
  String toString() {
    return folders.toString();
  }
}

class AudioFolder {
  List<Audio> audios;

  /// absolute path
  String path;

  /// secs since UNIX EPOCH
  int modified;

  /// secs since UNIX EPOCH
  int latest;

  AudioFolder(this.audios, this.path, this.modified, this.latest);

  factory AudioFolder.fromMap(Map map, List<Audio> audios) =>
      AudioFolder(audios, map["path"], map["modified"], map["latest"]);

  @override
  String toString() {
    return {
      "audios": audios.toString(),
      "path": path,
      "modified":
          DateTime.fromMillisecondsSinceEpoch(modified * 1000).toString(),
    }.toString();
  }
}

class Audio {
  String title;

  /// 从音乐标签中读取的艺术家字符串，可能包含多个艺术家，以“、”，“/”等分隔。
  String artist;

  /// 分割[artist]得到的结果
  List<String> splitedArtists;

  String album;

  /// 0: 没有track
  int track;

  /// audio's duration in secs
  int duration;

  /// kbps
  int? bitrate;

  int? sampleRate;

  /// 本地文件：绝对路径；
  /// 远程（Jellyfin）：形如 `jellyfin://{itemId}` 的合成唯一键。
  /// 无论何种来源，[path] 都作为全局唯一标识（歌单、歌词来源、封面缓存的 key）。
  String path;

  /// secs since UNIX EPOCH
  int modified;

  /// secs since UNIX EPOCH
  int created;

  /// 标签来源（Lofty、Windows、null）
  String? by;

  /// 音乐来源：本地文件或 Jellyfin
  AudioSourceType source;

  /// 远程音源在服务器上的 id（如 Jellyfin item id）。本地音源为 null。
  String? sourceId;

  /// 远程音源封面所在的 item id（可能是曲目自身或所属专辑）。
  /// 为 null 表示没有封面。不含 token，可安全落盘。
  String? coverItemId;

  /// ReplayGain 曲目增益（dB，参考 -18 LUFS；R128 标签在 Rust 侧已换算到该参考）。
  double? replayGainTrackGain;

  /// ReplayGain 曲目峰值（线性，1.0 表示 0 dBFS）。
  double? replayGainTrackPeak;

  /// ReplayGain 专辑增益（dB，参考 -18 LUFS）。
  double? replayGainAlbumGain;

  /// ReplayGain 专辑峰值（线性）。
  double? replayGainAlbumPeak;

  Future<ImageProvider?>? _coverFuture;
  ImageProvider? _cachedCover;
  bool _coverResolved = false;

  /// 已解析完成的 48x48 封面同步缓存；命中时列表项可直接同步绘制，零占位闪烁与 FutureBuilder 开销。
  ImageProvider? get cachedCover => _cachedCover;

  /// 是否已完成过一次 48x48 封面解析（包含无封面的情况）。
  bool get hasResolvedCover => _coverResolved;

  /// 缓存的文件大小（字节）；本地文件首次读取时通过 `File.lengthSync()` 获取并缓存。
  int? _fileSizeBytes;

  /// 本地文件大小（字节）；远程音源或文件不存在时返回 0。
  int get fileSizeBytes {
    final cached = _fileSizeBytes;
    if (cached != null) return cached;
    if (isRemote) return _fileSizeBytes = 0;
    try {
      final f = File(path);
      return _fileSizeBytes = f.existsSync() ? f.lengthSync() : 0;
    } catch (_) {
      return _fileSizeBytes = 0;
    }
  }

  /// 可读文件大小文案（如 `"42.6 MB"`），未知时为空串。
  String get fileSizeLabel => formatFileSize(fileSizeBytes);

  /// 是否为远程音源
  bool get isRemote => source != AudioSourceType.local;

  /// 交给播放器的地址：远程音源实时解析出带鉴权的流地址，本地音源为文件路径。
  /// 未登录 / 无法解析时回退为 [path]（BASS 会报错并提示，属预期行为）。
  String get playablePath {
    if (isRemote && sourceId != null) {
      return jellyfinStreamUrlResolver?.call(sourceId!) ?? path;
    }
    return path;
  }

  static List<String> _splitArtists(String artist) {
    final separators = AppSettings.instance.artistSeparator
        .map((s) => s.toString())
        .where((s) => s.isNotEmpty)
        .toList();
    if (separators.isEmpty) {
      final trimmed = artist.trim();
      return trimmed.isEmpty ? const [] : [trimmed];
    }
    final pattern = separators.map(RegExp.escape).join("|");
    return artist
        .split(RegExp(pattern))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// 以“、”和“/”分割艺术家，会把名称中带有这些符号的艺术家分割。
  /// 暂时想不到别的方法。
  Audio(
    this.title,
    this.artist,
    this.album,
    this.track,
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.path,
    this.modified,
    this.created,
    this.by, {
    this.source = AudioSourceType.local,
    this.sourceId,
    this.coverItemId,
    this.replayGainTrackGain,
    this.replayGainTrackPeak,
    this.replayGainAlbumGain,
    this.replayGainAlbumPeak,
  }) : splitedArtists = _splitArtists(artist);

  factory Audio.fromMap(Map map) => Audio(
        map["title"],
        map["artist"],
        map["album"],
        map["track"] ?? 0,
        map["duration"] ?? 0,
        map["bitrate"],
        map["sample_rate"],
        map["path"],
        map["modified"],
        map["created"],
        map["by"],
        source: AudioSourceType.fromName(map["source"]),
        sourceId: map["source_id"],
        coverItemId: map["cover_item_id"],
        replayGainTrackGain: (map["replaygain_track_gain"] as num?)?.toDouble(),
        replayGainTrackPeak: (map["replaygain_track_peak"] as num?)?.toDouble(),
        replayGainAlbumGain: (map["replaygain_album_gain"] as num?)?.toDouble(),
        replayGainAlbumPeak: (map["replaygain_album_peak"] as num?)?.toDouble(),
      );

  Map toMap() => {
        "title": title,
        "artist": artist,
        "album": album,
        "track": track,
        "duration": duration,
        "bitrate": bitrate,
        "sample_rate": sampleRate,
        "path": path,
        "modified": modified,
        "created": created,
        "by": by,
        "source": source.name,
        "source_id": sourceId,
        "cover_item_id": coverItemId,
        "replaygain_track_gain": replayGainTrackGain,
        "replaygain_track_peak": replayGainTrackPeak,
        "replaygain_album_gain": replayGainAlbumGain,
        "replaygain_album_peak": replayGainAlbumPeak,
      };

  /// 读取音乐图片，自动适应缩放。
  /// 本地音源从文件标签读取；远程音源从服务器图片地址加载。
  Future<ImageProvider?> _getResizedPic({
    required int width,
    required int height,
  }) async {
    final ratio = PlatformDispatcher.instance.views.first.devicePixelRatio;
    final w = (width * ratio).round();
    final h = (height * ratio).round();

    if (isRemote) {
      if (coverItemId == null) return null;

      final base = jellyfinCoverUrlResolver?.call(coverItemId!);
      if (base == null) return null;

      /// 让服务器按需返回合适尺寸的图片，减少流量与内存
      final sep = base.contains("?") ? "&" : "?";
      final sizedUrl = "$base${sep}fillWidth=$w&fillHeight=$h";
      return ResizeImage(NetworkImage(sizedUrl), width: w, height: h);
    }

    // 安卓端与 Linux 桌面端：封面缩略图缓存到磁盘，避免反复滚动时在 Rust 多线程中
    // 重复解码无损原图导致高 CPU 与 glibc 多 arena 内存膨胀。
    if (Platform.isAndroid || Platform.isLinux) {
      try {
        final cacheDir = await _getCoverCacheDir();
        final key = _coverCacheKey("$path|$modified|$w|$h");
        final cacheFile =
            File("${cacheDir.path}${Platform.pathSeparator}$key.img");
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.isNotEmpty) {
            return MemoryImage(bytes);
          }
        }

        final pic = await getPictureFromPath(
          path: path,
          width: w,
          height: h,
        );
        if (pic == null) return null;
        // 后台写入磁盘缓存，不阻塞当前显示
        _writeCoverCache(cacheFile, pic);
        return MemoryImage(pic);
      } catch (err) {
        LOGGER.w("[cover cache] $err");
      }
    }

    return getPictureFromPath(
      path: path,
      width: w,
      height: h,
    ).then((pic) {
      if (pic == null) return null;

      return MemoryImage(pic);
    });
  }

  /// 缓存 ImageProvider而不是Uint8List（bytes）
  /// 缓存bytes时，每次加载图片都要重新解码，内存占用很大。快速滚动时能到700mb
  /// 缓存ImageProvider不用重新解码。快速滚动时最多250mb
  /// 48*48
  Future<ImageProvider?> get cover {
    // 复用同一个 Future，避免同一首歌被重复读取封面（例如列表项重建/多个组件同时请求）
    return _coverFuture ??= _getResizedPic(width: 48, height: 48)
        .then<ImageProvider?>((value) {
          _cachedCover = value;
          _coverResolved = true;
          return value;
        })
        .catchError((_) {
          _coverResolved = true;
          return null;
        });
  }

  /// audio detail page（200 * 200），走全局有界 LRU（最多 32 张），避免无限常驻内存
  Future<ImageProvider?> get mediumCover => _mediumCoverLru.getOrLoad(
        "$path|$modified|200",
        () => _getResizedPic(width: 200, height: 200),
      );

  /// now playing（400 * devicePixelRatio），走全局有界 LRU（最多 8 张），切歌自动淘汰旧图
  Future<ImageProvider?> get largeCover => _largeCoverLru.getOrLoad(
        "$path|$modified|400",
        () => _getResizedPic(width: 400, height: 400),
      );

  Future<Uint8List?>? _artworkFuture;

  /// 获取用于系统媒体控制（通知栏 / 锁屏 / 状态栏媒体卡片）的封面原始字节。
  /// 本地音源从文件标签读取，远程音源从服务器下载；结果按曲目实例缓存。
  Future<Uint8List?> getArtworkBytes({int size = 512}) {
    return _artworkFuture ??= () async {
      try {
        if (isRemote) {
          if (coverItemId == null) return null;
          final base = jellyfinCoverUrlResolver?.call(coverItemId!);
          if (base == null) return null;
          final sep = base.contains("?") ? "&" : "?";
          final url = "$base${sep}fillWidth=$size&fillHeight=$size";
          final client = HttpClient();
          try {
            final request = await client.getUrl(Uri.parse(url));
            final response = await request.close();
            if (response.statusCode != 200) return null;
            final builder = BytesBuilder(copy: false);
            await for (final chunk in response) {
              builder.add(chunk);
            }
            final bytes = builder.takeBytes();
            return bytes.isEmpty ? null : bytes;
          } finally {
            client.close();
          }
        }
        final bytes = await getPictureFromPath(
          path: path,
          width: size,
          height: size,
        );
        return (bytes == null || bytes.isEmpty) ? null : bytes;
      } catch (err) {
        LOGGER.w("[artwork] $err");
        return null;
      }
    }();
  }

  @override
  String toString() {
    return {
      "title": title,
      "artist": artist,
      "album": album,
      "path": path,
      "modified":
          DateTime.fromMillisecondsSinceEpoch(modified * 1000).toString(),
      "created": DateTime.fromMillisecondsSinceEpoch(created * 1000).toString(),
    }.toString();
  }
}

class Artist {
  String name;

  /// 所有专辑
  Map<String, Album> albumsMap = {};

  /// 作品
  List<Audio> works = [];

  /// 只能用在artist detail page
  /// 200*200
  Future<ImageProvider?> get picture =>
      works.isEmpty ? Future.value(null) : works.first.mediumCover;

  Artist({required this.name});
}

class Album {
  String name;

  /// 参与的艺术家
  Map<String, Artist> artistsMap = {};

  /// 作品
  List<Audio> works = [];

  /// 只能用在album detail page
  /// 200*200
  Future<ImageProvider?> get cover =>
      works.isEmpty ? Future.value(null) : works.first.mediumCover;

  Album({required this.name});
}
