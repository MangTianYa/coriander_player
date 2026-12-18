import 'dart:async';

import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/foundation.dart';

/// 定时关闭（睡眠定时）：倒计时结束后自动暂停播放。
class SleepTimer {
  SleepTimer._();

  static final SleepTimer instance = SleepTimer._();

  /// 剩余时间，null 表示未启用定时。
  final ValueNotifier<Duration?> remaining = ValueNotifier(null);

  Timer? _timer;
  DateTime? _endAt;

  /// 设置定时关闭时长；传 null 取消定时。
  void set(Duration? duration) {
    _timer?.cancel();
    _timer = null;
    _endAt = null;
    if (duration == null || duration <= Duration.zero) {
      remaining.value = null;
      return;
    }
    _endAt = DateTime.now().add(duration);
    remaining.value = duration;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = _endAt!.difference(DateTime.now());
      if (left <= Duration.zero) {
        _timer?.cancel();
        _timer = null;
        _endAt = null;
        remaining.value = null;
        PlayService.instance.playbackService.pause();
      } else {
        remaining.value = left;
      }
    });
  }
}
