import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 安卓端文字配色：浅色模式使用黑色字体，深色模式使用白色字体。
///
/// 只调整文字类角色（onSurface / onSurfaceVariant / on*Container），
/// 容器色与主色保持 Material You 动态取色，保证对比度与主题一致性。
ColorScheme androidReadableTextScheme(ColorScheme base) {
  final isDark = base.brightness == Brightness.dark;
  final text = isDark ? Colors.white : Colors.black;
  return base.copyWith(
    onSurface: text,
    onBackground: text,
    onSurfaceVariant: text.withValues(alpha: isDark ? 0.76 : 0.70),
    onSecondaryContainer: text,
    onPrimaryContainer: text,
  );
}

class ThemeProvider extends ChangeNotifier {
  ColorScheme lightScheme = ColorScheme.fromSeed(
    seedColor: Color(AppSettings.instance.defaultTheme),
    brightness: Brightness.light,
  );

  ColorScheme darkScheme = ColorScheme.fromSeed(
    seedColor: Color(AppSettings.instance.defaultTheme),
    brightness: Brightness.dark,
  );

  /// Android 12+ 系统动态取色（Monet）主色，null 表示系统不支持。
  int? systemAccentColor;

  String? fontFamily = AppSettings.instance.fontFamily;

  /// 安卓端使用系统动态取色（Material You）初始化主题。
  Future<void> initAndroidDynamicColor() async {
    if (!Platform.isAndroid) return;
    try {
      final accent = await const MethodChannel("coriander_player/platform")
          .invokeMethod<int>("getSystemAccentColor");
      if (accent != null) {
        systemAccentColor = accent;
      }
    } catch (_) {}
    final seed = Color(
      AppSettings.instance.useSystemTheme
          ? (systemAccentColor ?? AppSettings.instance.defaultTheme)
          : AppSettings.instance.defaultTheme,
    );
    lightScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.light,
    );
    darkScheme = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
    );
    notifyListeners();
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

  ThemeProvider._();

  static ThemeProvider get instance {
    _instance ??= ThemeProvider._();
    return _instance!;
  }

  void applyTheme({required Color seedColor}) {
    lightScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
    );

    darkScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.dark,
    );
    notifyListeners();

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
        switch (brightness) {
          case Brightness.light:
            lightScheme = value;
            break;
          case Brightness.dark:
            darkScheme = value;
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
