import 'dart:convert';
import 'dart:math';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/lyric/krc.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/lyric/qrc.dart';
import 'package:coriander_player/utils.dart';
import 'package:music_api/music_api.dart';

enum ResultSource { qq, kugou, netease }

double _computeScore(Audio audio, String title, String artists, String album) {
  int maxScore = audio.title.length + audio.artist.length + audio.album.length;
  if (maxScore <= 0) return 0.0;
  int score = 0;

  int minTitleLength = min(audio.title.length, title.length);
  for (int i = 0; i < minTitleLength; ++i) {
    if (audio.title[i] == title[i]) score += 1;
  }

  int minArtistLength = min(audio.artist.length, artists.length);
  for (int i = 0; i < minArtistLength; ++i) {
    if (audio.artist[i] == artists[i]) score += 1;
  }

  int minAlbumLength = min(audio.album.length, album.length);
  for (int i = 0; i < minAlbumLength; ++i) {
    if (audio.album[i] == album[i]) score += 1;
  }

  return score / maxScore;
}

class SongSearchResult {
  ResultSource source;
  String title;
  String artists;
  String album;
  double score;

  /// for qq result
  int? qqSongId;

  /// for netease result
  String? neteaseSongId;

  /// for kugou result
  String? kugouSongHash;

  SongSearchResult(
      this.source, this.title, this.artists, this.album, this.score,
      {this.qqSongId, this.neteaseSongId, this.kugouSongHash});

  @override
  String toString() {
    return json.encode({
      "source": source.toString(),
      "title": title,
      "artists": artists,
      "album": album,
      "score": score,
    });
  }

  static SongSearchResult fromQQSearchResult(Map itemSong, Audio audio) {
    final List singer = (itemSong["singer"] as List?) ?? const [];
    final buffer = StringBuffer();
    for (int i = 0; i < singer.length; ++i) {
      final name = (singer[i] is Map ? singer[i]["name"] : null)?.toString() ?? "";
      if (name.isEmpty) continue;
      if (buffer.isNotEmpty) buffer.write("、");
      buffer.write(name);
    }

    final title = (itemSong["name"] ?? "").toString();
    final albumMap = itemSong["album"];
    final album = (albumMap is Map ? albumMap["title"] : null)?.toString() ?? "";
    final artists = buffer.toString();

    return SongSearchResult(
      ResultSource.qq,
      title,
      artists,
      album,
      _computeScore(audio, title, artists, album),
      qqSongId: (itemSong["id"] as num?)?.toInt(),
    );
  }

  static SongSearchResult fromNeteaseSearchResult(Map song, Audio audio) {
    final title = (song["name"] ?? "").toString();

    final List artistList = (song["artists"] as List?) ?? const [];
    final buffer = StringBuffer();
    for (int i = 0; i < artistList.length; ++i) {
      final name =
          (artistList[i] is Map ? artistList[i]["name"] : null)?.toString() ?? "";
      if (name.isEmpty) continue;
      if (buffer.isNotEmpty) buffer.write("、");
      buffer.write(name);
    }
    final artists = buffer.toString();

    final albumMap = song["album"];
    final album = (albumMap is Map ? albumMap["name"] : null)?.toString() ?? "";

    return SongSearchResult(
      ResultSource.netease,
      title,
      artists,
      album,
      _computeScore(audio, title, artists, album),
      neteaseSongId: song["id"]?.toString(),
    );
  }

  static SongSearchResult fromKugouSearchResult(Map info, Audio audio) {
    final title = (info["songname"] ?? "").toString();
    final album = (info["album_name"] ?? "").toString();
    final artists = (info["singername"] ?? "").toString();

    return SongSearchResult(
      ResultSource.kugou,
      title,
      artists,
      album,
      _computeScore(audio, title, artists, album),
      kugouSongHash: info["hash"]?.toString(),
    );
  }
}

Future<List<SongSearchResult>> uniSearch(Audio audio) async {
  final query = audio.title;
  final List<SongSearchResult> result = [];

  Future<void> searchKugou() async {
    try {
      final data = (await KuGou.searchSong(keyword: query)).data;
      final list = data is Map && data["data"] is Map
          ? data["data"]["info"]
          : null;
      if (list is! List) return;
      for (int j = 0; j < list.length && j < 5; j++) {
        if (list[j] is Map) {
          result.add(SongSearchResult.fromKugouSearchResult(list[j], audio));
        }
      }
    } catch (err, trace) {
      LOGGER.w("[uniSearch kugou] query=$query: $err", stackTrace: trace);
    }
  }

  Future<void> searchNetease() async {
    try {
      final data = (await Netease.search(keyWord: query)).data;
      final list = data is Map && data["result"] is Map
          ? data["result"]["songs"]
          : null;
      if (list is! List) return;
      for (int k = 0; k < list.length && k < 5; k++) {
        if (list[k] is Map) {
          result.add(SongSearchResult.fromNeteaseSearchResult(list[k], audio));
        }
      }
    } catch (err, trace) {
      LOGGER.w("[uniSearch netease] query=$query: $err", stackTrace: trace);
    }
  }

  Future<void> searchQQ() async {
    try {
      final data = (await QQ.search(keyWord: query)).data;
      final list = data is Map &&
              data["req"] is Map &&
              data["req"]["data"] is Map &&
              data["req"]["data"]["body"] is Map
          ? data["req"]["data"]["body"]["item_song"]
          : null;
      if (list is! List) return;
      for (int i = 0; i < list.length && i < 5; i++) {
        if (list[i] is Map) {
          result.add(SongSearchResult.fromQQSearchResult(list[i], audio));
        }
      }
    } catch (err, trace) {
      LOGGER.w("[uniSearch qq] query=$query: $err", stackTrace: trace);
    }
  }

  await Future.wait([searchKugou(), searchNetease(), searchQQ()]);
  result.sort((a, b) => b.score.compareTo(a.score));
  return result;
}

Future<Lrc?> _getNeteaseUnsyncLyric(String neteaseSongId) async {
  try {
    final answer = await Netease.lyric(id: neteaseSongId);
    final data = answer.data;
    final lrcText = data is Map && data["lrc"] is Map ? data["lrc"]["lyric"] : null;
    if (lrcText is String && lrcText.isNotEmpty) {
      final lrcTrans =
          data["tlyric"] is Map ? data["tlyric"]["lyric"] : null;
      final combined = (lrcTrans is String && lrcTrans.isNotEmpty)
          ? "$lrcText\n$lrcTrans"
          : lrcText;
      return Lrc.fromLrcText(
        combined,
        LrcSource.web,
        separator: "┃",
      );
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }

  return null;
}

Future<Qrc?> _getQQSyncLyric(int qqSongId) async {
  try {
    final answer = await QQ.songLyric3(songId: qqSongId);
    final qrcText = answer.data["lyric"];
    if (qrcText is String) {
      final qrcTransRawStr = answer.data["trans"];
      if (qrcTransRawStr is String) {
        return Qrc.fromQrcText(qrcText, qrcTransRawStr);
      }
      return Qrc.fromQrcText(qrcText);
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }

  return null;
}

Future<Krc?> _getKugouSyncLyric(String kugouSongHash) async {
  try {
    final answer = await KuGou.krc(hash: kugouSongHash);
    final krcText = answer.data["lyric"];
    if (krcText is String) {
      return Krc.fromKrcText(krcText);
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }

  return null;
}

Future<Lyric?> getOnlineLyric({
  int? qqSongId,
  String? kugouSongHash,
  String? neteaseSongId,
}) async {
  Lyric? lyric;
  if (qqSongId != null) {
    lyric = (await _getQQSyncLyric(qqSongId));
  } else if (kugouSongHash != null) {
    lyric = (await _getKugouSyncLyric(kugouSongHash));
  } else if (neteaseSongId != null) {
    lyric = await _getNeteaseUnsyncLyric(neteaseSongId);
  }
  return lyric;
}

Future<Lyric?> getMostMatchedLyric(Audio audio) async {
  final unisearchResult = await uniSearch(audio);
  if (unisearchResult.isEmpty) return null;

  final mostMatch = unisearchResult.first;

  return switch (mostMatch.source) {
    ResultSource.qq => getOnlineLyric(qqSongId: mostMatch.qqSongId),
    ResultSource.kugou =>
      getOnlineLyric(kugouSongHash: mostMatch.kugouSongHash),
    ResultSource.netease =>
      getOnlineLyric(neteaseSongId: mostMatch.neteaseSongId),
  };
}
