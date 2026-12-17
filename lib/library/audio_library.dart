import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';
import 'package:coriander_player/app_settings.dart';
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
    _instance ?? AudioLibrary._([]);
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
  static Future<void> initFromIndex() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final indexPath = "$supportPath${Platform.pathSeparator}index.json";

      final indexStr = File(indexPath).readAsStringSync();
      final Map indexJson = json.decode(indexStr);
      final List foldersJson = indexJson["folders"];
      final List<AudioFolder> folders = [];

      for (Map folderMap in foldersJson) {
        final List audiosJson = folderMap["audios"];
        final List<Audio> audios = [];
        for (Map audioMap in audiosJson) {
          audios.add(Audio.fromMap(audioMap));
        }
        folders.add(AudioFolder.fromMap(folderMap, audios));
      }

      _instance = AudioLibrary._(folders);

      instance.artistCollection.clear();
      instance.albumCollection.clear();
      instance._buildCollections();
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  void _buildCollections() {
    audioCollection.clear();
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
  }) : splitedArtists = artist.split(
          RegExp(AppSettings.instance.artistSplitPattern),
        );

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

    // 安卓端：封面缩略图缓存到磁盘，重启应用后无需重新读取音频文件标签。
    if (Platform.isAndroid) {
      try {
        final cacheDir = await _getCoverCacheDir();
        final key = _coverCacheKey("$path|$modified|$w|$h");
        final cacheFile =
            File("${cacheDir.path}${Platform.pathSeparator}$key.img");
        if (await cacheFile.exists()) {
          final bytes = await cacheFile.readAsBytes();
          if (bytes.isNotEmpty) {
            // 更新访问时间，供 LRU 清理判断
            cacheFile
                .setLastModified(DateTime.now())
                .then((_) {}, onError: (_) {});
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
        .then<ImageProvider?>((value) => value)
        .catchError((_) => null);
  }

  /// audio detail page 不需要频繁调用，缓存 Future 避免重建时重复读取
  /// 200 * 200
  Future<ImageProvider?>? _mediumCoverFuture;
  Future<ImageProvider?> get mediumCover => _mediumCoverFuture ??=
      _getResizedPic(width: 200, height: 200).catchError((_) => null);

  /// now playing 不需要频繁调用，所以不缓存图片
  /// size: 400 * devicePixelRatio（屏幕缩放大小）
  Future<ImageProvider?> get largeCover =>
      _getResizedPic(width: 400, height: 400);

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
  Future<ImageProvider?> get picture => works.first.mediumCover;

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
  Future<ImageProvider?> get cover => works.first.mediumCover;

  Album({required this.name});
}
