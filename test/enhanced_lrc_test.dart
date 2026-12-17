import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('增强 LRC：逐字主行解析为 SyncLyricLine 并挂接翻译行', () {
    const text = '''
[ti:测试]
[00:01.00]目[00:01.20]に[00:01.40]か[00:01.60]か[00:01.80]る[00:02.00]
[00:02.20]遮住眼睛的头发[00:02.20]
[00:02.30]次[00:02.50]の[00:02.70]行[00:03.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local);
    expect(lrc, isNotNull);
    final lines = lrc!.lines;
    // 主行 2 行，无单独翻译行（已挂到主行上）
    expect(lines.whereType<SyncLyricLine>().length, 2);
    expect(lines.whereType<LrcLine>().length, 0);

    final first = lines[0] as SyncLyricLine;
    expect(first.content, "目にかかる");
    expect(first.translation, "遮住眼睛的头发");
    expect(first.words.length, 5);
    expect(first.words.first.start, const Duration(milliseconds: 1000));
    expect(first.words.first.length, const Duration(milliseconds: 200));
    expect(first.length, const Duration(milliseconds: 1000));

    final second = lines[1] as SyncLyricLine;
    expect(second.content, "次の行");
    expect(second.translation, isNull);
  });

  test('增强 LRC：无翻译歌曲全部解析为逐字行', () {
    const text = '''
[00:01.00]い[00:01.50]つ[00:02.00]か[00:02.50]
[00:03.00]手[00:03.50]放[00:04.00]し[00:04.50]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    expect(lrc.lines.length, 2);
    expect(lrc.lines.every((e) => e is SyncLyricLine), isTrue);
    expect(lrc.lines.every((e) => e is LrcLine), isFalse);
    expect((lrc.lines[0] as SyncLyricLine).translation, isNull);
  });

  test('增强 LRC：零长度词并入前一个词，不产生零长度词', () {
    const text = '''
[00:01.00]词[00:02.00]：[00:02.00]Uru[00:03.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    final line = lrc.lines.single as SyncLyricLine;
    expect(line.content, "词：Uru");
    expect(line.words.every((w) => w.length > Duration.zero), isTrue);
    expect(line.words.first.content, "词：");
  });

  test('增强 LRC：超过 5 秒的间隔插入间奏行', () {
    const text = '''
[00:01.00]あ[00:01.50]い[00:02.00]
[00:10.00]う[00:10.50]え[00:11.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    // 首行前无间奏（1s），中间 8s 间隔应插入一行空词间奏
    expect(lrc.lines.length, 3);
    final interlude = lrc.lines[1] as SyncLyricLine;
    expect(interlude.words, isEmpty);
    expect(interlude.start, const Duration(seconds: 2));
    expect(interlude.length, const Duration(seconds: 8));
  });

  test('普通 LRC 仍按原有行为解析为 LrcLine', () {
    const text = '''
[00:01.00]第一行
[00:05.00]第二行
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local, separator: "┃")!;
    expect(lrc.hasEnhanced, isFalse);
    expect(lrc.lines.length, 2);
    expect(lrc.lines.every((e) => e is LrcLine), isTrue);
    expect((lrc.lines[0] as LrcLine).length, const Duration(seconds: 4));
  });

  test('普通 LRC 相同时间戳仍按分隔符合并', () {
    const text = '''
[00:01.00]原文
[00:01.00]译文
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.web, separator: "┃")!;
    expect(lrc.lines.length, 1);
    final line = lrc.lines.single as LrcLine;
    expect(line.content, "原文┃译文");
  });

  test('增强 LRC：CRLF 换行与 BOM 不会污染词内容', () {
    const text =
        '\uFEFF[00:01.00]目[00:01.20]に[00:02.00]\r\n[00:02.20]遮住眼睛[00:02.20]\r\n[00:03.00]次[00:03.50]\r\n';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    expect(lrc.hasEnhanced, isTrue);
    expect(lrc.lines.length, 2);
    final first = lrc.lines[0] as SyncLyricLine;
    expect(first.content, "目に");
    expect(first.translation, "遮住眼睛");
    expect(first.words.every((w) => !w.content.contains('\r')), isTrue);
    final second = lrc.lines[1] as SyncLyricLine;
    expect(second.content, "次");
    expect(second.translation, isNull);
  });

  test('增强 LRC：offset 偏移同时作用于行与词', () {
    const text = '''
[offset:500]
[00:01.00]あ[00:02.00]い[00:03.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    final line = lrc.lines.single as SyncLyricLine;
    expect(line.start, const Duration(milliseconds: 500));
    expect(line.length, const Duration(milliseconds: 2000));
    expect(line.words[0].start, const Duration(milliseconds: 500));
    expect(line.words[0].length, const Duration(seconds: 1));
    expect(line.words[1].start, const Duration(milliseconds: 1500));
  });

  test('增强 LRC：无法配对的译文行退化为普通行，不丢歌词', () {
    const text = '''
[00:01.00]孤立译文[00:01.00]
[00:02.00]あ[00:02.50]い[00:03.00]
[00:03.00]第一条译文[00:03.00]
[00:03.00]第二条译文[00:03.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    expect(lrc.lines.length, 3);
    final orphan = lrc.lines[0] as LrcLine;
    expect(orphan.content, "孤立译文");
    expect(orphan.start, const Duration(seconds: 1));
    final main = lrc.lines[1] as SyncLyricLine;
    expect(main.content, "あい");
    expect(main.translation, "第一条译文");
    final second = lrc.lines[2] as LrcLine;
    expect(second.content, "第二条译文");
    expect(second.start, const Duration(seconds: 3));
  });

  test('增强 LRC：同时间戳的普通译文行并入逐字主行翻译', () {
    const text = '''
[00:01.00]あ[00:01.50]い[00:02.00]
[00:01.00]译文行
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local, separator: "┃")!;
    expect(lrc.lines.length, 1);
    final main = lrc.lines.single as SyncLyricLine;
    expect(main.content, "あい");
    expect(main.translation, "译文行");
  });

  test('增强 LRC：所有词时长为 0 时退化为普通行而非丢弃', () {
    const text = '''
[offset:5000]
[00:01.00]あ[00:02.00]い[00:03.00]
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local)!;
    expect(lrc.hasEnhanced, isFalse);
    final line = lrc.lines.single as LrcLine;
    expect(line.content, "あい");
    expect(line.start, Duration.zero);
  });

  test('增强 LRC：混入的普通行相同时间戳按 separator 合并', () {
    const text = '''
[00:01.00]あ[00:01.50]い[00:02.00]
[00:03.00]原文
[00:03.00]译文
''';
    final lrc = Lrc.fromLrcText(text, LrcSource.local, separator: "┃")!;
    expect(lrc.lines.length, 2);
    final main = lrc.lines[0] as SyncLyricLine;
    expect(main.translation, isNull);
    final merged = lrc.lines[1] as LrcLine;
    expect(merged.content, "原文┃译文");
  });
}
