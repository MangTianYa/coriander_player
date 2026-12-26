import 'dart:math' as math;

import 'package:coriander_player/play_service/play_queue_logic.dart';
import 'package:flutter_test/flutter_test.dart';

class _Track {
  const _Track(this.path);
  final String path;
}

void main() {
  group("UnifiedPlayMode cycling", () {
    test("cycles loop -> singleLoop -> shuffle -> forward -> loop", () {
      var mode = UnifiedPlayMode.loop;
      mode = nextUnifiedPlayMode(mode);
      expect(mode, UnifiedPlayMode.singleLoop);
      mode = nextUnifiedPlayMode(mode);
      expect(mode, UnifiedPlayMode.shuffle);
      mode = nextUnifiedPlayMode(mode);
      expect(mode, UnifiedPlayMode.forward);
      mode = nextUnifiedPlayMode(mode);
      expect(mode, UnifiedPlayMode.loop);
    });

    test("resolves UnifiedPlayMode from (PlayMode, shuffle)", () {
      expect(
        resolveUnifiedPlayMode(PlayMode.singleLoop, true),
        UnifiedPlayMode.singleLoop,
      );
      expect(
        resolveUnifiedPlayMode(PlayMode.loop, true),
        UnifiedPlayMode.shuffle,
      );
      expect(
        resolveUnifiedPlayMode(PlayMode.loop, false),
        UnifiedPlayMode.loop,
      );
      expect(
        resolveUnifiedPlayMode(PlayMode.forward, false),
        UnifiedPlayMode.forward,
      );
    });
  });

  group("buildQueueForPlay", () {
    test("keeps order when shuffle is false and clamps out-of-range index", () {
      const tracks = [_Track("a"), _Track("b"), _Track("c")];
      final res = buildQueueForPlay(tracks, 1, shuffle: false);
      expect(res.index, 1);
      expect(res.queue.map((e) => e.path).toList(), ["a", "b", "c"]);
      expect(res.backup.map((e) => e.path).toList(), ["a", "b", "c"]);

      final empty = buildQueueForPlay<_Track>(const [], 0, shuffle: true);
      expect(empty.queue, isEmpty);
      expect(empty.index, 0);
    });

    test("pins selected track at index 0 and preserves unshuffled backup", () {
      const tracks = [
        _Track("a"),
        _Track("b"),
        _Track("c"),
        _Track("d"),
        _Track("e"),
      ];
      final res = buildQueueForPlay(
        tracks,
        2,
        shuffle: true,
        random: math.Random(42),
      );
      expect(res.index, 0);
      expect(res.queue.first.path, "c");
      expect(res.queue.length, 5);
      expect(res.backup.map((e) => e.path).toList(), ["a", "b", "c", "d", "e"]);
    });
  });

  group("toggleQueueShuffle", () {
    test("matches current item by path even across distinct object instances",
        () {
      final q = [_Track("a"), _Track("b"), _Track("c"), _Track("d")];
      final backup = [_Track("a"), _Track("b"), _Track("c"), _Track("d")];
      // 模拟重启恢复后的不同实例但相同 path
      final currentDifferentInstance = _Track("c");

      final on = toggleQueueShuffle<_Track>(
        currentQueue: q,
        backupQueue: backup,
        currentItem: currentDifferentInstance,
        keyOf: (t) => t.path,
        enableShuffle: true,
        random: math.Random(7),
      );
      expect(on.index, 0);
      expect(on.queue.first.path, "c");
      expect(on.queue.length, 4);
      // 不允许出现重复歌曲
      expect(on.queue.map((e) => e.path).toSet().length, 4);

      final off = toggleQueueShuffle<_Track>(
        currentQueue: on.queue,
        backupQueue: backup,
        currentItem: currentDifferentInstance,
        keyOf: (t) => t.path,
        enableShuffle: false,
      );
      expect(off.index, 2);
      expect(off.queue.map((e) => e.path).toList(), ["a", "b", "c", "d"]);
    });
  });

  group("nextIndexOnAutoComplete", () {
    test("handles forward, loop, and singleLoop accurately", () {
      expect(
        nextIndexOnAutoComplete(
          currentIndex: 1,
          length: 3,
          playMode: PlayMode.forward,
        ),
        2,
      );
      expect(
        nextIndexOnAutoComplete(
          currentIndex: 2,
          length: 3,
          playMode: PlayMode.forward,
        ),
        isNull,
      );
      expect(
        nextIndexOnAutoComplete(
          currentIndex: 2,
          length: 3,
          playMode: PlayMode.loop,
        ),
        0,
      );
      expect(
        nextIndexOnAutoComplete(
          currentIndex: 1,
          length: 3,
          playMode: PlayMode.singleLoop,
        ),
        1,
      );
    });
  });
}
