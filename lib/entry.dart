import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/custom_background.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/app_shell.dart';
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
  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final tween = Tween(
      begin: const Offset(0, 0.10),
      end: const Offset(0, 0),
    );
    final slide = tween.animate(
      CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn),
    );
    final fade = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return AnimatedBuilder(
      animation: Listenable.merge([slide, secondaryAnimation]),
      child: child,
      builder: (context, child) {
        // 每帧动态判断背景状态，兼容「先打开页面再启用背景」的情况。
        final hideOldPage = BackgroundProvider.instance.isActive &&
            secondaryAnimation.value > 0.0;
        return Opacity(
          opacity: hideOldPage ? 0.0 : 1.0,
          child: FadeTransition(
            opacity: fade,
            child: SlideTransition(position: slide, child: child),
          ),
        );
      },
    );
  }
}

class Entry extends StatelessWidget {
  Entry({super.key, required this.welcome});
  final bool welcome;

  ThemeData fromSchemeAndFontFamily({
    required ColorScheme colorScheme,
    String? fontFamily,
  }) {
    final bool isDark = colorScheme.brightness == Brightness.dark;

    // For surfaces that use primary color in light themes and surface color in dark
    final Color primarySurfaceColor =
        isDark ? colorScheme.surface : colorScheme.primary;
    final Color onPrimarySurfaceColor =
        isDark ? colorScheme.onSurface : colorScheme.onPrimary;

    final base = ThemeData(
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      primaryColor: primarySurfaceColor,
      canvasColor: colorScheme.surface,
      scaffoldBackgroundColor: colorScheme.surface,
      cardColor: colorScheme.surface,
      dividerColor: colorScheme.onSurface.withOpacity(0.12),
      indicatorColor: onPrimarySurfaceColor,
      applyElevationOverlayColor: isDark,
      useMaterial3: true,
      dialogTheme: DialogThemeData(backgroundColor: colorScheme.surface),
    );

    // 非安卓端保持原有桌面端视觉风格
    if (!Platform.isAndroid) return base;

    // ===== Material You / Pixel 风格（Android 15/16）=====
    // 动态取色（Monet）由 ThemeProvider 提供；这里统一设置：
    // 胶囊形按钮、大圆角卡片/对话框、宽敞留白、Material Symbols 主题色图标。
    final scheme = colorScheme;
    const pill = StadiumBorder();
    const buttonMinSize = WidgetStatePropertyAll(Size(0.0, 48.0));
    const buttonPadding = WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 24.0),
    );
    const buttonTextStyle = WidgetStatePropertyAll(
      TextStyle(
        fontSize: 15.0,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.0,
      ),
    );

    return base.copyWith(
      // Android 12+ 水波纹（Pixel 风格）
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
      // Google Sans 优先，设备没有时回退到系统 Roboto
      textTheme: base.textTheme.apply(
        fontFamily: 'google-sans',
        fontFamilyFallback: const ['Roboto'],
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0.0,
        scrolledUnderElevation: 0.0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 22.0,
          fontWeight: FontWeight.w600,
        ),
      ),
      // 大圆角卡片
      cardTheme: CardThemeData(
        elevation: 0.0,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28.0),
        ),
      ),
      // 胶囊形按钮
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          minimumSize: buttonMinSize,
          padding: buttonPadding,
          textStyle: buttonTextStyle,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          minimumSize: buttonMinSize,
          padding: buttonPadding,
          textStyle: buttonTextStyle,
          elevation: const WidgetStatePropertyAll(1.0),
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
          foregroundColor: WidgetStatePropertyAll(scheme.primary),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          minimumSize: buttonMinSize,
          padding: buttonPadding,
          textStyle: buttonTextStyle,
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          minimumSize: const WidgetStatePropertyAll(Size(0.0, 40.0)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16.0),
          ),
          textStyle: buttonTextStyle,
        ),
      ),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(shape: WidgetStatePropertyAll(CircleBorder())),
      ),
      // 大圆角 FAB（primaryContainer 着色）
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        elevation: 2.0,
        focusElevation: 2.0,
        hoverElevation: 3.0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20.0),
        ),
        extendedSizeConstraints: const BoxConstraints.tightFor(height: 56.0),
        extendedTextStyle: const TextStyle(
          fontSize: 15.0,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
      // 底部胶囊导航栏
      navigationBarTheme: NavigationBarThemeData(
        height: 72.0,
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0.0,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: pill,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 24.0,
            color: states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12.0,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0.0,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: pill,
        tileHeight: 56.0,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 14.0,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0.0,
        width: 240.0,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(right: Radius.circular(24.0)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 2.0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28.0),
        ),
        insetPadding: const EdgeInsets.symmetric(
          horizontal: 24.0,
          vertical: 24.0,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28.0)),
        ),
      ),
      // 胶囊形输入框
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20.0,
          vertical: 14.0,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28.0),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28.0),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28.0),
          borderSide: BorderSide(color: scheme.primary, width: 2.0),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28.0),
          borderSide: BorderSide(color: scheme.error, width: 2.0),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28.0),
          borderSide: BorderSide(color: scheme.error, width: 2.0),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.secondaryContainer,
        side: BorderSide.none,
        shape: pill,
        padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 6.0),
        labelStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w500,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pill),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 14.0),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13.0, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 6.0,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9.0),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18.0),
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.12),
        disabledActiveTrackColor: scheme.onSurface.withValues(alpha: 0.38),
        disabledInactiveTrackColor: scheme.onSurface.withValues(alpha: 0.12),
        disabledThumbColor: scheme.onSurface.withValues(alpha: 0.38),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(2.0),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20.0)),
          ),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(vertical: 8.0),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 2.0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20.0),
        ),
        textStyle: TextStyle(color: scheme.onSurface, fontSize: 15.0),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.0),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16.0),
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 16.0,
          fontWeight: FontWeight.w500,
        ),
        subtitleTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 13.0,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outlineVariant,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface),
        elevation: 2.0,
        insetPadding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 12.0,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16.0),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.5),
        thickness: 1.0,
        space: 1.0,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(8.0),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12.0),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: ThemeProvider.instance,
      builder: (context, _) {
        final theme = Provider.of<ThemeProvider>(context);
        // 安卓端：浅色模式黑色字体、深色模式白色字体
        final isAndroid = Platform.isAndroid;
        return MaterialApp.router(
          scaffoldMessengerKey: SCAFFOLD_MESSAGER,
          debugShowCheckedModeBanner: false,
          theme: fromSchemeAndFontFamily(
            fontFamily: theme.fontFamily,
            colorScheme: isAndroid
                ? androidReadableTextScheme(theme.lightScheme)
                : theme.lightScheme,
          ),
          darkTheme: fromSchemeAndFontFamily(
            fontFamily: theme.fontFamily,
            colorScheme: isAndroid
                ? androidReadableTextScheme(theme.darkScheme)
                : theme.darkScheme,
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
                            // 叠加变暗。
                            ColoredBox(
                              color: baseScheme.surface
                                  .withValues(alpha: bg.scrimOpacity),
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
        : Platform.isAndroid
            // 安卓端已在 main 中完成初始化，直接进入起始页，不再显示加载页
            ? app_paths.START_PAGES[AppPreference.instance.startPage
                .clamp(0, app_paths.START_PAGES.length - 1)]
            : app_paths.UPDATING_DIALOG,
    routes: [
      ShellRoute(
        pageBuilder: (context, state, navigator) => CustomTransitionPage(
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            // 底部导航切换动画：新页面淡入并轻微上移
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
            // 每帧动态判断背景状态，兼容「先打开页面再启用背景」的情况。
            return AnimatedBuilder(
              animation: secondaryAnimation,
              child: animatedChild,
              builder: (context, child) {
                if (!BackgroundProvider.instance.isActive) return child!;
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

            return SlideTransition(
              position: tween.animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.fastOutSlowIn,
                ),
              ),
              child: child,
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
