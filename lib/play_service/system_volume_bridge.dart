import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 安卓系统媒体音量（STREAM_MUSIC）桥接。
///
/// Kotlin 侧监听系统音量变化（音量键 / 系统音量面板 / 其它应用修改）并推送；
/// Android 共享输出与 USB 独占数字音量时，Dart 侧据此让音量键与应用音量滑块双向同步
/// （共享输出下应用音量直接写入系统媒体音量生效）。
class SystemVolumeBridge {
  SystemVolumeBridge._();

  static final SystemVolumeBridge instance = SystemVolumeBridge._();

  static const _channel = MethodChannel("coriander_player/volume");
  final _changes = StreamController<double>.broadcast();

  /// 系统媒体音量变化（0.0–1.0）。
  Stream<double> get changes => _changes.stream;

  bool _initialized = false;

  void init() {
    if (!Platform.isAndroid || _initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == "volumeChanged") {
        final frac = _fractionOf(call.arguments);
        if (frac != null) _changes.add(frac);
      }
      return null;
    });
  }

  double? _fractionOf(Object? args) {
    if (args is Map) {
      final f = args["fraction"];
      if (f is num) return f.toDouble().clamp(0.0, 1.0);
    }
    return null;
  }

  Future<double?> getVolume() async {
    if (!Platform.isAndroid) return null;
    try {
      return _fractionOf(await _channel.invokeMethod("getVolume"));
    } catch (_) {
      return null;
    }
  }

  Future<void> setVolume(double fraction) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod("setVolume", {
        "fraction": fraction.clamp(0.0, 1.0),
      });
    } catch (_) {}
  }
}
