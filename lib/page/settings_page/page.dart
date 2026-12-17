import 'dart:io';

import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/page/settings_page/artist_separator_editor.dart';
import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:coriander_player/page/settings_page/create_issue.dart';
import 'package:coriander_player/page/settings_page/custom_background_settings.dart';
import 'package:coriander_player/page/settings_page/other_settings.dart';
import 'package:coriander_player/page/settings_page/theme_settings.dart';
import 'package:flutter/material.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    // 安卓端移除依赖 Windows 的功能入口：
    // - 自动写入响度标签（内置 rsgain.exe）
    // - 动态主题（安卓固定使用 Material You 系统取色）
    // - 自定义字体（读取系统已安装字体）
    // 自定义背景在安卓端通过系统图片选择器实现，两端均保留。
    final isAndroid = Platform.isAndroid;
    final children = <Widget>[
      const AudioLibraryEditor(),
      const SizedBox(height: 16.0),
      const VolumeBalanceControl(),
      if (isAndroid) ...[
        const SizedBox(height: 16.0),
        const AndroidOutputControl(),
      ],
      if (!isAndroid) ...[
        const SizedBox(height: 16.0),
        const ReplayGainTagControl(),
      ],
      const SizedBox(height: 16.0),
      const DefaultLyricSourceControl(),
      if (!isAndroid) ...[
        const SizedBox(height: 16.0),
        const DynamicThemeSwitch(),
      ],
      const SizedBox(height: 16.0),
      const UseSystemThemeSwitch(),
      const SizedBox(height: 16.0),
      const ThemeSelector(),
      const SizedBox(height: 16.0),
      const UseSystemThemeModeSwitch(),
      const SizedBox(height: 16.0),
      const ThemeModeControl(),
      const SizedBox(height: 16.0),
      const CustomBackgroundControl(),
      const SizedBox(height: 16.0),
      const GlassBlurControl(),
      if (!isAndroid) ...[
        const SizedBox(height: 16.0),
        const SelectFontCombobox(),
      ],
      const SizedBox(height: 16.0),
      const ArtistSeparatorEditor(),
      const SizedBox(height: 16.0),
      const CreateIssueTile(),
      const SizedBox(height: 16.0),
      const CheckForUpdate(),
    ];

    return PageScaffold(
      title: "设置",
      actions: const [],
      body: ListView(
        padding: const EdgeInsets.only(bottom: 96.0),
        children: children,
      ),
    );
  }
}
