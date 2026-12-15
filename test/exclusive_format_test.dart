import 'package:coriander_player/src/bass/exclusive_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('独占模式格式候选：44.1kHz 立体声优先原格式再重采样到 48kHz', () {
    final list = buildExclusiveCandidates(44100, 2);
    expect(list.first, const ExclusiveFormat(44100, 2));
    expect(list[1], const ExclusiveFormat(48000, 2));
    expect(list.map((e) => e.freq), containsAll([44100, 48000, 96000, 88200]));
    // 不重复
    expect(list.toSet().length, list.length);
  });

  test('独占模式格式候选：48kHz 源不会重复添加 48kHz 候选', () {
    final list = buildExclusiveCandidates(48000, 2);
    expect(list.where((e) => e.freq == 48000).length, 1);
    expect(list.first, const ExclusiveFormat(48000, 2));
  });

  test('独占模式格式候选：多声道源先尝试下混立体声，再尝试常见采样率', () {
    final list = buildExclusiveCandidates(96000, 6);
    expect(list.take(2).toList(), const [
      ExclusiveFormat(96000, 6),
      ExclusiveFormat(96000, 2),
    ]);
    expect(list[2], const ExclusiveFormat(48000, 2));
  });

  test('独占模式格式候选：源信息缺失时仍提供常见采样率', () {
    final list = buildExclusiveCandidates(0, 0);
    expect(list.first, const ExclusiveFormat(48000, 2));
    expect(list, isNotEmpty);
  });
}
