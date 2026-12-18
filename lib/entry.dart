import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/app_shell.dart';
import 'package:coriander_player/component/predictive_back_transition.dart';
import 'package:coriander_player/page/album_detail_page.dart';
import 'package:coriander_player/page/albums_page.dart';
import 'package:coriander_player/page/artist_detail_page.dart';
import 'package:coriander_player/page/artists_page.dart';
import 'package:coriander_player/page/audio_detail_page.dart';
import 'package:coriander_player/page/audios_page.dart';
import 'package:coriander_player/page/folder_detail_page.dart';
import 'package:coriander_player/page/folders_page.dart';
import 'package:coriander_player/page/jellyfin_page.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/playlist_detail_page.dart';
import 'package:coriander_player/page/playlists_page.dart';
import 'package:coriander_player/page/search_page/search_page.dart';
import 'package:coriander_player/page/search_page/search_result_page.dart';
import 'package:coriander_player/page/settings_page/create_issue.dart';
import 'package:coriander_player/page/settings_page/page.dart';
import 'package:coriander_player/page/updating_page.dart';
import 'package:coriander_player/page/welcoming_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class SlideTransitionPage<T> extends CustomTransitionPage<T> {
  SlideTransitionPage({
    required super.child,
    super.name,
    super.arguments,
    super.restorationId,
    super.key,
  }) : super(
          transitionsBuilder: _transitionsBuilder,
          transitionDuration: const Duration(milliseconds: 150),
          reverseTransitionDuration: const Duration(milliseconds: 150),
        );

  /// 原有滑动动画；自定义背景启用时页面底色透明（由全局背景层统一着色），
  /// 切换期间隐藏被覆盖的旧页面，避免新旧内容重叠产生重影。
  ///
  /// 外层包裹 [PredictiveBackTransition]：安卓预测性返回手势进行时，
  /// 路由动画进度会随手指实时变化，页面过渡跟随手势滑动/淡出，可中途取消。
  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final navigator = Navigator.maybeOf(context);
    final tween = Tween(
      begin: const Offset(0, 0.10),
      end: const Offset(0, 0),
    );
    final slide = tween.animate(
      CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn),
    );
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    final transition = AnimatedBuilder(
      animation: Listenable.merge([
        slide,
        secondaryAnimation,
        if (navigator != null) navigator.userGestureInProgressNotifier,
      ]),
      child: child,
      builder: (context, child) {
        // 预测性返回手势进行中：保留底层旧页面可见，让上层页面随手指退出时
        // 露出上一页，而不是露出空白背景。
        final backGesture = navigator?.userGestureInProgress ?? false;
        // 每帧动态判断背景状态，兼容「先打开页面再启用背景」的情况。
        final hideOldPage = BackgroundProvider.instance.isActive &&
            secondaryAnimation.value > 0.0 &&
            !backGesture;
        return Opacity(
          opacity: hideOldPage ? 0.0 : 1.0,
          child: FadeTransition(
            opacity: fade,
            child: SlideTransition(position: slide, child: child),
          ),
        );
      },
    );
    return PredictiveBackTransition(child: transition);
  }
}

class Entry extends StatelessWidget {
  Entry({super.key, required this.welcome});
  final bool welcome;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: ThemeProvider.instance,
      builder: (context, _) {
        final theme = Provider.of<ThemeProvider>(context);
        return MaterialApp.router(
          scaffoldMessengerKey: SCAFFOLD_MESSAGER,
          debugShowCheckedModeBanner: false,
          theme: buildSaltTheme(
            brightness: Brightness.light,
            colorScheme: theme.lightScheme,
            fontFamily: theme.fontFamily,
          ),
          darkTheme: buildSaltTheme(
            brightness: Brightness.dark,
            colorScheme: theme.darkScheme,
            fontFamily: theme.fontFamily,
          ),
          themeMode:
              theme.useSystemThemeMode ? ThemeMode.system : theme.themeMode,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: supportedLocales,
          routerConfig: config,
          builder: (context, child) {
            final baseTheme = Theme.of(context);
            final baseScheme = baseTheme.colorScheme;
            // 状态栏 / 导航栏图标随深浅色自动反色（透明底，内容延伸到系统栏下方）
            final isDark = baseTheme.brightness == Brightness.dark;
            final overlayStyle = SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness:
                  isDark ? Brightness.light : Brightness.dark,
              statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness:
                  isDark ? Brightness.light : Brightness.dark,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarContrastEnforced: false,
            );
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayStyle,
              child: ListenableBuilder(
                listenable: BackgroundProvider.instance,
                builder: (context, _) {
                  final bg = BackgroundProvider.instance;
                  final image = bg.image;
                  if (!bg.isActive || image == null) {
                    return child ?? const SizedBox.shrink();
                  }
                  // 启用自定义背景：界面主题切换为半透明毛玻璃配色，
                  // 卡片 / 面板 / 导航栏 / 弹窗等自动透出背景图片。
                  final bgTheme = bg.buildTheme(baseTheme);
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: baseScheme.surface),
                      // 背景图（不透明度 + 高斯模糊）与表面遮罩全部合并进同一个
                      // RepaintBoundary 缓存层：内容滚动 / 重绘时只需合成一张
                      // 已缓存的静态纹理，不再逐帧叠加多层全屏半透明图层，
                      // 也避免模糊结果被反复重新合成。
                      RepaintBoundary(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Opacity(
                              opacity: bg.opacity,
                              child: CustomBackgroundImage(
                                image: image,
                                blur: bg.glassBlur,
                              ),
                            ),
                            // 统一叠加半透明表面色（随界面不透明度变化）：页面自身
                            // 不再绘制底色，切换页面时底色保持稳定，不会因半透明页面
                            // 叠加变暗。安卓深色模式下不叠加遮罩（取消壁纸压暗），
                            // 改由列表行/工具栏等面板的深色半透明底保证可读性；
                            // 桌面端保持原有柔光面纱（浅色白纱 / 深色暗纱）。
                            ColoredBox(
                              color: baseScheme.surface.withValues(
                                alpha: Platform.isAndroid
                                    ? (isDark ? 0.0 : bg.scrimOpacity)
                                    : bg.desktopScrimAlpha(
                                        baseTheme.brightness),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (child != null) Theme(data: bgTheme, child: child),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  late final GoRouter config = GoRouter(
    navigatorKey: ROUTER_KEY,
    initialLocation: welcome
        ? app_paths.WELCOMING_PAGE
        // 两端均已在 main 中完成启动初始化，直接进入起始页，不再显示启动加载页
        : app_paths.START_PAGES[AppPreference.instance.startPage
            .clamp(0, app_paths.START_PAGES.length - 1)],
    routes: [
      ShellRoute(
        pageBuilder: (context, state, navigator) => CustomTransitionPage(
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            // 底部导航切换动画：新页面淡入并轻微上移
            final navigator = Navigator.maybeOf(context);
            final fade =
                CurvedAnimation(parent: animation, curve: Curves.easeOut);
            final slide = Tween(
              begin: const Offset(0.0, 0.035),
              end: Offset.zero,
            ).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            );
            final animatedChild = FadeTransition(
              opacity: fade,
              child: SlideTransition(position: slide, child: child),
            );
            // 打开播放页时主界面快速淡出隐藏，避免透过半透明播放页看到
            // 重影；关闭播放页时在末尾淡入恢复。
            // 预测性返回手势进行中保持主界面可见（播放页随手指下滑时露出主界面）。
            // 每帧动态判断背景状态，兼容「先打开页面再启用背景」的情况。
            return AnimatedBuilder(
              animation: Listenable.merge([
                secondaryAnimation,
                if (navigator != null) navigator.userGestureInProgressNotifier,
              ]),
              child: animatedChild,
              builder: (context, child) {
                if (!BackgroundProvider.instance.isActive) return child!;
                if (navigator?.userGestureInProgress ?? false) return child!;
                final s = secondaryAnimation.value;
                final opacity = s <= 0.0
                    ? 1.0
                    : s < 0.25
                        ? (1.0 - s / 0.25).clamp(0.0, 1.0)
                        : 0.0;
                return Opacity(opacity: opacity, child: child);
              },
            );
          },
          child: AppShell(page: navigator),
        ),
        routes: [
          /// audios page
          GoRoute(
            path: app_paths.AUDIOS_PAGE,
            pageBuilder: (context, state) {
              if (state.extra != null) {
                return SlideTransitionPage(
                    child: AudiosPage(locateTo: state.extra as Audio));
              }
              return SlideTransitionPage(child: const AudiosPage());
            },
            routes: [
              GoRoute(
                path: "detail",
                pageBuilder: (context, state) => SlideTransitionPage(
                  child: AudioDetailPage(audio: state.extra as Audio),
                ),
              ),
            ],
          ),

          /// artists page
          GoRoute(
            path: app_paths.ARTISTS_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const ArtistsPage(),
            ),
            routes: [
              GoRoute(
                path: "detail",
                pageBuilder: (context, state) => SlideTransitionPage(
                  child: ArtistDetailPage(artist: state.extra as Artist),
                ),
              ),
            ],
          ),

          /// albums page
          GoRoute(
            path: app_paths.ALBUMS_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const AlbumsPage(),
            ),
            routes: [
              GoRoute(
                path: "detail",
                pageBuilder: (context, state) => SlideTransitionPage(
                  child: AlbumDetailPage(album: state.extra as Album),
                ),
              ),
            ],
          ),

          /// folders page
          GoRoute(
            path: app_paths.FOLDERS_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const FoldersPage(),
            ),
            routes: [
              /// folder detail page
              GoRoute(
                path: "detail",
                pageBuilder: (context, state) {
                  final folder = state.extra as AudioFolder;
                  return SlideTransitionPage(
                    child: FolderDetailPage(folder: folder),
                  );
                },
              ),
            ],
          ),

          /// playlists page
          GoRoute(
            path: app_paths.PLAYLISTS_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const PlaylistsPage(),
            ),
            routes: [
              GoRoute(
                path: "detail",
                pageBuilder: (context, state) {
                  final playlist = state.extra as Playlist;
                  return SlideTransitionPage(
                    child: PlaylistDetailPage(playlist: playlist),
                  );
                },
              ),
            ],
          ),

          /// jellyfin page
          GoRoute(
            path: app_paths.JELLYFIN_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const JellyfinPage(),
            ),
          ),

          /// search page
          GoRoute(
            path: app_paths.SEARCH_PAGE,
            pageBuilder: (context, state) => SlideTransitionPage(
              child: const SearchPage(),
            ),
            routes: [
              GoRoute(
                path: "result",
                pageBuilder: (context, state) {
                  final result = state.extra as UnionSearchResult;
                  return SlideTransitionPage(
                    child: SearchResultPage(searchResult: result),
                  );
                },
              ),
            ],
          ),

          /// settings page
          GoRoute(
              path: app_paths.SETTINGS_PAGE,
              pageBuilder: (context, state) => SlideTransitionPage(
                    child: const SettingsPage(),
                  ),
              routes: [
                GoRoute(
                  path: "issue",
                  pageBuilder: (context, state) => SlideTransitionPage(
                    child: const SettingsIssuePage(),
                  ),
                )
              ]),
        ],
      ),

      /// now playing page
      GoRoute(
        path: app_paths.NOW_PLAYING_PAGE,
        pageBuilder: (context, state) => CustomTransitionPage(
          maintainState: false,
          transitionsBuilder: (context, animation, _, child) {
            final tween = Tween(
              begin: const Offset(0, 1),
              end: const Offset(0, 0),
            );

            return PredictiveBackTransition(
              child: SlideTransition(
                position: tween.animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.fastOutSlowIn,
                  ),
                ),
                child: child,
              ),
            );
          },
          child: const NowPlayingPage(),
        ),
      ),

      /// welcoming page
      GoRoute(
        path: app_paths.WELCOMING_PAGE,
        pageBuilder: (context, state) => SlideTransitionPage(
          child: const WelcomingPage(),
        ),
      ),

      /// updating dialog
      GoRoute(
        path: app_paths.UPDATING_DIALOG,
        pageBuilder: (context, state) => SlideTransitionPage(
          child: const UpdatingPage(),
        ),
      ),
    ],
  );

  final supportedLocales = const [
    Locale.fromSubtags(languageCode: 'zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK'),
    Locale("en", "US"),
  ];
}
