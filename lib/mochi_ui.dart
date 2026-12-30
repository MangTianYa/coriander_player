import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coriander_player/background_provider.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Mochi Material 3 Expressive 设计系统（Flutter 移植版）
///
/// 参考开源项目 feice11/mochi-compose（Apache-2.0）：
/// https://github.com/feice11/mochi-compose
///
/// 核心设计规范：
/// - 配色：Material 2025 Tonal 色阶 + 莫奈动态取色（壁纸 / 系统强调色 / 专辑封面），
///   支持浅色、深色 Tonal 分层与深色 OLED 纯黑画布（`pureBlackDark`）；
/// - 形状：G2 连续曲率圆角（`ContinuousRectangleBorder`），分组卡片 `26dp`、
///   大卡片 `28dp`、底部面板 `32dp`、胶囊与同心内缩圆角；
/// - 表面：实色分组画布 + 零装饰描边 + 仅浮层/滑块投射宽柔阴影，浮栏支持可选毛玻璃材质；
/// - 交互：M3 Expressive 播放/暂停几何变形（圆 ↔ 柔方）、胶囊导航与分段选择器。
class MochiTokens {
  MochiTokens._();

  static bool get isAndroid => Platform.isAndroid;

  /// Mochi 默认莫奈种子色（鼠尾草青绿 `#2B6A5A`）。
  static const Color defaultSeedColor = Color(0xFF2B6A5A);

  /// 双端默认字体家族：Google Sans 粗体（英文/数字使用内置 GoogleSans-Bold.ttf，
  /// 中文与日文等 CJK 字符按平台回退至对应系统黑体粗体）。
  static const String defaultFontFamily = 'GoogleSans';

  /// 平台 CJK 字体回退链。
  static List<String> get fontFamilyFallback => Platform.isWindows
      ? const ['Microsoft YaHei UI', 'Segoe UI']
      : Platform.isLinux
          ? const [
              'Noto Sans CJK SC',
              'Source Han Sans SC',
              'WenQuanYi Micro Hei',
              'sans-serif',
            ]
          : const ['Noto Sans CJK SC', 'sans-serif'];

  /// 极小圆角（内部芯片/标签）。
  static const double radiusExtraSmall = 8.0;

  /// 小圆角（列表封面、菜单项、小按钮）。
  static const double radiusSmall = 12.0;

  /// 标准容器圆角。
  static const double radiusMedium = 16.0;

  /// 大容器/对话框圆角。
  static const double radiusLarge = 24.0;

  /// 分组列表卡片圆角（`MochiListDefaults.SectionCorner`）。
  static const double sectionCorner = 26.0;

  /// 通用大卡片圆角（`MochiShapes.extraLarge`）。
  static const double cardCorner = 28.0;

  /// 底部面板顶部圆角（`MochiShapes.extraLargeIncreased`）。
  static const double sheetCorner = 32.0;

  /// 设置项彩色图标块尺寸与连续圆角（28dp / 6.5dp）。
  static const double tileIconSize = 28.0;
  static const double tileIconCorner = 6.5;

  /// 页面左右留白。
  static const double pagePadding = 16.0;

  /// 主文字字号：Android 16 / 桌面 14。
  static double get bodySize => isAndroid ? 16.0 : 14.0;

  /// 次要文字字号。
  static double get subTextSize => isAndroid ? 13.0 : 12.0;

  /// 页面标题字号。
  static double get titleSize => isAndroid ? 30.0 : 26.0;

  /// 单行列表项最小高度。
  static double get itemHeight => isAndroid ? 54.0 : 44.0;

  /// 双行列表项高度。
  static double get twoLineItemHeight => isAndroid ? 66.0 : 54.0;

  /// 图标尺寸。
  static double get iconSize => isAndroid ? 22.0 : 20.0;

  /// 同心内圆角公式：`(外圆角 - padding).clamp(4.0, outer)`。
  static double concentricInner(double outerRadius, double padding) =>
      math.max(4.0, outerRadius - padding);

  /// G2 连续曲率圆角轮廓（Flutter `ContinuousRectangleBorder` 超椭圆平滑过渡）。
  static OutlinedBorder continuousShape(
    double radius, {
    BorderSide side = BorderSide.none,
  }) =>
      ContinuousRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: side,
      );

  /// 仅顶部 G2 连续圆角（用于底部面板）。
  static OutlinedBorder topSheetShape([double radius = sheetCorner]) =>
      ContinuousRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
      );

  /// 半透明中性底槽（关闭态开关、滑块未填充段、分段选择器底槽）。
  static Color fill(ColorScheme scheme) =>
      scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.09 : 0.075);

  /// 分组卡片表面色（浅色白卡片配浅灰底；深色 `surfaceContainer` 与底色形成清晰层次）。
  static Color groupedCardColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
          ? scheme.surfaceContainer
          : scheme.surfaceContainerLowest;

  /// 底部面板实色表面（确保在启用自定义壁纸/低表面不透明度时依然清晰可读）。
  static Color sheetSurfaceColor(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.bottomSheetTheme.modalBackgroundColor ??
        theme.colorScheme.surfaceContainerLow;
    if (c.a < 0.92) {
      return c.withValues(alpha: 0.96);
    }
    return c;
  }

  /// 列表行细分隔线颜色。
  static Color dividerColor(ColorScheme scheme) =>
      scheme.onSurface.withValues(alpha: scheme.brightness == Brightness.dark ? 0.07 : 0.08);

  /// 浮动栏标准宽柔阴影（对齐 Mochi `raised` 档位）。
  static List<BoxShadow> raisedShadow(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.42 : 0.09),
        blurRadius: 24.0,
        offset: const Offset(0.0, 8.0),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.24 : 0.05),
        blurRadius: 4.0,
        offset: const Offset(0.0, 1.0),
      ),
    ];
  }
}

/// 根据种子色（莫奈壁纸色 / 系统强调色 / 专辑封面色 / 自定义色）构建
/// Material 3 Expressive（Material 2025 色阶）的 [ColorScheme]。
///
/// - 浅色模式：`surface` 为轻柔的分组浅灰底（`surfaceContainerLow`），卡片使用纯白
///   `surfaceContainerLowest`，无需任何描边即可清晰区分层次；
/// - 深色模式：保持 MD3 色调分层，开启 [pureBlackDark] 时将画布与最深槽位切换为纯黑
///   `#000000`，卡片与浮层仍保留深灰色调层级。
ColorScheme mochiColorScheme(
  Brightness brightness, {
  Color? seedColor,
  bool pureBlackDark = false,
}) {
  final seed = seedColor ?? MochiTokens.defaultSeedColor;
  final base = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
  );
  if (brightness == Brightness.light) {
    // 浅色分组画布：使用略微带主色倾向的柔和浅灰底 + 纯白卡片
    final groupedBg = Color.alphaBlend(
      base.primary.withValues(alpha: 0.045),
      const Color(0xFFF2F4F3),
    );
    return base.copyWith(
      surface: groupedBg,
      surfaceDim: Color.alphaBlend(
        base.primary.withValues(alpha: 0.06),
        const Color(0xFFE7EAE9),
      ),
      surfaceBright: Colors.white,
      surfaceContainerLowest: Colors.white,
      surfaceContainerLow: Color.alphaBlend(
        base.primary.withValues(alpha: 0.025),
        const Color(0xFFF9FBFA),
      ),
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Color.alphaBlend(
        base.primary.withValues(alpha: 0.05),
        const Color(0xFFEDF1F0),
      ),
      surfaceContainerHighest: Color.alphaBlend(
        base.primary.withValues(alpha: 0.08),
        const Color(0xFFE4EAE8),
      ),
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
      scrim: Colors.black,
    );
  }

  if (pureBlackDark) {
    return base.copyWith(
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: Color.alphaBlend(
        base.primary.withValues(alpha: 0.04),
        const Color(0xFF101312),
      ),
      surfaceContainer: Color.alphaBlend(
        base.primary.withValues(alpha: 0.055),
        const Color(0xFF161A19),
      ),
      surfaceContainerHigh: Color.alphaBlend(
        base.primary.withValues(alpha: 0.075),
        const Color(0xFF1F2422),
      ),
      surfaceContainerHighest: Color.alphaBlend(
        base.primary.withValues(alpha: 0.095),
        const Color(0xFF29302D),
      ),
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
      scrim: Colors.black,
    );
  }

  return base.copyWith(
    surfaceTint: Colors.transparent,
    shadow: Colors.black,
    scrim: Colors.black,
  );
}

/// 构建 Mochi Material 3 Expressive 风格的 [ThemeData]。
ThemeData buildMochiTheme({
  required Brightness brightness,
  required ColorScheme colorScheme,
  String? fontFamily,
}) {
  final android = Platform.isAndroid;
  final scheme = colorScheme;
  final textColor = scheme.onSurface;
  final subText = scheme.onSurfaceVariant;
  final accent = scheme.primary;
  final bodySize = MochiTokens.bodySize;
  final cardBg = MochiTokens.groupedCardColor(scheme);
  final effectiveFont = (fontFamily == null || fontFamily.isEmpty)
      ? MochiTokens.defaultFontFamily
      : fontFamily;
  final fallback = MochiTokens.fontFamilyFallback;

  TextStyle style({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? height,
  }) =>
      TextStyle(
        fontFamily: effectiveFont,
        fontFamilyFallback: fallback,
        fontSize: fontSize ?? bodySize,
        fontWeight: fontWeight ?? FontWeight.w700,
        color: color ?? textColor,
        height: height,
      );

  final textTheme = TextTheme(
    displayLarge: style(fontSize: 40, fontWeight: FontWeight.w700),
    displayMedium: style(fontSize: 34, fontWeight: FontWeight.w700),
    displaySmall: style(fontSize: 30, fontWeight: FontWeight.w700),
    headlineLarge: style(fontSize: 30, fontWeight: FontWeight.w700),
    headlineMedium: style(fontSize: 26, fontWeight: FontWeight.w700),
    headlineSmall: style(fontSize: 22, fontWeight: FontWeight.w700),
    titleLarge: style(fontSize: 20, fontWeight: FontWeight.w700),
    titleMedium: style(fontSize: 17, fontWeight: FontWeight.w700),
    titleSmall: style(fontSize: bodySize, fontWeight: FontWeight.w700),
    bodyLarge: style(fontSize: android ? 16 : 14, fontWeight: FontWeight.w700),
    bodyMedium: style(fontSize: android ? 15 : 14, fontWeight: FontWeight.w700),
    bodySmall: style(
      fontSize: MochiTokens.subTextSize,
      fontWeight: FontWeight.w600,
      color: subText,
    ),
    labelLarge: style(
      fontSize: android ? 14 : 13,
      fontWeight: FontWeight.w700,
    ),
    labelMedium: style(fontSize: 12, fontWeight: FontWeight.w700),
    labelSmall: style(fontSize: 11, fontWeight: FontWeight.w700),
  );

  ButtonStyle pillButtonStyle({
    required Color background,
    required Color foreground,
    EdgeInsetsGeometry? padding,
    double minHeight = 42.0,
    BorderSide? side,
  }) =>
      ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return background.withValues(alpha: 0.4);
          }
          return background;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return foreground.withValues(alpha: 0.55);
          }
          return foreground;
        }),
        overlayColor: WidgetStatePropertyAll(
          foreground.withValues(alpha: 0.08),
        ),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: WidgetStatePropertyAll(Size(0, minHeight)),
        padding: WidgetStatePropertyAll(
          padding ?? const EdgeInsets.symmetric(horizontal: 18.0),
        ),
        textStyle: WidgetStatePropertyAll(
          style(fontSize: android ? 14 : 13, fontWeight: FontWeight.w600),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        side: side == null ? null : WidgetStatePropertyAll(side),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: effectiveFont,
    fontFamilyFallback: fallback,
    colorScheme: scheme,
    pageTransitionsTheme: android
        ? const PageTransitionsTheme(
            builders: <TargetPlatform, PageTransitionsBuilder>{
              TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
            },
          )
        : null,
    primaryColor: accent,
    canvasColor: scheme.surface,
    scaffoldBackgroundColor: scheme.surface,
    cardColor: cardBg,
    dividerColor: MochiTokens.dividerColor(scheme),
    indicatorColor: accent,
    // Linux/桌面端在 Skia OpenGL 下 InkSparkle 会触发自定义片元着色器编译与额外绘制通道，
    // 导致点击掉帧；桌面端改用轻量硬件绘制的 InkRipple，安卓保留 M3 InkSparkle。
    splashFactory: Platform.isAndroid
        ? InkSparkle.splashFactory
        : InkRipple.splashFactory,
    textTheme: textTheme,
    primaryTextTheme: textTheme.apply(
      bodyColor: scheme.onPrimary,
      displayColor: scheme.onPrimary,
    ),
    iconTheme: IconThemeData(color: textColor, size: MochiTokens.iconSize),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: textColor),
      titleTextStyle: style(fontSize: 20, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: cardBg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: MochiTokens.continuousShape(MochiTokens.sectionCorner),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: MochiTokens.continuousShape(MochiTokens.cardCorner),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titleTextStyle: style(fontSize: 20, fontWeight: FontWeight.w700),
      contentTextStyle: style(fontSize: bodySize, color: textColor),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      modalBackgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      dragHandleColor: subText.withValues(alpha: 0.35),
      shape: MochiTokens.topSheetShape(MochiTokens.sheetCorner),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.18),
      shape: MochiTokens.continuousShape(20.0),
      textStyle: style(),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(6),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: 0.18),
        ),
        shape: WidgetStatePropertyAll(MochiTokens.continuousShape(20.0)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 6, horizontal: 6),
        ),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          MochiTokens.continuousShape(MochiTokens.radiusSmall),
        ),
        textStyle: WidgetStatePropertyAll(style()),
        foregroundColor: WidgetStatePropertyAll(textColor),
        iconColor: WidgetStatePropertyAll(subText),
        minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 22,
          color: selected ? scheme.onSecondaryContainer : subText,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return style(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSecondaryContainer : subText,
        );
      }),
    ),
    navigationDrawerTheme: NavigationDrawerThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      tileHeight: 46,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return style(
          fontSize: 14,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSecondaryContainer : textColor,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: MochiTokens.iconSize,
          color: selected ? scheme.onSecondaryContainer : subText,
        );
      }),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      width: 240,
      shape: const RoundedRectangleBorder(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(Size(0, 42.0)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 18.0),
        ),
        textStyle: WidgetStatePropertyAll(
          style(fontSize: android ? 14 : 13, fontWeight: FontWeight.w600),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: pillButtonStyle(
        background: scheme.secondaryContainer,
        foreground: scheme.onSecondaryContainer,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: pillButtonStyle(
        background: Colors.transparent,
        foreground: textColor,
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.45)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: pillButtonStyle(
        background: Colors.transparent,
        foreground: accent,
        padding: const EdgeInsets.symmetric(horizontal: 14.0),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return subText.withValues(alpha: 0.4);
          }
          return textColor;
        }),
        shape: const WidgetStatePropertyAll(CircleBorder()),
        iconSize: WidgetStatePropertyAll(MochiTokens.iconSize),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primaryContainer,
      foregroundColor: scheme.onPrimaryContainer,
      elevation: 2,
      focusElevation: 3,
      hoverElevation: 3,
      shape: MochiTokens.continuousShape(20.0),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.secondaryContainer;
          }
          return MochiTokens.fill(scheme);
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.onSecondaryContainer;
          }
          return textColor;
        }),
        side: const WidgetStatePropertyAll(BorderSide.none),
        textStyle: WidgetStatePropertyAll(
          style(
            fontSize: android ? 13 : 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return Colors.white.withValues(alpha: 0.92);
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return accent;
        return MochiTokens.fill(scheme);
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 6.0,
      activeTrackColor: accent,
      inactiveTrackColor: MochiTokens.fill(scheme),
      thumbColor: accent,
      overlayColor: accent.withValues(alpha: 0.14),
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 8.5,
        elevation: 2.0,
        pressedElevation: 4.0,
      ),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16.0),
      valueIndicatorColor: scheme.secondaryContainer,
      valueIndicatorTextStyle:
          style(fontSize: 12, color: scheme.onSecondaryContainer),
      disabledActiveTrackColor: subText.withValues(alpha: 0.24),
      disabledInactiveTrackColor: subText.withValues(alpha: 0.10),
      disabledThumbColor: subText.withValues(alpha: 0.4),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: MochiTokens.fill(scheme),
      hintStyle: style(fontSize: bodySize, color: subText),
      helperStyle: style(fontSize: 12, color: subText),
      labelStyle: style(fontSize: bodySize, color: subText),
      floatingLabelStyle: style(fontSize: bodySize, color: accent),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18.0),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18.0),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18.0),
        borderSide: BorderSide(color: accent, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18.0),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18.0),
        borderSide: BorderSide(color: scheme.error, width: 1.8),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: MochiTokens.fill(scheme),
      selectedColor: scheme.secondaryContainer,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: style(fontSize: 12.5, color: textColor),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    listTileTheme: ListTileThemeData(
      shape: MochiTokens.continuousShape(MochiTokens.radiusMedium),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16.0),
      titleTextStyle: style(fontSize: bodySize, color: textColor),
      subtitleTextStyle:
          style(fontSize: MochiTokens.subTextSize, color: subText),
      iconColor: subText,
      minLeadingWidth: 24,
    ),
    dividerTheme: DividerThemeData(
      color: MochiTokens.dividerColor(scheme),
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: brightness == Brightness.dark
          ? scheme.surfaceContainerHigh
          : scheme.surfaceContainerLowest,
      contentTextStyle: style(fontSize: 13.5, color: textColor),
      elevation: 6,
      shape: MochiTokens.continuousShape(
        18.0,
        side: BorderSide(
          color: (brightness == Brightness.dark ? Colors.white : Colors.black)
              .withValues(alpha: brightness == Brightness.dark ? 0.12 : 0.08),
          width: 0.7,
        ),
      ),
      insetPadding: EdgeInsets.fromLTRB(20, 12, 20, android ? 148 : 96),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(
        color: brightness == Brightness.dark
            ? scheme.surfaceContainerHigh
            : scheme.surfaceContainerLowest,
        shape: MochiTokens.continuousShape(
          10.0,
          side: BorderSide(
            color: (brightness == Brightness.dark ? Colors.white : Colors.black)
                .withValues(alpha: brightness == Brightness.dark ? 0.12 : 0.08),
            width: 0.7,
          ),
        ),
        shadows: MochiTokens.raisedShadow(brightness),
      ),
      textStyle: style(fontSize: 12, color: textColor),
      waitDuration: const Duration(milliseconds: 420),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: MochiTokens.fill(scheme),
      linearMinHeight: 5,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(subText.withValues(alpha: 0.30)),
      radius: const Radius.circular(999),
      thickness: const WidgetStatePropertyAll(5),
    ),
  );
}

/// Mochi 分组卡片（`MochiListSection`）：26dp G2 连续圆角、零装饰描边、零重阴影。
class MochiSection extends StatelessWidget {
  const MochiSection({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
    this.margin = const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
    this.radius = MochiTokens.sectionCorner,
    this.showDividers = false,
    this.dividerIndent = 0.0,
    this.color,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double radius;
  final bool showDividers;
  final double dividerIndent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = color ?? MochiTokens.groupedCardColor(scheme);

    final List<Widget> items = [];
    for (int i = 0; i < children.length; i++) {
      items.add(children[i]);
      if (showDividers && i < children.length - 1) {
        items.add(Divider(
          height: 1.0,
          thickness: 1.0,
          indent: dividerIndent,
          color: MochiTokens.dividerColor(scheme),
        ));
      }
    }

    return Padding(
      padding: margin,
      child: Material(
        color: bg,
        shape: MochiTokens.continuousShape(radius),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: items,
          ),
        ),
      ),
    );
  }
}

/// Mochi 分组小标题（`MochiListSectionHeader`）：从 16dp+ 统一对齐起排。
class MochiSectionHeader extends StatelessWidget {
  const MochiSectionHeader({
    super.key,
    required this.title,
    this.padding = const EdgeInsets.fromLTRB(30.0, 14.0, 24.0, 4.0),
  });

  final String title;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Text(
        title,
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// Mochi 设置项彩色图标块（`MochiListLeadingStyle.Tile`：28×28dp、6.5dp 连续圆角）。
class MochiSettingTileIcon extends StatelessWidget {
  const MochiSettingTileIcon({
    super.key,
    required this.icon,
    required this.backgroundColor,
    this.foregroundColor = Colors.white,
  });

  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      shape: MochiTokens.continuousShape(MochiTokens.tileIconCorner),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: MochiTokens.tileIconSize,
        height: MochiTokens.tileIconSize,
        child: Icon(icon, size: 17.0, color: foregroundColor),
      ),
    );
  }
}

/// Mochi 胶囊开关（48×28 轨道、22 圆形白钮与柔和接触阴影）。
class MochiSwitch extends StatelessWidget {
  const MochiSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    final trackColor = value ? scheme.primary : MochiTokens.fill(scheme);

    return Semantics(
      toggled: value,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => onChanged!(!value) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 4.0),
            child: Opacity(
              opacity: enabled ? 1.0 : 0.4,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                width: 48.0,
                height: 28.0,
                padding: const EdgeInsets.all(3.0),
                decoration: BoxDecoration(
                  color: trackColor,
                  borderRadius: BorderRadius.circular(14.0),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutBack,
                  alignment:
                      value ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    width: 22.0,
                    height: 22.0,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 5.0,
                          offset: const Offset(0.0, 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mochi 无描边胶囊/圆形图标按钮（激活态使用 `secondaryContainer` 色调底）。
class MochiIconButton extends StatelessWidget {
  const MochiIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.active = false,
    this.size = 44.0,
    this.iconSize = 21.0,
    this.iconFill = 0.0,
    this.circle = true,
    this.label,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool active;
  final double size;
  final double iconSize;
  final double iconFill;
  final bool circle;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;

    final Color background = active
        ? scheme.secondaryContainer
        : MochiTokens.fill(scheme);
    final Color foreground =
        active ? scheme.onSecondaryContainer : scheme.onSurface;

    final ShapeBorder shape = label != null
        ? const StadiumBorder()
        : circle
            ? const CircleBorder()
            : MochiTokens.continuousShape(size * 0.34);

    final Widget child = label != null
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14.0),
            child: SizedBox(
              height: size,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: iconSize, color: foreground, fill: iconFill),
                  const SizedBox(width: 6.0),
                  Text(
                    label!,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          )
        : SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: foreground,
              fill: iconFill,
            ),
          );

    final button = Opacity(
      opacity: enabled ? 1.0 : 0.38,
      child: Material(
        color: background,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: shape,
          child: child,
        ),
      ),
    );

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// Mochi 圆形返回按钮（二级页面左上角）。
class MochiBackButton extends StatelessWidget {
  const MochiBackButton({
    super.key,
    this.onTap,
    this.tooltip = "返回",
    this.icon = Symbols.arrow_back,
  });

  final VoidCallback? onTap;
  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return MochiIconButton(
      icon: icon,
      tooltip: tooltip,
      size: 42.0,
      iconSize: 21.0,
      circle: true,
      onPressed: onTap ??
          () {
            final navigator = Navigator.maybeOf(context);
            if (navigator != null && navigator.canPop()) {
              navigator.pop();
            }
          },
    );
  }
}

/// M3 Expressive 标志性「播放/暂停几何变形」主按钮：
/// 播放中呈柔方超椭圆（`size * 0.33`），暂停时平滑变形为正圆（`size * 0.5`）。
class MochiMorphPlayButton extends StatelessWidget {
  const MochiMorphPlayButton({
    super.key,
    required this.playing,
    required this.onPressed,
    this.size = 68.0,
    this.iconSize = 34.0,
    this.tooltip,
  });

  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = playing ? size * 0.33 : size * 0.5;
    final btn = AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutBack,
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.26),
            blurRadius: 16.0,
            offset: const Offset(0.0, 5.0),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutBack,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: animation,
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Icon(
                playing ? Symbols.pause : Symbols.play_arrow,
                key: ValueKey(playing),
                size: iconSize,
                fill: 1.0,
                color: scheme.onPrimary,
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}

/// Mochi 浮动栏容器：支持纯色或毛玻璃材质（`frosted`），配 Mochi `raised` 柔和阴影。
class MochiFloatingSurface extends StatelessWidget {
  const MochiFloatingSurface({
    super.key,
    required this.child,
    this.radius = 26.0,
    this.frosted = true,
    this.padding = EdgeInsets.zero,
    this.height,
  });

  final Widget child;
  final double radius;
  final bool frosted;
  final EdgeInsetsGeometry padding;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final baseBg = dark
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLowest;
    final shape = radius >= 999.0
        ? const StadiumBorder()
        : MochiTokens.continuousShape(radius);

    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final bgActive = bg.isActive;
        final sAlpha = bg.surfaceOpacity.clamp(0.15, 1.0);

        // 启用自定义背景时，浮动播放条与底栏同步跟随「界面不透明度」滑块实时变化，
        // 与页面内各卡片保持整体通透一体性；未启用自定义背景时保持默认毛玻璃/实色档位。
        final double effectiveAlpha;
        if (bgActive) {
          effectiveAlpha = sAlpha;
        } else {
          effectiveAlpha = frosted ? (dark ? 0.80 : 0.86) : 1.0;
        }

        final borderSide = (frosted || bgActive)
            ? BorderSide(
                color: (dark ? Colors.white : Colors.black)
                    .withValues(alpha: dark ? 0.12 : 0.08),
                width: 0.6,
              )
            : BorderSide.none;
        final surfaceShape = radius >= 999.0
            ? StadiumBorder(side: borderSide)
            : MochiTokens.continuousShape(radius, side: borderSide);
        final fillColor = baseBg.withValues(alpha: effectiveAlpha);
        final borderRadius = BorderRadius.circular(radius >= 999.0 ? 999.0 : radius);

        // 当用户启用自定义背景并将全局高斯模糊滑块调至 0 时，彻底关闭 BackdropFilter，
        // 避免误回退到 20px 重度实时模糊导致播放期间持续占用高 CPU/GPU。
        final effectiveFrosted =
            frosted && !(bgActive && bg.glassBlur <= 0.01);

        Widget content;
        if (effectiveFrosted) {
          // 120fps GPU 优化：
          // 1. 使用硬件加速 ClipRRect 替代复杂 Bezier ClipPath 裁剪 BackdropFilter；
          // 2. 移动端将高斯模糊半径限制在 12–14（视觉几乎一致，GPU 像素着色开销降低约 4 倍）；
          // 3. 用 Stack + 独立 RepaintBoundary 把静态模糊层与前景动画（如底栏滑块）彻底隔离，
          //    避免滑块每帧移动都触发全宽 BackdropFilter 重算。
          final sigma = Platform.isAndroid
              ? (bgActive ? bg.glassBlur.clamp(2.0, 14.0) : 12.0)
              : (bgActive ? bg.glassBlur.clamp(2.0, 24.0) : 20.0);
          content = ClipRRect(
            borderRadius: borderRadius,
            child: Stack(
              fit: height != null ? StackFit.expand : StackFit.passthrough,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: fillColor,
                          borderRadius: borderRadius,
                          border: borderSide == BorderSide.none
                              ? null
                              : Border.fromBorderSide(borderSide),
                        ),
                      ),
                    ),
                  ),
                ),
                RepaintBoundary(
                  child: Material(
                    type: MaterialType.transparency,
                    child: Padding(padding: padding, child: child),
                  ),
                ),
              ],
            ),
          );
        } else {
          content = Material(
            color: fillColor,
            shape: surfaceShape,
            clipBehavior: Clip.antiAlias,
            child: Padding(padding: padding, child: child),
          );
        }

        final shadowScale = bgActive ? (0.35 + 0.65 * sAlpha) : 1.0;
        final shadows = [
          for (final s in MochiTokens.raisedShadow(theme.brightness))
            BoxShadow(
              color: s.color.withValues(alpha: s.color.a * shadowScale),
              blurRadius: s.blurRadius,
              offset: s.offset,
            ),
        ];

        return Container(
          height: height,
          decoration: ShapeDecoration(
            shape: shape,
            shadows: shadows,
          ),
          child: content,
        );
      },
    );
  }
}

/// Mochi 胶囊分段切换器（用于播放页「封面 / 歌词 / 队列」或「同步歌词 / 播放队列 / 信号路径」）。
class MochiSegmentedPill<T> extends StatelessWidget {
  const MochiSegmentedPill({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.useSecondaryHighlight = false,
  });

  final List<({T value, String label})> items;
  final T selected;
  final ValueChanged<T> onSelected;
  final bool useSecondaryHighlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final translucentBg = scheme.secondaryContainer.a < 0.7;
    final selectedBg = useSecondaryHighlight
        ? (translucentBg
            ? scheme.primary.withValues(alpha: dark ? 0.34 : 0.22)
            : scheme.secondaryContainer)
        : (translucentBg
            ? scheme.surfaceContainerHighest.withValues(alpha: 0.85)
            : MochiTokens.groupedCardColor(scheme));
    final selectedFg = useSecondaryHighlight
        ? (translucentBg ? scheme.primary : scheme.onSecondaryContainer)
        : scheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(3.5),
      decoration: BoxDecoration(
        color: MochiTokens.fill(scheme),
        borderRadius: BorderRadius.circular(999.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelected(item.value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: 13.0,
                  vertical: 6.0,
                ),
                decoration: BoxDecoration(
                  color: item.value == selected
                      ? selectedBg
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999.0),
                ),
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: item.value == selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: item.value == selected
                        ? selectedFg
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
