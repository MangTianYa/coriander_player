import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlaybackPreference 序列化保留自动写入响度标签开关，旧配置默认开启', () {
    final pref = PlaybackPreference(
      PlayMode.forward,
      1.0,
      autoTagReplayGain: false,
    );
    final restored = PlaybackPreference.fromMap(pref.toMap());
    expect(restored.autoTagReplayGain, isFalse);

    final old = PlaybackPreference.fromMap({
      'playMode': 'forward',
      'volumeDsp': 1,
    });
    expect(old.autoTagReplayGain, isTrue);
  });

  test('仅本地、受支持格式且缺少响度标签的文件需要自动打标签', () {
    bool exists(String path) => true;

    // 本地 FLAC 无标签 → 需要
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\a.flac',
        fileExists: exists,
      ),
      isTrue,
    );
    // 扩展名大小写不敏感
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\a.M4A',
        fileExists: exists,
      ),
      isTrue,
    );
    // Jellyfin 远程音源不处理
    expect(
      AutoTagService.isCandidatePath(
        path: 'jellyfin://abc',
        isRemote: true,
        fileExists: exists,
      ),
      isFalse,
    );
    // 已有曲目或专辑增益 → 跳过
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\a.flac',
        trackGain: -6.0,
        fileExists: exists,
      ),
      isFalse,
    );
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\a.flac',
        albumGain: -5.0,
        fileExists: exists,
      ),
      isFalse,
    );
    // 不支持写入标签的格式 → 跳过
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\a.mpc',
        fileExists: exists,
      ),
      isFalse,
    );
    // 文件不存在 → 跳过
    expect(
      AutoTagService.isCandidatePath(
        path: r'C:\Music\missing.flac',
        fileExists: (_) => false,
      ),
      isFalse,
    );
  });

  test('按目录分组并按数量/命令行长度切分批次', () {
    final batches = AutoTagService.planBatches(
      [
        r'C:\Music\b\2.flac',
        r'C:\Music\a\1.flac',
        r'C:\Music\a\2.flac',
        r'C:\Music\a\3.flac',
      ],
      maxFilesPerBatch: 2,
    );
    expect(batches, [
      [r'C:\Music\a\1.flac', r'C:\Music\a\2.flac'],
      [r'C:\Music\a\3.flac'],
      [r'C:\Music\b\2.flac'],
    ]);

    final byLength = AutoTagService.planBatches(
      [r'C:\Music\a\1.flac', r'C:\Music\a\2.flac'],
      maxCommandChars: 30,
    );
    expect(byLength, [
      [r'C:\Music\a\1.flac'],
      [r'C:\Music\a\2.flac'],
    ]);
  });

  test('Linux rsgain 路径解析：优先内置目录，其次系统 PATH，缺失时返回 null', () {
    final bundled = AutoTagService.resolveRsgainPathForPlatform(
      isWindows: false,
      isLinux: true,
      executablePath: '/opt/coriander/coriander_player',
      currentDir: '/tmp',
      pathEnv: '/usr/local/bin:/usr/bin',
      fileExists: (p) => p == '/opt/coriander/rsgain/rsgain',
    );
    expect(bundled, '/opt/coriander/rsgain/rsgain');

    final fromPath = AutoTagService.resolveRsgainPathForPlatform(
      isWindows: false,
      isLinux: true,
      executablePath: '/opt/coriander/coriander_player',
      currentDir: '/tmp',
      pathEnv: '/usr/local/bin:/usr/bin',
      fileExists: (p) => p == '/usr/bin/rsgain',
    );
    expect(fromPath, '/usr/bin/rsgain');

    final missing = AutoTagService.resolveRsgainPathForPlatform(
      isWindows: false,
      isLinux: true,
      executablePath: '/opt/coriander/coriander_player',
      currentDir: '/tmp',
      pathEnv: '/usr/local/bin:/usr/bin',
      fileExists: (_) => false,
    );
    expect(missing, isNull);
  });
}
