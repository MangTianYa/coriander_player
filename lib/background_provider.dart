import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:flutter/material.dart';

/// 启用自定义背景时，页面内容区表面色的不透明度（透出背景图片）。
/// 侧边栏、标题栏也使用同一透明度，保持视觉风格一致。
const double kBgContentSurfaceAlpha = 0.62;

/// 自定义图片背景的状态管理与持久化。
class BackgroundProvider extends ChangeNotifier {
  BackgroundProvider._();

  static final BackgroundProvider instance = BackgroundProvider._();

  /// 从 AppSettings 载入已保存的背景配置（须在 settings.json 读取之后调用）。
  void loadFromSettings() {
    final settings = AppSettings.instance;
    _enabled = settings.customBackgroundEnabled;
    _path = settings.customBackgroundPath;
    _opacity = settings.customBackgroundOpacity.clamp(0.05, 1.0);
    _blur = settings.customBackgroundBlur.clamp(0.0, 40.0);
    _loadImage();
    notifyListeners();
  }

  bool _enabled = false;
  String? _path;
  double _opacity = 0.85;
  double _blur = 0.0;
  ImageProvider? _image;

  /// 开关是否打开（即使图片文件丢失）。
  bool get isOn => _enabled;

  /// 背景图片路径（用户选择的图片文件路径）。
  String? get path => _path;

  /// 图片不透明度（0.05 ~ 1.0）。
  double get opacity => _opacity;

  /// 图片模糊程度（0 ~ 40）。
  double get blur => _blur;

  /// 当前背景图片。
  ImageProvider? get image => _image;

  /// 是否已选择且图片文件存在。
  bool get hasImage => _image != null;

  /// 当前是否真正显示自定义背景图片。
  bool get isActive => _enabled && _image != null;

  void _loadImage() {
    final p = _path;
    if (p != null && p.isNotEmpty && File(p).existsSync()) {
      _image = FileImage(File(p));
    } else {
      _image = null;
    }
  }

  /// 设置背景图片路径（传 null 或空字符串等同于清除）。
  Future<void> setImagePath(String? path) async {
    _path = (path == null || path.isEmpty) ? null : path;
    _enabled = _path != null;
    _loadImage();
    if (_image == null) {
      // 图片无法加载（不存在等）时不保留无效路径
      _path = null;
      _enabled = false;
    }
    await _persist();
    notifyListeners();
  }

  /// 清除自定义背景。
  Future<void> clearImage() async {
    _path = null;
    _image = null;
    _enabled = false;
    await _persist();
    notifyListeners();
  }

  /// 开关自定义背景。
  Future<void> setEnabled(bool value) async {
    if (value && !hasImage) return;
    _enabled = value;
    await _persist();
    notifyListeners();
  }

  /// 拖动滑块时实时预览不透明度（不写入配置）。
  void previewOpacity(double value) {
    _opacity = value.clamp(0.05, 1.0);
    notifyListeners();
  }

  /// 不透明度调整完成，保存配置。
  Future<void> setOpacity(double value) async {
    _opacity = value.clamp(0.05, 1.0);
    await _persist();
    notifyListeners();
  }

  /// 拖动滑块时实时预览模糊程度（不写入配置）。
  void previewBlur(double value) {
    _blur = value.clamp(0.0, 40.0);
    notifyListeners();
  }

  /// 模糊调整完成，保存配置。
  Future<void> setBlur(double value) async {
    _blur = value.clamp(0.0, 40.0);
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final settings = AppSettings.instance;
    settings.customBackgroundEnabled = _enabled;
    settings.customBackgroundPath = _path;
    settings.customBackgroundOpacity = _opacity;
    settings.customBackgroundBlur = _blur;
    await settings.saveSettings();
  }
}

/// 自定义背景启用时，页面/侧栏/标题栏不再各自绘制底色，
/// 由 entry.dart 的全局背景层统一叠加半透明表面色（避免切换页面时
/// 多层半透明表面叠加变暗，也让转场动画只作用于内容）。
Color backgroundAwareColor(Color base) {
  if (!BackgroundProvider.instance.isActive) return base;
  return Colors.transparent;
}
