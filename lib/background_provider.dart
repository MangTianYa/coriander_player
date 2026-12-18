import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:flutter/material.dart';

/// 启用自定义背景时，页面内容区表面色的基础不透明度（透出背景图片）。
/// 实际值会再乘以界面不透明度设置。
const double kBgContentSurfaceAlpha = 0.62;

/// 给 [FileImage] 附加版本号，使同一路径被新图片覆盖后得到新的图片缓存键。
/// 安卓端导入背景图片始终写入 custom_background.<ext>（路径不变），
/// 若不区分版本，Flutter 图片缓存会按路径复用旧图，导致更换背景后画面不刷新。
class _VersionedFileImage extends FileImage {
  const _VersionedFileImage(super.file, {required this.version});

  final int version;

  @override
  bool operator ==(Object other) =>
      other is _VersionedFileImage &&
      other.file.path == file.path &&
      other.scale == scale &&
      other.version == version;

  @override
  int get hashCode => Object.hash(file.path, scale, version);
}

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
    _surfaceOpacity = settings.customBackgroundSurfaceOpacity.clamp(0.15, 1.0);
    _glassBlur = settings.uiBlur.clamp(0.0, 60.0);
    _loadImage();
    notifyListeners();
  }

  bool _enabled = false;
  String? _path;
  double _opacity = 0.85;
  double _surfaceOpacity = 0.62;
  double _glassBlur = 24.0;
  ImageProvider? _image;

  /// 每次设置/清除背景都递增，用于让同一路径的新图片绕过旧缓存。
  int _imageRevision = 0;

  /// 开关是否打开（即使图片文件丢失）。
  bool get isOn => _enabled;

  /// 背景图片路径（用户选择的图片文件路径）。
  String? get path => _path;

  /// 图片不透明度（0.05 ~ 1.0）。
  double get opacity => _opacity;

  /// 全局高斯模糊强度（0 ~ 60）：统一控制应用背景、半透明面板与播放页的模糊程度。
  double get glassBlur => _glassBlur;

  /// 背景图片模糊程度（与 [glassBlur] 统一）。
  double get blur => _glassBlur;

  /// 界面卡片 / 面板的不透明度（0.15 ~ 1.0），越小越透明。
  double get surfaceOpacity => _surfaceOpacity;

  /// 播放页全屏高斯模糊强度（与 [glassBlur] 统一）。
  double get nowPlayingBlur => _glassBlur;

  /// 当前背景图片。
  ImageProvider? get image => _image;

  /// 是否已选择且图片文件存在。
  bool get hasImage => _image != null;

  /// 当前是否真正显示自定义背景图片。
  bool get isActive => _enabled && _image != null;

  /// 页面级表面遮罩的不透明度：随界面不透明度变化，越透明遮罩越淡。
  double get scrimOpacity =>
      (kBgContentSurfaceAlpha * _surfaceOpacity).clamp(0.0, 1.0);

  /// 桌面端页面级遮罩不透明度（安卓端仍使用 [scrimOpacity]，不受影响）。
  ///
  /// 桌面端界面不透明度较低时不再使用文字描边 / 光晕，而是在背景图上叠加
  /// 一层柔和的底色面纱：浅色模式加白色柔光、深色模式加深色柔光，
  /// 既保留背景图的透出感，又让普通文字（无阴影）在任意背景上清晰可读。
  double desktopScrimAlpha(Brightness brightness) {
    final t = _surfaceOpacity.clamp(0.0, 1.0);
    final base = scrimOpacity;
    final veil = (brightness == Brightness.dark ? 0.58 : 0.62) * (1.0 - t);
    return (base + veil)
        .clamp(0.0, brightness == Brightness.dark ? 0.78 : 0.80);
  }

  void _loadImage() {
    final p = _path;
    if (p != null && p.isNotEmpty && File(p).existsSync()) {
      _image = _VersionedFileImage(File(p), version: _imageRevision);
    } else {
      _image = null;
    }
  }

  /// 设置背景图片路径（传 null 或空字符串等同于清除）。
  Future<void> setImagePath(String? path) async {
    _imageRevision++;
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
    _imageRevision++;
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

  /// 拖动滑块时实时预览全局高斯模糊强度（不写入配置）。
  void previewGlassBlur(double value) {
    _glassBlur = value.clamp(0.0, 60.0);
    notifyListeners();
  }

  /// 全局高斯模糊强度调整完成，保存配置。
  Future<void> setGlassBlur(double value) async {
    _glassBlur = value.clamp(0.0, 60.0);
    await _persist();
    notifyListeners();
  }

  /// 兼容旧接口：与 [previewGlassBlur] 相同。
  void previewBlur(double value) => previewGlassBlur(value);

  /// 兼容旧接口：与 [setGlassBlur] 相同。
  Future<void> setBlur(double value) => setGlassBlur(value);

  /// 拖动滑块时实时预览界面不透明度（不写入配置）。
  void previewSurfaceOpacity(double value) {
    _surfaceOpacity = value.clamp(0.15, 1.0);
    notifyListeners();
  }

  /// 界面不透明度调整完成，保存配置。
  Future<void> setSurfaceOpacity(double value) async {
    _surfaceOpacity = value.clamp(0.15, 1.0);
    await _persist();
    notifyListeners();
  }

  /// 兼容旧接口：与 [previewGlassBlur] 相同。
  void previewNowPlayingBlur(double value) => previewGlassBlur(value);

  /// 兼容旧接口：与 [setGlassBlur] 相同。
  Future<void> setNowPlayingBlur(double value) => setGlassBlur(value);

  Future<void> _persist() async {
    final settings = AppSettings.instance;
    settings.customBackgroundEnabled = _enabled;
    settings.customBackgroundPath = _path;
    settings.customBackgroundOpacity = _opacity;
    settings.customBackgroundSurfaceOpacity = _surfaceOpacity;
    settings.uiBlur = _glassBlur;
    // 同步旧字段，兼容旧版本读取
    settings.customBackgroundBlur = _glassBlur;
    settings.nowPlayingBlur = _glassBlur;
    await settings.saveSettings();
  }

  /// 把基础配色中的表面色替换为半透明版本（毛玻璃效果）：
  /// 卡片、面板、导航栏、弹窗等使用这些角色的组件都会自动透出背景。
  ColorScheme translucentScheme(ColorScheme base) {
    final a = _surfaceOpacity.clamp(0.15, 1.0);
    return base.copyWith(
      surface: base.surface.withValues(alpha: a),
      surfaceContainerLowest: base.surfaceContainerLowest.withValues(alpha: a),
      surfaceContainerLow: base.surfaceContainerLow.withValues(alpha: a),
      surfaceContainer: base.surfaceContainer.withValues(alpha: a),
      surfaceContainerHigh: base.surfaceContainerHigh.withValues(alpha: a),
      surfaceContainerHighest:
          base.surfaceContainerHighest.withValues(alpha: a),
      primaryContainer:
          base.primaryContainer.withValues(alpha: (a + 0.10).clamp(0.0, 1.0)),
      secondaryContainer:
          base.secondaryContainer.withValues(alpha: (a + 0.10).clamp(0.0, 1.0)),
    );
  }

  /// 基于当前主题生成半透明界面主题（仅启用自定义背景时调用）。
  ThemeData buildTheme(ThemeData base) {
    final baseScheme = base.colorScheme;
    final desktop = !Platform.isAndroid;
    final translucent = translucentScheme(baseScheme);
    // 桌面端低界面不透明度下的可读性改由背景柔光面纱（desktopScrimAlpha）保证，
    // 文字保持干净的纯色、不加描边或光晕；仅把描边 / 分隔线适当加深，
    // 避免滑块轨道、开关边框等被背景图吞没。
    final lowOpacity = desktop && _surfaceOpacity < 0.65;
    final s = lowOpacity
        ? translucent.copyWith(
            outline: translucent.onSurface.withValues(alpha: 0.55),
            outlineVariant: translucent.onSurface.withValues(alpha: 0.30),
          )
        : translucent;

    // 桌面端半透明面板上的控件需要更高对比度：滑块未激活轨道、开关轨道与描边、
    // 分段按钮选中背景与描边在低不透明度下容易被背景图片吞没。
    final desktopSliderTheme = desktop
        ? base.sliderTheme.copyWith(
            activeTrackColor: baseScheme.primary,
            inactiveTrackColor: s.onSurface.withValues(alpha: 0.34),
            thumbColor: baseScheme.primary,
            overlayColor: baseScheme.primary.withValues(alpha: 0.12),
            disabledActiveTrackColor: s.onSurface.withValues(alpha: 0.28),
            disabledInactiveTrackColor: s.onSurface.withValues(alpha: 0.16),
            disabledThumbColor: s.onSurface.withValues(alpha: 0.42),
          )
        : null;
    final desktopSwitchTheme = desktop
        ? SwitchThemeData(
            thumbColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return baseScheme.onPrimary;
              }
              return s.onSurface.withValues(alpha: 0.9);
            }),
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return baseScheme.primary;
              }
              return s.onSurface.withValues(alpha: 0.14);
            }),
            trackOutlineColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return Colors.transparent;
              }
              return s.onSurface.withValues(alpha: 0.55);
            }),
          )
        : null;
    final desktopSegmentedTheme = desktop
        ? SegmentedButtonThemeData(
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith((states) {
                if (states.contains(WidgetState.selected)) {
                  return baseScheme.secondaryContainer.withValues(alpha: 0.92);
                }
                return Colors.transparent;
              }),
              foregroundColor: WidgetStateProperty.resolveWith((states) {
                return states.contains(WidgetState.selected)
                    ? baseScheme.onSecondaryContainer
                    : s.onSurface;
              }),
              side: WidgetStateProperty.resolveWith((states) {
                return BorderSide(
                  color: states.contains(WidgetState.selected)
                      ? baseScheme.primary.withValues(alpha: 0.65)
                      : s.onSurface.withValues(alpha: 0.45),
                );
              }),
              textStyle: WidgetStatePropertyAll(base.textTheme.labelLarge),
            ),
          )
        : null;
    final desktopOutlinedButtonTheme = desktop
        ? OutlinedButtonThemeData(
            style: ButtonStyle(
              side: WidgetStateProperty.resolveWith((states) {
                final disabled = states.contains(WidgetState.disabled);
                return BorderSide(
                  color: disabled
                      ? s.onSurface.withValues(alpha: 0.25)
                      : s.onSurface.withValues(alpha: 0.5),
                );
              }),
            ),
          )
        : null;

    return base.copyWith(
      colorScheme: s,
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: s.surface,
      cardTheme: base.cardTheme.copyWith(color: s.surfaceContainerLow),
      dialogTheme: base.dialogTheme.copyWith(
        backgroundColor: desktop
            ? baseScheme.surfaceContainerHigh.withValues(alpha: 0.96)
            : s.surfaceContainerHigh,
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: desktop
            ? baseScheme.surfaceContainerLow.withValues(alpha: 0.96)
            : s.surfaceContainerLow,
        modalBackgroundColor: desktop
            ? baseScheme.surfaceContainerLow.withValues(alpha: 0.96)
            : s.surfaceContainerLow,
      ),
      navigationBarTheme:
          base.navigationBarTheme.copyWith(backgroundColor: s.surfaceContainer),
      navigationDrawerTheme: base.navigationDrawerTheme
          .copyWith(backgroundColor: s.surfaceContainerLow),
      drawerTheme:
          base.drawerTheme.copyWith(backgroundColor: s.surfaceContainerLow),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: desktop
            ? baseScheme.surfaceContainerHigh.withValues(alpha: 0.96)
            : s.surfaceContainerHigh,
      ),
      menuTheme: MenuThemeData(
        style: (base.menuTheme.style ?? const MenuStyle()).copyWith(
          backgroundColor: WidgetStatePropertyAll(
            desktop
                ? baseScheme.surfaceContainerHigh.withValues(alpha: 0.96)
                : s.surfaceContainerHigh,
          ),
        ),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: desktop
            ? baseScheme.surfaceContainerHighest.withValues(alpha: 0.45)
            : s.surfaceContainerHighest,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: s.surfaceContainerHigh,
        selectedColor: s.secondaryContainer,
      ),
      sliderTheme: desktopSliderTheme ?? base.sliderTheme,
      switchTheme: desktopSwitchTheme ?? base.switchTheme,
      segmentedButtonTheme: desktopSegmentedTheme ?? base.segmentedButtonTheme,
      outlinedButtonTheme:
          desktopOutlinedButtonTheme ?? base.outlinedButtonTheme,
    );
  }
}

/// 自定义背景启用时，页面/侧栏/标题栏不再各自绘制底色，
/// 由 entry.dart 的全局背景层统一叠加半透明表面色（避免切换页面时
/// 多层半透明表面叠加变暗，也让转场动画只作用于内容）。
Color backgroundAwareColor(Color base) {
  if (!BackgroundProvider.instance.isActive) return base;
  return Colors.transparent;
}

/// 深色模式且启用自定义背景时（此时壁纸不压暗），列表行、工具栏、卡片等内容
/// 面板使用的深色半透明底，避免白色文字直接压在亮壁纸上难以辨认。
/// 非该场景返回 null，保持原有透明 / 主题底色。
Color? backgroundAwarePanelColor(BuildContext context) {
  if (!BackgroundProvider.instance.isActive) return null;
  if (Theme.of(context).brightness != Brightness.dark) return null;
  return Colors.black.withValues(alpha: 0.46);
}
