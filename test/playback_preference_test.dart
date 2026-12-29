import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlaybackPreference 序列化/反序列化保留上次播放记录与播放列表', () {
    final pref = PlaybackPreference(
      PlayMode.loop,
      0.8,
      lastPlayedPath: r'C:\music\sample.flac',
      lastPlayedPosition: 123.4,
      lastPlayedPlaylistPaths: [r'C:\music\a.flac', r'C:\music\sample.flac'],
      lastPlayedPlaylistBackupPaths: [
        r'C:\music\sample.flac',
        r'C:\music\a.flac'
      ],
      lastPlayedShuffle: true,
    );
    final restored = PlaybackPreference.fromMap(pref.toMap());
    expect(restored.playMode, PlayMode.loop);
    expect(restored.volumeDsp, 0.8);
    expect(restored.lastPlayedPath, r'C:\music\sample.flac');
    expect(restored.lastPlayedPosition, 123.4);
    expect(restored.lastPlayedPlaylistPaths, [
      r'C:\music\a.flac',
      r'C:\music\sample.flac',
    ]);
    expect(restored.lastPlayedPlaylistBackupPaths, [
      r'C:\music\sample.flac',
      r'C:\music\a.flac',
    ]);
    expect(restored.lastPlayedShuffle, isTrue);
  });

  test('兼容旧版配置（无上次播放字段）', () {
    final restored = PlaybackPreference.fromMap({
      'playMode': 'forward',
      'volumeDsp': 1,
    });
    expect(restored.playMode, PlayMode.forward);
    expect(restored.volumeDsp, 1.0);
    expect(restored.lastPlayedPath, isNull);
    expect(restored.lastPlayedPosition, 0.0);
    expect(restored.lastPlayedPlaylistPaths, isEmpty);
    expect(restored.lastPlayedPlaylistBackupPaths, isEmpty);
    expect(restored.lastPlayedShuffle, isFalse);
    expect(restored.androidUsbExclusive, isFalse);
  });

  test('androidUsbExclusive 序列化往返', () {
    final pref = PlaybackPreference(PlayMode.forward, 1.0,
        androidUsbExclusive: true);
    final map = pref.toMap();
    expect(map['androidUsbExclusive'], isTrue);
    final restored = PlaybackPreference.fromMap(map);
    expect(restored.androidUsbExclusive, isTrue);
  });

  test('旧键 androidExclusive 不再读取', () {
    final restored = PlaybackPreference.fromMap({
      'playMode': 'forward',
      'volumeDsp': 1,
      'androidExclusive': true,
    });
    expect(restored.androidUsbExclusive, isFalse);
  });

  test('AndroidAudioOutput.direct 序列化往返', () {
    final pref = PlaybackPreference(PlayMode.forward, 1.0,
        androidOutput: AndroidAudioOutput.direct);
    final map = pref.toMap();
    expect(map['androidOutput'], 'direct');
    expect(PlaybackPreference.fromMap(map).androidOutput,
        AndroidAudioOutput.direct);
    expect(AndroidAudioOutput.direct.label, 'Direct');
  });

  test('linuxAlsaDevice 序列化往返与旧版默认空串', () {
    final pref = PlaybackPreference(PlayMode.forward, 1.0,
        linuxAlsaDevice: 'hw:2,0');
    final map = pref.toMap();
    expect(map['linuxAlsaDevice'], 'hw:2,0');
    expect(PlaybackPreference.fromMap(map).linuxAlsaDevice, 'hw:2,0');

    final legacy = PlaybackPreference.fromMap({
      'playMode': 'forward',
      'volumeDsp': 1,
    });
    expect(legacy.linuxAlsaDevice, '');
  });

  test('Linux XDG 数据目录解析稳定一致，不随启动环境漂移', () {
    expect(
      resolveLinuxAppDataPath(
        xdgDataHome: '/custom/data',
        home: '/home/user',
      ),
      '/custom/data/coriander_player',
    );
    expect(
      resolveLinuxAppDataPath(
        xdgDataHome: '   ',
        home: '/home/user',
      ),
      '/home/user/.local/share/coriander_player',
    );
    expect(
      resolveLinuxAppDataPath(xdgDataHome: null, home: null),
      isNull,
    );
  });

  test('parseAlsaCardIndex 正确解析 ALSA 硬件声卡编号', () {
    expect(parseAlsaCardIndex('hw:0,0'), 0);
    expect(parseAlsaCardIndex('hw:1,0'), 1);
    expect(parseAlsaCardIndex('plughw:2,3'), 2);
    expect(parseAlsaCardIndex('HW:3'), 3);
    expect(parseAlsaCardIndex('default'), isNull);
    expect(parseAlsaCardIndex('pipewire'), isNull);
    expect(parseAlsaCardIndex(''), isNull);
  });
}
