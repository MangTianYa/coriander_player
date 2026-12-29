import 'dart:io';

import 'package:coriander_player/component/signal_path_view.dart';
import 'package:coriander_player/mochi_ui.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:coriander_player/page/settings_page/custom_background_settings.dart';
import 'package:coriander_player/page/settings_page/other_settings.dart';
import 'package:coriander_player/page/settings_page/theme_settings.dart';
import 'package:coriander_player/play_service/auto_tag_service.dart';
import 'package:flutter/material.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final isAndroid = Platform.isAndroid;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return PageScaffold(
      title: "设置",
      actions: const [],
      body: ListView(
        padding: EdgeInsets.only(
          top: 4.0,
          bottom: isAndroid ? 168.0 + bottomInset : 36.0,
        ),
        children: [
          // 信号路径概览卡片（音源 → DSP → 输出），点击弹出详细信号路径
          const SignalPathCard(),
          const MochiSectionHeader(title: "音频与曲库"),
          MochiSection(
            showDividers: true,
            children: [
              const AudioLibraryEditor(),
              const VolumeBalanceControl(),
              if (isAndroid) const AndroidOutputControl(),
              if (isAndroid) const AndroidUsbExclusiveControl(),
              if (Platform.isLinux) const LinuxAudioOutputControl(),
              if (AutoTagService.instance.isAvailable || Platform.isLinux)
                const ReplayGainTagControl(),
              const DefaultLyricSourceControl(),
            ],
          ),
          const MochiSectionHeader(title: "外观与莫奈取色"),
          MochiSection(
            showDividers: true,
            children: [
              const UseSystemThemeSwitch(),
              const DynamicThemeSwitch(),
              const ThemeSelector(),
              const PureBlackDarkSwitch(),
              if (!isAndroid) const MochiFrostedGlassSwitch(),
              const ThemeModeControl(),
            ],
          ),
          const MochiSectionHeader(title: "背景与模糊"),
          const MochiSection(
            showDividers: true,
            children: [
              CustomBackgroundControl(),
              GlassBlurControl(),
            ],
          ),
          const MochiSectionHeader(title: "其他"),
          const MochiSection(
            showDividers: true,
            children: [
              CheckForUpdate(),
            ],
          ),
        ],
      ),
    );
  }
}
