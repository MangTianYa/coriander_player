import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:filepicker_windows/filepicker_windows.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// 设置页中的自定义图片背景控件：选择图片、开关、不透明度、模糊与清除。
class CustomBackgroundControl extends StatelessWidget {
  const CustomBackgroundControl({super.key});

  Future<void> _pickImage() async {
    final picker = OpenFilePicker();
    picker.title = "选择背景图片";
    picker.filterSpecification = {
      "图片文件": "*.jpg;*.jpeg;*.png;*.bmp;*.webp;*.gif",
      "所有文件": "*.*",
    };
    picker.defaultFilterIndex = 0;

    final file = picker.getFile();
    if (file == null) return;

    await BackgroundProvider.instance.setImagePath(file.path);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final fileName = bg.path?.split(Platform.pathSeparator).last;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsTile(
              description: "自定义背景",
              subtitle:
                  fileName == null ? "选择一张图片作为播放器背景（仅保存在本机）" : "当前图片：$fileName",
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (bg.hasImage) ...[
                    TextButton(
                      onPressed: () => bg.clearImage(),
                      child: const Text("清除"),
                    ),
                    const SizedBox(width: 8.0),
                  ],
                  FilledButton.icon(
                    onPressed: _pickImage,
                    icon: const Icon(Symbols.image),
                    label: const Text("选择图片"),
                  ),
                ],
              ),
            ),
            if (bg.hasImage) ...[
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "启用自定义背景",
                action: Switch(
                  value: bg.isOn,
                  onChanged: (value) => bg.setEnabled(value),
                ),
              ),
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "背景不透明度",
                subtitle: "${(bg.opacity * 100).round()}%",
                action: SizedBox(
                  width: 220,
                  child: Slider(
                    value: bg.opacity,
                    min: 0.05,
                    max: 1.0,
                    onChanged: bg.previewOpacity,
                    onChangeEnd: bg.setOpacity,
                  ),
                ),
              ),
              const SizedBox(height: 8.0),
              SettingsTile(
                description: "背景模糊",
                subtitle: "${bg.blur.round()}",
                action: SizedBox(
                  width: 220,
                  child: Slider(
                    value: bg.blur,
                    min: 0.0,
                    max: 40.0,
                    onChanged: bg.previewBlur,
                    onChangeEnd: bg.setBlur,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
