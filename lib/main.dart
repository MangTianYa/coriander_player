import 'dart:async';
import 'dart:io';

import 'package:coriander_player/android_media_session.dart';
import 'package:coriander_player/app_lifecycle.dart';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/entry.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/jellyfin/jellyfin_source.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/linux_media_session.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:coriander_player/play_service/loudness_service.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/rust/api/logger.dart';
import 'package:coriander_player/src/rust/api/tag_reader.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:window_manager/window_manager.dart';

Future<void> initWindow() async {
  await windowManager.ensureInitialized();
  // Linux Wayland 下可选通过环境变量回退系统原生标题栏
  final useNativeTitleBar = Platform.isLinux &&
      Platform.environment["CORIANDER_NATIVE_TITLEBAR"] == "1";
  WindowOptions windowOptions = WindowOptions(
    minimumSize: const Size(507, 507),
    size: AppSettings.instance.windowSize,
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle:
        useNativeTitleBar ? TitleBarStyle.normal : TitleBarStyle.hidden,
  );
  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });
}

/// 安卓端启动初始化（替代 UpdatingPage 的加载流程）：
/// 更新索引 → 载入曲库 / 歌单 / 歌词来源 / 响度数据 → 恢复上次播放状态。
Future<void> initAndroidStartup(String supportPath) async {
  try {
    await for (final action in updateIndex(indexPath: supportPath)) {
      LOGGER.i("[update index] ${action.progress}: ${action.message}");
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }
  await Future.wait([
    AudioLibrary.initFromIndex(),
    readPlaylists(),
    readLyricSources(),
    LoudnessService.instance.load(),
  ]);
  final playbackService = PlayService.instance.playbackService;
  // 若上次开启了 USB 独占，先静默恢复（不弹权限框），再按独占/共享模式恢复音源
  await playbackService.restoreUsbExclusiveMode();
  await playbackService.prepareSharedDirectOutput();
  playbackService.restoreLastPlayed();
  playbackService.startBalanceScan();
}

/// 桌面端启动初始化（替代 UpdatingPage 的加载流程）：
/// 更新索引 → 载入曲库 / 歌单 / 歌词来源 / 响度数据 → 恢复上次播放状态。
/// 这些在首帧前完成，桌面端不再显示带进度条的启动加载页。
Future<void> initDesktopStartup(String supportPath) async {
  try {
    await for (final action in updateIndex(indexPath: supportPath)) {
      LOGGER.i("[update index] ${action.progress}: ${action.message}");
    }
  } catch (err, trace) {
    LOGGER.e(err, stackTrace: trace);
  }
  await Future.wait([
    AudioLibrary.initFromIndex(),
    readPlaylists(),
    readLyricSources(),
    LoudnessService.instance.load(),
  ]);
  // 恢复上一次关闭应用时正在播放的乐曲与进度（保持暂停，等待用户继续播放）
  PlayService.instance.playbackService.restoreLastPlayed();
  // 若存在内置/系统 rsgain，先为缺少 ReplayGain 标签的本地曲目自动写入标签，
  // 完成后再启动响度分析；否则直接启动响度分析。
  if (AutoTagService.instance.isAvailable) {
    AutoTagService.instance.start().whenComplete(() {
      PlayService.instance.playbackService.startBalanceScan();
    });
  } else {
    PlayService.instance.playbackService.startBalanceScan();
  }
}

/// 帧耗时统计（仅在 --dart-define=FRAME_STATS=true 时启用，用于性能测试）。
/// 每 5 秒输出一次构建 / 光栅化耗时分位数与卡顿帧数量。
void installFrameStatsReporter() {
  if (!const bool.fromEnvironment('FRAME_STATS')) return;
  final frames = <FrameTiming>[];
  Timer? timer;
  WidgetsBinding.instance.addTimingsCallback((timings) {
    frames.addAll(timings);
    if (timer != null) return;
    timer = Timer(const Duration(seconds: 5), () {
      timer = null;
      if (frames.isEmpty) return;
      final builds = frames
          .map((f) => f.buildDuration.inMicroseconds / 1000.0)
          .toList()
        ..sort();
      final rasters = frames
          .map((f) => f.rasterDuration.inMicroseconds / 1000.0)
          .toList()
        ..sort();
      final spans = frames
          .map((f) => f.totalSpan.inMicroseconds / 1000.0)
          .toList()
        ..sort();
      double p(List<double> list, double q) =>
          list[((list.length - 1) * q).round()];
      final janky = spans.where((s) => s > 17.0).length;
      debugPrint(
        "[frame stats] n=${frames.length} janky=$janky "
        "build p50=${p(builds, .5).toStringAsFixed(1)} "
        "p90=${p(builds, .9).toStringAsFixed(1)} "
        "raster p50=${p(rasters, .5).toStringAsFixed(1)} "
        "p90=${p(rasters, .9).toStringAsFixed(1)} "
        "span p90=${p(spans, .9).toStringAsFixed(1)} "
        "max=${spans.last.toStringAsFixed(1)}",
      );
      for (var i = 0; i < frames.length; i++) {
        final f = frames[i];
        final span = f.totalSpan.inMicroseconds / 1000.0;
        if (span > 17.0) {
          debugPrint(
            "[frame slow] i=$i build=${(f.buildDuration.inMicroseconds / 1000.0).toStringAsFixed(1)} "
            "raster=${(f.rasterDuration.inMicroseconds / 1000.0).toStringAsFixed(1)} "
            "span=${span.toStringAsFixed(1)}",
          );
        }
      }
      frames.clear();
    });
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isLinux) {
    // 控制 Flutter 解码图片内存缓存上限（默认 100MiB / 1000 张），避免常驻内存膨胀
    PaintingBinding.instance.imageCache.maximumSize = 120;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
  }
  installFrameStatsReporter();
  // 退到后台 / 最小化 / 被划掉前保存播放进度与切换低功耗 UI 状态；
  // 延后到偏好与曲库初始化完成后再注册观察者，避免 Linux Wayland 首帧生命周期事件
  // 抢跑构造 PlayService 导致读取到未加载的默认 PlaybackPreference。
  final lifecycleSaver = AppLifecycleSaver();

  if (Platform.isAndroid) {
    // 沉浸式边到边：内容延伸到状态栏与手势导航栏（小白条）下方，系统栏透明
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    // 申请读取本地音频权限（Android 13+ 为 READ_MEDIA_AUDIO）与通知权限，
    // 不阻塞启动，结果由系统弹窗异步处理。
    const channel = MethodChannel("coriander_player/platform");
    channel.invokeMethod("requestAudioPermission").then((_) {},
        onError: (err, trace) {
      LOGGER.w("[android permission] $err", stackTrace: trace);
    });
  }

  await RustLib.init();

  initRustLogger().listen((msg) {
    LOGGER.i("[rs]: $msg");
  });

  if (isDesktop) {
    // For hot reload, `unregisterAll()` needs to be called.
    await HotkeysHelper.unregisterAll();
    HotkeysHelper.registerHotKeys();
  }

  await migrateAppData();

  final supportPath = (await getAppDataDir()).path;
  if (File(path.join(supportPath, "settings.json")).existsSync()) {
    await AppSettings.readFromJson();
    // 安卓端与桌面端均加载自定义背景；字体统一使用内置 Google Sans 粗体
    BackgroundProvider.instance.loadFromSettings();
  }
  if (File(path.join(supportPath, "app_preference.json")).existsSync()) {
    await AppPreference.read();
  }

  if (Platform.isAndroid) {
    // Material You：读取设置后再初始化系统莫奈取色，确保「跟随系统莫奈」开关生效
    await ThemeProvider.instance.initAndroidDynamicColor();
  }

  // 读取 Jellyfin 服务器配置（若已登录）
  await JellyfinSource.instance.readConfig();

  final welcome = !File(path.join(supportPath, "index.json")).existsSync();

  if (!welcome) {
    // 两端都不再显示启动加载页：在首帧前直接完成索引更新、曲库与播放状态初始化，
    // 启动后立即进入主界面（桌面端窗口在初始化完成后才显示，不会出现加载进度条）。
    if (Platform.isAndroid) {
      await initAndroidStartup(supportPath);
    } else {
      await initDesktopStartup(supportPath);
    }
  }

  if (isDesktop) {
    await initWindow();
    windowManager.addListener(lifecycleSaver);
    if (AppSettings.needsVersionSync) {
      unawaited(AppSettings.instance.saveSettings());
    }
  }
  WidgetsBinding.instance.addObserver(lifecycleSaver);

  if (Platform.isAndroid) {
    // 接入安卓媒体会话与前台播放服务（通知栏 / 锁屏媒体控制）
    AndroidMediaSession.instance.init();
  } else if (Platform.isLinux) {
    // 接入 Linux MPRIS2 桌面媒体会话（KDE/GNOME 媒体卡片、锁屏、蓝牙线控）
    LinuxMediaSession.instance.init();
  }

  runApp(Entry(welcome: welcome));

  if (Platform.isAndroid) {
    // Flutter 3.27 在冷启动首帧可能因生命周期状态尚未就绪而丢弃
    // NavigationNotification，导致 FlutterFragment 的返回键回调一直处于禁用状态，
    // 按返回键会直接 finish Activity 绕过 PopScope（销毁 Flutter 引擎）。
    // 首帧后再显式声明由 Flutter 框架处理返回键，保证主界面返回键走
    // moveTaskToBack 切到后台继续播放，而不是销毁并重建引擎。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SystemNavigator.setFrameworkHandlesBack(true);
    });
  }
}
