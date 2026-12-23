import 'package:coriander_player/library/media_scan_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group("formatFileSize", () {
    test("formats bytes, KB, MB, GB cleanly", () {
      expect(formatFileSize(0), "");
      expect(formatFileSize(-10), "");
      expect(formatFileSize(512), "512 B");
      expect(formatFileSize(1536), "1.5 KB");
      expect(formatFileSize(42 * 1024 * 1024), "42.0 MB");
      expect(formatFileSize(2 * 1024 * 1024 * 1024), "2.00 GB");
    });
  });

  group("shouldExcludeAudio", () {
    test("skips short audio under 60s when enabled", () {
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Music/ding.mp3",
          durationSecs: 12,
          skipShortAudio: true,
          excludedFolders: const [],
          excludedFilenameKeywords: const [],
        ),
        isTrue,
      );
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Music/song.flac",
          durationSecs: 60,
          skipShortAudio: true,
          excludedFolders: const [],
          excludedFilenameKeywords: const [],
        ),
        isFalse,
      );
      // duration == 0 (未知时长) 不误杀
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Music/unknown.dsf",
          durationSecs: 0,
          skipShortAudio: true,
          excludedFolders: const [],
          excludedFilenameKeywords: const [],
        ),
        isFalse,
      );
    });

    test("excludes files inside excluded folders and nested subfolders", () {
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Recordings/Calls/a.m4a",
          durationSecs: 180,
          skipShortAudio: false,
          excludedFolders: const ["/storage/emulated/0/Recordings"],
          excludedFilenameKeywords: const [],
        ),
        isTrue,
      );
      // 不会误匹配同名不同前缀目录
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/RecordingsMusic/song.flac",
          durationSecs: 180,
          skipShortAudio: false,
          excludedFolders: const ["/storage/emulated/0/Recordings"],
          excludedFilenameKeywords: const [],
        ),
        isFalse,
      );
    });

    test("excludes files matching filename keywords case-insensitively", () {
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Music/Call_Rec_01.mp3",
          durationSecs: 240,
          skipShortAudio: false,
          excludedFolders: const [],
          excludedFilenameKeywords: const ["call_rec", "ringtone"],
        ),
        isTrue,
      );
      expect(
        shouldExcludeAudio(
          path: "/storage/emulated/0/Music/HiRes_Album.flac",
          durationSecs: 240,
          skipShortAudio: false,
          excludedFolders: const [],
          excludedFilenameKeywords: const ["call_rec", "ringtone"],
        ),
        isFalse,
      );
    });
  });

  group("mergeScanFolders", () {
    test("unions MediaStore and custom folders, strips excluded and nested", () {
      final merged = mergeScanFolders(
        mediaStoreFolders: const [
          "/storage/emulated/0/Music",
          "/storage/emulated/0/Music/Telegram",
          "/storage/emulated/0/Recordings",
          "/storage/emulated/0/Download",
        ],
        customFolders: const [
          "/storage/emulated/0/Music/FLAC",
          "/storage/emulated/0/HiRes",
        ],
        excludedFolders: const ["/storage/emulated/0/Recordings"],
        useAndroidMediaStore: true,
      );

      expect(
        merged,
        unorderedEquals([
          "/storage/emulated/0/Music",
          "/storage/emulated/0/HiRes",
          "/storage/emulated/0/Download",
        ]),
      );
    });

    test("uses only custom folders when Android MediaStore is disabled", () {
      final merged = mergeScanFolders(
        mediaStoreFolders: const [
          "/storage/emulated/0/Music",
          "/storage/emulated/0/Download",
        ],
        customFolders: const ["/storage/emulated/0/HiRes"],
        excludedFolders: const [],
        useAndroidMediaStore: false,
      );

      expect(merged, ["/storage/emulated/0/HiRes"]);
    });
  });
}
