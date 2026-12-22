import 'dart:async';
import 'dart:io';

import 'package:coriander_player/src/bass/usb_exclusive_format.dart';
import 'package:flutter/services.dart';

/// USB 设备信息（对应 Kotlin `UsbExclusiveBridge` 的 device map）。
class UsbDeviceInfo {
  const UsbDeviceInfo({
    required this.id,
    required this.name,
    required this.vid,
    required this.pid,
    required this.hasPermission,
  });

  final int id;
  final String name;
  final int vid;
  final int pid;
  final bool hasPermission;

  factory UsbDeviceInfo.fromMap(Map<Object?, Object?> map) {
    return UsbDeviceInfo(
      id: (map["id"] as num?)?.toInt() ?? 0,
      name: (map["name"] as String?) ?? "USB DAC",
      vid: (map["vid"] as num?)?.toInt() ?? 0,
      pid: (map["pid"] as num?)?.toInt() ?? 0,
      hasPermission: (map["hasPermission"] as bool?) ?? false,
    );
  }

  /// 例如 "0x1234:0x5678"。
  String get idLabel =>
      "0x${vid.toRadixString(16).padLeft(4, "0")}:0x${pid.toRadixString(16).padLeft(4, "0")}";

  @override
  String toString() => "UsbDeviceInfo($name, $idLabel, id=$id, perm=$hasPermission)";
}

/// `ensureOpen` 的结果。
class UsbOpenResult {
  const UsbOpenResult({
    required this.ok,
    this.fd = -1,
    this.name = "",
    this.vid = 0,
    this.pid = 0,
    this.deviceId = 0,
    this.error = "",
  });

  final bool ok;
  final int fd;
  final String name;
  final int vid;
  final int pid;
  final int deviceId;

  /// Kotlin 侧错误码字符串（no_device / permission_denied / ...）。
  final String error;

  String get errorText => ok ? "" : usbBridgeErrorText(error);

  factory UsbOpenResult.fromMap(Map<Object?, Object?> map) {
    return UsbOpenResult(
      ok: (map["ok"] as bool?) ?? false,
      fd: (map["fd"] as num?)?.toInt() ?? -1,
      name: (map["name"] as String?) ?? "",
      vid: (map["vid"] as num?)?.toInt() ?? 0,
      pid: (map["pid"] as num?)?.toInt() ?? 0,
      deviceId: (map["deviceId"] as num?)?.toInt() ?? 0,
      error: (map["error"] as String?) ?? "",
    );
  }

  static const UsbOpenResult failed = UsbOpenResult(
    ok: false,
    error: "internal_error",
  );
}

/// Kotlin 桥层面的设备状态（native 引擎状态由 FFI 查询）。
class UsbBridgeStatus {
  const UsbBridgeStatus({
    required this.connected,
    required this.hasPermission,
    required this.open,
    required this.name,
    required this.vid,
    required this.pid,
    required this.deviceCount,
  });

  final bool connected;
  final bool hasPermission;
  final bool open;
  final String name;
  final int vid;
  final int pid;
  final int deviceCount;

  static const UsbBridgeStatus empty = UsbBridgeStatus(
    connected: false,
    hasPermission: false,
    open: false,
    name: "",
    vid: 0,
    pid: 0,
    deviceCount: 0,
  );

  factory UsbBridgeStatus.fromMap(Map<Object?, Object?> map) {
    return UsbBridgeStatus(
      connected: (map["connected"] as bool?) ?? false,
      hasPermission: (map["hasPermission"] as bool?) ?? false,
      open: (map["open"] as bool?) ?? false,
      name: (map["name"] as String?) ?? "",
      vid: (map["vid"] as num?)?.toInt() ?? 0,
      pid: (map["pid"] as num?)?.toInt() ?? 0,
      deviceCount: (map["deviceCount"] as num?)?.toInt() ?? 0,
    );
  }
}

/// USB 设备接入 / 拔出事件。
class UsbDeviceEvent {
  const UsbDeviceEvent({
    required this.type,
    required this.device,
    this.isActiveDevice = false,
  });

  /// "attached" 或 "detached"。
  final String type;
  final UsbDeviceInfo device;

  /// 该事件是否命中当前已打开的 USB 设备（避免拔出无关 USB 设备误断当前 DAC）。
  final bool isActiveDevice;

  bool get isAttached => type == "attached";
  bool get isDetached => type == "detached";
}

/// Android USB 独占输出的 MethodChannel 桥（`coriander_player/usb`）。
///
/// 只负责设备枚举 / 权限 / 打开（拿 fd）/ 释放与设备事件；
/// fd 由 [fd] 暴露，交给 `BassPlayer.useExclusiveMode(true, usbFd: fd)`。
class UsbExclusiveBridge {
  UsbExclusiveBridge._();

  static final UsbExclusiveBridge instance = UsbExclusiveBridge._();

  static const _channel = MethodChannel("coriander_player/usb");

  final _events = StreamController<UsbDeviceEvent>.broadcast();

  bool _inited = false;
  int? _fd;
  int? _deviceId;
  String _name = "";
  int _vid = 0;
  int _pid = 0;

  /// 设备接入 / 拔出事件流。
  Stream<UsbDeviceEvent> get events => _events.stream;

  /// 当前是否已打开设备（持有有效 fd）。
  bool get isOpen => _fd != null;

  /// 当前打开的 fd（未打开返回 null）。
  int? get fd => _fd;

  /// 当前打开的设备 ID（未打开返回 null）。
  int? get deviceId => _deviceId;

  String get name => _name;
  int get vid => _vid;
  int get pid => _pid;

  bool get isSupportedPlatform => Platform.isAndroid;

  void init() {
    if (!Platform.isAndroid || _inited) return;
    _inited = true;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  void dispose() {
    if (!_inited) return;
    _inited = false;
    _channel.setMethodCallHandler(null);
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method != "usbEvent") return null;
    final args = call.arguments;
    if (args is! Map) return null;
    final type = (args["type"] as String?) ?? "";
    final deviceMap = args["device"];
    final device = deviceMap is Map
        ? UsbDeviceInfo.fromMap(deviceMap)
        : const UsbDeviceInfo(id: 0, name: "", vid: 0, pid: 0, hasPermission: false);
    final isActive =
        _fd != null && (_deviceId == null || device.id == 0 || device.id == _deviceId);
    if (type == "detached" && isActive) {
      // 当前独占设备已物理拔出：fd 立即失效，等待 Dart 侧调用 release() 清理连接
      _fd = null;
      _deviceId = null;
    }
    if (!_events.isClosed) {
      _events.add(
        UsbDeviceEvent(type: type, device: device, isActiveDevice: isActive),
      );
    }
    return null;
  }

  Future<List<UsbDeviceInfo>> listDevices() async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<Object?>>("listDevices");
      if (raw == null) return const [];
      return raw
          .whereType<Map>()
          .map((e) => UsbDeviceInfo.fromMap(e))
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<UsbBridgeStatus> status() async {
    if (!Platform.isAndroid) return UsbBridgeStatus.empty;
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>("status");
      if (raw == null) return UsbBridgeStatus.empty;
      return UsbBridgeStatus.fromMap(raw);
    } catch (_) {
      return UsbBridgeStatus.empty;
    }
  }

  /// 打开 USB DAC（必要时弹出系统权限对话框并等待用户确认）。
  Future<UsbOpenResult> ensureOpen({int? deviceId}) async {
    if (!Platform.isAndroid) {
      return const UsbOpenResult(ok: false, error: "no_device");
    }
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        "ensureOpen",
        {"deviceId": deviceId},
      );
      if (raw == null) return UsbOpenResult.failed;
      final res = UsbOpenResult.fromMap(raw);
      if (res.ok && res.fd >= 0) {
        _fd = res.fd;
        _deviceId = res.deviceId != 0 ? res.deviceId : null;
        _name = res.name;
        _vid = res.vid;
        _pid = res.pid;
      }
      return res;
    } catch (_) {
      return UsbOpenResult.failed;
    }
  }

  /// 静默打开：仅在已连接且已授权时打开，不弹权限框（用于启动恢复偏好）。
  Future<UsbOpenResult> tryOpenSilently({int? deviceId}) async {
    if (!Platform.isAndroid) {
      return const UsbOpenResult(ok: false, error: "no_device");
    }
    if (_fd != null) {
      return UsbOpenResult(ok: true, fd: _fd!, name: _name, vid: _vid, pid: _pid);
    }
    final st = await status();
    if (!st.connected || !st.hasPermission) {
      return UsbOpenResult(ok: false, error: st.connected ? "permission_denied" : "no_device");
    }
    return ensureOpen(deviceId: deviceId);
  }

  /// 释放设备（Kotlin 侧先 nativeCloseUsb 再 releaseInterface + close）。
  Future<void> release() async {
    _fd = null;
    _deviceId = null;
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod("release");
    } catch (_) {
      // 原生侧不可用时忽略
    }
  }

  /// 系统层面探测 DAC 是否支持位完美混音属性（Android 13+，可选）。
  Future<List<Map<Object?, Object?>>> probeBitPerfect({int? deviceId}) async {
    if (!Platform.isAndroid) return const [];
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
        "probeBitPerfect",
        {"deviceId": deviceId},
      );
      if (raw == null) return const [];
      return raw.whereType<Map>().map((e) => e).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}
