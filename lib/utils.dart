// ignore_for_file: unnecessary_this

import 'dart:async';
import 'dart:io';

import 'package:coriander_player/mochi_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:logger/logger.dart';
import 'package:pinyin/pinyin.dart';

/// 是否为桌面平台（Windows 或 Linux）。
bool get isDesktop => Platform.isWindows || Platform.isLinux;

extension StringHMMSS on Duration {
  /// Returns a string with hours, minutes, seconds,
  /// in the following format: H:MM:SS
  String toStringHMMSS() {
    return toString().split(".").first;
  }
}

/// 把 dec 表示成两位 hex
String _toHexString(int dec) {
  assert(dec >= 0 && dec <= 0xff);

  var hex = dec.toRadixString(16);
  if (hex.length == 1) hex = "0$hex";
  return hex;
}

extension RGBHexString on Color {
  String toRGBHexString() {
    final redHex = _toHexString(red);
    final greenHex = _toHexString(green);
    final blueHex = _toHexString(blue);

    return "#$redHex$greenHex$blueHex";
  }
}

/// [rgbHexStr] 必须是 #RRGGBB
Color? fromRGBHexString(String rgbHexStr) {
  if (rgbHexStr.startsWith("#") && rgbHexStr.length == 7) {
    return Color(0xff000000 + int.parse(rgbHexStr.substring(1), radix: 16));
  }

  return null;
}

Map<String, String> _pinyinCache = {};

extension PinyinCompare on String {
  /// convert str to pinyin, cache it when it hasn't been converted;
  String _getPinyin() {
    final cachedPinyin = _pinyinCache[this];
    if (cachedPinyin != null) return cachedPinyin;

    final splited = this.split("");
    final pinyinBuilder = StringBuffer();

    for (var c in splited) {
      if (ChineseHelper.isChinese(c)) {
        final pinyin = PinyinHelper.convertToPinyinArray(
          c,
          PinyinFormat.WITHOUT_TONE,
        ).firstOrNull;

        pinyinBuilder.write(pinyin ?? c);
      } else {
        pinyinBuilder.write(c);
      }
    }

    final pinyin = pinyinBuilder.toString();

    _pinyinCache[this] = pinyin;

    return pinyin;
  }

  /// Compares this string to [other] with pinyin first, else use the ordering of the code units.
  ///
  /// Returns a negative value if `this` is ordered before `other`,
  /// a positive value if `this` is ordered after `other`,
  /// or zero if `this` and `other` are equivalent.
  int localeCompareTo(String other) {
    final thisContainsChinese = ChineseHelper.containsChinese(this);
    final otherContainsChinese = ChineseHelper.containsChinese(other);

    final thisCmpStr = thisContainsChinese ? this._getPinyin() : this;
    final otherCmpStr = otherContainsChinese ? other._getPinyin() : other;

    return thisCmpStr.compareTo(otherCmpStr);
  }
}

final GlobalKey<NavigatorState> ROUTER_KEY = GlobalKey();

final SCAFFOLD_MESSAGER = GlobalKey<ScaffoldMessengerState>();

/// 全局统一 Mochi 风格轻提示（替代原先刺眼的大号白底 SnackBar）：
/// 无论从界面还是后台播放服务触发，均以统一的圆角悬浮轻提示展示在底栏上方，
/// 深色模式使用莫奈深灰高对比面板，浅色模式使用柔和纯白卡片，且不拦截点击。
void showTextOnSnackBar(
  String text, {
  Duration duration = const Duration(milliseconds: 2200),
}) {
  final ctx = ROUTER_KEY.currentContext;
  final overlay = ROUTER_KEY.currentState?.overlay;
  if (ctx != null && overlay != null) {
    _showMochiToast(ctx, overlay, text, duration: duration);
    return;
  }
  SCAFFOLD_MESSAGER.currentState?.showSnackBar(SnackBar(content: Text(text)));
}

OverlayEntry? _activeQuickToastEntry;
Timer? _activeQuickToastTimer;

/// 轻量级非阻塞悬浮提示（与 [showTextOnSnackBar] 共享同一套 Mochi 样式，默认展示更短）。
void showQuickToast(
  BuildContext context,
  String text, {
  Duration duration = const Duration(milliseconds: 1400),
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true) ??
      ROUTER_KEY.currentState?.overlay;
  if (overlay == null) {
    showTextOnSnackBar(text, duration: duration);
    return;
  }
  _showMochiToast(context, overlay, text, duration: duration);
}

void _showMochiToast(
  BuildContext context,
  OverlayState overlay,
  String text, {
  required Duration duration,
}) {
  _activeQuickToastTimer?.cancel();
  _activeQuickToastTimer = null;
  final prev = _activeQuickToastEntry;
  _activeQuickToastEntry = null;
  if (prev != null && prev.mounted) {
    prev.remove();
  }

  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  final isDark = theme.brightness == Brightness.dark;
  final bottomPadding = MediaQuery.paddingOf(context).bottom;
  final bottomOffset = Platform.isAndroid ? bottomPadding + 148.0 : 96.0;

  final bgColor = (isDark
          ? scheme.surfaceContainerHigh
          : scheme.surfaceContainerLowest)
      .withValues(alpha: isDark ? 0.94 : 0.96);
  final borderSide = BorderSide(
    color: (isDark ? Colors.white : Colors.black)
        .withValues(alpha: isDark ? 0.12 : 0.08),
    width: 0.7,
  );

  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => Positioned(
      left: 20.0,
      right: 20.0,
      bottom: bottomOffset,
      child: IgnorePointer(
        ignoring: true,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420.0),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0.0, (1.0 - t) * 8.0),
                  child: child,
                ),
              ),
              child: Container(
                decoration: ShapeDecoration(
                  color: bgColor,
                  shape: MochiTokens.continuousShape(18.0, side: borderSide),
                  shadows: MochiTokens.raisedShadow(theme.brightness),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16.0,
                  vertical: 11.0,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7.0,
                      height: 7.0,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 10.0),
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: MochiTokens.defaultFontFamily,
                          fontFamilyFallback: MochiTokens.fontFamilyFallback,
                          color: scheme.onSurface,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  _activeQuickToastEntry = entry;
  void insertAndSchedule() {
    if (_activeQuickToastEntry != entry || !overlay.mounted) return;
    overlay.insert(entry);
    _activeQuickToastTimer = Timer(duration, () {
      if (_activeQuickToastEntry == entry) {
        if (entry.mounted) {
          entry.remove();
        }
        _activeQuickToastEntry = null;
      }
      _activeQuickToastTimer = null;
    });
  }

  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    SchedulerBinding.instance.addPostFrameCallback((_) => insertAndSchedule());
  } else {
    insertAndSchedule();
  }
}

final LOGGER_MEMORY = MemoryOutput(
  secondOutput: kDebugMode ? ConsoleOutput() : null,
);
final LOGGER = Logger(
  filter: ProductionFilter(),
  printer: SimplePrinter(colors: false),
  output: LOGGER_MEMORY,
  level: Level.all,
);
