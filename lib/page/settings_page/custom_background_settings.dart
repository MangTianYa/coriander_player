import 'dart:io';

import 'package:coriander_player/background_provider.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/salt_ui.dart';
import 'package:coriander_player/utils.dart';
import 'package:filepicker_windows/filepicker_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

const _platformChannel = MethodChannel("coriander_player/platform");

/// 设置页中的自定义图片背景控件：选择图片、开关、不透明度、模糊与清除。
class CustomBackgroundControl extends StatelessWidget {
  const CustomBackgroundControl({super.key});

  Future<void> _pickImage() async {
    if (Platform.isAndroid) {
      // 安卓端调用系统图片选择器，由原生侧把图片复制到应用私有目录
      try {
        final path = await _platformChannel
            .invokeMethod<String>("pickImage")
            .timeout(const Duration(minutes: 5));
        if (path == null || path.isEmpty) return;
        await BackgroundProvider.instance.setImagePath(path);
      } on PlatformException catch (err) {
        LOGGER.e("[custom background] pickImage failed: $err");
        showTextOnSnackBar("无法选择图片：${err.message ?? err.code}");
      } catch (err, trace) {
        LOGGER.e("[custom background] pickImage failed: $err",
            stackTrace: trace);
        showTextOnSnackBar("选择图片失败：$err");
      }
      return;
    }

    if (!Platform.isWindows) return;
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
    final android = Platform.isAndroid;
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
              subtitle: fileName == null
                  ? "选择一张图片作为播放器背景（仅保存在本机）"
                  : "当前图片：$fileName",
              action: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (bg.hasImage) ...[
                    IconButton(
                      tooltip: "清除背景",
                      onPressed: () => bg.clearImage(),
                      icon: const Icon(Symbols.delete),
                    ),
                    const SizedBox(width: 4.0),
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
              SettingsTile(
                description: "启用自定义背景",
                action: SaltSwitcher(
                  value: bg.isOn,
                  onChanged: (value) => bg.setEnabled(value),
                ),
              ),
              SettingsTile(
                description: "背景不透明度",
                subtitle: "${(bg.opacity * 100).round()}%",
                action: SizedBox(
                  width: android ? 140.0 : 220.0,
                  child: Slider(
                    value: bg.opacity,
                    min: 0.05,
                    max: 1.0,
                    onChanged: bg.previewOpacity,
                    onChangeEnd: bg.setOpacity,
                  ),
                ),
              ),
              SettingsTile(
                description: "界面不透明度",
                subtitle: "${(bg.surfaceOpacity * 100).round()}%",
                action: SizedBox(
                  width: android ? 140.0 : 220.0,
                  child: Slider(
                    value: bg.surfaceOpacity,
                    min: 0.15,
                    max: 1.0,
                    onChanged: bg.previewSurfaceOpacity,
                    onChangeEnd: bg.setSurfaceOpacity,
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

/// 设置页中的「高斯模糊强度」统一调节控件：
/// 一处调节同时控制应用背景、各半透明毛玻璃表面与播放页背景的模糊程度。
class GlassBlurControl extends StatelessWidget {
  const GlassBlurControl({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BackgroundProvider.instance,
      builder: (context, _) {
        final bg = BackgroundProvider.instance;
        final scheme = Theme.of(context).colorScheme;
        final label = "${bg.glassBlur.round()}";

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 10.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      "高斯模糊强度",
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: SaltTokens.bodySize,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Text(
                    label,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      fontSize: SaltTokens.subTextSize,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2.0),
              Text(
                "统一调节应用背景、毛玻璃面板与播放页的高斯模糊程度，0 为关闭模糊",
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: SaltTokens.subTextSize,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 4.0),
              Slider(
                value: bg.glassBlur.clamp(0.0, 60.0),
                min: 0.0,
                max: 60.0,
                divisions: 60,
                label: label,
                onChanged: bg.previewGlassBlur,
                onChangeEnd: bg.setGlassBlur,
              ),
            ],
          ),
        );
      },
    );
  }
}
