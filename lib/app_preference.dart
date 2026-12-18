import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_controls.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/utils.dart';
import 'package:path/path.dart' as path;

class PagePreference {
  int sortMethod;
  SortOrder sortOrder;
  ContentView contentView;

  PagePreference(this.sortMethod, this.sortOrder, this.contentView);

  Map toMap() => {
        "sortMethod": sortMethod,
        "sortOrder": sortOrder.name,
        "contentView": contentView.name,
      };

  factory PagePreference.fromMap(Map map) => PagePreference(
        map["sortMethod"] ?? 0,
        SortOrder.fromString(map["sortOrder"]) ?? SortOrder.ascending,
        ContentView.fromString(map["contentView"]) ?? ContentView.list,
      );
}

class NowPlayingPagePreference {
  NowPlayingViewMode nowPlayingViewMode;
  LyricTextAlign lyricTextAlign;
  double lyricFontSize;
  double translationFontSize;

  NowPlayingPagePreference(
    this.nowPlayingViewMode,
    this.lyricTextAlign,
    this.lyricFontSize,
    this.translationFontSize,
  );

  Map toMap() => {
        "nowPlayingViewMode": nowPlayingViewMode.name,
        "lyricTextAlign": lyricTextAlign.name,
        "lyricFontSize": lyricFontSize,
        "translationFontSize": translationFontSize,
      };

  factory NowPlayingPagePreference.fromMap(Map map) {
    return NowPlayingPagePreference(
      NowPlayingViewMode.fromString(map["nowPlayingViewMode"]) ??
          NowPlayingViewMode.withLyric,
      LyricTextAlign.fromString(map["lyricTextAlign"]) ?? LyricTextAlign.left,
      map["lyricFontSize"] ?? 22.0,
      map["translationFontSize"] ?? 18.0,
    );
  }
}

class PlaybackPreference {
  PlayMode playMode;
  double volumeDsp;

  /// 是否启用音量平衡（响度归一化）。
  bool volumeBalance;

  /// 是否自动为缺少 ReplayGain 标签的本地歌曲写入响度标签（内置 rsgain）。
  bool autoTagReplayGain;

  /// 上一次关闭应用时正在播放的乐曲的 [Audio.path]（全局唯一标识）；为空表示没有记录。
  String? lastPlayedPath;

  /// 上一次关闭应用时的播放进度（秒）。
  double lastPlayedPosition;

  /// 上一次关闭应用时的播放列表（按顺序保存 [Audio.path]），用于重启后恢复完整列表。
  List<String> lastPlayedPlaylistPaths;

  /// 上一次关闭应用时的原始播放列表（未随机时的顺序），用于恢复随机播放开关。
  List<String> lastPlayedPlaylistBackupPaths;

  /// 上一次关闭应用时是否处于随机播放。
  bool lastPlayedShuffle;

  /// 上一次关闭应用时是否正在播放（用于重启后恢复播放/暂停状态）。
  bool lastPlayedPlaying;

  /// 安卓音频输出后端（AAudio / OpenSL ES / AudioTrack，均为共享模式）。
  AndroidAudioOutput androidOutput;

  PlaybackPreference(
    this.playMode,
    this.volumeDsp, {
    this.volumeBalance = false,
    this.autoTagReplayGain = true,
    this.lastPlayedPath,
    this.lastPlayedPosition = 0.0,
    this.lastPlayedPlaylistPaths = const [],
    this.lastPlayedPlaylistBackupPaths = const [],
    this.lastPlayedShuffle = false,
    this.lastPlayedPlaying = false,
    this.androidOutput = AndroidAudioOutput.aaudio,
  });

  Map toMap() => {
        "playMode": playMode.name,
        "volumeDsp": volumeDsp,
        "volumeBalance": volumeBalance,
        "autoTagReplayGain": autoTagReplayGain,
        "lastPlayedPath": lastPlayedPath,
        "lastPlayedPosition": lastPlayedPosition,
        "lastPlayedPlaylistPaths": lastPlayedPlaylistPaths,
        "lastPlayedPlaylistBackupPaths": lastPlayedPlaylistBackupPaths,
        "lastPlayedShuffle": lastPlayedShuffle,
        "lastPlayedPlaying": lastPlayedPlaying,
        "androidOutput": androidOutput.name,
      };

  factory PlaybackPreference.fromMap(Map map) => PlaybackPreference(
        PlayMode.fromString(map["playMode"]) ?? PlayMode.forward,
        (map["volumeDsp"] as num?)?.toDouble() ?? 1.0,
        volumeBalance: map["volumeBalance"] as bool? ?? false,
        autoTagReplayGain: map["autoTagReplayGain"] as bool? ?? true,
        lastPlayedPath: map["lastPlayedPath"] as String?,
        lastPlayedPosition:
            (map["lastPlayedPosition"] as num?)?.toDouble() ?? 0.0,
        lastPlayedPlaylistPaths: _stringList(map["lastPlayedPlaylistPaths"]),
        lastPlayedPlaylistBackupPaths:
            _stringList(map["lastPlayedPlaylistBackupPaths"]),
        lastPlayedShuffle: map["lastPlayedShuffle"] as bool? ?? false,
        lastPlayedPlaying: map["lastPlayedPlaying"] as bool? ?? false,
        androidOutput:
            AndroidAudioOutput.fromString(map["androidOutput"] as String?),
      );

  static List<String> _stringList(dynamic value) {
    if (value is! List) return const [];
    return value.whereType<String>().toList();
  }
}

class AppPreference {
  var audiosPagePref = PagePreference(0, SortOrder.ascending, ContentView.list);

  var artistsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.table);

  var artistDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var albumsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.table);

  var albumDetailPagePref =
      PagePreference(2, SortOrder.ascending, ContentView.list);

  var foldersPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var folderDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var playlistsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var playlistDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var jellyfinPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  int startPage = 0;

  var playbackPref = PlaybackPreference(PlayMode.forward, 1.0);

  var nowPlayingPagePref = NowPlayingPagePreference(
      NowPlayingViewMode.withLyric, LyricTextAlign.left, 22.0, 18.0);

  Future<void> save() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final appPreferencePath = path.join(supportPath, "app_preference.json");

      Map prefMap = {
        "audiosPagePref": audiosPagePref.toMap(),
        "artistsPagePref": artistsPagePref.toMap(),
        "artistDetailPagePref": artistDetailPagePref.toMap(),
        "albumsPagePref": albumsPagePref.toMap(),
        "albumDetailPagePref": albumDetailPagePref.toMap(),
        "foldersPagePref": foldersPagePref.toMap(),
        "folderDetailPagePref": folderDetailPagePref.toMap(),
        "playlistsPagePref": playlistsPagePref.toMap(),
        "playlistDetailPagePref": playlistDetailPagePref.toMap(),
        "jellyfinPagePref": jellyfinPagePref.toMap(),
        "startPage": startPage,
        "playbackPref": playbackPref.toMap(),
        "nowPlayingPagePref": nowPlayingPagePref.toMap(),
      };

      final prefJson = json.encode(prefMap);
      final output = await File(appPreferencePath).create(recursive: true);
      await output.writeAsString(prefJson);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  static Future<void> read() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final appPreferencePath = path.join(supportPath, "app_preference.json");

      final prefJson = await File(appPreferencePath).readAsString();
      final Map prefMap = json.decode(prefJson);

      instance.audiosPagePref =
          PagePreference.fromMap(prefMap["audiosPagePref"]);
      instance.artistsPagePref =
          PagePreference.fromMap(prefMap["artistsPagePref"]);
      instance.artistDetailPagePref = PagePreference.fromMap(
        prefMap["artistDetailPagePref"],
      );
      instance.albumsPagePref =
          PagePreference.fromMap(prefMap["albumsPagePref"]);
      instance.albumDetailPagePref = PagePreference.fromMap(
        prefMap["albumDetailPagePref"],
      );
      instance.foldersPagePref =
          PagePreference.fromMap(prefMap["foldersPagePref"]);
      instance.folderDetailPagePref = PagePreference.fromMap(
        prefMap["folderDetailPagePref"],
      );
      instance.playlistsPagePref = PagePreference.fromMap(
        prefMap["playlistsPagePref"],
      );
      instance.playlistDetailPagePref = PagePreference.fromMap(
        prefMap["playlistDetailPagePref"],
      );
      if (prefMap["jellyfinPagePref"] != null) {
        instance.jellyfinPagePref = PagePreference.fromMap(
          prefMap["jellyfinPagePref"],
        );
      }
      instance.startPage = prefMap["startPage"];
      instance.playbackPref =
          PlaybackPreference.fromMap(prefMap["playbackPref"]);
      instance.nowPlayingPagePref =
          NowPlayingPagePreference.fromMap(prefMap["nowPlayingPagePref"]);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  static final AppPreference instance = AppPreference();
}
