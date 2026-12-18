/// WASAPI 独占模式下的输出格式协商工具（纯逻辑，便于单元测试）。
class ExclusiveFormat {
  const ExclusiveFormat(this.freq, this.chans);

  /// 采样率（Hz）。
  final int freq;

  /// 声道数。
  final int chans;

  @override
  bool operator ==(Object other) =>
      other is ExclusiveFormat && other.freq == freq && other.chans == chans;

  @override
  int get hashCode => Object.hash(freq, chans);

  @override
  String toString() => "${freq}Hz/${chans}ch";
}

/// 独占模式下常见的设备支持采样率（按优先尝试顺序）。
const List<int> kCommonExclusiveRates = [
  48000,
  44100,
  96000,
  88200,
  192000,
  176400,
  32000,
];

/// 构造独占模式依次尝试的输出格式：
///
/// 1. 源采样率 + 源声道数：设备支持时无需重采样，保持原始数据；
/// 2. 源采样率 + 立体声：多声道源下混，避免设备不支持多声道独占；
/// 3. 常见采样率 + 立体声：设备不支持源采样率时由 BASSMIX 重采样输出
///    （例如只支持 48kHz 独占的设备播放 44.1kHz 音乐）。
///
/// 例如 44.1kHz 立体声源会得到：44100/2、48000/2、96000/2、88200/2、192000/2、
/// 176400/2、32000/2。
List<ExclusiveFormat> buildExclusiveCandidates(
    int sourceFreq, int sourceChans) {
  final result = <ExclusiveFormat>[];
  void add(int freq, int chans) {
    if (freq <= 0 || chans <= 0) return;
    final format = ExclusiveFormat(freq, chans);
    if (!result.contains(format)) result.add(format);
  }

  final chans = sourceChans <= 0 ? 2 : sourceChans;
  if (sourceFreq > 0) {
    add(sourceFreq, chans);
    if (chans != 2) add(sourceFreq, 2);
  }
  for (final rate in kCommonExclusiveRates) {
    add(rate, 2);
  }
  return result;
}
