import 'dart:convert';
import 'dart:io';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:github/github.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

/// 把旧的 app data 目录（如果存在）移到新的目录（仅 Windows 旧版迁移）。
/// 只在新 app data 目录没有数据时进行
/// 从 C:\Users\$username\AppData\Roaming\com.example\coriander_player 移到 C:\Users\$username\Documents\coriander_player
Future<void> migrateAppData() async {
  if (!Platform.isWindows) return;
  try {
    final newAppDataDir = await getAppDataDir();
    if (newAppDataDir.listSync().isNotEmpty) return;

    final oldAppDataDir = await getApplicationSupportDirectory();

    if (oldAppDataDir.existsSync()) {
      final datas = oldAppDataDir.listSync();
      for (var item in datas) {
        if (item is! File) continue;
        item.copySync(
          path.join(newAppDataDir.path, path.basename(item.path)),
        );
      }
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }
}

/// 解析 Linux 用户数据目录（统一遵循 XDG Base Directory 规范，不随启动方式漂移）。
String? resolveLinuxAppDataPath({String? xdgDataHome, String? home}) {
  final xdg = (xdgDataHome ?? "").trim();
  if (xdg.isNotEmpty) {
    return path.posix.join(xdg, "coriander_player");
  }
  final h = (home ?? "").trim();
  if (h.isNotEmpty) {
    return path.posix.join(h, ".local", "share", "coriander_player");
  }
  return null;
}

Future<Directory> getAppDataDir() async {
  if (Platform.isLinux) {
    final resolved = resolveLinuxAppDataPath(
      xdgDataHome: Platform.environment["XDG_DATA_HOME"],
      home: Platform.environment["HOME"],
    );
    if (resolved != null) {
      return Directory(resolved).create(recursive: true);
    }
    final support = await getApplicationSupportDirectory();
    return Directory(support.path).create(recursive: true);
  }
  final dir = await getApplicationDocumentsDirectory();
  return Directory(path.join(dir.path, "coriander_player"))
      .create(recursive: true);
}

class AppSettings {
  static final github = GitHub();
  static const String version = "1.6.67";

  /// `settings.json` 中的旧版本号是否与当前 [version] 不一致（待窗口初始化后异步写回）。
  static bool needsVersionSync = false;

  /// 项目信息（GitHub 仓库）
  static const String projectOwner = "MangTianYa";
  static const String projectRepo = "coriander_player";
  static const String projectUrl =
      "https://github.com/$projectOwner/$projectRepo";
  static const String projectReleasesUrl = "$projectUrl/releases/latest";

  /// 主题模式：亮 / 暗
  ThemeMode themeMode = getWindowsThemeMode();

  /// 启动时 / 封面主题色不适合当主题时的主题
  int defaultTheme = getWindowsTheme();

  /// 跟随歌曲封面的动态主题
  bool dynamicTheme = true;

  /// 跟随系统主题色
  bool useSystemTheme = true;

  /// 是否使用「主题选择器」自定义的强调色
  bool useCustomHighlight = false;

  /// 深色模式下启用 OLED 纯黑画布（保留卡片与浮层的色调层级）
  bool pureBlackDark = false;

  /// 浮栏（底部导航胶囊、浮动播放条）是否启用毛玻璃材质
  bool mochiFrostedGlass = true;

  /// 跟随系统主题模式
  bool useSystemThemeMode = true;

  List artistSeparator = ["/", "、"];

  /// 歌词来源：true，本地优先；false，在线优先
  bool localLyricFirst = true;
  Size windowSize = const Size(1280, 756);
  bool isWindowMaximized = false;

  String? fontFamily;
  String? fontPath;

  /// 自定义背景图片开关。
  bool customBackgroundEnabled = false;

  /// 自定义背景图片路径（用户选择的图片文件路径）。
  String? customBackgroundPath;

  /// 自定义背景图片不透明度（0.05 ~ 1.0）。
  double customBackgroundOpacity = 0.85;

  /// 自定义背景图片模糊程度（0 ~ 40）。
  double customBackgroundBlur = 0.0;

  /// 启用自定义背景时，界面卡片 / 面板的不透明度（0.15 ~ 1.0），
  /// 越小界面越透明，越能透出背景图片（毛玻璃效果）。
  double customBackgroundSurfaceOpacity = 0.62;

  /// 播放页全屏高斯模糊强度（0 ~ 60）。
  double nowPlayingBlur = 24.0;

  /// 全局高斯模糊强度（0 ~ 60）：统一控制应用背景、各半透明毛玻璃面板与播放页的模糊程度。
  double uiBlur = 24.0;

  late String artistSplitPattern = artistSeparator.join("|");

  static final AppSettings _instance = AppSettings._();

  static AppSettings get instance => _instance;

  static ThemeMode getWindowsThemeMode() {
    if (Platform.isAndroid) {
      final brightness =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      return brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
    }
    try {
      final systemTheme = SystemTheme.getSystemTheme();

      final isDarkMode = (((5 * systemTheme.fore.$3) +
              (2 * systemTheme.fore.$2) +
              systemTheme.fore.$4) >
          (8 * 128));
      return isDarkMode ? ThemeMode.dark : ThemeMode.light;
    } catch (_) {
      final brightness =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
      return brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
    }
  }

  static int getWindowsTheme() {
    if (Platform.isAndroid) {
      // 安卓端无系统壁纸取色时回退为 Mochi 默认鼠尾草青绿
      return 0xFF2B6A5A;
    }
    try {
      final systemTheme = SystemTheme.getSystemTheme();
      return Color.fromARGB(
        systemTheme.accent.$1,
        systemTheme.accent.$2,
        systemTheme.accent.$3,
        systemTheme.accent.$4,
      ).value;
    } catch (_) {
      return 0xFF2B6A5A;
    }
  }

  AppSettings._();

  static Future<void> _readFromJson_old(Map settingsMap) async {
    final ust = settingsMap["UseSystemTheme"];
    if (ust != null) {
      _instance.useSystemTheme = ust == 1 ? true : false;
    }

    final ustm = settingsMap["UseSystemThemeMode"];
    if (ustm != null) {
      _instance.useSystemThemeMode = ustm == 1 ? true : false;
    }

    if (!_instance.useSystemTheme) {
      _instance.defaultTheme = settingsMap["DefaultTheme"];
    }
    if (!_instance.useSystemThemeMode) {
      _instance.themeMode =
          settingsMap["ThemeMode"] == 0 ? ThemeMode.light : ThemeMode.dark;
    }

    _instance.dynamicTheme = settingsMap["DynamicTheme"] == 1 ? true : false;
    _instance.artistSeparator = settingsMap["ArtistSeparator"];
    _instance.artistSplitPattern = _instance.artistSeparator.join("|");

    final llf = settingsMap["LocalLyricFirst"];
    if (llf != null) {
      _instance.localLyricFirst = llf == 1 ? true : false;
    }

    final sizeStr = settingsMap["WindowSize"];
    if (sizeStr != null) {
      final sizeStrs = (sizeStr as String).split(",");
      _instance.windowSize = Size(double.tryParse(sizeStrs[0]) ?? 1280,
          double.tryParse(sizeStrs[1]) ?? 756);
    }

    final isMaximized = settingsMap["IsWindowMaximized"];
    if (isMaximized != null) {
      _instance.isWindowMaximized = isMaximized == 1;
    }
  }

  static Future<void> readFromJson() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final settingsPath = path.join(supportPath, "settings.json");

      final settingsStr = File(settingsPath).readAsStringSync();
      Map settingsMap = json.decode(settingsStr);

      if (settingsMap["Version"] == null) {
        return _readFromJson_old(settingsMap);
      }

      final ust = settingsMap["UseSystemTheme"];
      if (ust != null) {
        _instance.useSystemTheme = ust;
      }

      final ustm = settingsMap["UseSystemThemeMode"];
      if (ustm != null) {
        _instance.useSystemThemeMode = ustm;
      }

      if (!_instance.useSystemTheme) {
        _instance.defaultTheme = settingsMap["DefaultTheme"];
      }
      if (!_instance.useSystemThemeMode) {
        _instance.themeMode = (settingsMap["ThemeMode"] ?? false)
            ? ThemeMode.dark
            : ThemeMode.light;
      }

      final dt = settingsMap["DynamicTheme"];
      if (dt != null) {
        _instance.dynamicTheme = dt;
      }

      final uch = settingsMap["UseCustomHighlight"];
      if (uch is bool) {
        _instance.useCustomHighlight = uch;
      }
      if (_instance.useCustomHighlight &&
          settingsMap["DefaultTheme"] != null) {
        _instance.defaultTheme = settingsMap["DefaultTheme"];
      }

      final as = settingsMap["ArtistSeparator"];
      if (as != null) {
        _instance.artistSeparator = as;
        _instance.artistSplitPattern = _instance.artistSeparator.join("|");
      }

      final llf = settingsMap["LocalLyricFirst"];
      if (llf != null) {
        _instance.localLyricFirst = llf;
      }

      final sizeStr = settingsMap["WindowSize"];
      if (sizeStr != null) {
        final sizeStrs = (sizeStr as String).split(",");
        _instance.windowSize = Size(double.tryParse(sizeStrs[0]) ?? 1280,
            double.tryParse(sizeStrs[1]) ?? 756);
      }

      final isMaximized = settingsMap["IsWindowMaximized"];
      if (isMaximized != null) {
        _instance.isWindowMaximized = isMaximized;
      }

      final ff = settingsMap["FontFamily"];
      final fp = settingsMap["FontPath"];
      if (ff != null) {
        _instance.fontFamily = ff;
        _instance.fontPath = fp;
      }

      final cbe = settingsMap["CustomBackgroundEnabled"];
      if (cbe is bool) {
        _instance.customBackgroundEnabled = cbe;
      }
      final cbp = settingsMap["CustomBackgroundPath"];
      if (cbp is String) {
        _instance.customBackgroundPath = cbp;
      }
      final cbo = settingsMap["CustomBackgroundOpacity"];
      if (cbo is num) {
        _instance.customBackgroundOpacity = cbo.toDouble();
      }
      final cbb = settingsMap["CustomBackgroundBlur"];
      if (cbb is num) {
        _instance.customBackgroundBlur = cbb.toDouble();
      }
      final cbs = settingsMap["CustomBackgroundSurfaceOpacity"];
      if (cbs is num) {
        _instance.customBackgroundSurfaceOpacity =
            cbs.toDouble().clamp(0.15, 1.0);
      }
      final npb = settingsMap["NowPlayingBlur"];
      if (npb is num) {
        _instance.nowPlayingBlur = npb.toDouble().clamp(0.0, 60.0);
      }
      final ublur = settingsMap["UiBlur"];
      if (ublur is num) {
        _instance.uiBlur = ublur.toDouble().clamp(0.0, 60.0);
      }
      final pbd = settingsMap["PureBlackDark"];
      if (pbd is bool) {
        _instance.pureBlackDark = pbd;
      }
      final mfg = settingsMap["MochiFrostedGlass"];
      if (mfg is bool) {
        _instance.mochiFrostedGlass = mfg;
      }
      needsVersionSync = settingsMap["Version"] != version;
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  Future<void> saveSettings() async {
    try {
      var isMaximized = false;
      var isFullScreen = false;
      if (isDesktop) {
        isMaximized = await windowManager.isMaximized();
        isFullScreen = await windowManager.isFullScreen();
      }
      final settingsMap = {
        "Version": version,
        "ThemeMode": themeMode == ThemeMode.dark,
        "DynamicTheme": dynamicTheme,
        "UseSystemTheme": useSystemTheme,
        "UseSystemThemeMode": useSystemThemeMode,
        "DefaultTheme": defaultTheme,
        "UseCustomHighlight": useCustomHighlight,
        "ArtistSeparator": artistSeparator,
        "LocalLyricFirst": localLyricFirst,
        "IsWindowMaximized": isMaximized,
        "FontFamily": fontFamily,
        "FontPath": fontPath,
        "CustomBackgroundEnabled": customBackgroundEnabled,
        "CustomBackgroundPath": customBackgroundPath,
        "CustomBackgroundOpacity": customBackgroundOpacity,
        "CustomBackgroundBlur": customBackgroundBlur,
        "CustomBackgroundSurfaceOpacity": customBackgroundSurfaceOpacity,
        "NowPlayingBlur": nowPlayingBlur,
        "UiBlur": uiBlur,
        "PureBlackDark": pureBlackDark,
        "MochiFrostedGlass": mochiFrostedGlass,
      };

      // 只有在窗口不是最大化且不是全屏时才保存窗口尺寸
      // 这样windowSize始终保存的是窗口化时的尺寸
      Size sizeToSave = windowSize;
      if (isDesktop && !isMaximized && !isFullScreen) {
        sizeToSave = await windowManager.getSize();
      }
      settingsMap["WindowSize"] =
          "${sizeToSave.width.toStringAsFixed(1)},${sizeToSave.height.toStringAsFixed(1)}";

      final settingsStr = json.encode(settingsMap);
      final supportPath = (await getAppDataDir()).path;
      final settingsPath = path.join(supportPath, "settings.json");
      final output = await File(settingsPath).create(recursive: true);
      output.writeAsStringSync(settingsStr);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }
}
