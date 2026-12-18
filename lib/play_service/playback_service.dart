import 'dart:async';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/jellyfin/jellyfin_source.dart';
import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/rust/api/smtc_flutter.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/foundation.dart';

enum PlayMode {
  /// 顺序播放到播放列表结尾
  forward,

  /// 循环整个播放列表
  loop,

  /// 循环播放单曲
  singleLoop;

  static PlayMode? fromString(String playMode) {
    for (var value in PlayMode.values) {
      if (value.name == playMode) return value;
    }
    return null;
  }
}

/// 只通知 now playing 变更
class PlaybackService extends ChangeNotifier {
  final PlayService playService;

  late StreamSubscription _playerStateStreamSub;
  late StreamSubscription _smtcEventStreamSub;

  PlaybackService(this.playService) {
    _playerStateStreamSub = playerStateStream.listen((event) {
      if (event == PlayerState.completed) {
        _autoNextAudio();
      }
    });

    _smtcEventStreamSub = _smtc.subscribeToControlEvents().listen((event) {
      switch (event) {
        case SMTCControlEvent.play:
          start();
          break;
        case SMTCControlEvent.pause:
          pause();
          break;
        case SMTCControlEvent.previous:
          lastAudio();
          break;
        case SMTCControlEvent.next:
          nextAudio();
          break;
        case SMTCControlEvent.unknown:
      }
    });

    positionStream.listen((progress) {
      _smtc.updateTimeProperties(progress: (progress * 1000).floor());
    });

    _loudness.onEntryUpdated = _onLoudnessUpdated;
  }

  final _player = BassPlayer();
  final _smtc = SmtcFlutter();
  final _pref = AppPreference.instance.playbackPref;
  final _loudness = LoudnessService.instance;

  /// 当前曲目实际应用的音量平衡增益（dB）；null 表示未应用（关闭/远程/分析中/无数据）。
  final ValueNotifier<double?> balanceGainDb = ValueNotifier(null);

  /// 当前曲目是否正在后台分析响度。
  final ValueNotifier<bool> balanceAnalyzing = ValueNotifier(false);

  bool get volumeBalanceEnabled => _pref.volumeBalance;

  /// 开关音量平衡：立即对当前曲目生效，并在开启时后台分析曲库中尚未分析的曲目。
  void setVolumeBalance(bool enabled) {
    if (_pref.volumeBalance == enabled) return;
    _pref.volumeBalance = enabled;
    if (enabled) {
      _applyVolumeBalance();
      startBalanceScan();
    } else {
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
    }
    notifyListeners();
  }

  /// 后台顺序分析音乐库中尚未分析的本地曲目（仅在开启音量平衡时执行）。
  void startBalanceScan() {
    if (!_pref.volumeBalance) return;
    _loudness.scanLibrary(
      AudioLibrary.instance.audioCollection,
      shouldContinue: () => _pref.volumeBalance,
    );
  }

  /// 曲目标签/响度数据更新后重新应用当前曲目的音量平衡增益。
  void refreshVolumeBalance() {
    _applyVolumeBalance();
    notifyListeners();
  }

  void _onLoudnessUpdated(String path) {
    if (nowPlaying?.path != path) return;
    if (!_pref.volumeBalance) return;
    balanceAnalyzing.value = false;
    _applyVolumeBalance();
  }

  /// 计算并应用当前曲目的音量平衡增益；若尚无数据则请求后台分析（当前曲目优先）。
  void _applyVolumeBalance() {
    final audio = nowPlaying;
    if (!_pref.volumeBalance || audio == null || audio.isRemote) {
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      return;
    }

    final gainDb = _loudness.gainDbFor(audio);
    if (gainDb != null) {
      balanceAnalyzing.value = false;
      _setBalanceGain(gainDb);
      return;
    }

    _setBalanceGain(null);
    if (!_loudness.needsAnalysis(audio)) return;

    balanceAnalyzing.value = true;
    _loudness.analyze(audio, priority: true).then((g) {
      if (!_pref.volumeBalance) return;
      if (nowPlaying?.path != audio.path) return;
      balanceAnalyzing.value = false;
      if (g != null) _setBalanceGain(g);
    }).catchError((err) {
      LOGGER.e("[volume balance] analyze error: $err");
      if (nowPlaying?.path == audio.path) {
        balanceAnalyzing.value = false;
      }
    });
  }

  void _setBalanceGain(double? gainDb) {
    if (gainDb == null) {
      _player.setBalanceGain(1.0);
      balanceGainDb.value = null;
      return;
    }
    _player.setBalanceGain(LoudnessService.linearFromDb(gainDb));
    balanceGainDb.value = gainDb;
    LOGGER.i("[volume balance] apply ${gainDb.toStringAsFixed(2)} dB");
  }

  late final _exclusiveMode = ValueNotifier(_player.exclusiveMode);
  ValueNotifier<bool> get exclusiveMode => _exclusiveMode;

  /// 独占模式（仅 Windows：WASAPI 独占；安卓不提供独占输出）
  void useExclusiveMode(bool exclusive) {
    _player.useExclusiveMode(exclusive);
    // 若独占启动失败自动回退到共享模式，同步真实状态
    _exclusiveMode.value = _player.exclusiveMode;
  }

  late final _androidOutput = ValueNotifier(_player.androidOutput);
  ValueNotifier<AndroidAudioOutput> get androidOutput => _androidOutput;

  /// 切换安卓音频输出后端（AAudio / OpenSL ES / AudioTrack）。
  /// 切换成功会保存到偏好设置；失败时播放器已自动回滚到原后端。
  Future<void> setAndroidOutput(AndroidAudioOutput mode) async {
    if (_androidOutput.value == mode) return;
    final ok = _player.setAndroidOutput(mode);
    _androidOutput.value = _player.androidOutput;
    if (ok) {
      _pref.androidOutput = _player.androidOutput;
      await AppPreference.instance.save();
    }
  }

  Audio? nowPlaying;

  int? _playlistIndex;
  int get playlistIndex => _playlistIndex ?? 0;

  final ValueNotifier<List<Audio>> playlist = ValueNotifier([]);
  List<Audio> _playlistBackup = [];

  late final _playMode = ValueNotifier(_pref.playMode);
  ValueNotifier<PlayMode> get playMode => _playMode;

  void setPlayMode(PlayMode playMode) {
    this.playMode.value = playMode;
    _pref.playMode = playMode;
  }

  late final _shuffle = ValueNotifier(false);
  ValueNotifier<bool> get shuffle => _shuffle;

  /// 音频总时长（秒）。
  ///
  /// 远程音源（Jellyfin）走 [BASS_StreamCreateURL]，BASS 的
  /// [BASS_ChannelGetLength] 只能得到「已下载字节」对应的长度，
  /// 无法反映歌曲真实时长（进度条会因此错乱、无法拖动）。
  /// 这里改用 Jellyfin 元数据里的真实时长（[Audio.duration]）。
  double get length {
    final np = nowPlaying;
    if (np != null && np.isRemote && np.duration > 0) {
      return np.duration.toDouble();
    }
    return _player.length;
  }

  double get position => _player.position;

  PlayerState get playerState => _player.playerState;

  double get volumeDsp => _player.volumeDsp;

  /// 修改解码时的音量（不影响 Windows 系统音量）
  void setVolumeDsp(double volume) {
    _player.setVolumeDsp(volume);
    _pref.volumeDsp = volume;
  }

  Stream<double> get positionStream => _player.positionStream;

  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  /// 1. 更新 [_playlistIndex] 为 [audioIndex]
  /// 2. 更新 [nowPlaying] 为 playlist[_nowPlayingIndex]
  /// 3. _bassPlayer.setSource
  /// 4. 设置解码音量
  /// 4. 获取歌词 **将 [_nextLyricLine] 置为0**
  /// 5. 播放
  /// 6. 通知并更新主题色
  void _loadAndPlay(int audioIndex, List<Audio> playlist) {
    try {
      _playlistIndex = audioIndex;
      final audio = playlist[audioIndex];
      nowPlaying = audio;
      balanceAnalyzing.value = false;
      _setBalanceGain(null);

      // 先更新 now playing 与歌词，UI 立即响应，不等待音源加载。
      notifyListeners();
      playService.lyricService.updateLyric();
      ThemeProvider.instance.applyThemeFromAudio(audio);

      if (audio.isRemote) {
        // 网络流：在后台创建，避免阻塞 UI（切歌不卡顿）。
        _player.setSourceAsync(audio.playablePath, isUrl: true).then((_) {
          // 期间用户又切歌了，放弃本次播放。
          if (nowPlaying != audio) return;
          _afterSourceLoaded(audio);
        }).catchError((err) {
          LOGGER.e("[load and play async] $err");
          showTextOnSnackBar(err.toString());
        });
      } else {
        _player.setSource(audio.playablePath, isUrl: false);
        _afterSourceLoaded(audio);
      }
    } catch (err) {
      LOGGER.e("[load and play] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 音源加载完成后：设置音量、开始播放、更新 SMTC 显示。
  ///
  /// 传入 [resumePosition] 时用于恢复上一次播放：把播放位置定位到该进度；
  /// [resumePlay] 为 true 时按上次的播放状态自动继续播放，否则保持暂停
  /// 等待用户手动继续；为 null 时正常开始播放。
  void _afterSourceLoaded(
    Audio audio, {
    double? resumePosition,
    bool resumePlay = false,
  }) {
    try {
      setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);
      _applyVolumeBalance();

      final restoring = resumePosition != null;
      if (restoring) {
        final total = length;
        var pos = resumePosition;
        // 进度超出时长或已接近结尾（例如上次在曲末关闭），从头开始
        if (total > 0 && (pos >= total || total - pos < 1.0)) {
          pos = 0.0;
        }
        if (pos > 0) {
          _player.seek(pos);
        }
        if (resumePlay) {
          _player.start();
          _exclusiveMode.value = _player.exclusiveMode;
          _smtc.updateState(state: SMTCState.playing);
        } else {
          _smtc.updateState(state: SMTCState.paused);
        }
        _smtc.updateTimeProperties(progress: (pos * 1000).floor());
      } else {
        _player.start();
        _exclusiveMode.value = _player.exclusiveMode;
        _smtc.updateState(state: SMTCState.playing);
      }

      _smtc.updateDisplay(
        title: audio.title,
        artist: audio.artist,
        album: audio.album,
        duration: (length * 1000).floor(),
        // 远程音源没有本地文件路径，SMTC 封面读取交给本地路径逻辑，
        // 远程音源传空字符串（Rust 侧读取失败会优雅回退，不显示封面）。
        path: audio.isRemote ? "" : audio.path,
      );

      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService
            .sendPlayerStateMessage(playerState == PlayerState.playing);
        playService.desktopLyricService.sendNowPlayingMessage(audio);
      });
    } catch (err) {
      LOGGER.e("[after source loaded] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 恢复上一次关闭应用时正在播放的乐曲、进度与播放状态。
  ///
  /// 同时恢复当时的播放列表（顺序、当前曲目位置、随机播放状态），
  /// 这样重启后「上一曲 / 下一曲」以及播放列表视图都能正常工作。
  /// 乐曲按 [Audio.path] 在本地音乐库与 Jellyfin 歌曲缓存中查找；找不到时清除记录。
  ///
  /// 注意：启动恢复后保持**暂停**状态（仅恢复曲目与进度），不会自动播放，
  /// 避免打开应用就突然出声。
  void restoreLastPlayed() {
    final path = _pref.lastPlayedPath;
    if (path == null || path.isEmpty) return;

    // 建立 path -> Audio 索引，避免在长列表中反复线性查找
    final pathMap = <String, Audio>{};
    for (final item in AudioLibrary.instance.audioCollection) {
      pathMap.putIfAbsent(item.path, () => item);
    }
    for (final item in JellyfinSource.instance.songs) {
      pathMap.putIfAbsent(item.path, () => item);
    }

    final audio = pathMap[path];
    if (audio == null) {
      LOGGER.w("[restore last played] audio not found: $path");
      _clearLastPlayedRecord();
      return;
    }

    // 恢复保存的播放列表（跳过已不存在的乐曲）
    final restoredPlaylist = <Audio>[];
    final seen = <String>{};
    for (final p in _pref.lastPlayedPlaylistPaths) {
      final item = pathMap[p];
      if (item != null && seen.add(p)) restoredPlaylist.add(item);
    }

    // 旧版本偏好没有保存播放列表，或保存的列表里没有当前乐曲：
    // 回退为当前乐曲所属来源的完整列表，保证列表视图与切歌可用。
    if (!seen.contains(path)) {
      if (restoredPlaylist.isEmpty) {
        restoredPlaylist.addAll(
          audio.isRemote
              ? JellyfinSource.instance.songs
              : AudioLibrary.instance.audioCollection,
        );
      }
      if (!restoredPlaylist.any((a) => a.path == path)) {
        restoredPlaylist.insert(0, audio);
      }
    }

    var index = restoredPlaylist.indexWhere((a) => a.path == path);
    if (index < 0) {
      restoredPlaylist.insert(0, audio);
      index = 0;
    }

    final restoredBackup = <Audio>[];
    final backupSeen = <String>{};
    for (final p in _pref.lastPlayedPlaylistBackupPaths) {
      final item = pathMap[p];
      if (item != null && backupSeen.add(p)) restoredBackup.add(item);
    }
    if (restoredBackup.isEmpty) {
      restoredBackup.addAll(restoredPlaylist);
    }

    _restoreLastPlayedAudio(
      audio,
      _pref.lastPlayedPosition,
      restoredPlaylist,
      index,
      restoredBackup,
      _pref.lastPlayedShuffle,
    );
  }

  void _restoreLastPlayedAudio(
    Audio audio,
    double savedPosition,
    List<Audio> restoredPlaylist,
    int restoredIndex,
    List<Audio> restoredBackup,
    bool restoredShuffle,
  ) {
    _playlistIndex = restoredIndex;
    playlist.value = restoredPlaylist;
    _playlistBackup = restoredBackup;
    shuffle.value = restoredShuffle;
    nowPlaying = audio;
    balanceAnalyzing.value = false;
    _setBalanceGain(null);

    // 先更新 now playing 与歌词，UI 立即响应，不等待音源加载。
    notifyListeners();
    playService.lyricService.updateLyric();
    ThemeProvider.instance.applyThemeFromAudio(audio);

    try {
      if (audio.isRemote) {
        _player.setSourceAsync(audio.playablePath, isUrl: true).then((_) {
          if (nowPlaying != audio) return;
          _afterSourceLoaded(
            audio,
            resumePosition: savedPosition,
            // 启动时只恢复曲目与进度，保持暂停，不自动播放
            resumePlay: false,
          );
          playService.lyricService.findCurrLyricLine();
        }).catchError((err) {
          LOGGER.e("[restore last played async] $err");
        });
      } else {
        _player.setSource(audio.playablePath, isUrl: false);
        _afterSourceLoaded(
          audio,
          resumePosition: savedPosition,
          // 启动时只恢复曲目与进度，保持暂停，不自动播放
          resumePlay: false,
        );
        playService.lyricService.findCurrLyricLine();
      }
    } catch (err) {
      LOGGER.e("[restore last played] $err");
      // 音源无法加载（例如文件已被移动或删除）：清除该乐曲的记录，
      // 但保留播放列表与当前位置，用户仍可从列表中选择其它歌曲播放。
      nowPlaying = null;
      _pref.lastPlayedPath = null;
      _pref.lastPlayedPosition = 0.0;
      balanceAnalyzing.value = false;
      _setBalanceGain(null);
      notifyListeners();
    }
  }

  void _clearLastPlayedRecord() {
    _pref.lastPlayedPath = null;
    _pref.lastPlayedPosition = 0.0;
    _pref.lastPlayedPlaylistPaths = const [];
    _pref.lastPlayedPlaylistBackupPaths = const [];
    _pref.lastPlayedShuffle = false;
    _pref.lastPlayedPlaying = false;
  }

  /// 把当前播放的乐曲、进度、播放列表与播放状态记录到偏好设置中，
  /// 由 [AppPreference.save] 落盘。
  /// 必须在 [_player.free] 之前调用，否则无法再读取播放位置。
  void saveLastPlayed() {
    final np = nowPlaying;
    if (np == null) return;
    try {
      _pref.lastPlayedPath = np.path;
      _pref.lastPlayedPosition = position;
      _pref.lastPlayedPlaylistPaths =
          playlist.value.map((audio) => audio.path).toList();
      _pref.lastPlayedPlaylistBackupPaths =
          _playlistBackup.map((audio) => audio.path).toList();
      _pref.lastPlayedShuffle = shuffle.value;
      _pref.lastPlayedPlaying = playerState == PlayerState.playing;
      // 同步播放模式，保证退出时偏好文件里是最新值
      _pref.playMode = playMode.value;
    } catch (err) {
      LOGGER.e("[save last played] $err");
    }
  }

  /// 播放当前播放列表的第几项，只能用在播放列表界面
  void playIndexOfPlaylist(int audioIndex) {
    _loadAndPlay(audioIndex, playlist.value);
  }

  /// 播放playlist[audioIndex]并设置播放列表为playlist
  void play(int audioIndex, List<Audio> playlist) {
    if (shuffle.value) {
      this.playlist.value = List.from(playlist);
      final willPlay = this.playlist.value.removeAt(audioIndex);
      this.playlist.value.shuffle();
      this.playlist.value.insert(0, willPlay);
      _playlistBackup = List.from(playlist);
      _loadAndPlay(0, this.playlist.value);
    } else {
      _loadAndPlay(audioIndex, playlist);
      this.playlist.value = List.from(playlist);
      _playlistBackup = List.from(playlist);
    }
  }

  void shuffleAndPlay(List<Audio> audios) {
    playlist.value = List.from(audios);
    playlist.value.shuffle();
    _playlistBackup = List.from(audios);

    shuffle.value = true;

    _loadAndPlay(0, playlist.value);
  }

  /// 下一首播放
  void addToNext(Audio audio) {
    if (_playlistIndex != null) {
      playlist.value.insert(_playlistIndex! + 1, audio);
      playlist.value = List.of(playlist.value);
      _playlistBackup = List.from(playlist.value);
    }
  }

  void useShuffle(bool flag) {
    if (nowPlaying == null) return;
    if (flag == shuffle.value) return;

    if (flag) {
      playlist.value.shuffle();
      playlist.value.remove(nowPlaying!);
      playlist.value.insert(0, nowPlaying!);
      _playlistIndex = 0;
      shuffle.value = true;
    } else {
      playlist.value = List.from(_playlistBackup);
      _playlistIndex = playlist.value.indexOf(nowPlaying!);
      shuffle.value = false;
    }
  }

  void _nextAudio_forward() {
    if (_playlistIndex == null) return;

    if (_playlistIndex! < playlist.value.length - 1) {
      _loadAndPlay(_playlistIndex! + 1, playlist.value);
    }
  }

  void _nextAudio_loop() {
    if (_playlistIndex == null) return;

    int newIndex = _playlistIndex! + 1;
    if (newIndex >= playlist.value.length) {
      newIndex = 0;
    }

    _loadAndPlay(newIndex, playlist.value);
  }

  void _nextAudio_singleLoop() {
    if (_playlistIndex == null) return;

    _loadAndPlay(_playlistIndex!, playlist.value);
  }

  DateTime _lastAutoNextAt = DateTime.fromMillisecondsSinceEpoch(0);

  void _autoNextAudio() {
    // 去抖：防止重复的 completed 事件（例如异常残留的轮询定时器）
    // 导致「下一首刚响一下又切到再下一首」。
    final now = DateTime.now();
    if (now.difference(_lastAutoNextAt) < const Duration(milliseconds: 300)) {
      return;
    }
    _lastAutoNextAt = now;

    switch (playMode.value) {
      case PlayMode.forward:
        _nextAudio_forward();
        break;
      case PlayMode.loop:
        _nextAudio_loop();
        break;
      case PlayMode.singleLoop:
        _nextAudio_singleLoop();
        break;
    }
  }

  /// 手动下一曲时默认循环播放列表
  void nextAudio() => _nextAudio_loop();

  /// 手动上一曲时默认循环播放列表
  void lastAudio() {
    if (_playlistIndex == null) return;

    int newIndex = _playlistIndex! - 1;
    if (newIndex < 0) {
      newIndex = playlist.value.length - 1;
    }

    _loadAndPlay(newIndex, playlist.value);
  }

  /// 暂停
  void pause() {
    try {
      _player.pause();
      _smtc.updateState(state: SMTCState.paused);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(false);
      });
    } catch (err) {
      LOGGER.e("[pause] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 恢复播放
  void start() {
    try {
      _player.start();
      _exclusiveMode.value = _player.exclusiveMode;
      _smtc.updateState(state: SMTCState.playing);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(true);
      });
    } catch (err) {
      LOGGER.e("[start]: $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 再次播放。在顺序播放完最后一曲时再次按播放时使用。
  /// 与 [start] 的差别在于它会通知重绘组件
  void playAgain() => _nextAudio_singleLoop();

  void seek(double position) {
    try {
      if (!position.isFinite) return;
      final total = length;
      var target = position;
      if (total.isFinite && total > 0) {
        target = target.clamp(0.0, total).toDouble();
      } else if (target < 0) {
        target = 0.0;
      }
      final ok = _player.seek(target);
      if (ok) {
        playService.lyricService.findCurrLyricLine();
      }
    } catch (err) {
      // 定位失败不能把异常抛给界面（会破坏 Slider 的内部状态）
      LOGGER.e("[seek] $err");
    }
  }

  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    saveLastPlayed();
    _loudness.saveSync();
    _playerStateStreamSub.cancel();
    _smtcEventStreamSub.cancel();
    _player.free();
    _smtc.close();
  }
}
