import 'dart:io';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// SaltUI 设计系统（Flutter 移植版）
///
/// 参考开源项目 Moriafly/SaltUI（Apache-2.0）：
/// https://github.com/Moriafly/SaltUI
///
/// 提取了 SaltUI 的核心设计令牌：
/// - 颜色：highlight / text / subText / background / subBackground / popup / stroke 等
/// - 形状：Android 小 8 / 中 16 / 大 24，桌面端 小 4 / 中 6 / 大 10
/// - 排版：主文字 16（Android）/ 14（桌面）、次要文字 12、大标题 24 SemiBold
/// - 组件：蓝色强调色、iOS 风格开关、白芯蓝轨滑块、分组圆角卡片

/// SaltUI 语义色板（对应 SaltUI 的 SaltColors）。
class SaltColors {
  const SaltColors({
    required this.highlight,
    required this.text,
    required this.subText,
    required this.background,
    required this.subBackground,
    required this.popup,
    required this.stroke,
    required this.onHighlight,
    required this.success,
    required this.warning,
    required this.error,
    required this.errorContainer,
    required this.onError,
    required this.onErrorContainer,
  });

  final Color highlight;
  final Color text;
  final Color subText;
  final Color background;
  final Color subBackground;
  final Color popup;
  final Color stroke;
  final Color onHighlight;
  final Color success;
  final Color warning;
  final Color error;
  final Color errorContainer;
  final Color onError;
  final Color onErrorContainer;

  /// SaltUI 默认浅色配色（高亮蓝 #0470E6）。
  factory SaltColors.light() => const SaltColors(
        highlight: Color(0xFF0470E6),
        text: Color(0xFF1E1715),
        subText: Color(0xFF8C8C8C),
        background: Color(0xFFF3F3F3),
        subBackground: Color(0x80FFFFFF),
        popup: Color(0xFFFFFFFF),
        stroke: Color(0x268C8C8C),
        onHighlight: Color(0xFFFFFFFF),
        success: Color(0xFF0E8A00),
        warning: Color(0xFF9D5D00),
        error: Color(0xFFC42B1C),
        errorContainer: Color(0xFFFDE7E9),
        onError: Color(0xFFFFFFFF),
        onErrorContainer: Color(0xFFC42B1C),
      );

  /// SaltUI 默认深色配色（高亮蓝 #0088FF），背景与卡片透明度按平台区分。
  factory SaltColors.dark() {
    final android = Platform.isAndroid;
    return SaltColors(
      highlight: const Color(0xFF0088FF),
      text: const Color(0xFFEBEEF1),
      subText: const Color(0xBFE1E6EB),
      background: android ? const Color(0xFF000000) : const Color(0xFF202020),
      subBackground:
          android ? const Color(0x18FFFFFF) : const Color(0x08FFFFFF),
      popup: const Color(0xFF303030),
      stroke: const Color(0x1AE1E6EB),
      onHighlight: const Color(0xFFFFFFFF),
      success: const Color(0xFFB8F2A9),
      warning: const Color(0xFFFCE100),
      error: const Color(0xFFFF99A4),
      errorContainer: const Color(0xFF442726),
      onError: const Color(0xFF442726),
      onErrorContainer: const Color(0xFFFF99A4),
    );
  }

  static SaltColors of(Brightness brightness) =>
      brightness == Brightness.dark ? SaltColors.dark() : SaltColors.light();
}

/// SaltUI 尺寸/形状令牌。
class SaltTokens {
  SaltTokens._();

  static bool get isAndroid => Platform.isAndroid;

  /// 小圆角（Android 8 / 桌面 4）。
  static double get radiusSmall => isAndroid ? 8.0 : 4.0;

  /// 中圆角（Android 16 / 桌面 6）：卡片、分组容器、按钮。
  static double get radiusMedium => isAndroid ? 16.0 : 6.0;

  /// 大圆角（Android 24 / 桌面 10）：对话框、底部弹层。
  static double get radiusLarge => isAndroid ? 24.0 : 10.0;

  /// 页面左右留白。
  static double get pagePadding => 16.0;

  /// 主文字字号：Android 16 / 桌面 14。
  static double get bodySize => isAndroid ? 16.0 : 14.0;

  /// 次要文字字号。
  static double get subTextSize => 12.0;

  /// 页面大标题字号。
  static double get titleSize => 24.0;

  /// 单行列表项最小高度：Android 56 / 桌面 40（双行内容时约 48）。
  static double get itemHeight => isAndroid ? 56.0 : 40.0;

  /// 列表项高度（含副标题的双行条目）。
  static double get twoLineItemHeight => isAndroid ? 64.0 : 48.0;

  /// 图标尺寸。
  static double get iconSize => isAndroid ? 24.0 : 20.0;
}

/// 根据 SaltUI 色板构建 Flutter 的 [ColorScheme]。
///
/// [highlight] 可覆盖默认高亮蓝（用于主题选择器自定义强调色）。
/// [monetSurface] 为 true 时（安卓未使用自定义背景且启用系统莫奈取色），
/// 返回由莫奈主色生成的完整 Material You 配色：背景、卡片、弹窗、文字等
/// 所有颜色角色都跟随系统壁纸取色，而不是 SaltUI 固定的黑白底色。
ColorScheme saltColorScheme(
  Brightness brightness, {
  Color? highlight,
  bool monetSurface = false,
}) {
  final c = SaltColors.of(brightness);
  final accent = highlight ?? c.highlight;
  final bg = c.background;
  final sub = Color.alphaBlend(c.subBackground, bg);
  final popup = c.popup;
  final tint = Color.alphaBlend(accent.withValues(alpha: 0.12), bg);
  final outline = Color.alphaBlend(c.stroke, bg);
  final isDark = brightness == Brightness.dark;

  final base = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
  if (monetSurface && highlight != null) {
    // 完整莫奈取色：Material 3 由种子色生成的 tonal palette 覆盖全部角色
    return base.copyWith(
      surfaceTint: Colors.transparent,
      shadow: Colors.black,
      scrim: Colors.black,
    );
  }
  return base.copyWith(
    primary: accent,
    onPrimary: c.onHighlight,
    primaryContainer: tint,
    onPrimaryContainer: accent,
    secondary: accent,
    onSecondary: c.onHighlight,
    secondaryContainer: tint,
    onSecondaryContainer: accent,
    tertiary: accent,
    onTertiary: c.onHighlight,
    tertiaryContainer: tint,
    onTertiaryContainer: accent,
    error: c.error,
    onError: c.onError,
    errorContainer: c.errorContainer,
    onErrorContainer: c.onErrorContainer,
    surface: bg,
    onSurface: c.text,
    onSurfaceVariant: c.subText,
    surfaceDim: bg,
    surfaceBright: sub,
    surfaceContainerLowest: sub,
    surfaceContainerLow: sub,
    surfaceContainer: sub,
    surfaceContainerHigh: popup,
    surfaceContainerHighest: popup,
    surfaceTint: Colors.transparent,
    outline: outline,
    outlineVariant: outline,
    inverseSurface: isDark ? const Color(0xFFEBEEF1) : const Color(0xFF303030),
    onInverseSurface:
        isDark ? const Color(0xFF303030) : const Color(0xFFEBEEF1),
    inversePrimary: accent,
    shadow: Colors.black,
    scrim: Colors.black,
  );
}

/// 构建 SaltUI 风格的 [ThemeData]。
ThemeData buildSaltTheme({
  required Brightness brightness,
  required ColorScheme colorScheme,
  String? fontFamily,
}) {
  final android = Platform.isAndroid;
  final scheme = colorScheme;
  final textColor = scheme.onSurface;
  final subText = scheme.onSurfaceVariant;
  final accent = scheme.primary;
  final radiusSmall = BorderRadius.circular(SaltTokens.radiusSmall);
  final radiusMedium = BorderRadius.circular(SaltTokens.radiusMedium);
  final radiusLarge = BorderRadius.circular(SaltTokens.radiusLarge);
  final bodySize = SaltTokens.bodySize;

  TextStyle style({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? height,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize ?? bodySize,
        fontWeight: fontWeight,
        color: color ?? textColor,
        height: height,
      );

  final textTheme = TextTheme(
    displayLarge: style(fontSize: 40, fontWeight: FontWeight.w600),
    displayMedium: style(fontSize: 34, fontWeight: FontWeight.w600),
    displaySmall: style(fontSize: 30, fontWeight: FontWeight.w600),
    headlineLarge: style(fontSize: 28, fontWeight: FontWeight.w600),
    headlineMedium: style(fontSize: 26, fontWeight: FontWeight.w600),
    headlineSmall: style(fontSize: 24, fontWeight: FontWeight.w600),
    titleLarge: style(fontSize: 20, fontWeight: FontWeight.w600),
    titleMedium: style(fontSize: 16, fontWeight: FontWeight.w600),
    titleSmall: style(fontSize: bodySize, fontWeight: FontWeight.w600),
    bodyLarge: style(),
    bodyMedium: style(),
    bodySmall: style(fontSize: SaltTokens.subTextSize, color: subText),
    labelLarge: style(
      fontSize: android ? 14 : 13,
      fontWeight: FontWeight.w500,
    ),
    labelMedium: style(fontSize: 12, fontWeight: FontWeight.w500),
    labelSmall: style(fontSize: 11, fontWeight: FontWeight.w500),
  );

  final controlShape = WidgetStatePropertyAll<RoundedRectangleBorder>(
    RoundedRectangleBorder(borderRadius: radiusMedium),
  );

  ButtonStyle buttonStyle({
    required Color background,
    required Color foreground,
    EdgeInsetsGeometry? padding,
    double minHeight = 40.0,
    BorderSide? side,
  }) =>
      ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return background.withValues(alpha: 0.45);
          }
          if (states.contains(WidgetState.pressed) ||
              states.contains(WidgetState.hovered)) {
            return Color.alphaBlend(
              (ThemeData.estimateBrightnessForColor(background) ==
                          Brightness.dark
                      ? Colors.white
                      : Colors.black)
                  .withValues(alpha: 0.06),
              background,
            );
          }
          return background;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return foreground.withValues(alpha: 0.6);
          }
          return foreground;
        }),
        overlayColor: WidgetStatePropertyAll(
          foreground.withValues(alpha: 0.08),
        ),
        elevation: const WidgetStatePropertyAll(0),
        shadowColor: const WidgetStatePropertyAll(Colors.transparent),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: controlShape,
        minimumSize: WidgetStatePropertyAll(Size(0, minHeight)),
        padding: WidgetStatePropertyAll(
          padding ?? const EdgeInsets.symmetric(horizontal: 16.0),
        ),
        textStyle: WidgetStatePropertyAll(
          style(fontSize: android ? 14 : 13, fontWeight: FontWeight.w500),
        ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        side: side == null ? null : WidgetStatePropertyAll(side),
      );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: fontFamily,
    colorScheme: scheme,
    // 安卓端启用 Android 14+ 预测性返回手势动画（页面随返回手势缩放/退出，
    // 可中途取消）；桌面端保持默认转场。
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
    cardColor: scheme.surfaceContainerLow,
    dividerColor: scheme.outlineVariant,
    indicatorColor: accent,
    splashFactory: InkRipple.splashFactory,
    textTheme: textTheme,
    primaryTextTheme: textTheme.apply(
      bodyColor: scheme.onPrimary,
      displayColor: scheme.onPrimary,
    ),
    iconTheme: IconThemeData(color: textColor, size: SaltTokens.iconSize),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: textColor),
      titleTextStyle: style(fontSize: 20, fontWeight: FontWeight.w600),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radiusMedium),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: radiusLarge),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titleTextStyle: style(fontSize: 20, fontWeight: FontWeight.w600),
      contentTextStyle: style(fontSize: bodySize, color: textColor),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      modalBackgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: subText.withValues(alpha: 0.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(SaltTokens.radiusLarge),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: radiusMedium),
      textStyle: style(),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radiusMedium),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: 4),
        ),
      ),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radiusSmall),
        ),
        textStyle: WidgetStatePropertyAll(style()),
        foregroundColor: WidgetStatePropertyAll(textColor),
        iconColor: WidgetStatePropertyAll(subText),
        minimumSize: const WidgetStatePropertyAll(Size(0, 36)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      indicatorColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected ? accent : subText,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return style(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? accent : subText,
        );
      }),
    ),
    navigationDrawerTheme: NavigationDrawerThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      indicatorColor: accent.withValues(alpha: 0.12),
      indicatorShape: RoundedRectangleBorder(borderRadius: radiusSmall),
      tileHeight: 44,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return style(
          fontSize: android ? 14 : 14,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? accent : textColor,
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: SaltTokens.iconSize,
          color: selected ? accent : subText,
        );
      }),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      width: 220,
      shape: const RoundedRectangleBorder(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttonStyle(background: accent, foreground: scheme.onPrimary),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: buttonStyle(background: accent, foreground: scheme.onPrimary),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle(
        background: scheme.surfaceContainerLow,
        foreground: textColor,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle(
        background: Colors.transparent,
        foreground: accent,
        padding: const EdgeInsets.symmetric(horizontal: 12.0),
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
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radiusSmall),
        ),
        iconSize: WidgetStatePropertyAll(SaltTokens.iconSize),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: accent,
      foregroundColor: scheme.onPrimary,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SaltTokens.radiusMedium + 4),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radiusMedium),
        ),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return accent.withValues(alpha: 0.12);
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return accent;
          return textColor;
        }),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        textStyle: WidgetStatePropertyAll(
          style(
            fontSize: android ? 13 : 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return scheme.onPrimary;
        }
        return scheme.surfaceContainerHigh;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return accent;
        return subText.withValues(alpha: 0.16);
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 4.0,
      activeTrackColor: accent,
      inactiveTrackColor: subText.withValues(alpha: 0.16),
      thumbColor: Colors.white,
      overlayColor: accent.withValues(alpha: 0.12),
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 9.0,
        elevation: 2.0,
        pressedElevation: 4.0,
      ),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16.0),
      valueIndicatorColor: scheme.surfaceContainerHigh,
      valueIndicatorTextStyle: style(fontSize: 12, color: textColor),
      disabledActiveTrackColor: subText.withValues(alpha: 0.24),
      disabledInactiveTrackColor: subText.withValues(alpha: 0.10),
      disabledThumbColor: Colors.white.withValues(alpha: 0.6),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      hintStyle: style(fontSize: bodySize, color: subText),
      helperStyle: style(fontSize: 12, color: subText),
      labelStyle: style(fontSize: bodySize, color: subText),
      floatingLabelStyle: style(fontSize: bodySize, color: accent),
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
      border: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: accent, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: radiusMedium,
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      selectedColor: accent.withValues(alpha: 0.12),
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(borderRadius: radiusSmall),
      labelStyle: style(fontSize: 12, color: textColor),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: radiusSmall),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16.0),
      titleTextStyle: style(fontSize: bodySize, color: textColor),
      subtitleTextStyle:
          style(fontSize: SaltTokens.subTextSize, color: subText),
      iconColor: subText,
      minLeadingWidth: 24,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: style(color: scheme.onInverseSurface),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: radiusMedium),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: BorderRadius.circular(SaltTokens.radiusSmall),
      ),
      textStyle: style(fontSize: 12, color: scheme.onInverseSurface),
      waitDuration: const Duration(milliseconds: 500),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: accent,
      linearTrackColor: subText.withValues(alpha: 0.14),
      linearMinHeight: 4,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(subText.withValues(alpha: 0.35)),
      radius: Radius.circular(SaltTokens.radiusSmall),
      thickness: const WidgetStatePropertyAll(6),
    ),
  );
}

/// SaltUI 风格开关（iOS 样式胶囊开关：开启为高亮蓝、关闭为浅灰轨道、白色圆钮）。
///
/// 替换 Material [Switch]：46×26 轨道、22 圆形滑块、180ms 缓动。
class SaltSwitcher extends StatelessWidget {
  const SaltSwitcher({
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
    final trackColor = value
        ? scheme.primary
        : scheme.onSurfaceVariant.withValues(alpha: 0.18);

    return Semantics(
      toggled: value,
      enabled: enabled,
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled ? () => onChanged!(!value) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 6.0),
            child: Opacity(
              opacity: enabled ? 1.0 : 0.45,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                width: 46.0,
                height: 26.0,
                padding: const EdgeInsets.all(2.0),
                decoration: BoxDecoration(
                  color: trackColor,
                  borderRadius: BorderRadius.circular(13.0),
                ),
                child: AnimatedAlign(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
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
                          blurRadius: 3.0,
                          offset: const Offset(0.0, 1.0),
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

/// SaltUI 精致图标按钮：圆角方形（或圆形）浅色底 + 极细描边，
/// 激活态使用主题高亮色着色并带柔和底光，用于播放页等功能控制按钮。
class SaltIconButton extends StatelessWidget {
  const SaltIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.active = false,
    this.size = 46.0,
    this.iconSize = 22.0,
    this.iconFill = 0.0,
    this.circle = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool active;
  final double size;
  final double iconSize;
  final double iconFill;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final enabled = onPressed != null;

    final Color background = active
        ? scheme.primary.withValues(alpha: dark ? 0.20 : 0.13)
        : scheme.onSurface.withValues(alpha: dark ? 0.065 : 0.05);
    final Color borderColor = active
        ? scheme.primary.withValues(alpha: dark ? 0.42 : 0.30)
        : scheme.onSurface.withValues(alpha: dark ? 0.07 : 0.06);
    final Color foreground =
        active ? scheme.primary : scheme.onSurface.withValues(alpha: 0.88);

    final shape = circle
        ? const CircleBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(size * 0.32),
            side: BorderSide(color: borderColor, width: 1.0),
          );

    final button = Opacity(
      opacity: enabled ? 1.0 : 0.38,
      child: Material(
        color: background,
        shape: circle
            ? CircleBorder(side: BorderSide(color: borderColor, width: 1.0))
            : shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: circle ? const CircleBorder() : null,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color: foreground,
              fill: iconFill,
            ),
          ),
        ),
      ),
    );

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// SaltUI 圆形返回按钮（二级页面左上角）。
///
/// 默认返回上一级路由；无上级可返回时不做任何事。
class SaltBackButton extends StatelessWidget {
  const SaltBackButton({super.key, this.onTap, this.tooltip = "返回"});

  final VoidCallback? onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap ??
              () {
                final navigator = Navigator.maybeOf(context);
                if (navigator != null && navigator.canPop()) {
                  navigator.pop();
                }
              },
          child: SizedBox(
            width: 42.0,
            height: 42.0,
            child: Icon(
              Symbols.arrow_back,
              size: 22.0,
              color: scheme.onSurface,
            ),
          ),
        ),
      ),
    );
  }
}

/// SaltUI 「RoundedColumn」分组卡片：浅色半透明底 + 极细描边 + 中等圆角，
/// 内部纵向排列若干设置项/列表项。
class SaltSection extends StatelessWidget {
  const SaltSection({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SaltTokens.radiusMedium),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}
