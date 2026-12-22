import 'dart:convert';

import 'package:coriander_player/lyric/lyric.dart';

class Krc extends Lyric {
  Krc(super.lines);

  static Krc fromKrcText(String krc) {
    final List<KrcLine> lines = [];
    String? languageFrame;

    final splited = krc.split(RegExp(r'\r\n|\r|\n'));
    for (final item in splited) {
      if (languageFrame == null) {
        final left = item.indexOf("[");
        final right = item.indexOf("]");
        if (left != -1 && right > left) {
          final tag = item.substring(left + 1, right);
          final colon = tag.indexOf(":");
          if (colon > 0) {
            final tagName = tag.substring(0, colon);
            if (tagName.contains("language")) {
              languageFrame = tag.substring(colon + 1).trim();
            }
          }
        }
      }

      final krcLine = KrcLine.fromLine(item);

      if (krcLine == null) continue;

      lines.add(krcLine);
    }

    if (languageFrame != null && languageFrame.isNotEmpty) {
      try {
        final decoded = json.decode(utf8.decode(base64.decode(languageFrame)));
        if (decoded is Map && decoded["content"] is List) {
          final List<String?> trans = [];
          for (final item in decoded["content"] as List) {
            if (item is Map &&
                item["type"] == 1 &&
                item["lyricContent"] is List) {
              for (final transLine in item["lyricContent"] as List) {
                if (transLine is List && transLine.isNotEmpty) {
                  trans.add(transLine.first?.toString());
                } else {
                  trans.add(null);
                }
              }
            }
          }
          int linesIt = 0, transIt = 0;
          while ((linesIt < lines.length) && (transIt < trans.length)) {
            final t = trans[transIt];
            if (t != null && t.isNotEmpty) {
              lines[linesIt].translation = t;
            }
            linesIt += 1;
            transIt += 1;
          }
        }
      } catch (_) {
        // 翻译帧格式异常时保留原文歌词
      }
    }

    // 添加空白
    final List<KrcLine> fommatedLines = [];
    final firstLine = lines.firstOrNull;
    if (firstLine != null && firstLine.start > const Duration(seconds: 5)) {
      fommatedLines.add(KrcLine(Duration.zero, firstLine.start, []));
    }
    for (int i = 0; i < lines.length - 1; ++i) {
      fommatedLines.add(lines[i]);
      final transitionStart = lines[i].start + lines[i].length;
      final transitionLength = lines[i + 1].start - transitionStart;
      if (transitionLength > const Duration(seconds: 5)) {
        fommatedLines.add(KrcLine(transitionStart, transitionLength, []));
      }
    }
    final lastLine = lines.lastOrNull;
    if (lastLine != null) {
      fommatedLines.add(lastLine);
    }

    return Krc(fommatedLines);
  }

  @override
  String toString() {
    return (lines as List<SyncLyricLine>).toString();
  }
}

class KrcLine extends SyncLyricLine {
  KrcLine(super.start, super.length, super.words, [super.translation]);

  static KrcLine? fromLine(String line, [String? translation]) {
    final left = line.indexOf("[");
    final right = line.indexOf("]");
    if (left == -1 || right <= left) return null;
    final splitedTime = line.substring(left + 1, right).split(",");

    if (splitedTime.length != 2) return null;
    final startMs = int.tryParse(splitedTime[0].trim());
    final lengthMs = int.tryParse(splitedTime[1].trim());
    if (startMs == null || lengthMs == null) return null;

    final Duration start = Duration(milliseconds: startMs);
    final Duration length = Duration(milliseconds: lengthMs);

    final body = line.substring(right + 1);
    final splitedContent = body.split("<");
    final List<KrcWord> words = [];
    for (final item in splitedContent) {
      final qrcWord = KrcWord.fromWord(item, start);

      if (qrcWord == null) continue;

      words.add(qrcWord);
    }

    return KrcLine(start, length, words, translation);
  }
}

class KrcWord extends SyncLyricWord {
  KrcWord(super.start, super.length, super.content);

  static KrcWord? fromWord(String word, Duration lineStart) {
    final splitedWord = word.split(">");
    if (splitedWord.length != 2) return null;

    final splitedTime = splitedWord[0].split(",");

    if (splitedTime.length < 2) return null;

    final Duration start = Duration(
          milliseconds: int.tryParse(splitedTime[0]) ?? 0,
        ) +
        lineStart;
    final Duration length = Duration(
      milliseconds: int.tryParse(splitedTime[1]) ?? 0,
    );

    return KrcWord(start, length, splitedWord[1]);
  }
}
