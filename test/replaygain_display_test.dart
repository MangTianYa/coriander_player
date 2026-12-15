import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('响度标签显示格式：增益带符号与 dB，峰值保留 4 位小数', () {
    expect(LoudnessService.formatGainDb(-9.91), "-9.91 dB");
    expect(LoudnessService.formatGainDb(1.2), "+1.20 dB");
    expect(LoudnessService.formatGainDb(0.0), "0.00 dB");
    expect(LoudnessService.formatGainDb(null), "无");

    expect(LoudnessService.formatPeak(0.999908), "0.9999");
    expect(LoudnessService.formatPeak(1.0), "1.0000");
    expect(LoudnessService.formatPeak(null), "无");
  });
}
