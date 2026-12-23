import 'dart:io';

import 'package:coriander_player/component/signal_path_view.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/page/settings_page/artist_separator_editor.dart';
import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:coriander_player/page/settings_page/create_issue.dart';
import 'package:coriander_player/page/settings_page/custom_background_settings.dart';
import 'package:coriander_player/page/settings_page/other_settings.dart';
import 'package:coriander_player/page/settings_page/theme_settings.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:flutter/material.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    // 安卓端移除依赖 Windows 的功能入口：
    // - 自动写入响度标签（内置 rsgain.exe）
    // - 动态主题（SaltUI 固定高亮蓝，不随封面变色）
    // - 自定义字体（读取系统已安装字体）
    // 自定义背景在安卓端通过系统图片选择器实现，两端均保留。
    final isAndroid = Platform.isAndroid;

    return PageScaffold(
      title: "设置",
      actions: const [],
      body: ListView(
        padding: const EdgeInsets.only(top: 4.0, bottom: 96.0),
        children: [
          // 信号路径概览卡片（音源 → DSP → 输出），点击弹出详细信号路径
          const SignalPathCard(),
          // 播放与曲库
          SaltSection(
            children: [
              const AudioLibraryEditor(),
              const VolumeBalanceControl(),
              if (isAndroid) const AndroidOutputControl(),
              if (isAndroid) const AndroidUsbExclusiveControl(),
              if (!isAndroid) const ReplayGainTagControl(),
              const DefaultLyricSourceControl(),
            ],
          ),
          // 外观
          SaltSection(
            children: [
              if (!isAndroid) const DynamicThemeSwitch(),
              const UseSystemThemeSwitch(),
              const ThemeSelector(),
              const ThemeModeControl(),
            ],
          ),
          // 背景与模糊
          const SaltSection(
            children: [
              CustomBackgroundControl(),
              GlassBlurControl(),
            ],
          ),
          // 其他
          SaltSection(
            children: [
              if (!isAndroid) const SelectFontCombobox(),
              const ArtistSeparatorEditor(),
              const CreateIssueTile(),
              const CheckForUpdate(),
            ],
          ),
        ],
      ),
    );
  }
}
