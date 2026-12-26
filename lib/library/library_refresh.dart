import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/foundation.dart';

/// 扫描音乐 / 隐藏 / 删除曲目完成后递增，歌曲列表页监听后自动刷新列表。
final ValueNotifier<int> libraryRefreshTick = ValueNotifier(0);

/// 扫描音乐：更新索引 → 重新载入曲库 → 通知列表刷新。
Future<void> scanMusicLibrary() async {
  try {
    final supportPath = (await getAppDataDir()).path;
    await for (final action in updateIndex(indexPath: supportPath)) {
      LOGGER.i("[update index] ${action.progress}: ${action.message}");
    }
    await AudioLibrary.initFromIndex();
    PlayService.instance.playbackService.startBalanceScan();
    libraryRefreshTick.value++;
    showTextOnSnackBar(
      "音乐库已刷新：${AudioLibrary.instance.audioCollection.length} 首乐曲",
    );
  } catch (err, trace) {
    LOGGER.e("[scan library] $err", stackTrace: trace);
    showTextOnSnackBar("刷新失败：$err");
  }
}
