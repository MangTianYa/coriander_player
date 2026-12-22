import 'package:coriander_player/lyric/lyric.dart';

class Qrc extends Lyric {
  Qrc(super.lines);

  static Qrc fromQrcText(String qrc, [String? transRawStr]) {
    final List<QrcLine> lines = [];
    final splited = qrc.split(RegExp(r'\r\n|\r|\n'));
    for (final item in splited) {
      final qrcLine = QrcLine.fromLine(item);

      if (qrcLine == null) continue;

      lines.add(qrcLine);
    }

    if (transRawStr != null && lines.isNotEmpty) {
      final tsRegex = RegExp(r'^\[(\d+):(\d+(?:\.\d+)?)\](.*)$');
      int fallbackIt = 0;
      final splitedTrans = transRawStr.split(RegExp(r'\r\n|\r|\n'));
      for (final rawTrans in splitedTrans) {
        final match = tsRegex.firstMatch(rawTrans.trim());
        if (match == null) continue;
        final minute = int.tryParse(match.group(1)!);
        final second = double.tryParse(match.group(2)!);
        if (minute == null || second == null) continue;
        final t = match
            .group(3)!
            .replaceAll(RegExp(r"\[\d+:\d+\.\d+\]"), "")
            .trim();
        if (t.isEmpty || t == "//") continue;

        final transMs = ((minute * 60 + second) * 1000).round();
        // 优先按时间戳对齐到最接近的原歌词行（容差 500ms），避免间奏/空行导致整段错位
        int bestIdx = -1;
        int bestDiff = 501;
        for (int i = 0; i < lines.length; i++) {
          if (lines[i].translation != null) continue;
          final diff = (lines[i].start.inMilliseconds - transMs).abs();
          if (diff < bestDiff) {
            bestDiff = diff;
            bestIdx = i;
          }
        }
        if (bestIdx >= 0) {
          lines[bestIdx].translation = t;
          fallbackIt = bestIdx + 1;
        } else if (fallbackIt < lines.length) {
          lines[fallbackIt].translation = t;
          fallbackIt += 1;
        }
      }
    }

    // 添加空白
    final List<QrcLine> fommatedLines = [];
    final firstLine = lines.firstOrNull;
    if (firstLine != null && firstLine.start > const Duration(seconds: 5)) {
      fommatedLines.add(QrcLine(Duration.zero, firstLine.start, []));
    }
    for (int i = 0; i < lines.length - 1; ++i) {
      fommatedLines.add(lines[i]);
      final transitionStart = lines[i].start + lines[i].length;
      final transitionLength = lines[i + 1].start - transitionStart;
      if (transitionLength > const Duration(seconds: 5)) {
        fommatedLines.add(QrcLine(transitionStart, transitionLength, []));
      }
    }
    final lastLine = lines.lastOrNull;
    if (lastLine != null) {
      fommatedLines.add(lastLine);
    }

    return Qrc(fommatedLines);
  }

  @override
  String toString() {
    return (lines as List<SyncLyricLine>).toString();
  }
}

class QrcLine extends SyncLyricLine {
  QrcLine(super.start, super.length, super.words, [super.translation]);

  static final _wordPattern = RegExp(r'(.*?)\((\d+),(\d+)\)');

  static QrcLine? fromLine(String line, [String? translation]) {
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
    final List<QrcWord> words = [];
    for (final m in _wordPattern.allMatches(body)) {
      final text = m.group(1) ?? "";
      final wStart = int.tryParse(m.group(2)!) ?? 0;
      final wLen = int.tryParse(m.group(3)!) ?? 0;
      words.add(QrcWord(
        Duration(milliseconds: wStart),
        Duration(milliseconds: wLen),
        text,
      ));
    }

    return QrcLine(start, length, words, translation);
  }
}

class QrcWord extends SyncLyricWord {
  QrcWord(super.start, super.length, super.content);

  static QrcWord? fromWord(String word) {
    final splitedWord = word.split("(");
    if (splitedWord.length != 2) return null;

    final splitedTime = splitedWord[1].split(",");

    if (splitedTime.length != 2) return null;

    final Duration start = Duration(
      milliseconds: int.tryParse(splitedTime[0]) ?? 0,
    );
    final Duration length = Duration(
      milliseconds: int.tryParse(splitedTime[1]) ?? 0,
    );

    return QrcWord(start, length, splitedWord[0]);
  }
}
