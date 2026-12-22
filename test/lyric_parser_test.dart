import 'dart:convert';

import 'package:coriander_player/lyric/krc.dart';
import 'package:coriander_player/lyric/lrc.dart';
import 'package:coriander_player/lyric/qrc.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Krc 解析容错', () {
    test('译文行数与原文不等、含空译文数组与无效行时不抛异常', () {
      final langJson = json.encode({
        "content": [
          {
            "type": 1,
            "lyricContent": [
              ["第一句译文"],
              [],
              ["多余译文"],
            ],
          }
        ]
      });
      final b64 = base64.encode(utf8.encode(langJson));
      final krcText = [
        "[language:$b64]",
        "malformed line without brackets",
        "[1000,2000]<0,500,0>你<500,500,0>好",
        "[4000,1000]<0,1000,0>世界",
      ].join("\n");

      final parsed = Krc.fromKrcText(krcText);
      expect(parsed.lines.length, 2);
      final first = parsed.lines[0] as KrcLine;
      final second = parsed.lines[1] as KrcLine;
      expect(first.content, "你好");
      expect(first.translation, "第一句译文");
      expect(second.content, "世界");
      expect(second.translation, isNull);
    });
  });

  group('Qrc 解析容错', () {
    test('保留含英文括号的词，并按时间戳安全对齐译文与跳过空行', () {
      const qrcText = "[1000,2000]Hello (world)(1000,2000)\n"
          "[8000,1500]Next(8000,1500)";
      const transText = "\n[00:01.00]你好（世界）\n[00:08.00]下一句\n";

      final parsed = Qrc.fromQrcText(qrcText, transText);
      // 含 >5s 间奏行（3000ms..8000ms = 5000ms 不插入；若 >5s 会插入）
      expect(parsed.lines.length, 2);
      final first = parsed.lines[0] as QrcLine;
      final second = parsed.lines[1] as QrcLine;
      expect(first.content, "Hello (world)");
      expect(first.translation, "你好（世界）");
      expect(second.content, "Next");
      expect(second.translation, "下一句");
    });
  });

  group('Lrc 双语分块排序后计算时长', () {
    test('先全文原文后全文译文不产生负时长', () {
      final lrcText = [
        "[00:01.00]Line 1",
        "[00:05.00]Line 2",
        "[00:01.00]译文 1",
        "[00:05.00]译文 2",
      ].join("\n");

      final parsed = Lrc.fromLrcText(lrcText, LrcSource.web, separator: "┃");
      expect(parsed, isNotNull);
      expect(parsed!.lines.length, 2);
      final first = parsed.lines[0] as LrcLine;
      final second = parsed.lines[1] as LrcLine;
      expect(first.content, "Line 1┃译文 1");
      expect(first.length, const Duration(seconds: 4));
      expect(second.content, "Line 2┃译文 2");
      expect(second.length, Duration.zero);
    });
  });
}
