import 'dart:async';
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
  /// 切歌高频更新时可只重算当前激活亮度，并将结果按 (seed, brightness, pureBlack) 缓存，
  /// 避免每次切歌都在 UI 线程跑双份 ColorScheme.fromSeed + buildMochiTheme。
  final Map<int, ColorScheme> _schemeCache = <int, ColorScheme>{};
  final Map<int, ThemeData> _themeDataCache = <int, ThemeData>{};
  Timer? _audioThemeDebounce;
  int _audioThemeGeneration = 0;

  ColorScheme _cachedScheme(
    Brightness brightness,
    Color seed,
    bool pureBlack,
  ) {
    final key = Object.hash(brightness, seed.value, pureBlack);
    final existing = _schemeCache[key];
    if (existing != null) return existing;
    final built = mochiColorScheme(
      brightness,
      seedColor: seed,
      pureBlackDark: brightness == Brightness.dark && pureBlack,
    );
    if (_schemeCache.length >= 64) {
      _schemeCache.remove(_schemeCache.keys.first);
    }
    _schemeCache[key] = built;
    return built;
  }

  ThemeData cachedThemeData(Brightness brightness) {
    final scheme = brightness == Brightness.dark ? darkScheme : lightScheme;
    final key = Object.hash(brightness, scheme, fontFamily);
    final existing = _themeDataCache[key];
    if (existing != null) return existing;
    final built = buildMochiTheme(
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: fontFamily,
    );
    if (_themeDataCache.length >= 32) {
      _themeDataCache.remove(_themeDataCache.keys.first);
    }
    _themeDataCache[key] = built;
    return built;
  }

  void refreshSchemes({bool notify = true}) {
    final seed = _resolveEffectiveSeed();
    final pureBlack = AppSettings.instance.pureBlackDark;
    lightScheme = _cachedScheme(Brightness.light, seed, false);
    darkScheme = _cachedScheme(Brightness.dark, seed, pureBlack);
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

  /// 封面动态取色结果缓存（按 路径|亮度 缓存主色，最多 128 条），
  /// 避免重复点击/切回已播歌曲时在 UI 线程反复执行 Celebi 像素量化。
  final Map<String, Color> _coverSeedCache = <String, Color>{};
  static const int _maxCoverSeedCacheEntries = 128;

  void _rememberCoverSeed(String key, Color color) {
    _coverSeedCache.remove(key);
    _coverSeedCache[key] = color;
    while (_coverSeedCache.length > _maxCoverSeedCacheEntries) {
      _coverSeedCache.remove(_coverSeedCache.keys.first);
    }
  }

  /// 应用从封面提取的莫奈动态色板。
  void applyThemeFromImage(
    ImageProvider image,
    ThemeMode targetMode, {
    String? cacheKey,
  }) {
    final brightness = targetMode == ThemeMode.dark
        ? Brightness.dark
        : Brightness.light;
    final fullKey =
        cacheKey != null ? "$cacheKey|${brightness.name}" : null;
    if (fullKey != null) {
      final cached = _coverSeedCache[fullKey];
      if (cached != null) {
        if (!AppSettings.instance.dynamicTheme) return;
        if (_albumCoverSeed == cached) return;
        _albumCoverSeed = cached;
        refreshSchemes();
        return;
      }
    }
    // 降采样到 24x24 后再做 Celebi 色彩量化，像素量减少 4-16 倍，大幅降低主线程耗时
    final sampledProvider = ResizeImage.resizeIfNeeded(24, 24, image);
    ColorScheme.fromImageProvider(
      provider: sampledProvider,
      brightness: brightness,
    ).then((extracted) {
      if (!AppSettings.instance.dynamicTheme) return;
      if (fullKey != null) {
        _rememberCoverSeed(fullKey, extracted.primary);
      }
      if (_albumCoverSeed == extracted.primary) return;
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
  ///
  /// 延迟 80ms 执行并带代次防抖：
  /// 1. 把全树主题更新与点击切歌首帧错开，确保点击瞬间只做切歌与 2 行高亮（<3ms）；
  /// 2. 快速连续切歌时自动跳过中间曲目的无效主题重建。
  void applyThemeFromAudio(Audio audio) {
    if (!AppSettings.instance.dynamicTheme) return;

    _audioThemeDebounce?.cancel();
    final gen = ++_audioThemeGeneration;
    _audioThemeDebounce = Timer(const Duration(milliseconds: 80), () {
      if (gen != _audioThemeGeneration || !AppSettings.instance.dynamicTheme) {
        return;
      }
      if (PlayService.instance.playbackService.nowPlaying?.path != audio.path) {
        return;
      }
      final targetMode = effectiveThemeMode;
      final cacheKey = "${audio.path}|${audio.modified}";
      final fullKey =
          "$cacheKey|${(targetMode == ThemeMode.dark ? Brightness.dark : Brightness.light).name}";
      final cached = _coverSeedCache[fullKey];
      if (cached != null) {
        if (_albumCoverSeed != cached) {
          _albumCoverSeed = cached;
          refreshSchemes();
        }
        return;
      }

      final syncCover = audio.cachedCover;
      if (syncCover != null) {
        applyThemeFromImage(syncCover, targetMode, cacheKey: cacheKey);
        return;
      }

      audio.cover.then((image) {
        if (gen != _audioThemeGeneration ||
            image == null ||
            !AppSettings.instance.dynamicTheme) {
          return;
        }
        if (PlayService.instance.playbackService.nowPlaying?.path !=
            audio.path) {
          return;
        }
        applyThemeFromImage(image, effectiveThemeMode, cacheKey: cacheKey);
      }).catchError((_) {});
    });
  }

  void changeFontFamily(String? fontFamily) {
    this.fontFamily = fontFamily;
    notifyListeners();
  }
}
