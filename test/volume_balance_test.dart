import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('PlaybackPreference 序列化保留音量平衡开关，旧配置默认关闭', () {
    final pref = PlaybackPreference(PlayMode.forward, 0.6, volumeBalance: true);
    final restored = PlaybackPreference.fromMap(pref.toMap());
    expect(restored.volumeBalance, isTrue);
    expect(restored.volumeDsp, 0.6);

    final old = PlaybackPreference.fromMap({
      'playMode': 'forward',
      'volumeDsp': 1,
    });
    expect(old.volumeBalance, isFalse);
  });

  test('响度增益：目标 -14 LUFS 并受峰值上限 -1 dBFS 约束', () {
    // 刚好在目标响度，不调整
    expect(
      LoudnessService.computeGainDb(lufs: -14.0, peak: 0.5),
      closeTo(0.0, 1e-6),
    );

    // 偏响的曲目衰减
    expect(
      LoudnessService.computeGainDb(lufs: -8.0, peak: 1.0),
      closeTo(-6.0, 1e-6),
    );

    // 偏轻但峰值较高的曲目：提升量被峰值上限限制（peak=0.5 → 最大 +5.02 dB）
    expect(
      LoudnessService.computeGainDb(lufs: -26.0, peak: 0.5),
      closeTo(5.0206, 1e-3),
    );

    // 很轻且峰值低的曲目：受最大提升 +12 dB 限制
    expect(
      LoudnessService.computeGainDb(lufs: -30.0, peak: 0.1),
      closeTo(12.0, 1e-6),
    );

    // 峰值达到 0 dBFS 时最多只能衰减到 -1 dB（不会提升）
    expect(
      LoudnessService.computeGainDb(lufs: -60.0, peak: 1.0),
      closeTo(-1.0, 1e-6),
    );

    // 最大衰减 -24 dB
    expect(
      LoudnessService.computeGainDb(lufs: 5.0, peak: 1.0),
      closeTo(-19.0, 1e-6),
    );
    expect(
      LoudnessService.computeGainDb(lufs: 30.0, peak: 1.0),
      closeTo(-24.0, 1e-6),
    );

    expect(LoudnessService.computeGainDb(lufs: null, peak: 0.5), isNull);
  });

  test('ReplayGain 标签增益换算到目标响度并做峰值限制', () {
    // 标签参考 -18 LUFS，目标 -14 LUFS → +4 dB
    expect(
      LoudnessService.computeTagGainDb(tagGainDb: -6.5, peak: null),
      closeTo(-2.5, 1e-6),
    );
    // 峰值 0.5 时最多 +5.02 dB
    expect(
      LoudnessService.computeTagGainDb(tagGainDb: 6.0, peak: 0.5),
      closeTo(5.0206, 1e-3),
    );
    expect(
      LoudnessService.computeTagGainDb(tagGainDb: null, peak: 0.5),
      isNull,
    );
  });

  test('线性增益换算', () {
    expect(LoudnessService.linearFromDb(0), closeTo(1.0, 1e-9));
    expect(LoudnessService.linearFromDb(-6.0206), closeTo(0.5, 1e-3));
    expect(LoudnessService.linearFromDb(6.0206), closeTo(2.0, 1e-3));
  });
}
