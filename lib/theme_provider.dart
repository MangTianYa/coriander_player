import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ThemeProvider extends ChangeNotifier {
  /// Mochi Material 3 Expressive 浅色莫奈色板。
  ColorScheme lightScheme = mochiColorScheme(Brightness.light);

  /// Mochi Material 3 Expressive 深色莫奈色板。
  ColorScheme darkScheme = mochiColorScheme(Brightness.dark);

  String? fontFamily = MochiTokens.defaultFontFamily;

  /// 最近一次从正在播放曲目封面提取的动态种子色（启用封面动态取色时生效）。
  Color? _albumCoverSeed;

  /// 系统莫奈取色（Android 12+ 壁纸 Monet / Windows 系统强调色）。
  Color? monetHighlight;

  ThemeProvider._() {
    BackgroundProvider.instance.addListener(_onBackgroundChanged);
    if (isDesktop) {
      monetHighlight = Color(AppSettings.getWindowsTheme());
    }
    refreshSchemes(notify: false);
  }

  void _onBackgroundChanged() {
    refreshSchemes();
  }

  /// 当前自定义种子色；未开启自定义时返回 null。
  Color? get _customSeed {
    final settings = AppSettings.instance;
    return settings.useCustomHighlight ? Color(settings.defaultTheme) : null;
  }

  bool get pureBlackDark => AppSettings.instance.pureBlackDark;
  bool get mochiFrostedGlass =>
      Platform.isAndroid ? false : AppSettings.instance.mochiFrostedGlass;

  /// 解析当前生效的莫奈种子色。
  ///
  /// 优先级：
  /// 1. 主题选择器自定义种子色（`useCustomHighlight`）
  /// 2. 封面动态取色（开启 `dynamicTheme` 且已提取到封面色；安卓端若同时开启系统壁纸莫奈则优先壁纸莫奈）
  /// 3. 系统莫奈取色（Android 12+ 壁纸 `system_accent1_500` / Windows 系统强调色）
  /// 4. Mochi 默认鼠尾草青绿 (`#2B6A5A`)
  Color _resolveEffectiveSeed() {
    final settings = AppSettings.instance;
    if (_customSeed != null) {
      return _customSeed!;
    }
    final preferSystemMonet =
        Platform.isAndroid && settings.useSystemTheme && monetHighlight != null;
    if (!preferSystemMonet && settings.dynamicTheme && _albumCoverSeed != null) {
      return _albumCoverSeed!;
    }
    if (settings.useSystemTheme && monetHighlight != null) {
      return monetHighlight!;
    }
    return MochiTokens.defaultSeedColor;
  }

  /// 按当前设置重建 Mochi Material 3 浅色 / 深色莫奈色板。
  void refreshSchemes({bool notify = true}) {
    final seed = _resolveEffectiveSeed();
    final pureBlack = AppSettings.instance.pureBlackDark;
    lightScheme = mochiColorScheme(
      Brightness.light,
      seedColor: seed,
      pureBlackDark: false,
    );
    darkScheme = mochiColorScheme(
      Brightness.dark,
      seedColor: seed,
      pureBlackDark: pureBlack,
    );
    if (notify) {
      notifyListeners();
      _syncDesktopLyricTheme(effectiveThemeMode == ThemeMode.dark);
    }
  }

  /// 初始化安卓系统莫奈取色：读取 Android 12+ 壁纸 Monet 调色板主色，
  /// 作为 Mochi Material 3 Expressive 全套色板的种子色。
  Future<void> initAndroidDynamicColor() async {
    if (Platform.isAndroid) {
      try {
        final accent = await const MethodChannel("coriander_player/platform")
            .invokeMethod<int>("getSystemAccentColor");
        if (accent != null) {
          monetHighlight = Color(accent);
        }
      } catch (_) {}
    } else if (isDesktop) {
      monetHighlight = Color(AppSettings.getWindowsTheme());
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
    _syncDesktopLyricTheme(effectiveThemeMode == ThemeMode.dark);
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

  /// 开关「深色纯黑画布（OLED）」。
  void setPureBlackDark(bool value) {
    if (AppSettings.instance.pureBlackDark == value) return;
    AppSettings.instance.pureBlackDark = value;
    refreshSchemes();
  }

  /// 开关「浮栏毛玻璃材质」。
  void setMochiFrostedGlass(bool value) {
    if (AppSettings.instance.mochiFrostedGlass == value) return;
    AppSettings.instance.mochiFrostedGlass = value;
    notifyListeners();
  }

  /// 开关「专辑封面动态取色」。开启时关闭自定义覆盖与安卓壁纸优先，立即从当前封面取色。
  void setDynamicTheme(bool value) {
    if (AppSettings.instance.dynamicTheme == value) return;
    AppSettings.instance.dynamicTheme = value;
    if (value) {
      AppSettings.instance.useCustomHighlight = false;
      if (Platform.isAndroid) {
        AppSettings.instance.useSystemTheme = false;
      }
      final np = PlayService.instance.playbackService.nowPlaying;
      if (np != null) {
        applyThemeFromAudio(np);
      } else {
        refreshSchemes();
      }
    } else {
      _albumCoverSeed = null;
      refreshSchemes();
    }
  }

  /// 开关「跟随系统莫奈取色」。开启时清除自定义种子色优先使用系统莫奈取色。
  Future<void> setUseSystemTheme(bool value) async {
    AppSettings.instance.useSystemTheme = value;
    if (value) {
      AppSettings.instance.useCustomHighlight = false;
    }
    await initAndroidDynamicColor();
  }

  void _syncDesktopLyricTheme(bool isDark) {
    if (!Platform.isWindows) return;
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
    _albumCoverSeed = null;
    refreshSchemes();
  }

  /// 应用从封面提取的莫奈动态色板（双端均支持，420ms 平滑过渡）。
  void applyThemeFromImage(ImageProvider image, ThemeMode targetMode) {
    final brightness = targetMode == ThemeMode.dark
        ? Brightness.dark
        : Brightness.light;
    ColorScheme.fromImageProvider(
      provider: image,
      brightness: brightness,
    ).then((extracted) {
      if (!AppSettings.instance.dynamicTheme) return;
      _albumCoverSeed = extracted.primary;
      refreshSchemes();
    }).catchError((_) {});
  }

  void applyThemeMode(ThemeMode themeMode) {
    this.themeMode = themeMode;
    notifyListeners();
    _syncDesktopLyricTheme(effectiveThemeMode == ThemeMode.dark);
  }

  /// 切歌时从专辑封面提取莫奈动态种子色（若用户开启了「封面动态取色」）。
  void applyThemeFromAudio(Audio audio) {
    if (!AppSettings.instance.dynamicTheme) return;

    audio.cover.then((image) {
      if (image == null || !AppSettings.instance.dynamicTheme) return;
      if (PlayService.instance.playbackService.nowPlaying?.path != audio.path) {
        return;
      }
      applyThemeFromImage(image, effectiveThemeMode);
    }).catchError((_) {});
  }

  void changeFontFamily(String? fontFamily) {
    this.fontFamily = fontFamily;
    notifyListeners();
  }
}
