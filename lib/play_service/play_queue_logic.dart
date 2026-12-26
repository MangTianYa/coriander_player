import 'dart:math' as math;

enum PlayMode {
  /// 顺序播放到播放列表结尾
  forward,

  /// 循环整个播放列表
  loop,

  /// 循环播放单曲
  singleLoop;

  static PlayMode? fromString(String playMode) {
    for (var value in PlayMode.values) {
      if (value.name == playMode) return value;
    }
    return null;
  }
}

/// 安卓端统一播放模式（列表循环 / 单曲循环 / 随机播放 / 顺序播放）。
enum UnifiedPlayMode {
  loop,
  singleLoop,
  shuffle,
  forward;

  String get label {
    switch (this) {
      case UnifiedPlayMode.loop:
        return "列表循环";
      case UnifiedPlayMode.singleLoop:
        return "单曲循环";
      case UnifiedPlayMode.shuffle:
        return "随机播放";
      case UnifiedPlayMode.forward:
        return "顺序播放";
    }
  }
}

/// 根据当前的 `(playMode, shuffle)` 推导出统一播放模式。
UnifiedPlayMode resolveUnifiedPlayMode(PlayMode playMode, bool shuffle) {
  if (playMode == PlayMode.singleLoop) return UnifiedPlayMode.singleLoop;
  if (shuffle) return UnifiedPlayMode.shuffle;
  if (playMode == PlayMode.loop) return UnifiedPlayMode.loop;
  return UnifiedPlayMode.forward;
}

/// 安卓端点击播放模式按钮时的下一个模式：
/// 列表循环 → 单曲循环 → 随机播放 → 顺序播放 → 列表循环。
UnifiedPlayMode nextUnifiedPlayMode(UnifiedPlayMode current) {
  switch (current) {
    case UnifiedPlayMode.loop:
      return UnifiedPlayMode.singleLoop;
    case UnifiedPlayMode.singleLoop:
      return UnifiedPlayMode.shuffle;
    case UnifiedPlayMode.shuffle:
      return UnifiedPlayMode.forward;
    case UnifiedPlayMode.forward:
      return UnifiedPlayMode.loop;
  }
}

/// 构造「点击列表第 [selectedIndex] 项播放」后的队列结果。
///
/// - [shuffle] 为 true 时：将选中项置顶到索引 0，其余项随机打乱，并保留原序备份；
/// - [shuffle] 为 false 时：保持原列表顺序与索引。
({List<T> queue, List<T> backup, int index}) buildQueueForPlay<T>(
  List<T> source,
  int selectedIndex, {
  required bool shuffle,
  math.Random? random,
}) {
  if (source.isEmpty) {
    return (queue: <T>[], backup: <T>[], index: 0);
  }
  final safeIdx = selectedIndex.clamp(0, source.length - 1);
  final backup = List<T>.from(source);
  if (!shuffle) {
    return (queue: List<T>.from(source), backup: backup, index: safeIdx);
  }
  final queue = List<T>.from(source);
  final picked = queue.removeAt(safeIdx);
  queue.shuffle(random);
  queue.insert(0, picked);
  return (queue: queue, backup: backup, index: 0);
}

/// 切换随机播放状态（基于唯一键 [keyOf] 定位当前曲目，避免对象引用不同导致 `-1` 或重复）。
({List<T> queue, int index}) toggleQueueShuffle<T>({
  required List<T> currentQueue,
  required List<T> backupQueue,
  required T? currentItem,
  required String Function(T item) keyOf,
  required bool enableShuffle,
  math.Random? random,
}) {
  if (enableShuffle) {
    final base = currentQueue.isNotEmpty
        ? List<T>.from(currentQueue)
        : List<T>.from(backupQueue);
    if (base.isEmpty) return (queue: <T>[], index: 0);
    if (currentItem == null) {
      base.shuffle(random);
      return (queue: base, index: 0);
    }
    final curKey = keyOf(currentItem);
    final idx = base.indexWhere((e) => keyOf(e) == curKey);
    final T pinned = idx >= 0 ? base.removeAt(idx) : currentItem;
    base.shuffle(random);
    base.insert(0, pinned);
    return (queue: base, index: 0);
  } else {
    final restored = backupQueue.isNotEmpty
        ? List<T>.from(backupQueue)
        : List<T>.from(currentQueue);
    if (restored.isEmpty) return (queue: <T>[], index: 0);
    if (currentItem == null) return (queue: restored, index: 0);
    final curKey = keyOf(currentItem);
    var idx = restored.indexWhere((e) => keyOf(e) == curKey);
    if (idx < 0) {
      restored.insert(0, currentItem);
      idx = 0;
    }
    return (queue: restored, index: idx);
  }
}

/// 计算自然播放结束后的下一曲索引；返回 null 表示顺序播放到最后一首后停止。
int? nextIndexOnAutoComplete({
  required int currentIndex,
  required int length,
  required PlayMode playMode,
}) {
  if (length <= 0) return null;
  final safeIdx = currentIndex.clamp(0, length - 1);
  switch (playMode) {
    case PlayMode.forward:
      return safeIdx < length - 1 ? safeIdx + 1 : null;
    case PlayMode.loop:
      return (safeIdx + 1) % length;
    case PlayMode.singleLoop:
      return safeIdx;
  }
}
