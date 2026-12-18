import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ThemeProvider extends ChangeNotifier {
  /// SaltUI 浅色配色（默认使用 SaltUI 高亮蓝 #0470E6）。
  ColorScheme lightScheme = saltColorScheme(Brightness.light);

  /// SaltUI 深色配色（默认使用 SaltUI 高亮蓝 #0088FF）。
  ColorScheme darkScheme = saltColorScheme(Brightness.dark);

  String? fontFamily = AppSettings.instance.fontFamily;

  ThemeProvider._() {
    // 自定义背景开关切换时刷新配色：未使用自定义背景时启用完整莫奈取色，
    // 使用自定义背景时回到 SaltUI 半透明毛玻璃配色。
    BackgroundProvider.instance.addListener(_onBackgroundChanged);
    refreshSchemes(notify: false);
  }

  void _onBackgroundChanged() {
    refreshSchemes();
  }

  /// 当前自定义强调色；未开启自定义时返回 null（使用 SaltUI 默认高亮蓝）。
  Color? get _customHighlight {
    final settings = AppSettings.instance;
    return settings.useCustomHighlight ? Color(settings.defaultTheme) : null;
  }

  /// 系统莫奈取色（Android 12+ 从壁纸 Monet 调色板读取的主色）。
  Color? monetHighlight;

  /// 按当前设置重建 SaltUI 浅色 / 深色配色。
  /// 安卓端启用「跟随系统莫奈取色」且未使用自定义图片背景时，整套配色
  /// （强调色、背景、卡片、弹窗、文字等）全部由莫奈取色生成；
  /// 使用自定义背景或关闭莫奈取色时，高亮色优先级：
  /// 主题选择器自定义色 > 系统莫奈取色 > SaltUI 默认高亮蓝。
  void refreshSchemes({bool notify = true}) {
    final settings = AppSettings.instance;
    final useMonet = Platform.isAndroid &&
        settings.useSystemTheme &&
        monetHighlight != null &&
        !BackgroundProvider.instance.isActive;
    final highlight = useMonet
        ? monetHighlight
        : _customHighlight ??
            (Platform.isAndroid && settings.useSystemTheme
                ? monetHighlight
                : null);
    lightScheme = saltColorScheme(
      Brightness.light,
      highlight: highlight,
      monetSurface: useMonet,
    );
    darkScheme = saltColorScheme(
      Brightness.dark,
      highlight: highlight,
      monetSurface: useMonet,
    );
    if (notify) notifyListeners();
  }

  /// 初始化安卓系统莫奈取色：读取系统主题色作为全局高亮色，
  /// 所有主色控件（按钮 / 开关 / 滑块 / 选中态 / 播放页强调色）统一跟随壁纸取色。
  Future<void> initAndroidDynamicColor() async {
    if (Platform.isAndroid) {
      try {
        final accent = await const MethodChannel("coriander_player/platform")
            .invokeMethod<int>("getSystemAccentColor");
        if (accent != null) {
          monetHighlight = Color(accent);
        }
      } catch (_) {}
    }
    refreshSchemes();
  }

  Brightness get _platformBrightness =>
      WidgetsBinding.instance.platformDispatcher.platformBrightness;

  /// 当前实际生效的深浅色（跟随系统时取系统当前亮度）。
  ThemeMode get effectiveThemeMode => useSystemThemeMode
      ? (_platformBrightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light)
      : themeMode;

  ColorScheme get currScheme =>
      effectiveThemeMode == ThemeMode.dark ? darkScheme : lightScheme;

  ThemeMode themeMode = AppSettings.instance.themeMode;

  /// 是否跟随系统深浅色模式（运行中也会随系统切换实时变化）。
  bool get useSystemThemeMode => AppSettings.instance.useSystemThemeMode;

  /// 开关「跟随系统主题模式」，立即生效并通知界面重建。
  void setUseSystemThemeMode(bool value) {
    AppSettings.instance.useSystemThemeMode = value;
    notifyListeners();
    _syncDesktopLyricTheme(themeMode == ThemeMode.dark ||
        (value && _platformBrightness == Brightness.dark));
  }

  /// 统一设置外观模式：跟随系统 / 浅色 / 深色。立即生效并写入设置。
  void setThemeMode(ThemeMode mode) {
    final settings = AppSettings.instance;
    if (mode == ThemeMode.system) {
      settings.useSystemThemeMode = true;
    } else {
      settings.useSystemThemeMode = false;
      settings.themeMode = mode;
      this.themeMode = mode;
    }
    notifyListeners();
    _syncDesktopLyricTheme(effectiveThemeMode == ThemeMode.dark);
  }

  void _syncDesktopLyricTheme(bool isDark) {
    PlayService.instance.desktopLyricService.canSendMessage.then((canSend) {
      if (!canSend) return;

      PlayService.instance.desktopLyricService.sendThemeMessage(currScheme);
      PlayService.instance.desktopLyricService.sendThemeModeMessage(isDark);
    });
  }

  static ThemeProvider? _instance;

  static ThemeProvider get instance {
    _instance ??= ThemeProvider._();
    return _instance!;
  }

  void applyTheme({required Color seedColor}) {
    final settings = AppSettings.instance;
    settings.useCustomHighlight = true;
    settings.defaultTheme = seedColor.value;
    refreshSchemes();

    PlayService.instance.desktopLyricService.canSendMessage.then((canSend) {
      if (!canSend) return;

      PlayService.instance.desktopLyricService.sendThemeMessage(currScheme);
    });
  }

  /// 应用从 image 生成的主题。只在 themeMode == this.themeMode 时通知改变。
  void applyThemeFromImage(ImageProvider image, ThemeMode themeMode) {
    final brightness = switch (themeMode) {
      ThemeMode.system => Brightness.light,
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
    };

    ColorScheme.fromImageProvider(
      provider: image,
      brightness: brightness,
    ).then(
      (value) {
        // SaltUI：用封面取色的主色作为高亮色重建配色
        final highlight = value.primary;
        switch (brightness) {
          case Brightness.light:
            lightScheme =
                saltColorScheme(Brightness.light, highlight: highlight);
            break;
          case Brightness.dark:
            darkScheme = saltColorScheme(Brightness.dark, highlight: highlight);
            break;
        }

        if (themeMode == this.themeMode) {
          notifyListeners();
          PlayService.instance.desktopLyricService.canSendMessage
              .then((canSend) {
            if (!canSend) return;

            PlayService.instance.desktopLyricService
                .sendThemeMessage(currScheme);
          });
        }
      },
    );
  }

  void applyThemeMode(ThemeMode themeMode) {
    this.themeMode = themeMode;
    notifyListeners();
    _syncDesktopLyricTheme(effectiveThemeMode == ThemeMode.dark);
  }

  void applyThemeFromAudio(Audio audio) {
    // 安卓端保持 Material You 系统动态取色，不随封面变色
    if (Platform.isAndroid) return;
    if (!AppSettings.instance.dynamicTheme) return;

    audio.cover.then((image) {
      if (image == null) return;

      applyThemeFromImage(image, themeMode);

      final second = switch (themeMode) {
        ThemeMode.system => ThemeMode.dark,
        ThemeMode.light => ThemeMode.dark,
        ThemeMode.dark => ThemeMode.light,
      };
      applyThemeFromImage(image, second);
    });
  }

  void changeFontFamily(String? fontFamily) {
    this.fontFamily = fontFamily;
    notifyListeners();
  }

  // ButtonStyle get primaryButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.primary),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromHeight(40.0)),
  //       overlayColor:
  //           WidgetStatePropertyAll(scheme.onPrimary.withOpacity(0.08)),
  //     );

  // ButtonStyle get secondaryButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromHeight(40.0)),
  //       overlayColor: WidgetStatePropertyAll(
  //           scheme.onSecondaryContainer.withOpacity(0.08)),
  //     );

  // ButtonStyle get primaryIconButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.primary),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onPrimary.withOpacity(0.08),
  //       ),
  //     );

  // ButtonStyle get secondaryIconButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onSecondaryContainer.withOpacity(0.08),
  //       ),
  //     );

  // ButtonStyle get menuItemStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       padding: const WidgetStatePropertyAll(
  //         EdgeInsets.symmetric(horizontal: 16.0),
  //       ),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onSecondaryContainer.withOpacity(0.08),
  //       ),
  //     );

  // MenuStyle get menuStyleWithFixedSize => MenuStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       surfaceTintColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       shape: WidgetStatePropertyAll(RoundedRectangleBorder(
  //         borderRadius: BorderRadius.circular(20.0),
  //       )),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromWidth(149.0)),
  //     );

  // MenuStyle get menuStyle => MenuStyle(
  //       shape: WidgetStatePropertyAll(
  //         RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  //       ),
  //       backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
  //       surfaceTintColor: WidgetStatePropertyAll(scheme.surfaceContainer),
  //     );

  // InputDecoration inputDecoration(String labelText) => InputDecoration(
  //       enabledBorder: OutlineInputBorder(
  //         borderSide: BorderSide(color: scheme.outline, width: 2),
  //       ),
  //       focusedBorder: OutlineInputBorder(
  //         borderSide: BorderSide(color: scheme.primary, width: 2),
  //       ),
  //       labelText: labelText,
  //       labelStyle: TextStyle(color: scheme.onSurfaceVariant),
  //       floatingLabelStyle: TextStyle(color: scheme.primary),
  //       focusColor: scheme.primary,
  //     );
}
