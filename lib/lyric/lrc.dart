import 'dart:math';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/lyric/lyric.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';

class LrcLine extends UnsyncLyricLine {
  bool isBlank;
  Duration length;

  LrcLine(super.start, super.content,
      {required this.isBlank, this.length = Duration.zero});

  static LrcLine defaultLine = LrcLine(
    Duration.zero,
    "无歌词",
    isBlank: false,
    length: Duration.zero,
  );

  @override
  String toString() {
    return {"time": start.toString(), "content": content}.toString();
  }

  /// line: [mm:ss.msmsms]content
  static LrcLine? fromLine(String line, [int? offset]) {
    if (line.trim().isEmpty) {
      return null;
    }

    final left = line.indexOf("[");
    final right = line.indexOf("]");

    if (left == -1 || right == -1) {
      return null;
    }

    var lrcTimeString = line.substring(left + 1, right);

    // replace [mm:ss.msms...] with ""
    var content = line
        .substring(right + 1)
        .trim()
        .replaceAll(RegExp(r"\[\d{2}:\d{2}\.\d{2,}\]"), "");

    var timeList = lrcTimeString.split(":");
    int? minute;
    double? second;
    if (timeList.length >= 2) {
      minute = int.tryParse(timeList[0]);
      second = double.tryParse(timeList[1]);
    }

    if (minute == null || second == null) {
      return null;
    }

    var inMilliseconds = ((minute * 60 + second) * 1000).toInt();

    return LrcLine(
      Duration(
        milliseconds: max(inMilliseconds - (offset ?? 0), 0),
      ),
      content,
      isBlank: content.isEmpty,
    );
  }
}

/// 增强 LRC（逐字时间戳）主行，例如 LDDC 生成的内嵌歌词：
/// `[00:14.52]目[00:14.73]に...[00:17.08]`
///
/// 解析后与云端 QRC/KRC 一样是 [SyncLyricLine]，因此会走与云端
/// 完全相同的渲染路径（逐字高亮 + 行内翻译）。
class EnhancedLrcLine extends SyncLyricLine {
  EnhancedLrcLine(super.start, super.length, super.words, [super.translation]);
}

class EnhancedLrcWord extends SyncLyricWord {
  EnhancedLrcWord(super.start, super.length, super.content);
}

final _timestampPattern = RegExp(r'\[(\d+):(\d+)\.(\d+)\]');

/// 一行中所有时间戳（毫秒）以及每个时间戳之后到下一个时间戳之间的文本。
class _TimestampedLine {
  final List<int> timestampsMs;
  final List<String> chunks;

  _TimestampedLine(this.timestampsMs, this.chunks);

  /// 是否是逐字格式：存在某个时间戳之后、下一个时间戳之前有非空内容。
  /// 普通的 `[00:12.34][00:15.00]文本` 重复时间标签不会被误判。
  bool get isInterleaved {
    for (var i = 0; i < chunks.length - 1; i++) {
      if (chunks[i].trim().isNotEmpty) return true;
    }
    return false;
  }
}

_TimestampedLine? _parseTimestampedLine(String line) {
  line = line.replaceAll('\r', '');
  final matches = _timestampPattern.allMatches(line).toList();
  if (matches.length < 2) return null;

  final timestampsMs = <int>[];
  final chunks = <String>[];
  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final minute = int.parse(m.group(1)!);
    final second = int.parse(m.group(2)!);
    final fraction = m.group(3)!;
    final millisecond = int.parse(fraction.padRight(3, '0').substring(0, 3));
    timestampsMs.add(minute * 60000 + second * 1000 + millisecond);

    final end = i + 1 < matches.length ? matches[i + 1].start : line.length;
    chunks.add(line.substring(m.end, end));
  }
  return _TimestampedLine(timestampsMs, chunks);
}

enum LrcSource {
  /// mp3: USLT frame
  /// flac: LYRICS comment
  local("本地"),
  web("网络");

  final String name;

  const LrcSource(this.name);
}

class Lrc extends Lyric {
  LrcSource source;

  Lrc(super.lines, this.source);

  /// 是否包含逐字增强行（本地增强 LRC 解析结果）
  bool get hasEnhanced => lines.any((e) => e is EnhancedLrcLine);

  @override
  String toString() {
    return {"type": source, "lyric": lines}.toString();
  }

  /// 歌词一般是有序的
  /// 按照时间升序排序，保留原文和译文的顺序，需要使用稳定的排序算法
  /// 这里使用插入排序
  void _sort() {
    for (int i = 1; i < lines.length; i++) {
      var temp = lines[i];
      int j;
      for (j = i; j > 0 && lines[j - 1].start > temp.start; j--) {
        lines[j] = lines[j - 1];
      }
      lines[j] = temp;
    }
  }

  /// line_1 and line_2时间戳相同，合并成line_1[separator]line_2
  Lrc _combineLrcLine(String separator) {
    List<LrcLine> combinedLines = [];
    var buf = StringBuffer();
    for (var i = 1; i < lines.length; i++) {
      if (lines[i].start != lines[i - 1].start) {
        buf.write((lines[i - 1] as UnsyncLyricLine).content);
        combinedLines.add(LrcLine(
          lines[i - 1].start,
          buf.toString(),
          isBlank: (lines[i - 1] as LrcLine).isBlank,
          length: (lines[i - 1] as LrcLine).length,
        ));
        buf.clear();
      } else {
        buf.write((lines[i - 1] as UnsyncLyricLine).content);
        buf.write(separator);
      }
    }
    if (lines.isNotEmpty) {
      buf.write((lines.last as UnsyncLyricLine).content);
      combinedLines.add(LrcLine(
        lines.last.start,
        buf.toString(),
        isBlank: (lines.last as LrcLine).isBlank,
        length: (lines.last as LrcLine).length,
      ));
    }

    return Lrc(combinedLines, source);
  }

  /// 如果separator为null，不合并歌词；否则，合并相同时间戳的歌词
  static Lrc? fromLrcText(String lrc, LrcSource source, {String? separator}) {
    var lrcLines = lrc.split(RegExp(r'\r\n|\r|\n'));
    if (lrcLines.isNotEmpty && lrcLines.first.startsWith('\uFEFF')) {
      lrcLines[0] = lrcLines.first.substring(1);
    }

    int? offsetInMilliseconds;
    final offsetPattern = RegExp(r'\[\s*offset\s*:\s*([+-]?\d+)\s*\]');
    for (var line in lrcLines) {
      final matched = offsetPattern.firstMatch(line);
      if (matched == null) continue;
      offsetInMilliseconds = int.tryParse(matched.group(1) ?? "");
      break;
    }

    final lines = <LyricLine>[];
    EnhancedLrcLine? lastEnhancedMain;

    for (final raw in lrcLines) {
      final timestamped = _parseTimestampedLine(raw);
      if (timestamped != null && timestamped.isInterleaved) {
        final ts = timestamped.timestampsMs;
        final chunks = timestamped.chunks;

        // 翻译行：[t]译文[t]（首尾时间戳相同，且仅第一段有文本）
        final isTranslation = ts.every((e) => e == ts.first) &&
            chunks.first.trim().isNotEmpty &&
            chunks.skip(1).every((c) => c.trim().isEmpty);
        if (isTranslation) {
          final text = chunks.first.trim();
          if (lastEnhancedMain != null &&
              lastEnhancedMain.translation == null) {
            lastEnhancedMain.translation = text;
            continue;
          }
          // 找不到可配对的主行时退化为普通行，避免丢歌词
          lines.add(LrcLine(
            Duration(
              milliseconds: max(ts.first - (offsetInMilliseconds ?? 0), 0),
            ),
            text,
            isBlank: false,
          ));
          continue;
        }

        // 逐字主行：[t0]字0[t1]字1...[结束时间]
        final words = <SyncLyricWord>[];
        var pending = '';
        for (var i = 0; i < ts.length - 1; i++) {
          final content = chunks[i];
          if (content.isEmpty) continue;
          final startMs = max(ts[i] - (offsetInMilliseconds ?? 0), 0);
          final endMs = max(ts[i + 1] - (offsetInMilliseconds ?? 0), 0);
          final lengthMs = endMs - startMs;
          if (lengthMs <= 0) {
            // 零长度词（如标点、空格）并入前一个词，避免渲染时除以 0
            if (words.isNotEmpty) {
              words.last.content += content;
            } else {
              pending += content;
            }
            continue;
          }
          words.add(EnhancedLrcWord(
            Duration(milliseconds: startMs),
            Duration(milliseconds: lengthMs),
            pending + content,
          ));
          pending = '';
        }
        if (chunks.last.isNotEmpty) pending += chunks.last;
        if (pending.isNotEmpty && words.isNotEmpty) {
          words.last.content += pending;
          pending = '';
        }
        if (words.isEmpty) {
          // 所有词时长均为 0（如 offset 过大被 clamp 到 0）时退化为普通行，避免丢词
          final text = pending.trim();
          if (text.isEmpty) continue;
          final startMs = max(ts.first - (offsetInMilliseconds ?? 0), 0);
          lines.add(LrcLine(
            Duration(milliseconds: startMs),
            text,
            isBlank: false,
          ));
          lastEnhancedMain = null;
          continue;
        }

        final startMs = max(ts.first - (offsetInMilliseconds ?? 0), 0);
        final endMs = max(ts.last - (offsetInMilliseconds ?? 0), 0);
        final line = EnhancedLrcLine(
          Duration(milliseconds: startMs),
          Duration(milliseconds: max(endMs - startMs, 0)),
          words,
        );
        lines.add(line);
        lastEnhancedMain = line;
        continue;
      }

      final lyricLine = LrcLine.fromLine(raw, offsetInMilliseconds);
      if (lyricLine == null) continue;
      // 与上一条逐字主行同时间戳的普通行视为译文，保证行内翻译样式一致
      if (lastEnhancedMain != null &&
          !lyricLine.isBlank &&
          lyricLine.start == lastEnhancedMain.start &&
          lastEnhancedMain.translation == null) {
        lastEnhancedMain.translation = lyricLine.content;
        continue;
      }
      lines.add(lyricLine);
      lastEnhancedMain = null;
    }

    if (lines.isEmpty) {
      return null;
    }

    final hasEnhanced = lines.any((e) => e is EnhancedLrcLine);

    if (!hasEnhanced) {
      final result = Lrc(lines, source);
      result._sort();

      final sorted = result.lines;
      for (var i = 0; i < sorted.length - 1; i++) {
        final diff = sorted[i + 1].start - sorted[i].start;
        (sorted[i] as LrcLine).length =
            diff.isNegative ? Duration.zero : diff;
      }
      if (sorted.isNotEmpty) {
        (sorted.last as LrcLine).length = Duration.zero;
      }

      if (separator == null) {
        return result;
      }

      final combined = result._combineLrcLine(separator);
      // 合并同时间戳行后重新计算相邻行间距，避免原译文同时间戳行 length 为 0
      for (var i = 0; i < combined.lines.length - 1; i++) {
        final diff = combined.lines[i + 1].start - combined.lines[i].start;
        (combined.lines[i] as LrcLine).length =
            diff.isNegative ? Duration.zero : diff;
      }
      if (combined.lines.isNotEmpty) {
        (combined.lines.last as LrcLine).length = Duration.zero;
      }
      return combined;
    }

    final result = Lrc(lines, source);
    result._sort();

    // 排序后再为混入的普通 LRC 行按下一行开始时间计算长度，避免双语分块出现负时长
    for (var i = 0; i < result.lines.length; i++) {
      final line = result.lines[i];
      if (line is LrcLine) {
        final diff = i + 1 < result.lines.length
            ? result.lines[i + 1].start - line.start
            : Duration.zero;
        line.length = diff.isNegative ? Duration.zero : diff;
      }
    }

    // 混入的普通行若时间戳相同，仍按 separator 合并
    if (separator != null) {
      final merged = <LyricLine>[];
      for (final line in result.lines) {
        if (line is LrcLine &&
            merged.isNotEmpty &&
            merged.last is LrcLine &&
            merged.last.start == line.start) {
          final prev = merged.last as LrcLine;
          merged[merged.length - 1] = LrcLine(
            prev.start,
            "${prev.content}$separator${line.content}",
            isBlank: prev.isBlank && line.isBlank,
            length: prev.length,
          );
        } else {
          merged.add(line);
        }
      }
      result.lines = merged;
    }

    // 为 >5s 的间隔补间奏行，效果与云端 QRC/KRC 保持一致
    final formatted = <LyricLine>[];
    final sortedLines = result.lines;
    final firstLine = sortedLines.firstOrNull;
    if (firstLine != null && firstLine.start > const Duration(seconds: 5)) {
      formatted.add(EnhancedLrcLine(Duration.zero, firstLine.start, []));
    }
    for (var i = 0; i < sortedLines.length - 1; i++) {
      final curr = sortedLines[i];
      formatted.add(curr);
      final currLength =
          curr is SyncLyricLine ? curr.length : (curr as LrcLine).length;
      final transitionStart = curr.start + currLength;
      final transitionLength = sortedLines[i + 1].start - transitionStart;
      if (transitionLength > const Duration(seconds: 5)) {
        formatted.add(EnhancedLrcLine(transitionStart, transitionLength, []));
      }
    }
    if (sortedLines.isNotEmpty) formatted.add(sortedLines.last);

    return Lrc(formatted, source);
  }

  /// 只支持读取 ID3V2, VorbisComment, Mp4Ilst 存储的内嵌歌词
  /// 以及相同目录相同文件名的 .lrc 外挂歌词（utf-8 or utf-16）
  static Future<Lrc?> fromAudioPath(
    Audio belongTo, {
    String? separator = "┃",
  }) async {
    Lrc? lyric = await getLyricFromPath(path: belongTo.path).then((value) {
      if (value == null) {
        return null;
      }
      return Lrc.fromLrcText(value, LrcSource.local, separator: separator);
    });

    return lyric;
  }
}
