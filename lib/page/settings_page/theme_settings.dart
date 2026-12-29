import 'dart:io';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/settings_page/theme_picker_dialog.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class ThemeSelector extends StatelessWidget {
  const ThemeSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SettingsTile(
      leading: MochiSettingTileIcon(
        icon: Symbols.palette,
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
      ),
      description: "自定义主题种子色",
      subtitle: "手动选取莫奈种子色生成整套 M3 色阶",
      action: FilledButton.tonalIcon(
        onPressed: () async {
          final seedColor = await showDialog<Color>(
            context: context,
            builder: (context) => const ThemePickerDialog(),
          );
          if (seedColor == null) return;

          ThemeProvider.instance.applyTheme(seedColor: seedColor);
          AppSettings.instance.defaultTheme = seedColor.value;
          await AppSettings.instance.saveSettings();
        },
        label: const Text("选色"),
        icon: const Icon(Symbols.palette, size: 18.0),
      ),
    );
  }
}

class ThemeModeControl extends StatefulWidget {
  const ThemeModeControl({super.key});

  @override
  State<ThemeModeControl> createState() => _ThemeModeControlState();
}

class _ThemeModeControlState extends State<ThemeModeControl> {
  final settings = AppSettings.instance;

  Widget _buildSegmented(ThemeMode selected, {bool fullWidth = false}) {
    return SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      expandedInsets: fullWidth ? EdgeInsets.zero : null,
      segments: const [
        ButtonSegment<ThemeMode>(
          value: ThemeMode.system,
          icon: Icon(Symbols.brightness_auto, size: 18.0),
          label: Text("自动"),
        ),
        ButtonSegment<ThemeMode>(
          value: ThemeMode.light,
          icon: Icon(Symbols.light_mode, size: 18.0),
          label: Text("浅色"),
        ),
        ButtonSegment<ThemeMode>(
          value: ThemeMode.dark,
          icon: Icon(Symbols.dark_mode, size: 18.0),
          label: Text("深色"),
        ),
      ],
      selected: {selected},
      onSelectionChanged: (newSelection) async {
        final mode = newSelection.first;
        if (mode == selected) return;

        setState(() {});
        ThemeProvider.instance.setThemeMode(mode);
        await settings.saveSettings();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected =
        settings.useSystemThemeMode ? ThemeMode.system : settings.themeMode;
    final isDark = theme.brightness == Brightness.dark;
    final currentLabel = switch (selected) {
      ThemeMode.system => "跟随系统（${isDark ? "深色" : "浅色"}）",
      ThemeMode.light => "浅色",
      ThemeMode.dark => "深色",
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520.0) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 10.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "外观模式",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: MochiTokens.bodySize,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2.0),
                Text(
                  "当前：$currentLabel",
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: MochiTokens.subTextSize,
                  ),
                ),
                const SizedBox(height: 10.0),
                SizedBox(
                  width: double.infinity,
                  child: _buildSegmented(selected, fullWidth: true),
                ),
              ],
            ),
          );
        }
        return SettingsTile(
          description: "外观模式",
          subtitle: "当前：$currentLabel",
          action: _buildSegmented(selected),
        );
      },
    );
  }
}

class DynamicThemeSwitch extends StatelessWidget {
  const DynamicThemeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeProvider.instance,
      builder: (context, _) {
        final enabled = AppSettings.instance.dynamicTheme &&
            (!Platform.isAndroid || !AppSettings.instance.useSystemTheme);
        return SettingsTile(
          leading: const MochiSettingTileIcon(
            icon: Symbols.auto_awesome,
            backgroundColor: Color(0xFF7C3AED),
          ),
          description: "专辑封面动态取色",
          subtitle: "切歌时按封面主色平滑过渡整套 M3 莫奈色板",
          action: MochiSwitch(
            value: enabled,
            onChanged: (val) async {
              ThemeProvider.instance.setDynamicTheme(val);
              await AppSettings.instance.saveSettings();
            },
          ),
        );
      },
    );
  }
}

class UseSystemThemeSwitch extends StatelessWidget {
  const UseSystemThemeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeProvider.instance,
      builder: (context, _) {
        final settings = AppSettings.instance;
        return SettingsTile(
          leading: const MochiSettingTileIcon(
            icon: Symbols.wallpaper,
            backgroundColor: Color(0xFF0D9488),
          ),
          description: Platform.isAndroid
              ? "跟随系统莫奈取色"
              : (Platform.isLinux ? "跟随系统强调色" : "跟随 Windows 系统强调色"),
          subtitle: Platform.isAndroid
              ? "读取 Android 12+ 壁纸莫奈调色板生成全局 M3 配色"
              : "读取系统强调色生成 Mochi 莫奈色阶",
          action: MochiSwitch(
            value: settings.useSystemTheme,
            onChanged: (val) async {
              await ThemeProvider.instance.setUseSystemTheme(val);
              await settings.saveSettings();
            },
          ),
        );
      },
    );
  }
}

class PureBlackDarkSwitch extends StatelessWidget {
  const PureBlackDarkSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        ThemeProvider.instance,
        BackgroundProvider.instance,
      ]),
      builder: (context, _) {
        final bgActive = BackgroundProvider.instance.isActive;
        final enabled = ThemeProvider.instance.pureBlackDark;
        final subtitle = bgActive
            ? (enabled
                ? "已开启，但当前启用了自定义背景图片；关闭自定义背景后即可显示纯黑画布"
                : "当前已启用自定义背景图片，关闭自定义背景后纯黑画布才可见")
            : "深色模式下使用纯黑底色，同时保留卡片色调层次";
        return SettingsTile(
          leading: const MochiSettingTileIcon(
            icon: Symbols.dark_mode,
            backgroundColor: Color(0xFF334155),
          ),
          description: "深色纯黑画布（OLED）",
          subtitle: subtitle,
          action: MochiSwitch(
            value: enabled,
            onChanged: (val) async {
              ThemeProvider.instance.setPureBlackDark(val);
              await AppSettings.instance.saveSettings();
            },
          ),
        );
      },
    );
  }
}

class MochiFrostedGlassSwitch extends StatelessWidget {
  const MochiFrostedGlassSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ThemeProvider.instance,
      builder: (context, _) {
        return SettingsTile(
          leading: const MochiSettingTileIcon(
            icon: Symbols.blur_on,
            backgroundColor: Color(0xFF0891B2),
          ),
          description: "浮栏毛玻璃材质",
          subtitle: "应用于浮动播放条与底部胶囊导航栏",
          action: MochiSwitch(
            value: ThemeProvider.instance.mochiFrostedGlass,
            onChanged: (val) async {
              ThemeProvider.instance.setMochiFrostedGlass(val);
              await AppSettings.instance.saveSettings();
            },
          ),
        );
      },
    );
  }
}
