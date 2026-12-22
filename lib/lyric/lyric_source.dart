import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/utils.dart';

enum LyricSourceType {
  qq("qq"),
  kugou("kugou"),
  netease("netease"),
  local("local");

  final String name;
  const LyricSourceType(this.name);
}

/// 默认歌词来源
class LyricSource {
  LyricSourceType source;
  int? qqSongId;
  String? kugouSongHash;
  String? neteaseSongId;

  LyricSource(this.source,
      {this.qqSongId, this.kugouSongHash, this.neteaseSongId});

  static LyricSource fromMap(Map map) {
    if (map["source"] == "qq") {
      return LyricSource(LyricSourceType.qq, qqSongId: map["id"]);
    } else if (map["source"] == "kugou") {
      return LyricSource(LyricSourceType.kugou, kugouSongHash: map["id"]);
    } else if (map["source"] == "netease") {
      return LyricSource(LyricSourceType.netease, neteaseSongId: map["id"]);
    } else {
      return LyricSource(LyricSourceType.local);
    }
  }

  Map toMap() {
    switch (source) {
      case LyricSourceType.qq:
        return {"source": source.name, "id": qqSongId};
      case LyricSourceType.kugou:
        return {"source": source.name, "id": kugouSongHash};
      case LyricSourceType.netease:
        return {"source": source.name, "id": neteaseSongId};
      case LyricSourceType.local:
        return {"source": source.name, "id": null};
    }
  }
}

Map<String, LyricSource> LYRIC_SOURCES = {};

Future<void> readLyricSources() async {
  try {
    final supportPath = (await getAppDataDir()).path;
    final lyricSourcePath =
        "$supportPath${Platform.pathSeparator}lyric_source.json";

    final file = File(lyricSourcePath);
    if (!file.existsSync()) return;
    final lyricSourceStr = file.readAsStringSync();
    final Map lyricSourceJson = json.decode(lyricSourceStr);

    final loaded = <String, LyricSource>{};
    for (final item in lyricSourceJson.entries) {
      final key = item.key.toString();
      // 保留远程音源（如 jellyfin://）的歌词绑定，仅对本地路径检查文件是否存在
      final isRemoteKey = key.contains("://");
      if (!isRemoteKey && !File(key).existsSync()) continue;
      loaded[key] = LyricSource.fromMap(item.value);
    }
    LYRIC_SOURCES
      ..clear()
      ..addAll(loaded);
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }
}

Future<void> saveLyricSources() async {
  try {
    final supportPath = (await getAppDataDir()).path;
    final lyricSourcePath =
        "$supportPath${Platform.pathSeparator}lyric_source.json";

    Map<String, Map> lyricSourceMaps = {};
    for (final item in LYRIC_SOURCES.entries) {
      lyricSourceMaps[item.key] = item.value.toMap();
    }

    final lyricSourceJson = json.encode(lyricSourceMaps);
    final tmpPath =
        "$lyricSourcePath.${DateTime.now().microsecondsSinceEpoch}.tmp";
    final tmpFile = await File(tmpPath).create(recursive: true);
    await tmpFile.writeAsString(lyricSourceJson);
    await tmpFile.rename(lyricSourcePath);
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }
}
